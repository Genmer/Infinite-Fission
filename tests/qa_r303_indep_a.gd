# tests/qa_r303_indep_a.gd —— R303 独立验证 A 组入口（同屏敌上限 / Boss 优先入队 /
# 迸裂目标上限 / 活跃敌数 / 开关移除 / 副武组与反应扩散关态）。
# （godot --headless --path <工程> -s tests/qa_r303_indep_a.gd）
# -s 入口编译期先于 autoload 注册——入口零工程类名直引；用例体运行时 load
#（qa_r269_boostmode 同款纪律）。用例体：qa_r303_indep_a_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_indep_a_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 独立验证 A：同屏敌上限/Boss 优先入队/迸裂上限/活跃敌数/开关移除 ══════════")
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
