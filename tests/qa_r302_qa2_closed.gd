# tests/qa_r302_qa2_closed.gd —— R302 QA-2 自测入口（关态/低负载诊断行累计段全 0、队深读口、累计段对账）
# （godot --headless --path <工程> -s tests/qa_r302_qa2_closed.gd）。
# 用例体：qa_r302_qa2_closed_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_qa2_closed_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 QA-2 关态/低负载诊断行 + 队深读口 + 累计段对账 ════════")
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
	# run() 自身中途脚本错误会跳过它末尾的还原——这里兜底再还原一次（幂等）
	cases.call("restore_all")
	var fails: int = int(cases.call("fail_count"))
	# run() 中途脚本错误时 fails 仍是 0——按「跑完」标志判，不按失败数判
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
