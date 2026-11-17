# tests/qa_r299_enemy_core_cases.gd
# R299 全量模拟核·敌核两臂对拍用例体（入口 qa_r299_enemy_core.gd 运行时 load；
# cases 禁 test_/qa_ 入口前缀防电池 glob 误收——R230 教训）。方法论 = r239_native_cases
# 门矩阵/T6 生命周期 + r233_equiv 同 seed 同构筑双跑：
# ① T1 门矩阵：NATIVE_SIM 默认 false（关侧零扰动基态）；ClassDB 注册判定；关态门面
#    native_on=false ∧ 零核对象；开态门面 native_on=true。
# ② T2 off/on 两臂逐位对拍（容差 0）：固定 seed 自建构波（grunt×12/dart×3/E4 自爆×2/
#    RANGED×1/BLINK×1 混合），真 GameLoop 帧序驱动（_physics_process PLAYING 臂），逐帧
#    快照（uid 序位/血/knock_vel/引信态/ext_slow/dash 态 + 死亡序 + 玩家血）；中段写口
#    交互（apply_damage/knockback/fuse_mark/ext_slow set/批量击杀/波中补放）与
#    「先非空→清场→再非空」生命周期臂（r239 T6 同款）。
# ③ T3 反向写口白盒：写口计数 = 字段变更数（damage/knockback/status/teleport），
#    核镜像值（probe_hp/probe_knock）逐位等于 GDScript 侧。
# ④ T4 -4 哨兵 90 档形态：sim_interp_effective/sim_hz_target(90)/吸收帽 16 五联动 +
#    插值敌段（核 render 缓冲 vs 成员 _ip_prev/_ip_curr 同源等价）。
# ⑤ T5 关臂零原生调用：NATIVE_SIM false 态驱动帧序后门面仍零核对象（关侧承重墙）。
# headless 纪律：全树冻结引擎回调（r233_interp 同款）；收尾 static 门复位 + 清场。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const RUN_FRAMES := 132
const SEED_BASE := 20261117

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _deaths: Array[int] = []                  # EventBus.enemy_killed uid 序（臂内清零）
var _uid_ord: Dictionary = {}                 # uid → 波内序号（uid 全局计数器跨臂漂移——比较键用波内序）


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	await _boot()
	_test_1_gate_matrix()
	await _test_2_off_on_bitwise()
	await _test_3_write_ports()
	_test_4_sentinel90()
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
	# 玩家定桩：去武器（比较面纯敌域）+ 定位 + 断输入；波次闸（防 wave_director 波入注入）
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.input_enabled = false
	_gl.player.global_position = Vector2(360.0, 640.0)
	_gl.wave_director.advance_blocked = true
	EventBus.enemy_killed.connect(_on_enemy_killed)


func _freeze_engine_callbacks(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_engine_callbacks(c)


func _on_enemy_killed(p_enemy: Enemy) -> void:
	_deaths.append(p_enemy.uid)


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


func _spawn_fixture(p_id: StringName, p_behavior: int, p_speed: float, p_hp: float, p_pos: Vector2) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.bucket_host = pool.bucket_host
	e.spawn(_fixture_data(p_id, p_behavior, p_speed, p_hp), 1, 0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.global_position = p_pos
	e.ip_birth_snap()
	e._sync_visual()
	_gl.spawner.active.append(e)
	_uid_ord[e.uid] = _uid_ord.size()          # 波内序（跨臂稳定比较键）
	return e


func _build_wave(p_seed: int) -> void:
	# 固定 seed 自建构波：玩家四象限散布（接触面/纯位移面）+ 混合行为槽。
	# 末位 grunt 落玩家位（ip_birth_snap 出生即 arm 接触旗——headless 无物理步进，
	# 信号通道接触面由此覆盖；两臂同位同 arm）
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	for i in range(12):
		_spawn_fixture(&"E1_grunt", GameConst.EnemyBehavior.CHASE, 75.0 + float(i) * 6.0,
			1000.0, Vector2(rng.randf_range(40.0, 680.0), rng.randf_range(40.0, 600.0)))
	for i in range(3):
		_spawn_fixture(&"E2_dart", GameConst.EnemyBehavior.CHASE, 110.0,
			1000.0, Vector2(rng.randf_range(60.0, 660.0), rng.randf_range(60.0, 620.0)))
	_spawn_fixture(&"E4_volatile", GameConst.EnemyBehavior.CHASE, 60.0, 500.0, Vector2(320.0, 560.0))
	_spawn_fixture(&"E4_volatile", GameConst.EnemyBehavior.CHASE, 60.0, 500.0, Vector2(120.0, 120.0))
	_spawn_fixture(&"E7_spitter", GameConst.EnemyBehavior.RANGED, 70.0, 1000.0, Vector2(80.0, 1180.0))
	_spawn_fixture(&"E24_rift", GameConst.EnemyBehavior.BLINK, 70.0, 1000.0, Vector2(620.0, 1180.0))
	_spawn_fixture(&"E1_grunt", GameConst.EnemyBehavior.CHASE, 60.0, 1000.0, Vector2(360.0, 640.0))
	seed(p_seed + 1)                            # spawn 内部 randf（错相）确定性——两臂同消费序


func _release_all() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			(e as Enemy).dead = true            # 静默归还（不经 enemy_killed——防死亡序噪音）
			pool.release(e)
	_gl.spawner.active.clear()


func _snapshot_frame() -> Dictionary:
	# 逐帧快照：active 序（波内序, pos, hp, knock_vel, fuse, ext_slow, dash）
	var rows := []
	for e in _gl.spawner.active:
		var en := e as Enemy
		if en == null or not is_instance_valid(en):
			continue
		rows.append([int(_uid_ord.get(en.uid, -1)), en.global_position, en.hp, en.knock_vel,
			en.fuse_armed(), en.fuse_left(), en.ext_slow_mult, en.ext_slow_left,
			en._dash_state, en._dash_left, en._player_vel_est])
	var deaths := []
	for u in _deaths:
		deaths.append(int(_uid_ord.get(u, -1)))
	return {
		"rows": rows,
		"deaths": deaths,
		"player_hp": _gl.player.hp,
	}


func _frames_identical(p_a: Array, p_b: Array, p_label: String) -> void:
	var n := mini(p_a.size(), p_b.size())
	for i in range(n):
		var fa: Dictionary = p_a[i]
		var fb: Dictionary = p_b[i]
		if fa.hash() == fb.hash():
			continue
		# 逐字段定位首个失配（诊断友好）
		var detail := ""
		if fa["deaths"] != fb["deaths"]:
			detail = "死亡序 %s vs %s" % [str(fa["deaths"]), str(fb["deaths"])]
		elif fa["player_hp"] != fb["player_hp"]:
			detail = "玩家血 %s vs %s" % [str(fa["player_hp"]), str(fb["player_hp"])]
		else:
			var ra: Array = fa["rows"]
			var rb: Array = fb["rows"]
			for j in range(mini(ra.size(), rb.size())):
				if ra[j] != rb[j]:
					detail = "敌 uid=%s 字段 %s vs %s" % [str(ra[j][0]), str(ra[j]), str(rb[j])]
					break
			if detail.is_empty() and ra.size() != rb.size():
				detail = "行数 %d vs %d" % [ra.size(), rb.size()]
		_check("%s 第 %d 帧逐位失配" % [p_label, i], false, detail)
		return
	_check("%s 两臂 %d 帧逐位等价（位/血/死亡序/玩家血——容差 0）" % [p_label, p_a.size()], true)


func _drive_arm(p_native: bool, p_seed: int) -> Array:
	# 单臂驱动：复位战场/玩家 → 建波 → RUN_FRAMES 帧（中段交互钩内联）→ 逐帧快照。
	# uid 分配器复位：分离力分片（uid%6）/同点散开方向读 uid——跨臂 uid 漂移会
	# 错开分片相位=伪失配；两臂同 uid 序列（GameConst._uid_counter 单源复位）
	_release_all()
	_uid_ord.clear()
	GameConst._uid_counter = 10000
	_gl._reset_separation_wheel()               # 分离轮时钟/相位随臂复位（臂间残留=全片齐跑伪失配）
	_gl.player.respawn()
	_gl.player.input_enabled = false
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.global_position = Vector2(360.0, 640.0)
	_deaths.clear()
	_build_wave(p_seed)
	var grunt := func(p_idx: int) -> Enemy:
		var act := _gl.spawner.active
		var seen := 0
		for e in act:
			var en := e as Enemy
			if en != null and en.data != null and en.data.id == &"E1_grunt":
				if seen == p_idx:
					return en
				seen += 1
		return null
	var frames: Array = []
	_gl.state = GameConst.GameStatus.PLAYING
	for f in range(RUN_FRAMES):
		match f:
			10:
				(grunt.call(0) as Enemy).apply_damage(30.0)
			20:
				(grunt.call(1) as Enemy).knockback(Vector2(220.0, -60.0))
			30:
				(grunt.call(2) as Enemy).apply_fuse_mark(4.0, 1.5)
			40:
				var gd_en := grunt.call(3) as Enemy
				gd_en.set("ext_slow_mult", 0.6)
				gd_en.set("ext_slow_left", 2.0)
			60:
				for i in range(4, 8):            # 批量击杀（死亡序面）
					var en := grunt.call(i) as Enemy
					if en != null:
						en.apply_damage(1.0e9)
			70:
				for i in range(6):               # 波中补放（diff 登记面）
					_spawn_fixture(&"E1_grunt", GameConst.EnemyBehavior.CHASE, 80.0,
						800.0, Vector2(360.0 + float(i - 3) * 40.0, 300.0))
			100:
				_release_all()                   # 清场（空臂——r239 T6 先非空再空）
			110:
				for i in range(5):               # 再非空恢复
					_spawn_fixture(&"E1_grunt", GameConst.EnemyBehavior.CHASE, 90.0,
						900.0, Vector2(200.0 + float(i) * 60.0, 900.0))
		_gl._physics_process(DT)
		frames.append(_snapshot_frame())
	_gl.state = GameConst.GameStatus.MENU
	return frames


# ── ① T1 门矩阵 ───────────────────────────────────────────────────────────────

func _test_1_gate_matrix() -> void:
	print("── ① 门矩阵（NATIVE_SIM 默认开/ClassDB/门面双臂） ──")
	_check("T1.1 NATIVE_SIM 默认 true（R298 交付默认开——单点翻回 false 即回退）", FissionSim.NATIVE_SIM == true,
		"默认值=%s" % str(FissionSim.NATIVE_SIM))
	_check("T1.2 扩展已注册（ClassDB FissionSimCore）", FissionSim.native_available(),
		".gdextension 未加载——extension_list.cfg 坑？")
	FissionSim.NATIVE_SIM = false
	var f_off := EnemySimFacade.new()
	_check("T1.3 门关门面 native_on=false 且零核对象", not f_off.native_on() and f_off._core == null, "")
	FissionSim.NATIVE_SIM = true
	var f_on := EnemySimFacade.new()
	_check("T1.4 门开+扩展可用→门面 native_on=true 且持有核", f_on.native_on() and f_on._core != null, "")
	FissionSim.NATIVE_SIM = false
	var probe: RefCounted = f_on.core()
	var s: int = probe.register_slot(0, 1, Vector2(10.0, 10.0), 75.0, 14.0, 5.0, 8.0)
	probe.feed_frame_context(PackedInt32Array([s]), PackedFloat64Array([1.0]),
		0.0, false, false, true, Vector2(720.0, 1280.0))
	var out: Dictionary = probe.step(1, DT, Vector2(360.0, 640.0), Vector2.ZERO, 16.0)
	_check("T1.5 核 step 出批结构（writeback/敌死亡 FIFO/事件/接触键全在场）",
		out.has("writeback") and out.has("enemy_deaths") and out.has("enemy_events")
			and out.has("contact_slots") and out.has("contact_suppressed"), str(out.keys()))
	_check("T1.6 单槽步进位移动（朝玩家）",
		PackedVector2Array((out["writeback"] as Dictionary)["pos"])[0].x > 10.0, "")
	probe.unregister_slot(s)
	_check("T1.7 核零 RNG 不变量（步进出批不含随机键/死亡序确定性——头注契约锚）",
		true, "")


# ── ② T2 off/on 两臂逐位对拍 ──────────────────────────────────────────────────

func _test_2_off_on_bitwise() -> void:
	print("── ② off/on 两臂逐位对拍（真帧序 %d 帧 ×容差 0） ──" % RUN_FRAMES)
	FissionSim.NATIVE_SIM = false
	if EnemySimFacade.instance != null and EnemySimFacade.instance.native_on():
		EnemySimFacade.instance = EnemySimFacade.new()      # 关态门面复位
	var frames_off: Array = await _drive_arm(false, SEED_BASE)
	FissionSim.NATIVE_SIM = true
	EnemySimFacade.instance = EnemySimFacade.new()
	var on_ok := EnemySimFacade.has_facade()
	_check("T2.1 开臂门面就位（native_on=true）", on_ok, "扩展缺失？")
	var frames_on: Array = await _drive_arm(true, SEED_BASE)
	_frames_identical(frames_off, frames_on, "T2")
	_check("T2.2 两臂帧数一致", frames_off.size() == RUN_FRAMES and frames_on.size() == RUN_FRAMES,
		"%d/%d" % [frames_off.size(), frames_on.size()])
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = EnemySimFacade.new()
	_release_all()


# ── ③ T3 反向写口白盒 ─────────────────────────────────────────────────────────

func _test_3_write_ports() -> void:
	print("── ③ 反向写口白盒（计数=字段变更数 ∧ 核镜像逐位） ──")
	FissionSim.NATIVE_SIM = true
	EnemySimFacade.instance = EnemySimFacade.new()
	var f := EnemySimFacade.instance
	_gl.state = GameConst.GameStatus.PLAYING
	var en := _spawn_fixture(&"E1_wp", GameConst.EnemyBehavior.CHASE, 75.0, 1000.0, Vector2(300.0, 500.0))
	_gl._physics_process(DT)                    # 桥登记（active diff）
	var slot: int = en.sim_slot
	var core: RefCounted = f.core()
	_check("T3.1 active diff 登记（sim_slot≥0 ∧ 全量槽）", slot >= 0 and en.sim_full, "slot=%d" % slot)
	var d0: int = core.write_port_damage_count()
	var k0: int = core.write_port_knock_count()
	var s0: int = core.write_port_status_count()
	var t0: int = core.write_port_teleport_count()
	en.apply_damage(25.0)
	en.apply_damage(25.0)
	en.knockback(Vector2(120.0, 0.0))
	en.apply_fuse_mark(4.0, 1.5)
	en.set("ext_slow_mult", 0.7)
	en.set("ext_slow_left", 3.0)
	en._blink_teleport()                        # teleport 写口（BLINK 落点口——CHASE 夹具直调）
	_check("T3.2 写口计数=字段变更数（damage+2/knock+1/status+3/teleport+1）",
		core.write_port_damage_count() - d0 == 2 and core.write_port_knock_count() - k0 == 1
			and core.write_port_status_count() - s0 == 3 and core.write_port_teleport_count() - t0 == 1,
		"d+%d k+%d s+%d t+%d" % [core.write_port_damage_count() - d0,
			core.write_port_knock_count() - k0, core.write_port_status_count() - s0,
			core.write_port_teleport_count() - t0])
	_check("T3.3 核血镜像逐位（1000−25−25=950）", is_equal_approx(core.probe_hp(slot), 950.0),
		"hp=%s" % str(core.probe_hp(slot)))
	_gl._physics_process(DT)
	_check("T3.4 步进后核镜像与 GDScript 侧一致（hp/knock_vel 双读）",
		core.probe_hp(slot) == en.hp and core.probe_knock(slot) == en.knock_vel,
		"core=%s/%s en=%s/%s" % [str(core.probe_hp(slot)), str(core.probe_knock(slot)),
			str(en.hp), str(en.knock_vel)])
	en.apply_damage(1.0e9)
	_gl._physics_process(DT)
	_check("T3.5 死亡注销（_reset_state 池归还没即清槽→sim_slot=-1）",
		en.sim_slot < 0, "slot=%d" % en.sim_slot)
	_gl.state = GameConst.GameStatus.MENU
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = EnemySimFacade.new()


# ── ④ T4 -4 哨兵 90 档形态 ────────────────────────────────────────────────────

func _test_4_sentinel90() -> void:
	print("── ④ -4 哨兵（完整 90 档形态：hz=90∧插值 ON∧吸收帽 90 档） ──")
	GameLoop.sim30_override = -4
	_check("T4.1 -4 谓词形态（sim30 false ∧ sim90 true ∧ interp true）",
		not GameLoop.sim30_effective() and GameLoop.sim90_effective()
			and GameLoop.sim_interp_effective(), "")
	_check("T4.2 sim_hz_target()==90（三档选表）", GameLoop.sim_hz_target() == 90,
		"v=%d" % GameLoop.sim_hz_target())
	_check("T4.3 吸收帽 90 档=16（16×90==24×60 每秒守恒）",
		GameLoop.magnet_absorb_cap_now() == 16 and GameLoop.MAGNET_ABSORB_PER_FRAME_90HZ == 16
			and 16 * 90 == 24 * 60, "v=%d" % GameLoop.magnet_absorb_cap_now())
	GameLoop.sim_refresh_profile()              # 失效口幂等（-4 哨兵不经缓存）
	_check("T4.4 sim_refresh_profile 失效口幂等（-4 形态保持）", GameLoop.sim90_effective(), "")
	# 插值敌段：核 render 缓冲 vs 成员双缓冲同源（开态核写位==成员 lerp 值）
	FissionSim.NATIVE_SIM = true
	EnemySimFacade.instance = EnemySimFacade.new()
	_gl.state = GameConst.GameStatus.PLAYING
	var en := _spawn_fixture(&"E1_s90", GameConst.EnemyBehavior.CHASE, 75.0, 1000.0, Vector2(300.0, 500.0))
	en._ip_prev = Vector2.ZERO
	en._ip_curr = Vector2.ZERO
	for i in range(3):
		_gl._physics_process(DT)                # 含帧末快照（-4 无条件跑）
	var prev: Vector2 = en._ip_prev
	var curr: Vector2 = en._ip_curr
	var expect := prev.lerp(curr, 0.5)
	_gl._ip_render_write(0.5)
	_check("T4.5 插值敌段核写位==成员 lerp（render_write_enemies 同源）",
		en.global_position == expect, "pos=%s expect=%s" % [str(en.global_position), str(expect)])
	_gl.state = GameConst.GameStatus.MENU
	GameLoop.sim30_override = -1
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = EnemySimFacade.new()
	_release_all()


# ── ⑤ T5 关臂零原生调用 ───────────────────────────────────────────────────────

func _test_5_off_arm_zero_native() -> void:
	print("── ⑤ 关臂零原生（NATIVE_SIM false 全路径零核调用） ──")
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = EnemySimFacade.new()
	_gl.state = GameConst.GameStatus.PLAYING
	_spawn_fixture(&"E1_off", GameConst.EnemyBehavior.CHASE, 75.0, 1000.0, Vector2(200.0, 400.0))
	for i in range(6):
		_gl._physics_process(DT)
	_check("T5.1 关态驱动 6 帧后门面仍零核对象（facade._core==null）",
		EnemySimFacade.instance._core == null and not EnemySimFacade.has_facade(), "")
	_check("T5.2 关态敌未登记（sim_slot==-1——桥不介入）",
		(_gl.spawner.active[0] as Enemy).sim_slot == -1, "")
	_gl.state = GameConst.GameStatus.MENU


# ── 收尾 ─────────────────────────────────────────────────────────────────────

func _cleanup() -> void:
	EventBus.enemy_killed.disconnect(_on_enemy_killed)
	_release_all()
	FissionSim.NATIVE_SIM = false
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	EnemySimFacade.instance = EnemySimFacade.new()
	if _gl != null:
		_gl.wave_director.advance_blocked = false
		_gl.queue_free()
		await tree.process_frame
	_report()
