# tests/qa_r302_qa2_closed_cases.gd —— R302 QA-2 用例体（入口运行时加载）。
# T4：诊断行尾「队深」= 采样时刻 pipeline.queue_depth()；T7：行尾累计段与 DebugStats 累计计数器逐键相等。
# 只补 qa_r302_e2_diag 没钉住的键（累冲/累弃/累直结/累闸停/累超载/累派顺/累派弃/累队峰/累延峰/累专用落）。
# 夹具：main.tscn 启动后的真 GameLoop 与它的 pipeline。add_child 之后、第一帧之前冻结整棵场景树的引擎
# 回调——菜单闲时会预建图鉴行，建了就会留到进程退出（既有泄漏，T6 定性）。全程同步驱动 pipeline，
# await 之间不做动作。不写 user://：设置项只改 Meta._settings 并还原，不调 Meta.set_setting / Meta._save。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const EXPECTED_N := 29
const TGT_UID0 := 930001                 # 桩目标 uid 起点（幂等键 = 来源 uid + 目标 uid + 帧号，三者都要错开）
const F_CLOSED := 5000                   # 关态帧号
const F_OPEN := 5100                     # 开态帧号
# 累计段键 → DebugStats 计数器（debug_stats.gd _diag_format_line M2 段同款；累落/累弃是多计数器之和）
const M2_COUNTERS := {
	"累入": ["damage.settle_enqueued"],
	"累落": ["damage.settle_flush", "damage.settle_land_fresh"],
	"累冲": ["damage.settle_flush"],
	"累弃": ["damage.settle_flush_dead", "damage.settle_flush_reuse", "damage.settle_reset_drop",
		"damage.settle_overload_drop"],
	"累顺": ["damage.settle_deferred"],
	"累直结": ["damage.direct_settles"],
	"累闸停": ["damage.time_gate_stops"],
	"累超载": ["damage.settle_overload_drop"],
	"累派顺": ["dispatch_deferred"],
	"累派弃": ["dispatch_stale_drop"],
	"累队峰": ["damage.queue_peak_run"],
	"累延峰": ["damage.delay_peak_run"],
	"累专用落": ["damage.settle_burst_fast"],
}
const UNPINNED_KEYS := ["累冲", "累弃", "累直结", "累闸停", "累超载", "累派顺", "累派弃", "累队峰", "累延峰", "累专用落"]
# 既有行尾正则所在的用例体（M2 迁移过的那几处）：运行时从源码取字面量原件，不另抄一份
const REGEX_SOURCES := [
	"res://tests/qa_r301_diag_cases.gd",
	"res://tests/qa_r293_fpscap_cases.gd",
	"res://tests/qa_r293qa_sim_cases.gd",
	"res://tests/qa_r228_diagfreeze_cases.gd",
	"res://tests/qa_r269_bucketprobe_cases.gd",
]
# 写死菜单冻结窗零值的正则只对关态菜单行要求匹配
const MENU_ONLY_SOURCES := ["res://tests/qa_r269_bucketprobe_cases.gd"]
const PROBE_SOURCE := "res://tests/qa_r287qa_probe_cases.gd"


# 结算目标桩：uid/dead/hp 用原生字段；take_result 只扣血，不走闪白/死亡广播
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
var _gl: GameLoop = null
var _main: Node = null
var _pipe: DamagePipeline = null
var _targets: Array = []
var _line_menu := ""
var _line_closed_p := ""
var _lines_open: Array = []
var _completed := false                 # run() 走到最后一条语句才置真：入口据此判「中途脚本错误」


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func restore_all() -> void:
	# 入口在 run() 返回后兜底再调一次：run() 中途脚本错误会跳过它末尾的还原；没存快照时无事可做
	if _saved.is_empty():
		return
	_restore_all()


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_save_all()
	await _boot()
	_g_boot()
	if _fail == 0:
		_t7_closed()
		_t4_depth_and_open()
		_t4_regexes()
	await _cleanup()
	_check("Z9 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 1, EXPECTED_N], _pass + _fail + 1 == EXPECTED_N,
		"executed=%d" % (_pass + _fail + 1))
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_completed = true


# ── 台架 ────────────────────────────────────────────────────────────────────
func _boot() -> void:
	_main = load(MAIN_SCENE).instantiate()
	tree.root.add_child(_main)
	_freeze_engine_callbacks(_main)
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	Meta._settings["diag_log"] = true     # 采样门的开关；只改内存表，收尾按快照还原
	await tree.process_frame
	await tree.process_frame


func _freeze_engine_callbacks(p_node: Node) -> void:
	p_node.set_process(false)
	p_node.set_physics_process(false)
	for c in p_node.get_children():
		_freeze_engine_callbacks(c)


func _g_boot() -> void:
	print("── G 夹具 ──")
	var pipe_ok := _gl != null and _gl.pipeline is DamagePipeline
	if pipe_ok:
		_pipe = _gl.pipeline as DamagePipeline
	_check("G1 场景启动后拿到 GameLoop 与它的 DamagePipeline，diag_counts() 带 queue_depth 键",
		pipe_ok and _gl.diag_counts().has(&"queue_depth"),
		"gl=%s pipe=%s" % [str(_gl != null), str(_gl != null and _gl.pipeline is DamagePipeline)])


func _save_all() -> void:
	_saved = {"budget": DamagePipeline.settle_budget_override, "qov": DamagePipeline.queue_override,
		"capov": DamagePipeline.landing_cap_override, "stale": DamagePipeline.stale_force_cap,
		"tgov": DamagePipeline.time_gate_override, "tgf": DamagePipeline.time_gate_factor,
		"dl": DamagePipeline.flush_deadline_us, "hard": DamagePipeline.pending_hard_cap_override,
		"blo": DamagePipeline.burst_land_override, "lp": DamagePipeline.land_probe,
		"boost": PerfGovernor.boost_override, "mov": PerfGovernor.mode_override,
		"tier": PerfGovernor.tier_override, "mob": GameConfig.mobile_override,
		"sim30": GameLoop.sim30_override, "sim30en": GameLoop.SIM_30HZ_ENABLED,
		"frame": GameConfig.frame_stamp, "gseed": randi(),
		"had_dl": Meta._settings.has("diag_log"), "dl_v": Meta._settings.get("diag_log")}


func _restore_all() -> void:
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.landing_cap_override = int(_saved.capov)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.time_gate_override = int(_saved.tgov)
	DamagePipeline.time_gate_factor = float(_saved.tgf)
	DamagePipeline.flush_deadline_us = int(_saved.dl)
	DamagePipeline.pending_hard_cap_override = int(_saved.hard)
	DamagePipeline.burst_land_override = int(_saved.blo)
	DamagePipeline.land_probe = bool(_saved.lp)
	PerfGovernor.boost_override = int(_saved.boost)
	PerfGovernor.mode_override = int(_saved.mov)
	PerfGovernor.tier_override = int(_saved.tier)
	GameConfig.mobile_override = int(_saved.mob)
	GameLoop.sim30_override = int(_saved.sim30)
	GameLoop.SIM_30HZ_ENABLED = bool(_saved.sim30en)
	GameConfig.frame_stamp = int(_saved.frame)
	if bool(_saved.had_dl):
		Meta._settings["diag_log"] = _saved.dl_v
	else:
		Meta._settings.erase("diag_log")
	seed(int(_saved.gseed))


# 结算队列开/关 + 落地帽 + 过期强制落地帽 + 时间闸 + 积压硬上限，一步一设
func _statics(p_open: bool, p_land: int, p_stale: int, p_gate: bool, p_hard: int) -> void:
	DamagePipeline.queue_override = 1 if p_open else 0
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.landing_cap_override = p_land
	DamagePipeline.stale_force_cap = p_stale
	DamagePipeline.time_gate_override = 1 if p_gate else 0
	DamagePipeline.time_gate_factor = 1.0
	DamagePipeline.flush_deadline_us = 11000
	DamagePipeline.pending_hard_cap_override = p_hard
	DamagePipeline.burst_land_override = -1
	DamagePipeline.land_probe = false
	PerfGovernor.mode_override = 0
	PerfGovernor.boost_override = 0
	GameConfig.mobile_override = 0
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false


func _begin(p_frame: int) -> void:
	GameConfig.frame_stamp = p_frame
	_pipe.begin_frame(p_frame, true)


func _mk_targets(p_n: int) -> void:
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = TGT_UID0 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = Vector2(360.0 + 40.0 * float(i % 8), 640.0 + 40.0 * float(i) / 8.0)
		tree.root.add_child(t)
		t.set_process(false)
		t.set_physics_process(false)
		_targets.append(t)


func _ctx(p_src: int, p_tgt: StubTarget, p_frame: int, p_atk: float) -> DamageContext:
	var c := DamageContext.make()
	c.source_uid = p_src
	c.target = p_tgt
	c.target_uid = p_tgt.uid
	c.frame_stamp = p_frame
	c.base_atk = p_atk
	c.crit_chance = 0.0
	c.pos = p_tgt.position
	return c


# 走真 1Hz 采样口（找 GameLoop → 拼行 → 进环形缓冲）；节拍门用 _diag_last_ms 临时拨开，采完拨回
func _sample() -> String:
	var last_ms: int = DebugStats._diag_last_ms
	DebugStats._diag_last_ms = -1000000
	DebugStats._diag_maybe_sample()
	DebugStats._diag_last_ms = last_ms
	if DebugStats._diag_lines.is_empty():
		return ""
	return String(DebugStats._diag_lines.back())


func _val(p_line: String, p_key: String) -> int:
	var rx := RegEx.new()
	rx.compile(" " + p_key + "(\\d+)")
	var m := rx.search(p_line)
	return int(m.get_string(1)) if m != null else -1


func _m2_vals(p_line: String) -> Dictionary:
	var out := {}
	for k in M2_COUNTERS:
		out[k] = _val(p_line, k)
	out["队深"] = _val(p_line, "队深")
	return out


func _counter_sum(p_key: String) -> int:
	var sum := 0
	for c in M2_COUNTERS[p_key]:
		sum += DebugStats.get_counter(StringName(c))
	return sum


func _counter_names() -> Array:
	var out := []
	for k in M2_COUNTERS:
		for c in M2_COUNTERS[k]:
			if not (c in out):
				out.append(c)
	return out


func _counters_of(p_names: Array) -> Dictionary:
	var out := {}
	for c in p_names:
		out[c] = DebugStats.get_counter(StringName(c))
	return out


func _all_zero(p_d: Dictionary) -> bool:
	for k in p_d:
		if int(p_d[k]) != 0:
			return false
	return true


func _m2_all_zero(p_line: String) -> bool:
	var v := _m2_vals(p_line)
	for k in v:
		if int(v[k]) != 0:
			return false
	return true


# ── T7 关态：低负载下累计段全 0 ─────────────────────────────────────────────
func _t7_closed() -> void:
	print("── T7-关态：低负载下累计段全 0 ──")
	_mk_targets(10)
	_gl.state = GameConst.GameStatus.PLAYING
	_statics(false, -1, -1, false, -1)
	var names := _counter_names()
	var c0 := _counters_of(names)
	_check("C1 进程起点：累计段背后的 15 个计数器全 0（关态全 0 结论的前提）", names.size() == 15 and _all_zero(c0), str(c0))
	# 关态常规负载：直结 6 + 白名单直结 2 + 迸裂票据关态路径 2；冲刷、派发、帧末照常走一遍
	_begin(F_CLOSED)
	for i in 6:
		_pipe.resolve(_ctx(610001 + i, _targets[i], F_CLOSED, 20.0))
	for i in 2:
		_pipe.resolve_direct(_ctx(620001 + i, _targets[6 + i], F_CLOSED, 20.0))
	for i in 2:
		var t: StubTarget = _targets[8 + i]
		_pipe.enqueue_burst(630001 + i, t, t.uid, F_CLOSED, 3.0, 0, t.position)
	_pipe.flush_queue()
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()
	var c1 := _counters_of(names)
	_check("C2 关态跑完一步（直结 10 条 + 冲刷 + 派发 + 帧末）后 15 个计数器仍全 0", _all_zero(c1), str(c1))
	_line_closed_p = _sample()
	_check("C3 关态 P 行：累计段 13 键全 0、行尾 队深0",
		_m2_all_zero(_line_closed_p) and _line_closed_p.ends_with("队深0"), _line_closed_p.right(220))
	# 低负载：连续两个空步
	for f in [F_CLOSED + 1, F_CLOSED + 2]:
		_begin(f)
		_pipe.flush_queue()
		_pipe.dispatch_resolved_frame()
		_pipe.end_frame()
	var c2 := _counters_of(names)
	_check("C4 关态低负载（连续两个空步）：15 个计数器与上一步相同（仍全 0）", c2 == c1 and _all_zero(c2), str(c2))
	var line2 := _sample()
	_check("C5 关态低负载第二个 P 行：累计段与上一行逐键相同（全 0）、行尾 队深0",
		_m2_vals(line2) == _m2_vals(_line_closed_p) and line2.ends_with("队深0"), line2.right(220))
	_gl.state = GameConst.GameStatus.MENU
	_line_menu = _sample()
	_check("C6 关态菜单行：累计段 13 键全 0、行尾 队深0",
		_m2_all_zero(_line_menu) and _line_menu.ends_with("队深0"), _line_menu.right(220))
	_gl.state = GameConst.GameStatus.PLAYING


# ── T4 队深读口 + T7 开态：每个没钉住的键都做到 > 0，再对账 ────────────────────
func _t4_depth_and_open() -> void:
	print("── T4 诊断行尾「队深」读口 + T7-开态：累计段逐键对账 ──")
	var qd_closed := int(_gl.diag_counts().get(&"queue_depth", -1))
	_check("T4-1 关态 diag_counts()[queue_depth] = 0 = pipeline.queue_depth()",
		qd_closed == 0 and _pipe.queue_depth() == 0, "diag_counts=%d pipe=%d" % [qd_closed, _pipe.queue_depth()])

	# 5100：入队 5 + 迸裂票据 2，落地帽 0 → 全部留队（有积压）
	_statics(true, 0, 0, false, -1)
	_begin(F_OPEN)
	for i in 5:
		_pipe.resolve(_ctx(710001 + i, _targets[i], F_OPEN, 20.0))
	for i in 2:
		var t: StubTarget = _targets[5 + i]
		_pipe.enqueue_burst(720001 + i, t, t.uid, F_OPEN, 3.0, 0, t.position)
	var d1: Dictionary = _gl.diag_counts()
	var d2: Dictionary = _gl.diag_counts()
	var depth := _pipe.queue_depth()
	_check("T4-2 开态有积压（入队 7、尚未冲刷）：diag_counts()[queue_depth] = pipeline.queue_depth() = 7",
		int(d1.get(&"queue_depth", -1)) == depth and depth == 7,
		"diag_counts=%d pipe=%d" % [int(d1.get(&"queue_depth", -1)), depth])
	_check("T4-3 队深是直读不拉取即清：连读两次都是 7，入队窗口读数只在第一次出现",
		int(d2.get(&"queue_depth", -1)) == depth and int(d1.get(&"settles_enqueued", -1)) == 7
			and int(d2.get(&"settles_enqueued", -1)) == 0,
		"d1=%s d2=%s" % [str(d1.get(&"queue_depth")), str(d2.get(&"queue_depth"))])
	var line := _sample()
	var v_depth := _val(line, "队深")
	_check("T4-4 采样时刻行尾 队深N = pipeline.queue_depth() = diag_counts()[queue_depth]，N > 0",
		v_depth == depth and depth > 0 and line.ends_with("队深%d" % depth),
		"行=%d pipe=%d | %s" % [v_depth, depth, line.right(200)])
	_lines_open.append(line)
	_pipe.end_frame()

	# 5101：直结 1；时间闸开 + 截止 0 → 冲刷被闸停 1 次；闸关后再冲刷 → 跨步落地 5（含票据专用落地 2），
	# 亡目标 1、uid 不符 1 丢弃 → 队列清空
	_begin(F_OPEN + 1)
	_targets[3].dead = true
	_targets[4].uid += 100000
	_pipe.resolve_direct(_ctx(730001, _targets[7], F_OPEN + 1, 20.0))
	DamagePipeline.time_gate_override = 1
	DamagePipeline.flush_deadline_us = 0
	DamagePipeline.landing_cap_override = 8
	_pipe.flush_queue()
	DamagePipeline.time_gate_override = 0
	DamagePipeline.flush_deadline_us = 11000
	_pipe.flush_queue()
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()
	var d3: Dictionary = _gl.diag_counts()
	line = _sample()
	_check("T4-5 冲刷清空队列后行尾回到 队深0（= pipeline.queue_depth() = diag_counts()[queue_depth]）",
		_pipe.queue_depth() == 0 and int(d3.get(&"queue_depth", -1)) == 0 and _val(line, "队深") == 0
			and line.ends_with("队深0"), "pipe=%d | %s" % [_pipe.queue_depth(), line.right(200)])
	(_gl.popup_manager as PopupManager).clear_all()

	# 5102：入队 4 后跨局清空（settle_reset_drop）；再入队 5、硬上限 2
	_statics(true, 0, 0, false, -1)
	_begin(F_OPEN + 2)
	for i in 4:
		_pipe.resolve(_ctx(740001 + i, _targets[i if i < 3 else 7], F_OPEN + 2, 20.0))
	_pipe.reset_run_queue()
	DamagePipeline.pending_hard_cap_override = 2
	for i in 5:
		_pipe.resolve(_ctx(750001 + i, _targets[i if i < 3 else 4 + i], F_OPEN + 2, 20.0))
	_pipe.end_frame()
	# 5103：只走帧末 → 硬上限裁掉滞留的 3 条（settle_overload_drop）
	_begin(F_OPEN + 3)
	_pipe.end_frame()

	# 5104：入队 派发帽+2 → 落地帽放大冲掉 60 条（含上一步留下的 2 条跨步落地），队尾留 2 条；
	# 落地帽归 0 再派发 → 超出派发帽的顺延（dispatch_deferred）
	var dcap := DamagePipeline.dispatch_frame_cap_now()
	var win := DamagePipeline.stale_frame_window_now()
	_statics(true, 0, 0, false, -1)
	_begin(F_OPEN + 4)
	for i in dcap + 12:
		var ti := i % 9                      # 目标 3 已死不入场：0..8 顺延跳过 3
		if ti >= 3:
			ti += 1
		var t: StubTarget = _targets[ti]
		_pipe.resolve(_ctx(760001 + i, t, F_OPEN + 4, 20.0))
	DamagePipeline.landing_cap_override = dcap + 12
	_pipe.flush_queue()
	DamagePipeline.landing_cap_override = 0
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()

	# 过派发过期窗：顺延的 12 条结果被前缀丢弃（dispatch_stale_drop）；队尾 2 条仍在队里
	_begin(F_OPEN + 4 + win + 1)
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()
	var d4: Dictionary = _gl.diag_counts()
	depth = _pipe.queue_depth()
	line = _sample()
	v_depth = _val(line, "队深")
	_check("T4-6 开态末行（队尾留 2 条）：行尾 队深N = pipeline.queue_depth() = diag_counts()[queue_depth]，N > 0",
		v_depth == depth and depth > 0 and int(d4.get(&"queue_depth", -1)) == depth
			and line.ends_with("队深%d" % depth),
		"行=%d pipe=%d | %s" % [v_depth, depth, line.right(200)])
	_lines_open.append(line)
	_t7_open_line(line)


func _t7_open_line(p_line: String) -> void:
	var v := _m2_vals(p_line)
	var idx := 1
	for k in UNPINNED_KEYS:
		var cv := _counter_sum(k)
		_check("T7-%d %s：行值 = DebugStats 计数器，且 > 0" % [idx, k],
			int(v[k]) == cv and cv > 0, "行=%d 计数器=%d" % [int(v[k]), cv])
		idx += 1
	var dead := DebugStats.get_counter(&"damage.settle_flush_dead")
	var reuse := DebugStats.get_counter(&"damage.settle_flush_reuse")
	var reset := DebugStats.get_counter(&"damage.settle_reset_drop")
	var over := DebugStats.get_counter(&"damage.settle_overload_drop")
	_check("T7-11 累弃：行值 = 亡目标 + uid 不符 + 跨局清空 + 超载裁剪 四计数器之和，四项各 > 0",
		int(v["累弃"]) == dead + reuse + reset + over and dead > 0 and reuse > 0 and reset > 0 and over > 0,
		"行=%d %d+%d+%d+%d" % [int(v["累弃"]), dead, reuse, reset, over])
	_check("T7-12 真 GameLoop 行守恒：累入 = 累落 + 累弃 + 队深",
		int(v["累入"]) == int(v["累落"]) + int(v["累弃"]) + int(v["队深"]), str(v))


# ── T4 行格式不变：既有行尾正则对关态行、队深 > 0 的开态行仍匹配 ────────────────
func _unescape(p_raw: String) -> String:
	return p_raw.replace("\\\\", "\u0001").replace("\\\"", "\"").replace("\u0001", "\\")


# 源码里 compile("…") 且含「累入」的字面量 = M2 迁移过的行尾正则
func _inline_patterns(p_path: String) -> Array:
	var out: Array = []
	var src := FileAccess.get_file_as_string(p_path)
	var rx := RegEx.new()
	rx.compile("compile\\(\"((?:[^\"\\\\]|\\\\.)*)\"\\)")
	var pos := 0
	while true:
		var m := rx.search(src, pos)
		if m == null:
			break
		pos = m.get_end()
		var raw := m.get_string(1)
		if raw.contains("累入"):
			out.append(_unescape(raw))
	return out


func _const_pattern(p_path: String, p_name: String) -> String:
	var src := FileAccess.get_file_as_string(p_path)
	var rx := RegEx.new()
	rx.compile("const " + p_name + " := \"((?:[^\"\\\\]|\\\\.)*)\"")
	var m := rx.search(src)
	return _unescape(m.get_string(1)) if m != null else ""


func _rx_matches(p_pattern: String, p_line: String) -> bool:
	var rx := RegEx.new()
	if rx.compile(p_pattern) != OK:
		return false
	return rx.search(p_line) != null


# qa_r287 的两段 ^ 锚定常量按它自己的用法串起来：R289 十三键段 → R301_TAIL_PATTERN 吃到行尾
func _probe_chain_matches(p_r289: String, p_r301: String, p_line: String) -> bool:
	var k := p_line.find(" 武1µs")
	if k < 0:
		return false
	var m289 := RegEx.new()
	if m289.compile(p_r289) != OK:
		return false
	var a := m289.search(p_line.substr(k))
	if a == null or a.get_start() != 0:
		return false
	var rest := p_line.substr(k + a.get_end())
	return _rx_at_end(p_r301, rest)


func _rx_at_end(p_pattern: String, p_text: String) -> bool:
	var rx := RegEx.new()
	if rx.compile(p_pattern) != OK:
		return false
	var m := rx.search(p_text)
	return m != null and m.get_start() == 0 and m.get_end() == p_text.length()


# 每条既有行尾正则都必须匹配真行（菜单专用正则只对关态菜单行要求）
func _regex_report(p_line: String, p_tag: String, p_menu_only_ok: bool) -> String:
	var bad := ""
	var used_menu_only := false
	for path in REGEX_SOURCES:
		var pats := _inline_patterns(path)
		if pats.is_empty():
			bad += " %s:源码取不到正则;" % path.get_file()
			continue
		var menu_only: bool = path in MENU_ONLY_SOURCES
		if menu_only and not p_menu_only_ok:
			continue
		for i in pats.size():
			if not _rx_matches(pats[i], p_line):
				bad += " %s#%d 不匹配;" % [path.get_file(), i]
		if menu_only:
			used_menu_only = true
	var r289 := _const_pattern(PROBE_SOURCE, "R289_PATTERN")
	var r301 := _const_pattern(PROBE_SOURCE, "R301_TAIL_PATTERN")
	if r289 == "" or r301 == "":
		bad += " %s:常量取不到;" % PROBE_SOURCE.get_file()
	elif not _probe_chain_matches(r289, r301, p_line):
		bad += " %s:R289→R301_TAIL_CHAIN 不匹配;" % PROBE_SOURCE.get_file()
	if p_menu_only_ok and not used_menu_only:
		bad += " 菜单专用正则未参与;"
	return "%s%s" % [p_tag, bad]


func _t4_regexes() -> void:
	print("── T4 行格式不变：既有行尾正则 ──")
	var rep := _regex_report(_line_menu, "菜单行", true)
	_check("T4-R1 关态菜单行：既有 6 处行尾正则全部匹配", rep == "菜单行", rep)
	rep = _regex_report(_line_closed_p, "关态P行", false)
	_check("T4-R2 关态 P 行（队深0）：既有 5 处通用行尾正则全部匹配", rep == "关态P行", rep)
	rep = ""
	for i in _lines_open.size():
		rep += _regex_report(_lines_open[i], "开态行%d" % (i + 1), false)
	_check("T4-R3 开态两行（队深 7 / 队尾留队）：既有 5 处通用行尾正则全部匹配", rep == "开态行1开态行2", rep)


func _cleanup() -> void:
	# 队列与派发清空：滞留条目、结果不带到场景销毁
	if _pipe != null:
		_statics(true, 4096, 0, false, -1)
		_begin(F_OPEN + 5000)
		_pipe.flush_queue()
		_pipe.dispatch_resolved_frame()
		_pipe.end_frame()
		_pipe = null
	if _gl != null:
		_gl.state = GameConst.GameStatus.MENU
		if _gl.popup_manager != null:
			(_gl.popup_manager as PopupManager).clear_all()
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	if _main != null:
		_main.queue_free()
	await tree.process_frame
	await tree.process_frame
	_restore_all()
