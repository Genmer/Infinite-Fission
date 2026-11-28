# tests/qa_r302_b1_burstland.gd —— R302 M2-B1 迸裂票据专用落地路径自测入口
# （godot --headless --path <工程> -s tests/qa_r302_b1_burstland.gd）。
# 覆盖：W 环形数组弹出即离环白盒（评审 A）/ A 专用 vs 通用落地路径对拍（桩 + 真敌
# 各 1024 张票据）/ B 池水位与 RNG 流 / C 丢弃分支 / D 开关与探针读口 / F 跨步落地对拍
# （票据第 f 步入队，第 f+3 / f+13 步起冲刷）。
# 用例体：qa_r302_b1_burstland_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_b1_burstland_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M2-B1 迸裂票据专用落地路径自测 ════════")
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
