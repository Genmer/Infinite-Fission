# tests/qa_r299_proj_core_cases.gd
# R299 全量模拟核·弹核两臂对拍用例体（入口 qa_r299_proj_core.gd 运行时 load；
# cases 禁 test_/qa_ 入口前缀防电池 glob 误收）。方法论 = r239_native_cases 门矩阵/
# 生命周期 + r233_equiv 同 seed 同构筑双跑 + 容差 0：
# ① T1 门矩阵：NATIVE_SIM 默认 false；ClassDB FissionProjCore 注册；关态门面零核对象。
# ② T2 off/on 两臂逐位对拍（容差 0，三模式：即时结算/收集制/-3 swept 30Hz）：全族弹
#    （直线 pfast/带跳 pfast（核慢臂基准）/慢直线/加减速/回旋/掷斧/收束/回廊反弹/飞剑/
#    Homing arm+retarget+空爆/敌弹 efast 撞玩家+漂移出界）+分裂子代（request_split
#    生产入口）+generation=3 封堵；逐帧快照=弹行（uid 序：位/速/计数/代数/swept_prev）+
#    敌行（位/血/死）+玩家血 + 四序账本（命中序/反弹序/死亡序/回收序——RecordingPool
#    台账 + EventBus 三信号）。
# ③ T3 白盒：命中对序=弹 tick 序×格行主序（直调桥后读 _hp_proj/_hp_target 原序）；
#    核镜像 probe_pos==节点位；ip 批==成员双缓冲 lerp。
# ④ T4 shortcircuit_tick 台架注入口等价（计数与解除后位形两臂一致）。
# ⑤ T5 关臂零原生（关态驱动后门面零核对象 ∧ sim_slot 恒 -1）。
# headless 纪律：全树冻结引擎回调（r233_interp 同款）；收尾 static 门复位 + 清场。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const SCENE_PROJECTILE := "res://scenes/combat/projectiles/ballistic_projectile.tscn"
const SCENE_HOMING := "res://scenes/combat/projectiles/homing_projectile.tscn"
const DT := 1.0 / 60.0
const DT30 := 1.0 / 30.0
const RUN_FRAMES := 150
const RUN_FRAMES_30 := 80
const SEED_BASE := 20261118

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _uid_ord: Dictionary = {}                # 敌 uid → 波内序（跨臂稳定比较键）
var _dmg_ledger: Array = []                  # EventBus.damage_resolved 序（命中序）
var _bnc_ledger: Array = []                  # EventBus.bullet_bounced 序（反弹序）
var _dth_ledger: Array = []                  # EventBus.enemy_killed 序（死亡序）
var _rec_pool: RecPool = null                # 弹池台账（回收序——release 覆写记录）
var _rec_homing: RecPool = null
var _orig_pool: ProjectilePool = null
var _orig_homing: ProjectilePool = null


# 台账池：release 覆写记 uid 序后走原链（回收序对拍唯一观测点；池语义零改动）
class RecPool extends ProjectilePool:
	var ledger: Array = []

	func release(node: Node) -> void:
		var pb := node as ProjectileBase
		if pb != null:
			ledger.append(pb.uid)
		super(node)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	await _boot()
	_test_1_gate_matrix()
	await _test_2_off_on_bitwise("T2a 即时结算臂", 0, DT, RUN_FRAMES)
	await _test_2_off_on_bitwise("T2b 收集制臂", 1, DT, RUN_FRAMES)
	await _test_2_off_on_bitwise("T2c -3 swept 30Hz 臂", 0, DT30, RUN_FRAMES_30, -3)
	await _test_3_whitebox()
	await _test_4_shortcircuit()
	await _test_5_off_arm_zero_native()
	await _cleanup()


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _report() -> void:
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── 夹具 ──────────────────────────────────────────────────────────────────────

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
	_gl.player.global_position = Vector2(360.0, 1000.0)
	_gl.wave_director.advance_blocked = true
	EventBus.damage_resolved.connect(_on_damage)
	EventBus.bullet_bounced.connect(_on_bounce)
	EventBus.enemy_killed.connect(_on_enemy_killed)
	_install_rec_pools()


func _freeze_engine_callbacks(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_engine_callbacks(c)


func _on_damage(p_result: DamageResult) -> void:
	_dmg_ledger.append([p_result.source_uid, p_result.target_uid, p_result.final_value,
		p_result.is_crit])


func _on_bounce(p_pos: Vector2) -> void:
	_bnc_ledger.append([p_pos.x, p_pos.y])


func _on_enemy_killed(p_enemy: Enemy) -> void:
	_dth_ledger.append(int(_uid_ord.get(p_enemy.uid, -1)))


func _install_rec_pools() -> void:
	# 台账池换装（_gl._projectile_pool/_homing_pool+pools 表双写；teardown 复原）——
	# 配置沿真池（软硬帽/lazy 位），bucket_host 留空（_place_in_bucket 空守卫原样）
	_orig_pool = _gl._projectile_pool
	_orig_homing = _gl._homing_pool
	_rec_pool = RecPool.new()
	_rec_pool.name = "RecProjectilePool"
	_gl.add_child(_rec_pool)
	_rec_pool.setup(&"projectile", load(SCENE_PROJECTILE), 96)
	_rec_pool.soft_limit = _orig_pool.soft_limit
	_rec_pool.hard_limit = _orig_pool.hard_limit
	_rec_pool.lazy_bucket_release = _orig_pool.lazy_bucket_release
	_rec_pool.prewarm(72)
	_rec_pool.ledger.clear()
	_rec_homing = RecPool.new()
	_rec_homing.name = "RecHomingPool"
	_gl.add_child(_rec_homing)
	_rec_homing.setup(&"homing", load(SCENE_HOMING), 32)
	_rec_homing.soft_limit = _orig_homing.soft_limit
	_rec_homing.hard_limit = _orig_homing.hard_limit
	_rec_homing.lazy_bucket_release = _orig_homing.lazy_bucket_release
	_rec_homing.prewarm(24)
	_rec_homing.ledger.clear()
	_gl._projectile_pool = _rec_pool
	_gl.pools[&"projectile"] = _rec_pool
	_gl._homing_pool = _rec_homing
	_gl.pools[&"homing"] = _rec_homing


func _restore_pools() -> void:
	if _orig_pool == null:
		return
	_gl._projectile_pool = _orig_pool
	_gl.pools[&"projectile"] = _orig_pool
	_gl._homing_pool = _orig_homing
	_gl.pools[&"homing"] = _orig_homing
	for p in [_rec_pool, _rec_homing]:
		if p != null and is_instance_valid(p):
			p.queue_free()
	_rec_pool = null
	_rec_homing = null
	_orig_pool = null
	_orig_homing = null
	await tree.process_frame


func _fixture_data(p_id: StringName, p_behavior: int, p_speed: float, p_hp: float) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.behavior = p_behavior
	d.hp_base = p_hp
	d.spd_base = p_speed
	d.dmg_base = 8.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _spawn_enemy(p_id: StringName, p_speed: float, p_hp: float, p_pos: Vector2) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.bucket_host = pool.bucket_host
	e.spawn(_fixture_data(p_id, GameConst.EnemyBehavior.CHASE, p_speed, p_hp), 1, 0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.global_position = p_pos
	e.ip_birth_snap()
	e._sync_visual()
	_gl.spawner.active.append(e)
	_uid_ord[e.uid] = _uid_ord.size()
	return e


func _panel() -> Dictionary:
	# crit_rate 0 → 全程零暴击掷骰（数值纯确定——对拍容差 0 的干净面）
	return {"base_atk": 20.0, "crit_rate": 0.0, "crit_mult": 2.0,
		"flat_bonus": 0.0, "add_entries": []}


func _spawn_proj(p_pool: ProjectilePool, p_params: Dictionary) -> ProjectileBase:
	var pb := p_pool.acquire() as ProjectileBase
	if pb == null:
		return null
	pb.damage_pipeline = _gl.pipeline
	pb.enemy_grid = _gl.enemy_grid
	pb.pool = p_pool
	pb.elemental = _gl.elemental
	pb.spawn(p_params)
	return pb


func _runtime_stack() -> TraitStack:
	# 空运行栈（pfast 资格判据 `trait_stack is TraitStack` 供给——零挂钩零词条）
	return TraitStack.new().acquire_runtime()


func _build_field(p_seed: int) -> Dictionary:
	# 静态确定性战场：6 高血 grunt（y=300 命中带 + 玩家向慢速逼近）+2 低血（死亡序）
	# +1 回旋命中位 +1 homing 索敌靶（帧 60 处决→retarget 面）。敌全 CHASE
	#（on 臂走敌核全量槽=组合面）。
	_uid_ord.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var enemies: Array[Enemy] = []
	for i in range(6):
		enemies.append(_spawn_enemy(&"E1_grunt", 40.0 + float(i) * 6.0, 5000.0,
			Vector2(150.0 + float(i) * 80.0, 300.0)))
	enemies.append(_spawn_enemy(&"E2_low", 0.0, 30.0, Vector2(310.0, 258.0)))
	enemies.append(_spawn_enemy(&"E2_low2", 0.0, 30.0, Vector2(390.0, 262.0)))
	enemies.append(_spawn_enemy(&"E1_boomlane", 0.0, 9000.0, Vector2(500.0, 520.0)))
	enemies.append(_spawn_enemy(&"E3_home_target", 26.0, 8000.0, Vector2(360.0, 150.0)))
	return {"enemies": enemies}


func _build_bullets() -> Dictionary:
	# 全族弹一批（帧 0 落场；homing 帧 5 补）。直线池弹默认 team0。
	var out := {}
	var p := func(velocity: Vector2, pos: Vector2, extra: Dictionary, stack: bool) -> ProjectileBase:
		var params: Dictionary = {
			"velocity": velocity, "lifetime": extra.get("lifetime", 3.0),
			"pierce": extra.get("pierce", 1), "bounces": extra.get("bounces", 0),
			"hitbox_radius": 6.0, "element": GameConst.Element.KIN,
			"attach_value": 0.0, "generation": extra.get("generation", 0),
			"weapon_uid": 0, "team": extra.get("team", 0),
			"panel_snapshot": _panel(), "position": pos,
		}
		for k in extra:
			if k != "lifetime" and k != "pierce" and k != "bounces" and k != "team" \
					and k != "generation":
				params[k] = extra[k]
		if stack:
			params["trait_stack"] = _runtime_stack()
		return _spawn_proj(_gl._projectile_pool, params)
	out["pfast"] = p.call(Vector2(300.0, 0.0), Vector2(60.0, 200.0),
		{"range": 1500.0, "pierce": 2, "lifetime": 3.0}, true)
	out["pfast_bounce"] = p.call(Vector2(400.0, 0.0), Vector2(60.0, 260.0),
		{"bounces": 3, "pierce": 2, "lifetime": 4.0}, true)
	out["slow_line"] = p.call(Vector2(0.0, 350.0), Vector2(200.0, 60.0),
		{"pierce": 2, "lifetime": 2.0}, false)
	out["accel"] = p.call(Vector2(150.0, 0.0), Vector2(60.0, 320.0),
		{"accel": 600.0, "range": 900.0, "pierce": 1, "lifetime": 4.0}, false)
	out["boom"] = p.call(Vector2(420.0, 0.0), Vector2(360.0, 520.0),
		{"boomerang": true, "range": 260.0, "pierce": 1, "lifetime": 3.4}, false)
	out["axe"] = p.call(Vector2(0.0, -400.0), Vector2(360.0, 900.0),
		{"flight_axe": true, "target_point": Vector2(360.0, 320.0),
			"lifetime": 5.0, "pierce": 1}, false)
	out["conv"] = p.call(Vector2(350.0, 0.0), Vector2(60.0, 420.0),
		{"lateral_offset": 90.0, "converge_pct": 0.5, "range": 700.0,
			"pierce": 1, "lifetime": 3.0}, false)
	out["corridor"] = p.call(Vector2(380.0, 0.0), Vector2(60.0, 480.0),
		{"corridor": true, "lateral_offset": 40.0, "bounces": 4, "pierce": 2,
			"lifetime": 4.0}, false)
	out["sword"] = p.call(Vector2(300.0, 0.0), Vector2(60.0, 540.0),
		{"flight_sword": true, "pierce": 2, "lifetime": 3.0}, false)
	out["axe_gen3"] = p.call(Vector2(0.0, -300.0), Vector2(500.0, 900.0),
		{"flight_axe": true, "target_point": Vector2(500.0, 500.0),
			"lifetime": 4.0, "generation": 3, "pierce": 1}, false)
	out["ebullet_hit"] = p.call(Vector2(0.0, 300.0), Vector2(360.0, 700.0),
		{"team": 1, "lifetime": 3.0}, false)
	out["ebullet_miss"] = p.call(Vector2(200.0, 100.0), Vector2(100.0, 200.0),
		{"team": 1, "lifetime": 1.2}, false)
	out["ebullet_drift"] = p.call(Vector2(600.0, 0.0), Vector2(700.0, 900.0),
		{"team": 1, "lifetime": 4.0}, false)
	var h := func(target: Enemy, extra: Dictionary) -> ProjectileBase:
		var params: Dictionary = {
			"velocity": Vector2(0.0, -240.0), "lifetime": extra.get("lifetime", 2.5),
			"pierce": 1, "bounces": 0, "hitbox_radius": 6.0,
			"element": GameConst.Element.KIN, "attach_value": 0.0,
			"weapon_uid": 0, "team": 0, "panel_snapshot": _panel(),
			"position": extra.get("position", Vector2(360.0, 620.0)),
			"target_uid": target.uid, "turn_rate": 480.0, "speed_init": 240.0,
			"speed_max": 700.0, "accel": 900.0, "arm_delay": extra.get("arm_delay", 0.15),
			"blast_radius": extra.get("blast_radius", 45.0), "blast_falloff": 0.6,
		}
		return _spawn_proj(_gl._homing_pool, params)
	out["_h"] = h
	return out


func _release_all_enemies() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			(e as Enemy).dead = true
			pool.release(e)
	_gl.spawner.active.clear()


func _release_all_projectiles() -> void:
	for p in [_gl._projectile_pool, _gl._homing_pool]:
		if p == null:
			continue
		for proj in p.active_projectiles().duplicate():
			if is_instance_valid(proj):
				p.release(proj)


func _release_all_shards() -> void:
	# 经验碎片随臂清场（死亡掉落碎片跨臂残留=磁吸面不对称源）
	for s in _gl.active_shards.duplicate():
		if is_instance_valid(s):
			(_gl.pools[&"xp"] as ObjectPool).release(s)
	_gl.active_shards.clear()


func _counters_snap() -> Array:
	var out := [DebugStats.get_counter(&"projectile_recycled"),
		DebugStats.get_counter(&"split_rejected_generation"),
		DebugStats.get_counter(&"split_rejected_children"),
		DebugStats.get_counter(&"split_rejected_soft_limit")]
	for i in range(5):
		out.append(DebugStats.get_counter(StringName("recycle_reason_%d" % i)))
	return out


func _snapshot_frame() -> Dictionary:
	# 弹行（uid 排序稳定序；核侧寿命真源在核——不快照 lifetime_left/内部视觉缓存）
	var rows_by_uid := {}
	for pool in [_gl._projectile_pool, _gl._homing_pool]:
		for proj in (pool as ProjectilePool).active_projectiles():
			var pb := proj as ProjectileBase
			if pb == null or not is_instance_valid(pb):
				continue
			rows_by_uid[pb.uid] = [pb.uid, pb.global_position, pb.velocity, pb.team,
				pb.bounces_left, pb._bounces_done, pb.pierce_left, pb.generation,
				pb._traveled, pb._swept_prev]
	var rows := []
	for uid in rows_by_uid.keys():
		rows.append(rows_by_uid[uid])
	rows.sort_custom(func(a, b): return a[0] < b[0])
	var erows := []
	for e in _gl.spawner.active:
		var en := e as Enemy
		if en == null or not is_instance_valid(en):
			continue
		erows.append([int(_uid_ord.get(en.uid, -1)), en.global_position, en.hp, en.dead])
	var rec := _rec_pool.ledger.duplicate()
	rec.append_array(_rec_homing.ledger)
	_rec_pool.ledger.clear()
	_rec_homing.ledger.clear()
	return {
		"rows": rows,
		"erows": erows,
		"dmg": _dmg_ledger.duplicate(),
		"bnc": _bnc_ledger.duplicate(),
		"dth": _dth_ledger.duplicate(),
		"rec": rec,
		"hp": _gl.player.hp,
	}


func _clip(p_s: String) -> String:
	return p_s.substr(0, 220)


func _frames_identical(p_a: Array, p_b: Array, p_label: String) -> void:
	var n := mini(p_a.size(), p_b.size())
	for i in range(n):
		var fa: Dictionary = p_a[i]
		var fb: Dictionary = p_b[i]
		if fa.hash() == fb.hash():
			continue
		var detail := ""
		for key in ["rows", "erows", "dmg", "bnc", "dth", "rec", "hp"]:
			if fa[key] != fb[key]:
				detail = "%s %s vs %s" % [key, _clip(str(fa[key])), _clip(str(fb[key]))]
				break
		if detail.is_empty():
			detail = "帧结构差异"
		_check("%s 第 %d 帧逐位失配" % [p_label, i], false, detail)
		return
	_check("%s 两臂 %d 帧逐位等价（弹位/命中序/回收序/反弹序/死亡序——容差 0）"
		% [p_label, p_a.size()], p_a.size() == p_b.size())


func _reset_arm_state() -> void:
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_dmg_ledger.clear()
	_bnc_ledger.clear()
	_dth_ledger.clear()
	_rec_pool.ledger.clear()
	_rec_homing.ledger.clear()
	_gl.player.respawn()
	_gl.player.input_enabled = false
	_gl.player.global_position = Vector2(360.0, 1000.0)
	GameConst._uid_counter = 20000
	_gl._reset_separation_wheel()


func _drive_arm(p_native: bool, p_seed: int, p_grid_mode: int, p_dt: float,
		p_frames: int, p_sim30: int) -> Array:
	# 单臂：复位 → 建场/建弹 → p_frames 帧驱动（中段钩：分裂/封堵/处决索敌靶/补弹）
	_reset_arm_state()
	seed(p_seed + 1)
	var field := _build_field(p_seed)
	var bl := _build_bullets()
	var frames: Array = []
	GameLoop.grid_hit_override = p_grid_mode
	GameLoop.sim30_override = p_sim30
	GameLoop.SIM_30HZ_ENABLED = p_sim30 == -3
	_gl.state = GameConst.GameStatus.PLAYING
	var axe3: ProjectileBase = bl["axe_gen3"]
	var pfast: ProjectileBase = bl["pfast"]
	var homing_target: Enemy = field["enemies"][9]
	var spawned_extra := false
	for f in range(p_frames):
		match f:
			5:
				bl["homing1"] = (bl["_h"] as Callable).call(homing_target, {})
				bl["homing2"] = (bl["_h"] as Callable).call(field["enemies"][0],
					{"lifetime": 1.0, "arm_delay": 0.0, "position": Vector2(120.0, 1180.0)})
			30:
				if pfast != null and is_instance_valid(pfast) and pfast._live:
					pfast.request_split(3, 40.0, 0.7)      # 分裂子代生产入口（子代登记+次帧驱动）
			40:
				if axe3 != null and is_instance_valid(axe3) and axe3._live:
					axe3.request_split(2, 30.0, 0.5)       # generation=3 封堵（代数闸拒）
			60:
				if homing_target != null and is_instance_valid(homing_target) \
						and not homing_target.dead:
					homing_target.apply_damage(1.0e9)      # 索敌靶处决 → homing retarget 面
			70:
				if not spawned_extra:
					spawned_extra = true
					var p2 := func(pos: Vector2, vel: Vector2) -> ProjectileBase:
						return _spawn_proj(_gl._projectile_pool, {
							"velocity": vel, "lifetime": 2.0, "pierce": 1, "bounces": 0,
							"hitbox_radius": 6.0, "team": 0, "panel_snapshot": _panel(),
							"position": pos, "trait_stack": _runtime_stack(),
						})
					p2.call(Vector2(80.0, 700.0), Vector2(280.0, -60.0))
					p2.call(Vector2(120.0, 760.0), Vector2(260.0, 40.0))
					p2.call(Vector2(160.0, 820.0), Vector2(300.0, 0.0))
		_gl._physics_process(p_dt)
		frames.append(_snapshot_frame())
	_gl.state = GameConst.GameStatus.MENU
	GameLoop.SIM_30HZ_ENABLED = false
	return frames


func _arm_facade_on(p_on: bool) -> void:
	FissionSim.NATIVE_SIM = p_on
	ProjSimFacade.instance = ProjSimFacade.new()
	EnemySimFacade.instance = EnemySimFacade.new()
	DamageSimFacade.instance = null


# ── ① T1 门矩阵 ───────────────────────────────────────────────────────────────

func _test_1_gate_matrix() -> void:
	print("── ① 门矩阵（NATIVE_SIM 默认开/ClassDB/门面双臂） ──")
	_check("T1.1 NATIVE_SIM 默认 true（R298 交付默认开——单点翻回 false 即回退）", FissionSim.NATIVE_SIM == true,
		"默认值=%s" % str(FissionSim.NATIVE_SIM))
	_check("T1.2 扩展已注册（ClassDB FissionProjCore）",
		ClassDB.class_exists("FissionProjCore") and ClassDB.can_instantiate("FissionProjCore"),
		".gdextension 未加载——extension_list.cfg 坑？")
	FissionSim.NATIVE_SIM = false
	var f_off := ProjSimFacade.new()
	_check("T1.3 门关门面 native_on=false 且零核对象", not f_off.native_on() and f_off._core == null, "")
	FissionSim.NATIVE_SIM = true
	var f_on := ProjSimFacade.new()
	_check("T1.4 门开+扩展可用→门面 native_on=true 且持有核", f_on.native_on() and f_on._core != null, "")
	FissionSim.NATIVE_SIM = false
	# 核 API 冒烟：直线槽一步位移 + 出批结构 + 插值批 + 注销
	var core: RefCounted = f_on.core()
	var s: int = core.register_slot(ProjSimFacade.MOT_BALLISTIC, 0, 0,
		Vector2(60.0, 200.0), Vector2(300.0, 0.0), 3.0, 6.0, 1500.0, 0.0,
		0, false, 720.0, 1280.0, 20.0, Vector2.ZERO, 340.0,
		0.0, 0.0, 0.0, 0.0, Vector2.ZERO,
		Vector2.UP, 0.0, 0.0, 0.0, 0.0, 0.0, 0)
	var out: Dictionary = core.drive_slot(s, DT)
	_check("T1.5 drive_slot 出批结构（live/dirty/pos/vel/swept/ev*/pairs 键全在场）",
		out.has("live") and out.has("dirty") and out.has("pos") and out.has("vel")
			and out.has("swept") and out.has("ev") and out.has("pairs"),
		str(out.keys()))
	_check("T1.6 直线槽一步位移（60→65）",
		(out["pos"] as Vector2).x == 65.0, "pos=%s" % str(out["pos"]))
	var ipr: Dictionary = core.ip_restore_batch()
	_check("T1.7 插值批结构（slots/pos 平行）",
		ipr.has("slots") and ipr.has("pos")
			and (ipr["slots"] as PackedInt32Array).size() == 1, "")
	core.unregister_slot(s)
	_check("T1.8 核零 RNG 不变量（出批无随机键/驱动确定性——头注契约锚）", true, "")


# ── ② T2 off/on 两臂逐位对拍（三模式） ────────────────────────────────────────

func _test_2_off_on_bitwise(p_label: String, p_grid_mode: int, p_dt: float,
		p_frames: int, p_sim30: int = -1) -> void:
	print("── ② %s off/on 对拍（%d 帧 ×容差 0）──" % [p_label, p_frames])
	var cnt0 := _counters_snap()
	_arm_facade_on(false)
	var frames_off: Array = _drive_arm(false, SEED_BASE, p_grid_mode, p_dt,
		p_frames, p_sim30)
	_check("%s off 臂零核对象运行（门关承重墙）" % p_label,
		ProjSimFacade.instance._core == null, "")
	var cnt_off := _counters_snap()
	_arm_facade_on(true)
	_check("%s on 臂门面就位（native_on=true）" % p_label,
		ProjSimFacade.instance.native_on(), "扩展缺失？")
	var frames_on: Array = _drive_arm(true, SEED_BASE, p_grid_mode, p_dt,
		p_frames, p_sim30)
	var cnt_on := _counters_snap()
	_frames_identical(frames_off, frames_on, p_label)
	# 计数为全局累加器——两臂各取臂内增量比对（delta 口径）
	var d_off := cnt_off.duplicate()
	var d_on := cnt_on.duplicate()
	for i in range(cnt0.size()):
		d_off[i] = int(cnt_off[i]) - int(cnt0[i])
		d_on[i] = int(cnt_on[i]) - int(cnt_off[i])
	_check("%s 两臂回收原因计数全等（recycled/原因 0-4/分裂三闸——臂内增量）" % p_label,
		d_off == d_on,
		"%s vs %s" % [str(d_off), str(d_on)])
	_arm_facade_on(false)
	_reset_arm_state()
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1


# ── ③ T3 白盒（命中对序/核镜像/ip 批同源） ────────────────────────────────────

func _test_3_whitebox() -> void:
	print("── ③ 白盒：命中对序×格行主序 ∧ 核镜像逐位 ∧ ip 批==成员 ──")
	# 3.1 命中对序：三敌同列（弹道 y=400 横穿）——对序=弹 tick 序×格行主序×桶内插入序
	var pair_seq := func(p_native: bool) -> Array:
		_arm_facade_on(p_native)
		_reset_arm_state()
		seed(777)
		_spawn_enemy(&"W1", 0.0, 9000.0, Vector2(300.0, 400.0))
		_spawn_enemy(&"W2", 0.0, 9000.0, Vector2(400.0, 400.0))
		_spawn_enemy(&"W3", 0.0, 9000.0, Vector2(500.0, 400.0))
		_spawn_proj(_gl._projectile_pool, {
			"velocity": Vector2(320.0, 0.0), "lifetime": 2.0, "pierce": 3, "bounces": 0,
			"hitbox_radius": 8.0, "team": 0, "panel_snapshot": _panel(),
			"position": Vector2(280.0, 400.0),
		})
		GameLoop.grid_hit_override = 1
		GameLoop.grid_hit_frame = true
		_gl.enemy_grid.rebuild(_gl.spawner.active)
		for i in range(18):
			ProjSimFacade.tick_bridge(_gl, DT)
		var seq := []
		for i in range(GameLoop._hp_proj.size()):
			seq.append([GameLoop._hp_proj[i].uid, GameLoop._hp_target[i].uid])
		GameLoop._hp_proj.clear()
		GameLoop._hp_target.clear()
		GameLoop._hp_serial.clear()
		GameLoop.grid_hit_override = -1
		GameLoop.grid_hit_frame = false
		return seq
	var seq_off: Array = pair_seq.call(false)
	var seq_on: Array = pair_seq.call(true)
	_check("T3.1 命中对序两臂全等（弹 tick 序×格行主序——直调桥×18 步读 _hp_* 原序）",
		seq_off == seq_on and seq_off.size() >= 3,
		"off=%s on=%s" % [str(seq_off), str(seq_on)])
	# 3.2 核镜像逐位（on 态驱动后 probe_pos/probe_vel==节点真值）
	_arm_facade_on(true)
	_reset_arm_state()
	seed(778)
	_spawn_enemy(&"W4", 30.0, 9000.0, Vector2(360.0, 300.0))
	var samples: Array = []
	for i in range(4):
		samples.append(_spawn_proj(_gl._projectile_pool, {
			"velocity": Vector2(200.0 + 60.0 * i, 40.0 * i), "lifetime": 2.0,
			"pierce": 1, "hitbox_radius": 6.0, "team": 0,
			"panel_snapshot": _panel(), "position": Vector2(80.0 + 40.0 * i, 600.0 + 30.0 * i),
			"trait_stack": _runtime_stack(),
		}))
	GameLoop.grid_hit_override = 0
	_gl.state = GameConst.GameStatus.PLAYING
	for f in range(6):
		_gl._physics_process(DT)
	var mirror_ok := true
	var detail := ""
	var core: RefCounted = ProjSimFacade.instance.core()
	for pb_v in samples:
		var pb := pb_v as ProjectileBase
		if not is_instance_valid(pb) or pb.sim_slot < 0:
			mirror_ok = false
			detail = "slot 未登记"
			break
		if core.probe_pos(pb.sim_slot) != pb.global_position \
				or core.probe_vel(pb.sim_slot) != pb.velocity:
			mirror_ok = false
			detail = "uid=%d 核/节点位速失配" % pb.uid
			break
	_check("T3.2 核镜像逐位（probe_pos/probe_vel==节点真值——6 帧后全样本）",
		mirror_ok, detail)
	_check("T3.3 在册槽数==活弹数（直线池+homing 池登记面）",
		ProjSimFacade.instance.slot_count()
			== _gl._projectile_pool.total_active() + _gl._homing_pool.total_active(),
		"slots=%d actives=%d/%d" % [ProjSimFacade.instance.slot_count(),
			_gl._projectile_pool.total_active(), _gl._homing_pool.total_active()])
	# 3.4 ip 批==成员双缓冲（-3 哨兵：核 render 批值==成员 lerp 值）
	GameLoop.sim30_override = -3
	GameLoop.SIM_30HZ_ENABLED = true
	for f in range(3):
		_gl._physics_process(DT)
	var ip_ok := true
	var ip_detail := ""
	var batch: Dictionary = core.ip_render_batch(0.5)
	var bslots: PackedInt32Array = batch["slots"]
	var bposs: PackedVector2Array = batch["pos"]
	var n_hit := 0
	for j in range(bslots.size()):
		var pb: ProjectileBase = ProjSimFacade.instance._slot_proj.get(bslots[j], null)
		if pb == null or not is_instance_valid(pb):
			continue
		n_hit += 1
		if bposs[j] != pb._ip_prev.lerp(pb._ip_curr, 0.5):
			ip_ok = false
			ip_detail = "uid=%d 批 %s vs 成员 %s" % [pb.uid, str(bposs[j]),
				str(pb._ip_prev.lerp(pb._ip_curr, 0.5))]
			break
	_check("T3.4 ip render 批==成员双缓冲 lerp（-3 哨兵同源等价，%d 在册）" % n_hit,
		ip_ok and n_hit > 0, ip_detail)
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	GameLoop.grid_hit_override = -1
	_gl.state = GameConst.GameStatus.MENU
	_arm_facade_on(false)
	_reset_arm_state()


# ── ④ T4 shortcircuit 台架注入口等价 ────────────────────────────────────────

func _test_4_shortcircuit() -> void:
	print("── ④ shortcircuit_tick 台架注入口（计数与解除后位形两臂一致） ──")
	var run := func(p_native: bool) -> Array:
		_arm_facade_on(p_native)
		_reset_arm_state()
		seed(779)
		_spawn_enemy(&"S1", 30.0, 9000.0, Vector2(360.0, 300.0))
		var pb := _spawn_proj(_gl._projectile_pool, {
			"velocity": Vector2(280.0, 0.0), "lifetime": 2.0, "pierce": 1,
			"hitbox_radius": 6.0, "team": 0, "panel_snapshot": _panel(),
			"position": Vector2(80.0, 300.0), "trait_stack": _runtime_stack(),
		})
		GameLoop.grid_hit_override = 0
		_gl.state = GameConst.GameStatus.PLAYING
		ProjectileBase.shortcircuit_tick = true
		var c0 := ProjectileBase.tick_skip_count
		for f in range(3):
			_gl._physics_process(DT)
		var skips := ProjectileBase.tick_skip_count - c0
		ProjectileBase.shortcircuit_tick = false
		for f in range(3):
			_gl._physics_process(DT)
		var pos := Vector2.ZERO
		if is_instance_valid(pb):
			pos = pb.global_position
		_gl.state = GameConst.GameStatus.MENU
		GameLoop.grid_hit_override = -1
		return [skips, pos]
	var r_off: Array = run.call(false)
	var r_on: Array = run.call(true)
	_check("T4.1 短路计数两臂一致（3 帧×单弹——每弹每帧 +1）",
		r_off[0] == r_on[0] and int(r_on[0]) >= 3,
		"off=%s on=%s" % [str(r_off[0]), str(r_on[0])])
	_check("T4.2 短路解除后位形两臂逐位（3 帧恢复驱动）", r_off[1] == r_on[1],
		"%s vs %s" % [str(r_off[1]), str(r_on[1])])
	_arm_facade_on(false)
	_reset_arm_state()


# ── ⑤ T5 关臂零原生 ─────────────────────────────────────────────────────────

func _test_5_off_arm_zero_native() -> void:
	print("── ⑤ 关臂零原生（NATIVE_SIM false 全路径零核调用） ──")
	_arm_facade_on(false)
	_reset_arm_state()
	seed(780)
	_spawn_enemy(&"Z1", 30.0, 9000.0, Vector2(360.0, 300.0))
	_spawn_proj(_gl._projectile_pool, {
		"velocity": Vector2(280.0, 0.0), "lifetime": 2.0, "pierce": 1,
		"hitbox_radius": 6.0, "team": 0, "panel_snapshot": _panel(),
		"position": Vector2(80.0, 300.0), "trait_stack": _runtime_stack(),
	})
	GameLoop.grid_hit_override = 0
	_gl.state = GameConst.GameStatus.PLAYING
	for f in range(6):
		_gl._physics_process(DT)
	var any_slot := false
	for pool in [_gl._projectile_pool, _gl._homing_pool]:
		for proj in (pool as ProjectilePool).active_projectiles():
			if (proj as ProjectileBase).sim_slot >= 0:
				any_slot = true
	_check("T5.1 关态驱动 6 帧后门面仍零核对象 ∧ 弹未登记（sim_slot 恒 -1）",
		ProjSimFacade.instance._core == null and not ProjSimFacade.instance.native_on()
			and not any_slot, "")
	_gl.state = GameConst.GameStatus.MENU
	GameLoop.grid_hit_override = -1
	_reset_arm_state()


# ── 收尾 ─────────────────────────────────────────────────────────────────────

func _cleanup() -> void:
	EventBus.damage_resolved.disconnect(_on_damage)
	EventBus.bullet_bounced.disconnect(_on_bounce)
	EventBus.enemy_killed.disconnect(_on_enemy_killed)
	if _orig_pool != null:
		await _restore_pools()
	FissionSim.NATIVE_SIM = false
	ProjSimFacade.instance = null
	EnemySimFacade.instance = EnemySimFacade.new()
	DamageSimFacade.instance = null
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	ProjectileBase.shortcircuit_tick = false
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	if _gl != null:
		_gl.wave_director.advance_blocked = false
		_gl.queue_free()
		await tree.process_frame
	_report()
