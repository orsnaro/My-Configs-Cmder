#!/usr/bin/env bash
# Re-backup live Hyprland ML4W configs into this folder. Idempotent.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
DOT="$REPO_DIR/dotfiles/.config"
LOC="$REPO_DIR/local/.local"
mkdir -p "$DOT" "$LOC/bin" "$LOC/share/applications"
mkdir -p "$DOT/ml4w/scripts" "$DOT/ml4w/settings" "$DOT/ml4w/listeners"

# Hyprland's on-demand launcher is source-backed; rebuild its ABI-specific plugin on restore.
if [[ -f "$HOME/.local/bin/rofi-trial" ]]; then
    cp -L -- "$HOME/.local/bin/rofi-trial" "$LOC/bin/rofi-trial"
    mkdir -p "$LOC/lib/rofi-trial"
    rsync -aL --exclude='*.so' --exclude='.*' --exclude='__pycache__/' --exclude='*.pyc' \
        "$HOME/.local/lib/rofi-trial/" "$LOC/lib/rofi-trial/"
fi
if [[ -f "$HOME/.config/ml4w/listeners/gtk-theme-switcher.sh" ]]; then
    cp -L -- "$HOME/.config/ml4w/listeners/gtk-theme-switcher.sh" "$DOT/ml4w/listeners/"
fi
for theme in glass modern transparent glass-walker modern-walker; do
    if [[ -f "$HOME/.config/ml4w/themes/$theme/theme.sh" ]]; then
        mkdir -p "$DOT/ml4w/themes/$theme"
        cp -L -- "$HOME/.config/ml4w/themes/$theme/theme.sh" "$DOT/ml4w/themes/$theme/"
    fi
done

rsync -aL --delete --exclude='*.bak' --exclude='__pycache__/' ~/.config/hypr/ "$DOT/hypr/"
rsync -aL --delete --exclude='*.bak' --exclude='__pycache__/' --exclude='*.pyc' --exclude='backup-*/' ~/.config/kitty/ "$DOT/kitty/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/quickshell/ "$DOT/quickshell/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/waybar/ "$DOT/waybar/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/rofi/ "$DOT/rofi/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/swaync/ "$DOT/swaync/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' --exclude='wallpapers/' ~/.config/ml4w/scripts/ "$DOT/ml4w/scripts/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' --exclude='wallpapers/' ~/.config/ml4w/settings/ "$DOT/ml4w/settings/"

# Sherlock and the night-mode schedule are manual pieces outside the ML4W
# snapshot: the launcher config, the timer/service, and the two scripts.
mkdir -p "$DOT/sherlock" "$DOT/systemd/user"
rsync -aL --delete --exclude='*.bak' ~/.config/sherlock/ "$DOT/sherlock/"
cp -L -- ~/.config/systemd/user/sherlock.service \
          ~/.config/systemd/user/nightmode-schedule.service \
          ~/.config/systemd/user/nightmode-schedule.timer "$DOT/systemd/user/"
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/ml4w-dock/ "$DOT/ml4w-dock/" 2>/dev/null || true
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/ml4w-statusbar/ "$DOT/ml4w-statusbar/" 2>/dev/null || true
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/fastfetch/ "$DOT/fastfetch/" 2>/dev/null || true
rsync -aL --delete --exclude='*.bak' --exclude='.git/' --exclude='__pycache__/' --exclude='*.pyc' ~/.config/fish/ "$DOT/fish/" 2>/dev/null || true

cp -a ~/.local/bin/hypr-switch-xkblayout ~/.local/bin/hypr-sysinfo ~/.local/bin/hypr-weather ~/.local/bin/hypr-current-xkblayout ~/.local/bin/qs-lazy-toggle "$LOC/bin/" 2>/dev/null || true
cp -a ~/.local/bin/glaze-* "$LOC/bin/" 2>/dev/null || true
cp -a ~/.local/bin/albion-data-watch "$LOC/bin/" 2>/dev/null || true
cp -L -- ~/.local/bin/sherlock-launch ~/.local/bin/nightmode-schedule "$LOC/bin/" 2>/dev/null || true
rm -f "$LOC/bin/cemu-mousepad.py" 2>/dev/null || true
rsync -a --delete --exclude='.git/' --exclude='.github/' ~/.local/share/ml4w-dock/ "$LOC/share/ml4w-dock/" 2>/dev/null || true
rsync -a --delete --exclude='.git/' --exclude='.github/' ~/.local/share/quickshell-overview/ "$LOC/share/quickshell-overview/" 2>/dev/null || true
rsync -a --delete --exclude='.git/' --exclude='.github/' ~/.local/share/ml4w-dotfiles-settings/ "$LOC/share/ml4w-dotfiles-settings/" 2>/dev/null || true
mkdir -p "$LOC/share/applications"
cp -a ~/.local/share/applications/quake-kitty.desktop "$LOC/share/applications/" 2>/dev/null || true

kitty --version > "$DOT/kitty/KITTY_PATCH_STATE.txt" 2>/dev/null || echo "kitty unknown" > "$DOT/kitty/KITTY_PATCH_STATE.txt"
echo "tabs.py resize_divider count: $(grep -c resize_divider /usr/lib/kitty/kitty/tabs.py 2>/dev/null || echo 0)" >> "$DOT/kitty/KITTY_PATCH_STATE.txt"
(cd "$DOT/kitty/patches" && ls *.diff) >> "$DOT/kitty/KITTY_PATCH_STATE.txt" 2>/dev/null || true

(cd "$REPO_DIR" && find dotfiles local -type f | sort > manifest.txt; wc -l manifest.txt; du -sh --exclude=wallpapers .)
echo BACKUP_OK
