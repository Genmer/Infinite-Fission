# tests/qa_r301_r4_md5arms_cases.gd（R301 第四轮：关态臂逐帧快照 md5 用例体——入口运行时加载）
# 台架整份复用 qa_r301_simtrim_cases.gd（_boot/_drive_arm_t4/_t6e_arm/_cleanup），本文件只定臂、跑臂、比 md5。
# sentinel/mobile 臂在 M1 之后要防队列开态混入（管线有静态 queue_override 就清 0；HEAD 无此变量，跳过）。
extends RefCounted

const SIMTRIM := "res://tests/qa_r301_simtrim_cases.gd"
const RUNS := 3
# 改前参考值：基线工作树（bbc2d40，M1 之前）与本套件同设置下跑一遍取值（2026-11-28）。
# 各臂在基线上 md5 相同——这两个驱动里结算帽从不触顶；M1 之后 sentinel/mobile 臂强制 queue_override=0，
# 各臂仍都应等于改前（关态逐位不变的证据）。空串 = 只比同臂三次一致，不比改前。
# T6E 驱动的仿真结果跟「保帧」设置走（perf_boost 开/关 md5 不同），所以设置必须钉死（_pin_settings）。
const REF_MD5 := {
	"default/T4": "946b9faedecb455d8eadff8cbca4514c", "default/T6E": "1e0729539de74bc4aada8557c82adb73",
	"nocap/T4": "946b9faedecb455d8eadff8cbca4514c", "nocap/T6E": "1e0729539de74bc4aada8557c82adb73",
	"sentinel/T4": "946b9faedecb455d8eadff8cbca4514c", "sentinel/T6E": "1e0729539de74bc4aada8557c82adb73",
	"mobile/T4": "946b9faedecb455d8eadff8cbca4514c", "mobile/T6E": "1e0729539de74bc4aada8557c82adb73",
	"fx/T4": "946b9faedecb455d8eadff8cbca4514c", "fx/T6E": "1e0729539de74bc4aada8557c82adb73",
	"pcboost/T4": "906eb8d004724a862517f43aef2d5d66", "pcboost/T6E": "05d2db1ad99d98d94111f14b3c20e881",
}

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _h: RefCounted = null
var _warmed: bool = false                # 进程内首个战斗驱动预热只跑一次（r233_equiv_cases.gd:52-80 同因）
var _meta_backup: Dictionary = {}        # 局外状态/设置的进套件备份（台架 meta_pin_defaults/meta_restore）


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_pin_settings()
	_queue_cache_check(true)          # M2-A2 落地帽缓存：命中处同步直算对拍（旧树无此开关则跳过）
	var checked0: int = _queue_cache_checked()
	_h = (load(SIMTRIM) as GDScript).new()
	_h.set("tree", p_tree)                 # 台架的 _boot 依赖自己的 tree 成员
	_meta_backup = _h.meta_pin_defaults()  # 必须在 _boot 之前：玩家属性开局时从局外状态读
	await _h._boot()
	for arm in ["default", "nocap", "sentinel", "mobile", "fx", "pcboost"]:
		_arm_apply(arm)
		var cap: int = DamagePipeline._settle_cap_now()
		if arm == "sentinel" or arm == "mobile":
			_check("%s 臂前置：结算帽 > 0" % arm, cap > 0, "cap=%d" % cap)
		else:
			_check("%s 臂前置：结算帽为 0" % arm, cap == 0, "cap=%d" % cap)
		for drive in ["T4", "T6E"]:
			if not _warmed:
				_drive(drive)                # 预热：只第一臂第一驱动 1 次，丢弃
				_warmed = true
			var mds: Array[String] = []
			for i in RUNS:
				var t0 := Time.get_ticks_msec()
				var m := _drive(drive)
				print("MD5REF arm=%s drive=%s run=%d md5=%s %dms" % [arm, drive, i + 1, m,
					Time.get_ticks_msec() - t0])
				mds.append(m)
			_check("%s 臂 %s 驱动三次 md5 一致" % [arm, drive],
				mds[0] == mds[1] and mds[1] == mds[2], str(mds))
			var ref: String = REF_MD5["%s/%s" % [arm, drive]]
			if ref != "":
				_check("%s 臂 %s 驱动与改前参考 md5 一致" % [arm, drive], mds[0] == ref,
					"%s ≠ 改前 %s" % [mds[0], ref])
	var dps_cc: GDScript = load("res://scripts/core/damage/damage_pipeline.gd")
	var checked: int = _queue_cache_checked() - checked0
	if dps_cc.get("queue_cache_mismatch") != null:
		_check("M2-A2 落地帽缓存双算对拍全程 0 次不一致，且真的对拍过（queue_cache_checked 增量 %d > 0）" % checked,
			int(dps_cc.get("queue_cache_mismatch")) == 0 and checked > 0,
			"mismatch=%d checked+=%d" % [int(dps_cc.get("queue_cache_mismatch")), checked])
	_queue_cache_check(false)
	_arm_apply("default")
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


func _drive(p_kind: String) -> String:
	if p_kind == "T4":
		return _h._md5(var_to_bytes(_h._drive_arm_t4(_h.SEED_T4, -1, "batch")["frames"]))
	return String(_h._t6e_arm(true)["md5"])


func _arm_apply(p_arm: String) -> void:
	_pin_settings()
	DamagePipeline.settle_budget_override = -1
	GameConfig.mobile_override = -1
	PerfGovernor.mode_override = -1
	match p_arm:
		"nocap":
			DamagePipeline.settle_budget_override = -2
		"sentinel":
			DamagePipeline.settle_budget_override = -3
			_queue_override_off()
		"mobile":
			GameConfig.mobile_override = 1
			_queue_override_off()
		"fx":
			GameConfig.mobile_override = 1
			PerfGovernor.mode_override = 1
		"pcboost":
			Meta._settings["perf_boost"] = 1   # 电脑上手动开保帧（M1 在电脑上不启用，仍是关态）


func _pin_settings() -> void:
	# 测试档 meta_save_test.cfg 的「保帧」设置会被别的套件改写并落盘（写即存），T6E 驱动的
	# 仿真结果跟它走——本套件只在内存里钉成关，不落盘
	Meta._settings["perf_boost"] = 0
	Meta._settings["perf_mode"] = 0


func _queue_cache_check(p_on: bool) -> void:
	# M2-A2 的双算对拍开关（HEAD 无此静态变量）——经脚本对象 get/set
	var dps: GDScript = load("res://scripts/core/damage/damage_pipeline.gd")
	if dps.get("queue_cache_check") != null:
		dps.set("queue_cache_check", p_on)
		if p_on:
			dps.set("queue_cache_mismatch", 0)


func _queue_cache_checked() -> int:
	# 对拍次数读口（HEAD 无此静态变量——没有记 0，断言自然不成立而不是脚本错误）
	var dps: GDScript = load("res://scripts/core/damage/damage_pipeline.gd")
	var v: Variant = dps.get("queue_cache_checked")
	if v == null:
		return 0
	return int(v)


func _queue_override_off() -> void:
	# M1 的队列开态注入口（HEAD 无此静态变量）——经脚本对象 get/set（类名上不能直接调）
	var dps: GDScript = load("res://scripts/core/damage/damage_pipeline.gd")
	if dps.get("queue_override") != null:
		dps.set("queue_override", 0)
