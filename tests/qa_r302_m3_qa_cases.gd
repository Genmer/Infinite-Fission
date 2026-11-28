# tests/qa_r302_m3_qa_cases.gd —— R302 M3 QA 独立测试用例体（入口运行时加载）。
# 编码员三套件之外的缺口：
#   A1 T2 真管线顺延对拍（20 候选：入队节奏、逐目标终血逐位、dropped_dupe）。
#   A2/A4 M3-9 (a)(c)：两簇共享目标的真管线数字（折返 / 各落一次 / 同帧阻尼 0.6 档 vs 顺延后 1.0）。
#   A3 M3-9 (b)：顺延到下一步的结算与同帧新触发打到同一目标 → 第二次折返。
#   A5 M3-5 关态下三开关全开：_stats / _src_enq_total / _src_land_total / 派发队逐位不变。
#   A6 M3-4 合并事件进派发队的次序事实（按冲刷收尾入队，不是「最后一张票据之后、下一张落地条目之前」）。
#   B1 T1 真副武（僚机副本，player._make_weapon_copy 真武器脚本）240 步错相对拍 + weapon_lod_skip。
#   B2 三开关打开时 1Hz DIAG 行既有键与键序不变。
#   B3/B4 换局清顺延：真 GameLoop.start_run() / continue_run()（headless 测试档 run_save_test.cfg，
#       用后 RunSave.clear() 删除——跑前该文件不存在，跑后目录恢复原样）。
# 夹具：真管线臂 = EnemyPool + SpaceGrid + 真件 ElementalSystem + 真 DamagePipeline
# （照 qa_r302_m3_t2_slice_cases / qa_r302_m3_s1_burstagg_cases）；桩目标 RecTarget
# 照 qa_r302_m3_s1_burstagg_cases（绕开 EnemySimFacade，只扣血）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const ENEMY_SCENE := "res://scenes/combat/enemies/enemy.tscn"
const DT := 1.0 / 60.0
const RING_R := 30.0
const SPREAD_R := 90.0
const SNAP := 100.0
const COEF := 1.2
const QUOTA := 6
const POOL_CAP := 96
const SEED := 20261128
const A_POS := Vector2(200, 600)
const B_POS := Vector2(360, 600)      # 距 A 头 160：两簇 104 半径内只有中点 X 共享
const X_POS := Vector2(280, 600)
const N_RING := 20
const B_RING := 19
const NOW_L1 := 65000
const EXPECTED_CASES := 45            # 用例数守卫（含守卫自身）


class RecTarget extends Enemy:
	# 桩结算目标（票据/直击目标硬类型 Enemy）：绕开 EnemySimFacade 与闪白计时，只扣血
	func take_result(p_r: DamageResult) -> void:
		apply_damage(p_r.final_value)

	func apply_damage(p_value: float) -> bool:
		if dead:
			return false
		hp -= maxf(p_value, 0.0)
		if hp <= 0.0:
			hp = 0.0
			dead = true
		return dead


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved := {}
var _pool: EnemyPool
var _grid: SpaceGrid
var _pipe: DamagePipeline
var _sys: ElementalSystem
var _enemies: Array[Node2D] = []
var _gl: GameLoop = null
var _main_node: Node = null
var _copy: WeaponBase = null
var _copies_backup: Array = []
var _completed := false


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
	_saved = {
		"qov": DamagePipeline.queue_override, "budget": DamagePipeline.settle_budget_override,
		"time_gate": DamagePipeline.time_gate_override, "cap": DamagePipeline.landing_cap_override,
		"stale": DamagePipeline.stale_force_cap, "burst_land": DamagePipeline.burst_land_override,
		"probe": DamagePipeline.land_probe, "agg": DamagePipeline.burst_agg_on,
		"slice": ElementalSystem.spread_slice_on, "slice_n": ElementalSystem.spread_slice_n,
		"stagger": Player.sub_group_stagger, "fullload": Enemy.fullload_override,
		"boost": PerfGovernor.boost_override, "tier": PerfGovernor.tier_override,
		"ltier": PerfGovernor.load_tier_override,
		"mode": PerfGovernor.mode_override, "deep": PerfGovernor.deep_override,
		"frame": GameConfig.frame_stamp, "meta": Meta._settings.duplicate(true),
		"wbeats": WeaponBase.lod_beats, "wdbl": WeaponBase.lod_dt_doubled,
	}
	PerfGovernor.set_process(false)
	_p_defaults()
	_a1_real_slice()
	_a9a_overlap()
	_a9b_defer_new()
	_a9c_damping()
	_a5_closed_all_on()
	_a6_agg_order()
	await _boot_scene()
	_b1_real_copy()
	await _b2_diag_keys()
	await _b3_start_run()
	await _b4_continue_run()
	await _cleanup()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 前置 ──────────────────────────────────────────────────────────
func _p_defaults() -> void:
	print("── P 三开关缺省 ──")
	_check("P 进套件时 sub_group_stagger / spread_slice_on / burst_agg_on 均为 false 且 spread_slice_n == 16",
		not Player.sub_group_stagger and not ElementalSystem.spread_slice_on
			and not DamagePipeline.burst_agg_on and ElementalSystem.spread_slice_n == 16,
		"stagger=%s slice=%s agg=%s n=%d" % [str(Player.sub_group_stagger),
			str(ElementalSystem.spread_slice_on), str(DamagePipeline.burst_agg_on),
			ElementalSystem.spread_slice_n])


# ── 真管线台架 ────────────────────────────────────────────────────
func _open_pipe() -> void:
	DamagePipeline.settle_budget_override = 4096
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.queue_override = -1
	DamagePipeline.burst_land_override = -1
	DamagePipeline.land_probe = false
	PerfGovernor.boost_override = 1
	Enemy.fullload_override = 1


func _setup_world() -> void:
	_pool = EnemyPool.new()
	_pool.name = "M3QAEnemyPool"
	tree.get_root().add_child(_pool)
	_pool.setup(&"m3qa_enemy", load(ENEMY_SCENE), POOL_CAP)
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720, 1280), 192.0)
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_sys = ElementalSystem.new()
	_sys.name = "M3QAElemental"
	tree.get_root().add_child(_sys)
	_sys.pipeline = _pipe
	_sys.enemy_grid = _grid
	_enemies.clear()


func _teardown_world() -> void:
	_enemies.clear()
	if _sys != null:
		_sys.free()
		_sys = null
	_pipe = null
	if _pool != null:
		_pool.free()
		_pool = null
	_grid = null


func _mk_data() -> EnemyData:
	var d := EnemyData.new()
	d.id = StringName("E_M3QA")
	d.display_name = "M3QA 夹具"
	d.hp_base = 100000.0
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.tp_cost = 1.0
	d.hitbox_r = 14.0
	return d


func _spawn(p_pos: Vector2) -> Enemy:
	var e := _pool.acquire() as Enemy
	e.spawn(_mk_data(), 1, 0)
	e.position = p_pos
	_enemies.append(e)
	_grid.rebuild(_enemies)
	return e


func _bump() -> void:
	GameConfig.frame_stamp += 1


func _senq() -> int:
	return int(_pipe.stats().get("settle_enqueued", 0))


func _sdupe() -> int:
	return int(_pipe.stats().get("dropped_dupe", 0))


func _spread(head: Node2D) -> void:
	_sys._spread_reaction(head, SPREAD_R, SNAP, COEF, GameConst.ReactionType.RXN_FIR_LTG)


# ── A1 T2 真管线顺延对拍（20 候选） ───────────────────────────────
func _a1_arm(p_slice: bool) -> Dictionary:
	ElementalSystem.spread_slice_on = p_slice
	ElementalSystem.spread_slice_n = QUOTA
	_setup_world()
	_open_pipe()
	var head: Enemy = _spawn(A_POS)
	for i in range(N_RING):
		_spawn(A_POS + Vector2.from_angle(TAU * float(i) / float(N_RING)) * RING_R)
	var per_frame: Array = []
	var dd0 := _sdupe()
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	var e0 := _senq()
	_spread(head)
	per_frame.append(_senq() - e0)
	_pipe.flush_queue()
	var steps := 0
	while not _sys._spread_pending.is_empty() and steps < 64:
		_bump()
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		var e1 := _senq()
		_sys.detect_reactions()
		per_frame.append(_senq() - e1)
		_pipe.flush_queue()
		steps += 1
	_pipe.flush_queue()
	var out := {
		"per_frame": per_frame,
		"pending_empty": _sys._spread_pending.is_empty(),
		"hps": _hp_bytes(),
		"dupe": _sdupe() - dd0,
		"enq_total": _senq() - e0,
		"head_hp": var_to_bytes(head.hp),
	}
	_teardown_world()
	return out


func _a1_real_slice() -> void:
	print("── A1 T2 真管线顺延对拍：20 候选 × 开关关/开（n=6） ──")
	var off := _a1_arm(false)
	var on := _a1_arm(true)
	_check("A1 开关关：触发当步一次入队 20、顺延任务空、无补结算",
		off.per_frame == [20] and bool(off.pending_empty), str(off.per_frame))
	_check("A1 开关开：触发当步入队 6，之后每物理步 ≤6、第 4 步结完（6/6/6/2）",
		on.per_frame == [QUOTA, QUOTA, QUOTA, N_RING - 3 * QUOTA] and bool(on.pending_empty),
		str(on.per_frame))
	_check("A1 两臂总结算入队数相同（20）且每个候选终血逐位相同",
		int(on.enq_total) == int(off.enq_total) and int(off.enq_total) == N_RING
			and on.hps == off.hps,
		"enq %d/%d hp_same=%s" % [int(off.enq_total), int(on.enq_total), str(on.hps == off.hps)])
	_check("A1 dropped_dupe 增量两臂相同", int(on.dupe) == int(off.dupe),
		"dupe %d/%d" % [int(off.dupe), int(on.dupe)])
	_check("A1 头敌未被扩散结算（两臂 head hp 逐位不变）",
		on.head_hp == off.head_hp and on.head_hp == var_to_bytes(100000.0),
		"%s / %s" % [str(off.head_hp), str(on.head_hp)])


func _hp_bytes() -> Array:
	var out: Array = []
	for e in _enemies:
		out.append(var_to_bytes((e as Enemy).hp))
	return out


# ── A2 M3-9(a) 两簇共享目标 ──────────────────────────────────────
func _a9a_overlap() -> void:
	print("── A2 M3-9(a) 同一触发步两次扩散打同一目标（真管线，n=6） ──")
	var off := _a9a_arm(false)
	var on := _a9a_arm(true)
	_check("A2 开关关：第一簇扩散入队 21（20 环 + X）",
		int(off.enq_a) == N_RING + 1, "enq_a=%s" % str(off.enq_a))
	_check("A2 开关关：第二簇扩散入队 19 且 dropped_dupe +1（X 按幂等键折返）",
		int(off.enq_b) == B_RING and int(off.dupe) == 1,
		"enq_b=%s dupe=%s" % [str(off.enq_b), str(off.dupe)])
	_check("A2 开关关：X 落血恰一次", int(off.x_lands) == 1 and float(off.x_drop) > 0.0,
		"lands=%s drop=%s" % [str(off.x_lands), str(off.x_drop)])
	_check("A2 开关开：X 的两次结算落血数 + 折返数 == 2（守恒，是否各落一次见 FACT 行）",
		int(on.x_lands) + int(on.dupe) == 2,
		"lands=%s dupe=%s" % [str(on.x_lands), str(on.dupe)])
	_check("A2 开关开：X 总落血 ≥ 开关关（各落一次时总量上升，见 FACT 行）",
		float(on.x_drop) >= float(off.x_drop),
		"off_drop=%s on_drop=%s" % [str(off.x_drop), str(on.x_drop)])
	print("FACT | M3-9(a) 开关关：X 落血 %d 次、总量 %s、dropped_dupe +%d；开关开：X 落血 %d 次、总量 %s、dropped_dupe +%d（血量差 on-off=%s）"
		% [int(off.x_lands), str(off.x_drop), int(off.dupe), int(on.x_lands),
		str(on.x_drop), int(on.dupe), str(float(on.x_drop) - float(off.x_drop))])


func _a9a_arm(p_slice: bool) -> Dictionary:
	ElementalSystem.spread_slice_on = p_slice
	ElementalSystem.spread_slice_n = QUOTA
	_setup_world()
	_open_pipe()
	var head_a: Enemy = _spawn(A_POS)
	for i in range(N_RING):
		_spawn(A_POS + Vector2.from_angle(TAU * float(i) / float(N_RING)) * RING_R)
	var head_b: Enemy = _spawn(B_POS)
	for i in range(B_RING):
		_spawn(B_POS + Vector2.from_angle(TAU * float(i) / float(B_RING)) * RING_R)
	var x: Enemy = _spawn(X_POS)
	var dd0 := _sdupe()
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	var e0 := _senq()
	_spread(head_a)
	var enq_a := _senq() - e0
	_spread(head_b)
	var enq_b := _senq() - e0 - enq_a
	var dupe_trigger := _sdupe() - dd0
	var hp_before_flush := x.hp
	_pipe.flush_queue()
	var prev := x.hp
	var x_lands: int = 1 if x.hp < hp_before_flush else 0
	var guard := 0
	while not _sys._spread_pending.is_empty() and guard < 64:
		_bump()
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		_sys.detect_reactions()
		_pipe.flush_queue()
		if x.hp != prev:
			x_lands += 1
			prev = x.hp
		guard += 1
	var out := {
		"enq_a": enq_a, "enq_b": enq_b, "dupe": _sdupe() - dd0,
		"dupe_trigger": dupe_trigger, "x_drop": 100000.0 - x.hp,
		"x_lands": x_lands,
		"pending_empty": _sys._spread_pending.is_empty(),
	}
	_teardown_world()
	return out


# ── A3 M3-9(b) 顺延结算 + 同帧新触发同目标 ────────────────────────
func _a9b_defer_new() -> void:
	print("── A3 M3-9(b) 顺延到下一步的结算与下一步新触发的反应打到同一目标（真管线） ──")
	# 开关开臂：额度 19 / 合格 20（环成员）→ 恰 1 个顺延候选 X（最后一个）；digest 当步
	# 结算 X 后同帧再触发含 X 的扩散（剩余额度充足，必尝试结算 X）→ 按幂等键折返
	ElementalSystem.spread_slice_on = true
	ElementalSystem.spread_slice_n = N_RING - 1
	_setup_world()
	_open_pipe()
	var head: Enemy = _spawn(A_POS)
	for i in range(N_RING):
		_spawn(A_POS + Vector2.from_angle(TAU * float(i) / float(N_RING)) * RING_R)
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	_spread(head)
	var task: Dictionary = _sys._spread_pending[0]
	var x: Enemy = (task["cands"] as Array)[int(task["cur"])] as Enemy
	var b0: Enemy = _spawn(x.position + Vector2(90.0, 0.0))
	var x_hp0 := x.hp
	_pipe.flush_queue()
	_check("A3 前导：恰 1 条顺延任务（额度 19 / 合格 20）且 X 触发步未落血（冲刷后逐位不变）",
		_sys._spread_pending.size() == 1 and int(task["cur"]) == N_RING - 1 and x.hp == x_hp0,
		"pending=%d cur=%s hp=%s" % [_sys._spread_pending.size(), str(task["cur"]), str(x.hp)])
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	var e1 := _senq()
	_sys.detect_reactions()
	var enq_digest := _senq() - e1
	var dupe0 := _sdupe()
	_spread(b0)
	var dupe_b := _sdupe() - dupe0
	_pipe.flush_queue()
	var on_delta := x_hp0 - x.hp
	_check("A3 顺延结算：digest 当步入队 ≥1 且冲刷后 X 落血一次",
		enq_digest >= 1 and on_delta > 0.0,
		"enq=%s drop=%s" % [str(enq_digest), str(on_delta)])
	_check("A3 同帧新触发：B 扩散里 X 的结算按幂等键折返（dropped_dupe +1）",
		dupe_b == 1, "dupe=%s" % str(dupe_b))
	var on_drop := on_delta
	_teardown_world()
	# 开关关基线：同布局、两次扩散同帧触发
	ElementalSystem.spread_slice_on = false
	_setup_world()
	_open_pipe()
	var head2: Enemy = _spawn(A_POS)
	for i in range(N_RING):
		_spawn(A_POS + Vector2.from_angle(TAU * float(i) / float(N_RING)) * RING_R)
	var x2: Enemy = _spawn(X_POS)
	var b2: Enemy = _spawn(X_POS + Vector2(90.0, 0.0))
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	_spread(head2)
	_spread(b2)
	var dupe_off := _sdupe()
	_pipe.flush_queue()
	var off_drop := 100000.0 - x2.hp
	_check("A3 开关关：X 落血一次且 dropped_dupe ≥1，单次值与顺延侧逐位相同",
		int(dupe_off) >= 1 and var_to_bytes(off_drop) == var_to_bytes(on_drop),
		"dupe=%s off_drop=%s on_drop=%s" % [str(dupe_off), str(off_drop), str(on_drop)])
	print("FACT | M3-9(b) 开关开：X 在顺延结算步落血 %s、同帧新触发折返（dupe+%s）；开关关：X 落血 %s、dupe+%s——两臂 X 总量逐位相同（%s）"
		% [str(on_drop), str(dupe_b), str(off_drop), str(dupe_off),
		str(var_to_bytes(on_drop) == var_to_bytes(off_drop))])


# ── A4 M3-9(c) 同帧阻尼 vs 顺延后回到 1.0 ─────────────────────────
func _a9c_damping() -> void:
	print("── A4 M3-9(c) 顺延后结算步换了，同帧阻尼计数与单次伤害值（真管线） ──")
	# 开关关：同帧第二次结算的阻尼按 0.6 档计数（_frame_rxn_hits==2）但被幂等键折返
	ElementalSystem.spread_slice_on = false
	_setup_world()
	_open_pipe()
	var head_a: Enemy = _spawn(A_POS)
	for i in range(N_RING):
		_spawn(A_POS + Vector2.from_angle(TAU * float(i) / float(N_RING)) * RING_R)
	var head_b: Enemy = _spawn(B_POS)
	for i in range(B_RING):
		_spawn(B_POS + Vector2.from_angle(TAU * float(i) / float(B_RING)) * RING_R)
	var x: Enemy = _spawn(X_POS)
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	_spread(head_a)
	_spread(head_b)
	var dupe_off := _sdupe()
	_pipe.flush_queue()
	var off_drop := 100000.0 - x.hp
	var hits_off := int(_sys._frame_rxn_hits.get(x.uid, 0))
	_check("A4 开关关：dropped_dupe +1、X 落血一次、阻尼计数到 2（第二次按 0.6 档计算但折返不落血）",
		int(dupe_off) == 1 and hits_off == 2 and off_drop > 0.0,
		"dupe=%s hits=%s drop=%s" % [str(dupe_off), str(hits_off), str(off_drop)])
	_teardown_world()
	# 开关开（n=1）：X 的两次结算必然分属不同物理步，各自当帧阻尼计数 1（=1.0 档）
	ElementalSystem.spread_slice_on = true
	ElementalSystem.spread_slice_n = 1
	_setup_world()
	_open_pipe()
	var head_a2: Enemy = _spawn(A_POS)
	for i in range(N_RING):
		_spawn(A_POS + Vector2.from_angle(TAU * float(i) / float(N_RING)) * RING_R)
	var head_b2: Enemy = _spawn(B_POS)
	for i in range(B_RING):
		_spawn(B_POS + Vector2.from_angle(TAU * float(i) / float(B_RING)) * RING_R)
	var x2: Enemy = _spawn(X_POS)
	_bump()
	_pipe.begin_frame(GameConfig.frame_stamp, true)
	_spread(head_a2)
	_spread(head_b2)
	_pipe.flush_queue()
	var land_frames: Array = []
	var land_hits: Array = []
	var deltas: Array = []
	var prev := x2.hp
	var guard := 0
	while not _sys._spread_pending.is_empty() and guard < 64:
		_bump()
		_pipe.begin_frame(GameConfig.frame_stamp, true)
		_sys.detect_reactions()
		_pipe.flush_queue()
		if x2.hp != prev:
			land_frames.append(GameConfig.frame_stamp)
			land_hits.append(int(_sys._frame_rxn_hits.get(x2.uid, 0)))
			deltas.append(var_to_bytes(prev - x2.hp))
			prev = x2.hp
		guard += 1
	var on_total := 100000.0 - x2.hp
	_check("A4 开关开：X 落血 2 次、分属不同物理步、每次落血当帧阻尼计数 1（回到 1.0 档）",
		int(land_frames.size()) == 2 and int(land_frames[0]) != int(land_frames[1])
			and int(land_hits[0]) == 1 and int(land_hits[1]) == 1,
		"frames=%s hits=%s" % [str(land_frames), str(land_hits)])
	_check("A4 单次伤害值：开关开每次落血 = 开关关那次逐位同、总量 = 两次逐位相加（开关关只落一次）",
		deltas.size() == 2 and deltas[0] == deltas[1]
			and var_to_bytes(on_total) == var_to_bytes(off_drop * 2.0)
			and deltas[0] == var_to_bytes(off_drop),
		"off=%s deltas=%s total=%s" % [str(off_drop), str(deltas), str(on_total)])
	print("FACT | M3-9(c) 开关关：X 第二次结算按 0.6 档计数但折返（落血 %s）；开关开：顺延后两次各落 %s（阻尼 1.0 档）——X 总量差 %s"
		% [str(off_drop), str(deltas), str(on_total - off_drop)])
	ElementalSystem.spread_slice_n = QUOTA
	_teardown_world()


# ── A5 M3-5 关态下三开关全开 ─────────────────────────────────────
func _a5_arm(p_on: bool) -> Dictionary:
	Player.sub_group_stagger = p_on
	ElementalSystem.spread_slice_on = p_on
	ElementalSystem.spread_slice_n = QUOTA
	DamagePipeline.burst_agg_on = p_on
	_setup_world()
	DamagePipeline.settle_budget_override = -2
	DamagePipeline.queue_override = -1
	PerfGovernor.boost_override = 1
	GameConfig.frame_stamp = int(_saved.frame) + 7000     # 两臂钉同一帧号（结果含 frame_stamp）
	var targets: Array[RecTarget] = []
	for i in range(3):
		var t := RecTarget.new()
		t.uid = 5200 + i
		t.hitbox_r = 12.0
		t.hp = 100000.0
		t.max_hp = 100000.0
		t.position = Vector2(360.0 + 40.0 * float(i), 640.0)
		tree.get_root().add_child(t)
		targets.append(t)
		_enemies.append(t)
	_grid.rebuild(_enemies)
	_bump()
	var f := GameConfig.frame_stamp
	_pipe.begin_frame(f, true)
	for n in range(6):
		var t: RecTarget = targets[n % 3]
		_pipe.enqueue_burst(710000 + n, t, t.uid, f, 3.0 + float(n) * 0.5,
			GameConst.HIT_IS_AOE_SECONDARY, t.position + Vector2(float(n), 0.0))
	_spread(targets[0])
	_pipe.flush_queue()
	var queue: Array = []
	for r in _pipe._resolved_queue:
		queue.append(_snap_r(r))
	_drain()
	var hps: Array = []
	for t in targets:
		hps.append(var_to_bytes(t.hp))
	var out := {
		"queue": queue, "stats": _pipe.stats(),
		"src_enq": _pipe._src_enq_total.duplicate(),
		"src_land": _pipe._src_land_total.duplicate(),
		"hps": hps, "ledger": _ledger.duplicate(true),
	}
	for t in targets:
		t.free()
	targets.clear()
	_teardown_world()
	return out


func _a5_closed_all_on() -> void:
	print("── A5 关态（queue_on 假）三开关全开：结算结果与计数逐位不变 ──")
	_ledger.clear()
	Player.sub_group_stagger = false
	ElementalSystem.spread_slice_on = false
	DamagePipeline.burst_agg_on = false
	var uid0: int = GameConst._uid_counter       # 反应通道 source_uid = next_uid：两臂间复原（qa_r302_m3_s1 R 臂同款）
	var off := _a5_arm(false)
	GameConst._uid_counter = uid0
	var on := _a5_arm(true)
	_check("A5 前导：settle_budget_override=-2 下 queue_on() 为假（两臂同）",
		not DamagePipeline.queue_on(), "qov=%s budget=%s" % [str(DamagePipeline.queue_override),
		str(DamagePipeline.settle_budget_override)])
	_check("A5 夹具有效：每臂派发 8 条事件（6 迸裂票据 + 2 反应逐目标）",
		(off.queue as Array).size() == 8 and (on.queue as Array).size() == 8,
		"queue %d/%d" % [(off.queue as Array).size(), (on.queue as Array).size()])
	_check("A5 _stats 全键、_src_enq_total、_src_land_total 两臂逐位相同",
		off.stats == on.stats and off.src_enq == on.src_enq and off.src_land == on.src_land,
		"stats %s / %s" % [str(off.stats), str(on.stats)])
	_check("A5 派发队快照、逐目标终血、派发口事件次序逐位相同",
		off.queue == on.queue and off.hps == on.hps and off.ledger == on.ledger,
		"queue_%s hps_same=%s ledger_%s" % [_first_diff(off.queue, on.queue),
		str(off.hps == on.hps), _first_diff(off.ledger, on.ledger)])


func _first_diff(p_a: Array, p_b: Array) -> String:
	for i in range(mini(p_a.size(), p_b.size())):
		if p_a[i] != p_b[i]:
			return "第 %d 条不同 off=%s on=%s" % [i, str(p_a[i]), str(p_b[i])]
	if p_a.size() != p_b.size():
		return "条数 %d ≠ %d" % [p_a.size(), p_b.size()]
	return "同"


func _snap_r(p_r: DamageResult) -> Dictionary:
	return {
		"final_value": var_to_bytes(p_r.final_value), "killed": p_r.killed,
		"source_uid": p_r.source_uid, "target_uid": p_r.target_uid,
		"frame_stamp": p_r.frame_stamp, "pos": var_to_bytes(p_r.pos),
		"panel": var_to_bytes(p_r.panel_snapshot), "merged_hits": p_r.merged_hits,
		"feel": p_r.feel_level, "style": p_r.popup_style,
		"tags": p_r.target_tags, "defr": p_r.dispatch_enq_frame,
	}


var _ledger: Array = []


func _on_damage(p_r: DamageResult) -> void:
	_ledger.append(_snap_r(p_r))


func _drain() -> void:
	EventBus.end_frame()
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage)
	for _i in 64:
		if _pipe._resolved_queue.is_empty():
			break
		_pipe.dispatch_resolved_frame()
	EventBus.damage_resolved.disconnect(_on_damage)


# ── A6 M3-4 合并事件进派发队的次序事实 ────────────────────────────
func _a6_scenario(p_cap: int, p_steps: int) -> Dictionary:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	DamagePipeline.settle_budget_override = 4096
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = p_cap
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.queue_override = -1
	DamagePipeline.burst_land_override = -1
	DamagePipeline.land_probe = false
	DamagePipeline.burst_agg_on = true
	PerfGovernor.boost_override = 1
	Enemy.fullload_override = 1
	var a := RecTarget.new()
	a.uid = 5300
	a.hitbox_r = 12.0
	a.hp = 100000.0
	a.max_hp = 100000.0
	tree.get_root().add_child(a)
	_bump()
	var f := GameConfig.frame_stamp
	_pipe.begin_frame(f, true)
	_pipe.enqueue_burst(720001, a, a.uid, f, 3.0, GameConst.HIT_IS_AOE_SECONDARY, a.position)
	_pipe.enqueue_burst(720002, a, a.uid, f, 4.0, GameConst.HIT_IS_AOE_SECONDARY, a.position + Vector2(1, 0))
	var ctx := DamageContext.make()
	ctx.source_uid = 720003
	ctx.target = a
	ctx.target_uid = a.uid
	ctx.frame_stamp = f
	ctx.base_atk = 5.0
	ctx.crit_chance = 0.0
	ctx.element = GameConst.Element.KIN
	ctx.pos = a.position
	_pipe.resolve(ctx)
	_pipe.enqueue_burst(720004, a, a.uid, f, 6.0, GameConst.HIT_IS_AOE_SECONDARY, a.position + Vector2(2, 0))
	var landed: Array = []
	for k in range(p_steps):
		if k > 0:
			_bump()
			_pipe.begin_frame(GameConfig.frame_stamp, true)
		_pipe.flush_queue()
		landed.append(int(_pipe.last_flush_landed()))
	var queue: Array = []
	for r in _pipe._resolved_queue:
		queue.append(_snap_r(r))
	_drain()
	a.free()
	DamagePipeline.landing_cap_override = -1
	return {"queue": queue, "landed": landed}


func _qm(p_queue: Array) -> Array:
	var out: Array = []
	for s in p_queue:
		out.append([int(s.source_uid), int(s.merged_hits)])
	return out


func _a6_agg_order() -> void:
	print("── A6 S1 合并事件进派发队的次序事实（真管线，票据 A1 A2 → 直击 D → A3 同目标） ──")
	var s1 := _a6_scenario(-1, 1)
	var q1: Array = s1.queue
	_check("A6 一次冲刷：派发队 = [直击 D, 合并事件(3 张)]——合并事件在同次冲刷收尾时入队，排在 A3 之后落地、却在直击 D 事件之后（不是「最后一张票据之后、下一张落地条目之前」）",
		q1.size() == 2 and int(q1[0].source_uid) == 720003 and int(q1[0].merged_hits) == 1
			and int(q1[1].merged_hits) == 3 and int(q1[1].source_uid) == 720001
			and int(q1[1].target_uid) == 5300,
		"queue=%s" % str(_qm(q1)))
	var s2 := _a6_scenario(2, 2)
	var q2: Array = s2.queue
	_check("A6 落地帽 2 分两次冲刷：派发队 = [合并(2 张), 直击 D, 合并(1 张)]、逐步落地 [2,2]——合并事件按各自冲刷收尾入队，第一次冲刷的合并事件在第二次冲刷所有条目之前",
		q2.size() == 3 and int(q2[0].merged_hits) == 2 and int(q2[1].source_uid) == 720003
			and int(q2[2].merged_hits) == 1 and s2.landed == [2, 2],
		"queue=%s landed=%s" % [str(_qm(q2)), str(s2.landed)])
	print("FACT | M3-4 次序：合并事件在 _burst_agg_close()（每次 flush_queue 循环三种出口之后）按记录创建次序统一入队——同一次冲刷里排在全部落地条目之后；跨冲刷时各冲刷的合并事件互不穿插")


# ── B 段：main.tscn 真链 ─────────────────────────────────────────
func _boot_scene() -> void:
	_main_node = load(MAIN_SCENE).instantiate()
	tree.root.add_child(_main_node)
	await tree.process_frame
	await tree.process_frame
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)
	_gl.set_physics_process(false)
	_gl.set_process(false)
	tree.paused = false
	_check("boot 成功（main.tscn 真链）", _gl != null, "GameLoop 未找到")


# ── B1 真副武（僚机副本）组错相 ──────────────────────────────────
func _b1_arm(p_player: Player, p_slot0: WeaponBase) -> Dictionary:
	p_player.set("_wpn_lod_phase", 0)
	p_player.set("_sub_lod_ctr", 0)
	_copy.cooldown_left = 97.0
	var skip0 := int(DebugStats.get_counter(&"weapon_lod_skip"))
	var main_at: Array = []
	var sub_at: Array = []
	var beats: Array = []
	var dbls: Array = []
	var cds: Array = []
	var both := 0
	for i in range(240):
		var s0 := int(p_slot0.get("_tick_seq"))
		var c0 := int(_copy.get("_tick_seq"))
		p_player.tick(DT, Vector2.ZERO)
		var m := int(p_slot0.get("_tick_seq")) > s0
		var c := int(_copy.get("_tick_seq")) > c0
		if m and c:
			both += 1
		if m:
			main_at.append(i)
		if c:
			sub_at.append(i)
			beats.append(WeaponBase.lod_beats)
			dbls.append(WeaponBase.lod_dt_doubled)
			cds.append(var_to_bytes(_copy.cooldown_left))
	return {
		"main_at": main_at, "sub_at": sub_at, "beats": beats, "dbls": dbls,
		"cds": cds, "both": both,
		"skip": int(DebugStats.get_counter(&"weapon_lod_skip")) - skip0,
	}


func _gaps_all(p_at: Array, p_gap: int) -> bool:
	if p_at.is_empty() or int(p_at[0]) >= p_gap:
		return false
	for j in range(1, p_at.size()):
		if int(p_at[j]) - int(p_at[j - 1]) != p_gap:
			return false
	return true


func _statics_ok(p_beats: int, p_dbl: bool, p_beats_log: Array, p_dbl_log: Array) -> bool:
	if p_beats_log.size() != p_dbl_log.size():
		return false
	for i in range(p_beats_log.size()):
		if int(p_beats_log[i]) != p_beats or bool(p_dbl_log[i]) != p_dbl:
			return false
	return true


func _b1_real_copy() -> void:
	print("── B1 真副武（僚机副本）组错相：真武器脚本 × 240 物理步 × 两臂 ──")
	_gl.state = GameConst.GameStatus.PLAYING
	var player: Player = _gl.player
	player.set("_dead", false)
	player.set("max_hp", 1.0e12)
	player.set("hp", 1.0e12)
	player.set("xp_need", 1.0e12)
	player.input_enabled = false
	var slot0: WeaponBase = player.weapon_slots[0]
	_check("B1 前导：槽 0 有真武器（data 非空）", slot0 != null and slot0.data != null,
		"slot0=%s" % str(slot0))
	PerfGovernor.mode_override = -1
	PerfGovernor.load_tier_override = 2
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = -1
	PerfGovernor.set_deep_active(false)
	_check("B1 前导：weapon_lod_on() 为真", PerfGovernor.weapon_lod_on(),
		"load_tier=%d" % PerfGovernor.load_tier())
	_copies_backup = player._summon_copies.duplicate()
	player._summon_copies.clear()
	var copy: WeaponBase = player._make_weapon_copy(slot0)
	_copy = copy
	if copy != null:
		player._summon_copies.append(copy)
	_check("B1 前导：真副武副本建出（_make_weapon_copy 非 null、data 同源）",
		copy != null and copy.data == slot0.data, "copy=%s" % str(copy))
	if copy == null:
		return
	Player.sub_group_stagger = true
	var on := _b1_arm(player, slot0)
	Player.sub_group_stagger = false
	var off := _b1_arm(player, slot0)
	_check("B1 开关开：副武组（真副本）tick 60 次", (on.sub_at as Array).size() == 60,
		"n=%d" % (on.sub_at as Array).size())
	_check("B1 开关开：副武组 tick 的步上主武器组都没 tick（both=0）", int(on.both) == 0,
		"both=%d" % int(on.both))
	_check("B1 开关开：副武组每 4 步 1 次（间隔恒 4）", _gaps_all(on.sub_at, 4),
		str((on.sub_at as Array).slice(0, 8)))
	_check("B1 开关开：每次 tick 期间 lod_beats==4 且 lod_dt_doubled==true，内部子拍累计 = 240",
		_statics_ok(4, true, on.beats, on.dbls) and (on.beats as Array).size() == 60,
		"beats_n=%d" % (on.beats as Array).size())
	_check("B1 开关关：副武组 tick 60 次且全部落在主武器组也执行的步上（both=60）",
		(off.sub_at as Array).size() == 60 and int(off.both) == 60,
		"n=%d both=%d" % [(off.sub_at as Array).size(), int(off.both)])
	_check("B1 开关关：每次 tick 期间 lod_beats==4 且 lod_dt_doubled==true，内部子拍累计 = 240",
		_statics_ok(4, true, off.beats, off.dbls) and (off.beats as Array).size() == 60,
		"beats_n=%d" % (off.beats as Array).size())
	_check("B1 真副本内部子拍冷却轨迹两臂逐位相同（无目标不开火，纯 dt×4 子拍递推）",
		on.cds == off.cds and (on.cds as Array).size() == 60, "cds_n=%d" % (on.cds as Array).size())
	_check("B1 weapon_lod_skip 计数键增量两臂相等（各 120）",
		int(on.skip) == int(off.skip) and int(on.skip) == 120,
		"skip %d/%d" % [int(off.skip), int(on.skip)])
	_check("B1 主武器组（槽 0 真武器）tick 步序两臂相同、各 120 次（每 2 步 1 次）",
		on.main_at == off.main_at and (on.main_at as Array).size() == 120,
		"main_n on=%d off=%d" % [(on.main_at as Array).size(), (off.main_at as Array).size()])


# ── B2 三开关打开时 DIAG 1Hz 行键序不变 ──────────────────────────
func _switches(p_on: bool) -> void:
	Player.sub_group_stagger = p_on
	ElementalSystem.spread_slice_on = p_on
	DamagePipeline.burst_agg_on = p_on


func _norm_line(p_line: String) -> String:
	# 剥数字与跨窗标记 `*`（模N* 跨采样窗装饰）——键名与键序保留；st+N / 桶0+0+0 的
	# `+` 是键的一部分，两侧同形保留
	var out := ""
	for ch in p_line:
		if (ch >= "0" and ch <= "9") or ch == "*":
			continue
		out += ch
	return out


func _b2_diag_keys() -> void:
	print("── B2 三开关打开时 1Hz DIAG 行既有键与键序不变 ──")
	_gl.state = GameConst.GameStatus.MENU
	for _i in range(5):
		await tree.process_frame
	# 预热采样：拉走风暴差分（st+%d）与跨窗基线——窗差分是采样时点装饰，不是键
	var _warm: String = DebugStats._diag_format_line(_gl, NOW_L1)
	await tree.process_frame
	_switches(false)
	var line_off: String = DebugStats._diag_format_line(_gl, NOW_L1)
	_switches(true)
	var line_on: String = DebugStats._diag_format_line(_gl, NOW_L1)
	_switches(false)
	var line_off2: String = DebugStats._diag_format_line(_gl, NOW_L1)
	_check("B2 对拍器自检：同开关态两次采样的归一化行相同（窗差分装饰确被剥除）",
		_norm_line(line_off) == _norm_line(line_off2),
		"off=%s\noff2=%s" % [line_off, line_off2])
	_check("B2 三开关开/关：归一化 1Hz 行逐位相同（既有键与键序不变）",
		_norm_line(line_off) == _norm_line(line_on),
		"off=%s\non=%s" % [_norm_line(line_off), _norm_line(line_on)])


# ── B3/B4 换局清顺延 ─────────────────────────────────────────────
func _pending_inject() -> void:
	var el: ElementalSystem = _gl.elemental
	el._spread_pending.append({
		"cands": [], "uids": [], "cur": 0,
		"snap": 1.0, "coef": 1.0, "rxn": 0, "stamp": 0,
	})


func _pending_n() -> int:
	var el: ElementalSystem = _gl.elemental
	return int(el._spread_pending.size())


func _b3_start_run() -> void:
	print("── B3 GameLoop.start_run() 换局清顺延 ──")
	var meta_backup: Dictionary = Meta._settings.duplicate(true)
	_gl.state = GameConst.GameStatus.MENU
	_pending_inject()
	_check("B3 前导：_spread_pending 注入 1 条", _pending_n() == 1, "n=%d" % _pending_n())
	var ok: bool = _gl.start_run()
	await tree.process_frame              # 排水：菜单/HUD 的状态切换协程（read_deferred 等）
	_check("B3 start_run() 成功且顺延任务清空", ok and _pending_n() == 0,
		"ok=%s n=%d" % [str(ok), _pending_n()])
	_b4_meta_backup = meta_backup


var _b4_meta_backup: Dictionary = {}


func _b4_continue_run() -> void:
	print("── B4 GameLoop.continue_run() 恢复局清顺延（headless 测试档 run_save_test.cfg） ──")
	_gl.request_pause()
	await tree.process_frame              # 排水：暂停浮层的 read_deferred 协程
	_gl.quit_to_menu()
	await tree.process_frame
	var has := RunSave.exists()
	_check("B4 前导：暂停退出落盘后 run_save_test.cfg 存在", has, "exists=%s" % str(has))
	if has:
		_pending_inject()
		var ok: bool = _gl.continue_run()
		await tree.process_frame
		_check("B4 continue_run() 成功且顺延任务清空", ok and _pending_n() == 0,
			"ok=%s n=%d" % [str(ok), _pending_n()])
		RunSave.clear()
		_check("B4 收尾：RunSave.clear() 后测试档恢复无存档", not RunSave.exists(), "")
	# start_run / continue_run 写过 set_run_map 等——Meta 设置整份还原再落盘
	Meta._settings = _b4_meta_backup.duplicate(true)
	Meta._save()
	_b4_meta_backup = {}


# ── 收尾 ─────────────────────────────────────────────────────────
func _cleanup() -> void:
	if _gl != null:
		_gl.state = GameConst.GameStatus.MENU
	Player.sub_group_stagger = false
	WeaponBase.lod_beats = int(_saved.wbeats)
	WeaponBase.lod_dt_doubled = bool(_saved.wdbl)
	if _copy != null and is_instance_valid(_copy):
		_copy.free()
	_copy = null
	if _gl != null and _gl.player != null:
		var copies: Array[WeaponBase] = _gl.player._summon_copies
		copies.clear()
		for c in _copies_backup:
			if is_instance_valid(c):
				copies.append(c)
	_copies_backup = []
	tree.paused = false
	if _main_node != null:
		_main_node.queue_free()
		await tree.process_frame
	# 排水：给真实时长定时器（如 menu_screen 导出覆盖层 300ms）留完成窗口，避免退出时挂起协程泄漏
	await tree.create_timer(0.5).timeout
	await tree.process_frame
	_main_node = null
	_gl = null
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.time_gate_override = int(_saved.time_gate)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.burst_land_override = int(_saved.burst_land)
	DamagePipeline.land_probe = bool(_saved.probe)
	DamagePipeline.burst_agg_on = bool(_saved.agg)
	ElementalSystem.spread_slice_on = bool(_saved.slice)
	ElementalSystem.spread_slice_n = int(_saved.slice_n)
	Player.sub_group_stagger = bool(_saved.stagger)
	Enemy.fullload_override = int(_saved.fullload)
	PerfGovernor.boost_override = int(_saved.boost)
	PerfGovernor.tier_override = int(_saved.tier)
	PerfGovernor.load_tier_override = int(_saved.ltier)
	PerfGovernor.mode_override = int(_saved.mode)
	PerfGovernor.deep_override = int(_saved.deep)
	PerfGovernor.set_deep_active(false)
	GameConfig.frame_stamp = int(_saved.frame)
	Meta._settings = (_saved.meta as Dictionary).duplicate(true)
	Meta._save()


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
			% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
