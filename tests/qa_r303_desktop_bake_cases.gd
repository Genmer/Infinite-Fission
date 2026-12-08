# tests/qa_r303_desktop_bake_cases.gd —— 电脑自动档用例体（入口运行时加载）。
# 电脑自动档 = 电脑上保帧模式开着且有渲染器（MeleeBake.desktop_auto_on）。
# 覆盖：
#   D1 电脑无头自动档（保帧开/关两种都不开）；
#   D2 手机自动档不变（保帧开/关两种取值与改前逐位相同）；
#   D3 注入口优先级不变（bake_override / host_pool_override / child_slot_max_override）；
#   D4 电脑无头 + 强开烘焙不改池口径（子斩窗仍走全局静态池、无槽号、即时绘制）；
#   D5 手机每宿主分池给子斩窗分槽（回归对照）；
#   D6 电脑无头 + 保帧关走全局静态池：宿主释放后留下的悬挂槽被剔除、不报脚本错误（回归）。
# 夹具：真 OrbitWeapon + W9 .tres，烘焙走 bake_provider_override 桩；收尾还原全部静态并释放夹具。
# 电脑窗口模式下电脑自动档成立的行为见 tests/probe_r303_desktop_bake.gd。
extends RefCounted

const MeleeBake := preload("res://scripts/render/melee_bake.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const DT := 1.0 / 60.0
const D6_CHECKS := 6                          # D6 段清单断言数（段内断言数守卫用）

class StubProvider extends RefCounted:
	var calls: int = 0
	var tex: ImageTexture

	func _init() -> void:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		tex = ImageTexture.create_from_image(img)

	func feed(_p_key: String) -> Texture2D:
		calls += 1
		return tex


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _completed := false
var _prov: StubProvider = null
var _weapons: Array = []
var _saved := {}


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
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _wait(p_frames: int) -> void:
	for i in range(p_frames):
		await tree.process_frame


# 四个读口：电脑自动档 / 烘焙 / 每宿主分池 / 子斩槽上限
func _read() -> Array:
	return [MeleeBake.desktop_auto_on(), MeleeBake.bake_on(), ArcSlash.host_pool_on(),
		ArcSlash.child_slot_max()]


func _fmt(p_v: Array) -> String:
	return "电脑自动档=%s 烘焙=%s 每宿主分池=%s 子斩槽上限=%d" % [str(p_v[0]), str(p_v[1]),
		str(p_v[2]), int(p_v[3])]


func _inst_active(p_buf: PackedFloat32Array, p_i: int) -> bool:
	return p_buf[p_i * 12] != 0.0 or p_buf[p_i * 12 + 1] != 0.0


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"mobile": GameConfig.mobile_override, "boost": PerfGovernor.boost_override,
		"bake": MeleeBake.bake_override, "pool": ArcSlash.child_slot_pool_enabled,
		"host": ArcSlash.host_pool_override, "cap": ArcSlash.child_slot_max_override,
		"gov_proc": PerfGovernor.is_processing()}
	PerfGovernor.set_process(false)
	MeleeBake.bake_override = -1
	ArcSlash.child_slot_pool_enabled = true
	ArcSlash.host_pool_override = -1
	ArcSlash.child_slot_max_override = -1
	_d1_desktop_headless()
	_d2_mobile()
	_d3_override_priority()
	await _d4_desktop_forced_bake()
	await _d5_mobile_host_pool()
	var n6: int = _pass + _fail
	await _d6_static_pool_dangling()
	var got6: int = _pass + _fail - n6
	_check("D6 段内断言数守卫：本段实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）" % [got6, D6_CHECKS],
		got6 == D6_CHECKS)
	await _cleanup()
	_completed = true
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── D1 电脑无头自动档 ─────────────────────────────────────────────
func _d1_desktop_headless() -> void:
	print("── D1 电脑无头自动档 ──")
	_check("D1a 前置：本进程无头（电脑自动档的无头判据成立）", DisplayServer.get_name() == "headless",
		DisplayServer.get_name())
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	_check("D1b 电脑无头 + 保帧关：四个读口 = 关·关·关·16", _read() == [false, false, false, 16],
		_fmt(_read()))
	PerfGovernor.boost_override = 1
	_check("D1c 电脑无头 + 保帧开：四个读口仍 = 关·关·关·16", _read() == [false, false, false, 16],
		_fmt(_read()))


# ── D2 手机自动档不变 ─────────────────────────────────────────────
func _d2_mobile() -> void:
	print("── D2 手机自动档不变 ──")
	GameConfig.mobile_override = 1
	PerfGovernor.boost_override = 0
	_check("D2a 手机 + 保帧关：电脑自动档关、烘焙开、每宿主分池开、子斩槽上限 96",
		_read() == [false, true, true, 96], _fmt(_read()))
	PerfGovernor.boost_override = 1
	_check("D2b 手机 + 保帧开：同 D2a（关·开·开·96）", _read() == [false, true, true, 96], _fmt(_read()))


# ── D3 注入口优先级 ───────────────────────────────────────────────
func _d3_override_priority() -> void:
	print("── D3 注入口优先级 ──")
	GameConfig.mobile_override = 1
	MeleeBake.bake_override = 0
	ArcSlash.host_pool_override = 0
	ArcSlash.child_slot_max_override = 7
	_check("D3a 手机（自动档开）：bake_override=0 / host_pool_override=0 / child_slot_max_override=7 → 烘焙关·分池关·上限 7",
		_read() == [false, false, false, 7], _fmt(_read()))
	GameConfig.mobile_override = 0
	MeleeBake.bake_override = 1
	ArcSlash.host_pool_override = 1
	ArcSlash.child_slot_max_override = 40
	_check("D3b 电脑无头（自动档关）：bake_override=1 / host_pool_override=1 / child_slot_max_override=40 → 烘焙开·分池开·上限 40",
		_read() == [false, true, true, 40], _fmt(_read()))
	MeleeBake.bake_override = -1
	ArcSlash.host_pool_override = -1
	ArcSlash.child_slot_max_override = -1
	_check("D3c 三个注入口回 -1：电脑无头回自动档（关·关·关·16）", _read() == [false, false, false, 16],
		_fmt(_read()))
	GameConfig.mobile_override = 1
	_check("D3d 三个注入口回 -1：手机回自动档（关·开·开·96）", _read() == [false, true, true, 96],
		_fmt(_read()))


# ── 夹具 ──────────────────────────────────────────────────────────
func _make_w9() -> OrbitWeapon:
	var data: WeaponData = load(W9_PATH)
	var w := OrbitWeapon.new()
	w.setup(data, null, {})
	tree.root.add_child(w)
	_weapons.append(w)
	return w


func _stub_bake() -> void:
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()


func _open_children(p_s: ArcSlash, p_n: int) -> void:
	for k in range(p_n):
		p_s._open_child_slash(Vector2(24.0 * float(k), 16.0), 0.3 * float(k), 0.5, k % 2 == 1)


func _tick_open(p_s: ArcSlash, p_steps: int) -> void:
	# 本体窗开着推进 p_steps 拍（子斩窗由本体窗驱动）
	for i in range(p_steps):
		p_s.window_left = 0.2
		p_s.tick(DT, Vector2.ZERO)


func _free_weapons() -> void:
	for w: Node in _weapons:
		if is_instance_valid(w):
			w.queue_free()
	_weapons.clear()
	await _wait(2)
	# 宿主整树释放后全局静态池里留的是已释放的槽，段间清空不外溢（qa_r301_bake_cases 收尾同款；
	# 悬挂槽被剔除本身由 D6 覆盖）
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0


func _free_host(p_w: Node) -> void:
	# 只释放这一个宿主、不动全局静态池（D6 要留着池里的悬挂槽）
	p_w.queue_free()
	_weapons.erase(p_w)
	await _wait(2)


func _dangling_slots() -> int:
	# 全局静态池里已释放的槽数（循环变量不带类型：已释放的实例落不进带类型的变量）
	var n := 0
	for c in ArcSlash._child_slots:
		if not is_instance_valid(c):
			n += 1
	return n


# ── D4 电脑无头 + 强开烘焙不改池口径 ─────────────────────────────
func _d4_desktop_forced_bake() -> void:
	print("── D4 电脑无头 + 强开烘焙不改池口径 ──")
	GameConfig.mobile_override = 0
	MeleeBake.bake_override = 1
	for b in [0, 1]:
		PerfGovernor.boost_override = b
		_stub_bake()
		var w := _make_w9()
		await _wait(8)
		var s: ArcSlash = w._ensure_slash_instance()
		var act0: int = ArcSlash._child_slot_active
		_open_children(s, 3)
		_check("D4a（保帧%d）电脑无头 + 强开烘焙：烘焙开，但电脑自动档不成立、每宿主分池关、子斩槽上限 16" % b,
			_read() == [false, true, false, 16], _fmt(_read()))
		var bad := 0
		for c in s._child_slashes:
			if c._inst_slot != -1 or not c._slot_pooled or c._pool_host != null or c.slot_index != -1:
				bad += 1
		_check("D4b（保帧%d）子斩窗走全局静态池：无槽号（_inst_slot -1）、池槽位、不属每宿主分池；宿主分池不建槽" % b,
			s._child_slashes.size() == 3 and bad == 0 and w._child_made == 0
			and ArcSlash._child_slot_active == act0 + 3,
			"子斩窗 %d 道、不符 %d 道、宿主分池建槽 %d、静态池在池 %d→%d" % [s._child_slashes.size(), bad,
			w._child_made, act0, ArcSlash._child_slot_active])
		var layer: Node2D = w.melee_layer()
		var c0: ArcSlash = s._child_slashes[0] if not s._child_slashes.is_empty() else null
		var dc0: int = ArcSlash.draw_calls
		s.open_window(0.0, Vector2.ZERO, s.slash_radius)
		_tick_open(s, 6)
		await _wait(2)
		var c0_ok: bool = c0 != null and not c0._baked_on and c0.visible
		_check("D4c（保帧%d）同一宿主上：本体窗有槽走烘焙（节点隐藏、本体刀实例写在槽 0）；子斩窗无槽走即时绘制（节点可见、重绘计数增长）" % b,
			s._baked_on and not s.visible and _inst_active(layer._buf, ArcSlash.PART_BODY)
			and c0_ok and ArcSlash.draw_calls > dc0,
			"本体窗 烘焙=%s 可见=%s 实例=%s｜子斩窗 烘焙=%s 可见=%s｜重绘计数 +%d" % [str(s._baked_on),
			str(s.visible), str(_inst_active(layer._buf, ArcSlash.PART_BODY)),
			(str(c0._baked_on) if c0 != null else "未建"), (str(c0.visible) if c0 != null else "未建"),
			ArcSlash.draw_calls - dc0])
		_check("D4d（保帧%d）宿主绘制节点实例数 =（本体槽 16 + 子斩槽 16）× 部件 6 = 192" % b,
			layer != null and layer._mm.instance_count == 192,
			"实例数 %d" % (layer._mm.instance_count if layer != null else -1))
		for i in range(30):
			s.tick(DT, Vector2.ZERO)                # 子斩窗过期回静态池
		await _free_weapons()


# ── D5 手机每宿主分池给子斩窗分槽（回归对照）──────────────────────
func _d5_mobile_host_pool() -> void:
	print("── D5 手机每宿主分池给子斩窗分槽（回归对照）──")
	GameConfig.mobile_override = 1
	MeleeBake.bake_override = -1
	for b in [0, 1]:
		PerfGovernor.boost_override = b
		_stub_bake()
		var w := _make_w9()
		await _wait(8)
		var s: ArcSlash = w._ensure_slash_instance()
		var act0: int = ArcSlash._child_slot_active
		_open_children(s, 3)
		_check("D5a（保帧%d）自动档四个读口 = 关·开·开·96" % b, _read() == [false, true, true, 96],
			_fmt(_read()))
		var bad := 0
		for k in range(s._child_slashes.size()):
			var c: ArcSlash = s._child_slashes[k]
			if c._inst_slot != OrbitWeapon.BAKE_BODY_SLOTS + c.slot_index or c.slot_index != k:
				bad += 1
			if not c._slot_pooled or c._pool_host != w or c.get_parent() != w:
				bad += 1
		_check("D5b（保帧%d）子斩窗槽号 = 本体槽数 + 槽号（槽号 = 宿主内 0 起顺次）；池槽位、挂在本宿主下" % b,
			s._child_slashes.size() == 3 and bad == 0,
			"子斩窗 %d 道、不符 %d 处" % [s._child_slashes.size(), bad])
		_check("D5c（保帧%d）全局静态池不动（在池数不变）、宿主分池建槽数 = 3" % b,
			ArcSlash._child_slot_active == act0 and w._child_made == 3,
			"静态池在池 %d→%d、宿主分池建槽 %d" % [act0, ArcSlash._child_slot_active, w._child_made])
		var layer: Node2D = w.melee_layer()
		_tick_open(s, 6)
		var bad2 := 0
		for c in s._child_slashes:
			if not c._baked_on or c.visible \
					or not _inst_active(layer._buf, c._inst_slot * ArcSlash.PART_COUNT + ArcSlash.PART_BODY):
				bad2 += 1
		_check("D5d（保帧%d）子斩窗走烘焙：_baked_on、节点隐藏、本体刀实例写在本槽号的实例位；宿主绘制节点实例数 =（16 + 96）× 6 = 672" % b,
			s._child_slashes.size() == 3 and bad2 == 0 and layer._mm.instance_count == 672,
			"不符 %d 道、实例数 %d" % [bad2, layer._mm.instance_count])
		for i in range(30):
			s.tick(DT, Vector2.ZERO)                # 子斩窗过期回每宿主分池
		await _free_weapons()


# ── D6 电脑无头 + 保帧关走全局静态池：悬挂槽被剔除、不报脚本错误（回归）────
func _d6_static_pool_dangling() -> void:
	print("── D6 全局静态池悬挂槽剔除（电脑无头 + 保帧关）──")
	# 脚本错误探测：headless 没有脚本错误计数 API，用两个代理——① _open_child_slash 的取件处
	# 若报脚本错误，调用在那儿中断，走不到最后一句挂窗，子斩窗数不增；② 段内断言数守卫
	#（run() 对清单：本函数中途被脚本错误截断，断言数会变少）
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	MeleeBake.bake_override = -1
	var st0: Dictionary = ArcSlash.child_slot_pool_stats()
	var wa := _make_w9()
	var sa: ArcSlash = wa._ensure_slash_instance()
	_open_children(sa, 3)
	for i in range(30):
		sa.tick(DT, Vector2.ZERO)                # 子斩窗过期回全局静态池
	var st1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("D6a 前置：电脑无头 + 保帧关走全局静态池，宿主 A 的 3 道子斩窗关闭后回池（宿主分池不建槽、active 回到起点、free +3）",
		_read() == [false, false, false, 16] and wa._child_made == 0
			and int(st1.active) == int(st0.active) and int(st1.free) == int(st0.free) + 3,
		"%s｜宿主分池建槽 %d｜active %d→%d free %d→%d" % [_fmt(_read()), wa._child_made,
		int(st0.active), int(st1.active), int(st0.free), int(st1.free)])
	await _free_host(wa)
	var dang: int = _dangling_slots()
	_check("D6b 前置：释放宿主 A 后全局静态池里留下 3 个已释放的槽（悬挂槽）",
		dang == 3 and ArcSlash._child_slots.size() == int(st0.free) + 3,
		"悬挂槽 %d 个、在池 %d 个（起点 %d）" % [dang, ArcSlash._child_slots.size(), int(st0.free)])
	var wb := _make_w9()
	var sb: ArcSlash = wb._ensure_slash_instance()
	_open_children(sb, 3)
	var opened := 0
	for c in sb._child_slashes:
		if is_instance_valid(c) and c._slot_pooled and c._pool_host == null and c._inst_slot == -1:
			opened += 1
	_check("D6c 宿主 B 开 3 道子斩窗：取件处没有脚本错误，3 次调用都走到开窗，全是全局静态池槽位（_slot_pooled）",
		sb._child_slashes.size() == 3 and opened == 3,
		"开出 %d 道（其中全局静态池槽位 %d 道）" % [sb._child_slashes.size(), opened])
	_check("D6d 悬挂槽被剔除：全局静态池里不再有已释放的槽",
		_dangling_slots() == 0 and ArcSlash._child_slots.size() == int(st0.free),
		"悬挂槽 %d 个、在池 %d 个" % [_dangling_slots(), ArcSlash._child_slots.size()])
	var st2: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("D6e child_slot_pool_stats()：active / free 不为负；悬挂槽剔除不记账（不算复用 hits）——3 道新窗 active +3、news +3",
		int(st2.active) >= 0 and int(st2.free) >= 0 and int(st2.active) == int(st1.active) + 3
			and int(st2.free) == int(st0.free) and int(st2.hits) == int(st1.hits)
			and int(st2.news) == int(st1.news) + 3,
		"active %d→%d free %d hits %d→%d news %d→%d" % [int(st1.active), int(st2.active),
		int(st2.free), int(st1.hits), int(st2.hits), int(st1.news), int(st2.news)])
	for i in range(30):
		sb.tick(DT, Vector2.ZERO)                # 子斩窗过期回全局静态池
	var st3: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("D6f 宿主 B 的子斩窗关闭后回池：active 回到起点、free = 起点 + 3 且在池的槽全部有效；active / free 不为负",
		int(st3.active) >= 0 and int(st3.free) >= 0 and int(st3.active) == int(st0.active)
			and int(st3.free) == int(st0.free) + 3
			and ArcSlash._child_slots.size() - _dangling_slots() == int(st3.free),
		"active %d free %d（起点 %d / %d）" % [int(st3.active), int(st3.free), int(st0.active),
		int(st0.free)])
	await _free_weapons()


func _cleanup() -> void:
	MeleeBake.bake_override = int(_saved.bake)
	MeleeBake.bake_provider_override = Callable()
	MeleeBake.state_provider_override = Callable()
	GameConfig.mobile_override = int(_saved.mobile)
	PerfGovernor.boost_override = int(_saved.boost)
	ArcSlash.child_slot_pool_enabled = bool(_saved.pool)
	ArcSlash.host_pool_override = int(_saved.host)
	ArcSlash.child_slot_max_override = int(_saved.cap)
	for w: Node in _weapons:
		if is_instance_valid(w):
			w.queue_free()
	_weapons.clear()
	await _wait(2)
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0
	MeleeBake.reset_for_tests()
	PerfGovernor.set_process(bool(_saved.gov_proc))
