# tests/qa_r302_m3_t1_stagger.gd
# M3-T1 副武组错相（Player.sub_group_stagger，默认关）契约入口（用例体 qa_r302_m3_t1_stagger_cases.gd）。
# 纪律：-s 入口编译期先于 autoload 注册——零工程类名直引；用例体运行时 load
#（照 qa_r289_weaponlod.gd 结构）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m3_t1_stagger_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · M3-T1 副武组错相（sub_group_stagger）回归 ══════════")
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
