# tests/qa_r301_simtrim_cases.gd（R301 包 B 模拟裁剪用例体——入口运行时加载）
# 方法论 = qa_r299_proj_core 先例：main.tscn 落地 → 全树冻结引擎回调 → 直调
# _gl._physics_process 固定步驱动；同一固定种子跑两臂，逐帧快照 var_to_bytes 全等
# （容差 0）。台架纪律：收尾 static 门复位 + 清场；两臂各自回收全局累加器增量口径。
# 覆盖面（随任务卡逐张补入）：
#   B-T4 弹段批驱一遍过：ProjSimFacade.batch_oneloop_override 0/1 两臂——槽数组（弹序
#     ×sim_slot）、位置数组、事件回放序列（结算/反弹/死亡/回收四序账本）；
#   B-T6 派发订阅者瘦身、B-T7 元素宿主类型化读取：各文件静态开关两臂。
#   B-T6b 遗物效果索引（_owned_effect 线性扫 → 索引，owned 直写自愈）与 has_mult_pool 免转换。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const SCENE_PROJECTILE := "res://scenes/combat/projectiles/ballistic_projectile.tscn"
const SCENE_HOMING := "res://scenes/combat/projectiles/homing_projectile.tscn"
const DT := 1.0 / 60.0
const SEED_T4 := 30140
const POPUP_SCENE := "res://scenes/ui/damage_popup.tscn"

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _uid_ord: Dictionary = {}                # 敌 uid → 波内序（跨臂稳定比较键）
var _dmg_ledger: Array = []                  # EventBus.damage_resolved 序（结算序）
var _bnc_ledger: Array = []                  # EventBus.bullet_bounced 序（反弹序）
var _dth_ledger: Array = []                  # EventBus.enemy_killed 序（死亡序）
var _rxn_ledger: Array = []                  # EventBus.reaction_triggered 序
var _seg_marks: Array = []                   # [段名, 期望断言数, 实际断言数]——脚本错误会静默截断用例段
var _sta_ledger: Array = []                  # EventBus.state_triggered 序
var _rec_pool: ProjectilePool = null         # 弹池台账（回收序）
var _rec_homing: ProjectilePool = null
var _orig_pool: ProjectilePool = null
var _orig_homing: ProjectilePool = null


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
	_seg("B-T4", N_T4, _t4_projectile_batch)
	_seg("B-T5a 主题写去重", N_T5A, _t5a_popup_theme_dedupe)
	_seg("B-T5a 出生计数", N_T5AC, _t5a_popup_spawn_counter)
	_seg("B-T6 modifier_stack", N_T6MS, _t6_modifier_stack)
	_seg("B-T6 relic_handler", N_T6RH, _t6_relic_handler)
	_seg("B-T6b 遗物效果索引", N_T6RI, _t6_relic_effect_idx)
	_seg("B-T6c 遗物乘区注入清单", N_T6HP, _t6c_relic_hit_plan)
	_seg("B-T6e 线上处理器整局双臂", N_T6E, _t6e_e2e_twin)
	_seg("B-T6 hud", N_T6HUD, _t6_hud)
	_seg("B-T6 game_feel", N_T6GF, _t6_game_feel)
	_seg("B-T7", N_T7, _t7_elemental_typed_host)
	_seg("B-T1", N_T1, _t1_beam_cache)
	_seg("B-T2", N_T2, _t2_enemy_visual)
	_seg("B-T3", N_T3, _t3_native_inline)
	_seg("B-T5b", N_T5B, _t5b_popup_trim)
	await _cleanup()
	for m in _seg_marks:
		_check(int(m[2]) == int(m[1]), "%s 段断言数对账（应 %d 实 %d）" % [m[0], m[1], m[2]])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  失败项 | " + f)


const N_T4 := 8
const N_T5A := 6
const N_T5AC := 1
const N_T6MS := 2
const N_T6RH := 2
const N_T6RI := 5
const N_T6HP := 10
const N_T6E := 3
const N_T6HUD := 1
const N_T6GF := 2
const N_T7 := 3
const N_T1 := 12
const N_T2 := 9
const N_T3 := 2
const N_T5B := 7


func _seg(p_name: String, p_expect: int, p_fn: Callable) -> void:
	var before := _pass + _fail
	(p_fn as Callable).call()
	_seg_marks.append([p_name, p_expect, _pass + _fail - before])


func _diff_where(a: Variant, b: Variant, p_path: String = "") -> String:
	# 首个叶级不等处的路径与两臂取值（数组/字典递归下钻）
	if typeof(a) != typeof(b):
		return "%s 类型 %d/%d" % [p_path, typeof(a), typeof(b)]
	if a is Array:
		if (a as Array).size() != (b as Array).size():
			return "%s 长度 %d/%d" % [p_path, (a as Array).size(), (b as Array).size()]
		for i in range((a as Array).size()):
			if not ((a as Array)[i] == (b as Array)[i]):
				return _diff_where((a as Array)[i], (b as Array)[i], "%s[%d]" % [p_path, i])
	elif a is Dictionary:
		if (a as Dictionary).size() != (b as Dictionary).size():
			return "%s 键数 %d/%d" % [p_path, (a as Dictionary).size(), (b as Dictionary).size()]
		for k in (a as Dictionary):
			if not ((a as Dictionary)[k] == (b as Dictionary)[k]):
				return _diff_where((a as Dictionary)[k], (b as Dictionary)[k], "%s.%s" % [p_path, k])
	elif not (a == b):
		return "%s：%s / %s" % [p_path, str(a).left(90), str(b).left(90)]
	return ""


func fail_count() -> int:
	return _fail


func _check(p_ok: bool, p_name: String, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | " + p_name)
	else:
		_fail += 1
		_failures.append(p_name + ("" if p_detail == "" else " | " + p_detail))
		print("FAIL | " + p_name + ("" if p_detail == "" else " | " + p_detail))


# ── 台架 ────────────────────────────────────────────────────────────────────

# ── 局外状态钉「新档」（带绝对参考值的整局 md5 套件用：qa_r301_r4_md5arms / qa_r302_f1_openmd5）──
# T6E 这类整局驱动的仿真结果跟测试档的局外养成/祝福/图鉴/成就/设置走，而测试档各套件共用、
# 会被改写落盘——不钉的话 md5 参考值随之前跑过哪些套件而变。
const META_PIN: Array[String] = [
	"codex_kills", "codex_first_met", "codex_weapons", "codex_traits", "codex_relics", "reaction_seen",
	"boost_intro_seen", "achievements_done", "records", "maps_cleared", "map_records", "daily_records",
	"crystals", "stardust", "stardust_total", "upgrades", "character_id", "unlocked_characters",
	"custom_weapon_id", "blessing_trait_id",
]


func meta_pin_defaults() -> Dictionary:
	# 开局前调用：只在内存里换成新档默认值（设置表清空 = 逐键回退默认表），返回备份给 meta_restore
	var fresh: Node = (load("res://scripts/meta/meta_manager.gd") as GDScript).new()
	var backup: Dictionary = {"_settings": Meta._settings.duplicate(true)}
	for key in META_PIN:
		var cur: Variant = Meta.get(key)
		if cur is Dictionary:
			backup[key] = (cur as Dictionary).duplicate(true)
		else:
			backup[key] = cur
		Meta.set(key, fresh.get(key))
	fresh.free()
	Meta._settings = {}
	Meta._persist_dirty = false
	return backup


func meta_restore(p_backup: Dictionary) -> void:
	# 收尾：整份还原后落盘一次，盘档回到进套件前的样子（驱动期间台架会写盘，写即存）
	for key in META_PIN:
		Meta.set(key, p_backup[key])
	Meta._settings = p_backup["_settings"]
	Meta._save()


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
	EventBus.reaction_triggered.connect(_on_reaction)
	EventBus.state_triggered.connect(_on_state_triggered)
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


func _on_reaction(p_rxn: int, p_pos: Vector2, p_uid: int) -> void:
	_rxn_ledger.append([p_rxn, p_pos.x, p_pos.y, p_uid])


func _on_state_triggered(p_code: int, p_pos: Vector2) -> void:
	_sta_ledger.append([p_code, p_pos.x, p_pos.y])


func _install_rec_pools() -> void:
	# 台账池换装（容量抬到 512 容 300 弹场；软硬帽沿真池，bucket_host 留空）
	_orig_pool = _gl._projectile_pool
	_orig_homing = _gl._homing_pool
	_rec_pool = RecPool.new()
	_rec_pool.name = "R301RecProjectilePool"
	_gl.add_child(_rec_pool)
	_rec_pool.setup(&"projectile", load(SCENE_PROJECTILE), 512)
	_rec_pool.soft_limit = _orig_pool.soft_limit
	_rec_pool.hard_limit = _orig_pool.hard_limit
	_rec_pool.lazy_bucket_release = _orig_pool.lazy_bucket_release
	_rec_pool.prewarm(480)
	_rec_pool.ledger.clear()
	_rec_homing = RecPool.new()
	_rec_homing.name = "R301RecHomingPool"
	_gl.add_child(_rec_homing)
	_rec_homing.setup(&"homing", load(SCENE_HOMING), 64)
	_rec_homing.soft_limit = _orig_homing.soft_limit
	_rec_homing.hard_limit = _orig_homing.hard_limit
	_rec_homing.lazy_bucket_release = _orig_homing.lazy_bucket_release
	_rec_homing.prewarm(48)
	_rec_homing.ledger.clear()
	_gl._projectile_pool = _rec_pool
	_gl.pools[&"projectile"] = _rec_pool
	_gl._homing_pool = _rec_homing
	_gl.pools[&"homing"] = _rec_homing


func _cleanup() -> void:
	if _gl == null:
		return
	EventBus.damage_resolved.disconnect(_on_damage)
	EventBus.bullet_bounced.disconnect(_on_bounce)
	EventBus.enemy_killed.disconnect(_on_enemy_killed)
	EventBus.reaction_triggered.disconnect(_on_reaction)
	EventBus.state_triggered.disconnect(_on_state_triggered)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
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
	FissionSim.NATIVE_SIM = false
	ProjSimFacade.instance = null
	EnemySimFacade.instance = EnemySimFacade.new()
	DamageSimFacade.instance = null
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	ProjectileBase.shortcircuit_tick = false
	_gl.wave_director.advance_blocked = false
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


func _spawn_enemy(p_id: StringName, p_speed: float, p_hp: float, p_pos: Vector2,
		p_behavior: int = -1, p_tags: int = 0) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.bucket_host = pool.bucket_host
	e.spawn(_fixture_data(p_id, GameConst.EnemyBehavior.CHASE if p_behavior < 0 else p_behavior,
		p_speed, p_hp), 1, p_tags)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.global_position = p_pos
	e.ip_birth_snap()
	e._sync_visual()
	_gl.spawner.active.append(e)
	_uid_ord[e.uid] = _uid_ord.size()
	return e


func _panel() -> Dictionary:
	# crit_rate 0 → 全程零暴击掷骰（数值纯确定）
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
	return TraitStack.new().acquire_runtime()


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
		for proj in (p as ProjectilePool).active_projectiles().duplicate():
			if is_instance_valid(proj):
				(p as ProjectilePool).release(proj)


func _release_all_shards() -> void:
	for s in _gl.active_shards.duplicate():
		if is_instance_valid(s):
			(_gl.pools[&"xp"] as ObjectPool).release(s)
	_gl.active_shards.clear()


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


func _arm_facade_on(p_on: bool) -> void:
	FissionSim.NATIVE_SIM = p_on
	ProjSimFacade.instance = ProjSimFacade.new()
	EnemySimFacade.instance = EnemySimFacade.new()
	DamageSimFacade.instance = null


func _md5(p_bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(p_bytes)
	return ctx.finish().hex_encode()


# ══ B-T4 弹段批驱一遍过 ══════════════════════════════════════════════════════

func _t4_set_override(p_v: int) -> void:
	# 改前（开关尚不存在）no-op；改后写静态开关（0=原三遍路径 / 1=一遍过）
	var sc: GDScript = load("res://scripts/core/proj_sim_facade.gd")
	if sc.get("batch_oneloop_override") != null:
		sc.set("batch_oneloop_override", p_v)


func _t4_mk(p_vel: Vector2, p_pos: Vector2, p_extra: Dictionary, p_stack: bool) -> ProjectileBase:
	var params: Dictionary = {
		"velocity": p_vel, "lifetime": p_extra.get("lifetime", 6.0),
		"pierce": p_extra.get("pierce", 2), "bounces": p_extra.get("bounces", 0),
		"hitbox_radius": 6.0, "element": GameConst.Element.KIN,
		"attach_value": 0.0, "generation": p_extra.get("generation", 0),
		"weapon_uid": 0, "team": p_extra.get("team", 0),
		"panel_snapshot": _panel(), "position": p_pos,
	}
	for k in p_extra:
		if not (k in ["lifetime", "pierce", "bounces", "team", "generation"]):
			params[k] = p_extra[k]
	if p_stack:
		params["trait_stack"] = _runtime_stack()
	return _spawn_proj(_gl._projectile_pool, params)


func _t4_field(p_seed: int) -> void:
	# 静态确定性战场：40 高血（命中带）+10 低血（死亡序）
	_uid_ord.clear()
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	for i in range(40):
		_spawn_enemy(StringName("T4g%d" % i), 20.0 + float(i) * 0.8, 5000.0,
			Vector2(60.0 + rng.randf() * 600.0, 240.0 + rng.randf() * 320.0))
	for i in range(10):
		_spawn_enemy(StringName("T4l%d" % i), 0.0, 30.0, Vector2(80.0 + float(i) * 60.0, 600.0))


func _t4_bullets(p_seed: int, p_scale: float) -> Dictionary:
	# 全族弹混排：慢直线/玩家快/回旋/掷斧/收束/回廊/飞剑/加减速/敌弹 efast + homing
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed + 7
	var out := {"n": 0, "linear": [], "pfast": [], "boom": []}
	var pos := func() -> Vector2:
		return Vector2(40.0 + rng.randf() * 640.0, 60.0 + rng.randf() * 840.0)
	var up := func() -> Vector2:
		return Vector2.UP.rotated((rng.randf() - 0.5) * 1.6) * (220.0 + rng.randf() * 260.0)
	for i in range(int(140.0 * p_scale)):
		var pb := _t4_mk((up as Callable).call(), (pos as Callable).call(),
			{"range": 1500.0, "pierce": 2}, false)
		out["n"] = int(out["n"]) + (1 if pb != null else 0)
		out["linear"].append(pb)
	for i in range(int(60.0 * p_scale)):
		var pb := _t4_mk((up as Callable).call(), (pos as Callable).call(),
			{"range": 1500.0, "pierce": 3}, true)
		out["n"] = int(out["n"]) + (1 if pb != null else 0)
		out["pfast"].append(pb)
	var fams: Array = [
		["boom", 30, {"boomerang": true, "range": 260.0, "pierce": 1, "lifetime": 6.0}],
		["axe", 15, {"flight_axe": true, "target_point": Vector2(360.0, 320.0), "pierce": 1}],
		["conv", 15, {"lateral_offset": 90.0, "converge_pct": 0.5, "range": 700.0, "pierce": 1}],
		["corridor", 10, {"corridor": true, "lateral_offset": 40.0, "bounces": 4, "pierce": 2}],
		["sword", 10, {"flight_sword": true, "pierce": 2}],
		["accel", 10, {"accel": 600.0, "range": 900.0, "pierce": 1}],
	]
	for fam in fams:
		for i in range(int(float(fam[1]) * p_scale)):
			var pb := _t4_mk((up as Callable).call(), (pos as Callable).call(), fam[2], false)
			out["n"] = int(out["n"]) + (1 if pb != null else 0)
			if fam[0] == "boom":
				out["boom"].append(pb)
	for i in range(int(20.0 * p_scale)):
		var pb := _t4_mk(Vector2.DOWN.rotated((rng.randf() - 0.5) * 1.2) * (180.0 + rng.randf() * 160.0),
			Vector2(40.0 + rng.randf() * 640.0, 60.0 + rng.randf() * 300.0),
			{"team": 1, "pierce": 1}, false)
		out["n"] = int(out["n"]) + (1 if pb != null else 0)
	var h := func(target: Enemy) -> ProjectileBase:
		return _spawn_proj(_gl._homing_pool, {
			"velocity": Vector2(0.0, -240.0), "lifetime": 6.0, "pierce": 1, "bounces": 0,
			"hitbox_radius": 6.0, "element": GameConst.Element.KIN, "attach_value": 0.0,
			"weapon_uid": 0, "team": 0, "panel_snapshot": _panel(),
			"position": Vector2(360.0, 620.0), "target_uid": target.uid, "turn_rate": 480.0,
			"speed_init": 240.0, "speed_max": 700.0, "accel": 900.0, "arm_delay": 0.15,
			"blast_radius": 45.0, "blast_falloff": 0.6,
		})
	var hom_target: Enemy = _gl.spawner.active[0] as Enemy
	out["home_target"] = hom_target
	for i in range(int(10.0 * p_scale)):
		var pb: ProjectileBase = (h as Callable).call(hom_target if i % 2 == 0 else _gl.spawner.active[1 + i % 39])
		out["n"] = int(out["n"]) + (1 if pb != null else 0)
	return out


func _t4_snap() -> Dictionary:
	# 逐帧快照：弹行（actives 驱动序 × [uid, sim_slot, 位, 速, swept, 行程, 弹跳余, 穿透余, 活]）
	# + 敌行 + 四序账本帧内增量 + 玩家血 + 在册槽数
	var rows := PackedFloat64Array()
	var live_n := 0
	for pool in [_gl._projectile_pool, _gl._homing_pool]:
		for proj in (pool as ProjectilePool).active_projectiles():
			var pb := proj as ProjectileBase
			if pb == null or not is_instance_valid(pb):
				continue
			if pb._live:
				live_n += 1
			rows.append(float(pb.uid))
			rows.append(float(pb.sim_slot))
			rows.append(pb.global_position.x)
			rows.append(pb.global_position.y)
			rows.append(pb.velocity.x)
			rows.append(pb.velocity.y)
			rows.append(pb._swept_prev.x)
			rows.append(pb._swept_prev.y)
			rows.append(pb._traveled)
			rows.append(float(pb.bounces_left))
			rows.append(float(pb.pierce_left))
			rows.append(1.0 if pb._live else 0.0)
	var erows := PackedFloat64Array()
	for e in _gl.spawner.active:
		var en := e as Enemy
		if en == null or not is_instance_valid(en):
			continue
		erows.append(float(int(_uid_ord.get(en.uid, -1))))
		erows.append(en.global_position.x)
		erows.append(en.global_position.y)
		erows.append(en.hp)
		erows.append(1.0 if en.dead else 0.0)
	var d := PackedFloat64Array()
	for r in _dmg_ledger:
		for v in r:
			d.append(float(v))
	var b := PackedFloat64Array()
	for r in _bnc_ledger:
		b.append(float(r[0]))
		b.append(float(r[1]))
	var k := PackedInt64Array()
	for v in _dth_ledger:
		k.append(int(v))
	var rec := PackedInt64Array()
	for v in _rec_pool.ledger:
		rec.append(int(v))
	for v in _rec_homing.ledger:
		rec.append(int(v))
	_dmg_ledger.clear()
	_bnc_ledger.clear()
	_dth_ledger.clear()
	_rec_pool.ledger.clear()
	_rec_homing.ledger.clear()
	var f: ProjSimFacade = ProjSimFacade.instance
	return {"p": rows, "e": erows, "d": d, "b": b, "k": k, "r": rec,
		"hp": _gl.player.hp, "slots": f.slot_count(), "ord": f._order.size(), "live": live_n}


func _drive_arm_t4(p_seed: int, p_override: int, p_mode: String) -> Dictionary:
	var scale := 1.0
	var steps := 300
	match p_mode:
		"mixed":
			scale = 0.3
			steps = 150
		"short":
			scale = 0.15
			steps = 60
	_arm_facade_on(true)
	_reset_arm_state()
	_t4_set_override(p_override)
	seed(p_seed + 1)
	_t4_field(p_seed)
	var bl := _t4_bullets(p_seed, scale)
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var frames: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed + 99
	var tot_d := 0
	var tot_b := 0
	var tot_k := 0
	var tot_r := 0
	var mixed_slot_steps := 0
	var step_us := 0
	var t0 := Time.get_ticks_msec()
	for f in range(steps):
		match p_mode:
			"batch":
				match f:
					20:
						if bl["pfast"][0] != null and is_instance_valid(bl["pfast"][0]):
							(bl["pfast"][0] as ProjectileBase).request_split(3, 40.0, 0.7)
					40:
						if bl["boom"][0] != null and is_instance_valid(bl["boom"][0]):
							(bl["boom"][0] as ProjectileBase).request_split(2, 30.0, 0.5)
					60:
						var ht: Enemy = bl["home_target"]
						if ht != null and is_instance_valid(ht) and not ht.dead:
							ht.apply_damage(1.0e9)
					_:
						if f == 90 or f == 150 or f == 210 or f == 270:
							for i in range(15):
								_t4_mk(Vector2.UP.rotated((rng.randf() - 0.5) * 1.6) * (220.0 + rng.randf() * 260.0),
									Vector2(40.0 + rng.randf() * 640.0, 60.0 + rng.randf() * 840.0),
									{"range": 1500.0, "pierce": 2}, false)
						elif f == 120:
							# 池直还（FORCED 收束——槽经 _recycle→_reset_state 注销）
							var pool := _gl._projectile_pool as ProjectilePool
							var act := pool.active_projectiles()
							for i in range(3):
								var node: Node2D = act[act.size() - 1 - i * 7]
								if is_instance_valid(node):
									pool.release(node)
						elif f == 296:
							# 带外置死两弹（不经归还、留在 actives——原路径步首清扫摘槽后落混合态）
							var pool2 := _gl._projectile_pool as ProjectilePool
							var act2 := pool2.active_projectiles()
							for i in range(2):
								var pb2 := act2[act2.size() - 1 - i * 11] as ProjectileBase
								if pb2 != null and is_instance_valid(pb2):
									pb2._live = false
			"mixed":
				if f == 10 or f == 60:
					var pool3 := _gl._projectile_pool as ProjectilePool
					var act3 := pool3.active_projectiles()
					var pb3 := act3[5] as ProjectileBase
					ProjSimFacade.note_release(pb3)           # 先摘槽
					pb3._tick_dispatch_armed = (f == 10)       # 帧 10 起资格外 → 混合态；帧 60 复原
			"short":
				if f == 10:
					ProjectileBase.shortcircuit_tick = true
				elif f == 15:
					ProjectileBase.shortcircuit_tick = false
		var t_step := Time.get_ticks_usec()
		_gl._physics_process(DT)
		step_us += Time.get_ticks_usec() - t_step
		var s := _t4_snap()
		if int(s["live"]) - int(s["slots"]) >= 1:
			mixed_slot_steps += 1
		tot_d += (s["d"] as PackedFloat64Array).size() / 4
		tot_b += (s["b"] as PackedFloat64Array).size() / 2
		tot_k += (s["k"] as PackedInt64Array).size()
		tot_r += (s["r"] as PackedInt64Array).size()
		frames.append(s)
	var ms := Time.get_ticks_msec() - t0
	_gl.state = GameConst.GameStatus.MENU
	ProjectileBase.shortcircuit_tick = false
	_t4_set_override(-1)
	var out := {"frames": frames, "ms": ms, "n": int(bl["n"]), "dmg": int(tot_d), "bnc": int(tot_b),
		"dth": int(tot_k), "rec": int(tot_r), "mixed_steps": mixed_slot_steps, "step_us": step_us}
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	return out


func _t4_projectile_batch() -> void:
	print("── B-T4 弹段批驱一遍过：开关 0（原三遍路径）/ 1（一遍过）两臂，容差 0 ──")
	var ms_pair := {}
	for mode in ["batch", "mixed", "short"]:
		var a: Dictionary = _drive_arm_t4(SEED_T4, 0, mode)
		var b: Dictionary = _drive_arm_t4(SEED_T4, 1, mode)
		var ba := var_to_bytes(a["frames"])
		var bb := var_to_bytes(b["frames"])
		print("T4REF mode=%s override=0 md5=%s bytes=%d 驱动耗时=%dms" % [mode, _md5(ba), ba.size(), a["ms"]])
		print("T4REF mode=%s override=1 md5=%s bytes=%d 驱动耗时=%dms" % [mode, _md5(bb), bb.size(), b["ms"]])
		print("T4STAT mode=%s 弹数=%d 结算事件=%d 反弹=%d 死亡=%d 回收=%d 活弹无槽(混合态)的步=%d"
			% [mode, a["n"], a["dmg"], a["bnc"], a["dth"], a["rec"], a["mixed_steps"]])
		var fa: Array = a["frames"]
		var fb: Array = b["frames"]
		var ok := fa.size() == fb.size()
		var detail := ""
		if ok:
			for i in range(fa.size()):
				if var_to_bytes(fa[i]) != var_to_bytes(fb[i]):
					ok = false
					detail = "第 %d 帧失配" % i
					break
		if ok:
			detail = "%d 帧逐位全等（槽数组/位置数组/结算序/反弹序/死亡序/回收序）" % fa.size()
		_check(ok, "B-T4 %s 两臂逐帧全等" % mode, detail)
		ms_pair[mode] = [a["ms"], b["ms"]]
		print("T4TIME mode=%s 仅计 _physics_process 累计：原路径 %.1f ms / 一遍过 %.1f ms（%d 步）"
			% [mode, a["step_us"] / 1000.0, b["step_us"] / 1000.0, (a["frames"] as Array).size()])
	var sc: GDScript = load("res://scripts/core/proj_sim_facade.gd")
	if sc.get("batch_oneloop_override") != null:
		sc.set("batch_oneloop_override", 0)
		var rb0: Variant = sc.get("batch_oneloop_override")
		sc.set("batch_oneloop_override", 1)
		var rb1: Variant = sc.get("batch_oneloop_override")
		sc.set("batch_oneloop_override", -1)
		_check(rb0 == 0 and rb1 == 1 and int(sc.get("batch_oneloop_override")) == -1,
			"B-T4 静态开关 batch_oneloop_override 写入可读回（两臂确经不同路径）",
			"rb0=%s rb1=%s" % [str(rb0), str(rb1)])
	else:
		_check(false, "B-T4 静态开关 batch_oneloop_override 缺失（源码未落地）", "")
	var ab: Dictionary = _drive_arm_t4(SEED_T4, 1, "batch")
	_check(int(ab["dmg"]) > 50 and int(ab["bnc"]) > 0 and int(ab["dth"]) > 0 and int(ab["rec"]) > 0,
		"B-T4 对拍场面非空（结算/反弹/死亡/回收四账本均有事件）",
		"dmg=%d bnc=%d dth=%d rec=%d" % [ab["dmg"], ab["bnc"], ab["dth"], ab["rec"]])
	_check(int(ab["mixed_steps"]) == 0, "B-T4 batch 臂全程在册槽数==弹数（未落混合态）",
		"mixed_steps=%d n=%d" % [ab["mixed_steps"], ab["n"]])
	var mb: Dictionary = _drive_arm_t4(SEED_T4, 1, "mixed")
	_check(int(mb["mixed_steps"]) > 0 and int(mb["mixed_steps"]) < 60,
		"B-T4 mixed 臂确经混合态（帧 10-59 活弹无槽）", "mixed_steps=%d" % mb["mixed_steps"])
	_check(ClassDB.class_exists("FissionProjCore") and ProjSimFacade.new().native_on(),
		"B-T4 原生弹核在位（FissionProjCore）", "")
	print("B-T4 信息 | batch 臂 %d 弹 × 300 步驱动耗时：原路径 %d ms / 一遍过 %d ms"
		% [ab["n"], ms_pair["batch"][0], ms_pair["batch"][1]])


# ══ B-T5a 跳字去重复主题覆盖写 ════════════════════════════════════════════════

func _t5a_view(p_pop: DamagePopup) -> Array:
	# 显示面快照：Label（可见/文本/填充/描边/描边宽/字型/尺寸/乘色）+ 位图字形序列 + 弹体变换
	var out: Array = [p_pop.style, p_pop.element, p_pop.merged_value, p_pop.rxn_stat, p_pop.text_mode]
	var lbl: Label = p_pop._label
	if lbl != null and lbl.visible:                   # 隐藏的 Label（位图臂）不属显示面
		out.append([lbl.visible, lbl.text, lbl.get_theme_color("font_color"),
			lbl.get_theme_color("font_outline_color"), lbl.get_theme_constant("outline_size"),
			lbl.get_theme_font("font").get_instance_id(), lbl.size, lbl.self_modulate, lbl.position])
	else:
		out.append(null)
	var dec := ""
	for sp in p_pop._glyph_sprites:
		if is_instance_valid(sp) and sp.visible:
			var cx := int(floor(sp.region_rect.position.x / float(PopupGlyphAtlas.CELL)))
			var cy := int(floor(sp.region_rect.position.y / float(PopupGlyphAtlas.CELL)))
			dec += String.chr(PopupGlyphAtlas.glyph_code_at(cy * PopupGlyphAtlas.COLS + cx))
	out.append(dec)
	out.append(p_pop.scale)
	out.append(p_pop.position)
	return out


func _t5a_arm(p_dedupe: bool, p_bitmap: bool) -> Dictionary:
	var src: GDScript = load("res://scripts/ui/damage_popup.gd")
	src.set("theme_write_dedupe", p_dedupe)
	DamagePopup.bitmap_override = 1 if p_bitmap else 0
	DamagePopup.defer_first_layout = -1
	var pool := PopupPool.new()
	pool.setup(&"r301_popup_t5a", load(POPUP_SCENE) as PackedScene, 16)
	tree.root.add_child(pool)
	pool.prewarm(16)
	var views: Array = []
	var writes: Array = []
	var nodes: Array = []
	var w0 := int(src.get("theme_override_writes"))
	var rx_a := GameConst.ReactionType.RXN_FIR_ICE
	var rx_b := GameConst.ReactionType.RXN_FIR_LTG
	# ① 反应 → 归还（合并窗内再刷一次）
	var pop := pool.acquire() as DamagePopup
	nodes.append(pop.get_instance_id())
	pop.show_popup(Vector2(100.0, 200.0), 1284.0, GameConst.PopupStyle.REACTION, 7101, 0, rx_a)
	pop.tick(DT)
	views.append(_t5a_view(pop))
	pop.merge(100.0)
	pop.tick(DT)
	views.append(_t5a_view(pop))
	pool.release(pop)
	writes.append(int(src.get("theme_override_writes")) - w0)
	w0 = int(src.get("theme_override_writes"))
	# ② 反应（另一反应类型）→ 归还
	var pop2 := pool.acquire() as DamagePopup
	nodes.append(pop2.get_instance_id())
	pop2.show_popup(Vector2(120.0, 220.0), 55.0, GameConst.PopupStyle.REACTION, 7102, 0, rx_b)
	pop2.tick(DT)
	views.append(_t5a_view(pop2))
	pool.release(pop2)
	writes.append(int(src.get("theme_override_writes")) - w0)
	w0 = int(src.get("theme_override_writes"))
	# ③ 纯数值（位图臂或 Label 臂）→ 归还
	var pop3 := pool.acquire() as DamagePopup
	nodes.append(pop3.get_instance_id())
	pop3.show_popup(Vector2(140.0, 240.0), 55.0, GameConst.PopupStyle.NORMAL, 7103, 0,
		GameConst.Element.FIR)
	pop3.tick(DT)
	views.append(_t5a_view(pop3))
	pool.release(pop3)
	writes.append(int(src.get("theme_override_writes")) - w0)
	w0 = int(src.get("theme_override_writes"))
	# ④ 数值（异元素 CRIT，经 Label 臂）→ 归还
	var pop4 := pool.acquire() as DamagePopup
	nodes.append(pop4.get_instance_id())
	pop4.show_popup(Vector2(160.0, 260.0), 1234.0, GameConst.PopupStyle.CRIT, 7104, 2,
		GameConst.Element.LTG)
	pop4.tick(DT)
	views.append(_t5a_view(pop4))
	pool.release(pop4)
	writes.append(int(src.get("theme_override_writes")) - w0)
	w0 = int(src.get("theme_override_writes"))
	# ⑤ 同反应再来（值变）→ 合并 → 归还
	var pop5 := pool.acquire() as DamagePopup
	nodes.append(pop5.get_instance_id())
	pop5.show_popup(Vector2(180.0, 280.0), 7.0, GameConst.PopupStyle.REACTION, 7105, 0, rx_a)
	pop5.tick(DT)
	views.append(_t5a_view(pop5))
	pop5.merge(3.0)
	pop5.tick(DT)
	views.append(_t5a_view(pop5))
	pool.release(pop5)
	writes.append(int(src.get("theme_override_writes")) - w0)
	src.set("theme_write_dedupe", true)
	DamagePopup.bitmap_override = -1
	pool.free()
	return {"views": views, "writes": writes, "nodes": nodes, "bitmap": p_bitmap and PopupGlyphAtlas.ready()}


func _t5a_popup_theme_dedupe() -> void:
	print("── B-T5a 跳字去重复主题覆盖写：theme_write_dedupe false（改前每次写）/ true（去重）两臂 ──")
	var numbers_prev: bool = bool(Meta.settings("damage_numbers_on"))
	Meta.set_setting("damage_numbers_on", true)
	if not PopupGlyphAtlas.ready():
		PopupGlyphAtlas.build_all()                         # headless 烤图集（r225 先例）——位图臂可测
	var bitmap_ready := PopupGlyphAtlas.ready()
	var old_label := _t5a_arm(false, false)
	var new_label := _t5a_arm(true, false)
	var old_bmp := _t5a_arm(false, true)
	var new_bmp := _t5a_arm(true, true)
	var wo: Array = old_label["writes"]
	var wn: Array = new_label["writes"]
	var ob: Array = old_bmp["writes"]
	var nb: Array = new_bmp["writes"]
	print("T5A 写入次数 Label 臂：改前=%s 去重=%s（依次：反应+合并→归还 / 另一反应→归还 / 数值→归还 / CRIT 异元素→归还 / 同反应+合并→归还）"
		% [str(wo), str(wn)])
	print("T5A 写入次数 位图臂：改前=%s 去重=%s（图集就绪=%s）" % [str(ob), str(nb), str(bitmap_ready)])
	_check(int(wo[0]) + int(wo[1]) >= 22, "B-T5a 改前口径：反应→归还→反应→归还 主题覆盖写入 ≥ 22",
		"%d" % (int(wo[0]) + int(wo[1])))
	_check(int(wn[0]) + int(wn[1]) <= 10, "B-T5a 去重后：反应→归还→反应→归还 主题覆盖写入 ≤ 10",
		"%d" % (int(wn[0]) + int(wn[1])))
	_check(bitmap_ready and int(nb[2]) == 0 and int(ob[2]) > 0,
		"B-T5a 曾为反应标签的池件再当纯数值（位图臂）：起字+归还写入增量 = 0（改前 %s）" % str(ob[2]),
		"就绪=%s 去重=%s" % [str(bitmap_ready), str(nb[2])])
	for pair in [["Label 臂", old_label, new_label], ["位图臂", old_bmp, new_bmp]]:
		var arm: Dictionary = pair[1]
		var one_node := true
		for id in arm["nodes"]:
			one_node = one_node and id == arm["nodes"][0]
		var vo: Array = pair[1]["views"]
		var vn: Array = pair[2]["views"]
		var first_diff := -1
		for i in range(vo.size()):
			if var_to_bytes(vo[i]) != var_to_bytes(vn[i]):
				first_diff = i
				break
		_check(one_node and first_diff < 0, "B-T5a %s 显示输出两臂逐位一致（文本/填充/描边/描边宽/字型/尺寸/乘色/字形序列，%d 个快照，同一池件复用）"
			% [pair[0], vo.size()],
			"首异快照=%d 同一池件=%s" % [first_diff, str(one_node)] if (first_diff >= 0 or not one_node) else "")
	_check(int(wn[3]) > 0, "B-T5a 数值 Label 臂经反应残留后仍还原出厂五值（写入 > 0）",
		str(wn[3]))
	Meta.set_setting("damage_numbers_on", numbers_prev)


func _t5a_popup_spawn_counter() -> void:
	print("── B-T5a 起字计数 DebugStats popup_spawn（保帧模式两个起字口）──")
	var numbers_prev: bool = bool(Meta.settings("damage_numbers_on"))
	Meta.set_setting("damage_numbers_on", true)
	var pool := PopupPool.new()
	pool.setup(&"r301_popup_t5b", load(POPUP_SCENE) as PackedScene, 16)
	tree.root.add_child(pool)
	pool.prewarm(16)
	var pm := PopupManager.new()
	pm.setup(pool)
	pm.baseline_provider = Callable()
	var b0: int = PerfGovernor.boost_override
	PerfGovernor.boost_override = 1
	var c0 := DebugStats.get_counter(&"popup_spawn")
	var r := DamageResult.new()
	r.final_value = 50.0
	r.target_uid = 9101
	r.pos = Vector2(360.0, 640.0)
	r.popup_style = GameConst.PopupStyle.NORMAL
	pm.on_damage_resolved(r)                                 # 保帧模式：只聚合进 W8 帧账
	var c_agg := DebugStats.get_counter(&"popup_spawn") - c0
	pm.on_w8_detonated(Vector2(360.0, 640.0), 9101)
	var c_w8 := DebugStats.get_counter(&"popup_spawn") - c0
	pm.on_reaction_triggered(GameConst.ReactionType.RXN_ICE_LTG, Vector2(360.0, 640.0), 9102)
	var c_rxn := DebugStats.get_counter(&"popup_spawn") - c0
	PerfGovernor.boost_override = b0
	_check(c_agg == 0 and c_w8 == 1 and c_rxn == 2 and pm.active_popups == 2,
		"B-T5a popup_spawn 计数：W8 引爆大字 +1、反应文字标签 +1（聚合入口不计）",
		"agg=%d w8=%d rxn=%d active=%d" % [c_agg, c_w8, c_rxn, pm.active_popups])
	pm.free()
	pool.free()
	Meta.set_setting("damage_numbers_on", numbers_prev)


# ══ B-T6 派发订阅者瘦身 ════════════════════════════════════════════════════════

func _t6_mult_entries(p_rng: RandomNumberGenerator, p_n: int, p_uids: Array) -> Array[Dictionary]:
	var pools: Array[StringName] = [&"p_a", &"p_b", &"p_c", &"p_d", &"p_e", &"p_f", &"p_g"]
	var out: Array[Dictionary] = []
	for i in range(p_n):
		out.append({"pool_id": pools[p_rng.randi_range(0, 6)],
			"source_uid": p_uids[p_rng.randi_range(0, p_uids.size() - 1)],
			"contrib": p_rng.randf_range(0.01, 1.5),
			"cap_pool": [0.0, 0.5, 2.0][p_rng.randi_range(0, 2)],
			"priority": p_rng.randi_range(0, 2)})
	return out


func _t6_fixed_rng(p_seed: int) -> RandomNumberGenerator:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	return rng


func _t6_modifier_stack() -> void:
	print("── B-T6 modifier_stack：字典路径（现默认）/ typed 路径（工作数组改成员缓冲）两臂对拍 ──")
	var src: GDScript = load("res://scripts/core/damage/modifier_stack.gd")
	var arms: Array = []
	for typed in [false, true]:
		src.set("AGG_TYPED", typed)
		var rng := RandomNumberGenerator.new()
		rng.seed = 30601
		var out: Array = []
		for c in range(300):
			var mults := _t6_mult_entries(rng, rng.randi_range(1, 24), [0, 0, 11, 12, 13, 77])
			var adds: Array[Dictionary] = []
			for i in range(rng.randi_range(0, 8)):
				adds.append({"pool_id": [&"p_a", &"p_b", &"p_c", &"p_g"][rng.randi_range(0, 3)],
					"layer": rng.randi_range(1, 5), "contrib": rng.randf_range(-0.2, 0.3),
					"decay_delta": [0.0, 0.7, 1.0][rng.randi_range(0, 2)],
					"is_curse": rng.randf() < 0.1})
			var locals: Array[Dictionary] = []
			for i in range(rng.randi_range(0, 5)):
				locals.append({"local_id": [&"l_a", &"l_b", &"l_c"][rng.randi_range(0, 2)],
					"contrib": rng.randf_range(0.0, 0.4),
					"cap_local": [0.0, 0.5][rng.randi_range(0, 1)]})
			var st := ModifierStack.new()
			st.audit = DamageAudit.new()
			st.aggregate_add(adds, {})
			st.apply_flat(rng.randf_range(0.0, 0.5), 100.0, 0.5)
			st.aggregate_mults(mults, rng.randi_range(0, 7), [1.0, 2.5, 9.0, 100.0][rng.randi_range(0, 3)])
			st.aggregate_local(locals)
			out.append([st.add_pool_sum.keys(), st.add_pool_sum.values(), st.flat_clamped,
				st.mult_pools.keys(), st.mult_pools.values(), st.resolved_mults.duplicate(true),
				st.product_clamped, st.local_product, st.audit.truncated_mults.duplicate(),
				st.audit.compressed, st.audit.pool_count, st.audit.mult_product,
				st.audit.clamped_flat, st.audit.dedup_defense.duplicate(true)])
		arms.append(out)
	src.set("AGG_TYPED", false)
	var first_diff := -1
	for i in range(300):
		if not (arms[0][i] == arms[1][i]):
			first_diff = i
			break
	var nonempty_trunc := 0
	var nonempty_dedup := 0
	for row in arms[0]:
		nonempty_trunc += 1 if (row[8] as Array).size() > 0 else 0
		nonempty_dedup += 1 if (row[13] as Array).size() > 0 else 0
	_check(first_diff < 0, "B-T6 modifier_stack 两臂 300 例逐位一致（乘区表/名额截断/整体钳/审计；含截断 %d 例、去重防御 %d 例）"
		% [nonempty_trunc, nonempty_dedup], "首异例=%d" % first_diff)
	# 第二次聚合不改写第一次调用留在审计里的数组
	src.set("AGG_TYPED", true)
	var st2 := ModifierStack.new()
	st2.audit = DamageAudit.new()
	st2.aggregate_mults(_t6_mult_entries(_t6_fixed_rng(7), 18, [0, 11, 11, 12, 77, 77]), 2, 1.0e9)
	var held_t: Array = st2.audit.truncated_mults
	var held_t_copy: Array = held_t.duplicate()
	var held_d: Array = st2.audit.dedup_defense
	var held_d_copy: Array = held_d.duplicate()
	st2.add_pool_sum.clear()                              # 管线 _acquire_stack 同口径重置
	st2.mult_pools.clear()
	st2.resolved_mults.clear()
	st2.audit = DamageAudit.new()
	st2.aggregate_mults(_t6_mult_entries(_t6_fixed_rng(8), 9, [0, 12, 13]), 5, 2.0)
	_check(held_t.size() > 0 and held_d.size() > 0 and held_t == held_t_copy and held_d == held_d_copy,
		"B-T6 modifier_stack 第二次聚合不改写第一次留在审计里的数组（截断 %d 项 / 去重 %d 项）"
		% [held_t.size(), held_d.size()])
	src.set("AGG_TYPED", false)
	# 微基准（信息项）：14 条目 6 池 × 20000 次
	var bench := _t6_mult_entries(_t6_fixed_rng(9), 14, [0, 11, 12, 13, 77, 90])
	var bench_us: Array = []
	for typed2 in [false, true, false, true]:
		src.set("AGG_TYPED", typed2)
		var st3 := ModifierStack.new()
		st3.audit = DamageAudit.new()
		var t0 := Time.get_ticks_usec()
		for it in range(20000):
			st3.mult_pools.clear()
			st3.resolved_mults.clear()
			st3.aggregate_mults(bench, 6, 1.0e9)
		bench_us.append(Time.get_ticks_usec() - t0)
	src.set("AGG_TYPED", false)
	print("B-T6 信息 | modifier_stack.aggregate_mults 微基准（14 条目 6 池，20000 次）：字典路径 %.2f / %.2f µs 次，typed 成员缓冲 %.2f / %.2f µs 次"
		% [bench_us[0] / 20000.0, bench_us[2] / 20000.0, bench_us[1] / 20000.0, bench_us[3] / 20000.0])


func _t6_relic_arm(p_cache: bool) -> Array:
	var src: GDScript = load("res://scripts/loop/relic_handler.gd")
	src.set("dmg_guard_cache", p_cache)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_uid_ord.clear()
	seed(30610)
	var h := RelicHandler.new()
	h.rng.seed = 30611
	h.player = _gl.player
	_gl.player.respawn()
	_gl.player.hp = _gl.player.max_hp
	var mk := func(p_fx: StringName, p_listen: bool) -> RelicData:
		var d := RelicData.new()
		d.id = StringName("r301_" + String(p_fx))
		d.effect_id = p_fx
		if p_listen:
			d.listen_events = [&"damage_resolved"] as Array[StringName]
		d.params = {"chance": 0.9, "cd": 0.2, "icd": 0.1, "heal_pct_max_hp": 0.02,
			"pct": 0.9, "boss_pct": 0.9}
		return d
	h.owned.append((mk as Callable).call(&"REL_EF_CRIT_CHAIN", true))
	h.owned.append((mk as Callable).call(&"REL_EF_CRIT_LIFESTEAL", true))
	h.owned.append((mk as Callable).call(&"REL_EF_GUILLOTINE", true))
	var foes: Array = []
	for i in range(10):
		var e := _spawn_enemy(StringName("T6e%d" % i), 0.0, 100.0, Vector2(100.0 + i * 50.0, 300.0),
			-1, GameConst.TAG_ELITE if i < 4 else 0)
		foes.append(e)
		h._uid_target_refs[e.uid] = e
	var out: Array = []
	var rng := RandomNumberGenerator.new()
	rng.seed = 30612
	for i in range(400):
		var foe := foes[rng.randi_range(0, 9)] as Enemy
		var r := DamageResult.new()
		r.is_crit = rng.randf() < 0.7
		r.source_uid = 0
		r.target_uid = foe.uid
		r.final_value = 3.0
		r.deferred_merge = rng.randf() < 0.2
		r.killed = rng.randf() < 0.1
		if rng.randf() < 0.3:
			r.pool_breakdown[&"elite_dmg"] = 1.0
		if rng.randf() < 0.3:
			r.pool_breakdown[&"bounce_dmg"] = 1.0
		h._process_damage_resolved(r)
		h.tick(1.0 / 60.0)
		if i == 150:
			h.owned.append((mk as Callable).call(&"REL_EF_OTHER", true))      # owned 规模变——缓存须重算
		if i == 260:
			h.owned.remove_at(0)                                    # 摘掉暴击谐振——守卫须翻假
		out.append([h.crit_chain_resets, h.elite_dmg_hits, h.momentum_hits,
			_gl.player.hp, h._crit_chain_cd_left, h._lifesteal_cd_left,
			foes.map(func(f): return [(f as Enemy).hp, (f as Enemy).dead])])
	src.set("dmg_guard_cache", true)
	_release_all_enemies()
	return out


func _t6_relic_handler() -> void:
	print("── B-T6 relic_handler：damage_resolved 三守卫缓存 关/开 两臂 ──")
	var a: Array = _t6_relic_arm(false)
	var b: Array = _t6_relic_arm(true)
	var first_diff := -1
	for i in range(a.size()):
		if not (a[i] == b[i]):
			first_diff = i
			break
	var resets_a := int(a[259][0])
	var resets_b := int(b[259][0])
	var resets_a_end := int(a[399][0])
	resets_a = int(a[260][0])
	resets_b = int(b[260][0])
	_check(first_diff < 0, "B-T6 relic_handler 两臂 400 次结算逐位一致（谐振重置/遥测计数/玩家血/内冷/敌血与死亡；含 owned 增、删各一次）",
		"首异=%d" % first_diff)
	_check(resets_a > 0 and resets_a == resets_b and resets_a_end == resets_a,
		"B-T6 relic_handler 对拍场面非空（前 260 次有谐振重置 %d 次；摘除后 140 次不再重置）" % resets_a,
		"前=%d 后=%d" % [resets_a, resets_a_end])


func _t6_relic_effect_idx() -> void:
	print("── B-T6b 遗物效果索引：_owned_effect 线性扫/索引 两臂 + owned 直写自愈 + has_mult_pool 免转换 ──")
	var h := RelicHandler.new()
	var mk := func(p_fx: StringName) -> RelicData:
		var d := RelicData.new()
		d.id = StringName("ri_" + String(p_fx))
		d.effect_id = p_fx
		return d
	var a: RelicData = (mk as Callable).call(&"REL_EF_A")
	var a2: RelicData = (mk as Callable).call(&"REL_EF_A")
	var b: RelicData = (mk as Callable).call(&"REL_EF_B")
	var c: RelicData = (mk as Callable).call(&"REL_EF_C")
	for d: RelicData in [a, a2, b, c]:
		h.owned.append(d)
	var queries: Array[StringName] = [&"REL_EF_A", &"REL_EF_B", &"REL_EF_C", &"REL_EF_NONE"]
	var scan_res: Array = []
	for fx in queries:
		scan_res.append(h._owned_effect_scan(fx))
	var idx_res: Array = []
	for fx in queries:
		idx_res.append(h._owned_effect(fx))
	_check(idx_res == scan_res and idx_res[0] == a and idx_res[3] == null,
		"B-T6b 索引与线性扫同件（同效果两件取先挂的那件；未持有 = null）",
		"首异=%s" % str([idx_res, scan_res]))
	# 直写自愈：追加 → 可见；摘掉首件 → 同效果翻到次件；再补一件别的效果（条数复原）→ 新件可查、其余不变
	var d1: RelicData = (mk as Callable).call(&"REL_EF_D")
	h.owned.append(d1)
	var ok_append: bool = h._owned_effect(&"REL_EF_D") == d1
	h.owned.remove_at(0)
	var ok_remove: bool = h._owned_effect(&"REL_EF_A") == a2
	var a3: RelicData = (mk as Callable).call(&"REL_EF_Z")
	h.owned.append(a3)
	var ok_swap: bool = h._owned_effect(&"REL_EF_Z") == a3 and h._owned_effect(&"REL_EF_B") == b
	ok_swap = ok_swap and h._owned_effect(&"REL_EF_A") == a2 and h._owned_effect(&"REL_EF_D") == d1
	_check(ok_append and ok_remove and ok_swap,
		"B-T6b owned 直写自愈（追加/摘除/摘一件又补一件 条数复原）",
		"追加=%s 摘除=%s 补件=%s" % [ok_append, ok_remove, ok_swap])
	# 原件效果号被改：命中项核对该件效果未改，不符整体重扫
	c.effect_id = &"REL_EF_X"
	var ok_mut: bool = h._owned_effect(&"REL_EF_C") == null and h._owned_effect(&"REL_EF_X") == c
	ok_mut = ok_mut and h._owned_effect(&"REL_EF_B") == b
	_check(ok_mut, "B-T6b 已建索引的遗物效果号被改后自愈（旧号翻空/新号命中它件）",
		"结果=%s" % ok_mut)
	# 原位替换（条数不变）：查旧效果号时命中项位置对不上 → 整体重扫，新件随后可查
	var w: RelicData = (mk as Callable).call(&"REL_EF_W")
	h.owned[3] = w
	var ok_inplace: bool = h._owned_effect(&"REL_EF_D") == null and h._owned_effect(&"REL_EF_W") == w
	ok_inplace = ok_inplace and h._owned_effect(&"REL_EF_A") == a2 and h._owned_effect(&"REL_EF_X") == c
	_check(ok_inplace, "B-T6b owned 原位替换（条数不变）后自愈", "结果=%s" % ok_inplace)
	# has_mult_pool：池 id 为 StringName/String/缺键三种形态，与改前公式 StringName(String(x)) 逐一同值
	var ctx := DamageContext.make()
	for v: Variant in [&"p_sn", "p_str", ""]:
		ctx.mult_pools.append({"pool_id": v, "source_uid": 0, "contrib": 0.1, "cap_pool": 0.1, "priority": 0})
	ctx.mult_pools.append({"source_uid": 0, "contrib": 0.1, "cap_pool": 0.1, "priority": 0})
	var same := true
	for probe: StringName in [&"p_sn", &"p_str", &"", &"absent", &"P_SN"]:
		var ref := false
		for pool in ctx.mult_pools:
			if StringName(String(pool.get("pool_id", ""))) == probe:
				ref = true
		if WeaponBase.has_mult_pool(ctx, probe) != ref:
			same = false
	_check(same and WeaponBase.has_mult_pool(ctx, &"p_sn") and not WeaponBase.has_mult_pool(null, &"x"),
		"B-T6b has_mult_pool 免转换后与改前公式同值（StringName/String/缺键/未命中；null ctx = false）",
		"same=%s" % same)
	h.free()


# ══ B-T6c 命中时点乘区注入清单 ══════════════════════════════════════════════════

class HitStubTarget extends Node2D:
	var tags: int = 0
	var max_hp: float = 100.0
	var hp: float = 100.0


class HitStubPlayer extends Node2D:
	var gold: int = 0


func _t6c_trace(p_plan: bool, p_mod: Dictionary) -> Array:
	# 清单/逐项直查两臂共用剧本：13 种命中注入遗物乱序持有 + 同效果第二件，返回逐步注入结果与末态
	RelicHandler.hit_plan = p_plan
	var h := RelicHandler.new()
	h.rng.seed = int(p_mod.get("seed", 3010601))
	var seeded_state: int = h.rng.state
	var mk := func(p_fx: StringName, p_params: Dictionary) -> RelicData:
		var d := RelicData.new()
		d.id = StringName("ri_" + String(p_fx))
		d.effect_id = p_fx
		d.params = p_params
		return d
	var order: Array = [
		[&"REL_EF_BLOOD_TITHE", {"step": 0.15}],
		[&"REL_EF_ELITE_DMG", {"tags": p_mod.get("elite_tags", [1, 4]),
			"mult": p_mod.get("elite_mult", 1.25), "pool": "trophy_dmg"}],
		[&"REL_EF_GLASS", {"bonus": p_mod.get("glass", 0.4)}],
		[&"REL_EF_NONE_X", {}],
		[&"REL_EF_GREED_GOLD", {"per_gold": 50, "cap_steps": 4, "step": 0.05}],
		[&"REL_EF_KILL_FRENZY", {"per_stack": p_mod.get("frenzy_step", 0.1)}],
		[&"REL_EF_FOCUS_MARK", {"step": 0.03, "cap": 4}],
		[&"REL_EF_DOUBLE_TAP", {"chance": p_mod.get("chance", 0.5), "mult": p_mod.get("tap_mult", 2.0)}],
		[&"REL_EF_VANGUARD", {"mult": p_mod.get("vanguard_mult", 2.5)}],
		[&"REL_EF_RESONANT", {"step": 0.06}],
		[&"REL_EF_BOUNCE_MOMENTUM", {"per_bounce_pct": p_mod.get("mom_pct", 0.08), "max_layers": 3,
			"pool": "mom_dmg"}],
		[&"REL_EF_ELITE_WINDOW", {"step": 0.25}],
		[&"REL_EF_FAULTLESS", {"step": 0.02}],
		[&"REL_EF_CRIMSON_RUSH", {"pct": 0.6, "step": 0.3}],
		[&"REL_EF_GLASS", {"bonus": 0.9}],
	]
	if p_mod.get("no_tap", false):
		order[7] = [&"REL_EF_NONE_Y", {}]
	var idx_elite := 1
	var idx_glass := 2
	for row: Array in order:
		h.owned.append((mk as Callable).call(row[0], row[1]))
	var tgt := HitStubTarget.new()
	var tgt2 := HitStubTarget.new()
	var pl := HitStubPlayer.new()
	pl.gold = 123
	var out: Array = []
	var snap := func(p_tag: String, p_ctx: DamageContext) -> void:
		var cells: Array = [p_tag]
		for pool: Dictionary in p_ctx.mult_pools:
			cells.append("%s=%s" % [str(pool.get("pool_id", "")),
				var_to_bytes(float(pool.get("contrib", 0.0))).hex_encode()])
		out.append(cells)
	# ① 精英满血目标；玩家缺席、其余条件位全关
	tgt.tags = 4
	var ctx := DamageContext.make()
	h.inject_hit_mult_pools(ctx, tgt)
	(snap as Callable).call("①", ctx)
	# ② 条件位全开 + 玩家在场；同一 ctx 二次注入（去重项不重复入池，直注项再入一次）
	h._frenzy_stacks = 3
	h._frenzy_left = 1.0
	h._faultless_stacks = 3
	h._tithe_paid_wave = true
	h._elite_window_left = 1.0
	h._resonant_stacks = 2
	h._resonant_left = 1.0
	h.player = pl
	ctx.bounce_count = 7
	ctx.player_hp_pct = 0.5
	tgt.tags = 2
	tgt.hp = 50.0
	h.inject_hit_mult_pools(ctx, tgt)
	(snap as Callable).call("②", ctx)
	# ③ 全新 ctx（条件位同②）
	ctx = DamageContext.make()
	ctx.bounce_count = 7
	ctx.player_hp_pct = 0.5
	h.inject_hit_mult_pools(ctx, tgt)
	(snap as Callable).call("③", ctx)
	# ④ 反弹层数超上限 / 血线恰等于阈值（不触发）/ 金币档数超上限
	pl.gold = 99999
	ctx = DamageContext.make()
	ctx.bounce_count = 99
	ctx.player_hp_pct = 0.6
	h.inject_hit_mult_pools(ctx, tgt)
	(snap as Callable).call("④", ctx)
	# ⑤ ctx 预置同名池（String 形态 / StringName 形态 / 缺 pool_id）→ 同名项全部跳过
	ctx = DamageContext.make()
	ctx.mult_pools.append({"pool_id": "trophy_dmg", "source_uid": 0, "contrib": 9.0, "cap_pool": 9.0,
		"priority": 0})
	ctx.mult_pools.append({"pool_id": &"mom_dmg", "source_uid": 0, "contrib": 9.0, "cap_pool": 9.0,
		"priority": 0})
	ctx.mult_pools.append({"source_uid": 0, "contrib": 1.0, "cap_pool": 1.0, "priority": 0})
	ctx.bounce_count = 2
	ctx.player_hp_pct = 0.3
	tgt.tags = 4
	h.inject_hit_mult_pools(ctx, tgt)
	(snap as Callable).call("⑤", ctx)
	# ⑥ 空目标（精英/先手/印记跳过）+ 玩家已释放（贪婪跳过）+ 血线为 0（裂颅跳过）
	pl.free()
	ctx = DamageContext.make()
	ctx.bounce_count = 1
	ctx.player_hp_pct = 0.0
	h.inject_hit_mult_pools(ctx, null)
	(snap as Callable).call("⑥", ctx)
	# ⑦ 换目标：印记从 1 层重新起；满血 → 先手触发；反弹 0 → 动量跳过
	tgt2.tags = 1
	ctx = DamageContext.make()
	ctx.player_hp_pct = 0.5
	h.inject_hit_mult_pools(ctx, tgt2)
	(snap as Callable).call("⑦", ctx)
	# ⑧ 连打同一目标 6 次：印记层数涨到上限后不再涨
	for i in range(6):
		ctx = DamageContext.make()
		h.inject_hit_mult_pools(ctx, tgt2)
		(snap as Callable).call("⑧%d" % i, ctx)
	# ⑨a 原位替换首件玻璃（条数不变、实例变了）→ 用新件参数
	h.owned[idx_glass] = (mk as Callable).call(&"REL_EF_GLASS", {"bonus": p_mod.get("glass2", 0.7)})
	ctx = DamageContext.make()
	ctx.bounce_count = 1
	ctx.player_hp_pct = 0.5
	h.inject_hit_mult_pools(ctx, tgt2)
	(snap as Callable).call("⑨a", ctx)
	# ⑨b 摘掉精英 → 不再注入
	h.owned.remove_at(idx_elite)
	ctx = DamageContext.make()
	ctx.bounce_count = 1
	ctx.player_hp_pct = 0.5
	h.inject_hit_mult_pools(ctx, tgt2)
	(snap as Callable).call("⑨b", ctx)
	# 末态：印记层数 / 印记是否记在该目标 / 掷骰器状态（掷骰次数相同则状态相同）/ 全程是否零掷骰
	out.append(["state", h._mark_steps, h._mark_target_iid == tgt2.get_instance_id(),
		h.rng.state, h.rng.state == seeded_state])
	tgt.free()
	tgt2.free()
	h.free()
	return out


func _t6c_find(p_trace: Array, p_tag: String) -> Array:
	for row: Array in p_trace:
		if row[0] == p_tag:
			return row
	return []


func _t6c_count(p_trace: Array, p_pool: String) -> int:
	var n := 0
	for row: Array in p_trace:
		for i in range(1, row.size()):
			if str(row[i]).begins_with(p_pool):
				n += 1
	return n


func _t6c_pools(p_ctx: DamageContext) -> PackedStringArray:
	var out: PackedStringArray = []
	for pool: Dictionary in p_ctx.mult_pools:
		out.append("%s=%s" % [str(pool.get("pool_id", "")), str(pool.get("contrib", 0.0))])
	return out


func _t6c_relic_hit_plan() -> void:
	print("── B-T6c 遗物乘区注入清单：清单/逐项直查 两臂逐位一致 + 持有表直写自愈 + 池复用 + 真敌 uid 记忆 ──")
	var a: Array = _t6c_trace(true, {})
	var b: Array = _t6c_trace(false, {})
	_check(a == b and _t6c_find(a, "③").size() >= 10 and _t6c_find(a, "⑦").size() >= 10,
		"B-T6c 清单臂与逐项直查臂逐位一致（13 种乱序持有 + 同效果第二件 + 同 ctx 二次注入 + 预置同名池 + 空目标 + 换目标 + 连打叠层 + 持有摘除/原位替换；印记层数与掷骰器状态同）",
		"首异=%s" % _diff_where(a, b))
	# 零/负贡献：双重节拍贡献 0、玻璃负加成照旧入池；无 tag 掩码的精英、加成为 0 的先手恒不入池
	var a2: Array = _t6c_trace(true, {"tap_mult": 0.0, "chance": 1.0, "glass": -0.5, "elite_tags": [],
		"vanguard_mult": 1.0})
	var b2: Array = _t6c_trace(false, {"tap_mult": 0.0, "chance": 1.0, "glass": -0.5, "elite_tags": [],
		"vanguard_mult": 1.0})
	var zero_hex := var_to_bytes(0.0).hex_encode()
	var neg_hex := var_to_bytes(-0.5).hex_encode()
	_check(a2 == b2 and _t6c_find(a2, "①").has("double_tap=" + zero_hex)
			and _t6c_find(a2, "①").has("glass_dmg=" + neg_hex) and _t6c_count(a2, "trophy_dmg=" + var_to_bytes(9.0).hex_encode()) == 1
			and _t6c_count(a2, "vanguard_dmg=") == 0 and a2 != a,
		"B-T6c 零/负贡献两臂一致：直注项照旧入池（贡献 0 / 负），无掩码精英与非加成先手恒不入池",
		"首异=%s ①=%s zero=%s neg=%s trophy=%d vg=%d ne=%s" % [_diff_where(a2, b2), str(_t6c_find(a2, "①")),
			zero_hex, neg_hex, _t6c_count(a2, "trophy_dmg="), _t6c_count(a2, "vanguard_dmg="), str(a2 != a)])
	# 精英加成为负恒不入池；不持双重节拍 → 全程零掷骰
	var a3: Array = _t6c_trace(true, {"elite_mult": 0.8, "no_tap": true})
	var b3: Array = _t6c_trace(false, {"elite_mult": 0.8, "no_tap": true})
	var st3: Array = a3.back()
	_check(a3 == b3 and _t6c_count(a3, "trophy_dmg=" + var_to_bytes(9.0).hex_encode()) == 1 and st3.size() == 5 and bool(st3[4]),
		"B-T6c 负加成精英两臂一致且恒不入池；不持双重节拍时掷骰器全程不动",
		"首异=%s 末态=%s trophy=%d" % [_diff_where(a3, b3), str(st3), _t6c_count(a3, "trophy_dmg=")])
	# 坏数据：参数为 NaN 的精英/狂热/动量恒不入池（与改前同口径），其余项照常
	var nan_mod := {"elite_mult": NAN, "frenzy_step": NAN, "mom_pct": NAN}
	var a4: Array = _t6c_trace(true, nan_mod)
	var b4: Array = _t6c_trace(false, nan_mod)
	_check(a4 == b4 and _t6c_count(a4, "frenzy_dmg=") == 0 and _t6c_count(a4, "mom_dmg=") == 1
			and _t6c_count(a4, "trophy_dmg=") == 1 and _t6c_count([_t6c_find(a4, "③")], "focus_dmg=") == 1
			and _t6c_find(a4, "③").has("glass_dmg=" + var_to_bytes(0.4).hex_encode()),
		"B-T6c 参数为 NaN 的精英/狂热/动量两臂一致且恒不入池，其余项照常",
		"首异=%s 狂热=%d 动量=%d 精英=%d ③=%s" % [_diff_where(a4, b4), _t6c_count(a4, "frenzy_dmg="),
			_t6c_count(a4, "mom_dmg="), _t6c_count(a4, "trophy_dmg="), str(_t6c_find(a4, "③"))])
	# 预置同名池：String / StringName / 非字符串池名三种形态都认，其余项照常入池
	var row5: Array = _t6c_find(a, "⑤")
	_check(_t6c_count([row5], "trophy_dmg=") == 1 and _t6c_count([row5], "mom_dmg=") == 1
			and _t6c_count([row5], "faultless_dmg=") == 1
			and _t6c_count([row5], "lowhp_dmg=") == 1,
		"B-T6c ctx 预置同名池（String/StringName/缺 pool_id）后同名项不再入池、其余项照常",
		"⑤=%s" % str(row5))
	# 同 ctx 二次注入：直注项再入一次；去重项只留第一次的贡献
	var row2: Array = _t6c_find(a, "②")
	_check(_t6c_count([row2], "glass_dmg=") == 2 and _t6c_count([row2], "focus_dmg=") == 1
			and _t6c_find(a, "①").has("focus_dmg=" + var_to_bytes(0.03).hex_encode())
			and row2.has("focus_dmg=" + var_to_bytes(0.03).hex_encode()),
		"B-T6c 同 ctx 二次注入：直注项（玻璃）再入一次，去重项（印记）只留第一次的贡献",
		"②=%s" % str(row2))
	# 池复用：贡献没变复用同一个池；贡献变了另建，旧池内容不动
	RelicHandler.hit_plan = true
	var h := RelicHandler.new()
	for fx: StringName in [&"REL_EF_GLASS", &"REL_EF_FAULTLESS", &"REL_EF_FOCUS_MARK"]:
		var d := RelicData.new()
		d.id = StringName("ri_" + String(fx))
		d.effect_id = fx
		h.owned.append(d)
	h._faultless_stacks = 1
	var tgt := HitStubTarget.new()
	var c1 := DamageContext.make()
	var c2 := DamageContext.make()
	h.inject_hit_mult_pools(c1, tgt)
	h.inject_hit_mult_pools(c2, tgt)
	(c1.mult_pools[0] as Dictionary)["contrib"] = 9.0            # 改一件看另一件：同一池才跟着变
	var shared: bool = float((c2.mult_pools[0] as Dictionary)["contrib"]) == 9.0 \
			and float((c2.mult_pools[1] as Dictionary)["contrib"]) == 0.02 \
			and float((c1.mult_pools[1] as Dictionary)["contrib"]) == 0.02
	# 同一 ctx 再注入：去重项（贡献已变）仍不重复入池——与改前同口径；玻璃是直注项，旧池被改 → 另建再入
	h._faultless_stacks = 5
	h.inject_hit_mult_pools(c2, tgt)
	var again: bool = c2.mult_pools.size() == 4 \
			and float((c2.mult_pools[3] as Dictionary)["contrib"]) == 0.4
	# 全新 ctx：贡献变了的项另建新池，旧池内容不动
	var c3 := DamageContext.make()
	h.inject_hit_mult_pools(c3, tgt)
	var split: bool = c3.mult_pools.size() == 3 \
			and float((c3.mult_pools[0] as Dictionary)["contrib"]) == 0.4 \
			and absf(float((c3.mult_pools[1] as Dictionary)["contrib"]) - 0.1) < 1e-9 \
			and absf(float((c3.mult_pools[2] as Dictionary)["contrib"]) - 0.12) < 1e-9 \
			and float((c1.mult_pools[1] as Dictionary)["contrib"]) == 0.02 \
			and float((c2.mult_pools[1] as Dictionary)["contrib"]) == 0.02 \
			and float((c1.mult_pools[2] as Dictionary)["contrib"]) == 0.03 \
			and float((c2.mult_pools[0] as Dictionary)["contrib"]) == 9.0
	_check(shared and again and split,
		"B-T6c 池复用：贡献没变的两次注入共用同一个池；贡献变了另建新池、旧池内容不动；同 ctx 再注入去重项仍不重复入池",
		"共用=%s 再注入=%s 分叉=%s｜c1=%s c2=%s c3=%s" % [str(shared), str(again), str(split),
			", ".join(_t6c_pools(c1)), ", ".join(_t6c_pools(c2)), ", ".join(_t6c_pools(c3))])
	tgt.free()
	h.free()
	# 持有表原位替换（条数不变、实例变了）与摘除：清单必须跟上
	var hex7 := var_to_bytes(0.7).hex_encode()
	var r9a: Array = _t6c_find(a, "⑨a")
	var r9b: Array = _t6c_find(a, "⑨b")
	_check(_t6c_count([r9a], "glass_dmg=") == 1 and r9a.has("glass_dmg=" + hex7)
			and _t6c_count([r9a], "trophy_dmg=") == 1 and _t6c_count([r9b], "trophy_dmg=") == 0
			and r9b.has("glass_dmg=" + hex7),
		"B-T6c 持有表原位替换（条数不变、实例变了）后用新件参数；摘除后该项不再注入",
		"⑨a=%s ⑨b=%s hex7=%s" % [str(r9a), str(r9b), hex7])
	# 真敌目标：uid 记忆两臂一致
	var ea: Array = _t6c_enemy_trace(true)
	var eb: Array = _t6c_enemy_trace(false)
	_check(ea == eb and int(ea[0]) == 1 and bool(ea[1]) and bool(ea[2]),
		"B-T6c 真敌目标：uid → 实体引用记忆两臂一致",
		"清单=%s 直查=%s" % [str(ea), str(eb)])
	# 随机参数 60 组（概率 / 贡献 / tag 掩码 / 掷骰种子都变）：两臂逐步逐位一致
	var frng := RandomNumberGenerator.new()
	frng.seed = 3010699
	var fuzz_bad: Array = []
	for i in range(60):
		var fm := {
			"seed": 3010700 + i,
			"chance": frng.randf(),
			"tap_mult": frng.randf() * 4.0 - 1.0,
			"glass": frng.randf() * 2.0 - 0.5,
			"elite_mult": frng.randf() * 3.0 - 0.5,
			"vanguard_mult": frng.randf() * 3.0 - 0.5,
			"no_tap": frng.randf() < 0.2,
			"elite_tags": [],
		}
		for t: int in [1, 2, 4, 8]:
			if frng.randf() < 0.5:
				(fm["elite_tags"] as Array).append(t)
		var fa: Array = _t6c_trace(true, fm)
		var fb: Array = _t6c_trace(false, fm)
		if fa != fb:
			fuzz_bad.append("#%d 首异=%s" % [i, _diff_where(fa, fb)])
	_check(fuzz_bad.is_empty(), "B-T6c 随机参数 60 组两臂逐位一致", "; ".join(fuzz_bad))
	RelicHandler.hit_plan = true


func _t6c_enemy_trace(p_plan: bool) -> Array:
	RelicHandler.hit_plan = p_plan
	var h := RelicHandler.new()
	var d := RelicData.new()
	d.id = &"ri_t6c_glass"
	d.effect_id = &"REL_EF_GLASS"
	h.owned.append(d)
	var foe := _spawn_enemy(&"e_t6c", 0.0, 100.0, Vector2.ZERO, 0, 4)
	var ctx := DamageContext.make()
	h.inject_hit_mult_pools(ctx, foe)
	var keys: Array = h._uid_target_refs.keys()
	var res: Array = [ctx.mult_pools.size(), keys.size() == 1 and int(keys[0]) == int(foe.uid),
		h._uid_target_refs.get(int(foe.uid)) == foe]
	h.free()
	return res


# ══ B-T6e 线上遗物处理器整局双臂（真弹命中 → 宿主武器 → 注入 → 结算 → 击杀事件回灌） ══

const T6E_RELICS: Array[StringName] = [
	&"REL_BOSS_TROPHY", &"REL_KILL_FRENZY", &"REL_DOUBLE_TAP", &"REL_GLASS_CANNON", &"REL_MOMENTUM",
	&"REL_GREED_MATRIX", &"REL_FAULTLESS_CHAIN", &"REL_VANGUARD", &"REL_CRIMSON_RUSH",
	&"REL_ELITE_WINDOW", &"REL_FOCUS_MARK", &"REL_BLOOD_TITHE", &"REL_RESONANT_TOUCH",
]
const T6E_SEED := 3010650


func _t6e_arm(p_plan: bool) -> Dictionary:
	# 单臂：T4 同款固定种子战场（另加 4 只精英）+ 混排弹族，玩家弹挂宿主武器（装好依赖、不装槽、不开火）
	RelicHandler.hit_plan = p_plan
	_reset_arm_state()
	_arm_facade_on(true)
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	var rh: RelicHandler = _gl.relic_handler
	rh.reset_run()
	rh._faultless_stacks = 0                 # reset_run 不清的运行态逐项对齐（各臂同起点）
	rh._elite_window_left = 0.0
	rh._mark_target_iid = 0
	rh._mark_steps = 0
	rh._resonant_stacks = 0
	rh._resonant_left = 0.0
	rh._tithe_paid_wave = false
	rh._uid_target_refs.clear()
	rh.rng.seed = T6E_SEED
	rh.player = _gl.player
	for rid in T6E_RELICS:
		rh.activate(rid)
	var wd: WeaponData = _gl.registry.get_weapon(&"W1_pistol")
	var host: WeaponBase = _gl.player._instantiate_weapon(wd)
	host.setup(wd, _gl.player, _gl.player._deps)
	seed(T6E_SEED + 1)
	_t4_field(T6E_SEED)
	for i in range(4):
		_spawn_enemy(StringName("T6e_elite%d" % i), 0.0, 120.0,
			Vector2(200.0 + 160.0 * float(i), 400.0), 0, 4)
	_t4_bullets(T6E_SEED, 0.5)
	for pool in [_gl._projectile_pool, _gl._homing_pool]:
		for pb in (pool as ProjectilePool).active_projectiles():
			var p := pb as ProjectileBase
			if p != null and is_instance_valid(p) and p.team == 0:
				p.weapon_ref = host
	_gl.player.gold = 1234
	_gl.player.set("hp", float(_gl.player.get("max_hp")) * 0.3)
	_gl.state = GameConst.GameStatus.PLAYING
	var frames: Array = []
	var dmg := 0
	var dth := 0
	for f in range(300):
		_gl._physics_process(DT)
		var s := _t4_snap()
		dmg += int((s["d"] as PackedFloat64Array).size() / 4)
		dth += int((s["k"] as PackedInt64Array).size())
		frames.append(s)
	_gl.state = GameConst.GameStatus.MENU
	var out := {"md5": _md5(var_to_bytes(frames)), "dmg": dmg, "dth": dth, "mark": rh._mark_steps,
		"plan_n": rh._hit_plan.size(), "frenzy": rh._frenzy_stacks, "fault": rh._faultless_stacks}
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	host.free()
	return out


func _t6e_e2e_twin() -> void:
	# 三跑：清单臂 ×2（第二跑是夹具对称性对照）+ 逐项直查臂 ×1，逐帧快照指纹比对
	var rh: RelicHandler = _gl.relic_handler
	var gold0: int = _gl.player.gold
	var first_kill0: bool = _gl.wave_director.wave_first_kill_done
	var a1: Dictionary = _t6e_arm(true)
	_gl.player.gold = gold0
	_gl.wave_director.wave_first_kill_done = first_kill0
	var a2: Dictionary = _t6e_arm(true)
	_gl.player.gold = gold0
	_gl.wave_director.wave_first_kill_done = first_kill0
	var b: Dictionary = _t6e_arm(false)
	_gl.player.gold = gold0
	_gl.wave_director.wave_first_kill_done = first_kill0
	rh.reset_run()
	RelicHandler.hit_plan = true
	var info := "清单=%s 清单复跑=%s 直查=%s" % [str(a1), str(a2), str(b)]
	_check(int(a1["dmg"]) >= 20 and int(a1["dth"]) >= 1 and int(a1["mark"]) >= 1
			and int(a1["plan_n"]) >= 10,
		"B-T6e 整局双臂非空（结算事件、击杀、经宿主武器走到注入、清单建起）", info)
	_check(String(a1["md5"]) == String(a2["md5"]),
		"B-T6e 同臂复跑逐帧指纹一致（夹具对称性对照）", info)
	_check(String(a1["md5"]) == String(b["md5"]),
		"B-T6e 整局两臂逐帧指纹一致（线上处理器持有 13 件命中注入遗物，300 步）", info)


func _t6_hud_arm(p_single: bool) -> Array:
	var src: GDScript = load("res://scripts/ui/hud.gd")
	src.set("agg_single_lookup", p_single)
	var hud: HUD = _gl.hud
	hud._agg.clear()
	hud._agg_last_valid = false
	var td_save: float = hud.total_damage
	hud.total_damage = 0.0                             # 臂内清零（累计量受浮点减法尾数扰动的假异）
	var rng := RandomNumberGenerator.new()
	rng.seed = 30621
	var styles: Array = [GameConst.PopupStyle.NORMAL, GameConst.PopupStyle.CRIT,
		GameConst.PopupStyle.REACTION, GameConst.PopupStyle.DOT, GameConst.PopupStyle.HEAL]
	var out: Array = []
	for frame in range(200):
		var n := rng.randi_range(0, 14)
		for i in range(n):
			var r := DamageResult.new()
			r.target_uid = [0, 5, 6, 7, 9, 12345][rng.randi_range(0, 5)]
			r.final_value = rng.randf_range(0.0, 1000.0)
			r.popup_style = styles[rng.randi_range(0, 4)]
			r.frame_stamp = frame
			hud._apply_damage_result(r)
		out.append([hud._agg.keys(), hud._agg.values(), hud.total_damage, hud._agg_frame])
		if frame == 100:
			hud._tb_hard_reset()                            # 真清空口（聚合清空 + 缓存失效）
			out.append([hud._agg.keys(), hud._agg.values()])
		else:
			hud._agg.clear()
			hud._agg_last_valid = false
	hud.total_damage = td_save
	src.set("agg_single_lookup", true)
	return out


func _t6_hud() -> void:
	print("── B-T6 hud：_agg 累加 关/开 两臂（200 帧 × 0-14 次结算，含 _tb_hard_reset 真清空口）──")
	var a: Array = _t6_hud_arm(false)
	var b: Array = _t6_hud_arm(true)
	_check(a == b and a.size() == 201, "B-T6 hud 两臂逐位一致（每帧 _agg 键序/值、total_damage、_agg_frame）",
		"帧数=%d/%d" % [a.size(), b.size()])


func _t6_feel_arm(p_slim: bool) -> Array:
	var src: GDScript = load("res://scripts/gamefeel/game_feel_director.gd")
	src.set("slim_feel", p_slim)
	var q_prev := int(Meta.settings("fx_quality"))
	var gf := GameFeelDirector.new()
	gf.feel_config = _gl.game_feel.feel_config
	gf.shake = CameraShake.new()
	gf.shake.setup(8.0, 1.5, 0.4)
	gf.particles = _gl.game_feel.particles
	var pd: ParticleDirector = _gl.game_feel.particles
	var rng := RandomNumberGenerator.new()
	rng.seed = 30631
	var out: Array = []
	for q in range(3):
		Meta.set_setting("fx_quality", q)
		for i in range(150):
			var r := DamageResult.new()
			r.feel_level = [0, 1, 2][rng.randi_range(0, 2)]
			r.is_crit = r.feel_level == 1
			r.pos = Vector2(360.0, 640.0)
			var b0: int = pd.burst_requests if pd != null else 0
			gf.on_damage_resolved(r)
			gf.tick(1.0 / 60.0)
			var b1: int = pd.burst_requests if pd != null else 0
			out.append([gf.hit_stop_left, gf.hit_stop_active_ms, gf._last_request_ms, gf.shake.trauma,
				gf._ca_peak, gf._ca_left, gf.current_ca_intensity, gf._crit_thin_tick, gf._thin_burst_tick,
				b1 - b0])
	Meta.set_setting("fx_quality", q_prev)
	src.set("slim_feel", true)
	gf.shake = null
	gf.particles = null
	gf.free()
	return out


func _t6_game_feel() -> void:
	print("── B-T6 game_feel_director：fx_quality 一次查表 关/开 两臂（三档 × 150 次结算）──")
	var a: Array = _t6_feel_arm(false)
	var b: Array = _t6_feel_arm(true)
	var first_diff := -1
	for i in range(a.size()):
		if not (a[i] == b[i]):
			first_diff = i
			break
	var burst_n := 0
	var stop_n := 0
	for row in b:
		burst_n += int(row[9])
		if float(row[1]) > 0.0:
			stop_n += 1
	_check(first_diff < 0, "B-T6 game_feel 两臂逐位一致（顿帧/震屏 trauma/色差峰值与余量/采样计数/粒子受理）",
		"首异=%d" % first_diff)
	_check(burst_n > 0 and stop_n > 0, "B-T6 game_feel 对拍场面非空（顿帧受理 %d 次、粒子受理 %d 次）"
		% [stop_n, burst_n])


# ══ B-T7 元素宿主类型化读取 ══════════════════════════════════════════════════════

class StubHost extends Node2D:
	# 非 Enemy 宿主（两臂同走反射读——覆盖 typed 开关的回落分支）
	var dead := false
	var elemental = null
	var immune_mask := 0
	var uid := 0                                  # 反应结算按 uid 取敌（_trigger_reaction 读）


func _t7_arm(p_typed: bool) -> Dictionary:
	var src: GDScript = load("res://scripts/combat/elemental/elemental_system.gd")
	src.set("typed_host_read", p_typed)
	_arm_facade_on(true)
	_reset_arm_state()
	# 反应会申请顿帧（time_scale 0.05）——清掉上一臂尾帧残留，否则各臂起步位移不同
	_gl.game_feel.hit_stop_left = 0.0
	_gl.game_feel.hit_stop_active_ms = 0.0
	_gl.set_time_scale(1.0, &"qa_reset")
	seed(30701)
	_uid_ord.clear()
	var epool := _gl.pools[&"enemy"] as ObjectPool
	var cap_save := epool._capacity
	epool._capacity = 260                             # 台架抬容量容 200 敌（臂末复原）
	var foes: Array = []
	for i in range(200):
		var e := _spawn_enemy(StringName("T7e%d" % i), 6.0 + float(i % 7) * 2.0, 5000.0,
			Vector2(40.0 + float(i % 20) * 34.0, 200.0 + float(i / 20) * 60.0))
		_gl.elemental.register_host(e)             # 台架出生不经 spawner——宿主要自己挂
		foes.append(e)
	var stubs: Array = []
	for i in range(4):
		var s := StubHost.new()
		s.uid = 90001 + i
		tree.root.add_child(s)
		_gl.elemental.register_host(s)
		stubs.append(s)
	var elems: Array = [GameConst.Element.FIR, GameConst.Element.ICE, GameConst.Element.LTG,
		GameConst.Element.HYD, GameConst.Element.ANE, GameConst.Element.GEO, GameConst.Element.DEN]
	var mk := func(p_seed2: int, p_n: int) -> void:
		var r2 := RandomNumberGenerator.new()
		r2.seed = p_seed2
		for i in range(p_n):
			var el: int = elems[r2.randi_range(0, elems.size() - 1)]
			_t4_mk(Vector2.UP.rotated((r2.randf() - 0.5) * 0.9) * (260.0 + r2.randf() * 200.0),
				Vector2(40.0 + r2.randf() * 640.0, 700.0 + r2.randf() * 300.0),
				{"range": 1500.0, "pierce": 3, "element": el, "attach_value": 0.5 + r2.randf() * 0.6},
				true)
	(mk as Callable).call(30703, 160)
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var frames: Array = []
	var t0 := Time.get_ticks_usec()
	var spawn_ok := true
	for e in foes:
		spawn_ok = spawn_ok and e != null
	if not spawn_ok:
		_check(false, "B-T7 台架：200 敌全部落场（敌池容量不足）", "")
		_gl.state = GameConst.GameStatus.MENU
		src.set("typed_host_read", true)
		for s in stubs:
			_gl.elemental.unregister_host(s)
			s.free()
		epool._capacity = cap_save
		_release_all_enemies()
		return {"frames": [], "us": 0}
	for f in range(600):
		if f % 40 == 20:
			(mk as Callable).call(30703 + f, 30)
		if f % 10 == 5:
			# 桩宿主只附单一元素：非 Enemy 宿主进不了反应结算（DamageContext.target 按 Enemy 定型）
			for k in range(stubs.size()):
				_gl.elemental.apply_attach(stubs[k], GameConst.Element.ICE, 0.8)
		if f % 10 == 3:
			for k in range(6):                      # 定点满槽：旧三元素轮转——覆盖状态触发与 DOT 跳伤
				_gl.elemental.apply_attach(foes[k * 35], elems[k % 3], 120.0)
		_rxn_ledger.clear()
		_sta_ledger.clear()
		_gl._physics_process(DT)
		var row := [f, _rxn_ledger.duplicate(), _sta_ledger.duplicate()]
		if f % 10 == 0:
			var erows := []
			for e in foes:
				var en := e as Enemy
				erows.append([en.hp, en.dead, en.global_position])
			for s in stubs:
				erows.append([s.dead, s.elemental != null])
			row.append(erows)
		if f % 60 == 0:
			var g := []
			for e in foes:
				var en2 := e as Enemy
				if en2.elemental != null:
					var gv: Variant = en2.elemental.gauges
					g.append(gv.duplicate())
			for s in stubs:
				if s.elemental != null:
					var sv: Variant = s.elemental.gauges
					g.append(sv.duplicate())
			row.append(g)
		frames.append(row)
	var us := Time.get_ticks_usec() - t0
	_gl.state = GameConst.GameStatus.MENU
	src.set("typed_host_read", true)
	for e in foes:
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	for s in stubs:
		_gl.elemental.unregister_host(s)
		s.free()
	epool._capacity = cap_save
	return {"frames": frames, "us": us}


func _t7_elemental_typed_host() -> void:
	print("── B-T7 元素宿主类型化读取：typed_host_read 关（反射读）/ 开（类型化直读）两臂，200 敌 +4 桩宿主 × 600 步 ──")
	var a: Dictionary = _t7_arm(false)
	var a2: Dictionary = _t7_arm(false)            # 同设置重跑——台架自洽性
	var b: Dictionary = _t7_arm(true)
	var fa: Array = a["frames"]
	var fb: Array = b["frames"]
	var self_where := _diff_where(a["frames"], a2["frames"], "自洽")
	_check(self_where == "", "B-T7 台架自洽（同设置重跑 600 帧逐位一致）", self_where)
	var first_diff := -1
	for i in range(fa.size()):
		if not (fa[i] == fb[i]):
			first_diff = i
			break
	var rxn_n := 0
	var sta_n := 0
	for row in fa:
		rxn_n += (row[1] as Array).size()
		sta_n += (row[2] as Array).size()
	var where := _diff_where(fa[first_diff], fb[first_diff], "帧%d" % first_diff) if first_diff >= 0 else ""
	_check(first_diff < 0 and fa.size() == 600, "B-T7 两臂 600 帧逐位一致（反应触发序/状态触发序/敌血与死亡与位/元素槽量）",
		"首异帧=%d %s" % [first_diff, where])
	_check(rxn_n > 20 and sta_n > 20, "B-T7 对拍场面非空（反应触发 %d 次、状态触发 %d 次）" % [rxn_n, sta_n],
		"rxn=%d sta=%d" % [rxn_n, sta_n])
	print("B-T7 信息 | 600 步驱动耗时：反射读 %.0f ms / 类型化直读 %.0f ms" % [a["us"] / 1000.0, b["us"] / 1000.0])


# ══ B-T1 W4 光束缓存 ══════════════════════════════════════════════════════════
const T1_LASER_SCENE := "res://scenes/combat/lasers/laser_beam.tscn"
const T1_ENEMY_SCENE := "res://scenes/combat/enemies/enemy.tscn"
const T1_DT := 1.0 / 60.0
const T1_STEPS := 30


class T1Pipeline extends RefCounted:
	# 透传桩：只记账不落血（落血由束侧 take_result 口做——与 pkg3 桩同口径）
	var ledger: Array = []                       # 每次结算 [目标 uid, base_atk, pierce_index, 命中位]

	func resolve(p_ctx: DamageContext) -> DamageResult:
		var r := DamageResult.new()
		r.target_uid = p_ctx.target_uid
		r.source_uid = p_ctx.source_uid
		r.final_value = p_ctx.base_atk
		r.pos = p_ctx.pos
		ledger.append([p_ctx.target_uid, p_ctx.base_atk, p_ctx.pierce_index, p_ctx.pos])
		return r


func _t1_weapon_data(p_id: String, p_refract: bool) -> WeaponData:
	var d := WeaponData.new()
	d.id = StringName(p_id)
	d.display_name = p_id
	d.form = GameConst.WeaponForm.LASER
	d.crit_rate = 0.0
	d.crit_dmg = 2.0
	d.hitbox_r = 6.0
	for i in range(5):
		var ls := WeaponLevelStats.new()
		ls.base_atk = 10.0
		ls.rof = 8.0
		ls.cd = 0.5
		ls.pierce = 1
		ls.pellets = 1
		d.upgrade_table.append(ls)
	if p_refract:
		d.laser["refract_beams"] = 2
		d.laser["refract_ratio"] = 0.6
		d.laser["refract_depth"] = 2
	return d


func _t1_trait(p_id: String, p_value: float, p_stack_max: int) -> TraitData:
	var d := TraitData.new()
	d.id = StringName(p_id)
	d.display_name = p_id
	d.pool = GameConst.PoolClass.MECH
	d.pool_id = &""
	d.effect_id = &"EF_MECH"
	d.value = p_value
	d.stack_max = p_stack_max
	d.decay_delta = 0.0
	d.proc_chance = 1.0
	d.inheritable = false
	return d


func _t1_enemy_data(p_id: String) -> EnemyData:
	var d := EnemyData.new()
	d.id = StringName(p_id)
	d.display_name = p_id
	d.hp_base = 1000000000.0
	d.spd_base = 0.0                             # 静止敌（几何确定性）
	d.dmg_base = 8.0
	d.exp_base = 3.0
	d.tp_cost = 1.0
	d.hitbox_r = 14.0
	return d


func _t1_world(p_refract: bool) -> Dictionary:
	LaserBeam.scorch_pool_reset()
	var lpool := LaserBeamPool.new()
	tree.root.add_child(lpool)
	lpool.setup(&"t1_laser", load(T1_LASER_SCENE), 32)
	var epool := EnemyPool.new()
	tree.root.add_child(epool)
	epool.setup(&"t1_enemy", load(T1_ENEMY_SCENE), 32)
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0)
	var pipe := T1Pipeline.new()
	return {"lpool": lpool, "epool": epool, "grid": grid, "pipe": pipe, "refract": p_refract}


func _t1_world_end(p_wd: Dictionary) -> void:
	var w: LaserWeapon = p_wd.get("w", null)
	if w != null and is_instance_valid(w):
		w.free()
	(p_wd["lpool"] as Node).free()
	(p_wd["epool"] as Node).free()


func _t1_pts(p_line: Line2D) -> Array:
	var out: Array = []
	for i in range(p_line.get_point_count()):
		out.append(p_line.get_point_position(i))
	return out


func _t1_arm(p_override: int, p_auto_on: bool, p_refract: bool) -> Dictionary:
	var bs: GDScript = load("res://scripts/combat/weapon/laser_beam.gd")
	var mob_prev := int(GameConfig.mobile_override)
	var boost_prev := int(PerfGovernor.boost_override)
	var tier_prev := int(PerfGovernor.load_tier_override)
	bs.set("beam_cache_override", p_override)
	bs.set("_cache_fs", -1)                      # 同一物理帧内换臂——自动解析缓存作废
	GameConfig.mobile_override = 1 if p_auto_on else 0
	PerfGovernor.boost_override = 1 if p_auto_on else 0
	PerfGovernor.load_tier_override = 1 if p_auto_on else 0
	var wd := _t1_world(p_refract)
	var grid: SpaceGrid = wd["grid"]
	var pipe: T1Pipeline = wd["pipe"]
	var epool: EnemyPool = wd["epool"]
	var w := LaserWeapon.new()
	tree.root.add_child(w)
	wd["w"] = w
	w.position = Vector2(360.0, 900.0)
	w.setup(_t1_weapon_data("T1_W", p_refract), null, {
		"pipeline": pipe, "projectile_pool": null, "enemy_grid": grid,
		"laser_pool": wd["lpool"], "elemental": null})
	w._focus_enabled = true                     # 聚焦爬坡开：武器每拍先写主束束宽——验证缓存跳拍不改屏上束宽
	var foes: Array[Node2D] = []
	var spots: Array = [Vector2(360, 700), Vector2(200, 640), Vector2(520, 640),
		Vector2(280, 480), Vector2(440, 480), Vector2(360, 300)]
	for i in range(spots.size()):
		var e := epool.acquire() as Enemy
		e.spawn(_t1_enemy_data("T1e%d" % i), 1, 0)
		e.position = spots[i]
		foes.append(e)
	grid.rebuild(foes)
	if not p_refract:
		for i in range(3):
			w.trait_stack.attach(_t1_trait("MEC_SPLIT_PRISM", 1.0, 3))
	w.try_fire()
	var rows: Array = []
	var scans: Array = []
	var max_beams := 0
	var scans_prev := int(bs.get("tgt_scans"))
	var writes0 := int(bs.get("line_writes"))
	var live_steps := 0
	var dups := 0
	var mwidths: Array = []
	for f in range(T1_STEPS):
		GameConfig.frame_stamp += 1
		w.position += Vector2(1.3, -0.7)              # 每步位移 1.48 px（低于 2 px 阈）
		if f == 20:
			(foes[1] as Enemy).dead = true              # 拍中目标死亡：副束回收 → 当拍摘除
		w.tick(T1_DT)
		var beams: Array = []
		for b in w.active_beams:
			beams.append([foes.size() if b.target_uid == 0 else _t1_foe_idx(foes, b.target_uid),
				b.position, b.is_live(), _t1_pts(b._line), b._line.width, _t1_pts(b._core),
				b._core.width, b._line.default_color, b._core.default_color])
		max_beams = maxi(max_beams, beams.size())
		if f == T1_STEPS - 1:
			for b in w.active_beams:                 # 同一束实例在在册表里出现多次 = 每拍被推进多次
				dups += 1 if w.active_beams.count(b) > 1 else 0
		live_steps += beams.size()
		rows.append(beams)
		mwidths.append([w._main_beam._line.width, w._main_beam._core.width]
			if w._main_beam != null and w._main_beam.is_live() else [])
		var sc := int(bs.get("tgt_scans"))
		scans.append(sc - scans_prev)
		scans_prev = sc
	var ledger: Array = []
	for row in pipe.ledger:
		ledger.append([_t1_foe_idx(foes, int(row[0])), row[1], row[2], row[3]])
	_t1_world_end(wd)
	bs.set("beam_cache_override", -1)
	bs.set("_cache_fs", -1)
	GameConfig.mobile_override = mob_prev
	PerfGovernor.boost_override = boost_prev
	PerfGovernor.load_tier_override = tier_prev
	return {"rows": rows, "scans": scans, "ledger": ledger, "writes": int(bs.get("line_writes")) - writes0,
		"max_beams": max_beams, "live_steps": live_steps, "dups": dups, "mwidths": mwidths}


func _t1_foe_idx(p_foes: Array, p_uid: int) -> int:
	for i in range(p_foes.size()):
		if int((p_foes[i] as Enemy).uid) == p_uid:
			return i
	return -1


func _t1_beam_cache() -> void:
	print("── B-T1 W4 光束缓存：棱镜 3 副束场景（30 步，第 20 步一目标死亡）+ 折射场景；开关 -1 桌面自动 / 0 原路径 / 1 开 / -1 手机自动 ──")
	var a: Dictionary = _t1_arm(-1, false, false)     # 桌面自动：缓存关，走新遍历 + 成员缓冲
	var b: Dictionary = _t1_arm(0, false, false)      # 原路径（回退开关 0）
	var c: Dictionary = _t1_arm(1, false, false)      # 缓存开
	var d: Dictionary = _t1_arm(-1, true, false)      # 手机自动（手机 ∧ 保帧模式 ∧ 降载档位 1）
	var where := _diff_where(a["rows"], b["rows"], "行")
	_check(where == "" and a["ledger"] == b["ledger"],
		"B-T1 回退开关 0 与桌面自动两臂逐位一致（Line2D 点序/束宽/束色/束位/在册束序/每束存活 + 结算账本）", where)
	where = _diff_where(c["rows"], d["rows"], "行")
	_check(where == "" and c["ledger"] == d["ledger"] and c["scans"] == d["scans"],
		"B-T1 手机自动（手机 ∧ 保帧模式 ∧ 降载档位 1）与强制开两臂逐位一致（自动条件接线正确）", where)
	_check(c["ledger"] == a["ledger"] and int(c["live_steps"]) == int(a["live_steps"]),
		"B-T1 缓存开关两臂结算账本逐位一致（%d 次结算：伤害口径/命中集/跳序不变；在册束存活步数 %d）"
		% [(c["ledger"] as Array).size(), int(c["live_steps"])],
		_diff_where(a["ledger"], c["ledger"], "账本"))
	where = _diff_where(a["mwidths"], c["mwidths"], "步")
	_check(where == "" and (a["mwidths"] as Array).size() == T1_STEPS,
		"B-T1 聚焦爬坡开着时缓存开的主束束宽/芯宽逐步与关臂逐位相同（武器每拍先写的聚焦束宽照旧被本拍束宽盖掉）", where)
	# 重选节拍：开=每 6 步一拍（第 0/6/12/18 步各 3 次），关=每步 3 次
	var cad_on := true
	var cad_off := true
	var scans_c: Array = c["scans"]
	var scans_a: Array = a["scans"]
	for f in range(20):
		cad_on = cad_on and int(scans_c[f]) == (3 if f % 6 == 0 else 0)
		cad_off = cad_off and int(scans_a[f]) == 3
	_check(cad_on, "B-T1 目标缓存重选节拍：3 条带目标的束在第 0/6/12/18 步各重选一次（其余步零网格查询）",
		"开臂逐步扫描数 %s" % str(scans_c.slice(0, 20)))
	_check(cad_off, "B-T1 关臂每步每束都做一次网格查询（第 20 步前逐步 3 次）", "关臂逐步扫描数 %s" % str(scans_a.slice(0, 20)))
	# 画面偏差：缓存开的束端（世界系）与关臂差 ≤ 原点阈 + 束端阈
	var max_dev := 0.0
	var ra: Array = a["rows"]
	var rc: Array = c["rows"]
	var pts_ok := true
	for f in range(ra.size()):
		var ba: Array = ra[f]
		var bc: Array = rc[f]
		for j in range(mini(ba.size(), bc.size())):
			if not bool(bc[j][2]):
				continue                              # 已回收的束（在册表里等下一拍摘除）不比线端
			var pa: Array = ba[j][3]
			var pc: Array = bc[j][3]
			if pa.size() != 2 or pc.size() != 2 or (bc[j][5] as Array).size() != 2:
				pts_ok = false
				continue
			var dev := ((bc[j][1] as Vector2) + (pc[1] as Vector2)) - ((ba[j][1] as Vector2) + (pa[1] as Vector2))
			max_dev = maxf(max_dev, dev.length())
	_check(pts_ok and max_dev <= 4.5, "B-T1 缓存开的线端与世界真值偏差 ≤ 4 px（实测最大 %.2f px；两条 Line2D 恒为 2 点）" % max_dev)
	_check(int(c["writes"]) < int(a["writes"]),
		"B-T1 Line2D 实写次数下降（关臂 %d 次 → 开臂 %d 次，%d 束步）"
		% [int(a["writes"]), int(c["writes"]), int(a["live_steps"])])
	# 折射场景：拍内新生束（嵌套 spawn）下原地遍历与快照遍历同序同集合
	var e: Dictionary = _t1_arm(-1, false, true)
	var f: Dictionary = _t1_arm(0, false, true)
	where = _diff_where(e["rows"], f["rows"], "行")
	_check(where == "" and e["ledger"] == f["ledger"] and int(e["max_beams"]) >= 3,
		"B-T1 折射场景（拍内嵌套生成子束，在册束峰值 %d）两臂逐位一致（在册束序/回收摘除/结算账本）"
		% int(e["max_beams"]), where)
	# 目标第 3 步死亡 → 当拍重选并回收
	var seqs: Array = []
	for ov in [1, 0]:
		var bs: GDScript = load("res://scripts/combat/weapon/laser_beam.gd")
		bs.set("beam_cache_override", ov)
		bs.set("_cache_fs", -1)
		var wd := _t1_world(false)
		var epool: EnemyPool = wd["epool"]
		var foe := epool.acquire() as Enemy
		foe.spawn(_t1_enemy_data("T1dead"), 1, 0)
		foe.position = Vector2(360.0, 700.0)
		(wd["grid"] as SpaceGrid).rebuild([foe])
		var beam := (wd["lpool"] as LaserBeamPool).acquire() as LaserBeam
		beam.damage_pipeline = wd["pipe"]
		beam.enemy_grid = wd["grid"]
		beam.pool = wd["lpool"]
		beam.spawn({"position": Vector2(360.0, 900.0), "dir": Vector2.UP, "dmg_mult": 0.6,
			"target_uid": foe.uid, "sub_beam": true})
		var seq: Array = []
		var live_seq: Array = []
		for st in range(5):
			if st == 3:
				foe.dead = true
			var s0 := int(bs.get("tgt_scans"))
			beam.tick(T1_DT)
			seq.append(int(bs.get("tgt_scans")) - s0)
			live_seq.append(beam.is_live())
		seqs.append([seq, live_seq])
		foe.dead = true
		_t1_world_end(wd)
		bs.set("beam_cache_override", -1)
		bs.set("_cache_fs", -1)
	_check(seqs[0][0] == [1, 0, 0, 1, 0] and seqs[0][1] == [true, true, true, false, false],
		"B-T1 目标第 3 步死亡 → 当拍重选（扫描）并回收（开臂逐步扫描数 %s、存活 %s）"
		% [str(seqs[0][0]), str(seqs[0][1])])
	_check(seqs[1][0] == [1, 1, 1, 1, 0], "B-T1 关臂同步第 3 步回收（逐步扫描数 %s）" % str(seqs[1][0]))
	# 判定原点白盒（评审 B 复审）：折射子束不走 set_origin*，spawn 若不写 _origin，池复用
	# 会把上一条束的原点残留带进命中判定——三类束各给互异出生位，spawn 后成员必须逐位相等
	var wd2 := _t1_world(false)
	var ats := {"main": Vector2(120.0, 300.0), "sub": Vector2(240.0, 400.0),
		"refract": Vector2(360.0, 500.0)}
	var origin_ok := true
	var origin_bad := ""
	for kind in ["main", "sub", "refract"]:
		var b2 := (wd2["lpool"] as LaserBeamPool).acquire() as LaserBeam
		b2.damage_pipeline = wd2["pipe"]
		b2.enemy_grid = wd2["grid"]
		b2.pool = wd2["lpool"]
		var params: Dictionary = {"position": ats[kind], "dir": Vector2.UP, "dmg_mult": 0.6}
		if kind == "sub":
			params["sub_beam"] = true
		elif kind == "refract":
			params["is_refraction"] = true
			params["depth"] = 1
		b2.spawn(params)
		if b2._origin != b2.position or b2._pos_origin != b2.position:
			origin_ok = false
			origin_bad += "%s " % kind
	_check(origin_ok, "B-T1 判定原点白盒：主束/棱镜副束/折射子束 spawn 后 _origin、_pos_origin 均等于出生位置",
		origin_bad)
	_t1_world_end(wd2)
	var cnt_a: Array = []
	var cnt_c: Array = []
	for row in a["rows"]:
		cnt_a.append((row as Array).size())
	for row in c["rows"]:
		cnt_c.append((row as Array).size())
	print("B-T1 信息 | 末拍在册表里重复登记的束实例数：关臂 %d / 开臂 %d（改前即有的现象——目标死亡的副束次拍补位时从池里取回同一实例）"
		% [int(a["dups"]), int(c["dups"])])
	print("B-T1 信息 | Line2D 实写：关臂 %d / 开臂 %d（%d 束步）；网格查询：关臂 %d / 开臂 %d（30 步）"
		% [int(a["writes"]), int(c["writes"]), int(a["live_steps"]),
		(scans_a.reduce(func(x, y): return int(x) + int(y), 0) as int),
		(scans_c.reduce(func(x, y): return int(x) + int(y), 0) as int)])


# ══ B-T2 敌人表现降频与属性合并写 ══════════════════════════════════════════════
const T2_STEPS := 300
const T2_REF_MD5 := "8ce08c72f86ea2011ef54e57340e638f"                       # 改前源码下「步距 1 + 逐属性写」臂的摘要


func _t2_arm(p_stride: int, p_merge: bool) -> Dictionary:
	var src: GDScript = load("res://scripts/entities/enemy/enemy.gd")
	var patched: bool = src.get("visual_stride_override") != null   # 改前源码：只跑不拨开关
	if patched:
		src.set("visual_stride_override", p_stride)
		src.set("visual_write_merge", p_merge)
		src.set("_stride_fs", -1)
		src.set("vis_beat_frame", -1)
	_arm_facade_on(true)
	_reset_arm_state()
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_prev := epool._capacity
	epool._capacity = 260
	_gl.game_feel.hit_stop_left = 0.0
	_gl.game_feel.hit_stop_active_ms = 0.0
	_gl.set_time_scale(1.0, &"qa_reset")
	seed(30201)
	_uid_ord.clear()
	var foes: Array[Node2D] = []
	var ids: Array[StringName] = [&"E1a", &"E2d", &"E7s", &"E3b", &"E1b"]
	for i in range(20):
		var beh: int = GameConst.EnemyBehavior.RANGED if ids[i % 5] == &"E7s" else -1
		var tg: int = GameConst.TAG_ELITE if (i % 5 == 4 and i >= 15) else 0
		var e := _spawn_enemy(ids[i % 5], 6.0 + float(i % 6) * 3.0, 5000.0,
			Vector2(60.0 + float(i % 10) * 64.0, 200.0 + float(i / 10) * 90.0), beh, tg)
		_gl.elemental.register_host(e)
		if i % 4 == 0:
			e._fade_left = e.FADE_IN_TIME                # 四分之一敌走入场渐显窗
			e.modulate.a = 0.0
		foes.append(e)
	var start_n: Array = []                     # 各敌开跑前的 _tick_visual 累计（池复用实例的计数不随臂清零）
	for e in foes:
		var v: Variant = (e as Enemy).get("_vis_n")
		start_n.append(0 if v == null else int(v))
	# 附着目标取「该步不逢拍」的敌：签名变化必须当拍迫写，不靠正巧轮到
	var j50 := 3 if (50 + (foes[3] as Enemy).uid) % 2 == 1 else 4
	var j120 := 5 if (120 + (foes[5] as Enemy).uid) % 2 == 1 else 6
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var rows: Array = []
	var runs: Array = []
	for f in range(T2_STEPS):
		GameConfig.frame_stamp += 1
		if patched:
			src.set("vis_beat_frame", f)
		if f % 7 == 3:
			var he := foes[(f / 7) % 20] as Enemy
			var r := DamageResult.new()
			r.target_uid = he.uid
			r.final_value = 1.0
			r.pos = he.global_position
			he.take_result(r)
		if f == 50:
			_gl.elemental.apply_attach(foes[j50], GameConst.Element.FIR, 120.0)
		if f == 120:
			_gl.elemental.apply_attach(foes[j120], GameConst.Element.ICE, 120.0)
		_gl._physics_process(DT)
		var snap: Array = []
		var rrow: Array = []
		for e in foes:
			var en := e as Enemy
			snap.append([en._sprite.scale, en._sprite.rotation, en._sprite.position, en._sprite.transform,
				en._sprite.self_modulate, en._sprite.modulate, en.modulate, en.global_position, en.hp, en.dead,
				en._anim_t, en._flash_left, en._fade_left])
			var v: Variant = en.get("_vis_n")
			rrow.append(0 if v == null else int(v))
		rows.append(snap)
		runs.append(rrow)
	_gl.state = GameConst.GameStatus.MENU
	for e in foes:
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	epool._capacity = cap_prev
	if patched:
		src.set("visual_stride_override", -1)
		src.set("visual_write_merge", true)
		src.set("_stride_fs", -1)
		src.set("vis_beat_frame", -1)
	return {"rows": rows, "runs": runs, "j50": j50, "j120": j120, "start": start_n}


func _t2_enemy_visual() -> void:
	print("── B-T2 敌人表现降频与属性合并写：20 敌（杂兵/冲刺/远程/堡垒/精英）× 300 步，受击 43 次 + 两处元素附着 ──")
	var a: Dictionary = _t2_arm(1, false)          # 步距 1 + 逐属性写 = 改前路径
	var b: Dictionary = _t2_arm(1, true)           # 步距 1 + transform 合并写 + 染色去重
	var c: Dictionary = _t2_arm(2, true)           # 步距 2
	var ra: Array = a["rows"]
	var rb: Array = b["rows"]
	var rc: Array = c["rows"]
	var md5_a := _md5(var_to_bytes(ra))
	_check(md5_a == T2_REF_MD5, "B-T2 步距 1 + 逐属性写 与改前参考逐位一致（6000 敌步的 scale/rotation/position/transform/染色/乘色/根 α/位置/血/表现时钟/闪白渐显余量）",
		"md5 %s ≠ 改前 %s" % [md5_a, T2_REF_MD5])
	var core_same := true
	var sr_exact := true
	var max_s := 0.0
	var max_r := 0.0
	for f in range(T2_STEPS):
		for i in range(20):
			var pa: Array = ra[f][i]
			var pb: Array = rb[f][i]
			for k in range(12):
				if k == 0 or k == 1:
					continue                         # scale/rotation 读回值单独比
				if not (pa[k] == pb[k]):
					core_same = false
			if not (pa[0] == pb[0] and pa[1] == pb[1]):
				sr_exact = false
			max_s = maxf(max_s, maxf(absf((pa[0] as Vector2).x - (pb[0] as Vector2).x),
				absf((pa[0] as Vector2).y - (pb[0] as Vector2).y)))
			max_r = maxf(max_r, absf(wrapf(float(pa[1]) - float(pb[1]), -PI, PI)))
	_check(core_same, "B-T2 属性合并写：transform 矩阵/位置/染色/乘色/根 α/世界位/血/表现时钟 与逐属性写两臂逐位一致")
	_check(max_s <= 1.0e-6 and max_r <= 1.0e-6,
		"B-T2 合并写后 scale/rotation 读回值（引擎从矩阵分解得到）与逐属性写差 ≤ 1e-6（scale 最大 %s / rotation 按 2π 卷绕后差最大 %s，读回完全相等=%s；合并写的读回角落在 (−π, π]）"
		% [String.num_scientific(max_s), String.num_scientific(max_r), str(sr_exact)])
	var runs_a: Array = a["runs"]
	var runs_c: Array = c["runs"]
	var total_a := 0
	var total_c := 0
	var lag_over := 0
	var lag_max := 0.0
	var beat_gap_max := 0.0
	var start_a: Array = a["start"]
	var start_c: Array = c["start"]
	for i in range(20):
		total_a += int(runs_a[T2_STEPS - 1][i]) - int(start_a[i])
		total_c += int(runs_c[T2_STEPS - 1][i]) - int(start_c[i])
	var ratio := float(total_c) / float(maxi(total_a, 1))
	_check(ratio <= 0.62 and ratio >= 0.45 and total_a == 20 * T2_STEPS,
		"B-T2 步距 2：_tick_visual 每敌约每 2 步一次（累计 %d 次 = 步距 1 臂 %d 次的 %.0f%%）" % [total_c, total_a, ratio * 100.0])
	for f in range(T2_STEPS):
		for i in range(20):
			var g := absf(float(rc[f][i][10]) - float(ra[f][i][10]))
			var ticked := f == 0 or int(runs_c[f][i]) != int(runs_c[f - 1][i])
			lag_max = maxf(lag_max, g)
			if ticked:
				beat_gap_max = maxf(beat_gap_max, g)
			if g > (0.0 if ticked else DT) + 1.0e-9:
				lag_over += 1
	_check(lag_over == 0 and beat_gap_max <= 1.0e-9,
		"B-T2 步距 2：跳拍的 dt 累计到逢拍一次结清（推进拍两臂表现时钟差最大 %s s；跳拍拍滞后 ≤ 1 步 dt，最大 %s s；越界 %d）"
		% [String.num_scientific(beat_gap_max), String.num_scientific(lag_max), lag_over])
	# 闪白/渐显窗内的每一拍都不许跳：窗内步（按步距 1 臂的上一步末余量 > 0 判定）必有一次推进
	var win_skip := 0
	var win_steps := 0
	for f in range(1, T2_STEPS):
		for i in range(20):
			if float(ra[f - 1][i][11]) > 0.0 or float(ra[f - 1][i][12]) > 0.0:
				win_steps += 1
				if int(runs_c[f][i]) != int(runs_c[f - 1][i]) + 1:
					win_skip += 1
	_check(win_steps > 100 and win_skip == 0,
		"B-T2 步距 2：闪白/渐显窗内 %d 敌步全部当拍推进（漏 %d）" % [win_steps, win_skip])
	var j50 := int(a["j50"])
	var j120 := int(a["j120"])
	_check(int(runs_c[50][j50]) == int(runs_c[49][j50]) + 1 and int(runs_c[120][j120]) == int(runs_c[119][j120]) + 1,
		"B-T2 步距 2：状态位签名变化当拍迫写（第 50 步点燃敌 %d、第 120 步冰附着敌 %d 均不逢拍仍推进）" % [j50, j120])


	# k = 3 同理：每敌约每 3 步一次，跳拍拍滞后 ≤ 2 步 dt、推进拍差 0
	var d: Dictionary = _t2_arm(3, true)
	var rd: Array = d["rows"]
	var runs_d: Array = d["runs"]
	var start_d: Array = d["start"]
	var total_d := 0
	for i in range(20):
		total_d += int(runs_d[T2_STEPS - 1][i]) - int(start_d[i])
	var ratio3 := float(total_d) / float(maxi(total_a, 1))
	var lag3_over := 0
	var lag3_max := 0.0
	for f in range(T2_STEPS):
		for i in range(20):
			var g := absf(float(rd[f][i][10]) - float(ra[f][i][10]))
			var ticked := f == 0 or int(runs_d[f][i]) != int(runs_d[f - 1][i])
			lag3_max = maxf(lag3_max, g)
			if g > (0.0 if ticked else DT * 2.0) + 1.0e-9:
				lag3_over += 1
	_check(ratio3 <= 0.45 and ratio3 >= 0.25 and lag3_over == 0,
		"B-T2 步距 3：_tick_visual 每敌约每 3 步一次（累计 %d 次 = 步距 1 臂 %d 次的 %.0f%%）；跳拍拍滞后 ≤ 2 步 dt（最大 %s s），越界 %d"
		% [total_d, total_a, ratio3 * 100.0, String.num_scientific(lag3_max), lag3_over])
	var z: Dictionary = _t2_arm(0, true)         # 卡面回退值 0：必须等于关（步距 1）
	_check(_diff_where(b["rows"], z["rows"], "步") == "",
		"B-T2 回退值 visual_stride_override = 0 等于关（步距 1 + 合并写两臂逐位相同）")


# ══ B-T3 全原生槽敌人跳过 GDScript Enemy.tick ═════════════════════════════════
const T3_STEPS := 600


func _t3_arm(p_inline: int) -> Dictionary:
	var fs: GDScript = load("res://scripts/core/enemy_sim_facade.gd")
	fs.set("native_inline_override", p_inline)
	var cr_prev: bool = Enemy.CONTACT_RADIAL
	Enemy.CONTACT_RADIAL = true                 # 接触结算走径向臂（信号臂靠物理帧 area_entered，同步驱动进不了场面）
	var es: GDScript = load("res://scripts/entities/enemy/enemy.gd")
	es.set("visual_stride_override", 1)         # 表现步距钉 1——只比 B-T3 自身
	es.set("_stride_fs", -1)
	es.set("vis_beat_frame", -1)
	_arm_facade_on(true)
	_reset_arm_state()
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_prev := epool._capacity
	epool._capacity = 260
	_gl.game_feel.hit_stop_left = 0.0
	_gl.game_feel.hit_stop_active_ms = 0.0
	_gl.set_time_scale(1.0, &"qa_reset")
	_gl.player.hp = 100000.0
	seed(30301)
	_uid_ord.clear()
	var foes: Array[Node2D] = []
	var kinds: Array[StringName] = [&"E1a", &"E1b", &"E2d", &"E7s", &"E1c"]
	for i in range(120):
		var k := i % 5
		var beh: int = GameConst.EnemyBehavior.RANGED if k == 3 else -1
		var tg: int = GameConst.TAG_ELITE if k == 4 else 0
		var ang := TAU * float(i) / 120.0
		var pos := Vector2(360.0, 1000.0) + Vector2.from_angle(ang) \
		* (22.0 if i % 10 == 0 else 90.0 + float(i % 6) * 22.0)   # 十分之一敌出生即在接触距离内
		foes.append(_spawn_enemy(kinds[k], 30.0 + float(i % 7) * 9.0, 5000.0, pos, beh, tg))
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var rows: Array = []
	var t0 := Time.get_ticks_usec()
	for f in range(T3_STEPS):
		GameConfig.frame_stamp += 1
		_gl._physics_process(DT)
		var snap: Array = [_gl.player.hp, _gl.player.invuln_left]
		for e in foes:
			var en := e as Enemy
			snap.append([en.global_position, en.hp, en.modulate.a, en._sprite.scale, en.dead,
				en.sim_full, en._anim_t, en._flash_left])
		rows.append(snap)
	var us := Time.get_ticks_usec() - t0
	var fac := EnemySimFacade.instance
	var hybrid_n := int(fac.get("_hybrid_n"))
	var full_n := 0
	for e in foes:
		if (e as Enemy).sim_full:
			full_n += 1
	_gl.state = GameConst.GameStatus.MENU
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	epool._capacity = cap_prev
	fs.set("native_inline_override", -1)
	es.set("visual_stride_override", -1)
	es.set("_stride_fs", -1)
	Enemy.CONTACT_RADIAL = cr_prev
	return {"rows": rows, "us": us, "hybrid_n": hybrid_n, "full_n": full_n}


func _t3_native_inline() -> void:
	print("── B-T3 全原生槽就地消费：120 敌（杂兵 60 / 冲刺 20 / 远程 20 / 精英 20）× 600 步，开关 关/开 两臂 ──")
	var a: Dictionary = _t3_arm(0)
	var b: Dictionary = _t3_arm(1)
	var ra: Array = a["rows"]
	var where := _diff_where(a["rows"], b["rows"], "步")
	var hit_steps := 0
	for f in range(1, T3_STEPS):
		if float(ra[f][0]) != float(ra[f - 1][0]):
			hit_steps += 1
	_check(where == "", "B-T3 两臂 600 步逐位一致（120 敌的位/血/根 α/本体 scale/死亡/槽别/表现时钟/闪白余量 + 玩家血与无敌帧逐步轨迹）",
		where)
	_check(int(a["hybrid_n"]) == int(b["hybrid_n"]) and int(a["hybrid_n"]) > 0 and int(a["full_n"]) > 0 and hit_steps > 10,
		"B-T3 对拍场面非空（混合槽 %d / 全量原生槽 %d；玩家掉血步数 %d，血 %.0f → %.0f）"
		% [int(a["hybrid_n"]), int(a["full_n"]), hit_steps, float(ra[0][0]), float(ra[T3_STEPS - 1][0])])
	print("B-T3 信息 | 600 步驱动耗时：关臂 %.0f ms / 开臂 %.0f ms" % [a["us"] / 1000.0, b["us"] / 1000.0])




# ══ B-T5b 跳字限频 ════════════════════════════════════════════════════════════
func _t5b_sum(pm: PopupManager) -> float:
	var s := 0.0
	for p in pm._active_list:
		s += float((p as DamagePopup).merged_value)
	return s


func _t5b_pend(pm: PopupManager) -> float:
	var s := 0.0
	for k in pm._det_pending:
		s += float((pm._det_pending[k] as Dictionary)["value"])
	return s


func _t5b_core(p_out: Dictionary) -> Dictionary:
	# 两臂可比部分：去掉随保帧模式（R269 同屏帽 12）而变、与本卡限频无关的两项
	var d: Dictionary = p_out.duplicate()
	d.erase("det_retired")
	d.erase("active_end")
	return d


func _t5b_run(p_trim: int, p_boost: int, p_tier: int, p_groups: int) -> Dictionary:
	# 同反应类型 200 次（分 20 帧）+ 间隔到期后 1 次；引爆 200 次（p_groups 个目标组 × 每次 5.0）；
	# 再推 1 秒让挂起项补起。引爆值账 = 起字值 + 并入值 + 挂起值；起字后上屏、又被同屏帽
	# 提前回收的计入「已显示」（保帧模式同屏帽 12 是 R269 既有行为，不在本卡改动面）
	var src: GDScript = load("res://scripts/ui/popup_manager.gd")
	src.set("popup_trim_override", p_trim)
	var numbers_prev: bool = bool(Meta.settings("damage_numbers_on"))
	Meta.set_setting("damage_numbers_on", true)
	var pool := PopupPool.new()
	pool.setup(&"r301_popup_t5b", load(POPUP_SCENE) as PackedScene, 256)
	tree.root.add_child(pool)
	pool.prewarm(256)
	var pm := PopupManager.new()
	tree.root.add_child(pm)                     # 保帧模式 tick 内读 get_tree()——挂树免报错
	pm.setup(pool)
	pm.baseline_provider = Callable()
	pm.rate_now_ms = 5000
	var b_prev := int(PerfGovernor.boost_override)
	var t_prev := int(PerfGovernor.load_tier_override)
	PerfGovernor.boost_override = p_boost
	PerfGovernor.load_tier_override = p_tier
	var rxn: int = GameConst.ReactionType.RXN_ICE_LTG
	var c0: int = DebugStats.get_counter(&"popup_spawn")
	for i in range(200):
		if i % 10 == 0:
			GameConfig.frame_stamp += 1            # 20 帧——帧帽（3/帧）不至于把 200 次全压掉
		pm.on_reaction_triggered(rxn, Vector2(100.0 + float(i % 20) * 25.0, 300.0 + float(i % 10) * 40.0), 9300 + i)
	var rxn_new := DebugStats.get_counter(&"popup_spawn") - c0
	var rxn_dropped := int(pm.rate_dropped())
	pm.rate_now_ms += 250
	var c1: int = DebugStats.get_counter(&"popup_spawn")
	pm.on_reaction_triggered(rxn, Vector2(360.0, 640.0), 9999)
	var rxn_after_gap := DebugStats.get_counter(&"popup_spawn") - c1
	var c2: int = DebugStats.get_counter(&"popup_spawn")
	pm._w8_agg_frame = GameConfig.frame_stamp    # 帧聚合表换帧先清空——预热，免得测试预填的首个值被清掉
	var det_new := 0
	var det_shown := 0.0
	var det_retired := 0.0
	for i in range(200):
		var uid := 9201 + i % p_groups
		pm._w8_frame_agg[uid] = 5.0
		var s0 := _t5b_sum(pm)
		var p0 := _t5b_pend(pm)
		pm.on_w8_detonated(Vector2(150.0 + float(i % p_groups) * 30.0, 500.0), uid)
		var s1 := _t5b_sum(pm)
		var p1 := _t5b_pend(pm)
		if DebugStats.get_counter(&"popup_spawn") != c2 + det_new:
			det_new += 1                        # 新起一张（值 5.0）；同拍若有回收，在场值增量不足 5.0
			det_shown += 5.0
			det_retired += 5.0 - (s1 - s0)
		else:
			det_shown += (s1 - s0) + (p1 - p0)  # 并入在场同目标大字，或挂起
	var pend := _t5b_pend(pm)
	var pend_n := (pm._det_pending as Dictionary).size()
	pm.rate_now_ms += 1000
	var s2 := _t5b_sum(pm)
	var p2 := _t5b_pend(pm)
	var c3: int = DebugStats.get_counter(&"popup_spawn")
	pm.tick(DT)
	var det_flush := DebugStats.get_counter(&"popup_spawn") - c3
	var pend_left := _t5b_pend(pm)
	det_retired += (p2 - pend_left) - (_t5b_sum(pm) - s2)   # 补起值里被同屏帽回收的
	var out := {"rxn_new": rxn_new, "rxn_dropped": rxn_dropped, "rxn_after_gap": rxn_after_gap,
		"det_new": det_new, "det_flush": det_flush, "pend_n": pend_n,
		"det_sum": det_shown + pend, "det_sum2": _t5b_sum(pm) + det_retired + pend_left,
		"pend_left": pend_left, "det_retired": det_retired, "active_end": int(pm.active_popups)}
	PerfGovernor.boost_override = b_prev
	PerfGovernor.load_tier_override = t_prev
	src.set("popup_trim_override", -1)
	pm.free()
	pool.free()
	Meta.set_setting("damage_numbers_on", numbers_prev)
	return out


func _t5b_popup_trim() -> void:
	print("── B-T5b 跳字限频：强制开 / 手机自动（保帧模式开 ∧ 降载档位 1）/ 强制关 / 桌面自动 四臂 + 40 目标组挂起补起 ──")
	var on: Dictionary = _t5b_run(1, 0, 0, 5)
	var auto: Dictionary = _t5b_run(-1, 1, 1, 5)
	var off: Dictionary = _t5b_run(0, 0, 0, 5)
	var desk: Dictionary = _t5b_run(-1, 0, 0, 5)
	var wide: Dictionary = _t5b_run(1, 0, 0, 40)
	_check(int(on["rxn_new"]) <= 4 and int(on["rxn_dropped"]) == 200 - int(on["rxn_new"]),
		"B-T5b 同反应类型 1 秒内 200 次 → 新起标签 %d 张（≤ 4），限频丢弃 %d" % [int(on["rxn_new"]), int(on["rxn_dropped"])])
	_check(int(on["rxn_after_gap"]) == 1, "B-T5b 距上次起标签满 0.25 秒后再来一次 → 放行（新起 %d）" % int(on["rxn_after_gap"]))
	_check(int(on["det_new"]) <= 12 and absf(float(on["det_sum"]) - 1000.0) < 1.0e-6,
		"B-T5b 引爆 200 次（5 目标组）→ 新起大字 %d 张（≤ 12），起字+并入+挂起值和 = %.1f（应 1000）"
		% [int(on["det_new"]), float(on["det_sum"])])
	_check(int(on["pend_n"]) == 0 and int(on["det_flush"]) <= 12 and absf(float(on["det_sum2"]) - 1000.0) < 1.0e-6,
		"B-T5b 下个限频窗挂起项补起 %d 张（≤ 12），挂起余 %d 组，在场+挂起+已回收值和 = %.1f（应 1000；保帧臂另有同屏帽回收 %.1f）"
		% [int(on["det_flush"]), int(on["pend_n"]), float(on["det_sum2"]), float(auto["det_retired"])])
	_check(_t5b_core(auto) == _t5b_core(on), "B-T5b 手机自动（保帧模式开 ∧ 降载档位 1）与强制开结果一致（不计保帧模式自带的同屏帽回收数）",
		_diff_where(_t5b_core(on), _t5b_core(auto), "臂"))
	_check(off == desk and int(off["rxn_new"]) > 4 and int(off["det_new"]) > 12,
		"B-T5b 强制关与桌面自动两臂一致且不限频（反应标签新起 %d 张、引爆大字新起 %d 张）"
		% [int(off["rxn_new"]), int(off["det_new"])], _diff_where(off, desk, "臂"))
	_check(int(wide["det_new"]) == 12 and int(wide["pend_n"]) == 28 and int(wide["det_flush"]) == 12
			and absf(float(wide["pend_left"]) - 400.0) < 1.0e-6 and absf(float(wide["det_sum2"]) - 1000.0) < 1.0e-6,
		"B-T5b 引爆 40 目标组 200 次：新起 %d 张、超帽且无同目标在场大字的挂起 %d 组；下个窗补起 %d 张后仍挂起 %.1f，值和 = %.1f（应 1000）"
		% [int(wide["det_new"]), int(wide["pend_n"]), int(wide["det_flush"]), float(wide["pend_left"]), float(wide["det_sum2"])])
