# Free-space format and shared partition — design (small change)

## Intent
The user finds `free 282.37 GiB (38%)` unclear and wants `[number] GiB free`. They also
want the NTFS `shared_across_os` partition visible as its own line, because it is a
partition on the Linux SSD rather than a whole physical drive, and it should be
excluded from `LIN` because it is not the same filesystem as the Linux root.

## Goals
- All disk lines print `<number> GiB free` with no percentage.
- `LIN` = writable free on `/` only (btrfs root, ~200.08 GiB). `/boot` (vfat) is excluded too, per user choice.
- New `SHR` line = writable free on `/run/media/narol/shared_across_os` (~79.07 GiB), tagged `(partition)` so it is not mistaken for a physical disk. It goes **after WIN and before HDD** (user's placement choice).
- `WIN` (~78.06 GiB) and `HDD` (~51.38 GiB) keep their meaning, format only.
- Labels stay short enough for the fixed value column: `LIN`, `SHR`, `WIN`, `HDD`.

## Non-goals / anti-goals
- No new line for `/boot`; it simply stops being counted.
- No change to non-disk modules, colors, key width (7), or ordering of the other lines.
- No edits to variant configs or existing backups.

## Constraints
- fastfetch's `disk` module has no avail placeholder and no custom partition tag, so
  all four lines stay `command` modules using `df -B1 --output=avail`.
- Values are drawn at a fixed column; keys must remain <= 3 characters after the icon
  (current `display.key.width` is 7). Validation must simulate the terminal's cursor
  move, not just read raw bytes.
- Mount-missing case must print `unavailable`.

## Approaches considered
1. **Four `command` lines with `avail` and a `(partition)` tag on SHR** — chosen;
   exact, live, keeps requested format, and makes the partition/physical distinction explicit.
2. **Keep three lines and mention the NTFS partition inside LIN's value** — rejected;
   user wants it excluded from LIN and shown separately.
3. **Use a `disk` module for SHR with `{name}` in the format** — rejected; no avail
   placeholder, so it would reintroduce the reserved-space number the user rejected.

## Decision
Approach 1. SHR line reads e.g. `79.07 GiB free (partition)`; the tag is my call to
meet the "clarify it is a partition" requirement without lengthening the key.
Take a fresh backup (`config.jsonc.2026-11-23-free-format.bak`) before editing.

## Left to the builder
- Apply the four command edits and insert the SHR module between WIN and HDD.
- Verify with a screen-level test (labels + values + partition tag), JSON parse, and diff scope.
