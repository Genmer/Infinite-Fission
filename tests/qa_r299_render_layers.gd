# tests/qa_r299_render_layers.gd
# R299 渲染收尾刀1-3 独立验收：死亡族/拖尾/Telegraph 三合批层 headless 结构断言
#（照 tests/qa_r293_fpscap.gd 入口结构；-s 入口编译期先于 autoload 注册——零工程
# 类名直引，用例体运行时 load）。
# 真机项标注：drawcallsN 对拍（死亡/拖尾/Telegraph 族 dc 坍缩 ≤5 层件）需用户
# 真机跑 diag——headless 无渲染恒 0，本套件只判结构（层件数 ≤5 的结构面）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r299_render_layers_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R299 渲染收尾刀1-3 独立验收 · 死亡/拖尾/Telegraph 合批层 ════════")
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
