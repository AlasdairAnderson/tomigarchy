#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
REPO_DIR=$(cd -- "$SCRIPT_DIR/../.." && pwd)
OMARCHY_PATH=${OMARCHY_PATH:-/usr/share/omarchy}
SESSIONS_ROOT="${TOMIGARCHY_SANDBOX_ROOT:-/tmp/tomigarchy-sandboxes}"

usage() {
  cat <<'EOF'
Tomigarchy Verification Sandbox

Usage:
  tomigarchy-sandbox.sh run [options] -- <command...>
  tomigarchy-sandbox.sh up [options]
  tomigarchy-sandbox.sh exec [--session <name>] -- <command...>
  tomigarchy-sandbox.sh screenshot [--session <name>] [output.png]
  tomigarchy-sandbox.sh status [--session <name>]
  tomigarchy-sandbox.sh down [--session <name>] [--keep-artifacts]
  tomigarchy-sandbox.sh list

Options (for run / up):
  --session <name>             Session name for keep-alive mode (default: default)
  --with-daemon                Start the Tomigarchy companion daemon & headless T3 engine
  --with-shell                 Start full omarchy-shell inside the headless Wayland compositor
  --scenario <path>            JSON scenario file for the fake codex CLI shim
  --live-provider <provider>   Opt into real provider CLI + auth (codex|claude). Never used by npm test.
  --output-mode <WxH@RHz>      Virtual monitor mode (default: 1920x1080@60Hz)
  --output-scale <scale>       Virtual monitor scale (default: 1)
  --compositor <auto|sway|hyprland>
                               Compositor backend (default: auto -> sway headless, fallback nested Hyprland)
  --artifacts-dir <path>       Copy diagnostic bundle (logs, screenshots, snapshot.json) on exit
  --keep                       Keep ephemeral sandbox directory after run exits
EOF
}

SUBCMD="${1:-help}"
if [[ "$SUBCMD" == "-h" || "$SUBCMD" == "--help" || "$SUBCMD" == "help" ]]; then
  usage
  exit 0
fi
shift || true

# Build a sanitized PATH that excludes real host codex/claude binaries by default,
# while prepending our sandbox bin directory (which holds fake codex and installed tomigarchy).
build_sandbox_path() {
  local sandbox_bin="$1"
  local live_provider="${2:-}"
  local out="$sandbox_bin"
  local IFS=':'
  for entry in $PATH; do
    [[ -n "$entry" ]] || continue
    # Skip directories containing real codex/claude unless explicitly opted in
    if [[ -z "$live_provider" ]]; then
      if [[ -x "$entry/codex" || -x "$entry/claude" ]]; then
        # Only skip mise/user wrapper dirs, not /usr/bin
        if [[ "$entry" != "/usr/bin" && "$entry" != "/bin" && "$entry" != "/usr/local/bin" ]]; then
          continue
        fi
      fi
    fi
    out="$out:$entry"
  done
  printf '%s' "$out"
}

seed_sandbox_env() {
  local sandbox_dir="$1"
  local live_provider="${2:-}"
  local scenario_file="${3:-}"

  local s_home="$sandbox_dir/home"
  local s_config="$s_home/.config"
  local s_data="$s_home/.local/share"
  local s_state="$s_home/.local/state"
  local s_cache="$sandbox_dir/cache"
  local s_runtime="$sandbox_dir/runtime"
  local s_bin="$sandbox_dir/bin"
  local s_workspace="$s_home/workspace"
  local s_logs="$sandbox_dir/logs"
  local s_shots="$sandbox_dir/screenshots"

  mkdir -p "$s_runtime"
  chmod 700 "$s_runtime"
  mkdir -p "$s_home/.local/bin" "$s_config" "$s_data" "$s_state" "$s_cache" "$s_bin" "$s_workspace" "$s_logs" "$s_shots"

  # Initialize an empty git repo in the sandbox workspace for provider tools
  if [[ ! -d "$s_workspace/.git" ]]; then
    git -C "$s_workspace" init -q >/dev/null 2>&1 || true
  fi

  # Provider isolation: default fake codex shim + block real claude/codex
  if [[ -z "$live_provider" ]]; then
    ln -sf "$SCRIPT_DIR/fake-codex" "$s_bin/codex"
    cat > "$s_bin/claude" <<'BLOCK_CLAUDE'
#!/usr/bin/env bash
echo "claude is blocked inside Verification Sandbox (pass --live-provider claude to opt in)" >&2
exit 127
BLOCK_CLAUDE
    chmod +x "$s_bin/claude"
  elif [[ "$live_provider" == "codex" ]]; then
    local real_codex
    real_codex=$(command -v codex || true)
    [[ -n "$real_codex" ]] || { echo "FAIL: --live-provider codex requested but codex is not in PATH" >&2; exit 1; }
    ln -sf "$real_codex" "$s_bin/codex"
    if [[ -d "${HOME}/.codex" ]]; then
      cp -a "${HOME}/.codex" "$s_home/.codex"
    fi
    cat > "$s_bin/claude" <<'BLOCK_CLAUDE'
#!/usr/bin/env bash
echo "claude is blocked (only --live-provider codex was enabled)" >&2
exit 127
BLOCK_CLAUDE
    chmod +x "$s_bin/claude"
  elif [[ "$live_provider" == "claude" ]]; then
    local real_claude
    real_claude=$(command -v claude || true)
    [[ -n "$real_claude" ]] || { echo "FAIL: --live-provider claude requested but claude is not in PATH" >&2; exit 1; }
    ln -sf "$real_claude" "$s_bin/claude"
    if [[ -d "${HOME}/.claude" ]]; then
      cp -a "${HOME}/.claude" "$s_home/.claude"
    fi
    if [[ -f "${HOME}/.claude.json" ]]; then
      cp -a "${HOME}/.claude.json" "$s_home/.claude.json"
    fi
    ln -sf "$SCRIPT_DIR/fake-codex" "$s_bin/codex"
  else
    echo "FAIL: unsupported --live-provider '$live_provider' (expected codex or claude)" >&2
    exit 1
  fi

  # Install plugin + starter avatar pack into sandbox XDG dirs
  env -u DBUS_SESSION_BUS_ADDRESS \
    HOME="$s_home" \
    XDG_CONFIG_HOME="$s_config" \
    XDG_DATA_HOME="$s_data" \
    XDG_STATE_HOME="$s_state" \
    XDG_CACHE_HOME="$s_cache" \
    XDG_RUNTIME_DIR="$s_runtime" \
    OMARCHY_PATH="$OMARCHY_PATH" \
    TOMIGARCHY_SANDBOX=1 \
    "$REPO_DIR/install-omarchy-plugin.sh" --install >"$s_logs/install.log" 2>&1

  # Seed deterministic Omarchy shell.json + theme
  env \
    HOME="$s_home" \
    XDG_CONFIG_HOME="$s_config" \
    XDG_STATE_HOME="$s_state" \
    OMARCHY_PATH="$OMARCHY_PATH" \
    node "$SCRIPT_DIR/seed-omarchy.mjs"

  # Ensure tomigarchy CLI is on sandbox PATH
  ln -sf "$REPO_DIR/bin/tomigarchy" "$s_bin/tomigarchy"

  local s_path
  s_path=$(build_sandbox_path "$s_bin:$s_home/.local/bin" "$live_provider")

  cat > "$sandbox_dir/base.env" <<EOF
SANDBOX_DIR=$(printf '%q' "$sandbox_dir")
HOME=$(printf '%q' "$s_home")
XDG_CONFIG_HOME=$(printf '%q' "$s_config")
XDG_DATA_HOME=$(printf '%q' "$s_data")
XDG_STATE_HOME=$(printf '%q' "$s_state")
XDG_CACHE_HOME=$(printf '%q' "$s_cache")
XDG_RUNTIME_DIR=$(printf '%q' "$s_runtime")
SANDBOX_WORKSPACE=$(printf '%q' "$s_workspace")
OMARCHY_PATH=$(printf '%q' "$OMARCHY_PATH")
PATH=$(printf '%q' "$s_path")
TOMIGARCHY_DISABLE_AUDIO=1
TOMIGARCHY_SANDBOX=1
TOMIGARCHY_FAKE_CODEX_LOG=$(printf '%q' "$s_logs/fake-provider.log")
TOMIGARCHY_FAKE_CODEX_SCENARIO=$(printf '%q' "$scenario_file")
QT_QPA_PLATFORM=wayland
QT_QPA_PLATFORMTHEME=none
EOF
}

start_compositor() {
  local sandbox_dir="$1"
  local compositor_pref="$2"
  local output_mode="$3"
  local output_scale="$4"

  local s_runtime="$sandbox_dir/runtime"
  local s_logs="$sandbox_dir/logs"
  local chosen="$compositor_pref"

  if [[ "$chosen" == "auto" ]]; then
    if command -v sway >/dev/null 2>&1; then
      chosen="sway"
    elif command -v Hyprland >/dev/null 2>&1 && [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
      chosen="hyprland"
    else
      echo "FAIL: no supported headless Wayland compositor found (install sway)" >&2
      return 1
    fi
  fi

  if [[ "$chosen" == "sway" ]]; then
    cat > "$sandbox_dir/sway.conf" <<EOF
output HEADLESS-1 mode ${output_mode} scale ${output_scale} bg #1a1b26 solid_color
default_border none
EOF
    env -u WAYLAND_DISPLAY -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u SWAYSOCK -u DBUS_SESSION_BUS_ADDRESS \
      XDG_RUNTIME_DIR="$s_runtime" \
      WLR_BACKENDS=headless \
      WLR_LIBINPUT_NO_DEVICES=1 \
      WLR_RENDERER_ALLOW_SOFTWARE=1 \
      sway -c "$sandbox_dir/sway.conf" >"$s_logs/compositor.log" 2>&1 &
    local comp_pid=$!

    local ws="" ss=""
    for _ in {1..60}; do
      if ! kill -0 "$comp_pid" 2>/dev/null; then
        echo "FAIL: headless sway exited prematurely" >&2
        cat "$s_logs/compositor.log" >&2
        return 1
      fi
      ws=""
      for candidate in "$s_runtime"/wayland-*; do
        if [[ -e "$candidate" && "$candidate" != *.lock ]]; then
          ws=$(basename "$candidate")
          break
        fi
      done
      ss=$(ls "$s_runtime"/sway-ipc.*.sock 2>/dev/null | head -1 || true)
      if [[ -n "$ws" && -n "$ss" ]]; then
        break
      fi
      sleep 0.1
    done

    if [[ -z "$ws" || -z "$ss" ]]; then
      echo "FAIL: headless sway did not expose Wayland/IPC sockets in time" >&2
      cat "$s_logs/compositor.log" >&2
      kill -TERM "$comp_pid" 2>/dev/null || true
      return 1
    fi

    cat >> "$sandbox_dir/base.env" <<EOF
SANDBOX_COMPOSITOR=sway
SANDBOX_COMPOSITOR_PID=$comp_pid
WAYLAND_DISPLAY=$(printf '%q' "$ws")
SWAYSOCK=$(printf '%q' "$ss")
EOF
    return 0
  fi

  if [[ "$chosen" == "hyprland" ]]; then
    local host_wayland="${WAYLAND_DISPLAY:-wayland-1}"
    [[ "$host_wayland" == /* ]] || host_wayland="${XDG_RUNTIME_DIR:-/run/user/$UID}/$host_wayland"
    cat > "$sandbox_dir/hyprland.conf" <<EOF
misc {
  disable_hyprland_logo = true
  disable_splash_rendering = true
}
EOF
    env -u DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u DBUS_SESSION_BUS_ADDRESS \
      WAYLAND_DISPLAY="$host_wayland" \
      XDG_RUNTIME_DIR="$s_runtime" \
      HYPRLAND_NO_SD_VARS=1 \
      HYPRLAND_NO_SD_NOTIFY=1 \
      HYPRLAND_NO_CRASHREPORTER=1 \
      Hyprland -c "$sandbox_dir/hyprland.conf" >"$s_logs/compositor.log" 2>&1 &
    local comp_pid=$!

    local ws="" sig=""
    for _ in {1..60}; do
      if ! kill -0 "$comp_pid" 2>/dev/null; then
        echo "FAIL: nested Hyprland exited prematurely" >&2
        cat "$s_logs/compositor.log" >&2
        return 1
      fi
      ws=""
      for candidate in "$s_runtime"/wayland-*; do
        if [[ -e "$candidate" && "$candidate" != *.lock ]]; then
          ws=$(basename "$candidate")
          break
        fi
      done
      sig=$(ls "$s_runtime/hypr" 2>/dev/null | head -1 || true)
      if [[ -n "$ws" && -n "$sig" ]]; then
        break
      fi
      sleep 0.15
    done

    if [[ -z "$ws" || -z "$sig" ]]; then
      echo "FAIL: nested Hyprland did not expose Wayland/IPC sockets in time" >&2
      cat "$s_logs/compositor.log" >&2
      kill -TERM "$comp_pid" 2>/dev/null || true
      return 1
    fi

    cat >> "$sandbox_dir/base.env" <<EOF
SANDBOX_COMPOSITOR=hyprland
SANDBOX_COMPOSITOR_PID=$comp_pid
WAYLAND_DISPLAY=$(printf '%q' "$ws")
HYPRLAND_INSTANCE_SIGNATURE=$(printf '%q' "$sig")
EOF
    return 0
  fi

  echo "FAIL: unknown compositor '$chosen'" >&2
  return 1
}

run_in_sandbox_env() {
  local env_file="$1"
  shift
  # shellcheck disable=SC1090
  (
    unset DBUS_SESSION_BUS_ADDRESS SYSTEMD_EXEC_PID WAYLAND_DISPLAY DISPLAY HYPRLAND_INSTANCE_SIGNATURE SWAYSOCK \
      OPENAI_API_KEY ANTHROPIC_API_KEY CLAUDE_CODE_OAUTH_TOKEN CODEX_HOME CLAUDE_CONFIG_DIR
    set -a
    source "$env_file"
    set +a
    exec "$@"
  )
}

start_daemon() {
  local sandbox_dir="$1"
  local env_file="$sandbox_dir/base.env"
  local s_logs="$sandbox_dir/logs"

  run_in_sandbox_env "$env_file" "$REPO_DIR/bin/tomigarchy" companion serve >"$s_logs/daemon.log" 2>&1 &
  local daemon_pid=$!

  local s_runtime="$sandbox_dir/runtime"
  local s_state="$sandbox_dir/home/.local/state"
  local ready=0
  for _ in {1..80}; do
    if ! kill -0 "$daemon_pid" 2>/dev/null; then
      echo "FAIL: companion daemon exited prematurely" >&2
      cat "$s_logs/daemon.log" >&2
      return 1
    fi
    if [[ -S "$s_runtime/tomigarchy/companion.sock" && -f "$s_state/tomigarchy/snapshot.json" ]]; then
      ready=1
      break
    fi
    sleep 0.25
  done

  if (( ! ready )); then
    echo "FAIL: companion daemon did not create socket/snapshot within timeout" >&2
    cat "$s_logs/daemon.log" >&2
    kill -TERM "$daemon_pid" 2>/dev/null || true
    return 1
  fi

  echo "SANDBOX_DAEMON_PID=$daemon_pid" >> "$env_file"
}

start_omarchy_shell() {
  local sandbox_dir="$1"
  local env_file="$sandbox_dir/base.env"
  local s_logs="$sandbox_dir/logs"

  run_in_sandbox_env "$env_file" quickshell -n -p "$OMARCHY_PATH/shell" --no-color >"$s_logs/quickshell.log" 2>&1 &
  local shell_pid=$!

  local ready=0
  for _ in {1..60}; do
    if ! kill -0 "$shell_pid" 2>/dev/null; then
      echo "FAIL: omarchy-shell (quickshell) exited prematurely" >&2
      cat "$s_logs/quickshell.log" >&2
      return 1
    fi
    if run_in_sandbox_env "$env_file" "$OMARCHY_PATH/bin/omarchy-shell" shell ping >/dev/null 2>&1; then
      ready=1
      break
    fi
    sleep 0.25
  done

  if (( ! ready )); then
    echo "FAIL: omarchy-shell IPC did not respond to ping within timeout" >&2
    cat "$s_logs/quickshell.log" >&2
    kill -TERM "$shell_pid" 2>/dev/null || true
    return 1
  fi

  echo "SANDBOX_SHELL_PID=$shell_pid" >> "$env_file"
}

collect_artifacts() {
  local sandbox_dir="$1"
  local dest_dir="$2"
  mkdir -p "$dest_dir"
  [[ -d "$sandbox_dir/logs" ]] && cp -a "$sandbox_dir/logs/." "$dest_dir/" 2>/dev/null || true
  [[ -d "$sandbox_dir/screenshots" ]] && cp -a "$sandbox_dir/screenshots" "$dest_dir/" 2>/dev/null || true
  [[ -f "$sandbox_dir/home/.local/state/tomigarchy/snapshot.json" ]] && \
    cp -a "$sandbox_dir/home/.local/state/tomigarchy/snapshot.json" "$dest_dir/snapshot.json" 2>/dev/null || true
}

stop_sandbox_processes() {
  local env_file="$1"
  [[ -f "$env_file" ]] || return 0
  local pids=()
  local key val
  while IFS='=' read -r key val; do
    case "$key" in
      SANDBOX_SHELL_PID|SANDBOX_DAEMON_PID|SANDBOX_COMPOSITOR_PID)
        [[ -n "$val" ]] && pids+=("$val")
        ;;
    esac
  done < "$env_file"

  for pid in "${pids[@]}"; do
    if kill -0 "$pid" 2>/dev/null; then
      kill -TERM "$pid" 2>/dev/null || true
    fi
  done
  for _ in {1..20}; do
    local any_alive=0
    for pid in "${pids[@]}"; do
      if kill -0 "$pid" 2>/dev/null; then
        any_alive=1
      fi
    done
    (( any_alive == 0 )) && break
    sleep 0.1
  done
  for pid in "${pids[@]}"; do
    if kill -0 "$pid" 2>/dev/null; then
      kill -KILL "$pid" 2>/dev/null || true
    fi
  done
}

# Parse options
SESSION_NAME="default"
WITH_DAEMON=0
WITH_SHELL=0
SCENARIO_FILE=""
LIVE_PROVIDER=""
OUTPUT_MODE="1920x1080@60Hz"
OUTPUT_SCALE="1"
COMPOSITOR="auto"
ARTIFACTS_DIR=""
KEEP_DIR=0
KEEP_ARTIFACTS=0
CMD_ARGS=()

while (( $# > 0 )); do
  case "$1" in
    --session) SESSION_NAME="$2"; shift 2 ;;
    --with-daemon) WITH_DAEMON=1; shift ;;
    --with-shell) WITH_SHELL=1; shift ;;
    --scenario) SCENARIO_FILE="$2"; shift 2 ;;
    --live-provider) LIVE_PROVIDER="$2"; shift 2 ;;
    --output-mode) OUTPUT_MODE="$2"; shift 2 ;;
    --output-scale) OUTPUT_SCALE="$2"; shift 2 ;;
    --compositor) COMPOSITOR="$2"; shift 2 ;;
    --artifacts-dir) ARTIFACTS_DIR="$2"; shift 2 ;;
    --keep) KEEP_DIR=1; shift ;;
    --keep-artifacts) KEEP_ARTIFACTS=1; shift ;;
    --) shift; CMD_ARGS=("$@"); break ;;
    *) CMD_ARGS+=("$1"); shift ;;
  esac
done

case "$SUBCMD" in
  run)
    if (( ${#CMD_ARGS[@]} == 0 )); then
      echo "FAIL: 'run' requires a command after --" >&2
      usage >&2
      exit 2
    fi
    SANDBOX_DIR=$(mktemp -d /tmp/tg-sandbox-XXXXXX)
    RUN_EXIT=0
    cleanup_run() {
      stop_sandbox_processes "$SANDBOX_DIR/base.env"
      if [[ -n "$ARTIFACTS_DIR" ]]; then
        collect_artifacts "$SANDBOX_DIR" "$ARTIFACTS_DIR"
      fi
      if (( RUN_EXIT != 0 )); then
        if [[ -z "$ARTIFACTS_DIR" ]]; then
          collect_artifacts "$SANDBOX_DIR" "$SANDBOX_DIR/artifacts"
          echo "Verification Sandbox failed (exit $RUN_EXIT). Diagnostic bundle preserved at: $SANDBOX_DIR/artifacts" >&2
          KEEP_DIR=1
        else
          echo "Verification Sandbox failed (exit $RUN_EXIT). Diagnostic bundle saved to: $ARTIFACTS_DIR" >&2
        fi
      fi
      if (( ! KEEP_DIR )); then
        rm -rf -- "$SANDBOX_DIR"
      fi
    }
    trap cleanup_run EXIT

    seed_sandbox_env "$SANDBOX_DIR" "$LIVE_PROVIDER" "$SCENARIO_FILE"
    start_compositor "$SANDBOX_DIR" "$COMPOSITOR" "$OUTPUT_MODE" "$OUTPUT_SCALE"
    (( WITH_DAEMON )) && start_daemon "$SANDBOX_DIR"
    (( WITH_SHELL )) && start_omarchy_shell "$SANDBOX_DIR"

    run_in_sandbox_env "$SANDBOX_DIR/base.env" "${CMD_ARGS[@]}" || RUN_EXIT=$?
    exit "$RUN_EXIT"
    ;;

  up)
    SESSION_DIR="$SESSIONS_ROOT/$SESSION_NAME"
    if [[ -f "$SESSION_DIR/base.env" ]]; then
      echo "Session '$SESSION_NAME' already exists at $SESSION_DIR (run 'down --session $SESSION_NAME' first)" >&2
      exit 1
    fi
    mkdir -p "$SESSION_DIR"
    if ! seed_sandbox_env "$SESSION_DIR" "$LIVE_PROVIDER" "$SCENARIO_FILE" \
      || ! start_compositor "$SESSION_DIR" "$COMPOSITOR" "$OUTPUT_MODE" "$OUTPUT_SCALE" \
      || { (( WITH_DAEMON )) && ! start_daemon "$SESSION_DIR"; } \
      || { (( WITH_SHELL )) && ! start_omarchy_shell "$SESSION_DIR"; }; then
      stop_sandbox_processes "$SESSION_DIR/base.env"
      rm -rf -- "$SESSION_DIR"
      exit 1
    fi
    echo "Verification Sandbox session '$SESSION_NAME' is up: $SESSION_DIR"
    cat "$SESSION_DIR/base.env" | grep -E '^(SANDBOX_DIR|SANDBOX_COMPOSITOR|WAYLAND_DISPLAY|SANDBOX_.*_PID)='
    ;;

  exec)
    SESSION_DIR="$SESSIONS_ROOT/$SESSION_NAME"
    [[ -f "$SESSION_DIR/base.env" ]] || { echo "FAIL: session '$SESSION_NAME' not found" >&2; exit 1; }
    (( ${#CMD_ARGS[@]} > 0 )) || { echo "FAIL: 'exec' requires a command" >&2; exit 2; }
    run_in_sandbox_env "$SESSION_DIR/base.env" "${CMD_ARGS[@]}"
    ;;

  screenshot)
    SESSION_DIR="$SESSIONS_ROOT/$SESSION_NAME"
    [[ -f "$SESSION_DIR/base.env" ]] || { echo "FAIL: session '$SESSION_NAME' not found" >&2; exit 1; }
    OUT_PATH="${CMD_ARGS[0]:-$SESSION_DIR/screenshots/shot-$(date +%Y%m%d-%H%M%S).png}"
    mkdir -p "$(dirname -- "$OUT_PATH")"
    run_in_sandbox_env "$SESSION_DIR/base.env" grim "$OUT_PATH"
    echo "$OUT_PATH"
    ;;

  status)
    SESSION_DIR="$SESSIONS_ROOT/$SESSION_NAME"
    [[ -f "$SESSION_DIR/base.env" ]] || { echo "Session '$SESSION_NAME': stopped"; exit 1; }
    echo "Session '$SESSION_NAME': $SESSION_DIR"
    while IFS='=' read -r k v; do
      case "$k" in
        SANDBOX_COMPOSITOR_PID|SANDBOX_DAEMON_PID|SANDBOX_SHELL_PID)
          if kill -0 "$v" 2>/dev/null; then
            echo "  $k=$v (running)"
          else
            echo "  $k=$v (exited)"
          fi
          ;;
        SANDBOX_COMPOSITOR|WAYLAND_DISPLAY)
          echo "  $k=$v"
          ;;
      esac
    done < "$SESSION_DIR/base.env"
    ;;

  down)
    SESSION_DIR="$SESSIONS_ROOT/$SESSION_NAME"
    [[ -d "$SESSION_DIR" ]] || { echo "Session '$SESSION_NAME' not found"; exit 0; }
    stop_sandbox_processes "$SESSION_DIR/base.env"
    if [[ -n "$ARTIFACTS_DIR" ]]; then
      collect_artifacts "$SESSION_DIR" "$ARTIFACTS_DIR"
    fi
    if (( KEEP_ARTIFACTS )); then
      collect_artifacts "$SESSION_DIR" "$SESSION_DIR/artifacts"
      echo "Session '$SESSION_NAME' stopped; artifacts preserved at $SESSION_DIR/artifacts"
    else
      rm -rf -- "$SESSION_DIR"
      echo "Session '$SESSION_NAME' stopped and cleaned up"
    fi
    ;;

  list)
    if [[ ! -d "$SESSIONS_ROOT" ]]; then
      echo "(no active Verification Sandbox sessions)"
      exit 0
    fi
    ls -1 "$SESSIONS_ROOT" 2>/dev/null || true
    ;;

  *)
    echo "Unknown subcommand: $SUBCMD" >&2
    usage >&2
    exit 2
    ;;
esac
