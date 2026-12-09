#!/bin/bash
# Tests for scripts/mac/win (the Mac-side `win` wrapper over ssh).
# Run: /bin/bash scripts/tests/test_mac_win.sh

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
repo_root=$(CDPATH= cd -- "$here/../.." && pwd) || exit 1
. "$here/lib.sh"
unset WIN_HOST FAKE_SSH_RC
trap cleanup_fakes EXIT

WIN="$repo_root/scripts/mac/win"

log_contents() {
  cat "$FAKE_LOG"
}

test_forwards_args() {
  setup_fakes || exit 1
  run_cmd "$WIN" -n -f
  assert_eq 0 "$RC" "forwards args: exit 0"
  assert_eq "ssh -o ConnectTimeout=5 ubuntu-server win -n -f" "$(log_contents)" "forwards args: exact ssh line"
}

test_no_args() {
  setup_fakes || exit 1
  run_cmd "$WIN"
  assert_eq 0 "$RC" "no args: exit 0"
  assert_eq "ssh -o ConnectTimeout=5 ubuntu-server win" "$(log_contents)" "no args: exact ssh line"
}

test_host_override() {
  setup_fakes || exit 1
  WIN_HOST=otherbox
  export WIN_HOST
  run_cmd "$WIN"
  assert_eq 0 "$RC" "host override: exit 0"
  assert_contains "$(log_contents)" "otherbox win" "host override: ssh goes to WIN_HOST"
}

test_unreachable() {
  setup_fakes || exit 1
  FAKE_SSH_RC=255
  export FAKE_SSH_RC
  run_cmd "$WIN"
  assert_eq 255 "$RC" "unreachable: exit 255"
  assert_contains "$ERR" "box unreachable (off, or already in Windows?)" "unreachable: message on stderr"
}

test_refusal_passes_through() {
  setup_fakes || exit 1
  FAKE_SSH_RC=1
  export FAKE_SSH_RC
  run_cmd "$WIN"
  assert_eq 1 "$RC" "refusal: exit 1"
  assert_not_contains "$ERR" "unreachable" "refusal: no unreachable message"
}

run_tests \
  test_forwards_args \
  test_no_args \
  test_host_override \
  test_unreachable \
  test_refusal_passes_through
