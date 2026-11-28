# tests/qa_r301_r5_hit_index_cases.gd — R301 R5 M2-A1 用例体。
# 五类词条栈（多重池 / 无钩 / 只挂 ON_TICK 且 proc=1 / 只挂 ON_TICK 且 proc<1 / 监听 ON_HIT）
# 在 dispatch_list_override 0/1 两臂下：触发序列、frame_triggered/_last_trigger_frame/
# cooldown_left、proc_rng 终态逐位相同；不监听但 proc<1 的词条两臂都消耗掷骰（D13-3）。
# MULT 清单：collect_mult_pools 只返回 MULT 池、attach 后清单重建。
extends RefCounted

const SPY_ID := &"R5_TEST_SPY"

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}

var _spy_a: SpyEffect = null
var _spy_b: SpyEffect = null


# 观测用自定义效果（TraitEffect._custom 注册——测试扩展口）
class SpyEffect extends TraitEffect:
	var calls: Array = []

	func handle(p_trait: TraitBase, p_ctx: TraitContext) -> void:
		calls.append([p_trait.data.id, GameConfig.frame_stamp])


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _mk_data(p_id: StringName, p_pool: int, p_effect: StringName, p_hooks: Array[int],
		p_proc: float) -> TraitData:
	var d := TraitData.new()
	d.id = p_id
	d.pool = p_pool
	d.pool_id = p_id
	d.effect_id = p_effect
	d.event_hooks = p_hooks
	d.proc_chance = p_proc
	d.value = 1.0
	return d


func _mk_stack() -> TraitStack:
	# 五类词条，挂载序固定：多重池 / 无钩 / 不监听 proc=1 / 不监听 proc<1 / 监听
	var ts := TraitStack.new()
	ts.attach(_mk_data(&"T_MULT", GameConst.PoolClass.MULT, SPY_ID,
		[GameConst.TraitEvent.ON_HIT], 1.0))
	ts.attach(_mk_data(&"T_NOHOOK", GameConst.PoolClass.ADD, SPY_ID, [], 1.0))
	ts.attach(_mk_data(&"T_OTHER1", GameConst.PoolClass.ADD, SPY_ID,
		[GameConst.TraitEvent.ON_TICK], 1.0))
	ts.attach(_mk_data(&"T_OTHER05", GameConst.PoolClass.ADD, SPY_ID,
		[GameConst.TraitEvent.ON_TICK], 0.5))
	ts.attach(_mk_data(&"T_LISTEN", GameConst.PoolClass.ADD, SPY_ID,
		[GameConst.TraitEvent.ON_HIT], 1.0))
	return ts


func _run_stack(p_dispatch_arm: int) -> Dictionary:
	# 两臂各建一份栈与 spy（数据定义相同、proc_rng 种子由 id 派生同值），
	# 两次 ON_HIT 派发（换帧）；返回逐词条状态快照 + spy 调用序列
	var spy: SpyEffect = _spy_a if p_dispatch_arm == -1 else _spy_b
	TraitEffect._custom[SPY_ID] = spy
	spy.calls.clear()
	GameConfig.frame_stamp = 100
	var ts := _mk_stack()
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	var state0 := {}
	for mounted in ts.traits:
		state0[mounted.data.id] = [mounted.frame_triggered, mounted._last_trigger_frame,
			mounted.cooldown_left, mounted.proc_rng.state, mounted.in_dispatch]
	ts.dispatch(GameConst.TraitEvent.ON_HIT, tctx)
	GameConfig.frame_stamp = 101
	ts.dispatch(GameConst.TraitEvent.ON_HIT, tctx)
	var out := {"calls": spy.calls.duplicate(true), "state0": state0, "traits": []}
	for mounted in ts.traits:
		out["traits"].append([mounted.data.id, mounted.frame_triggered,
			mounted._last_trigger_frame, mounted.cooldown_left, mounted.proc_rng.state,
			mounted.in_dispatch])
	return out


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"frame": GameConfig.frame_stamp, "arm": TraitStack.dispatch_list_override}
	_spy_a = SpyEffect.new()
	_spy_b = SpyEffect.new()
	print("── D1 派发清单两臂对拍 ──")
	_d1_dispatch_arms()
	print("── D2 清单自愈（直改 traits 追加） ──")
	_d2_self_heal()
	print("── D3 MULT 清单 ──")
	_d3_mult_list()
	TraitEffect._custom.erase(SPY_ID)
	GameConfig.frame_stamp = int(_saved["frame"])
	TraitStack.dispatch_list_override = int(_saved["arm"])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── D1：dispatch_list_override -1/0 两臂，触发判定与 RNG 终态逐位相同 ──
func _d1_dispatch_arms() -> void:
	var arm_list := _run_stack(-1)
	var arm_all := _run_stack(0)
	_check("D1 两臂 spy 触发序列相同", arm_list["calls"] == arm_all["calls"],
		"%s vs %s" % [str(arm_list["calls"]), str(arm_all["calls"])])
	_check("D1 两臂逐词条状态相同（5 词条）",
		arm_list["traits"] == arm_all["traits"] and arm_list["traits"].size() == 5,
		"%s vs %s" % [str(arm_list["traits"]), str(arm_all["traits"])])
	# 语义锚：监听词条两次触发（100/101 帧）；只挂 ON_TICK 且 proc<1 的词条两次派发
	# 都消耗掷骰（can_trigger 先掷后判监听，D13-3）；其余三类不掷骰不触发
	var st := {}
	var st0 := {}
	for row in arm_list["traits"]:
		st[row[0]] = row
	for k in arm_list["state0"].keys():
		st0[k] = arm_list["state0"][k]
	var listen: Array = st[&"T_LISTEN"]
	var other05: Array = st[&"T_OTHER05"]
	var other1: Array = st[&"T_OTHER1"]
	var nohook: Array = st[&"T_NOHOOK"]
	var mult: Array = st[&"T_MULT"]
	_check("D1 监听词条触发两次（帧 101，spy 恰 2 次）",
		listen[1] and listen[2] == 101 and arm_list["calls"].size() == 2, str(listen))
	_check("D1 不监听 proc<1 词条不触发、不写帧位",
		not bool(other05[1]) and other05[2] == -1, str(other05))
	_check("D1 不监听 proc<1 词条掷骰两次（rng 态偏离初值）",
		other05[4] != st0[&"T_OTHER05"][3], "")
	_check("D1 不监听 proc=1 / 无钩 / 多重池词条不掷骰（rng 态 == 初值）",
		other1[4] == st0[&"T_OTHER1"][3] and nohook[4] == st0[&"T_NOHOOK"][3]
		and mult[4] == st0[&"T_MULT"][3], "")
	_check("D1 三类不掷骰词条 frame_triggered 均 false",
		not bool(other1[1]) and not bool(nohook[1]) and not bool(mult[1]), "")


# ── D2：清单建好后直接往 traits 追加词条——下一次派发自愈（traits.size() 守卫） ──
func _d2_self_heal() -> void:
	for arm in [-1, 0]:
		TraitStack.dispatch_list_override = arm
		var spy := SpyEffect.new()
		TraitEffect._custom[SPY_ID] = spy
		var ts := _mk_stack()
		GameConfig.frame_stamp = 200
		ts.dispatch(GameConst.TraitEvent.ON_HIT, TraitContext.new())
		var late := _mk_data(&"T_LATE", GameConst.PoolClass.ADD, SPY_ID,
			[GameConst.TraitEvent.ON_HIT], 1.0)
		var tb := TraitBase.new()
		tb.setup(late)
		ts.traits.append(tb)                     # 绕过 attach 直改源数组
		GameConfig.frame_stamp = 201
		ts.dispatch(GameConst.TraitEvent.ON_HIT, TraitContext.new())
		var late_called := false
		for c in spy.calls:
			if c[0] == &"T_LATE":
				late_called = true
		_check("D2 臂 %d：直改追加词条下一次派发生效（清单自愈）" % arm,
			late_called and tb.frame_triggered and tb._last_trigger_frame == 201,
			"%s %s" % [str(spy.calls), str(tb._last_trigger_frame)])


# ── D3：MULT 清单——collect_mult_pools 只出 MULT 池；attach 后立即看到新 MULT 词条 ──
func _d3_mult_list() -> void:
	TraitStack.dispatch_list_override = -1
	TraitEffect._custom[SPY_ID] = _spy_a
	var ts := TraitStack.new()
	ts.attach(_mk_data(&"M1_ADD", GameConst.PoolClass.ADD, SPY_ID,
		[GameConst.TraitEvent.ON_HIT], 1.0))
	ts.attach(_mk_data(&"M1_MULT", GameConst.PoolClass.MULT, SPY_ID, [], 1.0))
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	var pools := ts.collect_mult_pools(tctx)
	_check("D3 只返回 MULT 池（1 条，contrib=层边际式）", pools.size() == 1
		and pools[0]["pool_id"] == &"M1_MULT" and float(pools[0]["contrib"]) > 0.0,
		str(pools))
	ts.attach(_mk_data(&"M1_MULT2", GameConst.PoolClass.MULT, SPY_ID, [], 1.0))
	var pools2 := ts.collect_mult_pools(tctx)
	_check("D3 attach 新 MULT 词条后清单重建（2 条）", pools2.size() == 2, str(pools2))
	var before: float = float(pools2[0]["contrib"])
	ts.attach(_mk_data(&"M1_MULT", GameConst.PoolClass.MULT, SPY_ID, [], 1.0))
	var pools3 := ts.collect_mult_pools(tctx)
	var found := false
	var grew := false
	for p in pools3:
		if p["pool_id"] == &"M1_MULT":
			found = true
			if float(p["contrib"]) > before:
				grew = true
	_check("D3 同 ID 叠层后清单仍 2 条且 M1_MULT 在列", found and pools3.size() == 2,
		str(pools3))
	_check("D3 同 ID 叠层层数同步（contrib 随 layers 增）", grew, str(pools3))
