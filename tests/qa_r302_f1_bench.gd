# tests/qa_r302_f1_bench.gd —— M2-F1 微基准入口（qa_r301_m1_queue.gd 双文件结构：
# -s 直跑入口编译期看不到 autoload，用例体独立文件）。
# R302_BENCH_FULL 未设 = 冒烟（每项 1 批、n=16，只验格式与正确性）；设 1 = 完整计时。
# 断言 5「日志无 SCRIPT ERROR」由跑套件脚本对日志 grep 核（本进程无法自证自身日志）。
# 用例体：qa_r302_f1_bench_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_f1_bench_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R302-F1 微基准：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
