# Nose examples — rules for more noses

**Locked Dec 2026** from the pick sheet, bake pass, and liked variation sheet. Follow these when adding or warping noses.

**Sources of truth**

- Pick sheet: `Tests/logs/nose_reference_pick.png` (examples **1–3** are the shipped families)
- **Liked variations (style lock):** `guides/nose_liked_variations.png` — 4×4 board (16)
- **Liked variations sheet 2:** `guides/nose_liked_variations_2.png` — 5×4 board (**20** noses; not all baked to `family_*` yet)
- **Liked variations sheet 3 (shipped in game):** `guides/nose_liked_variations_3.png` — 4×4 → `family_1`…`family_16`
- **Legacy line strip:** `guides/nose_line_reference.png` — old 5-across reference (fallback loader only)
- **Bounding debug (locked layout):** `tools/export_nose_bounding_sheet.gd` → `Tests/logs/nose_bounding_sheet.png` — **family masks only**, ids 1–16 (see `guides/nose_check.md`)
- Mid-weight strip (easy glance): `Tests/logs/nose_liked_midweight_row.png`
- Family masks: `assets/characters/noses_example/family_1.png` … `family_16.png` — **outline grey 144** (same as head/body strokes) + soft alpha
- Loader: `scripts/characters/procedural_nose.gd` (as-is — **no warp / no generate**)

Liked-sheet noses are **on** for layered faces (`GeneticsPhenotype.USE_PROCEDURAL_NOSE`). Skin tint = same `skin` modulate as the head (not a separate ink darken).

---

## What a nose is

Minimal **line** art, not a filled blob. Liked board and pick sheet agree on **three strokes**:

| Part | What it is |
|------|------------|
| **Bridge → tip → lower** | One main stroke: down the front, around the tip, tuck under |
| **Ala** | Short **C** / curve left of the tip (outer wing) |
| **Base dash** | Small horizontal / shallow curve at the bottom (septum / base) |

Gaps between strokes are intentional. Do **not** connect everything into one outline.

**Pick sheet 1–3** = shipped families (1 fullest → 3 leanest).  
**Liked board** = approved shape + weight range for new art (tips soft/rounded; ala + base always readable).

---

## Color (outline grey)

Head/body strokes use **RGB(144,144,144)**. Liked-sheet nose masks use that same grey + soft alpha. At draw time they get the **same skin modulate** as the head — so the nose outline matches the ear/jaw outline on every skin tone.

Do **not** bake pure black or pure white strokes for these masks.

## Line weight

Sheet 3 shapes stay as drawn (no warp). Light **per-stroke** thicken + soft blur when baking `family_N.png` (dilate ~2.2px, blur ~0.85 — keep ala/base/tip gaps). Too-heavy dilate merges strokes; don’t.

---

## Hard rules

1. **Look like the examples**  
   New family art starts from a pick-sheet crop, a liked-board crop, or a careful redraw in that same stroke language. Do not invent a new silhouette style.

2. **Soft tips**  
   No needle tip. No hard corner where bridge meets lower. Soften the tip if it reads sharp.

3. **No L-bridge**  
   Bridge must curve or ease into the tip. No 90° kink mid-bridge. Hook warp stays mild.

4. **Mild variety only**  
   Width / length / hook nudges stay near the example. If a warp stops looking like the example, it is too strong.

5. **Order / placement (when strokes are separate)**  
   Left → right toward the tip: **ala** · gap · **base** · gap · **tip/lower**.  
   The base / nostril mark sits **above** the lowest point of the lower. Do not stack or jumble those marks.

6. **Stroke count**  
   Prefer **2–3** strokes (main profile + ala, optional base). Do not add a tall invented crescent or extra marks that are not in the example.

7. **Edges**  
   Soft brush falloff is good. Avoid jagged / blocky / one-pixel spikes after warp or resize. Sample softly when warping.

8. **Mask format**  
   Family files are **white RGB + soft alpha** (brush coverage). Tint at draw time. Keep canvas square (`256×256` today) with the drawing centered and padded.

---

## How to add a new family

1. Draw or crop a nose from the pick sheet or liked board (same 3-stroke language). Prefer a **mid-weight** liked cell if you are picking from that board.
2. Pull ink only (no green frame, no number label). Soft alpha from darkness.
3. Fit into `assets/characters/noses_example/family_N.png` (same size as the others, centered).
4. Soften the tip once in the mask before shipping. Match mid liked-board weight (not hairline, not bottom-row bold).
5. Wire the new id in `procedural_nose.gd` / genetics.
6. Run:

```bash
SKIP_SINGLE_INSTANCE=1 godot --headless --path . --script res://tools/render_procedural_nose_variety.gd
```

Check `Tests/logs/nose_example_vs_bake.png` (example | bake) and the variety sheet. Reject anything with a sharp tip, L-bridge, or strokes that do not match the example.

---

## Warp limits (code)

Keep these ranges unless the examples themselves change:

| Param | Range | Notes |
|-------|-------|--------|
| `width_mul` | ~0.92–1.12 | Pulls left of tip |
| `length_mul` | ~0.94–1.10 | Vertical from tip |
| `hook` | ~−0.04–0.10 | Soft bend only — higher makes a sharp tip |
| line thicken | `LINE_THICKEN_PX` ≈ 5.5 | Soft dilate so strokes read on the head |

---

## Do not

- Paste side-profile example art into the old filled `nose2.png` slot and call it done without a placement pass later.
- Stretch thin line art to fill the old filled-nose bounding box (destroys the example look).
- Invent tip arcs, tall crescents, or nostril recipes that are not in the example.
- Turn hook / width up until the tip looks sharp or L-shaped.

---

## Related

- Face gene rules (which PNG today): [bible/genetics.md](../bible/genetics.md) § Nose and brow  
- Layer stack / placement: [guides/character_layers.md](character_layers.md)  
- Emotion mouths (nose on that sheet is reference only): [emotion.md](../emotion.md) § Emotion mouths
