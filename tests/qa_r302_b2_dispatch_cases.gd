# tests/qa_r302_b2_dispatch_cases.gd —— R302 M2-B2 用例体（入口运行时加载）。
# 夹具：main.tscn 启动后的真订阅者（game_feel / popup_manager / hud / relic_handler + GameLoop），
# 直接构造 DamageResult 逐条发 EventBus.damage_resolved（不经理线：只看派发侧订阅者）。
# 两臂：GameFeelDirector.settings_cache 开（新）/ 关（每次直读 Meta.settings＝改前行为）。
# 每臂前把订阅者脚本变量按引用还原到同一份快照；臂后取全量脚本变量 + 计数器增量 +
# 粒子/震屏间谍日志的签名逐键对比。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const BATCH_SEED := 20261128
const N_RESULTS := 240
const N_TARGETS := 24                 # 目标数上限：两臂累计 ≤48 个跳字，不触跳字池软限 80
const N_CRIT := 48                    # 批内暴击条数（i % 5 == 0）
const TEST_FRAME := 777001
const SUBS := ["game_feel", "popup_manager", "hud", "relic_handler", "game_loop"]
const SKIP_RESTORE := ["state"]         # 带设置器的状态机变量：批内不该变，不回写
const SETTINGS_KEYS := ["fx_quality", "shake_on", "damage_numbers_on"]
# 名字带墙钟的变量（Time.get_ticks_msec 写入）：两臂差几毫秒属正常，不参与对比
const CLOCK_MARKS := ["_ms"]
const EXPECTED_N := 25                  # 用例总数（含 Z9 守卫自身）


class ParticleSpy extends ParticleDirector:
	var log: Array = []

	func burst(p_scene_id: StringName, p_pos: Vector2, p_priority: int) -> void:
		log.append([String(p_scene_id), var_to_bytes(p_pos).hex_encode(), p_priority])


class ShakeSpy extends CameraShake:
	var log: Array = []

	func add(p_amount: float) -> void:
		log.append(var_to_bytes(p_amount).hex_encode())


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _gl: GameLoop = null
var _main: Node = null
var _snap := {}
var _pspy: ParticleSpy = null
var _sspy: ShakeSpy = null
var _orig_particles: ParticleDirector = null
var _orig_shake: CameraShake = null
var _completed := false                 # run() 走到最后一条语句才置真：入口据此判「中途脚本错误」


func fail_count() -> int:
	return _fail


func is_completed() -> bool:
	return _completed


func restore_all() -> void:
	# 入口在 run() 返回后兜底再调一次：run() 自身中途脚本错误会跳过它末尾的还原；没存快照时无事可做
	if _saved.is_empty():
		return
	_restore_all()


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _boot_scene() -> void:
	_main = load(MAIN_SCENE).instantiate()
	tree.root.add_child(_main)
	await tree.process_frame
	await tree.process_frame
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)


func _set_setting(p_key: String, p_v: Variant) -> void:
	Meta.set_setting(p_key, p_v)       # 走写口：settings_changed 触发缓存刷新


func _restore_setting(p_key: String) -> void:
	# 测试前没有存值的键清掉（写即存的盘档不留测试痕迹）
	var rec: Dictionary = _saved.settings[p_key]
	if bool(rec.had):
		Meta._settings[p_key] = rec.v
	else:
		Meta._settings.erase(p_key)
	Meta._save()


func _script_vars(p_obj: Object) -> PackedStringArray:
	var out := PackedStringArray()
	for p in p_obj.get_property_list():
		if int(p.usage) & PROPERTY_USAGE_SCRIPT_VARIABLE:
			out.append(String(p.name))
	return out


func _is_clock(p_name: String) -> bool:
	for m in CLOCK_MARKS:
		if m in p_name:
			return true
	return false


func _norm(p_v: Variant, p_depth: int) -> String:
	if p_depth > 6:
		return "..."
	if p_v == null:
		return "n"
	if p_v is Object:
		var s: Script = (p_v as Object).get_script()
		if s != null:
			return "<%s>" % s.resource_path
		return "<%s>" % (p_v as Object).get_class()
	if p_v is Dictionary:
		var d: Dictionary = p_v
		var keys: Array = d.keys()
		keys.sort_custom(func(a, b): return str(a) < str(b))
		var parts := PackedStringArray()
		for k in keys:
			parts.append("%s=%s" % [str(k), _norm(d[k], p_depth + 1)])
		return "{" + ",".join(parts) + "}"
	if p_v is Array:
		var parts2 := PackedStringArray()
		for e in (p_v as Array):
			parts2.append(_norm(e, p_depth + 1))
		return "[" + ",".join(parts2) + "]"
	return var_to_bytes(p_v).hex_encode()


func _obj_sig(p_tag: String, p_obj: Object, p_out: Dictionary) -> void:
	for n in _script_vars(p_obj):
		p_out["%s.%s" % [p_tag, n]] = "T" if _is_clock(n) else _norm(p_obj.get(n), 0)


func _counters_dup() -> Dictionary:
	return DebugStats._counters.duplicate()


func _counters_delta(p_before: Dictionary, p_out: Dictionary) -> void:
	for k in DebugStats._counters:
		var dv := int(DebugStats._counters[k]) - int(p_before.get(k, 0))
		if dv != 0:
			p_out["counter." + str(k)] = str(dv)


func _sub_obj(p_m: String) -> Object:
	return _gl if p_m == "game_loop" else _gl.get(p_m)


func _snap_subs() -> void:
	_snap.clear()
	for m in SUBS:
		var o: Object = _sub_obj(m)
		var d := {}
		for n in _script_vars(o):
			if n in SKIP_RESTORE:
				continue
			var v: Variant = o.get(n)
			d[n] = v.duplicate(true) if (v is Array or v is Dictionary) else v
		_snap[m] = d


func _restore_subs() -> void:
	for m in SUBS:
		var o: Object = _sub_obj(m)
		var d: Dictionary = _snap[m]
		for n in d:
			var v: Variant = o.get(n)
			if not (v is Array or v is Dictionary) and _norm(v, 0) == _norm(d[n], 0):
				continue                # 没变就不写：带设置器的变量不白触发一遍
			if v is Array and d[n] is Array:
				v.clear()               # 容器按引用还原：别处可能持同一引用
				v.assign((d[n] as Array).duplicate(true))
			elif v is Dictionary and d[n] is Dictionary:
				v.clear()
				v.merge((d[n] as Dictionary).duplicate(true))
			else:
				o.set(n, d[n])


func _mk_batch(p_seed: int, p_outside: bool) -> Array:
	var out: Array = []
	for i in N_RESULTS:
		var r := DamageResult.new()
		var crit := (i % 5) == 0
		r.final_value = 1.0 + float(i % 37) * 0.5
		r.is_crit = crit
		r.source_uid = 3000 + (i % 6)
		r.target_uid = 7000 + (i % N_TARGETS)
		r.frame_stamp = TEST_FRAME
		if p_outside and (i % 4) == 3:
			r.pos = Vector2(900.0 + 10.0 * float(i % 7), 1300.0 + 10.0 * float(i % 5))
		else:
			r.pos = Vector2(80.0 + 29.0 * float(i % 23), 120.0 + 37.0 * float(i % 19))
		r.feel_level = GameConst.FeelLevel.CRIT if crit else GameConst.FeelLevel.HIT
		match i % 4:
			0:
				r.popup_style = GameConst.PopupStyle.NORMAL
			1:
				r.popup_style = GameConst.PopupStyle.CRIT if crit else GameConst.PopupStyle.NORMAL
			2:
				r.popup_style = GameConst.PopupStyle.REACTION
			_:
				r.popup_style = GameConst.PopupStyle.DOT
		match i % 3:
			0:
				r.pool_breakdown = {&"elite_dmg": 1.2}
			1:
				r.pool_breakdown = {&"bounce_dmg": 1.1, &"elite_dmg": 1.05}
			_:
				r.pool_breakdown = {}
		out.append(r)
	return out


# 写设置 → 动作 → 还原设置。写口之后的动作单拆一层：动作体中途脚本错误只中止动作体，还原照样走到。
# 只还本臂写的两个键；damage_numbers_on 是 _install_spies 统一置的，留给 _restore_all
func _run_arm(p_cache: bool, p_cfg: Dictionary, p_batch: Array) -> Dictionary:
	GameFeelDirector.settings_cache = p_cache
	_restore_subs()
	(_gl.popup_manager as PopupManager).clear_all()   # 上一臂起的跳字全部归还：每臂从空池起
	PerfGovernor.boost_override = int(p_cfg.boost)
	_set_setting("fx_quality", int(p_cfg.fx))
	_set_setting("shake_on", bool(p_cfg.shake))
	var sig := _arm_body(p_cfg, p_batch)
	_restore_setting("fx_quality")
	_restore_setting("shake_on")
	return sig


func _arm_body(p_cfg: Dictionary, p_batch: Array) -> Dictionary:
	_gl.hud.dmg_half_freq_override = int(p_cfg.half)
	_gl.relic_handler.dmg_half_freq_override = int(p_cfg.half)
	_pspy.log.clear()
	_sspy.log.clear()
	var c0 := _counters_dup()
	for r in p_batch:
		EventBus.damage_resolved.emit(r)
	var sig := {}
	for m in SUBS:
		_obj_sig(m, _sub_obj(m), sig)
	sig["counter.particle_spy"] = _norm(_pspy.log, 0)
	sig["counter.shake_spy"] = _norm(_sspy.log, 0)
	_counters_delta(c0, sig)
	return sig


func _sig_diff(p_a: Dictionary, p_b: Dictionary) -> String:
	var names: Array = []
	for k in p_a:
		if not p_b.has(k) or String(p_b[k]) != String(p_a[k]):
			names.append(String(k))
	for k in p_b:
		if not p_a.has(k):
			names.append(String(k))
	names.sort()
	return ",".join(PackedStringArray(names))


func _variant(p_name: String, p_cfg: Dictionary, p_seed: int, p_outside: bool) -> void:
	var b := _run_arm(false, p_cfg, _mk_batch(p_seed, p_outside))
	var a := _run_arm(true, p_cfg, _mk_batch(p_seed, p_outside))
	var diff := _sig_diff(a, b)
	var head: String = "首 12 个差异键：" + ",".join(diff.split(",").slice(0, 12)) if diff != "" else ""
	_check(p_name, diff == "", head)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {"boost": PerfGovernor.boost_override,
		"settings": {},
		"frame": GameConfig.frame_stamp,
		"gseed": randi(),
		"scache": GameFeelDirector.settings_cache,
		"thin": GameFeelDirector.burst_thin_override}
	for k in SETTINGS_KEYS:
		_saved.settings[k] = {"had": Meta._settings.has(k), "v": Meta._settings.get(k)}
	PerfGovernor.set_process(false)
	GameFeelDirector.burst_thin_override = -2    # 暴击粒子 1/4 采样强制关：粒子数可精确断言
	await _boot_scene()
	_g_boot_checks()
	if _fail == 0:
		_install_spies()
		GameConfig.frame_stamp = TEST_FRAME
		var base := {"boost": 0, "fx": 2, "shake": true, "half": 0}
		print("── V 两臂签名对拍（缓存开 vs 每次直读） ──")
		_variant("V1 默认（保帧关、特效高、震屏开、结算逐条消费）：两臂订阅者全量脚本变量 + 计数器增量 + 间谍日志逐键相同",
			base, BATCH_SEED, false)
		_p_targeted(base)
		var boost := {"boost": 1, "fx": 2, "shake": true, "half": 0}
		_variant("V2 保帧开（视口内聚合 + 视口外早退）：两臂逐键相同", boost, BATCH_SEED + 1, true)
		_p_boost(boost)
		var low := {"boost": 0, "fx": 0, "shake": false, "half": 0}
		_variant("V3 特效低 + 震屏关：两臂逐键相同", low, BATCH_SEED + 2, false)
		_p_fx_freshness(low, base)
		var half := {"boost": 0, "fx": 2, "shake": true, "half": 1}
		_variant("V4 HUD/遗物结算半频（关门帧暂存、开门帧一并消费）：两臂逐键相同", half, BATCH_SEED + 3, false)
		_p_cache_fields()
		_p_fresh_instance()
		_p_source_anchors()
		_z_selftest()
		_uninstall_spies()
	_gl.state = GameConst.GameStatus.MENU
	(_gl.popup_manager as PopupManager).clear_all()   # 清场归还：活跃跳字不带到进程退出
	_main.queue_free()
	await tree.process_frame
	await tree.process_frame
	_restore_all()
	_check("Z9 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
			% [_pass + _fail + 1, EXPECTED_N], _pass + _fail + 1 == EXPECTED_N,
			"executed=%d" % (_pass + _fail + 1))
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	_completed = true


func _g_boot_checks() -> void:
	print("── G 夹具 ──")
	_check("G1 场景启动后拿到 GameLoop 与四个订阅者", _gl != null and _gl.game_feel != null
		and _gl.popup_manager != null and _gl.hud != null and _gl.relic_handler != null, "")
	if _gl == null or _gl.game_feel == null:
		return
	_check("G2 场景里的 game_feel 经 setup 初始化（持设置缓存）",
		bool(_gl.game_feel._settings_cache_ready), "ready=%s" % str(_gl.game_feel._settings_cache_ready))


func _install_spies() -> void:
	_orig_particles = _gl.game_feel.particles
	_orig_shake = _gl.game_feel.shake
	_pspy = ParticleSpy.new()
	_sspy = ShakeSpy.new()
	_gl.game_feel.particles = _pspy
	_gl.game_feel.shake = _sspy
	_set_setting("damage_numbers_on", true)
	_snap_subs()


func _uninstall_spies() -> void:
	_gl.game_feel.particles = _orig_particles
	_gl.game_feel.shake = _orig_shake
	_pspy.free()
	_sspy = null


func _p_targeted(p_cfg: Dictionary) -> void:
	print("── P 定点行为（V1 批、缓存开臂之后读） ──")
	var rh: RelicHandler = _gl.relic_handler
	var s0: Dictionary = _snap.relic_handler
	var h0: Dictionary = _snap.hud
	var n_elite := 0
	var n_mom := 0
	for i in N_RESULTS:
		if i % 3 != 2:
			n_elite += 1
		if i % 3 == 1:
			n_mom += 1
	_check("P1 遗物乘区计数：带 elite_dmg 的结算 %d 条 → elite_dmg_hits 增 %d；带 bounce_dmg 的 %d 条 → momentum_hits 增 %d（空乘区表不计）"
			% [n_elite, n_elite, n_mom, n_mom],
		rh.elite_dmg_hits - int(s0.elite_dmg_hits) == n_elite
		and rh.momentum_hits - int(s0.momentum_hits) == n_mom,
		"elite +%d（期望 %d） momentum +%d（期望 %d）" % [rh.elite_dmg_hits - int(s0.elite_dmg_hits),
		n_elite, rh.momentum_hits - int(s0.momentum_hits), n_mom])
	var hud: HUD = _gl.hud
	var expect_total := 0.0
	for i in N_RESULTS:
		expect_total += 1.0 + float(i % 37) * 0.5
	_check("P2 HUD 总伤害逐条累加（半频关）：%d 条合计 %.1f" % [N_RESULTS, expect_total],
		absf(hud.total_damage - float(h0.total_damage) - expect_total) < 1.0e-6,
		"got %.3f" % (hud.total_damage - float(h0.total_damage)))
	_check("P3 震屏开：每条结算都申请一次震屏（震屏间谍 %d 次；特效高档粒子间谍 %d 次 = 全批）"
			% [_sspy.log.size(), _pspy.log.size()],
		_sspy.log.size() == N_RESULTS and _pspy.log.size() == N_RESULTS,
		"shake=%d particles=%d" % [_sspy.log.size(), _pspy.log.size()])
	_check("P4 保帧关：跳字照起（合并登记表非空）且秒窗聚合为 0",
		not _gl.popup_manager._merge_registry.is_empty() and int(_gl.popup_manager._agg_window_hits) == 0,
		"merge=%d agg_hits=%d" % [_gl.popup_manager._merge_registry.size(),
		int(_gl.popup_manager._agg_window_hits)])


func _p_boost(p_cfg: Dictionary) -> void:
	print("── P 保帧开定点（V2 批、缓存开臂之后读） ──")
	var pm: PopupManager = _gl.popup_manager
	var s0: Dictionary = _snap.popup_manager
	var n_outside := 0
	for i in N_RESULTS:
		if (i % 4) == 3:
			n_outside += 1
	var n_agg := pm._agg_window_hits - int(s0._agg_window_hits)
	_check("P5 保帧开：视口外结算早退、视口内结算进秒窗聚合（hits 增 %d = %d − %d），不起新跳字"
			% [n_agg, N_RESULTS, n_outside],
		n_agg == N_RESULTS - n_outside
		and pm._agg_window_value - float(s0._agg_window_value) > 0.0
		and int(s0._merge_registry.size()) == pm._merge_registry.size(),
		"agg_hits +%d expect %d merge %d→%d" % [n_agg,
		N_RESULTS - n_outside, int(s0._merge_registry.size()), pm._merge_registry.size()])
	_check("P6 保帧开：色差/顿帧的可见判定框内才施加——震屏间谍次数 = 视口内条数",
		_sspy.log.size() == N_RESULTS - n_outside, "shake=%d expect=%d" % [_sspy.log.size(), N_RESULTS - n_outside])


func _p_fx_freshness(p_low: Dictionary, p_high: Dictionary) -> void:
	print("── P 设置缓存新鲜度（set_setting 写口后下一次回调即生效） ──")
	for cache_on in [true, false]:
		var tag := "缓存开" if cache_on else "每次直读"
		_run_arm(cache_on, p_low, _mk_batch(BATCH_SEED + 10, false))
		var n_low := _pspy.log.size()
		_run_arm(cache_on, p_high, _mk_batch(BATCH_SEED + 10, false))
		var n_high := _pspy.log.size()
		_run_arm(cache_on, {"boost": 0, "fx": 2, "shake": false, "half": 0}, _mk_batch(BATCH_SEED + 10, false))
		var n_shake_off := _sspy.log.size()
		_check("P7 %s臂：特效低档只有暴击出粒子（%d 次 = 暴击条数）、高档每条都出（%d 次）——写口后的档位被读到" % [tag, n_low, n_high],
			n_low == N_CRIT and n_high == N_RESULTS, "")
		_check("P8 %s臂：震屏关 → 震屏间谍 0 次" % tag, n_shake_off == 0, "shake=%d" % n_shake_off)


func _p_cache_fields() -> void:
	print("── P 缓存字段与设置读口一致 ──")
	var gf: GameFeelDirector = _gl.game_feel
	var ok := true
	var detail := ""
	for q in [0, 1, 2]:
		_set_setting("fx_quality", q)
		var direct := clampi(int(Meta.settings("fx_quality")), 0, 2)
		if gf._fx_q_cache != direct or gf._fx_quality_now() != direct or direct != q:
			ok = false
			detail = "q=%d cache=%d now=%d" % [q, int(gf._fx_q_cache), int(gf._fx_quality_now())]
	_check("P9 fx_quality 写 0/1/2：缓存值与读口每次都等于 Meta.settings",
		ok, detail)
	var ok2 := true
	for sv in [false, true, false]:
		_set_setting("shake_on", sv)
		if gf._shake_on_cache != bool(Meta.settings("shake_on")) or gf._shake_on_now() != sv:
			ok2 = false
	_check("P10 shake_on 写 假/真/假：缓存值与读口每次都翻转", ok2, "")
	# 直改内部表（不走写口）时缓存臂不跟随——写即存盘档之外的改法只有测试会做，记为口径
	Meta._settings["fx_quality"] = 0
	_check("P11 不走写口直改内部表：缓存臂读到的仍是写口留下的 2（缓存只认 set_setting 写口）",
		gf._fx_quality_now() == 2 and int(Meta.settings("fx_quality")) == 0, "")
	_set_setting("fx_quality", 2)


func _p_fresh_instance() -> void:
	print("── P 未经 setup 的实例（测试直构）每次直读 ──")
	var g2 := GameFeelDirector.new()
	GameFeelDirector.settings_cache = true
	_set_setting("fx_quality", 1)
	var ok := not bool(g2._settings_cache_ready) and int(g2._fx_quality_now()) == 1
	_set_setting("fx_quality", 2)
	ok = ok and int(g2._fx_quality_now()) == 2
	_check("P12 GameFeelDirector.new() 不持缓存：fx_quality 写 1 再写 2，读口跟着变", ok, "")
	g2.free()


func _p_source_anchors() -> void:
	print("── S 源码锚 ──")
	var pm_src: String = (load("res://scripts/ui/popup_manager.gd") as GDScript).source_code
	var body := pm_src.split("func on_damage_resolved")[1].split("\nfunc ")[0]
	_check("S1 popup_manager.on_damage_resolved 里 PerfGovernor.boost_mode() 恰好读 1 次（其余 5 处用同一个局部值）",
		body.count("PerfGovernor.boost_mode()") == 1 and body.count("if boost") >= 4,
		"reads=%d" % body.count("PerfGovernor.boost_mode()"))
	var gf_src: String = (load("res://scripts/gamefeel/game_feel_director.gd") as GDScript).source_code
	var gbody := gf_src.split("func on_damage_resolved")[1].split("\nfunc ")[0]
	_check("S2 game_feel_director.on_damage_resolved 不再直读 Meta.settings（走 _fx_quality_now）",
		gbody.count("Meta.settings(") == 0 and gbody.count("_fx_quality_now()") == 2, "")
	var rbody: String = gf_src.split("func add_trauma_for_level")[1].split("\nfunc ")[0]
	_check("S3 game_feel_director.add_trauma_for_level 不再直读 Meta.settings（走 _shake_on_now）",
		rbody.count("Meta.settings(") == 0 and rbody.count("_shake_on_now()") == 1, "")


func _z_selftest() -> void:
	# 对拍器自检：缺键 / 值不同都报得出来、全同返回空（两臂逐键相同的结论才算数）
	var a := {"k1": "x", "k2": "y"}
	var ok := _sig_diff(a, {"k2": "y"}) == "k1" and _sig_diff({"k2": "y"}, {"k2": "z"}) == "k2" \
		and _sig_diff(a, {"k1": "x", "k2": "y"}) == ""
	_check("Z1 对拍器自检：缺键 / 值不同都能报出来，全同返回空", ok, "")


func _restore_all() -> void:
	GameFeelDirector.settings_cache = bool(_saved.scache)
	GameFeelDirector.burst_thin_override = int(_saved.thin)
	PerfGovernor.boost_override = int(_saved.boost)
	for k in SETTINGS_KEYS:
		_restore_setting(k)
	GameConfig.frame_stamp = int(_saved.frame)
	seed(int(_saved.gseed))
