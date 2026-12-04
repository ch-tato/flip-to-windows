#!/usr/bin/env bash
# flip-to-windows installer.
#
#   ./install.sh            check the system, then install (asks before each optional part)
#   ./install.sh --check    only run the checks, change nothing
#   ./install.sh --yes      install everything that applies without asking
#
# Run as your normal user (not with sudo); it asks for your password when needed.
set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN=/usr/local/bin/flip-to-windows
LIBDIR=/usr/local/lib/flip-to-windows
SUDOERS=/etc/sudoers.d/zz-flip-to-windows
PACMAN_HOOK=/etc/pacman.d/hooks/90-flip-to-windows-noctalia-font.hook
HYPR_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/hypr
NOCTALIA_CFG=${XDG_CONFIG_HOME:-$HOME/.config}/noctalia/config.toml
MARK_BEGIN=">>> flip-to-windows >>>"
MARK_END="<<< flip-to-windows <<<"

CHECK_ONLY=0; ASSUME_YES=0
for a in "$@"; do
  case "$a" in
    --check) CHECK_ONLY=1 ;;
    --yes|-y) ASSUME_YES=1 ;;
    -h|--help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done

if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B= G= Y= R= N=; fi
ok()   { echo "  ${G}✔${N} $*"; }
warn() { echo "  ${Y}!${N} $*"; WARNINGS=$((WARNINGS+1)); }
bad()  { echo "  ${R}✘${N} $*"; FAILURES=$((FAILURES+1)); }
step() { echo; echo "${B}$*${N}"; }
ask()  { # ask "question" -> 0 for yes (default yes)
  [ "$ASSUME_YES" = 1 ] && return 0
  local r; read -r -p "  $1 [Y/n] " r </dev/tty || true
  [[ ! "$r" =~ ^[Nn] ]]
}
WARNINGS=0; FAILURES=0

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your normal user, not with sudo. It asks for your password when needed." >&2
  exit 1
fi

# ---------------------------------------------------------------- checks ----
step "Checking this system"

[ -d /sys/firmware/efi ] && ok "Booted in UEFI mode" || bad "Not booted in UEFI mode (BootNext needs UEFI)"

missing=""
for c in efibootmgr systemctl busctl flock findmnt mountpoint logger sudo visudo; do
  command -v "$c" >/dev/null || missing="$missing $c"
done
[ -z "$missing" ] && ok "Required tools present" || bad "Missing tools:$missing"

if command -v efibootmgr >/dev/null; then
  WIN=$(efibootmgr 2>/dev/null | sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\)[* ] Windows Boot Manager.*/\1/p' | head -n1)
  [ -n "$WIN" ] && ok "Windows Boot Manager entry found (Boot$WIN)" || bad "No 'Windows Boot Manager' boot entry found"
fi

if grep -qw disk /sys/power/state 2>/dev/null && grep -qw reboot /sys/power/disk 2>/dev/null; then
  ok "Kernel supports hibernation with reboot mode"
else
  bad "Kernel hibernation (or its 'reboot' mode) is not available"
fi

lockdown=$(cat /sys/kernel/security/lockdown 2>/dev/null || echo "[none]")
case "$lockdown" in
  *"[none]"*) ok "Kernel lockdown off (hibernation allowed)" ;;
  *) bad "Kernel lockdown is active ($lockdown); it usually disables hibernation (Secure Boot?)" ;;
esac

can=$(busctl call org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager CanHibernate 2>/dev/null | awk '{print $2}' | tr -d '"')
[ "$can" = "yes" ] && ok "systemd-logind allows hibernation" || bad "systemd-logind says CanHibernate=${can:-unknown} (set up swap and resume= first)"

resume=$(cat /sys/power/resume 2>/dev/null || echo "0:0")
[ "$resume" != "0:0" ] && ok "Resume device configured ($resume)" || bad "No resume device configured (kernel parameter resume=...)"

swap_kb=$(awk 'NR>1 && $1 !~ /zram/ {s+=$3} END {print s+0}' /proc/swaps)
used_kb=$(awk '/MemTotal/ {t=$2} /MemAvailable/ {a=$2} END {print t-a}' /proc/meminfo)
if [ "$swap_kb" -eq 0 ]; then
  bad "No disk swap found (zram can't hold a hibernation image)"
elif [ "$swap_kb" -lt "$used_kb" ]; then
  warn "Disk swap ($((swap_kb/1024)) MiB) is smaller than memory in use now ($((used_kb/1024)) MiB); hibernating may fail under heavy load"
else
  ok "Disk swap: $((swap_kb/1024)) MiB"
fi

shared=$(findmnt -rno TARGET,FSTYPE | awk '$2 ~ /^(ntfs|ntfs3|fuseblk|exfat)$/ {print $1}' | tr '\n' ' ')
[ -z "$shared" ] && ok "No Windows-readable data partitions mounted" \
  || warn "Mounted: $shared- Windows can write to these; never change them in Windows while Linux is hibernated, or unmount them before flipping"

if [ "$FAILURES" -gt 0 ]; then
  echo; echo "${R}$FAILURES check(s) failed.${N} Fix them first (see README, 'Requirements'). Nothing was changed."
  exit 1
fi
if [ "$CHECK_ONLY" = 1 ]; then
  echo; echo "${G}All required checks passed${N} ($WARNINGS warning(s)). Nothing was changed."
  exit 0
fi

# ---------------------------------------------------------------- core ------
step "Installing flip-to-windows (needs sudo)"
sudo -v

sudo install -D -m 755 -o root -g root "$REPO/bin/flip-to-windows" "$BIN"
sudo install -D -m 755 -o root -g root "$REPO/lib/noctalia-font" "$LIBDIR/noctalia-font"
sudo install -D -m 644 -o root -g root "$REPO/lib/patch-noctalia-font.py" "$LIBDIR/patch-noctalia-font.py"
ok "Installed $BIN"

tmp=$(mktemp)
echo "$USER ALL=(root) NOPASSWD: $BIN" > "$tmp"
if sudo visudo -cqf "$tmp"; then
  sudo install -m 440 -o root -g root "$tmp" "$SUDOERS"
  ok "Passwordless rule for $USER (only this one command): $SUDOERS"
else
  bad "Generated sudoers rule failed validation; not installed"
fi
rm -f "$tmp"

# ---------------------------------------------------------------- Hyprland --
if command -v hyprctl >/dev/null && [ -d "$HYPR_DIR" ]; then
  step "Hyprland keyboard shortcut: SUPER+CTRL+ALT+W"
  if grep -rqs "flip-to-windows" "$HYPR_DIR"; then
    ok "A flip-to-windows shortcut is already in $HYPR_DIR; left as is"
  elif hyprctl binds 2>/dev/null | awk '/^bind/{m=0} /modmask: 76$/{m=1} m && /key: W$/{f=1} END{exit !f}'; then
    warn "SUPER+CTRL+ALT+W is already used; add your own shortcut for: sudo $BIN"
  elif ask "Add the shortcut?"; then
    if [ -f "$HYPR_DIR/hyprland.lua" ]; then
      cfg="$HYPR_DIR/hyprland.lua"
      printf '\n-- %s\nhl.bind("SUPER + CONTROL + ALT + W", hl.dsp.exec_cmd("sudo %s"))\n-- %s\n' \
        "$MARK_BEGIN" "$BIN" "$MARK_END" >> "$cfg"
    else
      cfg="$HYPR_DIR/hyprland.conf"
      printf '\n# %s\nbind = SUPER CTRL ALT, W, exec, sudo %s\n# %s\n' \
        "$MARK_BEGIN" "$BIN" "$MARK_END" >> "$cfg"
    fi
    hyprctl reload >/dev/null 2>&1 || true
    if [ -n "$(hyprctl configerrors 2>/dev/null | tr -d '[:space:]')" ]; then
      sed -i "/$MARK_BEGIN/,/$MARK_END/d" "$cfg"
      hyprctl reload >/dev/null 2>&1 || true
      warn "Hyprland reported a config error; shortcut removed again. Add it by hand (see README)"
    else
      ok "Shortcut added to $cfg"
    fi
  fi
fi

# ---------------------------------------------------------------- Noctalia --
if command -v noctalia >/dev/null && [ -f "$NOCTALIA_CFG" ]; then
  step "Noctalia session menu: replace 'Lock & Suspend' with 'Flip'"
  if [ "$(python3 "$REPO/lib/noctalia-session.py" status "$NOCTALIA_CFG")" = present ]; then
    ok "Flip button already present"
  elif ask "Replace the 'Lock & Suspend' button with 'Flip'?"; then
    python3 "$REPO/lib/noctalia-session.py" add "$NOCTALIA_CFG" | sed 's/^/  /' || warn "Could not edit $NOCTALIA_CFG"
  fi

  step "Noctalia: sharp Windows logo for the Flip button (patches one icon in Noctalia's font)"
  if ! python3 -c 'import fontTools' 2>/dev/null; then
    warn "python fonttools not installed (Arch: sudo pacman -S python-fonttools); skipped"
  elif [ -z "$(fc-list ':charset=f17a' file 2>/dev/null | grep -i 'nerd')" ]; then
    warn "No Nerd Font installed (Arch: sudo pacman -S ttf-meslo-nerd); skipped"
  elif [ "$(sudo "$LIBDIR/noctalia-font" status 2>/dev/null || true)" = active ]; then
    ok "Sharp logo already active"
  elif ask "Install the sharp logo (original font is backed up; undone by uninstall.sh)?"; then
    if sudo "$LIBDIR/noctalia-font" apply | sed 's/^/  /'; then
      if command -v pacman >/dev/null; then
        sudo mkdir -p "$(dirname "$PACMAN_HOOK")"
        sudo tee "$PACMAN_HOOK" >/dev/null <<EOF
[Trigger]
Operation = Install
Operation = Upgrade
Type = Package
Target = noctalia
Target = noctalia-git

[Action]
Description = flip-to-windows: re-applying the sharp Windows logo to Noctalia's font...
When = PostTransaction
Exec = $LIBDIR/noctalia-font hook
EOF
        ok "pacman hook installed: the logo is re-applied after Noctalia updates"
      fi
      echo "  Restart Noctalia (log out and in) to see the new icon."
    else
      warn "Font patch not applied (see message above)"
    fi
  fi
fi

# ---------------------------------------------------------------- verify ----
step "Verifying"
sudo -k
if sudo -n "$BIN" --dry-run >/dev/null 2>&1; then
  ok "'sudo $BIN' runs without a password"
  ok "$(sudo -n "$BIN" --dry-run)"
else
  bad "'sudo -n $BIN --dry-run' failed; check $SUDOERS"
fi

echo
if [ "$FAILURES" -eq 0 ]; then
  echo "${G}${B}Done.${N} Save your work, then test it once from a terminal:"
else
  echo "${Y}${B}Installed with problems${N} (see above). When fixed, test it from a terminal:"
fi
cat <<EOF

    sudo flip-to-windows

  Linux hibernates and the machine reboots into Windows.
  To come back: in Windows, Start -> Power -> Restart. Linux resumes where you left off.
  Log of what happened:  journalctl -t flip-to-windows
EOF
