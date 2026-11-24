# scripts/core/proj_sim_facade.gd
# R299 弹模拟核门面（wave2 T2 实装）：④ 弹桥三缓冲分区倒序驱动 + 插值弹段三口 +
# spawn 期喂核/归还注销。双臂纪律（space_grid/enemy_sim_facade 先例）：native_on=false
# （NATIVE_SIM 关/扩展缺失）时全路径零原生调用——tick_bridge 直通 _tick_projectiles、
# 插值三口直通现状遍历，关侧逐位不变承重墙。
# 开态分工：FissionProjCore 承担运动学全族（直线/加减速/回旋/掷斧/收束/edge bounce
# 慢路径口径/Homing 转向+arm+retarget/敌弹 efast/玩家 pfast）与窄相批产；GDScript 留壳
# =六大事件派发/词条对象图/DamageContext/回收链（E-04 序）/视觉族/weapon_ref 消费面。
# 驱动两臂：生产主路径=整池批驱（drive_batch 一次调用，槽序=④ 三缓冲分区倒序串接，
# 出批 SoA 平行数组+事件/命中对槽位流）；混合态（资格外弹混排/短路注入）回落逐弹
# 交错臂（drive_slot——与关态 GDScript 原臂逐位同序）。
# 序不变量：命中对=弹 tick 序×格行主序×桶内插入序（append_hit_pair 落缓冲，④ 尾
# _flush_hit_pairs/DamageSimFacade 消费端零改动）；run_serial 守卫原样（落对时快照）。
# 核心不持的面（门面补位）：_boom_icd 计时清扫（步前同位）、R285 收集制分流（grid_hit_frame
# 转_collect 旗喂核）、team==1 慢路径撞玩家（writeback 后直调 _check_player_hit 真体）。
class_name ProjSimFacade
extends RefCounted

# sim_projectile.h 常量镜像（冻结面）
const MOT_LINEAR := 0
const MOT_BALLISTIC := 1
const MOT_HOMING := 2
const FLAG_BOOM := 1
const FLAG_AXE := 2
const FLAG_CORRIDOR := 4
const FLAG_CONV_AUTHORED := 8
const FLAG_EFAST := 16
const FLAG_PFAST := 32
const EV_RECYCLE := 1
const EV_AXE_LAND := 2
const EV_BOOM_EXPIRE_FIRE := 3
const EV_BOUNCE := 4
const EV_CONTACT_EFAST := 5
const EV_RETARGET := 7
const DIRTY_TRAVELED := 1
const DIRTY_COUNTERS := 2
const DIRTY_BOOM := 4
const DIRTY_CONV := 8
const DIRTY_HOMING := 16
const DIRTY_TARGET := 32
# 分区臂（④ 三缓冲倒序驱动语义 = game_loop._tick_one_pool 同构）
const ARM_SLOW := 0
const ARM_EFAST := 1
const ARM_PFAST := 2
const PRUNE_SWEEP_STEPS := 30              # _prune_slots 兜底全扫周期（步）

static var instance: ProjSimFacade = null    # 惰性建（spawn/桥首调；关态恒 null 或零核对象）
static var batch_oneloop_override: int = -1  # 测试注入口（-1=注册与分桶合一遍 / 0=原三遍路径）

var _native_on := false
var _core: RefCounted = null                 # FissionProjCore（ClassDB 动态实例化——零编译期依赖）
var _slot_proj: Dictionary = {}              # slot -> ProjectileBase（槽↔node 映射；对账/注销用）
var _order: Array[ProjectileBase] = []       # 注册序（与核 slot_order 平行同序——ip 批按行直配零字典查）
var _mirror: Array[Node2D] = []              # 敌镜像下标 -> Enemy（④ 头整帧重建——命中对回放解析源）
var _en_pos := PackedVector2Array()
var _en_hr := PackedFloat64Array()
var _en_uid := PackedInt64Array()
var _en_dead := PackedInt32Array()
var _snap_stamp: int = -1                    # ip_snapshot 单帧单次守卫（双池两调——核 prev/curr 只许步进一次）
# 分区复用缓冲（语义=game_loop._tick_one_pool 三缓冲；成员级零每帧分配）
var _slow_buf: Array[Node2D] = []
var _fast_buf: Array[Node2D] = []
var _pfast_buf: Array[Node2D] = []
# 批驱缓冲（整池一次 drive_batch/push_states——生产主路径；=④ 分区倒序串接槽序）
var _bs := PackedInt32Array()
var _bs_nodes: Array[ProjectileBase] = []     # 与 _bs 平行的节点行（consume 零字典查）
var _bp := PackedVector2Array()
var _bv := PackedVector2Array()
var _bt := PackedInt32Array()
var _stale_buf: Array = []                   # _prune_slots 失效槽缓冲（零每扫分配）
var _prune_sweep_left: int = 0               # 兜底全扫倒计时（步）


func _init() -> void:
	_native_on = FissionSim.NATIVE_SIM and FissionSim.native_available()
	if _native_on:
		_core = ClassDB.instantiate("FissionProjCore")
		if _core == null:
			_native_on = false


func native_on() -> bool:
	return _native_on and _core != null


static func _gate() -> bool:
	return FissionSim.NATIVE_SIM and FissionSim.native_available()


static func _ensure() -> ProjSimFacade:
	if instance == null:
		instance = ProjSimFacade.new()
	return instance


# ── ④ 弹桥（game_loop PLAYING 帧唯一入口；关态直通 _tick_projectiles 逐字） ──────
static func tick_bridge(p_gl: GameLoop, p_gd: float) -> void:
	if not _gate():
		_drain_if_any()
		p_gl._tick_projectiles(p_gd)
		return
	var f := _ensure()
	if not f.native_on():
		p_gl._tick_projectiles(p_gd)
		return
	f.tick_pools(p_gl, p_gd)


static func _drain_if_any() -> void:
	# 门中途翻关（测试臂）：在册槽全注销——陈旧核态不得在翻回开态后续算
	var f := instance
	if f != null and f._core != null and not f._slot_proj.is_empty():
		f._drain_slots()


func tick_pools(p_gl: GameLoop, p_gd: float) -> void:
	_prune_slots()
	_feed_enemy_mirror(p_gl)
	var player: Node2D = p_gl.player
	var pv := player != null and is_instance_valid(player)
	var pp := player.global_position if pv else Vector2.ZERO
	var pr := 0.0
	if pv:
		if player is Player:
			pr = (player as Player).hitbox_radius
		else:
			var pr_v: Variant = player.get("hitbox_radius")
			pr = float(pr_v) if pr_v != null else 0.0
	_core.feed_frame(pp, pv, pr, GameLoop.sim30_effective(), GameLoop.grid_hit_frame)
	_tick_one_native(p_gl, p_gl._projectile_pool, p_gd, true, player, pr)
	_tick_one_native(p_gl, p_gl._homing_pool, p_gd, false, player, pr)


func _tick_one_native(p_gl: GameLoop, p_pool: ProjectilePool, p_gd: float,
		p_pfast_pool: bool, p_player: Node2D, p_player_r: float) -> void:
	# 分区判据/驱动序与 game_loop._tick_one_pool 同构（三缓冲 + 组内倒序；快N 计数同步）。
	# R301 B-T4：注册扫描与分桶合为一遍、批缓冲改方法倒序填（原 lambda 三调）；批槽序仍
	# = 三缓冲各自倒序串接，命中对序不变。回滚：batch_oneloop_override=0。
	if batch_oneloop_override == 0:
		_tick_one_native_legacy(p_gl, p_pool, p_gd, p_pfast_pool, p_player, p_player_r)
		return
	var actives := p_pool.active_projectiles()
	_slow_buf.clear()
	_fast_buf.clear()
	_pfast_buf.clear()
	var mixed := false
	var enemy_fast := GameLoop.ENEMY_BULLET_FAST_PATH
	var player_fast := GameLoop.PLAYER_BULLET_FAST_PATH and p_pfast_pool
	for proj in actives:
		var pb := proj as ProjectileBase
		if pb == null:
			_slow_buf.append(proj)
			continue
		var slot := pb.sim_slot
		if slot >= 0 and not pb._live:
			_drop_slot(pb, slot)              # 在册却已不活——等同步首清扫（否则本步应已摘槽）
			slot = -1
		if slot < 0:
			if pb._live:
				_register(pb)
			if pb.sim_slot < 0:
				mixed = true
		if enemy_fast and pb.team == 1 and pb._fast_path:
			_fast_buf.append(proj)
		elif player_fast and pb.team == 0 and pb._pfast:
			_pfast_buf.append(proj)
		else:
			_slow_buf.append(proj)
	if p_pfast_pool:
		p_gl._pfast_live = _pfast_buf.size()
	if mixed or ProjectileBase.shortcircuit_tick:
		# 逐弹交错臂（短路计数/GDScript 原臂保序混排——语义=关态逐字）
		var collect := GameLoop.grid_hit_frame
		var idx := _slow_buf.size() - 1
		while idx >= 0:
			_drive_one(_slow_buf[idx], ARM_SLOW, p_gd, p_player, p_player_r, collect)
			idx -= 1
		idx = _fast_buf.size() - 1
		while idx >= 0:
			_drive_one(_fast_buf[idx], ARM_EFAST, p_gd, p_player, p_player_r, collect)
			idx -= 1
		idx = _pfast_buf.size() - 1
		while idx >= 0:
			_drive_one(_pfast_buf[idx], ARM_PFAST, p_gd, p_player, p_player_r, collect)
			idx -= 1
		return
	# ── 批驱：三缓冲倒序串接（=关态驱动序）；预步（E-03 清/_boom_icd 清扫）随行进 ──
	_bs.clear()
	_bs_nodes.clear()
	_bp.clear()
	_bv.clear()
	_bt.clear()
	_fill_arm(_slow_buf, p_gd)
	_fill_arm(_fast_buf, p_gd)
	_fill_arm(_pfast_buf, p_gd)
	if _bs.is_empty():
		return
	_core.push_states(_bs, _bp, _bv, _bt)    # 冲刷期外写回推（反弹盾折返/回旋轻弹开）
	_drive_batch_timed(p_gd, p_player)


func _fill_arm(p_buf: Array[Node2D], p_gd: float) -> void:
	# 批缓冲按本缓冲倒序追加（槽/节点/位/速/队四路平行）；预步随行（E-03 清/_boom_icd 清扫）
	var j := p_buf.size() - 1
	while j >= 0:
		var node := p_buf[j]
		if is_instance_valid(node):
			var pb := node as ProjectileBase
			if pb.sim_slot >= 0 and pb._live:
				_bs.append(pb.sim_slot)
				_bs_nodes.append(pb)
				if not pb.hits_this_frame.is_empty():
					pb.hits_this_frame.clear()
				if pb._boomerang and not pb._boom_icd.is_empty():
					_boom_icd_sweep(pb, p_gd)
				_bp.append(pb.global_position)
				_bv.append(pb.velocity)
				_bt.append(pb.team)
		j -= 1


func _tick_one_native_legacy(p_gl: GameLoop, p_pool: ProjectilePool, p_gd: float,
		p_pfast_pool: bool, p_player: Node2D, p_player_r: float) -> void:
	# 原三遍路径（batch_oneloop_override=0 回滚臂）——R301 B-T4 改前原样，勿与主路径同步改
	# （仅 B-T11 的 命µs 桶随主路径补：两臂都走 _drive_batch_timed）
	var actives := p_pool.active_projectiles()
	_slow_buf.clear()
	_fast_buf.clear()
	_pfast_buf.clear()
	var mixed := false
	for proj in actives:
		var pb0 := proj as ProjectileBase
		if pb0 == null:
			continue
		if pb0.sim_slot < 0 and pb0._live:
			_register(pb0)
		if pb0.sim_slot < 0:
			mixed = true
	if GameLoop.ENEMY_BULLET_FAST_PATH or GameLoop.PLAYER_BULLET_FAST_PATH:
		for proj in actives:
			var pb := proj as ProjectileBase
			if GameLoop.ENEMY_BULLET_FAST_PATH and pb != null and pb.team == 1 and pb._fast_path:
				_fast_buf.append(proj)
			elif GameLoop.PLAYER_BULLET_FAST_PATH and p_pfast_pool and pb != null \
					and pb.team == 0 and pb._pfast:
				_pfast_buf.append(proj)
			else:
				_slow_buf.append(proj)
	else:
		_slow_buf.append_array(actives)
	if p_pfast_pool:
		p_gl._pfast_live = _pfast_buf.size()
	if mixed or ProjectileBase.shortcircuit_tick:
		# 逐弹交错臂（短路计数/GDScript 原臂保序混排——语义=关态逐字）
		var collect := GameLoop.grid_hit_frame
		var idx := _slow_buf.size() - 1
		while idx >= 0:
			_drive_one(_slow_buf[idx], ARM_SLOW, p_gd, p_player, p_player_r, collect)
			idx -= 1
		idx = _fast_buf.size() - 1
		while idx >= 0:
			_drive_one(_fast_buf[idx], ARM_EFAST, p_gd, p_player, p_player_r, collect)
			idx -= 1
		idx = _pfast_buf.size() - 1
		while idx >= 0:
			_drive_one(_pfast_buf[idx], ARM_PFAST, p_gd, p_player, p_player_r, collect)
			idx -= 1
		return
	# ── 批驱：三缓冲倒序串接（=关态驱动序）；预步（E-03 清/_boom_icd 清扫）随行进 ──
	_bs.clear()
	_bs_nodes.clear()
	_bp.clear()
	_bv.clear()
	_bt.clear()
	var append_arm := func(buf: Array[Node2D]) -> void:
		var j := buf.size() - 1
		while j >= 0:
			var node := buf[j]
			if is_instance_valid(node):
				var pb := node as ProjectileBase
				if pb.sim_slot >= 0 and pb._live:
					_bs.append(pb.sim_slot)
					_bs_nodes.append(pb)
					if not pb.hits_this_frame.is_empty():
						pb.hits_this_frame.clear()
					if pb._boomerang and not pb._boom_icd.is_empty():
						_boom_icd_sweep(pb, p_gd)
					_bp.append(pb.global_position)
					_bv.append(pb.velocity)
					_bt.append(pb.team)
			j -= 1
	append_arm.call(_slow_buf)
	append_arm.call(_fast_buf)
	append_arm.call(_pfast_buf)
	if _bs.is_empty():
		return
	_core.push_states(_bs, _bp, _bv, _bt)    # 冲刷期外写回推（反弹盾折返/回旋轻弹开）
	_drive_batch_timed(p_gd, p_player)


func _drive_batch_timed(p_gd: float, p_player: Node2D) -> void:
	# R301 B-T11：批驱臂的收集段（核内查询+窄相+命中对入账）与逐弹路径同记 &"hit_collect" 桶。
	# 只在网格命中帧计时——逐弹路径也只在收集帧进桶，否则位移等非收集耗时会记进 命µs
	var timed: bool = GameLoop.prof_buckets_frame and GameLoop.grid_hit_frame
	if timed:
		DebugStats.bucket_begin(&"hit_collect")
	var out: Dictionary = _core.drive_batch(_bs, p_gd)
	_consume_batch(out, p_gd, GameLoop.grid_hit_frame, p_player)
	if timed:
		DebugStats.bucket_end(&"hit_collect")


func _drive_one(p_node: Node2D, p_arm: int, p_gd: float, p_player: Node2D,
		p_player_r: float, p_collect: bool) -> void:
	if not is_instance_valid(p_node):
		return
	var pb := p_node as ProjectileBase
	var slot := pb.sim_slot
	if slot < 0:
		match p_arm:                            # GDScript 原臂整段（关态逐字路径）
			ARM_EFAST:
				pb._tick_fast(p_gd, p_player, p_player_r)
			ARM_PFAST:
				pb._tick_fast_player(p_gd)
			_:
				pb.tick(p_gd)
		return
	if ProjectileBase.shortcircuit_tick:        # R271 S4 台架短路（三臂同位同计数）
		pb.tick_skip_count += 1
		return
	if not pb._live:
		return
	if not pb.hits_this_frame.is_empty():
		pb.hits_this_frame.clear()               # E-03 帧聚合清零（team0 慢/pfast 同位；team1 恒空直过）
	if pb._boomerang and not pb._boom_icd.is_empty():
		_boom_icd_sweep(pb, p_gd)               # R78 内冷清扫（步前——GDScript tick 头同位）
	# 冲刷期外写回推（反弹盾折返 team/velocity、回旋命中轻弹开 velocity——下步以真值续算）
	_core.push_state(slot, pb.global_position, pb.velocity, pb.team)
	var out: Dictionary = _core.drive_slot(slot, p_gd)
	_consume(pb, slot, out, p_gd, p_collect, p_player)


func _boom_icd_sweep(p_pb: ProjectileBase, p_gd: float) -> void:
	# projectile_base.tick 内冷清扫段逐字（成员缓冲复用零分配——R225 同款）
	var sweep := p_pb._boom_icd_sweep
	sweep.clear()
	for uid in p_pb._boom_icd:
		var icd_left: float = float(p_pb._boom_icd[uid]) - p_gd
		if icd_left <= 0.0:
			sweep.append(uid)
		else:
			p_pb._boom_icd[uid] = icd_left
	for uid in sweep:
		p_pb._boom_icd.erase(uid)


func _replay_event(p_pb: ProjectileBase, p_code: int, p_aux: int,
		p_epos: Vector2, p_evel: Vector2, p_player: Node2D) -> bool:
	# 事件重放体（单弹臂/批驱臂共体）；返回 true=事件时刻位暂驻（翻相点分裂锚——
	# 步末终值回写由调用方还原）。回收/落地类终止事件 evpos==终值不还原（归还清零态
	# 不污染）。
	match p_code:
		EV_BOUNCE:
			# 核内已做反射/钳位/计数/回廊镜像——重放派发+音副作用（源序：计数后；
			# 终位==事件位——bounce 为末段运动，上方回写即终值）
			p_pb._vis_variant = -1
			p_pb._dispatch_event(GameConst.TraitEvent.ON_BOUNCE)
			if p_pb.team == 0:
				EventBus.emit_bullet_bounced(p_pb.global_position)
		EV_BOOM_EXPIRE_FIRE:
			p_pb.global_position = p_epos             # 甩满/地板翻相点（步中位——分裂落点）
			p_pb.velocity = p_evel
			p_pb._boom_fire_expire()
			return true
		EV_AXE_LAND:
			p_pb.global_position = p_epos             # 抵达/寿命兜底位（步前位）
			p_pb.velocity = p_evel
			p_pb._axe_land()
		EV_CONTACT_EFAST:
			if p_player != null and is_instance_valid(p_player):
				if p_player is Player:
					(p_player as Player).take_contact_damage(p_pb._panel_base_atk)
				elif p_player.has_method(&"take_contact_damage"):
					p_player.call(&"take_contact_damage",
						float(p_pb.panel_snapshot.get("base_atk", 0.0)))
			p_pb._recycle(GameConst.RecycleReason.PIERCE_DEPLETED)
		EV_RETARGET:
			var hp := p_pb as HomingProjectile          # 节点绑定镜像（uid 真源在核）
			if hp != null and p_aux >= 0 and p_aux < _mirror.size():
				hp._target = _mirror[p_aux]
		EV_RECYCLE:
			p_pb.global_position = p_epos             # 回收时刻位（homing 空爆/分裂锚）
			p_pb.velocity = p_evel
			p_pb._recycle(p_aux)
	return false


func _visual_replay(p_pb: ProjectileBase, p_gd: float) -> void:
	# 视觉族（efast 臂 GDScript 本无视觉面——调用方跳过；其余族 tick 尾同位重放）。
	# _vis_invariant 早退守卫前置（_sync_visual 首行同款——省方法调用面）
	if p_pb._vis_invariant and p_pb._vis_variant >= 0:
		return
	p_pb._sync_visual()
	if p_pb.element == GameConst.Element.LTG and p_pb._sprite != null:
		p_pb._sprite.rotation += p_gd * 10.0
	if p_pb._boomerang and p_pb._sprite != null:
		p_pb._sprite.rotation += p_gd * 16.0
		if p_pb._trail_redraw_due(p_gd):
			p_pb.queue_redraw()
			p_pb._trail_layer_report()
	elif p_pb._flight_sword:
		if p_pb._trail_redraw_due(p_gd):
			p_pb.queue_redraw()
			p_pb._trail_layer_report()


func _consume(p_pb: ProjectileBase, p_slot: int, p_out: Dictionary, p_gd: float,
		p_collect: bool, p_player: Node2D) -> void:
	# 单弹臂消费（混合回落路径）：终态回写→事件重放→视觉→命中面
	p_pb.global_position = p_out["pos"]
	p_pb.velocity = p_out["vel"]
	p_pb._swept_prev = p_out["swept"]
	var dirty: int = p_out["dirty"]
	if dirty & DIRTY_TRAVELED:
		p_pb._traveled = p_out["d_traveled"]
	if dirty & DIRTY_COUNTERS:
		p_pb.bounces_left = p_out["i_b_left"]
		p_pb._bounces_done = p_out["i_b_done"]
	if dirty & DIRTY_BOOM:
		p_pb._boom_phase = p_out["i_boom_phase"]
		p_pb._boom_return_speed = p_out["d_boom_rs"]
	if dirty & DIRTY_CONV:
		p_pb._conv_gap = p_out["d_conv_gap"]
		p_pb._conv_done = p_out["d_conv_done"]
	if dirty & DIRTY_HOMING:
		var hp := p_pb as HomingProjectile
		if hp != null:
			hp._arm_left = p_out["d_arm"]
			hp._retarget_left = p_out["d_rtl"]
			hp._speed_cur = p_out["d_spd"]
			hp._last_dir = p_out["v_ldir"]
	if dirty & DIRTY_TARGET:
		var hp2 := p_pb as HomingProjectile
		if hp2 != null:
			hp2.target_uid = int(p_out["d_tuid"])
	var ev: PackedInt32Array = p_out["ev"]
	var pos_held := false
	if ev.size() > 0:
		var evx: PackedInt32Array = p_out["evx"]
		var evpos: PackedVector2Array = p_out["evpos"]
		var evvel: PackedVector2Array = p_out["evvel"]
		for i in range(ev.size()):
			if _replay_event(p_pb, ev[i], int(evx[i]), evpos[i], evvel[i], p_player):
				pos_held = true
		if pos_held and p_pb._live:
			p_pb.global_position = p_out["pos"]
			p_pb.velocity = p_out["vel"]
	if not p_pb._fast_path and p_pb._live:
		_visual_replay(p_pb, p_gd)
	# 命中面：收集制=对缓冲（run_serial 落对快照——_flush_hit_pairs 序守卫原样）；
	# 即时制=原 _submit_hit 链逐位（序守卫 `not _live: break` 同款）；team1 慢路径撞玩家
	# 判定留 GDScript 真体（伤害源 panel_snapshot 口径与距离精判逐位保持）
	var pairs: PackedInt32Array = p_out["pairs"]
	if pairs.size() > 0 and p_pb._live:
		if p_collect:
			for k in range(pairs.size()):
				GameLoop.append_hit_pair(p_pb, _mirror[pairs[k]])
		else:
			for k in range(pairs.size()):
				p_pb._submit_hit(_mirror[pairs[k]])
				if not p_pb._live:
					break
	elif not p_pb._fast_path and p_pb.team == 1 and p_pb._live:
		p_pb._check_player_hit()


func _consume_batch(p_out: Dictionary, p_gd: float, p_collect: bool, p_player: Node2D) -> void:
	# 批驱臂消费（生产主路径）：SoA 平行数组一次解包，逐行回写/事件/命中（槽位流
	# cursor 前推——事件段与命中段随行连续，序=批槽序=④ 分区倒序）
	var slots: PackedInt32Array = p_out["slots"]
	var n: int = p_out["n"]
	var dirty_a: PackedInt32Array = p_out["dirty"]
	var pos_a: PackedVector2Array = p_out["pos"]
	var vel_a: PackedVector2Array = p_out["vel"]
	var swept_a: PackedVector2Array = p_out["swept"]
	var trav_a: PackedFloat64Array = p_out["d_traveled"]
	var bl_a: PackedInt32Array = p_out["i_b_left"]
	var bd_a: PackedInt32Array = p_out["i_b_done"]
	var bph_a: PackedInt32Array = p_out["i_boom_phase"]
	var brs_a: PackedFloat64Array = p_out["d_boom_rs"]
	var cg_a: PackedFloat64Array = p_out["d_conv_gap"]
	var cd_a: PackedFloat64Array = p_out["d_conv_done"]
	var arm_a: PackedFloat64Array = p_out["d_arm"]
	var rtl_a: PackedFloat64Array = p_out["d_rtl"]
	var spd_a: PackedFloat64Array = p_out["d_spd"]
	var ldir_a: PackedVector2Array = p_out["v_ldir"]
	var tuid_a: PackedInt64Array = p_out["d_tuid"]
	var ev_a: PackedInt32Array = p_out["ev"]
	var evx_a: PackedInt32Array = p_out["evx"]
	var evs_a: PackedInt32Array = p_out["ev_slot"]
	var evpos_a: PackedVector2Array = p_out["evpos"]
	var evvel_a: PackedVector2Array = p_out["evvel"]
	var ps_a: PackedInt32Array = p_out["pair_slot"]
	var pi_a: PackedInt32Array = p_out["pair_idx"]
	var ev_i := 0
	var ev_n := ev_a.size()
	var pr_i := 0
	var pr_n := pi_a.size()
	for row in range(n):
		var slot: int = slots[row]
		var pb: ProjectileBase = _bs_nodes[row] if row < _bs_nodes.size() else null
		if pb == null or not is_instance_valid(pb):
			while ev_i < ev_n and evs_a[ev_i] == slot:   # 游标保进（防悬挂段错位）
				ev_i += 1
			while pr_i < pr_n and ps_a[pr_i] == slot:
				pr_i += 1
			continue
		var pos := pos_a[row]
		var vel := vel_a[row]
		pb.global_position = pos
		pb.velocity = vel
		pb._swept_prev = swept_a[row]
		var dirty: int = dirty_a[row]
		if dirty & DIRTY_TRAVELED:
			pb._traveled = trav_a[row]
		if dirty & DIRTY_COUNTERS:
			pb.bounces_left = bl_a[row]
			pb._bounces_done = bd_a[row]
		if dirty & DIRTY_BOOM:
			pb._boom_phase = bph_a[row]
			pb._boom_return_speed = brs_a[row]
		if dirty & DIRTY_CONV:
			pb._conv_gap = cg_a[row]
			pb._conv_done = cd_a[row]
		if dirty & DIRTY_HOMING:
			var hp := pb as HomingProjectile
			if hp != null:
				hp._arm_left = arm_a[row]
				hp._retarget_left = rtl_a[row]
				hp._speed_cur = spd_a[row]
				hp._last_dir = ldir_a[row]
		if dirty & DIRTY_TARGET:
			var hp2 := pb as HomingProjectile
			if hp2 != null:
				hp2.target_uid = int(tuid_a[row])
		var pos_held := false
		while ev_i < ev_n and evs_a[ev_i] == slot:
			var code := ev_a[ev_i]
			var aux := evx_a[ev_i]
			var epos := evpos_a[ev_i]
			var evel := evvel_a[ev_i]
			ev_i += 1
			if _replay_event(pb, code, aux, epos, evel, p_player):
				pos_held = true
		if pos_held and pb._live:
			pb.global_position = pos
			pb.velocity = vel
		if not pb._fast_path and pb._live:
			_visual_replay(pb, p_gd)
		# 命中面（序守卫同单弹臂：即时制回收即弃本槽余对）
		if pb._live and pr_i < pr_n and ps_a[pr_i] == slot:
			if p_collect:
				while pr_i < pr_n and ps_a[pr_i] == slot:
					GameLoop.append_hit_pair(pb, _mirror[pi_a[pr_i]])
					pr_i += 1
			else:
				while pr_i < pr_n and ps_a[pr_i] == slot:
					pb._submit_hit(_mirror[pi_a[pr_i]])
					pr_i += 1
					if not pb._live:
						while pr_i < pr_n and ps_a[pr_i] == slot:
							pr_i += 1
						break
		elif not pb._fast_path and pb.team == 1 and pb._live:
			pb._check_player_hit()


# ── 敌镜像（④ 头整帧喂入；序=spawner.active 过滤序=rebuild 插入序——桶内序同源） ───
func _feed_enemy_mirror(p_gl: GameLoop) -> void:
	var grid: SpaceGrid = p_gl.enemy_grid
	_mirror.clear()
	_en_pos.clear()
	_en_hr.clear()
	_en_uid.clear()
	_en_dead.clear()
	for e in p_gl.spawner.active:
		var en := e as Enemy
		if en == null or not is_instance_valid(en):
			continue
		_mirror.append(en)
		_en_pos.append(en.global_position if en.is_inside_tree() else en.position)
		_en_hr.append(en.hitbox_r)
		_en_uid.append(en.uid)
		_en_dead.append(1 if en.dead else 0)
	_core.feed_enemies(_en_pos, _en_hr, _en_uid, _en_dead,
		grid._cols, grid._rows, grid._origin.x, grid._origin.y, grid.max_entity_radius())


func mark_enemy_dead(p_idx: int) -> void:
	# ④ 内敌死亡镜像标记（现网 ④ 期无敌死亡通道——防御口，测试直调）
	if _core != null:
		_core.mark_enemy_dead(p_idx)


# ── 槽登记（spawn 期喂核——面板 5 字段/快路径旗标/形态参数终值；归还注销） ─────────
static func note_spawn(p_pb: ProjectileBase) -> void:
	if not _gate():
		return
	var f := _ensure()
	if f.native_on():
		f._register(p_pb)


static func note_release(p_pb: ProjectileBase) -> void:
	var f := instance
	if f == null:
		return
	if p_pb.sim_slot >= 0:
		f._drop_slot(p_pb, p_pb.sim_slot)


func _drop_slot(p_pb: ProjectileBase, p_slot: int) -> void:
	_slot_proj.erase(p_slot)
	_order.erase(p_pb)                        # 保序删除（与核 slot_order 同款 O(n) 移位语义）
	if _core != null:
		_core.unregister_slot(p_slot)
	if p_pb != null and is_instance_valid(p_pb):
		p_pb.sim_slot = -1


func _register(p_pb: ProjectileBase) -> void:
	# 资格：ON_TICK 派发面留 GDScript（armed 快照或直挂数组通道——R225 数据侧零挂钩，
	# 生产弹恒过；spawn 后注入夹具回落慢臂零丢触发）。pfast 带跳预算者走核慢臂
	# （edge bounce 核内统一=慢路径语义——R235 4a 对拍基准臂）。
	if p_pb._tick_dispatch_armed \
			or (not (p_pb.trait_stack is TraitStack) and not p_pb._traits_cache.is_empty()):
		return
	var motion := MOT_LINEAR
	if p_pb is HomingProjectile:
		motion = MOT_HOMING
	elif p_pb is BallisticProjectile:
		motion = MOT_BALLISTIC
	var flags := 0
	if p_pb._fast_path:
		flags |= FLAG_EFAST
	if p_pb._pfast and p_pb.bounces_left <= 0 and not p_pb._had_bounces:
		flags |= FLAG_PFAST
	if p_pb._boomerang:
		flags |= FLAG_BOOM
	if p_pb._flight_axe:
		flags |= FLAG_AXE
	if p_pb._corridor:
		flags |= FLAG_CORRIDOR
	if p_pb._conv_authored:
		flags |= FLAG_CONV_AUTHORED
	var last_dir := Vector2.UP
	var turn_rate := 0.0
	var speed_max := 0.0
	var h_accel := 0.0
	var arm_left := 0.0
	var speed_cur := 0.0
	var target_uid := 0
	var hp := p_pb as HomingProjectile
	if hp != null:
		last_dir = hp._last_dir
		turn_rate = hp.turn_rate
		speed_max = hp.speed_max
		h_accel = hp.accel
		arm_left = hp._arm_left
		speed_cur = hp._speed_cur
		target_uid = hp.target_uid
	var accel := 0.0
	var bp := p_pb as BallisticProjectile
	if bp != null:
		accel = bp.acceleration
	var slot: int = _core.register_slot(motion, flags, p_pb.team,
		p_pb.global_position, p_pb.velocity, p_pb.lifetime_left,
		p_pb.effective_radius(), p_pb.range_left, accel,
		p_pb.bounces_left, p_pb._had_bounces,
		p_pb._screen.x, p_pb._screen.y, p_pb._panel_base_atk,
		p_pb._boom_origin, p_pb._boom_range,
		p_pb._conv_gap, p_pb._conv_gap0, p_pb._conv_dist, p_pb._conv_done,
		p_pb._target_point,
		last_dir, turn_rate, speed_max, h_accel, arm_left, speed_cur, target_uid)
	if slot < 0:
		return                              # 容量顶——不登记（弹走 GDScript 臂兜底）
	p_pb.sim_slot = slot
	_slot_proj[slot] = p_pb
	_order.append(p_pb)                     # 注册序（保序删除——与核 slot_order 平行同序）


func _prune_slots() -> void:
	# 兜底清扫：正常回收经 note_release 同步摘槽，这里只兜带外失效（在册弹节点被直接
	# free——池拆场/测试直放）。R301 B-T4 起不再每步全扫，每 PRUNE_SWEEP_STEPS 步一次；
	# 「在册却已不活」由 _tick_one_native 扫描时当场摘槽（与原步首清扫同步）。
	_prune_sweep_left -= 1
	if _prune_sweep_left > 0 and batch_oneloop_override != 0:
		return
	_prune_sweep_left = PRUNE_SWEEP_STEPS
	if _slot_proj.is_empty():
		return
	_stale_buf.clear()
	for slot in _slot_proj:
		var pb: Variant = _slot_proj[slot]    # 可能是已释放实例：落进类型化变量会报错，先判释放
		if not is_instance_valid(pb) or not pb._live:
			_stale_buf.append(slot)
	for slot in _stale_buf:
		var raw: Variant = _slot_proj.get(slot)
		_drop_slot(raw if is_instance_valid(raw) else null, int(slot))


func _drain_slots() -> void:
	for slot in _slot_proj.keys():
		var pb: Variant = _slot_proj[slot]
		if is_instance_valid(pb):
			pb.sim_slot = -1
		_core.unregister_slot(int(slot))
	_slot_proj.clear()
	_order.clear()


# ── 插值弹段三口（game_loop _ip_restore/_ip_snapshot/_ip_render_write 弹段换核） ──
# 双臂：成员簿记（_ip_prev/_ip_curr）两臂同跑（关臂等价现状/开臂供测试与等价锚）；
# 开态渲染写走核 ip_render_batch（注册序）；未登记弹（回退臂）沿成员 lerp 不漏覆盖。
static func ip_restore_pool(p_pool: ProjectilePool) -> void:
	var f := instance
	if f == null or not f.native_on():
		for proj in p_pool.active_projectiles():
			if is_instance_valid(proj):
				var pb := proj as ProjectileBase
				if pb != null and pb.is_inside_tree():
					pb.global_position = pb._ip_curr
		return
	f._ip_restore(p_pool)


static func ip_snapshot_pool(p_pool: ProjectilePool) -> void:
	var f := instance
	if f == null or not f.native_on():
		for proj in p_pool.active_projectiles():
			if is_instance_valid(proj):
				var pb := proj as ProjectileBase
				if pb != null and pb.is_inside_tree():
					pb._ip_prev = pb._ip_curr
					pb._ip_curr = pb.global_position
		return
	f._ip_snapshot(p_pool)


static func ip_render_write_pool(p_pool: ProjectilePool, p_alpha: float) -> void:
	var f := instance
	if f == null or not f.native_on():
		for proj in p_pool.active_projectiles():
			if is_instance_valid(proj):
				var pb := proj as ProjectileBase
				if pb != null and pb.is_inside_tree():
					pb.global_position = pb._ip_prev.lerp(pb._ip_curr, p_alpha)
		return
	f._ip_render(p_pool, p_alpha)


func _ip_apply_batch(p_pool: ProjectilePool, p_poss: PackedVector2Array,
		p_n: int) -> void:
	# 注册序按行直配（_order 与核 slot_order 平行同序——零字典查；池归属过滤=本池
	# 或无主夹具弹，另一池调用的同值重写被滤去）
	var n := mini(p_n, _order.size())
	for j in range(n):
		var pb := _order[j]
		if pb != null and is_instance_valid(pb) and pb.is_inside_tree() \
				and (pb.pool == p_pool or pb.pool == null):
			pb.global_position = p_poss[j]


func _ip_restore(p_pool: ProjectilePool) -> void:
	var batch: Dictionary = _core.ip_restore_batch()
	_ip_apply_batch(p_pool, batch["pos"], (batch["slots"] as PackedInt32Array).size())
	for proj in p_pool.active_projectiles():        # 未登记弹直通（回退臂等价锚）
		if is_instance_valid(proj):
			var pb := proj as ProjectileBase
			if pb != null and pb.is_inside_tree() and pb.sim_slot < 0:
				pb.global_position = pb._ip_curr


func _ip_snapshot(p_pool: ProjectilePool) -> void:
	for proj in p_pool.active_projectiles():
		if is_instance_valid(proj):
			var pb := proj as ProjectileBase
			if pb != null and pb.is_inside_tree():
				pb._ip_prev = pb._ip_curr
				pb._ip_curr = pb.global_position
	if _snap_stamp != GameConfig.frame_stamp:        # 双池两调单次步进（核 prev/curr 节奏）
		_snap_stamp = GameConfig.frame_stamp
		_core.ip_snapshot_step()


func _ip_render(p_pool: ProjectilePool, p_alpha: float) -> void:
	var batch: Dictionary = _core.ip_render_batch(p_alpha)
	_ip_apply_batch(p_pool, batch["pos"], (batch["slots"] as PackedInt32Array).size())
	for proj in p_pool.active_projectiles():
		if is_instance_valid(proj):
			var pb := proj as ProjectileBase
			if pb != null and pb.is_inside_tree() and pb.sim_slot < 0:
				pb.global_position = pb._ip_prev.lerp(pb._ip_curr, p_alpha)


# ── 测试/诊断口 ────────────────────────────────────────────────────────────────
func core() -> RefCounted:
	return _core


func slot_count() -> int:
	return _slot_proj.size()


func mirror_nodes() -> Array[Node2D]:
	return _mirror
