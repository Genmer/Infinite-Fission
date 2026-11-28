# tests/qa_r302_m4_bench_cases.gd —— R302 M4 微基准用例体（探针模式，入口运行时加载）。
# 量的是成本不是行为：每项 n=10000 次、k=7 轮取中位数（另报 p10/p90/cv）；计时前空转
# 预热；两臂 A B A B … 交替。判读只认 BENCH 行（qa_r302_f1_bench_cases.gd 同格式），
# 退出码只看探针有效性（状态档/状态签名断言、BENCH 行数守卫、出口净场），不设门槛。
# 夹具照 qa_r302_m4_sfxq_cases.gd：独立 ElementalSystem + Enemy.new()（建敌前不牵随机流，
# 计时不受随机数影响——感电格的 randf 消费在计时体内，两臂同代码同消费）。
# 状态档：q=0 满载门闩上（fullload_override=1）；q=1/2 画质设置。写帧 = 每次调用传
# STATUS_FX_WRITE_INTERVAL（写透条件 ③ 每次到点，全是写帧）。
# 乘区聚合：agg_full_dict = 产品字典路径整次聚合（常驻栈不适用——每次新建与改前路径同构）；
# cmp_pre / cmp_post = 改前（float()/int() 包装）/ 改后（照产品抄）比较器对同一份行数组
# 各排一次（含行数组 duplicate，两臂同含，差值即比较器差）。
extends RefCounted

const N := 10000
const K := 7
const WARM_BODY := 2                         # 预热 = 计时体跑 2 遍（体本身含 n 次调用；惰性建件/预算对齐头两遍完成）
const WI := 1.0 / 30.0                       # STATUS_FX_WRITE_INTERVAL（enemy.gd 同值）

const COMBOS := [
	{"id": "none", "name": "无"},
	{"id": "burn", "name": "燃烧"},
	{"id": "frozen", "name": "冻结"},
	{"id": "shock", "name": "感电"},
	{"id": "super", "name": "超导"},
	{"id": "all", "name": "全部"},
]
const QCELLS := [
	{"id": "q0", "q": 0}, {"id": "q1", "q": 1}, {"id": "q2", "q": 2},
]
const POOL_COUNTS := [1, 2, 4, 8, 12]

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved := {}
var _completed := false
var _bench_lines: int = 0
var _sys: ElementalSystem = null
var _carrier: Enemy = null
var _sink: ModifierStack = null               # 计时体持有物（lambda 捕获局部变量是按值拷贝，收尾探针走成员）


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
	_saved = {
		"fullload": Enemy.fullload_override, "boost": PerfGovernor.boost_override,
		"passdown": Enemy.sfx_q_passdown, "reuse": ElementalSystem.rxn_stack_reuse,
		"typed": ModifierStack.AGG_TYPED, "tier": PerfGovernor.tier_override,
		"meta": Meta._settings.duplicate(true),
	}
	PerfGovernor.set_process(false)
	_sys = ElementalSystem.new()
	_sys.name = "M4BenchSys"
	tree.get_root().add_child(_sys)
	var d := EnemyData.new()
	d.id = &"E_M4BENCH_CARRIER"
	d.display_name = "carrier"
	d.hp_base = 100.0
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	seed(30205101)
	_carrier = Enemy.new()
	tree.get_root().add_child(_carrier)
	_carrier.spawn(d, 1, 0)
	_b_stack_new()
	_b_state_fx_q()
	_b_tick_status_fx()
	_b_agg()
	_sys.free()
	_cleanup()
	_z_guard()
	print("────────────────────────────────────────")
	print("探针汇总：%d/%d 通过（BENCH 行 %d 条）" % [_pass, _pass + _fail, _bench_lines])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 计时骨架 ──────────────────────────────────────────────────────
func _stats_of(p_s: Array[float]) -> Dictionary:
	var s := p_s.duplicate()
	s.sort()
	var med: float = s[s.size() / 2]
	var p10: float = s[mini(int(floor(float(s.size()) * 0.1)), s.size() - 1)]
	var p90: float = s[mini(int(floor(float(s.size()) * 0.9)), s.size() - 1)]
	var mean := 0.0
	for v in s:
		mean += v
	mean /= float(s.size())
	var acc := 0.0
	for v in s:
		acc += (v - mean) * (v - mean)
	var cv := 0.0
	if mean > 0.0:
		cv = sqrt(acc / float(s.size())) / mean * 100.0
	return {"med": med, "p10": p10, "p90": p90, "cv": cv}


func _print_bench(p_item: String, p_arm: String, p_n: int, p_st: Dictionary) -> void:
	_bench_lines += 1
	print("BENCH item=%s arm=%s unit=us n=%d k=%d med=%.3f p10=%.3f p90=%.3f cv=%.1f"
		% [p_item, p_arm, p_n, K, float(p_st["med"]), float(p_st["p10"]),
		float(p_st["p90"]), float(p_st["cv"])])


func _time_pair(p_prep_a: Callable, p_body_a: Callable, p_prep_b: Callable,
		p_body_b: Callable) -> Array:
	for i in WARM_BODY:
		p_prep_a.call()
		p_body_a.call()
		p_prep_b.call()
		p_body_b.call()
	var sa: Array[float] = []
	var sb: Array[float] = []
	for i in K:
		p_prep_a.call()
		var t0 := Time.get_ticks_usec()
		p_body_a.call()
		sa.append(float(Time.get_ticks_usec() - t0) / float(N))
		p_prep_b.call()
		t0 = Time.get_ticks_usec()
		p_body_b.call()
		sb.append(float(Time.get_ticks_usec() - t0) / float(N))
	return [_stats_of(sa), _stats_of(sb)]


func _time_single(p_prep: Callable, p_body: Callable) -> Dictionary:
	for i in WARM_BODY:
		p_prep.call()
		p_body.call()
	var s: Array[float] = []
	for i in K:
		p_prep.call()
		var t0 := Time.get_ticks_usec()
		p_body.call()
		s.append(float(Time.get_ticks_usec() - t0) / float(N))
	return _stats_of(s)


# ── 夹具 ──────────────────────────────────────────────────────────
func _fixture_enemy(p_id: StringName) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.hp_base = 100.0
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _set_q(p_q: int) -> void:
	# 状态档格：0 = 满载门闩上；1/2 = 画质 1/2（载体敌保持在树刷新 _fx_quality_cache）
	match p_q:
		0:
			Enemy.fullload_override = 1
		1:
			Enemy.fullload_override = 0
			Meta.set_setting("fx_quality", 1)
		2:
			Enemy.fullload_override = 0
			Meta.set_setting("fx_quality", 2)


func _set_states(p_e: Enemy, p_combo: int) -> void:
	var st: ElementalState = p_e.elemental
	match p_combo:
		1:
			st.apply(GameConst.Element.FIR, 100.0, 100.0)
		2:
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
		3:
			st.gauges[GameConst.Element.LTG] = 50.0
		4:
			st.apply_superconduct(-0.3, 6.0)
		5:
			st.apply(GameConst.Element.FIR, 100.0, 100.0)
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
			st.gauges[GameConst.Element.LTG] = 50.0
			st.apply_superconduct(-0.3, 6.0)


func _sig_ok(p_e: Enemy, p_combo: int) -> bool:
	var st: ElementalState = p_e.elemental
	var want_burn := p_combo == 1 or p_combo == 5
	var want_frozen := p_combo == 2 or p_combo == 5
	var want_shock := p_combo == 3 or p_combo == 5
	var want_super := p_combo == 4 or p_combo == 5
	return (st.burn_timer > 0.0) == want_burn and (st.freeze_timer > 0.0) == want_frozen \
		and (st.gauges[GameConst.Element.LTG] > 0.0) == want_shock \
		and st.superconduct_active == want_super


# ── 项 1：ModifierStack.new() 加析构 ─────────────────────────────
func _b_stack_new() -> void:
	print("── BENCH 项 1：ModifierStack.new() 加析构（覆盖赋值即析构，n=%d） ──" % N)
	var body := func() -> void:
		for i in N:
			_sink = ModifierStack.new()
	var prep := func() -> void:
		_sink = null
	var st := _time_single(prep, body)
	_print_bench("stack_new_drop", "seq", N, st)
	_check("V1 探针：stack_new_drop 计时体收尾持有非空栈件（编译器未裁剪循环）", _sink != null, "sink=null")


# ── 项 2：_state_fx_q() 单次 ─────────────────────────────────────
func _b_state_fx_q() -> void:
	print("── BENCH 项 2：_state_fx_q() 单次成本（满载门闩上 / 不闩 × 画质1 / 画质2） ──")
	var q_ok := true
	var q_detail := ""
	for cell in QCELLS:
		var q: int = cell["q"]
		var prep := func() -> void:
			_set_q(q)
		var body := func() -> void:
			for i in N:
				Enemy._state_fx_q()
		var st := _time_single(prep, body)
		_print_bench("state_fx_q_%s" % str(cell["id"]), "seq", N, st)
		_set_q(q)
		var got := Enemy._state_fx_q()
		if got != q:
			q_ok = false
			q_detail = "%s 期望 %d 实得 %d" % [str(cell["id"]), q, got]
	_check("V2 探针：state_fx_q 三格计时点状态档与格位一致（满载门→0、画质1→1、画质2→2）",
		q_ok, q_detail)


# ── 项 3：_tick_status_fx 写帧单次 ───────────────────────────────
func _mk_tick_enemy(p_combo: int, p_q: int) -> Enemy:
	var e := Enemy.new()
	tree.get_root().add_child(e)
	e.spawn(_fixture_enemy(StringName("E_M4BENCH_%d_%d" % [p_combo, p_q])), 1, 0)
	_sys.register_host(e)
	_set_states(e, p_combo)
	return e


func _b_tick_status_fx() -> void:
	print("── BENCH 项 3：_tick_status_fx 写帧单次（开关关/开 × 状态组合 × 状态档） ──")
	var sig_bad := ""
	for cell in QCELLS:
		var q: int = cell["q"]
		for ci in COMBOS.size():
			var combo: Dictionary = COMBOS[ci]
			_set_q(q)
			Enemy.sfx_q_passdown = false
			var e := _mk_tick_enemy(ci, q)
			if not _sig_ok(e, ci):
				sig_bad = "q=%d combo=%s" % [q, str(combo["name"])]
			# 开关是 static 全局读（写块里 if sfx_q_passdown:）——两臂同一只敌、
			# 各自 prep 拨开关；臂间状态账连续（P4-1 两臂路径等价，suite 1 已证）
			var prep_a := func() -> void:
				Enemy.sfx_q_passdown = false
				_set_q(q)
			var body_off := func() -> void:
				for i in N:
					e._tick_status_fx(WI)
			var prep_b := func() -> void:
				Enemy.sfx_q_passdown = true
				_set_q(q)
			var body_on := func() -> void:
				for i in N:
					e._tick_status_fx(WI)
			var st := _time_pair(prep_a, body_off, prep_b, body_on)
			_print_bench("tick_%s_%s" % [str(cell["id"]), str(combo["id"])], "off", N, st[0])
			_print_bench("tick_%s_%s" % [str(cell["id"]), str(combo["id"])], "on", N, st[1])
			print("  INFO | tick %s %s：off %.3f µs / on %.3f µs（差 %+.3f）"
				% [str(cell["id"]), str(combo["name"]), float(st[0]["med"]),
				float(st[1]["med"]), float(st[1]["med"]) - float(st[0]["med"])])
			_sys.unregister_host(e)
			e.free()
	Enemy.sfx_q_passdown = true
	_check("V3 探针：tick 18 格计时点状态签名与组合一致（燃烧/冻结/感电/超导位）",
		sig_bad == "", "首异常格=%s" % sig_bad)


# ── 项 4/5：乘区聚合 ─────────────────────────────────────────────
func _cmp_pre(a, b) -> bool:
	if not is_equal_approx(float(a[0]), float(b[0])):
		return float(a[0]) > float(b[0])
	if int(a[1]) != int(b[1]):
		return int(a[1]) > int(b[1])
	return String(a[2]) < String(b[2])


func _cmp_post(a, b) -> bool:
	if not is_equal_approx(a[0], b[0]):
		return a[0] > b[0]
	if a[1] != b[1]:
		return a[1] > b[1]
	return String(a[2]) < String(b[2])


func _mk_rows(p_k: int, p_seed: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	var rows: Array = []
	for j in p_k:
		var m := 1.0 + rng.randf_range(0.1, 1.2)
		if j > 0 and rng.randi_range(0, 2) == 0:
			m = float(rows[j - 1][0])                      # 并列
		elif j > 0 and rng.randi_range(0, 2) == 0:
			m = float(rows[j - 1][0]) + 1.0e-7             # 近并列
		rows.append([m, rng.randi_range(0, 3), StringName("B%02d" % j)])
	return rows


func _mk_entries(p_k: int, p_seed: int) -> Array[Dictionary]:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed + 1
	var typed: Array[Dictionary] = []
	for j in p_k:
		typed.append({"pool_id": StringName("E%02d" % j), "source_uid": 1,
			"contrib": rng.randf_range(0.1, 0.8), "cap_pool": 0.0, "priority": 0})
	return typed


func _b_agg() -> void:
	print("── BENCH 项 4/5：乘区聚合字典路径整次 + 改前/改后比较器（乘区池数 1/2/4/8/12） ──")
	ModifierStack.AGG_TYPED = false
	for k in POOL_COUNTS:
		var rows := _mk_rows(k, 30205200 + k)
		var entries := _mk_entries(k, 30205200 + k)
		var cap_prod := 8.0 if GameConfig.balance == null else float(GameConfig.balance.cap_prod)
		var cap_mul := 8 if GameConfig.balance == null else int(GameConfig.balance.cap_mul_count)
		var body_pre := func() -> void:
			for i in N:
				var a: Array = rows.duplicate(true)
				a.sort_custom(_cmp_pre)
		var body_post := func() -> void:
			for i in N:
				var b: Array = rows.duplicate(true)
				b.sort_custom(_cmp_post)
		var noop := func() -> void:
			pass
		var st_cmp := _time_pair(noop, body_pre, noop, body_post)
		_print_bench("agg_cmp_rows%02d" % k, "pre", N, st_cmp[0])
		_print_bench("agg_cmp_rows%02d" % k, "post", N, st_cmp[1])
		print("  INFO | 比较器 %d 池：pre %.3f µs / post %.3f µs（差 %+.3f，含行数组 duplicate）"
			% [k, float(st_cmp[0]["med"]), float(st_cmp[1]["med"]),
			float(st_cmp[1]["med"]) - float(st_cmp[0]["med"])])
		var body_full := func() -> void:
			for i in N:
				_sink = ModifierStack.new()
				_sink.aggregate_mults(entries, cap_mul, cap_prod)
		var prep_full := func() -> void:
			_sink = null
		var st_full := _time_single(prep_full, body_full)
		_print_bench("agg_full_dict_rows%02d" % k, "seq", N, st_full)
		_check("V4 探针：agg_full_dict %d 池计时体收尾持有非空栈件" % k, _sink != null, "sink=null")


# ── 收尾 ─────────────────────────────────────────────────────────
func _cleanup() -> void:
	_carrier.free()
	PerfGovernor.boost_override = int(_saved.boost)
	PerfGovernor.tier_override = int(_saved.tier)
	Enemy.fullload_override = int(_saved.fullload)
	Enemy.sfx_q_passdown = bool(_saved.passdown)
	ElementalSystem.rxn_stack_reuse = bool(_saved.reuse)
	ModifierStack.AGG_TYPED = bool(_saved.typed)
	Meta._settings = (_saved.meta as Dictionary).duplicate(true)
	Meta._save()


func _z_guard() -> void:
	var want_bench := 1 + 3 + COMBOS.size() * QCELLS.size() * 2 + POOL_COUNTS.size() * 3
	_check("V5 BENCH 行数守卫：实际 %d 条 = 预期 %d 条（项 1 一条 + 项 2 三条 + 项 3 两臂 %d 条 + 项 4/5 每池数三条）"
		% [_bench_lines, want_bench, COMBOS.size() * QCELLS.size() * 2],
		_bench_lines == want_bench, "lines=%d want=%d" % [_bench_lines, want_bench])
	_check("V6 出口净场：两回滚开关复位开、AGG_TYPED 复位关、fullload/tier/boost 覆写口复位进套件前值",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse
			and not ModifierStack.AGG_TYPED
			and int(Enemy.fullload_override) == int(_saved.fullload)
			and int(PerfGovernor.tier_override) == int(_saved.tier)
			and int(PerfGovernor.boost_override) == int(_saved.boost),
		"passdown=%s reuse=%s typed=%s fullload=%d tier=%d boost=%d" % [
			str(Enemy.sfx_q_passdown), str(ElementalSystem.rxn_stack_reuse),
			str(ModifierStack.AGG_TYPED), int(Enemy.fullload_override),
			int(PerfGovernor.tier_override), int(PerfGovernor.boost_override)])
