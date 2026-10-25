# tests/qa_r294_w9core_cases.gd
# R294 用例体。契约来源 = 验收 ①-④：
#   ① 原生对拍：native_available() 真时 NATIVE_QUERIES false/true 两臂 query_nearest/
#      query_arc 候选序列逐位等价（固定 seed 多几何×多查询点，r239_native_cases T2/T5
#      同式——live 三查询不走原生契约回归）；原生缺席 → 打印「原生缺席·回退臂」只跑
#      回退臂断言（不视为失败）。
#   ② 深载差量（deep_override=1，judge_skip_override 1 vs 0 两臂——不对关态断逐位）：
#      (a) 弧内候选恰等于 deep cap 夹具：两臂窗内命中总数相等（无损）∧ 跳拍臂
#          arc_judge_skip>0 ∧ arc_query_n 严格更低；(b) 候选>cap×拍数：跳拍臂命中总数
#          ≤对照臂（差量披露不断位）∧ arc_query_n 严格更低；(c) 消弹帽：深载单次查询
#          结算弹数 ≤min(候选,8)（帽口计数）；(d) 子斩槽池：第二窗起 _child_slot_news
#          零增长+复用计数>0+active≤16，child_slot_pool_enabled=false 回退臂旧 new+free；
#      (e) 镜像计量（CountingGrid 桩注入 mirror.enemy_grid，不经 stat_fills——镜像 tick
#          不置 _in_tick 恒走回退实查臂）：cooldown=0 驱动 1 执行拍（lod_beats=4），
#          缓存开=恰 1 次 query_nearest、缓存关=4 次。
#   ③ 关态零扰动：deep_override=0 且各 kill 开关全关 → arc_judge_skip==0 / 槽池计数口
#      零增长 / 镜像缓存关恒 4 实查；既有套件复跑另行直跑（simknives/r291/bench）。
#   ④ orbit_field 段数读口：deep_override=1/0 两态 24/6 与 64/12（虚线 13/26）；
#      boost 关档位逐位不变。
# 夹具：纯桩（无 main.tscn boot——SpaceGrid/ArcSlash/镜像/段数口全可合成驱动）；
# 固定 seed；收尾还原全部静态（PerfGovernor/WeaponBase/ArcSlash/MirrorImage/
# SimQueryShare/SpaceGrid.NATIVE_QUERIES）并释放夹具。
extends RefCounted

const DT := 1.0 / 60.0
const GRID_SIZE := Vector2(720.0, 1280.0)
const GRID_MARGIN := 192.0
# SimQueryShare 不挂 class_name（-s 不重扫类缓存）——按路径引用（simknives 同款）
const SimQueryShare = preload("res://scripts/combat/weapon/sim_query_share.gd")


# ── 桩 ──────────────────────────────────────────────────────────
class StubTarget extends Node2D:
	var uid: int = 0
	var dead: bool = false


class StubBullet extends ProjectileBase:
	var nulled := false

	func nullify() -> void:
		nulled = true


# W9 判定宿主桩（R291 StubJudgeHost 同款：命中管线三口全桩化零副作用）
class StubJudgeHost extends WeaponBase:
	var hits: int = 0

	func build_damage_context(_p_target: Node2D) -> DamageContext:
		hits += 1
		var ctx := DamageContext.new()
		ctx.base_atk = 1.0
		return ctx

	func inject_vuln_pool(_p_ctx: DamageContext, _p_target: Node2D) -> void:
		pass

	func _element_pool() -> Array[int]:
		return []


# 镜像内壳桩（不发拍——驱动 4 子拍全目标复核链）
class StubInner extends WeaponBase:
	var fired: int = 0

	func tick(_p_game_delta: float) -> void:
		pass

	func try_fire() -> bool:
		fired += 1
		return false


class StubPrism extends WeaponBase:
	pass


# 计数网格桩（qa_r293_simknives_cases.gd:52 同款）
class CountingGrid extends SpaceGrid:
	var nearest_calls: int = 0
	var circle_calls: int = 0

	func query_nearest(pos: Vector2, radius: float, exclude: Node2D) -> Node2D:
		nearest_calls += 1
		return super.query_nearest(pos, radius, exclude)

	func query_circle(pos: Vector2, radius: float) -> Array[Node2D]:
		circle_calls += 1
		return super.query_circle(pos, radius)


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _wd_counter: int = 0
var _saved_nq: bool = true


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(294)
	PerfGovernor.set_process(false)
	_p0_native_parity()
	_p1_judge_skip_delta()
	_p2_nullify_cap()
	await _p3_child_slot_pool()
	_p4_mirror_cache()
	await _p5_off_zero_drift()
	_p6_segment_counts()
	await _cleanup()


# ── P0 原生对拍 ─────────────────────────────────────────────────
func _p0_native_parity() -> void:
	print("── P0 原生对拍（query_nearest/query_arc 两臂逐位 / 缺席回退臂） ──")
	_saved_nq = SpaceGrid.NATIVE_QUERIES
	var nodes := _p0_layout()
	if not SpaceGrid.native_available():
		print("原生缺席·回退臂（FissionSpaceGrid 未注册——只跑回退臂断言，不视为失败）")
		SpaceGrid.NATIVE_QUERIES = false
		var grid := SpaceGrid.new()
		grid.configure(GRID_SIZE, GRID_MARGIN)
		grid.rebuild(nodes)
		var near_a := grid.query_nearest(Vector2(360.0, 640.0), 200.0, null)
		var near_b := grid.query_nearest(Vector2(360.0, 640.0), 200.0, null)
		_check("0f 回退臂：query_nearest 同参双跑同值（确定性）", near_a == near_b, "")
		var arc_a := grid.query_arc(Vector2(360.0, 640.0), 200.0, 0.0, PI * 0.5).duplicate()
		var arc_b := grid.query_arc(Vector2(360.0, 640.0), 200.0, 0.0, PI * 0.5).duplicate()
		_check("0g 回退臂：query_arc 同参双跑逐位（确定性）",
			_arrays_identical(arc_a, arc_b), "")
		_check("0h 回退臂：候选非空（夹具有效）", arc_a.size() > 0, "n=%d" % arc_a.size())
		_free_nodes(nodes)
		return
	# 两臂：NATIVE_QUERIES false / true（live 三查询不走原生——space_grid.gd:26 契约，
	# 两臂同走 GDScript 原体；true 臂 _native_on=true 实证开关定型面）
	SpaceGrid.NATIVE_QUERIES = false
	var g_off := SpaceGrid.new()
	g_off.configure(GRID_SIZE, GRID_MARGIN)
	g_off.rebuild(nodes)
	SpaceGrid.NATIVE_QUERIES = true
	var g_on := SpaceGrid.new()
	g_on.configure(GRID_SIZE, GRID_MARGIN)
	g_on.rebuild(nodes)
	_check("0a true 臂实例定型原生（_native_on=true——扩展注册生效）",
		bool(g_on._native_on), str(g_on._native_on))
	_check("0b false 臂不走原生（_native_on=false）", not bool(g_off._native_on), "")
	var points := [Vector2(360.0, 640.0), Vector2.ZERO, Vector2(100.0, 100.0),
		Vector2(720.0, 1280.0), Vector2(5000.0, 5000.0), Vector2(-300.0, -200.0)]
	var radii := [0.0, 30.0, 90.0, 260.0, 1600.0, -10.0]
	var near_bad := 0
	for p in points:
		for r in radii:
			if g_off.query_nearest(p, r, null) != g_on.query_nearest(p, r, null):
				near_bad += 1
	_check("0c query_nearest 两臂逐位等价（%d 点×%d 半径）" % [points.size(), radii.size()],
		near_bad == 0, "mismatches=%d" % near_bad)
	var dirs := [0.0, 1.2, -2.5]
	var halves := [0.05, PI / 6.0, PI * 0.5, PI]
	var arc_bad := 0
	var arc_nonempty := false
	for p in points:
		for r in [30.0, 260.0, 1600.0]:
			for d in dirs:
				for h in halves:
					var a := g_off.query_arc(p, r, d, h).duplicate()
					var b := g_on.query_arc(p, r, d, h).duplicate()
					if not _arrays_identical(a, b):
						arc_bad += 1
					if a.size() > 0:
						arc_nonempty = true
	_check("0d query_arc 两臂候选序列逐位等价（%d 点×3 半径×3 向×4 半角）" % points.size(),
		arc_bad == 0, "mismatches=%d" % arc_bad)
	_check("0e 弧候选非空（夹具有效）", arc_nonempty, "")
	_free_nodes(nodes)


func _free_nodes(p_nodes: Array[Node2D]) -> void:
	for n in p_nodes:
		if n != null and is_instance_valid(n):
			n.free()


func _p0_layout() -> Array[Node2D]:
	# 固定 seed 几何：随机散布 120 + 密集重叠 40（2 格内）——r239 T2 同式多几何面
	var rng := RandomNumberGenerator.new()
	rng.seed = 294
	var out: Array[Node2D] = []
	for i in range(120):
		var n := Node2D.new()
		n.position = Vector2(rng.randf_range(-100.0, 900.0), rng.randf_range(-100.0, 1400.0))
		n.name = "P0R%d" % i
		out.append(n)
	for i in range(40):
		var n2 := Node2D.new()
		n2.position = Vector2(80.0 + rng.randf_range(0.0, 40.0), 80.0 + rng.randf_range(0.0, 40.0))
		n2.name = "P0D%d" % i
		out.append(n2)
	for n3 in out:
		tree.root.add_child(n3)
	return out


func _arrays_identical(p_a: Array, p_b: Array) -> bool:
	if p_a.size() != p_b.size():
		return false
	for i in range(p_a.size()):
		if p_a[i] != p_b[i]:
			return false
	return true


# ── P1 深载跳拍差量（judge_skip_override 1 vs 0 两臂） ──────────────
func _p1_judge_skip_delta() -> void:
	print("── P1 深载跳拍差量（deep=1，override 1 vs 0 两臂） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = 1
	ArcSlash.judge_skip_override = -1
	# (a) 无损夹具：弧内候选 4 == deep cap 4（max_targets=8）
	var arm_skip := _judge_window_arm(1, 4, 3)
	var arm_ctrl := _judge_window_arm(0, 4, 3)
	_check("1a 无损夹具：两臂窗内命中总数相等（跳拍臂 %d / 对照臂 %d）"
		% [arm_skip["hits"], arm_ctrl["hits"]],
		arm_skip["hits"] == arm_ctrl["hits"],
		"skip=%d ctrl=%d" % [arm_skip["hits"], arm_ctrl["hits"]])
	_check("1b 跳拍臂 arc_judge_skip>0（跳拍在账）", arm_skip["skip"] > 0,
		"skip_n=%d" % arm_skip["skip"])
	_check("1c 跳拍臂 arc_query_n 严格更低（%d < %d）"
		% [arm_skip["queries"], arm_ctrl["queries"]],
		arm_skip["queries"] < arm_ctrl["queries"],
		"skip=%d ctrl=%d" % [arm_skip["queries"], arm_ctrl["queries"]])
	# (b) 差量披露夹具：候选 12 > cap 4 × 拍 3
	var arm_skip2 := _judge_window_arm(1, 12, 3)
	var arm_ctrl2 := _judge_window_arm(0, 12, 3)
	_check("1d 差量披露：跳拍臂命中总数 ≤ 对照臂（%d ≤ %d，不断位）",
		arm_skip2["hits"] <= arm_ctrl2["hits"],
		"skip=%d ctrl=%d" % [arm_skip2["hits"], arm_ctrl2["hits"]])
	_check("1e 差量夹具跳拍臂 arc_query_n 严格更低（%d < %d）"
		% [arm_skip2["queries"], arm_ctrl2["queries"]],
		arm_skip2["queries"] < arm_ctrl2["queries"],
		"skip=%d ctrl=%d" % [arm_skip2["queries"], arm_ctrl2["queries"]])
	_check("1f 对照臂语义有效（无跳拍 3 拍跨拍补偿全中 12）",
		arm_ctrl2["hits"] == 12, "hits=%d" % arm_ctrl2["hits"])


func _judge_window_arm(p_override: int, p_candidates: int, p_beats: int) -> Dictionary:
	# 单臂夹具：open_window 开真窗（window_left>0——生产执行拍口径）+ 直调 N 拍
	# _judge_arc；读命中数（宿主桩计数）/arc_query_n/arc_judge_skip 差量。
	ArcSlash.judge_skip_override = p_override
	var grid := SpaceGrid.new()
	grid.configure(GRID_SIZE, GRID_MARGIN)
	var live: Array[Node2D] = []
	for i in range(p_candidates):
		var t := StubTarget.new()
		t.uid = 300 + i
		t.position = Vector2(50.0 + 10.0 * float(i), 0.0)
		live.append(t)
		grid.insert(t, 20.0)
	var host := StubJudgeHost.new()
	var arc := ArcSlash.new()
	arc.weapon = host
	arc.enemy_grid = grid
	arc.slash_radius = 400.0
	arc.facing = 0.0
	arc.arc_deg = 360.0
	arc.max_targets = 8
	arc.open_window(0.0, Vector2.ZERO)
	var q0 := DebugStats.get_counter(&"arc_query_n")
	var s0 := DebugStats.get_counter(&"arc_judge_skip")
	for _i in range(p_beats):
		arc._judge_arc(Vector2.ZERO)
	var out := {
		"hits": host.hits,
		"queries": DebugStats.get_counter(&"arc_query_n") - q0,
		"skip": DebugStats.get_counter(&"arc_judge_skip") - s0,
	}
	arc.free()
	host.free()
	for t2 in live:
		t2.free()
	ArcSlash.judge_skip_override = -1
	return out


# ── P2 深载消弹帽 ────────────────────────────────────────────────
func _p2_nullify_cap() -> void:
	print("── P2 深载消弹帽（单次查询结算弹数 ≤ min(候选,8)） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = 1
	var r12 := _nullify_run(12)
	_check("2a 深载 12 候选 → 恰 8 结算（帽=min(12,8)）", r12["nulled"] == 8,
		"nulled=%d" % r12["nulled"])
	_check("2b 帽口计数披露（arc_nullify_cap += 4）", r12["capped"] == 4,
		"capped=%d" % r12["capped"])
	var r5 := _nullify_run(5)
	_check("2c 深载 5 候选（≤帽）→ 全 5 结算零截断",
		r5["nulled"] == 5 and r5["capped"] == 0,
		"nulled=%d capped=%d" % [r5["nulled"], r5["capped"]])
	PerfGovernor.deep_override = 0
	var r12o := _nullify_run(12)
	_check("2d 关态 12 候选 → 全 12 结算（不截断逐位）",
		r12o["nulled"] == 12 and r12o["capped"] == 0,
		"nulled=%d capped=%d" % [r12o["nulled"], r12o["capped"]])
	PerfGovernor.deep_override = 1


func _nullify_run(p_count: int) -> Dictionary:
	var grid := SpaceGrid.new()
	grid.configure(GRID_SIZE, GRID_MARGIN)
	var bullets: Array[StubBullet] = []
	for i in range(p_count):
		var b := StubBullet.new()
		b.team = 1
		b.position = Vector2(40.0 + 12.0 * float(i), 0.0)
		tree.root.add_child(b)
		bullets.append(b)
		grid.insert(b, 8.0)
	var arc := ArcSlash.new()
	arc.enemy_bullet_grid = grid
	arc.slash_radius = 400.0
	arc.facing = 0.0
	arc.arc_deg = 360.0
	var c0 := DebugStats.get_counter(&"arc_nullify_cap")
	arc._nullify_enemy_bullets(Vector2.ZERO, 1.0)
	var nulled := 0
	for b2 in bullets:
		if b2.nulled:
			nulled += 1
		b2.queue_free()
	arc.free()
	return {"nulled": nulled, "capped": DebugStats.get_counter(&"arc_nullify_cap") - c0}


# ── P3 子斩槽池 ─────────────────────────────────────────────────
func _p3_child_slot_pool() -> void:
	print("── P3 子斩槽池（复用/溢出/回退） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = 1
	ArcSlash.child_slot_pool_enabled = true
	var stats0: Dictionary = ArcSlash.child_slot_pool_stats()
	var host := StubJudgeHost.new()
	tree.root.add_child(host)
	var parent := ArcSlash.new()
	parent.weapon = host
	parent.enemy_grid = null                       # tick 内 _judge_arc 早退（零查询夹具）
	parent.transcended = true                      # 复用槽 spawn 全字段清零断言锚
	# 窗 1：新建入池
	parent._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	var child1: ArcSlash = parent._child_slashes[parent._child_slashes.size() - 1]
	var stats_open1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("3a 窗1 惰建入池（news+1 / hits+0 / active+1）",
		child1 != null and child1._slot_pooled
			and stats_open1["news"] - stats0["news"] == 1
			and stats_open1["hits"] - stats0["hits"] == 0
			and stats_open1["active"] - stats0["active"] == 1,
		str(stats_open1))
	for _i in range(24):
		parent.tick(DT, Vector2.ZERO)
	var stats1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("3b 窗1 闭 → 槽回池（free+1 / active 回基）",
		stats1["free"] - stats0["free"] == 1 and stats1["active"] == stats0["active"],
		str(stats1))
	# 窗 2：复用（污染 transcended 证明 spawn 全量重置）
	child1.transcended = false
	parent._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	var child2: ArcSlash = parent._child_slashes[parent._child_slashes.size() - 1]
	var stats2: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("3c 窗2 复用同实例（news 零增长 / hits+1）",
		child2 == child1 and stats2["news"] - stats1["news"] == 0
			and stats2["hits"] - stats1["hits"] == 1,
		str(stats2))
	_check("3d 复用槽 spawn 全字段清零（transcended 继承重置）",
		child2.transcended == true and child2.window_left > 0.0
			and child2._struck.is_empty(),
		"tc=%s wl=%.3f" % [str(child2.transcended), child2.window_left])
	_check("3e active ≤ CHILD_SLOT_MAX（%d ≤ %d）"
		% [ArcSlash.child_slot_pool_stats()["active"], ArcSlash.CHILD_SLOT_MAX],
		ArcSlash.child_slot_pool_stats()["active"] <= ArcSlash.CHILD_SLOT_MAX,
		str(ArcSlash.child_slot_pool_stats()))
	for _i in range(24):
		parent.tick(DT, Vector2.ZERO)
	# 溢出臂：池空且 active 钉满 → 旧 new+add_child 路径
	var drained: Array[ArcSlash] = []
	drained.append_array(ArcSlash._child_slots)
	ArcSlash._child_slots.clear()
	var act0: int = ArcSlash._child_slot_active
	ArcSlash._child_slot_active = ArcSlash.CHILD_SLOT_MAX
	var st_ov0: Dictionary = ArcSlash.child_slot_pool_stats()
	parent._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	var over: ArcSlash = parent._child_slashes[parent._child_slashes.size() - 1]
	var st_ov1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("3f 池空且满 → 溢出旧 new 路径（非池件+槽池计数口零增长）",
		over != null and not over._slot_pooled
			and st_ov1["news"] == st_ov0["news"] and st_ov1["hits"] == st_ov0["hits"],
		str(st_ov1))
	for _i in range(24):
		parent.tick(DT, Vector2.ZERO)
	await tree.process_frame                           # 溢出件 queue_free 冲刷
	_check("3g 溢出件窗闭 queue_free（旧披露路径）", not is_instance_valid(over), "")
	ArcSlash._child_slot_active = act0
	for slot in drained:
		slot.free()
	ArcSlash._child_slots.clear()
	# 回退臂：pool 关 → 旧 new+free 全路径（无扫描回收）
	ArcSlash.child_slot_pool_enabled = false
	var st_fb0: Dictionary = ArcSlash.child_slot_pool_stats()
	parent._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	var fb: ArcSlash = parent._child_slashes[parent._child_slashes.size() - 1]
	var st_fb1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("3h 回退臂子件走旧 new 路径（非池件+计数口零增长）",
		fb != null and not fb._slot_pooled
			and st_fb1["news"] == st_fb0["news"] and st_fb1["hits"] == st_fb0["hits"],
		str(st_fb1))
	for _i in range(24):
		parent.tick(DT, Vector2.ZERO)
	_check("3i 回退臂无回收扫描（窗闭后仍在活动链——旧口径）",
		parent._child_slashes.has(fb), "n=%d" % parent._child_slashes.size())
	parent._clear_children()
	await tree.process_frame
	_check("3j 回退臂 _clear_children 照旧释放", not is_instance_valid(fb), "")
	ArcSlash.child_slot_pool_enabled = true
	parent.free()
	host.queue_free()


# ── P4 镜像索敌缓存计量 ──────────────────────────────────────────
func _p4_mirror_cache() -> void:
	print("── P4 镜像索敌缓存（1 执行拍恰 1 实查 / 回退 4 次） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = 1
	MirrorImage.mirror_target_cache_enabled = true
	var grid := CountingGrid.new()
	grid.configure(GRID_SIZE, GRID_MARGIN)
	var e := StubTarget.new()
	e.uid = 700
	tree.root.add_child(e)
	e.position = Vector2(420.0, 640.0)
	var live: Array[Node2D] = [e]
	grid.rebuild(live)
	var inner := StubInner.new()
	var prism := StubPrism.new()
	var m := MirrorImage.new()
	tree.root.add_child(m)
	m.setup(_make_ballistic_data(), null, {"enemy_grid": grid})
	m.inner = inner
	m.prism = prism
	m.cooldown_left = 0.0
	WeaponBase.lod_dt_doubled = true
	WeaponBase.lod_beats = 4
	grid.nearest_calls = 0
	m.tick(DT)
	_check("4a 缓存开：1 执行拍（lod_beats=4）恰 1 次 query_nearest",
		grid.nearest_calls == 1, "calls=%d" % grid.nearest_calls)
	_check("4b 缓存开：4 子拍全开火复核（try_fire×4——子拍链同序在账）",
		inner.fired == 4, "fired=%d" % inner.fired)
	m.cooldown_left = 0.0
	MirrorImage.mirror_target_cache_enabled = false
	grid.nearest_calls = 0
	m.tick(DT)
	_check("4c 缓存关（回退臂）：同拍 4 次 query_nearest（逐子拍重查原行为）",
		grid.nearest_calls == 4, "calls=%d" % grid.nearest_calls)
	MirrorImage.mirror_target_cache_enabled = true
	WeaponBase.lod_dt_doubled = false
	WeaponBase.lod_beats = 2
	m.free()
	inner.free()
	prism.free()
	e.free()


# ── P5 关态零扰动 ────────────────────────────────────────────────
func _p5_off_zero_drift() -> void:
	print("── P5 关态零扰动（deep 关 + kill 开关全关 → 计数口零扰动） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = 0
	ArcSlash.judge_skip_override = -1
	ArcSlash.child_slot_pool_enabled = false
	MirrorImage.mirror_target_cache_enabled = false
	# 跳拍口：deep=0 且 override 自动 → 零跳拍；原帽跨拍补偿全中（10 候选 3 拍全中）
	var skip0 := DebugStats.get_counter(&"arc_judge_skip")
	var res := _judge_window_arm(-1, 10, 3)
	_check("5a 关态 arc_judge_skip 零增长",
		DebugStats.get_counter(&"arc_judge_skip") - skip0 == 0, "")
	_check("5b 关态原帽跨拍补偿（10 候选 3 拍全中——行为零位移）",
		res["hits"] == 10, "hits=%d" % res["hits"])
	# 槽池口：回退臂计数口零增长（_open_child_slash 不触池）
	var host := StubJudgeHost.new()
	tree.root.add_child(host)
	var parent := ArcSlash.new()
	parent.weapon = host
	var st0: Dictionary = ArcSlash.child_slot_pool_stats()
	parent._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	var fb: ArcSlash = parent._child_slashes[parent._child_slashes.size() - 1]
	var st1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("5c 关态槽池计数口零增长（kill 开关关——news/hits 差量 0）",
		fb != null and st1["news"] == st0["news"] and st1["hits"] == st0["hits"], str(st1))
	parent._clear_children()
	parent.free()
	host.queue_free()
	await tree.process_frame
	# 镜像缓存口：kill 关 + lod 开 → 恒 4 实查（与 4c 同式复核）
	var grid := CountingGrid.new()
	grid.configure(GRID_SIZE, GRID_MARGIN)
	var e := StubTarget.new()
	e.uid = 710
	tree.root.add_child(e)
	e.position = Vector2(420.0, 640.0)
	var live: Array[Node2D] = [e]
	grid.rebuild(live)
	var inner := StubInner.new()
	var prism := StubPrism.new()
	var m := MirrorImage.new()
	tree.root.add_child(m)
	m.setup(_make_ballistic_data(), null, {"enemy_grid": grid})
	m.inner = inner
	m.prism = prism
	m.cooldown_left = 0.0
	WeaponBase.lod_dt_doubled = true
	WeaponBase.lod_beats = 4
	grid.nearest_calls = 0
	m.tick(DT)
	_check("5d 关态镜像缓存关 → 恒 4 实查（缓存不生效=原查询率）",
		grid.nearest_calls == 4, "calls=%d" % grid.nearest_calls)
	m.free()
	inner.free()
	prism.free()
	e.free()
	WeaponBase.lod_dt_doubled = false
	WeaponBase.lod_beats = 2
	# 段数档：boost 关 → 常态档位（deep_override 残留无效化）
	PerfGovernor.deep_override = 1
	PerfGovernor.boost_override = 0
	_check("5e boost 关 → 段数档常态值（64/12/26 逐位不变）",
		OrbitField.ring_segment_count() == 64 and OrbitField.trail_segment_count() == 12
			and OrbitField.path_dash_count() == 26,
		"%d/%d/%d" % [OrbitField.ring_segment_count(), OrbitField.trail_segment_count(),
			OrbitField.path_dash_count()])
	PerfGovernor.boost_override = 1
	ArcSlash.child_slot_pool_enabled = true
	MirrorImage.mirror_target_cache_enabled = true


# ── P6 orbit_field 段数读口 ──────────────────────────────────────
func _p6_segment_counts() -> void:
	print("── P6 orbit_field 段数读口（deep 1/0 两态档位） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = 1
	_check("6a deep=1 → 实环 24 / 拖尾 6 / 虚线 13",
		OrbitField.ring_segment_count() == 24 and OrbitField.trail_segment_count() == 6
			and OrbitField.path_dash_count() == 13,
		"%d/%d/%d" % [OrbitField.ring_segment_count(), OrbitField.trail_segment_count(),
			OrbitField.path_dash_count()])
	PerfGovernor.deep_override = 0
	_check("6b deep=0 → 实环 64 / 拖尾 12 / 虚线 26（档位逐位）",
		OrbitField.ring_segment_count() == 64 and OrbitField.trail_segment_count() == 12
			and OrbitField.path_dash_count() == 26,
		"%d/%d/%d" % [OrbitField.ring_segment_count(), OrbitField.trail_segment_count(),
			OrbitField.path_dash_count()])


# ── 夹具/收尾 ───────────────────────────────────────────────────
func _make_ballistic_data() -> WeaponData:
	_wd_counter += 1
	var d := WeaponData.new()
	d.id = StringName("W_R294_%d" % _wd_counter)
	d.display_name = "R294 测试武器 %d" % _wd_counter
	d.form = GameConst.WeaponForm.BALLISTIC
	d.crit_rate = 0.0
	d.crit_dmg = 2.0
	d.hitbox_r = 6.0
	for _i in range(5):
		var ls := WeaponLevelStats.new()
		ls.base_atk = 10.0
		ls.rof = 5.0
		ls.cd = 0.25
		ls.pierce = 1
		ls.pellets = 1
		d.upgrade_table.append(ls)
	return d


func _cleanup() -> void:
	print("── 收尾（静态还原/夹具释放） ──")
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	PerfGovernor.set_deep_active(false)
	WeaponBase.lod_dt_doubled = false
	WeaponBase.lod_beats = 2
	ArcSlash.judge_skip_override = -1
	ArcSlash.child_slot_pool_enabled = true
	MirrorImage.mirror_target_cache_enabled = true
	SpaceGrid.NATIVE_QUERIES = _saved_nq
	SimQueryShare.reset_diag()
	for slot in ArcSlash._child_slots:
		if slot != null and is_instance_valid(slot):
			slot.free()
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0
	await tree.process_frame
	await tree.process_frame
	var total := _pass + _fail
	print("验收汇总：%d/%d 通过" % [_pass, total])
	if _fail > 0:
		print("失败明细：")
		for f in _failures:
			print("  - %s" % f)
