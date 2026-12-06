# tests/qa_r301_arcshare_cases.gd — R301 包 A 第二轮用例体。
# 覆盖：A-T8 迸裂同目标去重（两臂逐位对照、跳过数 = 关态臂管线 dropped_dupe 增量、
# 顺延态下幂等闸仍折返、自动条件）/ A-T7 级联共享候选（两臂逐位对照 × 网格原生开关、
# 查询计数下降、空网格零查询、每拍重扫、自动条件）/ A-T9（上下文缓冲新建数、字段复位、
# 元素池世代缓存、两臂逐位对照、深载裁剪读口）。
# 夹具：真 OrbitWeapon + W9 .tres + 真 DamagePipeline + 真 SpaceGrid + 计数目标桩；
# 两臂各建一套同构世界，逐次结算记 [uid, 终值, 全局随机数哨兵]，逐元素相等才算相同。
extends RefCounted

const HitBurst := preload("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")
const MeleeBake := preload("res://scripts/render/melee_bake.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const DT := 1.0 / 60.0
const CENTER := Vector2(360.0, 640.0)
const SEED := 20261124
const BODY_TICKS := 21                          # 0.34s / DT 向上取整 = 一个窗被判定的拍数
const TICKS := 46
const JUDGED_TICKS := 2 * BODY_TICKS - 1


# 结算目标桩：继承 Enemy（DamageContext.target 硬类型为 Enemy——qa_r293_simknives 先例），
# uid/dead/hitbox_r/hp 用原生字段；take_result 只扣血记账，不走闪白/死亡广播。
class StubTarget extends Enemy:
	var trace = null                      # 共享结算轨迹（null = 不记）

	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if trace != null:
			trace.append([uid, p_r.final_value, randf()])
		if hp <= 0.0:
			dead = true


class CountGrid extends SpaceGrid:
	var q_circle: int = 0
	var q_arc: int = 0

	func query_circle(p_pos: Vector2, p_radius: float) -> Array[Node2D]:
		q_circle += 1
		return super(p_pos, p_radius)

	func query_arc(p_pos: Vector2, p_radius: float, p_dir: float, p_half: float) -> Array[Node2D]:
		q_arc += 1
		return super(p_pos, p_radius, p_dir, p_half)


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _w: OrbitWeapon = null
var _grid: CountGrid = null
var _pipe: DamagePipeline = null
var _targets: Array[StubTarget] = []
var _nodes: Array[Node2D] = []
var _trace: Array = []


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _stat(p_key: String) -> int:
	return int(_pipe._stats.get(p_key, 0))


func _layout_spread(p_i: int) -> Vector2:
	var ang := 2.399963 * float(p_i)
	var rad := 16.0 + 60.0 * sqrt(float(p_i) / 40.0)
	return CENTER + Vector2(cos(ang), sin(ang)) * rad


func _layout_cluster(p_i: int) -> Vector2:
	var ang := 2.399963 * float(p_i)
	return CENTER + Vector2(cos(ang), sin(ang)) * (38.0 * sqrt(float(p_i) / 8.0))


func _world(p_native: bool, p_layout: Callable, p_count: int) -> void:
	SpaceGrid.NATIVE_QUERIES = p_native
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(42)
	DamagePipeline.settle_budget_override = -2
	_grid = CountGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	_w = OrbitWeapon.new()
	_w.setup(load(W9_PATH), null, {"pipeline": _pipe, "enemy_grid": _grid})
	tree.root.add_child(_w)
	_targets.clear()
	_nodes.clear()
	_trace.clear()
	for i in range(p_count):
		var t := StubTarget.new()
		t.uid = 5000 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = p_layout.call(i)
		t.trace = _trace
		tree.root.add_child(t)
		_targets.append(t)
		_nodes.append(t)
	_grid.rebuild(_nodes)


func _teardown() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	_nodes.clear()
	if _w != null and is_instance_valid(_w):
		_w.free()
	_w = null
	_grid = null
	_pipe = null


func _trace_eq(p_a: Array, p_b: Array) -> bool:
	if p_a.size() != p_b.size():
		return false
	for i in range(p_a.size()):
		if p_a[i] != p_b[i]:
			return false
	return true


func _fmt(p_r: Dictionary) -> String:
	return "查询%d 填充%d 命中%d次 结算%d 折返%d 伤害%.6f 轨迹%d条" % [int(p_r.query_n), int(p_r.fills),
		int(p_r.hits), int(p_r.settles), int(p_r.dupes), float(p_r.dmg), (p_r.trace as Array).size()]


# 本体窗（半径 150）跑满 0.34s（BODY_TICKS 拍），到期那拍开三道同心子斩窗（半径 ×0.55），
# 逐拍挪动目标并重建网格（模拟 ④ 段）。有窗被判定的拍数 = 2×BODY_TICKS−1。
func _scenario(p_share: int, p_ctx_reuse: int, p_native: bool) -> Dictionary:
	_world(p_native, _layout_spread, 40)
	ArcSlash.cascade_share_override = p_share
	ArcSlash.ctx_reuse_override = p_ctx_reuse
	seed(SEED)
	var q0: int = DebugStats.get_counter(&"arc_query_n")
	var h0: int = DebugStats.get_counter(&"arc_slash_hit")
	var f0: int = ArcSlash.arc_share_fills
	for t in range(TICKS):
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		for i in range(_targets.size()):
			_targets[i].position = _layout_spread(i) \
				+ Vector2(sin(0.9 * t + 1.7 * i), cos(0.6 * t + 2.3 * i)) * 7.0
		_grid.rebuild(_nodes)
		if t == 0:
			_w._open_slash(0.0, CENTER)
		if t == BODY_TICKS - 1:                   # 本体窗到期的那一拍开子斩（与级联同拍）
			for k in range(3):
				_w.arc_slash._open_child_slash(CENTER, -0.6 + 0.6 * k, 0.5)
		_w._on_tick_post(DT)
	var dmg := 0.0
	for e in _trace:
		dmg += float(e[1])
	var out := {"trace": _trace.duplicate(), "dmg": dmg,
		"query_n": DebugStats.get_counter(&"arc_query_n") - q0,
		"hits": DebugStats.get_counter(&"arc_slash_hit") - h0,
		"fills": ArcSlash.arc_share_fills - f0,
		"dupes": _stat("dropped_dupe"), "settles": _stat("settles"),
		"native": _grid._native_on}
	_teardown()
	return out


# 同帧三次迸裂的发射体：三个互异直击目标（2k）、半径 80 重叠——P1 去重与 P5 上限共用
func _fire_three_bursts() -> void:
	var eff = HitBurst.new()
	var tb := TraitBase.new()
	var td := TraitData.new()
	td.value = 0.35
	td.params = {"radius": 80.0}
	tb.data = td
	tb.layers = 1
	for k in range(3):
		var direct: Node2D = _targets[2 * k]
		var tctx := TraitContext.new()
		tctx.event = GameConst.TraitEvent.ON_HIT
		tctx.weapon = _w
		tctx.target = direct
		tctx.damage_ctx = _w.build_damage_context(direct)
		eff.handle(tb, tctx)


# 同帧三次迸裂（三次直击目标互异、半径重叠）；p_budget <= 0 时管线置顺延态并多跑一拍冲刷。
func _burst_run(p_arm: int, p_budget: int) -> Dictionary:
	_world(true, _layout_cluster, 8)
	HitBurst.burst_dedupe_override = p_arm
	# 本用例测去重、不测上限：套件全程保帧开着，迸裂目标上限的默认档会截到 6，显式钉不限
	HitBurst.burst_max_targets_override = -1
	var skip0: int = HitBurst.dropped_dupe
	var trig0: int = DebugStats.get_counter(&"hit_burst_triggered")
	seed(SEED)
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	DamagePipeline.settle_budget_override = p_budget
	_fire_three_bursts()
	if p_budget >= 0:
		DamagePipeline.settle_budget_override = -2
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
	var dmg := 0.0
	for e in _trace:
		dmg += float(e[1])
	var out := {"trace": _trace.duplicate(), "dmg": dmg,
		"query_n": 0, "fills": 0, "hits": 0,
		"dupes": _stat("dropped_dupe"), "settles": _stat("settles"),
		"skipped": HitBurst.dropped_dupe - skip0,
		"triggered": DebugStats.get_counter(&"hit_burst_triggered") - trig0}
	DamagePipeline.settle_budget_override = -2
	_teardown()
	return out


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"mobile": GameConfig.mobile_override, "boost": PerfGovernor.boost_override,
		"deep": PerfGovernor.deep_override, "tier": PerfGovernor.load_tier_override,
		"native": SpaceGrid.NATIVE_QUERIES, "budget": DamagePipeline.settle_budget_override,
		"bake": MeleeBake.bake_override, "share": ArcSlash.cascade_share_override,
		"ctx": ArcSlash.ctx_reuse_override, "cut": ArcSlash.deep_cut_override,
		"burst": HitBurst.burst_dedupe_override, "frame": GameConfig.frame_stamp,
		"proc": PerfGovernor.is_processing()}
	PerfGovernor.set_process(false)
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = 0
	GameConfig.mobile_override = 1
	MeleeBake.bake_override = 0
	ArcSlash.deep_cut_override = -1
	print("── P1 A-T8 迸裂同目标去重 ──")
	_p1_burst()
	print("── P2 A-T7 级联共享候选 ──")
	_p2_cascade()
	print("── P3 A-T9 词条上下文缓冲 ──")
	_p3_ctx()
	print("── P4 A-T9 深载裁剪读口 ──")
	_p4_predicate()
	print("── P5 迸裂上限注入口 ──")
	_p5_burst_cap()
	print("── P6 A-O3 同武器同帧重复命中短路 ──")
	_p6_dup_skip()
	_cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func _p1_burst() -> void:
	for budget in [-2, 0]:
		var tag := "预算关" if budget < 0 else "顺延态"
		var off := _burst_run(0, budget)
		var on := _burst_run(1, budget)
		print("  [%s] 关态臂：%s" % [tag, _fmt(off)])
		print("  [%s] 去重臂：%s" % [tag, _fmt(on)])
		_check("P1 %s：两臂结算轨迹逐位相同（命中 uid 序列 / 终值 / 随机数哨兵）" % tag,
			_trace_eq(off.trace, on.trace), "关 %d 条 / 开 %d 条" % [(off.trace as Array).size(), (on.trace as Array).size()])
		_check("P1 %s：两臂管线总伤害逐位相同" % tag, off.dmg == on.dmg,
			"%.6f vs %.6f" % [float(off.dmg), float(on.dmg)])
		_check("P1 %s：两臂结算数、折返数、hit_burst_triggered 计数相同" % tag,
			off.settles == on.settles and off.dupes == on.dupes and off.triggered == on.triggered,
			"关 结算%d 折返%d 触发%d / 开 结算%d 折返%d 触发%d" % [int(off.settles), int(off.dupes),
			int(off.triggered), int(on.settles), int(on.dupes), int(on.triggered)])
		_check("P1 %s：关态臂确有被幂等闸折返的迸裂提交（夹具有效）" % tag, int(off.dupes) > 0,
			"折返 %d" % int(off.dupes))
		_check("P1 %s：去重臂跳过数 = 关态臂管线 dropped_dupe 增量" % tag,
			int(on.skipped) == int(off.dupes), "跳过 %d / 折返 %d" % [int(on.skipped), int(off.dupes)])
		_check("P1 %s：去重臂确实跳过了提交（settles 不增、仍发生过折返计数）" % tag,
			int(on.skipped) > 0 and int(on.settles) == int(off.settles), "")
	_world(true, _layout_cluster, 8)
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	var ctx_a: DamageContext = _w.build_damage_context(_targets[0])
	var ctx_b: DamageContext = _w.build_damage_context(_targets[0])
	var d0 := _stat("dropped_dupe")
	DamagePipeline.settle_budget_override = 0
	var r_a: DamageResult = _pipe.resolve(ctx_a)
	var r_b: DamageResult = _pipe.resolve(ctx_b)
	_check("P1 依赖前提：顺延态下同键首次 resolve 返回占位，第二次仍折返（同一占位、dropped_dupe +1）",
		r_a != null and r_b == r_a and _stat("dropped_dupe") == d0 + 1,
		"首次 %s / 二次 %s / 折返增量 %d" % [str(r_a != null), str(r_b == r_a), _stat("dropped_dupe") - d0])
	var ctx_c: DamageContext = _w.build_damage_context(_targets[1])
	var ctx_d: DamageContext = _w.build_damage_context(_targets[1])
	DamagePipeline.settle_budget_override = 1
	d0 = _stat("dropped_dupe")
	var r_c: DamageResult = _pipe.resolve(ctx_c)
	var r_d: DamageResult = _pipe.resolve(ctx_d)
	_check("P1 依赖前提：预算 1 下同键首次真结算，第二次仍折返（同一结果、dropped_dupe +1）",
		r_c != null and r_d == r_c and _stat("dropped_dupe") == d0 + 1, "")
	DamagePipeline.settle_budget_override = -2
	GameConfig.mobile_override = 1
	PerfGovernor.load_tier_override = 0
	HitBurst.burst_dedupe_override = -1
	var auto0: bool = HitBurst.dedupe_on()
	PerfGovernor.load_tier_override = 1
	var auto1: bool = HitBurst.dedupe_on()
	GameConfig.mobile_override = -1
	var auto_desk: bool = HitBurst.dedupe_on()
	HitBurst.burst_dedupe_override = 0
	var forced_off: bool = HitBurst.dedupe_on()
	HitBurst.burst_dedupe_override = 1
	var forced_on: bool = HitBurst.dedupe_on()
	HitBurst.burst_dedupe_override = -1
	GameConfig.mobile_override = 1
	PerfGovernor.load_tier_override = 0
	_check("P1 自动条件：手机档位 0 关、档位 1 开、桌面开档位也不开；开关 0 关 / 1 开",
		not auto0 and auto1 and not auto_desk and not forced_off and forced_on,
		"%s %s %s %s %s" % [auto0, auto1, auto_desk, forced_off, forced_on])
	_teardown()


func _p2_cascade() -> void:
	var expected_q_off := 0
	for native in [true, false]:
		var off := _scenario(0, 0, native)
		var on := _scenario(1, 0, native)
		var tag := "原生开" if native else "原生关"
		print("  [%s] 逐窗查询臂：%s" % [tag, _fmt(off)])
		print("  [%s] 共享候选臂：%s" % [tag, _fmt(on)])
		_check("P2 %s：夹具网格原生态与设定一致" % tag, bool(off.native) == native and bool(on.native) == native,
			"%s / %s" % [str(off.native), str(on.native)])
		_check("P2 %s：两臂结算轨迹逐位相同（命中 uid 序列 / 终值 / 随机数哨兵）" % tag,
			_trace_eq(off.trace, on.trace), "关 %d 条 / 开 %d 条" % [(off.trace as Array).size(), (on.trace as Array).size()])
		_check("P2 %s：两臂管线总伤害、命中次数、折返数逐位相同" % tag,
			off.dmg == on.dmg and off.hits == on.hits and off.dupes == on.dupes,
			"关 %s / 开 %s" % [_fmt(off), _fmt(on)])
		_check("P2 %s：共享臂 arc_query_n 相对逐窗查询臂下降 ≥ 50%%" % tag,
			int(on.query_n) * 2 <= int(off.query_n) and int(off.query_n) == 4 * BODY_TICKS,
			"%d → %d（逐窗应为 %d）" % [int(off.query_n), int(on.query_n), 4 * BODY_TICKS])
		_check("P2 %s：共享臂每个有窗判定的拍恰一次圆扫（_cascade_fresh 每拍入口清；子斩到期拍本体先扫、子斩复用）" % tag,
			int(on.fills) == JUDGED_TICKS and int(on.query_n) == JUDGED_TICKS,
			"填充 %d / 查询 %d / 应为 %d" % [int(on.fills), int(on.query_n), JUDGED_TICKS])
		_check("P2 %s：夹具有效——本体与子斩同拍同目标确有折返、命中数 > 0" % tag,
			int(off.dupes) > 0 and int(off.hits) > 0, _fmt(off))
	# 两个不同中心的本体窗 → 每拍两次填充
	_world(true, _layout_spread, 40)
	ArcSlash.cascade_share_override = 1
	seed(SEED)
	var f0: int = ArcSlash.arc_share_fills
	var q0: int = DebugStats.get_counter(&"arc_query_n")
	_w._open_slash(0.0, CENTER)
	_w._open_slash(0.0, CENTER + Vector2(40.0, 0.0))
	for t in range(10):
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		_w._on_tick_post(DT)
	_check("P2 不同中心的本体窗各扫各的：10 拍 2 窗 = 20 次圆扫",
		ArcSlash.arc_share_fills - f0 == 20 and DebugStats.get_counter(&"arc_query_n") - q0 == 20,
		"填充 %d / 查询 %d" % [ArcSlash.arc_share_fills - f0, DebugStats.get_counter(&"arc_query_n") - q0])
	_teardown()
	# 空网格：共享臂零查询；逐窗查询臂照常发查询
	var empty := {}
	for arm in [0, 1]:
		_world(true, _layout_spread, 0)
		ArcSlash.cascade_share_override = arm
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		_w._open_slash(0.0, CENTER)
		_w._on_tick_post(DT)
		empty[arm] = {"c": _grid.q_circle, "a": _grid.q_arc}
		_teardown()
	_check("P2 空网格：共享臂零查询（逐窗查询臂仍发 %d 次弧查询）" % int((empty[0] as Dictionary).a),
		int((empty[1] as Dictionary).c) == 0 and int((empty[1] as Dictionary).a) == 0
			and int((empty[0] as Dictionary).a) > 0, str(empty))
	# 自动条件
	_world(true, _layout_spread, 8)
	_w._open_slash(0.0, CENTER)
	ArcSlash.cascade_share_override = -1
	var slash: ArcSlash = _w.arc_slash
	PerfGovernor.load_tier_override = 1
	var a_nat: bool = slash._cascade_share_on(_w)          # 原生网格：负优化，不开
	SpaceGrid.NATIVE_QUERIES = false
	var g2 := CountGrid.new()
	g2.configure(Vector2(720.0, 1280.0), 192.0)
	slash.enemy_grid = g2
	PerfGovernor.load_tier_override = 0
	var a_t0: bool = slash._cascade_share_on(_w)
	PerfGovernor.load_tier_override = 1
	var a_t1: bool = slash._cascade_share_on(_w)
	GameConfig.mobile_override = -1
	var a_desk: bool = slash._cascade_share_on(_w)
	GameConfig.mobile_override = 1
	PerfGovernor.load_tier_override = 0
	ArcSlash.cascade_share_override = 0
	var f_off: bool = slash._cascade_share_on(_w)
	ArcSlash.cascade_share_override = 1
	var f_on: bool = slash._cascade_share_on(_w)
	ArcSlash.cascade_share_override = -1
	_check("P2 自动条件：手机档位≥1 且网格非原生才开（原生开 / 档位 0 / 桌面 均关）；开关 0 关 / 1 开",
		not a_nat and not a_t0 and a_t1 and not a_desk and not f_off and f_on,
		"原生开=%s 档位0=%s 档位1=%s 桌面=%s 强关=%s 强开=%s" % [a_nat, a_t0, a_t1, a_desk, f_off, f_on])
	_teardown()


func _p3_ctx() -> void:
	var off := _scenario(0, 0, true)
	var on := _scenario(0, 1, true)
	_check("P3 两臂逐位相同：词条上下文缓冲关 / 开（命中 uid 序列 / 终值 / 随机数哨兵）",
		_trace_eq(off.trace, on.trace), "关 %d 条 / 开 %d 条" % [(off.trace as Array).size(), (on.trace as Array).size()])
	_check("P3 两臂管线总伤害、折返数逐位相同", off.dmg == on.dmg and off.dupes == on.dupes, "")
	_world(true, _layout_spread, 40)
	ArcSlash.ctx_reuse_override = 1
	_w._open_slash(0.0, CENTER)
	var slash: ArcSlash = _w.arc_slash
	slash._reuse_cur = true                  # 复用门在 _judge_arc 置位；本块直调 _slash_hit，手动置门
	var extra: Array[StubTarget] = []
	for i in range(50):
		var t := StubTarget.new()
		t.uid = 9000 + i
		tree.root.add_child(t)
		extra.append(t)
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	var n0: int = ArcSlash._tctx_news
	var e0: int = ArcSlash._elem_news
	var s0: int = _stat("settles")
	for t in extra:
		slash._slash_hit(t, CENTER)
	_check("P3(a) 同一窗连续命中 50 次：TraitContext 新建数 ≤ 2（实测 %d）" % (ArcSlash._tctx_news - n0),
		ArcSlash._tctx_news - n0 <= 2 and _stat("settles") == s0 + 50,
		"新建 %d / 结算 %d" % [ArcSlash._tctx_news - n0, _stat("settles") - s0])
	_check("P3 元素池按词条世代缓存：50 次命中只重取 1 次（实测 %d）" % (ArcSlash._elem_news - e0),
		ArcSlash._elem_news - e0 == 1, "重取 %d" % (ArcSlash._elem_news - e0))
	var gen: TraitStack = _w.trait_stack
	gen.runtime_generation += 1
	slash._slash_hit(extra[0], CENTER)
	_check("P3 词条世代 +1 后元素池重取一次", ArcSlash._elem_news - e0 == 2, "重取 %d" % (ArcSlash._elem_news - e0))
	var c2: TraitContext = slash._hit_ctx_acquire()
	# acquire 只清 _slash_hit 不会覆写的 7 项；event/weapon/melee/target/damage_ctx/host_elements
	# 六项在 _slash_hit 里无条件覆写（arc_slash.gd _hit_ctx_acquire 注释同口径）
	var clean: bool = c2.projectile == null and c2.beam == null and c2.game_delta == 0.0 \
		and c2.split_request.is_empty() and c2.attach_request.is_empty() \
		and c2.melee_split_request.is_empty() and c2.attach_requests.is_empty()
	_check("P3 复用取缓冲清 7 项（其余 6 项 _slash_hit 无条件覆写）", clean, "")
	_check("P3 缓冲里上一份上下文未被留引用 → 复用同一对象（引用计数已回到 1）", c2 == slash._hit_ctx, "")
	for t in extra:
		t.free()
	_teardown()
	# 词条留了引用（引用计数 > 1）→ 不复用，新建
	_world(true, _layout_spread, 40)
	ArcSlash.ctx_reuse_override = 1
	_w._open_slash(0.0, CENTER)
	slash = _w.arc_slash
	slash._reuse_cur = true                  # 同上：直调路径手动置复用门
	var held := StubTarget.new()
	held.uid = 9500
	tree.root.add_child(held)
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	n0 = ArcSlash._tctx_news
	slash._slash_hit(held, CENTER)
	var keep: TraitContext = slash._hit_ctx
	slash._slash_hit(held, CENTER)
	_check("P3 上一份上下文被外部留引用时不复用（新建数 +1）", ArcSlash._tctx_news == n0 + 2
		and slash._hit_ctx != keep, "新建 %d" % (ArcSlash._tctx_news - n0))
	held.free()
	_teardown()


func _p4_predicate() -> void:
	_world(true, _layout_spread, 8)
	_w._open_slash(0.0, CENTER)
	var slash: ArcSlash = _w.arc_slash
	PerfGovernor.load_tier_override = -1             # 不钉档位，让 deep_override 生效
	GameConfig.mobile_override = -1
	PerfGovernor.deep_override = 1
	slash._nullify_ctr = 0
	var fold_desk: float = slash._nullify_fold(0.3)
	var due_a: bool = slash._nullify_due()
	var due_b: bool = slash._nullify_due()
	_check("P4 桌面 deep_override=1：跳拍门开、半频折算 1−(1−p)²、消弹查询隔拍（先假后真）——与改前一致",
		slash._judge_skip_due() and is_equal_approx(fold_desk, 1.0 - 0.7 * 0.7) and not due_a and due_b,
		"跳拍 %s 折算 %.4f due %s %s" % [slash._judge_skip_due(), fold_desk, due_a, due_b])
	PerfGovernor.deep_override = 0
	slash._nullify_ctr = 0
	_check("P4 桌面 deep_override=0：三处读口全关——与改前一致",
		not slash._judge_skip_due() and slash._nullify_fold(0.3) == 0.3 and slash._nullify_due()
			and slash._nullify_ctr == 0, "")
	PerfGovernor.deep_override = -1
	GameConfig.mobile_override = 1
	PerfGovernor.load_tier_override = 1
	slash._nullify_ctr = 0
	var a1: bool = slash._nullify_due()
	var b1: bool = slash._nullify_due()
	_check("P4 手机档位 1（自动）：读口仍读 deep_load、三处全关——默认不改命中口径",
		not PerfGovernor.deep_load() and not slash._judge_skip_due()
			and slash._nullify_fold(0.3) == 0.3 and a1 and b1, "")
	ArcSlash.deep_cut_override = 0
	slash._nullify_ctr = 0
	_check("P4 回退开关 deep_cut_override=0：档位 1 三处读口读 deep_load（全关）",
		not slash._judge_skip_due() and slash._nullify_fold(0.3) == 0.3 and slash._nullify_due(), "")
	ArcSlash.deep_cut_override = 1
	slash._nullify_ctr = 0
	var a2: bool = slash._nullify_due()
	var b2: bool = slash._nullify_due()
	_check("P4 读口迁移 deep_cut_override=1：手机档位 1 三处读口改读 weapon_lod_on（开，待拍板）",
		slash._judge_skip_due() and is_equal_approx(slash._nullify_fold(0.3), 1.0 - 0.7 * 0.7)
			and not a2 and b2, "")
	GameConfig.mobile_override = -1
	_check("P4 读口迁移 deep_cut_override=1：不分平台（桌面钉档位 1 也开）",
		slash._judge_skip_due(), "")
	ArcSlash.deep_cut_override = -1
	_check("P4 桌面钉档位 1：三处读口仍关",
		not slash._judge_skip_due() and slash._nullify_fold(0.3) == 0.3 and slash._nullify_due(), "")
	GameConfig.mobile_override = 1
	PerfGovernor.load_tier_override = 3
	_check("P4 手机档位 3：读口开（与改前 deep_load 一致）", slash._judge_skip_due()
		and is_equal_approx(slash._nullify_fold(0.3), 1.0 - 0.7 * 0.7), "")
	PerfGovernor.load_tier_override = 0
	_teardown()


func _p5_burst_cap() -> void:
	# 上限口语义：同武器同帧跨迸裂调用累计（一次命中可挂多道迸裂词条，按单次调用计数
	# 会让总上限翻倍）；去重跳过与幂等闸折返都不算真结算。cap=-1 时 8 目标簇 3 次迸裂
	# 合计真结算 7（直击主目标 0 由首爆覆盖，后续两爆全为同帧同键折返）。
	for cap in [-1, 5, 1]:
		_world(true, _layout_cluster, 8)
		HitBurst.burst_dedupe_override = 0
		HitBurst.burst_max_targets_override = cap
		seed(SEED)
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		var s0: int = _stat("settles")
		_fire_three_bursts()
		var settled: int = _stat("settles") - s0
		if cap < 0:
			_check("P5 cap=-1（不限）：3 次迸裂合计真结算 8（每只各结一次：后爆直击目标=前爆被排除者）",
				settled == 8, "实测 %d" % settled)
		else:
			_check("P5 cap=%d：3 次迸裂合计真结算 = cap（同武器同帧跨调用累计）" % cap,
				settled == cap, "实测 %d" % settled)
		HitBurst.burst_max_targets_override = -1
		_teardown()
	# 换帧清零：同武器下一帧上限重新可用
	_world(true, _layout_cluster, 8)
	HitBurst.burst_dedupe_override = 0
	HitBurst.burst_max_targets_override = 1
	seed(SEED)
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	var s1: int = _stat("settles")
	_fire_three_bursts()
	var f1: int = _stat("settles") - s1
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	s1 = _stat("settles")
	_fire_three_bursts()
	var f2: int = _stat("settles") - s1
	_check("P5 换帧清零：帧 1 真结算 1、帧 2 再 1（同武器跨帧各占上限）", f1 == 1 and f2 == 1,
		"帧1 %d / 帧2 %d" % [f1, f2])
	HitBurst.burst_max_targets_override = -1
	_teardown()


func _dup_scenario(p_skip: int) -> Dictionary:
	# 本体窗到期拍同拍开 3 道子斩（与 _scenario 同构）：子斩们同拍同目标 → 同武器同帧重复命中
	_world(true, _layout_spread, 40)
	ArcSlash.cascade_share_override = 0
	ArcSlash.ctx_reuse_override = 0
	ArcSlash.dup_hit_skip = p_skip
	seed(SEED)
	var h0: int = DebugStats.get_counter(&"arc_slash_hit")
	var k0: int = DebugStats.get_counter(&"arc_dup_skip")
	for t in range(TICKS):
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		for i in range(_targets.size()):
			_targets[i].position = _layout_spread(i) \
				+ Vector2(sin(0.9 * t + 1.7 * i), cos(0.6 * t + 2.3 * i)) * 7.0
		_grid.rebuild(_nodes)
		if t == 0:
			_w._open_slash(0.0, CENTER)
		if t == BODY_TICKS - 1:
			for k in range(3):
				_w.arc_slash._open_child_slash(CENTER, -0.6 + 0.6 * k, 0.5)
		_w._on_tick_post(DT)
	var dmg := 0.0
	for e in _trace:
		dmg += float(e[1])
	var out := {"trace": _trace.duplicate(), "dmg": dmg, "query_n": 0, "fills": 0,
		"hits": DebugStats.get_counter(&"arc_slash_hit") - h0,
		"skips": DebugStats.get_counter(&"arc_dup_skip") - k0,
		"dupes": _stat("dropped_dupe"), "settles": _stat("settles")}
	ArcSlash.dup_hit_skip = 0
	_teardown()
	return out


func _p6_dup_skip() -> void:
	var off := _dup_scenario(0)
	var on := _dup_scenario(1)
	print("  [关] %s" % _fmt(off))
	print("  [开] %s" % _fmt(on))
	_check("P6 夹具有效——关态臂本体与子斩同拍同目标确有重复命中（幂等闸折返 > 0）",
		int(off.dupes) > 0 and int(off.skips) == 0, _fmt(off))
	_check("P6 两臂结算轨迹逐位相同（命中 uid 序列 / 终值 / 随机数哨兵）",
		_trace_eq(off.trace, on.trace), "关 %d 条 / 开 %d 条" % [(off.trace as Array).size(), (on.trace as Array).size()])
	_check("P6 两臂管线总伤害、真结算数逐位相同（重复命中本就零伤害）",
		off.dmg == on.dmg and off.settles == on.settles,
		"关 结算%d / 开 结算%d" % [int(off.settles), int(on.settles)])
	_check("P6 开态少跑的命中链次数 = 短路计数（arc_dup_skip）",
		int(on.skips) > 0 and int(on.hits) + int(on.skips) == int(off.hits),
		"关 命中%d / 开 命中%d 短路%d" % [int(off.hits), int(on.hits), int(on.skips)])
	_check("P6 开态幂等闸折返数随之下降", int(on.dupes) < int(off.dupes),
		"关 折返%d / 开 折返%d" % [int(off.dupes), int(on.dupes)])
	# 换帧清零 + 另一把武器（另一实例）同帧同目标不短路
	_world(true, _layout_cluster, 1)
	ArcSlash.dup_hit_skip = 1
	var w2 := OrbitWeapon.new()
	w2.setup(load(W9_PATH), null, {"pipeline": _pipe, "enemy_grid": _grid})
	tree.root.add_child(w2)
	var hits: Array[int] = []
	var skips: Array[int] = []
	var w2hits: Array[int] = []
	for f in range(2):
		GameConfig.frame_stamp += 1
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		var h0: int = DebugStats.get_counter(&"arc_slash_hit")
		var k0: int = DebugStats.get_counter(&"arc_dup_skip")
		_w._open_slash(0.0, CENTER)
		_w._open_slash(0.0, CENTER)              # 同武器第二道窗：同帧同目标 → 短路
		_w._on_tick_post(DT)
		hits.append(DebugStats.get_counter(&"arc_slash_hit") - h0)
		skips.append(DebugStats.get_counter(&"arc_dup_skip") - k0)
		var h1: int = DebugStats.get_counter(&"arc_slash_hit")
		var k1: int = DebugStats.get_counter(&"arc_dup_skip")
		w2._open_slash(0.0, CENTER)
		w2._on_tick_post(DT)
		w2hits.append(DebugStats.get_counter(&"arc_slash_hit") - h1)
		skips[f] += DebugStats.get_counter(&"arc_dup_skip") - k1
	_check("P6 换帧清零：两帧各「首发 1 次命中链 + 第二道窗短路 1 次」",
		hits[0] == 1 and hits[1] == 1 and skips[0] == 1 and skips[1] == 1,
		"命中 %s / 短路 %s" % [str(hits), str(skips)])
	_check("P6 另一把武器（另一实例）同帧同目标不短路——各帧照常跑命中链",
		w2hits[0] >= 1 and w2hits[1] >= 1, "另一把命中 %s" % str(w2hits))
	w2.free()
	_teardown()
	# 自动条件
	_world(true, _layout_spread, 8)
	_w._open_slash(0.0, CENTER)
	var slash: ArcSlash = _w.arc_slash
	ArcSlash.dup_hit_skip = -1
	PerfGovernor.load_tier_override = 1
	var a_t1: bool = slash._dup_skip_on()
	PerfGovernor.load_tier_override = 2
	var a_t2: bool = slash._dup_skip_on()
	GameConfig.mobile_override = -1
	var a_desk: bool = slash._dup_skip_on()
	GameConfig.mobile_override = 1
	ArcSlash.dup_hit_skip = 0
	var f_off: bool = slash._dup_skip_on()
	ArcSlash.dup_hit_skip = 1
	var f_on: bool = slash._dup_skip_on()
	_check("P6 自动条件：手机档位 1 关、档位 2 开、桌面开档位也不开；开关 0 关 / 1 开",
		not a_t1 and a_t2 and not a_desk and not f_off and f_on,
		"档位1=%s 档位2=%s 桌面=%s 强关=%s 强开=%s" % [a_t1, a_t2, a_desk, f_off, f_on])
	ArcSlash.dup_hit_skip = 0
	PerfGovernor.load_tier_override = 0
	_teardown()


func _cleanup() -> void:
	GameConfig.mobile_override = int(_saved.mobile)
	PerfGovernor.boost_override = int(_saved.boost)
	PerfGovernor.deep_override = int(_saved.deep)
	PerfGovernor.load_tier_override = int(_saved.tier)
	SpaceGrid.NATIVE_QUERIES = bool(_saved.native)
	DamagePipeline.settle_budget_override = int(_saved.budget)
	MeleeBake.bake_override = int(_saved.bake)
	ArcSlash.cascade_share_override = int(_saved.share)
	ArcSlash.ctx_reuse_override = int(_saved.ctx)
	ArcSlash.deep_cut_override = int(_saved.cut)
	HitBurst.burst_dedupe_override = int(_saved.burst)
	HitBurst.burst_max_targets_override = -1
	HitBurst._cap_settled = 0
	ArcSlash.dup_hit_skip = 0
	ArcSlash._dup_frame = -1
	ArcSlash._dup_map.clear()
	GameConfig.frame_stamp = int(_saved.frame)
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0
	PerfGovernor.set_process(bool(_saved.proc))
