# tests/qa_r302_qa4_hitarms_cases.gd —— R302 QA-4 用例体（入口运行时加载）。
# 覆盖：A1 平写臂对回退臂（ProjectileBase._build_damage_ctx）/ A2 复用词条上下文对全新上下文
# （ArcSlash._hit_ctx_acquire）/ A3 面板扁平字段对快照原读法（WeaponBase.build_damage_context）
# / A4 直线展开臂对 match 循环臂（RelicHandler.inject_hit_mult_pools）与 _hit_entry_inject 参照
# / A5 命中型清单随遗物增删重建 / A6 派发清单按 traits.size() 守卫重建
# / C1 关态派发循环内同步结算的事件丢失（复现既有现象，未修）。
extends RefCounted

const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const TRAIT_ATK := "res://resources/traits/AFF_ATK_UP.tres"
const TRAIT_CRIT_RATE := "res://resources/traits/AFF_CRIT_RATE.tres"
const TRAIT_CRIT_DMG := "res://resources/traits/AFF_CRIT_DMG.tres"
const CENTER := Vector2(360.0, 640.0)
const SEED := 20261128
const RHY_SEED := 4242
const SPY_ID := &"QA4_SPY"
const EXPECTED_CASES := 90
# DamageContext 全部 22 字段（清单 = projectile_base._reset_ctx_scratch 的重置清单）
const CTX_FIELDS: Array[String] = ["source_uid", "target_uid", "target", "frame_stamp",
	"rng_stream_id", "base_atk", "add_entries", "flat_bonus", "mult_pools", "local_pools",
	"crit_chance", "crit_mult", "element", "hit_flags", "target_resist", "bounce_count",
	"pierce_index", "generation", "is_first_hit_of_wave", "player_hp_pct", "pos", "kill_backlink"]
# TraitContext 全部 13 字段
const TCTX_FIELDS: Array[String] = ["event", "projectile", "beam", "melee", "weapon", "target",
	"damage_ctx", "game_delta", "split_request", "attach_request", "melee_split_request",
	"attach_requests", "host_elements"]
# 命中型遗物夹具（effect_id + params），与 qa_r301_r5_hit_relic 同参数；DOUBLE_TAP 概率取 1.0 便于定期望
const A4_FX := {
	"ELITE": [&"REL_EF_ELITE_DMG", {"tags": [1], "mult": 1.5, "pool": "elite_dmg"}],
	"FRENZY": [&"REL_EF_KILL_FRENZY", {"per_stack": 0.08}],
	"TAP": [&"REL_EF_DOUBLE_TAP", {"chance": 1.0, "mult": 1.2}],
	"GLASS": [&"REL_EF_GLASS", {"bonus": 0.4}],
	"MOMENTUM": [&"REL_EF_BOUNCE_MOMENTUM", {"per_bounce_pct": 0.1, "max_layers": 5, "pool": "bounce_dmg"}],
	"GREED": [&"REL_EF_GREED_GOLD", {"per_gold": 20.0, "step": 0.05, "cap_steps": 10}],
	"FAULTLESS": [&"REL_EF_FAULTLESS", {"step": 0.02}],
	"VANGUARD": [&"REL_EF_VANGUARD", {"mult": 2.0}],
	"CRIMSON": [&"REL_EF_CRIMSON_RUSH", {"pct": 0.5, "step": 0.30}],
	"WINDOW": [&"REL_EF_ELITE_WINDOW", {"step": 0.25}],
	"FOCUS": [&"REL_EF_FOCUS_MARK", {"step": 0.03, "cap": 10}],
	"TITHE": [&"REL_EF_BLOOD_TITHE", {"step": 0.15}],
	"RESONANT": [&"REL_EF_RESONANT", {"step": 0.06}],
}


# 结算目标桩（Enemy 子类——DamageContext.target 硬类型）；take_result 只扣血。
class StubTarget extends Enemy:
	var take_calls: int = 0

	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		take_calls += 1
		if hp <= 0.0:
			dead = true


# 记录 _reset_ctx_scratch 调用次数的弹（回退臂每次构建必调、平写臂不调）
class SpyProj extends ProjectileBase:
	var reset_calls: int = 0

	func _reset_ctx_scratch() -> void:
		reset_calls += 1
		super()


# 管线子类：resolve 入口深拷贝一份 ctx（22 字段 + 三池），其余照旧
class SnapPipe extends DamagePipeline:
	var snap_cb: Callable
	var proj: ProjectileBase = null
	var snaps: Array = []

	func resolve(p_ctx: DamageContext, p_source: int = SOURCE_OTHER,
			p_transfer: bool = false) -> DamageResult:
		snaps.append(snap_cb.call(p_ctx, proj))
		return super(p_ctx, p_source, p_transfer)


# 观测用自定义效果（TraitEffect._custom 注册）：派发期先拍词条上下文快照，再按需弄脏字段
class SpyEffect extends TraitEffect:
	var snap_cb: Callable
	var calls: Array = []                   # 每次 handle：[词条 id, 实例号, 快照]
	var dirty: bool = false                 # 弄脏 _hit_ctx_acquire 会清的 7 项
	var aux_proj: ProjectileBase = null
	var aux_beam: LaserBeam = null
	var ctx_dirty_uid: int = 0               # 非 0：命中该目标时改写 damage_ctx（留残留用）

	func handle(p_trait: TraitBase, p_ctx: TraitContext) -> void:
		calls.append([p_trait.data.id, p_ctx.get_instance_id(), snap_cb.call(p_ctx)])
		if ctx_dirty_uid != 0 and p_ctx.damage_ctx != null \
				and p_ctx.damage_ctx.target_uid == ctx_dirty_uid:
			var c := p_ctx.damage_ctx
			c.rng_stream_id = 7
			c.hit_flags |= GameConst.HIT_IS_DOT
			c.local_pools.append({"local_id": &"qa4_local", "contrib": 0.5, "cap_local": 0.5})
			c.crit_chance = 1.0                   # 命中时点改写暴击参数（同 TH_BANK_SHOT 达线改写口）
			c.crit_mult = 9.0
			c.add_entries.append({"trait_id": &"QA4_HIT_ADD", "pool_id": &"add_atk", "layer": 1,
				"contrib": 7.0, "decay_delta": 0.0, "is_curse": false})
		if dirty:
			p_ctx.projectile = aux_proj
			p_ctx.beam = aux_beam
			p_ctx.game_delta = 0.5
			p_ctx.split_request = {"count": 2}
			p_ctx.attach_request = {"element": 1}
			p_ctx.melee_split_request = {"count": 1}
			p_ctx.attach_requests.append({"element": 2})


# 遗物 handler 读 player.gold 的桩
class GoldStub extends Node2D:
	var gold: int = 0


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _completed: bool = false
var _saved := {}
var _nodes: Array = []                     # 本段待释放的节点
var _ledger: Array = []                    # damage_resolved：[target_uid, source_uid, final_value, is_crit]
var _a4_used: Dictionary = {}               # A4：两臂对拍用例实际用到的命中型遗物 effect_id → 用例数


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


func _on_damage_resolved(p_r: DamageResult) -> void:
	_ledger.append([p_r.target_uid, p_r.source_uid, p_r.final_value, p_r.is_crit])


func _mk_target(p_uid: int, p_pos: Vector2) -> StubTarget:
	var t := StubTarget.new()
	t.uid = p_uid
	t.hitbox_r = 12.0
	t.hp = 1.0e9
	t.max_hp = 1.0e9
	t.position = p_pos
	tree.root.add_child(t)
	_nodes.append(t)
	return t


func _free_nodes() -> void:
	for n in _nodes:
		if is_instance_valid(n):
			n.free()
	_nodes.clear()


# ── 对拍器 ────────────────────────────────────────────────────────────
func _deep_eq(p_a: Variant, p_b: Variant) -> bool:
	var ta := typeof(p_a)
	if ta != typeof(p_b):
		return false
	if ta == TYPE_DICTIONARY:
		var da: Dictionary = p_a
		var db: Dictionary = p_b
		if da.size() != db.size():
			return false
		for k in da:
			if not db.has(k) or not _deep_eq(da[k], db[k]):
				return false
		return true
	if ta == TYPE_ARRAY:
		var aa: Array = p_a
		var ab: Array = p_b
		if aa.size() != ab.size():
			return false
		for i in aa.size():
			if not _deep_eq(aa[i], ab[i]):
				return false
		return true
	return p_a == p_b


func _dict_diff(p_a: Dictionary, p_b: Dictionary) -> String:
	var out: Array = []
	for k in p_a:
		if not p_b.has(k):
			out.append("%s:缺" % k)
		elif not _deep_eq(p_a[k], p_b[k]):
			out.append("%s:%s|%s" % [k, str(p_a[k]).left(160), str(p_b[k]).left(160)])
	return ",".join(out)


func _dict_keys_diff(p_a: Dictionary, p_b: Dictionary) -> String:
	# 只报键名（对拍器自检用）
	var out: Array = []
	for k in p_a:
		if not p_b.has(k) or not _deep_eq(p_a[k], p_b[k]):
			out.append(String(k))
	return ",".join(out)


func _script_var_names(p_obj: Object) -> Array:
	var out: Array = []
	for p in p_obj.get_property_list():
		if int(p.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			out.append(String(p.name))
	return out


func _ctx_snap(p_ctx: DamageContext, p_proj: ProjectileBase = null) -> Dictionary:
	# source_uid / kill_backlink / target 按本臂的弹与目标 uid 归一（两臂各有一套实例）；
	# 乘区条目的 source_uid（词条乘区 = 弹的 uid）同样归一成「是否本臂的弹」
	var mp: Array = []
	for pool in p_ctx.mult_pools:
		var d: Dictionary = (pool as Dictionary).duplicate(true)
		if p_proj != null and int(d.get("source_uid", 0)) == p_proj.uid:
			d["source_uid"] = true
		mp.append(d)
	var s := {
		"source_uid": p_ctx.source_uid, "target_uid": p_ctx.target_uid,
		"target": (int(p_ctx.target.uid) if p_ctx.target != null else -1),
		"frame_stamp": p_ctx.frame_stamp, "rng_stream_id": p_ctx.rng_stream_id,
		"base_atk": p_ctx.base_atk, "add_entries": p_ctx.add_entries.duplicate(true),
		"flat_bonus": p_ctx.flat_bonus, "mult_pools": mp,
		"local_pools": p_ctx.local_pools.duplicate(true),
		"crit_chance": p_ctx.crit_chance, "crit_mult": p_ctx.crit_mult, "element": p_ctx.element,
		"hit_flags": p_ctx.hit_flags, "target_resist": p_ctx.target_resist,
		"bounce_count": p_ctx.bounce_count, "pierce_index": p_ctx.pierce_index,
		"generation": p_ctx.generation, "is_first_hit_of_wave": p_ctx.is_first_hit_of_wave,
		"player_hp_pct": p_ctx.player_hp_pct, "pos": p_ctx.pos,
		"kill_backlink": (p_ctx.kill_backlink != null),
	}
	if p_proj != null:
		s.source_uid = (p_ctx.source_uid == p_proj.uid)
		s.kill_backlink = (p_ctx.kill_backlink != null and p_ctx.kill_backlink.get_ref() == p_proj)
	return s


func _tctx_snap(p_t: TraitContext) -> Dictionary:
	# damage_ctx.source_uid 是宿主武器的 uid——两臂各建一把武器，按「是否宿主的 uid」归一
	var dctx: Dictionary = {}
	if p_t.damage_ctx != null:
		dctx = _ctx_snap(p_t.damage_ctx)
		if p_t.weapon != null:
			dctx.source_uid = (int(dctx.source_uid) == int(p_t.weapon.get("uid")))
	return {
		"event": p_t.event,
		"projectile": (p_t.projectile != null), "beam": (p_t.beam != null),
		"melee": (p_t.melee != null), "weapon": (p_t.weapon != null),
		"target": (int(p_t.target.get("uid")) if p_t.target != null else -1),
		"damage_ctx": dctx,
		"game_delta": p_t.game_delta,
		"split_request": p_t.split_request.duplicate(true),
		"attach_request": p_t.attach_request.duplicate(true),
		"melee_split_request": p_t.melee_split_request.duplicate(true),
		"attach_requests": p_t.attach_requests.duplicate(true),
		"host_elements": p_t.host_elements.duplicate(),
	}


func _pools_sig(p_pools: Array) -> Array:
	var out: Array = []
	for p in p_pools:
		out.append([p["pool_id"], p["source_uid"], p["contrib"], p["cap_pool"], p["priority"]])
	return out


# 每次命中 → [[pool_id, contrib], ...]，contrib 原值（显示时再取 1e-9 精度）
func _sig2raw(p_hit_sigs: Array) -> Array:
	var out: Array = []
	for hit in p_hit_sigs:
		var one: Array = []
		for row in hit:
			one.append([row[0], float(row[2])])
		out.append(one)
	return out


# 显示用：contrib 取 1e-9 精度
func _sig2(p_hit_sigs: Array) -> Array:
	var out: Array = []
	for hit in p_hit_sigs:
		var one: Array = []
		for row in hit:
			one.append([row[0], snappedf(float(row[2]), 1.0e-9)])
		out.append(one)
	return out


# 与期望值比：pool_id 相同、contrib 相差 ≤ 1e-9（snappedf 本身会带入末位差，不能拿它比相等）
func _rows_eq(p_rows: Array, p_expect: Array) -> bool:
	if p_rows.size() != p_expect.size():
		return false
	for j in p_rows.size():
		var row: Array = p_rows[j]
		var ex: Array = p_expect[j]
		if row[0] != ex[0] or absf(float(row[1]) - float(ex[1])) > 1.0e-9:
			return false
	return true


func _sig_eq(p_hits: Array, p_expect: Array) -> bool:
	if p_hits.size() != p_expect.size():
		return false
	for i in p_hits.size():
		if not _rows_eq(p_hits[i], p_expect[i]):
			return false
	return true


func _count_rolls(p_seed: int, p_st0: int, p_st_end: int) -> int:
	# 同 seed + 同 state 重放，数出到 st_end 需要几次 randf()
	var r := RandomNumberGenerator.new()
	r.seed = p_seed
	r.state = p_st0
	for k in 64:
		if r.state == p_st_end:
			return k
		r.randf()
	return -1


func _distinct(p_ids: Array) -> int:
	var seen := {}
	for v in p_ids:
		seen[v] = true
	return seen.size()


func _same_set(p_a: Array, p_b: Array) -> bool:
	# 不排序比集合（键混有 int 与 StringName 时 Array.sort 的次序不作数）
	if p_a.size() != p_b.size():
		return false
	for v in p_a:
		if not p_b.has(v):
			return false
	return true


func _mk_trait(p_id: StringName, p_pool: int, p_pool_id: StringName, p_value: float,
		p_cond: Dictionary) -> TraitData:
	var d := TraitData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.pool = p_pool
	d.pool_id = p_pool_id
	d.effect_id = SPY_ID
	d.value = p_value
	d.cap_pool_p = p_value
	d.event_hooks = [GameConst.TraitEvent.ON_HIT]
	d.proc_chance = 1.0
	d.condition = p_cond
	return d


func _mk_relic(p_fx: StringName, p_params: Dictionary) -> RelicData:
	var d := RelicData.new()
	d.id = p_fx
	d.display_name = String(p_fx)
	d.effect_id = p_fx
	d.params = p_params
	return d


# ══ Z1 对拍器自检 ══════════════════════════════════════════════════════
func _z1_comparator_selfcheck() -> void:
	print("── Z1 对拍器自检 ──")
	var names := _script_var_names(DamageContext.new())
	var missing := false
	for f in CTX_FIELDS:
		if not names.has(f):
			missing = true
	_check("Z1 DamageContext 脚本变量 %d 个，与 _reset_ctx_scratch 重置清单 22 项一致" % names.size(),
		names.size() == CTX_FIELDS.size() and not missing, str(names))
	var ctx := DamageContext.make()
	ctx.base_atk = 3.0
	ctx.mult_pools.append({"pool_id": &"p", "contrib": 0.5})
	var a := _ctx_snap(ctx)
	var b := _ctx_snap(ctx)
	var same := _dict_keys_diff(a, b)
	var pool: Dictionary = b.mult_pools[0]
	pool.contrib = 0.75
	var nested := _dict_keys_diff(a, b)
	b.add_entries.append({"k": 1})
	var extra := _dict_keys_diff(a, b)
	b.target_resist = -1.0
	var scalar := _dict_keys_diff(a, b)
	_check("Z1 同一份 ctx 的两份快照比出无差异；改池内一个键 / 多一项 / 改一个标量后报出对应字段名",
		same == "" and nested == "mult_pools" and extra == "add_entries,mult_pools"
		and scalar == "add_entries,mult_pools,target_resist",
		"same=[%s] nested=[%s] extra=[%s] scalar=[%s]" % [same, nested, extra, scalar])


# ══ A1 平写臂对回退臂 ══════════════════════════════════════════════════
func _a1_arm(p_flat: int, p_open: bool, p_with_entries: bool) -> Dictionary:
	ProjectileBase.hit_ctx_flat_override = p_flat
	DamagePipeline.queue_override = 1 if p_open else -1
	DamagePipeline.settle_budget_override = 4096 if p_open else -2
	DamagePipeline.time_gate_override = 0 if p_open else -1
	DamagePipeline.landing_cap_override = 64 if p_open else -1
	DamagePipeline.stale_force_cap = 64 if p_open else -1
	var pipe := SnapPipe.new()
	pipe.snap_cb = _ctx_snap
	pipe.set_rng_seed(SEED)
	var jia := _mk_target(5000, CENTER)
	jia.resist[GameConst.Element.FIR] = 0.5
	var st := ElementalState.new()
	st.vuln_timer = 10.0
	jia.elemental = st
	var yi := _mk_target(5001, CENTER + Vector2(40.0, 0.0))
	var spy := SpyEffect.new()
	spy.snap_cb = _tctx_snap
	spy.ctx_dirty_uid = 5000
	TraitEffect._custom[SPY_ID] = spy
	var ts := TraitStack.new()
	ts.attach(_mk_trait(&"QA4_MULT_A", GameConst.PoolClass.MULT, &"qa4_mult_a", 0.3, {}))
	ts.attach(_mk_trait(&"QA4_MULT_B", GameConst.PoolClass.MULT, &"qa4_mult_b", 0.5,
		{"condition_id": GameConst.ConditionId.PIERCE_INDEX_GE, "params": {"min": 2}}))
	ts.attach(_mk_trait(&"QA4_HIT_SPY", GameConst.PoolClass.ADD, &"qa4_add", 1.0, {}))
	var entries: Array = []
	if p_with_entries:
		entries.append({"trait_id": &"QA4_ADD", "pool_id": &"add_atk", "layer": 1,
			"contrib": 5.0, "decay_delta": 0.0, "is_curse": false})
	var proj := SpyProj.new()
	proj.damage_pipeline = pipe
	_nodes.append(proj)
	proj.spawn({"velocity": Vector2(60.0, 0.0), "lifetime": 10.0, "pierce": 99, "team": 0,
		"element": GameConst.Element.FIR, "generation": 1,
		"panel_snapshot": {"base_atk": 100.0, "flat_bonus": 3.0, "crit_rate": 0.5,
			"crit_mult": 2.5, "add_entries": entries},
		"position": CENTER, "trait_stack": ts})
	pipe.proj = proj
	proj.pierce_left = 99
	proj._bounces_done = 1
	# 弹不在场景树里（同 r232 夹具）：_player_hp_pct 经 _find_player → get_tree() 会打引擎 ERROR，
	# 预置玩家缓存指向一个没有 get_hp_pct 的节点 → 仍回 1.0
	proj._player_cache = jia
	GameConfig.frame_stamp = 700
	pipe.begin_frame(700, true)
	_ledger.clear()
	EventBus.damage_resolved.connect(_on_damage_resolved)
	proj._submit_hit(jia)
	proj._submit_hit(yi)
	if p_open:
		pipe.flush_queue()
	pipe.dispatch_resolved_frame()
	EventBus.damage_resolved.disconnect(_on_damage_resolved)
	var out := {"snaps": pipe.snaps.duplicate(), "ledger": _ledger.duplicate(true),
		"reset_calls": proj.reset_calls, "entries": entries.duplicate(true)}
	_free_nodes()
	return out


func _pool_ids(p_pools: Array) -> Array:
	var out: Array = []
	for pool in p_pools:
		out.append([pool["pool_id"], float(pool["contrib"])])
	return out


func _a1_jia_has_residue(p_s: Dictionary, p_n_entries: int) -> bool:
	return int(p_s.rng_stream_id) == 7 and (int(p_s.hit_flags) & GameConst.HIT_IS_DOT) != 0 \
		and (p_s.local_pools as Array).size() == 1 and float(p_s.target_resist) == 0.5 \
		and _rows_eq(_pool_ids(p_s.mult_pools), [[&"qa4_mult_a", 0.3], [&"qa4_mult_b", 0.5], [&"vuln", 0.25]]) \
		and float(p_s.crit_chance) == 1.0 and float(p_s.crit_mult) == 9.0 \
		and (p_s.add_entries as Array).size() == p_n_entries + 1 \
		and int(p_s.pierce_index) == 2


func _a1_yi_clean(p_s: Dictionary, p_entries: Array) -> bool:
	return int(p_s.rng_stream_id) == 0 and float(p_s.target_resist) == 0.0 \
		and (p_s.local_pools as Array).is_empty() and int(p_s.hit_flags) == 7 \
		and _rows_eq(_pool_ids(p_s.mult_pools), [[&"qa4_mult_a", 0.3], [&"qa4_mult_b", 1.0]]) \
		and _deep_eq(p_s.add_entries, p_entries) \
		and int(p_s.target) == 5001 and int(p_s.target_uid) == 5001 \
		and int(p_s.pierce_index) == 3 and int(p_s.bounce_count) == 1 and int(p_s.generation) == 1 \
		and float(p_s.base_atk) == 100.0 and float(p_s.flat_bonus) == 3.0 \
		and float(p_s.crit_chance) == 0.5 and float(p_s.crit_mult) == 2.5 \
		and int(p_s.element) == GameConst.Element.FIR and int(p_s.frame_stamp) == 700 \
		and p_s.source_uid == true and p_s.kill_backlink == true \
		and float(p_s.player_hp_pct) == 1.0 and p_s.is_first_hit_of_wave == false \
		and p_s.pos == CENTER


func _a1_ledger_cmp(p_rows: Array) -> Array:
	var out: Array = []
	for row in p_rows:
		out.append([row[0], row[2], row[3]])
	return out


func _a1_flat_vs_reset() -> void:
	print("── A1 平写臂（hit_ctx_flat_override=-1）对回退臂（=0）：ProjectileBase._build_damage_ctx ──")
	for open_v in [false, true]:
		var p_open: bool = open_v
		for entries_v in [false, true]:
			var p_entries: bool = entries_v
			var tag := "[%s·面板加算%s]" % ["开态" if p_open else "关态", "非空" if p_entries else "空"]
			var flat := _a1_arm(-1, p_open, p_entries)
			var reset := _a1_arm(0, p_open, p_entries)
			var fs: Array = flat.snaps
			var rs: Array = reset.snaps
			_check("A1%s 两臂各走到自己的分支：平写臂 _reset_ctx_scratch 调用 %d 次、回退臂 %d 次（命中 2 次）"
					% [tag, int(flat.reset_calls), int(reset.reset_calls)],
				int(flat.reset_calls) == 0 and int(reset.reset_calls) == 2
				and fs.size() == 2 and rs.size() == 2, "")
			var dj := _dict_diff(fs[0], rs[0])
			var n_e: int = (flat.entries as Array).size()
			_check("A1%s 甲 ctx 22 字段 + 三池两臂逐项相同（甲：抗性 0.5、易伤、词条乘区，命中时改写了 rng_stream_id/hit_flags/local_pools、暴击参数、追加了一条加算项）"
					% tag, dj == "" and _a1_jia_has_residue(fs[0], n_e) and _a1_jia_has_residue(rs[0], n_e),
				"两臂差异[%s] 甲平写臂=%s" % [dj, str(fs[0]).left(500)])
			var dy := _dict_diff(fs[1], rs[1])
			_check("A1%s 乙 ctx 22 字段 + 三池两臂逐项相同，且没有甲的残留（rng_stream_id=0、target_resist=0、local_pools 空、hit_flags=7、池=qa4_mult_a+qa4_mult_b、暴击参数回面板值、add_entries=面板加算）"
					% tag, dy == "" and _a1_yi_clean(fs[1], flat.entries) and _a1_yi_clean(rs[1], reset.entries),
				"两臂差异[%s] 乙平写臂=%s" % [dy, str(fs[1]).left(500)])
			var led_eq := _deep_eq(_a1_ledger_cmp(flat.ledger), _a1_ledger_cmp(reset.ledger))
			_check("A1%s 两臂结算结果逐位相同（甲/乙 终值与暴击位，共 %d 条事件）"
					% [tag, (flat.ledger as Array).size()],
				led_eq and (flat.ledger as Array).size() == 2 and (reset.ledger as Array).size() == 2,
				"%s | %s" % [str(_a1_ledger_cmp(flat.ledger)), str(_a1_ledger_cmp(reset.ledger))])


# ══ A2 复用词条上下文对全新上下文 ══════════════════════════════════════
func _a2_ref(p_slash: ArcSlash, p_w: OrbitWeapon, p_t: Node2D) -> Dictionary:
	# 参照：全新 TraitContext.new() 后按 _slash_hit 的赋值逐项填
	var ref := TraitContext.new()
	ref.event = GameConst.TraitEvent.ON_HIT
	ref.weapon = p_w
	ref.melee = p_slash
	ref.target = p_t
	ref.damage_ctx = p_w.build_damage_context(p_t)
	ref.damage_ctx.base_atk *= p_slash.atk_mult
	if p_w.trait_stack != null:
		ref.damage_ctx.mult_pools.append_array(p_w.trait_stack.collect_mult_pools(ref))
	ref.host_elements = p_slash._host_elements()
	return _tctx_snap(ref)


func _a2_arm(p_reuse: bool, p_hold: bool) -> Dictionary:
	DamagePipeline.settle_budget_override = -2
	DamagePipeline.queue_override = -1
	DamagePipeline.time_gate_override = -1
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(SEED)
	var grid := SpaceGrid.new()
	grid.configure(Vector2(720.0, 1280.0), 192.0)
	var w := OrbitWeapon.new()
	w.setup(load(W9_PATH), null, {"pipeline": pipe, "enemy_grid": grid})
	tree.root.add_child(w)
	_nodes.append(w)
	var targets: Array = []
	for i in 4:
		targets.append(_mk_target(6000 + i, CENTER + Vector2(20.0 * float(i), 0.0)))
	var spy := SpyEffect.new()
	spy.snap_cb = _tctx_snap
	spy.dirty = true
	spy.aux_proj = ProjectileBase.new()
	spy.aux_beam = LaserBeam.new()
	_nodes.append(spy.aux_proj)
	_nodes.append(spy.aux_beam)
	TraitEffect._custom[SPY_ID] = spy
	w.trait_stack.attach(_mk_trait(&"QA4_HIT_SPY", GameConst.PoolClass.ADD, &"qa4_add", 1.0, {}))
	ArcSlash.ctx_reuse_override = 1 if p_reuse else 0
	w._open_slash(0.0, CENTER)
	var slash: ArcSlash = w.arc_slash
	slash._reuse_cur = p_reuse
	var news0: int = ArcSlash._tctx_news
	var ids: Array = []
	var snaps: Array = []
	var post: Array = []
	var refs: Array = []
	var holder: Array = []                  # 模拟词条外部留引用
	for k in 4:
		var t: StubTarget = targets[k]
		GameConfig.frame_stamp = 800 + k
		pipe.begin_frame(GameConfig.frame_stamp, true)
		if k == 1 and p_hold:
			holder.append(slash._hit_ctx)
		spy.calls.clear()
		slash._slash_hit(t, CENTER)
		if spy.calls.is_empty():
			ids.append(0)
			snaps.append({})
		else:
			ids.append(int(spy.calls[0][1]))
			snaps.append(spy.calls[0][2])
		if slash._hit_ctx != null:
			post.append(_tctx_snap(slash._hit_ctx))
		else:
			post.append({})
		refs.append(_a2_ref(slash, w, t))
		pipe.dispatch_resolved_frame()
		if k == 2 and p_hold:
			holder.clear()
	var out := {"ids": ids, "snaps": snaps, "post": post, "refs": refs,
		"news": ArcSlash._tctx_news - news0}
	_free_nodes()
	return out


func _a2_clean7(p_s: Dictionary) -> bool:
	return p_s.projectile == false and p_s.beam == false and float(p_s.game_delta) == 0.0 \
		and (p_s.split_request as Dictionary).is_empty() \
		and (p_s.attach_request as Dictionary).is_empty() \
		and (p_s.melee_split_request as Dictionary).is_empty() \
		and (p_s.attach_requests as Array).is_empty()


func _a2_dirty7(p_s: Dictionary) -> bool:
	return p_s.projectile == true and p_s.beam == true and float(p_s.game_delta) == 0.5 \
		and _deep_eq(p_s.split_request, {"count": 2}) \
		and _deep_eq(p_s.attach_request, {"element": 1}) \
		and _deep_eq(p_s.melee_split_request, {"count": 1}) \
		and _deep_eq(p_s.attach_requests, [{"element": 2}])


func _a2_reuse_vs_fresh() -> void:
	print("── A2 复用词条上下文（ArcSlash._hit_ctx_acquire）对全新 TraitContext.new() ──")
	var names := _script_var_names(TraitContext.new())
	var missing := false
	for f in TCTX_FIELDS:
		if not names.has(f):
			missing = true
	_check("A2 TraitContext 脚本变量 %d 个，与清单 13 项一致" % names.size(),
		names.size() == TCTX_FIELDS.size() and not missing, str(names))
	var tc := TraitContext.new()
	tc.split_request = {"count": 1}
	var a := _tctx_snap(tc)
	var b := _tctx_snap(tc)
	var same := _dict_keys_diff(a, b)
	var req: Dictionary = b.split_request
	req.count = 2
	var nested := _dict_keys_diff(a, b)
	_check("A2 对拍器自检：同一份词条上下文的两份快照无差异；改一个字典键的值后报出 split_request",
		same == "" and nested == "split_request", "same=[%s] nested=[%s]" % [same, nested])
	var reuse := _a2_arm(true, false)
	var fresh := _a2_arm(false, false)
	var held := _a2_arm(true, true)
	var ids_u: Array = reuse.ids
	var same_inst := int(ids_u[0]) != 0
	for i in range(1, 4):
		if int(ids_u[i]) != int(ids_u[0]):
			same_inst = false
	_check("A2 复用臂：首取新建 1 份，引用放掉后再取是同一个实例（4 次命中同一实例号，_tctx_news 增量 %d）"
			% int(reuse.news), same_inst and int(reuse.news) == 1,
			"ids=%s news=%d" % [str(ids_u), int(reuse.news)])
	var d_ref := ""
	for i in 4:
		d_ref += _dict_diff(reuse.snaps[i], reuse.refs[i])
	_check("A2 复用臂：复用得到的词条上下文与「全新 TraitContext.new() 后按 _slash_hit 赋值逐项填」的参照逐字段相同（4 次命中 × 13 字段，字典、数组比内容）",
		d_ref == "", d_ref)
	var clean_ok := _a2_dirty7(reuse.post[0])
	for i in range(1, 4):
		if not _a2_clean7(reuse.snaps[i]):
			clean_ok = false
	_check("A2 复用臂：首份命中派发后被弄脏的 7 项（projectile/beam/game_delta/split_request/attach_request/melee_split_request/attach_requests），下一次命中派发前已全部清掉",
		clean_ok, "post0=%s snaps1=%s" % [str(reuse.post[0]).left(200), str(reuse.snaps[1]).left(200)])
	var ids_f: Array = fresh.ids
	var fresh_ok := _distinct(ids_f) == 4 and int(fresh.news) == 0
	var d_arms := ""
	for i in 4:
		d_arms += _dict_diff(fresh.snaps[i], reuse.snaps[i])
		d_arms += _dict_diff(fresh.snaps[i], fresh.refs[i])
	_check("A2 全新臂：4 次命中 4 个新实例（_tctx_news 增量 0），字段快照与复用臂、与参照逐字段相同",
		fresh_ok and d_arms == "", "distinct=%d news=%d %s" % [_distinct(ids_f), int(fresh.news), d_arms])
	var ids_h: Array = held.ids
	_check("A2 第一份仍被外部持有：再取必须是新实例（实例号不同、_tctx_news +1）；外部放掉后再取回到复用（4 次命中共新建 2 份）",
		int(ids_h[0]) != 0 and int(ids_h[0]) != int(ids_h[1]) and int(ids_h[1]) == int(ids_h[2])
		and int(ids_h[2]) == int(ids_h[3]) and int(held.news) == 2,
		"ids=%s news=%d" % [str(ids_h), int(held.news)])
	var d_held := ""
	for i in 4:
		d_held += _dict_diff(held.snaps[i], held.refs[i])
	_check("A2 外部持有期间的 3 次取用结果与参照逐字段相同；走 _hit_ctx_acquire 的两次运行里 _tctx_news 增量 == 出现的不同实例数（全新臂不经过 _hit_ctx_acquire，增量 0）",
		d_held == "" and int(reuse.news) == _distinct(ids_u) and int(held.news) == _distinct(ids_h)
		and int(fresh.news) == 0, d_held)


# ══ A3 面板扁平字段对快照原读法 ════════════════════════════════════════
func _a3_read(p_w: WeaponBase, p_t: Node2D) -> Dictionary:
	var ctx := p_w.build_damage_context(p_t)
	var pc: Dictionary = p_w._panel_cache
	return {"base_atk": ctx.base_atk, "crit_rate": ctx.crit_chance, "crit_mult": ctx.crit_mult,
		"entries": ctx.add_entries.duplicate(true), "cache": pc.duplicate(true),
		"flat": [p_w._flat_base_atk, p_w._flat_crit_rate, p_w._flat_crit_mult,
			p_w._flat_entries.duplicate(true)]}


func _a3_ok(p_r: Dictionary) -> bool:
	var cache: Dictionary = p_r.cache
	return float(p_r.base_atk) == float(cache["base_atk"]) \
		and float(p_r.crit_rate) == float(cache["crit_rate"]) \
		and float(p_r.crit_mult) == float(cache["crit_mult"]) \
		and _deep_eq(p_r.entries, cache["add_entries"])


func _a3_flat_ok(p_r: Dictionary) -> bool:
	var cache: Dictionary = p_r.cache
	var flat: Array = p_r.flat
	return float(flat[0]) == float(cache["base_atk"]) and float(flat[1]) == float(cache["crit_rate"]) \
		and float(flat[2]) == float(cache["crit_mult"]) and _deep_eq(flat[3], cache["add_entries"])


func _a3_panel_flat_fields() -> void:
	print("── A3 面板扁平字段对快照原读法（WeaponBase.build_damage_context） ──")
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(SEED)
	var d := WeaponData.new()
	d.id = &"W_QA4_A3"
	d.display_name = "QA4 A3"
	d.form = GameConst.WeaponForm.MELEE
	d.crit_rate = 0.1
	d.crit_dmg = 1.8
	d.hitbox_r = 6.0
	for i in 5:
		var ls := WeaponLevelStats.new()
		ls.base_atk = 10.0 + 5.0 * float(i)
		ls.rof = 8.0
		ls.cd = 0.5
		ls.pierce = 1
		ls.pellets = 1
		d.upgrade_table.append(ls)
	var w := WeaponBase.new()
	w.setup(d, null, {"pipeline": pipe})
	_nodes.append(w)
	var t := _mk_target(7100, CENTER)
	w.attach_trait(load(TRAIT_ATK) as TraitData)
	w.attach_trait(load(TRAIT_CRIT_RATE) as TraitData)
	w.attach_trait(load(TRAIT_CRIT_DMG) as TraitData)
	var r1 := _a3_read(w, t)
	var entries1: Array = r1.entries
	_check("A3 前置：挂三条词条（攻击强化 / 瞄准校准 / 致命一击）后面板四项非默认（base_atk 10≠0、crit_rate 0.18≠0.05、crit_mult 2.1≠2.0、add_entries %d 条）"
			% entries1.size(), float(r1.base_atk) == 10.0 and absf(float(r1.crit_rate) - 0.18) < 1.0e-9
			and absf(float(r1.crit_mult) - 2.1) < 1.0e-9 and entries1.size() == 1, str(r1.cache))
	_check("A3 首次构建（挂词条后）：ctx.base_atk / crit_chance / crit_mult / add_entries == 直接从 _panel_cache 按原键名读出的值",
		_a3_ok(r1), str(r1.cache))
	w.level_up()
	var cleared := w._panel_cache.is_empty()
	var r2 := _a3_read(w, t)
	_check("A3 升一级后 _panel_cache 已清空 → 再构建时快照重建：四项仍 == 重建后的 _panel_cache 直读，base_atk 10 → 15 随等级变化",
		cleared and _a3_ok(r2) and float(r2.base_atk) == 15.0, "cleared=%s %s" % [str(cleared), str(r2.cache)])
	w.attach_trait(load(TRAIT_CRIT_RATE) as TraitData)
	var r3 := _a3_read(w, t)
	_check("A3 再挂一条词条（快照再次重建）：四项 == _panel_cache 直读，crit_rate 0.18 → 0.26 随之变化",
		_a3_ok(r3) and absf(float(r3.crit_rate) - 0.26) < 1.0e-9, str(r3.cache))
	_check("A3 武器四个扁平字段（_flat_base_atk / _flat_crit_rate / _flat_crit_mult / _flat_entries）三次构建后都 == _panel_cache 对应键",
		_a3_flat_ok(r1) and _a3_flat_ok(r2) and _a3_flat_ok(r3), "")
	_free_nodes()


# ══ A4 直线展开臂对 match 循环臂 ══════════════════════════════════════
func _a4_handler(p_specs: Array, p_state: Dictionary) -> RelicHandler:
	var rh := RelicHandler.new()
	rh.rng.seed = RHY_SEED
	_nodes.append(rh)
	for spec in p_specs:
		var sp: Array = spec
		rh.owned.append(_mk_relic(sp[0], sp[1]))
	rh._frenzy_stacks = int(p_state.get("frenzy", 0))
	rh._frenzy_left = 5.0 if rh._frenzy_stacks > 0 else 0.0
	rh._faultless_stacks = int(p_state.get("faultless", 0))
	rh._elite_window_left = float(p_state.get("window", 0.0))
	rh._tithe_paid_wave = bool(p_state.get("tithe", false))
	rh._resonant_stacks = int(p_state.get("resonant", 0))
	rh._resonant_left = 4.0 if rh._resonant_stacks > 0 else 0.0
	rh._mark_target_iid = 0
	rh._mark_steps = 0
	if p_state.has("gold"):
		var pl := GoldStub.new()
		pl.gold = int(p_state["gold"])
		rh.player = pl
		_nodes.append(pl)
	return rh


func _a4_arm(p_unroll: int, p_specs: Array, p_state: Dictionary, p_target: Node2D,
		p_hits: int, p_bounce: int, p_hp_pct: float, p_pre: Array) -> Dictionary:
	RelicHandler.hit_plan_unrolled_override = p_unroll
	var rh := _a4_handler(p_specs, p_state)
	var seed_ref := RandomNumberGenerator.new()
	seed_ref.seed = RHY_SEED
	rh.rng.state = seed_ref.state
	var st0: int = rh.rng.state
	var sigs: Array = []
	var states: Array = []
	for i in p_hits:
		var ctx := DamageContext.make()
		ctx.bounce_count = p_bounce
		ctx.player_hp_pct = p_hp_pct
		for pool in p_pre:
			ctx.mult_pools.append((pool as Dictionary).duplicate(true))
		rh.inject_hit_mult_pools(ctx, p_target)
		sigs.append(_pools_sig(ctx.mult_pools))
		states.append(rh.rng.state)
	return {"sigs": sigs, "states": states, "st0": st0, "seed": rh.rng.seed, "mark": rh._mark_steps}


func _a4_case(p_name: String, p_specs: Array, p_state: Dictionary, p_target: Node2D,
		p_hits: int, p_bounce: int, p_hp_pct: float, p_expect: Array, p_rolls: int,
		p_pre: Array = []) -> void:
	for spec in p_specs:
		_a4_used[spec[0]] = int(_a4_used.get(spec[0], 0)) + 1
	var on := _a4_arm(-1, p_specs, p_state, p_target, p_hits, p_bounce, p_hp_pct, p_pre)
	var off := _a4_arm(0, p_specs, p_state, p_target, p_hits, p_bounce, p_hp_pct, p_pre)
	var same := _deep_eq(on.sigs, off.sigs) and _deep_eq(on.states, off.states) \
		and int(on.mark) == int(off.mark)
	var rolls_ok := true
	for i in p_hits:
		var k1 := _count_rolls(int(on.seed), int(on.st0), int(on.states[i]))
		var k2 := _count_rolls(int(off.seed), int(off.st0), int(off.states[i]))
		if k1 != p_rolls * (i + 1) or k2 != p_rolls * (i + 1):
			rolls_ok = false
	var got := _sig2(on.sigs)
	var got_off := _sig2(off.sigs)
	_check("A4 %s：直线展开臂与 match 循环臂 mult_pools 逐项相同、遗物 rng 终态相同（每次命中掷骰 %d 次）"
			% [p_name, p_rolls],
		same and rolls_ok and _deep_eq(got, got_off) and _sig_eq(_sig2raw(on.sigs), p_expect),
		"展开 %s / 循环 %s / 期望 %s / 终态 %s|%s" % [str(got), str(got_off), str(p_expect),
			str(on.states), str(off.states)])


func _ref_hit_entry_inject(p_e: Variant, p_c: float, p_seen: Dictionary, p_ctx: DamageContext) -> void:
	# 参照（按 relic_handler._hit_entry_inject 的注释直写）：门槛 → 第一次要去重时建 seen → 已有则返 → 记 seen → 入池
	if p_c <= float(p_e.min_c):
		return
	if bool(p_e.dedupe):
		if not p_seen.has(RelicHandler.HIT_SEEN_MARK):
			p_seen[RelicHandler.HIT_SEEN_MARK] = true
			for pool in p_ctx.mult_pools:
				p_seen[pool.get("pool_id", "")] = true
		if p_seen.has(p_e.pool):
			return
	p_seen[p_e.pool] = true
	p_ctx.mult_pools.append({"pool_id": p_e.pool, "source_uid": 0, "contrib": p_c,
		"cap_pool": p_c, "priority": 0})


func _a4_ref_case(p_name: String, p_rh: RelicHandler, p_slot: int, p_c: float,
		p_seen0: Dictionary, p_pools0: Array, p_expect_pools: Array, p_expect_keys: Array) -> void:
	var e: Variant = p_rh._hit_slots[p_slot]
	var ctx_p := DamageContext.make()
	var ctx_r := DamageContext.make()
	for pool in p_pools0:
		ctx_p.mult_pools.append((pool as Dictionary).duplicate(true))
		ctx_r.mult_pools.append((pool as Dictionary).duplicate(true))
	var seen_p: Dictionary = p_seen0.duplicate(true)
	var seen_r: Dictionary = p_seen0.duplicate(true)
	p_rh._hit_entry_inject(e, p_c, seen_p, ctx_p)
	_ref_hit_entry_inject(e, p_c, seen_r, ctx_r)
	var pools_eq := _deep_eq(_pools_sig(ctx_p.mult_pools), _pools_sig(ctx_r.mult_pools))
	var seen_eq := _deep_eq(seen_p, seen_r)
	var keys: Array = seen_p.keys()
	_check("A4 公共尾参照 %s：产品 _hit_entry_inject 与参照对同一组 (e, c, seen, ctx) 的结果相同（池 %s / seen 键 %s）"
			% [p_name, str(p_expect_pools), str(p_expect_keys)],
		pools_eq and seen_eq and _sig_eq(_sig2raw([_pools_sig(ctx_p.mult_pools)]), [p_expect_pools])
		and _same_set(keys, p_expect_keys),
		"产品 池%s seen%s / 参照 池%s seen%s" % [str(_sig2([_pools_sig(ctx_p.mult_pools)])), str(seen_p),
			str(_sig2([_pools_sig(ctx_r.mult_pools)])), str(seen_r)])


func _a4_unrolled_vs_loop() -> void:
	print("── A4 直线展开臂（hit_plan_unrolled_override=-1）对 match 循环臂（=0）：RelicHandler.inject_hit_mult_pools ──")
	var te := _mk_target(7300, CENTER)
	te.tags = GameConst.TAG_ELITE
	te.hp = te.max_hp * 0.5
	var tp := _mk_target(7301, CENTER)
	tp.hp = tp.max_hp * 0.5
	var tf := _mk_target(7302, CENTER)
	tf.tags = GameConst.TAG_ELITE
	var fx := A4_FX
	var st_empty := {}
	_a4_case("ELITE 触发（目标带 TAG_ELITE）", [fx.ELITE], st_empty, te, 1, 0, 1.0, [[[&"elite_dmg", 0.5]]], 0)
	_a4_case("ELITE 门槛不触发（目标无 tag → c=-INF）", [fx.ELITE], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("FRENZY 触发（3 层、窗口内）", [fx.FRENZY], {"frenzy": 3}, tp, 1, 0, 1.0, [[[&"frenzy_dmg", 0.24]]], 0)
	_a4_case("FRENZY 门槛不触发（0 层）", [fx.FRENZY], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("DOUBLE_TAP 触发（chance 1.0）", [fx.TAP], st_empty, tp, 1, 0, 1.0, [[[&"double_tap", 1.2]]], 1)
	_a4_case("DOUBLE_TAP 不触发（chance 0.0，掷骰照旧）", [[&"REL_EF_DOUBLE_TAP", {"chance": 0.0, "mult": 1.2}]],
		st_empty, tp, 1, 0, 1.0, [[]], 1)
	_a4_case("GLASS 直注（bonus 0.4，min_c=-INF）", [fx.GLASS], st_empty, tp, 1, 0, 1.0, [[[&"glass_dmg", 0.4]]], 0)
	_a4_case("GLASS bonus=0 仍入池（contrib 0——直注项不设门槛）", [[&"REL_EF_GLASS", {"bonus": 0.0}]],
		st_empty, tp, 1, 0, 1.0, [[[&"glass_dmg", 0.0]]], 0)
	_a4_case("BOUNCE_MOMENTUM 触发（bounce_count 2、上限 5 层）", [fx.MOMENTUM], st_empty, tp, 1, 2, 1.0,
		[[[&"bounce_dmg", 0.2]]], 0)
	_a4_case("BOUNCE_MOMENTUM 门槛不触发（bounce_count 0）", [fx.MOMENTUM], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("GREED_GOLD 触发（gold 100 / per_gold 20 → 5 档 × 0.05）", [fx.GREED], {"gold": 100}, tp, 1, 0, 1.0,
		[[[&"greed_dmg", 0.25]]], 0)
	_a4_case("GREED_GOLD 门槛不触发（无 player → c=-INF）", [fx.GREED], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("FAULTLESS 触发（2 层）", [fx.FAULTLESS], {"faultless": 2}, tp, 1, 0, 1.0,
		[[[&"faultless_dmg", 0.04]]], 0)
	_a4_case("FAULTLESS 门槛不触发（0 层）", [fx.FAULTLESS], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("VANGUARD 触发（满血）", [fx.VANGUARD], st_empty, tf, 1, 0, 1.0, [[[&"vanguard_dmg", 1.0]]], 0)
	_a4_case("VANGUARD 门槛不触发（非满血）", [fx.VANGUARD], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("CRIMSON_RUSH 触发（player_hp_pct 0.2 < 0.5）", [fx.CRIMSON], st_empty, tp, 1, 0, 0.2,
		[[[&"lowhp_dmg", 0.3]]], 0)
	_a4_case("CRIMSON_RUSH 门槛不触发（player_hp_pct 0.8）", [fx.CRIMSON], st_empty, tp, 1, 0, 0.8, [[]], 0)
	_a4_case("ELITE_WINDOW 触发（窗口剩余 3.0）", [fx.WINDOW], {"window": 3.0}, tp, 1, 0, 1.0,
		[[[&"elite_window_dmg", 0.25]]], 0)
	_a4_case("ELITE_WINDOW 门槛不触发（窗口 0）", [fx.WINDOW], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("FOCUS_MARK 触发（同目标 2 次命中，步进 1 → 2）", [fx.FOCUS], st_empty, tp, 2, 0, 1.0,
		[[[&"focus_dmg", 0.03]], [[&"focus_dmg", 0.06]]], 0)
	_a4_case("FOCUS_MARK step=0 不入池（步进照常累到 2）", [[&"REL_EF_FOCUS_MARK", {"step": 0.0, "cap": 10}]],
		st_empty, tp, 2, 0, 1.0, [[], []], 0)
	_a4_case("BLOOD_TITHE 触发（本波已付费）", [fx.TITHE], {"tithe": true}, tp, 1, 0, 1.0,
		[[[&"tithe_dmg", 0.15]]], 0)
	_a4_case("BLOOD_TITHE 门槛不触发（未付费）", [fx.TITHE], st_empty, tp, 1, 0, 1.0, [[]], 0)
	_a4_case("RESONANT 触发（2 层、窗口内）", [fx.RESONANT], {"resonant": 2}, tp, 1, 0, 1.0,
		[[[&"resonant_dmg", 0.12]]], 0)
	_a4_case("RESONANT 门槛不触发（0 层）", [fx.RESONANT], st_empty, tp, 1, 0, 1.0, [[]], 0)
	var uncovered: Array = []
	for hit_fx in RelicHandler.HIT_FX:
		if not _a4_used.has(hit_fx):
			uncovered.append(hit_fx)
	var fx_extra: Array = []
	for k in fx.keys():
		if not RelicHandler.HIT_FX.has(fx[k][0]):
			fx_extra.append(fx[k][0])
	_check("A4 清单：HIT_FX 的 %d 种命中型遗物每种都至少有一条专属两臂对拍用例（未覆盖 %d 种、夹具里不在 HIT_FX 的 %d 种）"
			% [RelicHandler.HIT_FX.size(), uncovered.size(), fx_extra.size()],
		RelicHandler.HIT_FX.size() == 13 and uncovered.is_empty() and fx_extra.is_empty()
		and _a4_used.size() == 13, "未覆盖 %s / 多余 %s" % [str(uncovered), str(fx_extra)])
	var all_specs: Array = []
	for hit_fx in RelicHandler.HIT_FX:
		for k in fx.keys():
			if fx[k][0] == hit_fx:
				all_specs.append(fx[k])
	var st_all := {"frenzy": 3, "faultless": 2, "window": 3.0, "tithe": true, "resonant": 2, "gold": 100}
	var hit0: Array = [[&"elite_dmg", 0.5], [&"frenzy_dmg", 0.24], [&"double_tap", 1.2], [&"glass_dmg", 0.4],
		[&"bounce_dmg", 0.2], [&"greed_dmg", 0.25], [&"faultless_dmg", 0.04], [&"vanguard_dmg", 1.0],
		[&"lowhp_dmg", 0.3], [&"elite_window_dmg", 0.25], [&"focus_dmg", 0.03], [&"tithe_dmg", 0.15],
		[&"resonant_dmg", 0.12]]
	var hit1: Array = hit0.duplicate(true)
	hit1[10] = [&"focus_dmg", 0.06]
	_a4_case("13 件齐（精英·满血目标、2 次命中，13 池按 HIT_FX 序）", all_specs, st_all, tf, 2, 2, 0.2,
		[hit0, hit1], 1)
	_a4_case("GREED_GOLD 门槛相等（gold 10 → 档数 0 → c=0 ≤ min_c 0，不入池）", [fx.GREED], {"gold": 10},
		tp, 1, 0, 1.0, [[]], 0)
	var pre_fault: Dictionary = {"pool_id": &"faultless_dmg", "source_uid": 0, "contrib": 0.99,
		"cap_pool": 0.99, "priority": 0}
	_a4_case("去重触发：ctx 已有 faultless_dmg → 不重复入池", [fx.FAULTLESS], {"faultless": 2}, tp, 1, 0, 1.0,
		[[[&"faultless_dmg", 0.99]]], 0, [pre_fault])
	var pre_elite: Dictionary = {"pool_id": &"elite_dmg", "source_uid": 0, "contrib": 0.99,
		"cap_pool": 0.99, "priority": 0}
	_a4_case("去重触发：ctx 已有 elite_dmg → 不重复入池", [fx.ELITE], st_empty, te, 1, 0, 1.0,
		[[[&"elite_dmg", 0.99]]], 0, [pre_elite])
	# 公共尾 _hit_entry_inject：两臂共用，对拍测不到——对同一组 (e, c, seen, ctx) 比产品与参照
	var rh_all := _a4_handler(all_specs, st_all)
	rh_all.inject_hit_mult_pools(DamageContext.make(), tf)
	var vuln: Dictionary = {"pool_id": &"vuln", "source_uid": 0, "contrib": 0.25, "cap_pool": 0.25, "priority": 0}
	var fault_pool: Dictionary = {"pool_id": &"faultless_dmg", "source_uid": 0, "contrib": 0.99,
		"cap_pool": 0.99, "priority": 0}
	var mark := RelicHandler.HIT_SEEN_MARK
	# seen 初值的键是 HIT_SEEN_MARK（int -1），不能写字面量 {mark: true}——那会把标识符当成键名 &"mark"
	var seen6: Dictionary = {}
	seen6[mark] = true
	seen6[&"faultless_dmg"] = true
	_a4_ref_case("① 门槛不触发（FRENZY 项，c=-INF）", rh_all, 1, -INF, {}, [], [], [])
	_a4_ref_case("② 门槛相等（FRENZY 项，c=0=min_c）", rh_all, 1, 0.0, {}, [], [], [])
	_a4_ref_case("③ 无去重项入池（FRENZY 项，c=0.24）", rh_all, 1, 0.24, {}, [],
		[[&"frenzy_dmg", 0.24]], [&"frenzy_dmg"])
	_a4_ref_case("④ 去重项首次（seen 空，ctx 已有 vuln → 建 seen）", rh_all, 6, 0.04, {}, [vuln],
		[[&"vuln", 0.25], [&"faultless_dmg", 0.04]], [mark, &"faultless_dmg", &"vuln"])
	_a4_ref_case("⑤ 去重命中（ctx 已有同名池）", rh_all, 6, 0.04, {}, [fault_pool],
		[[&"faultless_dmg", 0.99]], [mark, &"faultless_dmg"])
	_a4_ref_case("⑥ 去重项同一次调用里第二次（seen 已建并含该池名）", rh_all, 6, 0.04,
		seen6, [], [], [mark, &"faultless_dmg"])
	_a4_ref_case("⑦ 直注项 c=0（GLASS 项，min_c=-INF）", rh_all, 3, 0.0, {}, [], [[&"glass_dmg", 0.0]], [&"glass_dmg"])
	RelicHandler.hit_plan_unrolled_override = -1
	_free_nodes()


# ══ A5 命中型清单随遗物增删重建 ════════════════════════════════════════
func _a5_inject(p_rh: RelicHandler, p_t: Node2D) -> Array:
	var ctx := DamageContext.make()
	p_rh.inject_hit_mult_pools(ctx, p_t)
	var one: Array = _sig2raw([_pools_sig(ctx.mult_pools)])
	return one[0]


func _a5_hit_plan_rebuild() -> void:
	print("── A5 命中型清单随遗物增删重建（_hit_slots.size() != HIT_FX.size() or _hit_plan_hash != owned.hash()） ──")
	var rh := RelicHandler.new()
	rh.rng.seed = RHY_SEED
	_nodes.append(rh)
	var t := _mk_target(7200, CENTER)
	t.tags = GameConst.TAG_ELITE
	RelicHandler.hit_plan_unrolled_override = -1
	var n_fx: int = RelicHandler.HIT_FX.size()
	var s0 := _a5_inject(rh, t)
	_check("A5 无命中型遗物：首次注入即建清单（_hit_slots %d == HIT_FX %d、_hit_plan 空），不注入任何池"
			% [rh._hit_slots.size(), n_fx], rh._hit_slots.size() == n_fx and rh._hit_plan.is_empty()
			and (s0 as Array).is_empty(), str(s0))
	rh.owned.append(_mk_relic(&"REL_EF_ELITE_DMG", {"tags": [1], "mult": 1.5, "pool": "elite_dmg"}))
	var s1 := _a5_inject(rh, t)
	_check("A5 运行中拿到 ELITE：下一次注入生效（elite_dmg 0.5），_hit_slots[0] 非空、_hit_plan 1 项、指纹 == owned.hash()",
		_rows_eq(s1, [[&"elite_dmg", 0.5]]) and rh._hit_slots[0] != null and rh._hit_plan.size() == 1
		and rh._hit_plan_hash == rh.owned.hash(), str(s1))
	rh.owned.append(_mk_relic(&"REL_EF_KILL_FRENZY", {"per_stack": 0.08}))
	rh._frenzy_stacks = 3
	rh._frenzy_left = 5.0
	var s2 := _a5_inject(rh, t)
	_check("A5 再拿到 FRENZY：两项都注入（elite_dmg 0.5、frenzy_dmg 0.24），_hit_plan 2 项",
		_rows_eq(s2, [[&"elite_dmg", 0.5], [&"frenzy_dmg", 0.24]]) and rh._hit_plan.size() == 2, str(s2))
	rh.owned.remove_at(0)
	var s3 := _a5_inject(rh, t)
	var slot1: Variant = rh._hit_slots[1]
	_check("A5 失去 ELITE：下一次注入不再有 elite_dmg、frenzy_dmg 仍在；_hit_slots[0] 为空、_hit_slots.size() == HIT_FX.size()",
		_rows_eq(s3, [[&"frenzy_dmg", 0.24]]) and rh._hit_slots[0] == null and rh._hit_slots.size() == n_fx,
		str(s3))
	var stable := true
	var hash_ok := true
	for i in 6:
		if not _deep_eq(_a5_inject(rh, t), s3):
			stable = false
		if rh._hit_plan_hash != rh.owned.hash():
			hash_ok = false
	_check("A5 遗物不变时重复调用稳定：再注入 6 次结果逐项相同，清单不重建（_hit_slots[1] 仍是同一个条目对象）",
		stable and hash_ok and rh._hit_slots[1] == slot1, "")
	rh.owned[0] = _mk_relic(&"REL_EF_KILL_FRENZY", {"per_stack": 0.2})
	var s5 := _a5_inject(rh, t)
	_check("A5 同 effect_id 换参数（per_stack 0.08 → 0.2）：指纹变 → 清单重建（新条目对象），贡献 0.24 → 0.6",
		_rows_eq(s5, [[&"frenzy_dmg", 0.6]]) and rh._hit_slots[1] != slot1, str(s5))
	_free_nodes()


# ══ A6 派发清单按 traits.size() 守卫重建 ════════════════════════════════
func _a6_data(p_id: StringName, p_pool: int, p_hooks: Array[int], p_proc: float) -> TraitData:
	var d := TraitData.new()
	d.id = p_id
	d.pool = p_pool
	d.pool_id = p_id
	d.effect_id = SPY_ID
	d.event_hooks = p_hooks
	d.proc_chance = p_proc
	d.value = 1.0
	return d


func _a6_stack() -> TraitStack:
	# 五类词条，挂载序固定：多重池 / 无钩 / 只挂 ON_TICK 且 proc=1 / 只挂 ON_TICK 且 proc<1 / 监听 ON_HIT
	var ts := TraitStack.new()
	ts.attach(_a6_data(&"T_MULT", GameConst.PoolClass.MULT, [GameConst.TraitEvent.ON_HIT], 1.0))
	ts.attach(_a6_data(&"T_NOHOOK", GameConst.PoolClass.ADD, [], 1.0))
	ts.attach(_a6_data(&"T_OTHER1", GameConst.PoolClass.ADD, [GameConst.TraitEvent.ON_TICK], 1.0))
	ts.attach(_a6_data(&"T_OTHER05", GameConst.PoolClass.ADD, [GameConst.TraitEvent.ON_TICK], 0.5))
	ts.attach(_a6_data(&"T_LISTEN", GameConst.PoolClass.ADD, [GameConst.TraitEvent.ON_HIT], 1.0))
	return ts


func _a6_run(p_arm: int) -> Array:
	TraitStack.dispatch_list_override = p_arm
	var spy := SpyEffect.new()
	spy.snap_cb = _tctx_snap
	TraitEffect._custom[SPY_ID] = spy
	var ts := _a6_stack()
	var out: Array = []
	var frame := 300
	for step in 5:
		if step == 2:
			var tb := TraitBase.new()
			tb.setup(_a6_data(&"T_MULT_LATE", GameConst.PoolClass.MULT, [GameConst.TraitEvent.ON_HIT], 1.0))
			ts.traits.append(tb)                # 绕过 attach 直改源数组
		elif step == 3:
			ts.traits.remove_at(ts.traits.size() - 1)
		elif step == 4:
			var tb2 := TraitBase.new()
			tb2.setup(_a6_data(&"T_LISTEN2", GameConst.PoolClass.ADD, [GameConst.TraitEvent.ON_HIT], 1.0))
			ts.traits.append(tb2)               # 绕过 attach 直改源数组
		var ent_before: Variant = ts._dispatch_lists.get(GameConst.TraitEvent.ON_HIT)
		var ids: Array = []
		if p_arm != 0:
			for m in ts._dispatch_list_for(GameConst.TraitEvent.ON_HIT):
				ids.append(m.data.id)
		var ent_after: Variant = ts._dispatch_lists.get(GameConst.TraitEvent.ON_HIT)
		var rebuilt: bool = ent_before == null or not is_same(ent_before, ent_after)
		var rng0: Array = []
		for m in ts.traits:
			rng0.append(m.proc_rng.state)
		spy.calls.clear()
		frame += 1
		GameConfig.frame_stamp = frame
		ts.dispatch(GameConst.TraitEvent.ON_HIT, TraitContext.new())
		var calls: Array = []
		for c in spy.calls:
			calls.append(c[0])
		var eff: Array = []                    # 遍历臂实际走到掷骰/触发的词条 = spy 触发 ∪ proc_rng 被消费
		var states: Array = []
		var i := 0
		for m in ts.traits:
			var rolled: bool = m.proc_rng.state != rng0[i]
			var handled: bool = calls.has(m.data.id)
			states.append([m.data.id, m.frame_triggered, m._last_trigger_frame, m.proc_rng.state,
				m.in_dispatch])
			if handled or rolled:
				eff.append(m.data.id)
			i += 1
		out.append({"n": ts.traits.size(), "ids": ids, "eff": eff, "rebuilt": rebuilt,
			"calls": calls, "states": states})
	return out


func _a6_dispatch_list_guard() -> void:
	print("── A6 派发清单按 traits.size() 守卫重建（绕过 attach 直改 traits） ──")
	var lst := _a6_run(-1)
	var trav := _a6_run(0)
	var base_ids: Array = [&"T_OTHER05", &"T_LISTEN"]
	var ok := lst.size() == 5 and trav.size() == 5
	for s in 5:
		var a: Dictionary = lst[s]
		var b: Dictionary = trav[s]
		var arms_eq: bool = _deep_eq(a.calls, b.calls) and _deep_eq(a.states, b.states)
		var same_eff: bool = _deep_eq(a.eff, b.eff)
		if not arms_eq or not same_eff:
			ok = false
	_check("A6 两臂派发结果相同：清单臂与遍历臂的 spy 触发序列、逐词条状态（frame_triggered/_last_trigger_frame/proc_rng 终态）5 个步骤逐项相同",
		ok, "")
	var a0: Dictionary = lst[0]
	var b0: Dictionary = trav[0]
	_check("A6 基线：清单 == 遍历臂实际走到掷骰/触发的词条（[T_OTHER05, T_LISTEN]），n == traits.size() == 5",
		_deep_eq(a0.ids, base_ids) and _deep_eq(a0.eff, base_ids) and _deep_eq(b0.eff, base_ids)
		and int(a0.n) == 5, "%s / %s" % [str(a0.ids), str(a0.eff)])
	var a1: Dictionary = lst[1]
	_check("A6 遗物面不变（无改动再取）：清单不重建，内容不变", not bool(a1.rebuilt) and _deep_eq(a1.ids, base_ids), "")
	var a2: Dictionary = lst[2]
	var b2: Dictionary = trav[2]
	_check("A6 直接 traits.append 一条 MULT 词条后：清单按 traits.size() 守卫重建（n 5 → 6），内容不含 MULT、== 遍历臂筛选结果",
		bool(a2.rebuilt) and int(a2.n) == 6 and _deep_eq(a2.ids, base_ids) and _deep_eq(a2.eff, base_ids)
		and _deep_eq(b2.eff, base_ids), "%s / %s" % [str(a2.ids), str(a2.eff)])
	var a3: Dictionary = lst[3]
	_check("A6 再 remove_at 后：再次重建（n 6 → 5），内容回到基线", bool(a3.rebuilt) and int(a3.n) == 5
		and _deep_eq(a3.ids, base_ids), str(a3.ids))
	var a4: Dictionary = lst[4]
	var with_late: Array = [&"T_OTHER05", &"T_LISTEN", &"T_LISTEN2"]
	_check("A6 直接 traits.append 一条监听 ON_HIT 的词条后：重建（n 6），清单含新词条且派发真的到达它（spy 序列含 T_LISTEN2）",
		bool(a4.rebuilt) and int(a4.n) == 6 and _deep_eq(a4.ids, with_late) and _deep_eq(a4.eff, with_late)
		and (a4.calls as Array).has(&"T_LISTEN2"), "%s / %s" % [str(a4.ids), str(a4.calls)])
	TraitStack.dispatch_list_override = -1


# ══ C1 派发循环内的同步结算结果在派发末尾被丢（复现既有现象，未修） ══════
var _c1_pipe: DamagePipeline = null
var _c1_direct: bool = false                 # 派发回调内：true 走 resolve_direct（直结）/ false 走 resolve（开态入队）
var _c1_bs: Array = []
var _c1_a_src: Dictionary = {}
var _c1_nested: int = 0
var _c1_run: int = 0


func _c1_nested_cb(p_r: DamageResult) -> void:
	# 订阅者一：收到 A 目标的事件，就地对 B 目标再结算一次（等价「击杀 → 遗物范围伤害 → pipe.resolve」）
	if _c1_pipe == null or p_r == null:
		return
	var k: int = int(_c1_a_src.get(p_r.source_uid, -1))
	if k < 0:
		return
	var tb: Enemy = _c1_bs[k]
	var ctx := DamageContext.make()
	ctx.source_uid = 60000 + k
	ctx.target = tb
	ctx.target_uid = tb.uid
	ctx.frame_stamp = GameConfig.frame_stamp
	ctx.base_atk = 2.0
	ctx.crit_chance = 0.0
	ctx.pos = tb.position
	if _c1_direct:
		_c1_pipe.resolve_direct(ctx, DamagePipeline.SOURCE_PROJECTILE)
	else:
		_c1_pipe.resolve(ctx, DamagePipeline.SOURCE_OTHER, false)
	_c1_nested += 1


func _c1_arm(p_open: bool, p_nested_direct: bool, p_a_direct: bool, p_n: int) -> Dictionary:
	DamagePipeline.queue_override = 1 if p_open else 0
	DamagePipeline.settle_budget_override = 4096 if p_open else -2
	DamagePipeline.time_gate_override = 0 if p_open else -1
	DamagePipeline.landing_cap_override = 32 if p_open else -1
	DamagePipeline.stale_force_cap = 32 if p_open else -1
	DamagePipeline.pending_hard_cap_override = -1
	var cap: int = DamagePipeline.dispatch_frame_cap_now()
	if p_open:
		cap += DamagePipeline.landing_cap_now() + DamagePipeline.stale_force_cap_now()
	var pipe := DamagePipeline.new()
	pipe.set_rng_seed(SEED)
	_c1_pipe = pipe
	_c1_direct = p_nested_direct
	_c1_bs.clear()
	_c1_a_src.clear()
	_c1_nested = 0
	var tas: Array = []
	for k in p_n:
		tas.append(_mk_target(20000 + k, CENTER + Vector2(float(k) * 0.5, 0.0)))
		_c1_bs.append(_mk_target(30000 + k, CENTER + Vector2(float(k) * 0.5, 50.0)))
		_c1_a_src[50000 + k] = k
	var f := 900 + _c1_run * 1000               # 每次运行独立帧段
	_c1_run += 1
	GameConfig.frame_stamp = f
	pipe.begin_frame(f, true)
	EventBus.end_frame()                       # 清本帧派发计数：整套用例跑在同一进程帧里，否则累计过风暴告警线
	_ledger.clear()
	var def0: int = DebugStats.get_counter(&"dispatch_deferred")
	EventBus.damage_resolved.connect(_c1_nested_cb)
	EventBus.damage_resolved.connect(_on_damage_resolved)
	for k in p_n:
		var ta: Enemy = tas[k]
		var ctx := DamageContext.make()
		ctx.source_uid = 50000 + k
		ctx.target = ta
		ctx.target_uid = ta.uid
		ctx.frame_stamp = f
		ctx.base_atk = 1.0
		ctx.crit_chance = 0.0
		ctx.pos = ta.position
		if p_a_direct:
			pipe.resolve_direct(ctx, DamagePipeline.SOURCE_OTHER)
		else:
			pipe.resolve(ctx)
	var depth0: int = pipe.queue_depth()
	var steps := 0
	if p_open:
		while steps < 400:
			# 一步一冲刷：帧号逐步推进（开态派发帽 = 32 + 32 + 48 = 112 < EventBus 风暴告警线 128）
			GameConfig.frame_stamp = f + steps
			pipe.begin_frame(GameConfig.frame_stamp, true)
			pipe.flush_queue()
			pipe.dispatch_resolved_frame()
			EventBus.end_frame()               # 一步一清派发计数（同 GameLoop 帧末）
			steps += 1
			if pipe.queue_depth() == 0 and pipe._resolved_queue.is_empty():
				break
	else:
		while steps < 8:
			pipe.dispatch_resolved_frame()
			steps += 1
			if pipe._resolved_queue.is_empty():
				break
	var ev_a := 0
	var ev_b := 0
	for row in _ledger:
		if int(row[1]) >= 60000:
			ev_b += 1
		elif int(row[1]) >= 50000:
			ev_a += 1
	var b_hit := 0
	for b in _c1_bs:
		if (b as StubTarget).take_calls > 0:
			b_hit += 1
	var out := {"cap": cap, "n": p_n, "depth0": depth0, "nested": _c1_nested, "ev_a": ev_a,
		"ev_b": ev_b, "b_hit": b_hit, "left": pipe._resolved_queue.size(), "steps": steps,
		"qleft": pipe.queue_depth(),
		"deferred": DebugStats.get_counter(&"dispatch_deferred") - def0}
	EventBus.damage_resolved.disconnect(_c1_nested_cb)
	EventBus.damage_resolved.disconnect(_on_damage_resolved)
	_c1_pipe = null
	_free_nodes()
	return out


func _c1_nested_settle_events() -> void:
	print("── C1 派发循环内的同步结算结果在 dispatch_resolved_frame() 末尾被丢（复现既有现象，未修） ──")
	DamagePipeline.queue_override = 0
	DamagePipeline.settle_budget_override = -2
	DamagePipeline.time_gate_override = -1
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	var cap_closed: int = DamagePipeline.dispatch_frame_cap_now()
	var small: int = cap_closed - 1
	var big: int = cap_closed + 12
	DamagePipeline.queue_override = 1
	DamagePipeline.settle_budget_override = 4096
	DamagePipeline.landing_cap_override = 32
	DamagePipeline.stale_force_cap = 32
	var cap_open: int = DamagePipeline.dispatch_frame_cap_now() + DamagePipeline.landing_cap_now() \
		+ DamagePipeline.stale_force_cap_now()
	var big_open: int = cap_open + 12
	var direct_open: int = cap_open + 24
	var c1 := _c1_arm(false, false, false, small)
	_check("C1 关态·事件数 < 派发帽（%d < %d）：A 事件 %d/%d 发出；派发回调内同步结算的 B 事件丢失 %d/%d【复现既有现象·未修】"
			% [small, int(c1.cap), c1.ev_a, small, int(c1.nested) - c1.ev_b, small],
		c1.ev_a == small and int(c1.nested) == small and c1.ev_b == 0 and int(c1.left) == 0
		and int(c1.steps) == 1, str(c1))
	var c2 := _c1_arm(false, false, false, big)
	_check("C1 关态·事件数 ≥ 派发帽（%d ≥ %d）：A 事件 %d/%d 分 %d 步发完（顺延计数 +%d）；B 事件丢失 %d/%d【复现既有现象·未修】"
			% [big, int(c2.cap), c2.ev_a, big, int(c2.steps), int(c2.deferred),
			int(c2.nested) - c2.ev_b, big],
		c2.ev_a == big and int(c2.nested) == big and c2.ev_b == 0 and int(c2.left) == 0
		and int(c2.steps) == 2 and int(c2.deferred) == big - cap_closed, str(c2))
	_check("C1 关态：丢的是事件不是伤害——B 目标伤害已落血（take_result %d/%d、%d/%d），结果也已不在派发队里（队长 %d、%d：是清除不是顺延）"
			% [c1.b_hit, small, c2.b_hit, big, int(c1.left), int(c2.left)],
		c1.b_hit == small and c2.b_hit == big, str([c1.b_hit, c2.b_hit]))
	var o1 := _c1_arm(true, false, false, small)
	_check("C1 开态·回调内 resolve 入队·事件数 < 派发帽（%d < %d）：回调内结算的条目后续冲刷落地并发出，B 事件 %d/%d 不丢"
			% [small, int(o1.cap), o1.ev_b, small],
		o1.ev_b == small and o1.ev_a == small and int(o1.left) == 0 and int(o1.qleft) == 0, str(o1))
	var o2 := _c1_arm(true, false, false, big_open)
	_check("C1 开态·回调内 resolve 入队·事件数 ≥ 派发帽（%d ≥ %d）：B 事件 %d/%d 不丢（A %d/%d）"
			% [big_open, int(o2.cap), o2.ev_b, big_open, o2.ev_a, big_open],
		o2.ev_b == big_open and o2.ev_a == big_open and int(o2.left) == 0 and int(o2.qleft) == 0, str(o2))
	var d1 := _c1_arm(true, true, false, small)
	_check("C1 开态·回调内直结 resolve_direct·事件数 < 派发帽（%d < %d）：B 事件丢失 %d/%d（直结结果进派发队尾，同样被清）【复现既有现象·未修】"
			% [small, int(d1.cap), int(d1.nested) - d1.ev_b, small],
		d1.ev_a == small and int(d1.nested) == small and d1.ev_b == 0 and int(d1.left) == 0, str(d1))
	var d2 := _c1_arm(true, true, true, direct_open)
	_check("C1 开态·回调内直结·A 也走直结·事件数 ≥ 派发帽（%d ≥ %d）：A %d/%d 分 2 步发完（顺延 +%d），B 事件丢失 %d/%d（第一步前移后截断、第二步清除）【复现既有现象·未修】"
			% [direct_open, int(d2.cap), d2.ev_a, direct_open, int(d2.deferred),
			int(d2.nested) - d2.ev_b, direct_open],
		d2.ev_a == direct_open and int(d2.nested) == direct_open and d2.ev_b == 0 and int(d2.left) == 0
		and int(d2.steps) == 2 and int(d2.deferred) == direct_open - cap_open, str(d2))
	_check("C1 六次运行里派发回调都真的执行了（嵌套结算次数 == A 事件数 == N），且六次 B 目标伤害都已落血（%d/%d）"
			% [o2.b_hit, big_open],
		int(c1.nested) == small and int(c2.nested) == big and int(o1.nested) == small
		and int(o2.nested) == big_open and int(d1.nested) == small and int(d2.nested) == direct_open
		and o1.b_hit == small and o2.b_hit == big_open and d1.b_hit == small and d2.b_hit == direct_open, "")


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"flat": ProjectileBase.hit_ctx_flat_override, "kblast": ProjectileBase.kill_blast_direct,
		"ctx_reuse": DamagePipeline.CTX_REUSE, "qcache": DamagePipeline.queue_cache_override,
		"cache_chk": DamagePipeline.queue_cache_check,
		"budget": DamagePipeline.settle_budget_override, "time_gate": DamagePipeline.time_gate_override,
		"cap": DamagePipeline.landing_cap_override, "qov": DamagePipeline.queue_override,
		"stale": DamagePipeline.stale_force_cap, "hard": DamagePipeline.pending_hard_cap_override,
		"arc_reuse": ArcSlash.ctx_reuse_override, "hit_plan": RelicHandler.hit_plan,
		"unroll": RelicHandler.hit_plan_unrolled_override, "dlist": TraitStack.dispatch_list_override,
		"frame": GameConfig.frame_stamp, "gseed": randi(), "uidc": GameConst._uid_counter}
	PerfGovernor.set_process(false)
	_z1_comparator_selfcheck()
	_a1_flat_vs_reset()
	_a2_reuse_vs_fresh()
	_a3_panel_flat_fields()
	_a4_unrolled_vs_loop()
	_a5_hit_plan_rebuild()
	_a6_dispatch_list_guard()
	_c1_nested_settle_events()
	_restore_statics()
	_check("Z9 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
			% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_completed = true


func _restore_statics() -> void:
	ProjectileBase.hit_ctx_flat_override = int(_saved.flat)
	ProjectileBase.kill_blast_direct = int(_saved.kblast)
	DamagePipeline.CTX_REUSE = bool(_saved.ctx_reuse)
	DamagePipeline.queue_cache_override = int(_saved.qcache)
	DamagePipeline.queue_cache_check = bool(_saved.cache_chk)
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.time_gate_override = int(_saved.time_gate)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.pending_hard_cap_override = int(_saved.hard)
	ArcSlash.ctx_reuse_override = int(_saved.arc_reuse)
	RelicHandler.hit_plan = bool(_saved.hit_plan)
	RelicHandler.hit_plan_unrolled_override = int(_saved.unroll)
	TraitStack.dispatch_list_override = int(_saved.dlist)
	TraitEffect._custom.erase(SPY_ID)
	GameConfig.frame_stamp = int(_saved.frame)
	GameConst._uid_counter = int(_saved.uidc)
	seed(int(_saved.gseed))
