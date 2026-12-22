# Short disk names in fastfetch — design (small change)

## Intent
The user wants each disk line in fastfetch to identify the drive with a short,
friendly name instead of the anonymous `1` / `2` / `3` suffixes, because "win"
and "linux" SSDs are referred to by OS rather than by device model or mount path.

## Goals
- `~/.config/fastfetch/config.jsonc` shows `󰋊 Linux SSD`, `󰋊 Win SSD`, `󰋊 HDD`.
- Free-space values, colors, module order, and all other modules stay byte-identical.
- Value column stays aligned.

## Non-goals / anti-goals
- No change to the alternate configs (`config.gif.jsonc`, `config.ml.jsonc`, backups).
- No device/model names (`nvme0n1`, `WDC WDS500G2B0C-00PXH0`) and no long mount paths.
- No change to how free space is computed.

## Constraints
- `display.key.width` is 3. A spike with full labels showed fastfetch emits an
  absolute cursor move (`ESC[37G`) before each value, so longer keys do **not**
  misalign the value column. Keys must still stay well under column 37.
- Editing a user config outside a git repo; keep a timestamped backup.

## Approaches considered
1. **Device names** (`nvme0n1`, `nvme1n1`, `sda`) in the key — exact and short,
   but technical and doesn't match how the user talks about the drives. Rejected.
2. **Friendly labels** (`Linux SSD`, `Win SSD`, `HDD`) in the key — chosen by the
   user; matches OS-level mental model and is still short.
3. **fastfetch `{name}` placeholder** — dynamic partition labels, but
   `shared_across_os` is long and line 1 is a `command` module (no placeholder).
   Rejected.

## Decision
Approach 2. Change only the three `"key"` strings of the disk modules in the
active config. Keep a backup at `config.jsonc.2026-11-23.bak`. Leave variant
configs untouched (call; easy to mirror later if wanted).

## Left to the builder
- Apply the three key edits.
- Verify with `fastfetch -c <config>` that labels render and values are aligned.
