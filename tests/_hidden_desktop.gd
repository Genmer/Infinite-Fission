# tests/_hidden_desktop.gd —— 测试基建：隐藏桌面模式下默认照常呈现（安静机器上验收门读数与屏幕上吻合）。
# 仅在显式设 IF_GODOT_DETACH_VIEWPORT=1 且为兼容渲染器时，每帧画前摘主视口并改每帧必画（不交换缓冲、照常计 dc；
# 只摘一次会被 Window::_update_viewport_size 挂回，不改每帧必画则主视口被跳过、dc 归零；forward_plus 不生效）。
extends RefCounted

static var _active: RefCounted
static var reasserts: int = 0


static func install() -> bool:
	if OS.get_environment("IF_GODOT_HIDDEN_DESKTOP") != "1":
		return false
	if OS.get_environment("IF_GODOT_DETACH_VIEWPORT") != "1":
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
