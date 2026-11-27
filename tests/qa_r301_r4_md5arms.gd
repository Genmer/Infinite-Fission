# tests/qa_r301_r4_md5arms.gd — R301 第四轮批次 A：五个关态臂整局逐帧快照 md5（改前基线锚）。
# 臂：default / nocap / sentinel / mobile / fx（注入见 _arm_apply；跑完三静态变量还原 -1）。
# 台架整份复用 qa_r301_simtrim_cases.gd（_boot/_drive_arm_t4/_t6e_arm/_cleanup）。
# 用例体：qa_r301_r4_md5arms_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_r4_md5arms_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R301 第四轮批次 A · 关态臂 md5 ════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 第四轮批次 A 关态臂 md5：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
