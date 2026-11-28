# tests/qa_r302_m4_arms.gd —— R302 M4 两臂对拍最小自检入口
# （godot --headless --path <工程> -s tests/qa_r302_m4_arms.gd）。
# 覆盖编码员自检两臂：P4-1 状态档下传（Enemy.sfx_q_passdown 关/开）与
# P5-1 乘区折算常驻栈（ElementalSystem.rxn_stack_reuse 关/开 × ModifierStack.AGG_TYPED
# 两取值）。测试员之后在此文件上扩成正式套件。
# 用例体：qa_r302_m4_arms_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m4_arms_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M4 两臂对拍最小自检（P4-1 状态档下传 / P5-1 乘区折算常驻栈） ══════════")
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
