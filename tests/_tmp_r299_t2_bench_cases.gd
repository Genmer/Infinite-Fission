# tests/_tmp_r299_t2_bench_cases.gd
# R299 T2 弹核深载台架用例体（入口 _tmp_r299_t2_bench.gd 运行时 load）。
# ① 弹段核开 ≤1.2ms/步 @180 弹 且 ≤关侧 20%（tick_bridge 直测——④ 弹段语义面，
#    grid 收集制开、敌网格重建在计时窗外）；② render_write ≤0.4ms/帧 @330 实体
#    （ProjSimFacade.ip_render_write_pool 直测：核开批 vs 关侧直通）。
# 弹群构成（稳态保活）：%6∈{0,1,2} pfast栈+跳预算（核慢臂主力）/%6==3 pfast栈微速直线
# （FLAG_PFAST 快臂）/%6==4 无栈慢臂跳弹/%6==5 敌弹 efast 微速。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const N_PROJ := 180
const N_RENDER := 330
const STEPS := 240
const TAKES := 3
var _pass := 0
var _fail := 0
var _gl: GameLoop = null


func run(p_tree: SceneTree) -> void:
	var main: Node = load(MAIN_SCENE).instantiate()
	p_tree.root.add_child(main)
	await p_tree.process_frame
	await p_tree.process_frame
	_gl = null
	for c in p_tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	_freeze(_gl)
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.input_enabled = false
	_gl.player.global_position = Vector2(360.0, 1000.0)
	_gl.wave_director.advance_blocked = true
	GameLoop.grid_hit_override = 1
	_gl.state = GameConst.GameStatus.PLAYING
	# 静态敌场（命中对收集面保持活态；速度 0 不进计时窗）
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var epool := _gl.pools[&"enemy"] as EnemyPool
	for i in range(30):
		var e := epool.acquire() as Enemy
		var d := EnemyData.new()
		d.id = &"B1"
		d.display_name = "B1"
		d.behavior = GameConst.EnemyBehavior.CHASE
		d.hp_base = 1.0e9
		d.spd_base = 0.0
		d.dmg_base = 8.0
		d.exp_base = 1.0
		d.hitbox_r = 14.0
		d.resist = [0.0, 0.0, 0.0, 0.0]
		e.bucket_host = epool.bucket_host
		e.spawn(d, 1, 0)
		e._fade_left = 0.0
		e.modulate.a = 1.0
		e.global_position = Vector2(rng.randf_range(60.0, 660.0), rng.randf_range(100.0, 900.0))
		e.ip_birth_snap()
		e._sync_visual()
		_gl.spawner.active.append(e)
	var panel := {"base_atk": 20.0, "crit_rate": 0.0, "crit_mult": 2.0,
		"flat_bonus": 0.0, "add_entries": []}
	var bullet := func(i: int) -> void:
		var pb := _gl._projectile_pool.acquire() as ProjectileBase
		if pb == null:
			return
		pb.damage_pipeline = _gl.pipeline
		pb.enemy_grid = _gl.enemy_grid
		pb.pool = _gl._projectile_pool
		pb.elemental = _gl.elemental
		var params: Dictionary = {
			"velocity": Vector2(rng.randf_range(180.0, 420.0), rng.randf_range(-120.0, 120.0)),
			"lifetime": 999.0, "pierce": 2, "bounces": 999, "hitbox_radius": 6.0,
			"team": 0, "panel_snapshot": panel,
			"position": Vector2(rng.randf_range(80.0, 640.0), rng.randf_range(120.0, 880.0)),
		}
		match i % 6:
			3:
				params["bounces"] = 0
				params["velocity"] = Vector2(8.0, 8.0)
				params["trait_stack"] = TraitStack.new().acquire_runtime()
			4:
				pass
			5:
				params["team"] = 1
				params["bounces"] = 0
				params["velocity"] = Vector2(rng.randf_range(-30.0, 30.0), 40.0)
			_:
				params["trait_stack"] = TraitStack.new().acquire_runtime()
		pb.spawn(params)
	for i in range(N_PROJ):
		bullet.call(i)
	_gl._physics_process(DT)                  # 暖机（登记/首帧）
	# ── ① 弹段两臂计时（tick_bridge 直测；敌网格重建在窗外） ──
	var measure := func(p_native: bool) -> float:
		FissionSim.NATIVE_SIM = p_native
		ProjSimFacade.instance = ProjSimFacade.new()
		EnemySimFacade.instance = EnemySimFacade.new()
		var samples: Array[int] = []
		for s in range(STEPS):
			_gl.enemy_grid.rebuild(_gl.spawner.active)
			GameLoop.grid_hit_frame = true
			var t0 := Time.get_ticks_usec()
			ProjSimFacade.tick_bridge(_gl, DT)
			samples.append(int(Time.get_ticks_usec()) - t0)
			GameLoop._hp_proj.clear()        # 计时台架不冲刷（防结算污染计时面）
			GameLoop._hp_target.clear()
			GameLoop._hp_serial.clear()
		samples.sort()
		return float(samples[samples.size() / 2]) / 1000.0    # 中位 ms
	var off_medians: Array[float] = []
	var on_medians: Array[float] = []
	for t in range(TAKES):
		off_medians.append(measure.call(false))
		on_medians.append(measure.call(true))
	off_medians.sort()
	on_medians.sort()
	var off_m := off_medians[TAKES / 2]
	var on_m := on_medians[TAKES / 2]
	print("  弹段关侧三跑中位（ms/步）：%s" % str(off_medians))
	print("  弹段核开三跑中位（ms/步）：%s" % str(on_medians))
	_check("T2-B1 弹段核开 ≤1.2ms/步 @%d 弹（中位 %.3fms）" % [N_PROJ, on_m],
		on_m <= 1.2, "%.3f" % on_m)
	_check("T2-B2 弹段核开 ≤关侧 20%%（on %.3fms vs off %.3fms）" % [on_m, off_m],
		on_m <= off_m * 0.2, "on=%.3f off=%.3f" % [on_m, off_m])
	# ── ② render_write @330（弹段渲染写口直测；核开批 vs 关侧直通） ──
	FissionSim.NATIVE_SIM = true
	var f_on := ProjSimFacade.new()
	ProjSimFacade.instance = f_on
	for i in range(N_PROJ, N_RENDER):
		bullet.call(i)
	_gl.enemy_grid.rebuild(_gl.spawner.active)
	GameLoop.grid_hit_frame = true
	ProjSimFacade.tick_bridge(_gl, DT)        # 补登记（门开首驱——render 批平行源）
	GameLoop._hp_proj.clear()
	GameLoop._hp_target.clear()
	GameLoop._hp_serial.clear()
	var live_n := _gl._projectile_pool.total_active()
	var rw_on: Array[float] = []
	var rw_off: Array[float] = []
	for t in range(TAKES):
		var s_on: Array[int] = []
		for s in range(120):
			var t0 := Time.get_ticks_usec()
			ProjSimFacade.ip_render_write_pool(_gl._projectile_pool, 0.5)
			s_on.append(int(Time.get_ticks_usec()) - t0)
		s_on.sort()
		rw_on.append(float(s_on[60]) / 1000.0)
		var f_save: ProjSimFacade = ProjSimFacade.instance
		ProjSimFacade.instance = null        # 关侧直通臂（成员簿记路径）
		var s_off: Array[int] = []
		for s in range(120):
			var t1 := Time.get_ticks_usec()
			ProjSimFacade.ip_render_write_pool(_gl._projectile_pool, 0.5)
			s_off.append(int(Time.get_ticks_usec()) - t1)
		s_off.sort()
		rw_off.append(float(s_off[60]) / 1000.0)
		ProjSimFacade.instance = f_save
	rw_on.sort()
	rw_off.sort()
	var rw_m := rw_on[TAKES / 2]
	print("  render_write 核开三跑中位（ms/帧 @%d 实体）：%s（关侧 %s）"
		% [live_n, str(rw_on), str(rw_off)])
	_check("T2-B3 render_write ≤0.4ms/帧 @%d 实体（核开中位 %.3fms）" % [live_n, rw_m],
		rw_m <= 0.4, "%.3f" % rw_m)
	# 收尾
	FissionSim.NATIVE_SIM = false
	ProjSimFacade.instance = null
	EnemySimFacade.instance = EnemySimFacade.new()
	GameLoop.grid_hit_override = -1
	_gl.wave_director.advance_blocked = false
	_gl.queue_free()
	await p_tree.process_frame
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String) -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _freeze(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze(c)
