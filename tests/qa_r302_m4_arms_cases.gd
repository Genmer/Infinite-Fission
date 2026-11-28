# tests/qa_r302_m4_arms_cases.gd —— R302 M4 两臂对拍最小自检用例体（入口运行时加载）。
# P4-1 臂：状态档 0/1/2（Enemy.fullload_override 与 fx_quality 设置）× 状态组合
#   {无、燃烧、寒滞、冻结、感电、超导、全部}，每格新建敌、挂状态、_tick_status_fx 连调
#   3 次；sfx_q_passdown 关/开两臂比对状态表现件的数量与 visible、_shock_bolt_cd、
#   _super_mist.size()、_burn_ember 的显隐，并断言 fullload_flips 两臂相同。
#   感电格每臂每格 seed 同值：_tick_shock_bolt 的全局 randf() 消费次序两臂一致。
# P5-1 臂：桩管线记录每次 resolve_reaction 收到的系数（stub 路径 base_atk =
#   p_snapshot×eff_coef，p_snapshot=1.0 即系数逐位）；同一组（目标 × 乘区池集合）按
#   rxn_stack_reuse 关/开 × AGG_TYPED 关/开逐位比对；含「同一 ElementalSystem 实例
#   连续两次逐目标结算、第二次的乘区池比第一次少两个池」（残留乘区池探针）；
#   空池早返系数恒 p_coef。
# 夹具：独立 ElementalSystem + Enemy.new()（r202_g3_enemyhot q 档格先例）；遗物
#   RelicData 直写 owned（qa_r301_r5_hit_relic 先例，GLASS/ELITE_DMG/VANGUARD 均无随机）。
extends RefCounted

const DT := 1.0 / 60.0
const CELL_SEED := 20261128
const SNAP := 1.0
const COEF := 1.5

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

const EXPECTED_CASES := 36            # P 1 + P4-1 28 + P5-1 6 + Z1 守卫自身（Z2 在守卫之后）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved := {}
var _completed := false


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
	_a_p41_arms()
	_b_p51_arms()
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


# ── P4-1 状态档下传两臂 ───────────────────────────────────────────
func _p41_set_qcfg(p_qcfg: int) -> void:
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


func _p41_set_states(p_e: Enemy, p_combo: int) -> void:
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


func _p41_snap(p_e: Enemy, p_flips0: int) -> Dictionary:
	return {
		"q": Enemy._state_fx_q(),
		"flames": _vis_pack(p_e._burn_flames),
		"shards": _vis_pack(p_e._frost_shards),
		"arcs": _vis_pack(p_e._shock_arcs),
		"mist": _vis_pack(p_e._super_mist),
		"ember": _vis_one(p_e._burn_ember),
		"ring": _vis_one(p_e._frost_ring),
		"bolt": _vis_one(p_e._shock_bolt),
		"bolt_cd": var_to_bytes(p_e._shock_bolt_cd),
		"arc_cd": var_to_bytes(p_e._shock_arc_cd),
		"flips": int(DebugStats.get_counter(&"fullload_flips")) - p_flips0,
	}


func _p41_arm(p_passdown: bool, p_sys: ElementalSystem) -> Array:
	Enemy.sfx_q_passdown = p_passdown
	# 缓存载体敌：set_setting 刷新 Enemy._fx_quality_cache 靠在树敌订阅（enemy.gd 声明处
	# 直写盲区口径），全臂期间保持在树
	seed(CELL_SEED)
	var carrier := Enemy.new()
	tree.get_root().add_child(carrier)
	carrier.spawn(_fixture_enemy(&"E_M4_CARRIER"), 1, 0)
	var flips0: int = int(DebugStats.get_counter(&"fullload_flips"))
	var out: Array = []
	for qcfg in QCFG_COUNT:
		for combo in COMBO_NAMES.size():
			_p41_set_qcfg(qcfg)
			# seed 在建敌之前：spawn 复位路径消费全局 randf()（_reset_status_fx 的
			# _shock_bolt_cd 错相），两臂每格必须同流
			seed(CELL_SEED + qcfg * 10 + combo)
			var e := Enemy.new()
			tree.get_root().add_child(e)
			e.spawn(_fixture_enemy(StringName("E_M4_%d_%d" % [qcfg, combo])), 1, 0)
			p_sys.register_host(e)
			_p41_set_states(e, combo)
			for i in 3:
				e.call(&"_tick_status_fx", DT)
			out.append(_p41_snap(e, flips0))
			p_sys.unregister_host(e)
			e.free()
	carrier.free()
	return out


func _a_p41_arms() -> void:
	print("── A P4-1 臂：状态档 0/1/2 × 状态组合，sfx_q_passdown 关/开 ──")
	var sys := ElementalSystem.new()
	sys.name = "M4P41Sys"
	tree.get_root().add_child(sys)
	var arm_off := _p41_arm(false, sys)
	var arm_on := _p41_arm(true, sys)
	sys.free()
	for qcfg in QCFG_COUNT:
		for combo in COMBO_NAMES.size():
			var idx: int = qcfg * COMBO_NAMES.size() + combo
			var off: Dictionary = arm_off[idx]
			var on: Dictionary = arm_on[idx]
			_check("P4-1 臂 档位=%s×状态=%s：_state_fx_q=%d 且关/开两臂快照逐位相同（件数/显隐/_shock_bolt_cd/_shock_arc_cd/fullload_flips）"
				% [QCFG_NAMES[qcfg], COMBO_NAMES[combo], QCFG_Q[qcfg]],
				off == on and int(off["q"]) == QCFG_Q[qcfg] and int(on["q"]) == QCFG_Q[qcfg],
				"off=%s on=%s" % [str(off), str(on)])


# ── P5-1 乘区折算常驻栈两臂 ───────────────────────────────────────
class P51Pipe extends RefCounted:
	var coefs: Array = []                 # 每次 resolve_reaction 收到的系数（var_to_bytes 逐位）
	var pool_ns: Array = []               # 每次收到的 ctx.mult_pools 池数

	func resolve_reaction(p_ctx: DamageContext) -> DamageResult:
		coefs.append(var_to_bytes(p_ctx.base_atk))
		pool_ns.append(int(p_ctx.mult_pools.size()))
		return null


class P51Target extends Enemy:
	pass


func _mk_relic(p_fx: StringName, p_params: Dictionary) -> RelicData:
	var d := RelicData.new()
	d.id = p_fx
	d.display_name = String(p_fx)
	d.effect_id = p_fx
	d.params = p_params
	return d


func _p51_handler() -> RelicHandler:
	var rh := RelicHandler.new()
	rh.owned.append(_mk_relic(&"REL_EF_GLASS", {"bonus": 0.4}))
	rh.owned.append(_mk_relic(&"REL_EF_ELITE_DMG", {"tags": [1], "mult": 1.5, "pool": "elite_dmg"}))
	rh.owned.append(_mk_relic(&"REL_EF_VANGUARD", {"mult": 2.0}))
	return rh


func _p51_run(p_reuse: bool, p_typed: bool) -> Dictionary:
	ElementalSystem.rxn_stack_reuse = p_reuse
	ModifierStack.AGG_TYPED = p_typed
	var sys := ElementalSystem.new()
	sys.name = "M4P51Sys"
	tree.get_root().add_child(sys)
	var pipe := P51Pipe.new()
	sys.pipeline = pipe
	var rh := _p51_handler()
	sys.relic_handler = rh
	var t1 := P51Target.new()
	t1.uid = 4001
	t1.tags = 1
	t1.hp = 100.0
	t1.max_hp = 100.0
	t1.position = Vector2(200, 600)
	tree.get_root().add_child(t1)
	var t2 := P51Target.new()
	t2.uid = 4002
	t2.tags = 0
	t2.hp = 50.0
	t2.max_hp = 100.0
	t2.position = Vector2(360, 600)
	tree.get_root().add_child(t2)
	var rxn: int = GameConst.ReactionType.RXN_FIR_HYD
	sys._settle_reaction(t1, SNAP, COEF, rxn)      # 3 池（精英满血 + 玻璃大炮）
	sys._settle_reaction(t2, SNAP, COEF, rxn)      # 1 池：同一实例第二次结算少 2 池
	sys._settle_reaction(t2, SNAP, COEF, rxn)      # 1 池：同实例稳态复用
	sys.relic_handler = RelicHandler.new()          # 空池臂
	rh.free()
	sys._settle_reaction(t2, SNAP, COEF, rxn)      # 池空 → 折算恒 1.0
	tree.get_root().remove_child(t2)
	t2.free()
	tree.get_root().remove_child(t1)
	t1.free()
	sys.free()
	return {"coefs": pipe.coefs, "pool_ns": pipe.pool_ns}


func _b_p51_arms() -> void:
	print("── B P5-1 臂：rxn_stack_reuse 关/开 × AGG_TYPED 关/开 ──")
	PerfGovernor.boost_override = 0                 # 阻尼器恒 1.0，系数只随乘区池变
	var off := _p51_run(false, false)
	var on := _p51_run(true, false)
	var off_t := _p51_run(false, true)
	var on_t := _p51_run(true, true)
	var ns: Array = off["pool_ns"]
	_check("P5-1 臂 池数前提：同一 ElementalSystem 实例连续两次逐目标结算第二次的乘区池比第一次少两个（3→1），稳态第三次同第二次，无遗物第四次为 0",
		ns == [3, 1, 1, 0], "pool_ns=%s" % str(ns))
	var coefs: Array = off["coefs"]
	_check("P5-1 臂 残池探针有效性：第一次与第二次系数逐位不同（同值则探针抓不到残留）",
		coefs.size() == 4 and coefs[0] != coefs[1],
		"coefs=%s" % str(coefs))
	_check("P5-1 臂 空池早返：第四次系数恰为 p_coef（%s）逐位" % str(COEF),
		coefs.size() == 4 and coefs[3] == var_to_bytes(COEF),
		"coefs[3]=%s want=%s" % [str(coefs[3] if coefs.size() == 4 else "缺"), str(var_to_bytes(COEF))])
	_check("P5-1 臂 开关开（AGG_TYPED 关）：系数与池数逐位同改前臂",
		on["coefs"] == coefs and on["pool_ns"] == ns,
		"on=%s" % str(on["coefs"]))
	_check("P5-1 臂 AGG_TYPED 开（开关关）：逐位同改前臂",
		off_t["coefs"] == coefs and off_t["pool_ns"] == ns,
		"off_t=%s" % str(off_t["coefs"]))
	_check("P5-1 臂 AGG_TYPED 开（开关开）：逐位同改前臂",
		on_t["coefs"] == coefs and on_t["pool_ns"] == ns,
		"on_t=%s" % str(on_t["coefs"]))


# ── 收尾 ──────────────────────────────────────────────────────────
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
	_check("Z2 出口净场：两回滚开关复位开、AGG_TYPED 复位关、fullload_override 复位进套件前值",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse
			and not ModifierStack.AGG_TYPED
			and int(Enemy.fullload_override) == int(_saved.fullload),
		"passdown=%s reuse=%s typed=%s fullload=%d" % [str(Enemy.sfx_q_passdown),
			str(ElementalSystem.rxn_stack_reuse), str(ModifierStack.AGG_TYPED),
			int(Enemy.fullload_override)])
