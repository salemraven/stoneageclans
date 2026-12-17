# Character layers — design & performance plan

**Status:** Design lock (Aug 2026) — **not fully implemented**  
**Purpose:** Single plan for **layered PNG identity** (hair, face, body, clothing, hats, weapons) on many NPCs, with **chunk sleep** and **visual LOD** so crowds stay unique without melting FPS.

**See also:** [pawn_goal.md](pawn_goal.md) (vision), [animation_tuner.md](animation_tuner.md) (tuner + bake motion), [lag.md](lag.md) (perf baseline), [visual_vs_sim_layers.md](../bible/visual_vs_sim_layers.md) (chunk sim tiers), [settlement_sim.md](../bible/settlement_sim.md) (off-screen villages), [multiplayer.md](../bible/multiplayer.md) (authority)

---

## TL;DR

- Each character is **up to ~10–12 optional PNG layers** pinned on pivots — not one baked sheet per person.
- **Motion is shared** (walk/idle/attack bake or mannequin bob). **Identity is layered** at spawn from a small **appearance blob**.
- **Never draw what you don’t need:** chunk **sleep** removes off-screen nodes; **visual LOD** drops cosmetic layers by camera distance.
- **Server owns appearance + sim state;** clients **rebuild layers once** on spawn/wake — no per-frame cosmetic sync.
- Art: **`head1.png` stays 307×350**; **hair (and similar) export at 500×700** with a fixed head guide anchor; ears/clothing follow the same pivot rules.

---

## Goals

| Goal | How |
|------|-----|
| **Many unique looks** | Mix & match layer IDs (hair, hat, cloth, paint) + skin tint + morphology scale |
| **Large populations** | Sleep/despawn off-chunk; sim dormancy; visual LOD; optional runtime bake for stable outfits |
| **Genetics / birth** | Appearance blob from parents + mutation; same blob for editor, spawn, MP receive |
| **Multiplayer safe** | Authoritative appearance on server; deterministic rebuild on clients |
| **Artist-friendly** | Individual PNGs in folders → packer builds atlas + registry; tuner nudges offsets |

---

## What ships today vs target

| Piece | Today | Target |
|-------|--------|--------|
| Body + head | `TunerBodyVisual` + `head1.png` / `body1.png` | Same + morphology scale on pivots |
| Skin tint | `skin_tone` / `genetics_profile.skin_modulate` | Same tint on head, body, ear layers |
| Nose + brow | Placed sprites, file chosen by genes | Same |
| Eyes | White oval, pupil, blink, shared look | Same |
| Mouth / emoji face | **Not built** | Procedural mouth + moodle presets + idle genetics; LOD + above-head fallback ([emotion.md](../emotion.md)) |
| Weapon | `WeaponOverlay` on `Sprite` | Same (combat poses separate from face stack) |
| Hair / ears / clothing / hats | Hair on layered mannequin (`hair1` + tuner attach) | More slots on `HeadPivot` / `BodyVisual` |
| **Circle hands** (see below) | **Not built** — weapon floats on overlay only | Two skin-tinted hand discs on hand pivots; weapons parent to grip |
| Appearance resource | `CharacterAppearance` stub (`hair_id`, …) | Full blob + registry |
| Sleep serialize | `skin_tone`, `card_index`, traits, HP, … | **+ appearance IDs** (hair, hat, cloth, …) |
| Visual LOD | **Not built** | Distance tiers (see below) |
| Runtime bake | Tuner bake for **motion** only | Optional bake for **stable cosmetic stacks** (crowd LOD) |

Code touchpoints today: `PlaceholderCardService`, `TunerBodyVisual`, `npc_base.serialize_to_sleep_data()`, `main.spawn_npc_from_sleep_data()`.

---

## Layer model (runtime)

### Scene graph (layered mannequin path)

Aligns with in-game mannequin + planned cosmetics:

```text
CharacterRoot (NPC / Player)
└── Sprite                          ← Y-sort foot; logical flip_h
    ├── BodyVisual
    │   ├── BodySprite              ← body1.png
    │   ├── ClothTorso              ← optional
    │   ├── ClothCloak              ← optional
    │   └── BodyPaint               ← optional
    ├── HeadPivot                   ← neck socket; head_scale applied here
    │   ├── HairBack                ← optional (behind head)
    │   ├── HeadSprite              ← head1.png (face/skull, no baked hair)
    │   ├── EarSprite               ← optional; same skin modulate
    │   ├── Eyes / Brow / Beard     ← optional
    │   ├── HairFront               ← optional (bangs)
    │   └── Hat / Helmet            ← optional (usually top z on head stack)
    ├── HandLeft                      ← **planned:** skin-tinted circle sprite
    ├── HandRight                     ← **planned:** skin-tinted circle sprite (weapon grip parent)
    └── WeaponOverlay               ← club/spear/tools (combat system; later parents to HandRight)
```

**Max layers:** budget **~12 cosmetic sprites** per pawn at **full LOD**; typical pawn **4–8** (not every slot filled).

### Z-order (back → front, do not swap on flip)

Fixed stack (see [animation_tuner.md § Draw order](animation_tuner.md)):

1. Hair back  
2. Body / cloak back  
3. Head base  
4. Ears, eyes, brows, nose, mouth, beard  
5. Hair front  
6. Hat / helmet  
7. **Hand circles** (dominant + support) — in front of torso, behind or beside weapon shaft as needed  
8. Weapon overlay (when in front; huge shields may bump z later)

**Rule:** `Sprite.flip_h` is the only facing flag; layers mirror via position + `flip_h` on sprites — not `scale.x = -1` on children independently.

### Shipped face (2026-10-17)

On `HeadPivot`, back to front: **head, nose, brow, hair, eyes, hat**. Eyes stay above hair and brows so the blink stays readable. Nose and brow use the skin tint. Procedural nose is ink line art from `guides/nose_line_reference.png` (dark gray in the texture × skin). The eye white stays white. Only the pupil is tinted.

| Part | Art | Locked place (head pixels, east-facing) |
|------|-----|------------------------------------------|
| Nose | Procedural raster per `nose` gene id `1`–`14` (paths like `nose2.png` select the id; not drawn from PNG) | `(51.63, -162.61)` centered under eyes, fine-tune `nose_scale_mul` `0.7`, draw width × `NOSE_DRAW_SIZE_MUL` (3.5) |
| Brow | `assets/characters/Brow/brow1.png`–`brow12.png` | `(17.13, -173.5)`, scale `0.9` |
| Eyes | Generated white oval + pupil | Left `(5.12, -179.43)`, right `(98.14, -184.33)` |

Which nose, which brow, eye size, eye shape, and pupil color come from the genome. The drawn nose and brow are slot 0. A separate strength gene, one for the nose and one for the brow, makes one parent more likely to pass the feature they wear. A new picture shows up about 1 in 50 copies. Rules: [bible/genetics.md](../bible/genetics.md) § Face genes. Blink and gaze are cosmetic only (not genes, not networked).

**Example-line noses (in progress):** art rules for making more noses like the pick sheet — soft tips, no L-bridge, mild warp — [nose_examples.md](nose_examples.md).

---

## Planned: circle hands (near future)

**Intent:** Add **two simple circle sprites** as visible hands on layered mannequin pawns (player + cavemen/clansmen). Circles are cheap to draw, easy to **tint to skin color**, and give characters **emotion and readability** (open vs closed grip, raised hand, weapon carry) without new sprite sheets per pose.

**Why circles first**

| Benefit | Detail |
|---------|--------|
| **Weapon parenting** | Dominant hand pivot already exists in limb presets (`hand_grip_*`, walk/gather/attack rows). Weapon overlay (or shaft art) parents to **HandRight** — grip pins stay the single source of truth. |
| **Shared animation** | Hand **positions** come from existing motion code (`walk_arm_motion.gd`, idle/gather/combat rows in `WeaponLimbPreset`) — circles **follow pin transforms**, not a second timeline. |
| **Skin tint** | Same `skin_modulate` / `genetics_profile.skin_modulate` path as head and body (`PlaceholderCardService._apply_skin_modulate`). Grayscale circle PNG × tint = any skin tone. |
| **Emotion** | Scale pulse, slight offset, open/closed circle variants, or grip squeeze — layered on top of locomotion without rebaking walk strips. |
| **Performance** | Two tiny sprites per pawn at full LOD; hide at visual LOD ≥ 2 with other cosmetics ([Visual LOD tiers](#b-visual-lod-tiers-to-implement)). |

**Runtime shape (target)**

```text
Sprite
├── BodyVisual … HeadPivot … (existing)
├── HandPivotLeft   ← position from support-hand pins (2h)
│   └── HandLeft    ← Circle sprite; modulate = skin_modulate
├── HandPivotRight  ← position from weapon-hand pins (1h)
│   └── HandRight   ← Circle sprite; modulate = skin_modulate
│       └── WeaponOverlay   ← optional reparent: grip follows hand, not floating beside body
```

**Authoring / tuner**

- Reuse **yellow 1h** and **green 2h** pins in Limb Tuner — circles preview at pin positions during Play.
- **Save all** / row commit unchanged — hands read saved preset fields, not separate circle offsets.
- Tuner draw order today: arm lines → body → head; add hand circles **on top of body, under weapon** when visible in-game.

**Integration checklist (when implementing)**

1. `TunerBodyVisual` or small `HandVisual` helper — spawn two `Sprite2D` (or `Polygon2D` circles), nearest filter, grayscale source art.
2. `PlaceholderCardService` — apply `skin_modulate` to hand sprites whenever head/body tint updates.
3. `MannequinPoseRuntime` / weapon overlay — each tick, set hand pivot globals from `resolve_*_hand_*` for active clip (idle, walk1, gather, combat).
4. **East-authoritative** X mirror on flip — same rule as hair attach and weapon overlay.
5. **Multiplayer:** hand positions derived locally from replicated combat/locomotion state + preset id — **do not** stream hand transforms per frame.
6. **Sleep / appearance blob:** optional `hand_scale` in `CharacterAppearance` later; default 1.0 from morphology.

**Emotion hooks (later, same circles)**

- Idle fidget: subtle scale breathe on hands.
- Combat: squeeze scale on strike windup.
- Social: raised open hand (offset + larger radius) vs fist (smaller, darker modulate).
- Eating / gather: support hand variant texture id in appearance blob (optional).

**Do not**

- Bake hand circles into walk PNG strips — motion stays pivot-driven ([invariants](#invariants-do-not-break)).
- Duplicate hand coords in `CharacterCardLayerLayout` — grip stays in `WeaponLimbPreset` / holdable `.tres`.
- Re-enable full Line2D arm chains in Main for gameplay — circles are the lightweight in-game read; IK lines stay tuner-only unless procedural runtime graduates ([animation_tuner.md](animation_tuner.md)).

**See also:** [pawn_goal.md § Hands](pawn_goal.md#hands), [animation_tuner.md § Weapon overlay](animation_tuner.md) (grip pins 1h / 2h).

---

## Art pipeline

### Canvas sizes (locked for v1)

| Asset | Size | Notes |
|-------|------|--------|
| **`head1.png`** | **307 × 350** | Tight head crop; **do not resize** — neck pivots in `layered_blank_1.tres` stay valid |
| **Hair sheets** | **500 × 700** | Room for wild hair; transparent padding |
| **Ears, hats, face parts** | **500 × 700** recommended | Same **head guide anchor** as hair for one-time alignment |
| **Body clothing** | Match **body texture space** or torso overlay with registry offset | Can use `body1`-aligned workspace later |

### Photoshop / source workflow

1. **500 × 700** transparent doc.  
2. Place **`head1.png`** on locked **`HEAD GUIDE`** layer (same X/Y every file).  
3. Draw hair / ears / hat on separate layers.  
4. Export **PNG, transparency on, do not trim** transparent pixels on export.  
5. Drop sources in:

```text
assets/character_cards/cosmetics_source/
  hair/
  ear/
  hat/
  eyes/
  torso/
  ...
```

6. **Packer script** (planned under `tools/`) produces:
   - `assets/character_cards/cosmetics_atlas.png`
   - `cosmetics_atlas.json` or `cosmetics_registry.gd` — id → `{ layer, region, attach_offset_px, z }`

**Naming:** folder or prefix = layer type (`hair_`, `beard_`, `hat_`) — the game does not infer type from pixels.

### Atlas & batching

- One or few atlases (cosmetics, clothing) — shared textures across **all** NPCs.  
- Each layer = `AtlasTexture` region (same pattern as combat sprite sheets).  
- **Filter: Nearest**, mipmaps off.

### Morphology scale

- **`head_scale`** on `HeadPivot` — head, hair, ears, hat, face features inherit (one uniform scale).  
- **`body_scale`** on `BodyVisual` / body pivot — torso, cloak, body paint.  
- Tune offsets **once at reference scale 1.0**; genetics only multiplies pivot scale.  
- Extreme sizes (>1.15 or <0.85): optional **size bands** (Small / Ref / Large) — not per-NPC art.

---

## Data model

### `CharacterAppearance` (Resource)

Single serializable blob per individual (extend existing stub):

```gdscript
# Identity slots (string ids into cosmetics_registry)
hair_id: String
hair_back_id: String      # optional second layer
ear_id: String
eyes_id: String
beard_id: String
hat_id: String
torso_cloth_id: String
body_paint_id: String

# Morphology
head_scale: float = 1.0
body_scale: float = 1.0

# Tint
skin_modulate: Color
# optional: hair_modulate, paint_modulate
```

### Genetics mapping

- Birth / editor: genome → `CharacterAppearance` (discrete enums + continuous scale + skin tint).  
- **One function:** `AppearanceService.build_from_genetics(genome) -> CharacterAppearance`  
- **One apply path:** `AppearanceService.apply_to_entity(entity, appearance)` — spawn, wake, MP receive, tuner preview.

### Sleep / chunk persistence

Extend `serialize_to_sleep_data()` / `spawn_npc_from_sleep_data()` to include appearance fields (or embedded `CharacterAppearance` resource path / dictionary).

**Invariant:** Chunk unload → NPC node destroyed → data in `NPCSleepManager` → chunk load → respawn → **`apply_to_entity` rebuilds all layers**. No reliance on stale nodes.

If appearance changes while chunk unloaded (future: barber, equip hat), **server updates sleep record / entity state** before next wake.

---

## Multiplayer

| Data | Authority | When synced |
|------|-----------|-------------|
| Appearance blob | **Server** | Spawn, wake, equip/unequ cosmetic, genetics event |
| Layer transforms | **Derived locally** | Never stream per-frame |
| Weapon / combat overlay | **Server** combat state | Existing combat replication |

Client receives: `{ network_id, appearance: { hair_id, …, skin_modulate, head_scale } }` → `apply_to_entity`.

**Degrade order** (if bandwidth pressure): lower replication rate for far entities → skip cosmetic **updates** → never skip combat/inventory/herd commits ([multiplayer.md](../bible/multiplayer.md)).

---

## Performance: three tiers (sim vs render)

Do not confuse **sim tier** with **visual LOD** — they are independent.

### A. Simulation tiers (already in repo)

From [visual_vs_sim_layers.md](../bible/visual_vs_sim_layers.md):

| Tier | Node exists? | AI / physics |
|------|----------------|--------------|
| **Awake** | Yes | Full |
| **Dormant** | Yes | Off (`SimDormancyController`) |
| **Sleeping** | **No** | Data only (`NPCSleepManager`) |

Chunk unload → `sleep_npcs_in_chunk`; load → `wake_npcs_in_chunk`.

### B. Visual LOD tiers (to implement)

Based on **camera distance** (and optional story flags: player party, selected, clan leader).

| LOD | Distance (starting guess) | Layers drawn | Draw calls / pawn (approx) |
|-----|---------------------------|--------------|----------------------------|
| **0 — Hero** | Party, player, selected, nearby leaders | Full stack (~8–12) | 8–12 |
| **1 — Near** | e.g. < 900 px | Body, head, hair, hat, weapon | 4–6 |
| **2 — Mid** | e.g. 900–1400 px | Body, head, weapon (no hair/ears/hat) | 2–3 |
| **3 — Far** | e.g. > 1400 px | Body + head **or** single baked portrait | 1–2 |
| **Sleep** | Off-chunk | **Zero** | 0 |

### Emoji face LOD (lock 2026-11-04)

Full spec: [emotion.md](../emotion.md). Summary on top of visual tiers:

| LOD | Face on head | Above-head emoji fallback |
|-----|----------------|---------------------------|
| **0 — Hero** | Procedural eyes + mouth (idle or strongest moodle) | Off |
| **1 — Near** | Off (or static eyes only if cheap — default **off**) | One atlas icon (strongest moodle / neutral) |
| **2+** | Off | Off |

- **Mouth** layer joins the head stack (with eyes); nose/brow PNGs unchanged.
- Caps: ≤ **15–25** full animated faces; budget counters downgrade heroes to icon if needed.
- Mood/sim: [story_data.md](../bible/story_data.md) §11; genetics for idle + mouth size: [emotion.md](../emotion.md) § Idle mouths.

**Reference:** procedural arm cull already at **1400 px** (`NPC_ARM_CULL_DISTANCE_PX`) — cosmetic LOD should use the **same distance bands** for consistency.

**Hero cap (starting target):** ≤ **15–25** pawns at LOD 0 on screen; ≤ **80** total visible pawns at LOD ≤ 2 ([lag.md](lag.md)).

### C. Optional runtime bake (crowd path)

When outfit is **stable** (clansman uniform, frozen corpse):

- Combine body + head + hair + cloth → **one `Texture2D`** (viewport or offline bake).  
- Swap to single sprite at LOD 2–3 or for background crowd.  
- Tooling direction: extend tuner bake pipeline — **not** one bake per genetics combo at authoring time.

---

## System flow

```text
┌─────────────────┐     ┌──────────────────┐     ┌─────────────────┐
│ Genetics / DNA  │────▶│ CharacterAppearance│────▶│ apply_to_entity │
│ Equipment / Hat │     │ (ids + scales)    │     │ (once per spawn)│
└─────────────────┘     └──────────────────┘     └────────┬────────┘
                                                          │
                        ┌─────────────────────────────────┼─────────────────────────────────┐
                        ▼                                 ▼                                 ▼
                 HeadPivot layers                  BodyVisual layers              WeaponOverlay
                 (atlas regions)                   (atlas regions)                (existing combat)
```

Each frame (only for **visible, awake** pawns):

1. Motion: mannequin bob / baked clip / weapon overlay combat (existing).  
2. **Visual LOD controller:** set layer `.visible` or swap baked portrait — **no texture reload**.  
3. Flip: card `flip_h` → mirror overlay positions (layered pawn rules).

---

## Implementation phases

### Phase 0 — Doc + registry (this file)

- [x] Design lock: canvas sizes, LOD tiers, data model  
- [ ] `cosmetics_registry.gd` + packer script  
- [ ] Placeholder atlas (colored rects) for pipeline test  

### Phase 1 — Minimal identity (prove one NPC)

- [ ] `AppearanceService.apply_to_entity`  
- [ ] One hair layer (500×700) + `head1` on mannequin  
- [ ] Tuner offset pin for hair attach  
- [ ] Head scale on `HeadPivot`  

### Phase 2 — Sleep + MP safe

- [ ] Appearance in `serialize_to_sleep_data` / wake spawn  
- [ ] Server appearance blob stub for MP  

### Phase 3 — More slots

- [ ] Ears (skin modulate), hat, torso cloth, body paint  
- [ ] `hair_back` / `hair_front` split  

### Phase 3b — Circle hands (near future)

- [ ] Grayscale hand circle PNG (open + optional closed variant)  
- [ ] `HandLeft` / `HandRight` on layered mannequin; `skin_modulate` wired  
- [ ] Hand pivots follow active clip hand pins (idle / walk / gather / combat)  
- [ ] Weapon overlay grip parents to dominant hand (or stays aligned via shared resolver)  
- [ ] Tuner preview shows circles at 1h / 2h during Play  
- [ ] Basic emotion hooks (scale breathe idle; document extension points)  

### Phase 4 — Visual LOD

- [ ] `CharacterVisualLOD` — distance bands, hero list  
- [ ] Hide cosmetic layers at LOD ≥ 2  
- [ ] Profile gate in `lag.md` baseline  

### Phase 4b — Emoji face (see [emotion.md](../emotion.md))

- [ ] Procedural mouth on `HeadPivot`; preset table (6 idle + 4 emotion)  
- [ ] Moodle → strongest → face preset; event-driven updates  
- [ ] Hero face vs near **above-head icon** fallback; shared atlas  
- [ ] Mouth size + `idle_mouth_default_id` from genome (new loci)  
- [ ] `face_anim_budget` / `icon_budget` with automatic downgrade  

### Phase 5 — Crowd optimization (if profiling demands)

- [ ] Runtime bake for stable outfits  
- [ ] Size bands for extreme morphology  

---

## Invariants (do not break)

1. **Bake motion, layer identity** — never bake per-individual hair into walk strips.  
2. **One apply path** — spawn, wake, editor, MP all call `apply_to_entity`.  
3. **Unflipped east authoring** — west = `flip_h` + mirrored offsets (weapon overlay rules).  
4. **Shared atlases** — no unique PNG per NPC stored on disk.  
5. **Sleep record includes appearance** — chunk return must not reset hair randomly.  
6. **Cosmetic registry ≠ weapon preset** — do not store hair offsets in `club_clansmen_1.tres`.  
7. **Measure before optimize** — `--lag-profile` + draw call count after each phase ([lag.md](lag.md)).

---

## Verification checklist

- [ ] Walk away from chunk → NPC sleeps → return → **same hair/hat/skin**  
- [ ] 20+ unique appearances in one scene — distinguishable silhouettes  
- [ ] Flip left/right — hair/hat stay on correct side (no double-mirror)  
- [ ] Head scale 0.9 / 1.1 — hair and ears scale with head, no manual re-offset  
- [ ] LOD 2 — distant crowd drops hair; near party keeps full stack  
- [ ] FPS / draw calls documented vs Aug 2026 baseline  

---

## Open questions

| Question | Default until proven wrong |
|----------|----------------------------|
| One atlas or hair + clothing atlases? | Start **one cosmetics atlas**; split if import size hurts |
| Women / babies on baked cards? | Migrate to layered path when identity needed; until then legacy card + tint |
| Hat removes hair slot? | Registry `hat_id` can set `hide_layers: ["hair_front"]` |
| Asymmetric hair under mirror? | East-only art first; per-layer `no_mirror` flag later if needed |
| Visible hands in Main? | **Circle sprites** on hand pivots — not Line2D arms; see [Planned: circle hands](#planned-circle-hands-near-future) |
| Hand skin vs body skin? | **Same** `skin_modulate` unless appearance blob adds glove/wrap layer later |

---

## Related files (implementation map)

| Area | Path |
|------|------|
| Body/head runtime | `scripts/tools/tuner_body_visual.gd` |
| Mannequin apply | `scripts/systems/placeholder_card_service.gd` |
| Appearance stub | `scripts/character/character_appearance.gd` |
| Sleep | `scripts/systems/npc_sleep_manager.gd`, `npc_base.serialize_to_sleep_data()` |
| Perf | `guides/lag.md`, `scripts/systems/sim_dormancy_controller.gd` |
| Tuner | `scenes/tools/LimbTuner.tscn`, `guides/animation_tuner.md` |
