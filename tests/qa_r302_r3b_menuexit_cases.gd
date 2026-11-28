# tests/qa_r302_r3b_menuexit_cases.gd — R302 评审 R3b / QA-2 T6 用例体（入口运行时加载）。
# 主菜单离树（被释放）时，图鉴闲时泵建出的缓存行和在建行要跟着释放：这些行不挂树，
# Node 失去引用不释放，改前每次退出都留一批孤儿节点。
# 做法：启动 main.tscn、空转 FRAMES 帧让泵建行，记下全部缓存行与在建行的实例 id，
# 释放 main 后逐个核对已释放。
extends RefCounted

const FRAMES := 120

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _find_menu(p_from: Node, p_out: Array) -> void:
	for c in p_from.get_children():
		if "_codex_page_cache" in c:
			p_out.append(c)
		_find_menu(c, p_out)


func _collect_rows(p_menu: Node, p_out: Array) -> void:
	var cache: Dictionary = p_menu.get("_codex_page_cache")
	for tab_v in cache:
		for r in cache[tab_v]:
			p_out.append(r)
	for r in p_menu.get("_codex_pump_rows"):
		p_out.append(r)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	var packed: PackedScene = load("res://scenes/main.tscn")
	var main: Node = packed.instantiate()
	tree.root.add_child(main)
	for i in FRAMES:
		await tree.process_frame
	var menus: Array = []
	_find_menu(main, menus)
	_check("找到主菜单节点", menus.size() == 1, str(menus.size()))
	if menus.size() == 1:
		var rows: Array = []
		_collect_rows(menus[0], rows)
		var ids: Array = []
		for r in rows:
			ids.append((r as Node).get_instance_id())
		_check("空转 %d 帧后图鉴缓存行 + 在建行 > 0" % FRAMES, not ids.is_empty(), str(ids.size()))
		var orphan_rows0: int = 0
		for r in rows:
			if (r as Node).get_parent() == null:
				orphan_rows0 += 1
		var orphans0: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
		main.queue_free()
		await tree.process_frame
		await tree.process_frame
		var alive: int = 0
		for id in ids:
			if instance_from_id(id) != null:
				alive += 1
		_check("主菜单释放后缓存行 + 在建行全部释放", not ids.is_empty() and alive == 0,
			"%d/%d 仍存活" % [alive, ids.size()])
		var orphans1: int = int(Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
		print("  记录 %d 行（其中不挂树 %d 行）；孤儿节点监视值：释放前 %d → 释放后 %d" % [
			ids.size(), orphan_rows0, orphans0, orphans1])
	else:
		main.queue_free()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
