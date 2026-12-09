#!/usr/bin/env bash
# Restore backup to a fresh CachyOS + ML4W 2.16 install. Copies back, chmods, prompts for kitty sudo patch.
set -euo pipefail
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
DOT="$REPO_DIR/dotfiles/.config"
LOC="$REPO_DIR/local/.local"
DRY=""
if [[ "${1:-}" == "--dry-run" ]]; then DRY="-n"; fi

restore_one() { # $1=src $2=dest
  if [[ -n "$DRY" ]]; then
    if [[ -e "$1" ]]; then rsync -aLn --itemize-changes "$1/" "$2/" 2>/dev/null || true; fi
    return 0
  fi
  mkdir -p "$(dirname "$2")"
  if [[ -e "$1" ]]; then rsync -aL "$1/" "$2/"; fi
}
restore_one "$DOT/hypr" ~/.config/hypr
restore_one "$DOT/kitty" ~/.config/kitty
restore_one "$DOT/quickshell" ~/.config/quickshell
restore_one "$DOT/sherlock" ~/.config/sherlock
restore_one "$DOT/systemd/user" ~/.config/systemd/user
restore_one "$DOT/waybar" ~/.config/waybar
restore_one "$DOT/rofi" ~/.config/rofi
restore_one "$DOT/swaync" ~/.config/swaync
restore_one "$DOT/ml4w/scripts" ~/.config/ml4w/scripts
restore_one "$DOT/ml4w/listeners" ~/.config/ml4w/listeners
restore_one "$DOT/ml4w/settings" ~/.config/ml4w/settings
restore_one "$DOT/ml4w/themes" ~/.config/ml4w/themes
restore_one "$DOT/ml4w-dock" ~/.config/ml4w-dock
restore_one "$DOT/ml4w-statusbar" ~/.config/ml4w-statusbar
restore_one "$DOT/fastfetch" ~/.config/fastfetch
restore_one "$DOT/fish" ~/.config/fish
restore_one "$LOC/lib/rofi-trial" "$HOME/.local/lib/rofi-trial"
if [[ -z "$DRY" ]]; then mkdir -p ~/.local/bin; fi
if [[ -z "$DRY" ]]; then cp -a "$LOC/bin/"* ~/.local/bin/ 2>/dev/null || true; fi
if [[ -z "$DRY" ]]; then mkdir -p ~/.local/share/ml4w-dock ~/.local/share/quickshell-overview ~/.local/share/ml4w-dotfiles-settings; fi
rsync -a --exclude='.git/' $DRY "$LOC/share/ml4w-dock/" ~/.local/share/ml4w-dock/ 2>/dev/null || true
rsync -a --exclude='.git/' $DRY "$LOC/share/quickshell-overview/" ~/.local/share/quickshell-overview/ 2>/dev/null || true
rsync -a --exclude='.git/' $DRY "$LOC/share/ml4w-dotfiles-settings/" ~/.local/share/ml4w-dotfiles-settings/ 2>/dev/null || true
if [[ -z "$DRY" ]]; then mkdir -p ~/.local/share/applications; fi
if [[ -z "$DRY" ]]; then cp -a "$LOC/share/applications/quake-kitty.desktop" ~/.local/share/applications/ 2>/dev/null || true; fi

if [[ -z "$DRY" ]]; then
  if [[ -f "$HOME/.local/lib/rofi-trial/build-smart.sh" ]]; then
    echo "Building the on-demand Rofi app/calculator plugin..."
    bash "$HOME/.local/lib/rofi-trial/build-smart.sh" || {
      echo "Rofi plugin build failed; install the documented build dependencies before activating QS." >&2
      exit 1
    }
  fi
  chmod +x ~/.config/kitty/*.py ~/.config/kitty/*.sh ~/.config/hypr/scripts/*.sh ~/.local/bin/* 2>/dev/null || true
  echo "--- kitty system patch (needs sudo, kitty 0.49.2) ---"
  cat "$DOT/kitty/KITTY_PATCH_STATE.txt" 2>/dev/null || true
  read -r -p "Re-apply kitty patch with sudo now? [y/N] " ans || ans="N"
  if [[ "$ans" == [yY]* ]]; then sudo bash ~/.config/kitty/apply-native-patch.sh; fi
  echo "Done. Run: hyprctl reload (then relog for dock/quickshell)."
else
  echo "DRY-RUN done, no changes made."
fi
