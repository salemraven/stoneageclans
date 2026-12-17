extends RefCounted
class_name GeneticsPhenotype

## Maps genome → visual ids. Hair Mendelian; skin / body height / body width additive.
## Head size genes (tall vs wide skull) are not in the catalog yet — head_scale stays (1,1).

const Catalog := preload("res://scripts/genetics/locus_catalog.gd")
const GenomeOps := preload("res://scripts/genetics/genome_ops.gd")

const SKIN_LIGHT := Color(0.98, 0.84, 0.72, 1.0)
const SKIN_MID := Color(0.72, 0.52, 0.38, 1.0)
const SKIN_DARK := Color(0.32, 0.22, 0.16, 1.0)
## Height: 0.88–1.12 still shy side-by-side. 0.80–1.20 is ~40% (~22px on a 56px card).
const HEIGHT_SCALE_MIN := 0.80
const HEIGHT_SCALE_MAX := 1.20
## Eyes stay near the fitted size. 1.0 is the middle of this range.
const EYE_SCALE_MIN := 0.85
const EYE_SCALE_MAX := 1.15
## Tuner lock-in base × this gene factor (same band as eyes).
const NOSE_SIZE_MIN := 0.85
const NOSE_SIZE_MAX := 1.15
const MOUTH_SIZE_MIN := 0.85
const MOUTH_SIZE_MAX := 1.15
## 1.0 keeps the oval as drawn. Higher is a bit wider, lower a bit rounder.
const EYE_ASPECT_MIN := 0.92
const EYE_ASPECT_MAX := 1.08
const NOSE_PATH := "res://assets/characters/Noses/nose%s.png"
const BROW_PATH := "res://assets/characters/Brow/brow%s.png"
const DEFAULT_NOSE_ID := "2"
const DEFAULT_BROW_ID := "4"
const DEFAULT_PUPIL := Color(0.05, 0.04, 0.03, 1.0)
## Width: same 80–120% as height for the first side-by-side look.
const WIDTH_SCALE_MIN := 0.80
const WIDTH_SCALE_MAX := 1.20
## Future dimorph: overall larger sex gets +k on both X and Y. Off until loci ship.
const DIMORPH_ENABLED := false
const DIMORPH_K := 0.02
const DIMORPH_ON := "dimorph_on"
const DIMORPH_SEX := "dimorph_sex"


static func hair_tone_from_genome(genome: Dictionary) -> String:
	if not GenomeOps.has_locus(genome, Catalog.HAIR_DARK) or not GenomeOps.has_locus(genome, Catalog.HAIR_RED):
		return "Brown"
	var dark_pair: Array[String] = GenomeOps.get_pair(genome, Catalog.HAIR_DARK)
	var red_pair: Array[String] = GenomeOps.get_pair(genome, Catalog.HAIR_RED)
	var dark_ex: String = Catalog.expressed_allele(Catalog.HAIR_DARK, dark_pair)
	var red_ex: String = Catalog.expressed_allele(Catalog.HAIR_RED, red_pair)
	var has_red: bool = red_ex == "R"
	var dark_count := 0
	if dark_pair.size() >= 1 and dark_pair[0] == "B":
		dark_count += 1
	if dark_pair.size() >= 2 and dark_pair[1] == "B":
		dark_count += 1
	if has_red:
		if dark_ex == "B":
			return "Auburn"
		return "DirtyBlonde"
	if dark_count >= 2:
		return "Black"
	if dark_count == 1:
		return "Brown"
	return "LightBrown"


static func skin_dark_count(genome: Dictionary) -> int:
	var n := 0
	for locus_id in Catalog.skin_locus_ids():
		var pair: Array[String] = GenomeOps.get_pair(genome, locus_id)
		if pair.size() >= 1 and pair[0] == "D":
			n += 1
		if pair.size() >= 2 and pair[1] == "D":
			n += 1
	return n


static func skin_slot_count() -> int:
	return Catalog.skin_locus_ids().size() * 2


static func skin_melanin(genome: Dictionary) -> float:
	var slots: int = skin_slot_count()
	if slots < 1:
		return 0.5
	return float(skin_dark_count(genome)) / float(slots)


static func skin_tone_label(genome: Dictionary) -> String:
	var n: int = skin_dark_count(genome)
	if n <= 2:
		return "Light"
	if n <= 5:
		return "Medium"
	return "Dark"


static func _count_letter(locus_ids: Array[String], genome: Dictionary, letter: String) -> int:
	var n := 0
	for locus_id in locus_ids:
		var pair: Array[String] = GenomeOps.get_pair(genome, locus_id)
		if pair.size() >= 1 and pair[0] == letter:
			n += 1
		if pair.size() >= 2 and pair[1] == letter:
			n += 1
	return n


static func height_tall_count(genome: Dictionary) -> int:
	return _count_letter(Catalog.height_locus_ids(), genome, "H")


static func width_wide_count(genome: Dictionary) -> int:
	return _count_letter(Catalog.width_locus_ids(), genome, "W")


static func _slot_count(locus_ids: Array[String]) -> int:
	return locus_ids.size() * 2


static func _unit_score(count: int, slots: int) -> float:
	if slots < 1:
		return 0.5
	return clampf(float(count) / float(slots), 0.0, 1.0)


static func _lerp_scale(count: int, slots: int, lo: float, hi: float) -> float:
	return lerpf(lo, hi, _unit_score(count, slots))


## Sex for dimorph: woman → female; player/caveman/clansman → male; baby skips dimorph.
static func sex_from_npc_type(npc_type: String) -> String:
	var t: String = npc_type.strip_edges().to_lower()
	if t == "woman":
		return "female"
	if t == "baby":
		return "baby"
	return "male"


## Future: D/d on, M/F which sex is larger. Returns 0 while DIMORPH_ENABLED is false.
static func dimorph_offset(genome: Dictionary, sex: String) -> float:
	if not DIMORPH_ENABLED:
		return 0.0
	if sex == "baby" or sex.is_empty():
		return 0.0
	if not GenomeOps.has_locus(genome, DIMORPH_ON):
		return 0.0
	var on_ex: String = Catalog.expressed_allele(DIMORPH_ON, GenomeOps.get_pair(genome, DIMORPH_ON))
	if on_ex != "D":
		return 0.0
	var which: String = "M"
	if GenomeOps.has_locus(genome, DIMORPH_SEX):
		which = Catalog.expressed_allele(DIMORPH_SEX, GenomeOps.get_pair(genome, DIMORPH_SEX))
	var larger_is_male: bool = which != "F"
	var is_male: bool = sex == "male"
	if larger_is_male:
		return DIMORPH_K if is_male else -DIMORPH_K
	return DIMORPH_K if not is_male else -DIMORPH_K


static func body_scale_from_genome(genome: Dictionary, sex: String = "male") -> Vector2:
	var hy: float = _lerp_scale(
		height_tall_count(genome), _slot_count(Catalog.height_locus_ids()),
		HEIGHT_SCALE_MIN, HEIGHT_SCALE_MAX
	)
	var wx: float = _lerp_scale(
		width_wide_count(genome), _slot_count(Catalog.width_locus_ids()),
		WIDTH_SCALE_MIN, WIDTH_SCALE_MAX
	)
	var d: float = dimorph_offset(genome, sex)
	return Vector2(wx + d, hy + d)


## Coming: head_height_* and head_width_* additive loci. Always (1,1) until cataloged.
## Hair/hats should sit on HeadPivot (follow head_scale). Body clothes on BodySprite.
static func head_scale_from_genome(_genome: Dictionary) -> Vector2:
	return Vector2.ONE


static func _has_all(genome: Dictionary, locus_ids: Array[String]) -> bool:
	for locus_id in locus_ids:
		if not GenomeOps.has_locus(genome, locus_id):
			return false
	return true


## Visible nose art id. Slot 0 is the picture on the face.
static func nose_id_from_genome(genome: Dictionary) -> String:
	return _worn_art_id(genome, Catalog.NOSE, DEFAULT_NOSE_ID)


static func brow_id_from_genome(genome: Dictionary) -> String:
	return _worn_art_id(genome, Catalog.BROW, DEFAULT_BROW_ID)


static func nose_texture_path(art_id: String) -> String:
	return _art_path(NOSE_PATH, art_id, DEFAULT_NOSE_ID)


## Liked-sheet line noses (families 1–16). Drawn as-is — no warp / generate.
const USE_PROCEDURAL_NOSE := true


static func nose_family_from_genome(genome: Dictionary) -> int:
	var art_id := nose_id_from_genome(genome)
	var n := art_id.to_int() if art_id.is_valid_int() else 2
	return ((maxi(n, 1) - 1) % 16) + 1


static func nose_params_from_genome(genome: Dictionary) -> Dictionary:
	## Strength gene still exists for inheritance weight; it does not reshape the art.
	return {
		"family": nose_family_from_genome(genome),
		"width_mul": 1.0,
		"length_mul": 1.0,
		"hook": 0.0,
		"nostril_mul": 1.0,
	}


static func nose_texture_from_genome(genome: Dictionary) -> Texture2D:
	var ProceduralNose = load("res://scripts/characters/procedural_nose.gd")
	return ProceduralNose.texture_for_params(nose_params_from_genome(genome))


static func _layout_base_nose_scale_mul() -> float:
	var PartsRegistry = load("res://scripts/config/character_card_parts_registry.gd")
	var layout = PartsRegistry.get_layout()
	if layout != null:
		return maxf(0.05, layout.nose_scale_mul)
	return 0.35


static func _layout_base_mouth_scale_mul(emotion: String = "neutral") -> float:
	var PartsRegistry = load("res://scripts/config/character_card_parts_registry.gd")
	var layout = PartsRegistry.get_layout()
	if layout != null and layout.has_method("get_mouth_scale_for_emotion"):
		return maxf(0.05, layout.get_mouth_scale_for_emotion(emotion))
	if layout != null:
		return maxf(0.05, layout.mouth_scale_mul)
	return 0.475


static func nose_big_count(genome: Dictionary) -> int:
	return _count_letter(Catalog.nose_size_locus_ids(), genome, "N")


static func mouth_big_count(genome: Dictionary) -> int:
	return _count_letter(Catalog.mouth_size_locus_ids(), genome, "M")


static func nose_size_gene_factor(genome: Dictionary) -> float:
	if not _has_all(genome, Catalog.nose_size_locus_ids()):
		return 1.0
	return _lerp_scale(
		nose_big_count(genome), _slot_count(Catalog.nose_size_locus_ids()),
		NOSE_SIZE_MIN, NOSE_SIZE_MAX
	)


static func mouth_size_gene_factor(genome: Dictionary) -> float:
	if not _has_all(genome, Catalog.mouth_size_locus_ids()):
		return 1.0
	return _lerp_scale(
		mouth_big_count(genome), _slot_count(Catalog.mouth_size_locus_ids()),
		MOUTH_SIZE_MIN, MOUTH_SIZE_MAX
	)


static func nose_scale_from_genome(genome: Dictionary) -> float:
	return _layout_base_nose_scale_mul() * nose_size_gene_factor(genome)


static func mouth_scale_from_genome(genome: Dictionary, emotion: String = "neutral") -> float:
	return _layout_base_mouth_scale_mul(emotion) * mouth_size_gene_factor(genome)


## Layout pin from tuner / lock-in receipts (shared clansmen_1 rig).
static func procedural_nose_scale_mul() -> float:
	return _layout_base_nose_scale_mul()


static func procedural_nose_local_px() -> Vector2:
	var PartsRegistry = load("res://scripts/config/character_card_parts_registry.gd")
	var layout = PartsRegistry.get_layout()
	if layout != null:
		return layout.nose_local_px
	return Vector2(67.06, -133.66)


static func brow_texture_path(art_id: String) -> String:
	return _art_path(BROW_PATH, art_id, DEFAULT_BROW_ID)


static func _worn_art_id(genome: Dictionary, part_locus: String, fallback: String) -> String:
	if not GenomeOps.has_locus(genome, part_locus):
		return fallback
	var pair: Array[String] = GenomeOps.get_pair(genome, part_locus)
	if pair.is_empty() or pair[0] == "":
		return fallback
	return pair[0]


static func _art_path(pattern: String, art_id: String, fallback_id: String) -> String:
	var path := pattern % art_id
	if FileAccess.file_exists(path):
		return path
	return pattern % fallback_id


static func eye_big_count(genome: Dictionary) -> int:
	return _count_letter(Catalog.eye_size_locus_ids(), genome, "E")


static func eye_wide_count(genome: Dictionary) -> int:
	return _count_letter(Catalog.eye_shape_locus_ids(), genome, "W")


static func eye_scale_from_genome(genome: Dictionary) -> float:
	if not _has_all(genome, Catalog.eye_size_locus_ids()):
		return 1.0
	return _lerp_scale(
		eye_big_count(genome), _slot_count(Catalog.eye_size_locus_ids()),
		EYE_SCALE_MIN, EYE_SCALE_MAX
	)


static func eye_aspect_from_genome(genome: Dictionary) -> float:
	if not _has_all(genome, Catalog.eye_shape_locus_ids()):
		return 1.0
	return _lerp_scale(
		eye_wide_count(genome), _slot_count(Catalog.eye_shape_locus_ids()),
		EYE_ASPECT_MIN, EYE_ASPECT_MAX
	)


static func pupil_color_from_genome(genome: Dictionary) -> Color:
	if not GenomeOps.has_locus(genome, Catalog.EYE_DARK) or not GenomeOps.has_locus(genome, Catalog.EYE_HUE):
		return DEFAULT_PUPIL
	var dark_ids: Array[String] = [Catalog.EYE_DARK]
	var dark: int = _count_letter(dark_ids, genome, "D")
	var warm: bool = Catalog.expressed_allele(Catalog.EYE_HUE, GenomeOps.get_pair(genome, Catalog.EYE_HUE)) == "H"
	if dark >= 2:
		return Color(0.10, 0.06, 0.04) if warm else Color(0.04, 0.10, 0.16)
	if dark == 1:
		return Color(0.45, 0.24, 0.10) if warm else Color(0.16, 0.42, 0.24)
	return Color(0.62, 0.40, 0.14) if warm else Color(0.28, 0.42, 0.78)


static func skin_modulate_from_genome(genome: Dictionary) -> Color:
	var m: float = clampf(skin_melanin(genome), 0.0, 1.0)
	if m <= 0.5:
		return SKIN_LIGHT.lerp(SKIN_MID, m * 2.0)
	return SKIN_MID.lerp(SKIN_DARK, (m - 0.5) * 2.0)


static func debug_snapshot(genome: Dictionary) -> Dictionary:
	var skin_pairs: Dictionary = {}
	for locus_id in Catalog.skin_locus_ids():
		var pair: Array[String] = GenomeOps.get_pair(genome, locus_id)
		skin_pairs[locus_id] = [pair[0], pair[1]] if pair.size() >= 2 else []
	var mod: Color = skin_modulate_from_genome(genome)
	return {
		"skin_dark_count": skin_dark_count(genome),
		"skin_slots": skin_slot_count(),
		"skin_melanin": skin_melanin(genome),
		"skin_tone": skin_tone_label(genome),
		"skin_modulate": [mod.r, mod.g, mod.b],
		"skin_pairs": skin_pairs,
		"hair_tone": hair_tone_from_genome(genome),
		"height_tall_count": height_tall_count(genome),
		"width_wide_count": width_wide_count(genome),
		"body_scale": body_scale_from_genome(genome, "male"),
		"head_scale": head_scale_from_genome(genome),
		"dimorph_enabled": DIMORPH_ENABLED,
		"nose_id": nose_id_from_genome(genome),
		"brow_id": brow_id_from_genome(genome),
		"eye_scale_mul": eye_scale_from_genome(genome),
		"eye_aspect": eye_aspect_from_genome(genome),
		"pupil_color": pupil_color_from_genome(genome),
		"nose_size_gene_factor": nose_size_gene_factor(genome),
		"mouth_size_gene_factor": mouth_size_gene_factor(genome),
		"nose_scale_mul": nose_scale_from_genome(genome),
		"mouth_scale_mul": mouth_scale_from_genome(genome),
	}
