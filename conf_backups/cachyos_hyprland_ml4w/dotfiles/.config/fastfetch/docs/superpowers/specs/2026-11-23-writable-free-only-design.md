# Show only writable free space — design (small change)

## Intent
The user saw that fastfetch's free number (total minus used) includes filesystem-reserved
blocks and asked to show only space that is actually writable. Reason: the displayed
number should match what `df` reports as available to the user.

## Goals
- `Linux SSD` line shows the sum of `df --output=avail` for `/`, `/boot`, and the shared partition (~282.38 GiB).
- `Win SSD` and `HDD` lines show `df --output=avail` for their mounts (~78.06 GiB, ~51.38 GiB).
- Keys, colors, module order, and the parenthetical used-% stay as they are.

## Non-goals / anti-goals
- No change to the meaning of the percentage (still used % of total).
- No hardcoded sizes — values must stay live.
- No edits to `config.gif.jsonc`, `config.ml.jsonc`, or existing backups.

## Constraints
- fastfetch 2.71.0 `disk` module has no available/avail placeholder; `{size-free}` is
  total minus used, i.e. exactly the number being rejected. The two `disk` modules
  must become `command` modules using `df -B1 --output=avail`.
- `df` may fail when a removable/Windows partition is unmounted; emit `unavailable`
  rather than a divide-by-zero or stale value.
- `df -B1` returns integer bytes; divide by 1024^3 for GiB and print 2 decimals,
  matching the current look.

## Approaches considered
1. **`df --output=avail` via `command` modules** — chosen; exact, live, works for
   both btrfs and NTFS, and keeps the existing used-% by also summing used/size.
2. **Keep `disk` modules and only change `format`** — not possible; there is no
   avail placeholder in fastfetch's disk format.
3. **Hardcode the current numbers** — rejected; would go stale immediately.

## Decision
Approach 1. Keep the existing used-% calculation byte-for-byte; swap only the source
of the free number from `size - used` to `avail`. Take a fresh backup
(`config.jsonc.2026-11-23-writable.bak`) before editing.

## Left to the builder
- Apply the three module edits with a RED/GREEN key+value test.
- Verify live fastfetch output, JSON validity, and that only the active config changed.
