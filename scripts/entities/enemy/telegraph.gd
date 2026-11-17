# scripts/entities/enemy/telegraph.gd
# 预警（Telegraph）组件（ENEMY_BOSS_TELEGRAPH.md §1.2/§1.4，P1 批次落地）：
# TelegraphCircle = 爆虫 FuseRing 泛化（radius/color/progress 三参；红=爆炸/定点 AOE，
# 金=信息性，绿=毒区）——爆虫警示圈调用点已改为本件，行为零变化（pkg 验收锁定）；
# TelegraphFan = 扇形警示（紫=扇形狙击，B2 锁定扇射前摇）。
# 程序化 _draw()；节点随 Enemy 池实例存活（惰性创建、复用仅显隐），运行期零 instantiate；
# progress 由宿主每帧推进（game_delta 通道——顿帧/冻结自然停摆）。
# 色彩纪律（§1.2）：红/橙/紫/金/绿五色只表达既定语义；前摇色 = 结算表现色。
class_name Telegraph
extends RefCounted


class TelegraphCircle:
	extends Node2D

	# R294 池（照 DeathPop 协议 enemy.gd DeathPop._free/_acquire/_release）：SpellRing/
	# BlinkRing/BossMine 三链原每发 new+queue_free=真 churn；入池后 LIFO 复用，跨场景
	# 悬挂引用由 is_instance_valid 剔除。池件随持久父存活（创建父=施法世界层——BossMine
	# 圈挂雷本体父层〔雷静态，全局位渲染等价〕，防雷亡被连带 free）。
	# R299 刀3 绘制让位（TelegraphLayer 合批）：boost 开侧 _draw_r271 早退不落基元
	#（宿主 queue_redraw 照旧=空清零成本，零宿主改动）；visible 通道保留宿主语义。
	const POOL_MAX := 48                        # 并发帽（三链峰值远低；超池弃用不缓存）
	const _FxLayer := preload("res://scripts/render/telegraph_layer.gd")
	static var _free: Array = []                # 空闲件栈（LIFO）
	static var _pool_news: int = 0              # 遥测：新建累计
	static var _pool_hits: int = 0              # 遥测：复用累计

	var holder: Node2D = null                   # 防别名：当前持有者（acquire 置位/release
	                                             # 清 null——推进消费点 holder==self 硬门；
	                                             # 入池后节点仍 valid，is_instance_valid 拦不住池复用别名）
	var radius: float = 110.0
	var color: Color = Color(1.0, 0.36, 0.36)   # 红 = 爆炸/定点 AOE（§1.2）
	var progress: float = 0.0                    # 引导进度 0~1（宿主推进）

	static func acquire(p_holder: Node2D, p_parent: Node) -> TelegraphCircle:
		DebugStats.bucket_begin(&"telegraph")   # R269 警µs 桶口径不变（取件/挂树/复位）
		var item: TelegraphCircle = null
		while not _free.is_empty():
			var cand = _free.pop_back()
			if cand != null and is_instance_valid(cand):
				_pool_hits += 1
				if p_parent != null and cand.get_parent() != p_parent:
					if cand.get_parent() != null:
						cand.reparent(p_parent)     # 跨父复用兜底（生产三链同父零 reparent）
					else:
						p_parent.add_child(cand)    # 无父件（裸 new 误入池）挂父兜底——reparent 需在树
				item = cand
				break
		if item == null:
			_pool_news += 1
			item = TelegraphCircle.new()
			if p_parent != null:
				p_parent.add_child(item)
		item.holder = p_holder
		item.radius = 110.0                        # 复位照 DeathPop 协议（消费链取件即覆写——
		                                           # 防 visible=true 触发重绘窗吃到上一持有者残值）
		item.color = Color(1.0, 0.36, 0.36)
		item.progress = 0.0
		item.visible = true
		if _FxLayer.boost_on():
			_FxLayer.register_self(item)     # R299 刀3 让位登记（层绘；visible 通道保留宿主语义）
		DebugStats.bucket_end(&"telegraph")
		return item

	static func release(p_item) -> void:
		# 归还：复位 + 隐藏入栈（超池/重入弃用 queue_free）；释放点调用方同步断开持有引用
		if p_item == null or not is_instance_valid(p_item):
			return
		DebugStats.bucket_begin(&"telegraph")
		p_item.holder = null
		p_item.progress = 0.0
		p_item.visible = false
		_FxLayer.unregister(p_item)              # R299 刀3：层登记销册（关侧早退零行为面）
		if _free.size() < POOL_MAX and not _free.has(p_item):
			_free.append(p_item)
		else:
			p_item.queue_free()
			DebugStats.count(&"perffx_qfree")    # 释N 计数（超池真释放——池复用路径零 free）
		DebugStats.bucket_end(&"telegraph")

	func _draw() -> void:
		# R271 P4：绘µs wrap（自绘件 _draw 计时入 &"draw" 桶——只加计不改行为；
		# 原体迁 _draw_r271，早退 return 由委托面兜底不漏收口）
		DebugStats.bucket_begin(&"draw")
		_draw_r271()
		DebugStats.bucket_end(&"draw")


	func _draw_r271() -> void:
		# R299 刀3 让位拦截：boost 开侧不落基元（层绘让位）+登记幂等兜底（覆盖 .new()
		# 直建 FuseRing 与 boost 翻转遗珠）；关侧原基元路径逐位不变
		if _FxLayer.boost_on():
			_FxLayer.register_self(self)
			return
		fx_render(self, Transform2D())


	func fx_render(p_ci: CanvasItem, _p_base: Transform2D) -> void:
		# 虚线警戒圈（亮底风格：虚线圆 + 淡填充 + 进度弧，爆虫 FuseRing 同款程序化绘制）
		var fill := Color(color.r, color.g, color.b, 0.05 + 0.13 * progress)
		p_ci.draw_circle(Vector2.ZERO, radius, fill)
		var segs := 28
		var seg_arc := TAU / float(segs * 2)
		var edge := Color(color.r, color.g, color.b, 0.4 + 0.5 * progress)
		for i in range(segs):
			var a0 := float(i) * seg_arc * 2.0
			p_ci.draw_arc(Vector2.ZERO, radius, a0, a0 + seg_arc, 8, edge, 3.5, true)
		# 进度弧（柠檬金，贴近倒计时紧迫感）
		if progress > 0.01:
			p_ci.draw_arc(Vector2.ZERO, radius * 0.86, -PI * 0.5,
				-PI * 0.5 + TAU * progress, 48, PopPalette.XP, 5.0, true)


class TelegraphLine:
	extends Node2D

	var length: float = 1400.0
	var width: float = 26.0
	var color: Color = Color(0.7, 0.5, 1.0)      # 紫 = 狙击线/激光（§1.2）
	var progress: float = 0.0                    # 读条进度 0~1（宿主推进）

	func setup_dir(p_dir: Vector2) -> void:
		rotation = p_dir.angle()                 # 起角锁定（带内不追踪，§2 B7）

	func _draw() -> void:
		# R271 P4：绘µs wrap（自绘件 _draw 计时入 &"draw" 桶——只加计不改行为；
		# 原体迁 _draw_r271，早退 return 由委托面兜底不漏收口）
		DebugStats.bucket_begin(&"draw")
		_draw_r271()
		DebugStats.bucket_end(&"draw")


	func _draw_r271() -> void:
		# 矩形长带（端点起自施法者）+ 边线 + 沿带充能亮斑（进度=充能流动）
		var fill := Color(color.r, color.g, color.b, 0.08 + 0.12 * progress)
		draw_rect(Rect2(0.0, -width * 0.5, length, width), fill, true)
		var edge := Color(color.r, color.g, color.b, 0.4 + 0.45 * progress)
		draw_line(Vector2(0.0, -width * 0.5), Vector2(length, -width * 0.5), edge, 2.5, true)
		draw_line(Vector2(0.0, width * 0.5), Vector2(length, width * 0.5), edge, 2.5, true)
		var head := length * progress
		draw_circle(Vector2(head, 0.0), width * 0.5,
			Color(color.r, color.g, color.b, 0.85))
		draw_circle(Vector2(head, 0.0), width * 0.9,
			Color(color.r, color.g, color.b, 0.35))


class TelegraphFan:
	extends Node2D

	var radius: float = 240.0
	var arc_deg: float = 44.0
	var color: Color = Color(0.7, 0.5, 1.0)      # 紫 = 扇形狙击/狙击线（§1.2）
	var progress: float = 0.0                    # 读条进度 0~1（宿主推进）

	func setup_dir(p_dir: Vector2) -> void:
		# 朝向锁定（起手瞬间快照——前摇内不追踪，警示即弹道：§8.4 Archero 同形同色）
		rotation = p_dir.angle()

	func _draw() -> void:
		# R271 P4：绘µs wrap（自绘件 _draw 计时入 &"draw" 桶——只加计不改行为；
		# 原体迁 _draw_r271，早退 return 由委托面兜底不漏收口）
		DebugStats.bucket_begin(&"draw")
		_draw_r271()
		DebugStats.bucket_end(&"draw")


	func _draw_r271() -> void:
		var half := deg_to_rad(arc_deg) * 0.5
		# 扇面淡填充（随读条渐亮）
		var fill := Color(color.r, color.g, color.b, 0.05 + 0.10 * progress)
		var pts := PackedVector2Array([Vector2.ZERO])
		var segs := 14
		for i in range(segs + 1):
			var a := -half + half * 2.0 * float(i) / float(segs)
			pts.append(Vector2(cos(a), sin(a)) * radius)
		draw_colored_polygon(pts, fill)
		# 两条半径边 + 外弧（随读条变亮）
		var edge := Color(color.r, color.g, color.b, 0.45 + 0.4 * progress)
		draw_line(Vector2.ZERO, Vector2(cos(-half), sin(-half)) * radius, edge, 3.0, true)
		draw_line(Vector2.ZERO, Vector2(cos(half), sin(half)) * radius, edge, 3.0, true)
		draw_arc(Vector2.ZERO, radius, -half, half, 32, edge, 3.5, true)
		# 中轴充能线（原点 → 半径×progress，读条感）
		if progress > 0.02:
			draw_line(Vector2.ZERO, Vector2(radius * progress, 0.0),
				Color(color.r, color.g, color.b, 0.85), 4.0, true)

