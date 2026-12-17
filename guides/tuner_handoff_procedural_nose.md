# Limb Tuner handoff — procedural nose (Dec 2025)

**Branch:** `cursor/character-art-prompts-0ffc` · **PR:** https://github.com/salemraven/stoneageclans/pull/33  

## Open tuner for nose move + size (Mac)

```bash
bash tools/launch_tuner_mac.sh --nose-edit
```

- **Drag** orange **N** handle → `nose_local_px`
- **Nose size** slider → `nose_scale_mul` fine-tune (default **0.7**; slider shows that value, not resolved draw scale)
- **← →** → procedural preset for nose id `1`–`14` (`nose_texture_path`)
- **Copy** → clipboard receipt; **Save** also writes `layered_blank_1.tres` via `CharacterCardPartsRegistry.save_layout`

`--eyes-edit` is **brow** tuning only (not nose).

---

## Drawing (already implemented)

- `scripts/characters/procedural_nose.gd` — crops ink from `guides/nose_line_reference.png` (five fixed rects), white alpha mask, `tint_for_skin(skin)` on the sprite
- `TunerBodyVisual` — scale in head1 pixels: `nose_target_width_on_head_px` / `TEX_W` × fine-tune
- `scripts/characters/face_feature_overlap.gd` — runtime min gap between nose and mouth ink when gene scales grow; mouth nudge down then shared shrink (layout pins unchanged)

---

## Verify headless

```bash
godot --path . --headless --script res://tools/test_nose_scale.gd
godot --path . --headless --script res://tools/render_four_profile_preview.gd
```

---

## Pull

```bash
git pull origin cursor/character-art-prompts-0ffc
```