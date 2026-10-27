# tests/qa_r297_survival_cases.gd（R297 用例体——运行时加载）
# 口径（C9 修订构造）：真 GameLoop boot → MENU 静止环境直驱 player.tick/take_contact_damage
# 与敌池夹具；测试角色固定无升华态（不调 enable_sublime，前置断言 _sub_field_left/
# _stomp_barrier/_lurk_stacks 三干扰面全零——排除升华绝对屏障/磐岩护壁/潜影 dash 断影）。
# 覆盖：格挡拆环（格挡后 invuln==0）/橙盾 0.6s 保留语义/帽 3/单盾 10 事件全格挡（令牌
# 2.0/s 不卡 0.5s 最频单盾）/双盾交错 100 事件流（格挡 ≤2.0×30+2 且 HP 净下降）/贴脸
# 豁免核 ×0.6 与 TAG_ELITE 排除/遗物参数锚（汲血 icd 1.5s·战地医师 5%·金钟罩 45s）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const EXPECTED_TOTAL := 21

var tree: SceneTree
var _pass := 0
var _fail := 0
var _failures: Array[String] = []
var _gl: GameLoop = null


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func fail_count() -> int:
	return _fail


func _arm_player(p_hp: float = 10000.0) -> void:
	# 接触/格挡用例净态：满血 + 无敌帧清 + 活体 + 橙盾清 + 令牌满格（r237/rcv 同款扩展）
	var p := _gl.player
	p.hp = p_hp
	p.invuln_left = 0.0
	p._dead = false
	p.temp_shield_stacks = 0
	p.temp_shield_left = 0.0
	p._shield_tokens = 2.0


func _fixture_enemy(p_id: StringName, p_hp: float, p_dmg: float, p_hitbox: float) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.hp_base = p_hp
	d.spd_base = 0.0
	d.dmg_base = p_dmg
	d.exp_base = 1.0
	d.hitbox_r = p_hitbox
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _acquire(p_id: StringName, p_hp: float, p_dmg: float, p_hitbox: float,
		p_tags: int = 0) -> Enemy:
	var enemy := (_gl.pools[&"enemy"] as EnemyPool).acquire()
	enemy.spawn(_fixture_enemy(p_id, p_hp, p_dmg, p_hitbox), 1, p_tags)
	return enemy


func _release(p_enemy: Enemy) -> void:
	(_gl.pools[&"enemy"] as EnemyPool).release(p_enemy)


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
	await _boot_game_loop()
	await tree.process_frame
	await tree.process_frame
	_gl.state = GameConst.GameStatus.MENU             # 静止环境（rcv_sanctuary 同款）
	PerfGovernor.set_process(false)
	GameLoop.SIM_30HZ_ENABLED = false
	GameLoop.sim30_override = -1
	Enemy.CONTACT_RADIAL = true                       # 直判模（cleanup 复位）
	_test_0_preconditions()
	_test_a_block_unloop()
	_test_b_orange_semantics()
	_test_c_single_shield_stream()
	_test_d_dual_shield_stream()
	await _test_e_sanctuary_core()
	_test_f_relic_params()
	_cleanup()
	_check("G2 套件总项数（EXPECTED=%d——R231 假绿教训）" % EXPECTED_TOTAL,
		_pass + _fail + 1 == EXPECTED_TOTAL, "实得 %d" % (_pass + _fail + 1))
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_restore_save()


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


# ═══ 0 前置（无升华三干扰面 + 令牌桶满格） ═══════════════════════
func _test_0_preconditions() -> void:
	print("── 0 前置：boot / 无升华净态 / 令牌桶 ──")
	var p := _gl.player
	_check("0a GameLoop boot 完成（MENU）",
		_gl.boot_ready and _gl.state == GameConst.GameStatus.MENU,
		"boot=%s state=%d" % [str(_gl.boot_ready), _gl.state])
	_check("0b 无升华三干扰面全零（_sub_field/_stomp_barrier/_lurk_stacks）",
		float(p.get("_sub_field_left")) == 0.0 and float(p.get("_stomp_barrier")) == 0.0
			and int(p.get("_lurk_stacks")) == 0,
		"sub=%s barrier=%s lurk=%s" % [str(p.get("_sub_field_left")),
			str(p.get("_stomp_barrier")), str(p.get("_lurk_stacks"))])
	_arm_player()
	_check("0c 令牌桶满格起手（容量 2.0）",
		absf(float(p.get("_shield_tokens")) - 2.0) < 0.001,
		"tokens=%s" % str(p.get("_shield_tokens")))


# ═══ A 格挡拆环（格挡后 invuln==0；受击路径仍 0.6） ═══════════════
func _test_a_block_unloop() -> void:
	print("── A 格挡拆环：格挡不再附赠无敌帧 ──")
	var p := _gl.player
	p._shield_units.clear()
	p.apply_shield_trait(1, {"interval_s": 8.0}, 1.0, 900)   # 白 1 层 8s 单元（首挂即就绪）
	_arm_player()
	var blk0: int = DebugStats.get_counter(&"shield_blocks")
	var hp0: float = p.hp
	p.take_contact_damage(50.0)
	_check("A1 格挡成功：hp 不动 + shield_blocks +1",
		is_equal_approx(p.hp, hp0) and DebugStats.get_counter(&"shield_blocks") == blk0 + 1,
		"hp %.1f→%.1f blk %d→%d" % [hp0, p.hp, blk0, DebugStats.get_counter(&"shield_blocks")])
	_check("A2 格挡后 invuln_left==0（R297 拆「格挡→无敌→回充→再格挡」环）",
		p.invuln_left == 0.0, "invuln=%.3f" % p.invuln_left)
	p._shield_units.clear()
	p.invuln_left = 0.0
	var hp1: float = p.hp
	p.take_contact_damage(50.0)
	_check("A3 受击路径无敌帧保留（hp-50 + invuln==0.6，contact_tick 口径）",
		absf(hp1 - p.hp - 50.0) < 0.01 and absf(p.invuln_left - 0.6) < 0.001,
		"hp %.1f→%.1f invuln=%.3f" % [hp1, p.hp, p.invuln_left])


# ═══ B 橙盾保留语义（消耗时 0.6s）+ 帽 3 ═════════════════════════
func _test_b_orange_semantics() -> void:
	print("── B 橙盾：消耗时 0.6s 无敌帧保留 + 第 4 层被拒 ──")
	var p := _gl.player
	p._shield_units.clear()
	_arm_player()
	p.temp_shield_stacks = 2
	p.temp_shield_left = 10.0
	var ob0: int = DebugStats.get_counter(&"orange_blocks")
	var hp0: float = p.hp
	p.take_contact_damage(30.0)
	_check("B1 橙盾消耗：层-1 + invuln==0.6（保留语义）+ hp 不动",
		p.temp_shield_stacks == 1 and absf(p.invuln_left - 0.6) < 0.001
			and is_equal_approx(p.hp, hp0)
			and DebugStats.get_counter(&"orange_blocks") == ob0 + 1,
		"stacks=%d invuln=%.3f hp %.1f→%.1f" % [p.temp_shield_stacks, p.invuln_left, hp0, p.hp])
	p.temp_shield_stacks = 0
	p.temp_shield_left = 0.0
	p._dodge_frame_stamp = -1
	for i in range(5):
		p._dodge_frame_stamp = -1                 # 手动归零模拟跨帧逐躲
		p._on_mine_dodged(Vector2.ZERO)
	_check("B2 跨帧连躲 5 次钳 3（TEMP_SHIELD_MAX——第 4 层被拒）",
		p.temp_shield_stacks == 3, "stacks=%d" % p.temp_shield_stacks)


# ═══ C 单盾流（10 事件 @0.55s 全格挡——令牌 2.0/s 不卡 0.5s 最频单盾） ═══
func _test_c_single_shield_stream() -> void:
	print("── C 单盾流：interval=0.5s × 10 事件 @0.55s ──")
	var p := _gl.player
	p._shield_units.clear()
	p.apply_shield_trait(1, {"interval_s": 0.5}, 1.0, 0)
	_arm_player()
	var blk0: int = DebugStats.get_counter(&"shield_blocks")
	var hp0: float = p.hp
	for i in range(10):
		if i > 0:
			p.tick(0.55, Vector2.ZERO)            # 0.55s 间隔推进（单元 0.5s 回充 + 令牌回充）
		p.take_contact_damage(30.0)
	var blocked: int = DebugStats.get_counter(&"shield_blocks") - blk0
	_check("C1 单盾 10 事件全部被格挡（令牌 2.0/s 恰不卡 0.5s 最频单盾）",
		blocked == 10 and is_equal_approx(p.hp, hp0),
		"blocked=%d hp %.1f→%.1f" % [blocked, hp0, p.hp])


# ═══ D 双盾交错流（100 事件 @0.3s——全局格挡频率上限） ════════════
func _test_d_dual_shield_stream() -> void:
	print("── D 双盾交错流：双 0.5s 单元 × 100 事件 @0.3s（30s） ──")
	var p := _gl.player
	p._shield_units.clear()
	p.apply_shield_trait(1, {"interval_s": 0.5}, 1.0, 1)
	p.apply_shield_trait(1, {"interval_s": 0.5}, 1.0, 2)
	_arm_player()
	var blk0: int = DebugStats.get_counter(&"shield_blocks")
	var hp0: float = p.hp
	for i in range(100):
		p.tick(0.3, Vector2.ZERO)
		p.take_contact_damage(30.0)
	var blocked: int = DebugStats.get_counter(&"shield_blocks") - blk0
	_check("D1 格挡次数 ≤2.0×30+2（令牌供给上界 62）", blocked <= 62,
		"blocked=%d" % blocked)
	_check("D2 玩家 HP 净下降>0（多盾交错超出部分漏出承伤——不再永久免伤）",
		hp0 - p.hp > 0.0, "drop=%.1f blocked=%d" % [hp0 - p.hp, blocked])


# ═══ E 贴脸豁免核（×0.6）与 TAG_ELITE 排除 ═══════════════════════
func _test_e_sanctuary_core() -> void:
	print("── E 贴脸豁免：核=刃圈×0.6 + TAG_ELITE 不豁免 ──")
	var p := _gl.player
	p._shield_units.clear()
	p.set("unlocked_slots", 5)
	var w9 := p.add_weapon(_gl.registry.get_weapon(&"W9_arc_slash"))
	p.tick(DT, Vector2.ZERO)                       # 折算刃圈（player 逐帧 fold 口径）
	_check("E0 前置：W9 装备 + 折算刃圈 150（豁免核=90）",
		w9 != null and absf(p.melee_sanctuary_r - 150.0) < 0.01,
		"r=%.1f" % p.melee_sanctuary_r)
	# 大命中盒夹具（hitbox 80 → reach 96）：95px 落「90<dist≤96」带——接触结算且在核外
	_arm_player()
	var suppressed0: int = DebugStats.get_counter(&"melee_enemy_suppressed")
	var e_big := _acquire(&"E_R297_BIG", 100.0, 25.0, 80.0)
	e_big.global_position = p.global_position + Vector2(95.0, 0.0)
	e_big.ip_birth_snap()
	e_big.tick(DT)
	_check("E1 核外刃圈内（95px：90<95≤reach96）照常落血（判定半径=刃圈×0.6）",
		absf(10000.0 - p.hp - 25.0) < 0.01,
		"hp=%.1f" % p.hp)
	_release(e_big)
	# 同夹具 80px：≤核 90 → 豁免
	_arm_player()
	e_big = _acquire(&"E_R297_BIG2", 100.0, 25.0, 80.0)
	e_big.global_position = p.global_position + Vector2(80.0, 0.0)
	e_big.ip_birth_snap()
	e_big.tick(DT)
	_check("E2 核内（80px≤90）贴脸磨血仍豁免（豁免核语义健在）",
		absf(p.hp - 10000.0) < 0.01
			and DebugStats.get_counter(&"melee_enemy_suppressed") == suppressed0 + 1,
		"hp=%.1f" % p.hp)
	_release(e_big)
	# TAG_ELITE：普通追击夹具（hitbox 14/reach 30）20px 贴脸——旧口径豁免、新口径必落血
	_arm_player()
	var e_elite := _acquire(&"E_R297_ELITE", 100.0, 25.0, 14.0, GameConst.TAG_ELITE)
	e_elite.global_position = p.global_position + Vector2(20.0, 0.0)
	e_elite.ip_birth_snap()
	e_elite.tick(DT)
	_check("E3 TAG_ELITE 敌贴脸不豁免（照常落血 25）",
		absf(10000.0 - p.hp - 25.0) < 0.01,
		"hp=%.1f" % p.hp)
	_release(e_elite)
	# 回归锚：普通追击敌 20px 贴脸仍豁免
	_arm_player()
	e_elite = _acquire(&"E_R297_NORMAL", 100.0, 25.0, 14.0)
	e_elite.global_position = p.global_position + Vector2(20.0, 0.0)
	e_elite.ip_birth_snap()
	e_elite.tick(DT)
	_check("E4 普通追击敌 20px 贴脸仍豁免（机制回归锚）",
		absf(p.hp - 10000.0) < 0.01
			and DebugStats.get_counter(&"melee_enemy_suppressed") == suppressed0 + 2,
		"hp=%.1f" % p.hp)
	_release(e_elite)


# ═══ F 遗物参数锚（运行真值=.tres params） ═══════════════════════
func _test_f_relic_params() -> void:
	print("── F 遗物参数：汲血 icd 1.5s / 战地医师 5% / 金钟罩 45s ──")
	var aegis: RelicData = load("res://resources/relics/REL_AEGIS_CLOCK.tres")
	_check("F1 金钟罩 every==45.0 + 描述同步「45 秒」",
		aegis != null and absf(float(aegis.params.get("every", 0.0)) - 45.0) < 0.001
			and String(aegis.description).contains("45 秒"),
		"every=%s desc=%s" % [str(aegis.params.get("every")) if aegis != null else "null",
			aegis.description if aegis != null else ""])
	var ls: RelicData = load("res://resources/relics/REL_CRIT_LIFESTEAL.tres")
	_check("F2 汲血刻印 icd==1.5s + heal_pct==0.02 + 描述同步「1.5s」",
		ls != null and absf(float(ls.params.get("icd", 0.0)) - 1.5) < 0.001
			and absf(float(ls.params.get("heal_pct_max_hp", 0.0)) - 0.02) < 0.001
			and String(ls.description).contains("1.5s"),
		"icd=%s heal=%s desc=%s" % [str(ls.params.get("icd")) if ls != null else "null",
			str(ls.params.get("heal_pct_max_hp")) if ls != null else "null",
			ls.description if ls != null else ""])
	var medic: RelicData = load("res://resources/relics/REL_FIELD_MEDIC.tres")
	_check("F3 战地医师 heal_pct==0.05 + 描述同步「5%」",
		medic != null and absf(float(medic.params.get("heal_pct", 0.0)) - 0.05) < 0.001
			and String(medic.description).contains("5%"),
		"heal=%s desc=%s" % [str(medic.params.get("heal_pct")) if medic != null else "null",
			medic.description if medic != null else ""])


func _cleanup() -> void:
	Enemy.CONTACT_RADIAL = false
	PerfGovernor.set_process(true)
	_gl.state = GameConst.GameStatus.MENU
	_check("G1 旗复位=源默认关态（CONTACT_RADIAL==false）",
		Enemy.CONTACT_RADIAL == false, str(Enemy.CONTACT_RADIAL))
