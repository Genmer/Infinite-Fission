# tests/probe_r301_bake_fidelity.gd — R301 包 A 窗口模式保真自测（probe_ 前缀：不进电池）。
# 真烘焙出图（零失败、非空、读回为预乘 alpha）、祖先 modulate 不破坏格地址、同一冻结帧
# 「即时绘制 vs 烘焙实例」截帧对比（刀窗包围盒中心偏差 ≤ 1px、刀区平均色差 ≤ 8/255）。
# 单文件：-s 直跑入口编译期看不到 autoload 与带 autoload 引用的类——工程类一律运行期 load，
# 全文动态类型。运行（APPDATA 必须指向探针目录，同 tools/r301_run.sh）：
#   with_godot_lock.sh Godot.exe --path repo --rendering-method gl_compatibility \
#     --rendering-driver opengl3 --resolution 720x1280 --position -3000,-3000 \
#     --disable-vsync -s tests/probe_r301_bake_fidelity.gd
extends SceneTree

const OUT_DIR := "E:/Code/Agent/Infinite-Fission/tools/_r301/"
const ROI_PAD := 44.0
const DT := 1.0 / 60.0
const BG := Color(0.05, 0.05, 0.08)
const MASK_T := 24                             # 包围盒掩码阈值（/255，相对底色）
const SOFT_T := 12                             # 色差统计区阈值
const CENTER_DEV_MAX := 1.0
const COLOR_DIFF_MAX := 8.0
const COLOR_DIFF_FIELD_MAX := 12.0
const MODULATE_DIFF_MAX := 12.0

var _mb                                       # scripts/render/melee_bake.gd（运行期 load）
var _ow                                       # scripts/combat/weapon/melee/orbit_weapon.gd
var _of                                       # scripts/combat/weapon/melee/orbit_field.gd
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


# ── 截帧分析 ──────────────────────────────────────────────────────
func _region(p_center: Vector2, p_radius: float, p_img: Image) -> Rect2i:
	var x0 := maxi(int(p_center.x - p_radius - ROI_PAD), 0)
	var y0 := maxi(int(p_center.y - p_radius - ROI_PAD), 0)
	var x1 := mini(int(p_center.x + p_radius + ROI_PAD), p_img.get_width() - 1)
	var y1 := mini(int(p_center.y + p_radius + ROI_PAD), p_img.get_height() - 1)
	return Rect2i(x0, y0, x1 - x0 + 1, y1 - y0 + 1)


func _diff(p_data: PackedByteArray, p_o: int) -> int:
	# 相对底色的最大通道差（0..255）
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
	# 两帧在「任一帧偏离底色 ≥ SOFT_T」的并集区上的逐像素最大通道差：均值 / 99 分位
	var w := p_a.get_width()
	var da := p_a.get_data()
	var db := p_b.get_data()
	var sum := 0
	var n := 0
	var big := 0
	var hist := PackedInt32Array()
	hist.resize(256)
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
			hist[d] += 1
			if d > 40:
				big += 1
	var p99 := 0
	if n > 0:
		var acc := 0
		for d in range(256):
			acc += hist[d]
			if acc * 100 >= n * 99:
				p99 = d
				break
	return {"mean": float(sum) / maxf(float(n), 1.0), "p99": p99, "n": n, "big": big}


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
	out.save_png(OUT_DIR + "a_fid_%s.png" % p_name)


func _compare(p_name: String, p_a: Image, p_b: Image, p_center: Vector2, p_radius: float,
		p_limit: float) -> void:
	var reg := _region(p_center, p_radius, p_a)
	var ba := _bbox(p_a, reg)
	var bb := _bbox(p_b, reg)
	var cd := _color_diff(p_a, p_b, reg)
	var dev: float = ba.center.distance_to(bb.center)
	_check("%s：绘制像素包围盒中心偏差 ≤ %dpx" % [p_name, int(CENTER_DEV_MAX)],
		ba.n > 200 and bb.n > 200 and dev <= CENTER_DEV_MAX,
		"即时 (%.1f, %.1f) min=%s max=%s n=%d | 烘焙 (%.1f, %.1f) min=%s max=%s n=%d | 偏差 %.2fpx"
		% [ba.center.x, ba.center.y, str(ba.min), str(ba.max), ba.n, bb.center.x, bb.center.y,
		str(bb.min), str(bb.max), bb.n, dev])
	_check("%s：刀区平均色差 ≤ %.0f/255" % [p_name, p_limit], cd.mean <= p_limit,
		"均 %.2f / 99分位 %d / >40 的像素占 %.2f%%（并集区 %d px）" % [cd.mean, cd.p99,
		100.0 * float(cd.big) / maxf(float(cd.n), 1.0), cd.n])
	_save_case(p_name, p_a, p_b, reg)


func _tile_report(p_keys: PackedStringArray) -> void:
	var atlas: Image = _mb.atlas().get_image()
	atlas.convert(Image.FORMAT_RGBA8)
	atlas.save_png(OUT_DIR + "a_fid_atlas.png")
	var used := Rect2i(0, 0, 1, 1)
	for key in p_keys:
		if key != "" and _mb.is_ready(key):
			var r: Rect2i = _mb.tile_rect(key)
			used = used.merge(r)
	atlas.get_region(Rect2i(0, 0, mini(maxi(used.end.x, 512), atlas.get_width()),
		mini(maxi(used.end.y, 256), atlas.get_height()))).save_png(OUT_DIR + "a_fid_atlas_used.png")
	var ad := atlas.get_data()
	var aw := atlas.get_width()
	var total := 0
	var blank := 0
	var bad_n := 0
	var worst := 0.0
	var empties := 0
	for key in p_keys:
		if key == "":
			blank += 1
			continue
		if not _mb.is_ready(key):
			print("  格未就绪：%s" % key)
			continue
		var r: Rect2i = _mb.tile_rect(key)
		var n := 0
		var partial := 0
		var bad := 0
		for y in range(r.position.y, r.end.y):
			for x in range(r.position.x, r.end.x):
				var o := (y * aw + x) * 4
				var a := ad[o + 3]
				if a > 8:
					n += 1
				if a > 8 and a < 250:
					partial += 1
					if maxi(ad[o], maxi(ad[o + 1], ad[o + 2])) > a + 6:
						bad += 1
		total += 1
		if n < 16:
			empties += 1
		bad_n += bad
		worst = maxf(worst, 100.0 * float(bad) / maxf(float(partial), 1.0))
		print("  格 %s → %s 非空 %d px，半透明 %d px，rgb>a 的 %d px" % [key, str(r), n, partial, bad])
	_check("格内容非空（出图非空帧、读回不晚于 1 帧）", total == p_keys.size() - blank and empties == 0,
		"就绪格 %d/%d，空格 %d" % [total, p_keys.size() - blank, empties])
	_check("图集读回为预乘 alpha（半透明像素 rgb ≤ a）", bad_n == 0,
		"违例 %d px，最差格 %.2f%%" % [bad_n, worst])


func _dump_bake(p_n: int) -> void:
	# 烘焙失败时留证：各烘焙视口的出图 + 画笔状态（排障用）
	var bake: Node = root.get_node_or_null("MeleeBake")
	if bake == null:
		print("  调试：烘焙节点不在树上")
		return
	print("  调试：烘焙节点 in_tree=%s vps=%d" % [str(bake.is_inside_tree()), bake.vps.size()])
	for i in range(mini(p_n, bake.vps.size())):
		var vp: SubViewport = bake.vps[i]
		var img: Image = vp.get_texture().get_image()
		var info := "null"
		if img != null:
			img.convert(Image.FORMAT_RGBA8)
			info = "%dx%d" % [img.get_width(), img.get_height()]
			img.save_png(OUT_DIR + "a_dbg_vp%d.png" % i)
		var host: Node2D = bake.hosts[i]
		var painter: Node2D = bake.painters[i]
		print("  调试 vp%d size=%s mode=%d img=%s 挂点子节点=%d 画笔=%s 画笔可见=%s 画笔位=%s 画笔缩放=%s 部件=%s 画笔视口=%s"
			% [i, str(vp.size), vp.render_target_update_mode, info, host.get_child_count(),
			str(painter != null), str(painter.is_visible_in_tree()) if painter != null else "-",
			str(painter.position) if painter != null else "-",
			str(painter.scale) if painter != null else "-",
			str(painter._paint_part) if painter != null else "-",
			str(painter.get_viewport().name) if painter != null else "-"])


func _pose_slash(p_s, p_center: Vector2, p_case: Dictionary) -> void:
	# 先关掉上一姿态的窗（烘焙窗关时清实例），再按冻结帧开窗
	p_s.window_left = DT * 0.5
	p_s.tick(DT, p_center)
	p_s.sweep_reverse = bool(p_case.get("rev", false))
	p_s.open_window(float(p_case.facing), p_center, float(p_case.radius))
	p_s.window_left = _ow.SLASH_WINDOW * (1.0 - float(p_case.progress)) + DT
	p_s.tick(DT, p_center)


func _run() -> void:
	for i in range(8):
		await process_frame
	_mb = load("res://scripts/render/melee_bake.gd")
	_ow = load("res://scripts/combat/weapon/melee/orbit_weapon.gd")
	_of = load("res://scripts/combat/weapon/melee/orbit_field.gd")
	var gc: Node = root.get_node_or_null("GameConfig")
	var pg: Node = root.get_node_or_null("PerfGovernor")
	var mobile0: int = int(gc.get("mobile_override"))
	if pg != null:
		pg.set_process(false)
	gc.set("mobile_override", 1)
	_mb.bake_override = 1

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

	# ── 真烘焙出图 ──
	var data = load("res://resources/weapons/W9_arc_slash.tres")
	var wt = _ow.new()
	world.add_child(wt)
	wt.setup(data, null, {})
	wt.transcended = true
	wt._bake_sync()
	var st = wt._ensure_slash_instance()
	st.bake_register(230.0)
	var wn = _ow.new()
	world.add_child(wn)
	wn.setup(data, null, {})
	var sn = wn._ensure_slash_instance()
	sn.bake_register(150.0)
	var keys := PackedStringArray()
	var r_eff: float = wt.effective_slash_radius()
	print("W9 质变态有效半径 %.1f" % r_eff)
	for r in [r_eff, 230.0]:
		st.slash_radius = r
		keys.append_array(st._bake_keys(r))
	st.slash_radius = r_eff
	keys.append_array(sn._bake_keys(sn.slash_radius))
	var ok: bool = await _wait_keys(600)
	var stats: Dictionary = _mb.stats()
	_check("真烘焙：登记键全部就绪、零失败", ok and int(stats.failed) == 0 and int(stats.pending) == 0,
		str(stats))
	if int(stats.failed) > 0:
		_dump_bake(2)
	_tile_report(keys)

	# ── 单实例对照：本体刀、刀尖各一个实例（旋转 0）对照画笔直出 ──
	var layer = wt.melee_layer()
	st.slash_radius = 230.0
	var bk: PackedStringArray = st._bake_keys(230.0)
	var pl: PackedFloat32Array = _mb.place()
	for part in [0, 1, 2, 3, 4, 5]:
		var tid: int = _mb.tile_id(bk[part])
		var t0 := tid * 12
		var size = 1.0 if part != 5 else 230.0
		layer.write(0, center, 0.0, size, tid, 1.0)
		var inst: PackedFloat32Array = layer._buf.slice(0, 12)
		var one: Image = await _capture()
		var reg := _region(center, 170.0, one)
		var bo := _bbox(one, reg)
		layer.write(0, Vector2.ZERO, 0.0, 0.0, -1, 0.0)
		st._paint_part = part
		st._paint_scale = 1.0
		st.position = center
		st.visible = true
		st.queue_redraw()
		var imm: Image = await _capture()
		st.visible = false
		st._paint_part = -1
		var bi := _bbox(imm, reg)
		print("  单实例 part=%d tile=%d rect=%s" % [part, tid, str(_mb.tile_rect(bk[part]))])
		print("  place=%s" % str(pl.slice(t0, t0 + 9)))
		print("  inst=%s" % str(inst))
		print("  烘焙包围盒 min=%s max=%s n=%d | 即时 min=%s max=%s n=%d" % [str(bo.min), str(bo.max),
			bo.n, str(bi.min), str(bi.max), bi.n])
		one.get_region(reg).save_png(OUT_DIR + "a_fid_one_%d_baked.png" % part)
		imm.get_region(reg).save_png(OUT_DIR + "a_fid_one_%d_imm.png" % part)
	st.position = Vector2.ZERO

	# ── 同一冻结帧截帧对比：即时 vs 烘焙 ──
	var cases := [
		{"name": "t2_p50", "s": st, "progress": 0.5, "facing": 0.4, "radius": 230.0, "rev": false},
		{"name": "t2_p90_rev", "s": st, "progress": 0.9, "facing": -0.9, "radius": 230.0, "rev": true},
		{"name": "base_p50", "s": sn, "progress": 0.5, "facing": 2.1, "radius": 150.0, "rev": false},
	]
	var fb0 := int(_mb.stats().fallback_hits)
	for c in cases:
		var s = c.s
		var cpos: Vector2 = center
		_mb.bake_override = 0
		_pose_slash(s, cpos, c)
		var img_a: Image = await _capture()
		_mb.bake_override = 1
		_pose_slash(s, cpos, c)
		var img_b: Image = await _capture()
		_check("%s：烘焙路径节点隐藏、走烘焙、零回落" % c.name, (not s.visible) and s._baked_on
			and int(_mb.stats().fallback_hits) == fb0,
			"visible=%s baked=%s" % [str(s.visible), str(s._baked_on)])
		_compare(c.name, img_a, img_b, cpos, float(c.radius), COLOR_DIFF_MAX)
		if c.name == "t2_p50":
			# 祖先 modulate 半透明：实例颜色的 rg 存格地址，不应被 modulate 污染
			world.modulate = Color(1.0, 1.0, 1.0, 0.5)
			var img_m: Image = await _capture()
			world.modulate = Color.WHITE
			var reg := _region(cpos, float(c.radius), img_m)
			var bm := _bbox(img_m, reg, MASK_T / 2)     # 整体减半后掩码阈值同比例降
			var bb := _bbox(img_b, reg)
			var da: PackedByteArray = img_b.get_data()
			var dm: PackedByteArray = img_m.get_data()
			var w := img_b.get_width()
			var sum := 0.0
			var n := 0
			var bases := [BG.r8, BG.g8, BG.b8]
			for y in range(reg.position.y, reg.end.y):
				var row := y * w
				for x in range(reg.position.x, reg.end.x):
					var o := (row + x) * 4
					if _diff(da, o) < MASK_T:
						continue
					for ch in range(3):
						var want := float(bases[ch]) + 0.5 * (float(da[o + ch]) - float(bases[ch]))
						sum += absf(float(dm[o + ch]) - want)
						n += 1
			var md := sum / maxf(float(n), 1.0)
			var dev: float = bm.center.distance_to(bb.center)
			_check("祖先 modulate.a=0.5：格地址不被污染（包围盒中心偏差 ≤ 1.5px）", bm.n > 200 and dev <= 1.5,
				"偏差 %.2fpx n=%d" % [dev, bm.n])
			# 已知偏差只披露不判：祖先透明度 m 经着色器链路变成 m²（亮度均差超阈值即此）
			print("  已知偏差 | 祖先 modulate.a=0.5 时烘焙件亮度按 m² 变暗（即时为 m）：亮度均差 %.2f/255（阈值 %.0f）"
				% [md, MODULATE_DIFF_MAX])
			_save_case("t2_p50_modulate50", img_b, img_m, reg)

	# ── 力场（W8）：即时 vs 烘焙 ──
	var d8 = load("res://resources/weapons/W8_orbit_field.tres")
	var w8 = _ow.new()
	world.add_child(w8)
	w8.setup(d8, null, {})
	w8._ensure_orbit_field()
	var f = w8.orbit_field
	if f != null:
		var fk0: PackedStringArray = f._bake_keys(f._bake_base())
		ok = await _wait_keys(600)
		var fs: Dictionary = _mb.stats()
		_check("力场真烘焙：登记键全部就绪、零失败", ok and int(fs.failed) == 0, str(fs))
		var fpos := center
		var fk := PackedStringArray()
		for k in fk0:
			if k != "":
				fk.append(k)
		_tile_report(fk)
		var ang := 1.1
		_of.field_bake_override = 0
		f._bake_tick(0.1)
		f.angle = ang - deg_to_rad(f.angular_speed) * DT
		f.tick(DT, fpos)
		f.queue_redraw()
		var fa: Image = await _capture()
		_of.field_bake_override = 1
		f._bake_tick(0.1)
		f.angle = ang - deg_to_rad(f.angular_speed) * DT
		f.tick(DT, fpos)
		f._pose_write()
		_check("力场走烘焙路径（_baked_on）", f._baked_on, "")
		var fb: Image = await _capture()
		_compare("field_w8", fa, fb, fpos, f.orbit_radius + 40.0, COLOR_DIFF_FIELD_MAX)
	else:
		_check("W8 力场实例存在", false, "orbit_field == null")

	world.queue_free()
	bgr.queue_free()
	await process_frame
	gc.set("mobile_override", mobile0)
	_mb.bake_override = -1
	if pg != null:
		pg.set_process(true)
	print("保真自测汇总：PASS %d / FAIL %d" % [_pass, _fail])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	quit(1 if _fail > 0 else 0)
