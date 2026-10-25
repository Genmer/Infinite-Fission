# scripts/ui/boss_bar.gd
# M-16 BossBar（架构 §1.4/§2.1 事件表）：Boss 血条——订阅 boss_spawned 登场 /
# enemy_killed（Boss 死亡）隐藏；每帧从 Boss 实例拉取 HP 比例。
# 方向 C：白圆角条 + 珊瑚填充 + Boss 小脸标 + 相位点 + 登场预警横幅（lore 文案）。
# process_mode = ALWAYS（暂停期间可见）。
class_name BossBar
extends CanvasLayer

var boss: Node2D = null                       # 当前 Boss 引用（boss_spawned 注入）

var _root: Control = null
var _fill: Panel = null                       # 填充（displayed_pct 口径：size.x / BAR_SIZE.x）
var _fill_style: StyleBoxFlat = null
var _frame: Panel = null                      # 描边框（叠在填充上方——中心镂空只画边）
var _name_label: Label = null
var _face_icon: TextureRect = null            # Boss 小脸标（分型贴图复用）
var _phase_dots: Array[TextureRect] = []      # 相位点（Boss 阶段 1/2）
var _banner: Label = null                     # 登场预警横幅
var _banner_left: float = 0.0                 # 横幅剩余展示（raw 通道）
var _last_phase: int = 0                      # 相位点脏检查（避免每帧换贴图）
# E6 打击反馈（self-evolution）：受击端闪 + 血条后缘白闪残影
var _hurt_flash: float = 0.0                  # 受击闪光剩余（raw 通道衰减）
var _displayed_pct: float = 1.0               # 平滑跟随的显示比例（快落后追真实值）
var _poise_fill: Panel = null                 # 韧性条（R23 P3：受击积累→硬直打断可视化）
var _poise_style: StyleBoxFlat = null
var _ghost_fill: Panel = null                 # E6 白色残影段（本次掉血量速读）
var _last_pct: float = 1.0                    # E6 上一帧 HP 比例（掉血检测）

const BAR_SIZE := Vector2(560.0, 24.0)   # R294 细条抬厚 18→24（bar 底 178+poise 底 189 < TB 让位 y190）
const BAR_POS := Vector2(80.0, 154.0)
const BANNER_TIME := 2.2                      # 预警横幅展示时长 s
const BANNER_FADE := 0.35                     # 末段淡出 s
const HURT_FLASH_TIME := 0.12                 # E6 受击白闪时长 s

# ── R294 降档画布 CanvasLayer 补偿（同 hud.gd——BAR 560 宽 > 540 画布，无补偿必右溢） ──
var _boost_scale: float = 1.0                 # 当前层补偿比例（1=未补偿；_apply_safe_area 换算用）
var _boost_canvas: Vector2 = Vector2.ZERO     # 补偿画布域缓存（Root 尺寸托底用）


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	# R195 适配：安全区接入（底座组 SafeAreaHelper 单点引用，不复写）。守卫外
	# （桌面窗口化/headless）insets 恒零 → offset 写 0 = 默认窗逐位恒等；真机延迟
	# ≥1 帧重读兜首帧 transform 未定型，size_changed/重获焦点由 helper 重放回调。
	_apply_safe_area()
	if SafeAreaHelper.enabled(get_window()):          # 守卫外恒零→零协程悬挂（headless 全绿面）
		_apply_safe_area_deferred()                # 真值环境延迟重读（SafeAreaHelper 契约）
	SafeAreaHelper.bind_reread(get_window(), _on_window_reread)
	EventBus.boss_spawned.connect(_on_boss_spawned)
	EventBus.enemy_killed.connect(_on_enemy_killed)
	EventBus.state_changed.connect(_on_state_changed)
	EventBus.boss_phase_changed.connect(_on_boss_phase_changed)   # C15(R199)：相位点点亮


func _apply_safe_area() -> void:
	# R195 安全区应用（消费式契约=SafeAreaHelper.insets 注释）：根 FULL_RECT
	# offset 左/上取正、右/下取负；血条组左上锚随根让位，banner 全宽拉伸随根域。
	# 仅 realize/size_changed/焦点事件驱动，非每帧路径（R188 纪律）。
	# R294：insets 是画布 px，层补偿下 Root 位移/尺寸是设计 px——×(1/scale) 换算；
	# 补偿态 FULL_RECT 锚式尺寸会缩回画布域，Root 须显式铺设计域（画布÷scale——
	# banner 全宽锚随 Root 满画布宽；custom_minimum_size 不上抬锚式尺寸，4.3 实测）。
	var ins := SafeAreaHelper.insets(get_window())
	var k := 1.0 / _boost_scale if _boost_scale > 0.0 else 1.0
	_root.offset_left = ins.position.x * k
	_root.offset_top = ins.position.y * k
	_root.offset_right = -ins.size.x * k
	_root.offset_bottom = -ins.size.y * k
	if _boost_scale > 0.0 and not is_equal_approx(_boost_scale, 1.0):
		_root.position = Vector2(ins.position.x * k, ins.position.y * k)
		_root.size = _boost_canvas / _boost_scale - Vector2(
			(ins.position.x + ins.size.x) * k, (ins.position.y + ins.size.y) * k)


func _on_window_reread() -> void:
	# R294 修轮：窗口事件链先刷补偿画布快照再放安全区（直调路径信任传入画布——与
	# hud 同款，r294_ui_fix c2 注入臂契约 + r289_r2 540 视口双绿锚）。
	if _boost_scale > 0.0 and not is_equal_approx(_boost_scale, 1.0) \
			and get_window() != null and _root != null:
		var live := Vector2(SafeAreaHelper.canvas_size(get_window()))
		if live.x > 0.0 and live != _boost_canvas:
			_boost_canvas = live
			_root.custom_minimum_size = live / _boost_scale
	_apply_safe_area()


func _apply_boost_canvas(p_canvas: Vector2, p_scale: float) -> void:
	# R294 boost 应用器调口（生产=canvas_size() 真值、测试=注入）。层补偿：scale≠1 时
	# 720 设计域（BAR_POS/BAR_SIZE/fill 几何零改动）映回画布宽，Root 显式铺画布÷t.z；
	# scale==1 复位锚式 FULL_RECT。幂等。
	_boost_scale = p_scale
	_boost_canvas = p_canvas
	var on := p_scale > 0.0 and not is_equal_approx(p_scale, 1.0)
	scale = Vector2(p_scale, p_scale) if on else Vector2.ONE
	if _root != null:
		_root.custom_minimum_size = (p_canvas / p_scale) if on else Vector2.ZERO
	_apply_safe_area()


func _apply_safe_area_deferred() -> void:
	# realize 后延迟 ≥1 帧重读（首帧查询为未 realize 真值——SafeAreaHelper 契约）；
	# 协程即发即续，不阻塞 _ready（调用方已守卫 enabled 才进来；二次应用幂等）
	await SafeAreaHelper.read_deferred(get_window())
	_apply_safe_area()


func tick(p_raw_delta: float) -> void:
	# 每帧拉取 Boss HP 比例 + 相位点刷新 + 横幅衰减（⑧ UI 阶段，raw 通道）
	if boss == null or not is_instance_valid(boss):
		return
	# C15(R199)：相位点每帧跟随 Boss 实际阶段（脏检查在 _sync_phase 内——无跨越零贴图
	# 写）。此前 _sync_phase 全仓零调用、相位点恒空心环；_on_boss_spawned 置
	# _last_phase=-1 后的首次刷新即由本行走通
	var bp_v: Variant = boss.get("boss_phase")
	_sync_phase(int(bp_v) if bp_v != null else 1)
	var max_hp: float = boss.get("max_hp")
	var hp: float = boss.get("hp")
	var pct := 0.0 if max_hp <= 0.0 else clampf(hp / max_hp, 0.0, 1.0)
	# E6 掉血检测（每帧 HP 观测——打一下闪一下；回血不上闪）
	if pct < _last_pct - 0.0005 and _hurt_flash <= 0.0:
		_hurt_flash = HURT_FLASH_TIME
	_last_pct = pct
	# E6 血条打击反馈：显示比例以 12/s 追真实值——掉血瞬间「白残影段」留在原位
	#（白条更短=本次实际打掉的量，速读 DPS；追上后残影消失）
	if _displayed_pct < pct or _displayed_pct - pct < 0.003:
		_displayed_pct = pct
	else:
		_displayed_pct = maxf(_displayed_pct - 0.4 * p_raw_delta, pct)
	var ghost_w := BAR_SIZE.x * (_displayed_pct - pct)
	_fill.size = Vector2(BAR_SIZE.x * pct, BAR_SIZE.y)
	if _frame != null and _ghost_fill != null:
		_ghost_fill.visible = ghost_w > 1.0
		_ghost_fill.position = Vector2(BAR_POS.x + BAR_SIZE.x * pct, BAR_POS.y)
		_ghost_fill.size = Vector2(maxf(ghost_w, 0.0), BAR_SIZE.y)
	# 受击端闪：掉血瞬间填充条白化 0.12s（快速衰减回珊瑚色）
	if _hurt_flash > 0.0:
		_hurt_flash = maxf(_hurt_flash - p_raw_delta, 0.0)
		var k := _hurt_flash / HURT_FLASH_TIME
		_fill_style.bg_color = PopPalette.ENEMY.lerp(Color.WHITE, 0.75 * k)
		_face_icon.modulate = Color(1.0 + 0.5 * k, 1.0 + 0.3 * k, 1.0 + 0.3 * k)
	elif _face_icon.modulate != Color.WHITE:
		_fill_style.bg_color = PopPalette.ENEMY
		_face_icon.modulate = Color.WHITE
	# R23 韧性条同步（poise_max 0 = 未启用隐藏；比例 = 积累/上限）
	var pmax: float = float(boss.get("poise_max")) if boss.get("poise_max") != null else 0.0
	if _poise_fill != null:
		_poise_fill.visible = pmax > 0.0
		if pmax > 0.0:
			var pratio := clampf(float(boss.get("poise")) / pmax, 0.0, 1.0)
			_poise_fill.size = Vector2(BAR_SIZE.x * 0.6 * pratio, 8.0)   # R294 细条抬厚 5→8
	if _banner_left > 0.0:
		_banner_left = maxf(_banner_left - p_raw_delta, 0.0)
		if _banner_left <= 0.0:
			_banner.visible = false
		elif _banner_left < BANNER_FADE:
			_banner.modulate.a = _banner_left / BANNER_FADE


func displayed_pct() -> float:
	# 测试观测口
	if _fill == null or BAR_SIZE.x <= 0.0:
		return 0.0
	return _fill.size.x / BAR_SIZE.x


func is_visible_bar() -> bool:
	return _root.visible


func _on_boss_spawned(p_enemy: Node2D) -> void:
	# Boss 登场（HUD 血条/GameFeel——架构 §2.1 事件表）+ 预警横幅
	boss = p_enemy
	_name_label.text = str(p_enemy.get("data").get("display_name")) if p_enemy.get("data") != null else "BOSS"
	_root.visible = true
	_last_phase = -1
	_displayed_pct = 1.0
	tick(0.0)
	_show_banner(Lore.boss_warning(_name_label.text))



func _on_enemy_killed(p_enemy: Node2D) -> void:
	# Boss 死亡 → 隐藏
	if p_enemy == boss:
		boss = null
		_root.visible = false


func _on_state_changed(p_state: int) -> void:
	# 回 MENU/GAME_OVER 时收起（新一局由 boss_spawned 重新唤起）
	if p_state == GameConst.GameStatus.MENU or p_state == GameConst.GameStatus.GAME_OVER:
		boss = null
		_root.visible = false
		_banner.visible = false
		_banner_left = 0.0


func _on_boss_phase_changed(p_phase: int, p_enraged: bool) -> void:
	# C15(R199)：相位切换/狂暴广播 → 相位点同步（发信点 enemy.gd:1015/:1018/:1040，
	# 此前全仓唯一消费在 game_loop 音效侧）。狂暴广播 phase=0 是音效侧区分口径，而狂暴
	# 仅在阶段 3 入段后发生（enemy._enter_boss_phase ≥3 分支）——按 3 同步防相位点回灭
	_sync_phase(3 if p_enraged else p_phase)


# ── 程序化 UI 组装（方向 C 贴纸风） ────────────────────────────────
func _build_ui() -> void:
	_root = Control.new()
	_root.name = "BossBarRoot"
	_root.theme = StickerTheme.theme()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.visible = false
	add_child(_root)

	# Boss 小脸标（聚合体贴图缩小复用）
	_face_icon = TextureRect.new()
	_face_icon.name = "BossFace"
	_face_icon.texture = TextureFactory.enemy_tex(&"boss")
	_face_icon.position = Vector2(20.0, 112.0)
	_face_icon.custom_minimum_size = Vector2(56.0, 56.0)
	_face_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_face_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_face_icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_face_icon)

	# 名字（贴纸字：藏青字 + 白描边）
	_name_label = StickerTheme.label_sticker(Label.new(), 18, PopPalette.INK, 8, Color.WHITE, true)
	_name_label.name = "BossName"
	_name_label.text = "BOSS"
	_name_label.position = Vector2(84.0, 126.0)
	_root.add_child(_name_label)

	# 血条：填充在下、描边框叠上（displayed_pct 语义：fill.size.x = BAR_SIZE.x × pct）
	_fill = Panel.new()
	_fill.name = "Fill"
	_fill_style = StyleBoxFlat.new()
	_fill_style.bg_color = PopPalette.ENEMY
	_fill_style.set_corner_radius_all(9)
	_fill.add_theme_stylebox_override("panel", _fill_style)
	_fill.position = BAR_POS
	_fill.size = BAR_SIZE
	_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_fill)
	# E6 白色残影段（填充与描边之间——掉血瞬间的「刚打掉的量」速读）
	_ghost_fill = Panel.new()
	_ghost_fill.name = "GhostFill"
	var ghost_style := StyleBoxFlat.new()
	ghost_style.bg_color = Color(1.0, 1.0, 1.0, 0.85)
	ghost_style.set_corner_radius_all(9)
	_ghost_fill.add_theme_stylebox_override("panel", ghost_style)
	_ghost_fill.position = BAR_POS
	_ghost_fill.size = Vector2.ZERO
	_ghost_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_fill.show_behind_parent = false
	_root.add_child(_ghost_fill)
	_root.move_child(_ghost_fill, _root.get_children().find(_frame))
	_frame = Panel.new()
	_frame.name = "Frame"
	var frame_style := StyleBoxFlat.new()
	frame_style.bg_color = Color(0.0, 0.0, 0.0, 0.0)
	frame_style.draw_center = false
	frame_style.border_color = PopPalette.OUTLINE
	frame_style.set_border_width_all(3)
	frame_style.set_corner_radius_all(11)
	_frame.add_theme_stylebox_override("panel", frame_style)
	_frame.position = BAR_POS
	_frame.size = BAR_SIZE
	_frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_frame)
	# R23 韧性条（血条下方 60% 宽金条：受击积累满 → 硬直打断——压制窗口可视化）
	_poise_fill = Panel.new()
	_poise_fill.name = "PoiseFill"
	_poise_style = StyleBoxFlat.new()
	_poise_style.bg_color = PopPalette.XP
	_poise_style.set_corner_radius_all(4)
	_poise_fill.add_theme_stylebox_override("panel", _poise_style)
	_poise_fill.position = BAR_POS + Vector2(0.0, BAR_SIZE.y + 3.0)   # 底沿 189 < TB 让位 y190（7px 档抬厚后越界 3px）
	_poise_fill.size = Vector2(0.0, 8.0)          # R294 同 tick 口径（首帧前一致）
	_poise_fill.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(_poise_fill)

	# 相位点（阶段 1/2：空心 → 实心葡萄紫）
	for i in range(2):
		var dot := TextureRect.new()
		dot.name = "PhaseDot%d" % i
		dot.texture = TextureFactory.ring_tex(PopPalette.INK_SOFT, 28, 3.5)
		dot.position = Vector2(BAR_POS.x + BAR_SIZE.x - 72.0 + 26.0 * float(i), BAR_POS.y - 6.0)
		dot.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_root.add_child(dot)
		_phase_dots.append(dot)

	# 登场预警横幅（果冻 pop）
	# R195 适配分区：全宽标签拉伸锚（anchor_l=0/anchor_r=1、y 不变；720×1280 恒等，
	# 宽视口下满宽居中——全库第 11 处全宽标签）
	_banner = StickerTheme.label_sticker(Label.new(), 34, PopPalette.ENEMY, 12, Color.WHITE, true)
	_banner.name = "BossBanner"
	_banner.text = ""
	_banner.anchor_right = 1.0
	_banner.offset_left = 0.0
	_banner.offset_right = 0.0
	_banner.offset_top = 336.0
	_banner.offset_bottom = 382.0
	_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_banner.visible = false
	_root.add_child(_banner)


func _sync_phase(p_phase: int) -> void:
	# 相位点同步（脏检查：贴图切换仅发生在阶段跨越）
	if p_phase == _last_phase:
		return
	_last_phase = p_phase
	for i in range(_phase_dots.size()):
		var filled := p_phase >= i + 2        # 阶段 2 → 第 1 点亮，预留阶段 3
		_phase_dots[i].texture = TextureFactory.bead(PopPalette.SHOCK, 28, false) if filled \
			else TextureFactory.ring_tex(PopPalette.INK_SOFT, 28, 3.5)


func _show_banner(p_text: String) -> void:
	# 预警横幅：果冻 squash & stretch（重要 UI 元素全局动效口径）
	_banner.text = p_text
	_banner.visible = true
	_banner.modulate.a = 1.0
	_banner_left = BANNER_TIME
	StickerTheme.squash_pop(_banner)
