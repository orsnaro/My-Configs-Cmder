import QtQuick
import "../QuotaFormat.js" as Quota

Window {
    visible: false

    function checkSegments(now) {
        if (typeof Quota.gptSegments !== "function")
            throw new Error("missing GPT account segment model")

        const weekly = { id: "weekly", used_percent: 22, reset_at: 1700500000 }
        const fiveHour = { id: "5h", used_percent: 12, reset_at: 1700003600 }
        const gpt = { windows: [weekly, fiveHour], accounts: [
            { key: "work", label: "OpenAI (shared: Future Brains)", pill: true, windows: [weekly, fiveHour] },
            { key: "home", label: "OpenAI (Personal)", pill: true, status: "stale",
                windows: [{ id: "weekly", used_percent: 30, reset_at: 1700500000 },
                    { id: "5h", used_percent: 70, reset_at: 1700003600 }] }
        ] }

        function expect(prefs, readings, provider = gpt, windowId) {
            const segments = windowId === undefined
                ? Quota.gptSegments(provider, prefs, now)
                : Quota.gptSegments(provider, prefs, now, windowId)
            const actual = segments.map(s => s.label + (s.active ? "*" : "") + " " + Quota.availableText(s.usedPercent) + (s.stale ? "?" : ""))
            if (JSON.stringify(actual) !== JSON.stringify(readings))
                throw new Error("expected " + JSON.stringify(readings) + ", got " + JSON.stringify(actual))
        }

        expect({}, ["Future Brains 78%", "Personal 70%?"])
        // Explicit 5h selection keeps active, stale, and hidden semantics.
        expect({}, ["Future Brains 88%", "Personal 30%?"], gpt, "5h")
        expect({ work: false }, ["Personal 30%?"], gpt, "5h")
        expect({}, ["Future Brains* 88%", "Personal 30%?"], { accounts: [
            { key: "work", label: "OpenAI (shared: Future Brains)", pill: true, active: true,
                windows: [weekly, fiveHour] },
            { key: "home", label: "OpenAI (Personal)", pill: true, status: "stale", active: false,
                windows: [{ id: "weekly", used_percent: 30, reset_at: 1700500000 },
                    { id: "5h", used_percent: 70, reset_at: 1700003600 }] }
        ] }, "5h")
        // Old callers without the window argument, and explicit weekly, stay weekly.
        expect({}, ["Future Brains 78%", "Personal 70%?"], gpt, "weekly")
        expect({}, ["GPT 88%"], { windows: [weekly, fiveHour] }, "5h")
        // Active marker: only the segment whose account is active in OpenCode
        expect({}, ["Future Brains* 78%", "Personal 70%?"], { accounts: [
            { key: "work", label: "OpenAI (shared: Future Brains)", pill: true, active: true, windows: [weekly] },
            { key: "home", label: "OpenAI (Personal)", pill: true, status: "stale", active: false,
                windows: [{ id: "weekly", used_percent: 30, reset_at: 1700500000 }] }
        ] })
        // Hidden-by-pref active account yields no marked segment
        expect({ work: false }, ["Personal 70%?"], { accounts: [
            { key: "work", label: "OpenAI (shared: Future Brains)", pill: true, active: true, windows: [weekly] },
            { key: "home", label: "OpenAI (Personal)", pill: true, status: "stale",
                windows: [{ id: "weekly", used_percent: 30, reset_at: 1700500000 }] }
        ] })
        expect({}, ["shared 78%"], { accounts: [
            { label: "OpenAI (shared)", windows: [weekly] }
        ] })
        expect({ work: false }, ["Personal 70%?"])
        expect({ home: false }, ["Future Brains 78%"])
        expect({ work: false, home: false }, [])
        gpt.accounts[0].pill = false
        expect({ work: true }, ["Future Brains 78%", "Personal 70%?"])
        expect({ work: "true" }, ["Personal 70%?"])
        expect({}, ["GPT 78%"], { windows: [weekly] })
        expect({}, [], { windows: [weekly], accounts: [] })
        expect({}, [], { windows: [weekly], accounts: [
            { windows: [{ id: "weekly", used_percent: 22, reset_at: now / 1000 }] }, { windows: [] }
        ] })
        expect({}, ["GPT 1 78%", "GPT 2 78%", "GPT 3 78%"], { accounts: [
            { label: "OpenAI (Duplicate)", windows: [weekly] },
            { label: "OpenAI (duplicate)", windows: [weekly] },
            { label: "OpenAI", windows: [weekly] }
        ] })
        const shared = { id: "weekly", used_percent: 50, reset_at: 1700500000 }
        const shared2 = { id: "weekly", used_percent: 15, reset_at: 1700500000 }
        expect({}, ["Shared 50%", "Shared 2 85%"], { accounts: [
            { label: "OpenAI (Shared)", windows: [shared] },
            { label: "OpenAI (Shared 2)", windows: [shared2] }
        ] })
        const suffixed = { accounts: [
            { label: "OpenAI (Shared)", windows: [shared] },
            { label: "OpenAI (Shared) 2", windows: [shared2] }
        ] }
        expect({}, ["Shared 50%", "Shared 2 85%"], suffixed)
        const grouped = Quota.gptGroupText(Quota.gptSegments(suffixed, {}, now))
        if (grouped !== "GPT(Shared 50% Shared 2 85%)")
            throw new Error("expected grouped Shared/Shared 2 text, got " + grouped)
        expect({}, ["Shared 2 78%"], { accounts: [
            { key: "work", label: "Shared 2", windows: [weekly] }
        ] })
        // Long names differing only by a trailing number must stay distinct
        // instead of truncating to the same label and being renumbered.
        const long1 = Quota.gptShortLabel("OpenAI (Enterprise Workspace)")
        const long2 = Quota.gptShortLabel("OpenAI (Enterprise Workspace 2)")
        if (long1 === long2 || !long2.endsWith(" 2"))
            throw new Error("long suffix must survive truncation: " + long1 + " / " + long2)
        if (Quota.gptShortLabel("OpenAI (Shared) 2") !== "Shared 2")
            throw new Error("suffix outside the bracket must survive")
    }

    function checkGptGroupText() {
        if (typeof Quota.gptGroupText !== "function")
            throw new Error("missing compact GPT bar label")
        const shared = { label: "shared", usedPercent: 26, stale: false }
        const personal = { label: "omar1xd", usedPercent: 30, stale: false }
        const cases = [
            [[shared, personal], "GPT(shared 74% omar1xd 70%)"],
            [[{ label: "omar1xd", usedPercent: 30, stale: true }], "GPT(omar1xd 70%?)"],
            [[{ label: "GPT", usedPercent: 30, stale: false }], "GPT 70%"],
            [[{ label: "GPT 1", usedPercent: 22, stale: false },
                { label: "GPT 2", usedPercent: 30, stale: true }], "GPT(#1 78% #2 70%?)"],
            [[{ label: "shared", usedPercent: 26, stale: false, active: true }, personal],
                "GPT(shared* 74% omar1xd 70%)"],
            [[{ label: "GPT 1", usedPercent: 22, stale: false, active: true },
                { label: "GPT 2", usedPercent: 30, stale: true }], "GPT(#1* 78% #2 70%?)"],
            [[{ label: "GPT", usedPercent: 30, stale: false, active: true }], "GPT* 70%"],
            [[{ label: "shared", usedPercent: 26, stale: false, active: false }], "GPT(shared 74%)"],
            [[], ""]
        ]
        for (const [segments, expected] of cases) {
            const actual = Quota.gptGroupText(segments)
            if (actual !== expected)
                throw new Error("expected compact GPT text '" + expected + "', got '" + actual + "'")
        }
    }

    Timer {
        interval: 1
        running: true
        onTriggered: {
            const now = 1700000000000
            const provider = { windows: [
                { id: "5h", used_percent: 12, reset_at: 1700003600, limit_window_seconds: 18000 },
                { id: "weekly", used_percent: 41, reset_at: 1700500000, limit_window_seconds: 604800 }
            ] }
            const weekly = Quota.weeklyPercent(provider, now)
            if (weekly !== 41) {
                console.error("FAIL: weekly percent must come from the weekly window, got", weekly)
                Qt.exit(1)
                return
            }
            const expiredProvider = { windows: [
                { id: "weekly", used_percent: 99, reset_at: 1699990000, limit_window_seconds: 604800 }
            ] }
            if (Quota.weeklyPercent(expiredProvider, now) !== null) {
                console.error("FAIL: expired weekly window must yield null, not a stale percent")
                Qt.exit(1)
                return
            }
            if (Quota.weeklyPercent(null, now) !== null || Quota.weeklyPercent({ windows: [] }, now) !== null) {
                console.error("FAIL: missing provider/windows must yield null, never a made-up 0")
                Qt.exit(1)
                return
            }
            if (typeof Quota.windowPercent !== "function") {
                console.error("FAIL: missing windowPercent helper")
                Qt.exit(1)
                return
            }
            if (Quota.windowPercent(provider, now, "5h") !== 12) {
                console.error("FAIL: 5h window percent must be 12, got", Quota.windowPercent(provider, now, "5h"))
                Qt.exit(1)
                return
            }
            if (Quota.windowPercent(provider, now, "weekly") !== 41) {
                console.error("FAIL: weekly windowPercent must be 41, got", Quota.windowPercent(provider, now, "weekly"))
                Qt.exit(1)
                return
            }
            if (Quota.windowPercent({ windows: [
                { id: "5h", used_percent: 99, reset_at: 1699990000 }
            ] }, now, "5h") !== null) {
                console.error("FAIL: expired 5h window must yield null")
                Qt.exit(1)
                return
            }
            if (Quota.windowPercent({ windows: [
                { id: "weekly", used_percent: 41, reset_at: 1700500000 }
            ] }, now, "5h") !== null || Quota.windowPercent(null, now, "5h") !== null) {
                console.error("FAIL: missing 5h window must yield null, never an unrelated period")
                Qt.exit(1)
                return
            }
            if (Quota.resetIn(1700007800, now) !== "2h 10m") {
                console.error("FAIL: resetIn 2h10m mismatch:", Quota.resetIn(1700007800, now))
                Qt.exit(1)
                return
            }
            if (Quota.resetIn(1700002700, now) !== "45m") {
                console.error("FAIL: resetIn 45m mismatch:", Quota.resetIn(1700002700, now))
                Qt.exit(1)
                return
            }
            if (Quota.resetIn(1700265600, now) !== "3d 1h") {
                console.error("FAIL: resetIn 3d1h mismatch:", Quota.resetIn(1700265600, now))
                Qt.exit(1)
                return
            }
            if (Quota.resetIn(1699990000, now) !== "expired" || Quota.resetIn(null, now) !== "—") {
                console.error("FAIL: resetIn expired/null mismatch")
                Qt.exit(1)
                return
            }
            if (Quota.pctText(41.4) !== "41%" || Quota.pctText(null) !== "—") {
                console.error("FAIL: pctText mismatch")
                Qt.exit(1)
                return
            }
            if (Quota.weeklyAvailable(provider, now) !== 59) {
                console.error("FAIL: weeklyAvailable must be 100-used, got", Quota.weeklyAvailable(provider, now))
                Qt.exit(1)
                return
            }
            if (Quota.weeklyAvailable(expiredProvider, now) !== null) {
                console.error("FAIL: weeklyAvailable must stay null for expired windows")
                Qt.exit(1)
                return
            }
            if (Quota.availableText(41.4) !== "59%" || Quota.availableText(null) !== "—"
                    || Quota.availableText(0) !== "100%" || Quota.availableText(100) !== "0%") {
                console.error("FAIL: availableText mismatch:", Quota.availableText(41.4))
                Qt.exit(1)
                return
            }
            try {
                checkSegments(now)
                checkGptGroupText()
            } catch (error) {
                console.error("FAIL: " + error.message)
                Qt.exit(1)
                return
            }
            console.log("PASS: quota windows, expiry, reset formatting, and compact GPT account text")
            Qt.exit(0)
        }
    }
}
