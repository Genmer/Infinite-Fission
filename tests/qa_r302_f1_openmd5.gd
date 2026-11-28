# tests/qa_r302_f1_openmd5.gd —— M2-F1 开态整局 md5 臂入口（qa_r301_r4_md5arms.gd 同构）。
# 臂：open / opencap8（注入见用例体 _arm_apply；结算队列强制打开跑整局并逐帧取 md5）。
# 台架整份复用 qa_r301_simtrim_cases.gd（_boot/_drive_arm_t4/_t6e_arm/_cleanup）。
# 用例体：qa_r302_f1_openmd5_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_f1_openmd5_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302-F1 开态整局 md5 臂 ════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R302-F1 开态整局 md5 臂：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
