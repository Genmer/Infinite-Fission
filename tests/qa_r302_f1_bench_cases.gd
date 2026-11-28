# tests/qa_r302_f1_bench_cases.gd —— M2-F1 微基准用例体（入口运行时加载，qa_r301_m1_queue_cases.gd 双文件结构）。
# 量的是成本不是行为：计时项 land_probe=false（land_burst_fast_probe 单独开）；判读只认 BENCH 行
#（arch_land_tools.md F1.2.3 格式冻结）；SKIP 行 = 该条目缺读口/开关（不算失败）；MD5 行 = 同一输入
# 两遍（或开关两臂）的结果账本一致，账本 = RESULT_FIELDS 17 字段 + audit.ratio/audit.alarm
# 逐字段 var_to_bytes 拼接（qa_r301_m1_queue_cases.gd 口径）。
# R302_BENCH_FULL 未设 = 冒烟（每项 1 批、n=16）；设 1 = 完整（预热 2 批不计时 + k=9 批计时，
# n=256、单次不足 5µs 的预估小项取 2048；land 两臂同进程 A/B 交替抵机器漂移）。
# 退出码只看正确性（MD5 same=1、行格式、断言 3/4），不看时间。
# 夹具 1（桩）：qa_r301_m1_landing D 组同款——8 个 StubTarget + SpaceGrid + OrbitWeapon(W9) +
# HitBurst，目标走管线 Variant 分支。夹具 2（真敌）：qa_r301_simtrim _boot 同款起主场景、
# 冻结引擎回调，64 个程序生成 CHASE 敌（hp 1e9）；不复刻门工况敌种比例（量的是 take_result/
# 表现/分离的单次成本结构而非门局 DPS）：8 敌元素抗性 0.2~0.3、4 敌 KIN 免疫（elem_immune
# bit0）、4 精英（TAG_ELITE），敌间距 20px（邻敌 6~8 个，_separate_one 按真实入口直调）。
# 链条目 chain_* 用真武宿主（registry 取 W9/W8 + player 全套依赖）；chain_w8 临时置
# charge_settle_direct=0 让链尾走入队（与 A1 扣法减数 enq_ctx 同型），量完还原。
# chain_proj / hb_handle 每次调用前清弹侧帧去重（_hit_uids/hits_this_frame）并抬帧号——
# 夹具复用单弹/单词条的必要准备，计入口内。
extends RefCounted

const HitBurst := preload("res://scripts/combat/trait/builtin/trait_effect_hit_burst.gd")
const PIPELINE_PATH := "res://scripts/core/damage/damage_pipeline.gd"
const W9_PATH := "res://resources/weapons/W9_arc_slash.tres"
const W8_PATH := "res://resources/weapons/W8_orbit_field.tres"
const MAIN_SCENE := "res://scenes/main.tscn"
const CENTER := Vector2(360.0, 640.0)
const SEED_PIPE := 20261128
const N_FULL := 256
const N_SMALL := 2048
const N_SMOKE := 16
const K_FULL := 9
const WARMUP := 2
const LEDGER_FRAME := 900000              # 账本对拍轮的固定批帧号（落地账本含帧号字段）
# 落地结果账本字段（qa_r301_m1_queue_cases.gd:13-15 同源——17 字段 + audit.ratio/audit.alarm）
const RESULT_FIELDS := ["final_value", "is_crit", "killed", "element", "immune",
	"source_uid", "target_uid", "frame_stamp", "pos", "panel_snapshot", "mult_product",
	"local_product", "target_factor", "pool_breakdown", "feel_level", "popup_style",
	"target_tags"]
const BENCH_RE := "^BENCH item=\\w+ arm=\\w+ unit=(us|b) n=\\d+ k=\\d+ med=[\\d.]+ p10=[\\d.]+ p90=[\\d.]+ cv=[\\d.]+$"
# 项名 → 应有 BENCH 行数（夹具 1、2 各一行 = 2；只测一个夹具 = 1）
const EXPECTED_BENCH := {
	"enq_burst": 2, "enq_ctx": 1, "land_burst_generic": 2, "land_burst_fast": 2,
	"land_burst_fast_probe": 1, "land_ctx": 1, "take_result": 1, "synthetic_deferred": 1,
	"mem_pending_ticket": 1, "emit_only": 1, "dispatch_frame_96": 1,
	"sub_gamefeel": 1, "sub_popup": 1, "sub_hud": 1, "sub_relic": 1, "sub_sfx": 1,
	"sfx_play": 1, "particles_burst": 1, "chain_arc": 1, "chain_proj": 1, "chain_w8": 1,
	"hb_handle": 2, "enemy_present": 1, "separate_one": 1,
}
const REAL_ITEMS := ["enq_burst", "enq_ctx", "land_burst_generic", "land_burst_fast",
	"land_burst_fast_probe", "land_ctx", "take_result", "mem_pending_ticket", "emit_only",
	"dispatch_frame_96", "sub_gamefeel", "sub_popup", "sub_hud", "sub_relic", "sub_sfx",
	"sfx_play", "particles_burst", "chain_arc", "chain_proj", "chain_w8", "hb_handle",
	"enemy_present", "separate_one"]


# 结算目标桩（qa_r301_m1_landing_cases.gd 同款：Enemy 子类——DamageContext.target 硬类型，
# take_result 只扣血记账）。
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
var _failures: Array[String] = []
var _saved := {}
var _full: bool = false
var _re: RegEx = null
var _bench_counts := {}                  # item → 已打印 BENCH 行数
var _skip_counts := {}                   # item → 已打印 SKIP 行数
var _bench_bad: Array[String] = []       # 不合格式的 BENCH 行

# 夹具 1（桩）
var _pipe1: DamagePipeline = null
var _grid1: SpaceGrid = null
var _targets1: Array[Enemy] = []
var _nodes1: Array[Node2D] = []
var _w1: OrbitWeapon = null

# 夹具 2（真敌）
var _gl: GameLoop = null
var _main2: Node = null
var _enemies2: Array[Enemy] = []
var _sep_pos0: Array[Vector2] = []       # 搭场时敌位（separate_one 批前复位，防间距漂移）
var _host9: WeaponBase = null
var _host8: WeaponBase = null
var _ctxs2: Array[DamageContext] = []
var _arc2: ArcSlash = null
var _proj2: ProjectileBase = null
var _field2: OrbitField = null
var _sub_callables := {}                 # 订阅者键 → Callable（EventBus 连接表实取）
var _has_hosts: bool = false

# 当前条目的共享夹具状态（成员直读，lambda 只调成员方法——GDScript 值捕获陷阱）
var _apipe: DamagePipeline = null
var _atargets: Array[Enemy] = []
var _n_cur: int = 16
var _uid_base_cur: int = 9100
var _frame: int = 0
var _ctx_tmp: DamageContext = null
var _hb_eff = null                       # TraitEffect 实例（RefCounted，不 free）
var _hb_tb: TraitBase = null
var _hb_tctx: TraitContext = null
var _sub_cb: Callable
var _sub_r: DamageResult = null
var _tr: DamageResult = null
var _sfx: SfxBank = null
var _parts: ParticleDirector = null
var _last_n: int = 0                     # 最近一次落地账本条数（断言 3）
var _last_settles: int = 0               # 最近一次落地 settles 增量（断言 3）
var _hb_tickets_per_call: float = 0.0    # hb_handle 每次调用入队票据数（BENCHINFO 供 bench_cmp 扣减）
var _disp_pipe: DamagePipeline = null    # dispatch 条目专用（prep/body 直调成员）
var _saved_fast_ov: Variant = null       # burst_land_override 进套件时的值（不存在 = null）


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


func _print_skip(p_item: String, p_reason: String) -> void:
	print("SKIP item=%s %s" % [p_item, p_reason])
	_skip_counts[p_item] = int(_skip_counts.get(p_item, 0)) + 1


func _md5(p_bytes: PackedByteArray) -> String:
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_MD5)
	ctx.update(p_bytes)
	return ctx.finish().hex_encode()


func _ledger_bytes(p_rows: Array) -> PackedByteArray:
	var out := PackedByteArray()
	for r in p_rows:
		if r == null:
			out.append_array(var_to_bytes(null))
			continue
		for f in RESULT_FIELDS:
			out.append_array(var_to_bytes(r.get(f)))
		if r.audit != null:
			out.append_array(var_to_bytes(r.audit.ratio))
			out.append_array(var_to_bytes(r.audit.alarm))
		else:
			out.append_array(var_to_bytes(null))
	return out


func _print_md5(p_item: String, p_a: PackedByteArray, p_b: PackedByteArray) -> void:
	var ma := _md5(p_a)
	var mb := _md5(p_b)
	print("MD5 item=%s a=%s b=%s same=%d" % [p_item, ma, mb, 1 if ma == mb else 0])
	_check("MD5 %s 两遍账本一致" % p_item, ma == mb, "%s / %s" % [ma.left(8), mb.left(8)])


func _print_md5_pair(p_item_a: String, p_item_b: String, p_a: PackedByteArray,
		p_b: PackedByteArray) -> void:
	# 开关两臂对拍：a 臂与 b 臂账本互比，两行各打一次（格式同 F1.2.3）
	var ma := _md5(p_a)
	var mb := _md5(p_b)
	var same: int = 1 if ma == mb else 0
	print("MD5 item=%s a=%s b=%s same=%d" % [p_item_a, ma, mb, same])
	print("MD5 item=%s a=%s b=%s same=%d" % [p_item_b, mb, ma, same])
	_check("MD5 %s/%s 两臂账本一致" % [p_item_a, p_item_b], ma == mb,
		"%s / %s" % [ma.left(8), mb.left(8)])


func _print_bench(p_item: String, p_arm: String, p_unit: String, p_n: int, p_k: int,
		p_st: Dictionary) -> void:
	var line := "BENCH item=%s arm=%s unit=%s n=%d k=%d med=%.2f p10=%.2f p90=%.2f cv=%.2f" % [
		p_item, p_arm, p_unit, p_n, p_k, float(p_st["med"]), float(p_st["p10"]),
		float(p_st["p90"]), float(p_st["cv"])]
	print(line)
	_bench_counts[p_item] = int(_bench_counts.get(p_item, 0)) + 1
	if _re != null and _re.search(line) == null:
		_bench_bad.append(line)


func _stats_of(p_samples: Array[float]) -> Dictionary:
	var s := p_samples.duplicate()
	s.sort()
	var mid := int(s.size() / 2.0)
	var med: float = s[mid]
	if s.size() % 2 == 0:
		med = 0.5 * (s[mid - 1] + s[mid])
	var p10: float = s[mini(int(floor(float(s.size()) * 0.1)), s.size() - 1)]
	var p90: float = s[mini(int(floor(float(s.size()) * 0.9)), s.size() - 1)]
	var mean := 0.0
	for v in s:
		mean += v
	mean /= float(s.size())
	var acc := 0.0
	for v in s:
		acc += (v - mean) * (v - mean)
	var cv := 0.0
	if mean > 0.0:
		cv = sqrt(acc / float(s.size())) / mean * 100.0
	return {"med": med, "p10": p10, "p90": p90, "cv": cv}


func _n_of(p_small: bool) -> int:
	if not _full:
		return N_SMOKE
	return N_SMALL if p_small else N_FULL


# ── 计时骨架（F1.2.2：夹具准备不计时 → 读时钟 → 连续 n 次 → 读时钟；单次 = 整段 ÷ n） ──

func _time_it(p_item: String, p_arm: String, p_unit: String, p_n: int, p_prep: Callable,
		p_body: Callable) -> Dictionary:
	var k := K_FULL if _full else 1
	if _full:
		for i in range(WARMUP):
			p_prep.call()
			p_body.call()
	var samples: Array[float] = []
	for i in range(k):
		p_prep.call()
		var t0 := Time.get_ticks_usec()
		p_body.call()
		samples.append(float(Time.get_ticks_usec() - t0) / float(p_n))
	var st := _stats_of(samples)
	_print_bench(p_item, p_arm, p_unit, p_n, k, st)
	return st


func _time_pair(p_prep_a: Callable, p_prep_b: Callable, p_body: Callable,
		p_n: int) -> Array:
	# 有开关的项两臂同进程 A B A B … 交替（F1.2.2）
	var k := K_FULL if _full else 1
	if _full:
		for i in range(WARMUP):
			p_prep_a.call()
			p_body.call()
			p_prep_b.call()
			p_body.call()
	var sa: Array[float] = []
	var sb: Array[float] = []
	for i in range(k):
		p_prep_a.call()
		var t0 := Time.get_ticks_usec()
		p_body.call()
		sa.append(float(Time.get_ticks_usec() - t0) / float(p_n))
		p_prep_b.call()
		t0 = Time.get_ticks_usec()
		p_body.call()
		sb.append(float(Time.get_ticks_usec() - t0) / float(p_n))
	return [_stats_of(sa), _stats_of(sb)]


# ── 共享 prep / body（全部经成员状态，供 Callable 直调） ──────────────────

func _prep_noop() -> void:
	pass


func _prep_frame() -> void:
	# 批准备：抬帧号 + begin_frame 清幂等缓存、武装战斗态
	_frame += 1
	GameConfig.frame_stamp = _frame
	_apipe.begin_frame(_frame, true)


func _prep_ledger() -> void:
	# 账本对拍轮：帧号与管线 RNG 都回到固定起点——落地结果的 frame_stamp 与
	# dispatch_enq_frame 进账本，两遍同帧才逐位同账本；crit 预掷随种子重放
	_frame = LEDGER_FRAME
	GameConfig.frame_stamp = _frame
	_apipe.set_rng_seed(SEED_PIPE)
	_apipe.begin_frame(_frame, true)
	if _proj2 != null and is_instance_valid(_proj2):
		_proj2._pierce_hits = 0               # ctx.pierce_index 进命中链取值，两遍同起点


func _enqueue_burst_batch() -> void:
	for i in range(_n_cur):
		var t: Enemy = _atargets[i % _atargets.size()]
		_apipe.enqueue_burst(_uid_base_cur + i, t, t.uid, GameConfig.frame_stamp, 50.0,
			GameConst.HIT_IS_AOE_SECONDARY, t.global_position)


func _prep_land() -> void:
	# 落地项批准备：批帧 + 逐条入队（不计时），落地留给计时的 flush_queue
	_prep_frame()
	_enqueue_burst_batch()


func _body_flush() -> void:
	_apipe.flush_queue()


func _body_enq_burst() -> void:
	for i in range(_n_cur):
		var t: Enemy = _atargets[i % _atargets.size()]
		_apipe.enqueue_burst(_uid_base_cur + i, t, t.uid, GameConfig.frame_stamp, 50.0,
			GameConst.HIT_IS_AOE_SECONDARY, t.global_position)


func _body_enq_ctx() -> void:
	for i in range(_n_cur):
		_apipe.resolve(_ctxs2[i], DamagePipeline.SOURCE_ARC_SLASH, false)


func _body_syn() -> void:
	for i in range(_n_cur):
		_apipe._synthetic_deferred(_ctx_tmp)


func _body_hb_handle() -> void:
	for i in range(_n_cur):
		GameConfig.frame_stamp += 1          # 键各不相同（武器 uid, 目标 uid, 帧）
		_hb_eff.handle(_hb_tb, _hb_tctx)


func _body_chain_arc() -> void:
	for i in range(_n_cur):
		GameConfig.frame_stamp += 1
		_arc2._slash_hit(_atargets[i % _atargets.size()], CENTER)


func _body_chain_proj() -> void:
	for i in range(_n_cur):
		GameConfig.frame_stamp += 1
		_proj2._hit_uids.clear()
		_proj2.hits_this_frame.clear()
		_proj2.pierce_left = 99
		_proj2._submit_hit(_atargets[i % _atargets.size()])


func _body_chain_w8() -> void:
	for i in range(_n_cur):
		GameConfig.frame_stamp += 1
		_field2._charge_settle(_atargets[i % _atargets.size()], CENTER, Vector2.RIGHT)


func _body_take_result() -> void:
	for i in range(_n_cur):
		_atargets[i % _atargets.size()].take_result(_tr)


func _body_sub() -> void:
	for i in range(_n_cur):
		_sub_cb.call(_sub_r)


func _body_sfx_play() -> void:
	for i in range(_n_cur):
		_sfx.play(&"hit")


func _body_particles() -> void:
	for i in range(_n_cur):
		_parts.burst(&"burst_default", CENTER, ParticleDirector.PRIORITY_HIT)


func _body_enemy_present() -> void:
	# 64 个真敌各走一次 _tick_presentation（÷64 为单敌单步成本）
	for e in _atargets:
		(e as Enemy)._tick_presentation(1.0 / 60.0)


func _body_separate_one() -> void:
	for i in range(_n_cur):
		_gl._separate_one(_atargets[i % _atargets.size()])


func _prep_sep_reset() -> void:
	# 敌位复位：分离会把重叠推开，批前还原搭场位置，保证每批邻敌重叠量一致
	for i in range(_atargets.size()):
		(_atargets[i] as Enemy).global_position = _sep_pos0[i]


func _prep_drain() -> void:
	# 批前清队列：hb_handle / enq_ctx 每批入队量超过单次冲刷落地帽（4096），计时批不落地
	# 会让票据在队列里滚存——批准备不计时，直接整队丢弃，量的是入队/调用本身
	_prep_frame()
	_apipe.reset_run_queue()


func _drain_all() -> void:
	# 账本轮全量落地（落地帽 4096/次，循环到队空）
	while _apipe.queue_depth() > 0:
		_apipe.flush_queue()


# ── 账本对拍轮（不计时） ────────────────────────────────────────────────

func _ledger_enq_burst() -> PackedByteArray:
	_prep_ledger()
	var rows: Array = []
	for i in range(_n_cur):
		var t: Enemy = _atargets[i % _atargets.size()]
		rows.append(_apipe.enqueue_burst(_uid_base_cur + i, t, t.uid, GameConfig.frame_stamp,
			50.0, GameConst.HIT_IS_AOE_SECONDARY, t.global_position))
	_apipe.reset_run_queue()                 # 账本只收占位——队列残条不留给下一项
	return _ledger_bytes(rows)


func _ledger_enq_ctx() -> PackedByteArray:
	_prep_ledger()
	var rows: Array = []
	for i in range(_n_cur):
		rows.append(_apipe.resolve(_ctxs2[i], DamagePipeline.SOURCE_ARC_SLASH, false))
	_apipe.reset_run_queue()
	return _ledger_bytes(rows)


func _ledger_syn() -> PackedByteArray:
	var rows: Array = []
	for i in range(_n_cur):
		rows.append(_apipe._synthetic_deferred(_ctx_tmp))
	return _ledger_bytes(rows)


func _ledger_land_generic() -> PackedByteArray:
	_prep_ledger()
	_enqueue_burst_batch()
	var s0 := int(_apipe._stats.get("settles", 0))
	_apipe._resolved_queue.clear()           # 只收本轮落地的账本（计时批的旧结果先清）
	_apipe.flush_queue()
	var rows: Array = (_apipe._resolved_queue as Array).duplicate()
	_last_n = rows.size()
	_last_settles = int(_apipe._stats.get("settles", 0)) - s0
	_apipe._resolved_queue.clear()
	return _ledger_bytes(rows)


func _ledger_land_ctx() -> PackedByteArray:
	_prep_ledger()
	for i in range(_n_cur):
		_apipe.resolve(_ctxs2[i], DamagePipeline.SOURCE_ARC_SLASH, false)
	var s0 := int(_apipe._stats.get("settles", 0))
	_apipe._resolved_queue.clear()
	_apipe.flush_queue()
	var rows: Array = (_apipe._resolved_queue as Array).duplicate()
	_last_n = rows.size()
	_last_settles = int(_apipe._stats.get("settles", 0)) - s0
	_apipe._resolved_queue.clear()
	return _ledger_bytes(rows)


func _ledger_hb_handle() -> PackedByteArray:
	_prep_ledger()
	_apipe.reset_run_queue()
	var enq0 := int(_apipe._stats.get("settle_enqueued", 0))
	_body_hb_handle()
	var tickets := int(_apipe._stats.get("settle_enqueued", 0)) - enq0
	_hb_tickets_per_call = float(tickets) / float(_n_cur)
	_drain_all()
	var rows: Array = (_apipe._resolved_queue as Array).duplicate()
	_apipe._resolved_queue.clear()
	return _ledger_bytes(rows)


func _ledger_chain(p_body: Callable) -> PackedByteArray:
	_prep_ledger()
	_apipe.reset_run_queue()
	p_body.call()
	_apipe._resolved_queue.clear()           # 只收本轮链入队 → 落地的账本
	_drain_all()
	var rows: Array = (_apipe._resolved_queue as Array).duplicate()
	_apipe._resolved_queue.clear()
	return _ledger_bytes(rows)


func _ledger_take_result() -> PackedByteArray:
	# 账本 = 每次调用后的 hp 序列；两遍之间恢复搭场 hp
	var hps := PackedFloat64Array()
	for e in _atargets:
		hps.append((e as Enemy).hp)
	var out := PackedByteArray()
	for i in range(_n_cur):
		var e := _atargets[i % _atargets.size()] as Enemy
		e.take_result(_tr)
		out.append_array(var_to_bytes(e.hp))
	for j in range(_atargets.size()):
		(_atargets[j] as Enemy).hp = hps[j]
	return out


# ── 静态变量钉住 / 保存还原 ─────────────────────────────────────────────

func _pin_statics() -> void:
	# 开态（queue_on）+ 落地帽足够大（一批一次 flush 全落地）+ 时间闸关 + 降载档位 0
	DamagePipeline.settle_budget_override = 96
	DamagePipeline.queue_override = -1
	DamagePipeline.landing_cap_override = 4096
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.time_gate_override = 0
	DamagePipeline.time_gate_factor = 1.0
	DamagePipeline.flush_deadline_us = 11000
	DamagePipeline.land_probe = false
	PerfGovernor.load_tier_override = 0
	PerfGovernor.mode_override = -1
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	GameConfig.mobile_override = -1


func _saved_statics() -> void:
	var dps: GDScript = load(PIPELINE_PATH)
	_saved_fast_ov = dps.get("burst_land_override")
	_saved = {
		"budget": DamagePipeline.settle_budget_override,
		"qov": dps.get("queue_override"),
		"cap": DamagePipeline.landing_cap_override,
		"stale": DamagePipeline.stale_force_cap,
		"tg": DamagePipeline.time_gate_override,
		"tgf": DamagePipeline.time_gate_factor,
		"dl": DamagePipeline.flush_deadline_us,
		"lp": DamagePipeline.land_probe,
		"tier": PerfGovernor.load_tier_override,
		"mode": PerfGovernor.mode_override,
		"boost": PerfGovernor.boost_override,
		"deep": PerfGovernor.deep_override,
		"mob": GameConfig.mobile_override,
	}


func _restore_statics() -> void:
	DamagePipeline.settle_budget_override = int(_saved["budget"])
	DamagePipeline.landing_cap_override = int(_saved["cap"])
	DamagePipeline.stale_force_cap = int(_saved["stale"])
	DamagePipeline.time_gate_override = int(_saved["tg"])
	DamagePipeline.time_gate_factor = float(_saved["tgf"])
	DamagePipeline.flush_deadline_us = int(_saved["dl"])
	DamagePipeline.land_probe = bool(_saved["lp"])
	PerfGovernor.load_tier_override = int(_saved["tier"])
	PerfGovernor.mode_override = int(_saved["mode"])
	PerfGovernor.boost_override = int(_saved["boost"])
	PerfGovernor.deep_override = int(_saved["deep"])
	GameConfig.mobile_override = int(_saved["mob"])
	var dps: GDScript = load(PIPELINE_PATH)
	if dps.get("queue_override") != null:
		dps.set("queue_override", _saved["qov"])
	if _saved_fast_ov != null:
		dps.set("burst_land_override", _saved_fast_ov)


# ── 夹具 1：桩目标世界（qa_r301_m1_landing D 组同款） ────────────────────

func _build_stub_world() -> void:
	_teardown_stub_world()
	_pipe1 = DamagePipeline.new()
	_pipe1.set_rng_seed(SEED_PIPE)
	_grid1 = SpaceGrid.new()
	_grid1.configure(Vector2(720.0, 1280.0), 192.0)
	for i in range(8):
		var t := StubTarget.new()
		t.uid = 5200 + i
		t.hitbox_r = 12.0
		t.hp = 1.0e9
		t.max_hp = 1.0e9
		var ang := 2.399963 * float(i)
		t.position = CENTER + Vector2(cos(ang), sin(ang)) * (38.0 * sqrt(float(i) / 8.0))
		tree.root.add_child(t)
		_targets1.append(t)
		_nodes1.append(t)
	_grid1.rebuild(_nodes1)
	_w1 = OrbitWeapon.new()
	_w1.setup(load(W9_PATH), null, {"pipeline": _pipe1, "enemy_grid": _grid1})


func _teardown_stub_world() -> void:
	for t in _targets1:
		if is_instance_valid(t):
			t.free()
	_targets1.clear()
	_nodes1.clear()
	_grid1 = null                            # SpaceGrid 是 RefCounted——不能 free
	if is_instance_valid(_w1):
		_w1.free()
	_w1 = null
	_pipe1 = null


# ── 夹具 2：真敌世界（simtrim _boot 同款精简） ───────────────────────────

func _boot_real_fixture() -> void:
	_main2 = (load(MAIN_SCENE) as PackedScene).instantiate()
	tree.root.add_child(_main2)
	await tree.process_frame
	await tree.process_frame
	_gl = null
	for c in tree.root.get_children():
		if c is GameLoop:
			_gl = c
			break
	if _gl == null:
		return
	_gl.state = GameConst.GameStatus.MENU
	PerfGovernor.set_process(false)
	DebugStats.set_process(false)
	_freeze_tree(_gl)
	for i in range(_gl.player.weapon_slots.size()):
		var w: Node = _gl.player.weapon_slots[i]
		if w != null and is_instance_valid(w):
			w.queue_free()
		_gl.player.weapon_slots[i] = null
	_gl.player.input_enabled = false
	_gl.player.global_position = Vector2(360.0, 1000.0)
	_gl.wave_director.advance_blocked = true


func _freeze_tree(p_root: Node) -> void:
	p_root.set_process(false)
	p_root.set_physics_process(false)
	for c in p_root.get_children():
		_freeze_tree(c)


func _spawn_real_enemies() -> bool:
	var pool := _gl.pools[&"enemy"] as EnemyPool
	if pool == null or _gl.enemy_grid == null:
		return false
	var pool_host: Node = pool.bucket_host
	for i in range(64):
		var d := EnemyData.new()
		d.id = StringName("F1bench%02d" % i)
		d.display_name = "F1 微基准敌 %d" % i
		d.behavior = GameConst.EnemyBehavior.CHASE
		d.hp_base = 1.0e9
		d.spd_base = 0.0
		d.dmg_base = 0.0
		d.exp_base = 1.0
		d.hitbox_r = 14.0
		d.resist = [0.0, 0.0, 0.0, 0.0]
		if i < 8:
			d.resist = [0.3, 0.2, 0.3, 0.2]      # 元素抗性敌
		elif i < 12:
			d.elem_immune = 1 << GameConst.Element.KIN   # KIN 免疫敌
		var e := pool.acquire() as Enemy
		if e == null:
			return false
		e.bucket_host = pool_host
		e.spawn(d, 1, GameConst.TAG_ELITE if (i >= 12 and i < 16) else 0)
		e._fade_left = 0.0
		e.modulate.a = 1.0
		var row := int(float(i) / 8.0)
		var col := i % 8
		e.global_position = CENTER + Vector2(float(col) * 20.0 - 70.0, float(row) * 20.0 - 70.0)
		e.ip_birth_snap()
		e._sync_visual()
		_gl.spawner.active.append(e)
		_gl.enemy_grid.insert(e, e.hitbox_r)
		_enemies2.append(e)
		_sep_pos0.append(e.global_position)
	return true


func _build_hosts() -> bool:
	if _gl.registry == null or _gl.player == null:
		return false
	var wd9: WeaponData = _gl.registry.get_weapon(&"W9_arc_slash")
	var wd8: WeaponData = _gl.registry.get_weapon(&"W8_orbit_field")
	if wd9 == null or wd8 == null:
		return false
	_host9 = _gl.player._instantiate_weapon(wd9)
	if _host9 != null:
		_host9.setup(wd9, _gl.player, _gl.player._deps)
	_host8 = _gl.player._instantiate_weapon(wd8)
	if _host8 != null:
		_host8.setup(wd8, _gl.player, _gl.player._deps)
	return _host9 != null and _host8 != null


func _collect_subs() -> void:
	for c in EventBus.damage_resolved.get_connections():
		var cb: Callable = c["callable"]
		var obj: Object = cb.get_object()
		if obj == null or not is_instance_valid(obj):
			continue
		if obj is GameFeelDirector:
			_sub_callables["gamefeel"] = cb
		elif obj is RelicHandler:
			_sub_callables["relic"] = cb
		elif obj is HUD:
			_sub_callables["hud"] = cb
		elif obj is PopupManager:
			_sub_callables["popup"] = cb
		elif obj is GameLoop:
			_sub_callables["sfx"] = cb


func _teardown_real_fixture() -> void:
	if _gl != null:
		var pool := _gl._projectile_pool as ProjectilePool
		if pool != null:
			for pb in pool.active_projectiles().duplicate():
				if is_instance_valid(pb):
					pool.release(pb)
		var epool := _gl.pools[&"enemy"] as EnemyPool
		for e in _gl.spawner.active.duplicate():
			if is_instance_valid(e):
				(e as Enemy).dead = true
				if epool != null:
					epool.release(e)
		_gl.spawner.active.clear()
		_gl.wave_director.advance_blocked = false
	for h in [_host9, _host8]:
		if h != null and is_instance_valid(h):
			h.free()
	_host9 = null
	_host8 = null
	if _main2 != null and is_instance_valid(_main2):
		_main2.queue_free()
	_main2 = null
	_gl = null
	await tree.process_frame


# ── 条目实现 ─────────────────────────────────────────────────────────────

func _run_stub_fixture() -> void:
	print("BENCHFIX fixture=stub 桩目标夹具：8 StubTarget + SpaceGrid + OrbitWeapon(W9) + HitBurst")
	_build_stub_world()
	_bench_enq_burst(1)
	_bench_land_pair(1)
	_bench_synthetic_deferred()
	_bench_hb_handle(1)
	_teardown_stub_world()
	_targets1.clear()


func _bench_enq_burst(p_fixture: int) -> void:
	_apipe = _pipe1 if p_fixture == 1 else (_gl.pipeline as DamagePipeline)
	_atargets = _targets1 if p_fixture == 1 else _enemies2
	_n_cur = _n_of(false)
	_uid_base_cur = 9100
	_time_it("enq_burst", "base", "us", _n_cur, _prep_drain, _body_enq_burst)
	var a := _ledger_enq_burst()
	var b := _ledger_enq_burst()
	_print_md5("enq_burst", a, b)


func _bench_land_pair(p_fixture: int) -> void:
	_apipe = _pipe1 if p_fixture == 1 else (_gl.pipeline as DamagePipeline)
	_atargets = _targets1 if p_fixture == 1 else _enemies2
	_n_cur = _n_of(false)
	var dps: GDScript = load(PIPELINE_PATH)
	var has_fast: bool = dps.get("burst_land_override") != null
	if not has_fast:
		# B1 未落地：只有通用落地路径（arm=off）；fast / probe 打 SKIP，不算失败
		_uid_base_cur = 9300
		_time_it("land_burst_generic", "off", "us", _n_cur, _prep_land, _body_flush)
		_ledger_land_generic()
		_check("land_burst_generic 夹具%d 账本条数=入队条数 且 settles 增量=条数" % p_fixture,
			_last_n == _n_cur and _last_settles == _n_cur,
			"n=%d settles=%d" % [_last_n, _last_settles])
		var la := _ledger_land_generic()
		var lb := _ledger_land_generic()
		_print_md5("land_burst_generic", la, lb)
		_print_skip("land_burst_fast", "缺 DamagePipeline 静态变量 burst_land_override（B1 提供）")
		if p_fixture == 2:
			_print_skip("land_burst_fast_probe", "同 land_burst_fast：缺 burst_land_override")
		return
	_uid_base_cur = 9300 + p_fixture * 1000
	var pair: Array = _time_pair(_prep_land_off, _prep_land_on, _body_flush, _n_cur)
	var k := K_FULL if _full else 1
	_print_bench("land_burst_generic", "off", "us", _n_cur, k, pair[0])
	_print_bench("land_burst_fast", "on", "us", _n_cur, k, pair[1])
	dps.set("burst_land_override", 0)
	var la2 := _ledger_land_generic()
	_check("land_burst_generic 夹具%d 账本条数=入队条数 且 settles 增量=条数" % p_fixture,
		_last_n == _n_cur and _last_settles == _n_cur,
		"n=%d settles=%d" % [_last_n, _last_settles])
	dps.set("burst_land_override", 1)
	var lb2 := _ledger_land_generic()
	_check("land_burst_fast 夹具%d 账本条数=入队条数 且 settles 增量=条数" % p_fixture,
		_last_n == _n_cur and _last_settles == _n_cur,
		"n=%d settles=%d" % [_last_n, _last_settles])
	_print_md5_pair("land_burst_generic", "land_burst_fast", la2, lb2)
	if p_fixture == 2:
		_bench_land_fast_probe()


func _prep_land_off() -> void:
	(load(PIPELINE_PATH) as GDScript).set("burst_land_override", 0)
	_prep_land()


func _prep_land_on() -> void:
	(load(PIPELINE_PATH) as GDScript).set("burst_land_override", 1)
	_prep_land()


func _bench_land_fast_probe() -> void:
	# land_probe=true 的 fast 臂：给与逐步导出（l_all ÷ l_n）的吻合检查用，不进 MD5
	var dps: GDScript = load(PIPELINE_PATH)
	dps.set("burst_land_override", 1)
	DamagePipeline.land_probe = true
	_uid_base_cur = 9350
	_time_it("land_burst_fast_probe", "on", "us", _n_cur, _prep_land, _body_flush)
	DamagePipeline.land_probe = false
	dps.set("burst_land_override", 0)


func _bench_synthetic_deferred() -> void:
	_apipe = _pipe1
	if not _apipe.has_method(&"_synthetic_deferred"):
		_print_skip("synthetic_deferred", "缺 DamagePipeline._synthetic_deferred")
		return
	_n_cur = _n_of(true)
	_ctx_tmp = DamageContext.make()
	_ctx_tmp.source_uid = 5300
	_ctx_tmp.target_uid = 5200
	_ctx_tmp.frame_stamp = 1
	_ctx_tmp.pos = CENTER
	_ctx_tmp.base_atk = 50.0
	_ctx_tmp.element = GameConst.Element.KIN
	_time_it("synthetic_deferred", "base", "us", _n_cur, _prep_noop, _body_syn)
	var a := _ledger_syn()
	var b := _ledger_syn()
	_print_md5("synthetic_deferred", a, b)
	_ctx_tmp = null


func _bench_hb_handle(p_fixture: int) -> void:
	if p_fixture == 2 and not _has_hosts:
		_print_skip("hb_handle", "真武宿主搭建失败（W9/W8 registry 缺失）")
		return
	_apipe = _pipe1 if p_fixture == 1 else (_gl.pipeline as DamagePipeline)
	_atargets = _targets1 if p_fixture == 1 else _enemies2
	_n_cur = _n_of(false)
	var host: WeaponBase = _w1 if p_fixture == 1 else _host9
	var eff = HitBurst.new()
	var tb := TraitBase.new()
	var td := TraitData.new()
	td.value = 0.35
	td.params = {"radius": 80.0}
	tb.data = td
	tb.layers = 1
	var tctx := TraitContext.new()
	tctx.event = GameConst.TraitEvent.ON_HIT
	tctx.weapon = host
	tctx.target = _atargets[0]
	tctx.damage_ctx = host.build_damage_context(_atargets[0])
	_hb_eff = eff
	_hb_tb = tb
	_hb_tctx = tctx
	_time_it("hb_handle", "base", "us", _n_cur, _prep_drain, _body_hb_handle)
	_ledger_hb_handle()
	print("BENCHINFO item=hb_handle fixture=%d tickets_per_call=%.2f" % [p_fixture,
		_hb_tickets_per_call])
	var a := _ledger_hb_handle()
	var b := _ledger_hb_handle()
	_print_md5("hb_handle", a, b)
	_hb_eff = null
	_hb_tb = null
	_hb_tctx = null


func _bench_enq_ctx() -> void:
	if not _has_hosts:
		_print_skip("enq_ctx", "缺真武宿主（build_damage_context 需要）")
		return
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(true)
	_build_ctxs(_n_cur)
	_time_it("enq_ctx", "base", "us", _n_cur, _prep_drain, _body_enq_ctx)
	var a := _ledger_enq_ctx()
	var b := _ledger_enq_ctx()
	_print_md5("enq_ctx", a, b)


func _build_ctxs(p_n: int) -> void:
	# 预建 p_n 个上下文（build_damage_context），帧号各异 → 每批内幂等键各不相同
	_ctxs2.clear()
	for i in range(p_n):
		var c := _host9.build_damage_context(_enemies2[i % _enemies2.size()])
		c.frame_stamp = 50000 + i
		_ctxs2.append(c)


func _bench_land_ctx() -> void:
	if not _has_hosts:
		_print_skip("land_ctx", "缺真武宿主（build_damage_context 需要）")
		return
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(false)
	_build_ctxs(_n_cur)
	_time_it("land_ctx", "base", "us", _n_cur, _prep_land_ctx, _body_flush)
	_ledger_land_ctx()
	_check("land_ctx 账本条数=入队条数 且 settles 增量=条数",
		_last_n == _n_cur and _last_settles == _n_cur,
		"n=%d settles=%d" % [_last_n, _last_settles])
	var a := _ledger_land_ctx()
	var b := _ledger_land_ctx()
	_print_md5("land_ctx", a, b)


func _prep_land_ctx() -> void:
	# 批准备：批帧 + 逐条上下文入队（不计时），落地留给计时的 flush_queue
	_prep_frame()
	for i in range(_n_cur):
		_apipe.resolve(_ctxs2[i], DamagePipeline.SOURCE_ARC_SLASH, false)


func _bench_take_result() -> void:
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(true)
	_tr = DamageResult.new()
	_tr.final_value = 50.0
	_tr.pos = CENTER
	_tr.popup_style = GameConst.PopupStyle.NORMAL
	_time_it("take_result", "base", "us", _n_cur, _prep_noop, _body_take_result)
	var a := _ledger_take_result()
	var b := _ledger_take_result()
	_print_md5("take_result", a, b)
	_tr = null


func _bench_mem_pending_ticket() -> void:
	# 入队 4096 张票据前后 MEMORY_STATIC 之差 ÷ 4096（unit=b；一次性测量，k=1）
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = 4096
	_uid_base_cur = 9700
	_prep_frame()
	var m0 := Performance.get_monitor(Performance.MEMORY_STATIC)
	_body_enq_burst()
	var per := float(Performance.get_monitor(Performance.MEMORY_STATIC) - m0) / float(_n_cur)
	_apipe.reset_run_queue()
	_print_bench("mem_pending_ticket", "base", "b", _n_cur, 1,
		{"med": per, "p10": per, "p90": per, "cv": 0.0})


func _bench_emit_only() -> void:
	# 事先断开 damage_resolved 全部连接（按连接序断、按原序复接——订阅次序不变），量完恢复
	var n := _n_of(true)
	var er := DamageResult.new()
	er.final_value = 10.0
	er.pos = CENTER
	er.feel_level = GameConst.FeelLevel.HIT
	er.popup_style = GameConst.PopupStyle.NORMAL
	var saved: Array[Callable] = []
	for c in EventBus.damage_resolved.get_connections():
		var cb: Callable = c["callable"]
		var obj: Object = cb.get_object()
		if obj != null and is_instance_valid(obj):
			saved.append(cb)
	for cb in saved:
		EventBus.damage_resolved.disconnect(cb)
	_n_cur = n
	_sub_cb = Callable(EventBus, "emit_damage_resolved")
	_sub_r = er
	_time_it("emit_only", "base", "us", n, _prep_noop, _body_sub)
	for cb in saved:
		EventBus.damage_resolved.connect(cb)


func _bench_dispatch() -> void:
	_apipe = _gl.pipeline as DamagePipeline
	_disp_pipe = _apipe
	_prep_dispatch()
	_time_it("dispatch_frame_96", "base", "us", 96, _prep_dispatch, _body_dispatch)
	# 断言 4（不计时复核批）：派发后 _resolved_queue 空、派发计数增量 = 96
	_prep_dispatch()
	var c0 := EventBus.get_dispatch_count(&"damage_resolved")
	_body_dispatch()
	var c1 := EventBus.get_dispatch_count(&"damage_resolved")
	_check("dispatch_frame_96 后 _resolved_queue 空且派发计数 +96",
		_disp_pipe._resolved_queue.is_empty() and c1 - c0 == 96,
		"余=%d Δcnt=%d" % [_disp_pipe._resolved_queue.size(), c1 - c0])
	_disp_pipe = null


func _prep_dispatch() -> void:
	_frame += 1
	GameConfig.frame_stamp = _frame
	_disp_pipe.begin_frame(_frame, true)
	_disp_pipe._resolved_queue.clear()
	for i in range(96):
		var r := DamageResult.new()
		r.final_value = float(i) + 1.0
		r.source_uid = 1
		r.target_uid = 8000 + i
		r.frame_stamp = _frame
		r.dispatch_enq_frame = _frame       # 派发过期守卫按入派发队帧算年龄——同帧零龄
		r.pos = CENTER
		r.feel_level = GameConst.FeelLevel.HIT
		r.popup_style = GameConst.PopupStyle.NORMAL
		_disp_pipe._resolved_queue.append(r)


func _body_dispatch() -> void:
	_disp_pipe.dispatch_resolved_frame()


func _bench_subs() -> void:
	_n_cur = _n_of(true)
	var r := DamageResult.new()
	r.final_value = 10.0
	r.pos = CENTER
	r.feel_level = GameConst.FeelLevel.HIT
	r.popup_style = GameConst.PopupStyle.NORMAL
	r.target_uid = 7700
	_sub_r = r
	_bench_sub_one("sub_gamefeel", "gamefeel", "on_damage_resolved")
	_bench_sub_one("sub_popup", "popup", "on_damage_resolved")
	_bench_sub_one("sub_hud", "hud", "_on_damage_resolved")
	_bench_sub_one("sub_relic", "relic", "_on_damage_resolved")
	_bench_sub_one("sub_sfx", "sfx", "game_loop 派发音效 lambda")


func _bench_sub_one(p_item: String, p_key: String, p_what: String) -> void:
	if not _sub_callables.has(p_key):
		_print_skip(p_item, "EventBus.damage_resolved 连接里找不到 %s 订阅者" % p_what)
		return
	_sub_cb = _sub_callables[p_key]
	_time_it(p_item, "base", "us", _n_cur, _prep_noop, _body_sub)


func _bench_sfx_play() -> void:
	if _gl.sfx == null:
		_print_skip("sfx_play", "GameLoop.sfx 未建")
		return
	_sfx = _gl.sfx
	_n_cur = _n_of(true)
	_time_it("sfx_play", "base", "us", _n_cur, _prep_noop, _body_sfx_play)
	_sfx = null


func _bench_particles_burst() -> void:
	var gf := _gl.game_feel
	if gf == null or gf.particles == null:
		_print_skip("particles_burst", "GameFeelDirector.particles 未建")
		return
	_parts = gf.particles
	_n_cur = _n_of(true)
	_time_it("particles_burst", "base", "us", _n_cur, _prep_noop, _body_particles)
	_parts = null


func _bench_chain_arc() -> void:
	if not _has_hosts:
		_print_skip("chain_arc", "缺真武宿主（W9 registry 缺失）")
		return
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(false)
	_arc2 = ArcSlash.new()
	_arc2.weapon = _host9
	_arc2.enemy_grid = _gl.enemy_grid
	_time_it("chain_arc", "base", "us", _n_cur, _prep_drain, _body_chain_arc)
	var a := _ledger_chain(_body_chain_arc)
	var b := _ledger_chain(_body_chain_arc)
	_print_md5("chain_arc", a, b)
	if is_instance_valid(_arc2):
		_arc2.free()
	_arc2 = null


func _bench_chain_proj() -> void:
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(false)
	_proj2 = _spawn_bench_proj()
	if _proj2 == null:
		_print_skip("chain_proj", "弹池获取失败")
		return
	_time_it("chain_proj", "base", "us", _n_cur, _prep_drain, _body_chain_proj)
	var a := _ledger_chain(_body_chain_proj)
	var b := _ledger_chain(_body_chain_proj)
	_print_md5("chain_proj", a, b)
	if is_instance_valid(_proj2):
		(_gl._projectile_pool as ProjectilePool).release(_proj2)
	_proj2 = null


func _spawn_bench_proj() -> ProjectileBase:
	var pool := _gl._projectile_pool as ProjectilePool
	var pb := pool.acquire() as ProjectileBase
	if pb == null:
		return null
	pb.damage_pipeline = _gl.pipeline
	pb.enemy_grid = _gl.enemy_grid
	pb.pool = pool
	pb.elemental = _gl.elemental
	pb.spawn({
		"velocity": Vector2.UP * 120.0, "lifetime": 60.0, "pierce": 99, "bounces": 0,
		"hitbox_radius": 6.0, "element": GameConst.Element.KIN, "attach_value": 0.0,
		"weapon_uid": 0, "team": 0,
		"panel_snapshot": {"base_atk": 20.0, "crit_rate": 0.0, "crit_mult": 2.0,
			"flat_bonus": 0.0, "add_entries": []},
		"position": CENTER,
	})
	return pb


func _bench_chain_w8() -> void:
	if not _has_hosts:
		_print_skip("chain_w8", "缺真武宿主（W8 registry 缺失）")
		return
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(false)
	_field2 = OrbitField.new()
	_field2.weapon = _host8
	_field2.knockback = 0.0
	OrbitField.charge_settle_direct = 0     # 链尾走入队（与 A1 扣法减数 enq_ctx 同型）
	_time_it("chain_w8", "base", "us", _n_cur, _prep_drain, _body_chain_w8)
	var a := _ledger_chain(_body_chain_w8)
	var b := _ledger_chain(_body_chain_w8)
	_print_md5("chain_w8", a, b)
	OrbitField.charge_settle_direct = 1
	if is_instance_valid(_field2):
		_field2.free()
	_field2 = null


func _bench_enemy_present() -> void:
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_time_it("enemy_present", "base", "us", 64, _prep_noop, _body_enemy_present)


func _bench_separate_one() -> void:
	_apipe = _gl.pipeline as DamagePipeline
	_atargets = _enemies2
	_n_cur = _n_of(false)
	_time_it("separate_one", "base", "us", _n_cur, _prep_sep_reset, _body_separate_one)


func _run_real_fixture() -> void:
	print("BENCHFIX fixture=real 真敌夹具：simtrim _boot 同款 + 64 个程序生成 CHASE 敌（hp 1e9；8 抗性 / 4 KIN 免疫 / 4 精英，间距 20px）")
	if not (_gl.pipeline is DamagePipeline):
		print("SKIP fixture=real 管线为透传桩（IF_USE_PIPELINE_STUB / debug_use_pipeline_stub）")
		for it in REAL_ITEMS:
			_print_skip(it, "管线为透传桩，无真件入队/落地路径")
		return
	if not _spawn_real_enemies():
		for it in REAL_ITEMS:
			_print_skip(it, "真敌夹具搭建失败（敌人池/网格缺失）")
		return
	_has_hosts = _build_hosts()
	_collect_subs()
	_bench_enq_burst(2)
	_bench_enq_ctx()
	_bench_land_pair(2)
	_bench_land_ctx()
	_bench_take_result()
	_bench_mem_pending_ticket()
	_bench_emit_only()
	_bench_dispatch()
	_bench_subs()
	_bench_sfx_play()
	_bench_particles_burst()
	_bench_chain_arc()
	_bench_chain_proj()
	_bench_chain_w8()
	_bench_hb_handle(2)
	_bench_enemy_present()
	_bench_separate_one()


func _final_checks() -> void:
	_check("BENCH 行全部匹配冻结格式", _bench_bad.is_empty(),
		"首条不合行：%s" % (_bench_bad[0] if not _bench_bad.is_empty() else ""))
	for item in EXPECTED_BENCH:
		var cnt := int(_bench_counts.get(item, 0))
		var skp := int(_skip_counts.get(item, 0))
		var want := int(EXPECTED_BENCH[item])
		if cnt == want or (skp > 0 and cnt < want):
			continue
		_check("项 %s BENCH 行数对账（应 %d 实 %d，SKIP %d）" % [item, want, cnt, skp],
			false, "")


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_full = OS.get_environment("R302_BENCH_FULL") == "1"
	_re = RegEx.new()
	_re.compile(BENCH_RE)
	_saved_statics()
	_pin_statics()
	print("══════════ R302-F1 微基准 · %s ════════" % ("完整计时" if _full else "冒烟"))
	_run_stub_fixture()
	await _boot_real_fixture()
	if _gl != null:
		_run_real_fixture()
		await _teardown_real_fixture()
	else:
		print("SKIP fixture=real 主场景启动失败（GameLoop 未找到）——真敌条目全部跳过")
		for it in REAL_ITEMS:
			_skip_counts[it] = int(_skip_counts.get(it, 0)) + 1
	_restore_statics()
	_final_checks()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 详情：%s" % f)
