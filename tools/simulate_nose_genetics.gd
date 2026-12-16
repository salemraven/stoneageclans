extends SceneTree
## Headless Monte Carlo + one family tree for nose inheritance (GenomeOps + Phenotype).

const Catalog := preload("res://scripts/genetics/locus_catalog.gd")
const GenomeOps := preload("res://scripts/genetics/genome_ops.gd")
const Phenotype := preload("res://scripts/genetics/phenotype.gd")

const TRIALS := 500


func _init() -> void:
	print("=== Nose genetics simulation ===\n")
	_print_rules()
	print("")
	_sim_equal_strength("1", "5")
	_sim_biased_strength("1", 5, "5", 1)
	_sim_three_generation_throwback()
	print("\nSIMULATE_NOSE_GENETICS_DONE")
	quit(0)


func _print_rules() -> void:
	print("Rules (from birth mix):")
	print("  - Child wears ONE whole nose id (1..14), not a blend.")
	print("  - Slot 0 = face; slot 1 = hidden copy for their kids.")
	print("  - Who shows: mom_strength / (mom_strength + dad_strength) for mom's passed copy vs dad's.")
	print("  - Face mutation: each passed copy jumps to a random other id 1/50.\n")


func _make_parent(nose_id: String, strength: int) -> Dictionary:
	var g: Dictionary = {}
	var s := str(clampi(strength, 1, 5))
	GenomeOps.set_pair(g, Catalog.NOSE, [nose_id, nose_id])
	GenomeOps.set_pair(g, Catalog.NOSE_STRENGTH, [s, s])
	return g


func _sim_equal_strength(nose_a: String, nose_b: String) -> void:
	print("--- Parents: nose %s + nose %s (both strength 3), %d kids, mutations ON ---" % [nose_a, nose_b, TRIALS])
	var mom := _make_parent(nose_a, 3)
	var dad := _make_parent(nose_b, 3)
	_run_trials(mom, dad, 1000, true)


func _sim_biased_strength(nose_strong: String, str_m: int, nose_weak: String, str_d: int) -> void:
	print(
		"--- Parents: mom nose %s strength %d vs dad nose %s strength %d, %d kids ---"
		% [nose_strong, str_m, nose_weak, str_d, TRIALS]
	)
	var mom := _make_parent(nose_strong, str_m)
	var dad := _make_parent(nose_weak, str_d)
	_run_trials(mom, dad, 2000, true)


func _run_trials(mom: Dictionary, dad: Dictionary, seed_base: int, allow_mutation: bool) -> void:
	var worn_counts: Dictionary = {}
	var hidden_counts: Dictionary = {}
	var both_slots_same := 0
	var rng := RandomNumberGenerator.new()
	var mom_nose := GenomeOps.get_pair(mom, Catalog.NOSE)[0]
	var dad_nose := GenomeOps.get_pair(dad, Catalog.NOSE)[0]
	for i in TRIALS:
		rng.seed = seed_base + i
		var kid: Dictionary = GenomeOps.recombine(mom, dad, rng, allow_mutation)
		var pair: Array[String] = GenomeOps.get_pair(kid, Catalog.NOSE)
		var worn := Phenotype.nose_id_from_genome(kid)
		worn_counts[worn] = int(worn_counts.get(worn, 0)) + 1
		for a in pair:
			hidden_counts[a] = int(hidden_counts.get(a, 0)) + 1
		if pair[0] == pair[1]:
			both_slots_same += 1
		if worn != pair[0]:
			push_error("worn should be slot 0")
	var wore_mom_style := int(worn_counts.get(mom_nose, 0))
	var wore_dad_style := int(worn_counts.get(dad_nose, 0))
	var other := TRIALS - wore_mom_style - wore_dad_style
	print("  Face (slot 0):")
	print("    wore mom's nose %s: %d (%.1f%%)" % [mom_nose, wore_mom_style, 100.0 * wore_mom_style / TRIALS])
	print("    wore dad's nose %s: %d (%.1f%%)" % [dad_nose, wore_dad_style, 100.0 * wore_dad_style / TRIALS])
	if other > 0:
		print("    mutation / other id on face: %d (%.1f%%)" % [other, 100.0 * other / TRIALS])
	print("  Stored copies (both slots, all kids): allele totals %s" % str(hidden_counts))
	print("  Kids with both slots the same id: %d (should be ~0 when parents differ)" % both_slots_same)


func _sim_three_generation_throwback() -> void:
	print("--- Three-generation throwback (mutations OFF) ---")
	var rng := RandomNumberGenerator.new()
	rng.seed = 777
	# Gen 1: stocky nose 1 × tall nose 5
	var g1_mom := _make_parent("1", 3)
	var g1_dad := _make_parent("5", 3)
	var child: Dictionary = GenomeOps.recombine(g1_mom, g1_dad, rng, false)
	var worn1 := Phenotype.nose_id_from_genome(child)
	var pair1: Array[String] = GenomeOps.get_pair(child, Catalog.NOSE)
	print("  Gen 1 child wears nose %s; genes [%s, %s]" % [worn1, pair1[0], pair1[1]])

	# Gen 2: that child × someone with nose 5 (both slots 5)
	var partner := _make_parent("5", 3)
	var g2_parent := child
	rng.seed = 778
	var g2_counts: Dictionary = {"5": 0, "1": 0, "other": 0}
	for i in 20:
		rng.seed = 7800 + i
		var g2: Dictionary = GenomeOps.recombine(g2_parent, partner, rng, false)
		var w := Phenotype.nose_id_from_genome(g2)
		var p: Array[String] = GenomeOps.get_pair(g2, Catalog.NOSE)
		if w == "5":
			g2_counts["5"] += 1
		elif w == "1":
			g2_counts["1"] += 1
		else:
			g2_counts["other"] += 1
		if i == 0:
			print("  Gen 2 example kid wears %s; genes [%s, %s]" % [w, p[0], p[1]])
	print(
		"  Gen 2 (20 kids): wore 5=%d wore 1=%d other=%d — hidden copy can resurface"
		% [g2_counts["5"], g2_counts["1"], g2_counts["other"]]
	)