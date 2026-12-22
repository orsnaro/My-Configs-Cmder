# Free Format and Shared Partition Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Change all disk lines to `<number> GiB free`, make `LIN` root-only, and add a clearly tagged `SHR` partition line between `WIN` and `HDD`.

**Architecture:** Four `command` modules using `df -B1 --output=avail` on one mount each. LIN drops `/boot` and the shared NTFS mount; WIN and HDD keep their mounts; a new SHR module reads the shared NTFS mount and appends `(partition)` to its output. Keys stay `LIN`, `SHR`, `WIN`, `HDD` so the fixed value column still works at `display.key.width: 7`.

**Tech Stack:** fastfetch 2.71.0 JSONC config, `df -B1 --output=avail`, awk, screen-level ANSI-cursor test.

**Spec:** `/home/narol/.config/fastfetch/docs/superpowers/specs/2026-11-23-free-format-and-shared-partition-design.md`

## Global Constraints

- Only edit `/home/narol/.config/fastfetch/config.jsonc`.
- Expected live output: `LIN 200.08 GiB free`, `WIN 78.06 GiB free`, `SHR 79.07 GiB free (partition)`, `HDD 51.38 GiB free`.
- Order: LIN, WIN, SHR, HDD. No percentage anywhere on these lines.
- Keys remain three characters after the icon; `display.key.width` stays 7.
- No `/boot` line. No edits to variant configs or existing backups.
- No git repo: no commit step.

## Review Focus

- **Labels painted over again** — screen-level test must show all four keys; Task 1 Step 5.
- **LIN still includes NTFS or /boot** — assert LIN command references only `/` and renders ~200.08, not 282.x; Task 1 Steps 4-5.
- **SHR mistaken for a physical drive** — assert `(partition)` present on the SHR line only; Task 1 Step 5.
- **Wrong SHR placement** — assert rendered disk-line order is LIN, WIN, SHR, HDD; Task 1 Step 5.
- **JSONC or mount-missing breakage** — json.tool and `unavailable` fallback; Task 1 Steps 4 and 6.

---

### Task 1: Reformat and split the disk lines

**Files:**
- Modify: `/home/narol/.config/fastfetch/config.jsonc` (disk modules, lines ~88-110)
- Create: `/home/narol/.config/fastfetch/config.jsonc.2026-11-23-free-format.bak`

**Interfaces:**
- Consumes: current `LIN`, `WIN`, `HDD` command modules.
- Produces: four command modules (`LIN`, `WIN`, `SHR`, `HDD`) in that order.

- [ ] **Step 1: Back up the active config**

```bash
cp -p ~/.config/fastfetch/config.jsonc ~/.config/fastfetch/config.jsonc.2026-11-23-free-format.bak
cmp ~/.config/fastfetch/config.jsonc ~/.config/fastfetch/config.jsonc.2026-11-23-free-format.bak
```

Expected: backup identical to live config.

- [ ] **Step 2: Write and run the failing screen-level test (RED)**

Create `/tmp/opencode/test_free_format.py`. It must:
1. Read the config as JSON.
2. Run `fastfetch -c <config>` and simulate `\x1b[<n>G` cursor moves to reconstruct what the terminal draws (overwritten characters replaced).
3. Assert the four disk keys in rendered order are `LIN`, `WIN`, `SHR`, `HDD`.
4. Assert rendered values are `200.08 GiB free`, `78.06 GiB free`, `79.07 GiB free (partition)`, `51.38 GiB free`.
5. Assert the LIN module's `text` contains `/run/media/narol` zero times and contains `--output=avail / ` once.

```bash
python /tmp/opencode/test_free_format.py
```

Expected: FAIL (only three disk keys; old format text).

- [ ] **Step 3: Apply the module edits**

Set each module's `text` to the following (JSON-escaped `\"` for the awk printf quotes):

LIN key `󰋊 LIN`:
```
df -B1 --output=avail / 2>/dev/null | awk 'NR>1 {a=$1} END {if (NR<2) printf \"unavailable\"; else printf \"%.2f GiB free\", a/1024/1024/1024}'
```

WIN key `󰋊 WIN`:
```
df -B1 --output=avail /run/media/narol/system 2>/dev/null | awk 'NR>1 {a=$1} END {if (NR<2) printf \"unavailable\"; else printf \"%.2f GiB free\", a/1024/1024/1024}'
```

Insert a new module immediately after WIN, before HDD:
```json
{
    "key": "󰋊 SHR",
    "keyColor": "#71b7ff",
    "text": "df -B1 --output=avail /run/media/narol/shared_across_os 2>/dev/null | awk 'NR>1 {a=$1} END {if (NR<2) printf \"unavailable\"; else printf \"%.2f GiB free (partition)\", a/1024/1024/1024}'",
    "type": "command"
}
```

HDD key `󰋊 HDD`:
```
df -B1 --output=avail /run/media/narol/HDD 2>/dev/null | awk 'NR>1 {a=$1} END {if (NR<2) printf \"unavailable\"; else printf \"%.2f GiB free\", a/1024/1024/1024}'
```

Do not change keys, keyColor, or module type.

- [ ] **Step 4: Validate JSON and rerun the test (GREEN)**

```bash
python -m json.tool ~/.config/fastfetch/config.jsonc > /dev/null && echo JSON_OK
python /tmp/opencode/test_free_format.py
```

Expected: `JSON_OK` and `PASS`.

- [ ] **Step 5: Confirm the rendered screen**

```bash
fastfetch 2>&1 | cat -v
```

Expected: four disk lines in order LIN, WIN, SHR, HDD with the exact values from Global Constraints, no `(38%)`-style percentages, and all key labels visible on screen.

- [ ] **Step 6: Confirm mount-missing fallback and diff scope**

```bash
df -B1 --output=avail /no/such/mount 2>/dev/null | awk 'NR>1 {a=$1} END {if (NR<2) printf "unavailable"; else printf "%.2f GiB free", a/1024/1024/1024}'
diff -u ~/.config/fastfetch/config.jsonc.2026-11-23-free-format.bak ~/.config/fastfetch/config.jsonc
grep -n '"key": "󰋊' ~/.config/fastfetch/config.gif.jsonc ~/.config/fastfetch/config.ml.jsonc
```

Expected: `unavailable`; diff limited to the three existing module bodies plus one inserted SHR object; variants still `󰋊 1/2/3`.
