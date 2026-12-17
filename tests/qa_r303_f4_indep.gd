# tests/qa_r303_f4_indep.gd —— R303 F4 独立测试入口（敌段二遍减负包：独立于实施方 qa_r303_f4_enemypack）。
# 台架、刺激序列、比较项、用例划分全部另写。覆盖：A 整局多臂对拍（台架确定性门 + 随机数终态哨兵）；
# B 受击闪白专项（贴图 / 材质 / 满载 / 保帧 / FLASH_TEX=false + 早退计数探针）；C 行消费内联专项
# （native_inline_override 1/0/-1 三臂）；D 染色与状态特效专项（保帧开关两组）；E 池复用（真走敌池借还）；
# F 既有契约（sim_row 在四条全开时成立）。
# （godot --headless --path <工程> -s tests/qa_r303_f4_indep.gd）
# -s 入口编译期先于 autoload 注册——入口零工程类名直引；用例体运行时 load。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_f4_indep_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 F4 独立测试：敌段二遍减负包（QA 独立套件） ══════════")
	await process_frame
	await process_frame
	var cs: GDScript = load(CASES_PATH)
	if cs == null or not cs.can_instantiate():
		print("FAIL | 用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = cs.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
