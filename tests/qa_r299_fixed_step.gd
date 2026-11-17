# tests/qa_r299_fixed_step.gd
# R299 固定步长 90Hz 档独立验收：哨兵档语义（-4 完整 90 档形态 headless 可达）+
# 插值门三态 + 源扫描三调用点 + 半频谓词白盒 + 刷新率守卫/降向热切 + 帽表/窗口两族
# 秒值守恒（从 60 档基准独立推导，容差 0）+ -4 90Hz 关核 vs 敌核开双臂逐位对拍
#（r233_equiv 方法论：同 seed 同构筑真链双跑——不复用其源文件）。入口照
# tests/qa_r293_fpscap.gd 结构（-s 编译期先于 autoload——零工程类名直引，用例体
# 运行时 load）。前置：T1 的 game_loop 谓词扩档（SIM_HZ_90/sim_interp_effective/
# sim_subtick_half_rate/sim_refresh_profile/哨兵 -4）与 EnemySimFacade 在位。
extends SceneTree

const CASES_PATH := "res://tests/qa_r299_fixed_step_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R299 固定步长 90Hz 档 · 哨兵语义/插值门/帽表守恒/双臂对拍 ════════")
	await process_frame
	await process_frame
	var cases_script: GDScript = load(CASES_PATH)
	if cases_script == null or not cases_script.can_instantiate():
		print("FAIL | 用例体加载失败（cases=%s）" % str(cases_script))
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases = cases_script.new()
	await cases.run(self)
	var fail_count: int = cases.fail_count()
	if fail_count > 0:
		quit(1)
	else:
		quit(0)
