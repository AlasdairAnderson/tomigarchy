// Pure JS helpers for plugin-local workspace developer shortcut command generation.
.pragma library
.import "SessionState.js" as SessionState

var DIR_GUARD = '[[ -n "$DIR" && -d "$DIR" ]] || exit 1; ';

var TERMINAL_FALLBACK_HELPER =
  'run_term_cmd() { ' +
    'local dir="$1"; local term_cmd="$2"; shift 2; ' +
    'local bin="${term_cmd%% *}"; local base="${bin##*/}"; ' +
    'if [[ $# -eq 0 ]]; then (cd "$dir" && setsid -f bash -lc "$term_cmd" >/dev/null 2>&1); return 0; fi; ' +
    'case "$base" in ' +
      'xdg-terminal-exec|foot|kitty) (cd "$dir" && setsid -f bash -c \'OV="$1"; shift; eval "exec $OV \\"\\$@\\""\' _ "$term_cmd" "$@" >/dev/null 2>&1) ;; ' +
      'gnome-terminal) (cd "$dir" && setsid -f bash -c \'OV="$1"; shift; eval "exec $OV -- \\"\\$@\\""\' _ "$term_cmd" "$@" >/dev/null 2>&1) ;; ' +
      '*) (cd "$dir" && setsid -f bash -c \'OV="$1"; shift; eval "exec $OV -e \\"\\$@\\""\' _ "$term_cmd" "$@" >/dev/null 2>&1) ;; ' +
    'esac; ' +
  '}; ' +
  'launch_in_term() { ' +
    'local dir="$1"; shift; local term_ov="$1"; shift; ' +
    'if [[ -n "$term_ov" ]]; then run_term_cmd "$dir" "$term_ov" "$@"; return 0; fi; ' +
    'if command -v xdg-terminal-exec >/dev/null 2>&1; then (cd "$dir" && setsid -f xdg-terminal-exec "$@" >/dev/null 2>&1); ' +
    'elif [[ -n "${TERMINAL:-}" ]] && command -v "${TERMINAL%% *}" >/dev/null 2>&1; then run_term_cmd "$dir" "$TERMINAL" "$@"; ' +
    'elif command -v ghostty >/dev/null 2>&1; then ' +
      'if [[ $# -gt 0 ]]; then setsid -f ghostty --working-directory="$dir" -e "$@" >/dev/null 2>&1; ' +
      'else setsid -f ghostty --working-directory="$dir" >/dev/null 2>&1; fi; ' +
    'elif command -v alacritty >/dev/null 2>&1; then ' +
      'if [[ $# -gt 0 ]]; then setsid -f alacritty --working-directory "$dir" -e "$@" >/dev/null 2>&1; ' +
      'else setsid -f alacritty --working-directory "$dir" >/dev/null 2>&1; fi; ' +
    'elif command -v kitty >/dev/null 2>&1; then setsid -f kitty --directory "$dir" "$@" >/dev/null 2>&1; ' +
    'elif command -v foot >/dev/null 2>&1; then setsid -f foot --working-directory="$dir" "$@" >/dev/null 2>&1; ' +
    'else return 1; ' +
    'fi; ' +
  '}; ' +
  'launch_app_or_tui() { ' +
    'local dir="$1"; local cmd="$2"; local term_ov="$3"; local tui_pat="$4"; ' +
    'local bin="${cmd%% *}"; local base="${bin##*/}"; ' +
    'if [[ "$base" =~ ^($tui_pat)$ ]]; then ' +
      'launch_in_term "$dir" "$term_ov" bash -lc \'eval "$1 \\"\\$2\\""\' _ "$cmd" "$dir"; ' +
    'else ' +
      '(cd "$dir" && setsid -f bash -lc \'eval "$1 \\"\\$2\\""\' _ "$cmd" "$dir" >/dev/null 2>&1); ' +
    'fi; ' +
  '}; ';

var COPY_CLIPBOARD_SCRIPT =
  'VAL="$1"; ' +
  'if command -v wl-copy >/dev/null 2>&1; then printf "%s" "$VAL" | wl-copy; ' +
  'elif command -v xclip >/dev/null 2>&1; then printf "%s" "$VAL" | xclip -selection clipboard; ' +
  'elif command -v xsel >/dev/null 2>&1; then printf "%s" "$VAL" | xsel --clipboard --input; ' +
  'fi';

var SHORTCUT_BUILDERS = {
  open_terminal: function(ctx) {
    var script =
      'DIR="$1"; OV="$2"; ' +
      DIR_GUARD +
      TERMINAL_FALLBACK_HELPER +
      'launch_in_term "$DIR" "$OV"';
    return ["bash", "-c", script, "open-terminal", ctx.workspaceDir, ctx.overrideStr];
  },

  open_editor: function(ctx) {
    var script =
      'DIR="$1"; OV="$2"; TERM_OV="$3"; ' +
      DIR_GUARD +
      TERMINAL_FALLBACK_HELPER +
      'ED="${OV:-${VISUAL:-${EDITOR:-}}}"; ' +
      'if [[ -z "$ED" ]]; then ' +
        'if command -v code >/dev/null 2>&1; then ED="code"; ' +
        'elif command -v nvim >/dev/null 2>&1; then ED="nvim"; fi; ' +
      'fi; ' +
      'if [[ -n "$ED" ]]; then launch_app_or_tui "$DIR" "$ED" "$TERM_OV" "nvim|vim|vi|nano|hx|helix|micro"; fi';
    return ["bash", "-c", script, "open-editor", ctx.workspaceDir, ctx.overrideStr, ctx.terminalOverride];
  },

  open_file_manager: function(ctx) {
    var script =
      'DIR="$1"; OV="$2"; TERM_OV="$3"; ' +
      DIR_GUARD +
      TERMINAL_FALLBACK_HELPER +
      'if [[ -n "$OV" ]]; then ' +
        'launch_app_or_tui "$DIR" "$OV" "$TERM_OV" "yazi|ranger|lf|mc|nnn|vifm|broot"; ' +
      'else ' +
        'setsid -f xdg-open "$DIR" >/dev/null 2>&1; ' +
      'fi';
    return ["bash", "-c", script, "open-file-manager", ctx.workspaceDir, ctx.overrideStr, ctx.terminalOverride];
  },

  open_diff: function(ctx) {
    var raw = ctx.rawOverride;
    if (raw && typeof raw === "object" && (Array.isArray(raw) || typeof raw.length === "number")) {
      var parts = SessionState.toList(raw);
      var cleanParts = [];
      for (var p = 0; p < parts.length; p++) {
        if (typeof parts[p] === "string" && parts[p].trim() !== "") {
          cleanParts.push(parts[p].trim());
        }
      }
      if (cleanParts.length === 0) return [];
      var arrScript =
        'DIR="$1"; shift; ' + DIR_GUARD +
        '(cd "$DIR" && setsid -f "$@" >/dev/null 2>&1)';
      return ["bash", "-c", arrScript, "open-diff", ctx.workspaceDir].concat(cleanParts);
    }
    if (ctx.overrideStr === "") return [];
    var binary = ctx.overrideStr.split(/\s+/)[0].split("/").pop();
    // Shortcuts work before Settings loads. The launcher contract test checks every catalog entry.
    var interactive = ["lazygit", "gitui", "tig"].indexOf(binary) !== -1;
    var strScript =
      'DIR="$1"; OV="$2"; TERM_OV="$3"; ' +
      DIR_GUARD +
      (interactive
        ? TERMINAL_FALLBACK_HELPER + 'launch_in_term "$DIR" "$TERM_OV" bash -lc "$OV"'
        : '(cd "$DIR" && setsid -f bash -lc "$OV" >/dev/null 2>&1)');
    return ["bash", "-c", strScript, "open-diff", ctx.workspaceDir, ctx.overrideStr, ctx.terminalOverride];
  },

  copy_workspace_path: function(ctx) {
    return ["bash", "-c", COPY_CLIPBOARD_SCRIPT, "copy_workspace_path", ctx.workspaceDir];
  },

  copy_chat_id: function(ctx) {
    return ["bash", "-c", COPY_CLIPBOARD_SCRIPT, "copy_chat_id", ctx.chatId];
  }
};

function buildWorkspaceShortcutCommand(actionId, options) {
  var builder = Object.prototype.hasOwnProperty.call(SHORTCUT_BUILDERS, actionId)
    ? SHORTCUT_BUILDERS[actionId]
    : null;
  if (!builder) return [];
  var opts = options && typeof options === "object" ? options : {};
  var rawOverride = opts.overrideCmd;
  return builder({
    workspaceDir: typeof opts.workspaceDir === "string" ? opts.workspaceDir : "",
    overrideStr: typeof rawOverride === "string" ? rawOverride.trim() : "",
    rawOverride: rawOverride,
    chatId: typeof opts.chatId === "string" ? opts.chatId : "",
    terminalOverride: typeof opts.terminalOverride === "string" ? opts.terminalOverride.trim() : ""
  });
}
