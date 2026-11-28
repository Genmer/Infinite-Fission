# tests/qa_r302_r3b_fix_cases.gd — R302 评审 R3b 修正批用例体（入口运行时加载）。
# C1：关态下迸裂的同步结算嵌套查询把共享候选缓冲改长时，外层循环按当前长度走完（同改前 for-in）。
# 夹具：真实 SpaceGrid + WeaponBase 宿主 + EF_HIT_BURST 词条 + 桩管线（桩的 resolve 里挪敌、
# 重建网格、再做一次嵌套查询）。I1：开态下白名单直结撞上同帧同键的占位结果时不计直结。
extends RefCounted

const CENTER := Vector2(370.0, 640.0)
const HP0 := 1.0e9

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _nodes: Array[Node] = []


class StubEnemy extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


class NestPipe extends RefCounted:
	# 头一次 resolve：把远处敌人挪迸裂半径内、重建网格、再做一次嵌套查询（改写共享候选缓冲）
	var grid: SpaceGrid = null
	var items: Array[Node2D] = []
	var far: Node2D = null
	var center := Vector2.ZERO
	var nested: bool = false
	var calls: Array = []                 # 每次结算的目标 uid

	func resolve(p_ctx: DamageContext) -> DamageResult:
		calls.append(p_ctx.target_uid)
		if nested and calls.size() == 1 and far != null:
			far.position = Vector2(380.0, 660.0)
			grid.rebuild(items)
			grid.query_circle(center, 90.0)
		if p_ctx.target != null:
			p_ctx.target.hp -= p_ctx.base_atk
		return null


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _mk_enemy(p_uid: int, p_pos: Vector2) -> StubEnemy:
	var e := StubEnemy.new()
	e.uid = p_uid
	e.hitbox_r = 12.0
	e.hp = HP0
	e.max_hp = HP0
	e.position = p_pos
	tree.root.add_child(e)
	_nodes.append(e)
	return e


func _mk_hb_data() -> TraitData:
	var d := TraitData.new()
	d.id = &"T_HB"
	d.pool = GameConst.PoolClass.MECH
	d.pool_id = &"hb_test"
	d.effect_id = &"EF_HIT_BURST"
	d.params = {"radius": 90.0}
	d.value = 1.0
	d.proc_chance = 1.0
	return d


func _mk_ctx(p_weapon: WeaponBase, p_target: Node2D) -> TraitContext:
	var c := TraitContext.new()
	c.event = GameConst.TraitEvent.ON_HIT
	c.weapon = p_weapon
	c.damage_ctx = DamageContext.make()
	c.damage_ctx.pos = CENTER
	c.damage_ctx.target = p_target
	c.damage_ctx.base_atk = 50.0
	return c


func _mk_dmg_ctx(p_src: int, p_target: Enemy, p_frame: int) -> DamageContext:
	var ctx := DamageContext.make()
	ctx.source_uid = p_src
	ctx.target = p_target
	ctx.target_uid = p_target.uid
	ctx.frame_stamp = p_frame
	ctx.base_atk = 1.0
	ctx.crit_chance = 0.0
	ctx.pos = p_target.position
	return ctx


func _set_statics() -> void:
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.queue_override = -1
	GameConfig.mobile_override = -1
	PerfGovernor.mode_override = -1


func _free_nodes() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()


# ── C1：关态嵌套查询把共享候选缓冲从 [A, B] 改成 [A, B, D] ──
func _run_burst(p_nested: bool) -> Dictionary:
	var pipe := NestPipe.new()
	pipe.nested = p_nested
	pipe.center = CENTER
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0, 64.0)
	var a := _mk_enemy(8210, Vector2(360.0, 640.0))
	var b := _mk_enemy(8211, Vector2(430.0, 640.0))
	var d := _mk_enemy(8212, Vector2(370.0, 860.0))
	var ex := _mk_enemy(8215, Vector2(370.0, 900.0))
	var items: Array[Node2D] = [a, b, d]
	grid.rebuild(items)
	pipe.grid = grid
	pipe.items = items
	pipe.far = d
	var w := WeaponBase.new()
	w.uid = 4410
	w.enemy_grid = grid
	w.damage_pipeline = pipe
	tree.root.add_child(w)
	_nodes.append(w)
	GameConfig.frame_stamp = 1900
	var n0 := grid.query_circle(CENTER, 90.0).size()
	var tb := TraitBase.new()
	tb.setup(_mk_hb_data())
	tb.effect.handle(tb, _mk_ctx(w, ex))
	return {"calls": pipe.calls.duplicate(), "a": a.hp, "b": b.hp, "d": d.hp, "n0": n0}


func _c1_buffer_grows() -> void:
	var plain := _run_burst(false)
	_check("C1 对照（无嵌套查询）：初次查询 %d 个候选、只结算 A、B" % int(plain["n0"]),
		int(plain["n0"]) == 2 and plain["calls"] == [8210, 8211]
		and float(plain["d"]) == HP0, str(plain))
	_free_nodes()
	var nest := _run_burst(true)
	_check("C1 关态嵌套查询把共享候选缓冲改长：外层循环继续走完新多出来的候选 D（同改前 for-in）",
		nest["calls"] == [8210, 8211, 8212] and float(nest["d"]) < HP0
		and float(nest["a"]) < HP0 and float(nest["b"]) < HP0, str(nest))
	_free_nodes()


# ── I1：开态白名单直结撞上同帧同键的占位结果 ──
func _i1_direct_fold_not_counted() -> void:
	_set_statics()
	DamagePipeline.queue_override = 1
	DamagePipeline.settle_budget_override = 48
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(3)
	var t := _mk_enemy(8310, Vector2(360.0, 640.0))
	var frame := 1910
	var src := 777010
	GameConfig.frame_stamp = frame
	pipe.begin_frame(frame, true)
	var ph: DamageResult = pipe.resolve(_mk_dmg_ctx(src, t, frame), DamagePipeline.SOURCE_PROJECTILE)
	var ds0 := int(pipe._stats.get("direct_settles", 0))
	var l0 := int(pipe._src_land_total[DamagePipeline.SOURCE_PROJECTILE])
	var dd0 := int(pipe._stats.get("dropped_dupe", 0))
	var r: DamageResult = pipe.resolve_direct(_mk_dmg_ctx(src, t, frame),
		DamagePipeline.SOURCE_PROJECTILE)
	var dd1 := int(pipe._stats.get("dropped_dupe", 0))
	_check("I1 白名单直结撞上同帧同键：折返占位结果、dropped_dupe +1",
		ph != null and r != null and r == ph and dd1 == dd0 + 1,
		"ph %s r==ph %s dropped_dupe +%d" % [str(ph != null), str(r == ph), dd1 - dd0])
	_check("I1 折返的那一次不计 direct_settles 与 _src_land_total",
		_ds(pipe) == ds0 and _land(pipe) == l0,
		"direct_settles +%d _src_land_total +%d" % [_ds(pipe) - ds0, _land(pipe) - l0])
	var r2: DamageResult = pipe.resolve_direct(_mk_dmg_ctx(src + 1, t, frame),
		DamagePipeline.SOURCE_PROJECTILE)
	_check("I1 对照：换一个 source_uid 的白名单直结照常计一次",
		r2 != null and _ds(pipe) == ds0 + 1 and _land(pipe) == l0 + 1,
		"direct_settles +%d _src_land_total +%d" % [_ds(pipe) - ds0, _land(pipe) - l0])
	pipe.end_frame()
	_free_nodes()


func _ds(p_pipe: DamagePipeline) -> int:
	return int(p_pipe._stats.get("direct_settles", 0))


func _land(p_pipe: DamagePipeline) -> int:
	return int(p_pipe._src_land_total[DamagePipeline.SOURCE_PROJECTILE])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"frame": GameConfig.frame_stamp, "queue": DamagePipeline.queue_override,
		"budget": DamagePipeline.settle_budget_override, "mobile": GameConfig.mobile_override,
		"mode": PerfGovernor.mode_override}
	print("── C1 迸裂循环：关态嵌套查询改长共享候选缓冲 ──")
	_c1_buffer_grows()
	print("── I1 白名单直结：同帧同键折返不计直结 ──")
	_i1_direct_fold_not_counted()
	_set_statics()
	DamagePipeline.queue_override = int(_saved["queue"])
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	GameConfig.mobile_override = int(_saved["mobile"])
	PerfGovernor.mode_override = int(_saved["mode"])
	GameConfig.frame_stamp = int(_saved["frame"])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
