# tests/qa_r299_settle_bench.gd
# R299 伤害结算批计时台架入口（godot --headless --path <工程> -s tests/qa_r299_settle_bench.gd）。
# 深载台架纪律（方案验收门）：电池内只断非时敏项（结构/计数 + ≤5× 关侧防回退宽松
# 上界）；严格计时门（结算批 ≤0.4ms/帧@60 命中 且 ≤关侧同段 20%、单独跑 3 跑取中位
# ——growth_bench 先例）归验收执行时空闲机裁定，本套件如实打印绝对读数供对账。
# 用例体：qa_r299_settle_bench_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r299_settle_bench_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ Infinite Fission · R299 伤害结算批计时台架 ══════════")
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
