# tests/qa_r304_native_prefer_cases.gd —— R304 用例体（入口运行时加载）。
# 夹具：只读谓词矩阵（DamagePipeline.queue_on / DamageSimFacade._gate_ok）；不改产品行为——
# 全部静态开关在 run() 入口快照、末尾逐项还原。原生可用性经 FissionSim._native_state 钉值
# （native_available() 只读该缓存，不触 ClassDB），因此本套件在有/无原生库的机器上结论一致。
extends RefCounted

var _pass: int = 0
var _fail: int = 0
var _saved := {}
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
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _pin_native(p_on: bool) -> void:
	FissionSim._native_state = 1 if p_on else 0


func _save() -> void:
	_saved = {
		"mobile": GameConfig.mobile_override,
		"mode": PerfGovernor.mode_override,
		"tier": PerfGovernor.tier_override,
		"native_state": FissionSim._native_state,
		"queue": DamagePipeline.queue_override,
		"prefer": DamagePipeline.prefer_native_override,
		"budget": DamagePipeline.settle_budget_override,
		"overkill": DamagePipeline.OVERKILL_AGGREGATE,
	}


func _restore() -> void:
	GameConfig.mobile_override = int(_saved["mobile"])
	PerfGovernor.mode_override = int(_saved["mode"])
	PerfGovernor.tier_override = int(_saved["tier"])
	FissionSim._native_state = int(_saved["native_state"])
	DamagePipeline.queue_override = int(_saved["queue"])
	DamagePipeline.prefer_native_override = int(_saved["prefer"])
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.OVERKILL_AGGREGATE = bool(_saved["overkill"])


func run(_p_tree: SceneTree) -> void:
	_save()
	GameConfig.mobile_override = 1
	PerfGovernor.mode_override = 0          # 帧率优先
	PerfGovernor.tier_override = 2
	DamagePipeline.queue_override = -1
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.OVERKILL_AGGREGATE = false

	# ── P 谓词矩阵 ─────────────────────────────────────────────────────────
	_pin_native(true)
	DamagePipeline.prefer_native_override = -1
	_check("P1 默认（开关未动·手机·原生可用）→ 队列仍开（现状逐位不变）",
		DamagePipeline.queue_on() == true)
	DamagePipeline.prefer_native_override = 0
	_check("P2 显式关（prefer=0·手机·原生可用）→ 队列仍开", DamagePipeline.queue_on() == true)
	DamagePipeline.prefer_native_override = 1
	_check("P3 开关开（prefer=1·手机·原生可用）→ 队列让位（C++ 批接管）",
		DamagePipeline.queue_on() == false)
	_pin_native(false)
	_check("P4 开关开但原生不可用 → 自动回落现状（队列开）", DamagePipeline.queue_on() == true)
	_pin_native(true)
	GameConfig.mobile_override = 0
	_check("P5 桌面平台（原本就无队列）→ 恒关", DamagePipeline.queue_on() == false)
	GameConfig.mobile_override = 1
	DamagePipeline.queue_override = 0
	_check("P6 queue_override=0 优先于开关（强制关）", DamagePipeline.queue_on() == false)
	DamagePipeline.queue_override = 1
	DamagePipeline.prefer_native_override = 0
	_check("P7 queue_override=1 优先于开关（强制开）", DamagePipeline.queue_on() == true)
	DamagePipeline.queue_override = -1
	DamagePipeline.prefer_native_override = 1

	# ── G 门面总闸随谓词放行 ────────────────────────────────────────────────
	_check("G1 开关开+原生可用 → 弹命中对批臂放行（_gate_ok=true）",
		DamageSimFacade._gate_ok() == true)
	_pin_native(false)
	_check("G2 开关开+原生不可用 → 批臂关（回落逐对原路径，_gate_ok=false）",
		DamageSimFacade._gate_ok() == false)
	_pin_native(true)
	DamagePipeline.OVERKILL_AGGREGATE = true
	_check("G3 开关开但聚合臂优先 → 批臂仍让位（_gate_ok=false）",
		DamageSimFacade._gate_ok() == false)
	DamagePipeline.OVERKILL_AGGREGATE = false

	# ── R 复位后现状 ───────────────────────────────────────────────────────
	_restore()
	_check("R1 复位后 prefer 默认 -1（不改默认行为）",
		DamagePipeline.prefer_native_override == -1)
	GameConfig.mobile_override = int(_saved["mobile"])
	_percent_summary()

	_completed = true


func _percent_summary() -> void:
	print("── 小计：%d 通过 / %d 失败 ──" % [_pass, _fail])
