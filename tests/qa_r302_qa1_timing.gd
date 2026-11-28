# tests/qa_r302_qa1_timing.gd —— R302 M2 结算队列开态时序与调度自测入口
# （godot --headless --path <工程> -s tests/qa_r302_qa1_timing.gd）。
# 覆盖：T1 条目年龄上界与持续超量有界 / T2 票据与 ctx 条目混环对拍 / T3 派发帽与冲刷先进先出 /
# T4 入队守恒 / T5 池与自由表有界 / T6 积压硬上限 / T7 N=0 档 / T8 时间闸 / T9 暂停期 /
# T10 确定性 / T11 读口 / T12 三档选档同源。
# 用例体：qa_r302_qa1_timing_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_qa1_timing_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M2 结算队列开态时序与调度自测 ════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("FAIL | 用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
