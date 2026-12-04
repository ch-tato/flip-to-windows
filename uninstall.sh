#!/usr/bin/env bash
# flip-to-windows uninstaller: removes everything install.sh added.
# Run as your normal user (not with sudo); it asks for your password when needed.
set -uo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BIN=/usr/local/bin/flip-to-windows
LIBDIR=/usr/local/lib/flip-to-windows
STATE=/var/lib/flip-to-windows
SUDOERS=/etc/sudoers.d/zz-flip-to-windows
PACMAN_HOOK=/etc/pacman.d/hooks/90-flip-to-windows-noctalia-font.hook
HYPR_DIR=${XDG_CONFIG_HOME:-$HOME/.config}/hypr
NOCTALIA_CFG=${XDG_CONFIG_HOME:-$HOME/.config}/noctalia/config.toml
MARK_BEGIN=">>> flip-to-windows >>>"
MARK_END="<<< flip-to-windows <<<"

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as your normal user, not with sudo." >&2
  exit 1
fi
echo "Removing flip-to-windows (needs sudo)..."
sudo -v || exit 1

# Hyprland shortcut (only the block install.sh added, between its markers)
for cfg in "$HYPR_DIR/hyprland.lua" "$HYPR_DIR/hyprland.conf"; do
  if [ -f "$cfg" ] && grep -q "$MARK_BEGIN" "$cfg"; then
    sed -i "/$MARK_BEGIN/,/$MARK_END/d" "$cfg"
    echo "  removed shortcut from $cfg"
    command -v hyprctl >/dev/null && hyprctl reload >/dev/null 2>&1
  fi
done
if grep -rqs "flip-to-windows" "$HYPR_DIR"; then
  echo "  note: a flip-to-windows shortcut you added by hand is still in $HYPR_DIR:"
  grep -rns "flip-to-windows" "$HYPR_DIR" | sed 's/^/    /'
fi

# Noctalia session menu button
if [ -f "$NOCTALIA_CFG" ] && command -v python3 >/dev/null; then
  python3 "$REPO/lib/noctalia-session.py" remove "$NOCTALIA_CFG" | sed 's/^/  /'
fi

# Noctalia font patch
sudo rm -f "$PACMAN_HOOK"
if [ -x "$LIBDIR/noctalia-font" ] && [ -f /usr/share/noctalia/assets/fonts/noctalia-tabler.ttf ]; then
  sudo "$LIBDIR/noctalia-font" restore | sed 's/^/  /'
fi

# Core
sudo rm -f "$SUDOERS" "$BIN" /run/systemd/sleep.conf.d/90-flip-to-windows.conf /run/flip-to-windows.lock
sudo rm -rf "$LIBDIR" "$STATE"
sudo efibootmgr --delete-bootnext >/dev/null 2>&1
echo "  removed $BIN, $SUDOERS, $LIBDIR"

echo "Done. Restart Noctalia (log out and in) if you used the session button or the icon."
