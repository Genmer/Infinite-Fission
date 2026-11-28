# tests/qa_r302_m3_s1_burstagg.gd —— R302 M3-S1 迸裂合并事件自测入口
# （godot --headless --path <工程> -s tests/qa_r302_m3_s1_burstagg.gd）。
# 覆盖：A 数值与事件对拍 / D 不合并的票据 / E 与直击交错 / F 票据击杀后的同目标票据 /
# G 冲刷中途停（落地帽 / 时间闸 / 过期强制额）/ H 满载门与两个前置条件 /
# R 真敌臂 + PopupManager 秒窗命中数 / Z 守卫。每个场景同一份入队计划跑两遍
# （开关关 = 逐条路径留档，开关开 = 合并路径）再对拍。
# 用例体：qa_r302_m3_s1_burstagg_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m3_s1_burstagg_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M3-S1 迸裂合并事件自测 ════════")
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
