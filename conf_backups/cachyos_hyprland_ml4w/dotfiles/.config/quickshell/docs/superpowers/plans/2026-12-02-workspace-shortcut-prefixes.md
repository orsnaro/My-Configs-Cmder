# Workspace Shortcut Prefixes Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use
> superpowers:subagent-driven-development (recommended) or
> superpowers:executing-plans to implement this plan task-by-task. Steps use
> checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prefix every workspace button in all three Quickshell bars with its
ALT shortcut (`2:search`, `3:notes`, `F1:others`, ...), leaving workspace 1 as
plain `main`.

**Architecture:** One combined display map in the shared `WorkspacesModule.qml`,
which the main bar and both slim bars already instantiate. No new files, no
config keys, no logic changes — ids still drive activation and filtering.

**Tech Stack:** QML (Qt 6 / Quickshell 0.3), Qt 6 `qmllint` (6.12) for static
checks, `qs log` for runtime reload checks.

**Spec:**
`~/.config/quickshell/docs/superpowers/plans/2026-12-02-workspace-shortcut-prefixes-design.md`

## Global Constraints

- Labels exactly: `main`, `1:work`, `2:search`, `3:notes`, `4:chat`, `5:mail`,
  `F2:terminals`, `F1:others`, `F3:gaming`.
- Workspace 1 keeps no prefix (user decision).
- Workspaces above 9 keep the existing bare-number fallback.
- Only display strings change; no keybind, layout, activation, or filtering
  behavior changes.
- Single edit target: `~/.config/quickshell/StatusbarApp/WorkspacesModule.qml`.
- No git repo here; do not create one and do not commit.
- Use `/usr/lib/qt6/bin/qmllint` (Qt 6.12). `/usr/bin/qmllint` is Qt 5's
  verifier and exits 255 silently on any Qt 6 file; it is not a valid gate.
- That linter already reports pre-existing `Unqualified access` warnings for the
  nested delegate; only errors and a changed warning count matter.

## Review Focus

- **Main-bar width:** labels grow by 1–3 characters per button (9 visible
  buttons). The bar must not clip the list or push the focused-title module out.
  Covered by the visual step; a fix (padding/font/elide) is a separate decision,
  not part of this change.
- **Slim-bar width:** HDMI-A-2 lists up to 6 workspaces; DP-1 lists 1. Both must
  still fit their slim bar. Same visual step.
- **Fallback ids:** a workspace id >= 10 created later must still render as the
  bare id, not `undefined` or an empty prefix. Function fallback is untouched;
  verified by reading the function body at the end.

---

### Task 1: Prefix the workspace label map

**Files:**

- Modify: `~/.config/quickshell/StatusbarApp/WorkspacesModule.qml:15-22`
- Test: none exists for this component; `qmllint` plus the runtime reload check
  and the visual check are the gates.

**Interfaces:**

- Consumes: `workspaceName(id: int): string` (existing function, line 20) and
  the map's numeric keys 1–9.
- Produces: unchanged `workspaceName(id)` signature; only its returned display
  strings differ. No other code reads these strings.

- [x] **Step 1: Capture the baseline**

Run:

```bash
cd ~/.config/quickshell
/usr/lib/qt6/bin/qmllint StatusbarApp/WorkspacesModule.qml > /tmp/opencode/ws-lint-before.txt 2>&1; echo "lint=$?"
wc -l < /tmp/opencode/ws-lint-before.txt
lines_before=$(qs log 2>/dev/null | wc -l); echo "log_lines=$lines_before"
qs log 2>/dev/null | grep -c 'Theme colors loaded successfully'
```

Expected: `lint=0`; a stable pre-existing warning count; a positive `log_lines`;
the theme marker count (the shell reload marker). Note: the live log already
contains pre-existing `StatusbarWindow.qml[629]` TypeErrors — they are not part
of this check.

- [x] **Step 2: Replace the map**

In `WorkspacesModule.qml`, replace:

```qml
// Display names for the numbered workspaces (must match custom.lua layout).
readonly property var workspaceNames: ({
    1: "main", 2: "work", 3: "search", 4: "notes", 5: "chat",
    6: "mail", 7: "terminals", 8: "others", 9: "gaming"
})
```

with:

```qml
// Display names, prefixed with the ALT shortcut from custom.lua's layout
// (must stay in sync with it). Workspace 1 stays unprefixed by request.
readonly property var workspaceNames: ({
    1: "main", 2: "1:work", 3: "2:search", 4: "3:notes", 5: "4:chat",
    6: "5:mail", 7: "F2:terminals", 8: "F1:others", 9: "F3:gaming"
})
```

- [x] **Step 3: Lint the changed file**

Run:
`cd ~/.config/quickshell && /usr/lib/qt6/bin/qmllint StatusbarApp/WorkspacesModule.qml > /tmp/opencode/ws-lint-after.txt 2>&1; echo "lint=$?"; wc -l < /tmp/opencode/ws-lint-after.txt`
Expected: `lint=0`, no output.

- [x] **Step 4: Confirm the running shell reloaded without new QML errors**

Wait ~2 s after saving, then run:

```bash
cd ~/.config/quickshell
lines_after=$(qs log 2>/dev/null | wc -l); echo "log_lines=$lines_after"
qs log 2>/dev/null | grep -c 'Theme colors loaded successfully'
qs log 2>/dev/null | tail -n +$((lines_before + 1)) | grep -Ei 'WorkspacesModule\.qml|error' || echo 'no new errors'
```

Expected: `log_lines` and the theme-marker count are both greater than baseline
(file watcher reloaded the shell), and `no new errors`. Pre-existing
`StatusbarWindow.qml[629]` warnings may repeat on reload; they do not contain
`error` and are unrelated.

- [x] **Step 5: Visual check (human)**

Ask the user to glance at the main bar and both slim bars:

- main:
  `main  1:work  2:search  3:notes  4:chat  5:mail  F2:terminals  F1:others  F3:gaming`
  (empty auto-hidden workspaces 2/7/9 may be omitted until occupied or focused)
- HDMI-A-2 slim bar: its assigned workspaces with prefixes
- DP-1 slim bar: `F2:terminals`
- nothing clipped; the focused-title module still visible on the main bar.

- [x] **Step 6: Confirm the fallback path is untouched**

Run: `sed -n '15,24p' ~/.config/quickshell/StatusbarApp/WorkspacesModule.qml`
Expected: function still reads `return wsRoot.workspaceNames[id] || ("" + id)`;
ids above 9 therefore render the bare number.

- [x] **Step 7: Record**

No commit: `~/.config/quickshell` is not a git repository. Report the lint
output, the reload evidence, and the visual result.

## Execution record (2026-12-02)

- Qt 6 lint: `/usr/lib/qt6/bin/qmllint StatusbarApp/WorkspacesModule.qml` → exit
  0; 77 output lines (15 pre-existing `Unqualified access` warnings), byte-count
  identical before and after.
- Reload: `qs log` theme marker 108 → 109; log lines 776 → 781; the new lines
  contain no `error` and no `WorkspacesModule.qml` (pre-existing
  `StatusbarWindow.qml[629]` TypeErrors repeat, unrelated).
- Live labels (grim crops of the layer surfaces): HDMI-A-2 showed
  `2:search  3:notes  4:chat  5:mail  F1:others`; DP-1 showed `F2:terminals`.
- Main DP-2 bar: initially covered by a true-fullscreen game
  (`steam_app_1808500`, fullscreen 2, workspace 9), which hides the bar by
  design. The user then confirmed the live main bar after leaving fullscreen:
  the prefixed labels render.
- Fallback intact: `return wsRoot.workspaceNames[id] || ("" + id)`.
- No commit (not a git repo).
