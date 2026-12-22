# Writable Free Space Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make all three disk lines report `df`'s actually-writable free space instead of total-minus-used, while keeping the labels, colors, order, and parenthetical used-%.

**Architecture:** The Linux SSD line is already a `command` module; change its `df` columns from `source,used,size` to `avail,used,size` and its awk to sum `avail` for the free number. The Win SSD and HDD lines are `disk` modules with no avail placeholder in fastfetch, so convert each to a `command` module running the same `df`/`awk` pattern on its mount. All three print `unavailable` if the mount is gone.

**Tech Stack:** fastfetch 2.71.0 JSONC config, `df -B1 --output=avail,used,size`, awk.

**Spec:** `/home/narol/.config/fastfetch/docs/superpowers/specs/2026-11-23-writable-free-only-design.md`

## Global Constraints

- Only edit `/home/narol/.config/fastfetch/config.jsonc`.
- Expected live values: Linux SSD ~282.37 GiB (38%), Win SSD ~78.06 GiB (83%), HDD ~51.38 GiB (89%).
- Keys remain `󰋊 Linux SSD`, `󰋊 Win SSD`, `󰋊 HDD`; keyColor remains `#71b7ff`; module order unchanged.
- Keep the used-% calculation from `used/size`; use `%d` on the Linux command (unchanged) and `%.0f` on the two converted commands (preserves 83% and 89%).
- Do not touch variant configs or existing backups; create `config.jsonc.2026-11-23-writable.bak`.
- No git repo: no commit step.

## Review Focus

- **Reserved blocks still counted** — assert the rendered numbers are 282.37 / 78.06 / 51.38, not 285.93 / 78.06 / 51.38; Task 1 Step 5.
- **Unmounted Windows/HDD partition** — assert each new command prints `unavailable` when its mount is missing; Task 1 Step 3.
- **Percentage semantics drift** — assert rendered parentheses read 38% / 83% / 89%; Task 1 Step 5.
- **JSONC broken by escaping** — `python -m json.tool` must pass; Task 1 Step 4.
- **Other files changed** — diff must show only the active config, and variants must still be original; Task 1 Step 6.

---

### Task 1: Switch free-space source to `avail`

**Files:**
- Modify: `/home/narol/.config/fastfetch/config.jsonc` (modules at lines ~88-107)
- Create: `/home/narol/.config/fastfetch/config.jsonc.2026-11-23-writable.bak`

**Interfaces:**
- Consumes: current three disk-related modules and their keys.
- Produces: three `command` modules whose `text` prints `free %.2f GiB (...%)` from `df --output=avail,used,size`.

- [ ] **Step 1: Back up the current active config**

```bash
cp -p ~/.config/fastfetch/config.jsonc ~/.config/fastfetch/config.jsonc.2026-11-23-writable.bak
cmp ~/.config/fastfetch/config.jsonc ~/.config/fastfetch/config.jsonc.2026-11-23-writable.bak
```

Expected: backup identical to live config.

- [ ] **Step 2: Write and run the failing test (RED)**

```bash
python - <<'PY'
import json
p = '/home/narol/.config/fastfetch/config.jsonc'
cfg = json.load(open(p, encoding='utf-8'))
disk = [m for m in cfg['modules'] if m.get('key', '').startswith('󰋊')]
assert len(disk) == 3
assert all(m['type'] == 'command' for m in disk), [m['type'] for m in disk]
assert all('--output=avail,used,size' in m['text'] and 'unavailable' in m['text'] for m in disk)
print('PASS')
PY
```

Expected: FAIL with `AssertionError: ['command', 'disk', 'disk']`.

- [ ] **Step 3: Apply the three module edits**

In `/home/narol/.config/fastfetch/config.jsonc`:

1. Linux SSD module — replace only its `"text"` value with:

```
df -B1 --output=avail,used,size / /boot /run/media/narol/shared_across_os 2>/dev/null | awk 'NR>1 {a+=$1; u+=$2; t+=$3} END {if (t==0) printf \"unavailable\"; else printf \"free %.2f GiB (%d%%)\", a/1024/1024/1024, u/t*100}'
```

2. Win SSD module — replace the whole object with:

```json
{
    "key": "󰋊 Win SSD",
    "keyColor": "#71b7ff",
    "text": "df -B1 --output=avail,used,size /run/media/narol/system 2>/dev/null | awk 'NR>1 {a+=$1; u+=$2; t+=$3} END {if (t==0) printf \"unavailable\"; else printf \"free %.2f GiB (%.0f%%)\", a/1024/1024/1024, u/t*100}'",
    "type": "command"
}
```

3. HDD module — replace the whole object with the same shape, mount `/run/media/narol/HDD` and key `󰋊 HDD`.

Mount-missing check for each converted command (replace the mount path accordingly):

```bash
df -B1 --output=avail,used,size /path/does/not/exist 2>/dev/null | awk 'NR>1 {a+=$1; u+=$2; t+=$3} END {if (t==0) printf "unavailable"; else printf "free %.2f GiB (%.0f%%)", a/1024/1024/1024, u/t*100}'
```

Expected: `unavailable` for each.

- [ ] **Step 4: Validate JSON and rerun the test (GREEN)**

```bash
python -m json.tool ~/.config/fastfetch/config.jsonc > /dev/null && echo JSON_OK
```

Then rerun the Step 2 test. Expected: `JSON_OK` and `PASS`.

- [ ] **Step 5: Render and check values, labels, and alignment**

```bash
fastfetch 2>&1 | grep -a -E '󰋊|free [0-9]' | cat -v
```

Expected: `Linux SSD` shows ~282.37 GiB (38%), `Win SSD` ~78.06 GiB (83%), `HDD` ~51.38 GiB (89%); no 285.x GiB remains; every value preceded by the same `^[[37G`.

- [ ] **Step 6: Confirm diff scope and variants**

```bash
diff -u ~/.config/fastfetch/config.jsonc.2026-11-23-writable.bak ~/.config/fastfetch/config.jsonc
grep -n '"key": "󰋊' ~/.config/fastfetch/config.gif.jsonc ~/.config/fastfetch/config.ml.jsonc
```

Expected: diff limited to the three module bodies; variants still show `󰋊 1/2/3`.
