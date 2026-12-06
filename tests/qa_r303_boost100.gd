# tests/qa_r303_boost100.gd —— 保帧「开·100%」档 + 90 档守卫默认开 入口
# （godot --headless --path <工程> -s tests/qa_r303_boost100.gd）。
# 覆盖：分辨率档 boost_res 三档归档（读口/写口）、促键四值、首启垫值平台分叉、
# 分辨率应用器（100 档走档 0）、设置行四态循环与写序、首启横幅文案分叉、90 档守卫默认开。
# 用例体：qa_r303_boost100_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_boost100_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 保帧「开·100%」档（boost_res 三档 / 促键四值 / 垫值 / 应用器 / 设置行 / 横幅 / 90 档守卫默认） ══════════")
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
