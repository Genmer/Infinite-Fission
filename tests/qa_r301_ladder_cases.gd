# tests/qa_r301_ladder_cases.gd（R301 用例体——入口运行时加载）
# 覆盖（设计稿 §3.3「C 的测试点」+ 任务清单包 C 各卡验收）：
#   C-T0 降载档位读口：boost 关恒 0；load_tier_override / deep_override 注入读序；
#      weapon_lod_on = 档位 ≥ 1、deep_load = 档位 ≥ 2、visual_trim_on = 档位 ≥ 3。
#   C-T1..C-T6、C-T8 调速器时序（喂入序列与期望时刻逐条照设计稿 §3.3 表）。
#   C-T2 接线（手机喂入 / 桌面不动）、C-T7 冻结与清位、C-T9 读口、C-T3 僚机副本四分频。
#   边界：阈值等号 / 无帧间隔样本 / 注入期冻结 / 升档重计最小驻留。
# 夹具纪律（r289 同款）：Meta 设置入口快照整字典还原 + _save 落盘；boost_override/
# deep_override / load_tier_override / mobile_override 用毕复位；盘档自清（RunSave.clear）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const WF := 15                                  # 每窗帧数（0.25 s ÷ 1/60）

var tree: SceneTree
var _gl: Node = null
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_settings: Dictionary = {}
var snap_reset: String = ""


class StubSub extends WeaponBase:
	var calls: int = 0
	var acc: float = 0.0
	var dts: Array[float] = []

	func tick(p_game_delta: float) -> void:
		calls += 1
		acc += p_game_delta
		dts.append(p_game_delta)


func _setup_battle() -> void:
	# 活战态夹具（调速器只在 PLAYING 且未暂停时喂入；玩家无限血防误触死亡短路）
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.player.set("_dead", false)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.set("xp_need", 1.0e12)


func _gl_first(p_tier: int, p_frames: int) -> int:
	# 经生产写点逐帧驱动（fps 60 = 旧 fps 闩不置位；升档只可能来自调速器两个信号），
	# 返回档位首次等于 p_tier 的帧序（1 起；未出现返回 -1）
	for i in range(p_frames):
		_gl._update_deep_load_at(60.0, DT)
		if PerfGovernor.load_tier() == p_tier:
			return i + 1
	return -1


func _t2_wiring() -> void:
	print("── C-T2 接线（手机喂入升档 / 桌面同喂入不动=C-T9 / C-T7 冻结与清位 / 回退开关） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.ladder_reset()
	_setup_battle()
	# (a) 手机 + 注入墙钟帧间隔 40 ms 持续 1 s
	GameConfig.mobile_override = 1
	DebugStats.frame_busy_override_us = 40000
	_gl._frame_gap_ms = 40.0
	var c0: int = PerfGovernor.load_tier_changes
	var f2 := _gl_first(2, 60)
	var f3 := _gl_first(3, 60 - maxi(f2, 0))
	_check("C-T2(a) 手机 + 帧间隔 40 ms 持续 1 s → deep_active 真、load_tier >= 2",
		PerfGovernor.deep_active() and PerfGovernor.load_tier() >= 2,
		"tier=%d deep=%s" % [PerfGovernor.load_tier(), str(PerfGovernor.deep_active())])
	_check("C-T2(a) 0.25 s 首窗跳到 2、0.5 s 到 3（档变计数 +2）",
		f2 == WF and f3 == WF and PerfGovernor.load_tier() == 3
		and PerfGovernor.load_tier_changes - c0 == 2, "f2=%d f3=%d" % [f2, f3])
	# 只给步冲刷耗时（帧间隔无样本）
	PerfGovernor.ladder_reset()
	DebugStats.frame_busy_override_us = 30000
	_gl._frame_gap_ms = -1.0
	_check("C-T2(a) 只给步冲刷耗时 30 ms：首窗到 2", _gl_first(2, WF + 3) == WF, "")
	# (b) 桌面同喂入 → 0（C-T9）
	PerfGovernor.ladder_reset()
	GameConfig.mobile_override = -1
	DebugStats.frame_busy_override_us = 40000
	_gl._frame_gap_ms = 40.0
	c0 = PerfGovernor.load_tier_changes
	for _i in range(300):
		_gl._update_deep_load_at(60.0, DT)
	_check("C-T2(b) 桌面同喂入 5 s → load_tier == 0", PerfGovernor.load_tier() == 0, "")
	_check("C-T9 桌面喂入后 deep_load 假、weapon_lod_on 假、档位真值 0、档变计数不变",
		not PerfGovernor.deep_load() and not PerfGovernor.weapon_lod_on()
		and int(PerfGovernor.ladder_debug()["tier"]) == 0
		and PerfGovernor.load_tier_changes == c0, str(PerfGovernor.ladder_debug()))
	PerfGovernor.deep_override = 1
	_check("C-T9 deep_override = 1 → 档位 2", PerfGovernor.load_tier() == 2, "")
	PerfGovernor.deep_override = 0
	_check("C-T9 deep_override = 0 → 档位 0", PerfGovernor.load_tier() == 0, "")
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = 3
	_check("C-T9 load_tier_override = 3 → visual_trim_on 真", PerfGovernor.visual_trim_on(), "")
	PerfGovernor.load_tier_override = -1
	# C-T7：任意档，非战斗态或暂停下喂入 → 档位与计时不变
	GameConfig.mobile_override = 1
	PerfGovernor.ladder_reset()
	_gl._frame_gap_ms = 40.0
	_gl_first(2, WF)
	DebugStats.frame_busy_override_us = 0
	_gl._frame_gap_ms = 16.6
	_check("C-T7 起点 2 档", PerfGovernor.load_tier() == 2, "")
	var snap := str(PerfGovernor.ladder_debug())
	_gl.state = GameConst.GameStatus.LEVEL_UP
	for _i in range(600):
		_gl._update_deep_load_at(60.0, DT)
	_check("C-T7 选卡态喂 10 s 安静信号 → 档位与计时不变",
		PerfGovernor.load_tier() == 2 and str(PerfGovernor.ladder_debug()) == snap, "")
	_gl.state = GameConst.GameStatus.PAUSED
	for _i in range(600):
		_gl._update_deep_load_at(60.0, DT)
	_check("C-T7 暂停态喂 10 s → 档位与计时不变",
		PerfGovernor.load_tier() == 2 and str(PerfGovernor.ladder_debug()) == snap, "")
	_gl.state = GameConst.GameStatus.PLAYING
	_check("C-T7 暂停分支把帧间隔样本置空（恢复战斗首帧不带暂停前的样本）", _gl._frame_gap_ms < 0.0, "")
	_gl._frame_gap_ms = 16.6                       # 生产里由 _process 逐帧重采样
	var fd := _gl_first(1, 44 * WF)
	_check("C-T7 回到战斗态仍会降档（11.0 s 降 1，计时从冻结处续算）", fd == 44 * WF
		and PerfGovernor.load_tier() == 1, "first1=%d tier=%d" % [fd, PerfGovernor.load_tier()])
	_gl.state = GameConst.GameStatus.MENU
	_gl._update_deep_load_at(60.0, DT)
	_check("C-T7 菜单清位：档位 0、深载闩假、计时全清", PerfGovernor.load_tier() == 0
		and not PerfGovernor.deep_active() and str(PerfGovernor.ladder_debug()) == snap_reset,
		str(PerfGovernor.ladder_debug()))
	# 保帧关 → 档位 0
	_setup_battle()
	_gl._frame_gap_ms = 40.0
	_gl_first(2, WF)
	PerfGovernor.boost_override = 0
	_gl._update_deep_load_at(60.0, DT)
	_check("保帧关 → 档位 0、深载闩假", PerfGovernor.load_tier() == 0
		and not PerfGovernor.deep_active(), "")
	PerfGovernor.boost_override = 1
	# 回退开关 ladder_override=0 → 手机回现行 fps 闩
	PerfGovernor.ladder_reset()
	PerfGovernor.ladder_override = 0
	_gl._frame_gap_ms = 40.0
	for _i in range(300):
		_gl._update_deep_load_at(60.0, DT)
	_check("ladder_override=0：热信号喂 5 s 调速器不升档",
		int(PerfGovernor.ladder_debug()["tier"]) == 0 and not PerfGovernor.deep_active(), "")
	for _i in range(20):
		_gl._update_deep_load_at(20.0, 0.1)
	_check("ladder_override=0：fps 20 持续 2 s 走现行 fps 闩置位（读口 2）",
		PerfGovernor.deep_active() and PerfGovernor.load_tier() == 2, "")
	PerfGovernor.ladder_override = -1
	PerfGovernor.ladder_reset()
	_gl._frame_gap_ms = -1.0
	DebugStats.frame_busy_override_us = -1
	GameConfig.mobile_override = -1


func _t3_copy_quarter() -> void:
	print("── C-T3 僚机副本四分频落在档位 1（不改代码，只补断言） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.ladder_reset()
	_setup_battle()
	var stub := StubSub.new()
	var backup: Array = _gl.player._summon_copies.duplicate()
	_gl.player._summon_copies.clear()
	_gl.player._summon_copies.append(stub)
	_gl.player._wpn_lod_phase = 0
	_gl.player._sub_lod_ctr = 0
	PerfGovernor.load_tier_override = 1
	_check("C-T3 档位 1 读口：weapon_lod_on 真且 deep_load 假",
		PerfGovernor.weapon_lod_on() and not PerfGovernor.deep_load(), "")
	for _i in range(4):
		_gl.player.tick(DT, Vector2.ZERO)
	_check("C-T3 档位 1：连续 4 物理步副本 tick 被调 1 次", stub.calls == 1, "calls=%d" % stub.calls)
	_check("C-T3 档位 1：该次 dt = 4 × 步长",
		stub.dts.size() == 1 and absf(stub.dts[0] - 4.0 * DT) < 1.0e-9,
		"dt=%.9f" % (stub.dts[0] if not stub.dts.is_empty() else -1.0))
	PerfGovernor.load_tier_override = 0
	stub.calls = 0
	stub.dts.clear()
	for _i in range(4):
		_gl.player.tick(DT, Vector2.ZERO)
	var all_step := true
	for d in stub.dts:
		if absf(d - DT) > 1.0e-9:
			all_step = false
	_check("C-T3 档位 0：每步 1 次、dt = 步长", stub.calls == 4 and all_step,
		"calls=%d dts=%s" % [stub.calls, str(stub.dts)])
	# 另一起始相位：仍是 4 步 1 次、dt×4
	PerfGovernor.load_tier_override = 1
	_gl.player._wpn_lod_phase = 1
	_gl.player._sub_lod_ctr = 1
	stub.calls = 0
	stub.acc = 0.0
	stub.dts.clear()
	for _i in range(8):
		_gl.player.tick(DT, Vector2.ZERO)
	_check("C-T3 档位 1 另一起始相位：8 步 2 次、每次 dt = 4 × 步长",
		stub.calls == 2 and absf(stub.dts[0] - 4.0 * DT) < 1.0e-9
		and absf(stub.dts[1] - 4.0 * DT) < 1.0e-9, "calls=%d" % stub.calls)
	_check("C-T3 档位 1：8 步累计模拟时间守恒（8 × 步长）", absf(stub.acc - 8.0 * DT) < 1.0e-6, "")
	PerfGovernor.load_tier_override = -1
	_gl.player._summon_copies.clear()
	for c in backup:
		if c != null:
			_gl.player._summon_copies.append(c)
	stub.free()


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
	_gl.name = "R301Ladder"
	tree.root.add_child(_gl)
	if not (_gl.get("boot_ready") and _gl.state == GameConst.GameStatus.MENU):
		push_error("[r301] Boot 失败：%s" % str(_gl.get("boot_fatal")))
		_fail += 1


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(42)
	_saved_settings = Meta._settings.duplicate()      # 入口快照（收尾还原——磁盘不留测试痕）
	_boot()
	PerfGovernor.set_process(false)
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = 3
	_t0_read_ports()
	_t1_ladder_timing()
	_t2_jump()
	_t3_hold()
	_t4_t6_down_and_rise()
	_t5_quiet_gate()
	_t8_new_run_reset()
	_t11_feed_edges()
	PerfGovernor.ladder_reset()
	snap_reset = str(PerfGovernor.ladder_debug())
	_t2_wiring()
	_t3_copy_quarter()
	await _cleanup()


func _feed(p_frames: int, p_busy: float, p_gap: float, p_quiet: bool = true) -> int:
	# 逐帧喂调速器（dt = 1/60），返回末帧后的档位
	var r := 0
	for _i in range(p_frames):
		r = PerfGovernor.ladder_feed(DT, p_busy, p_gap, p_quiet)
	return r


func _first_frame(p_tier: int, p_frames: int, p_busy: float, p_gap: float, p_quiet: bool = true) -> int:
	# 逐帧喂入，返回档位首次等于 p_tier 的喂入帧序（1 起；未出现返回 -1）
	for i in range(p_frames):
		if PerfGovernor.ladder_feed(DT, p_busy, p_gap, p_quiet) == p_tier:
			return i + 1
	return -1


func _t0_read_ports() -> void:
	print("── C-T0 降载档位读口与注入口 ──")
	GameConfig.mobile_override = -1
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = -1
	PerfGovernor.set_deep_active(false)
	_check("C-T0 保帧开、无注入 → load_tier()==0", PerfGovernor.load_tier() == 0,
		"tier=%d" % PerfGovernor.load_tier())
	PerfGovernor.deep_override = 1
	_check("C-T0 deep_override=1 → 档位 2、weapon_lod_on ∧ deep_load 皆真",
		PerfGovernor.load_tier() == 2 and PerfGovernor.weapon_lod_on()
		and PerfGovernor.deep_load(), "tier=%d" % PerfGovernor.load_tier())
	_check("C-T0 deep_override=1 → visual_trim_on 假", not PerfGovernor.visual_trim_on(), "")
	PerfGovernor.deep_override = 0
	_check("C-T0 deep_override=0 → 皆假", not PerfGovernor.weapon_lod_on()
		and not PerfGovernor.deep_load(), "tier=%d" % PerfGovernor.load_tier())
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = 1
	_check("C-T0 load_tier_override=1 → weapon_lod_on 真、deep_load 假",
		PerfGovernor.weapon_lod_on() and not PerfGovernor.deep_load(),
		"tier=%d" % PerfGovernor.load_tier())
	PerfGovernor.load_tier_override = 2
	_check("C-T0 load_tier_override=2 → 两者皆真、visual_trim_on 假",
		PerfGovernor.weapon_lod_on() and PerfGovernor.deep_load()
		and not PerfGovernor.visual_trim_on(), "")
	PerfGovernor.load_tier_override = 3
	_check("C-T0 load_tier_override=3 → visual_trim_on 真", PerfGovernor.visual_trim_on(), "")
	PerfGovernor.boost_override = 0
	for inj in [[1, -1], [-1, 3], [0, 2]]:
		PerfGovernor.deep_override = int(inj[0])
		PerfGovernor.load_tier_override = int(inj[1])
		_check("C-T0 保帧关 → 任何注入口下都是 0（deep=%d tier=%d）" % [int(inj[0]), int(inj[1])],
			PerfGovernor.load_tier() == 0, "tier=%d" % PerfGovernor.load_tier())
	PerfGovernor.boost_override = 1
	PerfGovernor.set_deep_active(true)
	_check("C-T0 深载闩置位、无注入 → 档位 2（旧读口语义不变）",
		PerfGovernor.load_tier() == 2 and PerfGovernor.deep_load(), "")
	PerfGovernor.set_deep_active(false)
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = -1


func _t1_ladder_timing() -> void:
	print("── C-T1 升档时序（步冲刷 20 / 帧间隔 20 → 0.25 / 0.5 / 0.75 s 逐档 +1） ──")
	PerfGovernor.boost_override = 1
	PerfGovernor.ladder_reset()
	var c0: int = PerfGovernor.load_tier_changes
	var first := {}
	var prev := PerfGovernor.load_tier()
	var deep_at: Dictionary = {}
	for i in range(60):
		var t := PerfGovernor.ladder_feed(DT, 20.0, 20.0, true)
		if t != prev:
			first[t] = i + 1
			deep_at[t] = PerfGovernor.deep_active()
			prev = t
	_check("C-T1 0.25 s（第 15 帧）首次为 1，不早于", int(first.get(1, -1)) == WF,
		"first1=%d" % int(first.get(1, -1)))
	_check("C-T1 0.5 s（第 30 帧）首次为 2，不早于", int(first.get(2, -1)) == 2 * WF,
		"first2=%d" % int(first.get(2, -1)))
	_check("C-T1 0.75 s（第 45 帧）首次为 3，不早于", int(first.get(3, -1)) == 3 * WF,
		"first3=%d" % int(first.get(3, -1)))
	_check("C-T1 读口与调速器一致（档位 3 / 深载闩真 / 档变计数 +3）",
		PerfGovernor.load_tier() == 3 and PerfGovernor.deep_active()
		and PerfGovernor.load_tier_changes - c0 == 3,
		"tier=%d deep=%s Δchanges=%d" % [PerfGovernor.load_tier(),
			str(PerfGovernor.deep_active()), PerfGovernor.load_tier_changes - c0])
	_check("C-T1 档位 1 时深载闩假、升到 2 时置位",
		bool(deep_at.get(1, true)) == false and bool(deep_at.get(2, false)),
		"deep@1=%s deep@2=%s" % [str(deep_at.get(1, "?")), str(deep_at.get(2, "?"))])


func _t2_jump() -> void:
	print("── C-T2 首窗跳档（> 24 / > 35 至少到 2；> 40 / > 70 直接到 3） ──")
	PerfGovernor.ladder_reset()
	_check("C-T2 帧间隔 20 + 步冲刷 30：首窗 14 帧仍 0", _feed(WF - 1, 30.0, 20.0) == 0, "")
	_check("C-T2 帧间隔 20 + 步冲刷 30：首窗结束（0.25 s）直接 2",
		PerfGovernor.ladder_feed(DT, 30.0, 20.0, true) == 2, "")
	PerfGovernor.ladder_reset()
	_check("C-T2 帧间隔 20 + 步冲刷 45：首窗直接 3", _feed(WF, 45.0, 20.0) == 3, "")
	PerfGovernor.ladder_reset()
	_check("C-T2 步冲刷 24（未超过 24）不跳档：首窗只到 1", _feed(WF, 24.0, 16.6) == 1, "")
	PerfGovernor.ladder_reset()
	_check("C-T2 步冲刷 10 + 帧间隔 40（> 35）：首窗至少到 2", _feed(WF, 10.0, 40.0) == 2, "")
	PerfGovernor.ladder_reset()
	_check("C-T2 步冲刷 10 + 帧间隔 80（> 70）：首窗直接 3", _feed(WF, 10.0, 80.0) == 3, "")
	PerfGovernor.ladder_reset()
	_check("C-T2 帧间隔 35（未超过 35）不跳档", _feed(WF, 12.5, 35.0) == 1, "")
	# 热连中断后再热：首窗跳档判据照用（1 档上突发重载直接到 3）
	PerfGovernor.ladder_reset()
	_feed(WF, 12.5, 16.6)
	_feed(2 * WF, 4.0, 16.6)
	_check("C-T2 热连中断后重载：1 档上首窗步冲刷 45 直接到 3", _feed(WF, 45.0, 16.6) == 3, "")
	PerfGovernor.ladder_reset()
	_feed(2 * WF, 20.0, 16.6)
	_check("C-T2 同一热连第 2 窗只 +1（不重复跳档）：两窗后为 2", PerfGovernor.load_tier() == 2, "")


func _t3_hold() -> void:
	print("── C-T3 2 档保持（步冲刷 8.0 介于 7.0 与 8.5、帧间隔 16.6，20 s） ──")
	PerfGovernor.ladder_reset()
	_feed(WF, 30.0, 20.0)
	_check("C-T3 起点 2 档", PerfGovernor.load_tier() == 2, "")
	_feed(1200, 8.0, 16.6)
	_check("C-T3 20 s 后仍为 2", PerfGovernor.load_tier() == 2, "tier=%d" % PerfGovernor.load_tier())
	PerfGovernor.ladder_reset()
	_feed(WF, 13.0, 16.6)
	var fc := _first_frame(0, 45 * WF, 8.0, 16.6)
	_check("C-T3 对照：1 档喂 8.0 / 16.6 → 升档后 11.0 s 降 0（总第 675 帧）", fc == 44 * WF,
		"first0=%d" % fc)


func _t4_t6_down_and_rise() -> void:
	print("── C-T4 / C-T6 降档时序与观察窗回退 ──")
	PerfGovernor.ladder_reset()
	_check("C-T4 经 C-T2 跳档到 3（记 0 s）", _feed(WF, 45.0, 20.0) == 3, "")
	_feed(6, 45.0, 20.0)                               # 0–0.1 s 仍热
	_check("C-T4 0.1 s 时仍 3", PerfGovernor.load_tier() == 3, "")
	var f := _first_frame(2, 44 * WF, 5.0, 16.6)       # 自 0.1 s 起喂 5 / 16.6
	_check("C-T4 到 3 档后 11.0 s 前仍 3、满 11.0 s 起 2（总第 675 帧）", f == 44 * WF + WF - (WF + 6),
		"first2=%d（到 3 档后 %.3f s）" % [f, (f + WF + 6) * DT - WF * DT])
	_check("C-T4 降到 2 后开观察窗（4 窗）", int(PerfGovernor.ladder_debug()["observe_w"]) == 4,
		str(PerfGovernor.ladder_debug()))
	# C-T6：承上（11.0 s 起算），自 11.5 s 起喂 20 → 12.0 s 前回到 3，最小驻留 16 s
	_feed(30, 5.0, 16.6)                               # 11.0 → 11.5 s
	_check("C-T6 11.5 s 时仍 2", PerfGovernor.load_tier() == 2, "")
	var f3 := _first_frame(3, 30, 20.0, 16.6)
	_check("C-T6 12.0 s 前回到 3（自 11.5 s 起第 15 帧 = 11.75 s）", f3 == WF,
		"first3=%d（%.2f s）" % [f3, 11.5 + f3 * DT])
	_check("C-T6 回退后最小驻留 16 s（64 窗）",
		int(PerfGovernor.ladder_debug()["dwell_need_w"]) == 2 * 32, str(PerfGovernor.ladder_debug()))
	# 连续回退：16 → 32 → 60 s 封顶（每轮 = 驻留期满 + 3 s 降档 + 1 窗观察 + 1 热窗回升）
	var need_expected := [128, 240, 240]
	for k in range(need_expected.size()):
		var need_w: int = int(PerfGovernor.ladder_debug()["dwell_need_w"])
		var down := _feed(WF * (need_w + 12), 5.0, 16.6)
		_feed(WF, 5.0, 16.6)
		var up := _feed(WF, 20.0, 16.6)
		_check("C-T6 第 %d 次回退：降 2 后一热窗回 3、最小驻留 %d 窗" % [k + 2, int(need_expected[k])],
			down == 2 and up == 3
			and int(PerfGovernor.ladder_debug()["dwell_need_w"]) == int(need_expected[k]),
			"down=%d up=%d need=%d" % [down, up, int(PerfGovernor.ladder_debug()["dwell_need_w"])])


func _t5_quiet_gate() -> void:
	print("── C-T5 2 档降档的场地安静门 ──")
	PerfGovernor.ladder_reset()
	_feed(WF, 30.0, 20.0)
	_feed(119 * WF, 5.0, 16.6, false)                  # 30 s 场地不安静
	_check("C-T5 场地不安静 30 s 仍为 2", PerfGovernor.load_tier() == 2, "")
	_check("C-T5 不安静期降档累计恒 0", int(PerfGovernor.ladder_debug()["calm_w"]) == 0, "")
	var f := _first_frame(1, 180, 5.0, 16.6, true)     # 改场地安静
	_check("C-T5 改安静后 3 s 内降 1（第 180 帧 = 3.0 s）", f == 12 * WF,
		"first1=%d（%.2f s）" % [f, f * DT])
	PerfGovernor.ladder_reset()
	_feed(WF, 45.0, 20.0)
	var f2 := _first_frame(2, 45 * WF, 11.0, 16.6, false)
	_check("C-T5 对照：3 档喂 11.0 / 16.6（不安静、步冲刷 > 7.0）仍 11.0 s 降 2", f2 == 44 * WF,
		"first2=%d" % f2)


func _t8_new_run_reset() -> void:
	print("── C-T8 新局重置 ──")
	PerfGovernor.ladder_reset()
	PerfGovernor._lad_dwell_need_w = 128
	_feed(WF, 45.0, 20.0)
	_check("C-T8 起点 3 档", PerfGovernor.load_tier() == 3, "")
	PerfGovernor.notify_new_run()
	_check("C-T8 notify_new_run → 档位 0、深载闩假", PerfGovernor.load_tier() == 0
		and not PerfGovernor.deep_active(), "tier=%d" % PerfGovernor.load_tier())
	_check("C-T8 最小驻留回 8 s、计时全清",
		int(PerfGovernor.ladder_debug()["dwell_need_w"]) == 32
		and int(PerfGovernor.ladder_debug()["dwell_w"]) == 0
		and int(PerfGovernor.ladder_debug()["calm_w"]) == 0
		and int(PerfGovernor.ladder_debug()["observe_w"]) == 0, str(PerfGovernor.ladder_debug()))
	_feed(WF, 20.0, 20.0)
	_check("C-T8 新局首窗从 0 重新升 1", PerfGovernor.load_tier() == 1, "")


func _t11_feed_edges() -> void:
	print("── 边界（阈值等号 / 无帧间隔样本 / 升档重计驻留 / 注入期冻结） ──")
	PerfGovernor.ladder_reset()
	_check("等号 步冲刷 12.0 不升档", _feed(60, 12.0, 16.9) == 0, "")
	PerfGovernor.ladder_reset()
	_check("等号 帧间隔 17.5 不升档（步冲刷 0）", _feed(60, 0.0, 17.5) == 0, "")
	PerfGovernor.ladder_reset()
	_check("无帧间隔样本（-1）：步冲刷 20 仍升档", _feed(WF, 20.0, -1.0) == 1, "")
	_check("无帧间隔样本（-1）：不降档", _feed(900, 0.0, -1.0) == 1, "")
	PerfGovernor.ladder_reset()
	_feed(WF, 13.0, 16.6)
	var f0 := _first_frame(0, 900, 8.5, 16.9)
	_check("等号 1 档步冲刷 8.5 不降档", f0 == -1, "first0=%d" % f0)
	PerfGovernor.ladder_reset()
	_feed(WF, 13.0, 16.6)
	var f9 := _first_frame(0, 45 * WF, 8.4, 16.9)
	_check("等号 帧间隔 16.9 且步冲刷 < 8.5 → 升档后 11.0 s 降 0", f9 == 44 * WF, "first0=%d" % f9)
	PerfGovernor.ladder_reset()
	_feed(WF, 30.0, 16.6)
	var f1 := _first_frame(1, 900, 7.0, 16.6)
	_check("等号 2 档步冲刷 7.0 不降档", f1 == -1, "first1=%d" % f1)
	# 升档重计最小驻留：1 档 6.5 s 时再升 2（7.0 s），降档要从升 2 起满 11 s
	PerfGovernor.ladder_reset()
	_feed(WF, 20.0, 16.6)
	_feed(26 * WF, 4.0, 16.6)
	_check("1 档 6.5 s 后热一窗 → 升 2（7.0 s）", _feed(WF, 20.0, 16.6) == 2, "")
	_check("升 2 后 7.9 s 仍 2（驻留从最近一次档变起算）", _feed(WF * 32 - 6, 5.0, 16.6) == 2, "")
	_check("升 2 后 11.0 s 降 1", _first_frame(1, 12 * WF + 6, 5.0, 16.6) == 12 * WF + 6, "")
	# 注入口生效期间调速器不运行（状态冻结）
	PerfGovernor.ladder_reset()
	_feed(2 * WF, 20.0, 16.6)
	var snap := str(PerfGovernor.ladder_debug())
	PerfGovernor.load_tier_override = 1
	_check("load_tier_override 生效：读口取注入值 1", PerfGovernor.load_tier() == 1, "")
	_check("load_tier_override 生效：喂 10 s 热信号档位真值不变", _feed(600, 45.0, 80.0) == 2, "")
	_check("load_tier_override 生效：调速器计时冻结", str(PerfGovernor.ladder_debug()) == snap, "")
	PerfGovernor.load_tier_override = -1
	PerfGovernor.deep_override = 1
	_check("deep_override 生效：读口 2、喂入不动", PerfGovernor.load_tier() == 2
		and _feed(600, 45.0, 80.0) == 2 and str(PerfGovernor.ladder_debug()) == snap, "")
	PerfGovernor.deep_override = -1
	PerfGovernor.boost_override = 0
	_check("保帧关 → 读口 0", PerfGovernor.load_tier() == 0, "")
	PerfGovernor.boost_override = 1
	PerfGovernor.ladder_reset()
	_check("收尾 ladder_reset 幂等", PerfGovernor.load_tier() == 0 and not PerfGovernor.deep_active(), "")


func _cleanup() -> void:
	print("── 收尾（夹具还原） ──")
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	PerfGovernor.load_tier_override = -1
	PerfGovernor.ladder_reset()
	PerfGovernor.ladder_override = -1
	GameConfig.mobile_override = -1
	DebugStats.frame_busy_override_us = -1
	_gl._frame_gap_ms = -1.0
	_gl._frame_gap_prev_us = -1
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
