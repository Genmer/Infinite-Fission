# scripts/ui/safe_area_helper.gd
# R195 适配底座：安全区（刘海/挖孔/圆角）单点 static 工具类——各屏（UI 锚定组七屏 +
# 商店组 shop_ui 根 FULL_RECT）只引用不复写。
# 契约（R195 仲裁定案）：
# · 守卫：仅 mobile 平台 或 全屏窗口（FULLSCREEN/EXCLUSIVE_FULLSCREEN）读真值——
#   窗口化桌面 get_safe_area 返回整台显示器矩形（inset 可达 +1933px 实证）、headless
#   返回恒零矩形，守卫外 insets 恒零（矩阵套件永不读真值，headless 全绿≠真机已验证）。
# · 换算：DisplayServer 窗口像素域 → canvas 域 =
#   root.get_final_transform().affine_inverse() × Rect2(safe_area)；负值钳零。
# · 时序：窗口 realize 后延迟 ≥1 帧再读（首帧查询为未 realize 真值）；重读时机 =
#   size_changed + 窗口重获焦点（WM_WINDOW_FOCUS_IN 语义；static 工具类不便挂 Node
#   通知，统一走 Window.focus_entered 信号等价口）。
# · 返回口径：Rect2 position=(左/上 inset)、size=(右/下 inset)，单位=canvas px——
#   消费式：根 Control offset_left=+左 / offset_top=+上 / offset_right=−右 /
#   offset_bottom=−下。手势条 insets 引擎不报，首版不垫盲值常量（R195 定案）。
class_name SafeAreaHelper
extends RefCounted


static func enabled(p_window: Window) -> bool:
	# 守卫：mobile 平台或全屏窗口才读真值；其余（桌面窗口化/headless）恒零=无 inset
	if p_window == null:
		return false
	if GameConfig.is_mobile():
		return true
	var mode := p_window.get_mode()
	return mode == Window.MODE_FULLSCREEN or mode == Window.MODE_EXCLUSIVE_FULLSCREEN


const MOBILE_TALL_ASPECT := 1.85              # 现代全面屏长屏高宽比阈值
const MOBILE_GESTURE_BAR_FLOOR := 32.0        # 全面屏手势条最小底边距（canvas px；引擎不报时兜底）


static func mobile_gesture_bar_floor(p_vis_size: Vector2, p_is_mobile: bool) -> float:
	# 手机全面屏手势条最小底边距纯函数（桌面/非长屏返回 0）
	if not p_is_mobile or p_vis_size.x <= 0.0 or p_vis_size.y <= 0.0:
		return 0.0
	var aspect := p_vis_size.y / p_vis_size.x
	return MOBILE_GESTURE_BAR_FLOOR if aspect > MOBILE_TALL_ASPECT else 0.0


static func insets(p_window: Window) -> Rect2:
	# 安全区内边距（canvas px）：position=(左,上) / size=(右,下)；守卫外恒零 Rect2。
	# 4.3 API=DisplayServer.get_display_safe_area()（display 级 Rect2i；无 window 级接口）
	# ——返回 display 像素坐标：全屏守卫下窗口原点==display 原点，坐标域一致可直乘；
	# 这正是守卫排除窗口化桌面的第二重原因（窗口位置偏移无 window 级 API 可校正）
	if not enabled(p_window):
		return Rect2()
	var vis := p_window.get_visible_rect()
	var bottom_floor := mobile_gesture_bar_floor(vis.size, GameConfig.is_mobile())
	var raw := Rect2(DisplayServer.get_display_safe_area())
	if raw.size.x <= 0.0 or raw.size.y <= 0.0:
		return Rect2(Vector2.ZERO, Vector2(0.0, bottom_floor))
	var to_canvas: Transform2D = p_window.get_final_transform().affine_inverse()
	var area: Rect2 = to_canvas * raw
	# 负值钳零（安全区越出画布的超扫场景 defensively 归零）
	return Rect2(
		Vector2(maxf(area.position.x, 0.0), maxf(area.position.y, 0.0)),
		Vector2(maxf(vis.size.x - area.end.x, 0.0), maxf(maxf(vis.size.y - area.end.y, 0.0), bottom_floor)))


static func read_deferred(p_window: Window) -> Rect2:
	# realize 后延迟 ≥1 帧再读（协程口：消费方 await 本函数取值）
	if p_window == null:
		return Rect2()
	await p_window.get_tree().process_frame
	return insets(p_window)


static func bind_reread(p_window: Window, p_on_change: Callable) -> void:
	# 重读时机接线：size_changed + 重获焦点 → 消费方回调内重读 insets() 再应用
	#（只加信号连接不轮询——R188：适配层禁每帧分配/扫描）
	if p_window == null or not p_on_change.is_valid():
		return
	p_window.size_changed.connect(p_on_change)
	p_window.focus_entered.connect(p_on_change)


static func canvas_size_from(p_css: Vector2i, p_win: Vector2i) -> Vector2i:
	# R294 expand 拉伸画布域：s=min(窗/设计)、canvas=窗÷s——比值小的轴贴设计值、另一轴
	# 外扩（长屏病灶 1200×2608+540×960 → 540×~1174 只扩纵轴）。纯函数零 DisplayServer
	# 依赖，headless 注入与生产同式（R294 补偿链画布真源）。
	if p_css.x <= 0 or p_css.y <= 0 or p_win.x <= 0 or p_win.y <= 0:
		return Vector2i()
	var s := minf(float(p_win.x) / float(p_css.x), float(p_win.y) / float(p_css.y))
	if s <= 0.0:
		return Vector2i()
	return Vector2i(int(round(float(p_win.x) / s)), int(round(float(p_win.y) / s)))


static func canvas_size(p_window: Window) -> Vector2i:
	# R294 画布域单源薄包装：content_scale_size（boost 应用器同一写点）+窗口尺寸。
	# get_visible_rect 宽不随 content_scale_size 直变（settings_panel.gd:92-94 实测口径）
	# ——禁用其读画布宽；本式只覆盖 expand 档（高宽比>2.34 的 KEEP 钳制档不在补偿域）。
	if p_window == null:
		return Vector2i()
	return canvas_size_from(p_window.content_scale_size, p_window.size)


static func apply_layer_boost(p_layer: CanvasLayer, p_root: Control, p_canvas: Vector2,
		p_scale: float, p_window: Window) -> void:
	# 统一 CanvasLayer 层缩放补偿 + 安全区换算：手动开 85%/75% 省电档时把 720 设计域映回画布，
	# scale≈1 时干净复位到 FULL_RECT 原始偏移。
	if p_layer == null or p_root == null:
		return
	var on := p_scale > 0.0 and not is_equal_approx(p_scale, 1.0)
	p_layer.scale = Vector2(p_scale, p_scale) if on else Vector2.ONE
	p_root.custom_minimum_size = (p_canvas / p_scale) if on else Vector2.ZERO
	var ins := insets(p_window)
	var k := 1.0 / p_scale if p_scale > 0.0 else 1.0
	p_root.offset_left = ins.position.x * k
	p_root.offset_top = ins.position.y * k
	p_root.offset_right = -ins.size.x * k
	p_root.offset_bottom = -ins.size.y * k
	if on:
		p_root.position = Vector2(ins.position.x * k, ins.position.y * k)
		p_root.size = p_canvas / p_scale - Vector2(
			(ins.position.x + ins.size.x) * k, (ins.position.y + ins.size.y) * k)
