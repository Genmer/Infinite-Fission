# tests/qa_r302_m4_agg_cases.gd —— R302 M4 P6 乘区聚合对拍正式套件用例体（入口运行时加载）。
# 参考实现 = RefAgg 类：取自 git 30bf576（本批改前检查点）的
# scripts/core/damage/modifier_stack.gd `_aggregate_mults_dict` 整函数逐行照抄
#（比较器带 float()/int() 包装、无 sort_rows.size() > 1 守卫），外加 aggregate_mults
# 入口的空池早返复刻（empty_pool_fast 默认开的行为）；audit 恒 null，审计分支照抄。
# 随机乘区池输入：池数 1~12、每池 1~3 条目、同池同 source_uid 重复、uid 0 线性合并、
# 单区钳截断（cap_pool）、merged_M 完全相同 / 相差 1e-7 / 相差 1e-5 的并列组合、
# 名额截断（cap_mul_count ∈ {8,3,12}）与整体钳（cap_prod ∈ {8.0, 2.0, 50.0}）生效的输入。
# 比较器对拍：改前（带包装）/ 改后（照产品抄）对同一份行数组各排一次，断言排列相同；
# 输入含 is_equal_approx 不满足传递性的三元组（1.0 / 1.0+9e-6 / 1.0+1.8e-5）与非对称对
#（is_equal_approx 由首参定容差：1.0 与 1.0+1.0005e-5 单向近似）。
extends RefCounted

const CASES_PER_SEED := 1000

const EXPECTED_CASES := 9                    # P1 + A2 + B2 + C3 + Z1 自身（Z2 在守卫之后，同 arms 口径）

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_typed: bool = false
var _completed := false


class RefAgg extends RefCounted:
	# 改前参考实现（git 30bf576:scripts/core/damage/modifier_stack.gd 的
	# _aggregate_mults_dict 整函数照抄 + 空池早返入口复刻；audit 恒 null）
	var mult_pools: Dictionary = {}
	var resolved_mults: Array = []
	var product_clamped: float = 1.0

	func aggregate_mults(p_entries: Array, cap_mul_count: int, cap_prod: float) -> void:
		# 空池早返复刻（empty_pool_fast 默认开：仅在池空时早退）
		if p_entries.is_empty() and mult_pools.is_empty():
			resolved_mults.clear()
			product_clamped = minf(1.0, cap_prod)
			return
		_aggregate_mults_dict(p_entries, cap_mul_count, cap_prod)

	func _aggregate_mults_dict(entries: Array, cap_mul_count: int, cap_prod: float) -> void:
		var grouped: Dictionary = {}          # pool_id -> {source_uid -> 合并贡献}
		var caps_seen: Dictionary = {}        # pool_id -> 区内最大 cap_pool
		var pool_priority: Dictionary = {}    # pool_id -> 区内最大 priority（决胜破序键）
		for e: Dictionary in entries:
			var pid: StringName = e.get("pool_id", &"")
			if not grouped.has(pid):
				grouped[pid] = {}
			var by_source: Dictionary = grouped[pid]
			var uid := int(e.get("source_uid", 0))
			var contrib := float(e.get("contrib", 0.0))
			if uid == 0:
				by_source[uid] = float(by_source.get(uid, 0.0)) + contrib
			elif by_source.has(uid):
				if contrib > float(by_source[uid]):
					by_source[uid] = contrib
			else:
				by_source[uid] = contrib
			caps_seen[pid] = maxf(float(caps_seen.get(pid, 0.0)), float(e.get("cap_pool", 0.0)))
			pool_priority[pid] = maxi(int(pool_priority.get(pid, 0)), int(e.get("priority", 0)))
		for pid in grouped:
			var by_source: Dictionary = grouped[pid]
			var agg := 0.0
			for uid in by_source:
				agg += float(by_source[uid])
			var cap_p := float(caps_seen.get(pid, 0.0))
			if cap_p > 0.0 and agg > cap_p:
				agg = cap_p
			mult_pools[pid] = {"contrib_sum": agg, "cap_pool": cap_p, "merged_M": 1.0 + agg}
		var sort_rows: Array = []
		for pid in mult_pools:
			var info: Dictionary = mult_pools[pid]
			sort_rows.append([float(info["merged_M"]), int(pool_priority.get(pid, 0)), pid])
		sort_rows.sort_custom(func(a, b) -> bool:
			if not is_equal_approx(float(a[0]), float(b[0])):
				return float(a[0]) > float(b[0])
			if int(a[1]) != int(b[1]):
				return int(a[1]) > int(b[1])
			return String(a[2]) < String(b[2])
		)
		resolved_mults.clear()
		for row in sort_rows:
			var pid: StringName = row[2]
			var info: Dictionary = mult_pools[pid]
			if resolved_mults.size() < maxi(cap_mul_count, 0):
				resolved_mults.append({"pool_id": pid, "agg": float(info["contrib_sum"]), "M": float(info["merged_M"])})
		var raw_product := 1.0
		for m in resolved_mults:
			raw_product *= float((m as Dictionary)["M"])
		product_clamped = minf(raw_product, cap_prod)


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
		_failures.append("%s（%s）" % [p_name, p_detail])
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved_typed = ModifierStack.AGG_TYPED
	ModifierStack.AGG_TYPED = false                 # 本套件只对拍字典路径
	_p_defaults()
	_a_fuzz()
	_b_comparator()
	_c_row_edges()
	ModifierStack.AGG_TYPED = _saved_typed
	_z_guard()
	print("────────────────────────────────────────")
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  FAIL 项：%s" % f)
	_completed = true


func _p_defaults() -> void:
	print("── P 前置 ──")
	_check("P 进套件时 AGG_TYPED 缺省关（本套件走字典路径）、empty_pool_fast 缺省开",
		not ModifierStack.AGG_TYPED and ModifierStack.empty_pool_fast,
		"typed=%s fast=%s" % [str(ModifierStack.AGG_TYPED), str(ModifierStack.empty_pool_fast)])


# ── 乘区池输入生成 ────────────────────────────────────────────────
func _gen_entries(p_rng: RandomNumberGenerator, p_stats: Dictionary) -> Array:
	var n_pools := p_rng.randi_range(1, 12)
	var ids: Array = []
	for j in n_pools:
		ids.append(StringName("P%02d" % j))
	var entries: Array = []
	var pool0_rows: Array = []            # 池 0 的条目（并列 / 近并列工程用）
	var dup_pool := n_pools >= 2 and p_rng.randi_range(0, 1) == 0
	var near_pool := n_pools >= 2 and not dup_pool and p_rng.randi_range(0, 3) == 0
	var near_add: float = [1.0e-7, -1.0e-7, 1.0e-5, -1.0e-5, 2.0e-5][p_rng.randi_range(0, 4)]
	for pi in n_pools:
		if pi == 1 and dup_pool:
			# 池 1 条目逐字段复制池 0（同值不同 pool_id）→ 两池 merged_M 逐位同（并列组）
			for e0 in pool0_rows:
				var c: Dictionary = (e0 as Dictionary).duplicate()
				c["pool_id"] = ids[1]
				entries.append(c)
			p_stats["dup_pool_cases"] += 1
			continue
		var n_ent := p_rng.randi_range(1, 3)
		for ei in n_ent:
			var uid := 0 if p_rng.randi_range(0, 9) < 4 else p_rng.randi_range(1, 4)
			var big := p_rng.randi_range(0, 9) >= 8
			var base: float = p_rng.randf_range(1.0, 5.0) if big else p_rng.randf_range(0.05, 0.7)
			var capped := p_rng.randi_range(0, 19) >= 13
			var cap_pool: float = p_rng.randf_range(0.3, 2.5) if capped else 0.0
			var prio := p_rng.randi_range(0, 3)
			if pi == 1 and ei == 0 and near_pool:
				base += near_add
			var row := {"pool_id": ids[pi], "source_uid": uid, "contrib": base,
				"cap_pool": cap_pool, "priority": prio}
			entries.append(row)
			if pi == 0:
				pool0_rows.append(row)
	return entries


func _run_one(p_entries: Array, p_capk: int, p_capp: float) -> Dictionary:
	var ms := ModifierStack.new()
	var typed: Array[Dictionary] = []
	typed.assign(p_entries)
	ms.aggregate_mults(typed, p_capk, p_capp)
	var ref := RefAgg.new()
	ref.aggregate_mults(p_entries, p_capk, p_capp)
	# 引用计数管理：栈件与参考实现都不逃逸，出参收齐后随作用域释放（RefCounted 不调 free）
	return {"resolved": ms.resolved_mults, "prod": ms.product_clamped,
		"ref_resolved": ref.resolved_mults, "ref_prod": ref.product_clamped}


func _fuzz_seed(p_seed: int, p_stats: Dictionary) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = p_seed
	for i in CASES_PER_SEED:
		var entries := _gen_entries(rng, p_stats)
		var capk: int = [8, 3, 12][rng.randi_range(0, 2)]
		var capp: float = [8.0, 2.0, 50.0][rng.randi_range(0, 2)]
		var r := _run_one(entries, capk, capp)
		if r["resolved"] != r["ref_resolved"] or r["prod"] != r["ref_prod"]:
			if p_stats["first_bad"] == "":
				p_stats["first_bad"] = "seed=%d 例=%d capk=%d capp=%s 产=%s 参=%s" % [p_seed,
					i, capk, String.num(capp, 1), str(r["resolved"]), str(r["ref_resolved"])]
		var n_pools: Dictionary = {}
		for e: Dictionary in entries:
			n_pools[e["pool_id"]] = true
		if (n_pools.size() > capk) and (r["resolved"] as Array).size() == capk:
			p_stats["trunc_cases"] += 1
		var raw := 1.0
		for m: Dictionary in (r["resolved"] as Array):
			raw *= float(m["M"])
		if raw > capp and float(r["prod"]) == capp:
			p_stats["clamp_cases"] += 1
		p_stats["total"] += 1


func _a_fuzz() -> void:
	print("── A 改前实现对拍：随机乘区池输入 %d 例 × 2 种子 ──" % (CASES_PER_SEED * 2))
	var stats1 := {"first_bad": "", "trunc_cases": 0, "clamp_cases": 0, "dup_pool_cases": 0, "total": 0}
	var stats2 := {"first_bad": "", "trunc_cases": 0, "clamp_cases": 0, "dup_pool_cases": 0, "total": 0}
	_fuzz_seed(30203101, stats1)
	_fuzz_seed(30203102, stats2)
	var total: int = int(stats1["total"]) + int(stats2["total"])
	_check("A 对拍 %d 例：产品 resolved_mults 与 product_clamped 逐位同参考实现（首错：%s）"
		% [total, str(stats1["first_bad"]) if str(stats1["first_bad"]) != "" else str(stats2["first_bad"])],
		str(stats1["first_bad"]) == "" and str(stats2["first_bad"]) == "" and total == CASES_PER_SEED * 2,
		"total=%d" % total)
	_check("A 输入覆盖探针：名额截断生效 %d 例 >0、整体钳生效 %d 例 >0、同池并列对照 %d 组 >0"
		% [int(stats1["trunc_cases"]) + int(stats2["trunc_cases"]),
		int(stats1["clamp_cases"]) + int(stats2["clamp_cases"]),
		int(stats1["dup_pool_cases"]) + int(stats2["dup_pool_cases"])],
		int(stats1["trunc_cases"]) + int(stats2["trunc_cases"]) > 0
			and int(stats1["clamp_cases"]) + int(stats2["clamp_cases"]) > 0
			and int(stats1["dup_pool_cases"]) + int(stats2["dup_pool_cases"]) > 0,
		"trunc=%d clamp=%d dup=%d" % [int(stats1["trunc_cases"]) + int(stats2["trunc_cases"]),
			int(stats1["clamp_cases"]) + int(stats2["clamp_cases"]),
			int(stats1["dup_pool_cases"]) + int(stats2["dup_pool_cases"])])


# ── 比较器对拍 ────────────────────────────────────────────────────
func _cmp_pre(a, b) -> bool:
	# 改前比较器（float()/int() 包装；照 30bf576 抄）
	if not is_equal_approx(float(a[0]), float(b[0])):
		return float(a[0]) > float(b[0])
	if int(a[1]) != int(b[1]):
		return int(a[1]) > int(b[1])
	return String(a[2]) < String(b[2])


func _cmp_post(a, b) -> bool:
	# 改后比较器（照产品 scripts/core/damage/modifier_stack.gd 抄）
	if not is_equal_approx(a[0], b[0]):
		return a[0] > b[0]
	if a[1] != b[1]:
		return a[1] > b[1]
	return String(a[2]) < String(b[2])


func _same_permutation(p_rows: Array) -> bool:
	var a: Array = (p_rows as Array).duplicate(true)
	var b: Array = (p_rows as Array).duplicate(true)
	a.sort_custom(_cmp_pre)
	b.sort_custom(_cmp_post)
	return a == b


func _b_comparator() -> void:
	print("── B 比较器对拍：同一份行数组改前/改后各排一次 ──")
	var m1 := 1.0
	var m2 := 1.0 + 9.0e-6            # 与 m1 相互近似
	var m3 := 1.0 + 1.8e-5            # 与 m2 近似、与 m1 不近似（不满足传递性）
	var m4 := 1.0 + 1.0005e-5         # 非对称对：is_equal_approx(m1,m4) 假 / (m4,m1) 真
	var pid := 0
	var explicit_sets: Array = []
	var trio := [[m1, 0, &"T0"], [m2, 1, &"T1"], [m3, 2, &"T2"]]
	explicit_sets.append(trio)
	var trio_rev := [[m3, 0, &"U0"], [m2, 1, &"U1"], [m1, 2, &"U2"]]
	explicit_sets.append(trio_rev)
	var asym := [[m1, 0, &"A0"], [m4, 1, &"A1"]]
	explicit_sets.append(asym)
	var asym_rev := [[m4, 0, &"B0"], [m1, 1, &"B1"]]
	explicit_sets.append(asym_rev)
	var mixed := [[m1, 1, &"C0"], [m3, 1, &"C1"], [m2, 0, &"C2"], [m4, 2, &"C3"], [m2, 2, &"C4"]]
	explicit_sets.append(mixed)
	var bad := ""
	for s in explicit_sets:
		if not _same_permutation(s):
			bad = str(s)
			break
	_check("B 显式组：等 M / 1e-7 级近似 / 1e-5 级不近似 / 非对称对共 5 组，改前/改后排列相同",
		bad == "", "首组不同=%s" % bad)
	var rng := RandomNumberGenerator.new()
	rng.seed = 30203103
	var rnd_bad := ""
	var rnd_n := 0
	for i in 600:
		var rows: Array = []
		var n := rng.randi_range(2, 14)
		var used: Array = []
		for j in n:
			var m := rng.randf_range(0.5, 3.0)
			var kind := rng.randi_range(0, 3)
			if kind == 0 and used.size() > 0:
				m = used[rng.randi_range(0, used.size() - 1)]          # 完全相同
			elif kind == 1:
				m += rng.randf_range(-1.0e-7, 1.0e-7)                   # 相差 1e-7 级
			elif kind == 2:
				m += rng.randf_range(-2.0e-5, 2.0e-5)                   # 相差 1e-5 级
			used.append(m)
			pid += 1
			rows.append([m, rng.randi_range(0, 3), StringName("R%04d" % pid)])
		rnd_n += 1
		if not _same_permutation(rows):
			rnd_bad = "组 %d：%s" % [i, str(rows)]
			break
	_check("B 随机组：%d 份行数组（M 完全相同 / 相差 1e-7 / 相差 1e-5、priority 并列、行序随机），改前/改后排列相同"
		% rnd_n, rnd_bad == "", "首组不同=%s" % rnd_bad)


# ── 行数边界 ──────────────────────────────────────────────────────
func _c_row_edges() -> void:
	print("── C 行数 0 / 1 / 2 边界 ──")
	var z := _run_one([], 8, 8.0)
	_check("C 行数 0（空条目早返）：resolved_mults 空且 product_clamped = min(1, cap_prod)，两方逐位同",
		(z["resolved"] as Array).is_empty() and float(z["prod"]) == minf(1.0, 8.0)
			and z["resolved"] == z["ref_resolved"] and float(z["prod"]) == float(z["ref_prod"]),
		"prod=%s ref=%s" % [str(z["prod"]), str(z["ref_prod"])])
	var one := _run_one([{"pool_id": &"S1", "source_uid": 3, "contrib": 0.42,
		"cap_pool": 0.0, "priority": 2}], 8, 8.0)
	var one_ok: bool = (one["resolved"] as Array).size() == 1 \
		and (one["resolved"][0] as Dictionary)["pool_id"] == &"S1" \
		and one["resolved"] == one["ref_resolved"] \
		and float(one["prod"]) == float(one["ref_prod"])
	_check("C 行数 1：单池单条目（改后路径行数 ≤ 1 不再调 sort_custom）结果逐位同参考实现",
		one_ok, "prod=%s ref=%s" % [str(one["resolved"]), str(one["ref_resolved"])])
	var two_a := _run_one([
		{"pool_id": &"D0", "source_uid": 0, "contrib": 0.5, "cap_pool": 0.0, "priority": 1},
		{"pool_id": &"D1", "source_uid": 0, "contrib": 0.5, "cap_pool": 0.0, "priority": 0},
	], 8, 8.0)
	var two_b := _run_one([
		{"pool_id": &"E0", "source_uid": 0, "contrib": 0.5, "cap_pool": 0.0, "priority": 0},
		{"pool_id": &"E1", "source_uid": 0, "contrib": 0.5, "cap_pool": 0.0, "priority": 0},
	], 1, 8.0)
	var two_ok: bool = (two_a["resolved"] as Array).size() == 2 \
		and (two_a["resolved"][0] as Dictionary)["pool_id"] == &"D0" \
		and two_a["resolved"] == two_a["ref_resolved"] \
		and float(two_a["prod"]) == float(two_a["ref_prod"]) \
		and (two_b["resolved"] as Array).size() == 1 \
		and (two_b["resolved"][0] as Dictionary)["pool_id"] == &"E0" \
		and two_b["resolved"] == two_b["ref_resolved"] \
		and float(two_b["prod"]) == float(two_b["ref_prod"])
	_check("C 行数 2：等 M 并列按 priority 决胜（D0 先）、名额截到 1（E0 先），逐位同参考实现",
		two_ok, "a=%s b=%s" % [str(two_a["resolved"]), str(two_b["resolved"])])


# ── 守卫 ──────────────────────────────────────────────────────────
func _z_guard() -> void:
	_check("Z1 用例数守卫：实际执行 %d 条 = 清单 %d 条（中途脚本错误会让条数变少）"
		% [_pass + _fail + 1, EXPECTED_CASES], _pass + _fail + 1 == EXPECTED_CASES,
		"executed=%d" % (_pass + _fail + 1))
	_check("Z2 出口净场：AGG_TYPED 复位进套件前值",
		ModifierStack.AGG_TYPED == _saved_typed,
		"typed=%s saved=%s" % [str(ModifierStack.AGG_TYPED), str(_saved_typed)])
