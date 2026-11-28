# tests/qa_r301_m1_guard.gd — R301 M1 关态守卫（四个关态臂 + 强制关臂 + 源级守卫）。
# 台架整份复用 qa_r301_simtrim_cases.gd（_boot/_drive_arm_t4/_cleanup——qa_r301_r4_md5arms 先例）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_m1_guard_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 M1 关态守卫：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
