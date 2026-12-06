# tests/qa_r303_caps_count_cases.gd —— 迸裂目标上限默认值 + 活跃敌数回归用例体（入口运行时加载）。
# A 迸裂目标上限：真实 SpaceGrid + WeaponBase 宿主 + 真 DamagePipeline + EF_HIT_BURST 词条；
#   候选是直接实例化的 Enemy 子类桩（不经敌池取出，不计活跃敌数）。直结、入队两条路径同表对拍。
# B 活跃敌数：自建 EnemyPool（enemy.tscn），含贴图桶 host 落桶 reparent 与整池释放。
# C 满载门 / 顿帧密集场：改读活跃敌数后的门限、滞回与源级锚。
# D 同屏敌上限：读口在保帧开/关、各降载档位、深载闩、注入口下的取值；保帧开自第一个 tick 起
#   40 封顶、超帽留队不丢失。
#   D4 Boss 优先入队：保帧开 → 排队首；保帧关 → 仍排队尾（不看深载闩）。
extends RefCounted

const HitBurst := preload("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")
const SCENE_ENEMY := "res://scenes/combat/enemies/enemy.tscn"
const SCENE_BUCKET_HOST := "res://scripts/core/tex_bucket_host.gd"
const ENEMY_PREWARM := 128                   # 敌池预热数（balance_tables pool_prewarm.enemy）
const HP0 := 1.0e9
const RADIUS := 20.0                         # A5 去重夹具的迸裂半径
const P1 := Vector2(350.0, 640.0)            # A5 第一次迸裂落点
const P2 := Vector2(398.0, 640.0)            # A5 第二次迸裂落点
const XC := Vector2(352.0, 400.0)            # 簇 X 圆心
const YC := Vector2(352.0, 1000.0)           # 簇 Y 圆心（与簇 X 相距 600）
const RADIUS_RING := 90.0                    # 八敌环的迸裂半径
const EXPECTED_CASES := 115                  # A 35 + B 29 + C 17 + D 32 + Z 2

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved := {}
var _nodes: Array[Node] = []                 # A 段临时节点（桩敌/宿主武器/排除项）
var _big: EnemyPool = null                   # 预热 128 件的敌池（B1/B2/C1/C2 共用）
var _live0: int = 0                          # 建敌池前的在树敌数
var _completed := false


class StubEnemy extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


# 迸裂结算计数桩管线（非 DamagePipeline：走直结分支、不去重）
class CountPipe extends RefCounted:
	var calls: int = 0

	func resolve(_p_ctx: DamageContext) -> DamageResult:
		calls += 1
		return null


# 证明 reparent 会成对触发离树/进树
class ExitProbe extends Node2D:
	var exits: int = 0

	func _exit_tree() -> void:
		exits += 1


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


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
	_save_all()
	_live0 = Enemy.live_count
	print("── A1 读口 burst_cap_now 三态 ──")
	_a1_reader()
	_a2_arms()
	_a4_cross_call()
	_a5_dedupe_not_counted()
	_a6_break_at_cap()
	print("── B 活跃敌数：敌池取出/归还记账 ──")
	_b1_b2_prewarm_and_release()
	_b3_lazy_and_full()
	await _b4_direct_free()
	_b5_bucket_reparent()
	await _b6_pool_root_freed()
	_c1_fullload_gate()
	_c2_crit_dense()
	_c3_source_anchors()
	_d1_reader()
	_d2_override()
	_d3_behavior()
	_d4_boss_queue()
	if _big != null:
		_big.free()
		_big = null
	_restore_all()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 静态量存取 ────────────────────────────────────────────────────
func _save_all() -> void:
	_saved = {
		"hb_cap": HitBurst.burst_max_targets_override, "hb_auto": HitBurst.burst_max_targets_auto,
		"hb_dedupe": HitBurst.burst_dedupe_override, "hb_dropped": HitBurst.dropped_dupe,
		"budget": DamagePipeline.settle_budget_override, "queue": DamagePipeline.queue_override,
		"boost": PerfGovernor.boost_override, "mobile": GameConfig.mobile_override,
		"frame": GameConfig.frame_stamp,
		"fullload": Enemy.fullload_override, "latched": Enemy._fullload_latched,
		"active": Enemy.active_count,
		"onscreen": EnemySpawner.max_onscreen_override, "ltier": PerfGovernor.load_tier_override,
		"deep": PerfGovernor.deep_override, "deep_latch": PerfGovernor.deep_active(),
	}


func _restore_all() -> void:
	HitBurst.burst_max_targets_override = int(_saved["hb_cap"])
	HitBurst.burst_max_targets_auto = int(_saved["hb_auto"])
	HitBurst.burst_dedupe_override = int(_saved["hb_dedupe"])
	HitBurst.dropped_dupe = int(_saved["hb_dropped"])
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.queue_override = int(_saved["queue"])
	PerfGovernor.boost_override = int(_saved["boost"])
	GameConfig.mobile_override = int(_saved["mobile"])
	GameConfig.frame_stamp = int(_saved["frame"])
	Enemy.fullload_override = int(_saved["fullload"])
	Enemy._fullload_latched = bool(_saved["latched"])
	Enemy.active_count = int(_saved["active"])
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])
	PerfGovernor.load_tier_override = int(_saved["ltier"])
	PerfGovernor.deep_override = int(_saved["deep"])
	PerfGovernor.set_deep_active(bool(_saved["deep_latch"]))
	_reset_burst(HitBurst.burst_max_targets_override, HitBurst.burst_dedupe_override)


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 2, EXPECTED_CASES], _pass + _fail + 2 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 2))
	var net_ok: bool = Enemy.active_count == int(_saved["active"]) \
		and Enemy.live_count == _live0 \
		and HitBurst.burst_max_targets_override == int(_saved["hb_cap"]) \
		and PerfGovernor.boost_override == int(_saved["boost"]) \
		and GameConfig.mobile_override == int(_saved["mobile"]) \
		and Enemy.fullload_override == int(_saved["fullload"])
	_check("Z2 出口净场：活跃敌数/在树敌数回到进套件时的值，各注入口复位",
		net_ok, "active=%d live=%d" % [Enemy.active_count, Enemy.live_count])


# ── A 段夹具 ──────────────────────────────────────────────────────
func _mk_stub(p_uid: int, p_pos: Vector2) -> StubEnemy:
	var e := StubEnemy.new()
	e.uid = p_uid
	e.hitbox_r = 12.0
	e.hp = HP0
	e.max_hp = HP0
	e.position = p_pos
	tree.root.add_child(e)
	_nodes.append(e)
	return e


# 八个候选等距排在一个圆上，全部落在迸裂半径内
func _ring_slots(p_base_uid: int, p_center: Vector2) -> Array:
	var slots: Array = []
	for i in 8:
		slots.append([p_base_uid + i, p_center + Vector2.from_angle(TAU * float(i) / 8.0) * 30.0])
	return slots


# p_groups：每组一个 [uid, 位置] 列表，同组插入序即组内候选序
func _mk_world(p_groups: Array, p_pipe: RefCounted, p_wuid: int, p_frame: int) -> Dictionary:
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0, 64.0)
	var items: Array[Node2D] = []
	var groups: Array = []
	var by_uid := {}
	for g in p_groups:
		var lst: Array = []
		for s in g:
			var e := _mk_stub(int(s[0]), s[1])
			lst.append(e)
			items.append(e)
			by_uid[int(s[0])] = e
		groups.append(lst)
	grid.rebuild(items)
	var w := WeaponBase.new()
	w.uid = p_wuid
	w.enemy_grid = grid
	w.damage_pipeline = p_pipe
	tree.root.add_child(w)
	_nodes.append(w)
	# 直击主目标：只做排除项，不进网格（DamageContext.target 是 Enemy 类型，故用桩敌）
	var ex := _mk_stub(0, Vector2(-500.0, -500.0))
	GameConfig.frame_stamp = p_frame
	if p_pipe is DamagePipeline:
		(p_pipe as DamagePipeline).begin_frame(p_frame, true)
	return {"w": w, "ex": ex, "grid": grid, "by": by_uid, "groups": groups}


func _mk_pipe(p_open: bool) -> DamagePipeline:
	DamagePipeline.queue_override = -1
	DamagePipeline.settle_budget_override = 48 if p_open else -2
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(7)
	return pipe


func _fire(p_world: Dictionary, p_pos: Vector2, p_radius: float) -> void:
	var eff = HitBurst.new()
	var tb := TraitBase.new()
	var td := TraitData.new()
	td.value = 1.0
	td.params = {"radius": p_radius}
	tb.data = td
	tb.layers = 1
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	tctx.weapon = p_world["w"]
	tctx.damage_ctx = DamageContext.make()
	tctx.damage_ctx.pos = p_pos
	tctx.damage_ctx.target = p_world["ex"]
	tctx.damage_ctx.base_atk = 50.0
	eff.handle(tb, tctx)


# 迸裂上限/去重按「武器 uid + 帧号」归属：每条用例开头清空，两臂同起点
func _reset_burst(p_cap: int, p_dedupe: int) -> void:
	HitBurst.burst_max_targets_override = p_cap
	HitBurst.burst_dedupe_override = p_dedupe
	HitBurst._cap_weapon = 0
	HitBurst._cap_frame = 0
	HitBurst._cap_settled = 0
	HitBurst._dedup_weapon = 0
	HitBurst._dedup_frame = 0
	HitBurst._dedup_targets.clear()


func _damaged(p_list: Array) -> int:
	var n := 0
	for e in p_list:
		if float((e as Enemy).hp) < HP0:
			n += 1
	return n


func _free_nodes() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()


# ── A1：读口三态 ──────────────────────────────────────────────────
func _a1_reader() -> void:
	_check("A1 进套件时默认值：burst_max_targets_override == -2（自动）、burst_max_targets_auto == 6",
		HitBurst.burst_max_targets_override == -2 and HitBurst.burst_max_targets_auto == 6,
		"override=%d auto=%d" % [HitBurst.burst_max_targets_override, HitBurst.burst_max_targets_auto])
	PerfGovernor.boost_override = 0
	HitBurst.burst_max_targets_override = -2
	_check("A1 自动 + 保帧关 → burst_cap_now() == -1（不限）", HitBurst.burst_cap_now() == -1,
		"%d" % HitBurst.burst_cap_now())
	PerfGovernor.boost_override = 1
	_check("A1 自动 + 保帧开 → burst_cap_now() == burst_max_targets_auto（6）",
		HitBurst.burst_cap_now() == 6, "%d" % HitBurst.burst_cap_now())
	HitBurst.burst_max_targets_auto = 9
	_check("A1 自动档上限值改 9 → 读口跟到 9", HitBurst.burst_cap_now() == 9,
		"%d" % HitBurst.burst_cap_now())
	HitBurst.burst_max_targets_auto = 6
	HitBurst.burst_max_targets_override = -1
	_check("A1 不限（-1）+ 保帧开 → burst_cap_now() == -1", HitBurst.burst_cap_now() == -1,
		"%d" % HitBurst.burst_cap_now())
	HitBurst.burst_max_targets_override = 3
	PerfGovernor.boost_override = 0
	var cap_off: int = HitBurst.burst_cap_now()
	PerfGovernor.boost_override = 1
	_check("A1 强制 3：保帧关/开都读 3（强制档不看保帧）",
		cap_off == 3 and HitBurst.burst_cap_now() == 3, "%d / %d" % [cap_off, HitBurst.burst_cap_now()])


# ── A2 直结 / A3 入队：三态同表 ───────────────────────────────────
func _a2_arms() -> void:
	print("── A2 直结路径 / A3 入队路径：三态结算数同表 ──")
	var rows := [[-2, 0, 8, "自动 + 保帧关 → 不限"], [-2, 1, 6, "自动 + 保帧开 → 最多 6"],
		[-1, 1, 8, "不限 + 保帧开 → 不限"], [3, 0, 3, "强制 3 + 保帧关 → 3"],
		[3, 1, 3, "强制 3 + 保帧开 → 3"]]
	var frame := 303000
	var wuid := 303100
	var uid := 303200
	for open_arm in [false, true]:
		var tag := "A3 入队" if open_arm else "A2 直结"
		for r in rows:
			var pipe := _mk_pipe(open_arm)
			var world := _mk_world([_ring_slots(uid, XC)], pipe, wuid, frame)
			uid += 10
			wuid += 1
			frame += 1
			PerfGovernor.boost_override = int(r[1])
			_reset_burst(int(r[0]), 0)
			var cap0: int = HitBurst.burst_cap_now()
			_fire(world, XC, RADIUS_RING)
			var got: int = pipe.queue_depth() if open_arm else _damaged(world["groups"][0])
			var cap_expect: int = -1 if int(r[2]) == 8 else int(r[2])
			_check("%s｜%s：8 个候选结算 %d 个（期望 %d；读口 %d，到帽后剩余候选丢弃）"
				% [tag, str(r[3]), got, int(r[2]), cap0],
				got == int(r[2]) and cap0 == cap_expect, "got=%d cap=%d" % [got, cap0])
			if open_arm:
				pipe.flush_queue()
			pipe.end_frame()
			_free_nodes()


# ── A4：同一帧同一武器跨两次迸裂调用累计 ─────────────────────────
func _a4_cross_call() -> void:
	print("── A4 同一帧同一武器跨两次迸裂调用合计不超上限 ──")
	# [上限来源 0=自动档(保帧开) / 1=强制, 上限, 第 1 次(簇 X), 第 2 次(簇 Y，同帧), 换帧后(簇 Y)]
	var rows := [[0, 6, 6, 0, 6], [0, 10, 8, 2, 8], [1, 3, 3, 0, 3]]
	var frame := 303400
	var wuid := 303500
	var uid := 303600
	for r in rows:
		var pipe := _mk_pipe(false)
		var world := _mk_world([_ring_slots(uid, XC), _ring_slots(uid + 10, YC)], pipe, wuid, frame)
		uid += 20
		wuid += 1
		frame += 10
		PerfGovernor.boost_override = 1
		if int(r[0]) == 0:
			HitBurst.burst_max_targets_auto = int(r[1])
			_reset_burst(-2, 0)
		else:
			_reset_burst(int(r[1]), 0)
		var xs: Array = world["groups"][0]
		var ys: Array = world["groups"][1]
		_fire(world, XC, RADIUS_RING)
		var c1: Array = [_damaged(xs), _damaged(ys)]
		_fire(world, YC, RADIUS_RING)
		var c2: Array = [_damaged(xs), _damaged(ys)]
		frame += 1
		GameConfig.frame_stamp = frame
		pipe.begin_frame(frame, true)
		_fire(world, YC, RADIUS_RING)
		var c3: Array = [_damaged(xs), _damaged(ys)]
		var cap: int = int(r[1])
		var src := "自动" if int(r[0]) == 0 else "强制"
		_check("A4 上限 %d（%s）：第一次迸裂（簇 X）结算 %d 个、簇 Y 0 个"
			% [cap, src, int(r[2])], c1 == [int(r[2]), 0], "X %d / Y %d" % [c1[0], c1[1]])
		_check("A4 上限 %d（%s）：同帧第二次迸裂只拿到剩余名额，两次合计 = 上限、簇 X 不再增加"
			% [cap, src], c2[1] == int(r[3]) and c2[0] == int(r[2]) and c2[0] + c2[1] == cap,
			"X %d / Y %d" % [c2[0], c2[1]])
		_check("A4 上限 %d（%s）：换帧后上限重新可用，簇 Y 结算 %d 个" % [cap, src, int(r[4])],
			c3 == [int(r[2]), int(r[4])], "X %d / Y %d" % [c3[0], c3[1]])
		pipe.end_frame()
		_free_nodes()
	HitBurst.burst_max_targets_auto = 6


# ── A5：去重跳过不占上限、到帽后剩余候选丢弃 ─────────────────────
func _a5_dedupe_not_counted() -> void:
	print("── A5 去重跳过的候选不占上限、到帽后剩余候选丢弃 ──")
	# 六只敌同在一格内：A1 只在 P1 半径内，B1~B3 只在 P2 半径内，A2/A3 两处都在
	var slots := [[303701, Vector2(340.0, 640.0)], [303702, Vector2(372.0, 632.0)],
		[303703, Vector2(372.0, 648.0)], [303704, Vector2(408.0, 632.0)],
		[303705, Vector2(408.0, 648.0)], [303706, Vector2(410.0, 640.0)]]
	var pipe := _mk_pipe(false)
	var world := _mk_world([slots], pipe, 303710, 303720)
	_reset_burst(5, 1)                       # 上限 5、去重开
	var by: Dictionary = world["by"]
	# 处理器口径：网格粗筛按插入序给候选，再按「半径 + 碰撞半径」精筛
	var coarse: Array = []
	var order: Array = []
	for c in (world["grid"] as SpaceGrid).query_circle(P2, RADIUS):
		coarse.append((c as Enemy).uid)
		if c.position.distance_to(P2) <= RADIUS + 12.0:
			order.append((c as Enemy).uid)
	_check("A5 前置：第二次迸裂落点精筛后候选序 = [A2, A3, B1, B2, B3]（同格按插入序，将被跳过的两只排在前）",
		coarse == [303701, 303702, 303703, 303704, 303705, 303706]
			and order == [303702, 303703, 303704, 303705, 303706], "%s / %s" % [str(coarse), str(order)])
	_fire(world, P1, RADIUS)
	var d1 := _damaged(by.values())
	var dd0: int = HitBurst.dropped_dupe
	_fire(world, P2, RADIUS)
	var dd: int = HitBurst.dropped_dupe - dd0
	var b1_hp: float = float((by[303704] as Enemy).hp)
	var b2_hp: float = float((by[303705] as Enemy).hp)
	var b3_hp: float = float((by[303706] as Enemy).hp)
	_check("A5 第一次迸裂（上限 5 未到）：A1/A2/A3 各结算一次", d1 == 3, "damaged=%d" % d1)
	_check("A5 第二次迸裂：A2/A3 被去重跳过（跳过计数 +2）、不占上限，剩余 2 个名额给 B1、B2（不同目标合计 5 = 上限）",
		dd == 2 and _damaged(by.values()) == 5 and b1_hp < HP0 and b2_hp < HP0,
		"skip=%d damaged=%d b1=%.0f b2=%.0f" % [dd, _damaged(by.values()), b1_hp, b2_hp])
	_check("A5 到帽后剩余候选丢弃：B3 未结算", b3_hp == HP0, "b3=%.0f" % b3_hp)
	pipe.end_frame()
	_free_nodes()


# ── A6：到帽即停，到帽后的候选不再建结算上下文 ───────────────────
func _a6_break_at_cap() -> void:
	print("── A6 到帽即停：到帽后的候选不再调管线 ──")
	var rows := [[0, 0, 0], [1, 0, 1], [3, 0, 3], [-1, 1, 8], [-2, 1, 6]]   # [注入口, 保帧, 期望 resolve 次数]
	var frame := 303800
	var wuid := 303810
	var uid := 303820
	for r in rows:
		var pipe := CountPipe.new()
		var world := _mk_world([_ring_slots(uid, XC)], pipe, wuid, frame)
		uid += 10
		wuid += 1
		frame += 1
		PerfGovernor.boost_override = int(r[1])
		_reset_burst(int(r[0]), 0)
		_fire(world, XC, RADIUS_RING)
		_check("A6 注入口 %d + 保帧 %d：8 个候选只调 resolve %d 次（期望 %d）"
			% [int(r[0]), int(r[1]), pipe.calls, int(r[2])], pipe.calls == int(r[2]),
			"calls=%d" % pipe.calls)
		_free_nodes()
	_check("A6 A 段收尾：直接实例化的敌（不经敌池取出）进树/离树不改活跃敌数",
		Enemy.active_count == int(_saved["active"]), "active=%d" % Enemy.active_count)


# ── B 段夹具 ──────────────────────────────────────────────────────
func _mk_pool(p_cap: int, p_name: String, p_with_host: bool) -> EnemyPool:
	var pool := EnemyPool.new()
	pool.name = p_name
	tree.root.add_child(pool)
	pool.setup(&"r303_enemy", load(SCENE_ENEMY), p_cap)
	if p_with_host:
		# 同 GameLoop._attach_bucket_host 的接线：桶 host 挂在池下，release 时归位到池根
		var host: Node = (load(SCENE_BUCKET_HOST) as GDScript).new()
		host.name = "TexBuckets"
		pool.add_child(host)
		host.setup(pool)
		pool.bucket_host = host
	return pool


func _fixture_enemy(p_id: StringName) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.hp_base = 100000.0
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


# ── B1/B2：预热不计、取出 +1、归还 −1、被拒的归还不减 ────────────
func _b1_b2_prewarm_and_release() -> void:
	print("── B1 预热不计 / B2 取出归还 ──")
	var a0 := Enemy.active_count
	_big = _mk_pool(ENEMY_PREWARM, "R303EnemyPoolBig", true)
	_big.prewarm(ENEMY_PREWARM)
	_check("B1 预热 128 件后活跃敌数不变（预热件不经 acquire）", Enemy.active_count == a0,
		"active=%d" % Enemy.active_count)
	_check("B1 预热件常驻在树：在树敌数 +128（两个口径确实不同）",
		Enemy.live_count - _live0 == ENEMY_PREWARM, "live+%d" % (Enemy.live_count - _live0))
	_check("B1 池空闲栈 128 / 在外 0", int(_big.stats()["free"]) == ENEMY_PREWARM
		and int(_big.stats()["live"]) == 0, str(_big.stats()))
	var e0 := _big.acquire()
	var e1 := _big.acquire()
	var e2 := _big.acquire()
	_check("B2 取出 3 件 → 活跃敌数 +3", e0 != null and e2 != null and Enemy.active_count == a0 + 3,
		"active=%d" % Enemy.active_count)
	_big.release(e0)
	_check("B2 归还 1 件 → 活跃敌数 +2", Enemy.active_count == a0 + 2, "active=%d" % Enemy.active_count)
	var rej0: int = _big.rejected_release_count
	_big.release(e0)                        # 重复归还：预期一次 push_error（故意违例验证拒绝路径）
	var foreign := StubEnemy.new()
	tree.root.add_child(foreign)
	_big.release(foreign)                   # 外来节点：预期一次 push_error
	_check("B2 重复归还、外来节点归还被拒：活跃敌数仍 +2（拒绝计数 +2）",
		Enemy.active_count == a0 + 2 and _big.rejected_release_count == rej0 + 2,
		"active=%d rej+%d" % [Enemy.active_count, _big.rejected_release_count - rej0])
	foreign.free()
	var e3 := _big.acquire()
	_check("B2 复取弹出的就是刚才归还的那件（LIFO）→ 活跃敌数 +3", e3 == e0 and Enemy.active_count == a0 + 3,
		"same=%s active=%d" % [str(e3 == e0), Enemy.active_count])
	_big.release(e1)
	_big.release(e2)
	_big.release(e3)
	_check("B2 全部归还 → 活跃敌数回到进套件时的值、空闲栈回 128",
		Enemy.active_count == a0 and int(_big.stats()["free"]) == ENEMY_PREWARM,
		"active=%d free=%d" % [Enemy.active_count, int(_big.stats()["free"])])


# ── B3：懒增长不重复计、满池返回 null 计数不变 ────────────────────
func _b3_lazy_and_full() -> void:
	print("── B3 懒增长不重复计 / 满池 null ──")
	var a0 := Enemy.active_count
	var pool := _mk_pool(3, "R303EnemyPoolSmall", false)
	var got: Array = []
	for i in 3:
		got.append(pool.acquire())
	var all_ok := true
	for n in got:
		if n == null:
			all_ok = false
	_check("B3 容量内懒增长：3 件全部首次实例化且各计 1（活跃敌数 +3，不是 +6）",
		all_ok and pool.runtime_instantiate_count == 3 and Enemy.active_count == a0 + 3,
		"inst=%d active=%d" % [pool.runtime_instantiate_count, Enemy.active_count])
	var miss0: int = pool.miss_count()
	var full := pool.acquire()
	_check("B3 满池再取返回 null：活跃敌数仍 +3（miss +1）",
		full == null and Enemy.active_count == a0 + 3 and pool.miss_count() == miss0 + 1,
		"null=%s active=%d" % [str(full == null), Enemy.active_count])
	for n in got:
		pool.release(n)
	_check("B3 全部归还 → 活跃敌数回到进套件时的值", Enemy.active_count == a0,
		"active=%d" % Enemy.active_count)
	var r1 := pool.acquire()
	var r2 := pool.acquire()
	_check("B3 复用空闲件：取出 2 件 → 活跃敌数 +2（runtime_inst 仍 3）",
		Enemy.active_count == a0 + 2 and pool.runtime_instantiate_count == 3,
		"active=%d" % Enemy.active_count)
	pool.release(r1)
	pool.release(r2)
	pool.free()
	_check("B3 闲置件随池释放离树：活跃敌数不变（闲置件不在册不减）", Enemy.active_count == a0,
		"active=%d" % Enemy.active_count)


# ── B4：活跃件不经池归还直接释放 ─────────────────────────────────
func _b4_direct_free() -> void:
	print("── B4 活跃件不经池归还直接释放 ──")
	var a0 := Enemy.active_count
	var pool := _mk_pool(4, "R303EnemyPoolFree", false)
	var e := pool.acquire()
	_check("B4 前置：取出 1 件 → 活跃敌数 +1", Enemy.active_count == a0 + 1,
		"active=%d" % Enemy.active_count)
	e.queue_free()
	await tree.process_frame
	await tree.process_frame
	_check("B4 queue_free 后（帧末释放）活跃敌数 −1", not is_instance_valid(e) and Enemy.active_count == a0,
		"valid=%s active=%d" % [str(is_instance_valid(e)), Enemy.active_count])
	var e2 := pool.acquire()
	e2.free()
	_check("B4 free() 立即释放 → 活跃敌数立即 −1", Enemy.active_count == a0,
		"active=%d" % Enemy.active_count)
	pool.free()


# ── B5：取出 → 复位 → 出生落桶 reparent，活跃敌数不变 ─────────────
func _b5_bucket_reparent() -> void:
	print("── B5 落桶 reparent 不改活跃敌数 ──")
	_check("B5 前置：贴图桶短路开关关（产品默认，place 会真 reparent）",
		not TexBucketHost.shortcircuit_place, "")
	var probe_a := ExitProbe.new()
	tree.root.add_child(probe_a)
	var probe_b := Node2D.new()
	tree.root.add_child(probe_b)
	probe_a.reparent(probe_b)
	_check("B5 前置：reparent 会触发 _exit_tree（探针离树 1 次）", probe_a.exits == 1,
		"exits=%d" % probe_a.exits)
	probe_b.free()                          # 连带释放已挂到它下面的探针
	var a0 := Enemy.active_count
	var live0 := Enemy.live_count
	var pool := _mk_pool(4, "R303EnemyPoolBucket", true)
	var en := pool.acquire()
	_check("B5 前置：取出 1 件 → 活跃敌数 +1", Enemy.active_count == a0 + 1,
		"active=%d" % Enemy.active_count)
	en._reset_state()                       # 先走一遍归还用的复位函数（池复用件的常态）
	en.bucket_host = pool.bucket_host       # 同 EnemySpawner 出生前的注入
	en.spawn(_fixture_enemy(&"E_R303_A"), 1, 0)
	_check("B5 出生后已落在贴图桶里（父节点不是池根——确实发生过 reparent）",
		en.get_parent() != pool and pool.bucket_host.is_ancestor_of(en),
		"parent=%s" % str(en.get_parent()))
	_check("B5 取出 → 复位 → 出生落桶 reparent 后：活跃敌数仍 +1", Enemy.active_count == a0 + 1,
		"active=%d" % Enemy.active_count)
	_check("B5 落桶期间在树敌数只 +1（reparent 的离树/进树成对抵消）",
		Enemy.live_count - live0 == 1, "live+%d" % (Enemy.live_count - live0))
	en._reset_state()                       # 活跃期再直调一次复位函数
	(pool.bucket_host as TexBucketHost).place(en, PlaceholderTexture2D.new())   # 换桶：又一次 reparent
	_check("B5 活跃期直调 _reset_state() 后再 reparent：活跃敌数仍 +1、_pool_acquired 仍为真",
		Enemy.active_count == a0 + 1 and bool(en.get("_pool_acquired")),
		"active=%d acquired=%s" % [Enemy.active_count, str(en.get("_pool_acquired"))])
	pool.release(en)                        # 保帧关：unplace 归位池根，又一次 reparent
	_check("B5 归还（归位 reparent 在前、接受归还在后）→ 活跃敌数回到进套件时的值、敌回到池根",
		Enemy.active_count == a0 and en.get_parent() == pool,
		"active=%d parent_is_pool=%s" % [Enemy.active_count, str(en.get_parent() == pool)])
	pool.free()
	_check("B5 池释放后活跃敌数不变", Enemy.active_count == a0, "active=%d" % Enemy.active_count)


# ── B6：有活跃敌时整棵池根直接释放 ───────────────────────────────
func _b6_pool_root_freed() -> void:
	print("── B6 整池直接释放后活跃敌数回到 0 ──")
	var a0 := Enemy.active_count
	var live0 := Enemy.live_count
	var pool := _mk_pool(4, "R303EnemyPoolKill1", true)
	pool.prewarm(4)
	var held: Array = []
	for i in 3:
		var en := pool.acquire()
		if i == 0:
			en.bucket_host = pool.bucket_host
			en.spawn(_fixture_enemy(&"E_R303_K"), 1, 0)
		held.append(en)
	_check("B6 前置：3 件活跃（1 件已落桶）、在树敌数 +4", Enemy.active_count == a0 + 3
		and Enemy.live_count - live0 == 4,
		"active=%d live+%d" % [Enemy.active_count, Enemy.live_count - live0])
	pool.free()                             # 整棵池根（贴图桶 host 与桶内的敌一并）直接释放
	_check("B6 free() 整池后活跃敌数回到进套件时的值、在树敌数复原",
		Enemy.active_count == a0 and Enemy.live_count == live0,
		"active=%d live+%d" % [Enemy.active_count, Enemy.live_count - live0])
	var pool2 := _mk_pool(2, "R303EnemyPoolKill2", false)
	var live1 := Enemy.live_count
	var e := pool2.acquire()
	_check("B6 前置（queue_free 臂）：取出 1 件 → 活跃敌数 +1", Enemy.active_count == a0 + 1,
		"active=%d" % Enemy.active_count)
	pool2.queue_free()                      # 退出/换场景：帧末整池释放
	await tree.process_frame
	await tree.process_frame
	_check("B6 queue_free() 整池后活跃敌数回到进套件时的值、在树敌数复原",
		Enemy.active_count == a0 and Enemy.live_count == live1,
		"active=%d live+%d" % [Enemy.active_count, Enemy.live_count - live1])


# ── C1：满载门改读活跃敌数 ────────────────────────────────────────
func _c1_fullload_gate() -> void:
	print("── C1 满载门：活跃敌数门限 80 / 释放 72 与手机门 ──")
	var a0 := Enemy.active_count
	Enemy._fullload_latched = false
	Enemy.fullload_override = -1
	GameConfig.mobile_override = 1
	_check("C1 手机门开、在树敌数 ≥128 但活跃敌数 0：门关（修前读在树敌数会在这里闩上）",
		Enemy.live_count - _live0 >= ENEMY_PREWARM and not Enemy.fullload_dim(),
		"live+%d dim=%s" % [Enemy.live_count - _live0, str(Enemy.fullload_dim())])
	var held: Array = []
	for i in 79:
		held.append(_big.acquire())
	_check("C1 活跃 79：门仍关", Enemy.active_count == a0 + 79 and not Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	held.append(_big.acquire())
	_check("C1 活跃 80：门开", Enemy.active_count == a0 + 80 and Enemy.fullload_dim(),
		"active=%d dim=%s" % [Enemy.active_count, str(Enemy.fullload_dim())])
	for i in 8:
		_big.release(held.pop_back())
	_check("C1 活跃回落到 72：滞回，门仍开", Enemy.active_count == a0 + 72 and Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	_big.release(held.pop_back())
	_check("C1 活跃 71（< 72）：门关", Enemy.active_count == a0 + 71 and not Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	for i in 9:
		held.append(_big.acquire())
	_check("C1 活跃回到 80：门再开", Enemy.active_count == a0 + 80 and Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	GameConfig.mobile_override = 0
	_check("C1 手机门关：活跃 80 也判门关", not Enemy.fullload_dim(),
		"dim=%s" % str(Enemy.fullload_dim()))
	for n in held:
		_big.release(n)
	_check("C1 全部归还：活跃敌数回到进套件时的值、空闲栈回 128、门关",
		Enemy.active_count == a0 and int(_big.stats()["free"]) == ENEMY_PREWARM
		and not Enemy.fullload_dim(),
		"active=%d free=%d" % [Enemy.active_count, int(_big.stats()["free"])])


# ── C2：顿帧密集场改读活跃敌数 ───────────────────────────────────
func _c2_crit_dense() -> void:
	print("── C2 顿帧密集场：活跃敌数门限 40 ──")
	var gf := GameFeelDirector.new()
	var a0 := Enemy.active_count
	var dense_hits := 0
	for i in GameFeelDirector.CRIT_STOP_DENSE_LIMIT:
		if gf._crit_stop_dense():
			dense_hits += 1
	_check("C2 顿帧申请已达限但活跃敌数 0（在树敌数 ≥128）：不判密集（修前读在树敌数会判密集）",
		dense_hits == 0 and Enemy.live_count - _live0 >= ENEMY_PREWARM, "dense=%d" % dense_hits)
	Enemy.active_count = GameFeelDirector.CRIT_STOP_DENSE_ENEMY_MIN - 1
	_check("C2 活跃 39：不判密集", not gf._crit_stop_dense(), "")
	Enemy.active_count = GameFeelDirector.CRIT_STOP_DENSE_ENEMY_MIN
	_check("C2 活跃 40：判密集", gf._crit_stop_dense(), "")
	Enemy.active_count = a0
	_check("C2 活跃敌数回落到 0：不判密集", not gf._crit_stop_dense(), "")
	var held: Array = []
	for i in 40:
		held.append(_big.acquire())
	_check("C2 从敌池实际取出 40 件：判密集", gf._crit_stop_dense(),
		"active=%d" % Enemy.active_count)
	_big.release(held.pop_back())
	_check("C2 归还 1 件（活跃 39）：不判密集", not gf._crit_stop_dense(),
		"active=%d" % Enemy.active_count)
	for n in held:
		_big.release(n)
	gf.free()
	_check("C2 收尾：活跃敌数回到进套件时的值", Enemy.active_count == a0,
		"active=%d" % Enemy.active_count)


# ── C3：两个读口的源级锚 ─────────────────────────────────────────
func _read_src(p_path: String) -> String:
	var f := FileAccess.open(p_path, FileAccess.READ)
	var src := f.get_as_text() if f != null else ""
	if f != null:
		f.close()
	return src


func _c3_source_anchors() -> void:
	print("── C3 源级锚：两个读口不再读在树敌数 ──")
	var gf_src := _read_src("res://scripts/gamefeel/game_feel_director.gd")
	_check("C3 _crit_stop_dense 敌数门读 Enemy.active_count、不再读 Enemy.live_count",
		gf_src.contains("Enemy.active_count >= CRIT_STOP_DENSE_ENEMY_MIN")
			and not gf_src.contains("Enemy.live_count >="), "game_feel_director.gd")
	var enemy_src := _read_src("res://scripts/entities/enemy/enemy.gd")
	_check("C3 fullload_dim 开/关两侧都读 active_count、不再读 live_count",
		enemy_src.contains("active_count >= FULLLOAD_ENEMY_MIN")
			and enemy_src.contains("active_count < FULLLOAD_ENEMY_RELEASE")
			and not enemy_src.contains("live_count >= FULLLOAD_ENEMY_MIN")
			and not enemy_src.contains("live_count < FULLLOAD_ENEMY_RELEASE"), "enemy.gd")


# ── D1：同屏敌上限读口 ────────────────────────────────────────────
func _d_set(p_boost: int, p_tier: int, p_deep: int, p_latch: bool) -> void:
	PerfGovernor.boost_override = p_boost
	PerfGovernor.load_tier_override = p_tier
	PerfGovernor.deep_override = p_deep
	PerfGovernor.set_deep_active(p_latch)


func _d1_reader() -> void:
	print("── D1 读口：保帧开 40 / 关 120（不看降载档位与深载闩） ──")
	var cap0 := int(_saved["onscreen"])
	_check("D1 进套件时注入口未生效：max_onscreen_override == -1",
		cap0 == -1 and EnemySpawner.max_onscreen_override == cap0, "override=%d" % cap0)
	_check("D1 常量：BOOST_ONSCREEN == 40、MAX_ONSCREEN == 120",
		EnemySpawner.BOOST_ONSCREEN == 40 and EnemySpawner.MAX_ONSCREEN == 120, "")
	# 表行：[保帧, 降载档位注入, 深载注入, 深载闩, 期望上限, 说明]
	var rows := [
		[1, 0, -1, false, 40, "保帧开、档位 0"],
		[1, 1, -1, false, 40, "保帧开、档位 1"],
		[1, 2, -1, false, 40, "保帧开、档位 2（深载）"],
		[1, 3, -1, false, 40, "保帧开、档位 3"],
		[1, -1, 1, false, 40, "保帧开、deep_override 强开深载"],
		[1, -1, -1, true, 40, "保帧开、真值闩置位"],
		[0, 0, -1, false, 120, "保帧关、档位 0"],
		[0, 2, -1, false, 120, "保帧关、注入档位 2"],
		[0, 3, 1, true, 120, "保帧关、注入档位 3 + 深载闩真 + deep_override 强开"],
	]
	for r in rows:
		_d_set(int(r[0]), int(r[1]), int(r[2]), bool(r[3]))
		var got := EnemySpawner.max_onscreen()
		_check("D1 %s → %d" % [r[5], int(r[4])], got == int(r[4])
				and got == (40 if PerfGovernor.boost_mode() else 120),
			"got=%d deep_load=%s tier=%d" % [got, str(PerfGovernor.deep_load()), PerfGovernor.load_tier()])
	_d_set(0, 3, 1, true)
	_check("D1 保帧关 + 深载闩真 + 深载强开：deep_load() 为假（保帧门优先）",
		not PerfGovernor.deep_load(), "")
	_d_set(1, 0, -1, false)
	_check("D1 保帧开、档位 0：deep_load() 为假而上限已是 40",
		not PerfGovernor.deep_load() and EnemySpawner.max_onscreen() == 40, "")


# ── D2：注入口优先 ───────────────────────────────────────────────
func _d2_override() -> void:
	print("── D2 注入口：max_onscreen_override ≥ 0 时注入值优先 ──")
	var combos := [[1, 0], [1, 3], [0, 0], [0, 3]]
	for val in [7, 0, 150]:
		EnemySpawner.max_onscreen_override = int(val)
		var all_ok := true
		for c in combos:
			_d_set(int(c[0]), int(c[1]), -1, false)
			if EnemySpawner.max_onscreen() != int(val):
				all_ok = false
		_check("D2 注入口 %d：保帧开/关 × 档位 0/3 四种组合都返回注入值" % int(val), all_ok, "")
	EnemySpawner.max_onscreen_override = -1
	_d_set(1, 3, 1, true)
	var on_val := EnemySpawner.max_onscreen()
	_d_set(0, 3, 1, true)
	var off_val := EnemySpawner.max_onscreen()
	_check("D2 注入口 -1：不生效（保帧开 40、保帧关 120）", on_val == 40 and off_val == 120,
		"on=%d off=%d" % [on_val, off_val])
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])
	_d_set(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["deep_latch"]))


# ── D3：行为——保帧开自第一个 tick 起 40 封顶，超帽留队 ───────────
func _d_enqueue(p_sp: EnemySpawner, p_data: EnemyData, p_n: int) -> void:
	for i in p_n:
		var row := int(float(i) / 50.0)
		p_sp.enqueue({"data": p_data, "wave": 2, "tags": 0,
			"pos": Vector2(60.0 + float(i % 50) * 12.0, 300.0 + float(row) * 60.0)})


func _d_drain(p_sp: EnemySpawner, p_grid: SpaceGrid) -> void:
	# 等同死亡回收路径（活跃表移除 + 归还敌池），把在场的和还在队列里的全部清掉
	for e in p_sp.active.duplicate():
		p_sp.on_enemy_killed(e)
	for _k in 40:                            # 每轮出队 ≤8：130 只最多 17 轮
		if p_sp.queue_empty():
			break
		p_sp.tick(1.0 / 60.0, p_grid)
		for e in p_sp.active.duplicate():
			p_sp.on_enemy_killed(e)


func _d3_behavior() -> void:
	print("── D3 行为：保帧开自第一个 tick 起 40 封顶，超帽留队不丢失 ──")
	var a0 := Enemy.active_count
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0)
	var sp := EnemySpawner.new()
	tree.root.add_child(sp)
	sp.pool = _big
	var data := _fixture_enemy(&"E_R303_ONSCREEN")
	EnemySpawner.max_onscreen_override = -1
	_d_set(1, 0, -1, false)
	_check("D3 前置：新建生成器接 128 件敌池、保帧开且档位 0 → 读口 40",
		PerfGovernor.load_tier() == 0 and EnemySpawner.max_onscreen() == 40
			and int(_big.stats()["free"]) == ENEMY_PREWARM and sp.active.is_empty()
			and sp.queue_empty(),
		"cap=%d free=%s" % [EnemySpawner.max_onscreen(), str(_big.stats())])
	var n_wave := 100
	_d_enqueue(sp, data, n_wave)
	var sizes: Array = []
	var conserved := true
	var capped := true
	for _t in 8:
		sp.tick(1.0 / 60.0, grid)
		sizes.append(sp.active.size())
		if sp.active.size() + sp.queue_count() != n_wave:
			conserved = false
		if sp.active.size() > 40:
			capped = false
	_check("D3 保帧开：100 敌入场，逐 tick 活跃数 = [8,16,24,32,40,40,40,40]（第 5 步即停在 40，每步 ≤ 40）",
		sizes == [8, 16, 24, 32, 40, 40, 40, 40] and capped, str(sizes))
	_check("D3 保帧开：每一步 活跃 + 队列 = 100（没有丢失）", conserved, "")
	_check("D3 保帧开：8 步后活跃 40、其余 60 只仍在队列里",
		sp.active.size() == 40 and sp.queue_count() == 60,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	_d_set(1, 2, -1, false)                       # 中途升到深载
	sp.tick(1.0 / 60.0, grid)
	_check("D3 保帧开：中途升到深载（档位 2）后再 tick 仍 40 封顶",
		PerfGovernor.deep_load() and sp.active.size() == 40 and sp.queue_count() == 60, "")
	_d_set(1, 0, -1, false)
	for _i in 5:
		sp.on_enemy_killed(sp.active[sp.active.size() - 1])
	_check("D3 归还 5 只：活跃 35、队列仍 60", sp.active.size() == 35 and sp.queue_count() == 60,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	sp.tick(1.0 / 60.0, grid)
	_check("D3 再 tick 一次：队列补进 5 只、活跃回到 40，其余 55 只仍留队",
		sp.active.size() == 40 and sp.queue_count() == 55,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	_d_drain(sp, grid)
	_check("D3 清场：活跃 0、队列 0、空闲栈回 128",
		sp.active.is_empty() and sp.queue_empty() and int(_big.stats()["free"]) == ENEMY_PREWARM,
		"active=%d queue=%d free=%s" % [sp.active.size(), sp.queue_count(), str(_big.stats())])
	_d_set(0, 3, 1, true)                         # 保帧关对照：深载闩真、注入档位 3 也不降
	n_wave = 130
	_d_enqueue(sp, data, n_wave)
	sizes.clear()
	conserved = true
	for _t in 17:
		sp.tick(1.0 / 60.0, grid)
		sizes.append(sp.active.size())
		if sp.active.size() + sp.queue_count() != n_wave:
			conserved = false
	_check("D3 保帧关对照（深载闩真、注入档位 3）：130 敌 → 活跃封顶 120（MAX_ONSCREEN）、队列 10",
		sp.active.size() == 120 and sp.queue_count() == 10 and sizes[14] == 120
			and sizes[16] == 120 and not PerfGovernor.deep_load(),
		"active=%d queue=%d sizes=%s" % [sp.active.size(), sp.queue_count(), str(sizes)])
	_check("D3 保帧关对照：每一步 活跃 + 队列 = 130（没有丢失）", conserved, "")
	_d_drain(sp, grid)
	sp.free()
	_check("D3 收尾：敌全部归还 → 活跃敌数回到取用前、空闲栈回 128",
		Enemy.active_count == a0 and int(_big.stats()["free"]) == ENEMY_PREWARM,
		"active=%d a0=%d free=%s" % [Enemy.active_count, a0, str(_big.stats())])
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])
	_d_set(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["deep_latch"]))
	_check("D3 静态量回到进套件时的值：注入口 / 保帧 / 降载档位 / 深载注入 / 深载闩",
		EnemySpawner.max_onscreen_override == int(_saved["onscreen"])
			and PerfGovernor.boost_override == int(_saved["boost"])
			and PerfGovernor.load_tier_override == int(_saved["ltier"])
			and PerfGovernor.deep_override == int(_saved["deep"])
			and PerfGovernor.deep_active() == bool(_saved["deep_latch"]),
		"override=%d boost=%d ltier=%d deep=%d latch=%s" % [EnemySpawner.max_onscreen_override,
			PerfGovernor.boost_override, PerfGovernor.load_tier_override, PerfGovernor.deep_override,
			str(PerfGovernor.deep_active())])


# ── D4：Boss 优先入队看保帧模式 ────────────────────────────────────
func _d4_order(p_sp: EnemySpawner) -> Array:
	var out: Array = []
	for e in p_sp.spawn_queue:
		out.append(StringName(e.get("data_id", "")))
	return out


func _d4_build_wave(p_director: WaveDirector, p_sp: EnemySpawner) -> void:
	# 与 start_wave 同序入队：先构波里的小怪，再由 _spawn_boss 投放 Boss。
	# 不直接调 start_wave：它会派发 wave_started，Meta 会把它记成一局的真实进度。
	p_sp.spawn_queue.clear()
	for entry in p_director.call(&"_roll_composition", 10):
		p_sp.enqueue(entry)
	p_director.call(&"_spawn_boss", 10)


func _d4_boss_queue() -> void:
	print("── D4 Boss 优先入队：保帧开 → 排队首；保帧关 → 仍排队尾（不看深载闩） ──")
	# 表驱动的 Boss 波：小怪 3 只在前、Boss 位 1 只；Boss 位不随表行入队，只由 _spawn_boss 投放
	var mob := _fixture_enemy(&"E_R303_MOB")
	var boss := _fixture_enemy(&"E_R303_BOSS")
	boss.tags = GameConst.TAG_BOSS
	var reg := DataRegistry.new()
	reg.enemies[mob.id] = mob
	reg.enemies[boss.id] = boss
	var row := WaveEntryData.new()
	row.index = 10
	row.events.assign([&"BOSS"])
	row.composition.assign([
		{"enemy_id": "E_R303_MOB", "count": 3},
		{"enemy_id": "E_R303_BOSS", "count": 1},
	])
	var table := WaveTableData.new()
	table.entries.assign([row])
	var director := WaveDirector.new()
	director.wave_table = table
	director.registry = reg
	var sp := EnemySpawner.new()
	tree.root.add_child(sp)
	sp.registry = reg
	director.spawner = sp
	EnemySpawner.max_onscreen_override = -1
	_d_set(1, 0, -1, false)                         # 保帧开、档位 0：深载为假而上限已是 40
	_d4_build_wave(director, sp)
	_check("D4 保帧开且档位 0（深载为假）：Boss 在队首，3 只小怪仍按原序排在其后",
		not PerfGovernor.deep_load() and EnemySpawner.max_onscreen() == 40
			and _d4_order(sp) == [&"E_R303_BOSS", &"E_R303_MOB", &"E_R303_MOB", &"E_R303_MOB"]
			and (int(sp.spawn_queue[0].get("tags", 0)) & GameConst.TAG_BOSS) != 0,
		"deep_load=%s order=%s" % [str(PerfGovernor.deep_load()), str(_d4_order(sp))])
	_d_set(0, 3, 1, true)                           # 保帧关：深载闩真、注入档位 3 也不改队尾
	_d4_build_wave(director, sp)
	_check("D4 保帧关（深载闩真、注入档位 3）：Boss 仍排队尾，3 只小怪排在前",
		PerfGovernor.deep_active() and not PerfGovernor.deep_load()
			and EnemySpawner.max_onscreen() == 120
			and _d4_order(sp) == [&"E_R303_MOB", &"E_R303_MOB", &"E_R303_MOB", &"E_R303_BOSS"],
		"latch=%s order=%s" % [str(PerfGovernor.deep_active()), str(_d4_order(sp))])
	sp.spawn_queue.clear()
	sp.free()
	director.free()
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])
	_d_set(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["deep_latch"]))
	_check("D4 静态量回到进套件时的值：注入口 / 保帧 / 降载档位 / 深载注入 / 深载闩",
		EnemySpawner.max_onscreen_override == int(_saved["onscreen"])
			and PerfGovernor.boost_override == int(_saved["boost"])
			and PerfGovernor.load_tier_override == int(_saved["ltier"])
			and PerfGovernor.deep_override == int(_saved["deep"])
			and PerfGovernor.deep_active() == bool(_saved["deep_latch"]),
		"override=%d boost=%d ltier=%d deep=%d latch=%s" % [EnemySpawner.max_onscreen_override,
			PerfGovernor.boost_override, PerfGovernor.load_tier_override, PerfGovernor.deep_override,
			str(PerfGovernor.deep_active())])
