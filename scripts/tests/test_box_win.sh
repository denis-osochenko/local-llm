#!/bin/bash
# Tests for scripts/box/win (the box-side `win` command).
# Run: /bin/bash scripts/tests/test_box_win.sh

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd) || exit 1
repo_root=$(CDPATH= cd -- "$here/../.." && pwd) || exit 1
. "$here/lib.sh"
trap cleanup_fakes EXIT

WIN="$repo_root/scripts/box/win"

# Default fixture: real newlines and a tab, as printed by efibootmgr.
FAKE_EFI_LIST="BootCurrent: 0000
BootOrder: 0000,0002
Boot0000* Ubuntu	HD(1,GPT,...)/\EFI\ubuntu\shimx64.efi
Boot0002* Windows Boot Manager	HD(1,GPT,...)/\EFI\Microsoft\Boot\bootmgfw.efi"
export FAKE_EFI_LIST

# Per-test fixture setup: fresh fakes, idle server, readable key file.
box_setup() {
  setup_fakes || exit 1
  export FAKE_SLOTS='[{"id":0,"is_processing":false}]'
  KEYFILE="$FAKE_DIR/keyfile"
  printf 'testkey' > "$KEYFILE"
  export WIN_KEY_FILE="$KEYFILE"
}

box_run() {
  run_cmd "$WIN" "$@"
}

log_contents() {
  cat "$FAKE_LOG"
}

test_reboots_into_windows() {
  box_setup
  box_run
  assert_eq 0 "$RC" "reboot: exit 0"
  assert_contains "$OUT" "Rebooting into Windows in 1 s" "reboot: prints schedule message"
  local log n1 n2 order
  log=$(log_contents)
  assert_contains "$log" "efibootmgr --bootnext 0002" "sets BootNext to the Windows entry"
  assert_contains "$log" "systemd-run --on-active=1 --timer-property=AccuracySec=100ms /usr/bin/systemctl reboot" "schedules the reboot"
  assert_contains "$log" "curl" "checks the llama server"
  assert_contains "$log" "Authorization: Bearer testkey" "sends the API key"
  n1=$(grep -n 'efibootmgr --bootnext 0002' "$FAKE_LOG" | sed -n 's/:.*//p')
  n2=$(grep -n 'systemd-run --on-active=' "$FAKE_LOG" | sed -n 's/:.*//p')
  if [ -n "$n1" ] && [ -n "$n2" ] && [ "$n2" -gt "$n1" ]; then order=ok; else order=bad; fi
  assert_eq ok "$order" "reboot is scheduled after BootNext is set"
}

test_entry_not_hardcoded() {
  box_setup
  FAKE_EFI_LIST="BootCurrent: 0000
BootOrder: 0000,0005
Boot0000* Ubuntu	HD(1,GPT,...)/\EFI\ubuntu\shimx64.efi
Boot0005* Windows Boot Manager	HD(1,GPT,...)/\EFI\Microsoft\Boot\bootmgfw.efi"
  export FAKE_EFI_LIST
  box_run
  assert_eq 0 "$RC" "entry 0005: exit 0"
  assert_contains "$(log_contents)" "efibootmgr --bootnext 0005" "entry number comes from efibootmgr, not hardcoded"
}

test_inactive_entry() {
  box_setup
  FAKE_EFI_LIST="BootCurrent: 0000
BootOrder: 0000,0002
Boot0000* Ubuntu	HD(1,GPT,...)/\EFI\ubuntu\shimx64.efi
Boot0002  Windows Boot Manager	HD(1,GPT,...)/\EFI\Microsoft\Boot\bootmgfw.efi"
  export FAKE_EFI_LIST
  box_run
  assert_eq 0 "$RC" "inactive entry: exit 0"
  assert_contains "$(log_contents)" "efibootmgr --bootnext 0002" "finds the entry without the * flag"
}

test_refuses_when_busy() {
  box_setup
  FAKE_SLOTS='[{"id":0,"is_processing":true}]'
  export FAKE_SLOTS
  box_run
  assert_eq 1 "$RC" "busy: exit 1"
  local log
  log=$(log_contents)
  assert_not_contains "$log" "--bootnext" "busy: no BootNext set"
  assert_not_contains "$log" "systemd-run" "busy: no reboot scheduled"
  assert_contains "$ERR" "-f" "busy: tells the user about -f"
}

test_busy_pretty_multislot() {
  box_setup
  FAKE_SLOTS='[
  {
    "id": 0,
    "is_processing": false
  },
  {
    "id": 1,
    "is_processing": true
  }
]'
  export FAKE_SLOTS
  box_run
  assert_eq 1 "$RC" "pretty-printed busy slot: exit 1"
  local log
  log=$(log_contents)
  assert_not_contains "$log" "systemd-run" "pretty-printed busy slot: no reboot"
  assert_not_contains "$log" "--bootnext" "pretty-printed busy slot: no BootNext set"
}

test_force_skips_busy_check() {
  box_setup
  FAKE_SLOTS='[{"id":0,"is_processing":true}]'
  export FAKE_SLOTS
  box_run -f
  assert_eq 0 "$RC" "force: exit 0"
  local log
  log=$(log_contents)
  assert_contains "$log" "efibootmgr --bootnext 0002" "force: BootNext set"
  assert_contains "$log" "systemd-run" "force: reboot scheduled"
  assert_not_contains "$log" "curl" "force: busy check skipped"
}

test_server_down_carries_on() {
  box_setup
  FAKE_CURL_RC=22
  export FAKE_CURL_RC
  box_run
  assert_eq 0 "$RC" "server down: still reboots"
  local log state
  log=$(log_contents)
  assert_contains "$log" "systemd-run" "server down: reboot scheduled"
  if [ -n "$ERR" ]; then state=nonempty; else state=empty; fi
  assert_eq nonempty "$state" "server down: warns on stderr"
}

test_key_unreadable_carries_on() {
  box_setup
  WIN_KEY_FILE=/nonexistent
  export WIN_KEY_FILE
  box_run
  assert_eq 0 "$RC" "key unreadable: still reboots"
  assert_contains "$(log_contents)" "systemd-run" "key unreadable: reboot scheduled"
}

test_no_windows_entry() {
  box_setup
  FAKE_EFI_LIST="BootCurrent: 0000
BootOrder: 0000
Boot0000* Ubuntu	HD(1,GPT,...)/\EFI\ubuntu\shimx64.efi"
  export FAKE_EFI_LIST
  box_run
  assert_eq 1 "$RC" "no Windows entry: exit 1"
  local log
  log=$(log_contents)
  assert_not_contains "$log" "--bootnext" "no Windows entry: no BootNext set"
  assert_not_contains "$log" "systemd-run" "no Windows entry: no reboot"
  assert_contains "$ERR" "Windows Boot Manager" "no Windows entry: names the missing entry"
}

test_bootnext_failure_no_reboot() {
  box_setup
  FAKE_EFI_SET_RC=1
  export FAKE_EFI_SET_RC
  box_run
  assert_eq 1 "$RC" "bootnext failure: exit 1"
  assert_not_contains "$(log_contents)" "systemd-run" "bootnext failure: no reboot"
}

test_reboot_schedule_failure() {
  box_setup
  FAKE_SYSTEMD_RUN_RC=1
  export FAKE_SYSTEMD_RUN_RC
  box_run
  assert_eq 1 "$RC" "schedule failure: exit 1"
  local state
  if [ -n "$ERR" ]; then state=nonempty; else state=empty; fi
  assert_eq nonempty "$state" "schedule failure: error on stderr"
  assert_not_contains "$OUT" "Rebooting into Windows" "schedule failure: no success message"
  assert_contains "$(log_contents)" "efibootmgr --delete-bootnext" "schedule failure: BootNext cleared"
}

test_dry_run_changes_nothing() {
  box_setup
  box_run -n
  assert_eq 0 "$RC" "dry run: exit 0"
  assert_contains "$OUT" "0002" "dry run: prints the entry number"
  assert_contains "$OUT" "busy state: not busy" "dry run: reports the busy state"
  local log
  log=$(log_contents)
  assert_not_contains "$log" "--bootnext" "dry run: no BootNext set"
  assert_not_contains "$log" "systemd-run" "dry run: no reboot"
}

test_dry_run_server_down() {
  box_setup
  FAKE_CURL_RC=22
  export FAKE_CURL_RC
  box_run -n
  assert_eq 0 "$RC" "dry run, server down: exit 0"
  assert_contains "$OUT" "busy state: unknown (curl exit 22)" "dry run, server down: reports unknown state"
}

test_dry_run_no_key() {
  box_setup
  WIN_KEY_FILE=/nonexistent
  export WIN_KEY_FILE
  box_run -n
  assert_eq 0 "$RC" "dry run, no key: exit 0"
  assert_contains "$OUT" "busy state: unknown (no API key)" "dry run, no key: reports unknown state"
  local state
  if [ -n "$ERR" ]; then state=nonempty; else state=empty; fi
  assert_eq nonempty "$state" "dry run, no key: warns on stderr"
}

test_dry_run_busy() {
  box_setup
  FAKE_SLOTS='[{"id":0,"is_processing":true}]'
  export FAKE_SLOTS
  box_run -n
  assert_eq 1 "$RC" "dry run, busy: exit 1"
  assert_contains "$OUT" "0002" "dry run, busy: prints the entry number"
  assert_contains "$OUT" "busy state: busy" "dry run, busy: reports busy"
  local log
  log=$(log_contents)
  assert_not_contains "$log" "--bootnext" "dry run, busy: no BootNext set"
  assert_not_contains "$log" "systemd-run" "dry run, busy: no reboot"
}

test_combined_flags() {
  box_setup
  FAKE_SLOTS='[{"id":0,"is_processing":true}]'
  export FAKE_SLOTS
  box_run -nf
  assert_eq 0 "$RC" "combined -nf: exit 0"
  local log
  log=$(log_contents)
  assert_contains "$OUT" "busy state: not checked (-f)" "combined -nf: reports unchecked busy state"
  assert_not_contains "$log" "curl" "combined -nf: no busy check"
  assert_not_contains "$log" "--bootnext" "combined -nf: no BootNext set"
  assert_not_contains "$log" "systemd-run" "combined -nf: no reboot"
}

test_reexecs_with_sudo() {
  box_setup
  FAKE_UID=1000
  export FAKE_UID
  box_run -n
  assert_eq 0 "$RC" "sudo re-exec: exit 0"
  local first first_word
  first=$(head -n 1 "$FAKE_LOG")
  first_word=${first%% *}
  assert_eq sudo "$first_word" "re-exec: first external call is sudo"
  assert_contains "$first" "win -n" "re-exec: passes the original args"
}

test_unknown_option() {
  box_setup
  FAKE_UID=1000
  export FAKE_UID
  box_run -x
  assert_eq 2 "$RC" "unknown option: exit 2"
  assert_contains "$ERR" "usage" "unknown option: prints usage"
  assert_not_contains "$(log_contents)" "--bootnext" "unknown option: nothing changed"
  assert_not_contains "$(log_contents)" "sudo" "unknown option: no sudo"
}

test_positional_arg() {
  box_setup
  box_run extra
  assert_eq 2 "$RC" "positional arg: exit 2"
  assert_contains "$ERR" "usage" "positional arg: prints usage"
  assert_not_contains "$(log_contents)" "--bootnext" "positional arg: nothing changed"
}

test_help() {
  box_setup
  FAKE_UID=1000
  export FAKE_UID
  box_run -h
  assert_eq 0 "$RC" "help: exit 0"
  assert_contains "$OUT" "usage" "help: prints usage"
  assert_not_contains "$(log_contents)" "sudo" "help: no sudo"
}

run_tests \
  test_reboots_into_windows \
  test_entry_not_hardcoded \
  test_inactive_entry \
  test_refuses_when_busy \
  test_busy_pretty_multislot \
  test_force_skips_busy_check \
  test_server_down_carries_on \
  test_key_unreadable_carries_on \
  test_no_windows_entry \
  test_bootnext_failure_no_reboot \
  test_reboot_schedule_failure \
  test_dry_run_changes_nothing \
  test_dry_run_server_down \
  test_dry_run_no_key \
  test_dry_run_busy \
  test_combined_flags \
  test_reexecs_with_sudo \
  test_unknown_option \
  test_positional_arg \
  test_help
