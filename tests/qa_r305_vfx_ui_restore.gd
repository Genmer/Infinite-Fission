# tests/qa_r305_vfx_ui_restore.gd
# R305 特效全恢复 + 默认特效优先 + 手机 UI 错位/底部提示修复专项回归入口
# （用例体 qa_r305_vfx_ui_restore_cases.gd）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r305_vfx_ui_restore_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R305 特效恢复与手机 UI 修复 回归 ══════════")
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
	if cases.fail_count() > 0:
		quit(1)
	else:
		quit(0)
