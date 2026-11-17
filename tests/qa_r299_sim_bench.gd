# tests/qa_r299_sim_bench.gd
# R299 深载台架·敌段入口（godot --headless --path <工程> -s tests/qa_r299_sim_bench.gd）。
# 真源：R299 施工说明验收③——电池内只断非时敏项（结构/计数/对拍逐位/≤5× 防回退上界）；
# 严格计时门（敌段 ≤1.0ms/步@120 敌 且 ≤关侧 20%、单独跑 3 跑取中位）在验收执行时
# 以本套件读数裁定。用例体：qa_r299_sim_bench_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r299_sim_bench_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R299 敌核深载台架 ══════════")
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
