# tests/qa_r302_m3_qa.gd —— R302 M3 QA 独立测试入口
# （godot --headless --path <工程> -s tests/qa_r302_m3_qa.gd）。
# 覆盖编码员三套件之外的缺口：T1 真副武错相 + weapon_lod_skip 对拍、T2 真管线顺延对拍 /
# 换局清顺延（start_run·continue_run）/ M3-9 三种已知差异的真管线数字、S1 合并事件
# 进派发队的次序事实、关态下三开关全开不动结算。
# 用例体：qa_r302_m3_qa_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m3_qa_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M3 QA 独立测试（三开关：T1 错相 / T2 分片 / S1 合并事件） ══════════")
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
