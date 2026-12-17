# tests/qa_r303_f4_indep_cases.gd —— R303 F4 独立测试用例体（入口运行时加载）。
# 与实施方套件（qa_r303_f4_enemypack）相互独立：刺激序列、种子、布局、比较字段全部另写。
#  A 整局多臂对拍：9 臂（预热 + 全开×2 + 全关 + 只开受击闪白早退 + 只开染色融合门 + 只开行消费内联
#    + 快路径隔离两臂）× 600 步 × 24 敌，_gl._physics_process 直驱；每步对全部敌人逐项快照
#   （var_to_bytes 全等，浮点不设容差）+ 每步 randf 探针 + 收尾 randi 哨兵；前半程接触旗臂、
#    后半程核内径向臂。
#  B 受击闪白专项：同一批敌连续受击（首次起闪 → 同档续闪多步 → 强→弱换档 → 弱→强换档 → 窗末恢复），
#    贴图路径（本体镜像在册）/ 材质路径（flash_amount）/ 保帧开 / 满载门开 / FLASH_TEX=false 白乘
#    各一组；volatile 受击窗内变脸续闪组；另加 FlashProbeEnemy 计数探针证明开门时有调用满足门
#    条件（早退非空转）。
#  C 行消费内联专项：native_inline_override 1/0/-1 三臂 × 门面直驱；dirty 混合 / 死亡敌 / 出屏敌 /
#    混合槽（半满）/ 接触旗（贴脸豁免 + 照常结算）前半程、核内径向后半程。
#  D 染色与状态特效专项：无元素 / 单状态位 / 两元素反应后 / 施法蓄能 / 受击闪烁 / 狂暴 / 读条 /
#    冻结寒滞，保帧开（表现节拍降频）与关各一组；tint_fused_gate 开 / 关两臂；门内步数计数 > 0。
#  E 池复用：臂内真走敌池借还周转（归还含闪白窗在身的敌 → 再取出复用 → 再受击 / 再染色），
#    臂起点把空闲栈整体借出并归零上家表现残留（两臂同起点），臂内复用残留不归零（真复用场景）。
#  F 既有契约：四条全开时 sim_row 声明 / 写点 / 行映射契约成立，注销清 -1；_wb_index 不出现。
# 台架确定性：引擎回调全树冻结、墙钟源钉死（结算队列时间闸 / SfxBank / 烘焙线程 / 降载档）、
# 熵源钉种（全局 rng 每臂一钉、relic_handler / card_generator / enemy_spawner 局部 rng）、
# uid 计数器与帧号每臂复位、官方 _reset_run_state 每臂同一重置点。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const ENEMY_SOURCE := "res://scripts/entities/enemy/enemy.gd"
const FACADE_SOURCE := "res://scripts/core/enemy_sim_facade.gd"
const DT := 1.0 / 60.0
const A_STEPS := 600
const A_N := 24
const B_STEPS := 150
const C_STEPS := 240
const C_N := 17
const D_STEPS := 300
const E_PH1 := 70
const E_PH2 := 70
const E_PH3 := 40
const E_N1 := 8
const E_N2 := 4
const F_STEPS := 120
const RNG_WHOLE := 5154001                 # A/E 整局臂开局钉一次（步内不再重置——消耗差由每步 randf 探针暴露）
const RNG_ENTROPY := 5154002               # relic_handler / card_generator / enemy_spawner 局部 rng 钉种
const RNG_STEP := 5154003                  # B/C/D 每步推进前重置
const RNG_INIT := 5154004                  # 建敌前重置
const POOL_CAP_QA := 1024
const POOL_META_FREE := &"_object_pool_in_free_list"
const CENTER := Vector2(360.0, 640.0)
const POS_OUT := Vector2(-420.0, -420.0)
const UID_A := 5156000
const UID_B := 5156100
const UID_C := 5156200
const UID_D := 5156300
const UID_E := 5156400
const UID_F := 5156500
const FRAME_A := 5157000
const FRAME_C := 5157100
const FRAME_E := 5157200
const FRAME_F := 5157300
const EXPECTED_TOTAL := 54

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _completed: bool = false
var _gl: GameLoop = null
var _saved: Dictionary = {}
var _tallies: Array = []
var _held: Array[Node] = []
var _live: Array[Enemy] = []
var _tex_tok: Dictionary = {}
var _v: Array = []
var _cov: Dictionary = {}


# B 段早退计数探针：门条件逐条复算（与生产门同一组条件），只为证明「开门时有调用满足门条件」。
class FlashProbeEnemy:
	extends Enemy
	var af_calls: int = 0
	var af_gate: int = 0

	func _apply_flash(p_amount: float, p_tex_path: int = -1) -> void:
		af_calls += 1
		if p_tex_path == 1 and p_amount > 0.0 and _flash_tex_on \
				and _flash_tex_strong == (p_amount >= 0.5) \
				and _sprite != null and _sprite.texture == _flash_tex_last \
				and FLASH_TEX and flash_write_dedupe and flash_same_tex_skip \
				and not TexBucketHost.shortcircuit_place:
			af_gate += 1
		super._apply_flash(p_amount, p_tex_path)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(5154999)
	_save_statics()
	await _boot()
	_sec("A 整局多臂对拍（9 臂 × %d 步 × %d 敌）" % [A_STEPS, A_N], 12, _a_sec)
	_sec("B 受击闪白专项（6 组 × %d 步）" % B_STEPS, 19, _b_sec)
	_sec("C 行消费内联专项（2 组 × 4 臂 × %d 步 × %d 敌）" % [C_STEPS, C_N], 10, _c_sec)
	_sec("D 染色与状态特效专项（2 组 × 3 臂 × %d 步 × 6 敌）" % D_STEPS, 5, _d_sec)
	_sec("E 池复用（3 臂 × %d 步）" % (E_PH1 + E_PH2 + E_PH3), 4, _e_sec)
	_sec("F 既有契约（sim_row，四条全开）", 4, _f_sec)
	await _cleanup()
	_z_guard()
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
		"deep_override": PerfGovernor.deep_override,
		"load_tier_override": PerfGovernor.load_tier_override,
		"shortcircuit_place": TexBucketHost.shortcircuit_place,
		"grid_hit_override": GameLoop.grid_hit_override,
		"sim30_override": GameLoop.sim30_override,
		"sim30_enabled": GameLoop.SIM_30HZ_ENABLED,
		"uid_counter": GameConst._uid_counter,
		"frame_stamp": GameConfig.frame_stamp,
		"perf_processing": PerfGovernor.is_processing(),
		"debug_processing": DebugStats.is_processing(),
		"time_gate_override": DamagePipeline.time_gate_override,
		"bake_thread_override": TextureFactory.bake_thread_override,
		"proj_facade": ProjSimFacade.instance,
		"dmg_facade": DamageSimFacade.instance,
		"sfx_players": SfxBank.I._players.duplicate() if SfxBank.I != null else {},
		"advance_blocked": _gl.wave_director.advance_blocked if _gl != null else false,
		"enemy_cap": -1,
	}


func _restore_statics() -> void:
	Enemy.flash_band_gate = bool(_saved["flash_band_gate"])
	Enemy.tint_fused_gate = bool(_saved["tint_fused_gate"])
	Enemy.present_fast_override = int(_saved["present_fast_override"])
	Enemy.fullload_override = int(_saved["fullload_override"])
	Enemy.visual_write_merge = bool(_saved["visual_write_merge"])
	Enemy.sfx_q_passdown = bool(_saved["sfx_q_passdown"])
	Enemy.visual_stride_override = int(_saved["visual_stride_override"])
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
	PerfGovernor.deep_override = int(_saved["deep_override"])
	PerfGovernor.load_tier_override = int(_saved["load_tier_override"])
	TexBucketHost.shortcircuit_place = bool(_saved["shortcircuit_place"])
	GameLoop.grid_hit_override = int(_saved["grid_hit_override"])
	GameLoop.sim30_override = int(_saved["sim30_override"])
	GameLoop.SIM_30HZ_ENABLED = bool(_saved["sim30_enabled"])
	GameConst._uid_counter = int(_saved["uid_counter"])
	GameConfig.frame_stamp = int(_saved["frame_stamp"])
	PerfGovernor.set_process(bool(_saved["perf_processing"]))
	DebugStats.set_process(bool(_saved["debug_processing"]))
	DamagePipeline.time_gate_override = int(_saved["time_gate_override"])
	TextureFactory.bake_thread_override = int(_saved["bake_thread_override"])
	ProjSimFacade.instance = _saved["proj_facade"]
	DamageSimFacade.instance = _saved["dmg_facade"]
	if SfxBank.I != null:
		SfxBank.I._players = _saved["sfx_players"]
	if _gl != null:
		_gl.wave_director.advance_blocked = bool(_saved["advance_blocked"])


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
	_gl.name = "R303F4IndepGameLoop"
	_gl.state = GameConst.GameStatus.MENU
	if SfxBank.I != null:
		SfxBank.I._players = {}               # play() 直接返回：墙钟节流 + 全局随机数消耗一并消失
	DamagePipeline.time_gate_override = 0      # 结算队列时间闸不按墙钟
	TextureFactory.bake_thread_override = 0    # 贴图烘焙不等线程（无头下本来不开）
	PerfGovernor.load_tier_override = 0        # 降载档位钉 0（自动档读墙钟 EMA）
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	_freeze_tree(_gl)
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.input_enabled = false
	_gl.player.global_position = CENTER
	if _gl.pools.has(&"enemy"):
		var epool := _gl.pools[&"enemy"] as EnemyPool
		_saved["enemy_cap"] = epool._capacity
		epool._capacity = POOL_CAP_QA


func _freeze_tree(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_tree(c)


func _cleanup() -> void:
	if _gl == null:
		_restore_statics()
		return
	_gl.state = GameConst.GameStatus.MENU
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	if int(_saved["enemy_cap"]) >= 0:
		(_gl.pools[&"enemy"] as EnemyPool)._capacity = int(_saved["enemy_cap"])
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


func _release_enemy(p_e: Node) -> void:
	# 已被游戏链归还（在空闲栈内）的不再归还——池对重复归还会报错并拒绝
	if p_e == null or not is_instance_valid(p_e):
		return
	if bool(p_e.get_meta(POOL_META_FREE, false)):
		return
	_live.erase(p_e)
	(p_e as Enemy).dead = true
	(_gl.pools[&"enemy"] as EnemyPool).release(p_e)


func _pool_hold() -> void:
	# 敌池空闲栈整体借出：本臂取件走容量内懒增长，上一臂留在池对象上的残留进不了本臂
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


func _normalize_held() -> void:
	# 归还不清的表现残留（_flash_tex_last / _vis_n / _vis_accum / _tint_valid）在臂起点归零——
	# 两臂同一池起点；臂内借还周转产生的复用残留不归零（真复用场景）
	for n in _held:
		var e := n as Enemy
		if e != null and is_instance_valid(e):
			e._flash_tex_last = null
			e._vis_n = 0
			e._vis_accum = 0.0
			e._tint_valid = false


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
	_gl.spawner.active.append(e)
	return e


func _mk_fresh(p_id: StringName, p_probe: bool = false) -> Enemy:
	var e: Enemy = FlashProbeEnemy.new() if p_probe else Enemy.new()
	tree.get_root().add_child(e)
	seed(RNG_INIT)
	e.spawn(_fixture_data(p_id), 1, 0)
	e.global_position = CENTER
	return e


func _hit(p_e: Enemy, p_dmg: float = 1.0) -> void:
	if p_e == null or p_e.dead or not is_instance_valid(p_e):
		return
	var r := DamageResult.new()
	r.target_uid = p_e.uid
	r.final_value = p_dmg
	r.pos = p_e.global_position + Vector2(12.0, -5.0)
	p_e.take_result(r)


func _step_fast(p_e: Enemy) -> void:
	# 快路径推进一步（步内常量按 tick_playing 口径每步算一次）
	var fl := Enemy.fullload_dim()
	var q := Enemy._state_fx_q()
	var pn: Node2D = p_e._player()
	var ok := pn != null and is_instance_valid(pn)
	var ppos: Vector2 = pn.global_position if ok else Vector2.ZERO
	p_e._present_fast(DT, 1 if PerfGovernor.boost_mode() else 0, 1 if fl else 0, ok, ppos, fl, q)


# ══ 快照与比较 ═══════════════════════════════════════════════════════════

func _tok(p_t: Variant) -> int:
	if p_t == null:
		return -1
	if not _tex_tok.has(p_t):
		_tex_tok[p_t] = _tex_tok.size()
	return int(_tex_tok[p_t])


func _sv(p_val: Variant) -> void:
	_v.append(p_val)


func _eq(p_x: Variant, p_y: Variant) -> bool:
	if p_x == p_y:
		return true
	return p_x is float and p_y is float and is_nan(p_x) and is_nan(p_y)


func _show(p_v: Variant) -> String:
	if p_v is float:
		return PackedFloat64Array([p_v]).to_byte_array().hex_encode()
	return str(p_v).left(96)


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


func _fxvis(p_e: Enemy) -> Array:
	# 状态特效子件可见性（8 个整数——可见件数；位置 / 染色全包由 D 段比）
	var n_flames := 0
	for f in p_e._burn_flames:
		if (f as Node2D).visible:
			n_flames += 1
	var n_shards := 0
	for s in p_e._frost_shards:
		if (s as Node2D).visible:
			n_shards += 1
	var n_arcs := 0
	for a in p_e._shock_arcs:
		if (a as Node2D).visible:
			n_arcs += 1
	var n_mist := 0
	for m in p_e._super_mist:
		if (m as Node2D).visible:
			n_mist += 1
	return [n_flames, n_shards, n_arcs, n_mist,
		1 if (p_e._burn_ember != null and p_e._burn_ember.visible) else 0,
		1 if (p_e._frost_ring != null and p_e._frost_ring.visible) else 0,
		1 if (p_e._shock_bolt != null and p_e._shock_bolt.visible) else 0,
		1 if (p_e._shock_impact != null and p_e._shock_impact.visible) else 0]


func _wsnap(p_e: Enemy, p_fac: EnemySimFacade, p_cov: Dictionary) -> Array:
	# 整局面 / 行消费 / 池复用共用快照：表现成员 + 行消费写回镜像 + 门面输出位
	_v = []
	var sig := _elem_sig(p_e)
	var n_bits := 0
	for b in range(5):
		if sig & (1 << b) != 0:
			n_bits += 1
	if n_bits == 1:
		p_cov["elem_one"] = int(p_cov.get("elem_one", 0)) + 1
	elif n_bits >= 2:
		p_cov["elem_multi"] = int(p_cov.get("elem_multi", 0)) + 1
	if sig & 1 != 0:
		p_cov["burn"] = int(p_cov.get("burn", 0)) + 1
	if sig & 2 != 0:
		p_cov["chill"] = int(p_cov.get("chill", 0)) + 1
	if sig & 4 != 0:
		p_cov["freeze"] = int(p_cov.get("freeze", 0)) + 1
	if sig & 8 != 0:
		p_cov["shock"] = int(p_cov.get("shock", 0)) + 1
	if sig & 16 != 0:
		p_cov["supercon"] = int(p_cov.get("supercon", 0)) + 1
	if p_e._flash_left > 0.0:
		p_cov["flash"] = int(p_cov.get("flash", 0)) + 1
	if p_e.knock_vel != Vector2.ZERO:
		p_cov["knock"] = int(p_cov.get("knock", 0)) + 1
	if p_e.dead:
		p_cov["dead"] = int(p_cov.get("dead", 0)) + 1
	if not p_e.VIS_CULL_RECT.has_point(p_e.global_position):
		p_cov["offscreen"] = int(p_cov.get("offscreen", 0)) + 1
	var ring: Telegraph.TelegraphCircle = p_e._fuse_ring
	var i := p_e.sim_row
	var dirty := -1
	if i >= 0 and i < p_fac._wb_dirty_a.size():
		dirty = p_fac._wb_dirty_a[i]
		if dirty == 0:
			p_cov["dirty_zero"] = int(p_cov.get("dirty_zero", 0)) + 1
		if dirty <= 1:
			p_cov["dirty_posonly"] = int(p_cov.get("dirty_posonly", 0)) + 1
		else:
			p_cov["dirty_plus"] = int(p_cov.get("dirty_plus", 0)) + 1
	var radial_pending := false
	if p_e.sim_slot >= 0:
		radial_pending = p_fac._pending_contact.has(p_e.sim_slot)
	if radial_pending:
		p_cov["radial_pending"] = int(p_cov.get("radial_pending", 0)) + 1
	var contact := p_e._contact_player == _gl.player
	if contact:
		p_cov["contact"] = int(p_cov.get("contact", 0)) + 1
	var sp: Sprite2D = p_e._sprite
	var mat: Variant = p_e._material.get_shader_parameter(&"flash_amount") if p_e._material != null else null
	_sv(p_e.hp)
	_sv(p_e.global_position)
	_sv(1 if p_e.dead else 0)
	_sv(1 if p_e.visible else 0)
	_sv(1 if sp.visible else 0)
	_sv(p_e.modulate)
	_sv(sp.modulate)
	_sv(sp.self_modulate)
	_sv(p_e._anim_t)
	_sv(p_e._face_state)
	_sv(p_e._flash_left)
	_sv(1 if p_e._flash_tex_on else 0)
	_sv(1 if p_e._flash_tex_strong else 0)
	_sv(_tok(p_e._flash_tex_last))
	_sv(_tok(sp.texture))
	_sv(1 if sp.material == p_e._material else 0)
	_sv(1 if sp.material == null else 0)
	_sv(p_e._tint_last)
	_sv(1 if p_e._tint_valid else 0)
	_sv(sig)
	_sv(p_e._sfx_sig)
	_sv(p_e._sfx_write_left)
	_sv(p_e._sfx_accum)
	_sv(mat)
	_sv(p_e.knock_vel)
	_sv(p_e.ext_slow_left)
	_sv(p_e.ext_slow_mult)
	_sv(p_e.fuse_mark_left)
	_sv(p_e.fuse_detonate_guard_left)
	_sv(p_e.charge_gain_cd_left)
	_sv(p_e.detonate_icd_left)
	_sv(p_e._reflect_cd)
	_sv(1 if p_e._fuse_armed else 0)
	_sv(p_e._fuse_left)
	_sv(1 if (ring != null and ring.visible) else 0)
	_sv(ring.progress if ring != null else -1.0)
	_sv(p_e._dash_state)
	_sv(p_e._dash_left)
	_sv(p_e._dash_dir)
	_sv(p_e._player_vel_est)
	_sv(p_e._last_player_pos)
	_sv(p_e.sim_slot)
	_sv(1 if p_e.sim_full else 0)
	_sv(p_e.sim_row)
	_sv(dirty)
	_sv(1 if contact else 0)
	_sv(1 if radial_pending else 0)
	_sv(p_e._vis_n)
	_sv(p_e._vis_accum)
	_sv(1 if p_e._mm_on else 0)
	_sv(p_e._hit_jolt_left)
	_sv(p_e._wobble_left)
	_sv(p_e._spawn_left)
	_sv(p_e._fade_left)
	_sv(_fxvis(p_e))
	return _v


const WS_NAMES: Array[String] = ["hp", "global_position", "dead", "visible(根)", "_sprite.visible",
	"modulate(根)", "_sprite.modulate", "_sprite.self_modulate", "_anim_t", "_face_state",
	"_flash_left", "_flash_tex_on", "_flash_tex_strong", "_flash_tex_last·贴图令牌",
	"_sprite.texture·贴图令牌", "材质==_material", "材质==null", "_tint_last", "_tint_valid",
	"元素状态位", "_sfx_sig", "_sfx_write_left", "_sfx_accum", "flash_amount", "knock_vel",
	"ext_slow_left", "ext_slow_mult", "fuse_mark_left", "fuse_detonate_guard_left",
	"charge_gain_cd_left", "detonate_icd_left", "_reflect_cd", "_fuse_armed", "_fuse_left",
	"引信环可见", "引信环进度", "_dash_state", "_dash_left", "_dash_dir", "_player_vel_est",
	"_last_player_pos", "sim_slot", "sim_full", "sim_row", "dirty", "接触旗==玩家",
	"径向接触批含槽", "_vis_n", "_vis_accum", "_mm_on", "_hit_jolt_left", "_wobble_left",
	"_spawn_left", "_fade_left", "状态特效子件可见数"]


func _fsnap(p_e: Enemy) -> Array:
	# ① 受击闪白：贴图 / 所在桶 / 镜像登记键 / modulate / 材质引用 / _flash_* / 衰减计时
	_v = []
	var host := p_e.bucket_host as TexBucketHost
	var mir: Variant = host.mirror_tex_of(p_e) if host != null else null
	var mat: Variant = p_e._material.get_shader_parameter(&"flash_amount") if p_e._material != null else null
	var spar: Node = p_e._sprite.get_parent()
	_sv(p_e._flash_left)
	_sv(1 if p_e._flash_tex_on else 0)
	_sv(1 if p_e._flash_tex_strong else 0)
	_sv(_tok(p_e._flash_tex_last))
	_sv(_tok(p_e._sprite.texture))
	_sv(p_e._sprite.modulate)
	_sv(p_e._sprite.self_modulate)
	_sv(p_e.modulate)
	_sv(1 if p_e._sprite.visible else 0)
	_sv(1 if p_e._sprite.material == p_e._material else 0)
	_sv(1 if p_e._sprite.material == null else 0)
	_sv(1 if spar == p_e else 0)
	_sv(1 if p_e._mm_on else 0)
	_sv(_tok(mir))
	_sv(p_e._face_state)
	_sv(String(p_e._body_kind))
	_sv(1 if p_e._body_angry else 0)
	_sv(p_e._anim_t)
	_sv(p_e.global_position)
	_sv(p_e._sfx_sig)
	_sv(p_e._sfx_write_left)
	_sv(p_e._sfx_accum)
	_sv(mat)
	_sv(1 if p_e._fuse_armed else 0)
	_sv(p_e._fuse_left)
	_sv(p_e._blink_state)
	_sv(p_e._blink_left)
	return _v


const FS_NAMES: Array[String] = ["_flash_left", "_flash_tex_on", "_flash_tex_strong",
	"_flash_tex_last·贴图令牌", "_sprite.texture·贴图令牌", "_sprite.modulate",
	"_sprite.self_modulate", "modulate(根)", "_sprite.visible", "材质==_material", "材质==null",
	"sprite 父==敌", "_mm_on", "镜像登记键·贴图令牌", "_face_state", "_body_kind", "_body_angry",
	"_anim_t", "global_position", "_sfx_sig", "_sfx_write_left", "_sfx_accum", "flash_amount",
	"_fuse_armed", "_fuse_left", "_blink_state", "_blink_left"]


func _tsnap(p_e: Enemy) -> Array:
	# ② 染色与状态特效：全量子件包（位置 / 染色 / 可见性）+ 染色缓存 + 各状态计时
	_v = []
	_sv(p_e.global_position)
	_sv(p_e.hp)
	_sv(p_e._anim_t)
	_sv(p_e._hit_jolt_left)
	_sv(p_e._wobble_left)
	_sv(p_e._spawn_left)
	_sv(p_e._fade_left)
	_sv(p_e._flash_left)
	_sv(1 if p_e._flash_tex_on else 0)
	_sv(1 if p_e._flash_tex_strong else 0)
	_sv(_tok(p_e._flash_tex_last))
	_sv(_tok(p_e._sprite.texture))
	_sv(1 if p_e._sprite.material == p_e._material else 0)
	_sv(p_e._sfx_accum)
	_sv(p_e._sfx_write_left)
	_sv(p_e._sfx_sig)
	_sv(p_e._face_state)
	_sv(String(p_e._body_kind))
	_sv(p_e._red_tint_left)
	_sv(1 if p_e._enrage_done else 0)
	_sv(p_e._cast_glow)
	_sv(p_e._blink_state)
	_sv(p_e._blink_left)
	_sv(p_e._tint_last)
	_sv(1 if p_e._tint_valid else 0)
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


const TS_NAMES: Array[String] = ["global_position", "hp", "_anim_t", "_hit_jolt_left",
	"_wobble_left", "_spawn_left", "_fade_left", "_flash_left", "_flash_tex_on",
	"_flash_tex_strong", "_flash_tex_last·贴图令牌", "_sprite.texture·贴图令牌", "材质==_material",
	"_sfx_accum", "_sfx_write_left", "_sfx_sig", "_face_state", "_body_kind", "_red_tint_left",
	"_enrage_done", "_cast_glow", "_blink_state", "_blink_left", "_tint_last", "_tint_valid",
	"_shock_arc_left", "_shock_arc_cd", "_arc_pattern_idx", "_shock_bolt_left", "_shock_bolt_cd",
	"transform.x", "transform.y", "transform.origin", "_sprite.self_modulate", "_sprite.modulate",
	"modulate(根)", "flash_amount"]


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


func _rows_diff(p_a: Array, p_b: Array, p_names: Array, p_head: int) -> String:
	if p_a.size() != p_b.size():
		return "步数 %d / %d" % [p_a.size(), p_b.size()]
	for s in range(p_a.size()):
		var ra: Array = p_a[s]
		var rb: Array = p_b[s]
		if var_to_bytes(ra) == var_to_bytes(rb):
			continue
		if ra.size() != rb.size():
			return "第 %d 步 行长度 %d / %d" % [s, ra.size(), rb.size()]
		for h in range(p_head):
			if not _eq(ra[h], rb[h]):
				return "第 %d 步 行首项 %d：%s / %s" % [s, h, _show(ra[h]), _show(rb[h])]
		for i in range(p_head, ra.size()):
			var sa: Array = ra[i]
			var sb: Array = rb[i]
			if var_to_bytes(sa) == var_to_bytes(sb):
				continue
			if sa.size() != sb.size():
				return "第 %d 步 敌 %d 快照长度 %d / %d" % [s, i - p_head, sa.size(), sb.size()]
			for k in range(sa.size()):
				var va: Variant = sa[k]
				var vb: Variant = sb[k]
				if _eq(va, vb):
					continue
				var fn := String(p_names[k]) if k < p_names.size() else "#%d" % k
				if va is Array and vb is Array:
					for m in range(mini((va as Array).size(), (vb as Array).size())):
						if not _eq((va as Array)[m], (vb as Array)[m]):
							return "第 %d 步 敌 %d 字段 %s[%d]：%s / %s" % [s, i - p_head, fn, m,
								_show((va as Array)[m]), _show((vb as Array)[m])]
				return "第 %d 步 敌 %d 字段 %s：%s / %s" % [s, i - p_head, fn, _show(va), _show(vb)]
			return "第 %d 步 敌 %d：逐项相等但字节不同（-0.0 / NaN 位型）" % [s, i - p_head]
	return ""


func _cov_hit(p_key: String, p_on: bool) -> void:
	if p_on:
		_cov[p_key] = int(_cov.get(p_key, 0)) + 1


func _cov_report(p_keys: Array, p_src: Dictionary) -> String:
	var missing: Array[String] = []
	var parts: Array[String] = []
	for k in p_keys:
		var n := int(p_src.get(k, 0))
		parts.append("%s=%d" % [String(k), n])
		if n <= 0:
			missing.append(String(k))
	print("INFO | 覆盖计数：" + "  ".join(parts))
	return "" if missing.is_empty() else "缺：" + "、".join(missing)


func _src(p_path: String) -> String:
	var f := FileAccess.open(p_path, FileAccess.READ)
	var t := f.get_as_text().replace("\r\n", "\n") if f != null else ""
	if f != null:
		f.close()
	return t


# ══ A 整局多臂对拍 ═══════════════════════════════════════════════════════

const A_KINDS: Array = [
	[&"E1_grunt", -1], [&"E2_runner", -1], [&"E3_bastion", -1], [&"E4_volatile", -1],
	[&"E24_rift_demon", -1], [&"E7_spitter", GameConst.EnemyBehavior.RANGED],
	[&"E29_longbowhawk", GameConst.EnemyBehavior.RANGED], [&"E26_shield_lancer", -1],
]


func _a_sec() -> void:
	var cfg_w := {"flash": true, "tint": true, "inline": -1}
	var cfg_a := {"flash": true, "tint": true, "inline": -1}
	var cfg_c := {"flash": false, "tint": false, "inline": 0}
	var cfg_d := {"flash": true, "tint": false, "inline": 0}
	var cfg_e := {"flash": false, "tint": true, "inline": 0}
	var cfg_f := {"flash": false, "tint": false, "inline": -1}
	var cfg_g := {"flash": true, "tint": false, "inline": -1}
	var cfg_h := {"flash": false, "tint": true, "inline": -1}
	_a_arm(cfg_w)                             # 预热臂（进程内一次性的懒建缓存先在这里发生）
	var ra: Dictionary = _a_arm(cfg_a)
	var rb: Dictionary = _a_arm(cfg_a)
	var rc: Dictionary = _a_arm(cfg_c)
	var rd: Dictionary = _a_arm(cfg_d)
	var re: Dictionary = _a_arm(cfg_e)
	var rf: Dictionary = _a_arm(cfg_f)
	var rg: Dictionary = _a_arm(cfg_g)
	var rh: Dictionary = _a_arm(cfg_h)
	var ran: bool = bool(ra["ran"]) and bool(rb["ran"]) and bool(rc["ran"]) and bool(rd["ran"]) \
		and bool(re["ran"]) and bool(rf["ran"]) and bool(rg["ran"]) and bool(rh["ran"])
	var wa: Array = ra["rows"]
	var wb2: Array = rb["rows"]
	var wc: Array = rc["rows"]
	var wd: Array = rd["rows"]
	var we: Array = re["rows"]
	var wf: Array = rf["rows"]
	var wg: Array = rg["rows"]
	var wh: Array = rh["rows"]
	var tag := "A 整局 %d 敌 × %d 步" % [A_N, A_STEPS]
	var head := 8
	_check(ran and wa.size() == A_STEPS and (wa[0] as Array).size() == head + A_N,
		tag + "：前置（原生核可用 ∧ 8 臂 × %d 步 × 每步行结构正确）" % A_STEPS,
		"" if ran else "原生核不可用")
	var d0 := _rows_diff(wa, wb2, WS_NAMES, head)
	_check(ran and var_to_bytes(wa) == var_to_bytes(wb2),
		tag + "：台架确定性门——全开臂跑两次逐帧快照相同", d0)
	var d1 := _rows_diff(wa, wc, WS_NAMES, head)
	_check(ran and var_to_bytes(wa) == var_to_bytes(wc),
		tag + "：四条全开 vs 四条全关 逐帧快照 var_to_bytes 全等", d1)
	var d2 := _rows_diff(wa, wd, WS_NAMES, head)
	_check(ran and var_to_bytes(wa) == var_to_bytes(wd),
		tag + "：只开受击闪白早退（flash_band_gate）vs 全关 逐帧快照全等", d2)
	var d3 := _rows_diff(wa, we, WS_NAMES, head)
	_check(ran and var_to_bytes(wa) == var_to_bytes(we),
		tag + "：只开染色融合门（tint_fused_gate）vs 全关 逐帧快照全等", d3)
	var d4 := _rows_diff(wc, wf, WS_NAMES, head)
	_check(ran and var_to_bytes(wc) == var_to_bytes(wf),
		tag + "：只开行消费内联（native_inline_override=-1）vs 全关 逐帧快照全等", d4)
	var d5 := _rows_diff(wa, wf, WS_NAMES, head)
	_check(ran and var_to_bytes(wa) == var_to_bytes(wf),
		tag + "：四条全开 vs 只开行消费内联 逐帧快照全等（表现两路径等价承重）", d5)
	var d6 := _rows_diff(wg, wf, WS_NAMES, head)
	_check(ran and var_to_bytes(wg) == var_to_bytes(wf),
		tag + "：快路径下隔离受击闪白门（只开闪白门+行消费内联）vs 只开行消费内联 全等", d6)
	var d7 := _rows_diff(wh, wf, WS_NAMES, head)
	_check(ran and var_to_bytes(wh) == var_to_bytes(wf),
		tag + "：快路径下隔离染色门（只开染色门+行消费内联）vs 只开行消费内联 全等", d7)
	var rng_ok: bool = int(ra["rng_end"]) == int(rb["rng_end"]) \
		and int(ra["rng_end"]) == int(rc["rng_end"]) and int(ra["rng_end"]) == int(rd["rng_end"]) \
		and int(ra["rng_end"]) == int(re["rng_end"]) and int(ra["rng_end"]) == int(rf["rng_end"]) \
		and int(ra["rng_end"]) == int(rg["rng_end"]) and int(ra["rng_end"]) == int(rh["rng_end"])
	_check(ran and rng_ok,
		tag + "：随机数终态哨兵——8 臂收尾 randi() 相同（每步 randf 探针已入行同比）",
		"rng_end=%s" % str(ra["rng_end"]))
	var cov: Dictionary = ra["cov"]
	var keys: Array = ["flash", "elem_one", "elem_multi", "burn", "chill", "freeze", "shock",
		"supercon", "knock", "dead", "offscreen", "contact", "radial_pending", "dirty_plus",
		"hp_drop"]
	var miss := _cov_report(keys, cov)
	_check(miss == "", tag + "：覆盖对账（受击闪白 / 单状态位 / 两种以上状态位 / 五种元素位 / 击退 / 死亡 / 出屏 / 接触旗 / 径向批 / 含其它脏位 / 玩家掉血 都出现）", miss)
	_check(ran and int(rc["state"]) == int(GameConst.GameStatus.PLAYING)
		and int(rf["state"]) == int(GameConst.GameStatus.PLAYING)
		and int((wc[A_STEPS - 1] as Array)[4]) == 1 and int((wf[A_STEPS - 1] as Array)[4]) == 1,
		tag + "：收尾态两代表臂仍 PLAYING ∧ 玩家未升级（局面未漂移）",
		"state=%s/%s" % [str(rc["state"]), str(rf["state"])])
	print("INFO | A 覆盖补充（全开臂）：dirty_posonly=%s dirty_zero=%s（dirty 恰为 0 的行数如实记录）"
		% [str(cov.get("dirty_posonly", 0)), str(cov.get("dirty_zero", 0))])


func _a_arm(p_cfg: Dictionary) -> Dictionary:
	Enemy.flash_band_gate = bool(p_cfg["flash"])
	Enemy.tint_fused_gate = bool(p_cfg["tint"])
	EnemySimFacade.native_inline_override = int(p_cfg["inline"])
	Enemy.present_fast_override = 1
	Enemy.visual_stride_override = 0
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = 0
	Enemy._fullload_latched = false
	Enemy._fx_quality_cache = 2
	Enemy.CONTACT_RADIAL = false
	PerfGovernor.boost_override = 0
	PerfGovernor.tier_override = -1
	PerfGovernor.load_tier_override = 0
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	DamagePipeline.time_gate_override = 0
	TextureFactory.bake_thread_override = 0
	if SfxBank.I != null:
		SfxBank.I._players = {}
	TexBucketHost.shortcircuit_place = false
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	if not fac.native_on():
		return {"ran": false, "rows": [], "rng_end": 0, "cov": {}, "state": -1}
	ProjSimFacade.instance = ProjSimFacade.new()
	DamageSimFacade.instance = null
	# 每臂同一重置点：官方重开清场序 + 固定局面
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
	_release_all_enemies()
	_pool_hold()
	_gl.player.hp = 1000000.0
	_gl.player.invuln_left = 0.0
	_gl.player.melee_sanctuary_r = 0.0
	_gl.player.global_position = CENTER
	_gl.player.xp_need = 1.0e15
	_gl.player.xp = 0.0
	_gl.player.level = 1
	GameConfig.frame_stamp = FRAME_A
	_gl.frame_stamp = FRAME_A
	GameConst._uid_counter = UID_A
	seed(RNG_WHOLE)
	_gl.relic_handler.rng.seed = RNG_ENTROPY
	_gl.card_generator.rng.seed = RNG_ENTROPY
	_gl.spawner.rng.seed = RNG_ENTROPY
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	var foes: Array[Node2D] = []
	for i in range(A_N):
		var k: Array = A_KINDS[i % A_KINDS.size()]
		var tg: int = GameConst.TAG_ELITE if i == A_N - 1 else 0
		var ang := TAU * float(i) / float(A_N)
		var rad := 60.0 + float(i % 7) * 32.0
		var pos := CENTER + Vector2.from_angle(ang) * rad
		if i == A_N - 3:
			pos = POS_OUT + Vector2(20.0, 40.0)
		elif i == A_N - 2:
			pos = Vector2(940.0, 1180.0)
		seed(RNG_INIT + i)
		var e := _spawn_enemy(k[0], pos, int(k[1]), tg, 6.0 + float(i % 6) * 4.0, 5000.0)
		foes.append(e)
		_gl.elemental.register_host(e)
	_gl.state = GameConst.GameStatus.PLAYING
	var cov: Dictionary = {}
	var rows: Array = []
	for f in range(A_STEPS):
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		var hp0: float = _gl.player.hp
		_a_stim(foes, f)
		if f == A_STEPS / 2:
			# 后半程：核内径向接触臂（豁免圈归零让伤害落地）
			Enemy.CONTACT_RADIAL = true
			_gl.player.melee_sanctuary_r = 0.0
		_gl._physics_process(DT)
		if _gl.player.hp < hp0:
			cov["hp_drop"] = int(cov.get("hp_drop", 0)) + 1
		var row: Array = [_gl.state, _gl.player.hp, _gl.player.invuln_left,
			_gl.player.global_position, _gl.player.level, _gl.player.xp,
			_gl.spawner.active.size(), randf()]
		for e2 in foes:
			row.append(_wsnap(e2 as Enemy, fac, cov))
		rows.append(row)
	var end_state: int = _gl.state
	_gl.state = GameConst.GameStatus.MENU
	var rng_end := randi() & 0xFFFF
	for e3 in foes:
		if is_instance_valid(e3):
			_gl.elemental.unregister_host(e3)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_pool_unhold()
	return {"ran": true, "rows": rows, "rng_end": rng_end, "cov": cov, "state": end_state}


func _a_stim(p_foes: Array, p_step: int) -> void:
	if p_step % 7 == 3:
		_hit(p_foes[(p_step / 7) % A_N] as Enemy)
	if p_step % 13 == 8:
		_hit(p_foes[(p_step / 13) % A_N] as Enemy)
	if p_step % 11 == 5:
		var kb := p_foes[(p_step / 11) % A_N] as Enemy
		if not kb.dead:
			kb.knockback(Vector2(140.0, -70.0) if (p_step / 11) % 2 == 0 else Vector2(-90.0, 110.0))
	if p_step == 90:
		var fm := p_foes[3] as Enemy
		if not fm.dead:
			fm.apply_fuse_mark(2.0)
	if p_step == 100:
		var es := p_foes[5] as Enemy
		if not es.dead:
			es.ext_slow_mult = 0.5
			es.ext_slow_left = 1.0
	if p_step == 50:
		_gl.elemental.apply_attach(p_foes[0], GameConst.Element.FIR, 120.0, {})
	if p_step == 120 or p_step == 200:
		_gl.elemental.apply_attach(p_foes[0], GameConst.Element.ICE, 120.0, {})
	if p_step == 260:
		_gl.elemental.apply_attach(p_foes[0], GameConst.Element.LTG, 60.0, {})
	if p_step == 330 or p_step == 331:
		_gl.elemental.apply_attach(p_foes[1], GameConst.Element.FIR, 60.0, {})
		_gl.elemental.apply_attach(p_foes[1], GameConst.Element.ICE, 60.0, {})
	if p_step == 340 or p_step == 341:
		_gl.elemental.apply_attach(p_foes[5], GameConst.Element.ICE, 60.0, {})
		_gl.elemental.apply_attach(p_foes[5], GameConst.Element.HYD, 60.0, {})
	if p_step == 350 or p_step == 351:
		_gl.elemental.apply_attach(p_foes[3], GameConst.Element.ICE, 60.0, {})
		_gl.elemental.apply_attach(p_foes[3], GameConst.Element.LTG, 60.0, {})
	if p_step == 300:
		_hit(p_foes[7] as Enemy, 1.0e9)
	if p_step == 250:
		# 接触旗臂的旗由台架补挂（物理信号不推进；前半程 CONTACT_RADIAL=false 走旗支）
		var cf := p_foes[9] as Enemy
		if not cf.dead and is_instance_valid(_gl.player):
			cf._contact_player = _gl.player


# ══ B 受击闪白专项 ═══════════════════════════════════════════════════════

func _b_gate_would(e: Enemy, p_tex_path: int, p_amount: float) -> bool:
	# 生产门的条件组（flash_band_gate 自身除外）——覆盖计数用：成立 = 该调用开门时会早退
	return p_tex_path == 1 and p_amount > 0.0 and e._flash_tex_on \
		and e._flash_tex_strong == (p_amount >= 0.5) \
		and e._sprite != null and e._sprite.texture == e._flash_tex_last \
		and Enemy.FLASH_TEX and Enemy.flash_write_dedupe and Enemy.flash_same_tex_skip \
		and not TexBucketHost.shortcircuit_place


func _b_stim(p_e: Enemy, p_idx: int, p_step: int) -> void:
	if p_idx == 0:                         # grunt：强档起闪续闪 / 单击全生命周期 / 弱档再受击
		if p_step == 10 or p_step == 12 or p_step == 30 or p_step == 50 or p_step == 53:
			_hit(p_e)
	elif p_idx == 1:                       # volatile：受击窗内变脸（读条推进由台架按步走）
		if p_step == 20:
			p_e._fuse_armed = true
			p_e._fuse_left = 0.9
		if p_step == 20 or p_step == 24 or p_step == 26:
			_hit(p_e)
		if p_step >= 20 and p_step < 70:
			p_e._fuse_left = maxf(p_e._fuse_left - DT, 0.01)
	elif p_step == 40 or p_step == 42:     # bastion：甲板敌受击
		_hit(p_e)


func _b_profile_arm(p_prof: Dictionary, p_gate: bool) -> Dictionary:
	Enemy.flash_band_gate = p_gate
	Enemy.tint_fused_gate = true
	EnemySimFacade.native_inline_override = -1
	Enemy.present_fast_override = 1
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.visual_stride_override = 0
	Enemy.FLASH_TEX = bool(p_prof["flash_tex"])
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = int(p_prof["fullload"])
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = int(p_prof["boost"])
	PerfGovernor.load_tier_override = 0
	TexBucketHost.shortcircuit_place = false
	GameConst._uid_counter = UID_B
	var probe: FlashProbeEnemy = null
	var foes: Array[Enemy] = []
	if bool(p_prof["pool"]):
		_pool_hold()
		var kinds: Array[StringName] = [&"E1_grunt", &"E4_volatile", &"E3_bastion"]
		for k in range(3):
			seed(RNG_INIT + k)
			foes.append(_spawn_enemy(kinds[k], Vector2(220.0 + float(k) * 140.0, 640.0),
				-1, 0, 0.0, 1000000.0))
	else:
		var kinds2: Array[StringName] = [&"E1_grunt", &"E4_volatile", &"E3_bastion"]
		for k2 in range(3):
			foes.append(_mk_fresh(kinds2[k2], bool(p_prof["probe"]) and k2 == 0))
	if bool(p_prof["probe"]):
		probe = foes[0] as FlashProbeEnemy
	var flip_ok := true
	var flip_seen := 0
	var rows: Array = []
	for step in range(B_STEPS):
		var tex_path: Array[int] = []
		for k3 in range(foes.size()):
			var e3 := foes[k3]
			_b_stim(e3, k3, step)
			tex_path.append(1 if (Enemy.fullload_dim() or e3._mm_on) else 0)
			# 调用时点 = 本步受击之后、_present_fast 之前；窗内衰减 amount 与生产衰减式同源
			if e3._flash_left > 0.0:
				_cov_hit("闪白·窗内", true)
				var amt := clampf((e3._flash_left - DT) / Enemy.FLASH_TIME, 0.0, 1.0)
				if amt <= 0.0:
					_cov_hit("闪白·窗末恢复", true)
				elif e3._flash_tex_strong != (amt >= 0.5):
					_cov_hit("闪白·换档", true)
				elif _b_gate_would(e3, tex_path[k3], amt):
					_cov_hit("闪白·同档续闪（门条件成立）", true)
		for k4 in range(foes.size()):
			var e4 := foes[k4]
			var face0: int = e4._face_state
			seed(RNG_STEP + step)
			_step_fast(e4)
			if e4._face_state != face0:
				flip_seen += 1
				if e4._flash_left > 0.0:
					# 变脸步落在闪白窗内：白变体必须已跟到新脸（门漏掉贴图比较会停在本体贴图上）
					flip_ok = flip_ok and e4._flash_tex_on \
						and e4._sprite.texture == TextureFactory.enemy_tex_flash(
							e4._body_kind, e4._body_angry, e4._flash_tex_strong)
					_cov_hit("闪白·窗内变脸步", true)
		var row: Array = []
		for k5 in range(foes.size()):
			row.append(_fsnap(foes[k5]))
		rows.append(row)
	var probe_calls := probe.af_calls if probe != null else -1
	var probe_gate := probe.af_gate if probe != null else -1
	if bool(p_prof["pool"]):
		for e5 in foes:
			_gl.spawner.active.erase(e5)
			_release_enemy(e5)
		_pool_unhold()
	else:
		for e6 in foes:
			e6.queue_free()
	return {"rows": rows, "flip_ok": flip_ok, "flip_seen": flip_seen,
		"probe_calls": probe_calls, "probe_gate": probe_gate}


func _b_sec() -> void:
	var profs: Array = [
		["贴图路径·本体镜像在册（敌池 + 贴图桶）", {"pool": true, "boost": 0, "fullload": 0, "flash_tex": true, "probe": false}],
		["贴图路径·保帧开", {"pool": true, "boost": 1, "fullload": 0, "flash_tex": true, "probe": false}],
		["贴图路径·满载门开", {"pool": true, "boost": 0, "fullload": 1, "flash_tex": true, "probe": false}],
		["材质路径·非池敌（flash_amount）", {"pool": false, "boost": 0, "fullload": 0, "flash_tex": true, "probe": false}],
		["FLASH_TEX=false 白乘（满载门开）", {"pool": false, "boost": 0, "fullload": 1, "flash_tex": false, "probe": false}],
		["早退计数探针（满载门开 + 探针敌）", {"pool": false, "boost": 0, "fullload": 1, "flash_tex": true, "probe": true}],
	]
	for pi in range(profs.size()):
		var prof: Array = profs[pi]
		var a: Dictionary = _b_profile_arm(prof[1], false)
		var b: Dictionary = _b_profile_arm(prof[1], false)
		var c: Dictionary = _b_profile_arm(prof[1], true)
		var tag := "B %s｜%d 步" % [String(prof[0]), B_STEPS]
		var d0 := _rows_diff(a["rows"], b["rows"], FS_NAMES, 0)
		_check(a["rows"].size() == B_STEPS and var_to_bytes(a["rows"]) == var_to_bytes(b["rows"]),
			tag + "：关臂跑两次逐帧快照相同（台架确定性）", d0)
		var d := _rows_diff(a["rows"], c["rows"], FS_NAMES, 0)
		_check(var_to_bytes(a["rows"]) == var_to_bytes(c["rows"]),
			tag + "：开臂（flash_band_gate=true）与关臂逐帧快照 var_to_bytes 全等", d)
		if bool(prof[1]["probe"]):
			_check(int(c["probe_gate"]) > 0 and int(c["probe_gate"]) == int(a["probe_gate"])
				and int(c["probe_calls"]) == int(a["probe_calls"]) and int(c["probe_calls"]) > 0,
				tag + "：计数探针——开门时有调用满足门条件（早退非空转）∧ 两臂调用序列相同",
				"calls=%s/%s gate=%s/%s" % [str(a["probe_calls"]), str(c["probe_calls"]),
				str(a["probe_gate"]), str(c["probe_gate"])])
		elif bool(prof[1]["pool"]) and bool(prof[1]["flash_tex"]):
			# 仅贴图路径组断言「变脸步之后贴图是变脸后的白变体」——材质路径组白变体不在身
			_check(int(c["flip_seen"]) >= 2 and int(a["flip_seen"]) >= 2
				and bool(c["flip_ok"]) and bool(a["flip_ok"]),
				tag + "：volatile 受击窗内变脸步之后贴图是变脸后的白变体（两臂）",
				"关=%s 开=%s seen=%s/%s" % [str(a["flip_ok"]), str(c["flip_ok"]),
				str(a["flip_seen"]), str(c["flip_seen"])])
		else:
			_check(int(c["flip_seen"]) >= 2 and int(a["flip_seen"]) >= 2,
				tag + "：volatile 读条变脸发生（两臂同拍；正确性由开 / 关全等断言承载）",
				"seen=%s/%s" % [str(a["flip_seen"]), str(c["flip_seen"])])
	var miss := _cov_report(["闪白·窗内", "闪白·同档续闪（门条件成立）", "闪白·换档",
		"闪白·窗末恢复", "闪白·窗内变脸步"], _cov)
	_check(miss == "", "B 覆盖对账（窗内 / 门条件成立续闪 / 换档 / 窗末恢复 / 窗内变脸步 都出现）", miss)


# ══ C 行消费内联专项 ═════════════════════════════════════════════════════

func _c_stim(p_e: Enemy, p_idx: int, p_step: int, p_radial: bool) -> void:
	if p_e.dead:
		return
	if p_step % 7 == 3 and (p_step * 5 + p_idx) % 3 == 0:
		_hit(p_e)
	if p_step % 11 == 5 and p_idx % 2 == 0:
		p_e.knockback(Vector2(90.0, 40.0) if p_idx % 4 == 0 else Vector2(-70.0, 55.0))
	if p_step == 30 and p_idx % 3 == 0:
		p_e.ext_slow_mult = 0.5
		p_e.ext_slow_left = 1.0
	if p_step == 40 and p_idx % 4 == 1:
		p_e.apply_fuse_mark(3.0)
	if p_step == 200 and p_idx == 6:
		_hit(p_e, 1.0e9)
	if not p_radial and (p_idx == 1 or p_idx == 2) and p_step % 5 == 0 \
			and is_instance_valid(_gl.player):
		p_e._contact_player = _gl.player     # 接触旗臂：旗由台架补挂（物理信号不推进）


func _c_arm(p_inline: int, p_fast: int) -> Dictionary:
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
	Enemy._fx_quality_cache = 2
	Enemy.visual_stride_override = 0
	PerfGovernor.boost_override = 0
	PerfGovernor.load_tier_override = 0
	Enemy.CONTACT_RADIAL = false
	TexBucketHost.shortcircuit_place = false
	_gl.player.global_position = CENTER
	_gl.player.hp = 1000000.0
	_gl.player.invuln_left = 0.0
	_gl.player.melee_sanctuary_r = 150.0
	_release_all_projectiles()
	_pool_hold()
	GameConfig.frame_stamp = FRAME_C
	_gl.frame_stamp = FRAME_C
	GameConst._uid_counter = UID_C
	var specs: Array = [
		[&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0],
		[&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0], [&"E1_grunt", -1, 0],
		[&"E2_runner", -1, 0], [&"E2_runner", -1, 0],
		[&"E4_volatile", -1, 0], [&"E4_volatile", -1, 0],
		[&"E3_bastion", -1, 0],
		[&"E7_spitter", GameConst.EnemyBehavior.RANGED, 0],
		[&"E7_spitter", GameConst.EnemyBehavior.RANGED, 0],
		[&"E1_grunt", -1, GameConst.TAG_ELITE],
		[&"E2_runner", -1, 0],
	]
	var foes: Array[Enemy] = []
	for k in range(specs.size()):
		seed(RNG_INIT + k)
		var pos := CENTER + Vector2.from_angle(TAU * float(k) / float(specs.size())) * 130.0
		if k == 1:
			pos = CENTER + Vector2(12.0, 8.0)            # 带接触旗、豁免圈内
		elif k == 2:
			pos = CENTER + Vector2(200.0, 0.0)           # 带接触旗、豁免圈外
		elif k == 3 or k == 5 or k == 16:
			pos = POS_OUT + Vector2(float(k) * 13.0, float(k) * 9.0)   # 出屏
		elif k == 10 or k == 11:
			pos = CENTER + Vector2(430.0 + float(k) * 20.0, 260.0)     # volatile 离玩家远
		foes.append(_spawn_enemy(specs[k][0], pos, int(specs[k][1]), int(specs[k][2]),
			20.0 + float(k % 5) * 6.0, 5000.0))
	var cov: Dictionary = {}
	var rows: Array = []
	for step in range(C_STEPS):
		var radial := step >= C_STEPS / 2
		if step == C_STEPS / 2:
			# 后半程：核内径向判定支；豁免圈同时归零（否则贴脸敌全被核内豁免挡住）
			Enemy.CONTACT_RADIAL = true
			_gl.player.melee_sanctuary_r = 0.0
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		for k2 in range(foes.size()):
			_c_stim(foes[k2], k2, step, radial)
		if _gl.player.invuln_left > 0.0:     # player.tick 不在本段驱动内：无敌帧按原式代推进
			_gl.player.invuln_left -= DT
			if _gl.player.invuln_left < 0.0:
				_gl.player.invuln_left = 0.0
		var hp0: float = _gl.player.hp
		var sup0: int = DebugStats.get_counter(&"melee_enemy_suppressed")
		seed(RNG_STEP + step)
		fac.tick_playing(_gl, DT)
		if _gl.player.hp < hp0:
			cov["hp_drop"] = int(cov.get("hp_drop", 0)) + 1
		if DebugStats.get_counter(&"melee_enemy_suppressed") > sup0:
			cov["suppressed"] = int(cov.get("suppressed", 0)) + 1
		var row: Array = [_gl.player.hp, _gl.player.invuln_left, randf()]
		for k3 in range(foes.size()):
			row.append(_wsnap(foes[k3], fac, cov))
		rows.append(row)
	Enemy.CONTACT_RADIAL = false
	for e2 in foes:
		_gl.spawner.active.erase(e2)
		_release_enemy(e2)
	_pool_unhold()
	_release_all_projectiles()
	_release_all_shards()
	return {"ran": true, "rows": rows, "cov": cov}


func _c_sec() -> void:
	var probe := EnemySimFacade.new()
	_check(probe.native_on(), "C 前置：敌模拟核门面可用（原生核在册）")
	for grp in [[1, "inline 支走 _present_fast"], [0, "inline 支走 _tick_visual（只比行消费）"]]:
		var a: Dictionary = _c_arm(1, int(grp[0]))
		var b: Dictionary = _c_arm(1, int(grp[0]))
		var c: Dictionary = _c_arm(0, int(grp[0]))
		var m: Dictionary = _c_arm(-1, int(grp[0]))
		var tag := "C %s｜%d 敌 × %d 步" % [String(grp[1]), C_N, C_STEPS]
		var d0 := _rows_diff(a["rows"], b["rows"], WS_NAMES, 3)
		_check(bool(a["ran"]) and var_to_bytes(a["rows"]) == var_to_bytes(b["rows"]),
			tag + "：内联臂（=1）跑两次逐帧快照相同（台架确定性）", d0)
		var d1 := _rows_diff(a["rows"], c["rows"], WS_NAMES, 3)
		_check(bool(a["ran"]) and bool(c["ran"]) and var_to_bytes(a["rows"]) == var_to_bytes(c["rows"]),
			tag + "：=1（行消费内联）与 =0（Enemy.tick → consume_step_output → _consume_row 原函数）逐帧快照 var_to_bytes 全等", d1)
		var d2 := _rows_diff(a["rows"], m["rows"], WS_NAMES, 3)
		_check(bool(m["ran"]) and var_to_bytes(a["rows"]) == var_to_bytes(m["rows"]),
			tag + "：=1 与 =-1（自动=开）逐帧快照 var_to_bytes 全等", d2)
		var d3 := _rows_diff(c["rows"], m["rows"], WS_NAMES, 3)
		_check(var_to_bytes(c["rows"]) == var_to_bytes(m["rows"]),
			tag + "：=0 与 =-1 逐帧快照 var_to_bytes 全等", d3)
	var cov: Dictionary = _c_arm(1, 1)["cov"]
	var keys: Array = ["dirty_plus", "dirty_posonly", "dead", "offscreen", "contact",
		"radial_pending", "flash", "knock", "hp_drop", "suppressed"]
	var miss := _cov_report(keys, cov)
	_check(miss == "", "C 覆盖对账（含其它脏位 / 只含位置位 / 死亡敌 / 出屏敌 / 接触旗 / 径向批 / 受击闪白 / 击退 / 接触伤落地 / 贴脸豁免压制 都出现）", miss)
	print("INFO | C 覆盖补充：dirty_zero=%s（dirty 恰为 0 的行数如实记录——本引擎核出批口径下可能恒为 0）"
		% str(cov.get("dirty_zero", 0)))


# ══ D 染色与状态特效专项 ═════════════════════════════════════════════════

func _tint_gate_would(p_e: Enemy) -> bool:
	# 染色融合门的条件组（tint_fused_gate / visual_write_merge 自身除外）——门内步数计数用
	var sig := _elem_sig(p_e)
	return sig == 0 and p_e.elemental != null and p_e._cast_glow <= 0.0 \
		and p_e._blink_state != 1 and not p_e._enrage_done \
		and p_e._tint_valid and p_e._tint_last == Color.WHITE


func _d_stim(p_e: Enemy, p_idx: int, p_step: int) -> void:
	var st: ElementalState = p_e.elemental
	if p_idx == 0:
		if p_step % 37 == 10:
			_hit(p_e)
	elif p_idx == 1:
		if p_step == 20:
			st.burn_timer = 0.6
		if p_step == 100:
			st.chill_timer = 0.6
		if p_step == 110:
			st.freeze_timer = 0.3
		if p_step == 160:
			st.gauges[GameConst.Element.LTG] = 50.0
		if p_step == 170:
			st.superconduct_active = true
		if p_step == 191:
			st.superconduct_active = false
		if p_step == 240:
			st.burn_timer = 0.5
		if p_step % 41 == 12:
			_hit(p_e)
	elif p_idx == 2:
		if p_step == 30 or p_step == 32:
			_hit(p_e)
		if p_step == 40:
			p_e._fuse_armed = true
			p_e._fuse_left = 0.9
		if p_step >= 40 and p_step < 70:
			p_e._fuse_left = maxf(p_e._fuse_left - DT, 0.01)
		if p_step == 40 or p_step == 42:
			_hit(p_e)
	elif p_idx == 3:
		# 两种元素反应后（真实附着量 → 满槽触发反应）：ICE+HYD 冻结 / ICE+LTG 超导
		if p_step == 100 or p_step == 101:
			st.apply(GameConst.Element.ICE, 60.0)
			st.apply(GameConst.Element.HYD, 60.0)
			_gl.elemental._trigger_reaction(p_e, st, GameConst.ReactionType.RXN_ICE_HYD)
		elif p_step == 150 or p_step == 151:
			st.apply(GameConst.Element.ICE, 60.0)
			st.apply(GameConst.Element.LTG, 60.0)
			_gl.elemental._trigger_reaction(p_e, st, GameConst.ReactionType.RXN_ICE_LTG)
		st.tick(DT, ElementalSystem.LAMBDA_FALLBACK)
	elif p_idx == 4:
		if p_step >= 180 and p_step <= 195:
			p_e._cast_glow = float(p_step - 180) / 15.0
		elif p_step == 196:
			p_e._cast_glow = 0.0
		if p_step == 200:
			p_e._enrage_done = true
			p_e._red_tint_left = 2.0
		if p_step % 43 == 20:
			_hit(p_e)
	elif p_idx == 5:
		if p_step == 150:
			p_e._blink_state = 1
			p_e._blink_left = maxf(p_e._blink_prep, 0.1)
		elif p_step > 150 and p_step <= 160:
			p_e._blink_left = maxf(p_e._blink_left - DT, 0.0)
		elif p_step == 161:
			p_e._blink_state = 0
			p_e._blink_left = 0.0
		if p_step == 250:
			st.freeze_timer = 0.4
		if p_step == 270:
			st.chill_timer = 0.5


func _d_arm(p_gate: bool, p_boost: int) -> Array:
	Enemy.flash_band_gate = true
	Enemy.tint_fused_gate = p_gate
	Enemy.present_fast_override = 1
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.visual_stride_override = 0
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = 0
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = p_boost
	PerfGovernor.load_tier_override = 0
	GameConst._uid_counter = UID_D
	var specs: Array = [[&"E1_grunt", false], [&"E1_grunt", true], [&"E4_volatile", false],
		[&"E1_grunt", true], [&"E1_grunt", true], [&"E1_grunt", true]]
	var foes: Array[Enemy] = []
	for k in range(specs.size()):
		var e := _mk_fresh(specs[k][0])
		e.uid = UID_D + 1 + k
		if bool(specs[k][1]):
			var st := ElementalState.new()
			st.immune_mask = e.immune_mask
			e.elemental = st
		foes.append(e)
	var rows: Array = []
	for step in range(D_STEPS):
		for k2 in range(foes.size()):
			_d_stim(foes[k2], k2, step)
			var st2: ElementalState = foes[k2].elemental
			_cov_hit("染色·门内（签名全 0 且无蓄能 / 读条 / 狂暴 / 闪白）", _tint_gate_would(foes[k2]))
			if st2 == null:
				_cov_hit("染色·无元素容器", true)
			else:
				_cov_hit("染色·燃烧", st2.burn_timer > 0.0)
				_cov_hit("染色·寒滞", st2.chill_timer > 0.0)
				_cov_hit("染色·冻结", st2.freeze_timer > 0.0)
				_cov_hit("染色·感电", st2.gauges[GameConst.Element.LTG] > 0.0)
				_cov_hit("染色·超导", st2.superconduct_active)
				_cov_hit("染色·两种元素反应后", st2.freeze_timer > 0.0 or st2.superconduct_active)
			_cov_hit("染色·施法蓄能中", foes[k2]._cast_glow > 0.0)
			_cov_hit("染色·受击闪烁中", foes[k2]._flash_left > 0.0)
			_cov_hit("染色·狂暴后", foes[k2]._enrage_done)
			_cov_hit("染色·读条中", foes[k2]._blink_state == 1)
		for k3 in range(foes.size()):
			seed(RNG_STEP + step)
			_step_fast(foes[k3])
		var row: Array = []
		for k4 in range(foes.size()):
			row.append(_tsnap(foes[k4]))
		rows.append(row)
	for e2 in foes:
		e2.queue_free()
	return rows


func _d_sec() -> void:
	for grp in [[0, "保帧关"], [1, "保帧开（表现节拍降频）"]]:
		var boost: int = int(grp[0])
		var a: Array = _d_arm(false, boost)
		var b: Array = _d_arm(false, boost)
		var c: Array = _d_arm(true, boost)
		var tag := "D %s｜6 敌 × %d 步" % [String(grp[1]), D_STEPS]
		var d0 := _rows_diff(a, b, TS_NAMES, 0)
		_check(a.size() == D_STEPS and var_to_bytes(a) == var_to_bytes(b),
			tag + "：关臂跑两次逐帧快照相同（台架确定性）", d0)
		var d := _rows_diff(a, c, TS_NAMES, 0)
		_check(var_to_bytes(a) == var_to_bytes(c),
			tag + "：开臂（tint_fused_gate=true：签名下传 + 染色融合门）与关臂逐帧快照 var_to_bytes 全等", d)
	var miss := _cov_report(["染色·无元素容器", "染色·门内（签名全 0 且无蓄能 / 读条 / 狂暴 / 闪白）",
		"染色·燃烧", "染色·寒滞", "染色·冻结", "染色·感电", "染色·超导", "染色·施法蓄能中",
		"染色·受击闪烁中", "染色·狂暴后", "染色·读条中", "染色·两种元素反应后"], _cov)
	_check(miss == "", "D 覆盖对账（无元素 / 门内 / 五种状态位 / 蓄能 / 受击闪烁 / 狂暴 / 读条 / 两元素反应 都出现）", miss)


# ══ E 池复用 ═════════════════════════════════════════════════════════════

func _e_arm(p_gate: bool) -> Dictionary:
	Enemy.flash_band_gate = p_gate
	Enemy.tint_fused_gate = true
	EnemySimFacade.native_inline_override = -1
	Enemy.present_fast_override = 1
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.visual_stride_override = 0
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = 0
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = 0
	PerfGovernor.load_tier_override = 0
	TexBucketHost.shortcircuit_place = false
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	if not fac.native_on():
		return {"ran": false, "rows": [], "reuse": false}
	ProjSimFacade.instance = ProjSimFacade.new()
	_gl.state = GameConst.GameStatus.MENU
	_gl._reset_run_state()
	_gl.wave_director.advance_blocked = true
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_pool_hold()
	_normalize_held()
	_gl.player.hp = 1000000.0
	_gl.player.invuln_left = 0.0
	_gl.player.melee_sanctuary_r = 0.0
	_gl.player.global_position = CENTER
	GameConfig.frame_stamp = FRAME_E
	_gl.frame_stamp = FRAME_E
	GameConst._uid_counter = UID_E
	seed(RNG_WHOLE + 7)
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	var ids1: Array[StringName] = [&"E1_grunt", &"E2_runner", &"E4_volatile", &"E3_bastion",
		&"E1_grunt", &"E4_volatile", &"E3_bastion", &"E1_grunt"]
	var foes: Array = []                        # 0..7 = 第一段 8 件；8..11 = 复用段新取出 4 件
	for i in range(E_N1):
		seed(RNG_INIT + i)
		var e := _spawn_enemy(ids1[i], CENTER + Vector2.from_angle(TAU * float(i) / float(E_N1)) * 150.0,
			-1, 0, 8.0 + float(i) * 2.0, 5000.0)
		foes.append(e)
		if i == 6:
			var st := ElementalState.new()
			st.immune_mask = e.immune_mask
			e.elemental = st
	var reuse := false
	var cov: Dictionary = {}
	var rows: Array = []
	var total_steps := E_PH1 + E_PH2 + E_PH3
	_gl.state = GameConst.GameStatus.PLAYING
	for f in range(total_steps):
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		if f == 30:
			var st6: ElementalState = (foes[6] as Enemy).elemental
			if st6 != null:
				st6.burn_timer = 0.5
		if f % 5 == 2 and f < E_PH1:
			_hit(foes[f % E_N1] as Enemy)
		if f == E_PH1 - 1:
			_hit(foes[0] as Enemy)           # 归还时闪白窗在身（走归还复位链）
			_cov_hit("池复用·归还时闪白窗在身", (foes[0] as Enemy)._flash_left > 0.0)
		if f == E_PH1:
			# 真走池借还：归还 3 件 → 再取出 4 件（后进先出，必命中刚归还的对象）
			seed(RNG_INIT + 91)
			var released: Array = []
			for ri in [0, 2, 4]:
				var r := foes[ri] as Enemy
				_gl.spawner.active.erase(r)
				_release_enemy(r)
				released.append(r.get_instance_id())
				foes[ri] = null
			var ids2: Array[StringName] = [&"E2_runner", &"E1_grunt", &"E4_volatile", &"E3_bastion"]
			for j in range(E_N2):
				seed(RNG_INIT + 100 + j)
				var e2 := _spawn_enemy(ids2[j],
					CENTER + Vector2.from_angle(TAU * float(j) / float(E_N2) + 0.3) * 170.0,
					-1, 0, 10.0 + float(j) * 3.0, 5000.0)
				foes.append(e2)
				if released.has(e2.get_instance_id()):
					reuse = true
					_cov_hit("池复用·真复用（取出对象 ∈ 刚归还对象）", true)
			_hit(foes[E_N1] as Enemy)        # 复用对象再受击（复用残留上进闪白链）
			_hit(foes[E_N1 + 2] as Enemy)
		if f == E_PH1 + 20:
			var e3 := foes[E_N1 + 2] as Enemy
			var st2: ElementalState = e3.elemental
			if st2 == null:
				st2 = ElementalState.new()
				st2.immune_mask = e3.immune_mask
				e3.elemental = st2
			st2.chill_timer = 0.5            # 复用对象再染色
		if f >= E_PH1 and f % 5 == 3:
			_hit(foes[E_N1 + (f % E_N2)] as Enemy)
		_gl._physics_process(DT)
		var row: Array = [_gl.state, _gl.player.hp, randf()]
		for e4 in foes:
			if e4 != null and is_instance_valid(e4):
				row.append(_wsnap(e4 as Enemy, fac, cov))
			else:
				row.append([0])
		rows.append(row)
	var end_state: int = _gl.state
	_gl.state = GameConst.GameStatus.MENU
	for e5 in foes:
		if e5 != null and is_instance_valid(e5):
			_gl.spawner.active.erase(e5)
			_release_enemy(e5)
	_release_all_projectiles()
	_release_all_shards()
	_pool_unhold()
	return {"ran": true, "rows": rows, "reuse": reuse, "state": end_state}


func _e_sec() -> void:
	var a: Dictionary = _e_arm(false)
	var b: Dictionary = _e_arm(false)
	var c: Dictionary = _e_arm(true)
	var tag := "E 池复用 %d+%d+%d 步" % [E_PH1, E_PH2, E_PH3]
	_check(bool(a["ran"]) and bool(a["reuse"]) and bool(c["reuse"]),
		tag + "：前置——两臂都真走池复用（再取出对象命中刚归还对象）",
		"ran=%s 复用 关=%s 开=%s" % [str(a["ran"]), str(a["reuse"]), str(c["reuse"])])
	var d0 := _rows_diff(a["rows"], b["rows"], WS_NAMES, 3)
	_check(var_to_bytes(a["rows"]) == var_to_bytes(b["rows"]),
		tag + "：关臂跑两次逐帧快照相同（台架确定性，含借还周转段）", d0)
	var d := _rows_diff(a["rows"], c["rows"], WS_NAMES, 3)
	_check(var_to_bytes(a["rows"]) == var_to_bytes(c["rows"]),
		tag + "：开臂（flash_band_gate=true）与关臂逐帧快照 var_to_bytes 全等（复用残留下仍成立）", d)
	var miss := _cov_report(["池复用·归还时闪白窗在身", "池复用·真复用（取出对象 ∈ 刚归还对象）"], _cov)
	_check(miss == "", "E 覆盖对账（归还时闪白窗在身 / 真复用 都出现）", miss)


# ══ F 既有契约（sim_row，四条全开） ═════════════════════════════════════

func _f_arm() -> Dictionary:
	Enemy.flash_band_gate = true
	Enemy.tint_fused_gate = true
	EnemySimFacade.native_inline_override = -1
	Enemy.present_fast_override = 1
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.visual_stride_override = 0
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	Enemy.BODY_MM = true
	Enemy.fullload_override = 0
	Enemy._fx_quality_cache = 2
	PerfGovernor.boost_override = 0
	PerfGovernor.load_tier_override = 0
	Enemy.CONTACT_RADIAL = false
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	if not fac.native_on():
		return {"err": "原生核不可用", "rel_err": "原生核不可用"}
	ProjSimFacade.instance = ProjSimFacade.new()
	_gl.state = GameConst.GameStatus.MENU
	_gl._reset_run_state()
	_gl.wave_director.advance_blocked = true
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_pool_hold()
	_gl.player.hp = 1000000.0
	_gl.player.invuln_left = 0.0
	_gl.player.melee_sanctuary_r = 0.0
	_gl.player.global_position = CENTER
	GameConfig.frame_stamp = FRAME_F
	_gl.frame_stamp = FRAME_F
	GameConst._uid_counter = UID_F
	seed(RNG_WHOLE + 13)
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	var foes: Array[Enemy] = []
	for i in range(9):
		var beh: int = GameConst.EnemyBehavior.RANGED if i == 8 else -1
		var pid: StringName = &"E7_spitter" if i == 8 else &"E1_grunt"
		seed(RNG_INIT + i)
		foes.append(_spawn_enemy(pid, CENTER + Vector2.from_angle(TAU * float(i) / 9.0) * 140.0,
			beh, 0, 12.0, 5000.0))
	var err := ""
	var rel_err := ""
	var released: Enemy = null
	for f in range(F_STEPS):
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		if f % 9 == 4:
			_hit(foes[f % 8] as Enemy)
		if f == 60:
			released = foes[2]
			_gl.spawner.active.erase(released)
			_release_enemy(released)
			if released.sim_row != -1 or released.sim_slot != -1:
				rel_err = "归还后 sim_row=%s sim_slot=%s（应双 -1）" % [str(released.sim_row),
					str(released.sim_slot)]
		seed(RNG_STEP + f)
		fac.tick_playing(_gl, DT)
		for k in range(foes.size()):
			var e := foes[k]
			if e == null or not is_instance_valid(e):
				continue
			if e == released:
				if e.sim_row != -1 or e.sim_slot != -1:
					err += "第 %d 步：已归还敌 sim_row/slot 未保持 -1（%s/%s）；" % [f,
						str(e.sim_row), str(e.sim_slot)]
				continue
			if e.sim_full:
				if e.sim_row < 0 or e.sim_row >= fac._wb_dirty_a.size():
					err += "第 %d 步 敌 %d：sim_row=%s 越界（行数 %d）；" % [f, k,
						str(e.sim_row), fac._wb_dirty_a.size()]
				elif fac._wb_pos_a[e.sim_row] != e.global_position:
					err += "第 %d 步 敌 %d：行位置 != 门面写回后位置；" % [f, k]
				elif fac._slot_enemy.get(e.sim_slot, null) != e:
					err += "第 %d 步 敌 %d：槽位映射失配；" % [f, k]
			elif e.sim_row != -1:
				err += "第 %d 步 敌 %d：混合槽 sim_row=%s（应 -1）；" % [f, k, str(e.sim_row)]
	for e2 in foes:
		if e2 != null and is_instance_valid(e2) and e2 != released:
			_gl.spawner.active.erase(e2)
			_release_enemy(e2)
	_release_all_projectiles()
	_release_all_shards()
	_pool_unhold()
	return {"err": err, "rel_err": rel_err}


func _f_sec() -> void:
	var r: Dictionary = _f_arm()
	_check(String(r["err"]) == "", "F 四条全开：sim_row 行映射契约（全量槽 sim_row 指向本步写回行 ∧ 行位置=门面写回后位置 ∧ 槽位映射在册 ∧ 混合槽 -1）", String(r["err"]))
	_check(String(r["rel_err"]) == "", "F 四条全开：注销清 -1（归还即 sim_row / sim_slot 双 -1 且之后不复活）", String(r["rel_err"]))
	var es := _src(ENEMY_SOURCE)
	var fs := _src(FACADE_SOURCE)
	_check(es.count("var sim_row: int = -1") == 1 and fs.count(".sim_row = i") == 1
		and fs.count(".sim_row = -1") == 1,
		"F 源级锚：sim_row 声明（enemy.gd）与门面两处写点（_cache_step_output 置行号 / _unregister 清 -1）保留",
		"声明=%d 置行号=%d 清-1=%d" % [es.count("var sim_row: int = -1"),
		fs.count(".sim_row = i"), fs.count(".sim_row = -1")])
	_check(fs.count("_wb_index") == 0,
		"F 改动 4：门面源码不再出现 _wb_index（删字段后既有 sim_row 契约照常成立）",
		"出现 %d 处" % fs.count("_wb_index"))


# ══ 收尾守卫 ═════════════════════════════════════════════════════════════

func _z_guard() -> void:
	var exec := 0
	for t in _tallies:
		exec += int(t[2])
	_check(exec == EXPECTED_TOTAL,
		"Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）" % [exec, EXPECTED_TOTAL],
		"executed=%d" % exec)
	_check(Enemy.flash_band_gate == bool(_saved["flash_band_gate"])
		and Enemy.tint_fused_gate == bool(_saved["tint_fused_gate"])
		and EnemySimFacade.native_inline_override == int(_saved["native_inline_override"])
		and EnemySimFacade.instance == _saved["facade"]
		and _gl == null,
		"Z2 出口净场：注入口整表复位 ∧ 主循环已拆", "")
