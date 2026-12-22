#!/usr/bin/env bash
set -euo pipefail
# Right-bar spacing contract: the system tray chip reserves 8px of padding
# plus 1px inside each 20px icon cell on its right. The tray Loader cancels
# that against the 14px row gap so tray→keyboard visually matches the tight
# keyboard→mic gap.
app="$HOME/.config/quickshell/StatusbarApp"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }

grep -q 'Layout.rightMargin: modelData === "systemtray"' "$app/StatusbarWindow.qml" \
  || fail "systemtray Loader must cancel its right padding"
grep -A2 'Layout.rightMargin: modelData === "systemtray"' "$app/StatusbarWindow.qml" \
  | grep -q 'root.settings.systemtray.chip ? 8 : 0' \
  || fail "systemtray right margin must follow the chip padding"

# Center pairs: weather pads 6px on its right, pomo 6px on its left, and the
# bell button 6px on its left; cancel that extra so all three gaps match.
grep -q 'Layout.rightMargin: (modelData === "weather" || modelData === "clock") ? -8 : 0' "$app/StatusbarWindow.qml" \
  || fail "weather/clock Loaders must tighten the outer and middle center gaps"
grep -q 'Layout.leftMargin: modelData === "swaync" ? -13 : 0' "$app/StatusbarWindow.qml" \
  || fail "swaync Loader must tighten the pomo→bell gap"
grep -q 'anchors.horizontalCenterOffset:' "$app/StatusbarWindow.qml" \
  && grep -A6 'anchors.horizontalCenterOffset:' "$app/StatusbarWindow.qml" \
    | grep -q 'root.clockRef.parent' \
  || fail "center row must offset so the clock stays at the bar's center"

printf 'PASS: statusbar right spacing contract\n'
