# tests/_tmp_r299_t2_bench.gd
# R299 T2 弹核深载台架入口（非电池件——下划线前缀不入册；验收②计时门=空闲机单独跑
# 3 跑取中位）。用例体：_tmp_r299_t2_bench_cases.gd（runner 先 await 两帧再 load——
# autoload 标识符编译期可用性纪律）。
extends SceneTree

const CASES_PATH := "res://tests/_tmp_r299_t2_bench_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R299 T2 弹核深载台架（180 弹/330 实体） ══════════")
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
	quit(1 if cases.fail_count() > 0 else 0)
