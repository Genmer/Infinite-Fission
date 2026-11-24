# tests/probe_r301_bake_feasibility.gd — R301 A-T0 可行性探针（窗口模式 + gl_compatibility，不入电池）
# 四问：① SubViewport 透明底取图 ② MultiMesh 2D 的绘制条数 ③ canvas_item 着色器读 INSTANCE_CUSTOM
# 做图集格偏移 ④ 2D 实例缓冲布局与整包上传。每问打印一行 PASS/FAIL + 读数。
# 用法（须带 APPDATA 重定向，经 with_godot_lock.sh）：
#   Godot --path . --rendering-method gl_compatibility --rendering-driver opengl3
#          --resolution 720x1280 --position -3000,-3000 --disable-vsync -s tests/probe_r301_bake_feasibility.gd
extends SceneTree

const N_BAKE := 40


class Painter extends Node2D:
	var rot := 0.3

	func _draw() -> void:
		draw_set_transform(Vector2(64, 64), rot, Vector2.ONE)
		draw_colored_polygon(PackedVector2Array([Vector2(-40, -10), Vector2(50, 0), Vector2(-40, 12)]),
			Color(1, 0.8, 0.2, 0.9))
		draw_polyline(PackedVector2Array([Vector2(-40, -20), Vector2(50, -6), Vector2(70, 0)]),
			Color(0.2, 1, 1, 0.8), 2.0, true)


const CUSTOM_SHADER := "
shader_type canvas_item;
render_mode unshaded;
void vertex() {
	UV = UV * 0.5 + INSTANCE_CUSTOM.xy;
}
"

# INSTANCE_CUSTOM 不过时的替代：实例颜色的 rg 通道存图集格偏移、b 通道存透明度
const COLOR_SHADER := "
shader_type canvas_item;
render_mode unshaded;
void vertex() {
	UV = UV * 0.5 + COLOR.rg;
	COLOR = vec4(1.0, 1.0, 1.0, COLOR.b);
}
"


func _initialize() -> void:
	_run()


func _dc() -> int:
	return int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))


func _quad_tex() -> ImageTexture:
	# 2×2 图集：左上红 / 右上绿 / 左下蓝 / 右下白
	var img := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	for y in 8:
		for x in 8:
			var c := Color.RED if x < 4 and y < 4 else (Color.GREEN if x >= 4 and y < 4 else (Color.BLUE if x < 4 else Color.WHITE))
			img.set_pixel(x, y, c)
	return ImageTexture.create_from_image(img)


func _make_mm(p_n: int) -> MultiMesh:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.mesh = QuadMesh.new()
	(mm.mesh as QuadMesh).size = Vector2(24, 24)
	mm.instance_count = p_n
	for i in p_n:
		mm.set_instance_transform_2d(i, Transform2D(0.0, Vector2(80.0 + (i % 10) * 40.0, 200.0 + float(i / 10) * 40.0)))
	return mm


func _run() -> void:
	await process_frame
	await RenderingServer.frame_post_draw
	var flat := Image.create(8, 8, false, Image.FORMAT_RGBA8)
	flat.fill(Color.WHITE)
	var white := ImageTexture.create_from_image(flat)

	# ① 烘焙取图
	var vp := SubViewport.new()
	vp.size = Vector2i(128, 128)
	vp.transparent_bg = true
	vp.disable_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ONCE
	root.add_child(vp)
	vp.add_child(Painter.new())
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = vp.get_texture().get_image()
	var n_op := 0
	var max_a := 0
	var lo := Vector2i(999, 999)
	var hi := Vector2i(-1, -1)
	if img != null:
		if img.is_compressed():
			img.decompress()
		for y in img.get_height():
			for x in img.get_width():
				var a := img.get_pixel(x, y).a8
				max_a = maxi(max_a, a)
				if a > 0:
					n_op += 1
					lo = Vector2i(mini(lo.x, x), mini(lo.y, y))
					hi = Vector2i(maxi(hi.x, x), maxi(hi.y, y))
	print("T1 烘焙取图 %s：图=%s 非空像素=%d 最大alpha=%d 包围盒=%s..%s 透明底角落alpha=%d" % [
		"PASS" if n_op > 500 and max_a > 200 else "FAIL", ("null" if img == null else "%dx%d" % [img.get_width(), img.get_height()]),
		n_op, max_a, str(lo), str(hi), (img.get_pixel(2, 2).a8 if img != null else -1)])
	vp.queue_free()
	await process_frame

	# ② MultiMesh 2D 绘制条数
	await RenderingServer.frame_post_draw
	var base := _dc()
	var base_o := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
	var mmi := MultiMeshInstance2D.new()
	mmi.multimesh = _make_mm(60)
	mmi.texture = white
	root.add_child(mmi)
	await process_frame
	await RenderingServer.frame_post_draw
	var one := _dc()
	var one_o := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))
	var mmi2 := MultiMeshInstance2D.new()
	mmi2.multimesh = _make_mm(60)
	mmi2.position = Vector2(0, 300)
	mmi2.texture = white
	root.add_child(mmi2)
	var mmi3 := MultiMeshInstance2D.new()
	mmi3.multimesh = _make_mm(60)
	mmi3.position = Vector2(0, 600)
	mmi3.texture = white
	root.add_child(mmi3)
	await process_frame
	await RenderingServer.frame_post_draw
	var three := _dc()
	print("T2 MultiMesh绘制条数 %s：基线=%d 挂1个(60实例)=%d 增量=%d 对象增量=%d 挂3个=%d 总增量=%d" % [
		"PASS" if one - base <= 2 and three - base <= 6 else "FAIL", base, one, one - base, one_o - base_o, three, three - base])
	mmi2.queue_free()
	mmi3.queue_free()
	await process_frame

	# ③ INSTANCE_CUSTOM 做图集格偏移
	var mat := ShaderMaterial.new()
	var sh := Shader.new()
	sh.code = CUSTOM_SHADER
	mat.shader = sh
	mat.set_shader_parameter("nothing", 0)
	var mm3 := mmi.multimesh
	mm3.use_custom_data = true
	mmi.material = mat
	mmi.texture = _quad_tex()
	var offs: Array[Vector2] = [Vector2(0, 0), Vector2(0.5, 0), Vector2(0, 0.5), Vector2(0.5, 0.5)]
	var expect: Array[Color] = [Color.RED, Color.GREEN, Color.BLUE, Color.WHITE]
	for i in 60:
		mm3.set_instance_custom_data(i, Color(offs[i % 4].x, offs[i % 4].y, 0, 0))
	await process_frame
	await RenderingServer.frame_post_draw
	var shot: Image = root.get_texture().get_image()
	var hits := 0
	var seen := ""
	for g in 4:
		var i2 := g * 15 + 2
		var px := Vector2i(int(80.0 + (i2 % 10) * 40.0), int(200.0 + float(i2 / 10) * 40.0))
		var c := shot.get_pixel(px.x, px.y)
		var ok := c.r > 0.7 if g == 0 else (c.g > 0.7 if g == 1 else (c.b > 0.7 if g == 2 else (c.r > 0.7 and c.g > 0.7 and c.b > 0.7)))
		hits += 1 if ok else 0
		seen += "(%.2f,%.2f,%.2f)%s " % [c.r, c.g, c.b, "✓" if ok else "✗"]
	print("T3 INSTANCE_CUSTOM图集偏移 %s：四组命中=%d/4 采样=%s" % ["PASS" if hits >= 3 else "FAIL", hits, seen])

	# ③b 替代路径：实例颜色 rg 当图集格偏移
	var mat2 := ShaderMaterial.new()
	var sh2 := Shader.new()
	sh2.code = COLOR_SHADER
	mat2.shader = sh2
	mm3.use_custom_data = false
	mm3.use_colors = true
	mmi.material = mat2
	for i in 60:
		mm3.set_instance_color(i, Color(offs[i % 4].x, offs[i % 4].y, 0.6, 0.0))
	await process_frame
	await RenderingServer.frame_post_draw
	shot = root.get_texture().get_image()
	hits = 0
	seen = ""
	for g in 4:
		var i3 := g * 15 + 2
		var px3 := Vector2i(int(80.0 + (i3 % 10) * 40.0), int(200.0 + float(i3 / 10) * 40.0))
		var c3 := shot.get_pixel(px3.x, px3.y)
		var ok3 := (c3.r > 0.7 and c3.g < 0.3 and c3.b < 0.3) if g == 0 else ((c3.g > 0.5 and c3.r < 0.3 and c3.b < 0.3) if g == 1 else ((c3.b > 0.5 and c3.r < 0.3 and c3.g < 0.3) if g == 2 else (c3.r > 0.5 and c3.g > 0.5 and c3.b > 0.5)))
		hits += 1 if ok3 else 0
		seen += "(%.2f,%.2f,%.2f)%s " % [c3.r, c3.g, c3.b, "✓" if ok3 else "✗"]
	print("T3b 实例颜色rg当图集偏移 %s：四组命中=%d/4 采样=%s 绘制条数=%d" % ["PASS" if hits >= 3 else "FAIL", hits, seen, _dc()])

	# ③c 新建 MultiMesh、按「变换格式 → use_colors → instance_count」的顺序初始化后再试
	mmi.queue_free()
	await process_frame
	var mm6 := MultiMesh.new()
	mm6.transform_format = MultiMesh.TRANSFORM_2D
	mm6.use_colors = true
	mm6.mesh = QuadMesh.new()
	(mm6.mesh as QuadMesh).size = Vector2(24, 24)
	mm6.instance_count = 60
	for i in 60:
		mm6.set_instance_transform_2d(i, Transform2D(0.0, Vector2(80.0 + (i % 10) * 40.0, 200.0 + float(i / 10) * 40.0)))
		mm6.set_instance_color(i, Color(offs[i % 4].x, offs[i % 4].y, 0.6, 0.0))
	print("T3c 缓冲前 12 浮点=%s" % str(mm6.buffer.slice(0, 12)))
	var mmi6 := MultiMeshInstance2D.new()
	mmi6.multimesh = mm6
	mmi6.texture = _quad_tex()
	mmi6.material = mat2
	root.add_child(mmi6)
	await process_frame
	await RenderingServer.frame_post_draw
	shot = root.get_texture().get_image()
	hits = 0
	seen = ""
	for g in 4:
		var i4 := g * 15 + 2
		var px4 := Vector2i(int(80.0 + (i4 % 10) * 40.0), int(200.0 + float(i4 / 10) * 40.0))
		var c4 := shot.get_pixel(px4.x, px4.y)
		var ok4 := (c4.r > 0.5 and c4.g < 0.5 and c4.b < 0.5) if g == 0 else ((c4.g > 0.4 and c4.r < 0.5 and c4.b < 0.5) if g == 1 else ((c4.b > 0.4 and c4.r < 0.5 and c4.g < 0.5) if g == 2 else (c4.r > 0.5 and c4.g > 0.5 and c4.b > 0.5)))
		hits += 1 if ok4 else 0
		seen += "(%.2f,%.2f,%.2f)%s " % [c4.r, c4.g, c4.b, "✓" if ok4 else "✗"]
	print("T3c 新建实例颜色rg当图集偏移 %s：四组命中=%d/4 采样=%s 绘制条数=%d" % ["PASS" if hits >= 3 else "FAIL", hits, seen, _dc()])

	# ④ 2D 实例缓冲布局 + 整包上传
	var mm4 := MultiMesh.new()
	mm4.transform_format = MultiMesh.TRANSFORM_2D
	mm4.mesh = QuadMesh.new()
	mm4.use_colors = true
	mm4.use_custom_data = false
	mm4.instance_count = 2
	var xf := Transform2D(Vector2(0.6, 0.8), Vector2(-0.8, 0.6), Vector2(11.0, 22.0))
	mm4.set_instance_transform_2d(0, xf)
	mm4.set_instance_transform_2d(1, Transform2D(0.0, Vector2(33.0, 44.0)))
	mm4.set_instance_color(0, Color(0.1, 0.2, 0.3, 0.4))
	mm4.set_instance_color(1, Color(0.5, 0.6, 0.7, 0.8))
	var buf := mm4.buffer
	var fs := ""
	for f in buf:
		fs += "%.4f " % f
	var stride := buf.size() / 2
	var buf2 := mm4.buffer
	var ok_up := false
	if stride >= 4:
		buf2[stride + 0] = 55.0
		buf2[stride + 1] = 66.0
		buf2[stride + 2] = 77.0
		buf2[stride + 3] = 88.0
		mm4.buffer = buf2
		ok_up = true
	print("T4 实例缓冲 %s：每实例浮点数=%d 全部=[%s] 整包上传后实例1变换=%s 颜色=%s" % [
		"PASS" if stride > 0 else "FAIL", stride, fs.strip_edges(),
		str(mm4.get_instance_transform_2d(1)), str(mm4.get_instance_color(1))])

	# ⑤ 每步写 60 个实例变换的脚本成本（A-T3 实例写入计在玩段）
	var mm5 := _make_mm(60)
	var packed := mm5.buffer
	var t0 := Time.get_ticks_usec()
	for it in 200:
		for i in 60:
			mm5.set_instance_transform_2d(i, Transform2D(0.01 * it, Vector2(it, i)))
		mm5.buffer = mm5.buffer
	var t1 := Time.get_ticks_usec()
	var t2 := Time.get_ticks_usec()
	for it in 200:
		for i in 60:
			var o := i * (packed.size() / 60)
			packed[o + 4] = float(it)
			packed[o + 5] = float(i)
		mm5.buffer = packed
	var t3 := Time.get_ticks_usec()
	print("T5 实例写入成本：逐个set_instance_transform_2d 60个+上传=%.1fµs/步 | 直写PackedFloat32Array+上传=%.1fµs/步" % [
		float(t1 - t0) / 200.0, float(t3 - t2) / 200.0])

	# ⑥ R301 A2：烘焙单格分项成本（512×256 格 × N_BAKE 次，桌面 gl_compatibility）——
	# 取图（get_image，含等本帧渲染收尾）/ 空判三法（逐像素 / 字节数组 / get_used_rect）/
	# 写入图集 / 整张 2048² 图集上传（ImageTexture.update 的调用侧耗时）。
	var bvp := SubViewport.new()
	bvp.size = Vector2i(512, 256)
	bvp.transparent_bg = true
	bvp.disable_3d = true
	bvp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(bvp)
	var bp := Painter.new()
	bvp.add_child(bp)
	var atlas := Image.create(2048, 2048, false, Image.FORMAT_RGBA8)
	var atlas_tex := ImageTexture.create_from_image(atlas)
	var acc := {}
	var first_read := 0
	var any_a := 0
	var used := Rect2i()
	var fmt0 := 0
	for i in range(N_BAKE):
		bp.rot += 0.17
		bp.queue_redraw()
		bvp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await process_frame
		var r0 := Time.get_ticks_usec()
		var bimg: Image = bvp.get_texture().get_image()
		var r_raw := Time.get_ticks_usec()
		if i == 0:
			fmt0 = bimg.get_format()
		if bimg.is_compressed():
			bimg.decompress()
		if bimg.get_format() != Image.FORMAT_RGBA8:
			bimg.convert(Image.FORMAT_RGBA8)
		_acc(acc, "取图", r_raw - r0)
		_acc(acc, "转RGBA8", Time.get_ticks_usec() - r_raw)
		if i == 0:
			first_read = Time.get_ticks_usec() - r0
		var bw := bimg.get_width()
		var bh := bimg.get_height()
		r0 = Time.get_ticks_usec()
		var ma := 0
		var yy := 0
		while yy < bh:
			var xx := 0
			while xx < bw:
				ma = maxi(ma, bimg.get_pixel(xx, yy).a8)
				xx += 4
			yy += 4
		_acc(acc, "空判·逐像素", Time.get_ticks_usec() - r0)
		any_a = ma
		r0 = Time.get_ticks_usec()
		var bdata := bimg.get_data()
		var bstride := bw * 4
		ma = 0
		yy = 0
		while yy < bh:
			var row := yy * bstride
			var xx := 0
			while xx < bw:
				ma = maxi(ma, bdata[row + xx * 4 + 3])
				xx += 4
			yy += 4
		_acc(acc, "空判·字节数组", Time.get_ticks_usec() - r0)
		r0 = Time.get_ticks_usec()
		used = bimg.get_used_rect()
		_acc(acc, "空判·get_used_rect", Time.get_ticks_usec() - r0)
		r0 = Time.get_ticks_usec()
		atlas.blit_rect(bimg, Rect2i(0, 0, bw, bh), Vector2i(256, 256))
		_acc(acc, "写入图集", Time.get_ticks_usec() - r0)
	for i in range(N_BAKE):
		var u0 := Time.get_ticks_usec()
		atlas_tex.update(atlas)
		_acc(acc, "图集上传", Time.get_ticks_usec() - u0)
	var parts := ""
	var read_n := int((acc["取图"] as Array)[1])
	for k: String in ["取图", "转RGBA8", "空判·逐像素", "空判·字节数组", "空判·get_used_rect", "写入图集", "图集上传"]:
		var e: Array = acc[k]
		parts += " %s 均%.0f/最大%.0fµs" % [k, float(e[0]) / float(e[1]), float(e[2])]
	print("T6 烘焙单格分项成本（512×256，%d 次；视口原生格式=%d；取图首次 %dµs、除首次均%.0fµs；上传除首次均%.0fµs；最大alpha=%d，get_used_rect=%s）：%s" % [
		N_BAKE, fmt0, first_read, (float((acc["取图"] as Array)[0]) - float(first_read)) / float(read_n - 1),
		(float((acc["图集上传"] as Array)[0]) - float((acc["图集上传"] as Array)[2])) / float(read_n - 1),
		any_a, str(used), parts.strip_edges()])

	# ⑦ R301 A2：同帧连续取 4 格（4 个视口同帧出图后一口气取图）——看第一格之后的取图是否更便宜
	#（便宜 = 主要是等渲染收尾的一次性停顿，同帧批量取图摊薄；一样贵 = 每格固定开销，该分散到各帧）。
	var vps: Array[SubViewport] = [bvp]
	for i in range(3):
		var v2 := SubViewport.new()
		v2.size = Vector2i(512, 256)
		v2.transparent_bg = true
		v2.disable_3d = true
		v2.render_target_update_mode = SubViewport.UPDATE_DISABLED
		root.add_child(v2)
		var p2 := Painter.new()
		p2.rot = 0.5 * float(i + 1)
		v2.add_child(p2)
		vps.append(v2)
	await process_frame
	var acc4 := {}
	var first4 := 0
	var rest4 := 0
	for it in range(N_BAKE / 4):
		for v in vps:
			v.render_target_update_mode = SubViewport.UPDATE_ONCE
		await process_frame
		for k in range(4):
			var q0 := Time.get_ticks_usec()
			var im4: Image = vps[k].get_texture().get_image()
			var dq := Time.get_ticks_usec() - q0
			_acc(acc4, "第%d格" % (k + 1), dq)
			if k == 0:
				first4 += dq
			else:
				rest4 += dq
	var p4 := ""
	for k in range(4):
		var e4: Array = acc4["第%d格" % (k + 1)]
		p4 += " 第%d格均%.0fµs" % [k + 1, float(e4[0]) / float(e4[1])]
	print("T7 同帧连取4格（%d 批；画笔不变不重画）：四格合计均%.0fµs（首格均%.0fµs、后三格各均%.0fµs）%s" % [
		N_BAKE / 4, float(first4 + rest4) / float(N_BAKE / 4), float(first4) / float(N_BAKE / 4),
		float(rest4) / float(3 * (N_BAKE / 4)), p4])
	# 同上，但每批四个视口都真的重画（与游戏内每格新出图一致）——才是游戏里的真实批量取图成本
	first4 = 0
	rest4 = 0
	acc4 = {}
	for it in range(N_BAKE / 4):
		for v in vps:
			(v.get_child(0) as Painter).rot += 0.3
			(v.get_child(0) as Painter).queue_redraw()
			v.render_target_update_mode = SubViewport.UPDATE_ONCE
		await process_frame
		for k in range(4):
			var q0 := Time.get_ticks_usec()
			var im5: Image = vps[k].get_texture().get_image()
			var dq := Time.get_ticks_usec() - q0
			if k == 0:
				first4 += dq
			else:
				rest4 += dq
	print("T8 同帧重画后连取4格（%d 批）：四格合计均%.0fµs（首格均%.0fµs、后三格各均%.0fµs）" % [
		N_BAKE / 4, float(first4 + rest4) / float(N_BAKE / 4), float(first4) / float(N_BAKE / 4),
		float(rest4) / float(3 * (N_BAKE / 4))])
	# T9：每帧只取 1 格、取完不做任何别的（排除 T6 里逐帧单格取图偏慢是否来自帧内的空判/写图集）
	first4 = 0
	for it in range(N_BAKE):
		bp.rot += 0.3
		bp.queue_redraw()
		bvp.render_target_update_mode = SubViewport.UPDATE_ONCE
		await process_frame
		var q0 := Time.get_ticks_usec()
		var im6: Image = bvp.get_texture().get_image()
		first4 += Time.get_ticks_usec() - q0
	print("T9 每帧重画后只取1格（%d 次）：均%.0fµs" % [N_BAKE, float(first4) / float(N_BAKE)])
	quit(0)


func _acc(p_acc: Dictionary, p_key: String, p_us: int) -> void:
	var e: Array = p_acc.get(p_key, [0, 0, 0])
	e[0] += p_us
	e[1] += 1
	e[2] = maxi(int(e[2]), p_us)
	p_acc[p_key] = e
