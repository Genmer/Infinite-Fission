# tests/qa_r301_m1_queue.gd — R301 M1 统一结算队列核心（Q1~Q20 + T13 + 关态等价）。
# 双文件结构（-s 直跑入口编译期看不到 autoload，用例体独立文件——qa_r301_arcshare.gd 先例）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_m1_queue_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 M1 队列核心：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
