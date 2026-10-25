# tests/qa_r294_w9core.gd
# R294 独立验收：武9 深载算法级裁剪（原生对拍缺席臂 / 跳拍差量 / 消弹帽 / 子斩槽池 /
# 镜像索敌缓存 / 护航舰查询共享 / 深载绘制段数档）。入口（用例体 qa_r294_w9core_cases.gd
# 运行时 load——-s 入口编译期先于 autoload 注册，零工程类名直引纪律）。
extends SceneTree


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R294 独立验收 · 武9 核心降载（跳拍/弹帽/槽池/镜像缓存/段数档） ══════════")
	await process_frame
	await process_frame
	var cs: GDScript = load("res://tests/qa_r294_w9core_cases.gd")
	if cs == null or not cs.can_instantiate():
		print("FAIL | 用例体加载失败")
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases = cs.new()
	await cases.run(self)
	var fails: int = cases.fail_count()
	quit(1 if fails > 0 else 0)
