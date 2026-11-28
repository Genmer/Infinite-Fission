# tests/qa_r301_m1_guard_cases.gd — R301 M1 关态守卫用例体。
# 运行时守卫：四个关态臂（headless 默认 / -2 / -4 / 特效优先）+ 强制关臂（-3 + queue_override=0）
# 整步驱动后 queue_depth()==0、队列键增量全 0、queue_on() 为假；驱动本身有真结算（夹具有效）。
# 源级守卫：入队分支上一条代码含 queue_on()、queue_on() 分支下一个语句是 return _resolve_core、
# game_loop.gd 里 flush_queue 的下标落在 PLAYING: 之后、LEVEL_UP 之前。
extends RefCounted

const SIMTRIM := "res://tests/qa_r301_simtrim_cases.gd"
const SEED_T4 := 30140                     # 同 qa_r301_simtrim_cases.SEED_T4
const PIPE_PATH := "res://scripts/core/damage/damage_pipeline.gd"
const LOOP_PATH := "res://scripts/loop/game_loop.gd"
const QUEUE_KEYS := ["settle_enqueued", "settle_deferred", "settle_flush",
	"settle_land_fresh", "direct_settles"]

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _h: RefCounted = null
var _saved := {}


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override, "qov": DamagePipeline.queue_override,
		"mode": PerfGovernor.mode_override, "mobile": GameConfig.mobile_override,
		"tier": PerfGovernor.tier_override, "boost": PerfGovernor.boost_override,
		"lp": DamagePipeline.land_probe}
	_h = (load(SIMTRIM) as GDScript).new()
	_h.set("tree", p_tree)                 # 台架的 _boot 依赖自己的 tree 成员
	await _h._boot()
	for arm in ["default", "nocap", "alldrop", "fx", "forcedoff"]:
		print("── 关态臂：%s ──" % arm)
		await _arm_guard(arm)
	print("── 源级守卫 ──")
	_src_guard()
	await _h._cleanup()
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.queue_override = int(_saved["qov"])
	PerfGovernor.mode_override = int(_saved["mode"])
	GameConfig.mobile_override = int(_saved["mobile"])
	PerfGovernor.tier_override = int(_saved["tier"])
	PerfGovernor.boost_override = int(_saved["boost"])
	DamagePipeline.land_probe = bool(_saved["lp"])
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 详情：%s" % f)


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


func _arm_apply(p_arm: String) -> void:
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.queue_override = -1
	GameConfig.mobile_override = -1
	PerfGovernor.mode_override = -1
	match p_arm:
		"nocap":
			DamagePipeline.settle_budget_override = -2
		"alldrop":
			DamagePipeline.settle_budget_override = -4
		"fx":
			GameConfig.mobile_override = 1
			PerfGovernor.mode_override = 1
		"forcedoff":
			DamagePipeline.settle_budget_override = -3
			DamagePipeline.queue_override = 0


func _pipe_stats() -> Dictionary:
	var gl: Node = _h.get("_gl")
	if gl == null or gl.get("pipeline") == null or not gl.get("pipeline").has_method(&"stats"):
		return {}
	return gl.get("pipeline").call(&"stats")


func _pipe_depth() -> int:
	var gl: Node = _h.get("_gl")
	if gl == null or gl.get("pipeline") == null or not gl.get("pipeline").has_method(&"queue_depth"):
		return 0
	return int(gl.get("pipeline").call(&"queue_depth"))


func _arm_guard(p_arm: String) -> void:
	_arm_apply(p_arm)
	var cap: int = DamagePipeline._settle_cap_now()
	if p_arm == "forcedoff":
		_check("%s 臂前置：结算帽 > 0（走 HEAD 旧路径的帽）" % p_arm, cap > 0, "cap=%d" % cap)
	else:
		_check("%s 臂前置：结算帽为 0" % p_arm, cap == 0, "cap=%d" % cap)
	_check("%s 臂前置：queue_on() 为假" % p_arm, not DamagePipeline.queue_on(), "")
	var s0: Dictionary = _pipe_stats()
	var d0: int = _pipe_depth()
	var drive: Dictionary = _h._drive_arm_t4(SEED_T4, -1, "batch")
	var s1: Dictionary = _pipe_stats()
	var d1: int = _pipe_depth()
	var zero_ok := true
	var detail := ""
	for k in QUEUE_KEYS:
		var dv: int = int(s1.get(k, 0)) - int(s0.get(k, 0))
		if dv != 0:
			zero_ok = false
			detail = "%s +%d" % [k, dv]
			break
	_check("%s 臂：整步驱动后队列键增量全 0（入队/顺/冲/结/直结）" % p_arm, zero_ok, detail)
	_check("%s 臂：queue_depth() == 0" % p_arm, d0 == 0 and d1 == 0,
		"驱动前%d 驱动后%d" % [d0, d1])
	_check("%s 臂：驱动后 queue_on() 仍为假" % p_arm, not DamagePipeline.queue_on(), "")
	if p_arm == "alldrop":
		_check("%s 臂：夹具有效（-4 全弃计 separate_drop）" % p_arm,
			int(s1.get("separate_drop", 0)) > int(s0.get("separate_drop", 0)), "")
	elif p_arm == "forcedoff":
		_check("%s 臂：夹具有效（旧路径真结算发生）" % p_arm,
			int(s1.get("settles", 0)) > int(s0.get("settles", 0)), "")
	else:
		_check("%s 臂：夹具有效（关态真结算发生）" % p_arm,
			int(s1.get("settles", 0)) > int(s0.get("settles", 0)),
			"settles %d→%d" % [int(s0.get("settles", 0)), int(s1.get("settles", 0))])


func _src_guard() -> void:
	var src: String = FileAccess.get_file_as_string(PIPE_PATH)
	var lines: PackedStringArray = src.split("\n")
	# _resolve_body：queue_on() 入队分支的下一个语句是 return _resolve_core(p_ctx, key)
	var idx_body := _find_line(lines, "if p_allow_queue and queue_on():")
	var guard_body := idx_body >= 0 and idx_body + 1 < lines.size() \
		and lines[idx_body + 1].contains("return _enqueue_ctx(p_ctx, key, p_source, p_transfer)") \
		and idx_body + 2 < lines.size() \
		and lines[idx_body + 2].contains("return _resolve_core(p_ctx, key)")
	_check("源级：_resolve_body 里 queue_on() 分支的下一个语句是 return _resolve_core(p_ctx, key)",
		guard_body, "")
	# 入队调用点的上一条代码含 queue_on()
	var idx_ctx := _find_line(lines, "return _enqueue_ctx(p_ctx, key, p_source, p_transfer)")
	_check("源级：_enqueue_ctx 开态分支上一条代码含 queue_on()",
		idx_ctx > 0 and lines[idx_ctx - 1].contains("queue_on()"), "")
	var idx_rxn := _find_line(lines, "return _enqueue_reaction(snapshot_atk, coefficient, p_ctx, key)")
	_check("源级：_enqueue_reaction 开态分支上一条代码含 queue_on()",
		idx_rxn > 0 and lines[idx_rxn - 1].contains("queue_on()"), "")
	# enqueue_burst：开态体由 if not queue_on() 守卫、关态走 _resolve_body(SOURCE_BURST)
	var idx_burst := _find_line(lines, "func enqueue_burst(")
	var idx_burst_end := _find_line_from(lines, "func set_landing(", idx_burst + 1)
	var burst_body := ""
	if idx_burst >= 0 and idx_burst_end > idx_burst:
		for i in range(idx_burst, idx_burst_end):
			burst_body += lines[i] + "\n"
	_check("源级：enqueue_burst 开态分支由 if not queue_on() 守卫（关态建最小 ctx 走旧路径）",
		burst_body.contains("if not queue_on():")
		and burst_body.contains("_resolve_body(ctx, false, SOURCE_BURST"), "")
	var loop_src: String = FileAccess.get_file_as_string(LOOP_PATH)
	var idx_flush := loop_src.find("has_method(&\"flush_queue\")")
	var idx_playing := loop_src.rfind("GameConst.GameStatus.PLAYING:", idx_flush)
	var idx_level := loop_src.find("GameConst.GameStatus.LEVEL_UP", idx_flush)
	_check("源级：game_loop.gd 冲刷位落在 PLAYING 分支内（PLAYING: 之后、LEVEL_UP 之前）",
		idx_flush >= 0 and idx_playing >= 0 and idx_level > idx_flush and idx_playing < idx_flush,
		"flush=%d playing=%d level=%d" % [idx_flush, idx_playing, idx_level])


func _find_line(p_lines: PackedStringArray, p_needle: String) -> int:
	return _find_line_from(p_lines, p_needle, 0)


func _find_line_from(p_lines: PackedStringArray, p_needle: String, p_from: int) -> int:
	for i in range(p_from, p_lines.size()):
		if p_lines[i].contains(p_needle):
			return i
	return -1
