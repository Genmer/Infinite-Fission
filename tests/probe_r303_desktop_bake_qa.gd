# tests/probe_r303_desktop_bake_qa.gd — R303 电脑自动档窗口模式独立探针（probe_ 前缀：不进电池）。
# 与 tests/probe_r303_desktop_bake.gd 互补，覆盖编码者探针未覆盖的场景：
#   W1 窗口模式谓词（含「保帧关 + 强开烘焙不改池口径」锚点）；
#   W2 晚建宿主绘制节点（保帧关建宿主开窗 → 开保帧 → 节点此刻才建、容量 672、槽号在容量内）；
#   W3 OrbitWeapon.setup() 重铺（分池清空、池槽释放、槽号重编、旧实例不残留——残留即报 FAIL）；
#   W4 池满溢出（child_slot_max_override 钳 4：溢出件 _inst_slot -1 走即时绘制）；
#   W5 孙代（gen2）槽号 / 实例 / 回收；
#   W6 保帧运行期 开 → 关 → 开（实例清空不残留）；
#   W7 保真：环绕力场 W8 电脑自动档下一帧「即时（强关）vs 烘焙（自动档）」（中心 ≤ 1px、色差 ≤ 12/255）。
# 输出图只落 tools/_r303/_qa_db/。特效质量档照探针存档实测值，不降档。
# 单文件：-s 直跑入口编译期看不到 autoload 与带 autoload 引用的类——工程类一律运行期 load，
# 全文动态类型。运行（APPDATA 必须指向探针目录）：
#   with_godot_lock.sh Godot.exe --path repo --rendering-method gl_compatibility \
#     --rendering-driver opengl3 --resolution 720x1280 --position -3000,-3000 \
#     --disable-vsync -s tests/probe_r303_desktop_bake_qa.gd
#   （工程默认渲染器去掉 --rendering-method / --rendering-driver 两参数）
extends SceneTree

const OUT_DIR := "E:/Code/Agent/Infinite-Fission/tools/_r303/_qa_db/"
const ROI_PAD := 44.0
const DT := 1.0 / 60.0
const BG := Color(0.05, 0.05, 0.08)
const MASK_T := 24                             # 包围盒掩码阈值（/255，相对底色）
const SOFT_T := 12                             # 色差统计区阈值
const CENTER_DEV_MAX := 1.0
const COLOR_DIFF_FIELD_MAX := 12.0

var _mb                                       # scripts/render/melee_bake.gd（运行期 load）
var _ow                                       # scripts/combat/weapon/melee/orbit_weapon.gd
var _as                                       # scripts/combat/weapon/melee/arc_slash.gd
var _of                                       # scripts/combat/weapon/melee/orbit_field.gd
var _ml                                       # scripts/render/melee_batch_layer.gd
var _pg                                       # PerfGovernor（autoload）
var _pass := 0
var _fail := 0


func _initialize() -> void:
	_run()


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s（%s）" % [p_name, p_detail])
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _capture() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = root.get_texture().get_image()
	img.convert(Image.FORMAT_RGBA8)
	return img


func _wait_keys(p_limit: int) -> bool:
	for i in range(p_limit):
		if _mb.stats().failed > 0:
			return false
		if _mb.pending() == 0:
			return true
		await process_frame
	return false


func _boost(p_on: bool) -> void:
	# 即时绘制臂 / 烘焙臂靠保帧开关切换（烘焙注入口全程 -1 自动档）
	_pg.set("boost_override", 1 if p_on else 0)


func _expire(p_s, p_center: Vector2) -> void:
	# 本体窗、子斩窗全部到期才停（少等一拍，状态会混进下一臂）
	for i in range(240):
		p_s.tick(DT, p_center)
		if p_s.window_left <= 0.0 and p_s._echo_left < 0.0 and p_s._child_slashes.is_empty():
			break
	p_s.tick(DT, p_center)


func _hold(p_s, p_center: Vector2, p_steps: int) -> void:
	# 本体窗与子斩窗都钉在窗口中途推进 p_steps 拍
	for i in range(p_steps):
		p_s.window_left = _ow.SLASH_WINDOW * 0.5 + DT
		for c in p_s._child_slashes:
			c.window_left = _ow.SLASH_WINDOW * 0.5 + DT
		p_s.tick(DT, p_center)


func _pose_body(p_s, p_center: Vector2, p_radius: float, p_progress: float, p_facing: float) -> void:
	# 先关掉上一姿态的窗（烘焙窗关时清实例），再按冻结帧开窗
	p_s.window_left = DT * 0.5
	p_s.tick(DT, p_center)
	p_s.open_window(p_facing, p_center, p_radius)
	p_s.window_left = _ow.SLASH_WINDOW * (1.0 - p_progress) + DT
	p_s.tick(DT, p_center)


func _active(p_layer) -> int:
	# 宿主绘制节点上原点非零（在显示）的实例数
	var n := 0
	for i in range(int(p_layer._count)):
		if p_layer._buf[i * 12] != 0.0 or p_layer._buf[i * 12 + 1] != 0.0:
			n += 1
	return n


func _active_slots(p_layer) -> String:
	# 每槽（6 实例一组）在显示的实例数列表——残留定位用
	var out := PackedStringArray()
	var slots := int(p_layer._count) / 6
	for s in range(slots):
		var n := 0
		for k in range(6):
			var i := s * 6 + k
			if p_layer._buf[i * 12] != 0.0 or p_layer._buf[i * 12 + 1] != 0.0:
				n += 1
		if n > 0:
			out.append("%d:%d" % [s, n])
	return " ".join(out)


func _tile_used(p_layer) -> int:
	var n := 0
	for t in p_layer._tile_of:
		if int(t) != -1:
			n += 1
	return n


func _read4() -> String:
	return "自动档=%s 烘焙=%s 分池=%s 上限=%d" % [str(_mb.desktop_auto_on()), str(_mb.bake_on()),
		str(_as.host_pool_on()), int(_as.child_slot_max())]


# ── 截帧分析（probe_r301_bake_fidelity 同款） ─────────────────────
func _region(p_center: Vector2, p_radius: float, p_img: Image) -> Rect2i:
	var x0 := maxi(int(p_center.x - p_radius - ROI_PAD), 0)
	var y0 := maxi(int(p_center.y - p_radius - ROI_PAD), 0)
	var x1 := mini(int(p_center.x + p_radius + ROI_PAD), p_img.get_width() - 1)
	var y1 := mini(int(p_center.y + p_radius + ROI_PAD), p_img.get_height() - 1)
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)


func _diff(p_data: PackedByteArray, p_o: int) -> int:
	return maxi(absi(p_data[p_o] - BG.r8), maxi(absi(p_data[p_o + 1] - BG.g8),
		absi(p_data[p_o + 2] - BG.b8)))


func _bbox(p_img: Image, p_reg: Rect2i, p_t: int = MASK_T) -> Dictionary:
	var w := p_img.get_width()
	var data := p_img.get_data()
	var minx := p_reg.end.x
	var maxx := -1
	var miny := p_reg.end.y
	var maxy := -1
	var n := 0
	for y in range(p_reg.position.y, p_reg.end.y):
		var row := y * w
		for x in range(p_reg.position.x, p_reg.end.x):
			if _diff(data, (row + x) * 4) >= p_t:
				n += 1
				minx = mini(minx, x)
				maxx = maxi(maxx, x)
				miny = mini(miny, y)
				maxy = maxi(maxy, y)
	return {"n": n, "min": Vector2(minx, miny), "max": Vector2(maxx, maxy),
		"center": Vector2(float(minx + maxx + 1) * 0.5, float(miny + maxy + 1) * 0.5)}


func _color_diff(p_a: Image, p_b: Image, p_reg: Rect2i) -> Dictionary:
	var w := p_a.get_width()
	var da := p_a.get_data()
	var db := p_b.get_data()
	var sum := 0
	var n := 0
	var big := 0
	for y in range(p_reg.position.y, p_reg.end.y):
		var row := y * w
		for x in range(p_reg.position.x, p_reg.end.x):
			var o := (row + x) * 4
			if _diff(da, o) < SOFT_T and _diff(db, o) < SOFT_T:
				continue
			var d := maxi(absi(da[o] - db[o]), maxi(absi(da[o + 1] - db[o + 1]),
				absi(da[o + 2] - db[o + 2])))
			sum += d
			n += 1
			if d > 40:
				big += 1
	return {"mean": float(sum) / maxf(float(n), 1.0), "n": n, "big": big}


func _save_case(p_name: String, p_a: Image, p_b: Image, p_reg: Rect2i) -> void:
	# 三联图：即时 | 烘焙 | 色差 ×4
	var a := p_a.get_region(p_reg)
	var b := p_b.get_region(p_reg)
	var w := a.get_width()
	var h := a.get_height()
	var da := a.get_data()
	var db := b.get_data()
	var dd := PackedByteArray()
	dd.resize(w * h * 4)
	for i in range(w * h):
		var o := i * 4
		var v := mini(maxi(absi(da[o] - db[o]), maxi(absi(da[o + 1] - db[o + 1]),
			absi(da[o + 2] - db[o + 2]))) * 4, 255)
		dd[o] = v
		dd[o + 1] = v
		dd[o + 2] = v
		dd[o + 3] = 255
	var d := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, dd)
	var out := Image.create(w * 3 + 8, h, false, Image.FORMAT_RGBA8)
	out.fill(Color(0.6, 0.0, 0.0))
	out.blit_rect(a, Rect2i(0, 0, w, h), Vector2i(0, 0))
	out.blit_rect(b, Rect2i(0, 0, w, h), Vector2i(w + 4, 0))
	out.blit_rect(d, Rect2i(0, 0, w, h), Vector2i(w * 2 + 8, 0))
	out.save_png(OUT_DIR + "qa_fid_%s.png" % p_name)


func _compare(p_name: String, p_a: Image, p_b: Image, p_center: Vector2, p_radius: float,
		p_limit: float) -> void:
	var reg := _region(p_center, p_radius, p_a)
	var ba := _bbox(p_a, reg)
	var bb := _bbox(p_b, reg)
	var cd := _color_diff(p_a, p_b, reg)
	var dev: float = ba.center.distance_to(bb.center)
	_check("%s：绘制像素包围盒中心偏差 ≤ %dpx" % [p_name, int(CENTER_DEV_MAX)],
		ba.n > 200 and bb.n > 200 and dev <= CENTER_DEV_MAX,
		"即时 (%.1f, %.1f) n=%d | 烘焙 (%.1f, %.1f) n=%d | 偏差 %.2fpx"
			% [ba.center.x, ba.center.y, ba.n, bb.center.x, bb.center.y, bb.n, dev])
	_check("%s：平均色差 ≤ %.0f/255" % [p_name, p_limit], cd.mean <= p_limit,
		"均 %.2f（并集区 %d px，>40 的 %d px）" % [cd.mean, cd.n, cd.big])
	_save_case(p_name, p_a, p_b, reg)


func _dump_bake(p_n: int) -> void:
	var bake: Node = root.get_node_or_null("MeleeBake")
	if bake == null:
		print("  调试：烘焙节点不在树上")
		return
	for i in range(mini(p_n, bake.vps.size())):
		var vp: SubViewport = bake.vps[i]
		var img: Image = vp.get_texture().get_image()
		var info := "null"
		if img != null:
			img.convert(Image.FORMAT_RGBA8)
			info = "%dx%d" % [img.get_width(), img.get_height()]
			img.save_png(OUT_DIR + "qa_dbg_vp%d.png" % i)
		print("  调试 vp%d size=%s mode=%d img=%s" % [i, str(vp.size),
			vp.render_target_update_mode, info])


func _run() -> void:
	for i in range(8):
		await process_frame
	_mb = load("res://scripts/render/melee_bake.gd")
	_ow = load("res://scripts/combat/weapon/melee/orbit_weapon.gd")
	_as = load("res://scripts/combat/weapon/melee/arc_slash.gd")
	_of = load("res://scripts/combat/weapon/melee/orbit_field.gd")
	_ml = load("res://scripts/render/melee_batch_layer.gd")
	var gc: Node = root.get_node_or_null("GameConfig")
	var meta: Node = root.get_node_or_null("Meta")
	_pg = root.get_node_or_null("PerfGovernor")
	var mobile0: int = int(gc.get("mobile_override"))
	var boost0: int = int(_pg.get("boost_override"))
	if _pg != null:
		_pg.set_process(false)
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	gc.set("mobile_override", 0)

	# 底色板挂在根下（不在 world 里——world 整体 modulate 时底色不能跟着变）
	var bgr := ColorRect.new()
	bgr.color = BG
	bgr.position = Vector2(-2000.0, -2000.0)
	bgr.size = Vector2(5000.0, 5000.0)
	bgr.z_index = -100
	root.add_child(bgr)
	var world := Node2D.new()
	root.add_child(world)
	var probe: Image = root.get_texture().get_image()
	var screen := Vector2(float(probe.get_width()), float(probe.get_height()))
	var center := screen * 0.5
	print("窗口帧缓冲 %dx%d" % [probe.get_width(), probe.get_height()])
	print("运行环境：DisplayServer=%s｜特效质量档 fx_quality=%d（探针存档实测值，不降档）"
		% [DisplayServer.get_name(), int(meta.call("settings", "fx_quality"))])

	# ── W1 窗口模式谓词 ──
	_boost(true)
	_mb.bake_override = -1
	_as.host_pool_override = -1
	_as.child_slot_max_override = -1
	_of.field_bake_override = -1
	_check("W1a 电脑 + 保帧开：电脑自动档成立、烘焙开、每宿主分池开、子斩槽上限 96",
		bool(_mb.desktop_auto_on()) and bool(_mb.bake_on()) and bool(_as.host_pool_on())
		and int(_as.child_slot_max()) == 96, _read4())
	_boost(false)
	_check("W1b 电脑 + 保帧关：四读口 = 假·假·假·16（即时绘制路径与改前同）",
		not bool(_mb.desktop_auto_on()) and not bool(_mb.bake_on())
		and not bool(_as.host_pool_on()) and int(_as.child_slot_max()) == 16, _read4())
	_mb.bake_override = 1
	_check("W1c 保帧关 + 强开烘焙（bake_override=1）：烘焙开但电脑自动档仍假、分池仍关、上限仍 16（注入口不改池口径）",
		bool(_mb.bake_on()) and not bool(_mb.desktop_auto_on())
		and not bool(_as.host_pool_on()) and int(_as.child_slot_max()) == 16, _read4())
	_mb.bake_override = -1

	# ── W2 晚建宿主绘制节点 ──
	var data = load("res://resources/weapons/W9_arc_slash.tres")
	var w = _ow.new()
	world.add_child(w)
	w.setup(data, null, {})
	var r_eff: float = w.effective_slash_radius()
	var s = w._ensure_slash_instance()
	s.open_window(0.4, center, r_eff)
	_hold(s, center, 3)
	await process_frame
	_check("W2a 保帧关建宿主并开窗：宿主绘制节点不建、_bake_hint 空、未登记任何烘焙键（待烘 0、已烘 0）",
		w.call("melee_layer") == null and w.get("_bake_hint") == null
		and int(_mb.pending()) == 0 and int(_mb.stats().baked) == 0,
		"layer=%s hint=%s 待烘 %d 已烘 %d" % [str(w.call("melee_layer") != null),
		str(w.get("_bake_hint") != null), int(_mb.pending()), int(_mb.stats().baked)])
	_expire(s, center)
	_boost(true)
	s.open_window(0.4, center, r_eff)
	s._open_child_slash(center + Vector2(40.0, 24.0), 0.9, 0.5)
	var layer = w.melee_layer()
	_check("W2b 开保帧后开窗：宿主绘制节点此刻才建、实例数 =（本体槽 16 + 子斩槽 96）× 部件 6 = 672",
		layer != null and int(layer._mm.instance_count) == 672,
		"实例数 %d" % (int(layer._mm.instance_count) if layer != null else -1))
	var ok: bool = await _wait_keys(600)
	var st: Dictionary = _mb.stats()
	_check("W2c 真烘焙：登记键全部就绪、零失败", ok and int(st.failed) == 0 and int(st.pending) == 0,
		str(st))
	if int(st.failed) > 0:
		_dump_bake(2)
	var fb := int(_mb.stats().fallback_hits)
	_expire(s, center)
	_pose_body(s, center, r_eff, 0.5, 0.4)
	s._open_child_slash(center + Vector2(40.0, 24.0), 0.9, 0.5)
	var c2 = s._child_slashes[0]
	_hold(s, center, 2)
	await process_frame
	var slot_ok: bool = int(s._inst_slot) >= 0 and int(s._inst_slot) < 16 \
		and int(c2._inst_slot) == 16 + int(c2.slot_index) and int(c2._inst_slot) < 112
	_check("W2d 键就绪后重开：本体窗与子斩窗走烘焙（_baked_on、节点隐藏）、槽号都在容量内、零新增回落",
		s._baked_on and not s.visible and c2._baked_on and not c2.visible and slot_ok
		and int(_mb.stats().fallback_hits) == fb,
		"本体 槽%d 烘焙=%s｜子斩 槽%d 烘焙=%s｜回落 +%d" % [int(s._inst_slot), str(s._baked_on),
		int(c2._inst_slot), str(c2._baked_on), int(_mb.stats().fallback_hits) - fb])

	# ── W3 OrbitWeapon.setup() 重铺（电脑自动档下） ──
	_hold(s, center, 3)
	await process_frame
	s._open_child_slash(center + Vector2(-40.0, 24.0), -0.9, 0.5)   # 第二道子斩窗（槽 17）
	_hold(s, center, 2)
	await process_frame
	var n1 := _active(layer)
	var old_kids = s._child_slashes.duplicate()
	w.setup(data, null, {})
	var freed_ok := true
	for c in old_kids:
		if is_instance_valid(c):
			freed_ok = false
	_check("W3a setup 重铺：每宿主分池清空（_child_free 空、_child_made 归零）、在树池槽节点已释放",
		w.get("_child_free").is_empty() and int(w.get("_child_made")) == 0 and freed_ok,
		"free=%d made=%d 旧槽全释放=%s" % [w.get("_child_free").size(),
		int(w.get("_child_made")), str(freed_ok)])
	var s3 = w._ensure_slash_instance()
	_pose_body(s3, center, r_eff, 0.5, 0.4)
	s3._open_child_slash(center + Vector2(40.0, 24.0), 0.9, 0.5)
	var c3 = s3._child_slashes[0]
	_hold(s3, center, 2)
	await process_frame
	var n2 := _active(layer)
	_check("W3b 重铺后再开窗：槽号重新从本体槽起编（本体 0、子斩 16 且槽号 0）、旧实例不残留（重铺前两道子斩窗占 16/17，重铺后只开一道，在显实例应为 8 = 本体 4 + 子斩 4；槽 17 有残留即旧实例未清）",
		int(s3._inst_slot) == 0 and int(c3._inst_slot) == 16 and int(c3.slot_index) == 0
		and n2 == 8,
		"本体槽 %d 子斩槽 %d 槽号 %d｜在显 %d（重铺前 %d）｜按槽在显 [%s]" % [int(s3._inst_slot),
		int(c3._inst_slot), int(c3.slot_index), n2, n1, _active_slots(layer)])
	_expire(s3, center)

	# ── W4 池满溢出（上限钳 4） ──
	_as.child_slot_max_override = 4
	var ov0: int = int(_as.child_slot_pool_stats().overflow_created)
	for k in range(6):
		s3._open_child_slash(center + Vector2(26.0 * float(k), 16.0), 0.3 * float(k), 0.5)
	var pooled := 0
	var over := 0
	var max_slot := -1
	var mode_bad := 0
	for c in s3._child_slashes:
		if c._slot_pooled:
			pooled += 1
			max_slot = maxi(max_slot, int(c._inst_slot))
			if not c._baked_on or c.visible:
				mode_bad += 1
		else:
			over += 1
			if int(c._inst_slot) != -1 or not c.visible or c._baked_on:
				mode_bad += 1
	_check("W4 钳 4 开 6 道：4 道槽位（槽号 ≤ 19、走烘焙）+ 2 道溢出（_inst_slot -1、节点可见走即时绘制）、溢出计 +2",
		pooled == 4 and over == 2 and max_slot <= 16 + 3 and mode_bad == 0
		and int(w.get("_child_made")) == 4
		and int(_as.child_slot_pool_stats().overflow_created) == ov0 + 2,
		"槽位 %d 溢出 %d 最大槽号 %d 建槽 %d 溢出计 %d→%d 绘制路径不符 %d" % [pooled, over,
		max_slot, int(w.get("_child_made")), ov0,
		int(_as.child_slot_pool_stats().overflow_created), mode_bad])
	_as.child_slot_max_override = -1
	_expire(s3, center)

	# ── W5 孙代（gen2）：槽号 / 实例 / 回收 ──
	var w5 = _ow.new()
	world.add_child(w5)
	w5.setup(data, null, {})
	ok = await _wait_keys(600)                   # setup 预登记本体 + gen1..3 半径档键
	var layer5 = w5.call("melee_layer")          # s5/g1/g2 写的是 w5 自己的宿主绘制节点
	var s5 = w5._ensure_slash_instance()
	_pose_body(s5, center, w5.effective_slash_radius(), 0.5, 0.4)
	s5._open_child_slash(center, 0.8, 0.5)
	var g1 = s5._child_slashes[0]
	g1._open_child_slash(center + Vector2(20.0, 0.0), 1.0, 0.5)
	var g2 = g1._child_slashes[0]
	_hold(s5, center, 2)
	await process_frame
	var g_idx: int = int(g2._inst_slot) * 6 + 4
	var g_own_pack: bool = g2._baked_set != null \
		and String(g2._baked_set.key) == String("|".join(g2._bake_keys(g2.slash_radius)))
	_check("W5a 孙代（gen2）槽号 = 本体槽 16 + 槽号 1、属本宿主分池、用自己的图集格集合、实例写在宿主绘制节点容量内",
		g2.generation == 2 and int(g2._inst_slot) == 16 + int(g2.slot_index)
		and g2.slot_index == 1 and g2._pool_host == w5 and g2._baked_on and g_own_pack
		and int(layer5._tile_of[g_idx]) != -1,
		"gen=%d 槽号 %d 实例槽 %d 实例在写=%s 自有集合=%s" % [int(g2.generation),
		int(g2._inst_slot), g_idx, str(int(layer5._tile_of[g_idx]) != -1), str(g_own_pack)])
	g1.window_left = DT * 0.5
	g2.window_left = DT * 0.5
	s5.tick(DT, center)                          # 深度优先：孙代先回收、子代随后回同一池
	var w5_free: int = w5.get("_child_free").size()
	var recycle_ok: bool = w5_free == 2 and s5._child_slashes.is_empty()
	for c in w5.get("_child_free"):
		if c._pool_host != w5 or int(c._inst_slot) != 16 + int(c.slot_index):
			recycle_ok = false
	_check("W5b 孙代与子代关窗后回同一每宿主分池（_child_free 收 2 槽、槽号保留）、槽实例已清",
		recycle_ok and int(layer5._tile_of[g_idx]) == -1,
		"free=%d 槽实例清=%s" % [w5_free, str(int(layer5._tile_of[g_idx]) == -1)])
	_expire(s5, center)

	# ── W6 保帧运行期 开 → 关 → 开：实例不残留 ──
	_boost(true)
	_pose_body(s5, center, w5.effective_slash_radius(), 0.5, 0.4)
	s5._open_child_slash(center, 0.8, 0.5)
	_hold(s5, center, 3)
	await process_frame
	var used_on := _tile_used(layer5)
	_boost(false)
	_expire(s5, center)
	var used_off := _tile_used(layer5)
	_pose_body(s5, center, w5.effective_slash_radius(), 0.5, 0.4)
	s5._open_child_slash(center, 0.8, 0.5)
	var c6 = s5._child_slashes[0]
	_hold(s5, center, 3)
	await process_frame
	var off_ok: bool = s5.visible and not s5._baked_on and c6.visible and not c6._baked_on
	var used_imm := _tile_used(layer5)
	_boost(true)
	_expire(s5, center)
	_pose_body(s5, center, w5.effective_slash_radius(), 0.5, 0.4)
	s5._open_child_slash(center, 0.8, 0.5)
	var c6b = s5._child_slashes[0]
	_hold(s5, center, 3)
	await process_frame
	var back_ok: bool = s5._baked_on and not s5.visible and c6b._baked_on and not c6b.visible \
		and int(c6b._inst_slot) == 16 + int(c6b.slot_index)
	var used_back := _tile_used(layer5)
	_check("W6a 开→关→开：关后窗末实例清空（在用实例位 0）；关期新窗走即时绘制（节点可见、不写实例）；重开走烘焙（实例回节点、槽号 = 本体槽 + 槽号）",
		used_on > 0 and used_off == 0 and off_ok and used_imm == 0 and back_ok and used_back > 0,
		"烘焙期 %d → 关后 %d → 即时期 %d → 重开 %d｜即时臂 %s｜重开 槽=%d" % [used_on,
		used_off, used_imm, used_back, str(off_ok), int(c6b._inst_slot)])

	# ── W7 环绕力场 W8：电脑自动档 保真（即时 vs 烘焙） ──
	var d8 = load("res://resources/weapons/W8_orbit_field.tres")
	var w8 = _ow.new()
	world.add_child(w8)
	w8.setup(d8, null, {})
	w8._ensure_orbit_field()
	var f = w8.orbit_field
	if f != null:
		ok = await _wait_keys(600)
		var fs: Dictionary = _mb.stats()
		_check("W7a 力场真烘焙：登记键全部就绪、零失败", ok and int(fs.failed) == 0, str(fs))
		var fpos := center
		var ang := 1.1
		_of.field_bake_override = 0              # 即时臂（强关）
		f._bake_tick(0.1)
		f.angle = ang - deg_to_rad(f.angular_speed) * DT
		f.tick(DT, fpos)
		f.queue_redraw()
		var img_fa: Image = await _capture()
		_of.field_bake_override = -1             # 烘焙臂（自动档 = 电脑自动档成立）
		f._bake_tick(0.1)
		f.angle = ang - deg_to_rad(f.angular_speed) * DT
		f.tick(DT, fpos)
		f._pose_write()
		_check("W7b 力场走烘焙路径（field_bake_override=-1 自动档下 _baked_on）", f._baked_on, "")
		var img_fb: Image = await _capture()
		_compare("field_w8_auto", img_fa, img_fb, fpos, f.orbit_radius + 40.0,
			COLOR_DIFF_FIELD_MAX)
	else:
		_check("W8 力场实例存在", false, "orbit_field == null")

	var fin: Dictionary = _mb.stats()
	_check("收尾 全程：烘焙零失败、待烘 0", int(fin.failed) == 0 and int(fin.pending) == 0, str(fin))

	world.queue_free()
	bgr.queue_free()
	await process_frame
	gc.set("mobile_override", mobile0)
	_pg.set("boost_override", boost0)
	_mb.bake_override = -1
	_as.host_pool_override = -1
	_as.child_slot_max_override = -1
	_of.field_bake_override = -1
	if _pg != null:
		_pg.set_process(true)
	print("保真自测汇总：PASS %d / FAIL %d" % [_pass, _fail])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	quit(1 if _fail > 0 else 0)
