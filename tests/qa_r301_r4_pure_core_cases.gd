# tests/qa_r301_r4_pure_core_cases.gd — R301 R4 批次 A 用例体（入口运行时加载）。
# 台架 = qa_r301_simtrim 先例：main.tscn 落地 → 冻结引擎回调 → 直调 Enemy/
# ElementalSystem/ModifierStack 方法；两臂（static 开关 false/true）同种子同调用序
# 逐位对拍；收尾 static 门复位。微基准只报数不判红（保留门槛由主 Agent 看数定）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const ENEMY_SRC := "res://scripts/entities/enemy/enemy.gd"
const MS_SRC := "res://scripts/core/damage/modifier_stack.gd"
const ES_SRC := "res://scripts/combat/elemental/elemental_system.gd"
const DT := 1.0 / 60.0

# ElementalState 全部脚本成员（含私有缓冲）——E1 快照逐字段取值清单
const ST_FIELDS: Array[String] = ["gauges", "immune_mask", "burn_layers", "burn_timer",
	"dot_tick_left", "burn_tick", "burn_dot_ratio", "burn_snapshot_atk", "chill_timer",
	"chill_slow", "freeze_timer", "vuln_timer", "vuln_mult", "shock_chain_cd",
	"shock_chain_targets", "shock_chain_decay", "burn_spread_radius", "reaction_cd",
	"superconduct_left", "superconduct_active", "superconduct_delta",
	"last_attach_snapshot", "bloom_timer", "bloom_snapshot_atk", "bloom_active",
	"_chill_from_full", "_expired_scratch"]

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	await _boot()
	_f1_flash_two_arm()
	_f2_boundaries()
	_f3_place_contract()
	_m1_empty_pool()
	_e1_idle_hosts()
	_micro()
	await _cleanup()
	for f in _failures:
		print("  失败项 | " + f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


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


func _diff_where(a: Variant, b: Variant, p_path: String = "") -> String:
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


# ── 台架 ────────────────────────────────────────────────────────────────────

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


func _fixture_data(p_id: StringName) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.behavior = GameConst.EnemyBehavior.CHASE
	d.hp_base = 100000.0
	d.spd_base = 0.0
	d.dmg_base = 8.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _spawn_enemy(p_id: StringName, p_pos: Vector2) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.bucket_host = pool.bucket_host
	e.spawn(_fixture_data(p_id), 1, 0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.global_position = p_pos
	e.ip_birth_snap()
	e._sync_visual()
	_gl.spawner.active.append(e)
	return e


func _release_all_enemies() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			(e as Enemy).dead = true
			pool.release(e)
	_gl.spawner.active.clear()


func _cleanup() -> void:
	if _gl == null:
		return
	# 台架纪律：static 门收尾复位
	var en: GDScript = load(ENEMY_SRC)
	var ms: GDScript = load(MS_SRC)
	var es: GDScript = load(ES_SRC)
	en.set("flash_same_tex_skip", true)
	en.set("flash_write_dedupe", true)
	en.set("fullload_override", -1)
	Enemy.FLASH_TEX = true
	Enemy.BODY_MM = true
	ms.set("empty_pool_fast", true)
	ms.set("AGG_TYPED", false)
	es.set("idle_host_guard", true)
	es.set("typed_host_read", true)
	TexBucketHost.shortcircuit_place = false
	_release_all_enemies()
	_gl.wave_director.advance_blocked = false
	await tree.process_frame


# ══ F1 闪白两臂（B-1）═════════════════════════════════════════════════════════

# 池是后进先出，两臂拿到的实例与下标映射相反——材质/父节点按「是不是自己的」记；
# 贴图按「同一张图 = 同一个序号」记（对象号不能直接比）；闪白已摘时 _flash_tex_last 是归池残留，记 null
var _tex_tok_map: Dictionary = {}


func _tex_tok(p_t: Variant) -> int:
	if p_t == null:
		return -1
	if not _tex_tok_map.has(p_t):
		_tex_tok_map[p_t] = _tex_tok_map.size()
	return int(_tex_tok_map[p_t])


func _snap_enemy(p_e: Enemy) -> Array:
	var mat: Variant = p_e._sprite.material
	var mirror_tex: Variant = (p_e.bucket_host as TexBucketHost).mirror_tex_of(p_e)
	return [p_e._flash_left, p_e._flash_tex_on, p_e._flash_tex_strong,
		_tex_tok(p_e._flash_tex_last) if p_e._flash_tex_on else -1,
		_tex_tok(p_e._sprite.texture), p_e._sprite.visible, p_e._sprite.modulate,
		p_e._sprite.self_modulate,
		null if mat == null else (mat == p_e._material), p_e._sprite.get_parent() == p_e,
		p_e._mm_on, p_e.modulate, _tex_tok(mirror_tex)]


func _flash_tex_path_on() -> void:
	Enemy.fullload_override = 1
	Enemy.FLASH_TEX = true
	Enemy.BODY_MM = true


func _f1_flash_arm(p_skip: bool) -> Array:
	var src: GDScript = load(ENEMY_SRC)
	src.set("flash_same_tex_skip", p_skip)
	src.set("flash_write_dedupe", true)
	_flash_tex_path_on()
	GameConst._uid_counter = 20000
	seed(40101)
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_save := epool._capacity
	epool._capacity = 260
	var foes: Array = []
	for i in range(20):
		foes.append(_spawn_enemy(StringName("F1e%d" % i),
			Vector2(40.0 + float(i % 10) * 64.0, 200.0 + float(i / 10) * 90.0)))
	var frames: Array = []
	for f in range(300):
		if f % 5 == 0:
			for k in range(3):
				var he := foes[(f + k * 7) % 20] as Enemy
				he._flash_left = he.FLASH_TIME
				he._apply_flash(1.0)
		for e in foes:
			(e as Enemy)._tick_fade_flash(DT)
		var row: Array = []
		for e in foes:
			row.append(_snap_enemy(e as Enemy))
		frames.append(var_to_bytes(row))
	_release_all_enemies()
	epool._capacity = cap_save
	Enemy.fullload_override = -1
	src.set("flash_same_tex_skip", true)
	return frames


func _f1_flash_two_arm() -> void:
	print("── F1 闪白两臂：20 敌强制贴图路径 × 300 拍，每 5 拍 3 敌起闪 + 每拍推进渐显/闪白衰减 ──")
	var off: Array = _f1_flash_arm(false)
	var on: Array = _f1_flash_arm(true)
	var off2: Array = _f1_flash_arm(false)
	var first_self := -1
	for f in range(300):
		if not (off[f] == off2[f]):
			first_self = f
			break
	_check(first_self < 0, "F1 台架确定性：关臂跑两次逐帧快照相同", "首异拍=%d" % first_self)
	if first_self >= 0:
		var da: Array = bytes_to_var(off[first_self])
		var db: Array = bytes_to_var(off2[first_self])
		var shown := 0
		for i in range(da.size()):
			for j in range((da[i] as Array).size()):
				if not (da[i][j] == db[i][j]) and shown < 12:
					print("DBG tick=%d enemy=%d field=%d  %s | %s" % [first_self, i, j, str(da[i][j]), str(db[i][j])])
					shown += 1
	var first_diff := -1
	for f in range(300):
		if not (off[f] == on[f]):
			first_diff = f
			break
	_check(first_diff < 0, "F1 两臂 300 拍逐帧 20 敌快照 var_to_bytes 全等（_flash_left/_flash_tex_on/_flash_tex_strong/_flash_tex_last/_sprite 贴图·可见·乘色·自色·材质·父桶/_mm_on/节点 modulate/镜像键）",
		"首异拍=%d" % first_diff)


# ══ F2 四个边界两臂（B-1）═════════════════════════════════════════════════════

func _f2_run_arm(p_skip: bool, p_drive: Callable) -> Array:
	var src: GDScript = load(ENEMY_SRC)
	src.set("flash_same_tex_skip", p_skip)
	_flash_tex_path_on()
	GameConst._uid_counter = 20000
	seed(40102)
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_save := epool._capacity
	epool._capacity = 260
	var e := _spawn_enemy(&"F2e", Vector2(300.0, 400.0))
	var snaps: Array = []
	(p_drive as Callable).call(e, snaps)
	_release_all_enemies()
	epool._capacity = cap_save
	Enemy.fullload_override = -1
	src.set("flash_same_tex_skip", true)
	return snaps


func _hit_window(p_e: Enemy) -> void:
	p_e._flash_left = p_e.FLASH_TIME
	p_e._apply_flash(1.0)


func _f2a_drive(p_e: Enemy, p_snaps: Array) -> void:
	_hit_window(p_e)
	p_snaps.append(_snap_enemy(p_e))
	p_e._tick_fade_flash(DT)                          # 0.72 强档同贴图拍
	p_snaps.append(_snap_enemy(p_e))
	p_e._apply_flash(0.3)                             # 窗中强弱切换步
	p_snaps.append(_snap_enemy(p_e))
	p_e._tick_fade_flash(DT)                          # 弱档同贴图拍
	p_snaps.append(_snap_enemy(p_e))


func _f2b_drive(p_e: Enemy, p_snaps: Array) -> void:
	p_e._flash_left = p_e.FLASH_TIME * 0.5
	p_e._apply_flash(0.44)                            # 弱闪态在身
	p_snaps.append(_snap_enemy(p_e))
	_hit_window(p_e)                                  # 弱闪态再受击（强档重写）
	p_snaps.append(_snap_enemy(p_e))


func _f2c_drive(p_e: Enemy, p_snaps: Array) -> void:
	_hit_window(p_e)
	for i in range(4):
		p_e._tick_fade_flash(DT)                      # 第 4 拍余量过零 → 摘除步
	p_snaps.append(_snap_enemy(p_e))


func _f2d_drive(p_e: Enemy, p_snaps: Array) -> void:
	p_e._fade_left = p_e.FADE_IN_TIME
	p_e.modulate.a = 0.0
	for f in range(12):
		if f % 3 == 0:
			_hit_window(p_e)
		p_e._tick_fade_flash(DT)
		p_snaps.append(_snap_enemy(p_e))


# 快照下标：0 _flash_left / 1 _flash_tex_on / 2 _flash_tex_strong / 3 _flash_tex_last（贴图序号）/
# 4 sprite.texture（贴图序号）/ 8 sprite.material / 6 sprite.modulate / 11 节点 modulate。
# 贴图规格锚定 grunt 分型（未知 id 前缀 → grunt，r237 同款口径；敌已归还借不到成员）
func _f2a_const(p_snaps: Array) -> bool:
	var strong := _tex_tok(TextureFactory.enemy_tex_flash(&"grunt", false, true))
	var weak := _tex_tok(TextureFactory.enemy_tex_flash(&"grunt", false, false))
	var s1: Array = p_snaps[1]
	var s2: Array = p_snaps[2]
	return s1[3] == strong and s1[4] == strong and s1[2] == true and s1[1] == true \
		and s2[3] == weak and s2[4] == weak and s2[3] != strong \
		and s2[2] == false and s2[1] == true


func _f2b_const(p_snaps: Array) -> bool:
	var strong := _tex_tok(TextureFactory.enemy_tex_flash(&"grunt", false, true))
	var weak := _tex_tok(TextureFactory.enemy_tex_flash(&"grunt", false, false))
	var s0: Array = p_snaps[0]
	var s1: Array = p_snaps[1]
	return s0[3] == weak and s0[2] == false and s0[1] == true \
		and s1[3] == strong and s1[2] == true and s1[1] == true


func _f2c_const(p_snaps: Array) -> bool:
	var body := _tex_tok(TextureFactory.enemy_tex(&"grunt", false))
	var s0: Array = p_snaps[0]
	return s0[1] == false and s0[3] == -1 and s0[4] == body and s0[8] == null and s0[6] == Color.WHITE


func _f2d_const(p_snaps: Array) -> bool:
	var late: Array = p_snaps[p_snaps.size() - 1]
	var root_mod: Color = late[11]
	return root_mod.a == 1.0


func _f2_case(p_label: String, p_drive: Callable, p_const_fn: Callable) -> void:
	var off: Array = _f2_run_arm(false, p_drive)
	var on: Array = _f2_run_arm(true, p_drive)
	var same: bool = off.size() == on.size()
	var first_diff := -1
	if same:
		for i in range(off.size()):
			if not (var_to_bytes(off[i]) == var_to_bytes(on[i])):
				first_diff = i
				same = false
				break
	var const_ok: bool = bool((p_const_fn as Callable).call(off)) \
		and bool((p_const_fn as Callable).call(on))
	_check(same, "%s 两臂快照 var_to_bytes 全等（%d 拍）" % [p_label, off.size()],
		"" if same else "首异拍=%d" % first_diff)
	_check(const_ok, "%s 目标态等于预期常量（两臂）" % p_label,
		"" if const_ok else "需核对常量推断")


func _f2_boundaries() -> void:
	print("── F2 四边界两臂：窗中强弱切换 / 弱闪态再受击 / 窗末摘除 / 淡出与闪白交织 ──")
	_f2_case("F2a 窗中强弱切换", Callable(self, "_f2a_drive"), Callable(self, "_f2a_const"))
	_f2_case("F2b 弱闪态再受击", Callable(self, "_f2b_drive"), Callable(self, "_f2b_const"))
	_f2_case("F2c 窗末摘除", Callable(self, "_f2c_drive"), Callable(self, "_f2c_const"))
	_f2_case("F2d 淡出与闪白交织", Callable(self, "_f2d_drive"), Callable(self, "_f2d_const"))


# ══ F3 台架计数契约（B-1）═════════════════════════════════════════════════════

func _f3_arm(p_skip: bool) -> int:
	var src: GDScript = load(ENEMY_SRC)
	src.set("flash_same_tex_skip", p_skip)
	_flash_tex_path_on()
	GameConst._uid_counter = 20000
	seed(40103)
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_save := epool._capacity
	epool._capacity = 260
	var foes: Array = []
	for i in range(8):
		foes.append(_spawn_enemy(StringName("F3e%d" % i),
			Vector2(60.0 + float(i) * 70.0, 300.0)))
	var mark := TexBucketHost.place_skip_count
	TexBucketHost.shortcircuit_place = true
	for f in range(40):
		if f % 3 == 0:
			for k in range(3):
				var he := foes[(f + k * 3) % 8] as Enemy
				he._flash_left = he.FLASH_TIME
				he._apply_flash(1.0)
		for e in foes:
			(e as Enemy)._tick_fade_flash(DT)
	var delta := TexBucketHost.place_skip_count - mark
	TexBucketHost.shortcircuit_place = false
	_release_all_enemies()
	epool._capacity = cap_save
	Enemy.fullload_override = -1
	src.set("flash_same_tex_skip", true)
	return delta


func _f3_place_contract() -> void:
	print("── F3 台架计数契约：shortcircuit_place=true 两臂 place_skip_count 增量相等 ──")
	var a := _f3_arm(false)
	var b := _f3_arm(true)
	_check(TexBucketHost.shortcircuit_place == false, "F3 收尾：shortcircuit_place 复位 false")
	_check(a > 0 and a == b, "F3 shortcircuit_place=true 两臂 place_skip_count 增量相等且非空",
		"关=%d 开=%d" % [a, b])


# ══ M1 空池两臂（B-5）═════════════════════════════════════════════════════════

func _m1_snap(p_st: ModifierStack) -> Array:
	return [p_st.add_pool_sum.keys(), p_st.add_pool_sum.values(), p_st.flat_clamped,
		p_st.mult_pools.keys(), p_st.mult_pools.values(), p_st.resolved_mults.duplicate(true),
		p_st.product_clamped, p_st.local_product,
		p_st.audit.truncated_mults.duplicate(), p_st.audit.compressed, p_st.audit.pool_count,
		p_st.audit.mult_product, p_st.audit.clamped_flat, p_st.audit.dedup_defense.duplicate(true),
		p_st._tp_ids.duplicate(true), p_st._tp_caps.duplicate(true), p_st._tp_prio.duplicate(true),
		p_st._tp_uids.duplicate(true), p_st._tp_vals.duplicate(true), p_st._tp_n,
		p_st._rows_m.duplicate(true), p_st._rows_p.duplicate(true), p_st._rows_id.duplicate(true),
		p_st._order.duplicate(true), p_st._ta_ids.duplicate(true), p_st._ta_sums.duplicate(true)]


func _m1_add_entries(p_rng: RandomNumberGenerator) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(p_rng.randi_range(1, 6)):
		out.append({"pool_id": [&"p_a", &"p_b", &"p_c"][p_rng.randi_range(0, 2)],
			"layer": p_rng.randi_range(1, 4), "contrib": p_rng.randf_range(-0.2, 0.3),
			"decay_delta": [0.0, 0.7][p_rng.randi_range(0, 1)],
			"is_curse": p_rng.randf() < 0.1})
	return out


func _m1_mult_entries(p_rng: RandomNumberGenerator) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(p_rng.randi_range(1, 10)):
		out.append({"pool_id": [&"m_a", &"m_b", &"m_c", &"m_d"][p_rng.randi_range(0, 3)],
			"source_uid": p_rng.randi_range(0, 3), "contrib": p_rng.randf_range(0.05, 0.5),
			"cap_pool": [0.0, 0.5, 2.0][p_rng.randi_range(0, 2)],
			"priority": p_rng.randi_range(0, 2)})
	return out


func _m1_local_entries(p_rng: RandomNumberGenerator) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for i in range(p_rng.randi_range(1, 4)):
		out.append({"local_id": [&"l_a", &"l_b"][p_rng.randi_range(0, 1)],
			"contrib": p_rng.randf_range(0.0, 0.4),
			"cap_local": [0.0, 0.5][p_rng.randi_range(0, 1)]})
	return out


func _m1_arm(p_fast: bool, p_typed: bool) -> Array:
	var src: GDScript = load(MS_SRC)
	src.set("empty_pool_fast", p_fast)
	src.set("AGG_TYPED", p_typed)
	var rng := RandomNumberGenerator.new()
	rng.seed = 40201
	var empty_adds: Array[Dictionary] = []
	var empty_mults: Array[Dictionary] = []
	var empty_locals: Array[Dictionary] = []
	var caps := {}
	var out: Array = []
	for c in range(300):
		var st := ModifierStack.new()
		st.audit = DamageAudit.new()
		var cap_prod: float = [0.9, 1.0, 2.5, 100.0][rng.randi_range(0, 3)]
		var cap_n: int = [0, 0, 3, 7][rng.randi_range(0, 3)]
		st.aggregate_add(empty_adds, caps)
		st.apply_flat(rng.randf_range(0.0, 0.5), 100.0, 0.5)
		st.aggregate_mults(empty_mults, cap_n, cap_prod)
		st.aggregate_local(empty_locals)
		out.append(_m1_snap(st))
	# 连续两次空池调用：truncated_mults 不是同一对象（内容相等）
	var st2 := ModifierStack.new()
	st2.audit = DamageAudit.new()
	st2.aggregate_mults(empty_mults, 3, 1.0e9)
	var t1: Array = st2.audit.truncated_mults
	st2.aggregate_mults(empty_mults, 3, 1.0e9)
	var t2: Array = st2.audit.truncated_mults
	out.append([is_same(t1, t2), t1 == t2])
	# 尾随污染：非空 → 空 → 非空 三连逐段快照
	var st3 := ModifierStack.new()
	st3.audit = DamageAudit.new()
	st3.aggregate_add(_m1_add_entries(rng), caps)
	st3.aggregate_mults(_m1_mult_entries(rng), 4, 2.0)
	st3.aggregate_local(_m1_local_entries(rng))
	out.append(_m1_snap(st3))
	st3.aggregate_add(empty_adds, caps)
	st3.aggregate_mults(empty_mults, 0, 0.9)
	st3.aggregate_local(empty_locals)
	out.append(_m1_snap(st3))
	st3.aggregate_add(_m1_add_entries(rng), caps)
	st3.aggregate_mults(_m1_mult_entries(rng), 4, 2.0)
	st3.aggregate_local(_m1_local_entries(rng))
	out.append(_m1_snap(st3))
	# 半空池：仅 add / 仅 local / 仅 flat
	var st4 := ModifierStack.new()
	st4.audit = DamageAudit.new()
	st4.aggregate_add(_m1_add_entries(rng), caps)
	st4.apply_flat(0.0, 100.0, 0.5)
	st4.aggregate_mults(empty_mults, 3, 2.0)
	st4.aggregate_local(empty_locals)
	out.append(_m1_snap(st4))
	var st5 := ModifierStack.new()
	st5.audit = DamageAudit.new()
	st5.aggregate_add(empty_adds, caps)
	st5.aggregate_mults(empty_mults, 3, 2.0)
	st5.aggregate_local(_m1_local_entries(rng))
	out.append(_m1_snap(st5))
	var st6 := ModifierStack.new()
	st6.audit = DamageAudit.new()
	st6.apply_flat(rng.randf_range(0.1, 0.5), 100.0, 0.5)
	st6.aggregate_add(empty_adds, caps)
	st6.aggregate_mults(empty_mults, 3, 2.0)
	st6.aggregate_local(empty_locals)
	out.append(_m1_snap(st6))
	src.set("empty_pool_fast", true)
	src.set("AGG_TYPED", false)
	return out


func _m1_empty_pool() -> void:
	print("── M1 空池两臂：300 例 × AGG_TYPED 两取值 + 半空池三形 + 尾随污染三连 ──")
	for typed in [false, true]:
		var off: Array = _m1_arm(false, typed)
		var on: Array = _m1_arm(true, typed)
		var where := _diff_where(off, on, "")
		_check(where == "", "M1 AGG_TYPED=%s 两臂逐位一致（六成员/audit 四字段/typed 工作数组 + truncated_mults 身份 + 尾随污染三连 + 半空池三形）"
			% str(typed), where)
		var flag_off: Array = off[300]
		var flag_on: Array = on[300]
		_check(flag_off[0] == false and flag_on[0] == false and flag_off[1] == true and flag_on[1] == true,
			"M1 AGG_TYPED=%s 连续两次空池调用 truncated_mults 非同一对象且内容相等（两臂）" % str(typed),
			"关臂同对象=%s 开臂同对象=%s" % [str(flag_off[0]), str(flag_on[0])])


# ══ E1 空闲宿主两臂（C-2）═════════════════════════════════════════════════════

class StubPipeline extends RefCounted:
	var dot_ledger: Array = []
	var rxn_ledger: Array = []

	func resolve(p_ctx: DamageContext) -> DamageResult:
		dot_ledger.append([p_ctx.source_uid, p_ctx.target_uid, p_ctx.base_atk,
			p_ctx.element, p_ctx.hit_flags])
		var r := DamageResult.new()
		r.source_uid = p_ctx.source_uid
		r.target_uid = p_ctx.target_uid
		r.final_value = p_ctx.base_atk
		return r

	func resolve_reaction(p_ctx: DamageContext) -> DamageResult:
		rxn_ledger.append([p_ctx.source_uid, p_ctx.target_uid, p_ctx.base_atk, p_ctx.element])
		var r := DamageResult.new()
		r.source_uid = p_ctx.source_uid
		r.target_uid = p_ctx.target_uid
		r.final_value = p_ctx.base_atk
		return r


func _st_snap(p_st: ElementalState) -> Array:
	var out: Array = []
	for fname in ST_FIELDS:
		out.append(p_st.get(fname))
	return out


func _e1_idle_arm(p_guard: bool) -> Array:
	var src: GDScript = load(ES_SRC)
	src.set("idle_host_guard", p_guard)
	src.set("typed_host_read", true)
	GameConst._uid_counter = 20000
	seed(40301)
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_save := epool._capacity
	epool._capacity = 260
	var foes: Array = []
	for i in range(240):
		var e := _spawn_enemy(StringName("E1e%d" % i),
			Vector2(30.0 + float(i % 30) * 24.0, 150.0 + float(i / 30) * 60.0))
		_gl.elemental.register_host(e)
		foes.append(e)
	var heads: Array = []
	var tails: Array = []
	for e in foes:
		heads.append(var_to_bytes(_st_snap((e as Enemy).elemental)))
	for f in range(60):
		_gl.elemental.tick(DT)
		_gl.elemental.detect_reactions()
	for e in foes:
		tails.append(var_to_bytes(_st_snap((e as Enemy).elemental)))
	src.set("idle_host_guard", true)
	for e in foes:
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
	_release_all_enemies()
	epool._capacity = cap_save
	return [heads, tails]


func _e1_ignited_arm(p_guard: bool) -> Dictionary:
	var src: GDScript = load(ES_SRC)
	src.set("idle_host_guard", p_guard)
	src.set("typed_host_read", true)
	GameConst._uid_counter = 20000
	seed(40302)
	var foes: Array = []
	for i in range(6):
		var e := _spawn_enemy(StringName("E1i%d" % i),
			Vector2(300.0 + float(i) * 80.0, 400.0))
		_gl.elemental.register_host(e)
		foes.append(e)
	# 三例：灼烧跳伤 / 绽放到期 / 超导到期恢复（余三宿主保持空闲）
	var burn := foes[0] as Enemy
	burn.elemental.burn_timer = 3.0
	burn.elemental.burn_layers = 2
	burn.elemental.burn_snapshot_atk = 100.0
	burn.elemental.dot_tick_left = 0.0
	var bloom := foes[1] as Enemy
	bloom.elemental.bloom_active = true
	bloom.elemental.bloom_timer = 0.0
	bloom.elemental.bloom_snapshot_atk = 50.0
	var sc := foes[2] as Enemy
	sc.elemental.superconduct_active = true
	sc.elemental.superconduct_left = 0.0
	sc.elemental.superconduct_delta = -0.3
	var sc_resist: Array[float] = [0.3, 0.3, 0.3, 0.3]
	sc.resist = sc_resist
	# 台架隔离：反应结算走桩管线、扩散网格/遗物问询摘除（两臂同置，臂末复原）
	var stub := StubPipeline.new()
	var pipe_save: RefCounted = _gl.elemental.pipeline
	var grid_save: SpaceGrid = _gl.elemental.enemy_grid
	var relic_save: RelicHandler = _gl.elemental.relic_handler
	_gl.elemental.pipeline = stub
	_gl.elemental.enemy_grid = null
	_gl.elemental.relic_handler = null
	for f in range(60):
		_gl.elemental.tick(DT)
		_gl.elemental.detect_reactions()
	var dot_ledger: Array = stub.dot_ledger.duplicate(true)
	var rxn_ledger: Array = stub.rxn_ledger.duplicate(true)
	var sc_resist_after: Array = (foes[2] as Enemy).resist.duplicate()
	var burn_tail: Array = _st_snap((foes[0] as Enemy).elemental)
	var bloom_tail: Array = _st_snap((foes[1] as Enemy).elemental)
	_gl.elemental.pipeline = pipe_save
	_gl.elemental.enemy_grid = grid_save
	_gl.elemental.relic_handler = relic_save
	src.set("idle_host_guard", true)
	for e in foes:
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
	_release_all_enemies()
	return {"dot": dot_ledger, "rxn": rxn_ledger, "sc_resist": sc_resist_after,
		"burn_tail": burn_tail, "bloom_tail": bloom_tail}


func _e1_idle_hosts() -> void:
	print("── E1 空闲宿主两臂：240 宿主 × 60 拍 + 点燃三例（灼烧跳伤/绽放到期/超导恢复） ──")
	var a: Array = _e1_idle_arm(false)
	var b: Array = _e1_idle_arm(true)
	var heads_where := _diff_where(a[0], b[0], "首")
	var tails_where := _diff_where(a[1], b[1], "尾")
	var idle_stable := true
	for arm in [a, b]:
		var heads: Array = arm[0]
		var tails: Array = arm[1]
		for i in range(240):
			if not (heads[i] == tails[i]):
				idle_stable = false
				break
	_check(heads_where == "" and tails_where == "", "E1 240 空闲宿主两臂首尾全部字段 var_to_bytes 相同（240 宿主 × 60 拍）",
		"首 %s 尾 %s" % [heads_where, tails_where])
	_check(idle_stable, "E1 空闲宿主各臂内首尾一致（60 拍零状态漂移）")
	var ia: Dictionary = _e1_ignited_arm(false)
	var ib: Dictionary = _e1_ignited_arm(true)
	var dot_where := _diff_where(ia["dot"], ib["dot"], "灼烧跳伤账")
	var rxn_where := _diff_where(ia["rxn"], ib["rxn"], "反应结算账")
	var dot_arr: Array = ia["dot"]
	var dot_n: int = dot_arr.size()
	var dot_first: float = -1.0
	if dot_n > 0:
		dot_first = float((dot_arr[0] as Array)[2])
	_check(dot_n >= 2 and dot_where == "", "E1 灼烧跳伤：两臂结算账逐位相同且非空（%d 跳）" % dot_n,
		dot_where)
	_check(absf(dot_first - 30.0) < 0.001, "E1 灼烧跳伤单跳额=0.15×面板快照 100×层 2=30（保底不触发）",
		"实得 %.4f" % dot_first)
	_check((ia["rxn"] as Array).size() >= 1 and rxn_where == "", "E1 绽放到期：两臂反应结算账逐位相同且非空（%d 笔）"
		% (ia["rxn"] as Array).size(), rxn_where)
	var sc_where := _diff_where(ia["sc_resist"], ib["sc_resist"], "超导恢复")
	var sc_const_where := _diff_where(ia["sc_resist"], [0.6, 0.6, 0.6, 0.6], "恢复常量")
	_check(sc_where == "" and sc_const_where == "", "E1 超导到期恢复：两臂末态 resist 逐位相同且 =0.3+0.3（M0 账本恢复恰一次）",
		"关臂=%s" % str(ia["sc_resist"]))
	var burn_where := _diff_where(ia["burn_tail"], ib["burn_tail"], "灼烧尾态")
	var bloom_where := _diff_where(ia["bloom_tail"], ib["bloom_tail"], "绽放尾态")
	_check(burn_where == "" and bloom_where == "",
		"E1 点燃/绽放宿主两臂 ElementalState 尾态逐位相同（含 bloom_active 消费归 false）",
		"灼烧 %s 绽放 %s" % [burn_where, bloom_where])
	_check((ib["bloom_tail"] as Array)[24] == false, "E1 绽放尾态 bloom_active=false（到期消费已执行）")


# ══ MICRO 微基准（只报数不判红，方向性 _check）═════════════════════════════════

func _micro_b1() -> void:
	var src: GDScript = load(ENEMY_SRC)
	_flash_tex_path_on()
	GameConst._uid_counter = 20000
	seed(40401)
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_save := epool._capacity
	epool._capacity = 260
	var e := _spawn_enemy(&"MCb1", Vector2(300.0, 400.0))
	_hit_window(e)                                    # 预热：白变体烘焙入静态缓存
	var windows := 1500
	var best_off := INF
	var best_on := INF
	for r in range(3):
		src.set("flash_same_tex_skip", false)
		var t0 := Time.get_ticks_usec()
		for i in range(windows):
			_hit_window(e)
			for k in range(4):
				e._tick_fade_flash(DT)
		best_off = minf(best_off, (Time.get_ticks_usec() - t0) / float(windows))
		src.set("flash_same_tex_skip", true)
		t0 = Time.get_ticks_usec()
		for i in range(windows):
			_hit_window(e)
			for k in range(4):
				e._tick_fade_flash(DT)
		best_on = minf(best_on, (Time.get_ticks_usec() - t0) / float(windows))
	_release_all_enemies()
	epool._capacity = cap_save
	Enemy.fullload_override = -1
	src.set("flash_same_tex_skip", true)
	print("MICRO b1 单敌一个受击窗 关=%.2fµs 开=%.2fµs 省=%.2fµs（门槛：省 ≥ 6µs/窗）"
		% [best_off, best_on, best_off - best_on])
	_check(best_on <= best_off + maxf(2.0, best_off * 0.2),
		"MICRO b1 方向性：开臂 ≤ 关臂 + 噪声余量（保留与否看门槛数）",
		"关=%.2f 开=%.2f" % [best_off, best_on])


func _micro_b5() -> void:
	var src: GDScript = load(MS_SRC)
	var empty_adds: Array[Dictionary] = []
	var empty_mults: Array[Dictionary] = []
	var empty_locals: Array[Dictionary] = []
	var caps := {}
	var iters := 20000
	var best := {}
	for fast in [false, true]:
		src.set("empty_pool_fast", fast)
		var pair: Array = [INF, INF, INF]
		for r in range(3):
			var st := ModifierStack.new()
			st.aggregate_add(empty_adds, caps)
			st.aggregate_mults(empty_mults, 3, 1.0)
			st.aggregate_local(empty_locals)
			var t0 := Time.get_ticks_usec()
			for i in range(iters):
				st.aggregate_add(empty_adds, caps)
			pair[0] = minf(float(pair[0]), (Time.get_ticks_usec() - t0) / float(iters))
			t0 = Time.get_ticks_usec()
			for i in range(iters):
				st.aggregate_mults(empty_mults, 3, 1.0)
			pair[1] = minf(float(pair[1]), (Time.get_ticks_usec() - t0) / float(iters))
			t0 = Time.get_ticks_usec()
			for i in range(iters):
				st.aggregate_local(empty_locals)
			pair[2] = minf(float(pair[2]), (Time.get_ticks_usec() - t0) / float(iters))
		best[fast] = pair
	src.set("empty_pool_fast", true)
	var off: Array = best[false]
	var on: Array = best[true]
	var off_total := float(off[0]) + float(off[1]) + float(off[2])
	var on_total := float(on[0]) + float(on[1]) + float(on[2])
	print("MICRO b5 三聚合函数空输入 关=%.3f/%.3f/%.3fµs（add/mults/local 合计 %.3f） 开=%.3f/%.3f/%.3fµs（合计 %.3f）（门槛：空池单次 ≥ 2µs 才保留）"
		% [off[0], off[1], off[2], off_total, on[0], on[1], on[2], on_total])
	_check(on_total <= off_total + maxf(1.0, off_total * 0.2),
		"MICRO b5 方向性：开臂合计 ≤ 关臂合计 + 噪声余量（保留与否看门槛数）",
		"关=%.3f 开=%.3f" % [off_total, on_total])


func _micro_c2() -> void:
	var src: GDScript = load(ES_SRC)
	GameConst._uid_counter = 20000
	seed(40402)
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var cap_save := epool._capacity
	epool._capacity = 260
	var foes: Array = []
	for i in range(240):
		var e := _spawn_enemy(StringName("MCc2_%d" % i),
			Vector2(30.0 + float(i % 30) * 24.0, 150.0 + float(i / 30) * 60.0))
		_gl.elemental.register_host(e)
		foes.append(e)
	var beats := 200
	var best := {}
	for guard in [false, true]:
		src.set("idle_host_guard", guard)
		var best_us := INF
		for r in range(3):
			var t0 := Time.get_ticks_usec()
			for f in range(beats):
				_gl.elemental.tick(DT)
				_gl.elemental.detect_reactions()
			best_us = minf(best_us, (Time.get_ticks_usec() - t0) / float(beats))
		best[guard] = best_us
	src.set("idle_host_guard", true)
	for e in foes:
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
	_release_all_enemies()
	epool._capacity = cap_save
	var off := float(best[false])
	var on := float(best[true])
	print("MICRO c2 240 空闲宿主 tick+detect_reactions 关=%.1fµs/步 开=%.1fµs/步 省=%.1fµs（门槛：省 ≥ 30µs/步）"
		% [off, on, off - on])
	_check(on <= off + maxf(5.0, off * 0.2),
		"MICRO c2 方向性：开臂 ≤ 关臂 + 噪声余量（保留与否看门槛数）",
		"关=%.1f 开=%.1f" % [off, on])


func _micro() -> void:
	print("── MICRO 微基准：每项两臂都量，只报数与方向性（保留门槛由主 Agent 看数定） ──")
	_micro_b1()
	_micro_b5()
	_micro_c2()
