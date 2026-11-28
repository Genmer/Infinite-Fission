# tests/qa_r302_m4_sfxq_cases.gd —— R302 M4 P4-1 状态档下传正式套件用例体（入口运行时加载）。
# 夹具沿用 qa_r302_m4_arms_cases.gd（独立 ElementalSystem + Enemy.new()；建敌前 seed——
# spawn 复位路径消费全局 randf()，两臂每格必须同流）。档位格 = 满载门真→档0 / 画质1→档1 /
# 画质2→档2 / 画质0→档0 × 状态组合 {无、燃烧、寒滞、冻结、感电、超导、全部}；
# _tick_status_fx 连调 4 次（写帧在 第 1、3 次，跨两个写帧），两臂快照逐位比对。
# 下传值 = 自查值：测试子类覆写四个状态表现子函数记录收到的 p_q，同一时刻读
# Enemy._state_fx_q()，逐调用断言相等（P4-1 的正确性条件本体）。
# 随机数消费：感电格连调 24 次（写帧 12 个 ≥ _shock_bolt_cd 初值 0.3s 上限，保证至少一击
# 落雷），两臂落雷调用数相同且 >0，randf() 流指纹逐位相同。
extends RefCounted

const DT := 1.0 / 60.0
const TICKS_PER_CELL := 4
const CELL_SEED := 30201128
const RAND_SEED := 30201129
const RAND_TICKS := 24

const C_NONE := 0
const C_BURN := 1
const C_CHILL := 2
const C_FROZEN := 3
const C_SHOCK := 4
const C_SUPER := 5
const C_ALL := 6
const COMBO_NAMES := ["无", "燃烧", "寒滞", "冻结", "感电", "超导", "全部"]
# 档位格：0=满载门真→档0、1=画质1→档1、2=画质2→档2、3=画质0→档0（画质口）
const QCFG_COUNT := 4
const QCFG_Q := [0, 1, 2, 0]
const QCFG_NAMES := ["满载门→档0", "画质1→档1", "画质2→档2", "画质0→档0"]

const EXPECTED_CASES := 37                   # P1 + A28 + B5 + C2 + Z1 自身（Z2 在守卫之后，同 arms 口径）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved := {}
var _completed := false


class PQProbe extends Enemy:
	# 测试子类：记下四个状态表现子函数收到的 p_q，同一时刻自查 Enemy._state_fx_q()
	var recv_flames: Array = []
	var recv_frost: Array = []
	var recv_shock: Array = []
	var recv_super: Array = []
	var bolt_calls: int = 0

	func _tick_burn_flames(p_game_delta: float, p_burning: bool, p_q: int = -1) -> void:
		recv_flames.append([p_q, Enemy._state_fx_q()])
		super(p_game_delta, p_burning, p_q)

	func _tick_frost(p_chilled: bool, p_frozen: bool, p_q: int = -1) -> void:
		recv_frost.append([p_q, Enemy._state_fx_q()])
		super(p_chilled, p_frozen, p_q)

	func _tick_shock_fx(p_game_delta: float, p_shocked: bool, p_q: int = -1) -> void:
		recv_shock.append([p_q, Enemy._state_fx_q()])
		super(p_game_delta, p_shocked, p_q)

	func _tick_super_fx(p_supercon: bool, p_q: int = -1) -> void:
		recv_super.append([p_q, Enemy._state_fx_q()])
		super(p_supercon, p_q)

	func _tick_shock_bolt(p_game_delta: float) -> void:
		bolt_calls += 1
		super(p_game_delta)

	func recv_all() -> Array:
		return recv_flames + recv_frost + recv_shock + recv_super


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
		"typed": ModifierStack.AGG_TYPED, "meta": Meta._settings.duplicate(true),
	}
	PerfGovernor.set_process(false)
	_p_defaults()
	_a_arms()
	_b_passdown_selfq()
	_c_rand_stream()
	_cleanup()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 前置 ──────────────────────────────────────────────────────────
func _p_defaults() -> void:
	print("── P 两回滚开关缺省 ──")
	_check("P 进套件时 sfx_q_passdown / rxn_stack_reuse 两回滚开关缺省开",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse,
		"passdown=%s reuse=%s" % [str(Enemy.sfx_q_passdown), str(ElementalSystem.rxn_stack_reuse)])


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


func _set_qcfg(p_qcfg: int) -> void:
	match p_qcfg:
		0:
			Enemy.fullload_override = 1
		1:
			Enemy.fullload_override = 0
			Meta.set_setting("fx_quality", 1)
		2:
			Enemy.fullload_override = 0
			Meta.set_setting("fx_quality", 2)
		3:
			Enemy.fullload_override = 0
			Meta.set_setting("fx_quality", 0)


func _set_states(p_e: Enemy, p_combo: int) -> void:
	var st: ElementalState = p_e.elemental
	match p_combo:
		C_BURN:
			st.apply(GameConst.Element.FIR, 100.0, 100.0)
		C_CHILL:
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
		C_FROZEN:
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
		C_SHOCK:
			st.gauges[GameConst.Element.LTG] = 50.0
		C_SUPER:
			st.apply_superconduct(-0.3, 6.0)
		C_ALL:
			st.apply(GameConst.Element.FIR, 100.0, 100.0)
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
			st.apply(GameConst.Element.ICE, 100.0, 100.0)
			st.gauges[GameConst.Element.LTG] = 50.0
			st.apply_superconduct(-0.3, 6.0)


func _vis_pack(p_arr: Array) -> Array:
	var out: Array = [p_arr.size()]
	for n in p_arr:
		out.append(1 if (n as CanvasItem).visible else 0)
	return out


func _vis_one(p_n: CanvasItem) -> int:
	return -1 if p_n == null else (1 if p_n.visible else 0)


func _snap(p_e: Enemy, p_flips0: int) -> Dictionary:
	return {
		"q": Enemy._state_fx_q(),
		"flames": _vis_pack(p_e._burn_flames),
		"shards": _vis_pack(p_e._frost_shards),
		"arcs": _vis_pack(p_e._shock_arcs),
		"mist": _vis_pack(p_e._super_mist),
		"mist_n": p_e._super_mist.size(),
		"ember": _vis_one(p_e._burn_ember),
		"ring": _vis_one(p_e._frost_ring),
		"bolt": _vis_one(p_e._shock_bolt),
		"impact": _vis_one(p_e._shock_impact),
		"bolt_cd": var_to_bytes(p_e._shock_bolt_cd),
		"arc_cd": var_to_bytes(p_e._shock_arc_cd),
		"root_mod": var_to_bytes(p_e.modulate),
		"sp_mod": var_to_bytes(p_e._sprite.modulate),
		"sp_self_mod": var_to_bytes(p_e._sprite.self_modulate),
		"flips": int(DebugStats.get_counter(&"fullload_flips")) - p_flips0,
	}


func _spawn_cell(p_sys: ElementalSystem, p_id: StringName, p_qcfg: int, p_combo: int,
		p_probe: bool) -> Enemy:
	_set_qcfg(p_qcfg)
	# seed 在建敌之前：spawn 复位路径消费全局 randf()（_reset_status_fx 的
	# _shock_bolt_cd 错相），两臂每格必须同流
	seed(CELL_SEED + qcfg_cell_offset(p_qcfg, p_combo))
	var e: Enemy = PQProbe.new() if p_probe else Enemy.new()
	tree.get_root().add_child(e)
	e.spawn(_fixture_enemy(p_id), 1, 0)
	p_sys.register_host(e)
	_set_states(e, p_combo)
	return e


func qcfg_cell_offset(p_qcfg: int, p_combo: int) -> int:
	return p_qcfg * 10 + p_combo


# ── A 两臂 28 格快照 ──────────────────────────────────────────────
func _arm_grid(p_passdown: bool, p_sys: ElementalSystem) -> Array:
	Enemy.sfx_q_passdown = p_passdown
	seed(CELL_SEED)
	# 缓存载体敌：set_setting 刷新 Enemy._fx_quality_cache 靠在树敌订阅（enemy.gd 声明处
	# 直写盲区口径），全臂期间保持在树
	var carrier := Enemy.new()
	tree.get_root().add_child(carrier)
	carrier.spawn(_fixture_enemy(&"E_M4SFXQ_CARRIER"), 1, 0)
	var flips0 := int(DebugStats.get_counter(&"fullload_flips"))
	var out: Array = []
	for qcfg in QCFG_COUNT:
		for combo in COMBO_NAMES.size():
			var e := _spawn_cell(p_sys, StringName("E_M4SFXQ_%d_%d" % [qcfg, combo]), qcfg,
				combo, false)
			for i in TICKS_PER_CELL:
				e.call(&"_tick_status_fx", DT)
			out.append(_snap(e, flips0))
			p_sys.unregister_host(e)
			e.free()
	carrier.free()
	return out


func _a_arms() -> void:
	print("── A P4-1 两臂：档位格 × 状态组合，sfx_q_passdown 关/开 ──")
	var sys := ElementalSystem.new()
	sys.name = "M4SfxqSys"
	tree.get_root().add_child(sys)
	var arm_off := _arm_grid(false, sys)
	var arm_on := _arm_grid(true, sys)
	sys.free()
	for qcfg in QCFG_COUNT:
		for combo in COMBO_NAMES.size():
			var idx: int = qcfg * COMBO_NAMES.size() + combo
			var off: Dictionary = arm_off[idx]
			var on: Dictionary = arm_on[idx]
			_check("P4-1 臂 档位=%s×状态=%s：两臂快照逐位相同（状态档=%d；状态表现件数量与 visible / _burn_ember / _shock_bolt_cd / _super_mist.size() / 本体染色 / fullload_flips 增量）"
				% [QCFG_NAMES[qcfg], COMBO_NAMES[combo], QCFG_Q[qcfg]],
				off == on and int(off["q"]) == QCFG_Q[qcfg] and int(on["q"]) == QCFG_Q[qcfg],
				"off=%s on=%s" % [str(off), str(on)])


# ── B 下传值 = 自查值 ─────────────────────────────────────────────
func _probe_grid(p_passdown: bool, p_sys: ElementalSystem) -> Array:
	Enemy.sfx_q_passdown = p_passdown
	seed(CELL_SEED)
	var carrier := Enemy.new()
	tree.get_root().add_child(carrier)
	carrier.spawn(_fixture_enemy(&"E_M4SFXQ_PCARRIER"), 1, 0)
	var out: Array = []
	for qcfg in QCFG_COUNT:
		for combo in COMBO_NAMES.size():
			var e := _spawn_cell(p_sys, StringName("E_M4SFXQP_%d_%d" % [qcfg, combo]), qcfg,
				combo, true) as PQProbe
			for i in TICKS_PER_CELL:
				e.call(&"_tick_status_fx", DT)
			out.append({"qcfg": qcfg, "combo": combo, "log": e.recv_all()})
			p_sys.unregister_host(e)
			e.free()
	carrier.free()
	return out


func _b_passdown_selfq() -> void:
	print("── B 下传值 = 自查值（测试子类覆写四个状态表现子函数记 p_q） ──")
	var sys := ElementalSystem.new()
	sys.name = "M4SfxqSysP"
	tree.get_root().add_child(sys)
	var logs := _probe_grid(true, sys)
	sys.free()
	for qcfg in QCFG_COUNT:
		var bad := ""
		var n_calls := 0
		for cell: Dictionary in logs:
			if int(cell["qcfg"]) != qcfg:
				continue
			for entry: Array in cell["log"]:
				n_calls += 1
				if int(entry[0]) != int(entry[1]) or int(entry[1]) != QCFG_Q[qcfg]:
					bad = "状态=%s 收到=%d 自查=%d 期望档=%d" % [COMBO_NAMES[cell["combo"]],
						int(entry[0]), int(entry[1]), QCFG_Q[qcfg]]
					break
			if bad != "":
				break
		_check("B 下传值=自查值：档位=%s 全组合每个写帧每个状态表现子函数收到的 p_q 与同时刻 Enemy._state_fx_q() 相等且等于档位 %d"
			% [QCFG_NAMES[qcfg], QCFG_Q[qcfg]],
			bad == "" and n_calls > 0, "%s（调用数 %d）" % [bad, n_calls])
	var sys2 := ElementalSystem.new()
	sys2.name = "M4SfxqSysP2"
	tree.get_root().add_child(sys2)
	var logs_off := _probe_grid(false, sys2)
	sys2.free()
	var off_bad := -1
	var off_calls := 0
	for cell: Dictionary in logs_off:
		for entry: Array in cell["log"]:
			off_calls += 1
			if int(entry[0]) != -1:
				off_bad = int(entry[0])
				break
		if off_bad >= 0:
			break
	_check("B 改前路径（开关关）：四个状态表现子函数收到的 p_q 恒为缺省 -1（自查读档）",
		off_bad < 0 and off_calls > 0, "首个非 -1 值=%d（调用数 %d）" % [off_bad, off_calls])


# ── C 随机数消费不变 ──────────────────────────────────────────────
func _rand_arm(p_passdown: bool, p_sys: ElementalSystem) -> Dictionary:
	Enemy.sfx_q_passdown = p_passdown
	seed(RAND_SEED)
	var carrier := Enemy.new()
	tree.get_root().add_child(carrier)
	carrier.spawn(_fixture_enemy(&"E_M4SFXQ_RCARRIER"), 1, 0)
	var e := _spawn_cell(p_sys, &"E_M4SFXQ_RAND", 2, C_SHOCK, true) as PQProbe
	for i in RAND_TICKS:
		e.call(&"_tick_status_fx", DT)
	var fp: Array = []
	for i in 8:
		fp.append(var_to_bytes(randf()))
	var out := {"bolt": e.bolt_calls, "fp": fp}
	p_sys.unregister_host(e)
	e.free()
	carrier.free()
	return out


func _c_rand_stream() -> void:
	print("── C 随机数消费不变（感电 × 画质2，连调 %d 次） ──" % RAND_TICKS)
	var sys := ElementalSystem.new()
	sys.name = "M4SfxqSysR"
	tree.get_root().add_child(sys)
	var off := _rand_arm(false, sys)
	var on := _rand_arm(true, sys)
	sys.free()
	_check("C 落雷调用数：两臂相同且 >0（探针有效，off=%d on=%d）"
		% [int(off["bolt"]), int(on["bolt"])],
		int(off["bolt"]) == int(on["bolt"]) and int(off["bolt"]) > 0,
		"off=%s on=%s" % [str(off["bolt"]), str(on["bolt"])])
	_check("C randf 流指纹：两臂各连调后取 8 次 randf() 的 var_to_bytes 序列逐位相同",
		off["fp"] == on["fp"], "off=%s on=%s" % [str(off["fp"]), str(on["fp"])])


# ── 收尾与守卫 ────────────────────────────────────────────────────
func _cleanup() -> void:
	PerfGovernor.boost_override = int(_saved.boost)
	Enemy.fullload_override = int(_saved.fullload)
	Enemy.sfx_q_passdown = bool(_saved.passdown)
	ElementalSystem.rxn_stack_reuse = bool(_saved.reuse)
	ModifierStack.AGG_TYPED = bool(_saved.typed)
	Meta._settings = (_saved.meta as Dictionary).duplicate(true)
	Meta._save()


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
	_check("Z2 出口净场：两回滚开关复位开、AGG_TYPED 复位关、fullload_override 复位进套件前值、设置表复位进套件前值",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse
			and not ModifierStack.AGG_TYPED
			and int(Enemy.fullload_override) == int(_saved.fullload)
			and Meta._settings == (_saved.meta as Dictionary),
		"passdown=%s reuse=%s typed=%s fullload=%d" % [str(Enemy.sfx_q_passdown),
			str(ElementalSystem.rxn_stack_reuse), str(ModifierStack.AGG_TYPED),
			int(Enemy.fullload_override)])
