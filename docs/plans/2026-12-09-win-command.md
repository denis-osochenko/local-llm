# `win` command Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `win` reboots the box into Windows once, from the Mac (`~/.local/bin/win`) or at the box console (`/usr/local/bin/win`).

**Architecture:** All logic in the box script. The Mac script is a thin `ssh` wrapper. Plain-bash tests put fake binaries first on `PATH` and assert on a call log.

**Tech Stack:** bash, POSIX grep/sed, efibootmgr, systemd-run, curl.

**Spec:** `docs/superpowers/specs/2026-12-09-win-command-design.md`

## Global Constraints

- Both scripts and all tests run under macOS `/bin/bash` 3.2 (no associative arrays, no `${x,,}`, no `mapfile`, no `&>>`). Shebang `#!/bin/bash`.
- POSIX `grep`/`sed` only (no `grep -P`, no GNU-only `\+`/`\?`): box script runs on GNU tools, tests run on BSD tools.
- No new dependencies (no jq, no bats).
- Reboot command exactly: `systemd-run --on-active=3 /usr/bin/systemctl reboot`.
- Exit codes: 0 done / dry run ok, 1 refused or failed, 2 usage error; Mac wrapper adds 255 = unreachable.
- Do not commit; the coordinating session commits.

## Review Focus

1. `/slots` JSON pretty-printed (`"is_processing": true` with spaces/newlines) or with several slots, one busy → must refuse. Test in Task 1 (`test_busy_pretty_multislot`).
2. Windows entry inactive (`Boot0002  Windows Boot Manager`, no `*`) → still found. Test in Task 1 (`test_inactive_entry`).
3. Combined flags `-nf` → dry run that skips the busy check. Test in Task 1 (`test_combined_flags`).
4. Mac: box refusal (exit 1) must not print "unreachable"; only 255 does. Test in Task 2 (`test_refusal_passes_through`).
5. Wrong API key (`/slots` → 401, curl fails) → warn on stderr and carry on. Test in Task 1 (`test_server_down_carries_on`).

---

### Task 1: Box script + test harness — Model: local

**Files:**
- Create: `scripts/tests/lib.sh`
- Create: `scripts/tests/test_box_win.sh`
- Create: `scripts/box/win` (mode 755)

**Interfaces:**
- Produces `scripts/tests/lib.sh` (sourced by Task 2):
  - `setup_fakes` — creates temp dir `$FAKE_BIN`, log file `$FAKE_LOG` (empty), prepends `$FAKE_BIN` to `PATH`, writes fakes below. Call once per test (fresh state).
  - Fakes, each appends one line `"<name> $*"` to `$FAKE_LOG`:
    - `efibootmgr`: no args → print `$FAKE_EFI_LIST`, exit 0; with args → exit `${FAKE_EFI_SET_RC:-0}`.
    - `curl`: exit `${FAKE_CURL_RC:-0}`; when 0, print `$FAKE_SLOTS`.
    - `systemd-run`: exit 0.
    - `id`: print `${FAKE_UID:-0}` (not logged).
    - `sudo`: `exec env FAKE_UID=0 "$@"`.
    - `ssh`: exit `${FAKE_SSH_RC:-0}`.
  - `run_cmd <cmd> [args...]` — runs it, sets `$OUT` (stdout), `$ERR` (stderr), `$RC`.
  - `assert_eq <expected> <actual> <msg>`, `assert_contains <haystack> <needle> <msg>`, `assert_not_contains <haystack> <needle> <msg>` — on failure print `FAIL <current test>: <msg>` and mark failure.
  - `run_tests <fn>...` — runs each test function in a subshell, prints `PASS <fn>` / `FAIL <fn>`, final line `<n> passed, <m> failed`, exits 1 if any failed.
- Produces `scripts/box/win [-n] [-f] [-h]`; env overrides used only by tests: `WIN_KEY_FILE` (default `/etc/llama/api-key`), `WIN_SLOTS_URL` (default `http://127.0.0.1:8080/slots`).

Default fixture in tests: `FAKE_EFI_LIST` = `"BootCurrent: 0000\nBootOrder: 0000,0002\nBoot0000* Ubuntu\tHD(1,GPT,...)/\\EFI\\ubuntu\\shimx64.efi\nBoot0002* Windows Boot Manager\tHD(1,GPT,...)/\\EFI\\Microsoft\\Boot\\bootmgfw.efi"` (real newlines and tab), `FAKE_SLOTS='[{"id":0,"is_processing":false}]'`, `WIN_KEY_FILE` = a temp file containing `testkey`.

- [ ] **Step 1: Write `lib.sh` and the failing tests in `test_box_win.sh`**

Tests (`WIN=scripts/box/win`, resolved relative to the test file):

| Test | Setup | Assertions |
|---|---|---|
| `test_reboots_into_windows` | defaults | RC 0; log has `efibootmgr --bootnext 0002`, then `systemd-run --on-active=3 /usr/bin/systemctl reboot` (after it); log has `curl` with `Authorization: Bearer testkey`; OUT contains `Rebooting into Windows in 3 s` |
| `test_entry_not_hardcoded` | Windows line is `Boot0005* Windows Boot Manager…` | log has `efibootmgr --bootnext 0005` |
| `test_inactive_entry` | Windows line is `Boot0002  Windows Boot Manager…` (no `*`) | RC 0; `--bootnext 0002` |
| `test_refuses_when_busy` | `FAKE_SLOTS='[{"id":0,"is_processing":true}]'` | RC 1; log lacks `--bootnext` and `systemd-run`; ERR contains `-f` |
| `test_busy_pretty_multislot` | `FAKE_SLOTS` = two slots, pretty-printed over several lines, second has `"is_processing": true` | RC 1; log lacks `systemd-run` |
| `test_force_skips_busy_check` | busy, `-f` | RC 0; log has `--bootnext 0002` and `systemd-run`; log lacks `curl` |
| `test_server_down_carries_on` | `FAKE_CURL_RC=22` | RC 0; log has `systemd-run`; ERR non-empty (warning) |
| `test_key_unreadable_carries_on` | `WIN_KEY_FILE=/nonexistent` | RC 0; log has `systemd-run` |
| `test_no_windows_entry` | list without Windows line | RC 1; log lacks `--bootnext` and `systemd-run`; ERR contains `Windows Boot Manager` |
| `test_bootnext_failure_no_reboot` | `FAKE_EFI_SET_RC=1` | RC 1; log lacks `systemd-run` |
| `test_dry_run_changes_nothing` | `-n` | RC 0; OUT contains `0002`; log lacks `--bootnext` and `systemd-run` |
| `test_combined_flags` | busy, `-nf` | RC 0; log lacks `curl`, `--bootnext`, `systemd-run` |
| `test_reexecs_with_sudo` | `FAKE_UID=1000`, `-n` | RC 0; first log line starts `sudo ` and contains `win -n` |
| `test_unknown_option` | `-x` | RC 2; ERR contains `usage`; log lacks `--bootnext` |
| `test_help` | `-h` | RC 0; OUT contains `usage` |

- [ ] **Step 2: Run — expect failures**

Run: `/bin/bash scripts/tests/test_box_win.sh` Expected: `FAIL` lines (script missing), exit 1.

- [ ] **Step 3: Implement `scripts/box/win`**

Order: parse options (`getopts nfh`) → root check (`id -u` ≠ 0 → `exec sudo "$0" "$@"` with the original args) → busy check unless `-f` (read key file; `curl -fsS -m 3 -H "Authorization: Bearer <key>" "$WIN_SLOTS_URL"`; busy if output matches the ERE `"is_processing"[[:space:]]*:[[:space:]]*true`; any failure → warning on stderr, continue) → find entry: first line matching `^Boot[0-9A-Fa-f]{4}\*? Windows Boot Manager`, take the 4 hex digits → `-n`: print entry and busy state, exit 0 → `efibootmgr --bootnext <n>` → `systemd-run --on-active=3 /usr/bin/systemctl reboot` → print `Rebooting into Windows in 3 s`. Usage text starts with `usage: win [-n] [-f] [-h]`.

- [ ] **Step 4: Run — expect all pass**

Run: `/bin/bash scripts/tests/test_box_win.sh` Expected: `15 passed, 0 failed`, exit 0.

- [ ] **Step 5: Commit** (coordinator)

```bash
git add scripts/box/win scripts/tests/lib.sh scripts/tests/test_box_win.sh
git commit -m "feat: win box script reboots into Windows once"
```

---

### Task 2: Mac wrapper — Model: local

**Files:**
- Create: `scripts/mac/win` (mode 755)
- Create: `scripts/tests/test_mac_win.sh`

**Interfaces:**
- Consumes: `scripts/tests/lib.sh` from Task 1 (`setup_fakes`, fake `ssh` honouring `FAKE_SSH_RC`, `run_cmd`, asserts, `run_tests`).
- Produces: `scripts/mac/win [args...]`; env `WIN_HOST` (default `ubuntu-server`).

- [ ] **Step 1: Write failing tests**

| Test | Setup | Assertions |
|---|---|---|
| `test_forwards_args` | args `-n -f` | RC 0; log line exactly `ssh -o ConnectTimeout=5 ubuntu-server win -n -f` |
| `test_no_args` | none | log line exactly `ssh -o ConnectTimeout=5 ubuntu-server win` |
| `test_host_override` | `WIN_HOST=otherbox` | log contains `otherbox win` |
| `test_unreachable` | `FAKE_SSH_RC=255` | RC 255; ERR contains `box unreachable (off, or already in Windows?)` |
| `test_refusal_passes_through` | `FAKE_SSH_RC=1` | RC 1; ERR lacks `unreachable` |

- [ ] **Step 2: Run — expect failures**

Run: `/bin/bash scripts/tests/test_mac_win.sh` → `FAIL` lines, exit 1.

- [ ] **Step 3: Implement `scripts/mac/win`**

`ssh -o ConnectTimeout=5 "${WIN_HOST:-ubuntu-server}" win "$@"`; capture its exit code; 255 → message on stderr; exit with the same code. Must not `exec` (needs the code).

- [ ] **Step 4: Run — expect all pass**

Run: `/bin/bash scripts/tests/test_mac_win.sh && /bin/bash scripts/tests/test_box_win.sh` Expected: `5 passed, 0 failed` then `15 passed, 0 failed`.

- [ ] **Step 5: Commit** (coordinator)

```bash
git add scripts/mac/win scripts/tests/test_mac_win.sh
git commit -m "feat: win Mac wrapper over ssh"
```

---

### Task 3: Docs — Model: local

**Files:**
- Modify: `docs/02-base-system.md` — new `## 8. \`win\`: reboot into Windows` before `## Checklist`; one checklist item.
- Modify: `docs/01-install-ubuntu-server.md:314-316` — "From now on" list: add `win` (from the Mac) as the other way to reach Windows, pointing to guide 02 §8.

Section 8 content: what it does (one-time boot into Windows Boot Manager, next power-on is Ubuntu again; refuses while llama-server is processing, `-f` overrides; `-n` dry run); install:

```bash
# Mac (from this repo)
ln -sfn "$PWD/scripts/mac/win" ~/.local/bin/win
# box
scp scripts/box/win ubuntu-server:/tmp/win
ssh ubuntu-server 'sudo install -m 755 /tmp/win /usr/local/bin/win && rm /tmp/win'
```

check: `win -n` (prints the Windows entry, changes nothing); tests: `/bin/bash scripts/tests/test_box_win.sh && /bin/bash scripts/tests/test_mac_win.sh`. Match the guides' existing style (short sentences, "Why" only where non-obvious).

- [ ] **Step 1: Write the section and the 01 line**
- [ ] **Step 2: Verify** — `grep -n 'win -n' docs/02-base-system.md` finds the section; `grep -n 'guide 02' docs/01-install-ubuntu-server.md` finds the new line.
- [ ] **Step 3: Commit** (coordinator) — `git commit -m "docs: win command in guides 01 and 02"`

---

### Final verification — coordinator

1. Both test files pass on the Mac.
2. Copy `scripts/` to the box `/tmp/win-test`, run `bash tests/test_box_win.sh` there (GNU tools) → all pass.
3. Install per Task 3; from the Mac `win -n` → prints `0002`, exit 0, box not rebooted (`ssh ubuntu-server uptime`).
4. Real reboot only when the user says so.
