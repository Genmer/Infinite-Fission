# tests/qa_r301_m1_landing.gd —— R301 M1 调用点接入自测入口
# （godot --headless --path <工程> -s tests/qa_r301_m1_landing.gd）。
# 覆盖面：结算入口全表源级守卫（resolve_direct/set_landing/enqueue_burst 集合、
# deferred_merge 邻近、killed_target 读取点、新文件无 class_name）/ 落地完成四口径
# （弹 SNAP_PANEL、弧斩与落地震荡 SNAP_FINAL、激光 SNAP_FIXED）/ 折返合并 / 丢弃
# 不附着 / 白名单直结两开关 / 迸裂票据 D 组 / 开关两臂伤害轨迹逐位对照。
# 用例体：qa_r301_m1_landing_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_m1_landing_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R301 M1 调用点接入 · 落地完成自测 ════════")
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
	quit(1 if fails > 0 else 0)
