# tests/qa_r302_m3_s1_burstagg_cases.gd —— R302 M3-S1 用例体（入口运行时加载）。
# 夹具：真 DamagePipeline（两臂各自新建、同种子）+ RecTarget（Enemy 子类：take_result →
# apply_damage，扣血算式同 Enemy.apply_damage，逐张记 [uid, 血量位, dead]）+ LandSpy
# （票据占位上的落地记录）。每个场景同一份入队计划跑两遍：开关关（逐条路径留档）/
# 开关开（合并路径），再对拍。开态臂 settle_budget_override 大值 + time_gate_override=0
# （headless 确定性）+ Enemy.fullload_override=1。真敌臂经 main.tscn 启动 GameLoop 后从
# EnemyPool 取怪。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const SEED := 20261128
const SRC_DIRECT := 900000                    # 直击来源 uid = SRC_DIRECT + 计划序号
const SRC_BURST := 910000                     # 票据来源 uid = SRC_BURST + 计划序号（逐张唯一）
const STUB_UID0 := 5000                       # 桩目标 uid = STUB_UID0 + 目标序号
const A_ORDER := [0, 2, 1, 2, 0, 3, 2, 4, 0, 1, 3, 2]   # A 组 12 张票据的目标序号
const R_N := 6                                # 真敌臂敌数：0 普通 / 1 精英 / 2 首领 / 3 带盾 / 4 免疫 / 5 普通
const R_ORDER := [0, 1, 2, 3, 4, 5, 0, 1, 2, 3, 4, 5, 0, 1, 2, 3, 4, 5]   # 真敌臂 18 张
const OFF_ARMS := 20                          # 开关关跑过的臂数（Z1）：A 3 + D 4 + E 3 + F 3 + G 3 + H 4
const EXPECTED_CASES := 51                    # 用例数守卫（Z3）

const RESULT_FIELDS := ["final_value", "is_crit", "killed", "element", "immune",
	"source_uid", "target_uid", "frame_stamp", "pos", "panel_snapshot", "mult_product",
	"local_product", "target_factor", "pool_breakdown", "feel_level", "popup_style",
	"target_tags", "merged_hits", "dispatch_enq_frame"]
const AUDIT_FIELDS := ["clamped_add", "clamped_flat", "truncated_mults", "compressed",
	"dedup_defense", "alarm", "ratio", "pool_count", "mult_product"]
# 合并事件必须等于「它所覆盖的第一张票据事件」的字段（终值/面板和/killed/张数另算）
const MERGE_FIRST_FIELDS := ["source_uid", "target_uid", "frame_stamp", "pos", "target_tags",
	"element", "is_crit", "immune", "mult_product", "local_product", "target_factor",
	"feel_level", "popup_style", "pool_breakdown", "a_clamped_add", "a_clamped_flat",
	"a_truncated_mults", "a_compressed", "a_dedup_defense", "a_pool_count", "a_mult_product"]


# 结算目标桩（Enemy 子类——票据目标硬类型 Enemy）：不记闪白/韧性/盾，只扣血并计数
class RecTarget extends Enemy:
	var trace = null                         # 单臂共用数组：逐张扣血记录
	var status_vuln: float = 0.0
	var take_n: int = 0
	var apply_n: int = 0

	func take_result(p_r: DamageResult) -> void:
		take_n += 1
		apply_damage(p_r.final_value)

	func apply_damage(p_value: float) -> bool:
		apply_n += 1
		if dead:
			return false
		hp -= maxf(p_value, 0.0)
		if hp <= 0.0:
			hp = 0.0
			dead = true
		if trace != null:
			trace.append([uid, var_to_bytes(hp), dead])
		return dead


# 落地记录间谍（SettleLanding 同款 run 口）：记 [目标 uid, 落地时血量位, 结果终值位, merged_hits]
class LandSpy extends RefCounted:
	var calls: Array = []

	func run(p_t: Node2D, p_r: DamageResult) -> void:
		calls.append([int(p_r.target_uid), var_to_bytes((p_t as Enemy).hp),
			var_to_bytes(p_r.final_value), int(p_r.merged_hits)])


# 时间闸可控管线：前 allow_n 次询问放行，之后拦停（验冲刷中途停下时合并事件仍完整入队）
class GatedPipe extends DamagePipeline:
	var allow_n: int = 0
	var asks: int = 0

	func _time_gate_allows() -> bool:
		asks += 1
		return asks <= allow_n


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _f0: int = 0                            # 入队帧号（远离 0：帧号参与幂等键）
var _default_on := true                     # 进套件时开关的值（Z2）
var _pipe: DamagePipeline = null
var _targets: Array[RecTarget] = []
var _ledger: Array = []
var _off_arms: int = 0                      # 开关关跑过的臂数
var _off_clean := true                      # 开关关各臂：两个计数器增量恒 0、merged_hits 恒 1
var _gl: GameLoop = null
var _main: Node = null
var _real: Array[Enemy] = []
var _kill_n: int = 0
var _completed := false                     # run() 走到最后一条语句才置真：入口据此判「中途脚本错误」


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
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _cnt(p_key: StringName) -> int:
	return int(DebugStats.get_counter(p_key))


func _on_damage(p_r: DamageResult) -> void:
	_ledger.append(_snap(p_r))


func _on_kill(_p_e: Node2D) -> void:
	_kill_n += 1


func _open(p_budget: int = 4096) -> void:
	DamagePipeline.settle_budget_override = p_budget
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.queue_override = -1
	DamagePipeline.burst_land_override = -1
	DamagePipeline.land_probe = false


func _restore_statics() -> void:
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.time_gate_override = int(_saved.time_gate)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.burst_land_override = int(_saved.burst_land)
	DamagePipeline.land_probe = bool(_saved.probe)
	DamagePipeline.burst_agg_on = bool(_saved.agg)
	Enemy.fullload_override = int(_saved.fullload)
	PerfGovernor.boost_override = int(_saved.boost)
	GameConfig.frame_stamp = int(_saved.frame)
	seed(int(_saved.gseed))


func _teardown() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	_pipe = null


func _mk_targets(p_specs: Array) -> void:
	_targets.clear()
	for i in p_specs.size():
		var s: Array = p_specs[i]
		var rs: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
		rs[0] = float(s[1])
		var t := RecTarget.new()
		t.uid = STUB_UID0 + i
		t.hitbox_r = 12.0
		t.hp = float(s[0])
		t.max_hp = float(s[0])
		t.resist = rs
		t.status_vuln = float(s[2])
		t.tags = int(s[3])
		t._frontal_shield = float(s[4])
		t.elem_immune = int(s[5])
		t.position = Vector2(360.0 + 40.0 * float(i % 8), 640.0 + 40.0 * float(i) / 8.0)
		tree.root.add_child(t)
		_targets.append(t)


func _snap(p_r: DamageResult) -> Dictionary:
	var out := {}
	for f in RESULT_FIELDS:
		var v: Variant = p_r.get(f)
		if v is float:
			out[f] = var_to_bytes(v)
		elif v is Array or v is Dictionary:
			out[f] = v.duplicate()
		else:
			out[f] = v
	var a := p_r.audit
	for f in AUDIT_FIELDS:
		var av: Variant = a.get(f) if a != null else null
		if av is float:
			out["a_" + f] = var_to_bytes(av)
		elif av is Array:
			out["a_" + f] = (av as Array).duplicate()
		else:
			out["a_" + f] = av
	return out


func _snap_all(p_list: Array) -> Array:
	var out: Array = []
	for r in p_list:
		out.append(_snap(r))
	return out


# 派发前清本帧派发计数：整套用例跑在同一进程帧里，否则累计过事件风暴告警线
func _drain() -> void:
	EventBus.end_frame()
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage)
	for _i in 64:
		if _pipe._resolved_queue.is_empty():
			break
		_pipe.dispatch_resolved_frame()
	EventBus.damage_resolved.disconnect(_on_damage)


# 桩目标臂。p_specs 每项 = [血量, KIN 抗性, status_vuln, tags, 正面减伤比, KIN 免疫位]；
# p_plan 每项 = ["B", 目标序号, 面板, hit_flags]（迸裂票据）或 ["D", 目标序号, 面板]
# （直击经 resolve 入队，挂 LandSpy）；p_land = 挂落地记录的计划序号；p_gap = 入队到
# 首次冲刷的间隔步数；p_allow[k] = 第 k 步冲刷前写进 GatedPipe.allow_n 的值；
# p_swap ≥ 0 = 入队后把该目标的 uid 改掉（落地时 uid 复验不过）
func _stub_arm(p_agg: bool, p_specs: Array, p_plan: Array, p_pipe: DamagePipeline = null,
		p_steps: int = 1, p_land: Array = [], p_fullload: int = 1, p_budget: int = 4096,
		p_gap: int = 0, p_allow: Array = [], p_swap: int = -1, p_boost: int = 1) -> Dictionary:
	if p_pipe == null:
		p_pipe = DamagePipeline.new()
	_pipe = p_pipe
	_pipe.set_rng_seed(SEED)
	_mk_targets(p_specs)
	var trace: Array = []
	for t in _targets:
		t.trace = trace
	var spy := LandSpy.new()
	seed(SEED)
	DamagePipeline.settle_budget_override = p_budget
	DamagePipeline.burst_agg_on = p_agg
	Enemy.fullload_override = p_fullload
	PerfGovernor.boost_override = p_boost
	var c_m0 := _cnt(&"burst_agg_merged")
	var c_t0 := _cnt(&"burst_agg_tickets")
	GameConfig.frame_stamp = _f0
	_pipe.begin_frame(_f0, true)
	for n in p_plan.size():
		var item: Array = p_plan[n]
		var t: RecTarget = _targets[int(item[1])]
		if item[0] == "B":
			var ph := _pipe.enqueue_burst(SRC_BURST + n, t, t.uid, _f0, float(item[2]), int(item[3]),
				t.position + Vector2(float(n), float(-n)))
			if n in p_land:
				_pipe.set_landing(ph, spy)
		else:
			var ctx := DamageContext.make()
			ctx.source_uid = SRC_DIRECT + n
			ctx.target = t
			ctx.target_uid = t.uid
			ctx.frame_stamp = _f0
			ctx.base_atk = float(item[2])
			ctx.crit_chance = 0.0
			ctx.element = GameConst.Element.KIN
			ctx.pos = t.position
			_pipe.set_landing(_pipe.resolve(ctx), spy)
	if p_swap >= 0:
		_targets[p_swap].uid = 990001
	var q_before: Array = []
	var landed: Array = []
	for k in p_steps:
		var f := _f0 + p_gap + k
		GameConfig.frame_stamp = f
		_pipe.begin_frame(f, true)
		if p_allow.size() > k:
			(p_pipe as GatedPipe).allow_n = int(p_allow[k])
		q_before.append(int(_pipe._resolved_queue.size()))
		_pipe.flush_queue()
		landed.append(int(_pipe.last_flush_landed()))
	var results: Array = _pipe._resolved_queue.duplicate()
	var queue := _snap_all(results)
	_drain()
	var ends: Array = []
	var takes: Array = []
	for t in _targets:
		ends.append([var_to_bytes(t.hp), t.dead, t.apply_n])
		takes.append(t.take_n)
	var keys: Array = _pipe._idempotent_cache.keys()
	keys.sort()
	var out := {
		"queue": queue,
		"results": results,
		"ledger": _ledger.duplicate(true),
		"trace": trace.duplicate(),
		"ends": ends,
		"takes": takes,
		"stats": _pipe.stats(),
		"landed": landed,
		"q_before": q_before,
		"depth": int(_pipe._q_size),
		"land_depth": int(_pipe._land_depth),
		"left": int(_pipe._resolved_queue.size()),
		"c_merged": _cnt(&"burst_agg_merged") - c_m0,
		"c_tickets": _cnt(&"burst_agg_tickets") - c_t0,
		"land": _pipe.land_stats(),
		"spy": spy.calls.duplicate(true),
		"keys": keys,
		"asks": (p_pipe as GatedPipe).asks if p_pipe is GatedPipe else 0,
	}
	if not p_agg:
		_off_arms += 1
		if int(out.c_merged) != 0 or int(out.c_tickets) != 0 or not _all_single(queue):
			_off_clean = false
	_teardown()
	return out


func _all_single(p_queue: Array) -> bool:
	for s in p_queue:
		if int(s.merged_hits) != 1:
			return false
	return true


# 合并事件（merged_hits ≥ 2）清单：[目标序号, 张数]，按队列次序；p_uids 空 = 桩目标 uid
func _merged_list(p_queue: Array, p_uids: Array = []) -> Array:
	var out: Array = []
	for s in p_queue:
		if int(s.merged_hits) < 2:
			continue
		var u := int(s.target_uid)
		out.append([p_uids.find(u) if not p_uids.is_empty() else u - STUB_UID0, int(s.merged_hits)])
	return out


# 该目标第几张扣血后死亡（0 = 没死）
func _death_at(p_trace: Array, p_uid: int) -> int:
	var n := 0
	for rec in p_trace:
		if int(rec[0]) != p_uid:
			continue
		n += 1
		if bool(rec[2]):
			return n
	return 0


# 合并事件 vs 它覆盖的逐条事件：张数、终值（按次序逐位累加）、面板和（逐位）、
# killed（各张或）、告警（任一张）、首条元数据与 audit 基本项、a_ratio 近似
func _merged_diff(p_off: Array, p_on: Dictionary) -> String:
	if p_off.is_empty():
		return "逐条路径没有可覆盖的事件"
	var first: Dictionary = p_off[0]
	var sum := 0.0
	var psum := 0.0
	var killed := false
	var alarm := false
	for s in p_off:
		sum += float(bytes_to_var(s.final_value))
		psum += float(bytes_to_var(s.panel_snapshot))
		killed = killed or bool(s.killed)
		alarm = alarm or bool(s.a_alarm)
	if int(p_on.merged_hits) != p_off.size():
		return "merged_hits %d ≠ %d" % [int(p_on.merged_hits), p_off.size()]
	if p_on.final_value != var_to_bytes(sum):
		return "final_value %s ≠ 逐条累加 %s" % [str(bytes_to_var(p_on.final_value)), str(sum)]
	if p_on.panel_snapshot != var_to_bytes(psum):
		return "panel_snapshot %s ≠ 逐条累加 %s" % [str(bytes_to_var(p_on.panel_snapshot)), str(psum)]
	if bool(p_on.killed) != killed:
		return "killed %s ≠ %s" % [str(p_on.killed), str(killed)]
	if bool(p_on.a_alarm) != alarm:
		return "a_alarm %s ≠ 逐条路径任一条告警 %s" % [str(p_on.a_alarm), str(alarm)]
	for f in MERGE_FIRST_FIELDS:
		if p_on.get(f) != first.get(f):
			return "%s %s ≠ 首条 %s" % [f, str(p_on.get(f)), str(first.get(f))]
	var r_on := float(bytes_to_var(p_on.a_ratio))
	var r0 := float(bytes_to_var(first.a_ratio))
	if not is_equal_approx(r_on, r0):
		return "a_ratio %s ≠ %s" % [str(r_on), str(r0)]
	return ""


# 一步之内的覆盖检查（开关开臂 vs 开关关臂同一步派发前的事件切片）：
# 开关开臂的每条事件，要么与开关关臂同一步的某条事件完全相同（没并入的票据，且都排在
# 合并事件之前），要么是一条合并事件——恰好覆盖开关关臂同一步、同目标、没单独出现的
# 全部票据（保持次序）；开关关臂的每条事件都必须被对应到
func _step_cover(p_off: Array, p_on: Array, p_a: int, p_b: int, p_c: int, p_d: int) -> String:
	var off_step: Array = p_off.slice(p_a, p_b)
	var on_step: Array = p_on.slice(p_c, p_d)
	var off_idx := {}
	for i in off_step.size():
		off_idx[int(off_step[i].source_uid)] = i
	var covered: Array = []
	covered.resize(off_step.size())
	covered.fill(false)
	var solo := {}
	var seen_merged := false
	for s in on_step:
		var src := int(s.source_uid)
		if not off_idx.has(src):
			return "开关开臂事件 source_uid=%d 不在开关关臂本步事件里" % src
		var i0: int = off_idx[src]
		if int(s.merged_hits) < 2:
			if int(s.merged_hits) != 1:
				return "source_uid=%d merged_hits=%d" % [src, int(s.merged_hits)]
			if seen_merged:
				return "没并入的票据（source_uid=%d）排在了合并事件之后" % src
			if s != off_step[i0]:
				return "没并入的票据（source_uid=%d）与开关关臂不相同" % src
			covered[i0] = true
			solo[src] = true
	for s in on_step:
		if int(s.merged_hits) < 2:
			continue
		var i0: int = off_idx[int(s.source_uid)]
		var u := int(s.target_uid)
		var group: Array = []
		for j in range(i0, off_step.size()):
			var o: Dictionary = off_step[j]
			if int(o.target_uid) == u and not solo.has(int(o.source_uid)):
				group.append(o)
				covered[j] = true
		var bad := _merged_diff(group, s)
		if bad != "":
			return "合并事件（首条 source_uid=%d）：%s" % [int(s.source_uid), bad]
	for i in covered.size():
		if not covered[i]:
			return "开关关臂本步第 %d 条（source_uid=%d）在开关开臂里没有对应事件" % [i,
				int(off_step[i].source_uid)]
	return ""


func _cover(p_off: Dictionary, p_on: Dictionary) -> String:
	var off: Array = p_off.queue
	var on: Array = p_on.queue
	var qb0: Array = p_off.q_before
	var qb1: Array = p_on.q_before
	if qb0.size() != qb1.size():
		return "步数 %d ≠ %d" % [qb0.size(), qb1.size()]
	for k in qb0.size():
		var b := int(qb0[k + 1]) if k + 1 < qb0.size() else off.size()
		var c := int(qb1[k + 1]) if k + 1 < qb1.size() else on.size()
		var bad := _step_cover(off, on, int(qb0[k]), b, int(qb1[k]), c)
		if bad != "":
			return "第 %d 步：%s" % [k, bad]
	return ""


func _a_specs() -> Array:
	return [[500.0, 0.25, 0.0, 0, 0.0, 0], [777.5, 0.0, 0.25, GameConst.TAG_ELITE, 0.0, 0],
		[5.0, 0.5, 0.0, 0, 0.0, 0], [1000.0, 0.1, 0.0, 0, 0.0, 0], [300.0, 0.0, 0.0, 0, 0.0, 0]]


func _a_plan() -> Array:
	var plan: Array = []
	for i in A_ORDER.size():
		plan.append(["B", A_ORDER[i], 3.0 + float(i % 7) * 0.5, GameConst.HIT_IS_AOE_SECONDARY])
	return plan


# ── A 数值与事件对拍：5 个桩目标、12 张票据一帧入队、一次冲刷；T2 血量 5 在第 3 张被打死 ──
func _a_parity() -> void:
	var plan := _a_plan()
	var g0 := _stub_arm(false, _a_specs(), plan)
	var g1 := _stub_arm(true, _a_specs(), plan)
	var q0: Array = g0.queue
	var q1: Array = g1.queue
	_check("A1 夹具有效：12 张票据入队、11 张扣血、T2 第 3 张扣血打死、其第 4 张落地弃（两臂同）",
		int(g0.stats.settle_enqueued) == 12 and int(g0.stats.settles) == 11
			and int(g0.stats.settle_flush_dead) == 1 and (g0.trace as Array).size() == 11
			and _death_at(g0.trace, STUB_UID0 + 2) == 3 and int(g1.stats.settle_enqueued) == 12
			and int(g1.stats.settles) == 11 and int(g1.stats.settle_flush_dead) == 1
			and (g1.trace as Array).size() == 11 and _death_at(g1.trace, STUB_UID0 + 2) == 3,
		"enq %d/%d settles %d/%d 落地弃 %d/%d 扣血记录 %d/%d" % [int(g0.stats.settle_enqueued),
			int(g1.stats.settle_enqueued), int(g0.stats.settles), int(g1.stats.settles),
			int(g0.stats.settle_flush_dead), int(g1.stats.settle_flush_dead),
			(g0.trace as Array).size(), (g1.trace as Array).size()])
	_check("A2 逐张扣血后血量位序列相同（uid / 血量位 / 死亡，11 张）", g0.trace == g1.trace,
		"开关关 %s" % str(g0.trace))
	_check("A3 各目标终态相同（血量位 / 死亡 / 扣血次数）", g0.ends == g1.ends,
		"开关关 %s 开关开 %s" % [str(g0.ends), str(g1.ends)])
	_check("A4 开关关：11 条事件、merged_hits 全 1、两个计数器增量 0",
		q0.size() == 11 and _all_single(q0) and int(g0.c_merged) == 0 and int(g0.c_tickets) == 0,
		"事件 %d merged %d tickets %d" % [q0.size(), int(g0.c_merged), int(g0.c_tickets)])
	_check("A5 开关开：5 条事件，张数 = 各目标票据数（T0 3 / T2 3 / T1 2 / T3 2 / T4 1），次序 = 首张票据次序",
		q1.size() == 5 and _merged_list(q1) == [[0, 3], [2, 3], [1, 2], [3, 2]]
			and int(q1[4].merged_hits) == 1 and int(q1[4].target_uid) == STUB_UID0 + 4
			and int(q1[3].target_uid) == STUB_UID0 + 3,
		"事件 %d 合并清单 %s" % [q1.size(), str(_merged_list(q1))])
	var bad := _cover(g0, g1)
	_check("A6 每条合并事件：终值 = 所覆盖票据终值按次序逐位累加、面板和逐位相同、killed = 各张或、首条元数据（来源/目标/帧/位置/tags/感受级/样式/乘区/目标因子/audit）相同",
		bad == "", bad)
	_check("A7 _stats 全键相同（settles 11 / settle_burst_fast 11 / settle_land_fresh 11 / settle_flush_dead 1）",
		g0.stats == g1.stats and int(g1.stats.settles) == 11 and int(g1.stats.settle_burst_fast) == 11
			and int(g1.stats.settle_land_fresh) == 11 and int(g1.stats.settle_flush_dead) == 1,
		"开关关 %s" % str(g0.stats))
	_check("A8 幂等缓存键集合相同（11 键；落地弃的那张不进缓存）", g0.keys == g1.keys
			and (g1.keys as Array).size() == 11 and (g0.keys as Array).size() == 11,
		"键 %d/%d" % [(g0.keys as Array).size(), (g1.keys as Array).size()])
	_check("A9 派发口全部发出、次序内容与派发前相同（11 / 5 条）、派发队与结算队清空、落地嵌套层计数归 0（两臂同）",
		g0.ledger == q0 and g1.ledger == q1 and int(g0.left) == 0 and int(g1.left) == 0
			and int(g0.depth) == 0 and int(g1.depth) == 0 and int(g0.land_depth) == 0
			and int(g1.land_depth) == 0 and g0.landed == [11] and g1.landed == [11],
		"发出 %d/%d" % [(g0.ledger as Array).size(), (g1.ledger as Array).size()])
	_check("A10 计数器 burst_agg_merged 5 / burst_agg_tickets 11（开关关 0 / 0）；take_result 调用：开关关 = 各目标扣血次数、开关开每目标 1 次",
		int(g1.c_merged) == 5 and int(g1.c_tickets) == 11 and g0.takes == [3, 2, 3, 2, 1]
			and g1.takes == [1, 1, 1, 1, 1],
		"merged %d tickets %d take %s / %s" % [int(g1.c_merged), int(g1.c_tickets),
			str(g0.takes), str(g1.takes)])
	_check("A11 合并事件 dispatch_enq_frame = 冲刷帧（与逐条路径同）",
		int(q1[0].dispatch_enq_frame) == _f0 and int(q0[0].dispatch_enq_frame) == _f0,
		"%d / %d" % [int(q1[0].dispatch_enq_frame), int(q0[0].dispatch_enq_frame)])
	DamagePipeline.land_probe = true
	var p0 := _stub_arm(false, _a_specs(), plan)
	var p1 := _stub_arm(true, _a_specs(), plan)
	DamagePipeline.land_probe = false
	var l0: Dictionary = p0.land
	var l1: Dictionary = p1.land
	_check("A12 落地探针计数相同：land_n 12 / land_core_n 11 / land_fast_n 11 / land_drop_n 1；合并路径计时键 land_apply_us 在位、land_all_us > 0",
		int(l0.get("land_n", -1)) == 12 and int(l1.get("land_n", -1)) == 12
			and int(l0.get("land_core_n", -1)) == 11 and int(l1.get("land_core_n", -1)) == 11
			and int(l0.get("land_fast_n", -1)) == 11 and int(l1.get("land_fast_n", -1)) == 11
			and int(l0.get("land_drop_n", -1)) == 1 and int(l1.get("land_drop_n", -1)) == 1
			and l1.has("land_apply_us") and int(l1.get("land_all_us", 0)) > 0
			and int(p0.land_depth) == 0 and int(p1.land_depth) == 0,
		"开关关 %s 开关开 %s" % [str(l0), str(l1)])
	if GameConfig.balance == null:
		_check("A13 告警线调到 0.5（每张票据告警）：alarms 11、合并事件 a_alarm 真、终值钳到 面板×0.5 两臂逐位同",
			false, "GameConfig.balance 为空")
		return
	var ar0: float = GameConfig.balance.r_alarm_ratio
	GameConfig.balance.r_alarm_ratio = 0.5
	var a0 := _stub_arm(false, _a_specs(), plan)
	var a1 := _stub_arm(true, _a_specs(), plan)
	GameConfig.balance.r_alarm_ratio = ar0
	_check("A13 告警线调到 0.5（每张票据告警）：alarms 11、合并事件 a_alarm 真、终值钳到 面板×0.5 两臂逐位同",
		int(a0.stats.alarms) == 11 and int(a1.stats.alarms) == 11 and bool(a1.queue[0].a_alarm)
			and bool(a1.queue[1].a_alarm) and a0.trace == a1.trace and _cover(a0, a1) == ""
			and int(a1.stats.settle_flush_dead) == 1 and int(a1.c_merged) == 5,
		"alarms %d/%d 覆盖 %s" % [int(a0.stats.alarms), int(a1.stats.alarms), _cover(a0, a1)])


# ── D 不合并的票据：首领 / 带盾兵 / KIN 免疫 / 反应样式 / 持续伤样式 / 带落地记录 / uid 复用 ──
func _d_no_merge() -> void:
	var specs := [[1000.0, 0.0, 0.0, GameConst.TAG_BOSS, 0.0, 0], [1000.0, 0.0, 0.0, 0, 0.5, 0],
		[1000.0, 0.0, 0.0, 0, 0.0, 1], [1000.0, 0.0, 0.0, 0, 0.0, 0],
		[1000.0, 0.0, 0.0, 0, 0.0, 0], [1000.0, 0.0, 0.0, GameConst.TAG_ELITE, 0.0, 0]]
	var plan: Array = []
	for n in 18:
		var flags := GameConst.HIT_IS_AOE_SECONDARY
		if n == 9:
			flags |= GameConst.HIT_IS_REACTION
		elif n == 15:
			flags |= GameConst.HIT_IS_DOT
		plan.append(["B", n % 6, 4.0 + float(n % 5) * 0.5, flags])
	var g0 := _stub_arm(false, specs, plan)
	var g1 := _stub_arm(true, specs, plan)
	var q0: Array = g0.queue
	var q1: Array = g1.queue
	var styles: Array = []
	var immune_n := 0
	var immune_ok := true
	var boss_ok := true
	for s in q0:
		if int(s.target_uid) == STUB_UID0 + 3:
			styles.append(int(s.popup_style))
		elif int(s.target_uid) == STUB_UID0 + 2:
			immune_n += 1
			immune_ok = immune_ok and bool(s.immune) and s.final_value == var_to_bytes(0.0)
		elif int(s.target_uid) == STUB_UID0:
			boss_ok = boss_ok and int(s.target_tags) == GameConst.TAG_BOSS
	_check("D1 夹具有效（开关关）：18 张全落地；KIN 免疫目标 3 条 immune 且终值 0；首领事件 target_tags 带 TAG_BOSS；反应/持续伤样式票据的 popup_style = [NORMAL, REACTION, DOT]",
		q0.size() == 18 and immune_n == 3 and immune_ok and boss_ok and styles == [
			GameConst.PopupStyle.NORMAL, GameConst.PopupStyle.REACTION, GameConst.PopupStyle.DOT],
		"事件 %d 免疫 %d styles %s" % [q0.size(), immune_n, str(styles)])
	_check("D2 开关开：T4（3 张）/ 精英 T5（3 张）/ T3 的普通样式那张（单张也走合并路径，成 1 条 merged_hits 1 的事件）共 3 条合并事件，排在逐条事件之后；首领 / 带盾兵 / KIN 免疫 / 反应样式 / 持续伤样式的 11 张票据仍逐条派发 → 14 条",
		q1.size() == 14 and _merged_list(q1) == [[4, 3], [5, 3]] and _all_single(q1.slice(0, 11))
			and int(q1[11].merged_hits) == 1 and int(q1[11].target_uid) == STUB_UID0 + 3
			and int(q1[11].popup_style) == GameConst.PopupStyle.NORMAL
			and int(g1.c_merged) == 3 and int(g1.c_tickets) == 7,
		"事件 %d 合并清单 %s merged %d tickets %d" % [q1.size(), str(_merged_list(q1)),
			int(g1.c_merged), int(g1.c_tickets)])
	var bad := _cover(g0, g1)
	_check("D3 覆盖检查通过：12 条没并入的事件与开关关臂逐字段相同（含反应/持续伤样式），2 条合并事件各自正确", bad == "", bad)
	_check("D4 逐张扣血后血量位序列、各目标终态、_stats、幂等缓存键集合相同",
		g0.trace == g1.trace and g0.ends == g1.ends and g0.stats == g1.stats and g0.keys == g1.keys, "")
	var one := [[1000.0, 0.25, 0.0, 0, 0.0, 0]]
	var l_plan := [["B", 0, 3.0, GameConst.HIT_IS_AOE_SECONDARY], ["B", 0, 4.0, GameConst.HIT_IS_AOE_SECONDARY],
		["B", 0, 5.0, GameConst.HIT_IS_AOE_SECONDARY]]
	var l0 := _stub_arm(false, one, l_plan, null, 1, [0, 1, 2])
	var l1 := _stub_arm(true, one, l_plan, null, 1, [0, 1, 2])
	_check("D5 三张票据都带落地记录：不并入——事件与开关关臂逐字段相同、落地记录各执行 1 次且读数相同（3 次）、计数器增量 0",
		l1.queue == l0.queue and l1.spy == l0.spy and (l1.spy as Array).size() == 3
			and int(l1.c_merged) == 0 and int(l1.c_tickets) == 0 and l0.stats == l1.stats,
		"事件 %d/%d 落地记录 %s" % [(l0.queue as Array).size(), (l1.queue as Array).size(), str(l1.spy)])
	var m0 := _stub_arm(false, one, l_plan, null, 1, [1])
	var m1 := _stub_arm(true, one, l_plan, null, 1, [1])
	var m_bad := _cover(m0, m1)
	_check("D6 三张票据只有第 2 张带落地记录：第 2 张单独派发且读数与开关关臂相同，第 1、3 张并入一条合并事件（merged_hits 2，排在单独那条之后）",
		(m1.queue as Array).size() == 2 and _merged_list(m1.queue) == [[0, 2]] and m_bad == ""
			and m1.spy == m0.spy and int((m1.spy as Array)[0][3]) == 1 and int(m1.c_merged) == 1
			and int(m1.c_tickets) == 2 and m0.trace == m1.trace,
		"事件 %d 合并清单 %s 覆盖 %s 落地记录 %s" % [(m1.queue as Array).size(), str(_merged_list(m1.queue)),
			m_bad, str(m1.spy)])
	var u0 := _stub_arm(false, one, l_plan, null, 1, [], 1, 4096, 0, [], 0)
	var u1 := _stub_arm(true, one, l_plan, null, 1, [], 1, 4096, 0, [], 0)
	_check("D7 入队后目标 uid 被改（落地时 uid 复验不过）：三张票据都落地弃、不派发不并入，settle_flush_reuse 3 两臂同",
		(u0.queue as Array).is_empty() and (u1.queue as Array).is_empty()
			and int(u0.stats.settle_flush_reuse) == 3 and int(u1.stats.settle_flush_reuse) == 3
			and int(u1.c_merged) == 0 and u0.stats == u1.stats,
		"reuse %d/%d" % [int(u0.stats.settle_flush_reuse), int(u1.stats.settle_flush_reuse)])


# ── E 与直击交错：直击（经 resolve 入队的完整上下文条目）夹在票据之间 ──────────────
func _e_case(p_specs: Array, p_plan: Array, p_id: int, p_desc: String, p_hits: int,
		p_landed: int) -> void:
	var g0 := _stub_arm(false, p_specs, p_plan)
	var g1 := _stub_arm(true, p_specs, p_plan)
	var tag := "E%d %s" % [p_id, p_desc]
	var q1: Array = g1.queue
	var bad := _cover(g0, g1)
	_check("%s：开关开臂 = [直击事件, 票据合并事件（merged_hits %d）]，直击事件与开关关臂逐字段相同、覆盖检查通过"
			% [tag, p_hits],
		bad == "" and q1.size() == 2 and int(q1[1].merged_hits) == p_hits
			and int(q1[1].source_uid) >= SRC_BURST and int(q1[0].source_uid) >= SRC_DIRECT
			and int(q1[0].source_uid) < SRC_BURST,
		"%s｜开关开臂合并清单 %s" % [bad, str(_merged_list(q1))])
	_check("%s：逐张扣血后血量位序列、直击落地记录（落地时血量 / 终值）、各目标终态、_stats、逐步落地数 %d 相同；计数器 merged 1 / tickets %d"
			% [tag, p_landed, p_hits],
		g0.trace == g1.trace and g0.spy == g1.spy and (g0.spy as Array).size() == 1
			and g0.ends == g1.ends and g0.stats == g1.stats and g0.landed == g1.landed
			and g0.landed == [p_landed] and int(g1.c_merged) == 1 and int(g1.c_tickets) == p_hits,
		"落地记录 %s / %s 落地数 %s / %s" % [str(g0.spy), str(g1.spy), str(g0.landed), str(g1.landed)])


func _e_direct() -> void:
	var specs := [[100.0, 0.0, 0.0, 0, 0.0, 0], [100.0, 0.0, 0.0, 0, 0.0, 0]]
	var fl := GameConst.HIT_IS_AOE_SECONDARY
	# 目标 A = 序号 0（票据目标），目标 B = 序号 1；A1…A4 = 打 A 的票据，D = 直击
	_e_case(specs, [["B", 0, 3.0, fl], ["B", 0, 4.0, fl], ["D", 1, 5.0], ["B", 0, 5.0, fl]], 1,
		"A1 A2 → 直击打 B → A3", 3, 4)
	_e_case(specs, [["B", 0, 3.0, fl], ["D", 0, 100.0], ["B", 0, 5.0, fl]], 2,
		"A1 → 直击打死 A → A3 落地弃", 1, 2)
	_e_case(specs, [["B", 0, 3.0, fl], ["B", 0, 4.0, fl], ["D", 0, 5.0], ["B", 0, 6.0, fl],
		["B", 0, 7.0, fl]], 3, "A1 A2 → 直击打 A（未打死）→ A3 A4", 4, 5)


# ── F 票据击杀后的同目标票据：票据 A（每张 5.0）与票据 B（每张 1.0）交错 ──────────────
func _f_case(p_hp: float, p_id: int, p_desc: String, p_hits: int, p_events: int, p_dead: int,
		p_tickets: int) -> void:
	var specs := [[p_hp, 0.0, 0.0, 0, 0.0, 0], [1000.0, 0.0, 0.0, 0, 0.0, 0]]
	var plan: Array = []
	for n in 6:
		plan.append(["B", n % 2, 5.0 if n % 2 == 0 else 1.0, GameConst.HIT_IS_AOE_SECONDARY])
	var g0 := _stub_arm(false, specs, plan)
	var g1 := _stub_arm(true, specs, plan)
	var tag := "F%d %s" % [p_id, p_desc]
	var q0: Array = g0.queue
	var q1: Array = g1.queue
	var a := {}
	var b := {}
	for s in q1:
		if int(s.target_uid) == STUB_UID0:
			a = s
		else:
			b = s
	var bad := _cover(g0, g1)
	_check("%s：合并事件 A merged_hits %d、killed 真、终值 = 已扣血票据逐位累加；开关关臂 %d 条、落地弃 %d、A 死于第 %d 张扣血、终态死亡（两臂同）"
			% [tag, p_hits, p_events, p_dead, p_hits],
		q1.size() == 2 and not a.is_empty() and not b.is_empty() and int(a.merged_hits) == p_hits
			and bool(a.killed) and q0.size() == p_events and int(g0.stats.settle_flush_dead) == p_dead
			and int(g1.stats.settle_flush_dead) == p_dead and _death_at(g1.trace, STUB_UID0) == p_hits
			and _death_at(g0.trace, STUB_UID0) == p_hits and bool(g1.ends[0][1]) and bad == "",
		"%s｜开关开臂合并清单 %s" % [bad, str(_merged_list(q1))])
	_check("%s：逐张扣血后血量位序列、各目标终态、_stats 相同；计数器 merged 2 / tickets %d" % [tag, p_tickets],
		g0.trace == g1.trace and g0.ends == g1.ends and g0.stats == g1.stats
			and int(g1.c_merged) == 2 and int(g1.c_tickets) == p_tickets and int(g0.c_merged) == 0,
		"merged %d tickets %d/%d" % [int(g1.c_merged), int(g1.c_tickets), p_tickets])


func _f_kill() -> void:
	_f_case(10.0, 1, "A 血量 10：第 2 张打死，第 3 张落地弃", 2, 5, 1, 5)
	_f_case(12.0, 2, "A 血量 12：第 3 张打死", 3, 6, 0, 6)
	_f_case(3.0, 3, "A 血量 3：第 1 张打死，后 2 张落地弃", 1, 4, 2, 4)


# ── G 冲刷中途停：落地帽 / 时间闸 / 过期强制额 ─────────────────────────────────────
func _g_mid_stop() -> void:
	var plan := _a_plan()
	DamagePipeline.landing_cap_override = 5
	var c0 := _stub_arm(false, _a_specs(), plan, null, 3)
	var c1 := _stub_arm(true, _a_specs(), plan, null, 3)
	DamagePipeline.landing_cap_override = -1
	var q_c1: Array = c1.queue
	_check("G1 落地帽 5 分三步落：逐步落地数 [5, 5, 1] 两臂同（第 3 步弹 2 张，T2 已死的那张落地弃）；开关开臂每步各出各的合并事件（步内同目标多张才并：首步 T0 2 / T2 2），共 9 条 vs 11 条",
		c0.landed == [5, 5, 1] and c1.landed == [5, 5, 1] and q_c1.size() == 9
			and (c0.queue as Array).size() == 11 and _merged_list(q_c1) == [[0, 2], [2, 2]]
			and c0.q_before == [0, 5, 10] and c1.q_before == [0, 3, 8],
		"落地 %s / %s 事件 %d 合并清单 %s q_before %s / %s" % [str(c0.landed), str(c1.landed),
			q_c1.size(), str(_merged_list(q_c1)), str(c0.q_before), str(c1.q_before)])
	var bad := _cover(c0, c1)
	_check("G1b 每步之内覆盖检查通过（合并事件只并本步落地的票据）；逐张扣血后血量位序列、各目标终态相同",
		bad == "" and c0.trace == c1.trace and c0.ends == c1.ends, bad)
	_check("G1c _stats 全键相同（settle_land_fresh 5 / settle_flush 6 / settle_flush_dead 1）；计数器 merged 9 / tickets 11",
		c0.stats == c1.stats and int(c1.stats.settle_land_fresh) == 5 and int(c1.stats.settle_flush) == 6
			and int(c1.stats.settle_flush_dead) == 1 and int(c1.c_merged) == 9 and int(c1.c_tickets) == 11,
		"开关关 %s" % str(c0.stats))
	DamagePipeline.time_gate_override = 1
	var t0 := _stub_arm(false, _a_specs(), plan, GatedPipe.new(), 2, [], 1, 4096, 0, [2, 100])
	var t1 := _stub_arm(true, _a_specs(), plan, GatedPipe.new(), 2, [], 1, 4096, 0, [2, 100])
	DamagePipeline.time_gate_override = 0
	var q_t1: Array = t1.queue
	_check("G2 时间闸第 3 次询问拦停：逐步落地数 [2, 9]（第 2 步弹 10 张，T2 已死的那张落地弃）、time_gate_stops 1、停下时本可落地 4094、询问 13 次，两臂同；开关开臂首步落地的 2 张各成 1 条事件",
		t0.landed == [2, 9] and t1.landed == [2, 9] and int(t0.stats.time_gate_stops) == 1
			and int(t1.stats.time_gate_stops) == 1 and int(t0.stats.time_gate_stop_entries) == 4094
			and int(t1.stats.time_gate_stop_entries) == 4094 and int(t0.asks) == 13
			and int(t1.asks) == 13 and int((t1.q_before as Array)[1]) == 2
			and _all_single(q_t1.slice(0, 2)),
		"落地 %s / %s 停 %d/%d 条目 %d/%d 询问 %d/%d" % [str(t0.landed), str(t1.landed),
			int(t0.stats.time_gate_stops), int(t1.stats.time_gate_stops),
			int(t0.stats.time_gate_stop_entries), int(t1.stats.time_gate_stop_entries),
			int(t0.asks), int(t1.asks)])
	var t_bad := _cover(t0, t1)
	_check("G2b 覆盖检查通过（停下前已扣血的 2 张都成事件入队，没丢）；逐张扣血后血量位序列、_stats 相同；开关开臂 7 条 vs 11 条，计数器 merged 7 / tickets 11",
		t_bad == "" and t0.trace == t1.trace and t0.stats == t1.stats and q_t1.size() == 7
			and int(t1.c_merged) == 7 and int(t1.c_tickets) == 11 and int(t0.c_merged) == 0,
		"%s｜合并清单 %s" % [t_bad, str(_merged_list(q_t1))])
	var s0 := _stub_arm(false, _a_specs(), plan, null, 1, [], 1, 4096, 13)
	var s1 := _stub_arm(true, _a_specs(), plan, null, 1, [], 1, 4096, 13)
	var s_bad := _cover(s0, s1)
	_check("G3 票据入队后隔 13 步（过过期窗 12）才冲刷：11 张全走过期强制额落地，settle_stale_flush 11 / settle_land_fresh 0 两臂同；覆盖检查通过、计数器 merged 5 / tickets 11",
		int(s0.stats.settle_stale_flush) == 11 and int(s1.stats.settle_stale_flush) == 11
			and int(s0.stats.settle_land_fresh) == 0 and int(s1.stats.settle_land_fresh) == 0
			and s0.stats == s1.stats and s0.trace == s1.trace and s_bad == ""
			and int(s1.c_merged) == 5 and int(s1.c_tickets) == 11 and int(s1.c_tickets) == int(s1.stats.settles),
		"%s｜stale %d/%d" % [s_bad, int(s0.stats.settle_stale_flush), int(s1.stats.settle_stale_flush)])


# ── H 满载门与两个前置条件（开关开但不满足时不合并） ───────────────────────────────
func _h_gates() -> void:
	var plan := _a_plan()
	var specs := _a_specs()
	var base := _stub_arm(false, specs, plan)
	var f0 := _stub_arm(true, specs, plan, null, 1, [], 0)
	var f1 := _stub_arm(true, specs, plan, null, 1, [], -1)
	_check("H1 满载门关（fullload_override 0 / -1）且开关开：不并入——事件与开关关臂逐字段相同、计数器增量 0",
		f0.queue == base.queue and f1.queue == base.queue and (f0.queue as Array).size() == 11
			and int(f0.c_merged) == 0 and int(f0.c_tickets) == 0 and int(f1.c_merged) == 0
			and int(f1.c_tickets) == 0 and f0.stats == base.stats and f1.stats == base.stats,
		"merged %d/%d" % [int(f0.c_merged), int(f1.c_merged)])
	DamagePipeline.burst_land_override = 0
	var b0 := _stub_arm(false, specs, plan)
	var b1 := _stub_arm(true, specs, plan)
	DamagePipeline.burst_land_override = -1
	_check("H2 票据走通用落地路径（burst_land_override 0）且开关开：不并入——事件与开关关臂逐字段相同、settle_burst_fast 0、计数器增量 0",
		b1.queue == b0.queue and (b1.queue as Array).size() == 11 and int(b1.c_merged) == 0
			and int(b1.c_tickets) == 0 and int(b1.stats.settle_burst_fast) == 0
			and int(b0.stats.settle_burst_fast) == 0 and b1.stats == b0.stats,
		"merged %d fast %d" % [int(b1.c_merged), int(b1.stats.settle_burst_fast)])
	var q0 := _stub_arm(false, specs, plan, null, 1, [], 1, -2)
	var q1 := _stub_arm(true, specs, plan, null, 1, [], 1, -2)
	_check("H3 结算队列关态（settle_budget_override -2，票据当步直结）且开关开：不并入——事件与开关关臂逐字段相同（11 条）、冲刷落地 0、计数器增量 0",
		q1.queue == q0.queue and (q1.queue as Array).size() == 11 and q1.landed == [0]
			and int(q1.c_merged) == 0 and int(q1.c_tickets) == 0 and q1.stats == q0.stats,
		"事件 %d/%d 落地 %s" % [(q0.queue as Array).size(), (q1.queue as Array).size(), str(q1.landed)])
	var n0 := _stub_arm(false, specs, plan, null, 1, [], 1, 4096, 0, [], -1, 0)
	var n1 := _stub_arm(true, specs, plan, null, 1, [], 1, 4096, 0, [], -1, 0)
	_check("H4 保帧关（PerfGovernor.boost_override 0）且开关开、票据走专用落地路径：不并入——事件与开关关臂逐字段相同、计数器增量 0、统计相同",
		n1.queue == n0.queue and (n1.queue as Array).size() == 11 and int(n1.c_merged) == 0
			and int(n1.c_tickets) == 0 and n1.stats == n0.stats and int(n1.stats.settle_burst_fast) > 0,
		"merged %d/%d fast %d" % [int(n1.c_merged), int(n0.c_merged), int(n1.stats.settle_burst_fast)])


# ── R 真敌臂：池怪含 KIN 抗性 / 精英（第 2 张票据打死 → 归池）/ 首领 / 带盾兵 / KIN 免疫 ──
func _boot_scene() -> void:
	_main = load(MAIN_SCENE).instantiate()
	tree.root.add_child(_main)
	await tree.process_frame
	await tree.process_frame
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)


func _spawn_real(p_i: int) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	var d := EnemyData.new()
	d.id = StringName("E_R302_M3S1_%d" % p_i)
	d.display_name = "R302 M3-S1 夹具"
	d.hp_base = 1.0e9
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.25, 0.0, 0.5, 0.0]          # KIN 25% 抗性——票据恒 KIN，走抗性读取
	match p_i:
		1:
			d.hp_base = 9.5                    # 精英：第 2 张票据（4.5 + 5.0）打死 → 归池清 tags
			d.resist = [0.0, 0.0, 0.0, 0.0]
			d.tags = GameConst.TAG_ELITE
		2:
			d.tags = GameConst.TAG_BOSS
		3:
			d.special["frontal_shield"] = 0.5
		4:
			d.elem_immune = 1                 # 位 0 = KIN——免疫分支（伤害归零 + IMMUNE 表现）
	e.spawn(d, 1, 0)
	e.position = Vector2(360.0 + 40.0 * float(p_i), 640.0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	return e


func _release_reals() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for e in _real:
		if is_instance_valid(e) and not e.dead:
			pool.release(e)
	_real.clear()


func _real_arm(p_agg: bool) -> Dictionary:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_kill_n = 0
	seed(SEED)
	DamagePipeline.burst_agg_on = p_agg
	Enemy.fullload_override = 1
	PerfGovernor.boost_override = 1
	var c_m0 := _cnt(&"burst_agg_merged")
	var c_t0 := _cnt(&"burst_agg_tickets")
	EventBus.enemy_killed.connect(_on_kill)
	for i in R_N:
		_real.append(_spawn_real(i))
	var uids: Array = []
	for e in _real:
		uids.append(e.uid)
	_pipe.begin_frame(_f0, true)
	for n in R_ORDER.size():
		var tgt: Enemy = _real[int(R_ORDER[n])]
		_pipe.enqueue_burst(SRC_BURST + n, tgt, tgt.uid, _f0, 4.0 + float(n % 5) * 0.5,
			GameConst.HIT_IS_AOE_SECONDARY, tgt.position)
	_pipe.flush_queue()
	var landed := int(_pipe.last_flush_landed())
	var results: Array = _pipe._resolved_queue.duplicate()
	var queue := _snap_all(results)
	var ends: Array = []
	var tags_after: Array = []
	for e in _real:
		ends.append([e.dead, var_to_bytes(e.hp), int(e.tags), var_to_bytes(e.poise),
			var_to_bytes(e._flash_left), var_to_bytes(e._wobble_left), var_to_bytes(e._hit_jolt_left),
			var_to_bytes(e._hit_jolt_dir)])
		tags_after.append(int(e.tags))
	EventBus.enemy_killed.disconnect(_on_kill)
	_drain()
	var out := {
		"queue": queue,
		"results": results,
		"ledger": _ledger.duplicate(true),
		"ends": ends,
		"stats": _pipe.stats(),
		"landed": landed,
		"q_before": [0],
		"land_depth": int(_pipe._land_depth),
		"kills": _kill_n,
		"uids": uids,
		"tags_after": tags_after,
		"c_merged": _cnt(&"burst_agg_merged") - c_m0,
		"c_tickets": _cnt(&"burst_agg_tickets") - c_t0,
	}
	_release_reals()
	_pipe = null
	return out


func _r_real() -> void:
	# 敌人 uid 由全局计数器分配：两臂之间复原，否则结果里的 target_uid 对不上
	var uid0: int = GameConst._uid_counter
	var r0 := _real_arm(false)
	GameConst._uid_counter = uid0
	var r1 := _real_arm(true)
	var q0: Array = r0.queue
	var q1: Array = r1.queue
	var uids: Array = r0.uids
	var immune_n := 0
	for s in q0:
		if bool(s.immune):
			immune_n += 1
	_check("R1 夹具有效（开关关）：18 张票据落地 17 张、精英第 2 张打死（enemy_killed 1 次）、其第 3 张落地弃；KIN 免疫敌 3 条 immune",
		int(r0.landed) == 17 and q0.size() == 17 and int(r0.kills) == 1
			and int(r0.stats.settle_flush_dead) == 1 and immune_n == 3 and uids.size() == 6
			and r0.uids == r1.uids,
		"落地 %d 事件 %d 击杀 %d 落地弃 %d 免疫 %d" % [int(r0.landed), q0.size(), int(r0.kills),
			int(r0.stats.settle_flush_dead), immune_n])
	_check("R2 开关开：12 条 = 没并入的 9 条（首领 3 / 带盾兵 3 / KIN 免疫 3）+ 合并 3 条（普通 3 张 / 精英 2 张 / 普通 3 张），次序 = 首张票据次序",
		q1.size() == 12 and _merged_list(q1, uids) == [[0, 3], [1, 2], [5, 3]]
			and _all_single(q1.slice(0, 9)),
		"事件 %d 合并清单 %s" % [q1.size(), str(_merged_list(q1, uids))])
	var bad := _cover(r0, r1)
	_check("R3 覆盖检查通过；各敌终态相同（死亡 / 血量位 / tags / 韧性位 / 闪白·抖动·受击位移计时与方向位）、_stats、击杀数相同；落地嵌套层计数归 0（两臂同）",
		bad == "" and r0.ends == r1.ends and r0.stats == r1.stats and r0.kills == r1.kills
			and int(r0.land_depth) == 0 and int(r1.land_depth) == 0,
		"%s｜终态 %s / %s" % [bad, str(r0.ends), str(r1.ends)])
	var v_on := {}
	var v_off: Array = []
	for s in q1:
		if int(s.target_uid) == int(uids[1]):
			v_on = s
	for s in q0:
		if int(s.target_uid) == int(uids[1]):
			v_off.append(s)
	var v_tags_ok := true
	for s in v_off:
		v_tags_ok = v_tags_ok and int(s.target_tags) == GameConst.TAG_ELITE
	_check("R4 被打死的精英：合并事件 merged_hits 2、killed 真、target_tags = TAG_ELITE（与逐条路径各条相同）；收尾时该敌已归池、对象上 tags 已清 0——tags 取自第一张票据扣血前",
		not v_on.is_empty() and int(v_on.merged_hits) == 2 and bool(v_on.killed)
			and int(v_on.target_tags) == GameConst.TAG_ELITE and v_off.size() == 2 and v_tags_ok
			and bool(v_off[1].killed) and int(r1.tags_after[1]) == 0
			and int(r0.tags_after[1]) == 0 and bool(r1.ends[1][0]) and bool(r0.ends[1][0]),
		"合并事件 tags %s 逐条 %d 条 tags_ok %s 归池后 tags %d" % [str(v_on.get("target_tags")),
			v_off.size(), str(v_tags_ok), int(r1.tags_after[1])])
	_check("R5 计数器 burst_agg_merged 3 / burst_agg_tickets 8（开关关 0 / 0）；派发口全部发出且内容次序相同",
		int(r1.c_merged) == 3 and int(r1.c_tickets) == 8 and int(r0.c_merged) == 0
			and int(r0.c_tickets) == 0 and r0.ledger == q0 and r1.ledger == q1,
		"merged %d tickets %d" % [int(r1.c_merged), int(r1.c_tickets)])
	var pm: PopupManager = _gl.popup_manager
	var sv := [pm._agg_window_value, pm._agg_window_hits, pm._agg_window_start_ms,
		pm._numbers_on_cache, PerfGovernor.boost_override]
	var ev_m: DamageResult = null
	var ev_s: DamageResult = null
	for r in r1.results:
		if r.target_uid == int(uids[0]):
			ev_m = r
	for r in r0.results:
		if r.target_uid == int(uids[2]):
			ev_s = r
			break
	pm._agg_window_value = 0.0
	pm._agg_window_hits = 0
	pm._agg_window_start_ms = -1
	pm._numbers_on_cache = true
	PerfGovernor.boost_override = 1
	if ev_m != null and ev_s != null:
		pm.on_damage_resolved(ev_m)
		pm.on_damage_resolved(ev_s)
	var hits := int(pm._agg_window_hits)
	var val := float(pm._agg_window_value)
	pm._agg_window_value = float(sv[0])
	pm._agg_window_hits = int(sv[1])
	pm._agg_window_start_ms = int(sv[2])
	pm._numbers_on_cache = bool(sv[3])
	PerfGovernor.boost_override = int(sv[4])
	_check("R6 保帧（boost）下 PopupManager 秒窗命中数：一条 merged_hits 3 的合并事件 + 一条普通事件 → 命中数 4、秒窗值 = 两条终值之和",
		ev_m != null and ev_s != null and int(ev_m.merged_hits) == 3 and hits == 4
			and is_equal_approx(val, ev_m.final_value + ev_s.final_value if ev_m != null and ev_s != null else 0.0),
		"hits %d val %s" % [hits, str(val)])


func _z_guards() -> void:
	_check("Z1 开关关的各臂（%d 臂）：burst_agg_merged / burst_agg_tickets 增量恒 0、事件 merged_hits 恒 1" % _off_arms,
		_off_clean and _off_arms == OFF_ARMS, "arms=%d clean=%s" % [_off_arms, str(_off_clean)])
	_check("Z2 开关缺省关（进套件时 burst_agg_on 为假）、DamageResult 新建 merged_hits 缺省 1",
		not _default_on and DamageResult.new().merged_hits == 1, "")
	_check("Z3 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
			% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override,
		"time_gate": DamagePipeline.time_gate_override,
		"cap": DamagePipeline.landing_cap_override,
		"qov": DamagePipeline.queue_override,
		"stale": DamagePipeline.stale_force_cap,
		"burst_land": DamagePipeline.burst_land_override,
		"probe": DamagePipeline.land_probe,
		"agg": DamagePipeline.burst_agg_on,
		"fullload": Enemy.fullload_override,
		"boost": PerfGovernor.boost_override,
		"frame": GameConfig.frame_stamp,
		"gseed": randi()}
	_default_on = DamagePipeline.burst_agg_on
	_f0 = int(_saved.frame) + 100
	PerfGovernor.set_process(false)
	_open()
	print("── A 数值与事件对拍 ──")
	_a_parity()
	print("── D 不合并的票据 ──")
	_d_no_merge()
	print("── E 与直击交错 ──")
	_e_direct()
	print("── F 票据击杀后的同目标票据 ──")
	_f_kill()
	print("── G 冲刷中途停 ──")
	_g_mid_stop()
	print("── H 满载门与两个前置条件 ──")
	_h_gates()
	_restore_statics()
	print("── R 真敌臂 + PopupManager 秒窗命中数 ──")
	_open()
	await _boot_scene()
	_r_real()
	_gl.state = GameConst.GameStatus.MENU
	_release_reals()
	_main.queue_free()
	await tree.process_frame
	_restore_statics()
	print("── Z 守卫 ──")
	_z_guards()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_completed = true
