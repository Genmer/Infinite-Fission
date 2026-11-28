# tests/qa_r302_m4_rxn_stack_cases.gd —— R302 M4 P5-1 乘区折算常驻栈正式套件用例体（入口运行时加载）。
# 夹具沿用 qa_r302_m4_arms_cases.gd 的 P5-1 臂：独立 ElementalSystem + 桩管线记录每次
# resolve_reaction 收到的系数（stub 路径 base_atk = p_snapshot × eff_coef，p_snapshot = 1.0
# 即系数逐位），桩返回 DamageResult 让 DebugStats 的 reaction_settled 计数可比。
# 乘区池注入走 RelicHandler 子类按目标 uid 分发固定清单（绕开真实遗物掷骰，无随机）。
# 乘区池集合：同池同 source_uid 重复条目（防御层取最大）、uid 0 线性合并对照、
# 条目求和后溢出到单区钳截断（cap_pool 生效）、10 池过名额截断（cap_mul_count 生效）、
# 8 池乘积过整体钳（cap_prod 生效）、M 值两两相近加 priority/pool_id 决胜的并列池。
# 残留池探针：同一 ElementalSystem 实例的逐目标结算序列，第一次 3 池 → 第二次 1 池
#（少两个）→ 10 池 → 2 池 → 空池（走早返 1.0）→ 再来 5 池。
# boost_override 钉 0（反应阻尼器恒 1.0，系数只随乘区池变）；所有比对用 var_to_bytes 逐位 ==。
extends RefCounted

const SNAP := 1.0
const COEF := 1.5

const EXPECTED_CASES := 13                   # P1 + A11 + Z1 自身（Z2 在守卫之后，同 arms 口径）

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
		"passdown": Enemy.sfx_q_passdown, "reuse": ElementalSystem.rxn_stack_reuse,
		"typed": ModifierStack.AGG_TYPED, "boost": PerfGovernor.boost_override,
		"meta": Meta._settings.duplicate(true),
	}
	PerfGovernor.set_process(false)
	_p_defaults()
	_a_arms()
	_cleanup()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


func _p_defaults() -> void:
	print("── P 两回滚开关缺省 ──")
	_check("P 进套件时 sfx_q_passdown / rxn_stack_reuse 两回滚开关缺省开",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse,
		"passdown=%s reuse=%s" % [str(Enemy.sfx_q_passdown), str(ElementalSystem.rxn_stack_reuse)])


# ── 夹具 ──────────────────────────────────────────────────────────
class RxnPipe extends RefCounted:
	# 桩管线：记录每次 resolve_reaction 收到的系数（var_to_bytes 逐位）与 ctx 乘区池
	# 条目数 / 去重后池数两组计数；返回 DamageResult 让 _settle_reaction 计 reaction_settled
	var coefs: Array = []
	var pool_ns: Array = []                 # ctx.mult_pools 条目数（含同池多条目）
	var pool_distinct: Array = []           # 去重 pool_id 后的池数（残留池探针口径）

	func resolve_reaction(p_ctx: DamageContext) -> DamageResult:
		coefs.append(var_to_bytes(p_ctx.base_atk))
		pool_ns.append(int(p_ctx.mult_pools.size()))
		var seen := {}
		for p in p_ctx.mult_pools:
			seen[(p as Dictionary).get("pool_id")] = true
		pool_distinct.append(seen.size())
		var r := DamageResult.new()
		r.final_value = p_ctx.base_atk
		return r


class RxnTarget extends Enemy:
	pass


class PoolInjectHandler extends RelicHandler:
	# 桩乘区池注入：按目标 uid 分发「乘区池集合序列」，每次 settle 消费下一组
	#（duplicate 入 ctx，ctx 条目只读约定不破；游标随处理器实例走，每臂新建即复位）
	var plan: Dictionary = {}
	var _cursor: Dictionary = {}

	func inject_hit_mult_pools(p_ctx: DamageContext, p_target: Node2D) -> void:
		if p_ctx == null:
			return
		var uid := 0 if p_target == null else int(p_target.get("uid"))
		var seq: Array = plan.get(uid, [])
		var i := int(_cursor.get(uid, 0))
		_cursor[uid] = i + 1
		if i >= seq.size():
			return
		for e in (seq[i] as Array):
			p_ctx.mult_pools.append((e as Dictionary).duplicate())


func _pool(p_id: StringName, p_uid: int, p_contrib: float, p_cap: float = 0.0,
		p_prio: int = 0) -> Dictionary:
	return {"pool_id": p_id, "source_uid": p_uid, "contrib": p_contrib,
		"cap_pool": p_cap, "priority": p_prio}


func _cap_n() -> int:
	# cap_mul_count 读法照 _relic_pool_product（balance 在场读表，缺省 8）
	return 8 if GameConfig.balance == null else int(GameConfig.balance.cap_mul_count)


func _cap_p() -> float:
	return 8.0 if GameConfig.balance == null else float(GameConfig.balance.cap_prod)


func _pool_range(p_prefix: String, p_from: int, p_to: int, p_contrib: float,
		p_prio_of: int = -1, p_prio_two: int = -1) -> Array:
	# p_from..p_to（含）连号池；p_prio_of 号池 priority 1、p_prio_two 号池 priority 2
	var out: Array = []
	for i in range(p_from, p_to + 1):
		var prio := 0
		if i == p_prio_of:
			prio = 1
		if i == p_prio_two:
			prio = 2
		out.append(_pool(StringName(p_prefix + "%02d" % i), 0, p_contrib, 0.0, prio))
	return out


func _build_plan() -> Dictionary:
	# 目标 uid → 乘区池集合序列（每次 settle 一组；同组两臂逐位比对）。
	# 名额/整体钳两组的大小按现场 cap_mul_count / cap_prod 定——断言不押具体帽值
	var cap_n := _cap_n()
	var set_many: Array = _pool_range("P", 1, cap_n + 2, 0.15, 1, 2)      # cap_n+2 池过名额截断
	var set_ctrl: Array = _pool_range("P", 1, cap_n, 0.15)               # cap_n 池对照（截断后逐位同）
	var set_prod: Array = _pool_range("P_PR", 1, 8, 1.0)                 # 8 × M2.0 必过整体钳
	return {
		9101: [
			[_pool(&"P_3A", 0, 0.5), _pool(&"P_3B", 0, 0.5, 0.0, 1), _pool(&"P_3C", 0, 0.4)],
			[                         # SET_DUP：同池同 source_uid 重复条目（防御层取最大）
				_pool(&"P_DUP", 7, 0.5), _pool(&"P_DUP", 7, 0.5), _pool(&"P_DUP", 7, 0.8),
				_pool(&"P_DUP", 0, 0.25),
			],
			set_many,                 # SET_MANY：10 池过名额截断（cap_mul_count = 8）
		],
		9102: [
			[                         # SET_CAP：求和溢出到单区钳截断
				_pool(&"P_CAP", 0, 1.2, 2.0), _pool(&"P_CAP", 0, 1.4, 2.0),
				_pool(&"P_CAP2", 3, 0.9, 0.5),
			],
			[],                       # SET_EMPTY：空池走早返 1.0
			[                         # SET_TIE：M 值两两相近（is_equal_approx 不满足传递性的组合）
				_pool(&"P_TA", 0, 5.0e-6), _pool(&"P_TB", 0, 1.5e-5), _pool(&"P_TC", 0, 2.5e-5),
				_pool(&"P_TD", 0, 5.0e-6, 0.0, 1), _pool(&"P_TE", 0, 5.0e-6, 0.0, 2),
			],
		],
		9103: [
			[_pool(&"P_DUP", 7, 0.8), _pool(&"P_DUP", 0, 0.25)],   # 取最大后的合并态 = SET_DUP
			[                         # 重复改 uid 0 线性合并（求和语义）→ 系数必须不同
				_pool(&"P_DUP", 0, 0.5), _pool(&"P_DUP", 0, 0.5), _pool(&"P_DUP", 7, 0.8),
				_pool(&"P_DUP", 0, 0.25),
			],
		],
		9104: [set_ctrl, set_prod],
	}


func _arm_run(p_reuse: bool, p_typed: bool) -> Dictionary:
	ElementalSystem.rxn_stack_reuse = p_reuse
	ModifierStack.AGG_TYPED = p_typed
	var sys := ElementalSystem.new()
	sys.name = "M4RxnSys"
	tree.get_root().add_child(sys)
	var pipe := RxnPipe.new()
	sys.pipeline = pipe
	var rh := PoolInjectHandler.new()
	rh.plan = _build_plan()
	sys.relic_handler = rh
	var settled0 := int(DebugStats.get_counter(&"reaction_settled"))
	var targets := [_mk_target(9101, Vector2(200, 600)), _mk_target(9102, Vector2(360, 600)),
		_mk_target(9103, Vector2(520, 600)), _mk_target(9104, Vector2(680, 600))]
	var rxn: int = GameConst.ReactionType.RXN_FIR_HYD
	for ti in targets.size():
		var seq: Array = rh.plan[int((targets[ti] as Enemy).uid)]
		for pools: Array in seq:
			sys._settle_reaction(targets[ti], SNAP, COEF, rxn)
	var settled_delta := int(DebugStats.get_counter(&"reaction_settled")) - settled0
	for t in targets:
		tree.get_root().remove_child(t)
		t.free()
	sys.relic_handler = null
	rh.free()
	sys.free()
	return {"coefs": pipe.coefs, "pool_ns": pipe.pool_ns, "pool_distinct": pipe.pool_distinct,
		"settled": settled_delta}


func _mk_target(p_uid: int, p_pos: Vector2) -> RxnTarget:
	var t := RxnTarget.new()
	t.uid = p_uid
	t.tags = 0
	t.hp = 100.0
	t.max_hp = 100.0
	t.position = p_pos
	tree.get_root().add_child(t)
	return t


# ── A 四臂 ────────────────────────────────────────────────────────
func _a_arms() -> void:
	print("── A P5-1 四臂：rxn_stack_reuse 关/开 × AGG_TYPED 关/开，逐位比对 ──")
	PerfGovernor.boost_override = 0                 # 反应阻尼器恒 1.0，系数只随乘区池变
	var off := _arm_run(false, false)
	var on := _arm_run(true, false)
	var off_t := _arm_run(false, true)
	var on_t := _arm_run(true, true)
	var ns: Array = off["pool_ns"]
	var ds: Array = off["pool_distinct"]
	var coefs: Array = off["coefs"]
	var n: int = coefs.size()
	var cap_n := _cap_n()
	var cap_p := _cap_p()
	var want_ds := [3, 1, cap_n + 2, 2, 0, 5, 1, 1, cap_n, 8]
	var want_ns := [3, 4, cap_n + 2, 3, 0, 5, 2, 4, cap_n, 8]
	_check("A 池数前提：同一 ElementalSystem 实例结算序列的去重池数为 %s、ctx 条目数为 %s（第 1→2 次去重池数少两个、第 2 次单池、空池第 5 次、空池后再来第 6 次多池）"
		% [str(want_ds), str(want_ns)], ds == want_ds and ns == want_ns,
		"distinct=%s pool_ns=%s" % [str(ds), str(ns)])
	_check("A 探针有效性：第 1/2 次与第 5/6 次系数逐位不同（同值则残留抓不到）",
		n == 10 and coefs[0] != coefs[1] and coefs[4] != coefs[5],
		"coefs=%s" % str(coefs))
	_check("A 空池早返：第 5 次系数恰为 p_coef（%s）逐位" % str(COEF),
		n == 10 and coefs[4] == var_to_bytes(COEF),
		"coefs[4]=%s want=%s" % [str(coefs[4] if n == 10 else "缺"), str(var_to_bytes(COEF))])
	_check("A 防御层取最大：SET_DUP（同池同 source_uid 重复）系数 = 取最大后合并态对照（第 7 次）逐位同、≠ uid 0 线性合并变体（第 8 次）",
		n == 10 and coefs[1] == coefs[6] and coefs[1] != coefs[7],
		"dup=%s single=%s sum=%s" % [str(coefs[1] if n == 10 else "缺"),
			str(coefs[6] if n == 10 else "缺"), str(coefs[7] if n == 10 else "缺")])
	_check("A 名额截断（cap_mul_count 生效）：%d 池截到 %d 名额的系数与 %d 池对照（第 9 次）逐位同"
		% [cap_n + 2, cap_n, cap_n],
		n == 10 and coefs[2] == coefs[8],
		"many=%s ctrl=%s" % [str(coefs[2] if n == 10 else "缺"), str(coefs[8] if n == 10 else "缺")])
	_check("A 整体钳（cap_prod 生效）：8 池乘积 2^8 过整体钳，第 10 次系数恰为 p_coef × cap_prod（%s）逐位"
		% str(COEF * cap_p), n == 10 and coefs[9] == var_to_bytes(COEF * cap_p),
		"coefs[9]=%s want=%s" % [str(coefs[9] if n == 10 else "缺"), str(var_to_bytes(COEF * cap_p))])
	_check("A 单区钳截断：求和 2.6 > cap_pool 2.0 钳到 2.0、0.9 > cap_pool 0.5 钳到 0.5，第 4 次系数恰为 p_coef × 4.5（%s）逐位"
		% str(COEF * 4.5), n == 10 and coefs[3] == var_to_bytes(COEF * 4.5),
		"coefs[3]=%s want=%s" % [str(coefs[3] if n == 10 else "缺"), str(var_to_bytes(COEF * 4.5))])
	_check("A 开关开（AGG_TYPED 关）：系数与池数逐位同改前臂",
		on["coefs"] == coefs and on["pool_ns"] == ns,
		"on=%s" % str(on["coefs"]))
	_check("A AGG_TYPED 开（开关关）：逐位同改前臂",
		off_t["coefs"] == coefs and off_t["pool_ns"] == ns,
		"off_t=%s" % str(off_t["coefs"]))
	_check("A 双开（开关开 + AGG_TYPED 开）：逐位同改前臂",
		on_t["coefs"] == coefs and on_t["pool_ns"] == ns,
		"on_t=%s" % str(on_t["coefs"]))
	_check("A DebugStats 计数：四臂 reaction_settled 增量相同且各 +10（每目标结算各计一次）",
		off["settled"] == 10 and on["settled"] == 10 and off_t["settled"] == 10
			and on_t["settled"] == 10,
		"off=%s on=%s off_t=%s on_t=%s" % [str(off["settled"]), str(on["settled"]),
			str(off_t["settled"]), str(on_t["settled"])])


# ── 收尾与守卫 ────────────────────────────────────────────────────
func _cleanup() -> void:
	PerfGovernor.boost_override = int(_saved.boost)
	Enemy.sfx_q_passdown = bool(_saved.passdown)
	ElementalSystem.rxn_stack_reuse = bool(_saved.reuse)
	ModifierStack.AGG_TYPED = bool(_saved.typed)
	Meta._settings = (_saved.meta as Dictionary).duplicate(true)
	Meta._save()


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
	_check("Z2 出口净场：两回滚开关复位开、AGG_TYPED 复位关、boost_override 复位进套件前值",
		Enemy.sfx_q_passdown and ElementalSystem.rxn_stack_reuse
			and not ModifierStack.AGG_TYPED
			and int(PerfGovernor.boost_override) == int(_saved.boost),
		"passdown=%s reuse=%s typed=%s boost=%d" % [str(Enemy.sfx_q_passdown),
			str(ElementalSystem.rxn_stack_reuse), str(ModifierStack.AGG_TYPED),
			int(PerfGovernor.boost_override)])
