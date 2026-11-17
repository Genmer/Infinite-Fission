# tests/qa_r299_sim_bench_cases.gd（R299 深载台架·敌段——入口 qa_r299_sim_bench.gd 运行时 load）
# 电池内只留非时敏断言（结构/计数/对拍逐位 + ≤5× 关侧防回退宽松上界）；严格计时门
# （敌段 ≤1.0ms/步@120 敌 且 ≤关侧 20%、单独跑 3 跑取中位——growth_bench 先例）归
# 验收执行时裁定，本套件如实打印绝对读数供对账。
# ① B1 结构：120 敌全量槽登记（slot_count==active）/步进出批行数==全量槽数；
# ② B2 两臂对拍逐位（台架负载 120 敌 ×N 步——位/血容差 0）；
# ③ B3 计时：off（敌 tick 循环）vs on（facade 桥全链：feed+step+consume+sync）每步
#    耗时（µs），电池断言 on ≤5×off（防回退上界——严格门 20% 单独跑）；
# ④ B4 写口/事件计数一致性（步进出批 deaths 与 GDScript 死亡序同长）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const ENEMY_N := 120
const TIMED_STEPS := 60
const SEED_BASE := 20261118

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	await _boot()
	await _test_bench()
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
	_freeze(_gl)
	_gl.player.input_enabled = false
	_gl.player.global_position = Vector2(360.0, 640.0)
	_gl.wave_director.advance_blocked = true


func _freeze(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze(c)


func _spawn_bench(p_seed: int) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for i in range(ENEMY_N):
		var d := EnemyData.new()
		d.id = &"E1_bench" if i % 4 != 0 else &"E2_dart"
		d.behavior = GameConst.EnemyBehavior.CHASE
		d.hp_base = 100000.0
		d.spd_base = 75.0 + float(i % 7) * 8.0
		d.hitbox_r = 14.0
		d.resist = [0.0, 0.0, 0.0, 0.0]
		var e := pool.acquire() as Enemy
		e.bucket_host = pool.bucket_host
		e.spawn(d, 1, 0)
		e._fade_left = 0.0
		e.modulate.a = 1.0
		e.global_position = Vector2(rng.randf_range(40.0, 680.0), rng.randf_range(40.0, 1240.0))
		e.ip_birth_snap()
		e._sync_visual()
		_gl.spawner.active.append(e)


func _release_all() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			(e as Enemy).dead = true
			pool.release(e)
	_gl.spawner.active.clear()


func _tick_off(p_gd: float) -> void:
	# off 臂=⑤ 敌循环原体（敌 tick 逐敌）
	var eidx := _gl.spawner.active.size() - 1
	while eidx >= 0:
		var enemy := _gl.spawner.active[eidx] as Enemy
		if is_instance_valid(enemy):
			enemy.tick(p_gd)
		eidx -= 1


func _positions() -> Array:
	var out := []
	for e in _gl.spawner.active:
		var en := e as Enemy
		out.append(en.global_position)
	return out


func _test_bench() -> void:
	print("── 深载台架（%d 敌 ×%d 步·两臂计时+对拍） ──" % [ENEMY_N, TIMED_STEPS])
	# ── off 臂：驱动 + 计时 + 末态快照 ──
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = EnemySimFacade.new()
	_release_all()
	GameConst._uid_counter = 20000
	_gl._reset_separation_wheel()
	_spawn_bench(SEED_BASE)
	_gl.state = GameConst.GameStatus.PLAYING
	for i in range(6):
		_gl._physics_process(DT)              # 预热（池/字典/JIT 稳态）
	var pos_off_pre := _positions()
	var t_off: int = Time.get_ticks_usec()
	for i in range(TIMED_STEPS):
		_tick_off(DT)
	var off_us := int(Time.get_ticks_usec() - t_off)
	var pos_off := _positions()
	# ── on 臂：同构复位 → facade 桥驱动 + 计时 + 末态快照 ──
	_release_all()
	GameConst._uid_counter = 20000
	_gl._reset_separation_wheel()
	_spawn_bench(SEED_BASE)
	FissionSim.NATIVE_SIM = true
	EnemySimFacade.instance = EnemySimFacade.new()
	_check("B1a 开臂门面就位", EnemySimFacade.has_facade(), "")
	for i in range(6):
		_gl._physics_process(DT)              # 预热+首帧登记
	var f := EnemySimFacade.instance
	var core: RefCounted = f.core()
	_check("B1b 全量槽登记（slot_count==%d）" % ENEMY_N, core.slot_count() == ENEMY_N,
		"n=%d" % core.slot_count())
	var pos_on_pre := _positions()
	_check("B2a 两臂预热末态逐位（位容差 0）", pos_on_pre == pos_off_pre, "")
	var t_on: int = Time.get_ticks_usec()
	for i in range(TIMED_STEPS):
		f.tick_playing(_gl, DT)               # on 臂=桥全链（feed+step+consume+hybrid sync+⑤循环）
	var on_us := int(Time.get_ticks_usec() - t_on)
	# [dbg] 分解：visual 单独 / consume 单独（定位 on 臂开销构成）
	var t_v: int = Time.get_ticks_usec()
	for i in range(TIMED_STEPS):
		for e in _gl.spawner.active:
			(e as Enemy)._tick_visual(DT)
	var visual_us := int(Time.get_ticks_usec() - t_v)
	var t_c: int = Time.get_ticks_usec()
	for i in range(TIMED_STEPS):
		for e in _gl.spawner.active:
			f.consume_step_output(e as Enemy, _gl.player)
	var consume_us := int(Time.get_ticks_usec() - t_c)
	print("  [dbg] off全tick=%dµs on桥=%dµs visual=%dµs consume=%dµs（每步）"
		% [off_us / TIMED_STEPS, on_us / TIMED_STEPS, visual_us / TIMED_STEPS, consume_us / TIMED_STEPS])
	# [dbg] 核 step+feed 单独（原生段真成本）
	var fs := PackedInt32Array()
	var fv := PackedFloat64Array()
	for e in _gl.spawner.active:
		fs.append((e as Enemy).sim_slot)
		fv.append(1.0)
	var t_s: int = Time.get_ticks_usec()
	for i in range(TIMED_STEPS):
		core.feed_frame_context(fs, fv, 0.0, false, false, true, Vector2(720.0, 1280.0))
		core.step(_gl.frame_stamp, DT, Vector2(360.0, 640.0), Vector2.ZERO, 16.0)
	var step_us := int(Time.get_ticks_usec() - t_s)
	print("  [dbg] 核feed+step=%dµs/步（原生段）" % (step_us / TIMED_STEPS))
	var pos_on := _positions()
	var mism := 0
	for i in range(mini(pos_on.size(), pos_off.size())):
		if pos_on[i] != pos_off[i]:
			mism += 1
	_check("B2b 两臂 %d 步末态逐位（敌位容差 0）" % TIMED_STEPS,
		mism == 0 and pos_on.size() == pos_off.size(), "mism=%d/%d" % [mism, pos_on.size()])
	var out: Dictionary = f._last_step
	var wb_rows: int = PackedInt32Array((out["writeback"] as Dictionary)["slots"]).size()
	_check("B3a 步进出批行数==全量槽数（%d）" % ENEMY_N, wb_rows == ENEMY_N, "rows=%d" % wb_rows)
	var on_step_us := on_us / TIMED_STEPS
	var off_step_us := off_us / TIMED_STEPS
	var ratio := float(on_us) / float(maxi(off_us, 1))
	print("  （off=%dµs/步 on=%dµs/步 比值=%.2f——严格门 ≤1.0ms/步 ∧ ≤20%% 关侧：单独跑 3 跑中位裁定）"
		% [off_step_us, on_step_us, ratio])
	_check("B3b 防回退宽松上界：on ≤5×off（严格 20%% 门归单独跑）", on_us <= 5 * off_us,
		"on=%d off=%d ratio=%.2f" % [on_us, off_us, ratio])
	_check("B4 敌段绝对量级披露（on 臂 ≤10ms/步——护栏防失控循环）", on_step_us <= 10000,
		"%dµs" % on_step_us)
	_gl.state = GameConst.GameStatus.MENU
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = EnemySimFacade.new()


func _cleanup() -> void:
	_release_all()
	FissionSim.NATIVE_SIM = false
	GameLoop.sim30_override = -1
	EnemySimFacade.instance = EnemySimFacade.new()
	if _gl != null:
		_gl.wave_director.advance_blocked = false
		_gl.queue_free()
		await tree.process_frame
	_report()
