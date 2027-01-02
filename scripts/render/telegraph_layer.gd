# scripts/render/telegraph_layer.gd
# R299 渲染收尾刀3：TelegraphCircle 合批层（SpellRing/BlinkRing/BossMine 圈+
# 爆虫 FuseRing——单 Node2D 每帧一次 _draw 按登记序遍历绘）。
# 让位协议（boost 开侧，零宿主改动——enemy.gd/BossMine 的圈驱动点原样）：
#   · 登记：TelegraphCircle.acquire 出口（池件）+ _draw 拦截（幂等兜底——覆盖
#     .new() 直建的 FuseRing 与 boost 翻转遗珠）；release 出口销册；
#   · 让位：TelegraphCircle._draw_r271 boost 开侧早退不落基元——宿主每帧
#     queue_redraw() 照旧=空清零成本（头注「空转零成本」承诺的落点）；visible
#     通道保留宿主语义（BossMine 引信期置显/arm 后隐藏、FuseRing 未武装隐藏——
#     层按 visible 过滤）；
#   · 数据拉取：progress/radius/color 宿主逐帧推进，层绘时直读当前值（无上报
#     缓存——圈数据即字段）。
# z 敌上弹下不动：层 z=0 挂战斗根末位——恒压全部敌桶与弹池（R240「指示器恒在
# 上」披露同向）、低于玩家 z6/元素层 z5。敌桶内显形圈点名断批随让位自然消失
#（空基元圈不进绘列——TexBucketHost._process 同步环零改动）。
# boost 关侧承重墙：层恒 null+TelegraphCircle._draw_r271 原基元路径逐位不变。
# 单点 static 回退 TELEGRAPH_LAYER 先例同 DeathFxLayer.DEATH_FX_LAYER。
# 不声明 class_name（同款路径直引纪律）。
extends Node2D

static var TELEGRAPH_LAYER: bool = true           # 单点回退（false=整刀失效）

static var _table: Array = []                     # 圈登记表（登记序=遍历序）
static var _layer: Node2D = null                  # 懒建层引用（boost 关态恒 null）


static func boost_on() -> bool:
	return TELEGRAPH_LAYER and PerfGovernor.lossless_opt_on()


static func register_self(p_circle) -> void:
	# 登记口（acquire 出口/_draw 拦截双入口；幂等——_draw 每帧可达故先查重）
	if p_circle == null or _table.has(p_circle):
		return
	_table.append(p_circle)
	_ensure_layer(p_circle)


static func unregister(p_circle) -> void:
	# release 出口销册（关侧早退——表空+层 null 两静态读即返零行为面）
	if _table.is_empty() and _layer == null:
		return
	_table.erase(p_circle)


static func layer_node() -> Node2D:
	# 结构断言口（boost 关态恒 null）
	return _layer


static func table_size() -> int:
	# QA 读口：圈登记数
	return _table.size()


static func teardown() -> void:
	# boost 关侧拆收（幂等）：圈层无 visible 复原面（宿主持有 visible 语义，自绘
	# 由宿主 queue_redraw→_draw_r271 关侧分支自然续）——清表+层自拆即可
	_table.clear()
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
	var layer: Node2D = (load("res://scripts/render/telegraph_layer.gd") as GDScript).new()
	layer.name = "TelegraphLayer"
	layer.top_level = true                   # 世界坐标直绘（圈全局位直读）
	layer.z_index = 0
	root.add_child(layer)
	_layer = layer


static func _battle_root(p_from: Node) -> Node:
	# 挂点解析（death_fx_layer.gd 同款：diag_counts 特征扫描战斗根，桩树回退树根）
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
	_purge_dead()
	visible = not _table.is_empty()
	if visible:
		queue_redraw()


func _purge_dead() -> void:
	for i in range(_table.size() - 1, -1, -1):
		var c = _table[i]                       # QA-R240-001：去类型化
		if not is_instance_valid(c):
			_table.remove_at(i)


func _draw() -> void:
	DebugStats.bucket_begin(&"draw")     # R271 P4 同款绘µs 口径
	for i in range(_table.size()):
		var c = _table[i]                       # QA-R240-001：去类型化（freed 件跳过）
		if not is_instance_valid(c):
			continue
		var ci := c as CanvasItem
		if not ci.visible:
			continue                            # 宿主隐藏通道（arm 后/未武装/池待命）
		var xf: Transform2D = ci.global_transform
		draw_set_transform_matrix(xf)           # 圈全局变换=层内基变换
		c.fx_render(self, xf)
	draw_set_transform_matrix(Transform2D())
	DebugStats.bucket_end(&"draw")
