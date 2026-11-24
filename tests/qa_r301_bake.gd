# tests/qa_r301_bake.gd — R301 包 A：烘焙缓存 / 宿主绘制节点 / 弧斩与力场接入 / 每宿主分池
# 双文件结构（-s 直跑入口编译期看不到 autoload，用例体独立文件——qa_r268_transparent.gd 先例）。
# headless 无渲染器：烘焙走 bake_provider_override 桩；真出图与像素保真见
# tests/probe_r301_bake_fidelity.gd（窗口模式）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_bake_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 包 A：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
