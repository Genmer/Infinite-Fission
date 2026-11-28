# tests/qa_r302_m4_rxn_stack.gd —— R302 M4 P5-1 乘区折算常驻栈两臂对拍入口
# （godot --headless --path <工程> -s tests/qa_r302_m4_rxn_stack.gd）。
# 覆盖：rxn_stack_reuse 关/开 × AGG_TYPED 关/开 四臂逐位比对（桩管线记录每次
# resolve_reaction 收到的系数）、同一 ElementalSystem 实例残留乘区池探针序列、
# 乘区池集合边界（同池同 source_uid 重复、单区钳截断、名额截断、整体钳）。
# 用例体：qa_r302_m4_rxn_stack_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m4_rxn_stack_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M4 P5-1 乘区折算常驻栈两臂对拍（rxn_stack_reuse 关/开） ══════════")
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
