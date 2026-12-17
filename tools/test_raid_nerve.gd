extends SceneTree

## Raid nerve: raid_joined can fear; Attack/Guard still courage. Run:
## godot --headless --path . --script res://tools/test_raid_nerve.gd


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	## Wait so autoloads (NPCConfig) exist before compiling MoraleBar.
	await process_frame
	var MoraleBar: GDScript = load("res://scripts/combat/morale_bar.gd") as GDScript
	if MoraleBar == null:
		push_error("RAID_NERVE morale_bar load failed")
		quit(1)
		return

	var failed: int = 0

	## Source gate: no blunt raid_joined fear skip.
	var src: String = FileAccess.get_file_as_string("res://scripts/combat/morale_bar.gd")
	if src.contains("delta_bar < 0.0 and bool(npc.get_meta(\"raid_joined\""):
		failed += 1
		print("RAID_NERVE immunity_gone ok=no")
	else:
		print("RAID_NERVE immunity_gone ok=yes")
	if not src.contains("ORDER_COURAGE_NUDGE") or not src.contains("compute_nudge_delta"):
		failed += 1
		print("RAID_NERVE courage_api ok=no")
	else:
		print("RAID_NERVE courage_api ok=yes")

	## Stub with real properties so FightFlight.ordered_mode / is_fighter work.
	var stub := GDScript.new()
	stub.source_code = """extends Node
var npc_type := \"clansman\"
var npc_name := \"FearTest\"
var clan_name := \"TEST\"
var follow_is_ordered := false
var command_context := {}
"""
	var err: Error = stub.reload()
	if err != OK:
		push_error("RAID_NERVE stub reload failed")
		quit(1)
		return
	var raider := Node.new()
	raider.set_script(stub)
	raider.set_meta("raid_joined", true)
	MoraleBar.call("_set_bar", raider, 50.0)

	## Strong fear situational → negative nudge even while raiding.
	var fear_delta: float = float(MoraleBar.call("compute_nudge_delta", raider, -4.0))
	if fear_delta >= 0.0:
		failed += 1
		print("RAID_NERVE raid_fear ok=no delta=%.2f" % fear_delta)
	else:
		print("RAID_NERVE raid_fear ok=yes delta=%.2f" % fear_delta)

	## Apply it — bar must drop.
	var before: float = float(MoraleBar.call("current", raider))
	MoraleBar.call("_apply_delta", raider, fear_delta, "nudge")
	if float(MoraleBar.call("current", raider)) >= before:
		failed += 1
		print("RAID_NERVE bar_drops ok=no")
	else:
		print("RAID_NERVE bar_drops ok=yes")

	## Attack order courage: same fear score is less negative (or positive) than unordered.
	var unordered: float = float(MoraleBar.call("compute_nudge_delta", raider, -2.0))
	raider.set("follow_is_ordered", true)
	raider.set("command_context", {"mode": "ATTACK"})
	var ordered_atk: float = float(MoraleBar.call("compute_nudge_delta", raider, -2.0))
	if ordered_atk <= unordered:
		failed += 1
		print("RAID_NERVE attack_courage ok=no u=%.2f a=%.2f" % [unordered, ordered_atk])
	else:
		print("RAID_NERVE attack_courage ok=yes u=%.2f a=%.2f" % [unordered, ordered_atk])

	raider.set("command_context", {"mode": "GUARD"})
	var ordered_grd: float = float(MoraleBar.call("compute_nudge_delta", raider, -2.0))
	if ordered_grd <= unordered:
		failed += 1
		print("RAID_NERVE guard_courage ok=no")
	else:
		print("RAID_NERVE guard_courage ok=yes")

	## Courage does not erase a crushing fear swing.
	var crush: float = float(MoraleBar.call("compute_nudge_delta", raider, -5.0))
	if crush >= 0.0:
		failed += 1
		print("RAID_NERVE courage_not_immune ok=no crush=%.2f" % crush)
	else:
		print("RAID_NERVE courage_not_immune ok=yes crush=%.2f" % crush)

	## Break path: yellow !! flight + RAID_BREAK log for raid_joined.
	var brain_src: String = FileAccess.get_file_as_string("res://scripts/ai/clan_brain.gd")
	if not brain_src.contains("RAID_BREAK clan="):
		failed += 1
		print("RAID_NERVE break_log ok=no")
	else:
		print("RAID_NERVE break_log ok=yes")
	if not src.contains("ClanBrain.on_raider_break"):
		failed += 1
		print("RAID_NERVE flight_hooks_break ok=no")
	else:
		print("RAID_NERVE flight_hooks_break ok=yes")

	## Drive bar under flight line → should_flight true (yellow !! path).
	MoraleBar.call("_set_bar", raider, 5.0)
	var line: float = float(MoraleBar.call("flight_line", raider))
	var foe := Node.new()
	foe.set_script(stub)
	if not bool(MoraleBar.call("should_flight", raider, foe)):
		failed += 1
		print("RAID_NERVE break_ready ok=no bar=5 line=%.1f" % line)
	else:
		print("RAID_NERVE break_ready ok=yes bar=5 line=%.1f" % line)

	## Simulate flight log → RAID_BREAK print for raid_joined.
	raider.set_meta("flee_until_sec", 999.0)
	var ClanBrainScript: GDScript = load("res://scripts/ai/clan_brain.gd") as GDScript
	if ClanBrainScript == null:
		failed += 1
		print("RAID_NERVE brain_load ok=no")
	else:
		ClanBrainScript.call("on_raider_break", raider)
		print("RAID_NERVE break_call ok=yes")

	foe.free()
	raider.free()

	if failed > 0:
		push_error("RAID_NERVE failed %d" % failed)
		quit(1)
	else:
		print("RAID_NERVE_OK")
		quit(0)
