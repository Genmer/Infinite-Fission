# tests/qa_r301_r4_measure.gd — R301 第四轮批次 A：测量工具自测（T1 活弹只读口 / U2 反应N 差分键）。
# 双文件结构（-s 直跑入口编译期看不到 autoload，用例体独立文件——qa_r301_arcshare.gd 先例）。
# 夹具与断言见 tests/qa_r301_r4_measure_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_r4_measure_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R301 第四轮批次 A 测量工具 · 自测 ════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 第四轮批次 A 测量工具：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
