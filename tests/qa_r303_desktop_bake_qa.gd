# tests/qa_r303_desktop_bake_qa.gd —— R303 电脑自动档 独立测试入口
# （godot --headless --path <工程> -s tests/qa_r303_desktop_bake_qa.gd）。
# 覆盖：谓词矩阵全组合（mobile_override × boost_override × 三注入口各自 0/1/-1）、
# 全局静态池悬挂槽剔除回归、槽号口径（静态池 -1 / 每宿主分池 = 本体槽 + 槽号，含孙代）、
# 上限钳制溢出、强开烘焙不改池口径的整窗行为。
# 用例体：qa_r303_desktop_bake_qa_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_desktop_bake_qa_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 电脑自动档独立测试（谓词矩阵 / 悬挂槽剔除 / 槽号口径 / 溢出） ══════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("FAIL | 用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	# run() 中途脚本错误时 fails 仍是 0——按「跑完」标志判，不按失败数判
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
