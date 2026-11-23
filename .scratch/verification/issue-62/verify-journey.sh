#!/bin/bash
set -euo pipefail

OUT_DIR="$PWD/.scratch/verification/issue-62"
mkdir -p "$OUT_DIR"
NOTIFY_LOG="$OUT_DIR/notify-send.log"
rm -f "$NOTIFY_LOG"
touch "$NOTIFY_LOG"

# Intercept notify-send inside the isolated sandbox PATH ($SANDBOX_DIR/bin is first in omarchy-shell's PATH)
cat > "$SANDBOX_DIR/bin/notify-send" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >> "$NOTIFY_LOG"
exit 0
EOF
chmod +x "$SANDBOX_DIR/bin/notify-send"

SHELL_BIN="${OMARCHY_PATH:-/usr/share/omarchy}/bin/omarchy-shell"

echo "=== 1. Enable Tomigarchy bar widget & verify initial DND off ==="
PUT_RES=$("$SHELL_BIN" shell putBarWidget tomigarchy.companion '{}')
echo "putBarWidget: $PUT_RES"
sleep 1.0
INITIAL_DND=$("$SHELL_BIN" notifications isDnd)
echo "Initial DND: $INITIAL_DND"
[[ "$INITIAL_DND" == "off" ]] || { echo "FAIL: expected initial DND off, got $INITIAL_DND"; exit 1; }

echo "=== 2. Journey A: Detached Tomigarchy on focused monitor (3-bubble cap + +N overflow, 0 desktop notifications) ==="
"$SHELL_BIN" tomigarchy.companion detach
sleep 0.8

tomigarchy companion start --workspace="$PWD" --prompt="[approve] Run deployment check" >/dev/null
tomigarchy companion start --workspace="$PWD" --prompt="[question] Pick target environment" >/dev/null
tomigarchy companion start --workspace="$PWD" --prompt="[approve] Run database migration" >/dev/null
tomigarchy companion start --workspace="$PWD" --prompt="[fail] Run broken unit tests" >/dev/null
sleep 1.5

grim "$OUT_DIR/step-1-detached-overflow.png"

FOCUS_RES=$("$SHELL_BIN" tomigarchy.companion focusBubbleChoices)
echo "focusBubbleChoices: $FOCUS_RES"
[[ "$FOCUS_RES" == "ok" ]] || { echo "FAIL: expected focusBubbleChoices=ok, got $FOCUS_RES"; exit 1; }

# Also trigger a completed turn while detached on focused monitor
tomigarchy companion start --workspace="$PWD" --prompt="Summarize repository status" >/dev/null
sleep 1.0

DETACHED_NOTIF_COUNT=$(wc -l < "$NOTIFY_LOG")
echo "notify-send count while Detached on focused monitor: $DETACHED_NOTIF_COUNT"
[[ "$DETACHED_NOTIF_COUNT" -eq 0 ]] || { echo "FAIL: expected 0 desktop notifications while Detached on focused monitor"; cat "$NOTIFY_LOG"; exit 1; }

echo "=== 3. Journey B: Docked Tomigarchy (desktop notifications for attention & failed, silent for completed) ==="
"$SHELL_BIN" tomigarchy.companion dock
sleep 0.8

tomigarchy companion start --workspace="$PWD" --prompt="[fail] Docked build failure" >/dev/null
sleep 3.5
AFTER_DOCKED_FAIL=$(wc -l < "$NOTIFY_LOG")
echo "notify-send count after docked fail: $AFTER_DOCKED_FAIL"
[[ "$AFTER_DOCKED_FAIL" -eq 1 ]] || { echo "FAIL: expected 1 desktop notification after docked fail, got $AFTER_DOCKED_FAIL"; cat "$NOTIFY_LOG"; exit 1; }

tomigarchy companion start --workspace="$PWD" --prompt="[approve] Docked approval request" >/dev/null
sleep 3.5
AFTER_DOCKED_APPROVE=$(wc -l < "$NOTIFY_LOG")
echo "notify-send count after docked approval: $AFTER_DOCKED_APPROVE"
[[ "$AFTER_DOCKED_APPROVE" -eq 2 ]] || { echo "FAIL: expected 2 desktop notifications after docked approval, got $AFTER_DOCKED_APPROVE"; cat "$NOTIFY_LOG"; exit 1; }

tomigarchy companion start --workspace="$PWD" --prompt="Docked silent completion" >/dev/null
sleep 3.5
AFTER_DOCKED_COMP=$(wc -l < "$NOTIFY_LOG")
echo "notify-send count after docked completed: $AFTER_DOCKED_COMP"
[[ "$AFTER_DOCKED_COMP" -eq 2 ]] || { echo "FAIL: docked completed turn must stay silent, got $AFTER_DOCKED_COMP"; cat "$NOTIFY_LOG"; exit 1; }

echo "=== 4. Journey C: Desktop Do-Not-Disturb suppresses desktop notifications while avatar updates ==="
DND_ON=$("$SHELL_BIN" notifications setDnd on)
echo "DND set to: $DND_ON"
[[ "$DND_ON" == "on" ]] || { echo "FAIL: expected DND on, got $DND_ON"; exit 1; }

tomigarchy companion start --workspace="$PWD" --prompt="[approve] DND suppressed approval" >/dev/null
tomigarchy companion start --workspace="$PWD" --prompt="[fail] DND suppressed failure" >/dev/null
sleep 3.5

grim "$OUT_DIR/step-2-docked-dnd.png"

AFTER_DND=$(wc -l < "$NOTIFY_LOG")
echo "notify-send count after DND approval + fail: $AFTER_DND"
[[ "$AFTER_DND" -eq 2 ]] || { echo "FAIL: DND must suppress desktop notifications, got $AFTER_DND"; cat "$NOTIFY_LOG"; exit 1; }

"$SHELL_BIN" notifications setDnd off >/dev/null

echo "=== Recorded notify-send calls ==="
cat "$NOTIFY_LOG"
echo "=== LIVE E2E VERIFICATION PASSED ==="
