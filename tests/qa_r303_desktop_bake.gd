# tests/qa_r303_desktop_bake.gd —— 电脑自动档（近战烘焙 / 每宿主分池）入口
# （godot --headless --path <工程> -s tests/qa_r303_desktop_bake.gd）。
# 电脑自动档 = 电脑上保帧模式开着且有渲染器（MeleeBake.desktop_auto_on）。无头没有渲染器，
# 电脑自动档恒不成立，所以无头只测得到：电脑无头路径 / 手机路径 / 注入口语义不变。
# 覆盖：D1 电脑无头自动档 / D2 手机自动档不变 / D3 注入口优先级不变 /
# D4 电脑无头 + 强开烘焙不改池口径 / D5 手机每宿主分池给子斩窗分槽（回归对照）/
# D6 电脑无头走全局静态池：悬挂槽剔除、不报脚本错误（回归）。
# 电脑窗口模式下电脑自动档成立的行为见 tests/probe_r303_desktop_bake.gd（不进电池）。
# 用例体：qa_r303_desktop_bake_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_desktop_bake_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 电脑自动档（无头：电脑无头路径 / 手机路径 / 注入口语义不变 / 全局静态池悬挂槽剔除） ══════════")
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
