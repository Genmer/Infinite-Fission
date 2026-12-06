# tests/qa_r303_indep_a_cases.gd —— R303 独立验证 A 组用例体（入口运行时加载）。
# A1 同屏敌上限读口真值表；A2 保帧开自开局 40 封顶的行为（归还补 1 / 保帧关对照）；
# A3 Boss 优先入队跟保帧模式（不看深载）；A4 迸裂目标上限三态 + 到帽即停 + 同帧累计；
# A5 活跃敌数记账与满载门 80/72；A6 移除无残留（源级锚 + 旧套件已删）；A8 副武组
# 每 4 物理步一拍 + 过载反应半径内全数扩散。
# 纪律：只动内存注入口（static override），不写 Meta.set_setting；每段结束恢复进段值；
# 池化件单次 add_child / 单次 release；释放判定用 is_instance_valid。
extends RefCounted

const HitBurst := preload("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")
const SCENE_ENEMY := "res://scenes/combat/enemies/enemy.tscn"
const DT := 1.0 / 60.0
const POOL_PREWARM := 100
const POOL_CAP := 128
const HP0 := 1.0e9
const EXPECTED_CASES := 73

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved := {}
var _completed := false
var _live0: int = 0
var _active0: int = 0
var _pool: EnemyPool = null
var _nodes: Array[Node] = []          # 各段临时节点（桩敌等），段尾统一释放


class StubEnemy extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


# 迸裂直结计数桩管线（非 DamagePipeline：handle 走直结分支、不去重、不入队）——
# 每次候选真结算恰好调一次 resolve，把伤害直接落到目标身上（次数即结算数）
class CountPipe extends RefCounted:
	var calls: int = 0

	func resolve(p_ctx: DamageContext) -> DamageResult:
		calls += 1
		var t: Node2D = p_ctx.target
		if t != null:
			t.set("hp", float(t.get("hp")) - p_ctx.base_atk)
		return null


# 副武组节拍桩：只记录 tick 调用的 dt 序列
class SubWeaponStub extends WeaponBase:
	var beats: Array[float] = []

	func tick(p_dt: float) -> void:
		beats.append(p_dt)


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_save_all()
	_live0 = Enemy.live_count
	_active0 = Enemy.active_count
	_mk_pool()
	_a1_reader_truth_table()
	_a4_burst_cap()
	_a6_removed_symbols()
	_a5_active_count()
	_a2_boost_cap_from_start()
	_a3_boss_priority()
	_a8_summon_and_spread()
	if _pool != null:                        # 全部归还后再拆池：预热件离树，在树敌数回基线
		_pool.free()
		_pool = null
	_restore_all()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 静态量存取（只动内存注入口；帧号一并保存恢复） ─────────────────
func _save_all() -> void:
	_saved = {
		"boost": PerfGovernor.boost_override, "ltier": PerfGovernor.load_tier_override,
		"deep": PerfGovernor.deep_override, "latch": PerfGovernor.deep_active(),
		"onscreen": EnemySpawner.max_onscreen_override,
		"hb_cap": HitBurst.burst_max_targets_override, "hb_auto": HitBurst.burst_max_targets_auto,
		"hb_dedupe": HitBurst.burst_dedupe_override, "hb_dropped": HitBurst.dropped_dupe,
		"fullload": Enemy.fullload_override, "flatch": Enemy._fullload_latched,
		"mobile": GameConfig.mobile_override, "frame": GameConfig.frame_stamp,
		"queue": DamagePipeline.queue_override,
	}


func _restore_all() -> void:
	PerfGovernor.boost_override = int(_saved["boost"])
	PerfGovernor.load_tier_override = int(_saved["ltier"])
	PerfGovernor.deep_override = int(_saved["deep"])
	PerfGovernor.set_deep_active(bool(_saved["latch"]))
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])
	HitBurst.burst_max_targets_override = int(_saved["hb_cap"])
	HitBurst.burst_max_targets_auto = int(_saved["hb_auto"])
	HitBurst.burst_dedupe_override = int(_saved["hb_dedupe"])
	HitBurst.dropped_dupe = int(_saved["hb_dropped"])
	HitBurst._cap_weapon = 0
	HitBurst._cap_frame = 0
	HitBurst._cap_settled = 0
	Enemy.fullload_override = int(_saved["fullload"])
	Enemy._fullload_latched = bool(_saved["flatch"])
	GameConfig.mobile_override = int(_saved["mobile"])
	GameConfig.frame_stamp = int(_saved["frame"])
	DamagePipeline.queue_override = int(_saved["queue"])
	WeaponBase.lod_beats = 2


func _set_gate(p_boost: int, p_tier: int, p_deep: int, p_latch: bool) -> void:
	PerfGovernor.boost_override = p_boost
	PerfGovernor.load_tier_override = p_tier
	PerfGovernor.deep_override = p_deep
	PerfGovernor.set_deep_active(p_latch)


func _mk_pool() -> void:
	_pool = EnemyPool.new()
	_pool.name = "QAAEnemyPool"
	tree.root.add_child(_pool)
	_pool.setup(&"qa_a_enemy", load(SCENE_ENEMY), POOL_CAP)


func _fixture_enemy(p_id: StringName) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.hp_base = 100000.0
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.tp_cost = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _free_nodes() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()


# ── A1 同屏敌上限读口真值表 ────────────────────────────────────────
func _a1_reader_truth_table() -> void:
	print("── A1 读口真值表：注入口 × 保帧 × 档位 ──")
	_check("A1 常量锚：BOOST_ONSCREEN==40、MAX_ONSCREEN==120",
		EnemySpawner.BOOST_ONSCREEN == 40 and EnemySpawner.MAX_ONSCREEN == 120, "")
	var mismatch := ""
	for boost in [0, 1]:
		for ovr in [-1, 0, 40, 90]:
			var all_ok := true
			for tier in [0, 1, 2, 3]:
				_set_gate(boost, tier, -1, false)
				EnemySpawner.max_onscreen_override = ovr
				var want: int = ovr if ovr >= 0 else (40 if boost == 1 else 120)
				if EnemySpawner.max_onscreen() != want:
					all_ok = false
					mismatch += " [boost%d ovr%d tier%d got%d want%d]" % [boost, ovr, tier,
						EnemySpawner.max_onscreen(), want]
			_check("A1 注入口 %d + 保帧%d：档位 0/1/2/3 全部返回 %d"
				% [ovr, boost, ovr if ovr >= 0 else (40 if boost == 1 else 120)], all_ok, mismatch)
	# 注入口复位后测深载臂
	EnemySpawner.max_onscreen_override = -1
	_set_gate(0, 3, 1, true)
	_check("A1 保帧关 + 深载强开 + 深载闩真 + 档位 3：读口仍 120（档位与深载不参与）",
		EnemySpawner.max_onscreen() == 120,
		"got=%d deep_load=%s" % [EnemySpawner.max_onscreen(), str(PerfGovernor.deep_load())])
	_set_gate(1, 0, -1, false)
	_check("A1 自开局语义：保帧开 + 档位 0（深载为假）读口即 40（旧逻辑此处 120/90）",
		EnemySpawner.max_onscreen() == 40 and not PerfGovernor.deep_load(),
		"got=%d deep_load=%s" % [EnemySpawner.max_onscreen(), str(PerfGovernor.deep_load())])
	_set_gate(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["latch"]))
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])


# ── A4 迸裂目标上限 ────────────────────────────────────────────────
func _mk_stub(p_uid: int, p_pos: Vector2) -> StubEnemy:
	var e := StubEnemy.new()
	e.uid = p_uid
	e.hitbox_r = 12.0
	e.max_hp = HP0
	e.hp = HP0
	e.position = p_pos
	tree.root.add_child(e)
	_nodes.append(e)
	return e


# 桩敌阵 + 网格 + 武器桩（不进树：handle 只读 enemy_grid/uid）
func _burst_world(p_slots: Array, p_wuid: int) -> Dictionary:
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0, 64.0)
	var items: Array[Node2D] = []
	var by_uid := {}
	for s in p_slots:
		var e := _mk_stub(int(s[0]), s[1])
		items.append(e)
		by_uid[int(s[0])] = e
	grid.rebuild(items)
	var w := WeaponBase.new()
	w.uid = p_wuid
	w.enemy_grid = grid
	var pipe := CountPipe.new()
	w.damage_pipeline = pipe
	return {"w": w, "by": by_uid, "pipe": pipe,
		"exclude": _mk_stub(0, Vector2(-500.0, -500.0))}


func _fire_burst(p_world: Dictionary, p_pos: Vector2, p_radius: float, p_frame: int) -> void:
	var eff = HitBurst.new()
	var tb := TraitBase.new()
	var td := TraitData.new()
	td.value = 1.0
	td.params = {"radius": p_radius}
	tb.data = td
	tb.layers = 1
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	tctx.weapon = p_world["w"]
	tctx.damage_ctx = DamageContext.make()
	tctx.damage_ctx.pos = p_pos
	tctx.damage_ctx.target = p_world["exclude"]
	tctx.damage_ctx.base_atk = 50.0
	GameConfig.frame_stamp = p_frame
	eff.handle(tb, tctx)


func _damaged(p_by: Dictionary) -> int:
	var n := 0
	for e in p_by.values():
		if float((e as Enemy).hp) < HP0:
			n += 1
	return n


func _burst_reset(p_override: int, p_auto: int = 6) -> void:
	HitBurst.burst_max_targets_override = p_override
	HitBurst.burst_max_targets_auto = p_auto
	HitBurst._cap_weapon = 0
	HitBurst._cap_frame = 0
	HitBurst._cap_settled = 0


func _a4_burst_cap() -> void:
	print("── A4 迸裂目标上限：读口三态 / 到帽即停 / 同帧累计 ──")
	# 读口三态
	_burst_reset(-2)
	PerfGovernor.boost_override = 0
	_check("A4 读口：默认(-2) + 保帧关 → -1 不限（与 HEAD 默认 -1 行为一致）",
		HitBurst.burst_cap_now() == -1, "%d" % HitBurst.burst_cap_now())
	PerfGovernor.boost_override = 1
	_check("A4 读口：默认(-2) + 保帧开 → 6", HitBurst.burst_cap_now() == 6,
		"%d" % HitBurst.burst_cap_now())
	HitBurst.burst_max_targets_auto = 9
	_check("A4 读口：自动档源值改 9 + 保帧开 → 跟到 9（随后还原 6）",
		HitBurst.burst_cap_now() == 9, "%d" % HitBurst.burst_cap_now())
	HitBurst.burst_max_targets_auto = 6
	_burst_reset(-1)
	_check("A4 读口：显式 -1（不限）+ 保帧开 → -1", HitBurst.burst_cap_now() == -1,
		"%d" % HitBurst.burst_cap_now())
	_burst_reset(3)
	var cap_off: int = HitBurst.burst_cap_now()
	PerfGovernor.boost_override = 1
	var cap_on: int = HitBurst.burst_cap_now()
	_check("A4 读口：显式强制 3 → 保帧关/开都是 3", cap_off == 3 and cap_on == 3,
		"%d / %d" % [cap_off, cap_on])
	# 行为：F1 = 同一半径里 8 个候选（直线 6 + 近旁 2，半径 220 全覆盖）
	# 槽位：uid, 位置
	var f1 := [[910001, Vector2(200, 400)], [910002, Vector2(224, 400)], [910003, Vector2(248, 400)],
		[910004, Vector2(272, 400)], [910005, Vector2(296, 400)], [910006, Vector2(320, 400)],
		[910007, Vector2(240, 424)], [910008, Vector2(280, 424)]]
	var rows := [[-2, 0, 8, "保帧关默认(-2)：8 候选全结算（HEAD 同款不限）"],
		[-2, 1, 6, "保帧开默认(-2)：恰好 6 个结算、到帽即停"],
		[3, 0, 3, "强制 3 + 保帧关：3 个结算"], [3, 1, 3, "强制 3 + 保帧开：3 个结算"]]
	var frame := 880000
	for r in rows:
		var world := _burst_world(f1, 910100)
		PerfGovernor.boost_override = int(r[1])
		_burst_reset(int(r[0]))
		_fire_burst(world, Vector2(200, 400), 220.0, frame)
		frame += 1
		var pipe: CountPipe = world["pipe"]
		_check("A4 %s：结算 %d / 桩管线被调 %d（期望 %d，到帽后的候选不建结算上下文）"
			% [str(r[3]), _damaged(world["by"]), pipe.calls, int(r[2])],
			_damaged(world["by"]) == int(r[2]) and pipe.calls == int(r[2]),
			"damaged=%d calls=%d" % [_damaged(world["by"]), pipe.calls])
		world["w"].free()
		_free_nodes()
	# 行为：F2 = 两簇分离（A 6 只 / B 2 只），同武器同帧累计
	var f2a := [[910201, Vector2(120, 800)], [910202, Vector2(144, 800)], [910203, Vector2(168, 800)],
		[910204, Vector2(192, 800)], [910205, Vector2(216, 800)], [910206, Vector2(240, 800)]]
	var f2b := [[910301, Vector2(600, 800)], [910302, Vector2(624, 800)]]
	var world2 := _burst_world(f2a + f2b, 910200)
	PerfGovernor.boost_override = 1
	_burst_reset(-2)
	_fire_burst(world2, Vector2(120, 800), 200.0, 880100)      # 第一炮：簇 A
	var pipe2: CountPipe = world2["pipe"]
	var c1: int = _damaged(world2["by"])
	_fire_burst(world2, Vector2(600, 800), 200.0, 880100)      # 同帧第二炮：簇 B
	var calls2: int = pipe2.calls
	_check("A4 同帧累计：第一炮（簇 A）结算 6", c1 == 6, "damaged=%d" % c1)
	_check("A4 同帧累计：同帧第二炮（簇 B）0 结算、calls 不增（两次合计 = 上限 6）",
		calls2 == 6 and _damaged(world2["by"]) == 6, "calls=%d" % calls2)
	_fire_burst(world2, Vector2(600, 800), 200.0, 880101)      # 换帧第三炮：上限重置
	_check("A4 换帧重置：第三炮（簇 B）2 结算（合计 calls 8）",
		pipe2.calls == 8 and _damaged(world2["by"]) == 8,
		"calls=%d damaged=%d" % [pipe2.calls, _damaged(world2["by"])])
	world2["w"].free()
	_free_nodes()
	_burst_reset(int(_saved["hb_cap"]), int(_saved["hb_auto"]))
	HitBurst.burst_dedupe_override = int(_saved["hb_dedupe"])
	HitBurst.dropped_dupe = int(_saved["hb_dropped"])
	PerfGovernor.boost_override = int(_saved["boost"])


# ── A6 移除无残留（源级锚；全仓 grep 在报告里另附） ────────────────
func _read_src(p_path: String) -> String:
	var f := FileAccess.open(p_path, FileAccess.READ)
	var src := f.get_as_text() if f != null else ""
	if f != null:
		f.close()
	return src


func _a6_removed_symbols() -> void:
	print("── A6 移除无残留：源级锚 + 旧套件已删 ──")
	var player_src := _read_src("res://scripts/entities/player/player.gd")
	_check("A6 player.gd 不再含 sub_group_stagger", not player_src.contains("sub_group_stagger"), "")
	var elem_src := _read_src("res://scripts/combat/elemental/elemental_system.gd")
	_check("A6 elemental_system.gd 不再含 spread_slice_on / spread_slice_n（含配套顺延任务口）",
		not elem_src.contains("spread_slice_on") and not elem_src.contains("spread_slice_n")
		and not elem_src.contains("clear_spread_pending") and not elem_src.contains("spread_wait_max"), "")
	var pipe_src := _read_src("res://scripts/core/damage/damage_pipeline.gd")
	var dres_src := _read_src("res://scripts/core/damage/damage_result.gd")
	var popup_src := _read_src("res://scripts/ui/popup_manager.gd")
	_check("A6 damage_pipeline.gd 不再含 burst_agg_on / 合并落地路径；damage_result.gd 与 popup_manager.gd 不再含 merged_hits / burst_agg 读取点",
		not pipe_src.contains("burst_agg_on") and not pipe_src.contains("_land_burst_agg")
		and not pipe_src.contains("_burst_agg") and not dres_src.contains("merged_hits")
		and not popup_src.contains("burst_agg") and not popup_src.contains("merged_hits"), "")
	var enemy_src := _read_src("res://scripts/entities/enemy/enemy.gd")
	_check("A6 enemy.gd 不再含 burst_agg_ok；DamagePipeline._agg_residual_to_pending 保留",
		not enemy_src.contains("burst_agg_ok") and pipe_src.contains("_agg_residual_to_pending"), "")
	var gone := true
	for n in ["qa_r302_m3_qa", "qa_r302_m3_s1_burstagg", "qa_r302_m3_t1_stagger", "qa_r302_m3_t2_slice"]:
		for suffix in ["", "_cases"]:
			if FileAccess.file_exists("res://tests/%s%s.gd" % [n, suffix]):
				gone = false
	_check("A6 为验证已删开关的 4 套旧套件（8 文件 qa_r302_m3_*）已从仓库移除", gone, "")


# ── A5 活跃敌数与满载门 ────────────────────────────────────────────
func _a5_active_count() -> void:
	print("── A5 活跃敌数：预热不计 / 取还记账 / 满载门 80-72 ──")
	var a0 := Enemy.active_count
	_pool.prewarm(POOL_PREWARM)
	_check("A5 预热 %d 件：活跃敌数不变（预热不经 acquire）" % POOL_PREWARM,
		Enemy.active_count == a0, "active=%d" % Enemy.active_count)
	_check("A5 预热件常驻在树：在树敌数 +%d（与活跃敌数是两个口径）" % POOL_PREWARM,
		Enemy.live_count == _live0 + POOL_PREWARM, "live+%d" % (Enemy.live_count - _live0))
	_check("A5 池空闲 %d / 在外 0" % POOL_PREWARM,
		int(_pool.stats()["free"]) == POOL_PREWARM and int(_pool.stats()["live"]) == 0,
		str(_pool.stats()))
	var e0 := _pool.acquire()
	_check("A5 取出 1 件 → 活跃敌数 +1", e0 != null and Enemy.active_count == a0 + 1,
		"active=%d" % Enemy.active_count)
	_pool.release(e0)
	_check("A5 归还 1 件 → 活跃敌数回基线", Enemy.active_count == a0,
		"active=%d" % Enemy.active_count)
	var e1 := _pool.acquire()
	var e2 := _pool.acquire()
	_pool.release(e2)
	var e3 := _pool.acquire()
	_check("A5 复取弹出的正是刚归还的那件（LIFO）→ 活跃敌数 +2", e3 == e2
		and Enemy.active_count == a0 + 2, "same=%s active=%d" % [str(e3 == e2), Enemy.active_count])
	_pool.release(e1)
	_pool.release(e3)
	_check("A5 全部归还 → 活跃敌数回基线、空闲栈回满",
		Enemy.active_count == a0 and int(_pool.stats()["free"]) == POOL_PREWARM,
		"active=%d free=%d" % [Enemy.active_count, int(_pool.stats()["free"])])
	# 满载门（Enemy.fullload_dim 现行阈值 80 开 / 72 关，需手机门）
	Enemy.fullload_override = -1
	Enemy._fullload_latched = false
	GameConfig.mobile_override = 1
	_check("A5 满载门前置：在树敌数 ≥80 而活跃 0 → 门关（修前读在树数会在这里闩上）",
		Enemy.live_count >= 80 and not Enemy.fullload_dim(),
		"live=%d dim=%s" % [Enemy.live_count, str(Enemy.fullload_dim())])
	var held: Array = []
	for i in 10:
		held.append(_pool.acquire())
	_check("A5 池里闲置 90 + 活跃 10 → 门关", Enemy.active_count == a0 + 10
		and not Enemy.fullload_dim(), "active=%d" % Enemy.active_count)
	for i in 69:
		held.append(_pool.acquire())
	_check("A5 活跃 79 → 门仍关", Enemy.active_count == a0 + 79 and not Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	held.append(_pool.acquire())
	_check("A5 活跃 80 → 门开", Enemy.active_count == a0 + 80 and Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	for i in 9:
		_pool.release(held.pop_back())
	_check("A5 活跃回落 71（<72）→ 门关（滞回下沿）",
		Enemy.active_count == a0 + 71 and not Enemy.fullload_dim(), "active=%d" % Enemy.active_count)
	for i in 9:
		held.append(_pool.acquire())
	_check("A5 活跃回 80 → 门再开", Enemy.active_count == a0 + 80 and Enemy.fullload_dim(),
		"active=%d" % Enemy.active_count)
	GameConfig.mobile_override = 0
	_check("A5 手机门关：活跃 80 也判门关", not Enemy.fullload_dim(),
		"dim=%s" % str(Enemy.fullload_dim()))
	GameConfig.mobile_override = 1
	for n in held:
		_pool.release(n)
	_check("A5 全部归还 → 活跃敌数回基线、闩复位为关",
		Enemy.active_count == a0 and not Enemy._fullload_latched,
		"active=%d latch=%s" % [Enemy.active_count, str(Enemy._fullload_latched)])
	var small := EnemyPool.new()
	tree.root.add_child(small)
	small.setup(&"qa_a_enemy_small", load(SCENE_ENEMY), 2)
	var e4 := small.acquire()
	_check("A5 前置：小池再取 1 件 → 活跃敌数 +1", e4 != null and Enemy.active_count == a0 + 1,
		"active=%d" % Enemy.active_count)
	e4.free()
	_check("A5 活跃件不经池归还直接 free() → 活跃敌数立即 −1（计数不漏）",
		Enemy.active_count == a0, "active=%d" % Enemy.active_count)
	small.free()
	GameConfig.mobile_override = int(_saved["mobile"])
	Enemy.fullload_override = int(_saved["fullload"])
	Enemy._fullload_latched = bool(_saved["flatch"])


# ── A2 保帧开自开局 40 封顶 ────────────────────────────────────────
func _sp_enqueue_n(p_sp: EnemySpawner, p_data: EnemyData, p_n: int) -> void:
	for i in p_n:
		p_sp.enqueue({"data": p_data, "wave": 2, "tags": 0,
			"pos": Vector2(60.0 + float(i % 20) * 24.0, 200.0 + float(i / 20) * 48.0)})


func _drain_sp(p_sp: EnemySpawner, p_grid: SpaceGrid) -> void:
	for _k in 40:
		if p_sp.queue_empty() and p_sp.active.is_empty():
			return
		p_sp.tick(DT, p_grid)
		for e in p_sp.active.duplicate():
			p_sp.on_enemy_killed(e)


func _a2_boost_cap_from_start() -> void:
	print("── A2 保帧开自开局 40 封顶：铺场到帽停 / 归还补 1 / 保帧关对照 ──")
	var a0 := Enemy.active_count
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0, 64.0)
	var sp := EnemySpawner.new()
	tree.root.add_child(sp)
	sp.pool = _pool
	var data := _fixture_enemy(&"E_QAA_ONSCREEN")
	EnemySpawner.max_onscreen_override = -1
	_set_gate(1, 0, -1, false)
	_check("A2 前置：保帧开 + 档位 0 → 读口 40、deep_load 假、池空闲 %d" % POOL_PREWARM,
		PerfGovernor.load_tier() == 0 and EnemySpawner.max_onscreen() == 40
		and not PerfGovernor.deep_load() and int(_pool.stats()["free"]) == POOL_PREWARM,
		"cap=%d free=%d" % [EnemySpawner.max_onscreen(), int(_pool.stats()["free"])])
	var n_wave := 60
	_sp_enqueue_n(sp, data, n_wave)
	var sizes: Array = []
	var conserved := true
	for t in 8:
		sp.tick(DT, grid)
		sizes.append(sp.active.size())
		if sp.active.size() + sp.queue_count() != n_wave:
			conserved = false
	_check("A2 保帧开：60 敌入场，逐 tick 活跃数 [8,16,24,32,40,40,40,40]（第 5 步起停在 40）",
		sizes == [8, 16, 24, 32, 40, 40, 40, 40], str(sizes))
	_check("A2 保帧开：每步 活跃+队列 = 60（超帽留队不丢失）", conserved, "")
	_check("A2 保帧开：8 步后活跃 40、其余 20 只留队",
		sp.active.size() == 40 and sp.queue_count() == 20,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	_set_gate(1, 2, -1, false)
	sp.tick(DT, grid)
	_check("A2 保帧开：中途升到档位 2（深载）再 tick 仍 40（上限不分档位）",
		sp.active.size() == 40 and sp.queue_count() == 20,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	_set_gate(1, 0, -1, false)
	sp.on_enemy_killed(sp.active[sp.active.size() - 1])
	_check("A2 归还 1 只 → 活跃 39、队列仍 20",
		sp.active.size() == 39 and sp.queue_count() == 20,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	sp.tick(DT, grid)
	_check("A2 再 tick 一次：恰好补 1 只、活跃回 40、队列 19",
		sp.active.size() == 40 and sp.queue_count() == 19,
		"active=%d queue=%d" % [sp.active.size(), sp.queue_count()])
	_drain_sp(sp, grid)
	_check("A2 清场：活跃 0、队列 0、空闲栈回 %d" % POOL_PREWARM,
		sp.active.is_empty() and sp.queue_empty() and int(_pool.stats()["free"]) == POOL_PREWARM,
		"active=%d queue=%d free=%d" % [sp.active.size(), sp.queue_count(),
		int(_pool.stats()["free"])])
	# 对照臂：保帧关。任务书允许用小一点的注入口替 120 省池子——48 帽说明「保帧关不削到 40」
	_set_gate(0, 0, -1, false)
	EnemySpawner.max_onscreen_override = 48
	_check("A2 对照前置：保帧关 + 注入口 48 → 读口 48（不受保帧影响）",
		EnemySpawner.max_onscreen() == 48, "cap=%d" % EnemySpawner.max_onscreen())
	_sp_enqueue_n(sp, data, n_wave)
	sizes.clear()
	conserved = true
	for t in 8:
		sp.tick(DT, grid)
		sizes.append(sp.active.size())
		if sp.active.size() + sp.queue_count() != n_wave:
			conserved = false
	_check("A2 对照（保帧关）：活跃数超过 40、稳到注入口 48（sizes 尾段恒 48）",
		sp.active.size() == 48 and sizes[5] == 48 and sizes[7] == 48, str(sizes))
	_check("A2 对照（保帧关）：每步 活跃+队列 = 60", conserved, "")
	_drain_sp(sp, grid)
	_check("A2 对照清场：活跃 0、队列 0、空闲栈回 %d" % POOL_PREWARM,
		sp.active.is_empty() and sp.queue_empty() and int(_pool.stats()["free"]) == POOL_PREWARM,
		"active=%d queue=%d free=%d" % [sp.active.size(), sp.queue_count(),
		int(_pool.stats()["free"])])
	sp.free()
	EnemySpawner.max_onscreen_override = int(_saved["onscreen"])
	_set_gate(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["latch"]))
	_check("A2 收尾：活跃敌数回进套件值、注入口/保帧/档位复位",
		Enemy.active_count == a0 and EnemySpawner.max_onscreen_override == int(_saved["onscreen"]),
		"active=%d" % Enemy.active_count)


# ── A3 Boss 优先入队 ───────────────────────────────────────────────
func _boss_arm(p_director: WaveDirector, p_sp: EnemySpawner) -> Array:
	p_sp.spawn_queue.clear()
	p_sp.enqueue({"data_id": &"E_QAA_MOB", "wave": 10, "tags": 0, "pos": Vector2(100, 100)})
	p_sp.enqueue({"data_id": &"E_QAA_MOB", "wave": 10, "tags": 0, "pos": Vector2(140, 100)})
	p_director.call(&"_spawn_boss", 10)
	var out: Array = []
	for e in p_sp.spawn_queue:
		out.append(StringName(e.get("data_id", "")))
	return out


func _a3_boss_priority() -> void:
	print("── A3 Boss 优先入队：跟保帧模式，不看深载 ──")
	var mob := _fixture_enemy(&"E_QAA_MOB")
	var boss := _fixture_enemy(&"E_QAA_BOSS")
	boss.tags = GameConst.TAG_BOSS
	var reg := DataRegistry.new()
	reg.enemies[mob.id] = mob
	reg.enemies[boss.id] = boss
	var row := WaveEntryData.new()
	row.index = 10
	row.composition.assign([
		{"enemy_id": "E_QAA_MOB", "count": 2},
		{"enemy_id": "E_QAA_BOSS", "count": 1},
	])
	var table := WaveTableData.new()
	table.entries.assign([row])
	var director := WaveDirector.new()
	director.wave_table = table
	director.registry = reg
	var sp := EnemySpawner.new()
	tree.root.add_child(sp)
	sp.registry = reg
	director.spawner = sp
	var found := director.call(&"_find_boss_data", 10) as EnemyData
	_check("A3 夹具前置：波表行 10 的 TAG_BOSS 敌被 _spawn_boss 选中",
		found != null and found.id == &"E_QAA_BOSS", str(found.id if found != null else null))
	_set_gate(1, 0, -1, false)
	var order := _boss_arm(director, sp)
	_check("A3 保帧开 + 档位 0（深载为假、读口 40）：Boss 排队首，2 只小怪按原序随后",
		order == [&"E_QAA_BOSS", &"E_QAA_MOB", &"E_QAA_MOB"] and not PerfGovernor.deep_load()
		and EnemySpawner.max_onscreen() == 40
		and (int(sp.spawn_queue[0].get("tags", 0)) & GameConst.TAG_BOSS) != 0,
		"order=%s" % str(order))
	_set_gate(1, 0, 0, false)
	order = _boss_arm(director, sp)
	_check("A3 保帧开 + 深载强关：Boss 仍排队首（跟保帧模式走、不看深载）",
		order == [&"E_QAA_BOSS", &"E_QAA_MOB", &"E_QAA_MOB"] and not PerfGovernor.deep_load(),
		"order=%s" % str(order))
	_set_gate(0, -1, 1, true)
	order = _boss_arm(director, sp)
	_check("A3 保帧关 + deep_override 强开 + 深载闩真：Boss 仍排队尾（保帧关短路档位，深载为假）",
		order == [&"E_QAA_MOB", &"E_QAA_MOB", &"E_QAA_BOSS"] and PerfGovernor.load_tier() == 0
		and not PerfGovernor.deep_load(), "order=%s" % str(order))
	_set_gate(0, -1, -1, false)
	order = _boss_arm(director, sp)
	_check("A3 保帧关默认：Boss 排队尾", order == [&"E_QAA_MOB", &"E_QAA_MOB", &"E_QAA_BOSS"],
		"order=%s" % str(order))
	sp.spawn_queue.clear()
	sp.free()
	director.free()
	_set_gate(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["latch"]))
	_check("A3 收尾：保帧/档位/深载注入与闩复位",
		PerfGovernor.boost_override == int(_saved["boost"])
		and PerfGovernor.load_tier_override == int(_saved["ltier"])
		and PerfGovernor.deep_override == int(_saved["deep"])
		and PerfGovernor.deep_active() == bool(_saved["latch"]), "")


# ── A8 副武组节拍 + 过载反应扩散 ───────────────────────────────────
func _a8_summon_and_spread() -> void:
	print("── A8 副武组每 4 物理步一拍 + 过载反应半径内全数扩散 ──")
	# 副武组（Player._summon_copies）：保帧开 + 档位 1 → 武器块每 2 步进一次、副武组再隔步 → 4 步 1 拍
	_set_gate(1, 1, -1, false)
	_check("A8 前置：保帧开 + 档位 1 → weapon_lod_on() 真",
		PerfGovernor.weapon_lod_on(), "")
	var copy := SubWeaponStub.new()
	copy.uid = 700001
	var pl := Player.new()
	tree.root.add_child(pl)
	pl.position = Vector2(360, 900)
	pl._summon_copies.append(copy)
	WeaponBase.lod_beats = 2
	for i in 8:
		pl.tick(DT, Vector2.ZERO)
	_check("A8 副武组（保帧+档1）：8 物理步只 2 拍（第 4/8 步）",
		copy.beats.size() == 2, str(copy.beats))
	var dt_ok := true
	for b in copy.beats:
		if absf(b - DT * 4.0) > 0.0001:
			dt_ok = false
	_check("A8 副武组（保帧+档1）：执行拍 dt×4（秒基守恒）", dt_ok, str(copy.beats))
	_check("A8 副武组（保帧+档1）：WeaponBase.lod_beats == 4（副武组执行拍子拍数）",
		WeaponBase.lod_beats == 4, "%d" % WeaponBase.lod_beats)
	pl.free()
	copy.free()
	var copy2 := SubWeaponStub.new()
	copy2.uid = 700002
	var pl2 := Player.new()
	tree.root.add_child(pl2)
	pl2.position = Vector2(360, 900)
	pl2._summon_copies.append(copy2)
	_set_gate(0, -1, -1, false)
	for i in 4:
		pl2.tick(DT, Vector2.ZERO)
	var dt_ok2 := copy2.beats.size() == 4
	for b in copy2.beats:
		if absf(b - DT) > 0.0001:
			dt_ok2 = false
	_check("A8 副武组（保帧关）：4 物理步 4 拍、dt 原值（关态逐位不变）",
		dt_ok2, str(copy2.beats))
	_check("A8 副武组（保帧关）：WeaponBase.lod_beats 回 2", WeaponBase.lod_beats == 2,
		"%d" % WeaponBase.lod_beats)
	pl2.free()
	copy2.free()
	_set_gate(int(_saved["boost"]), int(_saved["ltier"]), int(_saved["deep"]), bool(_saved["latch"]))
	# 过载反应：中心 + 半径内 2 邻居 + 半径外 1 远敌；保帧关/开两臂数量一致（与 HEAD 逻辑同）
	DamagePipeline.queue_override = 0          # 强制当步结算：数量口径与入队/冲刷无关（收尾还原）
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0, 64.0)
	var sys := ElementalSystem.new()
	tree.root.add_child(sys)
	sys.enemy_grid = grid
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(11)
	sys.pipeline = pipe
	var arm0 := _a8_overload_arm(sys, grid, 9000, 0)
	_check("A8 过载扩散（保帧关）：中心 −120、半径内 2 邻居各 −120（1.2×快照 100；数量=半径内全部）",
		arm0["main_dmg_ok"] and arm0["near_ok"],
		"main=%s near=%s" % [str(arm0["main_delta"]), str(arm0["near_dmg"])])
	_check("A8 过载扩散（保帧关）：半径外远敌 0 伤、中心双槽清空、反应 CD 2s",
		arm0["far_delta"] == 0.0 and arm0["cleared"] and arm0["cd_ok"],
		"far=%s cleared=%s cd=%s" % [str(arm0["far_delta"]), str(arm0["cleared"]), str(arm0["cd_ok"])])
	_set_gate(1, 0, -1, false)
	var arm1 := _a8_overload_arm(sys, grid, 9100, 1)
	_check("A8 过载扩散（保帧开）：数量与保帧关一致（半径内 3 目标各 −120、远敌 0；顺延分片已删不改变数量）",
		arm1["main_dmg_ok"] and arm1["near_ok"] and arm1["far_delta"] == 0.0,
		"main=%s near=%s far=%s" % [str(arm1["main_delta"]), str(arm1["near_dmg"]),
		str(arm1["far_delta"])])
	for e in arm0["all"] + arm1["all"]:
		sys.unregister_host(e)
		_pool.release(e)
	sys.free()
	DamagePipeline.queue_override = int(_saved["queue"])


# 一臂过载场景：4 只新敌（中心/近1/近2/远）入网格，附火+雷 → 帧末检测 → 返回落血几何
func _a8_overload_arm(p_sys: ElementalSystem, p_grid: SpaceGrid, p_frame: int, p_arm: int) -> Dictionary:
	var out := {"all": [], "main_delta": -1.0, "near_dmg": [], "far_delta": -1.0,
		"main_dmg_ok": false, "near_ok": false, "cleared": false, "cd_ok": false}
	var slots := [[Vector2(400, 600), &"E_QAA_OVL_C"], [Vector2(400, 540), &"E_QAA_OVL_N1"],
		[Vector2(460, 600), &"E_QAA_OVL_N2"], [Vector2(400, 400), &"E_QAA_OVL_F"]]
	var enemies: Array = []
	var items: Array[Node2D] = []
	for s in slots:
		var e := _pool.acquire()
		if e == null:
			return out
		e.spawn(_fixture_enemy(s[1]), 1, 0)
		e.position = s[0]
		p_sys.register_host(e)
		enemies.append(e)
		items.append(e)
	p_grid.rebuild(items)
	out["all"] = enemies
	var center: Enemy = enemies[0]
	var near1: Enemy = enemies[1]
	var near2: Enemy = enemies[2]
	var far: Enemy = enemies[3]
	var hp_c := center.hp
	var hp_n1 := near1.hp
	var hp_n2 := near2.hp
	var hp_f := far.hp
	GameConfig.frame_stamp = p_frame + p_arm * 100
	p_sys.apply_attach(center, GameConst.Element.FIR, 30.0, {"snapshot": 100.0})
	p_sys.apply_attach(center, GameConst.Element.LTG, 30.0)
	GameConfig.frame_stamp = p_frame + p_arm * 100 + 1
	p_sys.detect_reactions()
	var main_delta := hp_c - center.hp
	out["main_delta"] = main_delta
	out["main_dmg_ok"] = absf(main_delta - 120.0) <= 0.01
	var d1 := hp_n1 - near1.hp
	var d2 := hp_n2 - near2.hp
	out["near_dmg"] = [d1, d2]
	out["near_ok"] = absf(d1 - 120.0) <= 0.01 and absf(d2 - 120.0) <= 0.01
	out["far_delta"] = hp_f - far.hp
	var st := center.get("elemental") as ElementalState
	if st != null:
		out["cleared"] = absf(st.gauges[GameConst.Element.FIR]) <= 0.001 \
			and absf(st.gauges[GameConst.Element.LTG]) <= 0.001
		out["cd_ok"] = absf(float(st.reaction_cd.get(GameConst.ReactionType.RXN_FIR_LTG, 0.0)) - 2.0) <= 0.01
	return out


# ── Z 守卫 ─────────────────────────────────────────────────────────
func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail, EXPECTED_CASES], _pass + _fail == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail))
	var net_ok: bool = Enemy.active_count == _active0 and Enemy.live_count == _live0 \
		and PerfGovernor.boost_override == int(_saved["boost"]) \
		and PerfGovernor.load_tier_override == int(_saved["ltier"]) \
		and PerfGovernor.deep_override == int(_saved["deep"]) \
		and PerfGovernor.deep_active() == bool(_saved["latch"]) \
		and EnemySpawner.max_onscreen_override == int(_saved["onscreen"]) \
		and HitBurst.burst_max_targets_override == int(_saved["hb_cap"]) \
		and HitBurst.burst_max_targets_auto == int(_saved["hb_auto"]) \
		and GameConfig.mobile_override == int(_saved["mobile"]) \
		and GameConfig.frame_stamp == int(_saved["frame"]) \
		and DamagePipeline.queue_override == int(_saved["queue"])
	_check("Z2 出口净场：活跃敌数/在树敌数回进套件值，全部注入口与帧号复位，敌池已拆",
		net_ok and _pool == null,
		"active=%d live=%d" % [Enemy.active_count, Enemy.live_count])
