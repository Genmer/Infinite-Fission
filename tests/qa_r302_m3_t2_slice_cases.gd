# tests/qa_r302_m3_t2_slice_cases.gd
# M3-T2 反应扩散分片（ElementalSystem.spread_slice_on，默认关）用例体：由 qa_r302_m3_t2_slice.gd
# 入口在 autoload 就绪后运行时加载。夹具照 tests/runner/rxn_channel_cases.gd：EnemyPool + SpaceGrid +
# 真件 ElementalSystem + 桩管线（桩每次 resolve_reaction 记一条并扣目标固定血量——结算了几个目标、
# 掉没掉血可数）。结算帽开 / 关 = DamagePipeline.queue_override 强制 1 / 0；保帧模式开 / 关 =
# PerfGovernor.boost_override 强制 1 / 0（分片条件 = 开关开 ∧ 两者都开 ∧ 有管线，同反应入队条件）；
# 物理步推进 = GameConfig.frame_stamp += 1。每条用例各起一套新世界。
extends RefCounted

const ENEMY_SCENE := "res://scenes/combat/enemies/enemy.tscn"
const RING_R := 30.0                            # 候选环半径：过载半径 90 + hitbox 14 之内
const POOL_CAP := 64
const N := 20                                   # 每簇候选数
const QUOTA := 6                                # 用例注入的 spread_slice_n
const SNAP := 100.0
const COEF := 1.2
const A_POS := Vector2(200, 600)                # 两簇心距 320：半径 120 的扩散互不覆盖
const B_POS := Vector2(520, 600)
const KEY_DEFERRED := &"reaction_slice_deferred"
const KEY_WAIT := &"reaction_slice_wait_steps"


class SpyPipeline extends RefCounted:
	const DMG := 10.0                            # 每次结算对目标扣的血（看「掉没掉血」）
	var calls: Array = []                        # 每次结算一条：[目标 uid, 反应 id, 结算时帧号, 目标, base_atk]

	func resolve_reaction(p_ctx) -> RefCounted:
		calls.append([int(p_ctx.target_uid), int(p_ctx.element), int(p_ctx.frame_stamp), p_ctx.target,
			float(p_ctx.base_atk)])
		if p_ctx.target != null:
			p_ctx.target.hp -= DMG
		return null


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _enemy_pool: EnemyPool
var _grid: SpaceGrid
var _spy: SpyPipeline
var _sys: ElementalSystem
var _alive_enemies: Array[Node2D] = []
var _c1_order: Array = []                       # 开关关时 20 个候选的结算次序（簇内下标）
var _c1_per_target: Array = []                  # 开关关时逐候选结果 [结算次数, base_atk 合计]


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	var q0: int = DamagePipeline.queue_override
	var b0: int = DamagePipeline.settle_budget_override
	var boost0: int = PerfGovernor.boost_override
	var s0: bool = ElementalSystem.spread_slice_on
	var n0: int = ElementalSystem.spread_slice_n
	_check("默认：spread_slice_on == false 且 spread_slice_n == 16",
		s0 == false and n0 == 16, "on=%s n=%d" % [str(s0), n0])
	var cases: Array = [
		_c1_switch_off, _c2_slice_basic, _c2b_quota_floor, _c3_two_spreads_same_step, _c3b_real_path_same_step,
		_c4_dead_and_freed, _c5_clear, _c5b_clear_keeps_wait_max, _c6_queue_closed_midway,
		_c6b_switch_off_midway, _c6c_boost_off_midway, _c7_closed_state_switch_on,
		_c7b_queue_on_boost_off, _c8_uid_reuse, _c9_real_overload_path, _c10_frame_stamp_wrap,
	]
	for c: Callable in cases:
		_setup_world()
		await c.call()
		_teardown_world()
	ElementalSystem.spread_slice_on = s0
	ElementalSystem.spread_slice_n = n0
	DamagePipeline.queue_override = q0
	DamagePipeline.settle_budget_override = b0
	PerfGovernor.boost_override = boost0
	_summary()


func fail_count() -> int:
	return _fail


# ── 用例 ──────────────────────────────────────────────────────────
func _c1_switch_off() -> void:
	print("── 1. 开关关（结算帽开·保帧关）：一次扩散 20 个合格候选 → 当步全部结算、顺延任务为空、reaction_slice_deferred 为 0 ──")
	ElementalSystem.spread_slice_on = false
	PerfGovernor.boost_override = 0               # 与用例 7b（保帧关）同工况，供逐目标结果对比
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var head: Node2D = nodes[0]
	var cands: Array = nodes.slice(1)
	var d0 := _ctr(KEY_DEFERRED)
	var w0 := _ctr(KEY_WAIT)
	var f := GameConfig.frame_stamp
	_sys._spread_reaction(head, 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("开关关：当步一次结算 20 个候选", _spy.calls.size() == N, "结算 %d" % _spy.calls.size())
	_check("开关关：20 次结算全在触发当步", _frames_in(_spy.calls, 0, _spy.calls.size(), f))
	_check("开关关：顺延任务为空", _sys._spread_pending.is_empty())
	_check("开关关：reaction_slice_deferred / reaction_slice_wait_steps 增量均为 0",
		_ctr(KEY_DEFERRED) - d0 == 0 and _ctr(KEY_WAIT) - w0 == 0)
	_c1_order = _order_of(_spy.calls, 0, cands)
	_c1_per_target = _per_target(cands)
	_check("开关关：结算次序覆盖全部 20 个候选各一次（记为基准次序 + 逐目标结果）", _covers_all(_c1_order, N))
	_bump_frame()
	_sys.detect_reactions()
	_check("开关关：后续 detect_reactions() 无补结算", _spy.calls.size() == N)


func _c2_slice_basic() -> void:
	print("── 2. 开关开·结算帽开·保帧开·N=6·20 候选：触发当步 6 → 之后每次 detect_reactions() ≤6 → 第 4 次调用结完 ──")
	_check("前导：分片条件成立（queue_on 且 boost_mode）",
		DamagePipeline.queue_on() and PerfGovernor.boost_mode())
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var head: Node2D = nodes[0]
	var cands: Array = nodes.slice(1)
	var d0 := _ctr(KEY_DEFERRED)
	var w0 := _ctr(KEY_WAIT)
	var f := GameConfig.frame_stamp
	# 第 1 次调用 = 触发当步
	_sys._spread_reaction(head, 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("第 1 次（触发当步）：只结算 6 个", _spy.calls.size() == QUOTA, "结算 %d" % _spy.calls.size())
	_check("第 1 次：6 次结算帧号 = 触发当步", _frames_in(_spy.calls, 0, QUOTA, f))
	_check("第 1 次：顺延任务 1 条、游标 6",
		_cursors() == [QUOTA])
	_check("第 1 次：reaction_slice_deferred +14、reaction_slice_wait_steps +0",
		_ctr(KEY_DEFERRED) - d0 == N - QUOTA and _ctr(KEY_WAIT) - w0 == 0,
		"deferred+%d wait+%d" % [_ctr(KEY_DEFERRED) - d0, _ctr(KEY_WAIT) - w0])
	# 第 2 次 = 下一物理步
	_bump_frame()
	_sys.detect_reactions()
	_check("第 2 次（下一物理步）：+6，累计 12", _spy.calls.size() == 2 * QUOTA, "累计 %d" % _spy.calls.size())
	_check("第 2 次：这 6 次结算帧号 = 本步", _frames_in(_spy.calls, QUOTA, 2 * QUOTA, f + 1))
	_check("第 2 次：wait_steps +6（各等 1 步）", _ctr(KEY_WAIT) - w0 == QUOTA)
	_sys.detect_reactions()
	_check("同一物理步再调一次：额度不重置，+0", _spy.calls.size() == 2 * QUOTA)
	# 第 3 次
	_bump_frame()
	_sys.detect_reactions()
	_check("第 3 次：+6，累计 18", _spy.calls.size() == 3 * QUOTA, "累计 %d" % _spy.calls.size())
	_check("第 3 次：wait_steps 累计 18（6×1 + 6×2）", _ctr(KEY_WAIT) - w0 == 18)
	_check("第 3 次：顺延任务仍 1 条（未结完）", _sys._spread_pending.size() == 1)
	# 第 4 次
	_bump_frame()
	_sys.detect_reactions()
	_check("第 4 次：+2，累计 20（全部结完）", _spy.calls.size() == N, "累计 %d" % _spy.calls.size())
	_check("第 4 次后：顺延任务为空", _sys._spread_pending.is_empty())
	_check("wait_steps 累计 24（6×1 + 6×2 + 2×3）、spread_wait_max == 3",
		_ctr(KEY_WAIT) - w0 == 24 and _sys.spread_wait_max() == 3,
		"wait+%d max=%d" % [_ctr(KEY_WAIT) - w0, _sys.spread_wait_max()])
	_check("reaction_slice_deferred 全程只计 14", _ctr(KEY_DEFERRED) - d0 == N - QUOTA)
	_check("总结算数 = 20，每个候选恰一次", _covers_all(_order_of(_spy.calls, 0, cands), N))
	_check("结算次序 = 候选次序（与开关关时同序）", _order_of(_spy.calls, 0, cands) == _c1_order)
	_bump_frame()
	_sys.detect_reactions()
	_check("结完后再调：无补结算", _spy.calls.size() == N)


func _c2b_quota_floor() -> void:
	print("── 2b. 注入 spread_slice_n = 0 / 负数 → 每步额度保底 1（顺延任务不致只进不出） ──")
	ElementalSystem.spread_slice_n = 0
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var d0 := _ctr(KEY_DEFERRED)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("spread_slice_n=0：触发当步仍结算 1（保底）", _spy.calls.size() == 1, "结算 %d" % _spy.calls.size())
	_check("spread_slice_n=0：顺延 19", _ctr(KEY_DEFERRED) - d0 == N - 1 and _cursors() == [1], str(_cursors()))
	_sys.detect_reactions()
	_check("spread_slice_n=0：同一物理步再调不重置额度（仍 1）", _spy.calls.size() == 1)
	_bump_frame()
	_sys.detect_reactions()
	_check("spread_slice_n=0：下一物理步再结算 1", _spy.calls.size() == 2)
	ElementalSystem.spread_slice_n = -5
	_bump_frame()
	_sys.detect_reactions()
	_check("spread_slice_n=-5：下一步同样结算 1（负数不报错、不卡死）", _spy.calls.size() == 3, "累计 %d" % _spy.calls.size())
	var steps := _drain(40)
	_check("spread_slice_n=-5：余下每步恰 1、逐步结完（17 步）、总结算 20",
		steps.size() == N - 3 and _max(steps) == 1 and _spy.calls.size() == N,
		"steps=%s 结算 %d" % [str(steps), _spy.calls.size()])
	_check("总结算覆盖全部 20 个候选各一次、顺延任务清空",
		_covers_all(_order_of(_spy.calls, 0, nodes.slice(1)), N) and _sys._spread_pending.is_empty())


func _c3_two_spreads_same_step() -> void:
	print("── 3. 同一物理步两次扩散（直调 _spread_reaction ×2）：当步总结算 ≤ N，额度共用 ──")
	_bump_frame()
	var a := _build_cluster(A_POS, N)
	var b := _build_cluster(B_POS, N)
	var d0 := _ctr(KEY_DEFERRED)
	_sys._spread_reaction(a[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_sys._spread_reaction(b[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("当步总结算 6（≤ N=6）：第一次扩散吃满额度，第二次得 0",
		_spy.calls.size() == QUOTA, "结算 %d" % _spy.calls.size())
	_check("顺延任务 2 条、游标 [6, 0]", _cursors() == [QUOTA, 0], str(_cursors()))
	_check("reaction_slice_deferred +34（14 + 20）", _ctr(KEY_DEFERRED) - d0 == (N - QUOTA) + N)
	var steps := _drain(12)
	_check("之后每物理步 ≤ 6", _max(steps) <= QUOTA, str(steps))
	_check("总结算 40 = 两簇候选之和", _spy.calls.size() == 2 * N, "结算 %d" % _spy.calls.size())
	_check("次序：第一簇 20 个全部先于第二簇（先到先处理）", _fifo_order(a, b))


func _c3b_real_path_same_step() -> void:
	print("── 3b. 同一物理步：tick() 绽放爆发扩散 + detect_reactions() 过载扩散（生产调用路径）──")
	_bump_frame()
	var a := _build_cluster(A_POS, N)              # a[0]：绽放宿主
	var b := _build_cluster(B_POS, N)              # b[0]：过载宿主
	var rxn_ltg := GameConst.ReactionType.RXN_FIR_LTG
	var rxn_den := GameConst.ReactionType.RXN_HYD_DEN
	_sys.register_host(a[0])
	_sys.register_host(b[0])
	_sys.apply_attach(a[0], GameConst.Element.HYD, 30.0, {"snapshot": SNAP})
	_sys.apply_attach(a[0], GameConst.Element.DEN, 30.0)
	_bump_frame()
	_sys.detect_reactions()                        # 绽放挂账（延迟 0.75s）
	var st_a: ElementalState = (a[0] as Enemy).elemental
	_check("前导：绽放已挂账（bloom_active）", st_a != null and st_a.bloom_active)
	var d0 := _ctr(KEY_DEFERRED)
	_bump_frame()                                  # 本物理步：绽放爆发 + 过载触发
	_sys.tick(1.6)                                 # 绽放到期爆发：主目标 + r120 扩散
	_check("tick() 绽放爆发：主目标 1 + 扩散 6（额度吃满）",
		_spy.calls.size() == 1 + QUOTA, "结算 %d" % _spy.calls.size())
	_sys.apply_attach(b[0], GameConst.Element.FIR, 30.0, {"snapshot": SNAP})
	_sys.apply_attach(b[0], GameConst.Element.LTG, 30.0)
	_sys.detect_reactions()                        # 入口先消化（额度 0）→ 再检测：过载触发
	_check("同一步 detect_reactions()：过载主目标 1 + 扩散 0（额度已用尽）",
		_count_calls(rxn_ltg, b[0]) == 1 and _count_spread(rxn_ltg, b[0]) == 0)
	var spread_n: int = _count_spread(rxn_den, a[0]) + _count_spread(rxn_ltg, b[0])
	_check("当步扩散总结算 6（≤ N=6）：绽放爆发与过载共用同一物理步额度", spread_n == QUOTA, "扩散结算 %d" % spread_n)
	_check("顺延任务 2 条、游标 [6, 0]；deferred +34",
		_cursors() == [QUOTA, 0] and _ctr(KEY_DEFERRED) - d0 == (N - QUOTA) + N, str(_cursors()))
	var steps := _drain(12)
	_check("之后每物理步 ≤ 6", _max(steps) <= QUOTA, str(steps))
	_check("总结算 42 = 两主目标 + 40 候选", _spy.calls.size() == 2 + 2 * N, "结算 %d" % _spy.calls.size())
	_check("顺延任务带着自己的反应：绽放簇 20 个全记 RXN_HYD_DEN、过载簇全记 RXN_FIR_LTG",
		_count_spread(rxn_den, a[0]) == N and _count_spread(rxn_ltg, b[0]) == N)


func _c4_dead_and_freed() -> void:
	print("── 4. 顺延期间候选死亡 / queue_free() 释放 → 轮到它时跳过、不报错、不占额度 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var head: Node2D = nodes[0]
	# 散兵（不入池）：queue_free 用，免动池账
	var lone := Enemy.new()
	tree.get_root().add_child(lone)
	lone.uid = 900001
	lone.hp = 1000.0
	lone.position = A_POS + Vector2(12.0, -9.0)
	_alive_enemies.append(lone)
	_grid.rebuild(_alive_enemies)
	var total := N + 1
	var d0 := _ctr(KEY_DEFERRED)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(head, 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("前导：触发当步结算 6、顺延 15", _spy.calls.size() == QUOTA and _ctr(KEY_DEFERRED) - d0 == total - QUOTA,
		"结算 %d deferred+%d" % [_spy.calls.size(), _ctr(KEY_DEFERRED) - d0])
	var task: Dictionary = _sys._spread_pending[0]
	var deferred: Array = (task["cands"] as Array).slice(int(task["cur"]))
	var dead_one: Variant = null
	for c: Variant in deferred:
		if c != lone:
			dead_one = c
			break
	dead_one.dead = true
	var hp_dead: float = dead_one.hp
	lone.queue_free()
	await tree.process_frame
	await tree.process_frame
	_check("前导：散兵已释放（queue_free 生效）", not is_instance_valid(lone))
	_bump_frame()
	_sys.detect_reactions()
	_check("轮到已死 / 已释放候选：跳过且不占额度——本步仍结算满 6",
		_spy.calls.size() == 2 * QUOTA, "累计 %d" % _spy.calls.size())
	_check("已死候选未被结算（无它的结算记录、血量不变）",
		_count_uid(int(dead_one.uid)) == 0 and is_equal_approx(float(dead_one.hp), hp_dead),
		"uid=%s hp=%s/%s" % [str(dead_one.uid), str(dead_one.hp), str(hp_dead)])
	_check("已释放候选未被结算（无 uid 900001 的结算记录）", _count_uid(900001) == 0)
	_check("本步 wait_steps +6（跳过的不计）", _ctr(KEY_WAIT) - w0 == QUOTA)
	var steps := _drain(8)
	_check("余下逐步结完：每步 ≤ 6", _max(steps) <= QUOTA, str(steps))
	_check("总结算 19 = 21 − 2（已死、已释放各跳过 1）", _spy.calls.size() == total - 2, "结算 %d" % _spy.calls.size())
	_check("wait_steps 累计 21（6×1 + 6×2 + 1×3）；deferred 仍为 15",
		_ctr(KEY_WAIT) - w0 == 21 and _ctr(KEY_DEFERRED) - d0 == total - QUOTA,
		"wait+%d deferred+%d" % [_ctr(KEY_WAIT) - w0, _ctr(KEY_DEFERRED) - d0])


func _c5_clear() -> void:
	print("── 5. clear_spread_pending()：顺延任务清空，后续 detect_reactions() 不再结算旧候选 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var head: Node2D = nodes[0]
	var d0 := _ctr(KEY_DEFERRED)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(head, 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("前导：触发当步结算 6、顺延 14", _spy.calls.size() == QUOTA and _ctr(KEY_DEFERRED) - d0 == N - QUOTA)
	_sys.clear_spread_pending()
	_check("clear_spread_pending() 后顺延任务为空", _sys._spread_pending.is_empty())
	for i in range(3):
		_bump_frame()
		_sys.detect_reactions()
	_check("后续 3 个物理步的 detect_reactions() 不再结算旧候选", _spy.calls.size() == QUOTA)
	_check("clear 不动观测计数：deferred 仍 +14、wait_steps +0、spread_wait_max 0",
		_ctr(KEY_DEFERRED) - d0 == N - QUOTA and _ctr(KEY_WAIT) - w0 == 0 and _sys.spread_wait_max() == 0)
	_sys._spread_reaction(head, 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("清空后新一次扩散照常分片：当步 6、再顺延 14",
		_spy.calls.size() == 2 * QUOTA and _ctr(KEY_DEFERRED) - d0 == 2 * (N - QUOTA))
	var steps := _drain(8)
	_check("新任务逐步结完：总结算 26（第一次留下 6 + 第二次 20）",
		_max(steps) <= QUOTA and _spy.calls.size() == QUOTA + N,
		"结算 %d steps=%s" % [_spy.calls.size(), str(steps)])


func _c5b_clear_keeps_wait_max() -> void:
	print("── 5b. clear_spread_pending() 只清任务、不清最长等待步数 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_bump_frame()
	_sys.detect_reactions()
	_check("前导：消化一步后累计 12，spread_wait_max == 1",
		_spy.calls.size() == 2 * QUOTA and _sys.spread_wait_max() == 1, "累计 %d max=%d" % [_spy.calls.size(), _sys.spread_wait_max()])
	_sys.clear_spread_pending()
	_check("清空后：顺延任务为空，spread_wait_max 仍为 1",
		_sys._spread_pending.is_empty() and _sys.spread_wait_max() == 1)
	_bump_frame()
	_sys.detect_reactions()
	_check("清空后：不再结算旧候选、wait_steps 不再增长",
		_spy.calls.size() == 2 * QUOTA and _ctr(KEY_WAIT) - w0 == QUOTA)


func _c6_queue_closed_midway() -> void:
	print("── 6. 顺延途中 DamagePipeline.queue_on() 变假（关态）→ 下一次 detect_reactions() 一次结完 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var w0 := _ctr(KEY_WAIT)
	var d0 := _ctr(KEY_DEFERRED)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_bump_frame()
	_sys.detect_reactions()
	_check("前导：触发当步 6 + 下一物理步 6 = 12，余 8 顺延", _spy.calls.size() == 2 * QUOTA and _cursors() == [2 * QUOTA])
	DamagePipeline.queue_override = 0             # 顺延途中转关态
	_check("前导：queue_on() 已为假", not DamagePipeline.queue_on())
	_bump_frame()
	_sys.detect_reactions()
	_check("关态下一次结完：+8，累计 20", _spy.calls.size() == N, "累计 %d" % _spy.calls.size())
	_check("关态下一次结完：顺延任务为空", _sys._spread_pending.is_empty())
	_check("这 8 个各等 2 步：wait_steps 累计 22（6×1 + 8×2）、spread_wait_max == 2",
		_ctr(KEY_WAIT) - w0 == 22 and _sys.spread_wait_max() == 2,
		"wait+%d max=%d" % [_ctr(KEY_WAIT) - w0, _sys.spread_wait_max()])
	_check("deferred 仍为 14", _ctr(KEY_DEFERRED) - d0 == N - QUOTA)


func _c6b_switch_off_midway() -> void:
	print("── 6b. 顺延途中开关被关掉 → 下一次 detect_reactions() 忽略额度一次结完 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_bump_frame()
	_sys.detect_reactions()
	_check("前导：触发当步 6 + 下一物理步 6 = 12，余 8 顺延", _spy.calls.size() == 2 * QUOTA and _cursors() == [2 * QUOTA])
	ElementalSystem.spread_slice_on = false       # 顺延途中开关关
	_bump_frame()
	_sys.detect_reactions()
	_check("开关关后一次结完：+8，累计 20、顺延任务为空",
		_spy.calls.size() == N and _sys._spread_pending.is_empty(), "累计 %d" % _spy.calls.size())
	_check("wait_steps 累计 22（6×1 + 8×2）", _ctr(KEY_WAIT) - w0 == 22)
	_bump_frame()
	var before := _spy.calls.size()
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("开关关后新扩散不分片：当步 20 个全部结算", _spy.calls.size() - before == N and _sys._spread_pending.is_empty())


func _c6c_boost_off_midway() -> void:
	print("── 6c. 分片开着·已有顺延任务时把保帧关掉（PerfGovernor.boost_override = 0）→ 下一次 detect_reactions() 一次消化完 ──")
	_check("前导：分片条件成立（queue_on 且 boost_mode）",
		DamagePipeline.queue_on() and PerfGovernor.boost_mode())
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_bump_frame()
	_sys.detect_reactions()
	_check("前导：触发当步 6 + 下一物理步 6 = 12，余 8 顺延", _spy.calls.size() == 2 * QUOTA and _cursors() == [2 * QUOTA])
	PerfGovernor.boost_override = 0              # 保帧关：反应入队条件不再成立
	_check("前导：queue_on 仍真、boost_mode 已假", DamagePipeline.queue_on() and not PerfGovernor.boost_mode())
	_bump_frame()
	_sys.detect_reactions()
	_check("保帧关后一次消化完：+8，累计 20、_spread_pending 清空（不留尾巴）",
		_spy.calls.size() == N and _sys._spread_pending.is_empty(), "累计 %d" % _spy.calls.size())
	_check("wait_steps 累计 22（6×1 + 8×2）、spread_wait_max == 2",
		_ctr(KEY_WAIT) - w0 == 22 and _sys.spread_wait_max() == 2,
		"wait+%d max=%d" % [_ctr(KEY_WAIT) - w0, _sys.spread_wait_max()])


func _c7_closed_state_switch_on() -> void:
	print("── 7. 关态下开关开：不分片（当步全部结算） ──")
	DamagePipeline.queue_override = 0
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var d0 := _ctr(KEY_DEFERRED)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("关态 + 开关开：当步一次结算 20 个候选", _spy.calls.size() == N, "结算 %d" % _spy.calls.size())
	_check("关态：顺延任务为空、deferred / wait_steps 增量 0",
		_sys._spread_pending.is_empty() and _ctr(KEY_DEFERRED) - d0 == 0 and _ctr(KEY_WAIT) - w0 == 0)


func _c7b_queue_on_boost_off() -> void:
	print("── 7b. 开关开·结算帽开（queue_override=1）·保帧关（PerfGovernor.boost_override = 0）→ 不分片 ──")
	PerfGovernor.boost_override = 0
	_check("前导：queue_on 真、boost_mode 假（反应仍同步直结的工况）",
		DamagePipeline.queue_on() and not PerfGovernor.boost_mode())
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var cands: Array = nodes.slice(1)
	var d0 := _ctr(KEY_DEFERRED)
	var w0 := _ctr(KEY_WAIT)
	var f := GameConfig.frame_stamp
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("保帧关：触发当步全部结算（20 个），全在触发当步", _frames_in(_spy.calls, 0, N, f),
		"结算 %d" % _spy.calls.size())
	_check("保帧关：顺延任务为空、deferred / wait_steps 增量 0",
		_sys._spread_pending.is_empty() and _ctr(KEY_DEFERRED) - d0 == 0 and _ctr(KEY_WAIT) - w0 == 0)
	_check("保帧关：结算次序同开关关", _order_of(_spy.calls, 0, cands) == _c1_order)
	_check("保帧关：逐目标结果同开关关（每候选结算次数 + base_atk）",
		_per_target(cands) == _c1_per_target, "%s vs %s" % [str(_per_target(cands).slice(0, 3)), str(_c1_per_target.slice(0, 3))])
	_bump_frame()
	_sys.detect_reactions()
	_check("保帧关：后续 detect_reactions() 无补结算", _spy.calls.size() == N)


func _c8_uid_reuse() -> void:
	print("── 8. 顺延期间候选归池复用（EnemyPool.release → acquire → spawn 换 uid）→ 轮到它时跳过、新怪不掉血 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var head: Node2D = nodes[0]
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(head, 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	var task: Dictionary = _sys._spread_pending[0]
	var deferred: Array = (task["cands"] as Array).slice(int(task["cur"]))
	var victim := deferred[0] as Enemy
	var old_uid := int(victim.uid)
	var old_pos: Vector2 = victim.position
	# 真实归池复用：release 压回空闲栈 → acquire 后进先出取回同一节点 → spawn 换新 uid
	_enemy_pool.release(victim)
	var again: Enemy = _enemy_pool.acquire()
	if again == null or again != victim:
		_check("前导：归池后取回同一节点", false, "acquire=%s victim=%s" % [str(again), str(victim)])
		return
	_check("前导：归池后取回同一节点", true)
	again.spawn(_make_enemy_data("E_SLICE_REUSE"), 1, 0)
	again.position = old_pos
	_grid.rebuild(_alive_enemies)
	_check("前导：复用后 uid 已换、满血、未死",
		int(victim.uid) != old_uid and not victim.dead and is_equal_approx(victim.hp, victim.max_hp),
		"uid %d→%d dead=%s hp=%s" % [old_uid, int(victim.uid), str(victim.dead), str(victim.hp)])
	var new_uid := int(victim.uid)
	_bump_frame()
	_sys.detect_reactions()
	_check("轮到已复用的候选：跳过且不占额度——本步仍结算满 6", _spy.calls.size() == 2 * QUOTA, "累计 %d" % _spy.calls.size())
	_check("新怪不掉血：无它新 uid 的结算记录、血量仍满",
		_count_uid(new_uid) == 0 and is_equal_approx(victim.hp, victim.max_hp),
		"calls(new_uid)=%d hp=%s" % [_count_uid(new_uid), str(victim.hp)])
	_check("归池前也未被结算（无旧 uid 的结算记录）", _count_uid(old_uid) == 0)
	var steps := _drain(8)
	_check("余下逐步结完：每步 ≤ 6", _max(steps) <= QUOTA, str(steps))
	_check("总结算 19 = 20 − 1（复用的那只被跳过）", _spy.calls.size() == N - 1, "结算 %d" % _spy.calls.size())
	_check("wait_steps 累计 21（6×1 + 6×2 + 1×3）、spread_wait_max == 3",
		_ctr(KEY_WAIT) - w0 == 21 and _sys.spread_wait_max() == 3,
		"wait+%d max=%d" % [_ctr(KEY_WAIT) - w0, _sys.spread_wait_max()])


func _c9_real_overload_path() -> void:
	print("── 9. 生产路径：detect_reactions() 检出过载 → 触发当步扩散 6 → 后续入口先消化 ──")
	_bump_frame()
	var nodes := _build_cluster(A_POS, N)
	var head: Enemy = nodes[0]
	var rxn := GameConst.ReactionType.RXN_FIR_LTG
	_sys.register_host(head)
	_sys.apply_attach(head, GameConst.Element.FIR, 30.0, {"snapshot": SNAP})
	_sys.apply_attach(head, GameConst.Element.LTG, 30.0)
	var d0 := _ctr(KEY_DEFERRED)
	var r0 := _ctr(&"reaction_triggered")
	_bump_frame()
	_sys.detect_reactions()
	_check("触发当步：过载主目标 1 + 扩散 6", _spy.calls.size() == 1 + QUOTA, "结算 %d" % _spy.calls.size())
	_check("触发当步：顺延 1 条（游标 6）、deferred +14",
		_cursors() == [QUOTA] and _ctr(KEY_DEFERRED) - d0 == N - QUOTA)
	_bump_frame()
	_sys.detect_reactions()
	_check("下一物理步：入口先消化 +6（累计 13），无新反应触发",
		_spy.calls.size() == 1 + 2 * QUOTA and _ctr(&"reaction_triggered") - r0 == 1, "累计 %d" % _spy.calls.size())
	var steps := _drain(8)
	_check("余下逐步结完：每步 ≤ 6", _max(steps) <= QUOTA, str(steps))
	_check("总结算 21 = 主目标 + 20 候选；主目标恰 1 次",
		_spy.calls.size() == N + 1 and _count_calls(rxn, head) == 1, "结算 %d" % _spy.calls.size())


func _c10_frame_stamp_wrap() -> void:
	print("── 10. GameConfig.frame_stamp 回绕（0xFFFFFF → 0）：额度按帧重置、等待步数按回绕差计 ──")
	var stamp0 := GameConfig.frame_stamp
	GameConfig.frame_stamp = 0xFFFFFF
	var nodes := _build_cluster(A_POS, N)
	var w0 := _ctr(KEY_WAIT)
	_sys._spread_reaction(nodes[0], 90.0, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)
	_check("回绕前一帧触发：当步结算 6、顺延 1 条", _spy.calls.size() == QUOTA and _sys._spread_pending.size() == 1)
	GameConfig.frame_stamp = 0                      # 模拟 GameConfig.advance_frame 回绕
	_sys.detect_reactions()
	_check("回绕后第一帧：额度重置，再结算 6", _spy.calls.size() == 2 * QUOTA, "累计 %d" % _spy.calls.size())
	_check("等待步数按回绕差计：wait_steps +6（各等 1 步）、spread_wait_max == 1",
		_ctr(KEY_WAIT) - w0 == QUOTA and _sys.spread_wait_max() == 1,
		"wait+%d max=%d" % [_ctr(KEY_WAIT) - w0, _sys.spread_wait_max()])
	GameConfig.frame_stamp = stamp0


# ── 支撑 ──────────────────────────────────────────────────────────
func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append(p_name)
		print("FAIL | %s | %s" % [p_name, p_detail])


func _summary() -> void:
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	print("════════════════════════════════════════")


func _setup_world() -> void:
	_enemy_pool = EnemyPool.new()
	_enemy_pool.name = "SliceEnemyPool"
	tree.get_root().add_child(_enemy_pool)
	_enemy_pool.setup(&"slice_enemy", load(ENEMY_SCENE), POOL_CAP)
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720, 1280), 192.0)
	_spy = SpyPipeline.new()
	_sys = ElementalSystem.new()
	_sys.name = "SliceElementalSystem"
	tree.get_root().add_child(_sys)
	_sys.pipeline = _spy
	_sys.enemy_grid = _grid
	_alive_enemies.clear()
	ElementalSystem.spread_slice_on = true
	ElementalSystem.spread_slice_n = QUOTA
	DamagePipeline.queue_override = 1
	PerfGovernor.boost_override = 1             # 分片路径 = 结算帽开 ∧ 保帧开（反应入队的同一条件）


func _teardown_world() -> void:
	ElementalSystem.spread_slice_on = false
	ElementalSystem.spread_slice_n = 16
	_alive_enemies.clear()
	if _sys != null:
		_sys.free()
		_sys = null
	_spy = null
	if _enemy_pool != null:
		_enemy_pool.free()
		_enemy_pool = null
	_grid = null


func _make_enemy_data(p_id: String, p_hp: float = 1000.0) -> EnemyData:
	var d := EnemyData.new()
	d.id = StringName(p_id)
	d.display_name = p_id
	d.hp_base = p_hp
	d.spd_base = 0.0                           # 静止敌（几何确定性）
	d.dmg_base = 8.0
	d.exp_base = 3.0
	d.tp_cost = 1.0
	d.hitbox_r = 14.0
	return d


func _spawn_enemy(p_data: EnemyData, p_pos: Vector2) -> Enemy:
	var e := _enemy_pool.acquire() as Enemy
	e.spawn(p_data, 1, 0)
	e.position = p_pos
	_alive_enemies.append(e)
	_grid.rebuild(_alive_enemies)
	return e


func _build_cluster(p_center: Vector2, p_n: int) -> Array:
	# 返回 [头敌, 环上候选 × p_n]（候选距头 30px，全在过载半径内）
	var nodes: Array = [_spawn_enemy(_make_enemy_data("E_SLICE_HEAD"), p_center)]
	for i in range(p_n):
		var ang := TAU * float(i) / float(p_n)
		nodes.append(_spawn_enemy(_make_enemy_data("E_SLICE_%02d" % i),
			p_center + Vector2.from_angle(ang) * RING_R))
	return nodes


func _bump_frame() -> void:
	GameConfig.frame_stamp += 1                # 物理步推进（GameLoop 帧序的测试侧替身）


func _ctr(p_key: StringName) -> int:
	return DebugStats.get_counter(p_key)


func _cursors() -> Array:
	var out: Array = []
	for t: Dictionary in _sys._spread_pending:
		out.append(int(t["cur"]))
	return out


func _order_of(p_calls: Array, p_from: int, p_nodes: Array) -> Array:
	# p_from 起每次结算的目标在 p_nodes 里的下标（不在其中记 -1）
	var out: Array = []
	for i in range(p_from, p_calls.size()):
		out.append(p_nodes.find(p_calls[i][3]))
	return out


func _covers_all(p_order: Array, p_n: int) -> bool:
	if p_order.size() != p_n:
		return false
	var seen: Dictionary = {}
	for v in p_order:
		if int(v) < 0 or int(v) >= p_n or seen.has(int(v)):
			return false
		seen[int(v)] = true
	return true


func _frames_in(p_calls: Array, p_from: int, p_to: int, p_frame: int) -> bool:
	if p_calls.size() != p_to:
		return false
	for i in range(p_from, p_to):
		if int(p_calls[i][2]) != p_frame:
			return false
	return true


func _per_target(p_nodes: Array) -> Array:
	# 逐候选结果：[结算次数, base_atk 合计]（按 p_nodes 下标）
	var out: Array = []
	for i in range(p_nodes.size()):
		var n := 0
		var atk := 0.0
		for c in _spy.calls:
			if c[3] == p_nodes[i]:
				n += 1
				atk += float(c[4])
		out.append([n, atk])
	return out


func _fifo_order(p_a: Array, p_b: Array) -> bool:
	var ca: Array = p_a.slice(1)
	var cb: Array = p_b.slice(1)
	for i in range(_spy.calls.size()):
		var in_a := ca.find(_spy.calls[i][3]) >= 0
		if (i < N) != in_a:
			return false
	return _spy.calls.size() == 2 * N


func _drain(p_max_steps: int) -> Array:
	# 逐物理步调 detect_reactions() 直到顺延任务清空，返回每步结算数
	var steps: Array = []
	for i in range(p_max_steps):
		if _sys._spread_pending.is_empty():
			break
		_bump_frame()
		var before := _spy.calls.size()
		_sys.detect_reactions()
		steps.append(_spy.calls.size() - before)
	return steps


func _max(p_arr: Array) -> int:
	var m := 0
	for v in p_arr:
		m = maxi(m, int(v))
	return m


func _count_uid(p_uid: int) -> int:
	var n := 0
	for c in _spy.calls:
		if int(c[0]) == p_uid:
			n += 1
	return n


func _count_calls(p_rxn: int, p_target: Node2D) -> int:
	var n := 0
	for c in _spy.calls:
		if int(c[1]) == p_rxn and c[3] == p_target:
			n += 1
	return n


func _count_spread(p_rxn: int, p_main: Node2D) -> int:
	# 该反应在主目标之外的结算数（= 反应扩散逐目标结算数）
	var n := 0
	for c in _spy.calls:
		if int(c[1]) == p_rxn and c[3] != p_main:
			n += 1
	return n
