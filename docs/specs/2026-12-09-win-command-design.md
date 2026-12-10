# `win`: reboot the box into Windows once — design

**Intent.** The box (`ubuntu-server`, 192.168.100.15) boots Ubuntu by
default; Windows needs F11 at power-on. `win` reboots the box straight into
Windows for one boot, so the user can switch from the Mac (usual) or at the
box's own console. The next normal power-on boots Ubuntu again.

**Goals**
- One short command, same name on both machines: `win`.
- Never kill a running local-agent job by accident.
- Works with the box's current setup: passwordless sudo, Secure Boot on.

**Non-goals:** switching back to Ubuntu (default boot already does it),
Wake-on-LAN, changing the permanent boot order.

**Anti-goals:** hardcoding the boot entry number (UEFI updates renumber
entries); a reboot that the SSH session reports as a failure.

## Approaches

| Approach | Trade-off |
|---|---|
| **Logic on the box, Mac wrapper runs `ssh ubuntu-server win "$@"` (picked)** | One copy of the logic; works at the console too |
| Two full scripts | Same logic twice, drifts |

## Design

**Box: `/usr/local/bin/win`** (bash 5; source `scripts/box/win`)
1. Not root → re-exec itself with `sudo`.
2. Busy check: `GET http://127.0.0.1:8080/slots` with
   `Authorization: Bearer <contents of /etc/llama/api-key>`. Response is a
   JSON array like `[{"id":0,"is_processing":false}]`. Any
   `is_processing: true` → refuse (exit 1, message says use `-f`). Server
   down / request fails / key unreadable → carry on.
3. Find the line `BootXXXX* Windows Boot Manager` in `efibootmgr` output;
   take `XXXX`. None → exit 1, no changes.
4. `efibootmgr --bootnext XXXX`. Fails → exit 1, no reboot.
5. Schedule reboot in 1 s:
   `systemd-run --on-active=1 --timer-property=AccuracySec=100ms
   /usr/bin/systemctl reboot`, print "Rebooting into Windows in 1 s",
   exit 0. The delay lets SSH return cleanly. AccuracySec=100ms is
   needed because timers default to a 1 min accuracy window.
- `-n` dry run: report busy state and the entry found, change nothing.
- `-f` skip the busy check. `-h` usage. Unknown option → usage, exit 2.

**Mac: `~/.local/bin/win`** (must run on macOS bash 3.2; source
`scripts/mac/win`, symlinked)
- `ssh -o ConnectTimeout=5 ubuntu-server win "$@"`; host overridable via
  `WIN_HOST`.
- Exit 255 → print "box unreachable (off, or already in Windows?)", exit 255.
- Other exit codes pass through unchanged.

**Tests:** plain bash, `scripts/tests/`, no extra tools. Fake `efibootmgr`,
`curl`, `systemd-run`, `sudo`, `id`, `ssh` on `PATH` log their arguments;
tests assert on the log and exit codes. Runnable on the Mac.

**Docs:** short section in guide 02 (install + use).

## Builder's calls
Exact messages, test file layout, how fakes are wired (`PATH` prefix, env
vars for canned output).
