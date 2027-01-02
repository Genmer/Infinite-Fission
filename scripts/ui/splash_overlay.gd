# scripts/ui/splash_overlay.gd
# 开屏过渡动画层：从 Godot 静态 boot_splash (#EEF3FF + Concept 2 贴纸徽标) 无缝接管，
# 播放弹性弹出 + 矢量裂变光环/星芒 + Concept 1/3 双伴随贴纸弹入 + 贴纸字标题浮现，
# 随后柔顺淡出至下方飘云主菜单。支持轻触/按键随时跳过；headless 测试默认自动卸载不阻塞。
# 零四字节 emoji（守卫 export_artifact_gate.py A12）。
class_name SplashOverlay
extends CanvasLayer

signal finished

const HERO_PATH := "res://assets/icons/splash_432.png"
const STICKER_CORE_PATH := "res://assets/icons/sticker_fission_core.png"
const STICKER_BATTLE_PATH := "res://assets/icons/sticker_battle_pop.png"

const SPLASH_LAYER := 120
const TITLE_TEXT := "无限裂变"
const SUBTITLE_TEXT := "INFINITE FISSION · 弹幕裂变"
const SKIP_HINT_TEXT := "轻触跳过"

# 无头测试显式注入口（默认 false：全部既有 headless 回归测试零扰动）
static var force_play_in_headless: bool = false

var _root: Control = null
var _hero: TextureRect = null
var _left_sticker: TextureRect = null
var _right_sticker: TextureRect = null
var _title_box: VBoxContainer = null
var _skip_label: Label = null
var _fx_layer: Control = null

var _main_tween: Tween = null
var _fade_tween: Tween = null
var _active: bool = false
var _closing: bool = false
var _elapsed: float = 0.0
var _fx_progress: float = 0.0


class _SparkRingLayer extends Control:
	var progress: float = 0.0:
		set(value):
			progress = value
			queue_redraw()

	func _draw() -> void:
		if progress <= 0.0 or progress >= 1.0:
			return
		var center := size * 0.5 + Vector2(0.0, -34.0)
		var alpha := (1.0 - progress) * 0.85
		var ease_p := 1.0 - pow(1.0 - progress, 3.0)

		# 双层矢量裂变光环（天空蓝 + 柠檬金）
		var r1 := 86.0 + ease_p * 175.0
		var r2 := 62.0 + ease_p * 128.0
		var c_blue := Color(PopPalette.PLAYER.r, PopPalette.PLAYER.g, PopPalette.PLAYER.b, alpha * 0.72)
		var c_gold := Color(PopPalette.GOLD.r, PopPalette.GOLD.g, PopPalette.GOLD.b, alpha * 0.82)
		var c_ink := Color(PopPalette.OUTLINE.r, PopPalette.OUTLINE.g, PopPalette.OUTLINE.b, alpha * 0.28)
		draw_arc(center, r1, 0.0, TAU, 48, c_blue, maxf(1.5, 6.0 * (1.0 - progress)), true)
		draw_arc(center, r2, -0.4, TAU - 0.8, 40, c_gold, maxf(1.2, 4.0 * (1.0 - progress)), true)

		# 8 颗简约扁平四角星芒沿径向弹出
		for i in range(8):
			var ang := float(i) * (TAU / 8.0) + 0.26
			var dist := 96.0 + ease_p * (145.0 + float(i % 2) * 34.0)
			var pos := center + Vector2(cos(ang), sin(ang)) * dist
			var sr := (11.0 if i % 2 == 0 else 8.0) * sin(progress * PI)
			if sr <= 0.8:
				continue
			var col: Color
			match i % 3:
				0: col = c_gold
				1: col = Color(PopPalette.SUCCESS.r, PopPalette.SUCCESS.g, PopPalette.SUCCESS.b, alpha * 0.9)
				_: col = Color(PopPalette.ENEMY.r, PopPalette.ENEMY.g, PopPalette.ENEMY.b, alpha * 0.88)
			_draw_four_point_star(pos, sr, col, c_ink)

	func _draw_four_point_star(p_center: Vector2, p_r: float, p_fill: Color, p_outline: Color) -> void:
		var inner := p_r * 0.34
		var pts := PackedVector2Array([
			p_center + Vector2(0.0, -p_r),
			p_center + Vector2(inner, -inner),
			p_center + Vector2(p_r, 0.0),
			p_center + Vector2(inner, inner),
			p_center + Vector2(0.0, p_r),
			p_center + Vector2(-inner, inner),
			p_center + Vector2(-p_r, 0.0),
			p_center + Vector2(-inner, -inner),
		])
		draw_colored_polygon(pts, p_fill)
		var closed := PackedVector2Array(pts)
		closed.append(pts[0])
		draw_polyline(closed, p_outline, 1.8, true)


func _ready() -> void:
	layer = SPLASH_LAYER
	process_mode = Node.PROCESS_MODE_ALWAYS
	if DisplayServer.get_name() == "headless" and not force_play_in_headless:
		queue_free()
		return
	_active = true
	_build_ui()
	_play_intro()


func _process(p_delta: float) -> void:
	if _active:
		_elapsed += p_delta


func _input(p_event: InputEvent) -> void:
	if not _active or _closing or _elapsed < 0.12:
		return
	var triggered := false
	if p_event is InputEventScreenTouch and (p_event as InputEventScreenTouch).pressed:
		triggered = true
	elif p_event is InputEventMouseButton and (p_event as InputEventMouseButton).pressed:
		triggered = true
	elif p_event is InputEventKey and (p_event as InputEventKey).pressed and not (p_event as InputEventKey).echo:
		triggered = true
	if triggered:
		skip()


func is_active() -> bool:
	return _active and not _closing


func hero_texture() -> Texture2D:
	return _hero.texture if _hero != null else null


func left_sticker_texture() -> Texture2D:
	return _left_sticker.texture if _left_sticker != null else null


func right_sticker_texture() -> Texture2D:
	return _right_sticker.texture if _right_sticker != null else null


func skip() -> void:
	if not _active or _closing:
		return
	_closing = true
	if _main_tween != null and _main_tween.is_valid():
		_main_tween.kill()
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.set_parallel(true)
	if _root != null:
		_fade_tween.tween_property(_root, "modulate:a", 0.0, 0.18).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	if _hero != null:
		_fade_tween.tween_property(_hero, "scale", Vector2(1.05, 1.05), 0.18)
	_fade_tween.chain().tween_callback(_finish_and_free)


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "SplashRoot"
	_root.theme = StickerTheme.theme()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	# 1. 与 Godot 静态 boot_splash 及 MenuScreen 完全同色的晴空底 #EEF3FF
	var bg := ColorRect.new()
	bg.name = "SplashBg"
	bg.color = PopPalette.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bg)

	# 2. 低对比飘云层，衔接主菜单 CloudBackdrop
	var clouds := CloudBackdrop.new()
	clouds.name = "SplashClouds"
	clouds.base_z = 0
	clouds.modulate = Color(1.0, 1.0, 1.0, 0.85)
	_root.add_child(clouds)

	# 3. 矢量裂变光环与四角星芒层
	var ring := _SparkRingLayer.new()
	ring.name = "SplashFxLayer"
	ring.set_anchors_preset(Control.PRESET_FULL_RECT)
	ring.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_fx_layer = ring
	_root.add_child(ring)

	# 4. 伴随贴纸（Concept 1 左 / Concept 3 右）：初始隐藏，随主徽标弹性弹出
	_left_sticker = TextureRect.new()
	_left_sticker.name = "SplashStickerCore"
	_left_sticker.texture = _load_tex(STICKER_CORE_PATH)
	_left_sticker.anchor_left = 0.5
	_left_sticker.anchor_right = 0.5
	_left_sticker.anchor_top = 0.5
	_left_sticker.anchor_bottom = 0.5
	_left_sticker.offset_left = -212.0
	_left_sticker.offset_right = -124.0
	_left_sticker.offset_top = -102.0
	_left_sticker.offset_bottom = -14.0
	_left_sticker.pivot_offset = Vector2(44.0, 44.0)
	_left_sticker.rotation = -0.22
	_left_sticker.scale = Vector2.ZERO
	_left_sticker.modulate.a = 0.0
	_left_sticker.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_left_sticker.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_left_sticker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_left_sticker)

	_right_sticker = TextureRect.new()
	_right_sticker.name = "SplashStickerBattle"
	_right_sticker.texture = _load_tex(STICKER_BATTLE_PATH)
	_right_sticker.anchor_left = 0.5
	_right_sticker.anchor_right = 0.5
	_right_sticker.anchor_top = 0.5
	_right_sticker.anchor_bottom = 0.5
	_right_sticker.offset_left = 124.0
	_right_sticker.offset_right = 212.0
	_right_sticker.offset_top = -102.0
	_right_sticker.offset_bottom = -14.0
	_right_sticker.pivot_offset = Vector2(44.0, 44.0)
	_right_sticker.rotation = 0.22
	_right_sticker.scale = Vector2.ZERO
	_right_sticker.modulate.a = 0.0
	_right_sticker.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_right_sticker.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_right_sticker.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_right_sticker)

	# 5. 中央主徽标（Concept 2 简约哨兵-9 贴纸）：首帧保持 scale=1 无缝接管静态闪屏
	_hero = TextureRect.new()
	_hero.name = "SplashHero"
	_hero.texture = _load_tex(HERO_PATH)
	_hero.anchor_left = 0.5
	_hero.anchor_right = 0.5
	_hero.anchor_top = 0.5
	_hero.anchor_bottom = 0.5
	_hero.offset_left = -140.0
	_hero.offset_right = 140.0
	_hero.offset_top = -174.0
	_hero.offset_bottom = 106.0
	_hero.pivot_offset = Vector2(140.0, 140.0)
	_hero.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_hero.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_hero.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_hero)

	# 6. 标题贴纸字（无限裂变 + 英文副标）
	_title_box = VBoxContainer.new()
	_title_box.name = "SplashTitleBox"
	_title_box.anchor_left = 0.5
	_title_box.anchor_right = 0.5
	_title_box.anchor_top = 0.5
	_title_box.anchor_bottom = 0.5
	_title_box.offset_left = -220.0
	_title_box.offset_right = 220.0
	_title_box.offset_top = 146.0
	_title_box.offset_bottom = 248.0
	_title_box.add_theme_constant_override("separation", 6)
	_title_box.modulate.a = 0.0
	_title_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_title_box)

	var letters := HBoxContainer.new()
	letters.alignment = BoxContainer.ALIGNMENT_CENTER
	letters.add_theme_constant_override("separation", 6)
	letters.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_box.add_child(letters)
	for i in range(TITLE_TEXT.length()):
		var lbl := Label.new()
		var fill := PopPalette.PLAYER if i % 2 == 0 else PopPalette.ENEMY
		StickerTheme.label_sticker(lbl, 44, fill, 7, Color.WHITE, true)
		lbl.text = TITLE_TEXT[i]
		lbl.mouse_filter = Control.MOUSE_FILTER_IGNORE
		letters.add_child(lbl)

	var sub := Label.new()
	StickerTheme.label_sticker(sub, 16, PopPalette.INK_SOFT, 2, Color.WHITE, true)
	sub.text = SUBTITLE_TEXT
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	sub.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title_box.add_child(sub)

	# 7. 底部轻触跳过提示（预留手势条安全间距）
	_skip_label = Label.new()
	_skip_label.name = "SplashSkipHint"
	StickerTheme.label_sticker(_skip_label, 14, PopPalette.INK_SOFT, 2, Color.WHITE, false)
	_skip_label.text = SKIP_HINT_TEXT
	_skip_label.anchor_left = 0.5
	_skip_label.anchor_right = 0.5
	_skip_label.anchor_top = 1.0
	_skip_label.anchor_bottom = 1.0
	_skip_label.offset_left = -120.0
	_skip_label.offset_right = 120.0
	_skip_label.offset_top = -92.0
	_skip_label.offset_bottom = -64.0
	_skip_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_skip_label.modulate.a = 0.65
	_skip_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_skip_label)


func _play_intro() -> void:
	var base_title_top := _title_box.offset_top
	var base_title_bottom := _title_box.offset_bottom
	_title_box.offset_top = base_title_top + 18.0
	_title_box.offset_bottom = base_title_bottom + 18.0
	var base_hero_top := _hero.offset_top
	var base_hero_bottom := _hero.offset_bottom

	_main_tween = create_tween()
	# 0.00s - 0.06s：无缝定格承接静态 boot_splash
	_main_tween.tween_interval(0.06)

	# 0.06s - 0.52s：主徽标弹性弹出 + 矢量裂变光环星芒扩散
	_main_tween.tween_callback(_start_fx_burst)
	_main_tween.tween_property(_hero, "scale", Vector2(1.13, 1.13), 0.17) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	_main_tween.parallel().tween_property(_hero, "rotation", -0.09, 0.14) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_main_tween.tween_property(_hero, "scale", Vector2.ONE, 0.20) \
		.set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
	_main_tween.parallel().tween_property(_hero, "rotation", 0.03, 0.16) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_main_tween.tween_property(_hero, "rotation", 0.0, 0.10) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	# 并行：双伴随贴纸与标题上浮弹入（0.22s 起）
	var pop_tween := create_tween()
	pop_tween.tween_interval(0.22)
	pop_tween.tween_property(_left_sticker, "scale", Vector2(1.08, 1.08), 0.20) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	pop_tween.parallel().tween_property(_left_sticker, "modulate:a", 1.0, 0.14)
	pop_tween.parallel().tween_property(_right_sticker, "scale", Vector2(1.08, 1.08), 0.20) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	pop_tween.parallel().tween_property(_right_sticker, "modulate:a", 1.0, 0.14)
	pop_tween.parallel().tween_property(_title_box, "modulate:a", 1.0, 0.24)
	pop_tween.parallel().tween_property(_title_box, "offset_top", base_title_top, 0.28) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	pop_tween.parallel().tween_property(_title_box, "offset_bottom", base_title_bottom, 0.28) \
		.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	pop_tween.tween_property(_left_sticker, "scale", Vector2.ONE, 0.14) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	pop_tween.parallel().tween_property(_right_sticker, "scale", Vector2.ONE, 0.14) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)

	# 停留展示（轻微悬浮呼吸）
	_main_tween.tween_property(_hero, "offset_top", base_hero_top - 7.0, 0.36) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_main_tween.parallel().tween_property(_hero, "offset_bottom", base_hero_bottom - 7.0, 0.36) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_main_tween.tween_property(_hero, "offset_top", base_hero_top, 0.34) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_main_tween.parallel().tween_property(_hero, "offset_bottom", base_hero_bottom, 0.34) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	# 柔顺淡出至下方飘云主菜单
	_main_tween.tween_callback(func() -> void: _closing = true)
	_main_tween.tween_property(_root, "modulate:a", 0.0, 0.36) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN_OUT)
	_main_tween.parallel().tween_property(_hero, "scale", Vector2(1.06, 1.06), 0.36) \
		.set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
	_main_tween.tween_callback(_finish_and_free)


func _start_fx_burst() -> void:
	if _fx_layer == null:
		return
	var fx_tween := create_tween()
	fx_tween.tween_method(func(v: float) -> void:
		_fx_progress = v
		if is_instance_valid(_fx_layer):
			(_fx_layer as _SparkRingLayer).progress = v
	, 0.0, 1.0, 0.68).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)


func _finish_and_free() -> void:
	if not _active:
		return
	_active = false
	_closing = true
	finished.emit()
	queue_free()


func _exit_tree() -> void:
	if _main_tween != null and _main_tween.is_valid():
		_main_tween.kill()
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()


func _load_tex(p_path: String) -> Texture2D:
	if ResourceLoader.exists(p_path):
		var res := load(p_path)
		if res is Texture2D:
			return res as Texture2D
	var img := Image.load_from_file(ProjectSettings.globalize_path(p_path))
	if img != null and not img.is_empty():
		return ImageTexture.create_from_image(img)
	return null
