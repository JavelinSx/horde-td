# Dev-монитор нагрузочного прогона (--load-bot): sampling FPS/времени кадра/RAM/VRAM
# и состояния игры (кэш карт, peace-осмотры, бои, юниты) 2 Гц в tools/out/load_log.jsonl
# + оверлей поверх HUD. Окно остаётся открытым: рендер и кэш работают как в живой игре.
extends Node

var _f: FileAccess
var _acc := 0.0
var _real := 0.0
var _label: Label
# По одному кадру на фазу пролёта под stress: визуальная калибровка скейлов.
var _shots := {}
# Покадровая запись viewport в реальном времени (--rec-delay/--rec-secs/--rec-fps):
# видео для диагностики дёрганья; не Movie Maker (тот фиксит FPS и искажает движение).
var _rec_delay := -1.0
var _rec_secs := 0.0
var _rec_fps := 20.0
var _rec_acc := 0.0
var _rec_n := 0


func _ready() -> void:
	var path := "res://tools/out/load_log.jsonl"
	_f = FileAccess.open(path, FileAccess.READ_WRITE)
	if _f == null:
		_f = FileAccess.open(path, FileAccess.WRITE)
	else:
		_f.seek_end()
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--rec-delay="):
			_rec_delay = float(arg.trim_prefix("--rec-delay="))
		elif arg.begins_with("--rec-secs="):
			_rec_secs = float(arg.trim_prefix("--rec-secs="))
		elif arg.begins_with("--rec-fps="):
			_rec_fps = float(arg.trim_prefix("--rec-fps="))
	if _rec_secs > 0.0:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path("res://tools/out/rec"))
	var layer := CanvasLayer.new()
	layer.layer = 70
	add_child(layer)
	_label = Label.new()
	_label.add_theme_font_size_override("font_size", 12)
	_label.anchor_left = 1.0
	_label.anchor_right = 1.0
	_label.offset_left = -360.0
	_label.offset_top = 4.0
	_label.offset_right = -8.0
	_label.offset_bottom = 120.0
	_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	layer.add_child(_label)


func _process(delta: float) -> void:
	_real += delta
	_acc += delta
	if _acc >= 0.5:
		_acc = 0.0
		_sample()
	if _rec_secs > 0.0 and _real >= _rec_delay and _real <= _rec_delay + _rec_secs:
		_rec_acc += delta
		if _rec_acc >= 1.0 / _rec_fps:
			_rec_acc = 0.0
			var img := get_viewport().get_texture().get_image()
			img.save_png("res://tools/out/rec/f_%04d.png" % _rec_n)
			_rec_n += 1
	if Game.load_secs > 0.0 and _real >= Game.load_secs:
		_f.flush()
		_f.close()
		get_tree().quit()


func _sample() -> void:
	var fps := Performance.get_monitor(Performance.TIME_FPS)
	var proc := Performance.get_monitor(Performance.TIME_PROCESS) * 1000.0
	var phys := Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000.0
	var ram := Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0
	var vram := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_VIDEO_MEM_USED) / 1048576.0
	var units := 0
	for b in Game.core.battles:
		units += b.sim.count()
	var r := get_tree().get_first_node_in_group("horde_renderer")
	var d := {
		"real": _real,
		"t": Game.core.time,
		"fps": fps,
		"process_ms": proc,
		"physics_ms": phys,
		"ram_mb": ram,
		"vram_mb": vram,
		"cache": Game.map_cache.size(),
		"peace": Game.peace_views.size(),
		"battles": Game.core.battles.size(),
		"units": units,
	}
	if r != null:
		d["near"] = r.bucket_counts[0]
		d["mid"] = r.bucket_counts[1]
		d["far"] = r.bucket_counts[2]
	var rig := get_tree().get_first_node_in_group("camera_rig")
	if rig != null:
		d["phase"] = rig.sweep_phase
		d["dist"] = rig.dist()
		d["clod"] = rig.lod
	var ph: int = d.get("phase", -1)
	if ph < 0 and rig != null:
		ph = rig.stage
	if (Game.stress_models > 0 or Game.load_mode) and ph in [0, 1, 2]:
		var tag: int = Game.stress_models
		if not _shots.has(ph):
			_shots[ph] = _real
			var img := get_viewport().get_texture().get_image()
			img.save_png("res://tools/out/shot_phase%d_%d.png" % [ph, tag])
		elif not _shots.has(-ph - 1) and _real - float(_shots[ph]) > 0.45:
			# Парный кадр +0.45 с: проверка процедурной анимации (bob/дыхание).
			_shots[-ph - 1] = _real
			var img2 := get_viewport().get_texture().get_image()
			img2.save_png("res://tools/out/shot_phase%db_%d.png" % [ph, tag])
	if (Game.stress_models > 0 or Game.load_mode) and r != null and r.sim != null and r.sim.pos.size() > 0:
		var c3 := get_viewport().get_camera_3d()
		d["s0"] = r.sim.size[0]
		d["vol"] = r.sim.volleys.size()
		var h0 := 0.0
		var h1 := 0.0
		for i in r.sim.pos.size():
			if r.sim.team[i] == 0:
				h0 += r.sim.hp[i]
			else:
				h1 += r.sim.hp[i]
		d["hp0"] = round(h0)
		d["hp1"] = round(h1)
		d["act"] = r.sim.active.count(1)
		d["agg"] = r.sim.has_aggro.count(1)
		var pa := Vector2.ZERO
		var pd := Vector2.ZERO
		for i in r.sim.pos.size():
			if r.sim.active[i] == 1:
				if r.sim.team[i] == 1 and pa == Vector2.ZERO:
					pa = r.sim.pos[i]
				elif r.sim.team[i] == 0 and pd == Vector2.ZERO:
					pd = r.sim.pos[i]
		d["pa"] = [round(pa.x), round(pa.y)]
		d["pd"] = [round(pd.x), round(pd.y)]
		d["p0"] = [r.sim.pos[0].x, r.sim.pos[0].y]
		d["rig"] = [rig.global_position.x, rig.global_position.z] if rig != null else []
		d["cam"] = [c3.global_position.x, c3.global_position.y, c3.global_position.z] if c3 != null else []
	_f.store_line(JSON.stringify(d))
	_f.flush()
	_label.text = "LOAD x%.0f • FPS %.0f • кадр %.1f/%.1f мс\nRAM %.0f МБ • VRAM %.0f МБ\nкэш %d • peace %d • бои %d • юниты %d" % [
		Game.load_speed, fps, proc, phys, ram, vram,
		Game.map_cache.size(), Game.peace_views.size(), Game.core.battles.size(), units,
	]
	_label.modulate = Color(1, 0.5, 0.4) if fps < 45.0 else Color(0.7, 0.9, 0.7)
