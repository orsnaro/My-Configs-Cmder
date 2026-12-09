# Workspace shortcut prefixes in the Quickshell bars: approved design

## Intent

Every workspace button in all three Quickshell bars (the main center bar and the
two slim side bars) should show its ALT shortcut before its name, so the bar
itself teaches the key. Examples the user gave: `2:search`, `3:notes`,
`F1:others`. Workspace 1 keeps the plain label `main` — the user chose no prefix
for it.

## Current state

- `StatusbarApp/WorkspacesModule.qml:16-22` holds the only workspace name map
  and `workspaceName(id)` renders it at line 188. Active-workspace logic and
  clicks use numeric ids, never the label.
- The main bar instantiates this module (`StatusbarWindow.qml:391`); each slim
  bar does too (`SlimBarWindow.qml:172`). One shared component, so one edit
  covers all three bars.
- The shortcut keys live beside the names in `~/.config/hypr/custom.lua:9-19`;
  the QML comment already requires that layout to match.

## Decision

Use one combined display map (user's pick):

| id | key   | label          |
| -- | ----- | -------------- |
| 1  | grave | `main`         |
| 2  | 1     | `1:work`       |
| 3  | 2     | `2:search`     |
| 4  | 3     | `3:notes`      |
| 5  | 4     | `4:chat`       |
| 6  | 5     | `5:mail`       |
| 7  | F2    | `F2:terminals` |
| 8  | F1    | `F1:others`    |
| 9  | F3    | `F3:gaming`    |

Existing names stay verbatim (so the plural `others` becomes `F1:others`).
Workspaces above 9 keep today's fallback: the bare numeric id. The map is
display-only; no logic parses it.

## Non-goals

- No keybind changes in `custom.lua`.
- No workspace renames and no new config keys or files.
- No per-bar label variants; all three bars share this map.
- No change to activation, filtering, or auto-hide behavior.

## Cost and risk

Two changed lines in one QML file. Drift risk between `custom.lua` and this map
already exists and is called out in both files' comments; the combined map keeps
that single place.

## Verification

- `/usr/lib/qt6/bin/qmllint StatusbarApp/WorkspacesModule.qml` (the Qt 6 binary;
  `/usr/bin/qmllint` is Qt 5's and exits 255 silently on Qt 6 files).
- Grep that `workspaceName` is only used for the label, so no behavior depends
  on the new prefix.
- Save and confirm Quickshell reloads without QML errors, then visually check
  the main bar and both slim bars show the prefixed labels.
