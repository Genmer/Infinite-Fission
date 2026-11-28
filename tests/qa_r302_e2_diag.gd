# tests/qa_r302_e2_diag.gd —— M2-E2 观测补齐自测入口
# （godot --headless --path <工程> -s tests/qa_r302_e2_diag.gd）。
# 覆盖面：DIAG 行尾累计段（无条件在场/键序冻结/桩下全 0/紧贴入队段）/ 开态真管线守恒
# （累入=计数器、累入=累落+累弃+队深、累顺=累冲+累弃）/ gate 同款取键不受新段串扰 /
# TEXBAKE 行前缀冻结与 fn/kind/in/th/via 字段 / 挂件 v3 S 行列数与 v2 旧行兼容素材导出。
# 用例体：qa_r302_e2_diag_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_e2_diag_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ M2-E2 观测补齐自测 ════════")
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
