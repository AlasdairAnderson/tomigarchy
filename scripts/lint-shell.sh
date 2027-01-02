#!/usr/bin/env bash
set -euo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
case "$SCRIPT_PATH" in
  */*) SCRIPT_DIR="${SCRIPT_PATH%/*}" ;;
  *) SCRIPT_DIR="." ;;
esac
REPO_ROOT="$(cd -- "$SCRIPT_DIR/.." && pwd)"

REQUIRE_SHELLCHECK="${SHELLCHECK_REQUIRED:-0}"
TARGETS=()

while [ "$#" -gt 0 ]; do
  case "$1" in
    --require-shellcheck)
      REQUIRE_SHELLCHECK=1
      shift
      ;;
    --)
      shift
      while [ "$#" -gt 0 ]; do
        TARGETS+=("$1")
        shift
      done
      ;;
    -*)
      echo "ERROR: Unknown option: $1" >&2
      exit 2
      ;;
    *)
      TARGETS+=("$1")
      shift
      ;;
  esac
done

if [ "${#TARGETS[@]}" -eq 0 ]; then
  cd -- "$REPO_ROOT"
  while IFS= read -r candidate; do
    if [[ "$candidate" == *.sh ]]; then
      TARGETS+=("$candidate")
    elif [ -x "$candidate" ]; then
      IFS= read -r first_line < "$candidate" || first_line=""
      if [[ "$first_line" =~ ^#!.*(/|[[:space:]])(ba)?sh([[:space:]]|$) ]]; then
        TARGETS+=("$candidate")
      fi
    fi
  done < <(
    find . \
      \( -path './.git' -o -path './vendor' -o -path './.scratch' -o -name 'node_modules' \) -prune \
      -o -type f -print \
      | LC_ALL=C sort
  )

  # Strip leading "./" for cleaner output
  NORMALIZED=()
  for target in "${TARGETS[@]}"; do
    NORMALIZED+=("${target#./}")
  done
  TARGETS=("${NORMALIZED[@]}")
fi

if [ "${#TARGETS[@]}" -eq 0 ]; then
  echo "ERROR: No shell scripts found to lint." >&2
  exit 1
fi

STATUS=0

echo "Running bash -n on ${#TARGETS[@]} shell script(s):"
for script in "${TARGETS[@]}"; do
  echo "  - $script"
  if ! bash -n -- "$script"; then
    echo "FAIL: bash -n failed for $script" >&2
    STATUS=1
  fi
done

if command -v shellcheck >/dev/null 2>&1; then
  echo "Running shellcheck -S warning on ${#TARGETS[@]} shell script(s)..."
  if ! shellcheck -S warning -- "${TARGETS[@]}"; then
    STATUS=1
  fi
else
  if [ "$REQUIRE_SHELLCHECK" = "1" ]; then
    echo "ERROR: shellcheck is required (SHELLCHECK_REQUIRED=1) but not installed." >&2
    STATUS=1
  else
    echo "WARNING: shellcheck is not installed; skipping shellcheck static analysis (ran bash -n only)." >&2
  fi
fi

if [ "$STATUS" -ne 0 ]; then
  echo "Shell lint failed." >&2
  exit "$STATUS"
fi

echo "Shell lint passed."
