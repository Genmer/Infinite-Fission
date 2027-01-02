# scripts/render/death_fx_layer.gd
# R299 渲染收尾刀1：死亡族演出件合批层（DeathPop/PoisonSplash/MissileBlastFx/
# GroundShockFx 四池件——单 Node2D 每帧一次 _draw 按活件表序遍历绘，
# confetti E4 单节点单 draw pass 先例）。
# 让位协议（boost 开侧）：四池发射口 pop/spawn 登记本层（池件 visible=false，
# 自身 _draw 不再进绘列；池协议/池帽/K2c 帽照旧在池件 _process/_release——本层
# 只读不驱，基元数与逐件自绘一致、叠序=表序=发射序）。生命周期/回收零改：
# _release 出口销册；释亡件（不经 _release 的 queue_free）由本层 _process 清表
# 兜底（QA-R240-001 去类型化判亡）。
# boost 关侧承重墙：本节点恒不建（懒建只在 boost 开侧发射口可达——R269 聚合
# Label「boost 关态永不建」同款先例）；全部池件原 visible=true+_draw 自绘路径
# 逐位不变。翻转治理：boost 关帧 teardown——在册件复原 visible=true+queue_redraw
# 续自绘（0.2-0.72s 瞬态件，无追赶扫面）。
# 叠序披露（boost 开侧）：原 MissileBlastFx z=40/GroundShockFx z=2 分层让位后
# 同层表序混排（层 z=0 挂战斗根末位——恒压全部敌桶与弹池、低于玩家 z6/元素层
# z5），瞬态件存活期内的遮挡差=已知披露项非缺陷（R293「拖尾在体上」披露同款）。
# 单点 static 回退：DEATH_FX_LAYER=false → 整刀失效回逐件自绘现状（BODY_MM 先例）。
# 不声明 class_name（projectile_body_mm.gd 头注同款纪律：路径直引防 -s headless
# 全局类缓存未刷新）。
extends Node2D

static var DEATH_FX_LAYER: bool = true            # 单点回退（false=整刀失效）

static var _table: Array = []                     # 活件表（登记序=发射序=绘制序）
static var _layer: Node2D = null                  # 懒建层引用（boost 关态恒 null）


static func boost_on() -> bool:
	return DEATH_FX_LAYER and PerfGovernor.lossless_opt_on()


static func register(p_item) -> void:
	# 发射口登记（boost 开侧可达；幂等）：池件隐藏让位 + 活件表 + 懒建层
	if p_item == null or _table.has(p_item):
		return
	_table.append(p_item)
	(p_item as CanvasItem).visible = false
	_ensure_layer(p_item)


static func unregister(p_item) -> void:
	# 归还销册（_release 出口；关侧早退——表空+层 null 两静态读即返零行为面）
	if _table.is_empty() and _layer == null:
		return
	_table.erase(p_item)


static func layer_node() -> Node2D:
	# 结构断言口（boost 关态恒 null——懒建承诺的可观测面）
	return _layer


static func table_size() -> int:
	# QA 读口：活件表登记数（与池 _active 对账）
	return _table.size()


static func teardown() -> void:
	# boost 关侧拆收（幂等）：在册件复原自绘 + 层自拆。圈层不同：死亡族件由本系统
	# 藏 visible，复原归本口；下个 boost 会话由首登记重新懒建。
	for i in range(_table.size() - 1, -1, -1):
		var item = _table[i]                    # QA-R240-001：去类型化（freed 赋值先于判亡自坏）
		if is_instance_valid(item):
			(item as CanvasItem).visible = true
			(item as CanvasItem).queue_redraw()
	_table.clear()
	if _layer != null and is_instance_valid(_layer):
		_layer.queue_free()
	_layer = null


static func _ensure_layer(p_from: Node) -> void:
	# 懒建自挂层（首登记期；boost 关侧本函数不可达=永不建）
	if _layer != null and is_instance_valid(_layer):
		return
	if p_from == null or not p_from.is_inside_tree():
		return
	var root := _battle_root(p_from)
	if root == null:
		return
	var layer: Node2D = (load("res://scripts/render/death_fx_layer.gd") as GDScript).new()
	layer.name = "DeathFxLayer"
	layer.top_level = true                   # 世界坐标直绘（全局位=画布位，宿主树变换解耦）
	layer.z_index = 0
	root.add_child(layer)
	_layer = layer


static func _battle_root(p_from: Node) -> Node:
	# 挂点解析（不改 game_loop.gd/main.tscn：perf_governor._find_game_loop 同款
	# 特征扫描——diag_counts 特征即战斗根 GameLoop；测试桩树无战斗根回退树根）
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
		var item = _table[i]                    # QA-R240-001：去类型化
		if not is_instance_valid(item):
			_table.remove_at(i)


func _draw() -> void:
	DebugStats.bucket_begin(&"draw")     # R271 P4 同款绘µs 口径（自绘件 _draw 计时）
	for i in range(_table.size()):
		var item = _table[i]                    # QA-R240-001：去类型化（freed 件跳过）
		if not is_instance_valid(item):
			continue
		var ci := item as CanvasItem
		var xf: Transform2D = ci.global_transform
		draw_set_transform_matrix(xf)           # 件全局变换=层内基变换（局部基元原样复用）
		item.fx_render(self, xf)
	draw_set_transform_matrix(Transform2D())
	DebugStats.bucket_end(&"draw")
