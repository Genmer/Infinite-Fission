# tests/qa_r303_e1_indep.gd —— R303 E1 独立验收入口（敌段表现快路径 _present_fast）。
# 覆盖：A 真实战斗门面级对拍（present_fast_override 0/1/-1 三臂整局逐帧快照）；
# B 分型随机相位刺激逐步对拍；C 状态表现计时成员连续性；D 回滚开关三态 + 门面探针计数；
# E 可选参数缺省读现值；F 边界（elemental=null、_sprite 摘除/置空、屏外带受击计时器、保帧翻转）。
# （godot --headless --path <工程> -s tests/qa_r303_e1_indep.gd）
# -s 入口编译期先于 autoload 注册——入口零工程类名直引；用例体运行时 load
#（qa_r303_indep_a 同款纪律）。用例体：qa_r303_e1_indep_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_e1_indep_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 E1 独立验收：敌段表现快路径 _present_fast（QA 独立套件） ══════════")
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
	# run() 中途脚本错误时 fails 仍可能是 0——按「跑完」标志判，不按失败数判
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
