# tests/qa_r301_bake_cases.gd — R301 包 A 用例体。
# 覆盖：A-T1 挥斩姿态（对照手算参考）/ A-T2 烘焙缓存（键串、去重、桩失败、战斗期不消化）/
# A-T3 宿主绘制节点（摆放式对照手算、commands_per_step 四档、_process 零循环）/
# A-T4 弧斩接入（就绪零重绘、失败回落、强关回落）/ A-T5 力场接入 /
# A-T6 每宿主分池（零溢出、零重挂、池关回退）。夹具：真 OrbitWeapon + W9 .tres，
# 烘焙走 bake_provider_override 桩；收尾还原全部静态并释放夹具。
extends RefCounted

const MeleeBake := preload("res://scripts/render/melee_bake.gd")
const MeleeLayer := preload("res://scripts/render/melee_batch_layer.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const DT := 1.0 / 60.0

class StubProvider extends RefCounted:
	var calls: int = 0
	var bad: Dictionary = {}
	var all_bad := false
	var tex: ImageTexture

	func _init() -> void:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		tex = ImageTexture.create_from_image(img)

	func feed(p_key: String) -> Texture2D:
		calls += 1
		return null if (all_bad or bad.has(p_key)) else tex


class StubTarget extends Node2D:
	var uid: int = 0
	var dead := false
	var hitbox_r := 12.0


class StubBulletGrid extends SpaceGrid:
	# 空弹场替身：记录被查询次数
	var calls: int = 0

	func is_empty() -> bool:
		return true

	func query_arc(_pos: Vector2, _radius: float, _dir: float, _half: float) -> Array[Node2D]:
		calls += 1
		return []

	func query_circle(_pos: Vector2, _radius: float) -> Array[Node2D]:
		calls += 1
		return []


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _prov: StubProvider = null
var _weapons: Array = []
var _saved := {}


func fail_count() -> int:
	return _fail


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


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"mobile": GameConfig.mobile_override, "bake": MeleeBake.bake_override,
		"first": MeleeBake.in_battle_first_bake, "field": OrbitField.field_bake_override,
		"pool": ArcSlash.child_slot_pool_enabled, "host": ArcSlash.host_pool_override,
		"cap": ArcSlash.child_slot_max_override, "empty": ArcSlash.bullet_empty_early_out}
	PerfGovernor.set_process(false)
	GameConfig.mobile_override = 1
	MeleeBake.bake_override = 1
	MeleeBake.in_battle_first_bake = true
	OrbitField.field_bake_override = -1
	ArcSlash.child_slot_pool_enabled = true
	ArcSlash.host_pool_override = -1
	ArcSlash.child_slot_max_override = -1
	ArcSlash.bullet_empty_early_out = true
	_p1_pose()
	await _p2_bake()
	await _p3_arc()
	await _p4_field()
	await _p5_slots()
	_p6_empty_bullets()
	await _cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── P1 挥斩姿态（A-T1） ────────────────────────────────────────────
func _ref_sweep(p_facing: float, p_half: float, p_e: float) -> float:
	return p_facing - p_half + 2.0 * p_half * clampf(p_e * 1.15, 0.0, 1.0)


func _fits(p_box: Rect2, p_cells: Array) -> bool:
	for c in p_cells:
		if p_box.size.x <= float(c.x) and p_box.size.y <= float(c.y):
			return true
	return false


func _p1_pose() -> void:
	print("── P1 挥斩姿态（window_pose 对照手算参考） ──")
	var bad := 0
	var checked := 0
	for t2 in [false, true]:
		for rev in [false, true]:
			for left in [OrbitWeapon.SLASH_WINDOW, OrbitWeapon.SLASH_WINDOW * 0.5,
					OrbitWeapon.SLASH_WINDOW * 0.03, 0.0]:
				var s := ArcSlash.new()
				s.spawn({"slash_radius": 230.0, "arc_deg": 200.0, "transcended": t2,
					"sweep_reverse": rev})
				s.facing = 0.7
				s.window_left = left
				s.window_pose()
				var half := deg_to_rad(200.0) * 0.5
				var progress := clampf(1.0 - left / OrbitWeapon.SLASH_WINDOW, 0.0, 1.0)
				var eff := (1.0 - progress) if rev else progress
				var n_trail := (1 if eff > 0.16 else 0) + (1 if eff > 0.32 else 0)
				var n_lead := 0
				if t2:
					n_lead = (1 if eff < 0.84 else 0) + (1 if eff < 0.68 else 0)
				checked += 1
				if absf(s.wp_sweep - _ref_sweep(0.7, half, eff)) > 1e-6:
					bad += 1
				if s.wp_trail_drawn != n_trail or s.wp_lead_drawn != n_lead:
					bad += 1
				if n_trail >= 1 and absf(s.wp_rot[0] - _ref_sweep(0.7, half, eff - 0.16)) > 1e-6:
					bad += 1
				if n_trail >= 2 and absf(s.wp_rot[1] - _ref_sweep(0.7, half, eff - 0.32)) > 1e-6:
					bad += 1
				if n_lead >= 1 and absf(s.wp_rot[ArcSlash.PART_LEAD0] - _ref_sweep(0.7, half, eff + 0.16)) > 1e-6:
					bad += 1
				if n_lead >= 2 and absf(s.wp_rot[ArcSlash.PART_LEAD1] - _ref_sweep(0.7, half, eff + 0.32)) > 1e-6:
					bad += 1
				if absf(s.wp_bscale - 230.0 / 150.0) > 1e-6:
					bad += 1
				s.free()
	_check("1a 姿态角/残影把数/缩放对照手算（质变×回扫×4 个进度 = %d 组）" % checked, bad == 0,
		"不符 %d 处" % bad)
	var box_bad := 0
	for style in [ArcSlash.STYLE_SABER, ArcSlash.STYLE_GREATSWORD]:
		for t2 in [false, true]:
			var s2 := ArcSlash.new()
			s2.spawn({"slash_radius": 150.0, "blade_style": style, "transcended": t2})
			var w := (1.6 * (1.3 if t2 else 1.0)) if style == ArcSlash.STYLE_GREATSWORD else 1.0
			var box := s2.part_box(ArcSlash.PART_BODY)
			for p in s2._blade_polygon():
				if not box.grow(0.01).has_point(p):
					box_bad += 1
			for key in ["guard", "hilt"]:
				for p in s2._blade_lines(w)[key]:
					if not box.grow(0.01).has_point(p):
						box_bad += 1
			if not _fits(box, ArcSlash.CELL_BLADE):
				box_bad += 1
			s2.slash_radius = 230.0
			var tb := s2.part_box(ArcSlash.PART_TIP)
			for i in range(5):
				# 画笔位弧心对 +Y、跨 ±14°
				var a := PI * 0.5 - deg_to_rad(14.0) + deg_to_rad(28.0) * float(i) / 4.0
				var p := Vector2(cos(a), sin(a)) * (230.0 * 0.97)
				if not tb.grow(0.01).has_point(p):
					box_bad += 1
			if not _fits(tb, ArcSlash.CELL_TIP):
				box_bad += 1
			s2.free()
	_check("1b 部件包围盒包住全部顶点且放得进候选格", box_bad == 0, "不符 %d 处" % box_bad)
	# 画笔按缩放档出图：q 档的盒 = 表盒 × q，unit = 1/q（实例几何 = 表盒 × 视觉缩放）
	var ref := ArcSlash.new()
	ref.spawn({"slash_radius": 150.0})
	var box0 := ref.part_box(ArcSlash.PART_BODY)
	var q_bad := 0
	for step in [4, 5, 6, 8]:
		var q := float(step) * 0.25
		var r := 150.0 * q
		var pw := ArcSlash.TilePainter.new()
		pw.part = ArcSlash.PART_BODY
		pw.radius = r
		var q2 := float(roundi(clampf(r / 150.0, 0.8, 2.4) * 4.0)) * 0.25
		pw.scale_q = q2
		var host := Node2D.new()
		var info: Dictionary = pw.paint(host)
		var want := Rect2(box0.position * q2, box0.size * q2)
		if absf(float(info.unit) - 1.0 / q2) > 1e-9 or not (info.box as Rect2).is_equal_approx(want):
			q_bad += 1
		var painter: ArcSlash = info.node
		if absf(painter._paint_scale - q2) > 1e-9:
			q_bad += 1
		host.free()
	ref.free()
	_check("1c 刀体画笔按 0.25 缩放档出图（盒 ×q、unit = 1/q）", q_bad == 0, "不符 %d 处" % q_bad)


# ── 夹具 ──────────────────────────────────────────────────────────
func _make_w9(p_transcended: bool) -> OrbitWeapon:
	var data: WeaponData = load(W9_PATH)
	var w := OrbitWeapon.new()
	w.setup(data, null, {})
	w.transcended = p_transcended
	w._bake_sync()
	tree.root.add_child(w)
	_weapons.append(w)
	return w


func _inst_active(p_buf: PackedFloat32Array, p_i: int) -> bool:
	return p_buf[p_i * 12] != 0.0 or p_buf[p_i * 12 + 1] != 0.0


func _free_weapons() -> void:
	# 阶段收尾：释放本阶段夹具（commands_per_step 数的是全树，上一阶段的宿主会混进读数）
	for w: Node in _weapons:
		if is_instance_valid(w):
			w.queue_free()
	_weapons.clear()
	await _wait(2)


# ── P2 烘焙缓存（A-T2） ────────────────────────────────────────────
func _p2_bake() -> void:
	print("── P2 烘焙缓存 ──")
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()
	var c := Color(0.35, 0.92, 0.55)
	var k1: String = MeleeBake.bake_key(4, &"saber", c, true, false, 1, 6)
	var k2: String = MeleeBake.bake_key(4, &"saber", c, true, false, 1, 6)
	var k3: String = MeleeBake.bake_key(4, &"saber", c, true, false, 1, 7)
	_check("2a 同输入键串相同、缩放档不同则键不同", k1 == k2 and k1 != k3, "%s | %s" % [k1, k3])
	var w := _make_w9(false)
	_check("2b 一个宿主预登记去重后待烘键数 = 10（2 个缩放档 × 3 把刀 + 4 个半径的刀尖）",
		MeleeBake.pending() == 10, "pending=%d" % MeleeBake.pending())
	await _wait(6)
	_check("2c 全部就绪、零失败、供料恰调 10 次",
		MeleeBake.stats().ready == 10 and MeleeBake.stats().failed == 0 and _prov.calls == 10,
		str(MeleeBake.stats()))
	var calls0 := _prov.calls
	var paints0 := int(MeleeBake.stats().paints)
	w._bake_sync()
	MeleeBake.request([ArcSlash._tip_key(150.0), ArcSlash._tip_key(150.0 * ArcSlash.CHILD_RADIUS_RATIO)])
	await _wait(3)
	_check("2d 第二次登记构建计数 +0", _prov.calls == calls0
		and int(MeleeBake.stats().paints) == paints0, "calls %d→%d" % [calls0, _prov.calls])
	_prov.bad["X|bad"] = true
	MeleeBake.request_tile("X|bad", Callable(), [Vector2i(64, 128)])
	MeleeBake.request_tile("X|bad", Callable(), [Vector2i(64, 128)])
	await _wait(3)
	var failed0 := int(MeleeBake.stats().failed)
	_check("2e 桩供料返回空 → 键未就绪、failed +1（重复登记只算一格）",
		not MeleeBake.is_ready("X|bad") and failed0 == 1
		and MeleeBake.tex("X|bad") == null, str(MeleeBake.stats()))
	var calls1 := _prov.calls
	MeleeBake.tex("X|bad")
	MeleeBake.is_ready("X|bad")
	MeleeBake.request(["X|bad"])
	await _wait(3)
	_check("2f 失败键冷却期内再取不再调供料", _prov.calls == calls1, "%d→%d" % [calls1, _prov.calls])
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.in_battle_first_bake = false
	MeleeBake.state_provider_override = func() -> bool: return true
	for i in range(3):
		MeleeBake.request_tile("Y|%d" % i, Callable(), [Vector2i(64, 128)])
	await _wait(4)
	_check("2g in_battle_first_bake=false 且战斗中：队列不消化", MeleeBake.pending() == 3
		and _prov.calls == 0, "pending=%d" % MeleeBake.pending())
	MeleeBake.battle_bake_frames = 1
	MeleeBake.in_battle_first_bake = true
	await _wait(4)
	_check("2h in_battle_first_bake=true 且 battle_bake_frames=1：战斗中每帧 ≤1 格消化完（改前行为）",
		MeleeBake.pending() == 0 and MeleeBake.stats().ready == 3, str(MeleeBake.stats()))
	MeleeBake.in_battle_first_bake = false
	MeleeBake.battle_bake_frames = MeleeBake.BATTLE_BATCH_FRAMES
	for i in range(5):
		MeleeBake.request_tile("Z|%d" % i, Callable(), [Vector2i(64, 128)])
	await _wait(2)
	_check("2h2 默认战斗分批：批间隔内队列不消化（待烘 5）", MeleeBake.pending() == 5,
		"pending=%d" % MeleeBake.pending())
	MeleeBake.in_battle_first_bake = true
	await _wait(2)
	_check("2h3 默认战斗分批：一批之后仍余 1 格（一批 ≤ 视口数 4）", MeleeBake.pending() == 1
		and MeleeBake.stats().ready == 7, str(MeleeBake.stats()))
	await _wait(MeleeBake.BATTLE_BATCH_FRAMES + 2)
	_check("2h4 默认战斗分批：两批之后全部就绪", MeleeBake.pending() == 0
		and MeleeBake.stats().ready == 8, str(MeleeBake.stats()))
	MeleeBake.state_provider_override = Callable()
	await _free_weapons()
	# 图集放不下：丢无人引用的格不记失败，并留出余量让下一个新格不必再搬一次
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()
	for i in range(16):
		MeleeBake.request_tile("F|%d" % i, Callable(), [Vector2i(512, 512)])
	await _wait(8)
	var st16: Dictionary = MeleeBake.stats()
	_check("2j 16 个 512×512 格正好铺满图集：全就绪、零搬移",
		int(st16.ready) == 16 and int(st16.compactions) == 0, str(st16.get("ready")))
	MeleeBake.request_tile("F|new", Callable(), [Vector2i(512, 512)])
	await _wait(3)
	var st17: Dictionary = MeleeBake.stats()
	_check("2k 第 17 格放不下 → 搬移一次：丢掉的格记 evicted、不记 failed；新格就绪",
		MeleeBake.is_ready("F|new") and int(st17.compactions) == 1 and int(st17.failed) == 0
			and int(st17.evicted) >= 1 and int(st17.ready) + int(st17.evicted) == 17,
		"ready=%d evicted=%d failed=%d compactions=%d" % [int(st17.ready), int(st17.evicted),
		int(st17.failed), int(st17.compactions)])
	MeleeBake.request_tile("F|new2", Callable(), [Vector2i(512, 512)])
	await _wait(3)
	var st18: Dictionary = MeleeBake.stats()
	_check("2l 搬移留有余量：第 18 格直接放下，不再搬移", MeleeBake.is_ready("F|new2")
		and int(st18.compactions) == 1, str(int(st18.compactions)))
	# 2m：登记方出图前已释放——画笔回 cancel、待烘格撤销（不计失败、不进冷却），同键可立即重新登记
	var gone := OrbitField.new()
	tree.root.add_child(gone)
	var fp := OrbitField.FieldPainter.new()
	fp.take(gone)
	MeleeBake.request_tile("F|gone", Callable(fp, &"paint"), [Vector2i(64, 64)], 1.0)
	gone.free()
	var host := Node2D.new()
	tree.root.add_child(host)
	var canc: Dictionary = fp.paint(host)
	host.free()
	var t_gone = MeleeBake._bake.tiles.get("F|gone")
	var had_tile: bool = t_gone != null
	var failed_before := int(MeleeBake.stats().failed)
	if had_tile:
		MeleeBake._bake._drop(t_gone)
	_check("2m 登记方已释放：画笔回 cancel；待烘格撤销后键让出、不计失败", bool(canc.get("cancel", false))
		and had_tile and not MeleeBake._bake.tiles.has("F|gone")
		and int(MeleeBake.stats().failed) == failed_before
		and MeleeBake._bake.free_ids.has(t_gone.id) and t_gone.state == MeleeBake.ST_EVICTED, str(canc))
	MeleeBake.request_tile("F|gone", Callable(), [Vector2i(64, 64)], 1.0)
	await _wait(3)
	_check("2m 同键重新登记：新格照常就绪", MeleeBake.is_ready("F|gone")
		and MeleeBake._bake.tiles["F|gone"] != t_gone, str(MeleeBake.stats()))


# ── P3 宿主绘制节点 + 弧斩接入（A-T3 / A-T4） ─────────────────────
func _p3_arc() -> void:
	print("── P3 宿主绘制节点与弧斩接入 ──")
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	var w := _make_w9(true)
	await _wait(8)
	var layer: Node2D = w.melee_layer()
	var slots := OrbitWeapon.BAKE_BODY_SLOTS + ArcSlash.child_slot_max()
	_check("3a 宿主绘制节点：1 个 MultiMesh、实例数 =（本体槽 + 子斩槽）× 部件数、预登记键全就绪",
		layer != null and layer.get_child_count() == 1 and layer._mmi != null
		and layer._mm.instance_count == slots * ArcSlash.PART_COUNT
		and MeleeBake.stats().failed == 0 and MeleeBake.pending() == 0,
		"n=%d stats=%s" % [layer._mm.instance_count if layer != null else -1, str(MeleeBake.stats())])
	# 摆放式对照手算（直接钉一格的摆放参数）
	var tip_id := MeleeBake.tile_id(ArcSlash._tip_key(150.0))
	var pl := MeleeBake.place()
	var keep := pl.slice(tip_id * 12, tip_id * 12 + 9)
	pl[tip_id * 12] = 10.0
	pl[tip_id * 12 + 1] = -4.0
	pl[tip_id * 12 + 2] = 2.0
	pl[tip_id * 12 + 3] = 0.5
	pl[tip_id * 12 + 4] = 256.0
	pl[tip_id * 12 + 5] = 128.0
	layer.write(0, Vector2(100.0, 50.0), 0.7, 3.0, tip_id, 0.25)
	var b: PackedFloat32Array = layer._buf
	var cs := cos(0.7)
	var sn := sin(0.7)
	var exp := [cs * 384.0, -sn * 192.0, 0.0, 100.0 + 60.0 * cs + 24.0 * sn, sn * 384.0,
		cs * 192.0, 0.0, 50.0 + 60.0 * sn - 24.0 * cs, keep[6], keep[7], keep[8], 0.25]
	var dmax := 0.0
	for i in range(12):
		dmax = maxf(dmax, absf(b[i] - float(exp[i])))
	for i in range(9):
		pl[tip_id * 12 + i] = keep[i]
	layer.write(0, Vector2.ZERO, 0.0, 0.0, -1, 0.0)
	_check("3b write 摆放式对照手算（12 浮点最大偏差 < 1e-4）", dmax < 1e-4, "max=%f" % dmax)
	_check("3b2 p_tile < 0 清空实例", not _inst_active(layer._buf, 0))
	# 3b3：清空须同时复位格号缓存——否则再写同格号时跳过颜色重写，实例还指着搬移前的旧格原点
	layer.write(0, Vector2(100.0, 50.0), 0.0, 1.0, tip_id, 1.0)
	pl[tip_id * 12 + 6] = float(keep[6]) + 0.125
	layer.write(0, Vector2.ZERO, 0.0, 0.0, -1, 0.0)
	layer.write(0, Vector2(100.0, 50.0), 0.0, 1.0, tip_id, 1.0)
	var col_new := float(layer._buf[8])
	pl[tip_id * 12 + 6] = keep[6]
	layer.write(0, Vector2.ZERO, 0.0, 0.0, -1, 0.0)
	_check("3b3 清空实例同时复位格号缓存（再写同格号时颜色跟着新格原点重写）",
		int(layer._tile_of[0]) == -1 and absf(col_new - (float(keep[6]) + 0.125)) < 1e-6,
		"tile_of=%d col=%.4f" % [int(layer._tile_of[0]), col_new])
	# 5 个窗：固定 window_left（进度 0.1 / 0.5 / 0.9）+ 质变位
	var slashes: Array = []
	slashes.append(w._ensure_slash_instance())
	slashes[0].bake_register(230.0)
	await _wait(8)
	var lefts := [OrbitWeapon.SLASH_WINDOW * 0.9, OrbitWeapon.SLASH_WINDOW * 0.5,
		OrbitWeapon.SLASH_WINDOW * 0.1, OrbitWeapon.SLASH_WINDOW * 0.5, OrbitWeapon.SLASH_WINDOW * 0.9]
	var centers := [Vector2(120.0, 300.0), Vector2(200.0, 400.0), Vector2(300.0, 500.0),
		Vector2(-150.0, 250.0), Vector2(60.0, -80.0)]
	for i in range(1, 5):
		slashes.append(w._ensure_slash_instance())
	var fallback0 := int(MeleeBake.stats().fallback_hits)
	for i in range(5):
		var s: ArcSlash = slashes[i]
		s.open_window(0.3 * float(i), centers[i], 230.0)
		var vis := s.visible
		s.window_left = lefts[i] + DT
		s.tick(DT, centers[i])
		if i == 0:
			_check("3c 键就绪时开窗：节点隐藏、走烘焙、不计回落", (not vis) and s._baked_on
				and int(MeleeBake.stats().fallback_hits) == fallback0, "visible=%s" % str(vis))
	var pose_bad := 0
	var active := 0
	for i in range(5):
		var s: ArcSlash = slashes[i]
		var tiles: PackedInt32Array = s._baked_set.tiles
		var pl2 := MeleeBake.place()
		for part in range(ArcSlash.PART_COUNT):
			var ii := (s._inst_slot * ArcSlash.PART_COUNT + part) * 12
			var drawn := part == ArcSlash.PART_BODY or part == ArcSlash.PART_TIP \
				or (part < 2 and part < s.wp_trail_drawn) \
				or (part >= 2 and part - 2 < s.wp_lead_drawn)
			if not drawn:
				if _inst_active(layer._buf, ii / 12):
					pose_bad += 1
				continue
			active += 1
			var ang := s.wp_sweep
			var size := s.wp_bscale
			if part < 4:
				ang = s.wp_rot[part]
			elif part == ArcSlash.PART_TIP:
				ang = s.wp_sweep - deg_to_rad(ArcSlash.TIP_ARC_DEG) * 0.5 - ArcSlash.TIP_PAINT_ROT
				size = s.slash_radius
			var t := int(tiles[part]) * 12
			var tr := pl2[t + 2] * size
			var bx := pl2[t] * tr
			var by := pl2[t + 1] * tr
			var c2 := cos(ang)
			var s2 := sin(ang)
			var sx := pl2[t + 4] * pl2[t + 3] * size
			var sy := pl2[t + 5] * pl2[t + 3] * size
			var got := [c2 * sx, -s2 * sy, s.position.x + bx * c2 - by * s2, s2 * sx, c2 * sy,
				s.position.y + bx * s2 + by * c2, 1.0]
			var want := [layer._buf[ii], layer._buf[ii + 1], layer._buf[ii + 3],
				layer._buf[ii + 4], layer._buf[ii + 5], layer._buf[ii + 7], layer._buf[ii + 11]]
			for j in range(7):
				if absf(float(got[j]) - float(want[j])) > 1e-3:
					pose_bad += 1
	var want_active := 0
	for s: ArcSlash in slashes:
		want_active += s.wp_trail_drawn + s.wp_lead_drawn + 2
	_check("3d 5 个窗实例数 = 画出的部件数（%d），变换对照 window_pose < 1e-3" % active,
		active == want_active and pose_bad == 0, "active=%d want=%d bad=%d" % [active, want_active, pose_bad])
	# 绝对几何（受控摆放值；桩供料不带真盒）：刀体格 = 盒心 (10,-4)、每 p_size 单位 0.5 画笔 px、
	# 每 texel 0.4 画笔 px、格 256×128 → origin = 窗中心 + R·盒心×(项2×p_size)，轴长 = 格×项3×p_size
	var g_s: ArcSlash = slashes[1]
	var g_body: int = int(g_s._baked_set.tiles[ArcSlash.PART_BODY])
	var g_bn = MeleeBake._bake                    # place 是成员数组：经节点写入（取回值是写时拷贝）
	var g_o: int = g_body * 12
	var g_keep: PackedFloat32Array = g_bn.place.slice(g_o, g_o + 6)
	g_bn.place[g_o] = 10.0
	g_bn.place[g_o + 1] = -4.0
	g_bn.place[g_o + 2] = 0.5
	g_bn.place[g_o + 3] = 0.4
	g_bn.place[g_o + 4] = 256.0
	g_bn.place[g_o + 5] = 128.0
	g_s._pose_write()
	var g_i: int = (g_s._inst_slot * ArcSlash.PART_COUNT + ArcSlash.PART_BODY) * 12
	var g_c := cos(g_s.wp_sweep)
	var g_sn := sin(g_s.wp_sweep)
	var g_ox := 10.0 * 0.5 * g_s.wp_bscale
	var g_oy := -4.0 * 0.5 * g_s.wp_bscale
	var g_got := [layer._buf[g_i], layer._buf[g_i + 1], layer._buf[g_i + 4], layer._buf[g_i + 5],
		layer._buf[g_i + 3], layer._buf[g_i + 7]]
	var g_want := [g_c * 256.0 * 0.4 * g_s.wp_bscale, -g_sn * 128.0 * 0.4 * g_s.wp_bscale,
		g_sn * 256.0 * 0.4 * g_s.wp_bscale, g_c * 128.0 * 0.4 * g_s.wp_bscale,
		g_s.position.x + g_ox * g_c - g_oy * g_sn, g_s.position.y + g_ox * g_sn + g_oy * g_c]
	var g_max := 0.0
	for g_j in range(6):
		g_max = maxf(g_max, absf(float(g_got[g_j]) - float(g_want[g_j])))
	for g_j in range(6):
		g_bn.place[g_o + g_j] = g_keep[g_j]
	g_s._pose_write()
	_check("3d3 绝对几何（受控摆放值）：origin = 窗中心 + R·盒心×(项2×p_size)、轴长 = 格×项3×p_size",
		g_max < 1e-3, "max=%f" % g_max)
	# 3d4：残影刀把数随挥砍进度减少时，没写到的槽要清（否则残影冻在原位到窗末）
	var g_rev := g_s.sweep_reverse
	g_s.sweep_reverse = false
	g_s.window_left = OrbitWeapon.SLASH_WINDOW * 0.5 + DT
	g_s.tick(DT, centers[1])
	var lead_pre := 0
	for part in range(ArcSlash.PART_LEAD0, ArcSlash.PART_BODY):
		if _inst_active(layer._buf, g_s._inst_slot * ArcSlash.PART_COUNT + part):
			lead_pre += 1
	g_s.window_left = OrbitWeapon.SLASH_WINDOW * 0.1 + DT
	g_s.tick(DT, centers[1])
	var lead_post := 0
	for part in range(ArcSlash.PART_LEAD0, ArcSlash.PART_BODY):
		if _inst_active(layer._buf, g_s._inst_slot * ArcSlash.PART_COUNT + part):
			lead_post += 1
	var body_on := _inst_active(layer._buf, g_s._inst_slot * ArcSlash.PART_COUNT + ArcSlash.PART_BODY)
	_check("3d4 前导残影随进度消失（进度 0.5 两把 → 0.9 清空，本体刀照画）", lead_pre == 2
		and lead_post == 0 and body_on and g_s.wp_lead_drawn == 0,
		"前导 %d → %d 本体 %s 把数 %d" % [lead_pre, lead_post, str(body_on), g_s.wp_lead_drawn])
	# 3d5：降载档位 3 不画残影刀（即时与烘焙同一处门：window_pose）
	g_s.window_left = OrbitWeapon.SLASH_WINDOW * 0.5 + DT
	g_s.tick(DT, centers[1])
	var ghost_pre := 0
	for part in range(ArcSlash.PART_BODY):
		if _inst_active(layer._buf, g_s._inst_slot * ArcSlash.PART_COUNT + part):
			ghost_pre += 1
	var tier_saved := PerfGovernor.load_tier_override
	var boost_saved := PerfGovernor.boost_override
	PerfGovernor.boost_override = 1             # 档位读口只在保帧模式下生效
	PerfGovernor.load_tier_override = 3
	g_s.tick(DT, centers[1])
	var ghost_left := 0
	for part in range(ArcSlash.PART_BODY):
		if _inst_active(layer._buf, g_s._inst_slot * ArcSlash.PART_COUNT + part):
			ghost_left += 1
	var no_ghost := ghost_pre == 4 and g_s.wp_trail_drawn == 0 and g_s.wp_lead_drawn == 0 \
		and ghost_left == 0 \
		and _inst_active(layer._buf, g_s._inst_slot * ArcSlash.PART_COUNT + ArcSlash.PART_BODY)
	PerfGovernor.load_tier_override = tier_saved
	PerfGovernor.boost_override = boost_saved
	_check("3d5 降载档位 3：残影刀把数 0、四个残影槽清空、本体刀照画", no_ghost,
		"档位 0 残影槽 %d → 档位 3 拖尾 %d 前导 %d 残留槽 %d" % [ghost_pre, g_s.wp_trail_drawn,
		g_s.wp_lead_drawn, ghost_left])
	g_s.sweep_reverse = g_rev
	g_s.window_left = lefts[1] + DT
	g_s.tick(DT, centers[1])
	# 新半径（刀尖键未登记）：开窗沿用旧集合，不回落；键就绪后换到新集合
	var fb_stale := int(MeleeBake.stats().fallback_hits)
	slashes[0].open_window(0.3, centers[0], 260.0)
	var new_tip: String = ArcSlash._tip_key(260.0)                 # 260 与已登记半径既不同缩放档也不同刀尖档
	var stale_ok: bool = slashes[0]._baked_on and slashes[0]._baked_set.key.find(new_tip) < 0
	await _wait(6)
	slashes[0].open_window(0.3, centers[0], 260.0)
	_check("3d2 新键未就绪时沿用旧集合（不计回落），就绪后换到新集合",
		stale_ok and int(MeleeBake.stats().fallback_hits) == fb_stale
		and slashes[0]._baked_set.key.find(new_tip) >= 0,
		"stale=%s key=%s" % [str(stale_ok), str(slashes[0]._baked_set.key)])
	for i in range(5):
		var s: ArcSlash = slashes[i]
		s.open_window(0.3 * float(i), centers[i], 230.0)
	await _wait(3)
	var dc0 := ArcSlash.draw_calls
	for step in range(60):
		for i in range(5):
			var s: ArcSlash = slashes[i]
			s.window_left = lefts[i] + DT
			s.tick(DT, centers[i])
		if step % 10 == 0:
			await _wait(1)
	await _wait(2)
	_check("3e 键就绪时 60 步内 ArcSlash.draw_calls 增量 = 0", ArcSlash.draw_calls - dc0 == 0,
		"增量=%d" % (ArcSlash.draw_calls - dc0))
	var cp0: Dictionary = MeleeLayer.commands_per_step()
	_check("3f 开窗 5：commands_per_step 弧斩部分 = 宿主数（1）、回落 0、合计 1",
		int(cp0.arc) == 1 and int(cp0.fallback) == 0 and int(cp0.total) == 1, str(cp0))
	var arc_ok := true
	var arc_read := []
	for target in [5, 15, 40, 60]:
		var open := 0
		for i in range(5):
			var s: ArcSlash = slashes[i]
			while s._child_slashes.size() + 1 < ceili(float(target) / 5.0) and open < target:
				s._open_child_slash(centers[i] + Vector2(20.0 * open, 0.0), 0.1 * float(open), 0.5,
					open % 2 == 1)
				open += 1
		for i in range(5):
			var s: ArcSlash = slashes[i]
			s.window_left = lefts[i] + DT
			s.tick(DT, centers[i])
		var cp: Dictionary = MeleeLayer.commands_per_step()
		var open_now := 0
		for s: ArcSlash in slashes:
			open_now += 1 + s._child_slashes.size()
		arc_read.append("%d窗:%d/%d" % [open_now, int(cp.arc), int(cp.fallback)])
		if open_now != target or int(cp.arc) != 1 or int(cp.fallback) != 0:
			arc_ok = false
		await _wait(1)
	_check("3g 开窗 5/15/40/60 四档：弧斩部分恒为宿主数 1、回落恒 0", arc_ok, str(arc_read))
	var it0 := MeleeLayer.per_frame_loop_iters
	for step in range(60):
		for i in range(5):
			var s: ArcSlash = slashes[i]
			s.window_left = lefts[i] + DT
			s.tick(DT, centers[i])
			for child in s._child_slashes:
				child.window_left = 0.2
				child.tick(DT, centers[i])
		await tree.process_frame
	_check("3h 60 个窗驱动 1 秒后 per_frame_loop_iters == 0",
		MeleeLayer.per_frame_loop_iters == 0 and it0 == 0)
	_check("3i 子斩槽零溢出", ArcSlash.child_slot_pool_stats().overflow_created == 0,
		str(ArcSlash.child_slot_pool_stats()))
	for i in range(5):
		var s: ArcSlash = slashes[i]
		s.window_left = DT * 0.5
		for child in s._child_slashes:
			child.window_left = DT * 0.5
		s.tick(DT, centers[i])
	var still := 0
	for i in range(layer._count):
		if _inst_active(layer._buf, i):
			still += 1
	_check("3j 全部窗（含 55 道子斩窗）关闭后实例全部清空", still == 0, "余 %d 个" % still)
	# 强关 / 失败回落
	MeleeBake.bake_override = 0
	var fb1 := int(MeleeBake.stats().fallback_hits)
	for i in range(5):
		var s: ArcSlash = slashes[i]
		s.open_window(0.3 * float(i), centers[i], 230.0)
		s.window_left = 0.2
		s.tick(DT, centers[i])
	var d_off := ArcSlash.draw_calls
	await _wait(3)
	_check("3k bake_override=0 → 走即时绘制（节点可见、重绘计数增长、不计回落）",
		slashes[0].visible and not slashes[0]._baked_on and ArcSlash.draw_calls > d_off
		and int(MeleeBake.stats().fallback_hits) == fb1,
		"visible=%s draw+%d" % [str(slashes[0].visible), ArcSlash.draw_calls - d_off])
	MeleeBake.bake_override = 1
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	_prov.all_bad = true
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	var w2 := _make_w9(false)
	var s2: ArcSlash = w2._ensure_slash_instance()
	s2.open_window(0.2, Vector2(80.0, 80.0), 150.0)
	s2.window_left = 0.2
	s2.tick(DT, Vector2(80.0, 80.0))
	var d_fail := ArcSlash.draw_calls
	await _wait(6)
	for step in range(60):
		s2.window_left = 0.2
		s2.tick(DT, Vector2(80.0, 80.0))
		if step % 10 == 0:
			await _wait(1)
	await _wait(2)
	_check("3l 键失败 → 回落即时绘制（节点可见、draw_calls 增量 > 0、failed > 0、fallback_hits > 0）",
		s2.visible and not s2._baked_on and ArcSlash.draw_calls > d_fail
		and int(MeleeBake.stats().failed) > 0 and int(MeleeBake.stats().fallback_hits) > 0,
		str(MeleeBake.stats()))
	await _free_weapons()


# ── P4 力场接入（A-T5） ────────────────────────────────────────────
func _make_field(p_host: Node, p_params: Dictionary) -> OrbitField:
	var f := OrbitField.new()
	p_host.add_child(f)
	f.weapon = p_host
	f.spawn(p_params)
	return f


func _p4_field() -> void:
	print("── P4 力场接入 ──")
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	var w := _make_w9(true)
	await _wait(6)
	var fields: Array = []
	var read := []
	var ok := true
	for orbs in [2, 6, 10]:
		var f := _make_field(w, {"orbs": orbs, "orbit_radius": 120.0, "orb_radius": 20.0,
			"style": "wolf", "angular_speed": 240.0, "leash_radius": 0.0})
		fields.append(f)
		for i in range(8):
			f.tick(DT, Vector2.ZERO)
		await _wait(6)
		for i in range(8):
			f.tick(DT, Vector2.ZERO)
		var cp: Dictionary = MeleeLayer.commands_per_step()
		read.append("%d场/%d刀:%d+%d/%d" % [fields.size(), orbs, int(cp.field), int(cp.label),
			int(cp.fallback)])
		if int(cp.field) != fields.size() or int(cp.label) != fields.size() \
				or int(cp.fallback) != 0:
			ok = false
	_check("4a 力场数 1/2/3、刀数 2/6/10：力场部分 = 力场数、标签 = 力场数、回落 0", ok, str(read))
	var baked_n := 0
	for f: OrbitField in fields:
		if f._baked_on:
			baked_n += 1
	_check("4a2 力场走烘焙路径（_baked_on）", baked_n == fields.size(), "%d/%d" % [baked_n, fields.size()])
	var fd0 := OrbitField.draw_calls
	for step in range(60):
		for f: OrbitField in fields:
			f.tick(DT, Vector2.ZERO)
		await tree.process_frame
	var fd := OrbitField.draw_calls - fd0
	_check("4b 键就绪时 60 步内 OrbitField.draw_calls 增量 ≤ 标签刷新次数 × 力场数（+%d）" % fd,
		fd <= fields.size() * 3, "+%d" % fd)
	# 蓄能敌 0-30：蓄力点写实例，力场部分不随敌数增长
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0)
	var targets: Array[Node2D] = []
	for i in range(30):
		var t := StubTarget.new()
		t.uid = 9000 + i
		t.position = Vector2(32.0 * float(i % 6) - 80.0, 32.0 * float(i / 6) - 64.0)
		tree.root.add_child(t)
		OrbitField.set_charge(t, 3)
		targets.append(t)
	grid.rebuild(targets)
	w.enemy_grid = grid
	var f0: OrbitField = fields[0]
	f0._baked_charge_refresh()
	var dots := 0
	for i in range(OrbitField.FL_DOT, OrbitField.FL_COUNT):
		if _inst_active(f0._layer._buf, i):
			dots += 1
	var cp2: Dictionary = MeleeLayer.commands_per_step()
	_check("4c 蓄能敌 30：蓄力点实例 = 30，力场部分不变（%d+%d）" % [int(cp2.field), int(cp2.label)],
		dots == 30 and int(cp2.field) == fields.size(), "dots=%d cp=%s" % [dots, str(cp2)])
	w.enemy_grid = null
	for t in targets:
		t.queue_free()
	var pre_active := 0
	for f: OrbitField in fields:
		for i in range(OrbitField.FL_COUNT):
			if _inst_active(f._layer._buf, i):
				pre_active += 1
	_check("4d0 关烘焙前宿主绘制节点上有实例", pre_active > 0, "实例 %d" % pre_active)
	OrbitField.field_bake_override = 0
	var fd_off := OrbitField.draw_calls
	for step in range(30):
		for f: OrbitField in fields:
			f.tick(DT, Vector2.ZERO)
		await tree.process_frame
	var off_ok := true
	var off_read := []
	for f: OrbitField in fields:
		off_read.append("%s/%s/%s" % [str(f._baked_on), str(f.visible), str(f.is_visible_in_tree())])
		if f._baked_on:
			off_ok = false
	_check("4d field_bake_override=0 → 力场整体回即时绘制（重绘计数增长、_baked_on 假）",
		off_ok and OrbitField.draw_calls > fd_off, "+%d %s" % [OrbitField.draw_calls - fd_off,
		str(off_read)])
	# 4e：离开烘焙路径须清宿主绘制节点上的实例并隐藏节点（否则最后一拍姿态冻在屏上与即时绘制叠画）
	var stale := 0
	for f: OrbitField in fields:
		if f._layer.visible:
			stale += 1
		for i in range(OrbitField.FL_COUNT):
			if _inst_active(f._layer._buf, i):
				stale += 1
	_check("4e 回即时绘制后：宿主绘制节点隐藏、全部实例清空", stale == 0, "残留 %d" % stale)
	OrbitField.field_bake_override = -1
	for step in range(12):
		for f: OrbitField in fields:
			f.tick(DT, Vector2.ZERO)
		await tree.process_frame
	var back_ok := true
	var back_read := []
	for f: OrbitField in fields:
		var dashes := 0
		for q in range(4):
			if _inst_active(f._layer._buf, OrbitField.FL_DASH + q):
				dashes += 1
		back_read.append("%s/%s/虚线%d" % [str(f._baked_on), str(f._layer.visible), dashes])
		if not f._baked_on or not f._layer.visible or dashes != 4:
			back_ok = false
	_check("4e2 重回烘焙路径：节点恢复显示、虚线象限重写", back_ok, str(back_read))
	# 4f：狼形态换剑——残影、白闪不归剑形态画，须随形态清掉（刀体照写）
	var fs: OrbitField = fields[0]
	while fs._orb_punch.size() < fs.orbs:
		fs._orb_punch.append(0.0)
	fs._orb_punch[0] = 1.0
	fs._pose_write()
	var pre_ghost := _inst_active(fs._layer._buf, OrbitField.FL_GHOST)
	var pre_flash := _inst_active(fs._layer._buf, OrbitField.FL_FLASH)
	fs.style = &"sword"
	fs._bake_rebind()
	fs._pose_write()
	var left := 0
	var knives := 0
	for i in range(OrbitField.VISUAL_ENTITY_KNIVES):
		if _inst_active(fs._layer._buf, OrbitField.FL_GHOST + i) \
				or _inst_active(fs._layer._buf, OrbitField.FL_FLASH + i):
			left += 1
		if _inst_active(fs._layer._buf, OrbitField.FL_KNIFE + i):
			knives += 1
	_check("4f 狼形态换剑后残影、白闪清空、刀体照写", pre_flash and left == 0
		and knives == mini(fs.orbs, OrbitField.VISUAL_ENTITY_KNIVES),
		"换前 残影=%s 白闪=%s｜换后 残留 %d 刀体 %d/%d" % [str(pre_ghost), str(pre_flash), left,
		knives, fs.orbs])
	# 4h：降载档位 3 力场不画拖尾弧（烘焙实例清空；即时绘制折算同步）
	var tier_saved := PerfGovernor.load_tier_override
	var boost_saved := PerfGovernor.boost_override
	var trail_pre := _inst_active(fs._layer._buf, OrbitField.FL_TRAIL)
	var ic_pre := fs.immediate_command_count()
	PerfGovernor.boost_override = 1
	PerfGovernor.load_tier_override = 3
	fs._pose_write()
	var trail_post := _inst_active(fs._layer._buf, OrbitField.FL_TRAIL)
	var ic_post := fs.immediate_command_count()
	PerfGovernor.load_tier_override = tier_saved
	PerfGovernor.boost_override = boost_saved
	fs._pose_write()
	_check("4h 降载档位 3：力场拖尾弧实例清空、即时折算少拖尾弧", trail_pre and not trail_post
		and ic_post < ic_pre, "拖尾 %s → %s 折算 %d → %d" % [str(trail_pre), str(trail_post),
		ic_pre, ic_post])
	# 4g：画笔按登记时刻的参数出图（登记后宿主重铺，不改已登记的格）
	var fp := OrbitField.FieldPainter.new()
	fp.part = OrbitField.FP_RING
	fp.take(fs)
	var r_reg := fs.orbit_radius
	fs.orbit_radius = r_reg + 40.0
	var host := Node2D.new()
	tree.root.add_child(host)
	var info: Dictionary = fp.paint(host)
	var pn: OrbitField = info.node
	var pbox: Rect2 = info.box
	_check("4g 画笔取登记时刻的参数（登记后宿主改半径不影响）", pn.orbit_radius == r_reg
		and absf(pbox.size.x - (1.1 * r_reg + 4.0)) < 0.01,
		"画笔半径 %.1f（登记 %.1f）盒宽 %.1f（应 %.1f）" % [pn.orbit_radius, r_reg, pbox.size.x,
		1.1 * r_reg + 4.0])
	fs.orbit_radius = r_reg
	host.free()
	# 4i：在用的图集格集合失效（图集搬移把在用格丢了）——下一拍要么换集合、要么回落即时绘制，
	# 实例不指着失效集合的格；键就绪后 15Hz 节拍重新绑上
	var set_dead = fs._baked_set
	set_dead.alive = false
	MeleeBake._node().packs.erase(set_dead.key)
	fs._pose_write()
	var imm_ok: bool = not fs._baked_on and not fs._layer.visible
	var live_ok: bool = fs._baked_on and fs._baked_set != null \
		and fs._baked_set != set_dead and fs._baked_set.alive
	var dead_ref := 0
	for i in range(OrbitField.FL_COUNT):
		if _inst_active(fs._layer._buf, i) and set_dead.tiles.has(int(fs._layer._tile_of[i])):
			dead_ref += 1
	_check("4i 在用集合失效：下一拍换集合或回落即时绘制，实例不指着失效集合的格",
		(imm_ok or live_ok) and dead_ref == 0,
		"回落=%s 换集合=%s 指着失效格的实例 %d" % [str(imm_ok), str(live_ok), dead_ref])
	for step in range(60):
		for f: OrbitField in fields:
			f.tick(DT, Vector2.ZERO)
		await tree.process_frame
	var back2: bool = fs._baked_on and fs._baked_set != null \
		and fs._baked_set != set_dead and fs._baked_set.alive
	_check("4i2 键就绪后 15Hz 节拍重新绑上新集合", back2, "烘焙=%s" % str(fs._baked_on))
	# 4j：出树再入树（_ready 不重跑）——出树按「未烘焙」收尾，入树后 15Hz 节拍重新绑上
	var parent: Node = fs.get_parent()
	parent.remove_child(fs)
	var out_stale := 0
	if fs._baked_on or fs._layer.visible:
		out_stale += 1
	for i in range(OrbitField.FL_COUNT):
		if _inst_active(fs._layer._buf, i):
			out_stale += 1
	parent.add_child(fs)
	for step in range(12):
		for f: OrbitField in fields:
			f.tick(DT, Vector2.ZERO)
		await tree.process_frame
	var re_ok: bool = fs._baked_on and fs._layer.visible and fs._baked_set != null \
		and fs._baked_set.alive
	_check("4j 出树再入树：出树时实例清空、节点隐藏；入树后重新绑上集合", out_stale == 0 and re_ok,
		"出树残留 %d｜入树后 烘焙=%s 节点显示=%s" % [out_stale, str(fs._baked_on), str(fs._layer.visible)])
	OrbitField.field_bake_override = -1
	await _free_weapons()


# ── P5 每宿主分池（A-T6） ──────────────────────────────────────────
func _p5_slots() -> void:
	print("── P5 每宿主分池 ──")
	GameConfig.mobile_override = 0
	var desktop_cap := ArcSlash.child_slot_max()
	GameConfig.mobile_override = 1
	_check("5a 桌面槽池上限仍为 16、手机上限 96", desktop_cap == ArcSlash.CHILD_SLOT_MAX
		and desktop_cap == 16 and ArcSlash.child_slot_max() == 96, "桌面=%d 手机=%d" % [desktop_cap,
		ArcSlash.child_slot_max()])
	_check("5a2 手机宿主分池自动开", ArcSlash.host_pool_on() and ArcSlash.host_pool_override == -1, "")
	var w := _make_w9(true)
	var s: ArcSlash = w._ensure_slash_instance()
	s.bake_register(s.slash_radius)
	var entered := [0]
	w.child_entered_tree.connect(func(_c: Node) -> void: entered[0] += 1)
	for it in range(3):                          # 预热：建够槽
		for k in range(6):
			s._open_child_slash(Vector2(10.0 * k, 0.0), 0.1 * k, 0.5)
		for step in range(30):
			s.tick(DT, Vector2.ZERO)
	_check("5a3 预热后子斩槽数 ≤ 上限且零溢出", w._child_made <= 96
		and ArcSlash.child_slot_pool_stats().overflow_created == 0, "made=%d" % w._child_made)
	entered[0] = 0
	var slots0 := w._child_made
	for it in range(100):
		for k in range(6):
			s._open_child_slash(Vector2(10.0 * k, 0.0), 0.1 * k, 0.5)
		for step in range(30):
			s.tick(DT, Vector2.ZERO)
	_check("5b 同一宿主连续开关窗 100 次：child_entered_tree 增量 = 0、零溢出、槽数不增",
		entered[0] == 0 and ArcSlash.child_slot_pool_stats().overflow_created == 0
		and w._child_made == slots0, "entered=%d made=%d→%d" % [entered[0], slots0, w._child_made])
	var slot_ok := not w._child_free.is_empty()
	for c in w._child_free:
		if c.slot_index < 0 or c.slot_index >= 96 \
				or c._inst_slot != OrbitWeapon.BAKE_BODY_SLOTS + c.slot_index:
			slot_ok = false
	_check("5b2 槽号 = 宿主内 0..上限-1，实例槽号 = 本体槽数 + 槽号", slot_ok, "")
	var over0: int = ArcSlash.child_slot_pool_stats().overflow_created
	for k in range(96):
		s._open_child_slash(Vector2.ZERO, 0.05 * k, 0.5)
	s._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	_check("5c 并发 96 道仍零溢出，第 97 道走溢出臂并计 overflow_created",
		ArcSlash.child_slot_pool_stats().overflow_created == over0 + 1 and w._child_made == 96,
		str(ArcSlash.child_slot_pool_stats()))
	for step in range(30):
		s.tick(DT, Vector2.ZERO)
	ArcSlash.child_slot_pool_enabled = false
	entered[0] = 0
	for k in range(4):
		s._open_child_slash(Vector2.ZERO, 0.1 * k, 0.5)
	_check("5d child_slot_pool_enabled=false → 旧 new + add_child 路径（4 道全部入树）",
		entered[0] == 4, "entered=%d" % entered[0])
	for step in range(30):
		s.tick(DT, Vector2.ZERO)
	ArcSlash.child_slot_pool_enabled = true
	GameConfig.mobile_override = 0
	var w2 := _make_w9(false)
	var s2: ArcSlash = w2._ensure_slash_instance()
	for k in range(20):
		s2._open_child_slash(Vector2.ZERO, 0.1 * k, 0.5)
	_check("5e 桌面走静态池：在池数 ≤ 16、宿主分池不建槽", ArcSlash._child_slot_active <= 16
		and w2._child_made == 0, "active=%d" % ArcSlash._child_slot_active)
	for step in range(30):
		s2.tick(DT, Vector2.ZERO)                # 子斩窗关闭回静态池，腾出在池数
	GameConfig.mobile_override = 1
	ArcSlash.host_pool_override = 0
	var w3 := _make_w9(false)
	var s3: ArcSlash = w3._ensure_slash_instance()
	var act0 := ArcSlash._child_slot_active
	s3._open_child_slash(Vector2.ZERO, 0.0, 0.5)
	_check("5f host_pool_override=0（手机）→ 回静态池", w3._child_made == 0
		and ArcSlash._child_slot_active == act0 + 1 and ArcSlash._child_slots.size() > 0, "made=%d" % w3._child_made)
	ArcSlash.host_pool_override = -1
	await _free_weapons()


# ── P6 空弹场早退（A-T9 消弹侧） ─────────────────────────────────────
func _p6_empty_bullets() -> void:
	print("── P6 空弹场早退 ──")
	var w := _make_w9(false)
	var s: ArcSlash = w._ensure_slash_instance()
	var grid := StubBulletGrid.new()
	s.enemy_bullet_grid = grid
	s.open_window(0.0, Vector2.ZERO, s.slash_radius)
	s._nullify_enemy_bullets(Vector2.ZERO, 1.0)
	_check("6a 手机：空弹场不发弧查询", grid.calls == 0, "calls=%d" % grid.calls)
	ArcSlash.bullet_empty_early_out = false
	s._nullify_enemy_bullets(Vector2.ZERO, 1.0)
	_check("6b bullet_empty_early_out=false → 照旧发查询", grid.calls == 1, "calls=%d" % grid.calls)
	ArcSlash.bullet_empty_early_out = true
	GameConfig.mobile_override = 0
	s._nullify_enemy_bullets(Vector2.ZERO, 1.0)
	_check("6c 桌面不进新代码：空弹场照旧发查询", grid.calls == 2, "calls=%d" % grid.calls)
	GameConfig.mobile_override = 1
	var f := _make_field(w, {"orbs": 2, "orbit_radius": 120.0, "orb_radius": 20.0,
		"style": "wolf", "angular_speed": 240.0, "leash_radius": 0.0})
	f.enemy_bullet_grid = grid
	f._block_left = OrbitField.BULLET_BLOCK_CAP_PER_TICK
	f._block_bullets_near(Vector2.ZERO)
	_check("6d 手机：力场刀位挡弹空弹场不发圆查询", grid.calls == 2, "calls=%d" % grid.calls)
	ArcSlash.bullet_empty_early_out = false
	f._block_bullets_near(Vector2.ZERO)
	var off_calls: int = grid.calls
	_check("6e 开关关：力场刀位挡弹照旧发查询（非空弹场语义不变）", off_calls == 3, "calls=%d" % off_calls)


func _cleanup() -> void:
	MeleeBake.bake_override = -1
	MeleeBake.in_battle_first_bake = true
	MeleeBake.battle_bake_frames = MeleeBake.BATTLE_BATCH_FRAMES
	MeleeBake.upload_gap_msec = MeleeBake.UPLOAD_GAP_MSEC
	MeleeBake.bake_provider_override = Callable()
	MeleeBake.state_provider_override = Callable()
	GameConfig.mobile_override = int(_saved.mobile)
	OrbitField.field_bake_override = int(_saved.field)
	ArcSlash.child_slot_pool_enabled = bool(_saved.pool)
	ArcSlash.host_pool_override = int(_saved.host)
	ArcSlash.child_slot_max_override = int(_saved.cap)
	ArcSlash.bullet_empty_early_out = bool(_saved.empty)
	OrbitField.reset_detonate_gates()
	for w: Node in _weapons:
		if is_instance_valid(w):
			w.queue_free()
	_weapons.clear()
	await _wait(2)
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0
	MeleeBake.reset_for_tests()
	PerfGovernor.set_process(true)
