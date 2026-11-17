# tests/_tmp_r299_t3_bench.gd — T3 一次性计时探针（验收②：结算批 ≤0.4ms/帧@60 命中，
# 3 跑中位；跑完即删，不入电池）。负载形态：60 弹×60 敌大血同帧命中（单帧对数=60）。
extends SceneTree

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const PLAYER_HOME := Vector2(360.0, 980.0)
const HP_BIG := 1.0e9

var _gl: GameLoop = null


func _initialize() -> void:
	await process_frame
	await process_frame
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	root.add_child(_gl)
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.wave_director.set("_hard_cap_left", 9999.0)
	_gl.wave_director.advance_blocked = true
	_gl.player.set("xp_need", 1.0e12)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.input_enabled = false
	_gl.player.unlocked_slots = 6
	_gl.player.global_position = PLAYER_HOME
	_freeze(_gl)
	var results: Array[float] = []
	for run_i in 3:
		FissionSim.NATIVE_SIM = true
		_field_reset()
		var pg: Node = root.get_node("/root/PerfGovernor")
		pg.set("boost_override", 1)
		GameLoop.grid_hit_override = 1
		GameLoop.death_flush_override = 1
		_drive(1)
		# 60 敌 × 60 弹一一对位（同帧 60 对——每对独目标：无死亡分块，纯结算批吞吐）
		for j in range(60):
			var pos := Vector2(80.0 + float(j % 12) * 50.0, 200.0 + float(j / 12) * 90.0)
			_spawn_enemy(pos, HP_BIG)
		for j in range(60):
			var pos2 := Vector2(80.0 + float(j % 12) * 50.0, 200.0 + float(j / 12) * 90.0)
			_spawn_bullet(pos2, Vector2.ZERO,
				{"pierce": 1, "hitbox_radius": 8.0,
				"panel_snapshot": {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}})
		DamageSimFacade.reset_batch_stats()
		var pl := _gl.pipeline as DamagePipeline
		var s0_probe := pl.settle_us_total()
		var t0 := Time.get_ticks_usec()
		_drive(1)
		var us := Time.get_ticks_usec() - t0
		var bs: Dictionary = DamageSimFacade.batch_stats
		results.append(float(us))
		var pl2 := _gl.pipeline as DamagePipeline
		print("run%d: 帧总 %d µs | hits=%d chunks=%d 结算轴 %d µs 核调用 %d µs max_chunk=%d settle_us_total(+)%d"
			% [run_i, us, int(bs.get("hits", 0)), int(bs.get("chunks", 0)),
				int(bs.get("settle_us", 0)), int(bs.get("core_us", 0)),
				int(bs.get("max_chunk", 0)), pl2.settle_us_total() - s0_probe])

	results.sort()
	print("结算批计时门：中位 %.1f µs/帧@60命中（门 ≤400µs）→ %s"
		% [results[1], "PASS" if results[1] <= 400.0 else "FAIL"])
	FissionSim.NATIVE_SIM = false
	root.get_node("/root/PerfGovernor").set("boost_override", -1)
	GameLoop.grid_hit_override = -1
	GameLoop.death_flush_override = -1
	_gl.queue_free()
	await process_frame
	quit(0)


func _freeze(p: Node) -> void:
	p.set_process(false)
	p.set_physics_process(false)
	for c in p.get_children():
		_freeze(c)


func _drive(n: int) -> void:
	for i in range(n):
		_gl._physics_process(DT)


func _spawn_enemy(p_pos: Vector2, p_hp: float) -> Enemy:
	var e := (_gl.pools[&"enemy"] as EnemyPool).acquire() as Enemy
	e.bucket_host = (_gl.pools[&"enemy"] as EnemyPool).bucket_host
	var data: EnemyData = _gl.registry.get_enemy(&"E1_grunt")
	e.spawn(data, 1, 0)
	e.hp = p_hp
	e.global_position = p_pos
	e.ip_birth_snap()
	_gl.spawner.active.append(e)
	return e


func _spawn_bullet(p_pos: Vector2, p_vel: Vector2, p_params: Dictionary) -> ProjectileBase:
	var pool: ProjectilePool = _gl.pools[&"projectile"] as ProjectilePool
	var pb: ProjectileBase = pool.acquire(0)
	pb.damage_pipeline = _gl.pipeline
	pb.enemy_grid = _gl.enemy_grid
	pb.pool = pool
	pb.elemental = _gl.elemental
	var params := p_params.duplicate()
	params["position"] = p_pos
	params["velocity"] = p_vel
	params["team"] = 0
	params["lifetime"] = 6.0
	params["pierce"] = 1
	params["hitbox_radius"] = 8.0
	params["panel_snapshot"] = {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}
	pb.spawn(params)
	return pb


func _field_reset() -> void:
	for p in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles().duplicate():
		(_gl.pools[&"projectile"] as ObjectPool).release(p)
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			_gl.elemental.unregister_host(e)
			(_gl.pools[&"enemy"] as EnemyPool).release(e)
	_gl.spawner.active.clear()
	_gl.player.set("hp", 1.0e12)
	_gl.player.global_position = PLAYER_HOME
	DamageSimFacade.instance = null
