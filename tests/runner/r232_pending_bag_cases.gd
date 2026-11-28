# tests/runner/r232_pending_bag_cases.gd
# R232 刀1b 用例体（入口 test_r232_pending_bag.gd 运行时 load）。
# M1 迁移（R4）：①②④ 已随 M1 作废删除——袋路径不再承接常规结算（取代见
# qa_r301_m1_queue Q2/Q3/Q4/Q11/Q16）；保留项：
# ③ 幂等占位折返（QA-2 语义：占位入缓存，同键双发不双计）；
# ⑤ 暂停挂起（p_combat=false 冲刷挂起——战斗冻结契约回归）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const EXPECTED_TOTAL := 4                # 套件总项数断言（R231 假绿教训；M1 迁移后 ③⑤ 各 2 项）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _released: Array[Enemy] = []


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(4234)
	_boot_game_loop()
	await tree.process_frame
	await tree.process_frame
	PerfGovernor.set_process(false)
	_gl.state = GameConst.GameStatus.MENU
	DamagePipeline.CTX_REUSE = true          # 本套件锁定袋路径（回退路径归 ctx_reuse 套件）
	_test_3_placeholder_foldback()
	_test_5_combat_gating()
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


func _boot_game_loop() -> void:
	var main: Node = load(MAIN_SCENE).instantiate()
	tree.root.add_child(main)
	_gl = tree.root.get_node_or_null("Main") as GameLoop
	if _gl == null:
		for c in tree.root.get_children():
			if c is GameLoop:
				_gl = c
				break


# ── 夹具 ──────────────────────────────────────────────────────────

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


func _spawn_enemy(p_id: StringName, p_hp: float = 1000000.0) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.spawn(_fixture_enemy(p_id, p_hp), 1, 0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	_released.append(e)
	return e


func _mk_ctx(p_src: int, p_target: Enemy, p_base: float, p_frame: int) -> DamageContext:
	var ctx := DamageContext.make()
	ctx.source_uid = p_src
	ctx.target_uid = p_target.uid
	ctx.target = p_target
	ctx.frame_stamp = p_frame
	ctx.base_atk = p_base
	ctx.crit_chance = 0.0
	ctx.crit_mult = 2.0
	ctx.pos = p_target.global_position
	return ctx


func _resolve(p_ctx: DamageContext) -> DamageResult:
	return _gl.pipeline.call(&"resolve", p_ctx) as DamageResult


func _stat(p_key: String) -> int:
	return int((_gl.pipeline.call(&"stats") as Dictionary).get(p_key, 0))


func _clear_pending() -> void:
	# M1：跨用例队列残留清空（原旧 FIFO 内部清理改走统一清空口）
	_gl.pipeline.call(&"reset_run_queue")


# ── ③ 幂等占位折返 ────────────────────────────────────────────────

func _test_3_placeholder_foldback() -> void:
	print("── ③ 幂等占位折返（QA-2 语义 M1 保真） ──")
	var e := _spawn_enemy(&"E_R232B_G")
	DamagePipeline.settle_budget_override = 1
	_gl.pipeline.call(&"begin_frame", 700)
	_resolve(_mk_ctx(7601, e, 10.0, 700))             # 开态入队
	var rc := _resolve(_mk_ctx(7602, e, 5.0, 700))    # 占位
	var rc2 := _resolve(_mk_ctx(7602, e, 5.0, 700))   # 同键再发 → 折返占位
	_check("③占位入幂等缓存（rc2==rc 同实例 · dupe 语义）",
		rc != null and rc.deferred_merge and rc2 == rc, "")
	_check("③同键双发不双计（队列深度 2——折返不入队）",
		int(_gl.pipeline.call(&"queue_depth")) == 2, "")
	_gl.pipeline.call(&"end_frame")
	_clear_pending()
	DamagePipeline.settle_budget_override = -1


# ── ⑤ 暂停挂起（战斗冻结契约） ────────────────────────────────────

func _test_5_combat_gating() -> void:
	print("── ⑤ 非战斗帧冲刷挂起 ──")
	var e := _spawn_enemy(&"E_R232B_I")
	var hp0 := e.hp
	DamagePipeline.settle_budget_override = 1
	_gl.pipeline.call(&"begin_frame", 900)
	_resolve(_mk_ctx(7951, e, 10.0, 900))             # 开态入队
	_resolve(_mk_ctx(7952, e, 7.0, 900))              # 入队
	_gl.pipeline.call(&"flush_queue")                 # 冲刷位：落地帽 1 → 7951 当步落地
	_gl.pipeline.call(&"end_frame")
	var flush0 := _stat("settle_flush")
	for f in range(901, 920):                         # 19 帧非战斗（>过期窗也不强冲）
		_gl.pipeline.call(&"begin_frame", f, false)
		_gl.pipeline.call(&"end_frame")
	_check("⑤非战斗帧零冲刷（深度 1 · hp 仍 hp0−10）",
		int(_gl.pipeline.call(&"queue_depth")) == 1 and _stat("settle_flush") == flush0
			and absf(e.hp - (hp0 - 10.0)) < 0.001,
		"深度%d flush+%d" % [int(_gl.pipeline.call(&"queue_depth")),
			_stat("settle_flush") - flush0])
	_gl.pipeline.call(&"begin_frame", 921, true)      # 恢复战斗冲刷位：过期强制落地
	_gl.pipeline.call(&"flush_queue")
	_check("⑤恢复战斗冲刷落账（hp 扣 17 · 队列清空）",
		absf(e.hp - (hp0 - 17.0)) < 0.001
			and int(_gl.pipeline.call(&"queue_depth")) == 0,
		"hp=%.1f" % e.hp)
	_gl.pipeline.call(&"end_frame")
	DamagePipeline.settle_budget_override = -1
	_clear_pending()


# ── 收尾 ──────────────────────────────────────────────────────────

func _cleanup() -> void:
	_check("套件总项数（EXPECTED=%d——R231 假绿教训：总项数也要断言）" % EXPECTED_TOTAL,
		_pass + _fail == EXPECTED_TOTAL, "实=%d" % (_pass + _fail))
	DamagePipeline.settle_budget_override = -1
	DamagePipeline.CTX_REUSE = true
	TraitStack.TRAIT_PRECACHE = true
	_clear_pending()
	(_gl.pipeline.get(&"_resolved_queue") as Array).clear()
	var epool := _gl.pools[&"enemy"] as EnemyPool
	for e in _released:
		if is_instance_valid(e) and not e.dead:
			epool.release(e)
	_released.clear()
	PerfGovernor.set_process(true)
	if _gl != null:
		_gl.queue_free()
		await tree.process_frame
