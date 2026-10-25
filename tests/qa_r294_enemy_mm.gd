# tests/qa_r294_enemy_mm.gd
# R294 item B 独立验收：节点 churn 两大确认链清零（敌镜像态免 reparent / 弹 boost 全程
# 免 reparent）+ Telegraph 三链（SpellRing/BlinkRing/BossMine）LIFO 池化与 holder 防别名。
# 纪律：-s 入口编译期先于 autoload 注册——零工程类名直引；用例体运行时 load
# （照 tests/qa_r293_multimesh.gd 结构）。
extends SceneTree


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R294 独立验收 · 敌镜像免 reparent + Telegraph 圈池化 ══════════")
	await process_frame
	await process_frame
	var cs: GDScript = load("res://tests/qa_r294_enemy_mm_cases.gd")
	if cs == null or not cs.can_instantiate():
		print("FAIL | 用例体加载失败")
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases = cs.new()
	await cases.run(self)
	var fails: int = cases.fail_count()
	quit(1 if fails > 0 else 0)
