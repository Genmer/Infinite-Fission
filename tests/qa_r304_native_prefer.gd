# tests/qa_r304_native_prefer.gd —— R304 手机端「C++ 批优先于结算队列」开关自测入口
# （godot --headless --path <工程> -s tests/qa_r304_native_prefer.gd）。
# 覆盖：P 谓词矩阵（默认现状 / 开关开且原生可用 / 原生不可用回落 / 桌面 / override 优先）/
# G 门面总闸（DamageSimFacade._gate_ok 随谓词放行与关闭）/ R 复位后现状逐位不变。
# 用例体：qa_r304_native_prefer_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r304_native_prefer_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R304 手机端 C++ 批优先开关自测 ════════")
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
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
