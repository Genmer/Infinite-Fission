# tests/qa_r302_m4_vismd5_cases.gd —— R302 M4「手机 + 保帧模式」表现层 md5 臂用例体（入口运行时加载）。
# 夹具照 qa_r301_simtrim_cases.gd 的 B-T2 臂（main.tscn 落地 → 冻结引擎回调 → 直调
# _gl._physics_process 固定步驱动；同一种子逐帧快照 var_to_bytes md5 对拍），不改既有
# B-T2 参考值——本套件是独立整局驱动，快照在 T2 字段外追加 各类状态表现件的 visible
# 计数与 _burn_ember.visible。
# 三组工况（每组内跑「两个回滚开关全关 / 全开」两臂）：
#   G1 mobile=1 + boost=1 + fullload_override=1（满载门真，状态表现件全隐）
#   G2 mobile=1 + boost=1 + fullload_override=0（门关，但 boost 把 fx 帽钉 0 → 四族仍 0 预算，
#     余烬光晕与本体染色照走——任务书字面工况）
#   G3 mobile=1 + boost=1 + fullload_override=0 + tier_override=3（tier 注入解 fx 帽，
#     状态档 2 → 四族真建真显参与快照；任务书「状态表现件真的显示出来参与快照」的落地组）
# 620 物理步；点燃 / 冻结 / 感电 / 超导按 90 步周期往四类目标轮附（G3 断言各状态表现件
# 至少建出过一次、_burn_ember 显过一次）。台架钉档照硬规则（meta_pin_defaults / meta_restore）。
# 产品语义注（G2 与任务书字面预期不符处）：PerfGovernor.fx_quality_cap() 在 boost_mode()
# 时钉 0（R269 语义），故 boost=1 下状态档恒 0、四族预算 0 不建件——已在交稿报主 Agent。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const MT2_STEPS := 620
const ARM_SEED := 30204101                    # 出生/池序播种（每臂一次）
const ARM_SEED2 := 30204201                   # 每帧重播种基（seed(ARM_SEED2 + f + 1)）

const EXPECTED_CASES := 7                    # P1 + A5 + Z1 自身（Z2 在守卫之后，同 arms 口径）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _uid_ord: Dictionary = {}
var _backup: Dictionary = {}
var _saved := {}
var _completed := false

# ── 台架钉档（qa_r301_simtrim_cases.gd 同表——带绝对参考值的整局套件用） ──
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


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {
		"passdown": Enemy.sfx_q_passdown, "reuse": ElementalSystem.rxn_stack_reuse,
		"mobile": GameConfig.mobile_override, "boost": PerfGovernor.boost_override,
		"fullload": Enemy.fullload_override, "tier": PerfGovernor.tier_override,
	}
	PerfGovernor.set_process(false)
	_p_defaults()
	_backup = meta_pin_defaults()
	await _boot()
	_a_groups()
	await _cleanup_world()
	_restore_statics()
	meta_restore(_backup)
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


func _p_defaults() -> void:
	print("── P 两回滚开关缺省 ──")
	_check("P 进套件时 sfx_q_passdown / rxn_stack_reuse 两回滚开关缺省开",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse,
		"passdown=%s reuse=%s" % [str(Enemy.sfx_q_passdown), str(ElementalSystem.rxn_stack_reuse)])


# ── 台架（qa_r301_simtrim_cases.gd 精简版：无 EventBus 台账、无弹池换装） ──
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


func _freeze_engine_callbacks(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_engine_callbacks(c)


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
	_gl.player.respawn()
	_gl.player.input_enabled = false
	_gl.player.global_position = Vector2(360.0, 1000.0)
	GameConst._uid_counter = 20000
	_gl._reset_separation_wheel()


# ── M-T2 臂 ───────────────────────────────────────────────────────
func _vis_n(p_arr: Array) -> int:
	var n := 0
	for node in p_arr:
		if (node as CanvasItem).visible:
			n += 1
	return n


func _vis_one(p_n: CanvasItem) -> int:
	# 快照口径：未建件与已建隐藏同为 0（敌池跨臂复用实例会把先跑臂建出的隐藏节点
	# 带进后跑臂，「件不存在」不是两臂行为差——md5 只认显隐）
	return 1 if (p_n != null and p_n.visible) else 0


func _mt2_states(p_f: int, p_foes: Array) -> void:
	# 90 步周期：点燃 / 寒滞→冻结（满槽触发）/ 感电（部分槽，亮雷读 gauges[LTG]>0）/
	# 冰+电双槽同挂（均不满槽 → 双槽非零 → 反应扫描判超导，mist 显）
	if p_f % 90 == 30:
		_gl.elemental.apply_attach(p_foes[3], GameConst.Element.FIR, 120.0)
	if p_f % 90 == 40:
		_gl.elemental.apply_attach(p_foes[5], GameConst.Element.ICE, 120.0)
	if p_f % 90 == 47:
		_gl.elemental.apply_attach(p_foes[5], GameConst.Element.ICE, 120.0)
	if p_f % 90 == 55:
		_gl.elemental.apply_attach(p_foes[7], GameConst.Element.LTG, 40.0)
	if p_f % 90 == 62:
		_gl.elemental.apply_attach(p_foes[9], GameConst.Element.ICE, 40.0)
	if p_f % 90 == 65:
		_gl.elemental.apply_attach(p_foes[9], GameConst.Element.LTG, 40.0)


func _mt2_arm(p_passdown: bool, p_reuse: bool, p_fullload: int, p_tier: int) -> Dictionary:
	Enemy.sfx_q_passdown = p_passdown
	ElementalSystem.rxn_stack_reuse = p_reuse
	GameConfig.mobile_override = 1
	PerfGovernor.boost_override = 1
	Enemy.fullload_override = p_fullload
	PerfGovernor.tier_override = p_tier
	_reset_arm_state()
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_prev := epool._capacity
	epool._capacity = 260
	_gl.game_feel.hit_stop_left = 0.0
	_gl.game_feel.hit_stop_active_ms = 0.0
	_gl.set_time_scale(1.0, &"qa_reset")
	_gl.player.hp = 100000.0
	seed(ARM_SEED)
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
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var rows: Array = []
	var dbg7: Array = []                         # 敌 7 感电线诊断（帧/shocked/写透余量/弧cd/弧余量）
	var max_cnt := {"flames": 0, "shards": 0, "arcs": 0, "mist": 0, "ring": 0, "bolt": 0,
		"ember": 0}
	for f in range(MT2_STEPS):
		GameConfig.frame_stamp += 1
		if f % 7 == 3:
			var he := foes[(f / 7) % 20] as Enemy
			var r := DamageResult.new()
			r.target_uid = he.uid
			r.final_value = 1.0
			r.pos = he.global_position
			he.take_result(r)
		_mt2_states(f, foes)
		# 每帧重播种：全局 randf 流被弹段/音效/跳字/表现件打击节拍多处共享，与开关无关的
		# 流漂移会让两臂长跑错相——逐帧对齐后，md5 差只剩真状态差；开关路径自身的消费
		# 不变已由 sfxq 套件 C 段单独证明
		seed(ARM_SEED2 + f + 1)
		_gl._physics_process(DT)
		var snap: Array = []
		for e2 in foes:
			var en := e2 as Enemy
			# 快照只含 visible 计数——建件数不进 md5（敌池跨臂复用实例，先跑的臂会把
			# 已建节点留给后跑的臂，建件数序列会因此错相；visible 计数与 max 探针不受影响）
			snap.append([en._sprite.scale, en._sprite.rotation, en._sprite.position,
				en._sprite.transform, en._sprite.self_modulate, en._sprite.modulate,
				en.modulate, en.global_position, en.hp, en.dead, en._anim_t, en._flash_left,
				en._fade_left, _vis_n(en._burn_flames), _vis_n(en._frost_shards),
				_vis_n(en._shock_arcs), _vis_n(en._super_mist),
				_vis_one(en._burn_ember), _vis_one(en._frost_ring), _vis_one(en._shock_bolt),
				var_to_bytes(en._shock_arc_cd), var_to_bytes(en._shock_bolt_cd)])
			max_cnt["flames"] = maxi(int(max_cnt["flames"]), en._burn_flames.size())
			max_cnt["shards"] = maxi(int(max_cnt["shards"]), en._frost_shards.size())
			max_cnt["arcs"] = maxi(int(max_cnt["arcs"]), en._shock_arcs.size())
			max_cnt["mist"] = maxi(int(max_cnt["mist"]), en._super_mist.size())
			if _vis_one(en._frost_ring) == 1:
				max_cnt["ring"] = 1
			if _vis_one(en._shock_bolt) == 1:
				max_cnt["bolt"] = 1
			if _vis_one(en._burn_ember) == 1:
				max_cnt["ember"] = 1
		rows.append(snap)
		# 敌 7 感电线诊断（md5 不一致时打印）：帧 / shocked / 写透余量 / 弧 cd / 弧余量
		var e7 := foes[7] as Enemy
		dbg7.append([f, 1 if e7.elemental.gauges[GameConst.Element.LTG] > 0.0 else 0,
			e7._sfx_write_left, e7._shock_arc_cd, e7._shock_arc_left])
	_gl.state = GameConst.GameStatus.MENU
	for e3 in foes:
		if is_instance_valid(e3):
			_gl.elemental.unregister_host(e3)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	epool._capacity = cap_prev
	return {"rows": rows, "max": max_cnt, "steps": MT2_STEPS, "dbg7": dbg7}


func _md5(p_bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(p_bytes)
	return ctx.finish().hex_encode()


func _first_diff(p_rows_a: Array, p_rows_b: Array) -> String:
	# 首个叶级不等处（帧/敌/字段下标与两臂取值）——md5 不一致时的定位输出
	for f in mini(p_rows_a.size(), p_rows_b.size()):
		var ra: Array = p_rows_a[f]
		var rb: Array = p_rows_b[f]
		for e in mini(ra.size(), rb.size()):
			var va: Array = ra[e]
			var vb: Array = rb[e]
			for k in mini(va.size(), vb.size()):
				if not (va[k] == vb[k]):
					return "帧=%d 敌=%d 字段=%d 关臂=%s 开臂=%s" % [f, e, k, str(va[k]), str(vb[k])]
	return "行数 %d vs %d" % [p_rows_a.size(), p_rows_b.size()]


func _run_group(p_tag: String, p_fullload: int, p_tier: int) -> Array:
	var off := _mt2_arm(false, false, p_fullload, p_tier)
	var on := _mt2_arm(true, true, p_fullload, p_tier)
	var md5_off := _md5(var_to_bytes(off["rows"]))
	var md5_on := _md5(var_to_bytes(on["rows"]))
	print("  INFO | %s 两臂逐帧快照 md5：关臂 %s / 开臂 %s（%d 步 × 20 敌 × 22 字段）"
		% [p_tag, md5_off, md5_on, MT2_STEPS])
	if md5_off != md5_on:
		print("  INFO | %s 首个差异：%s" % [p_tag, _first_diff(off["rows"], on["rows"])])
		print("  INFO | %s 差异邻域：%s" % [p_tag,
			_diff_context(off["rows"], on["rows"])])
		if p_tag.begins_with("G3"):
			print("  INFO | G3 敌7 感电线（帧 shocked 写透余量 弧cd 弧余量）关臂 144..158：")
			for row: Array in _dbg_window((off as Dictionary)["dbg7"], 144, 158):
				print("      %s" % str(row))
			print("  INFO | G3 敌7 感电线 开臂 144..158：")
			for row: Array in _dbg_window((on as Dictionary)["dbg7"], 144, 158):
				print("      %s" % str(row))
	return [off, on, md5_off, md5_on]


func _dbg_window(p_dbg: Array, p_from: int, p_to: int) -> Array:
	var out: Array = []
	for row in p_dbg:
		if int((row as Array)[0]) >= p_from and int((row as Array)[0]) <= p_to:
			out.append(row)
	return out


func _diff_context(p_rows_a: Array, p_rows_b: Array) -> String:
	# 首个差异帧前后各 6 帧的该敌 6 个显隐字段（13~19），排两行对照
	var fd := _first_diff(p_rows_a, p_rows_b)
	var parts: PackedStringArray = fd.split(" ")
	var f := -1
	var e := -1
	for s in parts:
		if s.begins_with("帧="):
			f = s.substr(2).to_int()
		if s.begins_with("敌="):
			e = s.substr(2).to_int()
	if f < 0 or e < 0:
		return fd
	var out := "敌 %d 字段 13..19（flames/shards/arcs/mist/ember/ring/bolt）帧 %d..%d：" \
		% [e, maxi(f - 6, 0), mini(f + 6, p_rows_a.size() - 1)]
	var fa := maxi(f - 6, 0)
	var fb := mini(f + 6, p_rows_a.size() - 1)
	out += "\n    关臂 "
	for ff in range(fa, fb + 1):
		var row: Array = (p_rows_a[ff] as Array)[e]
		out += "%d:%s " % [ff, _vis_bits(row)]
	out += "\n    开臂 "
	for ff in range(fa, fb + 1):
		var row: Array = (p_rows_b[ff] as Array)[e]
		out += "%d:%s " % [ff, _vis_bits(row)]
	return out


func _vis_bits(p_row: Array) -> String:
	return "%d%d%d%d%d%d%d" % [int(p_row[13]), int(p_row[14]), int(p_row[15]),
		int(p_row[16]), int(p_row[17]), int(p_row[18]), int(p_row[19])]


func _a_groups() -> void:
	print("── A 三组工况：两回滚开关全关 / 全开，逐帧快照 md5 对拍 ──")
	var g1: Array = _run_group("G1 满载门真", 1, -1)
	_check("A G1（手机+保帧，满载门真）：全关 / 全开两臂 %d 步逐帧快照 md5 相同（状态表现件全隐下的染色 / 余烬 / 血量 / 表现时钟账）"
		% MT2_STEPS, String(g1[2]) != "" and String(g1[2]) == String(g1[3]),
		"关臂=%s 开臂=%s" % [str(g1[2]), str(g1[3])])
	var g1_max: Dictionary = (g1[0] as Dictionary)["max"]
	_check("A G1 满载门隐藏语义：状态档 0 下四族状态表现件整局从未建出（火苗/冰渣/电弧/雾点峰值计数均为 0）",
		int(g1_max["flames"]) == 0 and int(g1_max["shards"]) == 0 and int(g1_max["arcs"]) == 0
			and int(g1_max["mist"]) == 0,
		"max=%s" % str(g1_max))
	var g2: Array = _run_group("G2 满载门关（boost 帽 0）", 0, -1)
	_check("A G2（手机+保帧，fullload_override=0）：全关 / 全开两臂 %d 步逐帧快照 md5 相同（boost 帽 0 的状态档 0 账）"
		% MT2_STEPS, String(g2[2]) != "" and String(g2[2]) == String(g2[3]),
		"关臂=%s 开臂=%s" % [str(g2[2]), str(g2[3])])
	var g3: Array = _run_group("G3 满载门关 + tier 注入 3", 0, 3)
	_check("A G3（手机+保帧，tier_override=3 解 fx 帽）：全关 / 全开两臂 %d 步逐帧快照 md5 相同（四族状态表现件真显参与快照）"
		% MT2_STEPS, String(g3[2]) != "" and String(g3[2]) == String(g3[3]),
		"关臂=%s 开臂=%s" % [str(g3[2]), str(g3[3])])
	var g3_max: Dictionary = (g3[0] as Dictionary)["max"]
	var probe_note: String = "（max=%s）" % str(g3_max)
	_check("A G3 探针有效性：点燃余烬、火苗、冰渣、冰环、电弧、落雷、超导雾点整局各至少建出 / 显出过一次" + probe_note,
		int(g3_max["flames"]) > 0 and int(g3_max["shards"]) > 0 and int(g3_max["arcs"]) > 0
			and int(g3_max["mist"]) > 0 and int(g3_max["ring"]) > 0 and int(g3_max["bolt"]) > 0
			and int(g3_max["ember"]) > 0,
		"max=%s" % str(g3_max))


# ── 收尾与守卫 ────────────────────────────────────────────────────
func _cleanup_world() -> void:
	if _gl == null:
		return
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	_gl.state = GameConst.GameStatus.MENU
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.wave_director.advance_blocked = false
	await tree.process_frame


func _restore_statics() -> void:
	Enemy.sfx_q_passdown = bool(_saved.passdown)
	ElementalSystem.rxn_stack_reuse = bool(_saved.reuse)
	GameConfig.mobile_override = int(_saved.mobile)
	PerfGovernor.boost_override = int(_saved.boost)
	Enemy.fullload_override = int(_saved.fullload)
	PerfGovernor.tier_override = int(_saved.tier)


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
	_check("Z2 出口净场：两回滚开关复位开、mobile/boost/fullload/tier 覆写口复位 -1、设置表复位进套件前值",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse
			and int(GameConfig.mobile_override) == int(_saved.mobile)
			and int(PerfGovernor.boost_override) == int(_saved.boost)
			and int(Enemy.fullload_override) == int(_saved.fullload)
			and int(PerfGovernor.tier_override) == int(_saved.tier)
			and Meta._settings == (_backup["_settings"] as Dictionary),
		"passdown=%s reuse=%s mobile=%d boost=%d fullload=%d tier=%d" % [
			str(Enemy.sfx_q_passdown), str(ElementalSystem.rxn_stack_reuse),
			int(GameConfig.mobile_override), int(PerfGovernor.boost_override),
			int(Enemy.fullload_override), int(PerfGovernor.tier_override)])
