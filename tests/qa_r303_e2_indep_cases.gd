# tests/qa_r303_e2_indep_cases.gd
# R303 E2 独立测试用例体（与实施方 qa_r303_e2_slash_fast 相互独立的第二套）：
# A 整局两臂对拍：真局 GameLoop 固定步驱动，override=0 / =1 两臂逐帧快照逐位比（含台架确定性门——
#   同一臂跑两次先比一致）；B 三个盲区：同一步内宿主被命中链改动（挪宿主 / 翻水晶）、命中链中途
#   重铺刀窗池与换本件槽、词条世代跑动中变化；C write_window 与 6 次 write 单独对拍（2200 组 + 边界）；
#   D 窗全程与窗末（含 window_left 恰等于 p_game_delta 的一步）；E 配置矩阵；F 步内常量缓存；
#   G 回滚开关三态路由（探针计数）；H 原函数 tick/_pose_write/window_pose/write 数值锚。
# 台架钉法（任务书列出的确定性来源）：DamagePipeline.time_gate_override=0（时间闸关）；
#   SfxBank.I._players 清空（play 直接返回，不耗全局随机数）；全局 RNG 每步重锚；relic_handler.rng
#   钉种子；烘焙走 bake_provider_override 桩且 pending 清零后才开跑；档位/质量/平台设置逐臂重钉；
#   W9 首遇卡预先 mark_first_met（防 add_weapon 的 first_encounter 卡只在第一臂触发）。
extends RefCounted

const MeleeBake := preload("res://scripts/render/melee_bake.gd")
const MeleeLayer := preload("res://scripts/render/melee_batch_layer.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const A_STEPS := 620
const A_GLOBAL_SEED := 31221107
const A_DAILY_SEED := 312912
const A_FRAME0 := 412000
const A_UID0 := 8800
const C_GROUPS := 2200
const CHILD_PRE := 24
const CENTER := Vector2(430.0, 530.0)
const E_STEPS := 72
const GUARD_KEYS: Array = [&"damage.settle_deferred", &"damage.time_gate_stops",
	&"damage.direct_settles", &"damage.settle_flush", &"damage.dropped_dupe",
	&"damage.dropped_dead", &"damage.dropped_invalid", &"damage.dispatch_deferred",
	&"damage.dispatch_stale_drop", &"arc_query_n", &"arc_slash_hit", &"bullet_parry",
	&"bullet_nullified"]


class StubProvider extends RefCounted:
	var tex: ImageTexture

	func _init() -> void:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		tex = ImageTexture.create_from_image(img)

	func feed(_p_key: String) -> Texture2D:
		return tex


class StubBulletGrid extends SpaceGrid:
	# 空弹场替身：只记被查询次数（消弹路径两臂的调用次数须一致）
	var calls: int = 0

	func is_empty() -> bool:
		return true

	func query_arc(_p_pos: Vector2, _p_radius: float, _p_dir: float, _p_half: float) -> Array[Node2D]:
		calls += 1
		return []

	func query_circle(_p_pos: Vector2, _p_radius: float) -> Array[Node2D]:
		calls += 1
		return []


class StubEnemy extends Enemy:
	# 命中链钩子：第 fire_hit 次 take_result 时执行 hook 一次（盲区 B1/B2 的宿主改动注入点）；
	# hp 大血包不死
	var hook: Callable = Callable()
	var fire_hit: int = 2
	var hits: int = 0

	func take_result(p_r: DamageResult) -> void:
		hits += 1
		if hits == fire_hit and hook.is_valid():
			var fn: Callable = hook
			hook = Callable()
			fn.call()
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


class StubPipe extends RefCounted:
	# 透传桩（weapon.damage_pipeline 非 DamagePipeline 时 _slash_hit 走 call("resolve") + take_result）
	func resolve(p_ctx: DamageContext) -> DamageResult:
		var r := DamageResult.new()
		if p_ctx != null and p_ctx.target != null:
			r.target_uid = p_ctx.target.uid
		r.final_value = 1.0
		r.is_crit = false
		return r


class ProbeSlash extends ArcSlash:
	# tick_n = 直接走 tick；fast_n = 进 _tick_fast；fall_n = 其中前置判断转回 tick；
	# nullify_n / last_chance = _nullify_enemy_bullets 的次数与入参
	var tick_n: int = 0
	var fast_n: int = 0
	var fall_n: int = 0
	var nullify_n: int = 0
	var last_chance: float = -1.0
	var last_center := Vector2.ZERO
	var in_fast: bool = false

	func tick(p_game_delta: float, p_center: Vector2) -> void:
		if in_fast:
			fall_n += 1
		tick_n += 1
		super(p_game_delta, p_center)

	func _tick_fast(p_game_delta: float, p_center: Vector2, p_inv_xform: Transform2D,
			p_trim: bool, p_quality: int, p_crystal: bool) -> void:
		fast_n += 1
		in_fast = true
		super(p_game_delta, p_center, p_inv_xform, p_trim, p_quality, p_crystal)
		in_fast = false

	func _nullify_enemy_bullets(p_center: Vector2, p_chance: float) -> void:
		nullify_n += 1
		last_chance = p_chance
		last_center = p_center
		super(p_center, p_chance)


class Fixture extends RefCounted:
	var holder: Node2D = null
	var troot: Node2D = null
	var w: OrbitWeapon = null
	var grid: SpaceGrid = null
	var bgrid: StubBulletGrid = null
	var slots: Array = []
	var packs: Array = []                     # 各本体槽首开窗时的 _baked_set
	var elem_tb: TraitBase = null             # elem 词条（crystal_off 钩子用）
	var ov: int = 0

	func all_slashes() -> Array:
		var out: Array = []
		for s in w._slash_pool:
			if s != null and is_instance_valid(s):
				out.append(s)
				_flat(s, out)
		return out

	func _flat(p_s: ArcSlash, p_out: Array) -> void:
		for c in p_s._child_slashes:
			if c != null and is_instance_valid(c):
				p_out.append(c)
				_flat(c, p_out)


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _completed: bool = false
var _saved: Dictionary = {}
var _prov: StubProvider = null
var _fixtures: Array = []
var _dmg_ledger: Array = []               # [step, source_uid, target_uid, final_value, is_crit]
var _dth_ledger: Array = []               # [step, uid]
var _dmg_step: int = 0
var _a_w9ok: bool = false
var _a_baked_n: int = 0
var _a_open_n: int = 0
var _a_counters_prev: Dictionary = {}


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func _check(p_name: String, p_ok: bool, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _wait(p_frames: int) -> void:
	for i in range(p_frames):
		await tree.process_frame


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(770001)
	_save_statics()
	_prov = StubProvider.new()
	MeleeBake.reset_for_tests()
	Meta.mark_first_met(&"W_W9_arc_slash")     # 防 add_weapon 的首遇卡只在第一臂触发
	_check("0 默认 tick_fast_override == -1（自动即开）且 tick_fast_on() 为真",
		ArcSlash.tick_fast_override == -1 and ArcSlash.tick_fast_on(), str(ArcSlash.tick_fast_override))
	await _a_sec()
	await _c_sec()
	await _h_sec()
	await _d_sec()
	await _g_sec()
	await _e_sec()
	await _b_sec()
	await _f_sec()
	await _cleanup()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 静态量存取（收尾整表还原） ─────────────────────────────────────
func _save_statics() -> void:
	_saved = {
		"ov": ArcSlash.tick_fast_override, "ff": ArcSlash._fast_frame,
		"ft": ArcSlash._fast_trim, "fq": ArcSlash._fast_quality,
		"pool": ArcSlash.child_slot_pool_enabled, "host": ArcSlash.host_pool_override,
		"cap": ArcSlash.child_slot_max_override, "empty": ArcSlash.bullet_empty_early_out,
		"judge": ArcSlash.judge_skip_override, "deepcut": ArcSlash.deep_cut_override,
		"share": ArcSlash.cascade_share_override, "ctx": ArcSlash.ctx_reuse_override,
		"dup": ArcSlash.dup_hit_skip, "mobile": GameConfig.mobile_override,
		"frame": GameConfig.frame_stamp, "uid": GameConst._uid_counter,
		"boost": PerfGovernor.boost_override, "tier": PerfGovernor.load_tier_override,
		"mode": PerfGovernor.mode_override, "deep_ov": PerfGovernor.deep_override,
		"latch": PerfGovernor.deep_active(), "gate": DamagePipeline.time_gate_override,
		"budget": DamagePipeline.settle_budget_override, "lcap": DamagePipeline.landing_cap_override,
		"scap": DamagePipeline.stale_force_cap,
		"bake": MeleeBake.bake_override, "first": MeleeBake.in_battle_first_bake,
		"frames_n": MeleeBake.battle_bake_frames, "gap": MeleeBake.upload_gap_msec,
		"meta": Meta._settings.duplicate(),
	}


func _restore_statics() -> void:
	ArcSlash.tick_fast_override = int(_saved["ov"])
	ArcSlash._fast_frame = int(_saved["ff"])
	ArcSlash._fast_trim = bool(_saved["ft"])
	ArcSlash._fast_quality = int(_saved["fq"])
	ArcSlash.child_slot_pool_enabled = bool(_saved["pool"])
	ArcSlash.host_pool_override = int(_saved["host"])
	ArcSlash.child_slot_max_override = int(_saved["cap"])
	ArcSlash.bullet_empty_early_out = bool(_saved["empty"])
	ArcSlash.judge_skip_override = int(_saved["judge"])
	ArcSlash.deep_cut_override = int(_saved["deepcut"])
	ArcSlash.cascade_share_override = int(_saved["share"])
	ArcSlash.ctx_reuse_override = int(_saved["ctx"])
	ArcSlash.dup_hit_skip = int(_saved["dup"])
	GameConfig.mobile_override = int(_saved["mobile"])
	GameConfig.frame_stamp = int(_saved["frame"])
	GameConst._uid_counter = int(_saved["uid"])
	PerfGovernor.boost_override = int(_saved["boost"])
	PerfGovernor.load_tier_override = int(_saved["tier"])
	PerfGovernor.mode_override = int(_saved["mode"])
	PerfGovernor.deep_override = int(_saved["deep_ov"])
	PerfGovernor.set_deep_active(bool(_saved["latch"]))
	DamagePipeline.time_gate_override = int(_saved["gate"])
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.landing_cap_override = int(_saved["lcap"])
	DamagePipeline.stale_force_cap = int(_saved["scap"])
	MeleeBake.bake_override = int(_saved["bake"])
	MeleeBake.in_battle_first_bake = bool(_saved["first"])
	MeleeBake.battle_bake_frames = int(_saved["frames_n"])
	MeleeBake.upload_gap_msec = int(_saved["gap"])
	MeleeBake.bake_provider_override = Callable()
	MeleeBake.state_provider_override = Callable()
	Meta._settings = (_saved["meta"] as Dictionary).duplicate()
	Meta._save()


func _cleanup() -> void:
	_free_worlds()
	_restore_statics()
	await _wait(2)


# ── 夹具 ──────────────────────────────────────────────────────────
func _free_worlds() -> void:
	for fx: Fixture in _fixtures:
		if is_instance_valid(fx.holder):
			fx.holder.queue_free()
		if fx.troot != null and is_instance_valid(fx.troot):
			fx.troot.queue_free()
	_fixtures.clear()
	await _wait(2)


func _elem_trait(p_e: int) -> TraitBase:
	var td := TraitData.new()
	td.pool = GameConst.PoolClass.ELEM
	td.params = {"element": p_e}
	var tb := TraitBase.new()
	tb.data = td
	tb.layers = 1
	return tb


func _pt(p_i: int) -> Vector2:
	var a: int = p_i % 5
	var b: int = floori(float(p_i) / 10.0)
	var c: int = floori(float(p_i) / 5.0)
	return CENTER + Vector2(37.0 * float(a) - 20.0 * float(b), -23.0 * float(c) + 11.0 * float(b))


func _make_world(p_ov: int, p_cfg: Dictionary) -> Fixture:
	var fx := Fixture.new()
	fx.ov = p_ov
	GameConfig.mobile_override = int(p_cfg.get("mobile", 0))
	Meta.set_setting("fx_quality", int(p_cfg.get("fx", 2)))
	PerfGovernor.boost_override = int(p_cfg.get("boost", 0))
	PerfGovernor.load_tier_override = int(p_cfg.get("tier", -1))
	PerfGovernor.mode_override = -1
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	ArcSlash.tick_fast_override = -1
	ArcSlash._fast_frame = -1
	ArcSlash.child_slot_pool_enabled = true
	ArcSlash.host_pool_override = 1                 # 统一钉成手机口径：子斩槽走每宿主分池
	ArcSlash.child_slot_max_override = 96
	ArcSlash.bullet_empty_early_out = true
	ArcSlash.judge_skip_override = -1
	ArcSlash.deep_cut_override = -1
	ArcSlash.cascade_share_override = -1
	ArcSlash.ctx_reuse_override = -1
	ArcSlash.dup_hit_skip = 0
	DamagePipeline.time_gate_override = 0
	MeleeBake.bake_override = 1
	MeleeBake.in_battle_first_bake = true
	MeleeBake.battle_bake_frames = 1
	MeleeBake.upload_gap_msec = 0
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()
	GameConfig.frame_stamp = 900000
	GameConst._uid_counter = 9900
	seed(424242)
	var holder := Node2D.new()
	holder.position = Vector2(137.25, -88.5)
	holder.rotation = 0.37
	holder.scale = Vector2(1.21, 0.83)
	tree.root.add_child(holder)
	fx.holder = holder
	var w := OrbitWeapon.new()
	w.setup(load(W9_PATH), null, {})
	w.level = int(p_cfg.get("level", 1))
	w.transcended = bool(p_cfg.get("t2", false))
	if bool(p_cfg.get("elem", false)):
		fx.elem_tb = _elem_trait(GameConst.Element.FIR)
		w.trait_stack.traits.append(fx.elem_tb)
	if bool(p_cfg.get("pipeline", false)):
		w.damage_pipeline = StubPipe.new()          # 透传桩 → _slash_hit 走 take_result（钩子注入点）
	var n_targets: int = int(p_cfg.get("targets", 0))
	var grid: SpaceGrid = null
	var bgrid: StubBulletGrid = null
	if n_targets > 0:
		grid = SpaceGrid.new()
		grid.configure(Vector2(720.0, 1280.0), 192.0)
	if bool(p_cfg.get("bullets", true)):
		bgrid = StubBulletGrid.new()
	fx.grid = grid
	fx.bgrid = bgrid
	w.enemy_grid = grid
	w._bake_sync()
	holder.add_child(w)
	w.position = Vector2(12.5, 30.25)
	fx.w = w
	var troot: Node2D = null
	if n_targets > 0:
		troot = Node2D.new()
		tree.root.add_child(troot)
		fx.troot = troot
		var targets: Array[Node2D] = []
		var center0 := _pt(1)
		for i in range(n_targets):
			var t := StubEnemy.new()
			t.uid = 7000 + i
			t.hitbox_r = 12.0
			t.hp = 1.0e9
			t.max_hp = 1.0e9
			# 两敌都在槽 0 窗（中心 _pt(1)、facing 0、±20°）弧内、错拍命中；离槽 1 弧（INF 中心
			# = muzzle，在别处）足够远
			t.position = center0 + Vector2(52.0, 0.0).rotated(0.35 if i == 0 else -0.35)
			troot.add_child(t)
			targets.append(t)
		grid.rebuild(targets)
		var hook_kind: String = String(p_cfg.get("hook", ""))
		if hook_kind != "":
			var s0: ArcSlash = fx.slots[0] if fx.slots.size() > 0 else null
			var fn := _make_hook(hook_kind, fx, s0)
			for t in targets:
				(t as StubEnemy).hook = fn
	# 本体槽：同 OrbitWeapon._ensure_slash_instance 的装配，只是换成 ProbeSlash
	var overrides: Array = p_cfg.get("slots", [{}, {}])
	for i in range(overrides.size()):
		var params: Dictionary = w._slash_spawn_params()
		params.merge(overrides[i], true)
		var s := ProbeSlash.new()
		s.name = "ArcSlash%d" % i
		var inst: int = i if i < OrbitWeapon.BAKE_BODY_SLOTS else -1
		var inst_list: Array = p_cfg.get("inst", [])
		if i < inst_list.size():
			inst = int(inst_list[i])
		s._inst_slot = inst
		w.add_child(s)
		s.weapon = w
		s.enemy_grid = grid
		s.enemy_bullet_grid = bgrid
		s.spawn(params)
		w._slash_pool.append(s)
		if w.arc_slash == null or not is_instance_valid(w.arc_slash):
			w.arc_slash = s
		fx.slots.append(s)
	# 子斩槽：同 ArcSlash._open_child_slash 的建槽分支，预填进宿主分池
	for n in range(CHILD_PRE):
		var c := ProbeSlash.new()
		c._slot_pooled = true
		c.slot_index = n
		c._inst_slot = OrbitWeapon.BAKE_BODY_SLOTS + n
		w._child_made += 1
		c._pool_host = w
		w.add_child(c)
		c.weapon = w
		c.enemy_grid = grid
		c.enemy_bullet_grid = bgrid
		c.spawn(w._slash_spawn_params())
		w._child_free.append(c)
	# 预登记键：两质变态 × 用到的半径（含各代子斩半径递推），开跑前 pending 清零
	var radii: Array = [w.effective_slash_radius()]
	for s in fx.slots:
		if not radii.has(s.slash_radius):
			radii.append(s.slash_radius)
	for r in p_cfg.get("radii", []):
		if not radii.has(r):
			radii.append(r)
	var pr := ArcSlash.new()
	pr.weapon = w
	pr.spawn(w._slash_spawn_params())
	for t2 in [false, true]:
		pr.transcended = t2
		for r in radii:
			pr.bake_register(r)
	pr.weapon = null
	pr.free()
	_fixtures.append(fx)
	return fx


func _make_hook(p_kind: String, p_fx: Fixture, p_s0: ArcSlash) -> Callable:
	match p_kind:
		"move_host":
			return func() -> void: p_fx.holder.position += Vector2(38.0, -26.0)
		"crystal_off":
			return func() -> void:
				p_fx.w.trait_stack.traits.erase(p_fx.elem_tb)
				p_fx.w.trait_stack.bump_runtime_generation()
		"respawn":
			return func() -> void: p_fx.w._respawn_slash_pool()
		"reslot":
			return func() -> void:
				if p_s0 == null:
					return
				var alt = p_fx.slots[1]._baked_set if p_fx.slots.size() > 1 else null
				if alt != null:
					p_s0._baked_set = alt
				p_s0._inst_slot = 9
	return Callable()


func _bake_ready() -> bool:
	for i in range(40):
		await _wait(2)
		if MeleeBake.pending() == 0:
			break
	var st: Dictionary = MeleeBake.stats()
	return MeleeBake.pending() == 0 and int(st["failed"]) == 0 and int(st["wait_upload"]) == 0 \
		and int(st["ready"]) > 0


# ── 事件（两臂同表逐步施加） ────────────────────────────────────────
func _apply_events(p_fx: Fixture, p_step: int, p_events: Array, p_ev_bad: Array) -> void:
	for ev: Dictionary in p_events:
		var due: bool = int(ev.get("at", -1)) == p_step \
			or (ev.has("every") and p_step % int(ev["every"]) == 0)
		if not due:
			continue
		if ev.has("open"):
			var a: Array = ev["open"]
			var s: ArcSlash = p_fx.slots[int(a[0])]
			var center: Vector2 = Vector2.INF if int(a[2]) < 0 else _pt(int(a[2]))
			s.open_window(float(a[1]), center, float(a[3]))
			if int(a[0]) == p_fx.packs.size():
				p_fx.packs.append(s._baked_set)
		elif ev.has("child"):
			var a2: Array = ev["child"]
			var parent: ArcSlash = p_fx.slots[int(a2[0][0])]
			for j in range(1, a2[0].size()):
				if int(a2[0][j]) >= parent._child_slashes.size():
					p_ev_bad.append("步 %d：子件路径 %s 不存在" % [p_step, str(a2[0])])
					return
				parent = parent._child_slashes[int(a2[0][j])]
			parent._open_child_slash(_pt(int(a2[3])), float(a2[1]), 0.5, bool(a2[2]))
			if float(a2[4]) > 0.0:
				var c: ArcSlash = parent._child_slashes.back()
				c.slash_radius = float(a2[4])
				c.open_window(c.facing, c.strike_center)
		elif ev.has("move"):
			var a3: Array = ev["move"]
			p_fx.holder.position += Vector2(float(a3[0]), float(a3[1]))
			p_fx.w.rotation += float(a3[2])
		elif ev.has("setleft"):
			var a4: Array = ev["setleft"]
			(p_fx.slots[int(a4[0])] as ArcSlash).window_left = float(a4[1])
		elif ev.has("unstruck"):
			# 窗中途清 _struck：让同一敌在本窗内可再次命中 → 钩子在挥砍中段（残影刀已画）触发
			(p_fx.slots[int(ev["unstruck"][0])] as ArcSlash)._struck.clear()
		elif ev.has("bump"):
			# 词条世代跑动中 +1：追加 FIR 词条并 bump（两臂各自宿主同表同拍）
			p_fx.w.trait_stack.traits.append(_elem_trait(GameConst.Element.FIR))
			p_fx.w.trait_stack.bump_runtime_generation()


# ── 通用比较底座 ──────────────────────────────────────────────────
func _veq(p_x: Variant, p_y: Variant) -> bool:
	if p_x is float and p_y is float:
		return p_x == p_y or (is_nan(p_x) and is_nan(p_y))
	if p_x is PackedFloat32Array and p_y is PackedFloat32Array:
		return (p_x as PackedFloat32Array).to_byte_array() == (p_y as PackedFloat32Array).to_byte_array()
	if p_x is Array and p_y is Array:
		if (p_x as Array).size() != (p_y as Array).size():
			return false
		for i in range((p_x as Array).size()):
			if not _veq(p_x[i], p_y[i]):
				return false
		return true
	return p_x == p_y


func _show(p_v: Variant) -> String:
	if p_v is float:
		return PackedFloat64Array([p_v]).to_byte_array().hex_encode()
	if p_v is PackedFloat32Array:
		return "f32[%d]首4=%s" % [(p_v as PackedFloat32Array).size(),
			str((p_v as PackedFloat32Array).slice(0, 4))]
	return str(p_v).left(56)


func _slash_row(p_s: ArcSlash) -> Array:
	var out: Array = []
	out.append_array(["pos.x", p_s.position.x, "pos.y", p_s.position.y,
		"window_left", p_s.window_left, "expire", p_s._expire_fired, "dash_shown", p_s._dash_shown,
		"echo_left", p_s._echo_left, "echo_center.x", p_s._echo_center.x, "echo_center.y", p_s._echo_center.y,
		"echo_facing", p_s._echo_facing, "facing", p_s.facing,
		"strike.x", p_s.strike_center.x, "strike.y", p_s.strike_center.y,
		"radius", p_s.slash_radius, "arc", p_s.arc_deg,
		"bscale", p_s.wp_bscale, "sweep", p_s.wp_sweep,
		"rot0", p_s.wp_rot[0], "rot1", p_s.wp_rot[1], "rot2", p_s.wp_rot[2], "rot3", p_s.wp_rot[3],
		"dash_radius", p_s._dash_radius, "bc_cache", p_s._bc_cache,
		"ctr", p_s._nullify_ctr, "trail", p_s.wp_trail_drawn, "lead", p_s.wp_lead_drawn,
		"slot", p_s._inst_slot, "gen", p_s.generation, "baked", p_s._baked_on, "vis", p_s.visible,
		"tint_gen", p_s._tint_gen, "tint_elem", p_s._tint_elem,
		"tint.r", p_s._tint_cache.r, "tint.g", p_s._tint_cache.g,
		"tint.b", p_s._tint_cache.b, "tint.a", p_s._tint_cache.a,
		"dtint.r", p_s._dash_tint.r, "dtint.g", p_s._dash_tint.g,
		"dtint.b", p_s._dash_tint.b, "dtint.a", p_s._dash_tint.a,
		"bc_gen", p_s._bc_gen, "pooled", p_s._slot_pooled, "slot_index", p_s.slot_index])
	out.append_array(["struck", p_s._struck.duplicate()])
	var pk = p_s._baked_set
	if pk == null:
		out.append_array(["pack", "null"])
	else:
		out.append_array(["pack", String(pk.key), "tiles", (pk.tiles as PackedInt32Array).duplicate()])
	var kids: Array = []
	for c in p_s._child_slashes:
		kids.append(c._inst_slot if c != null and is_instance_valid(c) else -999)
	out.append_array(["kids", kids])
	if p_s is ProbeSlash:
		out.append_array(["chance", (p_s as ProbeSlash).last_chance])
	return out


func _layer_row(p_w: OrbitWeapon) -> Array:
	var layer: Node2D = p_w.melee_layer()
	if layer == null:
		return ["layer", "null"]
	return ["layer.dirty", layer._dirty,
		"layer.tile_of", (layer._tile_of as PackedInt32Array).duplicate(),
		"layer.buf", (layer._buf as PackedFloat32Array).duplicate()]


func _pairs_diff(p_x: Array, p_y: Array, p_path: String, p_bad: Array, p_soft: Array,
		p_allowed: Array) -> void:
	var i := 0
	while i < p_x.size() - 1:
		var name: String = String(p_x[i])
		if not _veq(p_x[i + 1], p_y[i + 1]):
			var msg: String = "%s.%s: %s / %s" % [p_path, name, _show(p_x[i + 1]), _show(p_y[i + 1])]
			if name in p_allowed:
				p_soft.append(msg)
			else:
				p_bad.append(msg)
		i += 2


func _probe_in(p_list: Array, p_id: int) -> ProbeSlash:
	for s in p_list:
		if s is ProbeSlash and s.get_instance_id() == p_id:
			return s
	return null


func _probe_map(p_list: Array) -> Dictionary:
	var out := {}
	for s in p_list:
		if s is ProbeSlash:
			var p: ProbeSlash = s
			out[p.get_instance_id()] = [p.tick_n, p.fall_n, p.fast_n, p.window_left, p._baked_on]
	return out


func _sum_n(p_list: Array, p_field: String) -> int:
	var n := 0
	for s in p_list:
		if s is ProbeSlash:
			n += int(s.get(p_field))
	return n


# ── 夹具双臂驱动（B/D/E/G 段共用） ─────────────────────────────────
# 返回 {bad, soft_by_step, cov, route, baked, ev_bad}；route[臂序][步] =
# {tick, fast, fall, armed, probes}（tick/fast/fall 为该臂探针计数增量、armed = 步前满足快路径
# 前置判断的开窗探针数）
func _pair_drive(p_fas: Array, p_arms: Array, p_steps: int, p_events: Array,
		p_allowed: Array) -> Dictionary:
	var bad: Array = []
	var soft_by_step: Dictionary = {}
	var cov := {"fast_exec": 0, "end_fall": 0, "end_tick": 0, "fallback": 0, "max_win": 0,
		"windows_total": 0, "nullify": 0, "trail_seen": {}, "lead_seen": {}, "opens": 0,
		"child_seen": 0, "bgrid_calls": 0}
	var route: Array = []
	for a in range(p_fas.size()):
		route.append({})
	var ev_bad: Array = []
	var baked: bool = await _bake_ready()
	var pre_maps: Array = []
	for a in range(p_fas.size()):
		pre_maps.append({})
	for step in range(p_steps):
		GameConfig.advance_frame()
		var pre_sum: Array = []
		for fi in range(p_fas.size()):
			_apply_events(p_fas[fi], step, p_events, ev_bad)
			var list: Array = p_fas[fi].all_slashes()
			pre_sum.append([_sum_n(list, "tick_n"), _sum_n(list, "fall_n"), _sum_n(list, "fast_n"),
				_sum_n(list, "nullify_n")])
			pre_maps[fi] = _probe_map(list)
		for fi in range(p_fas.size()):
			ArcSlash.tick_fast_override = p_arms[fi]
			p_fas[fi].w._on_tick_post(DT)
		ArcSlash.tick_fast_override = -1
		var post: Array = []
		for fi in range(p_fas.size()):
			var plist: Array = p_fas[fi].all_slashes()
			post.append(plist)
			var d_tick: int = _sum_n(plist, "tick_n") - int(pre_sum[fi][0])
			var d_fall: int = _sum_n(plist, "fall_n") - int(pre_sum[fi][1])
			var d_fast: int = _sum_n(plist, "fast_n") - int(pre_sum[fi][2])
			var armed := 0
			for id in pre_maps[fi]:
				var st: Array = pre_maps[fi][id]
				if float(st[3]) > DT and bool(st[4]):
					armed += 1
				if float(st[3]) > 0.0 and float(st[3]) <= DT:
					var ps: ProbeSlash = _probe_in(plist, id)
					if ps != null:
						if ps.fall_n > int(st[1]):
							cov["end_fall"] = int(cov["end_fall"]) + 1
						elif ps.tick_n > int(st[0]) and ps.fast_n == int(st[2]):
							cov["end_tick"] = int(cov["end_tick"]) + 1
			route[fi][step] = {"tick": d_tick, "fast": d_fast, "fall": d_fall, "armed": armed,
				"probes": (pre_maps[fi] as Dictionary).size()}
			if fi == 1:
				cov["fast_exec"] = int(cov["fast_exec"]) + (d_fast - d_fall)
				cov["nullify"] = int(cov["nullify"]) + (_sum_n(plist, "nullify_n") - int(pre_sum[fi][3]))
				for s in plist:
					cov["trail_seen"][s.wp_trail_drawn] = true
					cov["lead_seen"][s.wp_lead_drawn] = true
					if s.window_left > 0.0 and not s._baked_on:
						cov["fallback"] = int(cov["fallback"]) + 1
					if not s._child_slashes.is_empty():
						cov["child_seen"] = int(cov["child_seen"]) + 1
			cov["max_win"] = maxi(int(cov["max_win"]), plist.size())
			cov["windows_total"] = int(cov["windows_total"]) + plist.size()
		for fi in range(1, p_fas.size()):
			var la: Array = p_fas[0].all_slashes()
			var lb: Array = post[fi]
			if la.size() != lb.size():
				bad.append("步 %d 窗数 %d / %d" % [step, la.size(), lb.size()])
			else:
				for i in range(la.size()):
					_pairs_diff(_slash_row(la[i]), _slash_row(lb[i]), "s%d@%d" % [i, step],
						bad, _soft_buf, p_allowed)
			_pairs_diff(_layer_row(p_fas[0].w), _layer_row(p_fas[fi].w), "L@%d" % step,
				bad, _soft_buf, p_allowed)
			if not _soft_buf.is_empty():
				soft_by_step[step] = _soft_buf.duplicate()
				_soft_buf.clear()
		if step % 10 == 9:
			await tree.process_frame
	if p_fas.size() > 1 and p_fas[1].bgrid != null:
		cov["bgrid_calls"] = p_fas[1].bgrid.calls
	cov["opens"] = _count_events(p_events, "open") + _count_events(p_events, "child")
	return {"bad": bad, "soft_by_step": soft_by_step, "cov": cov, "route": route,
		"baked": baked, "ev_bad": ev_bad}


var _soft_buf: Array = []


func _count_events(p_events: Array, p_kind: String) -> int:
	var n := 0
	for ev: Dictionary in p_events:
		if ev.has(p_kind) and ev.has("at"):
			n += 1
	return n


func _cov_line(p_cov: Dictionary) -> String:
	return ("fast_exec=%d end_fall=%d end_tick=%d fallback=%d max_win=%d 窗·步=%d nullify=%d trail=%s lead=%s 子件步=%d"
		% [p_cov["fast_exec"], p_cov["end_fall"], p_cov["end_tick"], p_cov["fallback"],
		p_cov["max_win"], p_cov["windows_total"], p_cov["nullify"],
		str((p_cov["trail_seen"] as Dictionary).keys()), str((p_cov["lead_seen"] as Dictionary).keys()),
		p_cov["child_seen"]])


func _soft_n(p_res: Dictionary) -> int:
	var by: Dictionary = p_res["soft_by_step"]
	var n := 0
	for k in by:
		n += (by[k] as Array).size()
	return n


func _first_soft(p_by_step: Dictionary) -> String:
	if p_by_step.is_empty():
		return ""
	var k: int = p_by_step.keys().min()
	return str((p_by_step[k] as Array)[0])


func _run_pair(p_name: String, p_cfg: Dictionary, p_events: Array, p_steps: int,
		p_arms: Array, p_allowed: Array, p_expect_soft_empty: bool) -> Dictionary:
	var fxs: Array = []
	for ov in p_arms:
		fxs.append(_make_world(ov, p_cfg))
	var res: Dictionary = await _pair_drive(fxs, p_arms, p_steps, p_events, p_allowed)
	await _free_worlds()
	var bad: Array = res["bad"]
	var soft_by_step: Dictionary = res["soft_by_step"]
	var soft_n: int = _soft_n(res)
	var detail: String = "%d 处不符，首处 %s｜披露差异 %d 处，首条 %s" % [bad.size(),
		str(bad[0]) if bad.size() > 0 else "无", soft_n,
		_first_soft(soft_by_step).left(120) if soft_n > 0 else "无"]
	_check("%s｜两臂逐位不符 0" % p_name, bad.is_empty() and bool(res["baked"])
		and (res["ev_bad"] as Array).is_empty(), detail + "｜烘焙就绪 " + str(res["baked"]))
	if p_expect_soft_empty:
		_check("%s｜无披露差异（预期两臂全同）" % p_name, soft_n == 0,
			"差异 %d 处，首条 %s" % [soft_n, _first_soft(soft_by_step)])
	print("INFO | %s 覆盖：%s" % [p_name, _cov_line(res["cov"])])
	return res


func _fld_of(p_msg: String) -> String:
	var colon: int = p_msg.find(":")
	var head: String = p_msg.substr(0, colon) if colon >= 0 else p_msg
	var at: int = head.find("@")
	var dot: int = head.find(".", at) if at >= 0 else head.find(".")
	return head.substr(dot + 1) if dot >= 0 else head


# ══ A 整局两臂对拍 ════════════════════════════════════════════════
func _freeze_tree(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_tree(c)


func _guard_read() -> Dictionary:
	var out := {}
	for k in GUARD_KEYS:
		out[String(k)] = DebugStats.get_counter(k)
	return out


func _on_damage(p_result: DamageResult) -> void:
	_dmg_ledger.append([_dmg_step, int(p_result.source_uid), int(p_result.target_uid),
		float(p_result.final_value), bool(p_result.is_crit)])


func _on_enemy_killed_a(p_enemy: Node2D) -> void:
	if p_enemy != null and is_instance_valid(p_enemy):
		_dth_ledger.append([_dmg_step, int((p_enemy as Enemy).uid)])


func _a_spawn_field(p_gl: GameLoop, p_phase: int) -> void:
	# 固定敌团：6 只自建数据敌（原地不动、无隐藏行为——真实数据敌带施法/冲锋等
	# SceneTreeTimer / 墙钟机制，会打进下一跑的战局）围在玩家弧斩圈内 + 8 发慢速敌弹。
	# 种子只随 phase（开局 / 中局补场）变化，不随臂次——保证各跑敌团逐位相同
	var pool := p_gl.pools[&"enemy"] as EnemyPool
	var rng := RandomNumberGenerator.new()
	rng.seed = 55000 + p_phase
	for i in range(6):
		var d := EnemyData.new()
		d.id = StringName("QAFoe%d" % i)
		d.display_name = "QAFoe%d" % i
		d.behavior = GameConst.EnemyBehavior.CHASE
		d.hp_base = 400.0
		d.spd_base = 0.0
		d.dmg_base = 5.0
		d.exp_base = 1.0
		d.hitbox_r = 16.0
		d.resist = [0.0, 0.0, 0.0, 0.0]
		var e := pool.acquire() as Enemy
		if e == null:
			continue
		e.bucket_host = pool.bucket_host
		e.spawn(d, 1, 0)
		e.global_position = Vector2(360.0, 1020.0) \
			+ Vector2(90.0 + 60.0 * float(i % 3), -70.0 - 52.0 * float(floori(float(i) / 3.0))) \
				.rotated(rng.randf() * TAU)
		p_gl.elemental.register_host(e)
		p_gl.spawner.active.append(e)
	for b in range(8):
		var pp := p_gl._projectile_pool as ProjectilePool
		var pb := pp.acquire() as ProjectileBase
		if pb == null:
			continue
		pb.damage_pipeline = p_gl.pipeline
		pb.enemy_grid = p_gl.enemy_grid
		pb.pool = pp
		pb.elemental = p_gl.elemental
		var ang: float = TAU * float(b) / 8.0
		var pos: Vector2 = Vector2(360.0, 1020.0) + Vector2(150.0 + 18.0 * float(b), 0.0).rotated(ang)
		pb.spawn({"velocity": (Vector2(360.0, 1020.0) - pos).normalized() * 45.0,
			"lifetime": 9.0, "pierce": 1, "bounces": 0, "hitbox_radius": 6.0,
			"element": GameConst.Element.KIN, "attach_value": 0.0, "generation": 0,
			"weapon_uid": 0, "team": 1, "position": pos,
			"panel_snapshot": {"base_atk": 6.0, "crit_rate": 0.0, "crit_mult": 1.0,
				"flat_bonus": 0.0, "add_entries": []}})


func _a_arm(p_ov: int, p_tag: int) -> Dictionary:
	var gl: GameLoop = (load(MAIN_SCENE) as PackedScene).instantiate() as GameLoop
	gl.name = "R303E2IndepArm%d_%d" % [p_ov, p_tag]
	tree.get_root().add_child(gl)
	await tree.process_frame
	await tree.process_frame
	_freeze_tree(gl)
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	if SfxBank.I != null:
		SfxBank.I._players.clear()
	ArcSlash.tick_fast_override = p_ov
	ArcSlash._fast_frame = -1
	MeleeBake.bake_override = 1
	MeleeBake.in_battle_first_bake = true
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()
	PerfGovernor.boost_override = 0
	PerfGovernor.load_tier_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	DamagePipeline.time_gate_override = 0
	# 结算帽按 FPS EMA（墙钟）动态取值——钉成不设帽，消除逐跑之间的一帧抖动
	DamagePipeline.settle_budget_override = -2
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	GameConfig.mobile_override = -1
	Meta._settings["perf_boost"] = 0
	Meta._settings["perf_mode"] = 0
	Meta.set_setting("fx_quality", 1)
	GameConfig.frame_stamp = A_FRAME0
	GameConst._uid_counter = A_UID0
	seed(A_GLOBAL_SEED)
	gl.player.global_position = Vector2(360.0, 1020.0)
	gl.player.xp_need = 1.0e12
	gl.player.max_hp = 1.0e12
	gl.player.hp = 1.0e12
	gl.player.xp = 0.0
	gl.player.level = 1
	gl.start_run(A_DAILY_SEED)
	PerfGovernor.boost_override = 0
	PerfGovernor.load_tier_override = -1
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	Meta._settings["perf_boost"] = 0
	Meta._settings["perf_mode"] = 0
	Meta.set_setting("fx_quality", 1)
	var rh: RelicHandler = gl.relic_handler
	rh.rng.seed = A_DAILY_SEED + 1
	# 波次推进封锁（simtrim 台架同款）：波次怪的死亡爆炸/出生流带跨跑一帧抖动，
	# 敌团全部由 _a_spawn_field 的固定种子供给
	gl.wave_director.advance_blocked = true
	var w9: WeaponBase = gl.player.add_weapon(gl.registry.get_weapon(&"W9_arc_slash"))
	var ow := w9 as OrbitWeapon
	_a_w9ok = w9 != null and ow != null
	if w9 != null:
		w9.level = 1
		ow.melee_layer()
		ow._bake_sync()
		for i in range(60):
			await _wait(2)
			if MeleeBake.pending() == 0:
				break
		_a_spawn_field(gl, 0)
		_freeze_tree(gl)
	EventBus.damage_resolved.connect(_on_damage)
	EventBus.enemy_killed.connect(_on_enemy_killed_a)
	_dmg_ledger.clear()
	_dth_ledger.clear()
	_a_baked_n = 0
	_a_open_n = 0
	_a_counters_prev = _guard_read()
	var rows: Array = []
	for step in range(A_STEPS):
		seed(A_GLOBAL_SEED + step)
		gl.spawner.spawn_queue.clear()          # 波次封锁兜底：出生流每步清空（闸会被收尾窗复位）
		if step == 300:
			_a_spawn_field(gl, 1)
		_dmg_step = step
		var dmg0: int = _dmg_ledger.size()
		var dth0: int = _dth_ledger.size()
		gl._physics_process(DT)
		rows.append(_a_snap(gl, dmg0, dth0, ow))
	var dmg_n: int = _dmg_ledger.size()
	EventBus.damage_resolved.disconnect(_on_damage)
	EventBus.enemy_killed.disconnect(_on_enemy_killed_a)
	print(("INFO | A 臂 ov=%d 第 %d 跑：开窗窗·步=%d 其中烘焙=%d 结算=%d 击杀=%d uid=%d 敌=%d"
		% [p_ov, p_tag, _a_open_n, _a_baked_n, dmg_n, _dth_ledger.size(),
		GameConst._uid_counter, gl.spawner.active.size()]))
	gl.state = GameConst.GameStatus.MENU
	for e in gl.spawner.active.duplicate():
		if is_instance_valid(e):
			gl.spawner.on_enemy_killed(e)
	gl.spawner.active.clear()
	var ppool := gl.pools[&"projectile"] as ProjectilePool
	if ppool != null:
		for n in ppool.active_projectiles().duplicate():
			if is_instance_valid(n):
				ppool.release(n)
	RunSave.clear()
	gl.queue_free()
	await tree.process_frame
	await tree.process_frame
	return {"rows": rows, "baked": _a_baked_n, "open": _a_open_n, "dmg": dmg_n}


func _a_slash_pack(p_s: ArcSlash, p_row: Array) -> void:
	if p_s.window_left > 0.0:
		_a_open_n += 1
		if p_s._baked_on:
			_a_baked_n += 1
	p_row.append_array(_slash_row(p_s))
	for c in p_s._child_slashes:
		if c != null and is_instance_valid(c):
			_a_slash_pack(c, p_row)


func _a_snap(p_gl: GameLoop, p_dmg0: int, p_dth0: int, p_ow: OrbitWeapon) -> Array:
	var row: Array = []
	var counters: Dictionary = _guard_read()
	row.append_array(["frame", int(GameConfig.frame_stamp), "glframe", int(p_gl.frame_stamp),
		"hp", p_gl.player.hp, "px", p_gl.player.global_position.x, "py", p_gl.player.global_position.y,
		"gold", p_gl.player.gold, "wave", int(p_gl.wave_director.current_wave),
		"active", p_gl.spawner.active.size(), "queue", p_gl.spawner.queue_count(),
		"state", int(p_gl.state)])
	for k in GUARD_KEYS:
		row.append_array([String(k), int(counters[k]) - int(_a_counters_prev[String(k)])])
	_a_counters_prev = counters
	var foes: Array = []
	for e in p_gl.spawner.active:
		if is_instance_valid(e):
			foes.append_array([int((e as Enemy).uid), (e as Enemy).hp,
				(e as Enemy).global_position.x, (e as Enemy).global_position.y,
				1 if (e as Enemy).dead else 0])
	row.append_array(["foes", foes,
		"dmg", _dmg_ledger.slice(p_dmg0), "dth", _dth_ledger.slice(p_dth0)])
	var wrow: Array = []
	if p_ow != null and is_instance_valid(p_ow):
		for s in p_ow._slash_pool:
			if s != null and is_instance_valid(s):
				_a_slash_pack(s, wrow)
		wrow.append_array(_layer_row(p_ow))
	row.append_array(["w", wrow])
	return row


func _flat_diff(p_x: Array, p_y: Array, p_path: String, p_out: Array, p_max: int) -> void:
	if p_x.size() != p_y.size():
		p_out.append("%s 长度 %d / %d（x 首3 %s / y 首3 %s）" % [p_path, p_x.size(), p_y.size(),
			str(p_x.slice(0, 3)).left(80), str(p_y.slice(0, 3)).left(80)])
		return
	for i in range(p_x.size()):
		if not _veq(p_x[i], p_y[i]):
			p_out.append("%s[%d]: %s / %s" % [p_path, i, _show(p_x[i]), _show(p_y[i])])
			if p_out.size() >= p_max:
				return


func _rows_diff(p_x: Array, p_y: Array, p_path: String, p_out: Array, p_max: int) -> void:
	# 名值对行：奇数位是值；foes/dmg/dth 是平铺数组，按下标逐项比
	if p_x.size() != p_y.size():
		p_out.append("%s 长度 %d / %d" % [p_path, p_x.size(), p_y.size()])
		return
	var i := 0
	while i < p_x.size() - 1:
		var name: String = String(p_x[i])
		var xv: Variant = p_x[i + 1]
		var yv: Variant = p_y[i + 1]
		if not _veq(xv, yv):
			if xv is Array and yv is Array and (name == "foes" or name == "dmg" or name == "dth"):
				_flat_diff(xv, yv, "%s.%s" % [p_path, name], p_out, p_max)
			else:
				p_out.append("%s.%s: %s / %s" % [p_path, name, _show(xv), _show(yv)])
			if p_out.size() >= p_max:
				return
		i += 2


func _steps_diff(p_x: Array, p_y: Array, p_out: Array, p_max: int) -> void:
	if p_x.size() != p_y.size():
		p_out.append("步数 %d / %d" % [p_x.size(), p_y.size()])
		return
	for s in range(p_x.size()):
		_rows_diff(p_x[s], p_y[s], "步%d" % s, p_out, p_max)
		if p_out.size() >= p_max:
			return


func _a_sec() -> void:
	print(("── A 整局两臂对拍（%d 步 × 3 跑：fast 臂两次 = 台架确定性门；ov0 vs ov1 = 两臂对拍） ──"
		% A_STEPS))
	var fast1: Dictionary = await _a_arm(1, 1)
	var fast2: Dictionary = await _a_arm(1, 2)
	var slow: Dictionary = await _a_arm(0, 3)
	var d_det: Array = []
	_steps_diff(fast1["rows"], fast2["rows"], d_det, 6)
	_check("A1 台架确定性门：同一臂（override=1）跑两次逐帧快照逐位一致（%d 步）" % A_STEPS,
		d_det.is_empty(), "；".join(d_det))
	var d_arm: Array = []
	_steps_diff(slow["rows"], fast1["rows"], d_arm, 12)
	_check("A2 整局两臂对拍：override=0 与 override=1 逐帧快照逐位一致（%d 步）" % A_STEPS,
		d_arm.is_empty(), "；".join(d_arm))
	_check(("A3 前置自证：W9 装上且弧斩池就绪、窗口烘焙覆盖（开窗窗·步=%d 其中烘焙=%d）、结算非空"
		% [int(fast1["open"]), int(fast1["baked"])]),
		_a_w9ok and int(fast1["open"]) > 100 and int(fast1["baked"]) == int(fast1["open"])
		and int(fast1["dmg"]) > 0,
		"w9ok=%s 开窗=%d 烘焙=%d 结算=%d" % [str(_a_w9ok), int(fast1["open"]),
		int(fast1["baked"]), int(fast1["dmg"])])


# ══ C write_window 单独对拍 ═══════════════════════════════════════
func _c_write(p_l: Node2D, p_base: int, p_pos: Vector2, p_bscale: float, p_sweep: float,
		p_tip_rot: float, p_tip_size: float, p_rot: Array[float], p_trail: int, p_lead: int,
		p_tiles: PackedInt32Array) -> void:
	p_l.write_window(p_base, p_pos, p_bscale, p_sweep, p_tip_rot, p_tip_size, p_rot,
		p_trail, p_lead, p_tiles)


func _c_write_ref(p_l: Node2D, p_base: int, p_pos: Vector2, p_bscale: float, p_sweep: float,
		p_tip_rot: float, p_tip_size: float, p_rot: Array[float], p_trail: int, p_lead: int,
		p_tiles: PackedInt32Array) -> void:
	# _pose_write 的书写规则：拖尾 0、1 → 前导 2、3 → 本体 4 → 刀尖 5，没画的槽清空
	for k in range(p_trail):
		p_l.write(p_base + k, p_pos, p_rot[k], p_bscale, p_tiles[k], 1.0)
	for k in range(p_trail, 2):
		p_l.write(p_base + k, p_pos, 0.0, 0.0, -1, 0.0)
	for k in range(p_lead):
		p_l.write(p_base + 2 + k, p_pos, p_rot[2 + k], p_bscale, p_tiles[2 + k], 1.0)
	for k in range(2 + p_lead, 4):
		p_l.write(p_base + k, p_pos, 0.0, 0.0, -1, 0.0)
	p_l.write(p_base + 4, p_pos, p_sweep, p_bscale, p_tiles[4], 1.0)
	p_l.write(p_base + 5, p_pos, p_tip_rot, p_tip_size, p_tiles[5], 1.0)


func _c_cmp(p_a: Node2D, p_b: Node2D) -> String:
	if p_a._buf.to_byte_array() != p_b._buf.to_byte_array():
		for i in range(p_a._buf.size()):
			if p_a._buf[i] != p_b._buf[i]:
				return "buf 槽 %d 部件 %d 浮点 %d：%s / %s" % [i / 72, (i / 12) % 6, i % 12,
					str(p_a._buf[i]), str(p_b._buf[i])]
	if p_a._tile_of != p_b._tile_of:
		return "tile_of 不一致"
	if p_a._dirty != p_b._dirty:
		return "dirty %s / %s" % [str(p_a._dirty), str(p_b._dirty)]
	return ""


func _c_sec() -> void:
	print("── C write_window 与 6 次 write 单独对拍（%d 组随机 + 边界） ──" % C_GROUPS)
	var fx := _make_world(0, {"slots": [{}, {}]})
	var baked: bool = await _bake_ready()
	var la: Node2D = fx.w.melee_layer()
	var lb: Node2D = null
	if la != null:
		lb = MeleeLayer.new()
		lb.name = "CLayerB"
		fx.holder.add_child(lb)
		lb.setup(la._count, &"arc", la._count / 6)
	var place_n: int = MeleeBake.place().size() / 12
	if la == null or lb == null or not baked or place_n < 2:
		_check("C write_window 对拍（%d 组）" % C_GROUPS, false,
			"夹具不就绪 baked=%s place_n=%d" % [str(baked), place_n])
		await _free_worlds()
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = 660303
	var bad := 0
	var first := ""
	var checked := 0
	for g in range(C_GROUPS):
		var base: int = rng.randi_range(0, la._count / 6 - 1) * 6
		var pos := Vector2(rng.randf_range(-320.0, 320.0), rng.randf_range(-520.0, 520.0))
		var bscale: float = rng.randf_range(0.8, 2.4)
		var sweep: float = rng.randf_range(-PI, PI)
		var tip_rot: float = rng.randf_range(-PI, PI)
		var tip_size: float = rng.randf_range(20.0, 260.0)
		var rot: Array[float] = [rng.randf_range(-PI, PI), rng.randf_range(-PI, PI),
			rng.randf_range(-PI, PI), rng.randf_range(-PI, PI)]
		var trail: int = rng.randi_range(0, 2)
		var lead: int = rng.randi_range(0, 2)
		var tiles := PackedInt32Array()
		for k in range(6):
			var pick: int = rng.randi_range(0, 9)
			if pick < 6:
				tiles.append(rng.randi_range(0, place_n - 1))
			elif pick < 8:
				tiles.append(-1)
			else:
				tiles.append(place_n + rng.randi_range(1, 3))
		_c_write(la, base, pos, bscale, sweep, tip_rot, tip_size, rot, trail, lead, tiles)
		_c_write_ref(lb, base, pos, bscale, sweep, tip_rot, tip_size, rot, trail, lead, tiles)
		checked += 1
		var d := _c_cmp(la, lb)
		if d != "":
			bad += 1
			if first == "":
				first = "组 %d：%s" % [g, d]
			la._buf = lb._buf.duplicate()
			la._tile_of = lb._tile_of.duplicate()
			la._dirty = lb._dirty
	# 边界组（两写法同序施加）：整窗全清空 / 格号越界 / 槽号越界 / 槽号负
	var rot_a: Array[float] = [0.1, 0.2, 0.3, 0.4]
	var rot_b: Array[float] = [0.5, 0.6, 0.7, 0.8]
	var rot_c: Array[float] = [0.3, 0.4, 0.5, 0.6]
	var rot_d: Array[float] = [0.8, 0.7, 0.6, 0.5]
	var rot_e: Array[float] = [0.2, 0.9, 0.4, 0.3]
	var cases: Array = [
		["整窗全清空", 6, Vector2(10.0, 20.0), 1.0, 0.3, 1.2, 100.0,
			rot_a, 0, 0, PackedInt32Array([-1, -1, -1, -1, -1, -1])],
		["格号越界(本体/刀尖)", 12, Vector2(-30.0, 40.0), 1.4, 0.8, -0.7, 130.0,
			rot_b, 2, 2,
			PackedInt32Array([0, 1, 2, 3, place_n, place_n + 2])],
		["槽号越界(部分越)", (la._count / 6 - 1) * 6, Vector2(5.0, 6.0), 1.0, 0.2, 0.3, 90.0,
			rot_a, 2, 2, PackedInt32Array([0, 1, 2, 3, 4, 5])],
		["槽号越界(整窗越)", la._count / 6 * 6, Vector2(5.0, 6.0), 1.0, 0.2, 0.3, 90.0,
			rot_a, 2, 2, PackedInt32Array([0, 1, 2, 3, 4, 5])],
		["槽号负", -6, Vector2(5.0, 6.0), 1.0, 0.2, 0.3, 90.0,
			rot_a, 1, 1, PackedInt32Array([0, 1, 2, 3, 4, 5])],
	]
	for c in cases:
		var args: Array = c
		_c_write(la, int(args[1]), args[2], float(args[3]), float(args[4]), float(args[5]),
			float(args[6]), args[7], int(args[8]), int(args[9]), args[10])
		_c_write_ref(lb, int(args[1]), args[2], float(args[3]), float(args[4]), float(args[5]),
			float(args[6]), args[7], int(args[8]), int(args[9]), args[10])
		checked += 1
		var d2 := _c_cmp(la, lb)
		if d2 != "":
			bad += 1
			if first == "":
				first = "%s：%s" % [String(args[0]), d2]
			la._buf = lb._buf.duplicate()
			la._tile_of = lb._tile_of.duplicate()
			la._dirty = lb._dirty
	# _tile_of 初值不同：同一部件连续两次写同格号 / 不同格号（颜色重写路径与跳过路径）
	var same_tile := PackedInt32Array([0, 1, 2, 3, 4, 5])
	for rep in range(2):
		_c_write(la, 0, Vector2(1.0, 2.0), 1.2, 0.4, 0.9, 111.0, rot_c, 2, 2, same_tile)
		_c_write_ref(lb, 0, Vector2(1.0, 2.0), 1.2, 0.4, 0.9, 111.0, rot_c, 2, 2, same_tile)
		var d3 := _c_cmp(la, lb)
		if d3 != "":
			bad += 1
			if first == "":
				first = "同格号重写第 %d 遍：%s" % [rep, d3]
		var tile_b := PackedInt32Array([1, 1, 2, 3, 4, 5])
		_c_write(la, 0, Vector2(3.0, 4.0), 0.9, 1.1, -0.5, 88.0, rot_d, 1, 2, tile_b)
		_c_write_ref(lb, 0, Vector2(3.0, 4.0), 0.9, 1.1, -0.5, 88.0, rot_d, 1, 2, tile_b)
		var d4 := _c_cmp(la, lb)
		if d4 != "":
			bad += 1
			if first == "":
				first = "换格号重写第 %d 遍：%s" % [rep, d4]
		var alt := PackedInt32Array([2, 1, 2, 3, 4, 5])
		_c_write(la, 0, Vector2(5.0, 7.0), 1.1, 0.2, 0.1, 55.0, rot_e, 2, 1, alt)
		_c_write_ref(lb, 0, Vector2(5.0, 7.0), 1.1, 0.2, 0.1, 55.0, rot_e, 2, 1, alt)
		var d5 := _c_cmp(la, lb)
		if d5 != "":
			bad += 1
			if first == "":
				first = "再换格号第 %d 遍：%s" % [rep, d5]
	_check(("C write_window 对拍 %d 组全同（_buf/_tile_of/_dirty 按位，含边界与格号重写路径）"
		% checked), bad == 0, "bad=%d 首处 %s" % [bad, first])
	await _free_worlds()


# ══ H 原函数数值锚 ════════════════════════════════════════════════
func _ref_sweep(p_facing: float, p_half: float, p_e: float) -> float:
	return p_facing - p_half + 2.0 * p_half * clampf(p_e * 1.15, 0.0, 1.0)


func _h_sec() -> void:
	print("── H 原函数数值锚（tick / _pose_write / window_pose / write 直调） ──")
	var bad := 0
	var first := ""
	# window_pose：对照手算参考（与烘焙路径同一公式源），trim 钉关
	PerfGovernor.boost_override = 0
	PerfGovernor.load_tier_override = -1
	for t2 in [false, true]:
		for rev in [false, true]:
			for left in [OrbitWeapon.SLASH_WINDOW, OrbitWeapon.SLASH_WINDOW * 0.5,
					OrbitWeapon.SLASH_WINDOW * 0.03]:
				var s := ArcSlash.new()
				s.spawn({"slash_radius": 230.0, "arc_deg": 200.0, "transcended": t2,
					"sweep_reverse": rev})
				s.facing = 0.7
				s.window_left = left
				s.window_pose()
				var half := deg_to_rad(200.0) * 0.5
				var progress := clampf(1.0 - left / OrbitWeapon.SLASH_WINDOW, 0.0, 1.0)
				var eff := (1.0 - progress) if rev else progress
				var n_trail := (1 if eff > 0.16 else 0) + (1 if eff > 0.32 else 0)
				var n_lead := 0
				if t2:
					n_lead = (1 if eff < 0.84 else 0) + (1 if eff < 0.68 else 0)
				if absf(s.wp_sweep - _ref_sweep(0.7, half, eff)) > 1e-6 \
						or s.wp_trail_drawn != n_trail or s.wp_lead_drawn != n_lead \
						or absf(s.wp_bscale - clampf(230.0 / 150.0, 0.8, 2.4)) > 1e-6:
					bad += 1
					if first == "":
						first = "window_pose t2=%s rev=%s left=%f" % [str(t2), str(rev), left]
				if n_trail >= 1 and absf(s.wp_rot[0] - _ref_sweep(0.7, half, eff - 0.16)) > 1e-6:
					bad += 1
				if n_trail >= 2 and absf(s.wp_rot[1] - _ref_sweep(0.7, half, eff - 0.32)) > 1e-6:
					bad += 1
				if n_lead >= 1 and absf(s.wp_rot[2] - _ref_sweep(0.7, half, eff + 0.16)) > 1e-6:
					bad += 1
				if n_lead >= 2 and absf(s.wp_rot[3] - _ref_sweep(0.7, half, eff + 0.32)) > 1e-6:
					bad += 1
				s.free()
	_check("H1 window_pose 数值锚（12 组：扫角/把数/缩放对照手算，1e-6）", bad == 0,
		"bad=%d 首处 %s" % [bad, first])
	# tick：无宿主刀窗（weapon=null → position=center），窗口递减/钳零/窗末一次性；
	# dt=1.0 一步吞掉回斩挂账 → 窗末当步回斩子窗即开（_echo_left 销账 -1、子件 +1）
	var t := ArcSlash.new()
	t.spawn({"slash_radius": 120.0, "arc_deg": 120.0, "echo_ratio": 0.5, "echo_delay": 0.18})
	t.open_window(0.5, Vector2(11.0, 22.0))
	t.tick(0.1, Vector2(33.0, 44.0))
	var t_ok: bool = t.window_left == maxf(OrbitWeapon.SLASH_WINDOW - 0.1, 0.0) \
		and t.position == Vector2(11.0, 22.0) and not t._expire_fired
	var d1: String = "窗口递减 %s 位置 %s" % [str(t.window_left), str(t.position)]
	t.tick(1.0, Vector2(33.0, 44.0))
	var d2: String = "窗末 expire=%s echo_left=%s 子件=%d dash=%s" % [str(t._expire_fired),
		str(t._echo_left), t._child_slashes.size(), str(t._dash_shown)]
	t_ok = t_ok and t.window_left == 0.0 and t._expire_fired \
		and t._echo_left == -1.0 and t._child_slashes.size() == 1 \
		and (t._child_slashes[0] as ArcSlash).generation == 1 and not t._dash_shown
	t._echo_left = -1.0
	t.free()
	_check("H2 tick 数值锚（无宿主：递减/中心=开窗中心/窗末一次性与回斩挂账即到期开子窗）", t_ok,
		d1 + "；" + d2)
	await _h_pose_write()


func _h_pose_write() -> void:
	# _pose_write / write：受控摆放值下的实例变换（烘焙夹具复用）
	var fx := _make_world(0, {"slots": [{"block_chance": 0.0}], "bullets": false})
	var baked: bool = await _bake_ready()
	var s: ArcSlash = fx.slots[0]
	s.open_window(0.6, _pt(1))
	s.window_left = OrbitWeapon.SLASH_WINDOW * 0.5
	s.tick(DT, _pt(1))
	var layer: Node2D = fx.w.melee_layer()
	var bad := 0
	var first := ""
	if layer != null and baked and s._baked_set != null:
		var bn = MeleeBake._bake                  # place 是成员数组：经节点写入
		var tiles: PackedInt32Array = s._baked_set.tiles
		var g_body: int = int(tiles[ArcSlash.PART_BODY])
		var g_o: int = g_body * 12
		var keep: PackedFloat32Array = bn.place.slice(g_o, g_o + 6)
		bn.place[g_o] = 10.0
		bn.place[g_o + 1] = -4.0
		bn.place[g_o + 2] = 0.5
		bn.place[g_o + 3] = 0.4
		bn.place[g_o + 4] = 256.0
		bn.place[g_o + 5] = 128.0
		s._pose_write()
		var g_i: int = (s._inst_slot * ArcSlash.PART_COUNT + ArcSlash.PART_BODY) * 12
		var g_c := cos(s.wp_sweep)
		var g_sn := sin(s.wp_sweep)
		var g_ox := 10.0 * 0.5 * s.wp_bscale
		var g_oy := -4.0 * 0.5 * s.wp_bscale
		var g_want: Array = [g_c * 256.0 * 0.4 * s.wp_bscale, -g_sn * 128.0 * 0.4 * s.wp_bscale,
			s.position.x + g_ox * g_c - g_oy * g_sn, g_sn * 256.0 * 0.4 * s.wp_bscale,
			g_c * 128.0 * 0.4 * s.wp_bscale, s.position.y + g_ox * g_sn + g_oy * g_c]
		var g_got: Array = [layer._buf[g_i], layer._buf[g_i + 1], layer._buf[g_i + 3],
			layer._buf[g_i + 4], layer._buf[g_i + 5], layer._buf[g_i + 7]]
		for j in range(6):
			if absf(float(g_got[j]) - float(g_want[j])) > 1e-3:
				bad += 1
				if first == "":
					first = "_pose_write 受控摆放浮点 %d" % j
		for j in range(6):
			bn.place[g_o + j] = keep[j]
		s._pose_write()
		# write 单实例锚：受控摆放 + 已知旋转 → 12 浮点布局（含颜色首写与同格号跳过两路）
		var place_n: int = bn.place.size() / 12
		var w_tile: int = (int(tiles[ArcSlash.PART_BODY]) + 1) % place_n
		while w_tile == int(tiles[ArcSlash.PART_TRAIL0]):
			w_tile = (w_tile + 1) % place_n
		var w_o: int = w_tile * 12
		var keep2: PackedFloat32Array = bn.place.slice(w_o, w_o + 9)
		bn.place[w_o] = 1.0
		bn.place[w_o + 1] = 0.0
		bn.place[w_o + 2] = 0.5
		bn.place[w_o + 3] = 2.0
		bn.place[w_o + 4] = 0.75
		bn.place[w_o + 5] = 0.5
		bn.place[w_o + 6] = 0.11
		bn.place[w_o + 7] = 0.22
		bn.place[w_o + 8] = 0.33
		var rot := 0.9273
		var cs := cos(rot)
		var sn := sin(rot)
		var sz := 3.0
		var tr := 0.5 * sz
		var bx := 1.0 * tr
		var by := 0.0 * tr
		var sx := 0.75 * 2.0 * sz
		var sy := 0.5 * 2.0 * sz
		var pos := Vector2(-14.0, 26.0)
		var inst0: int = s._inst_slot * ArcSlash.PART_COUNT + ArcSlash.PART_TRAIL0
		var ii: int = inst0 * 12
		layer.write(inst0, pos, rot, sz, w_tile, 0.8)
		var want: Array = [cs * sx, -sn * sy, pos.x + bx * cs - by * sn, sn * sx, cs * sy,
			pos.y + bx * sn + by * cs, 0.11, 0.22, 0.33, 0.8]
		var got: Array = [layer._buf[ii], layer._buf[ii + 1], layer._buf[ii + 3], layer._buf[ii + 4],
			layer._buf[ii + 5], layer._buf[ii + 7], layer._buf[ii + 8], layer._buf[ii + 9],
			layer._buf[ii + 10], layer._buf[ii + 11]]
		for j in range(10):
			if absf(float(got[j]) - float(want[j])) > 1e-6:
				bad += 1
				if first == "":
					first = "write 布局浮点 %d" % j
		bn.place[w_o + 6] = 0.9
		bn.place[w_o + 7] = 0.8
		bn.place[w_o + 8] = 0.7
		layer.write(inst0, pos, rot, sz, w_tile, 0.8)
		if absf(layer._buf[ii + 8] - 0.11) > 1e-6 or int(layer._tile_of[inst0]) != w_tile:
			bad += 1
			if first == "":
				first = ("write 同格号颜色应跳过（_tile_of 命中）：buf[8]=%s tile_of=%d 期望格 %d"
					% [str(layer._buf[ii + 8]), int(layer._tile_of[inst0]), w_tile])
		for j in range(9):
			bn.place[w_o + j] = keep2[j]
		s._pose_write()
	else:
		bad += 1
		first = "夹具不就绪 baked=%s layer=%s" % [str(baked), str(layer != null)]
	_check("H3 _pose_write / write 数值锚（受控摆放：实例变换、12 浮点布局、_tile_of 颜色跳过）",
		bad == 0, "bad=%d 首处 %s" % [bad, first])
	await _free_worlds()


# ══ D 窗全程与窗末 ════════════════════════════════════════════════
func _d_sec() -> void:
	print("── D 单窗全程与窗末（含 window_left 恰等于 p_game_delta 的一步） ──")
	var events: Array = [
		{"at": 0, "open": [0, 0.5, -1, -1.0]},
		{"at": 20, "setleft": [0, DT]},
		{"at": 34, "open": [0, 1.1, 3, -1.0]},
	]
	var cfg := {"slots": [{"echo_ratio": 0.5, "block_chance": 0.0}]}
	var fxs: Array = [_make_world(0, cfg), _make_world(1, cfg)]
	var res: Dictionary = await _pair_drive(fxs, [0, 1], 46, events, [])
	await _free_worlds()
	var bad: Array = res["bad"]
	var cov: Dictionary = res["cov"]
	_check("D1 单窗全程逐步对拍不符 0（开窗→窗末→回斩→重开，46 步）", bad.is_empty() and bool(res["baked"]),
		"%d 处，首处 %s" % [bad.size(), str(bad[0]) if bad.size() > 0 else "无"])
	var end_n: int = int(cov["end_fall"]) + int(cov["end_tick"])
	_check("D2 窗末一次性动作两臂都执行：窗末转回原路径 ≥ 2 次（自然窗末 + 恰 DT 边界步）、回斩子窗开过",
		end_n >= 2 and int(cov["child_seen"]) > 0, _cov_line(cov))
	var b_ok := false
	var b_info := "route 缺步"
	var rb: Dictionary = res["route"][1]
	if rb.has(20):
		var r: Dictionary = rb[20]
		b_ok = int(r["tick"]) == int(r["probes"]) and int(r["fast"]) == 0
		b_info = "边界步路由 tick=%d fast=%d armed=%d probes=%d" % [int(r["tick"]), int(r["fast"]),
			int(r["armed"]), int(r["probes"])]
	_check("D3 window_left 恰等于 p_game_delta 的那一步：快路径前置判断不成立、两臂都直接走 tick",
		b_ok, b_info)


# ══ G 回滚开关三态路由 ════════════════════════════════════════════
func _g_sec() -> void:
	print("── G 回滚开关三态路由（探针计数） ──")
	var events: Array = [
		{"at": 0, "open": [0, 0.3, -1, -1.0]},
		{"at": 8, "open": [1, 1.7, 2, -1.0]},
		{"at": 24, "open": [0, 2.4, -1, -1.0]},
	]
	var cfg := {"slots": [{}, {"block_chance": 0.0}]}
	var res0: Dictionary = await _run_pair("G1 override=0 vs override=1 对拍（26 步）", cfg, events,
		26, [0, 1], [], true)
	var fxs: Array = [_make_world(1, cfg), _make_world(-1, cfg)]
	var res_auto: Dictionary = await _pair_drive(fxs, [1, -1], 26, events, [])
	await _free_worlds()
	var bad_auto: Array = res_auto["bad"]
	_check("G2 override=-1 与 override=1 对拍不符 0", bad_auto.is_empty(),
		"%d 处，首处 %s" % [bad_auto.size(), str(bad_auto[0]) if bad_auto.size() > 0 else "无"])
	var ok0 := true
	var ok1 := true
	var info := ""
	for step in range(26):
		var r0: Dictionary = res0["route"][0][step]
		if int(r0["fast"]) != 0 or int(r0["tick"]) != int(r0["probes"]):
			ok0 = false
			info = "ov0 步 %d 路由 %s" % [step, str(r0)]
		var r1: Dictionary = res0["route"][1][step]
		var exec1: int = int(r1["fast"]) - int(r1["fall"])
		if int(r1["tick"]) + exec1 != int(r1["probes"]) or exec1 != int(r1["armed"]):
			ok1 = false
			info = "ov1 步 %d 路由 %s" % [step, str(r1)]
	_check("G3 路由计数：ov=0 每窗每步恰一次 tick 且零次进 _tick_fast；ov=1 开窗窗恰一次快路径（窗末直接 tick）",
		ok0 and ok1, info)


# ══ E 配置矩阵 ════════════════════════════════════════════════════
func _base_events() -> Array:
	return [
		{"at": 0, "open": [0, 0.3, 1, -1.0]},
		{"at": 0, "open": [1, 2.0, -1, -1.0]},
		{"at": 4, "child": [[0], 0.6, false, 3, -1.0]},
		{"at": 4, "child": [[0], 1.9, true, 4, -1.0]},
		{"at": 12, "child": [[0, 0], 1.2, false, 5, -1.0]},
		{"at": 18, "open": [1, 0.7, 6, 230.0]},
		{"at": 26, "child": [[1], 2.2, true, 7, 200.0]},
		{"at": 30, "open": [0, 1.5, -1, -1.0]},
		{"at": 40, "open": [1, 2.8, 8, -1.0]},
		{"at": 52, "child": [[0], 0.1, false, 9, -1.0]},
		{"every": 9, "move": [3.5, -2.25, 0.05]},
	]


func _e_sec() -> void:
	print("── E 配置矩阵（trim/质量/质变/反向/中心/消弹/两层子件/不连续槽号，%d 步） ──" % E_STEPS)
	var ev := _base_events()
	await _run_pair("E1 基准：桌面 fx2 trim 关 质变 双向扫 显式+INF 中心 三层子件",
		{"t2": true, "slots": [{}, {}], "radii": [230.0, 200.0]}, ev, E_STEPS, [0, 1, -1], [], true)
	var m2 := await _run_pair("E2 trim 开（档位 3）：残影刀全不画",
		{"boost": 1, "tier": 3, "t2": true, "slots": [{}, {}], "radii": [230.0, 200.0]},
		ev, E_STEPS, [0, 1], [], true)
	_check("E2 覆盖自证：trim 臂 trail 只出现 0、快路径确有执行",
		(m2["cov"]["trail_seen"] as Dictionary).keys() == [0] and int(m2["cov"]["fast_exec"]) > 0,
		_cov_line(m2["cov"]))
	var m3 := await _run_pair("E3 fx0 + 水晶元素：拖尾 1 把",
		{"fx": 0, "elem": true, "slots": [{}, {}], "radii": [230.0, 200.0]}, ev, E_STEPS, [0, 1], [], true)
	var t3: Dictionary = m3["cov"]["trail_seen"]
	var t3_ok := t3.has(1)
	for v in t3.keys():
		if int(v) > 1:
			t3_ok = false
	_check("E3 覆盖自证：fx0 水晶臂 trail ⊆ {0,1} 且出现过 1", t3_ok, _cov_line(m3["cov"]))
	var m4 := await _run_pair("E4 手机档 fx2（质量钳 1）+ 概率消弹 0.5（非 nullify 挡弹域）",
		{"mobile": 1, "slots": [{}, {"block_chance": 0.5, "nullify": false}]},
		ev, E_STEPS, [0, 1], [], true)
	_check("E4 覆盖自证：概率消弹调用出现过", int(m4["cov"]["nullify"]) > 0, _cov_line(m4["cov"]))
	await _run_pair("E5 本体槽号不连续（3 / 7）",
		{"inst": [3, 7], "slots": [{}, {"block_chance": 0.0}]}, ev, E_STEPS, [0, 1], [], true)
	var m6 := await _run_pair("E6 fx1 + 概率 1.0 nullify 确定性消弹",
		{"fx": 1, "slots": [{}, {"block_chance": 1.0, "nullify": true}]}, ev, E_STEPS, [0, 1], [], true)
	_check("E6 覆盖自证：确定性消弹调用过、窗末转回出现过",
		int(m6["cov"]["nullify"]) > 0 and int(m6["cov"]["end_fall"]) > 0, _cov_line(m6["cov"]))


# ══ B 三个盲区 ════════════════════════════════════════════════════
func _b_sec() -> void:
	print("── B 实施方未覆盖的三个盲区 ──")
	await _b1_move()
	await _b1_crystal()
	await _b2_respawn()
	await _b2_reslot()
	await _b3_gen()


func _b_events_open2() -> Array:
	# 槽 0 / 槽 1 都开窗（槽 0 先驱动）；步 10 窗中途清 _struck → 敌再次命中 → 钩子触发
	# （残影刀已画出的中段，水晶翻转 / 挪宿主的偏差可观察）
	return [
		{"at": 1, "open": [0, 0.0, 1, -1.0]},
		{"at": 1, "open": [1, 2.5, -1, -1.0]},
		{"at": 10, "unstruck": [0]},
		{"at": 28, "open": [0, 1.2, 2, -1.0]},
		{"at": 44, "open": [1, 0.4, -1, -1.0]},
	]


func _b_judge(p_res: Dictionary, p_step_allowed: Array, p_max_step: int, p_free_allowed: Array,
		p_name: String) -> void:
	# p_step_allowed：只许出现在突变步（≤ p_max_step）的字段；p_free_allowed：缓存类披露字段
	# （不限定步——滞后持续到该窗首次成为首个满足前置判断的槽为止）
	var bad: Array = p_res["bad"]
	var soft_by_step: Dictionary = p_res["soft_by_step"]
	var steps: Array = soft_by_step.keys()
	var fields_ok := true
	var step_bounded := true
	var first := ""
	for k in steps:
		for msg in soft_by_step[k]:
			var fld := _fld_of(String(msg))
			if fld in p_free_allowed:
				continue
			if not (fld in p_step_allowed):
				fields_ok = false
				if first == "":
					first = String(msg)
			elif int(k) > p_max_step:
				step_bounded = false
				if first == "":
					first = String(msg)
	var any_step := false
	for k in steps:
		for msg in soft_by_step[k]:
			if _fld_of(String(msg)) in p_step_allowed:
				any_step = true
	_check(("%s：突变步字段 %s 只在 ≤%d 步出现且至少一次；缓存类披露字段 %s 不限定步；其余全同"
		% [p_name, str(p_step_allowed), p_max_step, str(p_free_allowed)]),
		bad.is_empty() and fields_ok and step_bounded and (any_step or not p_step_allowed.is_empty()
		or not p_free_allowed.is_empty()),
		"%d 处不符；差异步 %s；越界字段 %s" % [bad.size(), str(steps), first])


func _b1_move() -> void:
	print("── B1a 同一步内命中链挪宿主（holder.position += (38, -26)，第 2 次命中触发） ──")
	var res: Dictionary = await _run_pair("B1a 挪宿主：两臂对比（披露项 = position / 实例缓冲）",
		{"slots": [{}, {"block_chance": 0.0}], "targets": 2, "pipeline": true, "hook": "move_host"},
		_b_events_open2(), 70, [0, 1], ["pos.x", "pos.y", "layer.buf"], false)
	_b_judge(res, ["pos.x", "pos.y", "layer.buf"], 30, [], "B1a 判定")
	print("INFO | B1a 披露差异步：%s" % str(res["soft_by_step"].keys()))


func _b1_crystal() -> void:
	print("── B1b 同一步内换元素（清元素词条 + 世代 bump → 水晶判翻转，fx0 + trim 关） ──")
	var step_allowed: Array = ["trail", "rot1", "layer.buf"]
	var free_allowed: Array = ["tint_gen", "tint.r", "tint.g", "tint.b", "tint.a", "tint_elem"]
	var allowed: Array = []
	allowed.append_array(step_allowed)
	allowed.append_array(free_allowed)
	var res: Dictionary = await _run_pair("B1b 水晶翻转：两臂对比（披露项 = 拖尾把数/rot1/实例缓冲/tint 缓存）",
		{"fx": 0, "elem": true, "slots": [{}, {"block_chance": 0.0}], "targets": 2,
		"pipeline": true, "hook": "crystal_off"},
		_b_events_open2(), 70, [0, 1], allowed, false)
	_b_judge(res, step_allowed, 12, free_allowed, "B1b 判定")
	print("INFO | B1b 披露差异步：%s" % str(res["soft_by_step"].keys()))


func _b2_respawn() -> void:
	print("── B2a 命中链中途重铺刀窗池（第 2 次命中触发 _respawn_slash_pool） ──")
	var res: Dictionary = await _run_pair("B2a 重铺刀窗池：两臂对比（预期全同且无脚本错误）",
		{"slots": [{}, {"block_chance": 0.0}], "targets": 2, "pipeline": true, "hook": "respawn"},
		_b_events_open2(), 70, [0, 1], [], true)
	_check("B2a 判定：重铺后半段快路径与原路径全同（含被重铺的本件与后续槽）",
		res["bad"].is_empty() and _soft_n(res) == 0, "%d 处不符" % res["bad"].size())


func _b2_reslot() -> void:
	print("── B2b 命中链中途换本件槽（_baked_set / _inst_slot 换成槽 1 的集合与 9 号槽） ──")
	var res: Dictionary = await _run_pair("B2b 换本件槽：两臂对比（预期全同）",
		{"slots": [{}, {"block_chance": 0.0}], "targets": 2, "pipeline": true, "hook": "reslot"},
		_b_events_open2(), 70, [0, 1], [], true)
	_check("B2b 判定：换槽后半段（写实例用新槽号新格号）两臂全同",
		res["bad"].is_empty() and _soft_n(res) == 0, "%d 处不符" % res["bad"].size())


func _b3_gen() -> void:
	print("── B3 词条世代跑动中变化（步间 +1：追加 FIR 词条 + bump_runtime_generation） ──")
	var allowed: Array = ["tint_gen", "tint.r", "tint.g", "tint.b", "tint.a", "tint_elem"]
	var events: Array = _base_events()
	events.append({"at": 13, "bump": []})
	var res: Dictionary = await _run_pair("B3 词条世代变化：两臂对比（披露项 = tint 三件套）",
		{"slots": [{}, {"block_chance": 0.0}], "radii": [230.0, 200.0]},
		events, 90, [0, 1], allowed, false)
	_b_judge(res, [], 0, allowed, "B3 判定")
	# 实际读到的刀光颜色（走 _live_blade_tint，世代校验读口）：跑完后两臂逐窗相等
	var ev2: Array = _base_events()
	ev2.append({"at": 13, "bump": []})
	var fx_pair: Array = [_make_world(0, {"slots": [{}, {"block_chance": 0.0}]}),
		_make_world(1, {"slots": [{}, {"block_chance": 0.0}]})]
	await _pair_drive(fx_pair, [0, 1], 30, ev2, [])
	var tint_bad := 0
	var tint_first := ""
	var la: Array = fx_pair[0].all_slashes()
	var lb: Array = fx_pair[1].all_slashes()
	if la.size() == lb.size():
		for i in range(la.size()):
			var ca: Color = (la[i] as ArcSlash)._live_blade_tint()
			var cb: Color = (lb[i] as ArcSlash)._live_blade_tint()
			if ca != cb:
				tint_bad += 1
				if tint_first == "":
					tint_first = "窗 %d：%s / %s" % [i, str(ca), str(cb)]
	else:
		tint_bad += 1
		tint_first = "窗数不一致"
	_check("B3 实际读色（_live_blade_tint 世代校验读口）两臂全同", tint_bad == 0,
		"%d 处，首处 %s" % [tint_bad, tint_first])
	await _free_worlds()


# ══ F 步内常量缓存 ════════════════════════════════════════════════
func _f_sec() -> void:
	print("── F 步内常量缓存（trim / fx_quality 同帧翻转、跨步更新、帧戳不走时读旧值） ──")
	var fx := _make_world(0, {"fx": 2, "boost": 1, "tier": 0, "t2": true, "elem": true,
		"slots": [{}, {}, {}, {}], "bullets": false})
	var baked: bool = await _bake_ready()
	var ok := baked and fx.slots.size() == 4
	var first := ""
	if ok:
		var w: OrbitWeapon = fx.w
		var c := _pt(1)
		for i in range(4):
			var s0: ArcSlash = fx.slots[i]
			s0.open_window(0.4, c)
			s0.window_left = OrbitWeapon.SLASH_WINDOW * 0.5
		var inv: Transform2D = w.global_transform.affine_inverse()
		var crystal0: bool = (fx.slots[0] as ArcSlash)._crystal_visual_on()
		GameConfig.advance_frame()
		(fx.slots[0] as ArcSlash)._fast_consts()
		var trim0: bool = ArcSlash._fast_trim
		var q0: int = ArcSlash._fast_quality
		if trim0 != false or q0 != 2:
			ok = false
			first = "首帧缓存 trim=%s q=%d（期望 false/2）" % [str(trim0), q0]
		(fx.slots[3] as ArcSlash).tick(DT, c)                    # 翻转前原路径读口（参照值）
		var trail_ref: int = (fx.slots[3] as ArcSlash).wp_trail_drawn
		PerfGovernor.load_tier_override = 3                      # 同一步内翻转 trim → 真
		Meta.set_setting("fx_quality", 0)
		(fx.slots[1] as ArcSlash)._tick_fast(DT, c, inv, ArcSlash._fast_trim, ArcSlash._fast_quality, crystal0)
		var trail_fast: int = (fx.slots[1] as ArcSlash).wp_trail_drawn
		(fx.slots[2] as ArcSlash).tick(DT, c)                    # 原路径：window_pose 现读 → trim 真 → 0
		var trail_fresh: int = (fx.slots[2] as ArcSlash).wp_trail_drawn
		if trail_fast != trail_ref or trail_fresh != 0 \
				or ArcSlash._fast_trim != false or ArcSlash._fast_quality != 2:
			ok = false
			first = ("同帧翻转后快路径 trail=%d 参照=%d 原路径=%d 缓存 trim=%s q=%d"
				% [trail_fast, trail_ref, trail_fresh, str(ArcSlash._fast_trim), ArcSlash._fast_quality])
		GameConfig.advance_frame()                               # 跨步：缓存重算
		(fx.slots[0] as ArcSlash)._fast_consts()
		if ArcSlash._fast_trim != true or ArcSlash._fast_quality != 0:
			ok = false
			first = "跨步缓存 trim=%s q=%d（期望 true/0）" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
		GameConfig.mobile_override = 1                           # 手机档质量钳 1
		Meta.set_setting("fx_quality", 2)
		GameConfig.advance_frame()
		(fx.slots[0] as ArcSlash)._fast_consts()
		if ArcSlash._fast_quality != 1:
			ok = false
			first = "手机档缓存 q=%d（期望钳 1）" % ArcSlash._fast_quality
		GameConfig.mobile_override = 0
		PerfGovernor.load_tier_override = 0                      # 帧戳不走：翻转后缓存保持旧值
		Meta.set_setting("fx_quality", 2)
		var trim_before: bool = ArcSlash._fast_trim
		var q_before: int = ArcSlash._fast_quality
		(fx.slots[0] as ArcSlash)._fast_consts()
		if ArcSlash._fast_trim != trim_before or ArcSlash._fast_quality != q_before:
			ok = false
			first = "帧戳不走时缓存被重算 trim=%s q=%d" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
		GameConfig.advance_frame()                               # 恢复：跨步即新值
		(fx.slots[0] as ArcSlash)._fast_consts()
		if ArcSlash._fast_trim != false or ArcSlash._fast_quality != 2:
			ok = false
			first = "恢复后缓存 trim=%s q=%d（期望 false/2）" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
	else:
		first = "夹具不就绪 baked=%s" % str(baked)
	_check("F 步内常量缓存：同帧翻转后快路径仍用旧值、原路径现读新值；跨步重算；帧戳不走读旧值；手机档钳 1",
		ok, first)
	await _free_worlds()
