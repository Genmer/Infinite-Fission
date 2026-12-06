# tests/qa_r301_diag_cases.gd（R301 用例体——入口运行时加载）
# 覆盖（设计稿 §3.3 C-4 / §3.4 / §3.5 + 任务清单 C-T4 / C-T5 / C-T6 / C-T10）：
#   C-T4 敌弹为 0 早退：(a) 无敌弹 60 步不重建 (b) 新敌弹当步入格 (c) 清空后下一步空 + 回退开关。
#   C-T5 行尾八键：D-T1 位序与回退开关 / D-T2 刀窗·砍 / D-T3 绘分 / D-T4 连接门 + 跳字N·跳活·排N·载·加首。
#   C-T6 / C-T10 90 档守卫：开关关、矩阵（开关 true）、真 headless、源文本锁、E-T2 哨兵臂、回落保护与接线。
# 夹具纪律（r289 同款）：Meta 设置入口快照整字典还原 + _save 落盘；注入口用毕复位；
# 盘档自清（RunSave.clear）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0

var tree: SceneTree
var _gl: Node = null
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_settings: Dictionary = {}
var _acquired: Array[Node] = []
var _targets: Array[Node] = []


class DrawStub extends Node2D:
	func _draw() -> void:
		draw_circle(Vector2.ZERO, 4.0, Color.WHITE)


class StubSlash extends RefCounted:
	var window_left: float = 0.0
	var _child_slashes: Array = []


class StubKnifeWeapon extends WeaponBase:
	var _slash_pool: Array = []
	var orbit_field: Node2D = null

	func tick(_p_dt: float) -> void:
		pass


class StubTarget extends Node2D:
	var dead: bool = false
	var hitbox_r: float = 20.0


func _diag_line() -> String:
	return String(DebugStats._diag_format_line(_gl, Time.get_ticks_msec()))


func _has_order(p_line: String, p_keys: Array) -> bool:
	var at := -1
	for k in p_keys:
		var i: int = p_line.find(k, at + 1)
		if i < 0:
			return false
		at = i
	return true


func _mk_slash(p_window_left: float, p_children: int) -> StubSlash:
	var s := StubSlash.new()
	s.window_left = p_window_left
	for _i in range(p_children):
		s._child_slashes.append(_mk_slash(0.2, 0))
	return s


func _mk_target(p_pos: Vector2, p_dead: bool) -> StubTarget:
	var t := StubTarget.new()
	t.dead = p_dead
	tree.root.add_child(t)
	t.position = p_pos
	_targets.append(t)
	return t


func _t6_sim90_guard() -> void:
	print("── C-T6 / C-T10 90 档守卫（开关关 / 矩阵 / headless / 源文本锁 / 回落保护） ──")
	var eng_fps: int = Engine.max_fps
	var eng_hz: int = Engine.physics_ticks_per_second
	var eng_steps: int = Engine.max_physics_steps_per_frame
	var cap0: Variant = Meta._settings.get("fps_cap")
	var cap_applied0: bool = Meta._fps_cap_applied
	var cap_last0: int = Meta._fps_cap_last
	var sent0: int = GameLoop.sim30_override
	GameLoop.sim30_override = -1
	GameLoop._sim90_fallback_clear()
	Meta._fps_cap_applied = false
	Meta._fps_cap_last = -1
	GameConfig.mobile_override = 1
	Meta._settings["fps_cap"] = 0
	# 开关关 → 守卫假（默认值断言在 qa_r303_boost100）
	GameLoop.sim90_guard_enabled = false
	GameLoop.screen_hz_override = 120.0
	GameLoop.sim_refresh_profile()
	_check("C-T10 开关置 false → 守卫假、sim90_effective 假（任何 fps_cap 取值下同现状）",
		not GameLoop._sim90_guard() and not GameLoop.sim90_effective(), "")
	var src := FileAccess.get_file_as_string("res://scripts/loop/game_loop.gd")
	_check("C-T10 源文本锁：不再出现 get_screen_refresh_rate / Engine.get_singleton 取 DisplayServer",
		not src.contains("get_screen_refresh_rate")
		and not src.contains("Engine.get_singleton(\"DisplayServer\")"), "")
	_check("C-T10 源文本锁：直接调用 DisplayServer.screen_get_refresh_rate()",
		src.contains("hz = DisplayServer.screen_get_refresh_rate()"), "")
	# 矩阵（开关 = true）
	GameLoop.sim90_guard_enabled = true
	var matrix := [
		["120Hz + fps_cap 0 → 生效", 120.0, 0, 1, true],
		["120Hz + fps_cap 60 → 不生效（默认装机）", 120.0, 60, 1, false],
		["60Hz → 不生效", 60.0, 0, 1, false],
		["刷新率 -1（未知）→ 不生效", -1.0, 0, 1, false],
		["fps_cap 90 → 生效", 120.0, 90, 1, true],
		["fps_cap 144 → 生效", 120.0, 144, 1, true],
		["fps_cap 145 → 不生效", 120.0, 145, 1, false],
		["fps_cap 200 → 不生效", 120.0, 200, 1, false],
		["非 mobile → 不生效", 120.0, 0, -1, false],
	]
	for c in matrix:
		GameLoop.screen_hz_override = float(c[1])
		Meta._settings["fps_cap"] = int(c[2])
		GameConfig.mobile_override = int(c[3])
		GameLoop.sim_refresh_profile()
		_check("C-T10 矩阵（开关 true）：%s" % String(c[0]), GameLoop.sim90_effective() == bool(c[4]),
			"guard=%s eff=%s" % [str(GameLoop._sim90_guard()), str(GameLoop.sim90_effective())])
	GameConfig.mobile_override = 1
	# 真 headless、无注入 → false（原语义）
	GameLoop.screen_hz_override = -1.0
	Meta._settings["fps_cap"] = 0
	GameLoop.sim_refresh_profile()
	_check("C-T10 真 headless、无注入 → 守卫假（原早退语义保留）",
		DisplayServer.get_name() == "headless" and not GameLoop._sim90_guard(), "")
	# 设计稿 E-T2：哨兵臂
	GameLoop.sim30_override = -4
	_check("E-T2 sim30_override=-4 完整 90 档哨兵臂仍为真", GameLoop.sim90_effective(), "")
	GameLoop.sim30_override = -2
	_check("E-T2 sim30_override=-2 强制关 → 假", not GameLoop.sim90_effective(), "")
	GameLoop.sim30_override = -1
	_check("E-T2 headless 默认 sim90_effective 仍为假", not GameLoop.sim90_effective(), "")
	# 回落保护（开关 true + 90 档生效夹具）
	GameLoop.screen_hz_override = 120.0
	GameLoop.sim_refresh_profile()
	_check("C-T6 夹具：开关 true + 120Hz + fps_cap 0 → 90 档生效", GameLoop.sim90_effective(), "")
	for _i in range(231):
		GameLoop._sim90_fallback_feed(13.0)         # 13 ms × 231 = 3.003 s
	_check("C-T6(c) 帧间隔 13 ms（≈77 fps）持续 3 s → 不置位",
		not GameLoop._sim90_fallback and GameLoop.sim90_effective(), "")
	for _i in range(214):
		GameLoop._sim90_fallback_feed(14.0)         # 14 ms × 214 = 2.996 s
	_check("C-T6(c) 帧间隔 14 ms 累计 2.996 s（未满 3 s）→ 不置位", not GameLoop._sim90_fallback, "")
	GameLoop._sim90_fallback_feed(-1.0)            # 无样本：打断连续
	_check("C-T6(c) 无样本（暂停恢复首帧 / 超 100 ms）打断连续 → 计时重计",
		is_zero_approx(GameLoop._sim90_bad_s) and not GameLoop._sim90_fallback, "")
	for _i in range(215):
		GameLoop._sim90_fallback_feed(14.0)         # 14 ms × 215 = 3.01 s
	_check("C-T6(c) 帧间隔 14 ms（≈71 fps）持续 3 s → 回落闩为真、sim90_effective 恒假",
		GameLoop._sim90_fallback and not GameLoop.sim90_effective(), "")
	_check("C-T6 回落后引擎键已重应用（物理 60Hz）", Engine.physics_ticks_per_second == 60,
		str(Engine.physics_ticks_per_second))
	GameLoop._sim90_fallback_clear()
	_check("C-T6 新局清位：闩解除、90 档按守卫重新生效",
		not GameLoop._sim90_fallback and GameLoop.sim90_effective()
		and Engine.physics_ticks_per_second == 90, str(Engine.physics_ticks_per_second))
	# 连续性：好帧打断后重计
	for _i in range(200):
		GameLoop._sim90_fallback_feed(14.0)         # 2.8 s
	GameLoop._sim90_fallback_feed(13.0)
	for _i in range(214):
		GameLoop._sim90_fallback_feed(14.0)
	_check("C-T6(c) 中间出现好帧（13 ms）→ 连续计时重计，不置位", not GameLoop._sim90_fallback, "")
	# 接线：战斗态经生产写点喂入
	GameLoop._sim90_fallback_clear()
	_setup_battle()
	_gl._frame_gap_ms = 14.0
	var n := 0
	while not GameLoop._sim90_fallback and n < 400:
		n += 1
		_gl._update_deep_load_at(60.0, DT)
	_check("C-T6 接线：手机战斗态注入帧间隔 14 ms → 经 _update_deep_load_at 置位回落闩（14 ms × 215 = 3.01 s）" % n,
		GameLoop._sim90_fallback and n == 215, "n=%d" % n)
	# 还原
	GameLoop._sim90_fallback_clear()
	GameLoop.sim90_guard_enabled = false
	GameLoop.screen_hz_override = -1.0
	GameLoop.sim30_override = sent0
	GameConfig.mobile_override = -1
	if cap0 == null:
		Meta._settings.erase("fps_cap")
	else:
		Meta._settings["fps_cap"] = cap0
	Meta._fps_cap_applied = cap_applied0
	Meta._fps_cap_last = cap_last0
	GameLoop.sim_refresh_profile()
	Engine.max_fps = eng_fps
	Engine.physics_ticks_per_second = eng_hz
	Engine.max_physics_steps_per_frame = eng_steps
	_gl._frame_gap_ms = -1.0
	PerfGovernor.ladder_reset()
	_gl.state = GameConst.GameStatus.MENU


func _t5_diag_keys() -> void:
	print("── C-T5 行尾八键（D-T1 位序 / 载 / 刀窗·砍 / 跳字N·跳活·排N / 绘分 / 加首 / 开关） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.ladder_reset()
	_setup_battle()
	# D-T1：既有尾部子串逐位不变，其后依次是八键；尖峰段仍在最后
	PerfGovernor.load_tier_override = 2
	var line := _diag_line()
	var order_keys := ["深", "武跳", "弹拒", "drawcalls", " 载", " 刀窗", " 砍", " 跳字N",
		" 跳活", " 排N", " 绘分", " 加首"]
	_check("D-T1 行尾键位序：…深/武跳/弹拒/drawcalls → 载/刀窗/砍/跳字N/跳活/排N/绘分/加首",
		_has_order(line, order_keys), line.right(150))
	var tail := RegEx.new()
	# R301 R4/M1：行尾再追加「反应N」与入队段「 入N 队峰N …」（都无条件，前导两个空格）
	# M2-E2：入队段之后再追加 M2 累计段「累入N … 队深N」（无条件段，行尾收尾）
	tail.compile(" 载[0-9]+ 刀窗[0-9]+ 砍[0-9]+ 跳字N[0-9]+ 跳活[0-9]+ 排N[0-9]+ 绘分[^ ]+ 加首[^ ]+ 反应[0-9]+  入[0-9]+ 队峰[0-9]+ 延峰[0-9]+ 冲µs[0-9]+ 时间闸停[0-9]+ 直结[0-9]+ 弧斩入[0-9]+落[0-9]+ 弹入[0-9]+落[0-9]+ 迸裂入[0-9]+落[0-9]+ 反应入[0-9]+落[0-9]+ 力场入[0-9]+落[0-9]+ 其他入[0-9]+落[0-9]+  累入[0-9]+ 累落[0-9]+ 累冲[0-9]+ 累弃[0-9]+ 累顺[0-9]+ 累直结[0-9]+ 累闸停[0-9]+ 累超载[0-9]+ 累派顺[0-9]+ 累派弃[0-9]+ 累队峰[0-9]+ 累延峰[0-9]+ 累专用落[0-9]+ 队深[0-9]+$")
	_check("D-T1 无尖峰时八键段之后只有 反应/入队/M2 累计 三段（累计段收尾）", tail.search(line) != null, line.right(150))
	_check("D-T1 载=降载档位读口（注入 2）", line.contains(" 载2 刀窗"), "")
	_check("D-T1 headless 无 draw 数据 → 绘分-:0", line.contains(" 绘分-:0 "), "")
	_gl.stage_probe_us_peak[&"player"] = 30000
	line = _diag_line()
	_check("D-T1 尖峰段仍在最后（加首之后）",
		line.rfind("尖峰") > line.find(" 加首") and line.ends_with("ms"), line.right(60))
	PerfGovernor.load_tier_override = -1
	DebugStats.diag_r301_keys = false
	line = _diag_line()
	_check("D-T1 回退开关 diag_r301_keys=false：八键段不出现、既有尾部不变",
		not line.contains(" 载") and not line.contains("刀窗")
		and _has_order(line, ["深", "武跳", "弹拒", "drawcalls"]), line.right(80))
	DebugStats.diag_r301_keys = true
	_check("D-T1 载=0（无注入）", _diag_line().contains(" 载0 刀窗"), "")
	PerfGovernor.load_tier_override = 3
	_check("D-T1 载=3（注入 3）", _diag_line().contains(" 载3 刀窗"), "")
	PerfGovernor.load_tier_override = -1
	# 跳字N / 排N：秒差分（首拉立基线返 0、重复拉取增量 0）
	_diag_line()
	DebugStats.count(&"popup_spawn", 7)
	DamagePopup.refresh_label_calls += 9
	line = _diag_line()
	_check("C-T5 跳字N=7（popup_spawn 秒差分）", line.contains(" 跳字N7 "), line.right(110))
	_check("C-T5 排N=9（refresh_label_calls 秒差分）", line.contains(" 排N9 "), "")
	line = _diag_line()
	_check("C-T5 重复拉取增量为 0（跳字N0 / 排N0）", line.contains(" 跳字N0 ") and line.contains(" 排N0 "), "")
	DebugStats.count(&"popup_spawn", 2)
	DamagePopup.refresh_label_calls += 3
	line = _diag_line()
	_check("C-T5 再灌 2 / 3 → 跳字N2 / 排N3", line.contains(" 跳字N2 ") and line.contains(" 排N3 "), "")
	# 跳活：popup_manager.active_popups 采样均值
	_gl.popup_manager.active_popups = 12
	_gl._diag_r301_sample()
	line = _diag_line()
	_check("C-T5 跳活=12（active_popups 采样）", line.contains(" 跳活12 "), line.right(110))
	# 刀窗 / 砍：鸭子读口（本体槽 + 僚机副本；子斩链计入；砍只数本体）
	var slots: Array = _gl.player.weapon_slots
	while slots.size() < 2:
		slots.append(null)
	var s0: Variant = slots[0]
	var s1: Variant = slots[1]
	var w1 := StubKnifeWeapon.new()
	var w2 := StubKnifeWeapon.new()
	var wc := StubKnifeWeapon.new()
	slots[0] = w1
	slots[1] = w2
	var copies_backup: Array = _gl.player._summon_copies.duplicate()
	for _i in range(3):
		w1._slash_pool.append(_mk_slash(0.2, 1))        # 本体 3 窗 + 各 1 子斩 = 6
	for _i in range(2):
		w2._slash_pool.append(_mk_slash(0.0, 0))        # 关窗实体不计
	for _i in range(3):
		wc._slash_pool.append(_mk_slash(0.2, 1))        # 副本 6
	_check("C-T5 刀窗口径（副本未挂）：本体 6、关窗不计 → 6", _gl._diag_slash_open_count() == 6,
		"n=%d" % _gl._diag_slash_open_count())
	_gl.player._summon_copies.clear()
	_gl.player._summon_copies.append(wc)
	_check("C-T5 刀窗口径：本体与僚机副本各开 N 个窗 → 读数 = 2N（6 + 6 = 12）",
		_gl._diag_slash_open_count() == 12, "n=%d" % _gl._diag_slash_open_count())
	for _i in range(12):
		_gl._diag_r301_sample()
	line = _diag_line()
	_check("D-T2 刀窗 读数 = 12（环满后均值）", line.contains(" 刀窗12 砍"), line.right(110))
	# 砍：4 把贴身 + 1 把远处 + 1 把目标已死（只读统计，不触发开火）；
	# 数据挂在武器的 orbit_field 上（真 OrbitField 实例，不进树），与 collect_engaged_strikes 对拍
	_check("C-T5 砍 武器无环绕力场 → 0", _gl._diag_engaged_count() == 0, "")
	var f1 := OrbitField.new()
	w1.orbit_field = f1
	f1._last_center = Vector2(300.0, 300.0)
	for _i in range(4):
		f1._knife_pos.append(Vector2(10.0 * float(_i), 0.0))
		f1._knife_target.append(_mk_target(Vector2(310.0 + 10.0 * float(_i), 300.0), false))
	f1._knife_pos.append(Vector2.ZERO)
	f1._knife_target.append(_mk_target(Vector2(900.0, 900.0), false))
	f1._knife_pos.append(Vector2.ZERO)
	f1._knife_target.append(_mk_target(Vector2(300.0, 300.0), true))
	f1.orbs = 6
	_check("C-T5 砍 只读统计 = 4（远处 / 已死目标不计）", _gl._diag_engaged_count() == 4,
		"n=%d" % _gl._diag_engaged_count())
	_check("C-T5 砍 与 OrbitField.collect_engaged_strikes 同式（同数据读数相等）",
		f1.collect_engaged_strikes().size() == _gl._diag_engaged_count(),
		"collect=%d diag=%d" % [f1.collect_engaged_strikes().size(), _gl._diag_engaged_count()])
	_gl._diag_r301_sample()
	line = _diag_line()
	_check("D-T2 砍 读数 = 4", line.contains(" 砍4 跳字N"), line.right(110))
	w1.orbit_field = null
	f1.free()
	# 采样门：每 6 物理步一次；键关或 diag_log 关时不采
	_check("C-T5 采样门：物理帧号 6/12 到期、7 不到期",
		GameLoop._diag_r301_due(6) and GameLoop._diag_r301_due(12) and not GameLoop._diag_r301_due(7), "")
	DebugStats.diag_r301_keys = false
	_check("C-T5 采样门：diag_r301_keys=false 恒不到期", not GameLoop._diag_r301_due(6), "")
	DebugStats.diag_r301_keys = true
	Meta.set_setting("diag_log", false)
	_check("C-T5 采样门：diag_log 关恒不到期", not GameLoop._diag_r301_due(6), "")
	Meta.set_setting("diag_log", true)
	slots[0] = s0                                   # 采样门验证用原始武器槽跑物理步
	slots[1] = s1
	var due := GameLoop._diag_r301_due(Engine.get_physics_frames())
	var n0: int = _gl._diag_r301_win.size()
	for _i in range(6):
		_gl._physics_process(DT)
	_check("C-T5 物理步走同一采样门（直驱 6 步：门真则 +6、门假则 +0）",
		_gl._diag_r301_win.size() - n0 == (6 if due else 0),
		"due=%s Δ=%d" % [str(due), _gl._diag_r301_win.size() - n0])
	# 绘分：注入前三 + draw 信号接线（先后两个自绘节点 → 后者计入前者不计）
	DebugStats._diag_reset_window_acc()
	DebugStats.diag_draw_inject("a_gd", 300)
	DebugStats.diag_draw_inject("b_gd", 900)
	DebugStats.diag_draw_inject("c_gd", 100)
	DebugStats.diag_draw_inject("d_gd", 50)
	line = _diag_line()
	_check("D-T3 绘分前三按 µs 降序（b:900/a:300/c:100，第四名不进）",
		line.contains(" 绘分b_gd:900/a_gd:300/c_gd:100 加首"), line.right(90))
	DebugStats._diag_reset_window_acc()
	_check("C-T5 秒窗复位后 绘分-:0", _diag_line().contains(" 绘分-:0 "), "")
	DebugStats.diag_draw_inject("x_gd", 7)
	DebugStats.diag_draw_inject("y_gd", 7)
	_check("D-T3 绘分同 µs 按脚本名升序", _diag_line().contains(" 绘分x_gd:7/y_gd:7 "), "")
	DebugStats._diag_reset_window_acc()
	Meta.set_setting("diag_log", false)
	var d_off := DrawStub.new()
	tree.root.add_child(d_off)
	DebugStats._diag_connect_draw_pending()
	_check("D-T4 diag_log 关 → 加节点：帧界接入后 draw 信号连接数 0", d_off.draw.get_connections().size() == 0, "")
	Meta.set_setting("diag_log", true)
	var d_a := DrawStub.new()
	var d_b := DrawStub.new()
	tree.root.add_child(d_a)
	_check("C-T5 入树回调只入队：帧界接入前 draw 信号未连接", d_a.draw.get_connections().size() == 0, "")
	tree.root.add_child(d_b)
	DebugStats._diag_connect_draw_pending()
	_check("C-T5 diag_log 开 → 自绘节点接入 draw 信号各 1 条",
		d_a.draw.get_connections().size() == 1 and d_b.draw.get_connections().size() == 1,
		"%d/%d" % [d_a.draw.get_connections().size(), d_b.draw.get_connections().size()])
	var plain := Node2D.new()
	tree.root.add_child(plain)
	DebugStats._diag_connect_draw_pending()
	_check("C-T5 diag_log 开 → 非自绘节点不接入", plain.draw.get_connections().size() == 0, "")
	DebugStats._diag_reset_window_acc()
	d_a.draw.emit()
	var t0 := Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < 1500:
		pass
	d_b.draw.emit()
	var acc: PackedInt64Array = DebugStats._diag_draw_acc
	var i_a: int = DebugStats._diag_draw_names.find("Node2D")
	_check("D-T3 两个自绘节点先后发 draw 信号：两信号之间的跨度（≥1500µs）计入当秒累计",
		i_a >= 0 and acc[i_a] >= 1500, "i_a=%d names=%s" % [i_a, str(DebugStats._diag_draw_names)])
	_check("D-T3 两次发信号只累计一段（帧界前没有第三个信号，第二段不计）", i_a < 0 or acc[i_a] < 4000,
		"acc=%d" % (acc[i_a] if i_a >= 0 else -1))
	DebugStats._diag_reset_window_acc()
	# D-T5：跨 _process 的跨度丢弃（物理步冲刷里最后一个 → _process 之后冲刷里第一个）
	d_a.draw.emit()
	t0 = Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < 1500:
		pass
	DebugStats._process(DT)
	DebugStats._diag_reset_window_acc()
	d_b.draw.emit()
	acc = DebugStats._diag_draw_acc
	_check("D-T5 跨 _process 的跨度不记（否则 ≥1500µs 记到 d_a 名下）", i_a < 0 or acc[i_a] < 1500,
		"acc=%d" % (acc[i_a] if i_a >= 0 else -1))
	# D-T7：同一渲染帧跑两步——第一步冲刷里最后一个自绘节点不收口，会吞掉第二步整段脚本时间
	#（两个桩节点同脚本名、共用一个累计桶：每条用例先按帧界清掉在飞跨度，否则上一条留下的跨度会混进来）
	DebugStats._diag_reset_window_acc()
	DebugStats._on_diag_frame_pre_draw()
	d_a.draw.emit()
	DebugStats.diag_flush_sentinel(Time.get_ticks_usec())
	t0 = Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < 1500:
		pass
	d_b.draw.emit()
	acc = DebugStats._diag_draw_acc
	_check("D-T7 主哨兵收口：两步之间的空档（≥1500µs）不记到 d_a 名下", i_a < 0 or acc[i_a] < 1500,
		"acc=%d" % (acc[i_a] if i_a >= 0 else -1))
	DebugStats._diag_reset_window_acc()
	DebugStats._on_diag_frame_pre_draw()
	d_a.draw.emit()
	DebugStats.diag_step_begin()
	t0 = Time.get_ticks_usec()
	while Time.get_ticks_usec() - t0 < 1500:
		pass
	d_b.draw.emit()
	acc = DebugStats._diag_draw_acc
	_check("D-T7 没走到主哨兵就进下一步：步入口作废在飞跨度", i_a < 0 or acc[i_a] < 1500,
		"acc=%d" % (acc[i_a] if i_a >= 0 else -1))
	DebugStats._on_diag_frame_pre_draw()
	# D-T6：入树回调缓存布尔——键关 / diag_log 关：入树不入队、加首直方图不动、已接的 draw 信号断开；重开补接
	var hist0: Dictionary = DebugStats._diag_added_win.duplicate()
	DebugStats.diag_r301_keys = false
	DebugStats.diag_keys_refresh()
	var d_g := DrawStub.new()
	tree.root.add_child(d_g)
	var pend_n: int = DebugStats._diag_draw_pending.size()
	DebugStats._diag_connect_draw_pending()
	var gate_off_ok := pend_n == 0 and d_g.draw.get_connections().size() == 0
	gate_off_ok = gate_off_ok and DebugStats._diag_added_win == hist0
	_check("D-T6 键关：自绘节点入树不入队、不接 draw 信号、加首直方图不动", gate_off_ok,
		"pending=%d conn=%d" % [pend_n, d_g.draw.get_connections().size()])
	var ca := d_a.draw.get_connections().size()
	var cb := d_b.draw.get_connections().size()
	_check("D-T6 键关：已接的 draw 信号统一断开", ca == 0 and cb == 0, "%d/%d" % [ca, cb])
	DebugStats.diag_r301_keys = true
	DebugStats.diag_keys_refresh()
	ca = d_a.draw.get_connections().size()
	cb = d_b.draw.get_connections().size()
	var cg := d_g.draw.get_connections().size()
	_check("D-T6 键重开：在树的自绘节点补接（各 1 条）", ca == 1 and cb == 1 and cg == 1,
		"%d/%d/%d" % [ca, cb, cg])
	Meta.set_setting("diag_log", false)
	DebugStats.diag_keys_refresh()
	ca = d_a.draw.get_connections().size()
	cg = d_g.draw.get_connections().size()
	_check("D-T6 diag_log 关：已接的 draw 信号统一断开", ca == 0 and cg == 0, "%d/%d" % [ca, cg])
	Meta.set_setting("diag_log", true)
	DebugStats.diag_keys_refresh()
	ca = d_a.draw.get_connections().size()
	cg = d_g.draw.get_connections().size()
	_check("D-T6 diag_log 重开：补接", ca == 1 and cg == 1, "%d/%d" % [ca, cg])
	d_g.queue_free()
	DebugStats._diag_reset_window_acc()
	# 加首：当秒新增节点最多的脚本名与数量
	for _i in range(3):
		var nd := Node.new()
		nd.name = "R301Plain%d" % _i
		tree.root.add_child(nd)
	var d_c := DrawStub.new()
	tree.root.add_child(d_c)
	line = _diag_line()
	_check("C-T5 加首=当秒新增最多的类名与数量（Node×3）", line.contains(" 加首Node3"), line.right(40))
	DebugStats._diag_reset_window_acc()
	line = _diag_line()
	_check("C-T5 加首 秒窗复位后 加首-0", line.contains(" 加首-0"), line.right(40))
	var txt := String(DebugStats.diag_export().get("text", ""))
	_check("C-T5 导出口径头含 R301 八键句",
		txt.contains("R301 行尾八键") and txt.contains("载N=降载档位")
		and txt.contains("加首=当秒新增节点最多的脚本名"), "len=%d" % txt.length())
	# 还原
	for nd in d_off.get_parent().get_children():
		if nd is Node and String(nd.name).begins_with("R301Plain"):
			nd.queue_free()
	for dn in [d_off, d_a, d_b, plain, d_c]:
		dn.queue_free()
	slots[0] = s0
	slots[1] = s1
	_gl.player._summon_copies.clear()
	for c in copies_backup:
		if c != null:
			_gl.player._summon_copies.append(c)
	for w in [w1, w2, wc]:
		w.free()
	DebugStats._diag_reset_window_acc()
	_gl._diag_r301_win.clear()
	_gl._diag_r301_eng.clear()
	_gl._diag_r301_pop.clear()


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _boot() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate()
	_gl.name = "R301Diag"
	tree.root.add_child(_gl)
	if not (_gl.get("boot_ready") and _gl.state == GameConst.GameStatus.MENU):
		push_error("[r301] Boot 失败：%s" % str(_gl.get("boot_fatal")))
		_fail += 1


func _setup_battle() -> void:
	# 活战态夹具（物理步序只在 PLAYING 推进；玩家无限血防误触死亡短路）
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.player.set("_dead", false)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.set("xp_need", 1.0e12)


func _spawn_team1(p_pos: Vector2) -> ProjectileBase:
	var pool: ProjectilePool = _gl._projectile_pool
	var pb := pool.acquire(1) as ProjectileBase
	if pb == null:
		return null
	pb.damage_pipeline = _gl.pipeline
	pb.enemy_grid = _gl.enemy_grid
	pb.pool = pool
	pb.elemental = _gl.elemental
	pb.spawn({"velocity": Vector2.ZERO, "lifetime": 3.0, "pierce": 1, "hitbox_radius": 6.0,
		"team": 1, "panel_snapshot": {"base_atk": 1.0, "crit_rate": 0.0, "crit_mult": 2.0,
			"flat_bonus": 0.0, "add_entries": []}, "position": p_pos})
	_acquired.append(pb)
	return pb


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(42)
	_saved_settings = Meta._settings.duplicate()      # 入口快照（收尾还原——磁盘不留测试痕）
	_boot()
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = 3
	PerfGovernor.boost_override = 1
	_t4_enemy_bullet_early_out()
	_t5_diag_keys()
	_t6_sim90_guard()
	await _cleanup()


func _t4_enemy_bullet_early_out() -> void:
	print("── C-T4 敌弹为 0 早退 ──")
	PerfGovernor.ladder_reset()
	_setup_battle()
	var pool: ProjectilePool = _gl._projectile_pool
	var grid: SpaceGrid = _gl.enemy_bullet_grid
	GameLoop.enemy_bullet_early_out = true
	_gl._physics_process(DT)
	var st0: int = grid._stamp
	_check("C-T4 起点：敌弹活口 0、敌弹网格空", pool.team1_live == 0 and grid.is_empty(),
		"live=%d empty=%s" % [pool.team1_live, str(grid.is_empty())])
	for _i in range(60):
		_gl._physics_process(DT)
	_check("C-T4(a) 无敌弹连续 60 步敌弹网格未被重建（纪戳不变）", grid._stamp == st0,
		"stamp %d → %d" % [st0, grid._stamp])
	var b := _spawn_team1(Vector2(100.0, 100.0))
	_check("C-T4(b) 夹具：取得 team==1 敌弹、活口 1", b != null and b.team == 1
		and pool.team1_live == 1, "live=%d" % pool.team1_live)
	_gl._physics_process(DT)
	_check("C-T4(b) 新敌弹出现的当步网格含该弹", b != null and grid._stamp == st0 + 1
		and grid._snap_items.has(b) and not grid.is_empty(),
		"stamp=%d has=%s" % [grid._stamp, str(b != null and grid._snap_items.has(b))])
	var hit := false
	if b != null:
		hit = b in grid.query_circle_snap(Vector2(100.0, 100.0), 4.0)
	_check("C-T4(b) 消弹查询能查到该弹", hit, "")
	for _i in range(3):
		_gl._physics_process(DT)
	_check("C-T4(b) 敌弹在场时每步照常重建（3 步纪戳 +3）", grid._stamp == st0 + 4,
		"stamp=%d" % grid._stamp)
	if b != null:
		pool.release(b)
		_acquired.erase(b)
	_gl._physics_process(DT)
	_check("C-T4(c) 弹清空后下一步网格 is_empty 为真", grid.is_empty() and pool.team1_live == 0,
		"empty=%s live=%d" % [str(grid.is_empty()), pool.team1_live])
	var st1: int = grid._stamp
	for _i in range(30):
		_gl._physics_process(DT)
	_check("C-T4(c) 清空后 30 步不再重建", grid._stamp == st1, "")
	GameLoop.enemy_bullet_early_out = false
	_gl._physics_process(DT)
	_check("C-T4 回退开关 enemy_bullet_early_out=false：空场也每步重建",
		grid._stamp == st1 + 1, "stamp=%d" % grid._stamp)
	GameLoop.enemy_bullet_early_out = true


func _cleanup() -> void:
	print("── 收尾（夹具还原） ──")
	var pool: ProjectilePool = _gl._projectile_pool
	for p in _acquired:
		if p != null and is_instance_valid(p):
			pool.release(p)
	_acquired.clear()
	for t in _targets:
		if t != null and is_instance_valid(t):
			t.queue_free()
	_targets.clear()
	DebugStats.diag_r301_keys = true
	DebugStats._diag_reset_window_acc()
	GameLoop.enemy_bullet_early_out = true
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = -1
	PerfGovernor.ladder_reset()
	GameConfig.mobile_override = -1
	_gl._deep_on_acc = 0.0
	_gl._deep_off_acc = 0.0
	_gl.state = GameConst.GameStatus.MENU
	GameLoop._s_boost_applied_notch = 0
	RunSave.clear()
	Meta._settings = _saved_settings.duplicate()     # 入口快照还原
	Meta._save()
	_gl.queue_free()
	await tree.process_frame
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	if _fail > 0:
		for f in _failures:
			print("  FAIL 项：%s" % f)
