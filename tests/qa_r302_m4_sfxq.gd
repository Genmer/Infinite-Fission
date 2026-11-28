# tests/qa_r302_m4_sfxq.gd —— R302 M4 P4-1 状态档下传两臂对拍入口
# （godot --headless --path <工程> -s tests/qa_r302_m4_sfxq.gd）。
# 覆盖：sfx_q_passdown 关/开两臂 28 格快照逐位比对、下传值 = 自查值（测试子类覆写
# 四个状态表现子函数记录 p_q）、感电随机数消费不变（落雷调用数 + randf 流指纹）。
# 用例体：qa_r302_m4_sfxq_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m4_sfxq_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M4 P4-1 状态档下传两臂对拍（sfx_q_passdown 关/开） ══════════")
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
