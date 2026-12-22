import Quickshell
import QtQuick
import QtQuick.Layouts
import qs.CustomTheme
import "QuotaFormat.js" as Quota

// One quota pill (provider id + label), showing the used-percent of the
// selected window (state.pillWindow; Muse always weekly) from QuotaState's
// cache. Collapses to zero width when there is no usable window
// (e.g. Muse web-only, or GPT never fetched) — the popup row carries
// the status text — unless the bar picked it as the fallback opener, where it
// shows "AI" so the popup stays reachable. A trailing "?" marks a stale
// (last-good) reading.
Rectangle {
    id: pill

    signal toggleRequested
    signal openRequested
    signal closeRequested

    property string providerId: ""
    property string label: ""
    property var state: null
    property bool focused: false
    // Set by the bar on the one pill that stays visible while every standalone
    // reading is hidden, so the popup keeps a single "AI" opener.
    property bool fallbackOpener: false

    readonly property var providerData: pill.state ? pill.state.provider(pill.providerId) : null
    // Muse exposes only a weekly window; Go and GPT follow the shared Pill switch.
    readonly property string selectedWindow: pill.providerId === "muse"
        ? "weekly" : (pill.state ? pill.state.pillWindow : "weekly")
    readonly property var gptReading: pill.state && pill.providerId === "gpt"
        ? Quota.gptSegments(pill.providerData, pill.state.gptPrefs, pill.state.nowMs, pill.selectedWindow).reduce(
            (best, reading) => !best || (best.stale && !reading.stale)
                || (best.stale === reading.stale && reading.usedPercent > best.usedPercent)
                ? reading : best, null)
        : null
    // var, not real: a real-typed property turns a null percent into 0,
    // which would break `collapsed` and display a fabricated 0%.
    readonly property var weekly: pill.providerId === "gpt"
        ? (pill.gptReading ? pill.gptReading.usedPercent : null)
        : (pill.state && pill.state.providerPillEnabled(pill.providerId)
            ? Quota.windowPercent(pill.providerData, pill.state.nowMs, pill.selectedWindow) : null)
    readonly property bool stale: pill.providerId === "gpt"
        ? !!pill.gptReading && pill.gptReading.stale
        : pill.providerData !== null && pill.providerData.status === "stale"
    readonly property bool fallback: pill.fallbackOpener && pill.weekly === null
    readonly property bool refreshing: pill.state ? !!pill.state.refreshing : false
    readonly property bool collapsed: pill.weekly === null && !pill.fallbackOpener
    readonly property bool active: mouseArea.containsMouse || pill.focused
    readonly property string pillText: pill.fallback
        ? "AI"
        : pill.label + (pill.gptReading && pill.gptReading.active ? "*" : "")
            + " " + Quota.availableText(pill.weekly) + (pill.stale ? "?" : "")

    function activate(): void {
        pill.toggleRequested()
    }

    function cancelClose(): void {
        closeTimer.stop()
    }

    function scheduleClose(): void {
        closeTimer.restart()
    }

    visible: !collapsed
    implicitWidth: collapsed ? 0 : row.implicitWidth + 6
    implicitHeight: 30
    radius: 15
    color: active ? Theme.primary : "transparent"
    Behavior on color { ColorAnimation { duration: 500; easing.type: Easing.OutQuint } }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 4

        Text {
            Layout.alignment: Qt.AlignVCenter
            text: pill.pillText
            color: pill.active ? Theme.background : Theme.primary
            font.family: Theme.fontFamily
            font.pixelSize: 13
            font.bold: true
            Behavior on color {
                ColorAnimation { duration: 500; easing.type: Easing.OutQuint }
            }
        }

        Text {
            id: windowBadge
            Layout.alignment: Qt.AlignVCenter
            visible: !pill.collapsed
            text: pill.selectedWindow === "weekly" ? "Weekly" : "5h"
            color: pill.active ? Theme.background : Theme.primary
            font.family: Theme.fontFamily
            font.pixelSize: 9
            font.bold: true
            Behavior on color {
                ColorAnimation { duration: 500; easing.type: Easing.OutQuint }
            }
        }

        QuotaRefreshMark {
            id: refreshSpinner
            visible: pill.refreshing && !pill.collapsed
            spinning: refreshSpinner.visible
            color: pill.active ? Theme.background : Theme.primary
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: 14
            implicitHeight: 14
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        cursorShape: Qt.PointingHandCursor
        onClicked: (mouse) => {
            if (mouse.button === Qt.MiddleButton) {
                dwellTimer.stop()
                if (pill.state)
                    pill.state.togglePillWindow()
                return
            }
            if (mouse.button === Qt.RightButton) {
                dwellTimer.stop()
                if (pill.state)
                    pill.state.refresh(true)
                return
            }
            pill.activate()
        }
        onEntered: {
            closeTimer.stop()
            dwellTimer.start()
        }
        onPositionChanged: dwellTimer.restart()
        onExited: {
            dwellTimer.stop()
            closeTimer.start()
        }
    }

    Timer {
        id: dwellTimer
        interval: 250
        onTriggered: pill.openRequested()
    }
    Timer {
        id: closeTimer
        interval: 1000
        onTriggered: pill.closeRequested()
    }
}
