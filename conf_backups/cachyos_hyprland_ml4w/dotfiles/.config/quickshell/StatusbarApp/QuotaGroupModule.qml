import Quickshell
import QtQuick
import QtQuick.Layouts
import qs.CustomTheme
import "QuotaFormat.js" as Quota

// One hover/click target for Go, GPT accounts, and Muse.
// Keep a compact popup opener even when no readings are visible.
Rectangle {
    id: group

    signal toggleRequested
    signal openRequested
    signal closeRequested

    property var state: null
    property bool focused: false

    readonly property bool active: mouseArea.containsMouse || group.focused
    readonly property var gptSegments: state
        ? Quota.gptSegments(state.provider("gpt"), state.gptPrefs, state.nowMs, state.pillWindow) : []
    readonly property bool collapsed: !state
    readonly property bool refreshing: group.state ? !!group.state.refreshing : false
    // Badge follows the readings actually shown: Go/GPT use the shared Pill
    // switch, while Muse is always weekly (a Muse-only pill is labelled so).
    readonly property string windowBadgeText: !segGo.text && !segGpt.text && segMuse.text
        ? "Weekly"
        : (group.state && group.state.pillWindow === "weekly" ? "Weekly" : "5h")

    function activate(): void {
        group.toggleRequested()
    }

    function cancelClose(): void {
        closeTimer.stop()
    }

    function scheduleClose(): void {
        closeTimer.restart()
    }

    component Segment: Text {
        property string providerId: ""
        property string label: ""

        readonly property var providerData: group.state ? group.state.provider(providerId) : null
        // Muse exposes only a weekly window; Go and GPT follow the shared Pill switch.
        readonly property string windowId: providerId === "muse"
            ? "weekly" : (group.state ? group.state.pillWindow : "weekly")
        // var, not real: a real-typed property turns null into 0 (fabricated %).
        property var weekly: group.state && group.state.providerPillEnabled(providerId)
            ? Quota.windowPercent(providerData, group.state.nowMs, windowId) : null
        property bool stale: providerData !== null && providerData.status === "stale"
        visible: text.length > 0
        Layout.alignment: Qt.AlignVCenter
        textFormat: Text.PlainText
        text: weekly === null ? "" : label + " " + Quota.availableText(weekly) + (stale ? "?" : "")
        color: group.active ? Theme.background : Theme.primary
        font.family: Theme.fontFamily
        font.pixelSize: 13
        font.bold: true
        Behavior on color {
            ColorAnimation { duration: 500; easing.type: Easing.OutQuint }
        }
    }

    visible: !collapsed
    implicitWidth: collapsed ? 0 : row.implicitWidth + 12
    implicitHeight: 30
    radius: 15
    color: active ? Theme.primary : "transparent"
    Behavior on color { ColorAnimation { duration: 500; easing.type: Easing.OutQuint } }

    RowLayout {
        id: row
        anchors.centerIn: parent
        spacing: 8

        Segment {
            id: segGo
            providerId: "go"
            label: "Go"
        }
        Segment {
            id: segGpt
            text: Quota.gptGroupText(group.gptSegments)
        }
        Segment {
            id: segMuse
            providerId: "muse"
            label: "Muse"
        }
        Segment {
            text: segGo.text || segGpt.text || segMuse.text ? "" : "AI"
        }

        Text {
            id: windowBadge
            Layout.alignment: Qt.AlignVCenter
            visible: !group.collapsed
            text: group.windowBadgeText
            color: group.active ? Theme.background : Theme.primary
            font.family: Theme.fontFamily
            font.pixelSize: 9
            font.bold: true
            Behavior on color {
                ColorAnimation { duration: 500; easing.type: Easing.OutQuint }
            }
        }

        QuotaRefreshMark {
            id: refreshSpinner
            visible: group.refreshing && !group.collapsed
            spinning: refreshSpinner.visible
            color: group.active ? Theme.background : Theme.primary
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
                if (group.state)
                    group.state.togglePillWindow()
                return
            }
            if (mouse.button === Qt.RightButton) {
                dwellTimer.stop()
                if (group.state)
                    group.state.refresh(true)
                return
            }
            group.activate()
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
        onTriggered: group.openRequested()
    }
    Timer {
        id: closeTimer
        interval: 1000
        onTriggered: group.closeRequested()
    }
}
