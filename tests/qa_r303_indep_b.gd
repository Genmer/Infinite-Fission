# tests/qa_r303_indep_b.gd —— R303 独立验证 B 组入口（独立测试工程师套件，非实施方自测）
# （godot --headless --path <工程> -s tests/qa_r303_indep_b.gd）。
# 覆盖任务书 B1-B8：boost_res 归一化（含非整数/负数）、分辨率档读口与促键四值、
# 平台垫值分叉（无头 0/85 契约、手机 1/85、桌面窗口臂源文本锁）、分辨率应用器
#（100 档走档 0 + HUD 补偿）、设置行四态循环与写序、存档兼容（盘上读写回环/旧档
# 缺键垫值/首启横幅分叉与一次性）、90 档守卫默认开与注入口、诊断行 促N 四态与行格式。
# 用例体：qa_r303_indep_b_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_indep_b_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 独立验证 B 组（归一化/读口/垫值/应用器/四态循环/存档兼容/90 档守卫/促N） ══════════")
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
