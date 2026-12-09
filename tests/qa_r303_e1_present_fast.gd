# tests/qa_r303_e1_present_fast.gd
# R303 E1 敌段表现快路径（Enemy._present_fast）对拍入口：原路径（_tick_visual + _tick_fade_flash）
# 与快路径逐分型、逐刺激、逐环境各建两个相同设置的敌人，300 步每步逐项精确比较（浮点不设容差）。
# 纪律：-s 入口编译期先于 autoload 注册——零工程类名直引；用例体运行时 load。
# 用例体：tests/qa_r303_e1_present_fast_cases.gd
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_e1_present_fast_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 E1 · 敌段表现快路径 _present_fast 与原路径逐步对拍 ══════════")
	await process_frame
	await process_frame
	var cs: GDScript = load(CASES_PATH)
	if cs == null or not cs.can_instantiate():
		print("FAIL | 用例体加载失败（cases=%s）" % str(cs))
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases = cs.new()
	await cases.run(self)
	var fails: int = cases.fail_count()
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
