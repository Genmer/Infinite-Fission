# tests/qa_r296_splash.gd（R296 启动闪屏接线——引擎默认机器人图标换自有资产）
extends SceneTree


func _initialize() -> void:
	_run()


func _check(p_name: String, p_ok: bool, p_detail: String, p_pass: Array, p_fail: Array) -> void:
	if p_ok:
		p_pass.append(1)
		print("  PASS | %s" % p_name)
	else:
		p_fail.append(1)
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _run() -> void:
	print("══════════ Infinite Fission · R296 启动闪屏接线（boot_splash/config icon） ══════════")
	await process_frame
	var pass_a: Array = []
	var fail_a: Array = []
	var splash_path := String(ProjectSettings.get_setting("application/boot_splash/image", ""))
	_check("a1 boot_splash/image 已设", splash_path != "", "got=%s" % splash_path, pass_a, fail_a)
	_check("a2 boot_splash/show_image=true",
		bool(ProjectSettings.get_setting("application/boot_splash/show_image", false)),
		"got=%s" % str(ProjectSettings.get_setting("application/boot_splash/show_image", null)), pass_a, fail_a)
	var icon_path := String(ProjectSettings.get_setting("application/config/icon", ""))
	_check("a3 config/icon 已设", icon_path != "", "got=%s" % icon_path, pass_a, fail_a)
	_check("a4 闪屏文件在盘", splash_path != "" and FileAccess.file_exists(splash_path),
		"path=%s" % splash_path, pass_a, fail_a)
	var tex: Texture2D = load(splash_path) if splash_path != "" else null
	_check("a5 闪屏可加载且 432×432",
		tex != null and tex.get_width() == 432 and tex.get_height() == 432,
		"tex=%s size=%s" % [str(tex), str(Vector2i(tex.get_width(), tex.get_height()) if tex != null else Vector2i.ZERO)], pass_a, fail_a)
	var bg := ProjectSettings.get_setting("application/boot_splash/bg_color", null) as Color
	_check("a6 闪屏底色=晴空糖果底 #EEF3FF（238,243,255）",
		bg != null and absf(bg.r8 - 238) <= 1 and absf(bg.g8 - 243) <= 1 and absf(bg.b8 - 255) <= 1,
		"bg=%s" % str(bg), pass_a, fail_a)
	var sp_img: Image = Image.load_from_file(ProjectSettings.globalize_path(splash_path))
	var corners_ok := sp_img != null and sp_img.get_width() == 432 and sp_img.get_height() == 432 \
		and sp_img.get_pixel(0, 0).a == 0.0 and sp_img.get_pixel(431, 0).a == 0.0 \
		and sp_img.get_pixel(0, 431).a == 0.0 and sp_img.get_pixel(431, 431).a == 0.0
	_check("a7 闪屏四角严格透明（全面屏无缝衔接）", corners_ok,
		"img=%s" % str(sp_img), pass_a, fail_a)
	var fg_path := "res://assets/icons/icon_fg_432.png"
	var fg_img: Image = Image.load_from_file(ProjectSettings.globalize_path(fg_path))
	var fg_ok := false
	var fg_rect := Rect2i()
	if fg_img != null and fg_img.get_width() == 432 and fg_img.get_height() == 432:
		fg_rect = fg_img.get_used_rect()
		fg_ok = fg_rect.position.x >= 84 and fg_rect.position.y >= 84 \
			and fg_rect.end.x <= 348 and fg_rect.end.y <= 348
	_check("a8 自适应前景非透明区落在中心 264×264 安全区（[84..348]）", fg_ok,
		"used=%s" % str(fg_rect), pass_a, fail_a)
	var st1_tex: Texture2D = load("res://assets/icons/sticker_fission_core.png")
	var st3_tex: Texture2D = load("res://assets/icons/sticker_battle_pop.png")
	var st_ok := st1_tex != null and st1_tex.get_width() == 256 and st1_tex.get_height() == 256 \
		and st3_tex != null and st3_tex.get_width() == 256 and st3_tex.get_height() == 256
	_check("a9 局内贴纸（Concept 1/3）可加载且 256×256", st_ok,
		"st1=%s st3=%s" % [str(st1_tex), str(st3_tex)], pass_a, fail_a)
	print("验收汇总：%d/%d 通过" % [pass_a.size(), pass_a.size() + fail_a.size()])
	quit(1 if fail_a.size() > 0 else 0)
