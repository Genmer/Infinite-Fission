# tests/qa_r301_r4_pure_core.gd — R301 R4 批次 A 纯优化（敌人与结算核）：B-1 受击闪白
# 同贴图跳落桶 / B-5 乘区池空输入快路径 / C-2 空闲宿主免调用，三开关两臂逐位对拍 +
# 微基准报数（只报数不判红）。双文件结构（-s 直跑入口编译期看不到 autoload，用例体
# 独立文件——qa_r301_arcshare.gd 先例）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r301_r4_pure_core_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("PROBE FAIL | R301 R4 批次 A：用例体加载失败：%s" % CASES_PATH)
		print("验收汇总：0/1 通过")
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
