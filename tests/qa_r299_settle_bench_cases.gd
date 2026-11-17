# tests/qa_r299_settle_bench_cases.gd（R299 深载台架·结算批段——入口 qa_r299_settle_bench.gd
# 运行时 load）。电池内只断非时敏项（结构/计数 + ≤5× 关侧防回退宽松上界）；严格计时门
# （结算批 ≤0.4ms/帧@60 命中 且 ≤关侧同段 20%、单独跑 3 跑取中位）归验收执行时裁定，
# 本套件如实打印绝对读数供对账。
# 段口径（两臂同构）：
#   · 结算轴：开臂=DamageSimFacade.batch_stats.settle_us（相位①守卫复刻+SoA 折算+核调用
#     +相位② build_result/apply_batch_settled——_on_settled 不在内）；关臂=pipeline.
#     settle_us_total 增量（resolve 计时窗=数学+结果构造+take_result+广播+缓存）。
#     两轴均不含 _on_settled/弹侧 ctx 构建词条段（臂间同构面），开臂轴含相位①守卫
#     复刻（关臂同款守卫在 _submit_hit 内、不在 resolve 窗）——对开臂保守（高估）。
#   · 核调用单项：core_us（resolve_damage_batch 原生一次）。
#   · 帧总：整 _physics_process（含敌核/弹 tick——两臂同开敌核，帧差≈纯结算批效应）。
#   · 隔离：两臂 NATIVE_SIM 恒 true（敌核同开）；关臂=门面实例置 _core=null 走
#     GameLoop._flush_hit_pairs 原路（仅结算批分叉——敌核/弹段零差）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const PLAYER_HOME := Vector2(360.0, 980.0)
const HP_BIG := 1.0e9
const HITS := 60
const RUNS := 3

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	await _boot()
	await _test_settle_bench()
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
		print("  FAIL | %s（%s）" % p_name, p_detail)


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
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.wave_director.set("_hard_cap_left", 9999.0)
	_gl.wave_director.advance_blocked = true
	_gl.player.set("xp_need", 1.0e12)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.input_enabled = false
	_gl.player.global_position = PLAYER_HOME
	_freeze(_gl)


func _freeze(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze(c)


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


func _spawn_bullet(p_pos: Vector2, p_params: Dictionary) -> ProjectileBase:
	var pool: ProjectilePool = _gl.pools[&"projectile"] as ProjectilePool
	var pb: ProjectileBase = pool.acquire(0)
	pb.damage_pipeline = _gl.pipeline
	pb.enemy_grid = _gl.enemy_grid
	pb.pool = pool
	pb.elemental = _gl.elemental
	var params := p_params.duplicate()
	params["position"] = p_pos
	params["velocity"] = Vector2.ZERO
	params["team"] = 0
	params["lifetime"] = 6.0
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


func _populate_field() -> void:
	# 60 敌 × 60 弹一一对位（同帧 60 对——每对独目标大血敌：无死亡分块，纯结算吞吐）
	for j in range(HITS):
		var pos := Vector2(80.0 + float(j % 12) * 50.0, 200.0 + float(j / 12) * 90.0)
		_spawn_enemy(pos, HP_BIG)
		_spawn_bullet(pos, {"pierce": 1, "hitbox_radius": 8.0,
			"panel_snapshot": {"base_atk": 100.0, "crit_rate": 0.5, "crit_mult": 2.0}})


func _arm_run(p_batch_on: bool, p_run_i: int) -> Dictionary:
	# 单臂单跑：复位→牺牲场预热（全链稳态）→复位→布场→计时帧。
	# 预热用牺牲场（60 对命中跑一遍）——池对象/字典/RNG/管线内部全稳态后清场重布，
	# 计时帧是同负载第一帧（两臂同构；run 间池持续暖）。
	FissionSim.NATIVE_SIM = true                        # 两臂敌核同开
	_field_reset()
	PerfGovernor.boost_override = 1
	GameLoop.grid_hit_override = 1
	GameLoop.death_flush_override = 1
	if p_batch_on:
		DamageSimFacade.instance = null                 # 桥首调重建（native_on）
	else:
		var f := DamageSimFacade.new()
		f._core = null                                  # 关臂：门面在场但零核→桥走原路
		DamageSimFacade.instance = f
	_populate_field()
	_gl._physics_process(DT)                           # 牺牲预热帧（消耗本场 60 对）
	_field_reset()
	_populate_field()
	DamageSimFacade.reset_batch_stats()
	var pl := _gl.pipeline as DamagePipeline
	var stats0: Dictionary = (pl.call(&"stats") as Dictionary).duplicate()
	var settle0 := pl.settle_us_total()
	var t0 := Time.get_ticks_usec()
	_gl._physics_process(DT)                           # 计时帧
	var frame_us := Time.get_ticks_usec() - t0
	var stats1: Dictionary = (pl.call(&"stats") as Dictionary)
	var settles := int(stats1.get("settles", 0)) - int(stats0.get("settles", 0))
	var bs: Dictionary = DamageSimFacade.batch_stats
	var settle_us := int(bs.get("settle_us", 0)) if p_batch_on \
			else pl.settle_us_total() - settle0
	return {
		"settle_us": settle_us,
		"core_us": int(bs.get("core_us", 0)),
		"frame_us": frame_us,
		"hits": int(bs.get("hits", 0)),
		"settles": settles,
		"chunks": int(bs.get("chunks", 0)),
		"fallbacks": int(bs.get("fallbacks", 0)),
		"guard": int(bs.get("replay_serial_guard", 0)),
	}


func _median(p_arr: Array) -> float:
	var s := p_arr.duplicate()
	s.sort()
	return float(s[s.size() / 2])


func _test_settle_bench() -> void:
	print("── 结算批计时台架（%d 命中/帧 × %d 跑中位·两臂隔离对比） ──" % [HITS, RUNS])
	var off: Array = []
	var on: Array = []
	for i in range(RUNS):
		off.append(_arm_run(false, i))
	for i in range(RUNS):
		on.append(_arm_run(true, i))
	for i in range(RUNS):
		print("  run%d 关（纯 resolve）: 结算轴 %d µs | 帧总 %d µs"
			% [i, int(off[i]["settle_us"]), int(off[i]["frame_us"])])
		print("  run%d 开（批核）    : 结算轴 %d µs（核调用 %d µs）| 帧总 %d µs | hits=%d chunks=%d fallbacks=%d guard=%d"
			% [i, int(on[i]["settle_us"]), int(on[i]["core_us"]), int(on[i]["frame_us"]),
				int(on[i]["hits"]), int(on[i]["chunks"]), int(on[i]["fallbacks"]),
				int(on[i]["guard"])])
	var off_settle := _median(off.map(func(r): return r["settle_us"]))
	var on_settle := _median(on.map(func(r): return r["settle_us"]))
	var on_core := _median(on.map(func(r): return r["core_us"]))
	var off_frame := _median(off.map(func(r): return r["frame_us"]))
	var on_frame := _median(on.map(func(r): return r["frame_us"]))
	var ratio := on_settle / maxf(off_settle, 1.0)
	print("  中位：结算轴 关 %d µs / 开 %d µs（比值 %.2f）| 核调用 %d µs | 帧总 关 %d / 开 %d µs"
		% [int(off_settle), int(on_settle), ratio, int(on_core),
			int(off_frame), int(on_frame)])
	print("  （严格门 ≤400µs/帧@%d 命中 ∧ ≤关侧同段 20%%：单独跑 3 跑中位裁定——本读数环境为电池机，如实披露）"
		% HITS)
	# 电池内非时敏断言（结构/计数 + 防回退宽松上界——严格门归验收执行）
	var on0: Dictionary = on[0]
	_check("B1a 开臂批路径就位：hits==%d ∧ chunks≥1" % HITS,
		int(on0["hits"]) == HITS and int(on0["chunks"]) >= 1,
		"hits=%d chunks=%d" % [int(on0["hits"]), int(on0["chunks"])])
	_check("B1b 开臂零近似并列回退 ∧ serial 守卫零触发",
		int(on0["fallbacks"]) == 0 and int(on0["guard"]) == 0,
		"fallbacks=%d guard=%d" % [int(on0["fallbacks"]), int(on0["guard"])])
	_check("B2a 防回退宽松上界：开臂结算轴 ≤5× 关臂（严格 20% 门归单独跑）",
		on_settle <= 5.0 * maxf(off_settle, 1.0),
		"on=%d off=%d ratio=%.2f" % [int(on_settle), int(off_settle), ratio])
	_check("B2b 开臂结算轴绝对量级披露（≤10ms/帧——护栏防失控循环）",
		on_settle <= 10000.0, "%dµs" % int(on_settle))
	var settles_ok := true
	for i in range(RUNS):
		if int(off[i]["settles"]) != HITS or int(on[i]["settles"]) != HITS:
			settles_ok = false
	var off_settles := off.map(func(r): return int(r["settles"]))
	var on_settles := on.map(func(r): return int(r["settles"]))
	_check("B3 两臂负载同构：关臂 settles==%d ∧ 开臂 settles==%d（每跑）" % [HITS, HITS],
		settles_ok, "off=%s on=%s" % [str(off_settles), str(on_settles)])


func _cleanup() -> void:
	_field_reset()
	FissionSim.NATIVE_SIM = false
	DamageSimFacade.instance = null
	PerfGovernor.boost_override = -1
	GameLoop.grid_hit_override = -1
	GameLoop.death_flush_override = -1
	if _gl != null:
		_gl.wave_director.advance_blocked = false
		_gl.queue_free()
		await tree.process_frame
	_report()
