# tests/qa_r301_r4_pure_weapon.gd — R301 第四轮批次 A：纯优化（武器侧与烤图观测）。
# 覆盖：L1 光束孪生 / L2 迸裂孪生 / L3 力场孪生 / L4 易伤恰一次 / L5 烤图观测口 /
# MICRO（_hits_along_ray 每候选耗时两行）。双文件结构（-s 直跑入口编译期看不到 autoload，
# 用例体独立文件——qa_r301_arcshare.gd 先例）。夹具与两臂对照见 qa_r301_r4_pure_weapon_cases.gd。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_r4_pure_weapon_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 第四轮批次 A：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
