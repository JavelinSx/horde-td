# Полная симуляция боя (30 тиков/с): строй/сепарация/агро/бой/осада/башни.
# Балансовые тюнинги читает из autoload Balance (data/balance/*.json), дефолты = прежнее поведение.
class_name UnitSim
extends RefCounted

const TICK := 1.0 / 30.0
# Размеры наследуются от карты (мир 900x900); FINE_CELL 1.0 держит хэш юнитов ~810k ячеек.
const HALF := GameMap.HALF
const FINE_CELL := 1.0
const FINE_GW := int(GameMap.HALF * 2.0 / FINE_CELL)
const COARSE_CELL := 6.0
const COARSE_GW := int(GameMap.HALF * 2.0 / COARSE_CELL)
const COARSE_EVERY := 4
const COARSE_MARGIN := 1.0
const SLIDE_MULTS := [1.0, 2.0, 4.0, 8.0]
const FIELD_OFFS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1)]
const CARD_OFFS: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]
# Балансовые константы (агро/сепарация/размеры/КД/замок/матрица контров) переехали
# в data/balance/units.json -> autoload Balance; дефолты идентичны прежним значениям.
const AGGRO_EVERY := 4
# Дефы юнитов: база .tres + расовый ростер (Balance.unit_defs, тот же кэш ресурсов).
static func defs() -> Array:
	Balance.ensure_loaded()
	return Balance.unit_defs
static func counter_mult(a: int, b: int) -> float:
	Balance.ensure_loaded()
	return Balance.counter_matrix[a][b]

var armies: Array[Army] = []
var selected_army: int = -1
var castle_hp: float = 200.0
var map: GameMap
var structures: Array[SimStructure] = []
var towers: Array[SimTower] = []
var shots: Array = []
# Зум-агрегация: активные представители (по одному на stride-группу), члены
# группы заморожены; урон группы суммирован в представителя, входящий урон
# распределяется обратно в членов пропорционально их ХП (без overkill-потерь).
var active := PackedByteArray()
var volleys: Array = []
var _group_of := PackedInt32Array()
var _groups: Array[PackedInt32Array] = []
var _group_army := PackedInt32Array()
var _gdmg := PackedFloat32Array()
var _stage := 0
# Дефолт — полный сим: агрегацию включает только вид (main.gd через set_stage),
# иначе тесты и headless-батчи молча считают половину юнитов.
var _repr_step := 1
var _last_n := -1
var _last_counts := PackedInt32Array()
var _t_pspd := PackedFloat32Array()
var destroyed: Array[String] = []
var team_colors: Array = [Color(0.08, 0.22, 0.7), Color(0.7, 0.1, 0.08)]
var utype := PackedInt32Array()

var pos := PackedVector2Array()
var prev_pos := PackedVector2Array()
var vel := PackedVector2Array()
var facing := PackedFloat32Array()
var army_of := PackedInt32Array()
var slot_of := PackedInt32Array()
var team := PackedInt32Array()
var hp := PackedFloat32Array()
var cd := PackedFloat32Array()
var aggro_pos := PackedVector2Array()
var has_aggro := PackedByteArray()
var aggro := PackedFloat32Array()
var size := PackedFloat32Array()
# Визуальный размер: совпадает с size, кроме гиганта стадии 2 — тот скейлится
# от БАЗОВОЙ модели, иначе сжатие числом армии гасит его в нечитаемую точку.
var vis_size := PackedFloat32Array()
var team_counts := PackedInt32Array([0, 0])

var death_pos := PackedVector2Array()
var death_team := PackedInt32Array()

var _fhead: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _chead: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array()]
var _fnext := PackedInt32Array()
var _cnext := PackedInt32Array()
var _sep_cache := PackedVector2Array()
var _desired_cache := PackedVector2Array()
var _slide_mem := PackedVector2Array()
var _coarse_n := -1
var _max_size := 0.9
# Вклад юнита в радиус парной сепарации: явный separation_radius либо size * sep_radius_factor.
var _sep_contrib := PackedFloat32Array()
var _max_sep_contrib := 0.0
# Если ни у одного типа нет явной separation_radius — считаем радиус прежней формулой
# (бит-в-бит идентично старому поведению, без лишнего округления).
var _sep_explicit := false
var _blocked_for: GameMap = null
var _blocked_cells := PackedByteArray()
var _t_speed := PackedFloat32Array()
var _t_dmg := PackedFloat32Array()
var _t_range := PackedFloat32Array()
var _t_acd := PackedFloat32Array()
var _t_siege := PackedByteArray()
var _t_cc := PackedInt32Array()
var _stats_ready := false
var _slide_dirs: Array[Vector2] = []
var _field_queue: Array[int] = []
var _pending_castle := false
var _pending_structs: Array[int] = []
var _fields_this_tick := 0
var _sc_anchor := PackedVector2Array()
var _sc_facing := PackedFloat32Array()
var _sc_spacing := PackedFloat32Array()
var _sc_count := PackedInt32Array()
var _sc_template := PackedInt32Array()
var _sc_n := PackedInt32Array()
var _world_slots: Array[PackedVector2Array] = []
var _dbg_no_sep := false
var _dbg_no_combat := false
var _dbg_no_slide := false
var _dbg_no_grid := false
var _tick: int = 0
var _hurt := false
var team_combat := PackedByteArray([0, 0])
var _free_memo: Dictionary = {}
var _army_fields: Array = []
var _army_dirty: PackedByteArray
var _castle_field := PackedInt32Array()
var _castle_dirty := true

const FIELD_INF := 999999


func count() -> int:
	return pos.size()


func enemy_count() -> int:
	return team_counts[1]


func add_army(a: Army) -> int:
	armies.append(a)
	a.id = armies.size() - 1
	return a.id


func spawn(a_id: int, n: int, type: int = 0) -> void:
	if n <= 0:
		return
	var a := armies[a_id]
	var base := pos.size()
	var old := a.unit_count
	a.set_count(old + n)
	_resize(base + n)
	for k in n:
		var i := base + k
		var p := a.slot_world(old + k)
		p += Vector2(randf_range(-0.25, 0.25), randf_range(-0.25, 0.25)) * a.spacing
		if map != null and map.blocked(p):
			p = free_pos(p)
		_init_unit(i, p, 0, a_id, type)
	_reindex()
	refresh_sizes()


func spawn_enemies(n: int, center: Vector2, jitter: float = 6.0, type: int = 1) -> void:
	if n <= 0:
		return
	var base := pos.size()
	_resize(base + n)
	for k in n:
		var i := base + k
		var p := center + Vector2(randf_range(-jitter, jitter), randf_range(-jitter, jitter))
		if map != null and map.blocked(p):
			p = free_pos(p)
		_init_unit(i, p, 1, -1, type)
	refresh_sizes()


func remove(a_id: int, n: int) -> int:
	var removed := 0
	var i := pos.size() - 1
	while i >= 0 and removed < n:
		if army_of[i] == a_id:
			_remove_at(i)
			removed += 1
		i -= 1
	if removed > 0:
		var a := armies[a_id]
		a.set_count(a.unit_count - removed)
		_reindex()
		refresh_sizes()
	return removed


func remove_type(type: int, n: int) -> int:
	var removed := 0
	var i := pos.size() - 1
	while i >= 0 and removed < n:
		if utype[i] == type:
			_remove_at(i)
			removed += 1
		i -= 1
	if removed > 0:
		_reindex()
		refresh_sizes()
	return removed


func move_units(src: int, dst: int, n: int) -> int:
	if src == dst or n <= 0:
		return 0
	var moved := 0
	var i := pos.size() - 1
	while i >= 0 and moved < n:
		if army_of[i] == src:
			army_of[i] = dst
			moved += 1
		i -= 1
	if moved > 0:
		armies[src].set_count(armies[src].unit_count - moved)
		armies[dst].set_count(armies[dst].unit_count + moved)
		_reindex()
		refresh_sizes()
	return moved


func merge(src: int, dst: int) -> void:
	if src == dst or armies[src].unit_type != armies[dst].unit_type:
		return
	move_units(src, dst, armies[src].unit_count)
	invalidate_army_field(src)
	invalidate_army_field(dst)
	if selected_army == src:
		selected_army = dst


# Стадия зума боя: 0 — представители каждый repr_step-й, 1 — группы 10:1/30:1,
# 2 — один на войско. repr_step=1 отключает агрегацию (база «без LOD»).
func set_stage(stage: int, repr_step: int) -> void:
	_stage = stage
	_repr_step = maxi(1, repr_step)
	_rebuild_groups()


func _stride_for(cnt: int) -> int:
	if _stage <= 0:
		return _repr_step
	if _stage == 1:
		return 30 if cnt >= 1000 else 10
	return maxi(1, cnt)


func _counts_changed() -> bool:
	if _last_counts.size() != armies.size():
		return true
	for ai in armies.size():
		if _last_counts[ai] != armies[ai].unit_count:
			return true
	return false


func _rebuild_groups() -> void:
	_ensure_stats()
	var n := pos.size()
	active.resize(n)
	_group_of.resize(n)
	_gdmg.resize(n)
	active.fill(0)
	_groups.clear()
	_group_army.clear()
	var ord := PackedInt32Array()
	ord.resize(armies.size() + 1)
	var stride := PackedInt32Array()
	stride.resize(armies.size() + 1)
	for ai in armies.size():
		stride[ai] = _stride_for(armies[ai].unit_count)
	stride[armies.size()] = _stride_for(team_counts[1])
	var gmap := {}
	for i in n:
		var ai: int = army_of[i] if team[i] == 0 else armies.size()
		var o: int = ord[ai]
		ord[ai] = o + 1
		var s: int = maxi(1, stride[ai])
		var key := Vector2i(ai, o / s)
		var gid: int = gmap.get(key, -1)
		if gid < 0:
			gid = _groups.size()
			gmap[key] = gid
			_groups.append(PackedInt32Array())
			_group_army.append(ai)
		_groups[gid].append(i)
		_group_of[i] = gid
		if o % s == 0:
			active[i] = 1
	for gid in _groups.size():
		var members := _groups[gid]
		var rep := members[0]
		var dmg := 0.0
		for m in members:
			dmg += _t_dmg[utype[m]]
		_gdmg[rep] = dmg
		var ai := _group_army[gid]
		var cnt: int = armies[ai].unit_count if ai < armies.size() else team_counts[1]
		var scale := 1.0
		if _stage == 1:
			scale = 2.5
		elif _stage >= 2:
			scale = Lod.army_scale(cnt)
		var hb: float = defs()[utype[rep]].hitbox_radius
		var base := size_for_count(cnt, hb)
		size[rep] = base * scale
		vis_size[rep] = hb * scale if _stage >= 2 else size[rep]
		if not _sep_explicit:
			_sep_contrib[rep] = size[rep] * Balance.sep_radius_factor
		# Члены группы стоят вокруг представителя: при зуме назад строй
		# восстанавливается от текущей позиции, а не от устаревшей.
		for j in range(1, members.size()):
			var m := members[j]
			size[m] = base
			vis_size[m] = base
			var r := 0.8 * sqrt(float(j))
			var ang := float(j) * 2.39996323
			var p := pos[rep] + Vector2(cos(ang), sin(ang)) * r
			pos[m] = p
			prev_pos[m] = p
	var mx := Balance.min_size
	var mc := 0.0
	for i in n:
		mx = maxf(mx, size[i])
		mc = maxf(mc, _sep_contrib[i])
	_max_size = mx
	_max_sep_contrib = mc
	_last_n = n
	_last_counts.resize(armies.size())
	for ai in armies.size():
		_last_counts[ai] = armies[ai].unit_count


# Урон в пул группы: распределяется в членов пропорционально их ХП.
func _hit(i: int, amount: float) -> void:
	if amount <= 0.0 or i < 0 or i >= pos.size():
		return
	if _groups.is_empty():
		hp[i] -= amount
		_hurt = true
		return
	var members := _groups[_group_of[i]]
	var total := 0.0
	for m in members:
		total += maxf(0.0, hp[m])
	if total <= 0.0:
		return
	for m in members:
		hp[m] -= amount * (maxf(0.0, hp[m]) / total)
	_hurt = true


# Залповые снаряды: один баллистический снаряд на выстрел представителя,
# урон суммирован по группе, splash под footprint представителя.
func _step_volleys(dt: float) -> void:
	var vi := volleys.size() - 1
	while vi >= 0:
		var v: Dictionary = volleys[vi]
		var t := float(v["t"]) + dt
		v["t"] = t
		if t >= float(v["dur"]):
			var to: Vector2 = v["to"]
			var tv: int = int(v["team"])
			var best := -1
			var best_d2 := 9.0
			for i in pos.size():
				if active[i] == 0 or team[i] == tv:
					continue
				var d2 := (pos[i] - to).length_squared()
				if d2 < best_d2:
					best_d2 = d2
					best = i
			if best >= 0:
				_hit(best, float(v["dmg"]))
				var splash: float = float(v["splash"])
				if splash > 0.0:
					for i in pos.size():
						if i != best and active[i] == 1 and team[i] != tv and pos[i].distance_to(to) <= splash:
							_hit(i, float(v["dmg"]) * 0.5)
			volleys.remove_at(vi)
		vi -= 1


func step(dt: float) -> void:
	_tick += 1
	# Бюджет: не более одного Dijkstra-поля за тик, остальные ждут очереди —
	# иначе спавн волны с несколькими армиями даёт секундный hitch посреди боя.
	_fields_this_tick = 0
	if not _field_queue.is_empty():
		_compute_army_field(_field_queue.pop_front())
		_fields_this_tick = 1
	elif _pending_castle:
		_pending_castle = false
		castle_field()
	elif not _pending_structs.is_empty():
		_struct_field(_pending_structs.pop_front())
	team_combat[0] = 0
	team_combat[1] = 0
	prev_pos = pos.duplicate()
	_ensure_stats()
	if pos.size() != _last_n or _counts_changed():
		_rebuild_groups()
	if map != _blocked_for:
		_rebuild_blocked()
	if _fhead[0].is_empty():
		for g in 2:
			_fhead[g].resize(FINE_GW * FINE_GW)
			_chead[g].resize(COARSE_GW * COARSE_GW)
	_sync_field_arrays()
	for aid in armies.size():
		var a := armies[aid]
		if _sc_count[aid] != a.unit_count or _sc_n[aid] != a.slots.size() or _sc_anchor[aid] != a.anchor or _sc_facing[aid] != a.facing or _sc_spacing[aid] != a.spacing or _sc_template[aid] != a.template:
			var w := PackedVector2Array()
			w.resize(a.slots.size())
			for k in a.slots.size():
				w[k] = a.anchor + a.slots[k].rotated(a.facing)
			_world_slots[aid] = w
			_sc_anchor[aid] = a.anchor
			_sc_facing[aid] = a.facing
			_sc_spacing[aid] = a.spacing
			_sc_count[aid] = a.unit_count
			_sc_template[aid] = a.template
			_sc_n[aid] = a.slots.size()
	var n := pos.size()
	_fhead[0].fill(-1)
	_fhead[1].fill(-1)
	_fnext.resize(n)
	_cnext.resize(n)
	var rebuild_coarse := _tick % COARSE_EVERY == 0 or n != _coarse_n
	if rebuild_coarse:
		_coarse_n = n
		_chead[0].fill(-1)
		_chead[1].fill(-1)
	if not _dbg_no_grid:
		if map != null:
			for i in n:
				if active[i] == 0:
					continue
				var p := pos[i]
				var t := team[i]
				var fi := int((p.y + HALF) / FINE_CELL) * FINE_GW + int((p.x + HALF) / FINE_CELL)
				_fnext[i] = _fhead[t][fi]
				_fhead[t][fi] = i
				if rebuild_coarse:
					var ci := int((p.y + HALF) / COARSE_CELL) * COARSE_GW + int((p.x + HALF) / COARSE_CELL)
					_cnext[i] = _chead[t][ci]
					_chead[t][ci] = i
		else:
			for i in n:
				if active[i] == 0:
					continue
				var p := pos[i]
				var t := team[i]
				var fi := clampi(int((p.y + HALF) / FINE_CELL), 0, FINE_GW - 1) * FINE_GW + clampi(int((p.x + HALF) / FINE_CELL), 0, FINE_GW - 1)
				_fnext[i] = _fhead[t][fi]
				_fhead[t][fi] = i
				if rebuild_coarse:
					var ci := clampi(int((p.y + HALF) / COARSE_CELL), 0, COARSE_GW - 1) * COARSE_GW + clampi(int((p.x + HALF) / COARSE_CELL), 0, COARSE_GW - 1)
					_cnext[i] = _chead[t][ci]
					_chead[t][ci] = i
	var structs_empty := structures.is_empty()
	var has_map := map != null
	_hurt = false
	for i in n:
		if active[i] == 0:
			continue
		var p := pos[i]
		var t := team[i]
		var ty := utype[i]
		var speed := _t_speed[ty]
		cd[i] = maxf(0.0, cd[i] - dt)
		var refresh := (i + _tick) % AGGRO_EVERY == 0
		if t == 1:
			var cr := Balance.castle_radius + aggro[i]
			if p.length_squared() < cr * cr:
				refresh = true
		if not refresh and has_aggro[i] == 0 and vel[i].length_squared() < 0.04:
			continue
		var inside := has_map and (absf(p.x) > HALF - 1.0 or absf(p.y) > HALF - 1.0 or _blocked_cells[int((p.y + HALF) / GameMap.CELL) * GameMap.N + int((p.x + HALF) * 0.5)] != 0)
		var cc := _t_cc[ty]
		var rng := _t_range[ty]
		var desired := Vector2.ZERO
		var from_field := false
		var ai_active := inside or refresh or has_aggro[i] == 1 or team_combat[t] == 1 or ((i + _tick) & (1 if t == 0 else 3)) == 0
		if inside:
			desired = (free_pos(p) - p).normalized() * speed
		else:
			if ai_active:
				var shot := false
				if _t_siege[ty] == 1:
					var st2 := _nearest_hostile_structure(p)
					if st2 != null:
						# Орбитальный offset по индексу: представители должны
						# окружать цель, а не толпиться с стороны спавна —
						# иначе гарнизон с другой стороны не вступает в бой.
						var oa := float(i) * 2.39996323
						var op := st2.pos + Vector2(cos(oa), sin(oa)) * (st2.radius * 0.8)
						if p.distance_to(op) <= rng:
							if cd[i] <= 0.0:
								cd[i] = _t_acd[ty]
								st2.hp -= _gdmg[i]
								_siege_damage(st2, _gdmg[i])
								shots.append({"from": p, "to": st2.pos, "t": 0.15})
						else:
							desired = (op - p).normalized() * speed
					shot = true
				if not shot and rng > 0.0:
					var rfoe := _nearest_g(i, 1 - t, rng, true)
					if rfoe >= 0:
						shot = true
						if cd[i] <= 0.0:
							cd[i] = Balance.attack_cd
							var vdist := p.distance_to(pos[rfoe])
							volleys.append({
								"from": p, "to": pos[rfoe], "team": t,
								"dmg": _gdmg[i] * counter_mult(cc, _t_cc[utype[rfoe]]),
								"splash": size[i] * 1.5,
								"t": 0.0,
								"dur": maxf(0.1, vdist / maxf(1.0, _t_pspd[ty])),
							})
						facing[i] = lerp_angle(facing[i], atan2(-(pos[rfoe].x - p.x), -(pos[rfoe].y - p.y)), 0.5)
				if not shot:
					if refresh and not _dbg_no_combat:
						var ag := aggro[i] + (Balance.combat_aggro_bonus if team_combat[t] == 1 else 0.0)
						var seen := _nearest_g(i, 1 - t, ag, true)
						if seen >= 0:
							if p.distance_to(pos[seen]) <= (size[i] + size[seen]) * Balance.melee_contact_factor + Balance.melee_contact_pad:
								has_aggro[i] = 0
								team_combat[t] = 1
								if cd[i] <= 0.0:
									cd[i] = Balance.attack_cd
									_hit(seen, _gdmg[i] * counter_mult(cc, _t_cc[utype[seen]]))
								facing[i] = lerp_angle(facing[i], atan2(-(pos[seen].x - p.x), -(pos[seen].y - p.y)), 0.5)
							else:
								aggro_pos[i] = pos[seen]
								has_aggro[i] = 1
						else:
							has_aggro[i] = 0
					if has_aggro[i] == 1 and rng <= 0.0:
						var to := aggro_pos[i] - p
						var d := to.length()
						if d > 0.1:
							desired = to * (speed / d)
					elif t == 0:
						var target := _world_slots[army_of[i]][slot_of[i]]
						if _blocked(target):
							target = free_pos(target)
						var to2 := target - p
						var d2 := to2.length()
						if d2 > 0.1:
							var dir2 := to2 / d2
							if map != null:
								# Плавный вес поля вместо порога d2>6: жёсткий переключатель
								# direct/field давал скачок направления на кольце вокруг слота.
								var fw := 1.0 if _blocked(p + dir2 * 2.2) else clampf((d2 - 4.0) / 4.0, 0.0, 1.0)
								if fw > 0.0:
									var fd := field_dir(army_field(army_of[i]), p)
									if fd != Vector2.ZERO:
										dir2 = dir2.lerp(fd, fw).normalized()
										from_field = fw > 0.5
							desired = dir2 * speed
					else:
						if structs_empty:
							if p.length_squared() < Balance.castle_radius * Balance.castle_radius:
								if cd[i] <= 0.0:
									cd[i] = Balance.attack_cd
									castle_hp -= _gdmg[i]
							else:
								var fd2 := field_dir(castle_field(), p) if has_map else Vector2.ZERO
								if fd2 != Vector2.ZERO:
									from_field = true
								var oc := float(i) * 2.39996323
								var cp := Vector2(cos(oc), sin(oc)) * (Balance.castle_radius * 0.8)
								desired = (fd2 if fd2 != Vector2.ZERO else (cp - p).normalized()) * speed
						else:
							var st := _nearest_hostile_structure(p)
							if st != null:
								if p.distance_to(st.pos) < st.radius:
									if cd[i] <= 0.0:
										cd[i] = Balance.attack_cd
										st.hp -= _gdmg[i]
								else:
									var sidx := structures.find(st)
									var fd3: Vector2 = field_dir(_struct_field(sidx), p)
									var os := float(i) * 2.39996323
									var sp := st.pos + Vector2(cos(os), sin(os)) * (st.radius * 0.8)
									desired = (fd3 if fd3 != Vector2.ZERO else (sp - p).normalized()) * speed
				_desired_cache[i] = desired
			else:
				desired = _desired_cache[i]
		var sep := Vector2.ZERO
		var sep_active := refresh or has_aggro[i] == 1 or team_combat[t] == 1
		if sep_active and not _dbg_no_sep:
			var sr_max := (size[i] + _max_size) * Balance.sep_radius_factor if not _sep_explicit else _sep_contrib[i] + _max_sep_contrib
			var sx0 := clampi(int((p.x - sr_max + HALF) / FINE_CELL), 0, FINE_GW - 1)
			var sx1 := clampi(int((p.x + sr_max + HALF) / FINE_CELL), 0, FINE_GW - 1)
			var sy0 := clampi(int((p.y - sr_max + HALF) / FINE_CELL), 0, FINE_GW - 1)
			var sy1 := clampi(int((p.y + sr_max + HALF) / FINE_CELL), 0, FINE_GW - 1)
			var si := size[i]
			var ci := _sep_contrib[i]
			for th in 2:
				if th != t and has_aggro[i] == 0 and team_combat[t] == 0:
					var cci := int((p.y + HALF) / COARSE_CELL) * COARSE_GW + int((p.x + HALF) / COARSE_CELL)
					if _chead[1 - t][cci] < 0:
						continue
				var w := 0.25 if (th == t and has_aggro[i] == 1) else 1.0
				var head := _fhead[th]
				var cx := sx0
				while cx <= sx1:
					var cy := sy0
					while cy <= sy1:
						var j := head[cy * FINE_GW + cx]
						while j >= 0:
							if j != i:
								var diff := p - pos[j]
								var l2 := diff.length_squared()
								var sr := (si + size[j]) * Balance.sep_radius_factor if not _sep_explicit else ci + _sep_contrib[j]
								if l2 < sr * sr and l2 > 0.00000001:
									var l := sqrt(l2)
									sep += diff * ((1.0 - l / sr) / l * w)
							j = _fnext[j]
						cy += 1
					cx += 1
			# Сглаживание кэша сепарации: без него сила толчков скачет между refresh-тиками
			# и юниты высокочастотно дёргаются на месте.
			_sep_cache[i] = _sep_cache[i].lerp(sep, 0.5)
			sep = _sep_cache[i]
		else:
			sep = _sep_cache[i]
		if ai_active:
			var want := desired + sep * Balance.sep_strength
			if not from_field and desired.length_squared() > 0.01:
				var dir := desired.normalized()
				var ahead := p + dir * 2.2
				if has_map and (absf(ahead.x) > HALF - 1.0 or absf(ahead.y) > HALF - 1.0 or _blocked_cells[int((ahead.y + HALF) / GameMap.CELL) * GameMap.N + int((ahead.x + HALF) * 0.5)] != 0):
					var left := Vector2(-dir.y, dir.x)
					var side := 1.0 if not _blocked(p + left * 2.0) else -1.0
					want += left * side * speed * 1.5
			var maxs := speed * 1.6
			if want.length_squared() > maxs * maxs:
				want = want.normalized() * maxs
			# Мёртвая зона только для idle (без агро/боя): гасит высокочастотное дёрганье на месте, не трогая боевую динамику.
			var idle := has_aggro[i] == 0 and team_combat[t] == 0 and want.length_squared() < 0.09
			if idle:
				vel[i] = vel[i].lerp(Vector2.ZERO, 0.5)
			else:
				vel[i] = vel[i].lerp(want, 0.6)
		var np := p + vel[i] * dt
		var blocked_np := has_map and (absf(np.x) > HALF - 1.0 or absf(np.y) > HALF - 1.0 or _blocked_cells[int((np.y + HALF) / GameMap.CELL) * GameMap.N + int((np.x + HALF) * 0.5)] != 0)
		if blocked_np and not _dbg_no_slide:
			# Стоячий юнит у препятствия не должен телепортироваться вбок каждый тик —
			# именно это давало высокочастотное дёрганье "в некоторых местах".
			if vel[i].length_squared() < 0.01:
				np = p
			else:
				var best := p
				var best_dir := Vector2.ZERO
				var best_score := -INF
				var step_len := vel[i].length() * dt
				var dnorm := desired.normalized() if desired.length_squared() > 0.01 else vel[i].normalized()
				for k in 8:
					var d8 := _slide_dirs[k]
					for mult: float in SLIDE_MULTS:
						var q := p + d8 * (step_len * mult)
						if not _blocked(q):
							# Гистерезис: держимся прошлой стороны обхода, иначе юнит
							# мечется между двумя свободными направлениями у камня.
							var score := d8.dot(dnorm) - 0.35 * mult + 0.4 * d8.dot(_slide_mem[i])
							if score > best_score:
								best_score = score
								best = q
								best_dir = d8
							break
				if best != p:
					_coarse_n = -1
					_slide_mem[i] = best_dir
					# Подруливаем скорость вдоль обхода, чтобы следующий тик не упирался снова.
					vel[i] = vel[i].lerp(best_dir * vel[i].length(), 0.5)
				np = best
		pos[i] = np
		# Каждый тик мягче: через тик с 0.35 давало ступенчатый поворот — дёрганье.
		if vel[i].length_squared() > 0.04:
			facing[i] = lerp_angle(facing[i], atan2(-vel[i].x, -vel[i].y), 0.2)
	for st in structures:
		if st.team == 0 and st.hp < st.last_hp:
			_siege_damage(st, st.last_hp - st.hp)
			team_combat[0] = 1
		st.last_hp = st.hp
		if st.team == 0 and st.hp <= 0.0:
			st.team = 1
	_step_towers(dt)
	_step_volleys(dt)
	_collect_dead()


func _siege_damage(st: SimStructure, delta: float) -> void:
	if st.cell_struct == null or delta <= 0.0:
		return
	if randf() < 0.06 * delta:
		var ready: Array[Building] = []
		for b in st.cell_struct.buildings:
			if b.ready():
				ready.append(b)
		if ready.is_empty():
			return
		var b: Building = ready[randi() % ready.size()]
		st.cell_struct.buildings.erase(b)
		st.max_hp = maxf(20.0, st.max_hp - b.def.hp_bonus * b.level)
		st.hp = minf(st.hp, st.max_hp)
		destroyed.append(b.def.display_name)


func _step_towers(dt: float) -> void:
	var si := shots.size() - 1
	while si >= 0:
		shots[si]["t"] = float(shots[si]["t"]) - dt
		if float(shots[si]["t"]) <= 0.0:
			shots.remove_at(si)
		si -= 1
	for tw in towers:
		tw.cd = maxf(0.0, tw.cd - dt)
		if tw.cd > 0.0:
			continue
		var target := -1
		var best := INF
		for i in pos.size():
			if team[i] != 1 or active[i] == 0:
				continue
			var d := tw.pos.distance_to(pos[i])
			if d > tw.def.attack_range:
				continue
			var score := d
			if tw.priority == 1:
				score = -hp[i]
			elif tw.priority == 2:
				score = hp[i]
			if score < best:
				best = score
				target = i
		if target < 0:
			continue
		tw.cd = tw.def.cd
		var dmg := tw.def.dmg * tw.level
		if tw.def.splash > 0.0:
			for i in pos.size():
				if team[i] == 1 and active[i] == 1 and pos[i].distance_to(pos[target]) <= tw.def.splash:
					_hit(i, dmg)
		else:
			_hit(target, dmg)
		shots.append({"from": tw.pos, "to": pos[target], "t": 0.15})


func free_pos(p: Vector2) -> Vector2:
	if map == null or not map.blocked(p):
		return p
	var key := map.cell_of(p)
	if _free_memo.has(key):
		return _free_memo[key]
	var out := map.free_pos(p)
	_free_memo[key] = out
	return out


func clear_free_cache() -> void:
	_free_memo.clear()


func invalidate_fields() -> void:
	_castle_dirty = true
	_blocked_for = null
	_sync_field_arrays()
	_army_dirty.fill(1)


func invalidate_army_field(id: int) -> void:
	_sync_field_arrays()
	if id >= 0 and id < _army_dirty.size():
		_army_dirty[id] = 1


func _sync_field_arrays() -> void:
	if _army_fields.size() != armies.size():
		var old := _army_fields.size()
		_army_fields.resize(armies.size())
		_army_dirty.resize(armies.size())
		_sc_anchor.resize(armies.size())
		_sc_facing.resize(armies.size())
		_sc_spacing.resize(armies.size())
		_sc_count.resize(armies.size())
		_sc_template.resize(armies.size())
		_sc_n.resize(armies.size())
		_world_slots.resize(armies.size())
		for i in armies.size():
			if _army_fields[i] == null:
				_army_fields[i] = PackedInt32Array()
				_army_dirty[i] = 1
		for i in range(old, armies.size()):
			_sc_count[i] = -1


func army_field(id: int) -> PackedInt32Array:
	_sync_field_arrays()
	if _army_dirty[id] == 1 or _army_fields[id].is_empty():
		if _fields_this_tick >= 1:
			if not _field_queue.has(id):
				_field_queue.append(id)
			return _army_fields[id]
		_compute_army_field(id)
		_fields_this_tick = 1
	return _army_fields[id]


# Направления не прекомпьются по всей сетке: field_dir считает их по запросу (8 соседей).
func _compute_army_field(id: int) -> void:
	var start := Vector2i.ZERO
	if map != null:
		start = map.cell_of(map.free_pos(armies[id].anchor))
	_army_fields[id] = _compute_field(start, false)
	_army_dirty[id] = 0


func castle_field() -> PackedInt32Array:
	if _castle_dirty or _castle_field.is_empty():
		if _fields_this_tick >= 1:
			_pending_castle = true
			return _castle_field
		_castle_field = _compute_field(Vector2i.ZERO if map == null else map.cell_of(Vector2.ZERO), true)
		_castle_dirty = false
		_fields_this_tick = 1
	return _castle_field


func _compute_field(start: Vector2i, road_pref: bool) -> PackedInt32Array:
	var n := GameMap.N
	var dist := PackedInt32Array()
	dist.resize(n * n)
	dist.fill(FIELD_INF)
	if map == null:
		return dist
	# Бакеты Dijkstra должны покрывать макс. дистанцию через всю карту (шаг 10 на клетку).
	var maxd := n * 20 + 20
	var buckets: Array = []
	buckets.resize(maxd)
	for i in maxd:
		buckets[i] = PackedInt32Array()
	var si := start.y * n + start.x
	dist[si] = 0
	buckets[0].append(si)
	for d in maxd:
		var b: PackedInt32Array = buckets[d]
		for idx in b:
			if dist[idx] != d:
				continue
			var cx := idx % n
			var cy := idx / n
			for off: Vector2i in CARD_OFFS:
				var qx := cx + off.x
				var qy := cy + off.y
				if qx < 0 or qy < 0 or qx >= n or qy >= n:
					continue
				var qi := qy * n + qx
				var t := map.terrain[qi]
				if t == GameMap.T.WATER or t == GameMap.T.TREE or t == GameMap.T.ROCK:
					continue
				var w := 10
				if road_pref and (t == GameMap.T.ROAD or t == GameMap.T.FORD):
					w = 6
				var nd := d + w
				if nd < dist[qi]:
					dist[qi] = nd
					buckets[nd].append(qi)
	return dist


func field_dir(field: PackedInt32Array, p: Vector2) -> Vector2:
	if map == null or field.is_empty():
		return Vector2.ZERO
	var n := GameMap.N
	# Непрерывное поле: билинейно смешиваем направления соседних клеток.
	# Прежнее "клетка->клетка" было постоянным внутри клетки и скачком менялось на
	# границе — юнит на границе получал скачок desired каждый тик и дёргался на месте.
	var fx := (p.x + HALF) / GameMap.CELL - 0.5
	var fy := (p.y + HALF) / GameMap.CELL - 0.5
	var cx := clampi(int(floor(fx)), 0, n - 1)
	var cy := clampi(int(floor(fy)), 0, n - 1)
	var u := clampf(fx - cx, 0.0, 1.0)
	var v := clampf(fy - cy, 0.0, 1.0)
	var nx := mini(cx + 1, n - 1)
	var ny := mini(cy + 1, n - 1)
	var d00 := _cell_dir(field, Vector2i(cx, cy))
	var d10 := _cell_dir(field, Vector2i(nx, cy))
	var d01 := _cell_dir(field, Vector2i(cx, ny))
	var d11 := _cell_dir(field, Vector2i(nx, ny))
	var d := d00 * ((1.0 - u) * (1.0 - v)) + d10 * (u * (1.0 - v)) + d01 * ((1.0 - u) * v) + d11 * (u * v)
	return d.normalized() if d.length_squared() > 1e-8 else Vector2.ZERO


func _cell_dir(field: PackedInt32Array, c: Vector2i) -> Vector2:
	var n := GameMap.N
	var d := field[c.y * n + c.x]
	if d <= 0 or d >= FIELD_INF:
		return Vector2.ZERO
	var best := d
	var bc := c
	for off: Vector2i in FIELD_OFFS:
		var q := c + off
		if q.x < 0 or q.y < 0 or q.x >= n or q.y >= n:
			continue
		var v := field[q.y * n + q.x]
		if v < best:
			best = v
			bc = q
	if bc == c:
		return Vector2.ZERO
	return (map.cell_center(bc) - map.cell_center(c)).normalized()


# Размеры и вклады сепарации: база = hitbox_radius типа (дефолт 0.9 = прежний BASE_SIZE).
func refresh_sizes() -> void:
	var mx := Balance.min_size
	var mc := 0.0
	for i in pos.size():
		var n := team_counts[team[i]] if team[i] == 1 else armies[army_of[i]].unit_count
		var d: UnitDef = defs()[utype[i]]
		var s := size_for_count(n, d.hitbox_radius)
		size[i] = s
		vis_size[i] = s
		var c := d.separation_radius if d.separation_radius >= 0.0 else s * Balance.sep_radius_factor
		_sep_contrib[i] = c
		mx = maxf(mx, s)
		mc = maxf(mc, c)
	_max_size = mx
	_max_sep_contrib = mc


func size_for_count(n: int, base: float = -1.0) -> float:
	var b := base if base >= 0.0 else Balance.base_size
	return clampf(b * sqrt(Balance.base_count / maxf(Balance.base_count, float(n))), Balance.min_size, b)


func _collect_dead() -> void:
	if not _hurt:
		return
	var died := false
	var i := pos.size() - 1
	while i >= 0:
		if hp[i] <= 0.0:
			death_pos.append(pos[i])
			death_team.append(team[i])
			_remove_at(i)
			died = true
		i -= 1
	if died:
		refresh_sizes()


var _struct_fields: Dictionary = {}


func invalidate_struct_fields() -> void:
	_struct_fields.clear()
	_pending_structs.clear()


func _struct_field(idx: int) -> PackedInt32Array:
	if idx < 0 or idx >= structures.size():
		return PackedInt32Array()
	if _struct_fields.has(idx):
		return _struct_fields[idx]
	if _fields_this_tick >= 1:
		if not _pending_structs.has(idx):
			_pending_structs.append(idx)
		return PackedInt32Array()
	var f := _compute_field(map.cell_of(structures[idx].pos), false)
	_struct_fields[idx] = f
	_fields_this_tick = 1
	return f


func _nearest_hostile_structure(p: Vector2) -> SimStructure:
	var best: SimStructure = null
	var best_d := INF
	for st in structures:
		if st.team != 0:
			continue
		var d := p.distance_to(st.pos)
		if d < best_d:
			best_d = d
			best = st
	return best


func _nearest_g(i: int, t: int, radius: float, coarse: bool) -> int:
	var p := pos[i]
	var head := _chead[t] if coarse else _fhead[t]
	var nxt := _cnext if coarse else _fnext
	var gw := COARSE_GW if coarse else FINE_GW
	var inv := 1.0 / COARSE_CELL if coarse else 1.0 / FINE_CELL
	var margin := COARSE_MARGIN if coarse else 0.0
	var box_r := radius + margin
	var best := -1
	var best_d2 := radius * radius
	var cx0 := clampi(int((p.x - box_r + HALF) * inv), 0, gw - 1)
	var cx1 := clampi(int((p.x + box_r + HALF) * inv), 0, gw - 1)
	var cy0 := clampi(int((p.y - box_r + HALF) * inv), 0, gw - 1)
	var cy1 := clampi(int((p.y + box_r + HALF) * inv), 0, gw - 1)
	var cx := cx0
	while cx <= cx1:
		var cy := cy0
		while cy <= cy1:
			var j := head[cy * gw + cx]
			while j >= 0:
				var d2 := (p - pos[j]).length_squared()
				if d2 < best_d2:
					best_d2 = d2
					best = j
					var bd := sqrt(d2) + margin
					cx1 = mini(cx1, clampi(int((p.x + bd + HALF) * inv), 0, gw - 1))
					cy1 = mini(cy1, clampi(int((p.y + bd + HALF) * inv), 0, gw - 1))
					cx0 = maxi(cx0, clampi(int((p.x - bd + HALF) * inv), 0, gw - 1))
					cy0 = maxi(cy0, clampi(int((p.y - bd + HALF) * inv), 0, gw - 1))
				j = nxt[j]
			cy += 1
		cx += 1
	return best


func _ensure_stats() -> void:
	if _stats_ready:
		return
	Balance.ensure_loaded()
	_stats_ready = true
	for d: UnitDef in defs():
		_t_speed.append(d.speed)
		_t_dmg.append(d.dmg)
		_t_range.append(d.attack_range)
		_t_acd.append(d.attack_cd)
		_t_siege.append(1 if d.siege else 0)
		_t_cc.append(d.counter_class)
		_t_pspd.append(d.projectile_speed)
		if d.separation_radius >= 0.0:
			_sep_explicit = true
	for k in 8:
		var ang := TAU * k / 8.0
		_slide_dirs.append(Vector2(cos(ang), sin(ang)))


func _rebuild_blocked() -> void:
	_blocked_for = map
	_blocked_cells.resize(GameMap.N * GameMap.N)
	if map == null:
		_blocked_cells.fill(0)
		return
	for i in GameMap.N * GameMap.N:
		var t := map.terrain[i]
		_blocked_cells[i] = 1 if (t == GameMap.T.WATER or t == GameMap.T.TREE or t == GameMap.T.ROCK) else 0


func _blocked(p: Vector2) -> bool:
	if map == null:
		return false
	if absf(p.x) > HALF - 1.0 or absf(p.y) > HALF - 1.0:
		return true
	return _blocked_cells[int((p.y + HALF) / GameMap.CELL) * GameMap.N + int((p.x + HALF) * 0.5)] != 0


func _init_unit(i: int, p: Vector2, t: int, a_id: int, type: int = 0) -> void:
	Balance.ensure_loaded()
	pos[i] = p
	prev_pos[i] = p
	vel[i] = Vector2.ZERO
	army_of[i] = a_id
	team[i] = t
	utype[i] = type
	var d: UnitDef = defs()[type]
	hp[i] = d.hp
	cd[i] = randf_range(0.0, Balance.attack_cd)
	has_aggro[i] = 0
	# Агро: явный тюнинг типа, иначе дефолт команды (игрок 9 / враг 7).
	aggro[i] = d.aggro_radius if d.aggro_radius >= 0.0 else (Balance.player_aggro if t == 0 else Balance.enemy_aggro)
	size[i] = d.hitbox_radius
	vis_size[i] = d.hitbox_radius
	_sep_contrib[i] = d.separation_radius if d.separation_radius >= 0.0 else d.hitbox_radius * Balance.sep_radius_factor
	team_counts[t] += 1


func _resize(n: int) -> void:
	# До первой агрегации все юниты активны (полный сим).
	active.resize(n)
	active.fill(1)
	pos.resize(n)
	prev_pos.resize(n)
	vel.resize(n)
	facing.resize(n)
	army_of.resize(n)
	slot_of.resize(n)
	team.resize(n)
	hp.resize(n)
	cd.resize(n)
	aggro_pos.resize(n)
	has_aggro.resize(n)
	aggro.resize(n)
	size.resize(n)
	vis_size.resize(n)
	utype.resize(n)
	_sep_cache.resize(n)
	_desired_cache.resize(n)
	_slide_mem.resize(n)
	_sep_contrib.resize(n)


func _reindex() -> void:
	var counters := PackedInt32Array()
	counters.resize(armies.size())
	for rank in 3:
		for i in pos.size():
			if team[i] != 0:
				continue
			var cl: int = defs()[utype[i]].counter_class
			var r := 2 if cl == 1 else (1 if cl == 2 else 0)
			if r != rank:
				continue
			slot_of[i] = counters[army_of[i]]
			counters[army_of[i]] += 1


func _remove_at(i: int) -> void:
	var last := pos.size() - 1
	team_counts[team[i]] -= 1
	if i != last:
		pos[i] = pos[last]
		prev_pos[i] = prev_pos[last]
		vel[i] = vel[last]
		facing[i] = facing[last]
		army_of[i] = army_of[last]
		slot_of[i] = slot_of[last]
		team[i] = team[last]
		hp[i] = hp[last]
		cd[i] = cd[last]
		aggro_pos[i] = aggro_pos[last]
		has_aggro[i] = has_aggro[last]
		aggro[i] = aggro[last]
		size[i] = size[last]
		vis_size[i] = vis_size[last]
		utype[i] = utype[last]
		_sep_cache[i] = _sep_cache[last]
		_desired_cache[i] = _desired_cache[last]
		_slide_mem[i] = _slide_mem[last]
		_sep_contrib[i] = _sep_contrib[last]
	active.resize(last)
	pos.resize(last)
	prev_pos.resize(last)
	vel.resize(last)
	facing.resize(last)
	army_of.resize(last)
	slot_of.resize(last)
	team.resize(last)
	hp.resize(last)
	cd.resize(last)
	aggro_pos.resize(last)
	has_aggro.resize(last)
	aggro.resize(last)
	size.resize(last)
	vis_size.resize(last)
	utype.resize(last)
	_sep_cache.resize(last)
	_desired_cache.resize(last)
	_sep_contrib.resize(last)
