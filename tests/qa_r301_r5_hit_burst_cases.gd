# tests/qa_r301_r5_hit_burst_cases.gd — R301 R5 M2-A3 用例体。
# 夹具：真实 SpaceGrid + WeaponBase 宿主 + 真 DamagePipeline + EF_HIT_BURST 词条，
# 候选含存活敌 / 阵亡敌 / exclude 主目标 / 非 Enemy 属性桩 / 树外节点（_pos_of 回退）。
# A3-1/A3-2 两臂（burst_pos_query_override 0/1）：票据 6 元组、dropped_dupe、上限截断、
# 关态直结后目标血量逐位相同。
extends RefCounted

const DamageQueueEntry := preload("res://scripts/core/damage/damage_queue_entry.gd")
const CENTER := Vector2(370.0, 640.0)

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


# 非 Enemy 候选桩（uid/dead/hitbox_r 经 .get 反射读——hb.handle else 路径）
class StubProps extends Node2D:
	var uid: int = 0
	var dead: bool = false
	var hitbox_r: float = 10.0


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _mk_enemy(p_uid: int, p_pos: Vector2, p_hp: float = 1.0e9) -> StubEnemy:
	var e := StubEnemy.new()
	e.uid = p_uid
	e.hitbox_r = 12.0
	e.hp = p_hp
	e.max_hp = p_hp
	e.position = p_pos
	tree.root.add_child(e)
	_nodes.append(e)
	return e


func _mk_stub(p_uid: int, p_pos: Vector2) -> StubProps:
	var s := StubProps.new()
	s.uid = p_uid
	s.position = p_pos
	tree.root.add_child(s)
	_nodes.append(s)
	return s


func _mk_grid() -> SpaceGrid:
	var g := SpaceGrid.new()
	g.configure(Vector2(720.0, 1280.0), 192.0, 64.0)
	return g


func _fill_grid(p_grid: SpaceGrid, p_with_stubs: bool) -> Array:
	# 插入序即候选序锚：A 存活近 / B 存活中 / C 阵亡 / [S 属性桩 / NT 树外回退] / EX 主目标。
	# 属性桩只进查询级夹具（Q1）——hb.handle 关态 else 分支的 ctx.target 是 Enemy 类型化
	# 字段，非 Enemy 候选会在赋值处中止整次 handle（既有代码边界，非本刀引入）
	var a := _mk_enemy(8110, Vector2(360.0, 640.0), 500.0)
	var b := _mk_enemy(8111, Vector2(430.0, 640.0), 500.0)
	var c := _mk_enemy(8112, Vector2(380.0, 600.0), 500.0)
	c.dead = true
	var ex := _mk_enemy(8115, Vector2(360.0, 700.0), 500.0)
	var items: Array = [a, b, c, ex]
	if p_with_stubs:
		var s := _mk_stub(8113, Vector2(300.0, 640.0))
		var nt := StubProps.new()                 # 不入树：_pos_of 回退 position
		nt.uid = 8114
		nt.position = Vector2(330.0, 640.0)
		_nodes.append(nt)
		items = [a, b, c, s, nt, ex]
	for it in items:
		p_grid.insert(it, 12.0)
	return items


func _mk_weapon(p_uid: int, p_grid: SpaceGrid, p_pipe: DamagePipeline) -> WeaponBase:
	var w := WeaponBase.new()
	w.uid = p_uid
	w.enemy_grid = p_grid
	w.damage_pipeline = p_pipe
	tree.root.add_child(w)
	_nodes.append(w)
	return w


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


func _tickets(p_pipe: DamagePipeline) -> Array:
	var out := []
	for i in p_pipe.queue_depth():
		var e: DamageQueueEntry = p_pipe._q_ring[(p_pipe._q_head + i) % p_pipe._q_ring.size()]
		out.append([e.kind, e.idem_key, e.enq_frame, e.source, e.crit, e.b_source_uid,
			e.b_target_uid, e.b_frame, e.b_base_atk, e.b_hit_flags, e.b_pos])
	return out


func _run_open_arm(p_pos_arm: int, p_weapon_uid: int) -> Dictionary:
	# 开态臂：burst_pos_query_override 两臂下同场同参 handle 一次，取票据序列
	_set_statics()
	DamagePipeline.settle_budget_override = 48
	trait_effect_hit_burst_script().set("burst_pos_query_override", p_pos_arm)
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(7)
	var grid := _mk_grid()
	var cands := _fill_grid(grid, false)
	var w := _mk_weapon(p_weapon_uid, grid, pipe)
	GameConfig.frame_stamp = 1800
	pipe.begin_frame(1800, true)
	var tb := TraitBase.new()
	tb.setup(_mk_hb_data())
	var tctx := _mk_ctx(w, cands[cands.size() - 1])
	tb.effect.handle(tb, tctx)
	var out := {"tickets": _tickets(pipe), "enq": int(pipe._stats.get("settle_enqueued", 0)),
		"hb_dupe": trait_effect_hit_burst_script().get("dropped_dupe")}
	pipe.end_frame()
	trait_effect_hit_burst_script().set("burst_pos_query_override", -1)
	return out


func trait_effect_hit_burst_script() -> GDScript:
	return load("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")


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


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"frame": GameConfig.frame_stamp, "posarm": int(
		trait_effect_hit_burst_script().get("burst_pos_query_override")),
		"dedupe": int(trait_effect_hit_burst_script().get("burst_dedupe_override")),
		"cap": int(trait_effect_hit_burst_script().get("burst_max_targets_override"))}
	print("── Q1 query_circle_pos 与 query_circle 同序同谓词 ──")
	_q1_query_pos()
	print("── Q2 开态票据两臂逐项相同 ──")
	_q2_open_arms()
	print("── Q3 去重与上限两臂 ──")
	_q3_dedupe_cap()
	print("── Q4 关态直结两臂目标血量相同 ──")
	_q4_closed_arms()
	_free_nodes()
	trait_effect_hit_burst_script().set("burst_pos_query_override", int(_saved["posarm"]))
	trait_effect_hit_burst_script().set("burst_dedupe_override", int(_saved["dedupe"]))
	trait_effect_hit_burst_script().set("burst_max_targets_override", int(_saved["cap"]))
	GameConfig.frame_stamp = int(_saved["frame"])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── Q1：query_circle_pos 返回序 == query_circle，位置 == 逐候选实时位 ──
func _q1_query_pos() -> void:
	var grid := _mk_grid()
	var cands := _fill_grid(grid, true)
	var q1: Array[Node2D] = grid.query_circle(CENTER, 90.0)
	var out := PackedVector2Array()
	var q2: Array[Node2D] = grid.query_circle_pos(CENTER, 90.0, out)
	_check("Q1 两查询返回序逐位相同（%d 候选）" % q1.size(), q1 == q2
		and q1.size() == out.size(), "%d vs %d" % [q1.size(), q2.size()])
	var ok := true
	var bad := ""
	for i in q2.size():
		var expect: Vector2 = (q2[i] as Node2D).global_position \
			if (q2[i] as Node2D).is_inside_tree() else (q2[i] as Node2D).position
		if out[i] != expect:
			ok = false
			bad = "i=%d %s vs %s" % [i, str(out[i]), str(expect)]
	_check("Q2 位置数组 == 逐候选 _pos_of（含树外 position 回退）", ok, bad)
	_check("Q2 候选含非 Enemy 桩与主目标（exclusion 由调用方处理）",
		q2.size() >= 5, "%d" % q2.size())


# ── Q2：burst_pos_query_override 0/1 两臂，票据 6 元组序列逐位相同 ──
func _q2_open_arms() -> void:
	# 同武器 uid（幂等键含 uid，两臂需同键）+ 各自独立管线实例
	var a := _run_open_arm(0, 4310)
	var b := _run_open_arm(-1, 4310)
	_check("Q2 两臂票据序列相同（%d 张 vs %d 张）"
		% [(a["tickets"] as Array).size(), (b["tickets"] as Array).size()],
		a["tickets"] == b["tickets"], "%s vs %s" % [str(a["tickets"]), str(b["tickets"])])
	_check("Q2 两臂 settle_enqueued 相同且 == 2（存活敌 A/B；阵亡与主目标被筛）",
		a["enq"] == b["enq"] and int(a["enq"]) == 2, str(a["enq"]))
	# 票据字段锚：kind/source/crit/hit_flags/b_frame 固定；b_pos 非零
	var t0: Array = (b["tickets"] as Array)[0]
	_check("Q2 票据 kind/source/crit/flags 锚",
		t0[0] == DamageQueueEntry.KIND_BURST and t0[3] == DamagePipeline.SOURCE_BURST
		and t0[4] == 0 and t0[9] == GameConst.HIT_IS_AOE_SECONDARY and t0[7] == 1800, str(t0))


# ── Q3：去重（同武器同帧二次 handle）与上限截断两臂 ──
func _q3_dedupe_cap() -> void:
	var hbs: GDScript = trait_effect_hit_burst_script()
	for arm in [0, -1]:
		hbs.set("burst_pos_query_override", arm)
		_set_statics()
		DamagePipeline.settle_budget_override = 48
		hbs.set("burst_dedupe_override", 1)
		var pipe := DamagePipeline.new()
		pipe.set_rng_seed(9)
		var grid := _mk_grid()
		var cands := _fill_grid(grid, false)
		var w := _mk_weapon(4330 + (0 if arm == 0 else 1), grid, pipe)
		GameConfig.frame_stamp = 1810
		pipe.begin_frame(1810, true)
		var tb := TraitBase.new()
		tb.setup(_mk_hb_data())
		tb.effect.handle(tb, _mk_ctx(w, cands[3]))
		var first_n := pipe.queue_depth()
		var dupe0: int = int(hbs.get("dropped_dupe"))
		# 同帧第二次 handle：候选全部撞本帧去重集——不新增票据、dropped_dupe +候选数
		tb.effect.handle(tb, _mk_ctx(w, cands[3]))
		var dupe1: int = int(hbs.get("dropped_dupe"))
		_check("Q3 臂 %d：同帧二次 handle 票据不增（首调 %d 张）" % [arm, first_n],
			pipe.queue_depth() == first_n, "%d" % pipe.queue_depth())
		_check("Q3 臂 %d：dropped_dupe 按候选数累计（+%d）" % [arm, first_n],
			dupe1 - dupe0 == first_n, "%d→%d" % [dupe0, dupe1])
		pipe.flush_queue()
		hbs.set("burst_max_targets_override", 2)
		GameConfig.frame_stamp = 1811
		pipe.begin_frame(1811, true)
		tb.effect.handle(tb, _mk_ctx(w, cands[3]))
		_check("Q3 臂 %d：上限 2 截断（票据恰 2 张）" % arm, pipe.queue_depth() == 2,
			"%d" % pipe.queue_depth())
		hbs.set("burst_max_targets_override", -1)
		pipe.end_frame()
	hbs.set("burst_dedupe_override", -1)


# ── Q4：关态（queue_on 假）两臂——直结分支目标血量逐位相同 ──
func _q4_closed_arms() -> void:
	var hps := []
	for arm in [0, -1]:
		trait_effect_hit_burst_script().set("burst_pos_query_override", arm)
		_set_statics()
		DamagePipeline.settle_budget_override = -2
		var pipe := DamagePipeline.new()
		pipe.set_rng_seed(11)
		var grid := _mk_grid()
		var cands := _fill_grid(grid, false)
		var w := _mk_weapon(4340 + (0 if arm == 0 else 1), grid, pipe)
		GameConfig.frame_stamp = 1820
		pipe.begin_frame(1820, true)
		var tb := TraitBase.new()
		tb.setup(_mk_hb_data())
		tb.effect.handle(tb, _mk_ctx(w, cands[3]))
		pipe.end_frame()
		hps.append([cands[0].hp, cands[1].hp, cands[2].hp, cands[3].hp])
	_check("Q4 关态两臂目标血量逐位相同", hps[0] == hps[1],
		"%s vs %s" % [str(hps[0]), str(hps[1])])
	trait_effect_hit_burst_script().set("burst_pos_query_override", -1)
