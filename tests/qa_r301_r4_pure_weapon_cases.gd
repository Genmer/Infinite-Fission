# tests/qa_r301_r4_pure_weapon_cases.gd — R301 第四轮批次 A 用例体。
# L1 光束孪生 / L2 迸裂孪生 / L3 力场孪生（B-3/B-4 反射读改直读：Enemy 桩与同字段
# Node2D 桩同一调用序列逐项比较）/ L4 易伤恰一次（B-2 删第二次 inject_vuln_pool）/
# L5 烤图观测口（C-1b 默认关、两臂产物相同）/ MICRO（_hits_along_ray 每候选耗时报数）。
# 夹具：真 SpaceGrid + 真 DamagePipeline（L2）或结算记录桩（L4）+ StubTarget 同款目标桩
# （qa_r301_arcshare_cases.gd 先例）；直击目标恒 Enemy 桩（DamageContext.target 硬类型）。
extends RefCounted

const HitBurst := preload("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")
const DT := 1.0 / 60.0
const CENTER := Vector2(360.0, 640.0)
const SEED := 20261128
const WEAPON_POS := Vector2(100.0, 640.0)
const BEAM_DIR := Vector2.RIGHT
const BEAM_LENGTH := 560.0


# 结算目标桩（Enemy 子类——DamageContext.target 硬类型，qa_r301_arcshare 先例）；
# take_result 只记账（真件管线九步 9b 内部落血走此口）。
class SettleStub extends Enemy:
	var trace = null

	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		if trace != null:
			trace.append([uid, p_r.final_value])


# 纯 Node2D 桩（只带 uid/dead/hitbox_r/charge_stacks——反射臂；add_charge_stacks
# 镜像 enemy.gd 通用标记通道，_gain_charge 两臂走同一入口）
class NodeStub extends Node2D:
	var uid: int = 0
	var dead: bool = false
	var hitbox_r: float = 14.0
	var charge_stacks: int = 0

	func add_charge_stacks(p_delta: int, p_cap: int) -> int:
		charge_stacks = clampi(charge_stacks + maxi(p_delta, 0), 0, maxi(p_cap, charge_stacks))
		return charge_stacks


# 结算记录管线（L4 观测 ctx.mult_pools；非 DamagePipeline——落血走调用方 take_result 双轨）
class RecPipe extends RefCounted:
	var seen: Array = []

	func resolve(p_ctx: DamageContext) -> DamageResult:
		var vulns := 0
		for pool in p_ctx.mult_pools:
			if pool.get("pool_id") == &"vuln":
				vulns += 1
		seen.append({"vuln": vulns, "pools": p_ctx.mult_pools.size()})
		var r := DamageResult.new()
		r.final_value = 1.0
		return r


# W8 力场结算宿主桩（qa_r294 StubJudgeHost 同款：ctx 不挂 target——Node2D 桩可走全链；
# 结算数在 build_damage_context 计）
class StubSettleHost extends WeaponBase:
	var builds: int = 0

	func build_damage_context(p_target: Node2D) -> DamageContext:
		builds += 1
		var ctx := DamageContext.new()
		ctx.source_uid = uid
		ctx.target_uid = int(p_target.get("uid"))
		ctx.base_atk = 4.0
		ctx.pos = p_target.global_position
		return ctx

	func inject_vuln_pool(_p_ctx: DamageContext, _p_target: Node2D) -> void:
		pass


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _wd: WeaponData = null
var _w: WeaponBase = null
var _grid: SpaceGrid = null
var _pipe: RefCounted = null
var _targets: Array[SettleStub] = []
var _nodes: Array[Node2D] = []
var _trace: Array = []
var _micro_cands: Array[Node2D] = []
var _micro_hits: Array[Node2D] = []
var _micro_ts: Array[float] = []


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _make_weapon_data() -> WeaponData:
	var d := WeaponData.new()
	d.id = &"W_R4_PURE"
	d.display_name = "R4 纯优化夹具"
	d.form = GameConst.WeaponForm.MELEE
	d.crit_rate = 0.0                             # 零掷骰（确定性）
	d.crit_dmg = 2.0
	d.hitbox_r = 6.0
	for i in range(5):
		var ls := WeaponLevelStats.new()
		ls.base_atk = 10.0
		ls.rof = 8.0
		ls.cd = 0.5
		ls.pierce = 1
		ls.pellets = 1
		d.upgrade_table.append(ls)
	return d


func _teardown_world() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	_targets.clear()
	_trace.clear()
	if _w != null and is_instance_valid(_w):
		_w.free()
	_w = null
	_grid = null
	_pipe = null


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"native": SpaceGrid.NATIVE_QUERIES, "budget": DamagePipeline.settle_budget_override,
		"frame": GameConfig.frame_stamp, "proc": PerfGovernor.is_processing(),
		"ctx": ArcSlash.ctx_reuse_override, "burst": HitBurst.burst_dedupe_override,
		"cap": HitBurst.burst_max_targets_override, "dropped": HitBurst.dropped_dupe,
		"trace": TextureFactory.texbake_trace}
	PerfGovernor.set_process(false)
	SpaceGrid.NATIVE_QUERIES = false
	DamagePipeline.settle_budget_override = -2
	ArcSlash.ctx_reuse_override = 0
	_wd = _make_weapon_data()
	print("── L1 光束孪生（B-3 反射读改直读） ──")
	_l1_twin()
	print("── L2 迸裂孪生（B-4 反射读改直读） ──")
	_l2_twin()
	print("── L3 力场孪生（B-4 反射读改直读） ──")
	_l3_twin()
	print("── L4 易伤恰一次（B-2 删第二次 inject_vuln_pool） ──")
	_l4_vuln_once()
	print("── MICRO _hits_along_ray 每候选耗时 ──")
	_micro()
	print("── L5 烤图观测口（C-1b） ──")
	_l5_texbake()
	_cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func _cleanup() -> void:
	SpaceGrid.NATIVE_QUERIES = bool(_saved.native)
	DamagePipeline.settle_budget_override = int(_saved.budget)
	ArcSlash.ctx_reuse_override = int(_saved.ctx)
	HitBurst.burst_dedupe_override = int(_saved.burst)
	HitBurst.burst_max_targets_override = int(_saved.cap)
	HitBurst.dropped_dupe = int(_saved.dropped)
	HitBurst._dedup_targets.clear()
	HitBurst._cap_settled = 0
	TextureFactory.texbake_trace = bool(_saved.trace)
	OrbitField.reset_detonate_gates()
	LaserBeam.scorch_pool_reset()
	GameConfig.frame_stamp = int(_saved.frame)
	PerfGovernor.set_process(bool(_saved.proc))


# ── L1 光束孪生：同 spawn 参数两束，Enemy 桩臂 vs Node2D 桩臂逐拍比较 ──
func _l1_arm(p_enemy: bool) -> Array:
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	var beam := LaserBeam.new()
	beam.spawn({"depth": 0, "dmg_mult": 1.0, "team": 0, "tick_atk": 6.0, "tick_rate": 8.0,
		"beam_length": BEAM_LENGTH, "lifetime": 0.0, "beam_width": 14.0, "pierce": 3,
		"target_uid": 102, "position": WEAPON_POS, "dir": BEAM_DIR})
	beam.set_origin(WEAPON_POS)
	beam.enemy_grid = _grid
	_nodes.clear()
	_targets.clear()
	var defs := [
		[100, Vector2(260.0, 640.0), false],      # t=160 贯穿 1
		[101, Vector2(420.0, 640.0), false],      # t=320 贯穿 2（tick2 起死亡）
		[102, Vector2(580.0, 640.0), false],      # t=480 贯穿 3 / _scan_target 锁定
		[103, Vector2(700.0, 640.0), false],      # t=600 束外（对照）
		[104, Vector2(260.0, 700.0), false],      # 垂距 60 > 窄相 reach（对照）
		[105, Vector2(60.0, 640.0), false],       # t<0 束后（对照）
		[106, Vector2(260.0, 660.0), false],      # t=160 垂距 20 ≤ 7+14（hitbox_r 读值敏感）
	]
	for def in defs:
		var n: Node2D
		if p_enemy:
			var t := SettleStub.new()
			t.uid = int(def[0])
			t.hitbox_r = 14.0
			n = t
			_targets.append(t)
		else:
			var s := NodeStub.new()
			s.uid = int(def[0])
			s.hitbox_r = 14.0
			n = s
		n.position = def[1] as Vector2
		if bool(def[2]):
			n.set("dead", true)
		tree.root.add_child(n)
		_nodes.append(n)
	_grid.rebuild(_nodes)
	LaserBeam.scorch_pool_reset()
	var snaps: Array = []
	for tick in range(4):
		GameConfig.frame_stamp += 1
		if tick == 2:
			_nodes[1].set("dead", true)           # 101 死亡（死亡门生效拍）
		_grid.rebuild(_nodes)
		var hits := beam._hits_along_ray(BEAM_DIR, 3)
		var uids: Array = []
		for h in hits:
			uids.append(int(h.get("uid")))
		var ts: Array = beam._ray_ts.duplicate()
		var sc := beam._scan_target()
		var scan_uid := -1 if sc == null else int(sc.get("uid"))
		var valids: Array = []
		for n2 in _nodes:
			valids.append(beam._tgt_valid(n2))
		var i := 0
		for h2 in hits:
			beam._on_hit_target(h2, DT, i == 0)
			i += 1
		var excl: Array = beam._hit_exclusions.keys()
		excl.sort()
		snaps.append({"uids": uids, "ts": ts, "scan": scan_uid, "valid": valids, "excl": excl})
	LaserBeam.scorch_pool_reset()
	for n3 in _nodes:
		if is_instance_valid(n3):
			n3.free()
	_nodes.clear()
	_targets.clear()
	if is_instance_valid(beam):
		beam.free()
	_grid = null
	return snaps


func _l1_twin() -> void:
	var a := _l1_arm(true)
	var b := _l1_arm(false)
	_check("L1 光束孪生：4 拍逐拍快照相同（uid 序列/_ray_ts/_scan_target/_tgt_valid/_hit_exclusions）",
		a == b, "敌臂 %d 拍 / 桩臂 %d 拍" % [(a as Array).size(), (b as Array).size()])
	var s0: Dictionary = a[0]
	var uids0: Array = (s0.get("uids") as Array).duplicate()
	uids0.sort()
	_check("L1 夹具有效：首拍贯穿集 = {100,101,106}（106 靠 hitbox_r=14 过窄相，预算 3 裁 102）",
		uids0 == [100, 101, 106], str(uids0))
	var sl: Dictionary = a[a.size() - 1]
	var uidsl: Array = (sl.get("uids") as Array).duplicate()
	uidsl.sort()
	_check("L1 夹具有效：101 死亡后贯穿集 = {100,102,106}（死亡门生效）", uidsl == [100, 102, 106], str(uidsl))
	_check("L1 夹具有效：_hit_exclusions 累计 {100,101,102,106}（_on_hit_target 入排除集）",
		(sl.get("excl") as Array) == [100, 101, 102, 106], str(sl.get("excl")))
	var any_valid := false
	for snap in a:
		if true in ((snap as Dictionary).get("valid") as Array):
			any_valid = true
	_check("L1 夹具有效：_tgt_valid 对锁定目标 102 判真", any_valid, "")


# ── L2 迸裂孪生：直击目标恒 Enemy 桩；候选桩按臂选型 ──
func _burst_world(p_enemy_cands: bool, p_trace_on: bool) -> void:
	_pipe = DamagePipeline.new()
	(_pipe as DamagePipeline).set_rng_seed(42)
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	_w = OrbitWeapon.new()
	(_w as OrbitWeapon).setup(_wd, null, {"pipeline": _pipe, "enemy_grid": _grid})
	tree.root.add_child(_w)
	_targets.clear()
	_nodes.clear()
	_trace.clear()
	var defs := [
		[5000, Vector2(0.0, 0.0), false],         # 直击主目标（迸裂排除）
		[5001, Vector2(30.0, 0.0), false],        # 合格
		[5002, Vector2(0.0, 50.0), false],        # 合格
		[5003, Vector2(-70.0, 0.0), false],       # 合格
		[5004, Vector2(0.0, 75.0), false],        # 合格
		[5005, Vector2(100.0, 0.0), false],       # 半径 80 查询外（对照）
		[5006, Vector2(0.0, 40.0), true],         # 死亡（dead 门对照）
		[5007, Vector2(45.0, 45.0), false],       # 合格
	]
	for def in defs:
		var uid := int(def[0])
		var pos := CENTER + (def[1] as Vector2)
		var n: Node2D
		if uid == 5000 or p_enemy_cands:
			var t := SettleStub.new()
			t.uid = uid
			t.hitbox_r = 12.0
			t.hp = 1.0e9
			t.max_hp = 1.0e9
			t.position = pos
			t.trace = _trace if p_trace_on else null
			if bool(def[2]):
				t.dead = true
			tree.root.add_child(t)
			_targets.append(t)
			n = t
		else:
			var s := NodeStub.new()
			s.uid = uid
			s.hitbox_r = 12.0
			s.position = pos
			if bool(def[2]):
				s.dead = true
			tree.root.add_child(s)
			n = s
		_nodes.append(n)
	_grid.rebuild(_nodes)


func _fire_burst() -> void:
	var eff = HitBurst.new()
	var tb := TraitBase.new()
	var td := TraitData.new()
	td.value = 0.35
	td.params = {"radius": 80.0}
	tb.data = td
	tb.layers = 1
	var direct: Node2D = _targets[0]
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	tctx.weapon = _w
	tctx.target = direct
	tctx.damage_ctx = _w.build_damage_context(direct)
	eff.handle(tb, tctx)


func _burst_trace_arm() -> Dictionary:
	_burst_world(true, true)
	HitBurst.burst_dedupe_override = 0
	HitBurst.burst_max_targets_override = -1
	GameConfig.frame_stamp += 1
	(_pipe as DamagePipeline).begin_frame(GameConfig.frame_stamp, true)
	seed(SEED)
	_fire_burst()
	var uids: Array = []
	var min_v := INF
	for e in _trace:
		uids.append(int((e as Array)[0]))
		min_v = minf(min_v, float((e as Array)[1]))
	var out := {"uids": uids, "min_value": min_v}
	_teardown_world()
	return out


func _burst_seeded_arm(p_enemy: bool) -> int:
	_burst_world(p_enemy, false)
	HitBurst.burst_dedupe_override = 1
	HitBurst.burst_max_targets_override = 0     # 预置集外的合格候选立即 break，绝不建 ctx
	GameConfig.frame_stamp += 1
	(_pipe as DamagePipeline).begin_frame(GameConfig.frame_stamp, true)
	HitBurst._dedup_targets.clear()
	HitBurst._dedup_weapon = _w.uid
	HitBurst._dedup_frame = GameConfig.frame_stamp
	for u in [5001, 5002, 5003, 5004, 5007]:
		HitBurst._dedup_targets[u] = true
	var d0: int = HitBurst.dropped_dupe
	seed(SEED)
	_fire_burst()
	var skip := HitBurst.dropped_dupe - d0
	_teardown_world()
	return skip


func _l2_twin() -> void:
	var a := _burst_trace_arm()
	var a_uids: Array = (a.get("uids") as Array).duplicate()
	a_uids.sort()
	_check("L2 夹具有效：Enemy 臂结算轨迹 5 条且终值 > 0（uid 集 = 合格候选）",
		a_uids == [5001, 5002, 5003, 5004, 5007] and float(a.get("min_value")) > 0.0,
		"%s min %.4f" % [str(a_uids), float(a.get("min_value"))])
	var se := _burst_seeded_arm(true)
	var sn := _burst_seeded_arm(false)
	_check("L2 迸裂孪生：去重门判定两桩相同（dropped_dupe 增量相等）",
		se == sn and sn > 0, "Enemy 臂 %d / Node2D 桩臂 %d" % [se, sn])
	_check("L2 迸裂孪生：增量 = 预置合格集大小（逐候选 uid 读值与直读一致）",
		sn == 5, "实测 %d" % sn)


# ── L3 力场孪生：StubSettleHost 宿主（ctx 不挂 target），候选桩按臂选型 ──
func _orbit_arm(p_enemy: bool) -> Dictionary:
	OrbitField.reset_detonate_gates()
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	var w := StubSettleHost.new()
	w.setup(_wd, null, {"enemy_grid": _grid})
	var field := OrbitField.new()
	field.weapon = w
	field.orb_radius = 40.0
	field.orbit_radius = 90.0
	field.knockback = 0.0
	field.charge_gain_cd = 0.5
	field.charge_max = 5.0
	field._last_center = CENTER
	_nodes.clear()
	_targets.clear()
	var defs := [
		[200, Vector2(90.0, 0.0), false, 0],      # 球 0 球心（接触命中）
		[201, Vector2(100.0, 0.0), true, 0],      # 死亡（dead 门对照）
		[202, Vector2(10.0, 0.0), false, 0],      # 空池（脉冲 charge 门对照）
		[203, Vector2(-90.0, 0.0), false, 0],     # 球 1 球心（接触命中）
		[204, Vector2(35.0, 0.0), false, 1],      # 预蓄 1（脉冲命中，两球查询外）
		[205, Vector2(20.0, 0.0), false, 1],      # 预蓄 1（脉冲命中，两球查询外）
	]
	for def in defs:
		var pos := CENTER + (def[1] as Vector2)
		var n: Node2D
		if p_enemy:
			var t := SettleStub.new()
			t.uid = int(def[0])
			t.hitbox_r = 12.0
			n = t
			_targets.append(t)
		else:
			var s := NodeStub.new()
			s.uid = int(def[0])
			s.hitbox_r = 12.0
			n = s
		n.position = pos
		if bool(def[2]):
			n.set("dead", true)
		if int(def[3]) > 0:
			OrbitField.set_charge(n, int(def[3]))
		tree.root.add_child(n)
		_nodes.append(n)
	_grid.rebuild(_nodes)
	var h0 := DebugStats.get_counter(&"orbit_hit")
	field._judge_orb(0, CENTER + Vector2(90.0, 0.0), CENTER)
	field._judge_orb(1, CENTER + Vector2(-90.0, 0.0), CENTER)
	var pulses := field.gravity_pulse()
	var out := {"gain_cd": field._gain_cd.duplicate(), "blades": field._blade_hits.duplicate(),
		"charged": field.charged_hits, "orbit_hit": DebugStats.get_counter(&"orbit_hit") - h0,
		"pulses": pulses}
	for n2 in _nodes:
		if is_instance_valid(n2):
			n2.free()
	_nodes.clear()
	_targets.clear()
	if is_instance_valid(field):
		field.free()
	if is_instance_valid(w):
		w.free()
	_grid = null
	return out


func _l3_twin() -> void:
	var a := _orbit_arm(true)
	var b := _orbit_arm(false)
	_check("L3 力场孪生：_gain_cd 两桩相同",
		(a.get("gain_cd") as Dictionary) == (b.get("gain_cd") as Dictionary),
		"%s vs %s" % [str(a.get("gain_cd")), str(b.get("gain_cd"))])
	_check("L3 力场孪生：_blade_hits 两桩相同",
		(a.get("blades") as Dictionary) == (b.get("blades") as Dictionary), "")
	_check("L3 力场孪生：charged_hits 两桩相同",
		int(a.get("charged")) == int(b.get("charged")),
		"%d vs %d" % [int(a.get("charged")), int(b.get("charged"))])
	_check("L3 力场孪生：orbit_hit 计数两桩相同",
		int(a.get("orbit_hit")) == int(b.get("orbit_hit")), "")
	_check("L3 夹具有效：charged_hits=4、orbit_hit=4、脉冲 2（死亡/空池/自闸各 1 拒）",
		int(a.get("charged")) == 4 and int(a.get("orbit_hit")) == 4 and int(a.get("pulses")) == 2,
		"charged %d orbit %d pulses %d" % [int(a.get("charged")), int(a.get("orbit_hit")), int(a.get("pulses"))])


# ── L4 易伤恰一次：三条命中链 ctx 的 vuln 池各恰 1 条 ──
func _mk_vuln_stub(p_uid: int) -> SettleStub:
	var t := SettleStub.new()
	t.uid = p_uid
	t.hitbox_r = 12.0
	t.hp = 1.0e9
	t.max_hp = 1.0e9
	t.position = CENTER
	var st := ElementalState.new()
	st.vuln_timer = 10.0
	t.elemental = st
	tree.root.add_child(t)
	return t


func _vuln_count(p_kind: String) -> int:
	var pipe := RecPipe.new()
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	var t := _mk_vuln_stub(7000)
	var grid_nodes: Array[Node2D] = [t]      # 地斧走粗相查询，目标必须在格子里
	_grid.rebuild(grid_nodes)
	if p_kind == "slash":
		var w := OrbitWeapon.new()
		w.setup(_wd, null, {"pipeline": pipe, "enemy_grid": _grid})
		var slash := ArcSlash.new()
		slash.weapon = w
		GameConfig.frame_stamp += 1
		seed(SEED)
		slash._slash_hit(t, CENTER)
		if is_instance_valid(slash):
			slash.free()
		if is_instance_valid(w):
			w.free()
	elif p_kind == "charge":
		var w2 := OrbitWeapon.new()
		w2.setup(_wd, null, {"pipeline": pipe, "enemy_grid": _grid})
		var field := OrbitField.new()
		field.weapon = w2
		field.knockback = 0.0
		GameConfig.frame_stamp += 1
		seed(SEED)
		field._charge_settle(t, CENTER, Vector2.RIGHT)
		if is_instance_valid(field):
			field.free()
		if is_instance_valid(w2):
			w2.free()
	else:
		var axe := GroundAxeWeapon.new()
		axe.setup(_wd, null, {"pipeline": pipe, "enemy_grid": _grid})
		GameConfig.frame_stamp += 1
		seed(SEED)
		axe._settle_shock(CENTER, 100.0, 10.0)
		if is_instance_valid(axe):
			axe.free()
	var vuln := -1
	if pipe.seen.size() == 1:
		vuln = int((pipe.seen[0] as Dictionary)["vuln"])
	if is_instance_valid(t):
		t.free()
	_grid = null
	return vuln


func _l4_vuln_once() -> void:
	var v_slash := _vuln_count("slash")
	_check("L4 弧斩：易伤目标经 _slash_hit 后 ctx 的 vuln 池恰 1 条", v_slash == 1, "实测 %d" % v_slash)
	var v_charge := _vuln_count("charge")
	_check("L4 力场：易伤目标经 _charge_settle 后 ctx 的 vuln 池恰 1 条", v_charge == 1, "实测 %d" % v_charge)
	var v_shock := _vuln_count("shock")
	_check("L4 地斧：易伤目标经 _settle_shock 后 ctx 的 vuln 池恰 1 条", v_shock == 1, "实测 %d" % v_shock)


# ── MICRO：_hits_along_ray 每候选耗时（反射读复刻 vs 直读实现） ──
func _micro_old_ray(p_beam: LaserBeam, p_dir: Vector2, p_budget: int) -> Array[Node2D]:
	# 改前 _hits_along_ray 同构复刻（反射读 + 同插入逻辑 + 成员缓冲同款复用）
	_micro_hits.clear()
	_micro_ts.clear()
	if p_beam.enemy_grid == null or p_budget <= 0:
		return _micro_hits
	_micro_cands.clear()
	_micro_cands.append_array(p_beam.enemy_grid.query_circle(p_beam._origin, p_beam.beam_length))
	var half_w := p_beam.beam_width * 0.5
	for cand in _micro_cands:
		if bool(cand.get("dead")):
			continue
		var rel := (cand as Node2D).global_position - p_beam._origin
		var t := rel.dot(p_dir)
		if t < 0.0 or t > p_beam.beam_length:
			continue
		var perp := (rel - p_dir * t).length()
		var reach := half_w + float(cand.get("hitbox_r"))
		if perp <= reach:
			var at := _micro_ts.size()
			while at > 0 and _micro_ts[at - 1] > t:
				at -= 1
			_micro_ts.insert(at, t)
			_micro_hits.insert(at, cand)
			if _micro_hits.size() > p_budget:
				_micro_ts.remove_at(_micro_ts.size() - 1)
				_micro_hits.remove_at(_micro_hits.size() - 1)
	return _micro_hits


func _micro() -> void:
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	var beam := LaserBeam.new()
	beam.spawn({"depth": 0, "dmg_mult": 1.0, "team": 0, "tick_atk": 6.0, "tick_rate": 8.0,
		"beam_length": BEAM_LENGTH, "lifetime": 0.0, "beam_width": 14.0, "pierce": 8,
		"position": WEAPON_POS, "dir": BEAM_DIR})
	beam.set_origin(WEAPON_POS)
	beam.enemy_grid = _grid
	_nodes.clear()
	for i in range(40):
		var t := SettleStub.new()
		t.uid = 300 + i
		t.hitbox_r = 12.0
		t.position = Vector2(140.0 + 10.0 * float(i), 640.0)
		tree.root.add_child(t)
		_nodes.append(t)
	_grid.rebuild(_nodes)
	var ref_hits := _micro_old_ray(beam, BEAM_DIR, 8)
	var ref_uids: Array = []
	for h in ref_hits:
		ref_uids.append(int(h.get("uid")))
	var new_hits := beam._hits_along_ray(BEAM_DIR, 8)
	var new_uids: Array = []
	for h2 in new_hits:
		new_uids.append(int(h2.get("uid")))
	_check("MICRO 前置：反射读复刻与新实现命中集一致（对照有效）",
		ref_uids == new_uids and ref_uids.size() == 8,
		"%d vs %d" % [ref_uids.size(), new_uids.size()])
	var iters := 300
	var t0 := Time.get_ticks_usec()
	for i in range(iters):
		_micro_old_ray(beam, BEAM_DIR, 8)
	var old_us := Time.get_ticks_usec() - t0
	t0 = Time.get_ticks_usec()
	for i in range(iters):
		beam._hits_along_ray(BEAM_DIR, 8)
	var new_us := Time.get_ticks_usec() - t0
	var per_old := float(old_us) / float(iters * 40)
	var per_new := float(new_us) / float(iters * 40)
	print("MICRO hits_ray 原=%.3fµs/候选" % per_old)
	print("MICRO hits_ray 新=%.3fµs/候选" % per_new)
	print("MICRO hits_ray 门槛：每候选 ≥ 0.4µs（只报数不判红）")
	_check("MICRO 方向性：直读臂不劣于反射臂（新 ≤ 原 × 1.2，容噪声）",
		per_new <= per_old * 1.2 + 0.1, "原 %.3f / 新 %.3f" % [per_old, per_new])
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()
	if is_instance_valid(beam):
		beam.free()
	_grid = null


# ── L5 烤图观测口：默认关；两臂同一未缓存烘焙产物逐位相同 ──
func _l5_texbake() -> void:
	_check("L5 默认关：texbake_trace == false（headless 无 R301_TEXBAKE）",
		not TextureFactory.texbake_trace, str(TextureFactory.texbake_trace))
	var col := Color(0.13, 0.57, 0.29, 1.0)
	var key := "bead_%s_18_%s" % [col.to_html(), str(true)]
	_check("L5 前置：观测键未缓存", not TextureFactory._cache.has(key), key)
	var saved := TextureFactory.texbake_trace
	TextureFactory.texbake_trace = false
	var tex_a := TextureFactory.bead(col, 18, true)
	var img_a := tex_a.get_image()
	TextureFactory._cache.erase(key)
	TextureFactory.texbake_trace = true
	var tex_b := TextureFactory.bead(col, 18, true)
	TextureFactory.texbake_trace = saved
	var img_b := tex_b.get_image()
	var ok := img_a != null and img_b != null and img_a.get_data() == img_b.get_data()
	_check("L5 两臂产物 Image.get_data() 逐位相同", ok,
		"%s vs %s" % [str(img_a == null), str(img_b == null)])
	_check("L5 同键在 _cache（烘焙进缓存行为不变）", TextureFactory._cache.has(key), key)
