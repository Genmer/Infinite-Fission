# tests/qa_r301_r4_measure_cases.gd（R301 第四轮批次 A 测量工具用例体——入口运行时加载）
# 覆盖：T1 活弹只读口 / U2 反应N 差分键与行尾位序（U4 落地分段计时本批不做，随 M1）
# 夹具照抄 qa_r223_edge_cases.gd（_boot_game_loop/_spawn_enemy/_field_clear/_mk_ctx/_resolve）、
# _diag_line/_has_order 照抄 qa_r301_diag_cases.gd。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const PROBE_SRC := "res://tests/probe_r301_phoneequiv.gd"
const LOOP_SRC := "res://scripts/loop/game_loop.gd"
const HOOK_SRC := "res://tests/_r301_r4_steps_hook.gd"

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _field: Array[Enemy] = []
var _saved_budget: int = -1
var _saved_boost: int = -1


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(42)
	_boot_game_loop()
	await tree.process_frame
	await tree.process_frame
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	_saved_budget = DamagePipeline.settle_budget_override
	_saved_boost = PerfGovernor.boost_override
	PerfGovernor.boost_override = 0        # 反应结算一律内联，保证 U2 计数确定
	_gl.state = GameConst.GameStatus.MENU
	tree.paused = false
	_t1_accessor()
	_u2_reaction_key()
	await _restore()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 详情：%s" % f)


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


func _diag_line() -> String:
	return String(DebugStats._diag_format_line(_gl, Time.get_ticks_msec()))


func _has_order(p_line: String, p_keys: Array) -> bool:
	var at := -1
	for k in p_keys:
		var i: int = p_line.find(k, at + 1)
		if i < 0:
			return false
		at = i
	return true


# ── 夹具（qa_r223_edge_cases.gd 同款） ────────────────────────────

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


func _spawn_enemy(p_id: StringName, p_hp: float = 100000.0, p_pos: Vector2 = Vector2.ZERO) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	e.spawn(_fixture_enemy(p_id, p_hp), 1, 0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	e.position = p_pos
	if not _gl.spawner.active.has(e):
		_gl.spawner.active.append(e)
	_field.append(e)
	return e


func _field_clear() -> void:
	for e in _field.duplicate():
		if is_instance_valid(e) and not e.dead:   # 击杀敌已随死亡路径自动归池
			_gl.spawner.active.erase(e)
			(_gl.pools[&"enemy"] as EnemyPool).release(e)
		elif is_instance_valid(e):
			_gl.spawner.active.erase(e)
	_field.clear()
	_gl.enemy_grid.rebuild(_gl.spawner.active)


func _mk_ctx(p_source: int, p_target: Enemy, p_base: float, p_frame: int) -> DamageContext:
	var ctx := DamageContext.make()
	ctx.source_uid = p_source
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


# ── T1 活弹只读口 ────────────────────────────────────────────────

func _t1_accessor() -> void:
	print("── T1 活弹只读口 ──")
	var src := FileAccess.get_file_as_string(PROBE_SRC)
	_check("T1-a 探针源文本不再调用 diag_counts(（差分基线只剩 DebugStats 1Hz 一处推进）",
		not src.contains("diag_counts("), "")
	var lsrc := FileAccess.get_file_as_string(LOOP_SRC)
	var i0 := lsrc.find("func diag_live_projectiles(")
	var i1 := -1
	if i0 >= 0:
		var tail := "active_projectiles().size()"
		i1 = lsrc.find(tail, i0) + tail.length()
	var body := lsrc.substr(i0, i1 - i0) if i0 >= 0 and i1 > i0 else ""
	_check("T1-b 读口函数体不碰任何差分基线（不含 _diag_ 与 diag_counts）",
		i0 >= 0 and not body.contains("_diag_") and not body.contains("diag_counts"), body)
	_check("T1-c 读口与 diag_counts 的弹键同值",
		_gl.diag_live_projectiles() == int(_gl.diag_counts().get(&"projectiles", -1)),
		"读口=%d" % _gl.diag_live_projectiles())
	var en_h := _spawn_enemy(&"E_R4_H")
	var en_i := _spawn_enemy(&"E_R4_I")
	var en_j := _spawn_enemy(&"E_R4_J")
	DamagePipeline.settle_budget_override = 1
	_gl.diag_counts()                                       # 立基线
	var f := 3020
	var pipe: DamagePipeline = _gl.pipeline
	pipe.begin_frame(f)
	var _r1: DamageResult = _resolve(_mk_ctx(30201, en_h, 10.0, f))
	var _r2: DamageResult = _resolve(_mk_ctx(30202, en_i, 10.0, f))
	var _r3: DamageResult = _resolve(_mk_ctx(30203, en_j, 10.0, f))
	en_i.dead = true
	pipe.end_frame()
	pipe.begin_frame(f + 1)
	pipe.end_frame()
	for i in 5:
		_gl.diag_live_projectiles()                         # E4 同款序列里穿插 5 次读口
	var pull: Dictionary = _gl.diag_counts()
	var d_def := int(pull.get(&"settles_deferred", -1))
	var d_flh := int(pull.get(&"settles_flushed", -1))
	var d_drn := int(pull.get(&"settles_dropped", -1))
	var d_set := int(pull.get(&"settles", -1))
	var d_enq := int(pull.get(&"settles_enqueued", -1))
	_check("T1-d 读口调用 5 次后差分不被消费（M1：入3 全入队、测试不调 flush_queue 不落地→顺3 冲0 弃0 结0）",
		d_enq == 3 and d_def == 3 and d_flh == 0 and d_drn == 0 and d_set == 0,
		"入%d 顺%d 冲%d 弃%d 结%d" % [d_enq, d_def, d_flh, d_drn, d_set])
	for i in 5:
		_gl.diag_live_projectiles()
	pipe.flush_queue()                                      # 显式冲刷位：落地帽 N=1 只落地队头 1 条（en_h）
	for i in 5:
		_gl.diag_live_projectiles()
	pull = _gl.diag_counts()
	d_def = int(pull.get(&"settles_deferred", -1))
	d_flh = int(pull.get(&"settles_flushed", -1))
	d_drn = int(pull.get(&"settles_dropped", -1))
	d_set = int(pull.get(&"settles", -1))
	_check("T1-d2 显式冲刷落地口径（冲1、结不含冲→结0；顺不重复计；余 2 条在队）",
		d_def == 0 and d_flh == 1 and d_drn == 0 and d_set == 0
			and pipe.queue_depth() == 2,
		"顺+%d 冲%d 弃%d 结%d 深度%d" % [d_def, d_flh, d_drn, d_set, pipe.queue_depth()])
	DamagePipeline.settle_budget_override = -1
	_field_clear()
	var pool := _gl._projectile_pool
	_gl._projectile_pool = null
	_check("T1-e 弹池为空时读口返回 0 不抛错", _gl.diag_live_projectiles() == 0, "")
	_gl._projectile_pool = pool
	if FileAccess.file_exists(HOOK_SRC):
		_check("T1-f 导出挂件源文本不含 diag_counts(（挂件在场时才查）",
			not FileAccess.get_file_as_string(HOOK_SRC).contains("diag_counts("), "")


# ── U2 反应N 差分键 ──────────────────────────────────────────────

func _u2_reaction_key() -> void:
	print("── U2 反应N 差分键 ──")
	var en_a := _spawn_enemy(&"E_R4_RA")
	var en_b := _spawn_enemy(&"E_R4_RB")
	var pipe: DamagePipeline = _gl.pipeline
	_gl.diag_counts()                                       # 立基线
	pipe.begin_frame(3030)
	pipe.resolve_reaction(10.0, 1.0, _mk_ctx(30301, en_a, 10.0, 3030))
	pipe.resolve_reaction(10.0, 1.0, _mk_ctx(30302, en_b, 10.0, 3030))
	pipe.end_frame()
	var pull: Dictionary = _gl.diag_counts()
	_check("U2-a diag_counts 含键 settles_reaction", pull.has(&"settles_reaction"), "")
	_check("U2-b 差分 = 2（两次反应结算）", int(pull.get(&"settles_reaction", -1)) == 2,
		str(pull.get(&"settles_reaction")))
	_check("U2-c 重复拉取归零", int(_gl.diag_counts().get(&"settles_reaction", -1)) == 0, "")
	pipe.begin_frame(3031)
	pipe.resolve_reaction(10.0, 1.0, _mk_ctx(30303, en_a, 10.0, 3031))
	pipe.resolve_reaction(10.0, 1.0, _mk_ctx(30304, en_b, 10.0, 3031))
	pipe.end_frame()
	var line := _diag_line()                                # _diag_format_line 内部拉 diag_counts → 本行差分 = 2
	var rx := RegEx.new()
	rx.compile(" 反应(\\d+)")
	var hits := rx.search_all(line)
	var i_top := line.rfind(" 加首")
	_check("U2-d 反应2 恰一处（ 加首 段之后、后随 M1 行尾新段 入）",
		hits.size() == 1 and hits[0].get_string(1) == "2"
			and i_top >= 0 and i_top < hits[0].get_start()
			and line.substr(hits[0].get_end()).begins_with("  入"),   # 入 段自带前导空格，拼接后再多一个
		line.substr(maxi(line.find(" 结"), 0)).left(48))
	_check("U2-e 既有子串 顺N 冲N 弃N 帽N 位图N 位序不变（反应N 只在其后）",
		_has_order(line, ["顺", "冲", "弃", "帽", "位图", "加首"])
			and i_top >= 0 and line.rfind(" 反应") > i_top, "")
	_check("U2-f 下一行 反应0 且后随 M1 行尾新段", _diag_line().contains(" 反应0  入"), "")
	_field_clear()


func _restore() -> void:
	DamagePipeline.settle_budget_override = _saved_budget
	PerfGovernor.boost_override = _saved_boost
	_field_clear()
	if _gl != null:
		_gl.queue_free()
		await tree.process_frame
