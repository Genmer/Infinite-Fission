# tests/qa_r302_qa4_hitarms.gd —— R302 QA-4 命中链两臂对拍入口
# （godot --headless --path <工程> -s tests/qa_r302_qa4_hitarms.gd）。
# 覆盖：A1 平写臂对回退臂 / A2 复用词条上下文对全新上下文 / A3 面板扁平字段对快照原读法
# / A4 直线展开臂对 match 循环臂 / A5 命中型清单随遗物增删重建 / A6 派发清单按 traits.size() 守卫重建
# / C1 关态派发循环内同步结算的事件丢失（复现既有现象，未修）。
# 用例体：qa_r302_qa4_hitarms_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_qa4_hitarms_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 QA-4 命中链两臂对拍 ════════")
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
	# run() 中途脚本错误时 fails 仍是 0——按「跑完」标志判，不按失败数判
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
