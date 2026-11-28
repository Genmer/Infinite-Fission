# tests/qa_r302_qa1_timing_cases.gd —— R302 M2 结算队列开态时序与调度用例体（入口运行时加载）。
# 夹具：真 DamagePipeline + StubTarget（qa_r302_e1b_defaults 先例）。开态默认帽 = settle_budget_override
# -3 哨兵 + 帧率优先 + tier 1 注入，sim30_override -1 / -3 / -4 对应 60 / 30 / 90Hz；时间闸关（headless 确定）。
# T1 / T2 / T10 的落地条数与三个序列哈希，是按 flush_queue / _queue_maintenance 的规则对同一到达序列逐步推出来的。
# 2026-11-28 D1 修复后 T1b / T3 的推算值重算：过期强制落地额用完后的过期条改走普通落地额（要过时间闸），
# 一步合计仍 ≤ 落地帽 + 过期强制落地帽；T1a / T1c-1 / T2 / T10 的到达序列碰不到这个状态，推算值不变。
extends RefCounted

const SEED := 20261128
const EXPECTED_N := 60                  # 用例总数（含 Z1 对拍器自检与 Z9 守卫）
const STEPS := 600
const UID_BASE := 100000                # 幂等键高位取 source_uid：留 2^19 以下不碰 int64 符号位
const DIAG_KEYS := ["queue_on", "time_gate_on", "N", "stale_cap", "deadline_us", "stale_frames",
	"depth", "queue_peak", "delay_peak", "flush_us",
	"arc_enq", "arc_land", "proj_enq", "proj_land", "burst_enq", "burst_land",
	"rxn_enq", "rxn_land", "field_enq", "field_land", "other_enq", "other_land"]
# game_loop.gd diag_counts() 实际从 diag_window() 读取的键
const DIAG_READ_KEYS := ["queue_peak", "delay_peak", "flush_us", "arc_enq", "arc_land", "proj_enq",
	"proj_land", "burst_enq", "burst_land", "rxn_enq", "rxn_land", "field_enq", "field_land",
	"other_enq", "other_land"]
const REC_KEYS := ["landed", "events", "stale", "depth", "head", "keys", "dmg", "crit", "waits"]
# T1a 每档：sim30 覆盖、每步基础条数、突发 1（每 37 步）、突发 2（每 101 步）、过期窗、
# 入队、落地、过期落地、步末最大队深、末步队深、落地条数序列哈希、过期落地序列哈希、步末队深序列哈希、档名
const T1A := [[-1, 150, 24, 8, 12, 90432, 88578, 30978, 1886, 1854, 726809, 629830, 181528, "60Hz"],
	[-3, 240, 36, 12, 6, 144648, 143160, 27960, 1536, 1488, 576721, 382763, 288659, "30Hz"],
	[-4, 100, 12, 4, 18, 60216, 58380, 19980, 1852, 1836, 647071, 249084, 542226, "90Hz"]]
# T1b 每档：sim30 覆盖、每步条数、过期窗、入队、落地、过期落地、过载丢弃、首个过载丢弃步、最大等待、落地条数序列哈希、档名
const T1B := [[-1, 300, 12, 180000, 113448, 111624, 62456, 21, 14, 539247, "60Hz"],
	[-4, 150, 18, 90000, 74740, 72566, 11164, 92, 28, 905232, "90Hz"]]
const TIERS := [[96, 96, 12], [192, 192, 6], [64, 64, 18]]     # 60 / 30 / 90Hz：落地帽、过期强制落地帽、过期窗
const TIER_L := [[96, 192, 64], [192, 384, 128]]              # tier 1 / tier 2 的落地帽
const TIER_S := [96, 192, 64]                                 # 过期强制落地帽表值
const TIER_W := [12, 6, 18]                                  # 顺延过期窗
const TIER_D := [48, 96, 32]                                 # 派发帽表值
const TIER_SW := [30, 15, 45]                                # 派发顺延过期窗
const TIER_HZ := [60, 30, 90]


# 结算目标桩（Enemy 子类——DamageContext.target 硬类型）；take_result 只扣血。
class StubTarget extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _saved := {}
var _pipe: DamagePipeline = null
var _targets: Array = []
var _scraps: Array = []                 # T4 的一次性目标（入队后置亡 / 改 uid）
var _flush_total: int = 0               # 本套件驱动的冲刷次数
var _drive_flush: int = 0               # 其中固定步驱动（_drive）里的冲刷次数（T11-1 逐次核对的分母）
var _peak_bad: int = 0                  # _delay_peak_flush 与该次冲刷落地条目最大等待不符的次数
var _cur_w: int = 0
var _fifo_on: bool = false
var _enq_seq := {}                      # 幂等键 → 入队序号 × 8 + 来源
var _seq: int = 0
var _last_seq: int = -1
var _fifo_bad: int = 0                  # 落地次序倒退或重复（或查不到入队序号）的事件数
var _fifo_gap: int = 0                  # 落地序号跳号的事件数：硬上限裁掉队头后正常出现，无丢弃时应为 0
var _stamp_bad: int = 0
var _ev_n: int = 0
var _ev_stale: int = 0
var _ev_w: int = 0
var _r_landed: PackedInt32Array = PackedInt32Array()
var _r_events: PackedInt32Array = PackedInt32Array()
var _r_stale: PackedInt32Array = PackedInt32Array()
var _r_depth: PackedInt32Array = PackedInt32Array()
var _r_depth_flush: PackedInt32Array = PackedInt32Array()
var _r_head: PackedInt32Array = PackedInt32Array()
var _r_drop: PackedInt32Array = PackedInt32Array()
var _r_keys: PackedInt64Array = PackedInt64Array()
var _r_dmg: PackedFloat64Array = PackedFloat64Array()
var _r_crit: PackedByteArray = PackedByteArray()
var _r_waits: PackedInt32Array = PackedInt32Array()
var _land_src: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _enq_src: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _t2_rec := {}
var _t4_key_src := {}                   # T4 账本：幂等键 → 来源
var _t4_direct_src := {}                # T4 账本：白名单直结的幂等键 → 来源
var _t4_land: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _t4_dirland: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])
var _t4_enq_src: PackedInt32Array = PackedInt32Array([0, 0, 0, 0, 0, 0])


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


func _counter(p_key: StringName) -> int:
	return DebugStats.get_counter(p_key)


func _key(p_src: int, p_uid: int, p_frame: int) -> int:
	return DamagePipeline._idem_key_of(p_src, p_uid, p_frame)


func _mk_ctx(p_src: int, p_target: Enemy, p_frame: int, p_atk: float, p_crit: float) -> DamageContext:
	var ctx := DamageContext.make()
	ctx.source_uid = p_src
	ctx.target = p_target
	ctx.target_uid = p_target.uid
	ctx.frame_stamp = p_frame
	ctx.base_atk = p_atk
	ctx.crit_chance = p_crit
	ctx.pos = p_target.position
	return ctx


func _enq_ctx(p_source: int, p_target: Enemy, p_frame: int, p_atk: float, p_src: int) -> int:
	# 经 resolve 入队一条完整上下文的条目（暴击率 0）；先进先出核对开着时登记入队序号
	var key: int = _key(p_src, p_target.uid, p_frame)
	_pipe.resolve(_mk_ctx(p_src, p_target, p_frame, p_atk, 0.0), p_source)
	if _fifo_on:
		_enq_seq[key] = _seq * 8 + p_source
		_seq += 1
	return key


func _on_damage(p_r: DamageResult) -> void:
	_ev_n += 1
	var k: int = _key(p_r.source_uid, p_r.target_uid, p_r.frame_stamp)
	var wait: int = p_r.dispatch_enq_frame - p_r.frame_stamp
	_r_keys.append(k)
	_r_dmg.append(p_r.final_value)
	_r_crit.append(1 if p_r.is_crit else 0)
	_r_waits.append(wait)
	if wait > _ev_w:
		_ev_w = wait
	if wait > _cur_w:
		_ev_stale += 1
	if _fifo_on:
		var s: int = int(_enq_seq.get(k, -1))
		if s < 0 or (s >> 3) <= _last_seq:
			_fifo_bad += 1
		elif (s >> 3) != _last_seq + 1:
			_fifo_gap += 1
		if s >= 0:
			_last_seq = s >> 3
			_land_src.set(s & 7, _land_src[s & 7] + 1)
		if p_r.dispatch_enq_frame != int(_pipe._cur_frame_stamp):
			_stamp_bad += 1
	if _t4_key_src.has(k):
		var s4: int = int(_t4_key_src[k])
		_t4_land.set(s4, _t4_land[s4] + 1)
	elif _t4_direct_src.has(k):
		var d4: int = int(_t4_direct_src[k])
		_t4_dirland.set(d4, _t4_dirland[d4] + 1)


func _rec_reset() -> void:
	_r_landed = PackedInt32Array()
	_r_events = PackedInt32Array()
	_r_stale = PackedInt32Array()
	_r_depth = PackedInt32Array()
	_r_depth_flush = PackedInt32Array()
	_r_head = PackedInt32Array()
	_r_drop = PackedInt32Array()
	_r_keys = PackedInt64Array()
	_r_dmg = PackedFloat64Array()
	_r_crit = PackedByteArray()
	_r_waits = PackedInt32Array()
	_land_src = PackedInt32Array([0, 0, 0, 0, 0, 0])
	_enq_src = PackedInt32Array([0, 0, 0, 0, 0, 0])
	_ev_n = 0
	_ev_stale = 0
	_ev_w = 0
	_fifo_bad = 0
	_fifo_gap = 0
	_stamp_bad = 0
	_last_seq = -1


func _rec_pack(p_enq0: int) -> Dictionary:
	return {"landed": _r_landed, "events": _r_events, "stale": _r_stale, "depth": _r_depth,
		"head": _r_head, "keys": _r_keys, "dmg": _r_dmg, "crit": _r_crit, "waits": _r_waits,
		"depth_flush": _r_depth_flush, "drop": _r_drop, "enq": _stat("settle_enqueued") - p_enq0,
		"fifo_bad": _fifo_bad, "fifo_gap": _fifo_gap, "stamp_bad": _stamp_bad,
		"land_src": _land_src.duplicate(), "enq_src": _enq_src.duplicate()}


func _max_i(p_arr: PackedInt32Array) -> int:
	var m: int = 0
	for v in p_arr:
		if v > m:
			m = v
	return m


func _sum_i(p_arr: PackedInt32Array) -> int:
	var s: int = 0
	for v in p_arr:
		s += v
	return s


func _hash(p_arr: PackedInt32Array) -> int:
	var h: int = 0
	for v in p_arr:
		h = (h * 131 + v + 7) % 1000003
	return h


func _first_pos(p_arr: PackedInt32Array) -> int:
	for i in p_arr.size():
		if p_arr[i] > 0:
			return i
	return -1


func _last_i(p_arr: PackedInt32Array) -> int:
	return p_arr[p_arr.size() - 1] if p_arr.size() > 0 else 0


func _crit_n(p_arr: PackedByteArray) -> int:
	var s: int = 0
	for v in p_arr:
		s += v
	return s


func _rec_copy(p_a: Dictionary) -> Dictionary:
	var out := {}
	for k in REC_KEYS:
		out[k] = p_a[k].duplicate()
	return out


func _rec_diff(p_a: Dictionary, p_b: Dictionary) -> String:
	# 对拍器：9 个字段里不等或缺键的字段名（逗号分隔、排序），全同返回空串
	var names: Array = []
	for k in REC_KEYS:
		if not p_b.has(k) or p_b[k] != p_a[k]:
			names.append(String(k))
	names.sort()
	return ",".join(PackedStringArray(names))


func _rec_detail(p_a: Dictionary, p_b: Dictionary) -> String:
	# 对拍不等时：每个差异字段给首个不同位置与两臂取值
	var out: Array = []
	for k in REC_KEYS:
		if not p_b.has(k):
			out.append("%s 缺键" % k)
			continue
		if p_b[k] == p_a[k]:
			continue
		var sa: int = p_a[k].size()
		var sb: int = p_b[k].size()
		var i: int = 0
		while i < sa and i < sb and p_a[k][i] == p_b[k][i]:
			i += 1
		if i < sa and i < sb:
			out.append("%s@%d %s vs %s" % [k, i, p_a[k][i], p_b[k][i]])
		else:
			out.append("%s 长度 %d vs %d" % [k, sa, sb])
	return "; ".join(PackedStringArray(out))


func _rec_mutate(p_rec: Dictionary, p_k: String) -> void:
	# 自检用：把一个字段的第 3 个元素改掉
	if p_k == "keys":
		var a: PackedInt64Array = p_rec[p_k]
		a[3] += 1
		p_rec[p_k] = a
	elif p_k == "dmg":
		var b: PackedFloat64Array = p_rec[p_k]
		b[3] = b[3] + 0.5
		p_rec[p_k] = b
	elif p_k == "crit":
		var c: PackedByteArray = p_rec[p_k]
		c[3] = c[3] ^ 1
		p_rec[p_k] = c
	else:
		var d: PackedInt32Array = p_rec[p_k]
		d[3] += 1
		p_rec[p_k] = d


func _src_sum(p_arr: PackedInt32Array) -> int:
	var s: int = 0
	for v in p_arr:
		s += v
	return s




func _mk_targets(p_n: int) -> void:
	_targets.clear()
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = 5100 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = Vector2(360.0 + 30.0 * float(i % 10), 640.0 + 30.0 * float(i) / 10.0)
		tree.root.add_child(t)
		_targets.append(t)


func _teardown() -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	for t in _scraps:
		if is_instance_valid(t):
			t.free()
	_scraps.clear()
	_pipe = null


func _new_pipe(p_n_targets: int) -> void:
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(SEED)
	_mk_targets(p_n_targets)


func _tier(p_sim30: int) -> void:
	# 开态默认帽：-3 哨兵 + 帧率优先 + tier 1；sim30_override -1 / -3 / -4 = 60 / 30 / 90Hz；时间闸关
	DamagePipeline.settle_budget_override = -3
	DamagePipeline.queue_override = -1
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.pending_hard_cap_override = -1
	DamagePipeline.burst_land_override = -1
	PerfGovernor.mode_override = 0
	PerfGovernor.tier_override = 1
	GameConfig.mobile_override = -1
	GameLoop.sim90_guard_enabled = false
	GameLoop.screen_hz_override = -1.0
	GameLoop._sim90_fallback = false
	GameLoop.SIM_30HZ_ENABLED = true
	GameLoop.sim30_override = p_sim30
	GameLoop.sim_refresh_profile()


func _open_no_landing() -> void:
	# 开态、时间闸关、当步不落地（过期强制落地帽也关）——只看入队与维护
	DamagePipeline.settle_budget_override = 4096
	DamagePipeline.queue_override = 1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.landing_cap_override = 0
	DamagePipeline.stale_force_cap = 0
	DamagePipeline.pending_hard_cap_override = -1


func _drive(p_sim30: int, p_steps: int, p_base: int, p_b1: int, p_b2: int, p_crit: float,
		p_burst: int = -1, p_arr: PackedInt32Array = PackedInt32Array()) -> Dictionary:
	# 固定步驱动：每步 begin_frame → 入队（ctx 条目与票据交替；突发落在第 i%37==11、i%101==50 步；
	# 给了 p_arr 则每步条数直接取 p_arr[i]）→ flush_queue → dispatch_resolved_frame → end_frame
	_new_pipe(16)
	_tier(p_sim30)
	DamagePipeline.burst_land_override = p_burst
	_cur_w = DamagePipeline.settle_stale_frame_now()
	_enq_seq.clear()
	_seq = 0
	_rec_reset()
	var f0: int = int(_saved.frame) + 1000
	var src: int = UID_BASE
	var enq0: int = _stat("settle_enqueued")
	var drop0: int = _stat("settle_overload_drop")
	for i in p_steps:
		var f: int = f0 + i
		GameConfig.frame_stamp = f
		_pipe.begin_frame(f, true)
		var n: int = p_base
		if p_arr.size() > 0:
			n = p_arr[i]
		else:
			if i % 37 == 11:
				n += p_b1
			if i % 101 == 50:
				n += p_b2
		for j in n:
			var t: Enemy = _targets[j % _targets.size()]
			var atk: float = 10.0 + float(_seq % 5)
			if j % 2 == 0:
				_pipe.resolve(_mk_ctx(src, t, f, atk, p_crit), DamagePipeline.SOURCE_PROJECTILE)
				_enq_src.set(DamagePipeline.SOURCE_PROJECTILE,
					_enq_src[DamagePipeline.SOURCE_PROJECTILE] + 1)
				_enq_seq[_key(src, t.uid, f)] = _seq * 8 + DamagePipeline.SOURCE_PROJECTILE
			else:
				_pipe.enqueue_burst(src, t, t.uid, f, atk, 0, t.position)
				_enq_src.set(DamagePipeline.SOURCE_BURST, _enq_src[DamagePipeline.SOURCE_BURST] + 1)
				_enq_seq[_key(src, t.uid, f)] = _seq * 8 + DamagePipeline.SOURCE_BURST
			src += 1
			_seq += 1
		_ev_n = 0
		_ev_stale = 0
		_ev_w = 0
		_fifo_on = true
		_pipe.flush_queue()
		_flush_total += 1
		_drive_flush += 1
		_r_landed.append(_pipe.last_flush_landed())
		_r_depth_flush.append(_pipe.queue_depth())
		var flush_peak: int = int(_pipe._delay_peak_flush)
		_pipe.dispatch_resolved_frame()
		if _ev_w != flush_peak:
			_peak_bad += 1
		_r_events.append(_ev_n)
		_r_stale.append(_ev_stale)
		_pipe.end_frame()
		_r_depth.append(_pipe.queue_depth())
		_r_head.append(_pipe.queue_head_age())
		_r_drop.append(_stat("settle_overload_drop") - drop0)
		_fifo_on = false
	while not _pipe._resolved_queue.is_empty():
		_pipe.dispatch_resolved_frame()
	return _rec_pack(enq0)


func _ring_keys() -> PackedInt64Array:
	# 环里现存条目的幂等键（队头起）
	var out: PackedInt64Array = PackedInt64Array()
	var n: int = int(_pipe._q_ring.size())
	for i in int(_pipe._q_size):
		out.append(int(_pipe._q_ring[(int(_pipe._q_head) + i) % n].idem_key))
	return out




# ── T1 条目年龄上界（T1a）与持续超量到达的有界性（T1b） ─────────────────────
func _t1_age_bound() -> void:
	print("── T1 条目年龄上界（T1a 到达 ≤ 落地能力）、持续超量有界（T1b）、落地能力边缘（T1c） ──")
	for cfg in T1A:
		var sim30: int = cfg[0]
		var w: int = cfg[4]
		var name: String = cfg[13]
		var tix: int = 0 if sim30 == -1 else (1 if sim30 == -3 else 2)
		var dp0: int = _counter(&"damage.delay_peak_run")
		var rec := _drive(sim30, STEPS, int(cfg[1]), int(cfg[2]), int(cfg[3]), 0.0)
		var mw: int = _max_i(rec["waits"])
		var mh: int = _max_i(rec["head"])
		var landed: int = int(rec["keys"].size())
		_check("T1a-%s 年龄上界：每条落地「落地步 − 入队步」最大 %d ≤ 过期窗+1 = %d；每步末 queue_head_age 最大 %d ≤ %d（落地 %d 条）"
				% [name, mw, w + 1, mh, w + 1, landed],
			mw <= w + 1 and mh <= w + 1 and landed == int(cfg[6]),
			"最大等待 %d / 队头年龄 %d / 落地 %d（推算 %d）" % [mw, mh, landed, int(cfg[6])])
		var peak: int = _counter(&"damage.delay_peak_run") - dp0
		_check("T1a-%s damage.delay_peak_run 增量 == 观测到的最大等待步数（%d）" % [name, mw], peak == mw,
			"计数器增量 %d / 观测 %d" % [peak, mw])
		var ok: bool = (DamagePipeline.landing_cap_now() == TIERS[tix][0]
				and DamagePipeline.stale_force_cap_now() == TIERS[tix][1]
				and DamagePipeline.settle_stale_frame_now() == w and int(rec["enq"]) == int(cfg[5])
				and _sum_i(rec["landed"]) == int(cfg[6]) and _sum_i(rec["stale"]) == int(cfg[7])
				and _max_i(rec["depth"]) == int(cfg[8]) and _pipe.queue_depth() == int(cfg[9])
				and _stat("settle_overload_drop") == 0 and _stat("settle_flush_dead") == 0
				and _stat("settle_flush_reuse") == 0 and _hash(rec["landed"]) == int(cfg[10])
				and _hash(rec["stale"]) == int(cfg[11]) and _hash(rec["depth"]) == int(cfg[12])
				and int(rec["fifo_bad"]) == 0 and int(rec["fifo_gap"]) == 0
				and int(rec["stamp_bad"]) == 0 and rec["events"] == rec["landed"])
		_check("T1a-%s 调度与推算一致：落地帽 %d / 过期强制落地帽 %d；入队 %d / 落地 %d / 过期落地 %d / 步末最大队深 %d / 末步队深 %d / settle_overload_drop 0；落地条数 / 每步过期落地 / 步末队深三个序列哈希 %d / %d / %d；先进先出违例 0、事件当步派完"
				% [name, DamagePipeline.landing_cap_now(), DamagePipeline.stale_force_cap_now(),
				int(rec["enq"]), _sum_i(rec["landed"]), _sum_i(rec["stale"]), _max_i(rec["depth"]),
				_pipe.queue_depth(), _hash(rec["landed"]), _hash(rec["stale"]), _hash(rec["depth"])],
			ok, "落地帽 %d / 过期强制落地帽 %d / 过期窗 %d | 入队 %d 落地 %d 过期落地 %d 步末最大队深 %d 末步队深 %d 过载丢弃 %d | 哈希 %d/%d/%d（推算 %d/%d/%d）| 先进先出违例 %d 落地步不符 %d"
				% [DamagePipeline.landing_cap_now(), DamagePipeline.stale_force_cap_now(),
				DamagePipeline.settle_stale_frame_now(), int(rec["enq"]), _sum_i(rec["landed"]),
				_sum_i(rec["stale"]), _max_i(rec["depth"]), _pipe.queue_depth(),
				_stat("settle_overload_drop"), _hash(rec["landed"]), _hash(rec["stale"]),
				_hash(rec["depth"]), int(cfg[10]), int(cfg[11]), int(cfg[12]),
				int(rec["fifo_bad"]), int(rec["stamp_bad"])])
		_teardown()
	for cfg in T1B:
		var sim30: int = cfg[0]
		var name: String = cfg[10]
		var dp0: int = _counter(&"damage.delay_peak_run")
		var rec := _drive(sim30, STEPS, int(cfg[1]), 0, 0, 0.0)
		var mw: int = _max_i(rec["waits"])
		var land_n: int = int(rec["keys"].size())
		var od: int = _stat("settle_overload_drop")
		var others: int = _stat("settle_flush_dead") + _stat("settle_flush_reuse") + _stat("settle_reset_drop")
		var max_d: int = maxi(_max_i(rec["depth_flush"]), _max_i(rec["depth"]))
		var peak: int = _counter(&"damage.delay_peak_run") - dp0
		var bounded: bool = max_d <= 4096
		var conserved: bool = (int(rec["enq"]) == int(cfg[3]) and land_n == int(cfg[4])
				and _sum_i(rec["landed"]) == land_n and _pipe.queue_depth() == 4096 and od == int(cfg[6])
				and others == 0 and int(rec["enq"]) == land_n + _pipe.queue_depth() + od + others
				and _last_i(rec["drop"]) == od)
		var model_ok: bool = (_sum_i(rec["stale"]) == int(cfg[5])
				and _first_pos(rec["drop"]) == int(cfg[7]) and _hash(rec["landed"]) == int(cfg[9])
				and mw == int(cfg[8]) and int(rec["fifo_bad"]) == 0 and int(rec["stamp_bad"]) == 0
				and rec["events"] == rec["landed"])
		if sim30 == -1:
			_check("T1b-60Hz 有界：每步维护后 queue_depth ≤ 4096（冲刷后维护的最大值 %d，步末最大 %d）"
					% [_max_i(rec["depth_flush"]), _max_i(rec["depth"])], bounded,
				"冲刷后 %d / 步末 %d" % [_max_i(rec["depth_flush"]), _max_i(rec["depth"])])
			_check("T1b-60Hz 守恒：入队 180000 == 落地 113448 + 末步队深 4096 + 丢弃 62456；丢弃全部计入 settle_overload_drop（settle_flush_dead %d / settle_flush_reuse %d / settle_reset_drop %d）"
				% [_stat("settle_flush_dead"), _stat("settle_flush_reuse"), _stat("settle_reset_drop")],
				conserved, "入队 %d 落地 %d 队深 %d 过载丢弃 %d 其他丢弃 %d"
				% [int(rec["enq"]), land_n, _pipe.queue_depth(), od, others])
			_check("T1b-60Hz 观测到的最大等待步数 %d，damage.delay_peak_run 增量 == 它" % mw, peak == mw,
				"计数器增量 %d" % peak)
			_check("T1b-60Hz 调度与推算一致：过期落地 111624、首个过载丢弃步 21、最大等待 14、落地条数序列哈希 539247、先进先出违例 0、事件当步派完",
				model_ok, "过期落地 %d 首个过载丢弃步 %d 最大等待 %d 哈希 %d 先进先出违例 %d 落地步不符 %d"
				% [_sum_i(rec["stale"]), _first_pos(rec["drop"]), mw, _hash(rec["landed"]),
				int(rec["fifo_bad"]), int(rec["stamp_bad"])])
		else:
			_check("T1b-90Hz 每步 150 条超过 90Hz 落地能力（落地帽 64 + 过期强制落地帽 64 = 128）：每步维护后 queue_depth ≤ 4096（最大 %d）；入队 90000 == 落地 74740 + 末步队深 4096 + 过载丢弃 11164（其余丢弃 %d）；最大等待 %d == damage.delay_peak_run 增量；过期落地 72566、首个过载丢弃步 92、落地条数序列哈希 905232；先进先出违例 0"
				% [max_d, others, mw],
				bounded and conserved and model_ok and peak == mw,
				"队深最大 %d / 入队 %d 落地 %d 队深 %d 过载丢弃 %d 其他丢弃 %d / 延峰 %d vs %d / 过期落地 %d 首个过载丢弃步 %d 哈希 %d 先进先出违例 %d"
				% [max_d, int(rec["enq"]), land_n, _pipe.queue_depth(), od, others, mw, peak,
				_sum_i(rec["stale"]), _first_pos(rec["drop"]), _hash(rec["landed"]), int(rec["fifo_bad"])])
		_teardown()
	# T1c 落地能力边缘：稳态 150/step 里只有一步到 192 / 193（落地帽 96 + 过期强制落地帽 96 = 192）
	var arr192: PackedInt32Array = PackedInt32Array()
	var arr193: PackedInt32Array = PackedInt32Array()
	var arr_rec: PackedInt32Array = PackedInt32Array()
	for i in STEPS:
		var a192: int = 192 if i == 200 else 150
		var a193: int = 193 if i == 200 else 150
		var arec: int = (193 if i == 200 else 150) if i <= 300 else 60
		arr192.append(a192)
		arr193.append(a193)
		arr_rec.append(arec)
	var rc := _drive(-1, STEPS, 0, 0, 0, 0.0, -1, arr192)
	var mwc: int = _max_i(rc["waits"])
	var odc: int = _stat("settle_overload_drop")
	var ctl_ok: bool = (mwc <= 13 and odc == 0 and _pipe.queue_depth() == 1854
			and int(rc["enq"]) == 90042 and _sum_i(rc["landed"]) == 88188
			and _sum_i(rc["stale"]) == 30588 and _hash(rc["landed"]) == 680651
			and int(rc["fifo_bad"]) == 0 and int(rc["fifo_gap"]) == 0)
	_check("T1c-1 对照：稳态 150/step 里只有一步 192 条（恰等于落地帽 + 过期强制落地帽），仍在落地能力以内——最大等待 %d ≤ 13、settle_overload_drop 0、末步队深回到 1854；入队 90042 / 落地 88188 / 过期落地 30588 / 落地条数序列哈希 %d 与推算一致"
			% [mwc, _hash(rc["landed"])],
		ctl_ok, "最大等待 %d 过载丢弃 %d 末步队深 %d | 入队 %d 落地 %d 过期落地 %d 哈希 %d | 次序倒退 %d 跳号 %d"
		% [mwc, odc, _pipe.queue_depth(), int(rc["enq"]), _sum_i(rc["landed"]), _sum_i(rc["stale"]),
		_hash(rc["landed"]), int(rc["fifo_bad"]), int(rc["fifo_gap"])])
	_teardown()
	var rd := _drive(-1, STEPS, 0, 0, 0, 0.0, -1, arr193)
	var mwd: int = _max_i(rd["waits"])
	var odd: int = _stat("settle_overload_drop")
	var tail_d: int = _pipe.queue_depth()
	_check("T1c-2 同一场景只把那一步换成 193 条（= 落地帽 + 过期强制落地帽 + 1），其后 399 步仍是 150/step（在落地能力以内）：应回到有界状态——每条落地等待 ≤ 13、settle_overload_drop 0",
		mwd <= 13 and odd == 0,
		"实际 最大等待 %d、过载丢弃 %d、末步队深 %d（入队 %d / 落地 %d / 过期落地 %d / 首个过载丢弃步 %d）"
		% [mwd, odd, tail_d, int(rd["enq"]), int(rd["keys"].size()), _sum_i(rd["stale"]),
		_first_pos(rd["drop"])])
	_teardown()
	var rr := _drive(-1, STEPS, 0, 0, 0, 0.0, -1, arr_rec)
	var odr: int = _stat("settle_overload_drop")
	var rd_rec: PackedInt32Array = rr["drop"]
	var rw_rec: PackedInt32Array = rr["waits"]
	var tail_max: int = 0
	for i in range(rw_rec.size() - 6000, rw_rec.size()):
		if rw_rec[i] > tail_max:
			tail_max = rw_rec[i]
	_check("T1c-3 同上 193 一步之后，从第 301 步起持续到达降到 60/step（低于过期强制落地帽 96）：299 步内积压清空（末步 queue_depth %d）、这 299 步零过载丢弃（前 301 步丢弃 %d 条；全程最大等待 %d，最后 100 步落地的条目最大等待 %d）"
			% [_pipe.queue_depth(), odr, _max_i(rr["waits"]), tail_max],
		_pipe.queue_depth() == 0 and rw_rec.size() >= 6000 and rd_rec[599] == rd_rec[300],
		"末步队深 %d 过载丢弃合计 %d（第 300 步末累计 %d）全程最大等待 %d 末段最大等待 %d"
		% [_pipe.queue_depth(), odr, rd_rec[300], _max_i(rr["waits"]), tail_max])
	_teardown()


# ── T2 票据与 ctx 条目混环：burst_land_override 两臂对拍 ─────────────────────
func _t2_burst_arms() -> void:
	print("── T2 票据与 ctx 条目混环：burst_land_override −1 / 0 两臂对拍 ──")
	var a := _drive(-1, STEPS, 150, 24, 8, 0.0, -1)
	var fast: int = _stat("settle_burst_fast")
	var a_enq: int = int(a["enq"])
	var a_land: int = int(a["keys"].size())
	_teardown()
	var b := _drive(-1, STEPS, 150, 24, 8, 0.0, 0)
	var generic: int = _stat("settle_burst_fast")
	var b_enq: int = int(b["enq"])
	var b_land: int = int(b["keys"].size())
	_check("T2-1 两臂都真的执行到：专用落地路径臂（burst_land_override = −1）入队 %d / 落地 %d / settle_burst_fast %d；通用路径臂（0）入队 %d / 落地 %d / settle_burst_fast %d"
			% [a_enq, a_land, fast, b_enq, b_land, generic],
		a_enq == 90432 and a_land == 88578 and fast > 0 and b_enq == a_enq and b_land == a_land and generic == 0, "")
	var diff := _rec_diff(a, b)
	_check("T2-2 两臂每步落地条数序列 / 落地顺序（幂等键序列）/ 每条伤害逐位相同 / 每条等待步数相同（%d 条），跳号数也相同（%d / %d）"
			% [a["keys"].size(), int(a["fifo_gap"]), int(b["fifo_gap"])],
		diff == "" and int(a["fifo_gap"]) == int(b["fifo_gap"]), _rec_detail(a, b))
	_check("T2-3 年龄上界两臂都成立：最大等待 %d / %d ≤ 13，步末 queue_head_age 最大 %d / %d ≤ 13；落地次序倒退 %d / %d、跳号 %d / %d（都应为 0）"
			% [_max_i(a["waits"]), _max_i(b["waits"]), _max_i(a["head"]), _max_i(b["head"]),
			int(a["fifo_bad"]), int(b["fifo_bad"]), int(a["fifo_gap"]), int(b["fifo_gap"])],
		_max_i(a["waits"]) <= 13 and _max_i(b["waits"]) <= 13 and _max_i(a["head"]) <= 13
		and _max_i(b["head"]) <= 13 and int(a["fifo_bad"]) == 0 and int(b["fifo_bad"]) == 0
		and int(a["fifo_gap"]) == 0 and int(b["fifo_gap"]) == 0, "")
	_t2_rec = a
	_teardown()




# ── T3 开态派发帽与冲刷先进先出 ────────────────────────────────────────────
func _t3_dispatch_fifo() -> void:
	print("── T3 开态派发帽 = 落地帽 + 过期强制落地帽 + 表值；冲刷先进先出 ──")
	for cfg in [[-1, 240, "60Hz"], [-3, 480, "30Hz"], [-4, 160, "90Hz"]]:
		_tier(int(cfg[0]))
		var total: int = (DamagePipeline.landing_cap_now() + DamagePipeline.stale_force_cap_now()
				+ DamagePipeline.dispatch_frame_cap_now())
		_check("T3-1 %s 开态派发帽 = landing_cap_now() + stale_force_cap_now() + 派发帽表值 = %d（%d + %d + %d）"
				% [cfg[2], int(cfg[1]), DamagePipeline.landing_cap_now(),
				DamagePipeline.stale_force_cap_now(), DamagePipeline.dispatch_frame_cap_now()],
			total == int(cfg[1]) and DamagePipeline.queue_on(),
			"合计 %d queue_on=%s" % [total, str(DamagePipeline.queue_on())])
	var f0: int = int(_saved.frame) + 2000
	# 冲刷次序：128 过期 + 128 未过期
	_new_pipe(16)
	_tier(-1)
	_rec_reset()
	_enq_seq.clear()
	_seq = 0
	_fifo_on = true
	GameConfig.frame_stamp = f0
	_pipe.begin_frame(f0, true)
	for i in 128:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[i % 16], f0, 1.0, 310000 + i)
	_pipe.end_frame()
	var f1: int = f0 + 13
	GameConfig.frame_stamp = f1
	_pipe.begin_frame(f1, true)
	for i in 128:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[(i + 7) % 16], f1, 1.0, 311000 + i)
	var s0: int = _stat("settle_stale_flush")
	var r0: int = _stat("settle_flush") - s0          # 非过期的跨步落地累计
	_ev_n = 0
	_pipe.flush_queue()
	_flush_total += 1
	var l1: int = _pipe.last_flush_landed()
	var st1: int = _stat("settle_stale_flush") - s0
	var fr1: int = _stat("settle_flush") - _stat("settle_stale_flush") - r0
	_pipe.dispatch_resolved_frame()
	var e1: int = _ev_n
	_pipe.end_frame()
	_ev_n = 0
	GameConfig.frame_stamp = f1 + 1
	_pipe.begin_frame(f1 + 1, true)
	_pipe.flush_queue()
	_flush_total += 1
	var l2: int = _pipe.last_flush_landed()
	var st2: int = _stat("settle_stale_flush") - s0 - st1
	var fr2: int = _stat("settle_flush") - _stat("settle_stale_flush") - r0 - fr1
	_pipe.dispatch_resolved_frame()
	var e2: int = _ev_n
	_pipe.end_frame()
	_ev_n = 0
	GameConfig.frame_stamp = f1 + 2
	_pipe.begin_frame(f1 + 2, true)
	_pipe.flush_queue()
	_flush_total += 1
	var l3: int = _pipe.last_flush_landed()
	_pipe.dispatch_resolved_frame()
	var e3: int = _ev_n
	_pipe.end_frame()
	var d3: int = _pipe.queue_depth()
	_fifo_on = false
	_check("T3-2 冲刷次序：128 过期 + 128 未过期 → 第一步落 192 条 = 落地帽 + 过期强制落地帽（过期 128：强制额 96 + 普通落地额 32；未过期 64 是当步入队当步落地，不计 settle_flush），第二步 64 条全是未过期，第三步 0，队清空",
			l1 == 192 and st1 == 128 and fr1 == 0 and l2 == 64 and st2 == 0 and fr2 == 64
			and l3 == 0 and d3 == 0,
			"第一步 落地 %d（过期 %d / 未过期 %d）| 第二步 落地 %d（过期 %d / 未过期 %d）| 第三步 %d | 队深 %d"
			% [l1, st1, fr1, l2, st2, fr2, l3, d3])
	_check("T3-3 两步派发出的事件条数 192 / 64 与落地一致，事件顺序 = 入队顺序（先进先出，共 256 条）",
			e1 == 192 and e2 == 64 and e3 == 0 and _fifo_bad == 0 and _r_keys.size() == 256,
			"事件 %d / %d / %d，先进先出违例 %d，事件总数 %d" % [e1, e2, e3, _fifo_bad, _r_keys.size()])
	_teardown()
	# 派发帽：一步内落地 146 + 白名单直结 100 = 246 > 240
	_new_pipe(16)
	_tier(-1)
	_rec_reset()
	var fa: int = f0 + 100
	GameConfig.frame_stamp = fa
	_pipe.begin_frame(fa, true)
	for i in 50:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[i % 16], fa, 1.0, 320000 + i)
	_pipe.end_frame()
	var g1: int = fa + 13
	GameConfig.frame_stamp = g1
	_pipe.begin_frame(g1, true)
	for i in 200:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[(i + 2) % 16], g1, 1.0, 321000 + i)
	var st0: int = _stat("settle_stale_flush")
	var fr0: int = _stat("settle_land_fresh")
	_pipe.flush_queue()
	_flush_total += 1
	var lf: int = _pipe.last_flush_landed()
	var stf: int = _stat("settle_stale_flush") - st0
	var frf: int = _stat("settle_land_fresh") - fr0
	for i in 100:
		_pipe.resolve_direct(_mk_ctx(322000 + i, _targets[i % 16], g1, 1.0, 0.0),
			DamagePipeline.SOURCE_PROJECTILE)
	var q_all: int = _pipe._resolved_queue.size()
	var def0: int = _counter(&"dispatch_deferred")
	_ev_n = 0
	_pipe.dispatch_resolved_frame()
	var e_first: int = _ev_n
	var left: int = _pipe._resolved_queue.size()
	var def1: int = _counter(&"dispatch_deferred") - def0
	var first_ok: bool = e_first == 240
	for i in 240:
		var expect: int = 0
		if i < 50:
			expect = _key(320000 + i, _targets[i % 16].uid, fa)
		elif i < 146:
			var j: int = i - 50
			expect = _key(321000 + j, _targets[(j + 2) % 16].uid, g1)
		else:
			var d: int = i - 146
			expect = _key(322000 + d, _targets[d % 16].uid, g1)
		if i < _r_keys.size() and _r_keys[i] != expect:
			first_ok = false
	_check("T3-4 派发帽：一步内落地 146（50 过期 + 96 未过期）+ 白名单直结 100 = 246 → 只派出 240、dispatch_deferred +6、派发队剩 6；240 条次序 = 50 过期、96 未过期、94 直结",
			lf == 146 and stf == 50 and frf == 96 and q_all == 246 and first_ok and left == 6 and def1 == 6,
			"落地 %d（过期 %d / 未过期 %d）派发队 %d 派出 %d 剩 %d dispatch_deferred +%d 次序 %s"
			% [lf, stf, frf, q_all, e_first, left, def1, str(first_ok)])
	_ev_n = 0
	_r_keys = PackedInt64Array()
	GameConfig.frame_stamp = g1 + 1
	_pipe.begin_frame(g1 + 1, true)
	_pipe.dispatch_resolved_frame()
	var second_ok: bool = _ev_n == 6
	for i in 6:
		if i < _r_keys.size() and _r_keys[i] != _key(322000 + 94 + i, _targets[(94 + i) % 16].uid, g1):
			second_ok = false
	_pipe.flush_queue()
	_flush_total += 1
	var l_rest: int = _pipe.last_flush_landed()
	_ev_n = 0
	_r_keys = PackedInt64Array()
	_pipe.dispatch_resolved_frame()
	var third_ok: bool = _ev_n == 96
	for i in 96:
		var j2: int = 96 + i
		if i < _r_keys.size() and _r_keys[i] != _key(321000 + j2, _targets[(j2 + 2) % 16].uid, g1):
			third_ok = false
	_pipe.end_frame()
	_check("T3-5 下一步先补派 6 条（直结第 94..99 条、次序不变），随后当步落地的 96 条（未过期第 96..195 条）按序派出",
			second_ok and l_rest == 96 and third_ok,
			"补派次序 %s 当步落地 %d 其后派发次序 %s" % [str(second_ok), l_rest, str(third_ok)])
	_teardown()
	# 关态派发帽
	for cfg in [[-1, 48, "60Hz"], [-3, 96, "30Hz"], [-4, 32, "90Hz"]]:
		_new_pipe(16)
		_tier(int(cfg[0]))
		DamagePipeline.queue_override = 0
		var fx: int = f0 + 400
		var cap: int = int(cfg[1])
		GameConfig.frame_stamp = fx
		_pipe.begin_frame(fx, true)
		for i in 120:
			_pipe.resolve(_mk_ctx(340000 + i, _targets[i % 16], fx, 1.0, 0.0))
		var qn: int = _pipe._resolved_queue.size()
		var defc0: int = _counter(&"dispatch_deferred")
		_ev_n = 0
		_pipe.dispatch_resolved_frame()
		var n1: int = _ev_n
		var defc1: int = _counter(&"dispatch_deferred") - defc0
		_pipe.end_frame()
		_ev_n = 0
		GameConfig.frame_stamp = fx + 1
		_pipe.begin_frame(fx + 1, true)
		_pipe.dispatch_resolved_frame()
		var n2: int = _ev_n
		_check("T3-6 %s 关态（queue_override = 0）派发帽仍等于表值 %d：120 条当步直接结算入派发队 → 派出 %d、dispatch_deferred +%d，下一步补派 %d"
				% [cfg[2], cap, n1, defc1, n2],
			not DamagePipeline.queue_on() and qn == 120 and n1 == cap and defc1 == 120 - cap
			and n2 == mini(cap, 120 - cap),
			"queue_on=%s 入队 %d 派出 %d/%d 顺延 +%d" % [str(DamagePipeline.queue_on()), qn, n1, n2, defc1])
		_teardown()


# ── T4 入队守恒 ───────────────────────────────────────────────────────────
func _t4_enq_ctx(p_source: int, p_target: Enemy, p_frame: int, p_atk: float, p_src: int) -> int:
	var r: DamageResult = _pipe.resolve(_mk_ctx(p_src, p_target, p_frame, p_atk, 0.0), p_source)
	if r == null or not r.deferred_merge:
		return 0
	_t4_key_src[_key(p_src, p_target.uid, p_frame)] = p_source
	_t4_enq_src.set(p_source, _t4_enq_src[p_source] + 1)
	return 1


func _t4_ticket(p_target: Enemy, p_uid: int, p_frame: int, p_atk: float, p_src: int) -> int:
	var r: DamageResult = _pipe.enqueue_burst(p_src, p_target, p_uid, p_frame, p_atk, 0, p_target.position)
	if r == null:
		return 0
	_t4_key_src[_key(p_src, p_uid, p_frame)] = DamagePipeline.SOURCE_BURST
	_t4_enq_src.set(DamagePipeline.SOURCE_BURST, _t4_enq_src[DamagePipeline.SOURCE_BURST] + 1)
	return 1


func _t4_rxn(p_target: Enemy, p_frame: int, p_atk: float, p_src: int) -> int:
	var ctx := _mk_ctx(p_src, p_target, p_frame, p_atk, 0.0)
	ctx.element = 999                  # 非法反应 ID：Meta 的图鉴订阅直接跳过，不动测试档
	var r: DamageResult = _pipe.resolve_reaction(p_atk, 0.5, ctx)
	if r == null or not r.deferred_merge:
		return 0
	_t4_key_src[_key(p_src, p_target.uid, p_frame)] = DamagePipeline.SOURCE_REACTION
	_t4_enq_src.set(DamagePipeline.SOURCE_REACTION, _t4_enq_src[DamagePipeline.SOURCE_REACTION] + 1)
	return 1


func _t4_direct(p_target: Enemy, p_frame: int, p_atk: float, p_src: int) -> int:
	var key: int = _key(p_src, p_target.uid, p_frame)
	var r: DamageResult = _pipe.resolve_direct(_mk_ctx(p_src, p_target, p_frame, p_atk, 0.0),
		DamagePipeline.SOURCE_PROJECTILE)
	if r == null:
		return 0
	_t4_direct_src[key] = DamagePipeline.SOURCE_PROJECTILE
	return 1


func _t4_conservation() -> void:
	print("── T4 入队守恒（600 步混合来源 + 四类丢弃 + 跨局清空） ──")
	_new_pipe(16)
	_tier(-1)
	PerfGovernor.boost_override = 1              # 反应条目只在保帧模式下入队
	_rec_reset()
	_t4_key_src.clear()
	_t4_direct_src.clear()
	_t4_land = PackedInt32Array([0, 0, 0, 0, 0, 0])
	_t4_dirland = PackedInt32Array([0, 0, 0, 0, 0, 0])
	_t4_enq_src = PackedInt32Array([0, 0, 0, 0, 0, 0])
	for i in 32:
		var t := StubTarget.new()
		t.uid = 5200 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		t.position = Vector2(300.0 + 20.0 * float(i), 900.0)
		tree.root.add_child(t)
		_scraps.append(t)
	var e0: PackedInt32Array = _pipe._src_enq_total.duplicate()
	var l0: PackedInt32Array = _pipe._src_land_total.duplicate()
	var f0: int = int(_saved.frame) + 3000
	var src: int = UID_BASE
	var n_enq: int = 0
	var n_dir: int = 0
	var n_dupe: int = 0
	for i in STEPS:
		var f: int = f0 + i
		GameConfig.frame_stamp = f
		if i == 200:
			# 200..449 步压低两个落地帽造积压：每步入 8 落 2，队深线性涨过 200
			DamagePipeline.landing_cap_override = 3
			DamagePipeline.stale_force_cap = 2
		if i == 400:
			DamagePipeline.pending_hard_cap_override = 200   # 400..449 步压低硬上限造过载丢弃
		if i == 450:
			DamagePipeline.landing_cap_override = -1
			DamagePipeline.stale_force_cap = -1
			DamagePipeline.pending_hard_cap_override = -1
		_pipe.begin_frame(f, true)
		var atk: float = 5.0 + float(i % 7)
		n_enq += _t4_enq_ctx(DamagePipeline.SOURCE_ARC_SLASH, _targets[i % 13], f, atk, src)
		src += 1
		n_enq += _t4_enq_ctx(DamagePipeline.SOURCE_PROJECTILE, _targets[(i + 1) % 13], f, atk, src)
		src += 1
		n_enq += _t4_enq_ctx(DamagePipeline.SOURCE_FIELD, _targets[(i + 2) % 13], f, atk, src)
		src += 1
		var dup_src: int = src
		n_enq += _t4_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[(i + 3) % 13], f, atk, dup_src)
		src += 1
		# 同键重复提交：入口幂等闸折返占位，不入队
		var r_dupe: DamageResult = _pipe.resolve(_mk_ctx(dup_src, _targets[(i + 3) % 13], f, atk, 0.0))
		n_dupe += 1 if r_dupe.deferred_merge else 0
		n_enq += _t4_ticket(_targets[(i + 4) % 13], (_targets[(i + 4) % 13] as Enemy).uid, f, atk, src)
		src += 1
		n_enq += _t4_rxn(_targets[(i + 5) % 13], f, atk, src)
		src += 1
		# 落地时目标已亡 → settle_flush_dead
		var td: Enemy = _scraps[i % 16]
		n_enq += _t4_enq_ctx(DamagePipeline.SOURCE_OTHER, td, f, atk, src)
		src += 1
		td.dead = true
		# 落地时 uid 已变 → settle_flush_reuse
		var tu: Enemy = _scraps[16 + i % 16]
		n_enq += _t4_ticket(tu, tu.uid, f, atk, src)
		src += 1
		tu.uid = 990000 + i
		n_dir += _t4_direct(_targets[(i + 7) % 13], f, atk, src)
		src += 1
		_pipe.flush_queue()
		_flush_total += 1
		_pipe.dispatch_resolved_frame()
		_pipe.end_frame()
		# 下一步复用这批一次性目标前复位
		td.dead = false
		tu.uid = 5216 + i % 16
	var f9: int = f0 + STEPS
	GameConfig.frame_stamp = f9
	_pipe.begin_frame(f9, true)
	for j in 5:
		n_enq += _t4_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[j], f9, 1.0, src)
		src += 1
	_pipe.reset_run_queue()
	var d_enq: int = _src_sum(_pipe._src_enq_total) - _src_sum(e0)
	var d_land: int = _src_sum(_pipe._src_land_total) - _src_sum(l0)
	var d_dir: int = _stat("direct_settles")
	var depth: int = _pipe.queue_depth()
	var k_dead: int = _stat("settle_flush_dead")
	var k_reuse: int = _stat("settle_flush_reuse")
	var k_over: int = _stat("settle_overload_drop")
	var k_reset: int = _stat("settle_reset_drop")
	var drops: int = k_dead + k_reuse + k_over + k_reset
	var all_kinds: bool = k_dead > 0 and k_reuse > 0 and k_over > 0 and k_reset > 0
	print("  INFO | T4：Δ入队 %d（账本 %d）Δ落地 %d 白名单直结 %d 队深 %d 丢弃 %d（亡 %d / uid 复用 %d / 过载 %d / 跨局 %d）左边 − 右边 = %d；同键重复提交未入队 %d"
			% [d_enq, n_enq, d_land, d_dir, depth, drops, k_dead, k_reuse, k_over, k_reset,
			d_enq - (d_land - d_dir + depth + drops), n_dupe])
	_check("T4-1 入队守恒（600 步 + 跨局清空）：ΔΣ_src_enq_total == ΔΣ_src_land_total − 白名单直结 + 当前 queue_depth + 丢弃（settle_flush_dead + settle_flush_reuse + settle_overload_drop + settle_reset_drop）；四类丢弃都出现过",
			d_enq == d_land - d_dir + depth + drops and d_enq == n_enq and d_dir == n_dir and all_kinds,
			"Δ入队 %d（账本 %d）| Δ落地 %d 直结 %d（账本 %d）队深 %d 丢弃 %d（亡 %d / uid 复用 %d / 过载 %d / 跨局 %d）| 左边 − 右边 = %d"
			% [d_enq, n_enq, d_land, d_dir, n_dir, depth, drops, k_dead, k_reuse, k_over, k_reset,
			d_enq - (d_land - d_dir + depth + drops)])
	var lit: int = d_enq - (d_land + depth + drops)
	_check("T4-2 任务书字面式（来源落地累计不减白名单直结）的差值 == −白名单直结条数",
			lit == -d_dir, "差值 %d 直结 %d" % [lit, d_dir])
	var src_ok: bool = true
	var per_src: Array = []
	for s in 6:
		var e_s: int = int(_pipe._src_enq_total[s]) - int(e0[s])
		var l_s: int = int(_pipe._src_land_total[s]) - int(l0[s])
		if e_s != int(_t4_enq_src[s]) or l_s != int(_t4_land[s]) + int(_t4_dirland[s]):
			src_ok = false
		per_src.append("%d:%d/%d=%d+%d" % [s, e_s, l_s, int(_t4_land[s]), int(_t4_dirland[s])])
	_check("T4-3 分来源读口：_src_enq_total 增量 == 账本入队数、_src_land_total 增量 == 订阅到的落地事件数 + 直结数（六个来源逐个，格式 来源:入队/落地=落地事件+直结；同键重复提交 %d 次未入队）"
			% n_dupe, src_ok, ",".join(PackedStringArray(per_src)))
	PerfGovernor.boost_override = int(_saved.boost)
	var l_before: int = int(_pipe._src_land_total[DamagePipeline.SOURCE_PROJECTILE])
	var ds_before: int = _stat("direct_settles")
	var dd_before: int = _stat("dropped_dead")
	GameConfig.frame_stamp = f9 + 1
	_pipe.begin_frame(f9 + 1, true)
	_targets[0].dead = true
	var r_drop: DamageResult = _pipe.resolve_direct(
		_mk_ctx(999000, _targets[0], f9 + 1, 1.0, 0.0), DamagePipeline.SOURCE_PROJECTILE)
	_targets[0].dead = false
	_check("T4-4 读口：白名单直结在入口被丢弃（亡目标 → dropped_dead +1、返回 null）时不计 direct_settles、不计 _src_land_total",
			r_drop == null and _stat("dropped_dead") == dd_before + 1 and _stat("direct_settles") == ds_before
			and int(_pipe._src_land_total[DamagePipeline.SOURCE_PROJECTILE]) == l_before,
			"dropped_dead +%d direct_settles +%d _src_land_total[弹] +%d"
			% [_stat("dropped_dead") - dd_before, _stat("direct_settles") - ds_before,
			int(_pipe._src_land_total[DamagePipeline.SOURCE_PROJECTILE]) - l_before])
	_teardown()




# ── T5 池与自由表有界 ─────────────────────────────────────────────────────
func _pool_violations() -> int:
	# 位掩码：1 ctx 池超 256；2 伤害包池超 256；4 条目自由表大于环长；8 环内条目数大于环长
	var m: int = 0
	if _pipe._ctx_pool.size() > 256:
		m |= 1
	if _pipe._bag_pool.size() > 256:
		m |= 2
	if _pipe._q_free.size() > _pipe._q_ring.size():
		m |= 4
	if _pipe._q_size > _pipe._q_ring.size():
		m |= 8
	return m


func _t5_pools() -> void:
	print("── T5 池与自由表有界 ──")
	_new_pipe(16)
	_tier(-1)
	var f0: int = int(_saved.frame) + 4000
	var bad: int = 0
	var max_ctx: int = 0
	var max_bag: int = 0
	var max_free: int = 0
	var max_ring: int = 0
	var max_depth: int = 0
	for i in 60:
		var f: int = f0 + i
		var lc: int = 10 if i >= 20 and i < 40 else -1
		GameConfig.frame_stamp = f
		DamagePipeline.landing_cap_override = lc
		_pipe.begin_frame(f, true)
		for j in 100:
			var t: Enemy = _targets[j % 16]
			if j % 2 == 0:
				_pipe.resolve(_mk_ctx(UID_BASE + i * 100 + j, t, f, 1.0, 0.0),
					DamagePipeline.SOURCE_PROJECTILE)
			else:
				_pipe.enqueue_burst(UID_BASE + i * 100 + j, t, t.uid, f, 1.0, 0, t.position)
		_pipe.flush_queue()
		_flush_total += 1
		bad |= _pool_violations()
		max_depth = maxi(max_depth, _pipe.queue_depth())
		_pipe.dispatch_resolved_frame()
		bad |= _pool_violations()
		_pipe.end_frame()
		bad |= _pool_violations()
		max_ctx = maxi(max_ctx, _pipe._ctx_pool.size())
		max_bag = maxi(max_bag, _pipe._bag_pool.size())
		max_free = maxi(max_free, _pipe._q_free.size())
		max_ring = maxi(max_ring, _pipe._q_ring.size())
	# 排空步：两个落地帽放开，一次冲刷把积压全部落地（池件集中还池）
	var fd: int = f0 + 60
	GameConfig.frame_stamp = fd
	DamagePipeline.landing_cap_override = 4096
	DamagePipeline.stale_force_cap = 4096
	_pipe.begin_frame(fd, true)
	_pipe.flush_queue()
	_flush_total += 1
	bad |= _pool_violations()
	var drain: int = _pipe.last_flush_landed()
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()
	bad |= _pool_violations()
	max_ctx = maxi(max_ctx, _pipe._ctx_pool.size())
	max_bag = maxi(max_bag, _pipe._bag_pool.size())
	max_free = maxi(max_free, _pipe._q_free.size())
	max_ring = maxi(max_ring, _pipe._q_ring.size())
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	var landed: int = _stat("settle_flush") + _stat("settle_land_fresh")
	_check("T5-1 60 步 × 100 条（第 20..39 步落地帽压到 10 造积压，最大队深 %d）+ 排空步一次落地 %d，共落地 %d：ctx 池 ≤ 256（最大 %d）、伤害包池 ≤ 256（最大 %d）、条目自由表 ≤ 环长（最大 %d / 环长 %d）、环内条目数 ≤ 环长；每次冲刷 / 派发 / 步末后核对违例位 = %d"
			% [max_depth, drain, landed, max_ctx, max_bag, max_free, max_ring, bad],
		bad == 0 and landed == 6000 and drain > 0 and _pipe.queue_depth() == 0,
		"违例位 %d 落地 %d 排空步 %d 队深 %d" % [bad, landed, drain, _pipe.queue_depth()])
	# 开态、当步不落地：只入不落，再跨局清空
	_open_no_landing()
	var f9: int = f0 + 61
	GameConfig.frame_stamp = f9
	_pipe.begin_frame(f9, true)
	for j in 50:
		_pipe.resolve(_mk_ctx(250000 + j, _targets[j % 16], f9, 1.0, 0.0),
			DamagePipeline.SOURCE_PROJECTILE)
	_pipe.flush_queue()
	_flush_total += 1
	var d_before: int = _pipe.queue_depth()
	var rd0: int = _stat("settle_reset_drop")
	_pipe.reset_run_queue()
	var v_after: int = _pool_violations()
	_check("T5-2 reset_run_queue()：清空前 queue_depth %d → 清空后 _q_size == 0（queue_depth %d），settle_reset_drop +%d，清空后池与自由表仍在上界内（违例位 %d）"
			% [d_before, _pipe.queue_depth(), _stat("settle_reset_drop") - rd0, v_after],
		d_before == 50 and _pipe._q_size == 0 and _pipe.queue_depth() == 0
		and _stat("settle_reset_drop") - rd0 == 50 and v_after == 0, "")
	_teardown()


# ── T6 积压硬上限只裁滞留条目 ─────────────────────────────────────────────
func _t6_keys(p_base: int, p_skip: int, p_n: int, p_frame: int, p_off: int) -> PackedInt64Array:
	var out: PackedInt64Array = PackedInt64Array()
	for i in p_n:
		out.append(_key(p_base + p_skip + i, _targets[(p_skip + i + p_off) % 16].uid, p_frame))
	return out


func _t6_hard_cap() -> void:
	print("── T6 积压硬上限只裁滞留条目 ──")
	var f: int = int(_saved.frame) + 6000
	_new_pipe(16)
	_open_no_landing()
	GameConfig.frame_stamp = f - 1
	_pipe.begin_frame(f - 1, true)
	for i in 5000:
		_pipe.resolve(_mk_ctx(200000 + i, _targets[i % 16], f - 1, 1.0, 0.0))
	_pipe.flush_queue()
	_flush_total += 1
	_pipe.end_frame()
	var d0: int = _pipe.queue_depth()
	var def0: int = _stat("settle_deferred")
	var od0: int = _stat("settle_overload_drop")
	_pipe.begin_frame(f, true)
	_pipe.flush_queue()
	_flush_total += 1
	var od1: int = _stat("settle_overload_drop") - od0
	var kept: PackedInt64Array = _ring_keys()
	_check("T6-1 5000 条入队当步不裁（步末 queue_depth %d、settle_overload_drop %d）；下一步冲刷后维护裁到硬上限 4096：settle_overload_drop 恰好 +904（实际 +%d）、queue_depth %d；settle_deferred 入队当步已计 5000（%d），裁时不重复计（%d）"
			% [d0, od0, od1, _pipe.queue_depth(), def0, _stat("settle_deferred")],
		d0 == 5000 and od0 == 0 and od1 == 904 and _pipe.queue_depth() == 4096
		and def0 == 5000 and _stat("settle_deferred") == 5000,
		"步末队深 %d 裁 +%d 队深 %d 顺 %d → %d" % [d0, od1, _pipe.queue_depth(), def0, _stat("settle_deferred")])
	var want: PackedInt64Array = _t6_keys(200000, 904, 4096, f - 1, 0)
	_check("T6-2 裁掉的是最老的 904 条：环里现存 4096 条的幂等键 == 第 904..4999 条（队头起、次序不变）",
		kept == want, "现存 %d 条 / 期望 %d 条，队头 %d / 期望 %d"
		% [kept.size(), want.size(), int(kept[0]) if kept.size() > 0 else -1,
		int(want[0]) if want.size() > 0 else -1])
	_teardown()
	_new_pipe(16)
	_open_no_landing()
	var fb: int = f + 10
	GameConfig.frame_stamp = fb
	_pipe.begin_frame(fb, true)
	for i in 10:
		_pipe.resolve(_mk_ctx(240000 + i, _targets[i % 16], fb - 14, 1.0, 0.0))
	for i in 5000:
		_pipe.resolve(_mk_ctx(241000 + i, _targets[(i + 3) % 16], fb, 1.0, 0.0))
	_pipe.flush_queue()
	_flush_total += 1
	var d1: int = _pipe.queue_depth()
	var ob1: int = _stat("settle_overload_drop")
	_pipe.end_frame()
	var d2: int = _pipe.queue_depth()
	var ob2: int = _stat("settle_overload_drop")
	var top: PackedInt64Array = _ring_keys()
	var top_ok: bool = (top.size() == 5000
			and top[0] == _key(241000, _targets[3].uid, fb)
			and top[4999] == _key(241000 + 4999, _targets[(4999 + 3) % 16].uid, fb))
	_pipe.begin_frame(fb + 1, true)
	_pipe.flush_queue()
	_flush_total += 1
	var d3: int = _pipe.queue_depth()
	var ob3: int = _stat("settle_overload_drop")
	_check("T6-3 10 条滞留（入队步早于过期窗）+ 5000 条当步混在一个环里：冲刷后维护只裁 10 条滞留的（settle_overload_drop +%d），5000 条当步条目原样留下（queue_depth %d，步末维护再核一次 +%d → %d）；下一步这批成了滞留条目，才裁到 4096（+%d → %d）"
			% [ob1, d1, ob2 - ob1, d2, ob3 - ob2, d3],
		ob1 == 10 and d1 == 5000 and ob2 == 10 and d2 == 5000 and top_ok and ob3 - ob2 == 904 and d3 == 4096,
		"裁 %d 队深 %d | 步末裁 %d 队深 %d 队头队尾核对 %s | 下一步裁 %d 队深 %d"
		% [ob1, d1, ob2 - ob1, d2, str(top_ok), ob3 - ob2, d3])
	_teardown()
	_new_pipe(16)
	_open_no_landing()
	DamagePipeline.pending_hard_cap_override = 2048
	var fc: int = f + 20
	GameConfig.frame_stamp = fc
	_pipe.begin_frame(fc, true)
	for i in 5000:
		_pipe.resolve(_mk_ctx(250000 + i, _targets[(i + 5) % 16], fc - 14, 1.0, 0.0))
	_pipe.flush_queue()
	_flush_total += 1
	var oc: int = _stat("settle_overload_drop")
	var kept2: PackedInt64Array = _ring_keys()
	var want2: PackedInt64Array = _t6_keys(250000, 2952, 2048, fc - 14, 5)
	_teardown()
	_new_pipe(16)
	_open_no_landing()
	DamagePipeline.pending_hard_cap_override = 2048
	GameConfig.frame_stamp = fc
	_pipe.begin_frame(fc, true)
	for i in 10:
		_pipe.resolve(_mk_ctx(260000 + i, _targets[i % 16], fc - 14, 1.0, 0.0))
	for i in 3000:
		_pipe.resolve(_mk_ctx(261000 + i, _targets[i % 16], fc, 1.0, 0.0))
	_pipe.flush_queue()
	_flush_total += 1
	var om: int = _stat("settle_overload_drop")
	_check("T6-4 pending_hard_cap_override = 2048 同样成立：5000 条滞留 → 裁 2952（实际 %d）到 queue_depth %d、裁最老的（现存键 == 第 2952..4999 条 %s）；10 滞留 + 3000 当步 → 只裁 10（实际 %d）、queue_depth %d"
			% [oc, 2048 if kept2.size() == 2048 else kept2.size(), str(kept2 == want2), om, _pipe.queue_depth()],
		oc == 2952 and kept2 == want2 and _pipe.queue_depth() == 3000 and om == 10,
		"裁 %d 现存 %d 键核对 %s | 混合裁 %d 队深 %d"
		% [oc, kept2.size(), str(kept2 == want2), om, _pipe.queue_depth()])
	DamagePipeline.pending_hard_cap_override = -1
	_teardown()




# ── T7 N=0 档不死锁 ───────────────────────────────────────────────────────
func _t7_zero_cap() -> void:
	print("── T7 N=0 档不死锁（过期强制落地帽保底 1） ──")
	_new_pipe(16)
	_open_no_landing()
	DamagePipeline.stale_force_cap = -1             # 过期强制落地帽回默认：表值与落地帽取小、保底 1
	var f: int = int(_saved.frame) + 7000
	GameConfig.frame_stamp = f
	_pipe.begin_frame(f, true)
	for i in 20:
		_pipe.resolve(_mk_ctx(210000 + i, _targets[i % 16], f, 1.0, 0.0))
	_pipe.end_frame()
	var cap0: int = DamagePipeline.stale_force_cap_now()
	var expect: PackedInt32Array = PackedInt32Array()
	for i in 41:
		expect.append(1 if i >= 12 and i <= 31 else 0)
	var got: PackedInt32Array = PackedInt32Array()
	var waits: PackedInt32Array = PackedInt32Array()
	var ev_bad: int = 0
	var stale_reads: int = 0                   # 读口 last_flush_landed 与实际落地不符的步数
	var prev_depth: int = _pipe.queue_depth()
	for i in 41:
		var g: int = f + 1 + i
		GameConfig.frame_stamp = g
		_pipe.begin_frame(g, true)
		_ev_n = 0
		_ev_w = 0
		_pipe.flush_queue()
		_flush_total += 1
		var real: int = prev_depth - _pipe.queue_depth()
		prev_depth = _pipe.queue_depth()
		got.append(real)
		var peak: int = int(_pipe._delay_peak_flush)
		_pipe.dispatch_resolved_frame()
		if _ev_n != real or _ev_w != peak:
			ev_bad += 1
		if _pipe.last_flush_landed() != real:
			stale_reads += 1
		waits.append(_ev_w)
		_pipe.end_frame()
	_check("T7-1 N=0 档（landing_cap_override = 0、过期强制落地帽取默认 → stale_force_cap_now() == 1）：20 条入队后连跑 41 步，第 13..32 步每步恰好落 1 条过期条目（按 queue_depth 递减计，共 %d 条）、队清空；最大等待 %d；settle_land_fresh %d / settle_stale_flush %d / settle_overload_drop %d；事件当步派完；读口 last_flush_landed 与实际落地不符 %d 步（应为 0）"
			% [_sum_i(got), _max_i(waits), _stat("settle_land_fresh"), _stat("settle_stale_flush"),
			_stat("settle_overload_drop"), stale_reads],
		cap0 == 1 and got == expect and _pipe.queue_depth() == 0 and _max_i(waits) == 32
			and _stat("settle_land_fresh") == 0 and _stat("settle_stale_flush") == 20
			and _stat("settle_overload_drop") == 0 and ev_bad == 0 and stale_reads == 0,
		"过期强制落地帽 %d 落地序列 %s（期望 %s）队深 %d 事件不符 %d 读口不符 %d"
		% [cap0, str(got), str(expect), _pipe.queue_depth(), ev_bad, stale_reads])
	_teardown()
	_new_pipe(16)
	_open_no_landing()
	DamagePipeline.stale_force_cap = 0              # 显式钉 0（默认路径保底 1，仅注入可达）
	var f2: int = f + 100
	GameConfig.frame_stamp = f2
	_pipe.begin_frame(f2, true)
	for i in 20:
		_pipe.resolve(_mk_ctx(215000 + i, _targets[i % 16], f2, 1.0, 0.0))
	_pipe.end_frame()
	for i in 40:
		var g: int = f2 + 1 + i
		GameConfig.frame_stamp = g
		_pipe.begin_frame(g, true)
		_pipe.flush_queue()
		_flush_total += 1
		_pipe.dispatch_resolved_frame()
		_pipe.end_frame()
	var d40: int = _pipe.queue_depth()
	var sf: int = _stat("settle_stale_flush")
	DamagePipeline.pending_hard_cap_override = 16
	GameConfig.frame_stamp = f2 + 41
	_pipe.begin_frame(f2 + 41, true)
	_pipe.flush_queue()
	_flush_total += 1
	_check("T7-2 仅注入可达（stale_force_cap = 0 是显式钉值）：20 条过期条目 40 步一条不落（queue_depth %d、settle_stale_flush %d），不死锁不崩；积压硬上限压到 16 后下一步维护裁 4 条（settle_overload_drop %d、queue_depth %d）——伤害只靠硬帽丢"
			% [d40, sf, _stat("settle_overload_drop"), _pipe.queue_depth()],
		d40 == 20 and sf == 0 and _stat("settle_overload_drop") == 4 and _pipe.queue_depth() == 16, "")
	DamagePipeline.pending_hard_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	_teardown()


# ── T8 时间闸只管未过期条目 ───────────────────────────────────────────────
func _t8_time_gate() -> void:
	print("── T8 时间闸只拦未过期条目 ──")
	_new_pipe(16)
	_tier(-1)
	var f0: int = int(_saved.frame) + 8000
	GameConfig.frame_stamp = f0
	_pipe.begin_frame(f0, true)
	for i in 30:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[i % 16], f0, 1.0, 220000 + i)
	_pipe.end_frame()
	var f1: int = f0 + 13
	GameConfig.frame_stamp = f1
	_pipe.begin_frame(f1, true)
	for i in 70:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[(i + 3) % 16], f1, 1.0, 221000 + i)
	DamagePipeline.time_gate_override = 1
	DamagePipeline.flush_deadline_us = 1                  # 截止压到 1 微秒：未过期条目一进门就超时
	var tg0: int = _stat("time_gate_stops")
	var te0: int = _stat("time_gate_stop_entries")
	_ev_n = 0
	_ev_w = 0
	_ev_stale = 0
	_cur_w = 12
	_pipe.flush_queue()
	_flush_total += 1
	var l1: int = _pipe.last_flush_landed()
	var d1: int = _pipe.queue_depth()
	var st1: int = _stat("settle_stale_flush")
	var fr1: int = _stat("settle_land_fresh")
	var tg1: int = _stat("time_gate_stops") - tg0
	var te1: int = _stat("time_gate_stop_entries") - te0
	_pipe.dispatch_resolved_frame()
	var e1: int = _ev_n
	var es1: int = _ev_stale
	var w1: int = _ev_w
	_pipe.end_frame()
	_check("T8-1 时间闸开、截止压到 1 微秒：30 条过期条目照常全部落地（不过时间闸，等待 %d 步），70 条未过期条目被闸拦下（queue_depth %d、settle_land_fresh %d）；time_gate_stops +%d、time_gate_stop_entries +%d（= 剩余落地帽 96）；事件当步派完"
			% [w1, d1, fr1, tg1, te1],
		l1 == 30 and st1 == 30 and fr1 == 0 and d1 == 70 and tg1 == 1 and te1 == 96
		and e1 == 30 and es1 == 30 and w1 == 13,
		"落地 %d（过期 %d / 未过期 %d）队深 %d 停闸 +%d 停闸条数 +%d 事件 %d（过期 %d）最大等待 %d"
		% [l1, st1, fr1, d1, tg1, te1, e1, es1, w1])
	var tg2: int = _stat("time_gate_stops")
	var ns0: int = _stat("settle_flush") - _stat("settle_stale_flush")
	GameConfig.frame_stamp = f1 + 1
	_pipe.begin_frame(f1 + 1, true)
	_ev_n = 0
	_pipe.flush_queue()
	_flush_total += 1
	var l2: int = _pipe.last_flush_landed()
	var tg3: int = _stat("time_gate_stops")
	_pipe.end_frame()
	DamagePipeline.flush_deadline_us = 1000000000       # 截止放开
	GameConfig.frame_stamp = f1 + 2
	_pipe.begin_frame(f1 + 2, true)
	_ev_n = 0
	_ev_w = 0
	_pipe.flush_queue()
	_flush_total += 1
	var l3: int = _pipe.last_flush_landed()
	var ns3: int = _stat("settle_flush") - _stat("settle_stale_flush") - ns0
	_pipe.dispatch_resolved_frame()
	var e3: int = _ev_n
	_pipe.end_frame()
	DamagePipeline.flush_deadline_us = int(_saved.deadline)
	DamagePipeline.time_gate_override = 0
	_check("T8-2 下一步队头仍是未过期条目、闸仍拦（落地 %d、time_gate_stops +%d）；截止放开后同批 70 条未过期条目全部落地（非过期落地 +%d、等待 %d 步），time_gate_stops 不再增加（+%d）"
			% [l2, tg3 - tg2, ns3, _ev_w, _stat("time_gate_stops") - tg3],
		l2 == 0 and tg3 - tg2 == 1 and l3 == 70 and ns3 == 70 and e3 == 70 and _ev_w == 2
		and _stat("time_gate_stops") == tg3 and _pipe.queue_depth() == 0,
		"拦截步落地 %d 停闸 +%d | 放开后落地 %d 非过期落地 +%d 事件 %d 最大等待 %d 停闸 +%d"
		% [l2, tg3 - tg2, l3, ns3, e3, _ev_w, _stat("time_gate_stops") - tg3])
	_teardown()


# ── T9 暂停期不冲刷 ───────────────────────────────────────────────────────
func _t9_pause() -> void:
	print("── T9 暂停期不冲刷、恢复首步落地、过期窗按游戏帧号计 ──")
	_new_pipe(16)
	_tier(-1)
	var f0: int = int(_saved.frame) + 9000
	GameConfig.frame_stamp = f0
	_pipe.begin_frame(f0, true)
	for i in 20:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[i % 16], f0, 1.0, 230000 + i)
	_pipe.end_frame()
	var land0: int = _stat("settle_flush") + _stat("settle_land_fresh")
	var ev_total: int = 0
	var peak_bad: int = 0
	var us_bad: int = 0
	for i in 14:
		var g: int = f0 + 1 + i
		GameConfig.frame_stamp = g
		_pipe.begin_frame(g, false)
		_ev_n = 0
		_pipe.flush_queue()
		_flush_total += 1
		if _pipe._delay_peak_flush != 0:
			peak_bad += 1
		if _pipe.last_flush_us() != 0:
			us_bad += 1
		_pipe.dispatch_resolved_frame()
		ev_total += _ev_n
		_pipe.end_frame()
	var land1: int = _stat("settle_flush") + _stat("settle_land_fresh")
	_check("T9-1 begin_frame(frame, false) 暂停 14 步：每步照常调冲刷与派发，一条不落（落地 +%d）、一个事件不发（%d）、queue_depth 仍 %d；暂停步的冲刷是早退（_delay_peak_flush 不为 0 %d 次、last_flush_us 不为 0 %d 次，都应为 0）"
			% [land1 - land0, ev_total, _pipe.queue_depth(), peak_bad, us_bad],
		land1 == land0 and ev_total == 0 and _pipe.queue_depth() == 20 and peak_bad == 0 and us_bad == 0, "")
	var st0: int = _stat("settle_stale_flush")
	_ev_n = 0
	_ev_w = 0
	_ev_stale = 0
	_cur_w = 12
	GameConfig.frame_stamp = f0 + 15
	_pipe.begin_frame(f0 + 15, true)
	_pipe.flush_queue()
	_flush_total += 1
	var l1: int = _pipe.last_flush_landed()
	var pk1: int = int(_pipe._delay_peak_flush)
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()
	_check("T9-2 恢复战斗第一步（游戏帧号已前进 15 步）：20 条全部落地、全按过期条目落（settle_stale_flush +%d、settle_land_fresh %d），每条等待 15 步（该次冲刷 _delay_peak_flush %d）；事件 %d"
			% [_stat("settle_stale_flush") - st0, _stat("settle_land_fresh"), pk1, _ev_n],
		l1 == 20 and _stat("settle_stale_flush") - st0 == 20 and _stat("settle_land_fresh") == 0
		and _ev_n == 20 and _ev_stale == 20 and _ev_w == 15 and pk1 == 15 and _pipe.queue_depth() == 0, "")
	var g0: int = f0 + 40
	GameConfig.frame_stamp = g0
	_pipe.begin_frame(g0, true)
	for i in 20:
		_enq_ctx(DamagePipeline.SOURCE_OTHER, _targets[i % 16], g0, 1.0, 240000 + i)
	_pipe.end_frame()
	for i in 3:
		GameConfig.frame_stamp = g0 + 1 + i
		_pipe.begin_frame(g0 + 1 + i, false)
		_pipe.end_frame()
	var st1: int = _stat("settle_stale_flush")
	_ev_n = 0
	_ev_w = 0
	GameConfig.frame_stamp = g0 + 4
	_pipe.begin_frame(g0 + 4, true)
	_pipe.flush_queue()
	_flush_total += 1
	var l2: int = _pipe.last_flush_landed()
	_pipe.dispatch_resolved_frame()
	_check("T9-3 短暂停 3 步（20 条等 4 步，未过 12 步过期窗）：恢复第一步 20 条全按未过期条目落地（settle_stale_flush +%d、等待 %d 步），队清空"
			% [_stat("settle_stale_flush") - st1, _ev_w],
		l2 == 20 and _stat("settle_stale_flush") == st1 and _ev_n == 20 and _ev_w == 4
		and _pipe.queue_depth() == 0, "")
	_teardown()




# ── T10 确定性 ───────────────────────────────────────────────────────────
func _t10_determinism() -> void:
	print("── T10 确定性（60Hz / 30Hz 各两遍，暴击率 0.3） ──")
	var a := _drive(-1, 300, 150, 24, 8, 0.3)
	var a_settles: int = _stat("settles")
	_teardown()
	var b := _drive(-1, 300, 150, 24, 8, 0.3)
	var b_settles: int = _stat("settles")
	var diff60: String = _rec_diff(a, b)
	var a_ok: bool = (int(a["enq"]) == 45216 and int(a["keys"].size()) == 43362
			and _hash(a["landed"]) == 163147 and a_settles == b_settles and _crit_n(a["crit"]) > 0
			and int(a["fifo_bad"]) == 0 and int(a["fifo_gap"]) == 0)
	_check("T10-1 60Hz 300 步两遍：每步落地条数 / 事件数 / 过期落地 / 队深 / 落地顺序 / 每条伤害值 / 暴击 / 等待步数逐位相同（入队 %d、落地 %d、暴击 %d、settles %d / %d）；与推算一致（入队 45216、落地 43362、落地条数序列哈希 %d == 163147）"
			% [int(a["enq"]), int(a["keys"].size()), _crit_n(a["crit"]), a_settles, b_settles, _hash(a["landed"])],
		diff60 == "" and a_ok, "差异字段 [%s] 推算核对 %s" % [diff60, str(a_ok)])
	_teardown()
	var c := _drive(-3, 300, 240, 36, 12, 0.3)
	var c_settles: int = _stat("settles")
	_teardown()
	var d := _drive(-3, 300, 240, 36, 12, 0.3)
	var d_settles: int = _stat("settles")
	var diff30: String = _rec_diff(c, d)
	var c_ok: bool = (int(c["enq"]) == 72324 and int(c["keys"].size()) == 70836
			and _hash(c["landed"]) == 673252 and c_settles == d_settles and _crit_n(c["crit"]) > 0
			and int(c["fifo_bad"]) == 0 and int(c["fifo_gap"]) == 0)
	_check("T10-2 30Hz 300 步两遍：同上逐位相同（入队 %d、落地 %d、暴击 %d、settles %d / %d）；与推算一致（入队 72324、落地 70836、落地条数序列哈希 %d == 673252）"
			% [int(c["enq"]), int(c["keys"].size()), _crit_n(c["crit"]), c_settles, d_settles, _hash(c["landed"])],
		diff30 == "" and c_ok, "差异字段 [%s] 推算核对 %s" % [diff30, str(c_ok)])
	_teardown()


# ── T11 读口 ─────────────────────────────────────────────────────────────
func _t11_read_ports() -> void:
	print("── T11 读口 ──")
	_check("T11-1 逐次冲刷核对：T1 / T2 / T10 固定步驱动共冲刷 %d 次，每次冲刷后 _delay_peak_flush 都等于该次冲刷派发出的事件里最大的等待步数（不符 %d 次）"
			% [_drive_flush, _peak_bad],
		_peak_bad == 0 and _drive_flush == 7200, "冲刷 %d 次，不符 %d 次" % [_drive_flush, _peak_bad])
	var qp0: int = _counter(&"damage.queue_peak_run")
	var dp0: int = _counter(&"damage.delay_peak_run")
	var rec := _drive(-1, 150, 150, 24, 8, 0.0)
	var qp: int = _counter(&"damage.queue_peak_run") - qp0
	var dp: int = _counter(&"damage.delay_peak_run") - dp0
	var md: int = _max_i(rec["depth"])
	var mw: int = _max_i(rec["waits"])
	_check("T11-2 150 步固定步驱动（步末队深最大 %d、观测最大等待 %d）：damage.queue_peak_run 增量 %d、damage.delay_peak_run 增量 %d"
			% [md, mw, qp, dp], qp == md and dp == mw, "")
	# 排空冲刷：两个落地帽放开
	var last_depth: int = _pipe.queue_depth()
	DamagePipeline.landing_cap_override = 4096
	DamagePipeline.stale_force_cap = 4096
	_ev_n = 0
	_ev_w = 0
	_fifo_on = true
	GameConfig.frame_stamp = int(_saved.frame) + 1000 + 150
	_pipe.begin_frame(int(_saved.frame) + 1000 + 150, true)
	_pipe.flush_queue()
	_flush_total += 1
	var ld: int = _pipe.last_flush_landed()
	var pk: int = int(_pipe._delay_peak_flush)
	var fifo_bad0: int = _fifo_bad
	_pipe.dispatch_resolved_frame()
	_pipe.end_frame()
	_fifo_on = false
	_check("T11-3 排空冲刷（两个落地帽放开）：上一步末 queue_depth %d → 一次冲刷全落（落地 %d），_delay_peak_flush == 该次冲刷的最大等待 %d（> 0），事件 %d 当步派完、次序仍先进先出（违例 %d）"
			% [last_depth, ld, pk, _ev_n, _fifo_bad - fifo_bad0],
		last_depth > 0 and ld == last_depth and pk > 0 and pk == _ev_w and _ev_n == ld
		and _fifo_bad == fifo_bad0 and _pipe.queue_depth() == 0, "")
	var l_before_empty: int = _pipe.last_flush_landed()
	_pipe.flush_queue()
	_flush_total += 1
	var l_after_empty: int = _pipe.last_flush_landed()
	var us_empty: int = _pipe.last_flush_us()
	_check("T11-4 空冲刷（队已空再调一次，早退）：_delay_peak_flush 冲刷开头清零（%d，应 0）、last_flush_us 早退为 0（%d，应 0）；早退的这一次一条没落，last_flush_landed 也读到 0（%d，应 0；清零写在早退判断之前）"
			% [_pipe._delay_peak_flush, us_empty, l_after_empty],
		_pipe._delay_peak_flush == 0 and us_empty == 0 and l_after_empty == 0,
		"早退前上一次落地 %d 条，早退后 last_flush_landed = %d" % [l_before_empty, l_after_empty])
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	var w: Dictionary = _pipe.diag_window()
	var keys: Array = w.keys()
	var read_missing: Array = []
	for k in DIAG_READ_KEYS:
		if not w.has(k):
			read_missing.append(k)
	_check("T11-5 diag_window() 共 %d 键、键名与次序固定；game_loop.gd diag_counts() 实际读取的 15 键都在（缺 %d 个）"
			% [keys.size(), read_missing.size()],
		keys == DIAG_KEYS and read_missing.is_empty(),
		"键数 %d 键名次序一致 %s 缺键 %s" % [keys.size(), str(keys == DIAG_KEYS), str(read_missing)])
	var land_now: PackedInt32Array = _land_src
	var enq_now: PackedInt32Array = _enq_src
	var win_ok: bool = (int(w["queue_peak"]) == md and int(w["delay_peak"]) == maxi(mw, pk)
			and int(w["depth"]) == 0 and int(w["flush_us"]) > 0
			and int(w["proj_enq"]) == enq_now[DamagePipeline.SOURCE_PROJECTILE]
			and int(w["burst_enq"]) == enq_now[DamagePipeline.SOURCE_BURST]
			and int(w["proj_land"]) == land_now[DamagePipeline.SOURCE_PROJECTILE]
			and int(w["burst_land"]) == land_now[DamagePipeline.SOURCE_BURST]
			and int(w["arc_enq"]) == 0 and int(w["arc_land"]) == 0 and int(w["rxn_enq"]) == 0
			and int(w["rxn_land"]) == 0 and int(w["field_enq"]) == 0 and int(w["field_land"]) == 0
			and int(w["other_enq"]) == 0 and int(w["other_land"]) == 0)
	var live_ok: bool = (bool(w["queue_on"]) and not bool(w["time_gate_on"]) and int(w["N"]) == 96
			and int(w["stale_cap"]) == 96 and int(w["deadline_us"]) == DamagePipeline.flush_deadline_us
			and int(w["stale_frames"]) == 12)
	_check("T11-6 窗口读数（拉取前积累 %d 步 + 排空冲刷）：queue_peak %d（步末队深最大 %d）、delay_peak %d（最大等待取大 %d）、depth %d、flush_us %d；proj 入队 / 落地 %d / %d（账本 %d / %d）、burst 入队 / 落地 %d / %d（账本 %d / %d）、其余四来源全 0；实时键 queue_on 真、time_gate_on 假、N 96、stale_cap 96、deadline_us %d、stale_frames 12"
			% [150, int(w["queue_peak"]), md, int(w["delay_peak"]), maxi(mw, pk), int(w["depth"]),
			int(w["flush_us"]), int(w["proj_enq"]), int(w["proj_land"]),
			enq_now[DamagePipeline.SOURCE_PROJECTILE], land_now[DamagePipeline.SOURCE_PROJECTILE],
			int(w["burst_enq"]), int(w["burst_land"]), enq_now[DamagePipeline.SOURCE_BURST],
			land_now[DamagePipeline.SOURCE_BURST], int(w["deadline_us"])],
		win_ok and live_ok, "窗口读数核对 %s 实时键核对 %s" % [str(win_ok), str(live_ok)])
	var w2: Dictionary = _pipe.diag_window()
	var bad2: Array = []
	for k in keys:
		if DIAG_READ_KEYS.has(k):
			if int(w2[k]) != 0:
				bad2.append("%s=%d" % [k, int(w2[k])])
		elif w2[k] != w[k]:
			bad2.append("%s 变了" % k)
	_check("T11-7 拉取即清：紧接着再拉一次，15 个窗口键全 0、7 个实时键不变（异常 %d 个 %s）"
			% [bad2.size(), str(bad2)], bad2.is_empty(), "")
	_teardown()




# ── T12 三个帽选档同源 ───────────────────────────────────────────────────
func _t12_expect(p_mob: bool, p_s30: int, p_en: bool, p_s90: bool, p_cap_ok: bool) -> int:
	# 按 game_loop.gd 的谓词推档：0 = 60Hz、1 = 30Hz、2 = 90Hz（30 档优先，90 档不叠加）
	if p_s30 == -2:
		return 0
	if (p_s30 == -3 or p_mob) and p_en:
		return 1
	if p_s30 == -4:
		return 2
	if p_s30 == -3:
		return 0
	if p_mob and p_s90 and p_cap_ok:
		return 2
	return 0


func _t12_read(p_order: int) -> Array:
	# 两种求值次序：先读落地帽，或先读帧率与窗口——档位缓存是惰性重算的，次序不该影响结果
	var l: int = 0
	var s: int = 0
	var w: int = 0
	var d: int = 0
	var sw: int = 0
	var hz: int = 0
	if p_order == 0:
		l = DamagePipeline.landing_cap_now()
		s = DamagePipeline.stale_force_cap_now()
		w = DamagePipeline.settle_stale_frame_now()
		d = DamagePipeline.dispatch_frame_cap_now()
		sw = DamagePipeline.stale_frame_window_now()
		hz = GameLoop.sim_hz_target()
	else:
		hz = GameLoop.sim_hz_target()
		sw = DamagePipeline.stale_frame_window_now()
		d = DamagePipeline.dispatch_frame_cap_now()
		w = DamagePipeline.settle_stale_frame_now()
		s = DamagePipeline.stale_force_cap_now()
		l = DamagePipeline.landing_cap_now()
	return [l, s, w, d, sw, hz]


func _t12_tier_source() -> void:
	print("── T12 三个帽选档同源 ──")
	var cap: int = int(Meta.settings("fps_cap"))
	var cap_ok: bool = cap == 0 or (cap >= 90 and cap <= 144)
	DamagePipeline.settle_budget_override = -3
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	PerfGovernor.mode_override = 0
	GameLoop.sim90_guard_enabled = true
	GameLoop._sim90_fallback = false
	var bad: Array = []
	var n: int = 0
	var cov: PackedInt32Array = PackedInt32Array([0, 0, 0])
	for mob in [0, 1]:
		GameConfig.mobile_override = mob
		for tr in [1, 2, 3]:
			PerfGovernor.tier_override = tr
			for s30 in [-4, -3, -2, -1]:
				for en in [false, true]:
					for s90 in [false, true]:
						GameLoop.SIM_30HZ_ENABLED = en
						GameLoop.sim30_override = s30
						GameLoop.screen_hz_override = 120.0 if s90 else 60.0
						GameLoop.sim_refresh_profile()
						var t: int = _t12_expect(mob == 1, s30, en, s90, cap_ok)
						cov.set(t, cov[t] + 1)
						var g: Array = _t12_read(n % 2)
						n += 1
						var want_l: int = TIER_L[mini(tr, 2) - 1][t]
						if not (g[0] == want_l and DamagePipeline._settle_cap_now() == want_l
								and g[1] == TIER_S[t] and g[2] == TIER_W[t] and g[3] == TIER_D[t]
								and g[4] == TIER_SW[t] and g[5] == TIER_HZ[t]):
							bad.append("mob%d/tier%d/s30=%d/en%d/s90%d→档%d 得 %s" % [mob, tr, s30, en, s90, t, str(g)])
	var sample: String = ""
	if not bad.is_empty():
		sample = "；例如 " + "; ".join(PackedStringArray(bad.slice(0, 3)))
	_check("T12-1 落地帽 / 过期强制落地帽 / 顺延过期窗 / 派发帽 / 派发顺延过期窗 / 物理帧率 六个读口同选一档：平台门 0 / 1 × 档位注入 1 / 2 / 3 × sim30_override {−4,−3,−2,−1} × SIM_30HZ_ENABLED {假,真} × 屏刷新 60 / 120 共 %d 组（推算落 60Hz 档 %d 组、30Hz 档 %d 组、90Hz 档 %d 组；两种求值次序各半；fps_cap = %d，90 档守卫%s），不符 %d 组%s"
			% [n, cov[0], cov[1], cov[2], cap, "可过" if cap_ok else "不可过（默认 fps_cap）", bad.size(), sample],
		bad.is_empty() and n == 96 and cov[0] > 0 and cov[1] > 0 and cov[2] > 0, "")
	GameConfig.mobile_override = 0
	PerfGovernor.tier_override = 1
	GameLoop.sim90_guard_enabled = false
	GameLoop.screen_hz_override = -1.0
	var bad2: Array = []
	var rows: Array = []
	for v in [300, 50, 0]:
		for cfg in [[-1, false, 0], [-3, true, 1], [-4, false, 2]]:
			GameLoop.SIM_30HZ_ENABLED = cfg[1]
			GameLoop.sim30_override = cfg[0]
			GameLoop.sim_refresh_profile()
			var t2: int = cfg[2]
			var want_s: int = maxi(mini(v, TIER_S[t2]), 1)
			DamagePipeline.settle_budget_override = v
			var a_l: int = DamagePipeline.landing_cap_now()
			var a_c: int = DamagePipeline._settle_cap_now()
			var a_s: int = DamagePipeline.stale_force_cap_now()
			DamagePipeline.settle_budget_override = -3
			DamagePipeline.landing_cap_override = v
			var b_l: int = DamagePipeline.landing_cap_now()
			var b_c: int = DamagePipeline._settle_cap_now()
			var b_s: int = DamagePipeline.stale_force_cap_now()
			DamagePipeline.landing_cap_override = -1
			var ok2: bool = (a_l == v and a_c == v and a_s == want_s and b_l == v
					and b_c == TIER_L[0][t2] and b_s == want_s)
			if not ok2:
				bad2.append("直给 %d 档 %d：预算直给 落地帽 %d / 结算帽 %d / 过期强制落地帽 %d；落地帽直给 落地帽 %d / 结算帽 %d / 过期强制落地帽 %d（期望过期强制落地帽 %d）"
						% [v, t2, a_l, a_c, a_s, b_l, b_c, b_s, want_s])
			rows.append("%d@%dHz→%d" % [v, TIER_HZ[t2], a_s])
	_check("T12-2 直给值时过期强制落地帽 = min(该值, 表值) 保底 1：结算预算直给（settle_budget_override）与落地帽直给（landing_cap_override）两条注入路 × 直给 {300, 50, 0} × 三档，落地帽都等于直给值、过期强制落地帽 = 期望值（%s）；不符 %d 组%s"
			% ["/".join(PackedStringArray(rows)), bad2.size(), "" if bad2.is_empty() else "；" + "; ".join(PackedStringArray(bad2.slice(0, 3)))],
		bad2.is_empty(), "")
	DamagePipeline.settle_budget_override = -3


# ── Z1 对拍器自检 ────────────────────────────────────────────────────────
func _z_selftest() -> void:
	print("── Z1 对拍器自检 ──")
	var base: Dictionary = _rec_copy(_t2_rec)
	var same: String = _rec_diff(_t2_rec, base)
	var bad: Array = []
	for k in REC_KEYS:
		var m: Dictionary = _rec_copy(_t2_rec)
		_rec_mutate(m, k)
		var d: String = _rec_diff(_t2_rec, m)
		if d != String(k):
			bad.append("%s→[%s]" % [k, d])
	var miss: Dictionary = _rec_copy(_t2_rec)
	miss.erase("keys")
	var d_miss: String = _rec_diff(_t2_rec, miss)
	_check("Z1 对拍器自检（拿 T2 的记录）：全同副本差异为空 [%s]；%d 个字段逐个改动都只报出本字段名（异常 %d 个 %s）；抹掉 keys 只报 keys（[%s]）"
			% [same, REC_KEYS.size(), bad.size(), str(bad), d_miss],
		same == "" and bad.is_empty() and d_miss == "keys", "")


func _restore_statics() -> void:
	DamagePipeline.settle_budget_override = int(_saved.budget)
	DamagePipeline.queue_override = int(_saved.qov)
	DamagePipeline.landing_cap_override = int(_saved.cap)
	DamagePipeline.stale_force_cap = int(_saved.stale)
	DamagePipeline.time_gate_override = int(_saved.gate)
	DamagePipeline.time_gate_factor = float(_saved.factor)
	DamagePipeline.flush_deadline_us = int(_saved.deadline)
	DamagePipeline.pending_hard_cap_override = int(_saved.hard)
	DamagePipeline.burst_land_override = int(_saved.burst)
	PerfGovernor.mode_override = int(_saved.mode)
	PerfGovernor.tier_override = int(_saved.tier)
	PerfGovernor.boost_override = int(_saved.boost)
	GameConfig.mobile_override = int(_saved.mobile)
	GameLoop.SIM_30HZ_ENABLED = bool(_saved.en30)
	GameLoop.sim30_override = int(_saved.sim30)
	GameLoop.sim90_guard_enabled = bool(_saved.s90g)
	GameLoop.screen_hz_override = float(_saved.shz)
	GameLoop._sim90_fallback = bool(_saved.s90f)
	GameLoop.sim_refresh_profile()
	GameLoop._sim90_cache = int(_saved.s90c)
	GameConfig.frame_stamp = int(_saved.frame)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved = {
		"budget": DamagePipeline.settle_budget_override, "gate": DamagePipeline.time_gate_override,
		"cap": DamagePipeline.landing_cap_override, "stale": DamagePipeline.stale_force_cap,
		"hard": DamagePipeline.pending_hard_cap_override, "burst": DamagePipeline.burst_land_override,
		"qov": DamagePipeline.queue_override, "deadline": DamagePipeline.flush_deadline_us,
		"factor": DamagePipeline.time_gate_factor,
		"sim30": GameLoop.sim30_override, "en30": GameLoop.SIM_30HZ_ENABLED,
		"s90g": GameLoop.sim90_guard_enabled, "shz": GameLoop.screen_hz_override,
		"s90c": GameLoop._sim90_cache, "s90f": GameLoop._sim90_fallback,
		"mobile": GameConfig.mobile_override, "mode": PerfGovernor.mode_override,
		"tier": PerfGovernor.tier_override, "boost": PerfGovernor.boost_override,
		"frame": GameConfig.frame_stamp,
	}
	PerfGovernor.set_process(false)
	EventBus.damage_resolved.connect(_on_damage)
	_t1_age_bound()
	_t2_burst_arms()
	_t3_dispatch_fifo()
	_t4_conservation()
	_t5_pools()
	_t6_hard_cap()
	_t7_zero_cap()
	_t8_time_gate()
	_t9_pause()
	_t10_determinism()
	_t11_read_ports()
	_t12_tier_source()
	_z_selftest()
	_restore_statics()
	if EventBus.damage_resolved.is_connected(_on_damage):
		EventBus.damage_resolved.disconnect(_on_damage)
	_check("Z9 用例数守卫：实际执行 %d 条 = 清单 %d 条（T1 17 / T2 3 / T3 10 / T4 4 / T5 2 / T6 4 / T7 2 / T8 2 / T9 3 / T10 2 / T11 7 / T12 2 / Z1 1）"
			% [_pass + _fail + 1, EXPECTED_N], _pass + _fail + 1 == EXPECTED_N, "")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
