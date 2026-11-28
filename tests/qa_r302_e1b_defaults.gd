# tests/qa_r302_e1b_defaults.gd —— R302 M2-E1(b) 调度默认值自测入口
# （godot --headless --path <工程> -s tests/qa_r302_e1b_defaults.gd）。
# 覆盖：O 观测读口 / E 常量表 / S 过期强制落地帽选择器 / H 硬上限与池上限 /
# M 硬上限维护（只裁滞留条目）/ D 开态派发帽。
# 用例体：qa_r302_e1b_defaults_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_e1b_defaults_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M2-E1(b) 调度默认值自测 ════════")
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
