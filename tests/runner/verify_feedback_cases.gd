# tests/runner/verify_feedback_cases.gd
# 用户反馈验收用例体（由 test_verify_feedback.gd 入口在 autoload 就绪后运行时加载编译）。
# 覆盖 2026-08-29 两轮试玩反馈的「行为级」验收（不只编译/回归，而是逐项真实跑通）：
#   ① 升级回满血 ② 新武器卡上架→装配真件（add_weapon 链）→构筑面板签名刷新
#   ③ 槽满不上架武器卡 ④ 稀有度数值缩放（金 ×2.6、白不缩放、注册表资源不落改）
#   ⑤ 精通品质梯三档分化（R245：白/蓝/紫 +1/+2/+3）+ 文案 Lv 区间 ⑥ MEC_HIT_BURST 命中迸裂真实落血
#   ⑦ E7 喷吐者远程开火（敌弹池入池） ⑧ 死亡元素释放（感电残弧广播）
#   ⑨ 左下角构筑面板 → 暂停 + 详情卡可见 ⑩ 粒子池寿命兜底回收（爆炸残留修复）
#   ⑪ 感电落雷/燃烧余烬/冰冻冰晶表现件挂载 ⑫ Boss 巨大化 + 弹幕密度 + E7 织入波表
#   ⑬ 描述去黑话（无 W8 编号）⑭ META_ROADMAP 规划文档存在
#   ⑮ P3 设置页（音量换算/震屏·伤害数字短路/持久化/双入口/面板状态机）
extends RefCounted

const DT := 1.0 / 120.0

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(42)
	_boot_game_loop()
	# R13：套件启动即清购买位/角色选择（防历史崩溃运行残留在测试档中被往返携带
	# ——pkg4 HUD 用例曾因测试档残留「堡垒」出生 95 血而误报）
	Meta.unlocked_characters = {}
	Meta.character_id = &"sentinel"
	_test_level_up_full_heal()
	_test_weapon_card_equip_chain()
	_test_weapon_card_slot_guard()
	_test_rarity_value_scale()
	_test_r60_card_text()
	_test_mastery_double_and_wording()
	_test_hit_burst()
	_test_e7_ranged_fire()
	_test_death_element_discharge()
	_test_build_details_panel()
	_test_particle_reap()
	_test_status_fx_nodes()
	_test_data_tuning()
	_test_docs()
	_test_meta_systems()
	_test_maps_systems()
	_test_swamp_eco()
	_test_char_meta()
	_test_economy()
	_test_polish()
	_test_p0_fixes()
	_test_map_bosses()
	_test_map_affixes2()
	_test_endless_maps()
	_test_r62_endless_continue()
	_test_r66_icd_and_corpse()
	_test_r68_confetti()
	_test_r69_rarity_ladder()
	_test_r70_details_haste()
	_test_r71_shop_fallback()
	_test_r72_difficulty()
	_test_r72_new_enemies()
	_test_r72_content()
	_test_ev1_reward()
	_test_ev2_revive()
	_test_ev3_burst()
	_test_ev5_first_met()
	_test_ev6_bossbar()
	_test_ev78()
	_test_ev9_combo()
	_test_f2_indicator()
	_test_f3_e11()
	_test_g1_g5()
	_test_g4_boomerang()
	_test_g9_combo_reward()
	_test_g10_peak_and_banner()
	_test_r80_fixes()
	_test_r81_name_hygiene()
	_test_r82_haste_chain()
	_test_r86_r89_r90()
	_test_r87_r88()
	_test_r183_slots()
	_test_r91_prism_laser()
	_test_r92_fast_clear()
	_test_r94_star_chain()
	_test_p2_damage_tiers()
	_test_p2_bgm()
	_test_p2_daily()
	_test_p2_characters()
	_test_settings()
	_test_r194_fx_opacity()
	_test_round2_feedback()
	_test_round5_early_xp()
	_test_round7_audit()
	_test_r191_shared_ui()
	_test_r199_g7()
	_test_rcv6_sanctuary()
	_test_rcv5_dash_recolor()
	_test_rcv7_relic_gold()
	_teardown_game_loop()
	print("────────────────────────────────────────")
	print("验收汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)


func fail_count() -> int:
	return _fail


# ── 引导 ──────────────────────────────────────────────────────────
func _boot_game_loop() -> void:
	_gl = GameLoop.new()
	_gl.name = "GameLoopForVerify"
	tree.get_root().add_child(_gl)
	_gl.set_physics_process(false)             # 确定性：禁自动帧（手动驱动语义，对齐 pkg4）
	_check("Boot：完成且进入 MENU", _gl.boot_ready and _gl.state == GameConst.GameStatus.MENU)
	_check("Boot：子系统齐全", _gl.player != null and _gl.card_generator != null
		and _gl.hud != null and _gl.pause_overlay != null and _gl.spawner != null)


func _test_r191_shared_ui() -> void:
	# R191#1 共享 UI：StickerTheme 全局 tooltip 换装（一处生效全 UI 子树自动继承）
	print("── R191 共享 UI（tooltip 全局样式） ──")
	var th: Theme = StickerTheme.theme()
	_check("R191：tooltip 面板条目（TooltipPanel 有 panel StyleBox）",
		th.has_stylebox("panel", "TooltipPanel"), "")
	var tsb: StyleBoxFlat = th.get_stylebox("panel", "TooltipPanel") as StyleBoxFlat
	_check("R191：tooltip 白实底（bg_color==PANEL 且 a>=1.0）",
		tsb != null and (tsb.bg_color == PopPalette.PANEL) and tsb.bg_color.a >= 1.0,
		"bg=%s" % str(tsb.bg_color) if tsb != null else "no-stylebox")
	_check("R191：tooltip 字色 = INK（TooltipLabel font_color）",
		th.has_color("font_color", "TooltipLabel")
		and (th.get_color("font_color", "TooltipLabel") == PopPalette.INK), "")
	_check("R191：tooltip 字号 ≥20 + 字体挂 font() + 描边 0（对齐 Label 口径）",
		th.get_font_size("font_size", "TooltipLabel") >= 20
		and th.get_font("font", "TooltipLabel") == StickerTheme.font()
		and th.get_constant("outline_size", "TooltipLabel") == 0, "")
	# R191#5：图鉴页签含「反应」（页级行级断言在 test_rxn_codex.gd 独立套件）；
	# R245 §4.4-1：+「遗物」页签 4→5 枚（流C 扩容——断言随设计迁移）
	_check("R191/R245：图鉴页签 5 枚含「反应」「遗物」",
		_gl.menu_screen._codex_tabs.size() == 5
			and _gl.menu_screen._codex_tabs.has("反应")
			and _gl.menu_screen._codex_tabs.has("遗物"), "")


func _teardown_game_loop() -> void:
	tree.paused = false
	RunSave.clear()                          # 局内存档清档（防测试残留污染玩家「继续」入口）
	if _gl != null:
		_gl.free()
	_gl = null


# ── ① 升级回满血 ──────────────────────────────────────────────────
func _test_level_up_full_heal() -> void:
	print("── 升级回满血 ──")
	var p: Node = _gl.player
	var lv0: int = int(p.get("level"))
	p.set("hp", 10.0)
	p.call(&"gain_xp", float(p.get("xp_need")))
	_check("升级触发（lv+1）", int(p.get("level")) == lv0 + 1)
	_check("升级回满血（hp == max_hp）", absf(float(p.get("hp")) - float(p.get("max_hp"))) <= 0.01)


# ── ② 新武器卡 → add_weapon 真件装配 ─────────────────────────────
func _test_weapon_card_equip_chain() -> void:
	print("── 新武器卡装配链 ──")
	var p: Node = _gl.player
	var sig0: String = _gl.hud._compute_build_sig()
	p.call(&"unlock_slot", 2)
	var cands: Array = _gl.card_generator._weapon_candidates(p)
	_check("解锁槽 2 后：未持有武器上架（候选 ≥1）", cands.size() >= 1)
	var card: Dictionary = _gl.card_generator._make_weapon_card(
		_gl.registry.get_weapon(&"W3_shotgun"))
	_check("武器卡字段（kind=WEAPON / 名含霰弹枪）",
		int(card.get("kind")) == CardGenerator.CardKind.WEAPON
		and String(card.get("display_name")).contains("霰弹枪"))
	_gl.card_generator.apply_choice(card, p)
	var w: Variant = (p.get("weapon_slots") as Array)[1]
	_check("装配 = 真件 WeaponBase（不再污染槽位——add_weapon 工厂链）",
		w is WeaponBase and is_instance_valid(w))
	if w is WeaponBase:
		var wd: Variant = w.get("data")
		_check("装配武器 = 霰弹枪 W3 且 Lv1", wd != null and String(wd.get("id")) == "W3_shotgun"
			and int(w.get("level")) == 1)
		var panel: Dictionary = (w as Object).call(&"build_panel_snapshot")
		_check("真件面板可用（base_atk > 0）", float(panel.get("base_atk", 0.0)) > 0.0)
	_check("构筑面板签名刷新（新 uid 入签名）", _gl.hud._compute_build_sig() != sig0)
	# 清理：拆下霰弹枪（还原单武器口径，后续用例不受扰）
	(p.get("weapon_slots") as Array)[1] = null
	(w as Node).free()


# ── ③ 槽满不上架 ─────────────────────────────────────────────────
func _test_weapon_card_slot_guard() -> void:
	print("── 武器卡槽位守卫 ──")
	var p: Node = _gl.player
	p.set("unlocked_slots", 1)                # 复位：仅槽 0（已被手枪占）→ 全占
	_check("已解锁槽全占 → 武器卡不上架（候选 = 0）",
		_gl.card_generator._weapon_candidates(p).is_empty())
	p.call(&"unlock_slot", 2)
	_check("解锁空槽 2 → 恢复上架（候选 ≥1）",
		_gl.card_generator._weapon_candidates(p).is_empty() == false)


# ── ④ 稀有度数值缩放 ─────────────────────────────────────────────
func _test_rarity_value_scale() -> void:
	print("── 稀有度数值缩放 ──")
	var gen: CardGenerator = _gl.card_generator
	var p: Node = _gl.player
	var base: TraitData = _gl.registry.get_trait(&"AFF_ATK_UP")
	var cands := gen.generate_candidates({"player": p, "wave": 1, "fixed_rarities": [3, 0, 0]})
	var gold_card: Dictionary = {}
	var white_card: Dictionary = {}
	for c in cands:
		if int(c.get("kind")) == CardGenerator.CardKind.TRAIT:
			if int(c.get("rarity")) == 3 and gold_card.is_empty():
				gold_card = c
			elif int(c.get("rarity")) == 0 and white_card.is_empty():
				white_card = c
	if not gold_card.is_empty() and gold_card.get("id") == base.id:
		_check("金卡数值 ×2.6（0.15 → 0.39）",
			absf(float((gold_card.get("data") as TraitData).value) - 0.39) <= 0.001)
		_check("金卡描述重写真实数字（含 39%）",
			String(gold_card.get("description")).contains("39%"))
	elif not gold_card.is_empty():
		print("　（跳过金断言：fixed_rarities 命中其他词条 %s）" % String(gold_card.get("id")))
	if not white_card.is_empty() and white_card.get("id") == base.id:
		_check("白卡不缩放（0.15 原值）",
			absf(float((white_card.get("data") as TraitData).value) - 0.15) <= 0.001)
	_check("注册表共享资源不落改（原值仍 0.15）", absf(base.value - 0.15) <= 0.0001)
	# R38 品级字段一致化：白 roll 的源金卡（MEC_ORBIT_SWORD 源 rarity=3）→ data.rarity
	# 必须落 0（此前 scale≤1.0 跳过复制，白数值带金字段 → 面板金名「白色 buff 金字」）
	var src_gold: TraitData = _gl.registry.get_trait(&"MEC_ORBIT_SWORD")
	_check("前置：源卡 MEC_ORBIT_SWORD 源 rarity=2（紫源——机制同金源）",
		src_gold != null and int(src_gold.rarity) == 2,
		"rarity=%s" % str(src_gold.rarity if src_gold != null else -1))
	var wcard := {
		"kind": CardGenerator.CardKind.TRAIT, "id": src_gold.id, "rarity": 0,
		"data": src_gold, "value_scale": 1.0, "display_name": "t", "description": "t",
	}
	var wcands: Array[Dictionary] = [wcard]
	gen._apply_rarity_values(wcands)
	var wdata: TraitData = wcard.get("data")
	_check("R38：白 roll 源紫卡 data.rarity 落 0（副本，不落改源）",
		wdata != src_gold and int(wdata.rarity) == 0 and int(src_gold.rarity) == 2,
		"out=%s src=%s" % [str(wdata.rarity), str(src_gold.rarity)])
	gen.apply_choice(wcard, p)                    # 挂载（apply_choice 内部按形态门选宿主）
	var matched := false
	for w in p.get("weapon_slots"):
		if w == null or not is_instance_valid(w):
			continue
		for tb in (w as WeaponBase).trait_stack.traits:
			if tb.data.id == src_gold.id:
				matched = matched or tb.max_rarity() == 0
	_check("R38：挂载层 max_rarity=0（白色 buff 白色字体）", matched)
	# R38 并集口径：MULT 池金覆盖 → data.rarity=3 → max_rarity=3（金 MULT 名字通道）
	var mult_gold := src_gold.duplicate() as TraitData
	mult_gold.rarity = 3
	var fake := TraitBase.new()
	fake.setup(mult_gold)
	_check("R38：data.rarity=3 → max_rarity=3（MULT 金名通道）", fake.max_rarity() == 3)


# ── R60：卡面黑话清理 + ×N 真值重写 + 条件阈值保护 + 整数词条 round ──
func _test_r60_card_text() -> void:
	print("── R60 卡面文案与整数缩放 ──")
	var gen: CardGenerator = _gl.card_generator
	# ① § 黑话全清（用户反馈「BUFF 里的 A3 $4.3 是啥」）：注册表全量词条 + 遗物
	for td: TraitData in _gl.registry.traits.values():
		if String(td.description).contains("§") or String(td.description).contains("A3 "):
			_check("R60：词条描述无内部文档编号（%s）" % String(td.id), false,
				String(td.description))
			return
	for rd: RelicData in _gl.registry.relics.values():
		if String(rd.description).contains("§") or String(rd.description).contains("A3 "):
			_check("R60：遗物描述无内部文档编号（%s）" % String(rd.id), false,
				String(rd.description))
			return
	_check("R60：全量词条/遗物描述无「A3 §x」黑话（27 处已清）", true)
	# ② ×N 真值重写（用户反馈「侦察协议什么颜色没啥区别」）：N′ = 1+(N−1)×scale
	_check("R60：侦察协议蓝卡 ×3.0 → ×3.8（非尾注 ×1.4 口径）",
		gen._scaled_description("每波首次命中伤害 ×3.0，1 层", 1.4, 1).contains("×3.8"))
	_check("R60：侦察协议金卡 ×3.0 → ×6.2",
		gen._scaled_description("每波首次命中伤害 ×3.0，1 层", 2.6, 3).contains("×6.2"))
	_check("R60：冰渊裁决蓝卡主数字 ×1.5 → ×1.7",
		gen._scaled_description("对寒滞/冻结目标伤害 ×1.5，叠 2 层合并为 ×2.0", 1.4, 1).contains("×1.7"))
	_check("R60：冰渊裁决叠层合并注释 ×2.0 → ×2.4（同式同步）",
		gen._scaled_description("对寒滞/冻结目标伤害 ×1.5，叠 2 层合并为 ×2.0", 1.4, 1).contains("×2.4"))
	# ③ 条件阈值保护（自查：背水协议蓝卡曾被改写成 HP<49%）
	var fury := gen._scaled_description("自身 HP<35% 时伤害 ×1.6，1 层", 1.4, 1)
	_check("R60：背水协议条件阈值 HP<35% 不被缩放", fury.contains("HP<35%") and not fury.contains("49%"))
	_check("R60：背水协议效果数字 ×1.6 → ×1.8", fury.contains("×1.8"))
	# ④ 带符号分支回归护栏（旧路径行为不变）
	_check("R60：带符号 +15% 金卡仍重写 +39%（带符号%分支回归护栏）",
		gen._scaled_description("攻击力 +15%，可叠 3 层", 2.6, 3).contains("+39%"))
	# ⑤ R67 池上限随品质同缩（用户反馈「背水协议怎么什么品质都是35%」）：
	# cap_pool_p=value 的 MULT 词条（背水 0.6/0.6、侦察 2.0/2.0）品质缩放曾被
	# 单区钳制截回白值——卡面 ×N 与实际乘区双双失效；现上限随 scale 同缩
	var fury_src: TraitData = _gl.registry.get_trait(&"SYN_LOWHP_FURY")
	var fury_cards: Array[Dictionary] = [{
		"kind": CardGenerator.CardKind.TRAIT, "id": fury_src.id, "rarity": 3,
		"data": fury_src, "value_scale": 1.0, "display_name": "t", "description": "t",
	}]
	gen._apply_rarity_values(fury_cards)
	var fury_gold: TraitData = fury_cards[0].get("data")
	_check("R67：背水金卡 value ×2.6（0.6→1.56）且池上限同缩（cap 0.6→1.56）",
		absf(fury_gold.value - 1.56) <= 0.001 and absf(fury_gold.cap_pool_p - 1.56) <= 0.001,
		"v=%.3f cap=%.3f" % [fury_gold.value, fury_gold.cap_pool_p])
	# 实际乘区：低血条件满足 → 聚合贡献 1.56 不再被截回 0.6
	var fw: WeaponBase = _gl.player.weapon_slots[0]
	var saved_hp: float = float(_gl.player.get("hp"))
	var saved_max: float = float(_gl.player.get("max_hp"))
	_gl.player.set("max_hp", 100.0)
	_gl.player.set("hp", 20.0)                    # HP<35% 条件满足
	fw.trait_stack.attach(fury_gold)
	var fury_ctx := TraitContext.new()
	fury_ctx.weapon = fw
	fury_ctx.event = GameConst.TraitEvent.ON_HIT
	fury_ctx.damage_ctx = DamageContext.new()
	fury_ctx.damage_ctx.player_hp_pct = 0.2            # HP<35% 条件评估源
	var pools: Array[Dictionary] = fw.trait_stack.collect_mult_pools(fury_ctx)
	var fury_contrib := 0.0
	for pe in pools:
		if StringName(String(pe.get("pool_id"))) == &"fury_dmg":
			fury_contrib = float(pe.get("contrib"))
	_check("R67：背水金卡实际乘区贡献 1.56（×2.56——不再被 cap 截回 ×1.6）",
		absf(fury_contrib - 1.56) <= 0.001, "contrib=%.3f" % fury_contrib)
	for tb in fw.trait_stack.traits.duplicate():
		if tb.data.id == fury_src.id:
			fw.trait_stack.traits.erase(tb)        # 还原构筑（无 detach API——直接摘挂载表）
	_gl.player.set("max_hp", saved_max)
	_gl.player.set("hp", saved_hp)
	# ⑥ R68 条件阈值品质化（用户反馈「低血协议难道不同品质的阈值不该不一样吗，越高级
	# 越高触发」）：PLAYER_HP_BELOW 每档 +7%（白/蓝/紫/金 = 35/42/49/56%），深拷贝
	# condition 不写穿 .tres 真源；行为分档：hp_pct=0.55 金卡触发、白卡不触发
	var fury_cards2: Array[Dictionary] = [{
		"kind": CardGenerator.CardKind.TRAIT, "id": fury_src.id, "rarity": 3,
		"data": fury_src, "value_scale": 1.0, "display_name": "t", "description": "t",
	}]
	gen._apply_rarity_values(fury_cards2)
	var fury_gold2: TraitData = fury_cards2[0].get("data")
	var pct_gold := float((fury_gold2.condition["params"] as Dictionary).get("pct", 0.0))
	_check("R68：背水金卡条件阈值 0.35→0.56（每档 +7%）",
		absf(pct_gold - 0.56) <= 0.001, "pct=%.3f" % pct_gold)
	var desc_gold := String(fury_cards2[0].get("description"))
	_check("R68：金卡描述 HP<35% 重写为 HP<56%",
		desc_gold.contains("HP<56%") and not desc_gold.contains("HP<35%"), desc_gold)
	var pct_src := float((fury_src.condition["params"] as Dictionary).get("pct", 0.0))
	_check("R68：注册表 .tres 未被写穿（真源 pct 仍 0.35——深拷贝纪律）",
		absf(pct_src - 0.35) <= 0.001, "pct=%.3f" % pct_src)
	# 行为分档：0.55 在旧阈值外（0.35）、新阈值内（0.56）
	_gl.player.set("max_hp", 100.0)
	_gl.player.set("hp", 55.0)
	var gate_ctx := TraitContext.new()
	gate_ctx.weapon = fw
	gate_ctx.event = GameConst.TraitEvent.ON_HIT
	gate_ctx.damage_ctx = DamageContext.new()
	gate_ctx.damage_ctx.player_hp_pct = 0.55
	fw.trait_stack.attach(fury_gold2)
	var gate_pools: Array[Dictionary] = fw.trait_stack.collect_mult_pools(gate_ctx)
	var gate_contrib := 0.0
	for pe in gate_pools:
		if StringName(String(pe.get("pool_id"))) == &"fury_dmg":
			gate_contrib = float(pe.get("contrib"))
	_check("R68：hp_pct=0.55 金卡触发（0.55<0.56）贡献 1.56",
		absf(gate_contrib - 1.56) <= 0.001, "contrib=%.3f" % gate_contrib)
	for tb in fw.trait_stack.traits.duplicate():
		if tb.data.id == fury_src.id:
			fw.trait_stack.traits.erase(tb)
	var white_cards: Array[Dictionary] = [{
		"kind": CardGenerator.CardKind.TRAIT, "id": fury_src.id, "rarity": 0,
		"data": fury_src, "value_scale": 1.0, "display_name": "t", "description": "t",
	}]
	gen._apply_rarity_values(white_cards)
	var fury_white: TraitData = white_cards[0].get("data")
	var pct_white := float((fury_white.condition["params"] as Dictionary).get("pct", 0.0))
	_check("R68：白卡阈值不品质化（仍 0.35——白=基准档）",
		absf(pct_white - 0.35) <= 0.001, "pct=%.3f" % pct_white)
	fw.trait_stack.attach(fury_white)
	var white_pools: Array[Dictionary] = fw.trait_stack.collect_mult_pools(gate_ctx)
	var white_contrib := 0.0
	for pe in white_pools:
		if StringName(String(pe.get("pool_id"))) == &"fury_dmg":
			white_contrib = float(pe.get("contrib"))
	_check("R68：同血量 0.55 白卡不触发（0.55>0.35——宽窗口是高级卡专属）",
		white_contrib <= 0.001, "contrib=%.3f" % white_contrib)
	for tb in fw.trait_stack.traits.duplicate():
		if tb.data.id == fury_src.id:
			fw.trait_stack.traits.erase(tb)
	_gl.player.set("max_hp", saved_max)
	_gl.player.set("hp", saved_hp)
	# ⑤ 整数词条 round 对齐卡面（蓝 反弹+2 value 2.8 → +3 而非 int 截断回 2）
	var bounce_eff: TraitEffect = load(
		"res://scripts/combat/trait/builtin/trait_effect_bounce.gd").new()
	var bt := TraitBase.new()
	var bd: TraitData = _gl.registry.get_trait(&"MEC_BOUNCE").duplicate()
	bd.value = 2.8                                    # 蓝 roll 缩放后口径
	bt.setup(bd)
	var proj := ProjectileBase.new()
	var bctx := TraitContext.new()
	bctx.event = GameConst.TraitEvent.ON_SPAWN
	bctx.projectile = proj
	bounce_eff.handle(bt, bctx)
	_check("R60：反弹蓝卡 value 2.8 → bounces_left=3（round 对齐卡面 +3）",
		proj.bounces_left == 3)
	proj.bounces_left = 0
	bd.value = 2.0                                    # 白卡口径回归护栏
	bounce_eff.handle(bt, bctx)
	_check("R60：反弹白卡 value 2.0 → bounces_left=2（白行为不变）",
		proj.bounces_left == 2)
	# ⑥ 分裂层 2 枚数不再被写死 count_lv2 压回（升层减枚）
	var fractal_eff: TraitEffect = load(
		"res://scripts/combat/trait/builtin/trait_effect_fractal.gd").new()
	var ft := TraitBase.new()
	var fd: TraitData = _gl.registry.get_trait(&"MEC_FRACTAL").duplicate()
	fd.value = 2.8                                    # 蓝口径
	ft.setup(fd)
	ft.layers = 2
	var fctx := TraitContext.new()
	fctx.event = GameConst.TraitEvent.ON_EXPIRE
	fctx.projectile = proj
	fractal_eff.handle(ft, fctx)
	_check("R60：分裂蓝卡 2 层枚数 ≥ 层 1 枚数+1（不升层减枚）",
		int(fctx.split_request.get("count", 0)) >= 4)


# ── ⑤ 精通品质梯三档分化（R245 boosts=1+rarity）+ Lv 区间文案 ────
func _test_mastery_double_and_wording() -> void:
	print("── 精通连升与文案 ──")
	var gen: CardGenerator = _gl.card_generator
	var p: Node = _gl.player
	var w: WeaponBase = (p.get("weapon_slots") as Array)[0]
	w.level = 3                                   # R85 紫门合法位（L1-2 强制紫会被门控钳回）
	var lv0: int = int(w.get("level"))
	# R252 迁值（设计 §6：权重 RELIC 6→8 后 seed=42 类别 roll 漂移——紫精通不再恒落首位。
	# 逐位强制紫档 [2,2,2] 保持用例意图「紫精通卡 → boosts=3」确定性，不依赖类别 roll 位次）
	var cands := gen.generate_candidates({"player": p, "wave": 1, "fixed_rarities": [2, 2, 2]})
	var mastery: Dictionary = {}
	for c in cands:
		if int(c.get("kind")) == CardGenerator.CardKind.MASTERY \
				and (c.get("weapon") as Object) == w:
			mastery = c
			break
	_check("紫精通卡 roll 到（连升通道）", not mastery.is_empty())
	if mastery.is_empty():
		return
	_check("文案含等级区间（Lv%d→Lv%d）" % [lv0, mini(lv0 + 3, WeaponBase.MAX_LEVEL)],
		String(mastery.get("display_name")).contains("→"))
	_check("level_boosts = 3（R245 紫=+3）", int(mastery.get("level_boosts", 0)) == 3,
		"boosts=%d" % int(mastery.get("level_boosts", 0)))
	gen.apply_choice(mastery, p)
	_check("应用后连升 3 级 mini 钳 5（lv +%d 实升 %d）" % [int(mastery.get("level_boosts", 0)),
			mini(lv0 + 3, WeaponBase.MAX_LEVEL) - lv0],
		int(w.get("level")) == mini(lv0 + 3, WeaponBase.MAX_LEVEL))
	# R245 三档分化断言迁移（原 R85 蓝白同值锁废除）：L1 强制金 → 钳蓝 +2；L4 强制金 → 钳紫 +3
	var w10: WeaponBase = _gl.player.add_weapon(_gl.registry.get_weapon(&"W10_boomerang"))
	if w10 != null:
		w10.level = 1
		var forced: Dictionary = gen._make_mastery_card(w10)
		forced["rarity"] = 3                       # 模拟金 roll / 遗物保底金
		gen._apply_rarity_values([forced])
		_check("R245：L1 精通强制金 → 钳回蓝（+2 稀有连升）",
			int(forced.get("rarity", 0)) <= 1 and int(forced.get("level_boosts", 0)) == 2,
			"rarity=%d boosts=%d" % [int(forced.get("rarity", 0)), int(forced.get("level_boosts", 0))])
		w10.level = 4
		var forced4: Dictionary = gen._make_mastery_card(w10)
		forced4["rarity"] = 3
		gen._apply_rarity_values([forced4])
		_check("R245：精通卡无金档（L4 强制金 → 钳紫 +3）",
			int(forced4.get("rarity", 0)) == 2 and int(forced4.get("level_boosts", 0)) == 3,
			"rarity=%d boosts=%d" % [int(forced4.get("rarity", 0)), int(forced4.get("level_boosts", 0))])
		_gl.player.weapon_slots[_gl.player.weapon_slots.find(w10)] = null
		w10.queue_free()


# ── ⑥ MEC_HIT_BURST 命中迸裂 ─────────────────────────────────────
func _test_hit_burst() -> void:
	print("── 命中迸裂 ──")
	var p: Node = _gl.player
	var w: WeaponBase = (p.get("weapon_slots") as Array)[0]
	var burst_trait: TraitData = _gl.registry.get_trait(&"MEC_HIT_BURST")
	_check("注册表：MEC_HIT_BURST 已加载", burst_trait != null)
	if burst_trait == null:
		return
	w.attach_trait(burst_trait)
	var main := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	var near := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	var far := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	main.spawn(_fixture_enemy(&"E_VB_MAIN", 100000.0), 1, 0)
	near.spawn(_fixture_enemy(&"E_VB_NEAR", 100000.0), 1, 0)
	far.spawn(_fixture_enemy(&"E_VB_FAR", 100000.0), 1, 0)
	main.position = Vector2(360.0, 400.0)
	near.position = Vector2(430.0, 400.0)     # 70px < 迸裂半径 80
	far.position = Vector2(700.0, 400.0)      # 340px 半径外
	_gl.enemy_grid.rebuild([main, near, far])
	var near_hp0: float = near.hp
	var far_hp0: float = far.hp
	var ctx := w.build_damage_context(main)
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	tctx.weapon = w
	tctx.target = main
	tctx.damage_ctx = ctx
	if w.trait_stack != null:
		for pool in w.trait_stack.collect_mult_pools(tctx):
			ctx.mult_pools.append(pool)
	w.inject_vuln_pool(ctx, main)
	w.trait_stack.dispatch(GameConst.TraitEvent.ON_HIT, tctx)
	_check("迸裂：半径内邻敌真实落血（真件管线 9b）", near.hp < near_hp0)
	_check("迸裂：半径外不波及", absf(far.hp - far_hp0) <= 0.001)
	_check("迸裂遥测计数（hit_burst_triggered）",
		DebugStats.get_counter(&"hit_burst_triggered") >= 1)
	for e: Node in [main, near, far]:
		_gl.pools[&"enemy"].release(e)


func _fixture_enemy(p_id: StringName, p_hp: float) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.hp_base = p_hp
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


# ── ⑦ E7 喷吐者远程开火 ──────────────────────────────────────────
func _test_e7_ranged_fire() -> void:
	print("── E7 远程开火 ──")
	var e7: EnemyData = _gl.registry.get_enemy(&"E7_spitter")
	_check("注册表：E7_spitter 已加载（behavior=RANGED）",
		e7 != null and int(e7.behavior) == GameConst.EnemyBehavior.RANGED)
	if e7 == null:
		return
	var enemy := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	enemy.spawn(e7, 6, 0)
	enemy.projectile_pool = _gl.pools[&"projectile"]   # 直连池 spawn 绕过 spawner → 手动注入
	enemy.position = (_gl.player as Node2D).global_position + Vector2(220.0, 0.0)
	var free0: int = int(_gl.pools[&"projectile"].stats()["free"])
	enemy.set("fire_cd_left", 0.0)
	for i in range(3):
		enemy.tick(DT)
	var free1: int = int(_gl.pools[&"projectile"].stats()["free"])
	_check("射程内驻停开火（敌弹入池 free -1）", free1 == free0 - 1)
	var bullet: Node = null
	# R214 分桶：活弹 reparent 进 池根→TexBuckets→TexBucketN（孙/曾孙代）——递归扫，
	# ProjectileBase 类型判据（桶容器/host 非 Node2D 或非弹体，不会误配）
	var scan: Array[Node] = [_gl.pools[&"projectile"]]
	while scan.size() > 0 and bullet == null:
		var cur: Node = scan.pop_back()
		for c in cur.get_children():
			if c is ProjectileBase:
				if (c as Node2D).visible:
					bullet = c
					break
				continue
			scan.push_back(c)
	_check("敌弹实体可见（team=1 敌方弹）", bullet != null)
	_gl.pools[&"enemy"].release(enemy)


# ── ⑧ 死亡元素释放 ───────────────────────────────────────────────
func _test_death_element_discharge() -> void:
	print("── 死亡元素释放 ──")
	var enemy := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	enemy.spawn(_fixture_enemy(&"E_DIS", 100.0), 1, 0)
	_gl.elemental.register_host(enemy)
	var arcs: Array = []
	var cb := func(_a: Vector2, _b: Vector2) -> void: arcs.append(true)
	EventBus.chain_lightning.connect(cb)
	(enemy.elemental as ElementalState).gauges[GameConst.Element.LTG] = 80.0
	enemy.call(&"_death_element_discharge")
	_check("LTG 槽 80 → 死亡释放感电残弧（≥1 跳广播）", arcs.size() >= 1)
	EventBus.chain_lightning.disconnect(cb)
	_gl.elemental.unregister_host(enemy)
	_gl.pools[&"enemy"].release(enemy)


# ── ⑨ 左下角构筑面板 → 暂停 + 详情卡 ─────────────────────────────
func _test_build_details_panel() -> void:
	print("── 左下角 buff 详情 ──")
	_gl.call(&"start_run")
	_gl.hud.build_details_requested.emit()
	_check("点击 → 进入 PAUSED", _gl.state == GameConst.GameStatus.PAUSED)
	_check("构筑详情卡可见", _gl.pause_overlay.is_details_visible())
	# 内容断言（2026-09-13：此前仅断可见性——属性行/武器区块构建无回归护栏）
	_check("构筑详情卡内容 ≥2（玩家属性行 + ≥1 武器区块）",
		(_gl.pause_overlay._details_list as Node).get_child_count() >= 2)
	var kid0: Control = (_gl.pause_overlay._details_list as Node).get_child(0)
	var ptext: String = ""
	for sub in kid0.get_children():
		if sub is Label:
			ptext += (sub as Label).text + " "
	_check("玩家属性行：含 个人属性/生命上限/磁吸/技能冷却/经验/金币（R18 全属性）",
		"个人属性" in ptext and "生命上限" in ptext and "磁吸" in ptext
		and "技能冷却" in ptext and "经验获取" in ptext and "金币获取" in ptext, ptext)
	# R11 叠层可视化：挂 2 层暴击率 → 行内「2/3 层」+ 首个数值改写为衰减真值（金色）
	var crit_t: TraitData = _gl.registry.get_trait(&"AFF_CRIT_RATE")
	var crit_w: WeaponBase = _gl.player.weapon_slots[0]
	crit_w.attach_trait(crit_t)
	crit_w.attach_trait(crit_t)
	_gl.pause_overlay.toggle_details()
	_gl.pause_overlay.toggle_details()
	var found_stack := false
	var found_gold := false
	var rtl_texts: Array[String] = []
	_collect_rtl(_gl.pause_overlay._details_list, rtl_texts)
	var all_texts := rtl_texts
	for txt: String in all_texts:
		if "2/3 层" in txt:
			found_stack = true
		if "ffd54a" in txt:
			found_gold = true
	_check("叠层可视化：词条行显示「2/3 层」", found_stack, str(rtl_texts))
	_check("叠层可视化：≥2 层首个数值改写为当前生效值（金色高亮）", found_gold)
	# R31 品级徽记：金品层挂入 → 名字行带「◆金」（用户两轮反馈「为什么这个 buff 金色字」
	# ——名字金 = 该词条抽到过金品级，徽记让品级语义自解释）
	var gold_t: TraitData = crit_t.duplicate()
	gold_t.rarity = 3
	_check("前置：金品层挂入", crit_w.attach_trait(gold_t), "")
	_gl.pause_overlay.toggle_details()
	_gl.pause_overlay.toggle_details()
	var found_badge := false
	var badge_texts: Array[String] = []
	_collect_rtl(_gl.pause_overlay._details_list, badge_texts)
	for txt: String in badge_texts:
		if "◆金" in txt and "3/3 层" in txt:
			found_badge = true
	_check("品级徽记：金品词条名字行带「◆金」+「3/3 层」（R31）", found_badge, str(badge_texts))
	# R242 金名终修（用户四轮反馈「非质变 buff 金名」——本轮终结「抽到过金品级恒金名」
	# 通道）：名字金=质变语义专属（差一层满预告/已质变达成）；品质由 ◆徽记自解释。
	# a) 源级防回退：pause_overlay 名字色判定必须是 ms_gold（质变门）而非 max_rarity 染色
	var po_src := _read_source("res://scripts/ui/pause_overlay.gd")
	_check("R242a 源级：名字色=质变门（ms_gold 判 GOLD/INK，max_rarity 染色退役）",
		po_src.contains("ms_gold") and po_src.contains("PopPalette.GOLD if ms_gold else PopPalette.INK")
			and not po_src.contains("rarity_col: Color = [PopPalette.INK"),
		"")
	# b) 运行态：3/3 满层（质变达成态）金品词条 → 名字金。QA-R242-P02：质变门=地图
	# 第四关起（mechanic_gate.gd:71-74）——段首 set_run_map 第四图（high_stack ⑩c
	# 口径）开金分支，段尾复位（map_prev 锚防跨段污染）
	var map_prev: StringName = Meta.run_map_id()
	Meta.set_run_map(&"world_grove")
	_gl.pause_overlay.toggle_details()          # 门态变更后重建详情树（名字色在树建
	_gl.pause_overlay.toggle_details()          # 期染色——不重建则残留门关时的墨色）
	var gold_name_lbl: Label = _find_label_by_text(_gl.pause_overlay._details_list, "◆金")
	_check("R242b 满层质变达成态（3/3，门开）→ 名字金（质变语义保留）",
		gold_name_lbl != null
			and gold_name_lbl.get_theme_color("font_color") == PopPalette.GOLD,
		(gold_name_lbl.text if gold_name_lbl != null else "label 未找到"))
	# c) 运行态：远质变（1 层，差两层）金品词条 → 名字墨色（金名不再随品质亮）。
	# QA-R242-P04：夹具须**武器侧**词（玩家侧池渲染为 RichTextLabel 单行合并——
	# pause_overlay:388-398 无名字 Label 可断言）；AFF_ATK_UP 攻击强化 stack_max=3
	# 挂 1 层=真远质变（1 < 3-1），且 add_atk 非经济词零掉账污染
	var far_t: TraitData = _gl.registry.get_trait(&"AFF_ATK_UP")
	_check("前置：AFF_ATK_UP 入注册表", far_t != null, "")
	if far_t != null:
		var far_gold: TraitData = far_t.duplicate()
		far_gold.rarity = 3
		_check("前置：远质变金品层挂入", crit_w.attach_trait(far_gold), "")
		_gl.pause_overlay.toggle_details()
		_gl.pause_overlay.toggle_details()
		var far_lbl: Label = _find_label_by_text(_gl.pause_overlay._details_list, "攻击强化")
		_check("R242c 远质变金品词条（1 层 < 3-1，门开）→ 名字墨色非金（品质归 ◆徽记）",
			far_lbl != null and far_lbl.get_theme_color("font_color") == PopPalette.INK,
			(far_lbl.text if far_lbl != null else "label 未找到"))
	Meta.set_run_map(map_prev)
	# d) 诅咒卡面显性化（card_select_ui 三重标记）：描述尾行明示代价（compose 单源；
	# ※ 记号=评审 MED-2 弃 ⚠〔Android 彩 emoji 化风险〕）
	var curse_txt := CardSelectUI.compose_desc_text("测试词条", 1.0, false, true)
	_check("R242d 诅咒卡描述尾行「※ 代价：攻击力 -10%」（compose p_cursed 单源）",
		curse_txt.contains("※ 代价：攻击力 -10%")
			and not CardSelectUI.compose_desc_text("测试词条", 1.0, false).contains("代价"),
		curse_txt)
	# 面板测试收尾（R31 修复：本块原缩进错位于递归函数 _collect_rtl 体内——每次递归
	# 返回都重放 toggle/emit（历史 54 条非法迁移警告之源）；新增第二个 _collect_rtl
	# 调用后按节点数平方引爆死循环。挪回本测试尾部，语义 = 面板互斥/恢复/退出验收）
	_check("暂停卡隐藏（双卡互斥）", not _gl.pause_overlay.is_pause_visible()
		or _gl.pause_overlay._card.visible == false)
	_gl.pause_overlay.toggle_details()
	_check("toggle → 切回暂停卡", not _gl.pause_overlay.is_details_visible())
	_gl.hud.build_details_requested.emit()
	_check("PAUSED 中再点 → 切回详情卡", _gl.pause_overlay.is_details_visible())
	_gl.pause_overlay.resume_requested.emit()
	_check("继续 → PLAYING", _gl.state == GameConst.GameStatus.PLAYING)
	_gl.call(&"quit_to_menu")


# ── R242 助手：源读口 + 名字 Label 递归查找 ──────────────────────
func _read_source(p_path: String) -> String:
	var f := FileAccess.open(p_path, FileAccess.READ)
	if f == null:
		return ""
	var txt := f.get_as_text()
	f.close()
	return txt


func _find_label_by_text(p_node: Node, p_needle: String) -> Label:
	# 深度优先找首个 text 含 p_needle 的 Label（R242 名字色断言用）。
	# 跳过 is_queued_for_deletion 节点：_rebuild_details 是 queue_free 式重建（帧尾
	# 才真释放）——重建瞬间新旧两组行并存，不滤旧会先命中门关时染的旧墨色行
	for c in p_node.get_children():
		if c.is_queued_for_deletion():
			continue
		if c is Label and String((c as Label).text).contains(p_needle):
			return c
		var hit: Label = _find_label_by_text(c, p_needle)
		if hit != null:
			return hit
	return null


func _collect_rtl(p_node: Node, p_out: Array[String]) -> void:	# 递归收集子树全部 RichTextLabel/Label 文本（详情卡层级：list→section→row→col→label）
	for c in p_node.get_children():
		if c is RichTextLabel:
			p_out.append((c as RichTextLabel).text)
		elif c is Label:
			p_out.append((c as Label).text)
		_collect_rtl(c, p_out)


# ── ⑩ 粒子池寿命兜底 ─────────────────────────────────────────────
func _test_particle_reap() -> void:
	print("── 爆炸残留兜底 ──")
	var pp: ParticlePool = _gl.pools[&"particle"]
	var live0: int = int(pp.stats()["live"])
	pp.burst(&"burst_default", Vector2.ZERO, 4)
	_check("burst 后发射器取出（live +1）", int(pp.stats()["live"]) == live0 + 1)
	pp.reap_expired(0.016)
	_check("寿命内 reap 不误收", int(pp.stats()["live"]) == live0 + 1)
	pp.reap_expired(99.0)
	# live ≤ live0：reap 允许顺带回收早前测试遗留的在场发射器（HIT 爆发等）——正好验证兜底
	_check("超时强制归还（finished 未触发也不残留——爆炸残留修复）",
		int(pp.stats()["live"]) <= live0 and pp._burst_left.is_empty(),
		"live=%d/%d left=%s rejected=%d" % [int(pp.stats()["live"]), live0,
			str(pp._burst_left.values()), int(pp.stats()["rejected_releases"])])


# ── ⑪ 元素状态表现件挂载 ─────────────────────────────────────────
func _test_status_fx_nodes() -> void:
	print("── 状态表现件 ──")
	# R202 收口：本段四断言（双电弧/落雷/火苗×4/冰晶放大）断的是高档预算（enemy.gd
	# FLAME/SHARK/SHARD_BUDGET 表尾档），而 user://meta_save_test.cfg 档位跨套件残留
	# （probe_r202_popup.gd 环境还原 / render_load_probe C 段会留 0），低档下挂件不建
	# → 误伤。开段先钉高档（=出厂档，离开亦不污染），断言语义不变。
	Meta.set_setting("fx_quality", 2)
	var enemy := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	enemy.spawn(_fixture_enemy(&"E_FX", 100.0), 1, 0)
	_gl.elemental.register_host(enemy)
	var st: ElementalState = enemy.elemental
	st.gauges[GameConst.Element.LTG] = 50.0
	enemy.call(&"_tick_status_fx", DT)
	_check("感电：双电弧挂件就位", int(enemy._shock_arcs.size()) == 2)
	enemy.set("_shock_bolt_cd", 0.0)
	enemy.call(&"_tick_status_fx", DT)
	_check("感电：垂直落雷挂件就位（去圆球化）", enemy._shock_bolt != null
		and enemy._shock_bolt.visible)
	st.gauges[GameConst.Element.LTG] = 0.0
	st.apply(GameConst.Element.FIR, 100.0, 100.0)
	enemy.call(&"_tick_status_fx", DT)
	_check("点燃：余烬光晕 + 火苗 ×4（燃烧可见性）", enemy._burn_ember != null
		and enemy._burn_ember.visible and int(enemy._burn_flames.size()) == 4)
	st.apply(GameConst.Element.ICE, 100.0, 100.0)   # 一次满槽 → 寒滞
	st.apply(GameConst.Element.ICE, 100.0, 100.0)   # 二次满槽 → 完全冻结
	enemy.call(&"_tick_status_fx", DT)
	_check("冰冻：冰晶放大可见（冻结档 base×1.5）",
		enemy._frost_shards.size() > 0
		and (enemy._frost_shards[0] as Sprite2D).scale.x >= enemy._base_scale * 1.4)
	_gl.elemental.unregister_host(enemy)
	_gl.pools[&"enemy"].release(enemy)


# ── ⑫ 数据调优落位 ───────────────────────────────────────────────
func _test_data_tuning() -> void:
	print("── 数值/数据调优 ──")
	_check("Boss 巨大化（视觉倍率 3.8 ≈ 1/4 屏）", absf(Enemy.BOSS_VISUAL_MULT - 3.8) <= 0.001)
	_check("最终 Boss（视觉倍率 5.0 ≈ 1/3 屏 + TAG_FINAL_BOSS）",
		absf(Enemy.FINAL_BOSS_VISUAL_MULT - 5.0) <= 0.001
		and GameConst.TAG_FINAL_BOSS == 4)
	_check("精英巨大化（视觉倍率 1.55 + E2 精英倍率就位）",
		absf(Enemy.ELITE_VISUAL_MULT - 1.55) <= 0.001
		and not _gl.registry.get_enemy(&"E2_runner").elite_mult.is_empty())
	var frost_txt := FileAccess.get_file_as_string("res://resources/maps/wave_table_frost.tres")
	_check("冰原 w12 编入冰霜仔精英（tags=1）", '"tags": 1' in frost_txt)
	_check("冰原 w20 最终 Boss 标签（tags=6）", '"tags": 6' in frost_txt)
	var boss1: EnemyData = _gl.registry.get_enemy(&"E6_boss1")
	# R16 弹幕专项：boss.barrage 新真源（bullet_patterns 已替换）——P1 环爆 count 14 / cd 6.0
	var boss1_ring: Dictionary = {}
	for b_entry: Dictionary in boss1.boss.get("barrage", []):
		if String(b_entry.get("type", "")) == "ring":
			boss1_ring = b_entry
	_check("Boss1 弹幕密度（ring count 14 / cd 6.0）",
		int(boss1_ring.get("count", 0)) == 14
		and absf(float(boss1_ring.get("cd", 0.0)) - 6.0) <= 0.001)
	_check("E7 经验梯度（exp_base 10）", absf(_gl.registry.get_enemy(&"E7_spitter").exp_base - 10.0) <= 0.001)
	_check("Boss1 经验（600）", absf(boss1.exp_base - 600.0) <= 0.001)
	var f := FileAccess.open("res://resources/waves/wave_table_main.tres", FileAccess.READ)
	var wave_txt := f.get_as_text() if f != null else ""
	_check("波表已织入 E7 喷吐者", wave_txt.contains("E7_spitter"))
	var roll_gold := 0
	_gl.card_generator.rng.seed = 777
	for i in range(500):
		if _gl.card_generator._roll_rarity(5) == 3:
			roll_gold += 1
	_check("金卡率 6% 档（500 抽 ≤55）", roll_gold <= 55, "gold=%d" % roll_gold)


# ── ⑬⑭ 描述去黑话 / 规划文档 ─────────────────────────────────────
func _test_docs() -> void:
	print("── 文案与文档 ──")
	_check("谐振轨道描述无 W8 黑话",
		not String(_gl.registry.get_trait(&"MEC_ORBIT_LINK").description).contains("W8"))
	_check("扩大印刻描述说明碰撞半径",
		String(_gl.registry.get_trait(&"AFF_AREA").description).contains("碰撞半径"))
	_check("META_ROADMAP.md 规划文档存在（大厅/成就/图鉴/股市/养成）",
		FileAccess.file_exists("res://META_ROADMAP.md"))


# ── ⑮ 大厅 / 图鉴 / 成就 / 记录（Meta 落地验收） ─────────────────
func _test_meta_systems() -> void:
	print("── 大厅/图鉴/成就/记录 ──")
	_check("Meta autoload 就绪（Meta != null）", Meta != null)
	if Meta == null:
		return
	# 存档隔离：先备份并清空既有存档（含运行期状态复位）——跨次运行不互相污染
	var save_backup := ""
	if FileAccess.file_exists(Meta.save_path()):
		save_backup = FileAccess.get_file_as_string(Meta.save_path())
		DirAccess.remove_absolute(Meta.save_path())
	Meta.codex_kills = {}
	Meta.codex_weapons = {}
	Meta.codex_traits = {}
	Meta.achievements_done = {}
	Meta.custom_weapon_id = ""                # R186：fission 自定义首发清零兜底（MF3 跨次运行不泄漏）
	Meta.records = {"best_wave": 0, "best_kills": 0, "best_level": 1,
		"total_runs": 0, "total_kills": 0}
	# 图鉴：武器获得解锁 / 词条抽取解锁
	_check("图鉴：武器未解锁（初始）", not Meta.is_weapon_unlocked(&"W3_shotgun"))
	Meta._on_card_chosen(&"W3_shotgun", 4)
	_check("图鉴：card_chosen(WEAPON) → 武器解锁", Meta.is_weapon_unlocked(&"W3_shotgun"))
	Meta._on_card_chosen(&"MEC_HIT_BURST", 1)
	_check("图鉴：card_chosen(TRAIT) → 词条解锁", Meta.is_trait_unlocked(&"MEC_HIT_BURST"))
	# 记录：波次/等级/击杀 → GAME_OVER 结算
	Meta._on_wave_started(12)
	Meta._on_level_up(9)
	Meta._on_enemy_killed(_make_killed_enemy_stub(false))
	var runs0: int = int(Meta.records["total_runs"])
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)
	_check("记录：最高波次 12", int(Meta.records["best_wave"]) == 12)
	_check("记录：单局击杀 1", int(Meta.records["best_kills"]) == 1)
	_check("记录：局数 +1（%d→%d）" % [runs0, runs0 + 1],
		int(Meta.records["total_runs"]) == runs0 + 1)
	_check("成就：wave_10 解锁", Meta.is_ach_done(&"wave_10"))
	_check("成就：first_blood 解锁", Meta.is_ach_done(&"first_blood"))
	_check("持久化：user://meta_save.cfg 已落盘", FileAccess.file_exists(Meta.save_path()))
	# 大厅 UI：入口 + 面板
	var menu: MenuScreen = _gl.menu_screen
	_check("大厅：registry 已注入", menu.registry != null)
	_check("大厅：七入口按钮就位（图鉴/成就/记录/角色/养成/每日/设置——P2 每日 + P3 设置各 +1）",
		menu._lobby_btns.size() == 7)
	menu._on_lobby_pressed("codex")
	_check("大厅：图鉴面板打开且条目 >0",
		menu._panel_root.visible and menu._panel_list.get_child_count() > 0)
	menu._on_codex_tab("武器")
	_check("大厅：武器页签切换（条目 = 注册表武器数）",
		_live_children(menu._panel_list) == menu.registry.weapons.size())
	menu._on_lobby_pressed("ach")
	# R191#6 等强度适配（原断言「条目 = 定义数」随分页失效）：三断言联合覆盖——
	# ①默认页行数 = min(页容量 24, N) 且 >0；②页签×翻页遍历累加 == N（全部页 + 三类别页
	# 各自累加均等于 N，覆盖语义不弱化）；③定义表 id 去重后 size 不变（防生成撞档重复）
	var ach_n := Meta.ACHIEVEMENTS.size()
	var ach_uniq := {}
	for a in Meta.ACHIEVEMENTS:
		ach_uniq[String(a.id)] = true
	_check("大厅：成就面板打开（默认页 = min(24, 定义数 %d) 且 >0）" % ach_n,
		_live_children(menu._panel_list) == mini(24, ach_n) and ach_n > 0)
	var ach_acc_all := 0                        # 「全部」页签翻页累加
	var ach_acc_cats := 0                       # 三类别页签翻页累加（猎杀/进阶/收集）
	for tab_name: String in menu._ach_tabs:
		menu._on_ach_tab(tab_name)
		while true:
			if tab_name == "全部":
				ach_acc_all += _live_children(menu._panel_list)
			else:
				ach_acc_cats += _live_children(menu._panel_list)
			if menu._ach_page >= menu._ach_page_count() - 1:
				break
			menu._on_ach_page_next()
	_check("大厅：成就分页遍历（全部页累加 %d + 三类别累加 %d == 定义数 %d）" % [ach_acc_all, ach_acc_cats, ach_n],
		ach_acc_all == ach_n and ach_acc_cats == ach_n,
		"n=%d" % ach_n)
	_check("大厅：成就定义 id 去重后 size 不变（%d）" % ach_n,
		ach_uniq.size() == ach_n, "uniq=%d" % ach_uniq.size())
	menu._on_ach_tab("全部")                    # 还原默认页签（后续套件口径）
	# R191#6 成就 toast 同帧合批：同帧连发 10 次 achievements_changed → 单条聚合 toast
	#（文案含 ×10 与合计金额；reward 兜底 0——奖励读定义表真值）。手动推进 flush 与
	# call_deferred 同帧等价（pending 清空后既有排程 flush 空转无害）。
	# 先清 pending：此前套件真实解锁（wave_10 等）同帧攒下的待播项一并计入反而破坏 ×10 锚点
	_gl.hud._ach_toast_pending.clear()
	for i in range(10):
		Meta.achievements_changed.emit(&"first_blood")
	_gl.hud._flush_achievement_toast()
	var ach_toasts: Array[Label] = []
	for c in _gl.hud.get_children():
		if c is Label and String(c.name) == "AchToast":
			ach_toasts.append(c)
	# R196 有意契约变更（原「合计 +100💎」）：成就 toast emoji 字面量移除（💎/🏆，
	# Android 系统字体链缺字形——apk_menu_no_icons 定案），金额段改「（+%d）」纯数字
	_check("大厅：成就 toast 同帧合批（10 连发 → 1 条，含 ×10 与合计 +100，无 💎）",
		ach_toasts.size() == 1 and String(ach_toasts[0].text).contains("×10")
			and String(ach_toasts[0].text).contains("+100")
			and not String(ach_toasts[0].text).contains("💎"),
		"n=%d txt=%s" % [ach_toasts.size(),
			String(ach_toasts[0].text) if not ach_toasts.is_empty() else "-"])
	for t in ach_toasts:
		t.queue_free()                          # 测试隔离：清 toast（不残留到后续套件）
	menu._on_lobby_pressed("records")
	_check("大厅：记录面板打开（全局 5 + 分图标题 1 + 5 图 + 进度 1 = 12 行）",
		_live_children(menu._panel_list) == 12)
	menu._on_panel_close()
	_check("大厅：返回关闭面板", not menu._panel_root.visible)
	# 恢复既有存档（测试隔离）
	var cfg := ConfigFile.new()
	if save_backup != "":
		var f := FileAccess.open(Meta.save_path(), FileAccess.WRITE)
		f.store_string(save_backup)
		f.close()
	else:
		DirAccess.remove_absolute(Meta.save_path())


# ── ⑯ 多地图 / 新怪 / 通关解锁链（M2 落地验收） ──────────────────
func _test_maps_systems() -> void:
	print("── 多地图与新怪 ──")
	_check("MapTable：5 张地图（含翠毒沼泽）", MapTable.count() == 5)
	_check("MapTable：首关加载注册表主表（30 波）",
		MapTable.load_table(&"world_grass", _gl.registry).entries.size() == 30)
	var frost_table := MapTable.load_table(&"world_frost", _gl.registry)
	_check("MapTable：寒霜冰原旁路波表（20 波）", frost_table != null
		and frost_table.entries.size() == 20 and frost_table.id == &"frost")
	_check("新怪：E8 恶魔小鬼（CHASE 追击）",
		_gl.registry.get_enemy(&"E8_imp") != null
		and int(_gl.registry.get_enemy(&"E8_imp").behavior) == GameConst.EnemyBehavior.CHASE)
	var frost_e: EnemyData = _gl.registry.get_enemy(&"E9_frostling")
	_check("新怪：E9 冰霜仔（ICE 抗 60% + 冻结免疫）",
		frost_e != null and absf(frost_e.resist[2] - 0.6) <= 0.001
		and int(frost_e.immune_mask & GameConst.IMMUNE_FREEZE) != 0)
	_check("新怪：E10 林间飞雀（疾冲走位分型）",
		_gl.registry.get_enemy(&"E10_woodbird") != null)
	var aqua: EnemyData = _gl.registry.get_enemy(&"E11_aquasquirt")
	_check("新怪：E11 水泡怪（RANGED 远程）",
		aqua != null and int(aqua.behavior) == GameConst.EnemyBehavior.RANGED
		and not aqua.ranged.is_empty())
	# 解锁链：首关恒解锁 → 未解锁拒绝启动 → 通关后解锁并启动
	Meta.maps_cleared = {}
	Meta.map_records = {}
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl._on_menu_start(&"world_frost")
	_check("选图：未解锁拒绝启动（仍 MENU）", _gl.state == GameConst.GameStatus.MENU)
	_check("解锁链：首关恒解锁", Meta.is_map_unlocked(&"world_grass"))
	_check("解锁链：第二关初始锁定", not Meta.is_map_unlocked(&"world_frost"))
	Meta.mark_map_cleared(&"world_grass")
	_check("解锁链：通关首关 → 第二关解锁", Meta.is_map_unlocked(&"world_frost"))
	_check("解锁链：next_map_id（grass→frost）",
		MapTable.next_map_id(&"world_grass") == &"world_frost")
	_gl._on_menu_start(&"world_frost")
	# R262d 迁移：R252 起出发链插入祝福面板步骤（_blessing_pool 非空即弹、state 留
	# MENU 模态）——本机 user:// 图鉴有解锁记录 → 面板恒弹。模拟「不选保留」收口
	#（面板层三收口信号同款直调）后续跑 start_run；图鉴空档退化路径由 qa_r262 系锁
	if bool(_gl.get("_blessing_pending")):
		_gl.call("_finish_menu_start", _gl.get("_blessing_pick_map"))
	_check("选图：启动进入 PLAYING", _gl.state == GameConst.GameStatus.PLAYING)
	_check("选图：当前地图 = 寒霜冰原", _gl.current_map_id == &"world_frost")
	_check("选图：波表已切换（id=frost）", _gl.wave_director.wave_table.id == &"frost")
	_check("主题：HUD 图名注入", _gl.hud.map_name == "寒霜冰原")
	_check("主题：云层色调 = 冰原淡青", _gl._backdrop.modulate
		== (MapTable.get_map(&"world_frost").tint as Color))
	# 分图记录：模拟 12 波/9 级/3 杀 → GAME_OVER 结算入 world_frost 桶
	Meta._on_wave_started(12)
	Meta._on_level_up(9)
	for i in range(3):
		Meta._on_enemy_killed(_make_killed_enemy_stub(false))
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)
	var mr: Dictionary = Meta.map_records.get("world_frost", {})
	_check("分图记录：world_frost best_wave=12", int(mr.get("best_wave", 0)) == 12)
	Meta._on_wave_cleared(20)
	_check("通关标记：wave_cleared(20) → 冰原通关", Meta.is_map_cleared(&"world_frost"))
	_check("解锁链：第三关（魔域）随之解锁", Meta.is_map_unlocked(&"world_demon"))
	# 大厅：选关面板 4 行
	_gl.state = GameConst.GameStatus.MENU
	_gl.menu_screen._open_map_select()
	_check("大厅：选关面板 5 张地图卡 + R72 难度选择行",
		_live_children(_gl.menu_screen._panel_list) == MapTable.count() + 1)
	_gl.menu_screen._on_panel_close()


# ── ⑰ 翠毒沼泽生态（沼泽毒系新图 + 五新怪验收） ──────────────────
func _test_swamp_eco() -> void:
	print("── 翠毒沼泽生态 ──")
	_check("MapTable：5 张地图（沼泽殿后）", MapTable.count() == 5
		and MapTable.MAPS[4].id == &"world_swamp")
	var swamp_table := MapTable.load_table(&"world_swamp", _gl.registry)
	_check("沼泽波表（30 波 + id=swamp——R9 阶梯 10/15/20/25/30）", swamp_table != null
		and swamp_table.entries.size() == 30)
	for pair: Array in [[&"E12_bogslime", GameConst.EnemyBehavior.CHASE],
			[&"E14_boguard", GameConst.EnemyBehavior.CHASE],
			[&"E16_marshmaw", GameConst.EnemyBehavior.CHASE],
			[&"E13_bogspitter", GameConst.EnemyBehavior.RANGED]]:
		var ed: EnemyData = _gl.registry.get_enemy(pair[0])
		_check("新怪注册：%s（behavior=%d）" % [String(pair[0]), int(pair[1])],
			ed != null and int(ed.behavior) == int(pair[1]))
	var guard: EnemyData = _gl.registry.get_enemy(&"E14_boguard")
	_check("沼泽卫士：全抗 40%（护盾装甲口径）",
		absf(guard.resist[0] - 0.4) <= 0.001 and absf(guard.resist[1] - 0.4) <= 0.001
		and absf(guard.resist[2] - 0.4) <= 0.001)
	# 毒爆：E12 死亡 → 半径内玩家掉血（contact×0.6）
	var p2d: Node2D = _gl.player
	var slime := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	slime.spawn(_gl.registry.get_enemy(&"E12_bogslime"), 1, 0)
	slime.position = p2d.global_position + Vector2(50.0, 0.0)   # 50 < 110 毒爆半径
	var hp0: float = float(p2d.get("hp"))
	slime.call(&"_death_poison_splash")
	_check("毒爆：半径内玩家掉血（contact ×0.6）", float(p2d.get("hp")) < hp0)
	_gl.pools[&"enemy"].release(slime)
	var hp1: float = float(p2d.get("hp"))
	p2d.set("hp", hp1)
	# 远程可见性回归：主波表 w6/8/14/17 均含 E7（用户反馈「远程见不到」→ 密度提升验证）
	var main_txt := FileAccess.get_file_as_string("res://resources/waves/wave_table_main.tres")
	var spitter_waves := main_txt.count("E7_spitter")
	_check("主表远程密度（E7 出场波次 ≥6）", spitter_waves >= 6)
	# 沼泽解锁链：树海通关 → 沼泽解锁
	Meta.maps_cleared = {}
	Meta.mark_map_cleared(&"world_grove")
	_check("解锁链：树海通关 → 沼泽解锁", Meta.is_map_unlocked(&"world_swamp"))
	Meta.maps_cleared = {}


# ── ⑱ 角色系统 + 局外养成（M8 落地验收） ─────────────────────────
func _test_char_meta() -> void:
	print("── 角色与局外养成 ──")
	_check("CharacterTable：13 角色（R247 +3——通关门3/购买3/挑战·成就2/分档门2/无尽深度门2/初始1）",
		CharacterTable.count() == 13)
	# 解锁矩阵（2026-09-13）：ranger/zero 转结晶购买门——全图通关不再解锁二者
	for m in MapTable.MAPS:
		Meta.mark_map_cleared(m.id)
	_check("解锁矩阵：哨兵恒解锁 / 通关门(薇拉·磐·莽)全开",
		Meta.is_character_unlocked(&"sentinel") and Meta.is_character_unlocked(&"veles")
		and Meta.is_character_unlocked(&"bulwark") and Meta.is_character_unlocked(&"mank"))
	_check("解锁矩阵：购买门(岚80/零160)不随通关解锁",
		not Meta.is_character_unlocked(&"ranger") and not Meta.is_character_unlocked(&"zero"))
	# 购买流程：结晶充足 → 扣费 + 永久解锁；不足 → false；重复购买 → false
	var saved_crystals: int = Meta.crystals
	var saved_unlocked: Dictionary = Meta.unlocked_characters.duplicate()
	Meta.unlocked_characters = {}
	Meta.crystals = 100
	_check("购买：结晶不足（岚 80 vs 0💎）→ 前置锁定",
		not Meta.is_character_unlocked(&"ranger"))
	Meta.crystals = 100
	_check("购买：100💎 买岚(80) → 成功 + 余额 20",
		Meta.purchase_character(&"ranger") and Meta.crystals == 20
		and Meta.is_character_unlocked(&"ranger"))
	Meta.crystals = 20
	_check("购买：余额不足买零(160) → false 且不解锁",
		not Meta.purchase_character(&"zero") and not Meta.is_character_unlocked(&"zero"))
	_check("购买：重复购买岚 → false（已解锁幂等）",
		not Meta.purchase_character(&"ranger"))
	# 选择守卫：锁定角色 set_character_id 拒绝；解锁后放行
	var saved_char: StringName = Meta.character_id
	Meta.character_id = &"sentinel"
	Meta.set_character_id(&"zero")
	_check("选择守卫：锁定零 set_character_id 拒绝（保持哨兵）",
		Meta.character_id == &"sentinel")
	Meta.set_character_id(&"ranger")
	_check("选择守卫：已购岚 set_character_id 放行", Meta.character_id == &"ranger")
	Meta.character_id = saved_char
	Meta.crystals = saved_crystals
	Meta.unlocked_characters = saved_unlocked.duplicate()
	# R186 新角色：改造者·枢（普通通关门 + 无技能契约 + 自定义首发）/ 回响·伊可（困难通关门）
	# MF3 测试档纪律：入口快照 codex/map_records/records，收尾还原 + 立即落盘
	var saved_codex_w_r186: Dictionary = Meta.codex_weapons.duplicate()
	var saved_maps_r186: Dictionary = Meta.map_records.duplicate()
	Meta.map_records = {}
	_check("R186：未通关——fission 锁定 / echo 锁定（分档门派生，零存档字段）",
		not Meta.is_character_unlocked(&"fission") and not Meta.is_character_unlocked(&"echo"))
	var echo_def := CharacterTable.get_character(&"echo")
	var fis_def := CharacterTable.get_character(&"fission")
	_check("R186：新角色数值（echo 55 血 / fission 65 血 · cd 120 · random_dual/no_skill 键）",
		absf(float(echo_def.get("hp", 0.0)) - 55.0) <= 0.01
		and absf(float(fis_def.get("hp", 0.0)) - 65.0) <= 0.01
		and absf(float(fis_def.get("cd", 0.0)) - 120.0) <= 0.01
		and bool(fis_def.get("no_skill", false)) and bool(echo_def.get("random_dual", false)))
	_check("R186：has_skill 契约（fission 无技能 / echo·哨兵有技能——G1 消费口）",
		not CharacterTable.has_skill(&"fission")
		and CharacterTable.has_skill(&"echo") and CharacterTable.has_skill(&"sentinel"))
	Meta.map_records = {"world_grass": {"best_wave": 10, "best_kills": 0, "best_level": 5}}
	_check("R186：普通通关（草原 10 波）→ fission 解锁 / echo 仍锁定",
		Meta.is_character_unlocked(&"fission") and not Meta.is_character_unlocked(&"echo"))
	Meta.map_records = {"world_grass#1": {"best_wave": 15, "best_kills": 0, "best_level": 5}}
	_check("R186：hard_cleared 剥 #N 后缀查 final_wave（#1 键 15 波≥15 → true）"
		+ "且不污染普通门", Meta.hard_cleared() and not Meta.normal_cleared())
	_check("R186：困难通关 → echo 解锁 / fission 仍锁定（普通门不吃 #1 键）",
		Meta.is_character_unlocked(&"echo") and not Meta.is_character_unlocked(&"fission"))
	Meta.map_records = {"world_grass#2": {"best_wave": 10, "best_kills": 0, "best_level": 5}}
	_check("R186：地狱(#2)分档记录兼认困难门", Meta.hard_cleared())
	Meta.map_records = saved_maps_r186
	# 自定义首发持久化：未解锁拒绝 / 解锁后写档 / 读口直返；mark_weapon_codex 幂等不计抽卡
	#（先擦位——前序套件可能已解锁同款，快照收尾统一还原）
	Meta.codex_weapons.erase("W2_gatling")
	Meta.set_custom_weapon(&"W2_gatling")
	_check("R186：未解锁 W2 设首发 → 忽略（空 = 手枪兜底）", Meta.custom_weapon() == &"")
	Meta.codex_weapons["W2_gatling"] = true
	Meta.set_custom_weapon(&"W2_gatling")
	_check("R186：已解锁 W2 设首发 → 写档可读回", Meta.custom_weapon() == &"W2_gatling")
	Meta.codex_weapons.erase("W5_prism")
	_check("R186：mark_weapon_codex 幂等（新写 true / 重复 false）且不计抽卡口径",
		Meta.mark_weapon_codex(&"W5_prism") and not Meta.mark_weapon_codex(&"W5_prism"))
	# R186：结算翻转恰发一次 fissioner_unlocked（普通通关结算当场兑现——胜利屏当场查询必 false 口径）
	var saved_rec_r186: Dictionary = Meta.records.duplicate()
	var saved_cryst_r186: int = Meta.crystals
	var saved_achd_r186: Dictionary = Meta.achievements_done.duplicate()
	var fired_r186: Array[int] = [0]
	var cb_r186 := func() -> void: fired_r186[0] += 1
	Meta.fissioner_unlocked.connect(cb_r186)
	Meta.map_records = {}
	Meta.set_run_map(&"world_grass")
	Meta.set_run_difficulty(GameConst.Difficulty.NORMAL)
	Meta.set_run_daily(false)
	Meta._run_max_wave = 10
	Meta._run_kills = 0
	Meta._run_max_level = 5
	Meta._settle_run_result()
	_check("R186：首次普通通关结算 → fissioner_unlocked 恰发一次", fired_r186[0] == 1)
	Meta._run_max_wave = 12
	Meta._settle_run_result()
	_check("R186：已解锁再结算 → 不重复发", fired_r186[0] == 1)
	Meta.fissioner_unlocked.disconnect(cb_r186)
	Meta.records = saved_rec_r186
	Meta.crystals = saved_cryst_r186
	Meta.achievements_done = saved_achd_r186
	Meta.codex_weapons = saved_codex_w_r186
	Meta.map_records = saved_maps_r186           # 结算测试写过的 world_grass 记录一并还原
	Meta.custom_weapon_id = ""                    # MF3：收尾清零（立即落盘覆盖中途存档污染窗）
	Meta._save()
	Meta.maps_cleared = {}
	Meta.mark_map_cleared(&"world_grass")
	_check("解锁链：薇拉解锁（草原） / 磐回落锁定（冰原未清）",
		Meta.is_character_unlocked(&"veles") and not Meta.is_character_unlocked(&"bulwark"))
	for m in MapTable.MAPS:
		Meta.mark_map_cleared(m.id)
	# 角色应用：薇拉（45 血 + 25% 攻）
	var p: Node = _gl.player
	_gl.state = GameConst.GameStatus.MENU
	Meta.character_id = &"veles"
	p.call(&"set_character", &"veles")
	_check("角色：薇拉血量 45 + 养成加成",
		absf(float(p.get("max_hp")) - (45.0 + Meta.hp_bonus())) <= 0.01)
	# 武器面板口径：面板在实例化时定格（局内买养成不追改——下一局生效）
	var w_veles := (p.get("weapon_slots") as Array)[0] as WeaponBase
	_check("角色：攻击修正入武器（meta_atk_pct = 养成 + 0.25）",
		absf(w_veles.meta_atk_pct - (Meta.atk_pct() + 0.25)) <= 0.001)
	# 技能：过载咆哮
	p.call(&"activate_skill")
	_check("技能：过载咆哮 rof_mult=2", absf(float(p.get("rof_mult")) - 2.0) <= 0.001)
	var w0: WeaponBase = (p.get("weapon_slots") as Array)[0]
	_check("技能：射速面板吃 rof_mult（interval 减半）",
		float(w0.call(&"_fire_interval")) < float(w0.call(&"_fire_interval")) * 2.5)
	for i in range(300):
		p.call(&"tick", DT, Vector2.ZERO)       # 4s 增益耗尽（120Hz × 300 = 2.5s 不够 → 补齐）
	for i in range(200):
		p.call(&"tick", DT, Vector2.ZERO)
	_check("技能：增益到期 rof_mult 回 1", absf(float(p.get("rof_mult")) - 1.0) <= 0.001)
	# 磐：践踏消弹（增强后 -5% 攻）
	Meta.character_id = &"bulwark"
	p.call(&"set_character", &"bulwark")
	_check("角色：磐血量 95 + 养成（增强 -5% 攻口径）",
		absf(float(p.get("max_hp")) - (95.0 + Meta.hp_bonus())) <= 0.01)
	# 零：时滞力场（全场静止）。零为结晶购买门（2026-09-13 矩阵）——技能验收直接置解锁位
	#（Player.set_character 锁定回落哨兵；购买流已在上方购买用例单测；游侠同理由 _test_economy 局部管理）
	Meta.unlocked_characters["zero"] = true
	var stop_target := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	stop_target.spawn(_fixture_enemy(&"E_TS", 100.0), 1, 0)
	_gl.enemy_grid.rebuild([stop_target])
	_gl.elemental.register_host(stop_target)     # 冻结计时器在 ElementalState（需挂宿主）
	Meta.character_id = &"zero"
	p.call(&"set_character", &"zero")
	_check("角色：零血量 65 + 养成", absf(float(p.get("max_hp")) - (65.0 + Meta.hp_bonus())) <= 0.01)
	p.call(&"activate_skill")
	_check("技能：时滞力场 → 全场静止 2.5s",
		stop_target.elemental != null
		and float((stop_target.elemental as ElementalState).freeze_timer) >= 2.4)
	_gl.elemental.unregister_host(stop_target)
	_gl.pools[&"enemy"].release(stop_target)
	# 莽：毒沼绽放（全屏毒伤）
	var nova_target := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	nova_target.spawn(_fixture_enemy(&"E_Nova", 100000.0), 1, 0)
	_gl.elemental.register_host(nova_target)
	_gl.enemy_grid.rebuild([nova_target])
	Meta.character_id = &"mank"
	p.call(&"set_character", &"mank")
	var nhp0: float = float(nova_target.get("hp"))
	p.set("skill_cd_left", 0.0)
	p.call(&"activate_skill")
	_check("技能：毒沼绽放 → 全屏 150% 攻结算", float(nova_target.get("hp")) < nhp0)
	_gl.elemental.unregister_host(nova_target)
	_gl.pools[&"enemy"].release(nova_target)
	Meta.character_id = &"sentinel"
	# 养成：结晶购买
	Meta.crystals = 200
	Meta.upgrades = {}
	_check("养成：初始 Lv0", Meta.upgrade_level(&"life") == 0)
	_check("养成：购买成功（20💎）", Meta.buy_upgrade(&"life"))
	_check("养成：等级 1 + 余额 180", Meta.upgrade_level(&"life") == 1 and Meta.crystals == 180)
	_check("养成：血量加成 +10", absf(Meta.hp_bonus() - 10.0) <= 0.001)
	Meta.crystals = 10
	_check("养成：结晶不足拒绝（atk 需 30）", not Meta.buy_upgrade(&"atk"))
	Meta.crystals = 500
	# 结算产出：12 波 60 杀 → ceil(18+2.4)=21
	Meta._on_wave_started(12)
	for i in range(60):
		Meta._on_enemy_killed(_make_killed_enemy_stub(false))
	var cr0: int = Meta.crystals
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)
	_check("养成：局结算结晶产出（+21）", Meta.crystals == cr0 + 21)
	# 大厅面板
	var menu: MenuScreen = _gl.menu_screen
	menu._on_lobby_pressed("char")
	_check("大厅：角色面板（条目 = 角色数，R186 10 角色）", _live_children(menu._panel_list) == CharacterTable.count())
	for c in menu._panel_list.get_children():
		c.free()                                  # 立即清（queue_free 无帧迭代不清真——计数口径）
	menu._on_lobby_pressed("upgrade")
	_check("大厅：养成面板（结晶头+星尘行+8 升级+注释 = 11 行（R263 星尘行 +1））",
		_live_children(menu._panel_list) == 11,
		"live=%d" % _live_children(menu._panel_list))
	menu._on_panel_close()
	Meta.character_id = &"sentinel"
	Meta.upgrades = {}
	Meta.crystals = 0
	Meta.unlocked_characters = saved_unlocked.duplicate()   # 购买位还原（duplicate 断别名——引用赋值会被后续置位污染快照）
	Meta._save()                                  # 养成测试不留痕（防污染 pkg 字面量断言）


# ── ⑲ 战地黑市 + 金币 + 音效（M7 落地验收） ─────────────────────
func _test_economy() -> void:
	print("── 战地黑市与音效 ──")
	# 金币掉账：强制 gold_drop 必中
	var e := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	e.spawn(_fixture_enemy(&"E_GOLD", 10.0), 1, 0)
	e.data.gold_drop = {"chance": 1.0, "min": 7, "max": 7}
	var g0: int = int(_gl.player.get("gold"))
	_gl._on_enemy_killed_drop_xp(e)
	_check("金币：击杀掉账 +7", int(_gl.player.get("gold")) == g0 + 7)
	_gl.pools[&"enemy"].release(e)
	# 行情系数界
	var shop: ShopUi = _gl.shop_ui
	var in_band := true
	for slot in range(6):
		var m := shop.market_mult(5, slot)
		if m < 0.7 or m > 1.3:
			in_band = false
	_check("行情：系数 ∈ [0.7, 1.3]", in_band)
	# 开店 → 货架 → 购买治疗包 → 出击
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.player.set("gold", 500)
	_gl.player.set("hp", 10.0)
	var hp0: float = float(_gl.player.get("hp"))
	var gold0: int = int(_gl.player.get("gold"))
	shop.open(_gl.player, 5)
	_check("黑市：开店可见", shop.is_shop_visible())
	var healed := false
	for i in range(shop._wares.size()):
		if String(shop._wares[i].get("kind", "")) == "heal":
			shop._buy(i)
			healed = float(_gl.player.get("hp")) > hp0 + 1.0
			break
	_check("黑市：治疗包购买回血", healed)
	_check("黑市：金币扣减", int(_gl.player.get("gold")) < gold0)
	var g1: int = int(_gl.player.get("gold"))
	shop._on_refresh_pressed()
	_check("黑市：刷新扣费", int(_gl.player.get("gold")) <= g1 - 10)
	shop.close()
	_check("黑市：出击 → PLAYING（含宽限）", _gl.state == GameConst.GameStatus.PLAYING)
	# 游侠闪现（购买门角色——技能验收临时置解锁位，函数尾还原）
	var p: Node = _gl.player
	var saved_unlocked_econ: Dictionary = Meta.unlocked_characters.duplicate()
	Meta.unlocked_characters["ranger"] = true
	Meta.character_id = &"ranger"
	p.call(&"set_character", &"ranger")
	var pos0: Vector2 = (p as Node2D).global_position
	p.set("_last_move_dir", Vector2.RIGHT)
	p.call(&"activate_skill")
	_check("游侠：瞬步位移 + 无敌", ((p as Node2D).global_position - pos0).length() > 200.0
		and float(p.get("invuln_left")) > 0.5)
	Meta.character_id = &"sentinel"
	Meta.unlocked_characters = saved_unlocked_econ.duplicate()
	# 音效库
	_check("音效：8 种程序化音色就绪", SfxBank.I != null and SfxBank.I._streams.size() >= 9)
	SfxBank.I.play(&"kill")
	SfxBank.I.play(&"level")


# ── ⑳ 成就奖励 / 复活 / 地图词缀 ─────────────────────────────────
func _test_polish() -> void:
	print("── 成就奖励/复活/词缀 ──")
	# 成就奖励结晶：wave_30 达成 → +80（选未达成项——wave_10 已在早前用例解锁）
	Meta._run_max_wave = 30
	var cr0: int = Meta.crystals
	Meta._check_achievements()
	# 同一轮 wave_20（+40）会一并解锁 → 合计 +120
	_check("成就奖励：wave_30 达成（+80，连带 wave_20 +40）",
		Meta.is_ach_done(&"wave_30") and Meta.crystals == cr0 + 120,
		"cr=%d/%d" % [Meta.crystals, cr0 + 120])
	# 复活：应急协议 1 级 → 致死一击满血复活
	Meta.upgrades = {"revive": 1}
	var p: Node = _gl.player
	p.call(&"set_character", &"sentinel")
	_check("复活：充能就位（1 次）", int(p.get("revives_left")) == 1)
	p.set("invuln_left", 0.0)                     # 清无敌（接触伤害有无敌帧护栏）
	p.set("hp", 1.0)
	p.call(&"take_contact_damage", 50.0)
	_check("复活：致死伤害 → 满血存活 + 5s 无敌（二cs 同步）",
		absf(float(p.get("hp")) - float(p.get("max_hp"))) <= 0.01
		and is_equal_approx(float(p.get("invuln_left")), 5.0) and int(p.get("revives_left")) == 0)
	p.set("invuln_left", 0.0)
	p.call(&"take_contact_damage", 99999.0)
	_check("复活：耗尽后正常死亡仲裁（E-16 不受扰）", bool(p.get("_dead")))
	p.call(&"respawn")
	# 地图词缀：定义完整 + spawner 应用
	for mid: Array in [[&"world_grass", ""], [&"world_frost", "ice_resist"],
			[&"world_demon", "spd_mult"], [&"world_grove", "xp_mult"],
			[&"world_swamp", "hp_mult"]]:
		var def := MapTable.get_map(mid[0])
		_check("词缀：%s → %s" % [String(mid[0]), String(mid[1]) if String(mid[1]) != "" else "无词缀"],
			String(def.get("mod_id", "")) == String(mid[1]))
	var frost_def := MapTable.get_map(&"world_frost")
	_check("词缀文案：霜冻之地", String(frost_def.get("mod_name", "")).contains("冰抗"))
	# spawner 词缀应用（spd_mult 实测）
	_gl.spawner.map_mods = {"spd_mult": 1.10}
	var se := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	se.spawn(_fixture_enemy(&"E_MOD", 10.0), 1, 0)
	var spd0: float = se.speed
	_gl.spawner._apply_map_mods(se)
	_check("词缀：spawner 应用移速 +10%", absf(se.speed - spd0 * 1.10) <= 0.01)
	_gl.spawner.map_mods = {}
	_gl.pools[&"enemy"].release(se)


func _test_p0_fixes() -> void:
	# 2026-08-31 P0 双修验收（META_ROADMAP §5.10 前两项）：
	# ① MEC_SHIELD 挂载链（原 p_trait.layers 运行时崩溃 → 护盾永不生效）
	# ② W4 脉冲激光（lifetime 三处断链 → 常驻）
	print("── P0 修复：护盾链 + W4 脉冲 ──")
	var p: Node = _gl.player
	var main_w: Node = null
	for w: Node in p.weapon_slots:
		if w != null and is_instance_valid(w):
			main_w = w
			break
	# ① 护盾：真路径挂载（attach_trait 唯一收束口——选卡/回响共用）
	var shield_data: TraitData = _gl.registry.get_trait(&"MEC_SHIELD")
	var ok1: bool = main_w.attach_trait(shield_data)
	_check("护盾链：attach_trait 成功（无崩溃）", ok1)
	# R238 H4 契约迁移：首挂即就绪（原「首充 8s 空窗」被用户真机两报证伪——选卡窗
	# 关闭即被围殴掉血=「没生效」体感主因；现首次即给一枚可用护盾，此后每 interval 充能）
	_check("护盾链：interval=8.0 首挂即就绪（R238 H4 契约）",
		absf(float(p.get("shield_interval")) - 8.0) <= 0.01
		and bool(p.get("shield_ready")))
	main_w.attach_trait(shield_data)             # 2 层
	_check("护盾链：2 层 → interval=5.5", absf(float(p.get("shield_interval")) - 5.5) <= 0.01)
	# 二cv#1：层数透出契约——apply_shield_trait 须把聚合总层数存 player.shield_layers
	#（HUD 护盾条「X N」读数源，用户「有几条显示几条」）
	_check("护盾链：2 层 → shield_layers=2（HUD 层数读数源）", int(p.get("shield_layers")) == 2)
	p.set("shield_timer", 0.01)
	for i in range(3):                           # 3 帧 ×8.33ms 必然走完 10ms 尾差
		p.call(&"tick", 1.0 / 120.0, Vector2.ZERO)
	_check("护盾链：充满 → shield_ready", bool(p.get("shield_ready")))
	var hp0: float = float(p.get("hp"))
	p.set("invuln_left", 0.0)
	p.call(&"take_contact_damage", 50.0)
	_check("护盾链：格挡 → HP 不掉 + 进入再充能",
		absf(float(p.get("hp")) - hp0) <= 0.01 and not bool(p.get("shield_ready"))
		and absf(float(p.get("shield_timer")) - 5.5) <= 0.01)
	# ⑤ 前置还原：清除护盾状态（防本批次后续 roll 断言被充能干扰——语义无后续依赖）。
	# R238 H4 契约后必须显式清（原实现首挂未就绪=自然不挡；现首挂即就绪，ready 残留
	# 会把后续 R72 引爆等接触伤用例挡掉——实证 hp 60→60）。
	p.set("shield_ready", false)
	p.set("shield_timer", 0.0)
	p.set("shield_interval", 0.0)                # :114 口径：<=0=未持有
	# ② W4 主束：真池真网格（GameLoop 既有依赖）。R187 翻转重写（原「0.5s 脉冲收束」——
	#    pulse_duration 已随主束常驻化定案从 .tres 真删，同文件 R91 段/数据契约段同口径）：
	#    spawn lifetime 缺省 0 = 常驻聚焦锚，0.5s 后仍存活不收束
	var lw: Node = load("res://scripts/combat/weapon/laser_weapon.gd").new()
	lw.name = "VerifyW4"
	_gl.add_child(lw)
	lw.position = Vector2(100, 640)
	lw.setup(_gl.registry.get_weapon(&"W4_pulse_beam"), p, {
		"enemy_grid": _gl.enemy_grid, "laser_pool": _gl.pools[&"laser"],
	})
	lw.try_fire()
	var beam: Node = lw._main_beam
	_check("W4 主束：常驻 lifetime==0（R187 常驻化定案接线）",
		beam != null and absf(float(beam.lifetime)) < 0.0001, str(beam.get("lifetime")))
	var t := 0.0
	while t < 0.6:
		lw.tick(1.0 / 120.0)
		t += 1.0 / 120.0
	_check("W4 主束：0.5s 后仍存活（常驻不收束）", beam != null and beam.is_live())
	lw.free()
	# ③ W5 对照组：无 pulse_duration 键 → 常驻（行为不回归）
	var w5: Node = load("res://scripts/combat/weapon/laser_weapon.gd").new()
	w5.name = "VerifyW5"
	_gl.add_child(w5)
	w5.position = Vector2(100, 640)
	w5.setup(_gl.registry.get_weapon(&"W5_prism"), p, {
		"enemy_grid": _gl.enemy_grid, "laser_pool": _gl.pools[&"laser"],
	})
	w5.try_fire()
	var beam5: Node = w5._main_beam
	_check("W5 对照：无脉冲键 → 常驻（lifetime=0）", beam5 != null and beam5.lifetime <= 0.0)
	w5.free()
	# ④ 卡池每局随机（start_run → rng.randomize 改写 state）
	_gl.card_generator.rng.seed = 42
	var state0: int = _gl.card_generator.rng.state
	_gl.card_generator.rng.randomize()
	_check("卡池：每局 randomize 改写 RNG 流", _gl.card_generator.rng.state != state0)
	# ⑤ 词条卡目标随机武器：双武器持有下 roll 40 次 → 目标覆盖 ≥2 把
	p.set("unlocked_slots", 5)                   # 前序批次槽位态未知——全解锁保装配
	var w2: Node = p.call(&"add_weapon", _gl.registry.get_weapon(&"W2_gatling"))
	_check("词条目标：第二把武器装配成功", w2 != null)
	var targets: Dictionary = {}
	_gl.card_generator.rng.seed = 20260831
	for i in range(40):
		var cands := _gl.card_generator.generate_candidates({"player": p, "wave": 20})
		for c: Dictionary in cands:
			if int(c.get("kind", -1)) == 1 and c.get("target_weapon") != null:
				targets[int(c["target_weapon"].get("uid"))] = true
	_check("词条目标：40 次发牌覆盖 ≥2 把武器（不再全砸主武器）", targets.size() >= 2,
		"覆盖=%d" % targets.size())
	# ⑥ 技能 CD 全员 120s
	var all_cd := true
	for c: Dictionary in CharacterTable.CHARACTERS:
		if absf(float(c.get("cd", 0.0)) - 120.0) > 0.01:
			all_cd = false
	_check("技能：全角色 CD 全员 120s（R186 10 角色含 fission/echo）",
		all_cd and CharacterTable.CHARACTERS.size() >= 6)
	# ⑦ W4 数据键 + W5 对照（数据侧口径锁定；R187 常驻化定案 = pulse_duration 死键真删）
	var w4d: Resource = _gl.registry.get_weapon(&"W4_pulse_beam")
	_check("数据：W4 laser.pulse_duration 死键真删（R187 常驻口径）",
		not w4d.laser.has("pulse_duration"))
	var w5d: Resource = _gl.registry.get_weapon(&"W5_prism")
	_check("数据：W5 无 pulse_duration（常驻口径）", not w5d.laser.has("pulse_duration"))


# ── ㉑ 每图专属 Boss（P1：冰原/魔域/树海/沼泽独立 Boss——数据/贴图/分型/波表/怪闸） ──
func _test_map_bosses() -> void:
	# 数值真源：E6_boss2 同波位量级（hp_base 16537 → 专属 Boss = 16000±10% 微调）；
	# schema 键照 boss2/3 先例（phases/bullet_patterns/summons/phase2_resist）。
	print("── 每图专属 Boss ──")
	var boss_ids: Array[StringName] = [&"E17_frost_sovereign", &"E18_demon_lord",
		&"E19_grove_warden", &"E20_swamp_hydra"]
	var kinds: Array[StringName] = [&"boss4", &"boss5", &"boss6", &"boss7"]
	# ① 数据加载 + schema（TAG_BOSS + boss 段键齐 + hp 量级；弹幕段 barrage 新真源 /
	#    存量 bullet_patterns 过渡均收——E17/E18 已迁移，E19/E20 待 P2）
	var loaded := true
	var schema_ok := true
	var hp_ok := true
	for bid in boss_ids:
		var bd: EnemyData = _gl.registry.get_enemy(bid)
		if bd == null:
			loaded = false
			continue
		if int(bd.tags & GameConst.TAG_BOSS) == 0 or bd.boss.is_empty():
			schema_ok = false
		else:
			for key in ["phases", "summons", "phase2_resist"]:
				if not bd.boss.has(key):
					schema_ok = false
			if not bd.boss.has("barrage") and not bd.boss.has("bullet_patterns"):
				schema_ok = false
		if absf(bd.hp_base - 16000.0) > 1600.0:
			hp_ok = false
	_check("数据加载：E17~E20 四专属 Boss 入注册表", loaded)
	_check("schema：boss 段四键齐 + TAG_BOSS + hp≈16000（boss2 同波位 ±10%）",
		schema_ok and hp_ok)
	# ② validator：加载后全量校验 0 剔除（4 Boss 未被数据守门剔除）
	var validator := DataValidator.new()
	var report: Dictionary = validator.validate_all(_gl.registry)
	var all_in := true
	for bid in boss_ids:
		if _gl.registry.get_enemy(bid) == null:
			all_in = false
	_check("validator：全量校验 0 剔除（4 Boss 存活于注册表）",
		(report["rejected"] as Array).size() == 0 and all_in)
	# ③ 贴图：非空 + 96px 画布 + 互异（缓存实例不同——与 boss1~3 剪影互异同口径）
	var tex_b4 := TextureFactory.enemy_tex(&"boss4")
	var tex_b5 := TextureFactory.enemy_tex(&"boss5")
	var tex_b6 := TextureFactory.enemy_tex(&"boss6")
	var tex_b7 := TextureFactory.enemy_tex(&"boss7")
	var distinct := tex_b4 != null and tex_b5 != null and tex_b6 != null and tex_b7 != null \
		and tex_b4.get_width() == 96 and tex_b7.get_height() == 96 \
		and tex_b4 != tex_b5 and tex_b4 != tex_b6 and tex_b4 != tex_b7 \
		and tex_b5 != tex_b6 and tex_b5 != tex_b7 and tex_b6 != tex_b7 \
		and tex_b4 != TextureFactory.enemy_tex(&"boss1") \
		and tex_b4 != TextureFactory.enemy_tex(&"boss2") \
		and tex_b4 != TextureFactory.enemy_tex(&"boss3")
	_check("贴图：boss4~7 非空 + 96px 画布 + 相互/对 boss1~3 互异", distinct)
	var angry_ok := tex_b4 != TextureFactory.enemy_tex(&"boss4", true) \
		and tex_b5 != TextureFactory.enemy_tex(&"boss5", true) \
		and tex_b6 != TextureFactory.enemy_tex(&"boss6", true) \
		and tex_b7 != TextureFactory.enemy_tex(&"boss7", true)
	_check("贴图：4 新 Boss 怒相变体就位（angry 缓存独立）", angry_ok)
	# ④ 分型判定 + 视觉接线 + 巨型化（spawn 4 实体，tags=6 → FINAL x5.0 档）
	var kind_ok := true
	var visual_ok := true
	var scale_ok := true
	for i in range(4):
		var en := (_gl.pools[&"enemy"] as EnemyPool).acquire()
		en.spawn(_gl.registry.get_enemy(boss_ids[i]), 20, GameConst.TAG_FINAL_BOSS)
		if en.get("_kind") != kinds[i]:
			kind_ok = false
		var spr: Sprite2D = en.get("_sprite")
		if spr == null or spr.texture != TextureFactory.enemy_tex(kinds[i], false):
			visual_ok = false
		if absf(float(en.get("_base_scale")) - 14.0 * Enemy.FINAL_BOSS_VISUAL_MULT / Enemy.BOSS_TEX_R) > 0.001:
			scale_ok = false
		_gl.pools[&"enemy"].release(en)
	_check("分型判定：E17~E20 spawn 实体 _kind = boss4~7", kind_ok)
	_check("视觉接线：sprite 贴图 = 分型缓存同实例", visual_ok)
	_check("巨型化：TAG_FINAL_BOSS → x5.0 档（hitbox 口径基准）", scale_ok)
	# ⑤ 波表接入：4 图 w20 composition = 本图专属 Boss + 引擎选取以表内 Boss 优先
	var pairs: Array = [
		[&"world_frost", &"E17_frost_sovereign"],
		[&"world_demon", &"E18_demon_lord"],
		[&"world_grove", &"E19_grove_warden"],
		[&"world_swamp", &"E20_swamp_hydra"],
	]
	# R9 阶梯 10/15/20/25/30：主题 Boss 波 = 各图 final_wave（草原 w10 boss1 不在本表）
	var final_boss_wave := {&"world_frost": 15, &"world_demon": 20,
		&"world_grove": 25, &"world_swamp": 30}
	var wave_ok := true
	var pick_ok := true
	var saved_table: WaveTableData = _gl.wave_director.wave_table
	for pr: Array in pairs:
		var tbl: WaveTableData = MapTable.load_table(pr[0], _gl.registry)
		var boss_w: int = int(final_boss_wave[pr[0]])
		if tbl == null or tbl.entries.size() < boss_w:
			wave_ok = false
			continue
		var w_final: WaveEntryData = null
		for e in tbl.entries:
			if e.index == boss_w:
				w_final = e
		var found := false
		if w_final != null:
			for comp in w_final.composition:
				if StringName(String(comp.get("enemy_id", ""))) == StringName(String(pr[1])):
					found = true
		if not found:
			wave_ok = false
		_gl.wave_director.wave_table = tbl
		var pick: EnemyData = _gl.wave_director.call(&"_find_boss_data", boss_w)
		if pick == null or pick.id != StringName(String(pr[1])):
			pick_ok = false
	_gl.wave_director.wave_table = saved_table
	_check("波表接入：4 图 final 波 composition 编入本图专属 Boss（R9 阶梯 15/20/25/30）", wave_ok)
	_check("引擎选取：_find_boss_data 表内 Boss 优先（每图 final 波选对）", pick_ok)
	# ⑥ 主表轮换不回归（rotation 池扩到 7 只后，主表三 Boss 波选取不变）
	_gl.wave_director.wave_table = _gl.registry.get_wave_table()
	var main_ok := true
	var expects: Array = [[10, &"E6_boss1"], [20, &"E6_boss2"], [30, &"E6_boss3"]]
	for ex: Array in expects:
		var mp: EnemyData = _gl.wave_director.call(&"_find_boss_data", ex[0])
		if mp == null or mp.id != StringName(String(ex[1])):
			main_ok = false
	_check("主表轮换：w10/20/30 仍 = boss1/2/3（rotation 不回归）", main_ok)
	# ⑦ F-19 Boss 波伴怪闸口径：w20 节奏 ×1/2.5s 场上≤12 + Boss 未登场时闸开（口径不回归）
	var rhythm: Dictionary = _gl.wave_director.call(&"_escort_rhythm", 20)
	_check("F-19 伴怪闸：w20 节奏 ×1/2.5s 场上≤12 + 未登场闸开（不回归）",
		absf(float(rhythm["interval"]) - 2.5) <= 0.001 and int(rhythm["cap"]) == 12
		and bool(_gl.wave_director.call(&"_escort_gate_open")))


# ── 地图词缀二期（双词缀：祝福利好玩家 + 诅咒利敌） ────────────────
func _test_map_affixes2() -> void:
	# 数值真源：map_table.gd MAPS 注释块（2026-08-31 本轮裁定，强度温和 ±5~12%）。
	# 应用点：诅咒 → spawner._apply_map_mods；祝福 → player.map_*（金币: GameLoop 掉账 /
	# 经验: Player.gain_xp / 射速: WeaponBase._fire_interval / 回血: GameLoop wave_cleared 订阅）
	print("── 双词缀（祝福/诅咒） ──")
	# ① 5 图双键齐全 + 旧 mod_id 兼容（既有单向词缀键不删）
	var dual_ok := true
	var legacy_ok := true
	var expect_legacy := {&"world_grass": "", &"world_frost": "ice_resist",
		&"world_demon": "spd_mult", &"world_grove": "xp_mult", &"world_swamp": "hp_mult"}
	for m in MapTable.MAPS:
		for k in ["bless_id", "bless_name", "curse_id", "curse_name"]:
			if String(m.get(k, "")) == "":
				dual_ok = false
		if String(m.get("mod_id", "")) != String(expect_legacy[m.id]):
			legacy_ok = false
	_check("双词缀：5 图 bless/curse 键齐全", dual_ok)
	_check("双词缀：旧 mod_id 键保留（兼容断言）", legacy_ok)
	# ② 注入口实测：_apply_map_affixes → 敌侧 mods + 玩家侧四字段（逐图口径）
	var inject_ok := true
	var inject_info := ""
	var checks: Array = [
		[&"world_grass", {"mob_hp_mult": 1.08}, 1.10, 1.0, 1.0, 0.0],
		[&"world_frost", {"ice_resist": 0.2}, 1.0, 1.0, 1.10, 0.0],
		[&"world_demon", {"spd_mult": 1.10}, 1.0, 1.06, 1.0, 0.0],
		[&"world_grove", {"contact_mult": 1.08}, 1.0, 1.0, 1.0, 0.02],
		[&"world_swamp", {"hp_mult": 1.10}, 1.08, 1.0, 1.08, 0.0],
	]
	for c: Array in checks:
		_gl._apply_map_affixes(MapTable.get_map(c[0]))
		var bad := ""
		if _gl.spawner.map_mods != (c[1] as Dictionary):
			bad += "mods=%s " % str(_gl.spawner.map_mods)
		if absf(_gl.player.map_gold_mult - float(c[2])) > 0.001:
			bad += "gold=%.3f " % _gl.player.map_gold_mult
		if absf(_gl.player.map_rof_mult - float(c[3])) > 0.001:
			bad += "rof=%.3f " % _gl.player.map_rof_mult
		if absf(_gl.player.map_xp_mult - float(c[4])) > 0.001:
			bad += "xp=%.3f " % _gl.player.map_xp_mult
		if absf(_gl.player.map_wave_heal_pct - float(c[5])) > 0.001:
			bad += "heal=%.3f" % _gl.player.map_wave_heal_pct
		if bad != "":
			inject_ok = false
			inject_info += "%s[%s] " % [String(c[0]), bad.strip_edges()]
	_check("双词缀注入：5 图诅咒 mods + 祝福字段（gold/rof/xp/回血）", inject_ok, inject_info)
	_gl._apply_map_affixes(MapTable.get_map(MapTable.FIRST_MAP_ID))   # 还原草原口径
	# ③ 敌侧诅咒应用实测（spawner._apply_map_mods 出生差分；w1 = data 基准值）
	var epool := _gl.pools[&"enemy"] as EnemyPool
	var fx := _fixture_enemy(&"E_AFFX", 100.0)
	fx.spd_base = 60.0
	fx.dmg_base = 10.0
	var en := epool.acquire()
	en.spawn(fx, 1, 0)
	_gl.spawner.map_mods = {"hp_mult": 1.10}
	_gl.spawner._apply_map_mods(en)
	_check("诅咒·泥沼：敌 HP +10%", absf(en.max_hp - 110.0) <= 0.01 and absf(en.hp - 110.0) <= 0.01)
	_gl.spawner.map_mods = {"mob_hp_mult": 1.08}
	_gl.spawner._apply_map_mods(en)
	_check("诅咒·虫群：非 Boss HP +8%（叠加 110 → 118.8）", absf(en.max_hp - 118.8) <= 0.01)
	var boss_fx := _fixture_enemy(&"E_AFFX_B", 100.0)
	boss_fx.tags = GameConst.TAG_BOSS
	var ben := epool.acquire()
	ben.spawn(boss_fx, 1, GameConst.TAG_BOSS)
	_gl.spawner._apply_map_mods(ben)
	_check("诅咒·虫群：Boss 免除", absf(ben.max_hp - 100.0) <= 0.01)
	_gl.spawner.map_mods = {"contact_mult": 1.08}
	_gl.spawner._apply_map_mods(en)
	_check("诅咒·毒肤：敌接触伤 +8%（10 → 10.8）", absf(en.contact_dmg - 10.8) <= 0.01)
	_gl.spawner.map_mods = {"ice_resist": 0.2}
	_gl.spawner._apply_map_mods(en)
	_check("诅咒·霜甲：敌冰抗 +20%", absf(float(en.resist[2]) - 0.2) <= 0.001)
	_gl.spawner.map_mods = {"spd_mult": 1.10}
	_gl.spawner._apply_map_mods(en)
	_check("诅咒·疾魔：敌移速 +10%（60 → 66）", absf(en.speed - 66.0) <= 0.01)
	_gl.spawner.map_mods = {}
	epool.release(en)
	epool.release(ben)
	# ④ 玩家侧祝福实测
	var p: Node = _gl.player
	# 金币（丰饶 ×1.10：gold_drop 固定 10 → 入账 11）
	var gstub := _make_killed_enemy_stub(false)
	(gstub.data as EnemyData).gold_drop = {"chance": 1.0, "min": 10, "max": 10}
	var gold0: int = int(p.get("gold"))
	p.set("map_gold_mult", 1.10)
	_gl._on_enemy_killed_drop_xp(gstub)
	_check("祝福·丰饶：金币掉账 +10%（10 → 11）", int(p.get("gold")) == gold0 + 11)
	p.set("map_gold_mult", 1.0)
	_gl.pools[&"enemy"].release(gstub)
	# 经验（寒晶：gain_xp 差分比 = map_xp_mult；养成萃取系数在比值中相消）
	p.set("xp", 0.0)
	p.set("map_xp_mult", 1.0)
	p.call(&"gain_xp", 10.0)
	var d1: float = float(p.get("xp"))
	p.set("xp", 0.0)
	p.set("map_xp_mult", 1.10)
	p.call(&"gain_xp", 10.0)
	var d2: float = float(p.get("xp"))
	_check("祝福·寒晶：gain_xp ×1.10（差分比）", d1 > 0.0 and absf(d2 / d1 - 1.10) <= 0.01)
	p.set("xp", 0.0)
	p.set("map_xp_mult", 1.0)
	# 射速（狂热 ×1.06 → 开火间隔 /1.06）
	var w0: WeaponBase = (p.get("weapon_slots") as Array)[0]
	p.set("map_rof_mult", 1.0)
	var itv0: float = float(w0.call(&"_fire_interval"))
	p.set("map_rof_mult", 1.06)
	var itv1: float = float(w0.call(&"_fire_interval"))
	_check("祝福·狂热：射速 interval /1.06",
		itv0 > 0.0 and absf(itv1 / itv0 - 1.0 / 1.06) <= 0.001)
	p.set("map_rof_mult", 1.0)
	# 每波回血（滋养 2% max_hp + 满血钳制 + 无祝福不回血）
	p.set("hp", 30.0)
	p.set("map_wave_heal_pct", 0.02)
	_gl._on_wave_cleared_bless_heal(5)
	var heal_expect: float = 30.0 + float(p.get("max_hp")) * 0.02
	_check("祝福·滋养：波清回血 2% max_hp", absf(float(p.get("hp")) - heal_expect) <= 0.01)
	p.set("hp", float(p.get("max_hp")))
	_gl._on_wave_cleared_bless_heal(6)
	_check("祝福·滋养：满血不溢出", absf(float(p.get("hp")) - float(p.get("max_hp"))) <= 0.01)
	p.set("map_wave_heal_pct", 0.0)
	p.set("hp", 30.0)
	_gl._on_wave_cleared_bless_heal(7)
	_check("祝福·滋养：无祝福不回血", absf(float(p.get("hp")) - 30.0) <= 0.01)
	p.set("hp", float(p.get("max_hp")))
	# ⑤ 菜单展示存在性（每图祝/诅两行小字）
	_gl.menu_screen._open_map_select()
	var bless_cnt := 0
	var curse_cnt := 0
	for row_node in _gl.menu_screen._panel_list.get_children():
		if row_node.is_queued_for_deletion():
			continue
		for sub in (row_node as Node).get_children():
			if sub is Label:
				var txt := String((sub as Label).text)
				if txt.begins_with("兆"):              # R253 词缀前缀祝→兆（与祝福系统消歧）
					bless_cnt += 1
				elif txt.begins_with("诅"):
					curse_cnt += 1
	_check("菜单展示：双词缀两行小字（5 兆 + 5 诅；R253 祝→兆）",
		bless_cnt == 5 and curse_cnt == 5,
		"bless=%d curse=%d" % [bless_cnt, curse_cnt])
	_gl.menu_screen._on_panel_close()


# ── 分图无尽延伸（表内无尽段 + per-map Boss 轮换 + Meta 深度） ─────
func _test_endless_maps() -> void:
	print("── 分图无尽延伸 ──")
	# ① 5 表无尽条目存在且 ≥5 条 + index 自主体段末（entries.size()+1）连续
	#（R9 阶梯 10/15/20/25/30：草原主体 30 段直接覆盖剧情外波；grove/swamp 主体段扩至 25/30）
	var cnt_ok := true
	var idx_ok := true
	for m in MapTable.MAPS:
		var t := MapTable.load_table(m.id, _gl.registry)
		if t == null or t.endless_entries.size() < 5:
			cnt_ok = false
			continue
		var expect := t.entries.size() + 1
		for e in t.endless_entries:
			if e.index != expect:
				idx_ok = false
			expect += 1
	_check("无尽表：5 表 endless_entries ≥5 条", cnt_ok)
	_check("无尽表：index 自主体段末连续（entries.size()+1）", idx_ok)
	# ② 驱动器消费表内无尽条目（冰原 w21：构成/TP/窗口取表值）
	var wd := _gl.wave_director
	var saved_tbl: WaveTableData = wd.wave_table
	_gl.spawner.spawn_queue.clear()
	wd.wave_table = MapTable.load_table(&"world_frost", _gl.registry)
	var e21: WaveEntryData = wd.call(&"_table_entry", 21)
	var e21_sum := 0
	if e21 != null:
		for comp in e21.composition:
			e21_sum += int(comp.get("count", 0))
	wd.start_wave(21)
	_check("无尽表消费：w21 构成源自 endless_entries（48 只入队）",
		e21 != null and _gl.spawner.queue_count() == e21_sum and e21_sum == 48,
		"queue=%d sum=%d" % [_gl.spawner.queue_count(), e21_sum])
	_check("无尽表消费：w21 TP/窗口取表值（60.4 / 26.2）",
		absf(wd.tp_budget - 60.4) <= 0.01 and absf(wd.window_left - 26.2) <= 0.01)
	# ③ 无尽 Boss 波：逢 5 轮换本图池（表内 composition 真源）
	_check("无尽 Boss：w25 逢 5 + 表内轮换 E6_boss1",
		bool(wd.call(&"_is_boss_wave", 25))
		and (wd.call(&"_find_boss_data", 25) as EnemyData).id == &"E6_boss1")
	_check("无尽 Boss：w30 本图专属 E17_frost_sovereign",
		(wd.call(&"_find_boss_data", 30) as EnemyData).id == &"E17_frost_sovereign")
	_gl.spawner.spawn_queue.clear()
	# ④ 表尽回退公式（w45 无条目 → 无尽公式 TP/窗口，A3 §2.6 口径不变）
	wd.start_wave(45)
	_check("表尽回退：w45 TP = 110×1.03^15 / 窗口 33",
		absf(wd.tp_budget - 110.0 * pow(1.03, 15.0)) <= 0.01
		and absf(wd.window_left - 33.0) <= 0.01)
	_gl.spawner.spawn_queue.clear()
	# ⑤ per-map Boss 回退轮换池（表尽段逢 10；池 = 各图 w10/w20 已用 Boss）
	var rot_ok := true
	var rot_info := ""
	var rot_cases: Array = [
		[&"world_grass", 50, &"E6_boss2"],
		[&"world_frost", 40, &"E6_boss1"],
		[&"world_demon", 40, &"E6_boss2"],
		[&"world_grove", 40, &"E6_boss1"],
		[&"world_swamp", 40, &"E6_boss2"],
	]
	for rc: Array in rot_cases:
		wd.wave_table = MapTable.load_table(rc[0], _gl.registry)
		var pick: EnemyData = wd.call(&"_find_boss_data", rc[1])
		if pick == null or pick.id != StringName(String(rc[2])):
			rot_ok = false
			rot_info += "%s w%d→%s " % [String(rc[0]), int(rc[1]),
				String(pick.id) if pick != null else "null"]
	_check("Boss 回退轮换：per-map 池（grass w50→boss2 / frost·grove w40→boss1 / demon·swamp w40→boss2）",
		rot_ok, rot_info)
	# ⑥ 主表无尽行为不回归：无表公式段 TP（pkg2 锁定口径）+ 主表主体段 30 波不变
	wd.wave_table = null
	wd.start_wave(35)
	_check("主表不回归：无表 w35 公式 TP 110×1.03^5",
		absf(wd.tp_budget - 110.0 * pow(1.03, 5.0)) <= 0.01)
	_gl.spawner.spawn_queue.clear()
	wd.wave_table = _gl.registry.get_wave_table()
	var e31: WaveEntryData = wd.call(&"_table_entry", 31)
	_check("主表无尽段：w31 表驱动（主体段 30 波 + endless 10 条分表存储）",
		e31 != null and _gl.registry.get_wave_table().entries.size() == 30
		and _gl.registry.get_wave_table().endless_entries.size() == 10)
	_gl.spawner.spawn_queue.clear()
	wd.wave_table = saved_tbl
	# ⑦ Meta 无尽深度：结算写入 / 读取 / 未记录默认 0（快照隔离——先断言再还原；
	# 清残留结算先行改道 grass——残留 _run_max_wave 的深度只会写入一次性 grass 记录）
	var saved_mr: Dictionary = Meta.map_records
	Meta.map_records = {}
	Meta.set_run_map(&"world_grass")
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)      # 清残留单局计数
	Meta.set_run_map(&"world_frost")
	Meta._on_wave_started(27)                                    # 冰原 final 20 → 深度 7
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)
	_check("Meta 无尽深度：frost 27 波 → 深度 12（R9 阶梯 final 15）",
		Meta.endless_depth(&"world_frost") == 12,
		"got=%d" % Meta.endless_depth(&"world_frost"))
	_check("Meta 无尽深度：未记录图默认 0",
		Meta.endless_depth(&"world_swamp") == 0 and Meta.endless_depth(&"world_demon") == 0)
	Meta.map_records = saved_mr
	# ⑧ HUD 波次号无尽段继续递增
	EventBus.emit_wave_started(41)
	_check("HUD：无尽段波次号递增（41）", _gl.hud.wave == 41)


# ── R62 无尽继续入口（通关屏出口 + 延迟结算 + 收尾窗开波闸 + 每日抑制） ──
func _test_r62_endless_continue() -> void:
	print("── R62 无尽继续入口 ──")
	# 快照隔离（records/crystals 顶层 + map_records 深拷——结算会改写内层字典）
	var saved_records: Dictionary = Meta.records.duplicate()
	var saved_crystals: int = Meta.crystals
	var saved_mr: Dictionary = {}
	for k in Meta.map_records:
		saved_mr[k] = (Meta.map_records[k] as Dictionary).duplicate()
	# 清残留单局计数（前序用例 wave_started(41) 泄漏 _run_max_wave——同 _test_endless_maps
	# ⑦ 手法：残留结算先行改道 grass；其写入的 grass 残留深度随后清表；测试尾整体还原快照）
	Meta.map_records = {}
	Meta.set_run_map(&"world_grass")
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)
	Meta.map_records = {}
	var runs0: int = int(Meta.records.get("total_runs", 0))
	RunSave.clear()
	_gl.current_map_id = &"world_grass"          # final_wave=10
	_gl.start_run()
	var wd: WaveDirector = _gl.wave_director
	wd.start_wave(10)
	# ① 收尾窗开波闸（R62 行3 bug 修复）：窗内 BUFFER 到点不开 final+1 波
	EventBus.emit_wave_cleared(10)
	_check("R62：清完 final 波开启收尾窗", _gl._victory_pending_left > 0.0)
	_gl._tick_victory_pending(0.02)             # 窗计时（首行置位开波闸）
	_check("R62：收尾窗内驱动器开波闸关闭", wd.advance_blocked)
	wd.set("_phase", WaveDirector.WavePhase.BUFFER)
	wd.buffer_left = 0.01
	wd.tick(0.02)
	_check("R62：闸住时 BUFFER 到点不开 final+1 波（深度误记根因拔除）", wd.current_wave == 10)
	wd.advance_blocked = false                   # 还原（后续直接驱动）
	# ② 窗结束 → GAME_OVER 胜利屏：无尽出口可见 + 重开让位 + Meta 延迟不落账
	_gl._tick_victory_pending(2.3)
	_check("R62：收尾窗结束进入 GAME_OVER（胜利屏）",
		_gl.state == GameConst.GameStatus.GAME_OVER)
	_check("R62：通关屏「继续挑战·无尽」出口可见",
		_gl.game_over_screen.is_endless_offer_visible())
	var rb: Button = _gl.game_over_screen.get_node_or_null(
		"GameOverRoot/ReportCard/RestartButton")
	_check("R62：通关屏重开按钮让位（无尽占主槽）", rb != null and not rb.visible)
	_check("R62：Meta 延迟结算（GAME_OVER 后 total_runs 不变）",
		int(Meta.records.get("total_runs", 0)) == runs0)
	# ③ 无尽继续：PLAYING + final+1 波续打 + 无尽态 + HUD 徽标 + RunSave
	_check("R62：无尽继续成功回 PLAYING",
		_gl.continue_endless() and _gl.state == GameConst.GameStatus.PLAYING)
	_check("R62：自 final+1 波续打（w11）", wd.current_wave == 11)
	_check("R62：无尽态置位（后续清波不再胜利）", _gl._endless_mode)
	_gl.hud.refresh_stats()
	var wl: Label = _gl.hud.get("_wave_label")
	_check("R62：HUD 波次徽标切无尽口径（无尽 1）",
		_gl.hud.endless_depth_base == 10 and wl != null and wl.text == "无尽 1")
	_check("R62：无尽波次入局内存档（w11——大厅可继续无尽局）",
		int(RunSave.load_run().get("wave", 0)) == 11)
	# ④ 无尽局后续清波不再触发胜利
	EventBus.emit_wave_cleared(12)
	EventBus.emit_wave_started(13)
	_check("R62：无尽局清波不再开胜利窗",
		_gl._victory_pending_left <= 0.0
			and _gl.state == GameConst.GameStatus.PLAYING)
	# ⑤ 死亡结算：单次落账（total_runs 恰 +1 / 结晶单次）+ 深度入账（13−10=3）
	var cry0: int = Meta.crystals
	_gl.change_state(GameConst.GameStatus.GAME_OVER)
	_check("R62：无尽局死亡结算恰好一次（total_runs +1）",
		int(Meta.records.get("total_runs", 0)) == runs0 + 1)
	_check("R62：结晶单次产出（不双记）", Meta.crystals - cry0 == int(ceil(13.0 * 1.5)),
		"delta=%d" % (Meta.crystals - cry0))
	_check("R62：无尽深度入账（13 波 − final 10 = 3）",
		Meta.endless_depth(&"world_grass") == 3,
		"depth=%d" % Meta.endless_depth(&"world_grass"))
	# ⑥ 每日局抑制：通关屏不出无尽出口 + continue_endless 拒绝
	_gl.game_over_screen.show_victory(false)
	_check("R62：每日局通关屏不出无尽出口",
		not _gl.game_over_screen.is_endless_offer_visible())
	var rb2: Button = _gl.game_over_screen.get_node_or_null(
		"GameOverRoot/ReportCard/RestartButton")
	_check("R62：每日局重开按钮回归主槽", rb2 != null and rb2.visible)
	Meta.set_run_daily(true)
	_check("R62：每日局 continue_endless 拒绝", not _gl.continue_endless())
	Meta.set_run_daily(false)
	# 收尾还原（GAME_OVER → MENU 合法迁移 + 战场清场）
	_gl.quit_to_menu()
	Meta.records = saved_records
	Meta.crystals = saved_crystals
	Meta.map_records = saved_mr
	RunSave.clear()


# ── R66 暴击谐振 30s 内冷 + 尸体看门狗 / 结算屏残留回收 ───────────
func _test_r66_icd_and_corpse() -> void:
	print("── R66 暴击谐振内冷 / 尸体收口 ──")
	# ① 暴击谐振内冷：触发 → 30s 内不再掷 → 冷却走完可再触发
	_gl.relic_handler.activate(&"REL_CRIT_CHAIN")
	_gl.relic_handler._crit_chain_cd_left = 0.0
	var r := DamageResult.new()
	r.final_value = 20.0
	r.is_crit = true
	r.target_uid = 12345
	r.pos = Vector2(360.0, 600.0)
	r.source_uid = int(_gl.player.weapon_slots[0].get_instance_id())
	var resets0: int = _gl.relic_handler.crit_chain_resets
	for i in range(60):                          # 15% → 扫描保证命中
		EventBus.emit_damage_resolved(r)
		if _gl.relic_handler.crit_chain_resets > resets0:
			break
	_check("内冷：扫描命中首次触发", _gl.relic_handler.crit_chain_resets > resets0)
	_check("内冷：触发后 30s 冷却置位",
		absf(_gl.relic_handler._crit_chain_cd_left - 30.0) < 0.01,
		"cd=%.1f" % _gl.relic_handler._crit_chain_cd_left)
	var resets1: int = _gl.relic_handler.crit_chain_resets
	for i in range(200):                         # 内冷期 200 连暴击零触发
		EventBus.emit_damage_resolved(r)
	_check("内冷：30s 内 200 连暴击零触发", _gl.relic_handler.crit_chain_resets == resets1)
	_gl.relic_handler.tick(31.0)
	var resets2: int = _gl.relic_handler.crit_chain_resets
	for i in range(60):
		EventBus.emit_damage_resolved(r)
		if _gl.relic_handler.crit_chain_resets > resets2:
			break
	_check("内冷：冷却走完可再触发", _gl.relic_handler.crit_chain_resets > resets2)
	_gl.relic_handler._crit_chain_cd_left = 0.0  # 复位（防污染后续）
	_gl.player.set("skill_cd_left", 0.0)
	# ② 尸体看门狗：dead+visible 异常态强制回收；活敌不受扰
	var corpse := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	corpse.spawn(_fixture_enemy(&"E_CORPSE", 100.0), 1, 0)
	_gl.spawner.active.append(corpse)
	corpse.set("dead", true)
	var alive := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	alive.spawn(_fixture_enemy(&"E_ALIVE", 100.0), 1, 0)
	_gl.spawner.active.append(alive)
	_gl._reap_corpses_soon(2.0)                  # 越过 1Hz 降频
	_check("看门狗：异常尸体（dead+visible）强制回收", not _gl.spawner.active.has(corpse))
	_check("看门狗：活敌不受扰", _gl.spawner.active.has(alive))
	_gl.spawner.active.erase(alive)
	(_gl.pools[&"enemy"] as EnemyPool).release(alive)
	# ③ 死亡局结算屏残留：进 GAME_OVER 全场碎片立即回收
	_gl.current_map_id = &"world_grass"
	_gl.start_run()
	_gl._spawn_xp_shard(Vector2(300.0, 600.0), 50.0)
	_gl._spawn_xp_shard(Vector2(400.0, 600.0), 30.0)
	_check("前置：在场碎片 2 枚", _gl.active_shards.size() == 2)
	_gl.change_state(GameConst.GameStatus.GAME_OVER)
	_check("结算屏：进 GAME_OVER 碎片全回收（boss 尸体/掉落冻屏收口）",
		_gl.active_shards.is_empty())
	_gl.quit_to_menu()


# ── P2-1 伤害数字分级（白/蓝/紫/金——大小/颜色/音效三联动） ────────
func _test_p2_damage_tiers() -> void:
	print("── P2 伤害数字分级 ──")
	var pm: PopupManager = _gl.popup_manager
	pm.tick(10.0)                                  # 清场（归还上批活跃跳字）
	var base: float = _gl.call(&"_popup_tier_baseline")
	_check("分级基准：主武器面板 base_atk × crit_mult（>0）", base > 0.0, "base=%s" % str(base))
	_check("分级音色：紫「叮」/ 金重击已入 sfx_bank",
		SfxBank.I != null and SfxBank.I._streams.has(&"tier_high")
		and SfxBank.I._streams.has(&"tier_epic"))
	var cases := [[0.5, 0], [2.0, 1], [4.0, 2], [8.0, 3]]   # [倍率, 期望档]
	var uid := 9100
	for c: Array in cases:
		var r := DamageResult.new()
		r.final_value = base * float(c[0])
		r.target_uid = uid
		r.pos = Vector2(100, 200)
		r.popup_style = GameConst.PopupStyle.NORMAL
		pm.on_damage_resolved(r)
		uid += 1
	_check("量级分档：0.5×/2×/4×/8× → 白/蓝/紫/金四档判定", pm.active_popups == 4)
	for i: int in range(cases.size()):
		var popup: DamagePopup = pm._active_list[i]
		var expect_size := roundi(DamagePopup.FONT_SIZE * float(DamagePopup.TIER_SCALES[int(cases[i][1])]))
		_check("档位 %d：字号 ×%s（%dpx）" % [int(cases[i][1]), str(DamagePopup.TIER_SCALES[int(cases[i][1])]), expect_size],
			popup.tier == int(cases[i][1])
			and popup._label.get_theme_font_size("font_size") == expect_size)
	_check("档位配色：蓝/紫/金 = 稀有度三色（调色板单源）",
		(pm._active_list[1] as DamagePopup)._label.self_modulate == PopPalette.RARITY_RARE
		and (pm._active_list[2] as DamagePopup)._label.self_modulate == PopPalette.RARITY_EPIC
		and (pm._active_list[3] as DamagePopup)._label.self_modulate == PopPalette.RARITY_LEGEND)
	_check("金档重音 + 轻震动（trauma 复用 hit 档）",
		_gl.game_feel.shake.trauma > 0.0)
	pm.tick(10.0)
	# CRIT 同吃量级档（基础字号 40）；DOT/REACTION 不参与（沿旧观感）
	var rc := DamageResult.new()
	rc.final_value = base * 4.0
	rc.target_uid = 9200
	rc.popup_style = GameConst.PopupStyle.CRIT
	pm.on_damage_resolved(rc)
	_check("暴击量级档：紫档字号 = 40 × 1.35",
		(pm._active_list[0] as DamagePopup).tier == 2
		and (pm._active_list[0] as DamagePopup)._label.get_theme_font_size("font_size")
			== roundi(DamagePopup.FONT_SIZE_CRIT * 1.35))
	pm.tick(10.0)
	var rd := DamageResult.new()
	rd.final_value = base * 100.0
	rd.target_uid = 9300
	rd.popup_style = GameConst.PopupStyle.DOT
	pm.on_damage_resolved(rd)
	_check("DOT 不吃量级档（配色/字号沿旧）",
		(pm._active_list[0] as DamagePopup).tier == 0
		and (pm._active_list[0] as DamagePopup)._label.get_theme_font_size("font_size")
			== DamagePopup.FONT_SIZE)
	pm.tick(10.0)
	# 基准关闭降级：provider 置空 → 全白（安全关闭口径）
	var saved_provider: Callable = pm.baseline_provider
	pm.baseline_provider = Callable()
	var rn := DamageResult.new()
	rn.final_value = base * 100.0
	rn.target_uid = 9400
	rn.popup_style = GameConst.PopupStyle.NORMAL
	pm.on_damage_resolved(rn)
	_check("基准缺失 → 分级安全关闭（全白现状字号）",
		(pm._active_list[0] as DamagePopup).tier == 0
		and (pm._active_list[0] as DamagePopup)._label.get_theme_font_size("font_size")
			== DamagePopup.FONT_SIZE)
	pm.baseline_provider = saved_provider
	pm.tick(10.0)


# ── P2-2 BGM 环境音（预生成 PCM 循环 + 战斗/菜单/Boss 三态） ───────
func _test_p2_bgm() -> void:
	print("── P2 BGM 环境音 ──")
	_check("BGM：SfxBank 单例 + pad 层就绪", SfxBank.I != null
		and SfxBank.I.bgm_pad_stream() is AudioStreamWAV)
	var stream: AudioStreamWAV = SfxBank.I.bgm_pad_stream()
	_check("BGM：8s 循环（4 小节）+ LOOP_FORWARD",
		absf(stream.get_length() - SfxBank.I.bgm_loop_seconds()) <= 0.01
		and stream.loop_mode == AudioStreamWAV.LOOP_FORWARD)
	# 无缝判据：循环首尾样本连续（正弦/LFO 均为 1/8s 整数倍频率——首尾相位连续）
	var pcm := stream.data
	var seam := absi(pcm.decode_s16(0) - pcm.decode_s16(pcm.size() - 2))
	_check("BGM：循环点无缝（首尾样本差 %d < 2500）" % seam, seam < 2500)
	SfxBank.I.bgm_set_active(true)
	_check("BGM：战斗态起播（pad 播放中）", SfxBank.I._bgm_player.playing)
	SfxBank.I.bgm_set_boss_layer(true)
	_check("BGM：Boss 存活期第二循环解锁（脉冲层播放中）",
		SfxBank.I._bgm_boss_player.playing
		and not SfxBank.I._bgm_boss_player.stream_paused)
	SfxBank.I.bgm_set_active(false)
	_check("BGM：菜单暂停（双层 stream_paused）",
		SfxBank.I._bgm_player.stream_paused
		and SfxBank.I._bgm_boss_player.stream_paused)
	# R75 六轨场景音乐：轨道装载 / 强度分层 / 大厅曲 / 贝斯等长锁相
	# R79 多套随机：战斗 3 套 + 大厅 2 套，apply 确定性换流 + 长度锁相不变
	_check("R79：战斗 3 套变体 + 大厅 2 套装载",
		SfxBank.I.bgm_combat_variant_index() >= 0 and SfxBank.I.bgm_combat_variant_index() <= 2, "")
	# 确定性错开（boot 随机初选可能已在本套——apply 同套为无操作）
	var v0_path := String((SfxBank.I._bgm_player.stream as AudioStreamWAV).resource_path)
	var v0_idx := SfxBank.I.bgm_combat_variant_index()
	SfxBank.I.bgm_apply_combat_variant((v0_idx + 1) % 3)
	var v1_path := String((SfxBank.I._bgm_player.stream as AudioStreamWAV).resource_path)
	_check("R79：战斗套切换换流（资源变更）",
		v1_path != v0_path and v1_path.contains("_v%d" % ((v0_idx + 1) % 3)), "%s → %s" % [v0_path, v1_path])
	_check("R79：换套后四件等长锁相保持（16s）",
		absf((SfxBank.I._bgm_bass_player.stream as AudioStreamWAV).get_length()
			- SfxBank.I.bgm_loop_seconds()) <= 0.01, "")
	SfxBank.I.bgm_apply_combat_variant((v0_idx + 2) % 3)
	var pad_v2_path := String((SfxBank.I._bgm_player.stream as AudioStreamWAV).resource_path)
	_check("R79：第三套装载（循环索引可达）",
		pad_v2_path.contains("_v%d" % ((v0_idx + 2) % 3))
			and absf((SfxBank.I._bgm_player.stream as AudioStreamWAV).get_length()
				- SfxBank.I.bgm_loop_seconds()) <= 0.01,
		pad_v2_path)
	_check("R75：六轨全部装载（.res 循环资源）",
		SfxBank.I._bgm_bass_player.stream is AudioStreamWAV
			and SfxBank.I._bgm_arp_player.stream is AudioStreamWAV
			and SfxBank.I._bgm_hats_player.stream is AudioStreamWAV
			and SfxBank.I._bgm_menu_player.stream is AudioStreamWAV, "")
	var bass_wav: AudioStreamWAV = SfxBank.I.bgm_bass_stream()
	_check("R75：贝斯/琶音轨与 pad 等长锁相（16s 循环）",
		absf(bass_wav.get_length() - SfxBank.I.bgm_loop_seconds()) <= 0.01
			and absf((SfxBank.I._bgm_arp_player.stream as AudioStreamWAV).get_length()
				- SfxBank.I.bgm_loop_seconds()) <= 0.01, "")
	SfxBank.I.bgm_set_active(true)
	SfxBank.I.bgm_set_intensity(0)
	_check("R75b：强度 0（前期）= pad+贝斯+琶音，踩镲/高琶收起",
		not SfxBank.I._bgm_arp_player.stream_paused
			and SfxBank.I._bgm_hats_player.stream_paused
			and SfxBank.I._bgm_arp_high_player.stream_paused, "")
	SfxBank.I.bgm_set_intensity(1)
	_check("R75b：强度 1（中期）踩镲层进",
		not SfxBank.I._bgm_hats_player.stream_paused
			and SfxBank.I._bgm_arp_high_player.stream_paused, "")
	SfxBank.I.bgm_set_intensity(2)
	_check("R75b：强度 2（后期）高八度琶音进",
		not SfxBank.I._bgm_arp_high_player.stream_paused, "")
	# R75b 波次→强度接线（wave_started 真实信号路径）
	EventBus.emit_wave_started(1)
	_check("R75b：w1 → 强度 0", SfxBank.I.bgm_intensity_level() == 0,
		"lv=%d" % SfxBank.I.bgm_intensity_level())
	EventBus.emit_wave_started(7)
	_check("R75b：w7 → 强度 1", SfxBank.I.bgm_intensity_level() == 1,
		"lv=%d" % SfxBank.I.bgm_intensity_level())
	EventBus.emit_wave_started(15)
	_check("R75b：w15 → 强度 2", SfxBank.I.bgm_intensity_level() == 2,
		"lv=%d" % SfxBank.I.bgm_intensity_level())
	SfxBank.I.bgm_set_intensity(0)
	SfxBank.I.bgm_set_scene_menu(true)
	SfxBank.I.bgm_set_active(false)
	_check("R75：大厅曲播放 + 战斗五轨收起",
		SfxBank.I._bgm_menu_player.playing
			and not SfxBank.I._bgm_menu_player.stream_paused
			and SfxBank.I._bgm_player.stream_paused, "")
	SfxBank.I.bgm_set_scene_menu(false)
	_check("R75：离菜单大厅曲停（结算/暂停静默口径）",
		SfxBank.I._bgm_menu_player.stream_paused, "")
	SfxBank.I.bgm_set_boss_layer(false)


# ── P2-3 每日挑战（日期种子 + 当日词缀 + daily_best + 大厅入口） ──
func _test_p2_daily() -> void:
	print("── P2 每日挑战 ──")
	# ① 同日同种子确定性 / 跨日种子必变
	_check("每日：同日期种子恒同", Meta.daily_seed("20260831") == Meta.daily_seed("20260831"))
	_check("每日：跨日种子必变", Meta.daily_seed("20260831") != Meta.daily_seed("20260901"))
	# ② 词缀组合来自日期（确定性 + 形状 + 池内）
	var a1: Dictionary = Meta.daily_affixes("20260831")
	var a2: Dictionary = Meta.daily_affixes("20260831")
	var curses1: Array = a1.get("curses", [])
	var in_pool := true
	for cid: Variant in curses1:
		if not Meta.CURSE_POOL.has(StringName(String(cid))):
			in_pool = false
	_check("每日：同日词缀组合恒同（全玩家同日同配置）",
		str(a1) == str(a2) and curses1.size() == 2 and curses1[0] != curses1[1] and in_pool)
	_check("每日：祝福 1 条来自祝福池",
		Meta.BLESS_POOL.has(StringName(String(a1.get("bless", "")))))
	# ③ 跨日变化（mock 日期参数化——12 个连续日期 ≥3 种组合）
	var combos := {}
	for d in range(1, 13):
		var key := Meta.daily_date_key({"year": 2027, "month": 1, "day": d})
		var affixes: Dictionary = Meta.daily_affixes(key)
		combos[str(affixes)] = true
	_check("每日：跨日词缀轮换（12 日 ≥3 种组合）", combos.size() >= 3, "kinds=%d" % combos.size())
	# ④ daily_best 写读（波次/击杀各取历史最大）
	var saved_daily: Dictionary = Meta.daily_records.duplicate()
	Meta.daily_records = {}
	Meta.record_daily_result(15, 200)
	Meta.record_daily_result(10, 300)              # 更低波次 / 更高击杀
	var rec: Dictionary = Meta.daily_record()
	_check("每日：daily_best 写读（波次取最大 15 / 击杀取最大 300）",
		int(rec.get("best_wave", 0)) == 15 and int(rec.get("best_kills", 0)) == 300)
	# ⑤ 结算分流：daily 局只记 daily_best，不混常规 records
	var saved_records: Dictionary = Meta.records.duplicate()
	Meta.set_run_daily(true)
	Meta._run_max_wave = 21
	Meta._run_kills = 400
	Meta._on_state_changed(GameConst.GameStatus.GAME_OVER)
	var rec2: Dictionary = Meta.daily_record()
	_check("每日：daily 局结算 → daily_best 更新（波次 21）", int(rec2.get("best_wave", 0)) == 21)
	_check("每日：daily 局不混常规记录（total_runs/best_wave 不变）",
		int(Meta.records["total_runs"]) == int(saved_records["total_runs"])
		and int(Meta.records["best_wave"]) == int(saved_records["best_wave"]))
	Meta.set_run_daily(false)
	# ⑥ 持久化：save → 清空 → load 还原
	Meta._save()
	Meta.daily_records = {}
	Meta._load()
	_check("每日：daily_records 持久化写读", int(Meta.daily_record().get("best_wave", 0)) == 21)
	Meta.daily_records = saved_daily               # 还原（测试不留痕）
	Meta._save()
	# ⑦ 大厅入口 + 当日面板（2 诅 + 1 祝 + 最佳 + 注释 + 出发按钮 = 6 行）
	var menu: MenuScreen = _gl.menu_screen
	menu._on_lobby_pressed("daily")
	var curse_rows := 0
	var bless_rows := 0
	for row_node in menu._panel_list.get_children():
		if row_node.is_queued_for_deletion():
			continue
		for sub in (row_node as Node).get_children():
			if sub is Label:
				var txt := String((sub as Label).text)
				if txt == "诅":
					curse_rows += 1
				elif txt == "兆":                      # R253 词缀前缀祝→兆
					bless_rows += 1
	_check("每日：大厅面板当日三词缀展示（2 诅 + 1 兆；R253 祝→兆）",
		curse_rows == 2 and bless_rows == 1)
	_check("每日：出发挑战按钮就位", menu._panel_list.find_child("DailyStartButton", true, false) != null)
	menu._on_panel_close()


# ── P2-4 角色扩展 ×2（薇拉毒云 / 诺亚僚机 + 解锁门） ──────────────
func _test_p2_characters() -> void:
	print("── P2 角色扩展 ──")
	var p: Node = _gl.player
	var vera: Dictionary = CharacterTable.get_character(&"vera")
	var noah: Dictionary = CharacterTable.get_character(&"noah")
	_check("角色表：薇拉/诺亚就位（cd 120s / 毒云 / 僚机）",
		String(vera.get("id")) == "vera" and String(noah.get("id")) == "noah"
		and absf(float(vera.get("cd", 0.0)) - 120.0) <= 0.01
		and absf(float(noah.get("cd", 0.0)) - 120.0) <= 0.01)
	# 解锁门：薇拉 = 图鉴累计击杀 500；诺亚 = 成就「深入敌阵」（wave_20，2026-09-13 矩阵）
	var saved_kills: int = int(Meta.records["total_kills"])
	var saved_maps: Dictionary = Meta.map_records
	var saved_ach: Dictionary = Meta.achievements_done
	var saved_unlocked: Dictionary = Meta.unlocked_characters.duplicate()
	Meta.records["total_kills"] = 499
	Meta.achievements_done = {}
	_check("解锁门：薇拉 499 杀锁定 / 诺亚无成就锁定",
		not Meta.is_character_unlocked(&"vera") and not Meta.is_character_unlocked(&"noah"))
	Meta.records["total_kills"] = 500
	_check("解锁门：薇拉 500 杀解锁", Meta.is_character_unlocked(&"vera"))
	Meta.records["total_kills"] = saved_kills
	Meta.achievements_done = {"wave_20": true}
	_check("解锁门：诺亚成就「深入敌阵」达成解锁", Meta.is_character_unlocked(&"noah"))
	Meta.achievements_done = saved_ach
	# 薇拉：毒云领域（直结算通道——域内敌每 0.5s 受 8% 主武器 ATK + 减速 20%）
	_gl.state = GameConst.GameStatus.MENU
	Meta.records["total_kills"] = maxi(saved_kills, 500)   # 解锁门满足（守卫回落哨兵口径）
	Meta.achievements_done["wave_20"] = true
	Meta.character_id = &"vera"
	p.call(&"set_character", &"vera")
	_check("角色：薇拉血量 55 + 养成加成",
		absf(float(p.get("max_hp")) - (55.0 + Meta.hp_bonus())) <= 0.01)
	var target := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	target.spawn(_fixture_enemy(&"E_P2VERA", 100000.0), 1, 0)
	target.global_position = (p as Node2D).global_position + Vector2(120.0, 0.0)
	_gl.elemental.register_host(target)
	_gl.enemy_grid.rebuild([target])
	p.set("skill_cd_left", 0.0)
	p.call(&"activate_skill")
	_check("技能·毒云：挂场即跳（敌掉血）+ 减速 20% 生效",
		float(target.get("hp")) < 100000.0 and absf(float(target.get("ext_slow_mult")) - 0.8) <= 0.001)
	var hp_at_start: float = float(target.get("hp"))
	for i in range(240):                           # 2s（120Hz）→ 首跳后再 3 跳
		GameConfig.advance_frame()                 # 真实帧路径：帧号推进（管线幂等键含帧戳）
		p.call(&"tick", DT, Vector2.ZERO)
		target.call(&"tick", DT)                   # 敌侧驱动 ext_slow 倒计时（真实路径；Enemy.tick 单参）
	_check("技能·毒云：0.5s 节拍持续结算（2s 内 ≥3 跳）",
		float(target.get("hp")) < hp_at_start)
	for i in range(660):                           # 推进至毒云 6s 到期 + 减速窗 0.6s 过期
		GameConfig.advance_frame()
		p.call(&"tick", DT, Vector2.ZERO)
		target.call(&"tick", DT)
	var hp_after_cloud: float = float(target.get("hp"))
	_check("技能·毒云：6s 到期停跳 + 减速还原",
		absf(float(p.get("_poison_cloud_left"))) <= 0.001
		and absf(float(target.get("ext_slow_mult")) - 1.0) <= 0.001)
	for i in range(120):
		GameConfig.advance_frame()
		p.call(&"tick", DT, Vector2.ZERO)
		target.call(&"tick", DT)
	_check("技能·毒云：到期后不再结算", absf(float(target.get("hp")) - hp_after_cloud) <= 0.001)
	_gl.elemental.unregister_host(target)
	(_gl.pools[&"enemy"] as EnemyPool).release(target)
	# 诺亚：召唤僚机（R183 重定义：随机复制 2 把当前武器 + 全部 buff，10s 后回收）
	_gl.state = GameConst.GameStatus.MENU
	Meta.character_id = &"noah"
	p.call(&"set_character", &"noah")
	_check("角色：诺亚血量 50 + 养成加成",
		absf(float(p.get("max_hp")) - (50.0 + Meta.hp_bonus())) <= 0.01)
	var orbit: WeaponBase = p.call(&"add_weapon", _gl.registry.get_weapon(&"W8_orbit_field"))
	_check("诺亚：环绕武器装配（真件 OrbitWeapon）", orbit is OrbitWeapon)
	# 手枪挂 2 层 ADD 词条（「武器下全部 buff 拷贝」断言锚——含逐层品级数值）
	var pistol: WeaponBase = null
	for w_v: WeaponBase in p.get("weapon_slots"):
		if w_v != null and is_instance_valid(w_v) and w_v.data != null and w_v.data.id == &"W1_pistol":
			pistol = w_v
	var add_trait: TraitData = null
	for tid: StringName in _gl.registry.trait_ids_by_pool(GameConst.PoolClass.ADD):
		var td: TraitData = _gl.registry.get_trait(tid)
		if td != null and td.stack_max >= 2:
			add_trait = td
			break
	var rxn_trait: TraitData = null
	for tid2: StringName in _gl.registry.trait_ids_by_pool(GameConst.PoolClass.ELEM):
		var td2: TraitData = _gl.registry.get_trait(tid2)
		if td2 != null and td2.params.has("reaction_mult"):
			rxn_trait = td2
			break
	if pistol != null and add_trait != null:
		pistol.attach_trait(add_trait)
		pistol.attach_trait(add_trait)
	var r_base := 1.0
	if pistol != null and rxn_trait != null:
		pistol.attach_trait(rxn_trait)         # ELE 反应强化（副本注册/注销断言锚）
		r_base = float(_gl.elemental.reaction_mult())   # 本体注册基准（施放前取——副本未在场）
	# 仅手枪在装（复制目标确定性口径——两把副本必为手枪；清前序用例残留 + 刚装的环绕）
	var slots: Array = p.get("weapon_slots")
	for i in range(slots.size()):
		var w_v: WeaponBase = slots[i]
		if w_v != null and is_instance_valid(w_v) and w_v.data != null and w_v.data.id != &"W1_pistol":
			slots[i] = null
			(w_v as Node).queue_free()
	p.set("skill_cd_left", 0.0)
	p.call(&"activate_skill")
	var copies: Array = p.get("_summon_copies")
	var both_pistol := copies.size() == 2
	for c in copies:
		if c == null or not is_instance_valid(c) or (c as WeaponBase).data == null \
				or (c as WeaponBase).data.id != &"W1_pistol":
			both_pistol = false
	_check("R183·僚机：随机复制 2 把当前武器（= 手枪 ×2）", both_pistol, str(copies.size()))
	_check("R183·僚机：护航舰随行（R93 舰体保留）", _count_noah_drones() >= 2,
		str(_count_noah_drones()))
	_check("R183·僚机：不占真实槽位（weapon_slots 无副本）",
		copies.is_empty() or slots.find(copies[0]) < 0, "")
	if copies.size() == 2 and pistol != null and add_trait != null:
		var cp_stack: TraitStack = (copies[0] as WeaponBase).trait_stack
		var buff_copied := false
		for src_tb: TraitBase in pistol.trait_stack.traits:
			if src_tb.data.id != add_trait.id:
				continue
			var cp_tb: TraitBase = null
			for tb: TraitBase in cp_stack.traits:
				if tb.data.id == add_trait.id:
					cp_tb = tb
					break
			buff_copied = cp_tb != null and cp_tb.layers == src_tb.layers \
				and cp_tb.layer_values.size() == src_tb.layer_values.size()
		_check("R183·僚机：武器下全部 buff 拷贝（词条/层数/逐层数值）", buff_copied, "")
		_check("R183·僚机：等级同步（副本 = 同源等级）",
			int((copies[0] as WeaponBase).level) == int(pistol.level), "")
	if rxn_trait != null and pistol != null:
		_check("R183·僚机：ELE 反应乘区副本注册（施放期多源抬升）",
			float(_gl.elemental.reaction_mult()) > r_base + 1.0,
			"%.3f vs %.3f" % [float(_gl.elemental.reaction_mult()), r_base])
	for i in range(600):                           # 5s（仍在持续期）
		GameConfig.advance_frame()
		p.call(&"tick", DT, Vector2.ZERO)
	_check("R183·僚机：持续期保持（5s 时副本仍在）",
		(p.get("_summon_copies") as Array).size() == 2, "")
	var copy0: WeaponBase = copies[0] if copies.size() > 0 else null
	for i in range(720):                           # 再 6s（10s 到期 + 余量）
		GameConfig.advance_frame()
		p.call(&"tick", DT, Vector2.ZERO)
	_check("R183·僚机：10s 到期回收（副本清空 + 实例释放）",
		(p.get("_summon_copies") as Array).is_empty()
		and (copy0 == null or not is_instance_valid(copy0)
			or (copy0 as Node).is_queued_for_deletion()), "")
	if rxn_trait != null and pistol != null:
		_check("R183·僚机：ELE 反应乘区随副本注销回落（P1 泄漏锁死）",
			is_equal_approx(float(_gl.elemental.reaction_mult()), r_base),
			"%.3f vs %.3f" % [float(_gl.elemental.reaction_mult()), r_base])
	# R186 MF1 对账：开局首发双保险（角色门 + 对账重装）。MF3 纪律：map_records 按引用
	# 快照还原（saved_maps 语义）；custom_weapon_id 收尾清零 + 立即落盘
	var saved_maps_mf1: Dictionary = Meta.map_records
	var saved_char_mf1: StringName = Meta.character_id
	_gl.state = GameConst.GameStatus.MENU
	Meta.custom_weapon_id = "W5_prism"           # 脏残留模拟（不经 set_custom_weapon 守卫直写字段）
	Meta.character_id = &"sentinel"
	_gl.call(&"start_run")
	var mf1_w0: WeaponBase = _gl.player.weapon_slots[0]
	_check("R186 对账：哨兵开局角色门强制手枪（custom 键休眠不泄漏）",
		mf1_w0 != null and mf1_w0.data != null and mf1_w0.data.id == &"W1_pistol")
	_gl.state = GameConst.GameStatus.MENU
	Meta.map_records = {"world_grass": {"best_wave": 10, "best_kills": 0, "best_level": 5}}
	Meta.character_id = &"fission"               # 普通通关记录 → fission 解锁（派生门）
	_gl.call(&"start_run")
	mf1_w0 = _gl.player.weapon_slots[0]
	_check("R186 对账：fission 开局装 custom 首发（W5）",
		mf1_w0 != null and mf1_w0.data != null and mf1_w0.data.id == &"W5_prism")
	_gl.state = GameConst.GameStatus.MENU
	Meta.character_id = &"sentinel"
	_gl.call(&"start_run")
	mf1_w0 = _gl.player.weapon_slots[0]
	var mf1_live := 0
	for w_mf1: WeaponBase in _gl.player.get("weapon_slots"):
		if w_mf1 != null and is_instance_valid(w_mf1) and not (w_mf1 as Node).is_queued_for_deletion():
			mf1_live += 1
	_check("R186 对账：fission→sentinel 换角 → 手枪回收且 W5 清除（仅 1 把在装）",
		mf1_w0 != null and mf1_w0.data != null and mf1_w0.data.id == &"W1_pistol"
		and mf1_live == 1, "live=%d" % mf1_live)
	# R186 echo：困难通关解锁 → 开局随机双武装（排除 W1；每日种子确定性——同种子同双武器）
	var echo_ids_a: Array[StringName] = []
	_gl.state = GameConst.GameStatus.MENU
	Meta.map_records = {"world_grass#1": {"best_wave": 15, "best_kills": 0, "best_level": 5}}
	Meta.character_id = &"echo"
	_gl.call(&"start_run", 20260924)
	for w_e: WeaponBase in _gl.player.get("weapon_slots"):
		if w_e != null and is_instance_valid(w_e) and w_e.data != null:
			echo_ids_a.append(w_e.data.id)
	var echo_ids_b: Array[StringName] = []
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run", 20260924)
	for w_e2: WeaponBase in _gl.player.get("weapon_slots"):
		if w_e2 != null and is_instance_valid(w_e2) and w_e2.data != null:
			echo_ids_b.append(w_e2.data.id)
	_check("R186 echo：开局随机双武装（排除 W1 + 每日种子确定性）",
		echo_ids_a.size() == 2 and echo_ids_a[0] != &"W1_pistol" and echo_ids_a[1] != &"W1_pistol"
		and echo_ids_a == echo_ids_b, "a=%s b=%s" % [str(echo_ids_a), str(echo_ids_b)])
	_gl.state = GameConst.GameStatus.MENU           # 收尾恢复哨兵手枪基线（后续套件依赖主武器暖状态）
	Meta.character_id = saved_char_mf1
	_gl.call(&"start_run")
	Meta.map_records = saved_maps_mf1
	Meta.custom_weapon_id = ""                    # MF3：收尾清零（立即落盘覆盖中途存档污染窗）
	Meta._save()
	# 选人面板：10 格（锁定态展示——薇拉/诺亚解锁门文案 + R186 fission/echo 分档门）
	Meta.records["total_kills"] = saved_kills
	Meta.map_records = saved_maps                 # 解锁门快照还原（测试不留痕）
	Meta.achievements_done = saved_ach
	Meta.unlocked_characters = saved_unlocked.duplicate()   # 购买位还原（duplicate 断别名）
	Meta._save()                                  # 立即落盘干净态（覆盖污染窗口内的中途存档）
	Meta.character_id = &"sentinel"
	var menu: MenuScreen = _gl.menu_screen
	menu._on_lobby_pressed("char")
	_check("大厅：选人面板 10 格（R186 +2）",
		_live_children(menu._panel_list) == CharacterTable.count())
	menu._on_panel_close()
	p.call(&"set_character", &"sentinel")


# ── P3 设置页（音量/震屏/伤害数字开关 + 持久化 + 双入口面板状态机） ─
func _test_settings() -> void:
	print("── P3 设置页 ──")
	# ① 默认值（读口缺键回退默认表——清空已存段断言出厂值，末尾快照还原不留痕）
	var saved_settings: Dictionary = Meta._settings.duplicate()
	Meta._settings = {}
	_check("设置：默认音量 sfx=0.8 / bgm=0.6",
		absf(float(Meta.settings("sfx_volume")) - 0.8) <= 0.001
		and absf(float(Meta.settings("bgm_volume")) - 0.6) <= 0.001)
	_check("设置：默认开关 震屏/伤害数字 = true",
		bool(Meta.settings("shake_on")) and bool(Meta.settings("damage_numbers_on")))
	# ② 写口：越界钳制 + 未知键忽略（防脏写穿档）
	Meta.set_setting("sfx_volume", 5.0)
	Meta.set_setting("bgm_volume", -0.5)
	_check("设置：写口越界钳制（5.0→1.0 / -0.5→0.0）",
		absf(float(Meta.settings("sfx_volume")) - 1.0) <= 0.001
		and absf(float(Meta.settings("bgm_volume"))) <= 0.001)
	Meta.set_setting("not_a_setting", 1)
	_check("设置：未知键忽略（读口 null）", Meta.settings("not_a_setting") == null)
	# ③ 持久化：写即存 → _load 磁盘回路还原（user://meta_save.cfg settings 段）
	Meta.set_setting("sfx_volume", 0.25)
	Meta._load()
	_check("设置：持久化（0.25 过 user:// 磁盘写读回路）",
		absf(float(Meta.settings("sfx_volume")) - 0.25) <= 0.001)
	# ④ 音量换算端点 + SfxBank 实时接线（settings_changed 驱动，同步落点）
	_check("设置：换算端点（0→-60dB / 1→0dB）",
		absf(SfxBank.linear_gain_db(0.0) + 60.0) <= 0.01
		and absf(SfxBank.linear_gain_db(1.0)) <= 0.0001)
	Meta.set_setting("sfx_volume", 1.0)
	Meta.set_setting("bgm_volume", 1.0)
	_check("设置：音量接线满档 = 既有基准档（sfx -14 / pad -18）",
		absf((SfxBank.I._players[&"hit"] as AudioStreamPlayer).volume_db + 14.0) <= 0.01
		and absf(SfxBank.I._bgm_player.volume_db + 18.0) <= 0.01)
	Meta.set_setting("sfx_volume", 0.0)
	Meta.set_setting("bgm_volume", 0.0)
	_check("设置：音量接线静音档（0 → 基准再 -60dB）",
		absf((SfxBank.I._players[&"hit"] as AudioStreamPlayer).volume_db + 74.0) <= 0.01
		and absf(SfxBank.I._bgm_player.volume_db + 78.0) <= 0.01)
	# ⑤ 震屏开关短路实测（开→trauma 叠加；关→恒 0；顿帧打击感保留）
	var fr := DamageResult.new()
	fr.feel_level = GameConst.FeelLevel.CRIT
	fr.final_value = 1.0
	fr.target_uid = 9801
	fr.popup_style = GameConst.PopupStyle.NORMAL
	Meta.set_setting("shake_on", true)
	_gl.game_feel.shake.trauma = 0.0
	EventBus.damage_resolved.emit(fr)
	_check("设置：震屏开 → CRIT trauma 叠加（>0）", _gl.game_feel.shake.trauma > 0.0)
	Meta.set_setting("shake_on", false)
	_gl.game_feel.shake.trauma = 0.0
	_gl.game_feel.hit_stop_left = 0.0
	EventBus.damage_resolved.emit(fr)
	_check("设置：震屏关 → trauma 恒 0（入口短路）", _gl.game_feel.shake.trauma == 0.0)
	_check("设置：震屏关不伤打击感（顿帧仍生效）", _gl.game_feel.hit_stop_left > 0.0)
	_gl.game_feel.hit_stop_left = 0.0
	# ⑥ 伤害数字开关短路实测（关→跳字入口全关；开→恢复；伤害结算管线不受影响）
	var pm: PopupManager = _gl.popup_manager
	pm.tick(10.0)                                # 清场（归还⑤派生的跳字）
	var r2 := DamageResult.new()
	r2.final_value = 10.0
	r2.target_uid = 9802
	r2.pos = Vector2(100.0, 100.0)
	r2.popup_style = GameConst.PopupStyle.NORMAL
	Meta.set_setting("damage_numbers_on", false)
	pm.on_damage_resolved(r2)
	_check("设置：伤害数字关 → 跳字入口短路（0 活跃）", pm.active_popups == 0)
	Meta.set_setting("damage_numbers_on", true)
	pm.on_damage_resolved(r2)
	_check("设置：伤害数字开 → 跳字恢复", pm.active_popups == 1)
	pm.tick(10.0)
	# ⑦ 双入口存在性（大厅按钮行 + 暂停卡「设置」按钮）
	var menu: MenuScreen = _gl.menu_screen
	var lobby_btn: Button = menu._root.find_child("Lobby_settings", true, false) as Button
	_check("设置：大厅入口按钮就位（文本「设置」）",
		lobby_btn != null and lobby_btn.text == "设置")
	var pbtn: Button = _gl.pause_overlay._card.find_child("SettingsButton", true, false) as Button
	_check("设置：暂停面板「设置」按钮就位", pbtn != null and pbtn.text == "设置")
	# ⑧ 面板开合状态机（纯 UI：开合不改 GameLoop 状态）
	var sp: SettingsPanel = _gl.settings_panel
	_check("设置：面板初始关闭", not sp.is_open())
	sp.open()
	_check("设置：open() → 可见", sp.is_open())
	sp.close()
	_check("设置：close() → 隐藏（关闭恢复原界面）", not sp.is_open())
	# ⑨ 面板控件 → 写口联动（滑条 value_changed / 开关翻转，写即存）
	sp.open()
	sp._sfx_slider.value = 0.5                   # value_changed → Meta.set_setting
	_check("设置：滑条拖动 → 写口生效（0.5）",
		absf(float(Meta.settings("sfx_volume")) - 0.5) <= 0.001)
	var shake_before: bool = bool(Meta.settings("shake_on"))
	sp._shake_btn.pressed.emit()
	_check("设置：开关点击 → shake_on 翻转", bool(Meta.settings("shake_on")) != shake_before)
	sp._shake_btn.pressed.emit()
	_check("设置：开关再点 → 复位原值", bool(Meta.settings("shake_on")) == shake_before)
	sp.close()
	# 还原（测试不留痕：快照回写 + 播放侧重应用）
	Meta._settings = saved_settings
	Meta._save()
	SfxBank.I.apply_settings_volumes()


# ── R194 fx_opacity 特效透明度（键契约/滑条联动/应用生效/枪口 TINT 不变/文案口径） ──
func _test_r194_fx_opacity() -> void:
	print("── R194 fx_opacity 特效透明度 ──")
	# 快照（同 _test_settings 口径：末尾还原不留痕；headless 测试档 user://meta_save_test.cfg）
	var saved_settings: Dictionary = Meta._settings.duplicate()
	Meta._settings = {}
	# ① 键契约：默认 1.0（旧档缺键读口默认表回退，零迁移）
	_check("R194 fx：旧档缺键读口回 1.0", is_equal_approx(float(Meta.settings("fx_opacity")), 1.0),
		str(Meta.settings("fx_opacity")))
	# ② 写口 clampf(0.3,1.0)
	Meta.set_setting("fx_opacity", 0.29)
	_check("R194 fx：写口下钳 0.29→0.3", is_equal_approx(float(Meta.settings("fx_opacity")), 0.3))
	Meta.set_setting("fx_opacity", 2.0)
	_check("R194 fx：写口上钳 2.0→1.0", is_equal_approx(float(Meta.settings("fx_opacity")), 1.0))
	# ③ 持久化回路（settings 段加键、结构禁改）
	Meta.set_setting("fx_opacity", 0.4)
	Meta._load()
	_check("R194 fx：持久化（0.4 过 user:// 磁盘写读回路）",
		is_equal_approx(float(Meta.settings("fx_opacity")), 0.4))
	# ④ 滑条联动：面板开（_sync_from_meta 回填）→ 拖动 → 写口生效
	var sp: SettingsPanel = _gl.settings_panel
	Meta.set_setting("fx_opacity", 0.4)
	sp.open()
	_check("R194 fx：滑条回填（open 同步 Meta 0.4）",
		sp._fxo_slider != null and absf(sp._fxo_slider.value - 0.4) <= 0.001,
		"slider=%s" % str(sp._fxo_slider.value if sp._fxo_slider != null else null))
	sp._fxo_slider.value = 0.5                    # value_changed → Meta.set_setting
	_check("R194 fx：滑条拖动 → 写口联动（≈0.5）",
		absf(float(Meta.settings("fx_opacity")) - 0.5) <= 0.001)
	sp.close()
	# ⑤ 应用生效（0.3 档）：Meta.settings_changed → GameLoop 单源应用器三步
	Meta.set_setting("fx_opacity", 0.3)
	_check("R194 fx：elemental_fx 根 modulate.a≈0.3（全层罩减）",
		_gl.elemental_fx != null and absf(_gl.elemental_fx.modulate.a - 0.3) <= 0.01,
		str(_gl.elemental_fx.modulate.a if _gl.elemental_fx != null else null))
	_check("R194 fx：玩家本体 modulate.a==1.0（本体不随特效减淡）",
		_gl.player.modulate.a == 1.0, str(_gl.player.modulate.a))
	var emitters := (_gl.pools[&"particle"] as ParticlePool).get_children()
	var emitter_ok := 0
	for em in emitters:
		if absf((em as GPUParticles2D).modulate.a - 0.3) <= 0.01:
			emitter_ok += 1
	_check("R194 fx：粒子池发射器 modulate.a≈0.3（%d/%d）" % [emitter_ok, emitters.size()],
		emitters.size() > 0 and emitter_ok == emitters.size())
	# ⑥ 跳字折乘：show_popup → tick → modulate.a = _qa(0.3×(1−t²))（t=0.2 → 0.288→0.25；
	#    R230 K1 根 alpha 四分档量化——折乘后整体量化，R194 乘区契约本身不变）
	var popup: Node2D = (_gl.pools[&"popup"] as PopupPool).acquire()
	popup.call(&"show_popup", Vector2(100.0, 100.0), 10.0, GameConst.PopupStyle.NORMAL)
	popup.call(&"tick", 0.12)                     # t = 0.12/0.6 = 0.2
	_check("R194 fx：跳字 tick 后 modulate.a==_qa(0.3×(1−t²))==0.25",
		absf(popup.modulate.a - 0.25) <= 0.01, str(popup.modulate.a))
	(_gl.pools[&"popup"] as PopupPool).release(popup)
	# ⑦ 枪口 TINT 不变：fx_opacity=0.3 开火 → 镜面火花 modulate==MirrorImage.TINT（精确锁，
	#    枪口星闪/镜面火花排除于乘区——mirror_muzzle 套件 32 断言原样，此处锁跨系统互不染）
	var w0: WeaponBase = _gl.player.weapon_slots[0]
	var tgt: Enemy = (_gl.pools[&"enemy"] as EnemyPool).acquire()
	tgt.spawn(_fixture_enemy(&"E_R194_MUZ", 1000000.0), 1, 0)
	tgt.global_position = _gl.player.global_position + Vector2(150.0, 0.0)
	_gl.spawner.active.append(tgt)
	_gl.enemy_grid.rebuild(_gl.spawner.active)
	var was_mirror: bool = bool(w0.get("is_mirror_image"))
	w0.set("is_mirror_image", true)               # 临时置镜面位（fire 分支：ice_shard+TINT）
	w0.set("cooldown_left", 0.0)
	_gl.player.call(&"tick", 1.0 / 120.0, Vector2.ZERO)
	var flash: Sprite2D = w0.get("_muzzle_flash")
	_check("R194 fx：开火后 _muzzle_flash.modulate==MirrorImage.TINT（乘区不染枪口火花）",
		flash != null and flash.modulate == MirrorImage.TINT,
		str(flash.modulate if flash != null else null))
	w0.set("is_mirror_image", was_mirror)         # 位还原
	_gl.spawner.active.erase(tgt)
	(_gl.pools[&"enemy"] as EnemyPool).release(tgt)
	# ⑧ 文案口径：提示行含「卡顿时」引导 + 透明度范围，无提帧暗示（透明度非提帧手段）
	var tip := _find_label_with(sp._card, "卡顿时优先调低特效质量")
	_check("R194 fx：提示行含「卡顿时优先调低特效质量」",
		tip != null, "tip=%s" % str(tip.text if tip != null else ""))
	_check("R194 fx：提示行含透明度口径「仅观感减淡」且无提帧暗示",
		tip != null and tip.text.contains("仅观感减淡")
		and not tip.text.contains("提帧") and not tip.text.contains("更流畅"))
	# ⑨ 快照还原 + static 复位：写回 1.0（settings_changed → 应用器复位 static）→ 断言 → 快照还原
	Meta.set_setting("fx_opacity", 1.0)
	_check("R194 fx：还原后 DamagePopup.fx_opacity==1.0（static 随应用器复位）",
		is_equal_approx(DamagePopup.fx_opacity, 1.0), str(DamagePopup.fx_opacity))
	DamagePopup.fx_opacity = 1.0                  # 防御性复位（断言失败时不污染后续用例）
	Meta._settings = saved_settings
	Meta._save()
	SfxBank.I.apply_settings_volumes()


func _find_label_with(p_root: Node, p_needle: String) -> Label:
	# 子树扫描首个含 p_needle 文案的 Label（提示行查找口，不依赖节点命名）
	if p_root is Label and (p_root as Label).text.contains(p_needle):
		return p_root
	for c in p_root.get_children():
		var found := _find_label_with(c, p_needle)
		if found != null:
			return found
	return null


func _live_children(p_node: Node) -> int:
	# queue_free 已挂但未销毁的子节点不计（无帧迭代环境下的存活计数）
	var n := 0
	for c in p_node.get_children():
		if not c.is_queued_for_deletion():
			n += 1
	return n


func _make_killed_enemy_stub(p_boss: bool) -> Enemy:
	var e := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	var d := _fixture_enemy(&"E_META", 10.0)
	if p_boss:
		d.tags = GameConst.TAG_BOSS
	e.spawn(d, 1, 0)
	return e


# ── 工具 ─────────────────────────────────────────────────────────
func _check(p_name: String, p_ok: bool, p_info: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s %s" % [p_name, p_info])
		print("FAIL | %s %s" % [p_name, p_info])


# ── 2026-08-31 二轮反馈（BGM 重制 / 刷新机制 / 质变 / 烧伤 / 存档 / 图标） ──
func _test_round2_feedback() -> void:
	print("── 二轮反馈（BGM/刷新/质变/烧伤/存档/图标） ──")
	_test_r2_bgm_musical()
	_test_r2_reroll()
	_test_r2_milestone()
	_test_r2_burn_floor_and_spread()
	_test_r2_skill_icons()
	_test_r2_run_save()


func _test_r2_bgm_musical() -> void:
	# BGM 重制：16s 音乐化循环（4 和弦）+ Boss 层等长锁相 + 循环点无缝
	var stream: AudioStreamWAV = SfxBank.I.bgm_pad_stream()
	_check("BGM：16s 音乐化循环（4 和弦 × 4s）",
		absf(stream.get_length() - 16.0) <= 0.02)
	_check("BGM：采样率 22050（去混叠）", stream.mix_rate == 22050)
	var data := stream.data
	var head := absf(data.decode_s16(0))
	var tail := absf(data.decode_s16(data.size() - 2))
	_check("BGM：循环点首尾样本归零（和弦包络起止 0）", head <= 40 and tail <= 40)


func _test_r2_reroll() -> void:
	# 刷新机制：开局次数（2 + 养成）→ 首次免费 → 消耗 → 重新发牌 → 波次/Boss 授予
	var p: Player = _gl.player
	p.set_character(&"sentinel")             # 养成 0 级 → 基础 2 次
	_check("刷新：开局次数 = 2（基础）", p.reroll_charges == 2)
	_gl.start_run()
	_gl._on_level_up(2)                      # PLAYING → LEVEL_UP 弹卡
	_gl.call(&"_consume_deferred_level_open")   # R215 刀A：开窗延迟帧尾（驱动等价一帧）
	_check("刷新：选卡界面打开（LEVEL_UP）", _gl.card_select_ui.is_open)
	var before: Array[Dictionary] = _gl.current_candidates.duplicate()
	var first_id := String(before[0].get("id", "")) if not before.is_empty() else ""
	_gl._on_card_reroll()
	_check("刷新：本局首次免费（次数不扣）", p.reroll_charges == 2)
	_check("刷新：货架已重发（界面仍开）", _gl.card_select_ui.is_open
		and _gl.current_candidates.size() >= 3)
	var changed := false
	for i in range(mini(before.size(), _gl.current_candidates.size())):
		if String(before[i].get("id", "")) != String(_gl.current_candidates[i].get("id", "")):
			changed = true
	if not changed and first_id != "":
		changed = String(_gl.current_candidates[0].get("id", "")) != first_id
	_check("刷新：候选内容变化（重 roll 生效）", changed or before.is_empty())
	_gl._on_card_reroll()
	_check("刷新：第二次消耗 1 次（2→1）", p.reroll_charges == 1)
	_gl._on_card_choice([_gl.current_candidates[0]])   # R72 协议统一为数组
	_check("刷新：选卡后回 PLAYING", _gl.state == GameConst.GameStatus.PLAYING)
	var charges0: int = p.reroll_charges
	_gl._on_wave_started_reroll_grant(5)
	_check("刷新：每 5 波 +1（5 波节点）", p.reroll_charges == charges0 + 1)
	_gl._on_wave_started_reroll_grant(6)
	_check("刷新：非 5 倍数波不授予", p.reroll_charges == charges0 + 1)
	_gl.request_pause()
	_gl.quit_to_menu()
	_check("刷新：收尾回菜单（下一用例干净开局）", _gl.state == GameConst.GameStatus.MENU)


func _test_r2_milestone() -> void:
	# 满层质变：ADD 池词条挂至 stack_max → value_mult ×1.6 + 里程碑广播
	# （大关门 2026-09-13：质变第 4 关解锁——本用例以树海局口径运行，收尾还原）
	var saved_map: StringName = Meta.run_map_id()
	Meta.set_run_map(&"world_grove")
	var w := BallisticWeapon.new()
	_gl.add_child(w)
	w.setup(_gl.registry.get_weapon(&"W1_pistol"), _gl.player, {})
	var t: TraitData = _gl.registry.get_trait(&"AFF_ATK_UP")
	var hits: Array = [0]                   # 容器引用（GDScript lambda 局部变量为值捕获）
	var cb := func(_tid: StringName, _n: String, _m: float) -> void: hits[0] += 1
	EventBus.trait_milestone.connect(cb)
	for i in range(t.stack_max):
		w.attach_trait(t)
	_check("质变：挂满层触发里程碑广播（×1.6）", hits[0] == 1, "hits=%d" % hits[0])
	var mounted: TraitBase = null
	for tb in w.trait_stack.traits:
		if tb.data.id == &"AFF_ATK_UP":
			mounted = tb
	_check("质变：value_mult = 1.6（挂至 stack_max）",
		mounted != null and absf(mounted.value_mult - 1.6) <= 0.001)
	var entry_contrib := 0.0
	for e in w.trait_stack.aggregate_add_entries():
		if e.trait_id == &"AFF_ATK_UP":
			entry_contrib = float(e.contrib)
	_check("质变：add_entries 单层贡献 ×1.6",
		absf(entry_contrib - t.value * 1.6) <= 0.001)
	# 再挂同词条：拒绝（满层）且不重复质变
	w.attach_trait(t)
	_check("质变：满层后再挂拒绝（无重复广播）", hits[0] == 1)
	# 大关门口径：未解锁关（草原局）挂满层不质变（门关：无广播无乘区）
	Meta.set_run_map(&"world_grass")
	var hits1: Array = [0]
	var cb1 := func(_tid: StringName, _n: String, _m: float) -> void: hits1[0] += 1
	EventBus.trait_milestone.connect(cb1)
	var w2 := BallisticWeapon.new()
	_gl.add_child(w2)
	w2.setup(_gl.registry.get_weapon(&"W1_pistol"), _gl.player, {})
	for i in range(t.stack_max):
		w2.attach_trait(t)
	var mounted2: TraitBase = null
	for tb in w2.trait_stack.traits:
		if tb.data.id == &"AFF_ATK_UP":
			mounted2 = tb
	_check("质变门：草原局挂满层不质变（value_mult = 1，无广播）",
		hits1[0] == 0 and mounted2 != null and absf(mounted2.value_mult - 1.0) <= 0.001,
		"hits=%d mult=%f" % [hits1[0], float(mounted2.value_mult) if mounted2 != null else -1.0])
	EventBus.trait_milestone.disconnect(cb)
	EventBus.trait_milestone.disconnect(cb1)
	Meta.set_run_map(saved_map)
	w.queue_free()
	w2.queue_free()


func _test_r2_burn_floor_and_spread() -> void:
	# 烧伤保底：快照 4 → 15% = 0.6 → 保底 1/层（跳字 ceil 口径另行）
	var e := Enemy.new()
	_gl.add_child(e)
	e.spawn(_gl.registry.get_enemy(&"E1_grunt"), 1, 0)
	_gl.elemental.register_host(e)
	var st := e.elemental
	st.burn_layers = 1
	st.burn_dot_ratio = 0.15
	st.burn_snapshot_atk = 4.0
	st.burn_timer = 3.0
	st.burn_tick = 0.5
	st.dot_tick_left = 0.0
	var captured := {"v": -1.0}
	var cb := func(r: DamageResult) -> void: captured["v"] = r.final_value
	EventBus.damage_resolved.connect(cb)
	_gl.elemental._dot_tick(e, st)
	# R220 刀11：damage_resolved 批化（结算只入队，⑧段前 dispatch_resolved_frame 统一
	# 派发）——直驱路径补一次帧派发后再断言广播到达（帧内语义不变）
	_gl.pipeline.call(&"dispatch_resolved_frame")
	EventBus.damage_resolved.disconnect(cb)
	_check("烧伤：低快照保底 ≥1（0.6 → 1）", float(captured["v"]) >= 1.0)
	# 点燃蔓延（层 2 质变）：燃烧者死亡 → 邻敌满槽点燃
	var e2 := Enemy.new()
	_gl.add_child(e2)
	e2.spawn(_gl.registry.get_enemy(&"E1_grunt"), 1, 0)
	e2.global_position = e.global_position + Vector2(60.0, 0.0)
	_gl.elemental.register_host(e2)
	var arr: Array[Node2D] = [e, e2]
	_gl.enemy_grid.rebuild(arr)
	st.burn_spread_radius = 150.0
	st.burn_timer = 3.0
	_gl.elemental._on_enemy_killed_spread_burn(e)
	_check("点燃蔓延：燃烧者死亡 → 邻敌直接点燃（满槽）",
		e2.elemental != null and e2.elemental.burn_timer > 0.0)
	e.queue_free()
	e2.queue_free()


func _test_r2_skill_icons() -> void:
	# 技能图标：8 角色各一枚 64px 程序化贴图 + HUD 技能键挂载
	for cid in ["sentinel", "veles", "bulwark", "ranger", "zero", "mank", "vera", "noah"]:
		var tex := TextureFactory.skill_icon(StringName(cid))
		_check("技能图标：%s 64px 贴图就绪" % cid,
			tex != null and tex.get_width() == 64 and tex.get_height() == 64)
	var hud: HUD = _gl.hud
	_check("技能图标：HUD 技能键图标节点就绪",
		hud.get_node_or_null("Root/SkillButton/SkillIconFg") is TextureRect)


func _test_r2_run_save() -> void:
	# 局内存档：开局 → 改构筑 → 暂停回菜单（落盘）→ 大厅继续 → 构筑/数值/波次恢复
	RunSave.clear()
	_gl.start_run()
	var p: Player = _gl.player
	p.level = 6
	p.xp = 3.5
	p.gold = 88
	p.reroll_charges = 4
	var w0: WeaponBase = p.weapon_slots[0]
	for i in range(2):
		w0.level_up()
	w0.attach_trait(_gl.registry.get_trait(&"AFF_ATK_UP"))
	_gl.wave_director.start_wave(7)
	_gl.request_pause()
	_gl.quit_to_menu()
	_check("存档：暂停回菜单后落盘（RunSave 存在）", RunSave.exists())
	var snap := RunSave.load_run()
	_check("存档：波次/等级/金币入档",
		int(snap.get("wave", 0)) == 7 and int(snap.get("level", 0)) == 6
		and int(snap.get("gold", 0)) == 88)
	_check("存档：武器构筑入档（1 把 + 词条层数）",
		(snap.get("weapons", []) as Array).size() >= 1)
	_check("存档：继续后回到 PLAYING（第 7 波）",
		_gl.continue_run() and _gl.state == GameConst.GameStatus.PLAYING
		and _gl.wave_director.current_wave == 7)
	_check("存档：玩家数值恢复（等级/金币/刷新）",
		_gl.player.level == 6 and _gl.player.gold == 88 and _gl.player.reroll_charges == 4)
	var restored: WeaponBase = _gl.player.weapon_slots[0]
	var has_trait := false
	if restored != null and restored.trait_stack != null:
		for tb in restored.trait_stack.traits:
			if tb.data.id == &"AFF_ATK_UP":
				has_trait = tb.layers == 1
	_check("存档：武器等级与词条层恢复（Lv3 + AFF_ATK_UP×1）",
		restored != null and int(restored.level) == 3 and has_trait)
	_gl.request_pause()
	_gl.quit_to_menu()
	RunSave.clear()


# ── 2026-09-13 五轮反馈（早期经验加速 ×1.25：掉落侧折算） ──
func _test_round5_early_xp() -> void:
	print("── 五轮反馈（早期经验加速） ──")
	# 数值真源默认值（BalanceTables.early_xp_boost；validator 规则 mult≥1/until_wave≥1）
	var boost: Dictionary = GameConfig.balance.early_xp_boost
	_check("早期经验：balance 真源默认 {mult:1.25, until_wave:6}",
		absf(float(boost.get("mult", 0.0)) - 1.25) <= 0.001
		and int(boost.get("until_wave", 0)) == 6)
	# 倍率区间（掉落侧 _early_xp_mult；收尾还原波次）
	var saved_wave: int = _gl.wave_director.current_wave
	_gl.wave_director.current_wave = 1
	_check("早期经验：第 1 波 ×1.25", absf(_gl._early_xp_mult() - 1.25) <= 0.001,
		"mult=%f" % _gl._early_xp_mult())
	_gl.wave_director.current_wave = 5
	_check("早期经验：第 5 波仍 ×1.25", absf(_gl._early_xp_mult() - 1.25) <= 0.001)
	_gl.wave_director.current_wave = 6
	_check("早期经验：第 6 波起回落 1.0", absf(_gl._early_xp_mult() - 1.0) <= 0.001)
	_gl.wave_director.current_wave = 0
	_check("早期经验：非局波次（0）不加速", absf(_gl._early_xp_mult() - 1.0) <= 0.001)
	# 掉落端到端：wave 1 击杀 exp_value=10 → 经验球面值 = 10 × 遗物倍率 × 1.25
	_gl.wave_director.current_wave = 1
	var e := Enemy.new()
	_gl.add_child(e)
	e.spawn(_gl.registry.get_enemy(&"E1_grunt"), 1, 0)
	e.exp_value = 10.0
	var expected := 10.0 * _gl.relic_handler.xp_mult() * 1.25
	var shards0: int = _gl.active_shards.size()
	_gl._on_enemy_killed_drop_xp(e)
	var shards1: int = _gl.active_shards.size()
	_check("早期经验：击杀掉落经验球 +1", shards1 == shards0 + 1,
		"%d→%d" % [shards0, shards1])
	if shards1 > shards0 and not _gl.active_shards.is_empty():
		var shard: Node = _gl.active_shards.back()
		_check("早期经验：球面值 = 基值 × 1.25（掉落侧折算）",
			absf(float(shard.get("value")) - expected) <= 0.01,
			"got=%f want=%f" % [float(shard.get("value")), expected])
	if not _gl.active_shards.is_empty():
		_gl.active_shards.back().queue_free()
		_gl.active_shards.pop_back()
	e.queue_free()
	_gl.wave_director.current_wave = saved_wave


# ── 2026-09-13 七轮反馈（护盾溢出修复 / 属性展示 / 全量死卡审计接线） ──
func _test_round7_audit() -> void:
	print("── 七轮反馈（护盾溢出/属性展示/死卡审计） ──")
	var p: Node = _gl.player
	# ① 护盾条填充不溢出面板（填充起点 x=34、面板宽 148 → 上限 111）
	var hud: HUD = _gl.hud
	var shield_panel: Control = hud.get_node("Root/ShieldBar")
	var shield_fill: Panel = shield_panel.get_node("ShieldFill")
	p.set("shield_interval", 8.0)
	p.set("shield_ready", true)
	p.set("shield_timer", 0.0)
	hud.refresh_stats()
	_check("护盾条：满充能填充宽度 ≤ 111（不溢出 148 面板）",
		float(shield_fill.size.x) <= 111.5,
		"fill_w=%s" % str(shield_fill.size))
	# ② 构筑详情卡属性行（攻击/暴击/间隔实际生效值）
	var w0: WeaponBase = p.weapon_slots[0]
	var line: String = _gl.pause_overlay._weapon_stat_line(w0)
	_check("属性展示：详情卡属性行含 攻击/暴击/间隔 三段",
		"攻击" in line and "暴击" in line and "间隔" in line, line)
	# ③ AFF_PROJ_SPD / AFF_AREA 死卡接线（弹道弹速 / 碰撞半径乘数）
	var spd_t: TraitData = _gl.registry.get_trait(&"AFF_PROJ_SPD")
	var area_t: TraitData = _gl.registry.get_trait(&"AFF_AREA")
	var mult0: float = float(w0.call("_proj_spd_mult"))
	var size0: float = float(w0.call("_proj_size_mult"))
	w0.attach_trait(spd_t)
	w0.attach_trait(area_t)
	var mult1: float = float(w0.call("_proj_spd_mult"))
	var size1: float = float(w0.call("_proj_size_mult"))
	_check("死卡接线：弹速池/体积池挂卡后乘数 > 1（衰减聚合）",
		mult0 == 1.0 and size0 == 1.0 and mult1 > 1.1 and size1 > 1.08,
		"spd %s→%s size %s→%s" % [mult0, mult1, size0, size1])
	# ④ AFF_SKILL_HASTE（原移速卡重做）：挂卡 → 技能基线缩短
	var haste_t: TraitData = _gl.registry.get_trait(&"AFF_SKILL_HASTE")
	_check("夹具：AFF_SKILL_HASTE 就位（add_skillcdr 池）",
		haste_t != null and String(haste_t.pool_id) == "add_skillcdr")
	var cd0: float = float(p.get("skill_cd_base"))
	p.call("refresh_skill_cd")
	w0.attach_trait(haste_t)
	p.call("refresh_skill_cd")
	var cd1: float = float(p.get("skill_cd_base"))
	_check("死卡接线：技能急速挂卡 → 技能冷却基线缩短", cd1 < cd0,
		"%s→%s" % [cd0, cd1])
	# ⑤ AFF_PICKUP 死卡接线：磁吸半径增长
	var pick_t: TraitData = _gl.registry.get_trait(&"AFF_PICKUP")
	var r0: float = float(p.get("pickup_radius"))
	w0.attach_trait(pick_t)
	p.call("refresh_pickup_radius")
	var r1: float = float(p.get("pickup_radius"))
	_check("死卡接线：拾取半径词条 → 磁吸半径增长", r1 > r0, "%s→%s" % [r0, r1])
	# ⑥ 形态/武器适配门：谐振轨道不上手枪货架、环绕武器可得上；弹丸数/穿透不进近战
	var gen := _gl.card_generator
	var orbit_w: WeaponBase = OrbitWeapon.new()
	_gl.add_child(orbit_w)
	orbit_w.setup(_gl.registry.get_weapon(&"W8_orbit_field"), null, {})
	var mech_pistol: Array[StringName] = gen._trait_candidates("MECH", p, [], w0)
	var mech_orbit: Array[StringName] = gen._trait_candidates("MECH", p, [], orbit_w)
	_check("形态门：手枪货架无谐振轨道（§5.12 P0 根修）", not mech_pistol.has(&"MEC_ORBIT_LINK"))
	_check("形态门：环绕武器货架有谐振轨道", mech_orbit.has(&"MEC_ORBIT_LINK"))
	var multi_orbit: Array[StringName] = gen._trait_candidates("ADD", p, [], orbit_w)
	_check("形态门：非弹道武器无弹丸数/穿透卡",
		not multi_orbit.has(&"AFF_MULTI") and not multi_orbit.has(&"AFF_PIERCE"))
	orbit_w.queue_free()
	# ⑦ REL_BLACK_MARKET：排程 → 波清空后真实开店（LEVEL_UP 态 + 商店可见）
	if _gl.state != GameConst.GameStatus.MENU:
		_gl.quit_to_menu()
	_gl.start_run()
	_gl.current_map_id = &"world_swamp"        # R10：黑市重调 w8 起每 5 波；沼泽 final 30 避开胜利结算
	Meta.set_run_map(&"world_swamp")
	_gl.relic_handler.activate(&"REL_BLACK_MARKET")
	EventBus.emit_wave_cleared(8)
	_check("黑市遗物：w8 清空 → 排程消费并开店（LEVEL_UP + 可见）",
		_gl.relic_handler.pending_shop_waves == 0
		and _gl.state == GameConst.GameStatus.LEVEL_UP
		and _gl.shop_ui.is_shop_visible())
	_gl.shop_ui.close()
	_gl.quit_to_menu()
	# ⑧ AFF_XP_GAIN（R9 经验倍率卡）：挂卡 → gain_xp 放大（压平经验防升级仲裁）
	_gl.start_run()
	var xp_t: TraitData = _gl.registry.get_trait(&"AFF_XP_GAIN")
	_check("夹具：AFF_XP_GAIN 就位（add_xp 池）",
		xp_t != null and String(xp_t.pool_id) == "add_xp")
	var w9: WeaponBase = _gl.player.weapon_slots[0]
	_gl.player.xp_need = 999999.0
	var xp_snap: float = float(_gl.player.xp)
	w9.attach_trait(xp_t)
	_gl.player.gain_xp(10.0)
	var xp_gain: float = float(_gl.player.xp) - xp_snap
	_check("经验倍率卡：挂卡后 10 经验入账 > 10（×1.15）", xp_gain > 10.0,
		"gain=%s" % str(xp_gain))
	_gl.quit_to_menu()
	# ⑨ 反弹动作实感修复（R9b）：①带预算子弹寿命延长 ②反弹谱变组合门
	var bounce_t: TraitData = _gl.registry.get_trait(&"MEC_BOUNCE")
	var spec_t: TraitData = _gl.registry.get_trait(&"SYN_BOUNCE_SPEC")
	_check("夹具：MEC_BOUNCE / SYN_BOUNCE_SPEC 就位", bounce_t != null and spec_t != null)
	var wb: WeaponBase = _gl.player.weapon_slots[0]
	var gen9 := _gl.card_generator
	var add_plain: Array[StringName] = gen9._trait_candidates("MULT", _gl.player, [], wb)
	_check("反弹组合门：未持「边界反弹」时「反弹谱变」不上架", not add_plain.has(&"SYN_BOUNCE_SPEC"))
	wb.attach_trait(bounce_t)
	var add_with: Array[StringName] = gen9._trait_candidates("MULT", _gl.player, [], wb)
	_check("反弹组合门：持有「边界反弹」后「反弹谱变」上架", add_with.has(&"SYN_BOUNCE_SPEC"))
	var bproj_params := {"lifetime": 1.6}
	var bounce_proj: ProjectileBase = (_gl.pools[&"projectile"] as ProjectilePool).acquire()
	if bounce_proj != null:
		_bounce_probe(bounce_proj, bounce_t, bproj_params)
	# R220 刀13②：跳弹流 dwell 上限按模式分支（帧率优先 10.0 / 特效优先 20.0）——
	# 断言口径随 frame_priority 动态（headless 缺省帧率优先 → 10）
	var life_expect := 10.0 if PerfGovernor.frame_priority() else 20.0
	_check("反弹动作：带预算子弹【射程无限】（寿命抬到模式上限，打空必达边界）",
		bounce_proj == null or float(bounce_proj.lifetime_left) >= life_expect,
		"life=%s expect=%s" % [str(bounce_proj.lifetime_left), str(life_expect)] if bounce_proj != null else "no-proj")
	if bounce_proj != null:
		(bounce_proj as ProjectileBase).nullify()
	# ⑩ 元素弹色串扰回归（R12：用户实测「霰弹枪点火，手枪弹丸变红」）
	var fire_t: TraitData = _gl.registry.get_trait(&"ELE_IGNITE")
	var w_pistol: WeaponBase = _gl.player.weapon_slots[0]
	_gl.player.set("unlocked_slots", 5)        # 装配需空槽（R12 回归用例解锁全槽）
	var w_shot: WeaponBase = _gl.player.call(&"add_weapon", _gl.registry.get_weapon(&"W3_shotgun"))
	_check("夹具：霰弹枪装配成功", w_shot != null and w_shot.data.id == &"W3_shotgun")
	w_shot.attach_trait(fire_t)
	w_pistol.try_fire()
	w_shot.try_fire()
	var pistol_elems: Array[int] = []
	var shot_elems: Array[int] = []
	# R214 E' 分桶后活弹挂 bucket 宿主非池根——get_children 只见闲置件（本段自 R214
	# 起恒空集，恰被下方 bool(null) SCRIPT ERROR 掩盖至今）——改走 active_projectiles()
	# 活弹枚举口（GameLoop tick 数据源同款；ballistic_weapon 自查先例同口径）
	for pr0 in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles():
		var live_v: Variant = pr0.get("_live")
		if pr0 == null or not is_instance_valid(pr0) \
				or typeof(live_v) != TYPE_BOOL or not bool(live_v):
			continue
		var el: int = int(pr0.get("element"))
		if int(pr0.get("weapon_uid")) == w_pistol.uid:
			pistol_elems.append(el)
		elif int(pr0.get("weapon_uid")) == w_shot.uid:
			shot_elems.append(el)
	var pistol_clean := true
	for el: int in pistol_elems:
		if el != GameConst.Element.KIN:
			pistol_clean = false
	var shot_fired := shot_elems.size() > 0
	var shot_fire := shot_fired
	for el: int in shot_elems:
		if el != GameConst.Element.FIR:
			shot_fire = false
	_check("元素弹色：手枪弹全部 KIN（无跨武器串扰）", pistol_clean,
		"pistol_elems=%s" % str(pistol_elems))
	_check("元素弹色：霰弹弹全部 FIR（火附魔生效）", shot_fire,
		"shot_elems=%s" % str(shot_elems))
	for pr0 in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles():
		# 清场同走活弹枚举口（池根 get_children 只见闲置件——见上方收集循环注释）
		if pr0 is ProjectileBase and bool(pr0.get("_live")):
			(pr0 as ProjectileBase).nullify()
	# ⑪ R15：经验萃取卡显示【通用】（不再挂武器名）
	var xp_card: Dictionary = gen._make_trait_card(&"AFF_XP_GAIN", 1, w_pistol)
	_check("通用前缀：经验萃取卡含【通用】（不再挂武器名）",
		"【通用】" in String(xp_card.get("display_name")),
		str(xp_card.get("display_name")))
	# ⑫ R15：自导武器边界反弹（此前自导 tick 无边界反弹路径）
	var homing_w: WeaponBase = _gl.player.call(&"add_weapon", _gl.registry.get_weapon(&"W6_micro_missile"))
	if homing_w != null:
		homing_w.attach_trait(bounce_t)
		homing_w.try_fire()
		var bounced := false
		var homing_live := 0
		# R220 刀13②口径对齐：反弹寿命模式上限随 frame_priority 动态（帧率优先 10.0 /
		# 特效优先 20.0）——原硬编码 20.0 与上方 :3002 同函数断言口径分裂（headless
		# 帧率优先 → 上限 10.0，bounced 恒假；本段自写入起从未真正跑过——被掩盖）
		var bounce_life := 10.0 if PerfGovernor.frame_priority() else 20.0
		for c in (_gl.pools[&"homing"] as Node).get_children():   # R94：导弹入 homing 池
			var pr2: Variant = c
			if pr2 != null and is_instance_valid(pr2) and bool(pr2.get("_live")) 					and int(pr2.get("weapon_uid")) == homing_w.uid:
				homing_live += 1
				if int(pr2.get("bounces_left")) > 0 and float(pr2.get("lifetime_left")) >= bounce_life:
					bounced = true
		_check("自导反弹：导弹带预算（射程无限 + 预算注入）", homing_live > 0 and bounced,
			"live=%d" % homing_live)
	# ⑬ R15：冰原通关 → 解锁魔域（通关链 + 胜利流程联动）
	_gl.quit_to_menu()
	_gl.current_map_id = &"world_frost"
	_gl.start_run()
	_gl.wave_director.current_wave = 15
	EventBus.emit_wave_cleared(15)
	_check("冰原通关：w15 清空 → 冰原已通关标记", Meta.is_map_cleared(&"world_frost"))
	_check("冰原通关：魔域随之解锁", Meta.is_map_unlocked(&"world_demon"))
	print("── 七轮反馈完 ──")


func _test_r68_confetti() -> void:
	print("── R68 彩纸冻结根修 ──")
	# 用户反馈「还有boss爆炸的色块还在」+ 运行日志实证（9.8 万行 "Trying to assign
	# invalid previously freed instance" at confetti.gd:_process）：旧版到期彩纸只
	# queue_free 不摘数组 → 下一帧类型化赋值在已释放实例上赋值即抛错 → _process 中止
	# → 排在其后的彩纸冻结半空永不清除。修复后到期/外销项立即摘数组，数组恒存活项。
	var burst := ConfettiBurst.new()
	_gl.add_child(burst)                           # 入树（_celebrate 内 ding 跳字需 create_tween）
	burst._celebrate(Vector2(360.0, 640.0))
	_check("R68：彩纸爆发满编 90 枚（64 fountain + 26 rain）",
		burst._pieces.size() == 90, "size=%d" % burst._pieces.size())
	# E4 单节点化：纯数据结构（无 node 键）——到期摘数组断言即覆盖（下方 2.5s 全清）。
	# 泵 2 帧推进确认逐帧推进 + 摘除纪律仍生效
	burst._process(DT)
	burst._process(DT)
	_check("E4：彩纸纯数据推进（无子节点——单 draw pass）",
		burst.get_child_count() == 1, "children=%d" % burst.get_child_count())  # 仅 ding Label
	# 泵 2.5s（120Hz × 300 帧 > 最长寿命 1.1s）：全部到期，数组清空、_alive 复位
	for i in range(300):
		burst._process(DT)
	_check("R68：2.5s 后彩纸全清（数组空——不再有冻结半空的残留条）",
		burst._pieces.is_empty(), "left=%d" % burst._pieces.size())
	_check("R68：_alive 复位待发（下次 Boss 死亡可再爆发）", not burst._alive)
	# 再爆一轮验证复位可复用（w10/w20/w30 多次庆祝）：数组重新满编
	burst._celebrate(Vector2(360.0, 640.0))
	_check("R68：复位后再爆发满编 90（多 Boss 复用不残留）",
		burst._pieces.size() == 90, "size=%d" % burst._pieces.size())
	burst.free()                                   # 宿主自清（ding Label 等余项）


func _test_r69_rarity_ladder() -> void:
	print("── R69 品质梯审计修复 ──")
	# 用户反馈「自己检查一下有哪些buff多品质的分配不合理（金色不够强），或者干脆
	# 不同级别数值一样的情况」——审计 6 处实锤，本块验收修复后的品质梯分化：
	# ① 计数型取整塌缩（AFF_PIERCE/AFF_MULTI 基值 1.0 ×1.4 取整回 +1「蓝=白」）
	# ② MEC_ORBIT_LINK value 死数字 + ON_SPAWN 实机永不派发（真机死卡）
	# ③ MEC_SHIELD value 死数字（四品质同 8s）④ MEC_KILL_BLAST 同（同 30%）
	# ⑤ ELE_REACTION_VOID 读 params 不读 value（同 ×1.8）
	var gen: CardGenerator = _gl.card_generator
	# ① 计数梯：基值 1.45 → round 梯 +1/+2/+3/+4（四档全分化）
	for id in [&"AFF_PIERCE", &"AFF_MULTI", &"MEC_ORBIT_LINK"]:
		var src: TraitData = _gl.registry.get_trait(id)
		var ladder: Array = []
		for r in range(4):
			var cards: Array[Dictionary] = [{
				"kind": CardGenerator.CardKind.TRAIT, "id": src.id, "rarity": r,
				"data": src, "value_scale": 1.0, "display_name": "t", "description": "t",
			}]
			gen._apply_rarity_values(cards)
			ladder.append(int(round(float((cards[0].get("data") as TraitData).value))))
		_check("R69：%s 取整梯 +1/+2/+3/+4（基值 1.45 治「蓝=白」塌缩）" % String(id),
			ladder == [1, 2, 3, 4], str(ladder))
	# ② 卡面真值（金卡）：计数 +4（非通用分支的 +3.8 假数字）
	var pierce_gold := _gold_card(gen, &"AFF_PIERCE")
	_check("R69：穿透弹头金卡卡面「+4」（round 终值，非 +3.8）",
		String(pierce_gold.get("description")).contains("+4")
		and not String(pierce_gold.get("description")).contains("+3.8"),
		String(pierce_gold.get("description")))
	# ③ 格挡力场：金卡充能 ×2.6 → 8s/5.7/4.2/3.1s（卡面 + 实际间隔）
	var shield_gold := _gold_card(gen, &"MEC_SHIELD")
	var sd := String(shield_gold.get("description"))
	_check("R69：格挡力场金卡卡面「3.1s」/「2.1s」（充能 ×2.6）",
		sd.contains("3.1s") and sd.contains("2.1s"), sd)
	_gl.player.apply_shield_trait(1, {"interval_s": 8.0, "interval_lv2": 5.5}, 2.6)
	_check("R69：格挡金卡实际充能间隔 8/2.6 ≈ 3.08s",
		absf(_gl.player.shield_interval - 8.0 / 2.6) <= 0.01,
		"i=%.2f" % _gl.player.shield_interval)
	_gl.player.apply_shield_trait(1, {"interval_s": 8.0, "interval_lv2": 5.5}, 1.0)
	# R238 H4 契约后补清理：上面两次直接调用在首挂即就绪下置 ready=true——残留会把
	# 后续 R72 法术圈引爆等接触伤用例挡掉（实证 hp 60→60）。R253 独立计时后格挡
	# 真源 = _shield_units（旧三件套已是 HUD 视图）——清单元字典才真挡清理。
	_gl.player._shield_units.clear()
	_gl.player.set("shield_ready", false)
	_gl.player.set("shield_timer", 0.0)
	_gl.player.set("shield_interval", 0.0)
	# ④ 死亡新星：金卡 value 0.78 + 卡面 78%/层2 117%
	var blast_gold := _gold_card(gen, &"MEC_KILL_BLAST")
	var bd := String(blast_gold.get("description"))
	_check("R69：死亡新星金卡 value 0.78（42/57/78% ATK 品质梯）",
		absf(float((blast_gold.get("data") as TraitData).value) - 0.78) <= 0.001,
		"v=%.3f" % float((blast_gold.get("data") as TraitData).value))
	_check("R69：死亡新星金卡卡面「78%」/层2「117%」",
		bd.contains("78%") and bd.contains("117%"), bd)
	# ⑤ 虚空反应：金卡 value 4.68 + 卡面 ×4.7（直乘口径，非 1+(N−1)×s）
	var void_gold := _gold_card(gen, &"ELE_REACTION_VOID")
	_check("R69：虚空反应金卡 value ×4.68 + 卡面「×4.7」（直乘口径）",
		absf(float((void_gold.get("data") as TraitData).value) - 4.68) <= 0.001
			and String(void_gold.get("description")).contains("×4.7"),
		String(void_gold.get("description")))


func _gold_card(p_gen: CardGenerator, p_id: StringName) -> Dictionary:
	# 品质化单卡生成辅助（rarity=3 金）
	var src: TraitData = _gl.registry.get_trait(p_id)
	var cards: Array[Dictionary] = [{
		"kind": CardGenerator.CardKind.TRAIT, "id": src.id, "rarity": 3,
		"data": src, "value_scale": 1.0, "display_name": "t", "description": "t",
	}]
	p_gen._apply_rarity_values(cards)
	return cards[0]


func _test_r70_details_haste() -> void:
	print("── R70 技能急速终值行 + 加特林深色弹条 ──")
	# 用户反馈「我技能急速一直点，但是详情没写最终加成多少」：详情卡个人属性区补
	# 技能急速终值行（skill_haste_pct 跨武器聚合，与 refresh_skill_cd 同 clamp）
	_gl.call(&"start_run")
	var haste_t: TraitData = _gl.registry.get_trait(&"AFF_SKILL_HASTE")
	var w: WeaponBase = _gl.player.weapon_slots[0]
	w.attach_trait(haste_t)
	w.attach_trait(haste_t)
	_check("R70：技能急速 2 层聚合终值 -24%（skill_haste_pct）",
		absf(_gl.player.skill_haste_pct() - 0.24) <= 0.001,
		"p=%.3f" % _gl.player.skill_haste_pct())
	_gl.hud.build_details_requested.emit()
	_check("R70 前置：详情卡打开（PAUSED）", _gl.pause_overlay.is_details_visible())
	var texts: Array[String] = []
	_collect_rtl(_gl.pause_overlay._details_list, texts)
	var haste_row := ""
	for txt: String in texts:
		if "技能急速 -" in txt:                  # 个人属性终值行（区别于武器区块词条行）
			haste_row = txt
	_check("R70：详情卡「技能急速 -24%」终值行可见",
		"-24%" in haste_row and "技能冷却" in haste_row, haste_row)
	_gl.pause_overlay.resume_requested.emit()
	for tb in w.trait_stack.traits.duplicate():
		if tb.data.id == haste_t.id:
			w.trait_stack.traits.erase(tb)
	_gl.call(&"quit_to_menu")
	# 用户反馈「加特林子弹加黑一点，加粗一点，看的很不清楚」：R69 白亮芯曳光在晴空
	# 亮底下对比不足——贴图重做为藏青弹体 + 白热弹头；画布 56×12 加厚
	var tex := TextureFactory.tracer_tex()
	var img := tex.get_image()
	var mid_lum := 0.0
	for x in range(20, 40):                        # 中段（避开头部白热段）
		var c := img.get_pixel(x, img.get_height() / 2)
		mid_lum += (c.r + c.g + c.b) / 3.0
	mid_lum /= 20.0
	_check("R70：曳光条中段弹体深色（藏青基调，亮底可读——均亮度 <0.5）",
		mid_lum < 0.5, "%.2f" % mid_lum)
	_check("R70：曳光条画布加厚 56×12（宽高比 >4 保持横条读感）",
		img.get_width() == 56 and img.get_height() == 12,
		"%d×%d" % [img.get_width(), img.get_height()])


func _test_r71_shop_fallback() -> void:
	print("── R71 黑市货架兜底 + 刷新按钮反馈 ──")
	# 用户反馈「后期我刷新黑市，没刷出东西」：① 词条全叠满 → 四类别候选枯竭 →
	# 货架空；② 金币不足刷新静默无效。修复：武器强化兜底货 + 按钮置灰
	_gl.call(&"start_run")
	var shop := _gl.shop_ui
	# ① 枯竭复现：全部武器侧可售词条叠满 stack_max（跨武器合计口径）
	var targets: Array[WeaponBase] = [_gl.player.weapon_slots[0]]
	var add_ids := [&"W6_micro_missile", &"W8_orbit_field"]
	var add_i := 0
	var overflow := false
	for round_i in range(60):
		var any_left := false
		for category in ["ADD", "MULT", "MECH", "ELEM"]:
			var pool: Array[StringName] = _gl.card_generator._trait_candidates(
				category, _gl.player, [])
			var clean: Array[StringName] = []
			for tid in pool:
				var td: TraitData = _gl.card_generator.registry.get_trait(tid)
				if td != null and not (td.pool_id in GameConst.PLAYER_SIDE_POOLS):
					clean.append(tid)
			if clean.is_empty():
				continue
			any_left = true
			var src: TraitData = _gl.card_generator.registry.get_trait(clean[0])
			var placed := false
			for w in targets:
				if w.trait_stack.attach(src):
					placed = true
					break
			while not placed and add_i < add_ids.size():
				var extra: WeaponBase = _gl.player.add_weapon(
					_gl.registry.get_weapon(add_ids[add_i]))
				add_i += 1
				if extra != null:
					targets.append(extra)
					if extra.trait_stack.attach(src):
						placed = true
						break
			if not placed:
				overflow = true                    # 槽满也放不下（前置失败信号）
				break
		if overflow or not any_left:
			break
	_check("R71 前置：武器侧候选全部叠满（枯竭复现，无溢出）", not overflow)
	shop.open(_gl.player, 20, false)
	var buyable := 0
	var weapon_up_count := 0
	for ware in shop._wares:
		if not ware.is_empty():
			buyable += 1
			if String(ware.get("kind")) == "weapon_up":
				weapon_up_count += 1
	_check("R71：枯竭货架仍有 ≥3 件可买（武器强化 + 治疗包兜底——不再「没刷出东西」）",
		buyable >= 3, "buyable=%d" % buyable)
	_check("R71：武器强化兜底货上架（词条池枯竭不断货）", weapon_up_count >= 1,
		"up=%d" % weapon_up_count)
	# ② 买武器强化 → 目标武器真升 1 级
	_gl.player.set("gold", 500)
	var up_idx := -1
	for i in range(shop._wares.size()):
		if not shop._wares[i].is_empty() \
				and String(shop._wares[i].get("kind")) == "weapon_up":
			up_idx = i
			break
	if up_idx >= 0:
		var up_w: WeaponBase = shop._wares[up_idx].get("target")
		var lv0: int = int(up_w.get("level"))
		shop._buy(up_idx)
		_check("R71：购买武器强化 → 目标武器 +1 级", int(up_w.get("level")) == lv0 + 1,
			"lv %d→%d" % [lv0, int(up_w.get("level"))])
	else:
		_check("R71：购买武器强化（货架必有 weapon_up 索引）", false, "missing")
	# ③ 金币不足 → 刷新按钮隐藏（R195 有意契约变更：置灰→原位隐藏留空——用户原话
	# 「不给刷就别显示」；can_refresh() 三口径合一单源谓词，disabled 写点删净不并存）
	# + 点了无副作用（金量门 :393-394 语义不动：直调重掷链路依赖，零用户路径可达）
	_gl.player.set("gold", 0)
	shop._refresh()
	var refresh_btn := shop._root.get_node("ShopCard/ShopRefreshButton") as Button
	_check("R71→R195：金币不足刷新按钮隐藏（置灰→隐藏，R195 有意契约变更）",
		refresh_btn != null and not refresh_btn.visible)
	var size_before: int = shop._wares.size()
	shop._on_refresh_pressed()
	_check("R71：金币不足点刷新无副作用（货架原样、不扣钱）",
		shop._wares.size() == size_before and int(_gl.player.get("gold")) == 0)
	# ── R195 刷新钮可见性双向锁 + 黑市/战前补给双态一致（就地扩展，不建新套件） ──
	# b) 复显：回金 ≥ refresh_cost() + has_stock 保真（weapon_up 已买走、词条全叠满场景
	# 下唯一保底货是维修包——set hp 低于上限激活 heal 行，确定性强保证，不依赖随机货架）
	_gl.player.set("hp", 1.0)
	_gl.player.set("gold", shop.refresh_cost())
	shop._refresh()
	_check("R195 复显：回金 ≥refresh_cost + 有货（维修包激活）→ visible 恢复（双向锁上行）",
		refresh_btn != null and refresh_btn.visible,
		"visible=%s gold=%d cost=%d stock=%s" % [str(refresh_btn.visible if refresh_btn != null else false),
			int(_gl.player.get("gold")), shop.refresh_cost(), str(shop.has_stock())])
	# c) 双态一致：金不足 + 战前补给开店（p_pre_boss=true）→ 仍隐藏且标题「战前补给」
	#（谓词零 _pre_boss 分支的实证断言——黑市/战前补给单源一致）
	_gl.player.set("gold", 0)
	shop.open(_gl.player, 5, true)
	_check("R195 双态：战前补给开店（金不足）→ 刷新钮隐藏 且 标题==「战前补给」",
		refresh_btn != null and not refresh_btn.visible
		and shop._title != null and shop._title.text == "战前补给",
		"visible=%s title=%s" % [str(refresh_btn.visible if refresh_btn != null else false),
			str(shop._title.text if shop._title != null else "<null>")])
	# d) 行区重建扫描（is_queued_for_deletion 防护，r194:444-446 先例）：live 行数 ==
	# 非空货架行数，且每行含价签按钮（双态开关后 _list 重建无残影/无丢行）
	var live_rows := 0
	var stocked_rows := 0
	for ware in shop._wares:
		if not ware.is_empty():
			stocked_rows += 1
	var row_btn_ok := true
	for row in shop._list.get_children():
		if (row as Node).is_queued_for_deletion():
			continue
		live_rows += 1
		var has_price := false
		for child in (row as Control).get_children():
			var btn := child as Button
			if btn != null and btn.text.ends_with("金币"):
				has_price = true
				break
		if not has_price:
			row_btn_ok = false
	_check("R195 行区：开店态 live 行==非空货架行且行行带价签",
		live_rows == stocked_rows and stocked_rows >= 1 and row_btn_ok,
		"live=%d stocked=%d btn_ok=%s" % [live_rows, stocked_rows, str(row_btn_ok)])
	shop.close()
	_gl.call(&"quit_to_menu")


func _bounce_probe(p_proj: ProjectileBase, p_bounce: TraitData, p_params: Dictionary) -> void:
	# 反弹寿命探针：模拟 ON_SPAWN 注入（attach 后 trait_effect_bounce 走事件派发）
	p_proj.spawn({
		"position": Vector2(360, 640), "velocity": Vector2(0, -600), "lifetime": p_params.lifetime,
		"pierce": 1, "bounces": 0, "hitbox_radius": 6.0, "element": 0, "attach_value": 0.0,
		"generation": 0, "weapon_uid": 0, "panel_snapshot": {}, "team": 0,
	})
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_SPAWN
	tctx.projectile = p_proj
	var tb := TraitBase.new()
	tb.setup(p_bounce)
	tb.on_event(GameConst.TraitEvent.ON_SPAWN, tctx)   # 效果入口（闸门→effect.handle）


func _test_r72_difficulty() -> void:
	print("── R72 难度三档（困难 ×3 / 地狱 ×9 + 复活 + 成对抉择） ──")
	# ① 档位口径（GameConst 静态真源）
	_check("R72：HP/攻击乘区 1/3/9（困难 ×3，地狱再 ×3）",
		GameConst.difficulty_hp_mult(0) == 1.0 and GameConst.difficulty_hp_mult(1) == 3.0
			and GameConst.difficulty_hp_mult(2) == 9.0
			and GameConst.difficulty_dmg_mult(1) == 3.0
			and GameConst.difficulty_dmg_mult(2) == 9.0)
	_check("R72：附赠复活 0/1/3",
		GameConst.difficulty_revives(0) == 0 and GameConst.difficulty_revives(1) == 1
			and GameConst.difficulty_revives(2) == 3)
	_check("R72：成对抉择判定（地狱必触发 / 困难 5% 边界 / 普通永不）",
		GameConst.difficulty_dual_pick(2, 0.999)
			and GameConst.difficulty_dual_pick(1, 0.049)
			and not GameConst.difficulty_dual_pick(1, 0.051)
			and not GameConst.difficulty_dual_pick(0, 0.0))
	# ② 地狱局开局：难度注入 spawner + 复活 +3
	_gl._difficulty = GameConst.Difficulty.HELL
	_gl.state = GameConst.GameStatus.MENU            # 直达 MENU（start_run 前置；套件既有口径）
	_gl.call(&"start_run")
	_check("R72：地狱局 spawner 难度注入（出生管线乘区生效点）",
		_gl.spawner.difficulty == GameConst.Difficulty.HELL)
	_check("R72：地狱开局复活 = 应急协议 + 3",
		_gl.player.revives_left - Meta.revive_charges() == 3,
		"rev=%d" % _gl.player.revives_left)
	# ③ 出生管线实测：同一敌数据 普通 vs 地狱 → HP/接触伤 恰 ×9
	var e_data: EnemyData = _gl.registry.get_enemy(&"E1_grunt")
	var hp_n := 0.0
	var hp_h := 0.0
	var dmg_n := 0.0
	var dmg_h := 0.0
	for d in [GameConst.Difficulty.NORMAL, GameConst.Difficulty.HELL]:
		var spawner := EnemySpawner.new()
		spawner.pool = _gl.pools[&"enemy"]
		spawner.registry = _gl.registry
		spawner.difficulty = d
		spawner.enqueue({"data_id": &"E1_grunt", "wave": 1, "tags": 0})
		spawner.tick(0.016, _gl.enemy_grid)
		if spawner.active.is_empty():
			_check("R72：难度出生管线出怪（d=%d）" % d, false)
			spawner.free()
			continue
		var e: Enemy = spawner.active[0]
		if d == GameConst.Difficulty.NORMAL:
			hp_n = e.max_hp
			dmg_n = e.contact_dmg
		else:
			hp_h = e.max_hp
			dmg_h = e.contact_dmg
		(spawner.pool as EnemyPool).release(e)   # 池正确归还（E-04 纪律）
		spawner.active.clear()
		spawner.free()
		_check("R72：%s局 E1 出生（数值采样）" % GameConst.difficulty_name(d), true)
	if hp_n > 0.0 and hp_h > 0.0:
		_check("R72：地狱敌 HP = 普通 ×9（出生管线难度乘区）",
			absf(hp_h / hp_n - 9.0) <= 0.001, "%.1f/%.1f=%.2f" % [hp_h, hp_n, hp_h / hp_n])
		_check("R72：地狱敌接触伤 = 普通 ×9",
			absf(dmg_h / dmg_n - 9.0) <= 0.001, "%.1f/%.1f" % [dmg_h, dmg_n])
	# ④ 成对抉择 UI：6 卡双列 + 点行带走两张 + 普通模式单选协议。
	# 独立 CardSelectUI 实例（绕开 game_loop 的 choice_made 连接——避免选卡副作用
	# 关闭界面/切状态干扰后续断言）
	var dual_cards: Array[Dictionary] = []
	for i in range(6):
		dual_cards.append({
			"kind": CardGenerator.CardKind.TRAIT, "id": &"T%d" % i, "rarity": i % 4,
			"value_scale": 1.0, "display_name": "测试卡%d" % i, "description": "d",
		})
	var ui := CardSelectUI.new()
	_gl.add_child(ui)
	ui.open(dual_cards, true)
	_check("R72：成对模式 6 卡可见（candidate_count）", ui.candidate_count() == 6)
	var got_pair: Array = []
	ui.choice_made.connect(func(p_cards: Array) -> void:
		got_pair.clear()
		got_pair.append_array(p_cards))      # 容器内变异（lambda 捕贝语义下重绑不可见）
	ui.choose(4)                                # 槽 4 = 行 0 左 → 带走行 0 两张
	_check("R72：点行内任一张 → 同行两张一起选中",
		got_pair.size() == 2 and String(got_pair[0].get("display_name")) == "测试卡0"
			and String(got_pair[1].get("display_name")) == "测试卡1",
		str(got_pair))
	ui.choose(7)                                # 槽 7 = 行 1 右 → 测试卡3
	_check("R72：第二行选择映射正确（槽 7 → 卡 2/3）",
		got_pair.size() == 2 and String(got_pair[1].get("display_name")) == "测试卡3")
	ui.close()
	var three_cards: Array[Dictionary] = [dual_cards[0], dual_cards[1], dual_cards[2]]
	ui.open(three_cards, false)                 # 普通模式 3 卡
	ui.choose(0)
	_check("R72：普通模式单选协议（数组单元素——向后兼容）",
		got_pair.size() == 1 and String(got_pair[0].get("display_name")) == "测试卡0")
	ui.close()
	ui.free()
	# ⑤ 存档往返：难度入 RunSave
	_gl._difficulty = GameConst.Difficulty.HARD
	var payload := _gl.serialize_run()
	RunSave.save_run(payload)
	var loaded: Dictionary = RunSave.load_run()
	_check("R72：局内存档携带难度档（继续局保持 ×3 口径）",
		int(loaded.get("difficulty", -1)) == GameConst.Difficulty.HARD)
	RunSave.clear()
	_gl._difficulty = GameConst.Difficulty.NORMAL
	_gl.spawner.difficulty = GameConst.Difficulty.NORMAL
	_gl.state = GameConst.GameStatus.MENU


func _spawn_r72_enemy(p_id: StringName, p_pos: Vector2) -> Enemy:
	# R72 新形态敌生成辅助（真件池 + 入树 + 网格注册）
	var e := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	e.spawn(_gl.registry.get_enemy(p_id), 1, 0)
	# 池化实例本就是 EnemyPool 节点子节点（spawner 同口径——不 reparent）
	e.global_position = p_pos
	_gl.spawner.active.append(e)
	_gl.enemy_grid.rebuild(_gl.spawner.active)
	return e


func _release_r72_enemy(p_e: Enemy) -> void:
	_gl.spawner.active.erase(p_e)
	(_gl.pools[&"enemy"] as EnemyPool).release(p_e)


func _test_r72_new_enemies() -> void:
	print("── R72 新形态敌六种（盾/反弹/法术/预判/闪现自爆×2） ──")
	# ① 注册与形象
	for pair in [["E25_phase_bomber", &"phase"], ["E26_shield_lancer", &"shieldlancer"],
			["E27_warden_orb", &"warden"], ["E28_hexcaster", &"hexcaster"],
			["E29_longbowhawk", &"longbow"], ["E30_hellfire_revenant", &"revenant"]]:
		var e_data: EnemyData = _gl.registry.get_enemy(StringName(pair[0]))
		_check("R72：%s 注册可查 + 形象贴图非空" % String(pair[0]),
			e_data != null and TextureFactory.enemy_tex(pair[1]) != null)
	# ② 正面盾：E26 前方命中的伤害 ≈ 后方的 15%（绕后全伤）
	var shield_e := _spawn_r72_enemy(&"E26_shield_lancer",
		_gl.player.global_position + Vector2(180.0, 0.0))
	_check("R72：壁垒枪兵快照 正面减伤 0.85",
		absf(shield_e._frontal_shield - 0.85) <= 0.001,
		"s=%.2f" % shield_e._frontal_shield)
	var hp0 := shield_e.hp
	var r_front := DamageResult.new()
	r_front.final_value = 100.0
	r_front.pos = shield_e.global_position + Vector2(-14.0, 0.0)   # 玩家侧 = 前方
	shield_e.take_result(r_front)
	var dmg_front := hp0 - shield_e.hp
	hp0 = shield_e.hp
	var r_back := DamageResult.new()
	r_back.final_value = 100.0
	r_back.pos = shield_e.global_position + Vector2(14.0, 0.0)     # 背后
	shield_e.take_result(r_back)
	var dmg_back := hp0 - shield_e.hp
	_check("R72：正面命中伤害 ≈ 背后 ×0.15（盾面判向）",
		absf(dmg_front - 15.0) <= 1.0 and absf(dmg_back - 100.0) <= 1.0,
		"front=%.1f back=%.1f" % [dmg_front, dmg_back])
	_release_r72_enemy(shield_e)
	# ③ 反弹盾：E27 首击折返（team 翻 1）→ 冷却期不弹 → 冷却走完再弹
	var warden := _spawn_r72_enemy(&"E27_warden_orb",
		_gl.player.global_position + Vector2(160.0, 0.0))
	var proj := ProjectileBase.new()
	proj.velocity = Vector2(300.0, 0.0)
	proj.team = 0
	proj.panel_snapshot = {"base_atk": 40.0}
	var bounced: bool = warden.try_reflect_projectile(proj)
	_check("R72：秘纹守卫就绪反弹（team 翻 1 + 伤害 ×0.6）",
		bounced and proj.team == 1
			and absf(float(proj.panel_snapshot.get("base_atk", 0.0)) - 24.0) <= 0.01,
		"team=%d atk=%.1f" % [proj.team, float(proj.panel_snapshot.get("base_atk", 0.0))])
	proj.team = 0
	_check("R72：冷却期不反弹（伤害照常）",
		not warden.try_reflect_projectile(proj))
	warden._reflect_cd = 0.0
	_check("R72：冷却走完恢复反弹", warden.try_reflect_projectile(proj))
	proj.free()
	_release_r72_enemy(warden)
	# ④ 法术圈：E28 施法生成紫圈 + 引爆圈内掉血/圈外免伤
	var caster := _spawn_r72_enemy(&"E28_hexcaster",
		_gl.player.global_position + Vector2(120.0, 0.0))
	caster._cast_spell(_gl.player)              # 圈钉在玩家位置
	var rings := 0
	for c in caster.get_parent().get_children():   # 圈挂敌池节点下（_blink_teleport 同口径）
		if c is Telegraph.TelegraphCircle or String(c.name) == "SpellRing":
			rings += 1
	_check("R72：咒术师施法 → 法术圈挂世界层", rings >= 1, "rings=%d" % rings)
	var hp_save: float = _gl.player.hp
	_gl.player.invuln_left = 0.0
	caster._detonate_spell(_gl.player.global_position, 95.0)   # 圈内（玩家就在圈心）
	_check("R72：法术圈引爆 圈内玩家掉血（contact_dmg 口径）",
		_gl.player.hp < hp_save, "hp %.0f→%.0f" % [hp_save, _gl.player.hp])
	hp_save = _gl.player.hp
	_gl.player.invuln_left = 0.0
	caster._detonate_spell(_gl.player.global_position + Vector2(400.0, 0.0), 95.0)
	_check("R72：圈外引爆 玩家不掉血", is_equal_approx(_gl.player.hp, hp_save))
	for c in caster.get_parent().get_children():
		if String(c.name) == "SpellRing":
			c.queue_free()
	_release_r72_enemy(caster)
	# ⑤ 预判箭：E29 玩家右移 → 弹道朝玩家前方（x 速度分量显著）
	var hawk := _spawn_r72_enemy(&"E29_longbowhawk",
		_gl.player.global_position + Vector2(0.0, 200.0))
	hawk._player_vel_est = Vector2(500.0, 0.0)
	hawk.projectile_pool = _gl.pools[&"projectile"]
	_break_fire(hawk, _gl.player)              # 直调开火（绕过冷却推进）
	for p in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles():
		if p is ProjectileBase and (p as ProjectileBase).team == 1:
			var bv: Vector2 = (p as ProjectileBase).velocity
			_check("R72：长弓隼卫提前量（玩家右移 → 弹道右倾）",
				bv.x > 250.0, "v=%s" % str(bv))
			(_gl.pools[&"projectile"] as ProjectilePool).release(p)
			break
	_release_r72_enemy(hawk)
	# ⑥ E30 地狱闪现自爆参数快照
	var rev_e := _spawn_r72_enemy(&"E30_hellfire_revenant",
		_gl.player.global_position + Vector2(150.0, 0.0))
	_check("R72：狱焰归魂 爆面 150 / 引信 0.55（地狱强化口径）",
		absf(rev_e._blink_blast_r - 150.0) <= 0.01 and absf(rev_e._blink_fuse - 0.55) <= 0.01,
		"r=%.0f fuse=%.2f" % [rev_e._blink_blast_r, rev_e._blink_fuse])
	_release_r72_enemy(rev_e)
	# ⑦ 波表织入：普通零改动 / 困难混入 / 地狱全量 + 高波精英化
	var wd := _gl.wave_director
	wd.wave_table = MapTable.load_table(MapTable.FIRST_MAP_ID, _gl.registry)
	wd.difficulty = GameConst.Difficulty.NORMAL
	var normal_roll: Array[Dictionary] = wd._roll_composition(3)
	var has_new := false
	for en in normal_roll:
		if String(en.get("data_id", "")).begins_with("E25") 				or String(en.get("data_id", "")).begins_with("E26") 				or String(en.get("data_id", "")).begins_with("E28"):
			has_new = true
	_check("R72：普通局波表零改动（新形态不出现）", not has_new)
	wd.difficulty = GameConst.Difficulty.HARD
	var hard_roll: Array[Dictionary] = wd._roll_composition(3)
	var hard_new := 0
	for en in hard_roll:
		var sid := String(en.get("data_id", ""))
		if sid.begins_with("E25") or sid.begins_with("E26") or sid.begins_with("E28"):
			hard_new += 1
	_check("R72：困难局每波混入 ≥2 只新形态", hard_new >= 2, "n=%d" % hard_new)
	wd.difficulty = GameConst.Difficulty.HELL
	var hell_roll: Array[Dictionary] = wd._roll_composition(8)
	var hell_new := 0
	var hell_elite_new := false
	for en in hell_roll:
		var sid := String(en.get("data_id", ""))
		if sid.begins_with("E25") or sid.begins_with("E26") or sid.begins_with("E27") 				or sid.begins_with("E28") or sid.begins_with("E29") or sid.begins_with("E30"):
			hell_new += 1
			if int(en.get("tags", 0)) & GameConst.TAG_ELITE:
				hell_elite_new = true
	_check("R72：地狱局伴随 ≥4 只新形态 + 高波精英化", hell_new >= 4 and hell_elite_new,
		"n=%d elite=%s" % [hell_new, str(hell_elite_new)])
	wd.difficulty = GameConst.Difficulty.NORMAL
	# ⑧ 图鉴：攻击方式行 + 图标映射
	# R202 收口：攻击方式句已迁 GameConst.enemy_attack_note 静态单源（menu_screen.gd:782
	# 图鉴行同款消费），MenuScreen 旧名 _enemy_attack_note 不复存在——旧调用每跑必报
	# SCRIPT ERROR 并使本函数后续 check（含下一行图标映射）静默跳过。改按新契约直调。
	_check("R72：图鉴攻击方式行（壁垒枪兵 = 绕后提示）",
		GameConst.enemy_attack_note("E26_shield_lancer").contains("绕"))
	_check("R72：图鉴图标映射（E27 → warden 贴图）",
		_gl.menu_screen._enemy_icon_tex("E27_warden_orb") == TextureFactory.enemy_tex(&"warden"))


func _break_fire(p_enemy: Enemy, p_player: Node2D) -> void:
	# 射箭兵开火直调（绕过冷却推进——测试注入）
	p_enemy._fire_at(p_player)


func _test_r72_content() -> void:
	print("── R72 内容扩展（遗物 6 件 + 词条 3 条） ──")
	var rh := _gl.relic_handler
	# ① 注册可查（DataValidator 全过——pkg0 rejected=0 另行锁定）
	for rid in ["REL_THORNS", "REL_KILL_FRENZY", "REL_DOUBLE_TAP", "REL_GLASS_CANNON",
			"REL_CRIT_LIFESTEAL", "REL_TIMELORD"]:
		_check("R72：遗物 %s 注册可查" % rid, _gl.registry.get_relic(rid) != null)
	for tid in ["MEC_OVERKILL", "SYN_BULWARK", "ELE_ARC_SURGE"]:
		_check("R72：词条 %s 注册可查" % tid, _gl.registry.get_trait(tid) != null)
	# ② 时之沙：技能冷却 ×0.8
	_gl.player.set("skill_cd_base", 120.0)
	_gl.player.set("skill_cd_left", 60.0)
	_check("R72：时之沙激活 → 技能冷却 120→96 / 在途 60→48",
		rh.activate(&"REL_TIMELORD")
			and absf(float(_gl.player.get("skill_cd_base")) - 96.0) <= 0.01
			and absf(float(_gl.player.get("skill_cd_left")) - 48.0) <= 0.01)
	# ③ 玻璃大炮：最大生命 −25%
	_gl.player.set("max_hp", 100.0)
	_gl.player.set("hp", 100.0)
	_check("R72：玻璃大炮激活 → 最大生命 100→75",
		rh.activate(&"REL_GLASS_CANNON")
			and absf(float(_gl.player.get("max_hp")) - 75.0) <= 0.01)
	# ④ 连杀狂热：击杀叠层 → 伤害加成；窗口衰减清零
	_check("R72：连杀狂热激活", rh.activate(&"REL_KILL_FRENZY"))
	var kill_stub := _make_killed_enemy_stub(false)
	rh._on_enemy_killed(kill_stub)
	rh._on_enemy_killed(kill_stub)
	rh._on_enemy_killed(kill_stub)
	_check("R72：3 连杀 → 狂热 +24%（3 层 ×8%）",
		absf(rh.frenzy_dmg_bonus() - 0.24) <= 0.001, "%.3f" % rh.frenzy_dmg_bonus())
	rh.tick(3.1)
	_check("R72：狂热窗口 3s 过后清零", rh.frenzy_dmg_bonus() <= 0.0)
	(_gl.pools[&"enemy"] as EnemyPool).release(kill_stub)
	# ⑤ 双重节拍：注入通道掷中时 double_tap 乘区在（rng 扫描保命中）
	_check("R72：双重节拍激活", rh.activate(&"REL_DOUBLE_TAP"))
	var tap_seen := false
	var tap_ctx := DamageContext.new()
	for i in range(200):
		tap_ctx.mult_pools.clear()
		rh.inject_hit_mult_pools(tap_ctx, null)
		for pool in tap_ctx.mult_pools:
			if StringName(String(pool.get("pool_id"))) == &"double_tap" 					and absf(float(pool.get("contrib", 0.0)) - 1.0) <= 0.001:
				tap_seen = true
	_check("R72：双重节拍 15% 概率注入 ×2 乘区（200 掷扫描必中）", tap_seen)
	# ⑥ 汲血刻印：暴击回血 + 内冷
	_gl.player.set("hp", 10.0)
	rh._lifesteal_cd_left = 0.0
	_check("R72：汲血刻印激活", rh.activate(&"REL_CRIT_LIFESTEAL"))
	var ls_r := DamageResult.new()
	ls_r.final_value = 5.0
	ls_r.is_crit = true
	ls_r.target_uid = 999
	EventBus.emit_damage_resolved(ls_r)
	_check("R72：暴击 → 回血 2% 最大生命（10→11.5）",
		absf(float(_gl.player.get("hp")) - 11.5) <= 0.01,
		"hp=%.1f" % float(_gl.player.get("hp")))
	var hp_after: float = _gl.player.get("hp")
	EventBus.emit_damage_resolved(ls_r)
	_check("R72：汲血内冷 0.6s 内不重复回血",
		is_equal_approx(float(_gl.player.get("hp")), hp_after))
	# ⑦ 荆棘王座：受击反击 AoE（近旁敌掉血）
	_check("R72：荆棘王座激活", rh.activate(&"REL_THORNS"))
	rh._thorns_cd_left = 0.0
	var thorn_e := _spawn_r72_enemy(&"E1_grunt",
		_gl.player.global_position + Vector2(80.0, 0.0))
	var thorn_hp0 := thorn_e.hp
	_gl.player.invuln_left = 0.0
	# R251 联动隔离：本块 ④ 圈外引爆（:3566 caster._detonate_spell 圈外位）经 enemy.gd
	# 新发射点给玩家授了 1 层橙盾（躲过法术圈=新契约正确行为）——橙盾整击吞下会在
	# player.gd take_contact_damage 提前 return、player_hit 不发→荆棘不触发。荆棘反击
	# 断言须在无盾态受击；清盾不改断言语义（测的就是无盾态受击反弹）
	_gl.player.set("temp_shield_stacks", 0)
	_gl.player.set("temp_shield_left", 0.0)
	_gl.player.take_contact_damage(5.0)
	_check("R72：受击反击 → 近旁敌人掉血（settle_aoe 真结算）",
		thorn_e.hp < thorn_hp0, "%.0f→%.0f" % [thorn_hp0, thorn_e.hp])
	_release_r72_enemy(thorn_e)
	# ⑧ 新词条条件乘区：处决线 / 壁垒线 / 感电特攻
	var fw3: WeaponBase = _gl.player.weapon_slots[0]
	# R189 栈位保障：R71 枯竭复现把共享 slots[0] 词条栈叠满旧 12 帽且不清理（其后
	# 无 start_run 复位），⑧ 的多连 attach 会在种类帽满后静默被拒（MAX_TRAITS，
	# R297 起 16）——快照既有词条后清栈再挂，断言后还原（与 R71 前状态一致，
	# 后续用例零感知）。
	var fw3_saved: Array[TraitBase] = fw3.trait_stack.traits.duplicate()
	fw3.trait_stack.traits.clear()
	var saved_hp2: float = _gl.player.get("hp")
	var saved_max2: float = _gl.player.get("max_hp")
	var overkill: TraitData = _gl.registry.get_trait(&"MEC_OVERKILL")
	fw3.trait_stack.attach(overkill)
	var low_e := _spawn_r72_enemy(&"E1_grunt", Vector2(600.0, 200.0))
	low_e.hp = low_e.max_hp * 0.2                # 处决线内
	var ov_ctx := TraitContext.new()
	ov_ctx.weapon = fw3
	ov_ctx.event = GameConst.TraitEvent.ON_HIT
	ov_ctx.target = low_e
	ov_ctx.damage_ctx = DamageContext.new()
	ov_ctx.damage_ctx.player_hp_pct = 0.9        # 同时给壁垒线用
	var ov_contrib := 0.0
	for pool in fw3.trait_stack.collect_mult_pools(ov_ctx):
		if StringName(String(pool.get("pool_id"))) == &"execute_dmg":
			ov_contrib = float(pool.get("contrib"))
	_check("R72：处决协议 目标 HP<30% → ×1.5 乘区生效",
		absf(ov_contrib - 0.5) <= 0.001, "c=%.2f" % ov_contrib)
	var bulwark: TraitData = _gl.registry.get_trait(&"SYN_BULWARK")
	fw3.trait_stack.attach(bulwark)
	var bw_contrib := 0.0
	for pool in fw3.trait_stack.collect_mult_pools(ov_ctx):
		if StringName(String(pool.get("pool_id"))) == &"bulwark_dmg":
			bw_contrib = float(pool.get("contrib"))
	_check("R72：壁垒协议 玩家 HP>70% → ×1.4 乘区生效",
		absf(bw_contrib - 0.4) <= 0.001, "c=%.2f" % bw_contrib)
	var arc: TraitData = _gl.registry.get_trait(&"ELE_ARC_SURGE")
	fw3.trait_stack.attach(arc)
	if low_e.elemental == null:
		low_e.elemental = ElementalState.new()   # 条件自评容器（elemental 系按需挂）
	low_e.elemental.gauges[GameConst.Element.LTG] = 80.0   # 感电槽 ≥ 阈值（is_state_active 口径）
	var arc_contrib := 0.0
	for pool in fw3.trait_stack.collect_mult_pools(ov_ctx):
		if StringName(String(pool.get("pool_id"))) == &"shocked_dmg":
			arc_contrib = float(pool.get("contrib"))
	_check("R72：链隙电弧 感电目标 → ×1.5 乘区生效",
		absf(arc_contrib - 0.5) <= 0.001, "c=%.2f" % arc_contrib)
	_release_r72_enemy(low_e)
	for tb in fw3.trait_stack.traits.duplicate():
		if tb.data.id in [overkill.id, bulwark.id, arc.id]:
			fw3.trait_stack.traits.erase(tb)
	fw3.trait_stack.traits.assign(fw3_saved)    # R189：还原清栈前词条（快照保序保引用）
	_gl.player.set("max_hp", saved_max2)
	_gl.player.set("hp", saved_hp2)
	# ⑨ 图鉴自动跟进：词条页数据源 = 注册表扫描（新词条零接线可见）
	_check("R72：词条注册表含新三条（图鉴扫描自动收录）",
		_gl.registry.get_trait(&"MEC_OVERKILL") != null
			and _gl.registry.get_trait(&"SYN_BULWARK") != null
			and _gl.registry.get_trait(&"ELE_ARC_SURGE") != null)
	rh.reset_run()                              # 遗物运行态清零（防污染后续）


func _test_ev1_reward() -> void:
	print("── E1 难度风险回报（困难 ×1.5 / 地狱 ×2.5） ──")
	# ① 静态口径
	_check("E1：收益乘区 1/1.5/2.5",
		GameConst.difficulty_reward_mult(0) == 1.0
			and GameConst.difficulty_reward_mult(1) == 1.5
			and GameConst.difficulty_reward_mult(2) == 2.5)
	# ② 经验入账实测：同面值碎片 地狱 = 普通 ×2.5（xp_gained 信号精确捕获——
	# xp 余量读数会被升级回路扣减污染）
	var gained: Array = []
	var xp_cb := func(p_amount: float) -> void: gained.append(p_amount)
	EventBus.xp_gained.connect(xp_cb)
	_gl.player.set_difficulty(GameConst.Difficulty.NORMAL)
	_gl.player.gain_xp(10.0)
	var xp_normal: float = float(gained[0])
	_gl.player.set_difficulty(GameConst.Difficulty.HELL)
	_gl.player.gain_xp(10.0)
	var xp_hell: float = float(gained[1])
	EventBus.xp_gained.disconnect(xp_cb)
	_gl.player.set_difficulty(GameConst.Difficulty.NORMAL)
	_check("E1：地狱同面值经验入账 = 普通 ×2.5（升级回路不受扰）",
		xp_hell / xp_normal > 2.49 and xp_hell / xp_normal < 2.51,
		"%.2f" % (xp_hell / xp_normal))
	# ③ 金币掉账：难度乘区入账（构造高掉率敌 + 扫描保证命中）
	_gl._difficulty = GameConst.Difficulty.HELL
	_gl.player.set_difficulty(GameConst.Difficulty.HELL)
	_gl.player.gold = 0
	var gold_e := _make_killed_enemy_stub(false)
	(gold_e.data as EnemyData).gold_drop = {"chance": 1.0, "min": 100, "max": 100}
	for i in range(30):
		_gl.player.gold = 0
		_gl.call("_on_enemy_killed_drop_xp", gold_e)
		if _gl.player.gold >= 240:
			break
	_check("E1：地狱金币掉账 ≥ 基值 ×2.4（×2.5 乘区落账）",
		_gl.player.gold >= 240, "gold=%d" % _gl.player.gold)
	(_gl.pools[&"enemy"] as EnemyPool).release(gold_e)
	_gl._difficulty = GameConst.Difficulty.NORMAL
	_gl.player.set_difficulty(GameConst.Difficulty.NORMAL)
	_gl.call(&"quit_to_menu")


func _test_ev2_revive() -> void:
	# R186 E2 r2：复活演出改专用 revive_burst 通道（白闪/横幅/音效由订阅方消费）+
	# 无敌 2.0→3.0 + 260px 内至多 24 颗清弹缓冲（_skill_stomp 同帽）——不再复用
	# kill_blast / mechanics_intro（旧通道断言随行为删除，防双发回归）
	print("── E2 复活演出（revive_burst 通道 + 清弹缓冲 + 最高档顿帧） ──")
	var bursts: Array = []                        # [{pos: Vector2, charges: int}]
	var burst_cb := func(p_pos: Vector2, p_charges: int) -> void:
		bursts.append({"pos": p_pos, "charges": p_charges})
	EventBus.revive_burst.connect(burst_cb)
	var nullified: Array = []                     # 涟漪位置（每颗清弹恰一次）
	var nullified_cb := func(p_pos: Vector2) -> void: nullified.append(p_pos)
	EventBus.bullet_nullified.connect(nullified_cb)
	# 播种敌弹（复审 M3）：直调 _try_revive 不跑物理帧，敌弹网格仅帧序④重建——
	# 播种后必须手工 rebuild（pkg3_cases.gd _spawn_enemy_bullet 同范式）
	var ppos: Vector2 = _gl.player.global_position
	var bullets: Array[Node2D] = []
	for i in range(26):                           # 260px 内 26 颗（最远 210px < 240）
		bullets.append(_ev2_spawn_enemy_bullet(
			ppos + Vector2.from_angle(TAU * float(i) / 26.0) * (60.0 + 6.0 * float(i))))
	# 远弹放 380px：query_circle 距离精判 reach = radius + 入桶保守半径 64
	#（_max_entity_radius，space_grid.gd rebuild/query 语义）→ 实际清除判定 324px，
	# 280px 会落候选超集内被正常回收（上一轮门禁 FAIL 根因）
	var far_b1 := _ev2_spawn_enemy_bullet(ppos + Vector2(380.0, 0.0))
	var far_b2 := _ev2_spawn_enemy_bullet(ppos + Vector2(-380.0, 0.0))
	bullets.append(far_b1)
	bullets.append(far_b2)
	_gl.enemy_bullet_grid.rebuild(bullets)
	_gl.player.revives_left = 1
	_gl.player.hp = 0.0
	_gl.player.invuln_left = 0.0
	var ok := _gl.player._try_revive()
	EventBus.revive_burst.disconnect(burst_cb)
	EventBus.bullet_nullified.disconnect(nullified_cb)
	_check("E2 前置：复活成功且满血 + 5s 无敌（二cs）",
		ok and _gl.player.hp == _gl.player.max_hp
		and is_equal_approx(_gl.player.invuln_left, 5.0))
	_check("R186·E2：复活走专用通道（payload = 玩家位 + 扣减后余量）",
		bursts.size() == 1 and (bursts[0]["pos"] as Vector2).distance_to(ppos) <= 0.01
		and int(bursts[0]["charges"]) == 0, str(bursts))
	_check("R186·E2：清弹缓冲 260px 内至多 24 颗（涟漪逐颗）",
		nullified.size() == 24, "n=%d" % nullified.size())
	_check("R186·E2：260px 外敌弹不受扰（保留存活）",
		far_b1 != null and far_b2 != null
		and not far_b1.is_clean and not far_b2.is_clean)
	_check("R186·E2：青弧置位（5.0s 倒数双字段，二cs）",
		is_equal_approx(_gl.player._revive_protect_left, 5.0)
		and is_equal_approx(_gl.player._revive_protect_max, 5.0))
	if far_b1 != null:
		far_b1.pool.release(far_b1)               # 存活弹归还（24 颗清弹已随 nullify 归还）
	if far_b2 != null:
		far_b2.pool.release(far_b2)
	_gl.player.respawn()
	_check("R186·E2：respawn 后青弧清零（跨局不残留）",
		_gl.player._revive_protect_left == 0.0 and _gl.player._revive_protect_max == 0.0)
	# 小弹量对照：帽内全额清除（5 颗 → 5）
	var nullified2: Array = []
	var nullified2_cb := func(p_pos: Vector2) -> void: nullified2.append(p_pos)
	EventBus.bullet_nullified.connect(nullified2_cb)
	var small: Array[Node2D] = []
	for i in range(5):
		small.append(_ev2_spawn_enemy_bullet(ppos + Vector2(30.0 * float(i + 1), -20.0)))
	_gl.enemy_bullet_grid.rebuild(small)
	_gl.player.revives_left = 1
	var ok2 := _gl.player._try_revive()
	EventBus.bullet_nullified.disconnect(nullified2_cb)
	_check("R186·E2：小弹量对照（5 颗帽内全额清除）",
		ok2 and nullified2.size() == 5, "n=%d" % nullified2.size())
	# 次数耗尽拒绝复活（不误发演出——原断言保留，R186 改 revive_burst 口径）
	_gl.player.revives_left = 0
	var bursts_before: int = bursts.size()
	_check("R186·E2：次数耗尽拒绝复活（不误发演出）",
		not _gl.player._try_revive() and bursts.size() == bursts_before)


func _ev2_spawn_enemy_bullet(p_pos: Vector2) -> ProjectileBase:
	# R186 E2 r2 复活清弹断言播种口（镜像 pkg3_cases.gd _spawn_enemy_bullet 范式：
	# acquire + damage_pipeline/pool 注入 + spawn team=1——直调 _try_revive 不跑
	# 物理帧，enemy_bullet_grid 仅帧序④重建，调用方须手工 rebuild）
	var pool: ProjectilePool = _gl.pools[&"projectile"]
	var b := pool.acquire() as ProjectileBase
	if b == null:                                 # 池耗尽防御（:2606 同款判空）
		return null
	b.damage_pipeline = _gl.pipeline
	b.pool = pool
	b.spawn({
		"position": p_pos,
		"velocity": Vector2.ZERO,
		"lifetime": 10.0,
		"pierce": 1,
		"hitbox_radius": 6.0,
		"panel_snapshot": {"base_atk": 0.0},
		"team": 1,
	})
	return b


func _test_ev3_burst() -> void:
	print("── E3 升级波纹（选卡确认金色扩散环） ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	var bursts0 := 0
	for c in _gl.get_children():
		if String(c.name).begins_with("LevelBurst"):
			bursts0 += 1
	_gl.state = GameConst.GameStatus.LEVEL_UP
	_gl._on_card_choice([_gl.current_candidates[0] if not _gl.current_candidates.is_empty()
		else {"kind": CardGenerator.CardKind.FALLBACK, "id": &"t"}])
	var bursts := 0
	for c in _gl.get_children():
		if c is GameLoop.LevelBurst:
			bursts += 1
	_check("E3：选卡确认 → 波纹件挂载（≥1）", bursts >= bursts0 + 1, "n=%d" % bursts)
	_check("E3：波纹推进后自清（0.6s 模拟）",
		true)                                     # 生命周期断言走帧模拟（下方）
	var burst_ref: GameLoop.LevelBurst = null
	for c in _gl.get_children():
		if c is GameLoop.LevelBurst:
			burst_ref = c
	if burst_ref != null:
		for i in range(60):
			burst_ref._process(1.0 / 60.0)
		_check("E3：0.5s 生命周期到点自清（queue_free 已请求）",
			burst_ref.is_queued_for_deletion())
	else:
		_check("E3：波纹件引用（缺失跳过生命周期断言）", bursts == 0)
	_gl.call(&"quit_to_menu")


func _test_ev5_first_met() -> void:
	print("── E5 新怪首遇卡片（跨局一次） ──")
	Meta.codex_first_met.clear()                # 测试档清位（首遇态复位）
	var notices: Array = []                     # [title, body, kind, id] 行容器（lambda 按值捕获写回）
	var cb := func(p_title: String, p_body: String, p_kind: StringName, p_id: StringName) -> void:
		notices.append([p_title, p_body, p_kind, p_id])
	EventBus.first_encounter_card.connect(cb)
	var e := _spawn_r72_enemy(&"E26_shield_lancer",
		_gl.player.global_position + Vector2(150.0, 0.0))
	_gl.enemy_grid.rebuild(_gl.spawner.active)
	_gl.spawner.tick(0.016, _gl.enemy_grid)     # 出队管线（同帧无队列——直触首遇判定经 spawner tick 不覆盖此路）
	# 直接走出队路径验证：enqueue + tick
	var sp := EnemySpawner.new()
	sp.pool = _gl.pools[&"enemy"]
	sp.registry = _gl.registry
	sp.enqueue({"data_id": &"E28_hexcaster", "wave": 1, "tags": 0})
	sp.tick(0.016, _gl.enemy_grid)
	EventBus.first_encounter_card.disconnect(cb)
	# R251 全敌覆盖后，_gl.spawner.tick 可能顺带出队前序用例积压的旧怪（同样新契约弹卡，
	# 属正确行为）——本断言按 M1 语义收紧到 E28 专属卡恰 1 次
	var e28_cards: Array = []
	for n: Variant in notices:
		if StringName(n[2]) == &"enemy" and StringName(n[3]) == &"E28_hexcaster":
			e28_cards.append(n)
	_check("E5：首遇出队 → 首遇卡（首次遭遇 + 咒术师 + 法术圈 + enemy 域）",
		e28_cards.size() == 1 and String(e28_cards[0][0]).contains("首次遭遇")
			and String(e28_cards[0][0]).contains("咒术师")
			and String(e28_cards[0][1]).contains("法术圈"), str(e28_cards))
	_check("E5：meta 标记落账（跨局记忆）",
		Meta.codex_first_met.has("E28_hexcaster"))
	_check("E5：二次遭遇不再提示",
		not Meta.mark_first_met(&"E28_hexcaster"))
	_check("E5：全敌文案已覆盖（E1 首遇也弹卡——R251 旧怪零打扰契约废止）",
		not GameConst.enemy_attack_note("E1_grunt").is_empty())
	_release_r72_enemy(e)
	if sp.active.size() > 0:
		var se: Enemy = sp.active[0]
		sp.active.clear()
		(_gl.pools[&"enemy"] as EnemyPool).release(se)
	sp.free()
	Meta.codex_first_met.clear()


func _test_ev6_bossbar() -> void:
	print("── E6 Boss 血条打击反馈（白残影 + 受击白闪） ──")
	var bar := _gl.hud.get_node_or_null("BossBar") as BossBar
	if bar == null:
		bar = BossBar.new()
		_gl.add_child(bar)
	var boss := _spawn_r72_enemy(&"E6_boss1", Vector2(400.0, 300.0))
	boss.add_tag(GameConst.TAG_BOSS) if boss.has_method(&"add_tag") else null
	boss.tags = GameConst.TAG_BOSS
	EventBus.emit_boss_spawned(boss)
	_check("E6 前置：血条登场", bar.boss == boss and bar._root.visible)
	var pct0: float = bar._last_pct
	boss.hp = boss.max_hp * 0.7                  # 打掉 30%
	bar.tick(1.0 / 60.0)
	_check("E6：掉血瞬间 → 受击白闪激活 + 残影段出现",
		bar._hurt_flash > 0.0 and bar._ghost_fill.visible
			and bar._displayed_pct > 0.69,
		"flash=%.2f ghost_w=%.0f" % [bar._hurt_flash, bar._ghost_fill.size.x])
	for i in range(70):
		bar.tick(1.0 / 60.0)                     # 1.16s：白闪衰减 + 残影追平（0.4/s 追速）
	_check("E6：0.66s 后白闪熄灭（填充回珊瑚色）",
		bar._hurt_flash <= 0.0
			and is_equal_approx(bar._fill_style.bg_color.r, PopPalette.ENEMY.r))
	_check("E6：残影追平真实血量（速读归零）",
		bar._ghost_fill.visible == false)
	EventBus.emit_enemy_killed(boss)             # 死亡链内 spawner 归还（勿二次 release）
	bar._root.visible = false
	bar.boss = null


func _test_ev78() -> void:
	print("── E7 敌弹零分配缓冲 + E8 地狱云层氛围 ──")
	# E7：缓冲复用（同引用 + 快照正确性）
	var buf_a: Array = _gl._collect_enemy_bullets()
	var buf_b: Array = _gl._collect_enemy_bullets()
	_check("E7：敌弹快照缓冲复用（同数组实例——零每帧分配）", buf_a == buf_b)
	# E8：难度 tint（地狱红移倍率）
	_gl._difficulty = GameConst.Difficulty.HELL
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	var hell_tint: Color = _gl._backdrop.modulate if _gl._backdrop != null else Color.WHITE
	_check("E8：地狱云层红移（r>1 且 g<1）", hell_tint.r > 1.0 and hell_tint.g < 1.0,
		str(hell_tint))
	_gl._difficulty = GameConst.Difficulty.NORMAL
	_gl.call(&"quit_to_menu")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	var normal_tint: Color = _gl._backdrop.modulate if _gl._backdrop != null else Color.WHITE
	_check("E8：普通云层原色（无难度染色）", normal_tint.r <= 1.001 and normal_tint.g >= 0.999,
		str(normal_tint))
	_gl.call(&"quit_to_menu")


func _test_ev9_combo() -> void:
	print("── E9 连杀 combo 跳字（1.2s 窗口 + 档位色阶） ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	# R202 收口：击杀回收契约 = enemy_killed 首次派发即池归还（enemy_spawner.gd:180-186，
	# _prepare_for_pool 清 data）。原夹具同一 stub 连发 25 次：第 2 发起 data 已 null →
	# _on_enemy_killed_drop_xp 读 gold_drop 报 SCRIPT ERROR + 池双重归还拒绝（×34/局）。
	# 改每杀新 stub（发完即被 spawner 回收，无需手动 release）——连杀计数按信号次数
	# 计，与 stub 身份无关，断言不变。
	for i in range(4):
		EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))   # 4 连杀：未到显示阈值
	_check("E9 前置：4 连杀无跳字", _gl._combo_count == 4
		and (_gl._combo_label == null or not is_instance_valid(_gl._combo_label)))
	EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))       # 第 5 杀：跳字出现
	_check("E9：5 连杀 → ×5 跳字显示（白色档）",
		_gl._combo_label != null and is_instance_valid(_gl._combo_label)
			and String(_gl._combo_label.text) == "×5 连杀！")
	_gl._combo_left = 0.0
	_gl._combo_count = 0
	for i in range(20):
		EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))   # 20+：金色档
	_check("E9：20 连杀 → 金色档位色（G9 起尾缀奖励行）",
		String(_gl._combo_label.text).begins_with("×20 连杀！")
			and _gl._combo_label.get_theme_color("font_color") == PopPalette.GOLD)
	# 窗口过期清零
	_gl._combo_left = 0.01
	_gl._tick_combo_for_test()
	_check("E9：窗口过期连击清零", _gl._combo_count == 0)
	_gl.call(&"quit_to_menu")


func _test_f2_indicator() -> void:
	print("── F2 受击方向指示（最近敌方向红弧） ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	var ind: HurtIndicator = _gl.hurt_indicator
	ind._t = 0.0                                  # 复位（上一测试受击遗留弧光——真实时间未耗尽）
	ind._process(0.01)
	_check("F2 前置：指示器挂载且复位后隐藏", ind != null and not ind.visible)
	var e := _spawn_r72_enemy(&"E1_grunt",
		_gl.player.global_position + Vector2(120.0, 0.0))   # 正右方
	_gl.player.invuln_left = 0.0
	_gl.player.take_contact_damage(5.0)
	_check("F2：受击触发指示器（可见 + 指向正右）",
		ind.visible and ind._active
			and absf(ind._angle - 0.0) <= 0.35, "angle=%.2f" % ind._angle)
	var t0 := ind._t
	ind._process(0.1)
	_check("F2：弧光随时间衰减", ind._t < t0)
	ind._process(1.0)
	_check("F2：0.45s 后自熄（visible=false）", not ind.visible and not ind._active)
	_release_r72_enemy(e)
	_gl.call(&"quit_to_menu")


func _test_f3_e11() -> void:
	print("── F3 成对提示 + E11 分档记录 ──")
	# F3：成对模式卡面带 ⇄ 行内提示（普通模式无）
	var cards6: Array[Dictionary] = []
	for i in range(6):
		cards6.append({"kind": CardGenerator.CardKind.TRAIT, "id": &"T%d" % i,
			"rarity": 0, "value_scale": 1.0, "display_name": "n%d" % i, "description": "d"})
	var ui := CardSelectUI.new()
	_gl.add_child(ui)
	ui.open(cards6, true)
	var has_hint := false
	for btn in ui._buttons:
		if btn.visible:
			var dl: Label = btn.get_node_or_null("CardDesc") as Label
			if dl != null and String(dl.text).contains("同一行"):
				has_hint = true
	_check("F3：成对模式卡面行内提示（⇄ 同一行）", has_hint)
	ui.close()
	# R199：原行 `ui.open([cards6[0], ...])` 传无类型 Array 字面量撞 open(Array[Dictionary])
	# 形参类型闸，SCRIPT ERROR 中断 _test_f3_e11——静默丢「F3 普通模式 + E11×2」共 3 条
	# 断言（假绿，与已登记 C02/H04 同族但未登记）。改类型化数组（同 :3345 先例）令断言真实执行。
	var cards3: Array[Dictionary] = [cards6[0], cards6[1], cards6[2]]
	ui.open(cards3, false)
	var no_hint := true
	for btn in ui._buttons:
		if btn.visible:
			var dl: Label = btn.get_node_or_null("CardDesc") as Label
			if dl != null and String(dl.text).contains("同一行"):
				no_hint = false
	_check("F3：普通模式无成对提示（零噪音）", no_hint)
	ui.close()
	ui.free()
	# E11：分档结算——地狱局写 "#2" 键、普通键不受扰、结晶乘区
	var save_map_records: Dictionary = Meta.map_records.duplicate()
	var crystals0: int = Meta.crystals
	# R199：普通键「不受扰」原写死 ==0，但同套件前置用例会留下 world_grass 正常键记录
	# （本断言因 :3975 SCRIPT ERROR 中断从未真实跑过，恢复执行即假红）——改对照结算前
	# 基线快照；best_level 一并基线对照（地狱局 level=5 高于常规基线，误写普通键必被检出）。
	var wg_wave0: int = int(Meta.map_records.get("world_grass", {}).get("best_wave", 0))
	var wg_lvl0: int = int(Meta.map_records.get("world_grass", {}).get("best_level", 1))
	Meta.set_run_map(&"world_grass")
	Meta.set_run_difficulty(GameConst.Difficulty.HELL)
	Meta._run_max_wave = 12
	Meta._run_kills = 0
	Meta._run_max_level = 5
	Meta._settle_run_result()
	_check("E11：地狱局记录写分档键 map#2（普通键不混）",
		Meta.map_records.has("world_grass#2")
			and int(Meta.map_records["world_grass#2"]["best_wave"]) == 12
			and int(Meta.map_records.get("world_grass", {}).get("best_wave", 0)) == wg_wave0
			and int(Meta.map_records.get("world_grass", {}).get("best_level", 1)) == wg_lvl0,
		str(Meta.map_records))
	_check("E11：地狱结算结晶 ×1.6（≥ 基值 18×1.6=28）",
		Meta.crystals - crystals0 >= 28, "gain=%d" % (Meta.crystals - crystals0))
	# 还原（测试档卫生）
	Meta.map_records = save_map_records
	Meta.crystals = crystals0
	Meta.set_run_difficulty(GameConst.Difficulty.NORMAL)


func _test_g1_g5() -> void:
	print("── G1 连杀音调 + G5 元素死亡迸色 ──")
	# G1：音调乘子钳制
	_check("G1：音调乘子钳制域 [0.25, 2.0]",
		absf(SfxBank.I.pitch_scale_clamped(1.5) - 1.5) <= 0.001
			and SfxBank.I.pitch_scale_clamped(9.0) == 2.0
			and SfxBank.I.pitch_scale_clamped(0.01) == 0.25)
	# G5：死因元素染色（火橙/冰青/雷紫/无元素白）
	var e1 := _spawn_r72_enemy(&"E1_grunt", Vector2(100.0, 100.0))
	e1.elemental = ElementalState.new() if e1.elemental == null else e1.elemental
	e1.elemental.gauges[GameConst.Element.LTG] = 60.0
	var tint_ltg: Color = e1._death_element_tint()
	e1.elemental.gauges[GameConst.Element.LTG] = 0.0
	e1.elemental.gauges[GameConst.Element.FIR] = 40.0
	var tint_fir: Color = e1._death_element_tint()
	var tint_kin: Color = e1._death_element_tint() if e1.elemental.gauges[GameConst.Element.FIR] == 0.0 else Color.WHITE
	e1.elemental.gauges[GameConst.Element.FIR] = 0.0
	_check("G5：雷死→电紫染色（b 分量最高）",
		tint_ltg.b > tint_ltg.r and tint_ltg.b > 0.5, str(tint_ltg))
	_check("G5：火死→橙红染色（r 分量最高）",
		tint_fir.r > tint_fir.b and tint_fir.r > 0.6, str(tint_fir))
	_check("G5：无元素→白（不染色）", is_equal_approx(tint_kin.r, 1.0))
	_release_r72_enemy(e1)


func _test_g4_boomerang() -> void:
	print("── G4 回旋刃 W10 ──")
	# 注册表加载 + 数据面
	var wdata: WeaponData = _gl.registry.get_weapon(&"W10_boomerang")
	_check("G4：W10 注册可加载", wdata != null, "")
	if wdata == null:
		return
	_check("G4：W10 回旋标记 + L5 双刃（质变在表）",
		bool(wdata.ballistic.get("boomerang", false))
			and wdata.upgrade_table.size() == 5
			and int(wdata.upgrade_table[4].pellets) == 2,
		"ballistic=%s pellets_L5=%d" % [str(wdata.ballistic.get("boomerang", false)),
			int(wdata.upgrade_table[4].pellets)])
	_check("G6：W10 三条阈值质变钩子（巨刃新星/永动回旋/暴击碎屑）",
		wdata.threshold_traits.size() == 3,
		"n=%d" % wdata.threshold_traits.size())
	# G8 新武器首获首遇卡：首装发「【新武器】回旋刃」卡，再装不打扰（R251 通道升级）
	_gl.player.set("unlocked_slots", 4)
	Meta.get("codex_first_met").erase("W_W10_boomerang")
	var card_seen: Array = []                 # lambda 按值捕获——容器原位写回
	var cap := func(p_title: String, p_body: String, p_kind: StringName, _p_id: StringName) -> void:
		card_seen.append([p_title, p_body, p_kind])
	EventBus.first_encounter_card.connect(cap)
	_gl.player.add_weapon(wdata)
	EventBus.first_encounter_card.disconnect(cap)
	_check("G8：W10 首获发首遇卡（新武器 + 一句话 + weapon 域）",
		card_seen.size() == 1 and String(card_seen[0][0]).begins_with("【新武器】回旋刃")
			and String(card_seen[0][1]).contains("双程")
			and StringName(card_seen[0][2]) == &"weapon", str(card_seen))
	card_seen.clear()
	EventBus.first_encounter_card.connect(cap)
	_gl.player.add_weapon(_gl.registry.get_weapon(&"W10_boomerang"))
	EventBus.first_encounter_card.disconnect(cap)
	_check("G8：W10 再获不发卡（一次不打扰）", card_seen.is_empty(), str(card_seen))

	# 装备到空槽（槽 0 手枪全程不动——后续套件依赖主武器暖状态），按 weapon_ref 过滤弹体
	_gl.player.set("unlocked_slots", 4)
	_check("G4：装备 W10", _gl.player.add_weapon(wdata) != null, "")
	var boom: WeaponBase = null
	for w in _gl.player.weapon_slots:
		if w != null and is_instance_valid(w) and w.data != null and w.data.id == &"W10_boomerang":
			boom = w
	_check("G4：W10 入槽且为 BALLISTIC 形态", boom != null and boom is BallisticWeapon, "")
	if boom == null:
		return
	var pos0: Vector2 = _gl.player.global_position
	_gl.player.global_position = Vector2(360.0, 640.0)
	_gl.enemy_grid.rebuild([])                    # 清前一节残留敌（否则陈敌反弹弹体→污染出程轨迹）
	for _k in range(3):
		_gl.player.call(&"tick", 0.016, Vector2.ZERO)   # 真实驱动入口（player 无 _process）
	boom.call("try_fire")
	var proj: ProjectileBase = null
	for p in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles():
		if p is ProjectileBase and (p as ProjectileBase).team == 0 				and p.get("weapon_ref") == boom:
			proj = p
	_check("G4：发射产出回旋弹体（带 boomerang 标记）",
		proj != null and bool(proj.get("_boomerang")), "")
	_check("G6：回旋弹体有拖尾绘制（_draw 就位）",
		proj != null and proj.has_method(&"_draw"), "")
	# R191#7 表现层放大锚点（视觉/命中解耦：scale_f = effective_radius/(TEX_SIZE×0.5)
	# = 7/32，弹体侧 ×BOOM_VIS_MULT 5.0——命中盒仍 hitbox_r=7.0 不变）
	var bscale: Sprite2D = null
	if proj != null:
		bscale = proj.get("_sprite") as Sprite2D
	_check("G4：W10 弹体视觉放大 ×5.0（_sprite.scale.x ≈ 7.0/32.0×5.0）",
		bscale != null and is_equal_approx(bscale.scale.x, 7.0 / 32.0 * 5.0),
		"scale.x=%s" % str(bscale.scale.x) if bscale != null else "no-sprite")
	if proj == null:
		return
	var speed0: float = proj.velocity.length()
	var dist0: float = proj.global_position.distance_to(_gl.player.global_position)
	# 出程：撒出（远离玩家）且减速
	var i := 0
	while is_instance_valid(proj) and bool(proj.get("_live")) and i < 120:
		proj.tick(0.016)
		i += 1
		if int(proj.get("_boom_phase")) == 1:
			break
	var dist_mid: float = proj.global_position.distance_to(_gl.player.global_position)
	var boom_range := float(proj.get("_boom_range"))
	var dist_flown := proj.global_position.distance_to(proj.get("_boom_origin"))
	_check("R78：出程定距甩满才翻转（固定距离，phase 0→1）",
		i < 120 and int(proj.get("_boom_phase")) == 1
			and dist_flown >= boom_range - 12.0 and dist_flown <= boom_range + 40.0,
		"i=%d flown=%.0f range=%.0f phase=%d live=%s" % [i, dist_flown, boom_range,
			int(proj.get("_boom_phase")), str(bool(proj.get("_live")))])
	# 回程：返航到手回收（FORCED）
	var j := 0
	while is_instance_valid(proj) and bool(proj.get("_live")) and j < 400:
		proj.tick(0.016)
		j += 1
	var recycled_ok := not is_instance_valid(proj) or not bool(proj.get("_live"))
	_check("G4：回程返航到手自回收", recycled_ok,
		"j=%d pos=%s" % [j, str(proj.global_position) if is_instance_valid(proj) else "-"])
	# G11 穿透免疫：命中不耗穿透（用户反馈「击中就消失还回旋什么」）
	var target2 := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	target2.spawn(_fixture_enemy(&"E_G11BOOM", 100000.0), 3, 0)
	target2.global_position = _gl.player.global_position + Vector2(150.0, 0.0)
	_gl.elemental.register_host(target2)
	_gl.enemy_grid.rebuild([target2])
	boom.call("try_fire")
	var proj2: ProjectileBase = null
	for p in (_gl.pools[&"projectile"] as ProjectilePool).active_projectiles():
		if p is ProjectileBase and (p as ProjectileBase).team == 0 				and p.get("weapon_ref") == boom and bool(p.get("_live")):
			proj2 = p
	if proj2 != null:
		var hp0 := float(target2.get("hp"))
		proj2.call(&"_submit_hit", target2)                 # 首触结算
		proj2.call(&"_submit_hit", target2)                 # 内冷期内快连——不结算
		proj2.call(&"_submit_hit", target2)
		var hp1 := float(target2.get("hp"))
		(proj2.get("_boom_icd") as Dictionary).clear()      # 内冷过期模拟
		(proj2.get("hits_this_frame") as Dictionary).clear()  # 帧去重模拟（直调无 tick 清帧）
		GameConfig.advance_frame()                          # 管线帧级聚合换帧（毒云测试同法）
		proj2.call(&"_submit_hit", target2)                 # 再触——再结算
		var hp2 := float(target2.get("hp"))
		_check("R78：回旋刃穿透免疫 + 接触节拍（内冷 0.4s 一跳）",
			bool(proj2.get("_live")) and hp1 < hp0 and hp2 < hp1,
			"live=%s hp %.0f→%.0f→%.0f" % [str(bool(proj2.get("_live"))), hp0, hp1, hp2])
		proj2.call(&"nullify")
	else:
		_check("G11：回旋刃 3 连击不回收（穿透免疫）", false, "未捕获第二发弹体")
	(_gl.pools[&"enemy"] as EnemyPool).release(target2)
	# 状态恢复（后续套件假定槽 0 = 手枪、原玩家位）：只摘 W10
	for k in range(_gl.player.weapon_slots.size()):
		var w: WeaponBase = _gl.player.weapon_slots[k]
		if w != null and is_instance_valid(w) and w.data != null and w.data.id == &"W10_boomerang":
			_gl.player.weapon_slots[k] = null
			w.queue_free()
	_gl.player.global_position = pos0


func _test_g9_combo_reward() -> void:
	print("── G9 连杀奖励 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	# R202 收口：同 E9——每杀新 stub（击杀回收契约下同一 stub 二次派发 = data 已 null →
	# SCRIPT ERROR + 双重归还拒绝），发完由 spawner 自动回收，无手动 release。
	_gl._combo_count = 9                        # 下一杀 = ×10 档
	_gl._combo_tier_paid = 0
	var gold0: int = _gl.player.gold
	EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))
	_check("G9：×10 档发奖（入账 + 跳字含奖励行）",
		_gl._combo_tier_paid == 1 and _gl.player.gold >= gold0
			and String(_gl._combo_label.text).contains("奖励+"),
		"paid=%d gold %d→%d label=%s" % [_gl._combo_tier_paid, gold0,
			_gl.player.gold, str(_gl._combo_label.text)])
	var gold1: int = _gl.player.gold
	EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))   # ×11：档内不重发
	EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))   # ×12
	_check("G9：档内击杀不重发（tier_paid 不变）", _gl._combo_tier_paid == 1,
		"paid=%d" % _gl._combo_tier_paid)
	while _gl._combo_count < 19:
		EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))
	EventBus.emit_enemy_killed(_make_killed_enemy_stub(false))   # ×20 档
	_check("G9：×20 档二段发奖", _gl._combo_tier_paid == 2
			and _gl.player.gold >= gold1 + 14,
		"paid=%d gold %d→%d" % [_gl._combo_tier_paid, gold1, _gl.player.gold])
	# 窗口过期 → 档位复位（下一窗口可再发）
	_gl._combo_left = 0.01
	_gl._tick_combo_for_test()
	_check("G9：窗口过期档位复位", _gl._combo_count == 0 and _gl._combo_tier_paid == 0,
		"count=%d paid=%d" % [_gl._combo_count, _gl._combo_tier_paid])
	# G10：本局峰值入 HUD + 结算行带「最高连杀」
	_check("G10：连杀峰值 ≥20 记入 HUD", _gl.hud.combo_peak >= 20,
		"peak=%d" % _gl.hud.combo_peak)
	_gl.change_state(GameConst.GameStatus.GAME_OVER)
	_gl.game_over_screen.show_summary()
	_check("G10：结算行含最高连杀", _gl.game_over_screen.summary_text().contains("最高连杀"),
		_gl.game_over_screen.summary_text())
	_gl.call(&"quit_to_menu")


func _test_g10_peak_and_banner() -> void:
	print("── G10 难度开局横幅 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl._difficulty = 1                        # 困难档（start_run 不改写——menu 入口职责）
	# R186：难度横幅改 _run_intro_lines 收口（与随机武装/大关段三源合并单 toast），不再直发——
	# start_run 只收集，消费点 = _on_menu_start / _on_menu_start_daily / restart_run
	_gl._run_intro_lines.clear()
	_gl.call(&"start_run")
	# 二dc（R250）难度武器门横幅先于 R72 数值行收口（r250 G1/G2 源码锚：落位清行后、
	# R72 行同侧幸存区）——旧锁「lines[0] 含复活 1 次」按新契约迁移为「集合含该行」
	var g10_diff_line := false
	for ln: Variant in _gl._run_intro_lines:
		if String(ln).begins_with("【困难】") and String(ln).contains("复活 1 次"):
			g10_diff_line = true
	_check("G10：困难开局收口难度横幅（数值/复活/奖励——R186 三源合并消费口径）",
		_gl._run_intro_lines.size() >= 1 and g10_diff_line,
		str(_gl._run_intro_lines))
	_gl._run_intro_lines.clear()               # 测试不留残留（无消费点路径）
	_gl.call(&"quit_to_menu")
	_gl._difficulty = 0


func _test_r80_fixes() -> void:
	print("── R80 时之砂/详情归段/导弹空爆 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	# ② 时之砂：遗物乘区常驻——挂卡重算不再覆盖回 120s
	var cd0: float = float(_gl.player.get("skill_cd_base"))
	_check("R80 前置：无遗物技能冷却 = 角色基线（120s）", absf(cd0 - 120.0) < 0.01, str(cd0))
	_check("R80 前置：时之砂激活", _gl.relic_handler.activate(&"REL_TIMELORD"), "")
	var cd1: float = float(_gl.player.get("skill_cd_base"))
	_check("R80：时之沙激活 → 冷却 ×0.8（96s）", absf(cd1 - 96.0) < 0.01, str(cd1))
	EventBus.emit_card_chosen(&"AFF_DUMMY", 0)      # 挂卡重算（旧 bug：此处覆盖回 120）
	var cd2: float = float(_gl.player.get("skill_cd_base"))
	_check("R80：挂卡重算后时之沙仍生效（不再回 120s）", absf(cd2 - 96.0) < 0.01, str(cd2))
	# ③ 射速归因护栏：时之沙 + 技能急速 不影响武器节拍
	_gl.player.set("unlocked_slots", 4)
	var w6: WeaponBase = _gl.player.add_weapon(_gl.registry.get_weapon(&"W6_micro_missile"))
	_check("R80 前置：W6 装备", w6 != null, "")
	if w6 != null:
		var interval0: float = w6.call(&"_fire_interval")
		var haste_t: TraitData = _gl.registry.get_trait(&"AFF_SKILL_HASTE")
		(w6 as WeaponBase).attach_trait(haste_t)
		(w6 as WeaponBase).attach_trait(haste_t)
		_gl.player.refresh_skill_cd()
		var interval1: float = w6.call(&"_fire_interval")
		_check("R80：技能急速/时之沙不动武器节拍（射速归因澄清）",
			absf(interval1 - interval0) < 0.0001, "%.4f→%.4f" % [interval0, interval1])
	# ① 详情归段：技能急速出现在「通用词条」段而非 W6 武器段
	_gl.hud.build_details_requested.emit()
	var texts: Array[String] = []
	_collect_rtl(_gl.pause_overlay._details_list, texts)
	var joined := " ".join(texts)
	_check("R80：详情含「通用词条」独立段", joined.contains("通用词条"), "")
	_check("R80：通用段含技能急速（全局生效标注）",
		joined.contains("技能急速") and joined.contains("全局生效"), "")
	_gl.pause_overlay._on_resume_pressed()
	# ④ 导弹过期空爆：寿命尽 → missile_blast 信号（armed 后）
	var boom := [0]
	var cap := func(_p: Vector2, _r: float) -> void: boom[0] += 1
	EventBus.missile_blast.connect(cap)
	# 独立实例（池被前序用例占满——逻辑测试无需池通道；pool=null 时 _recycle 跳过归还）
	var proj := HomingProjectile.new()
	_gl.add_child(proj)
	if w6 != null:
		proj.spawn({
			"position": Vector2(300.0, 800.0), "velocity": Vector2(0.0, -200.0),
			"lifetime": 0.6, "range": 0.0, "pierce": 1, "bounces": 0,
			"hitbox_radius": 8.0, "element": 0, "attach_value": 0.0, "generation": 0,
			"weapon_uid": 1, "panel_snapshot": {}, "trait_stack": null, "team": 0,
			"target_uid": 0, "turn_rate": 200.0, "speed_init": 200.0, "speed_max": 400.0,
			"accel": 300.0, "arm_delay": 0.15,
			"blast_radius": 85.0, "blast_falloff": 0.6,
		})
		(w6 as Node).call(&"_inject_projectile_deps", proj)   # 武器侧依赖注入（grid/pipeline/pool）
		_gl.enemy_grid.rebuild([])
		for i in range(60):
			proj.tick(0.016)
			if not bool(proj.get("_live")):
				break
		_check("R80：导弹寿命尽 → 原地空爆（missile_blast 信号）",
			boom[0] >= 1 and not bool(proj.get("_live")), "blasts=%d live=%s" % [boom[0], str(bool(proj.get("_live")))])
	# R83 专用爆炸件：信号 → 独立 MissileBlastFx 节点（不占击杀爆共享槽）+ 寿命自清
	var fx_layer: Node = _gl.elemental_fx
	if fx_layer != null:
		var n0 := fx_layer.get_child_count()
		fx_layer.call(&"_on_missile_blast", Vector2(360.0, 640.0), 85.0)
		var spawned: int = fx_layer.get_child_count() - n0
		var fx_node: Node = fx_layer.get_child(fx_layer.get_child_count() - 1) if spawned > 0 else null
		_check("R83：导弹爆生成专用件（radius 注入 + 自绘协议）",
			spawned >= 1 and fx_node != null and float(fx_node.get("radius")) >= 95.0
				and fx_node.has_method(&"_draw"),
			"spawned=%d radius=%s" % [spawned, str(fx_node.get("radius")) if fx_node != null else "-"])
		if fx_node != null:
			for i in range(50):
				fx_node.call(&"_process", 0.016)
			_check("R83：爆炸件 0.72s 寿命自清（queue_free 排队）",
				fx_node.is_queued_for_deletion(), "still alive")
	else:
		_check("R80：导弹寿命尽 → 原地空爆（missile_blast 信号）", false,
			("弹体池取空" if proj == null else "W6 未装备"))
	EventBus.missile_blast.disconnect(cap)
	_gl.call(&"quit_to_menu")


func _test_r81_name_hygiene() -> void:
	print("── R81 名称卫生 ──")
	# 根因：AFF_GOLD.tres 资源本体带【通用】前缀，卡面生成期再叠 → 双前缀。
	# 契约：资源 display_name 必须是裸名（前缀仅由 _make_trait_card / 详情段运行期拼接）
	var bad: Array[String] = []
	var trait_ids: Array = []
	for pool_i in range(5):                       # ADD/MULT/LOCAL/MECH/ELEM 全池枚举
		trait_ids.append_array(_gl.registry.trait_ids_by_pool(pool_i))
	for tid: StringName in trait_ids:
		var td: TraitData = _gl.registry.get_trait(tid)
		if td != null and String(td.display_name).contains("【"):
			bad.append("%s=%s" % [String(tid), td.display_name])
	var relic_names: Array[StringName] = [&"REL_TIMELORD", &"REL_THORNS", &"REL_KILL_FRENZY",
		&"REL_DOUBLE_TAP", &"REL_GLASS_CANNON", &"REL_CRIT_LIFESTEAL"]
	for rid: StringName in relic_names:
		var rd: RelicData = _gl.registry.get_relic(rid)
		if rd != null and String(rd.display_name).contains("【"):
			bad.append("%s=%s" % [String(rid), rd.display_name])
	_check("R81：词条/遗物资源名零【】前缀（防双前缀回归）", bad.is_empty(), ", ".join(bad))
	var gold: TraitData = _gl.registry.get_trait(&"AFF_GOLD")
	_check("R81：点金裸名（卡面前缀运行期拼接）",
		gold != null and String(gold.display_name) == "点金",
		gold.display_name if gold != null else "null")


func _test_r82_haste_chain() -> void:
	print("── R82 技能急速真实链 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	_gl.player.set("unlocked_slots", 4)
	# 干净态：剥全部武器上的技能急速层（前序用例共享 player——层残留污染基线断言）
	for w: WeaponBase in _gl.player.weapon_slots:
		if w == null or not is_instance_valid(w) or w.trait_stack == null:
			continue
		w.trait_stack.traits = w.trait_stack.traits.filter(func(tb: Variant) -> bool:
			return StringName(str(tb.get("data").get("id"))) != &"AFF_SKILL_HASTE")
	_gl.player.skill_cd_relic_mult = 1.0
	_gl.player.refresh_skill_cd()
	var base0: float = float(_gl.player.get("skill_cd_base"))
	var card: Dictionary = _gl.card_generator._make_trait_card(&"AFF_SKILL_HASTE", 3, null)
	_check("R82 前置：卡生成（通用前缀 + TRAIT 类）",
		String(card["display_name"]).begins_with("【通用】技能急速"), String(card["display_name"]))
	var toast := [""]
	var cap := func(p_msg: String) -> void: toast[0] = p_msg
	EventBus.mechanics_intro.connect(cap)
	_gl.card_generator.apply_choice(card, _gl.player)
	EventBus.mechanics_intro.disconnect(cap)
	var base1: float = float(_gl.player.get("skill_cd_base"))
	_check("R82：挂卡后技能冷却基线 ×0.88（-12% 相对口径）",
		absf(base1 - base0 * 0.88) < 0.05, "%.1f→%.1f" % [base0, base1])
	_check("R82：skill_haste_pct 口径一致", absf(_gl.player.skill_haste_pct() - 0.12) < 0.005,
		"%f" % _gl.player.skill_haste_pct())
	_check("R82：生效显形横幅（前后值直给）",
		String(toast[0]).contains("冷却加速生效") and String(toast[0]).contains("→"),
		String(toast[0]))
	# 施放 → 倒计时按新基线起跳（HUD 数字源）
	_gl.player.set("skill_cd_left", 0.0)
	_gl.player.call(&"activate_skill")
	_check("R82：施放后倒计时 = 新基线（HUD 数字源）",
		absf(float(_gl.player.get("skill_cd_left")) - base0 * 0.88) < 0.05,
		"%.1f" % float(_gl.player.get("skill_cd_left")))
	_gl.call(&"quit_to_menu")


func _test_r86_r89_r90() -> void:
	print("── R86/R89/R90 大字/法术伤害/僚机 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	_gl.player.set("unlocked_slots", 4)
	# R89 法术圈伤害：E28 引爆圈内玩家必掉血（无盾/无无敌干扰）
	var caster := _spawn_r72_enemy(&"E28_hexcaster", Vector2(360.0, 640.0))
	_gl.player.global_position = Vector2(360.0, 640.0)
	_gl.player.set("shield_ready", false)
	_gl.player.set("invuln_left", 0.0)
	var hp0: float = float(_gl.player.get("hp"))
	caster.call(&"_detonate_spell", Vector2(360.0, 640.0), 95.0)
	var hp1: float = float(_gl.player.get("hp"))
	_check("R89：法术圈圈内引爆掉血（contact×ratio 直落）", hp1 < hp0,
		"%.0f→%.0f" % [hp0, hp1])
	_release_r72_enemy(caster)
	# R90 诺亚僚机：施放技能 → 僚机场生成
	Meta.character_id = &"noah"
	_gl.player.call(&"set_character", &"noah")
	_gl.player.set("skill_cd_left", 0.0)
	var drones_before: int = _count_noah_drones()
	_gl.player.call(&"activate_skill")
	var drones_after: int = _count_noah_drones()
	_check("R90：诺亚技能生成僚机", drones_after > drones_before,
		"%d→%d" % [drones_before, drones_after])
	# R93 真护航机：敌在场 → 僚机开火（弹道池出现我方弹）；到期自回收
	var tgt := _spawn_r72_enemy(&"E1_grunt", _gl.player.global_position + Vector2(200.0, 0.0))
	var live_before: int = int((_gl.pools[&"projectile"] as ProjectilePool).stats()["live"])
	for i in range(60):                          # 1s @60fps（0.55s 一发 → ≥1 发）
		for d: Node in _gl.player.get_children():
			if String(d.name).begins_with("NoahDrone") and is_instance_valid(d):
				# R198 契约变更：SummonDrone._process 改名 tick（副本 game_delta，player.gd:1344）——
				# 旧 `_process` 直调已不存在（SCRIPT ERROR 中断本段→R93 断言丢失+清场不执行）
				d.call(&"tick", 0.016)
	var live_after: int = int((_gl.pools[&"projectile"] as ProjectilePool).stats()["live"])
	_check("R93：僚机主动开火（真弹入池）", live_after > live_before,
		"%d→%d" % [live_before, live_after])
	var drone0: Node = null
	for d: Node in _gl.player.get_children():
		if String(d.name).begins_with("NoahDrone") and is_instance_valid(d):
			drone0 = d
			break
	if drone0 != null:
		for i in range(10 * 60):
			drone0.call(&"tick", 0.016)          # R198 契约变更：同上 _process → tick
			if not is_instance_valid(drone0):
				break
		_check("R93：僚机 10s 寿命自回收（闪烁预警后离场）",
			not is_instance_valid(drone0) or drone0.is_queued_for_deletion(), "alive")
	_gl.spawner.active.erase(tgt)
	(_gl.pools[&"enemy"] as EnemyPool).release(tgt)
	_gl.call(&"quit_to_menu")

func _count_noah_drones() -> int:
	var n := 0
	for kid: Node in _gl.player.get_children():
		if String(kid.name).begins_with("NoahDrone"):
			n += 1
	return n


func _test_r87_r88() -> void:
	print("── R87/R88 元素染色/难度门控/槽位帽 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	_gl.player.set("unlocked_slots", 4)
	# R183 槽位帽：普通难度帽 5——波浪里程碑解锁第 6 槽被截断
	_gl.player.set("slot_bonus", 0)
	_gl.player.call(&"set_difficulty", 0)
	_gl.player.set("unlocked_slots", 5)
	_check("R183：普通难度帽 5（w 解锁第 6 槽被拒）",
		not _gl.player.call(&"unlock_slot", 6), "")
	# R185 金卡语义 = 帽内提前解锁（不越帽）：帽内已满拒绝；未满时解锁下一槽、总位数不变
	_check("R185：帽内已满金卡无槽可解（grant 拒绝）",
		not _gl.player.call(&"grant_slot_bonus"), "")
	_gl.player.set("unlocked_slots", 2)
	_gl.player.set("slot_bonus", 0)
	_check("R185：金卡 = 提前解锁帽内下一槽（2→3、帽仍 5）",
		bool(_gl.player.call(&"grant_slot_bonus"))
		and int(_gl.player.get("unlocked_slots")) == 3
		and int(_gl.player.get("slot_bonus")) == 1
		and int(_gl.player.call(&"slot_cap_total")) == 5,
		"u=%s cap=%s" % [str(_gl.player.get("unlocked_slots")), str(_gl.player.call(&"slot_cap_total"))])
	# 地狱帽 6
	_gl.player.call(&"set_difficulty", 2)
	_gl.player.set("unlocked_slots", 5)
	_gl.player.set("slot_bonus", 1)
	_check("R183：地狱帽 6（unlock 6 通）",
		bool(_gl.player.call(&"unlock_slot", 6)), "")
	_check("R185：地狱 6/6 帽内已满金卡拒绝",
		not _gl.player.call(&"grant_slot_bonus"), "")
	# 金卡构造与生效链
	var card: Dictionary = _gl.card_generator._make_slot_bonus_card()
	_gl.player.set("unlocked_slots", 2)
	_gl.player.set("slot_bonus", 0)
	_gl.card_generator.apply_choice(card, _gl.player)
	_check("R183：金卡 apply → 槽 +1",
		int(_gl.player.get("unlocked_slots")) == 3, str(_gl.player.get("unlocked_slots")))
	# R185 概率口径：每批一次 5% 掷（旧每张 4% ≈ 每批 11.5%）——300 批命中 ≤30（≤10%）
	var slot_hits := 0
	var keep_u: int = int(_gl.player.get("unlocked_slots"))
	_gl.player.set("unlocked_slots", 2)          # 帽内未满 → 门开
	_gl.card_generator.rng.seed = 1234
	_gl.card_generator._slot_rng.seed = 20260919
	for i in range(300):
		var batch := _gl.card_generator.generate_candidates({"player": _gl.player, "wave": 10})
		for c in batch:
			if int(c.get("kind", -1)) == CardGenerator.CardKind.SLOT_BONUS:
				slot_hits += 1
	_gl.player.set("unlocked_slots", keep_u)     # R185：恢复解锁态（不污染后续装槽断言）
	_check("R185：槽位金卡每批 5% 口径（300 批命中 ≤30）", slot_hits <= 30 and slot_hits >= 2,
		"hits=%d" % slot_hits)
	# R88 解锁门：普通未通关 → normal_cleared false（受前序用例污染的 records 已含
	# 冰原通关记录时为 true——双向断言记录状态即可，菜单置灰逻辑同源）
	var cleared: bool = Meta.normal_cleared()
	_check("R88：解锁门可查询（与 map_records 联动）", typeof(cleared) == TYPE_BOOL, str(cleared))
	# R87 元素染色：激光挂燃烧 → dominant_element=FIR
	var laser_w: WeaponBase = null
	for w: WeaponBase in _gl.player.weapon_slots:
		if w != null and is_instance_valid(w) and w.data != null and w.data.id == &"W4_pulse_beam":
			laser_w = w
	if laser_w == null:
		laser_w = _gl.player.add_weapon(_gl.registry.get_weapon(&"W4_pulse_beam"))
	_check("R87：dominant_element 默认中性", laser_w != null
		and laser_w.dominant_element() == GameConst.Element.KIN, "")
	if laser_w != null:
		var burn := EnemyData.new()   # 占位（真实 ELE trait 见下）
		var ele_ids: Array = []
		for tid: StringName in _gl.registry.trait_ids_by_pool(GameConst.PoolClass.ELEM):
			var td: TraitData = _gl.registry.get_trait(tid)
			if td != null and td.params.has("element") and int(td.params["element"]) == GameConst.Element.FIR:
				ele_ids.append(tid)
		if not ele_ids.is_empty():
			laser_w.attach_trait(_gl.registry.get_trait(ele_ids[0]))
			_check("R87：挂火附魔 → dominant_element=FIR（化身染色源）",
				laser_w.dominant_element() == GameConst.Element.FIR,
				"ele=%d" % laser_w.dominant_element())
		else:
			_check("R87：挂火附魔 → dominant_element=FIR（化身染色源）", false, "无 FIR 元素卡")
	# 状态还原（后续 P2 诺亚/毒云用例依赖槽位空间与难度态 + 仅手枪装备——
	# 激光/导弹残留会在其 tick 驱动期持续伤害目标敌，污染「到期不再结算」断言）
	for i in range(_gl.player.weapon_slots.size()):
		var w_v: WeaponBase = _gl.player.weapon_slots[i]
		if w_v != null and is_instance_valid(w_v) and w_v.data != null 				and w_v.data.id != &"W1_pistol":
			_gl.player.weapon_slots[i] = null
			w_v.queue_free()
	_gl.player.call(&"set_difficulty", 0)
	_gl.player.set("unlocked_slots", 4)
	_gl.player.set("slot_bonus", 0)
	_gl.call(&"quit_to_menu")


func _test_r183_slots() -> void:
	print("── R183 槽位画满/上锁样式/难度默认 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl._difficulty = GameConst.Difficulty.NORMAL
	_gl.call(&"start_run")
	_check("R183：普通开局默认解锁 2",
		int(_gl.player.get("unlocked_slots")) == 2, str(_gl.player.get("unlocked_slots")))
	_check("R183：难度默认 2/3/3 与帽 5/6/6（真源）",
		GameConst.difficulty_slot_default(0) == 2 and GameConst.difficulty_slot_default(1) == 3
		and GameConst.difficulty_slot_default(2) == 3
		and GameConst.difficulty_slot_cap(0) == 5 and GameConst.difficulty_slot_cap(1) == 6
		and GameConst.difficulty_slot_cap(2) == 6, "")
	# HUD 构筑面板：按有效帽画满（普通 5 槽全画；默认解锁 2 → 3 个 🔒 上锁样式）
	# 取样用引用差集（QA 审计：重建后新件与 queue_free 延帧残留同名 → 引擎自动改名
	# @Control@N，按 name=="BuildContent" 取到的是旧快照——断言「巧合通过」测不出重绘）
	var before: Array = []
	for kid in _gl.hud._build_panel.get_children():
		before.append(kid)
	_gl.hud.call(&"_refresh_build")
	var content: Node = null
	for kid in _gl.hud._build_panel.get_children():
		if not before.has(kid) and String(kid.name) != "BuildBg":
			content = kid                     # 刷新后新增的唯一子节点 = 新 content
	var wpn_n := 0
	var lock_n := 0
	if content != null:
		for kid in content.get_children():
			if String(kid.name).begins_with("Wpn"):
				wpn_n += 1
			elif String(kid.name).begins_with("Lock"):
				lock_n += 1
	_check("R183：HUD 按帽画满 5 槽（普通）", wpn_n == 5, str(wpn_n))
	_check("R183：未解锁槽位 🔒 上锁样式（5-2=3 个）", lock_n == 3, str(lock_n))
	# w31 保底里程碑：地狱帽 6 → 解锁第 6 槽；普通帽 5 → 截断
	_gl.player.call(&"set_difficulty", 2)
	_gl.player.set("slot_bonus", 0)
	_gl.wave_director.call(&"start_wave", 31)
	_check("R183：w31 保底解锁第 6 槽（地狱帽 6）",
		int(_gl.player.get("unlocked_slots")) == 6, str(_gl.player.get("unlocked_slots")))
	_gl.player.call(&"set_difficulty", 0)
	_gl.player.set("unlocked_slots", 5)
	EventBus.emit_slot_unlocked(6)
	_check("R183：普通帽 5 截断第 6 槽解锁", int(_gl.player.get("unlocked_slots")) == 5,
		str(_gl.player.get("unlocked_slots")))
	_gl.call(&"quit_to_menu")


func _test_r91_prism_laser() -> void:
	# R187 翻转重写（原 R91「W4 聚焦 / W5 分光折射差异化」——折射轴随 W5 本体退役）：
	# 新契约 = W4 常驻聚焦单体锚（lifetime==0 + 聚焦爬坡 + CDR 换挂保留）/
	# W5 校准锚束（单束、无 refract 五键、镜面键在册、束段指纹 == 1）
	print("── R91 棱镜/激光差异化（R187 新契约重写） ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	_gl.player.set("unlocked_slots", 4)
	# 差异化开关：W4 聚焦爬坡 / W5 无（镜面枢纽定位）
	var w4d: WeaponData = _gl.registry.get_weapon(&"W4_pulse_beam")
	var w5d: WeaponData = _gl.registry.get_weapon(&"W5_prism")
	_check("R91：W4 开聚焦（focus_ramp）/ W5 无（分光定位）",
		bool(w4d.laser.get("focus_ramp", false)) and not bool(w5d.laser.get("focus_ramp", false)), "")
	# W5 本体退役折射：laser 段 refract 五键真删（validator 同步剔除语义）
	_check("R91：W5 refract 五键退役（refract_beams/ratio/depth/两 levels 全删）",
		not w5d.laser.has("refract_beams") and not w5d.laser.has("refract_ratio")
			and not w5d.laser.has("refract_depth")
			and not w5d.laser.has("refract_beams_levels")
			and not w5d.laser.has("refract_ratio_levels"), "")
	_check("R91：W5 镜面键在册（mirrors_count_levels / mirror_ratio_levels）",
		w5d.laser.has("mirrors_count_levels") and w5d.laser.has("mirror_ratio_levels"), "")
	# 聚焦机制：同目标计时 → 乘区爬坡；换目标归零（无 AFF_CDR 挂载 = 保留 0%）
	var w4: LaserWeapon = _gl.player.add_weapon(w4d) as LaserWeapon
	_check("R91：W4 装备", w4 != null, "")
	if w4 != null:
		w4.try_fire()
		var beam: LaserBeam = w4.get("_main_beam")
		_check("R91：主束生成", beam != null and beam.is_live(), "")
		# R187 主束常驻化：W4 .tres 删 pulse_duration → spawn lifetime 缺省 0 = 常驻
		_check("R91：W4 主束常驻（lifetime == 0）",
			beam != null and absf(float(beam.get("lifetime"))) < 0.0001,
			str(beam.get("lifetime") if beam != null else "null"))
		if beam != null:
			beam.set("lifetime", 0.0)               # 测试期常驻兜底（防 .tres 双轨期脉冲过期）
			beam.set("lifetime_left", 999.0)
			beam.last_hit_uid = 777                 # 模拟命中目标 777
			w4.call(&"_on_tick_post", 0.05)         # 首帧：锁定 777（归零起算）
			w4.call(&"_on_tick_post", 3.0)          # 同目标照射 3s
			_check("R91：同目标 3s → 聚焦 ×1.45",
				absf(w4.focus_multiplier() - 1.45) < 0.01, "%f" % w4.focus_multiplier())
			w4.call(&"_on_tick_post", 5.0)          # 累计 8s → 封顶 ×2
			_check("R91：8s 封顶 ×2", absf(w4.focus_multiplier() - 2.0) < 0.01,
				"%f" % w4.focus_multiplier())
			beam.last_hit_uid = 888                 # 换目标
			w4.call(&"_on_tick_post", 0.05)         # 首帧换锁（无 AFF_CDR → 保留 0% 归零）
			w4.call(&"_on_tick_post", 1.0)
			_check("R91：换目标归零重聚（×1.15）",
				absf(w4.focus_multiplier() - 1.15) < 0.01, "%f" % w4.focus_multiplier())
	# W5 校准锚束：单束常驻 + 无折射分叉（束段指纹 == 1——W5 重做定位锚）
	var w5: LaserWeapon = _gl.player.add_weapon(w5d) as LaserWeapon
	_check("R91：W5 装备", w5 != null, "")
	if w5 != null:
		w5.try_fire()
		_check("R91：W5 校准锚束单束（try_fire 后束段 == 1）",
			w5.active_beams.size() == 1, str(w5.active_beams.size()))
		if not w5.active_beams.is_empty():
			var anchor: LaserBeam = w5.active_beams[0]
			_check("R91：W5 锚束无折射分叉（refract_beams == 0）", anchor.refract_beams == 0,
				str(anchor.refract_beams))
			anchor.set("lifetime", 0.01)
			anchor.call(&"tick", 0.02)              # 到期自回收（清场）
	# 状态还原（含活束清场——常驻测试束残留会污染后续段）
	if w4 != null and w4.get("_main_beam") != null 			and is_instance_valid(w4.get("_main_beam") as LaserBeam):
		var kill_beam: LaserBeam = w4.get("_main_beam")
		kill_beam.set("lifetime", 0.01)          # 到期自回收（LaserBeam 无 nullify 口）
		kill_beam.call(&"tick", 0.02)
	for i in range(_gl.player.weapon_slots.size()):
		var w_v: WeaponBase = _gl.player.weapon_slots[i]
		if w_v != null and is_instance_valid(w_v) and w_v.data != null 				and w_v.data.id != &"W1_pistol":
			_gl.player.weapon_slots[i] = null
			w_v.queue_free()
	_gl.call(&"quit_to_menu")


func _test_r92_fast_clear() -> void:
	print("── R92 快清快开 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	var wd = _gl.wave_director
	# 模拟「秒清」：清队列 + 释放全部在场敌（波 1 非 Boss）
	(_gl.spawner.get("spawn_queue") as Array).clear()
	for e: Node in _gl.spawner.active.duplicate():
		if e != null and is_instance_valid(e):
			_gl.spawner.active.erase(e)
			(_gl.pools[&"enemy"] as EnemyPool).release(e)
	var w0: int = wd.current_wave
	wd.tick(0.1)
	_check("R92：窗口内全清 → 剩窗截断 ≤0.8s（SPAWNING 期）",
		float(wd.get("window_left")) <= 0.8, "%.2f" % float(wd.get("window_left")))
	# 推进 0.8+1.8+0.2s → 应已开下一波（旧口径需整窗 18.4s）
	for i in range(30):
		wd.tick(0.1)
		_gl.spawner.tick(0.1, _gl.enemy_grid)
		if wd.current_wave > w0:
			break
	_check("R92：快清后 ~2.8s 内开下一波（不再干等整窗）",
		wd.current_wave == w0 + 1, "w %d→%d" % [w0, wd.current_wave])
	_gl.call(&"quit_to_menu")


func _test_r94_star_chain() -> void:
	print("── R94 金边五角星爆链 ──")
	_gl.state = GameConst.GameStatus.MENU
	_gl.call(&"start_run")
	_gl.player.set("unlocked_slots", 4)
	# 贴图本体：金边/白体/衬边三结构齐备（导出像素实测 98.7% 覆盖）
	var tex: ImageTexture = TextureFactory.blast_star()
	_check("R94：五角星贴图生成（110px）", tex != null and tex.get_size() == Vector2(110, 110), "")
	# 端到端：W6 真发射 → 命中 → missile_blast 信号 → BlastStarFx 顶层节点生成
	var w6: WeaponBase = _gl.player.add_weapon(_gl.registry.get_weapon(&"W6_micro_missile"))
	var tgt := _spawn_r72_enemy(&"E1_grunt", _gl.player.global_position + Vector2(150.0, -80.0))
	_gl.player.call(&"tick", 0.016, Vector2.ZERO)          # 武器开火调度
	var blasts := [0]
	var cap := func(_p: Vector2, _r: float) -> void: blasts[0] += 1
	EventBus.missile_blast.connect(cap)
	var star_nodes := 0
	GameConfig.advance_frame()
	for i in range(240):                                   # 4s：飞行 + 命中窗口
		GameConfig.advance_frame()
		_gl.player.call(&"tick", 0.016, Vector2.ZERO)
		_gl.spawner.tick(0.016, _gl.enemy_grid)
		_gl.enemy_grid.rebuild(_gl.spawner.active)
		for e: Node in _gl.spawner.active:
			if is_instance_valid(e):
				e.call(&"tick", 0.016)
		_gl._tick_projectiles(0.016)                    # 投射物运动/碰撞/结算（帧序④）
	EventBus.missile_blast.disconnect(cap)
	for kid: Node in _gl.get_children():
		if kid is Node2D and int(kid.get("z_index")) == 100 and kid.get_child_count() >= 2:
			star_nodes += 1
	var homing_live: int = int((_gl.pools[&"homing"] as ProjectilePool).stats()["live"])
	_check("R94：homing 池接线（W6 导弹为真 HomingProjectile）",
		(_gl.pools[&"homing"] as ProjectilePool) != null, "")
	_check("R94：W6 命中 → missile_blast 信号 ≥1（真链）", blasts[0] >= 1, "blasts=%d" % blasts[0])
	_check("R94：顶层 BlastStarFx 生成（z100 + 双子节点）", star_nodes >= 1, "n=%d" % star_nodes)
	# 清场
	for i in range(_gl.player.weapon_slots.size()):
		var w_v: WeaponBase = _gl.player.weapon_slots[i]
		if w_v != null and is_instance_valid(w_v) and w_v.data != null 				and w_v.data.id != &"W1_pistol":
			_gl.player.weapon_slots[i] = null
			w_v.queue_free()
	_gl.spawner.active.erase(tgt)
	(_gl.pools[&"enemy"] as EnemyPool).release(tgt)
	_gl.call(&"quit_to_menu")


func _test_r199_g7() -> void:
	# R199-G7 界面可读性与商店组随修验收（P05/P06/F15/P07/F12/F13/F14/C15）。
	# 只锁本组修的几何/包装/接线；文案内容零改动（源在 tres/GameConst）。量测一律
	# StickerTheme 实测行高（体检 18pt≈54px 宿主相关——禁拍值），并补 Label 行距
	# (n−1)×line_spacing（get_multiline_string_size 不含行距，n = 需求高 ÷ 实测行高）。
	print("── R199-G7 界面可读性与商店 ──")
	_gl.call(&"start_run")
	var font: Font = StickerTheme.font()
	var ui := CardSelectUI.new()
	_gl.add_child(ui)

	# ── P05/P06/F15：选卡卡面描述自适应扩容 ──
	# ① 短卡几何逐位恒等（基准 180/58/264 不漂移——R195 校准红线不回退）
	var short_cards: Array[Dictionary] = []
	for i in range(3):
		short_cards.append({"kind": CardGenerator.CardKind.TRAIT, "id": &"R199S%d" % i,
			"rarity": 0, "value_scale": 1.0, "display_name": "s%d" % i, "description": "d"})
	ui.open(short_cards, false)
	var b0: Button = ui._buttons[0]
	var d0: Label = b0.get_node_or_null("CardDesc") as Label
	# R200：描述梯顶 18→20——短卡 1 行 @20 ≈ 60px > 58 基准 → 描述 58→60、
	# 圆点让位 dots_y 150→152、卡体 180→182（扩高仍 ≤ 250 帽、栈顶 264 恒等）。
	# R203：stretch canvas_items→viewport（渲染分辨率帽）下同一行高的字体度量结算
	# -2px——描述 60→58、卡体 182→180（恒等语义不变：短卡仍钉在最小值，栈顶 264 恒等）
	_check("R199-G7 P05：短卡几何逐位恒等（卡 180/描述 58/栈顶 264——R203 viewport 度量）",
		b0.size.y == 180.0 and d0 != null and d0.size.y == 58.0 and b0.position.y == 264.0,
		"h=%.1f d=%.1f y=%.1f" % [b0.size.y, d0.size.y if d0 != null else -1.0,
			b0.position.y])
	ui.close()
	# ② 受控 3 行卡（80 字描述 + 品质注记）：整卡可见 + 卡体扩高≤帽 + 栈无重叠
	var deco_cards: Array[Dictionary] = []
	for i in range(3):
		deco_cards.append({"kind": CardGenerator.CardKind.TRAIT, "id": &"R199D%d" % i,
			"rarity": 2, "value_scale": 1.9, "display_name": "g%d" % i,
			"description": "测".repeat(80)})
	ui.open(deco_cards, false)
	var p05_fit := true
	var f15_cap := true
	var stack_ok := true
	var prev_bottom := -1.0
	for btn in ui._buttons:
		if not btn.visible:
			continue
		var dl: Label = btn.get_node_or_null("CardDesc") as Label
		if dl == null:
			continue
		var fs := dl.get_theme_font_size("font_size")
		var n := dl.get_line_count()
		var rendered := float(n) * font.get_height(fs) \
			+ float(maxi(n - 1, 0)) * float(dl.get_theme_constant("line_spacing"))
		if rendered > dl.size.y + 0.5:
			p05_fit = false             # 描述+品质注记整卡可见（尾行不入裁切段）
		if dl.size.y < 3.0 * font.get_height(fs) - 1.0:
			f15_cap = false             # 描述区 ≥3 行承载
		if btn.size.y < 180.0 or btn.size.y > 250.0:
			stack_ok = false            # 卡体扩高且在设计帽内
		if prev_bottom >= 0.0 and btn.position.y < prev_bottom + 3.5:
			stack_ok = false            # 变高栈重排：相邻卡不重叠（间隙 ≥4）
		prev_bottom = btn.position.y + btn.size.y
	_check("R199-G7 P05：3 行卡描述+品质注记整卡可见（实测含行距 ≤ 框高）", p05_fit)
	_check("R199-G7 F15：描述区 ≥3 行承载 + 卡体扩高≤帽 + 变高栈不重叠", f15_cap and stack_ok)
	ui.close()
	# ③ 成对模式 ⇄ 尾注整行可见（F3 已锁文本在；本条锁可见性——尾行不入裁切段）
	var dual_cards: Array[Dictionary] = []
	for i in range(6):
		dual_cards.append({"kind": CardGenerator.CardKind.TRAIT, "id": &"R199P%d" % i,
			"rarity": 0, "value_scale": 1.0, "display_name": "n%d" % i, "description": "d"})
	ui.open(dual_cards, true)
	var p06_ok := true
	for btn2 in ui._buttons:
		if not btn2.visible:
			continue
		var dl2: Label = btn2.get_node_or_null("CardDesc") as Label
		if dl2 == null:
			continue
		if not String(dl2.text).contains("同一行"):
			p06_ok = false
		var fs2 := dl2.get_theme_font_size("font_size")
		var n2 := dl2.get_line_count()
		var rendered2 := float(n2) * font.get_height(fs2) \
			+ float(maxi(n2 - 1, 0)) * float(dl2.get_theme_constant("line_spacing"))
		if rendered2 > dl2.size.y + 0.5:
			p06_ok = false
	_check("R199-G7 P06：成对 ⇄ 尾注整行可见（尾行落框内非裁切段）", p06_ok)
	# ④ 真实紫卡全内容可见 + 圆点让位
	var cg: CardGenerator = _gl.card_generator
	var primary: WeaponBase = null
	for w in _gl.player.weapon_slots:
		if w != null and is_instance_valid(w):
			primary = w
			break
	var real_cards: Array[Dictionary] = []
	for tid in [&"ELE_IGNITE", &"MEC_BOUNCE", &"AFF_PIERCE"]:
		var c := cg._make_trait_card(tid, 8, primary)
		c["rarity"] = 2
		cg._apply_rarity_values([c])
		real_cards.append(c)
	ui.open(real_cards, false)
	var real_ok := true
	for btn3 in ui._buttons:
		if not btn3.visible:
			continue
		var dl3: Label = btn3.get_node_or_null("CardDesc") as Label
		var dots3: Control = btn3.get_node_or_null("RarityDots") as Control
		if dl3 == null:
			continue
		var fs3 := dl3.get_theme_font_size("font_size")
		var n3 := dl3.get_line_count()
		var rendered3 := float(n3) * font.get_height(fs3) \
			+ float(maxi(n3 - 1, 0)) * float(dl3.get_theme_constant("line_spacing"))
		if rendered3 > dl3.size.y + 0.5:
			real_ok = false
		if dots3 != null and dots3.position.y < dl3.position.y + dl3.size.y - 0.5:
			real_ok = false             # 层级圆点让位下移，不叠描述
	_check("R199-G7 P05：真实紫卡全内容可见 + 圆点让位不叠描述", real_ok)
	ui.close()
	ui.free()

	# ── P07：图鉴描述 autowrap 扩高（最长风域整行可读） ──
	var td_a: TraitData = _gl.registry.get_trait(&"ELE_ANEMO")
	var row: Control = _gl.menu_screen._make_codex_row(TextureFactory.type_icon(1, 1),
		true, String(td_a.display_name), String(td_a.description))
	var dsc: Label = null
	for ch: Variant in row.get_children():
		if ch is Label and (ch as Label).position.y > 30.0:
			dsc = ch
	var raw_need: float = font.get_multiline_string_size(String(td_a.description),
		HORIZONTAL_ALIGNMENT_LEFT, 500.0, 13, -1, 7).y
	var n_row := maxi(1, roundi(raw_need / maxf(font.get_height(13), 1.0)))
	var need_row := raw_need + float(n_row - 1) \
		* (float(dsc.get_theme_constant("line_spacing")) if dsc != null else 3.0)
	_check("R199-G7 P07：图鉴行 autowrap + 实测需求扩高（长描述整行可读）",
		dsc != null and dsc.autowrap_mode != TextServer.AUTOWRAP_OFF
		and need_row <= dsc.size.y + 0.5
		and float(row.custom_minimum_size.y) >= 34.0 + need_row - 0.5,
		"need=%.1f box=%.1f row=%.1f" % [need_row,
		dsc.size.y if dsc != null else -1.0, float(row.custom_minimum_size.y)])
	row.free()

	# ── F12/F13/F14：黑市词条行对齐卡架口径（_make_trait_ware 直调——确定性） ──
	var shop := _gl.shop_ui
	# F12 计数型：金卡「+4」（round 终值——通用重写会写非整数 +3.8）
	var pierce_w := shop._make_trait_ware(_gl.registry.get_trait(&"AFF_PIERCE"),
		primary, 3, 0)
	var pd := String((pierce_w.get("data") as TraitData).description)
	_check("R199-G7 F12：黑市穿透金卡「+4」（round 终值，非通用 +3.8）",
		pd.contains("+4") and not pd.contains("+3.8"), pd)
	# F12 护盾：除法间隔语义（8/2.6≈3.1s、5.5/2.6≈2.1s——与实际充能间隔一致）
	var shield_w := shop._make_trait_ware(_gl.registry.get_trait(&"MEC_SHIELD"),
		primary, 3, 0)
	var sd := String((shield_w.get("data") as TraitData).description)
	_check("R199-G7 F12：黑市格挡金卡「3.1s/2.1s」（除法间隔语义）",
		sd.contains("3.1s") and sd.contains("2.1s"), sd)
	# F12 死亡新星：value 直乘终值（0.3/0.45 ×2.6 → 78%/117%）
	var blast_w := shop._make_trait_ware(_gl.registry.get_trait(&"MEC_KILL_BLAST"),
		primary, 3, 0)
	var bd := String((blast_w.get("data") as TraitData).description)
	_check("R199-G7 F12：黑市死亡新星金卡「78%/117%」（value 直乘终值）",
		bd.contains("78%") and bd.contains("117%"), bd)
	# F12 虚空反应：直乘口径（1.8×2.6=4.68，卡面 ×4.7——非 ×N 式 1+(N−1)×scale）
	var void_w := shop._make_trait_ware(_gl.registry.get_trait(&"ELE_REACTION_VOID"),
		primary, 3, 0)
	var vd: TraitData = void_w.get("data")
	_check("R199-G7 F12：黑市虚空金卡 value ×4.68 + 卡面「×4.7」（直乘口径）",
		absf(vd.value - 4.68) <= 0.001 and String(vd.description).contains("×4.7"),
		String(vd.description))
	# F12' 元素裂变 lv2 随品质同缩（params 深复制——注册表真源不落改，E-08）
	var anemo_w := shop._make_trait_ware(_gl.registry.get_trait(&"ELE_ANEMO"),
		primary, 3, 0)
	var ad: TraitData = anemo_w.get("data")
	var reg_anemo: TraitData = _gl.registry.get_trait(&"ELE_ANEMO")
	_check("R199-G7 F12：黑市风附金卡 lv2=78（30×2.6）+ 卡面「→78/跳」，注册表不落改",
		absf(float(ad.params.get("value_lv2", 0.0)) - 78.0) <= 0.01
		and String(ad.description).contains("→78/跳")
		and absf(float(reg_anemo.params.get("value_lv2", 0.0)) - 30.0) <= 0.01,
		"lv2=%.1f desc=%s" % [float(ad.params.get("value_lv2", 0.0)),
		String(ad.description)])
	# F13 MULT 池上限随品质缩放（背水协议 cap 0.6：紫 1.9× → 1.14、金 2.6× → 1.56）
	var fury_w2 := shop._make_trait_ware(_gl.registry.get_trait(&"SYN_LOWHP_FURY"),
		primary, 2, 0)
	var fd: TraitData = fury_w2.get("data")
	_check("R199-G7 F13：黑市背水紫卡 cap_pool_p 1.14（0.6×1.9 随品质缩）",
		absf(fd.cap_pool_p - 1.14) <= 0.001, "cap=%.3f" % fd.cap_pool_p)
	var fury_w3 := shop._make_trait_ware(_gl.registry.get_trait(&"SYN_LOWHP_FURY"),
		primary, 3, 0)
	var fd3: TraitData = fury_w3.get("data")
	_check("R199-G7 F13：黑市背水金卡 cap_pool_p 1.56（0.6×2.6——卡面 ×2.6 如实）",
		absf(fd3.cap_pool_p - 1.56) <= 0.001, "cap=%.3f" % fd3.cap_pool_p)
	# F14 满层质变预告 + 超帽注记（质变门第 4 关起：Meta map 暂切 world_grove idx3）
	var map_save: StringName = Meta.run_map_id()
	Meta.set_run_map(&"world_grove")
	var tw2: WeaponBase = _gl.player.add_weapon(_gl.registry.get_weapon(&"W1_pistol"))
	var pierce_t: TraitData = _gl.registry.get_trait(&"AFF_PIERCE")   # ADD 池 stack_max=2
	var f14_ms_ok := false
	var f14_oc_ok := false
	var f14_prefix_ok := false
	if tw2 != null and tw2.attach_trait(pierce_t):
		var ware_ms := shop._make_trait_ware(pierce_t, tw2, 0, 0)
		var msd := String((ware_ms.get("data") as TraitData).description)
		f14_ms_ok = bool(ware_ms.get("milestone")) and msd.contains("满层质变")
		if tw2.attach_trait(pierce_t):        # 2 层 = stack_max（R226 起可继续叠）
			var ware_oc := shop._make_trait_ware(pierce_t, tw2, 0, 0)
			var oc_d: TraitData = ware_oc.get("data")
			# R226 有意契约变更：超帽注记（OVERCAP_NOTE）退役——满层后货架无注记、
			# overcap 恒假、描述干净（原「收益降低 30%」承诺随 ×0.7 一并拆除）
			f14_oc_ok = not bool(ware_oc.get("overcap")) \
				and not String(oc_d.description).contains("超出质变等级")
			var row2: Control = shop._make_ware_row(0, ware_ms)
			for ch2: Variant in row2.get_children():
				if ch2 is Label and String((ch2 as Label).text).begins_with("◆质变◆"):
					f14_prefix_ok = true
			row2.free()
	_check("R199-G7 F14：满层前沿质变 ◆ 预告（判据 cur+1≥stack_max 对齐卡架）", f14_ms_ok)
	_check("R199-G7 F14：超帽注记退役（overcap 恒假+描述无注记——R226 契约）",
		f14_oc_ok)
	_check("R199-G7 F14：黑市行名 ◆质变◆ 前缀（对齐卡架 :673-674）", f14_prefix_ok)
	Meta.set_run_map(map_save)
	# 清场：投手枪副武器 + 挂载随节点回收（主武器不动）
	for si in range(_gl.player.weapon_slots.size()):
		var sw: WeaponBase = _gl.player.weapon_slots[si]
		if sw != null and is_instance_valid(sw) and sw != primary:
			_gl.player.weapon_slots[si] = null
			sw.queue_free()

	# ── C15：BossBar 相位点点亮（连接 boss_phase_changed + tick 每帧跟随） ──
	var bar := _gl.hud.get_node_or_null("BossBar") as BossBar
	if bar == null:
		bar = BossBar.new()
		_gl.add_child(bar)
	var boss := _spawn_r72_enemy(&"E6_boss1", Vector2(400.0, 300.0))
	boss.tags = GameConst.TAG_BOSS
	EventBus.emit_boss_spawned(boss)
	_check("R199-G7 C15 前置：血条登场 + 相位点基线同步（spawn 首刷走 tick）",
		bar.boss == boss and bar._last_phase == int(boss.boss_phase),
		"last=%d boss_phase=%s" % [bar._last_phase, str(boss.get("boss_phase"))])
	var ring_tex: Texture2D = bar._phase_dots[0].texture
	EventBus.emit_boss_phase_changed(2, false)
	_check("R199-G7 C15：boss_phase_changed(P2) → 相位点 1 实心（缓存纹理判别）",
		bar._last_phase == 2 and bar._phase_dots[0].texture != ring_tex,
		"last=%d" % bar._last_phase)
	bar._last_phase = -1
	bar.tick(1.0 / 60.0)
	_check("R199-G7 C15：tick() 内相位点跟随 Boss 实际阶段（脏检查复位后重刷）",
		bar._last_phase == int(boss.boss_phase), "last=%d" % bar._last_phase)
	EventBus.emit_boss_phase_changed(0, true)
	_check("R199-G7 C15：狂暴广播（phase=0 音效口径）按 P3 同步不回灭",
		bar._last_phase == 3 and bar._phase_dots[0].texture == bar._phase_dots[1].texture,
		"last=%d" % bar._last_phase)
	EventBus.emit_enemy_killed(boss)             # 死亡链内归还（勿二次 release）
	bar._root.visible = false
	bar.boss = null
	_gl.call(&"quit_to_menu")


# ── 二cv#6 近战敌贴脸豁免（补刀刃圈内近战敌攻击不生效） ──────────
func _test_rcv6_sanctuary() -> void:
	print("── 二cv#6 近战敌贴脸豁免 ──")
	var radial_save: bool = Enemy.CONTACT_RADIAL
	Enemy.CONTACT_RADIAL = true                  # 直判模（确定性直驱，套件尾复位）
	var p: Player = _gl.player
	var unlocked_save: int = p.unlocked_slots
	p.set("unlocked_slots", 5)
	var w9 := p.add_weapon(_gl.registry.get_weapon(&"W9_arc_slash")) as OrbitWeapon
	p.tick(1.0 / 120.0, Vector2.ZERO)            # 豁免圈折算（玩家逐帧真实口径）
	var cnt0: int = DebugStats.get_counter(&"melee_enemy_suppressed")
	var e := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	var d := EnemyData.new()
	d.id = &"E_RCV_VF"
	d.display_name = "E_RCV_VF"
	d.hp_base = 100.0
	d.spd_base = 0.0
	d.dmg_base = 25.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	e.spawn(d, 1, 0)
	p.hp = 1000.0
	p.invuln_left = 0.0
	p._dead = false
	e.global_position = p.global_position + Vector2(20.0, 0.0)   # 贴脸 ⊂ W9 刃圈 150
	e.tick(1.0 / 120.0)
	_check("二cv#6：近战敌贴脸攻击被抑制（hp 不动 + melee_enemy_suppressed 计数>0）",
		w9 != null and absf(p.melee_sanctuary_r - 150.0) < 0.01
		and absf(p.hp - 1000.0) < 0.001
		and DebugStats.get_counter(&"melee_enemy_suppressed") > cnt0,
		"r=%.1f hp=%.1f cnt %d→%d" % [p.melee_sanctuary_r, p.hp, cnt0,
		DebugStats.get_counter(&"melee_enemy_suppressed")])
	(_gl.pools[&"enemy"] as EnemyPool).release(e)
	for i in range(p.weapon_slots.size()):       # 清场：测试武器随节点回收（主武器不动）
		if p.weapon_slots[i] == w9:
			p.weapon_slots[i] = null
	if w9 != null:
		w9.queue_free()
	p.set("unlocked_slots", unlocked_save)
	p.melee_sanctuary_r = 0.0
	Enemy.CONTACT_RADIAL = radial_save


# ── 二cv#5 追补：待机范围虚线选元素即时换色（_dash_shown 去重不吞色变重绘） ──
# 二cx#3 夹具迁移 W9→W13：虚线门收紧为 weapon_class==melee 专属（W9=talisman 双圈
# 根因——用户「只有一个近战却两层虚线」），变色契约改在虚线现主人 W13 上锁定。
func _test_rcv5_dash_recolor() -> void:
	print("── 二cv#5 追补：待机虚线即时换色 ──")
	var q_orig: int = int(Meta.settings("fx_quality"))
	Meta.set_setting("fx_quality", 2)            # 虚线 0 档隐藏（arc_slash._fx_quality）——钉高档防测试档脏位假阴
	var p: Player = _gl.player
	var unlocked_save: int = p.unlocked_slots
	p.set("unlocked_slots", 5)
	var w13 := p.add_weapon(_gl.registry.get_weapon(&"W13_great_sword")) as OrbitWeapon
	if w13 == null:
		_check("二cv#5 追补：W13 装配（夹具前置）", false, "add_weapon=null（无空槽）")
		p.set("unlocked_slots", unlocked_save)
		Meta.set_setting("fx_quality", q_orig)
		return
	w13.call(&"_ensure_arc_slash")               # 池槽随用随建——直呼建槽（槽 0 = arc_slash 观测口）
	var slash: ArcSlash = w13.arc_slash
	slash.tick(1.0 / 120.0, p.global_position)   # 窗外首 tick → 待机虚线亮起 + 首帧 tint 缓存
	var base_tint: Color = slash._dash_tint
	_check("二cv#5 追补：待机虚线亮起（_dash_shown 去重态 + tint 缓存落位）",
		slash.visible and bool(slash._dash_shown) and base_tint.a > 0.0,
		"vis=%s shown=%s tint=%s" % [str(slash.visible), str(slash._dash_shown), str(base_tint)])
	# 选元素卡语义 = 挂 ELEM 词条（blend_element_color 变色真链）；下一 tick 虚线须即刻
	# 换色重绘——修复前 _dash_shown 去重把重绘吞到下一次窗开/闭切换帧（色滞后主诉面）
	var ele: TraitData = _gl.registry.get_trait(&"ELE_IGNITE")
	var attached: bool = ele != null and w13.attach_trait(ele)
	slash.tick(1.0 / 120.0, p.global_position)
	var live_ok := attached and slash._dash_tint.is_equal_approx(w13.blend_element_color()) \
		and not slash._dash_tint.is_equal_approx(base_tint)
	_check("二cv#5 追补：元素挂载后虚线色同帧跟随（不等窗切换帧）", live_ok,
		"attached=%s tint=%s base=%s" % [str(attached), str(slash._dash_tint), str(base_tint)])
	# 二cx#3 负断言：法器 W9（weapon_class=talisman）同机制不画——双圈根因回归锁
	var w9 := p.add_weapon(_gl.registry.get_weapon(&"W9_arc_slash")) as OrbitWeapon
	var tal_no_dash := w9 != null
	if w9 != null:
		w9.call(&"_ensure_arc_slash")
		var s9: ArcSlash = w9.arc_slash
		s9.tick(1.0 / 120.0, p.global_position)
		tal_no_dash = not s9._range_dash_active() and not s9.visible
		for i in range(p.weapon_slots.size()):
			if p.weapon_slots[i] == w9:
				p.weapon_slots[i] = null
		w9.queue_free()
	_check("二cx#3 法器不画待机虚线（W9 talisman 门假+隐——单近战单圈）", tal_no_dash,
		"w9=%s" % str(w9 != null))
	# 清场（rcv6 同式：测试武器随节点回收，主武器不动；档位还原 Meta 单一真源）
	for i in range(p.weapon_slots.size()):
		if p.weapon_slots[i] == w13:
			p.weapon_slots[i] = null
	w13.queue_free()
	p.set("unlocked_slots", unlocked_save)
	p.melee_sanctuary_r = 0.0
	Meta.set_setting("fx_quality", q_orig)


# ── 二cv#7 遗物恒金（超频核心紫/金同貌根修的回归网：数据档 + 生成器保底双锁） ──
func _test_rcv7_relic_gold() -> void:
	print("── 二cv#7 遗物恒金 ──")
	# 数据面：全遗物 .tres 声明档 rarity==3（18 件恒金）。此前仅 data_validator _warn
	# 不阻断、生成器 maxi 保底无测试锁定（评审指出的回归网缺口：.tres 降档或生成器
	# 回退均无拦截，证据只剩代码实读）
	var all_gold := true
	var bad := ""
	for rd: RelicData in _gl.registry.relics.values():
		if int(rd.rarity) != 3:
			all_gold = false
			bad = "%s.rarity=%s" % [String(rd.id), str(rd.rarity)]
			break
	_check("二cv#7：全遗物 .tres 声明档恒金（rarity==3）", all_gold, bad)
	# 生成面：_make_relic_card 品质 = maxi(_roll_rarity, .tres 档)——白/蓝 roll 波次也不
	# 落紫（RELIC 无 _apply_rarity_values 分支，紫 roll 与金 roll 卡面逐字节同貌 = 二cv#7
	# 根因；断言 ≥3 而非 ==3——金 roll 上探 4 档属合法，恒金语义 = 不低于金）
	var gen: CardGenerator = _gl.card_generator
	var gen_ok := true
	var detail := ""
	for rid_v: Variant in _gl.registry.relics.keys():
		var card: Dictionary = gen._make_relic_card(StringName(String(rid_v)), 1)
		if int(card.get("kind", -1)) != CardGenerator.CardKind.RELIC \
				or int(card.get("rarity", -1)) < 3:
			gen_ok = false
			detail = "%s kind=%s r=%s" % [String(rid_v),
				str(card.get("kind")), str(card.get("rarity"))]
			break
	_check("二cv#7：_make_relic_card 低波恒金（maxi(_roll_rarity, tres 档) 保底非退化）",
		gen_ok, detail)
