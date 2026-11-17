# tests/qa_r299_damage_batch_cases.gd
# R299 全量模拟核·伤害结算批两臂对拍用例体（入口 qa_r299_damage_batch.gd 运行时
# load；cases 禁 test_/qa_ 入口前缀防电池 glob 误收）。方法论 = r239_native_cases 门
# 矩阵 + r233_equiv 同 seed 同构筑双跑容差 0：
# ① T1 门矩阵：NATIVE_SIM 默认 false（关侧零扰动基态）；批口 ClassDB 注册判定；
#    关态门面零实例。
# ② T2 核/参考批双臂逐位（容差 0）：合成批（多池/去重/帽/名额截断/优先级决胜/字典序
#    决胜/Local 池/免疫/盾乘子/暴击三态/同目标多杀/亡目标防御弃/深叠 200 条单池）——
#    resolve_damage_batch（原生）≡ reference_resolve_batch（GDScript 参考位级）。
# ③ T3 fold==aggregate_add 物化等价（60/200 层混诅咒多池）。
# ④ T4 全链双臂对拍（真 GameLoop 帧序 + 真弹真敌 + EventBus 轨迹逐位）：S1 基础多弹
#    /S2 同目标超杀（死亡守卫分块）/S3 多目标穿透（块内回收预测）/S4 回旋刃/S5 元素
#    附着+vuln 池/S6 免疫敌/S8 深叠 60/200 层/S10 正面盾——伤害值/暴击标记序/死亡序
#    /RNG 流终态/管线计数全项逐位。
# ⑤ T5 settle_budget_override≥0 注入臂（桌面 headless 预算帽恒 0——默认臂不可见顺延
#    分叉，注入后两臂顺延-冲刷两帧暴击标记序逐位一致）。
# ⑥ T6 物化口：reads_target_live_state 载体判定+失效；weapon 面板快照 add_total 嵌入
#    +attach 失效重算。
# ⑦ T7 -4 全弃档批臂等价。
# headless 纪律：全树冻结引擎回调（r285 同款）；收尾 static 门复位 + 盘档卫生 + 自清。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const PLAYER_HOME := Vector2(360.0, 980.0)
const HP_BIG := 1.0e9
const SAVE_PATH := "user://meta_save_test.cfg"
const SEED_BASE := 20261117

var tree: SceneTree
var _gl: GameLoop = null
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_settings: Dictionary = {}
var _save_bytes_before: PackedByteArray = PackedByteArray()
# 轨迹订阅器（damage_resolved 保序 + enemy_killed 死亡序——波内序键）
var _trace: Array = []
var _deaths: Array = []
var _uid_ord: Dictionary = {}                 # 敌 uid → 波内序（跨臂漂移重映射）
var _src_ord: Dictionary = {}                 # 弹 uid → 波内序
var _metric_connected := false
var _frame_i: int = 0


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(SEED_BASE)
	_boot()
	PerfGovernor.set_process(false)
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = 3
	PerfGovernor.boost_override = -1
	Meta.set_setting("fx_quality", 2)
	_saved_settings = Meta._settings.duplicate()
	_save_bytes_before = _read_save_bytes()
	_test_1_gate_matrix()
	_test_2_core_vs_reference()
	_test_3_fold_equivalence()
	_test_4_full_chain_dual()
	_test_5_budget_injection()
	_test_6_materialization()
	_test_7_sentinel_drop4()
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


# ── 夹具（qa_r285 同款惯用法） ────────────────────────────────────────────────

func _boot() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "R299DamageBatchQA"
	tree.root.add_child(_gl)
	if not (_gl.boot_ready and _gl.state == GameConst.GameStatus.MENU):
		push_error("[r299dmg] Boot 失败：%s" % str(_gl.boot_fatal))
		_fail += 1
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.wave_director.set("_hard_cap_left", 9999.0)
	_gl.wave_director.advance_blocked = true
	_gl.player.set("xp_need", 1.0e12)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.input_enabled = false
	_gl.player.unlocked_slots = 6
	_gl.player.global_position = PLAYER_HOME
	_freeze_engine_callbacks(_gl)
	if not _metric_connected:
		_metric_connected = true
		EventBus.damage_resolved.connect(_on_damage_resolved)
		EventBus.enemy_killed.connect(_on_enemy_killed)


func _freeze_engine_callbacks(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_engine_callbacks(c)


func _on_damage_resolved(p_result: DamageResult) -> void:
	# 波内序重映射（uid 全局计数器跨臂漂移——r239 先例：比较键用臂内生成序）
	_trace.append([_frame_i, int(_src_ord.get(p_result.source_uid, -1)),
		int(_uid_ord.get(p_result.target_uid, -1)),
		float(p_result.final_value), bool(p_result.is_crit), bool(p_result.killed),
		int(p_result.popup_style), int(p_result.feel_level),
		float(p_result.panel_snapshot), float(p_result.mult_product)])


func _on_enemy_killed(p_enemy: Enemy) -> void:
	_deaths.append(int(_uid_ord.get(p_enemy.uid, -1)))


func _reset_metrics() -> void:
	_trace.clear()
	_deaths.clear()


func _spawn_enemy(p_pos: Vector2, p_hp: float, p_register_elemental := false) -> Enemy:
	var e := (_gl.pools[&"enemy"] as EnemyPool).acquire() as Enemy
	if e == null:
		return null
	e.bucket_host = (_gl.pools[&"enemy"] as EnemyPool).bucket_host
	var data: EnemyData = _gl.registry.get_enemy(&"E1_grunt")
	e.spawn(data, 1, 0)
	e.hp = p_hp
	e.global_position = p_pos
	e.ip_birth_snap()
	if p_register_elemental and _gl.elemental != null:
		_gl.elemental.register_host(e)
	_gl.spawner.active.append(e)
	_uid_ord[e.uid] = _uid_ord.size()
	return e


func _spawn_bullet(p_pos: Vector2, p_vel: Vector2, p_params: Dictionary = {},
		p_team: int = 0) -> ProjectileBase:
	var pool: ProjectilePool = _gl.pools[&"projectile"] as ProjectilePool
	var pb: ProjectileBase = pool.acquire(p_team)
	if pb == null:
		return null
	pb.damage_pipeline = _gl.pipeline
	pb.enemy_grid = _gl.enemy_grid
	pb.pool = pool
	pb.elemental = _gl.elemental
	var params := p_params.duplicate()
	params["position"] = p_pos
	params["velocity"] = p_vel
	params["team"] = p_team
	if not params.has("lifetime"):
		params["lifetime"] = 6.0
	if not params.has("pierce"):
		params["pierce"] = 1
	if not params.has("hitbox_radius"):
		params["hitbox_radius"] = 6.0
	if not params.has("panel_snapshot"):
		params["panel_snapshot"] = {"base_atk": 100.0, "crit_rate": 0.0, "crit_mult": 2.0}
	pb.spawn(params)
	_src_ord[pb.uid] = _src_ord.size()
	return pb


func _field_reset() -> void:
	for p in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles().duplicate():
		(_gl.pools[&"projectile"] as ObjectPool).release(p)
	for p in (_gl.pools[&"homing"] as ProjectilePool).active_projectiles().duplicate():
		(_gl.pools[&"homing"] as ObjectPool).release(p)
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
			(_gl.pools[&"enemy"] as EnemyPool).release(e)
	_gl.spawner.active.clear()
	for s in _gl.active_shards.duplicate():
		(_gl.pools[&"xp"] as XPPool).release(s)
	_gl.active_shards.clear()
	_gl.player.set("hp", 1.0e12)
	_gl.player.global_position = PLAYER_HOME
	_uid_ord.clear()
	_src_ord.clear()
	_frame_i = 0                               # 帧计随场归零（轨迹帧列跨臂可比）
	_reset_metrics()
	DamageSimFacade.instance = null               # 臂间门面重建（批折算缓冲/键表零残留）


func _set_gates(p_boost: int, p_grid: int, p_death: int) -> void:
	PerfGovernor.boost_override = p_boost
	GameLoop.grid_hit_override = p_grid
	GameLoop.death_flush_override = p_death


func _drive(p_frames: int) -> void:
	for i in range(p_frames):
		_frame_i += 1
		_gl._physics_process(DT)


func _stats_snapshot() -> Dictionary:
	return (_gl.pipeline.call(&"stats") as Dictionary).duplicate()


func _rng_fingerprint() -> int:
	var pl := _gl.pipeline as DamagePipeline
	var fp := 0
	for k in pl._rng_streams:
		var rng: RandomNumberGenerator = pl._rng_streams[k]
		fp = fp * 31 + int(rng.state)
	return fp


func _read_save_bytes() -> PackedByteArray:
	if FileAccess.file_exists(SAVE_PATH):
		return FileAccess.get_file_as_bytes(SAVE_PATH)
	return PackedByteArray()


# ── T1 门矩阵 ────────────────────────────────────────────────────────────────

func _test_1_gate_matrix() -> void:
	print("── T1 门矩阵（r239 方法论：默认关态零扰动 + 批口注册判定） ──")
	_check("T1a NATIVE_SIM 默认 true（R298 交付默认开——单点翻回 false 即回退）",
		FissionSim.NATIVE_SIM == true, str(FissionSim.NATIVE_SIM))
	_check("T1b 扩展在场：FissionSimCore 可实例化", FissionSim.native_available())
	var core: RefCounted = ClassDB.instantiate("FissionSimCore")
	_check("T1c 批口已注册：resolve_damage_batch 方法可达",
		core != null and core.has_method(&"resolve_damage_batch"))
	if core != null:
		var probe: Dictionary = core.resolve_damage_batch({"n": 0})
		_check("T1d 批口空批直返（n=0 无出参数组）", int(probe.get("n", -1)) == 0, str(probe))
	_check("T1e 关态门面零实例（bridge 直通——未建 facade）",
		DamageSimFacade.instance == null, str(DamageSimFacade.instance))
	_field_reset()
	FissionSim.NATIVE_SIM = false                # R298 起默认开——关臂检查显式置 false
	_set_gates(1, 1, 1)
	_drive(1)                                   # 关态驱动一帧：bridge 直通仍零实例
	_check("T1f 关态驱动后门面仍零实例（NATIVE_SIM=false 全路径零原生调用）",
		DamageSimFacade.instance == null and FissionSim.NATIVE_SIM == false)
	_field_reset()
	_set_gates(-1, -1, -1)


# ── T2 核/参考批双臂逐位（合成批——schema 全域覆盖） ──────────────────────────

func _mk_batch(p_seed: int) -> Dictionary:
	# 合成批：12 命中 × 混合池（8 池含 uid 去重/帽触发/优先级/字典序并列/负贡献/
	# Local 池）+ 免疫/盾乘子/暴击三态/同目标多杀（t0 三连击致死）
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var keys: Array[StringName] = [&"a", &"b", &"c", &"d", &"e", &"f", &"g", &"h",
		&"l1", &"l2"]
	var n := 12
	var batch := {
		"n": n,
		"flat_ratio_cap": 0.5, "cap_mul_count": 10, "cap_prod": 12.0,
		"r_alarm_ratio": 500.0,
		"base_atk": PackedFloat64Array([100.0, 80.0, 250.0, 40.0, 120.0, 90.0, 60.0, 30.0, 200.0, 75.0, 55.0, 45.0]),
		"flat_bonus": PackedFloat64Array([10.0, -5.0, 200.0, 0.0, 30.0, 8.0, 0.0, 0.0, 90.0, 3.0, 0.0, 0.0]),
		"crit_chance": PackedFloat64Array([0.5, 0.0, 1.0, 0.3, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5]),
		"crit_mult": PackedFloat64Array([2.0, 2.0, 2.5, 1.8, 2.0, 2.2, 2.0, 2.0, 3.0, 2.0, 2.0, 2.0]),
		"crit_rand": PackedFloat64Array(),
		"shield_mult": PackedFloat64Array([1.0, 1.0, 1.0, 1.0, 0.5, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0, 1.0]),
		"target_resist": PackedFloat64Array([0.0, 0.2, 0.0, -0.3, 0.0, 0.1, 0.0, 0.0, 0.15, 0.0, 0.05, 0.0]),
		"target_vuln": PackedFloat64Array(),
		"add_total": PackedFloat64Array([0.3, 0.0, 1.7, 0.0, 0.5, 0.2, 0.0, 0.0, 0.9, 0.1, 0.0, 0.05]),
		"hit_flags": PackedInt32Array([0, 24, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
		"target_idx": PackedInt32Array([0, 1, 2, 3, 4, 0, 0, 5, 2, 6, 7, 8]),
		"immune": PackedByteArray([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]),
		"hp0": PackedFloat64Array([150.0, HP_BIG, 900.0, 50.0, 1000.0, 200.0, 300.0, 400.0, 500.0]),
		"target_dead0": PackedByteArray(),
		"mp_off": PackedInt32Array(),
		"mp_pool": PackedInt32Array(), "mp_uid": PackedInt32Array(),
		"mp_prio": PackedInt32Array(),
		"mp_contrib": PackedFloat64Array(), "mp_cap": PackedFloat64Array(),
		"lp_off": PackedInt32Array(),
		"lp_pool": PackedInt32Array(),
		"lp_contrib": PackedFloat64Array(), "lp_cap": PackedFloat64Array(),
		"pool_key_rank": PackedInt32Array(),
	}
	for i in n:
		batch["crit_rand"].append(rng.randf())
		batch["target_vuln"].append(0.0)
		batch["target_dead0"].append(0)
	# 池条目（命中 0 形态模板：8 池——uid 去重/uid0 线性合并/帽触发/优先级/负贡献）
	var entries := [
		[0, 11, 0.2, 0.0, 0], [1, 11, 0.3, 0.0, 0], [2, 22, 0.25, 0.0, 0],
		[3, 0, 0.4, 0.0, 0], [3, 0, 0.1, 0.0, 0],                  # uid0 线性合并
		[4, 33, 0.35, 0.3, 0], [4, 33, 0.5, 0.3, 0],               # 同实例取优（去重审计）
		[5, 44, 0.15, 0.0, 2], [6, 0, -0.05, 0.0, 0],              # 负贡献
		[7, 55, 0.6, 0.0, 1],
	]
	var pools_per_hit: Array = [
		entries, [], entries, [], entries, entries, entries, entries, entries, entries, entries, entries,
	]
	for i in n:
		batch["mp_off"].append(int(batch["mp_pool"].size()))
		for e: Array in pools_per_hit[i]:
			batch["mp_pool"].append(int(e[0]))
			batch["mp_uid"].append(int(e[1]))
			batch["mp_contrib"].append(float(e[2]))
			batch["mp_cap"].append(float(e[3]))
			batch["mp_prio"].append(int(e[4]))
	batch["mp_off"].append(int(batch["mp_pool"].size()))
	# Local 池（命中 2/8：双 id 混合）
	var locals_per_hit: Array = [
		[], [], [[8, 0.2, 0.0], [9, 0.3, 0.4]], [], [], [], [], [],
		[[8, 0.1, 0.0], [8, 0.2, 0.0], [9, -0.1, 0.0]], [], [], [],
	]
	for i in n:
		batch["lp_off"].append(int(batch["lp_pool"].size()))
		for e: Array in locals_per_hit[i]:
			batch["lp_pool"].append(int(e[0]))
			batch["lp_contrib"].append(float(e[1]))
			batch["lp_cap"].append(float(e[2]))
	batch["lp_off"].append(int(batch["lp_pool"].size()))
	# 键名次（字典序——模拟 intern 表）
	var order: Array = []
	order.resize(keys.size())
	for k in range(order.size()):
		order[k] = k
	var names := keys
	order.sort_custom(func(a, b) -> bool:
		return String(names[a]) < String(names[b]))
	var rank := PackedInt32Array()
	rank.resize(keys.size())
	for pos in range(order.size()):
		rank[order[pos]] = pos
	batch["pool_key_rank"] = rank
	batch["_keys"] = keys
	return batch


func _test_2_core_vs_reference() -> void:
	print("── T2 核/参考批双臂逐位（合成批全域 schema——容差 0） ──")
	var core: RefCounted = ClassDB.instantiate("FissionSimCore")
	var fail_n := 0
	var first_diff := ""
	for s in range(SEED_BASE, SEED_BASE + 6):
		var batch := _mk_batch(s)
		var keys: Array[StringName] = batch["_keys"]
		batch.erase("_keys")
		var nat: Dictionary = core.resolve_damage_batch(batch)
		if nat.get("fallback", false):
			_check("T2 种子 %d 无近似并列回退（构造值域分离）" % s, false, "fallback=true")
			fail_n += 1
			continue
		var ref: Dictionary = DamageSimFacade.reference_resolve_batch(batch, keys)
		var keys_out := ["panel", "mult_product", "local_product", "target_factor",
			"final_value", "ratio", "crit_flag", "killed", "immune", "clamped_flat",
			"compressed", "alarm", "pool_count", "outcome", "hp_after", "dead_after",
			"bd_pool", "bd_agg", "bd_off", "trunc_pool", "trunc_off", "dd_pool",
			"dd_uid", "dd_off"]
		var diff := ""
		for ok in keys_out:
			var a: Variant = nat.get(ok, null)
			var b: Variant = ref.get(ok, null)
			if a != b:
				diff = ok
				break
		if diff != "":
			fail_n += 1
			if first_diff == "":
				first_diff = diff
	_check("T2 核≡参考：6 种子合成批全 24 出参键逐位一致（容差 0）",
		fail_n == 0, "fail=%d first_diff=%s" % [fail_n, first_diff])
	# 深叠批：200 条单池（add_atk 深层等价形态——单池 200 条目求和序）
	var deep := _mk_deep_batch(200)
	var nat2: Dictionary = core.resolve_damage_batch(deep)
	var ref2: Dictionary = DamageSimFacade.reference_resolve_batch(deep, deep["_keys"])
	deep.erase("_keys")
	_check("T2 深叠 200 条单池：核≡参考逐位（含 60/200 层构筑域）",
		not nat2.get("fallback", false)
			and nat2.get("final_value", PackedFloat64Array()) == ref2.get("final_value", PackedFloat64Array())
			and nat2.get("mult_product", PackedFloat64Array()) == ref2.get("mult_product", PackedFloat64Array()),
		"fb=%s" % str(nat2.get("fallback", false)))


func _mk_deep_batch(p_layers: int) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED_BASE + 99
	var keys: Array[StringName] = [&"deep", &"l1"]
	var batch := {
		"n": 3, "flat_ratio_cap": 0.5, "cap_mul_count": 10, "cap_prod": 12.0,
		"r_alarm_ratio": 500.0,
		"base_atk": PackedFloat64Array([80.0, 120.0, 60.0]),
		"flat_bonus": PackedFloat64Array([5.0, 0.0, 2.0]),
		"crit_chance": PackedFloat64Array([0.4, 0.4, 0.4]),
		"crit_mult": PackedFloat64Array([2.0, 2.0, 2.0]),
		"crit_rand": PackedFloat64Array([rng.randf(), rng.randf(), rng.randf()]),
		"shield_mult": PackedFloat64Array([1.0, 1.0, 1.0]),
		"target_resist": PackedFloat64Array([0.0, 0.1, 0.0]),
		"target_vuln": PackedFloat64Array([0.0, 0.0, 0.0]),
		"add_total": PackedFloat64Array([1.0, 0.5, 0.2]),
		"hit_flags": PackedInt32Array([0, 0, 0]),
		"target_idx": PackedInt32Array([0, 1, 2]),
		"immune": PackedByteArray([0, 0, 0]),
		"hp0": PackedFloat64Array([HP_BIG, HP_BIG, HP_BIG]),
		"target_dead0": PackedByteArray([0, 0, 0]),
		"mp_off": PackedInt32Array(), "mp_pool": PackedInt32Array(),
		"mp_uid": PackedInt32Array(), "mp_prio": PackedInt32Array(),
		"mp_contrib": PackedFloat64Array(), "mp_cap": PackedFloat64Array(),
		"lp_off": PackedInt32Array(), "lp_pool": PackedInt32Array(),
		"lp_contrib": PackedFloat64Array(), "lp_cap": PackedFloat64Array(),
		"pool_key_rank": PackedInt32Array([0, 1]),
	}
	for i in 3:
		batch["mp_off"].append(int(batch["mp_pool"].size()))
		for k in range(p_layers):
			batch["mp_pool"].append(0)
			batch["mp_uid"].append(0)              # uid0 线性合并——同池深叠求和序
			batch["mp_contrib"].append(0.001 * float(k + 1))
			batch["mp_cap"].append(0.0)
			batch["mp_prio"].append(0)
	batch["mp_off"].append(int(batch["mp_pool"].size()))
	for i in 3:
		batch["lp_off"].append(0)
	batch["lp_off"].append(0)
	batch["_keys"] = keys
	return batch


# ── T3 fold==aggregate_add 物化等价 ──────────────────────────────────────────

func _mk_add_trait(p_id: String, p_pool_id: StringName, p_value: float, p_stack_max: int) -> TraitData:
	var t := TraitData.new()
	t.id = StringName(p_id)
	t.display_name = p_id
	t.pool = GameConst.PoolClass.ADD
	t.pool_id = p_pool_id
	t.effect_id = &"EF_STAT"
	t.value = p_value
	t.stack_max = p_stack_max
	t.decay_delta = 0.85
	return t


func _mk_mult_trait(p_id: String, p_condition_id: int, p_params: Dictionary,
		p_value: float) -> TraitData:
	var t := TraitData.new()
	t.id = StringName(p_id)
	t.display_name = p_id
	t.pool = GameConst.PoolClass.MULT
	t.pool_id = StringName(p_id)
	t.effect_id = &"EF_STAT"
	t.value = p_value
	t.stack_max = 4
	t.condition = {"condition_id": p_condition_id, "params": p_params}
	return t


func _test_3_fold_equivalence() -> void:
	print("── T3 ③物化等价：fold ≡ aggregate_add（60/200 层混诅咒多池） ──")
	for layers in [60, 200]:
		var stack := TraitStack.new()
		var t_add := _mk_add_trait("R299D_ADD", &"add_atk", 0.1, 5)
		var t_curse := _mk_add_trait("R299D_CURSE", &"add_atk", -0.02, 5)
		for i in range(layers):
			stack.attach(t_add if (i % 7) != 3 else t_curse)
		var entries: Array = stack.aggregate_add_entries()
		var ms := ModifierStack.new()
		ms.aggregate_add(entries, {})
		var fold_sums := ModifierStack.fold_add_pool_sums(entries)
		var same := true
		var detail := ""
		if fold_sums.size() != ms.add_pool_sum.size():
			same = false
			detail = "池数 %d vs %d" % [fold_sums.size(), ms.add_pool_sum.size()]
		else:
			var idx := 0
			for pid in ms.add_pool_sum:
				if fold_sums[idx] != float(ms.add_pool_sum[pid]):
					same = false
					detail = "池 %s 和漂移" % str(pid)
					break
				idx += 1
		if same:
			var total := ModifierStack.fold_add_total(fold_sums)
			var arm_sum := 0.0
			for pid in ms.add_pool_sum:
				arm_sum += float(ms.add_pool_sum[pid])
			same = total == arm_sum
			detail = "total %s vs arm %s" % [str(total), str(arm_sum)]
		_check("T3 %d 层混诅咒：fold 池和/跨池和 ≡ aggregate_add 逐位（求和序守恒）"
			% layers, same, detail)


# ── T4 全链双臂对拍 ──────────────────────────────────────────────────────────

func _dual_run(p_scenario: int, p_frames: int, p_budget_override: int = -1) -> Array:
	# 双臂执行同场景，返回 [关臂轨迹, 开臂轨迹]（含 stats 增量/RNG 终态/敌终态）
	var runs: Array = []
	for arm in 2:
		FissionSim.NATIVE_SIM = (arm == 1)
		_field_reset()
		_set_gates(1, 1, 1)
		var pl := _gl.pipeline as DamagePipeline
		pl.set_rng_seed(SEED_BASE + p_scenario)   # 双臂同种子重置默认流
		if p_budget_override >= 0 or p_budget_override == -4:
			DamagePipeline.settle_budget_override = p_budget_override
		DamageSimFacade.reset_batch_stats()
		_drive(1)                                 # 闩门帧（帧级缓存）
		var stats0 := _stats_snapshot()
		_scenario_setup(p_scenario)
		_drive(p_frames)
		var trace_copy := _trace.duplicate(true)
		var deaths_copy := _deaths.duplicate()
		var stats1 := _stats_snapshot()
		var delta := {}
		for k in stats1:
			delta[k] = int(stats1[k]) - int(stats0.get(k, 0))
		runs.append({
			"trace": trace_copy, "deaths": deaths_copy, "stats": delta,
			"rng": _rng_fingerprint(),
			"batch": DamageSimFacade.batch_stats.duplicate(),
		})
		if p_budget_override >= 0 or p_budget_override == -4:
			DamagePipeline.settle_budget_override = -1
	_set_gates(-1, -1, -1)
	FissionSim.NATIVE_SIM = false
	return runs


func _scenario_setup(p_scenario: int) -> void:
	match p_scenario:
		1:      # 基础多弹单敌（暴击 RNG 序）
			_spawn_enemy(Vector2(360.0, 600.0), HP_BIG)
			for i in range(3):
				_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
					{"pierce": 1, "hitbox_radius": 6.0,
					"panel_snapshot": {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}})
		2:      # 同目标超杀（死亡守卫分块——5 弹 1 敌 250 血）
			_spawn_enemy(Vector2(360.0, 600.0), 250.0)
			for i in range(5):
				_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
					{"pierce": 1, "hitbox_radius": 6.0,
					"panel_snapshot": {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}})
		3:      # 多目标穿透（3 弹×pierce3 × 3 敌——块内回收预测 + 多块）
			for j in range(3):
				_spawn_enemy(Vector2(360.0, 520.0 + float(j) * 40.0), HP_BIG)
			for i in range(3):
				_spawn_bullet(Vector2(360.0, 540.0), Vector2.ZERO,
					{"pierce": 3, "hitbox_radius": 40.0,
					"panel_snapshot": {"base_atk": 50.0, "crit_rate": 0.4, "crit_mult": 2.0}})
		4:      # 回旋刃（ICD+不耗穿透——多帧接触）
			_spawn_enemy(Vector2(360.0, 600.0), HP_BIG)
			_spawn_bullet(Vector2(360.0, 596.0), Vector2(0.0, 2.0),
				{"pierce": 1, "bounces": 2, "boomerang": true, "hitbox_radius": 10.0,
				"panel_snapshot": {"base_atk": 30.0, "crit_rate": 0.6, "crit_mult": 2.0}})
		5:      # 元素附着 + vuln 池（FIR 弹 × 冰冻敌——vuln 乘区注入）
			var e := _spawn_enemy(Vector2(360.0, 600.0), HP_BIG, true)
			e.elemental.chill_timer = 5.0
			e.elemental.vuln_timer = 5.0
			_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
				{"pierce": 2, "hitbox_radius": 6.0, "element": GameConst.Element.FIR,
				"attach_value": 30.0,
				"panel_snapshot": {"base_atk": 60.0, "crit_rate": 0.3, "crit_mult": 2.0}})
		6:      # 免疫敌（elem_immune 位——final=0/IMMUNE 跳字/暴击清除）
			var e6 := _spawn_enemy(Vector2(360.0, 600.0), HP_BIG)
			e6.elem_immune = 1 << GameConst.Element.FIR
			_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
				{"pierce": 2, "hitbox_radius": 6.0, "element": GameConst.Element.FIR,
				"attach_value": 10.0,
				"panel_snapshot": {"base_atk": 80.0, "crit_rate": 0.5, "crit_mult": 2.0}})
		8:      # 深叠 60 层（ADD 60 层 + MULT 深层真边际 + TARGET_HP_BELOW 载体边界）
			var stack8 := TraitStack.new()
			var t_add8 := _mk_add_trait("R299D_S8", &"add_atk", 0.05, 5)
			for i in range(60):
				stack8.attach(t_add8)
			stack8.attach(_mk_mult_trait("R299D_S8M", GameConst.ConditionId.NONE, {}, 0.25))
			stack8.attach(_mk_mult_trait("R299D_S8H", GameConst.ConditionId.TARGET_HP_BELOW,
				{"pct": 0.9}, 0.3))
			var snap8 := {"base_atk": 90.0, "crit_rate": 0.5, "crit_mult": 2.0,
				"flat_bonus": 0.0, "add_entries": stack8.aggregate_add_entries(),
				"add_pool_sums": ModifierStack.fold_add_pool_sums(stack8.aggregate_add_entries()),
				"add_total": 0.0}
			snap8["add_total"] = ModifierStack.fold_add_total(snap8["add_pool_sums"])
			_spawn_enemy(Vector2(360.0, 600.0), 400.0)
			for i in range(4):
				_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
					{"pierce": 1, "hitbox_radius": 6.0, "trait_stack": stack8,
					"panel_snapshot": snap8.duplicate(true)})
		9:      # 200 层深叠（单敌单弹 200 层 ADD——A1 容差 1e-12 域）
			var stack9 := TraitStack.new()
			var t_add9 := _mk_add_trait("R299D_S9", &"add_atk", 0.01, 5)
			for i in range(200):
				stack9.attach(t_add9)
			var entries9: Array = stack9.aggregate_add_entries()
			var snap9 := {"base_atk": 70.0, "crit_rate": 0.5, "crit_mult": 2.0,
				"flat_bonus": 0.0, "add_entries": entries9,
				"add_pool_sums": ModifierStack.fold_add_pool_sums(entries9),
				"add_total": 0.0}
			snap9["add_total"] = ModifierStack.fold_add_total(snap9["add_pool_sums"])
			_spawn_enemy(Vector2(360.0, 600.0), HP_BIG)
			_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
				{"pierce": 1, "hitbox_radius": 6.0, "trait_stack": stack9,
				"panel_snapshot": snap9.duplicate(true)})
		10:     # 正面盾敌（弹A贴敌零向量边路=全额；弹B自玩家侧来=正面折算）
			var e10 := _spawn_enemy(Vector2(360.0, 600.0), HP_BIG)
			e10._frontal_shield = 0.5
			var e10b := _spawn_enemy(Vector2(360.0, 940.0), HP_BIG)
			e10b._frontal_shield = 0.4
			_spawn_bullet(Vector2(360.0, 600.0), Vector2.ZERO,
				{"pierce": 1, "hitbox_radius": 6.0,
				"panel_snapshot": {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}})
			_spawn_bullet(Vector2(360.0, 950.0), Vector2.ZERO,
				{"pierce": 1, "hitbox_radius": 6.0,
				"panel_snapshot": {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}})


func _test_4_full_chain_dual() -> void:
	print("── T4 全链双臂对拍（真帧序 + EventBus 轨迹逐位——容差 0） ──")
	var cases := [
		[1, 2, "基础多弹（暴击标记序）"],
		[2, 3, "同目标超杀（死亡守卫分块）"],
		[3, 4, "多目标穿透（回收预测）"],
		[4, 40, "回旋刃多帧接触"],
		[5, 3, "元素附着+vuln 池"],
		[6, 3, "免疫敌"],
		[8, 4, "60 层深叠+HP 载体边界"],
		[9, 3, "200 层深叠"],
		[10, 2, "正面盾敌"],
	]
	for c: Array in cases:
		var runs := _dual_run(int(c[0]), int(c[1]))
		var off: Dictionary = runs[0]
		var on: Dictionary = runs[1]
		var trace_equal: bool = off["trace"] == on["trace"]
		var diff_detail := "关 %d 条 vs 开 %d 条" % [off["trace"].size(), on["trace"].size()]
		if not trace_equal:
			var found := false
			for ri in range(mini(off["trace"].size(), on["trace"].size())):
				if off["trace"][ri] != on["trace"][ri]:
					diff_detail += " | 首分叉行#%d 关=%s 开=%s" % [ri, str(off["trace"][ri]), str(on["trace"][ri])]
					found = true
					break
			if not found:
				diff_detail += " | 公共前缀全等（长度差）"
		_check("T4-S%s %s：伤害值/暴击标记序/死亡序/跳字段序逐位一致" % [str(c[0]), c[2]],
			trace_equal and off["deaths"] == on["deaths"],
			diff_detail)
		_check("T4-S%s %s：管线计数增量 + RNG 流终态逐位" % [str(c[0]), c[2]],
			off["stats"] == on["stats"] and off["rng"] == on["rng"],
			"stats %s vs %s rng %d/%d" % [str(off["stats"]), str(on["stats"]),
				int(off["rng"]), int(on["rng"])])
		if int(c[0]) in [2, 3, 8]:
			var b: Dictionary = on["batch"]
			_check("T4-S%s 批读数：hits>0 ∧ chunks>0 ∧ fallbacks==0 ∧ serial 守卫零触发"
				% str(c[0]),
				int(b.get("hits", 0)) > 0 and int(b.get("chunks", 0)) > 0
					and int(b.get("fallbacks", 0)) == 0
					and int(b.get("replay_serial_guard", 1)) == 0, str(b))


# ── T5 settle_budget_override 注入臂（顺延-冲刷两帧） ────────────────────────

func _test_5_budget_injection() -> void:
	print("── T5 预算注入臂：override=1 顺延-冲刷两帧——暴击标记序两臂逐位 ──")
	var runs := _dual_run(1, 8, 1)               # 3 弹大血敌 × 8 帧（帽 1<3 对——顺延/冲刷窗口）
	var off: Dictionary = runs[0]
	var on: Dictionary = runs[1]
	_check("T5a 顺延发生：关臂 settle_deferred>0（注入臂预算闸可见——桌面默认恒 0 分叉补面）",
		int(off["stats"].get("settle_deferred", 0)) > 0, str(off["stats"]))
	_check("T5b 冲刷发生：两臂 settle_flush>0（次帧预算冲刷——顺延-冲刷两帧场景成立）",
		int(off["stats"].get("settle_flush", 0)) > 0
			and int(on["stats"].get("settle_flush", 0)) > 0,
		"关 %s 开 %s" % [str(off["stats"]), str(on["stats"])])
	_check("T5c 顺延-冲刷两帧暴击标记序逐位（全轨迹 final/crit/killed/deaths 一致）",
		off["trace"] == on["trace"] and off["deaths"] == on["deaths"],
		"关 %d 条 vs 开 %d 条" % [off["trace"].size(), on["trace"].size()])
	_check("T5d RNG 流终态 + 计数增量逐位（顺延不掷骰/冲刷真结算掷点对齐）",
		off["rng"] == on["rng"] and off["stats"] == on["stats"],
		"rng %d/%d stats 关=%s 开=%s" % [int(off["rng"]), int(on["rng"]),
			str(off["stats"]), str(on["stats"])])


# ── T6 物化口 ────────────────────────────────────────────────────────────────

func _test_6_materialization() -> void:
	print("── T6 乘区物化口：载体判定/失效 + 面板快照 add_total 嵌入 ──")
	var stack := TraitStack.new()
	_check("T6a 空栈非活读载体", stack.reads_target_live_state() == false)
	stack.attach(_mk_mult_trait("R299D_M1", GameConst.ConditionId.NONE, {}, 0.2))
	_check("T6b 常驻 MULT 条件非活读载体", stack.reads_target_live_state() == false)
	stack.attach(_mk_mult_trait("R299D_HP", GameConst.ConditionId.TARGET_HP_BELOW,
		{"pct": 0.5}, 0.3))
	_check("T6c TARGET_HP_BELOW 载体判定真", stack.reads_target_live_state() == true)
	stack.attach(_mk_mult_trait("R299D_SHK", GameConst.ConditionId.TARGET_SHOCKED,
		{}, 0.2))
	_check("T6d TARGET_SHOCKED 载体判定真（复合）", stack.reads_target_live_state() == true)
	# 武器面板快照物化口：WeaponBase 直构 + 栈挂 ADD——add_total ≡ fold ≡ 面板重算
	var w := WeaponBase.new()
	if w.trait_stack == null:
		w.trait_stack = TraitStack.new()
	var t_add := _mk_add_trait("R299D_W", &"add_atk", 0.1, 8)
	for i in range(5):
		w.attach_trait(t_add)
	var snap := w.build_panel_snapshot()
	var entries: Array = snap.get("add_entries", [])
	var expected := ModifierStack.fold_add_total(ModifierStack.fold_add_pool_sums(entries))
	_check("T6e 面板快照 add_total 嵌入 ≡ fold(entries)（物化口数值一致）",
		is_equal_approx(float(snap.get("add_total", -1.0)), expected)
			and absf(float(snap.get("add_total", -1.0)) - 0.5) < 1e-12,
		"add_total=%s" % str(snap.get("add_total", null)))
	w.attach_trait(t_add)                         # 失效面：attach 直清 → 快照重算
	var snap2 := w.build_panel_snapshot()
	_check("T6f attach 失效重算：add_total 随层增长（6 层 0.6）",
		absf(float(snap2.get("add_total", -1.0)) - 0.6) < 1e-12,
		"add_total=%s" % str(snap2.get("add_total", null)))
	w.free()


# ── T7 -4 全弃档批臂 ─────────────────────────────────────────────────────────

func _test_7_sentinel_drop4() -> void:
	print("── T7 -4 全弃档：批臂等价（占位回放 + separate_drop 计数） ──")
	var runs := _dual_run(1, 3, -4)
	var off: Dictionary = runs[0]
	var on: Dictionary = runs[1]
	_check("T7 -4 全弃档两臂对拍：separate_drop 计数 + 零落血轨迹 + RNG 终态逐位",
		off["stats"].get("separate_drop", 0) == on["stats"].get("separate_drop", 0)
			and int(off["stats"].get("separate_drop", 0)) > 0
			and off["trace"] == on["trace"] and off["rng"] == on["rng"],
		"关 %s 开 %s" % [str(off["stats"]), str(on["stats"])])


# ── 收尾（注入口复位 + 盘档卫生 + 自清） ─────────────────────────────────────

func _cleanup() -> void:
	if _metric_connected:
		EventBus.damage_resolved.disconnect(_on_damage_resolved)
		EventBus.enemy_killed.disconnect(_on_enemy_killed)
		_metric_connected = false
	FissionSim.NATIVE_SIM = false
	DamageSimFacade.instance = null
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.OVERKILL_AGGREGATE = false
	var save_after := _read_save_bytes()
	_check("qF 盘档卫生：套件全程 meta_save_test.cfg 字节逐位不变",
		save_after == _save_bytes_before,
		"前 %d B / 后 %d B" % [_save_bytes_before.size(), save_after.size()])
	_check("qH 出厂态终检：三 override==-1 ∧ NATIVE_SIM false ∧ 门面零实例",
		GameLoop.grid_hit_override == -1 and GameLoop.death_flush_override == -1
			and PerfGovernor.boost_override == -1 and FissionSim.NATIVE_SIM == false
			and DamageSimFacade.instance == null)
	if _gl != null and is_instance_valid(_gl):
		_set_gates(-1, -1, -1)
		GameLoop.prof_buckets_frame = false
		GameLoop.grid_hit_frame = false
		GameLoop.death_flush_frame = false
		PerfGovernor.mode_override = -1
		PerfGovernor.tier_override = -1
		PerfGovernor.tier = 3
		PerfGovernor.set_process(true)
		PerfGovernor._test_reset()
		_gl.queue_free()
		await tree.process_frame
		await tree.process_frame
	Meta._settings = _saved_settings
	Meta._save()
	RunSave.clear()
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
