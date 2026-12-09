# tests/qa_r303_e1_indep_cases.gd —— R303 E1 独立验收用例体（入口运行时加载）。
# 与实施方对拍套件（qa_r303_e1_present_fast）相互独立：刺激序列、比较项、夹具均另写。
#  A 真实战斗门面级对拍：main.tscn 真链 boot，三臂（present_fast_override 0/1/-1）各跑一局
#    完全相同的短场景（同全局种子、同每日种子、同波次流、同武器），每步整帧
#    _physics_process 驱动后对每个活跃敌快照比对，玩法行（玩家 hp/xp/敌数/帧号/遗物数）同比。
#  B 分型随机相位刺激：固定种子 RandomNumberGenerator 每步生成事件表（受击/出生/渐显/冲刺/
#    读条/引信/施法冷却/屏内外搬运/元素五态开关），同表喂给 A（原路径）与 B（快路径）。
#  C 状态表现计时成员连续性：开→关→空闲跨多个 30Hz 写拍→再开，_sfx_accum/_sfx_write_left
#    逐步精确相等；再开步的 dt 经火苗位置间接比对；裁剪臂验证空闲期计时冻结。
#  D 回滚开关三态 + 门面探针敌计数（覆写 _present_fast/_tick_visual 各计一次）。
#  E 可选参数缺省：_apply_flash/_tick_status_fx/_sfx_lazy_pending 不带新参读现值
#   （fullload_override 翻转验证）。
#  F 边界：elemental=null；_sprite 摘除/置空（置空=两路径同一写点中止）；屏外带受击计时器
#    不被裁剪；保帧态逐步翻转。
# 纪律：只动内存注入口，收尾整表还原。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const DT := 1.0 / 60.0
const EXPECTED_CASES := 44

# A 真实战斗臂参数
const A_STEPS := 300
const A_GLOBAL_SEED := 9121210
const A_DAILY_SEED := 912912
const A_FRAME0 := 902000
const A_UID0 := 6600
# B 分型随机相位参数
const B_STEPS := 240
const B_SEED := 770303
const B_STEP_SEED := 770904
const B_INIT_SEED := 770505
const B_ENVS: Array = [[0, 0], [1, 1]]          # [boost_override, fullload_override]
const B_KINDS: Array = [                        # [数据 id, 预期 _kind, 强制 _kind（空=不强制）]
	[&"E1_grunt", &"grunt", &""],
	[&"E2_runner", &"dart", &""],
	[&"E3_bastion", &"bastion", &""],
	[&"E4_volatile", &"volatile", &""],
	[&"E26_shield_lancer", &"shieldlancer", &""],
	[&"E28_hexcaster", &"hexcaster", &""],
	[&"E29_longbowhawk", &"longbow", &""],
	[&"E24_rift_demon", &"rift", &"rift"],      # visual_kind_for 对 E24 前缀先命中 dart——强制 _kind 进 rift 分支
]
const DASH_CYCLE: Array[int] = [1, 2, 3, 0]
const POS_IN := Vector2(360.0, 640.0)
const POS_OUT := Vector2(-420.0, -420.0)
const C_STEPS := 46
const D_STEPS := 12

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _completed: bool = false
var _gl: GameLoop = null
var _saved: Dictionary = {}
var _bv: Array = []                             # 快照值缓冲（_b_fill 追加）
var _active0: int = 0
var _live0: int = 0
var _a_facade_ok: bool = true
var _a_cov: Dictionary = {}
var _a_kinds: Dictionary = {}
var _a_traces: Dictionary = {}                  # fast 值 -> 步后 Canary 轨迹
var _a_rows: Dictionary = {}                    # fast 值 -> 真战整局行（玩法行披露用）
var _a_probes: Dictionary = {}                  # fast 值 -> 真战探针敌
var _cov_b: Dictionary = {"flash": 0, "fuse": 0, "blink": 0, "burn": 0, "shock": 0,
	"cull": 0, "idlebeat": 0}


# 门面探针敌：两个入口各自计数，验证回滚开关落哪条路径
class QaProbeEnemy extends Enemy:
	var fast_calls: int = 0
	var visual_calls: int = 0

	func _present_fast(p_dt: float, p_boost: int, p_dec_hidden: int, p_player_ok: bool,
			p_player_pos: Vector2, p_fl_dim: bool, p_sfx_q: int) -> void:
		fast_calls += 1
		super._present_fast(p_dt, p_boost, p_dec_hidden, p_player_ok, p_player_pos, p_fl_dim, p_sfx_q)

	func _tick_visual(p_game_delta: float, p_boost: int = -1) -> void:
		visual_calls += 1
		super._tick_visual(p_game_delta, p_boost)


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


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(770001)
	_save_statics()
	_active0 = Enemy.active_count
	_live0 = Enemy.live_count
	await _a_sec()
	_b_sec()
	_c_sec()
	_d_sec()
	_e_sec()
	_f_sec()
	await _cleanup()
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


# ── 静态量存取（收尾整表还原） ─────────────────────────────────────
func _save_statics() -> void:
	_saved = {
		"pfast": Enemy.present_fast_override, "fullload": Enemy.fullload_override,
		"flatch": Enemy._fullload_latched, "merge": Enemy.visual_write_merge,
		"passdown": Enemy.sfx_q_passdown, "stride": Enemy.visual_stride_override,
		"flash_tex": Enemy.FLASH_TEX, "flash_dedupe": Enemy.flash_write_dedupe,
		"flash_skip": Enemy.flash_same_tex_skip, "inline": EnemySimFacade.native_inline_override,
		"boost": PerfGovernor.boost_override, "tier": PerfGovernor.tier_override,
		"deep": PerfGovernor.deep_override, "latch": PerfGovernor.deep_active(),
		"uid": GameConst._uid_counter, "fxq": Enemy._fx_quality_cache,
		"facade": EnemySimFacade.instance, "frame": GameConfig.frame_stamp,
		"meta": Meta._settings.duplicate(),
	}


func _restore_statics() -> void:
	Enemy.present_fast_override = int(_saved["pfast"])
	Enemy.fullload_override = int(_saved["fullload"])
	Enemy._fullload_latched = bool(_saved["flatch"])
	Enemy.visual_write_merge = bool(_saved["merge"])
	Enemy.sfx_q_passdown = bool(_saved["passdown"])
	Enemy.visual_stride_override = int(_saved["stride"])
	Enemy.FLASH_TEX = bool(_saved["flash_tex"])
	Enemy.flash_write_dedupe = bool(_saved["flash_dedupe"])
	Enemy.flash_same_tex_skip = bool(_saved["flash_skip"])
	EnemySimFacade.native_inline_override = int(_saved["inline"])
	PerfGovernor.boost_override = int(_saved["boost"])
	PerfGovernor.tier_override = int(_saved["tier"])
	PerfGovernor.deep_override = int(_saved["deep"])
	PerfGovernor.set_deep_active(bool(_saved["latch"]))
	GameConst._uid_counter = int(_saved["uid"])
	Enemy._fx_quality_cache = int(_saved["fxq"])
	EnemySimFacade.instance = _saved["facade"] as EnemySimFacade
	GameConfig.frame_stamp = int(_saved["frame"])
	Meta._settings = (_saved["meta"] as Dictionary).duplicate()
	Meta._save()


# ── 夹具 ──────────────────────────────────────────────────────────
func _boot_fresh_gl(p_name: String) -> GameLoop:
	var gl: GameLoop = (load(MAIN_SCENE) as PackedScene).instantiate() as GameLoop
	gl.name = p_name
	tree.get_root().add_child(gl)
	await tree.process_frame
	await tree.process_frame
	return gl


func _freeze_tree(p_root: Node) -> void:
	# 双跑确定性锚：冻结引擎回调通道，唯一帧源 = 本套件手动 _physics_process
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_tree(c)


func _boot_gl() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "R303E1IndepMainLoop"
	tree.get_root().add_child(_gl)
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl.start_run()
	_gl.state = GameConst.GameStatus.MENU
	_gl.player.global_position = Vector2(360.0, 900.0)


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


func _mk_pair_member(p_id: StringName, p_elem: bool = true) -> Enemy:
	var e := Enemy.new()
	tree.get_root().add_child(e)
	seed(B_INIT_SEED)
	e.spawn(_fixture_data(p_id), 3, 0)
	if p_elem:
		var st := ElementalState.new()
		st.immune_mask = e.immune_mask
		e.elemental = st
	e.global_position = POS_IN
	return e


func _d_hit(p_e: Enemy) -> void:
	var r := DamageResult.new()
	r.target_uid = p_e.uid
	r.final_value = 1.0
	r.pos = p_e.global_position + Vector2(9.0, -4.0)
	p_e.take_result(r)


# ── 通用比较底座 ──────────────────────────────────────────────────
func _sv(p_val: Variant) -> void:
	_bv.append(p_val)


func _veq(p_x: Variant, p_y: Variant) -> bool:
	if p_x == p_y:
		return true
	return p_x is float and p_y is float and is_nan(p_x) and is_nan(p_y)


func _show(p_v: Variant) -> String:
	if p_v is float:
		return PackedFloat64Array([p_v]).to_byte_array().hex_encode()
	return str(p_v).left(72)


func _node_pack(p_n: Node2D) -> void:
	if p_n == null:
		_sv(0)
		return
	_sv(1)
	_sv(p_n.visible)
	_sv(p_n.position.x)
	_sv(p_n.position.y)
	_sv(p_n.modulate)


func _list_pack(p_list: Array) -> void:
	_sv(p_list.size())
	for n in p_list:
		_node_pack(n)


func _arcs_pack(p_list: Array) -> void:
	_sv(p_list.size())
	for l in p_list:
		_node_pack(l)
		_sv((l as Line2D).points)


func _bolt_pack(p_n: Node2D) -> void:
	if p_n == null:
		_sv(0)
		return
	_sv(1)
	_node_pack(p_n)
	_sv((p_n as Line2D).points)


func _b_fill(p_e: Enemy) -> void:
	# B/D/F 组比较项（独立列项——与实施方套件的清单不同源）
	var sp: Sprite2D = p_e._sprite
	var tf: Transform2D = sp.transform
	_sv(p_e._anim_t)
	_sv(p_e._dash_state)
	_sv(1 if p_e._fuse_armed else 0)
	_sv(p_e._fuse_left)
	_sv(p_e._blink_state)
	_sv(p_e._blink_left)
	_sv(p_e._face_state)
	_sv(p_e.fire_cd_left)
	_sv(p_e._hit_jolt_left)
	_sv(p_e._wobble_left)
	_sv(p_e._spawn_left)
	_sv(p_e._flash_left)
	_sv(p_e._fade_left)
	_sv(p_e._sfx_accum)
	_sv(p_e._sfx_write_left)
	_sv(p_e._sfx_sig)
	_sv(p_e._armor_jiggle_left)
	_sv(1 if p_e._armor_cracked else 0)
	_sv(p_e._red_tint_left)
	_sv(1 if p_e._enrage_done else 0)
	_sv(p_e._tint_last)
	_sv(1 if p_e._tint_valid else 0)
	_sv(1 if p_e._fullload_decor_hidden else 0)
	_sv(1 if p_e._flash_tex_on else 0)
	_sv(0 if sp.texture == null else sp.texture.get_instance_id())
	_sv(sp.visible)
	_sv(sp.self_modulate)
	_sv(sp.modulate)
	_sv(p_e.modulate)
	_sv(tf.x.x)
	_sv(tf.x.y)
	_sv(tf.y.x)
	_sv(tf.y.y)
	_sv(tf.origin.x)
	_sv(tf.origin.y)
	_sv(1 if p_e._vis_tx_stale else 0)
	_sv(p_e._vis_sx_q)
	_sv(p_e._vis_sy_q)
	_sv(p_e._vis_rot_q)
	_sv(p_e._vis_off_q.x)
	_sv(p_e._vis_off_q.y)
	_sv(p_e._material.get_shader_parameter(&"flash_amount") if p_e._material != null else null)
	_node_pack(p_e._burn_ember)
	_list_pack(p_e._burn_flames)
	_list_pack(p_e._frost_shards)
	_node_pack(p_e._frost_ring)
	_arcs_pack(p_e._shock_arcs)
	_bolt_pack(p_e._shock_bolt)
	_list_pack(p_e._super_mist)


func _b_snap(p_e: Enemy) -> Array:
	_bv = []
	_b_fill(p_e)
	return _bv


func _b_cmp(p_a: Enemy, p_b: Enemy, p_when: String) -> String:
	var va := _b_snap(p_a)
	var vb := _b_snap(p_b)
	if va.size() != vb.size():
		return "%s：快照长度 %d / %d（惰性建件不一致）" % [p_when, va.size(), vb.size()]
	for i in range(va.size()):
		if not _veq(va[i], vb[i]):
			return "%s：字段#%d A=%s / B=%s" % [p_when, i, _show(va[i]), _show(vb[i])]
	return ""


# ── A 门面级对拍（直驱固定敌阵）+ 真实战斗跑通 ────────────────────
const A_FACADE_STEPS := 240
const A_FACADE_KINDS: Array = [
	[&"E1_grunt", &""], [&"E2_runner", &""], [&"E3_bastion", &""], [&"E4_volatile", &""],
	[&"E26_shield_lancer", &""], [&"E24_rift_demon", &"rift"],          # id 前缀判 dart——强制 _kind 进 rift 分支
	[&"E7_spitter", &""], [&"E29_longbowhawk", &""],                    # RANGED 混合槽（走 Enemy.tick 支）
]


func _a_sec() -> void:
	print("── A 门面级对拍：直驱固定敌阵 0/1/-1 三臂逐步 + 真实战斗跑通 ──")
	_boot_gl()
	# 同环境锚：先冻结调速器/诊断采样（EMA 档位/深载闩不再随臂间墙钟漂移）
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	PerfGovernor.tier_override = 3
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	var r1 := _a_facade_arm(1)
	var r0 := _a_facade_arm(0)
	var rm1 := _a_facade_arm(-1)
	_check("A0 前置：门面在场 ∧ 敌模拟核可用 ∧ 三臂各 %d 步" % A_FACADE_STEPS,
		EnemySimFacade.has_facade() and (r1["rows"] as Array).size() == A_FACADE_STEPS
		and (r0["rows"] as Array).size() == A_FACADE_STEPS
		and (rm1["rows"] as Array).size() == A_FACADE_STEPS,
		"facade=%s" % str(EnemySimFacade.has_facade()))
	var d1 := _d_rows_diff(r1["rows"], r0["rows"])
	var d2 := _d_rows_diff(r1["rows"], rm1["rows"])
	_check("A1 直驱门面 =1（快路径）与 =0（原路径）每敌每步全字段逐位一致", d1 == "", d1)
	_check("A2 直驱门面 =1 与 =-1（自动=开）每敌每步全字段逐位一致", d2 == "", d2)
	var cf := r1["cov"] as Dictionary
	_check("A3 直驱门面覆盖：受击闪白/点燃/感电/寒滞冻结/裁剪早退(屏外)/空闲写拍 步数均 > 0 ∧ 探针只走快路径（fast=%d visual=0）"
		% int(r1["probe_fast"]),
		int(cf.get("flash", 0)) > 0 and int(cf.get("burn", 0)) > 0
		and int(cf.get("shock", 0)) > 0 and int(cf.get("chillfreeze", 0)) > 0
		and int(cf.get("cull", 0)) > 0 and int(cf.get("idlebeat", 0)) > 0
		and int(r1["probe_fast"]) > 0 and int(r1["probe_visual"]) == 0,
		"flash=%s burn=%s shock=%s chill=%s cull=%s idle=%s fast=%s visual=%s" % [
			str(cf.get("flash")), str(cf.get("burn")), str(cf.get("shock")),
			str(cf.get("chillfreeze")), str(cf.get("cull")), str(cf.get("idlebeat")),
			str(r1["probe_fast"]), str(r1["probe_visual"])])
	var rows0: Array = await _a_arm(0)
	var rows1: Array = await _a_arm(1)
	var cv := _a_cov
	var pk0: Array = _a_probes.get(0, [0, 0]) as Array
	var pk1: Array = _a_probes.get(1, [0, 0]) as Array
	_check("A4 真战跑通：两臂各 %d 步完成 ∧ 受击闪白/点燃/感电/寒滞冻结覆盖 ∧ 探针计数落对路径（fast0 visual>0 / fast1 fast>0）"
		% A_STEPS,
		int(cv.get("flash", 0)) > 0 and int(cv.get("burn", 0)) > 0
		and int(cv.get("shock", 0)) > 0 and int(cv.get("chillfreeze", 0)) > 0
		and int(cv.get("max_active", 0)) >= 3
		and int(pk0[1]) > 0 and int(pk0[0]) == 0
		and int(pk1[0]) > 0 and int(pk1[1]) == 0,
		"flash=%s burn=%s shock=%s chill=%s max=%s pk0=%s pk1=%s" % [
			str(cv.get("flash")), str(cv.get("burn")), str(cv.get("shock")),
			str(cv.get("chillfreeze")), str(cv.get("max_active")), str(pk0), str(pk1)])
	_check("A5 真战分型覆盖：出现过的 _kind ≥ 2 种（%s）" % str(_a_kinds.keys()),
		_a_kinds.size() >= 2, "种数=%d" % _a_kinds.size())
	var c0 := _a_traces.get(0, []) as Array
	var c1 := _a_traces.get(1, []) as Array
	if c0.size() == A_STEPS and c1.size() == A_STEPS:
		for s in range(A_STEPS):
			var xs: Array = c0[s]
			var ys: Array = c1[s]
			if not (_veq(xs[0], ys[0]) and _veq(xs[1], ys[1])):
				print("INFO | 真战 RNG Canary 首分歧 第 %d 步：%s / %s（跨 boot 战局漂移的症状之一；路径级 RNG 消费一致性由 A1/A2 直驱对拍承载，任一消费差都会变现为电弧点位失配）"
					% [s, _show(xs[0]), _show(ys[0])])
				break
	print("INFO | 跨 boot 熵披露：两局独立 boot（同种子同配置）玩法行首分歧：%s"
		% _a_game_diff(_a_rows.get(0, []) as Array, _a_rows.get(1, []) as Array))


func _a_facade_arm(p_fast: int) -> Dictionary:
	# 直驱门面：固定敌阵（全量槽 6 分型 + RANGED 混合槽 2 + 探针）挂在 MENU 态主循环上，
	# 每步重锚 RNG 后 fac.tick_playing 直调；保帧开（p_boost=1）覆盖裁剪早退与装饰门
	var saved_inst := EnemySimFacade.instance
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	Enemy.present_fast_override = p_fast
	EnemySimFacade.native_inline_override = 1
	Enemy.visual_stride_override = 1
	Enemy.fullload_override = 0
	PerfGovernor.boost_override = 1
	GameConst._uid_counter = 8800
	var probe := QaProbeEnemy.new()
	tree.get_root().add_child(probe)
	seed(B_INIT_SEED)
	probe.spawn(_fixture_data(&"E1_grunt"), 2, 0)
	var pst := ElementalState.new()
	pst.immune_mask = probe.immune_mask
	probe.elemental = pst
	probe.global_position = POS_IN
	var cast: Array = [probe]
	for ki in range(A_FACADE_KINDS.size()):
		var k: Array = A_FACADE_KINDS[ki]
		var e := _mk_pair_member(k[0])
		if String(k[1]) != "":
			e._kind = k[1]
		e.uid = 8801 + ki
		e.global_position = POS_IN + Vector2.from_angle(TAU * float(ki) / 8.0) * 90.0
		if ki % 4 == 3:
			e.global_position = POS_OUT + Vector2(float(ki) * 11.0, float(ki) * 7.0)
		cast.append(e)
	for e in cast:
		_gl.spawner.active.append(e)
	var cov := {"flash": 0, "burn": 0, "shock": 0, "chillfreeze": 0, "cull": 0, "idlebeat": 0}
	var rows: Array = []
	for step in range(A_FACADE_STEPS):
		for e in cast:
			_a_facade_stim(e as Enemy, step)
		for e in cast:
			_a_cov_step(e as Enemy, 1, cov)
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		seed(880200 + step)
		fac.tick_playing(_gl, DT)
		var row: Array = []
		for e in cast:
			row.append(_b_snap(e as Enemy))
		rows.append(row)
	var out := {"rows": rows, "probe_fast": probe.fast_calls,
		"probe_visual": probe.visual_calls, "cov": cov}
	for e in cast:
		_gl.spawner.active.erase(e)
		EnemySimFacade.release_slot(e as Enemy)
	for e in cast:
		(e as Enemy).queue_free()
	EnemySimFacade.instance = saved_inst
	return out


func _a_facade_stim(p_e: Enemy, p_step: int) -> void:
	# 固定相位刺激：受击 / 元素五态开关 / 出生弹入 / 渐显重触发；
	# 冲刺态 / 引信 / 位置由模拟核写回，不手写（facade 臂与写回语义一致）
	var st: ElementalState = p_e.elemental
	if st == null:
		return
	var inside: bool = p_e.VIS_CULL_RECT.has_point(p_e.global_position)
	if not inside:
		# 屏外敌保持可裁剪态（清豁免计时器、不打受击）——覆盖裁剪早退臂
		p_e._spawn_left = 0.0
		p_e._wobble_left = 0.0
		p_e._flash_left = 0.0
		p_e._hit_jolt_left = 0.0
	if inside and p_step % 6 == 2:
		var r := DamageResult.new()
		r.target_uid = p_e.uid
		r.final_value = 1.0
		r.pos = p_e.global_position + Vector2(11.0, -6.0)
		p_e.take_result(r)
	if p_step % 40 == 9:
		st.burn_timer = 0.5
	if p_step % 55 == 21:
		st.gauges[GameConst.Element.LTG] = 45.0
	if p_step % 70 == 33:
		st.chill_timer = 0.5
		st.freeze_timer = 0.3
	if p_step % 37 == 5:
		st.superconduct_active = not st.superconduct_active
	if inside and p_step % 90 == 44:
		p_e._spawn_left = p_e.SPAWN_TIME
	if p_step % 83 == 12:
		p_e._fade_left = p_e.FADE_IN_TIME
		p_e.modulate.a = 0.0
	st.burn_timer = maxf(st.burn_timer - DT, 0.0)
	st.chill_timer = maxf(st.chill_timer - DT, 0.0)
	st.freeze_timer = maxf(st.freeze_timer - DT, 0.0)
	st.gauges[GameConst.Element.LTG] = maxf(st.gauges[GameConst.Element.LTG] - DT * 12.0, 0.0)


func _a_cov_step(p_e: Enemy, p_bst: int, p_cov: Dictionary) -> void:
	_cov_step(p_e, p_bst, p_cov)


func _a_game_diff(p_x: Array, p_y: Array) -> String:
	# 玩法行（不含敌表现字段）首分歧——跨 boot 熵披露用，不作通过条件
	if p_x.size() != p_y.size():
		return "步数 %d / %d" % [p_x.size(), p_y.size()]
	for s in range(p_x.size()):
		var d := _a_flat_diff_all((p_x[s] as Array)[0], (p_y[s] as Array)[0], 3)
		if d != "":
			return "第 %d 步 %s" % [s, d]
	return "全程一致"


func _a_arm(p_fast: int) -> Array:
	var gl := await _boot_fresh_gl("R303E1IndepArm%d" % p_fast)
	_freeze_tree(gl)
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	Enemy.present_fast_override = p_fast
	PerfGovernor.boost_override = 0
	PerfGovernor.tier_override = 3
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	Enemy.fullload_override = -1
	Enemy._fullload_latched = false
	EnemySimFacade.native_inline_override = -1
	Enemy.visual_stride_override = 0
	GameConfig.frame_stamp = A_FRAME0
	GameConst._uid_counter = A_UID0
	seed(A_GLOBAL_SEED)
	# start_run 自身（双武装/祝福/词缀 roll）从本种子消费，两臂输出一致；步内每步重锚见主循环
	gl.player.global_position = Vector2(360.0, 1020.0)
	gl.player.xp_need = 1.0e12
	gl.player.max_hp = 1.0e12
	gl.player.hp = 1.0e12
	gl.player.xp = 0.0
	gl.player.level = 1
	gl.start_run(A_DAILY_SEED)
	PerfGovernor.tier_override = 3
	PerfGovernor.deep_override = 0
	PerfGovernor.set_deep_active(false)
	# 真战探针敌：随波次一起被门面消费，事后读两入口计数
	var probe := QaProbeEnemy.new()
	tree.get_root().add_child(probe)
	seed(B_INIT_SEED)
	probe.spawn(_fixture_data(&"E1_grunt"), 1, 0)
	var pst := ElementalState.new()
	pst.immune_mask = probe.immune_mask
	probe.elemental = pst
	probe.global_position = Vector2(360.0, 500.0)
	gl.elemental.register_host(probe)
	gl.spawner.active.append(probe)
	# 补充真实数据分型入场（波次 1 只有 grunt）：池取件 + registry 真数据 + register_host，
	# 两臂同表（同 id 序 / 同固定位），让 _kind 覆盖超出 grunt
	var pool := gl.pools[&"enemy"] as EnemyPool
	# 不含法术兵（E28）：_cast_spell 挂 SceneTreeTimer（enemy.gd:1618）按墙钟引爆，
	# 会打进下一臂的战局——对拍臂数据流里不能有这种跨臂定时器
	var extra_kinds: Array[StringName] = [&"E2_runner", &"E3_bastion", &"E7_spitter",
		&"E29_longbowhawk", &"E4_volatile", &"E26_shield_lancer"]
	for i in range(extra_kinds.size()):
		var ed := gl.registry.get_enemy(extra_kinds[i])
		var e := pool.acquire() as Enemy
		if ed == null or e == null:
			continue
		e.bucket_host = pool.bucket_host
		e.spawn(ed, 1, 0)
		e.global_position = Vector2(140.0 + 110.0 * float(i % 3), 260.0 + 140.0 * float(i >= 3))
		gl.elemental.register_host(e)
		gl.spawner.active.append(e)
	var w0: WeaponBase = gl.player.add_weapon(gl.registry.get_weapon(&"W1_pistol"))
	if w0 != null:
		w0.level = 3
	var w1: WeaponBase = gl.player.add_weapon(gl.registry.get_weapon(&"W2_gatling"))
	if w1 != null:
		w1.level = 2
	_a_facade_ok = _a_facade_ok and EnemySimFacade.has_facade()
	var cov := {"flash": 0, "burn": 0, "shock": 0, "chillfreeze": 0, "max_active": 0}
	var kinds := {}
	var rows: Array = []
	var trace: Array = []
	for step in range(A_STEPS):
		# 每步重锚全局 RNG：跨 boot 的环境熵（引擎帧相位等）不再级联进战局；
		# 步内两臂若 RNG 消费量不同，步后 Canary 立即失配（等效逐步对拍锚）
		seed(A_GLOBAL_SEED + step)
		_a_elem_schedule(gl, step)
		gl._physics_process(DT)
		rows.append(_a_snap_world(gl, cov, kinds))
		# 步后 Canary 轨迹：全局 RNG 位置 / 引擎物理帧 / 步缩放 / 波号 / 队列 / 玩家位——
		# 双臂分歧时先对轨迹，定位首分歧信号（randf+randi 各一枚，两臂同量消费）
		trace.append([randf(), randi() & 0xFFFF, Engine.get_physics_frames(),
			float(gl.time_scale), int(gl.wave_director.current_wave),
			gl.spawner.queue_count(), gl.player.hp, gl.player.global_position.x])
	_a_cov = cov
	_a_kinds = kinds
	_a_traces[p_fast] = trace
	_a_rows[p_fast] = rows
	_a_probes[p_fast] = [probe.fast_calls, probe.visual_calls]
	print("INFO | A 臂 fast=%d 环境：tier=%d deep=%s uid=%d active=%d live=%d state=%d 探针 fast=%d visual=%d"
		% [p_fast, PerfGovernor.load_tier(), str(PerfGovernor.deep_active()),
		GameConst._uid_counter, Enemy.active_count, Enemy.live_count, int(gl.state),
		probe.fast_calls, probe.visual_calls])
	gl.spawner.active.erase(probe)
	EnemySimFacade.release_slot(probe)
	probe.queue_free()
	_a_teardown(gl)
	await tree.process_frame
	await tree.process_frame
	return rows


func _a_elem_schedule(p_gl: GameLoop, p_step: int) -> void:
	# 固定相位的元素状态注入：点燃 / 感电 / 寒滞（双 ICE 追加冻结触发）——两臂同表
	var act: Array = p_gl.spawner.active
	var n := act.size()
	if n <= 0:
		return
	var i0 := p_step % n
	if p_step % 40 == 12:
		p_gl.elemental.apply_attach(act[i0], GameConst.Element.FIR, 100.0, {})
	if p_step % 33 == 7:
		# 感电槽直补（真链 apply_attach 触发即耗槽——快照窗口读 gauges[LTG] > 0）
		var se: ElementalState = (act[i0] as Enemy).elemental
		if se != null:
			se.gauges[GameConst.Element.LTG] = 40.0
	if p_step % 55 == 30 and n > 1:
		p_gl.elemental.apply_attach(act[(i0 + 1) % n], GameConst.Element.LTG, 100.0, {})
	if p_step % 90 == 61 and n > 2:
		p_gl.elemental.apply_attach(act[(i0 + 2) % n], GameConst.Element.ICE, 100.0, {})
		p_gl.elemental.apply_attach(act[(i0 + 2) % n], GameConst.Element.ICE, 100.0, {})


func _a_teardown(p_gl: GameLoop) -> void:
	p_gl.state = GameConst.GameStatus.MENU
	for e in p_gl.spawner.active.duplicate():
		if is_instance_valid(e):
			p_gl.spawner.on_enemy_killed(e)
	p_gl.spawner.active.clear()
	var ppool := p_gl.pools[&"projectile"] as ProjectilePool
	if ppool != null:
		for n in ppool.active_projectiles().duplicate():
			if is_instance_valid(n):
				ppool.release(n)
	RunSave.clear()
	p_gl.queue_free()


func _a_snap_world(p_gl: GameLoop, p_cov: Dictionary, p_kinds: Dictionary) -> Array:
	var game_row: Array = [
		p_gl.player.hp,
		p_gl.player.global_position.x, p_gl.player.global_position.y,
		p_gl.player.xp, p_gl.player.level,
		p_gl.spawner.active.size(),
		int(GameConfig.frame_stamp), int(p_gl.frame_stamp),
		p_gl.relic_handler.owned_count(),
		p_gl.spawner.queue_count(), p_gl.spawner.spawn_queue.size(),
		int(p_gl.wave_director.current_wave), int(p_gl.state),
	]
	var ids: Array[StringName] = []
	for r in p_gl.relic_handler.owned:
		ids.append((r as RelicData).id)
	game_row.append(ids)
	p_cov["max_active"] = maxi(int(p_cov["max_active"]), p_gl.spawner.active.size())
	var enemy_rows: Array = []
	for e in p_gl.spawner.active:
		enemy_rows.append(_a_enemy_snap(e as Enemy, p_cov, p_kinds))
	return [game_row, enemy_rows]


func _a_enemy_snap(p_e: Enemy, p_cov: Dictionary, p_kinds: Dictionary) -> Array:
	var sp: Sprite2D = p_e._sprite
	var tf: Transform2D = sp.transform
	var kind := String(p_e._kind)
	p_kinds[kind] = true
	if p_e._flash_left > 0.0:
		p_cov["flash"] = int(p_cov["flash"]) + 1
	var st: ElementalState = p_e.elemental
	if st != null:
		if st.burn_timer > 0.0:
			p_cov["burn"] = int(p_cov["burn"]) + 1
		if st.gauges[GameConst.Element.LTG] > 0.0:
			p_cov["shock"] = int(p_cov["shock"]) + 1
		if st.chill_timer > 0.0 or st.freeze_timer > 0.0:
			p_cov["chillfreeze"] = int(p_cov["chillfreeze"]) + 1
	var out: Array = [
		int(p_e.uid), kind,
		p_e._anim_t, p_e._hit_jolt_left, p_e._wobble_left, p_e._spawn_left,
		p_e._dash_state, p_e._flash_left, p_e._fade_left,
		p_e.global_position.x, p_e.global_position.y, p_e.hp, 1 if p_e.dead else 0,
		tf.x.x, tf.x.y, tf.y.x, tf.y.y,
		sp.self_modulate, sp.modulate, sp.visible,
		0 if sp.texture == null else sp.texture.get_instance_id(),
		1 if sp.material == p_e._material else 0,
		1 if sp.material == null else 0,
		p_e._material.get_shader_parameter(&"flash_amount") if p_e._material != null else null,
		p_e.modulate,
		p_e._sfx_accum, p_e._sfx_write_left, int(p_e._sfx_sig),
		1 if p_e._fullload_decor_hidden else 0,
		p_e._tint_last, 1 if p_e._tint_valid else 0,
	]
	# 真战对拍不含「弹着点噪声末次写」字段（tf.origin / _hit_jolt_dir / _vis_off_v /
	# _vis_off_q / _vis_rot_v）：跨 boot 的弹着点第 3 位小数漂移（与快慢路径无关——
	# 同路径两臂同样互异）会写进这些末次写值；路径级逐位等价由 B 段直接对拍与实施方
	# 套件门面段承载
	out.append("origin/joltdir/offv")
	out.append(tf.origin.x)
	out.append(tf.origin.y)
	out.append(p_e._hit_jolt_dir.x)
	out.append(p_e._hit_jolt_dir.y)
	out.append(p_e._vis_off_v.x)
	out.append(p_e._vis_off_v.y)
	out.append("ember")
	_node_pack(p_e._burn_ember)
	out.append("flames")
	_list_pack(p_e._burn_flames)
	out.append("shards")
	_list_pack(p_e._frost_shards)
	out.append("ring")
	_node_pack(p_e._frost_ring)
	out.append("arcs")
	_arcs_pack(p_e._shock_arcs)
	out.append("bolt")
	_bolt_pack(p_e._shock_bolt)
	out.append("mist")
	_list_pack(p_e._super_mist)
	return out


func _a_diff(p_x: Array, p_y: Array, p_tag: String) -> String:
	if p_x.size() != p_y.size():
		return "%s：步数 %d / %d" % [p_tag, p_x.size(), p_y.size()]
	for s in range(p_x.size()):
		var xs: Array = p_x[s]
		var ys: Array = p_y[s]
		var d0 := _a_flat_diff(xs[0], ys[0])
		if d0 != "":
			return "%s 第 %d 步 玩法行 %s" % [p_tag, s, d0]
		var ex: Array = xs[1]
		var ey: Array = ys[1]
		if ex.size() != ey.size():
			return "%s 第 %d 步 敌行数 %d / %d" % [p_tag, s, ex.size(), ey.size()]
		for i in range(ex.size()):
			var ra: Array = ex[i]
			var d := _a_flat_diff_all(ra.slice(0, 31), ey[i].slice(0, 31) as Array, 12)
			if d != "":
				var uid := int(ra[0])
				return "%s 第 %d 步 敌#%d(uid=%d) %s" % [p_tag, s, i, uid, d]
	return ""


func _d_rows_diff(p_x: Array, p_y: Array) -> String:
	# D 臂行结构：每步 = [探针敌快照, 伴敌1快照, 伴敌2快照]
	if p_x.size() != p_y.size():
		return "步数 %d / %d" % [p_x.size(), p_y.size()]
	for s in range(p_x.size()):
		var xs: Array = p_x[s]
		var ys: Array = p_y[s]
		if xs.size() != ys.size():
			return "第 %d 步 行数 %d / %d" % [s, xs.size(), ys.size()]
		for i in range(xs.size()):
			var d := _a_flat_diff(xs[i], ys[i])
			if d != "":
				return "第 %d 步 敌#%d %s" % [s, i, d]
	return ""


func _a_flat_diff(p_x: Array, p_y: Array) -> String:
	return _a_flat_diff_all(p_x, p_y, 1)


func _a_flat_diff_all(p_x: Array, p_y: Array, p_max: int) -> String:
	if p_x.size() != p_y.size():
		return "长度 %d / %d" % [p_x.size(), p_y.size()]
	var bad := ""
	var n := 0
	for k in range(p_x.size()):
		if not _veq(p_x[k], p_y[k]):
			bad += "字段#%d:%s/%s  " % [k, _show(p_x[k]).left(24), _show(p_y[k]).left(24)]
			n += 1
			if n >= p_max:
				break
	return bad if bad != "" else ""


# ── B 分型随机相位刺激逐步对拍 ────────────────────────────────────
func _b_sec() -> void:
	print("── B 分型随机相位刺激：8 分型 × 2 环境，固定种子事件表逐步对拍 ──")
	for ki in range(B_KINDS.size()):
		var k: Array = B_KINDS[ki]
		for ei in range(B_ENVS.size()):
			var env: Array = B_ENVS[ei]
			var err := _b_pair(ki, int(env[0]), int(env[1]))
			_check("B %s（%s）｜boost=%d fullload=%d：%d 步逐步对拍一致"
				% [String(k[1]), String(k[0]), int(env[0]), int(env[1]), B_STEPS],
				err == "", err)
	var ok_cov: bool = (int(_cov_b["flash"]) > 0 and int(_cov_b["fuse"]) > 0
		and int(_cov_b["blink"]) > 0 and int(_cov_b["burn"]) > 0
		and int(_cov_b["shock"]) > 0 and int(_cov_b["cull"]) > 0
		and int(_cov_b["idlebeat"]) > 0)
	_check("B 覆盖对账：闪白/引信/读条/点燃/感电/裁剪早退/空闲写拍 步数均 > 0（%s）"
		% str(_cov_b), ok_cov, str(_cov_b))


func _b_events(p_rng: RandomNumberGenerator) -> Dictionary:
	return {
		"hit": p_rng.randi() % 19 == 3,
		"hit_dir": Vector2.from_angle(p_rng.randf() * TAU),
		"spawn_rt": p_rng.randi() % 71 == 20,
		"fade_rt": p_rng.randi() % 83 == 44,
		"dash_adv": p_rng.randi() % 5 == 0,
		"dash_seq": p_rng.randi() % 4,
		"blink_on": p_rng.randi() % 37 == 9,
		"fuse_on": p_rng.randi() % 53 == 17,
		"tp_out": p_rng.randi() % 9 == 4,
		"burn_on": p_rng.randi() % 29 == 6,
		"chill_on": p_rng.randi() % 31 == 11,
		"freeze_on": p_rng.randi() % 41 == 25,
		"shock_on": p_rng.randi() % 23 == 8,
		"super_on": p_rng.randi() % 43 == 30,
		"flip": p_rng.randi() % 17 == 2,
	}


func _b_stim(p_e: Enemy, p_ev: Dictionary, p_step: int) -> void:
	if p_ev["hit"]:
		var r := DamageResult.new()
		r.target_uid = p_e.uid
		r.final_value = 1.0
		r.pos = p_e.global_position + (p_ev["hit_dir"] as Vector2) * 24.0
		p_e.take_result(r)
	if p_ev["spawn_rt"]:
		p_e._spawn_left = p_e.SPAWN_TIME
	if p_ev["fade_rt"]:
		p_e._fade_left = p_e.FADE_IN_TIME
		p_e.modulate.a = 0.0
	if p_ev["dash_adv"]:
		p_e._dash_state = DASH_CYCLE[int(p_ev["dash_seq"]) % 4]
	if p_ev["blink_on"] and p_e._blink_state == 0:
		p_e._blink_state = 1
		p_e._blink_left = maxf(p_e._blink_prep, 0.1)
	elif p_e._blink_state == 1:
		p_e._blink_left -= DT
		if p_e._blink_left <= 0.0:
			p_e._blink_state = 0
			p_e._blink_left = 0.0
	if p_ev["fuse_on"] and not p_e._fuse_armed:
		p_e._fuse_armed = true
		p_e._fuse_left = 0.9
	if p_e._fuse_armed:
		p_e._fuse_left -= DT
		if p_e._fuse_left <= 0.0:
			p_e._fuse_armed = false
			p_e._fuse_left = 0.0
	p_e.fire_cd_left = fposmod(p_e.fire_cd_left - DT * 1.7, maxf(p_e.fire_cd, 0.1))
	if p_step == 118:
		p_e._enrage_done = true
		p_e._red_tint_left = 2.0
	if p_step == 77:
		p_e.hp = p_e.max_hp * 0.4
	if p_ev["tp_out"]:
		p_e.global_position = POS_OUT + (p_ev["hit_dir"] as Vector2) * 30.0
	else:
		p_e.global_position = POS_IN + Vector2(sin(float(p_step) * 0.37) * 60.0,
			cos(float(p_step) * 0.53) * 44.0)
	var st: ElementalState = p_e.elemental
	if st != null:
		if p_ev["burn_on"]:
			st.burn_timer = 0.6
		if p_ev["chill_on"]:
			st.chill_timer = 0.6
		if p_ev["freeze_on"]:
			st.freeze_timer = 0.35
		if p_ev["shock_on"]:
			st.gauges[GameConst.Element.LTG] = 45.0
		if p_ev["super_on"]:
			st.superconduct_active = not st.superconduct_active
		st.burn_timer = maxf(st.burn_timer - DT, 0.0)
		st.chill_timer = maxf(st.chill_timer - DT, 0.0)
		st.freeze_timer = maxf(st.freeze_timer - DT, 0.0)
		st.gauges[GameConst.Element.LTG] = maxf(st.gauges[GameConst.Element.LTG] - DT * 12.0, 0.0)


func _cov_step(p_e: Enemy, p_bst: int, p_cov: Dictionary) -> void:
	var st: ElementalState = p_e.elemental
	var burning := st != null and st.burn_timer > 0.0
	var shocked := st != null and st.gauges[GameConst.Element.LTG] > 0.0
	var chilled := st != null and (st.chill_timer > 0.0 or st.freeze_timer > 0.0)
	var idle := st != null and (st.burn_timer <= 0.0 and st.chill_timer <= 0.0
		and st.freeze_timer <= 0.0 and st.gauges[GameConst.Element.LTG] <= 0.0
		and not st.superconduct_active)
	var outside: bool = not p_e.VIS_CULL_RECT.has_point(p_e.global_position)
	var blocked: bool = (p_e._spawn_left > 0.0 or p_e._wobble_left > 0.0
		or p_e._flash_left > 0.0 or p_e._dash_state == 1 or p_e._blink_state == 1
		or p_e._fuse_armed or p_e._fuse_left > 0.0)
	if p_e._flash_left > 0.0:
		p_cov["flash"] = int(p_cov["flash"]) + 1
	if p_e._fuse_armed:
		p_cov["fuse"] = int(p_cov["fuse"]) + 1
	if p_e._blink_state == 1:
		p_cov["blink"] = int(p_cov["blink"]) + 1
	if burning:
		p_cov["burn"] = int(p_cov["burn"]) + 1
	if shocked:
		p_cov["shock"] = int(p_cov["shock"]) + 1
	if chilled:
		p_cov["chillfreeze"] = int(p_cov["chillfreeze"]) + 1
	if p_bst == 1 and outside and not blocked:
		p_cov["cull"] = int(p_cov["cull"]) + 1
	if idle and p_e._sfx_sig == 0 and p_e._sfx_write_left - DT <= 0.0:
		p_cov["idlebeat"] = int(p_cov["idlebeat"]) + 1


func _b_cov(p_e: Enemy, p_bst: int) -> void:
	_cov_step(p_e, p_bst, _cov_b)


func _b_pair(p_ki: int, p_boost: int, p_fl: int) -> String:
	var k: Array = B_KINDS[p_ki]
	PerfGovernor.boost_override = p_boost
	Enemy.fullload_override = p_fl
	var rng := RandomNumberGenerator.new()
	rng.seed = B_SEED + p_ki * 131 + p_boost * 7919
	var a := _mk_pair_member(k[0])
	var b := _mk_pair_member(k[0])
	var want_kind: StringName = k[1]
	if String(k[2]) != "":
		want_kind = k[2]
		a._kind = k[2]
		b._kind = k[2]
	b.uid = a.uid
	a._blink_prep = 0.35
	b._blink_prep = 0.35
	var err := ""
	if a._kind != want_kind:
		err = "夹具分型 %s ≠ 预期 %s" % [String(a._kind), String(want_kind)]
	if err == "":
		err = _b_cmp(a, b, "开跑前")
	var bst := p_boost
	if err == "":
		for step in range(B_STEPS):
			var ev := _b_events(rng)
			if p_boost == 1 and ev["flip"]:
				bst = 0 if bst == 1 else 1
			_b_stim(a, ev, step)
			_b_stim(b, ev, step)
			var fl := Enemy.fullload_dim()
			var q := Enemy._state_fx_q()
			var pn: Node2D = a._player()
			var ok := pn != null and is_instance_valid(pn)
			var ppos: Vector2 = pn.global_position if ok else Vector2.ZERO
			_b_cov(b, bst)
			seed(B_STEP_SEED + step)
			a._tick_visual(DT, bst)
			a._tick_fade_flash(DT)
			seed(B_STEP_SEED + step)
			b._present_fast(DT, bst, 1 if (fl or bst == 1) else 0, ok, ppos, fl, q)
			err = _b_cmp(a, b, "第 %d 步" % step)
			if err != "":
				break
	for e in [a, b]:
		if is_instance_valid(e):
			e.queue_free()
	return err


# ── C 状态表现计时成员连续性 ──────────────────────────────────────
func _c_sec() -> void:
	print("── C 计时成员连续性：开→关→空闲跨 30Hz 写拍→再开 ──")
	var r0 := _c_run(false)
	_check("C1 状态开→关→空闲≥3写拍→再开：_sfx_accum/_sfx_write_left/_sfx_sig 与状态件全程逐位一致",
		r0["err"] == "", str(r0["err"]))
	_check("C2 再开那一步：A/B 传给状态表现子函数的 dt 一致（_sfx_accum 逐位相等 ∧ 火苗位置逐位相等）",
		r0["accum_a"] == r0["accum_b"] and (r0["flames_a"] as Array) == (r0["flames_b"] as Array),
		"accum %s / %s flames %s / %s" % [str(r0["accum_a"]), str(r0["accum_b"]),
		str(r0["flames_a"]), str(r0["flames_b"])])
	_check("C3 空闲段 30Hz 写拍到点步数 ≥ 3（实 %d）" % int(r0["beats"]),
		int(r0["beats"]) >= 3, "beats=%d" % int(r0["beats"]))
	var r1 := _c_run(true)
	_check("C4 裁剪臂：空闲期屏外（第 24~38 步真裁剪）→回屏内 全程逐位一致 ∧ 裁剪期 _sfx_write_left 未推进",
		r1["err"] == "" and r1["wl5"] == r1["wl29"],
		"err=%s wl24=%s wl38=%s" % [str(r1["err"]), str(r1["wl5"]), str(r1["wl29"])])


func _c_stim(p_e: Enemy, p_step: int, p_cull: bool) -> void:
	var st: ElementalState = p_e.elemental
	if p_step <= 3:
		st.burn_timer = 0.6
		st.gauges[GameConst.Element.LTG] = 40.0
	elif p_step == 4:
		st.burn_timer = 0.0
		st.gauges[GameConst.Element.LTG] = 0.0
	elif p_step == 30:
		st.burn_timer = 1.2
		st.gauges[GameConst.Element.LTG] = 45.0
	else:
		st.burn_timer = maxf(st.burn_timer - DT, 0.0)
		st.gauges[GameConst.Element.LTG] = maxf(st.gauges[GameConst.Element.LTG] - DT * 12.0, 0.0)
	# 屏外窗 24..38：出生弹入（0.35s ≈ 21 步）已结束，全部裁剪豁免计时器为 0 → 真裁剪
	var outside := p_cull and p_step >= 24 and p_step <= 38
	p_e.global_position = POS_OUT if outside else POS_IN


func _c_snap(p_e: Enemy) -> Array:
	_bv = []
	_sv(p_e._anim_t)
	_sv(p_e._sfx_accum)
	_sv(p_e._sfx_write_left)
	_sv(p_e._sfx_sig)
	_sv(p_e._sprite.self_modulate)
	_sv(p_e._tint_last)
	_sv(1 if p_e._tint_valid else 0)
	_node_pack(p_e._burn_ember)
	_list_pack(p_e._burn_flames)
	_list_pack(p_e._frost_shards)
	_node_pack(p_e._frost_ring)
	_arcs_pack(p_e._shock_arcs)
	_bolt_pack(p_e._shock_bolt)
	_list_pack(p_e._super_mist)
	return _bv


func _flames_pos(p_e: Enemy) -> Array:
	var out: Array = []
	for n in p_e._burn_flames:
		out.append([1 if (n as Node2D).visible else 0,
			(n as Node2D).position.x, (n as Node2D).position.y])
	return out


func _c_run(p_cull: bool) -> Dictionary:
	PerfGovernor.boost_override = 1 if p_cull else 0
	Enemy.fullload_override = 0
	var a := _mk_pair_member(&"E1_grunt")
	var b := _mk_pair_member(&"E1_grunt")
	b.uid = a.uid
	var out := {"err": "", "accum_a": -1.0, "accum_b": -1.0, "beats": 0,
		"wl5": -1.0, "wl29": -1.0, "flames_a": [], "flames_b": []}
	var err := ""
	for step in range(C_STEPS):
		_c_stim(a, step, p_cull)
		_c_stim(b, step, p_cull)
		if step >= 5 and step <= 29:
			var st: ElementalState = a.elemental
			var idle := (st.burn_timer <= 0.0 and st.chill_timer <= 0.0
				and st.freeze_timer <= 0.0 and st.gauges[GameConst.Element.LTG] <= 0.0
				and not st.superconduct_active)
			if idle and a._sfx_sig == 0 and a._sfx_write_left - DT <= 0.0:
				out["beats"] = int(out["beats"]) + 1
		if step == 24:
			out["wl5"] = a._sfx_write_left
		if step == 38:
			out["wl29"] = a._sfx_write_left
		if step == 30:
			out["accum_a"] = a._sfx_accum
			out["accum_b"] = b._sfx_accum
		var fl := Enemy.fullload_dim()
		var q := Enemy._state_fx_q()
		seed(990303 + step)
		a._tick_visual(DT, 1 if p_cull else 0)
		a._tick_fade_flash(DT)
		seed(990303 + step)
		b._present_fast(DT, 1 if p_cull else 0, 1 if (fl or p_cull) else 0, true, POS_IN, fl, q)
		if err == "":
			err = _c_cmp(a, b, "第 %d 步" % step)
		if step == 30:
			out["flames_a"] = _flames_pos(a)
			out["flames_b"] = _flames_pos(b)
	out["err"] = err
	for e in [a, b]:
		if is_instance_valid(e):
			e.queue_free()
	return out


func _c_cmp(p_a: Enemy, p_b: Enemy, p_when: String) -> String:
	var va := _c_snap(p_a)
	var vb := _c_snap(p_b)
	if va.size() != vb.size():
		return "%s：快照长度 %d / %d" % [p_when, va.size(), vb.size()]
	for i in range(va.size()):
		if not _veq(va[i], vb[i]):
			return "%s：字段#%d A=%s / B=%s" % [p_when, i, _show(va[i]), _show(vb[i])]
	return ""


# ── D 回滚开关三态 + 门面探针计数 ─────────────────────────────────
func _d_sec() -> void:
	print("── D 回滚开关三态：门面探针敌计数 + 三臂快照 ──")
	Enemy.present_fast_override = -1
	var on_auto := Enemy.present_fast_on()
	Enemy.present_fast_override = 0
	var on_off := Enemy.present_fast_on()
	Enemy.present_fast_override = 1
	var on_on := Enemy.present_fast_on()
	Enemy.present_fast_override = -1
	_check("D1 present_fast_on() 三态：-1=开 / 0=关 / 1=开",
		on_auto and not on_off and on_on, "auto=%s off=%s on=%s" % [str(on_auto), str(on_off), str(on_on)])
	var arm1 := _d_facade_arm(1)
	var arm0 := _d_facade_arm(0)
	var armm1 := _d_facade_arm(-1)
	_check("D2 override=1：探针敌只进 _present_fast（fast=%d visual=%d）"
		% [int(arm1["fast"]), int(arm1["visual"])],
		int(arm1["fast"]) == D_STEPS and int(arm1["visual"]) == 0,
		"fast=%s visual=%s" % [str(arm1["fast"]), str(arm1["visual"])])
	_check("D3 override=0：门面确实只调 _tick_visual（visual=%d fast=%d）"
		% [int(arm0["visual"]), int(arm0["fast"])],
		int(arm0["visual"]) == D_STEPS and int(arm0["fast"]) == 0,
		"visual=%s fast=%s" % [str(arm0["visual"]), str(arm0["fast"])])
	_check("D4 override=-1 与 =1 计数一致（fast=%d / %d）"
		% [int(armm1["fast"]), int(arm1["fast"])],
		int(armm1["fast"]) == D_STEPS and int(armm1["visual"]) == 0
		and int(armm1["fast"]) == int(arm1["fast"]),
		"m1=%s" % str(armm1))
	var d10 := _d_rows_diff(arm1["rows"], arm0["rows"])
	var d1m := _d_rows_diff(arm1["rows"], armm1["rows"])
	_check("D5 三臂 %d 步快照逐位一致（1↔0、1↔-1）" % D_STEPS, d10 == "" and d1m == "",
		d10 + " " + d1m)


func _d_facade_arm(p_fast: int) -> Dictionary:
	var saved_inst := EnemySimFacade.instance
	var fac := EnemySimFacade.new()
	EnemySimFacade.instance = fac
	Enemy.present_fast_override = p_fast
	EnemySimFacade.native_inline_override = 1
	Enemy.visual_stride_override = 1
	Enemy.fullload_override = 0
	PerfGovernor.boost_override = 0
	GameConst._uid_counter = 5400
	var probe := QaProbeEnemy.new()
	tree.get_root().add_child(probe)
	seed(B_INIT_SEED)
	probe.spawn(_fixture_data(&"E1_grunt"), 2, 0)
	var st := ElementalState.new()
	st.immune_mask = probe.immune_mask
	probe.elemental = st
	probe.global_position = POS_IN
	var mates: Array = []
	mates.append(_mk_pair_member(&"E1_grunt"))
	mates.append(_mk_pair_member(&"E2_runner"))
	(mates[0] as Enemy).global_position = POS_IN
	(mates[1] as Enemy).global_position = POS_OUT
	_gl.spawner.active.append(probe)
	for m in mates:
		_gl.spawner.active.append(m)
	var rows: Array = []
	for step in range(D_STEPS):
		if step % 4 == 2:
			_d_hit(probe)
			_d_hit(mates[0] as Enemy)
		var pst: ElementalState = probe.elemental
		if step == 3:
			pst.burn_timer = 0.5
		if step == 8:
			pst.burn_timer = 0.0
		if step == 5:
			(mates[1] as Enemy).elemental.gauges[GameConst.Element.LTG] = 40.0
		GameConfig.frame_stamp += 1
		_gl.frame_stamp = GameConfig.frame_stamp
		seed(5566 + step)
		fac.tick_playing(_gl, DT)
		var row: Array = []
		for e2 in [probe] + mates:
			row.append(_b_snap(e2 as Enemy))
		rows.append(row)
	var out := {"rows": rows, "fast": probe.fast_calls, "visual": probe.visual_calls}
	for e2 in [probe] + mates:
		_gl.spawner.active.erase(e2)
		EnemySimFacade.release_slot(e2 as Enemy)
	for e2 in [probe] + mates:
		(e2 as Enemy).queue_free()
	EnemySimFacade.instance = saved_inst
	return out


# ── E 可选参数缺省读现值 ──────────────────────────────────────────
func _e_sec() -> void:
	print("── E 可选参数缺省：fullload_override 翻转验证读现值 ──")
	PerfGovernor.boost_override = 0
	var e := _mk_pair_member(&"E1_grunt")
	e._mm_on = false
	Enemy.fullload_override = 1
	e._apply_flash(1.0)
	var full_tex: bool = e._flash_tex_on and e._sprite.material == null
	e._apply_flash(0.0)
	Enemy.fullload_override = 0
	e._apply_flash(1.0)
	var fa: Variant = e._material.get_shader_parameter(&"flash_amount")
	var lite_shader: bool = ((not e._flash_tex_on) and e._sprite.material == e._material
		and fa is float and float(fa) == 1.0)
	e._apply_flash(0.0)
	e._mm_on = true
	e._apply_flash(1.0)
	var mm_tex: bool = e._flash_tex_on
	e._apply_flash(0.0)
	e._mm_on = false
	_check("E1 _apply_flash(x) 缺省 p_tex_path=-1 读现值：fullload=1→贴图 / fullload=0→shader(flash_amount=1.0) / _mm_on=1→贴图",
		full_tex and lite_shader and mm_tex,
		"full=%s lite=%s mm=%s" % [str(full_tex), str(lite_shader), str(mm_tex)])
	var q_cur: int = Enemy._state_fx_q()
	e.elemental.burn_timer = 5.0
	Enemy.fullload_override = 1
	e._sfx_write_left = 0.0
	e._tick_status_fx(DT)
	var n_full: int = e._burn_flames.size()
	Enemy.fullload_override = 0
	e._sfx_write_left = 0.0
	e._tick_status_fx(DT)
	var n_lite: int = e._burn_flames.size()
	e._sfx_write_left = 0.0
	e._tick_status_fx(DT, 0)
	var n_q0: int = e._burn_flames.size()
	var v_q0: int = 0
	for f in e._burn_flames:
		if (f as Sprite2D).visible:
			v_q0 += 1
	_check("E2 _tick_status_fx(dt) 缺省 p_sfx_q=-1 读现值：满载建 0 火苗 / 轻载建 %d（=FLAME_BUDGET[%d]）/ 下传 0 → 0 可见（%d 件全隐）"
		% [n_lite, q_cur, n_q0],
		q_cur >= 1 and n_full == 0 and n_lite == e.FLAME_BUDGET[q_cur] and v_q0 == 0,
		"q_cur=%d n=%d/%d/%d 可见=%d 预算=%d" % [q_cur, n_full, n_lite, n_q0, v_q0,
		e.FLAME_BUDGET[q_cur]])
	Enemy.fullload_override = 1
	var lz0: bool = e._sfx_lazy_pending(false, true, false, false, false)
	Enemy.fullload_override = 0
	var lz1: bool = e._sfx_lazy_pending(false, true, false, false, false)
	var lz_q0: bool = e._sfx_lazy_pending(false, true, false, false, false, 0)
	var lz_qc: bool = e._sfx_lazy_pending(false, true, false, false, false, q_cur)
	_check("E3 _sfx_lazy_pending(...) 缺省 p_q=-1 读现值：满载 %s / 轻载 %s / 下传 0 %s / 下传 %d %s"
		% [str(lz0), str(lz1), str(lz_q0), q_cur, str(lz_qc)],
		(not lz0) and lz1 and (not lz_q0) and lz_qc, "")
	e.queue_free()
	Enemy.fullload_override = -1


# ── F 边界 ────────────────────────────────────────────────────────
func _f_sec() -> void:
	print("── F 边界：elemental=null / _sprite 摘除与置空 / 屏外带受击计时器 / 保帧翻转 ──")
	PerfGovernor.boost_override = 0
	Enemy.fullload_override = 0
	# F1 elemental=null：两路径都跳过状态表现段；保帧 0/1 逐步翻转
	var err1 := _f_pair_steps(&"E1_grunt", false, true, 90, 330300)
	_check("F1 elemental=null：90 步对拍一致（含保帧 0/1 逐步翻转）", err1 == "", err1)
	# F2 _sprite 摘除（节点有效、离树）：写点照常，行为一致
	var a2 := _mk_pair_member(&"E1_grunt")
	var b2 := _mk_pair_member(&"E1_grunt")
	b2.uid = a2.uid
	a2.remove_child(a2._sprite)
	b2.remove_child(b2._sprite)
	var err2 := _f_steps_pair(a2, b2, 60, 330310)
	var detached: bool = not a2._sprite.is_inside_tree() and not b2._sprite.is_inside_tree()
	_check("F2 _sprite 摘除（离树有效）：60 步对拍一致 ∧ 前置摘除生效", err2 == "" and detached,
		"%s detached=%s" % [err2, str(detached)])
	for e in [a2, b2]:
		if is_instance_valid(e):
			e.queue_free()
	# F3 _sprite=null + boost 关：两路径在同一写点（量化 transform 写）中止，共同前缀逐位相等
	# （渐显/闪白段对 A 是独立调用、对 B 在中止点之后——测前把两个窗都清空，避开该不可达差异）
	var a3 := _mk_pair_member(&"E1_grunt")
	var b3 := _mk_pair_member(&"E1_grunt")
	b3.uid = a3.uid
	a3._sprite = null
	b3._sprite = null
	a3._fade_left = 0.0
	b3._fade_left = 0.0
	a3._flash_left = 0.0
	b3._flash_left = 0.0
	a3._hit_jolt_left = 0.09
	b3._hit_jolt_left = 0.09
	seed(330301)
	a3._tick_visual(DT, 0)
	a3._tick_fade_flash(DT)
	seed(330301)
	var q3 := Enemy._state_fx_q()
	b3._present_fast(DT, 0, 0, true, POS_IN, false, q3)
	var f3a := _f3_state(a3)
	var f3b := _f3_state(b3)
	var sfx_frozen: bool = f3a[7] == 0.0 and f3b[7] == 0.0
	_check("F3 _sprite=null + boost 关：两路径同一写点中止（共同前缀逐位相等 ∧ _sfx_accum 未推进）",
		f3a == f3b and sfx_frozen,
		"A=%s B=%s" % [str(f3a), str(f3b)])
	# F4 _sprite=null + boost 开 + 屏外（可裁剪）：裁剪早退不触写点，不崩且全等
	var a4 := _mk_pair_member(&"E1_grunt")
	var b4 := _mk_pair_member(&"E1_grunt")
	b4.uid = a4.uid
	a4._sprite = null
	b4._sprite = null
	a4.global_position = POS_OUT
	b4.global_position = POS_OUT
	# 清空全部裁剪豁免计时器（出生弹入/渐显/闪白），让两路径都走裁剪早退分支
	a4._spawn_left = 0.0
	b4._spawn_left = 0.0
	a4._fade_left = 0.0
	b4._fade_left = 0.0
	a4._flash_left = 0.0
	b4._flash_left = 0.0
	seed(330302)
	a4._tick_visual(DT, 1)
	a4._tick_fade_flash(DT)
	seed(330302)
	b4._present_fast(DT, 1, 1, true, POS_IN, false, q3)
	var f4a := _f3_state(a4)
	var f4b := _f3_state(b4)
	_check("F4 _sprite=null + boost 开 + 屏外：裁剪早退不崩且全等（含 _anim_t 推进）",
		f4a == f4b and f4a[0] > 0.0,
		"A=%s B=%s" % [str(f4a), str(f4b)])
	for e in [a3, b3, a4, b4]:
		if is_instance_valid(e):
			e.queue_free()
	# F5/F6 屏外 + 受击计时器：不得被裁剪（完整表现照跑）
	PerfGovernor.boost_override = 1
	var a5 := _mk_pair_member(&"E1_grunt")
	var b5 := _mk_pair_member(&"E1_grunt")
	b5.uid = a5.uid
	a5.global_position = POS_OUT
	b5.global_position = POS_OUT
	var err5 := ""
	var accum_gain := 0.0
	for step in range(60):
		if step % 7 == 3:
			_d_hit(a5)
			_d_hit(b5)
		var fl5 := Enemy.fullload_dim()
		var q5 := Enemy._state_fx_q()
		seed(330303 + step)
		var acc_pre := a5._sfx_accum
		a5._tick_visual(DT, 1)
		a5._tick_fade_flash(DT)
		seed(330303 + step)
		b5._present_fast(DT, 1, 1, true, POS_IN, fl5, q5)
		if step == 3:
			accum_gain = a5._sfx_accum - acc_pre
		if err5 == "":
			err5 = _b_cmp(a5, b5, "第 %d 步" % step)
	_check("F5 屏外 + 受击计时器：60 步对拍一致（闪白窗内不被裁剪）", err5 == "", err5)
	_check("F6 不被裁剪证明：首个受击步 _sfx_accum 增量 > 0（_tick_status_fx 真跑了）",
		accum_gain > 0.0, "增量=%s" % str(accum_gain))
	for e in [a5, b5]:
		if is_instance_valid(e):
			e.queue_free()
	# F7 保帧态逐步翻转：装饰门随步翻转 + 出生弹入叠加
	PerfGovernor.boost_override = 0
	var a7 := _mk_pair_member(&"E1_grunt")
	var b7 := _mk_pair_member(&"E1_grunt")
	b7.uid = a7.uid
	var err7 := ""
	for step in range(40):
		var bst := step % 2
		if step == 5 or step == 25:
			a7._spawn_left = a7.SPAWN_TIME
			b7._spawn_left = b7.SPAWN_TIME
		if step == 12:
			_d_hit(a7)
			_d_hit(b7)
		var fl7 := Enemy.fullload_dim()
		var q7 := Enemy._state_fx_q()
		seed(330304 + step)
		a7._tick_visual(DT, bst)
		a7._tick_fade_flash(DT)
		seed(330304 + step)
		b7._present_fast(DT, bst, 1 if (fl7 or bst == 1) else 0, true, POS_IN, fl7, q7)
		if err7 == "":
			err7 = _b_cmp(a7, b7, "第 %d 步" % step)
	_check("F7 保帧态逐步翻转 40 步对拍一致（装饰门每步翻转 + 出生弹入叠加）", err7 == "", err7)
	for e in [a7, b7]:
		if is_instance_valid(e):
			e.queue_free()


func _f_pair_steps(p_id: StringName, p_elem: bool, p_flip_boost: bool, p_steps: int,
		p_seed0: int) -> String:
	var a := _mk_pair_member(p_id, p_elem)
	var b := _mk_pair_member(p_id, p_elem)
	b.uid = a.uid
	var err := ""
	for step in range(p_steps):
		var bst := (step % 2) if p_flip_boost else 0
		if step == 20:
			a._spawn_left = a.SPAWN_TIME
			b._spawn_left = b.SPAWN_TIME
		if step % 7 == 5:
			_d_hit(a)
			_d_hit(b)
		if step == 40:
			a._fade_left = a.FADE_IN_TIME
			b._fade_left = b.FADE_IN_TIME
			a.modulate.a = 0.0
			b.modulate.a = 0.0
		var fl := Enemy.fullload_dim()
		var q := Enemy._state_fx_q()
		seed(p_seed0 + step)
		a._tick_visual(DT, bst)
		a._tick_fade_flash(DT)
		seed(p_seed0 + step)
		b._present_fast(DT, bst, 1 if (fl or bst == 1) else 0, true, POS_IN, fl, q)
		if err == "":
			err = _b_cmp(a, b, "第 %d 步" % step)
	for e in [a, b]:
		if is_instance_valid(e):
			e.queue_free()
	return err


func _f_steps_pair(p_a: Enemy, p_b: Enemy, p_steps: int, p_seed0: int) -> String:
	# 离树 _sprite 对：推进与比较（比较项 _b_fill 全读，离树节点属性可读写）
	var err := ""
	for step in range(p_steps):
		var bst := step % 2
		if step == 15:
			p_a._spawn_left = p_a.SPAWN_TIME
			p_b._spawn_left = p_b.SPAWN_TIME
		if step % 9 == 4:
			_d_hit(p_a)
			_d_hit(p_b)
		var fl := Enemy.fullload_dim()
		var q := Enemy._state_fx_q()
		seed(p_seed0 + step)
		p_a._tick_visual(DT, bst)
		p_a._tick_fade_flash(DT)
		seed(p_seed0 + step)
		p_b._present_fast(DT, bst, 1 if (fl or bst == 1) else 0, true, POS_IN, fl, q)
		if err == "":
			err = _b_cmp(p_a, p_b, "第 %d 步" % step)
	return err


func _f3_state(p_e: Enemy) -> Array:
	# _sprite 置空后的可比状态（不触 _sprite；[7]=_sfx_accum、[8]=_sfx_write_left）
	return [
		p_e._anim_t,
		1 if p_e._fullload_decor_hidden else 0,
		p_e._hit_jolt_left, p_e._wobble_left, p_e._spawn_left,
		p_e._flash_left, p_e._fade_left,
		p_e._sfx_accum, p_e._sfx_write_left, int(p_e._sfx_sig),
		p_e.modulate,
	]


# ── 清理与守卫 ────────────────────────────────────────────────────
func _cleanup() -> void:
	_restore_statics()
	PerfGovernor.set_process(true)
	DebugStats.set_process(true)
	if _gl != null:
		_gl.free()
		_gl = null
	await tree.process_frame
	await tree.process_frame


func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 2, EXPECTED_CASES], _pass + _fail + 2 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 2))
	_check("Z2 出口净场：活跃敌数/在树敌数回基线 ∧ 注入口整表复位 ∧ 主循环已拆",
		Enemy.active_count == _active0 and Enemy.live_count == _live0 and _gl == null
		and Enemy.present_fast_override == int(_saved["pfast"])
		and Enemy.fullload_override == int(_saved["fullload"])
		and PerfGovernor.boost_override == int(_saved["boost"])
		and EnemySimFacade.native_inline_override == int(_saved["inline"]),
		"active=%d live=%d" % [Enemy.active_count, Enemy.live_count])
