# scripts/combat/trait/trait_stack.gd
# M-10 TraitStack（架构 §2.9.3，引擎核心）。
# · 挂载序 = 派发序（确定性，AC-07.2）；同 ID 叠层 / 新建；单栈词条上限 MAX_TRAITS=16。
# · 链式深度 3 熔断（>3 → chain_fused 事件 + 计数，M-10）+ 同事件重入保护（E-03）。
# · copy_runtime：武器主栈 → 投射物/光束运行时栈（全定义复制 + 运行时重置；
#   定义引用复制非深拷贝，E-13）。
# · copy_for_split：F-13 分裂继承——inheritable 定义复制 + 运行时状态重置；
#   TH_FRACTAL_ECHO（深度 ≥3）扩展至乘区词条（含乘区，定义复制子代自评）。
# · R220 刀5 运行栈池化：acquire_runtime/release_to_pool 借还对（copy_runtime 的池化
#   升级——开关 POOLING_ENABLED=false=每次 new 原路径逐位等价）。主栈三失效面
#   （①选卡 attach ②MILESTONE 质变 value_mult ③MULT/ELE 取优换定义）统一经
#   bump_runtime_generation 世代失效——借出件按旧世代克隆的（词条集/×1.6 乘区/定义
#   已陈旧）在借出时弃件重建（trait_pool_discarded 通用通道计数），防「新弹带旧栈」。
class_name TraitStack
extends RefCounted

const MAX_CHAIN_DEPTH: int = 3                # 链式反应深度上限（B_spec M-10）
const MAX_TRAITS: int = 16                    # 单投射物词条上限（R297 12→16：构筑宽度帽，同种叠层仍无限）
# 整数语义加算池（线性全额，不走 F3 衰减：穿透/弹丸数为整数增量）
const LINEAR_ADD_POOLS: Array[StringName] = [&"add_pierce", &"add_pellets"]
# R196 超质变叠层（有意契约变更——原「至 stack_max 拒绝」，测试断言改动须落 R196 注释）：
# R226 有意契约变更（用户拍板「肉鸽别搞上限，就是给人爽叠的」）：叠层帽与 ×0.7 超帽衰减
# 全量拆除——所有池无限叠、每层全额（OVERCAP_VALUE_MULT/OVERCAP_EXT_MAX 两常量退役删除）。
# stack_max 语义收窄为「满层质变里程碑触发点」（WeaponBase.attach_trait：达层 ×1.6 一次性
# 奖励 + 金色 toast，幂等）；构筑宽度帽 MAX_TRAITS（词条种类数）R297 起 12→16——与同种
# 叠层不同轴；R297 边际递减软折算（layer_weight）：超 stack_max 层每层权重递减、每层仍
# 正边际（对冲「随便满了/无敌了」体感，无新硬帽、前 stack_max 层逐位不变）。
# R297 MULT 层边际：MULT/ELE 取优池只注单份贡献 → 贡献 ×(1+0.15×(layers−1)) 真边际。

var traits: Array[TraitBase] = []             # 挂载序 = 派发序（确定性，AC-07.2）
var _depth: int = 0                           # 当前派发链深度
var _dispatching: bool = false
var _current_event: int = -1                  # 重入保护：同事件递归派发拦截
var _fused_count: int = 0                     # 熔断计数
var _hooked_cache: Dictionary = {}            # R210 event→bool 静态挂钩缓存（attach/clear 失效）
# ── M2-A1-3：派发清单与 MULT 清单（挂载序子序列；attach/clear 失效 + traits.size() 守卫）──
static var dispatch_list_override: int = -1   # -1 清单派发 / 0 = 遍历全部 traits（回退臂）
var _dispatch_lists: Dictionary = {}          # event → {"list": Array[TraitBase], "n": int}
var _mult_list: Array[TraitBase] = []         # MULT 池词条（挂载序）；与 _pre_built 同面失效
var _mult_n: int = -1                          # 清单对应的 traits.size()；-1 = 未建（绕过 attach 直改 traits 时按它重建）

# ── R220 刀5：运行栈池化借还（主栈侧借出池 + 运行栈侧归池回指） ──────────
static var POOLING_ENABLED: bool = true       # 池化开关（R220 修轮开启：弹侧归还口
                                              # （projectile_base._reset_state/_recycle）已合入，
                                              # 契约 §6.1 落地序前置满足——刀5 收益（火段对齐帧
                                              # 主构成）产品侧兑现；false=每次 new 原路径=回滚开关）
# ── R232 刀1c：MULT 乘区贡献缓存（回滚开关） ─────────────────────────
# 「静态贡献缓存 × 条件活评」：贡献值是词条数据纯函数（分析 AC-5——9/11 条件纯，
# PIERCE_INDEX_GE 非纯读 ctx.pierce_index → 贡献式缓存：缓存 base value，每命中现乘
# (pierce_index−1)）；条件判定路径不动（目标态/hit_flags/pierce_index/血线逐命中活评）。
# 生效面=投射物载体（tctx.projectile != null，运行栈随弹冻结于 spawn/borrow——分析
# AC-4 弹/束轴飞行中写者清零）；orbit/arc 读武器主栈 LIVE 排除出 v1 维持活评；激光束
# 自持运行栈为 v2 可选（本版一并排除，披露）。池 dict 复用改值不重建（前提=分析
# AC-7：resolve 返回后零持有者；R1 别名污染已由刀1b defer 袋浅拷贝解除）。
static var TRAIT_PRECACHE: bool = true
var _pre_cache: Array[Dictionary] = []        # MULT 子集缓存条目 {cond, params, base, dict}
var _pre_built: bool = false                  # 缓存有效位（attach/clear 失效；惰性首命中构建）
var runtime_generation: int = 0               # 主栈运行世代（三失效面 bump：attach/质变/取优）
# R262b M3：aggregate_panel 栈级世代缓存——面板聚合是「层数纯函数」（layer_values×
# value_mult），runtime_generation 三 bump 口（attach/质变/取优）已覆盖全部写面，命中即
# 免 O(Σ层) 重求和。此前逐击/逐挂/逐升级直调全层求和+新建字典=累积型二次方（R257
# 挂机三杀 300/580/700s 根因族）。返回本体的只读契约同 R232 _pre_cache 先例（AC-7：
# 全部调用点 .get() 取标量零持有——R262b 审计逐一核过）；破坏契约者需自 duplicate。
var _panel_cache: Dictionary = {}             # 世代内面板聚合快照（pool_id → 有效和；空结果也是有效缓存）
var _panel_cache_gen: int = -1                # 缓存所属世代（-1=从未构建）
var _panel_n: int = -1                        # 缓存对应的 traits.size()（测试直改 traits 语境重建，同 _mult_n）
var _panel_add_knock: float = 0.0             # 面板构建时快照的 add_knock 合计（panel_knock_bonus 消费）
var _elem_pool_cache: Array[int] = []         # 元素候选池缓存（element_pool 构建结果，挂载序）
var _elem_pool_gen: int = -1                  # 池所属世代（attach/clear 置 -1，同面板缓存失效口）
var _elem_pool_n: int = -1                    # 池对应的 traits.size()
var _runtime_pool: Array[TraitStack] = []     # 主栈借出池（退役运行栈——世代匹配才复用）
var _home_stack: WeakRef = null               # 运行栈实例侧：主栈回指（release_to_pool 归池口）
var _borrow_gen: int = -1                     # 运行栈实例侧：借出时主栈世代（复用/弃件判据）


func bump_runtime_generation() -> void:
	# R220 刀5 三失效面统一失效口（weapon_base._invalidate_panel 两调用口：attach_trait /
	# MILESTONE 质变；第三面 MULT/ELE 取优换定义在本类 attach 内自调）：世代 +1 并清空
	# 借出池——池内件按旧世代克隆（词条集/value_mult/定义陈旧），复用=「新弹带旧栈」
	# （丢新卡效果/丢 ×1.6 乘区）。存活弹晚归带的旧世代件在借出时弃件拦截（双保险）。
	runtime_generation += 1
	_runtime_pool.clear()
	_live_read_cache = -1                    # R299 T3：载体元数据随世代失效


# ── R299 T3：批结算边界判据元数据（活读目标态的乘区条件载体） ──────────
# TARGET_HP_BELOW 逐命中活读目标 hp、TARGET_SHOCKED 读 LTG gauge（attach 同步加）——
# 批臂分块边界据此在跨对读写序敏感对前冲刷当前块。缓存失效口=词条面变化（attach
# 直清/bump 世代/clear——三失效面同 _pre_cache/_panel_cache 纪律）。
var _live_read_cache: int = -1              # -1 未扫 / 0 无 / 1 有


func reads_target_live_state() -> bool:
	if _live_read_cache < 0:
		var found := false
		for mounted in traits:
			if mounted.data == null or mounted.data.pool != GameConst.PoolClass.MULT:
				continue
			var cid := int(mounted.data.condition.get("condition_id", GameConst.ConditionId.NONE))
			if cid == GameConst.ConditionId.TARGET_HP_BELOW \
					or cid == GameConst.ConditionId.TARGET_SHOCKED:
				found = true
				break
		_live_read_cache = 1 if found else 0
	return _live_read_cache == 1


func acquire_runtime() -> TraitStack:
	# R220 刀5 运行栈借出（ballistic/homing/laser spawn 侧调用点）：池化关 = copy_runtime
	# 原 new 路径（逐位等价零回归）；开 = 池优先借出，世代不匹配弃件重建。
	# R220 修轮（QA S2 三缺陷）：①查池提前——池命中路径零 copy_runtime（原实现先无条件
	# 全额克隆再查池，命中时克隆白做，「消灭每弹 copy_runtime」落空且多付池记账）；
	# ②借出统一恢复 _home_stack 回指（原实现仅新件设置——复用件随弹回收时
	# release_to_pool 因 _home_stack==null 早退，池件只能被复用一次，稳态池化退化）。
	if POOLING_ENABLED:
		while not _runtime_pool.is_empty():
			var cand: TraitStack = _runtime_pool.pop_back()
			if cand != null and cand._borrow_gen == runtime_generation:
				cand._home_stack = weakref(self)    # 复用件回指恢复（归还口判据）
				cand._borrow_gen = runtime_generation
				return cand
			DebugStats.count(&"trait_pool_discarded")   # 弃件（通用通道——不进 R220_COUNTER_KEYS）
		var out := copy_runtime()
		out._home_stack = weakref(self)
		out._borrow_gen = runtime_generation
		return out
	return copy_runtime()


func release_to_pool() -> void:
	# R220 刀5 归还口（契约 §6.1 接口冻结；弹侧 _reset_state/_recycle 收束处经
	# has_method 守卫调用——池化关/无主栈/已归还 = no-op 安全可调）：运行位清零
	# （E-13 逐弹独立触发冷却承重）→ _assert_clean 污染断言 → 回池。
	if not POOLING_ENABLED or _home_stack == null:
		return
	var home := _home_stack.get_ref() as TraitStack
	if home == null:
		return                              # 主栈已亡（武器销毁）：件作普通垃圾回收
	for mounted in traits:
		mounted.reset_runtime()             # cooldown_left/frame_triggered/in_dispatch/帧号清零
	_depth = 0
	_dispatching = false
	_current_event = -1
	_fused_count = 0                        # R220 修轮：熔断读数随归还清零（与全新克隆件口径一致）
	_assert_clean()
	home._runtime_pool.append(self)
	_home_stack = null                      # 幂等：二次归还直接 no-op（弹侧双收束防御；
	                                      # 复用件下次借出时 acquire_runtime 重设回指）


func _assert_clean() -> void:
	# R220 刀5 池污染断言（dev 断言口——release_to_pool 清位后兑底；违例计数不中断）
	if not DebugStats.dev_assertions:
		return
	for mounted in traits:
		if mounted == null or mounted.data == null:
			continue
		if mounted.cooldown_left != 0.0 or mounted.frame_triggered or mounted.in_dispatch:
			push_error("[TraitStack] 池污染：归还件运行位未清（%s）" % String(mounted.data.id))
			DebugStats.count(&"trait_pool_dirty")


func has_event_hook(p_event: int) -> bool:
	# R210：栈内是否有词条「可能」响应该事件——on_event 静态闸门同口径（data/effect
	# 非空、非 MULT 声明性池、event_hooks 含该事件；can_trigger 动态闸不计——保守超集）。
	# 消费点=projectile_base._dispatch_event 无挂钩事件提前直通（真机 vc17 弹段 9-12ms
	# 主犯：词条弹每帧 ON_TICK 空转分发——payload 字典+TraitContext 分配+全词条虚调用，
	# 而数据侧 ON_TICK 挂钩为零、on_event 闸门全灭=零行为差异）。
	if not _hooked_cache.has(p_event):
		var hooked := false
		for mounted in traits:
			if mounted.data != null and mounted.effect != null \
					and mounted.data.pool != GameConst.PoolClass.MULT \
					and mounted.data.event_hooks.has(p_event):
				hooked = true
				break
		_hooked_cache[p_event] = hooked
	return _hooked_cache[p_event]


func attach(p_data: TraitData) -> bool:
	# 挂载：同 ID 叠层（R226 起无限叠，全池）／新建；超 MAX_TRAITS 种类拒绝 + 计数
	# R196 有意契约变更（原「至 stack_max 拒绝」）：ADD 池帽放宽至 stack_max+OVERCAP_EXT_MAX。
	# R226 有意契约变更（用户拍板「肉鸽别搞上限」）：同 ID 叠层帽全池拆除——stack_max 只剩
	# 满层质变里程碑语义（消费端 WeaponBase.attach_trait）；层级超 stack_max 仍计
	# trait_attach_overcap 遥测（语义=里程碑后叠层数，观测爽叠深度用）。
	# ADD 池逐层独立品级追加（layer_values append）天然支持无限层；MULT/ELE 取优语义不变。
	if p_data == null:
		return false
	_hooked_cache.clear()                     # R210：叠层/MULT 取优换定义均可变挂钩面
	_dispatch_lists.clear()                   # M2-A1-3：派发清单随词条面失效（同 _hooked_cache 口径）
	_pre_built = false                        # R232 刀1c：词条面变化 → 贡献缓存失效重建
	_mult_n = -1                                # M2-A1-3：MULT 清单随词条面失效
	_live_read_cache = -1                     # R299 T3：载体元数据随词条面直失（attach 直清口）
	_panel_cache.clear()                      # R262b M3：ADD append 不走世代 bump（历史设计
	_panel_cache_gen = -1                     # ——_runtime_pool 不清），面板缓存须在此直失
	_elem_pool_gen = -1                       # 元素候选池随词条面直失（同面板缓存口）
	for mounted in traits:
		if mounted.data.id == p_data.id:
			if mounted.layers >= p_data.stack_max:
				DebugStats.count(&"trait_attach_overcap")   # 里程碑后叠层（R226 起全额放行）
			# R12c 分池语义：
			# · ADD（可叠数值型）→ 逐层独立品级：每张卡按自身数值贡献（白+蓝=白全额+蓝×δ），
			#   没有任何一张「白选」；层基数不再取优覆盖
			# · MULT/ELE（机制合并表/每次附着定值）→ 取优（高品级定义覆盖），叠加计层
			if p_data.pool == GameConst.PoolClass.ADD:
				mounted.layer_values.append(p_data.value)
				mounted.layer_rarities.append(p_data.rarity)
			elif float(p_data.value) > float(mounted.data.value):
				mounted.data = p_data
				bump_runtime_generation()   # R220 刀5 失效面③：MULT/ELE 取优换定义——
				                             # 借出池件按旧定义克隆，弃（同 _hooked_cache 失效口径）
			mounted.layers += 1
			return true
	if traits.size() >= MAX_TRAITS:
		DebugStats.count(&"trait_attach_rejected_max")
		return false
	var instance := TraitBase.new()
	instance.setup(p_data)
	traits.append(instance)
	return true


func dispatch(p_event: int, p_ctx: TraitContext) -> bool:
	# ★ 按挂载序派发；同事件重入拦截；深度+1，>3 熔断 + chain_fused（M-10/E-03）
	if traits.is_empty():
		return false
	if _dispatching and p_event == _current_event:
		DebugStats.count(&"trait_reentry_blocked")
		return false                        # 重入保护：同事件递归派发拦截
	_depth += 1
	if _depth > MAX_CHAIN_DEPTH:
		_fused_count += 1
		DebugStats.count(&"trait_chain_fused")
		EventBus.emit_chain_fused(_depth, &"")
		_depth -= 1
		return false                        # 链式深度熔断
	var prev_event := _current_event
	var prev_dispatching := _dispatching
	_current_event = p_event
	_dispatching = true
	if dispatch_list_override != 0:
		for mounted in _dispatch_list_for(p_event):
			mounted.on_event(p_event, p_ctx)    # 挂载序 = 派发序（AC-07.2）
	else:
		for mounted in traits:
			mounted.on_event(p_event, p_ctx)    # 挂载序 = 派发序（AC-07.2）
	_dispatching = prev_dispatching
	_current_event = prev_event
	_depth -= 1
	return true


func copy_runtime() -> TraitStack:
	# 武器主栈 → 投射物/光束运行时栈：全定义复制（引用复制非深拷贝，E-13）+ 运行时重置
	var out := TraitStack.new()
	for mounted in traits:
		out.traits.append(_clone_trait(mounted))
	return out


func copy_full() -> TraitStack:
	# 武器主栈 → 僚机复制武器栈（R183）：copy_full 比 copy_runtime 多拷
	# layer_values/layer_rarities（逐层品级数值——_clone_trait 不带，R12c 混合品级
	# ADD 池会回落「基准值×层数」口径，复制武器伤害对不上原武器）
	var out := TraitStack.new()
	for mounted in traits:
		var c := _clone_trait(mounted)
		c.layer_values.assign(mounted.layer_values)   # assign：保类型数组安全搬运（duplicate 回落非类型化）
		c.layer_rarities.assign(mounted.layer_rarities)
		out.traits.append(c)
	return out


func copy_for_split(p_generation: int, p_echo: bool = false) -> TraitStack:
	# F-13：inheritable 定义复制 + 运行时状态重置（引用复制非深拷贝，E-13）。
	# 分裂词条自身默认 false（E-01——否则指数裂变）；p_echo（TH_FRACTAL_ECHO，深度 ≥3）
	# 扩展至乘区词条：定义复制、子代条件自评、独立过护栏。
	# R262b L18 注：p_generation 形参当前未被消费（代数闸真身在 projectile_base
	# split_rejected_generation 三重闸：代数≤3/单次子数≤8/全场软上限）——保留形参
	# 为调用点契约稳定位，若未来把代数闸下沉到栈侧在此消费，勿删签名。
	var out := TraitStack.new()
	for mounted in traits:
		var inherit: bool = mounted.data.inheritable
		if not inherit and p_echo and mounted.data.pool == GameConst.PoolClass.MULT:
			inherit = true
		if not inherit:
			continue
		out.traits.append(_clone_trait(mounted))
	return out


func collect_mult_pools(p_ctx: TraitContext) -> Array[Dictionary]:
	# 兼容入口：新建数组后走 append_mult_pools
	var out: Array[Dictionary] = []
	append_mult_pools(p_ctx, out)
	return out


func append_mult_pools(p_ctx: TraitContext, p_out: Array[Dictionary]) -> void:
	# §4.4 ② 乘区预聚合：MULT 池词条条件自评 → {pool_id, source_uid, contrib, cap_pool, priority}
	# 直追加 p_out（不清空不动已有条目）；R232 刀1c：TRAIT_PRECACHE 且投射物载体（tctx.projectile != null）走「静态贡献缓存
	# × 条件活评」——条件判定逐命中活评（SynergyRules.condition_met，目标态/ctx 快照
	# 输入不动）；贡献取缓存（PIERCE_INDEX_GE 贡献式：缓存 base，现乘 (pierce_index−1)，
	# 与 SynergyRules.contribution 同式逐位同值）。池 dict 为缓存件复用改值（contrib/
	# source_uid 两键每命中覆写）——前提=分析 AC-7 resolve 后零持有者 + 刀1b defer 袋
	# 浅拷贝（R1）。orbit/arc（tctx.projectile==null，主栈 LIVE）与激光（v2 预留）走
	# 下方原路径活评（逐词条 evaluate），语义逐位不变。
	var source_uid := 0
	if p_ctx.projectile != null:
		source_uid = p_ctx.projectile.uid
	elif p_ctx.beam != null:
		source_uid = p_ctx.beam.uid
	elif p_ctx.weapon != null:
		source_uid = p_ctx.weapon.uid
	if TRAIT_PRECACHE and p_ctx.projectile != null:
		if not _pre_built:
			_pre_build_cache()
		for pre in _pre_cache:
			var cond_id := int(pre["cond"])
			if not SynergyRules.condition_met(cond_id, pre["params"], p_ctx):
				continue                        # 条件不满足 → 该区不注入（原路径同语义）
			var d: Dictionary = pre["dict"]
			d["source_uid"] = source_uid
			if cond_id == GameConst.ConditionId.PIERCE_INDEX_GE:
				var pi := 0
				if p_ctx.damage_ctx != null:
					pi = p_ctx.damage_ctx.pierce_index
				d["contrib"] = float(pre["base"]) * float(maxi(pi - 1, 0))
			p_out.append(d)
		return
	if _mult_n != traits.size():
		_mult_list_build()
	for mounted in _mult_list:
		# R297 MULT 层边际：取优池叠层从只注单份贡献 → 贡献×(1+0.15×(layers−1))
		# 真边际（入区后受单区 cap_pool_p/top-N/cap_prod 既有护栏管束）
		var contrib := mounted.get_contribution(p_ctx) \
			* (1.0 + 0.15 * float(mounted.layers - 1))
		if contrib == 0.0:
			continue                        # 条件不满足 → 该区不注入
		p_out.append({
			"pool_id": mounted.data.pool_id,
			"source_uid": source_uid,
			"contrib": contrib,
			"cap_pool": mounted.data.cap_pool_p,
			"priority": 0,
		})


func _pre_build_cache() -> void:
	# R232 刀1c：贡献缓存构建（惰性首命中——spawn 期等价时点；弹飞行期词条面不变，
	# 分析 AC-4 清零，故无需逐命中校验世代；失效口=attach/clear——主栈挂卡/取优换
	# 定义/清栈三面全覆盖，runtime_generation 为 v2 扩展保留）。每 MULT 词条一条：
	# cond/params 供条件活评；base=data.value（PIERCE 贡献式基值；纯条件贡献=data.value
	# 原样）；dict=池条目模板（contrib 初值=base——纯条件命中即原值）。
	_pre_cache.clear()
	for mounted in traits:
		if mounted.data == null or mounted.data.pool != GameConst.PoolClass.MULT:
			continue
		var cond: Dictionary = mounted.data.condition
		# R297 MULT 层边际：缓存基值 = data.value×(1+0.15×(layers−1))（attach 失效重建，
		# 层数变化随之刷新；PIERCE 贡献式同乘）
		var base := float(mounted.data.value) * (1.0 + 0.15 * float(mounted.layers - 1))
		_pre_cache.append({
			"cond": int(cond.get("condition_id", GameConst.ConditionId.NONE)),
			"params": cond.get("params", {}),
			"base": base,
			"dict": {
				"pool_id": mounted.data.pool_id,
				"source_uid": 0,
				"contrib": base,
				"cap_pool": mounted.data.cap_pool_p,
				"priority": 0,
			},
		})
	_pre_built = true


func _mult_list_build() -> void:
	# M2-A1-3：MULT 清单（挂载序子序列）——原 collect_mult_pools 循环对非 MULT 词条
	# 唯一动作是 continue；随 attach/clear 失效重建
	_mult_list.clear()
	for mounted in traits:
		if mounted.data == null or mounted.data.pool != GameConst.PoolClass.MULT:
			continue
		_mult_list.append(mounted)
	_mult_n = traits.size()


func _dispatch_list_for(p_event: int) -> Array[TraitBase]:
	# M2-A1-3：派发清单（挂载序子序列）。排除项在 on_event 里本就在掷骰之前返回
	#（多重池 / hooks 空 / 不监听本事件且 proc≥1 都不掷骰不写状态）；不监听但 proc<1
	# 的词条留在清单里（can_trigger 掷骰照旧，D13-3）。n=traits.size() 守卫测试直改
	var ent: Variant = _dispatch_lists.get(p_event)
	if ent != null and int(ent["n"]) == traits.size():
		return ent["list"]
	var list: Array[TraitBase] = []
	for mounted in traits:
		var d := mounted.data
		if d == null or mounted.effect == null or d.pool == GameConst.PoolClass.MULT:
			continue
		if d.event_hooks.is_empty():
			continue
		if not d.event_hooks.has(p_event) and d.proc_chance >= 1.0:
			continue
		list.append(mounted)
	_dispatch_lists[p_event] = {"list": list, "n": traits.size()}
	return list


func aggregate_panel() -> Dictionary:
	# 常驻加算聚合（build ctx 时求值）：pool_id → 有效和（F3 衰减 / 整数池线性全额）。
	# 满层质变乘区 value_mult 乘在词条有效值上（2026-08-31：挂至 stack_max 时 ×1.6）。
	# R196 曾有「前 stack_max 层全额 + 超帽层 ×0.7」三路折算；
	# R226 有意契约变更：超帽衰减退役——所有层全额（逐层=Σ层值、整数/衰减路=层数展开），
	# 未超帽时与原式逐值一致（存量词条零回归）。
	# R262b M3：世代缓存命中直返（同代无写面=聚合恒不变；空结果也缓存——零加算词条
	# 武器免逐击全量重扫）；_panel_n 守卫兼容测试直改 traits；只读契约见成员区注释。
	if _panel_cache_gen == runtime_generation and _panel_n == traits.size():
		return _panel_cache
	var sums: Dictionary = {}
	for mounted in traits:
		if mounted.data.pool != GameConst.PoolClass.ADD:
			continue
		var pool_id: StringName = mounted.data.pool_id
		var effective := 0.0
		if mounted.layer_values.size() > 0:
			# R14 直接叠加：每层全额（1 层 12%、2 层 24%）；R297 边际递减：超 stack_max
			# 层乘 layer_weight 软折算（前段逐位不变，超段每层正边际递减）
			for k in range(mounted.layer_values.size()):
				effective += float(mounted.layer_values[k]) * mounted.value_mult \
					* layer_weight(mounted.data.stack_max, k + 1)
		else:
			var effective_value := mounted.data.value * mounted.value_mult
			# R297：整数/衰减展开路同 w(i) 折算（消费端 int(round) 取整口径不变）；
			# 衰减路保持 F3 原式（layer_values 空=测试直设层语境）
			if LINEAR_ADD_POOLS.has(pool_id):
				effective = effective_value * weight_sum(mounted.data.stack_max, mounted.layers)
			else:
				effective = decay_sum(effective_value, mounted.layers, mounted.data.decay_delta)
		sums[pool_id] = float(sums.get(pool_id, 0.0)) + effective
	_panel_cache = sums
	_panel_cache_gen = runtime_generation
	_panel_n = traits.size()
	_panel_add_knock = float(sums.get("add_knock", 0.0))
	return sums


func panel_knock_bonus() -> float:
	# add_knock 面板合计：缓存命中直读构建期快照（零遍历），失效时先重算再取
	aggregate_panel()
	return _panel_add_knock


func element_pool() -> Array[int]:
	# ELE 池候选元素（挂载序，weapon_base._element_pool 委托口）；每次返回独立副本，
	# 调用方会持有或 duplicate，不能让外部改到缓存本体
	if _elem_pool_gen == runtime_generation and _elem_pool_n == traits.size():
		return _elem_pool_cache.duplicate()
	var out: Array[int] = []
	for mounted in traits:
		if mounted.data != null and mounted.data.pool == GameConst.PoolClass.ELEM \
				and mounted.data.params.has("element"):
			out.append(int(mounted.data.params["element"]))
	_elem_pool_cache = out
	_elem_pool_gen = runtime_generation
	_elem_pool_n = traits.size()
	return _elem_pool_cache.duplicate()


func aggregate_add_entries() -> Array[Dictionary]:
	# add_atk 池 → DamageContext.add_entries（管线步骤 3 F3 衰减真源；面板段唯一入列池）
	var out: Array[Dictionary] = []
	# R14 直接叠加：每层一条贡献（层内全额；同 ID 混品级各按自身数值）；
	# R297 边际递减：超 stack_max 层乘 layer_weight（"layer"/decay_delta 记账键不变
	# ——管线侧零改动；管线 _effective_add 按 layer=1 直取 contrib）
	for mounted in traits:
		if mounted.data.pool != GameConst.PoolClass.ADD:
			continue
		if mounted.data.pool_id != &"add_atk":
			continue
		for k in range(mounted.layer_values.size()):
			var contrib := float(mounted.layer_values[k]) * mounted.value_mult \
				* layer_weight(mounted.data.stack_max, k + 1)
			out.append({
				"trait_id": mounted.data.id,
				"pool_id": mounted.data.pool_id,
				"layer": 1,                     # R14 直接叠加：每层全额（无衰减）
				"contrib": contrib,
				"decay_delta": mounted.data.decay_delta,
				"is_curse": float(mounted.layer_values[k]) < 0.0,
			})
	return out


func advance_cooldowns(p_game_delta: float) -> void:
	# 词条触发冷却推进（宿主 tick 期调用）
	for mounted in traits:
		if mounted.cooldown_left > 0.0:
			mounted.cooldown_left = maxf(mounted.cooldown_left - p_game_delta, 0.0)


func clear() -> void:
	# 归还清零（池断言前置）
	traits.clear()
	_hooked_cache.clear()                     # R210：挂钩面随词条清空失效
	_dispatch_lists.clear()                   # M2-A1-3：派发清单随词条清空失效
	_pre_built = false                        # R232 刀1c：词条面清空 → 贡献缓存失效
	_mult_n = -1                                # M2-A1-3：MULT 清单随词条面失效
	_live_read_cache = -1                     # R299 T3：载体元数据随词条面失效
	_panel_cache.clear()                      # R262b M3：面板聚合缓存随词条面失效
	_panel_cache_gen = -1
	_elem_pool_gen = -1                       # 元素候选池随词条面失效
	_depth = 0
	_dispatching = false
	_current_event = -1


func is_empty() -> bool:
	return traits.is_empty()


func size() -> int:
	return traits.size()


func fused_count() -> int:
	return _fused_count


static func decay_sum(p_value: float, p_layers: int, p_delta: float) -> float:
	# F3：T(n) = c × (1−δ^n)/(1−δ)；首层全额；δ≥1 退化为线性（校验层已拦 δ>0.92）。
	# 与管线 ModifierStack._effective_add 同式——本静态供面板/参数侧预览聚合。
	if p_layers <= 0:
		return 0.0
	if p_layers == 1:
		return p_value
	if p_delta >= 1.0:
		return p_value * float(p_layers)
	return p_value * (1.0 - pow(p_delta, float(p_layers))) / (1.0 - p_delta)


static func layer_weight(p_stack_max: int, p_layer: int) -> float:
	# R297 边际递减软折算：前 stack_max 层全额（w=1，存量构筑逐位不变）；超段第 i 层
	# w=1/(1+0.35×(i−stack_max))——调和型递减，每层正边际、渐近发散无封顶断崖
	if p_layer <= p_stack_max:
		return 1.0
	return 1.0 / (1.0 + 0.35 * float(p_layer - p_stack_max))


static func weight_sum(p_stack_max: int, p_layers: int) -> float:
	# R297：Σ w(i)（i=1..layers）——无 layer_values 的展开路（整数池直设层数）折算用
	var s := 0.0
	for i in range(1, p_layers + 1):
		s += layer_weight(p_stack_max, i)
	return s


static func _clone_trait(p_source: TraitBase) -> TraitBase:
	# 定义引用复制 + 层数/质变乘区保留 + 运行时状态重置（E-13：非深拷贝——TraitData 共享只读）
	var instance := TraitBase.new()
	instance.setup(p_source.data)
	instance.layers = p_source.layers
	instance.value_mult = p_source.value_mult
	return instance
