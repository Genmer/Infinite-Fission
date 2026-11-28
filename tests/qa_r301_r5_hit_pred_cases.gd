# tests/qa_r301_r5_hit_pred_cases.gd — R301 R5 M2-A2 用例体。
# A2：_settle_cap_now 缓存包装与直算逐值相等（双算对拍 + 逐输入翻转 + 直返臂）；
# 占位直建逐字段等于 _synthetic_deferred(默认 ctx)；enqueue_burst 与 _enqueue_burst_ticket
# 同批调用逐项相同。E2.2.2：dropped_dupe_direct/burst 两臂各一例 + 守恒式；关态恒 0。
extends RefCounted

const DamageQueueEntry := preload("res://scripts/core/damage/damage_queue_entry.gd")

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _pipe: DamagePipeline = null
var _targets: Array[StubTarget] = []


# 结算目标桩（qa_r301_m1_queue_cases 同款：take_result 只扣血记账）
class StubTarget extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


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


func _ctr(p_key: StringName) -> int:
	return DebugStats.get_counter(p_key)


func _mk_pipe(p_seed: int = 42) -> DamagePipeline:
	var p := DamagePipeline.new()
	p.set_rng_seed(p_seed)
	return p


func _mk_targets(p_n: int, p_uid0: int = 7100) -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = p_uid0 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = Vector2(360.0 + 40.0 * float(i), 640.0)
		tree.root.add_child(t)
		_targets.append(t)


func _mk_ctx(p_src: int, p_tgt: StubTarget, p_frame: int, p_base: float) -> DamageContext:
	var c := DamageContext.make()
	c.source_uid = p_src
	c.target = p_tgt
	c.target_uid = p_tgt.uid
	c.frame_stamp = p_frame
	c.base_atk = p_base
	c.pos = p_tgt.position
	return c


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override, "qov": DamagePipeline.queue_override,
		"mobile": GameConfig.mobile_override, "mode": PerfGovernor.mode_override,
		"tier": PerfGovernor.tier_override, "sim30": GameLoop.sim30_override,
		"en30": GameLoop.SIM_30HZ_ENABLED, "s90c": GameLoop._sim90_cache,
		"s90f": GameLoop._sim90_fallback, "qcache": DamagePipeline.queue_cache_override,
		"qcheck": DamagePipeline.queue_cache_check, "qmism": DamagePipeline.queue_cache_mismatch,
		"frame": GameConfig.frame_stamp, "perf_mode": Meta._settings.get("perf_mode", 0)}
	PerfGovernor.set_process(false)
	Meta._settings["perf_mode"] = 0
	print("── T1 直返臂与回退臂 ──")
	_t1_direct_arms()
	print("── T2 双算对拍 sweep ──")
	_t2_dbl_check_sweep()
	print("── T3 逐个翻转 8 输入 ──")
	_t3_flip_each()
	print("── T4 占位逐字段 ──")
	_t4_placeholder_fields()
	print("── T5 步中途改 queue_override ──")
	_t5_queue_override_midstep()
	print("── T6 票据口两臂 ──")
	_t6_ticket_entry()
	print("── T7 E2.2.2 折叠归因 ──")
	_t7_dupe_attribution()
	_cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func _cleanup() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.queue_override = int(_saved["qov"])
	GameConfig.mobile_override = int(_saved["mobile"])
	PerfGovernor.mode_override = int(_saved["mode"])
	PerfGovernor.tier_override = int(_saved["tier"])
	GameLoop.sim30_override = int(_saved["sim30"])
	GameLoop.SIM_30HZ_ENABLED = bool(_saved["en30"])
	GameLoop._sim90_cache = int(_saved["s90c"])
	GameLoop._sim90_fallback = bool(_saved["s90f"])
	DamagePipeline.queue_cache_override = int(_saved["qcache"])
	DamagePipeline.queue_cache_check = bool(_saved["qcheck"])
	DamagePipeline.queue_cache_mismatch = int(_saved["qmism"])
	GameConfig.frame_stamp = int(_saved["frame"])
	Meta._settings["perf_mode"] = _saved["perf_mode"]
	_pipe = null


func _reset_state() -> void:
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.queue_override = -1
	GameConfig.mobile_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false


# ── T1：直返臂（≥0/-2/-4）与回退臂（queue_cache_override=0）逐值等于直算 ──
func _t1_direct_arms() -> void:
	_reset_state()
	for budget in [-4, -3, -2, -1, 0, 48]:
		DamagePipeline.settle_budget_override = budget
		for qcache in [-1, 0]:
			DamagePipeline.queue_cache_override = qcache
			var w: int = DamagePipeline._settle_cap_now()
			var d: int = DamagePipeline._settle_cap_now_direct()
			_check("T1 budget=%d qcache=%d 包装==直算" % [budget, qcache], w == d,
				"%d vs %d" % [w, d])


# ── T2：queue_cache_check 双算对拍全 sweep，mismatch 全程为 0 ──
func _t2_dbl_check_sweep() -> void:
	_reset_state()
	DamagePipeline.queue_cache_override = -1
	DamagePipeline.queue_cache_check = true
	DamagePipeline.queue_cache_mismatch = 0
	var checked0: int = DamagePipeline.queue_cache_checked
	var combos := 0
	var eq := true
	var bad := ""
	for budget in [-4, -3, -2, -1, 0, 48]:
		DamagePipeline.settle_budget_override = budget
		for qov in [-1, 0, 1]:
			DamagePipeline.queue_override = qov
			for mobile in [-1, 0, 1]:
				GameConfig.mobile_override = mobile
				for mode in [-1, 0, 1]:
					PerfGovernor.mode_override = mode
					for tier in [-1, 1, 2, 3]:
						PerfGovernor.tier_override = tier
						for sim30 in [-4, -3, -2, -1]:
							GameLoop.sim30_override = sim30
							for en30 in [false, true]:
								GameLoop.SIM_30HZ_ENABLED = en30
								var d: int = DamagePipeline._settle_cap_now_direct()
								var q: bool = DamagePipeline.queue_on()
								var w: int = DamagePipeline._settle_cap_now()
								var q_expect: bool = DamagePipeline.queue_override >= 0 \
									and DamagePipeline.queue_override == 1 \
									and DamagePipeline.settle_budget_override != -2 \
									and DamagePipeline.settle_budget_override != -4
								if DamagePipeline.queue_override < 0:
									q_expect = DamagePipeline.settle_budget_override >= 0 or d > 0
								combos += 1
								if w != d:
									eq = false
									bad = "budget=%d qov=%d mobile=%d mode=%d tier=%d sim30=%d en30=%s" \
										% [budget, qov, mobile, mode, tier, sim30, str(en30)]
								if q != q_expect:
									eq = false
									bad = "queue_on 不自洽 budget=%d qov=%d" % [budget, qov]
	DamagePipeline.queue_cache_check = false
	_check("T2 %d 组合包装==直算" % combos, eq, bad)
	var checked: int = DamagePipeline.queue_cache_checked - checked0
	_check("T2 双算对拍 mismatch 全程为 0，且真的对拍过（queue_cache_checked 增量 %d > 0）" % checked,
		DamagePipeline.queue_cache_mismatch == 0 and checked > 0,
		"mismatch=%d checked+=%d" % [DamagePipeline.queue_cache_mismatch, checked])


# ── T3：8 个输入逐个翻转，翻转后立即等于直算（缓存键覆盖每个输入） ──
func _t3_flip_each() -> void:
	_reset_state()
	DamagePipeline.queue_cache_override = -1
	# 基态：-3 哨兵走映射分支（键全参与）
	DamagePipeline.settle_budget_override = -3
	DamagePipeline._settle_cap_now()                         # 建缓存
	var flips := {
		"settle_budget_override": func() -> void: DamagePipeline.settle_budget_override = 48,
		"GameConfig.mobile_override": func() -> void: GameConfig.mobile_override = 1,
		"PerfGovernor.mode_override": func() -> void: PerfGovernor.mode_override = 1,
		"PerfGovernor.tier_override": func() -> void: PerfGovernor.tier_override = 3,
		"GameLoop.sim30_override": func() -> void: GameLoop.sim30_override = -2,
		"GameLoop.SIM_30HZ_ENABLED": func() -> void: GameLoop.SIM_30HZ_ENABLED = true,
		"GameLoop._sim90_cache": func() -> void: GameLoop._sim90_cache = -1,
		"GameLoop._sim90_fallback": func() -> void: GameLoop._sim90_fallback = true,
	}
	for fname in flips:
		var before: int = DamagePipeline._settle_cap_now()     # 再建一次缓存
		(flips[fname] as Callable).call()
		var w: int = DamagePipeline._settle_cap_now()
		var d: int = DamagePipeline._settle_cap_now_direct()
		_check("T3 翻转 %s 后包装==直算（基态帽=%d）" % [fname, before], w == d,
			"%d vs %d" % [w, d])
		_reset_state()
		DamagePipeline.settle_budget_override = -3


# ── T4：占位直建与 _synthetic_deferred(默认 ctx) 逐字段相等 ──
func _t4_placeholder_fields() -> void:
	_reset_state()
	_pipe = _mk_pipe()
	var a: DamageResult = _pipe._burst_placeholder()
	var b: DamageResult = _pipe._synthetic_deferred(DamageContext.make())
	var fields := ["final_value", "is_crit", "killed", "element", "immune", "source_uid",
		"target_uid", "frame_stamp", "pos", "panel_snapshot", "mult_product",
		"local_product", "target_factor", "pool_breakdown", "feel_level", "popup_style",
		"target_tags", "audit", "deferred_merge", "landings", "dispatch_enq_frame"]
	var ok := true
	var bad := ""
	for f in fields:
		if a.get(f) != b.get(f):
			ok = false
			bad = "%s: %s vs %s" % [f, str(a.get(f)), str(b.get(f))]
	_check("T4 占位逐字段相等（%d 字段）" % fields.size(), ok, bad)
	_check("T4 两占位均 deferred_merge / final=0", a.deferred_merge and b.deferred_merge
		and a.final_value == 0.0, "")


# ── T5：两次入队之间改 queue_override，下一次立即生效 ──
func _t5_queue_override_midstep() -> void:
	_reset_state()
	_mk_targets(2, 7500)
	_pipe = _mk_pipe()
	GameConfig.frame_stamp = 1500
	_pipe.begin_frame(1500, true)
	DamagePipeline.settle_budget_override = 48
	DamagePipeline.queue_override = 1
	var ph: DamageResult = _pipe.enqueue_burst(7600, _targets[0], _targets[0].uid, 1500,
		77.5, 0, _targets[0].position)
	_check("T5 强制开：返回占位（deferred_merge）",
		ph != null and ph.deferred_merge and _stat("settle_enqueued") == 1, "")
	DamagePipeline.queue_override = 0
	var enq0 := _stat("settle_enqueued")
	var real: DamageResult = _pipe.enqueue_burst(7601, _targets[1], _targets[1].uid, 1500,
		77.5, 0, _targets[1].position)
	_check("T5 步中途强制关：直结（deferred_merge=false、settle_enqueued 不变）",
		real != null and not real.deferred_merge and _stat("settle_enqueued") == enq0, "")
	DamagePipeline.queue_override = 1
	var ph2: DamageResult = _pipe.enqueue_burst(7602, _targets[1], _targets[1].uid, 1501,
		77.5, 0, _targets[1].position)
	_check("T5 恢复强制开：恢复入队", ph2 != null and ph2.deferred_merge
		and _stat("settle_enqueued") == enq0 + 1, "")
	_pipe.end_frame()


# ── T6：enqueue_burst 与 _enqueue_burst_ticket 同批调用逐项相同 ──
func _t6_ticket_entry() -> void:
	_reset_state()
	DamagePipeline.settle_budget_override = 48
	var got_a := _ticket_seq(true)
	var got_b := _ticket_seq(false)
	_check("T6 票据口两臂逐项相同（%d 调用）" % got_a.size(), got_a == got_b,
		"%s vs %s" % [str(got_a), str(got_b)])


func _ticket_seq(p_via_entry: bool) -> Array:
	_mk_targets(3, 7600)
	_pipe = _mk_pipe()
	GameConfig.frame_stamp = 1600
	_pipe.begin_frame(1600, true)
	var out: Array = []
	var calls := [
		[4310, 0, 77.5, 0],            # 正常
		[4310, 0, 77.5, 0],            # 同键 dupe
		[4310, 1, -5.0, 0],            # 负 atk（净化为 0）
		[4311, 2, NAN, 0],             # 非有限 atk
		[4312, 2, 12.0, 0],            # 正常第二目标
	]
	for c in calls:
		_targets[1].dead = false
		var r: DamageResult = null
		if p_via_entry:
			r = _pipe.enqueue_burst(c[0], _targets[c[1]], _targets[c[1]].uid, 1600,
				c[2], c[3], _targets[c[1]].position)
		else:
			r = _pipe._enqueue_burst_ticket(c[0], _targets[c[1]], _targets[c[1]].uid, 1600,
				c[2], c[3], _targets[c[1]].position)
		var rec := {"null": r == null}
		if r != null:
			rec["dm"] = r.deferred_merge
			rec["fv"] = r.final_value
			rec["feel"] = r.feel_level
			rec["pop"] = r.popup_style
			rec["elem"] = r.element
			rec["su"] = r.source_uid
			rec["tu"] = r.target_uid
			rec["fr"] = r.frame_stamp
			rec["pos"] = r.pos
			rec["ps"] = r.panel_snapshot
		out.append([rec, _pipe.queue_depth(), _stat("settle_enqueued"),
			_stat("dropped_dupe"), _stat("dropped_invalid"), _stat("dropped_dead"),
			_stat("sanitized_negative")])
	var rows: Array = []
	for i in _pipe.queue_depth():
		var e: DamageQueueEntry = _pipe._q_ring[(_pipe._q_head + i) % _pipe._q_ring.size()]
		rows.append([e.kind, e.idem_key, e.enq_frame, e.source, e.crit, e.b_source_uid,
			e.b_target_uid, e.b_frame, e.b_base_atk, e.b_hit_flags, e.b_pos])
	out.append(rows)
	_pipe.end_frame()
	return out


# ── T7：E2.2.2 折叠归因（direct-first / burst-first 各一例 + 守恒式；关态恒 0） ──
func _t7_dupe_attribution() -> void:
	_mk_targets(2, 7800)
	var k_direct := &"damage.dropped_dupe_direct"
	var k_burst := &"damage.dropped_dupe_burst"
	# 甲：关态不进折叠路径——两键恒 0
	_reset_state()
	DamagePipeline.settle_budget_override = -2
	_pipe = _mk_pipe()
	GameConfig.frame_stamp = 1700
	_pipe.begin_frame(1700, true)
	var d0 := _ctr(k_direct)
	var b0 := _ctr(k_burst)
	var ctx := _mk_ctx(4310, _targets[0], 1700, 20.0)
	_pipe.resolve(ctx)
	_pipe.enqueue_burst(4310, _targets[0], _targets[0].uid, 1700, 10.0, 0,
		_targets[0].position)
	var dd_closed := _stat("dropped_dupe")
	_check("T7 关态折叠不入两键（dropped_dupe 增量=%d）" % dd_closed,
		_ctr(k_direct) == d0 and _ctr(k_burst) == b0, "")
	_pipe.end_frame()
	# 乙：开态 direct-first（直击先入、票据撞键）与 burst-first（票据先入、票据撞键）
	DamagePipeline.settle_budget_override = 48
	_pipe = _mk_pipe()
	var dd0 := _stat("dropped_dupe")
	var dd0_c := _ctr(k_direct)
	var b0_c := _ctr(k_burst)
	GameConfig.frame_stamp = 1701
	_pipe.begin_frame(1701, true)
	_pipe.resolve(_mk_ctx(4310, _targets[0], 1701, 20.0))         # 直击在先
	_pipe.enqueue_burst(4310, _targets[0], _targets[0].uid, 1701, 10.0, 0,
		_targets[0].position)                                      # 票据撞键 → direct
	_pipe.enqueue_burst(4321, _targets[1], _targets[1].uid, 1701, 10.0, 0,
		_targets[1].position)                                      # 票据在先
	_pipe.enqueue_burst(4321, _targets[1], _targets[1].uid, 1701, 10.0, 0,
		_targets[1].position)                                      # 票据撞票据 → burst
	var dd_d := _ctr(k_direct) - dd0_c
	var dd_b := _ctr(k_burst) - b0_c
	var dd_s := _stat("dropped_dupe") - dd0
	_check("T7 direct-first 计 1", dd_d == 1, str(dd_d))
	_check("T7 burst-first 计 1", dd_b == 1, str(dd_b))
	_check("T7 守恒式 dropped_dupe = direct + burst（增量 %d = %d + %d）"
		% [dd_s, dd_d, dd_b], dd_s == dd_d + dd_b, "")
	_pipe.end_frame()
