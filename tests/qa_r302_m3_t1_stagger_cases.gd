# tests/qa_r302_m3_t1_stagger_cases.gd（M3-T1 用例体——入口运行时加载）
# 覆盖（Player.sub_group_stagger 默认关；关=改前步序逐位不变）：
#   s0 开关默认关。
#   s1 开关关：四组残留相位（_wpn_lod_phase / _sub_lod_ctr）× 12 步——主武器组与副武组三组
#      （副本/镜面/护航舰）的 tick 步序同改前口径：主武器组每 2 步 1 次，副武组每 4 步 1 次
#      且只落在主武器组也执行的步上，dt 逐位 DT×2 / DT×4。
#   s2 开关开：四组残留相位 × 240 步——副武组 tick 60 次、每次都不在主武器组执行的步、
#      每次 dt = 4×该步 p_game_delta（含变 dt 复测）、tick 期间 lod_beats=4 ∧
#      lod_dt_doubled=true、三组同步、主武器组与副武组 tick 都在 SimQueryShare 相位括号内。
#   s3 开关开：主武器组 tick 步序与 dt 序列同开关关（每 2 步 1 次）。
#   s4 weapon_lod_on() 为假：开关开/关副武组都每步 tick、dt 原值、两臂相同。
# 夹具纪律（qa_r289_weaponlod / qa_r291qa_probe 同款）：main.tscn 真链 boot 后冻结引擎自动
# process，全部直驱 player.tick；入口快照还原、盘档自清。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const SimQueryShare = preload("res://scripts/combat/weapon/sim_query_share.gd")
const DT := 1.0 / 60.0
const PHASES := [[0, 0], [0, 1], [1, 0], [1, 1]]     # 初始 [_wpn_lod_phase, _sub_lod_ctr]
# 开关关时副武组 tick 的步号（12 步，与 PHASES 同序）：主武器组在奇数步（phase0=0）或
# 偶数步（phase0=1）执行，副武组每 4 步 1 次且落在主武器执行的步上
const OFF_SUB_STEPS := [[3, 7, 11], [1, 5, 9], [2, 6, 10], [0, 4, 8]]


# 桩：记下每次 tick 收到的 dt 与当时的两个静态值（WeaponBase.tick 全覆写，零副作用）
class ProbeWeapon extends WeaponBase:
	var calls: int = 0
	var dt_log: Array[float] = []
	var beats_log: Array[int] = []
	var dbl_log: Array[bool] = []
	var phase_log: Array[bool] = []          # tick 时是否在 SimQueryShare 相位括号内

	func tick(p_dt: float) -> void:
		calls += 1
		dt_log.append(p_dt)
		beats_log.append(WeaponBase.lod_beats)
		dbl_log.append(WeaponBase.lod_dt_doubled)
		phase_log.append(SimQueryShare._phase_ctr > 0)


# 护航舰桩（_summon_drones 为 Array[Node2D]，鸭子协议 tick）
class ProbeDrone extends Node2D:
	var calls: int = 0
	var dt_log: Array[float] = []
	var beats_log: Array[int] = []
	var dbl_log: Array[bool] = []
	var phase_log: Array[bool] = []

	func tick(p_dt: float) -> void:
		calls += 1
		dt_log.append(p_dt)
		beats_log.append(WeaponBase.lod_beats)
		dbl_log.append(WeaponBase.lod_dt_doubled)
		phase_log.append(SimQueryShare._phase_ctr > 0)


class StepLog:
	var main_at: Array[int] = []             # 主武器组 tick 的步号
	var main_dt: Array[float] = []           # 与 main_at 对齐：主武器组拿到的 dt
	var sub_at: Array[int] = []              # 副武组 tick 的步号
	var sub_dt: Array[float] = []            # 与 sub_at 对齐：副本拿到的 dt
	var step_dt: Array[float] = []           # 每步的 p_game_delta
	var both: int = 0                        # 主武器组与副武组同一步都 tick 的次数
	var synced: bool = true                  # 副武组三组每步是否同 tick / 同不 tick


var tree: SceneTree
var _gl: Node = null
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_settings: Dictionary = {}
var _saved_css: Vector2i = Vector2i.ZERO
var _saved_zoom: Vector2 = Vector2.ONE
var _saved_notch: int = 0
var _saved_snotch: int = 0
var _slot_backup: Variant = null
var _slot0_added: bool = false
var _copies_backup: Array = []
var _mirrors_backup: Array = []
var _drones_backup: Array = []
var _main: ProbeWeapon = null
var _copy: ProbeWeapon = null
var _mirror: ProbeWeapon = null
var _drone: ProbeDrone = null


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved_settings = Meta._settings.duplicate(true)   # 入口快照（收尾还原——磁盘不留测试痕；深拷贝防嵌套被写穿）
	await _boot()
	PerfGovernor.set_process(false)
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = 3
	PerfGovernor.boost_override = 1
	PerfGovernor.deep_override = -1
	PerfGovernor.set_deep_active(false)
	Meta.set_setting("fx_quality", 2)                 # r230 先例：钉高防跨套件 user:// 残留漂门
	Meta.set_setting("boost_res", 85)
	Meta.set_setting("perf_boost", 1)
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.player.set("_dead", false)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.set("xp_need", 1.0e12)
	tree.paused = false
	_install()
	_s0_default()
	_s1_off_sequence()
	_s2_on_sequence()
	_s3_main_same()
	_s4_lod_off()
	await _cleanup()


func _boot() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate()
	_gl.name = "M3T1Stagger"
	tree.root.add_child(_gl)
	await tree.process_frame
	await tree.process_frame
	_check("boot 成功（main.tscn 真链）", bool(_gl.get("boot_ready")), str(_gl.get("boot_fatal")))
	_gl.set_physics_process(false)
	_gl.set_process(false)
	_saved_css = _gl.get_window().content_scale_size
	_saved_zoom = _gl.camera.zoom if _gl.camera != null else Vector2.ONE
	_saved_notch = int(_gl.get("_boost_applied_notch"))
	_saved_snotch = GameLoop._s_boost_applied_notch


func _install() -> void:
	# 主武器组：槽 0 换桩；副武组三组各放一个桩（数组入口快照，收尾还原）
	var slots: Array = _gl.player.weapon_slots
	_main = ProbeWeapon.new()
	if slots.is_empty():
		slots.append(_main)
		_slot0_added = true
	else:
		_slot_backup = slots[0]
		slots[0] = _main
	_copies_backup = _gl.player._summon_copies.duplicate()
	_gl.player._summon_copies.clear()
	_copy = ProbeWeapon.new()
	_gl.player._summon_copies.append(_copy)
	_mirrors_backup = _gl.player._mirror_images.duplicate()
	_gl.player._mirror_images.clear()
	_mirror = ProbeWeapon.new()
	_gl.player._mirror_images.append(_mirror)
	_drones_backup = _gl.player._summon_drones.duplicate()
	_gl.player._summon_drones.clear()
	_drone = ProbeDrone.new()
	_gl.player._summon_drones.append(_drone)


func _s0_default() -> void:
	print("── s0 开关默认关 ──")
	_check("s0 Player.sub_group_stagger 默认 false", Player.sub_group_stagger == false,
		str(Player.sub_group_stagger))


func _s1_off_sequence() -> void:
	print("── s1 开关关：四组残留相位 × 12 步，步序同改前口径 ──")
	Player.sub_group_stagger = false
	PerfGovernor.deep_override = 1
	for k in range(PHASES.size()):
		var tag := "s1[%d] phase=%d ctr=%d" % [k, PHASES[k][0], PHASES[k][1]]
		var rec := _run_from(PHASES[k][0], PHASES[k][1], 12)
		var exp_sub: Array = OFF_SUB_STEPS[k]
		var exp_main: Array = []
		for i in range(12):
			if (i % 2 == 1) == (PHASES[k][0] == 0):
				exp_main.append(i)
		var d := _brief(rec)
		_check("%s 副武组 tick 步序 = %s" % [tag, str(exp_sub)],
			_same(rec.sub_at, exp_sub), d)
		_check("%s 主武器组 tick 步序 = %s" % [tag, str(exp_main)],
			_same(rec.main_at, exp_main), d)
		_check("%s 副武组只落在主武器组也执行的步上（同 tick 步数 = 副武组 tick 数）" % tag,
			rec.both == rec.sub_at.size() and not rec.sub_at.is_empty(), d)
		_check("%s 副武组 dt 逐位 = DT×4 / 主武器组 dt 逐位 = DT×2" % tag,
			_all_eq(rec.sub_dt, DT * 4.0) and _all_eq(rec.main_dt, DT * 2.0),
			"sub_dt=%s main_dt=%s" % [str(rec.sub_dt), str(rec.main_dt)])
		_check("%s tick 期间静态值：副武组 (lod_beats=4, lod_dt_doubled=true) / 主武器组 (2, true)" % tag,
			_sub_statics(4, true) and _statics_ok(_main, 2, true), _statics_detail())
		_check("%s 副武组三组（副本/镜面/护航舰）dt 逐次相同、都在相位括号内" % tag,
			rec.synced and _three_groups_same_dt() and _all_in_phase(), d)
		_check("%s 主武器组 tick 都在相位括号内" % tag, _all_in_phase(true), d)


func _s2_on_sequence() -> void:
	print("── s2 开关开：四组残留相位 × 240 步 ──")
	Player.sub_group_stagger = true
	PerfGovernor.deep_override = 1
	for k in range(PHASES.size()):
		var tag := "s2[%d] phase=%d ctr=%d" % [k, PHASES[k][0], PHASES[k][1]]
		var rec := _run_from(PHASES[k][0], PHASES[k][1], 240)
		var d := _brief(rec)
		_check("%s 副武组 tick 60 次" % tag, rec.sub_at.size() == 60, d)
		_check("%s 副武组每次 tick 的步上主武器组都没 tick" % tag, rec.both == 0, d)
		_check("%s 副武组每 4 步 1 次（间隔恒 4，首个在 4 步内）" % tag,
			_gaps_all(rec.sub_at, 4), d)
		_check("%s 副武组 dt 逐位 = DT×4" % tag, _all_eq(rec.sub_dt, DT * 4.0), d)
		_check("%s tick 期间静态值：副武组 (lod_beats=4, lod_dt_doubled=true) / 主武器组 (2, true)" % tag,
			_sub_statics(4, true) and _statics_ok(_main, 2, true), _statics_detail())
		_check("%s 副武组三组各 tick 60 次、dt 逐次相同、都在相位括号内" % tag,
			rec.synced and _three_groups_n(60) and _all_in_phase(), d)
		_check("%s 主武器组 tick 120 次、每 2 步 1 次、dt 逐位 = DT×2、都在相位括号内" % tag,
			rec.main_at.size() == 120 and _gaps_all(rec.main_at, 2)
				and _all_eq(rec.main_dt, DT * 2.0) and _all_in_phase(true), d)
	# 变 dt：倍率逐次对「该步的 p_game_delta」成立
	var dts: Array[float] = []
	for i in range(24):
		dts.append(DT * (1.0 + 0.1 * float(i % 5)))
	var vlog := _run_from(0, 0, 24, dts)
	_check("s2 变 dt 24 步：副武组 tick 6 次、每次 dt 逐位 = 4×该步 p_game_delta",
		vlog.sub_at.size() == 6 and _scaled_eq(vlog.sub_dt, vlog.sub_at, vlog.step_dt, 4.0),
		"%s sub_dt=%s" % [_brief(vlog), str(vlog.sub_dt)])
	_check("s2 变 dt 24 步：主武器组 tick 12 次、每次 dt 逐位 = 2×该步 p_game_delta",
		vlog.main_at.size() == 12 and _scaled_eq(vlog.main_dt, vlog.main_at, vlog.step_dt, 2.0),
		_brief(vlog))


func _s3_main_same() -> void:
	print("── s3 开关开：主武器组 tick 步序与 dt 序列同开关关 ──")
	PerfGovernor.deep_override = 1
	for k in range(PHASES.size()):
		Player.sub_group_stagger = false
		var off := _run_from(PHASES[k][0], PHASES[k][1], 240)
		Player.sub_group_stagger = true
		var on := _run_from(PHASES[k][0], PHASES[k][1], 240)
		var same := _same(on.main_at, off.main_at) and on.main_dt == off.main_dt
		_check("s3[%d] phase=%d ctr=%d 主武器组 240 步 tick 步序与 dt 序列：开关开 = 开关关" % [k, PHASES[k][0], PHASES[k][1]],
			same and on.main_at.size() == 120 and _gaps_all(on.main_at, 2),
			"off=%s on=%s" % [_brief(off), _brief(on)])


func _s4_lod_off() -> void:
	print("── s4 weapon_lod_on() 为假：副武组每步 tick、dt 原值，与开关无关 ──")
	PerfGovernor.deep_override = 0
	Player.sub_group_stagger = false
	var off := _run_from(0, 0, 8)
	var off_statics := _sub_statics(2, false) and _statics_ok(_main, 2, false) and _three_groups_n(8)
	Player.sub_group_stagger = true
	var on := _run_from(0, 0, 8)
	var on_statics := _sub_statics(2, false) and _statics_ok(_main, 2, false) and _three_groups_n(8)
	var every: Array = [0, 1, 2, 3, 4, 5, 6, 7]
	_check("s4 前置：weapon_lod_on() 为假", not PerfGovernor.weapon_lod_on(), "")
	for pair in [["开关关", off, off_statics], ["开关开", on, on_statics]]:
		var rec: StepLog = pair[1]
		_check("s4 %s：主武器组与副武组都每步 tick（8 次）、副武组三组同步" % pair[0],
			_same(rec.sub_at, every) and _same(rec.main_at, every) and rec.synced, _brief(rec))
		_check("s4 %s：dt 原值逐位 = DT（主武器组 / 副武组）" % pair[0],
			_all_eq(rec.sub_dt, DT) and _all_eq(rec.main_dt, DT), _brief(rec))
		_check("s4 %s：tick 期间静态值 (lod_beats=2, lod_dt_doubled=false)（主武器组 / 副武组）且副武组三组各 tick 8 次" % pair[0],
			bool(pair[2]), _statics_detail())
	_check("s4 两臂步序与 dt 序列相同",
		_same(on.sub_at, off.sub_at) and _same(on.main_at, off.main_at)
			and on.sub_dt == off.sub_dt and on.main_dt == off.main_dt,
		"off=%s on=%s" % [_brief(off), _brief(on)])


# ── 支撑 ──────────────────────────────────────────────────────────
func _run_from(p_phase: int, p_ctr: int, p_n: int, p_dts: Array = []) -> StepLog:
	# 从指定残留相位直驱 p_n 个物理步，逐步记主武器组/副武组是否 tick
	_clear_logs()
	_gl.player.set("_wpn_lod_phase", p_phase)
	_gl.player.set("_sub_lod_ctr", p_ctr)
	var rec := StepLog.new()
	for i in range(p_n):
		var dt: float = float(p_dts[i]) if i < p_dts.size() else DT
		var m0: int = _main.calls
		var c0: int = _copy.calls
		var r0: int = _mirror.calls
		var d0: int = _drone.calls
		_gl.player.tick(dt, Vector2.ZERO)
		var m: bool = _main.calls > m0
		var c: bool = _copy.calls > c0
		var r: bool = _mirror.calls > r0
		var d: bool = _drone.calls > d0
		rec.step_dt.append(dt)
		if m:
			rec.main_at.append(i)
			rec.main_dt.append(_main.dt_log[_main.dt_log.size() - 1])
		if not (c == r and r == d):
			rec.synced = false
		if c:
			rec.sub_at.append(i)
			rec.sub_dt.append(_copy.dt_log[_copy.dt_log.size() - 1])
		if m and (c or r or d):
			rec.both += 1
	return rec


func _clear_logs() -> void:
	for s in [_main, _copy, _mirror, _drone]:
		s.calls = 0
		s.dt_log.clear()
		s.beats_log.clear()
		s.dbl_log.clear()
		s.phase_log.clear()


func _same(p_a: Array, p_b: Array) -> bool:
	if p_a.size() != p_b.size():
		return false
	for i in range(p_a.size()):
		if p_a[i] != p_b[i]:
			return false
	return true


func _all_eq(p_log: Array, p_v: float) -> bool:
	if p_log.is_empty():
		return false
	for v in p_log:
		if float(v) != p_v:
			return false
	return true


func _scaled_eq(p_got: Array, p_at: Array, p_step_dt: Array, p_mul: float) -> bool:
	# p_got[j] 逐位 == p_step_dt[p_at[j]] × p_mul
	if p_got.size() != p_at.size():
		return false
	for j in range(p_got.size()):
		if float(p_got[j]) != float(p_step_dt[int(p_at[j])]) * p_mul:
			return false
	return true


func _gaps_all(p_at: Array, p_gap: int) -> bool:
	if p_at.is_empty() or int(p_at[0]) >= p_gap:
		return false
	for j in range(1, p_at.size()):
		if int(p_at[j]) - int(p_at[j - 1]) != p_gap:
			return false
	return true


func _statics_ok(p_stub, p_beats: int, p_dbl: bool) -> bool:
	if p_stub.beats_log.size() != p_stub.dt_log.size() or p_stub.dbl_log.size() != p_stub.dt_log.size():
		return false
	for i in range(p_stub.dt_log.size()):
		if int(p_stub.beats_log[i]) != p_beats or bool(p_stub.dbl_log[i]) != p_dbl:
			return false
	return true


func _sub_statics(p_beats: int, p_dbl: bool) -> bool:
	return (_statics_ok(_copy, p_beats, p_dbl) and _statics_ok(_mirror, p_beats, p_dbl)
			and _statics_ok(_drone, p_beats, p_dbl))


func _three_groups_same_dt() -> bool:
	return _three_groups_n(_copy.calls)


func _three_groups_n(p_n: int) -> bool:
	# 副武组三组 tick 次数同为 p_n 且 dt 逐次相同
	if _copy.calls != p_n or _mirror.calls != p_n or _drone.calls != p_n:
		return false
	for i in range(p_n):
		if _copy.dt_log[i] != _mirror.dt_log[i] or _copy.dt_log[i] != _drone.dt_log[i]:
			return false
	return true


func _all_in_phase(p_main_only: bool = false) -> bool:
	var stubs: Array = [_main] if p_main_only else [_copy, _mirror, _drone]
	for s in stubs:
		if s.phase_log.size() != s.dt_log.size() or s.dt_log.is_empty():
			return false
		for v in s.phase_log:
			if not bool(v):
				return false
	return true


func _statics_detail() -> String:
	return "main beats=%s dbl=%s | copy beats=%s dbl=%s" % [str(_main.beats_log), str(_main.dbl_log),
		str(_copy.beats_log), str(_copy.dbl_log)]


func _brief(p_log: StepLog) -> String:
	var sub: Array = p_log.sub_at.slice(0, mini(8, p_log.sub_at.size()))
	return "sub_n=%d sub_at[..8]=%s main_n=%d main_at[..4]=%s both=%d synced=%s" % [
		p_log.sub_at.size(), str(sub), p_log.main_at.size(),
		str(p_log.main_at.slice(0, mini(4, p_log.main_at.size()))), p_log.both, str(p_log.synced)]


func _cleanup() -> void:
	print("── 收尾（夹具还原） ──")
	# 桩武器槽 / 三组副武数组还原
	var slots: Array = _gl.player.weapon_slots
	if _slot0_added:
		slots.erase(_main)
	elif _slot_backup != null:
		slots[0] = _slot_backup
	_gl.player._summon_copies.clear()
	for c in _copies_backup:
		_gl.player._summon_copies.append(c)
	_gl.player._mirror_images.clear()
	for m in _mirrors_backup:
		_gl.player._mirror_images.append(m)
	_gl.player._summon_drones.clear()
	for d in _drones_backup:
		_gl.player._summon_drones.append(d)
	_slot_backup = null
	_copies_backup = []
	_mirrors_backup = []
	_drones_backup = []
	_main.free()
	_copy.free()
	_mirror.free()
	_drone.free()
	_main = null
	_copy = null
	_mirror = null
	_drone = null
	# 开关 / 静态值 / 降载注入 / 设置还原
	Player.sub_group_stagger = false
	WeaponBase.lod_dt_doubled = false
	WeaponBase.lod_beats = 2
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	PerfGovernor.set_deep_active(false)
	_gl._deep_on_acc = 0.0
	_gl._deep_off_acc = 0.0
	_gl._deep_dwell_s = 0.0
	_gl.get_window().content_scale_size = _saved_css
	if _gl.camera != null:
		_gl.camera.zoom = _saved_zoom
	_gl.set("_boost_applied_notch", _saved_notch)
	GameLoop._s_boost_applied_notch = _saved_snotch
	# 盘档：按入口快照整体还原再落盘（写即存的键不逐个 erase——基线档里本来就有这些键，erase 会让档偏离跑前）
	Meta._settings = _saved_settings.duplicate(true)
	Meta._save()
	_gl.queue_free()
	await tree.process_frame
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	if _fail > 0:
		for f in _failures:
			print("  FAIL 项：%s" % f)
