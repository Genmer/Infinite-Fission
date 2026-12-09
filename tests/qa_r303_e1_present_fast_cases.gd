# tests/qa_r303_e1_present_fast_cases.gd
# R303 E1 用例体：敌段表现快路径 _present_fast 与原路径（_tick_visual + _tick_fade_flash）逐步对拍。
# 方法：同一分型建两个设置完全相同的敌人 A（原路径）/ B（快路径），每步施加同一刺激、各自推进一步，
# 步后逐项精确比较（浮点不设容差）。A、B 同 uid（呼吸动画读 uid % 32）；出生前与每步前用同一种子
# 重置全局 RNG（_tick_shock_fx / _tick_shock_bolt 取 randf）。
# 环境：保帧关 / 保帧开且在屏内 / 保帧开且在 VIS_CULL_RECT 外 × Enemy.fullload_override 0 / 1。
# 保帧开会把状态表现档位钉 0（fx_quality_cap），档位 1 / 2 另经 PerfGovernor.tier_override 注入覆盖。
# 台架：main.tscn 真链 boot，MENU 态战斗循环停摆，表现层手动推进；静态门收尾复位。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const ENEMY_SOURCE := "res://scripts/entities/enemy/enemy.gd"
const FACADE_SOURCE := "res://scripts/core/enemy_sim_facade.gd"
const DT := 1.0 / 60.0
const STEPS := 300
const FACADE_STEPS := 240
const FACADE_N := 24
const RNG_INIT := 3030100
const RNG_STEP := 3030200
const POS_IN := Vector2(360.0, 640.0)
const POS_OUT := Vector2(-400.0, -400.0)
const ENV_NAMES: Array[String] = ["保帧关", "保帧开·屏内", "保帧开·VIS_CULL_RECT 外"]
const KINDS_MAIN: Array = [                 # [数据 id, 预期 _kind, 强制 _kind（可省）]
	# rift：visual_kind_for 对 E24 前缀先命中 E2 → dart，rift 分型经 id 前缀不可达——第三项强制 _kind 才进 rift 分支
	[&"E1_grunt", &"grunt"], [&"E2_runner", &"dart"], [&"E3_bastion", &"bastion"], [&"E4_volatile", &"volatile"],
	[&"E24_rift_demon", &"rift", &"rift"],
	[&"E26_shield_lancer", &"shieldlancer"], [&"E27_warden_orb", &"warden"], [&"E25_phase_bomber", &"phase"], [&"E30_hellfire_revenant", &"revenant"],
	[&"E28_hexcaster", &"hexcaster"], [&"E29_longbowhawk", &"longbow"],
]
const KINDS_DEFAULT: Array = [              # _tick_visual match 的 _ 默认分支各分型
	[&"E7_spitter", &"spitter"], [&"E8_imp", &"imp"], [&"E9_frostling", &"frostling"], [&"E10_woodbird", &"woodbird"],
	[&"E11_aquasquirt", &"aquasquirt"], [&"E12_bogslime", &"bogslime"], [&"E13_bogspitter", &"bogspitter"], [&"E14_boguard", &"boguard"],
	[&"E15_bogleaper", &"bogleaper"], [&"E16_marshmaw", &"marshmaw"],
]
const KINDS_SWITCH: Array = [[&"E1_grunt", &"grunt"], [&"E2_runner", &"dart"], [&"E4_volatile", &"volatile"],
	[&"E28_hexcaster", &"hexcaster"], [&"E3_bastion", &"bastion"]]
const KINDS_MM: Array = [[&"E1_grunt", &"grunt"], [&"E2_runner", &"dart"], [&"E4_volatile", &"volatile"],
	[&"E26_shield_lancer", &"shieldlancer"], [&"E29_longbowhawk", &"longbow"], [&"E3_bastion", &"bastion"]]
const FACADE_KINDS: Array[StringName] = [&"E1_grunt", &"E2_runner", &"E3_bastion", &"E4_volatile", &"E24_rift_demon", &"E29_longbowhawk"]
const COV_KEYS: Array[String] = [              # ①~④ 每步按推进前状态累计的覆盖键（④ 段尾对账）
	"受击闪白窗", "出生弹入", "入场渐显", "果冻抖动", "受击位移", "甲板抖动", "冲刺蓄力", "冲刺", "冲刺回弹",
	"闪现读条", "自爆引信", "施法预警", "狂暴红染", "贴图闪白在身", "shader 闪白在身", "本体镜像在册",
	"燃烧", "寒滞", "冻结", "感电", "超导", "五态齐开", "空闲（五态全关）", "状态位翻转", "空闲写拍到点",
	"空闲写拍之外", "保帧开·屏内", "保帧开·屏外裁剪早退", "保帧开·屏外但不可裁剪",
	"火苗在身", "冰渣在身", "冰环在身", "电弧在身", "落雷在身", "超导雾在身",
]
const N_1 := 11 * 3 * 2 + 10 * 3 * 2
const N_2 := 3 * 5 * 3 * 2 + 2 * 4 * 3
const N_3 := 6 * 3 * 2 + 1
const N_4 := 2 * 3 * 2 + 2 * 3 + 3 + 1
const N_5 := 10
const N_6 := 1 + 2 * 4

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _completed: bool = false
var _gl: GameLoop = null
var _tallies: Array = []                 # [段名, 应有断言数, 实际断言数]
var _live: Array[Enemy] = []             # 敌池取出的在册敌（收尾归还用）
var _saved: Dictionary = {}
var _v: Array = []                       # 快照值
var _names: Array = []                   # 快照字段名（只在定位不等处时填）
var _with_names: bool = false
var _saw_mm: bool = false
var _saw_placed: bool = false
var _cov: Dictionary = {}                   # 覆盖计数：①~④ 每步按推进前状态累计（键见 COV_KEYS）
var _saw_q: Array[bool] = [false, false, false]   # 跑对期间出现过的状态表现档位 0/1/2


# 计数探针：快路径不经过 _tick_visual，两个入口各自计数，验证回滚开关落哪条路径
class SpyEnemy extends Enemy:
	var fast_calls: int = 0
	var visual_calls: int = 0

	func _present_fast(p_dt: float, p_boost: int, p_dec_hidden: int, p_player_ok: bool,
			p_player_pos: Vector2, p_fl_dim: bool, p_sfx_q: int) -> void:
		fast_calls += 1
		super(p_dt, p_boost, p_dec_hidden, p_player_ok, p_player_pos, p_fl_dim, p_sfx_q)

	func _tick_visual(p_game_delta: float, p_boost: int = -1) -> void:
		visual_calls += 1
		super(p_game_delta, p_boost)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(3030101)
	_save_statics()
	_boot_game_loop()
	Enemy._fx_quality_cache = 2                  # 特效档位缓存钉高档：状态表现档位只随保帧/满载门/注入变
	await tree.process_frame
	await tree.process_frame
	_sec("① 分型 × 环境 × 满载门 逐步对拍", N_1, _s1_matrix)
	_sec("② 静态开关各臂", N_2, _s2_switches)
	_sec("③ 本体镜像在册（_mm_on，敌池 + 贴图桶）", N_3, _s3_mirror)
	_sec("④ 回退分型 / p_boost=-1 / 无元素容器", N_4, _s4_misc)
	_sec("⑤ 回滚开关与可选参数缺省值", N_5, _s5_switches)
	_sec("⑥ 门面 tick_playing 四臂", N_6, _s6_facade)
	_diag_line()
	await _cleanup()
	for t in _tallies:
		_check(int(t[2]) == int(t[1]), "%s 段断言数对账（应 %d 实 %d）" % [t[0], t[1], t[2]])
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  失败项 | " + f)
	_completed = true


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func _sec(p_name: String, p_expect: int, p_fn: Callable) -> void:
	print("── %s ──" % p_name)
	var before := _pass + _fail
	(p_fn as Callable).call()
	_tallies.append([p_name, p_expect, _pass + _fail - before])


func _check(p_ok: bool, p_name: String, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | " + p_name)
	else:
		_fail += 1
		_failures.append(p_name + ("" if p_detail == "" else " | " + p_detail))
		print("FAIL | " + p_name + ("" if p_detail == "" else " | " + p_detail))


# ══ 台架 ══════════════════════════════════════════════════════════════════

func _save_statics() -> void:
	_saved = {
		"present_fast_override": Enemy.present_fast_override,
		"fullload_override": Enemy.fullload_override,
		"visual_write_merge": Enemy.visual_write_merge,
		"sfx_q_passdown": Enemy.sfx_q_passdown,
		"visual_stride_override": Enemy.visual_stride_override,
		"FLASH_TEX": Enemy.FLASH_TEX,
		"flash_write_dedupe": Enemy.flash_write_dedupe,
		"flash_same_tex_skip": Enemy.flash_same_tex_skip,
		"_fullload_latched": Enemy._fullload_latched,
		"native_inline_override": EnemySimFacade.native_inline_override,
		"boost_override": PerfGovernor.boost_override,
		"tier_override": PerfGovernor.tier_override,
		"uid_counter": GameConst._uid_counter,
		"fx_quality_cache": Enemy._fx_quality_cache,
		"facade": EnemySimFacade.instance,
	}


func _restore_statics() -> void:
	Enemy.present_fast_override = int(_saved["present_fast_override"])
	Enemy.fullload_override = int(_saved["fullload_override"])
	Enemy.visual_write_merge = bool(_saved["visual_write_merge"])
	Enemy.sfx_q_passdown = bool(_saved["sfx_q_passdown"])
	Enemy.visual_stride_override = int(_saved["visual_stride_override"])
	Enemy.FLASH_TEX = bool(_saved["FLASH_TEX"])
	Enemy.flash_write_dedupe = bool(_saved["flash_write_dedupe"])
	Enemy.flash_same_tex_skip = bool(_saved["flash_same_tex_skip"])
	Enemy._fullload_latched = bool(_saved["_fullload_latched"])
	EnemySimFacade.native_inline_override = int(_saved["native_inline_override"])
	PerfGovernor.boost_override = int(_saved["boost_override"])
	PerfGovernor.tier_override = int(_saved["tier_override"])
	GameConst._uid_counter = int(_saved["uid_counter"])
	Enemy._fx_quality_cache = int(_saved["fx_quality_cache"])
	EnemySimFacade.instance = _saved["facade"] as EnemySimFacade


func _boot_game_loop() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "R303E1PresentFastGameLoopUnderTest"
	tree.get_root().add_child(_gl)
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl.start_run()
	_gl.state = GameConst.GameStatus.MENU
	_gl.player.global_position = Vector2(360.0, 900.0)


func _cleanup() -> void:
	_restore_statics()
	var pool: EnemyPool = null
	if _gl != null:
		pool = _gl.pools[&"enemy"] as EnemyPool
	for e in _live:
		if is_instance_valid(e) and pool != null:
			e.dead = true
			pool.release(e)
	_live.clear()
	tree.paused = false
	RunSave.clear()
	if _gl != null:
		_gl.free()
		_gl = null
	await tree.process_frame


func _fixture_data(p_id: StringName) -> EnemyData:
	var d := EnemyData.new()
	d.id = p_id
	d.display_name = String(p_id)
	d.behavior = GameConst.EnemyBehavior.CHASE
	d.hp_base = 1000000.0
	d.spd_base = 0.0
	d.dmg_base = 0.0
	d.exp_base = 1.0
	d.hitbox_r = 14.0
	d.resist = [0.0, 0.0, 0.0, 0.0]
	return d


func _attach_elemental(p_e: Enemy) -> void:
	var st := ElementalState.new()
	st.immune_mask = p_e.immune_mask
	p_e.elemental = st


# 直接 new 的非池敌（无贴图桶 → _mm_on=false）：每对都从同一初态出发，不看敌池历史
func _mk_fresh(p_id: StringName, p_tags: int, p_with_elemental: bool = true) -> Enemy:
	var e := Enemy.new()
	tree.get_root().add_child(e)
	seed(RNG_INIT)
	e.spawn(_fixture_data(p_id), 1, p_tags)
	if p_with_elemental:
		_attach_elemental(e)
	e.global_position = POS_IN
	return e


func _free_fresh(p_e: Enemy) -> void:
	if is_instance_valid(p_e):
		p_e.queue_free()


# 敌池敌 + 贴图桶（本体镜像真链）
func _mk_mm(p_id: StringName) -> Enemy:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	var e := pool.acquire() as Enemy
	if e == null:
		return null
	_live.append(e)
	e.bucket_host = pool.bucket_host
	seed(RNG_INIT)
	e.spawn(_fixture_data(p_id), 1, 0)
	_attach_elemental(e)
	e.global_position = POS_IN
	return e


# 先让惰性建件全部建齐再重生：敌池实例的既往历史不影响这一对的初态
func _warm_nodes(p_e: Enemy) -> void:
	var fl_prev := Enemy.fullload_override
	var tier_prev := PerfGovernor.tier_override
	var boost_prev := PerfGovernor.boost_override
	Enemy.fullload_override = 0
	PerfGovernor.tier_override = 3                # 注入优先于保帧钉 0：档位 2，预算全开
	PerfGovernor.boost_override = 0
	var st: ElementalState = p_e.elemental
	st.burn_timer = 5.0
	st.chill_timer = 5.0
	st.freeze_timer = 5.0
	st.gauges[GameConst.Element.LTG] = 50.0
	st.superconduct_active = true
	for i in range(3):
		seed(RNG_INIT + i)
		p_e._tick_visual(DT, 0)
		p_e._tick_fade_flash(DT)
	Enemy.fullload_override = fl_prev
	PerfGovernor.tier_override = tier_prev
	PerfGovernor.boost_override = boost_prev
	seed(RNG_INIT)
	p_e.spawn(_fixture_data(p_e.data.id), 1, 0)
	_attach_elemental(p_e)
	p_e.global_position = POS_IN


# 预热尾 spawn 重发过 uid：对齐 uid 后两敌各按原路径同步推进一步，让量化缓存（_vis_*）按同一 uid 重算
func _sync_uid_caches(p_e: Enemy) -> void:
	seed(RNG_INIT + 7)
	p_e._tick_visual(DT, 0)
	p_e._tick_fade_flash(DT)


# ══ 快照 ══════════════════════════════════════════════════════════════════

func _sv(p_name: String, p_val: Variant) -> void:
	_v.append(p_val)
	if _with_names:
		_names.append(p_name)


func _nm(p_base: String, p_i: int) -> String:
	return "%s[%d]" % [p_base, p_i] if _with_names else p_base


func _sn(p_name: String, p_n: Node2D) -> void:
	if p_n == null:
		_sv(p_name, 0)
		return
	_sv(p_name, 1)
	_sv(p_name + ".visible", p_n.visible)
	_sv(p_name + ".position", p_n.position)
	_sv(p_name + ".rotation", p_n.rotation)
	_sv(p_name + ".scale", p_n.scale)
	_sv(p_name + ".modulate", p_n.modulate)
	_sv(p_name + ".self_modulate", p_n.self_modulate)


func _sline(p_name: String, p_l: Line2D) -> void:
	_sn(p_name, p_l)
	if p_l != null:
		_sv(p_name + ".points", p_l.points)
		_sv(p_name + ".width", p_l.width)


func _sl(p_name: String, p_list: Array) -> void:
	_sv(p_name + ".size", p_list.size())
	for i in range(p_list.size()):
		_sn(_nm(p_name, i), p_list[i])


func _child_names(p_e: Node) -> String:
	var out: Array = []
	for i in range(p_e.get_child_count()):
		out.append(str(p_e.get_child(i).name))
	return "|".join(out)


func _fill(p_e: Enemy) -> void:
	var sp: Sprite2D = p_e._sprite
	var tf: Transform2D = sp.transform
	_sv("global_position", p_e.global_position)
	_sv("hp", p_e.hp)
	_sv("dead", p_e.dead)
	_sv("_anim_t", p_e._anim_t)
	_sv("_hit_jolt_left", p_e._hit_jolt_left)
	_sv("_wobble_left", p_e._wobble_left)
	_sv("_spawn_left", p_e._spawn_left)
	_sv("_flash_left", p_e._flash_left)
	_sv("_fade_left", p_e._fade_left)
	_sv("_sfx_accum", p_e._sfx_accum)
	_sv("_sfx_write_left", p_e._sfx_write_left)
	_sv("_sfx_sig", p_e._sfx_sig)
	_sv("_fullload_decor_hidden", p_e._fullload_decor_hidden)
	_sv("_face_state", p_e._face_state)
	_sv("_body_kind", p_e._body_kind)
	_sv("_body_angry", p_e._body_angry)
	_sv("_armor_jiggle_left", p_e._armor_jiggle_left)
	_sv("_armor_cracked", p_e._armor_cracked)
	_sv("_red_tint_left", p_e._red_tint_left)
	_sv("_enrage_done", p_e._enrage_done)
	_sv("_tint_last", p_e._tint_last)
	_sv("_tint_valid", p_e._tint_valid)
	_sv("_flash_tex_on", p_e._flash_tex_on)
	_sv("_flash_tex_strong", p_e._flash_tex_strong)
	_sv("_flash_tex_last", p_e._flash_tex_last)
	_sv("_shock_arc_left", p_e._shock_arc_left)
	_sv("_shock_arc_cd", p_e._shock_arc_cd)
	_sv("_arc_pattern_idx", p_e._arc_pattern_idx)
	_sv("_shock_bolt_left", p_e._shock_bolt_left)
	_sv("_shock_bolt_cd", p_e._shock_bolt_cd)
	_sv("_vis_tx_stale", p_e._vis_tx_stale)
	_sv("_vis_sx_q", p_e._vis_sx_q)
	_sv("_vis_sy_q", p_e._vis_sy_q)
	_sv("_vis_rot_q", p_e._vis_rot_q)
	_sv("_vis_off_q", p_e._vis_off_q)
	_sv("_vis_sx_v", p_e._vis_sx_v)
	_sv("_vis_sy_v", p_e._vis_sy_v)
	_sv("_vis_rot_v", p_e._vis_rot_v)
	_sv("_vis_off_v", p_e._vis_off_v)
	_sv("_vis_accum", p_e._vis_accum)
	_sv("_mm_on", p_e._mm_on)
	_sv("_boss_orbit", p_e._boss_orbit)
	_sv("_boss_angry", p_e._boss_angry)
	_sv("_cast_glow", p_e._cast_glow)
	_sv("_sprite.transform.x", tf.x)
	_sv("_sprite.transform.y", tf.y)
	_sv("_sprite.transform.origin", tf.origin)
	_sv("_sprite.self_modulate", sp.self_modulate)
	_sv("_sprite.modulate", sp.modulate)
	_sv("_sprite.texture", sp.texture)
	_sv("_sprite.visible", sp.visible)
	_sv("_sprite.material==_material", sp.material == p_e._material)
	_sv("_sprite.material==null", sp.material == null)
	_sv("_sprite.parent==self", sp.get_parent() == p_e)
	_sv("modulate", p_e.modulate)
	_sv("flash_amount", p_e._material.get_shader_parameter(&"flash_amount") if p_e._material != null else null)
	_sv("parent_name", str(p_e.get_parent().name))
	_sn("_burn_ember", p_e._burn_ember)
	_sl("_burn_flames", p_e._burn_flames)
	_sl("_frost_shards", p_e._frost_shards)
	_sn("_frost_ring", p_e._frost_ring)
	_sv("_shock_arcs.size", p_e._shock_arcs.size())
	for i in range(p_e._shock_arcs.size()):
		_sline(_nm("_shock_arcs", i), p_e._shock_arcs[i])
	_sline("_shock_bolt", p_e._shock_bolt)
	_sn("_shock_impact", p_e._shock_impact)
	_sl("_super_mist", p_e._super_mist)
	_sv("_fuse_ring.visible", p_e._fuse_ring.visible)
	_sv("_fuse_ring.progress", p_e._fuse_ring.progress)
	_sn("_armor_sprite", p_e._armor_sprite)
	if p_e._armor_sprite != null:
		_sv("_armor_sprite.texture", p_e._armor_sprite.texture)
	_sn("_crown", p_e._crown)
	_sn("_shadow", p_e._shadow)
	_sl("_sparkles", p_e._sparkles)
	_sl("_satellites", p_e._satellites)
	_sv("children", _child_names(p_e))


func _snap(p_e: Enemy) -> Array:
	_v = []
	_with_names = false
	_fill(p_e)
	return _v


func _eq(p_x: Variant, p_y: Variant) -> bool:
	if p_x == p_y:
		return true
	return p_x is float and p_y is float and is_nan(p_x) and is_nan(p_y)


func _show(p_v: Variant) -> String:
	if p_v is float:
		return PackedFloat64Array([p_v]).to_byte_array().hex_encode()
	return str(p_v).left(96)


func _cmp_now(p_a: Enemy, p_b: Enemy, p_when: String) -> String:
	var sa := _snap(p_a)
	var sb := _snap(p_b)
	if sa == sb:
		return ""
	var n: int = mini(sa.size(), sb.size())
	for i in range(n):
		if _eq(sa[i], sb[i]):
			continue
		_v = []
		_names = []
		_with_names = true
		_fill(p_a)
		_with_names = false
		var nm: String = String(_names[i]) if i < _names.size() else "#%d" % i
		return "%s：%s A=%s / B=%s" % [p_when, nm, _show(sa[i]), _show(sb[i])]
	return "%s：快照长度 A=%d / B=%d（惰性建件不一致）" % [p_when, sa.size(), sb.size()]


func _rows_diff(p_a: Array, p_b: Array) -> String:
	if p_a == p_b:
		return ""
	for s in range(mini(p_a.size(), p_b.size())):
		var ra: Array = p_a[s]
		var rb: Array = p_b[s]
		for i in range(mini(ra.size(), rb.size())):
			if ra[i] == rb[i]:
				continue
			var sa: Array = ra[i]
			var sb: Array = rb[i]
			for k in range(mini(sa.size(), sb.size())):
				if not _eq(sa[k], sb[k]):
					return "第 %d 步 敌 %d 字段 #%d：%s / %s" % [s, i, k, _show(sa[k]), _show(sb[k])]
			return "第 %d 步 敌 %d 快照长度 %d / %d" % [s, i, sa.size(), sb.size()]
	return "步数 %d / %d" % [p_a.size(), p_b.size()]


# ══ 刺激脚本（每步对 A、B 各写一遍，写在本步推进之前） ══════════════════════
# p_pin=false：门面臂——位置 / 冲刺态 / 自爆引信由模拟核写回，不手写
func _stim(p_e: Enemy, p_step: int, p_env: int, p_pin: bool = true) -> void:
	var st: ElementalState = p_e.elemental
	if p_step % 37 == 10:                         # 受击闪白 + 果冻 + 受击位移（take_result 真链）
		var r := DamageResult.new()
		r.target_uid = p_e.uid
		r.final_value = 1.0
		r.pos = p_e.global_position + (Vector2(12.0, -5.0) if (p_step / 37) % 2 == 0 else Vector2(-9.0, 7.0))
		p_e.take_result(r)
	if p_step == 60:                              # 出生弹入再触发
		p_e._spawn_left = p_e.SPAWN_TIME
	if p_step == 80:                              # 入场渐显再触发
		p_e._fade_left = p_e.FADE_IN_TIME
		p_e.modulate.a = 0.0
	if p_step == 150:                             # _blink_state 读条
		p_e._blink_state = 1
		p_e._blink_left = p_e._blink_prep
	elif p_step > 150 and p_step <= 160:
		p_e._blink_left = maxf(p_e._blink_left - DT, 0.0)
	elif p_step == 161:
		p_e._blink_state = 0
		p_e._blink_left = 0.0
	if p_step >= 180 and p_step <= 195:           # _cast_glow 0→1
		p_e._cast_glow = float(p_step - 180) / 15.0
	elif p_step == 196:
		p_e._cast_glow = 0.0
	if p_step == 200:                             # 狂暴
		p_e._enrage_done = true
		p_e._red_tint_left = 2.0
	if p_step == 50:                              # 堡垒甲板裂纹（HP≤50%）
		p_e.hp = p_e.max_hp * 0.4
	if p_step > 0:                                # 咒术师射击冷却临近（施法预警鼓胀）
		p_e.fire_cd_left = maxf(p_e.fire_cd_left - DT * 2.0, 0.0)
	if p_step == 150:
		p_e.fire_cd_left = p_e.fire_cd
	if p_pin and p_step == 100:                   # _dash_state 1 蓄力 / 2 冲刺 / 3 回弹 / 0
		p_e._dash_state = 1
	elif p_pin and p_step == 111:
		p_e._dash_state = 2
	elif p_pin and p_step == 126:
		p_e._dash_state = 3
	elif p_pin and p_step == 139:
		p_e._dash_state = 0
	if p_pin and p_step == 120:                   # 自爆引信（volatile 三段脸）
		p_e._fuse_armed = true
		p_e._fuse_left = 1.0
	elif p_pin and p_step > 120 and p_step <= 160:
		p_e._fuse_left = maxf(p_e._fuse_left - DT, 0.0)
	elif p_pin and p_step == 161:
		p_e._fuse_armed = false
		p_e._fuse_left = 0.0
	if p_pin:                                     # 第 120~139 步换到屏内 / 屏外的另一侧
		var outside := (p_env == 2) != (p_step >= 120 and p_step < 140)
		p_e.global_position = POS_OUT if outside else POS_IN
	if st == null:
		return
	# 元素状态：开 → 关 → 空闲 ≥ 1/15 s → 再开；末段五态齐开后全关
	if p_step == 20:
		st.burn_timer = 0.5
	if p_step == 70:
		st.burn_timer = 0.3
	if p_step == 240:
		st.burn_timer = 0.5
	if p_step > 20:
		st.burn_timer = maxf(st.burn_timer - DT, 0.0)
	if p_step == 100 or p_step == 240:
		st.chill_timer = 0.5
	if p_step > 100:
		st.chill_timer = maxf(st.chill_timer - DT, 0.0)
	if p_step == 110:
		st.freeze_timer = 0.5
	if p_step == 245:
		st.freeze_timer = 0.25
	if p_step > 110:
		st.freeze_timer = maxf(st.freeze_timer - DT, 0.0)
	if p_step == 160 or p_step == 240:
		st.gauges[GameConst.Element.LTG] = 50.0
	if p_step == 215:
		st.gauges[GameConst.Element.LTG] = 25.0
	if p_step > 160:
		st.gauges[GameConst.Element.LTG] = maxf(st.gauges[GameConst.Element.LTG] - DT * 100.0, 0.0)
	if p_step == 170 or p_step == 240:
		st.superconduct_active = true
	if p_step == 191 or p_step == 271:
		st.superconduct_active = false


# ══ 对拍主循环 ═════════════════════════════════════════════════════════════

func _set_env(p_env: int, p_fl: int, p_tier: int = -1) -> void:
	PerfGovernor.boost_override = 0 if p_env == 0 else 1
	Enemy.fullload_override = p_fl
	PerfGovernor.tier_override = p_tier


# 每步：同一刺激 → A 走原路径、B 走快路径（步内常量按 tick_playing 口径每步算一次）→ 逐项比较
func _drive(p_a: Enemy, p_b: Enemy, p_env: int, p_bst: int) -> String:
	for step in range(STEPS):
		_stim(p_a, step, p_env)
		_stim(p_b, step, p_env)
		var fl := Enemy.fullload_dim()
		var q := Enemy._state_fx_q()
		var pn: Node2D = p_a._player()
		var ok := pn != null and is_instance_valid(pn)
		var ppos: Vector2 = pn.global_position if ok else Vector2.ZERO
		var bst: int = (1 if PerfGovernor.boost_mode() else 0) if p_bst < 0 else p_bst
		_cov_step(p_b, q, bst)
		seed(RNG_STEP + step)
		p_a._tick_visual(DT, p_bst)
		p_a._tick_fade_flash(DT)
		seed(RNG_STEP + step)
		p_b._present_fast(DT, p_bst, 1 if (fl or bst == 1) else 0, ok, ppos, fl, q)
		var err := _cmp_now(p_a, p_b, "第 %d 步" % step)
		if err != "":
			return err
	return ""


# 覆盖计数：按本步推进前的状态记（B 尚未推进，与 A 同态）
func _cov_step(p_e: Enemy, p_q: int, p_bst: int) -> void:
	if p_q >= 0 and p_q <= 2:
		_saw_q[p_q] = true
	var st: ElementalState = p_e.elemental
	var burning: bool = st != null and st.burn_timer > 0.0
	var chilled: bool = st != null and st.chill_timer > 0.0
	var frozen: bool = st != null and st.freeze_timer > 0.0
	var shocked: bool = st != null and st.gauges[GameConst.Element.LTG] > 0.0
	var supercon: bool = st != null and st.superconduct_active
	var sig := (1 if burning else 0) | (2 if chilled else 0) | (4 if frozen else 0) \
			| (8 if shocked else 0) | (16 if supercon else 0)
	var idle: bool = sig == 0 and p_e._sfx_sig == 0
	var outside: bool = not p_e.VIS_CULL_RECT.has_point(p_e.global_position)
	var cullable: bool = outside and p_e._spawn_left <= 0.0 and p_e._wobble_left <= 0.0 \
			and p_e._flash_left <= 0.0 and p_e._dash_state != 1 and p_e._blink_state != 1 \
			and not p_e._fuse_armed and p_e._fuse_left <= 0.0
	for kv in [
		["受击闪白窗", p_e._flash_left > 0.0], ["出生弹入", p_e._spawn_left > 0.0], ["入场渐显", p_e._fade_left > 0.0],
		["果冻抖动", p_e._wobble_left > 0.0], ["受击位移", p_e._hit_jolt_left > 0.0],
		["甲板抖动", p_e._armor_jiggle_left > 0.0],
		["冲刺蓄力", p_e._dash_state == 1], ["冲刺", p_e._dash_state == 2], ["冲刺回弹", p_e._dash_state == 3],
		["闪现读条", p_e._blink_state == 1], ["自爆引信", p_e._fuse_armed], ["施法预警", p_e._cast_glow > 0.0],
		["狂暴红染", p_e._red_tint_left > 0.0], ["贴图闪白在身", p_e._flash_tex_on],
		["shader 闪白在身", p_e._sprite.material == p_e._material], ["本体镜像在册", p_e._mm_on],
		["燃烧", burning], ["寒滞", chilled], ["冻结", frozen], ["感电", shocked], ["超导", supercon],
		["五态齐开", sig == 31], ["空闲（五态全关）", sig == 0], ["状态位翻转", sig != p_e._sfx_sig],
		["空闲写拍到点", idle and p_e._sfx_write_left - DT <= 0.0],
		["空闲写拍之外", idle and p_e._sfx_write_left - DT > 0.0],
		["保帧开·屏内", p_bst == 1 and not outside], ["保帧开·屏外裁剪早退", p_bst == 1 and cullable],
		["保帧开·屏外但不可裁剪", p_bst == 1 and outside and not cullable],
		["火苗在身", not p_e._burn_flames.is_empty()], ["冰渣在身", not p_e._frost_shards.is_empty()],
		["冰环在身", p_e._frost_ring != null], ["电弧在身", not p_e._shock_arcs.is_empty()],
		["落雷在身", p_e._shock_bolt != null], ["超导雾在身", not p_e._super_mist.is_empty()],
	]:
		_cov_hit(kv[0], kv[1])


func _cov_hit(p_key: String, p_on: bool) -> void:
	if p_on:
		_cov[p_key] = int(_cov.get(p_key, 0)) + 1


func _pair_check(p_label: String, p_id: StringName, p_kind: StringName, p_tags: int, p_env: int, p_fl: int,
		p_bst: int, p_mm: bool = false, p_tier: int = -1, p_with_elemental: bool = true,
		p_kind_force: StringName = &"") -> void:
	_set_env(p_env, p_fl, p_tier)
	var a: Enemy = null
	var b: Enemy = null
	var err := ""
	if p_mm:
		a = _mk_mm(p_id)
		b = _mk_mm(p_id)
	else:
		a = _mk_fresh(p_id, p_tags, p_with_elemental)
		b = _mk_fresh(p_id, p_tags, p_with_elemental)
	if a != null and b != null:
		if p_kind_force != &"":
			a._kind = p_kind_force
			b._kind = p_kind_force
		if p_mm:
			_warm_nodes(a)                    # 预热尾的重生会重发 uid：先预热，再对齐 uid 同步推进一步
			_warm_nodes(b)
		b.uid = a.uid
		if p_mm:
			_sync_uid_caches(a)
			_sync_uid_caches(b)
	if a == null or b == null:
		err = "敌池取件失败"
	elif a._kind != p_kind:
		err = "夹具分型 %s ≠ 预期 %s" % [String(a._kind), String(p_kind)]
	if err == "":
		err = _cmp_now(a, b, "开跑前")
	if err == "":
		err = _drive(a, b, p_env, p_bst)
	if p_mm and a != null:                      # 镜像在册 = 本体隐；落桶不镜像 = 敌节点挂在贴图桶下
		if a._mm_on and not a._sprite.visible:
			_saw_mm = true
		if not a._mm_on and a.get_parent() != _gl.pools[&"enemy"]:
			_saw_placed = true
	if not p_mm:
		_free_fresh(a)
		_free_fresh(b)
	else:
		for e in [b, a]:                          # 后进先出归还：下一对拿回同一对实例
			if e != null:
				_live.erase(e)
				e.dead = true
				(_gl.pools[&"enemy"] as EnemyPool).release(e)
	_check(err == "", "%s｜%s｜fullload_override=%d" % [p_label, ENV_NAMES[p_env], p_fl], err)


# ══ ① 分型 × 环境 × 满载门 ═════════════════════════════════════════════════

func _s1_matrix() -> void:
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	for k in KINDS_MAIN:
		for env in range(3):
			for fl in [0, 1]:
				_pair_check("%s（%s）" % [String(k[1]), String(k[0])], k[0], k[1], 0, env, fl, 1, false, -1, true,
					StringName(k[2]) if k.size() > 2 else &"")
	for k in KINDS_DEFAULT:
		for env in range(3):
			for fl in [0, 1]:
				_pair_check("默认分支 %s（%s）" % [String(k[1]), String(k[0])], k[0], k[1], 0, env, fl, 1)


# ══ ② 静态开关各臂 ═════════════════════════════════════════════════════════

func _s2_switches() -> void:
	var profiles: Array[String] = ["属性写合并关 + 状态表现档位不下传", "FLASH_TEX=false（满载白乘）",
		"闪白续闪去重关 + 同贴图续闪照旧落桶"]
	for pi in range(profiles.size()):
		Enemy.visual_write_merge = pi != 0
		Enemy.sfx_q_passdown = pi != 0
		Enemy.FLASH_TEX = pi != 1
		Enemy.flash_write_dedupe = pi != 2
		Enemy.flash_same_tex_skip = pi != 2
		for k in KINDS_SWITCH:
			for env in range(3):
				for fl in [0, 1]:
					_pair_check("%s｜%s" % [profiles[pi], String(k[1])], k[0], k[1], 0, env, fl, 1)
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	# 状态表现档位 1 / 2（tier_override=2 → 档 1、=3 → 档 2；注入优先于保帧钉 0）
	for tier in [2, 3]:
		for k in KINDS_SWITCH.slice(0, 4):
			for env in range(3):
				_pair_check("状态表现档位 tier_override=%d｜%s" % [tier, String(k[1])], k[0], k[1], 0, env, 0, 1, false, tier)


# ══ ③ 本体镜像在册 ═════════════════════════════════════════════════════════

func _s3_mirror() -> void:
	_saw_mm = false
	_saw_placed = false
	for k in KINDS_MM:
		for env in range(3):
			for fl in [0, 1]:
				_pair_check("贴图桶｜%s" % String(k[1]), k[0], k[1], 0, env, fl, 1, true)
	_check(_saw_mm and _saw_placed, "贴图桶臂：既有本体镜像在册的敌（_mm_on=true），也有落桶不镜像的敌（bastion）",
		"mm=%s placed=%s" % [_saw_mm, _saw_placed])


# ══ ④ 回退分型 / p_boost=-1 / 无元素容器 ═══════════════════════════════════

func _s4_misc() -> void:
	for k in [[&"E5_elite", &"elite", GameConst.TAG_ELITE], [&"E6_boss1", &"boss1", GameConst.TAG_BOSS]]:
		for env in range(3):
			for fl in [0, 1]:
				_pair_check("回退原路径｜%s" % String(k[1]), k[0], k[1], int(k[2]), env, fl, 1)
	for k in KINDS_MAIN.slice(0, 2):              # p_boost=-1：快路径自查保帧态
		for env in range(3):
			_pair_check("p_boost=-1 自查｜%s" % String(k[1]), k[0], k[1], 0, env, 0, -1)
	for env in range(3):                           # 无元素容器：_tick_status_fx 首行早退
		_pair_check("elemental=null｜grunt", &"E1_grunt", &"grunt", 0, env, 0, 1, false, -1, false)
	var missing: Array[String] = []
	var parts: Array[String] = []
	for k in COV_KEYS:
		var n: int = int(_cov.get(k, 0))
		parts.append("%s=%d" % [k, n])
		if n <= 0:
			missing.append(k)
	print("INFO | ①~④ 覆盖计数（按推进前状态累计的步数）：" + "  ".join(parts))
	_check(missing.is_empty() and not _saw_q.has(false),
		"①~④ 刺激与分支覆盖对账（各键命中步数 > 0；状态表现档位 0/1/2 均出现）",
		"缺：%s｜档位出现=%s" % ["、".join(missing), str(_saw_q)])


# ══ ⑤ 回滚开关与可选参数缺省值 ═════════════════════════════════════════════

func _flash_state(p_e: Enemy) -> String:
	if p_e._flash_tex_on:
		return "贴图"
	if p_e._sprite.material == p_e._material:
		return "shader"
	return "无"


func _src(p_path: String) -> String:
	var f := FileAccess.open(p_path, FileAccess.READ)
	var t := f.get_as_text().replace("\r\n", "\n") if f != null else ""
	if f != null:
		f.close()
	return t


func _s5_switches() -> void:
	_set_env(0, 0)
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	Enemy.FLASH_TEX = true
	Enemy.flash_write_dedupe = true
	Enemy.flash_same_tex_skip = true
	# present_fast_on()：-1 自动开 / 0 关 / 1 开
	Enemy.present_fast_override = -1
	var on_auto := Enemy.present_fast_on()
	Enemy.present_fast_override = 0
	var on_off := Enemy.present_fast_on()
	Enemy.present_fast_override = 1
	var on_on := Enemy.present_fast_on()
	Enemy.present_fast_override = -1
	_check(on_auto and not on_off and on_on, "present_fast_on()：-1 自动=开 / 0=关 / 1=开",
		"auto=%s off=%s on=%s" % [on_auto, on_off, on_on])
	# _apply_flash(p_amount, p_tex_path = -1)：缺省读现值；0 / 1 用下传值
	var e := _mk_fresh(&"E1_grunt", 0)
	var got: Array[String] = []
	Enemy.fullload_override = 1
	e._apply_flash(1.0)
	got.append(_flash_state(e))
	e._apply_flash(0.0)
	Enemy.fullload_override = 0
	e._apply_flash(1.0)
	got.append(_flash_state(e))
	e._apply_flash(0.0)
	e._mm_on = true
	e._apply_flash(1.0)
	got.append(_flash_state(e))
	e._apply_flash(0.0)
	e._mm_on = false
	_check(got == ["贴图", "shader", "贴图"],
		"_apply_flash 缺省 p_tex_path=-1：读 fullload_dim() / _mm_on 现值（满载→贴图 / 轻载→shader / 镜像在册→贴图）", str(got))
	got.clear()
	Enemy.fullload_override = 0
	e._apply_flash(1.0, 1)
	got.append(_flash_state(e))
	e._apply_flash(0.0, 1)
	Enemy.fullload_override = 1
	e._apply_flash(1.0, 0)
	got.append(_flash_state(e))
	var fa: Variant = e._material.get_shader_parameter(&"flash_amount")
	e._apply_flash(0.0, 0)
	_check(got == ["贴图", "shader"] and fa is float and float(fa) == 1.0,
		"_apply_flash 下传 p_tex_path：0 / 1 直接用下传值（与现值相反时按下传值走）", "%s fa=%s" % [str(got), str(fa)])
	_free_fresh(e)
	# _tick_status_fx(dt, p_sfx_q = -1)
	Enemy.fullload_override = 0                   # 上一项收尾停在 1：先归位再取「非满载档位」
	var q_hi: int = Enemy._state_fx_q()
	var e1 := _mk_fresh(&"E1_grunt", 0)
	Enemy.fullload_override = 1
	e1.elemental.burn_timer = 5.0
	e1._tick_status_fx(DT)                       # 缺省：读现值（满载 → 档 0）
	var f_def0: bool = e1._burn_flames.is_empty()
	e1._sfx_write_left = 0.0
	e1._tick_status_fx(DT, q_hi)                  # 迫写到拍 + 下传高档位：建火苗
	var f_pd_hi: bool = e1._burn_flames.size() == e1.FLAME_BUDGET[q_hi]
	var e2 := _mk_fresh(&"E1_grunt", 0)
	Enemy.fullload_override = 0
	e2.elemental.burn_timer = 5.0
	e2._tick_status_fx(DT)                        # 缺省：读现值（轻载 → 档 q_hi）
	var f_def1: bool = e2._burn_flames.size() == e2.FLAME_BUDGET[q_hi]
	var e3 := _mk_fresh(&"E1_grunt", 0)
	e3.elemental.burn_timer = 5.0
	e3._tick_status_fx(DT, 0)                     # 下传 0：不建火苗
	var f_pd0: bool = e3._burn_flames.is_empty()
	_check(q_hi >= 1 and f_def0 and f_pd_hi and f_def1 and f_pd0,
		"_tick_status_fx 缺省 p_sfx_q=-1 读 _state_fx_q() 现值；下传 ≥0 用下传值（火苗数按 FLAME_BUDGET）",
		"q_hi=%d 缺省满载无火苗=%s 下传%d建%d=%s 缺省轻载建%d=%s 下传0无火苗=%s" % [
			q_hi, f_def0, q_hi, e1.FLAME_BUDGET[q_hi], f_pd_hi, e2.FLAME_BUDGET[q_hi], f_def1, f_pd0])
	_free_fresh(e1)
	_free_fresh(e2)
	_free_fresh(e3)
	# _sfx_lazy_pending(..., p_q = -1)
	var e4 := _mk_fresh(&"E1_grunt", 0)
	Enemy.fullload_override = 1
	var lz_def0: bool = e4._sfx_lazy_pending(false, true, false, false, false)       # 现值档 0
	var lz_pd_hi: bool = e4._sfx_lazy_pending(false, true, false, false, false, q_hi)
	Enemy.fullload_override = 0
	var lz_defhi: bool = e4._sfx_lazy_pending(false, true, false, false, false)      # 现值档 q_hi
	var lz_pd0: bool = e4._sfx_lazy_pending(false, true, false, false, false, 0)
	var lz_none: bool = e4._sfx_lazy_pending(false, false, false, false, false)
	_check(not lz_def0 and lz_pd_hi and lz_defhi and not lz_pd0 and not lz_none,
		"_sfx_lazy_pending 缺省 p_q=-1 读 _state_fx_q() 现值；下传 ≥0 用下传值（寒滞 + 冰渣未建 → 迫写）",
		"缺省档0=%s 下传%d=%s 缺省档%d=%s 下传0=%s 全假=%s" % [lz_def0, q_hi, lz_pd_hi, q_hi, lz_defhi, lz_pd0, lz_none])
	_free_fresh(e4)
	Enemy.fullload_override = -1
	# 支持范围表与源级锚
	var kinds_all: Array[StringName] = [&"grunt", &"dart", &"bastion", &"volatile", &"rift", &"shieldlancer",
		&"warden", &"phase", &"revenant", &"hexcaster", &"longbow", &"spitter", &"imp", &"frostling", &"woodbird",
		&"aquasquirt", &"bogslime", &"bogspitter", &"boguard", &"bogleaper", &"marshmaw"]
	var kinds_fb: Array[StringName] = [&"elite", &"boss1", &"boss2", &"boss3", &"boss4", &"boss5", &"boss6", &"boss7"]
	var sup_ok := true
	for kk in kinds_all:
		if not Enemy.PRESENT_FAST_KINDS.has(kk):
			sup_ok = false
	for kk in kinds_fb:
		if Enemy.PRESENT_FAST_KINDS.has(kk):
			sup_ok = false
	_check(sup_ok and Enemy.PRESENT_FAST_KINDS.size() == kinds_all.size(),
		"PRESENT_FAST_KINDS：21 个可内联分型在表内、elite / boss1~7 不在表内（走原路径）",
		"size=%d" % Enemy.PRESENT_FAST_KINDS.size())
	var es := _src(ENEMY_SOURCE)
	var fs := _src(FACADE_SOURCE)
	_check(es.count("if boost and _is_vis_cullable():") == 1
			and es.count("_apply_fullload_decor(1 if (fullload_dim() or boost) else 0)") == 1
			and es.count("\n\t_tick_status_fx(p_game_delta)\n") == 1,
		"源级锚：_tick_visual 原路径未动（裁剪判定 / 装饰门 / _tick_status_fx 不带新参）")
	_check(es.count("_apply_flash(clampf(_flash_left / FLASH_TIME, 0.0, 1.0))") == 1,
		"源级锚：_tick_fade_flash 原路径未动（_apply_flash 不带新参）")
	_check(es.count("static var present_fast_override: int = -1") == 1
			and es.count("func _present_fast(p_dt: float, p_boost: int, p_dec_hidden: int, p_player_ok: bool, p_player_pos: Vector2,") == 1
			and es.count("_tick_visual(p_dt, p_boost)\n\t\t_tick_fade_flash(p_dt)\n\t\treturn") == 1,
		"源级锚：快路径入口、回滚开关在位；表外分型回退原路径")
	var i_fast := fs.find("var fast := Enemy.present_fast_on()")
	var i_call := fs.find("\t\t\t\t\tif fast:\n\t\t\t\t\t\tenemy._present_fast(p_gd, 1 if boost else 0, dec, pnode_ok, pnode_pos, fl_dim, sfx_q)")
	_check(i_fast > 0 and i_call > i_fast and fs.count("enemy._tick_visual(p_gd, 1 if boost else 0)") == 1,
		"源级锚：门面 tick_playing 以 present_fast_on() 门控 _present_fast，原分支保留",
		"i_fast=%d i_call=%d" % [i_fast, i_call])


# ══ ⑥ 门面 tick_playing：直调门面，四臂逐步逐敌比较 ════════════════════════
# 臂：present_fast_override 1（快路径）/ 0（原路径）/ -1（自动）；对照臂 native_inline_override=0（全走 Enemy.tick）
func _facade_arm(p_fast: int, p_inline: int, p_boost: int, p_rows: Array, p_spy: Array) -> void:
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	Enemy.present_fast_override = p_fast
	EnemySimFacade.native_inline_override = p_inline
	Enemy.fullload_override = 0
	PerfGovernor.tier_override = -1
	PerfGovernor.boost_override = p_boost
	Enemy.visual_stride_override = 1
	_gl.player.global_position = Vector2(360.0, 1250.0)   # 远离敌群：不进接触距离
	GameConst._uid_counter = 30000                    # 各臂同一 uid 序（呼吸动画读 uid % 32）
	var foes: Array[Enemy] = []
	var spy: SpyEnemy = null
	for i in range(FACADE_N):
		var e: Enemy
		if i == FACADE_N - 1:
			spy = SpyEnemy.new()
			tree.get_root().add_child(spy)
			seed(RNG_INIT)
			spy.spawn(_fixture_data(&"E1_grunt"), 1, 0)
			_attach_elemental(spy)
			e = spy
		else:
			e = _mk_fresh(FACADE_KINDS[i % FACADE_KINDS.size()], 0)
		var pos := Vector2(360.0, 640.0) + Vector2.from_angle(TAU * float(i) / float(FACADE_N)) * 180.0
		if i % 3 == 2 and i != FACADE_N - 1:        # 约三分之一在 VIS_CULL_RECT 外（探针敌留屏内走全程）
			pos = POS_OUT + Vector2(float(i) * 9.0, float(i) * 7.0)
		e.global_position = pos
		_gl.spawner.active.append(e)
		foes.append(e)
	for step in range(FACADE_STEPS):
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		for e in foes:
			_stim(e, step, 0, false)
		seed(RNG_STEP + step)
		fac.tick_playing(_gl, DT)
		var row: Array = []
		for e in foes:
			row.append(_snap(e))
		p_rows.append(row)
	p_spy.append([spy.fast_calls, spy.visual_calls])
	for e in foes:
		_gl.spawner.active.erase(e)
		EnemySimFacade.release_slot(e)
		e.queue_free()


func _s6_facade() -> void:
	Enemy.visual_stride_override = 1
	_check(EnemySimFacade.has_facade(), "前置：敌模拟核门面可用（原生核在册）")
	var names: Array[String] = ["保帧关", "保帧开"]
	for boost in [0, 1]:
		var ra: Array = []
		var rb: Array = []
		var rc: Array = []
		var r0: Array = []
		var sa: Array = []
		var sb: Array = []
		var sc: Array = []
		var s0: Array = []
		_facade_arm(1, 1, boost, ra, sa)
		_facade_arm(0, 1, boost, rb, sb)
		_facade_arm(-1, 1, boost, rc, sc)
		_facade_arm(1, 0, boost, r0, s0)
		var tag: String = "门面 tick_playing｜%s｜%d 敌 × %d 步" % [names[boost], FACADE_N, FACADE_STEPS]
		var ran := ra.size() == FACADE_STEPS and rb.size() == FACADE_STEPS \
				and rc.size() == FACADE_STEPS and r0.size() == FACADE_STEPS
		var why := "" if ran else "门面臂未跑完（原生核不可用）"
		var d1 := _rows_diff(ra, rb)
		var d2 := _rows_diff(ra, rc)
		var d3 := _rows_diff(ra, r0)
		_check(ran and d1 == "", tag + "：present_fast_override=1（快路径）与 =0（原路径）逐位一致",
			why if why != "" else d1)
		_check(ran and d2 == "", tag + "：=1 与 =-1（自动）逐位一致", why if why != "" else d2)
		_check(ran and d3 == "", tag + "：=1 与 native_inline_override=0（全走 Enemy.tick）逐位一致",
			why if why != "" else d3)
		_check(ran and sa == [[FACADE_STEPS, 0]] and sc == [[FACADE_STEPS, 0]] and sb == [[0, FACADE_STEPS]]
				and s0 == [[0, FACADE_STEPS]],
			tag + "：探针敌计数——快路径臂只进 _present_fast、原路径臂只进 _tick_visual",
			"fast=%s auto=%s off=%s tick=%s" % [str(sa), str(sc), str(sb), str(s0)])
	Enemy.visual_stride_override = int(_saved["visual_stride_override"])


# ══ 诊断行（不作通过条件）：µs / 敌步 ══════════════════════════════════════
# 两条路径各用一组互不相干的 40 敌（空闲 grunt，五态全关）；每步各量一组，两轮互换先后、各取小值
# （同组敌交替推进时，先量的一组吃缓存冷热偏置）。快路径计时段含每步常量（fullload_dim / _state_fx_q）。
const DIAG_STEPS := 600
const DIAG_WARM := 60
const POS_FAR := Vector2(-2000.0, -2000.0)


func _diag_line() -> void:
	Enemy.present_fast_override = -1
	Enemy.visual_write_merge = true
	Enemy.sfx_q_passdown = true
	PerfGovernor.tier_override = -1
	Enemy.fullload_override = 0
	var n := 40
	var set_orig: Array[Enemy] = []
	var set_fast: Array[Enemy] = []
	for i in range(n):
		for s in [set_orig, set_fast]:
			var e := _mk_fresh(&"E1_grunt", 0)
			e.global_position = Vector2(60.0 + float(i % 10) * 64.0, 200.0 + floorf(float(i) / 10.0) * 90.0)
			s.append(e)
	var pn: Node2D = set_orig[0]._player()
	var ok := pn != null and is_instance_valid(pn)
	for env in range(3):                          # 保帧关 / 保帧开·屏内 / 保帧开·VIS_CULL_RECT 外
		PerfGovernor.boost_override = 0 if env == 0 else 1
		if env == 2:
			for s in [set_orig, set_fast]:
				for i in range(n):
					(s[i] as Enemy).global_position = POS_FAR \
							+ Vector2(float(i % 10) * 64.0, floorf(float(i) / 10.0) * 90.0)
		var bst := 1 if PerfGovernor.boost_mode() else 0
		var best: Array[float] = [INF, INF]      # [原路径, 快路径]
		for round_i in range(2):
			var us: Array[int] = [0, 0]
			for step in range(DIAG_STEPS):
				var order: Array = [0, 1] if round_i == 0 else [1, 0]
				for path in order:
					var t0 := Time.get_ticks_usec()
					if path == 0:
						for e in set_orig:
							e._tick_visual(DT, bst)
							e._tick_fade_flash(DT)
					else:
						var fl := Enemy.fullload_dim()
						var q := Enemy._state_fx_q()
						var dec := 1 if (fl or PerfGovernor.boost_mode()) else 0
						var ppos: Vector2 = pn.global_position if ok else Vector2.ZERO
						for e in set_fast:
							e._present_fast(DT, bst, dec, ok, ppos, fl, q)
					if step >= DIAG_WARM:
						us[path] += Time.get_ticks_usec() - t0
			for path in range(2):
				best[path] = minf(best[path], float(us[path]) / float((DIAG_STEPS - DIAG_WARM) * n))
		print("DIAG | 40 个默认分型敌 × %d 步（首 %d 步不计时，两轮互换先后取小）｜%s：原路径 %.2f µs/敌步｜快路径 %.2f µs/敌步"
			% [DIAG_STEPS, DIAG_WARM, ENV_NAMES[env], best[0], best[1]])
	for s in [set_orig, set_fast]:
		for e in s:
			_free_fresh(e)
	PerfGovernor.boost_override = 0
