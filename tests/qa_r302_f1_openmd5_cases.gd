# tests/qa_r302_f1_openmd5_cases.gd（R302-F1：开态整局逐帧快照 md5 用例体——入口运行时加载）
# 台架整份复用 qa_r301_simtrim_cases.gd（_boot/_drive_arm_t4/_t6e_arm/_cleanup），本文件只定臂、
# 跑臂、比 md5（qa_r301_r4_md5arms_cases.gd 同构）。臂注入经脚本对象 get/set（入口编译期不引用
# autoload 全局名；queue_override 在 HEAD 工作树上不存在——沿用 r4 的容错写法）。
# 低负载守卫（open 臂每次驱动后）：T4 的 damage.settle_deferred / time_gate_stops /
# settle_overload_drop 三个累计计数增量全 0（G7 ①的「配额未触发」前提）；T6E 的顺延增量恒 1
# （落地时再入队的条目下一步才落——预算给到 4096 实测 md5 与增量都不变，不是预算击穿），其余两个为 0。
# REF_MD5 = 改前参考值：纯 M1 快照工作树（tools/_wt_m1）在台架钉局外状态的条件下跑出（2026-11-28，
# F1.2.8，键 = 臂名 + 驱动名；空串 = 只比同臂三次一致）。第 1 步各改动之后必须逐位不变；
# C1（改时序）之后由主 Agent 重录。
extends RefCounted

const SIMTRIM := "res://tests/qa_r301_simtrim_cases.gd"
const RUNS := 3
const OPEN_T6E_DEFERRED := 1             # open 臂 T6E 每次驱动的顺延增量（见文件头）
const REF_MD5 := {
	"open/T4": "946b9faedecb455d8eadff8cbca4514c", "open/T6E": "519bf686afd001f32f7432b581d66181",
	"opencap8/T4": "93f5479a60dd7f50b316e4ec9b8e5124", "opencap8/T6E": "b82d15b40db8d9edf6f8c4748d531ad8",
}

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _h: RefCounted = null
var _warmed: bool = false                # 进程内首个战斗驱动预热只跑一次（r233_equiv_cases.gd:52-80 同因）
var _meta_backup: Dictionary = {}        # 局外状态/设置的进套件备份（台架 meta_pin_defaults/meta_restore）
var _guard_keys: Array[StringName] = [&"damage.settle_deferred", &"damage.time_gate_stops",
	&"damage.settle_overload_drop"]


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_pin_settings()
	_h = (load(SIMTRIM) as GDScript).new()
	_h.set("tree", p_tree)                 # 台架的 _boot 依赖自己的 tree 成员
	_meta_backup = _h.meta_pin_defaults()  # 必须在 _boot 之前：玩家属性开局时从局外状态读
	await _h._boot()
	for arm in ["open", "opencap8"]:
		_arm_apply(arm)
		var cap: int = DamagePipeline._settle_cap_now()
		_check("%s 臂前置：结算帽 = %d" % [arm, 96 if arm == "open" else 8],
			cap == (96 if arm == "open" else 8), "cap=%d" % cap)
		_check("%s 臂前置：结算队列开（queue_on）" % arm, DamagePipeline.queue_on(),
			"cap=%d" % cap)
		for drive in ["T4", "T6E"]:
			if not _warmed:
				_drive(drive)                # 预热：只第一臂第一驱动 1 次，丢弃
				_warmed = true
			var mds: Array[String] = []
			for i in RUNS:
				var guard0 := _guard_read()
				var t0 := Time.get_ticks_msec()
				var m := _drive(drive)
				print("MD5REF arm=%s drive=%s run=%d md5=%s %dms" % [arm, drive, i + 1, m,
					Time.get_ticks_msec() - t0])
				mds.append(m)
				if arm == "open":
					var d := _guard_delta(guard0)
					var expect: Dictionary = {}
					if drive != "T4":
						expect["damage.settle_deferred"] = OPEN_T6E_DEFERRED
					_check("open 臂 %s 驱动第 %d 跑低负载守卫（计数增量 == %s）"
						% [drive, i + 1, str(expect)], d == expect, str(d))
			_check("%s 臂 %s 驱动三次 md5 一致" % [arm, drive],
				mds[0] == mds[1] and mds[1] == mds[2], str(mds))
			var ref: String = REF_MD5["%s/%s" % [arm, drive]]
			if ref != "":
				_check("%s 臂 %s 驱动与改前参考 md5 一致" % [arm, drive], mds[0] == ref,
					"%s ≠ 改前 %s" % [mds[0], ref])
	# 收尾：臂注入全部还原自动档（不是重放 open 臂），再走台架清理
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.time_gate_override = -1
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	PerfGovernor.load_tier_override = -1
	_queue_override_auto()
	await _h._cleanup()
	_h.meta_restore(_meta_backup)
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


func _guard_read() -> Dictionary:
	var out := {}
	for k in _guard_keys:
		out[k] = DebugStats.get_counter(k)
	return out


func _guard_delta(p_before: Dictionary) -> Dictionary:
	# 返回非零增量的键（空 = 守卫通过）
	var out := {}
	for k in _guard_keys:
		var d := int(DebugStats.get_counter(k)) - int(p_before[k])
		if d != 0:
			out[String(k)] = d
	return out


func _drive(p_kind: String) -> String:
	if p_kind == "T4":
		return _h._md5(var_to_bytes(_h._drive_arm_t4(_h.SEED_T4, -1, "batch")["frames"]))
	return String(_h._t6e_arm(true)["md5"])


func _arm_apply(p_arm: String) -> void:
	_pin_settings()
	DamagePipeline.settle_budget_override = 96 if p_arm == "open" else 8
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	PerfGovernor.load_tier_override = 0    # 降载档位 0（低负载夹具：节流/深载全关）
	PerfGovernor.mode_override = -1
	PerfGovernor.boost_override = -1
	GameConfig.mobile_override = -1
	_queue_override_auto()


func _pin_settings() -> void:
	# 测试档 meta_save_test.cfg 的「保帧」设置会被别的套件改写并落盘（写即存），T6E 驱动的
	# 仿真结果跟它走——本套件只在内存里钉成关，不落盘
	Meta._settings["perf_boost"] = 0
	Meta._settings["perf_mode"] = 0


func _queue_override_auto() -> void:
	# M1 的队列注入口（HEAD 无此静态变量）——经脚本对象 get/set（类名上不能直接调）
	var dps: GDScript = load("res://scripts/core/damage/damage_pipeline.gd")
	if dps.get("queue_override") != null:
		dps.set("queue_override", -1)
