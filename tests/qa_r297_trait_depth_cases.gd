# tests/qa_r297_trait_depth_cases.gd（R297 用例体——运行时加载，可直引工程类名）
# T1 词条深度与边际曲线全量锚点：
#   A 边际递减软折算（layer_weight：前 stack_max 层逐位不变 / 18 层 7.84× / 50 层 10.7±0.3 /
#     60>50 正边际 / add_entries 超段层递减 / 整数池同折算）
#   B 构筑宽度帽 12→16（第 16 种类收 / 第 17 拒+计数）
#   C MULT 层边际（MEC_OVERKILL 2 层=单层×1.15；SYN_EXECUTIONER 高 cap 真边际；
#     低 cap 词条 ModifierStack 钳后值=cap）
#   D ELE 收敛式注册（基值 4.68=1.8×2.6 金卡运行值真源；2/18/1000 层三点 + 6 源钳 24）
#   E MEC_SIZE_STACK 线性曲线（10 层 2.8×）
#   F 6 新词条 validator 零 error + 卡架上架
#   G 文案按池口径（ADD 含「可叠」→「×1.6 质变」；MECH 五件「无层数上限」且无「质变」）
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const NEW_TRAIT_IDS: Array[StringName] = [&"SYN_EXECUTIONER", &"SYN_GLASS_CANNON",
	&"SYN_ARC_RESONATE", &"AFF_SWIFT_STRIKES", &"AFF_PRECISION_CORE", &"MEC_TWIN_SHIELD"]
const MECH_FIVE: Array[StringName] = [&"MEC_GIANT_BLADE", &"MEC_ORBIT_LINK",
	&"MEC_HIVE_RACK", &"MEC_MIRROR_SPLIT", &"MEC_SPLIT_PRISM"]

var tree: SceneTree
var _pass := 0
var _fail := 0
var _failures: Array[String] = []
var _gl: GameLoop = null


class StubTarget extends Node2D:
	var hp := 20.0
	var max_hp := 100.0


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
	await tree.process_frame
	await tree.process_frame
	_test_a_layer_weight_folding()
	_test_b_slot_cap_16()
	_test_c_mult_layer_marginal()
	_test_d_ele_convergent_register()
	_test_e_size_linear()
	_test_f_new_traits_validator_and_shelf()
	_test_g_copy_by_pool()
	_teardown_game_loop()
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_restore_save()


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


func _boot_game_loop() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "R297TraitDepthGameLoop"
	tree.get_root().add_child(_gl)
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl.start_run()
	_gl.state = GameConst.GameStatus.MENU
	Meta.set_run_map(&"")


func _teardown_game_loop() -> void:
	tree.paused = false
	RunSave.clear()
	Meta.set_run_map(&"")
	if _gl != null:
		_gl.free()
		_gl = null


func _mk_add_trait(p_id: String, p_pool_id: StringName, p_value: float, p_stack_max: int) -> TraitData:
	var t := TraitData.new()
	t.id = StringName(p_id)
	t.display_name = p_id
	t.pool = GameConst.PoolClass.ADD
	t.pool_id = p_pool_id
	t.effect_id = &"EF_STAT"
	t.value = p_value
	t.stack_max = p_stack_max
	t.decay_delta = 0.85
	return t


# ── A 边际递减软折算 ─────────────────────────────────────────────
func _test_a_layer_weight_folding() -> void:
	print("── A 边际递减软折算（w(i)=1（i≤s）/ 1/(1+0.35×(i−s))） ──")
	# A1 前 s 层逐位一致（s=3：3 层和 = 3×v 精确；entries 前段每层全额）
	var s3 := TraitStack.new()
	var td := _mk_add_trait("R297_FOLD", &"add_atk", 0.1, 3)
	for i in range(3):
		s3.attach(td)
	var panel3 := float(s3.aggregate_panel().get("add_atk", 0.0))
	var entries3 := s3.aggregate_add_entries()
	_check("A1 前 s 层逐位一致：3 层面板=%.4f == 3×0.1；前 3 条 entry 每层全额 0.1" % panel3,
		absf(panel3 - 0.3) < 1e-12 and entries3.size() == 3
			and absf(float(entries3[0]["contrib"]) - 0.1) < 1e-12
			and absf(float(entries3[2]["contrib"]) - 0.1) < 1e-12,
		"panel=%s n=%d" % [str(panel3), entries3.size()])
	# A2 n=18/s=3 → 等效 7.84 层（±0.05）
	var s18 := TraitStack.new()
	for i in range(18):
		s18.attach(td)
	var panel18 := float(s18.aggregate_panel().get("add_atk", 0.0))
	var equiv18 := panel18 / 0.1
	_check("A2 18 层等效 %.4f == 7.84×单层 ±0.05（调和型折算）" % equiv18,
		absf(equiv18 - 7.84) <= 0.05, "equiv=%.5f" % equiv18)
	# A3 50 层等效 10.7±0.3；60 层 > 50 层（每层正边际、无封顶断崖）
	var s50 := TraitStack.new()
	for i in range(50):
		s50.attach(td)
	var s60 := TraitStack.new()
	for i in range(60):
		s60.attach(td)
	var panel50 := float(s50.aggregate_panel().get("add_atk", 0.0))
	var panel60 := float(s60.aggregate_panel().get("add_atk", 0.0))
	var equiv50 := panel50 / 0.1
	_check("A3 50 层等效 %.4f ∈ 10.7±0.3 且 60 层 %.4f > 50 层（正边际）"
		% [equiv50, panel60 / 0.1],
		absf(equiv50 - 10.7) <= 0.3 and panel60 > panel50,
		"e50=%.4f p50=%.5f p60=%.5f" % [equiv50, panel50, panel60])
	# A4 add_entries 超段层递减且正边际（第 18 层 < 第 3 层、> 0）
	var entries18 := s18.aggregate_add_entries()
	var c3 := float(entries18[2]["contrib"])
	var c18 := float(entries18[17]["contrib"])
	_check("A4 add_entries：第 18 层 %.5f < 第 3 层 0.1 且 > 0（递减、正边际）" % c18,
		c18 < c3 - 1e-9 and c18 > 0.0, "c3=%.5f c18=%.5f" % [c3, c18])
	# A5 整数池同折算（add_pierce：s=2、5 层 = wsum(2,5)×1.45）
	var sp := TraitStack.new()
	var tp := _mk_add_trait("R297_PIERCE", &"add_pierce", 1.45, 2)
	for i in range(5):
		sp.attach(tp)
	var panel_p := float(sp.aggregate_panel().get("add_pierce", 0.0))
	var wsum_p := TraitStack.weight_sum(2, 5)
	_check("A5 整数池 add_pierce：5 层面板=%.4f == wsum(2,5)=%.4f × 1.45（消费端 round 取整）"
		% [panel_p, wsum_p],
		absf(panel_p - wsum_p * 1.45) < 1e-9, "panel=%.5f wsum=%.5f" % [panel_p, wsum_p])


# ── B 构筑宽度帽 12→16 ──────────────────────────────────────────
func _test_b_slot_cap_16() -> void:
	print("── B 构筑宽度帽（MAX_TRAITS 12→16，同种叠层仍无限） ──")
	_check("B0 常量口径：TraitStack.MAX_TRAITS == 16 且 CardGenerator.MAX_WEAPON_TRAITS == 16",
		TraitStack.MAX_TRAITS == 16 and CardGenerator.MAX_WEAPON_TRAITS == 16,
		"ts=%d cg=%d" % [TraitStack.MAX_TRAITS, CardGenerator.MAX_WEAPON_TRAITS])
	var s := TraitStack.new()
	var ok16 := true
	for i in range(16):
		ok16 = ok16 and s.attach(_mk_add_trait("R297_MAX_%d" % i, &"add_atk", 0.01, 2))
	var rej0: int = DebugStats.get_counter(&"trait_attach_rejected_max")
	var ok17 := s.attach(_mk_add_trait("R297_MAX_OVER", &"add_atk", 0.01, 2))
	var rej1: int = DebugStats.get_counter(&"trait_attach_rejected_max")
	_check("B1 第 16 种类 attach true / 第 17 种类 false + rejected_max 计数 +1",
		ok16 and not ok17 and s.size() == 16 and rej1 == rej0 + 1,
		"ok16=%s ok17=%s size=%d rej=%d→%d" % [str(ok16), str(ok17), s.size(), rej0, rej1])
	var same := s.attach(_mk_add_trait("R297_MAX_0", &"add_atk", 0.01, 2))
	_check("B2 满槽后同 ID 叠层仍可挂（层轴无限——R226 契约保持）",
		same and s.size() == 16 and s.traits[0].layers == 2, "same=%s" % str(same))


# ── C MULT 层边际 ────────────────────────────────────────────────
func _test_c_mult_layer_marginal() -> void:
	print("── C MULT 层边际（贡献 ×(1+0.15×(layers−1))，入区受既有护栏） ──")
	var low := StubTarget.new()
	tree.get_root().add_child(low)               # hp 20/100 < 30% 处决线
	var ctx := TraitContext.new()
	ctx.event = GameConst.TraitEvent.ON_HIT
	ctx.target = low
	ctx.damage_ctx = DamageContext.new()
	ctx.damage_ctx.player_hp_pct = 0.95          # 玻璃大炮 HP>90% 触发线
	# C1 MEC_OVERKILL（cap 0.5）：2 层贡献 = 单层 ×1.15（活评路）
	var so := TraitStack.new()
	var ov: TraitData = _gl.registry.get_trait(&"MEC_OVERKILL")
	so.attach(ov)
	so.attach(ov)
	var ov_contrib := 0.0
	for pool in so.collect_mult_pools(ctx):
		if StringName(String(pool.get("pool_id"))) == &"execute_dmg":
			ov_contrib = float(pool.get("contrib"))
	_check("C1 MEC_OVERKILL 2 层贡献 %.4f == 单层 0.5×1.15=0.575" % ov_contrib,
		absf(ov_contrib - 0.5 * 1.15) < 1e-6, "c=%.5f" % ov_contrib)
	# C2 SYN_EXECUTIONER（cap 1.2 高帽）：2 层真边际 0.46 不触钳
	var se := TraitStack.new()
	var ex: TraitData = _gl.registry.get_trait(&"SYN_EXECUTIONER")
	se.attach(ex)
	se.attach(ex)
	var ex_contrib := 0.0
	for pool in se.collect_mult_pools(ctx):
		if StringName(String(pool.get("pool_id"))) == &"execute_dmg":
			ex_contrib = float(pool.get("contrib"))
	_check("C2 SYN_EXECUTIONER 2 层贡献 %.4f == 0.4×1.15=0.46（高 cap 真边际）" % ex_contrib,
		absf(ex_contrib - 0.4 * 1.15) < 1e-6, "c=%.5f" % ex_contrib)
	# C3 低 cap 词条钳后值=cap：MEC_OVERKILL 单独成区 → agg 0.575 钳 0.5（ModifierStack）
	var ms := ModifierStack.new()
	ms.aggregate_mults(so.collect_mult_pools(ctx), 8, 20.0)
	var exec_pool: Dictionary = ms.mult_pools.get(&"execute_dmg", {})
	_check("C3 低 cap 钳后值=cap：OVERKILL 区 agg=%.4f == cap 0.5（merged_M=%.3f）"
		% [float(exec_pool.get("contrib_sum", -1.0)), float(exec_pool.get("merged_M", -1.0))],
		absf(float(exec_pool.get("contrib_sum", -1.0)) - 0.5) < 1e-9
			and absf(float(exec_pool.get("merged_M", -1.0)) - 1.5) < 1e-9,
		"pool=%s" % str(exec_pool))
	# C4 SYN_GLASS_CANNON（HP>90% 条件）：2 层 0.5×1.15=0.575 入 glass_dmg（首个使用者）
	var sg := TraitStack.new()
	var gc: TraitData = _gl.registry.get_trait(&"SYN_GLASS_CANNON")
	sg.attach(gc)
	sg.attach(gc)
	var gc_contrib := 0.0
	for pool in sg.collect_mult_pools(ctx):
		if StringName(String(pool.get("pool_id"))) == &"glass_dmg":
			gc_contrib = float(pool.get("contrib"))
	_check("C4 SYN_GLASS_CANNON HP>90%% 2 层贡献 %.4f == 0.5×1.15（glass_dmg 池）" % gc_contrib,
		absf(gc_contrib - 0.5 * 1.15) < 1e-6, "c=%.5f" % gc_contrib)
	# C5 条件不满足零注入（HP=0.5 < 0.9 → glass_dmg 无区）
	ctx.damage_ctx.player_hp_pct = 0.5
	var gc_off := true
	for pool in sg.collect_mult_pools(ctx):
		if StringName(String(pool.get("pool_id"))) == &"glass_dmg":
			gc_off = false
	_check("C5 条件不满足零注入（HP 50% < 90% → glass_dmg 无区）", gc_off)
	ctx.damage_ctx.player_hp_pct = 0.95
	low.queue_free()


# ── D ELE 收敛式注册 ────────────────────────────────────────────
func _test_d_ele_convergent_register() -> void:
	print("── D ELE 收敛式注册（取优值×(1+0.5×ln(1+0.15×(L−1)))，基值 4.68） ──")
	var sys := ElementalSystem.new()
	var w := WeaponBase.new()
	w.setup(_gl.registry.get_weapon(&"W1_pistol"), _gl.player, {})
	w.elemental = sys
	var base: TraitData = _gl.registry.get_trait(&"ELE_REACTION_VOID")
	var gold: TraitData = base.duplicate() as TraitData
	gold.value = 1.8 * 2.6                       # 金卡运行值真源 4.68（card_generator :364 同源）
	gold.params = {"reaction_mult": gold.value}
	gold.rarity = 3
	# D1 L=1 基线锚（与 qa_r226_ele_register_cases :83 同源）
	w.attach_trait(gold)
	_check("D1 金 1 层注册 = 4.68（L=1 因子 1，存量锚）",
		absf(sys.reaction_mult() - 4.68) < 0.001, "m=%.4f" % sys.reaction_mult())
	# D2 L=2 → 5.01
	w.attach_trait(gold)
	_check("D2 金 2 层注册 %.4f ∈ 5.01±0.02（=4.68×1.0699）" % sys.reaction_mult(),
		absf(sys.reaction_mult() - 5.01) <= 0.02, "m=%.4f" % sys.reaction_mult())
	# D3 L=18 → 7.64
	for i in range(16):
		w.attach_trait(gold)
	_check("D3 金 18 层注册 %.4f ∈ 7.64±0.02（=4.68×1.6334）" % sys.reaction_mult(),
		absf(sys.reaction_mult() - 7.64) <= 0.02, "m=%.4f" % sys.reaction_mult())
	# D4 L=1000 → 16.42（单源 < 24 不触钳；对照线性 ×L 千层 ~700 失控）
	for i in range(1000 - 18):
		w.attach_trait(gold)
	var m1000 := sys.reaction_mult()
	_check("D4 金 1000 层注册 %.4f ∈ 16.42±0.05（=4.68×3.5082，单源不触钳）" % m1000,
		absf(m1000 - 16.42) <= 0.05, "m=%.4f" % m1000)
	# D5 6 源全注册 → 连乘钳 24.0（REACTION_MULT_CAP）
	var wids: Array = _gl.registry.weapons.keys()
	for k in range(5):
		var w2 := WeaponBase.new()
		w2.setup(_gl.registry.get_weapon(wids[k + 1]), _gl.player, {})
		w2.elemental = sys
		for i in range(1000):
			w2.attach_trait(gold)
	_check("D5 6 源全注册 reaction_mult() == 24.0（乘区护栏级钳；6×16.42 连乘被拦）",
		absf(sys.reaction_mult() - 24.0) < 1e-6, "m=%.4f" % sys.reaction_mult())


# ── E MEC_SIZE_STACK 线性曲线 ───────────────────────────────────
func _test_e_size_linear() -> void:
	print("── E MEC_SIZE_STACK 线性曲线（1+0.18×L，原 pow(1.18,L)） ──")
	var tb := TraitBase.new()
	tb.setup(_gl.registry.get_trait(&"MEC_SIZE_STACK"))
	tb.layers = 10
	var ef := TraitEffect.resolve(&"EF_SIZE")
	var proj := ProjectileBase.new()
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_SPAWN
	tctx.projectile = proj
	ef.handle(tb, tctx)
	_check("E1 10 层 size_mult=%.4f == 2.8（原指数 1.18^10≈5.24）" % float(proj.size_mult),
		absf(float(proj.size_mult) - 2.8) < 1e-6, "m=%.5f" % float(proj.size_mult))
	proj.free()


# ── F 新词条 validator + 上架 ───────────────────────────────────
func _test_f_new_traits_validator_and_shelf() -> void:
	print("── F 6 新词条：validator 零 error + 卡架上架 ──")
	var dv := DataValidator.new()
	var all_valid := true
	var bad: Array[StringName] = []
	for tid in NEW_TRAIT_IDS:
		var t: TraitData = _gl.registry.get_trait(tid)
		if t == null or not dv.validate_trait(t).is_empty():
			all_valid = false
			bad.append(tid)
	_check("F1 6 新词条过 DataValidator 零 error（封闭池 id/EF 处理器/条件枚举全现有）",
		all_valid, "bad=%s" % str(bad))
	# F2 卡架上架（真源=_trait_candidates 上架门——roll 只从该池取）
	var gen: CardGenerator = _gl.card_generator
	var w1: WeaponBase = _gl.player.weapon_slots[0]
	if w1 == null or not is_instance_valid(w1):
		w1 = _gl.player.add_weapon(_gl.registry.get_weapon(&"W1_pistol"))
	var shelf: Dictionary = {}
	for cat in ["ADD", "MULT", "MECH", "ELEM"]:
		for tid in gen._trait_candidates(cat, _gl.player, [], w1):
			shelf[tid] = true
	var missing: Array[StringName] = []
	for tid in NEW_TRAIT_IDS:
		if not shelf.has(tid):
			missing.append(tid)
	_check("F2 6 新词条全部可上架（_trait_candidates W1 目标货架含新 id）",
		missing.is_empty(), "missing=%s" % str(missing))
	# F3 generate_candidates 冒烟（真发牌口不空、非 fallback 卡存在）
	var cards: Array[Dictionary] = gen.generate_candidates({"player": _gl.player, "wave": 10})
	var live := 0
	for c in cards:
		if int(c.get("kind", -1)) != CardGenerator.CardKind.FALLBACK:
			live += 1
	_check("F3 generate_candidates 冒烟：3 卡非空且 ≥1 实卡（n=%d live=%d）" % [cards.size(), live],
		cards.size() >= 3 and live >= 1, "n=%d live=%d" % [cards.size(), live])


# ── G 文案按池口径 ──────────────────────────────────────────────
func _test_g_copy_by_pool() -> void:
	print("── G 文案按池口径（ADD 含「可叠」→「×1.6 质变」；MECH 五件无上限） ──")
	var violators: Array[StringName] = []
	for tid_v: Variant in _gl.registry.traits.keys():
		var t: TraitData = _gl.registry.get_trait(tid_v)
		if t == null:
			continue
		if t.pool == GameConst.PoolClass.ADD and String(t.description).contains("可叠") \
				and not String(t.description).contains("×1.6 质变"):
			violators.append(t.id)
	_check("G1 pool==ADD 含「可叠」词条全部含「×1.6 质变」字样（C4 分口径）",
		violators.is_empty(), "violators=%s" % str(violators))
	var mech_bad: Array[StringName] = []
	for tid in MECH_FIVE:
		var t: TraitData = _gl.registry.get_trait(tid)
		if t == null or String(t.description).contains("质变") \
				or not String(t.description).contains("无层数上限"):
			mech_bad.append(tid)
	_check("G2 MECH 五件不含「质变」且含「无层数上限」（真无质变池定性口径）",
		mech_bad.is_empty(), "bad=%s" % str(mech_bad))
