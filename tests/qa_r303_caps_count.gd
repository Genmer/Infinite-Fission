# tests/qa_r303_caps_count.gd —— 迸裂目标上限默认值 + 活跃敌数回归入口
# （godot --headless --path <工程> -s tests/qa_r303_caps_count.gd）。
# 覆盖：①迸裂目标上限三态（-2 自动 / -1 不限 / ≥0 强制）在直结、入队两条路径上的结算数、
# 同武器同帧跨调用累计、去重跳过不占上限、到帽即停；⑤活跃敌数在敌池取出/归还/满池/
# 重复归还/直接释放/落桶 reparent/整池释放下的记账，以及满载门、顿帧密集场改读本计数。
# D 同屏敌上限：保帧开自开局恒 40（各降载档位同值）、注入口优先、超帽留队不丢失；Boss 优先入队随保帧模式。
# 用例体：qa_r303_caps_count_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_caps_count_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ 迸裂目标上限默认值 + 活跃敌数回归 ══════════")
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
