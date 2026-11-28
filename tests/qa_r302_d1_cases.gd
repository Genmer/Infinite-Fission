# tests/qa_r302_d1_cases.gd（R302 M2-D1 用例体——入口运行时加载）
# 方法论 = qa_r301_simtrim B-T2 夹具先例：main.tscn 落地 → 全树冻结引擎回调 → 直调
# _gl._physics_process 固定步驱动；固定种子逐臂跑，表现状态轨迹 var_to_bytes md5
# 对改前参考（参考 md5 在敌人段代码改动前取数回填）。改前实现按 2026-11-28 源码抄录
# 进本文件作参考基线（_d1_lazy_ref / _contact_ref / _gauge_expected）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const TRJ_STEPS := 300
const TRJ_N := 20
# 改前参考 md5（payload = [rows, runs]，四臂：boost 0/1 × visual_stride_override 0/2）
# 2026-11-28 取自未改敌人段代码的主树（tools/_r301/r4/r5_fixed_d1_2/qa_r302_d1.log）
const REF_TRJ_B0_S0 := "3c1ab59ef4de6644c9831ce34c859472"
const REF_TRJ_B0_S2 := "891037e739990fe5e410d1d6d55c50a5"
const REF_TRJ_B1_S0 := "cf67bc16763ca73bdca8413c1d008fb4"
const REF_TRJ_B1_S2 := "a166140a466b472c72537ac8b23f7ba8"

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _seg_marks: Array = []


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	await _boot()
	_seg("D1-① 轨迹", N_TRJ, _d1_traj)
	_seg("D1-② 惰性判据", N_LAZY, _d1_lazy)
	_seg("D1-③ 接触圈", N_CONTACT, _d1_contact)
	_seg("D1-④ 元素衰减", N_ELEM, _d1_elem)
	await _cleanup()
	for m in _seg_marks:
		_check(int(m[2]) == int(m[1]), "%s 段断言数对账（应 %d 实 %d）" % [m[0], m[1], m[2]])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  失败项 | " + f)


const N_TRJ := 8
const N_LAZY := 2
const N_CONTACT := 2
const N_ELEM := 3


func _seg(p_name: String, p_expect: int, p_fn: Callable) -> void:
	var before := _pass + _fail
	(p_fn as Callable).call()
	_seg_marks.append([p_name, p_expect, _pass + _fail - before])


func _check(p_ok: bool, p_name: String, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | " + p_name)
	else:
		_fail += 1
		_failures.append(p_name + ("" if p_detail == "" else " | " + p_detail))
		print("FAIL | " + p_name + ("" if p_detail == "" else " | " + p_detail))


func fail_count() -> int:
	return _fail


func _md5(p_bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(p_bytes)
	return ctx.finish().hex_encode()


func _vflag(p_node: Node2D) -> int:
	if p_node == null:
		return -1
	return 1 if p_node.visible else 0


func _vflags(p_arr: Array) -> Array:
	var out: Array = []
	for sp in p_arr:
		var n := sp as Node2D
		out.append(1 if (n != null and n.visible) else 0)
	return out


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


func _arm_facade_on(p_on: bool) -> void:
	FissionSim.NATIVE_SIM = p_on
	ProjSimFacade.instance = ProjSimFacade.new()
	EnemySimFacade.instance = EnemySimFacade.new()
	DamageSimFacade.instance = null


func _cleanup() -> void:
	if _gl == null:
		return
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	FissionSim.NATIVE_SIM = false
	ProjSimFacade.instance = null
	EnemySimFacade.instance = EnemySimFacade.new()
	DamageSimFacade.instance = null
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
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


# ══ D1-①⑤ 表现状态轨迹对拍（B-T2 夹具改） ════════════════════════════════════

func _trj_arm(p_boost: bool, p_stride: int) -> Dictionary:
	var stride_prev: int = Enemy.visual_stride_override
	var merge_prev: bool = Enemy.visual_write_merge
	var beat_prev: int = Enemy.vis_beat_frame
	var stride_fs_prev: int = Enemy._stride_fs
	var boost_prev: int = PerfGovernor.boost_override
	Enemy.visual_stride_override = p_stride
	Enemy.visual_write_merge = true
	Enemy.vis_beat_frame = -1
	Enemy._stride_fs = -1
	PerfGovernor.boost_override = 1 if p_boost else 0
	_arm_facade_on(true)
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
	_gl.player.invuln_left = 0.0
	seed(30201)
	var foes: Array[Node2D] = []
	var ids: Array[StringName] = [&"E1a", &"E2d", &"E7s", &"E3b", &"E1b"]
	for i in range(TRJ_N):
		var beh: int = GameConst.EnemyBehavior.RANGED if ids[i % 5] == &"E7s" else -1
		var tg: int = GameConst.TAG_ELITE if (i % 5 == 4 and i >= 15) else 0
		var pos := Vector2(60.0 + float(i % 10) * 64.0, 200.0 + float(i / 10) * 90.0)
		if i == 16:
			pos = Vector2(900.0, 300.0)          # 屏外四敌：保帧臂走 _is_vis_cullable 裁剪早退
		elif i == 17:
			pos = Vector2(1000.0, 1100.0)
		elif i == 18:
			pos = Vector2(200.0, 1500.0)
		elif i == 19:
			pos = Vector2(-200.0, 800.0)
		var e := _spawn_enemy(ids[i % 5], 6.0 + float(i % 6) * 3.0, 5000.0, pos, beh, tg)
		_gl.elemental.register_host(e)
		if i % 4 == 0:
			e._fade_left = e.FADE_IN_TIME        # 四分之一敌走入场渐显窗
			e.modulate.a = 0.0
		foes.append(e)
	var start: Array = []
	for e2 in foes:
		start.append(int((e2 as Enemy)._vis_n))
	var j50 := 3 if (50 + (foes[3] as Enemy).uid) % 2 == 1 else 4
	var j120 := 5 if (120 + (foes[5] as Enemy).uid) % 2 == 1 else 6
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	_gl.state = GameConst.GameStatus.PLAYING
	var rows: Array = []
	var runs: Array = []
	for f in range(TRJ_STEPS):
		GameConfig.frame_stamp += 1
		Enemy.vis_beat_frame = f
		if f % 7 == 3:
			var he := foes[(f / 7) % TRJ_N] as Enemy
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
		for e3 in foes:
			var en := e3 as Enemy
			snap.append([en.global_position, en._anim_t, en._vis_n, en._vis_accum,
				en._sprite.self_modulate, en._sprite.modulate, en.modulate,
				en._sfx_sig, en._sfx_write_left, en._sfx_accum,
				en._sprite.scale, en._sprite.rotation, en._sprite.position, en._sprite.transform,
				_vflag(en._crown), _vflag(en._shadow),
				_vflags(en._sparkles), _vflags(en._satellites),
				_vflag(en._burn_ember), _vflags(en._frost_shards), _vflag(en._frost_ring),
				_vflags(en._shock_arcs), _vflag(en._shock_bolt), _vflag(en._shock_impact),
				_vflags(en._super_mist), en._fullload_decor_hidden])
			rrow.append(en._vis_n)
		rows.append(snap)
		runs.append(rrow)
	_gl.state = GameConst.GameStatus.MENU
	for e4 in foes:
		if is_instance_valid(e4):
			_gl.elemental.unregister_host(e4)
	_release_all_projectiles()
	_release_all_shards()
	_release_all_enemies()
	epool._capacity = cap_prev
	GameLoop.grid_hit_override = -1
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	Enemy.visual_stride_override = stride_prev
	Enemy.visual_write_merge = merge_prev
	Enemy.vis_beat_frame = beat_prev
	Enemy._stride_fs = stride_fs_prev
	PerfGovernor.boost_override = boost_prev
	return {"rows": rows, "runs": runs, "start": start}


func _d1_traj() -> void:
	print("── D1-① 表现状态轨迹对拍：20 敌 × %d 步，保帧 0/1 × 步距 0/2 ──" % TRJ_STEPS)
	var a: Dictionary = _trj_arm(false, 0)
	var b: Dictionary = _trj_arm(false, 2)
	var c: Dictionary = _trj_arm(true, 0)
	var d: Dictionary = _trj_arm(true, 2)
	var md := {}
	md["boost=0_stride=0"] = _md5(var_to_bytes([a["rows"], a["runs"]]))
	md["boost=0_stride=2"] = _md5(var_to_bytes([b["rows"], b["runs"]]))
	md["boost=1_stride=0"] = _md5(var_to_bytes([c["rows"], c["runs"]]))
	md["boost=1_stride=2"] = _md5(var_to_bytes([d["rows"], d["runs"]]))
	for k in md:
		print("轨迹MD5 | %s | %s" % [k, md[k]])
	_check((a["rows"] as Array).size() == TRJ_STEPS
		and ((a["rows"] as Array)[0] as Array).size() == TRJ_N,
		"D1-① 轨迹快照非空（%d 步 × %d 敌 × 26 字段）" % [TRJ_STEPS, TRJ_N])
	_check(REF_TRJ_B0_S0 != "" and md["boost=0_stride=0"] == REF_TRJ_B0_S0,
		"D1-① boost=0 stride=0 轨迹与改前参考逐位一致",
		"md5 %s ≠ 参考 %s" % [md["boost=0_stride=0"], REF_TRJ_B0_S0])
	_check(REF_TRJ_B0_S2 != "" and md["boost=0_stride=2"] == REF_TRJ_B0_S2,
		"D1-① boost=0 stride=2 轨迹与改前参考逐位一致",
		"md5 %s ≠ 参考 %s" % [md["boost=0_stride=2"], REF_TRJ_B0_S2])
	_check(REF_TRJ_B1_S0 != "" and md["boost=1_stride=0"] == REF_TRJ_B1_S0,
		"D1-① boost=1 stride=0 轨迹与改前参考逐位一致",
		"md5 %s ≠ 参考 %s" % [md["boost=1_stride=0"], REF_TRJ_B1_S0])
	_check(REF_TRJ_B1_S2 != "" and md["boost=1_stride=2"] == REF_TRJ_B1_S2,
		"D1-① boost=1 stride=2 轨迹与改前参考逐位一致",
		"md5 %s ≠ 参考 %s" % [md["boost=1_stride=2"], REF_TRJ_B1_S2])
	# ⑤：步距 1 全走内联支——_vis_n 每步 +1、_vis_accum 恒 0
	var runs_a: Array = a["runs"]
	var rows_a: Array = a["rows"]
	var inline_n := true
	for f in range(1, TRJ_STEPS):
		for i in range(TRJ_N):
			if int(runs_a[f][i]) != int(runs_a[f - 1][i]) + 1:
				inline_n = false
	_check(inline_n and int(runs_a[0][0]) > int((a["start"] as Array)[0]),
		"D1-⑤ 步距 1（内联支）：每敌 _vis_n 每步恰 +1")
	var accum_zero := true
	for f2 in range(TRJ_STEPS):
		for i2 in range(TRJ_N):
			if float((rows_a[f2][i2] as Array)[3]) != 0.0:
				accum_zero = false
	_check(accum_zero, "D1-⑤ 步距 1（内联支）：_vis_accum 每步末恒 0")
	var runs_b: Array = b["runs"]
	var start_a: Array = a["start"]
	var start_b: Array = b["start"]
	var total_a := 0
	var total_b := 0
	for i3 in range(TRJ_N):
		total_a += int(runs_a[TRJ_STEPS - 1][i3]) - int(start_a[i3])
		total_b += int(runs_b[TRJ_STEPS - 1][i3]) - int(start_b[i3])
	var ratio := float(total_b) / float(maxi(total_a, 1))
	_check(ratio <= 0.62 and ratio >= 0.45 and total_a == TRJ_N * TRJ_STEPS,
		"D1-⑤ 步距 2 仍走 _tick_presentation（_tick_visual 次数 = 步距 1 的 %.0f%%）" % [ratio * 100.0])


# ══ D1-② _sfx_lazy_pending 等价 ═════════════════════════════════════════════

func _d1_lazy_ref(p_en: Enemy, p_b: bool, p_c: bool, p_f: bool, p_s: bool, p_sc: bool) -> bool:
	# 改前实现原样抄录（enemy.gd _sfx_lazy_pending，2026-11-28 版）
	if p_b and p_en._burn_ember == null:
		return true
	var q := Enemy._state_fx_q()
	if (p_c or p_f) and Enemy.FROST_SHARD_BUDGET[q] > 0 and p_en._frost_shards.is_empty():
		return true
	if p_f and q >= Enemy.FROST_RING_MIN_Q and p_en._frost_ring == null:
		return true
	if p_s and Enemy.SHOCK_ARC_BUDGET[q] > 0 and p_en._shock_arcs.is_empty():
		return true
	if p_s and q > 0 and (p_en._shock_bolt == null
			or (p_en._shock_bolt_cd <= 0.0 and not p_en._shock_bolt.visible)):
		return true
	if p_sc and Enemy.SUPER_MIST_BUDGET[q] > 0 and p_en._super_mist.is_empty():
		return true
	return false


func _d1_lazy() -> void:
	print("── D1-② _sfx_lazy_pending 等价：五标志 32 组合 × 挂件三态 ──")
	Enemy.fullload_override = 0            # 钉满载关：_state_fx_q 与锁存/is_mobile 解耦
	var en := _spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 900.0))
	var ember := Sprite2D.new()
	var shard := Sprite2D.new()
	var ring := Sprite2D.new()
	var arc := Line2D.new()
	var bolt := Line2D.new()
	var mist := Sprite2D.new()
	var mismatch := 0
	var ref_true := 0
	var new_true := 0
	for cfg in range(3):                   # 0 全缺件 / 1 全齐件 / 2 落雷到期待击
		en._burn_ember = null if cfg == 0 else ember
		en._frost_shards.clear()
		if cfg != 0:
			en._frost_shards.append(shard)
		en._frost_ring = null if cfg == 0 else ring
		en._shock_arcs.clear()
		if cfg != 0:
			en._shock_arcs.append(arc)
		en._shock_bolt = null if cfg == 0 else bolt
		bolt.visible = true
		en._shock_bolt_cd = 1.0
		if cfg == 2:
			bolt.visible = false
			en._shock_bolt_cd = 0.0
		en._super_mist.clear()
		if cfg != 0:
			en._super_mist.append(mist)
		for v in range(32):
			var pb := (v & 1) != 0
			var pc := (v & 2) != 0
			var pf := (v & 4) != 0
			var ps := (v & 8) != 0
			var psc := (v & 16) != 0
			var ref_v := _d1_lazy_ref(en, pb, pc, pf, ps, psc)
			var new_v := en._sfx_lazy_pending(pb, pc, pf, ps, psc)
			if ref_v != new_v:
				mismatch += 1
			if ref_v:
				ref_true += 1
			if new_v:
				new_true += 1
	_check(mismatch == 0,
		"D1-② 五标志 32 组合 × 3 挂件态：改前实现（抄录）与改后返回值全等（96 对，不等 %d）" % mismatch)
	_check(new_true > 0 and ref_true == new_true,
		"D1-② 非空验证：两实现返回 true 的组合数一致（%d）且非零" % new_true)
	en._burn_ember = null
	en._frost_shards.clear()
	en._frost_ring = null
	en._shock_arcs.clear()
	en._shock_bolt = null
	en._super_mist.clear()
	ember.free()
	shard.free()
	ring.free()
	arc.free()
	bolt.free()
	mist.free()
	en.dead = true
	(_gl.pools[&"enemy"] as EnemyPool).release(en)
	_gl.spawner.active.erase(en)
	Enemy.fullload_override = -1


# ══ D1-③ _consume_row 信号臂重排 ════════════════════════════════════════════

func _contact_ref(p_en: Enemy, p_player: Node2D) -> void:
	# 改前实现原样抄录（enemy_sim_facade.gd _consume_row 信号臂，2026-11-28 版）
	var sanctuary := false
	if p_player != null and p_player is Player \
			and p_en.behavior == GameConst.EnemyBehavior.CHASE \
			and not p_en.is_boss() and (p_en.tags & GameConst.TAG_ELITE) == 0:
		var sanctuary_r: float = (p_player as Player).melee_sanctuary_r * 0.6
		if sanctuary_r > 0.0:
			sanctuary = p_en.global_position.distance_squared_to(p_player.global_position) \
				<= sanctuary_r * sanctuary_r
	if p_en._hit_area != null and p_en._contact_player != null \
			and is_instance_valid(p_en._contact_player):
		if sanctuary:
			DebugStats.count(&"melee_enemy_suppressed")
		else:
			p_en._contact_player.take_contact_damage(p_en.contact_dmg * p_en._affix_dmg_mult)


func _d1_contact() -> void:
	print("── D1-③ _consume_row 信号臂重排：豁免圈内外 × 追击/远程/精英/Boss/无旗 ──")
	var facade := EnemySimFacade.new()
	facade._bridge_on = true
	var cr_prev: bool = Enemy.CONTACT_RADIAL
	Enemy.CONTACT_RADIAL = false
	var pl := _gl.player as Player
	var sanc_prev: float = pl.melee_sanctuary_r
	var hp_prev: float = pl.hp
	pl.melee_sanctuary_r = 100.0             # 豁免圈半径 100×0.6 = 60
	pl.hp = 100000.0
	# 场面：0 圈内追击 / 1 圈外追击 / 2 圈内精英 / 3 圈内Boss / 4 圈内远程 /
	#       5 无接触旗（全缺）/ 6 只缺接触玩家 / 7 圈边界 d=60 / 8 玩家空参
	var foes: Array[Enemy] = []
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0)))
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 920.0)))
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0), -1, GameConst.TAG_ELITE))
	var boss := _spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0))
	boss.tags |= GameConst.TAG_BOSS
	foes.append(boss)
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0),
		GameConst.EnemyBehavior.RANGED))
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0)))
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0)))
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 940.0)))
	foes.append(_spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(360.0, 950.0)))
	for i in range(foes.size()):
		foes[i].sim_slot = 0
		foes[i].sim_row = -1
		foes[i]._hit_area = null
		foes[i]._contact_player = null
	for i2 in [0, 1, 2, 3, 4, 6, 7, 8]:
		foes[i2]._hit_area = Area2D.new()
	for i3 in [0, 1, 2, 3, 4, 7, 8]:
		foes[i3]._contact_player = pl    # 6 号只挂接触区不挂接触玩家（旗不满足的另一形态）
	var ref_sup := PackedInt32Array()
	var ref_hit := PackedInt32Array()
	for i3 in range(foes.size()):
		var sup0: int = DebugStats.get_counter(&"melee_enemy_suppressed")
		var hp0: float = pl.hp
		pl.invuln_left = 0.0
		var pnull: Node2D = pl if i3 != 8 else null
		_contact_ref(foes[i3], pnull)
		ref_sup.append(DebugStats.get_counter(&"melee_enemy_suppressed") - sup0)
		ref_hit.append(1 if pl.hp < hp0 else 0)
	var real_sup := PackedInt32Array()
	var real_hit := PackedInt32Array()
	for i4 in range(foes.size()):
		var sup1: int = DebugStats.get_counter(&"melee_enemy_suppressed")
		var hp1: float = pl.hp
		pl.invuln_left = 0.0
		var pnull2: Node2D = pl if i4 != 8 else null
		facade._consume_row(foes[i4], pnull2)
		real_sup.append(DebugStats.get_counter(&"melee_enemy_suppressed") - sup1)
		real_hit.append(1 if pl.hp < hp1 else 0)
	_check(ref_sup == real_sup and ref_hit == real_hit,
		"D1-③ 逐敌压制/接触伤分类与改前实现（抄录）一致（%d 敌）" % foes.size())
	var total_sup := 0
	var total_hit := 0
	for i5 in range(ref_sup.size()):
		total_sup += int(ref_sup[i5])
		total_hit += int(ref_hit[i5])
	_check(total_sup == 2 and total_hit == 5,
		"D1-③ 场面按口径命中（压制 2 / 接触伤 5，实测 %d / %d）" % [total_sup, total_hit])
	for e in foes:
		if e._hit_area != null:
			e._hit_area.free()
		e._hit_area = null
		e._contact_player = null
	_release_all_enemies()
	Enemy.CONTACT_RADIAL = cr_prev
	pl.melee_sanctuary_r = sanc_prev
	pl.hp = hp_prev
	pl.invuln_left = 0.0


# ══ D1-④ 元素衰减因子逐宿主乘 ═══════════════════════════════════════════════

func _tick_has_facs_param(p_st: ElementalState) -> bool:
	# 改后 tick 才有第三形参（facs）——改前源码取参考值时跳过 facs 路径，编译期不钉形参个数
	for m in p_st.get_method_list():
		if String(m.get("name", "")) == "tick":
			return (m.get("args", []) as Array).size() >= 3
	return false


func _facs_ref(p_dt: float, p_lambdas: Array[float]) -> PackedFloat64Array:
	# 改后 ElementalSystem.tick 每步一次的因子算式（照方案抄录）
	var facs := PackedFloat64Array()
	facs.resize(7)
	for i in range(7):
		var lam: float = p_lambdas[i] if i < p_lambdas.size() else 0.35
		facs[i] = maxf(1.0 - lam * p_dt, 0.0)
	return facs


func _gauge_expected(p_dt: float, p_g: Array[float], p_lambdas: Array[float]) -> Array[float]:
	# 改前 ElementalState.tick 槽衰减算式（抄录，2026-11-28 版）
	var exp_g: Array[float] = p_g.duplicate()
	for i in range(1, exp_g.size()):
		var lambda := 0.35
		if i - 1 < p_lambdas.size():
			lambda = p_lambdas[i - 1]
		exp_g[i] = p_g[i] * maxf(1.0 - lambda * p_dt, 0.0)
	return exp_g


func _d1_elem() -> void:
	print("── D1-④ 元素衰减：λ 组 × dt 组 × 初值组，8 槽逐位对改前算式 ──")
	var lambda_raw: Array = [
		[0.35, 0.30, 0.40, 0.35, 0.50, 0.25, 0.30],
		[0.35, 0.30, 0.40],
		[],
	]
	var dts: Array = [DT, 0.0, 0.5, 1.0]
	var gauge_raw: Array = [
		[0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
		[0.0, 100.0, 200.0, 50.0, 100.0, 100.0, 100.0, 100.0],
		[0.0, 0.5, 25.0, 199.75, 0.00000001, 123.456, 7.0, 0.125],
	]
	var bad := 0
	var combos := 0
	var decayed := false
	var facs_probe := ElementalState.new()
	var facs_path := _tick_has_facs_param(facs_probe)
	for L0 in lambda_raw:
		var L: Array[float] = []
		for v in (L0 as Array):
			L.append(float(v))
		for dt0 in dts:
			var dt := float(dt0)
			for G0 in gauge_raw:
				var G: Array[float] = []
				for v2 in (G0 as Array):
					G.append(float(v2))
				var exp_g := _gauge_expected(dt, G, L)
				var facs := _facs_ref(dt, L)
				var st := ElementalState.new()
				st.gauges = G.duplicate()
				if facs_path:
					st.call("tick", dt, L, facs)   # 改后签名：facs 路径（运行时调用免编译期钉形参）
				var st2 := ElementalState.new()
				st2.gauges = G.duplicate()
				st2.tick(dt, L)                  # 无 facs：直调方旧签名兼容路径
				for i in range(8):
					combos += 1
					var exp_ok := st2.gauges[i] == exp_g[i]
					if facs_path:
						exp_ok = exp_ok and st.gauges[i] == exp_g[i]
					if not exp_ok:
						bad += 1
				if exp_g[1] != G[1]:
					decayed = true
	_check(bad == 0 and combos > 0,
		"D1-④ %d 组配置（facs 路径 %s）：参与路径 8 槽逐位等于改前算式（不等 %d）"
			% [combos, "开" if facs_path else "关（改前源码）", bad])
	_check(decayed, "D1-④ 非空验证：至少一组配置槽值实际衰减")
	# 系统侧端到端：真实 ElementalSystem.tick（每步一次因子 → 逐宿主按槽乘）
	var lam_bal: Array[float] = []
	if GameConfig.balance != null:
		for v3 in (GameConfig.balance.element_decay_lambda as Array):
			lam_bal.append(float(v3))
	var init_raw: Array = [0.0, 80.0, 40.0, 15.0, 7.5, 99.0, 123.0, 0.25]
	var hosts: Array[Enemy] = []
	var inits: Array = []
	for k in range(3):
		var e := _spawn_enemy(&"E1a", 10.0, 5000.0, Vector2(200.0 + 50.0 * float(k), 700.0))
		_gl.elemental.register_host(e)
		var g: Array[float] = []
		for v4 in init_raw:
			g.append(float(v4))
		(e.elemental as ElementalState).gauges = g
		inits.append(g.duplicate())
		hosts.append(e)
	_gl.elemental.tick(DT)
	var bad2 := 0
	for k2 in range(hosts.size()):
		var exp2 := _gauge_expected(DT, inits[k2], lam_bal)
		var cur := (hosts[k2].elemental as ElementalState).gauges
		for i2 in range(8):
			if cur[i2] != exp2[i2]:
				bad2 += 1
	_check(GameConfig.balance != null and lam_bal.size() == 7 and bad2 == 0,
		"D1-④ 系统侧端到端：ElementalSystem.tick 三宿主 8 槽逐位等于改前算式（不等 %d）" % bad2)
	for e2 in hosts:
		_gl.elemental.unregister_host(e2)
	_release_all_enemies()
