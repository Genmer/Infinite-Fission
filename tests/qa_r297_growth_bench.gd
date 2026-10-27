# tests/qa_r297_growth_bench.gd
# R297 T5 长局成长台架（跨系统验收）入口（SceneTree；-s 直跑本文件，用例体经运行时
# load 编译——autoload 就绪后执行，r245_content 同款引导结构）。
# 跑法：Godot_v4.3 --headless --path repo -s tests/qa_r297_growth_bench.gd
# 依赖：T1-T4 落地后运行（形态门断言按 R297 新契约；前置未落地时形态门红=如实指示）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r297_growth_bench_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R297 T5 长局成长台架（强制波推进+经验直灌 w1→w60）══════════")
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
