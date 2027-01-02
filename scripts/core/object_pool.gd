# scripts/core/object_pool.gd
# M-13 ObjectPool 通用池基类（架构 §2.3）。
# 归还契约（E-04/E-05）：清零责任在实例自身（node._reset_state()），池在 release 前调用
# （基类 _before_repool 钩子统一分发）；清零后残留状态由 _assert_clean 拦截（push_error）。
# 池侧机械清理（visible=false + 停止处理）由 _prepare_for_pool 保证；取出后由实体自行激活。
# 满池降级（AC-14.4）：acquire() 返回 null → 调用方丢弃 + pool_exhausted 计数，不阻塞不崩溃。
# GDScript 覆写限制说明：本工程 Godot 4.3 的方法覆写仅允许返回值协变（收窄）、参数逆变（放宽），
# 故特化池不覆写带窄类型参数的 release（架构原文签名以注释保留），类型收窄由 acquire 返回值承担。
class_name ObjectPool
extends Node

signal exhausted(pool_id: StringName)         # 转发 EventBus.pool_exhausted

var pool_id: StringName = &""                 # 池标识（遥测键）
var bucket_host: Node = null                  # R214 E' 树序分桶 host（TexBucketHost；null=关）：
                                              # release 开头统一 unplace 归位池根；place 由实体
                                              # 激活期自报（贴图定后）——见 TexBucketHost 头注。
                                              # R272 V-C2 起 enemy/xp 池同 projectile 池走
                                              # lazy 态（见下旗）——空闲件可能在桶下而非池根
var lazy_bucket_release: bool = false         # R271 V-C1（弹池惰性归位，boost 门内默认）：
                                              # true 时 release 按 PerfGovernor.boost_mode()
                                              # 分派 unplace_lazy（留桶不 reparent）/unplace；
                                              # false=现状逐位（未接线的池零扰动）
var _scene: PackedScene                       # 池化场景模板
var _free_list: Array[Node] = []              # 空闲栈
var _capacity: int = 0                        # 硬容量（= 硬上限）
var _live_count: int = 0                      # 当前在外实例数
var _hits: int = 0                            # 命中（未触发增长）计数
var _misses: int = 0                          # 满池拒绝/丢弃计数

# 遥测计数器（DebugStats 拉取采集点，§5.5 埋点表；AC-14.1/14.3 验收口径）
var runtime_instantiate_count: int = 0        # 预热期以外的 instantiate()（运行期稳态必须 = 0）
var pollution_count: int = 0                  # _assert_clean 违例累计（AC-14.3）
var rejected_release_count: int = 0           # 重复归还 / 外来节点拦截累计

# 空闲栈成员标记（重复归还/外来节点防御；meta 布尔：true = 在空闲栈内）
const _META_IN_POOL := &"_object_pool_in_free_list"


func setup(p_id: StringName, p_scene: PackedScene, p_capacity: int) -> void:
	# 绑定模板与容量（容量 ≤0 由 GameConfig 启动校验拦截；运行期钳制为 0 = 永远空池）
	pool_id = p_id
	_scene = p_scene
	_capacity = maxi(p_capacity, 0)


func prewarm(count: int) -> void:
	# 启动预热：instantiate 到 count 个入 _free_list（计数不计入运行期实例化）
	for i in range(maxi(count, 0)):
		if _free_list.size() + _live_count >= _capacity:
			break
		var node := _instantiate_node(false)
		_prepare_for_pool(node)
		node.set_meta(_META_IN_POOL, true)
		_free_list.append(node)


func acquire() -> Node:
	# 取出：空闲栈弹出 → 容量内懒增长 → 满池 null + 计数（调用方丢弃，不阻塞不崩溃）
	if not _free_list.is_empty():
		var node: Node = _free_list.pop_back()
		node.set_meta(_META_IN_POOL, false)
		_live_count += 1
		_hits += 1
		_assert_clean(node)
		return node
	if _scene != null and _free_list.size() + _live_count < _capacity:
		# 容量内懒增长（§5.1：instantiate 仅发生在预热与容量内懒增长）
		var node := _instantiate_node(true)
		_live_count += 1
		return node
	_register_miss()
	return null


func release(node: Node) -> void:
	# 归还：成员校验 → 实体清零钩子 → 机械清理 → 清洁断言 → 压回 _free_list
	if node == null:
		return
	if bool(node.get_meta(_META_IN_POOL, true)):
		# 默认值 true：外来节点（无标记）与已在空闲栈的节点（重复归还）一并拦截
		rejected_release_count += 1
		push_error("[ObjectPool:%s] 拒绝归还（重复归还或外来节点）：%s" % [pool_id, str(node.name)])
		return
	if bucket_host != null and node is Node2D:
		# R271 V-C1：boost 开 ∧ 本池接线 → 惰性归位（弹留桶，省 release reparent——verdict
		# S1 塌缩 49%+加摘 17k/s 坐实池周转链后的对症刀）；boost 关/未接线 = unplace 现状逐位
		if lazy_bucket_release and PerfGovernor.lossless_opt_on():
			(bucket_host as TexBucketHost).unplace_lazy(node)
		else:
			bucket_host.unplace(node)              # R214 E'：分桶实体先归位池根（_reset_state 前）
	_before_repool(node)
	_prepare_for_pool(node)
	_assert_clean(node)
	node.set_meta(_META_IN_POOL, true)
	_live_count -= 1
	_free_list.append(node)


func trim_free_to(p_target: int) -> int:
	# R229 弹池静载阀门裁闲：运行期把空闲栈裁到 p_target，返回裁掉件数（GameLoop 三重门
	# 触发后一次性调用；不碰 acquire/release/prewarm 语义）。
	# · 先降容量：_capacity = maxi(p_target, _live_count)——裁后 free+live ≤ 新容量恒成立，
	#   acquire 懒增长条件 `_free_list.size() + _live_count < _capacity`（:61-65）不可达，
	#   裁闲不会重开运行期 instantiate（ri）口子；live 超标的钳制兜底=容量至少让件。
	# · 再裁闲：超额项从 _free_list 尾部弹出后 queue_free()（先出栈后释放——空闲栈永不
	#   持有已释放节点；弹出即不可再被 acquire 复用，queue_free 帧末摘树）。
	# · 无桶悬挂：空闲件在池根下（unplace 归位）**或 lazy 态留桶下**（V-C1/V-C2 留桶
	#   不 reparent——queue_free 不依赖父节点，两形态均安全出树）；
	#   空闲件 meta 保持 true——已裁件若被误 release 会被成员校验按「重复归还/外来」
	#   拒绝（rejected_release_count 防御原样，不回灌已释放节点）。
	_capacity = maxi(p_target, _live_count)
	var keep: int = maxi(_capacity - _live_count, 0)
	var trimmed := 0
	while _free_list.size() > keep:
		var node: Node = _free_list.pop_back()
		if node != null:
			node.queue_free()
		trimmed += 1
	return trimmed


func stats() -> Dictionary:
	# {hits, misses, live, free, capacity}（DebugStats 源）；附加遥测键见注释
	return {
		"hits": _hits,
		"misses": _misses,
		"live": _live_count,
		"free": _free_list.size(),
		"capacity": _capacity,
		"runtime_instantiates": runtime_instantiate_count,
		"pollution": pollution_count,
		"rejected_releases": rejected_release_count,
	}


func miss_count() -> int:
	# R188 档0：miss 计数直读（ParticleDirector.burst 热路径遥测判定用——
	# 替代 stats() 字典构建，burst 每次调用省两次 Dictionary 分配）
	return _misses


func _assert_clean(node: Node) -> void:
	# 开发期池污染断言（AC-14.3：取出/归还双向）；release 构建剥离（§1.3-7）
	if OS.has_feature("release"):
		return
	var problems: Array[String] = []
	var ci := node as CanvasItem
	if ci != null and ci.visible:
		problems.append("visible=true（应隐藏）")
	if node.is_processing() or node.is_physics_processing():
		problems.append("processing 未关闭（清零后词条回调拦截，E-04）")
	if not problems.is_empty():
		pollution_count += 1
		push_error("[ObjectPool:%s] 池污染（%s）：%s" % [pool_id, str(node.name), "、".join(problems)])


# ── 内部 ──────────────────────────────────────────────────────────
func _register_miss() -> void:
	# 满池丢弃 + 计数：本地信号 + 转发 EventBus.pool_exhausted（DebugStats 消费）
	_misses += 1
	exhausted.emit(pool_id)
	EventBus.emit_pool_exhausted(pool_id)


func _instantiate_node(p_count_runtime: bool) -> Node:
	var node: Node = _scene.instantiate()
	add_child(node)
	node.set_meta(_META_IN_POOL, false)
	if p_count_runtime:
		runtime_instantiate_count += 1
	return node


func _before_repool(node: Node) -> void:
	# 实体清零钩子：清零责任在实例自身（node._reset_state()），池在 release 前调用（E-04/E-05）。
	# 特化池可覆写本钩子追加处理（如粒子发射器停播）。
	if node != null and node.has_method(&"_reset_state"):
		node.call(&"_reset_state")


func _prepare_for_pool(node: Node) -> void:
	# 池侧机械清理：visible=false + 停止处理（§5.3 回收口径；取出后由实体自行激活）
	var ci := node as CanvasItem
	if ci != null:
		ci.visible = false
	node.set_process(false)
	node.set_physics_process(false)
