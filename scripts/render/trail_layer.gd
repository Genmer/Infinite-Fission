# scripts/render/trail_layer.gd
# R299 渲染收尾刀2：弹拖尾合批层（回旋刃金弧/灵剑刺痕折线——单 Node2D 每帧一次
# _draw 逐段 draw_polyline）。
# 让位协议（boost 开侧）：弹 tick 拖尾门内（R268 半频门+R291 深载门语义原样承载
# 于 _trail_redraw_due）把折线顶点〔世界坐标+逐段色宽〕上报本层；顶点写入挂点=
# tick 尾（快照段后渲染写段前——同帧层绘）。弹本体 canvas item 的 queue_redraw
# 照旧（空清——_draw 让位早退不落基元，防 boost 翻转期旧命令跟随节点平移残影）。
# 半频期披露：原逐件自绘的旧折线随弹节点平移（局部坐标固定、节点每步动）；层绘
# 折线钉世界位到下一门拍更新——mobile 半频/深载 1/15s 档内拖尾不跟体平移=已知
# 披露（观感=尾迹锚地，方向正确）。叠序沿用 R293『拖尾在体上』披露口径（层挂
# 战斗根末位，恒压全部弹本体 MM 与敌桶）。
# 回收除名：_recycle 挂 forget（同帧 LIFO 复用窗口 _process 观察不到 _live=false——
# 残项会无界滞留）；层 _process 清表兜底其余路径。boost 关侧承重墙：层恒 null、弹
# _draw 原基元路径逐位不变（让位早退首行判 boost——关态纯读门）。单点 static 回退
# TRAIL_LAYER 先例同 DeathFxLayer.DEATH_FX_LAYER。不声明 class_name（同款路径直引纪律）。
extends Node2D

static var TRAIL_LAYER: bool = true               # 单点回退（false=整刀失效）

static var _verts: Dictionary = {}                # 弹 -> {pts: PackedVector2Array(世界),
                                                  #        cols: PackedColorArray, widths: PackedFloat32Array}
static var _layer: Node2D = null                  # 懒建层引用（boost 关态恒 null）


static func boost_on() -> bool:
	return TRAIL_LAYER and PerfGovernor.boost_mode()


static func report(p_proj, p_pts: PackedVector2Array, p_cols: PackedColorArray,
		p_widths: PackedFloat32Array) -> void:
	# tick 尾上报（boost 开侧可达；调用点已门控，防御性再判）：顶点=世界坐标、
	# 逐段色宽——存快照逐帧层绘
	if p_proj == null or not boost_on():
		return
	_verts[p_proj] = {"pts": p_pts, "cols": p_cols, "widths": p_widths}
	_ensure_layer(p_proj)


static func forget(p_proj) -> void:
	# 回收即除名（boost 关侧首行早退零行为面）
	if not boost_on():
		return
	_verts.erase(p_proj)


static func layer_node() -> Node2D:
	# 结构断言口（boost 关态恒 null）
	return _layer


static func entry_count() -> int:
	# QA 读口：在报折线弹数（含待清残项——纯结构口径）
	return _verts.size()


static func teardown() -> void:
	# boost 关侧拆收（幂等）：清表+层自拆（弹侧自绘由拖尾门 queue_redraw 自然续）
	_verts.clear()
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
	_layer = null


static func _ensure_layer(p_from: Node) -> void:
	if _layer != null and is_instance_valid(_layer):
		return
	if p_from == null or not p_from.is_inside_tree():
		return
	var root := _battle_root(p_from)
	if root == null:
		return
	var layer: Node2D = (load("res://scripts/render/trail_layer.gd") as GDScript).new()
	layer.name = "TrailLayer"
	layer.top_level = true                   # 世界坐标直绘（上报顶点即全局位）
	layer.z_index = 0
	root.add_child(layer)
	_layer = layer


static func _battle_root(p_from: Node) -> Node:
	# 挂点解析（death_fx_layer.gd 同款：diag_counts 特征扫描战斗根，桩树回退树根；
	# 各层独立成体防脚本间静态互引）
	var n: Node = p_from
	var pick: Node = null
	while n != null:
		if n != p_from and n.has_method(&"diag_counts"):
			pick = n
		var up: Node = n.get_parent()
		if up == null:
			break
		n = up
	return pick if pick != null else n


func _process(_delta: float) -> void:
	if not boost_on():
		teardown()
		return
	_purge_stale()
	visible = not _verts.is_empty()
	if visible:
		queue_redraw()


func _purge_stale() -> void:
	# 残项清理：弹亡（is_instance_valid）/归池（_live=false）即剔（QA-R240-001 去类型化）
	for key in _verts.keys():
		var p = key
		if not is_instance_valid(p):
			_verts.erase(key)
			continue
		if not bool(p.get(&"_live")):
			_verts.erase(key)


func _draw() -> void:
	DebugStats.bucket_begin(&"draw")     # R271 P4 同款绘µs 口径
	for key in _verts.keys():
		var p = key                              # QA-R240-001：去类型化
		if not is_instance_valid(p):
			continue
		if not bool(p.get(&"_live")):
			continue
		var entry: Dictionary = _verts[key]
		var pts: PackedVector2Array = entry["pts"]
		var cols: PackedColorArray = entry["cols"]
		var widths: PackedFloat32Array = entry["widths"]
		for j in range(cols.size()):
			var seg := PackedVector2Array([pts[j], pts[j + 1]])
			draw_polyline(seg, cols[j], widths[j])
	DebugStats.bucket_end(&"draw")
