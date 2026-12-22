import Quickshell
import Quickshell.Io
import QtQuick
import "QuotaFormat.js" as Quota

// Single owner of the ai-quota cache: watches ~/.cache/ai-quota.json (written
// by ~/.local/bin/ai-quota-collect), runs the collector every 5 minutes and
// on demand. Pills/popup only read state; they never spawn processes.
// `nowMs` ticks every minute so expired windows re-evaluate without a reload.
Item {
    id: state

    signal toggleRequested

    property var data: ({})
    property var providers: ({})
    property double nowMs: Date.now()
    property bool refreshing: collectProc.running
    property double lastRefreshAt: 0

    readonly property string exePath: Quickshell.env("HOME") + "/.local/bin/ai-quota-collect"
    readonly property string cachePath: Quickshell.env("HOME") + "/.cache/ai-quota.json"
    readonly property string prefsPath: (Quickshell.env("XDG_STATE_HOME")
        || (Quickshell.env("HOME") + "/.local/state")) + "/ai-quota-prefs.json"
    // Per-GPT-account pill visibility, keyed by the account "key" the
    // collector writes into the cache. Written here, read by the collector.
    property var gptPrefs: ({})
    property var providerPrefs: ({})
    // Window shown on the Go and GPT bar pills; Muse always stays weekly.
    property string pillWindow: "5h"
    property bool trackingReady: false
    property var trackedAccounts: ({})
    property var accountAliases: ({})
    readonly property var gptCandidates: state.buildCandidates()
    property bool prefsLoaded: false
    property bool prefsValid: false
    property var savedRuntime: null
    property bool prefsWriteActive: false
    property bool prefsDirty: false
    property var pendingRuntime: null

    function savePillPrefs(): void {
        if (!state.prefsValid)
            return
        const payload = state.trackingReady ? {
            tracking_version: 1,
            tracked_accounts: Object.assign({}, state.trackedAccounts),
            account_aliases: Object.assign({}, state.accountAliases),
            gpt_accounts: state.gptPrefs,
            providers: state.providerPrefs,
            pill_window: state.pillWindow
        } : {
            gpt_accounts: state.gptPrefs,
            providers: state.providerPrefs,
            pill_window: state.pillWindow
        }
        if (state.prefsWriteActive) {
            state.prefsDirty = true
            return
        }
        state.prefsWriteActive = true
        state.prefsDirty = false
        state.pendingRuntime = state.runtimeSnapshot()
        prefsFile.setText(JSON.stringify(payload, null, 2) + "\n")
    }

    function setGptPill(key, on): void {
        if (!key || !state.prefsValid)
            return
        const next = Object.assign({}, state.gptPrefs)
        next[key] = on
        state.gptPrefs = next
        state.savePillPrefs()
    }

    function providerPillEnabled(name: string): bool {
        return state.providerPrefs[name] !== false
    }

    function setProviderPill(name: string, on: bool): void {
        if ((name !== "go" && name !== "muse") || !state.prefsValid)
            return
        const next = Object.assign({}, state.providerPrefs)
        next[name] = on
        state.providerPrefs = next
        state.savePillPrefs()
    }

    function togglePillWindow(): void {
        if (!state.prefsValid)
            return
        state.pillWindow = state.pillWindow === "weekly" ? "5h" : "weekly"
        state.savePillPrefs()
    }

    function setGptTracked(key, on): void {
        if (!key || !state.prefsValid || !state.trackingReady)
            return
        const next = Object.assign({}, state.trackedAccounts)
        if (on === true)
            next[key] = true
        else
            delete next[key]
        state.trackedAccounts = next
        state.savePillPrefs()
    }

    function setGptAlias(key, name): void {
        if (!key || !state.prefsValid || !state.trackingReady)
            return
        const trimmed = typeof name === "string" ? name.trim() : ""
        if (!trimmed)
            return
        const next = Object.assign({}, state.accountAliases)
        next[key] = trimmed
        state.accountAliases = next
        state.savePillPrefs()
    }

    function provider(name) {
        if (name !== "gpt")
            return providers ? (providers[name] || null) : null
        const raw = providers ? (providers[name] || null) : null
        if (!raw || !state.trackingReady)
            return raw
        const tracked = state.trackedAccounts || ({})
        const aliases = state.accountAliases || ({})
        const rawAccounts = Array.isArray(raw.accounts) ? raw.accounts : []
        const discovered = Array.isArray(raw.discovered) ? raw.discovered : []
        const seen = ({})
        const accounts = []
        for (const row of rawAccounts) {
            if (!row || typeof row.key !== "string" || !row.key)
                continue
            if (tracked[row.key] !== true || seen[row.key])
                continue
            seen[row.key] = true
            const copy = Object.assign({}, row)
            if (typeof aliases[row.key] === "string" && aliases[row.key].length > 0)
                copy.label = aliases[row.key]
            accounts.push(copy)
        }
        for (const entry of discovered) {
            if (!entry || typeof entry.key !== "string" || !entry.key)
                continue
            if (tracked[entry.key] !== true || seen[entry.key])
                continue
            seen[entry.key] = true
            accounts.push({
                key: entry.key,
                label: (typeof aliases[entry.key] === "string" && aliases[entry.key].length > 0)
                    ? aliases[entry.key] : (entry.label || entry.key),
                source: entry.source || null,
                plan: null,
                status: "unavailable",
                error: "pending",
                windows: [],
                pill: true,
                active: entry.active === true
            })
        }
        const filtered = Object.assign({}, raw, { accounts: accounts })
        if (accounts.length === 0) {
            filtered.windows = []
            filtered.status = "unavailable"
            filtered.plan = null
            filtered.error = "no-tracked-accounts"
        }
        return filtered
    }

    function buildCandidates() {
        if (!state.trackingReady)
            return []
        const gpt = (state.providers && state.providers.gpt) || null
        const discovered = gpt && Array.isArray(gpt.discovered) ? gpt.discovered : []
        const tracked = state.trackedAccounts || ({})
        const out = []
        for (const entry of discovered) {
            if (!entry || typeof entry.key !== "string" || !entry.key)
                continue
            if (tracked[entry.key] === true)
                continue
            out.push(Object.assign({}, entry))
        }
        return out
    }

    function isPlainObject(value) {
        return value !== null && typeof value === "object" && !Array.isArray(value)
    }

    function validMap(value, valueType) {
        if (!state.isPlainObject(value))
            return false
        for (const key in value) {
            if (!Object.prototype.hasOwnProperty.call(value, key))
                continue
            if (typeof value[key] !== valueType)
                return false
        }
        return true
    }

    function runtimeSnapshot() {
        return {
            trackingReady: state.trackingReady,
            trackedAccounts: Object.assign({}, state.trackedAccounts),
            accountAliases: Object.assign({}, state.accountAliases),
            gptPrefs: Object.assign({}, state.gptPrefs),
            providerPrefs: Object.assign({}, state.providerPrefs),
            pillWindow: state.pillWindow
        }
    }

    function restoreRuntime(snapshot): void {
        if (!snapshot)
            return
        state.trackingReady = snapshot.trackingReady === true
        state.trackedAccounts = Object.assign({}, snapshot.trackedAccounts)
        state.accountAliases = Object.assign({}, snapshot.accountAliases)
        state.gptPrefs = Object.assign({}, snapshot.gptPrefs)
        state.providerPrefs = Object.assign({}, snapshot.providerPrefs)
        state.pillWindow = snapshot.pillWindow === "weekly" ? "weekly" : "5h"
    }

    function failPrefs(): void {
        state.prefsLoaded = true
        state.prefsValid = false
    }

    function onPrefsMissing(): void {
        state.prefsLoaded = true
        state.prefsValid = true
        state.gptPrefs = ({})
        state.providerPrefs = ({})
        state.accountAliases = ({})
        state.trackedAccounts = ({})
        state.pillWindow = "5h"
        state.trackingReady = false
        state.prefsWriteActive = false
        state.prefsDirty = false
        state.pendingRuntime = null
        state.savedRuntime = state.runtimeSnapshot()
        state.maybeMigrate()
    }

    function onPrefsLoadFailed(error): void {
        if (error === FileViewError.FileNotFound)
            state.onPrefsMissing()
        else
            state.failPrefs()
    }

    function parsePrefs(src): void {
        let parsed
        try {
            parsed = JSON.parse(src)
        } catch (e) {
            state.failPrefs()
            return
        }
        if (!state.isPlainObject(parsed)) {
            state.failPrefs()
            return
        }
        const hasVersion = Object.prototype.hasOwnProperty.call(parsed, "tracking_version")
        if (hasVersion) {
            const version = parsed.tracking_version
            if (typeof version !== "number" || version !== 1
                || !state.isPlainObject(parsed.tracked_accounts)) {
                state.failPrefs()
                return
            }
        }
        for (const field of ["tracked_accounts", "gpt_accounts", "account_aliases", "providers"]) {
            if (!Object.prototype.hasOwnProperty.call(parsed, field))
                continue
            if (!state.isPlainObject(parsed[field])) {
                state.failPrefs()
                return
            }
        }
        if (Object.prototype.hasOwnProperty.call(parsed, "tracked_accounts")
            && !state.validMap(parsed.tracked_accounts, "boolean")) {
            state.failPrefs()
            return
        }
        if (Object.prototype.hasOwnProperty.call(parsed, "gpt_accounts")
            && !state.validMap(parsed.gpt_accounts, "boolean")) {
            state.failPrefs()
            return
        }
        if (Object.prototype.hasOwnProperty.call(parsed, "account_aliases")
            && !state.validMap(parsed.account_aliases, "string")) {
            state.failPrefs()
            return
        }
        if (Object.prototype.hasOwnProperty.call(parsed, "providers")
            && !state.validMap(parsed.providers, "boolean")) {
            state.failPrefs()
            return
        }
        state.prefsLoaded = true
        state.prefsValid = true
        state.gptPrefs = Object.prototype.hasOwnProperty.call(parsed, "gpt_accounts")
            ? Object.assign({}, parsed.gpt_accounts) : ({})
        state.providerPrefs = Object.prototype.hasOwnProperty.call(parsed, "providers")
            ? Object.assign({}, parsed.providers) : ({})
        state.accountAliases = Object.prototype.hasOwnProperty.call(parsed, "account_aliases")
            ? Object.assign({}, parsed.account_aliases) : ({})
        // Older prefs have no pill_window; any other non-"weekly" value keeps 5h.
        state.pillWindow = parsed.pill_window === "weekly" ? "weekly" : "5h"
        if (hasVersion) {
            state.trackedAccounts = Object.assign({}, parsed.tracked_accounts)
            state.trackingReady = true
        } else {
            state.trackedAccounts = ({})
            state.trackingReady = false
        }
        state.prefsWriteActive = false
        state.prefsDirty = false
        state.pendingRuntime = null
        state.savedRuntime = state.runtimeSnapshot()
        state.maybeMigrate()
    }

    function legacyLabelKey(label) {
        if (typeof label !== "string")
            return ""
        const match = label.match(/\(([^)]*)\)/)
        if (!match)
            return ""
        const name = match[1].trim().toLowerCase()
        return name ? "label:" + name : ""
    }

    function maybeMigrate(): void {
        if (!state.prefsLoaded || !state.prefsValid || state.trackingReady)
            return
        const gpt = (state.providers && state.providers.gpt) || null
        if (!gpt || gpt.discovery_ok !== true || !Array.isArray(gpt.discovered))
            return
        const discovered = []
        const discoveredKeys = {}
        for (const entry of gpt.discovered) {
            if (!entry || typeof entry.key !== "string" || !entry.key)
                continue
            discovered.push(entry)
            discoveredKeys[entry.key] = true
        }
        const tracked = {}
        for (const entry of discovered)
            tracked[entry.key] = true
        const rawAccounts = Array.isArray(gpt.accounts) ? gpt.accounts : []
        const currentKeys = Object.assign({}, discoveredKeys)
        for (const row of rawAccounts) {
            if (row && typeof row.key === "string" && row.key)
                currentKeys[row.key] = true
        }
        const identityLabels = {}
        for (const entry of discovered) {
            if (typeof entry.label === "string")
                identityLabels[entry.key] = entry.label
        }
        for (const row of rawAccounts) {
            if (row && typeof row.key === "string" && discoveredKeys[row.key]
                && typeof identityLabels[row.key] !== "string"
                && typeof row.label === "string")
                identityLabels[row.key] = row.label
        }
        const labelMatches = {}
        for (const key in identityLabels) {
            if (!Object.prototype.hasOwnProperty.call(identityLabels, key))
                continue
            const legacyKey = state.legacyLabelKey(identityLabels[key])
            if (!legacyKey)
                continue
            if (!labelMatches[legacyKey])
                labelMatches[legacyKey] = []
            labelMatches[legacyKey].push(key)
        }
        const oldGpt = state.isPlainObject(state.gptPrefs) ? state.gptPrefs : ({})
        const oldKeys = Object.keys(oldGpt)
        const nextGpt = {}
        let hasLegacyIdPrefs = false
        for (const oldKey of oldKeys) {
            const value = oldGpt[oldKey]
            if (typeof value !== "boolean")
                continue
            if (oldKey.startsWith("label:"))
                continue
            if ((oldKey.startsWith("acct:") || oldKey.startsWith("tok:"))
                && !Object.prototype.hasOwnProperty.call(currentKeys, oldKey)) {
                hasLegacyIdPrefs = true
                continue
            }
            nextGpt[oldKey] = value
        }
        for (const oldKey of oldKeys) {
            if (!oldKey.startsWith("label:"))
                continue
            const value = oldGpt[oldKey]
            if (typeof value !== "boolean")
                continue
            const matches = labelMatches[oldKey] || []
            if (matches.length !== 1)
                continue
            const key = matches[0]
            if (!Object.prototype.hasOwnProperty.call(nextGpt, key))
                nextGpt[key] = value
        }
        if (hasLegacyIdPrefs) {
            for (const row of rawAccounts) {
                if (!row || typeof row.key !== "string" || !row.key)
                    continue
                if (typeof row.pill !== "boolean")
                    continue
                if (!Object.prototype.hasOwnProperty.call(nextGpt, row.key))
                    nextGpt[row.key] = row.pill
            }
        }
        state.trackedAccounts = tracked
        state.gptPrefs = nextGpt
        state.trackingReady = true
        state.savePillPrefs()
    }

    function onPrefsSaved(): void {
        state.prefsWriteActive = false
        if (state.pendingRuntime)
            state.savedRuntime = state.pendingRuntime
        state.pendingRuntime = null
        if (state.prefsDirty)
            Qt.callLater(function() {
                if (state.prefsDirty)
                    state.savePillPrefs()
            })
    }

    function onPrefsSaveFailed(error): void {
        state.prefsWriteActive = false
        state.prefsDirty = false
        state.pendingRuntime = null
        if (state.savedRuntime)
            state.restoreRuntime(state.savedRuntime)
    }

    function parseCache(src): void {
        try {
            const parsed = JSON.parse(src)
            state.data = parsed
            state.providers = (parsed && typeof parsed === "object")
                ? (parsed.providers || ({})) : ({})
            state.maybeMigrate()
        } catch (e) {
            // Keep the previous reading on a malformed cache.
        }
    }

    // The 30s debounce applies to all callers; force only selects the
    // collector's --force flag (which bypasses the collector's own guard).
    function refresh(force): void {
        const now = Date.now()
        if (collectProc.running)
            return
        if (state.lastRefreshAt > 0 && now - state.lastRefreshAt < 30000)
            return
        state.lastRefreshAt = now
        refreshTimer.restart()
        collectProc.command = force ? [state.exePath, "--force"] : [state.exePath]
        collectProc.running = true
    }

    function weeklyPercent(name) {
        return Quota.weeklyPercent(state.provider(name), state.nowMs)
    }

    FileView {
        id: cacheFile
        path: state.cachePath
        blockLoading: true
        printErrors: false
        watchChanges: true
        onLoaded: state.parseCache(text())
        onLoadFailed: {
            state.providers = ({})
        }
        onFileChanged: cacheFile.reload()
    }

    FileView {
        id: prefsFile
        path: state.prefsPath
        blockLoading: true
        blockWrites: true
        atomicWrites: true
        printErrors: false
        onLoaded: state.parsePrefs(text())
        onLoadFailed: function(error) { state.onPrefsLoadFailed(error) }
        onSaved: state.onPrefsSaved()
        onSaveFailed: function(error) { state.onPrefsSaveFailed(error) }
    }

    Process {
        id: collectProc
        stdout: StdioCollector { onStreamFinished: cacheFile.reload() }
    }

    Timer {
        id: refreshTimer
        interval: 300000
        repeat: true
        running: true
        onTriggered: state.refresh(false)
    }

    Timer {
        interval: 60000
        repeat: true
        running: true
        onTriggered: state.nowMs = Date.now()
    }

    Component.onCompleted: Qt.callLater(function() { state.refresh(false) })

    // Popup-only mode and manual refresh, e.g. `qs ipc call quota toggle`.
    IpcHandler {
        target: "quota"
        function refresh(): void { state.refresh(true) }
        function toggle(): void { state.toggleRequested() }
    }
}
