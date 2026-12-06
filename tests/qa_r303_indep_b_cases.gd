# tests/qa_r303_indep_b_cases.gd —— R303 独立验证 B 组用例体（独立测试工程师设计，
# 非 qa_r303_boost100_cases 的翻版；入口 tests/qa_r303_indep_b.gd 运行时 load）。
# 分组（任务书 B1-B8）：
#   G0 90 档守卫缺省臂（进套件首条——本进程尚无写点碰 GameLoop 静态）；
#   N boost_res 归一化 + perf_boost 钳制（B1）；
#   R 分辨率档读口 notch + 促键四值（B2）；
#   D 平台垫值分叉（无头 0/85 契约、手机 1/85、桌面窗口臂直调+源文本）（B3）；
#   A 分辨率应用器（100 档走档 0、HUD 补偿、100→85→75→100 链、关回落、迁移链）（B4）；
#   C 设置行四态循环（取值/写序/文案/颜色/菜单域作用域）（B5）；
#   X 诊断行 促N 四态与键序（B8）；
#   S 存档兼容（盘上读写回环/旧档缺键垫值/脏值归一/横幅分叉与一次性）（B6）；
#   G 90 档守卫运行态臂（B7）；
#   Z 用例数守卫 + 出口净场。
# 夹具纪律：Meta._settings 入口快照整份还原 + _save；注入口用毕复位；盘档手工改写
# 前先取原文备份、用毕写回（诊断盘档 sandbox 内，不碰真实存档）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const GAME_LOOP_SRC := "res://scripts/loop/game_loop.gd"
const META_SRC := "res://scripts/meta/meta_manager.gd"
const GOV_SRC := "res://autoload/perf_governor.gd"
const DEBUG_SRC := "res://autoload/debug_stats.gd"
const EXPECTED_CASES := 70                    # 用例数守卫（增删用例时同步）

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


class DiagStub extends Node:
	# 诊断行最小桩（_diag_format_line 鸭式消费面——独立定义，接口同 qa_r269_bucketprobe 先例）
	var state: int = 0                           # GameConst.GameStatus.BOOT
	var stage_probe_us: Dictionary = {}
	var stage_probe_us_peak: Dictionary = {}
	var counts: Dictionary = {}

	func diag_counts() -> Dictionary:
		return counts

	func diag_reset_stage_peaks() -> void:
		pass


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
	_g0_guard_default()                                # 必须最先跑：本进程尚无写点碰过 GameLoop 静态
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
		"ready=%s state=%d" % [str(_gl.boot_ready), int(_gl.state)])
	# 无头契约钉值（垫值 0/85）：写口写即存落盘，收尾整份还原
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)
	_n_normalize()
	_r_readport()
	_d_pad()
	_a_apply()
	_c_cycle()
	_x_diag()
	_s_save()
	_g_guard()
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
	_gl.name = "R303IndepBGameLoop"
	tree.get_root().add_child(_gl)                    # _ready → boot（池预热/事件链全环）


# ── G0 90 档守卫缺省臂（B7 首触） ─────────────────────────────────

func _g0_guard_default() -> void:
	print("── G0 90 档守卫缺省臂（进套件首条） ──")
	_check("G0a GameLoop.sim90_guard_enabled 缺省为 true（本批默认改开）",
		GameLoop.sim90_guard_enabled == true, "值=%s" % str(GameLoop.sim90_guard_enabled))
	_check("G0b GameLoop.screen_hz_override 缺省 -1（不钉屏刷新）",
		GameLoop.screen_hz_override == -1.0, "值=%s" % str(GameLoop.screen_hz_override))
	_check("G0c GameLoop.sim30_override 缺省 -1（真值）",
		GameLoop.sim30_override == -1, "值=%d" % GameLoop.sim30_override)


# ── N boost_res 归一化 + perf_boost 钳制（B1） ────────────────────

func _n_normalize() -> void:
	print("── N boost_res 归一化 + perf_boost 钳制（B1） ──")
	var tbl: Array = [[100, 100], [85, 85], [75, 75], [90, 85], [70, 75], [80, 85],
		[0, 75], [-20, 75], [85.9, 85], [99.9, 85], [100.9, 100], [74.5, 75], ["76", 85]]
	var bad_direct := ""
	var bad_round := ""
	for c in tbl:
		var got: Variant = Meta._normalized_setting("boost_res", c[0])
		if got == null or int(got) != int(c[1]):
			bad_direct += " %s→%s" % [str(c[0]), str(got)]
		Meta.set_setting("boost_res", c[0])
		if int(Meta.settings("boost_res")) != int(c[1]):
			bad_round += " %s→存%s" % [str(c[0]), str(Meta.settings("boost_res"))]
	_check("N1 boost_res 归一化 %d 组（≤75→75 / 76..99→85 / ≥100→100，含 0/负数/非整数/数字串）：直调 + 写口读回双口径一致"
		% tbl.size(), bad_direct == "" and bad_round == "", bad_direct + bad_round)
	var ptbl: Array = [[-7, 0], [0, 0], [1, 1], [2, 1], [9, 1], [1.9, 1]]
	var bad_pb := ""
	for c in ptbl:
		if int(Meta._normalized_setting("perf_boost", c[0])) != int(c[1]):
			bad_pb += " %s→%s" % [str(c[0]), str(Meta._normalized_setting("perf_boost", c[0]))]
		Meta.set_setting("perf_boost", c[0])
		if int(Meta.settings("perf_boost")) != int(c[1]):
			bad_pb += " 存%s" % str(Meta.settings("perf_boost"))
	_check("N2 perf_boost 钳制不变（clampi(int,0,1)：<0→0 / >1→1 / 非整数截断）", bad_pb == "", bad_pb)
	_check("N3 其它键分支不受本批影响：perf_mode 7→1 ∧ fx_quality 5→2 ∧ fps_cap 200→144 ∧ 未知键→null",
		int(Meta._normalized_setting("perf_mode", 7)) == 1
			and int(Meta._normalized_setting("fx_quality", 5)) == 2
			and int(Meta._normalized_setting("fps_cap", 200)) == 144
			and Meta._normalized_setting("no_such_key_qab", 1) == null, "")
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)


# ── R 分辨率档读口 notch + 促键四值（B2） ─────────────────────────

func _r_readport() -> void:
	print("── R 分辨率档读口 notch + 促键四值（B2） ──")
	var dirty: Array = [[100, 100], [85, 85], [75, 75], [90, 85], [70, 75], [76, 85],
		[-3, 75], [999, 100], [0, 75]]
	var bad_d := ""
	for c in dirty:
		Meta._settings["boost_res"] = c[0]            # 直写绕过写口：验读口自己对脏值归档
		if PerfGovernor.boost_res_notch() != int(c[1]):
			bad_d += " %s→%d" % [str(c[0]), PerfGovernor.boost_res_notch()]
	_check("R1 notch 读口对直写脏值自归档 %d 组（100→100/85→85/75→75/90·76→85/70·0·负→75/999→100）"
		% dirty.size(), bad_d == "", bad_d)
	Meta._settings.erase("boost_res")
	_check("R2 缺键：回默认表 85 → notch 85",
		int(Meta.settings("boost_res")) == 85 and PerfGovernor.boost_res_notch() == 85,
		"读=%s 档=%d" % [str(Meta.settings("boost_res")), PerfGovernor.boost_res_notch()])
	Meta.set_setting("boost_res", 85)
	var stbl: Array = [[0, 100, 0], [0, 85, 0], [0, 75, 0], [1, 100, 3], [1, 85, 1], [1, 75, 2]]
	var bad_s := ""
	for c in stbl:
		Meta.set_setting("perf_boost", int(c[0]))
		Meta.set_setting("boost_res", int(c[1]))
		if PerfGovernor.boost_diag_state() != int(c[2]):
			bad_s += " 开%d/档%d→%d" % [int(c[0]), int(c[1]), PerfGovernor.boost_diag_state()]
	_check("R3 促键四值：关恒 0（三档值都不旁路）∧ 开+100→3 ∧ 开+85→1 ∧ 开+75→2", bad_s == "", bad_s)
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 100)
	PerfGovernor.boost_override = 1
	_check("R4 注入口：boost_override=1 压过设置关（设置 100 档）→ 促键 3",
		PerfGovernor.boost_diag_state() == 3, "促键=%d" % PerfGovernor.boost_diag_state())
	PerfGovernor.boost_override = 0
	_check("R5 注入口：boost_override=0 强关 → 促键 0", PerfGovernor.boost_diag_state() == 0, "")
	PerfGovernor.boost_override = -1
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)


# ── D 平台垫值分叉（B3） ──────────────────────────────────────────

func _d_pad() -> void:
	print("── D 平台垫值分叉（B3） ──")
	GameConfig.mobile_override = -1
	Meta._settings.erase("perf_boost")
	Meta._settings.erase("boost_res")
	Meta.boost_intro_seen = false
	Meta._boost_intro_pending = false
	Meta._boost_pad_defaults()
	_check("D1 无头垫值契约：perf_boost==0 ∧ boost_res==85 ∧ 不置待播 ∧ boost_mode() false",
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
	_check("D2 手机垫值（mobile_override=1）：perf_boost==1（默认开不变）∧ boost_res==85（手机档不因本批变 100）∧ 待播置位",
		int(Meta._settings.get("perf_boost", -99)) == 1
			and int(Meta._settings.get("boost_res", -99)) == 85
			and Meta._boost_intro_pending,
		"pb=%s br=%s" % [str(Meta._settings.get("perf_boost")), str(Meta._settings.get("boost_res"))])
	Meta.boost_intro_seen = true
	Meta._boost_intro_pending = false
	Meta._settings.erase("perf_boost")
	Meta._settings.erase("boost_res")
	Meta._boost_pad_defaults()
	_check("D3 手机垫值配已播 seen=true：不置待播（一次性语义保持）",
		int(Meta._settings.get("perf_boost", -99)) == 1 and not Meta._boost_intro_pending, "")
	var res_bad := ""
	var res_tbl: Array = [[false, false, 100], [true, false, 85], [false, true, 85], [true, true, 85]]
	for c in res_tbl:
		if Meta._boost_res_default_for(bool(c[0]), bool(c[1])) != int(c[2]):
			res_bad += " 手机%s/无头%s→%d" % [str(c[0]), str(c[1]),
				Meta._boost_res_default_for(bool(c[0]), bool(c[1]))]
	_check("D4 _boost_res_default_for 直调四臂：桌面窗口→100 ∧ 手机→85 ∧ 无头→85（桌面窗口臂唯一可达口）",
		res_bad == "", res_bad)
	_check("D5 _boost_default_for 直调：mobile→1 ∧ 无头非 mobile→0（无头契约恒关）",
		Meta._boost_default_for(true) == 1 and Meta._boost_default_for(false) == 0,
		"mobile=%d 非mobile=%d" % [Meta._boost_default_for(true), Meta._boost_default_for(false)])
	var msrc := FileAccess.get_file_as_string(META_SRC)
	var i0 := msrc.find("static func _boost_pad_headless")
	var i1 := msrc.find("static func _boost_res_default_for")
	var region: String = msrc.substr(i0, i1 - i0) if (i0 >= 0 and i1 > i0) else ""
	_check("D6 桌面窗口 perf_boost 臂（无头进程跑不到）源文本锁：垫值区段含「return 0 if _boost_pad_headless() else 1」",
		region.contains("return 0 if _boost_pad_headless() else 1"), "")
	_check("D7 垫值区段无头判据单点：DisplayServer.get_name() 只出现在 _boost_pad_headless 一处（两键共用）",
		i0 >= 0 and region.count("DisplayServer.get_name()") == 1,
		"判据次数=%d" % (region.count("DisplayServer.get_name()") if i0 >= 0 else -1))
	var saves_before: int = Meta.diag_save_calls
	Meta._settings.erase("perf_boost")
	Meta._settings.erase("boost_res")
	Meta._boost_pad_defaults()
	_check("D8 垫值只写内存不落盘：diag_save_calls 计数零变化",
		Meta.diag_save_calls == saves_before,
		"前=%d 后=%d" % [saves_before, Meta.diag_save_calls])
	GameConfig.mobile_override = -1
	Meta.boost_intro_seen = false
	Meta._boost_intro_pending = false
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)


# ── A 分辨率应用器（B4） ──────────────────────────────────────────

func _a_apply() -> void:
	print("── A 分辨率应用器：100 档走档 0 + 档链 + 关回落（B4） ──")
	PerfGovernor.boost_override = -1
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 100)
	_gl.state = GameConst.GameStatus.PLAYING          # 活战态（直写同 r269/r270 先例；收尾回 MENU）
	var win := _gl.get_window()
	_gl._apply_boost_resolution()
	var css_base: Vector2i = win.content_scale_size
	var zoom_base: Vector2 = _gl.camera.zoom
	_check("A1 前置：保帧关 + 活战态 → 基线 720×1280 ∧ zoom 1 ∧ 已应用档 0（实例+镜像）∧ HUD 补偿 1",
		css_base == Vector2i(720, 1280) and zoom_base == Vector2.ONE
			and GameLoop.boost_applied_notch() == 0 and int(_gl._boost_applied_notch) == 0
			and is_equal_approx(_gl.hud._boost_scale, 1.0),
		"css=%s zoom=%s 档=%d hud=%s" % [str(css_base), str(zoom_base),
			GameLoop.boost_applied_notch(), str(_gl.hud._boost_scale)])
	Meta.set_setting("perf_boost", 1)                 # 写口热切：settings_changed → 应用器
	_check("A2 开 + 100 档热切：css/zoom/HUD 补偿逐位不动 ∧ 已应用档 0 ∧ 世界分母 1.0 ∧ 促键 3",
		win.content_scale_size == css_base and _gl.camera.zoom == zoom_base
			and is_equal_approx(_gl.hud._boost_scale, 1.0)
			and GameLoop.boost_applied_notch() == 0 and int(_gl._boost_applied_notch) == 0
			and is_equal_approx(GameLoop.boost_world_div(), 1.0)
			and PerfGovernor.boost_diag_state() == 3,
		"css=%s zoom=%s hud=%s 档=%d 促=%d" % [str(win.content_scale_size), str(_gl.camera.zoom),
			str(_gl.hud._boost_scale), GameLoop.boost_applied_notch(), PerfGovernor.boost_diag_state()])
	var n_resize: Array = [0]
	var rec := func() -> void:
		n_resize[0] += 1
	win.size_changed.connect(rec)
	_gl._apply_boost_resolution()
	_gl._apply_boost_resolution()
	win.size_changed.disconnect(rec)
	_check("A3 100 档同档重入×2：size_changed 零发射（画布零重分配）",
		n_resize[0] == 0, "发射=%d" % int(n_resize[0]))
	win.size_changed.connect(rec)
	Meta.set_setting("boost_res", 85)                 # 100 → 85
	var n85: int = n_resize[0]
	win.size_changed.disconnect(rec)
	_check("A4 100→85：css 612×1088 ∧ zoom 0.85 ∧ 已应用档 1 ∧ HUD 补偿 0.85 ∧ 分母 0.85 ∧ 促键 1 ∧ size_changed 有发射",
		win.content_scale_size == Vector2i(612, 1088) and _gl.camera.zoom == Vector2(0.85, 0.85)
			and GameLoop.boost_applied_notch() == 1 and int(_gl._boost_applied_notch) == 1
			and is_equal_approx(_gl.hud._boost_scale, 0.85)
			and is_equal_approx(GameLoop.boost_world_div(), 0.85)
			and PerfGovernor.boost_diag_state() == 1 and n85 >= 1,
		"css=%s zoom=%s hud=%s 发射=%d" % [str(win.content_scale_size), str(_gl.camera.zoom),
			str(_gl.hud._boost_scale), n85])
	Meta.set_setting("boost_res", 75)                 # 85 → 75
	_check("A5 85→75：css 540×960 ∧ zoom 0.75 ∧ 已应用档 2 ∧ HUD 补偿 0.75 ∧ 促键 2",
		win.content_scale_size == Vector2i(540, 960) and _gl.camera.zoom == Vector2(0.75, 0.75)
			and GameLoop.boost_applied_notch() == 2 and int(_gl._boost_applied_notch) == 2
			and is_equal_approx(_gl.hud._boost_scale, 0.75)
			and PerfGovernor.boost_diag_state() == 2,
		"css=%s zoom=%s hud=%s" % [str(win.content_scale_size), str(_gl.camera.zoom),
			str(_gl.hud._boost_scale)])
	Meta.set_setting("boost_res", 100)                # 75 → 100
	_check("A6 75→100：回基线 720×1280 ∧ zoom 1 ∧ 已应用档 0 ∧ HUD 补偿复位 1 ∧ 分母 1.0",
		win.content_scale_size == css_base and _gl.camera.zoom == zoom_base
			and GameLoop.boost_applied_notch() == 0 and int(_gl._boost_applied_notch) == 0
			and is_equal_approx(_gl.hud._boost_scale, 1.0)
			and is_equal_approx(GameLoop.boost_world_div(), 1.0),
		"css=%s zoom=%s hud=%s" % [str(win.content_scale_size), str(_gl.camera.zoom),
			str(_gl.hud._boost_scale)])
	Meta.set_setting("perf_boost", 0)                 # 关模式回落
	_check("A7 保帧关回落（从开+100 直接关）：基线 ∧ 档 0 ∧ 促键 0",
		win.content_scale_size == css_base and _gl.camera.zoom == zoom_base
			and GameLoop.boost_applied_notch() == 0 and PerfGovernor.boost_diag_state() == 0,
		"css=%s 档=%d" % [str(win.content_scale_size), GameLoop.boost_applied_notch()])
	Meta.set_setting("perf_boost", 1)
	_gl.state = GameConst.GameStatus.MENU
	_gl._apply_boost_resolution()
	_check("A8 菜单域开+100：恒基线（活战态门对 100 档同样兜底）",
		win.content_scale_size == css_base and GameLoop.boost_applied_notch() == 0, "")
	var entered := _gl.change_state(GameConst.GameStatus.PLAYING)
	_check("A9 迁移链 MENU→PLAYING（开+100）：迁移成功 ∧ 画布仍基线 ∧ zoom 1 ∧ 档 0（真链也零缩）",
		entered and win.content_scale_size == css_base and _gl.camera.zoom == zoom_base
			and GameLoop.boost_applied_notch() == 0,
		"迁移=%s css=%s 档=%d" % [str(entered), str(win.content_scale_size), GameLoop.boost_applied_notch()])
	_gl.change_state(GameConst.GameStatus.GAME_OVER)
	_gl.change_state(GameConst.GameStatus.MENU)
	_check("A10 出战收放（GAME_OVER→MENU）：基线保持 ∧ 档 0",
		win.content_scale_size == css_base and GameLoop.boost_applied_notch() == 0, "")
	_gl.state = GameConst.GameStatus.MENU
	_gl._apply_boost_resolution()


# ── C 设置行四态循环（B5） ────────────────────────────────────────

func _c_cycle() -> void:
	print("── C 设置行四态循环（B5） ──")
	PerfGovernor.boost_override = -1
	var panel: SettingsPanel = _gl.settings_panel
	_check("C1 前置：设置面板与保帧行在（settings_panel ∧ _boost_btn 非空）",
		panel != null and panel._boost_btn != null, "")
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)                 # 起点：关态 + 存 85
	panel._refresh_toggles()
	var keys: Array = []
	var rec_key := func(p_key: String) -> void:
		keys.append(p_key)
	Meta.settings_changed.connect(rec_key)
	var steps: Array = [
		[100, 1, "✓ 开·100%"],
		[85, 1, "✓ 画质85%"],
		[75, 1, "✓ 画质75%"],
		[75, 0, "✗ 关"],
		[100, 1, "✓ 开·100%"],
	]
	var bad := ""
	for i in steps.size():
		keys.clear()
		panel._on_boost_cycle()
		var s: Array = steps[i]
		var got_res := int(Meta.settings("boost_res"))
		var got_pb := int(Meta.settings("perf_boost"))
		var txt := String(panel._boost_btn.text)
		if got_res != int(s[0]) or got_pb != int(s[1]) or txt != String(s[2]):
			bad += " 第%d步(res=%d,pb=%d,文案=%s)" % [i + 1, got_res, got_pb, txt]
	Meta.settings_changed.disconnect(rec_key)
	_check("C2 四态循环五点：关→开·100%→开·画质85%→开·画质75%→关→再开·100%（boost_res/perf_boost 取值 + 行文案逐步）",
		bad == "", bad)
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 75)                 # 关态里存 75（关态不回写档值的沿用语义）
	Meta.settings_changed.connect(rec_key)
	keys.clear()
	panel._on_boost_cycle()
	var order_ok_1: bool = keys == ["boost_res", "perf_boost"]
	_check("C3 关态（存 75）点击写序：先 boost_res(100) 后 perf_boost(1)——恰两键按此序",
		order_ok_1 and int(Meta.settings("boost_res")) == 100
			and int(Meta.settings("perf_boost")) == 1,
		"写序=%s" % str(keys))
	keys.clear()
	panel._on_boost_cycle()                           # 100 → 85
	var order_ok_2: bool = keys == ["boost_res", "perf_boost"]
	var res_after_2 := int(Meta.settings("boost_res"))
	keys.clear()
	panel._on_boost_cycle()                           # 85 → 75
	keys.clear()
	panel._on_boost_cycle()                           # 75 → 关
	Meta.settings_changed.disconnect(rec_key)
	_check("C4 开态内切档（100→85）写序保持：先 boost_res 后 perf_boost",
		order_ok_2 and res_after_2 == 85,
		"写序拍板=%s 100→85后档=%d" % [str(["boost_res", "perf_boost"] if order_ok_2 else keys), res_after_2])
	_check("C5 75→关 点击写序：仅 perf_boost 一键（boost_res 存 75 不回写）",
		keys == ["perf_boost"] and int(Meta.settings("perf_boost")) == 0
			and int(Meta.settings("boost_res")) == 75,
		"写序=%s res=%d" % [str(keys), int(Meta.settings("boost_res"))])
	var texts_bad := ""
	var color_bad := ""
	var expect_texts: Array = ["✗ 关", "✓ 画质85%", "✓ 画质75%", "✓ 开·100%"]
	var expect_colors: Array = [PopPalette.INK_SOFT, PopPalette.SUCCESS, PopPalette.SUCCESS,
		PopPalette.SUCCESS]
	var stbl: Array = [[0, 100, 0], [1, 100, 3], [1, 85, 1], [1, 75, 2]]
	for c in stbl:
		Meta.set_setting("perf_boost", int(c[0]))
		Meta.set_setting("boost_res", int(c[1]))
		panel._refresh_toggles()
		var st := PerfGovernor.boost_diag_state()
		var txt := String(panel._boost_btn.text)
		var col: Color = panel._boost_btn.get_theme_color("font_color")
		if txt != String(expect_texts[int(c[2])]):
			texts_bad += " 态%d→%s" % [int(c[2]), txt]
		if col != expect_colors[int(c[2])]:
			color_bad += " 态%d→%s" % [int(c[2]), str(col)]
	_check("C6 行文案四态按下标渲染（促键 0/1/2/3 → 关/画质85%/画质75%/开·100%）", texts_bad == "", texts_bad)
	_check("C7 行颜色四态（关=INK_SOFT 弱化，三开档=SUCCESS）", color_bad == "", color_bad)
	_check("C8 四文案互不相同（四态肉眼可分辨）",
		expect_texts[0] != expect_texts[1] and expect_texts[0] != expect_texts[2]
			and expect_texts[0] != expect_texts[3] and expect_texts[1] != expect_texts[2]
			and expect_texts[1] != expect_texts[3] and expect_texts[2] != expect_texts[3], "")
	_gl.state = GameConst.GameStatus.MENU
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)
	_gl._apply_boost_resolution()
	var css_menu: Vector2i = _gl.get_window().content_scale_size
	panel._on_boost_cycle()                           # → 开·100
	panel._on_boost_cycle()                           # → 开·85
	panel._on_boost_cycle()                           # → 开·75
	_check("C9 菜单态循环三点全程：画布保持 720×1280 ∧ 已应用档 0（菜单域切档不缩画布）∧ 值落 1/75",
		_gl.get_window().content_scale_size == css_menu and GameLoop.boost_applied_notch() == 0
			and int(Meta.settings("perf_boost")) == 1 and int(Meta.settings("boost_res")) == 75,
		"css=%s 档=%d" % [str(_gl.get_window().content_scale_size), GameLoop.boost_applied_notch()])
	var entered := _gl.change_state(GameConst.GameStatus.PLAYING)
	_check("C10 菜单态循环后入战：迁移链按当前档 75 应用（540×960 ∧ zoom 0.75——活战态作用域不破）",
		entered and _gl.get_window().content_scale_size == Vector2i(540, 960)
			and _gl.camera.zoom == Vector2(0.75, 0.75),
		"迁移=%s css=%s zoom=%s" % [str(entered),
			str(_gl.get_window().content_scale_size), str(_gl.camera.zoom)])
	_gl.change_state(GameConst.GameStatus.GAME_OVER)
	_gl.change_state(GameConst.GameStatus.MENU)
	_check("C11 回菜单收放：基线 720×1280 ∧ 档 0",
		_gl.get_window().content_scale_size == css_menu and GameLoop.boost_applied_notch() == 0,
		"css=%s 档=%d" % [str(_gl.get_window().content_scale_size), GameLoop.boost_applied_notch()])
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)
	_gl._apply_boost_resolution()


# ── X 诊断行 促N 四态与行格式（B8） ───────────────────────────────

func _x_diag() -> void:
	print("── X 诊断行 促N 四态与行格式（B8） ──")
	PerfGovernor.boost_override = -1
	var stbl: Array = [[0, 100, 0], [1, 100, 3], [1, 85, 1], [1, 75, 2]]
	var re := RegEx.new()
	re.compile(" 促(\\d)(?: |$)")
	var bad_sub := ""
	var bad_re := ""
	for c in stbl:
		Meta.set_setting("perf_boost", int(c[0]))
		Meta.set_setting("boost_res", int(c[1]))
		var stub := DiagStub.new()
		var line: String = DebugStats._diag_format_line(stub, Time.get_ticks_msec())
		stub.free()
		if not line.contains("促%d" % int(c[2])):
			bad_sub += " 开%d/档%d 行无促%d" % [int(c[0]), int(c[1]), int(c[2])]
		var m: RegExMatch = re.search(line)
		if m == null or int(m.get_string(1)) != int(c[2]):
			bad_re += " 开%d/档%d 正则值=%s" % [int(c[0]), int(c[1]),
				"无" if m == null else m.get_string(1)]
	_check("X1 促N 四态输出：关→促0 ∧ 开100→促3 ∧ 开85→促1 ∧ 开75→促2（子串 + 行尾正则双口径）",
		bad_sub == "" and bad_re == "", bad_sub + bad_re)
	var stub := DiagStub.new()
	var line2: String = DebugStats._diag_format_line(stub, Time.get_ticks_msec())
	stub.free()
	var i_ju := line2.find(" 拒")
	var i_cu := line2.find(" 促")
	var i_step := line2.find(" 步µs")
	_check("X2 键序冻结：拒 < 促 < 步µs（促N 值域扩到 3 不挪键位）",
		i_ju >= 0 and i_cu > i_ju and (i_step < 0 or i_step > i_cu),
		"拒=%d 促=%d 步µs=%d" % [i_ju, i_cu, i_step])
	var dsrc := FileAccess.get_file_as_string(DEBUG_SRC)
	_check("X3 诊断行注释值域补 3 开100%（0 关/1 开85%/2 开75%/3 开100%）",
		dsrc.contains("0 关/1 开85%/2 开75%/3 开100%"), "")
	_check("X4 导出口径头值域补 3（%% 转义形态同步）",
		dsrc.contains("0 关/1 开85%%/2 开75%%/3 开100%%"), "")
	Meta.set_setting("perf_boost", 0)
	Meta.set_setting("boost_res", 85)


# ── S 存档兼容（B6） ──────────────────────────────────────────────

func _s_save() -> void:
	print("── S 存档兼容（B6） ──")
	PerfGovernor.boost_override = -1
	var bad_loop := ""
	for v in [100, 85, 75]:
		Meta.set_setting("boost_res", v)              # 写口自动 _save
		Meta._load()                                  # 从盘读回
		if int(Meta.settings("boost_res")) != int(v):
			bad_loop += " %d→读回%s" % [int(v), str(Meta.settings("boost_res"))]
	_check("S1 设 100/85/75 → 落盘 → _load 读回原值（三档盘上回环不变）", bad_loop == "", bad_loop)
	Meta.set_setting("perf_boost", 1)
	Meta._load()
	_check("S2 perf_boost 1 落盘读回 1（开关位盘上回环不变）",
		int(Meta.settings("perf_boost")) == 1, "读=%s" % str(Meta.settings("perf_boost")))
	var before_craft: Dictionary = Meta._settings.duplicate()
	var disk_txt := FileAccess.get_file_as_string(Meta.save_path())
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "values", {"perf_boost": 1, "boost_res": 85})
	cfg.save(Meta.save_path())
	Meta._load()
	_check("S3 旧档模拟（两档期档面：perf_boost 1 + boost_res 85）→ 读回 85/1 不变",
		int(Meta.settings("boost_res")) == 85 and int(Meta.settings("perf_boost")) == 1,
		"res=%s pb=%s" % [str(Meta.settings("boost_res")), str(Meta.settings("perf_boost"))])
	cfg.set_value("settings", "values", {"perf_boost": 1, "boost_res": 75})
	cfg.save(Meta.save_path())
	Meta._load()
	_check("S4 旧档 75 → 读回 75 不变", int(Meta.settings("boost_res")) == 75,
		"res=%s" % str(Meta.settings("boost_res")))
	cfg.set_value("settings", "values", {})
	cfg.save(Meta.save_path())
	Meta._load()
	_check("S5 旧档缺键：_settings 空 ∧ settings() 回默认表（perf_boost 0 / boost_res 85）",
		Meta._settings.is_empty() and int(Meta.settings("perf_boost")) == 0
			and int(Meta.settings("boost_res")) == 85,
		"空=%s pb=%s br=%s" % [str(Meta._settings.is_empty()),
			str(Meta.settings("perf_boost")), str(Meta.settings("boost_res"))])
	var saves_before: int = Meta.diag_save_calls
	Meta._boost_pad_defaults()
	_check("S6 缺键垫值（无头契约）：内存垫 0/85 ∧ 不落盘（diag_save_calls 不变）",
		int(Meta._settings.get("perf_boost", -99)) == 0
			and int(Meta._settings.get("boost_res", -99)) == 85
			and Meta.diag_save_calls == saves_before,
		"pb=%s br=%s 写盘=%d→%d" % [str(Meta._settings.get("perf_boost")),
			str(Meta._settings.get("boost_res")), saves_before, Meta.diag_save_calls])
	cfg.set_value("settings", "values", {"boost_res": 90})
	cfg.save(Meta.save_path())
	Meta._load()
	_check("S7 旧档脏值 90 → 读档归一 85（读档与写档同归一口）",
		int(Meta.settings("boost_res")) == 85, "res=%s" % str(Meta.settings("boost_res")))
	var fw := FileAccess.open(Meta.save_path(), FileAccess.WRITE)   # 盘档原文写回
	if fw != null:
		fw.store_string(disk_txt)
		fw = null
	Meta._load()
	_check("S8 盘档还原：_load 后设置面回进组前快照（逐键相等）",
		Meta._settings == before_craft, "现=%s 期望=%s" % [str(Meta._settings), str(before_craft)])
	# 首启横幅分叉 + 一次性
	Meta.set_setting("perf_boost", 1)
	Meta.boost_intro_seen = false
	Meta._boost_intro_pending = true
	Meta.set_setting("boost_res", 100)
	var t100 := Meta.consume_boost_intro()
	_check("S9 100 档横幅：不含「画面略糊」∧ 含「特效」提示 ∧ 含「保帧模式」",
		not t100.contains("画面略糊") and t100.contains("特效") and t100.contains("保帧模式"),
		"文案=%s" % t100)
	_check("S10 一次性语义：consume 后 seen 置位 ∧ pending 清 ∧ 二次 consume 空串",
		Meta.boost_intro_seen and not Meta._boost_intro_pending
			and Meta.consume_boost_intro() == "", "")
	Meta._boost_intro_pending = true
	Meta.set_setting("boost_res", 85)
	_check("S11 85 档横幅原文案不变（含「画面略糊」）",
		Meta.consume_boost_intro().contains("画面略糊"), "")
	Meta._boost_intro_pending = true
	Meta.set_setting("boost_res", 75)
	_check("S12 75 档横幅原文案不变（含「画面略糊」）",
		Meta.consume_boost_intro().contains("画面略糊"), "")
	Meta._load()
	_check("S13 seen 持久化：consume 落盘后 _load 读回 boost_intro_seen true",
		Meta.boost_intro_seen, "seen=%s" % str(Meta.boost_intro_seen))


# ── G 90 档守卫运行态臂（B7） ─────────────────────────────────────

func _g_guard() -> void:
	print("── G 90 档守卫运行态臂（B7；缺省臂已进套件首条 G0 验过） ──")
	GameLoop.sim_refresh_profile()
	GameConfig.mobile_override = -1
	GameLoop.screen_hz_override = -1.0
	var raw_hz: float = DisplayServer.screen_get_refresh_rate()
	_check("G1 非手机真值臂：sim90_effective() false（无头刷新率读数如实记录在详情）",
		GameLoop.sim90_effective() == false, "读数=%s" % str(raw_hz))
	GameConfig.mobile_override = 1
	GameLoop.sim_refresh_profile()
	_check("G2 手机 + 无头真实刷新率：守卫不放行（无头早退臂）",
		GameLoop.sim90_effective() == false, "读数=%s" % str(raw_hz))
	GameLoop.screen_hz_override = 60.0
	GameLoop.sim_refresh_profile()
	_check("G3 手机 + 60Hz 注入：守卫不放行（60Hz 屏永不入 90 档）",
		GameLoop.sim90_effective() == false, "")
	GameLoop.screen_hz_override = 120.0
	Meta.set_setting("fps_cap", 0)                    # 先钉不限（S 组 _load 会带回盘上旧 fps_cap）
	GameLoop.sim_refresh_profile()
	_check("G4 手机 + 120Hz + fps_cap 不限(0)：守卫放行（正臂自检——默认开没改坏守卫本体）",
		GameLoop.sim90_effective() == true, "")
	Meta.set_setting("fps_cap", 60)
	GameLoop.sim_refresh_profile()
	_check("G5 手机 + 120Hz + fps_cap 60（默认装机口径）：不放行",
		GameLoop.sim90_effective() == false, "")
	var cap_bad := ""
	for cap in [90, 120, 144]:
		Meta.set_setting("fps_cap", cap)
		GameLoop.sim_refresh_profile()
		if not GameLoop.sim90_effective():
			cap_bad += " cap%d不放行" % int(cap)
	_check("G6 fps_cap 90/120/144：均放行（解锁口径逐档成立）", cap_bad == "", cap_bad)
	Meta.set_setting("fps_cap", 0)
	GameLoop.sim_refresh_profile()
	GameLoop.sim90_guard_enabled = false
	GameLoop.sim_refresh_profile()
	_check("G7 守卫开关 false：全达标配置也不放行（开关是总闸）",
		GameLoop.sim90_effective() == false, "")
	GameLoop.sim90_guard_enabled = true
	GameLoop.sim_refresh_profile()
	GameLoop.sim30_override = -4
	GameLoop.sim_refresh_profile()
	_check("G8 sim30_override=-4 完整 90 档形态哨兵：sim90_effective() true ∧ sim_hz_target() 90 ∧ sim_interp_effective() true",
		GameLoop.sim90_effective() and GameLoop.sim_hz_target() == 90
			and GameLoop.sim_interp_effective() == true, "")
	GameLoop.sim90_guard_enabled = false
	GameLoop.sim_refresh_profile()
	_check("G9 哨兵短路在守卫之前：守卫开关 false 时 -4 仍生效（注入口语义与 HEAD 一致）",
		GameLoop.sim90_effective() == true, "")
	GameLoop.sim30_override = -1
	GameLoop.sim90_guard_enabled = true
	GameLoop.screen_hz_override = -1.0
	GameLoop.sim_refresh_profile()
	var gsrc := FileAccess.get_file_as_string(GAME_LOOP_SRC)
	var ig := gsrc.find("static func _sim90_guard")
	var i_guard := gsrc.find("if not sim90_guard_enabled:", ig)
	var i_mobile := gsrc.find("if not GameConfig.is_mobile():", ig)
	_check("G10 源文本锁：_sim90_guard 首条件即 sim90_guard_enabled（默认开关=总闸，HEAD 同序）",
		ig >= 0 and i_guard >= 0 and i_mobile > i_guard,
		"guard=%d mobile=%d" % [i_guard, i_mobile])
	GameConfig.mobile_override = -1
	GameLoop.sim_refresh_profile()


# ── 收尾 / 守卫 ───────────────────────────────────────────────────

func _cleanup() -> void:
	PerfGovernor.boost_override = -1
	PerfGovernor._test_reset()
	PerfGovernor.set_process(_saved_gov_proc)
	DebugStats.set_process(_saved_dbg_proc)
	GameConfig.mobile_override = _saved_mobile
	Engine.max_fps = 0                                # G 组手机注入臂动过 fps_cap 应用——无头回零帽基线
	GameLoop.sim90_guard_enabled = true
	GameLoop.screen_hz_override = -1.0
	GameLoop.sim30_override = -1
	GameLoop.sim_refresh_profile()
	_gl.state = GameConst.GameStatus.MENU
	_gl._apply_boost_resolution()                     # 关态 + MENU → 应用器归档 0（窗口/HUD/镜像全回基线）
	Meta._settings = _saved_settings.duplicate()      # 入口快照还原（含 perf_boost/boost_res/fps_cap）
	Meta.boost_intro_seen = _saved_intro_seen
	Meta._boost_intro_pending = _saved_intro_pending
	Meta._save()                                      # 盘档同步还原（沙盒档，不碰真实存档）
	_gl.queue_free()
	await tree.process_frame


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 2, EXPECTED_CASES], _pass + _fail + 2 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 2))
	_check("Z2 出口净场：注入口复位（boost_override -1 / mobile_override 回进套件值）∧ 已应用档 0 ∧ 守卫开关 true ∧ hz 注入 -1 ∧ sim30_override -1",
		PerfGovernor.boost_override == -1 and GameConfig.mobile_override == _saved_mobile
			and GameLoop.boost_applied_notch() == 0 and GameLoop.sim90_guard_enabled == true
			and GameLoop.screen_hz_override == -1.0 and GameLoop.sim30_override == -1,
		"ov=%d mob=%d 档=%d guard=%s hz=%s sim30=%d" % [PerfGovernor.boost_override,
			GameConfig.mobile_override, GameLoop.boost_applied_notch(),
			str(GameLoop.sim90_guard_enabled), str(GameLoop.screen_hz_override),
			GameLoop.sim30_override])
