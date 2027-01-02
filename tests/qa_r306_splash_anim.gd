# tests/qa_r306_splash_anim.gd（开屏过渡动画 + 简约贴纸 Concept 1/2/3 集成验收）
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
	print("══════════ Infinite Fission · R306 开屏动画与贴纸集成验收 ══════════")
	await process_frame
	var pass_a: Array = []
	var fail_a: Array = []

	# 1. 默认 headless 启动：开屏动画自卸载，boot_ready/MENU 不受阻塞
	var main_scene: PackedScene = load("res://scenes/main.tscn")
	var gl: Node = main_scene.instantiate()
	root.add_child(gl)
	await process_frame
	await process_frame
	_check("a1 默认 headless 启动 boot_ready=true", bool(gl.get("boot_ready")),
		"boot_ready=%s" % str(gl.get("boot_ready")), pass_a, fail_a)
	_check("a2 默认 headless 启动 state==MENU", int(gl.get("state")) == GameConst.GameStatus.MENU,
		"state=%s" % str(gl.get("state")), pass_a, fail_a)
	_check("a3 默认 headless 下 SplashOverlay 自动卸载", gl.get("splash_overlay") == null,
		"splash=%s" % str(gl.get("splash_overlay")), pass_a, fail_a)

	# 2. MenuScreen 伴随贴纸（Concept 1 左 / Concept 3 右）存在且不拦截点击
	var ms: Node = gl.get("menu_screen")
	var st_left: TextureRect = ms.find_child("StickerFissionCore", true, false) as TextureRect if ms != null else null
	var st_right: TextureRect = ms.find_child("StickerBattlePop", true, false) as TextureRect if ms != null else null
	var mascot: TextureRect = ms.find_child("Sentinel9", true, false) as TextureRect if ms != null else null
	_check("a4 MenuScreen 包含左伴随贴纸 StickerFissionCore 且纹理有效",
		st_left != null and st_left.texture != null and st_left.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"left=%s" % str(st_left), pass_a, fail_a)
	_check("a5 MenuScreen 包含右伴随贴纸 StickerBattlePop 且纹理有效",
		st_right != null and st_right.texture != null and st_right.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"right=%s" % str(st_right), pass_a, fail_a)
	_check("a6 MenuScreen 主吉祥物 Sentinel9 锚位未偏移",
		mascot != null and absf(mascot.offset_left - (-50.0)) < 0.1 and absf(mascot.offset_right - 50.0) < 0.1,
		"mascot=%s" % str(mascot), pass_a, fail_a)

	# 3. GameOverScreen 顶徽章按胜负切换 Concept 1 / Concept 3
	var gos: GameOverScreen = gl.get("game_over_screen") as GameOverScreen
	var badge: TextureRect = gos.find_child("ReportBadge", true, false) as TextureRect if gos != null else null
	var victory_path := ""
	var defeat_path := ""
	if gos != null and badge != null:
		gos.show_victory(false)
		victory_path = badge.texture.resource_path if badge.texture != null else ""
		gos.show_summary()
		defeat_path = badge.texture.resource_path if badge.texture != null else ""
	_check("a7 GameOverScreen 通关显示 Concept 1 裂变球贴纸",
		victory_path == "res://assets/icons/sticker_fission_core.png",
		"victory_path=%s" % victory_path, pass_a, fail_a)
	_check("a8 GameOverScreen 失败显示 Concept 3 对战贴纸",
		defeat_path == "res://assets/icons/sticker_battle_pop.png",
		"defeat_path=%s" % defeat_path, pass_a, fail_a)
	_check("a9 GameOverScreen 徽章水平居中（x=242, w=96）",
		badge != null and absf(badge.position.x - 242.0) < 0.1 and absf(badge.size.x - 96.0) < 0.1,
		"pos=%s size=%s" % [str(badge.position) if badge != null else "null", str(badge.size) if badge != null else "null"],
		pass_a, fail_a)

	# 4. 强制播放 SplashOverlay：层级/三贴图/skip() 淡出发射 finished 并自释放
	SplashOverlay.force_play_in_headless = true
	var splash := SplashOverlay.new()
	var finished_flag := [false]
	splash.finished.connect(func() -> void: finished_flag[0] = true)
	root.add_child(splash)
	await process_frame
	_check("a10 SplashOverlay layer==120 且激活", splash.layer == 120 and splash.is_active(),
		"layer=%d active=%s" % [splash.layer, str(splash.is_active())], pass_a, fail_a)
	_check("a11 SplashOverlay 三张贴图（Concept 2/1/3）均加载成功",
		splash.hero_texture() != null and splash.left_sticker_texture() != null and splash.right_sticker_texture() != null,
		"hero=%s l=%s r=%s" % [str(splash.hero_texture()), str(splash.left_sticker_texture()), str(splash.right_sticker_texture())],
		pass_a, fail_a)
	splash.skip()
	var deadline := Time.get_ticks_msec() + 1500
	while not finished_flag[0] and Time.get_ticks_msec() < deadline:
		await process_frame
	await process_frame
	_check("a12 SplashOverlay skip() 触发 finished 并自动释放",
		finished_flag[0] and not is_instance_valid(splash),
		"finished=%s valid=%s" % [str(finished_flag[0]), str(is_instance_valid(splash))], pass_a, fail_a)
	SplashOverlay.force_play_in_headless = false

	gl.queue_free()
	await process_frame
	print("验收汇总：%d/%d 通过" % [pass_a.size(), pass_a.size() + fail_a.size()])
	quit(1 if fail_a.size() > 0 else 0)
