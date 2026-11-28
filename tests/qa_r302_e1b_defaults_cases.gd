# tests/qa_r302_e1b_defaults_cases.gd —— R302 M2-E1(b) 用例体（入口运行时加载）。
# 夹具：真 DamagePipeline + StubTarget（qa_r302_b1_burstland 先例）；开态走 settle_budget_override
# 大值 + time_gate_override=0（headless 确定性）。O 组放最前：进程内峰值计数器从 0 起算。
extends RefCounted

const SEED := 20261128
const DIAG_KEYS := ["queue_on", "time_gate_on", "N", "stale_cap", "deadline_us", "stale_frames",
	"depth", "queue_peak", "delay_peak", "flush_us",
	"arc_enq", "arc_land", "proj_enq", "proj_land", "burst_enq", "burst_land",
	"rxn_enq", "rxn_land", "field_enq", "field_land", "other_enq", "other_land"]


# 结算目标桩（Enemy 子类——DamageContext.target 硬类型）；take_result 只扣血。
class StubTarget extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _pipe: DamagePipeline = null
var _targets: Array = []
var _ledger: Array = []
var _completed := false                 # run() 走到最后一条语句才置真：入口据此判「中途脚本错误」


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


func _stat(p_key: String) -> int:
	return int(_pipe._stats.get(p_key, 0))


func _counter(p_key: StringName) -> int:
	return DebugStats.get_counter(p_key)


func _on_damage(_p_r: DamageResult) -> void:
	_ledger.append(1)


func _mk_targets(p_n: int) -> void:
	_targets.clear()
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = 5100 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = Vector2(360.0 + 30.0 * float(i % 10), 640.0 + 30.0 * float(i) / 10.0)
		tree.root.add_child(t)
		_targets.append(t)


func _teardown() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	_pipe = null


func _new_pipe(p_n_targets: int) -> void:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_targets(p_n_targets)


func _enq_ctx(p_source: int, p_target: Enemy, p_frame: int, p_atk: float) -> void:
	# 经 resolve 入队一条完整上下文的条目（暴击率 0：不消费管线流）
	var ctx := DamageContext.make()
	ctx.source_uid = p_source
	ctx.target = p_target
	ctx.target_uid = p_target.uid
	ctx.frame_stamp = p_frame
	ctx.base_atk = p_atk
	ctx.crit_chance = 0.0
	ctx.pos = p_target.position
	_pipe.resolve(ctx)


func _open_no_landing() -> void:
	# 开态、时间闸关、当步不落地（过期强制落地帽也关）——只看入队与维护
	DamagePipeline.settle_budget_override = 4096
	DamagePipeline.queue_override = 1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = 0
	DamagePipeline.stale_force_cap = 0
	DamagePipeline.pending_hard_cap_override = -1


# ── O 观测读口：累队峰 / 累延峰 / 单次冲刷最大等待 / 来源累计 ────────────────
func _o_read_ports() -> void:
	print("── O 观测读口（累队峰 / 累延峰 / 单次冲刷最大等待 / 来源累计） ──")
	_new_pipe(16)
	_open_no_landing()
	var f := int(_saved.frame) + 11
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	for i in 50:
		_enq_ctx(910000 + i, _targets[i % _targets.size()], f, 1.0)
	_pipe.end_frame()
	_check("O1 end_frame 把步末队深落成 damage.queue_peak_run（50 条入队未落 → 计数器 50）",
		_counter(&"damage.queue_peak_run") == 50 and int(_pipe._queue_peak_run) == 50,
		"counter=%d run=%d" % [_counter(&"damage.queue_peak_run"), int(_pipe._queue_peak_run)])
	_pipe.begin_frame(f + 1, true)
	for i in 30:
		_enq_ctx(911000 + i, _targets[i % _targets.size()], f + 1, 1.0)
	_pipe.end_frame()
	_check("O2 队峰只增不减：再入 30 条（队深 80）→ 计数器 80",
		_counter(&"damage.queue_peak_run") == 80 and int(_pipe._queue_peak_run) == 80,
		"counter=%d run=%d" % [_counter(&"damage.queue_peak_run"), int(_pipe._queue_peak_run)])
	_check("O3 延峰此时仍为 0（没有跨步落地的条目）",
		_counter(&"damage.delay_peak_run") == 0 and int(_pipe._delay_peak_flush) == 0, "")
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.landing_cap_override = 80
	_pipe.begin_frame(f + 5, true)
	_pipe.flush_queue()
	_check("O4 跨步落地：单次冲刷最大等待 _delay_peak_flush == 5（入队帧 f 的条目在 f+5 落地）",
		_pipe.queue_depth() == 0 and _pipe.last_flush_landed() == 80 and int(_pipe._delay_peak_flush) == 5,
		"depth=%d landed=%d flush=%d" % [_pipe.queue_depth(), _pipe.last_flush_landed(),
		int(_pipe._delay_peak_flush)])
	_pipe.end_frame()
	_check("O5 end_frame 把落地等待峰值落成 damage.delay_peak_run（5）",
		_counter(&"damage.delay_peak_run") == 5 and int(_pipe._delay_peak_run) == 5,
		"counter=%d run=%d" % [_counter(&"damage.delay_peak_run"), int(_pipe._delay_peak_run)])
	_pipe.flush_queue()
	_check("O6 空队冲刷（早退）把 _delay_peak_flush 清零——逐步导出不会把上一步的等待记到这一步",
		int(_pipe._delay_peak_flush) == 0, "flush=%d" % int(_pipe._delay_peak_flush))
	# 来源累计（进程内累计不清零：窗口读数以上一次 diag_window 拉取为基，累计读口以本段起点为基）
	_open_no_landing()
	_pipe.diag_window()
	var o0 := int(_pipe._src_enq_total[DamagePipeline.SOURCE_OTHER])
	_pipe.begin_frame(f + 6, true)
	for i in 7:
		var t: Enemy = _targets[i]
		_pipe.enqueue_burst(920000 + i, t, t.uid, f + 6, 2.0, 0, t.position)
	for i in 3:
		_enq_ctx(921000 + i, _targets[i], f + 6, 1.0)
	_check("O7 来源入队累计 _src_enq_total：迸裂 +7、其他 +3（本段之前入队的其他来源条目仍在累计里）",
		int(_pipe._src_enq_total[DamagePipeline.SOURCE_BURST]) == 7
		and int(_pipe._src_enq_total[DamagePipeline.SOURCE_OTHER]) == o0 + 3,
		"burst=%d other=%d（本段起点 %d）" % [int(_pipe._src_enq_total[DamagePipeline.SOURCE_BURST]),
		int(_pipe._src_enq_total[DamagePipeline.SOURCE_OTHER]), o0])
	DamagePipeline.landing_cap_override = 10
	_pipe.flush_queue()
	_check("O8 来源落地累计 _src_land_total：迸裂 +7、其他 +3",
		_pipe.last_flush_landed() == 10
		and int(_pipe._src_land_total[DamagePipeline.SOURCE_BURST]) == 7
		and int(_pipe._src_land_total[DamagePipeline.SOURCE_OTHER]) == o0 + 3,
		"landed=%d burst=%d other=%d（本段起点 %d）" % [_pipe.last_flush_landed(),
		int(_pipe._src_land_total[DamagePipeline.SOURCE_BURST]),
		int(_pipe._src_land_total[DamagePipeline.SOURCE_OTHER]), o0])
	var w1: Dictionary = _pipe.diag_window()
	_check("O9 diag_window 返回值不变：键序冻结、本窗 迸裂入 7 / 迸裂落 7 / 其他入 3",
		w1.keys() == DIAG_KEYS and int(w1.burst_enq) == 7 and int(w1.burst_land) == 7
		and int(w1.other_enq) == 3,
		"keys=%d be=%d bl=%d oe=%d" % [w1.size(), int(w1.burst_enq), int(w1.burst_land),
		int(w1.other_enq)])
	var w2: Dictionary = _pipe.diag_window()
	_check("O10 第二次拉取：窗口读数归零、累计读口保持不变",
		int(w2.burst_enq) == 0 and int(w2.burst_land) == 0 and int(w2.other_enq) == 0
		and int(_pipe._src_enq_total[DamagePipeline.SOURCE_BURST]) == 7
		and int(_pipe._src_land_total[DamagePipeline.SOURCE_BURST]) == 7
		and int(_pipe._src_enq_total[DamagePipeline.SOURCE_OTHER]) == o0 + 3, "")
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	_teardown()


# ── E 常量表 ───────────────────────────────────────────────────────────────
func _e_consts() -> void:
	print("── E 常量表 ──")
	_check("E1 落地帽三档 ×2：60Hz 96/192、30Hz 192/384、90Hz 64/128",
		DamagePipeline.SETTLE_BUDGET_T1 == 96 and DamagePipeline.SETTLE_BUDGET_T2 == 192
		and DamagePipeline.SETTLE_BUDGET_T1_30HZ == 192 and DamagePipeline.SETTLE_BUDGET_T2_30HZ == 384
		and DamagePipeline.SETTLE_BUDGET_T1_90HZ == 64 and DamagePipeline.SETTLE_BUDGET_T2_90HZ == 128,
		"%d/%d %d/%d %d/%d" % [DamagePipeline.SETTLE_BUDGET_T1, DamagePipeline.SETTLE_BUDGET_T2,
		DamagePipeline.SETTLE_BUDGET_T1_30HZ, DamagePipeline.SETTLE_BUDGET_T2_30HZ,
		DamagePipeline.SETTLE_BUDGET_T1_90HZ, DamagePipeline.SETTLE_BUDGET_T2_90HZ])
	_check("E2 过期窗不变：60Hz 12、30Hz 6、90Hz 18",
		DamagePipeline.SETTLE_STALE_FRAME == 12 and DamagePipeline.SETTLE_STALE_FRAME_30HZ == 6
		and DamagePipeline.SETTLE_STALE_FRAME_90HZ == 18, "")
	_check("E3 过期强制落地帽三档：60Hz 96、30Hz 192、90Hz 64",
		DamagePipeline.SETTLE_STALE_FORCE_CAP == 96 and DamagePipeline.SETTLE_STALE_FORCE_CAP_30HZ == 192
		and DamagePipeline.SETTLE_STALE_FORCE_CAP_90HZ == 64, "")
	_check("E4 硬上限 4096、池上限 256（与硬上限脱钩）",
		DamagePipeline.SETTLE_PENDING_HARD_CAP == 4096 and DamagePipeline.CTX_POOL_CAP == 256, "")
	_check("E5 每秒总量守恒：tier1 / tier2 落地帽与过期强制落地帽在三档下每秒条数相同",
		DamagePipeline.SETTLE_BUDGET_T1 * 60 == DamagePipeline.SETTLE_BUDGET_T1_30HZ * 30
		and DamagePipeline.SETTLE_BUDGET_T1 * 60 == DamagePipeline.SETTLE_BUDGET_T1_90HZ * 90
		and DamagePipeline.SETTLE_BUDGET_T2 * 60 == DamagePipeline.SETTLE_BUDGET_T2_30HZ * 30
		and DamagePipeline.SETTLE_BUDGET_T2 * 60 == DamagePipeline.SETTLE_BUDGET_T2_90HZ * 90
		and DamagePipeline.SETTLE_STALE_FORCE_CAP * 60 == DamagePipeline.SETTLE_STALE_FORCE_CAP_30HZ * 30
		and DamagePipeline.SETTLE_STALE_FORCE_CAP * 60 == DamagePipeline.SETTLE_STALE_FORCE_CAP_90HZ * 90, "")


# ── S 过期强制落地帽选择器 ──────────────────────────────────────────────────
func _s_stale_force_selector() -> void:
	print("── S 过期强制落地帽：缺省取落地帽与档位表值的较小者 ──")
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.settle_budget_override = -3
	PerfGovernor.mode_override = 0
	PerfGovernor.tier_override = 2
	GameLoop.SIM_30HZ_ENABLED = true      # -3 哨兵只在开关开时生效（r233 同款夹具）
	GameLoop.sim30_override = -1
	var c60 := DamagePipeline.stale_force_cap_now()
	var l60 := DamagePipeline.landing_cap_now()
	GameLoop.sim30_override = -3
	var c30 := DamagePipeline.stale_force_cap_now()
	var l30 := DamagePipeline.landing_cap_now()
	GameLoop.sim30_override = -4
	var c90 := DamagePipeline.stale_force_cap_now()
	var l90 := DamagePipeline.landing_cap_now()
	GameLoop.sim30_override = -1
	_check("S1 无注入三档 96/192/64（落地帽 192/384/128 高于表值，取表值）",
		c60 == 96 and c30 == 192 and c90 == 64 and l60 == 192 and l30 == 384 and l90 == 128,
		"过期强制帽 %d/%d/%d 落地帽 %d/%d/%d" % [c60, c30, c90, l60, l30, l90])
	DamagePipeline.landing_cap_override = 8
	_check("S2 落地帽注入 8（六臂 md5 的注入档）→ 过期强制落地帽 8（与改前相同）",
		DamagePipeline.stale_force_cap_now() == 8, "")
	DamagePipeline.landing_cap_override = 0
	_check("S3 落地帽注入 0 → 保底 1（过期条目必须能落地）", DamagePipeline.stale_force_cap_now() == 1, "")
	DamagePipeline.landing_cap_override = 400
	_check("S4 落地帽注入 400（高于表值）→ 取表值 96", DamagePipeline.stale_force_cap_now() == 96, "")
	DamagePipeline.stale_force_cap = 300
	_check("S5 stale_force_cap 注入 300 → 直接覆盖 300", DamagePipeline.stale_force_cap_now() == 300, "")
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.settle_budget_override = 4096
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	GameLoop.SIM_30HZ_ENABLED = bool(_saved.sim30en)


# ── H 硬上限与池上限 ────────────────────────────────────────────────────────
func _h_caps() -> void:
	print("── H 硬上限与池上限 ──")
	_pipe = DamagePipeline.new()
	_check("H1 _pending_hard_cap_now 默认 4096", _pipe._pending_hard_cap_now() == 4096, "")
	DamagePipeline.pending_hard_cap_override = 2048
	_check("H2 pending_hard_cap_override=2048 仍可覆盖", _pipe._pending_hard_cap_now() == 2048, "")
	DamagePipeline.pending_hard_cap_override = -1
	_pipe = null
	_new_pipe(16)
	_open_no_landing()
	DamagePipeline.pending_hard_cap_override = 4096
	var f := int(_saved.frame) + 21
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	for i in 600:
		_enq_ctx(930000 + i, _targets[i % _targets.size()], f, 1.0)
	DamagePipeline.landing_cap_override = 600
	_pipe.flush_queue()
	_check("H3 硬上限 4096 时 ctx 池还池上限仍是 256（600 条拷入 ctx 的条目落地后 _ctx_pool.size() == 256）",
		_pipe.last_flush_landed() == 600 and _pipe._ctx_pool.size() == 256,
		"landed=%d pool=%d" % [_pipe.last_flush_landed(), _pipe._ctx_pool.size()])
	DamagePipeline.pending_hard_cap_override = -1
	DamagePipeline.landing_cap_override = -1
	_teardown()


# ── M 硬上限维护：只裁滞留条目，当步条目不裁 ─────────────────────────────────
func _m_maintenance() -> void:
	print("── M 硬上限维护：只裁滞留条目，当步条目不裁 ──")
	var f := int(_saved.frame) + 31
	GameConfig.frame_stamp = f
	_new_pipe(16)
	_open_no_landing()
	_pipe.begin_frame(f, true)
	for i in 4097:
		_enq_ctx(940000 + i, _targets[i % _targets.size()], f - 5, 1.0)
	_pipe.flush_queue()
	_check("M1 4097 条滞留条目（入队帧早 5 步）→ 丢最老 1 条、队深 4096、settle_overload_drop == 1",
		_stat("settle_overload_drop") == 1 and _pipe.queue_depth() == 4096,
		"drop=%d depth=%d" % [_stat("settle_overload_drop"), _pipe.queue_depth()])
	_pipe.reset_run_queue()
	_check("M1b 跨局清空后队空、过载丢弃计数不再变化",
		_pipe.queue_depth() == 0 and _stat("settle_overload_drop") == 1, "")
	_teardown()
	_new_pipe(16)
	_open_no_landing()
	_pipe.begin_frame(f, true)
	for i in 10:
		_enq_ctx(950000 + i, _targets[i], f - 5, 1.0)
	for i in 5000:
		_enq_ctx(960000 + i, _targets[i % _targets.size()], f, 1.0)
	_pipe.flush_queue()
	_check("M2 混合：10 条滞留 + 5000 条当步 → 只丢 10 条滞留条目，当步条目一条不裁",
		_stat("settle_overload_drop") == 10 and _pipe.queue_depth() == 5000,
		"drop=%d depth=%d" % [_stat("settle_overload_drop"), _pipe.queue_depth()])
	_pipe.end_frame()
	_check("M3 end_frame 再维护一次：队首已是当步条目，仍只丢那 10 条",
		_stat("settle_overload_drop") == 10 and _pipe.queue_depth() == 5000, "")
	_pipe.reset_run_queue()
	_teardown()


# ── D 开态派发帽 = 落地帽 + 过期强制落地帽 + 表值 ────────────────────────────
func _d_dispatch_cap() -> void:
	print("── D 开态派发帽 = 落地帽 + 过期强制落地帽 + 表值 ──")
	var def0 := _counter(&"dispatch_deferred")
	_new_pipe(16)
	DamagePipeline.settle_budget_override = 4096
	DamagePipeline.queue_override = 1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = 128
	DamagePipeline.stale_force_cap = 128
	DamagePipeline.pending_hard_cap_override = -1
	var f := int(_saved.frame) + 41
	_pipe.begin_frame(f, true)
	for i in 128:
		_enq_ctx(970000 + i, _targets[i % _targets.size()], f, 1.0)
	var f2 := f + DamagePipeline.settle_stale_frame_now() + 1
	_pipe.begin_frame(f2, true)
	for i in 128:
		_enq_ctx(971000 + i, _targets[(i + 5) % _targets.size()], f2, 1.0)
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage)
	_pipe.flush_queue()
	var landed := _pipe.last_flush_landed()
	_pipe.dispatch_resolved_frame()
	var emitted := _ledger.size()
	EventBus.damage_resolved.disconnect(_on_damage)
	_check("D1 混合队列一步落 256 条（128 过期强制落地 + 128 未过期）",
		landed == 256 and _stat("settle_stale_flush") == 128 and _stat("settle_land_fresh") == 128,
		"landed=%d stale=%d fresh=%d" % [landed, _stat("settle_stale_flush"),
		_stat("settle_land_fresh")])
	_check("D2 一次派发全部 256 条发出、派发队清空、dispatch_deferred 不增",
		emitted == 256 and _pipe._resolved_queue.is_empty()
		and _counter(&"dispatch_deferred") == def0,
		"emitted=%d left=%d def+%d" % [emitted, _pipe._resolved_queue.size(),
		_counter(&"dispatch_deferred") - def0])
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	_teardown()


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override,
		"time_gate": DamagePipeline.time_gate_override,
		"cap": DamagePipeline.landing_cap_override,
		"qov": DamagePipeline.queue_override,
		"stale": DamagePipeline.stale_force_cap,
		"hard": DamagePipeline.pending_hard_cap_override,
		"sim30": GameLoop.sim30_override,
		"sim30en": GameLoop.SIM_30HZ_ENABLED,
		"mode": PerfGovernor.mode_override,
		"tier": PerfGovernor.tier_override,
		"frame": GameConfig.frame_stamp,
		"gseed": randi()}
	PerfGovernor.set_process(false)
	_o_read_ports()
	_e_consts()
	_s_stale_force_selector()
	_h_caps()
	_m_maintenance()
	_d_dispatch_cap()
	_restore_statics()
	_check("Z9 用例数守卫：实际执行 %d 条 = 清单 30 条（中途脚本错误会让条数变少）"
			% (_pass + _fail + 1), _pass + _fail + 1 == 30, "executed=%d" % (_pass + _fail + 1))
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_completed = true


func _restore_statics() -> void:
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.time_gate_override = int(_saved.time_gate)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.pending_hard_cap_override = int(_saved.hard)
	GameLoop.sim30_override = int(_saved.sim30)
	GameLoop.SIM_30HZ_ENABLED = bool(_saved.sim30en)
	PerfGovernor.mode_override = int(_saved.mode)
	PerfGovernor.tier_override = int(_saved.tier)
	GameConfig.frame_stamp = int(_saved.frame)
	seed(int(_saved.gseed))
