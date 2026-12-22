#!/usr/bin/env bash
set -euo pipefail
# Quota module contract: collapse typing, unconditional debounce, Muse ref
# tracking, destruction guards, autohide reveal (final-review regressions).
app="$HOME/.config/quickshell/StatusbarApp"
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
need() { grep -q "$2" "$1" || fail "$3"; }
ban() { grep -q "$2" "$1" && fail "$3"; return 0; }

[[ -f "$app/QuotaPill.qml" ]] || fail "QuotaPill.qml missing"
need "$app/QuotaPill.qml" "property var weekly" "weekly must be var so null stays null (real turns null into 0)"
ban "$app/QuotaPill.qml" "property real weekly" "weekly must not be typed real (null becomes 0, pill never collapses)"

need "$app/QuotaState.qml" "function refresh" "QuotaState must expose refresh()"
ban "$app/QuotaState.qml" "if (!force" "30s debounce must apply unconditionally, force only picks --force"

need "$app/QuotaPanel.qml" "modC" "QuotaPanel must track the Muse pill (modC) for hover cancel/schedule"
need "$app/QuotaPanel.qml" "component QuotaPinButton" "pill visibility control must be a pin/unpin button, not a switch"
ban "$app/QuotaPanel.qml" "QuotaPillSwitch" "the old toggle switch must be gone"
need "$app/QuotaPanel.qml" "in use" "popup must badge the account active in OpenCode"
need "$app/QuotaState.qml" "active: entry.active" "pending discovered rows must carry the active flag"
need "$app/StatusbarWindow.qml" "quotaRefMuse" "StatusbarWindow must track the Muse pill ref"
need "$app/StatusbarWindow.qml" "quotaPanelState.close()" "focus-grab clear must close quota panel"
grep -A2 "readonly property bool revealed" "$app/StatusbarWindow.qml" | grep -q "quotaOpen" \
  || fail "revealed must include quotaOpen so IPC popup-only mode anchors to a visible bar"

for ref in quotaRefGpt quotaRefGo quotaRefMuse; do
  need "$app/StatusbarWindow.qml" "root.$ref = this" "$ref must be set on pill completion"
  grep -A3 "root.$ref = this" "$app/StatusbarWindow.qml" >/dev/null \
    && grep -A6 "onDestruction" "$app/StatusbarWindow.qml" | grep -q "$ref" \
    || fail "$ref must be nulled on destruction (identity-guarded)"
done

need "$app/QuotaState.qml" 'property string pillWindow: "5h"' "pillWindow must default to 5h"
need "$app/QuotaState.qml" "pill_window" "prefs must read optional pill_window"
need "$app/QuotaState.qml" '"weekly"' "pill_window must validate to 5h or weekly"
ban "$app/QuotaState.qml" 'state\.pillWindow = parsed\.pill_window$' \
  "pill_window must not be assigned unvalidated"
[[ $(grep -c 'pill_window:' "$app/QuotaState.qml") -ge 2 ]] \
  || fail "pill_window must be included in both save paths"
grep -A12 'function runtimeSnapshot' "$app/QuotaState.qml" | grep -q 'pillWindow:' \
  || fail "runtime snapshot must include pillWindow"
grep -A12 'function restoreRuntime' "$app/QuotaState.qml" | grep -q 'snapshot\.pillWindow' \
  || fail "rollback must restore pillWindow"
need "$app/QuotaState.qml" "function togglePillWindow" "QuotaState must expose togglePillWindow()"
grep -A8 'function togglePillWindow' "$app/QuotaState.qml" | grep -q 'state.pillWindow =' \
  || fail "togglePillWindow must update pillWindow"
grep -A8 'function togglePillWindow' "$app/QuotaState.qml" | grep -q 'state.savePillPrefs()' \
  || fail "togglePillWindow must use the existing save flow"
if grep -A8 'function togglePillWindow' "$app/QuotaState.qml" \
  | grep -qE 'refresh\(|state\.(gptPrefs|providerPrefs|trackedAccounts|accountAliases)[[:space:]]*='; then
  fail "togglePillWindow must change only pillWindow and not refresh"
fi

need "$app/QuotaPanel.qml" "Pill:" "period switch label must start with Pill:"
need "$app/QuotaPanel.qml" "pillWindow" "period switch must use state.pillWindow"
grep -A6 'pillWindow' "$app/QuotaPanel.qml" | grep -q 'Weekly' \
  || fail "period switch must label the weekly window Pill: Weekly"
grep -A6 'pillWindow' "$app/QuotaPanel.qml" | grep -q '5h' \
  || fail "period switch must label the 5h window Pill: 5h"
need "$app/QuotaPanel.qml" "togglePillWindow()" "period switch must call togglePillWindow()"
grep -A16 'id: titleRow' "$app/QuotaPanel.qml" | grep -q 'TextButton' \
  || fail "period switch must be a TextButton in the popup title row"
grep -A16 'id: titleRow' "$app/QuotaPanel.qml" | grep -A5 'TextButton' | grep -q 'accessibleName:' \
  || fail "period switch TextButton must expose an accessible name"
grep -A16 'id: titleRow' "$app/QuotaPanel.qml" | grep -A8 'TextButton' | grep -q 'togglePillWindow()' \
  || fail "period switch TextButton must call togglePillWindow()"
if grep -A16 'id: titleRow' "$app/QuotaPanel.qml" | grep -A8 'TextButton' | grep -q 'refresh'; then
  fail "period switch must not refresh"
fi

need "$app/QuotaPill.qml" "pillWindow" "QuotaPill must use state.pillWindow"
need "$app/QuotaPill.qml" "windowPercent" "QuotaPill must read the selected window"
grep -A3 'Quota\.gptSegments(' "$app/QuotaPill.qml" | grep -qE 'pillWindow|windowId|selectedWindow' \
  || fail "QuotaPill must pass the selected window to gptSegments"
grep -A3 'Quota\.windowPercent(' "$app/QuotaPill.qml" | grep -qE 'pillWindow|windowId|selectedWindow|"weekly"' \
  || fail "QuotaPill must pass a window to windowPercent"
grep -A6 '"muse"' "$app/QuotaPill.qml" | grep -qE '"weekly"|weeklyPercent' \
  || fail "QuotaPill must keep Muse on the weekly window"
need "$app/QuotaPill.qml" "button.*Qt.RightButton" "QuotaPill must dispatch right-click"
need "$app/QuotaPill.qml" "state.refresh(true)" "QuotaPill right-click must request a guarded refresh"
grep -B4 'state.refresh(true)' "$app/QuotaPill.qml" | grep -q 'dwellTimer.stop()' \
  || fail "QuotaPill right-click must stop dwellTimer"
need "$app/QuotaPill.qml" "pill.activate()" "QuotaPill left-click must still call activate()"
need "$app/QuotaPill.qml" "acceptedButtons.*Qt.MiddleButton" "QuotaPill must accept middle-click"
need "$app/QuotaPill.qml" "togglePillWindow()" "QuotaPill middle-click must toggle the pill window"
grep -B4 'togglePillWindow()' "$app/QuotaPill.qml" | grep -q 'dwellTimer.stop()' \
  || fail "QuotaPill middle-click must stop dwellTimer"
grep -A4 'mouse.button === Qt.MiddleButton' "$app/QuotaPill.qml" | grep -q 'return' \
  || fail "QuotaPill middle-click must return before activate()"
need "$app/QuotaRefreshMark.qml" "RotationAnimator" "refresh mark must animate its rotation"
need "$app/QuotaRefreshMark.qml" "running: mark.spinning" "refresh mark must animate only while spinning"
need "$app/QuotaRefreshMark.qml" "property color color" "refresh mark must expose an ink color"
need "$app/QuotaRefreshMark.qml" "strokeStyle = mark.color" "refresh mark must paint with its ink color"
need "$app/QuotaRefreshMark.qml" "onColorChanged: canvas.requestPaint()" \
  "refresh mark must repaint when its ink color changes"
need "$app/QuotaPill.qml" "QuotaRefreshMark" "QuotaPill must show the refresh mark"
need "$app/QuotaPill.qml" "state.refreshing" "QuotaPill refresh mark must follow state.refreshing"
grep -A6 'QuotaRefreshMark' "$app/QuotaPill.qml" | grep -q 'visible: pill.refreshing' \
  || fail "QuotaPill refresh mark must be visible only while refreshing"
grep -A8 'QuotaRefreshMark' "$app/QuotaPill.qml" \
  | grep -q 'color: pill.active ? Theme.background : Theme.primary' \
  || fail "QuotaPill refresh mark must invert ink while hovered"
grep -A8 'QuotaRefreshMark' "$app/QuotaPill.qml" \
  | grep -q 'spinning: refreshSpinner.visible' \
  || fail "QuotaPill refresh mark must spin while refreshing"
need "$app/QuotaPill.qml" "windowBadge" "QuotaPill must show the 5h/Weekly window badge"
need "$app/QuotaPill.qml" 'selectedWindow === "weekly" ? "Weekly" : "5h"' \
  "QuotaPill badge must follow selectedWindow"
grep -A10 'id: windowBadge' "$app/QuotaPill.qml" | grep -q 'visible: !pill.collapsed' \
  || fail "QuotaPill window badge must stay visible without hover"
grep -A10 'id: windowBadge' "$app/QuotaPill.qml" \
  | grep -q 'color: pill.active ? Theme.background : Theme.primary' \
  || fail "QuotaPill window badge must invert ink while hovered"

need "$app/QuotaGroupModule.qml" "pillWindow" "QuotaGroupModule must use state.pillWindow"
need "$app/QuotaGroupModule.qml" "windowPercent" "QuotaGroupModule must read the selected window"
grep -A3 'Quota\.gptSegments(' "$app/QuotaGroupModule.qml" | grep -qE 'pillWindow|windowId|selectedWindow' \
  || fail "QuotaGroupModule must pass the selected window to gptSegments"
grep -A3 'Quota\.windowPercent(' "$app/QuotaGroupModule.qml" | grep -qE 'pillWindow|windowId|selectedWindow|"weekly"' \
  || fail "QuotaGroupModule must pass a window to windowPercent"
grep -A6 '"muse"' "$app/QuotaGroupModule.qml" | grep -qE '"weekly"|weeklyPercent' \
  || fail "QuotaGroupModule must keep Muse on the weekly window"
need "$app/QuotaGroupModule.qml" "button.*Qt.RightButton" "QuotaGroupModule must dispatch right-click"
need "$app/QuotaGroupModule.qml" "state.refresh(true)" "QuotaGroupModule right-click must request a guarded refresh"
grep -B4 'state.refresh(true)' "$app/QuotaGroupModule.qml" | grep -q 'dwellTimer.stop()' \
  || fail "QuotaGroupModule right-click must stop dwellTimer"
need "$app/QuotaGroupModule.qml" "group.activate()" "QuotaGroupModule left-click must still call activate()"
need "$app/QuotaGroupModule.qml" "acceptedButtons.*Qt.MiddleButton" "QuotaGroupModule must accept middle-click"
need "$app/QuotaGroupModule.qml" "togglePillWindow()" "QuotaGroupModule middle-click must toggle the pill window"
grep -B4 'togglePillWindow()' "$app/QuotaGroupModule.qml" | grep -q 'dwellTimer.stop()' \
  || fail "QuotaGroupModule middle-click must stop dwellTimer"
grep -A4 'mouse.button === Qt.MiddleButton' "$app/QuotaGroupModule.qml" | grep -q 'return' \
  || fail "QuotaGroupModule middle-click must return before activate()"
need "$app/QuotaGroupModule.qml" "QuotaRefreshMark" "QuotaGroupModule must show the refresh mark"
need "$app/QuotaGroupModule.qml" "state.refreshing" "QuotaGroupModule refresh mark must follow state.refreshing"
grep -A6 'QuotaRefreshMark' "$app/QuotaGroupModule.qml" | grep -q 'visible: group.refreshing' \
  || fail "QuotaGroupModule refresh mark must be visible only while refreshing"
grep -A8 'QuotaRefreshMark' "$app/QuotaGroupModule.qml" \
  | grep -q 'color: group.active ? Theme.background : Theme.primary' \
  || fail "QuotaGroupModule refresh mark must invert ink while hovered"
grep -A8 'QuotaRefreshMark' "$app/QuotaGroupModule.qml" \
  | grep -q 'spinning: refreshSpinner.visible' \
  || fail "QuotaGroupModule refresh mark must spin while refreshing"
need "$app/QuotaGroupModule.qml" "windowBadge" "QuotaGroupModule must show the 5h/Weekly window badge"
need "$app/QuotaGroupModule.qml" '!segGo.text && !segGpt.text && segMuse.text' \
  "QuotaGroupModule badge must label a Muse-only reading Weekly"
need "$app/QuotaGroupModule.qml" 'pillWindow === "weekly" ? "Weekly" : "5h"' \
  "QuotaGroupModule badge must follow pillWindow"
grep -A10 'id: windowBadge' "$app/QuotaGroupModule.qml" | grep -q 'visible: !group.collapsed' \
  || fail "QuotaGroupModule window badge must stay visible without hover"
grep -A10 'id: windowBadge' "$app/QuotaGroupModule.qml" \
  | grep -q 'color: group.active ? Theme.background : Theme.primary' \
  || fail "QuotaGroupModule window badge must invert ink while hovered"
need "$app/QuotaPanel.qml" "QuotaRefreshMark" "popup refresh mark must reuse the shared component"
need "$app/QuotaPanel.qml" "spinning: action.spinning" "popup refresh mark must keep its spinning binding"

echo "PASS: quota contract"
