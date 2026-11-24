# tests/qa_r301_simtrim.gd
# R301 包 B 模拟裁剪自测入口（godot --headless --path <工程> -s tests/qa_r301_simtrim.gd）。
# 覆盖面：弹段批驱一遍过 / 派发订阅者瘦身 / 元素宿主类型化读取 / 敌人表现降频与属性合并写 /
# 全原生槽跳过 GDScript Enemy.tick / 跳字主题覆盖去重与限频 / W4 光束缓存——各点静态开关
# 两臂对拍（容差 0）。用例体：qa_r301_simtrim_cases.gd（电池 glob 排除 *_cases）。
# 入口编译期先于 autoload 注册——零工程类名直引，用例体运行时 load。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_simtrim_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R301 包 B 模拟裁剪 · 两臂对拍自测 ════════")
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
