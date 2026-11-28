# scripts/core/damage/damage_pipeline.gd
# M-12 伤害结算管线（架构 §2.5 骨架签名 + §4.2 九步调用序列；B_spec §2 最终裁定实现）。
#
# 设计要点：
# · 九步顺序即护栏顺序（L5 幂等 → L2 衰减 → L3 结构钳制 → L4 总量封顶 → 审计广播），
#   禁止重排；同输入必同输出（配合固定 RNG 种子支撑模式 A/B/C 回归，A2 §2.4）。
# · 聚合与池护栏全部委托 ModifierStack（包 0 冻结件：F3 几何衰减/双层乘区合并/
#   名额 top-8/整体钳 8.0），本管线只编排不改聚合语义。
# · 死亡短路/无效输入返回 null（调用方对 null 直接跳过）；幂等命中返回缓存结果。
# · 目标侧 Enemy（包 2 在途）按架构 §2.11 窄接口 duck-typing 收窄点：
#   get_resist(element)/resist[] → 抗性；status_vuln → 状态易伤；
#   take_result/apply_damage → 扣血与 killed；字段或方法不存在时回退安全中性值
#   （抗性 0 / 易伤 0 / killed=false），包 2 合入后自然收紧为强类型。
class_name DamagePipeline
extends RefCounted

var _idempotent_cache: Dictionary = {}        # int64 键 -> DamageResult（每帧 begin_frame 清空）
var _rng_streams: Dictionary = {}             # stream_id -> RandomNumberGenerator（种子可注入）
var _stats: Dictionary = {}                   # {settles, reaction_settles, dropped_*, alarms, ...}

var _alarm_emitted: bool = false              # R_alarm 广播闸（一局一次；后续触发仅记审计+计数）
var _rxn_alarm_emitted: bool = false          # R_rxn 反应通道广播闸（集成包 B.6：独立双闸，同语义）
var _default_rng_seed: int = 0                # 未绑定流的确定性默认种子（保证同输入同输出）
var _last_flush: Dictionary = {}              # end_frame 增量基线（累计计数 → 帧增量落 DebugStats）
var _balance_fallback: BalanceTables = null   # GameConfig 未就绪兜底（schema 默认值即合法值）

# ── R232 T1b：结算段诊断计时（vc37 真机判读——刀3 标定输入） ──────────
# 口径=结算轴（resolve 全分支含顺延占位/-4 弃档 + 冲刷 _flush_entry 内 _resolve_core）；
# 反应通道 resolve_reaction 与弹侧 ctx 构建/词条预聚合（①②段）不在窗内——全链口径见
# probe_r232_knife FULL 臂。累计值经 settle_us_total() 出口，GameLoop.diag_counts 秒差分
# ÷ 结N 秒差分 → DebugStats 1Hz 行「结µs」（R231 快N 同款行尾直读键）。
const SETTLE_PROBE := true                    # 诊断计时闸（false=零打点原路径）
var _settle_us_total: int = 0                 # 结算轴累计 µs（局内累计，单调增）


func settle_us_total() -> int:
	# R232 T1b：结算轴累计 µs 读数（GameLoop 秒差分源；不入 _stats——避免 end_frame
	# 增量落账通道每帧多发一条 DebugStats 计数）
	return _settle_us_total


func reset_run_alarms() -> void:
	# R198（R192-low4）：告警双闸每局复位。pipeline 为进程级单实例（GameLoop.
	# _boot_build_actors 建立后跨局复用），原「一局一次」注释实为「进程一次」——闸置位后
	# 次局同条件超告警线不再广播（诊断可见性静默丢失）。R_alarm/R_rxn 双闸一并复位，
	# 语义更正为以局为界：start_run/continue_run 两条进局路径调用（restart_run 经
	# start_run 天然覆盖）。M1：进局同时清空结算队列——跨局条目全部丢弃计
	# settle_reset_drop（Enemy 池 uid 复用后旧条目落地会打满血新怪）。
	reset_run_queue()
	_alarm_emitted = false
	_rxn_alarm_emitted = false


func _init() -> void:
	_stats = {
		"settles": 0, "reaction_settles": 0, "dropped_dupe": 0,
		"dropped_dead": 0, "dropped_invalid": 0, "sanitized_negative": 0, "alarms": 0,
		"rxn_alarms": 0,
		"settle_deferred": 0, "settle_flush": 0, "settle_stale_flush": 0,
		"settle_flush_dead": 0, "settle_flush_reuse": 0, "settle_overload_drop": 0,
		# M1 统一结算队列：入队数 / 入队当步落地（结）/ 跨局清空丢弃（并入弃）/
		# 时间闸停下次数与停下时本可落地条数 / 白名单直结条数
		"settle_enqueued": 0, "settle_land_fresh": 0, "settle_reset_drop": 0,
		"settle_burst_fast": 0,   # M2-B1 专用落地路径条数（end_frame 落账 damage.settle_burst_fast）
		"time_gate_stops": 0, "time_gate_stop_entries": 0, "direct_settles": 0,
		"separate_drop": 0,   # R225 全弃档计数（-4 哨兵专用——仅供分离测量，玩法恒 0）
		"agg_merged": 0, "agg_flush": 0, "agg_overflow_defer": 0,
		# ↑ R236 A 案计数（OVERKILL_AGGREGATE 关=恒 0）：agg_merged=组内后续命中并入数、
		# agg_flush=组真结算数（结N 语义切换：聚合开=组数口径）、agg_overflow_defer=组数
		# 超帽并入 R223 顺延的组数（极端构筑回潮闸，深载结构性≈0）。
	}


# ── 公共入口（§2.5 冻结签名） ────────────────────────────────────

# R236 A 案：同帧同目标提交前聚合（回退开关——false=零扰动原路径，vc40 随包关态）。
# 依据：probe_r234_overkill_baseline.json S0——同帧同目标组 34804（39.1% 命中、组均
# 2.46 发、max 51），提交前聚合实测砍需求 −59.4%（47.5→19.3 提交/步 < 60Hz tier1 帽
# 48 → 顺N/弃N 结构性归零）。组键=纯 target_uid（跨源合并是收益主体——source_uid 为
# 弹级唯一（projectile_base.gd:858），对键 (source,target) 近零收益）。合并语义=R223
# 顺延合并同构：后续命中 base/flat 累积进首发袋，crit/乘区/元素参数不合并（首发参数
# 代表组——同构筑同参域实测零暴露；跨武器异参域=披露项，DPS 期望守恒 E[(Σd)×C]=
# Σd×E[C] 在同均值 C 域成立）。冲刷时点=dispatch_resolved_frame 头（⑧ 段——跳字当帧
# 起跳保真）；死亡短路在冲刷时点经 _flush_entry 复检（uid 复验同款）。依赖 CTX_REUSE
# （false 回退态聚合不启用——双回退开关叠加无意义）。默认恒 false：vc41 翻开试验被
# 开态电池 28 红否决（2026-10-06 证据 docs/qa/2026-10-06-R236-翻开态电池28红-证据.txt——
# 必暴/乘区链/元素反应等逐命中语义被首发代表破坏，DPS 期望守恒≠玩法语义守恒）。
# 后续=R236b 精化：合并域收窄到死目标 overkill（活目标逐命中不合并），收益重测后再议翻开。
static var OVERKILL_AGGREGATE: bool = false
const OVERKILL_FIFO_HARD_CAP := 256          # 旧 FIFO 的积压硬帽（仅 OVERKILL_AGGREGATE=true 且队列关时可达），不随 SETTLE_PENDING_HARD_CAP 调
var _frame_agg: Dictionary = {}               # target_uid → {"bag":…, "frame":…}（袋 shape
                                              # 与 R223 顺延项同构——超帽并 FIFO 零转换）
var _frame_agg_fifo: Array[int] = []          # 组创建序（冲刷保序=首发时序）

func resolve(p_ctx: DamageContext, p_source: int = SOURCE_OTHER, p_transfer: bool = false) -> DamageResult:
	# ★ 唯一公共结算入口（§4.2 九步序列，顺序禁止重排）。M1：p_source/p_transfer 供
	# 开态入队路径（来源计数 / ctx 所有权转移）；既有单参调用行语义逐位不变。
	# R232 T1b：结算段诊断计时包口（诊断 only 零行为改动——原主体整体移 _resolve_body，
	# 签名/语义逐位；两次 usec 读/命中 <0.1µs，桌面零扰动门 <0.1ms/帧不可达）。
	if SETTLE_PROBE:
		var t0 := Time.get_ticks_usec()
		var r := _resolve_body(p_ctx, true, p_source, p_transfer)
		_settle_us_total += Time.get_ticks_usec() - t0
		return r
	return _resolve_body(p_ctx, true, p_source, p_transfer)


func _resolve_body(p_ctx: DamageContext, p_allow_queue: bool = true,
		p_source: int = SOURCE_OTHER, p_transfer: bool = false) -> DamageResult:
	# 0. 入口防御（§六.4，先于九步，不改语义）：NaN/Inf → 丢弃；负 base_atk → 0 + 计数
	# R232 刀1d-①：_idem_key 一算多用（R220 刀8② 先例延伸）——原每结 2 次
	# （_check_idempotent + _cache_result）+ 每顺延再 1 次位拼接；
	# 现入口算一次向下传递（可选参缺省 -1=自算，直调调用方/回退零改动）。
	var key := _idem_key(p_ctx)
	if not _sanitize(p_ctx):
		_stats["dropped_invalid"] += 1
		return null
	# ① 幂等检查：(source_uid, target_uid, frame_stamp) 已结算 → 短路返回缓存结果
	# （预算闸之后：同帧重复命中先折返回真结果，不占预算不顺延——dupe 语义不动）
	var cached: DamageResult = _check_idempotent(p_ctx, key)
	if cached != null:
		_stats["dropped_dupe"] += 1
		return cached
	# ② 目标存活检查：dead/null → 丢弃 + 计数（E-06 死亡短路）
	if not _target_alive(p_ctx):
		_stats["dropped_dead"] += 1
		return null
	# R225 分离测量档（仅供测量，非玩法刀）：-4 全弃哨兵——把通过入口防御/幂等/存活
	# 三闸的全部待结算提交直接丢弃并计数 separate_drop，返回零值占位（与 -3 顺延占位
	# 同构：不落血/不入派发队/穿透与节拍照常消费——弹 tick 侧行为与结算臂逐位同构，
	# 两臂弹段差集≈纯结算成本）。理由：R224 §四读数二——~300-500µs/结算=弹段÷结算数
	# 的混组成上界（对刀不敏感即证），「帽内结算占弹段大头」需 tick-only 空载对照分离
	# 实测后再立验收门。语义边界：①占位同步写幂等缓存（R223 QA-2 先例——同帧同键
	# 重复命中折返 dropped_dupe，不入 separate_drop，计数口径=去重后的独立提交）；
	# ②跨帧无积压合并（全弃档无 FIFO，每条提交各自弃各计）；③反应通道 resolve_reaction
	# 不受影响（分离对象=弹段主结算链）；④-1/-2/-3/≥0 既有语义零改动。
	if settle_budget_override == -4:
		var ph_drop := _synthetic_deferred(p_ctx)
		_idempotent_cache[key] = ph_drop
		_stats["separate_drop"] += 1
		return ph_drop
	# R236 A 案：同帧同目标提交前聚合（OVERKILL_AGGREGATE 开 ∧ 战斗态 ∧ CTX_REUSE）。
	# 已有组 → base/flat 并入首发袋（R223 顺延累积分支同款语义）+ agg_merged
	# 计数，折返该组占位（不入队不双计——首发占位已入幂等缓存）；新目标 → 建组袋入
	# FIFO，返回合成占位（弹侧 _on_settled 对 deferred_merge 结果的容忍=R223 超帽先例
	# ——深载顺延态本就常态返回占位）。真结算推迟到 dispatch 头冲刷（_flush_frame_agg
	# ——⑧ 段时点，跳字当帧起跳）；组数超帽的余组并入 R223 顺延 FIFO（回潮闸）。
	# 注：同 (source,target,frame) 重复提交在 ① 幂等闸已折返（本块只见跨源组员）。
	if OVERKILL_AGGREGATE and _combat_armed and CTX_REUSE and not queue_on():
		var tkey := p_ctx.target_uid & GameConst.UID_MAX
		var agg: Dictionary = _frame_agg.get(tkey, {})
		if not agg.is_empty():
			var bag: Dictionary = agg["bag"]
			bag["base_atk"] = float(bag["base_atk"]) + p_ctx.base_atk
			bag["flat_bonus"] = float(bag["flat_bonus"]) + p_ctx.flat_bonus
			bag["last_frame"] = p_ctx.frame_stamp
			_stats["agg_merged"] += 1
			return agg["placeholder"]
		var ph_agg := _synthetic_deferred(p_ctx)
		_frame_agg[tkey] = {"bag": _bag_acquire(p_ctx), "frame": p_ctx.frame_stamp,
			"placeholder": ph_agg}
		_frame_agg_fifo.append(tkey)
		_idempotent_cache[key] = ph_agg
		return ph_agg
	# M1：开态（queue_on()）全部入队、返回占位，冲刷位统一落地——旧「结算帽 + FIFO 顺延」
	# 分支删除（关态 queue_on() 为假，直落 _resolve_core 与原 cap==0 路径逐位相同）。
	if p_allow_queue and queue_on():
		return _enqueue_ctx(p_ctx, key, p_source, p_transfer)
	return _resolve_core(p_ctx, key)


# ── R299 T3：结算批入口（DamageSimFacade 分块两相驱动消费；关臂零调用=逐位现状）──
# 批臂把整批命中的 ③-⑨ 一次原生调用完成（resolve_damage_batch），本三口是批臂在
# 管线侧的簿记挂点：admit=-4 全弃闸；apply=⑨b 写血+广播+缓存（与 _resolve_core 尾段
# 同序）；roll=预掷取流（掷骰留 GDScript——核零 RNG 承重）。
func admit_for_batch(p_ctx: DamageContext) -> DamageResult:
	# 返回 null=入批真结算；占位=-4 全弃（调用方立即回放 _on_settled）。
	# ①幂等/②存活由批臂守卫链保证不可达（生命周期去重/死亡短路先行）——
	# OVERKILL_AGGREGATE 开态批臂整体不启用（facade 前置闸）。M1：开态 _gate_ok() 为假
	# 批臂不可达，预算顺延分支删除（只剩 -4 全弃档）。
	if settle_budget_override == -4:
		var ph_drop := _synthetic_deferred(p_ctx)
		_idempotent_cache[_idem_key(p_ctx)] = ph_drop
		_stats["separate_drop"] += 1
		return ph_drop
	return null


func apply_batch_settled(p_target: Variant, p_result: DamageResult, p_key: int) -> void:
	# 批臂相位②：⑨b 写血（take_result 真链——盾几何/韧性/闪白原语义）→ 9c 广播 →
	# 9d 幂等缓存 → 计数（killed 以 take_result 实测回写——与核预测逐位一致）。
	# 入参目标节点非 ctx（弹侧 scratch 跨对复用——批臂折算记录存纯值）。
	p_result.killed = _apply_to_target_node(p_target, p_result)
	_broadcast(p_result)
	_cache_key(p_key, p_result)
	_stats["settles"] += 1


func balance_now() -> BalanceTables:
	# 批臂帧级护栏读数（与逐命中臂 _balance 同源同回退——位级一致）
	return _balance()


func count_stat(p_key: String, p_n: int = 1) -> void:
	# 批臂计数口（R299 T3——与逐命中臂同 _stats 键）
	_stats[p_key] = int(_stats.get(p_key, 0)) + p_n


func roll_crit_rand(p_stream_id: int) -> float:
	# 批臂预掷取流（与 _roll_crit 同流同法——掷点位置=批构造期，消费序与逐命中臂同构）
	return _get_rng(p_stream_id).randf()


func add_settle_us(p_us: int) -> void:
	# 批臂结算轴计时入账（R232 T1b 口径——对拍 DebugStats 结µs 读数）
	_settle_us_total += p_us


func _resolve_core(p_ctx: DamageContext, p_key: int = -1, p_crit: int = -1) -> DamageResult:
	# ③~⑨ 九步主体（resolve 前置闸通过后的真结算；R223 刀R 冲刷路径共用）。
	# R220 刀8③：ModifierStack 复用（借出即全字段重置——重置清单见 _acquire_stack）；
	# DamageAudit 仍每命中 new（p_result.audit = p_stack.audit 使 audit 随 DamageResult
	# 逃逸到五订阅者/测试断言——复用=跨命中污染，方案书刀8-③ 评审修正）；
	# DamageResult 每命中 new 不动。
	# R232 刀1d-②：_balance() 入口取一次向下传递（原 ③④⑤⑨a 四次 autoload 链读）；
	# 可选参缺省 null=各步自算（直调调用方/回退零改动）。
	var bal := _balance()
	var stack := _acquire_stack()
	stack.audit = DamageAudit.new()
	_resolve_depth += 1
	# ③ Add 池聚合（同 ID 叠层 F3 衰减 + 跨 ID 线性 + 负贡献全额 + F4 池钳）
	_aggregate_add(p_ctx, stack, bal)
	# ④ Flat 加入（Σ_flat ≤ f_flat × base_atk 比例钳制）
	_apply_flat(p_ctx, stack, bal)
	# ⑤ 乘区聚合（聚合层合并 → 防御层去重 → 单区 cap → 名额 top-8 → 整体钳 8.0）
	_aggregate_mults(p_ctx, stack, bal)
	# ⑥ Local 池独立聚合（不入名额、不受 cap_prod，自有 cap_local，F-15）
	_aggregate_local(p_ctx, stack)
	# ⑦ 暴击掷骰（独立 RNG 流；HIT_NO_CRIT → C=1，不掷骰不消耗序列）。
	# M1：p_crit >= 0 = 入队时预掷结果（0/1——落地重放，不再消费流）
	var crit := p_crit == 1 if p_crit >= 0 else _roll_crit(p_ctx)
	var result := DamageResult.new()
	_populate_result(p_ctx, stack, crit, result)   # ⑦b 四段中间量落字段（S/M/L/C + 表现级派生）
	# ⑧ 目标侧修正：V = (1 − resist[element]) × (1 + 状态易伤)
	_apply_target_side(p_ctx, stack, result)
	# ⑨ 终值钳制 + R_alarm 双闸 + killed 判定 → 广播 → 幂等缓存写入
	_finalize(p_ctx, stack, result, bal)
	_broadcast(result)
	_cache_result(p_ctx, result, p_key)
	_resolve_depth -= 1                        # R220 刀8③：复用栈深度哨兵（见 _acquire_stack）
	_stats["settles"] += 1
	return result


func _resolve_burst(p_e: DamageQueueEntry) -> DamageResult:
	# 迸裂票据专用落地路径（M2-B1）：票据上下文三池全空、crit_chance=0、预掷 crit=0，
	# _resolve_core 对它是一条固定函数——同表达式同读取次序直写一遍，不建 ctx 不取栈；
	# 读目标仍走拆出的同一批函数（tags/status_vuln 反射读原样保留）。
	var bal := _balance()
	var audit := DamageAudit.new()
	var tgt: Enemy = p_e.b_target
	# ③~⑥ 空池取值（与 ModifierStack 空输入早退逐字段相同：add_sum=0 / flat 过同一
	# 钳位判断 / mult 空池早退写 compressed+pool_count+mult_product / local_product=1）
	var flat := 0.0
	var flat_cap := bal.flat_ratio_cap * p_e.b_base_atk
	if flat > flat_cap:
		flat = flat_cap
		audit.clamped_flat = true
	var mult := minf(1.0, bal.cap_prod)
	audit.compressed = 1.0 > bal.cap_prod
	audit.pool_count = 0
	audit.mult_product = mult
	var result := DamageResult.new()
	result.panel_snapshot = p_e.b_base_atk * (1.0 + 0.0) + flat
	result.mult_product = mult
	result.local_product = 1.0
	result.is_crit = false
	result.element = GameConst.Element.KIN
	result.source_uid = p_e.b_source_uid
	result.target_uid = p_e.b_target_uid
	result.target_tags = int(tgt.get("tags")) if tgt != null and is_instance_valid(tgt as Object) else 0
	result.frame_stamp = p_e.b_frame
	result.pos = p_e.b_pos
	result.audit = audit
	var is_reaction := (p_e.b_hit_flags & GameConst.HIT_IS_REACTION) != 0
	var is_dot := (p_e.b_hit_flags & GameConst.HIT_IS_DOT) != 0
	if is_reaction:
		result.feel_level = GameConst.FeelLevel.CATALYST
		result.popup_style = GameConst.PopupStyle.REACTION
	elif is_dot:
		result.feel_level = GameConst.FeelLevel.HIT
		result.popup_style = GameConst.PopupStyle.DOT
	else:
		result.feel_level = GameConst.FeelLevel.HIT
		result.popup_style = GameConst.PopupStyle.NORMAL
	# ⑧ 目标侧（同 _apply_target_side 的免疫判定串；元素恒 KIN、target_resist 兜底 0.0）
	var immune_hit := false
	if tgt != null and is_instance_valid(tgt as Object):
		var immune := false
		if tgt is Enemy:
			immune = (tgt as Enemy).is_elem_immune(GameConst.Element.KIN)
		elif (tgt as Object).has_method(&"is_elem_immune"):
			immune = bool((tgt as Object).call(&"is_elem_immune", GameConst.Element.KIN))
		if immune:
			immune_hit = true
			result.immune = true
			result.target_factor = 0.0
			result.feel_level = GameConst.FeelLevel.HIT
			result.popup_style = GameConst.PopupStyle.IMMUNE
			result.is_crit = false
	if not immune_hit:
		result.target_factor = (1.0 - _read_resist_of(tgt, GameConst.Element.KIN, 0.0)) \
			* (1.0 + _read_status_vuln_of(tgt))
	# ⑨ 终值 + 告警 + killed（is_crit 恒 false → c=1.0；广播/缓存次序与 _resolve_core 一致）
	var raw := result.panel_snapshot * result.mult_product * result.local_product * 1.0 \
		* result.target_factor
	var alarm_ratio := bal.r_alarm_ratio
	var final_val := clampf(raw, 0.0, maxf(p_e.b_base_atk * alarm_ratio, 0.0))
	if not is_finite(final_val):
		final_val = 0.0
	result.final_value = final_val
	if p_e.b_base_atk > 0.0:
		audit.ratio = result.panel_snapshot * result.mult_product \
			* result.local_product * 1.0 / p_e.b_base_atk
		if audit.ratio > alarm_ratio:
			audit.alarm = true
			_stats["alarms"] += 1
	else:
		audit.ratio = 0.0
	result.killed = _apply_to_target_node(tgt, result)
	_broadcast(result)
	_cache_key(p_e.idem_key, result)
	_stats["settles"] += 1
	_stats["settle_burst_fast"] += 1
	return result


func resolve_reaction(snapshot_atk: float, coefficient: float, p_ctx: DamageContext) -> DamageResult:
	# F20/F21 反应独立结算通道：D = χ_rxn × φ × S_snap（快照面板，不含乘区/Local/暴击）。
	# · snapshot_atk：触发时刻面板快照 S_snap（来源：先前结算结果的 panel_snapshot 字段）
	# · coefficient：χ_rxn × φ（反应系数 × 反应强化乘区，由 ElementalSystem 侧聚合后传入）
	# · p_ctx：ElementalSystem 预构造（target/pos；element 字段承载 GameConst.ReactionType
	#   中性 ID，供 reaction_triggered 广播——反应通道专用约定）
	# 上界：D ≤ S_snap × r_alarm_ratio（独立告警线，同 R_alarm 双闸机制；R_rxn 专用值
	# 待 A3 落数后在 BalanceTables 扩展字段替换此默认口径）。
	if not is_finite(snapshot_atk) or not is_finite(coefficient) \
			or snapshot_atk < 0.0 or coefficient < 0.0:
		_stats["dropped_invalid"] += 1
		return null
	p_ctx.hit_flags |= GameConst.HIT_IS_REACTION    # 强制反应标记（⑦ 跳过掷骰 + REACTION 表现级）
	var key := _idem_key(p_ctx)
	var cached: DamageResult = _check_idempotent(p_ctx, key)
	if cached != null:
		_stats["dropped_dupe"] += 1
		return cached
	if not _target_alive(p_ctx):
		_stats["dropped_dead"] += 1
		return null

	# M1：保帧模式反应入队（排冲刷位统一落地）；关态不进分支、直落反应核——
	# 原「预算耗尽顺延」分支删除。boost_mode() 条件保留（D11：反应通道沿用现行额外条件）。
	if queue_on() and PerfGovernor.boost_mode():
		return _enqueue_reaction(snapshot_atk, coefficient, p_ctx, key)

	return _resolve_reaction_core(snapshot_atk, coefficient, p_ctx, key)


func _resolve_reaction_core(snapshot_atk: float, coefficient: float, p_ctx: DamageContext, p_key: int = -1) -> DamageResult:
	# R220 刀8③：反应通道同构复用（ModifierStack 借出重置；DamageAudit 每命中 new）
	var stack := _acquire_stack()
	stack.audit = DamageAudit.new()
	_resolve_depth += 1
	var result := DamageResult.new()
	_populate_result(p_ctx, stack, false, result)   # 空聚合占位（元数据/表现级派生）
	result.panel_snapshot = snapshot_atk             # 快照口径：覆盖 ctx 面板字段（含加算池的终值）
	var d := coefficient * snapshot_atk
	var alarm_ratio := _balance().r_rxn_ratio      # R_rxn 反应独立告警线（集成包 B.6 落字段，原 ×500 兜底）
	result.final_value = clampf(d, 0.0, maxf(snapshot_atk * alarm_ratio, 0.0))
	if not is_finite(result.final_value):
		result.final_value = 0.0                     # NaN 兜底（±Inf 已被 clamp 正确钳制）
	stack.audit.ratio = coefficient if snapshot_atk > 0.0 else 0.0
	if snapshot_atk > 0.0 and coefficient > alarm_ratio:
		stack.audit.alarm = true
		_stats["rxn_alarms"] += 1
	result.killed = _apply_to_target(p_ctx, result)  # 9b killed 判定（死亡只执行一次）
	_broadcast(result)
	if stack.audit.alarm and not _rxn_alarm_emitted:
		# R_rxn 双闸（同 R_alarm 语义：一局一次广播，后续仅记审计+计数）
		_rxn_alarm_emitted = true
		EventBus.emit_damage_alarm(result)
	EventBus.emit_reaction_triggered(int(p_ctx.element), p_ctx.pos, p_ctx.target_uid)
	_cache_result(p_ctx, result, p_key)
	_resolve_depth -= 1                        # R220 刀8③：复用栈深度哨兵
	_stats["reaction_settles"] += 1
	return result


func _resolve_reaction_core_flushed(p_ctx: DamageContext) -> DamageResult:
	var snap := p_ctx.flat_bonus
	var total_d := p_ctx.base_atk
	var coef := total_d / snap if snap > 0.0001 else 1.0
	return _resolve_reaction_core(snap, coef, p_ctx)


@warning_ignore("unused_parameter")
func begin_frame(frame: int = -1, p_combat: bool = true) -> void:
	# GameLoop 投射物阶段前挂接：清幂等缓存（§4.1 缓存每帧清空）。
	# frame 为调用方帧号对账参数（幂等键第三元取 ctx.frame_stamp；默认参数兼容架构
	# §2.5 无参签名 begin_frame()，两种调用形态等价）。
	# R221 修轮 D1：带参调用同步 _cur_frame_stamp（dispatch 过期守卫的帧基准——
	# GameLoop 传 frame_stamp，无参调用/测试直构保持 -1 守卫关闭）。
	# R223 修轮（评审下次项升级）：p_combat=本帧战斗态（GameLoop state==PLAYING）——
	# 暂停/选卡窗（AC-16.2 战斗完全冻结契约）内积压不冲刷不强冲（冻结世界零落账），
	# 恢复战斗首帧统一冲刷（过期窗按游戏帧计——含暂停期推进，超窗项恢复即强冲落账）。
	# M1：帧界切换先记账（上一步入队未落地的条计入「顺」——与 end_frame 各调一次，幂等；
	# 未计数的条恒是队尾一段，队首落地/丢弃不动队尾）。
	if frame >= 0 and frame != _cur_frame_stamp:
		_count_carry()
	if frame >= 0:
		_cur_frame_stamp = frame
	_combat_armed = p_combat
	_idempotent_cache.clear()
	_agg_residual_to_pending()                 # R236：残留组并入顺延（⑧ 冲刷后的 FIFO 应空——防御口）
	if p_combat:
		_drain_pending_budget()
	else:
		_settle_left = 0                # 暂停期预算不武装——偶发泄漏 resolve 走顺延，恢复后冲刷


func end_frame() -> void:
	# GameLoop 帧末挂接：遥测计数增量落 DebugStats（累计值 → 本帧增量）
	# R220 刀11：damage_resolved 帧队列在此只清空不派发（兜底——正常派发时点=⑧ UI 段
	# 前 game_loop dispatch_resolved_frame；帧序最末清队防异常帧残留跨帧派发）
	# R221 修轮 D1：批化态下本清队击穿 Fix C 顺延语义（dispatch 留队余量同帧被清，
	# 深载超帽事件静默丢失——QA P3/评审 blocker 同锤）——批化态队列归 dispatch 自管：
	# 正常余量保序跨帧续派，跨局/超载残留由 dispatch 过期守卫（STALE_FRAME_WINDOW）
	# 前缀丢弃，本口不再清队；回滚开关 false 时队列本就不入（即时派发），清空为无操
	# 作保留。
	if not DAMAGE_RESOLVED_BATCHED:
		_resolved_queue.clear()
	# M1：顺延记账 → 队峰 → 冲刷后余量观测（EWMA，最近观测占 1/8）→ 硬帽只裁滞留积压
	_count_carry()
	if _q_size > _queue_peak_window:
		_queue_peak_window = _q_size
	if _flush_end_us >= 0:
		var obs_post := float(maxi(Time.get_ticks_usec() - _flush_end_us, 0))
		_ewma_post_us = obs_post if _ewma_post_us < 0.0 \
			else _ewma_post_us + (obs_post - _ewma_post_us) * 0.125
		_flush_end_us = -1
	if _combat_armed:
		_agg_residual_to_pending()             # R236：⑧ 冲刷后残留并入顺延（异常帧防御）
		_end_frame_pending_maintenance()
		_queue_maintenance()                   # M1：硬帽只裁冲刷之后仍滞留的积压
	for key in _stats:
		var cur := int(_stats[key])
		var prev := int(_last_flush.get(key, 0))
		if cur != prev:
			DebugStats.count(StringName("damage." + String(key)), cur - prev)
		_last_flush[key] = cur
	# M2 观测：队峰 / 延峰峰值按增量落成累计键——计数器值恒等于进程内峰值（同段其他累计键同为进程累计）
	if _queue_peak_window > _queue_peak_run:
		DebugStats.count(&"damage.queue_peak_run", _queue_peak_window - _queue_peak_run)
		_queue_peak_run = _queue_peak_window
	if _delay_peak_window > _delay_peak_run:
		DebugStats.count(&"damage.delay_peak_run", _delay_peak_window - _delay_peak_run)
		_delay_peak_run = _delay_peak_window


# ── R220 刀8③：ModifierStack per-frame 复用件（回滚开关） ────────────
const REUSE_MODIFIER_STACK := true           # false=每次 new 原路径（一键回退）
var _reused_stack: ModifierStack = null      # 顺序复用栈（resolve 无同步重入——借出即重置）
var _resolve_depth: int = 0                  # 深度哨兵：嵌套 resolve（如 bank-shot 弹片在
                                             # inject 期先行 resolve）各取新件防跨层改写


func _acquire_stack() -> ModifierStack:
	# R220 刀8③：ModifierStack 复用借出——每命中省 1 次 RefCounted 分配（原 :63-64/:107-108
	# 两分配点）。per-use 全字段重置清单（ModifierStack 全部 7 字段，借出即清）：
	#   add_pool_sum.clear() / flat_clamped=0.0 / mult_pools.clear() /
	#   resolved_mults.clear() / product_clamped=1.0 / local_product=1.0 /
	#   audit=由调用方紧跟赋新 DamageAudit（不复用——audit 随 DamageResult 逃逸）。
	# DamageAudit / DamageResult 不复用（评审修正：audit 复用=先前 result 的审计被后续
	# 命中改写的跨命中污染，比漏清更隐蔽）。深度哨兵>0（嵌套 resolve）时各取新件。
	if REUSE_MODIFIER_STACK and _resolve_depth <= 0:
		if _reused_stack == null:
			_reused_stack = ModifierStack.new()
		var s := _reused_stack
		s.add_pool_sum.clear()
		s.flat_clamped = 0.0
		s.mult_pools.clear()
		s.resolved_mults.clear()
		s.product_clamped = 1.0
		s.local_product = 1.0
		return s
	return ModifierStack.new()


# ── R220 刀11：damage_resolved 帧队列（回滚开关） ───────────────────
const DAMAGE_RESOLVED_BATCHED := true        # false=即时同步派发 EventBus 原路径（一键回退）
const DISPATCH_FRAME_CAP := 48               # R221 Fix C：每帧派发帽（条）——cap1 低帧率下单步
                                              # ~90 条结算全量突发派发 5 订阅者（popup 合并桶/
                                              # HUD 批存/relic/gamefeel/sfx）是「他/跳」尖峰主源；
                                              # 48 ≥ 轻载结N/步均值的 2 倍余量（结N≤2100/s ÷
                                              # 60fps ≈ 35/步），深载余量保序顺延下帧消化
const STALE_FRAME_WINDOW := 30               # R221 修轮 D1：顺延项过期窗（游戏帧 ≈0.5s@60Hz，
                                             # 双向距离判——GameConfig 2^24 回绕安全）
# R233 T3 决策6-R2：30Hz 档（与帽同谓词联动，见 SETTLE_BUDGET_T1_30HZ 注块）——
# 96 条/步=比例平价（≈2880/s=60Hz 原口径，反馈不比现状更糟）；15 帧=0.5s 时间语义
# 守恒（顺延亏空有界卸载兜底窗，不无界增长）。原 const 值不动（r221 套件直断言 48/30）。
const DISPATCH_FRAME_CAP_30HZ := 96          # 每步派发帽 30Hz 档（192 条/步=vc38 条件触发，
                                             # 与帽 240 同族——AC-V② 体感不足+stale_drop 超口径时触发）
const STALE_FRAME_WINDOW_30HZ := 15          # 派发顺延过期窗 30Hz 档
# R299 90 档两族（承重终审）：每帧帽族 ÷1.5 取整——DISPATCH 48→32（32×90==48×60
# =2880/s 每秒总量守恒）；时间窗族 ×1.5——WINDOW 30→45（45/90==30/60==0.5s 秒值
# 守恒，沿 :433/:435 30Hz 先例时间语义方向；禁照抄单一 ÷1.5 到窗口族=顺延强冲窗
# 错紧 2.25×）。60/30 档原值不动；秒值/每秒总量恒等断言=qa_r299_fixed_step C 组。
const DISPATCH_FRAME_CAP_90HZ := 32          # 每步派发帽 90Hz 档（每秒总量守恒族）
const STALE_FRAME_WINDOW_90HZ := 45          # 派发顺延过期窗 90Hz 档（时间窗族 ×1.5）
var _resolved_queue: Array[DamageResult] = []  # 帧内结算结果保序队列（⑧段前统一派发）
var _cur_frame_stamp: int = -1               # begin_frame 注入的当前游戏帧号（-1=未知 → 过期
                                              # 守卫关闭，兼容无参调用/测试直构管线）


func dispatch_resolved_frame() -> void:
	# R220 刀11 派发口（GameLoop PLAYING 分支 ⑧ UI 段前调用——最后一个结算产生段之后）：
	# 帧队列保序逐条经 EventBus.emit_damage_resolved 派发（popup merge/暴击升格逐条时序
	# 依赖保序；popup tick 在 _tick_ui 内 ⇒ 跳字当帧起跳）。队列空时零成本直返。
	# R221 Fix C：每帧至多 DISPATCH_FRAME_CAP 条，余量保序留在队头下帧续派（原地
	# 前移免分配）；顺延计数 dispatch_deferred 可观测（真机诊断「他」尖峰对照）。
	# R221 修轮 D1（QA/评审同锤 blocker）：顺延余量的存续由两处共同保证——
	# ① end_frame 批化态不再清队（下条注释）；② 本口前缀丢弃过期项（跨局残留/极端
	# 超载下的诚实卸载：过期窗外的顺延已无时序意义，静默丢弃计数 dispatch_stale_drop）。
	# R236 A 案：聚合冲刷挂本口最前（先于空队早退——聚合开时弹段零即时结算，队列为空
	# 是常态，冲刷产出的真结算结果恰在本口统一派发=跳字当帧起跳时点不变）。
	_flush_frame_agg()
	if _resolved_queue.is_empty():
		return
	var drop_from := 0
	if _cur_frame_stamp >= 0:
		var win := stale_frame_window_now()    # 一次调用内不变，不逐条重算
		while drop_from < _resolved_queue.size() \
				and absi(_dispatch_age_stamp(_resolved_queue[drop_from]) - _cur_frame_stamp) > win:
			drop_from += 1
	if drop_from > 0:
		DebugStats.count(&"dispatch_stale_drop", drop_from)
		for i in range(drop_from, _resolved_queue.size()):
			_resolved_queue[i - drop_from] = _resolved_queue[i]
		_resolved_queue.resize(_resolved_queue.size() - drop_from)
		if _resolved_queue.is_empty():
			return
	var total := _resolved_queue.size()
	var cap := dispatch_frame_cap_now()
	if queue_on():
		# 开态一步最多落 落地帽 + 过期强制落地帽 条（过期条、未过期条各吃各的预算），另留原帽
		# 给当步白名单直结——派发帽小于一步落地数时事件积压，过窗即被上面的过期守卫丢弃（关态仍用表值）
		cap = landing_cap_now() + stale_force_cap_now() + cap
	var n := mini(total, cap)
	for i in n:
		EventBus.emit_damage_resolved(_resolved_queue[i])
	if n < total:
		DebugStats.count(&"dispatch_deferred", total - n)
		for i in range(n, total):
			_resolved_queue[i - n] = _resolved_queue[i]
		_resolved_queue.resize(total - n)
	else:
		_resolved_queue.clear()


static func _dispatch_age_stamp(p_r: DamageResult) -> int:
	# 过期守卫的帧基准：开态落地结果记了入派发队帧就用它（命中帧可能已过窗）；没记的按命中帧
	return p_r.dispatch_enq_frame if p_r.dispatch_enq_frame >= 0 else p_r.frame_stamp


# ── R223 刀R：全局每帧结算预算（深载突发削峰） ──────────────────────
# vc29 实锤：敌120 无尽16 深载结N 1000-2600/s（均值 43/帧）叠加死亡新星级联的帧内
# 突发（尖峰他 33-126ms ≈ 单帧 200-400 结算——resolve 九步+每结算 DamageResult/
# DamageAudit/breakdown 字典分配，及其在次帧 begin_frame 幂等缓存清空时的成批析构
# 全落未归因段）。刀＝帧级预算帽：超帽命中 FIFO 顺延（同 (source,target) 对 base/
# flat 累积——一次掷骰 E[Σ]=Σ×E[单发]，期望 DPS 守恒），积压帧头按预算冲刷、
# 12 帧过期强冲（击杀时序后移 ≤0.2s 体感边界）、硬帽诚实丢弃（持续超载保底）。
# 顺延返回零值占位 DamageResult（deferred_merge=true）：不落血/不入派发队/无跳字，
# 调用方穿透消耗/命中序数/节拍照常（weapon_base.settle_aoe / projectile_base.
# _on_settled / laser _settle_one_tick / orbit _charge_settle 四路尾段均已核实只在
# 桩管线才本侧落血——零值占位无双血）。
# 门控（_settle_cap_now）：mobile ∧ 帧率优先 ∧ tier1-3（tier1 帽 96 / tier2、tier3
# 帽 192——二cv#8 帧率：tier3 并档，vc48 全程调3 时削峰器曾恒缺席）——特效优先/
# 桌面/headless 恒 0=零扰动（r220_simchain 等 tier 注入+结算共存的既有套件不受自动门
# 影响；测试经 settle_budget_override 显式驱动）。
# R225：另设 -4 全弃档（**仅供分离测量**，非玩法刀）——resolve 层把全部待结算提交
# 直接丢弃并计数 separate_drop，语义与边界见 resolve 内 R225 注块。
const SETTLE_BUDGET_T1 := 96                   # tier1（低特效深谷）每帧真结算帽
const SETTLE_BUDGET_T2 := 192                  # tier2（中特效）每帧真结算帽
const SETTLE_STALE_FRAME := 12                 # 顺延过期窗（游戏帧 ≈0.2s@60Hz——强冲边界）
const SETTLE_PENDING_HARD_CAP := 4096          # 积压硬帽（触顶=丢最老条目即丢伤害，须留足繁忙余量）
# M2-E1(b)：落地帽三档 ×2（落地单条成本约减半，帽×成本不变）；积压硬帽 256→4096（手机等效门工况队峰
# 约 1500，默认 256 本身就触顶丢伤害）。
const SETTLE_STALE_FORCE_CAP := 96             # 过期强制落地帽 60Hz 档（不受时间闸保护的落地量上限）
const CTX_POOL_CAP := 256                      # ctx 池 / 字段袋池还池上限（与积压硬帽脱钩，防驻留膨胀）
# ── R233 T3 决策6：30Hz 档位常量（const 断言保护策略——选择器按 GameLoop.sim30_effective()
#    单源谓词选表，禁任何一参与开关脱钩——防半回退态；DISPATCH_FRAME_CAP=48 /
#    STALE_FRAME_WINDOW=30（上方 R220 刀11 块）+ MAGNET_ABSORB_PER_FRAME=24（game_loop）
#    原值不动）。
#    供给算术：帽×步率——tier1 192×30=5760/s / tier2 384×30=11520/s（M2-E1(b) 后）；
#    SETTLE_STALE 12→6 帧=0.2s 时间语义守恒（12 帧@30Hz=0.4s 会把击杀后移体感翻倍）；
#    DISPATCH 96/步=比例平价（≈2880/s=60Hz 原口径，反馈不比现状更糟）；
#    STALE_FRAME_WINDOW 15 帧=0.5s 时间语义守恒（派发亏空有界卸载兜底窗）。
const SETTLE_BUDGET_T1_30HZ := 192             # tier1 30Hz 档（vc38 真机标定项）
const SETTLE_BUDGET_T2_30HZ := 384             # tier2 30Hz 档（R4 T8 定案 192、M2-E1(b) 同比例 ×2；
                                               # vc38 真机终审）
const SETTLE_STALE_FRAME_30HZ := 6             # 顺延过期窗 30Hz 档（≈0.2s 时间语义守恒）
const SETTLE_STALE_FORCE_CAP_30HZ := 192       # 过期强制落地帽 30Hz 档
# R299 90 档两族（承重终审）：每帧帽族 ×1.5——BUDGET 96/192→64/128（64×90==96×60
# =5760/s 每秒总量守恒，M2-E1(b) 后）；时间窗族 ×1.5——STALE 12→18（18/90==12/60=0.2s
# 秒值守恒，沿上方 30Hz 先例时间语义守恒方向）。
const SETTLE_BUDGET_T1_90HZ := 64              # tier1 90Hz 档（每秒总量守恒族）
const SETTLE_BUDGET_T2_90HZ := 128             # tier2 90Hz 档（128×90==192×60=11520/s）
const SETTLE_STALE_FRAME_90HZ := 18            # 顺延过期窗 90Hz 档（时间窗族 ×1.5=0.2s 守恒）
const SETTLE_STALE_FORCE_CAP_90HZ := 64        # 过期强制落地帽 90Hz 档
static var settle_budget_override: int = -1    # -1=真机自动门 / -2=强制关 / -3=自动门
                                              # （模拟 mobile——tier 映射分支无头可测）/
                                              # ≥0=强制帽（测试）/ -4=全弃档（R225 分离
                                              # 测量专用——resolve 全部丢弃并计数
                                              # separate_drop，仅供探针勿在玩法路径置位）
var _settle_left: int = 0                      # 本帧剩余预算（begin_frame 重置=帽值-冲刷）
var _combat_armed: bool = true                 # R223 修轮：本帧战斗态（begin_frame 注入——
                                              # 暂停/选卡窗内冲刷与帧末维护挂起）
var _pending_pair: Dictionary = {}             # pair_key -> {"ctx": DamageContext, "frame": int}
                                              # （CTX_REUSE=false 原路径）/ {"bag": Dictionary,
                                              # "frame": int}（R232 刀1b 字段袋路径）
var _pending_fifo: Array[int] = []             # pair_key 先入先出（冲刷序；同对合并不重排）

# ── R232 刀1b：DamageContext 复用 + pending 字段袋（回滚开关） ─────────
# 弹侧 ctx 成员级复用（projectile_base._ctx_scratch，借出即全字段重置）解除「每命中 1 次
# RefCounted 分配+三池数组重建」；顺延积压从「持有 ctx 对象」改「纯值字段袋」（分析
# AC-3：全仓唯一跨帧持有者=_pending_pair，词条 handle 九族派发期内只读——完整档放行），
# 冲刷用 pipeline 侧复用 ctx 从袋重建再走 _resolve_core（重建值=顺延时快照，九步输入
# 与原 held-ctx 路径逐位相同）。false=两条路径双双回落原实现（一键回退，一键回退先例
# REUSE_MODIFIER_STACK/POOLING_ENABLED）。
static var CTX_REUSE: bool = true
var _flush_ctx: DamageContext = null           # 冲刷侧复用 ctx（袋→ctx 重建件；顺延路径
                                              # 专用——与弹侧 scratch 无交集，帧界使用）
var _bag_pool: Array[Dictionary] = []          # 袋对象池（冲刷/丢弃还池；容量=CTX_POOL_CAP，
                                              # 同量级封顶，防驻留膨胀）


# ── M2-A2：入队谓词缓存（_settle_cap_now 直算包装） ─────────────────────
static var queue_cache_override: int = -1      # -1 开 / 0 关（关 = 每次直算，回退臂）
static var queue_cache_check: bool = false     # 双算对拍开关（测试用）：缓存命中处同步直算
static var queue_cache_mismatch: int = 0       # 对拍不等计数（普通静态整数，不进 DebugStats/DIAG）
static var queue_cache_checked: int = 0        # 对拍次数（同上；测试断言真的对拍过）
static var _qcap_key_budget: int = 0           # 缓存键 8 分量 + 缓存值（_qcap_has 为有效位）
static var _qcap_key_mobile: int = 0
static var _qcap_key_fp: bool = false
static var _qcap_key_tier: int = 0
static var _qcap_key_sim30: int = 0
static var _qcap_key_30en: bool = false
static var _qcap_key_s90c: int = 0
static var _qcap_key_s90f: bool = false
static var _qcap_val: int = 0
static var _qcap_has: bool = false


static func _settle_cap_now() -> int:
	# 直算的缓存包装。键 = _settle_cap_now_direct 的全部 8 个输入（mobile_override /
	# frame_priority 与 effective_tier 返回值 / sim30_override / SIM_30HZ_ENABLED /
	# _sim90_cache / _sim90_fallback / settle_budget_override）——给直算加输入而不进
	# 键 = 读陈旧值，键清单与直算函数体必须同改。
	if settle_budget_override >= 0:
		return settle_budget_override
	if settle_budget_override == -2:
		return 0
	if settle_budget_override == -4:
		return 0
	# 非手机关态直返：不建缓存键（桌面默认路径每次命中都走到这里）
	if settle_budget_override != -3 and not GameConfig.is_mobile():
		return 0
	if queue_cache_override == 0:
		return _settle_cap_now_direct()
	var k_mobile := GameConfig.mobile_override
	var k_fp := PerfGovernor.frame_priority()
	var k_tier := PerfGovernor.effective_tier()
	var k_sim30 := GameLoop.sim30_override
	var k_30en := GameLoop.SIM_30HZ_ENABLED
	var k_s90c := GameLoop._sim90_cache
	var k_s90f := GameLoop._sim90_fallback
	if _qcap_has and settle_budget_override == _qcap_key_budget \
			and k_mobile == _qcap_key_mobile and k_fp == _qcap_key_fp \
			and k_tier == _qcap_key_tier and k_sim30 == _qcap_key_sim30 \
			and k_30en == _qcap_key_30en and k_s90c == _qcap_key_s90c \
			and k_s90f == _qcap_key_s90f:
		if queue_cache_check:
			queue_cache_checked += 1
			if _settle_cap_now_direct() != _qcap_val:
				queue_cache_mismatch += 1
		return _qcap_val
	var v := _settle_cap_now_direct()
	_qcap_key_budget = settle_budget_override
	_qcap_key_mobile = k_mobile
	_qcap_key_fp = k_fp
	_qcap_key_tier = k_tier
	_qcap_key_sim30 = k_sim30
	_qcap_key_30en = k_30en
	_qcap_key_s90c = GameLoop._sim90_cache     # 直算会把 -1 惰性写成 0/1——存直算后的值
	_qcap_key_s90f = k_s90f
	_qcap_val = v
	_qcap_has = true
	return v


static func _settle_cap_now_direct() -> int:
	# 预算帽解析（每帧一次于 begin_frame；resolve 逐命中直读——门参数会话内短窗稳定，
	# 逐命中重读保证 tier 档变即时生效）。-3=无头测试的「模拟真机」哨兵：跳过
	# GameConfig.is_mobile() 检查直入 tier 映射（tier_override 注入即生效）——
	# 自动门真机语义与测试口径共用同一条映射分支。
	if settle_budget_override >= 0:
		return settle_budget_override
	if settle_budget_override == -2:
		return 0
	if settle_budget_override == -4:
		return 0                            # R225 全弃档：预算恒 0（resolve 层已拦截
		                                    # 全部提交，此处兜底——冲刷/帧末维护零扰动）
	if settle_budget_override != -3 and not GameConfig.is_mobile():
		return 0
	if not PerfGovernor.frame_priority():
		return 0
	var t := PerfGovernor.effective_tier()
	if t <= 1:
		if GameLoop.sim30_effective():
			return SETTLE_BUDGET_T1_30HZ
		if GameLoop.sim90_effective():
			return SETTLE_BUDGET_T1_90HZ
		return SETTLE_BUDGET_T1
	# 二cv#8 帧率：tier3 并入 tier2 同帽——深载恰是削峰器最需要在场时（vc48 全程调3
	# 期间深载单帧 200-400 结算突发完全无帽）。帽表本身不动，仅 tier3 不再落到恒 0
	# 尾档；预算=DPS 守恒 FIFO 顺延（同对合并顺延），数值面零变化只挪时序，
	# 跳字/击杀时序后移 ≤0.2s 有 SETTLE_STALE 兜底。
	if GameLoop.sim30_effective():
		return SETTLE_BUDGET_T2_30HZ
	if GameLoop.sim90_effective():
		return SETTLE_BUDGET_T2_90HZ
	return SETTLE_BUDGET_T2


static func settle_stale_frame_now() -> int:
	# R233 T3 决策6 / R299 三档：顺延过期强冲边界选表（settle_stale_flush 扫描消费）——
	# 谓词联动与帽表同源（sim30/sim90 单源，禁脱钩防半回退态）。
	if GameLoop.sim30_effective():
		return SETTLE_STALE_FRAME_30HZ
	if GameLoop.sim90_effective():
		return SETTLE_STALE_FRAME_90HZ
	return SETTLE_STALE_FRAME


static func dispatch_frame_cap_now() -> int:
	# R233 T3 决策6-R2 / R299 三档：每步派发帽选表（dispatch_resolved_frame 消费）——
	# 与结算帽同谓词（脱钩则反馈饿死，决策6 禁令）。
	if GameLoop.sim30_effective():
		return DISPATCH_FRAME_CAP_30HZ
	if GameLoop.sim90_effective():
		return DISPATCH_FRAME_CAP_90HZ
	return DISPATCH_FRAME_CAP


static func stale_frame_window_now() -> int:
	# R233 T3 决策6-R2 / R299 三档：派发顺延过期窗选表（dispatch_resolved_frame 前缀
	# 丢弃消费）——两族秒值守恒口径（90 档 45 帧=0.5s）。
	if GameLoop.sim30_effective():
		return STALE_FRAME_WINDOW_30HZ
	if GameLoop.sim90_effective():
		return STALE_FRAME_WINDOW_90HZ
	return STALE_FRAME_WINDOW


# ── M1 统一结算队列：命中当步入队、冲刷位统一落地 ────────────────────
# 开态（queue_on()）下 resolve/resolve_reaction/enqueue_burst 全部入队并返回占位，
# 每步冲刷位（game_loop ⑤ 敌 tick 之后、elemental.tick 之前）落地至多「落地帽」条；本步没
# 时间的留到后续步；过期条目先花过期强制落地帽（不受落地帽与时间闸约束，另受 stale_force_cap），
# 过期强制落地帽用完后还能花普通落地帽（要过时间闸）；一步合计 ≤ 落地帽 + 过期强制落地帽。
# 关态不进任何入队分支、直落 _resolve_core（逐位同 HEAD）；旧顺延实现已删，回退=-2 全部当步结算。
const DamageQueueEntry := preload("res://scripts/core/damage/damage_queue_entry.gd")
const SettleLanding := preload("res://scripts/core/damage/settle_landing.gd")

const SOURCE_OTHER := 0
const SOURCE_ARC_SLASH := 1
const SOURCE_PROJECTILE := 2
const SOURCE_BURST := 3
const SOURCE_REACTION := 4
const SOURCE_FIELD := 5

const FLUSH_COLD_ENTRY_US := 30.0       # 【估】下一条落地耗时的冷启动值（PC 实耗 µs）
const FLUSH_COLD_POST_US := 1200.0      # 【估】冲刷位到 end_frame 的冷启动值（PC 实耗 µs）
const Q_RING_INITIAL := 64

static var landing_cap_override: int = -1      # ≥0 时每步落地条数上限取该值（扫落地帽用）
static var stale_force_cap: int = -1           # -1 = min(落地帽, 档位表值) 保底 1；≥0 直接覆盖
static var time_gate_override: int = -1        # -1 自动 / 0 强制关 / 1 强制开
static var time_gate_factor: float = 1.0       # 手机 1.0；门注入 1.5
static var flush_deadline_us: int = 11000      # 60Hz 基准的手机等效 µs【估】
static var queue_override: int = -1            # -1 自动 / 0 强制关（不入队、全部当步结算）/ 1 强制开；成对测量用
static var pending_hard_cap_override: int = -1  # -1 = SETTLE_PENDING_HARD_CAP；标定扫参用
static var land_probe: bool = false            # 落地分段计时开关（默认关）——键存 _land，不进 _stats
static var burst_land_override: int = -1       # M2-B1：-1/1 票据走专用落地路径；0 = 强制通用路径（对拍臂）
static var burst_agg_on: bool = false          # M3-S1（待用户拍板）：一次冲刷里同一敌人的多张迸裂票据合并成一条派发事件

var _q_ring: Array[DamageQueueEntry] = []      # 环形数组：只有队列区间内的槽位持有对象，弹出即置空
var _q_free: Array[DamageQueueEntry] = []      # 弹出的条目对象处理完才回这里——落地途中还会入队
var _q_head: int = 0
var _q_size: int = 0
var _flushing: bool = false                    # 冲刷重入闸（落地完成可能再入队）
var _burst_fast: bool = false                  # 本次冲刷票据是否走专用落地路径（flush_queue 每次算一次，_land_entry 只读）
var _agg_try: bool = false                     # 本次冲刷是否尝试合并迸裂票据（flush_queue 开态段每次算一次）
var _burst_agg: Dictionary = {}                # 本次冲刷的合并记录：目标 uid → {res, n, mult, compressed, tf, panel, alarm}
var _burst_agg_fifo: Array[Dictionary] = []    # 同上按记录创建次序（收尾与派发按此序）
var _ctx_pool: Array[DamageContext] = []       # 拷入 ctx 复用池（还池上限 CTX_POOL_CAP）
var _ewma_entry_us: float = -1.0               # 下一条落地耗时估计（负值=尚无观测；最近观测占 1/8）
var _ewma_post_us: float = -1.0                # 冲刷位→end_frame 余量估计（负值=尚无观测）
var _flush_end_us: int = -1                    # 最近一次冲刷结束墙钟（end_frame 采样余量后置 -1）
var _last_flush_landed: int = 0                # 上次 flush_queue 真落地条数（逐步探针读口）
var _last_flush_us: int = 0                    # 上次 flush_queue 调用墙钟 µs（早退为 0）
var _last_land_real: bool = false              # 冲刷循环传回：本轮落地是否真结算（真结算才占额度）
var _land_depth: int = 0                       # 落地嵌套层（land_apply_us 只在落地路径内记）
var _land: Dictionary = {}                     # U4 落地分段计时键（land_probe 开才写；不进 _stats）
var _queue_peak_window: int = 0                # 本窗步末队列深度峰值（diag_window 拉取即清）
var _delay_peak_window: int = 0                # 本窗落地条目最大顺延步数（拉取即清）
var _flush_us_window: int = 0                  # 本窗冲刷位耗时合计 µs（拉取即清）
var _queue_peak_run: int = 0                   # 进程内队峰（end_frame 落 damage.queue_peak_run）
var _delay_peak_run: int = 0                   # 进程内落地条目最大顺延步数（落 damage.delay_peak_run）
var _delay_peak_flush: int = 0                 # 最近一次冲刷里落地条目的最大顺延步数（冲刷开头清零；逐步导出读口）
var _src_enq_total: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])   # 来源入队累计（不清零；逐步导出读口）
var _src_land_total: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])  # 来源落地累计（含白名单直结；同上）
var _src_enq_pull: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])   # 上次 diag_window 拉取时的累计快照
var _src_land_pull: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])


static func queue_on() -> bool:
	# 开态谓词：结算帽档开（mobile/哨兵 ∧ 帧率优先）或 override≥0（含 0=入队零落地档）。
	# queue_override=0 强制关（成对测量的「改前」臂——结算帽照常、走当步结算）；=1 强制开，
	# 但 -2 全部当步结算 / -4 全弃两档不越过（_settle_cap_now() 恒非负，不能拿它判档）。
	if queue_override >= 0:
		return queue_override == 1 \
			and settle_budget_override != -2 and settle_budget_override != -4
	return settle_budget_override >= 0 or _settle_cap_now() > 0


static func landing_cap_now() -> int:
	return landing_cap_override if landing_cap_override >= 0 else _settle_cap_now()


static func stale_force_cap_now() -> int:
	# 缺省取落地帽与档位表值的较小者：落地帽被注入压到表值以下时（md5 臂的 8 与 96）过期强制落地帽
	# 随之等于落地帽，与改前相同；落地帽=0 档保底 1——过期条目必须能落地，否则只进不出、全靠硬帽丢伤害
	if stale_force_cap >= 0:
		return stale_force_cap
	return maxi(mini(landing_cap_now(), _stale_force_cap_table()), 1)


static func _stale_force_cap_table() -> int:
	# 与落地帽同谓词选表（sim30 / sim90 单源）
	if GameLoop.sim30_effective():
		return SETTLE_STALE_FORCE_CAP_30HZ
	if GameLoop.sim90_effective():
		return SETTLE_STALE_FORCE_CAP_90HZ
	return SETTLE_STALE_FORCE_CAP


static func time_gate_on() -> bool:
	# 自动规则：只手机非 headless 开（电脑窗口/headless 测试保持确定）；门与手机行为
	# 靠注入 time_gate_override/time_gate_factor 对齐
	if time_gate_override >= 0:
		return time_gate_override == 1
	return GameConfig.is_mobile() and DisplayServer.get_name() != "headless"


func resolve_direct(p_ctx: DamageContext, p_source: int = SOURCE_OTHER) -> DamageResult:
	# 白名单直结：不入队、命中当步真结算（占位会让玩法出错的调用点专用——同步读
	# killed_target/dead/res.killed）。计数面：开态才计 direct_settles 与来源落地；入口被
	# 丢弃（亡目标 / 非法值，返回 null）或同帧同键折返的都不算——前者已另计
	# dropped_dead / dropped_invalid，后者已另计 dropped_dupe。
	if not queue_on():
		return _resolve_body(p_ctx, false, p_source, false)
	var dupe0: int = _stats.get("dropped_dupe", 0)
	var r := _resolve_body(p_ctx, false, p_source, false)
	if r != null and _stats.get("dropped_dupe", 0) == dupe0:
		_stats["direct_settles"] += 1
		_src_land_total[p_source] += 1
	return r


func enqueue_burst(p_source_uid: int, p_target: Enemy, p_target_uid: int, p_frame: int,
		p_base_atk: float, p_hit_flags: int, p_pos: Vector2) -> DamageResult:
	# 迸裂票据入口：命中当步只存 7 个标量（不建 ctx 不消费流），落地时才建最小 ctx。
	if not queue_on():
		# 关态（只给测试用）：按 trait_effect_hit_burst.gd 里 handle 关态分支同样的 8 字段最小 ctx 走当步结算
		var ctx := DamageContext.make()
		ctx.source_uid = p_source_uid
		ctx.target = p_target
		ctx.target_uid = p_target_uid
		ctx.frame_stamp = p_frame
		ctx.base_atk = p_base_atk
		ctx.element = GameConst.Element.KIN
		ctx.hit_flags = p_hit_flags
		ctx.pos = p_pos
		return _resolve_body(ctx, false, SOURCE_BURST, true)
	return _enqueue_burst_ticket(p_source_uid, p_target, p_target_uid, p_frame,
		p_base_atk, p_hit_flags, p_pos)


func _enqueue_burst_ticket(p_source_uid: int, p_target: Enemy, p_target_uid: int, p_frame: int,
		p_base_atk: float, p_hit_flags: int, p_pos: Vector2) -> DamageResult:
	# 迸裂票据入队口（enqueue_burst 开态段的拆出件；调用方如 hb.handle 已自证 queue_on，
	# 直调本口省一次谓词）。逐行同原开态段。
	if not is_finite(p_base_atk):
		_stats["dropped_invalid"] += 1
		return null
	var atk := maxf(p_base_atk, 0.0)
	if atk != p_base_atk:
		_stats["sanitized_negative"] += 1
	if p_target == null or not is_instance_valid(p_target) or p_target.dead:
		_stats["dropped_dead"] += 1
		return null
	var key := _idem_key_of(p_source_uid, p_target_uid, p_frame)
	if _idempotent_cache.has(key):
		_stats["dropped_dupe"] += 1
		# E2.2.2 折叠归因（按谁先到分键）：先到的是票据占位（全零字段）= 票据晚于票据到
		# → dropped_dupe_burst；先到的是直击占位（source_uid = 武器 uid，next_uid 从 1 起，
		# 恒非零）= 票据晚于直击到 → dropped_dupe_direct。反应占位的 source_uid 是独立
		# 哨兵 uid、键不与票据键相交。直击晚于票据到的情况在 _resolve_body 折叠，
		# 不经过本口、两个键都不计。
		var ph := _idempotent_cache[key] as DamageResult
		if ph != null and ph.source_uid == 0 and ph.target_uid == 0 and ph.frame_stamp == 0 \
				and ph.pos == Vector2.ZERO and ph.panel_snapshot == 0.0:
			DebugStats.count(&"damage.dropped_dupe_burst")
		else:
			DebugStats.count(&"damage.dropped_dupe_direct")
		return ph
	var e := _q_slot_acquire()
	e.kind = DamageQueueEntry.KIND_BURST
	e.idem_key = key
	e.enq_frame = p_frame
	e.source = SOURCE_BURST
	e.crit = 0
	e.b_source_uid = p_source_uid
	e.b_target = p_target
	e.b_target_uid = p_target_uid
	e.b_frame = p_frame
	e.b_base_atk = atk
	e.b_hit_flags = p_hit_flags
	e.b_pos = p_pos
	e.ph = _burst_placeholder()
	_idempotent_cache[key] = e.ph
	_stats["settle_enqueued"] += 1
	_src_enq_total[SOURCE_BURST] += 1
	return e.ph


func _burst_placeholder() -> DamageResult:
	# 票据占位直建：旧路径把池内已重置 ctx 交给 _synthetic_deferred，读到的 6 个字段
	# （source_uid/target_uid/frame_stamp/pos/panel_snapshot/element）全是默认值——
	# 按同值直建，不再借还 _ctx_pool（只影响池水位，不进任何结果）
	var r := DamageResult.new()
	r.deferred_merge = true
	r.feel_level = GameConst.FeelLevel.HIT
	r.popup_style = GameConst.PopupStyle.NORMAL
	return r


func set_landing(p_ph: DamageResult, p_landing: RefCounted) -> void:
	# p_landing 不写类型（settle_landing.gd 无 class_name）；真结果/空参无操作——
	# 同键折返的第二命中拿到同一占位对象，landings 追加、落地时全部执行
	if p_ph == null or p_landing == null or not p_ph.deferred_merge:
		return
	p_ph.landings.append(p_landing)


func flush_queue() -> void:
	if _flushing:
		return                                  # 重入：外层冲刷的读数与合并记录还在用，一行都不能动
	_last_flush_us = 0
	_delay_peak_flush = 0
	_burst_fast = false
	_last_flush_landed = 0                      # 早退的那次冲刷一条没落，读口不能留上一次的数
	if _q_size == 0 or not _combat_armed:
		return
	_flushing = true
	var t0 := Time.get_ticks_usec()
	if not queue_on():
		# 门已关：既有条目一次性全落，不吃预算、不过时间闸
		while _q_size > 0:
			_land_entry(_q_pop(), false)
		_flush_end_us = Time.get_ticks_usec()
		_last_flush_us = int(_flush_end_us - t0)
		_flushing = false
		return
	_burst_fast = burst_land_override != 0
	# 合并记录放在重入早退之后才清：嵌套的 flush_queue 早退不能把外层攒到一半的记录清掉
	# 保帧关不并入：逐事件路径的跳字按每条的值判量级档，并入会改判档与起字次数
	_agg_try = burst_agg_on and _burst_fast and Enemy.fullload_dim() and PerfGovernor.boost_mode()
	_burst_agg.clear()
	_burst_agg_fifo.clear()
	_settle_left = landing_cap_now()
	var stale_left := stale_force_cap_now()
	var n0 := _q_size
	for i in n0:
		if _q_size == 0:
			break
		var head := _q_ring[_q_head]            # 每轮重取：落地完成可能入队并触发扩容
		var stale := _cur_frame_stamp >= 0 \
			and _cur_frame_stamp - head.enq_frame > settle_stale_frame_now()
		# 过期条先花过期强制落地帽（不过时间闸）；过期强制落地帽用完后的过期条还能花普通落地帽——否则队头一段
		# 全是过期条时每步只落过期强制落地帽，到达量介于两者之间时队列回不到有界
		var forced := stale and stale_left > 0
		if not forced:
			if _settle_left <= 0:
				break
			if time_gate_on() and not _time_gate_allows():
				_stats["time_gate_stops"] += 1
				_stats["time_gate_stop_entries"] += _settle_left
				break
		var e := _q_pop()
		if _agg_try and e.kind == DamageQueueEntry.KIND_BURST and _burst_agg_eligible(e):
			_land_burst_agg(e, stale)
		else:
			_land_entry(e, stale)
		if _last_land_real:
			if forced:
				stale_left -= 1
			else:
				_settle_left -= 1
	_burst_agg_close()                          # 循环的三种出口之后都收尾：已扣血的合并事件必须进派发队
	_flush_end_us = Time.get_ticks_usec()
	var landed := _last_flush_landed
	if landed > 0:
		# 下一条落地耗时估计：循环耗时 ÷ 落地条数（最近一次观测占 1/8）
		var obs_entry := float(_flush_end_us - t0) / float(landed)
		_ewma_entry_us = obs_entry if _ewma_entry_us < 0.0 \
			else _ewma_entry_us + (obs_entry - _ewma_entry_us) * 0.125
	_flush_us_window += int(_flush_end_us - t0)
	_last_flush_us = int(_flush_end_us - t0)
	_flushing = false
	_queue_maintenance()


func queue_depth() -> int:
	return _q_size


func queue_head_age() -> int:
	# 队首条目已等步数（_cur_frame_stamp − enq_frame）；队空回 0
	if _q_size == 0:
		return 0
	return _cur_frame_stamp - _q_ring[_q_head].enq_frame


func reset_run_queue() -> void:
	# 跨局清空：全部出队丢弃计 settle_reset_drop；未计「顺」的条先补计（守恒式成立）
	while _q_size > 0:
		var e := _q_pop()
		if not e.counted:
			e.counted = true
			_stats["settle_deferred"] += 1
		if e.ctx_from_pool and e.ctx != null:
			_ctx_release(e.ctx)
		_stats["settle_reset_drop"] += 1
		_q_recycle(e)
	_ewma_entry_us = -1.0
	_ewma_post_us = -1.0
	_flush_end_us = -1
	_last_flush_landed = 0
	_last_flush_us = 0
	_queue_peak_window = 0
	_delay_peak_window = 0
	_flush_us_window = 0
	_src_enq_pull = _src_enq_total.duplicate()    # 来源累计不清零（逐步导出读口），窗口读数从新局起算
	_src_land_pull = _src_land_total.duplicate()


func diag_window() -> Dictionary:
	# 窗口读数拉取即清零（同项目差分口约定）；前 7 键是生效档实时读数（探针开跑横幅整字典打印）
	var out := {
		"queue_on": queue_on(),
		"time_gate_on": time_gate_on(),
		"N": landing_cap_now(),
		"stale_cap": stale_force_cap_now(),
		"deadline_us": flush_deadline_us,
		"stale_frames": settle_stale_frame_now(),
		"depth": _q_size,
		"queue_peak": _queue_peak_window,
		"delay_peak": _delay_peak_window,
		"flush_us": _flush_us_window,
		"arc_enq": _src_enq_total[SOURCE_ARC_SLASH] - _src_enq_pull[SOURCE_ARC_SLASH],
		"arc_land": _src_land_total[SOURCE_ARC_SLASH] - _src_land_pull[SOURCE_ARC_SLASH],
		"proj_enq": _src_enq_total[SOURCE_PROJECTILE] - _src_enq_pull[SOURCE_PROJECTILE],
		"proj_land": _src_land_total[SOURCE_PROJECTILE] - _src_land_pull[SOURCE_PROJECTILE],
		"burst_enq": _src_enq_total[SOURCE_BURST] - _src_enq_pull[SOURCE_BURST],
		"burst_land": _src_land_total[SOURCE_BURST] - _src_land_pull[SOURCE_BURST],
		"rxn_enq": _src_enq_total[SOURCE_REACTION] - _src_enq_pull[SOURCE_REACTION],
		"rxn_land": _src_land_total[SOURCE_REACTION] - _src_land_pull[SOURCE_REACTION],
		"field_enq": _src_enq_total[SOURCE_FIELD] - _src_enq_pull[SOURCE_FIELD],
		"field_land": _src_land_total[SOURCE_FIELD] - _src_land_pull[SOURCE_FIELD],
		"other_enq": _src_enq_total[SOURCE_OTHER] - _src_enq_pull[SOURCE_OTHER],
		"other_land": _src_land_total[SOURCE_OTHER] - _src_land_pull[SOURCE_OTHER],
	}
	_queue_peak_window = 0
	_delay_peak_window = 0
	_flush_us_window = 0
	_src_enq_pull = _src_enq_total.duplicate()    # 来源累计不在这里清零：窗口读数靠快照差
	_src_land_pull = _src_land_total.duplicate()
	return out


func last_flush_landed() -> int:
	return _last_flush_landed


func last_flush_us() -> int:
	return _last_flush_us


func land_stats() -> Dictionary:
	return _land.duplicate()


func _enqueue_ctx(p_ctx: DamageContext, p_key: int, p_source: int, p_transfer: bool) -> DamageResult:
	var e := _q_slot_acquire()
	e.kind = DamageQueueEntry.KIND_CTX
	e.idem_key = p_key
	e.enq_frame = p_ctx.frame_stamp
	e.source = p_source
	e.crit = _pre_roll_crit(p_ctx)          # 入队路径上唯一一次管线流 0 消费
	if p_transfer:
		e.ctx = p_ctx                        # 所有权转移（调用方此后不复用该 ctx）
		e.ctx_from_pool = false
	else:
		e.ctx = _ctx_copy(p_ctx)             # 池化/复用 ctx 拷入
		e.ctx_from_pool = true
	e.ph = _synthetic_deferred(p_ctx)
	_idempotent_cache[p_key] = e.ph          # 落地时 _resolve_core 以同键覆写真结果
	_stats["settle_enqueued"] += 1
	_src_enq_total[p_source] += 1
	return e.ph


func _enqueue_reaction(p_snapshot_atk: float, p_coefficient: float,
		p_ctx: DamageContext, p_key: int) -> DamageResult:
	# ElementalSystem 的 ctx 是池化件（resolve_reaction 返回后立即还池）——必须拷贝
	var e := _q_slot_acquire()
	e.kind = DamageQueueEntry.KIND_RXN
	e.idem_key = p_key
	e.enq_frame = p_ctx.frame_stamp
	e.source = SOURCE_REACTION
	e.crit = 0
	e.ctx = _ctx_copy(p_ctx)
	e.ctx_from_pool = true
	e.r_snapshot_atk = p_snapshot_atk
	e.r_coefficient = p_coefficient
	e.ph = _synthetic_deferred(p_ctx)
	_idempotent_cache[p_key] = e.ph
	_stats["settle_enqueued"] += 1
	_src_enq_total[SOURCE_REACTION] += 1
	return e.ph


func _pre_roll_crit(p_ctx: DamageContext) -> int:
	# 消费条件与 _roll_crit 逐字相同（0<chance<1 且无 HIT_NO_CRIT 才掷）；0/1 边界不消费
	if (p_ctx.hit_flags & GameConst.HIT_NO_CRIT) != 0:
		return 0
	var chance := clampf(p_ctx.crit_chance, 0.0, 1.0)
	if chance <= 0.0:
		return 0
	if chance >= 1.0:
		return 1
	return 1 if _get_rng(p_ctx.rng_stream_id).randf() < chance else 0


func _q_slot_acquire() -> DamageQueueEntry:
	if _q_size == _q_ring.size():
		_q_grow()
	var tail := (_q_head + _q_size) % _q_ring.size()
	var e: DamageQueueEntry = _q_free.pop_back() if not _q_free.is_empty() else DamageQueueEntry.new()
	_q_ring[tail] = e
	e.clear()
	_q_size += 1
	return e


func _q_grow() -> void:
	# 翻倍并按队头起序重排（_q_head 归 0）；新下标的条目对象首次用到时才建
	var old: Array[DamageQueueEntry] = _q_ring
	var grown: Array[DamageQueueEntry] = []
	grown.resize(old.size() * 2 if old.size() > 0 else Q_RING_INITIAL)
	for i in _q_size:
		grown[i] = old[(_q_head + i) % old.size()]
	_q_ring = grown
	_q_head = 0


func _q_pop() -> DamageQueueEntry:
	# 弹出的对象离开环：环满时弹出后紧接着入队，新尾正是刚弹出的槽——留在原位会被覆写
	var e := _q_ring[_q_head]
	_q_ring[_q_head] = null
	_q_head = (_q_head + 1) % _q_ring.size()
	_q_size -= 1
	return e


func _q_recycle(p_e: DamageQueueEntry) -> void:
	# 条目处理完（落地 / 丢弃）后才回自由表；上限随环长，超出交 GC
	p_e.clear()
	if _q_free.size() < _q_ring.size():
		_q_free.append(p_e)


func _ctx_copy(p_src: DamageContext) -> DamageContext:
	# 22 字段清单与 _ctx_from_bag 一致；三乘区池逐 dict 浅拷贝——池 dict 是缓存件、
	# 每次命中改写，共享会漂移落定值
	var out: DamageContext = _ctx_pool.pop_back() if not _ctx_pool.is_empty() else DamageContext.make()
	out.source_uid = p_src.source_uid
	out.target_uid = p_src.target_uid
	out.target = p_src.target
	out.frame_stamp = p_src.frame_stamp
	out.rng_stream_id = p_src.rng_stream_id
	out.base_atk = p_src.base_atk
	out.flat_bonus = p_src.flat_bonus
	out.crit_chance = p_src.crit_chance
	out.crit_mult = p_src.crit_mult
	out.element = p_src.element
	out.hit_flags = p_src.hit_flags
	out.target_resist = p_src.target_resist
	out.pos = p_src.pos
	out.kill_backlink = p_src.kill_backlink
	out.bounce_count = p_src.bounce_count
	out.pierce_index = p_src.pierce_index
	out.generation = p_src.generation
	out.is_first_hit_of_wave = p_src.is_first_hit_of_wave
	out.player_hp_pct = p_src.player_hp_pct
	out.add_entries = _copy_pool_dicts(p_src.add_entries)
	out.mult_pools = _copy_pool_dicts(p_src.mult_pools)
	out.local_pools = _copy_pool_dicts(p_src.local_pools)
	return out


func _ctx_reset(p_out: DamageContext) -> void:
	# 只给票据落地建 ctx 和还池用；清单同 elemental_system.gd _reset_ctx（22 字段）
	p_out.source_uid = 0
	p_out.target_uid = 0
	p_out.target = null
	p_out.frame_stamp = 0
	p_out.rng_stream_id = 0
	p_out.base_atk = 0.0
	p_out.flat_bonus = 0.0
	p_out.crit_chance = 0.0
	p_out.crit_mult = 2.0
	p_out.element = GameConst.Element.KIN
	p_out.hit_flags = 0
	p_out.target_resist = 0.0
	p_out.bounce_count = 0
	p_out.pierce_index = 0
	p_out.generation = 0
	p_out.is_first_hit_of_wave = false
	p_out.player_hp_pct = 1.0
	p_out.pos = Vector2.ZERO
	p_out.kill_backlink = null
	p_out.add_entries.clear()
	p_out.mult_pools.clear()
	p_out.local_pools.clear()


func _ctx_release(p_ctx: DamageContext) -> void:
	if p_ctx == null:
		return
	_ctx_reset(p_ctx)
	if _ctx_pool.size() < CTX_POOL_CAP:
		_ctx_pool.append(p_ctx)


func _time_gate_allows() -> bool:
	# 判据：本步已耗时 + 下一条预估 + 步尾余量，整体乘系数后与手机等效截止比较
	#（三项都是 PC 实耗 µs；截止按步率折算 60Hz 11000 / 30Hz 22000 / 90Hz 7333）
	var est := (float(DebugStats.diag_step_elapsed_us()) + _entry_est_us()
		+ _post_est_us()) * time_gate_factor
	return est <= float(flush_deadline_us * 60 / GameLoop.sim_hz_target())


func _entry_est_us() -> float:
	# 两个估计值都带冷启动下限——前几次观测偏保守，观测后不向下击穿下限
	if _ewma_entry_us < 0.0:
		return FLUSH_COLD_ENTRY_US
	return maxf(_ewma_entry_us, FLUSH_COLD_ENTRY_US)


func _post_est_us() -> float:
	if _ewma_post_us < 0.0:
		return FLUSH_COLD_POST_US
	return maxf(_ewma_post_us, FLUSH_COLD_POST_US)


func _land_entry(p_e: DamageQueueEntry, p_stale: bool) -> void:
	# 落地单条：取 ctx → 复验 → 真结算 → 击杀回填 → 落地完成 → 还池收尾。
	# 复验逻辑同 _flush_entry（uid 不符=2 / 亡目标=1），另写一份、不改 _flush_entry。
	_last_land_real = false
	var lp := land_probe
	var t_all := 0
	if lp:
		t_all = Time.get_ticks_usec()
		_land["land_n"] = int(_land.get("land_n", 0)) + 1
	_land_depth += 1
	var burst_fast := p_e.kind == DamageQueueEntry.KIND_BURST and _burst_fast
	var ctx: DamageContext = null
	var t_seg := 0
	if lp:
		t_seg = Time.get_ticks_usec()
	if p_e.kind == DamageQueueEntry.KIND_BURST and not _burst_fast:
		ctx = _ctx_pool.pop_back() if not _ctx_pool.is_empty() else DamageContext.make()
		_ctx_reset(ctx)
		ctx.source_uid = p_e.b_source_uid
		ctx.target = p_e.b_target
		ctx.target_uid = p_e.b_target_uid
		ctx.frame_stamp = p_e.b_frame
		ctx.base_atk = p_e.b_base_atk
		ctx.element = GameConst.Element.KIN
		ctx.hit_flags = p_e.b_hit_flags
		ctx.pos = p_e.b_pos
		p_e.ctx_from_pool = true
	else:
		ctx = p_e.ctx                        # KIND_CTX 直取（含所有权转移）；KIND_RXN 用拷贝
	if lp:
		_land["land_ctx_us"] = int(_land.get("land_ctx_us", 0)) + (Time.get_ticks_usec() - t_seg)
	t_seg = Time.get_ticks_usec() if lp else 0
	var outcome := 0
	var tgt: Enemy = p_e.b_target if burst_fast else ctx.target
	var tgt_uid: int = p_e.b_target_uid if burst_fast else ctx.target_uid
	if tgt != null and is_instance_valid(tgt) and tgt.uid != tgt_uid:
		outcome = 2
	elif not _target_alive_of(tgt):
		outcome = 1
	if lp:
		_land["land_check_us"] = int(_land.get("land_check_us", 0)) + (Time.get_ticks_usec() - t_seg)
	var result: DamageResult = null
	if outcome == 0:
		var t_core := 0
		if lp:
			t_core = Time.get_ticks_usec()
		var tf := 0
		if SETTLE_PROBE:
			tf = Time.get_ticks_usec()
		if p_e.kind == DamageQueueEntry.KIND_RXN:
			result = _resolve_reaction_core(p_e.r_snapshot_atk, p_e.r_coefficient, ctx, p_e.idem_key)
		elif burst_fast:
			result = _resolve_burst(p_e)
		else:
			result = _resolve_core(ctx, p_e.idem_key, p_e.crit)
		if result != null and _cur_frame_stamp >= 0:
			# 派发过期守卫按「入派发队帧」算年龄：顺延超过派发窗的结果不能一落地就被丢弃
			result.dispatch_enq_frame = _cur_frame_stamp
		if SETTLE_PROBE:
			_settle_us_total += Time.get_ticks_usec() - tf
		if lp:
			_land["land_core_n"] = int(_land.get("land_core_n", 0)) + 1
			_land["land_core_us"] = int(_land.get("land_core_us", 0)) \
				+ (Time.get_ticks_usec() - t_core)
			if burst_fast:
				_land["land_fast_n"] = int(_land.get("land_fast_n", 0)) + 1
		var t_done := 0
		if lp:
			t_done = Time.get_ticks_usec()
		# 击杀回填（同 _flush_entry——回链对象存活才回写，防归池弹晚到污染）；
		# 专用路径不建 ctx（票据无 kill_backlink），ctx 为 null 时条件恒假
		if result != null and result.killed and ctx != null and ctx.kill_backlink != null:
			var proj: Object = ctx.kill_backlink.get_ref()
			if proj != null and is_instance_valid(proj) and bool(proj.get(&"_live")):
				proj.set(&"killed_target", true)
		# 落地完成：占位上登记的附着记录统一执行（击杀回填之后、还池之前）
		if p_e.ph != null:
			for l in p_e.ph.landings:
				if is_instance_valid(l):
					l.run(tgt, result)
		_last_land_real = true
		_last_flush_landed += 1
		_src_land_total[p_e.source] += 1
		if _cur_frame_stamp >= 0 and p_e.enq_frame < _cur_frame_stamp:
			_stats["settle_flush"] += 1
			if p_stale:
				_stats["settle_stale_flush"] += 1
			var waited := _cur_frame_stamp - p_e.enq_frame
			if waited > _delay_peak_window:
				_delay_peak_window = waited
			if waited > _delay_peak_flush:
				_delay_peak_flush = waited
		else:
			_stats["settle_land_fresh"] += 1
		if lp:
			_land["land_done_us"] = int(_land.get("land_done_us", 0)) \
				+ (Time.get_ticks_usec() - t_done)
	else:
		# 丢弃且该条未计入顺（入队当步即弃）→ 先补计顺再计弃（守恒式：顺 = 冲 + 弃）
		if not p_e.counted:
			p_e.counted = true
			_stats["settle_deferred"] += 1
		if outcome == 1:
			_stats["settle_flush_dead"] += 1
		else:
			_stats["settle_flush_reuse"] += 1
		if lp:
			_land["land_drop_n"] = int(_land.get("land_drop_n", 0)) + 1
	var t_rel := 0
	if lp:
		t_rel = Time.get_ticks_usec()
	if p_e.ctx_from_pool and ctx != null:
		_ctx_release(ctx)                    # 拷入/票据/反应的池件 reset 后还池；转移件只随 clear 置空
	_q_recycle(p_e)
	_land_depth -= 1
	if lp:
		_land["land_release_us"] = int(_land.get("land_release_us", 0)) \
			+ (Time.get_ticks_usec() - t_rel)
		_land["land_all_us"] = int(_land.get("land_all_us", 0)) + (Time.get_ticks_usec() - t_all)


func _burst_agg_eligible(p_e: DamageQueueEntry) -> bool:
	# 只读判定：全部成立才并入合并事件，否则该票据走逐条路径
	var tgt: Enemy = p_e.b_target
	if tgt == null or not is_instance_valid(tgt) or tgt.uid != p_e.b_target_uid or tgt.dead:
		return false
	if not tgt.burst_agg_ok() or tgt.is_elem_immune(GameConst.Element.KIN):
		return false
	# 只有普通样式的票据并入：反应/持续伤样式的感受级与跳字样式不同
	if (p_e.b_hit_flags & GameConst.HIT_IS_REACTION) != 0 or (p_e.b_hit_flags & GameConst.HIT_IS_DOT) != 0:
		return false
	if not is_finite(p_e.b_base_atk):
		return false
	# 带落地记录的票据不并入：SettleLanding.run 读 result 的 panel_snapshot / final_value，
	# 合并路径下这两个值在该票据落地那一刻不是逐条口径
	return p_e.ph == null or p_e.ph.landings.is_empty()


func _land_burst_agg(p_e: DamageQueueEntry, p_stale: bool) -> void:
	# 迸裂票据的合并落地：每张票据的伤害算式与扣血同 _resolve_burst（逐张扣血），结果对象
	# 每个目标只建一个，攒到 _burst_agg_close 统一派发；记账同 _land_entry
	_last_land_real = false
	var lp := land_probe
	var t_all := 0
	if lp:
		t_all = Time.get_ticks_usec()
		_land["land_n"] = int(_land.get("land_n", 0)) + 1
	_land_depth += 1
	var tgt: Enemy = p_e.b_target
	var t_seg := 0
	if lp:
		t_seg = Time.get_ticks_usec()
	var outcome := 0
	if tgt != null and is_instance_valid(tgt) and tgt.uid != p_e.b_target_uid:
		outcome = 2
	elif not _target_alive_of(tgt):
		outcome = 1
	if lp:
		_land["land_check_us"] = int(_land.get("land_check_us", 0)) + (Time.get_ticks_usec() - t_seg)
	var result: DamageResult = null
	if outcome == 0:
		var t_core := 0
		var tf := 0
		if lp:
			t_core = Time.get_ticks_usec()
		if SETTLE_PROBE:
			tf = Time.get_ticks_usec()
		var bal := _balance()
		var mult := minf(1.0, bal.cap_prod)
		var panel := p_e.b_base_atk * (1.0 + 0.0) + 0.0
		var target_factor: float = (1.0 - _read_resist_of(tgt, GameConst.Element.KIN, 0.0)) * (1.0 + _read_status_vuln_of(tgt))
		var raw := panel * mult * 1.0 * 1.0 * target_factor
		var alarm_ratio := bal.r_alarm_ratio
		var v := clampf(raw, 0.0, maxf(p_e.b_base_atk * alarm_ratio, 0.0))
		if not is_finite(v):
			v = 0.0
		var rec: Dictionary = _burst_agg.get(p_e.b_target_uid, {})
		var killed := false
		if rec.is_empty():
			# 第一张走 take_result（刷闪白/抖动计时）；目标此刻活着，目标相关字段都在扣血前读
			#（目标被本张打死会被归池，归池会清 tags 等字段）
			result = DamageResult.new()
			result.final_value = v
			result.pos = p_e.b_pos
			result.source_uid = p_e.b_source_uid
			result.target_uid = p_e.b_target_uid
			result.frame_stamp = p_e.b_frame
			result.target_tags = int(tgt.get("tags"))
			killed = _apply_to_target_node(tgt, result)
			rec = {"res": result, "n": 0, "mult": mult, "compressed": 1.0 > bal.cap_prod,
				"tf": target_factor, "panel": 0.0, "alarm": false}
			_burst_agg[p_e.b_target_uid] = rec
			_burst_agg_fifo.append(rec)
		else:
			# 同一目标之后的票据：闪白计时在同一冲刷内刷新与否无差别，不再调 take_result
			result = rec["res"] as DamageResult
			var t_apply := Time.get_ticks_usec() if lp else 0
			killed = tgt.apply_damage(v)
			if lp:
				_land["land_apply_us"] = int(_land.get("land_apply_us", 0)) + (Time.get_ticks_usec() - t_apply)
			result.final_value += v
		result.killed = result.killed or killed
		rec["n"] = int(rec["n"]) + 1
		rec["panel"] = float(rec["panel"]) + panel
		if p_e.b_base_atk > 0.0 and panel * mult * 1.0 * 1.0 / p_e.b_base_atk > alarm_ratio:
			rec["alarm"] = true
			_stats["alarms"] += 1
		_cache_key(p_e.idem_key, result)
		_stats["settles"] += 1
		_stats["settle_burst_fast"] += 1
		DebugStats.count(&"burst_agg_tickets")
		if SETTLE_PROBE:
			_settle_us_total += Time.get_ticks_usec() - tf
		if lp:
			_land["land_core_n"] = int(_land.get("land_core_n", 0)) + 1
			_land["land_core_us"] = int(_land.get("land_core_us", 0)) + (Time.get_ticks_usec() - t_core)
			_land["land_fast_n"] = int(_land.get("land_fast_n", 0)) + 1
		var t_done := 0
		if lp:
			t_done = Time.get_ticks_usec()
		_last_land_real = true
		_last_flush_landed += 1
		_src_land_total[p_e.source] += 1
		if _cur_frame_stamp >= 0 and p_e.enq_frame < _cur_frame_stamp:
			_stats["settle_flush"] += 1
			if p_stale:
				_stats["settle_stale_flush"] += 1
			var waited := _cur_frame_stamp - p_e.enq_frame
			if waited > _delay_peak_window:
				_delay_peak_window = waited
			if waited > _delay_peak_flush:
				_delay_peak_flush = waited
		else:
			_stats["settle_land_fresh"] += 1
		if lp:
			_land["land_done_us"] = int(_land.get("land_done_us", 0)) + (Time.get_ticks_usec() - t_done)
	else:
		# 丢弃分支同 _land_entry（调用方已过 _burst_agg_eligible，这里只防直接调用）
		if not p_e.counted:
			p_e.counted = true
			_stats["settle_deferred"] += 1
		if outcome == 1:
			_stats["settle_flush_dead"] += 1
		else:
			_stats["settle_flush_reuse"] += 1
		if lp:
			_land["land_drop_n"] = int(_land.get("land_drop_n", 0)) + 1
	var t_rel := 0
	if lp:
		t_rel = Time.get_ticks_usec()
	_q_recycle(p_e)
	_land_depth -= 1
	if lp:
		_land["land_release_us"] = int(_land.get("land_release_us", 0)) + (Time.get_ticks_usec() - t_rel)
		_land["land_all_us"] = int(_land.get("land_all_us", 0)) + (Time.get_ticks_usec() - t_all)


func _burst_agg_close() -> void:
	# 把本次冲刷攒下的合并事件补齐字段并入派发队（按记录创建次序）；没攒下时直接返回
	if _burst_agg_fifo.is_empty():
		return
	for rec in _burst_agg_fifo:
		var result: DamageResult = rec["res"]
		var mult: float = rec["mult"]
		var audit := DamageAudit.new()
		audit.compressed = bool(rec["compressed"])
		audit.pool_count = 0
		audit.mult_product = mult
		result.panel_snapshot = float(rec["panel"])
		result.mult_product = mult
		result.local_product = 1.0
		result.is_crit = false
		result.element = GameConst.Element.KIN
		result.target_factor = float(rec["tf"])
		result.feel_level = GameConst.FeelLevel.HIT
		result.popup_style = GameConst.PopupStyle.NORMAL
		if result.panel_snapshot > 0.0:
			audit.ratio = result.panel_snapshot * result.mult_product * result.local_product * 1.0 / result.panel_snapshot
		else:
			audit.ratio = 0.0
		audit.alarm = bool(rec["alarm"])
		result.audit = audit
		result.merged_hits = int(rec["n"])
		if _cur_frame_stamp >= 0:
			result.dispatch_enq_frame = _cur_frame_stamp
		DebugStats.count(&"burst_agg_merged")
		_broadcast(result)
	_burst_agg.clear()
	_burst_agg_fifo.clear()


func _count_carry() -> void:
	# 顺延记账（幂等）：条目按入队步序单调追加、未计数的条恒是队尾一段——
	# 从尾向前扫到已计数即停；begin_frame 与 end_frame 各调一次
	var i := _q_size - 1
	while i >= 0:
		var e := _q_ring[(_q_head + i) % _q_ring.size()]
		if e == null or e.counted:
			break
		e.counted = true
		_stats["settle_deferred"] += 1
		i -= 1


func _pending_hard_cap_now() -> int:
	return pending_hard_cap_override if pending_hard_cap_override >= 0 else SETTLE_PENDING_HARD_CAP


func _queue_maintenance() -> void:
	# 硬帽只裁冲刷之后仍滞留的积压：队头是当步入队的条即停（入队当步的条不裁）；
	# 帧号未知（_cur_frame_stamp < 0，测试直构）不设豁免——同现行 _end_frame_pending_maintenance
	while _q_size > _pending_hard_cap_now():
		if _cur_frame_stamp >= 0 and _q_ring[_q_head].enq_frame >= _cur_frame_stamp:
			break
		var e := _q_pop()
		if not e.counted:
			e.counted = true
			_stats["settle_deferred"] += 1
		if e.ctx_from_pool and e.ctx != null:
			_ctx_release(e.ctx)
		_stats["settle_overload_drop"] += 1
		_q_recycle(e)


func _flush_frame_agg() -> void:
	# R236 A 案冲刷口（dispatch_resolved_frame 头主调；end_frame 兜底不直调本口——
	# 经 _agg_residual_to_pending 并入 R223 顺延，避免帧末绕过维护序）。逐组过
	# _flush_entry（uid 复验/死亡复检/真结算/击杀回填全复用 R223 统一冲刷口）；
	# 预算防护：_settle_left 耗尽后余组整袋并入 R223 顺延 FIFO（袋 shape 同构零转换
	# ——帧头 _drain_pending_budget 接管；聚合后组数 19.3/步 < 帽 48，此路径深载
	# 结构性≈0，仅极端构筑帧的结算风暴回潮闸）。清空即幂等（异常帧残留防御同满足）。
	while not _frame_agg_fifo.is_empty():
		var tkey: int = _frame_agg_fifo.pop_front()
		var e: Dictionary = _frame_agg.get(tkey, {})
		_frame_agg.erase(tkey)
		if e.is_empty():
			continue
		if _settle_left > 0:
			_settle_left -= 1
			var outcome := _flush_entry(e)
			if outcome == 0:
				_stats["agg_flush"] += 1
			elif outcome == 1:
				_stats["settle_flush_dead"] += 1
			else:
				_stats["settle_flush_reuse"] += 1
		else:
			_pending_pair[tkey] = e
			_pending_fifo.append(tkey)
			_stats["agg_overflow_defer"] += 1


func _agg_residual_to_pending() -> void:
	# R236 残留防御（begin_frame/end_frame 兜底）：正常序（⑧ 冲刷）后 FIFO 应空；
	# 异常路径（dispatch 未调/非战斗态泄漏提交）残留组整体并入 R223 顺延 FIFO——
	# 帧头预算冲刷接管，零丢失零双计（组袋已从 _frame_agg 摘除，幂等）。
	while not _frame_agg_fifo.is_empty():
		var rkey: int = _frame_agg_fifo.pop_front()
		var re: Dictionary = _frame_agg.get(rkey, {})
		_frame_agg.erase(rkey)
		if not re.is_empty():
			_pending_pair[rkey] = re
			_pending_fifo.append(rkey)


func _bag_acquire(p_ctx: DamageContext) -> Dictionary:
	# R232 刀1b：pending 字段袋获取（池优先借出，空袋全键覆写）。字段完备清单=分析
	# AC-6（17 值字段+簿记 last_frame+可裁 5 字段同构入袋——袋与 DamageContext 同构
	# 便于逐字段对拍）。两个帧字段语义独立：frame_stamp=首顺延帧（幂等键/冲刷结果
	# 键位，bit 级保真）/ last_frame=最近合并帧（过期强冲判定，合并时刷新）。
	# 三池 Array[Dictionary] 逐 dict 浅拷贝（R1 裁定：与刀1c 弹侧池 dict 复用的别名
	# 污染互斥——袋持快照值，后续命中改写源 dict 不漂移冲刷）。
	var bag: Dictionary = _bag_pool.pop_back() if not _bag_pool.is_empty() else {}
	bag["source_uid"] = p_ctx.source_uid
	bag["target_uid"] = p_ctx.target_uid
	bag["target"] = p_ctx.target
	bag["frame_stamp"] = p_ctx.frame_stamp
	bag["last_frame"] = p_ctx.frame_stamp
	bag["rng_stream_id"] = p_ctx.rng_stream_id
	bag["base_atk"] = p_ctx.base_atk
	bag["flat_bonus"] = p_ctx.flat_bonus
	bag["crit_chance"] = p_ctx.crit_chance
	bag["crit_mult"] = p_ctx.crit_mult
	bag["element"] = p_ctx.element
	bag["hit_flags"] = p_ctx.hit_flags
	bag["target_resist"] = p_ctx.target_resist
	bag["pos"] = p_ctx.pos
	bag["kill_backlink"] = p_ctx.kill_backlink
	bag["bounce_count"] = p_ctx.bounce_count
	bag["pierce_index"] = p_ctx.pierce_index
	bag["generation"] = p_ctx.generation
	bag["is_first_hit_of_wave"] = p_ctx.is_first_hit_of_wave
	bag["player_hp_pct"] = p_ctx.player_hp_pct
	bag["add_entries"] = _copy_pool_dicts(p_ctx.add_entries)
	bag["mult_pools"] = _copy_pool_dicts(p_ctx.mult_pools)
	bag["local_pools"] = _copy_pool_dicts(p_ctx.local_pools)
	return bag


func _bag_release(p_e: Dictionary) -> void:
	# R232 刀1b：袋还池（冲刷/丢弃收尾调用——clear 防旧值随复用泄漏；容量与硬帽
	# 同量级封顶，超限交 GC）。e 无袋（原路径/空项）no-op。
	if not p_e.has("bag"):
		return
	var bag: Dictionary = p_e["bag"]
	bag.clear()
	if _bag_pool.size() < CTX_POOL_CAP:
		_bag_pool.append(bag)
	p_e.erase("bag")


static func _copy_pool_dicts(p_src: Array[Dictionary]) -> Array[Dictionary]:
	# R232 刀1b：池数组浅拷贝（数组新建+逐 dict duplicate——浅层：dict 内无嵌套容器，
	# 键集 = pool_id/source_uid/contrib/cap_pool/priority 或 add 池六键，duplicate 一层
	# 即与源 dict 脱钩）
	var out: Array[Dictionary] = []
	for d in p_src:
		out.append(d.duplicate())
	return out


func _ctx_from_bag(p_bag: Dictionary, p_out: DamageContext) -> DamageContext:
	# R232 刀1b：袋→ctx 重建（全 22 字段覆写——与弹侧 _reset_ctx_scratch 同一清单；
	# 重建值=顺延入袋时快照，_resolve_core 九步输入与原 held-ctx 路径逐位相同）。
	# 三池整批 assign 袋持浅拷贝数组（dict 随 resolve 只读消费，冲刷收束后袋还池时
	# 仅清袋键，数组与 dict 归 ctx 侧 GC）。
	p_out.source_uid = int(p_bag["source_uid"])
	p_out.target_uid = int(p_bag["target_uid"])
	p_out.target = p_bag["target"] as Enemy
	p_out.frame_stamp = int(p_bag["frame_stamp"])
	p_out.rng_stream_id = int(p_bag["rng_stream_id"])
	p_out.base_atk = float(p_bag["base_atk"])
	p_out.flat_bonus = float(p_bag["flat_bonus"])
	p_out.crit_chance = float(p_bag["crit_chance"])
	p_out.crit_mult = float(p_bag["crit_mult"])
	p_out.element = int(p_bag["element"])
	p_out.hit_flags = int(p_bag["hit_flags"])
	p_out.target_resist = float(p_bag["target_resist"])
	p_out.pos = p_bag["pos"]
	p_out.kill_backlink = p_bag["kill_backlink"]
	p_out.bounce_count = int(p_bag["bounce_count"])
	p_out.pierce_index = int(p_bag["pierce_index"])
	p_out.generation = int(p_bag["generation"])
	p_out.is_first_hit_of_wave = bool(p_bag["is_first_hit_of_wave"])
	p_out.player_hp_pct = float(p_bag["player_hp_pct"])
	p_out.add_entries.assign(p_bag["add_entries"])
	p_out.mult_pools.assign(p_bag["mult_pools"])
	p_out.local_pools.assign(p_bag["local_pools"])
	return p_out


func _synthetic_deferred(p_ctx: DamageContext) -> DamageResult:
	# 顺延占位结果：final=0/killed=false/deferred_merge=true（projectile_base 无管线
	# 防御零值直通先例）；panel_snapshot 带当前面板段供元素附着快照读数不归零
	var r := DamageResult.new()
	r.deferred_merge = true
	r.source_uid = p_ctx.source_uid
	r.target_uid = p_ctx.target_uid
	r.frame_stamp = p_ctx.frame_stamp
	r.pos = p_ctx.pos
	r.element = p_ctx.element
	r.panel_snapshot = p_ctx.base_atk
	r.feel_level = GameConst.FeelLevel.HIT
	r.popup_style = GameConst.PopupStyle.NORMAL
	return r


func _drain_pending_budget() -> void:
	# 帧头积压冲刷（begin_frame 幂等缓存清空后——冲刷结果可入本帧幂等缓存）：
	# 门开 → 预算=帽值，FIFO 头部按剩余预算逐项真结算（先来先服务，本帧新命中
	# 排队其后）；门关（tier 回 3/切特效优先/override 关）→ 积压立即全量冲刷
	# （伤害不滞留；一次性成本帧头承担）。
	var cap := _settle_cap_now()
	if cap <= 0:
		_settle_left = 0
		if not _pending_fifo.is_empty():
			_flush_all_pending()
		return
	_settle_left = cap
	while _settle_left > 0 and not _pending_fifo.is_empty():
		_flush_pending_head()


func _flush_pending_head() -> void:
	# FIFO 头部单项冲刷（预算冲刷/过期强冲共用 _flush_entry 统一入口）
	var key: int = _pending_fifo.pop_front()
	var e: Dictionary = _pending_pair.get(key, {})
	_pending_pair.erase(key)
	if e.is_empty():
		return
	var outcome := _flush_entry(e)
	if outcome == 0:
		_settle_left -= 1
		_stats["settle_flush"] += 1
	elif outcome == 1:
		_stats["settle_flush_dead"] += 1
	else:
		_stats["settle_flush_reuse"] += 1


func _flush_entry(p_e: Dictionary) -> int:
	# R223 修轮统一冲刷入口：① uid 复验（QA-1 HIGH/评审#3 同锤）——Enemy 死亡即归池
	# （节点身份不变 dead=true），池节点同帧 LIFO/跨帧复用经 spawn() 派**新 uid**——
	# 只查 dead 位会把旧伤落到满血新怪（幻影伤害，事件还带旧 uid 消费面死锚）；
	# uid 不符按诚实丢弃计 settle_flush_reuse（homing_projectile._is_target_valid
	# uid 双重校验同款先例）。② 死亡校验（原语义）→ settle_flush_dead。③ 真结算 +
	# 击杀证据回填（评审 high：弹侧 ctx 带 kill_backlink，冲刷击杀回填 killed_target
	# ——死亡新星 MEC_KILL_BLAST 消费面；_live 守卫防归池弹晚到污染——spawn/
	# _reset_state 虽双清零，回收后的证据已无消费点）。
	# 返回 0=真结算 / 1=亡目标丢弃 / 2=uid 复用丢弃。
	# R232 刀1b：CTX_REUSE 时 e 存袋——冲刷用 pipeline 侧复用 ctx 从袋重建（_ctx_from_bag
	# 全字段覆写）；三条出口均还袋入池（原路径 "ctx" 键无袋 no-op）。
	var ctx: DamageContext
	if p_e.has("ctx"):
		ctx = p_e["ctx"]
	else:
		if _flush_ctx == null:
			_flush_ctx = DamageContext.new()
		ctx = _ctx_from_bag(p_e["bag"], _flush_ctx)
	var t: Enemy = ctx.target
	if t != null and is_instance_valid(t) and t.uid != ctx.target_uid:
		_bag_release(p_e)
		return 2
	if not _target_alive(ctx):
		_bag_release(p_e)
		return 1
	# R232 T1b：冲刷路径真结算同入结算轴计时窗（预算冲刷/过期强冲共用本口）
	var result: DamageResult
	var is_rxn := (ctx.hit_flags & GameConst.HIT_IS_REACTION) != 0
	if SETTLE_PROBE:
		var tf := Time.get_ticks_usec()
		result = _resolve_reaction_core_flushed(ctx) if is_rxn else _resolve_core(ctx)
		_settle_us_total += Time.get_ticks_usec() - tf
	else:
		result = _resolve_reaction_core_flushed(ctx) if is_rxn else _resolve_core(ctx)
	if result != null and result.killed and ctx.kill_backlink != null:
		var proj: Object = ctx.kill_backlink.get_ref()
		if proj != null and is_instance_valid(proj) and bool(proj.get(&"_live")):
			proj.set(&"killed_target", true)
	_bag_release(p_e)
	return 0


func _flush_all_pending() -> void:
	# 全量冲刷（门关闭/清场路径）
	while not _pending_fifo.is_empty():
		_flush_pending_head()
	_settle_left = 0


func _end_frame_pending_maintenance() -> void:
	# 帧末积压维护：① 硬帽修剪（>256 丢最老+计数——持续超载诚实卸载）② 过期强冲
	#（顺延 >12 帧仍排不上预算：伤害必须落地）。位于 stats 增量落账之前——本帧维护
	# 计数当帧可见。
	while _pending_fifo.size() > OVERKILL_FIFO_HARD_CAP:
		var key: int = _pending_fifo.pop_front()
		var e_drop: Dictionary = _pending_pair.get(key, {})
		_pending_pair.erase(key)
		_bag_release(e_drop)                   # R232 刀1b：丢弃项还袋（原路径 no-op）
		_stats["settle_overload_drop"] += 1
	if _cur_frame_stamp < 0:
		return                                 # 帧号未知（无参 begin_frame/测试直构）——强冲守卫关闭
	var i := 0
	while i < _pending_fifo.size():
		var key2: int = _pending_fifo[i]
		var e: Dictionary = _pending_pair.get(key2, {})
		if e.is_empty():
			_pending_fifo.remove_at(i)
			continue
		if _cur_frame_stamp - int(e["frame"]) > settle_stale_frame_now():
			_pending_fifo.remove_at(i)
			_pending_pair.erase(key2)
			var outcome := _flush_entry(e)
			if outcome == 0:
				_stats["settle_flush"] += 1
				_stats["settle_stale_flush"] += 1
			elif outcome == 1:
				_stats["settle_flush_dead"] += 1
			else:
				_stats["settle_flush_reuse"] += 1
			continue
		i += 1


func bind_rng_stream(stream_id: int, p_seed: int) -> void:
	# 独立 RNG 流种子注入（架构 §2.5；AC-12.5 固定种子回归——多武器可各持独立流）
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	_rng_streams[stream_id] = rng


func set_rng_seed(seed_value: int) -> void:
	# 模式 A/B 测试共用：默认流（stream 0）固定种子注入；未绑定流惰性创建时同用此种子
	_default_rng_seed = seed_value
	bind_rng_stream(0, seed_value)


func stats() -> Dictionary:
	# DebugStats / 测试查询（快照拷贝）
	return _stats.duplicate()


# ── 九步私有方法（顺序即 B_spec §2.3，禁止重排） ─────────────────

func _sanitize(p_ctx: DamageContext) -> bool:
	# 0. NaN/Inf/负数入口防御（§六.4，先于九步，不改语义）：
	#    NaN/Inf（base/flat/暴击参数/各 contrib）→ 丢弃该结算 + 告警计数；
	#    负 base_atk → 钳 0 + 计数（flat 负值为诅咒语义，全额放行）。
	if not is_finite(p_ctx.base_atk) or not is_finite(p_ctx.flat_bonus) \
			or not is_finite(p_ctx.crit_chance) or not is_finite(p_ctx.crit_mult):
		return false
	for e: Dictionary in p_ctx.add_entries:
		if not is_finite(float(e.get("contrib", 0.0))):
			return false
	for e: Dictionary in p_ctx.mult_pools:
		if not is_finite(float(e.get("contrib", 0.0))):
			return false
	for e: Dictionary in p_ctx.local_pools:
		if not is_finite(float(e.get("contrib", 0.0))):
			return false
	if p_ctx.base_atk < 0.0:
		p_ctx.base_atk = 0.0
		_stats["sanitized_negative"] += 1
	return true


func _check_idempotent(p_ctx: DamageContext, p_key: int = -1) -> DamageResult:
	# 1. 幂等检查（命中返回缓存结果；§4.1 int64 位拼接键）
	# R220 刀8②：键一算一用（原 has+取两算 _idem_key——每命中两次位拼接白付）
	# R232 刀1d-①：p_key 可选注入（-1=自算——resolve_reaction/直调调用方零改动）
	var key := p_key if p_key >= 0 else _idem_key(p_ctx)
	if _idempotent_cache.has(key):
		return _idempotent_cache[key] as DamageResult
	return null


func _target_alive(p_ctx: DamageContext) -> bool:
	return _target_alive_of(p_ctx.target)


func _target_alive_of(p_target: Variant) -> bool:
	# 2. 目标存活（死亡短路 E-06）：null / dead → false
	# R232 刀1a：Enemy 类型分支直读 dead 字段（原 .get("dead") String 反射——R220 刀4
	# 漏网第 1 处，每命中 1 次属性查，ARM 放大）；else 保留 Variant 路径供测试桩
	# （R210 双轨先例）。
	if p_target == null:
		return false
	if p_target is Enemy:
		return not (p_target as Enemy).dead
	var d: Variant = p_target.get("dead")
	if d != null:
		return not bool(d)
	return true


func _aggregate_add(p_ctx: DamageContext, p_stack: ModifierStack,
		p_bal: BalanceTables = null) -> void:
	# 3. Add 池聚合（F3 衰减 + 跨 ID 线性 + 负贡献全额 + F4 池钳——委托 ModifierStack）
	# R232 刀1d-②：p_bal 可选注入（null=自算 _balance——直调调用方/回退零改动）
	var bal := p_bal if p_bal != null else _balance()
	p_stack.aggregate_add(p_ctx.add_entries, bal.add_pool_caps)


func _apply_flat(p_ctx: DamageContext, p_stack: ModifierStack,
		p_bal: BalanceTables = null) -> void:
	# 4. Flat 加入（Σ_flat ≤ f_flat × base_atk 比例钳制，超限截断 + 审计）
	var bal := p_bal if p_bal != null else _balance()
	p_stack.apply_flat(p_ctx.flat_bonus, p_ctx.base_atk, bal.flat_ratio_cap)


func _aggregate_mults(p_ctx: DamageContext, p_stack: ModifierStack,
		p_bal: BalanceTables = null) -> void:
	# 5. 乘区聚合（聚合层合并 → 防御层去重 → 单区 cap_pool_p → 名额 top-8 → 整体钳 8.0）
	var bal := p_bal if p_bal != null else _balance()
	p_stack.aggregate_mults(p_ctx.mult_pools, bal.cap_mul_count, bal.cap_prod)


func _aggregate_local(p_ctx: DamageContext, p_stack: ModifierStack) -> void:
	# 6. Local 池独立聚合（∏ L_l：不入名额、不受 cap_prod，自有 cap_local，F-15）
	p_stack.aggregate_local(p_ctx.local_pools)


func _roll_crit(p_ctx: DamageContext) -> bool:
	# 7. 暴击掷骰：独立 RNG 流 Bernoulli(crit_chance)（F7）。
	#    HIT_NO_CRIT（DOT/反应）→ C=1，不掷骰不消耗序列（A2 §1.7 排除项）；
	#    chance 0/1 边界短路（同样不消耗序列——确定性友好）。
	if (p_ctx.hit_flags & GameConst.HIT_NO_CRIT) != 0:
		return false
	var chance := clampf(p_ctx.crit_chance, 0.0, 1.0)
	if chance <= 0.0:
		return false
	if chance >= 1.0:
		return true
	return _get_rng(p_ctx.rng_stream_id).randf() < chance


func _populate_result(p_ctx: DamageContext, p_stack: ModifierStack, p_crit: bool, p_result: DamageResult) -> void:
	# 7b. 四段中间量落字段：S/M/L/C + 元数据 + 乘区明细 + feel_level/popup_style 派生。
	#     S = base_atk × (1 + Σ_add) + flat_clamped（Σ_add = 面板段加算输入，跨池求和）
	var add_sum := 0.0
	for pid in p_stack.add_pool_sum:
		add_sum += float(p_stack.add_pool_sum[pid])
	p_result.panel_snapshot = p_ctx.base_atk * (1.0 + add_sum) + p_stack.flat_clamped
	p_result.mult_product = p_stack.product_clamped
	p_result.local_product = p_stack.local_product
	p_result.is_crit = p_crit
	p_result.element = p_ctx.element
	p_result.source_uid = p_ctx.source_uid
	p_result.target_uid = p_ctx.target_uid
	p_result.target_tags = int(p_ctx.target.get("tags")) if p_ctx.target != null and is_instance_valid(p_ctx.target as Object) else 0
	p_result.frame_stamp = p_ctx.frame_stamp
	p_result.pos = p_ctx.pos
	p_result.audit = p_stack.audit
	var breakdown := {}
	for m: Dictionary in p_stack.resolved_mults:
		breakdown[m["pool_id"]] = float(m["agg"])
	p_result.pool_breakdown = breakdown
	var is_reaction := (p_ctx.hit_flags & GameConst.HIT_IS_REACTION) != 0
	var is_dot := (p_ctx.hit_flags & GameConst.HIT_IS_DOT) != 0
	if is_reaction:
		p_result.feel_level = GameConst.FeelLevel.CATALYST
		p_result.popup_style = GameConst.PopupStyle.REACTION
	elif is_dot:
		p_result.feel_level = GameConst.FeelLevel.HIT
		p_result.popup_style = GameConst.PopupStyle.DOT
	elif p_crit:
		p_result.feel_level = GameConst.FeelLevel.CRIT
		p_result.popup_style = GameConst.PopupStyle.CRIT
	else:
		p_result.feel_level = GameConst.FeelLevel.HIT
		p_result.popup_style = GameConst.PopupStyle.NORMAL


@warning_ignore("unused_parameter")
func _apply_target_side(p_ctx: DamageContext, p_stack: ModifierStack, p_result: DamageResult) -> void:
	# 8. 目标侧修正：V = (1 − resist[element]) × (1 + 状态易伤)（B_spec §2.1）。
	#    易伤正式路径为 vuln 乘区在⑤入池（A2 §1.8）；此处为 Enemy 快照兜底口径，
	#    鸭子类型缺省时取中性值 1.0（§2.11 收窄点注释，包 2 合入后收紧）。
	# R22 P1 元素免疫：目标免疫该元素 → 伤害归零 +「免疫」反馈 + 无顿帧（打不动=无奖励反馈）
	# R232 刀1a：Enemy 类型分支直调 is_elem_immune（原 has_method(&"...")+call String
	# 反射——R220 刀4 漏网第 4 处〔分析新增〕，每命中 1 次方法查+Variant call）；else
	# 保留桩路径（R210 双轨先例）。
	var target: Variant = p_ctx.target
	if target != null and is_instance_valid(target as Object):
		var immune := false
		if target is Enemy:
			immune = (target as Enemy).is_elem_immune(p_ctx.element)
		elif (target as Object).has_method(&"is_elem_immune"):
			immune = bool((target as Object).call(&"is_elem_immune", p_ctx.element))
		if immune:
			p_result.immune = true
			p_result.target_factor = 0.0
			p_result.feel_level = GameConst.FeelLevel.HIT
			p_result.popup_style = GameConst.PopupStyle.IMMUNE
			p_result.is_crit = false
			return
	p_result.target_factor = (1.0 - _read_resist(p_ctx)) * (1.0 + _read_status_vuln(p_ctx))


func _finalize(p_ctx: DamageContext, p_stack: ModifierStack, p_result: DamageResult,
		p_bal: BalanceTables = null) -> void:
	# 9a+9b. 终值钳制 + R_alarm 双闸 + 审计落字段 + killed 判定。
	# 9a. raw = S × M × L × C × V → clamp(raw, 0, base_atk × r_alarm_ratio)（保险钳制）
	var c := p_ctx.crit_mult if p_result.is_crit else 1.0
	var raw := p_result.panel_snapshot * p_result.mult_product * p_result.local_product * c * p_result.target_factor
	var alarm_ratio := (p_bal if p_bal != null else _balance()).r_alarm_ratio
	var final_val := clampf(raw, 0.0, maxf(p_ctx.base_atk * alarm_ratio, 0.0))
	if not is_finite(final_val):
		final_val = 0.0                    # NaN 兜底（±Inf 已被 clamp 正确钳制）
	p_result.final_value = final_val
	# R_alarm 检查（抗性前口径 F10：S×M×L×C / base_atk > r_alarm_ratio——只测玩家构筑强度）
	if p_ctx.base_atk > 0.0:
		p_stack.audit.ratio = p_result.panel_snapshot * p_result.mult_product \
			* p_result.local_product * c / p_ctx.base_atk
		if p_stack.audit.ratio > alarm_ratio:
			p_stack.audit.alarm = true
			_stats["alarms"] += 1
	else:
		p_stack.audit.ratio = 0.0
	# 9b. killed 判定：target.take_result(result)（apply → 死亡只执行一次；§2.11 包 2 契约）
	p_result.killed = _apply_to_target(p_ctx, p_result)


func _broadcast(p_result: DamageResult) -> void:
	# 9c. EventBus 广播（唯一广播点，禁止绕过）：damage_resolved 每次成功结算——
	#     R220 刀11 批化：结算期只 push 入帧队列（GameLoop ⑧ UI 段前统一保序派发，
	#     dispatch_resolved_frame；弹段内联五路同步扇出vc26 79ms 主构成削减）；
	#     开关 false=即时同步派发 EventBus 原路径（回滚）。
	#     damage_alarm 一局一次（后续超限仍记 audit.alarm 与 alarms 计数，仅不重复广播）；
	#     burn_devour_proc 烈焰吞噬乘区生效（pool_breakdown 含 burn_dmg → 表现层内聚火焰）
	#     ——此两路及 reaction_triggered（resolve_reaction 内）保持同步即时口径。
	if DAMAGE_RESOLVED_BATCHED:
		_resolved_queue.append(p_result)
	else:
		EventBus.emit_damage_resolved(p_result)
	if p_result.pool_breakdown.has(&"burn_dmg"):
		EventBus.emit_burn_devour_proc(p_result.pos)
	if p_result.audit != null and p_result.audit.alarm and not _alarm_emitted:
		_alarm_emitted = true
		EventBus.emit_damage_alarm(p_result)


func _cache_result(p_ctx: DamageContext, p_result: DamageResult, p_key: int = -1) -> void:
	# 9d. 幂等缓存写入（§4.1 位拼接键；begin_frame 每帧清空）
	# R232 刀1d-①：p_key 可选注入（-1=自算——resolve_reaction/直调调用方零改动）
	_cache_key(p_key if p_key >= 0 else _idem_key(p_ctx), p_result)


func _cache_key(p_key: int, p_result: DamageResult) -> void:
	# R299 T3：键已算直写口（批臂折算记录存键——scratch 复用下不重算）
	_idempotent_cache[p_key] = p_result


# ── 内部辅助 ─────────────────────────────────────────────────────

static func _idem_key(p_ctx: DamageContext) -> int:
	# §4.1 幂等键位拼接：source_uid:20bit << 44 | target_uid:20bit << 24 | frame_stamp:24bit
	# （UID/帧号位宽由 GameConst 分配器与 GameConfig.advance_frame 层面钳制回绕）
	return _idem_key_of(p_ctx.source_uid, p_ctx.target_uid, p_ctx.frame_stamp)


static func _idem_key_of(p_source_uid: int, p_target_uid: int, p_frame: int) -> int:
	# 票据与 ctx 共用同一键空间——同 (source,target,frame) 的直击与迸裂次级结算
	# 在现行代码里本就同键折返（迸裂建的也是 ctx 走 resolve）
	return (p_source_uid & GameConst.UID_MAX) << 44 \
		| (p_target_uid & GameConst.UID_MAX) << 24 \
		| (p_frame & 0xFFFFFF)


func _get_rng(p_stream_id: int) -> RandomNumberGenerator:
	# 独立 RNG 流惰性获取：未绑定流以 _default_rng_seed 创建（确定性默认，同输入同输出）
	if not _rng_streams.has(p_stream_id):
		var rng := RandomNumberGenerator.new()
		rng.seed = _default_rng_seed
		_rng_streams[p_stream_id] = rng
	return _rng_streams[p_stream_id] as RandomNumberGenerator


func _read_resist(p_ctx: DamageContext) -> float:
	return _read_resist_of(p_ctx.target, p_ctx.element, p_ctx.target_resist)


func _read_resist_of(p_target: Variant, p_elem: int, p_fallback: float) -> float:
	# Enemy（包 2 在途）窄接口 duck-typing（§2.11）：get_resist(element) 方法 →
	# resist[element] 数组快照 → 来源侧抗性快照（含超导削抗后值）；
	# 均缺省 → 0.0（因子 1.0 中性）。
	# R220 刀4：Enemy 类型分支直调（原 has_method("get_resist") String 字面量反射——
	# 真机命中链 ARM 代价放大）；else 保留旧 Variant 路径供测试桩（R210 双轨先例）。
	if p_target != null:
		if p_target is Enemy:
			return (p_target as Enemy).get_resist(p_elem)
		if p_target.has_method("get_resist"):
			return float(p_target.call("get_resist", p_elem))
		var arr: Variant = p_target.get("resist")
		if arr is Array and p_elem >= 0 and p_elem < (arr as Array).size():
			return float((arr as Array)[p_elem])
	return p_fallback


func _read_status_vuln(p_ctx: DamageContext) -> float:
	return _read_status_vuln_of(p_ctx.target)


func _read_status_vuln_of(p_target: Variant) -> float:
	# 目标状态易伤快照（B_spec §2.1 状态修正项，如冰冻易伤 +0.25）；
	# 字段不存在 → 0.0（因子 1.0 中性）。
	# R232 刀1a 披露（分析 R9）：Enemy 全文无 status_vuln 字段——typed 直读落空，
	# 维持 .get 反射路径（对真敌恒 0.0 中性与改造前逐位一致；桩/未来字段扩展仍可达）。
	if p_target != null:
		var v: Variant = p_target.get("status_vuln")
		if v != null:
			return float(v)
	return 0.0


func _apply_to_target(p_ctx: DamageContext, p_result: DamageResult) -> bool:
	# 9b killed 判定：优先 Enemy.take_result（§2.11：apply + 死亡广播 + 掉落触发）；
	# 占位回退 apply_damage(final) -> bool；均缺省 → 纯公式模式 killed=false。
	return _apply_to_target_node(p_ctx.target, p_result)


func _apply_to_target_node(p_target: Variant, p_result: DamageResult) -> bool:
	# U4：落血分段计时包口（land_apply_us 只在落地路径内记——_land_depth 认层；
	# 多出口的主体挪 _apply_to_target_node_inner，原语句逐位不动）。
	var t_apply := 0
	if land_probe and _land_depth > 0:
		t_apply = Time.get_ticks_usec()
	var killed := _apply_to_target_node_inner(p_target, p_result)
	if land_probe and _land_depth > 0:
		_land["land_apply_us"] = int(_land.get("land_apply_us", 0)) \
			+ (Time.get_ticks_usec() - t_apply)
	return killed


func _apply_to_target_node_inner(p_target: Variant, p_result: DamageResult) -> bool:
	# R299 T3：9b 主体（批臂按目标节点直调——弹侧 scratch 复用不持 ctx）。
	# R220 刀4：Enemy 类型分支直调（原 has_method("take_result") String 字面量反射）；
	# else 保留旧 Variant 路径供测试桩（R210 双轨先例）。
	var t: Object = p_target
	if t == null:
		return false
	if t is Enemy:
		var te := t as Enemy
		te.take_result(p_result)
		return te.dead
	if t.has_method("take_result"):
		t.call("take_result", p_result)
		var d: Variant = t.get("dead")
		return d != null and bool(d)
	if t.has_method("apply_damage"):
		return bool(t.call("apply_damage", p_result.final_value))
	return false


func _balance() -> BalanceTables:
	# GameConfig 护栏常数唯一真源（cap_prod/cap_mul_count/flat_ratio_cap/r_alarm_ratio/
	# add_pool_caps）；autoload 异常时序下回退 BalanceTables schema 默认值（默认即合法）。
	var bal: BalanceTables = null
	if GameConfig != null:
		bal = GameConfig.balance
	if bal == null:
		if _balance_fallback == null:
			_balance_fallback = BalanceTables.new()
		return _balance_fallback
	return bal
