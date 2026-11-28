# tests/qa_r302_r3b_menuexit.gd —— R302 主菜单离树释放缓存行自测入口
# （godot --headless --path <工程> -s tests/qa_r302_r3b_menuexit.gd）。
# 覆盖：main.tscn 启动、图鉴闲时泵建行后释放 main，缓存行与在建行逐个已释放。
# 用例体：qa_r302_r3b_menuexit_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_r3b_menuexit_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 主菜单离树释放缓存行自测 ════════")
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
