# tests/qa_r301_m1_queue_cases.gd — R301 M1 队列核心用例体。
# 夹具：真 DamagePipeline（每臂独立实例、独立 RNG 种子）+ StubTarget（继承 Enemy——
# DamageContext.target 硬类型，take_result 只扣血记账）。关态等价（C 组）与 T13 用
# 双臂逐位对照；Q14 的真 detect_reactions 驱动依赖 ElementalSystem 全宿主环境，
# 由既有 strategic_boost 迁移（B3 迁移表）覆盖，本套件测管线级入队/落地契约。
extends RefCounted

const FIELD_NAMES := ["source_uid", "target_uid", "target", "frame_stamp", "rng_stream_id",
	"base_atk", "flat_bonus", "crit_chance", "crit_mult", "element", "hit_flags",
	"target_resist", "pos", "kill_backlink", "bounce_count", "pierce_index",
	"generation", "is_first_hit_of_wave", "player_hp_pct",
	"add_entries", "mult_pools", "local_pools"]
const RESULT_FIELDS := ["final_value", "is_crit", "killed", "element", "immune",
	"source_uid", "target_uid", "frame_stamp", "pos", "panel_snapshot", "mult_product",
	"local_product", "target_factor", "pool_breakdown", "feel_level", "popup_style",
	"target_tags"]
const CORE_FIELDS := ["final_value", "is_crit", "killed", "immune", "panel_snapshot",
	"mult_product", "local_product", "target_factor", "feel_level", "popup_style"]
const N_BIG_HP := 1.0e9


# 结算目标桩：uid/dead/hitbox_r/hp 用原生字段；take_result 只扣血，不走闪白/死亡广播
class StubTarget extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


# SettleLanding 测试替身（记录 run 调用次数与参数）
class LandingSpy extends RefCounted:
	var calls: Array = []

	func run(p_target: Node2D, p_result: DamageResult) -> void:
		calls.append([p_target, p_result])


# 落地完成里再结算的替身（模拟落地附着触发感电连锁走 resolve 入队——排队尾）
class ReenqLanding extends RefCounted:
	var pipe: DamagePipeline = null
	var ctx: DamageContext = null

	func run(p_target: Node2D, p_result: DamageResult) -> void:
		pipe.resolve(ctx)


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _pipe: DamagePipeline = null
var _targets: Array[StubTarget] = []
var _got: Array = []                        # Q21：EventBus.damage_resolved 收到的结果


func _spy_resolved(p_r: DamageResult) -> void:
	_got.append(p_r)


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


func _mk_pipe(p_seed: int = 42) -> DamagePipeline:
	var p := DamagePipeline.new()
	p.set_rng_seed(p_seed)
	return p


func _mk_targets(p_n: int, p_uid0: int = 5100) -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = p_uid0 + i
		t.hitbox_r = 12.0
		t.hp = N_BIG_HP
		t.max_hp = N_BIG_HP
		t.position = Vector2(360.0 + 40.0 * float(i), 640.0)
		tree.root.add_child(t)
		_targets.append(t)


func _mk_ctx(p_src: int, p_tgt: StubTarget, p_frame: int, p_base: float,
		p_crit_chance: float = 0.0, p_flags: int = 0) -> DamageContext:
	var c := DamageContext.make()
	c.source_uid = p_src
	c.target = p_tgt
	c.target_uid = p_tgt.uid
	c.frame_stamp = p_frame
	c.base_atk = p_base
	c.crit_chance = p_crit_chance
	c.hit_flags = p_flags
	c.pos = p_tgt.position
	return c


func _begin(p_frame: int) -> void:
	GameConfig.frame_stamp = p_frame
	_pipe.begin_frame(p_frame, true)


func _end() -> void:
	_pipe.end_frame()


func _set_statics(p_budget: int) -> void:
	DamagePipeline.settle_budget_override = p_budget
	DamagePipeline.queue_override = -1
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.time_gate_override = -1
	DamagePipeline.time_gate_factor = 1.0
	DamagePipeline.flush_deadline_us = 11000
	DamagePipeline.land_probe = false
	PerfGovernor.boost_override = -1
	PerfGovernor.mode_override = -1
	GameConfig.mobile_override = -1


func _result_key(p_r: DamageResult) -> int:
	return DamagePipeline._idem_key_of(p_r.source_uid, p_r.target_uid, p_r.frame_stamp)


func _results_from_queue() -> Dictionary:
	var out := {}
	for r in _pipe._resolved_queue:
		out[_result_key(r)] = r
	return out


func _result_eq(p_a: DamageResult, p_b: DamageResult) -> bool:
	if p_a == null or p_b == null:
		return p_a == p_b
	for f in RESULT_FIELDS:
		if p_a.get(f) != p_b.get(f):
			return false
	if p_a.audit == null or p_b.audit == null:
		return p_a.audit == p_b.audit
	return p_a.audit.ratio == p_b.audit.ratio and p_a.audit.alarm == p_b.audit.alarm


func _result_core_eq(p_a: DamageResult, p_b: DamageResult) -> bool:
	if p_a == null or p_b == null:
		return p_a == p_b
	for f in CORE_FIELDS:
		if p_a.get(f) != p_b.get(f):
			return false
	return true


func _detail_ne(p_a: DamageResult, p_b: DamageResult) -> String:
	if p_a == null or p_b == null:
		return "null"
	for f in RESULT_FIELDS:
		if p_a.get(f) != p_b.get(f):
			return "%s: %s vs %s" % [f, str(p_a.get(f)), str(p_b.get(f))]
	return "audit"


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override, "qov": DamagePipeline.queue_override,
		"capov": DamagePipeline.landing_cap_override, "stale": DamagePipeline.stale_force_cap,
		"tgov": DamagePipeline.time_gate_override, "tgf": DamagePipeline.time_gate_factor,
		"dl": DamagePipeline.flush_deadline_us,
		"lp": DamagePipeline.land_probe, "boost": PerfGovernor.boost_override,
		"mode": PerfGovernor.mode_override, "mobile": GameConfig.mobile_override,
		"tier": PerfGovernor.tier_override, "load": PerfGovernor.load_tier_override,
		"frame": GameConfig.frame_stamp}
	PerfGovernor.set_process(false)
	print("── Q1 queue_on 真值表 ──")
	_q1_truth_table()
	print("── Q2 入队幂等 ──")
	_q2_idempotent()
	print("── Q3 预算内逐位等价 ──")
	_q3_within_budget()
	print("── Q4 超帽 FIFO ──")
	_q4_over_budget_fifo()
	print("── Q5 零预算 ──")
	_q5_zero_budget()
	print("── Q6 落地复验 ──")
	_q6_recheck()
	print("── Q7 过期强制落地 ──")
	_q7_stale_force()
	print("── Q8 落地完成入队排队尾 ──")
	_q8_enqueue_to_tail()
	print("── Q9 门关全冲 ──")
	_q9_gate_off_flush()
	print("── Q10 非战斗冻结 ──")
	_q10_non_combat_freeze()
	print("── Q11 硬帽只裁积压 ──")
	_q11_hard_cap()
	print("── Q12 跨局清空 ──")
	_q12_reset_queue()
	print("── Q13 票据 ──")
	_q13_burst_ticket()
	print("── Q14 反应条目 ──")
	_q14_reaction()
	print("── Q15 落地完成契约 ──")
	_q15_landing_contract()
	print("── Q16 拷贝无别名 ──")
	_q16_ctx_copy()
	print("── Q17 时间闸 ──")
	_q17_time_gate()
	print("── Q18 落地帽取值表 ──")
	_q18_cap_table()
	print("── Q19 守恒 ──")
	_q19_conservation()
	print("── Q20 窗口读数拉取即清 ──")
	_q20_diag_window()
	print("── Q21 派发过期守卫与开态派发帽 ──")
	_q21_dispatch()
	print("── T13 暴击预掷双臂 ──")
	_t13_crit_stream()
	print("── C 组 关态等价 ──")
	_c_closed_equiv()
	_cleanup_statics()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func _cleanup_statics() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.queue_override = int(_saved["qov"])
	DamagePipeline.landing_cap_override = int(_saved["capov"])
	DamagePipeline.stale_force_cap = int(_saved["stale"])
	DamagePipeline.time_gate_override = int(_saved["tgov"])
	DamagePipeline.time_gate_factor = float(_saved["tgf"])
	DamagePipeline.flush_deadline_us = int(_saved["dl"])
	DamagePipeline.land_probe = bool(_saved["lp"])
	PerfGovernor.boost_override = int(_saved["boost"])
	PerfGovernor.mode_override = int(_saved["mode"])
	GameConfig.mobile_override = int(_saved["mobile"])
	PerfGovernor.tier_override = int(_saved["tier"])
	PerfGovernor.load_tier_override = int(_saved["load"])
	GameConfig.frame_stamp = int(_saved["frame"])
	_pipe = null


# ── Q1：queue_on 真值表（headless 环境：mobile=-1 / mode=-1） ─────────────────
func _q1_truth_table() -> void:
	_set_statics(-1)
	_check("Q1 默认 -1（headless 帽 0）→ 假", not DamagePipeline.queue_on(), "")
	_set_statics(-2)
	_check("Q1 -2 关帽 → 假", not DamagePipeline.queue_on(), "")
	_set_statics(-4)
	_check("Q1 -4 全弃档 → 假", not DamagePipeline.queue_on(), "")
	_set_statics(0)
	_check("Q1 override=0（入队零落地档）→ 真", DamagePipeline.queue_on(), "")
	_set_statics(1)
	_check("Q1 override=1 → 真", DamagePipeline.queue_on(), "")
	_set_statics(-3)
	_check("Q1 -3 哨兵（帧率优先帽>0）→ 真", DamagePipeline.queue_on()
		and DamagePipeline._settle_cap_now() > 0, "cap=%d" % DamagePipeline._settle_cap_now())
	PerfGovernor.mode_override = 1
	_check("Q1 -3 + 特效优先（帧率优先假）→ 假", not DamagePipeline.queue_on(), "")
	PerfGovernor.mode_override = -1
	DamagePipeline.queue_override = 0
	_check("Q1 -3 + queue_override=0 强制关 → 假", not DamagePipeline.queue_on(), "")
	DamagePipeline.queue_override = 1
	_check("Q1 -3 + queue_override=1 强制开 → 真", DamagePipeline.queue_on(), "")
	DamagePipeline.queue_override = -1
	_set_statics(-1)


# ── Q2：同键二次提交折返同一占位、不入双队 ────────────────────────────────────
func _q2_idempotent() -> void:
	_set_statics(0)
	_mk_targets(1)
	_pipe = _mk_pipe()
	_begin(100)
	var r_a: DamageResult = _pipe.resolve(_mk_ctx(1001, _targets[0], 100, 50.0))
	var d0 := _stat("dropped_dupe")
	var r_b: DamageResult = _pipe.resolve(_mk_ctx(1001, _targets[0], 100, 50.0))
	_check("Q2 首提交返回占位（deferred_merge/final=0/killed=false）",
		r_a != null and r_a.deferred_merge and r_a.final_value == 0.0 and not r_a.killed, "")
	_check("Q2 二次提交折返同一占位对象", r_b == r_a, "")
	_check("Q2 dropped_dupe +1", _stat("dropped_dupe") == d0 + 1, "")
	_check("Q2 队列深度 1（不重复入队）", _pipe.queue_depth() == 1, "")
	_end()


# ── Q3：预算内入队+落地对直结臂逐位等价；入队期零事件 ────────────────────────
func _q3_within_budget() -> void:
	_mk_targets(10, 5200)
	# 甲臂：关帽直结
	_set_statics(-2)
	_pipe = _mk_pipe()
	var ref := {}
	_begin(200)
	for i in range(10):
		var r: DamageResult = _pipe.resolve(_mk_ctx(2100 + i, _targets[i], 200, 30.0, 0.5))
		ref[_result_key(r)] = r
	var settled_ref := _stat("settles")
	# 乙臂：开态入队（N=48）→ 冲刷落地
	_set_statics(48)
	_pipe = _mk_pipe()
	_begin(200)
	for i in range(10):
		_pipe.resolve(_mk_ctx(2100 + i, _targets[i], 200, 30.0, 0.5))
	_check("Q3 入队期零派发事件（占位不广播）", _pipe._resolved_queue.is_empty(), "")
	_check("Q3 入队 10 条", _stat("settle_enqueued") == 10 and _pipe.queue_depth() == 10, "")
	_pipe.flush_queue()
	var got := _results_from_queue()
	var all_eq := true
	var bad := ""
	for k in ref:
		if not got.has(k) or not _result_eq(ref[k], got[k]):
			all_eq = false
			bad = str(k)
			break
	_check("Q3 按幂等键对齐 10 条终值/暴击/击杀逐位相同", all_eq and got.size() == 10, bad)
	_check("Q3 入队当步全部落地（结=10）", _stat("settle_land_fresh") == 10
		and _pipe.queue_depth() == 0, "")
	_check("Q3 真结算数与甲臂相同", _stat("settles") == settled_ref, "")
	_end()


# ── Q4：超帽 FIFO——当步落 1 条、余 2 条计顺、下步冲 1 条 ─────────────────────
func _q4_over_budget_fifo() -> void:
	_set_statics(1)
	_mk_targets(3, 5300)
	_pipe = _mk_pipe()
	var def0 := _stat("settle_deferred")
	var flh0 := _stat("settle_flush")
	_begin(300)
	for i in range(3):
		_pipe.resolve(_mk_ctx(3100 + i, _targets[i], 300, 20.0))
	_pipe.flush_queue()
	_check("Q4 预算 1：当步落队头 1 条、深度 2", _pipe.queue_depth() == 2
		and _stat("settle_land_fresh") == 1, "")
	_end()
	_check("Q4 end_frame 计顺 +2", _stat("settle_deferred") == def0 + 2, "")
	_begin(301)
	_pipe.flush_queue()
	_check("Q4 下步冲刷落 1 条（冲+1、深度 1）", _stat("settle_flush") == flh0 + 1
		and _pipe.queue_depth() == 1, "")
	_end()


# ── Q5：零预算——全部入队、当步零落地、顺等于入队数 ──────────────────────────
func _q5_zero_budget() -> void:
	_set_statics(0)
	_mk_targets(3, 5400)
	_pipe = _mk_pipe()
	var def0 := _stat("settle_deferred")
	_begin(400)
	for i in range(3):
		_pipe.resolve(_mk_ctx(4100 + i, _targets[i], 400, 20.0))
	_pipe.flush_queue()
	_check("Q5 冲刷后落地 0、深度不变", _pipe.queue_depth() == 3
		and _stat("settle_land_fresh") == 0 and _stat("settle_flush") == 0, "")
	_end()
	_check("Q5 顺 = 入队数", _stat("settle_deferred") == def0 + 3, "")


# ── Q6：落地复验——uid 复用弃、亡目标弃、血量不变 ─────────────────────────────
func _q6_recheck() -> void:
	_set_statics(48)
	_mk_targets(2, 5500)
	_pipe = _mk_pipe()
	var reuse0 := _stat("settle_flush_reuse")
	var dead0 := _stat("settle_flush_dead")
	var hp0: float = _targets[0].hp
	_begin(500)
	_pipe.resolve(_mk_ctx(5100, _targets[0], 500, 25.0))
	_pipe.resolve(_mk_ctx(5101, _targets[1], 500, 25.0))
	_targets[0].uid = 9999                  # 池节点归还后同实例派新 uid（复用）
	_targets[1].dead = true                 # 入队后才死亡
	_pipe.flush_queue()
	_check("Q6 uid 不符 → settle_flush_reuse +1、血量不变",
		_stat("settle_flush_reuse") == reuse0 + 1 and _targets[0].hp == hp0, "")
	_check("Q6 亡目标 → settle_flush_dead +1", _stat("settle_flush_dead") == dead0 + 1, "")
	_check("Q6 队列排空、无真结算", _pipe.queue_depth() == 0 and _stat("settles") == 0, "")
	_end()


# ── Q7：过期强制落地——前 13 个冲刷位各落 1、第 14 个余下全落 ──────────────────
func _q7_stale_force() -> void:
	_set_statics(1)
	DamagePipeline.stale_force_cap = 30
	_mk_targets(30, 5600)
	_pipe = _mk_pipe()
	var flh0 := _stat("settle_flush")
	var fresh0 := _stat("settle_land_fresh")
	var stale0 := _stat("settle_stale_flush")
	_begin(600)
	for i in range(30):
		_pipe.resolve(_mk_ctx(6100 + i, _targets[i], 600, 12.0))
	_pipe.flush_queue()
	_end()
	for k in range(1, 13):                  # 601..612：队龄 1..12 ≤ 过期窗 12 → 预算各落 1
		_begin(600 + k)
		_pipe.flush_queue()
		_end()
	var landed := _stat("settle_flush") - flh0
	_check("Q7 入队当步落 1 条计「结」（land_fresh+1），其后 12 个冲刷位各落 1 条计「冲」",
		landed == 12 and _stat("settle_land_fresh") - fresh0 == 1,
		"冲=%d 结=%d" % [landed, _stat("settle_land_fresh") - fresh0])
	_begin(613)                             # 队龄 13 > 12 → 过期强制
	_pipe.flush_queue()
	_end()
	_check("Q7 第 14 个冲刷位余下 17 条全落（过期强制；冲合计 12+17）",
		_stat("settle_flush") - flh0 == 29 and _stat("settle_stale_flush") - stale0 == 17,
		"flh=%d stale=%d" % [_stat("settle_flush") - flh0, _stat("settle_stale_flush") - stale0])
	_check("Q7 深度 0", _pipe.queue_depth() == 0, "")


# ── Q8：落地完成里再结算 → 排队尾、预算有余也不当步消费 ──────────────────────
func _q8_enqueue_to_tail() -> void:
	_set_statics(4)
	_mk_targets(3, 5700)
	_pipe = _mk_pipe()
	var def0 := _stat("settle_deferred")
	var flh0 := _stat("settle_flush")
	_begin(700)
	_pipe.resolve(_mk_ctx(7100, _targets[0], 700, 20.0))
	_pipe.resolve(_mk_ctx(7101, _targets[1], 700, 20.0))
	# 给队头条目挂替身：run 里再提交一条新结算（落地附着触发连锁走 resolve 入队）
	var spy := ReenqLanding.new()
	spy.pipe = _pipe
	spy.ctx = _mk_ctx(7102, _targets[2], 700, 20.0)
	_pipe.set_landing(_pipe._q_ring[_pipe._q_head].ph, spy)
	_pipe.flush_queue()
	_check("Q8 落地完成里的结算不当步消费（预算有余、深度 1）", _pipe.queue_depth() == 1
		and _stat("settle_land_fresh") == 2, "depth=%d fresh=%d" % [_pipe.queue_depth(),
		_stat("settle_land_fresh")])
	_begin(701)
	_pipe.flush_queue()
	_end()
	_check("Q8 下步落地（冲+1、深度 0）", _stat("settle_flush") == flh0 + 1
		and _pipe.queue_depth() == 0, "")
	_check("Q8 顺记账守恒（3 入 = 2 结 + 1 顺；1 顺 = 1 冲）",
		_stat("settle_deferred") == def0 + 1 and _stat("settle_flush") == flh0 + 1, "")


# ── Q9：门关（切 -2）→ 既有条目一次性全落 ────────────────────────────────────
func _q9_gate_off_flush() -> void:
	_set_statics(1)
	_mk_targets(5, 5800)
	_pipe = _mk_pipe()
	_begin(800)
	for i in range(5):
		_pipe.resolve(_mk_ctx(8100 + i, _targets[i], 800, 20.0))
	DamagePipeline.settle_budget_override = -2
	_pipe.flush_queue()
	_check("Q9 切 -2 后 5 条全落、深度 0", _pipe.queue_depth() == 0
		and _stat("settle_land_fresh") == 5, "")
	_end()


# ── Q10：非战斗帧冻结、恢复后过期强制落地 ────────────────────────────────────
func _q10_non_combat_freeze() -> void:
	_set_statics(0)
	DamagePipeline.stale_force_cap = 10
	_mk_targets(3, 5900)
	_pipe = _mk_pipe()
	var flh0 := _stat("settle_flush")
	_begin(900)
	for i in range(3):
		_pipe.resolve(_mk_ctx(9100 + i, _targets[i], 900, 20.0))
	_end()
	GameConfig.frame_stamp = 901
	_pipe.begin_frame(901, false)           # 非战斗帧
	_pipe.flush_queue()
	_check("Q10 非战斗帧冲刷无落地（深度 3）", _pipe.queue_depth() == 3
		and _stat("settle_flush") == flh0, "")
	_begin(917)                             # 恢复战斗：积压已超窗
	_pipe.flush_queue()
	_end()
	_check("Q10 恢复后全部按过期强制落地",
		_stat("settle_flush") - flh0 == 3 and _pipe.queue_depth() == 0
		and _stat("settle_stale_flush") == 3, "")


# ── Q11：硬帽只裁冲刷之后仍滞留的积压（当步入队条不裁） ──────────────────────
func _q11_hard_cap() -> void:
	_set_statics(0)
	_mk_targets(1, 6000)
	_pipe = _mk_pipe()
	var ov0 := _stat("settle_overload_drop")
	var hard := DamagePipeline.SETTLE_PENDING_HARD_CAP   # 硬上限表值（M2-E1(b) 后 4096）
	var n_over := hard + 44
	_begin(1000)
	for i in range(n_over):
		_pipe.resolve(_mk_ctx(61000 + i, _targets[0], 1000, 1.0))
	_pipe.flush_queue()
	_end()
	_check("Q11 当步入队 硬上限+44 条不裁（深度 %d）" % n_over, _pipe.queue_depth() == n_over
		and _stat("settle_overload_drop") == ov0, "depth=%d" % _pipe.queue_depth())
	_begin(1001)
	_pipe.flush_queue()
	_end()
	_check("Q11 下步裁到硬上限 %d（overload_drop +44）" % hard, _pipe.queue_depth() == hard
		and _stat("settle_overload_drop") == ov0 + 44,
		"depth=%d drop+%d" % [_pipe.queue_depth(), _stat("settle_overload_drop") - ov0])


# ── Q12：跨局清空 ────────────────────────────────────────────────────────────
func _q12_reset_queue() -> void:
	_set_statics(0)
	_mk_targets(2, 6200)
	_pipe = _mk_pipe()
	var rst0 := _stat("settle_reset_drop")
	var def0 := _stat("settle_deferred")
	_begin(1100)
	for i in range(4):
		_pipe.resolve(_mk_ctx(12100 + i, _targets[i % 2], 1100, 10.0))
	_pipe.reset_run_queue()
	_check("Q12 深度归零、settle_reset_drop +4、落地为 0",
		_pipe.queue_depth() == 0 and _stat("settle_reset_drop") == rst0 + 4
		and _stat("settle_land_fresh") == 0 and _stat("settle_flush") == 0, "")
	_check("Q12 未计顺的条先补计顺（守恒）", _stat("settle_deferred") == def0 + 4, "")


# ── Q13：票据入队落地与关态最小 ctx 直结逐位相同 ─────────────────────────────
func _q13_burst_ticket() -> void:
	_mk_targets(1, 6300)
	# 甲臂：关态手工建 8 字段最小 ctx 走 resolve（trait_effect_hit_burst :92-100 同构）
	_set_statics(-2)
	_pipe = _mk_pipe()
	_begin(1200)
	var ctx := DamageContext.make()
	ctx.source_uid = 4310
	ctx.target = _targets[0]
	ctx.target_uid = _targets[0].uid
	ctx.frame_stamp = 1200
	ctx.base_atk = 77.5
	ctx.element = GameConst.Element.KIN
	ctx.hit_flags = GameConst.HIT_IS_AOE_SECONDARY
	ctx.pos = _targets[0].position
	var ref: DamageResult = _pipe.resolve(ctx)
	var ref_settles := _stat("settles")
	# 乙臂：开态票据入队 → 冲刷落地
	_set_statics(48)
	_pipe = _mk_pipe()
	var dupe0 := _stat("dropped_dupe")
	_begin(1200)
	var ph: DamageResult = _pipe.enqueue_burst(4310, _targets[0], _targets[0].uid, 1200,
		77.5, GameConst.HIT_IS_AOE_SECONDARY, _targets[0].position)
	_check("Q13 票据返回占位（deferred_merge、final=0）",
		ph != null and ph.deferred_merge and ph.final_value == 0.0, "")
	_check("Q13 票据入队 1 条", _stat("settle_enqueued") == 1 and _pipe.queue_depth() == 1, "")
	_pipe.flush_queue()
	var got := _results_from_queue()
	var gk: int = DamagePipeline._idem_key_of(4310, _targets[0].uid, 1200)
	_check("Q13 落地结果与关态直结逐位相同", got.has(gk) and _result_eq(ref, got[gk]),
		_detail_ne(ref, got.get(gk)))
	_check("Q13 真结算数与甲臂相同", _stat("settles") == ref_settles, "")
	var ph2: DamageResult = _pipe.enqueue_burst(4310, _targets[0], _targets[0].uid, 1200,
		77.5, GameConst.HIT_IS_AOE_SECONDARY, _targets[0].position)
	_check("Q13 同键第二次 dropped_dupe +1 且返回缓存结果",
		_stat("dropped_dupe") == dupe0 + 1 and ph2 == got[gk], "")
	_end()


# ── Q14：反应条目（ctx 拷贝 + 两标量；boost 关不入队） ────────────────────────
func _q14_reaction() -> void:
	_mk_targets(1, 6400)
	_set_statics(1)
	PerfGovernor.boost_override = 1            # 须在 _set_statics 之后（它会复位 boost）
	_pipe = _mk_pipe()
	var rxn_events: Array = []
	var fn := func(p_rxn: int, p_pos: Vector2, p_uid: int) -> void:
		rxn_events.append([p_rxn, p_pos, p_uid])
	EventBus.reaction_triggered.connect(fn)
	var rs0 := _stat("reaction_settles")
	_begin(1300)
	var ctx := _mk_ctx(9001, _targets[0], 1300, 40.0)
	ctx.element = GameConst.ReactionType.RXN_FIR_DEN
	var ph: DamageResult = _pipe.resolve_reaction(40.0, 1.25, ctx)
	_check("Q14 反应返回占位、reaction_settles 暂不增",
		ph != null and ph.deferred_merge and _stat("reaction_settles") == rs0, "")
	_pipe.flush_queue()
	_check("Q14 冲刷后 reaction_settles +1、reaction_triggered 恰 1 次",
		_stat("reaction_settles") == rs0 + 1 and rxn_events.size() == 1, "")
	var got := _results_from_queue()
	var gk: int = DamagePipeline._idem_key_of(9001, _targets[0].uid, 1300)
	# 甲臂：-2 直结反应核（同参）终值逐位对照
	_set_statics(-2)
	PerfGovernor.boost_override = 1
	_pipe = _mk_pipe()
	_begin(1301)
	var ctx_ref := _mk_ctx(9001, _targets[0], 1301, 40.0)
	ctx_ref.element = GameConst.ReactionType.RXN_FIR_DEN
	var ref: DamageResult = _pipe.resolve_reaction(40.0, 1.25, ctx_ref)
	_check("Q14 落地终值与直结臂逐位相同（无除法还原）",
		_result_core_eq(ref, got.get(gk, null)),
		_detail_ne(ref, got.get(gk, null)))
	# boost 关：反应不入队、当步直结
	_set_statics(1)
	PerfGovernor.boost_override = 0
	_pipe = _mk_pipe()
	var rs1 := _stat("reaction_settles")
	_begin(1302)
	_pipe.resolve_reaction(40.0, 1.25, _mk_ctx(9002, _targets[0], 1302, 40.0))
	_check("Q14 boost 关时反应不入队（当步直结）",
		_stat("reaction_settles") == rs1 + 1 and _pipe.queue_depth() == 0, "")
	_end()
	EventBus.reaction_triggered.disconnect(fn)
	PerfGovernor.boost_override = -1


# ── Q15：落地完成契约（替身计数；丢弃不调；真结果/空参无操作；折返追加） ──────
func _q15_landing_contract() -> void:
	_set_statics(48)
	_mk_targets(3, 6500)
	_pipe = _mk_pipe()
	_begin(1400)
	var spy := LandingSpy.new()
	var spy_drop := LandingSpy.new()
	var ph: DamageResult = _pipe.resolve(_mk_ctx(15100, _targets[0], 1400, 20.0))
	var ph_dup: DamageResult = _pipe.resolve(_mk_ctx(15100, _targets[0], 1400, 20.0))
	_pipe.set_landing(ph, spy)              # 首命中登记
	_pipe.set_landing(ph_dup, spy)          # 同键折返拿到同一占位——追加到同一对象
	_pipe.set_landing(ph, spy_drop)         # 同占位第三条（丢弃臂单独计数）
	var ph_b: DamageResult = _pipe.resolve(_mk_ctx(15101, _targets[1], 1400, 20.0))
	_pipe.set_landing(ph_b, spy_drop)
	_pipe.set_landing(null, spy)
	var real := DamageResult.new()
	_pipe.set_landing(real, spy)
	_check("Q15 折返追加到同一占位（landings 3 条）", ph == ph_dup
		and ph.landings.size() == 3, "")
	_check("Q15 真结果与 null 无操作（landings 恒空）", real.landings.is_empty(), "")
	_targets[1].dead = true                 # ph_b 的条目将按亡目标丢弃
	_pipe.flush_queue()
	_check("Q15 落地成功替身各调一次（同占位三条记录全执行）",
		spy.calls.size() == 2 and spy_drop.calls.size() == 1,
		"spy=%d drop=%d" % [spy.calls.size(), spy_drop.calls.size()])
	_check("Q15 run 参数为（目标、真结果）", spy.calls.size() == 2
		and spy.calls[0][0] == _targets[0]
		and (spy.calls[0][1] as DamageResult) != null
		and not (spy.calls[0][1] as DamageResult).deferred_merge, "")
	_end()
	_begin(1401)
	var ph_c: DamageResult = _pipe.resolve(_mk_ctx(15102, _targets[2], 1401, 20.0))
	_pipe.set_landing(ph_c, spy_drop)
	_targets[2].dead = true                 # 条目丢弃 → 记录不执行
	_end()
	_begin(1402)
	_pipe.flush_queue()
	_end()
	_check("Q15 条目丢弃 → 落地完成不执行", spy_drop.calls.size() == 1, "")


# ── Q16：拷贝无别名——22 字段对齐、源改写不漂移落定值 ────────────────────────
func _q16_ctx_copy() -> void:
	_mk_targets(1, 6600)
	_set_statics(48)
	_pipe = _mk_pipe()
	var ctx := _mk_ctx(16100, _targets[0], 1500, 100.0)
	ctx.flat_bonus = 10.0
	ctx.mult_pools = [{"pool_id": &"x", "source_uid": 1, "contrib": 1.5, "cap_pool": 8.0}]
	ctx.add_entries = [{"trait_id": &"t", "pool_id": &"a", "layer": 1, "contrib": 5.0,
		"decay_delta": 0.0, "is_curse": false}]
	_begin(1500)
	_pipe.resolve(ctx)
	var entry_ctx: DamageContext = _pipe._q_ring[_pipe._q_head].ctx
	var all_eq := true
	var bad_f := ""
	for f in FIELD_NAMES:
		if entry_ctx.get(f) != ctx.get(f):
			all_eq = false
			bad_f = f
			break
	_check("Q16 条目 ctx 22 字段逐一对齐", all_eq, bad_f)
	# 源 ctx 复用且乘区池 dict 被改写 → 落地值不变
	ctx.base_atk = 999.0
	ctx.mult_pools[0]["contrib"] = 9.9
	ctx.add_entries.append({"trait_id": &"late", "pool_id": &"a", "layer": 1,
		"contrib": 50.0, "decay_delta": 0.0, "is_curse": false})
	_pipe.flush_queue()
	var landed := _results_from_queue()
	var gk: int = DamagePipeline._idem_key_of(16100, _targets[0].uid, 1500)
	# 关态参照：同原始值直结
	_set_statics(-2)
	_pipe = _mk_pipe()
	_begin(1501)
	var ctx_ref := _mk_ctx(16101, _targets[0], 1501, 100.0)
	ctx_ref.flat_bonus = 10.0
	ctx_ref.mult_pools = [{"pool_id": &"x", "source_uid": 1, "contrib": 1.5, "cap_pool": 8.0}]
	ctx_ref.add_entries = [{"trait_id": &"t", "pool_id": &"a", "layer": 1, "contrib": 5.0,
		"decay_delta": 0.0, "is_curse": false}]
	var ref: DamageResult = _pipe.resolve(ctx_ref)
	_check("Q16 源改写后落地终值不变（= 原始值参照逐位）",
		landed.has(gk) and landed[gk].final_value == ref.final_value,
		"%.6f vs %.6f" % [landed[gk].final_value if landed.has(gk) else -1.0, ref.final_value])


# ── Q17：时间闸（截止取 1 → 落 0；取大 → 全落；关 → 全落；过期不受闸） ───────
func _q17_time_gate() -> void:
	_set_statics(48)
	DamagePipeline.time_gate_override = 1
	DamagePipeline.flush_deadline_us = 1
	_mk_targets(5, 6700)
	_pipe = _mk_pipe()
	var stop0 := _stat("time_gate_stops")
	var ent0 := _stat("time_gate_stop_entries")
	_begin(1600)
	for i in range(5):
		_pipe.resolve(_mk_ctx(17100 + i, _targets[i], 1600, 20.0))
	_pipe.flush_queue()
	_check("Q17 截止取 1 → 落地 0、时间闸停 +1（条目留队）",
		_pipe.queue_depth() == 5 and _stat("time_gate_stops") == stop0 + 1
		and _stat("time_gate_stop_entries") == ent0 + 48, "")
	DamagePipeline.flush_deadline_us = 1000000
	_pipe.flush_queue()
	_check("Q17 截止取大 → 全落", _pipe.queue_depth() == 0
		and _stat("settle_land_fresh") == 5, "")
	_end()
	# 关闸：全落（3 < N=48）
	DamagePipeline.time_gate_override = 0
	DamagePipeline.flush_deadline_us = 1
	_begin(1601)
	for i in range(3):
		_pipe.resolve(_mk_ctx(17200 + i, _targets[i], 1601, 20.0))
	_pipe.flush_queue()
	_end()
	_check("Q17 时间闸关 → 预算内全落", _stat("settle_land_fresh") == 8
		and _pipe.queue_depth() == 0, "")
	# 过期条目不受时间闸约束
	DamagePipeline.time_gate_override = 1
	DamagePipeline.flush_deadline_us = 1
	DamagePipeline.stale_force_cap = 10
	_pipe = _mk_pipe()
	var stale0 := _stat("settle_stale_flush")
	var stop1 := _stat("time_gate_stops")
	_begin(1700)
	for i in range(2):
		_pipe.resolve(_mk_ctx(17300 + i, _targets[i], 1700, 20.0))
	_end()
	_begin(1713)                            # 队首已过期（13 > 12）
	_pipe.flush_queue()
	_end()
	_check("Q17 过期条目不受时间闸约束（强制落地、不推时间闸停）",
		_stat("settle_stale_flush") == stale0 + 2 and _stat("time_gate_stops") == stop1
		and _pipe.queue_depth() == 0, "")
	DamagePipeline.stale_force_cap = -1


# ── Q18：landing_cap_now 与 _settle_cap_now 同源（12 组合 + 注入口） ──────────
func _q18_cap_table() -> void:
	_set_statics(-3)
	var ok := true
	var detail := ""
	for tier in [1, 2, 3]:
		for load in [0, 1, 2, 3]:
			PerfGovernor.tier_override = tier
			PerfGovernor.load_tier_override = load
			var cap: int = DamagePipeline._settle_cap_now()
			if DamagePipeline.landing_cap_now() != cap:
				ok = false
				detail = "tier=%d load=%d" % [tier, load]
	_check("Q18 12 组合 landing_cap_now == _settle_cap_now", ok, detail)
	PerfGovernor.tier_override = 1
	PerfGovernor.load_tier_override = 0
	_check("Q18 tier1 帽 96（60Hz 表值，M2-E1(b) ×2）", DamagePipeline.landing_cap_now() == 96,
		str(DamagePipeline.landing_cap_now()))
	PerfGovernor.tier_override = 2
	_check("Q18 tier2 帽 192", DamagePipeline.landing_cap_now() == 192,
		str(DamagePipeline.landing_cap_now()))
	PerfGovernor.tier_override = -1
	PerfGovernor.load_tier_override = -1
	DamagePipeline.landing_cap_override = 36
	_check("Q18 landing_cap_override=36 → 36", DamagePipeline.landing_cap_now() == 36, "")
	DamagePipeline.landing_cap_override = -1


# ── Q19：入队 = 结 + 顺；顺 = 冲 + 弃（含死亡/uid 复用混合） ─────────────────
func _q19_conservation() -> void:
	_set_statics(8)
	_mk_targets(8, 6800)
	_pipe = _mk_pipe()
	var s0 := {}
	for k in ["settle_enqueued", "settle_land_fresh", "settle_deferred", "settle_flush",
		"settle_flush_dead", "settle_flush_reuse", "settle_overload_drop", "settle_reset_drop"]:
		s0[k] = _stat(k)
	_begin(1800)
	for i in range(40):
		_pipe.resolve(_mk_ctx(18100 + i, _targets[i % 8], 1800, 8.0, 0.5))
	_targets[3].dead = true                 # 入队后死亡 → 落地弃
	_targets[6].uid = 18888                 # 入队后 uid 复用 → 落地弃
	_pipe.flush_queue()
	_end()
	for k in range(1, 8):                   # 排空（N=8 → 5 步内全落地/弃）
		_begin(1800 + k)
		_pipe.flush_queue()
		_end()
	var enq := _stat("settle_enqueued") - int(s0["settle_enqueued"])
	var fresh := _stat("settle_land_fresh") - int(s0["settle_land_fresh"])
	var def := _stat("settle_deferred") - int(s0["settle_deferred"])
	var flh := _stat("settle_flush") - int(s0["settle_flush"])
	var dead := _stat("settle_flush_dead") - int(s0["settle_flush_dead"])
	var reuse := _stat("settle_flush_reuse") - int(s0["settle_flush_reuse"])
	var ovl := _stat("settle_overload_drop") - int(s0["settle_overload_drop"])
	var rst := _stat("settle_reset_drop") - int(s0["settle_reset_drop"])
	_check("Q19 入队 = 结 + 顺（40 = %d + %d）" % [fresh, def],
		enq == 40 and enq == fresh + def,
		"enq=%d fresh=%d def=%d" % [enq, fresh, def])
	_check("Q19 顺 = 冲 + 弃（%d = %d + %d）" % [def, flh, dead + reuse + ovl + rst],
		def == flh + dead + reuse + ovl + rst,
		"def=%d flh=%d dead=%d reuse=%d ovl=%d rst=%d" % [def, flh, dead, reuse, ovl, rst])
	_check("Q19 队列排空", _pipe.queue_depth() == 0, "")
	_check("Q19 夹具有效（存在落地弃与冲）", dead >= 1 and reuse >= 1 and flh > 0,
		"dead=%d reuse=%d flh=%d" % [dead, reuse, flh])


# ── Q20：diag_window 拉取即清零、横幅键在场 ──────────────────────────────────
func _q20_diag_window() -> void:
	_set_statics(2)
	_mk_targets(3, 6900)
	_pipe = _mk_pipe()
	_begin(1900)
	for i in range(3):
		_pipe.resolve(_mk_ctx(19100 + i, _targets[i], 1900, 20.0))
	_pipe.flush_queue()
	_end()
	var w1: Dictionary = _pipe.diag_window()
	var keys_ok := w1.has("queue_on") and w1.has("time_gate_on") and w1.has("N") \
		and w1.has("stale_cap") and w1.has("deadline_us") and w1.has("stale_frames") \
		and w1.has("depth") and w1.has("queue_peak") and w1.has("delay_peak") \
		and w1.has("flush_us") and w1.has("other_enq") and w1.has("other_land")
	_check("Q20 横幅键 + 窗口键在场", keys_ok, str(w1.keys()))
	_check("Q20 首拉得窗值（入 3、落 2、步末队峰 1、开态）",
		int(w1["other_enq"]) == 3 and int(w1["other_land"]) == 2
		and int(w1["queue_peak"]) == 1 and bool(w1["queue_on"]),
		"enq=%s land=%s peak=%s" % [str(w1["other_enq"]), str(w1["other_land"]),
		str(w1["queue_peak"])])
	var w2: Dictionary = _pipe.diag_window()
	_check("Q20 再拉得 0（拉取即清）", int(w2["other_enq"]) == 0
			and int(w2["other_land"]) == 0 and int(w2["queue_peak"]) == 0
			and int(w2["flush_us"]) == 0, "")


# ── Q21：派发过期守卫按入派发队帧算年龄；开态派发帽 ≥ 一步最大落地数 ─────────────
func _q21_dispatch() -> void:
	var drop0 := int(DebugStats.get_counter(&"dispatch_stale_drop"))
	var def0 := int(DebugStats.get_counter(&"dispatch_deferred"))
	# ① 落地被卡住 31 步（超过派发过期窗 30）后过期强制落地：事件必须照常派发
	_set_statics(48)
	DamagePipeline.landing_cap_override = 0
	DamagePipeline.stale_force_cap = 0
	_mk_targets(60, 7500)
	_pipe = _mk_pipe()
	_got.clear()
	EventBus.damage_resolved.connect(_spy_resolved)
	var stale0 := _stat("settle_stale_flush")
	_begin(2200)
	for i in range(5):
		_pipe.resolve(_mk_ctx(22100 + i, _targets[i], 2200, 20.0))
	_pipe.flush_queue()
	_end()
	_check("Q21 落地帽 0、过期强制帽 0 → 入队 5、落 0", _pipe.queue_depth() == 5,
		str(_pipe.queue_depth()))
	DamagePipeline.stale_force_cap = 48
	_begin(2231)
	_pipe.flush_queue()
	_check("Q21 顺延 31 步后 5 条全部过期强制落地（命中帧仍是 2200、入派发队帧 2231）",
		_stat("settle_stale_flush") == stale0 + 5 and _pipe._resolved_queue.size() == 5
		and _pipe._resolved_queue[0].frame_stamp == 2200
		and _pipe._resolved_queue[0].dispatch_enq_frame == 2231,
		"stale=%d q=%d" % [_stat("settle_stale_flush") - stale0, _pipe._resolved_queue.size()])
	_pipe.dispatch_resolved_frame()
	_end()
	EventBus.damage_resolved.disconnect(_spy_resolved)
	_check("Q21 顺延超过派发窗的落地结果不丢（事件 5 条、dispatch_stale_drop 不变、队空）",
		_got.size() == 5 and int(DebugStats.get_counter(&"dispatch_stale_drop")) == drop0
		and _pipe._resolved_queue.is_empty(),
		"got=%d drop+%d" % [_got.size(), int(DebugStats.get_counter(&"dispatch_stale_drop")) - drop0])
	# ② 一步内 落地 48 + 直结 10：开态派发帽 = 落地帽 + 过期强制帽 + 原帽（过期帽沿 ① 的 48），当步全派
	_set_statics(48)
	_pipe = _mk_pipe()
	_got.clear()
	EventBus.damage_resolved.connect(_spy_resolved)
	_begin(2300)
	for i in range(48):
		_pipe.resolve(_mk_ctx(23100 + i, _targets[i], 2300, 20.0))
	_pipe.flush_queue()
	for i in range(48, 58):
		_pipe.resolve_direct(_mk_ctx(23100 + i, _targets[i], 2300, 20.0))
	_check("Q21 一步内 落地 48 + 直结 10 → 派发队 58", _pipe._resolved_queue.size() == 58,
		str(_pipe._resolved_queue.size()))
	_pipe.dispatch_resolved_frame()
	_end()
	EventBus.damage_resolved.disconnect(_spy_resolved)
	_check("Q21 开态 58 条当步全派、零顺延、队空", _got.size() == 58
		and int(DebugStats.get_counter(&"dispatch_deferred")) == def0
		and _pipe._resolved_queue.is_empty(),
		"got=%d def+%d" % [_got.size(), int(DebugStats.get_counter(&"dispatch_deferred")) - def0])
	# ③ 关态：派发帽仍取表值 48；余量过窗照丢（守卫按命中帧——关态口径不变）
	_set_statics(-2)
	_pipe = _mk_pipe()
	_got.clear()
	EventBus.damage_resolved.connect(_spy_resolved)
	_begin(2310)
	for i in range(58):
		_pipe.resolve(_mk_ctx(23200 + i, _targets[i], 2310, 20.0))
	_pipe.dispatch_resolved_frame()
	_check("Q21 关态派发帽仍 48：58 条派 48、顺延 10", _got.size() == 48
		and _pipe._resolved_queue.size() == 10
		and int(DebugStats.get_counter(&"dispatch_deferred")) == def0 + 10,
		"got=%d q=%d" % [_got.size(), _pipe._resolved_queue.size()])
	_begin(2341)
	_pipe.dispatch_resolved_frame()
	_end()
	EventBus.damage_resolved.disconnect(_spy_resolved)
	_check("Q21 关态余量过窗照丢（dispatch_stale_drop +10、事件不增、队空）", _got.size() == 48
		and int(DebugStats.get_counter(&"dispatch_stale_drop")) == drop0 + 10
		and _pipe._resolved_queue.is_empty(),
		"got=%d drop+%d" % [_got.size(), int(DebugStats.get_counter(&"dispatch_stale_drop")) - drop0])


# ── T13：暴击预掷——按幂等键对齐暴击标记序列逐位、流 0 终态相同 ────────────────
func _t13_crit_stream() -> void:
	_mk_targets(1, 7000)
	var t := _targets[0]
	var ctxs := []
	for i in range(30):
		ctxs.append([7100 + i, 0.5, 0])
	ctxs.append([7200, 0.5, GameConst.HIT_NO_CRIT])   # HIT_NO_CRIT：不掷不消费
	ctxs.append([7201, 0.0, 0])                        # 暴击率 0：不消费
	ctxs.append([7202, 1.0, 0])                        # 暴击率 1：不消费
	# 甲臂：关帽直结（结算期掷）
	_set_statics(-2)
	_pipe = _mk_pipe(12345)
	_begin(2000)
	var ref := {}
	for c in ctxs:
		var r: DamageResult = _pipe.resolve(_mk_ctx(c[0], t, 2000, 30.0, c[1], c[2]))
		ref[_result_key(r)] = r
	var state_a: int = _pipe._rng_streams[0].state
	# 乙臂：入队（预掷）+ 一步冲刷落地
	_set_statics(48)
	_pipe = _mk_pipe(12345)
	_begin(2000)
	for c in ctxs:
		_pipe.resolve(_mk_ctx(c[0], t, 2000, 30.0, c[1], c[2]))
	_pipe.flush_queue()
	var state_b: int = _pipe._rng_streams[0].state
	var got := _results_from_queue()
	var crit_ok := true
	var val_ok := true
	var bad := ""
	for k in ref:
		if not got.has(k):
			crit_ok = false
			bad = "缺键 %s" % str(k)
			break
		if ref[k].is_crit != got[k].is_crit:
			crit_ok = false
			bad = "暴击标记 %s" % str(k)
			break
		if ref[k].final_value != got[k].final_value:
			val_ok = false
			bad = "终值 %s" % str(k)
			break
	_check("T13 按幂等键对齐暴击标记序列逐位相同（33 条）", crit_ok and got.size() == 33, bad)
	_check("T13 终值逐位相同", val_ok, bad)
	_check("T13 两臂管线流 0 终态相同（消费序=消费次数一致）", state_a == state_b,
		"%d vs %d" % [state_a, state_b])
	_check("T13 大血敌不击杀", not t.dead and t.hp > 0.0, "")
	_end()


# ── C 组：关态等价（resolve / resolve_direct / resolve(…,true) 逐位；票据关态等价） ──
func _c_closed_equiv() -> void:
	_set_statics(-2)
	_mk_targets(4, 7300)
	# 三入口关态下全字段与 _stats 增量逐位相等
	var arms := []
	for mode in ["resolve", "direct", "transfer"]:
		_pipe = _mk_pipe()
		_begin(2100)
		var s0 := {}
		for k in _pipe._stats.keys():
			s0[k] = _stat(k)
		var r: DamageResult = null
		if mode == "resolve":
			r = _pipe.resolve(_mk_ctx(21300, _targets[0], 2100, 55.0, 0.5))
		elif mode == "direct":
			r = _pipe.resolve_direct(_mk_ctx(21300, _targets[0], 2100, 55.0, 0.5))
		else:
			r = _pipe.resolve(_mk_ctx(21300, _targets[0], 2100, 55.0, 0.5),
				DamagePipeline.SOURCE_OTHER, true)
		var d := {}
		for k in _pipe._stats.keys():
			d[k] = _stat(k) - int(s0[k])
		arms.append([r, d])
		_end()
	var r_eq := _result_eq(arms[0][0], arms[1][0]) and _result_eq(arms[0][0], arms[2][0])
	_check("C1 resolve/resolve_direct/resolve(…,true) 关态 DamageResult 全字段逐位相等",
		r_eq, _detail_ne(arms[0][0], arms[1][0]))
	_check("C1 _stats 增量逐位相等（含队列键全 0）",
		str(arms[0][1]) == str(arms[1][1]) and str(arms[0][1]) == str(arms[2][1]),
		"%s / %s" % [str(arms[0][1]), str(arms[1][1])])
	_check("C1 关态队列键增量全 0", int(arms[0][1]["settle_enqueued"]) == 0
		and int(arms[0][1]["direct_settles"]) == 0, str(arms[0][1]))
	# 票据关态等价：enqueue_burst（-2）与手工建 ctx resolve 逐位（同帧同参）
	_pipe = _mk_pipe()
	_begin(2101)
	var r_burst: DamageResult = _pipe.enqueue_burst(4311, _targets[1], _targets[1].uid, 2101,
		42.0, GameConst.HIT_IS_AOE_SECONDARY, _targets[1].position)
	_end()
	_pipe = _mk_pipe()
	_begin(2101)
	var ctx_m := DamageContext.make()
	ctx_m.source_uid = 4311
	ctx_m.target = _targets[1]
	ctx_m.target_uid = _targets[1].uid
	ctx_m.frame_stamp = 2101
	ctx_m.base_atk = 42.0
	ctx_m.element = GameConst.Element.KIN
	ctx_m.hit_flags = GameConst.HIT_IS_AOE_SECONDARY
	ctx_m.pos = _targets[1].position
	var r_manual: DamageResult = _pipe.resolve(ctx_m)
	_end()
	_check("C2 enqueue_burst 关态与手工最小 ctx resolve 逐位相等",
		_result_eq(r_burst, r_manual), _detail_ne(r_burst, r_manual))
	# 夹具四态：正常（上面）/ NaN / 亡目标 / 同键二次
	_pipe = _mk_pipe()
	_begin(2103)
	var inv0 := _stat("dropped_invalid")
	var r_nan: DamageResult = _pipe.resolve(_mk_ctx(21400, _targets[2], 2103, NAN))
	_check("C3 base_atk NaN → null、dropped_invalid +1", r_nan == null
		and _stat("dropped_invalid") == inv0 + 1, "")
	var d0 := _stat("dropped_dead")
	_targets[3].dead = true
	var r_dead: DamageResult = _pipe.resolve(_mk_ctx(21401, _targets[3], 2103, 10.0))
	_check("C3 亡目标 → null、dropped_dead +1", r_dead == null
		and _stat("dropped_dead") == d0 + 1, "")
	var r_k1: DamageResult = _pipe.resolve(_mk_ctx(21402, _targets[0], 2103, 10.0))
	var r_k2: DamageResult = _pipe.resolve(_mk_ctx(21402, _targets[0], 2103, 10.0))
	_check("C3 同键二次提交折返同一对象（关态真结果）", r_k2 == r_k1
		and not r_k1.deferred_merge, "")
	_end()
