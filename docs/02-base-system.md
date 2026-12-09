# 02 — Base system: fixed IP, SSH from the Mac, firewall, updates

**Result:** the box is always at the same LAN address. You log in from the
Mac with `ssh ubuntu-server` using your key, password logins are off, and only
your LAN can reach the box.

**Starts from:** guide 01 finished, and you are logged in at the PC or over
SSH with your password.

Your LAN (taken from the Mac): `192.168.100.0/24`, router `192.168.100.1`,
Mac `192.168.100.145`. This guide uses **`192.168.100.15`** as the box's
address. Use any free address you like, and change it everywhere below.

---

## 1. Reserve the IP in the router

1. On the box, find the Ethernet MAC address (the interface is called `lan`
   since guide 01, step 10):
   ```bash
   ip -br link        # e.g.  lan   UP   a8:a1:59:xx:xx:xx
   ```
2. In the router's admin page (usually `http://192.168.100.1`), find the
   DHCP section. It may be called "DHCP reservation", "static lease" or
   "address binding". Bind that MAC to `192.168.100.15`.
3. Make the box pick up the new address:
   ```bash
   sudo reboot
   ```
4. After the reboot:
   ```bash
   ip -4 -br addr     # should show 192.168.100.15/24 on lan
   ```

Leave the box on DHCP (the netplan file from guide 01, step 10). The router
reservation is the single place the IP is set.

## 2. Key-based SSH from the Mac

On the **Mac**:

```bash
# copy your existing RSA public key to the box (asks for the box password once)
ssh-copy-id -i ~/.ssh/id_rsa.pub <username>@192.168.100.15
```

Add a short alias. Append this to `~/.ssh/config` on the Mac:

```
Host ubuntu-server
    HostName 192.168.100.15
    User <username>
    IdentityFile ~/.ssh/id_rsa
    ServerAliveInterval 30
```

Test it:

```bash
ssh ubuntu-server        # should log in with no password prompt
```

## 3. Turn off password logins

On the **box**:

```bash
sudo tee /etc/ssh/sshd_config.d/10-hardening.conf >/dev/null <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
sudo sshd -t && sudo systemctl restart ssh
```

Why the `10-` prefix: sshd uses the **first** value it reads for each
option, and it reads these files in name order. The installer may leave a
`50-cloud-init.conf` that sets `PasswordAuthentication yes`. Our `10-` file
is read first, so it wins.

**Keep your current session open.** In a **new** Mac terminal, check:

```bash
ssh ubuntu-server                                                   # works with the key
ssh -o PubkeyAuthentication=no -o PreferredAuthentications=password ubuntu-server
# must fail with "Permission denied (publickey)"
```

If the key login fails, fix it from the session you kept open.

## 4. Firewall (ufw)

Only the LAN can reach SSH. Guide 04 opens the inference port, to the Mac
only.

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow from 192.168.100.0/24 to any port 22 proto tcp comment 'SSH from LAN'
sudo ufw enable
sudo ufw status verbose
```

Check from the Mac that `ssh ubuntu-server` still works.

## 5. Time zone and clock

```bash
timedatectl list-timezones | grep -i <your city>
sudo timedatectl set-timezone <Region/City>
timedatectl          # "System clock synchronized: yes", "RTC in local TZ: no"
```

`RTC in local TZ: no` is correct if you applied the Windows registry fix in
guide 01, step 13.

## 6. Updates

Ubuntu Server already installs security updates automatically every day.
Check that it's on:

```bash
systemctl is-enabled unattended-upgrades     # enabled
cat /etc/apt/apt.conf.d/20auto-upgrades      # both values "1"
```

Automatic **reboots** stay **off** (the default). That way the box never
restarts in the middle of an agent task. When `/var/run/reboot-required`
exists, reboot it yourself:

```bash
[ -f /var/run/reboot-required ] && cat /var/run/reboot-required.pkgs
```

## 7. Basic tools

```bash
sudo apt install -y git curl wget tmux htop btop jq build-essential \
                    pciutils lm-sensors nvme-cli
```

Check the 9100 Pro's health and temperature:

```bash
sudo nvme smart-log /dev/nvme0 | grep -Ei 'temperature|percentage_used|critical'
```

Under sustained load, Gen5 drives with weak cooling can throttle at around
80°C or above. If idle temperatures are already above about 60°C, recheck
the heatsink pad.

## 8. `win`: reboot into Windows

`win` reboots the box into Windows for one boot. It sets UEFI's BootNext
to the **Windows Boot Manager** entry and schedules a reboot 3 seconds
later. The next normal power-on boots Ubuntu again — no F11 needed. The
entry number is looked up in `efibootmgr` each time, never hardcoded:
UEFI updates can renumber entries.

Before rebooting, `win` asks llama-server whether it is processing a
request. If it is, `win` refuses (exit 1) — `-f` skips the check. If the
server is down or the API key can't be read, `win` warns on stderr and
carries on. llama-server and its key arrive in guide 04; until then `win`
warns that it can't read the key and skips the busy check. `-n` is a dry run: it prints the Windows entry and the busy
state, changes nothing, and exits 1 if a real run would refuse.

From the **Mac**, in this repo:

```bash
# Mac
mkdir -p ~/.local/bin
ln -sfn "$PWD/scripts/mac/win" ~/.local/bin/win
# box
scp scripts/box/win ubuntu-server:/tmp/win
ssh -t ubuntu-server 'sudo install -m 755 /tmp/win /usr/local/bin/win && rm /tmp/win'
```

`~/.local/bin` must be on your PATH, e.g. `export PATH="$HOME/.local/bin:$PATH"`
in `~/.zshrc`. `WIN_HOST` overrides the Mac's target host. At the box
console (logged in as the box user) the same `win` works.

`win` needs root (BootNext, the root-only API key), so after parsing
options it re-runs itself with `sudo`. Over ssh there is no terminal for a
password, so allow passwordless sudo for this one root-owned script,
nothing else. On the box:

```bash
# box
echo "$USER ALL=(root) NOPASSWD: /usr/local/bin/win" > /tmp/win.sudoers
visudo -cf /tmp/win.sudoers && sudo install -m 440 -o root -g root /tmp/win.sudoers /etc/sudoers.d/win && rm /tmp/win.sudoers
```

`visudo` must print "parsed OK"; the install only runs if it does.

If your user already has `NOPASSWD: ALL`, this step changes nothing and
can be skipped.

The Mac `win` is a thin wrapper: it runs the box's `win` over ssh
(`ubuntu-server`, 5 s connect timeout) and returns its exit code. If the
box doesn't answer, it prints `box unreachable (off, or already in
Windows?)` and exits 255.

Check from the Mac:

```bash
win -n     # prints the Windows entry and busy state, changes nothing
```

Tests (Mac, in this repo):

```bash
/bin/bash scripts/tests/test_box_win.sh && /bin/bash scripts/tests/test_mac_win.sh
```

## Checklist

- [ ] `ip -4 -br addr` shows `192.168.100.15`
- [ ] `ssh ubuntu-server` from the Mac logs in with no password
- [ ] Password login is refused
- [ ] `sudo ufw status` is active, with SSH allowed from 192.168.100.0/24 only
- [ ] `timedatectl` shows the right zone and is synchronized
- [ ] `unattended-upgrades` is enabled
- [ ] `win -n` from the Mac prints the Windows entry and exits 0 (nothing reboots)
