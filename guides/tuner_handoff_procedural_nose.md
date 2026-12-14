# Limb Tuner handoff — procedural nose (Dec 2025)

**For:** Character / Limb Tuner agent  
**Branch:** `cursor/character-art-prompts-0ffc`  
**PR:** https://github.com/salemraven/stoneageclans/pull/33  

Owner is moving nose **placement and size** tuning to you. Code for **drawing** the nose is already in `main` path on that branch.

---

## What changed (do not redo)

1. **Noses are procedural** (like procedural eyes), not PNG samples.
   - `scripts/characters/procedural_nose.gd` — `>` chevron stroke (bridge + tip), presets per genome id `1`–`14`.
   - `nose_texture_path` (e.g. `res://assets/characters/Noses/nose5.png`) only **selects the preset id**; PNG pixels are ignored.

2. **Tint:** Texture stroke **RGB (0.48, 0.44, 0.40)** × `skin modulate` on the nose sprite (same as head). No black fill, no separate outline pass.

3. **Scale:** `_resolved_nose_scale()` in `scripts/tools/tuner_body_visual.gd` — width in **head1 texture pixels**:
   - `PartsRegistry.nose_target_width_on_head_px()` ÷ `ProceduralNose.TEX_W` (40) × layout `nose_scale_mul` (fine-tune, default **0.9** in `layered_blank_1.tres`).

4. **Placement (locked until you change):** `nose_local_px` **(19.81, -147.61)** on `HeadPivot`, east-facing; X mirrors when facing left.

5. **Four-head preview tool** (heads only, for screenshots):  
   `godot --path . --headless --script res://tools/render_four_profile_preview.gd`  
   Output: `/opt/cursor/artifacts/four_head_profile_preview.png` on cloud; path printed on stdout.

6. **Color debug card:**  
   `godot --path . --headless --script res://tools/export_nose_color_sample.gd` → `nose_color_sample.png`

7. **Regression:** `godot --path . --headless --script res://tools/test_nose_scale.gd`

---

## Your job in Limb Tuner

- **Move nose:** Orange **N** handle (`NoseHandle`) in eyes-edit mode — updates `nose_local_px` via `set_nose_from_global`.
- **Size nose:** **Nose size** slider reuses `WeaponSizeRow` in eyes-edit mode — calls `set_nose_scale_mul` (layout fine-tune, not absolute pixel width).
- **Pick preset:** Nose picker (← / →) cycles `nose_texture_path` / ids `1`–`14`.

After tuning, save layout / receipt as you normally do (`layered_blank_1.tres`, animation receipts, or director lock doc).

### Tuner quirk (known)

`limb_tuner_rig.nose_scale_mul()` reads **`TunerBodyVisual.nose_scale_mul()`**, which returns the **resolved** scale (~0.8–1.0), not just layout `0.9`. Slider may not show `0.9` literally. If confusing while tuning, fix by exposing `layout.nose_scale_mul` for the UI only (small follow-up).

---

## Preset shape tuning (optional)

Chevron geometry per id: `ProceduralNose._preset_for_art_id()` — `tip`, `top`, `bot`, `stroke`, `bulge`. Special cases for ids **3, 5, 9, 11** (wide / stocky / lanky / narrow). Adjust there if drag-position is right but silhouette is wrong.

Global width knob: `CharacterCardPartsRegistry.NOSE_WIDTH_ON_HEAD_RATIO` (currently ~**0.118** × head1 width 307).

---

## Docs not fully updated

- `bible/genetics.md` still describes `nose1.png`–`nose14.png` as art files; behavior is procedural on this branch until bible is locked with owner.
- `guides/character_layers.md` and `guides/character_art_generation_prompt.md` partially updated.

---

## Do not

- Re-enable AI JPEG PNG import / `auto_nose_scale_mul` bbox scaling for in-game draw (removed for procedural path).
- Delete shipped `nose1–14.png` (archive-first; ids still reference paths).
- Use SubViewport for four-head preview (headless hang).

---

## Pull on Mac

```bash
git fetch origin cursor/character-art-prompts-0ffc
git checkout cursor/character-art-prompts-0ffc   # or merge into your tuner branch
```

Open `stoneageclans.code-workspace` → Limb Tuner → eyes-edit / face layer mode for nose handle + size slider.