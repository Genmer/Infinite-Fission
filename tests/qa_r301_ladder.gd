# tests/qa_r301_ladder.gd
# R301 包 C：分级调速器（降载档位读口 / ladder_feed 时序 / 接线）契约入口
# （用例体 qa_r301_ladder_cases.gd）。
# 纪律：-s 入口编译期先于 autoload 注册——零工程类名直引；用例体运行时 load
#（照 qa_r289_weaponlod.gd 结构）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_ladder_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R301 分级调速器（读口 / 时序 / 接线） 回归 ══════════")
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
