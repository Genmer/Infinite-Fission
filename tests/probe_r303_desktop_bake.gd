# tests/probe_r303_desktop_bake.gd — R303 电脑自动档窗口模式自测（probe_ 前缀：不进电池）。
# 电脑自动档 = 电脑上保帧模式开着且有渲染器（MeleeBake.desktop_auto_on）。电脑 + 保帧开 + 自动档：
# 近战烘焙自动成立、真烘焙零失败、子斩窗分槽并走烘焙、同一冻结帧「即时绘制（保帧关）vs 烘焙
# （保帧开）」截帧对比（刀窗包围盒中心偏差 ≤ 1px、刀区平均色差 ≤ 8/255）、保帧关不变、
# 运行期切换不残留。输出图落 tools/_r303/_probe_desktop_bake/。
# 单文件：-s 直跑入口编译期看不到 autoload 与带 autoload 引用的类——工程类一律运行期 load，
# 全文动态类型。运行（APPDATA 必须指向探针目录，同 tools/r301_run.sh）：
#   with_godot_lock.sh Godot.exe --path repo --resolution 720x1280 --position -3000,-3000 \
#     --disable-vsync -s tests/probe_r303_desktop_bake.gd
#   （兼容渲染器再加 --rendering-method gl_compatibility --rendering-driver opengl3）
extends SceneTree

const OUT_DIR := "E:/Code/Agent/Infinite-Fission/tools/_r303/_probe_desktop_bake/"
const ROI_PAD := 44.0
const DT := 1.0 / 60.0
const BG := Color(0.05, 0.05, 0.08)
const MASK_T := 24                             # 包围盒掩码阈值（/255，相对底色）
const SOFT_T := 12                             # 色差统计区阈值
const CENTER_DEV_MAX := 1.0
const COLOR_DIFF_MAX := 8.0
const N_CHILD := 12                            # W3 同时开着的子斩窗数

var _mb                                       # scripts/render/melee_bake.gd（运行期 load）
var _ow                                       # scripts/combat/weapon/melee/orbit_weapon.gd
var _as                                       # scripts/combat/weapon/melee/arc_slash.gd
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
	# 本体窗、子斩窗、窗末 0.18s 自动开出的回斩窗（质变 W9）全部到期才停——少等回斩窗，
	# 它会带着「节点可见、无槽号」的状态混进下一臂的截帧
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


func _pose_child(p_c, p_center: Vector2, p_progress: float) -> void:
	p_c.window_left = _ow.SLASH_WINDOW * (1.0 - p_progress) + DT
	p_c.tick(DT, p_center)


func _tile_used(p_layer) -> int:
	# 宿主绘制节点上在引用图集格的实例位数
	var n := 0
	for t in p_layer._tile_of:
		if int(t) != -1:
			n += 1
	return n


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
	out.save_png(OUT_DIR + "db_fid_%s.png" % p_name)


func _compare(p_name: String, p_a: Image, p_b: Image, p_center: Vector2, p_radius: float,
		p_limit: float) -> void:
	var reg := _region(p_center, p_radius, p_a)
	var ba := _bbox(p_a, reg)
	var bb := _bbox(p_b, reg)
	var cd := _color_diff(p_a, p_b, reg)
	var dev: float = ba.center.distance_to(bb.center)
	_check("%s：绘制像素包围盒中心偏差 ≤ %dpx" % [p_name, int(CENTER_DEV_MAX)],
		ba.n > 200 and bb.n > 200 and dev <= CENTER_DEV_MAX,
		"即时（保帧关）(%.1f, %.1f) min=%s max=%s n=%d | 烘焙（保帧开）(%.1f, %.1f) min=%s max=%s n=%d | 偏差 %.2fpx"
		% [ba.center.x, ba.center.y, str(ba.min), str(ba.max), ba.n, bb.center.x, bb.center.y,
		str(bb.min), str(bb.max), bb.n, dev])
	_check("%s：刀区平均色差 ≤ %.0f/255" % [p_name, p_limit], cd.mean <= p_limit,
		"均 %.2f / 99分位 %d / >40 的像素占 %.2f%%（并集区 %d px）" % [cd.mean, cd.p99,
		100.0 * float(cd.big) / maxf(float(cd.n), 1.0), cd.n])
	_save_case(p_name, p_a, p_b, reg)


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
			img.save_png(OUT_DIR + "db_dbg_vp%d.png" % i)
		var painter: Node2D = bake.painters[i]
		print("  调试 vp%d size=%s mode=%d img=%s 画笔=%s" % [i, str(vp.size),
			vp.render_target_update_mode, info, str(painter != null)])


func _run() -> void:
	for i in range(8):
		await process_frame
	_mb = load("res://scripts/render/melee_bake.gd")
	_ow = load("res://scripts/combat/weapon/melee/orbit_weapon.gd")
	_as = load("res://scripts/combat/weapon/melee/arc_slash.gd")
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

	# ── W1 自动档成立 ──
	_boost(true)
	_mb.bake_override = -1
	_as.host_pool_override = -1
	_as.child_slot_max_override = -1
	var on1: bool = bool(_mb.bake_on()) and bool(_mb.desktop_auto_on()) and bool(_as.host_pool_on())
	var cap1: int = int(_as.child_slot_max())
	_check("W1a 电脑 + 保帧开 + 自动档：烘焙开、电脑自动档成立、每宿主分池开、子斩槽上限 96",
		on1 and cap1 == 96, "烘焙=%s 电脑自动档=%s 每宿主分池=%s 子斩槽上限=%d" % [str(_mb.bake_on()),
		str(_mb.desktop_auto_on()), str(_as.host_pool_on()), cap1])
	_mb.bake_override = 0
	var inj_off: bool = not bool(_mb.bake_on())
	_mb.bake_override = -1
	_as.host_pool_override = 0
	var inj_pool: bool = not bool(_as.host_pool_on())
	_as.host_pool_override = -1
	_as.child_slot_max_override = 16
	var inj_cap: int = int(_as.child_slot_max())
	_as.child_slot_max_override = -1
	_check("W1b 电脑自动档成立时注入口仍优先：bake_override=0 → 烘焙关；host_pool_override=0 → 分池关；child_slot_max_override=16 → 上限 16",
		inj_off and inj_pool and inj_cap == 16, "烘焙关=%s 分池关=%s 上限=%d" % [str(inj_off),
		str(inj_pool), inj_cap])

	# ── W2 真烘焙零失败 ──
	var data = load("res://resources/weapons/W9_arc_slash.tres")
	var w = _ow.new()
	world.add_child(w)
	w.setup(data, null, {})
	w.transcended = true
	w._bake_sync()
	var s = w._ensure_slash_instance()              # 本体槽 0：兼容观测口，本探针不用它开窗
	s = w._ensure_slash_instance()                  # 本体槽 1：用它开窗（槽 0 待机期画范围虚线，会混进截帧）
	s.bake_register(s.slash_radius)
	var r_eff: float = w.effective_slash_radius()
	var layer = w.melee_layer()
	var inst_n: int = int(layer._mm.instance_count)
	print("W9 质变态有效半径 %.1f｜本体窗登记半径 %.1f｜宿主绘制节点实例数 %d" % [r_eff, s.slash_radius, inst_n])
	var ok: bool = await _wait_keys(600)
	var stats: Dictionary = _mb.stats()
	_check("W2 真烘焙：W9 宿主预登记键 + 本体窗登记键全部就绪、零失败、待烘 0",
		ok and int(stats.failed) == 0 and int(stats.pending) == 0, str(stats))
	if int(stats.failed) > 0:
		_dump_bake(2)

	# ── W3 子斩窗分槽并走烘焙 ──
	s.open_window(0.4, center, r_eff)
	for k in range(N_CHILD):
		s._open_child_slash(center + Vector2(26.0 * float(k), 16.0 * float(k)), 0.3 * float(k), 0.5,
			k % 2 == 1)
	_hold(s, center, 4)
	ok = await _wait_keys(600)
	for step in range(6):
		_hold(s, center, 1)
		await process_frame
	var n3: int = s._child_slashes.size()
	var slot_bad := 0
	for k in range(n3):
		var c = s._child_slashes[k]
		if c._inst_slot != _ow.BAKE_BODY_SLOTS + c.slot_index or c.slot_index != k:
			slot_bad += 1
	_check("W3a %d 道子斩窗：槽号 = 本体槽数 + 槽号（16 起顺次）；宿主绘制节点实例数 =（本体槽 16 + 子斩槽 96）× 部件 6" % N_CHILD,
		n3 == N_CHILD and slot_bad == 0 and inst_n == (16 + 96) * int(_as.PART_COUNT),
		"子斩窗 %d 道、槽号不符 %d 道、实例数 %d" % [n3, slot_bad, inst_n])
	var baked_bad := 0
	for c in s._child_slashes:
		if not c._baked_on or c.visible:
			baked_bad += 1
	_check("W3b %d 道子斩窗走烘焙：_baked_on、节点隐藏（节点自身不画）；本体窗同走烘焙" % N_CHILD,
		n3 == N_CHILD and baked_bad == 0 and s._baked_on and not s.visible,
		"不走烘焙 %d 道｜本体窗 烘焙=%s 可见=%s" % [baked_bad, str(s._baked_on), str(s.visible)])
	var cp: Dictionary = _ml.commands_per_step()
	var dc0: int = int(_as.draw_calls)
	for step in range(20):
		_hold(s, center, 1)
		await process_frame
	var ddc: int = int(_as.draw_calls) - dc0
	var cp2: Dictionary = _ml.commands_per_step()
	_check("W3c commands_per_step：回落 0、弧斩部分 = 宿主数 1；连续 20 拍 ArcSlash.draw_calls 增量 = 0；回落计数 0",
		int(cp.fallback) == 0 and int(cp2.fallback) == 0 and int(cp.arc) == 1 and int(cp2.arc) == 1
		and ddc == 0 and int(_mb.stats().fallback_hits) == 0,
		"commands_per_step=%s｜重绘计数增量 %d｜回落计数 %d" % [str(cp2), ddc, int(_mb.stats().fallback_hits)])

	# ── W4 保真：同一冻结帧「即时绘制（保帧关）vs 烘焙（保帧开）」 ──
	var fb4 := int(_mb.stats().fallback_hits)
	var p50 := 0.5
	var child_facing := 0.9
	_boost(false)
	_expire(s, center)
	_pose_body(s, center, r_eff, p50, 0.4)
	var tier_imm: int = int(_pg.call("load_tier"))
	var imm_vis: bool = s.visible
	var imm_baked: bool = s._baked_on
	var img_a: Image = await _capture()
	_boost(true)
	_pose_body(s, center, r_eff, p50, 0.4)
	var tier_bake: int = int(_pg.call("load_tier"))
	var baked_ok: bool = (not s.visible) and s._baked_on
	var img_b: Image = await _capture()
	_check("W4 本体窗（质变态、进度 0.5）：保帧关走即时绘制（节点可见、_baked_on 假）→ 保帧开走烘焙（节点隐藏、_baked_on、零回落）；两臂降载档位同为 0",
		imm_vis and not imm_baked and baked_ok and int(_mb.stats().fallback_hits) == fb4
		and tier_imm == 0 and tier_bake == 0,
		"即时臂 可见=%s 烘焙=%s 档位=%d｜烘焙臂 可见=%s 烘焙=%s 档位=%d｜回落计数 %d" % [str(imm_vis),
		str(imm_baked), tier_imm, str(s.visible), str(s._baked_on), tier_bake, int(_mb.stats().fallback_hits)])
	_compare("body_t2_p50", img_a, img_b, center, r_eff, COLOR_DIFF_MAX)
	# 子斩窗（回斩：刀身反向回扫）
	_boost(false)
	_expire(s, center)
	s._open_child_slash(center, child_facing, 0.5, true)
	var ca = s._child_slashes.back()
	_pose_child(ca, center, p50)
	var tier_imm2: int = int(_pg.call("load_tier"))
	var ca_vis: bool = ca.visible
	var ca_baked: bool = ca._baked_on
	var img_c: Image = await _capture()
	_boost(true)
	_expire(s, center)
	s._open_child_slash(center, child_facing, 0.5, true)
	var cb = s._child_slashes.back()
	_pose_child(cb, center, p50)
	var tier_bake2: int = int(_pg.call("load_tier"))
	var baked_ok2: bool = (not cb.visible) and cb._baked_on \
		and cb._inst_slot == _ow.BAKE_BODY_SLOTS + cb.slot_index
	var img_d: Image = await _capture()
	_check("W4 子斩窗（回斩、进度 0.5）：保帧关走即时绘制（节点可见、_baked_on 假）→ 保帧开走烘焙（槽号 = 本体槽数 + 槽号、节点隐藏、_baked_on、零回落）；两臂半径相同、降载档位同为 0",
		ca_vis and not ca_baked and baked_ok2 and int(_mb.stats().fallback_hits) == fb4
		and absf(float(ca.slash_radius) - float(cb.slash_radius)) < 1e-6
		and tier_imm2 == 0 and tier_bake2 == 0,
		"即时臂 可见=%s 烘焙=%s 半径=%.2f 档位=%d｜烘焙臂 可见=%s 烘焙=%s 槽号=%d 半径=%.2f 档位=%d｜回落计数 %d"
		% [str(ca_vis), str(ca_baked), float(ca.slash_radius), tier_imm2, str(cb.visible),
		str(cb._baked_on), int(cb._inst_slot), float(cb.slash_radius), tier_bake2,
		int(_mb.stats().fallback_hits)])
	_compare("child_echo_p50", img_c, img_d, center, float(cb.slash_radius), COLOR_DIFF_MAX)
	# 同一帧：一道本体窗 + 一道子斩窗（两窗刀区有交叠，整帧对比）
	_boost(false)
	_expire(s, center)
	_pose_body(s, center, r_eff, p50, 0.4)
	s._open_child_slash(center, child_facing, 0.5, true)
	var ce = s._child_slashes.back()
	_pose_child(ce, center, p50)
	var e_imm: bool = s.visible and ce.visible and not s._baked_on and not ce._baked_on
	var img_e: Image = await _capture()
	_boost(true)
	_expire(s, center)
	_pose_body(s, center, r_eff, p50, 0.4)
	s._open_child_slash(center, child_facing, 0.5, true)
	var cf = s._child_slashes.back()
	_pose_child(cf, center, p50)
	var f_baked: bool = (not s.visible) and (not cf.visible) and s._baked_on and cf._baked_on \
		and cf._inst_slot == _ow.BAKE_BODY_SLOTS + cf.slot_index
	var img_f: Image = await _capture()
	_check("W4 同一帧一道本体窗 + 一道子斩窗（进度 0.5）：保帧关两窗走即时绘制 → 保帧开两窗走烘焙（子斩窗槽号 = 本体槽数 + 槽号、零回落）",
		e_imm and f_baked and int(_mb.stats().fallback_hits) == fb4,
		"即时臂 两窗即时=%s｜烘焙臂 两窗烘焙=%s 子斩窗槽号=%d｜回落计数 %d" % [str(e_imm), str(f_baked),
		int(cf._inst_slot), int(_mb.stats().fallback_hits)])
	_compare("body_child_p50", img_e, img_f, center, r_eff, COLOR_DIFF_MAX)

	# ── W5 保帧关不变 ──
	_boost(false)
	_expire(s, center)
	var off5: bool = (not bool(_mb.bake_on())) and (not bool(_as.host_pool_on())) \
		and int(_as.child_slot_max()) == 16
	_check("W5a 保帧关：烘焙关、每宿主分池关、子斩槽上限 16", off5, "烘焙=%s 每宿主分池=%s 子斩槽上限=%d"
		% [str(_mb.bake_on()), str(_as.host_pool_on()), int(_as.child_slot_max())])
	var w5 = _ow.new()
	world.add_child(w5)
	w5.setup(data, null, {})
	var s5 = w5._ensure_slash_instance()
	var baked0: int = int(_mb.stats().baked)
	var dc5: int = int(_as.draw_calls)
	s5.open_window(0.4, center, w5.effective_slash_radius())
	for step in range(20):
		s5.window_left = _ow.SLASH_WINDOW * 0.5 + DT
		s5.tick(DT, center)
		await process_frame
	_check("W5b 保帧关：W9 开窗后 visible == true、_baked_on == false、重绘计数增长",
		s5.visible and not s5._baked_on and int(_as.draw_calls) > dc5,
		"可见=%s 烘焙=%s 重绘计数 +%d" % [str(s5.visible), str(s5._baked_on), int(_as.draw_calls) - dc5])
	_check("W5c 保帧关：MeleeBake.stats().baked 不增、宿主绘制节点不建（melee_layer() == null）",
		int(_mb.stats().baked) == baked0 and w5.melee_layer() == null,
		"baked %d→%d" % [baked0, int(_mb.stats().baked)])

	# ── W6 运行期切换不残留：保帧 开 → 关 → 开（宿主已有宿主绘制节点） ──
	_boost(true)
	_expire(s, center)
	_pose_body(s, center, r_eff, p50, 0.4)
	s._open_child_slash(center, child_facing, 0.5, true)
	var c6 = s._child_slashes.back()
	_hold(s, center, 3)
	await process_frame
	var used_on: int = _tile_used(layer)
	var on_ok: bool = s._baked_on and (not s.visible) and c6._baked_on and (not c6.visible) and used_on > 0
	_check("W6a 保帧开：本体窗 + 子斩窗走烘焙（节点隐藏、_baked_on），宿主绘制节点上有实例", on_ok,
		"本体窗 烘焙=%s 可见=%s｜子斩窗 烘焙=%s 可见=%s｜在用实例位 %d" % [str(s._baked_on), str(s.visible),
		str(c6._baked_on), str(c6.visible), used_on])
	_boost(false)
	_expire(s, center)
	var used_off: int = _tile_used(layer)
	_pose_body(s, center, r_eff, p50, 0.4)
	s._open_child_slash(center, child_facing, 0.5, true)
	var c6b = s._child_slashes.back()
	var dc6: int = int(_as.draw_calls)
	_hold(s, center, 3)
	await process_frame
	await process_frame
	var off_ok: bool = s.visible and not s._baked_on and c6b.visible and not c6b._baked_on \
		and int(_as.draw_calls) > dc6
	_check("W6b 保帧关：新开的窗回到即时绘制（本体窗、子斩窗节点可见、_baked_on 假、重绘计数增长）", off_ok,
		"本体窗 可见=%s 烘焙=%s｜子斩窗 可见=%s 烘焙=%s｜重绘计数 +%d" % [str(s.visible), str(s._baked_on),
		str(c6b.visible), str(c6b._baked_on), int(_as.draw_calls) - dc6])
	var used_now: int = _tile_used(layer)
	_check("W6c 保帧关：宿主绘制节点上没有残留实例（_tile_of 全为 -1）",
		used_off == 0 and used_now == 0, "窗末后 %d 个、重开即时窗后 %d 个" % [used_off, used_now])
	_boost(true)
	_expire(s, center)
	_pose_body(s, center, r_eff, p50, 0.4)
	s._open_child_slash(center, child_facing, 0.5, true)
	var c6c = s._child_slashes.back()
	_hold(s, center, 3)
	await process_frame
	var s_used: bool = int(layer._tile_of[s._inst_slot * int(_as.PART_COUNT) + int(_as.PART_BODY)]) >= 0
	var c_used: bool = int(layer._tile_of[c6c._inst_slot * int(_as.PART_COUNT) + int(_as.PART_BODY)]) >= 0
	var back_ok: bool = s._baked_on and (not s.visible) and c6c._baked_on and (not c6c.visible) \
		and c6c._inst_slot == _ow.BAKE_BODY_SLOTS + c6c.slot_index and s_used and c_used
	_check("W6d 重新打开保帧：窗口重新走烘焙（本体窗、子斩窗 _baked_on、节点隐藏；子斩窗槽号 = 本体槽数 + 槽号；实例回到宿主绘制节点）",
		back_ok, "本体窗 烘焙=%s 实例=%s｜子斩窗 烘焙=%s 槽号=%d 实例=%s｜在用实例位 %d" % [str(s._baked_on),
		str(s_used), str(c6c._baked_on), int(c6c._inst_slot), str(c_used), _tile_used(layer)])
	var fs: Dictionary = _mb.stats()
	_check("收尾 全程：烘焙零失败、零回落、待烘 0",
		int(fs.failed) == 0 and int(fs.fallback_hits) == 0 and int(fs.pending) == 0, str(fs))

	world.queue_free()
	bgr.queue_free()
	await process_frame
	gc.set("mobile_override", mobile0)
	_pg.set("boost_override", boost0)
	_mb.bake_override = -1
	_as.host_pool_override = -1
	_as.child_slot_max_override = -1
	if _pg != null:
		_pg.set_process(true)
	print("保真自测汇总：PASS %d / FAIL %d" % [_pass, _fail])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	quit(1 if _fail > 0 else 0)
