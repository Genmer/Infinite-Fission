# tests/qa_r302_b1_burstland_cases.gd —— R302 M2-B1 用例体（入口运行时加载）。
# 夹具：真 DamagePipeline（两臂各自新建、同种子）+ StubTarget（m1_landing 先例）；
# 真敌臂经 main.tscn 启动 GameLoop 后从 EnemyPool 取怪（r223 先例）。
# 开态臂 settle_budget_override 大值 + time_gate_override=0（headless 确定性）；
# 两臂 burst_land_override 0 / 1，同批票据逐字段对拍。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const SEED := 20261128
const N_TICKETS := 1024
const N_STUB_TARGETS := 64
const N_REAL_TARGETS := 64
const DamageQueueEntry := preload("res://scripts/core/damage/damage_queue_entry.gd")

const RESULT_FIELDS := ["final_value", "is_crit", "killed", "element", "immune",
	"source_uid", "target_uid", "frame_stamp", "pos", "panel_snapshot", "mult_product",
	"local_product", "target_factor", "pool_breakdown", "feel_level", "popup_style",
	"target_tags"]
const AUDIT_FIELDS := ["clamped_add", "clamped_flat", "truncated_mults", "compressed",
	"dedup_defense", "alarm", "ratio", "pool_count", "mult_product"]
const STATS_KEYS := ["settles", "settle_flush", "settle_stale_flush", "settle_land_fresh",
	"alarms", "settle_flush_dead", "settle_flush_reuse", "settle_enqueued",
	"dropped_dead", "dropped_dupe"]     # settle_burst_fast 是专用路径自己的计数，不参与两臂对拍
const CMP_KEYS := ["ledger", "trace", "hp", "deaths", "flash", "stats", "cache_keys",
	"q_after", "landings", "stream0", "randf"]     # pool_delta 两臂按设计不同（见 A6）
# F 跨步落地：段 = [入队相对步, 张数, 序号起点]
const CROSS_N := 250
const CROSS_CAP := 64                    # 落地帽；与过期强制落地帽合计单步派发 ≤ 124，不触事件风暴告警线（128）
const CROSS_STALE_CAP := 60              # 过期强制落地帽
const CROSS_KILL_HP := 10.0              # 前三个桩目标：冲刷途中死亡 → 其后票据落地弃（不占帽）
const CROSS_MAX_STEPS := 40
const EXPECTED_CASES := 46               # 用例数守卫（Z9）


# 结算目标桩（Enemy 子类——DamageContext.target 硬类型）；take_result 只扣血记账。
class StubTarget extends Enemy:
	var trace = null

	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true
		if trace != null:
			trace.append([uid, p_r.final_value, p_r.is_crit, randf()])


# 落地完成间谍：占位上 set_landing，落地时统一 run（计数 SettleLanding 执行次数）
class LandingSpy extends RefCounted:
	var calls: Array = []

	func run(_p_target: Node2D, _p_result: DamageResult) -> void:
		calls.append(1)


# 落地顺序间谍：记落地回调拿到的结果 source_uid（验冲刷先入先出）
class OrderSpy extends RefCounted:
	var order: Array = []

	func run(_p_target: Node2D, p_r: DamageResult) -> void:
		order.append(int(p_r.source_uid))


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _pipe: DamagePipeline = null
var _targets: Array[StubTarget] = []
var _nodes: Array[Node2D] = []
var _ledger: Array = []
var _spy: LandingSpy = null
var _gl: GameLoop = null
var _main: Node = null
var _released: Array[Enemy] = []
var _real: Array[Enemy] = []
var _kill_n: int = 0
var _completed := false                 # run() 走到最后一条语句才置真：入口据此判「中途脚本错误」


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
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _stat(p_key: String) -> int:
	return int(_pipe._stats.get(p_key, 0))


func _on_damage(p_r: DamageResult) -> void:
	_ledger.append(_snap_result(p_r))


func _snap_result(p_r: DamageResult) -> Dictionary:
	var out := {}
	for f in RESULT_FIELDS:
		var v: Variant = p_r.get(f)
		if v is float:
			out[f] = var_to_bytes(v)
		elif v is Array or v is Dictionary:
			out[f] = v.duplicate()
		else:
			out[f] = v
	var a := p_r.audit
	for f in AUDIT_FIELDS:
		var av: Variant = a.get(f) if a != null else null
		if av is float:
			out["a_" + f] = var_to_bytes(av)
		elif av is Array:
			out["a_" + f] = (av as Array).duplicate()
		else:
			out["a_" + f] = av
	return out


func _on_kill(_p_e: Enemy) -> void:
	_kill_n += 1


func _teardown_stubs() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	_nodes.clear()
	_pipe = null
	_spy = null


func _mk_stub_targets() -> void:
	_targets.clear()
	_nodes.clear()
	for i in range(N_STUB_TARGETS):
		var t := StubTarget.new()
		t.uid = 5000 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = Vector2(360.0 + 40.0 * float(i % 8), 640.0 + 40.0 * float(i) / 8.0)
		tree.root.add_child(t)
		_targets.append(t)
		_nodes.append(t)


func _hp_seq() -> Array:
	var out: Array = []
	for t in _targets:
		out.append(t.hp)
	return out


func _death_seq() -> Array:
	var out: Array = []
	for t in _targets:
		out.append(t.dead)
	return out


func _open(p_budget: int = 4096) -> void:
	DamagePipeline.settle_budget_override = p_budget
	DamagePipeline.time_gate_override = 0


func _restore_statics() -> void:
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.time_gate_override = int(_saved.time_gate)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.burst_land_override = int(_saved.burst_land)
	DamagePipeline.land_probe = bool(_saved.probe)
	GameConfig.frame_stamp = int(_saved.frame)
	seed(int(_saved.gseed))


# ── 桩目标臂：同一批票据按 burst_land_override 0/1 各跑一遍 ──────────────
func _stub_arm(p_fast: bool, p_pre_dead: bool, p_reuse: bool) -> Dictionary:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_stub_targets()
	var trace: Array = []
	for t in _targets:
		t.trace = trace
	_targets[0].hp = 20.0                     # 必杀目标：冲刷途中死亡 → 落地弃
	_targets[1].hp = 20.0
	_targets[2].hp = 20.0
	if p_pre_dead:
		_targets[3].dead = true               # 入队丢弃分支（dropped_dead）
	_spy = LandingSpy.new()
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage)
	seed(SEED)
	DamagePipeline.burst_land_override = 1 if p_fast else 0
	var f := int(_saved.frame) + 1
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	var pool0: int = _pipe._ctx_pool.size()
	for i in range(N_TICKETS):
		var t := _targets[i % _targets.size()]
		var ph := _pipe.enqueue_burst(700000 + i, t, t.uid, f, 3.0 + float(i % 7), 0, t.position)
		if ph != null:
			_pipe.set_landing(ph, _spy)
	if p_reuse:
		_targets[5].uid = 990011              # 入队后 uid 复用 → 落地复验丢弃
	_pipe.flush_queue()
	var q_after: int = _pipe._resolved_queue.size()
	var keys: Array = _pipe._idempotent_cache.keys()
	keys.sort()
	for _i in 16:
		if _pipe._resolved_queue.is_empty():
			break
		_pipe.dispatch_resolved_frame()
	var stats := {}
	for k in STATS_KEYS:
		stats[k] = _stat(k)
	var out := {
		"ledger": _ledger.duplicate(true),
		"trace": trace.duplicate(true),
		"hp": _hp_seq(),
		"deaths": _death_seq(),
		"flash": [],
		"stats": stats,
		"cache_keys": keys,
		"q_after": q_after,
		"landings": _spy.calls.size(),
		"pool_delta": _pipe._ctx_pool.size() - pool0,
		"stream0": int(_pipe._rng_streams[0].state),
		"randf": randf(),
		"burst_fast": _stat("settle_burst_fast"),
	}
	EventBus.damage_resolved.disconnect(_on_damage)
	_teardown_stubs()
	return out


# ── 真敌臂：池怪含 KIN 抗性 / KIN 免疫 / 精英 tag，1024 张票据对拍 ─────────
func _boot_scene() -> void:
	_main = load(MAIN_SCENE).instantiate()
	tree.root.add_child(_main)
	await tree.process_frame
	await tree.process_frame
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)


func _spawn_real(p_i: int, p_hp: float) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	var d := EnemyData.new()
	d.id = StringName("E_R302_B1_%d" % p_i)
	d.display_name = "R302 B1 夹具"
	d.hp_base = p_hp
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.25, 0.0, 0.5, 0.0]          # KIN 25% 抗性——票据恒 KIN，走抗性读取
	if p_i % 16 == 1:
		d.elem_immune = 1                     # 位 0 = KIN——免疫分支（伤害归零 + IMMUNE 表现）
	e.spawn(d, 1, GameConst.TAG_ELITE if p_i % 8 == 2 else 0)
	e.position = Vector2(360.0 + 40.0 * float(p_i % 8), 640.0 + 40.0 * float(p_i) / 8.0)
	e._fade_left = 0.0
	e.modulate.a = 1.0
	_released.append(e)
	return e


func _release_reals() -> void:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	for e in _released:
		if is_instance_valid(e) and not e.dead:
			pool.release(e)
	_released.clear()
	_real.clear()


func _real_seq() -> Array:
	var out: Array = []
	for e in _real:
		out.append([e.hp, e.dead, e._flash_left, e._wobble_left, e._hit_jolt_left,
			e._hit_jolt_dir, e.tags])
	return out


func _real_arm(p_fast: bool) -> Dictionary:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_ledger.clear()
	_kill_n = 0
	EventBus.damage_resolved.connect(_on_damage)
	EventBus.enemy_killed.connect(_on_kill)
	seed(SEED)
	DamagePipeline.burst_land_override = 1 if p_fast else 0
	for i in range(N_REAL_TARGETS):
		_real.append(_spawn_real(i, 1.0e9))
	var f := int(_saved.frame) + 1
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	var pool0: int = _pipe._ctx_pool.size()
	for i in range(N_TICKETS):
		var t := _real[i % _real.size()]
		_pipe.enqueue_burst(800000 + i, t, t.uid, f, 3.0 + float(i % 7), 0, t.position)
	_pipe.flush_queue()
	var q_after: int = _pipe._resolved_queue.size()
	var keys: Array = _pipe._idempotent_cache.keys()
	keys.sort()
	for _i in 16:
		if _pipe._resolved_queue.is_empty():
			break
		_pipe.dispatch_resolved_frame()
	var stats := {}
	for k in STATS_KEYS:
		stats[k] = _stat(k)
	var out := {
		"ledger": _ledger.duplicate(true),
		"trace": [],
		"hp": [],
		"deaths": [],
		"flash": _real_seq(),
		"stats": stats,
		"cache_keys": keys,
		"q_after": q_after,
		"landings": 0,
		"pool_delta": _pipe._ctx_pool.size() - pool0,
		"stream0": int(_pipe._rng_streams[0].state),
		"randf": randf(),
		"kills": _kill_n,
	}
	EventBus.damage_resolved.disconnect(_on_damage)
	EventBus.enemy_killed.disconnect(_on_kill)
	_release_reals()
	_pipe = null
	return out

# ── W 环形数组白盒：弹出条目在飞行途中不得被新入队复用（评审 A） ─────────────
func _w_ring_alias() -> void:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_stub_targets()
	DamagePipeline.queue_override = 1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = 4096
	var f := int(_saved.frame) + 1
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	var t0 := _targets[0]
	var s0 := {}
	for k in ["settle_enqueued", "settle_land_fresh", "settle_flush", "settle_flush_dead",
		"settle_flush_reuse"]:
		s0[k] = _stat(k)
	var i := 0
	while _pipe._q_ring.size() == 0 or _pipe._q_size < _pipe._q_ring.size():
		_enq_ctx(710000 + i, t0, f, 5.0)
		i += 1
	var ring_n := int(_pipe._q_ring.size())
	_check("W1 环满且非空（0 < _q_size == _q_ring.size() == 入队条数）",
		int(_pipe._q_size) > 0 and int(_pipe._q_size) == ring_n and int(_pipe._q_size) == i,
		"size=%d ring=%d 入队=%d" % [int(_pipe._q_size), ring_n, i])
	var e: DamageQueueEntry = _pipe._q_pop()
	var old_head := (int(_pipe._q_head) - 1 + ring_n) % ring_n
	var slot_empty := _pipe._q_ring[old_head] == null
	var e_frame := int(e.enq_frame)
	var e_source := int(e.source)
	var e_base := float(e.ctx.base_atk)
	var t1 := _targets[1]
	_enq_ctx(720001, t1, f, 7.0)                  # 弹出条目在飞，此刻再入队一条
	var intact := e.ctx != null and int(e.enq_frame) == e_frame \
		and int(e.source) == e_source and float(e.ctx.base_atk) == e_base
	_check("W2 弹出条目未被入队复用（ctx/enq_frame/source/base_atk 保真）", intact,
		"e.ctx=%s enq=%d/%d source=%d/%d base=%s/%s" % [str(e.ctx != null), int(e.enq_frame),
		e_frame, int(e.source), e_source,
		str(e.ctx.base_atk if e.ctx != null else -1.0), str(e_base)])
	# 环满时新尾正是刚弹出的槽：槽里现在是新条目（自由表取的或新建的对象），不是在飞的那条
	var in_ring := false
	for j in range(int(_pipe._q_size)):
		if _pipe._q_ring[(int(_pipe._q_head) + j) % ring_n] == e:
			in_ring = true
	_check("W2b 弹出即离环（弹出后槽为空；再入队后环内没有在飞条目的对象）",
		slot_empty and not in_ring and int(_pipe._q_size) == ring_n,
		"slot_empty=%s in_ring=%s size=%d" % [str(slot_empty), str(in_ring), int(_pipe._q_size)])
	if intact:
		var tail_e: DamageQueueEntry = _pipe._q_ring[(int(_pipe._q_head) + int(_pipe._q_size) - 1) % ring_n]
		_pipe._land_entry(e, false)
		_check("W2c 在飞条目落地收尾后，新入队的尾条目完好（kind/ctx/目标/伤害保真）",
			tail_e.ctx != null and tail_e.ctx.target == t1 and is_equal_approx(tail_e.ctx.base_atk, 7.0)
				and int(_pipe._q_size) == ring_n,
			"ctx=%s size=%d" % [str(tail_e != null and tail_e.ctx != null), int(_pipe._q_size)])
		while _pipe._q_size > 0:
			_pipe.flush_queue()
		var enq := _stat("settle_enqueued") - int(s0.settle_enqueued)
		var fresh := _stat("settle_land_fresh") - int(s0.settle_land_fresh)
		var flh := _stat("settle_flush") - int(s0.settle_flush)
		var dead := _stat("settle_flush_dead") - int(s0.settle_flush_dead)
		var reuse := _stat("settle_flush_reuse") - int(s0.settle_flush_reuse)
		_check("W3 守恒式：入队增量 = 结 + 冲 + 落地弃 + 复用弃",
			enq == fresh + flh + dead + reuse,
			"enq=%d fresh=%d flh=%d dead=%d reuse=%d" % [enq, fresh, flh, dead, reuse])
		var ring_ok := true
		for j in range(_pipe._q_size):
			var slot: DamageQueueEntry = _pipe._q_ring[(_pipe._q_head + j) % ring_n]
			if slot == null or (slot.kind == slot.KIND_CTX and slot.ctx == null):
				ring_ok = false
		var free_ok := int(_pipe._q_free.size()) <= ring_n
		_check("W4 队空且环内活跃槽位对象完好、自由表不超环长、冲刷闸已放",
			ring_ok and int(_pipe._q_size) == 0 and not bool(_pipe._flushing) and free_ok,
			"ring_ok=%s size=%d flushing=%s free=%d" % [str(ring_ok), int(_pipe._q_size),
			str(_pipe._flushing), int(_pipe._q_free.size())])
		_check("W5 弹出条目落自己目标（t0 −%d）、新条目落新目标（t1 −7）" % (ring_n * 5),
			absf(t0.hp - (1.0e9 - 5.0 * float(ring_n))) < 1e-6 and absf(t1.hp - (1.0e9 - 7.0)) < 1e-6,
			"t0=%s t1=%s" % [str(t0.hp), str(t1.hp)])
	DamagePipeline.queue_override = -1
	DamagePipeline.time_gate_override = -1
	DamagePipeline.landing_cap_override = -1
	_teardown_stubs()


func _enq_ctx(p_source: int, p_target: Enemy, p_frame: int, p_atk: float) -> void:
	# 经 resolve 入队一条完整上下文的条目（暴击率 0：不消费管线流）
	var ctx := DamageContext.make()
	ctx.source_uid = p_source
	ctx.target = p_target
	ctx.target_uid = p_target.uid
	ctx.frame_stamp = p_frame
	ctx.base_atk = p_atk
	ctx.crit_chance = 0.0
	ctx.pos = p_target.position
	_pipe.resolve(ctx)


# ── P 开态派发帽：混合队列一步落 落地帽 + 过期强制落地帽 条，一次派发不得截断（评审 A） ──
func _p_dispatch_cap() -> void:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_stub_targets()
	DamagePipeline.queue_override = 1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = 128
	DamagePipeline.stale_force_cap = 128
	var f := int(_saved.frame) + 3
	var half := 128
	_pipe.begin_frame(f, true)
	for i in half:
		_enq_ctx(750000 + i, _targets[i % _targets.size()], f, 5.0)
	var f2 := f + DamagePipeline.settle_stale_frame_now() + 1
	_pipe.begin_frame(f2, true)
	for i in half:
		_enq_ctx(760000 + i, _targets[(i + 8) % _targets.size()], f2, 5.0)
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage)
	_pipe.flush_queue()
	var landed := _pipe.last_flush_landed()
	var queued := int(_pipe._resolved_queue.size())
	_pipe.dispatch_resolved_frame()
	var emitted := _ledger.size()
	var left := int(_pipe._resolved_queue.size())
	EventBus.damage_resolved.disconnect(_on_damage)
	_check("P1 混合队列一步落地 == 过期强制落地帽 + 落地帽（%d 条过期 + %d 条未过期）" % [half, half],
		landed == half * 2 and queued == half * 2, "landed=%d queued=%d" % [landed, queued])
	_check("P2 一次派发全部发出、派发队清空（派发帽 = 落地帽 + 过期强制落地帽 + 表值）",
		emitted == half * 2 and left == 0, "emitted=%d left=%d" % [emitted, left])
	_check("P3 过期条与未过期条各占各的预算（settle_stale_flush、settle_land_fresh 各 == 128）",
		_stat("settle_stale_flush") == half and _stat("settle_land_fresh") == half,
		"stale_flush=%d fresh=%d" % [_stat("settle_stale_flush"), _stat("settle_land_fresh")])
	DamagePipeline.queue_override = -1
	DamagePipeline.time_gate_override = -1
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	_teardown_stubs()


func _stat_fast(p_arm: Dictionary) -> int:
	return int(p_arm.get("burst_fast", 0))


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override,
		"time_gate": DamagePipeline.time_gate_override,
		"cap": DamagePipeline.landing_cap_override,
		"qov": DamagePipeline.queue_override,
		"stale": DamagePipeline.stale_force_cap,
		"burst_land": DamagePipeline.burst_land_override,
		"probe": DamagePipeline.land_probe,
		"frame": GameConfig.frame_stamp,
		"gseed": randi()}
	PerfGovernor.set_process(false)
	_open()
	_w_ring_alias()
	_p_dispatch_cap()
	print("── A 专用 vs 通用落地路径对拍（桩目标 1024 张票据） ──")
	_a_stub_compare()
	print("── C 丢弃分支（预死目标入队弃 / uid 复用落地弃） ──")
	_c_drop_branches()
	print("── D 开关与探针读口 ──")
	_d_switch_probe()
	print("── F 跨步落地对拍（票据第 f 步入队，第 f+3 / f+13 步起冲刷） ──")
	_f_cross_step()
	_restore_statics()
	print("── R 真敌臂对拍（池怪 1024 张票据，含抗性/免疫/精英） ──")
	_open()
	await _boot_scene()
	_r_real_compare()
	_gl.state = GameConst.GameStatus.MENU
	_release_reals()
	_main.queue_free()
	await tree.process_frame
	_restore_statics()
	_check("Z9 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
			% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_completed = true


func _a_stub_compare() -> void:
	var g0 := _stub_arm(false, false, false)
	var g1 := _stub_arm(true, false, false)
	var bad := _first_diff_key(g0, g1)
	_check("A1 两臂结果逐字段相同（结果 17 字段 + audit 9 字段 + 血量/死亡/轨迹）",
		bad == "", "首异键=%s" % bad)
	var n1 := int(g1.stats.settles)
	_check("A2 夹具有效：真结算 = 冲刷落地数 = 派发事件数 = 落地完成执行数（内部一致）",
		n1 > 900 and (g1.ledger as Array).size() == n1 and int(g1.q_after) == n1
			and int(g1.landings) == n1 and (g1.trace as Array).size() == n1,
		"settles=%d ledger=%d q=%d landings=%d" % [n1, (g1.ledger as Array).size(),
		int(g1.q_after), int(g1.landings)])
	_check("A3 两臂 _stats 各键增量相同", _stats_eq(g0.stats, g1.stats),
		_stats_diff(g0.stats, g1.stats))
	_check("A3b settle_burst_fast：通用臂 0、专用臂 == 真结算数",
		_stat_fast(g0) == 0 and _stat_fast(g1) == n1,
		"fast %d/%d settles=%d" % [_stat_fast(g0), _stat_fast(g1), n1])
	_check("A4 两臂幂等缓存键集合相同（各 %d 键）、_resolved_queue 长度相同（G3）",
		(g0.cache_keys as Array) == (g1.cache_keys as Array)
			and (g0.cache_keys as Array).size() == N_TICKETS
			and int(g0.q_after) == int(g1.q_after),
		"keys %d/%d q %d/%d" % [(g0.cache_keys as Array).size(),
		(g1.cache_keys as Array).size(), int(g0.q_after), int(g1.q_after)])
	_check("A5 两臂 SettleLanding 执行次数相同且 == 真结算数",
		int(g0.landings) == int(g1.landings) and int(g1.landings) == n1,
		"landings=%d/%d settles=%d" % [int(g0.landings), int(g1.landings), n1])
	# 新建管线的 ctx 池是空的：通用路径首次落地建 1 个 ctx，还池后留在池里（水位 0→1，之后不变）；
	# 专用路径不碰池
	_check("A6 专用臂 _ctx_pool 水位不变（Δ=0）、通用臂 Δ=1、管线流 0 终态相同、全局流哨兵相同",
		int(g1.pool_delta) == 0 and int(g0.pool_delta) == 1
			and int(g0.stream0) == int(g1.stream0)
			and float(g0.randf) == float(g1.randf),
		"pool %d/%d stream0 %s/%s" % [int(g0.pool_delta), int(g1.pool_delta),
		str(g0.stream0), str(g1.stream0)])
	_check("A7 必杀目标死亡序列与血量序列逐位相同（含死亡后的落地弃）",
		(g0.deaths as Array) == (g1.deaths as Array) and (g0.hp as Array) == (g1.hp as Array)
			and int(g1.stats.settle_flush_dead) == int(g0.stats.settle_flush_dead)
			and int(g1.stats.settle_flush_dead) > 0,
		"dead=%d/%d" % [int(g0.stats.settle_flush_dead), int(g1.stats.settle_flush_dead)])


func _c_drop_branches() -> void:
	var g0 := _stub_arm(false, true, true)
	var g1 := _stub_arm(true, true, true)
	var bad := _first_diff_key(g0, g1)
	_check("C1 丢弃分支两臂逐字段相同（ledger/血量/计数/键集合）", bad == "", "首异键=%s" % bad)
	_check("C2 预死目标入队弃（dropped_dead 16）与 uid 复用落地弃（settle_flush_reuse >0）两臂计数相同",
		int(g0.stats.dropped_dead) == int(g1.stats.dropped_dead)
			and int(g0.stats.dropped_dead) == 16
			and int(g0.stats.settle_flush_reuse) == int(g1.stats.settle_flush_reuse)
			and int(g1.stats.settle_flush_reuse) > 0,
		"dropped_dead=%d/%d reuse=%d/%d" % [int(g0.stats.dropped_dead),
		int(g1.stats.dropped_dead), int(g0.stats.settle_flush_reuse),
		int(g1.stats.settle_flush_reuse)])


func _d_switch_probe() -> void:
	DamagePipeline.burst_land_override = -1
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_stub_targets()
	_open(8)
	DamagePipeline.land_probe = true
	DamagePipeline.landing_cap_override = 64
	var f := int(_saved.frame) + 2
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	for i in range(10):
		var t := _targets[i]
		_pipe.enqueue_burst(730000 + i, t, t.uid, f, 4.0, 0, t.position)
	_pipe.flush_queue()
	var n_fast := int(_pipe.land_stats().get("land_fast_n", 0))
	_check("D1 默认开关（-1）：开态 settle_burst_fast 增量 == 票据落地条数 == land_fast_n",
		_stat("settle_burst_fast") == 10 and n_fast == 10,
		"fast=%d probe=%d" % [_stat("settle_burst_fast"), n_fast])
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_stub_targets()
	_open(8)
	DamagePipeline.land_probe = true
	DamagePipeline.landing_cap_override = 64
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	for i in range(10):
		var t := _targets[i]
		_pipe.enqueue_burst(740000 + i, t, t.uid, f, 4.0, 0, t.position)
	DamagePipeline.queue_override = 0            # 关态冲刷：门已关分支，不进新路径
	_pipe.flush_queue()
	_check("D2 关态冲刷（queue_override=0）：settle_burst_fast == 0、land_fast_n == 0、条目全落",
		_stat("settle_burst_fast") == 0
			and int(_pipe.land_stats().get("land_fast_n", 0)) == 0
			and _pipe.queue_depth() == 0,
		"fast=%d probe=%d depth=%d" % [_stat("settle_burst_fast"),
		int(_pipe.land_stats().get("land_fast_n", 0)), _pipe.queue_depth()])
	DamagePipeline.land_probe = false
	DamagePipeline.queue_override = -1
	DamagePipeline.landing_cap_override = -1
	_teardown_stubs()


func _r_real_compare() -> void:
	# 敌人 uid 由全局计数器分配：两臂之间复原，否则结果里的 target_uid 对不上
	var uid0: int = GameConst._uid_counter
	var r0 := _real_arm(false)
	GameConst._uid_counter = uid0
	var r1 := _real_arm(true)
	var bad := _first_diff_key(r0, r1)
	_check("R1 真敌两臂逐字段相同（结果/audit/抗性/免疫/精英 tag/闪白字段）",
		bad == "", "首异键=%s" % bad)
	_check("R2 夹具有效：真敌臂真结算 1024 条、enemy_killed 两臂同为 0（血量 1e9 不死）",
		int(r1.stats.settles) == N_TICKETS and int(r0.kills) == 0 and int(r1.kills) == 0,
		"settles=%d kills=%d/%d" % [int(r1.stats.settles), int(r0.kills), int(r1.kills)])
	_check("R3 免疫分支生效（immune 结果 final_value == 0）", _immune_check(r1),
		"")
	_check("R4 KIN 25% 抗性生效（非免疫结果 final_value == panel × 0.75）",
		_ratio_check(r1), "")


func _immune_check(p_arm: Dictionary) -> bool:
	var seen := false
	for snap in (p_arm.ledger as Array):
		if bool(snap.immune):
			seen = true
			if bytes_to_var(snap.final_value) != 0.0:
				return false
	return seen


func _ratio_check(p_arm: Dictionary) -> bool:
	var seen := false
	for snap in (p_arm.ledger as Array):
		if not bool(snap.immune):
			var fv: float = bytes_to_var(snap.final_value)
			var pv: float = bytes_to_var(snap.panel_snapshot)
			if pv > 0.0:
				seen = true
				if absf(fv / pv - 0.75) > 1e-9:
					return false
	return seen


func _stats_eq(p_a: Dictionary, p_b: Dictionary) -> bool:
	for k in STATS_KEYS:
		if int(p_a.get(k, 0)) != int(p_b.get(k, 0)):
			return false
	return true


func _stats_diff(p_a: Dictionary, p_b: Dictionary) -> String:
	for k in STATS_KEYS:
		if int(p_a.get(k, 0)) != int(p_b.get(k, 0)):
			return "%s %d/%d" % [k, int(p_a.get(k, 0)), int(p_b.get(k, 0))]
	return ""


func _first_diff_key(p_a: Dictionary, p_b: Dictionary) -> String:
	for k in CMP_KEYS:
		if p_a.get(k) != p_b.get(k):
			return String(k)
	if p_a.get("kills", 0) != p_b.get("kills", 0):
		return "kills"
	return ""


# ── F 跨步落地：票据第 f 步入队、第 f+wait 步起冲刷（评审 R1 I1） ─────────────
# 每步：冲刷 → 一次派发清空 → end_frame 落账。steps 每项 = [本步落地条数, 本步派发条数,
# 步末队列深度, 本步 _delay_peak_flush, damage.delay_peak_run 累计增量, settle_stale_flush 累计]
func _cross_arm(p_fast: bool, p_wait: int, p_f0: int, p_segments: Array) -> Dictionary:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_stub_targets()
	var trace: Array = []
	for t in _targets:
		t.trace = trace
	for j in 3:
		_targets[j].hp = CROSS_KILL_HP
	var spy := LandingSpy.new()
	var ord := OrderSpy.new()
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage)
	seed(SEED)
	DamagePipeline.burst_land_override = -1 if p_fast else 0
	DamagePipeline.landing_cap_override = CROSS_CAP
	DamagePipeline.stale_force_cap = CROSS_STALE_CAP
	var pool0: int = _pipe._ctx_pool.size()
	var dbg0: int = DebugStats.get_counter(&"damage.delay_peak_run")
	var keys: Array = []
	var prev_off := -1
	for seg in p_segments:
		var off := int(seg[0])
		if off != prev_off:
			GameConfig.frame_stamp = p_f0 + off
			_pipe.begin_frame(p_f0 + off, true)
			prev_off = off
		for k in int(seg[1]):
			var i: int = int(seg[2]) + k
			var t := _targets[i % _targets.size()]
			var ph := _pipe.enqueue_burst(770000 + i, t, t.uid, p_f0 + off,
				3.0 + float(i % 7), 0, t.position)
			if ph != null:
				_pipe.set_landing(ph, spy)
				_pipe.set_landing(ph, ord)
		keys.append_array(_pipe._idempotent_cache.keys())    # 缓存每步 begin_frame 清空：逐段取
	keys.sort()
	var steps: Array = []
	for k in CROSS_MAX_STEPS:
		GameConfig.frame_stamp = p_f0 + p_wait + k
		_pipe.begin_frame(p_f0 + p_wait + k, true)
		_pipe.flush_queue()
		var landed := int(_pipe.last_flush_landed())
		var peak_flush := int(_pipe._delay_peak_flush)
		var emitted0 := _ledger.size()
		while not _pipe._resolved_queue.is_empty():
			_pipe.dispatch_resolved_frame()
		var left := int(_pipe._q_size)
		_pipe.end_frame()
		EventBus.end_frame()
		steps.append([landed, _ledger.size() - emitted0, left, peak_flush,
			DebugStats.get_counter(&"damage.delay_peak_run") - dbg0, _stat("settle_stale_flush")])
		if left == 0 and _pipe._resolved_queue.is_empty():
			break
	var stats := {}
	for k in ["settles", "settle_deferred"] + STATS_KEYS:    # settle_burst_fast 两臂按设计不同，另记
		stats[k] = _stat(k)
	var out := {
		"ledger": _ledger.duplicate(true),
		"trace": trace.duplicate(true),
		"hp": _hp_seq(),
		"deaths": _death_seq(),
		"flash": [],
		"stats": stats,
		"cache_keys": keys,
		"q_after": int(_pipe._q_size),
		"landings": spy.calls.size(),
		"pool_delta": _pipe._ctx_pool.size() - pool0,
		"stream0": int(_pipe._rng_streams[0].state),
		"randf": randf(),
		"burst_fast": _stat("settle_burst_fast"),
		"order": ord.order.duplicate(),
		"steps": steps,
	}
	EventBus.damage_resolved.disconnect(_on_damage)
	_teardown_stubs()
	return out


# 独立参照（不读管线内部状态）：队首优先；过期条先吃过期强制落地帽，强制额用完后的过期条与其余条目
# 吃落地帽；死目标落地弃不占帽。steps 每项 = [本步落地条数, 步末队列深度, settle_stale_flush 累计]；
# peaks 每项 = [本步峰值, 累计峰值]
func _cross_ref(p_wait: int, p_segments: Array, p_win: int) -> Dictionary:
	var hp: Array = []
	var dead: Array = []
	for j in N_STUB_TARGETS:
		hp.append(CROSS_KILL_HP if j < 3 else 1.0e9)
		dead.append(false)
	var queue: Array = []
	for seg in p_segments:
		for k in int(seg[1]):
			queue.append([int(seg[2]) + k, int(seg[0])])
	var pos := 0
	var order: Array = []
	var steps: Array = []
	var peaks: Array = []
	var stale_n := 0
	var peak_run := 0
	for k in CROSS_MAX_STEPS:
		var settle_left := CROSS_CAP
		var stale_left := CROSS_STALE_CAP
		var landed := 0
		var peak := 0
		while pos < queue.size():
			var waited: int = p_wait + k - int(queue[pos][1])
			var forced := waited > p_win and stale_left > 0
			if not forced and settle_left <= 0:
				break
			var i: int = int(queue[pos][0])
			pos += 1
			var j := i % N_STUB_TARGETS
			if dead[j]:
				continue
			hp[j] = float(hp[j]) - (3.0 + float(i % 7))
			if float(hp[j]) <= 0.0:
				dead[j] = true
			landed += 1
			order.append(i)
			peak = maxi(peak, waited)
			if forced:
				stale_left -= 1
			else:
				settle_left -= 1
			if waited > p_win:
				stale_n += 1
		peak_run = maxi(peak_run, peak)
		steps.append([landed, queue.size() - pos, stale_n])
		peaks.append([peak, peak_run])
		if pos >= queue.size():
			break
	return {"steps": steps, "peaks": peaks, "order": order, "dead": dead, "stale_n": stale_n}


func _cross_diff(p_a: Dictionary, p_b: Dictionary) -> String:
	var k := _first_diff_key(p_a, p_b)
	if k != "":
		return k
	for extra in ["order", "steps"]:
		if p_a.get(extra) != p_b.get(extra):
			return extra
	return ""


func _cross_steps_diff(p_arm: Dictionary, p_ref: Dictionary) -> String:
	var steps: Array = p_arm.steps
	var ref: Array = p_ref.steps
	if steps.size() != ref.size():
		return "步数 %d/%d" % [steps.size(), ref.size()]
	for k in steps.size():
		var s: Array = steps[k]
		var r: Array = ref[k]
		var pk: Array = p_ref.peaks[k]
		if int(s[0]) != int(r[0]) or int(s[1]) != int(s[0]) or int(s[2]) != int(r[1]) \
				or int(s[3]) != int(pk[0]) or int(s[4]) != int(pk[1]) or int(s[5]) != int(r[2]):
			return "第 %d 步 [落地,派发,余量,本步峰值,累计峰值,过期落地累计]=%s ≠ 参照 [%d,-,%d,%d,%d,%d]" % [
				k, str(s), int(r[0]), int(r[1]), int(pk[0]), int(pk[1]), int(r[2])]
	return ""


func _seq_diff_pos(p_a: Array, p_b: Array) -> int:
	var n := mini(p_a.size(), p_b.size())
	for k in n:
		if p_a[k] != p_b[k]:
			return k
	return -1 if p_a.size() == p_b.size() else n


# 单组 6 条断言：两臂逐字段 / 夹具有效 / 先入先出 / 逐步落地条数 / 计数 / 路径计数
# p_age：0 = 单龄未过期（settle_stale_flush 应为 0）/ 1 = 单龄过期（应 == 真结算数）/ 2 = 混龄（只比参照）
func _f_case(p_id: int, p_wait: int, p_segments: Array, p_desc: String, p_slot: int,
		p_age: int) -> void:
	var f0 := int(_saved.frame) + 100 + p_slot * 100
	var g0 := _cross_arm(false, p_wait, f0, p_segments)
	var g1 := _cross_arm(true, p_wait, f0, p_segments)
	var total := 0
	for seg in p_segments:
		total += int(seg[1])
	var win := DamagePipeline.settle_stale_frame_now()
	var ref := _cross_ref(p_wait, p_segments, win)
	var ledger: Array = g1.ledger
	var order: Array = g1.order
	var steps: Array = g1.steps
	var last: Array = steps[steps.size() - 1]
	var peaks: Array = ref.peaks
	var last_peak: Array = peaks[peaks.size() - 1]
	var n_real := int(g1.stats.settles)
	var n_dead := int(g1.stats.settle_flush_dead)
	var stale_flush := int(g1.stats.settle_stale_flush)
	var peak_run := int(last_peak[1])
	var tag := "F%d %s" % [p_id, p_desc]
	var bad := _cross_diff(g0, g1)
	_check("%s-1 两臂逐字段相同（结果 17 字段 + audit 9 字段 + 血量/死亡/轨迹/计数/键集合/落地顺序/逐步读数）" % tag,
		bad == "", "首异键=%s" % bad)
	var landed_seq: Array = []
	for r in ref.steps:
		landed_seq.append(int(r[0]))
	_check("%s-2 夹具有效：真结算 == 结果数 == 落地完成数 == 落地顺序长度；真结算 + 落地弃 == 票据 %d；顺延 == 票据数；末步队空、键数 == 票据数、死亡序列 == 参照" % [tag, total],
		n_real > 0 and ledger.size() == n_real and int(g1.landings) == n_real and order.size() == n_real
			and n_real + n_dead == total and int(g1.stats.settle_deferred) == total
			and int(g1.q_after) == 0 and int(last[2]) == 0 and (g1.cache_keys as Array).size() == total
			and int(g1.stats.dropped_dead) == 0 and int(g1.stats.dropped_dupe) == 0
			and (g1.deaths as Array) == (ref.dead as Array),
		"settles=%d ledger=%d landings=%d order=%d 落地弃=%d 票据=%d 顺延=%d q=%d keys=%d" % [
			n_real, ledger.size(), int(g1.landings), order.size(), n_dead, total,
			int(g1.stats.settle_deferred), int(g1.q_after), (g1.cache_keys as Array).size()])
	var seq: Array = []
	var oseq: Array = []
	for snap in ledger:
		seq.append(int(snap.source_uid) - 770000)
	for v in order:
		oseq.append(int(v) - 770000)
	_check("%s-3 冲刷严格先入先出：结果 source_uid 序 == 落地回调序 == 参照序" % tag,
		seq == oseq and oseq == (ref.order as Array),
		"首异位 结果/回调=%d 回调/参照=%d" % [_seq_diff_pos(seq, oseq),
			_seq_diff_pos(oseq, ref.order as Array)])
	var d0 := _cross_steps_diff(g0, ref)
	var d1 := _cross_steps_diff(g1, ref)
	_check("%s-4 逐步落地条数 == 参照 %s（落地帽 %d / 过期强制落地帽 %d / 过期窗 %d；每步派发 == 落地；步末余量、顺延峰值同）" % [
			tag, str(landed_seq), CROSS_CAP, CROSS_STALE_CAP, win],
		d0 == "" and d1 == "", "通用臂：%s 专用臂：%s" % [d0, d1])
	_check("%s-5 计数：settle_flush == 真结算 %d；settle_stale_flush == 参照 %d（%s）；settle_land_fresh == 0；首步 _delay_peak_flush == %d；damage.delay_peak_run 增量 == 参照末值 %d、两臂相同" % [
			tag, n_real, int(ref.stale_n),
			"单龄未过期：应为 0" if p_age == 0 else ("单龄过期：应 == 真结算数" if p_age == 1 else "混龄"),
			p_wait, peak_run],
		int(g1.stats.settle_flush) == n_real and stale_flush == int(ref.stale_n)
			and (p_age == 2 or stale_flush == (0 if p_age == 0 else n_real))
			and int(g1.stats.settle_land_fresh) == 0 and int(steps[0][3]) == p_wait
			and int(last[4]) == peak_run
			and int((g0.steps as Array)[steps.size() - 1][4]) == int(last[4]),
		"flush=%d stale_flush=%d/%d fresh=%d 首步峰值=%d 累计峰值 %d/%d/%d" % [
			int(g1.stats.settle_flush), stale_flush, int(ref.stale_n), int(g1.stats.settle_land_fresh),
			int(steps[0][3]), int((g0.steps as Array)[steps.size() - 1][4]), int(last[4]), peak_run])
	_check("%s-6 专用臂 settle_burst_fast == 真结算、通用臂 0；_ctx_pool 水位 专用臂 Δ0 / 通用臂 Δ1" % tag,
		_stat_fast(g1) == n_real and _stat_fast(g0) == 0 and int(g1.pool_delta) == 0
			and int(g0.pool_delta) == 1,
		"fast %d/%d pool %d/%d" % [_stat_fast(g0), _stat_fast(g1), int(g0.pool_delta), int(g1.pool_delta)])


func _f_cross_step() -> void:
	EventBus.end_frame()
	_open()
	DamagePipeline.landing_cap_override = CROSS_CAP
	DamagePipeline.stale_force_cap = CROSS_STALE_CAP
	var win := DamagePipeline.settle_stale_frame_now()
	var cap_now := DamagePipeline.landing_cap_now()
	var stale_now := DamagePipeline.stale_force_cap_now()
	_check("F0 前置：过期窗 12（60Hz）、落地帽 == %d、过期强制落地帽 == %d、队列开态" % [CROSS_CAP, CROSS_STALE_CAP],
		win == 12 and cap_now == CROSS_CAP and stale_now == CROSS_STALE_CAP and DamagePipeline.queue_on(),
		"win=%d cap=%d/%d stale=%d/%d on=%s" % [win, cap_now, CROSS_CAP, stale_now, CROSS_STALE_CAP,
			str(DamagePipeline.queue_on())])
	_f_case(1, 3, [[0, CROSS_N, 0]], "票据第 f 步入队、第 f+3 步起冲刷（未过期）", 1, 0)
	_f_case(2, 13, [[0, CROSS_N, 0]], "票据第 f 步入队、第 f+13 步起冲刷（过期）", 2, 1)
	_f_case(3, 13, [[0, 200, 0], [10, 50, 200]],
		"混龄：第 f 步入队 200 张 + 第 f+10 步入队 50 张、第 f+13 步起冲刷", 3, 2)
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.landing_cap_override = -1
