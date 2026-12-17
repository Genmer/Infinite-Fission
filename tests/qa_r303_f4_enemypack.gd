# tests/qa_r303_f4_enemypack.gd
# R303 F4 敌段二遍减负包对拍入口：受击闪白带门早退（flash_band_gate）/ 行消费内联（native_inline_override）/
# 元素状态签名下传 + 染色融合门（tint_fused_gate）/ 删 _wb_index。各改动开 / 关两臂从同一初始局面出发，
# 固定种子，每步之后对全部敌人逐项精确比较（浮点不设容差）；另跑整局对拍（全开 / 全开复跑 / 门全关 / 行消费走原函数）。
# 纪律：-s 入口编译期先于 autoload 注册——零工程类名直引；用例体运行时 load。
# 用例体：tests/qa_r303_f4_enemypack_cases.gd
extends SceneTree

const CASES_PATH := "res://tests/qa_r303_f4_enemypack_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R303 F4 · 敌段二遍减负包 开 / 关臂逐步对拍 ══════════")
	await process_frame
	await process_frame
	var cs: GDScript = load(CASES_PATH)
	if cs == null or not cs.can_instantiate():
		print("FAIL | 用例体加载失败（cases=%s）" % str(cs))
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases = cs.new()
	await cases.run(self)
	var fails: int = cases.fail_count()
	if not bool(cases.call("is_completed")):
		print("FAIL | 用例体 run() 未跑完（中途脚本错误）")
		fails += 1
	quit(1 if fails > 0 else 0)
