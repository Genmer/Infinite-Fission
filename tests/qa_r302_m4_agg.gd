# tests/qa_r302_m4_agg.gd —— R302 M4 P6 乘区排序比较器对拍入口
# （godot --headless --path <工程> -s tests/qa_r302_m4_agg.gd）。
# 覆盖：改前实现（HEAD 的 _aggregate_mults_dict 整函数拷入测试文件当参考实现）随机
# 2000 例对拍 resolved_mults / product_clamped 逐位相同、改前/改后比较器同输入同排列
#（含 is_equal_approx 不满足传递性的三元组与非对称对）、行数 0/1/2 边界。
# 用例体：qa_r302_m4_agg_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m4_agg_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M4 P6 乘区聚合改前实现对拍（_aggregate_mults_dict 比较器） ══════════")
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
