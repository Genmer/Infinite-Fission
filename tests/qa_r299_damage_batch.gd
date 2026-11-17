# tests/qa_r299_damage_batch.gd
# R299 全量模拟核·伤害结算批两臂对拍入口（godot --headless --path <工程>
# -s tests/qa_r299_damage_batch.gd）。真源：R299 施工说明验收①——off/on 两臂对拍
# 零失配（固定 seed：伤害数值/暴击命中标记序/死亡序容差 0；含 settle_budget_override
# ≥0 注入臂顺延-冲刷两帧标记序断言；60/200 层深叠构筑）。用例体：
# qa_r299_damage_batch_cases.gd（电池 glob 排除 *_cases）。前置：native/bin dll 在位
# 且 .gdextension 已被扫描；扩展缺失时 FAIL（如实报红）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r299_damage_batch_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R299 伤害结算批两臂对拍自测 ══════════")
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
