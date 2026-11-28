# tests/qa_r302_d1.gd
# R302 M2-D1 敌人段固定负载降本自测入口（godot --headless --path <工程> -s tests/qa_r302_d1.gd）。
# 覆盖面：表现状态轨迹对拍（保帧开/关 × 表现步距 0/2 四臂，参考 md5 须在敌人段代码改动前
# 留档）/ _sfx_lazy_pending 等价 / _consume_row 信号臂重排 / 元素衰减因子逐宿主乘 /
# 内联支 _vis_n 每步 +1 与 _vis_accum 恒 0。用例体：qa_r302_d1_cases.gd（电池 glob 排除 *_cases）。
# 入口编译期先于 autoload 注册——零工程类名直引，用例体运行时 load。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_d1_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M2-D1 敌人段固定负载 · 对拍自测 ════════")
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
