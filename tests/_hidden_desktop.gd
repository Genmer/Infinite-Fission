# tests/_hidden_desktop.gd —— 测试基建：Godot 跑在不可见桌面上（tools/Godot_v4.3-stable_win64_console.exe 启动器）时，
# 兼容渲染器下把主视口从屏幕上摘下来：不再交换缓冲，照常渲染（主场景、烘焙子视口、绘制命令计数），只是不上屏。
# 这样测试读数不依赖窗口呈现。启动器用环境变量触发；渲染后端不是兼容渲染器时不生效（它每帧照样呈现）。
#   IF_GODOT_KEEP_PRESENT=1 时不摘（留在隐藏桌面上照常呈现）。
# 两个坑：主窗口改尺寸/缩放时会自己把视口挂回屏幕，所以每帧画之前重摘一次；
#         摘下来后主视口按「可见才画」的规则会被整个跳过（绘制命令数 = 0），所以同时把它改成每帧必画。
extends RefCounted

static var _active: RefCounted
static var reasserts: int = 0


static func install() -> bool:
	if OS.get_environment("IF_GODOT_HIDDEN_DESKTOP") != "1":
		return false
	if OS.get_environment("IF_GODOT_KEEP_PRESENT") == "1":
		return false
	if RenderingServer.get_rendering_device() != null:
		return false
	if _active != null:
		return true
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or tree.root == null:
		return false
	var keeper: RefCounted = new()
	RenderingServer.frame_pre_draw.connect(keeper._reassert)
	_active = keeper
	return true


static func count() -> int:
	return reasserts


func _reassert() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	if tree == null or not is_instance_valid(tree.root):
		return
	var rid: RID = tree.root.get_viewport_rid()
	RenderingServer.viewport_attach_to_screen(rid, Rect2(), DisplayServer.INVALID_WINDOW_ID)
	RenderingServer.viewport_set_update_mode(rid, RenderingServer.VIEWPORT_UPDATE_ALWAYS)
	reasserts += 1
