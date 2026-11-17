# tests/qa_r299_enemy_core.gd
# R299 全量模拟核·敌核两臂对拍入口（godot --headless --path <工程> -s tests/qa_r299_enemy_core.gd）。
# 真源：R299 施工说明验收①——off/on 两臂逐位对拍零失配（敌位/死亡序/玩家血/写口镜像，
# 容差 0；r239 门矩阵+生命周期臂、r233_equiv 同 seed 双跑方法论）。
# 用例体：qa_r299_enemy_core_cases.gd（电池 glob 排除 *_cases）。
# 前置：native/bin dll 在位且 .gdextension 已被编辑器扫描；扩展缺失时 FAIL（如实报红）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r299_enemy_core_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R299 敌模拟核两臂对拍自测 ══════════")
	await process_frame
	await process_frame
	var cases_script: GDScript = load(CASES_PATH)
	if cases_script == null or not cases_script.can_instantiate():
		print("FAIL | 用例体加载失败（cases=%s）" % str(cases_script))
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases = cases_script.new()
	await cases.run(self)
	var fail_count: int = cases.fail_count()
	if fail_count > 0:
		quit(1)
	else:
		quit(0)
