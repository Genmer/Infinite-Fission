# tests/qa_r302_m4_vismd5.gd —— R302 M4 「手机 + 保帧模式」表现层 md5 臂入口
# （godot --headless --path <工程> -s tests/qa_r302_m4_vismd5.gd）。
# 覆盖：手机 + 保帧模式整局 620 物理步 × 20 敌，「两个回滚开关全关」与「全开」的
# 逐帧快照（含各类状态表现件 visible 计数与 _burn_ember.visible）md5 两臂相同；
# 三组工况：满载门真 / 满载门关（boost 帽 0）/ 满载门关 + tier 注入 3（fx 档解锁，
# 四族状态表现件真显参与快照）。台架钉档（meta_pin_defaults / meta_restore）。
# 用例体：qa_r302_m4_vismd5_cases.gd（电池 glob 排除 *_cases）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_m4_vismd5_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	print("══════════ R302 M4 手机+保帧模式表现层 md5 臂（sfx_q_passdown / rxn_stack_reuse 关/开） ══════════")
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
