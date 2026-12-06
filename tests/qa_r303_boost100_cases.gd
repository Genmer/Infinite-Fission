# tests/qa_r303_boost100_cases.gd —— 保帧「开·100%」档用例体（入口运行时加载）。
# 覆盖：
#   T0 90 档守卫默认开（进套件首条 + 源文本锁）；
#   T1 boost_res_notch 读口归档（写口往返 / 直写脏值 / 缺键回默认表）；
#   T2 boost_diag_state 促键四值（0 关 / 1 开85% / 2 开75% / 3 开100%）+ 诊断行 促N；
#   T3 _normalized_setting("boost_res") 归档规则、与读口同口径、其它键不受影响；
#   T4 首启垫值平台分叉（perf_boost：手机/桌面窗口 1、headless 0；boost_res：手机 85、
#      桌面窗口 100、headless 85——分支函数直调四臂 + 无头判据单点锁 + 已有键不覆盖）；
#   T5 分辨率应用器（100 档走档 0 不写画布；85/75 档照旧）；
#   T6 设置行四态循环（取值序列 / 行文案 / 写序）；
#   T7 首启横幅文案分叉（100 档不提「画面略糊」）与一次性语义；
#   T8 诊断导出口径头与诊断行注释的 促N 值域。
# 夹具纪律（r269 同款）：Meta 设置入口快照整字典还原 + _save 落盘；注入口用毕复位。
# 术语：保帧模式（perf_boost）/ 分辨率档（boost_res，取值 75/85/100）/ 90 档守卫（sim90_guard_enabled）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const GAME_LOOP_SRC := "res://scripts/loop/game_loop.gd"
const META_SRC := "res://scripts/meta/meta_manager.gd"
const GOV_SRC := "res://autoload/perf_governor.gd"
const DEBUG_SRC := "res://autoload/debug_stats.gd"
const INTRO_100 := "已开启保帧模式：优先帧率，部分特效隐藏，可在设置中关闭"
const INTRO_SCALED := "已开启保帧模式：优先帧率，画面略糊、部分特效隐藏，可在设置中关闭"
const EXPECTED_CASES := 46                    # 用例数守卫（增删用例时同步）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _saved_settings: Dictionary = {}
var _saved_intro_seen: bool = false
var _saved_intro_pending: bool = false
var _saved_mobile: int = -1
var _saved_gov_proc: bool = true
var _saved_dbg_proc: bool = true
var _completed: bool = false


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved_settings = Meta._settings.duplicate()      # 入口快照（收尾还原——磁盘不留测试痕）
	_saved_intro_seen = Meta.boost_intro_seen
	_saved_intro_pending = Meta._boost_intro_pending
	_saved_mobile = GameConfig.mobile_override
	_t0_guard_default()                                # 必须最先跑：本进程尚无写点碰过 GameLoop 静态
	_boot_game_loop()
	await tree.process_frame
	await tree.process_frame
	_saved_gov_proc = PerfGovernor.is_processing()
	_saved_dbg_proc = DebugStats.is_processing()
	PerfGovernor.set_process(false)                    # tier 真值不被采样漂移（r223 先例）
	DebugStats.set_process(false)
	PerfGovernor.boost_override = -1
	_check("P 前置：GameLoop 启动就绪（boot_ready ∧ MENU 态）",
		_gl.boot_ready and _gl.state == GameConst.GameStatus.MENU,
		"ready=%s state=%s" % [str(_gl.boot_ready), str(_gl.state)])
	_t1_notch()
	_t2_diag_state()
	_t3_normalize()
	_t4_pad()
	_t5_apply()
	_t6_cycle()
	_t7_intro()
	_t8_docs()
	await _cleanup()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


func _boot_game_loop() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "R303BoostGameLoop"
	tree.get_root().add_child(_gl)                    # _ready → boot（池预热/事件链全环）


# ── T0 90 档守卫默认开 ────────────────────────────────────────────

func _t0_guard_default() -> void:
	print("── T0 90 档守卫默认开（进套件首条——本进程尚无写点碰过 GameLoop 静态） ──")
	_check("T0 GameLoop.sim90_guard_enabled 缺省为 true",
		GameLoop.sim90_guard_enabled == true, "值=%s" % str(GameLoop.sim90_guard_enabled))
	_check("T0 GameLoop.screen_hz_override 缺省 -1（不钉屏刷新）",
		GameLoop.screen_hz_override == -1.0, "值=%s" % str(GameLoop.screen_hz_override))
	var src := FileAccess.get_file_as_string(GAME_LOOP_SRC)
	_check("T0 源文本锁：声明行默认值 true",
		src.contains("static var sim90_guard_enabled: bool = true"), "")


# ── T1 boost_res_notch 读口归档 ───────────────────────────────────

func _t1_notch() -> void:
	print("── T1 boost_res_notch 读口归档 ──")
	var via_write: Array = [[0, 75], [70, 75], [75, 75], [80, 85], [85, 85], [99, 85],
		[100, 100], [120, 100]]
	var bad_w := ""
	for c in via_write:
		Meta.set_setting("boost_res", int(c[0]))
		var got := PerfGovernor.boost_res_notch()
		var stored := int(Meta.settings("boost_res"))
		if got != int(c[1]) or stored != int(c[1]):
			bad_w += " 写%d→档%d/存%d" % [int(c[0]), got, stored]
	_check("T1 写口→读口：%d 组（0/70/75→75，80/85/99→85，100/120→100）" % via_write.size(),
		bad_w == "", bad_w)
	# 直写 _settings 绕过写口归一：验读口自己归档
	var dirty: Array = [[-5, 75], [1, 75], [74, 75], [76, 85], [86, 85], [99, 85],
		[100, 100], [101, 100], [9999, 100]]
	var bad_d := ""
	for c in dirty:
		Meta._settings["boost_res"] = int(c[0])
		if PerfGovernor.boost_res_notch() != int(c[1]):
			bad_d += " 直写%d→%d" % [int(c[0]), PerfGovernor.boost_res_notch()]
	_check("T1 读口对直写脏值自归档：%d 组（≤75→75 / 76..99→85 / ≥100→100）" % dirty.size(),
		bad_d == "", bad_d)
	Meta._settings.erase("boost_res")
	_check("T1 缺键：回默认表 85 → 档 85",
		PerfGovernor.boost_res_notch() == 85 and int(Meta.settings("boost_res")) == 85, "")
	Meta.set_setting("boost_res", 85)


# ── T2 boost_diag_state 促键四值 + 诊断行 ─────────────────────────

func _t2_diag_state() -> void:
	print("── T2 boost_diag_state 促键四值 + 诊断行 促N ──")
	PerfGovernor.boost_override = -1
	var bad := ""
	var line_bad := ""
	var re := RegEx.new()
	re.compile(" 促(\\d)(?: |$)")
	var table: Array = [[0, 100, 0], [1, 100, 3], [1, 85, 1], [1, 75, 2], [0, 100, 0], [0, 75, 0]]
	for c in table:
		Meta.set_setting("perf_boost", int(c[0]))
		Meta.set_setting("boost_res", int(c[1]))
		var got := PerfGovernor.boost_diag_state()
		if got != int(c[2]):
			bad += " 开%d/档%d→%d" % [int(c[0]), int(c[1]), got]
		var m: RegExMatch = re.search(String(DebugStats._diag_format_line(_gl, Time.get_ticks_msec())))
		if m == null or int(m.get_string(1)) != int(c[2]):
			line_bad += " 开%d/档%d 行内无「促%d」" % [int(c[0]), int(c[1]), int(c[2])]
	_check("T2 促键：关→0；开+100→3；开+85→1；开+75→2；关态不随档值变", bad == "", bad)
	_check("T2 诊断行尾段 促N 与促键同值（四值逐一）", line_bad == "", line_bad)
	# 注入口：boost_override 压过 settings
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 100)
	PerfGovernor.boost_override = 1
	_check("T2 注入口：boost_override=1 压过 settings 关 → 开+100 促键 3",
		PerfGovernor.boost_diag_state() == 3, "促键=%d" % PerfGovernor.boost_diag_state())
	PerfGovernor.boost_override = 0
	_check("T2 注入口：boost_override=0 强关 → 促键 0", PerfGovernor.boost_diag_state() == 0, "")
	PerfGovernor.boost_override = -1


# ── T3 _normalized_setting("boost_res") ───────────────────────────

func _t3_normalize() -> void:
	print("── T3 _normalized_setting(\"boost_res\") 归档规则 ──")
	var cases: Array = [[-5, 75], [0, 75], [70, 75], [75, 75], [76, 85], [80, 85], [85, 85],
		[86, 85], [99, 85], [100, 100], [101, 100], [120, 100], [9999, 100]]
	var bad_direct := ""
	var bad_round := ""
	var bad_same := ""
	for c in cases:
		var v := int(c[0])
		if int(Meta._normalized_setting("boost_res", v)) != int(c[1]):
			bad_direct += " %d→%s" % [v, str(Meta._normalized_setting("boost_res", v))]
		Meta.set_setting("boost_res", v)
		if int(Meta.settings("boost_res")) != int(c[1]):
			bad_round += " %d→%s" % [v, str(Meta.settings("boost_res"))]
		Meta._settings["boost_res"] = v
		if PerfGovernor.boost_res_notch() != int(c[1]):
			bad_same += " %d→%d" % [v, PerfGovernor.boost_res_notch()]
	_check("T3 归档规则：%d 组（≤75→75 / 76..99→85 / ≥100→100）" % cases.size(),
		bad_direct == "", bad_direct)
	_check("T3 经 Meta.set_setting 写入后读回 = 归档值", bad_round == "", bad_round)
	_check("T3 写口与读口同口径：同一取值两边归档一致", bad_same == "", bad_same)
	_check("T3 其它键不受影响：perf_mode 7→1 / fx_quality 5→2 / 未知键 → null",
		int(Meta._normalized_setting("perf_mode", 7)) == 1
			and int(Meta._normalized_setting("fx_quality", 5)) == 2
			and Meta._normalized_setting("no_such_key", 1) == null, "")
	Meta.set_setting("boost_res", 85)


# ── T4 首启垫值平台分叉 ───────────────────────────────────────────

func _t4_pad() -> void:
	print("── T4 首启垫值平台分叉 ──")
	_check("T4 _boost_default_for：mobile → 1", Meta._boost_default_for(true) == 1, "")
	_check("T4 _boost_default_for：非 mobile + headless → 0",
		DisplayServer.get_name() == "headless" and Meta._boost_default_for(false) == 0,
		"ds=%s 值=%d" % [DisplayServer.get_name(), Meta._boost_default_for(false)])
	# 桌面窗口分支（非 mobile + 非 headless）在 headless 进程里跑不到：垫值区段内无头判据必须只有
	# _boost_pad_headless 一处，perf_boost 臂与 boost_res 垫值都调它（源文本锁）
	var msrc := FileAccess.get_file_as_string(META_SRC)
	var i0 := msrc.find("static func _boost_pad_headless")
	var i1 := msrc.find("func consume_boost_intro")
	var region: String = msrc.substr(i0, i1 - i0) if (i0 >= 0 and i1 > i0) else ""
	_check("T4 源文本锁：垫值区段内无头判据只出现一次（_boost_pad_headless），perf_boost 臂与 boost_res 垫值都调它",
		region.count("DisplayServer.get_name()") == 1
			and region.contains("return 0 if _boost_pad_headless() else 1")
			and region.contains("_boost_res_default_for(GameConfig.is_mobile(), _boost_pad_headless())"),
		"判据出现次数=%d" % region.count("DisplayServer.get_name()"))
	# boost_res 分支函数直调（输入=平台事实）：桌面窗口臂在 headless 只能这样测到
	var res_tbl: Array = [[false, false, 100], [true, false, 85], [false, true, 85], [true, true, 85]]
	var res_bad := ""
	for c in res_tbl:
		var got_res: int = Meta._boost_res_default_for(bool(c[0]), bool(c[1]))
		if got_res != int(c[2]):
			res_bad += " 手机%s/无头%s→%d" % [str(c[0]), str(c[1]), got_res]
	_check("T4 _boost_res_default_for 直调：桌面窗口（非手机、非无头）→ 100；手机 → 85；无头 → 85",
		res_bad == "", res_bad)
	GameConfig.mobile_override = -1
	Meta._settings.erase("perf_boost")
	Meta._settings.erase("boost_res")
	Meta.boost_intro_seen = false
	Meta._boost_intro_pending = false
	Meta._boost_pad_defaults()
	_check("T4 headless 垫值：perf_boost==0 ∧ boost_res==85 ∧ 不置待播 ∧ 保帧读口关",
		int(Meta._settings.get("perf_boost", -99)) == 0
			and int(Meta._settings.get("boost_res", -99)) == 85
			and not Meta._boost_intro_pending and not PerfGovernor.boost_mode(),
		"pb=%s br=%s" % [str(Meta._settings.get("perf_boost")), str(Meta._settings.get("boost_res"))])
	GameConfig.mobile_override = 1
	Meta._settings.erase("perf_boost")
	Meta._settings.erase("boost_res")
	Meta.boost_intro_seen = false
	Meta._boost_intro_pending = false
	Meta._boost_pad_defaults()
	_check("T4 mobile 垫值：perf_boost==1 ∧ boost_res==85 ∧ 首启告知待播置位",
		int(Meta._settings.get("perf_boost", -99)) == 1
			and int(Meta._settings.get("boost_res", -99)) == 85
			and Meta._boost_intro_pending,
		"pb=%s br=%s" % [str(Meta._settings.get("perf_boost")), str(Meta._settings.get("boost_res"))])
	Meta._settings["perf_boost"] = 0
	Meta._settings["boost_res"] = 75
	Meta._boost_intro_pending = false
	Meta._boost_pad_defaults()
	_check("T4 已有键零扰动：perf_boost 0 / boost_res 75 保持、不置待播",
		int(Meta._settings.get("perf_boost", -99)) == 0
			and int(Meta._settings.get("boost_res", -99)) == 75
			and not Meta._boost_intro_pending, "")
	GameConfig.mobile_override = _saved_mobile
	PerfGovernor.boost_override = -1
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)


# ── T5 分辨率应用器 ───────────────────────────────────────────────

func _t5_apply() -> void:
	print("── T5 分辨率应用器：100 档走档 0 ──")
	PerfGovernor.boost_override = -1
	var win := _gl.get_window()
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 75)
	_gl.state = GameConst.GameStatus.PLAYING        # 活战态（直写 state 不走迁移链，本函数尾回 MENU）
	_gl._apply_boost_resolution()
	var css_off: Vector2i = win.content_scale_size
	var zoom_off: Vector2 = _gl.camera.zoom
	var resizes: Array = [0]
	var rec := func() -> void:
		resizes[0] += 1
	win.size_changed.connect(rec)
	_check("T5 前置：保帧关 + 活战态 → 画布基线 720×1280、已应用档 0",
		css_off == Vector2i(720, 1280) and GameLoop.boost_applied_notch() == 0,
		"css=%s 档=%d" % [str(css_off), GameLoop.boost_applied_notch()])
	Meta.set_setting("boost_res", 100)
	Meta.set_setting("perf_boost", 1)               # 写口经 settings_changed 即时热切（活战态）
	_gl._apply_boost_resolution()
	_check("T5 保帧开 + 100 档：content_scale_size 与 camera.zoom 不动（与保帧关时逐位相同）",
		win.content_scale_size == css_off and _gl.camera.zoom == zoom_off,
		"css=%s→%s zoom=%s→%s" % [str(css_off), str(win.content_scale_size),
			str(zoom_off), str(_gl.camera.zoom)])
	_check("T5 保帧开 + 100 档：已应用档 0（未引入档 3）/ 世界补偿分母 1.0 / 促键 3",
		GameLoop.boost_applied_notch() == 0 and int(_gl._boost_applied_notch) == 0
			and GameLoop.boost_world_div() == 1.0 and PerfGovernor.boost_diag_state() == 3,
		"档=%d/%d 分母=%s 促键=%d" % [GameLoop.boost_applied_notch(), int(_gl._boost_applied_notch),
			str(GameLoop.boost_world_div()), PerfGovernor.boost_diag_state()])
	_check("T5 100 档降载开关照常全开：boost_mode 真 ∧ fx_quality_cap()==0",
		PerfGovernor.boost_mode() and PerfGovernor.strategic_boost_active()
			and PerfGovernor.fx_quality_cap() == 0, "cap=%d" % PerfGovernor.fx_quality_cap())
	_gl._apply_boost_resolution()
	_check("T5 100 档零画布变更：升到 100 档与同档重入期间窗口 size_changed 零发射",
		resizes[0] == 0, "发射=%d" % int(resizes[0]))
	Meta.set_setting("boost_res", 85)
	_gl._apply_boost_resolution()
	var n85 := int(resizes[0])
	_check("T5 开 + 85 档照旧：(612,1088) ∧ zoom 0.85 ∧ 已应用档 1 ∧ 分母 0.85 ∧ 促键 1 ∧ size_changed 有发射（探测器灵敏）",
		win.content_scale_size == Vector2i(612, 1088) and _gl.camera.zoom == Vector2(0.85, 0.85)
			and GameLoop.boost_applied_notch() == 1
			and is_equal_approx(GameLoop.boost_world_div(), 0.85)
			and PerfGovernor.boost_diag_state() == 1 and n85 >= 1,
		"css=%s 档=%d 发射=%d" % [str(win.content_scale_size), GameLoop.boost_applied_notch(), n85])
	Meta.set_setting("boost_res", 100)
	_gl._apply_boost_resolution()
	_check("T5 85 档 → 100 档：画布回基线 720×1280 + zoom 1.0 ∧ 已应用档 0 ∧ 分母 1.0",
		win.content_scale_size == css_off and _gl.camera.zoom == zoom_off
			and GameLoop.boost_applied_notch() == 0 and GameLoop.boost_world_div() == 1.0,
		"css=%s zoom=%s" % [str(win.content_scale_size), str(_gl.camera.zoom)])
	Meta.set_setting("boost_res", 75)
	_gl._apply_boost_resolution()
	_check("T5 开 + 75 档照旧：(540,960) ∧ zoom 0.75 ∧ 已应用档 2 ∧ 促键 2",
		win.content_scale_size == Vector2i(540, 960) and _gl.camera.zoom == Vector2(0.75, 0.75)
			and GameLoop.boost_applied_notch() == 2 and PerfGovernor.boost_diag_state() == 2,
		"css=%s zoom=%s" % [str(win.content_scale_size), str(_gl.camera.zoom)])
	_gl.state = GameConst.GameStatus.MENU
	_gl._apply_boost_resolution()
	win.size_changed.disconnect(rec)
	_check("T5 菜单态 + 开 + 75 档：回档 0（720×1280 + zoom 1.0）",
		win.content_scale_size == css_off and _gl.camera.zoom == zoom_off
			and GameLoop.boost_applied_notch() == 0, "")


# ── T6 设置行四态循环 ─────────────────────────────────────────────

func _t6_cycle() -> void:
	print("── T6 设置行四态循环 ──")
	PerfGovernor.boost_override = -1
	var panel: SettingsPanel = _gl.settings_panel
	var keys: Array = []
	var rec := func(p_key: String) -> void:
		keys.append(p_key)
	Meta.settings_changed.connect(rec)
	# 起点：关态里存着 75（上一轮停在画质75% 后关闭——关态不回写 boost_res）
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 75)
	panel._refresh_toggles()
	var steps: Array = [
		[100, 1, "✓ 开·100%", ["boost_res", "perf_boost"]],
		[85, 1, "✓ 画质85%", ["boost_res", "perf_boost"]],
		[75, 1, "✓ 画质75%", ["boost_res", "perf_boost"]],
		[75, 0, "✗ 关", ["perf_boost"]],
		[100, 1, "✓ 开·100%", ["boost_res", "perf_boost"]],
	]
	var bad := ""
	for i in steps.size():
		keys.clear()
		panel._on_boost_cycle()
		var s: Array = steps[i]
		var got: Array = [int(Meta.settings("boost_res")), int(Meta.settings("perf_boost"))]
		var text_ok: bool = panel._boost_btn.text == String(s[2])
		var order_ok: bool = keys == (s[3] as Array)
		if got[0] != int(s[0]) or got[1] != int(s[1]) or not text_ok or not order_ok:
			bad += " 第%d步 res=%s pb=%s 文案=%s 写序=%s" % [i + 1, str(got[0]), str(got[1]),
				panel._boost_btn.text, str(keys)]
	_check("T6 四态循环：关 → 开·100% → 开·画质85% → 开·画质75% → 关，第 5 步回开·100%（逐步 boost_res/perf_boost 取值 + 行文案 + 写序）",
		bad == "", bad)
	# 起点换成关态里存着 85
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)
	keys.clear()
	panel._on_boost_cycle()
	_check("T6 关态（存 85）首点 → 开·100%：先写 boost_res 100 后写 perf_boost 1",
		int(Meta.settings("boost_res")) == 100 and int(Meta.settings("perf_boost")) == 1
			and keys == ["boost_res", "perf_boost"],
		"res=%s pb=%s 写序=%s" % [str(Meta.settings("boost_res")),
			str(Meta.settings("perf_boost")), str(keys)])
	Meta.settings_changed.disconnect(rec)
	var btn: Button = panel._boost_btn
	panel._refresh_toggles()
	_check("T6 行文案四值按下标取：促键 3 → 「✓ 开·100%」",
		PerfGovernor.boost_diag_state() == 3 and btn.text == "✓ 开·100%", "文案=%s" % btn.text)
	var minw_new := btn.get_minimum_size().x
	btn.text = "✓ 画质85%"
	var minw_old := btn.get_minimum_size().x
	panel._refresh_toggles()
	_check("T6 「✓ 开·100%%」不撑宽 140×44 钮：最小宽 %.1f ≤ 140（「✓ 画质85%%」为 %.1f）"
		% [minw_new, minw_old], minw_new <= 140.0,
		"新=%.1f 旧=%.1f" % [minw_new, minw_old])


# ── T7 首启横幅文案分叉 ───────────────────────────────────────────

func _t7_intro() -> void:
	print("── T7 首启横幅文案分叉 ──")
	PerfGovernor.boost_override = -1
	Meta.set_setting("perf_boost", 1)
	Meta.boost_intro_seen = false
	Meta._boost_intro_pending = true
	Meta.set_setting("boost_res", 100)
	var t100 := Meta.consume_boost_intro()
	_check("T7 100 档横幅：不含「画面略糊」∧ 含「保帧模式」「设置」",
		not t100.contains("画面略糊") and t100.contains("保帧模式") and t100.contains("设置"),
		"文案=%s" % t100)
	_check("T7 100 档横幅全文逐字", t100 == INTRO_100, "文案=%s" % t100)
	_check("T7 一次性：consume 后 seen 置位 ∧ 二次 consume 返回空串",
		Meta.boost_intro_seen and not Meta._boost_intro_pending and Meta.consume_boost_intro() == "", "")
	Meta._boost_intro_pending = true
	Meta.set_setting("boost_res", 85)
	var t85 := Meta.consume_boost_intro()
	_check("T7 85 档横幅：原文案（含「画面略糊」）", t85 == INTRO_SCALED, "文案=%s" % t85)
	Meta._boost_intro_pending = true
	Meta.set_setting("boost_res", 75)
	_check("T7 75 档横幅：原文案（含「画面略糊」）", Meta.consume_boost_intro() == INTRO_SCALED, "")
	Meta.set_setting("boost_res", 100)
	_check("T7 非待播不播（一次性语义不变）：consume 返回空串", Meta.consume_boost_intro() == "", "")


# ── T8 诊断 促N 口径文档 ──────────────────────────────────────────

func _t8_docs() -> void:
	print("── T8 诊断 促N 口径文档 ──")
	var dsrc := FileAccess.get_file_as_string(DEBUG_SRC)
	_check("T8 导出口径头：促N 值域补 3（百分号仍双写转义）",
		dsrc.contains("促N（R269）=保帧模式状态键 0 关/1 开85%%/2 开75%%/3 开100%%"), "")
	_check("T8 诊断行注释：促%d 值域含 3 开100%",
		dsrc.contains("0 关/1 开85%/2 开75%/3 开100%（PerfGovernor.boost_diag_state 单源）"), "")
	var gsrc := FileAccess.get_file_as_string(GOV_SRC)
	_check("T8 促键读口注释：0/1/2/3 四值", gsrc.contains("0=关/1=开85%/2=开75%/3=开100%"), "")


# ── 收尾 / 守卫 ───────────────────────────────────────────────────

func _cleanup() -> void:
	PerfGovernor.boost_override = -1
	PerfGovernor._test_reset()
	PerfGovernor.set_process(_saved_gov_proc)
	DebugStats.set_process(_saved_dbg_proc)
	GameConfig.mobile_override = _saved_mobile
	_gl.state = GameConst.GameStatus.MENU
	GameLoop._s_boost_applied_notch = 0
	Meta._settings = _saved_settings.duplicate()    # 入口快照还原（含 perf_boost/boost_res）
	Meta.boost_intro_seen = _saved_intro_seen
	Meta._boost_intro_pending = _saved_intro_pending
	Meta._save()
	_gl.queue_free()
	await tree.process_frame


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 2, EXPECTED_CASES], _pass + _fail + 2 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 2))
	_check("Z2 出口净场：注入口复位（boost_override -1 / mobile_override 回进套件值）∧ 已应用档 0",
		PerfGovernor.boost_override == -1 and GameConfig.mobile_override == _saved_mobile
			and GameLoop.boost_applied_notch() == 0,
		"ov=%d mob=%d 档=%d" % [PerfGovernor.boost_override, GameConfig.mobile_override,
			GameLoop.boost_applied_notch()])
