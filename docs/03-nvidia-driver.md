# 03 — NVIDIA driver (Secure Boot stays on)

**Result:** the RTX 4090 runs on Canonical's **signed** NVIDIA kernel modules, so Secure Boot stays enabled for your Windows games. No CUDA toolkit is installed: the llama.cpp release in guide 04 brings its own CUDA runtime libraries.

**Starts from:** guide 02 finished. Run everything over `ssh ubuntu-server`.

---

## 1. Check the starting state

```bash
mokutil --sb-state            # SecureBoot enabled
lspci -nn | grep -i nvidia    # the 4090 (AD102) is listed
lsmod | grep -E 'nouveau|nvidia' || echo "no GPU driver loaded"   # expected now
```

## 2. Install the driver

Use the compute ("GPGPU") flavour of the driver. It is the headless server driver, with no display or X11 parts, which is what this box needs.

```bash
sudo apt update
sudo apt install -y ubuntu-drivers-common
sudo ubuntu-drivers list --gpgpu
```

The output lists entries such as `nvidia-driver-5xx-server` (with `-open` variants). Install the recommended one:

```bash
sudo ubuntu-drivers install --gpgpu
```

Then install the matching tools package, which provides `nvidia-smi`. Its number must match the driver that was installed:

```bash
dpkg -l | grep -E 'nvidia-(headless|driver)' | awk '{print $2}'
# e.g. nvidia-headless-no-dkms-590-server-open  ->  number is 590
sudo apt install -y nvidia-utils-<number>-server
```

**Requirement for guide 04:** the driver must be **R570 or newer**. The llama.cpp CUDA 12.8 build needs R570, and the CUDA 13.x build needs newer still. Ubuntu 26.04's recommended driver is well past that. If the list only offers older versions, stop and check before continuing.

### Why this works with Secure Boot on

`ubuntu-drivers` installs a **pre-built** module package (`linux-modules-nvidia-<number>-server[-open]-generic`), signed by Canonical. The UEFI already trusts Canonical's key, so the module loads without extra setup.

**Do not** install NVIDIA's `cuda`, `cuda-drivers` or `nvidia-open` metapackages from NVIDIA's apt repo, or the `.run` installer. They build their own unsigned (DKMS) modules, which Secure Boot will refuse to load, or which then need a key enrollment step (below).

## 3. Reboot and verify

```bash
sudo reboot
```

Reconnect with `ssh ubuntu-server`, then:

```bash
nvidia-smi
```

You should see the **NVIDIA GeForce RTX 4090**, 24564 MiB of memory, almost all of it free (no display runs on it), and a line like `CUDA Version: 13.x`. **Note that CUDA version.** Guide 04 uses it to pick the right llama.cpp build.

```bash
modinfo -F signer nvidia      # Canonical's signing key, not a local/MOK key
mokutil --sb-state            # still: SecureBoot enabled
lsmod | grep nouveau || echo "nouveau not loaded"   # good
```

### If it asked you to enroll a key instead (fallback path)

If no pre-built module existed for your kernel, apt fell back to DKMS. It then asked for a password during install ("Configuring Secure Boot"). On the next boot, at the PC, a blue **MOK Manager** screen appears:

1. **Enroll MOK** → **Continue** → **Yes**
2. Type the password you set during install
3. **Reboot**

After that, `nvidia-smi` works and `modinfo -F signer nvidia` shows your local key. This also works fine with Secure Boot and doesn't affect Windows. It only means future kernel updates rebuild the module locally.

## 4. Keep the GPU initialised (persistence mode)

Without persistence, the driver unloads its state when nothing uses the GPU. The first request after an idle period then pays a start-up cost.

On Ubuntu, `nvidia-persistenced` is a *static* service: it has no `[Install]` section, so `systemctl enable` refuses it with "The unit files have no installation config". That's expected. Start it, then check that it comes back on its own after a reboot:

```bash
sudo systemctl start nvidia-persistenced
nvidia-smi -q | grep -i "persistence mode"    # Enabled

sudo reboot
# after the reboot:
systemctl is-active nvidia-persistenced       # active
nvidia-smi -q | grep -i "persistence mode"    # Enabled
```

**Only if it's `inactive` / `Disabled` after the reboot**, give it a start-at-boot rule with a drop-in, then reboot and check again:

```bash
sudo mkdir -p /etc/systemd/system/nvidia-persistenced.service.d
sudo tee /etc/systemd/system/nvidia-persistenced.service.d/boot.conf >/dev/null <<'EOF'
[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now nvidia-persistenced
```

## 5. Let automatic updates include the driver

**Don't exclude NVIDIA packages from unattended upgrades.** The kernel and its NVIDIA module must update together: `linux-modules-nvidia-<N>-server-open-generic` pins the module built for one kernel (e.g. `7.0.0-44`), but not the kernel itself. If NVIDIA packages are blacklisted, a kernel security update still installs, its NVIDIA module doesn't, and the next boot (every morning, after the Windows evening) comes up with no GPU driver.

The cost of updating everything automatically: a driver update during the day replaces the user-space libraries while the old module is loaded. A running llama-server keeps working (its libraries are already loaded), but a restart fails with *"Driver/library version mismatch"* until the next reboot. The daily reboot limits that to one day, and a manual reboot fixes it at once.

Check that nothing is held back:

```bash
sudo unattended-upgrade --dry-run -d 2>&1 | grep -i blacklist   # "Initial blacklist:" with nothing after it
```

## 6. Optional: cap the power draw

Generating tokens is limited by memory bandwidth, not GPU compute. Capping the 4090 at about 300 W (instead of 450 W) typically costs only a few percent of speed, and greatly reduces heat and noise. Prompt processing slows a bit more.

```bash
sudo nvidia-smi -pl 300        # takes effect now, resets on reboot
```

To make it permanent:

```bash
sudo tee /etc/systemd/system/nvidia-powerlimit.service >/dev/null <<'EOF'
[Unit]
Description=Set RTX 4090 power limit
After=nvidia-persistenced.service

[Service]
Type=oneshot
ExecStart=/usr/bin/nvidia-smi -pl 300

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl enable --now nvidia-powerlimit
```

Benchmark with and without the cap after guide 04 (`llama-bench`) and keep whichever you prefer.

## Checklist

- [ ] `nvidia-smi` shows the RTX 4090 and a CUDA version (noted for guide 04)
- [ ] `mokutil --sb-state` still shows SecureBoot enabled
- [ ] Windows still boots (F11) and anti-cheat games still run
- [ ] Persistence mode is enabled
- [ ] NVIDIA packages are **not** blacklisted in unattended upgrades

## Troubleshooting

- **`NVIDIA-SMI has failed because it couldn't communicate with the NVIDIA driver`:** the module didn't load. Run `sudo dmesg | grep -iE 'nvidia|secure|lockdown'`. If it says "Key was rejected by service", the module is unsigned. Go back to the MOK step, or remove the DKMS packages and reinstall with `ubuntu-drivers install --gpgpu`.
- **`Driver/library version mismatch`:** a driver update landed while the old module was loaded (section 5). A reboot fixes it.
- **No GPU after a reboot (`nvidia-smi` fails, `uname -r` is newer than the `linux-modules-nvidia-*` package):** the kernel updated without its module. Run `sudo apt full-upgrade && sudo reboot`, and check that nothing blacklists NVIDIA packages (section 5). This happened on 2027-01-01 with nothing blacklisted. Since then guide 04 §6 makes llama-server refuse to start without the GPU; before, it ran on the CPU and looked healthy.
