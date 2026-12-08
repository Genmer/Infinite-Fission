# tests/qa_r303_desktop_bake_qa_cases.gd —— R303 电脑自动档 独立测试用例体（入口运行时加载）。
# 预期表独立手推（_expect_row，不复读产品公式）；无头进程电脑自动档恒假：
#   Q1 谓词矩阵：mobile_override 0/1 × boost_override 0/1 × 三注入口各 0/1/-1 全组合（108 行）
#      + 注入口强开烘焙不改池口径（改动刻意读 desktop_auto_on 的锚点）
#   Q2 全局静态池悬挂槽：宿主释放留悬挂槽 → 再开窗不报脚本错误、窗正常开出、悬挂槽剔除、stats 不为负
#   Q3 槽号口径：静态池 _inst_slot -1；每宿主分池 = 本体槽 16 + 槽号（含孙代 gen2、空闲槽复用）
#   Q4 上限钳制溢出：每宿主分池钳 2（2 槽位 + 2 溢出）；静态池自然溢出（第 17 道）
#   Q5 电脑无头强开烘焙：本体窗烘焙、子斩窗仍即时（池口径不受烘焙注入口影响）
# 夹具：真 OrbitWeapon + W9 .tres，烘焙走 bake_provider_override 桩；收尾还原全部静态并释放夹具。
extends RefCounted

const MeleeBake := preload("res://scripts/render/melee_bake.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const DT := 1.0 / 60.0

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


func _expect_row(p_m: bool, p_bo: int, p_ho: int, p_co: int) -> Array:
	# 手推预期（无头）：电脑自动档恒假（无渲染器）；烘焙/分池自动档 = 手机；上限自动档 = 手机 96 / 电脑 16。
	# 手机三读口与改前逐位相同（true / true / 96）；电脑无头保帧开或关都与改前相同（false / false / 16）
	var bake: bool = p_m
	if p_bo == 0:
		bake = false
	elif p_bo == 1:
		bake = true
	var host: bool = p_m
	if p_ho == 0:
		host = false
	elif p_ho == 1:
		host = true
	var cap: int = 96 if p_m else 16
	if p_co >= 0:
		cap = p_co
	return [false, bake, host, cap]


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
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	_q1_matrix()
	_stub_bake()
	await _q2_dangling()
	await _q3_slots()
	await _q4_overflow()
	await _q5_forced_bake()
	await _cleanup()
	_completed = true
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── Q1 谓词矩阵 ───────────────────────────────────────────────────
func _q1_matrix() -> void:
	print("── Q1 谓词矩阵（mobile × 保帧 × 三注入口 0/1/-1 全组合） ──")
	_check("Q1a 前置：本进程无头（电脑自动档的无头判据成立）", DisplayServer.get_name() == "headless",
		DisplayServer.get_name())
	for m in [0, 1]:
		for b in [0, 1]:
			GameConfig.mobile_override = m
			PerfGovernor.boost_override = b
			var bad := []
			for bo in [-1, 0, 1]:
				MeleeBake.bake_override = bo
				for ho in [-1, 0, 1]:
					ArcSlash.host_pool_override = ho
					for co in [-1, 0, 1]:
						ArcSlash.child_slot_max_override = co
						var got := _read()
						var want := _expect_row(m == 1, bo, ho, co)
						if got != want:
							bad.append("m=%d b=%d bake_ov=%d host_ov=%d cap_ov=%d got=%s want=%s"
								% [m, b, bo, ho, co, str(got), str(want)])
			_check("Q1 矩阵 mobile=%d 保帧=%d：27 组合四读口全符（三条硬条件：手机与改前逐位同；电脑无头两种保帧都与改前同）" % [m, b],
				bad.is_empty(), "不符 %d 组：%s" % [bad.size(), "；".join(bad.slice(0, 3))])
	# 注入口强开烘焙不改变电脑上的池口径——改动刻意读 desktop_auto_on 而非 bake_on 的锚点
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	MeleeBake.bake_override = 1
	ArcSlash.host_pool_override = -1
	ArcSlash.child_slot_max_override = -1
	_check("Q1b 电脑无头强开烘焙（bake_override=1）：烘焙开但每宿主分池仍关、上限仍 16、电脑自动档仍假",
		_read() == [false, true, false, 16], str(_read()))
	MeleeBake.bake_override = -1
	ArcSlash.host_pool_override = -1
	ArcSlash.child_slot_max_override = -1


# ── 夹具 ──────────────────────────────────────────────────────────
func _stub_bake() -> void:
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()


func _make_w9() -> OrbitWeapon:
	var data: WeaponData = load(W9_PATH)
	var w := OrbitWeapon.new()
	w.setup(data, null, {})
	tree.root.add_child(w)
	_weapons.append(w)
	return w


func _open_children(p_s: ArcSlash, p_n: int) -> void:
	for k in range(p_n):
		p_s._open_child_slash(Vector2(24.0 * float(k), 16.0), 0.3 * float(k), 0.5, k % 2 == 1)


func _close_children(p_s: ArcSlash) -> void:
	# 40 拍 > 挥斩窗 0.34s（约 21 拍）——子斩窗由本体 tick 驱动，到期回池
	for i in range(40):
		p_s.tick(DT, Vector2.ZERO)


func _free_weapons() -> void:
	for w: Node in _weapons:
		if is_instance_valid(w):
			w.queue_free()
	_weapons.clear()
	await _wait(2)
	# 宿主整树释放后全局静态池里留的是已释放的槽，段间清空不外溢（qa_r301_bake_cases 收尾同款；
	# 悬挂槽被剔除本身由 Q2 覆盖）
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0


func _dangling_slots() -> int:
	# 静态池里已释放的槽数（循环变量不带类型：已释放的实例落不进带类型的变量）
	var n := 0
	for c in ArcSlash._child_slots:
		if c == null or not is_instance_valid(c):
			n += 1
	return n


# ── Q2 全局静态池悬挂槽剔除回归 ───────────────────────────────────
func _q2_dangling() -> void:
	print("── Q2 全局静态池悬挂槽剔除回归（电脑无头 + 保帧关） ──")
	var n2 := _pass + _fail
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	MeleeBake.bake_override = -1
	var st0: Dictionary = ArcSlash.child_slot_pool_stats()
	var wa := _make_w9()
	var sa: ArcSlash = wa._ensure_slash_instance()
	_open_children(sa, 3)
	_close_children(sa)
	var st1: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("Q2a 前置：3 道子斩窗走全局静态池并关闭回池（free +3、active 回起点、宿主分池不建槽）",
		sa._child_slashes.is_empty() and wa._child_made == 0
		and int(st1.free) == int(st0.free) + 3 and int(st1.active) == int(st0.active),
		"%s → %s" % [str(st0), str(st1)])
	wa.queue_free()
	_weapons.erase(wa)
	await _wait(2)
	_check("Q2b 前置：释放宿主 A 后静态池留下 3 个悬挂槽", _dangling_slots() == 3
		and ArcSlash._child_slots.size() == int(st0.free) + 3,
		"悬挂 %d / 在池 %d（起点 free %d）" % [_dangling_slots(), ArcSlash._child_slots.size(),
		int(st0.free)])
	var wb := _make_w9()
	var sb: ArcSlash = wb._ensure_slash_instance()
	_open_children(sb, 1)
	var c = sb._child_slashes[0] if sb._child_slashes.size() == 1 else null
	var c_ok: bool = c != null and is_instance_valid(c) and c._slot_pooled \
		and c._pool_host == null and c._inst_slot == -1 and c.visible
	_check("Q2c 池里 3 个悬挂槽时开 1 道子斩窗：取件处无脚本错误、窗正常开出（全局静态池槽位、_inst_slot -1、即时绘制可见）",
		sb._child_slashes.size() == 1 and c_ok,
		"开出 %d 道｜窗 %s" % [sb._child_slashes.size(), "有效" if c_ok else "无效/未开"])
	_check("Q2d 一次取件把 3 个悬挂槽全部剔除：池里不再有悬挂槽、在池数回起点",
		_dangling_slots() == 0 and ArcSlash._child_slots.size() == int(st0.free),
		"悬挂 %d / 在池 %d（起点 %d）" % [_dangling_slots(), ArcSlash._child_slots.size(), int(st0.free)])
	var st2: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("Q2e 悬挂槽剔除不记账：hits 不变、news +1、active = 起点 + 1、free = 起点；active / free 均不为负",
		int(st2.hits) == int(st1.hits) and int(st2.news) == int(st1.news) + 1
		and int(st2.active) == int(st0.active) + 1 and int(st2.free) == int(st0.free)
		and int(st2.active) >= 0 and int(st2.free) >= 0,
		"%s → %s" % [str(st1), str(st2)])
	_close_children(sb)
	var st3: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("Q2f 子斩窗关闭回池：active 回起点、free = 起点 + 1、在池槽全部有效、stats 不为负",
		int(st3.active) == int(st0.active) and int(st3.free) == int(st0.free) + 1
		and _dangling_slots() == 0 and int(st3.active) >= 0 and int(st3.free) >= 0,
		"%s（起点 %s）" % [str(st3), str(st0)])
	await _free_weapons()
	_check("Q2g 段内断言数守卫（中途脚本错误会让本段断言数变少）", _pass + _fail - n2 == 6,
		"本段实际 %d 条" % (_pass + _fail - n2))


# ── Q3 子斩窗槽号口径 ─────────────────────────────────────────────
func _q3_slots() -> void:
	print("── Q3 子斩窗槽号口径（静态池 -1 / 每宿主分池 = 本体槽 + 槽号） ──")
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	MeleeBake.bake_override = -1
	var wd := _make_w9()
	var sd: ArcSlash = wd._ensure_slash_instance()
	_open_children(sd, 3)
	var d_bad := 0
	for c in sd._child_slashes:
		if not c._slot_pooled or c._pool_host != null or c.slot_index != -1 or c._inst_slot != -1:
			d_bad += 1
	_check("Q3a 电脑无头自动档：子斩窗走全局静态池——slot_index / _inst_slot 均 -1、不属每宿主分池、宿主不建槽",
		sd._child_slashes.size() == 3 and d_bad == 0 and wd._child_made == 0,
		"子斩窗 %d 道、不符 %d 处、宿主分池建槽 %d" % [sd._child_slashes.size(), d_bad, wd._child_made])
	_close_children(sd)
	await _free_weapons()
	GameConfig.mobile_override = 1
	var wm := _make_w9()
	await _wait(6)
	var layer: Node2D = wm.melee_layer()
	var s: ArcSlash = wm._ensure_slash_instance()
	_open_children(s, 3)
	var m_bad := 0
	for k in range(s._child_slashes.size()):
		var c: ArcSlash = s._child_slashes[k]
		if c.slot_index != k or c._inst_slot != OrbitWeapon.BAKE_BODY_SLOTS + k \
				or c._pool_host != wm or c.get_parent() != wm or not c._slot_pooled:
			m_bad += 1
	_check("Q3b 手机每宿主分池：槽号 = 本体槽 16 + 槽号（0 起顺次）、池槽挂在本宿主下；宿主绘制节点实例数 =（16+96）× 6 = 672",
		s._child_slashes.size() == 3 and m_bad == 0 and layer != null
		and layer._mm.instance_count == 672,
		"不符 %d 处、实例数 %d" % [m_bad, layer._mm.instance_count if layer != null else -1])
	_close_children(s)
	var freed_ok: bool = wm._child_free.size() == 3
	for c in wm._child_free:
		if c._pool_host != wm or c._inst_slot != OrbitWeapon.BAKE_BODY_SLOTS + c.slot_index:
			freed_ok = false
	_check("Q3c 子斩窗关闭回每宿主分池：_child_free 收 3 槽、空槽保留槽号、建槽数不变",
		freed_ok and wm._child_made == 3 and s._child_slashes.is_empty(),
		"free=%d made=%d" % [wm._child_free.size(), wm._child_made])
	var news0: int = int(ArcSlash.child_slot_pool_stats().news)
	var hits0: int = int(ArcSlash.child_slot_pool_stats().hits)
	_open_children(s, 2)
	var r_bad := 0
	for c in s._child_slashes:
		if c._inst_slot != OrbitWeapon.BAKE_BODY_SLOTS + c.slot_index or not c._slot_pooled:
			r_bad += 1
	var st_r: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("Q3d 再开 2 道：复用空闲槽（news 不增、hits +2）、槽号仍 = 本体槽 + 槽号",
		int(st_r.news) == news0 and int(st_r.hits) == hits0 + 2 and r_bad == 0
		and wm._child_made == 3,
		"news %d→%d hits %d→%d 不符 %d 处" % [news0, int(st_r.news), hits0, int(st_r.hits), r_bad])
	_close_children(s)
	await _free_weapons()
	# 孙代（gen2）：子斩窗的子斩窗同池同口径
	var wg := _make_w9()
	var sg: ArcSlash = wg._ensure_slash_instance()
	_open_children(sg, 1)
	var c1: ArcSlash = sg._child_slashes[0]
	c1._open_child_slash(Vector2(8.0, 0.0), 1.0, 0.5)
	var g: ArcSlash = c1._child_slashes[0] if c1._child_slashes.size() == 1 else null
	_check("Q3e 孙代（gen2）同池同口径：generation = 2、槽号 = 本体槽 16 + 槽号 1、属同一宿主分池",
		g != null and g.generation == 2 and g.slot_index == 1
		and g._inst_slot == OrbitWeapon.BAKE_BODY_SLOTS + 1 and g._pool_host == wg
		and wg._child_made == 2,
		"gen=%d slot=%d inst=%d made=%d" % [g.generation if g != null else -1,
		g.slot_index if g != null else -1, g._inst_slot if g != null else -1,
		wg._child_made])
	c1.window_left = DT * 0.5
	if g != null:
		g.window_left = DT * 0.5
	sg.tick(DT, Vector2.ZERO)                    # 深度优先：孙代先回收、子代随后回同一池
	var pool_ok: bool = wg._child_free.size() == 2
	for c in wg._child_free:
		if c._pool_host != wg or c._inst_slot != OrbitWeapon.BAKE_BODY_SLOTS + c.slot_index:
			pool_ok = false
	var st_g: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("Q3f 孙代与子代关窗后回同一每宿主分池：_child_free 收 2 槽、槽号保留；stats active / free 不为负",
		pool_ok and sg._child_slashes.is_empty() and wg._child_made == 2
		and int(st_g.active) >= 0 and int(st_g.free) >= 0,
		"free=%d made=%d 余 %d 道未关 stats=%s" % [wg._child_free.size(), wg._child_made,
		sg._child_slashes.size(), str(st_g)])
	await _free_weapons()


# ── Q4 上限钳制溢出 ───────────────────────────────────────────────
func _q4_overflow() -> void:
	print("── Q4 上限钳制溢出 ──")
	GameConfig.mobile_override = 1
	ArcSlash.child_slot_max_override = 2
	var w := _make_w9()
	await _wait(4)
	var layer: Node2D = w.melee_layer()
	var s: ArcSlash = w._ensure_slash_instance()
	var ov0: int = int(ArcSlash.child_slot_pool_stats().overflow_created)
	_open_children(s, 4)
	var pooled := 0
	var over := 0
	var max_slot := -1
	for c in s._child_slashes:
		if c._slot_pooled:
			pooled += 1
			max_slot = maxi(max_slot, c._inst_slot)
			if c._pool_host != w:
				pooled = -99
		else:
			over += 1
			if c._inst_slot != -1 or not c.visible:
				over = -99
	_check("Q4a 每宿主分池钳 2：4 道子斩窗 = 2 槽位（槽号 ≤ 17、属本宿主）+ 2 溢出（_inst_slot -1、即时绘制可见）；溢出计 +2；宿主绘制节点实例数 =（16+2）× 6 = 108",
		pooled == 2 and over == 2 and max_slot <= OrbitWeapon.BAKE_BODY_SLOTS + 1
		and w._child_made == 2
		and int(ArcSlash.child_slot_pool_stats().overflow_created) == ov0 + 2
		and layer != null and layer._mm.instance_count == 108,
		"槽位 %d 溢出 %d 最大槽号 %d 建槽 %d 溢出计 %d→%d 实例数 %d" % [pooled, over, max_slot,
		w._child_made, ov0, int(ArcSlash.child_slot_pool_stats().overflow_created),
		layer._mm.instance_count if layer != null else -1])
	_close_children(s)
	ArcSlash.child_slot_max_override = -1
	await _free_weapons()
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	var w2 := _make_w9()
	var s2: ArcSlash = w2._ensure_slash_instance()
	var ov1: int = int(ArcSlash.child_slot_pool_stats().overflow_created)
	_open_children(s2, 17)
	var act: int = ArcSlash._child_slot_active
	var pooled2 := 0
	var over2 := 0
	for c in s2._child_slashes:
		if c._slot_pooled:
			pooled2 += 1
		else:
			over2 += 1
			if c._inst_slot != -1 or not c.visible:
				over2 = -99
	_check("Q4b 电脑静态池：17 道子斩窗 = 16 槽位（在池计数 16）+ 1 溢出（_inst_slot -1、可见）、溢出计 +1",
		pooled2 == 16 and over2 == 1 and act == 16
		and int(ArcSlash.child_slot_pool_stats().overflow_created) == ov1 + 1,
		"槽位 %d 溢出 %d 在池 %d 溢出计 %d→%d" % [pooled2, over2, act, ov1,
		int(ArcSlash.child_slot_pool_stats().overflow_created)])
	_close_children(s2)
	var st_b: Dictionary = ArcSlash.child_slot_pool_stats()
	_check("Q4c 关窗回池后 stats 不为负：active 回起点、在池槽全部有效",
		int(st_b.active) >= 0 and int(st_b.free) >= 0 and _dangling_slots() == 0,
		str(st_b))
	await _free_weapons()


# ── Q5 电脑无头强开烘焙：池口径不受烘焙注入口影响 ─────────────────
func _q5_forced_bake() -> void:
	print("── Q5 电脑无头强开烘焙：本体窗烘焙、子斩窗仍即时 ──")
	GameConfig.mobile_override = 0
	PerfGovernor.boost_override = 0
	MeleeBake.bake_override = 1
	_stub_bake()
	var w := _make_w9()
	await _wait(6)
	var s: ArcSlash = w._ensure_slash_instance()
	_open_children(s, 2)
	var kids_ok := true
	for c in s._child_slashes:
		if c._inst_slot != -1 or not c.visible or c._baked_on:
			kids_ok = false
	var layer: Node2D = w.melee_layer()
	s.open_window(0.4, Vector2.ZERO, s.slash_radius)
	for i in range(6):
		s.window_left = 0.2
		s.tick(DT, Vector2.ZERO)
	await _wait(2)
	_check("Q5a 强开烘焙：本体窗走烘焙（_baked_on、节点隐藏、槽 0 本体刀实例在写）；宿主绘制节点实例数 =（16+16）× 6 = 192",
		s._baked_on and not s.visible and layer != null
		and layer._mm.instance_count == 192
		and int(layer._tile_of[ArcSlash.PART_BODY]) != -1,
		"烘焙=%s 可见=%s 实例数 %d 槽0体实例=%s" % [str(s._baked_on), str(s.visible),
		layer._mm.instance_count if layer != null else -1,
		str(int(layer._tile_of[ArcSlash.PART_BODY]) != -1) if layer != null else "-"])
	_check("Q5b 同宿主子斩窗仍走即时绘制（_inst_slot -1、可见、不烘焙）",
		s._child_slashes.size() == 2 and kids_ok,
		"子斩窗 %d 道、不符 %s" % [s._child_slashes.size(), str(kids_ok)])
	_close_children(s)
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
	# 宿主整树释放后全局静态池里留的是已释放的槽——清空不外溢（既有套件收尾同款）
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0
	MeleeBake.reset_for_tests()
	PerfGovernor.set_process(bool(_saved.gov_proc))
