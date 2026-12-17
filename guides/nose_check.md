# Nose bleed — one check

Left-side junk on a face nose is almost always **the wrong slice box** on `guides/nose_line_reference.png`.

```bash
bash tools/check_noses.sh
godot --path . --headless -s res://tools/export_nose_bounding_sheet.gd
```

## Bounding sheet (locked)

**What:** one **4×4** of shipped art only — `assets/characters/noses_example/family_1.png` … `family_16.png`.  
**Red box:** tight grey stroke bounds + **≤5 px** pad (not full tile).  
**Labels:** cream badge **1–16** top-left of each cell (row-major).  
**Output:** `Tests/logs/nose_bounding_sheet.png` (+ `nose_bounding_sheet_ids.txt`).  
**Do not** add liked-board or procedural rows to this export without director OK.

**Liked board sheet 2** (20 noses, 5×4 on `guides/nose_liked_variations_2.png`):

```bash
godot --path . --headless -s res://tools/export_nose_bounding_sheet_liked2.gd
```

→ `Tests/logs/nose_bounding_sheet_liked2.png` (ids **1–20**).

Optional: `--out /path/to/nose_bounding_sheet.png`

- **PASS** → open `Tests/logs/nose_check/`  
  - `crop_colN.png` — raw ink in each box (should be one nose only)  
  - `ref_vs_sampled.png` — top row = crop, bottom = what the game draws  
- **FAIL** → fix `_REF_CROP_RECTS` in `scripts/characters/procedural_nose.gd` for that column (no overlap with the next nose), run again.
- Lines with **`TIP_CLIP`** — tip ink too close to texture edge or lost in prune; check `tex_tip_r` (want ≥ 6).

Do not share face previews until this passes.