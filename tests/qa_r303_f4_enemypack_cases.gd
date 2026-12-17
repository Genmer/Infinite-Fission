# tests/qa_r303_f4_enemypack_cases.gd
# R303 F4 用例体：敌段二遍减负包——受击闪白带门早退（flash_band_gate）/ 行消费内联（native_inline_override）/
# 元素状态签名下传 + 染色融合门（tint_fused_gate）/ 删 _wb_index。
# 方法：每个开关的开 / 关两臂从同一初始局面出发（固定 uid 序 + 每步推进前重置全局 RNG）；开关是 static，
# 两臂分两次跑，每步之后对全部敌人逐项快照、var_to_bytes 全等比较（浮点不设容差）。另跑整局对拍。
# 台架：main.tscn 落地 → 全树冻结引擎回调 → ①② 表现层手动推进 / ③ 门面直调；④ 直调 _gl._physics_process 固定步。
# 台架确定性：敌池空闲栈每臂整体借出（本臂只用新取的池对象——_flash_tex_last / _vis_n 等不随 _reset_state
# 清零的残留进不了本臂）；整局臂每臂走 _reset_run_state 同一重置点，并钉死墙钟与熵种子源（结算队列时间闸、
# SfxBank、relic_handler / card_generator / enemy_spawner 三个局部 rng、贴图烘焙线程）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const ENEMY_SOURCE := "res://scripts/entities/enemy/enemy.gd"
const FACADE_SOURCE := "res://scripts/core/enemy_sim_facade.gd"
const DT := 1.0 / 60.0
const RNG_INIT := 3040100                 # 建敌前重置（错相随机）
const RNG_STEP := 3040200                 # 每步推进前重置
const RNG_WHOLE := 3044001                # 整局臂开局重置一次（步内不再重置——消耗量差异由每步 randf 探针暴露）
const RNG_ENTROPY := 3044002              # relic_handler.rng / card_generator.rng / enemy_spawner.rng 构造期带熵种子，逐个钉死
const POOL_CAP_QA := 1024                 # 敌池容量临时抬高：空闲栈借出后本臂对象走容量内懒增长
const POOL_META_FREE := &"_object_pool_in_free_list"
const POS_OUT := Vector2(-400.0, -400.0)
const CENTER := Vector2(360.0, 640.0)
const S1_STEPS := 120
const S2_STEPS := 300
const S3_STEPS := 240
const S4_STEPS := 600
const S4_N := 20
const N_S1 := 9
const N_S2 := 7
const N_S3 := 6
const N_S4 := 6
const N_S5 := 10

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _completed: bool = false
var _gl: GameLoop = null
var _saved: Dictionary = {}
var _tallies: Array = []                  # [段名, 应有断言数, 实际断言数]
var _live: Array[Enemy] = []              # 敌池取出的在册敌
var _held: Array[Node] = []               # 借出的敌池空闲对象（每臂开头借出、结尾归还）
var _tex_tok: Dictionary = {}             # 贴图引用 -> 序号（快照里替代对象引用；TextureFactory 缓存在进程内稳定）
var _v: Array = []                        # 快照值
var _cov: Dictionary = {}                 # 覆盖计数（每段清零重记）


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_save_statics()
	await _boot()
	if _gl != null:
		var epool := _gl.pools[&"enemy"] as EnemyPool
		_saved["enemy_cap"] = epool._capacity
		epool._capacity = POOL_CAP_QA
	_sec("① 受击闪白带门早退：flash_band_gate 开 / 关两臂逐步对拍", N_S1, _s1_flash)
	_sec("② 元素状态签名下传 + 染色融合门：tint_fused_gate 开 / 关两臂逐步对拍", N_S2, _s2_tint)
	_sec("③ 行消费内联：native_inline_override 两臂门面级逐步对拍", N_S3, _s3_row)
	_sec("④ 整局对拍：全开 / 全开复跑 / 两个门关 / 行消费走原函数（另加一臂预热，不计）", N_S4, _s4_whole)
	_sec("⑤ 源级锚与改动 4（_wb_index 已删、sim_row 写点在位）", N_S5, _s5_src)
	await _cleanup()
	for t in _tallies:
		_check(int(t[2]) == int(t[1]), "%s 段断言数对账（应 %d 实 %d）" % [t[0], t[1], t[2]])
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  失败项 | " + f)
	_completed = true


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func _sec(p_name: String, p_expect: int, p_fn: Callable) -> void:
	print("── %s ──" % p_name)
	var before := _pass + _fail
	_cov = {}
	(p_fn as Callable).call()
	_tallies.append([p_name, p_expect, _pass + _fail - before])


func _check(p_ok: bool, p_name: String, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | " + p_name)
	else:
		_fail += 1
		_failures.append(p_name + ("" if p_detail == "" else " | " + p_detail))
		print("FAIL | " + p_name + ("" if p_detail == "" else " | " + p_detail))


# ══ 台架 ══════════════════════════════════════════════════════════════════

func _save_statics() -> void:
	_saved = {
		"flash_band_gate": Enemy.flash_band_gate,
		"tint_fused_gate": Enemy.tint_fused_gate,
		"present_fast_override": Enemy.present_fast_override,
		"fullload_override": Enemy.fullload_override,
		"visual_write_merge": Enemy.visual_write_merge,
		"sfx_q_passdown": Enemy.sfx_q_passdown,
		"visual_stride_override": Enemy.visual_stride_override,
		"vis_beat_frame": Enemy.vis_beat_frame,
		"_stride_fs": Enemy._stride_fs,
		"FLASH_TEX": Enemy.FLASH_TEX,
		"flash_write_dedupe": Enemy.flash_write_dedupe,
		"flash_same_tex_skip": Enemy.flash_same_tex_skip,
		"BODY_MM": Enemy.BODY_MM,
		"CONTACT_RADIAL": Enemy.CONTACT_RADIAL,
		"_fullload_latched": Enemy._fullload_latched,
		"_fx_quality_cache": Enemy._fx_quality_cache,
		"native_inline_override": EnemySimFacade.native_inline_override,
		"facade": EnemySimFacade.instance,
		"boost_override": PerfGovernor.boost_override,
		"tier_override": PerfGovernor.tier_override,
		"shortcircuit_place": TexBucketHost.shortcircuit_place,
		"grid_hit_override": GameLoop.grid_hit_override,
		"sim30_override": GameLoop.sim30_override,
		"sim30_enabled": GameLoop.SIM_30HZ_ENABLED,
		"uid_counter": GameConst._uid_counter,
		"frame_stamp": GameConfig.frame_stamp,
		"perf_processing": PerfGovernor.is_processing(),
		"debug_processing": DebugStats.is_processing(),
		"time_gate_override": DamagePipeline.time_gate_override,
		"load_tier_override": PerfGovernor.load_tier_override,
		"bake_thread_override": TextureFactory.bake_thread_override,
		"proj_facade": ProjSimFacade.instance,
		"dmg_facade": DamageSimFacade.instance,
		"sfx_players": SfxBank.I._players.duplicate() if SfxBank.I != null else {},
		"wave_first_kill": _gl.wave_director.wave_first_kill_done if _gl != null else false,
	}


func _restore_statics() -> void:
	Enemy.flash_band_gate = bool(_saved["flash_band_gate"])
	Enemy.tint_fused_gate = bool(_saved["tint_fused_gate"])
	Enemy.present_fast_override = int(_saved["present_fast_override"])
	Enemy.fullload_override = int(_saved["fullload_override"])
	Enemy.visual_write_merge = bool(_saved["visual_write_merge"])
	Enemy.sfx_q_passdown = bool(_saved["sfx_q_passdown"])
	Enemy.visual_stride_override = int(_saved["visual_stride_override"])
	Enemy.vis_beat_frame = int(_saved["vis_beat_frame"])
	Enemy._stride_fs = int(_saved["_stride_fs"])
	Enemy.FLASH_TEX = bool(_saved["FLASH_TEX"])
	Enemy.flash_write_dedupe = bool(_saved["flash_write_dedupe"])
	Enemy.flash_same_tex_skip = bool(_saved["flash_same_tex_skip"])
	Enemy.BODY_MM = bool(_saved["BODY_MM"])
	Enemy.CONTACT_RADIAL = bool(_saved["CONTACT_RADIAL"])
	Enemy._fullload_latched = bool(_saved["_fullload_latched"])
	Enemy._fx_quality_cache = int(_saved["_fx_quality_cache"])
	EnemySimFacade.native_inline_override = int(_saved["native_inline_override"])
	EnemySimFacade.instance = _saved["facade"]
	PerfGovernor.boost_override = int(_saved["boost_override"])
	PerfGovernor.tier_override = int(_saved["tier_override"])
	TexBucketHost.shortcircuit_place = bool(_saved["shortcircuit_place"])
	GameLoop.grid_hit_override = int(_saved["grid_hit_override"])
	GameLoop.sim30_override = int(_saved["sim30_override"])
	GameLoop.SIM_30HZ_ENABLED = bool(_saved["sim30_enabled"])
	GameConst._uid_counter = int(_saved["uid_counter"])
	GameConfig.frame_stamp = int(_saved["frame_stamp"])
	PerfGovernor.set_process(bool(_saved["perf_processing"]))
	DebugStats.set_process(bool(_saved["debug_processing"]))
	DamagePipeline.time_gate_override = int(_saved["time_gate_override"])
	PerfGovernor.load_tier_override = int(_saved["load_tier_override"])
	TextureFactory.bake_thread_override = int(_saved["bake_thread_override"])
	ProjSimFacade.instance = _saved["proj_facade"]
	DamageSimFacade.instance = _saved["dmg_facade"]
	if SfxBank.I != null:
		SfxBank.I._players = _saved["sfx_players"]
	if _gl != null:
		_gl.wave_director.wave_first_kill_done = bool(_saved["wave_first_kill"])


func _boot() -> void:
	var main: Node = load(MAIN_SCENE).instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	await tree.process_frame
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	if _gl == null:
		return
	_gl.name = "R303F4GameLoopUnderTest"
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	_freeze_engine_callbacks(_gl)
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.input_enabled = false
	_gl.player.global_position = CENTER
	_saved["advance_blocked"] = _gl.wave_director.advance_blocked
	_gl.wave_director.advance_blocked = true


func _freeze_engine_callbacks(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_engine_callbacks(c)


func _cleanup() -> void:
	if _gl == null:
		_restore_statics()
		return
	_gl.state = GameConst.GameStatus.MENU
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	var epool := _gl.pools[&"enemy"] as EnemyPool
	epool._capacity = int(_saved["enemy_cap"])
	_gl.wave_director.advance_blocked = bool(_saved["advance_blocked"])
	_restore_statics()
	_gl.free()
	_gl = null
	await tree.process_frame


func _release_all_enemies() -> void:
	if _gl == null:
		return
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			_release_enemy(e)
	_gl.spawner.active.clear()
	_live.clear()


# 已被游戏链归还（在空闲栈内）的不再归还——池对重复归还会报错并拒绝
func _release_enemy(p_e: Node) -> void:
	if p_e == null or not is_instance_valid(p_e):
		return
	if bool(p_e.get_meta(POOL_META_FREE, false)):
		return
	_live.erase(p_e)
	(p_e as Enemy).dead = true
	(_gl.pools[&"enemy"] as EnemyPool).release(p_e)


func _pool_hold() -> void:
	# 敌池空闲栈整体借出（走池的公开取 / 还口，计数与标记照常维护）：本臂取到的都是容量内
	# 懒增长的新对象，上一臂留在池对象上的残留进不了本臂
	_held.clear()
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for i in range(pool._free_list.size()):
		_held.append(pool.acquire())


func _pool_unhold() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for n in _held:
		if n != null and is_instance_valid(n):
			pool.release(n)
	_held.clear()


func _release_all_projectiles() -> void:
	for p in [_gl._projectile_pool, _gl._homing_pool]:
		if p == null:
			continue
		for proj in (p as ProjectilePool).active_projectiles().duplicate():
			if is_instance_valid(proj):
				(p as ProjectilePool).release(proj)


func _release_all_shards() -> void:
	for s in _gl.active_shards.duplicate():
		if is_instance_valid(s):
			(_gl.pools[&"xp"] as ObjectPool).release(s)
	_gl.active_shards.clear()


func _fixture_data(p_id: StringName, p_behavior: int = -1, p_speed: float = 0.0,
		p_hp: float = 1000000.0) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.behavior = GameConst.EnemyBehavior.CHASE if p_behavior < 0 else p_behavior
	d.hp_base = p_hp
	d.spd_base = p_speed
	d.dmg_base = 8.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


# 敌池敌（带贴图桶 → 本体镜像真链），登记进 spawner.active
func _spawn_enemy(p_id: StringName, p_pos: Vector2, p_behavior: int = -1, p_tags: int = 0,
		p_speed: float = 0.0, p_hp: float = 1000000.0) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	if e == null:
		return null
	_live.append(e)
	e.bucket_host = pool.bucket_host
	e.spawn(_fixture_data(p_id, p_behavior, p_speed, p_hp), 1, p_tags)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.global_position = p_pos
	e.ip_birth_snap()
	e._sync_visual()
	_gl.spawner.active.append(e)
	return e


# 直接 new 的非池敌（无贴图桶）
func _mk_fresh(p_id: StringName) -> Enemy:
	var e := Enemy.new()
	tree.get_root().add_child(e)
	seed(RNG_INIT)
	e.spawn(_fixture_data(p_id), 1, 0)
	e.global_position = CENTER
	return e


func _hit(p_e: Enemy, p_step: int, p_dmg: float = 1.0) -> void:
	var r := DamageResult.new()
	r.target_uid = p_e.uid
	r.final_value = p_dmg
	r.pos = p_e.global_position + Vector2(12.0, -5.0)
	var was_weak: bool = p_e._flash_tex_on and not p_e._flash_tex_strong and not p_e.dead
	p_e.take_result(r)
	if p_dmg > 0.0:
		_cov_hit("闪白·起闪调用", true)
		if was_weak:
			_cov_hit("闪白·弱档在身再受击（弱→强换档）", true)


# 快路径推进一步（步内常量按 tick_playing 口径每步算一次）
func _step_fast(p_e: Enemy) -> void:
	var fl := Enemy.fullload_dim()
	var q := Enemy._state_fx_q()
	var pn: Node2D = p_e._player()
	var ok := pn != null and is_instance_valid(pn)
	var ppos: Vector2 = pn.global_position if ok else Vector2.ZERO
	p_e._present_fast(DT, 0, 1 if fl else 0, ok, ppos, fl, q)


# ══ 快照 ══════════════════════════════════════════════════════════════════

func _tok(p_t: Variant) -> int:
	if p_t == null:
		return -1
	if not _tex_tok.has(p_t):
		_tex_tok[p_t] = _tex_tok.size()
	return int(_tex_tok[p_t])


func _sv(p_val: Variant) -> void:
	_v.append(p_val)


func _sn(p_n: Node2D) -> void:
	if p_n == null:
		_sv(0)
		return
	_sv(1)
	_sv(p_n.visible)
	_sv(p_n.position)
	_sv(p_n.rotation)
	_sv(p_n.scale)
	_sv(p_n.modulate)
	_sv(p_n.self_modulate)


func _sline(p_l: Line2D) -> void:
	_sn(p_l)
	if p_l != null:
		_sv(p_l.points)
		_sv(p_l.width)


func _sl(p_list: Array) -> void:
	_sv(p_list.size())
	for i in range(p_list.size()):
		_sn(p_list[i])


func _elem_sig(p_e: Enemy) -> int:
	var st: ElementalState = p_e.elemental
	var sig := 0
	if st != null:
		if st.burn_timer > 0.0:
			sig |= 1
		if st.chill_timer > 0.0:
			sig |= 2
		if st.freeze_timer > 0.0:
			sig |= 4
		if st.gauges[GameConst.Element.LTG] > 0.0:
			sig |= 8
		if st.superconduct_active:
			sig |= 16
	return sig


# ① 闪白：贴图路径 / 所在桶 / 镜像登记键 / modulate / self_modulate / 材质引用 / _flash_* / 闪白衰减计时
func _fsnap(p_e: Enemy) -> Array:
	var host := p_e.bucket_host as TexBucketHost
	var par: Node = p_e.get_parent()
	var spar: Node = p_e._sprite.get_parent()
	var mirror: Variant = host.mirror_tex_of(p_e) if host != null else null
	return [p_e._flash_left, p_e._flash_tex_on, p_e._flash_tex_strong, _tok(p_e._flash_tex_last),
		_tok(p_e._sprite.texture), p_e._sprite.modulate, p_e._sprite.self_modulate, p_e.modulate,
		p_e._sprite.visible, p_e._sprite.material == p_e._material, p_e._sprite.material == null,
		str(par.name) if par != null else "", spar == p_e, p_e._mm_on, _tok(mirror),
		p_e._face_state, str(p_e._body_kind), p_e._body_angry, p_e._anim_t, p_e.global_position,
		p_e._sfx_sig, p_e._sfx_write_left, p_e._sfx_accum]


# ② 染色：self_modulate / modulate / 各状态特效子件的可见性与染色 / _tint_last / _tint_valid
func _tsnap(p_e: Enemy) -> Array:
	_v = []
	_sv(p_e.global_position)
	_sv(p_e.hp)
	_sv(p_e._anim_t)
	_sv(p_e._hit_jolt_left)
	_sv(p_e._wobble_left)
	_sv(p_e._spawn_left)
	_sv(p_e._fade_left)
	_sv(p_e._flash_left)
	_sv(p_e._flash_tex_on)
	_sv(p_e._flash_tex_strong)
	_sv(_tok(p_e._flash_tex_last))
	_sv(_tok(p_e._sprite.texture))
	_sv(p_e._sprite.material == p_e._material)
	_sv(p_e._sfx_accum)
	_sv(p_e._sfx_write_left)
	_sv(p_e._sfx_sig)
	_sv(p_e._face_state)
	_sv(str(p_e._body_kind))
	_sv(p_e._red_tint_left)
	_sv(p_e._enrage_done)
	_sv(p_e._cast_glow)
	_sv(p_e._blink_state)
	_sv(p_e._blink_left)
	_sv(p_e._tint_last)
	_sv(p_e._tint_valid)
	_sv(p_e._shock_arc_left)
	_sv(p_e._shock_arc_cd)
	_sv(p_e._arc_pattern_idx)
	_sv(p_e._shock_bolt_left)
	_sv(p_e._shock_bolt_cd)
	var tf: Transform2D = p_e._sprite.transform
	_sv(tf.x)
	_sv(tf.y)
	_sv(tf.origin)
	_sv(p_e._sprite.self_modulate)
	_sv(p_e._sprite.modulate)
	_sv(p_e.modulate)
	_sv(p_e._material.get_shader_parameter(&"flash_amount") if p_e._material != null else null)
	_sn(p_e._burn_ember)
	_sl(p_e._burn_flames)
	_sl(p_e._frost_shards)
	_sn(p_e._frost_ring)
	_sv(p_e._shock_arcs.size())
	for i in range(p_e._shock_arcs.size()):
		_sline(p_e._shock_arcs[i])
	_sline(p_e._shock_bolt)
	_sn(p_e._shock_impact)
	_sl(p_e._super_mist)
	return _v


# ③ 行消费：位置 / sim_row / 脏位写回的全部成员 / 接触旗 / 表现时钟
func _rsnap(p_e: Enemy) -> Array:
	var ring: Telegraph.TelegraphCircle = p_e._fuse_ring
	return [p_e.global_position, p_e.hp, p_e.dead, p_e.sim_slot, p_e.sim_full, p_e.sim_row,
		p_e.knock_vel, p_e.ext_slow_left, p_e.ext_slow_mult, p_e.fuse_mark_left,
		p_e.fuse_detonate_guard_left, p_e.charge_gain_cd_left, p_e.detonate_icd_left, p_e._reflect_cd,
		p_e._fuse_armed, p_e._fuse_left, ring != null and ring.visible, ring.progress if ring != null else -1.0,
		p_e._dash_state, p_e._dash_left, p_e._dash_dir, p_e._player_vel_est, p_e._last_player_pos,
		p_e._anim_t, p_e._vis_n, p_e.modulate, p_e._sprite.self_modulate, _tok(p_e._sprite.texture),
		p_e._flash_left, p_e._flash_tex_on, p_e._tint_last, p_e._tint_valid, p_e._sfx_sig,
		p_e._sfx_write_left, p_e._sfx_accum, p_e._contact_player == _gl.player, p_e._fade_left,
		p_e.global_position.distance_squared_to(_gl.player.global_position)]


func _eq(p_x: Variant, p_y: Variant) -> bool:
	if p_x == p_y:
		return true
	return p_x is float and p_y is float and is_nan(p_x) and is_nan(p_y)


func _show(p_v: Variant) -> String:
	if p_v is float:
		return PackedFloat64Array([p_v]).to_byte_array().hex_encode()
	return str(p_v).left(96)


# 首个不等处的定位串。p_head = 每步行首的非敌人项数（其后每项是一个敌人的快照）；
# p_names = 敌人快照逐字段名（定位串用；越界回落 #k）
func _rows_diff(p_a: Array, p_b: Array, p_names: Array = [], p_head: int = 0) -> String:
	if p_a == p_b:
		return ""
	if p_a.size() != p_b.size():
		return "步数 %d / %d" % [p_a.size(), p_b.size()]
	for s in range(p_a.size()):
		var ra: Array = p_a[s]
		var rb: Array = p_b[s]
		if var_to_bytes(ra) == var_to_bytes(rb):
			continue
		for i in range(mini(ra.size(), rb.size())):
			var sa: Variant = ra[i]
			var sb: Variant = rb[i]
			var idx := i - p_head
			if sa is Array and sb is Array:
				if var_to_bytes(sa) == var_to_bytes(sb):
					continue
				for k in range(mini((sa as Array).size(), (sb as Array).size())):
					var va: Variant = (sa as Array)[k]
					var vb: Variant = (sb as Array)[k]
					if _eq(va, vb):
						continue
					var fn := String(p_names[k]) if idx >= 0 and k < p_names.size() else "#%d" % k
					if va is Array and vb is Array:
						for m in range(mini((va as Array).size(), (vb as Array).size())):
							if not _eq((va as Array)[m], (vb as Array)[m]):
								return "第 %d 步 敌 %d 字段 %s[%d]：%s / %s" % [s, idx, fn, m,
									_show((va as Array)[m]), _show((vb as Array)[m])]
					else:
						return "第 %d 步 敌 %d 字段 %s：%s / %s" % [s, idx, fn, _show(va), _show(vb)]
				if (sa as Array).size() != (sb as Array).size():
					return "第 %d 步 敌 %d 快照长度 %d / %d" % [s, idx, (sa as Array).size(), (sb as Array).size()]
				return "第 %d 步 敌 %d：逐项相等但字节不同（-0.0 / NaN 位型）" % [s, idx]
			if not _eq(sa, sb):
				return "第 %d 步 项 %d：%s / %s" % [s, i, _show(sa), _show(sb)]
		if ra.size() != rb.size():
			return "第 %d 步 快照项数 %d / %d" % [s, ra.size(), rb.size()]
		return "第 %d 步：逐项相等但字节不同（-0.0 / NaN 位型）" % s
	return "步数相同但内容不等"


const FS_NAMES: Array[String] = ["_flash_left", "_flash_tex_on", "_flash_tex_strong", "_flash_tex_last·贴图令牌",
	"_sprite.texture·贴图令牌", "_sprite.modulate", "_sprite.self_modulate", "modulate", "_sprite.visible",
	"材质==_material", "材质==null", "所在桶名", "sprite 父==敌", "_mm_on", "镜像登记键·贴图令牌", "_face_state",
	"_body_kind", "_body_angry", "_anim_t", "global_position", "_sfx_sig", "_sfx_write_left", "_sfx_accum"]
const RS_NAMES: Array[String] = ["global_position", "hp", "dead", "sim_slot", "sim_full", "sim_row", "knock_vel",
	"ext_slow_left", "ext_slow_mult", "fuse_mark_left", "fuse_detonate_guard_left", "charge_gain_cd_left",
	"detonate_icd_left", "_reflect_cd", "_fuse_armed", "_fuse_left", "引信环可见", "引信环进度", "_dash_state",
	"_dash_left", "_dash_dir", "_player_vel_est", "_last_player_pos", "_anim_t", "_vis_n", "modulate",
	"_sprite.self_modulate", "_sprite.texture·贴图令牌", "_flash_left", "_flash_tex_on", "_tint_last", "_tint_valid",
	"_sfx_sig", "_sfx_write_left", "_sfx_accum", "_contact_player==player", "_fade_left", "距玩家距离²"]
const WS_NAMES: Array[String] = ["hp", "global_position", "dead", "sim_row", "sim_full", "modulate",
	"_sprite.self_modulate", "_anim_t", "_flash_left", "_flash_tex_on", "_tint_last", "_tint_valid", "元素状态位",
	"_sfx_sig", "_sfx_write_left", "_sfx_accum", "_sprite.texture·贴图令牌", "knock_vel", "ext_slow_left",
	"ext_slow_mult", "fuse_mark_left", "fuse_detonate_guard_left", "charge_gain_cd_left", "detonate_icd_left",
	"_reflect_cd", "_fuse_armed", "_fuse_left", "_dash_state", "_dash_left", "_dash_dir", "_player_vel_est",
	"_last_player_pos", "sim_slot", "_vis_n", "_vis_accum"]
# ② _tsnap 的定长前段（其后是长度随惰性建件变化的状态特效子件列表，不具名）
const TS_NAMES: Array[String] = ["global_position", "hp", "_anim_t", "_hit_jolt_left", "_wobble_left", "_spawn_left",
	"_fade_left", "_flash_left", "_flash_tex_on", "_flash_tex_strong", "_flash_tex_last·贴图令牌",
	"_sprite.texture·贴图令牌", "材质==_material", "_sfx_accum", "_sfx_write_left", "_sfx_sig", "_face_state",
	"_body_kind", "_red_tint_left", "_enrage_done", "_cast_glow", "_blink_state", "_blink_left", "_tint_last",
	"_tint_valid", "_shock_arc_left", "_shock_arc_cd", "_arc_pattern_idx", "_shock_bolt_left", "_shock_bolt_cd",
	"transform.x", "transform.y", "transform.origin", "_sprite.self_modulate", "_sprite.modulate", "modulate",
	"flash_amount"]


func _cov_hit(p_key: String, p_on: bool) -> void:
	if p_on:
		_cov[p_key] = int(_cov.get(p_key, 0)) + 1


func _cov_report(p_keys: Array) -> String:
	var missing: Array[String] = []
	var parts: Array[String] = []
	for k in p_keys:
		var n := int(_cov.get(k, 0))
		parts.append("%s=%d" % [String(k), n])
		if n <= 0:
			missing.append(String(k))
	print("INFO | 覆盖计数（各臂累计）：" + "  ".join(parts))
	return "" if missing.is_empty() else "缺：" + "、".join(missing)


func _src(p_path: String) -> String:
	var f := FileAccess.open(p_path, FileAccess.READ)
	var t := f.get_as_text().replace("\r\n", "\n") if f != null else ""
	if f != null:
		f.close()
	return t


# ══ ① 受击闪白带门早退 ═════════════════════════════════════════════════════

func _face_will_flip(p_e: Enemy) -> bool:
	# 推进中 _present_fast 的 volatile 分支会先变脸（改写 _sprite.texture）再调 _apply_flash 衰减
	if p_e._kind != &"volatile" or not p_e._fuse_armed:
		return false
	return p_e._face_state != (2 if p_e._fuse_left <= p_e.VOLATILE_FUSE_TIME * 0.25 else 1)


func _cov_flash_step(p_e: Enemy, p_tex_path: int) -> void:
	# 调用时点 = 本步受击之后、_present_fast 之前（与 _flash_arm 的刺激 → 推进次序一致）
	var rk := "_run_" + str(p_e.uid)
	if p_e._sprite.material == p_e._material:
		_cov_hit("闪白·材质路径在身", true)
	if p_e._flash_tex_on:
		_cov_hit("闪白·贴图路径在身", true)
	if p_e._flash_left <= 0.0:
		return
	var amt := clampf((p_e._flash_left - DT) / p_e.FLASH_TIME, 0.0, 1.0)
	if amt <= 0.0:
		_cov_hit("闪白·窗末恢复", true)
		_cov[rk] = 0
		return
	if not p_e._flash_tex_on:
		return
	var strong := amt >= 0.5
	var run := int(_cov.get(rk, 0))
	if p_e._flash_tex_strong != strong:
		_cov_hit("闪白·换档 强→弱", true)
		_cov[rk] = 0
	elif _face_will_flip(p_e) or p_e._sprite.texture != p_e._flash_tex_last:
		_cov_hit("闪白·同档续闪但贴图已被变脸改写", true)
		_cov[rk] = 0
	elif p_tex_path == 1 and Enemy.FLASH_TEX and Enemy.flash_write_dedupe \
			and Enemy.flash_same_tex_skip and not TexBucketHost.shortcircuit_place:
		# 以上是生产门的其余条件（flash_band_gate 自身除外）：此步开臂走早退、关臂走原函数体
		_cov_hit("闪白·同档续闪（门内）", true)
		run += 1
		_cov[rk] = run
		if run >= 3:
			_cov_hit("闪白·同档续闪连续 ≥3 步（窗内连续受击）", true)
	else:
		_cov[rk] = 0


func _flash_stim(p_e: Enemy, p_step: int, p_idx: int) -> void:
	if p_idx == 0:                         # grunt：起闪 / 强档续闪 / 强→弱换档 / 窗末恢复 / 弱档在身再受击 / 连续受击
		if p_step == 10 or p_step == 12 or p_step == 44 or p_step == 46 or p_step == 70 \
				or p_step == 71 or p_step == 72:
			_hit(p_e, p_step)
	elif p_idx == 1:                       # volatile：受击同一步变脸 → 强档续闪步贴图已被改写
		if p_step == 20:
			p_e._fuse_armed = true
			p_e._fuse_left = 0.29
		elif p_step == 60:
			p_e._fuse_left = 0.9
		if p_step == 20 or p_step == 60 or p_step == 61:
			_hit(p_e, p_step)
	elif p_step == 12:                     # bastion：满载门下的贴图路径
		_hit(p_e, p_step)


func _flash_arm(p_gate: bool, p_mode: int, p_fl: int) -> Dictionary:
	Enemy.flash_band_gate = p_gate
	Enemy.fullload_override = p_fl
	GameConst._uid_counter = 3041000
	var kinds: Array[StringName] = [&"E1_grunt", &"E4_volatile", &"E3_bastion"]
	var foes: Array[Enemy] = []
	if p_mode == 1:
		_pool_hold()
		for k in range(3):
			seed(RNG_INIT)
			foes.append(_spawn_enemy(kinds[k], Vector2(200.0, 640.0) + Vector2(float(k) * 160.0, 0.0)))
	else:
		foes.append(_mk_fresh(&"E1_grunt"))
	var frames: Array = []
	var flip_ok := true
	var flip_seen := 0
	for step in range(S1_STEPS):
		var tex_path: Array[int] = []
		for k in range(foes.size()):
			var e := foes[k]
			_flash_stim(e, step, k)
			tex_path.append(1 if (Enemy.fullload_dim() or e._mm_on) else 0)
			_cov_flash_step(e, tex_path[k])
		for k in range(foes.size()):
			var e := foes[k]
			seed(RNG_STEP + step)
			_step_fast(e)
			if k == 1 and (step == 20 or step == 60):
				# 变脸步之后白变体贴图必须已跟到新脸（门若漏掉贴图比较，开臂会停在本体贴图上）
				flip_seen += 1
				flip_ok = flip_ok and e._flash_tex_on \
					and e._sprite.texture == TextureFactory.enemy_tex_flash(e._body_kind, e._body_angry, e._flash_tex_strong)
		var row: Array = []
		for k in range(foes.size()):
			row.append(_fsnap(foes[k]))
		frames.append(row)
	if p_mode == 1:
		for e in foes:
			_gl.spawner.active.erase(e)
			_release_enemy(e)
		_pool_unhold()
	else:
		for e in foes:
			e.queue_free()
	return {"frames": frames, "flip_ok": flip_ok and flip_seen == 2}


func _s1_flash() -> void:
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.present_fast_override = 1
	Enemy.visual_stride_override = 1
	Enemy.tint_fused_gate = true
	PerfGovernor.boost_override = 0
	PerfGovernor.tier_override = -1
	TexBucketHost.shortcircuit_place = false
	var profs: Array = [
		["贴图路径·本体镜像在册（敌池 + 贴图桶）", 1, 0],
		["贴图路径·满载门开（敌池 + 贴图桶）", 1, 1],
		["材质路径·无贴图桶的非池敌", 0, 0],
	]
	for prof in profs:
		var a: Dictionary = _flash_arm(false, int(prof[1]), int(prof[2]))
		var b: Dictionary = _flash_arm(false, int(prof[1]), int(prof[2]))
		var c: Dictionary = _flash_arm(true, int(prof[1]), int(prof[2]))
		var fa: Array = a["frames"]
		var fb: Array = b["frames"]
		var fc: Array = c["frames"]
		var tag := "① %s｜%d 步" % [String(prof[0]), S1_STEPS]
		var d0 := _rows_diff(fa, fb, FS_NAMES)
		_check(fa.size() == S1_STEPS and fb.size() == S1_STEPS and var_to_bytes(fa) == var_to_bytes(fb),
			tag + "：关臂跑两次逐帧快照相同（台架确定性）", d0)
		var d := _rows_diff(fa, fc, FS_NAMES)
		_check(fa.size() == S1_STEPS and fc.size() == S1_STEPS and var_to_bytes(fa) == var_to_bytes(fc),
			tag + "：开臂（flash_band_gate=true）与关臂逐帧快照 var_to_bytes 全等", d)
		if int(prof[1]) == 1:
			_check(bool(a["flip_ok"]) and bool(c["flip_ok"]),
				tag + "：volatile 闪白窗内变脸的同档续闪步之后，贴图是变脸后的白变体（两臂）",
				"关=%s 开=%s" % [str(a["flip_ok"]), str(c["flip_ok"])])
	Enemy.fullload_override = 0
	var miss := _cov_report(["闪白·起闪调用", "闪白·同档续闪（门内）", "闪白·同档续闪连续 ≥3 步（窗内连续受击）",
		"闪白·同档续闪但贴图已被变脸改写", "闪白·换档 强→弱", "闪白·弱档在身再受击（弱→强换档）",
		"闪白·窗末恢复", "闪白·材质路径在身", "闪白·贴图路径在身"])
	_check(miss == "", "① 刺激覆盖对账（各键命中步数 > 0）", miss)


# ══ ② 元素状态签名下传 + 染色融合门 ════════════════════════════════════════

func _cov_tint_step(p_e: Enemy, p_live: bool) -> void:
	var st: ElementalState = p_e.elemental
	var sig := _elem_sig(p_e)
	var n := 0
	for b in range(5):
		if sig & (1 << b) != 0:
			n += 1
	if st == null:
		_cov_hit("染色·无元素容器", true)
	else:
		_cov_hit("染色·签名全 0（无元素状态位）", sig == 0)
		_cov_hit("染色·单状态位", n == 1)
		_cov_hit("染色·燃烧", sig & 1 != 0)
		_cov_hit("染色·寒滞", sig & 2 != 0)
		_cov_hit("染色·冻结", sig & 4 != 0)
		_cov_hit("染色·感电", sig & 8 != 0)
		_cov_hit("染色·超导", sig & 16 != 0)
		_cov_hit("染色·两种以上状态位同时为真", n >= 2)
		_cov_hit("染色·门内（签名全 0 + 无其它染色项 + visual_write_merge + 缓存有效且上次为 WHITE）",
			sig == 0 and Enemy.visual_write_merge and p_e._cast_glow <= 0.0 and p_e._blink_state != 1
			and not p_e._enrage_done and p_e._tint_valid and p_e._tint_last == Color.WHITE)
	_cov_hit("染色·施法蓄能中", p_e._cast_glow > 0.0)
	_cov_hit("染色·受击闪烁中", p_e._flash_left > 0.0)
	_cov_hit("染色·狂暴后", p_e._enrage_done)
	_cov_hit("染色·闪现读条中", p_e._blink_state == 1)
	_cov_hit("染色·两种元素反应后（真实附着量 → _trigger_reaction：冻结 / 超导）", p_live)


func _tint_stim(p_e: Enemy, p_step: int, p_live: bool) -> void:
	var st: ElementalState = p_e.elemental
	if p_step % 37 == 10:
		_hit(p_e, p_step)
	if p_step == 60:
		p_e._spawn_left = p_e.SPAWN_TIME
	if p_step == 150:
		p_e._blink_state = 1
		p_e._blink_left = p_e._blink_prep
	elif p_step > 150 and p_step <= 160:
		p_e._blink_left = maxf(p_e._blink_left - DT, 0.0)
	elif p_step == 161:
		p_e._blink_state = 0
		p_e._blink_left = 0.0
	if p_step >= 180 and p_step <= 195:
		p_e._cast_glow = float(p_step - 180) / 15.0
	elif p_step == 196:
		p_e._cast_glow = 0.0
	if p_step == 200:
		p_e._enrage_done = true
		p_e._red_tint_left = 2.0
	if p_step == 100:
		p_e._dash_state = 1
	elif p_step == 111:
		p_e._dash_state = 2
	elif p_step == 126:
		p_e._dash_state = 3
	elif p_step == 139:
		p_e._dash_state = 0
	if p_step == 120:
		p_e._fuse_armed = true
		p_e._fuse_left = 1.0
	elif p_step > 120 and p_step <= 160:
		p_e._fuse_left = maxf(p_e._fuse_left - DT, 0.0)
	elif p_step == 161:
		p_e._fuse_armed = false
		p_e._fuse_left = 0.0
	p_e.global_position = POS_OUT if (p_step >= 120 and p_step < 140) else CENTER
	if p_live:
		_tint_stim_live(p_e, p_step)
		return
	if st == null:
		return
	# 元素状态位：开 → 关 → 再开；第 240 步起多种同时为真
	if p_step == 20 or p_step == 240 or p_step == 280:
		st.burn_timer = 0.5
	if p_step > 20:
		st.burn_timer = maxf(st.burn_timer - DT, 0.0)
	if p_step == 100 or p_step == 240:
		st.chill_timer = 0.5
	if p_step > 100:
		st.chill_timer = maxf(st.chill_timer - DT, 0.0)
	if p_step == 110 or p_step == 245:
		st.freeze_timer = 0.25
	if p_step > 110:
		st.freeze_timer = maxf(st.freeze_timer - DT, 0.0)
	if p_step == 160 or p_step == 240:
		st.gauges[GameConst.Element.LTG] = 50.0
	if p_step == 215:
		st.gauges[GameConst.Element.LTG] = 25.0
	if p_step > 160:
		st.gauges[GameConst.Element.LTG] = maxf(st.gauges[GameConst.Element.LTG] - DT * 100.0, 0.0)
	if p_step == 170 or p_step == 240:
		st.superconduct_active = true
	if p_step == 191 or p_step == 271:
		st.superconduct_active = false


# 第 6 敌：不手写状态位，只走 ElementalState.apply / tick（真实附着量 → 满槽触发）与
# ElementalSystem._trigger_reaction（两元素反应：ICE+HYD 冻结、ICE+LTG 超导）
func _tint_stim_live(p_e: Enemy, p_step: int) -> void:
	var st: ElementalState = p_e.elemental
	if p_step == 20:
		st.apply(GameConst.Element.FIR, 120.0)
	elif p_step == 60 or p_step == 61:
		st.apply(GameConst.Element.ICE, 120.0)
	elif p_step == 100 or p_step == 101:
		st.apply(GameConst.Element.ICE, 60.0)
		st.apply(GameConst.Element.HYD, 60.0)
		_gl.elemental._trigger_reaction(p_e, st, GameConst.ReactionType.RXN_ICE_HYD)
	elif p_step == 150 or p_step == 151:
		st.apply(GameConst.Element.ICE, 60.0)
		st.apply(GameConst.Element.LTG, 60.0)
		_gl.elemental._trigger_reaction(p_e, st, GameConst.ReactionType.RXN_ICE_LTG)
	elif p_step == 200 or p_step == 201:
		st.apply(GameConst.Element.LTG, 60.0)
	st.tick(DT, ElementalSystem.LAMBDA_FALLBACK)


func _tint_arm(p_gate: bool, p_merge: bool, p_passdown: bool) -> Array:
	Enemy.tint_fused_gate = p_gate
	Enemy.visual_write_merge = p_merge
	Enemy.sfx_q_passdown = p_passdown
	Enemy.flash_band_gate = true
	Enemy.fullload_override = 0
	GameConst._uid_counter = 3042000
	var specs: Array = [[&"E1_grunt", &"grunt", true], [&"E1_grunt", &"grunt", false],
		[&"E28_hexcaster", &"hexcaster", true], [&"E24_rift_demon", &"rift", true],
		[&"E4_volatile", &"volatile", true], [&"E1_grunt", &"grunt", true]]
	var foes: Array[Enemy] = []
	for k in range(specs.size()):
		var e := _mk_fresh(specs[k][0])
		e.uid = 3042001 + k
		if bool(specs[k][2]):
			var st := ElementalState.new()
			st.immune_mask = e.immune_mask
			e.elemental = st
		foes.append(e)
	var frames: Array = []
	for step in range(S2_STEPS):
		for k in range(foes.size()):
			_tint_stim(foes[k], step, k == 5)
			_cov_tint_step(foes[k], k == 5 and step >= 100)
		for k in range(foes.size()):
			seed(RNG_STEP + step)
			_step_fast(foes[k])
		var row: Array = []
		for k in range(foes.size()):
			row.append(_tsnap(foes[k]))
		frames.append(row)
	for e in foes:
		e.queue_free()
	return frames


func _s2_tint() -> void:
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.present_fast_override = 1
	Enemy.visual_stride_override = 1
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = 0
	PerfGovernor.tier_override = -1
	var profs: Array = [
		["默认开关", true, true],
		["visual_write_merge=false（门不进）", false, true],
		["sfx_q_passdown=false", true, false],
	]
	for prof in profs:
		var a: Array = _tint_arm(false, bool(prof[1]), bool(prof[2]))
		var b: Array = _tint_arm(false, bool(prof[1]), bool(prof[2]))
		var c: Array = _tint_arm(true, bool(prof[1]), bool(prof[2]))
		var tag := "② %s｜6 敌 × %d 步" % [String(prof[0]), S2_STEPS]
		var d0 := _rows_diff(a, b, TS_NAMES)
		_check(a.size() == S2_STEPS and b.size() == S2_STEPS and var_to_bytes(a) == var_to_bytes(b),
			tag + "：关臂跑两次逐帧快照相同（台架确定性）", d0)
		var d := _rows_diff(a, c, TS_NAMES)
		_check(a.size() == S2_STEPS and c.size() == S2_STEPS and var_to_bytes(a) == var_to_bytes(c),
			tag + "：开臂（tint_fused_gate=true：签名下传 + 染色融合门）与关臂逐帧快照 var_to_bytes 全等", d)
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	var miss := _cov_report(["染色·无元素容器", "染色·签名全 0（无元素状态位）", "染色·单状态位", "染色·燃烧",
		"染色·寒滞", "染色·冻结", "染色·感电", "染色·超导", "染色·两种以上状态位同时为真",
		"染色·门内（签名全 0 + 无其它染色项 + visual_write_merge + 缓存有效且上次为 WHITE）",
		"染色·施法蓄能中", "染色·受击闪烁中", "染色·狂暴后", "染色·闪现读条中",
		"染色·两种元素反应后（真实附着量 → _trigger_reaction：冻结 / 超导）"])
	_check(miss == "", "② 刺激覆盖对账（各键命中步数 > 0）", miss)


# ══ ③ 行消费内联 ════════════════════════════════════════════════════════════

func _row_stim(p_e: Enemy, p_step: int, p_idx: int) -> void:
	if p_e.dead:
		return
	if p_step % 7 == 3 and (p_step * 5 + p_idx) % 3 == 0:
		_hit(p_e, p_step)
	if p_step % 11 == 5 and p_idx % 2 == 0:
		p_e.knockback(Vector2(90.0, 40.0) if p_idx % 4 == 0 else Vector2(-70.0, 55.0))
	if p_step == 30 and p_idx % 3 == 0:
		p_e.ext_slow_mult = 0.5
		p_e.ext_slow_left = 1.0
	if p_step == 40 and p_idx % 4 == 1:
		p_e.apply_fuse_mark(3.0, 1.0)
	if p_step == 200 and p_idx == 6:
		_hit(p_e, p_step, 1.0e9)
	if (p_idx == 1 or p_idx == 2) and is_instance_valid(_gl.player):
		p_e._contact_player = _gl.player


func _row_arm(p_inline: int, p_fast: int) -> Dictionary:
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	if not fac.native_on():
		return {"ran": false, "rows": [], "cov": {}}
	EnemySimFacade.native_inline_override = p_inline
	Enemy.present_fast_override = p_fast
	Enemy.flash_band_gate = true
	Enemy.tint_fused_gate = true
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = 0
	Enemy.visual_stride_override = 1
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = 0
	PerfGovernor.tier_override = -1
	_gl.player.global_position = CENTER
	_gl.player.hp = 1000000.0
	_gl.player.invuln_left = 0.0
	var sanct_prev: float = _gl.player.melee_sanctuary_r
	_gl.player.melee_sanctuary_r = 150.0
	var radial_prev: bool = Enemy.CONTACT_RADIAL
	Enemy.CONTACT_RADIAL = false             # 前半段：接触旗支（贴脸豁免 / 照常结算）
	_release_all_projectiles()
	_pool_hold()
	GameConst._uid_counter = 3043000
	var specs: Array = [
		[&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0],
		[&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0],
		[&"E2_runner", -1, 0], [&"E2_runner", -1, 0],
		[&"E4_volatile", -1, 0], [&"E4_volatile", -1, 0],
		[&"E3_bastion", -1, 0],
		[&"E7_spitter", GameConst.EnemyBehavior.RANGED, 0], [&"E7_spitter", GameConst.EnemyBehavior.RANGED, 0],
		[&"E1_grunt", -1, GameConst.TAG_ELITE],
	]
	var foes: Array[Enemy] = []
	for k in range(specs.size()):
		seed(RNG_INIT)
		var pos := CENTER + Vector2.from_angle(TAU * float(k) / float(specs.size())) * 120.0
		if k == 1:
			pos = CENTER + Vector2(12.0, 8.0)            # 带接触旗、在刃圈内（豁免）
		elif k == 2:
			pos = CENTER + Vector2(200.0, 0.0)          # 带接触旗、在刃圈外（照常结算）
		elif k == 3 or k == 5:
			pos = POS_OUT + Vector2(float(k) * 13.0, float(k) * 9.0)   # 出屏
		elif k == 10 or k == 11:
			pos = CENTER + Vector2(420.0 + float(k) * 20.0, 260.0)     # volatile 离玩家远（本段不引爆）
		foes.append(_spawn_enemy(specs[k][0], pos, specs[k][1], specs[k][2],
			20.0 + float(k % 5) * 6.0, 5000.0))
	var cov := {"dirty_or": 0, "pos_only": 0, "pos_plus": 0, "dead": 0, "offscreen": 0,
		"contact_flag": 0, "player_hp_drop": 0, "suppressed": 0, "signal_hit": 0, "radial_hit": 0,
		"radial_pending": 0}
	var rows: Array = []
	for step in range(S3_STEPS):
		if step == S3_STEPS / 2:
			# 后半段：核内径向判定支（_pending_contact 结算）。豁免圈同时归零——否则贴脸的追击非精英敌
			# 全被核内豁免挡住，径向支一步伤害也落不了地
			Enemy.CONTACT_RADIAL = true
			_gl.player.melee_sanctuary_r = 0.0
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		for k in range(foes.size()):
			_row_stim(foes[k], step, k)
		var hp0: float = _gl.player.hp
		var sup0: int = _suppressed_count()
		if _gl.player.invuln_left > 0.0:          # player.tick 不在本段驱动内：无敌帧计时按其原式由台架代为推进
			_gl.player.invuln_left -= DT
			if _gl.player.invuln_left < 0.0:
				_gl.player.invuln_left = 0.0
		seed(RNG_STEP + step)
		fac.tick_playing(_gl, DT)
		var dirty: PackedInt32Array = fac._wb_dirty_a.duplicate()
		var slots: PackedInt32Array = (fac._last_step.get("writeback", {}) as Dictionary).get("slots",
			PackedInt32Array())
		for r in range(dirty.size()):
			cov["dirty_or"] = int(cov["dirty_or"]) | dirty[r]
			if dirty[r] == 0 or dirty[r] == 1:
				cov["pos_only"] = int(cov["pos_only"]) + 1
			else:
				cov["pos_plus"] = int(cov["pos_plus"]) + 1
		if _gl.player.hp < hp0:
			cov["player_hp_drop"] = int(cov["player_hp_drop"]) + 1
			cov["radial_hit" if Enemy.CONTACT_RADIAL else "signal_hit"] = \
				int(cov["radial_hit" if Enemy.CONTACT_RADIAL else "signal_hit"]) + 1
		if not fac._pending_contact.is_empty():
			cov["radial_pending"] = int(cov["radial_pending"]) + 1
		if _suppressed_count() > sup0:
			cov["suppressed"] = int(cov["suppressed"]) + 1
		var row: Array = [dirty, slots, _gl.player.hp, _gl.player.invuln_left, randf()]
		for k in range(foes.size()):
			var e := foes[k]
			row.append(_rsnap(e))
			if e.dead:
				cov["dead"] = int(cov["dead"]) + 1
			if not e.VIS_CULL_RECT.has_point(e.global_position):
				cov["offscreen"] = int(cov["offscreen"]) + 1
			if e._contact_player != null:
				cov["contact_flag"] = int(cov["contact_flag"]) + 1
		rows.append(row)
	_gl.player.melee_sanctuary_r = sanct_prev
	Enemy.CONTACT_RADIAL = radial_prev
	for e in foes:
		_gl.spawner.active.erase(e)
		_release_enemy(e)
	_pool_unhold()
	_release_all_projectiles()
	_release_all_shards()
	return {"ran": true, "rows": rows, "cov": cov}


func _suppressed_count() -> int:
	return DebugStats.get_counter(&"melee_enemy_suppressed")


func _s3_row() -> void:
	var probe := EnemySimFacade.new()
	var native_ok := probe.native_on()
	_check(native_ok, "前置：敌模拟核门面可用（原生核在册）")
	for grp in [[1, "inline 支走 _present_fast"], [0, "inline 支走 _tick_visual（只比行消费）"]]:
		var a: Dictionary = _row_arm(1, int(grp[0]))
		var b: Dictionary = _row_arm(1, int(grp[0]))
		var c: Dictionary = _row_arm(0, int(grp[0]))
		var tag := "③ %s｜16 敌 × %d 步" % [String(grp[1]), S3_STEPS]
		var ra: Array = a["rows"]
		var rb: Array = b["rows"]
		var rc: Array = c["rows"]
		var d0 := _rows_diff(ra, rb, RS_NAMES, 5)
		_check(bool(a["ran"]) and ra.size() == S3_STEPS and rb.size() == S3_STEPS
			and var_to_bytes(ra) == var_to_bytes(rb),
			tag + "：内联臂跑两次逐帧快照相同（台架确定性）", d0)
		var d := _rows_diff(ra, rc, RS_NAMES, 5)
		_check(bool(a["ran"]) and bool(c["ran"]) and rc.size() == S3_STEPS
			and var_to_bytes(ra) == var_to_bytes(rc),
			tag + "：native_inline_override=1（行消费内联）与 =0（Enemy.tick → consume_step_output → _consume_row 原函数）逐帧快照 var_to_bytes 全等",
			d)
	var cov: Dictionary = _row_arm(1, 1)["cov"]
	var keys: Array = ["dirty_or", "pos_only", "pos_plus", "dead", "offscreen", "contact_flag", "player_hp_drop",
		"suppressed", "signal_hit", "radial_hit", "radial_pending"]
	var parts: Array[String] = []
	var bad := ""
	for k in keys:
		var n := int(cov[k])
		parts.append("%s=%d" % [String(k), n])
		if n <= 0:
			bad += String(k) + " "
	print("INFO | ③ 覆盖计数（dirty_or 为各步脏位按位或；前半段 CONTACT_RADIAL=false 接触旗支，后半段 true 径向支）："
			+ "  ".join(parts))
	_check(bad == "" and (int(cov["dirty_or"]) & ~1) != 0,
		"③ 覆盖对账：只含位置位与含其它脏位的行都出现、死亡敌 / 出屏敌 / 接触旗（贴脸豁免与照常结算）/ 径向支（核出批接触槽非空且伤害落地）都出现",
		"缺：" + bad)


# ══ ④ 整局对拍 ══════════════════════════════════════════════════════════════

func _wsnap(p_e: Enemy, p_cov: Dictionary) -> Array:
	var sig := _elem_sig(p_e)
	var n := 0
	for b in range(5):
		if sig & (1 << b) != 0:
			n += 1
	if n == 1:
		p_cov["elem_one"] = int(p_cov["elem_one"]) + 1
	elif n >= 2:
		p_cov["elem_multi"] = int(p_cov["elem_multi"]) + 1
	if p_e._flash_left > 0.0 or p_e._flash_tex_on:
		p_cov["flash"] = int(p_cov["flash"]) + 1
	if not p_e.VIS_CULL_RECT.has_point(p_e.global_position):
		p_cov["offscreen"] = int(p_cov["offscreen"]) + 1
	if p_e.dead:
		p_cov["dead"] = int(p_cov["dead"]) + 1
	if p_e.sim_slot < 0 and not p_e.sim_full:
		p_cov["no_slot"] = int(p_cov["no_slot"]) + 1
	if p_e.knock_vel != Vector2.ZERO:
		p_cov["knock"] = int(p_cov["knock"]) + 1
	# 后 18 项 = 行消费按脏位写回的全部镜像成员 + 槽位 + 表现时钟（整局臂对改动 2 的敏感面）
	return [p_e.hp, p_e.global_position, p_e.dead, p_e.sim_row, p_e.sim_full, p_e.modulate,
		p_e._sprite.self_modulate, p_e._anim_t, p_e._flash_left, p_e._flash_tex_on, p_e._tint_last,
		p_e._tint_valid, sig, p_e._sfx_sig, p_e._sfx_write_left, p_e._sfx_accum, _tok(p_e._sprite.texture),
		p_e.knock_vel, p_e.ext_slow_left, p_e.ext_slow_mult, p_e.fuse_mark_left,
		p_e.fuse_detonate_guard_left, p_e.charge_gain_cd_left, p_e.detonate_icd_left, p_e._reflect_cd,
		p_e._fuse_armed, p_e._fuse_left, p_e._dash_state, p_e._dash_left, p_e._dash_dir,
		p_e._player_vel_est, p_e._last_player_pos, p_e.sim_slot, p_e._vis_n, p_e._vis_accum]


func _whole_arm(p_flash: bool, p_tint: bool, p_inline: int) -> Dictionary:
	Enemy.flash_band_gate = p_flash
	Enemy.tint_fused_gate = p_tint
	EnemySimFacade.native_inline_override = p_inline
	Enemy.present_fast_override = -1
	Enemy.visual_stride_override = 0
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.vis_beat_frame = -1
	Enemy._stride_fs = -1
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = 0
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = 0
	PerfGovernor.tier_override = -1
	PerfGovernor.load_tier_override = 0        # 降载档位钉 0（自动档读墙钟 EMA）
	DamagePipeline.time_gate_override = 0       # 结算队列时间闸按墙钟判——关掉
	TextureFactory.bake_thread_override = 0     # 贴图后台烘焙线程不起（等待帧数随线程时序变）
	if SfxBank.I != null:
		SfxBank.I._players = {}               # play() 直接返回：墙钟节流 + 每播一次消耗一次全局随机数
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	if not fac.native_on():
		return {"ran": false, "rows": [], "rng_end": 0, "cov": {}, "state": -1}
	ProjSimFacade.instance = ProjSimFacade.new()
	DamageSimFacade.instance = null
	# 每臂同一重置点：官方重开清场序（敌 / 弹 / 跳字 / 粒子 / 玩家复活 / 连升 / 顿帧 / 时间缩放）
	_gl.state = GameConst.GameStatus.MENU
	_gl._reset_run_state()
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.input_enabled = false
	_gl.wave_director.advance_blocked = true
	_gl.wave_director.wave_first_kill_done = false
	_gl._combo_count = 0
	_gl._combo_tier_paid = 0
	_gl._combo_left = 0.0
	_gl._combo_reward_line = ""
	_gl.elemental.clear_reaction_mults()
	_release_all_projectiles()
	_release_all_shards()
	_pool_hold()
	_gl.player.hp = 1000000.0
	_gl.player.invuln_left = 0.0
	_gl.player.melee_sanctuary_r = 0.0
	_gl.player.global_position = CENTER
	_gl.player.xp_need = 1.0e15             # 击杀经验不升级（升级会离开 PLAYING 进选卡）
	GameConfig.frame_stamp = 3044000
	_gl.frame_stamp = 3044000
	GameConst._uid_counter = 3044003
	seed(RNG_WHOLE)
	_gl.relic_handler.rng.seed = RNG_ENTROPY
	_gl.card_generator.rng.seed = RNG_ENTROPY
	_gl.spawner.rng.seed = RNG_ENTROPY
	var foes: Array[Node2D] = []
	var ids: Array[StringName] = [&"E1a", &"E2d", &"E7s", &"E3b", &"E4v"]
	for i in range(S4_N):
		var beh: int = GameConst.EnemyBehavior.RANGED if ids[i % 5] == &"E7s" else -1
		var tg: int = GameConst.TAG_ELITE if (i % 5 == 4 and i >= 15) else 0
		var pos := CENTER + Vector2.from_angle(TAU * float(i) / float(S4_N)) \
			* (60.0 if i % 10 == 0 else 110.0 + float(i % 6) * 22.0)
		if i == 16:
			pos = Vector2(900.0, 300.0)                 # 出屏
		elif i == 17:
			pos = Vector2(1000.0, 1100.0)
		var e := _spawn_enemy(ids[i % 5], pos, beh, tg, 6.0 + float(i % 6) * 3.0, 5000.0)
		_gl.elemental.register_host(e)
		foes.append(e)
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var cov := {"elem_one": 0, "elem_multi": 0, "flash": 0, "offscreen": 0, "dead": 0, "no_slot": 0, "burn": 0,
		"chill": 0, "freeze": 0, "shock": 0, "supercon": 0, "knock": 0}
	var rows: Array = []
	for f in range(S4_STEPS):
		GameConfig.frame_stamp += 1
		Enemy.vis_beat_frame = f
		if f % 7 == 3:
			var tgt := foes[(f / 7) % S4_N] as Enemy
			if not tgt.dead:
				_hit(tgt, f)
		if f % 11 == 5:                                 # 击退（脏位 2：knock_vel 写回）——玩家无武器，场内没有天然击退源
			var kb := foes[(f / 11) % S4_N] as Enemy
			if not kb.dead:
				kb.knockback(Vector2(140.0, -70.0) if (f / 11) % 2 == 0 else Vector2(-90.0, 110.0))
		if f == 50:
			_gl.elemental.apply_attach(foes[0], GameConst.Element.FIR, 120.0)   # 满槽 → 点燃
		if f == 120 or f == 200:
			_gl.elemental.apply_attach(foes[0], GameConst.Element.ICE, 120.0)   # 满槽 → 寒滞 → 冻结
		if f == 260:
			_gl.elemental.apply_attach(foes[0], GameConst.Element.LTG, 60.0)    # 未满槽：感电位 = 附着量 > 0
		if f == 330 or f == 331:                        # 双槽附着量非零 → game_loop 内 detect_reactions：融化
			_gl.elemental.apply_attach(foes[1], GameConst.Element.FIR, 60.0)
			_gl.elemental.apply_attach(foes[1], GameConst.Element.ICE, 60.0)
		if f == 340 or f == 341:                        # 冻结反应
			_gl.elemental.apply_attach(foes[5], GameConst.Element.ICE, 60.0)
			_gl.elemental.apply_attach(foes[5], GameConst.Element.HYD, 60.0)
		if f == 350 or f == 351:                        # 超导反应
			_gl.elemental.apply_attach(foes[3], GameConst.Element.ICE, 60.0)
			_gl.elemental.apply_attach(foes[3], GameConst.Element.LTG, 60.0)
		if f == 300:
			_hit(foes[7] as Enemy, f, 1.0e9)
		_gl._physics_process(DT)
		var row: Array = [_gl.state, _gl.player.hp, _gl.player.invuln_left, _gl.player.global_position,
			_gl.player.level, _gl.player.xp, _gl.spawner.active.size(), randf()]
		for e3 in foes:
			var en := e3 as Enemy
			row.append(_wsnap(en, cov))
			var sg := _elem_sig(en)
			cov["burn"] = int(cov["burn"]) + (1 if sg & 1 != 0 else 0)
			cov["chill"] = int(cov["chill"]) + (1 if sg & 2 != 0 else 0)
			cov["freeze"] = int(cov["freeze"]) + (1 if sg & 4 != 0 else 0)
			cov["shock"] = int(cov["shock"]) + (1 if sg & 8 != 0 else 0)
			cov["supercon"] = int(cov["supercon"]) + (1 if sg & 16 != 0 else 0)
		rows.append(row)
	var end_state: int = _gl.state
	_gl.state = GameConst.GameStatus.MENU
	var rng_end := randi() & 0xFFFF
	for e4 in foes:
		if is_instance_valid(e4):
			_gl.elemental.unregister_host(e4)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_pool_unhold()
	return {"ran": true, "rows": rows, "rng_end": rng_end, "cov": cov, "state": end_state}


func _s4_whole() -> void:
	_whole_arm(true, true, -1)                  # 预热臂（丢弃）：进程内一次性的懒建缓存 / 图鉴标记都先在这里发生
	var a: Dictionary = _whole_arm(true, true, -1)
	var b: Dictionary = _whole_arm(true, true, -1)
	var c: Dictionary = _whole_arm(false, false, -1)
	var d: Dictionary = _whole_arm(false, false, 0)
	var ran: bool = bool(a["ran"]) and bool(b["ran"]) and bool(c["ran"]) and bool(d["ran"])
	var ra: Array = a["rows"]
	var rb: Array = b["rows"]
	var rc: Array = c["rows"]
	var rd: Array = d["rows"]
	var why := "" if ran else "原生核不可用（四臂未跑）"
	var tag := "④ 整局 %d 敌 × %d 步（_gl._physics_process 直驱）" % [S4_N, S4_STEPS]
	_check(ran and ra.size() == S4_STEPS and (ra[0] as Array).size() == 8 + S4_N,
		tag + "：快照非空", why)
	var d0 := _rows_diff(ra, rb, WS_NAMES, 8)
	_check(ran and var_to_bytes(ra) == var_to_bytes(rb),
		tag + "：全开臂跑两次逐帧快照相同（台架确定性）", d0)
	var d1 := _rows_diff(ra, rc, WS_NAMES, 8)
	_check(ran and var_to_bytes(ra) == var_to_bytes(rc),
		tag + "：全开 vs 两个门关（flash_band_gate / tint_fused_gate）逐帧快照 var_to_bytes 全等", d1)
	var d2 := _rows_diff(rc, rd, WS_NAMES, 8)
	_check(ran and var_to_bytes(rc) == var_to_bytes(rd),
		tag + "：行消费内联（native_inline_override=-1）vs 行消费走原函数（=0）逐帧快照 var_to_bytes 全等", d2)
	var d3 := _rows_diff(ra, rd, WS_NAMES, 8)
	_check(ran and var_to_bytes(ra) == var_to_bytes(rd) and a["rng_end"] == c["rng_end"]
		and c["rng_end"] == d["rng_end"] and a["rng_end"] == b["rng_end"],
		tag + "：四条全开 vs 全关逐帧快照全等 ∧ 随机数终态哨兵相同（每步 randf 探针 + 收尾 randi）",
		"%s rng_end 全开=%s 复跑=%s 门关=%s 全关=%s" % [d3, str(a["rng_end"]), str(b["rng_end"]),
			str(c["rng_end"]), str(d["rng_end"])])
	print("INFO | ④ 收尾态（四臂）：state=%d/%d/%d/%d（PLAYING=%d） 玩家等级=%d/%d/%d/%d" % [int(a["state"]),
		int(b["state"]), int(c["state"]), int(d["state"]), int(GameConst.GameStatus.PLAYING),
		int((ra[S4_STEPS - 1] as Array)[4]), int((rb[S4_STEPS - 1] as Array)[4]),
		int((rc[S4_STEPS - 1] as Array)[4]), int((rd[S4_STEPS - 1] as Array)[4])])
	var cov: Dictionary = a["cov"]
	var keys: Array = ["elem_one", "elem_multi", "flash", "offscreen", "dead", "no_slot", "burn", "chill",
		"freeze", "shock", "supercon", "knock"]
	var parts: Array[String] = []
	var bad := ""
	for k in keys:
		var n := int(cov[k])
		parts.append("%s=%d" % [String(k), n])
		if n <= 0:
			bad += String(k) + " "
	print("INFO | ④ 覆盖计数（全开臂，敌步）：" + "  ".join(parts))
	_check(bad == "", "④ 覆盖对账：单状态位 / 两种以上状态位同时为真（含融化、冻结、超导反应后）/ 受击闪白 / 出屏 / 死亡敌 / 无槽敌 / 击退中 都出现",
		"缺：" + bad)


# ══ ⑤ 源级锚与改动 4 ════════════════════════════════════════════════════════

func _s5_src() -> void:
	var es := _src(ENEMY_SOURCE)
	var fs := _src(FACADE_SOURCE)
	_check(es.count("static var flash_band_gate: bool = true") == 1
			and es.count("static var tint_fused_gate: bool = true") == 1,
		"源级锚：两个回滚开关声明在位（默认开）")
	_check(es.count("if flash_band_gate and p_tex_path == 1 and p_amount > 0.0 and _flash_tex_on") == 1
			and es.count("if tint_fused_gate and visual_write_merge and p_sig == 0 and _cast_glow <= 0.0") == 1,
		"源级锚：受击闪白带门早退、染色融合门两处门在位")
	_check(es.count("\n\t_tick_status_fx(p_game_delta)\n") == 1
			and es.count("_apply_flash(clampf(_flash_left / FLASH_TIME, 0.0, 1.0))") == 1
			and es.count("\n\t_apply_body_tint(p_game_delta)\n") == 1,
		"源级锚：_tick_visual / _tick_fade_flash 原路径未动（不带下传参数）")
	_check(fs.count("_wb_index") == 0, "改动 4：门面源码不再出现 _wb_index（声明 / clear / 写点全删）")
	_check(es.count("var sim_row: int = -1") == 1 and fs.count(".sim_row = i") == 1
			and fs.count(".sim_row = -1") == 1,
		"改动 4：sim_row 声明（enemy.gd）与门面两处写点（_cache_step_output 置行号 / _unregister 清 -1）保留")
	_check(fs.count("func _consume_row(p_en: Enemy, p_player: Node2D) -> void:") == 1
			and fs.count("_consume_row(p_en, p_player)") == 1,
		"改动 2：_consume_row 原函数保留，consume_step_output 仍在调（混合槽臂）")
	_check(fs.count("var enemy := actives[eidx] as Enemy") == 1
			and fs.count("p_gl.spawner.active[eidx]") == 0 and fs.count("var eidx := actives.size() - 1") == 1,
		"改动 2：反向循环取敌与长度改用循环上方已有的局部 actives")
	# 行消费内联的结构同源：内联段与 _consume_row 函数体逐行同文（刺激覆盖不到的脏位支也由此覆盖）
	var fb := _func_lines(fs, "func _consume_row(p_en: Enemy, p_player: Node2D) -> void:")
	var tb := _func_lines(fs, "func tick_playing(p_gl: GameLoop, p_gd: float) -> void:")
	var last_row := "_last_player_pos = _wb_last_a[i] if _wb_last_valid_a[i] != 0 else Vector2.INF"
	_check(fb.size() > 20 and tb.size() > 20
			and _section_text(fb, "var dirty := _wb_dirty_a[i]", "p_en." + last_row, "p_en.", "enemy.")
			== _section_text(tb, "var dirty := _wb_dirty_a[i]", "enemy." + last_row, "", ""),
		"源级锚：行消费内联的脏位写回段与 _consume_row 函数体逐行同文（只差 p_en. → enemy. 与缩进）")
	_check(_section_text(fb, "var sanctuary := false",
			"p_en._contact_player.take_contact_damage(p_en.contact_dmg * p_en._affix_dmg_mult)",
			"p_player", "pplayer").replace("p_en.", "enemy.")
			== _section_text(tb, "var sanctuary := false",
			"enemy._contact_player.take_contact_damage(enemy.contact_dmg * enemy._affix_dmg_mult)", "", ""),
		"源级锚：接触旗支（贴脸豁免判定 + 照常结算）与 _consume_row 逐行同文（只差 p_en. → enemy. / p_player → pplayer / 缩进）")
	var ok := _count_l(fb, "return", true) == 2
	var miss := "" if ok else "_consume_row 的两处 return（slot 守卫 / 接触旗守卫）；"
	for a in [
		[tb, "if has_events:", false], [tb, "for ev in _pending_events.get(slot, []):", false],
		[tb, 'if String(ev.get("type", "")) == "volatile_explode" and not enemy.dead:', false],
		[tb, "enemy._explode(pplayer)", false], [tb, "if radial:", false],
		[tb, "if has_contact and _pending_contact.has(slot) and pplayer != null and pplayer is Player:", false],
		[tb, "(pplayer as Player).take_contact_damage(_pending_contact[slot] * enemy._affix_dmg_mult)", false],
		[tb, "if enemy._hit_area != null and enemy._contact_player != null \\", false],
		[tb, "and is_instance_valid(enemy._contact_player):", false],
		[tb, "if slot >= 0 and bridge:", false], [tb, "var i := enemy.sim_row", false],
		[tb, "var pplayer: Node2D = null", true], [tb, "var bridge := _bridge_on", true],
		[tb, "var has_events := _has_events", false], [tb, "var has_contact := _has_contact", false],
		[tb, "var radial := Enemy.CONTACT_RADIAL", false], [tb, "pplayer = pnode if pnode_ok else null", false],
		[fb, "if slot < 0 or not _bridge_on:", false], [fb, "if _has_events:", false],
		[fb, 'if String(ev.get("type", "")) == "volatile_explode" and not p_en.dead:', false],
		[fb, "p_en._explode(p_player)", false], [fb, "if Enemy.CONTACT_RADIAL:", false],
		[fb, "if _has_contact and _pending_contact.has(slot) and p_player != null and p_player is Player:", false],
		[fb, "(p_player as Player).take_contact_damage(_pending_contact[slot] * p_en._affix_dmg_mult)", false],
		[fb, "if p_en._hit_area == null or p_en._contact_player == null \\", false],
		[fb, "or not is_instance_valid(p_en._contact_player):", false],
	]:
		if _count_l(a[0], a[1], bool(a[2])) != 1:
			ok = false
			miss += String(a[1]).left(44) + "；"
	_check(ok, "源级锚：事件重放 / 径向接触支 / 接触旗守卫（守卫条件取反、return 改成块）/ 步内常量提升的锚行各恰 1 处", miss)


# func 头行起到下一个函数头之前的函数体行（去行首制表符）
func _func_lines(p_src: String, p_head: String) -> PackedStringArray:
	var out := PackedStringArray()
	var on := false
	for ln in p_src.split("\n"):
		var t := ln.strip_edges(true, false)
		if not on:
			if t == p_head:
				on = true
			continue
		if t.begins_with("func ") or t.begins_with("static func "):
			break
		out.append(t)
	return out


# p_from 行（含）到 p_to 行（含）的函数体切片：逐行 p_a → p_b 替换后以换行拼接；止行匹配的是替换前的原行
func _section_text(p_lines: PackedStringArray, p_from: String, p_to: String, p_a: String, p_b: String) -> String:
	var out := PackedStringArray()
	var on := false
	for t in p_lines:
		if not on and t != p_from:
			continue
		on = true
		out.append(t.replace(p_a, p_b) if p_a != "" else t)
		if t == p_to:
			return "\n".join(out)
	return "\n".join(out) + "\n<<未找到止行：" + p_to + ">>"


func _count_l(p_lines: PackedStringArray, p_line: String, p_prefix: bool = false) -> int:
	var n := 0
	for t in p_lines:
		if t == p_line or (p_prefix and t.begins_with(p_line)):
			n += 1
	return n
