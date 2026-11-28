# tests/qa_r301_r5_hit_relic_cases.gd — R301 R5 M2-A1 用例体。
# 手工 RelicData 直写 owned（公开数组、测试直写口径）——13 件命中遗物齐 + 运行态逐项注入，
# hit_plan_unrolled_override 0/1 两臂各跑两次命中（FOCUS 步进累积）：
# mult_pools 逐字段序列、遗物 rng 终态逐位相同。覆盖 Enemy（直读+GUILLOTINE）/ 属性桩（反射）/ null 三类目标。
extends RefCounted

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _nodes: Array[Node] = []
var _handlers: Array = []                  # _mk_handler 建的 RelicHandler 节点（_free_nodes 释放）


# Enemy 桩（take_result 不参与——inject 只读目标态）
class StubEnemy extends Enemy:
	pass


# 属性桩（非 Enemy 路径——tags/max_hp/hp 经 .get 反射读）
class StubProps extends Node2D:
	var uid: int = 0
	var dead: bool = false
	var hitbox_r: float = 12.0
	var tags: int = 0
	var hp: float = 100.0
	var max_hp: float = 100.0


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _mk_relic(p_fx: StringName, p_params: Dictionary) -> RelicData:
	var d := RelicData.new()
	d.id = p_fx
	d.display_name = String(p_fx)
	d.effect_id = p_fx
	d.params = p_params
	return d


func _mk_handler(p_seed: int) -> RelicHandler:
	# 13 件齐 + 运行态逐项置位（owner 由测试直写，activate 的事件绑定不参与）
	var rh := RelicHandler.new()
	rh.rng.seed = p_seed
	rh.owned.append(_mk_relic(&"REL_EF_ELITE_DMG",
		{"tags": [1], "mult": 1.5, "pool": "elite_dmg"}))
	rh.owned.append(_mk_relic(&"REL_EF_KILL_FRENZY", {"per_stack": 0.08}))
	rh.owned.append(_mk_relic(&"REL_EF_DOUBLE_TAP", {"chance": 0.15, "mult": 1.2}))
	rh.owned.append(_mk_relic(&"REL_EF_GLASS", {"bonus": 0.4}))
	rh.owned.append(_mk_relic(&"REL_EF_BOUNCE_MOMENTUM",
		{"per_bounce_pct": 0.1, "max_layers": 5, "pool": "bounce_dmg"}))
	rh.owned.append(_mk_relic(&"REL_EF_GREED_GOLD",
		{"per_gold": 20.0, "step": 0.05, "cap_steps": 10}))
	rh.owned.append(_mk_relic(&"REL_EF_FAULTLESS", {"step": 0.02}))
	rh.owned.append(_mk_relic(&"REL_EF_VANGUARD", {"mult": 2.0}))
	rh.owned.append(_mk_relic(&"REL_EF_CRIMSON_RUSH", {"pct": 0.5, "step": 0.30}))
	rh.owned.append(_mk_relic(&"REL_EF_ELITE_WINDOW", {"step": 0.25}))
	rh.owned.append(_mk_relic(&"REL_EF_FOCUS_MARK", {"step": 0.03, "cap": 10}))
	rh.owned.append(_mk_relic(&"REL_EF_BLOOD_TITHE", {"step": 0.15}))
	rh.owned.append(_mk_relic(&"REL_EF_RESONANT", {"step": 0.06}))
	rh._frenzy_stacks = 3
	rh._frenzy_left = 5.0
	rh._faultless_stacks = 2
	rh._elite_window_left = 3.0
	rh._tithe_paid_wave = true
	rh._resonant_stacks = 2
	rh._resonant_left = 4.0
	rh._mark_target_iid = 0
	rh._mark_steps = 0
	rh._uid_target_refs.clear()
	_handlers.append(rh)
	return rh


func _mk_ctx(p_bounce: int, p_hp_pct: float) -> DamageContext:
	var c := DamageContext.make()
	c.bounce_count = p_bounce
	c.player_hp_pct = p_hp_pct
	return c


func _pools_sig(p_pools: Array) -> Array:
	var out: Array = []
	for p in p_pools:
		out.append([p["pool_id"], p["source_uid"], p["contrib"], p["cap_pool"], p["priority"]])
	return out


func _run_arm(p_unroll: int, p_target: Node2D) -> Array:
	# 单臂：独立 handler + 两次命中（ctx 各自新建——bounce/hp_pct 输入相同）
	RelicHandler.hit_plan_unrolled_override = p_unroll
	var rh := _mk_handler(20261128)
	var sig := []
	var rng_states := []
	for i in 2:
		var ctx := _mk_ctx(2, 0.2)
		rh.inject_hit_mult_pools(ctx, p_target)
		sig.append(_pools_sig(ctx.mult_pools))
		rng_states.append(rh.rng.state)
	RelicHandler.hit_plan_unrolled_override = -1
	return [sig, rng_states, rh._mark_steps, rh._uid_target_refs.keys()]


func _mk_enemy() -> StubEnemy:
	var en := StubEnemy.new()
	en.uid = 8100
	en.hitbox_r = 12.0
	en.hp = 100.0
	en.max_hp = 100.0
	en.tags = 1                            # TAG_ELITE 位（elite 池门槛）
	en.position = Vector2(360.0, 640.0)
	tree.root.add_child(en)
	_nodes.append(en)
	return en


func _free_nodes() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	for h in _handlers:
		if is_instance_valid(h):
			h.free()
	_handlers.clear()


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"arm": RelicHandler.hit_plan_unrolled_override, "frame": GameConfig.frame_stamp}
	print("── R1 Enemy 目标两臂对拍（直读 + GUILLOTINE 记忆） ──")
	var en := _mk_enemy()
	var arm_off := _run_arm(0, en)
	var arm_on := _run_arm(-1, en)
	_check("R1 两臂 mult_pools 序列逐字段相同（2 命中、池 ≥8）",
		arm_off[0] == arm_on[0] and (arm_on[0] as Array).size() == 2
		and (arm_on[0][0] as Array).size() >= 8,
		"%s vs %s" % [str(arm_off[0]), str(arm_on[0])])
	_check("R1 两臂遗物 rng 终态逐位相同", arm_off[1] == arm_on[1],
		"%s vs %s" % [str(arm_off[1]), str(arm_on[1])])
	_check("R1 两臂 FOCUS 步进累积相同且为 2", arm_off[2] == arm_on[2] and arm_on[2] == 2,
		"%d vs %d" % [arm_off[2], arm_on[2]])
	_check("R1 两臂 GUILLOTINE uid 记忆相同且非空", arm_off[3] == arm_on[3]
		and (arm_on[3] as Array).size() == 1, "")
	print("── R2 属性桩目标两臂对拍（.get 反射路径） ──")
	var pr := StubProps.new()
	pr.uid = 8101
	pr.position = Vector2(400.0, 640.0)
	tree.root.add_child(pr)
	_nodes.append(pr)
	var arm_off_p := _run_arm(0, pr)
	var arm_on_p := _run_arm(-1, pr)
	_check("R2 两臂 mult_pools 序列相同", arm_off_p[0] == arm_on_p[0],
		"%s vs %s" % [str(arm_off_p[0]), str(arm_on_p[0])])
	_check("R2 两臂 rng 终态相同", arm_off_p[1] == arm_on_p[1], "")
	print("── R3 TAP 掷骰确实发生 ──")
	var rh_probe := _mk_handler(20261128)
	var s0: int = rh_probe.rng.state
	rh_probe.inject_hit_mult_pools(_mk_ctx(2, 0.2), en)
	_check("R3 命中后 rng 态偏离初值（HIT_TAP 掷骰）", rh_probe.rng.state != s0, "")
	print("── R4 null 目标两臂对拍 ──")
	var arm_off_n := _run_arm(0, null)
	var arm_on_n := _run_arm(-1, null)
	_check("R4 null 目标两臂 mult_pools 相同", arm_off_n[0] == arm_on_n[0],
		"%s vs %s" % [str(arm_off_n[0]), str(arm_on_n[0])])
	_check("R4 null 目标两臂 rng 终态相同", arm_off_n[1] == arm_on_n[1], "")
	_check("R4 null 目标无 GUILLOTINE 记忆", (arm_on_n[3] as Array).is_empty(), "")
	print("── R5 命中遗物池覆盖面（Enemy 臂内容锚） ──")
	var names := {}
	for row in arm_on[0][0]:
		names[row[0]] = true
	for expect in [&"elite_dmg", &"frenzy_dmg", &"glass_dmg", &"bounce_dmg",
		&"faultless_dmg", &"vanguard_dmg", &"lowhp_dmg", &"elite_window_dmg",
		&"focus_dmg", &"tithe_dmg", &"resonant_dmg"]:
		_check("R5 池含 %s" % expect, names.has(expect), str(names.keys()))
	_free_nodes()
	RelicHandler.hit_plan_unrolled_override = int(_saved["arm"])
	GameConfig.frame_stamp = int(_saved["frame"])
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
