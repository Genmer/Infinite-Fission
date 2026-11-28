# tests/qa_r302_d3.gd — R302 M2-D3 贴图后台线程焙像素验收入口（无头强制 bake_thread_override = 1）
# 验收面（arch_fixed §5「D3 套件」）：
#   0) 源级守卫：两处泵调用文本与泵函数签名原样；GameLoop 退出树挂了 bake_shutdown()；
#      工作线程函数只跑像素循环；建纹理、写缓存、TEXBAKE 行都在主线程落账函数里；
#   a) 关态（override 0）走原同步路径：不入后台、同步出队、线程未起；
#   b) 段首优先：op:7 段首两项 = 初始武器图标 + 所选角色技能图标，武器/技能项数不增不减；
#   b2) 后台焙开着时的建队顺序：两张开局图标在整队队首、图标项（含质变图标）排在第一个常规 kind 之前、
#      队尾是 boss1~7 各两面、关着重建与 boot 时逐项相同；
#   c) 关态把 boot 预热队列同步排空，逐键取参考像素（_cache / _img_cache）；
#   d) 开态 MENU 泵排空同一队列：在焙数 ≤ 前瞻窗、排空后队列空、tex_prewarm_atom_overruns 与
#      _tex_prewarm_skip 为 0、逐键像素与 c) 逐字节相同、惰性入口命中同一对象、委托脚本 _icon_cache 落账；
#   e) 开态 PLAYING 泵：第一帧只提交前瞻窗 8 项、窗满不出队、队列空而后台在焙时留占位项、排空后出队；
#   h) 队列里同键重复的项：已在焙 / 已落账 → 直接出队，不在主线程再焙一遍（排在 e 之后跑）；
#   i) 质变图标（weapon_t2）经泵后台焙：像素与同步焙逐字节相同、委托脚本各缓存是同一个纹理对象；
#   f) 在焙同键时惰性调用：像素相同、缓存只有一个对象、后台结果丢弃；已焙完未落账的键当场落账；
#   g) GameLoop 退出树收线程；关后 bake_submit 能重新起线程。
# 纪律：-s 入口零工程类直引，逻辑全在 cases 体运行时加载；泵只由本套件直调（GameLoop 关 _process）。
# 用例体提前 return 没走到收尾 → 退出码 1（没有「验收汇总」行的空跑不算通过）。
# 用法：godot --headless --path <工程> -s tests/qa_r302_d3.gd
extends SceneTree

const CASES_PATH := "res://tests/qa_r302_d3_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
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
	var finished: bool = bool(cases.get("finished"))
	if not finished:
		print("FAIL | 用例体没有走到收尾（finished=false），按不通过处理")
	quit(1 if fails > 0 or not finished else 0)
