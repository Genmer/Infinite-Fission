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
	_check("a6 闪屏底色=藏青主色（50,81,107）",
		bg != null and absf(bg.r8 - 50) <= 1 and absf(bg.g8 - 81) <= 1 and absf(bg.b8 - 107) <= 1,
		"bg=%s" % str(bg), pass_a, fail_a)
	print("验收汇总：%d/%d 通过" % [pass_a.size(), pass_a.size() + fail_a.size()])
	quit(1 if fail_a.size() > 0 else 0)
