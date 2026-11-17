# tests/qa_r297_pace_pressure_cases.gd（R297 T2 用例体——运行时加载）
# 口径：A xp 曲线 power 1.55（balance 真源+裸 Player 读口+改前比值锚）
#      B 溢出批 3:1 收敛（同步巨批入口 12 级→4 卡 + 真链分帧消化 floor(批/3)）
#      C 无尽压力基线（floor 档公式锚 + 无表构波端到端 entry.pressure + w≤40 无注入）
#      D 构筑强度感知 HP 乘区（set_player 注入/无注入回归/g 锚点/单调/端到端 tick）
#      E 装配链（game_loop 装配点 set_player 到位 + 读口与真 player 同式）
#      F AFF_AREA 单源（R298 债②：武器侧 add_size 折算唯一口，弹侧 ON_SPAWN 零写）
# 真链段 Meta 盘档值全程动态比对（R270 盘档毒先例——不硬编码绝对值）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const PLAYER_SCRIPT := "res://scripts/entities/player/player.gd"

var _pass := 0
var _fail := 0


func _check(p_name: String, p_ok: bool, p_detail: String) -> void:
	if p_ok:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func fail_count() -> int:
	return _fail


func _make_g_stub(p_g: float) -> Object:
	# 动态桩：global_atk_pct() 返回定值（spawner 消费侧 has_method 守卫——不检类型）
	var s := GDScript.new()
	s.source_code = "extends RefCounted\nvar g_val := %f\nfunc global_atk_pct() -> float:\n\treturn g_val\n" % p_g
	s.reload()
	var o := RefCounted.new()
	o.set_script(s)
	return o


func _make_enemy_data(p_id: String, p_hp: float) -> EnemyData:
	var d := EnemyData.new()
	d.id = StringName(p_id)
	d.display_name = p_id
	d.hp_base = p_hp
	d.spd_base = 75.0
	d.dmg_base = 8.0
	d.exp_base = 3.0
	d.tp_cost = 1.0
	d.hitbox_r = 14.0
	return d


# ══ A 组：xp 曲线 power 1.55 ═════════════════════════════════════
func _test_a_xp_curve() -> void:
	print("── A xp 曲线（power 1.4→1.55 / 通胀 1.085→1.07） ──")
	_check("a1 balance 真源：xp_curve.power==1.55",
		absf(float(GameConfig.balance.xp_curve.get("power", 0.0)) - 1.55) <= 0.0001,
		"power=%s" % str(GameConfig.balance.xp_curve))
	_check("a2 balance 真源：exp_inflation_per_wave==1.07",
		absf(float(GameConfig.balance.exp_inflation_per_wave) - 1.07) <= 0.0001,
		"infl=%s" % str(GameConfig.balance.exp_inflation_per_wave))
	var pl: Object = (load(PLAYER_SCRIPT) as GDScript).new()
	var need30: float = float(pl.call(&"_xp_need_for", 30))
	var need50: float = float(pl.call(&"_xp_need_for", 50))
	var base: float = float(GameConfig.balance.xp_curve.get("base", 14.0))
	_check("a3 _xp_need_for(30)=14×30^1.55（消费侧数据驱动零代码）",
		absf(need30 - base * pow(30.0, 1.55)) <= 0.01,
		"got=%.2f want=%.2f" % [need30, base * pow(30.0, 1.55)])
	_check("a4 lv30 升级需 xp 为改前 ×1.67（30^0.15=1.666）",
		absf(need30 / (base * pow(30.0, 1.4)) - 1.6657) <= 0.01,
		"ratio=%.4f" % (need30 / (base * pow(30.0, 1.4))))
	_check("a5 lv50 升级需 xp 为改前 ×1.80（50^0.15=1.798）",
		absf(need50 / (base * pow(50.0, 1.4)) - 1.7982) <= 0.01,
		"ratio=%.4f" % (need50 / (base * pow(50.0, 1.4))))
	_check("a6 曲线形状锚：need(30)/need(10)=3^1.55≈5.49",
		absf(need30 / float(pl.call(&"_xp_need_for", 10)) - pow(3.0, 1.55)) <= 0.01,
		"ratio=%.4f" % (need30 / float(pl.call(&"_xp_need_for", 10))))


# ══ B 组：溢出批 3:1 收敛 ═════════════════════════════════════════
func _test_b_overflow_3to1(p_gl) -> void:
	print("── B 溢出批卡产 3:1（每 3 个溢出级 1 张卡） ──")
	# b1 同步巨批入口（测试路径）：12 级 → 恰 4 次抽卡
	var dealt0: int = int(p_gl.get("merged_overflow_cards_dealt"))
	p_gl.call(&"_apply_merged_level_ups", 12)
	var dealt_sync: int = int(p_gl.get("merged_overflow_cards_dealt")) - dealt0
	_check("b1 同步巨批入口：12 级溢出批恰 4 次抽卡（12/3）",
		dealt_sync == 4, "dealt=%d" % dealt_sync)
	# b2 真链：巨额 xp 连升 → 收口 → 分帧消化 → floor(批级数/3) 张卡
	p_gl.set("pending_level_ups", 0)
	p_gl.set("merged_overflow_level_ups", 0)
	p_gl.player.gain_xp(1.0e6)
	p_gl.call(&"_consume_deferred_level_open")
	var ui = p_gl.get("card_select_ui")
	var choose_guard := 0
	while bool(ui.get("is_open")) and choose_guard < 50:
		ui.call(&"choose", 0)
		choose_guard += 1
	var merged0: int = int(p_gl.get("merged_overflow_level_ups"))
	var draining0: bool = bool(p_gl.get("_merged_overflow_draining"))
	var dealt1: int = int(p_gl.get("merged_overflow_cards_dealt"))
	var tick_guard := 0
	while int(p_gl.get("merged_overflow_level_ups")) > 0 and tick_guard < 20000:
		p_gl.call(&"_tick_merged_overflow")
		tick_guard += 1
	var drained: int = int(p_gl.get("merged_overflow_level_ups"))
	var dealt_chain: int = int(p_gl.get("merged_overflow_cards_dealt")) - dealt1
	_check("b2 真链前置：连升溢出批挂起（merged=%d>0，draining）" % merged0,
		merged0 > 0 and draining0, "merged=%d draining=%s" % [merged0, str(draining0)])
	_check("b3 真链消化：抽卡数=批级数/3（3:1 收敛，floor）",
		drained == 0 and dealt_chain == int(float(merged0) / 3.0),
		"merged0=%d dealt=%d drained=%d" % [merged0, dealt_chain, drained])
	_check("b4 批清零端点：draining 复位",
		not bool(p_gl.get("_merged_overflow_draining")), "")


# ══ C 组：无尽压力基线 ════════════════════════════════════════════
func _test_c_endless_pressure(p_gl, p_tree) -> void:
	print("── C 无尽压力（w>40：1.5×1.15^floor((w−40)/5)） ──")
	var director := WaveDirector.new()
	var sp := EnemySpawner.new()
	p_tree.root.add_child(sp)
	director.wave_table = null                     # 无表 → 公式回退（锚点口径）
	director.registry = p_gl.registry
	director.spawner = sp
	# c1 公式锚点（M2 定案口径：w41-44 档 1.5 / w45-49 档 1.725 / w60 档 2.6235）
	var anchors := {41: 1.5, 45: 1.725, 46: 1.725, 60: 2.6235}
	for w: int in anchors:
		var got: float = float(director.call(&"_endless_pressure_for", w))
		_check("c1 _endless_pressure_for(%d)=%.4f（±0.01）" % [w, float(anchors[w])],
			absf(got - float(anchors[w])) <= 0.01, "got=%.4f" % got)
	# c2 w≤40 恒 1.0（无注入哨兵）
	var no_pressure_waves := [1, 39, 40]
	for w: int in no_pressure_waves:
		_check("c2 w=%d 无尽压力恒 1.0（w≤40 不注入）" % w,
			is_equal_approx(float(director.call(&"_endless_pressure_for", w)), 1.0), "")
	# c3-c6 端到端：start_wave → spawn_queue entry 实际携带 pressure
	var wave_expect := {41: 1.5, 45: 1.725, 46: 1.725, 61: 2.6235}
	for w: int in wave_expect:
		sp.spawn_queue.clear()
		director.start_wave(w)
		var queued: int = sp.queue_count()
		var all_tagged := queued > 0
		for entry: Dictionary in sp.spawn_queue:
			if absf(float(entry.get("pressure", 0.0)) - float(wave_expect[w])) > 0.01:
				all_tagged = false
		_check("c3 w=%d 构波全 entry pressure=%.4f（含 R188 钳乘区时取 max 融合）" % [w, float(wave_expect[w])],
			all_tagged, "queued=%d" % queued)
	# c7 w≤40 构波无 pressure 键（端到端）
	for w: int in [1, 39]:
		sp.spawn_queue.clear()
		director.start_wave(w)
		var any_pressure := false
		for entry: Dictionary in sp.spawn_queue:
			if entry.has("pressure"):
				any_pressure = true
		_check("c4 w=%d 构波 entry 零 pressure 键（w≤40 无注入）" % w,
			sp.queue_count() > 0 and not any_pressure, "queued=%d" % sp.queue_count())
	# c8-c10（R298 债①）：Boss 本体/伴随流水两口压力键——无表回退路构波早退空表 →
	# start_wave 后队列仅 Boss 一只；tick 推 2.6s（伴随间隔 2.5s）补伴随一只。
	# sp 无 pool → spawner.tick 出队口早退队列保形；registry 注入防 Boss entry 被悬空丢弃。
	sp.registry = p_gl.registry
	var boss_wave_expect := {50: 1.9838, 60: 2.6235}   # 1.5×1.15^2 / 1.5×1.15^4
	for w: int in boss_wave_expect:
		sp.spawn_queue.clear()
		director.start_wave(w)
		var boss_ok := sp.queue_count() == 1 \
			and absf(float(sp.spawn_queue[0].get("pressure", 0.0)) - float(boss_wave_expect[w])) <= 0.01
		_check("c8 w=%d Boss 本体入队且 pressure=%.4f（_spawn_boss 口）" % [w, float(boss_wave_expect[w])],
			boss_ok, "queued=%d pressure=%s" % [sp.queue_count(),
				str(sp.spawn_queue[0].get("pressure", null)) if sp.queue_count() > 0 else "-"])
		director.tick(2.6)
		var comp_ok := sp.queue_count() == 2 \
			and absf(float(sp.spawn_queue[1].get("pressure", 0.0)) - float(boss_wave_expect[w])) <= 0.01
		_check("c9 w=%d 伴随流水入队且 pressure=%.4f（tick 口）" % [w, float(boss_wave_expect[w])],
			comp_ok, "queued=%d pressure=%s" % [sp.queue_count(),
				str(sp.spawn_queue[1].get("pressure", null)) if sp.queue_count() > 1 else "-"])
	sp.spawn_queue.clear()
	director.start_wave(10)
	var boss10_keyless := sp.queue_count() == 1 and not sp.spawn_queue[0].has("pressure")
	director.tick(2.6)
	var comp10_keyless := sp.queue_count() == 2 and not sp.spawn_queue[1].has("pressure")
	_check("c10 w10 Boss+伴随零 pressure 键（w≤40 恒 1.0 不注键，c7 语义两口保持）",
		boss10_keyless and comp10_keyless, "queued=%d" % sp.queue_count())
	sp.free()
	director.free()


# ══ D 组：构筑强度感知 HP 乘区 ═══════════════════════════════════
func _test_d_sense_mult(p_gl, p_tree) -> void:
	print("── D 构筑强度感知（HP ×(1+0.6×ln(1+g))，只乘 HP 不乘攻） ──")
	var sp := EnemySpawner.new()
	p_tree.root.add_child(sp)
	sp.pool = p_gl.pools[&"enemy"]
	# d1 无注入回归门：乘区 1.0 直通
	_check("d1 无 player 注入：_sense_hp_mult==1.0（回归门）",
		is_equal_approx(float(sp.call(&"_sense_hp_mult")), 1.0), "")
	# d2/d3/d4 桩锚点 + 单调
	var stub := _make_g_stub(0.0)
	sp.call(&"set_player", stub)
	_check("d2 g=0：乘区恒 1.0（回归门）",
		is_equal_approx(float(sp.call(&"_sense_hp_mult")), 1.0), "")
	var g_points := [0.5, 2.0, 10.0]
	var mult_points: Array[float] = []
	for g: float in g_points:
		stub.set("g_val", g)
		var m: float = float(sp.call(&"_sense_hp_mult"))
		mult_points.append(m)
	_check("d3 g=2.0：乘区=1+0.6×ln3≈1.659（±1%）",
		absf(mult_points[1] - 1.6592) <= 0.017, "got=%.4f" % mult_points[1])
	_check("d4 单调增（g 0.5→2→10：1.242<1.659<2.440）",
		mult_points[0] < mult_points[1] and mult_points[1] < mult_points[2]
			and absf(mult_points[0] - 1.2425) <= 0.013 and absf(mult_points[2] - 2.4396) <= 0.025,
		"mults=%s" % str(mult_points))
	# d5 端到端 tick：同波同难度下 g=2.0 敌 max_hp≈1.66×基线（±3%）
	var ed := _make_enemy_data("E_R297_SENSE", 100.0)
	sp.call(&"set_player", null)                  # 基线轮：无注入
	sp.enqueue({"data": ed, "wave": 5, "tags": 0})
	sp.tick(0.016, null)
	var base_hp := 0.0
	if not sp.active.is_empty():
		base_hp = float((sp.active[0] as Enemy).max_hp)
		sp.on_enemy_killed(sp.active[0])
	stub.set("g_val", 2.0)
	sp.call(&"set_player", stub)                 # 增强轮：g=2.0
	sp.enqueue({"data": ed, "wave": 5, "tags": 0})
	sp.tick(0.016, null)
	var boosted_hp := 0.0
	if not sp.active.is_empty():
		boosted_hp = float((sp.active[0] as Enemy).max_hp)
		sp.on_enemy_killed(sp.active[0])
	var ratio := boosted_hp / base_hp if base_hp > 0.0 else 0.0
	_check("d5 端到端：g=2.0 敌 max_hp≈1.66×基线（±3%）",
		base_hp > 0.0 and boosted_hp > 0.0 and absf(ratio - 1.6592) <= 0.05,
		"base=%.1f boosted=%.1f ratio=%.4f" % [base_hp, boosted_hp, ratio])
	# d6 弱引用守卫：注入的临时对象释放后（无强引用）乘区回 1.0
	sp.call(&"set_player", _make_g_stub(2.0))     # 临时对象：本行后无强引用 → 弱引用悬空
	_check("d6 弱引用悬空：乘区回 1.0（守卫有效性）",
		is_equal_approx(float(sp.call(&"_sense_hp_mult")), 1.0), "")
	sp.call(&"set_player", null)
	_check("d6b 置空注入：乘区回 1.0",
		is_equal_approx(float(sp.call(&"_sense_hp_mult")), 1.0), "")
	sp.free()


# ══ E 组：装配链 ══════════════════════════════════════════════════
func _test_e_wiring(p_gl) -> void:
	print("── E 装配链（game_loop 装配点 set_player 注入） ──")
	_check("e1 gl.spawner 持 player 弱引用（C6 注入路径）",
		p_gl.spawner.get("_player_ref") != null, "")
	var expect := 1.0 + 0.6 * log(1.0 + maxf(float(p_gl.player.call(&"global_atk_pct")), 0.0))
	_check("e2 gl.spawner 感知乘区=1+0.6×ln(1+player.global_atk_pct())（同式动态比对）",
		absf(float(p_gl.spawner.call(&"_sense_hp_mult")) - expect) <= 0.001,
		"got=%.4f expect=%.4f" % [float(p_gl.spawner.call(&"_sense_hp_mult")), expect])


# ══ F 组：AFF_AREA 单源（R298 债②） ═══════════════════════════════
func _test_f_aff_area_single_source(p_gl) -> void:
	print("── F AFF_AREA 单源（effective_radius=hitbox_r×武器侧折算单乘） ──")
	var w0: WeaponBase = p_gl.player.weapon_slots[0]
	var hitbox0: float = float(w0.data.hitbox_r)
	# 隔离载体：B 组真链抽卡会给 w0 预挂随机品级 AFF_AREA（层值/层位随盘档漂移），
	# 「3 层满层」逐位断言在干净栈上做（w0 只读 hitbox 常数）
	var w: WeaponBase = WeaponBase.new()
	w.trait_stack = TraitStack.new()
	var td: TraitData = p_gl.registry.get_trait(&"AFF_AREA")
	for i in range(3):
		w.attach_trait(td)
	var mounted: TraitBase = null
	for m in w.trait_stack.traits:
		if m.data != null and m.data.id == td.id:
			mounted = m
			break
	# 满层 ×1.6 质变乘区直置（MechanicGate 门态随盘档漂移——口径断言对乘区本身，
	# 与真实 attach 达层触发路径等价：value_mult=1.6 + 世代失效）
	mounted.value_mult = 1.6
	w.trait_stack.bump_runtime_generation()
	var fold3: float = float(w.call(&"_proj_size_mult"))
	_check("f1 武器侧折算：3 层满层 add_size=0.15×3×1.6 → ×1.72（±1e-6）",
		absf(fold3 - 1.72) <= 1e-6, "fold=%.6f" % fold3)
	# 超 stack_max 层 layer_weight w=1/(1+0.35×(i−3))：第 4/5 层 1/1.35 / 1/1.7
	w.attach_trait(td)
	w.attach_trait(td)
	var fold5: float = float(w.call(&"_proj_size_mult"))
	var expect5 := 1.0 + 0.15 * 1.6 * (3.0 + 1.0 / 1.35 + 1.0 / 1.7)
	_check("f2 layer_weight 折算：5 层（3 全额+2 递减）×%.6f（±1e-4）" % expect5,
		absf(fold5 - expect5) <= 1e-4, "fold=%.6f" % fold5)
	# 弹侧 ON_SPAWN：ADD 池不再写 size_mult（旧双消费路径已删，R298 债②）
	var proj := ProjectileBase.new()
	proj.hitbox_radius = hitbox0 * fold3
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_SPAWN
	tctx.projectile = proj
	TraitEffect.resolve(&"EF_SIZE").handle(mounted, tctx)
	_check("f3 弹侧 ON_SPAWN 零写：size_mult==1.0（ADD 池弹侧通道退役）",
		is_equal_approx(proj.size_mult, 1.0), "size_mult=%.6f" % proj.size_mult)
	_check("f4 单乘口径：effective_radius=hitbox_r×1.72=%.4f（±1e-6，旧双乘口径 %.4f 不复现）"
		% [hitbox0 * 1.72, hitbox0 * fold3 * 1.45],
		absf(proj.effective_radius() - hitbox0 * 1.72) <= 1e-6,
		"er=%.6f" % proj.effective_radius())
	proj.free()
	w.free()


# 盘档卫生（qa_r263_gift 同款档字节面）：headless 共享 meta_save_test.cfg，
# 真链跑局的自动落盘（图鉴/成就/纪录）不外溢给后续套件——首尾档字节还原。
var _had_save := false
var _save_text := ""


func _snap_save() -> void:
	var sp := Meta.save_path()
	_had_save = FileAccess.file_exists(sp)
	if _had_save:
		_save_text = FileAccess.get_file_as_string(sp)


func _restore_save() -> void:
	var sp := Meta.save_path()
	if _had_save:
		var f := FileAccess.open(sp, FileAccess.WRITE)
		if f != null:
			f.store_string(_save_text)
			f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(sp))


func run(p_tree) -> void:
	_snap_save()
	var main: Node = load(MAIN_SCENE).instantiate()
	p_tree.root.add_child(main)
	await p_tree.process_frame
	await p_tree.process_frame
	var gl: GameLoop = null
	for c in p_tree.root.get_children():
		if c is GameLoop:
			gl = c
			break
	if gl == null:
		print("FAIL | GameLoop 未就位")
		_fail += 1
	else:
		_test_a_xp_curve()
		gl.call(&"start_run")
		await p_tree.process_frame
		_test_b_overflow_3to1(gl)
		_test_c_endless_pressure(gl, p_tree)
		_test_d_sense_mult(gl, p_tree)
		_test_e_wiring(gl)
		_test_f_aff_area_single_source(gl)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_restore_save()
