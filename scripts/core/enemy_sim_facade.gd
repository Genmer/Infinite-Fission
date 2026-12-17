# scripts/core/enemy_sim_facade.gd
# R299 敌模拟核门面（wave1 实装）：GameLoop ⑤ 敌桥 + 敌段插值三口 + GDScript→核批写口收口。
# 双臂纪律（space_grid.gd R239 先例）：native_on=false（NATIVE_SIM 关/扩展缺失）时全路径
# 零原生调用——GameLoop ⑤ 直走原 GDScript 循环（门面不介入），关侧逐位不变承重墙。
# 开态分工：核步进 CHASE 族全量面（位/计时器全组/击退积分/速度估计差分/dart/自爆引导/
# 接触+sanctuary 径向臂），GDScript 保留表现段（visual/闪白/渐显）与技掷骰（RANGED/
# BLINK/Boss/词缀=混合 tick，本侧只持镜像）+事件重放（volatile_explode 走 en._explode
# 真链——表现/掉落/玩家判定全留 GDScript，R285 死亡冲刷时序跨语言保持）。
class_name EnemySimFacade
extends RefCounted

const STATUS_FUSE_MARK := 1                   # sim_core.h set_status 键（冻结镜像）
const STATUS_EXT_SLOW := 2
const STATUS_MARKS := 3
const STATUS_CANCEL_FUSE := 4
const STATUS_HP_SYNC := 5
const FLAG_FULL_NATIVE := 1
const FLAG_KIND_DART := 2
const FLAG_KIND_VOLATILE := 4

static var instance: EnemySimFacade = null    # GameLoop boot/测试登记（null=无门面→关臂）
static var native_inline_override: int = -1    # R301 B-T3 测试注入口：-1 自动（开）/ 0 关 / 1 开

var _native_on: bool = false
var _core: RefCounted = null                  # FissionSimCore（ClassDB 动态实例化——零编译期依赖）
var _order: Array[Enemy] = []                 # 在册敌（=spawner.active 追加序；与核 order 平行同序）
var _hybrid_n: int = 0                        # 混合槽在册数（0 时 _sync_hybrid 直返）
var _seen_ctr: int = 0                        # active 扫描戳单调计数（diff 零字典）
var _bridge_on: bool = false                  # native_on 帧内缓存（consume 热路径免方法链）
var _has_events: bool = false                 # 本 step 事件/接触空标记（常见帧整段跳过）
var _has_contact: bool = false
var _slot_enemy: Dictionary = {}              # slot -> Enemy
var _last_step: Dictionary = {}               # 核 step 出批（writeback/事件/接触——per-enemy 消费）
var _pending_contact: Dictionary = {}         # slot -> dmg（径向臂命中，tick 消费点位结算）
var _pending_events: Dictionary = {}          # slot -> Array[Dictionary]（volatile_explode 等）
var _teleported_frame: Dictionary = {}        # slot -> true（BLINK 闪现帧——混合槽 sync 不重复推位）
# writeback 类型化数组缓存（step 出批解包一次——consume 热路径零字典查）
var _wb_dirty_a: PackedInt32Array = PackedInt32Array()
var _wb_pos_a: PackedVector2Array = PackedVector2Array()
var _wb_knock_a: PackedVector2Array = PackedVector2Array()
var _wb_esl_a: PackedFloat64Array = PackedFloat64Array()
var _wb_esm_a: PackedFloat64Array = PackedFloat64Array()
var _wb_fml_a: PackedFloat64Array = PackedFloat64Array()
var _wb_gl_a: PackedFloat64Array = PackedFloat64Array()
var _wb_ccl_a: PackedFloat64Array = PackedFloat64Array()
var _wb_dil_a: PackedFloat64Array = PackedFloat64Array()
var _wb_rcd_a: PackedFloat64Array = PackedFloat64Array()
var _wb_fl_a: PackedFloat64Array = PackedFloat64Array()
var _wb_fuse_armed_a: PackedInt32Array = PackedInt32Array()
var _wb_dash_state_a: PackedInt32Array = PackedInt32Array()
var _wb_dl_a: PackedFloat64Array = PackedFloat64Array()
var _wb_dash_dir_a: PackedVector2Array = PackedVector2Array()
var _wb_vest_a: PackedVector2Array = PackedVector2Array()
var _wb_last_a: PackedVector2Array = PackedVector2Array()
var _wb_last_valid_a: PackedInt32Array = PackedInt32Array()
var _sep_slots: PackedInt32Array = PackedInt32Array()       # 分离力位移批缓冲（_separate_one 收集）
var _sep_deltas: PackedVector2Array = PackedVector2Array()


func _init() -> void:
	_native_on = FissionSim.NATIVE_SIM and FissionSim.native_available()
	if _native_on:
		_core = ClassDB.instantiate("FissionSimCore")
		if _core == null:
			_native_on = false


func native_on() -> bool:
	return _native_on and _core != null


static func has_facade() -> bool:
	return instance != null and instance.native_on()


static func _inline_on() -> bool:
	# 全量原生槽就地消费：-1 自动=开 / 0 关 / 1 开（无档位条件——桌面同开）
	return native_inline_override != 0


# ── ⑤ 敌桥（GameLoop PLAYING 帧消费；关态由 GameLoop 直走原循环不进本口） ─────────
func tick_playing(p_gl: GameLoop, p_gd: float) -> void:
	# 单遍合并：active 扫描（diff 登记+扫描戳）+ 全量槽 sf 收集（零字典——戳判离场）
	_seen_ctr += 1
	var ctr := _seen_ctr
	var actives: Array = p_gl.spawner.active
	var full_slots := PackedInt32Array()
	var sfs := PackedFloat64Array()
	for e in actives:
		var en := e as Enemy
		if en == null or not is_instance_valid(en):
			continue
		en.sim_seen = ctr
		if en.sim_slot < 0:
			_register(en)
			if en.sim_slot < 0:
				continue                      # 核容量顶兜底（敌走 GDScript 臂）
		if en.dead:
			_core.set_status(en.sim_slot, STATUS_HP_SYNC, {"hp": en.hp, "dead": 1})
		elif en.sim_full:
			full_slots.append(en.sim_slot)
			sfs.append(en.elemental.get_speed_factor() if en.elemental != null else 1.0)
	_prune_order(ctr)
	var player: Node2D = p_gl.player
	var pv := player != null and is_instance_valid(player) and player.is_inside_tree()
	var sanct := 0.0
	if pv and player is Player:
		sanct = float((player as Player).melee_sanctuary_r)
	var world := Vector2(720.0, 1280.0)
	if GameConfig.balance != null:
		world = Vector2(GameConfig.balance.res_logic)
	var boost := PerfGovernor.boost_mode()      # 步内常量（写口都在设置回调）——内联支下传
	_core.feed_frame_context(full_slots, sfs, sanct, Enemy.CONTACT_RADIAL,
		boost, pv, world)
	var out: Dictionary = _core.step(p_gl.frame_stamp, p_gd,
		player.global_position if pv else Vector2.ZERO, Vector2.ZERO,
		float(player.hitbox_radius) if pv else 0.0)
	_cache_step_output(out)
	# ⑤ 反向循环（与 GDScript 原循环同构——全量槽 tick 双臂走核消费支，混合槽走原 tick）
	# R301 B-T3：全量原生槽不进 Enemy.tick——表现段/闪白渐显/核出批消费就地做
	# （逐项次序同 tick 核消费支）；玩家引用整段解析一次（原每敌一次 _player()）
	var inline := has_facade() and _inline_on()
	var stride := Enemy._vis_stride()
	# 步内常量循环前每步算一次下传 _present_fast（fullload_dim() 调用次数变化只影响翻转计数与锁存翻转时刻）
	var fast := Enemy.present_fast_on()
	var fl_dim := Enemy.fullload_dim()
	var sfx_q := Enemy._state_fx_q()
	var dec := 1 if (fl_dim or boost) else 0
	var pnode: Node2D = null
	var pnode_ok := false
	var pnode_pos := Vector2.ZERO
	var pplayer: Node2D = null             # 行消费用的玩家引用（与原 _consume_row 实参同值）
	var bridge := _bridge_on               # 行消费内联用的步内常量（循环内无人写）
	var has_events := _has_events
	var has_contact := _has_contact
	var radial := Enemy.CONTACT_RADIAL
	var eidx := actives.size() - 1
	while eidx >= 0:
		var enemy := actives[eidx] as Enemy
		if is_instance_valid(enemy):
			if inline and enemy.sim_full and not enemy.dead:
				if pnode == null:
					pnode = enemy._player()
					pnode_ok = pnode != null and is_instance_valid(pnode)
					pnode_pos = pnode.global_position if pnode_ok else Vector2.ZERO
					pplayer = pnode if pnode_ok else null
				if stride <= 1:
					enemy._vis_accum = 0.0
					enemy._vis_n += 1
					if fast:
						enemy._present_fast(p_gd, 1 if boost else 0, dec, pnode_ok, pnode_pos, fl_dim, sfx_q)
					else:
						enemy._tick_visual(p_gd, 1 if boost else 0)
						enemy._tick_fade_flash(p_gd)
				else:
					enemy._tick_presentation(p_gd)
					enemy._tick_fade_flash(p_gd)
				var slot := enemy.sim_slot          # 行消费内联（与 _consume_row 函数体同构）
				if slot >= 0 and bridge:
					var i := enemy.sim_row
					if i >= 0:
						var dirty := _wb_dirty_a[i]
						enemy.global_position = _wb_pos_a[i]
						if dirty & 2:
							enemy.knock_vel = _wb_knock_a[i]
						if dirty & 4:
							enemy._sim_wb_guard = true
							enemy.ext_slow_left = _wb_esl_a[i]
							enemy.ext_slow_mult = _wb_esm_a[i]
							enemy._sim_wb_guard = false
						if dirty & 8:
							enemy.fuse_mark_left = _wb_fml_a[i]
						if dirty & 16:
							enemy.fuse_detonate_guard_left = _wb_gl_a[i]
							enemy.charge_gain_cd_left = _wb_ccl_a[i]
							enemy.detonate_icd_left = _wb_dil_a[i]
						if dirty & 32:
							enemy._reflect_cd = _wb_rcd_a[i]
						if dirty & 64:
							var armed := _wb_fuse_armed_a[i] != 0
							var fuse_left := _wb_fl_a[i]
							if armed:
								if not enemy._fuse_armed:
									enemy._fuse_armed = true
									enemy._fuse_ring.visible = true
									enemy._fuse_ring.progress = 0.0
								enemy._fuse_left = fuse_left
								enemy._fuse_ring.progress = 1.0 - clampf(fuse_left / enemy.VOLATILE_FUSE_TIME, 0.0, 1.0)
								enemy._fuse_ring.queue_redraw()
							elif enemy._fuse_armed:
								enemy._fuse_armed = false
								enemy._fuse_left = fuse_left
								enemy._fuse_ring.visible = false
						if dirty & 128:
							enemy._dash_state = _wb_dash_state_a[i]
							enemy._dash_left = _wb_dl_a[i]
							enemy._dash_dir = _wb_dash_dir_a[i]
						if dirty & 256:
							enemy._player_vel_est = _wb_vest_a[i]
							enemy._last_player_pos = _wb_last_a[i] if _wb_last_valid_a[i] != 0 else Vector2.INF
					if has_events:
						for ev in _pending_events.get(slot, []):
							if String(ev.get("type", "")) == "volatile_explode" and not enemy.dead:
								enemy._explode(pplayer)
					if radial:
						if has_contact and _pending_contact.has(slot) and pplayer != null and pplayer is Player:
							(pplayer as Player).take_contact_damage(_pending_contact[slot] * enemy._affix_dmg_mult)
					else:
						if enemy._hit_area != null and enemy._contact_player != null \
						and is_instance_valid(enemy._contact_player):
							var sanctuary := false
							if pplayer != null and pplayer is Player \
							and enemy.behavior == GameConst.EnemyBehavior.CHASE \
							and not enemy.is_boss() and (enemy.tags & GameConst.TAG_ELITE) == 0:
								var sanctuary_r: float = (pplayer as Player).melee_sanctuary_r * 0.6
								if sanctuary_r > 0.0:
									sanctuary = enemy.global_position.distance_squared_to(pplayer.global_position) <= sanctuary_r * sanctuary_r
							if sanctuary:
								DebugStats.count(&"melee_enemy_suppressed")
							else:
								enemy._contact_player.take_contact_damage(enemy.contact_dmg * enemy._affix_dmg_mult)
			else:
				enemy.tick(p_gd)
		eidx -= 1
	_sync_hybrid()


# ── 槽登记（桥内 spawner.active 表 diff；追加序=active 序） ──────────────────────
func _sync_slots(p_gl: GameLoop) -> void:
	# 兼容口（tick_playing 已内联合并扫描；保留供测试直调）
	_seen_ctr += 1
	var ctr := _seen_ctr
	var actives: Array = p_gl.spawner.active
	for e in actives:
		var en := e as Enemy
		if en == null or not is_instance_valid(en):
			continue
		en.sim_seen = ctr
		if en.sim_slot < 0:
			_register(en)
	_prune_order(ctr)


func _register(p_en: Enemy) -> void:
	var chase := p_en.behavior == GameConst.EnemyBehavior.CHASE
	var full := chase and not p_en.is_boss() \
		and (p_en.tags & (GameConst.TAG_BOSS | GameConst.TAG_FINAL_BOSS)) == 0 \
		and not p_en.is_elite() and p_en.elite_affixes.is_empty()
	var flags := 0
	if full:
		flags |= FLAG_FULL_NATIVE
		if p_en._kind == &"dart" or p_en._kind == &"woodbird" or p_en._kind == &"bogleaper":
			flags |= FLAG_KIND_DART
		if p_en.is_volatile():
			flags |= FLAG_KIND_VOLATILE
	var slot: int = _core.register_slot(p_en.behavior, flags, p_en.global_position,
		p_en.speed, p_en.hitbox_r, p_en.hp, p_en.contact_dmg)
	if slot < 0:
		return                              # 核容量顶——不登记（敌走 GDScript 臂兜底）
	p_en.sim_slot = slot
	p_en.sim_full = full
	if not full:
		_hybrid_n += 1
	_order.append(p_en)
	_slot_enemy[slot] = p_en


func _unregister(p_en: Enemy) -> void:
	if p_en.sim_slot >= 0 and _core != null:
		_forget_slot(p_en.sim_slot)
		if not p_en.sim_full:
			_hybrid_n -= 1
		p_en.sim_slot = -1
	p_en.sim_full = false
	p_en.sim_row = -1
	_order.erase(p_en)


func _forget_slot(p_slot: int) -> void:
	if _core != null:
		_core.unregister_slot(p_slot)
	_slot_enemy.erase(p_slot)
	_pending_contact.erase(p_slot)
	_pending_events.erase(p_slot)
	_teleported_frame.erase(p_slot)


func _prune_order(p_ctr: int) -> void:
	# 在册表 diff（戳判离场）。已释放的实例读不了字段：先摘出 _order，再注销 _slot_enemy 里已释放值
	# 对应的槽——槽留着核里就是幽灵槽，_order 与核行号的平行序也会错位
	var freed := false
	var j := _order.size() - 1
	while j >= 0:
		var en: Variant = _order[j]
		if not is_instance_valid(en):
			_order.remove_at(j)
			freed = true
		elif en.sim_seen != p_ctr:
			_unregister(en)
		j -= 1
	if not freed:
		return
	for slot in _slot_enemy.keys():
		if not is_instance_valid(_slot_enemy[slot]):
			_forget_slot(int(slot))
	_hybrid_n = 0                           # 释放的实例读不到 sim_full，按现存表重数
	for e in _order:
		if not e.sim_full:
			_hybrid_n += 1


# 池归还即注销口（enemy._reset_state 调用——slot 生命周期收口，不等下一帧 active diff）
static func release_slot(p_en: Enemy) -> void:
	var f := instance
	if f == null:
		return
	f._unregister(p_en)


func _cache_step_output(p_out: Dictionary) -> void:
	_last_step = p_out
	_bridge_on = native_on()
	_pending_contact.clear()
	_pending_events.clear()
	_has_events = false
	_has_contact = false
	var wb: Dictionary = p_out.get("writeback", {})
	var slots: PackedInt32Array = wb.get("slots", PackedInt32Array())
	for i in range(slots.size()):
		var s: int = slots[i]
		var en: Enemy = _slot_enemy.get(s, null)
		if en != null:
			en.sim_row = i
	# 类型化数组解包缓存（consume 热路径按行直读零字典查）
	_wb_dirty_a = wb.get("dirty", PackedInt32Array())
	_wb_pos_a = wb.get("pos", PackedVector2Array())
	_wb_knock_a = wb.get("knock_vel", PackedVector2Array())
	_wb_esl_a = wb.get("ext_slow_left", PackedFloat64Array())
	_wb_esm_a = wb.get("ext_slow_mult", PackedFloat64Array())
	_wb_fml_a = wb.get("fuse_mark_left", PackedFloat64Array())
	_wb_gl_a = wb.get("guard_left", PackedFloat64Array())
	_wb_ccl_a = wb.get("charge_cd_left", PackedFloat64Array())
	_wb_dil_a = wb.get("detonate_icd_left", PackedFloat64Array())
	_wb_rcd_a = wb.get("reflect_cd", PackedFloat64Array())
	_wb_fl_a = wb.get("fuse_left", PackedFloat64Array())
	_wb_fuse_armed_a = wb.get("fuse_armed", PackedInt32Array())
	_wb_dash_state_a = wb.get("dash_state", PackedInt32Array())
	_wb_dl_a = wb.get("dash_left", PackedFloat64Array())
	_wb_dash_dir_a = wb.get("dash_dir", PackedVector2Array())
	_wb_vest_a = wb.get("vel_est", PackedVector2Array())
	_wb_last_a = wb.get("last_player_pos", PackedVector2Array())
	_wb_last_valid_a = wb.get("last_valid", PackedInt32Array())
	var cslots: PackedInt32Array = p_out.get("contact_slots", PackedInt32Array())
	var cdmg: PackedFloat64Array = p_out.get("contact_dmg", PackedFloat64Array())
	for i in range(cslots.size()):
		_pending_contact[cslots[i]] = float(cdmg[i])
	_has_contact = not cslots.is_empty()
	var evs: Array = p_out.get("enemy_events", [])
	for ev in evs:
		var s: int = int(ev.get("slot", -1))
		if not _pending_events.has(s):
			_pending_events[s] = []
		(_pending_events[s] as Array).append(ev)
	_has_events = not evs.is_empty()


func _sync_hybrid() -> void:
	# 混合槽步后同步（位/血镜像；teleport 只写 rcurr——混合槽渲染插值走成员簿记，不读核锚）
	if _hybrid_n <= 0:
		return
	for e in _order:
		if not is_instance_valid(e) or e.sim_full:
			continue
		var slot: int = e.sim_slot
		if slot < 0:
			continue
		if e.dead:
			_core.set_status(slot, STATUS_HP_SYNC, {"hp": e.hp, "dead": 1})
			continue
		_core.set_status(slot, STATUS_HP_SYNC, {"hp": e.hp})
		if not _teleported_frame.has(slot):
			_core.teleport(slot, e.global_position)
	_teleported_frame.clear()


# ── 核出批消费（enemy.tick 全量槽支调用——写位/计时批 + 事件/接触按敌结算） ───────
func consume_step_output(p_en: Enemy, p_player: Node2D) -> void:
	_consume_row(p_en, p_player)


func _consume_row(p_en: Enemy, p_player: Node2D) -> void:
	# 脏位协议（sim_core.cpp _wb_active 同源冻结）：未置位组跳过——典型敌帧只有 pos 一写。
	var slot := p_en.sim_slot
	if slot < 0 or not _bridge_on:
		return
	var i := p_en.sim_row
	if i >= 0:
		var dirty := _wb_dirty_a[i]
		p_en.global_position = _wb_pos_a[i]
		if dirty & 2:
			p_en.knock_vel = _wb_knock_a[i]
		if dirty & 4:
			p_en._sim_wb_guard = true
			p_en.ext_slow_left = _wb_esl_a[i]
			p_en.ext_slow_mult = _wb_esm_a[i]
			p_en._sim_wb_guard = false
		if dirty & 8:
			p_en.fuse_mark_left = _wb_fml_a[i]
		if dirty & 16:
			p_en.fuse_detonate_guard_left = _wb_gl_a[i]
			p_en.charge_gain_cd_left = _wb_ccl_a[i]
			p_en.detonate_icd_left = _wb_dil_a[i]
		if dirty & 32:
			p_en._reflect_cd = _wb_rcd_a[i]
		if dirty & 64:
			var armed := _wb_fuse_armed_a[i] != 0
			var fuse_left := _wb_fl_a[i]
			if armed:
				if not p_en._fuse_armed:
					p_en._fuse_armed = true
					p_en._fuse_ring.visible = true
					p_en._fuse_ring.progress = 0.0
				p_en._fuse_left = fuse_left
				p_en._fuse_ring.progress = 1.0 - clampf(fuse_left / p_en.VOLATILE_FUSE_TIME, 0.0, 1.0)
				p_en._fuse_ring.queue_redraw()
			elif p_en._fuse_armed:
				p_en._fuse_armed = false
				p_en._fuse_left = fuse_left
				p_en._fuse_ring.visible = false
		if dirty & 128:
			p_en._dash_state = _wb_dash_state_a[i]
			p_en._dash_left = _wb_dl_a[i]
			p_en._dash_dir = _wb_dash_dir_a[i]
		if dirty & 256:
			p_en._player_vel_est = _wb_vest_a[i]
			p_en._last_player_pos = _wb_last_a[i] if _wb_last_valid_a[i] != 0 else Vector2.INF
	# 事件重放（volatile_explode——en._explode 真链：hp=0/_on_died/爆炸环/躲爆授盾全留 GDScript）
	if _has_events:
		for ev in _pending_events.get(slot, []):
			if String(ev.get("type", "")) == "volatile_explode" and not p_en.dead:
				p_en._explode(p_player)
	# 接触（径向臂=核批按槽结算；信号臂=原通道逐字——_contact_player 旗+sanctuary 判定）
	if Enemy.CONTACT_RADIAL:
		if _has_contact and _pending_contact.has(slot) and p_player != null and p_player is Player:
			(p_player as Player).take_contact_damage(_pending_contact[slot] * p_en._affix_dmg_mult)
	else:
		if p_en._hit_area == null or p_en._contact_player == null \
				or not is_instance_valid(p_en._contact_player):
			return                          # 接触旗不满足：豁免圈全读算完即丢，先走
		var sanctuary := false
		if p_player != null and p_player is Player \
				and p_en.behavior == GameConst.EnemyBehavior.CHASE \
				and not p_en.is_boss() and (p_en.tags & GameConst.TAG_ELITE) == 0:
			var sanctuary_r: float = (p_player as Player).melee_sanctuary_r * 0.6
			if sanctuary_r > 0.0:
				sanctuary = p_en.global_position.distance_squared_to(p_player.global_position) <= sanctuary_r * sanctuary_r
		if sanctuary:
			DebugStats.count(&"melee_enemy_suppressed")
		else:
			p_en._contact_player.take_contact_damage(p_en.contact_dmg * p_en._affix_dmg_mult)


# ── GDScript→核批写口收口（enemy.gd setter 转发；事件级频率） ────────────────────
static func report_damage(p_en: Enemy, p_amount: float) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0 or p_en._sim_wb_guard:
		return
	f._core.apply_damage(p_en.sim_slot, p_amount)


static func report_knockback(p_en: Enemy, p_vel_delta: Vector2) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0:
		return
	f._core.apply_knockback(p_en.sim_slot, p_vel_delta)


static func report_ext_slow(p_en: Enemy) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0 or p_en._sim_wb_guard:
		return
	f._core.set_status(p_en.sim_slot, STATUS_EXT_SLOW,
		{"mult": p_en.ext_slow_mult, "left": p_en.ext_slow_left})


static func report_fuse_mark(p_en: Enemy, p_duration: float, p_amp: float) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0:
		return
	f._core.set_status(p_en.sim_slot, STATUS_FUSE_MARK, {"duration": p_duration, "amp": p_amp})


static func report_cancel_fuse(p_en: Enemy) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0:
		return
	f._core.set_status(p_en.sim_slot, STATUS_CANCEL_FUSE, {})


static func report_teleport(p_en: Enemy) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0:
		return
	f._core.teleport(p_en.sim_slot, p_en.global_position)
	f._teleported_frame[p_en.sim_slot] = true


# 分离力位移镜像（game_loop._separate_one 写位点批收集→片尾冲刷）
static func note_displacement(p_en: Enemy, p_delta: Vector2) -> void:
	var f := instance
	if f == null or not f.native_on() or p_en.sim_slot < 0:
		return
	f._sep_slots.append(p_en.sim_slot)
	f._sep_deltas.append(p_delta)


static func flush_displacement() -> void:
	var f := instance
	if f == null:
		return
	if f.native_on() and not f._sep_slots.is_empty():
		f._core.apply_displacement(f._sep_slots, f._sep_deltas)
	f._sep_slots.clear()
	f._sep_deltas.clear()


# ── 敌段插值三口（game_loop _ip_restore/_ip_snapshot/_ip_render_write 敌段实装） ──
# 双臂：成员簿记（_ip_prev/_ip_curr）两臂同跑（关臂等价现状/开臂供测试与等价锚）；
# 渲染写开态走核 render_write_enemies（render 缓冲帧末快照节奏由核维护——与成员值同源）。
static func ip_restore_enemies(p_spawner: Node) -> void:
	if p_spawner == null:
		return
	for e in p_spawner.active:
		if is_instance_valid(e):
			var en := e as Enemy
			if en != null and en.is_inside_tree():
				en.global_position = en._ip_curr


static func ip_snapshot_enemies(p_spawner: Node) -> void:
	if p_spawner == null:
		return
	for e in p_spawner.active:
		if is_instance_valid(e):
			var en := e as Enemy
			if en != null and en.is_inside_tree():
				en._ip_prev = en._ip_curr
				en._ip_curr = en.global_position


static func ip_render_write_enemies(p_spawner: Node, p_alpha: float) -> void:
	var f := instance
	if f != null and f._native_on and f._core != null and not f._order.is_empty():
		var poss: PackedVector2Array = f._core.render_write_enemies(p_alpha)
		var n := mini(f._order.size(), poss.size())
		for j in range(n):
			var en := f._order[j]
			if is_instance_valid(en) and en.is_inside_tree() and en.sim_full:
				en.global_position = poss[j]
		# 未登记与混合槽敌沿成员插值——混合槽核 rprev 不随 teleport 前进（锚会冻结
		# 在出生位），成员 _ip_prev/_ip_curr 两臂同跑才是正确渲染源
		if p_spawner != null:
			for e in p_spawner.active:
				var en := e as Enemy
				if en != null and is_instance_valid(en) and en.is_inside_tree() \
						and (en.sim_slot < 0 or not en.sim_full):
					en.global_position = en._ip_prev.lerp(en._ip_curr, p_alpha)
		return
	if p_spawner == null:
		return
	for e in p_spawner.active:
		if is_instance_valid(e):
			var en := e as Enemy
			if en != null and en.is_inside_tree():
				en.global_position = en._ip_prev.lerp(en._ip_curr, p_alpha)


# ── 测试/诊断口 ────────────────────────────────────────────────────────────────
func deaths_last_step() -> PackedInt32Array:
	return _last_step.get("enemy_deaths", PackedInt32Array())


func contact_suppressed_last_step() -> int:
	return int(_last_step.get("contact_suppressed", 0))


func core() -> RefCounted:
	return _core
