# tests/qa_r302_r3b_fix.gd —— R302 评审 R3b 修正批自测入口
# （godot --headless --path <工程> -s tests/qa_r302_r3b_fix.gd）。
# 覆盖：C1 关态下迸裂循环在嵌套查询改长共享候选缓冲时按当前长度走完 / I1 白名单直结
# 撞上同帧同键的占位结果时不计直结。
# 用例体：qa_r302_r3b_fix_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_r3b_fix_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 评审 R3b 修正批自测 ════════")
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
