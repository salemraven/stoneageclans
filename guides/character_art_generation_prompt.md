# Character art — prompts for tests & AI generation

Use these when asking a **Cloud Agent**, **Cursor Composer**, or an **image model** to compose characters or make new layered parts. They match shipped rigs in `layered_blank_1.tres` and limits in `bible/genetics.md`.

**Style anchor files (attach as reference):**

- `assets/character_cards/head1.png`
- `assets/character_cards/body1.png`
- `assets/character_cards/hair/01hair.png` (or any hair from `hair/`)
- `assets/characters/Noses/gen_stocky.png` (gray mask; tinted in-engine — do **not** bake skin into nose PNG)
- `assets/characters/Brow/brow4.png`
- `assets/character_cards/clothing/hide.png` (optional)

---

## Prompt A — In-game / tuner composition test (recommended first)

Copy everything inside the block when you want **four distinct heads** using **one head PNG** and real layer stacking.

**Run in repo:** `godot --path . --headless --script res://tools/render_four_profile_preview.gd`  
Output: `four_head_profile_preview.png` (heads only — body hidden).

```text
Stone Age Clans — four head composition test

CONTEXT
- Godot 4 layered mannequin: head1 only on screen (body hidden). NOT four different head PNG files.
- Four builds = head_scale (x,y) on HeadPivot (preview stand-in until head genes ship).
- East-facing 3/4 pawn style: thick dark brown outlines, light gray cel-shading (shadow on left), RimWorld readability at ~56px pawn height, nearest filtering.
- Motion/attach: res://assets/character_cards/layered_blank_1.tres

GOAL
Show four visually distinct cavemen side by side (screenshot from Limb Tuner or Main eval spawn). Same skull/body art; difference = genetics presets + hair_id + nose art.

DO NOT
- Resize head1.png (307×350) or change pivot layout unless a nose fails alignment and we only adjust nose_local_px once.
- Draw custom eye PNGs — eyes are procedural ovals + pupils only.
- Bake one PNG per person for this test — use live layers.

FOUR CHARACTERS — exact presets

| # | Label | head_scale (x,y) | skin | hair_id file | hair_tone | nose PNG | brow | eye_scale_mul | eye_aspect | pupil |
|---|-------|------------------|------|--------------|-----------|----------|------|---------------|------------|-------|
| 1 | Stocky skull | (1.12, 0.90) | mid | 01hair | DarkBrown | gen_stocky.png (AI gray) | brow4 | 0.88 | 1.06 | brown warm |
| 2 | Tall skull | (0.92, 1.14) | light | 07hair | Black | gen_lanky.png | brow8 | 1.12 | 0.94 | amber warm |
| 3 | Wide skull | (1.18, 1.02) | dark | 12hair | Auburn | gen_wide.png | brow4 | 1.00 | 1.08 | blue cool |
| 4 | Narrow skull | (0.86, 1.06) | mid-dark | 04hair | Gray | gen_narrow.png | brow12 | 0.85 | 0.92 | green cool |

Limits (hard):
- head_scale each axis: ~0.85–1.18 (preview); shipped body_scale remains separate
- eye_scale_mul: 0.85–1.15
- eye_aspect: 0.92–1.08
- nose placement: nose_local_px (51.63, -147.61) — x midway between eyes; nose_scale_mul 0.45 (line width uses NOSE_DRAW_SIZE_MUL 3.5)
- brow placement: brow_local_px (17.13, -173.5), brow_scale_mul 0.9

AI NOSES (all four — do not use shipped nose1–14 in this test)
- **Grayscale only** (~#aaa), transparent PNG, nostrils as darker gray in the mask.
- In-game: `nose_sprite.modulate = skin_modulate` (same as head).
- Import: `tools/import_ai_gray_noses.gd` strips backdrop and normalizes to luminance.

DELIVERABLES
1. Screenshot: all four east-facing, same zoom, neutral background.
2. Table of values actually applied (if any preset was tweaked, say why).
3. New nose PNGs + note if alignment needed a one-time offset tweak.

VERIFY
- Hair still lines up when flip_h (west-facing) on one character.
- Eyes obviously differ across four but none look broken at game zoom.
```

Tweak hair file numbers if `07hair`, `12hair`, etc. are missing locally — use `CharacterCardPartsRegistry.HAIR_STYLE_COUNT` and files under `assets/character_cards/hair/`.

---

## Prompt B — Image model only (2 new noses, no engine)

Use when you only want **nose assets**, not a Godot screenshot.

```text
Generate TWO transparent PNG nose overlays for a stone-age game character.

REFERENCE: Attach nose2.png and head1.png.

STYLE (must match reference)
- 3/4 view facing right; same soft vector/cel look as nose2
- Base fill light gray #e8e8ec; one soft shadow under tip; tiny dark nostril slits
- Nose matches `guides/nose_line_reference.png` (thin tapered strokes, darker gray × skin), not a filled shape; no black outline
- Transparent background, no crop trim

TECHNICAL
- Canvas: roughly 80×80 to 120×120 px effective art (similar visual size to nose2 in preview)
- Two clearly different silhouettes: one shorter/wider bulb, one longer/hookier bridge — still primitive/hominid, not modern

OUTPUT
- nose_variant_a.png and nose_variant_b.png
- Do NOT include eyes, brows, or full face — nose only
```

After export, rename to `nose15.png` / `nose16.png` and drop in `assets/characters/Noses/`.

---

## Prompt C — Contact sheet (portfolio / style check)

One image, **not** a substitute for Prompt A rig test.

```text
2×2 contact sheet, four stone-age caveman busts, consistent art style.

REFERENCE: head1.png, body1.png (upper torso), 01hair.png, hide.png, nose2.png.

STYLE
- 3/4 view facing right on all four panels
- Thick dark brown outlines, gray body/head, cel shadow on left
- RimWorld-like readability, not pixel-crunchy 8-bit

EACH PANEL different
1. Stocky torso (wide), dark skin tint, short black hair, small eyes, wide nose
2. Tall narrow torso, light skin, long silver hair (like 01hair), large rounder eyes, small nose
3. Average build, medium skin, red/auburn messy hair, amber eyes, strong brow
4. Wide build, deep skin tone, gray hair, narrow eyes, prominent nose

Eyes: simple white ovals + colored pupils only (no anime shine). No legs. No weapons.
Label corners A/B/C/D optional.

Do not change head silhouette between panels — same head shape, only tints/layers/scales differ.
```

---

## Prompt D — Single new hair style (500×700)

```text
Hair layer PNG for Stone Age Clans layered pawn.

REFERENCE: 01hair.png + head1.png on HEAD GUIDE.

CANVAS: exactly 500×700 px, transparent, do NOT trim edges on export.

PLACEMENT
- Align head1 guide to same position as template: head top-left at (96.5, 310) in the 500×700 doc (see guides/character_layers.md).

STYLE
- Grayscale only (white highlights, mid gray body, dark gray roots) for in-game tint
- Dark brown outline on hair masses; 3/4 facing right
- Shoulder-length or wild stone-age cut; no modern salon look

OUTPUT: one PNG named like 19hair.png for assets/character_cards/hair/
```

---

## Quick checklist before you send any prompt

- [ ] Attached **head1** + **body1** (+ **nose2** if generating noses)
- [ ] Said **east / 3/4 facing right** explicitly
- [ ] Said **one head shape** vs **four profiles** if you mean genetics test
- [ ] Eye limits copied if eyes are procedural
- [ ] Said **grayscale** for hair/cloth meant to be tinted in game

**See also:** `guides/character_layers.md`, `bible/genetics.md` § Face genes, `guides/animation_tuner.md` (east mirror rules).