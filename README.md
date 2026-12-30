# flip-to-windows

Switch from Linux to Windows on a dual-boot machine **without losing your Linux session**.

Press one shortcut and Linux hibernates (open windows and running programs are saved to swap), then the machine reboots straight into Windows. When you restart Windows, Linux boots and resumes exactly where you left off.

```
Linux:   SUPER+CTRL+ALT+W -> set BootNext=Windows -> hibernate -> machine reboots into Windows
Windows: Start -> Power -> Restart -> firmware boots Linux -> session restored
```

It isn't instant (about 15–40 s each way: writing/reading the RAM image plus one boot of each OS), but nothing gets closed.

## How it works

`flip-to-windows` is a small root script that:

1. refuses to run if the kernel was updated since boot (resume would fail);
2. finds the `Windows Boot Manager` UEFI entry and sets **BootNext** to it (a one-time boot target, consumed by the firmware);
3. unmounts Linux's FAT partitions (`/boot`, `/efi`, `/boot/efi`). Otherwise they stay marked "dirty" during hibernation and Windows offers a disk check on every boot;
4. temporarily gives the resume (disk) swap the highest swap priority and asks for the smallest possible image (`/sys/power/image_size` = 0), so the kernel swaps out to disk and frees enough RAM for the snapshot, even with zram and a GPU that copies its video memory into RAM during hibernation;
5. adds a *runtime* systemd drop-in (`/run/systemd/sleep.conf.d/`, `HibernateMode=reboot`) so this one hibernation **reboots** instead of powering off;
6. calls `systemctl hibernate`;
7. after Linux resumes, removes the drop-in, clears BootNext, re-mounts the partitions and restores the swap priorities and image size. If the hibernation fails instead, the same cleanup cancels everything;
8. restarts `systemd-timesyncd` (if it's running), because Windows may have changed the hardware clock (see [Troubleshooting](#troubleshooting)).

Every step is logged: `journalctl -t flip-to-windows`.

It doesn't change your bootloader, partitions, kernel parameters or Windows.

## Requirements

- UEFI dual boot with a `Windows Boot Manager` entry (`efibootmgr` lists it).
- systemd.
- **Working hibernation**: a disk swap partition or swapfile (zram doesn't count) and a `resume=` kernel parameter. Test it first with `systemctl hibernate`: your session must come back after you power on.
- Kernel lockdown off. Secure Boot with lockdown usually disables hibernation.
- `efibootmgr`, `sudo`.

Optional integrations:

- **Hyprland**: keyboard shortcut SUPER+CTRL+ALT+W (works with both `hyprland.conf` and Lua `hyprland.lua` configs).
- **Noctalia shell**: a **Flip** button replaces "Lock & Suspend" in the session menu.
- **Noctalia + `python-fonttools` + a Nerd Font**: a sharp Windows logo on that button (see [below](#the-sharp-windows-logo)).

Developed and tested on CachyOS (Arch), Hyprland 0.57, Noctalia 5.6, Limine, systemd 262.

## Install

```sh
git clone https://github.com/ch-tato/flip-to-windows.git
cd flip-to-windows
./install.sh --check   # only checks your system, changes nothing
./install.sh           # installs; asks before each optional part
```

Run it as your normal user. It uses `sudo` itself where needed. `./install.sh --yes` installs everything that applies without asking.

The installer:

- checks UEFI, the Windows entry, hibernation support, the resume device, swap size, lockdown and mounted Windows-writable partitions. If a required check fails, it stops before changing anything;
- installs `/usr/local/bin/flip-to-windows` (root-owned, mode 755) and its helpers in `/usr/local/lib/flip-to-windows/`;
- adds `/etc/sudoers.d/zz-flip-to-windows`, which lets **your user run only this one command** without a password (validated with `visudo` before it's installed). The keyboard shortcut needs this, because it has no terminal to type a password in;
- optionally adds the Hyprland shortcut, the Noctalia Flip button and the sharp logo (each one backed up and reversible);
- verifies the result with a dry run.

### First test

Save your work, then:

```sh
sudo flip-to-windows --dry-run   # shows what it would do
sudo flip-to-windows             # the real thing
```

Linux hibernates and the machine reboots into Windows. In Windows, choose **Start → Power → Restart**, and Linux resumes. You'll see your lock screen first if your idle daemon locks before sleep.

If the machine powered off instead of rebooting, or Linux came back instead of Windows, see [Troubleshooting](#troubleshooting).

## Daily use

| To… | Do |
|---|---|
| Switch to Windows | **SUPER+CTRL+ALT+W**, the session menu's **Flip** button, or `sudo flip-to-windows` |
| Return to Linux | In Windows: **Start → Power → Restart** |
| Practise without flipping | `sudo flip-to-windows --dry-run` |
| See what happened | `journalctl -t flip-to-windows` |

## Safety rules

Hibernation is safe as long as **nothing changes Linux's filesystems while Linux is hibernated**:

1. **Don't let Windows write to Linux partitions.** Don't install ext4/btrfs drivers in Windows, and don't mount the Linux disks from a live USB while hibernated.
2. **Shared NTFS/exFAT data partitions:** unmount them in Linux before flipping, or don't modify them in Windows. The installer warns if any are mounted.
3. **External drives:** unplug or unmount the ones you'll use in Windows.
4. **After a kernel update, reboot once before flipping.** The script refuses otherwise.
5. **When coming back, boot the same kernel.** If you have several kernels (e.g. `linux` and `linux-lts`), let the bootloader start the default entry. Snapshot and fallback entries may start fresh and discard the saved session.
6. **For the first minute after resuming,** don't run a kernel update or another `systemctl hibernate`. The cleanup hasn't run yet: `/boot` is still unmounted and the reboot mode is still active.

If something goes wrong, the usual worst case is losing the *unsaved* session, as after a crash. Files saved to disk are not at risk.

## Noctalia session menu

If Noctalia is installed, the installer can turn the "Lock & Suspend" entry in `~/.config/noctalia/config.toml` into:

```toml
[[shell.session.actions]]
action = "command"
command = "sudo /usr/local/bin/flip-to-windows"
label = "Flip"
glyph = "brand-windows-filled"
countdown_seconds = 3.0   # your existing settings are kept
enabled = true
shortcut = "3"
variant = "default"
```

Only those lines change, and a timestamped backup (`config.toml.bak-flip-to-windows-*`) is written first. Suspend itself keeps working through your idle timer, power button and lid. Only the menu entry changes.

### The sharp Windows logo

Noctalia's session menu only accepts icon names from its built-in Tabler icon font, and Tabler's Windows logo is rounded. Codepoints and image paths only work for bar widgets. So the optional icon step **patches one glyph** (`brand-windows-filled`) in `/usr/share/noctalia/assets/fonts/noctalia-tabler.ttf`, replacing it with the sharp `fa-windows` logo from an installed Nerd Font (U+F17A). Every other glyph and the character map stay identical.

- The original font is backed up to `/var/lib/flip-to-windows/` first.
- On Arch-based systems, a pacman hook re-applies the patch after every Noctalia update. Without it, updates bring back the rounded icon.
- `pacman -Qkk noctalia` reports the font as modified. That's expected.
- `uninstall.sh` restores the original. So does reinstalling the package.

Requires `python-fonttools` and any Nerd Font (e.g. `ttf-meslo-nerd`). The patched font is built locally and never distributed.

## Uninstall

```sh
./uninstall.sh
```

This removes the script, the sudoers rule, the Hyprland shortcut (only the block the installer added), the Noctalia Flip button (restored to "Lock & Suspend"), the font patch and pacman hook, and any pending BootNext.

## Troubleshooting

**Check the log first:** `journalctl -t flip-to-windows`.

| Symptom | Cause / fix |
|---|---|
| "Kernel was updated since boot" | Reboot normally once, then flip. |
| "Hibernate request was refused" | Usually not enough swap for the memory in use. Close heavy apps (browsers, VMs) and check `journalctl -t systemd-sleep`. |
| "Hibernate FAILED, stayed in Linux: … Cannot allocate memory" | The snapshot didn't fit in free RAM. The script already moves the disk swap to the top priority during a flip, so memory gets swapped to disk instead of zram (zram is in RAM and frees almost nothing). If it still fails, close memory-hungry apps and retry. Details: `journalctl -k \| grep -i hibernation`. |
| The shortcut does nothing | Run `sudo -k; sudo -n flip-to-windows --dry-run`. If it asks for a password, the sudoers rule isn't active (`/etc/sudoers.d/zz-flip-to-windows`). |
| The machine powered off instead of rebooting | Your firmware ignored the reboot mode. Press the power button; BootNext is still set, so Windows starts. |
| Linux resumed instead of Windows | The firmware ignored BootNext. Use the firmware boot menu (often F12 or Esc) to pick Windows, or report your machine model. |
| Windows boots when you wanted Linux | A Windows update moved Windows first in the boot order. Pick Linux in the firmware boot menu, then `sudo efibootmgr -o <linux>,<windows>,…`. |
| A fresh Linux session instead of your old one | The wrong boot entry or kernel was picked, or the resume failed. Check `journalctl -b -1 -t systemd-sleep` and `journalctl -b -k \| grep -i hibernation`. |
| Windows offers a disk check every time | A FAT partition stayed mounted. Look for "could not unmount" in the log, or for another FAT mount point the script doesn't know about. |
| The clock is hours off after resuming | Windows keeps the hardware clock in local time, Linux in UTC. The script restarts `systemd-timesyncd` about a minute after resuming, which corrects the clock once you're online (with another time service, resync it yourself). To fix the cause, make Windows use UTC: in an administrator terminal, run `reg add "HKLM\SYSTEM\CurrentControlSet\Control\TimeZoneInformation" /v RealTimeIsUniversal /t REG_DWORD /d 1 /f`, then restart Windows. |
| Wi-Fi dead after resume | Some Wi-Fi cards (e.g. Realtek RTL8822CE / `rtw88`) don't always survive sleep. Try `sudo modprobe -r <driver> && sudo modprobe <driver>`. If the log says "device inaccessible", hibernate and power on again, or reboot. |
| No icon on the Flip button | The glyph name isn't in Noctalia's font. Use `brand-windows-filled`. |

## Files

| Path | What |
|---|---|
| `bin/flip-to-windows` | The flip script (installed to `/usr/local/bin`) |
| `lib/noctalia-font` | Applies/restores the icon patch; called by the pacman hook |
| `lib/patch-noctalia-font.py` | Replaces the one glyph (fontTools) |
| `lib/noctalia-session.py` | Adds/removes the Flip button in Noctalia's config |
| `install.sh`, `uninstall.sh` | Setup and removal |

## License

MIT. See [LICENSE](LICENSE).
The Windows logo glyph is taken at install time from your own Nerd Font (Font Awesome brand icon) and is not included in this repository. Windows is a trademark of Microsoft.
