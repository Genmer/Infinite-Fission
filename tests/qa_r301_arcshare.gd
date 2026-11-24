# tests/qa_r301_arcshare.gd — R301 包 A 第二轮：A-T7 级联共享候选 / A-T8 迸裂同目标去重 /
# A-T9 词条上下文缓冲与深载裁剪读口。双文件结构（-s 直跑入口编译期看不到 autoload，
# 用例体独立文件——qa_r301_bake.gd 先例）。夹具与两臂对照见 tests/qa_r301_arcshare_cases.gd。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_arcshare_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 包 A 第二轮：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
