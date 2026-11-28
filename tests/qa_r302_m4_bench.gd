# tests/qa_r302_m4_bench.gd —— R302 M4 微基准入口（探针模式打印，不设门槛；
# godot --headless --path <工程> -s tests/qa_r302_m4_bench.gd）。
# 覆盖：ModifierStack.new() 加析构单次成本、_state_fx_q() 单次成本（满载门闩上 /
# 不闩 × 画质1/2）、_tick_status_fx 写帧单次耗时（开关关/开 × 状态组合 × 状态档）、
# 乘区聚合字典路径与改前/改后比较器单次耗时（乘区池数 1/2/4/8/12）。
# 每项 n=10000 次 × k=7 轮取中位数；两臂 A B A B … 交替抵机器漂移；先空转预热。
# 用例体：qa_r302_m4_bench_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m4_bench_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M4 微基准（探针模式：BENCH 行只报数，退出码只看探针有效性） ══════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("FAIL | 用例体加载失败：%s" % CASES_PATH)
		print("探针汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	# run() 中途脚本错误时 fails 仍是 0——按「跑完」标志判，不按失败数判
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
