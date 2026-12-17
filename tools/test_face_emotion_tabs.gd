extends SceneTree
## Headless: eyes-edit session builds FaceEmotionTabBar; switching tabs changes mouth emotion.
## godot --path . --headless --eyes-edit -s res://tools/test_face_emotion_tabs.gd

const SCENE := "res://scenes/tools/LimbTuner.tscn"
const TAB_PATH := (
	"UI/Panel/Margin/Scroll/VBox/TunerSection/WeaponSection/FaceEmotionTabBar"
)


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	await process_frame
	var has_flag := "--eyes-edit" in OS.get_cmdline_user_args() or "--eyes-edit" in OS.get_cmdline_args()
	if not has_flag:
		push_error("Run with --eyes-edit")
		quit(1)
		return
	var tuner: Node = (load(SCENE) as PackedScene).instantiate()
	root.add_child(tuner)
	for _i in range(90):
		await process_frame
	var tab := tuner.get_node_or_null(TAB_PATH) as TabBar
	if tab == null:
		push_error("FaceEmotionTabBar missing")
		quit(1)
		return
	if tab.tab_count != 5:
		push_error("expected 5 tabs got %d" % tab.tab_count)
		quit(1)
		return
	var rig := tuner.get_node_or_null("World/Stage/TunerRig")
	var emotions: Array[String] = []
	for i in range(5):
		tab.current_tab = i
		tab.emit_signal("tab_selected", i)
		await process_frame
		var emo := "?"
		if rig and rig.has_method("mouth_emotion"):
			emo = str(rig.mouth_emotion())
		emotions.append(emo)
		print("tab %d -> mouth %s" % [i, emo])
	var want := ["angry", "fear", "neutral", "sad", "happy"]
	for i in want.size():
		if emotions[i] != want[i]:
			push_error("tab %d wanted %s got %s" % [i, want[i], emotions[i]])
			quit(1)
			return
	print("test_face_emotion_tabs: PASS")
	quit(0)