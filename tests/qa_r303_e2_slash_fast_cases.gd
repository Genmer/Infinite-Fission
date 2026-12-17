# tests/qa_r303_e2_slash_fast_cases.gd
# R303 E2 用例体：烘焙路径快路径 _tick_fast（含整窗批量写 write_window）与原路径 tick 逐步对拍。
# 做法：三份设置相同的夹具 A / B / C（tick_fast_override = 0 原路径 / 1 强制开 / -1 自动），每步施加同一批操作
# （开窗、开子件、挪宿主），各自经 OrbitWeapon._on_tick_post 推进一步，步后逐刀窗、逐宿主绘制节点逐项比较
# （浮点按位，不设容差）。刀窗与子斩槽都是 ProbeSlash：记 tick / _tick_fast / 转回 tick /
# _nullify_enemy_bullets 的次数与入参。烘焙走 bake_provider_override 桩；收尾还原全部静态并释放夹具。
extends RefCounted

const MeleeBake := preload("res://scripts/render/melee_bake.gd")
const MeleeLayer := preload("res://scripts/render/melee_batch_layer.gd")
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const DT := 1.0 / 60.0
const CHILD_PRE := 48                                 # 每份夹具预填的子斩槽数（都是 ProbeSlash）
const CENTER := Vector2(430.0, 530.0)                 # 窗中心基准（世界坐标）
const F_NAMES: Array = [                              # _pack_slash 的浮点顺序（报首处不符用）
	"position.x", "position.y", "window_left", "_echo_left", "_echo_center.x", "_echo_center.y",
	"_echo_facing", "facing", "strike_center.x", "strike_center.y", "slash_radius", "arc_deg",
	"wp_bscale", "wp_sweep", "wp_rot[0]", "wp_rot[1]", "wp_rot[2]", "wp_rot[3]", "_dash_radius",
	"_bc_cache", "last_chance", "last_center.x", "last_center.y",
	"_tint_cache.r", "_tint_cache.g", "_tint_cache.b", "_tint_cache.a",
	"_dash_tint.r", "_dash_tint.g", "_dash_tint.b", "_dash_tint.a",
]
const I_NAMES: Array = ["_expire_fired", "_dash_shown", "_nullify_ctr", "wp_trail_drawn", "wp_lead_drawn",
	"子件数", "_inst_slot", "slot_index", "generation", "_baked_on", "visible", "_tint_gen",
	"_tint_elem", "_bc_gen", "_slot_pooled"]


class StubProvider extends RefCounted:
	var tex: ImageTexture

	func _init() -> void:
		var img := Image.create(4, 4, false, Image.FORMAT_RGBA8)
		img.fill(Color.WHITE)
		tex = ImageTexture.create_from_image(img)

	func feed(_p_key: String) -> Texture2D:
		return tex


class StubBulletGrid extends SpaceGrid:
	# 空弹场替身：记被查询次数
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
	# 命中链里 DamageContext.target 是 Enemy 类型化字段：候选得是真 Enemy（qa_r301_r5_hit_burst 同款桩）
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


class ProbeSlash extends ArcSlash:
	# tick_n = 直接走 tick 的次数；fast_n = 进入 _tick_fast 的次数；fall_n = 其中转回 tick 的次数；
	# nullify_n / last_* = _nullify_enemy_bullets 的次数与入参。sink = 路由用例里 tick 只计数不执行。
	var tick_n: int = 0
	var fast_n: int = 0
	var fall_n: int = 0
	var nullify_n: int = 0
	var last_chance: float = -1.0
	var last_center := Vector2.ZERO
	var in_fast := false
	var sink := false

	func tick(p_game_delta: float, p_center: Vector2) -> void:
		if in_fast:
			fall_n += 1
		else:
			tick_n += 1
		if not sink:
			super(p_game_delta, p_center)

	func _tick_fast(p_game_delta: float, p_center: Vector2, p_inv_xform: Transform2D,
			p_trim: bool, p_quality: int, p_crystal: bool) -> void:
		fast_n += 1
		in_fast = true
		super(p_game_delta, p_center, p_inv_xform, p_trim, p_quality, p_crystal)
		in_fast = false

	func _nullify_enemy_bullets(p_center: Vector2, p_chance: float) -> void:
		nullify_n += 1
		last_center = p_center
		last_chance = p_chance
		super(p_center, p_chance)


class Fixture extends RefCounted:
	var holder: Node2D = null
	var troot: Node2D = null
	var w: OrbitWeapon = null
	var grid: SpaceGrid = null
	var bgrid: StubBulletGrid = null
	var slots: Array = []
	var ov: int = 0

	func all_slashes() -> Array:
		# 本体槽 + 子件树（_slash_pool 序、_child_slashes 序）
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


class Tally extends RefCounted:
	var bad: int = 0
	var where: String = ""
	var first: String = ""

	func miss(p_where: String, p_detail: String) -> void:
		bad += 1
		if where == "":
			where = p_where
			first = p_detail


class LayerB extends "res://scripts/render/melee_batch_layer.gd":
	# write_window 的另一种实现形式（对照计时用）：单实例主体抽成 _write_inst，整窗写调它 6 次
	func write_window_b(p_base: int, p_pos: Vector2, p_bscale: float, p_sweep: float, p_tip_rot: float,
			p_tip_size: float, p_rot: Array[float], p_trail_drawn: int, p_lead_drawn: int,
			p_tiles: PackedInt32Array) -> void:
		for k in range(WINDOW_PARTS):
			var i := p_base + k
			if i < 0 or i >= _count:
				continue
			var rot := 0.0
			var size := 0.0
			var tile := -1
			if k < 2:
				if k < p_trail_drawn:
					rot = p_rot[k]
					size = p_bscale
					tile = p_tiles[k]
			elif k < 4:
				if k - 2 < p_lead_drawn:
					rot = p_rot[k]
					size = p_bscale
					tile = p_tiles[k]
			elif k == 4:
				rot = p_sweep
				size = p_bscale
				tile = p_tiles[4]
			else:
				rot = p_tip_rot
				size = p_tip_size
				tile = p_tiles[5]
			_write_inst(i, p_pos, rot, size, tile, 1.0)

	func _write_inst(p_i: int, p_pos: Vector2, p_rot: float, p_size: float, p_tile: int,
			p_alpha: float) -> void:
		if p_i < 0 or p_i >= _count:
			return
		var o := p_i * 12
		if p_tile < 0:
			_buf[o] = 0.0
			_buf[o + 1] = 0.0
			_buf[o + 4] = 0.0
			_buf[o + 5] = 0.0
			_tile_of[p_i] = -1
			_dirty = true
			return
		var p := Bake.place()
		var t := p_tile * 12
		if t + 9 > p.size():
			return
		var tr := p[t + 2] * p_size
		var cs := cos(p_rot)
		var sn := sin(p_rot)
		var bx := p[t] * tr
		var by := p[t + 1] * tr
		var sx := p[t + 4] * p[t + 3] * p_size
		var sy := p[t + 5] * p[t + 3] * p_size
		_buf[o] = cs * sx
		_buf[o + 1] = -sn * sy
		_buf[o + 3] = p_pos.x + bx * cs - by * sn
		_buf[o + 4] = sn * sx
		_buf[o + 5] = cs * sy
		_buf[o + 7] = p_pos.y + bx * sn + by * cs
		_buf[o + 11] = p_alpha
		if _tile_of[p_i] != p_tile:
			_buf[o + 8] = p[t + 6]
			_buf[o + 9] = p[t + 7]
			_buf[o + 10] = p[t + 8]
			_tile_of[p_i] = p_tile
		_dirty = true


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _prov: StubProvider = null
var _fixtures: Array = []                            # 待释放的夹具
var _ev_bad: Array = []


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _wait(p_frames: int) -> void:
	for i in range(p_frames):
		await tree.process_frame


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"mobile": GameConfig.mobile_override, "bake": MeleeBake.bake_override,
		"first": MeleeBake.in_battle_first_bake, "frames": MeleeBake.battle_bake_frames,
		"gap": MeleeBake.upload_gap_msec, "ov": ArcSlash.tick_fast_override, "ff": ArcSlash._fast_frame,
		"pool": ArcSlash.child_slot_pool_enabled, "host": ArcSlash.host_pool_override,
		"cap": ArcSlash.child_slot_max_override, "empty": ArcSlash.bullet_empty_early_out,
		"judge": ArcSlash.judge_skip_override, "deepcut": ArcSlash.deep_cut_override,
		"share": ArcSlash.cascade_share_override, "ctx": ArcSlash.ctx_reuse_override,
		"dup": ArcSlash.dup_hit_skip, "field": OrbitField.field_bake_override,
		"boost": PerfGovernor.boost_override, "tier": PerfGovernor.load_tier_override,
		"fx": Meta.settings("fx_quality")}
	_check("0 默认 tick_fast_override == -1（自动即开）且 tick_fast_on() 为真",
		ArcSlash.tick_fast_override == -1 and ArcSlash.tick_fast_on(), str(ArcSlash.tick_fast_override))
	PerfGovernor.set_process(false)
	MeleeBake.reset_for_tests()
	_prov = StubProvider.new()
	MeleeBake.bake_override = 1
	MeleeBake.in_battle_first_bake = true
	MeleeBake.bake_provider_override = Callable(_prov, &"feed")
	MeleeBake.state_provider_override = Callable()
	OrbitField.field_bake_override = -1
	ArcSlash.child_slot_pool_enabled = true
	ArcSlash.host_pool_override = 1                 # 电脑档默认不分池：这里统一钉成手机口径
	ArcSlash.child_slot_max_override = 96           # 电脑档默认上限 16：同上
	ArcSlash.bullet_empty_early_out = true
	ArcSlash.judge_skip_override = -1
	ArcSlash.deep_cut_override = -1
	ArcSlash.cascade_share_override = -1
	ArcSlash.ctx_reuse_override = -1
	ArcSlash.dup_hit_skip = 0
	await _t_to_local()
	await _t_routing()
	await _t_write_window()
	await _t_detector()
	await _t_consts()
	await _scenarios()
	await _diag()
	await _cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


# ── 夹具 ──────────────────────────────────────────────────────────────────
func _apply_cfg(p_cfg: Dictionary) -> void:
	GameConfig.mobile_override = int(p_cfg["mobile"])
	Meta.set_setting("fx_quality", int(p_cfg["fx"]))
	PerfGovernor.boost_override = int(p_cfg["boost"])
	PerfGovernor.load_tier_override = int(p_cfg["tier"])
	MeleeBake.bake_override = 1
	ArcSlash.tick_fast_override = -1
	ArcSlash._fast_frame = -1                    # 步内常量缓存按帧戳键：换设置后强制重算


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


func _radii_of(p_events: Array) -> Array:
	# 操作里显式给出的窗半径（开窗第 4 项 / 开子件第 6 项，> 0 才算）
	var out: Array = []
	for ev in p_events:
		for kind in ["open", "child"]:
			if not ev.has(kind):
				continue
			var a: Array = ev[kind]
			var r: float = float(a[a.size() - 1])
			if r > 0.0 and not out.has(r):
				out.append(r)
	return out


func _make_world(p_ov: int, p_cfg: Dictionary) -> Fixture:
	var fx := Fixture.new()
	fx.ov = p_ov
	var holder := Node2D.new()
	holder.position = Vector2(137.25, -88.5)
	holder.rotation = 0.37
	holder.scale = Vector2(1.21, 0.83)
	tree.root.add_child(holder)
	fx.holder = holder
	var w := OrbitWeapon.new()
	w.setup(load(W9_PATH), null, {})
	w.level = int(p_cfg["level"])
	w._invalidate_panel()
	w.transcended = bool(p_cfg["t2"])
	if bool(p_cfg["elem"]):
		w.trait_stack.traits.append(_elem_trait(GameConst.Element.FIR))
	var with_grid: bool = not bool(p_cfg.get("nogrid", false))
	var grid: SpaceGrid = null
	var bgrid: StubBulletGrid = null
	if with_grid:
		grid = SpaceGrid.new()
		grid.configure(Vector2(720.0, 1280.0), 192.0)
		bgrid = StubBulletGrid.new()
	fx.grid = grid
	fx.bgrid = bgrid
	w.enemy_grid = grid
	w._bake_sync()
	holder.add_child(w)
	w.position = Vector2(12.5, 30.25)
	fx.w = w
	var n_targets: int = int(p_cfg["targets"])
	if n_targets > 0:
		var troot := Node2D.new()
		tree.root.add_child(troot)
		fx.troot = troot
		var targets: Array[Node2D] = []
		for i in range(n_targets):
			var t := StubEnemy.new()
			t.uid = 7000 + i
			t.hitbox_r = 12.0
			t.hp = 1.0e9
			t.max_hp = 1.0e9
			t.position = CENTER + Vector2(34.0 * float(i % 3) - 30.0, 27.0 * float(floori(float(i) / 3.0)) - 24.0)
			troot.add_child(t)
			targets.append(t)
		grid.rebuild(targets)
	var bullets: bool = bool(p_cfg.get("bullets", true))
	# 本体槽：同 OrbitWeapon._ensure_slash_instance 的装配，只是换成 ProbeSlash
	var overrides: Array = p_cfg["slots"]
	for i in range(overrides.size()):
		var params: Dictionary = w._slash_spawn_params()
		params.merge(overrides[i], true)
		var s := ProbeSlash.new()
		s.name = "ArcSlash%d" % i
		s._inst_slot = i if i < OrbitWeapon.BAKE_BODY_SLOTS else -1
		w.add_child(s)
		s.weapon = w
		s.enemy_grid = grid
		s.enemy_bullet_grid = bgrid if bullets else null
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
		c.enemy_bullet_grid = bgrid if bullets else null
		c.spawn(w._slash_spawn_params())
		w._child_free.append(c)
	# 预登记键：两个质变态 × 用到的半径（含各代子斩半径——bake_register 递推 ×CHILD_RADIUS_RATIO）
	var radii: Array = [w.effective_slash_radius()]
	for s in fx.slots:
		if not radii.has(s.slash_radius):
			radii.append(s.slash_radius)
	for r in p_cfg["radii"]:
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


func _bake_ready() -> bool:
	for i in range(40):
		await _wait(2)
		if MeleeBake.pending() == 0:
			break
	var st: Dictionary = MeleeBake.stats()
	return MeleeBake.pending() == 0 and int(st["failed"]) == 0 and int(st["wait_upload"]) == 0 \
		and int(st["ready"]) > 0


func _free_worlds() -> void:
	for fx: Fixture in _fixtures:
		if is_instance_valid(fx.holder):
			fx.holder.queue_free()
		if fx.troot != null and is_instance_valid(fx.troot):
			fx.troot.queue_free()
	_fixtures.clear()
	await _wait(2)


func _apply_events(p_fx: Fixture, p_step: int, p_events: Array) -> void:
	for ev in p_events:
		var due: bool = int(ev.get("at", -1)) == p_step \
				or (ev.has("every") and p_step % int(ev["every"]) == 0)
		if not due:
			continue
		if ev.has("open"):
			var a: Array = ev["open"]
			var s: ProbeSlash = p_fx.slots[int(a[0])]
			s.open_window(float(a[1]), a[2], float(a[3]))
		elif ev.has("child"):
			var a: Array = ev["child"]
			var parent: ArcSlash = p_fx.slots[int(a[0][0])]
			for j in range(1, a[0].size()):
				if int(a[0][j]) >= parent._child_slashes.size():
					_ev_bad.append("步 %d：子件路径 %s 不存在" % [p_step, str(a[0])])
					return
				parent = parent._child_slashes[int(a[0][j])]
			parent._open_child_slash(a[4], float(a[1]), float(a[2]), bool(a[3]))
			if float(a[5]) > 0.0:
				var c: ArcSlash = parent._child_slashes.back()
				c.slash_radius = float(a[5])
				c.open_window(c.facing, c.strike_center)
		elif ev.has("move"):
			var a: Array = ev["move"]
			p_fx.holder.position += a[0]
			p_fx.w.rotation += float(a[1])
			p_fx.w.scale *= a[2]


# ── 比较 ──────────────────────────────────────────────────────────────────
func _push(p_f: PackedFloat64Array, p_v: float) -> void:
	p_f.push_back(p_v)


func _pack_slash(p_s, p_f: PackedFloat64Array) -> void:
	_push(p_f, p_s.position.x)
	_push(p_f, p_s.position.y)
	_push(p_f, p_s.window_left)
	_push(p_f, p_s._echo_left)
	_push(p_f, p_s._echo_center.x)
	_push(p_f, p_s._echo_center.y)
	_push(p_f, p_s._echo_facing)
	_push(p_f, p_s.facing)
	_push(p_f, p_s.strike_center.x)
	_push(p_f, p_s.strike_center.y)
	_push(p_f, p_s.slash_radius)
	_push(p_f, p_s.arc_deg)
	_push(p_f, p_s.wp_bscale)
	_push(p_f, p_s.wp_sweep)
	for k in range(4):
		_push(p_f, p_s.wp_rot[k])
	_push(p_f, p_s._dash_radius)
	_push(p_f, p_s._bc_cache)
	if p_s is ProbeSlash:
		_push(p_f, p_s.last_chance)
		_push(p_f, p_s.last_center.x)
		_push(p_f, p_s.last_center.y)
	else:
		_push(p_f, -1.0)
		_push(p_f, 0.0)
		_push(p_f, 0.0)
	for i in range(4):
		_push(p_f, p_s._tint_cache[i])
		_push(p_f, p_s._dash_tint[i])


func _f_same(p_a: float, p_b: float) -> bool:
	# 按位：-0.0 与 0.0 分开，NaN 视为不等
	return p_a == p_b and (p_a != 0.0 or 1.0 / p_a == 1.0 / p_b)


func _v2_same(p_a: Vector2, p_b: Vector2) -> bool:
	return _f_same(p_a.x, p_b.x) and _f_same(p_a.y, p_b.y)


func _ints_of(p_s) -> Array:
	return [p_s._expire_fired, p_s._dash_shown, p_s._nullify_ctr, p_s.wp_trail_drawn, p_s.wp_lead_drawn,
		p_s._child_slashes.size(), p_s._inst_slot, p_s.slot_index, p_s.generation, p_s._baked_on,
		p_s.visible, p_s._tint_gen, p_s._tint_elem, p_s._bc_gen, p_s._slot_pooled]


func _cmp_slash(p_a, p_b, p_step: int, p_t: Tally) -> void:
	var tag: String = "刀窗#%d@%d" % [p_a._inst_slot, p_step]
	if p_a._inst_slot != p_b._inst_slot:
		p_t.miss(tag + "._inst_slot", "A=%d B=%d" % [p_a._inst_slot, p_b._inst_slot])
		return
	var ia: Array = _ints_of(p_a)
	var ib: Array = _ints_of(p_b)
	for i in range(ia.size()):
		if ia[i] != ib[i]:
			p_t.miss(tag + "." + str(I_NAMES[i]), "A=%s B=%s" % [str(ia[i]), str(ib[i])])
	var fa := PackedFloat64Array()
	var fb := PackedFloat64Array()
	_pack_slash(p_a, fa)
	_pack_slash(p_b, fb)
	if fa.to_byte_array() != fb.to_byte_array():
		for i in range(fa.size()):
			if not _f_same(fa[i], fb[i]):
				p_t.miss(tag + "." + str(F_NAMES[i]), "A=%s B=%s" % [str(fa[i]), str(fb[i])])
				break
	if p_a is ProbeSlash and p_b is ProbeSlash and p_a.nullify_n != p_b.nullify_n:
		p_t.miss(tag + ".nullify_n", "A=%d B=%d" % [p_a.nullify_n, p_b.nullify_n])
	if p_a._struck != p_b._struck:
		p_t.miss(tag + "._struck", "A=%s B=%s" % [str(p_a._struck), str(p_b._struck)])
	var sa = p_a._baked_set
	var sb = p_b._baked_set
	if (sa == null) != (sb == null):
		p_t.miss(tag + "._baked_set", "空值不一致")
	elif sa != null and (sa.key != sb.key or sa.tiles != sb.tiles):
		p_t.miss(tag + "._baked_set", "键或格号不一致")
	var ca: Array = p_a._child_slashes
	var cb: Array = p_b._child_slashes
	for j in range(mini(ca.size(), cb.size())):
		if ca[j]._inst_slot != cb[j]._inst_slot:
			p_t.miss(tag + ".子件顺序", "第 %d 个：A 槽 %d B 槽 %d" % [j, ca[j]._inst_slot, cb[j]._inst_slot])
			break


func _cmp_layer(p_a: OrbitWeapon, p_b: OrbitWeapon, p_step: int, p_t: Tally) -> void:
	var la: Node2D = p_a.melee_layer()
	var lb: Node2D = p_b.melee_layer()
	if la == null or lb == null:
		p_t.miss("宿主绘制节点@%d" % p_step, "缺层 A=%s B=%s" % [str(la != null), str(lb != null)])
		return
	if la._buf.to_byte_array() != lb._buf.to_byte_array():
		for i in range(la._buf.size()):
			if not _f_same(la._buf[i], lb._buf[i]):
				p_t.miss("宿主绘制节点._buf@%d" % p_step, "槽 %d 部件 %d 浮点 %d：A=%s B=%s"
					% [(i / 12) / 6, (i / 12) % 6, i % 12, str(la._buf[i]), str(lb._buf[i])])
				break
	if la._tile_of != lb._tile_of:
		p_t.miss("宿主绘制节点._tile_of@%d" % p_step, "")
	if la._dirty != lb._dirty:
		p_t.miss("宿主绘制节点._dirty@%d" % p_step, "A=%s B=%s" % [str(la._dirty), str(lb._dirty)])


func _sum(p_list: Array, p_field: StringName) -> int:
	var n := 0
	for s in p_list:
		if s is ProbeSlash:
			n += int(s.get(p_field))
	return n


func _count_armed(p_list: Array) -> int:
	# _tick_fast 前置判断里与刀窗自身有关的几项成立（走烘焙、本步不到窗末、宿主有效）的刀窗数
	var n := 0
	for s in p_list:
		var a: ArcSlash = s
		if a._baked_on and a.window_left > DT and a.weapon != null and is_instance_valid(a.weapon):
			n += 1
	return n


func _note(p_cov: Dictionary, p_key: String, p_v) -> void:
	if not p_cov.has(p_key):
		p_cov[p_key] = {}
	p_cov[p_key][p_v] = true


func _note_cov(p_cov: Dictionary, p_list: Array, p_pre: Dictionary) -> void:
	# p_pre：步前 {实例 id: [tick_n, fall_n, fast_n, window_left]}。列表 = 步后全部刀窗 + 本步被回池的子件
	for s in p_list:
		if not (s is ProbeSlash):
			continue
		var id: int = s.get_instance_id()
		_note(p_cov, "ctr", s._nullify_ctr)
		_note(p_cov, "echo", 1 if s._echo_left >= 0.0 else 0)
		_note(p_cov, "struck", 1 if not s._struck.is_empty() else 0)
		_note(p_cov, "nullify", 1 if s.nullify_n > 0 else 0)
		if not p_pre.has(id):
			continue
		var st: Array = p_pre[id]
		var ended: bool = float(st[3]) > 0.0 and float(st[3]) <= DT      # 步前：本步走到窗末
		if (s.fast_n - s.fall_n) - (int(st[2]) - int(st[1])) == 1:
			p_cov["fast_steps"] = int(p_cov.get("fast_steps", 0)) + 1
			_note(p_cov, "trail", s.wp_trail_drawn)
			_note(p_cov, "lead", s.wp_lead_drawn)
			_note(p_cov, "rev", 1 if s.sweep_reverse else 0)
			_note(p_cov, "t2", 1 if s.transcended else 0)
			_note(p_cov, "gen", s.generation)
			_note(p_cov, "inf", 1 if s.strike_center == Vector2.INF else 0)
			_note(p_cov, "radius", s.slash_radius)
			_note(p_cov, "chance", s.last_chance)
		if ended and s.fall_n - int(st[1]) == 1:
			p_cov["end_fall"] = int(p_cov.get("end_fall", 0)) + 1     # 子件窗末：_tick_fast 前置判断转回 tick
		if ended and s.tick_n - int(st[0]) == 1:
			p_cov["end_tick"] = int(p_cov.get("end_tick", 0)) + 1     # 本体槽窗末：宿主逐槽调用处直接 tick


func _want(p_cov: Dictionary, p_want: Dictionary, p_miss: Array) -> String:
	# want：key = [值…] 须都出现；key! = 只许出现这些值；key> = [下限]；key# = [最少几种]
	var shown: Array = []
	for k: String in p_want:
		var vals: Array = p_want[k]
		if k.ends_with(">"):
			var nm: String = k.substr(0, k.length() - 1)
			var n: int = int(p_cov.get(nm, 0))
			shown.append("%s=%d" % [nm, n])
			if n < int(vals[0]):
				p_miss.append("%s = %d < %d" % [nm, n, int(vals[0])])
		elif k.ends_with("#"):
			var kinds: String = k.substr(0, k.length() - 1)
			var n2: int = (p_cov.get(kinds, {}) as Dictionary).size()
			shown.append("%s×%d" % [kinds, n2])
			if n2 < int(vals[0]):
				p_miss.append("%s 只出现 %d 种 < %d" % [kinds, n2, int(vals[0])])
		else:
			var key: String = k.trim_suffix("!")
			var seen: Dictionary = p_cov.get(key, {})
			shown.append("%s=%s" % [key, str(seen.keys())])
			for v in vals:
				if not seen.has(v):
					p_miss.append("%s 没出现 %s" % [key, str(v)])
			if k.ends_with("!") and seen.size() != vals.size():
				p_miss.append("%s 只应出现 %s，实际 %s" % [key, str(vals), str(seen.keys())])
	return "；".join(shown)


# ── 逐步对拍 ──────────────────────────────────────────────────────────────
func _scenario(p_sc: Dictionary) -> void:
	var sname: String = p_sc["name"]
	var cfg: Dictionary = _cfg_of(p_sc)
	var events: Array = p_sc["events"]
	var steps: int = int(p_sc["steps"])
	print("── %s ──" % sname)
	_apply_cfg(cfg)
	await _wait(1)
	var fxs: Array = []
	for ov in [0, 1, -1]:
		fxs.append(_make_world(ov, cfg))
	var baked: bool = await _bake_ready()
	var tb := Tally.new()
	var tc := Tally.new()
	var tr := Tally.new()
	var cov := {}
	var ev_bad0: int = _ev_bad.size()
	var max_n: int = 0
	var slash_steps: int = 0
	for step in range(steps):
		GameConfig.advance_frame()                  # 生产 GameLoop 每物理步推进
		var pre: Array = [[], [], []]
		var s0: Array = [[0, 0, 0], [0, 0, 0], [0, 0, 0]]
		var pre_st: Array = [{}, {}, {}]
		var expect_fast: int = -1
		for i in range(3):
			var fx: Fixture = fxs[i]
			_apply_events(fx, step, events)
			pre[i] = fx.all_slashes()
			s0[i] = [_sum(pre[i], &"tick_n"), _sum(pre[i], &"fall_n"), _sum(pre[i], &"fast_n")]
			if i > 0:
				var armed: int = _count_armed(pre[i])
				if i == 1:
					expect_fast = armed
				elif armed != expect_fast:
					tr.miss("C@%d" % step, "满足前置判断的开窗窗数 B=%d C=%d" % [expect_fast, armed])
				for s in pre[i]:
					pre_st[i][s.get_instance_id()] = [s.tick_n, s.fall_n, s.fast_n, s.window_left]
			ArcSlash.tick_fast_override = fx.ov
			fx.w._on_tick_post(DT)
		ArcSlash.tick_fast_override = -1
		var post: Array = [fxs[0].all_slashes(), fxs[1].all_slashes(), fxs[2].all_slashes()]
		max_n = maxi(max_n, post[0].size())
		slash_steps += post[0].size()
		# 路由：每步每个刀窗恰被驱动一次（直接 tick / _tick_fast 转回 tick / 快路径执行）；
		# 快路径实际执行的次数 = 步前满足前置判断的开窗窗数
		var a_drives: int = _sum(pre[0], &"tick_n") - s0[0][0]
		if a_drives != pre[0].size() or _sum(pre[0], &"fast_n") - s0[0][2] != 0:
			tr.miss("A@%d" % step, "原路径：tick %d 次 / 进快路径 %d 次 ≠ 刀窗数 %d"
				% [a_drives, _sum(pre[0], &"fast_n") - s0[0][2], pre[0].size()])
		for i in [1, 2]:
			var d_tick: int = _sum(pre[i], &"tick_n") - s0[i][0]
			var d_fall: int = _sum(pre[i], &"fall_n") - s0[i][1]
			var d_fast: int = _sum(pre[i], &"fast_n") - s0[i][2]
			if d_tick + d_fast != pre[i].size():
				tr.miss("%s@%d" % ["BC"[i - 1], step], "直接 tick %d + 进 _tick_fast %d ≠ 刀窗数 %d"
					% [d_tick, d_fast, pre[i].size()])
			if d_fast - d_fall != expect_fast:
				tr.miss("%s@%d" % ["BC"[i - 1], step], "快路径执行 %d ≠ 满足前置判断的开窗窗数 %d" % [d_fast - d_fall, expect_fast])
		# 逐步对拍：A↔B、A↔C
		if post[0].size() != post[1].size():
			tb.miss("刀窗数@%d" % step, "A=%d B=%d" % [post[0].size(), post[1].size()])
		if post[0].size() != post[2].size():
			tc.miss("刀窗数@%d" % step, "A=%d C=%d" % [post[0].size(), post[2].size()])
		_cmp_layer(fxs[0].w, fxs[1].w, step, tb)
		_cmp_layer(fxs[0].w, fxs[2].w, step, tc)
		for j in range(mini(post[0].size(), post[1].size())):
			_cmp_slash(post[0][j], post[1][j], step, tb)
		for j in range(mini(post[0].size(), post[2].size())):
			_cmp_slash(post[0][j], post[2][j], step, tc)
		var seen: Array = post[1].duplicate()
		for s in pre[1]:
			if not seen.has(s):
				seen.append(s)                       # 本步窗闭回池的子件：步后已不在活动链里
		_note_cov(cov, seen, pre_st[1])
		if step % 10 == 9:
			await tree.process_frame
	await _free_worlds()
	var scale: String = "%d 步、累计 %d 刀窗·步（单步最多 %d 窗）" % [steps, slash_steps, max_n]
	_check("%s｜强制开（override=1）逐步对拍不符 0（%s）" % [sname, scale], tb.bad == 0,
		"%d 处，首处 %s：%s" % [tb.bad, tb.where, tb.first])
	_check("%s｜自动（override=-1）逐步对拍不符 0" % sname, tc.bad == 0,
		"%d 处，首处 %s：%s" % [tc.bad, tc.where, tc.first])
	_check("%s｜路由：每刀窗每步恰被驱动一次，快路径执行数 = 满足前置判断的开窗窗数，烘焙键全就绪" % sname,
		tr.bad == 0 and baked and _ev_bad.size() == ev_bad0,
		"%d 处，首处 %s：%s｜烘焙就绪 %s｜操作异常 %s" % [tr.bad, tr.where, tr.first, str(baked),
		"，".join(_ev_bad.slice(ev_bad0))])
	var miss: Array = []
	var shown: String = _want(cov, p_sc["want"], miss)
	_check("%s｜覆盖自证（%s）" % [sname, shown], miss.is_empty(), "；".join(miss))


func _cfg(p_mobile: int, p_fx: int, p_tier: int, p_boost: int, p_level: int, p_t2: bool, p_elem: bool,
		p_slots: Array, p_targets: int = 0) -> Dictionary:
	return {"mobile": p_mobile, "fx": p_fx, "tier": p_tier, "boost": p_boost, "level": p_level, "t2": p_t2,
		"elem": p_elem, "slots": p_slots, "targets": p_targets, "radii": []}


func _cfg_of(p_sc: Dictionary) -> Dictionary:
	var cfg: Dictionary = (p_sc["cfg"] as Dictionary).duplicate()
	cfg["radii"] = _radii_of(p_sc["events"])
	return cfg


func _child(p_path: Array, p_facing: float, p_rev: bool, p_i: int, p_radius: float = -1.0) -> Dictionary:
	return {"child": [p_path, p_facing, 0.5, p_rev, _pt(p_i), p_radius]}


func _open(p_slot: int, p_facing: float, p_i: int, p_radius: float = -1.0) -> Dictionary:
	var center: Vector2 = Vector2.INF if p_i < 0 else _pt(p_i)
	return {"open": [p_slot, p_facing, center, p_radius]}


func _at(p_step: int, p_ev: Dictionary) -> Dictionary:
	p_ev["at"] = p_step
	return p_ev


func _scenarios() -> void:
	var move7 := {"every": 7, "move": [Vector2(3.5, -2.25), 0.05, 1.01]}
	var move9 := {"every": 9, "move": [Vector2(-2.5, 4.0), -0.04, 0.995]}
	var base5: Array = [{}, {}, {}, {"block_chance": 0.0}, {}]
	var t2_slots: Array = [{}, {}, {"transcended": false, "echo_ratio": 0.0}, {}]
	var deep_slots: Array = [{}, {"block_chance": 0.0}, {"block_chance": 0.3, "nullify": false},
		{"block_chance": 0.6}, {"block_chance": 1.0}]
	# S1 基础：不质变、手机档、残影刀画；三层子件树、正反扫、不同半径、INF 与显式刀位中心
	await _scenario({"name": "S1 基础·不质变·手机档", "steps": 100,
		"cfg": _cfg(1, 1, -1, -1, 1, false, false, base5),
		"events": [
			_at(0, _open(0, 0.3, 1)), _at(0, _open(1, 1.2, -1)), _at(0, _open(2, 2.1, 2, 230.0)),
			_at(3, _open(3, -0.7, -1)),
			_at(6, _child([0], 0.4, false, 3)), _at(6, _child([0], 1.9, true, 4)),
			_at(6, _child([0], -1.1, false, 5, 200.0)),
			_at(14, _child([0, 0], 0.9, true, 6)), _at(14, _child([0, 0], 2.4, false, 7)),
			_at(14, _child([0, 1], 0.2, false, 8)),
			_at(22, _child([2], 0.6, true, 9)), _at(22, _child([2], 2.9, false, 10)),
			_at(30, _open(1, 2.6, -1)), _at(30, _child([3], 1.3, true, 11)),
			_at(44, _open(4, 0.5, 12, 180.0)),
			_at(52, _child([4], 0.1, false, 13)), _at(52, _child([4], 1.5, true, 14)),
			_at(60, _child([1], -0.3, true, 15)), _at(60, _child([1], 0.8, false, 16)),
			_at(66, _open(0, 1.0, 1)), _at(74, _child([0], 2.0, true, 17)),
			_at(80, _open(2, -1.4, -1)), _at(90, _open(3, 0.9, 18)),
			move7],
		"want": {"trail": [0, 1, 2], "lead!": [0], "rev": [0, 1], "t2!": [0], "inf": [0, 1], "gen": [0, 1, 2],
			"nullify": [0, 1], "ctr!": [0], "echo!": [0], "struck!": [0], "radius#": [5],
			"fast_steps>": [400], "end_tick>": [6], "end_fall>": [10]}})
	# S2 质变：前导残影刀；槽 2 是未质变窗；窗末挂账的回斩未到期时再开窗——快路径带着 _echo_left 推进
	await _scenario({"name": "S2 质变·前导残影刀·回斩挂账", "steps": 100,
		"cfg": _cfg(1, 1, -1, -1, 5, true, false, t2_slots),
		"events": [
			_at(0, _open(0, 0.3, 1)), _at(0, _open(1, 2.2, -1)), _at(5, _open(2, -0.4, 2)),
			_at(9, _open(3, 1.0, -1)),
			_at(8, _child([0], 0.4, false, 3)), _at(8, _child([0], 1.6, true, 4)),
			_at(8, _child([0], 2.8, false, 5)),
			_at(12, _child([1], 0.9, true, 6)), _at(12, _child([1], -0.6, false, 7)),
			_at(12, _child([2], 0.3, false, 8)), _at(12, _child([2], 1.4, true, 9)),
			_at(24, _open(1, 1.4, 4)),
			_at(24, _child([0, 0], 1.1, false, 10)), _at(24, _child([0, 0], 2.2, true, 11)),
			_at(24, _child([1, 1], 0.5, true, 12)),
			_at(40, _child([3], 0.7, false, 13)), _at(40, _child([3], 1.9, true, 14)),
			_at(40, _child([0], 0.2, true, 15)),
			_at(48, _open(1, 1.4, 4)), _at(62, _open(0, 2.3, -1)), _at(70, _open(2, 0.6, 5)),
			_at(78, _child([2], 1.2, false, 16)), _at(78, _child([2], 2.7, true, 17)),
			move9],
		"want": {"trail": [0, 1, 2], "lead": [0, 1, 2], "rev": [0, 1], "t2": [0, 1], "inf": [0, 1],
			"gen": [0, 1, 2], "echo": [0, 1], "ctr!": [0], "fast_steps>": [400], "end_tick>": [6], "end_fall>": [12]}})
	# S3 档位 3：残影刀不画（只有本体刀与刀尖弧光）
	await _scenario({"name": "S3 档位3·残影刀不画", "steps": 70,
		"cfg": _cfg(1, 1, 3, 1, 5, true, false, t2_slots),
		"events": [
			_at(0, _open(0, 0.3, 1)), _at(0, _open(1, 2.2, -1)), _at(5, _open(2, -0.4, 2)),
			_at(9, _open(3, 1.0, -1)),
			_at(8, _child([0], 0.4, false, 3)), _at(8, _child([0], 1.6, true, 4)),
			_at(12, _child([1], 0.9, true, 6)), _at(12, _child([2], 0.3, false, 8)),
			_at(24, _child([0, 0], 1.1, false, 10)), _at(40, _child([3], 0.7, false, 13)),
			move9],
		"want": {"trail!": [0], "lead!": [0], "t2": [0, 1], "inf": [0, 1], "gen": [0, 1, 2],
			"fast_steps>": [150], "end_tick>": [3], "end_fall>": [5]}})
	# S4 档位 2（深载）：带敌人（_struck 有内容）、消弹概率 0 / 0.3 / 0.6 / 1.0（_nullify_due 翻相位）
	await _scenario({"name": "S4 档位2·深载·带敌人·消弹概率 0/0.3/0.6/1.0", "steps": 80,
		"cfg": _cfg(1, 1, 2, 1, 3, false, false, deep_slots, 6),
		"events": [
			_at(0, _open(0, 0.1, 1)), _at(0, _open(1, 1.9, 1)), _at(0, _open(2, -1.2, 1)),
			_at(2, _open(3, 0.5, 1)), _at(2, _open(4, 2.6, 1)),
			_at(8, _child([0], 0.4, false, 3)), _at(8, _child([0], 1.1, true, 4)),
			_at(16, _child([2], 0.2, false, 8)), _at(16, _child([3], 1.4, true, 11)),
			_at(26, _child([0, 0], 0.9, true, 6)),
			_at(45, _open(0, 2.2, 1)), _at(45, _open(1, -0.3, 1)), _at(52, _child([1], 0.6, false, 13)),
			move7],
		"want": {"ctr": [0, 1], "struck": [0, 1], "nullify": [0, 1], "gen": [0, 1, 2], "chance#": [3],
			"fast_steps>": [200], "end_tick>": [5], "end_fall>": [4]}})
	# S5 / S6 特效质量档 × 水晶路径（元素池含非 KIN 时 _crystal_visual_on 为真）
	var small: Array = [{}, {}]
	var small_events: Array = [
		_at(0, _open(0, 0.3, 1)), _at(0, _open(1, 2.0, -1)),
		_at(4, _child([0], 0.4, false, 3)), _at(4, _child([0], 1.6, true, 4)),
		_at(9, _child([1], 0.9, false, 6)), _at(12, _child([0, 1], 0.5, true, 7)),
		_at(30, _open(0, 1.4, 2)), _at(36, _child([1], 2.2, true, 8)), move7]
	var quality_runs: Array = [
		["S5a 电脑档·fx=0·水晶开", 0, 0, true, {"trail!": [0, 1]}],
		["S5b 电脑档·fx=0·水晶关", 0, 0, false, {"trail": [0, 1, 2]}],
		["S5c 电脑档·fx=2·水晶开", 0, 2, true, {"trail": [0, 1, 2]}],
		["S5d 电脑档·fx=1·水晶关", 0, 1, false, {"trail": [0, 1, 2]}],
		["S6a 手机档·fx=0·水晶开", 1, 0, true, {"trail!": [0, 1]}],
		["S6b 手机档·fx=2·水晶开", 1, 2, true, {"trail": [0, 1, 2]}],
	]
	for q in quality_runs:
		var want: Dictionary = (q[4] as Dictionary).duplicate()
		want["rev"] = [0, 1]
		want["inf"] = [0, 1]
		want["fast_steps>"] = [120]
		want["end_tick>"] = [2]
		want["end_fall>"] = [3]
		await _scenario({"name": q[0], "steps": 60,
			"cfg": _cfg(int(q[1]), int(q[2]), -1, -1, 1, false, bool(q[3]), small),
			"events": small_events, "want": want})


# ── T weapon.to_local(c) 与 global_transform.affine_inverse() * c ─────────
func _t_to_local() -> void:
	print("── T weapon.to_local(c) 与 weapon.global_transform.affine_inverse() * c 按位相同 ──")
	var holder := Node2D.new()
	tree.root.add_child(holder)
	var w := OrbitWeapon.new()
	holder.add_child(w)
	var rng := RandomNumberGenerator.new()
	rng.seed = 3031201
	var bad := 0
	var first := ""
	var n := 0
	for i in range(240):
		holder.position = Vector2(rng.randf_range(-900.0, 900.0), rng.randf_range(-1600.0, 1600.0))
		holder.rotation = rng.randf_range(-PI, PI)
		holder.scale = Vector2(rng.randf_range(0.3, 3.0), rng.randf_range(0.3, 3.0))
		w.position = Vector2(rng.randf_range(-60.0, 60.0), rng.randf_range(-60.0, 60.0))
		w.rotation = rng.randf_range(-PI, PI)
		w.scale = Vector2(rng.randf_range(0.5, 2.0), rng.randf_range(0.5, 2.0))
		for mag in [0.001, 1.0, 1000.0]:
			var c := Vector2(rng.randf_range(-2000.0, 2000.0), rng.randf_range(-3000.0, 3000.0)) * float(mag)
			n += 1
			var a: Vector2 = w.to_local(c)
			var b: Vector2 = w.global_transform.affine_inverse() * c
			if not _v2_same(a, b):
				bad += 1
				if first == "":
					first = "to_local=%s affine_inverse×c=%s（宿主变换 %s）" % [str(a), str(b), str(w.global_transform)]
	holder.queue_free()
	_check("T 位移 / 旋转 / 缩放随机组合 × 3 个数量级共 %d 点：两种写法逐位相同" % n, bad == 0,
		"不符 %d 处，首处 %s" % [bad, first])


# ── R 前置判断的路由 ──────────────────────────────────────────────────────
func _t_routing() -> void:
	print("── R _tick_fast 前置判断：不满足即原样转回 tick（恰一次），且此前不改任何状态 ──")
	var cfg := _cfg(1, 1, -1, -1, 1, false, false, [{}])
	_apply_cfg(cfg)
	await _wait(1)
	var fx := _make_world(-1, cfg)
	var baked: bool = await _bake_ready()
	var w := fx.w
	var s: ProbeSlash = fx.slots[0]
	s.sink = true                                   # tick 只计数：异常夹具上原路径不真正执行
	s.open_window(0.4)
	var set0 = s._baked_set
	var wl0: float = s.window_left
	var cases: Array = [
		["开窗且走烘焙 → 快路径", true, 0],
		["tick_fast_override = 0", false, 1],
		["_baked_on = false", false, 2],
		["window_left == p_game_delta（窗末步）", false, 3],
		["window_left < p_game_delta", false, 4],
		["weapon = null", false, 5],
		["weapon 已释放", false, 6],
		["weapon 不是 OrbitWeapon", false, 7],
		["_baked_set = null", false, 8],
		["宿主绘制节点为空（烘焙关、层未建）", false, 9],
		["window_left 为 NaN", false, 10],
		["恢复基线 → 快路径", true, -1],
	]
	var bad: Array = []
	var plain: WeaponBase = null
	var w2: OrbitWeapon = null
	var inv: Transform2D = w.global_transform.affine_inverse()
	for c in cases:
		s.weapon = w
		s._baked_set = set0
		s._baked_on = true
		s.window_left = wl0
		ArcSlash.tick_fast_override = -1
		MeleeBake.bake_override = 1
		match int(c[2]):
			1: ArcSlash.tick_fast_override = 0
			2: s._baked_on = false
			3: s.window_left = DT
			4: s.window_left = DT * 0.5
			5: s.weapon = null
			6:
				var dead := OrbitWeapon.new()
				s.weapon = dead
				dead.free()
			7:
				plain = WeaponBase.new()
				s.weapon = plain
			8: s._baked_set = null
			9:
				MeleeBake.bake_override = 0
				w2 = OrbitWeapon.new()
				s.weapon = w2
			10: s.window_left = NAN
		var p0: Vector2 = s.position
		var sweep0: float = s.wp_sweep
		var exp0: bool = s._expire_fired
		var dash0: bool = s._dash_shown
		var wl: float = s.window_left
		s.tick_n = 0
		s.fast_n = 0
		s.fall_n = 0
		s._tick_fast(DT, Vector2(5.0, 6.0), inv, false, 1, false)
		var good: bool
		if bool(c[1]):
			good = s.fast_n == 1 and s.fall_n == 0 and s.tick_n == 0
		else:
			good = s.fast_n == 1 and s.fall_n == 1 and s.tick_n == 0
			var same_wl: bool = _f_same(s.window_left, wl) \
				or (wl != wl and s.window_left != s.window_left)      # NaN 例：两边都仍是 NaN
			good = good and s.position == p0 and same_wl and _f_same(s.wp_sweep, sweep0) \
				and s._expire_fired == exp0 and s._dash_shown == dash0
		if not good:
			bad.append("%s（tick %d / _tick_fast %d / 转回 %d）" % [String(c[0]), s.tick_n, s.fast_n, s.fall_n])
	if plain != null:
		plain.free()
	if w2 != null:
		w2.free()
	MeleeBake.bake_override = 1
	s.sink = false
	var sw: Array = []
	ArcSlash.tick_fast_override = 0
	if ArcSlash.tick_fast_on():
		sw.append("0 应关")
	ArcSlash.tick_fast_override = 1
	if not ArcSlash.tick_fast_on():
		sw.append("1 应开")
	ArcSlash.tick_fast_override = -1
	if not ArcSlash.tick_fast_on():
		sw.append("-1 应开")
	var still_baked: bool = s._baked_on              # 释放夹具前读
	await _free_worlds()
	_check("R 前置判断 %d 例：成立的走快路径，其余原样转回 tick 恰一次且不改状态" % cases.size(),
		bad.is_empty() and baked and still_baked, "；".join(bad) if not bad.is_empty() else "烘焙就绪 %s" % str(baked))
	_check("R 回滚开关：0 关 / 1 开 / -1 自动开", sw.is_empty(), "；".join(sw))


# ── W write_window 与 6 次 write ──────────────────────────────────────────
func _ref_writes(p_layer, p_base: int, p_pos: Vector2, p_rot: Array[float], p_bscale: float,
		p_sweep: float, p_tip_rot: float, p_tip_size: float, p_trail: int, p_lead: int,
		p_tiles: PackedInt32Array) -> void:
	# ArcSlash._pose_write 的同一书写规则，走 6 次 write
	for k in range(p_trail):
		p_layer.write(p_base + k, p_pos, p_rot[k], p_bscale, p_tiles[k], 1.0)
	for k in range(p_trail, 2):
		p_layer.write(p_base + k, p_pos, 0.0, 0.0, -1, 0.0)
	for k in range(p_lead):
		p_layer.write(p_base + 2 + k, p_pos, p_rot[2 + k], p_bscale, p_tiles[2 + k], 1.0)
	for k in range(2 + p_lead, 4):
		p_layer.write(p_base + k, p_pos, 0.0, 0.0, -1, 0.0)
	p_layer.write(p_base + 4, p_pos, p_sweep, p_bscale, p_tiles[4], 1.0)
	p_layer.write(p_base + 5, p_pos, p_tip_rot, p_tip_size, p_tiles[5], 1.0)


func _buf_same(p_a, p_b) -> bool:
	if p_a._buf.to_byte_array() != p_b._buf.to_byte_array():
		return false
	return p_a._tile_of == p_b._tile_of and p_a._dirty == p_b._dirty


func _t_write_window() -> void:
	print("── W write_window 与 6 次 write 单独对拍（两个相同的宿主绘制节点，随机姿态） ──")
	for i in range(8):
		MeleeBake.request_tile("W|%d" % i, Callable(), [Vector2i(64, 64)])
	await _wait(4)
	var ids: Array = MeleeBake._bake.ids
	var n_tile: int = ids.size()
	var n := 8
	var la = MeleeLayer.new()
	la.setup(n * ArcSlash.PART_COUNT, &"arc", n)
	var lb = MeleeLayer.new()
	lb.setup(n * ArcSlash.PART_COUNT, &"arc", n)
	var bn = MeleeBake._bake
	var keep: PackedFloat32Array = bn.place.duplicate()
	var rng := RandomNumberGenerator.new()
	rng.seed = 3031202
	for id in range(n_tile):
		bn.place[id * 12] = rng.randf_range(-20.0, 20.0)
		bn.place[id * 12 + 1] = rng.randf_range(-20.0, 20.0)
		bn.place[id * 12 + 2] = rng.randf_range(0.2, 3.0)
		bn.place[id * 12 + 3] = rng.randf_range(0.05, 1.5)
		bn.place[id * 12 + 4] = float(rng.randi_range(64, 512))
		bn.place[id * 12 + 5] = float(rng.randi_range(64, 512))
		bn.place[id * 12 + 6] = rng.randf()
		bn.place[id * 12 + 7] = rng.randf()
		bn.place[id * 12 + 8] = rng.randf_range(0.0, 0.9)
	var bad := 0
	var first := ""
	var trials := 0
	var oob_tile := 0
	var oob_slot := 0
	for t in range(800):
		var base := rng.randi_range(-3, n * ArcSlash.PART_COUNT + 1)
		var trail := rng.randi_range(0, 2)
		var lead := rng.randi_range(0, 2)
		var rot: Array[float] = [0.0, 0.0, 0.0, 0.0]
		for k in range(4):
			rot[k] = rng.randf_range(-7.0, 7.0)
		var bscale := rng.randf_range(-1.5, 3.5)
		var sweep := rng.randf_range(-7.0, 7.0)
		var tip_size := rng.randf_range(0.0, 400.0)
		var tip_rot: float = sweep - deg_to_rad(ArcSlash.TIP_ARC_DEG) * 0.5 - ArcSlash.TIP_PAINT_ROT
		var tiles := PackedInt32Array([0, 0, 0, 0, 0, 0])
		for k in range(6):
			var r := rng.randi_range(0, 11)
			if r <= 8:
				tiles[k] = rng.randi_range(0, n_tile - 1)
			elif r <= 10:
				tiles[k] = -1
			else:
				tiles[k] = n_tile + rng.randi_range(1, 5)     # 格号越界
				oob_tile += 1
		if base < 0 or base + 6 > n * ArcSlash.PART_COUNT:
			oob_slot += 1
		var pos := Vector2(rng.randf_range(-800.0, 800.0), rng.randf_range(-800.0, 800.0))
		if t == 0:                                        # 格号越界：本体刀那一格
			base = 0
			trail = 2
			lead = 2
			tiles = PackedInt32Array([0, 1, 2, 3, n_tile + 1, 5 % n_tile])
		elif t == 1:                                      # 槽号越界：后 4 个部件越界
			base = n * ArcSlash.PART_COUNT - 2
			trail = 1
			lead = 0
		elif t == 2:                                      # 槽号越界：前 3 个部件越界
			base = -3
			trail = 0
			lead = 2
		_ref_writes(la, base, pos, rot, bscale, sweep, tip_rot, tip_size, trail, lead, tiles)
		lb.write_window(base, pos, bscale, sweep, tip_rot, tip_size, rot, trail, lead, tiles)
		trials += 1
		if not _buf_same(la, lb):
			bad += 1
			if first == "":
				first = "第 %d 次：base=%d trail=%d lead=%d tiles=%s dirty %s/%s" % [t, base, trail, lead,
					str(tiles), str(la._dirty), str(lb._dirty)]
	la._dirty = false
	lb._dirty = false
	var zrot: Array[float] = [0.0, 0.0, 0.0, 0.0]
	var six := PackedInt32Array([0, 1, 2, 3, 4, 5])
	_ref_writes(la, n * ArcSlash.PART_COUNT + 6, Vector2.ZERO, zrot, 1.0, 0.0, 0.0, 1.0, 1, 1, six)
	lb.write_window(n * ArcSlash.PART_COUNT + 6, Vector2.ZERO, 1.0, 0.0, 0.0, 1.0, zrot, 1, 1, six)
	var quiet: bool = not la._dirty and not lb._dirty and _buf_same(la, lb)
	bn.place = keep
	la.free()
	lb.free()
	_check("W 随机姿态 %d 次（含格号越界 %d 处、整窗槽号越界 %d 次，首三次定点各一）：_buf 按位 / _tile_of / _dirty 全同"
		% [trials, oob_tile, oob_slot], bad == 0, "不符 %d 次，首处 %s" % [bad, first])
	_check("W 整窗槽号越界：两边都不置脏、缓冲不变", quiet, "")


# ── X 对拍器自检：注入的偏差逐项都得报出来 ────────────────────────────────
func _probe(p_a, p_b, p_want: String, p_bad: Array) -> void:
	var t := Tally.new()
	_cmp_slash(p_a, p_b, 0, t)
	if t.bad != 1 or not t.where.contains(p_want):
		p_bad.append("%s：报 %d 处（首处 %s）" % [p_want, t.bad, t.where])


func _neg(p_v: float) -> float:
	return -p_v                                     # 运行期取负：0.0 → -0.0（字面量会被常量折叠）


func _t_detector() -> void:
	print("── X 对拍器自检：注入的偏差（末位一档、+0.0 与 -0.0、_struck 内容、子件顺序、计数、实例缓冲）逐项都报出来 ──")
	var a := ProbeSlash.new()
	var b := ProbeSlash.new()
	var c1 := ArcSlash.new()
	var c2 := ArcSlash.new()
	c1._inst_slot = 5
	c2._inst_slot = 6
	var bad: Array = []
	var t0 := Tally.new()
	_cmp_slash(a, b, 0, t0)
	var base_ok: bool = t0.bad == 0
	a.wp_sweep = 1.0
	b.wp_sweep = 1.0 + 2.220446049250313e-16
	_probe(a, b, "wp_sweep", bad)
	b.wp_sweep = 1.0
	a._dash_radius = 0.0
	b._dash_radius = _neg(0.0)
	_probe(a, b, "_dash_radius", bad)
	b._dash_radius = 0.0
	b._struck = {5: true}
	_probe(a, b, "_struck", bad)
	b._struck = {}
	a._child_slashes = [c1, c2]
	b._child_slashes = [c2, c1]
	_probe(a, b, "子件顺序", bad)
	b._child_slashes = [c1, c2]
	b._expire_fired = true
	_probe(a, b, "_expire_fired", bad)
	b._expire_fired = false
	b.nullify_n = 1
	_probe(a, b, "nullify_n", bad)
	b.nullify_n = 0
	b._inst_slot = 3
	_probe(a, b, "_inst_slot", bad)
	b._inst_slot = -1
	var layer_base := false
	var wa := OrbitWeapon.new()
	var wb := OrbitWeapon.new()
	var la = MeleeLayer.new()
	la.setup(6, &"arc", 1)
	var lb = MeleeLayer.new()
	lb.setup(6, &"arc", 1)
	wa._melee_layer = la
	wb._melee_layer = lb
	var tl := Tally.new()
	_cmp_layer(wa, wb, 0, tl)
	layer_base = tl.bad == 0
	la._buf[3] = 0.0
	lb._buf[3] = _neg(0.0)
	tl = Tally.new()
	_cmp_layer(wa, wb, 0, tl)
	if tl.bad != 1 or not tl.where.contains("_buf"):
		bad.append("_buf 正负零：报 %d 处（首处 %s）" % [tl.bad, tl.where])
	la._buf[11] = 1.0
	lb._buf[11] = 1.0 + 1.1920928955078125e-07           # float32 里比 1.0 大一档
	tl = Tally.new()
	_cmp_layer(wa, wb, 0, tl)
	if tl.bad != 1 or not tl.where.contains("_buf"):
		bad.append("_buf 末位一档：报 %d 处（首处 %s）" % [tl.bad, tl.where])
	lb._buf[11] = 1.0
	lb._buf[3] = 0.0
	lb._tile_of[2] = 4
	tl = Tally.new()
	_cmp_layer(wa, wb, 0, tl)
	if tl.bad != 1 or not tl.where.contains("_tile_of"):
		bad.append("_tile_of：报 %d 处（首处 %s）" % [tl.bad, tl.where])
	lb._tile_of[2] = -1
	lb._dirty = true
	tl = Tally.new()
	_cmp_layer(wa, wb, 0, tl)
	if tl.bad != 1 or not tl.where.contains("_dirty"):
		bad.append("_dirty：报 %d 处（首处 %s）" % [tl.bad, tl.where])
	a.free()
	b.free()
	c1.free()
	c2.free()
	wa.free()
	wb.free()
	la.free()
	lb.free()
	_check("X 对拍器自检：相同的判 0 处不符；11 种注入偏差各恰报 1 处且报在该字段上", base_ok and layer_base and bad.is_empty(),
		"；".join(bad) if not bad.is_empty() else "基线同 %s / 层同 %s" % [str(base_ok), str(layer_base)])


# ── C 步内常量缓存 ────────────────────────────────────────────────────────
func _t_consts() -> void:
	print("── C 步内常量缓存：每帧首个快路径调用算一次，同帧直读、换帧重算 ──")
	var cfg := _cfg(0, 2, 0, 1, 1, false, false, [{}])
	_apply_cfg(cfg)
	await _wait(1)
	var fx := _make_world(-1, cfg)
	await _bake_ready()
	var s: ProbeSlash = fx.slots[0]
	var ok := true
	var detail := ""
	GameConfig.advance_frame()
	s._fast_consts()
	ok = ArcSlash._fast_trim == false and ArcSlash._fast_quality == 2
	detail += "电脑档 fx2：trim=%s q=%d" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
	PerfGovernor.load_tier_override = 3                   # 同帧内改设置：不重算
	Meta.set_setting("fx_quality", 0)
	s._fast_consts()
	ok = ok and ArcSlash._fast_trim == false and ArcSlash._fast_quality == 2
	detail += "｜同帧改档位/质量后 trim=%s q=%d" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
	GameConfig.advance_frame()                            # 换帧：重算
	s._fast_consts()
	ok = ok and ArcSlash._fast_trim == true and ArcSlash._fast_quality == 0
	detail += "｜换帧后 trim=%s q=%d" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
	GameConfig.advance_frame()
	Meta.set_setting("fx_quality", 2)
	GameConfig.mobile_override = 1                       # 手机档：质量钳到 1
	s._fast_consts()
	ok = ok and ArcSlash._fast_trim == true and ArcSlash._fast_quality == 1
	detail += "｜手机档 fx2 trim=%s q=%d" % [str(ArcSlash._fast_trim), ArcSlash._fast_quality]
	await _free_worlds()
	_check("C trim / quality 缓存：同帧直读、换帧重算、手机档质量钳 1", ok, detail)


# ── D 诊断行（计时，不作通过条件） ────────────────────────────────────────
const DIAG_SLOTS := 4
const DIAG_CHILDREN := 11
const DIAG_STEPS := 80
const DIAG_ROUNDS := 5
const DIAG_WRITES := 4000


func _time_world(p_fx: Fixture, p_n: int) -> int:
	var acc := 0
	for i in range(p_n):
		for s in p_fx.all_slashes():
			s.window_left = 0.2                     # 保持开窗中段（不计入计时）
		ArcSlash.tick_fast_override = p_fx.ov
		GameConfig.advance_frame()
		var t0 := Time.get_ticks_usec()
		p_fx.w._on_tick_post(DT)
		acc += Time.get_ticks_usec() - t0
	return acc


func _diag() -> void:
	print("── D 诊断行（计时，不作通过条件；机器上另有 Godot 在跑时读数仅供参考） ──")
	var cfg := _cfg(1, 1, -1, -1, 1, false, false, [{}, {}, {}, {}])
	cfg["bullets"] = false                            # 无敌人网格、无弹网格：避开命中链与消弹查询
	cfg["nogrid"] = true
	_apply_cfg(cfg)
	await _wait(1)
	var fa := _make_world(0, cfg)
	var fb := _make_world(1, cfg)
	var baked: bool = await _bake_ready()
	for fx: Fixture in [fa, fb]:
		for i in range(DIAG_SLOTS):
			var s: ProbeSlash = fx.slots[i]
			s.open_window(0.3 * float(i))
			for j in range(DIAG_CHILDREN):
				s._open_child_slash(CENTER + Vector2(9.0 * float(j), 7.0 * float(i)), 0.2 * float(j), 0.5,
					j % 2 == 1)
	var n_win: int = fb.all_slashes().size()
	var best: Array = [1.0e30, 1.0e30]
	for r in range(DIAG_ROUNDS):                     # 每轮两条路径互换先后，各取最小的一轮
		var order: Array = [fa, fb] if r % 2 == 0 else [fb, fa]
		for fx: Fixture in order:
			var idx: int = 1 if fx.ov == 1 else 0
			_time_world(fx, 10)                      # 预热
			var us: float = float(_time_world(fx, DIAG_STEPS)) / float(DIAG_STEPS * n_win)
			best[idx] = minf(best[idx], us)
	await _free_worlds()
	ArcSlash.tick_fast_override = -1
	# write ×6 vs write_window 的每次调用耗时
	var ids: Array = MeleeBake._bake.ids
	var tiles := PackedInt32Array()
	tiles.resize(6)
	for k in range(6):
		tiles[k] = (ids[k % ids.size()] as RefCounted).get("id")
	var la = MeleeLayer.new()
	la.setup(6, &"arc", 1)
	var lb = MeleeLayer.new()
	lb.setup(6, &"arc", 1)
	var lc = LayerB.new()
	lc.setup(6, &"arc", 1)
	var pos := Vector2(312.5, -88.25)
	var rot: Array[float] = [0.3, 1.1, 2.2, 2.9]
	var tip_rot: float = 0.7 - deg_to_rad(ArcSlash.TIP_ARC_DEG) * 0.5 - ArcSlash.TIP_PAINT_ROT
	var best_w: Array = [1.0e30, 1.0e30, 1.0e30]
	for r in range(5):
		for k in range(3):
			var t0 := Time.get_ticks_usec()
			if k == 0:
				for i in range(DIAG_WRITES):
					la.write(0, pos, rot[0], 1.2, tiles[0], 1.0)
					la.write(1, pos, rot[1], 1.2, tiles[1], 1.0)
					la.write(2, pos, rot[2], 1.2, tiles[2], 1.0)
					la.write(3, pos, rot[3], 1.2, tiles[3], 1.0)
					la.write(4, pos, 0.7, 1.2, tiles[4], 1.0)
					la.write(5, pos, tip_rot, 230.0, tiles[5], 1.0)
			elif k == 1:
				for i in range(DIAG_WRITES):
					lb.write_window(0, pos, 1.2, 0.7, tip_rot, 230.0, rot, 2, 2, tiles)
			else:
				for i in range(DIAG_WRITES):
					lc.write_window_b(0, pos, 1.2, 0.7, tip_rot, 230.0, rot, 2, 2, tiles)
			best_w[k] = minf(best_w[k], float(Time.get_ticks_usec() - t0) / float(DIAG_WRITES))
	var same_ab: bool = _buf_same(la, lb) and _buf_same(la, lc)
	la.free()
	lb.free()
	lc.free()
	var l1: String = "DIAG | %d 窗（%d 本体槽 + %d 子件）× %d 步/路径：原路径 %.2f µs/窗·步，快路径 %.2f µs/窗·步" % [n_win, DIAG_SLOTS, n_win - DIAG_SLOTS, DIAG_ROUNDS * DIAG_STEPS, best[0], best[1]]
	var l2: String = "DIAG | 每次调用：write×6 %.2f µs，write_window（循环+按部件分支，现用形式）%.2f µs，write_window（单实例内部函数×6）%.2f µs｜烘焙就绪 %s，三种写法缓冲全同 %s" % [best_w[0], best_w[1], best_w[2], str(baked), str(same_ab)]
	print(l1)
	print(l2)


func _cleanup() -> void:
	await _free_worlds()
	MeleeBake.reset_for_tests()
	MeleeBake.bake_override = int(_saved.bake)
	MeleeBake.in_battle_first_bake = bool(_saved.first)
	MeleeBake.battle_bake_frames = int(_saved.frames)
	MeleeBake.upload_gap_msec = int(_saved.gap)
	MeleeBake.bake_provider_override = Callable()
	MeleeBake.state_provider_override = Callable()
	GameConfig.mobile_override = int(_saved.mobile)
	Meta.set_setting("fx_quality", int(_saved.fx))
	PerfGovernor.boost_override = int(_saved.boost)
	PerfGovernor.load_tier_override = int(_saved.tier)
	OrbitField.field_bake_override = int(_saved.field)
	ArcSlash.tick_fast_override = int(_saved.ov)
	ArcSlash._fast_frame = int(_saved.ff)
	ArcSlash.child_slot_pool_enabled = bool(_saved.pool)
	ArcSlash.host_pool_override = int(_saved.host)
	ArcSlash.child_slot_max_override = int(_saved.cap)
	ArcSlash.bullet_empty_early_out = bool(_saved.empty)
	ArcSlash.judge_skip_override = int(_saved.judge)
	ArcSlash.deep_cut_override = int(_saved.deepcut)
	ArcSlash.cascade_share_override = int(_saved.share)
	ArcSlash.ctx_reuse_override = int(_saved.ctx)
	ArcSlash.dup_hit_skip = int(_saved.dup)
	ArcSlash._child_slots.clear()
	ArcSlash._child_slot_active = 0
	PerfGovernor.set_process(true)
