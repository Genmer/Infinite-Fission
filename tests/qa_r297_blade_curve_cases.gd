# tests/qa_r297_blade_curve_cases.gd — R297 T4 砍刀曲线用例体（由 qa_r297_blade_curve.gd 入口加载）。
# 契约锚点全集见入口文件头注释；存量对照（改前值）随断言注记。
extends RefCounted

const DT := 1.0 / 120.0
const MAIN_SCENE := "res://scenes/main.tscn"
const EXPECTED_TOTAL := 26

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null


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


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_snap_save()
	seed(42)
	_boot_game_loop()
	_group_a_link_fold()
	_group_b_size_axis()
	_group_c_range_softmult()
	_group_d_giant_soft()
	_group_e_crit_mass()
	_group_f_arc_visual_cap()
	_group_g_bounce_anchor()
	_group_h_phantom_cap()
	_teardown_game_loop()
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	_check_total()
	_restore_save()


func _check_total() -> void:
	# ⑫ 套件总项数（R231 假绿教训——+1 = 本条自恰断言自身）
	_check("⑫ 套件总项数（EXPECTED=%d）" % EXPECTED_TOTAL,
		_pass + _fail + 1 == EXPECTED_TOTAL, "实得 %d" % (_pass + _fail + 1))


func fail_count() -> int:
	return _fail


func _boot_game_loop() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "GameLoopR297BladeCurve"
	tree.get_root().add_child(_gl)
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl.start_run()
	_gl.player.set("max_hp", 1000000.0)
	_gl.player.set("hp", 1000000.0)
	_gl.player.set("unlocked_slots", 5)


func _teardown_game_loop() -> void:
	tree.paused = false
	RunSave.clear()
	Meta.set_run_map(&"")
	if _gl != null:
		_gl.free()
		_gl = null


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s %s" % [p_name, p_detail])
		print("FAIL | %s | %s" % [p_name, p_detail])


# ── 夹具 ─────────────────────────────────────────────────────────
func _standalone(p_id: StringName) -> OrbitWeapon:
	# 独立武器实例（r196_growth 先例：不进玩家槽，参数面直读；不 tick 不索敌）
	var w := OrbitWeapon.new()
	tree.root.add_child(w)
	w.setup(_gl.registry.get_weapon(p_id), null, {})
	return w


func _gold_trait(p_id: StringName, p_value: float) -> TraitData:
	# 金卡复制（weapon_orbit_cases 先例：duplicate + rarity 3 + value=白×2.6）
	var t: TraitData = (_gl.registry.get_trait(p_id) as TraitData).duplicate()
	t.rarity = 3
	t.value = p_value
	return t


func _dispose(p_w: Node) -> void:
	if p_w != null and is_instance_valid(p_w):
		p_w.queue_free()


# ── A 组：数量轴折算表（_orbit_link_capped） ──────────────────────
func _group_a_link_fold() -> void:
	print("── A 组：谐振轨道折算表（数量轴次线性） ──")
	var w9 := _standalone(&"W9_arc_slash")
	# 金 3.77：L1/2/3/6 = 4/8/10/16（round 4×min(L,2) + ceil 1.885=2×溢出；改前线性
	# L3=12 直触 16 帽——L6 线性 24 同触帽，折算表把触帽点推到 L6 整）
	var gold := _gold_trait(&"MEC_ORBIT_LINK", 1.45 * 2.6)
	var pts_ok := true
	for spec in [[1, 4], [2, 8], [3, 10], [6, 16]]:
		var w := _standalone(&"W9_arc_slash")
		for i in range(int(spec[0])):
			w.attach_trait(gold)
		if w._orbit_link_capped() != int(spec[1]):
			pts_ok = false
		_dispose(w)
	_check("A1 折算表金卡（v=3.77）L1/L2/L3/L6 = 4/8/10/16（逐点）", pts_ok)
	# 白 1.45：L12 = 1×2 + 1×10 = 12（ceil 0.725=1；改前线性 round 1.45=1×12=12 同值
	# ——白卡全层零位移，折算表只削金卡梯）
	var white: TraitData = _gl.registry.get_trait(&"MEC_ORBIT_LINK")
	for i in range(12):
		w9.attach_trait(white)
	_check("A2 折算表白卡（v=1.45）L12 = 12（白卡全层零位移）",
		w9._orbit_link_capped() == 12, "got=%d" % w9._orbit_link_capped())
	_dispose(w9)
	# live：W9 基 1 + 金 L6 16 = 17 → orbit_field 实例帽 16（orbs≤16 恒成立）
	var wl := _standalone(&"W9_arc_slash")
	wl._ensure_orbit_field()
	for i in range(6):
		wl.attach_trait(gold)
	_check("A3 live orbs 帽：金 L6 基1+16=17 → 实例帽 16（模拟满额）",
		wl.orbit_field != null and wl.orbit_field.orbs == 16,
		"orbs=%d" % (wl.orbit_field.orbs if wl.orbit_field != null else -1))
	# live 白 ×2 → 基1+2=3（weapon_orbit_cases ⑤ 存量口径零位移）
	var ww := _standalone(&"W9_arc_slash")
	ww._ensure_orbit_field()
	ww.attach_trait(white)
	ww.attach_trait(white)
	_check("A4 live 白 ×2 → 3 刀（存量口径零位移）",
		ww.orbit_field != null and ww.orbit_field.orbs == 3,
		"orbs=%d" % (ww.orbit_field.orbs if ww.orbit_field != null else -1))
	# B 组复用：极端构筑（16 刀）视觉实体刀 = 10
	_check("A5 实体刀子集：orbs=16 → 视觉实体刀 = 10（模拟 orbs 仍 16）",
		wl.orbit_field != null and wl.orbit_field.orbs == 16
			and OrbitField.visual_knife_draw_count(wl.orbit_field.orbs) == 10,
		"orbs=%d draw=%d" % [wl.orbit_field.orbs if wl.orbit_field != null else -1,
			OrbitField.visual_knife_draw_count(wl.orbit_field.orbs
				if wl.orbit_field != null else 0)])
	_dispose(wl)
	_dispose(ww)


# ── B 组：尺寸轴（knife_scale 次线性 + 视觉帽读回） ───────────────
func _group_b_size_axis() -> void:
	print("── B 组：巨刃刀体尺寸次线性 + 视觉帽 ──")
	var gold := _gold_trait(&"MEC_GIANT_BLADE", 0.25 * 2.6)
	var w := _standalone(&"W9_arc_slash")
	var got := {}
	for spec in [[2, 2.3], [8, 4.25], [12, 5.55]]:
		var wk := _standalone(&"W9_arc_slash")
		for i in range(int(spec[0])):
			wk.attach_trait(gold)
		got[int(spec[0])] = float(wk._orbit_params()["knife_scale"])
		_dispose(wk)
	_check("B1 knife_scale 金（v=0.65）L2=2.3 / L8=4.25 / L12=5.55（改前线性 L12=8.8）",
		absf(got[2] - 2.3) < 0.001 and absf(got[8] - 4.25) < 0.001
			and absf(got[12] - 5.55) < 0.001,
		"L2=%.3f L8=%.3f L12=%.3f" % [float(got[2]), float(got[8]), float(got[12])])
	w.attach_trait(_gl.registry.get_trait(&"MEC_GIANT_BLADE"))
	_check("B2 knife_scale 白（v=0.25）L1 = 1.25（存量零位移——前 2 层全额）",
		absf(float(w._orbit_params()["knife_scale"]) - 1.25) < 0.001,
		"s=%.3f" % float(w._orbit_params()["knife_scale"]))
	_dispose(w)
	# 视觉帽读回（wolf_blade_len/w 静态单源——消费侧 minf(scale, 2.4)）
	var base16 := OrbitField.wolf_blade_base(16.0)
	_check("B3 wolf_blade_len 超帽（scale=8.8）== base×1.05×2.4（视觉帽生效）",
		absf(OrbitField.wolf_blade_len(16.0, 0.0, 8.8) - base16 * 1.05 * 2.4) < 0.001,
		"len=%.2f want=%.2f" % [OrbitField.wolf_blade_len(16.0, 0.0, 8.8), base16 * 1.05 * 2.4])
	_check("B4 wolf_blade_len 超帽 + punch（scale=5.55, punch=1）== base×1.27×2.4",
		absf(OrbitField.wolf_blade_len(16.0, 1.0, 5.55) - base16 * 1.27 * 2.4) < 0.001,
		"len=%.2f want=%.2f" % [OrbitField.wolf_blade_len(16.0, 1.0, 5.55), base16 * 1.27 * 2.4])
	_check("B5 wolf_blade_len 帽下直通（scale=2.0）== base×1.05×2.0（数值轴不削）",
		absf(OrbitField.wolf_blade_len(16.0, 0.0, 2.0) - base16 * 1.05 * 2.0) < 0.001,
		"len=%.2f want=%.2f" % [OrbitField.wolf_blade_len(16.0, 0.0, 2.0), base16 * 1.05 * 2.0])
	_check("B6 wolf_blade_w 超帽（scale=5.55）== 地板 5.2×2.4",
		absf(OrbitField.wolf_blade_w(16.0, 5.55) - 5.2 * 2.4) < 0.001,
		"w=%.2f want=%.2f" % [OrbitField.wolf_blade_w(16.0, 5.55), 5.2 * 2.4])
	_check("B7 实体刀绘制数（16/10/7 → 10/10/7——超额刀走辉光点）",
		OrbitField.visual_knife_draw_count(16) == 10
			and OrbitField.visual_knife_draw_count(10) == 10
			and OrbitField.visual_knife_draw_count(7) == 7)


# ── C 组：广域软乘区（_melee_range_softmult） ─────────────────────
func _group_c_range_softmult() -> void:
	print("── C 组：广域印刻软乘区（渐近 ×2.25） ──")
	# 白 ×3（stack_max=3 内全额）：x=0.54 → 1.377（改前线性 ×1.54）
	var w := _standalone(&"W9_arc_slash")
	for i in range(3):
		w.attach_trait(_gl.registry.get_trait(&"AFF_RANGE"))
	var sm_w: float = w._melee_range_softmult()
	_check("C1 softmult 白 ×3（x=0.54）= 1.377（改前 1.54）",
		absf(sm_w - 1.377) < 0.001, "sm=%.4f" % sm_w)
	_check("C2 live W9 L1 半径 150×1.377 = 206.56",
		absf(w.effective_slash_radius() - 206.56) < 0.05,
		"r=%.2f" % w.effective_slash_radius())
	_dispose(w)
	# 金 ×3 + 满层质变 ×1.6（第 4 关起解锁——r196_growth _set_map_idx(3) 同式）：
	# x = 0.468×1.6×3 = 2.2464 → 1.803（改前线性 ×3.246）
	Meta.set_run_map(MapTable.MAPS[3].id)
	var wg := _standalone(&"W9_arc_slash")
	var gold := _gold_trait(&"AFF_RANGE", 0.18 * 2.6)
	for i in range(3):
		wg.attach_trait(gold)
	var sm_g: float = wg._melee_range_softmult()
	_check("C3 softmult 金 ×3 质变（x=2.246）= 1.803（改前 3.246）",
		absf(sm_g - 1.803) < 0.001, "sm=%.4f" % sm_g)
	_check("C4 live W9 L1 半径 150×1.803 = 270.46",
		absf(wg.effective_slash_radius() - 270.46) < 0.05,
		"r=%.2f" % wg.effective_slash_radius())
	_dispose(wg)
	Meta.set_run_map(&"")


# ── D 组：巨刃半径软化（G_eff） ──────────────────────────────────
func _group_d_giant_soft() -> void:
	print("── D 组：巨刃半径乘区软化 ──")
	# G=6 → G_eff = 2+0.4×4 = 3.6（半径 ×1.72，改前 ×2.2）
	var w := _standalone(&"W9_arc_slash")
	for i in range(6):
		w.attach_trait(_gl.registry.get_trait(&"MEC_GIANT_BLADE"))
	_check("D1 G_eff（G=6）= 3.6", absf(w._giant_blade_eff_layers() - 3.6) < 0.001,
		"g_eff=%.3f" % w._giant_blade_eff_layers())
	_check("D2 live W9 L1 半径 150×(1+0.2×3.6) = 258.0（改前 330）",
		absf(w.effective_slash_radius() - 258.0) < 0.05,
		"r=%.2f" % w.effective_slash_radius())
	_dispose(w)
	# G=1 → ×1.2 存量零位移（前 2 层全额——r243 B5 / r245 C4 同锚）
	var w1 := _standalone(&"W9_arc_slash")
	w1.attach_trait(_gl.registry.get_trait(&"MEC_GIANT_BLADE"))
	_check("D3 G=1 → ×1.2 存量（150→180，前 2 层零位移）",
		absf(w1.effective_slash_radius() - 180.0) < 0.01,
		"r=%.2f" % w1.effective_slash_radius())
	_dispose(w1)


# ── E 组：当量轴（MEC_CRITICAL_MASS 次线性） ─────────────────────
func _group_e_crit_mass() -> void:
	print("── E 组：临界质量当量次线性 ──")
	var w := _standalone(&"W8_orbit_field")
	OrbitField.reset_detonate_gates()
	for i in range(4):
		w.attach_trait(_gl.registry.get_trait(&"MEC_CRITICAL_MASS"))
	_check("E1 crit_mass（v=1.0）L4 = 4.0 → detonate_mult 9.0（5+4）",
		absf(w._crit_mass_mult_bonus() - 4.0) < 0.001
			and absf(float(w._orbit_params()["detonate_mult"]) - 9.0) < 0.001,
		"bonus=%.3f mult=%.3f" % [w._crit_mass_mult_bonus(),
			float(w._orbit_params()["detonate_mult"])])
	for i in range(4):
		w.attach_trait(_gl.registry.get_trait(&"MEC_CRITICAL_MASS"))
	_check("E2 crit_mass L8 = 5.6（改前线性 8.0）→ detonate_mult 10.6",
		absf(w._crit_mass_mult_bonus() - 5.6) < 0.001
			and absf(float(w._orbit_params()["detonate_mult"]) - 10.6) < 0.001,
		"bonus=%.3f mult=%.3f" % [w._crit_mass_mult_bonus(),
			float(w._orbit_params()["detonate_mult"])])
	_dispose(w)


# ── F 组：弧窗视觉帽（blade_visual_scale 3.4→2.4） ────────────────
func _group_f_arc_visual_cap() -> void:
	print("── F 组：W9/W13 弧窗剑体视觉帽 ──")
	var w13 := _standalone(&"W13_great_sword")
	w13._slash_window(0.0, false)
	if w13.arc_slash == null:
		_check("F 组前置：W13 开窗", false)
		_dispose(w13)
		return
	w13.arc_slash.slash_radius = 400.0
	var s400: float = w13.arc_slash.blade_visual_scale()
	w13.arc_slash.slash_radius = 300.0
	var s300: float = w13.arc_slash.blade_visual_scale()
	w13.arc_slash.slash_radius = 225.0
	var s225: float = w13.arc_slash.blade_visual_scale()
	_check("F1 视觉帽生效（半径 400 → scale 2.4；改前帽 3.4）",
		absf(s400 - 2.4) < 0.001, "s=%.3f" % s400)
	_check("F2 帽下直通（300→2.0 / 225→1.5——判定半径独立轴零波及）",
		absf(s300 - 2.0) < 0.001 and absf(s225 - 1.5) < 0.001,
		"s300=%.3f s225=%.3f" % [s300, s225])
	_dispose(w13)


# ── G 组：MEC_BOUNCE 同批契约交叉锚（T1 次线性） ──────────────────
func _group_g_bounce_anchor() -> void:
	print("── G 组：MEC_BOUNCE 次线性（同批 T1 契约交叉锚） ──")
	# 白 v=2.0 ×12 层：前 3 层全额（round 2×3=6）+ 超段半额（ceil 1×9=9）= 15
	#（改前线性 2×12=24——trait_effect_bounce.gd R297 次线性；W1 L1 基线预算 0）
	var pistol: WeaponBase = _gl.player.weapon_slots[0]
	if pistol == null or String(pistol.data.id) != "W1_pistol":
		_check("G 组前置：手枪在槽 0", false)
		return
	var bounce: TraitData = _gl.registry.get_trait(&"MEC_BOUNCE")
	for i in range(12):
		pistol.attach_trait(bounce)
	var enemy := _spawn_enemy(_gl.player.global_position + Vector2(0.0, -240.0))
	pistol.cooldown_left = 0.0
	pistol.tick(DT)
	var budget := -1
	for p in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles():
		if p is ProjectileBase and (p as ProjectileBase).team == 0 \
				and p.get("weapon_ref") == pistol:
			budget = int((p as ProjectileBase).bounces_left)
			(p as ProjectileBase).nullify()
	_check("G1 MEC_BOUNCE 白（v=2.0）L12 = 15（前 3 全额 + 超段半额；改前 24）",
		budget == 15, "budget=%d" % budget)
	_gl.spawner.active.erase(enemy)
	(_gl.pools[&"enemy"] as EnemyPool).release(enemy)
	_gl.enemy_grid.rebuild(_gl.spawner.active)


func _spawn_enemy(p_pos: Vector2) -> Enemy:
	var enemy := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	enemy.spawn(_gl.registry.get_enemy(&"E1_grunt"), 1, 0)
	enemy.global_position = p_pos
	_gl.spawner.active.append(enemy)
	_gl.enemy_grid.rebuild(_gl.spawner.active)
	return enemy


# ── H 组：W13 幻影斩封顶不受折算表影响 ────────────────────────────
func _group_h_phantom_cap() -> void:
	print("── H 组：W13 幻影斩封顶（PHANTOM_CAP 独立于折算表） ──")
	# 金 L6 折算表 16 刀，但幻影斩仍走基类 _orbit_link_count + mini(·,2)——
	# 追加斩数量轴不随刀数轴放大（§4.3 数量帽表口径保持）
	var w13 := _standalone(&"W13_great_sword")
	var gold := _gold_trait(&"MEC_ORBIT_LINK", 1.45 * 2.6)
	for i in range(6):
		w13.attach_trait(gold)
	w13._phantom_queue.clear()
	w13._queue_phantom_slashes(0.0)
	_check("H1 幻影斩封顶：金 L6（折算 16 刀）→ 追加斩仍 2 道（PHANTOM_CAP）",
		w13._phantom_queue.size() == 2, "queue=%d" % w13._phantom_queue.size())
	_dispose(w13)
