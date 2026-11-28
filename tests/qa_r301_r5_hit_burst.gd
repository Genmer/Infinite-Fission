# tests/qa_r301_r5_hit_burst.gd — R301 R5 M2-A3：hb.handle 每目标工作量与 query_circle_pos。
# burst_pos_query_override 0/1 两臂：票据 6 元组序列、去重、上限截断、关态结算逐位相同；
# query_circle_pos 与 query_circle 返回序逐位相同、位置数组与逐候选 _pos_of 相等。
# 双文件结构（-s 直跑入口编译期看不到 autoload，用例体独立文件）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_r5_hit_burst_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R301 R5 M2-A3 迸裂每目标工作量 ════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 R5 M2-A3：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
