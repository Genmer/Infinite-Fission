# tests/qa_r301_r5_hit_pred.gd — R301 R5 M2-A2：入队谓词缓存 / 占位直建 / 票据口 / E2.2.2 折叠归因。
# 双文件结构（-s 直跑入口编译期看不到 autoload，用例体独立文件——qa_r301_m1_queue.gd 先例）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_r5_hit_pred_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R301 R5 M2-A2 入队谓词缓存 ════════")
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 R5 M2-A2：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
