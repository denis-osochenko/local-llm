# lib.sh — shared helpers for the win command tests. Plain bash 3.2, POSIX tools only.
#
# Sourced by test_*.sh. Provides:
#   setup_fakes  — fresh $FAKE_BIN dir + empty $FAKE_LOG; fakes first on PATH
#   run_cmd      — run a command, capture $OUT / $ERR / $RC
#   assert_eq / assert_contains / assert_not_contains
#   run_tests    — run each test fn in a subshell; print PASS/FAIL + summary

FAKE_STATE_FILE=$(mktemp "${TMPDIR:-/tmp}/win-fake-state.XXXXXX") || exit 1

cleanup_fakes() {
  [ -n "${FAKE_STATE_FILE:-}" ] || return 0
  while IFS= read -r dir; do
    rm -rf "$dir"
  done < "$FAKE_STATE_FILE"
  rm -f "$FAKE_STATE_FILE"
  FAKE_STATE_FILE=""
}

setup_fakes() {
  FAKE_DIR=$(mktemp -d "${TMPDIR:-/tmp}/win-fakes.XXXXXX") || return 1
  FAKE_BIN="$FAKE_DIR/bin"
  FAKE_LOG="$FAKE_DIR/log"
  mkdir -p "$FAKE_BIN"
  : > "$FAKE_LOG"
  PATH="$FAKE_BIN:$PATH"
  export PATH FAKE_BIN FAKE_LOG FAKE_EFI_LIST FAKE_SLOTS FAKE_UID FAKE_CURL_RC FAKE_EFI_SET_RC FAKE_SYSTEMD_RUN_RC FAKE_SSH_RC
  printf '%s\n' "$FAKE_DIR" >> "$FAKE_STATE_FILE"

  cat > "$FAKE_BIN/efibootmgr" <<'FAKE'
#!/bin/bash
printf '%s\n' "efibootmgr $*" >> "$FAKE_LOG"
if [ "$#" -eq 0 ]; then
  printf '%s\n' "$FAKE_EFI_LIST"
  exit 0
fi
exit "${FAKE_EFI_SET_RC:-0}"
FAKE

  cat > "$FAKE_BIN/curl" <<'FAKE'
#!/bin/bash
printf '%s\n' "curl $*" >> "$FAKE_LOG"
if [ "${FAKE_CURL_RC:-0}" -eq 0 ]; then
  printf '%s\n' "$FAKE_SLOTS"
fi
exit "${FAKE_CURL_RC:-0}"
FAKE

  cat > "$FAKE_BIN/systemd-run" <<'FAKE'
#!/bin/bash
printf '%s\n' "systemd-run $*" >> "$FAKE_LOG"
exit "${FAKE_SYSTEMD_RUN_RC:-0}"
FAKE

  cat > "$FAKE_BIN/id" <<'FAKE'
#!/bin/bash
printf '%s\n' "${FAKE_UID:-0}"
FAKE

  cat > "$FAKE_BIN/sudo" <<'FAKE'
#!/bin/bash
printf '%s\n' "sudo $*" >> "$FAKE_LOG"
exec env FAKE_UID=0 "$@"
FAKE

  cat > "$FAKE_BIN/ssh" <<'FAKE'
#!/bin/bash
printf '%s\n' "ssh $*" >> "$FAKE_LOG"
exit "${FAKE_SSH_RC:-0}"
FAKE

  for f in efibootmgr curl systemd-run id sudo ssh; do
    chmod 755 "$FAKE_BIN/$f"
  done

  # A fake that does not shadow the real command means a test would hit the
  # real box (sudo reboot!). Refuse to run with broken fakes.
  for f in efibootmgr curl systemd-run id sudo ssh; do
    [ "$(command -v "$f")" = "$FAKE_BIN/$f" ] || return 1
  done
}

run_cmd() {
  local out_file err_file
  out_file=$(mktemp "${TMPDIR:-/tmp}/win-out.XXXXXX")
  err_file=$(mktemp "${TMPDIR:-/tmp}/win-err.XXXXXX")
  "$@" >"$out_file" 2>"$err_file"
  RC=$?
  OUT=$(cat "$out_file")
  ERR=$(cat "$err_file")
  rm -f "$out_file" "$err_file"
}

CURRENT_TEST=""
FAILURES=0

assert_fail() {
  printf 'FAIL %s: %s\n' "$CURRENT_TEST" "$1"
  FAILURES=$((FAILURES + 1))
}

# assert_eq <expected> <actual> <msg>
assert_eq() {
  if [ "$1" != "$2" ]; then
    assert_fail "$3 (expected: [$1], got: [$2])"
  fi
}

# assert_contains <haystack> <needle> <msg>
assert_contains() {
  case $1 in
    *"$2"*) ;;
    *) assert_fail "$3 (missing: [$2])" ;;
  esac
}

# assert_not_contains <haystack> <needle> <msg>
assert_not_contains() {
  case $1 in
    *"$2"*) assert_fail "$3 (unexpected: [$2])" ;;
  esac
}

# run_tests <fn>... — each test in a subshell; exit 1 if any failed
run_tests() {
  local t total=0 failed=0
  for t in "$@"; do
    total=$((total + 1))
    if (
      CURRENT_TEST=$t
      FAILURES=0
      "$t"
      [ "$FAILURES" -eq 0 ]
    ); then
      printf 'PASS %s\n' "$t"
    else
      printf 'FAIL %s\n' "$t"
      failed=$((failed + 1))
    fi
  done
  printf '%d passed, %d failed\n' $((total - failed)) "$failed"
  [ "$failed" -eq 0 ]
}
