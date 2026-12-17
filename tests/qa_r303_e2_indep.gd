# tests/qa_r303_e2_indep.gd —— R303 E2 独立测试入口（弧斩窗快路径 _tick_fast / 整窗批量写 write_window）。
# 与实施方套件 qa_r303_e2_slash_fast 相互独立的第二套：整局两臂对拍（含台架确定性门）、三个盲区、
# write_window 单独对拍、窗全程与窗末、配置矩阵、步内常量缓存、回滚开关路由、原函数数值锚。
# （godot --headless --path <工程> -s tests/qa_r303_e2_indep.gd）
# -s 入口编译期先于 autoload 注册——入口零工程类名直引；用例体运行时 load。
# 用例体：qa_r303_e2_indep_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_e2_indep_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 E2 独立测试：弧斩窗快路径 _tick_fast（QA 独立套件） ══════════")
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
	# run() 中途脚本错误时 fails 仍可能是 0——按「跑完」标志判，不按失败数判
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
