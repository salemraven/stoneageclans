# Nose bleed — one check

Left-side junk on a face nose is almost always **the wrong slice box** on `guides/nose_line_reference.png`.

```bash
bash tools/check_noses.sh
godot --path . --headless -s res://tools/export_nose_bounding_sheet.gd
```

**See the numbers (Mac):** open **`Tests/logs/nose_bounding_sheet.png`** in Preview (or double-click in Cursor’s file tree). Zoom in — each nose has a **cream/yellow badge** with **1–16**; **big 1 / 2 / 3** on the left = section (family / liked board / procedural). Text index: `Tests/logs/nose_bounding_sheet_ids.txt`.

Optional custom path: `--out /path/to/nose_bounding_sheet.png`

- **PASS** → open `Tests/logs/nose_check/`  
  - `crop_colN.png` — raw ink in each box (should be one nose only)  
  - `ref_vs_sampled.png` — top row = crop, bottom = what the game draws  
- **FAIL** → fix `_REF_CROP_RECTS` in `scripts/characters/procedural_nose.gd` for that column (no overlap with the next nose), run again.
- Lines with **`TIP_CLIP`** — tip ink too close to texture edge or lost in prune; check `tex_tip_r` (want ≥ 6).

Do not share face previews until this passes.