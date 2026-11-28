# tests/qa_r301_m1_landing_cases.gd —— R301 M1 调用点接入用例体（入口运行时加载）。
# 夹具：真 DamagePipeline（两臂各自新建、同种子）+ 真 SpaceGrid + Enemy 桩
#（qa_r301_arcshare 先例）；开态臂 settle_budget_override=8 + time_gate_override=0
#（headless 确定性），关态臂 -2。开态臂直调 flush_queue() 当冲刷位。
# 覆盖：arch_m1 §12.2 A 组源级守卫 + B 组落地完成 + D 组票据 + 两个成对测量开关
# + §12.4 第 4 条（弧斩易伤池恰 1 条）+ 各调用点开/关两臂伤害轨迹逐位对照。
extends RefCounted

const SettleLanding := preload("res://scripts/core/damage/settle_landing.gd")
const HitBurst := preload("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const PLAYER_SRC := "res://scripts/entities/player/player.gd"
const CENTER := Vector2(360.0, 640.0)
const SEED := 20261128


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


# 附着间谍（r223_settlebudget ElementalSpy 扩展：记录四元参数与 overrides）。
class ElementalSpy extends ElementalSystem:
	var calls: Array = []

	func apply_attach(_t: Node2D, p_e: int, p_v: float, p_info: Dictionary = {}) -> void:
		calls.append([p_e, p_v, float(p_info.get("snapshot", 0.0)),
			float(p_info.get("hit_damage", p_info.get("snapshot", 0.0))),
			p_info.get("overrides", {})])


# 结算记录桩（L4 观察 ctx 的 vuln 池条数；非 DamagePipeline——调用方走落血双轨）。
class RecPipe extends RefCounted:
	var seen: Array = []

	func resolve(p_ctx: DamageContext) -> DamageResult:
		var vulns := 0
		for pool in p_ctx.mult_pools:
			if pool.get("pool_id") == &"vuln":
				vulns += 1
		seen.append(vulns)
		var r := DamageResult.new()
		r.final_value = 1.0
		return r


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _pipe: DamagePipeline = null
var _grid: SpaceGrid = null
var _targets: Array[StubTarget] = []
var _nodes: Array[Node2D] = []
var _ledger: Array = []                      # EventBus.damage_resolved 序
var _spies: Array = []                         # ElementalSpy（ElementalSystem 是 Node，收尾释放）


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _stat(p_key: String) -> int:
	return int(_pipe._stats.get(p_key, 0))


func _cnt(p_key: String) -> int:
	return int(DebugStats.get_counter(StringName(p_key)))


func _teardown_world() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	_nodes.clear()
	_grid = null                                # SpaceGrid 是 RefCounted——不能 free
	_pipe = null


func _new_pipe() -> DamagePipeline:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	return _pipe


func _new_grid(p_n: int, p_pos: Callable, p_trace: Array = []) -> void:
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	_targets.clear()
	_nodes.clear()
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = 5000 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = p_pos.call(i)
		t.trace = p_trace
		tree.root.add_child(t)
		_targets.append(t)
		_nodes.append(t)
	_grid.rebuild(_nodes)


func _mk_weapon(p_atk: float, p_pipe: DamagePipeline, p_grid: SpaceGrid) -> WeaponBase:
	var d := WeaponData.new()
	d.id = &"W_M1_FIXTURE"
	d.display_name = "M1 夹具"
	d.form = GameConst.WeaponForm.MELEE
	d.crit_rate = 0.0
	d.crit_dmg = 2.0
	d.hitbox_r = 6.0
	for i in range(5):
		var ls := WeaponLevelStats.new()
		ls.base_atk = p_atk
		ls.rof = 8.0
		ls.cd = 0.5
		ls.pierce = 1
		ls.pellets = 1
		d.upgrade_table.append(ls)
	var w := WeaponBase.new()
	w.setup(d, null, {"pipeline": p_pipe, "enemy_grid": p_grid})
	return w


func _mk_kill_blast_stack() -> TraitStack:
	var td := TraitData.new()
	td.id = &"MEC_KILL_BLAST"
	td.display_name = "死亡新星（夹具）"
	td.effect_id = &"EF_MECH"
	td.value = 0.3
	td.params = {"atk_ratio": 0.3, "radius": 70.0}
	td.event_hooks = [GameConst.TraitEvent.ON_EXPIRE]
	var tb := TraitBase.new()
	tb.setup(td)
	var ts := TraitStack.new()
	ts.traits.append(tb)
	return ts


func _mk_ctx(p_src: int, p_target: Node2D, p_base: float, p_backlink: WeakRef = null) -> DamageContext:
	var ctx := DamageContext.make()
	ctx.source_uid = p_src
	ctx.target = p_target
	ctx.target_uid = int(p_target.get("uid"))
	ctx.frame_stamp = GameConfig.frame_stamp
	ctx.base_atk = p_base
	ctx.crit_chance = 0.0
	ctx.crit_mult = 2.0
	ctx.element = GameConst.Element.KIN
	ctx.pos = (p_target as Node2D).global_position
	ctx.kill_backlink = p_backlink
	return ctx


func _mk_proj(p_pipe: DamagePipeline, p_weapon: WeaponBase = null,
		p_spy: ElementalSpy = null) -> ProjectileBase:
	var proj := ProjectileBase.new()
	proj.uid = GameConst.next_uid()
	proj.damage_pipeline = p_pipe
	proj.enemy_grid = _grid
	proj.weapon_ref = p_weapon
	proj.pierce_left = 99
	proj.position = CENTER
	if p_spy != null:
		proj.elemental = p_spy
	return proj


func _open() -> void:
	DamagePipeline.settle_budget_override = 8
	DamagePipeline.time_gate_override = 0


func _closed() -> void:
	DamagePipeline.settle_budget_override = -2
	DamagePipeline.time_gate_override = -1


func _bump() -> void:
	GameConfig.frame_stamp += 1
	_pipe.begin_frame(GameConfig.frame_stamp, true)


func _restore_switches() -> void:
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.time_gate_override = int(_saved.time_gate)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	ProjectileBase.kill_blast_direct = 1
	OrbitField.charge_settle_direct = 1
	HitBurst.burst_dedupe_override = int(_saved.dedupe)
	HitBurst.burst_max_targets_override = int(_saved.burst_cap)
	GameConfig.frame_stamp = int(_saved.frame)


func _trace_sum(p_from: int) -> float:
	var s := 0.0
	for i in range(p_from, _ledger.size()):
		s += float(_ledger[i][2])
	return s


func _drain(p_pipe: DamagePipeline) -> void:
	# 结算事件是批化的（DAMAGE_RESOLVED_BATCHED）：damage_resolved 在派发口才发出，
	# 读 _ledger 之前必须先派发（每步有派发帽，循环到队空）
	for _i in 16:
		if p_pipe._resolved_queue.is_empty():
			break
		p_pipe.dispatch_resolved_frame()


func _trace_slice(p_from: int) -> Array:
	var out: Array = []
	for i in range(p_from, _ledger.size()):
		out.append(_ledger[i])
	return out


func _trace_eq(p_a: Array, p_b: Array) -> bool:
	return _trace_diff(p_a, p_b) == ""


func _trace_diff(p_a: Array, p_b: Array) -> String:
	if p_a.size() != p_b.size():
		return " 条数不同"
	for i in range(p_a.size()):
		if p_a[i] != p_b[i]:
			return " 首异[%d] 关%s 开%s" % [i, str(p_a[i]), str(p_b[i])]
	return ""


# 两臂同起点：帧号与实例 uid 计数是轨迹的组成部分（source_uid / frame_stamp），
# 关态臂跑完必须复位再跑开态臂，否则逐位对照比的是全局计数差
func _snap_globals() -> Dictionary:
	return {"uid": GameConst._uid_counter, "frame": GameConfig.frame_stamp}


func _load_globals(p_s: Dictionary) -> void:
	GameConst._uid_counter = int(p_s.uid)
	GameConfig.frame_stamp = int(p_s.frame)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"budget": DamagePipeline.settle_budget_override,
		"time_gate": DamagePipeline.time_gate_override,
		"cap": DamagePipeline.landing_cap_override,
		"dedupe": HitBurst.burst_dedupe_override,
		"burst_cap": HitBurst.burst_max_targets_override,
		"frame": GameConfig.frame_stamp}
	PerfGovernor.set_process(false)
	DamagePipeline.settle_budget_override = -2
	EventBus.damage_resolved.connect(_on_damage)
	print("── G 结算入口全表源级守卫 ──")
	_g_entry_guards()
	print("── V 弧斩易伤池恰 1 条（§12.4 第 4 条） ──")
	_v_vuln_once()
	print("── B1 弹侧载荷附着（两臂 apply_attach 序列逐项相等） ──")
	_b1_proj_payload()
	print("── B2 弹侧请求数组与单槽（含 overrides） ──")
	_b2_requests()
	print("── B3/B4/B5 落地完成四口径（SNAP_FINAL / overrides / SNAP_FIXED） ──")
	_b345_landing_modes()
	print("── B6 折返合并（同键两命中落同一占位） ──")
	_b6_foldback_merge()
	print("── B7 条目不持池化节点 ──")
	_b7_entry_holds_no_node()
	print("── B8 落地丢弃不附着 ──")
	_b8_drop_no_attach()
	print("── B9 死亡新星白名单（载体弹直结 + kill_blast_direct 开关） ──")
	_b9_kill_blast()
	print("── B10 W8 白名单（_charge_settle 直结 + charge_settle_direct 开关） ──")
	_b10_charge_settle()
	print("── D1~D4 迸裂票据 ──")
	_d_burst_tickets()
	print("── A7 直结计数（direct_settles 恒等式） ──")
	_a7_direct_counts()
	print("── E 各调用点开/关两臂伤害轨迹逐位对照 ──")
	_e_callsite_equiv()
	EventBus.damage_resolved.disconnect(_on_damage)
	for sp in _spies:
		if is_instance_valid(sp):
			sp.free()
	_spies.clear()
	_restore_switches()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func _on_damage(p_result: DamageResult) -> void:
	_ledger.append([int(p_result.source_uid), int(p_result.target_uid),
		p_result.final_value, p_result.is_crit, int(p_result.frame_stamp)])


# ══ G 源级守卫 ═══════════════════════════════════════════════════════════

func _scan_scripts(p_dir: String, p_out: Array) -> void:
	var d := DirAccess.open(p_dir)
	if d == null:
		return
	d.list_dir_begin()
	var f := d.get_next()
	while f != "":
		if d.current_is_dir():
			if not f.begins_with("."):
				_scan_scripts(p_dir + "/" + f, p_out)
		elif f.ends_with(".gd"):
			p_out.append(p_dir + "/" + f)
		f = d.get_next()
	d.list_dir_end()


func _code_of(p_line: String) -> String:
	var ci := p_line.find("#")
	if ci < 0:
		return p_line
	return p_line.substr(0, ci)


func _func_of(p_line: String, p_cur: String) -> String:
	if p_line.begins_with("func ") or p_line.begins_with("static func "):
		var body := p_line.trim_prefix("static func ").trim_prefix("func ")
		var lp := body.find("(")
		return body.substr(0, lp) if lp > 0 else p_cur
	return p_cur


# 扫描 scripts 全部 .gd：返回 {函数键: 行号数组}，键 = 相对路径::函数名
func _collect(p_needle: String) -> Dictionary:
	var files: Array = []
	_scan_scripts("res://scripts", files)
	var out := {}
	for path in files:
		var text := FileAccess.get_file_as_string(path)
		var lines := text.split("\n")
		var cur := ""
		for i in range(lines.size()):
			var raw: String = lines[i]
			cur = _func_of(_code_of(raw), cur)
			var code := _code_of(raw)
			if code.find(p_needle) < 0:
				continue
			if code.strip_edges().begins_with("func ") \
					or code.strip_edges().begins_with("static func "):
				continue                          # 定义行不计
			var rel: String = path.replace("res://scripts/", "")
			var key := "%s::%s" % [rel, cur]
			if not out.has(key):
				out[key] = []
			out[key].append(i)
	return out


func _g_entry_guards() -> void:
	# resolve_direct 集合恰 4 处（§4 白名单直结行）
	var directs := _collect("resolve_direct(")
	var want_direct := {
		"combat/projectile/projectile_base.gd::_submit_hit": true,
		"combat/weapon/melee/orbit_field.gd::_charge_settle": true,
		"entities/player/player.gd::_skill_poison_nova": true,
		"entities/player/player.gd::_resolve_corpse_blasts": true,
	}
	var got_direct := {}
	for k in directs:
		got_direct[k] = true
	_check("G1 resolve_direct 集合 == 白名单 4 处（projectile::_submit_hit / orbit_field::_charge_settle / player::_skill_poison_nova / player::_resolve_corpse_blasts）",
		got_direct.size() == 4 and got_direct == want_direct, str(got_direct.keys()))
	# set_landing 集合恰 4 处 + 每处向上 10 行内含 deferred_merge 判断
	var lands := _collect("set_landing(")
	var want_land := {
		"combat/projectile/projectile_base.gd::_register_landing": true,
		"combat/weapon/melee/arc_slash.gd::_slash_hit": true,
		"combat/weapon/melee/ground_axe_weapon.gd::_settle_shock": true,
		"combat/weapon/laser_beam.gd::_settle_one_tick": true,
	}
	var got_land := {}
	for k in lands:
		got_land[k] = true
	_check("G2a set_landing 集合 == 落地完成 4 处（projectile::_register_landing / arc_slash::_slash_hit / ground_axe::_settle_shock / laser_beam::_settle_one_tick）",
		got_land.size() == 4 and got_land == want_land, str(got_land.keys()))
	var files: Array = []
	_scan_scripts("res://scripts", files)
	var near_ok := true
	var near_detail := ""
	for k in lands:
		var path := "res://scripts/" + (k.split("::")[0] as String)
		var idxs: Array = lands[k]
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for idx_v in idxs:
			var idx := int(idx_v)
			var ok := false
			for j in range(maxi(0, idx - 10), idx):
				var code_j := _code_of(lines[j])
				if code_j.find("deferred_merge") >= 0 or code_j.find("result_deferred") >= 0:
					ok = true
					break
			if not ok:
				near_ok = false
				near_detail = k
	_check("G2b 每处 set_landing 向上 10 行内含 deferred_merge 判断", near_ok, near_detail)
	# 迸裂票据唯一外部调用点（M2-A2 拆件后 hb.handle 直调 _enqueue_burst_ticket——
	# 带接收者点号，pipeline 内部 enqueue_burst→_enqueue_burst_ticket 转发行不计）
	var bursts := _collect("._enqueue_burst_ticket(")
	_check("G3 enqueue_burst 在 scripts 恰 1 处（trait_effect_hit_burst.gd::handle）",
		bursts.size() == 1 and bursts.has("combat/trait/builtin/trait_effect_hit_burst.gd::handle"),
		str(bursts.keys()))
	# killed_target 读取点仍只有 trait_effect_mech.gd 一处（死亡新星消费面单源）
	var readers := {}
	for path in files:
		var lines := FileAccess.get_file_as_string(path).split("\n")
		for i in range(lines.size()):
			var code := _code_of(lines[i])
			if code.find("killed_target") < 0:
				continue
			if code.contains("var killed_target"):
				continue                       # 声明行
			if code.contains("&\"killed_target\""):
				continue                       # set() 写口
			var at := code.find("killed_target")
			var after := code.substr(at + 13)
			var eq := RegEx.new()
			eq.compile("^\\s*=[^=]")
			if eq.search(after) != null:
				continue                       # 赋值写口（含复位）
			var rel: String = path.replace("res://scripts/", "")
			readers[rel] = true
	_check("G4 killed_target 读取点仍只有 trait_effect_mech.gd 一处",
		readers.size() == 1 and readers.has("combat/trait/builtin/trait_effect_mech.gd"),
		str(readers.keys()))
	# 两个新文件不写 class_name
	var no_class := true
	var miss := ""
	for p in ["res://scripts/core/damage/settle_landing.gd",
			"res://scripts/core/damage/damage_queue_entry.gd"]:
		if not FileAccess.file_exists(p):
			no_class = false
			miss = p
			break
		var head := FileAccess.get_file_as_string(p).split("\n")
		for i in range(mini(head.size(), 40)):
			if _code_of(head[i]).find("class_name") >= 0:
				no_class = false
				miss = p + ":" + str(i + 1)
	_check("G5 settle_landing.gd / damage_queue_entry.gd 在场且不写 class_name", no_class, miss)
	# 每个结算入口函数的关态分支仍保留原 call(&"resolve" 行（范式守卫）
	var call_sites := _collect("call(&\"resolve\"")
	var want_calls := {
		"combat/projectile/projectile_base.gd::_submit_hit": true,
		"combat/weapon/melee/arc_slash.gd::_slash_hit": true,
		"combat/weapon/melee/ground_axe_weapon.gd::_settle_shock": true,
		"combat/weapon/laser_beam.gd::_settle_one_tick": true,
		"combat/weapon/weapon_base.gd::settle_aoe": true,
		"combat/weapon/melee/orbit_field.gd::_charge_settle": true,
		"combat/weapon/melee/orbit_field.gd::_detonate_settle": true,
		"combat/weapon/ballistic_weapon.gd::_apply_bank_shot": true,
		"combat/projectile/homing_projectile.gd::_blast_secondaries": true,
		"combat/projectile/homing_projectile.gd::_aftershock_aoe": true,
		"entities/player/player.gd::_sub_field_pulse": true,
		"entities/player/player.gd::_skill_poison_nova": true,
		"entities/player/player.gd::_resolve_corpse_blasts": true,
		"entities/player/player.gd::_shadow_sweep_damage": true,
		"entities/player/player.gd::_shadow_echo_blast": true,
		"entities/player/player.gd::_vortex_blast": true,
		"entities/player/player.gd::_poison_catalysis_burst": true,
		"entities/player/player.gd::_poison_cloud_pulse": true,
		"combat/trait/builtin/trait_effect_hit_burst.gd::handle": true,
		"combat/trait/builtin/trait_effect_crit_shard.gd::handle": true,
		"combat/elemental/elemental_system.gd::_dot_tick": true,
		"combat/elemental/elemental_system.gd::_settle_chain_jump": true,
	}
	var got_calls := {}
	for k in call_sites:
		got_calls[k] = true
	var extra := []
	for k in got_calls:
		if not want_calls.has(k):
			extra.append(k)
	var missing := []
	for k in want_calls:
		if not got_calls.has(k):
			missing.append(k)
	_check("G6 关态分支原 call(&\"resolve\" 行逐点保留（22 个函数恰在位）",
		extra.is_empty() and missing.is_empty(),
		"缺 %s 多 %s" % [str(missing), str(extra)])


# ══ V 弧斩易伤池恰 1 条（§12.4 第 4 条） ═════════════════════════════════

func _v_vuln_once() -> void:
	var rec := RecPipe.new()
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0)
	var t := StubTarget.new()
	t.uid = 7000
	t.hitbox_r = 12.0
	t.hp = 1.0e9
	t.max_hp = 1.0e9
	t.position = CENTER
	tree.root.add_child(t)
	var nodes: Array[Node2D] = [t]
	grid.rebuild(nodes)
	var w := OrbitWeapon.new()
	w.setup(load(W9_PATH), null, {"pipeline": rec, "enemy_grid": grid})
	var st := ElementalState.new()
	st.vuln_timer = 10.0
	t.elemental = st
	var slash := ArcSlash.new()
	slash.weapon = w
	GameConfig.frame_stamp += 1
	seed(SEED)
	slash._slash_hit(t, CENTER)
	var vuln := -1
	if rec.seen.size() == 1:
		vuln = int(rec.seen[0])
	_check("V 弧斩：易伤目标经 _slash_hit 后 ctx 的 vuln 池恰 1 条", vuln == 1, "实测 %d" % vuln)
	if is_instance_valid(slash):
		slash.free()
	if is_instance_valid(w):
		w.free()
	t.elemental = null
	if is_instance_valid(t):
		t.free()


# ══ B1 弹侧载荷附着 ══════════════════════════════════════════════════════

func _b1_arm(p_open: bool) -> Array:
	var spy := ElementalSpy.new()
	_spies.append(spy)
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var w := _mk_weapon(100.0, pipe, _grid)
	var proj := _mk_proj(pipe, w, spy)
	proj.element = GameConst.Element.FIR
	proj.attach_value = 5.0
	if p_open:
		_open()
	else:
		_closed()
	_bump()
	var l0 := _ledger.size()
	proj._submit_hit(_targets[0])
	if p_open:
		pipe.flush_queue()
	_drain(pipe)
	var calls: Array = spy.calls.duplicate()
	var dmg := _trace_sum(l0)
	_closed()
	_teardown_world()
	if is_instance_valid(proj):
		proj.free()
	if is_instance_valid(w):
		w.free()
	return [calls, dmg]


func _b1_proj_payload() -> void:
	var a := _b1_arm(false)
	var b := _b1_arm(true)
	_check("B1 关态臂 apply_attach 恰 1 次（载荷 FIR 5.0）",
		(a[0] as Array).size() == 1 and (a[0] as Array)[0][0] == GameConst.Element.FIR
			and absf(float((a[0] as Array)[0][1]) - 5.0) < 1e-6, str(a[0]))
	_check("B1 两臂 apply_attach 序列逐项相等（element/value/snapshot/hit_damage/overrides）",
		_trace_eq(a[0], b[0]), "关 %s / 开 %s" % [str(a[0]), str(b[0])])
	_check("B1 两臂直击伤害逐位相同", absf(float(a[1]) - float(b[1])) < 1e-9,
		"%.6f vs %.6f" % [float(a[1]), float(b[1])])


# ══ B2 请求数组与单槽 ════════════════════════════════════════════════════

func _b2_arm(p_open: bool, p_array: bool) -> Array:
	var spy := ElementalSpy.new()
	_spies.append(spy)
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var proj := _mk_proj(pipe, null, spy)
	proj.element = GameConst.Element.KIN
	proj.attach_value = 0.0
	var t0 := _targets[0]
	var ctx := _mk_ctx(int(proj.uid), t0, 20.0)
	if p_open:
		_open()
	else:
		_closed()
	_bump()
	var r: DamageResult = pipe.resolve(ctx, DamagePipeline.SOURCE_OTHER, false)
	var tctx := TraitContext.new()
	var req_a := {"element": GameConst.Element.FIR, "value": 1.5, "overrides": {"gauge_mult": 2.0}}
	var req_b := {"element": GameConst.Element.LTG, "value": 0.5, "overrides": {}}
	if p_array:
		var arr: Array[Dictionary] = [req_a, req_b]
		tctx.attach_requests = arr
	else:
		tctx.attach_request = req_a
	proj._apply_elemental(t0, r, tctx)
	if p_open:
		pipe.flush_queue()
	var calls: Array = spy.calls.duplicate()
	_closed()
	_teardown_world()
	if is_instance_valid(proj):
		proj.free()
	return calls


func _b2_requests() -> void:
	var a1 := _b2_arm(false, true)
	var b1 := _b2_arm(true, true)
	_check("B2a 请求数组：关态臂恰 2 次附着", (a1 as Array).size() == 2, str(a1))
	_check("B2a 请求数组：两臂序列逐项相等（含 overrides 透传）", _trace_eq(a1, b1),
		"关 %s / 开 %s" % [str(a1), str(b1)])
	var a2 := _b2_arm(false, false)
	var b2 := _b2_arm(true, false)
	_check("B2b 单槽：关态臂恰 1 次附着", (a2 as Array).size() == 1, str(a2))
	_check("B2b 单槽：两臂序列逐项相等", _trace_eq(a2, b2),
		"关 %s / 开 %s" % [str(a2), str(b2)])


# ══ B3/B4/B5 落地完成口径单元 ════════════════════════════════════════════

func _b345_landing_modes() -> void:
	var spy := ElementalSpy.new()
	_spies.append(spy)
	var target := Node2D.new()
	var r := DamageResult.new()
	r.final_value = 42.0
	r.panel_snapshot = 10.0
	# 弧斩/落地震荡口径：SNAP_FINAL + HD_FINAL
	var l1 := SettleLanding.new()
	l1.elemental = spy
	l1.add(GameConst.Element.FIR, 2.5, 0.0, 0.0, {}, SettleLanding.SNAP_FINAL, SettleLanding.HD_FINAL)
	l1.run(target, r)
	_check("B3 弧斩口径：snapshot 与 hit_damage 都取 result.final_value、overrides 空",
		(spy.calls as Array).size() == 1 and float(spy.calls[0][2]) == 42.0
			and float(spy.calls[0][3]) == 42.0
			and (spy.calls[0][4] as Dictionary).is_empty(), str(spy.calls))
	# 落地震荡口径：overrides 透传
	var l2 := SettleLanding.new()
	l2.elemental = spy
	l2.add(GameConst.Element.FIR, 2.5, 0.0, 0.0, {"gauge_mult": 3.0},
		SettleLanding.SNAP_FINAL, SettleLanding.HD_FINAL)
	l2.run(target, r)
	_check("B4 落地震荡口径：overrides 透传到 apply_attach",
		(spy.calls as Array).size() == 2
			and int((spy.calls[1][4] as Dictionary).get("gauge_mult", 0)) == 3, str(spy.calls[1]))
	# 激光口径：SNAP_FIXED（登记值）+ HD_FINAL（落地真结果终值）
	var l3 := SettleLanding.new()
	l3.elemental = spy
	l3.add(GameConst.Element.FIR, 2.5, 7.0, 0.0, {}, SettleLanding.SNAP_FIXED, SettleLanding.HD_FINAL)
	l3.run(target, r)
	_check("B5 激光口径：snapshot 取登记值 7.0、hit_damage 取 final_value 42.0",
		(spy.calls as Array).size() == 3 and float(spy.calls[2][2]) == 7.0
			and float(spy.calls[2][3]) == 42.0, str(spy.calls[2]))
	target.free()


# ══ B6 折返合并 ══════════════════════════════════════════════════════════

func _b6_arm(p_open: bool) -> Array:
	var spy := ElementalSpy.new()
	_spies.append(spy)
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var proj := _mk_proj(pipe, null, spy)
	proj.element = GameConst.Element.KIN
	proj.attach_value = 0.0
	var t0 := _targets[0]
	if p_open:
		_open()
	else:
		_closed()
	_bump()
	var l0 := _ledger.size()
	var ctx1 := _mk_ctx(int(proj.uid), t0, 10.0)
	var ph1: DamageResult = pipe.resolve(ctx1, DamagePipeline.SOURCE_OTHER, false)
	var tctx1 := TraitContext.new()
	tctx1.attach_request = {"element": GameConst.Element.FIR, "value": 1.0, "overrides": {}}
	proj._apply_elemental(t0, ph1, tctx1)
	var ctx2 := _mk_ctx(int(proj.uid), t0, 10.0)
	var ph2: DamageResult = pipe.resolve(ctx2, DamagePipeline.SOURCE_OTHER, false)
	var tctx2 := TraitContext.new()
	tctx2.attach_request = {"element": GameConst.Element.FIR, "value": 2.0, "overrides": {}}
	proj._apply_elemental(t0, ph2, tctx2)
	if p_open:
		pipe.flush_queue()
	_drain(pipe)
	var out: Array = [ph1 == ph2, spy.calls.duplicate(), _ledger.size() - l0]
	_closed()
	_teardown_world()
	if is_instance_valid(proj):
		proj.free()
	return out


func _b6_foldback_merge() -> void:
	var a := _b6_arm(false)
	var b := _b6_arm(true)
	_check("B6 同键第二命中折返同一占位对象（开态 ph2 == ph1）", bool(b[0]), "")
	_check("B6 折返合并：落地后间谍恰 2 次、登记序执行（1.0 先 2.0 后）",
		(b[1] as Array).size() == 2 and absf(float(b[1][0][1]) - 1.0) < 1e-6
			and absf(float(b[1][1][1]) - 2.0) < 1e-6, str(b[1]))
	_check("B6 两臂间谍序列逐项相等", _trace_eq(a[1], b[1]),
		"关 %s / 开 %s" % [str(a[1]), str(b[1])])
	_check("B6 幂等：两臂都恰 1 条真结算（折返不重复落血）",
		int(a[2]) == 1 and int(b[2]) == 1, "关 %d / 开 %d" % [int(a[2]), int(b[2])])


# ══ B7 条目不持池化节点 ══════════════════════════════════════════════════

func _b7_entry_holds_no_node() -> void:
	var spy := ElementalSpy.new()
	_spies.append(spy)
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var proj := _mk_proj(pipe, null, spy)
	proj.element = GameConst.Element.FIR
	proj.attach_value = 5.0
	var t0 := _targets[0]
	t0.hp = 20.0
	t0.max_hp = 20.0
	var ctx := _mk_ctx(int(proj.uid), t0, 100.0, weakref(proj))
	_open()
	_bump()
	var l0 := _ledger.size()
	var ph: DamageResult = pipe.resolve(ctx, DamagePipeline.SOURCE_OTHER, false)
	proj._apply_elemental(t0, ph, TraitContext.new())
	proj.free()                                   # 入队后弹体即刻释放（池复用/回收同形）
	pipe.flush_queue()
	_drain(pipe)
	_check("B7 弹体释放后冲刷无碍：目标被落地击杀、附着照常落到目标",
		_targets[0].dead and (spy.calls as Array).size() == 1,
		"dead=%s attach=%d" % [str(_targets[0].dead), (spy.calls as Array).size()])
	_check("B7 落地恰 1 条真结算（击杀证据不回填已释放弹、无崩溃）",
		_ledger.size() - l0 == 1, "ledgerΔ=%d" % (_ledger.size() - l0))
	_closed()
	_teardown_world()


# ══ B8 落地丢弃不附着 ════════════════════════════════════════════════════

func _b8_drop_no_attach() -> void:
	var spy := ElementalSpy.new()
	_spies.append(spy)
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var proj := _mk_proj(pipe, null, spy)
	proj.element = GameConst.Element.KIN
	var t0 := _targets[0]
	t0.hp = 10.0
	t0.max_hp = 10.0
	_open()
	var dead0 := _stat("settle_flush_dead")
	_bump()
	var l0 := _ledger.size()
	var ctx_a := _mk_ctx(910001, t0, 100.0)       # 击杀条（无附着）
	pipe.resolve(ctx_a, DamagePipeline.SOURCE_OTHER, false)
	var ctx_b := _mk_ctx(910002, t0, 5.0)         # 后条（带附着）——落地时目标已死 → 丢弃
	var ph_b: DamageResult = pipe.resolve(ctx_b, DamagePipeline.SOURCE_OTHER, false)
	var tctx := TraitContext.new()
	tctx.attach_request = {"element": GameConst.Element.FIR, "value": 3.0, "overrides": {}}
	proj._apply_elemental(t0, ph_b, tctx)
	pipe.flush_queue()
	_drain(pipe)
	var dead1 := _stat("settle_flush_dead")
	_check("B8 目标先被前条击杀、后条丢弃：间谍零调用（不附着）",
		t0.dead and (spy.calls as Array).size() == 0,
		"dead=%s attach=%d" % [str(t0.dead), (spy.calls as Array).size()])
	_check("B8 丢弃计 settle_flush_dead +1、真结算恰 1 条",
		dead1 - dead0 == 1 and _ledger.size() - l0 == 1,
		"deadΔ=%d ledgerΔ=%d" % [dead1 - dead0, _ledger.size() - l0])
	_closed()
	_teardown_world()
	if is_instance_valid(proj):
		proj.free()


# ══ B9 死亡新星白名单 ════════════════════════════════════════════════════

func _b9_arm(p_open: bool, p_direct: int) -> Dictionary:
	var pipe := _new_pipe()
	var trace: Array = []
	_new_grid(2, func(i: int) -> Vector2: return CENTER if i == 0 else CENTER + Vector2(40.0, 0.0), trace)
	var w := _mk_weapon(100.0, pipe, _grid)
	var proj := ProjectileBase.new()
	proj.damage_pipeline = pipe
	proj.enemy_grid = _grid
	proj.spawn({
		"velocity": Vector2(60.0, 0.0), "lifetime": 10.0, "pierce": 2, "team": 0,
		"panel_snapshot": {"base_atk": 100.0, "flat_bonus": 0.0,
			"crit_rate": 0.0, "crit_mult": 2.0, "add_entries": []},
		"position": CENTER, "trait_stack": _mk_kill_blast_stack(), "weapon_ref": w,
	})
	_targets[0].hp = 30.0                         # 直击必杀
	_targets[0].max_hp = 30.0
	if p_open:
		_open()
		ProjectileBase.kill_blast_direct = p_direct
	else:
		_closed()
	_bump()
	var l0 := _ledger.size()
	var ds0 := _stat("direct_settles")
	var pdh0 := _cnt("proj_direct_hit")
	var kbt0 := _cnt("kill_blast_triggered")
	proj._submit_hit(_targets[0])
	var out := {
		"killed": bool(proj.killed_target),
		"depth": pipe.queue_depth(),
		"direct": _stat("direct_settles") - ds0,
		"pdh": _cnt("proj_direct_hit") - pdh0,
	}
	proj._recycle(GameConst.RecycleReason.PIERCE_DEPLETED)   # ON_EXPIRE → 死亡新星判定
	out["kbt"] = _cnt("kill_blast_triggered") - kbt0
	if p_open:
		pipe.flush_queue()
	_drain(pipe)
	var t2_dmg := 0.0
	for e in (_targets[1].trace as Array):
		if int(e[0]) == int(_targets[1].uid):
			t2_dmg += float(e[1])
	out["t2_dmg"] = t2_dmg
	out["t1_dead"] = bool(_targets[0].dead)
	out["ledger_n"] = _ledger.size() - l0
	ProjectileBase.kill_blast_direct = 1
	_closed()
	_teardown_world()
	if is_instance_valid(proj):
		proj.free()
	if is_instance_valid(w):
		w.free()
	return out


func _b9_kill_blast() -> void:
	ProjectileBase.kill_blast_direct = 1
	var a := _b9_arm(false, 1)
	var b := _b9_arm(true, 1)
	_check("B9 载体弹直结：_submit_hit 后 killed_target 立即为真、队列深度不变、direct_settles/proj_direct_hit 各 +1",
		bool(b.killed) and int(b.depth) == 0 and int(b.direct) == 1 and int(b.pdh) == 1,
		"killed=%s depth=%d direct=%d pdh=%d" % [str(b.killed), int(b.depth), int(b.direct), int(b.pdh)])
	_check("B9 kill_blast_triggered 增量与关帽臂相同（=1）、新星 AOE 伤害两臂逐位相同",
		int(a.kbt) == 1 and int(b.kbt) == 1 and absf(float(a.t2_dmg) - float(b.t2_dmg)) < 1e-9
			and bool(a.t1_dead) and bool(b.t1_dead),
		"关 kbt=%d t2=%.4f / 开 kbt=%d t2=%.4f" % [int(a.kbt), float(a.t2_dmg), int(b.kbt), float(b.t2_dmg)])
	var c := _b9_arm(true, 0)
	_check("B9 kill_blast_direct=0 臂：载体弹入队（队列深度 1）、killed_target 为假、新星不触发、直结不增",
		int(c.depth) == 1 and not bool(c.killed) and int(c.kbt) == 0 and int(c.direct) == 0,
		"depth=%d killed=%s kbt=%d direct=%d" % [int(c.depth), str(c.killed), int(c.kbt), int(c.direct)])
	_check("B9 kill_blast_direct=0 臂：冲刷后直击照常落地击杀",
		bool(c.t1_dead) and int(c.ledger_n) >= 1,
		"dead=%s ledgerΔ=%d" % [str(c.t1_dead), int(c.ledger_n)])


# ══ B10 W8 白名单 ════════════════════════════════════════════════════════

func _b10_arm(p_open: bool, p_direct: int) -> Dictionary:
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var w := _mk_weapon(100.0, pipe, _grid)       # 面板 100 → 接触伤 100 必杀 hp30 桩
	var field := OrbitField.new()
	field.weapon = w
	field.knockback = 0.0
	_targets[0].hp = 30.0
	_targets[0].max_hp = 30.0
	if p_open:
		_open()
		OrbitField.charge_settle_direct = p_direct
	else:
		_closed()
	_bump()
	var ds0 := _stat("direct_settles")
	var w8_0 := _cnt("w8_detonations")
	var hit0 := _cnt("orbit_hit")
	OrbitField.set_charge(_targets[0], int(round(field.charge_max)))   # 满档（_gain_charge 只 +1）
	field._charge_settle(_targets[0], CENTER, Vector2.RIGHT)
	var depth_settle := pipe.queue_depth()          # 引爆检定前的队列深度（直结=0 / 入队=1）
	var detonated := field._maybe_detonate(_targets[0])
	var out := {
		"dead": bool(_targets[0].dead),
		"detonated": detonated,
		"w8": _cnt("w8_detonations") - w8_0,
		"orbit_hit": _cnt("orbit_hit") - hit0,
		"direct": _stat("direct_settles") - ds0,
		"depth": depth_settle,
	}
	if p_open:
		pipe.flush_queue()
	OrbitField.charge_settle_direct = 1
	_closed()
	_teardown_world()
	if is_instance_valid(field):
		field.free()
	if is_instance_valid(w):
		w.free()
	return out


func _b10_charge_settle() -> void:
	var a := _b10_arm(false, 1)
	var b := _b10_arm(true, 1)
	_check("B10 W8 直结：接触伤当步杀死满蓄能目标 → 引爆检定为假、w8_detonations 两臂同为 0、orbit_hit +1",
		bool(b.dead) and not bool(b.detonated) and int(a.w8) == 0 and int(b.w8) == 0
			and int(b.orbit_hit) == 1,
		"dead=%s det=%s 关w8=%d 开w8=%d" % [str(b.dead), str(b.detonated), int(a.w8), int(b.w8)])
	_check("B10 W8 直结：direct_settles +1、队列深度不变", int(b.direct) == 1 and int(b.depth) == 0,
		"direct=%d depth=%d" % [int(b.direct), int(b.depth)])
	var c := _b10_arm(true, 0)
	_check("B10 charge_settle_direct=0 臂：接触伤入队（深度 1）、目标尚活 → 引爆照常触发（w8_detonations +1）",
		int(c.depth) == 1 and bool(c.detonated) and int(c.w8) == 1 and int(c.direct) == 0,
		"depth=%d det=%s w8=%d" % [int(c.depth), str(c.detonated), int(c.w8)])


# ══ D 迸裂票据 ═══════════════════════════════════════════════════════════

func _burst_world() -> void:
	_pipe = _new_pipe()
	_grid = SpaceGrid.new()
	_grid.configure(Vector2(720.0, 1280.0), 192.0)
	_targets.clear()
	_nodes.clear()
	var trace: Array = []
	for i in range(8):
		var ang := 2.399963 * float(i)
		var t := StubTarget.new()
		t.uid = 5200 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = CENTER + Vector2(cos(ang), sin(ang)) * (38.0 * sqrt(float(i) / 8.0))
		t.trace = trace
		tree.root.add_child(t)
		_targets.append(t)
		_nodes.append(t)
	_grid.rebuild(_nodes)


func _burst_teardown() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	_nodes.clear()
	_grid = null
	if is_instance_valid(_w_burst):
		_w_burst.free()
	_w_burst = null
	_pipe = null


var _w_burst: WeaponBase = null


func _fire_bursts() -> void:
	var eff = HitBurst.new()
	var tb := TraitBase.new()
	var td := TraitData.new()
	td.value = 0.35
	td.params = {"radius": 80.0}
	tb.data = td
	tb.layers = 1
	for k in range(3):
		var direct: Node2D = _targets[2 * k]
		var tctx := TraitContext.new()
		tctx.event = GameConst.TraitEvent.ON_HIT
		tctx.weapon = _w_burst
		tctx.target = direct
		tctx.damage_ctx = _w_burst.build_damage_context(direct)
		eff.handle(tb, tctx)


func _burst_arm(p_open: bool, p_dedupe: int, p_cap: int) -> Dictionary:
	_burst_world()
	_reset_hit_burst()
	_w_burst = OrbitWeapon.new()
	_w_burst.setup(load(W9_PATH), null, {"pipeline": _pipe, "enemy_grid": _grid})
	HitBurst.burst_dedupe_override = p_dedupe
	HitBurst.burst_max_targets_override = p_cap
	if p_open:
		_open()
	else:
		_closed()
	seed(SEED)
	_bump()
	var l0 := _ledger.size()
	var hb0 := int(HitBurst.dropped_dupe)
	var trig0 := _cnt("hit_burst_triggered")
	_fire_bursts()
	var depth := _pipe.queue_depth()
	if p_open:
		_pipe.flush_queue()
	_drain(_pipe)
	var out := {
		"depth": depth,
		"trace": _trace_slice(l0),
		"hb_dupe": int(HitBurst.dropped_dupe) - hb0,
		"pipe_dupe": _stat("dropped_dupe"),
		"triggered": _cnt("hit_burst_triggered") - trig0,
		"randf": randf(),                        # 全局随机流哨兵：两臂掷骰次数相同则相同
	}
	_closed()
	_burst_teardown()
	return out


# 迸裂去重集 / 上限计数按「武器 uid + 帧号」归属：两臂复位到同一起点后键相同，
# 关态臂留下的静态状态会让开态臂整批判重复——每臂开头清空
func _reset_hit_burst() -> void:
	HitBurst._dedup_weapon = 0
	HitBurst._dedup_frame = 0
	HitBurst._dedup_targets.clear()
	HitBurst._cap_weapon = 0
	HitBurst._cap_frame = 0
	HitBurst._cap_settled = 0


func _d_burst_tickets() -> void:
	# 8 目标全在迸裂半径内：3 次迸裂经幂等折返后 8 目标各 1 条
	var g := _snap_globals()
	var base := _burst_arm(false, 0, -1)
	_load_globals(g)
	var b := _burst_arm(true, 0, -1)
	_check("D1 夹具有效：关态臂迸裂真结算 8 条（8 目标各 1 条、目标不重复）",
		(base.trace as Array).size() == 8 and int(base.triggered) == 3
			and _distinct_targets(base.trace) == 8,
		"settle=%d trig=%d distinct=%d" % [(base.trace as Array).size(), int(base.triggered),
			_distinct_targets(base.trace)])
	_check("D1 开态 handle() 后队列深度 == 去重后候选数（8）",
		int(b.depth) == (base.trace as Array).size(), "depth=%d" % int(b.depth))
	_check("D1 冲刷后各目标伤害轨迹与关态臂逐位相等",
		_trace_eq(base.trace, b.trace),
		"关 %d 条 / 开 %d 条%s" % [(base.trace as Array).size(), (b.trace as Array).size(),
			_trace_diff(base.trace, b.trace)])
	var frames_ok := true
	var hit_frame := int(b.trace[0][4]) if (b.trace as Array).size() > 0 else -1
	for e in (b.trace as Array):
		if int(e[4]) != hit_frame:
			frames_ok = false
	_check("D2 落地 result.frame_stamp == 命中帧（每条与入队帧相同，票据 enq_frame 保真）",
		frames_ok and hit_frame >= 0, "frame=%d" % hit_frame)
	_load_globals(g)
	var d3c := _burst_arm(false, 1, -1)
	_load_globals(g)
	var d3o := _burst_arm(true, 1, -1)
	_check("D3 dedupe_on 两臂：迸裂侧 dropped_dupe / 管线 dropped_dupe / hit_burst_triggered 相同",
		int(d3o.hb_dupe) == int(d3c.hb_dupe) and int(d3o.pipe_dupe) == int(d3c.pipe_dupe)
			and int(d3o.triggered) == int(d3c.triggered)
			and _trace_eq(d3c.trace, d3o.trace),
		"hb %d/%d pipe %d/%d trig %d/%d%s" % [int(d3o.hb_dupe), int(d3c.hb_dupe),
			int(d3o.pipe_dupe), int(d3c.pipe_dupe), int(d3o.triggered), int(d3c.triggered),
			_trace_diff(d3c.trace, d3o.trace)])
	_load_globals(g)
	var d4c := _burst_arm(false, 0, 3)
	_load_globals(g)
	var d4o := _burst_arm(true, 0, 3)
	_check("D3 burst_max_targets_override=3 两臂：真结算/落地条数同为 3、轨迹逐位相同",
		int(d4o.depth) == 3 and (d4c.trace as Array).size() == 3
			and _trace_eq(d4c.trace, d4o.trace),
		"depth=%d 关 settle=%d%s" % [int(d4o.depth), (d4c.trace as Array).size(),
			_trace_diff(d4c.trace, d4o.trace)])
	_check("D4 票据不掷骰：两臂结算轨迹（uid/终值/is_crit）逐位相同、动作后 randf 哨兵相同",
		_trace_eq(base.trace, b.trace) and (b.trace as Array).size() == (base.trace as Array).size()
			and is_equal_approx(float(base.randf), float(b.randf)),
		"%s 哨兵 %.9f / %.9f" % [_trace_diff(base.trace, b.trace),
			float(base.randf), float(b.randf)])


func _distinct_targets(p_trace: Array) -> int:
	var seen := {}
	for e in p_trace:
		seen[int(e[1])] = true
	return seen.size()


# ══ A7 直结计数恒等式 ════════════════════════════════════════════════════

func _a7_nonwhitelist() -> int:
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var w := OrbitWeapon.new()
	w.setup(load(W9_PATH), null, {"pipeline": pipe, "enemy_grid": _grid})
	var slash := ArcSlash.new()
	slash.weapon = w
	_open()
	_bump()
	var ds0 := _stat("direct_settles")
	slash._slash_hit(_targets[0], CENTER)
	var d := _stat("direct_settles") - ds0
	_closed()
	_teardown_world()
	if is_instance_valid(slash):
		slash.free()
	if is_instance_valid(w):
		w.free()
	return d


func _mk_player(p_pipe: DamagePipeline, p_grid: SpaceGrid, p_weapon: WeaponBase) -> Player:
	var pl: Player = (load(PLAYER_SRC) as GDScript).new() as Player
	pl.setup({"enemy_grid": p_grid, "pipeline": p_pipe})
	var slots: Array[WeaponBase] = [p_weapon]
	pl.weapon_slots = slots
	pl.skill_sublime = false
	pl.global_position = CENTER
	return pl


func _a7_nova_world() -> Dictionary:
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var w := _mk_weapon(100.0, pipe, _grid)
	var pl := _mk_player(pipe, _grid, w)
	_open()
	_bump()
	var ds0 := _stat("direct_settles")
	var nova0 := _cnt("poison_nova")
	pl._skill_poison_nova()
	pipe.flush_queue()
	var out := {"direct": _stat("direct_settles") - ds0, "nova": _cnt("poison_nova") - nova0}
	_closed()
	_teardown_world()
	if is_instance_valid(pl):
		pl.free()
	if is_instance_valid(w):
		w.free()
	return out


func _a7_orbit_world() -> Dictionary:
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var orbit_w := OrbitWeapon.new()
	orbit_w.setup(load(W9_PATH), null, {"pipeline": pipe, "enemy_grid": _grid})
	var field := OrbitField.new()
	field.weapon = orbit_w
	field.knockback = 0.0
	_open()
	_bump()
	var ds0 := _stat("direct_settles")
	var hit0 := _cnt("orbit_hit")
	field._charge_settle(_targets[0], CENTER, Vector2.RIGHT)
	pipe.flush_queue()
	var out := {"direct": _stat("direct_settles") - ds0, "orbit": _cnt("orbit_hit") - hit0}
	_closed()
	_teardown_world()
	if is_instance_valid(field):
		field.free()
	if is_instance_valid(orbit_w):
		orbit_w.free()
	return out


func _a7_proj_world() -> Dictionary:
	var pipe := _new_pipe()
	_new_grid(1, func(_i: int) -> Vector2: return CENTER)
	var w2 := _mk_weapon(100.0, pipe, _grid)
	var proj := ProjectileBase.new()
	proj.damage_pipeline = pipe
	proj.enemy_grid = _grid
	proj.spawn({
		"velocity": Vector2(60.0, 0.0), "lifetime": 10.0, "pierce": 2, "team": 0,
		"panel_snapshot": {"base_atk": 100.0, "flat_bonus": 0.0,
			"crit_rate": 0.0, "crit_mult": 2.0, "add_entries": []},
		"position": CENTER, "trait_stack": _mk_kill_blast_stack(), "weapon_ref": w2,
	})
	_open()
	_bump()
	var ds0 := _stat("direct_settles")
	var pdh0 := _cnt("proj_direct_hit")
	proj._submit_hit(_targets[0])
	var out := {"direct": _stat("direct_settles") - ds0, "pdh": _cnt("proj_direct_hit") - pdh0}
	_closed()
	_teardown_world()
	if is_instance_valid(proj):
		proj.free()
	if is_instance_valid(w2):
		w2.free()
	return out


func _a7_direct_counts() -> void:
	var nw := _a7_nonwhitelist()
	_check("A7a 非白名单夹具开态：direct_settles 增量 0", nw == 0, "directΔ=%d" % nw)
	var nova := _a7_nova_world()
	var orbit := _a7_orbit_world()
	var proj := _a7_proj_world()
	var direct_sum := int(nova.direct) + int(orbit.direct) + int(proj.direct)
	_check("A7b 白名单夹具开态：direct_settles 增量 == orbit_hit + poison_nova + proj_direct_hit 之和",
		direct_sum == int(orbit.orbit) + int(nova.nova) + int(proj.pdh) and direct_sum == 3,
		"direct=%d orbit=%d nova=%d pdh=%d" % [direct_sum, int(orbit.orbit), int(nova.nova), int(proj.pdh)])


# ══ E 调用点开/关两臂伤害轨迹逐位对照 ════════════════════════════════════

func _e_weapon_site(p_open: bool, p_site: String) -> Array:
	var pipe := _new_pipe()
	var trace: Array = []
	_new_grid(3, func(i: int) -> Vector2: return CENTER + Vector2(-100.0 + 100.0 * float(i), 0.0))
	for t in _targets:
		t.trace = trace
	var w := _mk_weapon(40.0, pipe, _grid)
	if p_open:
		_open()
	else:
		_closed()
	seed(SEED)
	_bump()
	var l0 := _ledger.size()
	match p_site:
		"arc":
			var aw := OrbitWeapon.new()
			aw.setup(load(W9_PATH), null, {"pipeline": pipe, "enemy_grid": _grid})
			var slash := ArcSlash.new()
			slash.weapon = aw
			slash._slash_hit(_targets[0], CENTER)
			if is_instance_valid(slash):
				slash.free()
			if is_instance_valid(aw):
				aw.free()
		"shock":
			var axe := GroundAxeWeapon.new()
			axe.setup(w.data, null, {"pipeline": pipe, "enemy_grid": _grid})
			axe._settle_shock(CENTER, 130.0, 50.0)
			if is_instance_valid(axe):
				axe.free()
		"detonate":
			var ow := OrbitWeapon.new()
			ow.setup(load(W9_PATH), null, {"pipeline": pipe, "enemy_grid": _grid})
			var field := OrbitField.new()
			field.weapon = ow
			field.knockback = 0.0
			field._detonate_settle(CENTER, 130.0, 50.0)
			if is_instance_valid(field):
				field.free()
			if is_instance_valid(ow):
				ow.free()
		"aoe":
			w.settle_aoe(CENTER, 130.0, 30.0, true)
		"homing":
			var h := HomingProjectile.new()
			h.uid = GameConst.next_uid()
			h.damage_pipeline = pipe
			h.enemy_grid = _grid
			h._live = true
			h.blast_radius = 130.0
			h.blast_atk_ratio = 0.6
			h.blast_falloff = 0.5
			h.panel_snapshot = {"base_atk": 40.0, "flat_bonus": 0.0,
				"crit_rate": 0.0, "crit_mult": 2.0, "add_entries": []}
			h.position = CENTER
			h._blast_secondaries(_targets[0])
			if is_instance_valid(h):
				h.free()
		"shard":
			w.data.threshold_traits.append({"threshold_id": &"TH_CRIT_SHARD",
				"threshold": 0.6, "params": {"ratio": 0.5}})
			var proj := _mk_proj(pipe, w)
			var tctx := _build_hit_ctx_for(proj, _targets[0], pipe)
			var shard = TraitEffect.resolve(&"EF_CRIT_SHARD")
			if shard != null:
				shard.handle(null, tctx)
			if is_instance_valid(proj):
				proj.free()
		"bank":
			w.data.threshold_traits.append({"threshold_id": &"TH_BANK_SHOT",
				"threshold": 12.0, "params": {"shard_ratio": 0.5}})
			var bw := BallisticWeapon.new()
			bw.setup(w.data, null, {"pipeline": pipe, "enemy_grid": _grid})
			var bctx := _mk_ctx(int(bw.uid), _targets[0], 40.0)
			bctx.bounce_count = 12
			bw._apply_bank_shot(bctx)
			if is_instance_valid(bw):
				bw.free()
		"dot":
			var es := ElementalSystem.new()
			es.pipeline = pipe
			var st := ElementalState.new()
			st.burn_layers = 2
			st.burn_snapshot_atk = 100.0
			st.burn_timer = 1.0
			st.dot_tick_left = 0.0
			es._dot_tick(_targets[0], st)
			if is_instance_valid(es):
				es.free()
		"chain":
			var es2 := ElementalSystem.new()
			es2.pipeline = pipe
			es2._settle_chain_jump(_targets[0], 50.0)
			if is_instance_valid(es2):
				es2.free()
	if p_open:
		pipe.flush_queue()
	_drain(pipe)
	var out := _trace_slice(l0)
	_closed()
	_teardown_world()
	if is_instance_valid(w):
		w.free()
	return out


func _build_hit_ctx_for(p_proj: ProjectileBase, p_target: Node2D,
		p_pipe: DamagePipeline) -> TraitContext:
	p_proj.damage_pipeline = p_pipe
	p_proj.enemy_grid = _grid
	var ctx := p_proj._build_damage_ctx(p_target)
	ctx.crit_chance = 0.8                          # 过暴击弹片阈值（0.6）
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	tctx.weapon = p_proj.weapon_ref
	tctx.projectile = p_proj
	tctx.target = p_target
	tctx.damage_ctx = ctx
	return tctx


func proj_of(p_w: WeaponBase, p_pipe: DamagePipeline) -> ProjectileBase:
	var proj := ProjectileBase.new()
	proj.weapon_ref = p_w
	proj.damage_pipeline = p_pipe
	proj.enemy_grid = _grid
	proj.uid = GameConst.next_uid()
	proj.position = CENTER
	return proj


func _e_player_arm(p_open: bool) -> Dictionary:
	var pipe := _new_pipe()
	var trace: Array = []
	_new_grid(3, func(i: int) -> Vector2: return CENTER + Vector2(-100.0 + 100.0 * float(i), 0.0))
	for t in _targets:
		t.trace = trace
	var w := _mk_weapon(40.0, pipe, _grid)
	var pl := _mk_player(pipe, _grid, w)
	if p_open:
		_open()
	else:
		_closed()
	seed(SEED)
	var out := {}
	for site in ["pulse", "nova", "corpse", "sweep", "echo", "vortex", "catalysis", "cloud"]:
		_bump()
		var l0 := _ledger.size()
		match site:
			"pulse":
				pl._sub_field_pulse()
			"nova":
				pl._skill_poison_nova()
			"corpse":
				var anchors: Array[Vector2] = [CENTER]
				pl._resolve_corpse_blasts(anchors, 40.0, _grid, pipe)
			"sweep":
				pl._shadow_sweep_damage(CENTER + Vector2(-160.0, 0.0),
					CENTER + Vector2(160.0, 0.0), 1.0)
			"echo":
				pl._shadow_echo_blast(CENTER)
			"vortex":
				pl._vortex_blast()
			"catalysis":
				_targets[0].hp = 1.0e9
				pl._poison_stack_table[int(_targets[0].uid)] = {"e": _targets[0], "layers": 3}
				pl._poison_catalysis_burst()
			"cloud":
				pl._poison_cloud_pulse()
		if p_open:
			pipe.flush_queue()
		_drain(pipe)
		out[site] = _trace_slice(l0)
	out["iid"] = pl.get_instance_id()               # source_uid = 实例 id，对照前减掉
	_closed()
	_teardown_world()
	if is_instance_valid(pl):
		pl.free()
	if is_instance_valid(w):
		w.free()
	return out


# 玩家侧 source_uid = get_instance_id()（+ 腐沼序号 ×1e6）：两臂是两个 Player 实例，
# 逐位对照前把实例 id 减掉（加法偏移保留）
func _norm_src(p_trace: Array, p_iid: int) -> Array:
	var out: Array = []
	for e in p_trace:
		var r: Array = (e as Array).duplicate()
		r[0] = int(r[0]) - p_iid
		out.append(r)
	return out


func _e_callsite_equiv() -> void:
	for site in ["arc", "shock", "detonate", "aoe", "homing", "shard", "bank", "dot", "chain"]:
		var g := _snap_globals()
		var a := _e_weapon_site(false, site)
		_load_globals(g)
		var b := _e_weapon_site(true, site)
		_check("E %s：开/关两臂伤害轨迹逐位相同（%d 条）" % [site, (a as Array).size()],
			_trace_eq(a, b) and (a as Array).size() > 0,
			"关 %d 条 / 开 %d 条%s" % [(a as Array).size(), (b as Array).size(), _trace_diff(a, b)])
	var g2 := _snap_globals()
	var pa := _e_player_arm(false)
	_load_globals(g2)
	var pb := _e_player_arm(true)
	for site in ["pulse", "nova", "corpse", "sweep", "echo", "vortex", "catalysis", "cloud"]:
		var ta := _norm_src(pa[site], int(pa.iid))
		var tb := _norm_src(pb[site], int(pb.iid))
		_check("E player.%s：开/关两臂伤害轨迹逐位相同（%d 条；source_uid 减实例 id 后）" % [site, ta.size()],
			_trace_eq(ta, tb) and ta.size() > 0,
			"关 %d 条 / 开 %d 条%s" % [ta.size(), tb.size(), _trace_diff(ta, tb)])
