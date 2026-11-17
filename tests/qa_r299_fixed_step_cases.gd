# tests/qa_r299_fixed_step_cases.gd（R299 固定步长 90Hz 档独立验收用例体——入口运行时加载）
# 口径：90 档 opt-in（mobile ∧ 屏刷新≥90 ∧ fps_cap∈{0}∪[90,144]），默认装机 fps_cap=60
# → 60 档=开箱现状逐位全等；升向不热切、降向热切经 GameLoop.sim_refresh_profile() 失效
# 档位缓存（禁直写 Engine 绕过档位缓存）。
# 断言分组（对位施工说明 ①-⑨）：
#  S 哨兵档语义（headless 经 sim30_override 注入可达）：①物理频率 -4→90 ②插值门
#    sim_interp_effective 三态（90 开/30 沿现状开/60 关+headless 渲染写门关）
#    ⑦吸收帽档位选表 16@90 ⑧五联动同源（含 alpha 分母档位跟随）。
#  W 白盒源扫描/守卫/热切：③game_loop 三插值门调用点消费 sim_interp_effective
#    ④半频谓词 sim_subtick_half_rate 真值表（OS feature 运行期不可注入——白盒口径，
#    真机披露替代）⑤刷新率守卫 ⑥降向热切源锁+哨兵闭环。
#  C 帽表/窗口两族秒值守恒（⑨）：从 60 档基准独立推导非复述实现值，容差 0——
#    每帧帽族 ÷1.5（BUDGET 48/96→32/64、DISPATCH 48→32、MAGNET 24→16：每秒总量守恒）
#    ∧ 时间窗族 ×1.5（STALE 12→18、WINDOW 30→45：秒值守恒——沿 :433/:435 30Hz 先例
#    时间语义守恒方向，禁照抄单一 ÷1.5 到窗口族）。
#  A 双臂对拍（验收①，r233_equiv 方法论新写不复用其源文件）：-4 哨兵 90Hz 真链驱动，
#    敌核关 vs 敌核开（EnemySimFacade 静态开关双臂，space_grid NATIVE_QUERIES 先例），
#    敌位/命中序/RNG 逐位等价容差 0。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const GL_SOURCE := "res://scripts/loop/game_loop.gd"
const META_SOURCE := "res://scripts/meta/meta_manager.gd"
const FACADE_PATH := "res://scripts/core/enemy_sim_facade.gd"
const DT90 := 1.0 / 90.0
const DT60 := 1.0 / 60.0
const DRIVE_FRAMES_A := 360              # A 组整局臂长（4 模拟秒@90Hz——r233 A 组 240@60 同墙钟）
const EXPECTED_TOTAL := 28               # 套件总项数断言（本项前用例数——r233 同口径；R231 假绿教训）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _saved_settings: Dictionary = {}     # Meta 快照（收尾还原——本套件写 fps_cap 面）


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(20261117)
	_saved_settings = Meta._settings.duplicate()
	_boot_game_loop()
	await tree.process_frame
	await tree.process_frame
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	await _release_loop_and_reboot()
	_test_s_sentinel_semantics()
	_test_w_whitebox()
	_test_c_second_conservation()
	await _test_a_dual_arm()
	await _cleanup()
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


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


# ── 夹具（r233_equiv 方法论同构，本套件独立实现） ───────────────────

func _boot_game_loop() -> void:
	var main: Node = load(MAIN_SCENE).instantiate()
	tree.root.add_child(main)
	await tree.process_frame
	_gl = tree.root.get_node_or_null("Main") as GameLoop
	if _gl == null:
		for c in tree.root.get_children():
			if c is GameLoop:
				_gl = c
				break


func _release_loop_and_reboot() -> void:
	if _gl != null:
		_release_field()
		_gl.queue_free()
		await tree.process_frame
		await tree.process_frame
	await _boot_game_loop()
	_gl.state = GameConst.GameStatus.MENU


func _freeze_engine_callbacks(p_root: Node) -> void:
	# 双跑确定性锚：冻结引擎回调通道，真实帧源=本套件手动 _physics_process。
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_engine_callbacks(c)


func _release_field() -> void:
	if _gl == null:
		return
	for e in _gl.spawner.active.duplicate():
		if is_instance_valid(e):
			(_gl.pools[&"enemy"] as EnemyPool).release(e)
	_gl.spawner.active.clear()
	var pool := _gl.pools[&"projectile"] as ProjectilePool
	for n in pool.active_projectiles().duplicate():
		if is_instance_valid(n):
			pool.release(n)


func _fixture_enemy_data(p_id: StringName, p_hp: float, p_r: float = 14.0) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.hp_base = p_hp
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = p_r
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _spawn_enemy(p_hp: float, p_pos: Vector2, p_r: float = 14.0) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.bucket_host = pool.bucket_host
	e.spawn(_fixture_enemy_data(&"r299_fs", p_hp, p_r), 1, 0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.global_position = p_pos
	e._ip_prev = p_pos                 # 定位后插值缓冲再同步（r233 同款——谓词开态恢复以 _ip_curr 为真位）
	e._ip_curr = p_pos
	_gl.spawner.active.append(e)
	return e


func _build_battle_a() -> void:
	# A 组构筑（r233 A 组同量级：敌 HP 60-90 保臂长内击杀成谱）
	_gl.player.global_position = Vector2(360.0, 1050.0)
	_gl.player._ip_prev = _gl.player.global_position
	_gl.player._ip_curr = _gl.player.global_position
	_gl.player.set("xp_need", 1.0e12)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	var w: WeaponBase = _gl.player.weapon_slots[0]
	if w == null:
		w = _gl.player.add_weapon(_gl.registry.get_weapon(&"W1_pistol"))
	if w != null:
		w.level = 3
	var gatling: WeaponBase = _gl.player.add_weapon(_gl.registry.get_weapon(&"W2_gatling"))
	if gatling != null:
		gatling.level = 2
	for row in range(4):
		for col in range(4):
			_spawn_enemy(60.0 + 10.0 * row,
				Vector2(160.0 + 130.0 * col, 320.0 + 110.0 * row))
	_gl.enemy_grid.rebuild(_gl.spawner.active)


func _tier_vector() -> Array:
	# 五联动消费点输出向量（同源谓词断言的采样面——A4/A8 口径的五参数）
	return [GameLoop.sim_hz_target(),
		GameLoop.sim_interp_effective(),
		DamagePipeline.settle_stale_frame_now(),
		DamagePipeline.dispatch_frame_cap_now(),
		DamagePipeline.stale_frame_window_now(),
		GameLoop.magnet_absorb_cap_now()]


# ── S 组：哨兵档语义（-4 完整 90 档形态 headless 注入可达） ──────────

func _test_s_sentinel_semantics() -> void:
	print("── S 组 哨兵档语义（-4=hz90+插值 ON+帽表/吸收帽 90 档全联动） ──")
	GameLoop.SIM_30HZ_ENABLED = false
	GameLoop.sim30_override = -4
	_check("S1 ①物理频率：-4 哨兵 headless 可达 sim_hz_target()==90",
		GameLoop.sim_hz_target() == 90, "hz=%d" % GameLoop.sim_hz_target())
	_check("S2 ②插值门 90 档开：sim_interp_effective()==true（-4）",
		GameLoop.sim_interp_effective(), "")
	GameLoop.SIM_30HZ_ENABLED = true
	GameLoop.sim30_override = -3
	_check("S3 ②插值门 30 档沿现状开：sim_interp_effective()==true（-3+ENABLED——同构替换行为零变化）",
		GameLoop.sim_interp_effective() and GameLoop.sim30_effective(), "")
	GameLoop.sim30_override = -1
	_check("S4 ②插值门 60 档关：-1 默认态与 -2 强制关均 false（headless 真值门=开箱现状）",
		not GameLoop.sim_interp_effective(), "")
	GameLoop.sim30_override = -2
	_check("S4b ②-2 强制关插值门 false", not GameLoop.sim_interp_effective(), "")
	# headless 渲染写门关：-4 下 _process 直调零写（合并门非 headless 子句承载）
	GameLoop.sim30_override = -4
	_freeze_engine_callbacks(_gl)
	var pos0: Vector2 = _gl.player.global_position
	_gl.player.global_position = pos0 + Vector2(41.0, 13.0)
	_gl._process(1.0 / 120.0)
	_check("S5 ②headless 渲染写门关：-4 下 _process 直调零写（DisplayServer 子句——哨兵差分）",
		_gl.player.global_position == pos0 + Vector2(41.0, 13.0), "")
	GameLoop.sim30_override = -4
	_check("S6 ⑦吸收帽=档位选表输出：16@90 档（秒值守恒 16×90==24×60）",
		GameLoop.magnet_absorb_cap_now() == 16, "cap=%d" % GameLoop.magnet_absorb_cap_now())
	# alpha 分母档位跟随（game_loop._ip_alpha_advance 单源 sim_hz_target——:728 消费点）
	GameLoop.sim30_override = -4
	_gl._ip_alpha_advance(0.0)              # 锁定 _ip_last_phys_frames（冻结帧源下此后走累计臂）
	_gl._ip_alpha_t = 0.5 / 90.0
	var alpha90: float = _gl._ip_alpha_advance(0.0)
	GameLoop.sim30_override = -1
	_gl._ip_alpha_advance(0.0)
	_gl._ip_alpha_t = 0.5 / 90.0
	var alpha60: float = _gl._ip_alpha_advance(0.0)
	_check("S7 ⑧alpha 分母档位跟随：t=0.5/90s → 0.5@90 档 vs 1/3@60 档（(0.5/90)/(1/60)=1/3——容差 1e-9）",
		absf(alpha90 - 0.5) < 1.0e-9 and absf(alpha60 - 1.0 / 3.0) < 1.0e-9,
		"a90=%.9f a60=%.9f" % [alpha90, alpha60])
	GameLoop.sim30_override = -4
	var v90 := _tier_vector()
	GameLoop.sim30_override = -3
	GameLoop.SIM_30HZ_ENABLED = true
	var v30 := _tier_vector()
	GameLoop.sim30_override = -1
	GameLoop.SIM_30HZ_ENABLED = false
	var v60 := _tier_vector()
	_check("S8 ⑧五联动同源（-4 全 90 档形态：90/开/18/32/45/16）",
		v90 == [90, true, 18, 32, 45, 16], str(v90))
	_check("S8b ⑧五联动同源（-3 沿 30 档现状：30/开/6/96/15/48）",
		v30 == [30, true, 6, 96, 15, 48], str(v30))
	_check("S8c ⑧五联动同源（-1 开箱现状：60/关/12/48/30/24）",
		v60 == [60, false, 12, 48, 30, 24], str(v60))
	GameLoop.sim30_override = -1


# ── W 组：白盒源扫描/守卫/降向热切 ─────────────────────────────────

func _test_w_whitebox() -> void:
	print("── W 组 白盒：三调用点源扫描 + 半频谓词 + 刷新率守卫 + 降向热切 ──")
	var gl_src := FileAccess.get_file_as_string(GL_SOURCE).replace("\r\n", "\n")
	var meta_src := FileAccess.get_file_as_string(META_SOURCE).replace("\r\n", "\n")
	# ③ 三插值门调用点消费 sim_interp_effective（:647/:803/:899——行号锚随源漂移，
	# 按调用点形态锁：恢复早退豁免子句/_process 合并门/物理帧入口恢复调用）
	var gate_restore := gl_src.find("if not sim_interp_effective() and sim30_override == -1:")
	var gate_process := gl_src.find("if sim_interp_effective() and DisplayServer.get_name() != \"headless\":")
	# 物理帧入口门：唯一调用点 `\n\t\t_ip_restore_pass()` 的紧邻前行门（行尾带改线注释——
	# rfind 就近回扫，不用整行精确拼写）
	var gate_entry_call := gl_src.find("\n\t\t_ip_restore_pass()")
	var gate_entry := gl_src.rfind("sim_interp_effective()", gate_entry_call)
	var total_calls := gl_src.count("sim_interp_effective()")   # 定义 1 处 + 调用 3 处
	_check("W1 ③三插值门调用点消费 sim_interp_effective（恢复早退豁免子句∧_process 合并门∧物理帧入口——三形态在场，总消费≥定义+3）",
		gate_restore >= 0 and gate_process >= 0 and gate_entry_call >= 0
			and gate_entry >= 0 and gate_entry_call - gate_entry < 200
			and total_calls >= 4,
		"restore@%d process@%d entry_gate@%d entry_call@%d calls=%d" % [gate_restore,
			gate_process, gate_entry, gate_entry_call, total_calls])
	# ④ 半频谓词白盒真值表（谓词零参读 OS mobile——运行期不可注入；主控已接受白盒+
	#    真机披露替代：模拟 mobile 输入沿谓词同构表达式求值 = mobile ∧ not sim30_effective）
	var half_def := gl_src.count("static func sim_subtick_half_rate()")
	var half_calls := gl_src.count("if sim_subtick_half_rate():")
	GameLoop.sim30_override = -4
	var sim30_90 := GameLoop.sim30_effective()
	GameLoop.sim30_override = -3
	GameLoop.SIM_30HZ_ENABLED = true
	var sim30_30 := GameLoop.sim30_effective()
	GameLoop.SIM_30HZ_ENABLED = false
	GameLoop.sim30_override = -1
	var half_runtime_headless := GameLoop.sim_subtick_half_rate()   # headless 真值=恒 false（披露）
	_check("W2 ④半频谓词白盒：定义单点∧三消费点（:1118/:1183/:4565 一处三消费）∧ 模拟 mobile∧90 档输入 true ∧ 30 档 false ∧ headless 运行期真值恒 false（真机披露项）",
		half_def == 1 and half_calls == 3
			and (true and not sim30_90) and not (true and not sim30_30)
			and half_runtime_headless == false,
		"def=%d calls=%d s30@90=%s s30@30=%s rt=%s" % [half_def, half_calls,
			str(sim30_90), str(sim30_30), str(half_runtime_headless)])
	# ⑤ 刷新率守卫：headless 真值路径（mobile 门 false）fps_cap 任意档+失效刷新后恒 60 档
	var guard_ok := true
	var guard_detail := ""
	for v in [60, 90, 120, 0]:
		Meta.set_setting("fps_cap", v)
		GameLoop.sim_refresh_profile()
		if GameLoop.sim_hz_target() != 60 or GameLoop.sim_interp_effective():
			guard_ok = false
			guard_detail += "cap%d→hz%d " % [v, GameLoop.sim_hz_target()]
	_check("W3 ⑤刷新率守卫：headless 真值路径 fps_cap 60/90/120/0 全档 90 档不可达（mobile 门——60Hz 屏/fps_cap=60 落 60 档零慢动作同门）",
		guard_ok, guard_detail)
	# ⑥ 降向热切源锁：settings_changed→_apply_fps_cap 调 sim_refresh_profile 后重应用
	#    Engine 键——禁直写 Engine 绕过档位缓存
	var i_maxfps := meta_src.find("Engine.max_fps = int(settings(\"fps_cap\"))")
	var i_refresh := meta_src.find("GameLoop.sim_refresh_profile()")
	var i_hz := meta_src.find("Engine.physics_ticks_per_second = GameLoop.sim_hz_target()")
	_check("W4 ⑥降向热切源锁：_apply_fps_cap 内 失效档位缓存→重应用物理频率 序列在场（mobile 门→max_fps→sim_refresh_profile→sim_hz_target 单点）",
		i_maxfps >= 0 and i_refresh > i_maxfps and i_hz > i_refresh
			and meta_src.count("Engine.physics_ticks_per_second = GameLoop.sim_hz_target()") == 1,
		"maxfps@%d refresh@%d hz@%d" % [i_maxfps, i_refresh, i_hz])
	_check("W4b ⑥禁直写 Engine 绕过档位缓存（meta_manager 无 90/30 字面频率直写）",
		not meta_src.contains("Engine.physics_ticks_per_second = 90")
			and not meta_src.contains("Engine.physics_ticks_per_second = 30"), "")
	# ⑥ 哨兵闭环：90 档形态 → 失效刷新+降 60 → 五消费点同降（真机 fps_cap 跨界降向的
	#    headless 模拟——mobile 分支桌面不可达，源锁 W4 承载真链）
	GameLoop.sim30_override = -4
	var pre := _tier_vector()
	GameLoop.sim_refresh_profile()
	var mid := _tier_vector()
	GameLoop.sim30_override = -1
	GameLoop.sim_refresh_profile()
	var post := _tier_vector()
	_check("W5 ⑥降向热切哨兵闭环：-4 五联动 90 档 → sim_refresh_profile 后仍 90（哨兵强制）→ 降 60+插值门关五消费点同源跟随",
		pre == [90, true, 18, 32, 45, 16] and mid == pre
			and post == [60, false, 12, 48, 30, 24],
		"pre=%s mid=%s post=%s" % [str(pre), str(mid), str(post)])
	GameLoop.sim30_override = -1


# ── C 组：帽表/窗口两族秒值守恒（从 60 档基准独立推导，容差 0） ──────

func _test_c_second_conservation() -> void:
	print("── C 组 帽表/窗口两族秒值守恒（60 档基准独立推导，容差 0） ──")
	# 60 档基准（-1 真值）与 90 档值（-4）各自读表；断言用秒值恒等式（÷步率/×步率），
	# 不复述实现值——60 侧即基线原值（48/96/12/48/30/24），恒等式锁死两族方向。
	GameLoop.sim30_override = -1
	var stale60 := DamagePipeline.settle_stale_frame_now()
	var window60 := DamagePipeline.stale_frame_window_now()
	var disp60 := DamagePipeline.dispatch_frame_cap_now()
	var magnet60 := GameLoop.magnet_absorb_cap_now()
	DamagePipeline.settle_budget_override = -3
	PerfGovernor.mode_override = 0
	PerfGovernor.tier_override = 2
	var bt2_60 := DamagePipeline._settle_cap_now()
	PerfGovernor.tier_override = 1
	var bt1_60 := DamagePipeline._settle_cap_now()
	GameLoop.sim30_override = -4
	var stale90 := DamagePipeline.settle_stale_frame_now()
	var window90 := DamagePipeline.stale_frame_window_now()
	var disp90 := DamagePipeline.dispatch_frame_cap_now()
	var magnet90 := GameLoop.magnet_absorb_cap_now()
	PerfGovernor.tier_override = 2
	var bt2_90 := DamagePipeline._settle_cap_now()
	PerfGovernor.tier_override = 1
	var bt1_90 := DamagePipeline._settle_cap_now()
	DamagePipeline.settle_budget_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	GameLoop.sim30_override = -1
	_check("C1 ⑨时间窗族 SETTLE_STALE 秒值守恒（v90/90==v60/60——0.2s，容差 0；禁单一 ÷1.5 错族）",
		float(stale90) / 90.0 == float(stale60) / 60.0,
		"%d/90 vs %d/60" % [stale90, stale60])
	_check("C2 ⑨时间窗族 STALE_FRAME_WINDOW 秒值守恒（v90/90==v60/60——0.5s，容差 0）",
		float(window90) / 90.0 == float(window60) / 60.0,
		"%d/90 vs %d/60" % [window90, window60])
	_check("C3 ⑨每帧帽族 SETTLE_BUDGET 每秒总量守恒（t1/t2：v90×90==v60×60——2880/5760/s，容差 0）",
		bt1_90 * 90 == bt1_60 * 60 and bt2_90 * 90 == bt2_60 * 60,
		"t1 %d×90 vs %d×60 / t2 %d×90 vs %d×60" % [bt1_90, bt1_60, bt2_90, bt2_60])
	_check("C4 ⑨每帧帽族 DISPATCH 每秒总量守恒（v90×90==v60×60——2880/s，容差 0）",
		disp90 * 90 == disp60 * 60, "%d×90 vs %d×60" % [disp90, disp60])
	_check("C5 ⑨每帧帽族 MAGNET_ABSORB 每秒总量守恒（v90×90==v60×60——1440/s，容差 0）",
		magnet90 * 90 == magnet60 * 60, "%d×90 vs %d×60" % [magnet90, magnet60])


# ── A 组：-4 90Hz 关核 vs 敌核开双臂逐位对拍（r233_equiv 孪生面方法论） ──

const VPROJ_A := 720.0                    # A 组脚本弹速（8px/步@90Hz）


func _clear_weapons() -> void:
	# A 组静场隔离：清空玩家武器（唯一伤害源=脚本弹；r233 pfast 空位判据同源）
	for i in range(_gl.player.weapon_slots.size()):
		_gl.player.weapon_slots[i] = null


func _spawn_bullet(p_pos: Vector2, p_vel: Vector2) -> ProjectileBase:
	# 最小参数域（r233_swept 同构）：pierce=999+长寿命+crit 0 → 命中不改弹道、值确定
	var params := {
		"velocity": p_vel, "lifetime": 9.0, "pierce": 999, "bounces": 0,
		"hitbox_radius": 6.0, "team": 0, "range": 0.0,
		"trait_stack": TraitStack.new(),
		"panel_snapshot": {"base_atk": 10.0, "flat_bonus": 0.0,
			"crit_rate": 0.0, "crit_mult": 2.0, "add_entries": []},
		"position": p_pos,
	}
	var pool := _gl.pools[&"projectile"] as ProjectilePool
	var proj := pool.acquire() as ProjectileBase
	proj.damage_pipeline = _gl.pipeline
	proj.enemy_grid = _gl.enemy_grid
	proj.pool = pool
	proj.spawn(params)
	return proj


func _run_twin_arm(p_native_on: bool) -> Dictionary:
	# 孪生臂（r233 A12-A14 方法论）：全新 GameLoop→冻结回调→-4 哨兵→静场（清武器+
	# 三移动敌+单脚本弹）→⑤敌段双臂（核开=EnemySimFacade.tick_playing / 核关=原
	# GDScript 反向循环）+弹 tick+派发 直驱——脱离整机跨 boot 墙钟熵面，逐位可比。
	# 敌核开关=FissionSim.NATIVE_SIM（boot 前置写+instance 整实例替换重登记——T1 注释口径）。
	FissionSim.NATIVE_SIM = p_native_on
	EnemySimFacade.instance = null
	await _release_loop_and_reboot()
	_freeze_engine_callbacks(_gl)
	var facade_on: bool = EnemySimFacade.has_facade()
	GameLoop.sim30_override = -4
	seed(20261118)
	_gl.state = GameConst.GameStatus.PLAYING
	_clear_weapons()
	for i in range(3):
		_spawn_enemy(1.0e12, Vector2(360.0, 700.0 - 60.0 * float(i)), 12.0)
	_set_fixture_speed(90.0)
	_gl.enemy_grid.rebuild(_gl.spawner.active)
	var b := _spawn_bullet(Vector2(360.0, 850.0), Vector2(0.0, -VPROJ_A))
	var rec := {"native_on": facade_on, "epos": [], "dmg": [], "deaths": 0, "rng": []}
	var spy: Array = []
	var cb := func(r: DamageResult) -> void:
		spy.append([int(r.target_uid), float(r.final_value)])
	EventBus.damage_resolved.connect(cb)
	var pool := _gl.pools[&"projectile"] as ProjectilePool
	for i in range(120):                 # 1.33s@90Hz——弹过三敌命中带后离场
		spy.clear()
		if EnemySimFacade.has_facade():
			EnemySimFacade.instance.tick_playing(_gl, DT90)
		else:
			var eidx := _gl.spawner.active.size() - 1
			while eidx >= 0:
				var en := _gl.spawner.active[eidx] as Enemy
				if is_instance_valid(en):
					en.tick(DT90)
				eidx -= 1
		if b._live:
			_gl._tick_one_pool(pool, DT90)
			_gl.pipeline.call(&"dispatch_resolved_frame")
		var frame_pos: Array = []
		var ord_map: Dictionary = {}
		for e in _gl.spawner.active:
			if is_instance_valid(e):
				var k := int((e as Enemy).uid)
				if not ord_map.has(k):
					ord_map[k] = ord_map.size()
				frame_pos.append([ord_map[k],
					(e as Enemy).global_position.x, (e as Enemy).global_position.y])
		rec["epos"].append(frame_pos)
		if spy.size() > 0:
			rec["dmg"].append(spy.duplicate(true))
		if facade_on and EnemySimFacade.instance != null:
			rec["deaths"] += EnemySimFacade.instance.deaths_last_step().size()
	rec["rng"] = [randf(), randf(), randi()]
	EventBus.damage_resolved.disconnect(cb)
	_gl.state = GameConst.GameStatus.MENU
	_release_field()
	return rec


func _set_fixture_speed(p_spd: float) -> void:
	# A 组敌移速注入口（fixture spd_base=0 兜底改写——移动面让核步进非平凡）
	for e in _gl.spawner.active:
		if is_instance_valid(e):
			(e as Enemy).set("spd_base", p_spd)


func _canon_events(p_frames: Array) -> Array:
	# 命中序序数化（uid 首见→序数——对 uid 分配器进程级偏移不敏感）
	var out: Array = []
	var map: Dictionary = {}
	for fr in p_frames:
		var row: Array = []
		for ev in fr:
			var k := int(ev[0])
			if not map.has(k):
				map[k] = map.size()
			row.append([map[k], ev[1]])
		out.append(row)
	return out


func _test_a_dual_arm() -> void:
	print("── A 组 -4 90Hz 孪生双臂对拍（敌核关 vs 敌核开——逐位容差 0） ──")
	var native_avail: bool = FissionSim.native_available()
	_check("A1 敌核门面在场（fission_sim NATIVE_SIM 开关 + FissionSimCore 扩展可用——space_grid 先例双臂前提）",
		native_avail and FileAccess.file_exists(FACADE_PATH),
		"avail=%s facade_file=%s" % [str(native_avail),
			str(FileAccess.file_exists(FACADE_PATH))])
	if not native_avail:
		FissionSim.NATIVE_SIM = false
		EnemySimFacade.instance = null
		return                          # 双臂前提缺席——其余臂跳过（A1 已红如实计数）
	var arm_off := await _run_twin_arm(false)
	var arm_on := await _run_twin_arm(true)
	FissionSim.NATIVE_SIM = false
	EnemySimFacade.instance = null
	var ev_off := _canon_events(arm_off["dmg"])
	var ev_on := _canon_events(arm_on["dmg"])
	_check("A2 双臂非平凡（敌在场 ∧ 命中事件>0 ∧ 开臂门面真开/关臂真关——空对拍防假绿）",
		(arm_off["epos"][0] as Array).size() == 3 and ev_off.size() > 0
			and ev_on.size() > 0 and bool(arm_on["native_on"])
			and not bool(arm_off["native_on"]),
		"enemies=%d ev=%d/%d on=%s/%s" % [(arm_off["epos"][0] as Array).size(),
			ev_off.size(), ev_on.size(),
			str(arm_off["native_on"]), str(arm_on["native_on"])])
	_check("A3 敌逐帧位置逐位全等（120 步 dt=1/90 孪生直驱——关核 vs 敌核开，容差 0）",
		str(arm_off["epos"]) == str(arm_on["epos"]),
		"%d vs %d 帧" % [arm_off["epos"].size(), arm_on["epos"].size()])
	_check("A4 命中(序数,值)序列逐位全等（容差 0——RNG 消费序等价的行为断面）",
		str(ev_off) == str(ev_on), "ev=%d/%d" % [ev_off.size(), ev_on.size()])
	_check("A5 RNG 消费序全等（驱动后全局 RNG 探针 randf×2+randi×1 逐位——容差 0）",
		str(arm_off["rng"]) == str(arm_on["rng"]),
		"%s vs %s" % [str(arm_off["rng"]), str(arm_on["rng"])])
	_check("A6 死亡面零差异（双臂 kills 恒等 0 ∧ 门面死亡批合计恒等——1e12 HP 敌无死亡=双臂同基线）",
		int(arm_off["deaths"]) == int(arm_on["deaths"]),
		"%d vs %d" % [int(arm_off["deaths"]), int(arm_on["deaths"])])


# ── 收尾 ──────────────────────────────────────────────────────────

func _cleanup() -> void:
	GameLoop.SIM_30HZ_ENABLED = false
	GameLoop.sim30_override = -1
	DamagePipeline.settle_budget_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	Meta._settings = _saved_settings.duplicate()
	Meta._save()
	_release_field()
	_check("套件总项数（EXPECTED=%d——R231 假绿教训）" % EXPECTED_TOTAL,
		_pass + _fail == EXPECTED_TOTAL, "实=%d" % (_pass + _fail))
	_gl.state = GameConst.GameStatus.MENU
	DebugStats.set_process(true)
	PerfGovernor.set_process(true)
	if _gl != null:
		_gl.queue_free()
		await tree.process_frame
