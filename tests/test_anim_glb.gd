extends SceneTree
# Headless-проверка: GLB с анимациями несёт клипы idle/walk и скин.

func _init() -> void:
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	var err := doc.append_from_file("res://assets/models/iron/infantry_lod0_anim.glb", state)
	assert(err == OK)
	var root := doc.generate_scene(state)
	var players := root.find_children("*", "AnimationPlayer", true, false)
	assert(players.size() > 0)
	var names: Array = players[0].get_animation_list()
	print("clips: ", names)
	assert("idle" in names and "walk" in names)
	var skins := root.find_children("*", "Skeleton3D", true, false)
	assert(skins.size() > 0)
	print("bones: ", skins[0].get_bone_count())
	print("ANIM GLB OK")
	quit(0)
