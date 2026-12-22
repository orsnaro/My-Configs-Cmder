# Disk Short Names Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the anonymous `󰋊 1` / `󰋊 2` / `󰋊 3` keys in the active fastfetch config with `󰋊 Linux SSD`, `󰋊 Win SSD`, `󰋊 HDD`.

**Architecture:** Three literal string edits to the `"key"` field of the three existing disk-related modules in `~/.config/fastfetch/config.jsonc`. Module types, folders, formats, command text, colors, and ordering are untouched. A timestamped backup is taken first; alternate configs are left alone.

**Tech Stack:** fastfetch 2.71.0, JSONC config, shell verification.

**Spec:** `/home/narol/.config/fastfetch/docs/superpowers/specs/2026-11-23-disk-short-names-design.md`

## Global Constraints

- Only edit `/home/narol/.config/fastfetch/config.jsonc`.
- Exact labels: `󰋊 Linux SSD`, `󰋊 Win SSD`, `󰋊 HDD` (disk icon + space + label).
- Do not change free-space computation, values, colors, module order, or other modules.
- Do not touch `config.gif.jsonc`, `config.ml.jsonc`, or any `.bak` file except creating the new backup.
- No git repo here: no commit step.

## Review Focus

- **Wrong config loaded** — verify by running plain `fastfetch` (no `-c`) and seeing the new labels; Task 1 Step 4.
- **Labels attached to the wrong drive** — verify `Linux SSD` shows ~286 GiB, `Win SSD` ~78 GiB, `HDD` ~51 GiB; Task 1 Step 4.
- **Value column misalignment from longer keys** — verify every value begins at the same column (`ESC[37G`); Task 1 Step 4.
- **JSONC syntax broken** — verify with `python -m json.tool`; Task 1 Step 3.
- **Variant configs accidentally changed** — verify their keys still read `󰋊 1/2/3`; Task 1 Step 5.

---

### Task 1: Relabel the three disk modules

**Files:**
- Modify: `/home/narol/.config/fastfetch/config.jsonc` (keys at lines 89, 97, 104)
- Create: `/home/narol/.config/fastfetch/config.jsonc.2026-11-23.bak`

**Interfaces:**
- Consumes: existing module keys `"󰋊 1"` (command module over `/`, `/boot`, shared partition), `"󰋊 2"` (disk module on `/run/media/narol/system`), `"󰋊 3"` (disk module on `/run/media/narol/HDD`).
- Produces: renamed keys only; all other JSON fields byte-identical.

- [ ] **Step 1: Back up the active config**

```bash
cp -p ~/.config/fastfetch/config.jsonc ~/.config/fastfetch/config.jsonc.2026-11-23.bak
cmp ~/.config/fastfetch/config.jsonc ~/.config/fastfetch/config.jsonc.2026-11-23.bak
```

Expected: backup exists and `cmp` reports no difference.

- [ ] **Step 2: Replace exactly the three key strings**

In `/home/narol/.config/fastfetch/config.jsonc`, make three targeted edits:

| Old | New |
| --- | --- |
| `"key": "󰋊 1"` | `"key": "󰋊 Linux SSD"` |
| `"key": "󰋊 2"` | `"key": "󰋊 Win SSD"` |
| `"key": "󰋊 3"` | `"key": "󰋊 HDD"` |

Do not edit any other line.

- [ ] **Step 3: Validate the JSONC still parses**

```bash
python -m json.tool ~/.config/fastfetch/config.jsonc > /dev/null && echo OK
```

Expected: `OK`.

- [ ] **Step 4: Render fastfetch and check labels, drive mapping, and alignment**

```bash
fastfetch 2>&1 | grep -a -E '󰋊|free [0-9]' | cat -v
```

Expected: three lines containing respectively `󰋊 Linux SSD` with ~286 GiB free, `󰋊 Win SSD` with ~78 GiB free, `󰋊 HDD` with ~51 GiB free. Each value is preceded by the same `^[[37G` cursor move, so the value column is unchanged.

- [ ] **Step 5: Confirm the diff is limited to three key lines and variants are untouched**

```bash
diff -u ~/.config/fastfetch/config.jsonc.2026-11-23.bak ~/.config/fastfetch/config.jsonc
grep -n '"key": "󰋊' ~/.config/fastfetch/config.gif.jsonc ~/.config/fastfetch/config.ml.jsonc
```

Expected: diff shows exactly three `-`/`+` key pairs and no other changes; both variant configs still show `󰋊 1`, `󰋊 2`, `󰋊 3`.
