# scripts/core/damage_sim_facade.gd
# R299 wave2 T3：伤害结算批门面（④ 尾 _flush_hit_pairs 批化）。双臂纪律（space_grid/
# enemy_sim_facade 先例）：native_on=false（NATIVE_SIM 关/扩展缺失/批口未编入/桩管线/
# 聚合开关开/桩目标对）时零介入——flush_hit_pairs_bridge 直通 GameLoop._flush_hit_pairs
# 逐字，关侧逐位不变承重墙。
# 开态分块两相：相位①逐对复刻 _submit_hit 前段守卫 + ctx 构建 + 词条预聚合（ON_HIT
# 派发在掷骰前——EF_CRIT_SHARD crit_chance 改写口保序）+ 入口防御 + 预算入批/顺延
# （顺延不掷骰）+ 暴击预掷（真 RNG 流——核零 RNG）+ 输入折算 SoA；核一次
# resolve_damage_batch 完成整块 ③-⑨；相位②按批序回放 ⑨b 写血（take_result 真链——
# 盾几何/韧性/闪白/死亡链原语义）+ DamageResult/DamageAudit 构造（留 GDScript——五订阅
# 者零改动）+ _on_settled 后处理（击退/附着/穿透/ON_PIERCE/回收）。
# 读序保真规则（与逐命中臂逐位一致的关键）：
# · 分块边界：①同目标「可能击杀」（累计伤害上界≥hp）后继对；②活读目标态乘区条件
#   载体（TARGET_HP_BELOW 活读 hp / TARGET_SHOCKED 读 LTG gauge——attach 同步加）
#   对且目标已被本块触及；③ON_PIERCE 挂钩弹已入块的后继对（现网零载体=保守闸）。
#   边界=冲刷当前块（相位②副作用落地）再续——块内预测态（穿透/回收）随块清零重读真值。
# · 即时回放对（顺延占位/-4 全弃/入口防御弃）先冲刷当前块再回放——臂序中早对
#   _on_settled 先于晚对处理，防同弹穿透/回收竞态（块内已入批对的相位②先落地）。
# · 相位②回放带 serial 守卫（相位①期间晚对 ON_HIT 效果若回收早对弹——现网无此
#   效果，防御位计数披露）。
# ⑤d 近似并列（is_equal_approx 容差带内不等值——排序全序破坏）→ GDScript 参考批
# 结算接管（reference_resolve_batch：ModifierStack 原聚合+Godot sort_custom 原比较器
# =逐命中臂位级同构；预掷值直用零补抽）——位级保真优先，性能回退仅计数披露。
class_name DamageSimFacade
extends RefCounted

const HIT_NO_CRIT_MASK := 24                 # GameConst.HIT_NO_CRIT（REACTION|DOT 掩码镜像）
const HIT_IS_REACTION := 8
const HIT_IS_DOT := 16

static var instance: DamageSimFacade = null  # 惰性建（bridge 首调；关态恒 null）
static var batch_stats: Dictionary = {}      # QA/诊断读数（累加；测试复位口在下）

var _core: RefCounted = null                 # FissionSimCore 独立实例（结算批纯函数——无共享态）
var _native_on := false

# 池键 intern 表（跨帧稳定——rank=字典序名次单调映射，核内 ⑤d 决胜不比字符串）
var _key_ids: Dictionary = {}
var _key_names: Array[StringName] = []
var _key_rank := PackedInt32Array()
var _key_rank_dirty := false

# 批折算缓冲（分块内累积；块尾清）
var _f_base := PackedFloat64Array()
var _f_flat := PackedFloat64Array()
var _f_chance := PackedFloat64Array()
var _f_cmult := PackedFloat64Array()
var _f_rand := PackedFloat64Array()
var _f_resist := PackedFloat64Array()
var _f_vuln := PackedFloat64Array()
var _f_add := PackedFloat64Array()
var _f_shield := PackedFloat64Array()
var _f_flags := PackedInt32Array()
var _f_tidx := PackedInt32Array()
var _f_immune := PackedByteArray()
var _f_mp_off := PackedInt32Array()
var _f_mp_pool := PackedInt32Array()
var _f_mp_uid := PackedInt32Array()
var _f_mp_prio := PackedInt32Array()
var _f_mp_contrib := PackedFloat64Array()
var _f_mp_cap := PackedFloat64Array()
var _f_lp_off := PackedInt32Array()
var _f_lp_pool := PackedInt32Array()
var _f_lp_contrib := PackedFloat64Array()
var _f_lp_cap := PackedFloat64Array()
var _recs: Array[Dictionary] = []            # 相位②回放记录（对象引用+纯值——弹 scratch 复用不持 ctx）
var _chunk_targets: Dictionary = {}          # enemy instance_id -> 目标表下标
var _chunk_enemies: Array[Enemy] = []
var _chunk_hp0 := PackedFloat64Array()
var _chunk_dead0 := PackedByteArray()
var _chunk_acc_ub: Array[float] = []         # 目标累计伤害上界（可能击杀边界判据）
var _chunk_touched: Array[bool] = []
var _chunk_pierce_hook := false              # 本块含 ON_PIERCE 挂钩弹对（保守边界闸）
var _virt_pierce: Dictionary = {}            # proj id -> 块内预测剩余穿透（相位②前守卫用）
var _recycle_pend: Dictionary = {}           # proj id -> true（块内将回收——后继对跳过）
var _proj_meta: Dictionary = {}              # proj id -> {stack, live_read, pierce_hook}（栈引用校验）


func _init() -> void:
	_native_on = FissionSim.NATIVE_SIM and FissionSim.native_available()
	if _native_on:
		_core = ClassDB.instantiate("FissionSimCore")
		if _core == null or not _core.has_method(&"resolve_damage_batch"):
			_core = null
			_native_on = false


func native_on() -> bool:
	return _native_on and _core != null


static func _gate_ok() -> bool:
	# 批臂总闸：核在 + 聚合开关关（R236 A 案开态批臂不接管——回逐对原路径）。
	# M1：队列开态同样让位（命中当步不结算，批臂无事可做——弹命中走逐对路径入队）。
	# 管线真件判定在 _flush_batched 经首有效弹解析（GameLoop.pipeline 为实例变量，
	# 静态桥不可达——弹侧注入与本侧同件即同证）。
	if not FissionSim.NATIVE_SIM or not FissionSim.native_available():
		return false
	if DamagePipeline.OVERKILL_AGGREGATE:
		return false
	if DamagePipeline.queue_on():
		return false
	return true


# ── 结算桥（game_loop ④ 尾唯一入口；关态直通现状逐字） ─────────────────────────
static func flush_hit_pairs_bridge() -> void:
	var f := instance
	if f == null:
		if not _gate_ok():
			GameLoop._flush_hit_pairs()
			return
		f = DamageSimFacade.new()
		instance = f
		if not f.native_on():
			GameLoop._flush_hit_pairs()
			return
	elif not f.native_on() or not _gate_ok():
		GameLoop._flush_hit_pairs()
		return
	f._flush_batched()


static func flush_deaths_bridge() -> void:
	# 死亡冲刷直通（批臂不改死亡链——R285 四冲刷点时序跨语言保持）
	GameLoop._flush_deaths()


static func reset_batch_stats() -> void:
	# 测试复位口（QA 断言读数前清零）
	batch_stats = {
		"flushes": 0, "chunks": 0, "hits": 0, "deferred": 0, "boundaries": 0,
		"fallbacks": 0, "max_chunk": 0, "stub_pairs": 0, "core_us": 0,
		"replay_serial_guard": 0, "settle_us": 0,
	}


# ── ④ 尾批化冲刷（主循环） ────────────────────────────────────────────────────
func _flush_batched() -> void:
	var n0: int = GameLoop._hp_proj.size()
	if n0 == 0:
		return
	var timed: bool = GameLoop.prof_buckets_frame
	if timed:
		DebugStats.bucket_begin(&"hit_flush")
	# 管线解析：首有效弹注入件（GameLoop.pipeline 实例变量静态不可达；全无效对/异件
	# 混注 → 整段回退原路径——桩语义逐字）
	var pipeline: DamagePipeline = null
	for i in range(n0):
		var pj: ProjectileBase = GameLoop._hp_proj[i]
		if is_instance_valid(pj) and pj._live:
			if pj.damage_pipeline is DamagePipeline:
				pipeline = pj.damage_pipeline as DamagePipeline
			break
	if pipeline == null:
		GameLoop._flush_hit_pairs()
		return
	for i in range(n0):
		var pj2: ProjectileBase = GameLoop._hp_proj[i]
		if is_instance_valid(pj2) and pj2._live and pj2.damage_pipeline != pipeline:
			GameLoop._flush_hit_pairs()
			return
	var bal := pipeline.balance_now()
	_reset_chunk()
	var i := 0
	while i < n0:
		var proj: ProjectileBase = GameLoop._hp_proj[i]
		if not is_instance_valid(proj) or not proj._live or proj.run_serial != GameLoop._hp_serial[i] \
				or _recycle_pend.has(proj.get_instance_id()):
			i += 1
			continue
		var target: Node2D = GameLoop._hp_target[i]
		if not (target is Enemy):
			# 桩目标对（测试夹具通道）——原路径逐字（_submit_hit 全链），前后块自然隔离
			_flush_chunk(pipeline, bal)
			batch_stats["stub_pairs"] = int(batch_stats.get("stub_pairs", 0)) + 1
			proj._submit_hit(target)
			i += 1
			continue
		var en := target as Enemy
		if _needs_boundary(proj, en):
			batch_stats["boundaries"] = int(batch_stats.get("boundaries", 0)) + 1
			_flush_chunk(pipeline, bal)
		var mode := _phase1_pair(pipeline, bal, proj, en)
		if mode == 1 or mode == 2:
			# 顺延占位/无效输入弃：先冲刷当前块（臂序——早对 _on_settled 先落地，防同弹
			# 穿透/回收竞态）再即时回放（顺延=占位；无效=null——resolve 返回 null 同位）
			_flush_chunk(pipeline, bal)
			var h: Dictionary = _pair_hold
			(h["proj"] as ProjectileBase)._on_settled(h["en"], h["ph"], h["tctx"])
			if mode == 1:
				batch_stats["deferred"] = int(batch_stats.get("deferred", 0)) + 1
		i += 1
	_flush_chunk(pipeline, bal)
	GameLoop.hit_pairs_flushed += n0
	GameLoop._hp_proj.clear()
	GameLoop._hp_target.clear()
	GameLoop._hp_serial.clear()
	batch_stats["flushes"] = int(batch_stats.get("flushes", 0)) + 1
	if timed:
		DebugStats.bucket_end(&"hit_flush")


# ── 边界判定（先于守卫副作用——读序保真） ──────────────────────────────────────
func _needs_boundary(p_proj: ProjectileBase, p_en: Enemy) -> bool:
	if _recs.is_empty():
		return false
	if _chunk_pierce_hook:
		return true                      # ON_PIERCE 挂钩弹已入块（保守闸——现网零载体）
	var key := p_en.get_instance_id()
	var idx: Variant = _chunk_targets.get(key, -1)
	if int(idx) < 0:
		return false                      # 本块未触及该目标——跨对读写序无关
	if _chunk_acc_ub[idx] >= p_en.hp:
		return true                       # 可能击杀——后继对死亡守卫需真值
	if _chunk_touched[idx] and bool(_proj_meta_for(p_proj)["live_read"]):
		return true                       # 活读目标态条件载体（hp 活读/LTG gauge）
	return false


func _proj_meta_for(p_proj: ProjectileBase) -> Dictionary:
	var id := p_proj.get_instance_id()
	var meta: Dictionary = _proj_meta.get(id, {})
	if not meta.is_empty() and meta.get("stack") == p_proj.trait_stack:
		return meta
	var live_read := false
	var pierce_hook := false
	var ts := p_proj.trait_stack
	if ts is TraitStack:
		var stack := ts as TraitStack
		live_read = stack.reads_target_live_state()
		pierce_hook = stack.has_event_hook(GameConst.TraitEvent.ON_PIERCE)
	meta = {"stack": ts, "live_read": live_read, "pierce_hook": pierce_hook}
	_proj_meta[id] = meta
	return meta


# ── 相位①：守卫复刻 + ctx + 词条 + 入口防御 + 入批折算（_submit_hit 前段逐字） ──
# 返回 0=已入批 / 1=顺延占位（调用方冲刷后即时回放）/ 2=无效输入弃（同 1，回放 null）/
# 3=守卫静默跳过（无副作用差）。
func _phase1_pair(p_pipeline: DamagePipeline, p_bal: BalanceTables, p_proj: ProjectileBase,
		p_en: Enemy) -> int:
	var t_uid: Variant = p_en.uid
	if t_uid == null:
		return 3
	if p_proj.hits_this_frame.has(t_uid):
		return 3                          # E-03 帧聚合：一帧一目标一条
	p_proj.hits_this_frame[t_uid] = true
	if not p_proj._boomerang:
		if p_proj._hit_uids.has(t_uid):
			return 3                      # R196 生命周期去重
		p_proj._hit_uids[t_uid] = true
	if p_en.dead:
		return 3                          # E-06 死亡短路
	if p_en.try_reflect_projectile(p_proj):
		return 3                          # R72 反弹盾
	if p_proj._boomerang:
		if float(p_proj._boom_icd.get(t_uid, 0.0)) > 0.0:
			return 3
		p_proj._boom_icd[t_uid] = p_proj.BOOM_HIT_ICD
		var away: Vector2 = p_proj.global_position - p_en.global_position
		if away.length_squared() > 0.001 and p_proj.velocity.length() > 1.0:
			p_proj.velocity = p_proj.velocity.normalized().lerp(away.normalized(), 0.30) \
				* p_proj.velocity.length()
	if p_proj._flight_sword:
		EventBus.emit_sword_mark(p_en.global_position, p_proj.velocity.angle())
	p_proj._pierce_hits += 1
	# ctx 构建 + 词条预聚合（ON_HIT 派发在此——crit 改写口先于掷骰，与逐命中臂同序）
	var ctx := p_proj._build_damage_ctx(p_en)
	var tctx := p_proj._prepare_hit_traits(ctx, p_en)
	var t_a := Time.get_ticks_usec()          # 臂可比窗起点（resolve 入口等位——排除 ctx/词条段）
	# 入口防御复刻（resolve 0 段：NaN/Inf → 弃 + 计数；负 base → 钳 0 + 计数）
	var invalid := not is_finite(ctx.base_atk) or not is_finite(ctx.flat_bonus) \
		or not is_finite(ctx.crit_chance) or not is_finite(ctx.crit_mult)
	if not invalid:
		for e: Dictionary in ctx.add_entries:
			if not is_finite(float(e.get("contrib", 0.0))):
				invalid = true
				break
	if not invalid:
		for e: Dictionary in ctx.mult_pools:
			if not is_finite(float(e.get("contrib", 0.0))):
				invalid = true
				break
	if not invalid:
		for e: Dictionary in ctx.local_pools:
			if not is_finite(float(e.get("contrib", 0.0))):
				invalid = true
				break
	var add_total := _add_total_for(p_proj, ctx)
	if not invalid and not is_finite(add_total):
		invalid = true                    # add 条目非有限（等价 _sanitize 逐条口——和有限⇔条目有限）
	if invalid:
		# 0 段先于预算闸（arm 序：_sanitize 最先）——无效输入直接弃（resolve null 同位）
		p_pipeline.count_stat("dropped_invalid")
		_pair_hold = {"proj": p_proj, "en": p_en, "ph": null, "tctx": tctx}
		_chunk_settle_us += Time.get_ticks_usec() - t_a
		return 2
	if ctx.base_atk < 0.0:
		ctx.base_atk = 0.0                # 负 base 钳（_sanitize 同式——折算前落位）
		p_pipeline.count_stat("sanitized_negative")
	# 预算闸/顺延（-4 全弃同通道；顺延不掷骰）
	var ph := p_pipeline.admit_for_batch(ctx)
	if ph != null:
		_pair_hold = {"proj": p_proj, "en": p_en, "ph": ph, "tctx": tctx}
		_chunk_settle_us += Time.get_ticks_usec() - t_a
		return 1
	# 暴击预掷（0<chance<1 才消费流——HIT_NO_CRIT/边界 0/1 短路，与 _roll_crit 同条件）
	var rand_v := 0.0
	if (ctx.hit_flags & HIT_NO_CRIT_MASK) == 0:
		var chance := clampf(ctx.crit_chance, 0.0, 1.0)
		if chance > 0.0 and chance < 1.0:
			rand_v = p_pipeline.roll_crit_rand(ctx.rng_stream_id)
	# 目标表登记（块内唯一目标下标——核 hp 追踪域）
	var tkey := p_en.get_instance_id()
	var idx: Variant = _chunk_targets.get(tkey, -1)
	if int(idx) < 0:
		idx = _chunk_enemies.size()
		_chunk_targets[tkey] = idx
		_chunk_enemies.append(p_en)
		_chunk_hp0.append(p_en.hp)
		_chunk_dead0.append(1 if p_en.dead else 0)
		_chunk_acc_ub.append(0.0)
		_chunk_touched.append(false)
	# 输入折算（SoA 追加）
	var shield_mult := _shield_mult_for(ctx, p_en)
	var vuln := 0.0
	var sv: Variant = p_en.get("status_vuln")
	if sv != null:
		vuln = float(sv)
	_f_base.append(ctx.base_atk)
	_f_flat.append(ctx.flat_bonus)
	_f_chance.append(ctx.crit_chance)
	_f_cmult.append(ctx.crit_mult)
	_f_rand.append(rand_v)
	_f_resist.append(p_en.get_resist(ctx.element))
	_f_vuln.append(vuln)
	_f_add.append(add_total)
	_f_shield.append(shield_mult)
	_f_flags.append(ctx.hit_flags)
	_f_tidx.append(int(idx))
	_f_immune.append(1 if p_en.is_elem_immune(ctx.element) else 0)
	_f_mp_off.append(_f_mp_pool.size())
	for e: Dictionary in ctx.mult_pools:
		_f_mp_pool.append(_key_id(e.get("pool_id", &"")))
		_f_mp_uid.append(int(e.get("source_uid", 0)))
		_f_mp_prio.append(int(e.get("priority", 0)))
		_f_mp_contrib.append(float(e.get("contrib", 0.0)))
		_f_mp_cap.append(float(e.get("cap_pool", 0.0)))
	_f_lp_off.append(_f_lp_pool.size())
	for e: Dictionary in ctx.local_pools:
		_f_lp_pool.append(_key_id(e.get("local_id", &"")))
		_f_lp_contrib.append(float(e.get("contrib", 0.0)))
		_f_lp_cap.append(float(e.get("cap_local", 0.0)))
	# 边界簿记（本对入块后生效——判据供后继对）
	_chunk_acc_ub[idx] = _chunk_acc_ub[idx] + _damage_ub(ctx, p_en, p_bal, add_total, shield_mult)
	_chunk_touched[idx] = true
	if bool(_proj_meta_for(p_proj)["pierce_hook"]):
		_chunk_pierce_hook = true
	# 块内穿透/回收预测（相位②前守卫语义——块冲刷后清零重读真值）
	if not p_proj._boomerang:
		var pid := p_proj.get_instance_id()
		var left: int = _virt_pierce.get(pid, p_proj.pierce_left)
		left -= 1
		_virt_pierce[pid] = left
		if left <= 0:
			_recycle_pend[pid] = true
	# 相位②回放记录（纯值+对象引用——不持弹 scratch ctx）
	_recs.append({
		"proj": p_proj, "target": p_en, "tctx": tctx,
		"key": DamagePipeline._idem_key(ctx),
		"source_uid": ctx.source_uid, "target_uid": ctx.target_uid,
		"frame_stamp": ctx.frame_stamp, "element": ctx.element,
		"hit_flags": ctx.hit_flags, "pos": ctx.pos,
		"serial": p_proj.run_serial,
	})
	_chunk_settle_us += Time.get_ticks_usec() - t_a
	return 0


var _pair_hold: Dictionary = {}               # 顺延/弃置对的即时回放载荷（mode 1/2）
var _chunk_settle_us: int = 0                # 臂可比结算轴累计（相位① admit..rec + 核 + 相位②
                                             # result/take_result/广播缓存——排除 _on_settled）
var _chunk_core_us: int = 0                  # 核调用单项（QA 仪表）


func _add_total_for(p_proj: ProjectileBase, p_ctx: DamageContext) -> float:
	# ③ 物化读数：面板快照内嵌跨池和（weapon_base.build_panel_snapshot 物化口——spawn
	# 冻结随弹携带）；快照无键（测试直构/旧快照）或词条面追加了 add 条目 → 现折回退。
	var snap_total: Variant = p_proj.panel_snapshot.get("add_total", NAN)
	if typeof(snap_total) == TYPE_FLOAT and is_finite(snap_total) \
			and p_ctx.add_entries.size() == (p_proj._panel_add_entries as Array).size():
		return float(snap_total)
	return ModifierStack.fold_add_total(
		ModifierStack.fold_add_pool_sums(p_proj._panel_add_entries))


func _shield_mult_for(p_ctx: DamageContext, p_en: Enemy) -> float:
	# take_result 正面盾几何折算（逐字——相位② take_result 内同式重算同值；核 hp 追踪
	# 需先知乘子）
	if p_en._frontal_shield <= 0.0:
		return 1.0
	var pl := p_en._player()
	if pl == null or not is_instance_valid(pl):
		return 1.0
	var to_hit := (p_ctx.pos - p_en.global_position).normalized()
	var to_player := p_en._get_dir_to_player(pl) if p_en._ensure_frame_geom(pl) \
		else (pl.global_position - p_en.global_position).normalized()
	if to_hit.dot(to_player) >= cos(p_en._shield_arc * 0.5):
		return 1.0 - p_en._frontal_shield
	return 1.0


func _damage_ub(p_ctx: DamageContext, p_en: Enemy, p_bal: BalanceTables, p_add_total: float,
		p_shield_mult: float) -> float:
	# 可能击杀上界（边界判据——保守超集）：S 精确（④+⑦b 同式）× M≤min(∏(1+max(Σ,
	# cap_seen)),cap_prod)（无去重原始和——超集）× L 同形（无帽）× max(1,crit_mult)
	# × V 精确 → 钳 alarm 帽 × 盾乘子；负贡献域（Σ<0/S<0）→ INF（判定恒边界——诚实
	# 保守）；免疫 → 0。
	if p_en.is_elem_immune(p_ctx.element):
		return 0.0
	var base := p_ctx.base_atk
	if base <= 0.0:
		return 0.0
	var cap_ceil := maxf(base * p_bal.r_alarm_ratio, 0.0)
	var flat_cap := p_bal.flat_ratio_cap * base
	var s_val := base * (1.0 + p_add_total) \
		+ (p_ctx.flat_bonus if p_ctx.flat_bonus <= flat_cap else flat_cap)
	if s_val < 0.0:
		return INF
	var m_prod := _pools_upper_product(p_ctx.mult_pools, "pool_id", "contrib", "cap_pool", p_bal.cap_prod)
	if m_prod == INF:
		return INF
	var l_prod := _pools_upper_product(p_ctx.local_pools, "local_id", "contrib", "cap_local", INF)
	if l_prod == INF:
		return INF
	var v_val := 1.0 - p_en.get_resist(p_ctx.element)
	if v_val <= 0.0:
		return 0.0
	var ub := s_val * m_prod * l_prod * maxf(1.0, p_ctx.crit_mult) * v_val
	if ub > cap_ceil:
		ub = cap_ceil
	return ub * p_shield_mult


func _pools_upper_product(p_entries: Array[Dictionary], p_id_key: String,
		p_contrib_key: String, p_cap_key: String, p_ceiling: float) -> float:
	# 无去重上界乘积：池首现序 Σ 原始 contrib（负域 → INF）；因子 1+max(Σ, cap_seen)
	var ids: Array = []
	var sums: Array[float] = []
	var caps: Array[float] = []
	for e: Dictionary in p_entries:
		var pid: StringName = e.get(p_id_key, &"")
		var idx := ids.find(pid)
		var c := float(e.get(p_contrib_key, 0.0))
		if idx < 0:
			ids.append(pid)
			sums.append(c)
			caps.append(float(e.get(p_cap_key, 0.0)))
		else:
			sums[idx] = sums[idx] + c
			caps[idx] = maxf(caps[idx], float(e.get(p_cap_key, 0.0)))
	var prod := 1.0
	for i in range(ids.size()):
		if sums[i] < 0.0:
			return INF
		prod *= 1.0 + maxf(sums[i], caps[i])
	return minf(prod, p_ceiling) if p_ceiling < INF else prod


# ── 块冲刷：批字典构造 → 核一次调用（并列回退参考批）→ 相位②回放 ───────────────
func _flush_chunk(p_pipeline: DamagePipeline, p_bal) -> void:
	if _recs.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	var batch := _build_batch_dict(p_bal)
	var tc0 := Time.get_ticks_usec()
	var out: Dictionary = _core.resolve_damage_batch(batch)
	_chunk_core_us = Time.get_ticks_usec() - tc0
	if out.get("fallback", false):
		batch_stats["fallbacks"] = int(batch_stats.get("fallbacks", 0)) + 1
		DebugStats.count(&"damage_batch_approx_tie")
		out = reference_resolve_batch(batch, _key_names)
	_settle_replay(p_pipeline, out)
	batch_stats["chunks"] = int(batch_stats.get("chunks", 0)) + 1
	batch_stats["hits"] = int(batch_stats.get("hits", 0)) + _recs.size()
	batch_stats["max_chunk"] = maxi(int(batch_stats.get("max_chunk", 0)), _recs.size())
	batch_stats["core_us"] = int(batch_stats.get("core_us", 0)) + _chunk_core_us
	batch_stats["settle_us"] = int(batch_stats.get("settle_us", 0)) + _chunk_settle_us
	if DamagePipeline.SETTLE_PROBE:
		p_pipeline.add_settle_us(_chunk_settle_us)
	_reset_chunk()


func _build_batch_dict(p_bal) -> Dictionary:
	_f_mp_off.append(_f_mp_pool.size())     # 末块终点哨兵（n+1 位）
	_f_lp_off.append(_f_lp_pool.size())
	return {
		"n": _recs.size(),
		"flat_ratio_cap": p_bal.flat_ratio_cap,
		"cap_mul_count": p_bal.cap_mul_count,
		"cap_prod": p_bal.cap_prod,
		"r_alarm_ratio": p_bal.r_alarm_ratio,
		"base_atk": _f_base, "flat_bonus": _f_flat, "crit_chance": _f_chance,
		"crit_mult": _f_cmult, "crit_rand": _f_rand, "shield_mult": _f_shield,
		"target_resist": _f_resist, "target_vuln": _f_vuln, "add_total": _f_add,
		"hit_flags": _f_flags, "target_idx": _f_tidx, "immune": _f_immune,
		"hp0": _chunk_hp0, "target_dead0": _chunk_dead0,
		"mp_off": _f_mp_off, "mp_pool": _f_mp_pool, "mp_uid": _f_mp_uid,
		"mp_prio": _f_mp_prio, "mp_contrib": _f_mp_contrib, "mp_cap": _f_mp_cap,
		"lp_off": _f_lp_off, "lp_pool": _f_lp_pool, "lp_contrib": _f_lp_contrib,
		"lp_cap": _f_lp_cap,
		"pool_key_rank": _key_rank_now(),
	}


func _settle_replay(p_pipeline: DamagePipeline, p_out: Dictionary) -> void:
	# 相位②：批序逐对 ⑨b 写血（take_result 真链）+ 结果构造 + _on_settled 后处理
	# （serial 守卫：相位①期间晚对 ON_HIT 若回收早对弹——现网无此效果，防御位）
	var n := int(p_out["n"])
	var o_panel: PackedFloat64Array = p_out["panel"]
	var o_mprod: PackedFloat64Array = p_out["mult_product"]
	var o_lprod: PackedFloat64Array = p_out["local_product"]
	var o_factor: PackedFloat64Array = p_out["target_factor"]
	var o_final: PackedFloat64Array = p_out["final_value"]
	var o_ratio: PackedFloat64Array = p_out["ratio"]
	var o_crit: PackedByteArray = p_out["crit_flag"]
	var o_killed: PackedByteArray = p_out["killed"]
	var o_immune: PackedByteArray = p_out["immune"]
	var o_cflat: PackedByteArray = p_out["clamped_flat"]
	var o_compressed: PackedByteArray = p_out["compressed"]
	var o_alarm: PackedByteArray = p_out["alarm"]
	var o_pool_count: PackedInt32Array = p_out["pool_count"]
	var o_outcome: PackedByteArray = p_out["outcome"]
	var o_bd_pool: PackedInt32Array = p_out["bd_pool"]
	var o_bd_agg: PackedFloat64Array = p_out["bd_agg"]
	var o_bd_off: PackedInt32Array = p_out["bd_off"]
	var o_trunc_pool: PackedInt32Array = p_out["trunc_pool"]
	var o_trunc_off: PackedInt32Array = p_out["trunc_off"]
	var o_dd_pool: PackedInt32Array = p_out["dd_pool"]
	var o_dd_uid: PackedInt32Array = p_out["dd_uid"]
	var o_dd_off: PackedInt32Array = p_out["dd_off"]
	for i in range(n):
		if o_outcome[i] != 0:
			continue                   # 防御丢弃（常态不可达——分块边界保证）
		var rec: Dictionary = _recs[i]
		var en := rec["target"] as Enemy
		if not is_instance_valid(en):
			continue
		var proj := rec["proj"] as ProjectileBase
		if not is_instance_valid(proj) or not proj._live \
				or proj.run_serial != int(rec["serial"]):
			batch_stats["replay_serial_guard"] = int(batch_stats.get("replay_serial_guard", 0)) + 1
			DebugStats.count(&"damage_batch_replay_guard")
			continue
		var t_p := Time.get_ticks_usec()
		var result := _build_result(i, rec, o_panel, o_mprod, o_lprod, o_factor, o_final,
			o_ratio, o_crit, o_killed, o_immune, o_cflat, o_compressed, o_alarm,
			o_pool_count, o_bd_pool, o_bd_agg, o_bd_off, o_trunc_pool, o_trunc_off,
			o_dd_pool, o_dd_uid, o_dd_off)
		p_pipeline.apply_batch_settled(en, result, int(rec["key"]))
		_chunk_settle_us += Time.get_ticks_usec() - t_p
		proj._on_settled(en, result, rec["tctx"])


func _build_result(p_i: int, p_rec: Dictionary,
		p_panel: PackedFloat64Array, p_mprod: PackedFloat64Array, p_lprod: PackedFloat64Array,
		p_factor: PackedFloat64Array, p_final: PackedFloat64Array, p_ratio: PackedFloat64Array,
		p_crit: PackedByteArray, p_killed: PackedByteArray, p_immune: PackedByteArray,
		p_cflat: PackedByteArray, p_compressed: PackedByteArray, p_alarm: PackedByteArray,
		p_pool_count: PackedInt32Array, p_bd_pool: PackedInt32Array, p_bd_agg: PackedFloat64Array,
		p_bd_off: PackedInt32Array, p_trunc_pool: PackedInt32Array, p_trunc_off: PackedInt32Array,
		p_dd_pool: PackedInt32Array, p_dd_uid: PackedInt32Array, p_dd_off: PackedInt32Array) -> DamageResult:
	var r := DamageResult.new()
	r.final_value = p_final[p_i]
	r.is_crit = p_crit[p_i] != 0
	r.killed = p_killed[p_i] != 0         # apply_batch_settled 以 take_result 实测回写
	var en := p_rec["target"] as Enemy
	r.element = int(p_rec["element"])
	r.immune = p_immune[p_i] != 0
	r.source_uid = int(p_rec["source_uid"])
	r.target_uid = int(p_rec["target_uid"])
	r.frame_stamp = int(p_rec["frame_stamp"])
	r.pos = p_rec["pos"]
	r.panel_snapshot = p_panel[p_i]
	r.mult_product = p_mprod[p_i]
	r.local_product = p_lprod[p_i]
	r.target_factor = p_factor[p_i]
	r.target_tags = int(en.get("tags")) if en != null and is_instance_valid(en) else 0
	var bd := {}
	for j in range(p_bd_off[p_i], p_bd_off[p_i + 1]):
		bd[_key_names[p_bd_pool[j]]] = p_bd_agg[j]
	r.pool_breakdown = bd
	var flags := int(p_rec["hit_flags"])
	var fl := GameConst.FeelLevel.HIT
	var ps := GameConst.PopupStyle.NORMAL
	if (flags & HIT_IS_REACTION) != 0:
		fl = GameConst.FeelLevel.CATALYST
		ps = GameConst.PopupStyle.REACTION
	elif (flags & HIT_IS_DOT) != 0:
		ps = GameConst.PopupStyle.DOT
	elif r.is_crit:
		fl = GameConst.FeelLevel.CRIT
		ps = GameConst.PopupStyle.CRIT
	r.feel_level = fl
	r.popup_style = ps
	if r.immune:
		r.feel_level = GameConst.FeelLevel.HIT
		r.popup_style = GameConst.PopupStyle.IMMUNE
	var a := DamageAudit.new()
	a.clamped_flat = p_cflat[p_i] != 0
	a.compressed = p_compressed[p_i] != 0
	a.alarm = p_alarm[p_i] != 0
	a.ratio = p_ratio[p_i]
	a.pool_count = p_pool_count[p_i]
	a.mult_product = p_mprod[p_i]
	var trunc: Array[StringName] = []
	for j in range(p_trunc_off[p_i], p_trunc_off[p_i + 1]):
		trunc.append(_key_names[p_trunc_pool[j]])
	a.truncated_mults = trunc
	var dds: Array[Dictionary] = []
	for j in range(p_dd_off[p_i], p_dd_off[p_i + 1]):
		dds.append({"pool_id": _key_names[p_dd_pool[j]], "source_uid": p_dd_uid[j]})
	a.dedup_defense = dds
	r.audit = a
	return r


# ── GDScript 参考批结算（⑤d 近似并列回退位 + QA 双臂对拍真源） ──────────────────
# 与原生核同 schema 同出参——④走 ModifierStack.apply_flat、⑤/⑥走 aggregate_mults/
# aggregate_local（原聚合+Godot sort_custom 原比较器=逐命中臂位级同构）、③用入参
# add_total（fold 同序等价——QA 另设 fold==aggregate_add 等价断言）、⑦预掷值直用
# （零补抽）。核/参考两臂同批输入逐位一致=主控授权护栏（dwfq-cfb3b1cf-4）验收真源。
static func reference_resolve_batch(p_batch: Dictionary, p_keys: Array[StringName]) -> Dictionary:
	var n := int(p_batch["n"])
	var out := {"n": n}
	if n <= 0:
		return out
	var flat_ratio_cap: float = p_batch["flat_ratio_cap"]
	var cap_mul_count: int = p_batch["cap_mul_count"]
	var cap_prod: float = p_batch["cap_prod"]
	var alarm_ratio: float = p_batch["r_alarm_ratio"]
	var base_a: PackedFloat64Array = p_batch["base_atk"]
	var flat_a: PackedFloat64Array = p_batch["flat_bonus"]
	var chance_a: PackedFloat64Array = p_batch["crit_chance"]
	var cmult_a: PackedFloat64Array = p_batch["crit_mult"]
	var rand_a: PackedFloat64Array = p_batch["crit_rand"]
	var shield_a: PackedFloat64Array = p_batch["shield_mult"]
	var resist_a: PackedFloat64Array = p_batch["target_resist"]
	var vuln_a: PackedFloat64Array = p_batch["target_vuln"]
	var add_a: PackedFloat64Array = p_batch["add_total"]
	var flags_a: PackedInt32Array = p_batch["hit_flags"]
	var tidx_a: PackedInt32Array = p_batch["target_idx"]
	var immune_a: PackedByteArray = p_batch["immune"]
	var hp0_a: PackedFloat64Array = p_batch["hp0"]
	var dead0_a: PackedByteArray = p_batch["target_dead0"]
	var mp_off: PackedInt32Array = p_batch["mp_off"]
	var mp_pool: PackedInt32Array = p_batch["mp_pool"]
	var mp_uid: PackedInt32Array = p_batch["mp_uid"]
	var mp_prio: PackedInt32Array = p_batch["mp_prio"]
	var mp_contrib: PackedFloat64Array = p_batch["mp_contrib"]
	var mp_cap: PackedFloat64Array = p_batch["mp_cap"]
	var lp_off: PackedInt32Array = p_batch["lp_off"]
	var lp_pool: PackedInt32Array = p_batch["lp_pool"]
	var lp_contrib: PackedFloat64Array = p_batch["lp_contrib"]
	var lp_cap: PackedFloat64Array = p_batch["lp_cap"]

	var n_t := hp0_a.size()
	var hp: Array[float] = []
	hp.resize(n_t)
	var dead: Array[int] = []
	dead.resize(n_t)
	for t in range(n_t):
		hp[t] = hp0_a[t]
		dead[t] = 1 if (t < dead0_a.size() and dead0_a[t] != 0) else 0

	var o_panel := PackedFloat64Array(); o_panel.resize(n)
	var o_mprod := PackedFloat64Array(); o_mprod.resize(n)
	var o_lprod := PackedFloat64Array(); o_lprod.resize(n)
	var o_factor := PackedFloat64Array(); o_factor.resize(n)
	var o_final := PackedFloat64Array(); o_final.resize(n)
	var o_ratio := PackedFloat64Array(); o_ratio.resize(n)
	var o_crit := PackedByteArray(); o_crit.resize(n)
	var o_killed := PackedByteArray(); o_killed.resize(n)
	var o_immune := PackedByteArray(); o_immune.resize(n)
	var o_cflat := PackedByteArray(); o_cflat.resize(n)
	var o_compressed := PackedByteArray(); o_compressed.resize(n)
	var o_alarm := PackedByteArray(); o_alarm.resize(n)
	var o_pool_count := PackedInt32Array(); o_pool_count.resize(n)
	var o_outcome := PackedByteArray(); o_outcome.resize(n)
	var o_hp_after := PackedFloat64Array(); o_hp_after.resize(n_t)
	var o_dead_after := PackedByteArray(); o_dead_after.resize(n_t)
	var o_bd_pool := PackedInt32Array()
	var o_bd_agg := PackedFloat64Array()
	var o_bd_off := PackedInt32Array(); o_bd_off.resize(n + 1)
	var o_trunc_pool := PackedInt32Array()
	var o_trunc_off := PackedInt32Array(); o_trunc_off.resize(n + 1)
	var o_dd_pool := PackedInt32Array()
	var o_dd_uid := PackedInt32Array()
	var o_dd_off := PackedInt32Array(); o_dd_off.resize(n + 1)
	var bd_n := 0
	var trunc_n := 0
	var dd_n := 0

	var stack := ModifierStack.new()
	var entries: Array[Dictionary] = []
	var lentries: Array[Dictionary] = []

	for i in range(n):
		var t := tidx_a[i]
		o_bd_off[i] = bd_n
		o_trunc_off[i] = trunc_n
		o_dd_off[i] = dd_n
		if t < 0 or t >= n_t or dead[t] == 1:
			o_outcome[i] = 1
			o_mprod[i] = 1.0
			o_lprod[i] = 1.0
			o_factor[i] = 1.0
			continue
		stack.add_pool_sum.clear()
		stack.flat_clamped = 0.0
		stack.mult_pools.clear()
		stack.resolved_mults.clear()
		stack.product_clamped = 1.0
		stack.local_product = 1.0
		stack.audit = DamageAudit.new()
		# ④ flat 钳（ModifierStack 原口）
		stack.apply_flat(flat_a[i], base_a[i], flat_ratio_cap)
		# ⑤ 乘区聚合（原口——分组/去重/帽/名额/整体钳全同）
		entries.clear()
		for j in range(mp_off[i], mp_off[i + 1]):
			entries.append({
				"pool_id": p_keys[mp_pool[j]],
				"source_uid": mp_uid[j],
				"contrib": mp_contrib[j],
				"cap_pool": mp_cap[j],
				"priority": mp_prio[j],
			})
		stack.aggregate_mults(entries, cap_mul_count, cap_prod)
		# ⑥ Local 池（原口）
		lentries.clear()
		for j in range(lp_off[i], lp_off[i + 1]):
			lentries.append({
				"local_id": p_keys[lp_pool[j]],
				"contrib": lp_contrib[j],
				"cap_local": lp_cap[j],
			})
		stack.aggregate_local(lentries)
		# ⑦ 暴击（预掷值直用——零补抽）
		var crit := false
		if (flags_a[i] & HIT_NO_CRIT_MASK) == 0:
			var chance := clampf(chance_a[i], 0.0, 1.0)
			if chance >= 1.0:
				crit = true
			elif chance > 0.0:
				crit = rand_a[i] < chance
		# ⑧ 免疫（先清暴击——⑨a ratio/final 口径）
		var is_imm := immune_a[i] != 0
		if is_imm:
			crit = false
		var v_val := 0.0 if is_imm else (1.0 - resist_a[i]) * (1.0 + vuln_a[i])
		# ⑦b S（③=add_total 物化等价）
		var s_val := base_a[i] * (1.0 + add_a[i]) + stack.flat_clamped
		# ⑨a 终值 + R_alarm
		var c_val := cmult_a[i] if crit else 1.0
		var raw := s_val * stack.product_clamped * stack.local_product * c_val * v_val
		var fin := clampf(raw, 0.0, maxf(base_a[i] * alarm_ratio, 0.0))
		if not is_finite(fin):
			fin = 0.0
		var ratio_audit := 0.0
		var alarm := false
		if base_a[i] > 0.0:
			ratio_audit = s_val * stack.product_clamped * stack.local_product * c_val / base_a[i]
			if ratio_audit > alarm_ratio:
				alarm = true
		# ⑨b 写血/killed
		var dmg := maxf(fin * shield_a[i], 0.0)
		hp[t] -= dmg
		var killed := false
		if hp[t] <= 0.0:
			hp[t] = 0.0
			dead[t] = 1
			killed = true
		# 出参
		o_panel[i] = s_val
		o_mprod[i] = stack.product_clamped
		o_lprod[i] = stack.local_product
		o_factor[i] = v_val
		o_final[i] = fin
		o_ratio[i] = ratio_audit
		o_crit[i] = 1 if crit else 0
		o_killed[i] = 1 if killed else 0
		o_immune[i] = 1 if is_imm else 0
		o_cflat[i] = 1 if stack.audit.clamped_flat else 0
		o_compressed[i] = 1 if stack.audit.compressed else 0
		o_alarm[i] = 1 if alarm else 0
		o_pool_count[i] = stack.audit.pool_count
		for m: Dictionary in stack.resolved_mults:
			o_bd_pool.append(p_keys.find(m["pool_id"]))
			o_bd_agg.append(float(m["agg"]))
			bd_n += 1
		for pid: StringName in stack.audit.truncated_mults:
			o_trunc_pool.append(p_keys.find(pid))
			trunc_n += 1
		for dd: Dictionary in stack.audit.dedup_defense:
			o_dd_pool.append(p_keys.find(dd["pool_id"]))
			o_dd_uid.append(int(dd["source_uid"]))
			dd_n += 1
	o_bd_off[n] = bd_n
	o_trunc_off[n] = trunc_n
	o_dd_off[n] = dd_n
	for t in range(n_t):
		o_hp_after[t] = hp[t]
		o_dead_after[t] = dead[t]
	out["panel"] = o_panel
	out["mult_product"] = o_mprod
	out["local_product"] = o_lprod
	out["target_factor"] = o_factor
	out["final_value"] = o_final
	out["ratio"] = o_ratio
	out["crit_flag"] = o_crit
	out["killed"] = o_killed
	out["immune"] = o_immune
	out["clamped_flat"] = o_cflat
	out["compressed"] = o_compressed
	out["alarm"] = o_alarm
	out["pool_count"] = o_pool_count
	out["outcome"] = o_outcome
	out["hp_after"] = o_hp_after
	out["dead_after"] = o_dead_after
	out["bd_pool"] = o_bd_pool
	out["bd_agg"] = o_bd_agg
	out["bd_off"] = o_bd_off
	out["trunc_pool"] = o_trunc_pool
	out["trunc_off"] = o_trunc_off
	out["dd_pool"] = o_dd_pool
	out["dd_uid"] = o_dd_uid
	out["dd_off"] = o_dd_off
	return out


# ── 池键 intern / 块复位 ──────────────────────────────────────────────────────
func _key_id(p_name: StringName) -> int:
	var id: Variant = _key_ids.get(p_name, -1)
	if int(id) >= 0:
		return int(id)
	var nid := _key_names.size()
	_key_ids[p_name] = nid
	_key_names.append(p_name)
	_key_rank_dirty = true
	return nid


func _key_rank_now() -> PackedInt32Array:
	if _key_rank_dirty:
		var order: Array = []
		order.resize(_key_names.size())
		for k in range(order.size()):
			order[k] = k
		var names := _key_names
		order.sort_custom(func(a, b) -> bool:
			return String(names[a]) < String(names[b]))
		var out := PackedInt32Array()
		out.resize(_key_names.size())
		for pos in range(order.size()):
			out[order[pos]] = pos
		_key_rank = out
		_key_rank_dirty = false
	return _key_rank


func _reset_chunk() -> void:
	_f_base.resize(0); _f_flat.resize(0); _f_chance.resize(0); _f_cmult.resize(0)
	_f_rand.resize(0); _f_resist.resize(0); _f_vuln.resize(0); _f_add.resize(0)
	_f_shield.resize(0); _f_flags.resize(0); _f_tidx.resize(0); _f_immune.resize(0)
	_f_mp_off.resize(0); _f_mp_pool.resize(0); _f_mp_uid.resize(0); _f_mp_prio.resize(0)
	_f_mp_contrib.resize(0); _f_mp_cap.resize(0)
	_f_lp_off.resize(0); _f_lp_pool.resize(0); _f_lp_contrib.resize(0); _f_lp_cap.resize(0)
	_recs.clear()
	_chunk_targets.clear()
	_chunk_enemies.clear()
	_chunk_hp0.resize(0)
	_chunk_dead0.resize(0)
	_chunk_acc_ub.clear()
	_chunk_touched.clear()
	_chunk_pierce_hook = false
	_virt_pierce.clear()
	_recycle_pend.clear()
	_proj_meta.clear()
	_chunk_settle_us = 0
	_chunk_core_us = 0
