import Quickshell
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import qs.CustomTheme
import "QuotaFormat.js" as Quota

// Shared AI-quota dropdown for the quota pills. Appears in place with a short
// fade (never slides: transit steals hover, cf. MediaPanel). Data comes from
// QuotaState's watched cache; expired windows are omitted, never projected.
Item {
    id: panel

    property bool isOpen: false
    property real openY: 0
    property var quotaState: null
    property var modA: null
    property var modB: null
    property var modC: null
    property bool pickerOpen: false
    property string editingKey: ""
    property string editText: ""
    property string confirmingKey: ""
    property bool editSelectPending: false
    property int editCursorPos: -1
    property int editSelStart: -1
    property int editSelEnd: -1
    property int editSession: 0

    readonly property double nowMs: panel.quotaState ? panel.quotaState.nowMs : 0
    readonly property var sections: panel.buildSections()
    readonly property double fetchedAt: panel.quotaState && panel.quotaState.data
        ? (panel.quotaState.data.fetched_at || 0) : 0

    function cancelHides(): void {
        if (modA && modA.cancelClose)
            modA.cancelClose()
        if (modB && modB.cancelClose)
            modB.cancelClose()
        if (modC && modC.cancelClose)
            modC.cancelClose()
    }
    function scheduleHides(): void {
        if (modA && modA.scheduleClose)
            modA.scheduleClose()
        if (modB && modB.scheduleClose)
            modB.scheduleClose()
        if (modC && modC.scheduleClose)
            modC.scheduleClose()
    }

    function accountName(key, label) {
        const aliases = panel.quotaState ? panel.quotaState.accountAliases : null
        const alias = aliases && key && typeof aliases[key] === "string"
            ? aliases[key].trim() : ""
        if (alias)
            return alias
        return Quota.gptShortLabel(label || "") || label || key || "account"
    }

    function candidateName(entry) {
        if (!entry)
            return ""
        return panel.accountName(entry.key, entry.label)
    }

    function beginRename(key, name): void {
        panel.confirmingKey = ""
        panel.editText = name
        panel.editSelectPending = true
        panel.editCursorPos = -1
        panel.editSelStart = -1
        panel.editSelEnd = -1
        panel.editSession += 1
        panel.editingKey = key
    }

    function commitRename(key): void {
        const nextName = panel.editText
        panel.editingKey = ""
        panel.editText = ""
        panel.editSelectPending = false
        if (panel.quotaState && key)
            panel.quotaState.setGptAlias(key, nextName)
    }

    function cancelRename(): void {
        panel.editingKey = ""
        panel.editText = ""
        panel.editSelectPending = false
    }

    function dismissInline(): bool {
        let dismissed = false
        if (panel.editingKey !== "") {
            panel.cancelRename()
            dismissed = true
        }
        if (panel.confirmingKey !== "") {
            panel.confirmingKey = ""
            dismissed = true
        }
        if (panel.pickerOpen) {
            panel.pickerOpen = false
            dismissed = true
        }
        return dismissed
    }

    function focusEdit(input): void {
        if (!input || input.editSessionSeen === panel.editSession)
            return
        input.editSessionSeen = panel.editSession
        input.forceActiveFocus()
        if (panel.editSelectPending) {
            panel.editSelectPending = false
            input.selectAll()
            return
        }
        const len = input.length
        const start = Math.max(0, Math.min(len, panel.editSelStart))
        const end = Math.max(0, Math.min(len, panel.editSelEnd))
        const cursor = Math.max(0, Math.min(len, panel.editCursorPos))
        if (panel.editSelStart >= 0 && panel.editSelEnd >= 0 && start !== end) {
            if (panel.editCursorPos >= 0 && cursor === start)
                input.select(end, start)
            else
                input.select(start, end)
        } else if (panel.editCursorPos >= 0) {
            input.cursorPosition = cursor
        }
    }

    function windowLabel(id) {
        if (id === "5h")
            return "5-hour"
        if (id === "weekly")
            return "Weekly"
        if (id === "monthly")
            return "Monthly"
        return id || "window"
    }

    function windowOrder(id) {
        if (id === "5h")
            return 0
        if (id === "weekly")
            return 1
        if (id === "monthly")
            return 2
        return 3
    }

    function liveWindows(p) {
        const rawWindows = (p && Array.isArray(p.windows)) ? p.windows.slice() : []
        const live = rawWindows.filter(function(w) {
            return w && !Quota.windowExpired(w, panel.nowMs)
        })
        live.sort(function(a, b) {
            return panel.windowOrder(a.id) - panel.windowOrder(b.id)
        })
        return live
    }

    function buildSections() {
        const defs = [
            { key: "gpt", name: "ChatGPT" },
            { key: "go", name: "OpenCode Go" },
            { key: "muse", name: "Muse" }
        ]
        const out = []
        for (const def of defs) {
            const p = panel.quotaState ? panel.quotaState.provider(def.key) : null
            if (def.key === "gpt" && p && Array.isArray(p.accounts) && p.accounts.length > 0) {
                let first = true
                for (const acc of p.accounts) {
                    out.push({
                        key: def.key,
                        name: panel.accountName(acc.key || "", acc.label || ""),
                        heading: first ? "ChatGPT · via OpenCode" : "",
                        separatorBefore: false,
                        plan: acc.plan || "",
                        status: acc.status || "unavailable",
                        error: acc.error || "",
                        windows: panel.liveWindows(acc),
                        accountKey: acc.key || "",
                        pill: acc.pill !== false,
                        active: acc.active === true
                    })
                    first = false
                }
                continue
            }
            out.push({
                key: def.key,
                name: def.name,
                heading: "",
                separatorBefore: def.key !== "gpt" && out.length > 0,
                plan: p ? (p.plan || "") : "",
                status: p ? (p.status || "unavailable") : "unavailable",
                error: p ? (p.error || "") : "",
                windows: panel.liveWindows(p),
                active: false
            })
        }
        return out
    }

    function statusLine(section) {
        if (section.key === "muse" && section.error === "web-only-no-cli")
            return "muse.ai web only — no local CLI login"
        if (section.status === "stale")
            return "no live windows (stale reading expired)"
        return "quota unavailable" + (section.error ? " (" + section.error + ")" : "")
    }

    function clockText(sec) {
        if (typeof sec !== "number" || !Number.isFinite(sec) || sec <= 0)
            return "—"
        return Qt.formatTime(new Date(sec * 1000), "h:mm AP")
    }

    readonly property int cardInset: 22
    // Cap the scrolling area (provider list or picker) so the whole panel
    // stays on screen, leaving room for its card insets/padding and the fixed
    // header/footer.
    readonly property real listMaxHeight: Math.max(200,
        Screen.height - panel.y - 2 * panel.cardInset - 32
        - titleRow.implicitHeight - footerRow.implicitHeight
        - 2 * list.spacing)
    y: openY
    visible: isOpen
    opacity: isOpen ? 1 : 0
    Behavior on opacity {
        NumberAnimation { duration: 150; easing.type: Easing.OutQuint }
    }
    width: card.implicitWidth + 2 * cardInset
    implicitHeight: card.implicitHeight + 2 * cardInset
    readonly property bool showPanel: isOpen

    component Bar: Rectangle {
        property real frac: 0
        Layout.fillWidth: true
        implicitHeight: 9
        radius: 4
        color: Theme.background
        border.color: Theme.primary
        border.width: 1
        Rectangle {
            width: parent.width * Math.max(0, Math.min(1, parent.frac))
            height: parent.height
            radius: 4
            color: Theme.primary
        }
    }

    component Head: Text {
        Layout.fillWidth: true
        color: Theme.primary
        font.family: Theme.fontFamily
        font.pixelSize: 16
        font.bold: true
    }

    component ActionIcon: Item {
        id: action
        property string glyph: ""
        property string accessibleName: ""
        property bool spinning: false
        property bool refreshMark: false
        signal clicked
        implicitWidth: 18
        implicitHeight: 18
        activeFocusOnTab: true
        Accessible.name: action.accessibleName
        Behavior on opacity {
            NumberAnimation { duration: 120 }
        }
        Keys.onSpacePressed: function(event) {
            event.accepted = true
            action.clicked()
        }
        Keys.onReturnPressed: function(event) {
            event.accepted = true
            action.clicked()
        }
        Item {
            anchors.fill: parent
            Text {
                anchors.centerIn: parent
                visible: !action.refreshMark
                text: action.glyph
                color: Theme.primary
                font.family: Theme.fontFamily
                font.pixelSize: 14
            }
            QuotaRefreshMark {
                anchors.fill: parent
                visible: action.refreshMark
                spinning: action.spinning
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: action.clicked()
        }
    }

    component TextButton: Item {
        id: button
        property string label: ""
        property string accessibleName: ""
        signal clicked
        implicitWidth: Math.max(48, buttonText.implicitWidth + 16)
        implicitHeight: 22
        activeFocusOnTab: true
        Accessible.name: button.accessibleName
        Keys.onSpacePressed: function(event) {
            event.accepted = true
            button.clicked()
        }
        Keys.onReturnPressed: function(event) {
            event.accepted = true
            button.clicked()
        }
        Text {
            id: buttonText
            anchors.centerIn: parent
            text: button.label
            color: Theme.primary
            font.family: Theme.fontFamily
            font.pixelSize: 12
            font.bold: true
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: button.clicked()
        }
    }

    // Pin/unpin control for bar-pill visibility: filled thumbtack when the
    // row is pinned (shown on the bar), outline when unpinned. Canvas-drawn
    // like the refresh mark so no emoji/icon font is involved.
    component QuotaPinButton: Item {
        id: pinBtn
        property bool pinned: false
        property string accessibleName: ""
        signal clicked
        implicitWidth: 22
        implicitHeight: 22
        width: implicitWidth
        height: implicitHeight
        activeFocusOnTab: true
        Accessible.name: pinBtn.accessibleName
        Keys.onSpacePressed: function(event) {
            event.accepted = true
            pinBtn.clicked()
        }
        Keys.onReturnPressed: function(event) {
            event.accepted = true
            pinBtn.clicked()
        }
        Canvas {
            id: pinCanvas
            anchors.fill: parent
            readonly property color ink: pinBtn.pinned ? Theme.primary : Theme.on_background
            onInkChanged: requestPaint()
            onVisibleChanged: if (visible) requestPaint()
            Component.onCompleted: requestPaint()
            onPaint: {
                const ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                ctx.save()
                ctx.translate(width / 2, height / 2)
                ctx.strokeStyle = ink
                ctx.lineCap = "round"
                ctx.lineJoin = "round"
                ctx.lineWidth = 2
                ctx.beginPath()
                ctx.moveTo(-4, -7)
                ctx.lineTo(4, -7)
                ctx.moveTo(0, 5)
                ctx.lineTo(0, 7.5)
                ctx.stroke()

                ctx.beginPath()
                ctx.moveTo(-3, -7)
                ctx.lineTo(-3, -2)
                ctx.quadraticCurveTo(-5.6, -0.6, -6, 1.8)
                ctx.quadraticCurveTo(-6.2, 3, -5, 3)
                ctx.lineTo(5, 3)
                ctx.quadraticCurveTo(6.2, 3, 6, 1.8)
                ctx.quadraticCurveTo(5.6, -0.6, 3, -2)
                ctx.lineTo(3, -7)
                ctx.closePath()
                if (pinBtn.pinned) {
                    ctx.fillStyle = ink
                    ctx.fill()
                } else {
                    ctx.lineWidth = 1.4
                    ctx.stroke()
                }
                ctx.restore()
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: pinBtn.clicked()
        }
    }

    RectangularShadow {
        anchors.fill: card
        radius: card.radius
        blur: 15
        color: Qt.rgba(Theme.shadow.r, Theme.shadow.g, Theme.shadow.b, 0.4)
    }

    Rectangle {
        id: card
        x: panel.cardInset
        y: panel.cardInset
        implicitWidth: 460
        implicitHeight: list.implicitHeight + 32
        radius: 10
        color: Theme.background
        border.color: Theme.primary
        border.width: 2

        HoverHandler {
            id: cardHover
            onHoveredChanged: {
                if (cardHover.hovered)
                    panel.cancelHides()
                else
                    panel.scheduleHides()
            }
        }

        ColumnLayout {
            id: list
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10

            RowLayout {
                id: titleRow
                Layout.fillWidth: true
                spacing: 8
                Head { text: "AI quota" }
                ActionIcon {
                    glyph: "＋"
                    accessibleName: "Add account"
                    onClicked: panel.pickerOpen = !panel.pickerOpen
                }
                TextButton {
                    visible: !!panel.quotaState
                    label: panel.quotaState && panel.quotaState.pillWindow === "weekly"
                        ? "Pill: Weekly" : "Pill: 5h"
                    accessibleName: panel.quotaState && panel.quotaState.pillWindow === "weekly"
                        ? "Bar pills show weekly; switch to 5-hour"
                        : "Bar pills show 5-hour; switch to weekly"
                    onClicked: if (panel.quotaState) panel.quotaState.togglePillWindow()
                }
            }

            Flickable {
                id: pickerScroll
                visible: panel.pickerOpen
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(pickerColumn.implicitHeight,
                    panel.listMaxHeight)
                contentWidth: width
                contentHeight: pickerColumn.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                ColumnLayout {
                    id: pickerColumn
                    width: pickerScroll.width
                    spacing: 4

                    Repeater {
                        model: panel.quotaState ? panel.quotaState.gptCandidates : []
                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            spacing: 8
                            Text {
                                Layout.fillWidth: true
                                elide: Text.ElideRight
                                text: panel.candidateName(modelData)
                                textFormat: Text.PlainText
                                color: Theme.primary
                                font.family: Theme.fontFamily
                                font.pixelSize: 14
                                font.bold: true
                            }
                            TextButton {
                                label: "Track"
                                accessibleName: panel.pickerOpen
                                    ? "Track " + panel.candidateName(modelData) : ""
                                onClicked: {
                                    panel.pickerOpen = false
                                    if (panel.quotaState && modelData.key)
                                        panel.quotaState.setGptTracked(modelData.key, true)
                                }
                            }
                        }
                    }
                }
            }

            Flickable {
                id: sectionScroll
                visible: !panel.pickerOpen
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(sectionColumn.implicitHeight,
                    panel.listMaxHeight)
                contentWidth: width
                contentHeight: sectionColumn.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                ColumnLayout {
                    id: sectionColumn
                    width: sectionScroll.width
                    spacing: list.spacing

                    Repeater {
                        model: panel.sections
                        delegate: ColumnLayout {
                            id: section
                            required property var modelData
                            readonly property bool pillOn: modelData.key === "gpt"
                                ? Quota.gptPillEnabled({ key: modelData.accountKey, pill: modelData.pill },
                                    panel.quotaState ? panel.quotaState.gptPrefs : null)
                                : !panel.quotaState || panel.quotaState.providerPillEnabled(modelData.key)
                            readonly property bool editing: modelData.key === "gpt"
                                && !!modelData.accountKey && panel.editingKey === modelData.accountKey
                            readonly property bool confirming: modelData.key === "gpt"
                                && !!modelData.accountKey && panel.confirmingKey === modelData.accountKey
                            Layout.fillWidth: true
                            spacing: 4

                            Text {
                                visible: !!modelData.heading
                                Layout.fillWidth: true
                                text: modelData.heading || ""
                                color: Theme.primary
                                font.family: Theme.fontFamily
                                font.pixelSize: 14
                                font.bold: true
                            }

                            Rectangle {
                                visible: !!modelData.separatorBefore
                                Layout.fillWidth: true
                                Layout.preferredHeight: 1
                                height: 1
                                color: Theme.outline_variant
                            }

                            RowLayout {
                                id: headerRow
                                readonly property bool actionsShown: rowHover.hovered
                                    || renameIcon.activeFocus || removeIcon.activeFocus
                                    || nameInput.activeFocus || pinButton.activeFocus
                                Layout.fillWidth: true
                                spacing: 8

                                HoverHandler {
                                    id: rowHover
                                }

                                ActionIcon {
                                    id: renameIcon
                                    visible: modelData.key === "gpt" && !!modelData.accountKey
                                    glyph: "✎"
                                    accessibleName: "Rename " + modelData.name
                                    opacity: headerRow.actionsShown ? 1 : 0
                                    onClicked: panel.beginRename(modelData.accountKey, modelData.name)
                                }

                                Text {
                                    visible: !section.editing
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: modelData.name + (modelData.plan ? " · " + modelData.plan : "")
                                    textFormat: Text.PlainText
                                    color: Theme.primary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 15
                                    font.bold: true
                                }

                                Text {
                                    visible: !section.editing && modelData.active === true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: "● in use"
                                    textFormat: Text.PlainText
                                    color: Theme.primary
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 11
                                    font.bold: true
                                }

                                Rectangle {
                                    visible: section.editing
                                    Layout.preferredWidth: 180
                                    Layout.preferredHeight: 22
                                    radius: 4
                                    color: Theme.surface_container
                                    border.color: Theme.primary
                                    border.width: 1
                                    onVisibleChanged: {
                                        if (visible && section.editing)
                                            panel.focusEdit(nameInput)
                                    }
                                    TextInput {
                                        id: nameInput
                                        property int editSessionSeen: -1
                                        anchors.fill: parent
                                        anchors.leftMargin: 6
                                        anchors.rightMargin: 6
                                        verticalAlignment: TextInput.AlignVCenter
                                        text: section.editing ? panel.editText : ""
                                        color: Theme.primary
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 15
                                        clip: true
                                        selectByMouse: true
                                        onTextChanged: {
                                            if (section.editing && text !== panel.editText)
                                                panel.editText = text
                                        }
                                        onCursorPositionChanged: {
                                            if (editSessionSeen === panel.editSession && section.editing)
                                                panel.editCursorPos = cursorPosition
                                        }
                                        onSelectionStartChanged: {
                                            if (editSessionSeen === panel.editSession && section.editing)
                                                panel.editSelStart = selectionStart
                                        }
                                        onSelectionEndChanged: {
                                            if (editSessionSeen === panel.editSession && section.editing)
                                                panel.editSelEnd = selectionEnd
                                        }
                                        Keys.onReturnPressed: function(event) {
                                            event.accepted = true
                                            panel.commitRename(modelData.accountKey)
                                        }
                                        Keys.onEnterPressed: function(event) {
                                            event.accepted = true
                                            panel.commitRename(modelData.accountKey)
                                        }
                                        Keys.onEscapePressed: function(event) {
                                            event.accepted = true
                                            panel.cancelRename()
                                        }
                                        Component.onCompleted: {
                                            if (section.editing)
                                                panel.focusEdit(nameInput)
                                        }
                                    }
                                }

                                ActionIcon {
                                    id: removeIcon
                                    visible: modelData.key === "gpt" && !!modelData.accountKey
                                    glyph: "🗑"
                                    accessibleName: "Stop tracking " + modelData.name
                                    opacity: headerRow.actionsShown ? 1 : 0
                                    onClicked: {
                                        panel.editingKey = ""
                                        panel.editText = ""
                                        panel.confirmingKey = modelData.accountKey
                                    }
                                }

                                Item {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    implicitHeight: 1
                                }

                                Text {
                                    visible: modelData.status !== "ok"
                                    text: modelData.status
                                    color: Theme.on_background
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 11
                                }

                                QuotaPinButton {
                                    id: pinButton
                                    pinned: section.pillOn
                                    visible: !!panel.quotaState
                                        && (modelData.key !== "gpt" || !!modelData.accountKey)
                                    accessibleName: (section.pillOn ? "Unpin " : "Pin ")
                                        + modelData.name
                                        + (section.pillOn ? " from bar" : " to bar")
                                    onClicked: {
                                        if (modelData.key === "gpt")
                                            panel.quotaState.setGptPill(modelData.accountKey, !pillOn)
                                        else
                                            panel.quotaState.setProviderPill(modelData.key, !pillOn)
                                    }
                                }
                            }

                            RowLayout {
                                visible: section.confirming
                                Layout.fillWidth: true
                                spacing: 8
                                Text {
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: "Stop tracking " + modelData.name + "?"
                                    textFormat: Text.PlainText
                                    color: Theme.on_background
                                    font.family: Theme.fontFamily
                                    font.pixelSize: 13
                                }
                                TextButton {
                                    label: "Cancel"
                                    accessibleName: section.confirming ? "Cancel" : ""
                                    onClicked: panel.confirmingKey = ""
                                }
                                TextButton {
                                    label: "Remove"
                                    accessibleName: section.confirming ? "Remove" : ""
                                    onClicked: {
                                        panel.confirmingKey = ""
                                        if (panel.quotaState)
                                            panel.quotaState.setGptTracked(modelData.accountKey, false)
                                    }
                                }
                            }

                            Repeater {
                                model: modelData.windows
                                delegate: RowLayout {
                                    required property var modelData
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Text {
                                        Layout.preferredWidth: 64
                                        text: panel.windowLabel(modelData.id)
                                        color: Theme.on_background
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 13
                                    }
                                    Bar { frac: Math.max(0, Math.min(1, (100 - (modelData.used_percent || 0)) / 100)) }
                                    Text {
                                        Layout.preferredWidth: 44
                                        horizontalAlignment: Text.AlignRight
                                        text: Quota.availableText(modelData.used_percent)
                                        color: Theme.on_background
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 13
                                        font.bold: true
                                    }
                                    Text {
                                        Layout.preferredWidth: 96
                                        text: typeof modelData.reset_at === "number"
                                            ? "in " + Quota.resetIn(modelData.reset_at, panel.nowMs) : ""
                                        color: Theme.on_background
                                        font.family: Theme.fontFamily
                                        font.pixelSize: 11
                                    }
                                }
                            }

                            Text {
                                visible: modelData.windows.length === 0
                                Layout.fillWidth: true
                                text: panel.statusLine(modelData)
                                color: Theme.on_background
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                            }

                            Text {
                                visible: modelData.key === "muse" && modelData.error === "web-only-no-cli"
                                text: "Open muse.ai"
                                color: Theme.primary
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                                font.bold: true
                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: Quickshell.execDetached(["xdg-open", "https://muse.ai"])
                                }
                            }
                        }
                    }
                }
            }

            RowLayout {
                id: footerRow
                Layout.fillWidth: true
                spacing: 8
                Text {
                    Layout.fillWidth: true
                    text: "Updated " + panel.clockText(panel.fetchedAt)
                        + (panel.quotaState && panel.quotaState.refreshing ? " · refreshing…" : "")
                    color: Theme.on_background
                    font.family: Theme.fontFamily
                    font.pixelSize: 12
                }
                ActionIcon {
                    refreshMark: true
                    accessibleName: "Refresh quotas"
                    spinning: panel.isOpen && !!panel.quotaState && panel.quotaState.refreshing
                    onClicked: if (panel.quotaState) panel.quotaState.refresh(true)
                }
            }
        }
    }
}
