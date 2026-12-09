# 01 — Install Ubuntu Server 26.04.1 LTS on the new NVMe

**Result:** Ubuntu Server on the new 1 TB NVMe, with its own bootloader.
Windows is untouched on its own SSD. Ubuntu boots by default; **F11** at
power-on lets you pick Windows.

**Time:** about 1.5 hours, including firmware updates.

**You need:**
- The ISO: `~/Downloads/ubuntu-26.04.1-live-server-amd64.iso` (already
  checked against Canonical's SHA256SUMS, see step 1)
- A USB flash drive of 4 GB or more. **Everything on it will be erased**
  twice: first for the UEFI update, then for the Ubuntu ISO.
- A monitor and keyboard on the PC for the install. After that the PC can
  run headless.
- An Ethernet cable from the PC to your router (strongly recommended; the
  installer and the later guides assume a wired connection)

**Why the GPU comes out:** the Windows drive (990 Pro) sits right under the
4090. The install needs the Windows drive out and then back in. So the GPU
comes out **once**, at the start, and stays out until the end. In the
meantime the PC runs on the CPU's built-in graphics. Both drives and the
GPU go back in together in step 11.

---

## 1. Verify the ISO (Mac)

```bash
shasum -a 256 ~/Downloads/ubuntu-26.04.1-live-server-amd64.iso
# expected:
# cc8a95cde20f6ced61a322420de00f10cc3c90ced545daa46cb9c1a117f1d927
```

Done once already. The hash matches
`https://releases.ubuntu.com/26.04.1/SHA256SUMS`.

## 2. Take out the GPU and fit the new drive (PC off, PSU switched off, unplugged)

Drives: **Windows = Samsung 990 Pro (M.2)**, **Ubuntu = Samsung 9100 Pro
1 TB (PCIe 5.0)**.

1. **Take out the 4090.** Unplug its power cable(s), remove the bracket
   screws, press the PCIe slot latch, and lift it out. Keep it somewhere
   static-safe. **It stays out until step 11.**
2. **Move the monitor cable to the motherboard's HDMI or DisplayPort**
   (on the back panel). That's the CPU's built-in graphics.
3. **Leave the 990 Pro where it is** (the Gen4 slot under the GPU). It is
   a Gen4 drive, so it loses no speed there.
4. **Install the 9100 Pro in `M2_1`** (the PCIe 5.0 slot nearest the CPU,
   under the large heatsink).
   - The bare 9100 Pro (no heatsink): use the board's M.2 heatsink, and
     peel the film off its thermal pad first. Gen5 drives run hot.
   - The 9100 Pro with Samsung's heatsink: don't fit the board's heatsink
     on top. Check that it will clear the GPU once it's back.
5. Leave **both** drives installed for now. The firmware updates in step 3
   run from Windows.

## 3. Firmware updates (from Windows, on the built-in graphics)

Power on. Windows boots on the built-in graphics with a basic display
driver; a lower resolution is normal and fine for this.

Do these in this order: SSD firmware first (needs Windows), UEFI last
(it resets the UEFI settings, which you set in step 6 anyway).

### 3a. Back up your BitLocker key before anything else

A UEFI update (and, sometimes, a hardware change like removing the GPU)
changes what the TPM measures. If BitLocker or "Device encryption" is on,
Windows will ask for the 48-digit recovery key at the next boot.

1. Check: Settings → Privacy & security → Device encryption, or run
   `manage-bde -status C:` in an admin terminal.
2. If it's on, make sure you have the recovery key
   (https://account.microsoft.com/devices/recoverykey, or
   `manage-bde -protectors -get C:`). Write it down somewhere off this PC.
   If Windows already asked for it on this boot (because the GPU is out),
   that's the same key.
3. Right before flashing the UEFI (3c), suspend protection for the next
   two reboots:
   ```powershell
   manage-bde -protectors -disable C: -RebootCount 2
   ```

### 3b. SSD firmware: 990 Pro and 9100 Pro (Samsung Magician)

1. The 9100 Pro shows up as an unformatted disk. **Don't initialize or
   format it** if Windows offers to; just cancel.
2. Install the latest **Samsung Magician** from
   https://semiconductor.samsung.com/consumer-storage/support/tools/.
3. In Magician, select each drive in turn (**990 PRO**, then **9100
   PRO**) → **Drive Details / Firmware** → **Update** if one is offered.
   Updating the Windows drive's firmware is safe while Windows runs from
   it. Magician applies it and asks for a reboot.
4. Reboot when asked. Open Magician again and confirm both drives show
   "latest firmware".

### 3c. UEFI (BIOS) update: ASRock Instant Flash

1. Note your current UEFI settings you care about (EXPO profile, fan
   curves, anything custom). Take phone photos of the screens. The
   update resets everything to defaults.
2. Download the latest UEFI for **X670E Pro RS** from ASRock's support page
   (asrock.com → Support → search "X670E Pro RS" → BIOS). Read the
   version notes: if ASRock says to go through an intermediate version
   first, do that version first.
3. Format the flash drive as **FAT32** (Windows: right-click it in Explorer
   → Format → FAT32). Unzip the BIOS file and copy it to the **root** of
   the stick.
4. Suspend BitLocker if needed (3a, step 3), leave the stick plugged in,
   and reboot. Press **F2/Del** to enter the UEFI setup.
5. **Tool → Instant Flash**. It finds the file on the stick. Choose it and
   confirm. **Do not power off or reset while it flashes.** It takes a few
   minutes, and the PC can reboot several times and show black screens.
   That is normal.
6. After it finishes, enter the UEFI setup again: **F9** (load defaults) →
   **F10** (save) → reboot back into the UEFI setup. Re-enable EXPO and
   whatever else you noted in step 1.
7. Check that **Secure Boot is still enabled** (Security → Secure Boot).
   If its keys were cleared, choose **Install default Secure Boot keys**
   (or "Restore Factory Keys").
8. Boot Windows once to confirm it starts normally (it may ask for the
   BitLocker key if you didn't suspend it). Anti-cheat gets checked in
   step 12, once the GPU is back.

## 4. Write the ISO to the flash drive (Mac)

**Option A: balenaEtcher (GUI, hardest to get wrong).** Install it with
`brew install --cask balenaetcher`. Choose the ISO, then the flash drive,
then click Flash.

**Option B: `dd` (built in).** Be careful here. Picking the wrong disk
erases it.

```bash
diskutil list                      # BEFORE plugging in the flash drive
# plug in the flash drive
diskutil list                      # the NEW entry is your stick, e.g. /dev/disk4
                                   # check: "external, physical" and the right size

diskutil unmountDisk /dev/disk4    # replace 4 with YOUR number
sudo dd if=$HOME/Downloads/ubuntu-26.04.1-live-server-amd64.iso \
        of=/dev/rdisk4 bs=4m status=progress   # note: rdisk, not disk
sync
diskutil eject /dev/disk4
```

When macOS says "The disk you inserted was not readable by this computer",
click **Ignore**. That message is normal for a Linux USB stick.

## 5. Take the Windows drive out (PC off, PSU switched off)

**Take the 990 Pro (Windows) out of its slot for the install.** The GPU is
already out, so it's easy to reach. Keep the drive somewhere static-safe
and keep its screw or latch.

Why: the Ubuntu installer must not see Windows' EFI partition. With only
one drive visible, it cannot pick the wrong disk or put its bootloader on
the Windows drive. This one step is what keeps the two drives fully
independent.

## 6. UEFI settings (ASRock X670E PRO RS)

The monitor is still on the motherboard's HDMI/DisplayPort. Power on and
press **Del** or **F2** to enter the UEFI setup. If you see Easy Mode,
press **F6** for Advanced Mode.

| Setting | Where (approx.) | Value | Why |
|---|---|---|---|
| CSM | Boot → CSM | **Disabled** | Pure UEFI boot for both OSes |
| Fast Boot | Boot | **Disabled** | Fast Boot can skip USB devices and the F11 menu |
| Secure Boot | Security → Secure Boot | **Leave Enabled** | Your anti-cheat games require it. Ubuntu boots with it on. Guide 03 uses Canonical-signed NVIDIA modules, which load with Secure Boot on |
| Integrated graphics | Advanced → AMD CBS → NBIO → GFX Configuration | **Auto** (the default) | Gives the picture on the board's outputs while the GPU is out. Leave it on Auto afterwards |
| Above 4G Decoding / Re-Size BAR | Advanced → PCI Configuration | **Enabled** | Usually the default; good for the 4090 |
| EXPO | OC Tweaker → DRAM | Your choice | Leave whatever you run in Windows |

Press **F10** to save and exit.

## 7. Boot the installer

1. Plug in the flash drive and power on.
2. Press **F11** repeatedly to open the boot menu.
3. Choose the **`UEFI: <your flash drive>`** entry. It must say UEFI.
4. In the GRUB menu on the stick, choose **Try or Install Ubuntu Server**.

## 8. Installer screens

| Screen | Choose |
|---|---|
| Language | English |
| Installer update available | **Update to the new installer** if offered |
| Keyboard | Your layout |
| Type of install | **Ubuntu Server** (not "minimized", which strips tools you'll want) |
| Network | The Ethernet interface should show a `192.168.100.x` DHCP address. Leave it on DHCP. The fixed IP comes from the router reservation in guide 02 |
| Proxy | Leave empty |
| Mirror | Accept the default once the mirror test passes |
| Storage | See 8a below |
| Profile | Your name; **server name:** something short like `ubuntu-server`; username; password |
| Upgrade to Ubuntu Pro | **Skip for now** |
| SSH | **[X] Install OpenSSH server.** **Leave "Allow password authentication over SSH" ticked**: guide 02 step 2 needs one password login to copy your key, and step 3 then turns passwords off. Skip "Import SSH key"; guide 02 covers it (importing from GitHub only helps if the key there is your Mac's `~/.ssh/id_rsa.pub`) |
| Third-party drivers (if shown) | **Do not install.** The NVIDIA driver is installed on purpose in guide 03, with a version chosen to match CUDA |
| Featured server snaps | **Select none.** In particular, not the `docker` snap; Docker comes from Docker's own apt repo later |

### 8a. Storage (the important screen)

1. Choose **Use an entire disk**.
2. Check that the only disk listed is **Samsung SSD 9100 PRO 1TB**. If
   you also see a **990 PRO**, stop. The Windows drive is still installed.
3. **Untick "Set up this disk as an LVM group".**
   Why: with LVM, the installer gives `/` only part of the disk (often
   about 100 GB) and leaves the rest unallocated. Model weights are tens of
   GB each, so that fills up fast. Plain ext4 on the whole disk is simpler,
   and you don't need LVM snapshots here.
4. **Do not enable encryption.** An encrypted disk needs a passphrase typed
   at every boot, which defeats a headless box.
5. Summary screen: you should see roughly
   - `/boot/efi`: about 1 GB, fat32 (this drive's **own** EFI partition)
   - `/`: about 930 GB, ext4

   Choose **Done**, then **Continue** at the "destructive action" prompt.

When the installer says **Installation complete**, choose
**Reboot Now**. Remove the flash drive when it asks you to.

## 9. First boot checks (at the PC)

Log in, then run:

```bash
sudo apt update && sudo apt full-upgrade -y
lsblk -o NAME,MODEL,SIZE,FSTYPE,MOUNTPOINTS   # / ~930G on the 9100 PRO
df -h /
ip -4 addr                               # note the IP address of the Ethernet interface
systemctl status ssh --no-pager          # should be active (running)
sudo reboot
```

From the Mac, check that SSH works:

```bash
ssh <username>@<ip-from-above>
```

## 10. Tie the network config to the MAC address (before the GPU goes back)

Ubuntu names the Ethernet port after its PCIe address, e.g. `enp14s0`.
Putting the GPU back can renumber the PCIe buses, which changes that name.
The installer's network config is tied to the old name, so the box would
come up with **no network**, and a headless box would be unreachable.
Matching on the MAC address instead makes the name irrelevant.

At the PC (or over SSH):

```bash
ip -br link                   # e.g.  enp14s0   UP   a8:a1:59:xx:xx:xx
ls /etc/netplan/              # one file: 00-installer-config.yaml or 50-cloud-init.yaml
sudo nano /etc/netplan/00-installer-config.yaml   # use the name you saw
```

Replace the whole file with this, using **your** MAC from `ip -br link`.
If `ls` showed more than one `.yaml` file, put this in one of them and
delete the others, so no old config still refers to the old interface name.

```yaml
network:
  version: 2
  ethernets:
    lan:
      match:
        macaddress: "a8:a1:59:xx:xx:xx"
      set-name: lan
      dhcp4: true
```

Stop cloud-init from rewriting it on a later boot, then apply:

```bash
echo 'network: {config: disabled}' | sudo tee /etc/cloud/cloud.cfg.d/99-disable-network-config.cfg
sudo chmod 600 /etc/netplan/*.yaml
sudo netplan apply
ip -4 -br addr                # "lan" with the same 192.168.100.x address
```

If you ran this over SSH, the connection may drop for a moment; reconnect.
The interface is now always called `lan`, whatever slot the GPU is in.
Guide 02's router reservation goes by MAC, so it isn't affected.

## 11. Put the Windows drive and the GPU back (PC off, PSU switched off)

1. `sudo poweroff`, then switch off the PSU and unplug.
2. Put the **990 Pro** back in its Gen4 slot.
3. Put the **4090** back in the top PCIe x16 slot. Press until the slot
   latch clicks, fit the bracket screws, and plug in its power cable(s)
   **fully** (the 12VHPWR / 12V-2x6 plug must sit flush, no gap).
4. Move the monitor cable back to the **GPU**.

## 12. Set the boot order and check both OSes

1. Power on and enter the UEFI setup (**Del**/**F2**).
2. Boot → **Boot Option #1** = **`ubuntu (Samsung SSD 9100 PRO 1TB)`**.
   Windows Boot Manager can be #2.
3. **F10** to save. The PC should boot into Ubuntu. Check:
   ```bash
   lspci | grep -i nvidia     # the 4090 is listed (no driver yet; that's expected)
   ip -4 -br addr             # "lan" still has its 192.168.100.x address
   ```
   And from the Mac, `ssh <username>@<ip>` still works.
4. Reboot, press **F11**, choose **Windows Boot Manager**, and confirm
   Windows starts normally, the NVIDIA driver picks up the 4090 again, and
   your games' anti-cheat is happy. It may ask for the BitLocker key once
   because of the hardware change.

From now on:
- **Power on** → Ubuntu (the server).
- **Power on + F11 → Windows Boot Manager** → Windows for the evening.
- **`win` from the Mac** → Windows for one boot, back to Ubuntu on the next power-on (guide 02, step 8).

## 13. Fix the clock jumping between the two OSes

Windows stores local time in the hardware clock; Linux stores UTC. Without
a fix, Windows' clock will be off by your UTC offset after each Ubuntu
boot. Pick **one** of these:

- **Recommended: tell Windows to use UTC.** Run this in an admin PowerShell
  on Windows, then reboot:
  ```powershell
  reg add "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /t REG_DWORD /d 1 /f
  ```
- Or tell Ubuntu to use local time (`sudo timedatectl set-local-rtc 1`).
  This works, but `timedatectl` will warn about it on every check.

## Troubleshooting

- **No picture on the motherboard's HDMI/DisplayPort (GPU out):** the
  integrated graphics are disabled. Put the GPU back temporarily, set
  Advanced → AMD CBS → NBIO → GFX Configuration → integrated graphics to
  **Auto** or **Enabled**, save, and take the GPU out again. Also try the
  other output (HDMI ↔ DisplayPort).
- **F11 doesn't list the USB stick:** Fast Boot is still on, or the stick
  was written incorrectly. Rewrite it with Etcher.
- **The installer screen goes black or garbled after GRUB:** at the GRUB
  menu on the stick, press `e`, add `nomodeset` after `---` on the `linux`
  line, then press **F10**.
- **No network in the installer:** continue without it, then set it up
  after install with step 10's netplan file.
- **No network after the GPU went back:** step 10 wasn't applied or has a
  typo in the MAC. At the PC, compare `ip -br link` with
  the file in `/etc/netplan/`, fix it, and run `sudo netplan apply`.
- **Ubuntu doesn't boot after you reconnect the Windows drive:** in the
  UEFI setup, check that Boot Option #1 is the `ubuntu` entry, not the raw
  NVMe or Windows Boot Manager.
- **No picture at all after the GPU went back:** the monitor cable is
  still on the motherboard, or the GPU's power plug isn't fully seated.
