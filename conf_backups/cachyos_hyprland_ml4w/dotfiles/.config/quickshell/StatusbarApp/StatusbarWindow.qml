import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Io
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import qs.CustomTheme

PanelWindow {
    id: root

    // --- SCREEN SELECTION ---
    // Shown on a single screen: the Hyprland monitor with id 0 (primary),
    // matched to a Quickshell screen by name. Override with
    // ~/.config/ml4w-statusbar/config.json -> {"screen": {"name": "DP-2"}}.
    // Empty name = auto (primary). Same pattern as DockWindow.qml.
    screen: {
        const wanted = (root.settings && root.settings.screen && root.settings.screen.name) || ""
        const screens = Quickshell.screens
        if (!screens || screens.length === 0)
            return null
        if (wanted !== "") {
            for (let s = 0; s < screens.length; s++)
                if (screens[s].name === wanted)
                    return screens[s]
        }
        const monitors = Hyprland.monitors.values
        for (let i = 0; i < monitors.length; i++) {
            if (monitors[i].id !== 0)
                continue
            for (let s = 0; s < screens.length; s++)
                if (screens[s].name === monitors[i].name)
                    return screens[s]
        }
        return screens[0]
    }

    // --- WAYLAND CONFIGURATION ---
    // Bottom layer: ordinary windows render above the bar, so floating/PiP
    // windows and fullscreen apps are never covered by it. Tiled and maximized
    // windows still stay below the reserved band (Hyprland honors the
    // exclusive zone on every layer), so the bar stays visible. The dropdown
    // panels extend below the band, where tiled windows would cover them, so
    // raise the bar to the top layer only while a panel is open.
    WlrLayershell.layer: (root.calendarOpen || root.mediaOpen || root.sysOpen
        || root.volumeOpen || root.quotaOpen) ? WlrLayer.Top : WlrLayer.Bottom
    // Keyboard focus is owned by the HyprlandFocusGrab below (the same primitive
    // the Calendar/Power popups use), not by the layer-shell focus mode. A
    // WlrKeyboardFocus.Exclusive grab held the keyboard until Escape and left
    // running apps dead; OnDemand never grabbed from the keybinding at all. The
    // focus grab gives the bar the keyboard while expanded *and* fires onCleared
    // when the pointer/keyboard goes to another window, which is what hands focus
    // back to the app (and collapses the bar). Leave the layer-shell mode at its
    // default (None) so the two mechanisms don't fight.

    // Grabs the keyboard for the bar while it is expanded so SUPER + SPACE can
    // drive Left/Right/Return navigation, and releases it the moment the user
    // interacts with another window (clicking/entering an app) — which returns
    // the keyboard to that app and collapses the bar.
    //
    // The same grab also backs the calendar panel: it is held on this window (a
    // layer surface), so clicks on the bar and on the panel itself still arrive
    // normally, while a click in another window clears it and closes both.
    HyprlandFocusGrab {
        windows: [root]
        active: root.barExpanded || root.calendarOpen || root.mediaOpen || root.sysOpen || root.volumeOpen || root.quotaOpen
        onCleared: {
            root.calendarOpen = false
            root.mediaOpen = false
            root.volumeOpen = false
            quotaPanelState.close()
            sysState.close()
            root.barExpanded = false
        }
    }

    // Escape closes the calendar, then the media dropdown. The pill's own
    // Escape handler only runs while the bar holds keyboard focus for
    // navigation, and the panels can be open without that, so it is handled
    // at window scope as well. Closing the panels takes precedence over
    // collapsing the bar (see keyHandler below).
    Shortcut {
        sequence: "Escape"
        enabled: root.calendarOpen || root.mediaOpen || root.volumeOpen || root.sysOpen || root.quotaOpen
        onActivated: {
            if (root.calendarOpen)
                root.calendarOpen = false
            else if (root.mediaOpen)
                root.mediaOpen = false
            else if (root.volumeOpen)
                root.volumeOpen = false
            else if (root.quotaOpen) {
                if (quotaPanel.dismissInline())
                    return
                quotaPanelState.close()
            } else
                sysState.close()
        }
    }

    // --- USER SETTINGS ---
    // One settings file, the usual place for a Linux app's own config:
    //
    //   ~/.config/ml4w-statusbar/config.json
    //
    // It is created (empty) on first start if it does not exist yet, and is
    // seeded from one of its former locations —
    // ~/.config/ml4w-statusbar/statusbar.json, then
    // ~/.config/ml4w/settings/statusbar.json — when one is still around, so an
    // existing setup keeps its flags.
    //
    // The file is merged over the built-in defaults, so a partial or entirely
    // empty file still leaves every value defined — which is what lets the user
    // edit it by hand and only write down what they want to change. Everything
    // the bar writes itself (enabled, alwaysExpanded, autohide) goes into the
    // same file. StatusbarApp/config.json documents these defaults and must be
    // kept in sync with them.
    readonly property var defaultSettings: ({
        "bar":    { "height": 40, "reservedHeight": 72, "enabled": true,
                    "alwaysExpanded": true, "autohide": false, "hideDelay": 400,
                    "marginTop": 0 },
        "pill":   { "collapsedWidth": 0, "expandedWidth": 680, "radius": 12, "animationDuration": 350 },
        "modules":{ "left": ["launcher", "logo", "workspaces", "title", "media"],
                    "center": ["weather", "clock", "swaync"],
                    "right": ["quota", "cpu", "updates", "battery", "powerprofile", "systemtray", "mic", "volume", "keyboard", "power"] },
        "border": { "width": 2, "colorTop": "", "colorBottom": "" },
        "opacity":{ "collapsed": 0.6, "expanded": 0.8 },
        "clock":  { "format": "h:mm AP", "dateFormat": "ddd, dd MMM", "calendarCommand": "" },
        "workspaces": { "count": 5 },
        "systemtray": { "chip": true },
        "screen": { "name": "" }
    })

    property var settings: defaultSettings

    // The settings file has reported back (loaded, or missing and created), so
    // `settings` holds the values from disk rather than the built-in defaults.
    //
    // The window stays invisible until then, so the layer surface is created
    // once with the values from disk. The file reports asynchronously, so
    // without the gate the bar is mapped from the defaults — autohide off, space
    // reserved — and only corrects itself a moment later. Hyprland does not
    // reliably pick up the exclusive zone dropping back to 0 that soon after the
    // layer surface is created, which would leave an autohiding bar holding a
    // 52px gap open at the top of the screen for the session.
    property bool ready: false

    // Guards the create/migrate pass below so a file that cannot be written
    // (read-only home, no permissions) does not retry on every reload.
    property bool seeded: false

    // The settings file. Changes made by hand are not picked up automatically;
    // trigger a re-read explicitly with
    //   qs ipc call statusbar reload
    // printErrors is off so a missing file does not log an error before it has
    // been created.
    FileView {
        id: settingsFile
        path: Quickshell.env("HOME") + "/.config/ml4w-statusbar/config.json"
        blockLoading: true
        printErrors: false
        // `ready` is set last, after the values are in place: it releases the
        // gate below, and a binding fires the moment it is assigned.
        onLoaded: { root.applySettings(); root.ready = true }
        onLoadFailed: {
            // First miss: create the file, then come back through reload().
            // Qt.callLater because this can fire while the component is still
            // being built, before seedProc exists.
            if (!root.seeded) {
                root.seeded = true
                Qt.callLater(function() { seedProc.running = true })
                return
            }
            root.applySettings()
            root.ready = true
        }
    }

    // Creates ~/.config/ml4w-statusbar/config.json when it is missing — FileView
    // only writes files, it does not create the directory holding them. The
    // file's former locations are migrated when present, so an existing
    // installation keeps its settings: the old name in the same directory is
    // renamed, the shipped ml4w/settings file is copied (that directory is not
    // ours to change). Failing both, an empty document is written for the user
    // to fill in.
    Process {
        id: seedProc
        command: ["bash", "-c",
            'd="$HOME/.config/ml4w-statusbar"; f="$d/config.json";'
            + ' mkdir -p "$d" || exit 1;'
            + ' [ -f "$f" ] && exit 0;'
            + ' [ -f "$d/statusbar.json" ] && exec mv "$d/statusbar.json" "$f";'
            + ' o="$HOME/.config/ml4w/settings/statusbar.json";'
            + ' if [ -f "$o" ]; then cp "$o" "$f";'
            + ' else printf "{\\n}\\n" > "$f"; fi']
        onExited: settingsFile.reload()
    }

    // Force a re-read of the settings file and re-apply it. reload() refreshes
    // the FileView from disk (re-firing onLoaded/onLoadFailed, which re-runs
    // applySettings).
    function reloadSettings(): void {
        settingsFile.reload()
        applySettings()
    }

    // Parse a settings JSON document that may contain a /* ... */ comment block
    // and — being hand-edited — trailing commas before a closing } or ], which
    // strict JSON.parse rejects. Returns the parsed object, or undefined when the
    // text is empty or cannot be parsed even after that cleanup. Never throws.
    function parseSettings(src) {
        if (!src)
            return undefined
        let raw = src.replace(/\/\*[\s\S]*?\*\//g, "")
        if (raw.trim() === "")
            return undefined
        try {
            return JSON.parse(raw)
        } catch (e) {
            try {
                // Tolerate trailing commas: ",}" / ",]" (optional whitespace).
                return JSON.parse(raw.replace(/,(\s*[}\]])/g, "$1"))
            } catch (e2) {
                console.warn("statusbar settings: could not parse the settings"
                    + " file,"
                    + " ignoring it:", e2)
                return undefined
            }
        }
    }

    // Merge one JSON document (given as text) over an already-built settings
    // object, key by key. Empty or unparseable text is ignored so a
    // missing/partial file never clears previously merged values.
    function mergeSettings(merged, src): void {
        let parsed = parseSettings(src)
        if (parsed === undefined)
            return
        for (let group in parsed)
            for (let key in parsed[group])
                if (merged[group] !== undefined)
                    merged[group][key] = parsed[group][key]
    }

    // Rebuild the settings object: the built-in defaults with the settings file
    // merged on top. An explicit text can be passed (e.g. right after a switch
    // writes the file) so the merge does not depend on the FileView buffer having
    // refreshed yet.
    function applySettings(text): void {
        let merged = JSON.parse(JSON.stringify(root.defaultSettings))
        mergeSettings(merged, (text !== undefined) ? text : settingsFile.text())
        root.settings = merged
    }

    // Persist a bar.<key> boolean into the settings file and return the updated
    // text. A regex replace is used when the key is already present (so the
    // file's formatting/comments are kept); when the key is missing (e.g. a file
    // that did not list it) it falls back to a JSON rewrite of the parsed
    // document. If the file cannot be parsed at all the write is skipped rather
    // than replaced with an empty object, so a malformed hand-edited file is
    // never wiped — its current text is returned unchanged.
    function persistBarFlag(key, on): string {
        let src = settingsFile.text()
        let re = new RegExp('("' + key + '"\\s*:\\s*)(true|false)')
        let updated
        if (re.test(src)) {
            updated = src.replace(re, "$1" + (on ? "true" : "false"))
        } else {
            let obj = root.parseSettings(src)
            if (obj === undefined && src && src.trim() !== "") {
                // Unparseable and non-empty: don't destroy the user's file.
                console.warn("statusbar settings: the settings file is not"
                    + " valid"
                    + " JSON; leaving it untouched instead of overwriting.")
                return src
            }
            if (typeof obj !== "object" || obj === null)
                obj = {}
            if (obj.bar === undefined)
                obj.bar = {}
            obj.bar[key] = on
            updated = JSON.stringify(obj, null, 4) + "\n"
        }
        settingsFile.setText(updated)
        return updated
    }

    property int barHeight: settings.bar.height
    // Constant vertical space reserved for the bar (windows tile below this).
    property int reservedHeight: settings.bar.reservedHeight

    // Whether the bar is shown. The "enabled" flag in config.json is the
    // single source of truth; it is toggled from the SidebarApp switch and via
    // "qs ipc call statusbar toggle", persisted back to the file, and survives
    // restarts. Kept as a binding so a settings reload updates it for free.
    property bool barEnabled: settings.bar.enabled

    // Hide completely and reserve no space when disabled. `ready` holds the
    // window back until the settings files have been read (see above).
    //
    // The window also stays mapped while the calendar is open, so the panel
    // remains reachable with the bar switched off — "qs ipc call calendar
    // toggle" is bound to a key and used by the waybar clock, neither of which
    // knows or cares whether this bar is the one on screen. The pill itself is
    // hidden in that case (see below).
    visible: (barEnabled || calendarPanel.showPanel || mediaPanel.showPanel || sysPanel.showPanel || volumePanel.showPanel || quotaPanel.showPanel) && ready
    // The pill is centred in the reserved band (see pill.revealedOffset), so
    // its lower edge sits at half the band plus half the pill. Reserve down to
    // that edge plus 20px of clear padding, matching DP-2's 21px bottom gap
    // (20px + 1px window border). The panel's top margin cancels out because
    // Hyprland applies it to both the surface and the reserved zone.
    // Hyprland's top gaps are zeroed in bar_padding.lua, so this is the only
    // space between the bar and tiled windows in every mode. An autohiding
    // bar reserves nothing: it floats over the windows and slides in on demand.
    readonly property int pillFootprint: reservedHeight / 2 + (barHeight + 10) / 2
    exclusiveZone: (barEnabled && !autohide) ? pillFootprint + 20 : 0

    // Persist the enabled state into the settings file and apply it.
    // applySettings re-parses the
    // updated text, which updates settings.bar.enabled and therefore the
    // barEnabled binding above.
    function setEnabled(on: bool): void {
        applySettings(persistBarFlag("enabled", on))
    }

    // Keep the pill expanded regardless of hover. Set via IPC
    // ("qs ipc call statusbar focus") which is bound to SUPER + SPACE in
    // Hyprland, and cleared on Escape, after running a module, or when the
    // focus grab is released because the user interacted with another window.
    property bool barExpanded: false

    // When set in config.json the pill never collapses: it stays in its
    // expanded (full-width) state independent of hover or the IPC toggle. This
    // is purely visual — unlike barExpanded it does not grab the keyboard — so
    // the left/right module areas remain permanently visible.
    property bool alwaysExpanded: settings.bar.alwaysExpanded

    // Persist the alwaysExpanded state into the settings file and apply it.
    // Mirrors setEnabled.
    function setAlwaysExpanded(on: bool): void {
        applySettings(persistBarFlag("alwaysExpanded", on))
    }

    // --- AUTOHIDE ---
    // When "autohide" is set in config.json the bar slides up out of the
    // screen and comes back only while the pointer is on it (or in the hot zone
    // at the very top of the screen), while it holds the keyboard for navigation
    // (SUPER + SPACE), and while a tray menu is open. A hiding bar reserves no
    // space, so windows tile up to the screen edge. Toggled from the SidebarApp
    // switch and via "qs ipc call statusbar autohideToggle".
    property bool autohide: settings.bar.autohide

    // Persist the autohide state into the settings file and apply it. Mirrors
    // setEnabled.
    function setAutohide(on: bool): void {
        applySettings(persistBarFlag("autohide", on))
    }

    // Slid into view when autohide is off, while the pointer is held on the bar,
    // while the bar is expanded for keyboard navigation, and while a tray menu is
    // open (the tray lives in the right area, which the reveal keeps on screen).
    readonly property bool revealed: !autohide || root.pointerHeld
        || root.barExpanded || root.trayMenuOpen || root.calendarOpen || root.volumeOpen || root.quotaOpen

    // The pointer's hover, held for bar.hideDelay ms after it leaves. Without the
    // grace period the bar snaps shut on every momentary gap in the hover:
    // crossing from the hot zone down to the still-sliding pill, slipping between
    // the pill and the screen edge, or brushing past the edge of the pill.
    property bool pointerHeld: false

    Timer {
        id: hideDelay
        interval: root.settings.bar.hideDelay
        onTriggered: root.pointerHeld = false
    }

    HoverHandler {
        id: barHover
        onHoveredChanged: {
            if (barHover.hovered) {
                hideDelay.stop()
                root.pointerHeld = true
            } else {
                hideDelay.restart()
            }
        }
    }

    // --- MODULE PLACEMENT ---
    // Each module name in the settings file maps to the component placed into
    // the left/center/right groups. Unknown names load nothing.
    Component { id: cTerminal;   TerminalModule {} }
    Component {
        id: cWorkspaces
        WorkspacesModule {
            minWorkspaces: root.settings.workspaces.count
        }
    }
    Component { id: cLauncher;   LauncherModule {} }
    Component {
        id: cTitle
        FocusedTitleModule { availableWidth: root.titleAvailableWidth }
    }
    // Budget from configured/screen width, not contentWidth (which includes title).
    readonly property real titleAvailableWidth: {
        let used = 0
        let count = 0
        for (let i = 0; i < leftRepeater.count; i++) {
            const loader = leftRepeater.itemAt(i)
            if (root.settings.modules.left[i] !== "title" && loader && loader.item && loader.visible) {
                used += loader.width
                count++
            }
        }
        const barWidth = Math.min(root.width - 32, root.settings.pill.expandedWidth)
        return Math.max(0, (barWidth - centerArea.implicitWidth) / 2 - 36 - used - count * leftArea.spacing)
    }
    // Whether the calendar panel is showing. The panel is an information layer
    // of the clock module, drawn inside this window (see CalendarPanel.qml), so
    // the bar carries it rather than depending on a separate calendar window.
    property bool calendarOpen: false
    // Whether the media dropdown is showing. Same pattern as the calendar:
    // window-owned state toggled by the module's request signal, panel drawn
    // inside this window under the media pill.
    property bool mediaOpen: false
    // Volume dropdown: hover shows sinks + slider, click still opens pavucontrol.
    property bool volumeOpen: false
    // Shared system metrics dropdown for the CPU/RAM pills.
    SystemPanelState { id: sysState }
    readonly property bool sysOpen: sysState.isOpen
    // AI-quota dropdown: same hover/pin open-state semantics as the system
    // panel, plus the single cache/collector owner (QuotaState).
    SystemPanelState { id: quotaPanelState }
    readonly property bool quotaOpen: quotaPanelState.isOpen
    property var quotaRefGpt: null
    property var quotaRefGo: null
    property var quotaRefMuse: null
    property var quotaRefGroup: null
    // The standalone pill that keeps the popup reachable while no reading is
    // shown: the first placed one in Go/GPT/Muse order. Null once any reading
    // is back, or when a grouped module is placed, so exactly one pill renders
    // the fallback "AI". Reads `weekly` (not `collapsed`, which is derived from
    // this selection) to avoid a binding cycle.
    readonly property var quotaFallback: {
        if (root.quotaRefGroup)
            return null
        const refs = [root.quotaRefGo, root.quotaRefGpt, root.quotaRefMuse]
        for (let i = 0; i < refs.length; i++)
            if (refs[i] && refs[i].weekly !== null)
                return null
        for (let i = 0; i < refs.length; i++)
            if (refs[i])
                return refs[i]
        return null
    }
    // Mixed group + standalone Go layouts can put two openers on the bar, so
    // the popup must cancel both close timers on a pointer handoff and may only
    // arm a visible one: a hidden Go's delayed close would dismiss a popup the
    // visible opener is still holding.
    QtObject {
        id: quotaHoverPair
        function cancelClose(): void {
            if (root.quotaRefGroup)
                root.quotaRefGroup.cancelClose()
            if (root.quotaRefGo)
                root.quotaRefGo.cancelClose()
        }
        function scheduleClose(): void {
            if (root.quotaRefGroup)
                root.quotaRefGroup.scheduleClose()
            if (root.quotaRefGo && !root.quotaRefGo.collapsed)
                root.quotaRefGo.scheduleClose()
        }
    }
    // Pointer over a quota opener, ignoring keyboard focus: a focused sibling
    // must not keep the unpinned popup open once the pointer has left.
    function quotaPointerOver(ref): bool {
        if (!ref || ref.collapsed || !ref.visible || !hoverHandler.hovered)
            return false
        return ref.contains(ref.mapFromItem(pill, hoverHandler.point.position))
    }
    // Popup x captured when it opens: the open panel must not chase a pill that
    // collapses (or a bar that resizes) underneath the pointer.
    property real openedQuotaX: 0
    onQuotaOpenChanged: {
        if (!root.quotaOpen)
            return
        root.openedQuotaX = quotaPanel.anchorX()
    }
    QuotaState {
        id: quotaState
        onToggleRequested: quotaPanelState.toggle()
    }

    // The placed clock module, tracked so the panel can be centered under it.
    property var clockRef: null
    // The placed media module, tracked so the dropdown hangs under it.
    property var mediaRef: null
    // The placed volume module, tracked so the dropdown hangs under it.
    property var volumeRef: null
    // The placed CPU/RAM modules; the panel hangs under the CPU pill.
    property var sysRefCpu: null
    property var sysRefMem: null

    Component {
        id: cClock
        ClockModule {
            id: clockModule
            expanded: pill.expanded
            timeFormat: root.settings.clock.format
            dateFormat: root.settings.clock.dateFormat
            calendarCommand: root.settings.clock.calendarCommand
            onCalendarToggleRequested: root.calendarOpen = !root.calendarOpen
            Component.onCompleted: root.clockRef = clockModule
            Component.onDestruction: {
                if (root.clockRef === clockModule)
                    root.clockRef = null
            }
        }
    }
    Component { id: cSwaync;     SwayncModule {} }
    Component {
        id: cCpu
        CpuModule {
            id: cpuModule
            onSysToggleRequested: sysState.toggle()
            onSysOpenRequested: sysState.hoverOpen()
            onSysCloseRequested: sysState.hoverClose()
            Component.onCompleted: root.sysRefCpu = cpuModule
            Component.onDestruction: {
                if (root.sysRefCpu === cpuModule)
                    root.sysRefCpu = null
            }
        }
    }
    Component {
        id: cMem
        MemModule {
            id: memModule
            onSysToggleRequested: sysState.toggle()
            onSysOpenRequested: sysState.hoverOpen()
            onSysCloseRequested: sysState.hoverClose()
            Component.onCompleted: root.sysRefMem = memModule
            Component.onDestruction: {
                if (root.sysRefMem === memModule)
                    root.sysRefMem = null
            }
        }
    }
    Component { id: cWeather;    WeatherModule {} }
    Component {
        id: cMedia
        MediaModule {
            id: mediaModule
            onMediaToggleRequested: root.mediaOpen = !root.mediaOpen
            onMediaOpenRequested: root.mediaOpen = true
            onMediaCloseRequested: root.mediaOpen = false
            Component.onCompleted: root.mediaRef = mediaModule
            Component.onDestruction: {
                if (root.mediaRef === mediaModule)
                    root.mediaRef = null
            }
        }
    }
    // True while a system-tray context menu is open. Kept at window scope so
    // the pill can pin itself expanded while a menu is up (the tray lives in
    // the right area, which only exists while expanded).
    property bool trayMenuOpen: false
    Component {
        id: cSystemTray
        SystemTrayModule {
            chip: root.settings.systemtray.chip
            // Rebuild keyboard navigation when the tray empties or repopulates
            // (it collapses out of the layout when it has no items).
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
            // Surface the open-menu state up to the window so the pill stays
            // expanded for as long as a tray menu is showing.
            Binding {
                target: root
                property: "trayMenuOpen"
                value: menuOpen
            }
        }
    }
    Component { id: cLogo;       Ml4wLogoModule {} }
    Component { id: cPower;      PowerModule {} }
    Component {
        id: cVolume
        VolumeModule {
            id: volumeModule
            onVolumeOpenRequested: root.volumeOpen = true
            onVolumeCloseRequested: root.volumeOpen = false
            Component.onCompleted: root.volumeRef = volumeModule
            Component.onDestruction: {
                if (root.volumeRef === volumeModule)
                    root.volumeRef = null
            }
        }
    }
    Component { id: cMic; MicModule {} }
    Component {
        id: cUpdates
        UpdatesModule {
            // Rebuild the keyboard navigation list when the module hides or
            // reappears (its collapsed state tracks the available update count).
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
        }
    }
    Component {
        id: cBattery
        BatteryModule {
            // Rebuild the keyboard navigation list when the module hides or
            // reappears (it only shows while running on battery power).
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
        }
    }
    Component { id: cPowerProfile; PowerProfileModule {} }
    Component { id: cKeyboard; KeyboardLayoutModule {} }
    Component { id: cPomo;      PomoModule {} }
    Component {
        id: cGptQuota
        QuotaPill {
            providerId: "gpt"
            label: "GPT"
            state: quotaState
            fallbackOpener: root.quotaFallback === this
            onToggleRequested: quotaPanelState.toggle()
            onOpenRequested: quotaPanelState.hoverOpen()
            onCloseRequested: quotaPanelState.hoverClose()
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
            Component.onCompleted: root.quotaRefGpt = this
            Component.onDestruction: {
                if (root.quotaRefGpt === this)
                    root.quotaRefGpt = null
            }
        }
    }
    Component {
        id: cGoQuota
        QuotaPill {
            providerId: "go"
            label: "Go"
            state: quotaState
            fallbackOpener: root.quotaFallback === this
            onToggleRequested: quotaPanelState.toggle()
            onOpenRequested: quotaPanelState.hoverOpen()
            onCloseRequested: if (!root.quotaPointerOver(root.quotaRefGroup))
                quotaPanelState.hoverClose()
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
            Component.onCompleted: root.quotaRefGo = this
            Component.onDestruction: {
                if (root.quotaRefGo === this)
                    root.quotaRefGo = null
            }
        }
    }
    Component {
        id: cMuseQuota
        QuotaPill {
            providerId: "muse"
            label: "Muse"
            state: quotaState
            fallbackOpener: root.quotaFallback === this
            onToggleRequested: quotaPanelState.toggle()
            onOpenRequested: quotaPanelState.hoverOpen()
            onCloseRequested: quotaPanelState.hoverClose()
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
            Component.onCompleted: root.quotaRefMuse = this
            Component.onDestruction: {
                if (root.quotaRefMuse === this)
                    root.quotaRefMuse = null
            }
        }
    }

    Component {
        id: cQuota
        QuotaGroupModule {
            state: quotaState
            onToggleRequested: quotaPanelState.toggle()
            onOpenRequested: quotaPanelState.hoverOpen()
            onCloseRequested: if (!root.quotaPointerOver(root.quotaRefGo))
                quotaPanelState.hoverClose()
            onCollapsedChanged: Qt.callLater(root.rebuildNavItems)
            Component.onCompleted: root.quotaRefGroup = this
            Component.onDestruction: {
                if (root.quotaRefGroup === this)
                    root.quotaRefGroup = null
            }
        }
    }

    readonly property var moduleComponents: ({
        "terminal":   cTerminal,
        "workspaces": cWorkspaces,
        "title":      cTitle,
        "launcher":   cLauncher,
        "clock":      cClock,
        "swaync":     cSwaync,
        "cpu":        cCpu,
        "mem":        cMem,
        "weather":    cWeather,
        "media":      cMedia,
        "systemtray": cSystemTray,
        "logo":       cLogo,
        "power":      cPower,
        "updates":      cUpdates,
        "volume":       cVolume,
        "mic":          cMic,
        "battery":      cBattery,
        "powerprofile": cPowerProfile,
        "keyboard":     cKeyboard,
        "pomo":         cPomo,
        "gptquota":    cGptQuota,
        "goquota":     cGoQuota,
        "musequota":   cMuseQuota,
        "quota":       cQuota
    })

    // --- KEYBOARD NAVIGATION ---
    // Ordered left-to-right list of the navigable items, rebuilt from the
    // placed modules whenever the layout or the (dynamic) workspace buttons
    // change. The workspace buttons are spliced in at the workspaces module's
    // position; collection modules without a single action (the system tray)
    // are skipped.
    property var navItems: []
    // Index of the keyboard-selected item, or -1 when none is selected.
    property int focusIndex: -1

    // The placed workspaces module, tracked so navItems can be rebuilt when its
    // button list changes (workspaces appear/disappear asynchronously).
    property var workspacesRef: null
    Connections {
        target: root.workspacesRef
        ignoreUnknownSignals: true
        function onNavButtonsChanged(): void { root.rebuildNavItems() }
    }

    function rebuildNavItems(): void {
        let items = []
        let ws = null
        let groups = [leftRepeater, centerRepeater, rightRepeater]
        for (let g = 0; g < groups.length; g++) {
            let rep = groups[g]
            for (let i = 0; i < rep.count; i++) {
                let loader = rep.itemAt(i)
                let m = loader ? loader.item : null
                if (!m)
                    continue
                if (m.collapsed === true)                // hidden (e.g. updates)
                    continue
                if (m.navButtons !== undefined) {        // workspaces
                    ws = m
                    items = items.concat(m.navButtons)
                } else if (typeof m.activate === "function") {
                    items.push(m)
                }
            }
        }
        root.workspacesRef = ws
        root.navItems = items
    }

    Component.onCompleted: Qt.callLater(rebuildNavItems)
    onSettingsChanged: Qt.callLater(rebuildNavItems)

    // Highlight exactly the item at focusIndex and clear all others. Called
    // both when the selection moves and when navItems changes underneath it.
    function applyFocus(): void {
        let items = root.navItems
        for (let i = 0; i < items.length; i++)
            items[i].focused = (i === root.focusIndex)
    }

    onFocusIndexChanged: applyFocus()
    onNavItemsChanged: {
        // Keep the selection in range when the workspace count changes.
        if (root.focusIndex >= root.navItems.length)
            root.focusIndex = root.navItems.length - 1
        applyFocus()
    }

    onBarExpandedChanged: {
        if (barExpanded) {
            focusIndex = 0
            keyHandler.forceActiveFocus()
        } else {
            focusIndex = -1
        }
    }

    function moveFocus(dir: int): void {
        if (!barExpanded)
            return
        let n = root.navItems.length
        root.focusIndex = (root.focusIndex + dir + n) % n
    }

    // Forward an Up/Down press to the keyboard-selected module if it exposes a
    // step() function (e.g. the volume module), so the arrows adjust it in place
    // without leaving keyboard-navigation mode.
    function stepFocused(dir: int): void {
        if (root.focusIndex < 0 || root.focusIndex >= root.navItems.length)
            return
        let m = root.navItems[root.focusIndex]
        if (typeof m.step === "function")
            m.step(dir)
    }

    function activateFocused(): void {
        // Running any module other than the clock (which toggles the panel
        // itself) dismisses the calendar.
        let m = (root.focusIndex >= 0 && root.focusIndex < root.navItems.length)
            ? root.navItems[root.focusIndex] : null
        if (m && m !== root.clockRef)
            root.calendarOpen = false
        if (m)
            m.activate()
        // Collapse so the keyboard is handed back to the (possibly newly
        // launched) application instead of staying captured by the bar.
        root.barExpanded = false
    }

    // The calendar panel's IPC, kept on the same target and with the same
    // function names it had when the calendar was its own window, so the
    // existing callers keep working: the SUPER + CTRL + C keybinding, the
    // waybar clock's on-click and the ml4w-calendar shell alias.
    IpcHandler {
        target: "calendar"
        function toggle(): void { root.calendarOpen = !root.calendarOpen }
        function open(): void { root.calendarOpen = true }
        function close(): void { root.calendarOpen = false }
        function isOpen(): bool { return root.calendarOpen }
    }

    IpcHandler {
        target: "statusbar"
        function toggle(): void { root.setEnabled(!root.settings.bar.enabled) }
        // Named enable/disable rather than show/hide: "show" is a reserved
        // subcommand of "qs ipc" and would never reach the function.
        function enable(): void { root.setEnabled(true) }
        function disable(): void { root.setEnabled(false) }
        // Persist and apply the alwaysExpanded (permanently expanded) mode,
        // toggled from the SidebarApp switch.
        function alwaysExpand(): void { root.setAlwaysExpanded(true) }
        function autoCollapse(): void { root.setAlwaysExpanded(false) }
        // Persist and apply the autohide mode, toggled from the SidebarApp
        // switch and from the ml4w-toggle-statusbar-autohide script.
        function autohideOn(): void { root.setAutohide(true) }
        function autohideOff(): void { root.setAutohide(false) }
        function autohideToggle(): void {
            root.setAutohide(!root.settings.bar.autohide)
        }
        // Re-read config.json from disk (used by the SidebarApp switch).
        function refresh(): void { root.reloadSettings() }
        // Expand the bar (if needed) and grab the keyboard for navigation.
        // Bound to SUPER + SPACE. Idempotent: when the bar is already expanded
        // it only re-grabs keyboard focus instead of toggling back to collapsed,
        // so the keybinding always lands in keyboard-navigation mode.
        function focus(): void {
            root.barExpanded = true
            keyHandler.forceActiveFocus()
        }
        // Toggle between collapsed and expanded mode.
        function expand(): void { root.barExpanded = !root.barExpanded }
        function collapse(): void { root.barExpanded = false }
        // Re-read config.json and apply the changes.
        function reload(): void { root.reloadSettings() }
    }

    color: "transparent"

    // Full-width strip anchored to the top of the screen
    anchors {
        top: true
        left: true
        right: true
    }

    margins {
        top: settings.bar.marginTop ?? 0
    }

    // The band the bar itself occupies — what the window used to be as a whole,
    // before it grew to hold the calendar panel.
    readonly property int bandHeight: barHeight + 40

    // Room below the band for the calendar panel, which is drawn inside this
    // window. Like the dock's context menu it is reserved permanently rather
    // than added when the panel opens: resizing a layer surface while the panel
    // is sliding fights the animation. The area stays transparent and
    // click-through (see mask), and the reserved zone is computed from
    // reservedHeight, so the extra height costs nothing.
    readonly property int calendarReserve: calendarPanel.implicitHeight + 40
    readonly property int mediaReserve: mediaPanel.implicitHeight + 40
    readonly property int sysReserve: sysPanel.implicitHeight + 40
    readonly property int volumeReserve: volumePanel.implicitHeight + 40
    readonly property int quotaReserve: quotaPanel.implicitHeight + 40
    implicitHeight: bandHeight + Math.max(calendarReserve, mediaReserve, sysReserve, volumeReserve, quotaReserve)

    // With autohide off the whole band takes pointer input, exactly as before.
    // While autohiding only the pill and a full-width strip at the top of the
    // screen do, so the rest of the band stays click-through and never swallows
    // clicks meant for the windows behind it: hidden the strip is the hot zone
    // that reveals the bar, revealed it bridges the gap above the pill. The strip
    // has to keep taking input after the reveal, or the pointer that triggered it
    // — still at the very top of the screen, and possibly nowhere near the pill
    // horizontally — would land outside the input region and hide the bar right
    // back again.
    readonly property int hotZoneHeight: root.revealed
        ? Math.max(3, Math.round(pill.y))
        : 3

    // Top edge of the pill, clamped to the window: while it is slid out its y is
    // negative, and a region may not start above the window.
    readonly property int pillTop: Math.max(0, Math.round(pill.y))

    // Top edge of the calendar panel, clamped the same way: it slides in from
    // above the window, so its y is negative for part of the animation.
    readonly property int calendarTop: Math.max(0, Math.round(calendarPanel.y))
    // Top edge of the media dropdown, same clamp.
    readonly property int mediaTop: Math.max(0, Math.round(mediaPanel.y))
    // Top edge of the system dropdown, same clamp.
    readonly property int sysTop: Math.max(0, Math.round(sysPanel.y))
    // Top edge of the volume dropdown, same clamp.
    readonly property int volumeTop: Math.max(0, Math.round(volumePanel.y))
    // Top edge of the quota dropdown, same clamp.
    readonly property int quotaTop: Math.max(0, Math.round(quotaPanel.y))

    // The bar's regions are dropped entirely when the bar is switched off, so a
    // window kept mapped only to show the calendar does not swallow clicks
    // across the top of the screen.
    readonly property bool barTakesInput: root.barEnabled

    mask: Region {
        Region {
            x: 0
            y: 0
            width: (root.autohide || !root.barTakesInput) ? 0 : root.width
            height: (root.autohide || !root.barTakesInput) ? 0 : root.bandHeight
        }
        // The pill. While it is slid out this shrinks to nothing and the hot
        // zone below covers the sliver left at the screen edge.
        Region {
            x: Math.round(pill.x)
            y: root.pillTop
            width: (root.autohide && root.barTakesInput) ? Math.round(pill.width) : 0
            height: (root.autohide && root.barTakesInput)
                ? Math.max(0, Math.round(pill.y + pill.height) - root.pillTop)
                : 0
        }
        Region {
            x: 0
            y: 0
            width: (root.autohide && root.barTakesInput) ? root.width : 0
            height: (root.autohide && root.barTakesInput) ? root.hotZoneHeight : 0
        }
        // Show-desktop strip at the far-right edge: clickable in both modes
        // so the Windows-style corner stays reachable while autohiding.
        Region {
            x: Math.round(showDesktopHolder.x)
            y: Math.max(0, Math.round(showDesktopHolder.y))
            width: root.barTakesInput ? Math.round(showDesktopHolder.width) : 0
            height: root.barTakesInput
                ? Math.max(0, Math.round(showDesktopHolder.y + showDesktopHolder.height)
                    - Math.max(0, Math.round(showDesktopHolder.y)))
                : 0
        }
        // The calendar panel, so its buttons are clickable while it is showing.
        Region {
            x: Math.round(calendarPanel.x)
            y: root.calendarTop
            width: root.calendarOpen ? Math.round(calendarPanel.width) : 0
            height: root.calendarOpen
                ? Math.max(0, Math.round(calendarPanel.y + calendarPanel.height)
                    - root.calendarTop)
                : 0
        }
        // The media dropdown, same deal: clickable while showing.
        Region {
            x: Math.round(mediaPanel.x)
            y: root.mediaTop
            width: root.mediaOpen ? Math.round(mediaPanel.width) : 0
            height: root.mediaOpen
                ? Math.max(0, Math.round(mediaPanel.y + mediaPanel.height)
                    - root.mediaTop)
                : 0
        }
        // The system dropdown, same deal.
        Region {
            x: Math.round(sysPanel.x)
            y: root.sysTop
            width: root.sysOpen ? Math.round(sysPanel.width) : 0
            height: root.sysOpen
                ? Math.max(0, Math.round(sysPanel.y + sysPanel.height)
                    - root.sysTop)
                : 0
        }
        // The volume dropdown, same deal.
        Region {
            x: Math.round(volumePanel.x)
            y: root.volumeTop
            width: root.volumeOpen ? Math.round(volumePanel.width) : 0
            height: root.volumeOpen
                ? Math.max(0, Math.round(volumePanel.y + volumePanel.height)
                    - root.volumeTop)
                : 0
        }
        // The quota dropdown, same deal.
        Region {
            x: Math.round(quotaPanel.x)
            y: root.quotaTop
            width: root.quotaOpen ? Math.round(quotaPanel.width) : 0
            height: root.quotaOpen
                ? Math.max(0, Math.round(quotaPanel.y + quotaPanel.height)
                    - root.quotaTop)
                : 0
        }
    }

    // A click anywhere in this window that is not on a panel or on a module
    // closes the open panel (the focus grab only covers clicks in other windows).
    // Declared before the pill and the panels so both get the click first.
    MouseArea {
        anchors.fill: parent
        enabled: root.calendarOpen || root.mediaOpen || root.sysOpen || root.volumeOpen || root.quotaOpen
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: {
            root.calendarOpen = false
            root.mediaOpen = false
            root.volumeOpen = false
            quotaPanelState.close()
            sysState.close()
        }
    }

    // ==========================================
    // CENTERED PILL
    // ==========================================
    Item {
        id: pill
        // Not shown when the bar is switched off and the window is mapped only
        // to carry the calendar panel.
        visible: root.barEnabled
        anchors.horizontalCenter: parent.horizontalCenter
        // Center the pill within the reserved band. The window is taller than
        // the band (to fit the shadow / expanded pill), so offset accordingly.
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: revealedOffset + revealShift

        // Offset that centers the pill within the reserved band; the window is
        // taller than the band (to fit the shadow / expanded pill).
        readonly property real revealedOffset:
            (root.reservedHeight / 2) - (root.implicitHeight / 2)
        // Offset that leaves only a 3px sliver of the pill at the top of the
        // screen, i.e. slid fully out of view.
        readonly property real hiddenOffset:
            3 - height - (root.implicitHeight - height) / 2

        // The slide itself is animated as an extra shift rather than the whole
        // offset, so a change of the bar/pill height still repositions the pill
        // instantly instead of sliding it.
        property real revealShift: root.revealed
            ? 0
            : (hiddenOffset - revealedOffset)

        Behavior on revealShift {
            NumberAnimation {
                duration: root.settings.pill.animationDuration
                easing.type: Easing.OutQuint
            }
        }

        // Collapsed = sized to content, Expanded = fixed width.
        // While autohiding, the hover that reveals the bar also expands it: the
        // pointer that triggers the reveal sits in the hot zone at the screen
        // edge, above the pill, so hoverHandler alone would leave the bar slid in
        // but collapsed until the pointer reached the pill itself.
        property bool expanded: hoverHandler.hovered || root.barExpanded
            || root.alwaysExpanded || root.trayMenuOpen
            || (root.autohide && root.pointerHeld)
        // 0 in the settings file means "hug the center content".
        property real collapsedWidth: root.settings.pill.collapsedWidth > 0
            ? root.settings.pill.collapsedWidth
            : centerArea.implicitWidth + 32

        // Minimum width the content needs so the centered center area never
        // overlaps the left/right areas. The center stays centered, so each
        // side must clear half of it: the bar has to be at least as wide as the
        // center plus twice the wider of the two side areas (whichever side
        // would collide first), plus the 16px edge margins and some breathing
        // room. Computed live so adding workspaces (or any module growing)
        // pushes the bar wider instead of clipping.
        property real contentWidth: centerArea.implicitWidth
            + 2 * Math.max(leftArea.implicitWidth, rightArea.implicitWidth)
            + 64
        // expandedWidth from the settings file is treated as a minimum: the
        // pill grows past it when the content needs more room.
        property real expandedWidth: Math.max(
            root.settings.pill.expandedWidth, contentWidth)

        width: expanded ? expandedWidth : collapsedWidth
        height: expanded ? root.barHeight + 10 : root.barHeight

        Behavior on width {
            NumberAnimation {
                duration: root.settings.pill.animationDuration
                easing.type: Easing.OutQuint
            }
        }

        Behavior on height {
            NumberAnimation {
                duration: root.settings.pill.animationDuration
                easing.type: Easing.OutQuint
            }
        }

        HoverHandler {
            id: hoverHandler
        }

        // Captures arrow keys (navigate), Return (execute) and Escape
        // (collapse) while the bar is in expanded mode.
        FocusScope {
            id: keyHandler
            anchors.fill: parent
            focus: root.barExpanded
            Keys.onLeftPressed: root.moveFocus(-1)
            Keys.onRightPressed: root.moveFocus(1)
            Keys.onUpPressed: root.stepFocused(1)
            Keys.onDownPressed: root.stepFocused(-1)
            Keys.onReturnPressed: root.activateFocused()
            Keys.onEnterPressed: root.activateFocused()
            Keys.onEscapePressed: {
                // Close the calendar first; a second Escape collapses the bar.
                if (root.calendarOpen)
                    root.calendarOpen = false
                else
                    root.barExpanded = false
            }
        }

        RectangularShadow {
            anchors.fill: pillBg
            radius: pillBg.radius
            blur: 15
            color: Qt.rgba(Theme.shadow.r, Theme.shadow.g, Theme.shadow.b, 0.4)
        }

        // Gradient BORDER layer (outer)
        Rectangle {
            id: pillBg
            anchors.fill: parent
            radius: root.settings.pill.radius
            opacity: pill.expanded
                ? root.settings.opacity.expanded
                : root.settings.opacity.collapsed
            Behavior on opacity {
                NumberAnimation {
                    duration: root.settings.pill.animationDuration
                    easing.type: Easing.OutQuint
                }
            }

            // Border colors come from the settings file; empty strings fall
            // back to the dynamic wallpaper theme.
            gradient: Gradient {
                orientation: Gradient.Vertical
                GradientStop {
                    position: 0.0
                    color: root.settings.border.colorTop !== ""
                        ? root.settings.border.colorTop
                        : Theme.primary
                }
                GradientStop {
                    position: 1.0
                    color: root.settings.border.colorBottom !== ""
                        ? root.settings.border.colorBottom
                        : Theme.on_primary
                }
            }

            // Actual background fill (inner), inset by the border thickness
            Rectangle {
                anchors.fill: parent
                anchors.margins: root.settings.border.width
                radius: parent.radius - anchors.margins
                color: Theme.background
            }
        }

        // ==========================================
        // LEFT AREA (only visible when expanded)
        // ==========================================
        RowLayout {
            id: leftArea
            anchors.left: parent.left
            anchors.leftMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            opacity: pill.expanded ? 1 : 0
            visible: opacity > 0
            enabled: pill.expanded

            Behavior on opacity {
                NumberAnimation { duration: 250; easing.type: Easing.OutQuint }
            }

            Repeater {
                id: leftRepeater
                model: root.settings.modules.left
                Loader {
                    Layout.alignment: Qt.AlignVCenter
                    sourceComponent: root.moduleComponents[modelData] || null
                    visible: (item && item.collapsed !== undefined) ? !item.collapsed : true
                    onLoaded: Qt.callLater(root.rebuildNavItems)
                }
            }
        }

        // ==========================================
        // CENTER AREA (always visible)
        // ==========================================
        RowLayout {
            id: centerArea
            anchors.centerIn: parent
            // Center the clock itself, not the whole center row: weather,
            // pomo and the bell have unequal widths, so centering the row
            // would leave the clock off-center.
            anchors.horizontalCenterOffset: {
                const holder = root.clockRef ? root.clockRef.parent : null
                if (!holder)
                    return 0
                return centerArea.implicitWidth / 2 - holder.x - holder.width / 2
            }
            spacing: 14

            Repeater {
                id: centerRepeater
                model: root.settings.modules.center
                Loader {
                    Layout.alignment: Qt.AlignVCenter
                    // Tighten all center pairs (weather/clock, clock/pomo,
                    // pomo/bell): weather pads 6px on its right, pomo 6px on
                    // its left, and the bell button 6px on its left.
                    Layout.rightMargin: (modelData === "weather" || modelData === "clock") ? -8 : 0
                    Layout.leftMargin: modelData === "swaync" ? -13 : 0
                    sourceComponent: root.moduleComponents[modelData] || null
                    onLoaded: Qt.callLater(root.rebuildNavItems)
                }
            }
        }

        // ==========================================
        // RIGHT AREA (only visible when expanded)
        // ==========================================
        RowLayout {
            id: rightArea
            anchors.right: parent.right
            anchors.rightMargin: 16
            anchors.verticalCenter: parent.verticalCenter
            spacing: 14

            opacity: pill.expanded ? 1 : 0
            visible: opacity > 0
            enabled: pill.expanded

            Behavior on opacity {
                NumberAnimation { duration: 250; easing.type: Easing.OutQuint }
            }

            Repeater {
                id: rightRepeater
                model: root.settings.modules.right
                Loader {
                    Layout.alignment: Qt.AlignVCenter
                    // Pull the volume pill closer to the mic pill; the row
                    // spacing is otherwise uniform for all modules.
                    Layout.leftMargin: modelData === "volume" ? -8 : 0
                    // The tray chip reserves 8px of padding plus 1px inside
                    // each 20px icon cell on its right, while the keyboard and
                    // mic pills are tight; cancel that extra against the 14px
                    // row gap so tray→keyboard matches keyboard→mic.
                    Layout.rightMargin: modelData === "systemtray"
                        ? -(1 + (root.settings.systemtray.chip ? 8 : 0))
                        : 0
                    sourceComponent: root.moduleComponents[modelData] || null
                    // Collapse the layout slot when the module marks itself
                    // collapsed (e.g. the updates module with no pending
                    // updates). Reading the plain `collapsed` flag — rather than
                    // the module's effective `visible` — avoids a binding latch
                    // that would pin this Loader hidden once the right area
                    // collapses in the pill's collapsed state.
                    visible: (item && item.collapsed !== undefined) ? !item.collapsed : true
                    onLoaded: Qt.callLater(root.rebuildNavItems)
                }
            }
        }
    }

    // ==========================================
    // SHOW-DESKTOP STRIP (far-right edge)
    // ==========================================
    // Windows-style thin rectangle: click toggles minimize-all/restore-all,
    // press-and-hold peeks. Fixed to the screen edge, vertically aligned
    // with the pill, independent of the pill's collapsed/expanded width.
    Item {
        id: showDesktopHolder
        visible: root.barEnabled
        // Far-right edge with a 2px margin, like the Windows corner button.
        x: root.width - width - 2
        y: pill.y + (pill.height - height) / 2
        width: 8
        height: 30
        // Slide with the pill when autohiding (y tracks pill.y above).
        opacity: root.revealed || !root.autohide ? 1 : 0

        ShowDesktopModule {
            id: showDesktop
            anchors.fill: parent
        }
    }

    // ==========================================
    // CALENDAR PANEL
    // ==========================================
    // Declared after the pill so it draws on top of it, hanging below the clock
    // module it belongs to and clamped to stay on screen.
    CalendarPanel {
        id: calendarPanel

        isOpen: root.calendarOpen
        manageAgendaBackground: true

        x: {
            // Centered on the clock when one is placed, on the bar otherwise.
            // The clock is loaded into a Loader inside the center area, so its
            // own x is 0 — the Loader holding it is what moves.
            let holder = root.clockRef ? root.clockRef.parent : null
            if (!holder)
                return Math.round((root.width - width) / 2)
            let center = pill.x + centerArea.x + holder.x + holder.width / 2
            return Math.round(Math.max(8,
                Math.min(root.width - width - 8, center - width / 2)))
        }

        // Hangs calendarGap below the bottom of the pill. The card sits
        // cardInset inside the panel (the drop shadow's room), so that inset is
        // taken off the panel's own position.
        readonly property int calendarGap: 26
        openY: Math.round(pill.y + pill.height + calendarGap - cardInset)
    }

    // ==========================================
    // MEDIA DROPDOWN
    // ==========================================
    // Same pattern as the calendar: hangs below the media pill module it
    // belongs to, clamped to stay on screen.
    MediaPanel {
        id: mediaPanel

        isOpen: root.mediaOpen
        mediaModule: root.mediaRef

        x: {
            let holder = root.mediaRef ? root.mediaRef.parent : null
            if (!holder)
                return Math.round((root.width - width) / 2)
            let center = pill.x + leftArea.x + holder.x + holder.width / 2
            return Math.round(Math.max(8,
                Math.min(root.width - width - 8, center - width / 2)))
        }

        readonly property int mediaGap: 26
        openY: Math.round(pill.y + pill.height + mediaGap - cardInset)
    }

    // ==========================================
    // SYSTEM DROPDOWN
    // ==========================================
    // Shared metrics for the CPU/RAM pills, hanging under the CPU pill.
    SystemPanel {
        id: sysPanel

        isOpen: root.sysOpen
        modA: root.sysRefCpu
        modB: root.sysRefMem

        x: {
            let holder = root.sysRefCpu ? root.sysRefCpu.parent : null
            if (!holder)
                return Math.round((root.width - width) / 2)
            let center = pill.x + rightArea.x + holder.x + holder.width / 2
            return Math.round(Math.max(8,
                Math.min(root.width - width - 8, center - width / 2)))
        }

        readonly property int sysGap: 26
        openY: Math.round(pill.y + pill.height + sysGap - cardInset)
    }

    // ==========================================
    // VOLUME DROPDOWN
    // ==========================================
    // Sinks + slider for the volume pill, hanging under it.
    VolumePanel {
        id: volumePanel

        isOpen: root.volumeOpen
        volumeModule: root.volumeRef

        x: {
            let holder = root.volumeRef ? root.volumeRef.parent : null
            if (!holder)
                return Math.round((root.width - width) / 2)
            let center = pill.x + rightArea.x + holder.x + holder.width / 2
            return Math.round(Math.max(8,
                Math.min(root.width - width - 8, center - width / 2)))
        }

        readonly property int volumeGap: 20
        openY: Math.round(pill.y + pill.height + volumeGap - cardInset)
    }

    // ==========================================
    // QUOTA DROPDOWN
    // ==========================================
    // AI subscription quotas for the GPT/Go/Muse pills, hanging under the
    // Go pill (present whenever the quota modules are placed).
    QuotaPanel {
        id: quotaPanel

        isOpen: root.quotaOpen
        quotaState: quotaState
        modA: root.quotaRefGroup && root.quotaRefGo
            ? quotaHoverPair
            : (root.quotaRefGroup ? root.quotaRefGroup : root.quotaRefGo)
        modB: root.quotaRefGpt
        modC: root.quotaRefMuse

        // Closed x: the opener's centre, accumulated up the item tree to the
        // panel's parent so every layout x is a binding dependency (mapToItem
        // results are not captured), clamped on screen. The tree is
        // translation-only. The grouped module wins; standalone layouts use
        // their first visible pill.
        function anchorX(): real {
            let ref = root.quotaRefGroup && !root.quotaRefGroup.collapsed
                ? root.quotaRefGroup : null
            if (!ref)
                ref = [root.quotaRefGo, root.quotaRefGpt, root.quotaRefMuse]
                    .find(candidate => candidate && !candidate.collapsed)
            if (!ref)
                return Math.round((root.width - width) / 2)
            let item = ref
            let center = ref.width / 2
            while (item && item !== quotaPanel.parent) {
                center += item.x
                item = item.parent
            }
            // No common ancestor (e.g. a detached holder): centre on the bar.
            if (!item)
                return Math.round((root.width - width) / 2)
            return Math.round(Math.max(8,
                Math.min(root.width - width - 8, center - width / 2)))
        }

        // While open the panel keeps the x it opened at (still clamped, in case
        // the screen shrank) instead of following a pill that collapses.
        x: root.quotaOpen
            ? Math.round(Math.max(8,
                Math.min(root.width - width - 8, root.openedQuotaX)))
            : anchorX()

        readonly property int quotaGap: 26
        openY: Math.round(pill.y + pill.height + quotaGap - cardInset)
    }
}
