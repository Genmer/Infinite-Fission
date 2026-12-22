# scripts/combat/trait/builtin/trait_effect_hit_burst.gd
# 命中迸裂家族（EF_HIT_BURST，用户反馈 2026-08-29「子弹命中分裂、扩散也可以来」）：
# MEC_HIT_BURST——直击落点向邻近敌人迸裂 value×ATK 的范围伤害 [质变]。
# · 触发时点：ON_HIT（词条随投射物/光束/近战六事件派发进入本处理器）。
# · 结算：落点半径 params.radius 内全体（排除直击主目标；同武器同帧的目标上限见
#   burst_max_targets_override），单体走「直接管线 resolve」
#   通道（同 EF_CRIT_SHARD 审查 Fix 4 口径：真件管线步骤 9b 内部 take_result 落血一次）。
# · 层 2：半径 params.radius_lv2 + value × params.ratio_lv2 递进（.tres params 契约键）。
# · 无闸门（与暴击弹片的阈值质变区分）：命中即发，冷却由 hit 频率天然限制。
extends TraitEffect

const BURST_RADIUS_DEFAULT := 80.0           # 迸裂半径缺省 px（.tres params.radius 可覆写）

static var burst_dedupe_override: int = -1    # R301 A-T8 回退开关：-1 自动 / 0 关 / 1 开
static var dropped_dupe: int = 0              # R301 A-T8 自证口：同帧同武器同目标被跳过的候选数
static var _dedup_weapon: int = 0             # 去重集合归属：武器 uid 与帧号任一变化即清空
static var _dedup_frame: int = 0
static var _dedup_targets: Dictionary = {}
static var burst_max_targets_override: int = -2   # 同武器同帧迸裂目标上限：-2 自动 / -1 不限 / ≥0 强制上限
static var burst_max_targets_auto: int = 6        # 自动档在保帧模式开时的上限（保帧模式关则不限）
static var burst_pos_query_override: int = -1     # M2-A3：-1 query_circle_pos / 0 = query_circle + 逐候选重读（改前口径）
static var _cap_weapon: int = 0                # 上限计数归属：武器 uid 与帧号任一变化即清零
static var _cap_frame: int = 0
static var _cap_settled: int = 0


static func dedupe_on() -> bool:
	if burst_dedupe_override == 0:
		return false
	if burst_dedupe_override == 1:
		return true
	return GameConfig.is_mobile() and PerfGovernor.weapon_lod_on()


static func burst_cap_now() -> int:
	# 迸裂目标上限的现值，-1 表示不限；自动档只看保帧模式
	if burst_max_targets_override >= 0:
		return burst_max_targets_override
	if burst_max_targets_override == -2 and PerfGovernor.boost_mode():
		return burst_max_targets_auto
	return -1


func handle(p_trait: TraitBase, p_ctx: TraitContext) -> void:
	if p_ctx.event != GameConst.TraitEvent.ON_HIT:
		return
	# 宿主武器可能中途被移除（飞行中弹体）——失效引用按无武器处理
	if p_ctx.weapon == null or not is_instance_valid(p_ctx.weapon) \
			or p_ctx.damage_ctx == null:
		return
	var grid: SpaceGrid = p_ctx.weapon.enemy_grid
	if grid == null:
		return
	var params: Dictionary = p_trait.data.params
	var radius := float(params.get("radius", BURST_RADIUS_DEFAULT))
	var ratio := float(p_trait.data.value)
	if p_trait.layers >= 2:
		radius = float(params.get("radius_lv2", radius))
		# R262b L9 口径注：本键为「乘数口径」（×1.28 递进 0.35→0.448≈文案 45%）——
		# 与 MEC_KILL_BLAST atk_ratio_lv2 的「绝对白值口径」（0.45 直取，见
		# trait_effect_mech.gd）契约相反；改任一 .tres 数值前先核对此处乘除形态，两卡勿互抄
		ratio *= float(params.get("ratio_lv2", 1.0))
	var pos := p_ctx.damage_ctx.pos
	if p_ctx.projectile != null:
		pos = p_ctx.projectile.global_position
	var exclude: Node2D = p_ctx.damage_ctx.target as Node2D
	var pipeline: RefCounted = p_ctx.weapon.damage_pipeline
	if pipeline == null or not pipeline.has_method(&"resolve"):
		return
	var atk := maxf(p_ctx.damage_ctx.base_atk * ratio, 0.0)
	# R301 A-T8：同帧同武器同目标的重复提交，管线幂等闸本来就折返——这里提前跳过，不建
	# 结算上下文。只对真件管线开（桩管线未必有幂等闸）；base_atk 非有限值时管线先走入口
	# 防御、到不了幂等闸，不去重。
	var dedup := pipeline is DamagePipeline and is_finite(atk) and dedupe_on()
	if dedup and (_dedup_weapon != p_ctx.weapon.uid or _dedup_frame != GameConfig.frame_stamp):
		_dedup_weapon = p_ctx.weapon.uid
		_dedup_frame = GameConfig.frame_stamp
		_dedup_targets.clear()
	# 上限按「同武器同帧」跨迸裂调用累计（一次命中可挂多道迸裂词条，按单次调用计数
	# 会让总上限翻倍）；去重跳过的候选不算真结算、不占上限
	var cap_now: int = burst_cap_now()           # 一次 handle 只算一次，候选循环内不重读
	if cap_now >= 0 \
			and (_cap_weapon != p_ctx.weapon.uid or _cap_frame != GameConfig.frame_stamp):
		_cap_weapon = p_ctx.weapon.uid
		_cap_frame = GameConfig.frame_stamp
		_cap_settled = 0
	# 位置数组只在开态用：开态入队不结算，同一次调用内没有嵌套查询去改写共享候选缓冲。
	# 关态的同步结算会嵌套查询（击杀 → 遗物范围伤害），所以关态逐候选重读位置
	var burst_pos_query: bool = burst_pos_query_override != 0
	var wuid: int = p_ctx.weapon.uid
	var frame: int = GameConfig.frame_stamp
	var cap_on: bool = cap_now >= 0
	# 票据（pipe/on 循环外取一次）：迸裂次级结算入队，落地时才建最小 ctx
	var pipe := pipeline as DamagePipeline
	var on := pipe != null and DamagePipeline.queue_on()
	# 上限已满且队列开且无去重：候选循环必在首个合格候选处 break（零结算零计数），查询可免；
	# 去重开着必须保留完整查询（到上限后仍要累计重复目标数）
	if cap_now >= 0 and on and not dedup and _cap_settled >= cap_now:
		return
	var pos_static: bool = burst_pos_query and on
	var cand_pos := PackedVector2Array()
	var _cands: Array[Node2D] = grid.query_circle_pos(pos, radius, cand_pos) if pos_static \
		else grid.query_circle(pos, radius)
	var settled := 0
	var skipped := 0
	var ci := 0
	while ci < _cands.size():                 # 每轮按缓冲当前长度续排，同改前 for-in（嵌套查询会改写共享候选缓冲）
		var cand: Node2D = _cands[ci]
		ci += 1
		var en := cand as Enemy
		if cand == null or cand == exclude or (bool(cand.get("dead")) if en == null else en.dead):
			continue
		var reach := radius
		if en != null:
			reach += en.hitbox_r
		else:
			var hr: Variant = cand.get("hitbox_r")
			if hr != null:
				reach += float(hr)
		var cpos: Vector2 = cand_pos[ci - 1] if pos_static else (cand as Node2D).global_position
		if cpos.distance_to(pos) > reach:
			continue
		var uid: int = int(cand.get("uid")) if en == null else en.uid
		if dedup and _dedup_targets.has(uid):
			skipped += 1
			dropped_dupe += 1
			if not on:                        # 同步结算臂保持逐次计数；队列臂循环后一次合并
				(pipeline as DamagePipeline).count_stat("dropped_dupe")
			continue
		if cap_on and _cap_settled >= cap_now:
			break
		if dedup:
			_dedup_targets[uid] = true
		if on and en != null:
			pipe._enqueue_burst_ticket(wuid, en, uid, frame, atk,
				GameConst.HIT_IS_AOE_SECONDARY, cpos)
		else:
			var ctx := DamageContext.make()
			ctx.source_uid = wuid
			ctx.target = cand
			ctx.target_uid = uid
			ctx.frame_stamp = frame
			ctx.base_atk = atk
			ctx.element = GameConst.Element.KIN
			ctx.hit_flags |= GameConst.HIT_IS_AOE_SECONDARY
			ctx.pos = cpos
			pipeline.call(&"resolve", ctx)        # 步骤 9b 内部落血（见头注释通道说明）
		settled += 1
		_cap_settled += 1
	if on and skipped > 0:
		pipe.count_stat("dropped_dupe", skipped)   # skipped 逐次 +1 等价逐次 count_stat
	if settled + skipped > 0:
		DebugStats.count(&"hit_burst_triggered")
