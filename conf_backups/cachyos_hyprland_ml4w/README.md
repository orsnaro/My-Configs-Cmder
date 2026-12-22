# CachyOS Hyprland ML4W configs — backup 2026-10-06, refreshed 2026-12-22

Base: CachyOS + ML4W dotfiles stable 2.16 + kitty 0.49.2 Repo:
https://github.com/orsnaro/My-Configs-Cmder.git, folder `cachyos_hyprland_ml4w/`

Source live paths are symlinks:
`~/.config/hypr|kitty|waybar|quickshell|rofi|swaync` ->
`~/.mydotfiles/com.ml4w.dotfiles.stable/.config/...`

Layout here mirrors $HOME:

- `dotfiles/.config/...` (hypr, kitty, quickshell, sherlock, systemd/user,
  waybar, rofi, swaync, ml4w, ml4w-dock, ml4w-statusbar, fastfetch, fish,
  matugen, walker, elephant, ohmyposh, allowlisted GTK 3/4, gcal helpers/tests,
  reviewed glaze-mail config)
- `local/.local/bin/...` (hypr-_, glaze-_, qs-lazy-toggle, albion-data-*,
  sherlock-launch, nightmode-schedule, ai-quota-collect, rofi-trial;
  cemu-mousepad.py excluded)
- `local/.local/share/...` (ml4w-dock QML source, quickshell-overview,
  ml4w-dotfiles-settings, sherlock-integration source, applications entries)
- `local/.local/src/...` (reviewed glaze-mail/preview source)

Excluded: `ml4w/wallpapers/` (209M), backup leftovers (`*.bak*`, `*-bak`,
`backup-*/`), bulky `*.gif` assets, Python caches, `.git/`, `.github/`, private
`.superpowers/`/`.opencode/` scratch, virtual environments, `node_modules/`,
`.env*`, OAuth credentials/tokens, `fish_variables`, and
`kitty/patches/backup-*/` full copies.

Kitty source patch: `dotfiles/.config/kitty/patches/*.diff` +
`apply-native-patch.sh`, requires sudo, version-pinned 0.49.2. See
`KITTY_PATCH_STATE.txt`.

Dock QML (`local/.local/share/ml4w-dock/`) + quickshell QML are user-space
source (plain copy, no sudo). Only kitty needs sudo re-patch.

Matugen regen (do not fight): `hypr/colors.conf`, `hypr/colors.lua`,
`kitty/colors-matugen.conf`, `ml4w-dock/colors.json`.

Restore: `./RESTORE.sh [--dry-run]` — merges without deleting unrelated
destination files, preserves copied permissions, rebases Sherlock/mail home
paths, builds the Rofi plugin and prompts for the optional Kitty sudo patch; it
prints the reload/relogin instruction and does not reload the desktop
automatically. Re-backup: `./BACKUP.sh` — refreshes the allowlisted snapshot and
manifest; missing optional directories are skipped and exclusions protect
existing excluded snapshot files (review/remove old excluded artifacts
explicitly).

### Dock update — 2026-10-12

- Dolphin is pinned before Brave.
- Hold a pinned icon with the left mouse button for ~0.25 s, drag horizontally
  onto another pinned icon, and release to persist its order. Dropping outside
  the pinned icons cancels; running-only apps are unchanged.
- No new polling, recurring timers or processes. Controlled post-use comparisons
  measured +256–580 KiB private memory and zero sampled idle CPU ticks.
- Source, isolated Qt gesture tests and validation report are backed up under
  `local/.local/share/ml4w-dock/`. See its
  `docs/superpowers/reports/2026-10-12-dock-reorder.md` for test/resource
  details and the pre-existing Quickshell/Qt version warning.

### QS / Sherlock / night-mode refresh — 2026-12-09

- Refreshed from live: `quickshell` (including the workspace-shortcut plan docs
  and `StatusbarApp/WorkspacesModule.qml`), `hypr`, `sherlock`, `ml4w/scripts`,
  `ml4w/settings`.
- New since the last backup: `dotfiles/.config/sherlock/` (Night Mode command
  entry), `dotfiles/.config/systemd/user/sherlock.service` +
  `nightmode-schedule.service` + `.timer`, and
  `local/.local/bin/sherlock-launch` + `nightmode-schedule`.
- `BACKUP.sh` now copies the Sherlock config, those unit files and the two
  launcher scripts; `RESTORE.sh` now restores `~/.config/sherlock` and
  `~/.config/systemd/user` as well.
- Night-mode schedule: declarative systemd timer at 19:00/19:30 and 07:00/07:30
  (`Persistent=true`, `OnStartupSec=30s`, `KillMode=process`). The script
  applies absolute states, reads `~/.local/share/pleamar/vitreus/night.json`
  without writing it, and is inert unless
  `~/.config/ml4w/settings/desktop-stack` reads `quickshell`. Manual
  `nightmode-schedule toggle|on|off` is independent of the schedule.
- Sherlock Night Mode entry: alias `all` (the app-launcher submenu; the loader
  drops entries whose alias does not match the active submenu), command tile
  "Toggle Night Mode", icon `cs-nightlight`, `home: "Search"`. Search `night`,
  `night mode`, `toggle`, `blue light`, `warm`, or `tint`.
- After restoring, run `systemctl --user daemon-reload` and enable the timer
  explicitly: `systemctl --user enable --now nightmode-schedule.timer`.
  `RESTORE.sh` still only copies files; it does not start services or timers.

### QS quota pill / status bar refresh — 2026-12-22

- Refreshed from live since 2026-12-09: `quickshell` (including the AI-quota
  files, updated statusbar layout, tests and the Volume slider design spec),
  `ml4w-statusbar`, plus the current Hyprland, SwayNC, Walker, GTK, Oh My Posh,
  Fish, Fastfetch, mail and Sherlock helper snapshots.
- AI quota tracker: `QuotaState.qml`, `QuotaPanel.qml`, `QuotaPill.qml`,
  `QuotaGroupModule.qml`, `QuotaFormat.js`, `QuotaRefreshMark.qml` and their
  tests are backed up under `dotfiles/.config/quickshell/StatusbarApp/`.
  `BACKUP.sh` also saves `local/.local/bin/ai-quota-collect`, the collector that
  writes `~/.cache/ai-quota.json`. The cache and
  `~/.local/state/ai-quota-prefs.json` are runtime state and are not backed up.
- Quota pill clicks: left toggles the quota popup; right forces a guarded
  refresh (30 s debounce, spinner shown on the bar pill while the collector
  runs); middle toggles the bar pill window between 5-hour and Weekly. The pill
  shows a small `5h`/`Weekly` badge; the popup still has the `Pill: 5h` /
  `Pill: Weekly` switch.
- Status bar layout: live `ml4w-statusbar/config.json` no longer places the ML4W
  logo or power-profile icon; system-tray→keyboard spacing matches keyboard→mic,
  the center weather/clock/pomo/bell gaps are equalized to 14 px, and the clock
  stays horizontally centered.
- `BACKUP.sh` / `RESTORE.sh` again carry the fuller allowlisted snapshot
  behaviour the tests expect: private-state exclusions, optional directories,
  gcal/GTK allowlists, Sherlock/mail path rebasing, night-mode units, the AI
  quota collector, and restoring `~/.config/systemd/user` as a tree.

## Caveats

### Rofi launcher — permanent Hyprland selection, 2026-10-31

- Bare **Super**: app search and inline arithmetic (`2+2` → `4`; Enter copies).
  **Super+R** runs commands, **Super+.** opens the 6×6 emoji grid, and
  **Super+V** opens clipboard history with image previews. Repeat a shortcut to
  close that menu; Escape or clicking the transparent area outside also cancels.
- Emoji uses contiguous keyword matching (`heart` no longer matches scattered
  letters in unrelated descriptions). Other menus retain fuzzy abbreviations.
  Search results use fzf relevance ranking; empty clipboard searches keep
  recency.
- The executable retains its compatible name `~/.local/bin/rofi-trial`; this is
  no longer session-only. The QS coordinator in `tools/desktop_stack.py` starts
  neither Walker/Elephant nor a resident Rofi process. KDE configuration is
  untouched.
- The ML4W clipboard button forwards to the same preview/toggle helper. Visual
  theme presets preserve the selected launcher rather than resetting it to
  Walker.
- Runtime packages on CachyOS/Arch: `rofi`, `rofi-calc`, `rofimoji`,
  `libqalculate`, `wl-clipboard`, `cliphist`, `fd`, and an installed `xdg-open`
  provider. Plugin build: `gcc`, `pkgconf`, `glib2`, `cairo`, `pango`,
  `libqalculate`, and Rofi development headers. This payload was tested with
  Rofi 2.0.0 and Qalculate 5.13.2.
- `BACKUP.sh` includes launcher helpers/source and the guarded GTK listener.
  `RESTORE.sh --dry-run` never builds or launches anything; actual restore
  builds `smart.so` against the installed Rofi/Qalculate ABI and fails visibly
  on build errors. No compiled plugin or clipboard database/history is published
  in this backup.
- Restore ML4W files first. For the existing QS/Pleamar setup, then run
  repository-root `python3 tools/install_desktop_stack.py --dry-run`, followed
  by `--apply`, to install coordinator/switch links and mode guards. Keep the
  repository at that path afterward. `tools/switch-to-qs.sh` checks Rofi assets
  before stopping the current stack.

Original full-stack **PSS** baseline (MiB), retained without remeasurement:

| View      | Walker/Elephant | Original Rofi trial |
| --------- | --------------: | ------------------: |
| Closed    |          214.74 |                0.22 |
| Apps      |          257.22 |               29.93 |
| Emoji     |          262.96 |               46.07 |
| Clipboard |          255.37 |               30.93 |

These are original measurements, **not a benchmark of the later smart-search
plugin/full-monitor theme**. Raw samples and recovery data remain at
`~/.local/state/launcher-trial/20261031T133150+0200/` on the original machine;
`followup/` records subsequent fixes and safe recovery checkpoints.

- Restore targets `$HOME` only (no alternate target dir); base required:
  CachyOS + ML4W dotfiles stable 2.16.
- `hypr/monitors.conf` + `custom.lua` workspaces hardcode a 3-monitor layout
  (DP-2/HDMI-A-2/DP-1) — adjust for single-display machines.
- Matugen overwrites `hypr/colors.*`, `kitty/colors-matugen.conf`,
  `ml4w-dock/colors.json` on theme change; these copies are a snapshot.
- `kitty/patches/ors-*-tabs-before-no-neighbors.diff` is a superseded
  single-hunk iteration, kept for reference; the applier uses `tabs.diff` +
  `utils.diff` only.
- Excluded on purpose: game/tool binaries (`albiondata-client`, `fetch`,
  `obsidian*`), `cemu-mousepad.py`, `*.bak` leftovers.
