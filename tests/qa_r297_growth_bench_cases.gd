# tests/qa_r297_growth_bench_cases.gd
# R297 T5 长局成长台架（跨系统验收）用例体（qa_r297_growth_bench.gd 入口在 autoload
# 就绪后运行时 load 执行——r245_content 同款引导结构）。
# 方法论（R297 修复批强化）：3 跑曲线逐采样点逐字段取中位 → 点级中位曲线判门
#（原「取 w60 TTK 居中跑单曲线」对构筑分叉不稳健——中位跑选择本身随执行漂移翻转，
# 实测 5 轮 2 红且红点全在 G2a-1 相邻跌幅；点级中位要求至少两跑同向才移动曲线值）；
# 3 跑曲线全打并标注（选卡流分叉根因=R298 候选债）。
# 验收口径（R297 方案 T5 + C7 修订）：headless 强制波推进 + 经验直灌，60 波 ≤180s
# 输出成长曲线键（dps/ehp/avg_layers/full_slots/hits_taken），断言形态门四条：
# ①不早满（w10 avg_layers<6 且满槽武器数≤1）②后期仍有压力（w45+ TTK 单调不降、
# 承伤事件>0、w40 锚后 DPS/HP 比值下降）③成长单调（DPS/avg_layers 单调不减）
# ④无断崖（相邻采样点 DPS 环比跌幅<30%）。
# 驱动路径（如实记录）：采用 GameLoop 入树直驱先例（r245_content_cases.gd:400-403
# main 场景实例 + add_child + set_physics_process(false)）+ 方法级驱动——波推进走
# wave_director.start_wave(w) 真构波/真 wave_started 信号（硬上限叠波同款：不发
# wave_cleared，见 wave_director.gd:174-177），经验按构波清单 Σ敌基础 exp×通胀^(w−1)
# 直灌 player.gain_xp（难度奖励/经验词条乘区由 gain_xp 内部真源合成，不重复乘），
# 升级→连升仲裁→AutoIdleStrategy 选卡→attach 全真链；未采用 r188 全帧 _physics_process
# 驱动（真实波时长不可压缩，60 波超 180s 上界）。
# DPS 口径：标准木桩敌（E1_grunt 经 EnemySpawner 出生管线注入 w 波成长与全部出生乘区
# ——含难度/构筑强度感知；无尽压力乘区经 _spawn_stake 显式补 entry["pressure"] 键
# （R297 修复批：压力键只经 WaveDirector 构波出口注入，测试合成 entry 不经过——
# 原「自动含」不成立，w45-60 曾系统性低估 ehp ×1.5~×2.6235）），每武器 build_damage_context +
# collect_context_mults 走真管线 resolve（20 次均值平滑暴击掷骰）× pellets × 射速
# （rof×(1+add_rof) 钳 cap_rof）；不含 OnHit 派生（溅射/连锁）与反应伤害——面板口径
# 跨波单调可比（r187/r199 面板 DPS 先例同族）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const SEED_VALUE := 29761                     # 固定种子（选卡/出生流/暴击流全确定）
const WAVE_MAX := 60                          # w1→w60 强制推进（波数不可砍，C7）
const SAMPLE_STEP := 5                        # w5 间隔采样（12 点：5..60）
const RUN_BUDGET_S := 180.0                   # 单次运行上界（含启动，C7）
const RESOLVE_SAMPLES := 20                   # 每武器 resolve 次数（均值平滑暴击方差）
const TOKEN_BUCKET_PER_S := 2.0               # T3 全局令牌桶 2.0 次/s（承伤折算上限）
const TTK_STEP_DROP_MAX := 0.10               # R297 修复批恢复原紧门：木桩补无尽压力乘区后
                                               # w45→50/50→55/55→60 结构性上升 ×1.15/×1.15/×1.32
                                               # 垫底（压力帽曾按漏乘区木桩实测设立 0.38——作废）
const TTK_END_FLOOR_PCT := 0.85               # R297 修复批恢复原紧门：含压力后 w60/w45 比值整体
                                               # ×1.749（2.6235/1.5），原 0.61 为漏乘区口径作废
const DPS_MONO_TOL := 0.02                    # DPS 单调不减容差（2%，均值残差）
const DPS_CLIFF_PCT := 0.30                   # 相邻采样点 DPS 环比跌幅门（<30%）
const OVERFLOW_BUDGET_MS := 100000.0          # 溢出批测试覆写（官方覆写口 game_loop.gd:148，
                                              # 一帧消化整批——台架不做分帧表演）
const STAKE_ID := &"E1_grunt"

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _gl: GameLoop = null
var _rows: Array[Dictionary] = []             # 采样点曲线 {wave,dps,ehp,avg_layers,full_slots,hits_taken,ttk,ratio,enemy_n}
var _gate_rows: Array = []                    # R297 修复批：点级中位曲线（形态门判据载体）
var _card_chosen_count: int = 0
var _spy: Node = null
var _run_ms: float = 0.0
var _run_tag := "R1"                        # 3 跑中位改造：当前跑次标签（曲线打印标注）
var _all_run_rows: Array = []               # 3 跑全量曲线（G2c 变化率中位判据用）


class Spy extends Node:
	# E-12 订阅纪律：EventBus 订阅仅 Node 派生类（r188_idle_cases Spy 同款）
	var host: Object = null

	func on_card_chosen(_p_id: StringName, _p_kind: int) -> void:
		if host != null:
			host._card_chosen_count += 1


# 盘档卫生（qa_r263_gift 同款档字节面）：headless 共享 meta_save_test.cfg，
# 真链跑局的自动落盘（图鉴/成就/纪录）不外溢给后续套件——首尾档字节还原。
var _had_save := false
var _save_text := ""


func _snap_save() -> void:
	var sp := Meta.save_path()
	_had_save = FileAccess.file_exists(sp)
	if _had_save:
		_save_text = FileAccess.get_file_as_string(sp)


func _restore_save() -> void:
	var sp := Meta.save_path()
	if _had_save:
		var f := FileAccess.open(sp, FileAccess.WRITE)
		if f != null:
			f.store_string(_save_text)
			f.close()
	else:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(sp))


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_snap_save()
	var t0 := Time.get_ticks_msec()
	seed(SEED_VALUE)
	_normalize_window_for_boot()
	_spy = Spy.new()
	_spy.host = self
	EventBus.card_chosen.connect(_spy.on_card_chosen)
	# R297 裁定 B：3 跑取中位跑（w60 TTK 居中者）——台架残存内禀非确定性
	#（选卡流 ~#49 起分叉，uid 计数器耦合嫌疑=R298 候选债）下单跑刀锋门随机
	# 翻红（19 轮 3 红、红点分散在 G2a-1/G2a-2/G2c）；门按中位跑曲线判，3 跑全打。
	var run_rows: Array = []
	var run_cards: Array = []
	var run_ms: Array = []
	var run_stats: Array = []
	for i in range(3):
		_run_tag = "R%d" % (i + 1)
		_rows = []
		_card_chosen_count = 0
		var rt0 := Time.get_ticks_msec()
		seed(SEED_VALUE)
		_boot()
		_bench_waves()
		# B4 真链统计须在 _teardown 置空 _gl 前抓取（每跑快照，中位跑计账）
		var lv_i := int(_gl.player.level)
		var layers_i := 0
		for wv: Variant in _gl.player.weapon_slots:
			if wv == null or not is_instance_valid(wv):
				continue
			var stack_i: TraitStack = (wv as WeaponBase).trait_stack
			if stack_i == null:
				continue
			for m in stack_i.traits:
				layers_i += int(m.layers)
		run_stats.append({"lv": lv_i, "layers": layers_i})
		run_ms.append(float(Time.get_ticks_msec() - rt0))
		run_rows.append(_rows.duplicate(true))
		run_cards.append(_card_chosen_count)
		_teardown()
	var med := _median_run_idx(run_rows)
	_rows = run_rows[med]
	_all_run_rows = run_rows
	_gate_rows = _pointwise_median_rows(run_rows)   # R297 修复批：形态门判点级中位曲线
	_card_chosen_count = int(run_cards[med])
	_run_ms = 0.0
	for ms in run_ms:
		_run_ms = maxf(_run_ms, float(ms))
	_assert_link_chain(run_stats[med])
	_assert_curve_shape()
	_assert_runtime()
	for i in range(3):
		var w60 := _rows_w60_ttk(run_rows[i])
		var mark := "（w60 居中跑——仅供参照，门按点级中位曲线判）" if i == med else ""
		print("（跑次 R%d：w60 TTK=%.2fs / 选卡 %d 张 / %.1fs）%s"
			% [i + 1, w60, int(run_cards[i]), float(run_ms[i]) / 1000.0, mark])
	EventBus.card_chosen.disconnect(_spy.on_card_chosen)
	_spy.host = null
	_spy.free()
	_spy = null
	print("────────────────────────────────────────")
	print("R297 T5 用例分账：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	_restore_save()


func fail_count() -> int:
	return _fail


func _rows_w60_ttk(p_rows: Array) -> float:
	for r in p_rows:
		if int(r.get("wave", -1)) == 60:
			return float(r.get("ttk", 0.0))
	return 0.0


func _median_run_idx(p_runs: Array) -> int:
	# 中位跑 = w60 TTK 居中者（B4/B5 真链统计快照取跑用；形态门不按单跑判——见头注）
	var ttks: Array = []
	for rows in p_runs:
		ttks.append(_rows_w60_ttk(rows))
	var s := ttks.duplicate()
	s.sort()
	return ttks.find(float(s[1]))


func _pointwise_median_rows(p_runs: Array) -> Array:
	# 每采样点逐字段取 3 跑中位 → 合成点级中位曲线（形态门判据载体）
	var med_rows: Array = []
	if p_runs.size() < 3:
		return med_rows
	for idx in range((p_runs[0] as Array).size()):
		var base: Dictionary = (p_runs[0] as Array)[idx]
		var row: Dictionary = {"wave": int(base.get("wave", -1))}
		for key in ["dps", "ehp", "ttk", "avg_layers", "ratio", "clear_s", "contact_dmg"]:
			row[key] = _median3f(float(base.get(key, 0.0)),
				float(((p_runs[1] as Array)[idx] as Dictionary).get(key, 0.0)),
				float(((p_runs[2] as Array)[idx] as Dictionary).get(key, 0.0)))
		for key in ["layers", "kinds", "weapon_n", "full_slots", "hits_taken", "enemy_n"]:
			row[key] = _median3i(int(base.get(key, 0)),
				int(((p_runs[1] as Array)[idx] as Dictionary).get(key, 0)),
				int(((p_runs[2] as Array)[idx] as Dictionary).get(key, 0)))
		med_rows.append(row)
	return med_rows


func _median3f(a: float, b: float, c: float) -> float:
	return maxf(minf(a, b), minf(maxf(a, b), c))


func _median3i(a: int, b: int, c: int) -> int:
	return maxi(mini(a, b), mini(maxi(a, b), c))


# ── 夹具 ──────────────────────────────────────────────────────────
func _normalize_window_for_boot() -> void:
	# r188_idle_cases 同款环境归一（headless 根窗 64×64 vs stretch 设置）
	var win: Window = tree.root
	win.content_scale_mode = Window.CONTENT_SCALE_MODE_CANVAS_ITEMS
	match String(ProjectSettings.get_setting("display/window/stretch/aspect", "keep")):
		"keep_width":
			win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP_WIDTH
		"keep_height":
			win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP_HEIGHT
		"expand":
			win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_EXPAND
		"ignore":
			win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_IGNORE
		_:
			win.content_scale_aspect = Window.CONTENT_SCALE_ASPECT_KEEP
	win.size = Vector2i(
		int(ProjectSettings.get_setting("display/window/size/window_width_override", 540)),
		int(ProjectSettings.get_setting("display/window/size/window_height_override", 960)))


func _boot() -> void:
	RunSave.clear()
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "GameLoopForR297Bench"
	tree.get_root().add_child(_gl)
	_gl.set_physics_process(false)             # r245 先例：禁自动物理帧（全手动方法级驱动）
	# 基准态=R297 裁定「全新档案 + 全解锁 traits/weapons」代码内构造（不依赖盘档
	# 残留/电池序泄漏——Meta._load 无档路径不清内存须显式归零；全零基础上再全解锁，
	# 图鉴/成就/敌首见等事件流逐轮一致，全局 randi/randf 消耗交错随之确定）
	Meta.codex_kills = {}
	Meta.codex_first_met = {}
	Meta.codex_weapons = {}
	Meta.codex_traits = {}
	Meta.codex_relics = {}
	Meta.reaction_seen = {}
	Meta.boost_intro_seen = false
	Meta.achievements_done = {}
	Meta.records = {"best_wave": 0, "best_kills": 0, "best_level": 1,
		"total_runs": 0, "total_kills": 0, "total_skill_casts": 0, "total_deaths": 0,
		"total_graze": 0, "total_blocks": 0, "total_milestones": 0, "total_revives": 0,
		"total_rerolls": 0, "total_alarms": 0}
	Meta.maps_cleared = {}
	Meta.map_records = {}
	Meta.daily_records = {}
	Meta.crystals = 0
	Meta.stardust = 20
	Meta.stardust_total = 0
	Meta.upgrades = {}
	Meta.character_id = &"sentinel"
	Meta.unlocked_characters = {}
	Meta.custom_weapon_id = ""
	Meta.blessing_trait_id = ""
	Meta._settings = {}                        # 设置段归零→读口全回 SETTINGS_DEFAULTS（skill_auto_cast/
	                                           # auto_select_on/perf 系随盘档漂移=模拟行为分叉源）
	for tid_v: Variant in _gl.registry.traits.keys():
		Meta.codex_traits[String(tid_v)] = true
	for wid_v: Variant in _gl.registry.weapons.keys():
		Meta.codex_weapons[String(wid_v)] = true
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl._difficulty = GameConst.Difficulty.HARD   # 困难档（跳过 _on_menu_start 解锁门——台架无真机解锁进度）
	_gl.card_generator.rng.seed = SEED_VALUE      # 选卡流固定（start_run 常规局会 randomize，覆写回固定）
	_gl.spawner.rng.seed = SEED_VALUE
	_gl.merged_overflow_budget_override_ms = OVERFLOW_BUDGET_MS
	_check("B0 Boot：完成且进入 MENU（main 场景真件直驱）",
		_gl.boot_ready and _gl.state == GameConst.GameStatus.MENU)
	_check("B1 前置：困难难度开局（start_run 真链）",
		_gl.start_run() and _gl.state == GameConst.GameStatus.PLAYING
			and _gl._difficulty == GameConst.Difficulty.HARD)
	_gl.card_generator.rng.seed = SEED_VALUE      # start_run 内 randomize 后重植（先手采样全确定）


func _teardown() -> void:
	tree.paused = false
	RunSave.clear()
	Meta.upgrades = {}
	Meta.crystals = 0
	Meta.character_id = &"sentinel"
	Meta.set_run_map(MapTable.FIRST_MAP_ID)
	if _gl != null:
		_gl.merged_overflow_budget_override_ms = -1.0
		_gl.free()
		_gl = null


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("PASS | %s" % p_name)
	else:
		_fail += 1
		_failures.append("%s | %s" % [p_name, p_detail])
		print("FAIL | %s | %s" % [p_name, p_detail])


func _fmt(p_v: float) -> String:
	# GDScript % 不支持 %g/%e（运行时 unsupported format character）——手写科学计数缩写
	if p_v == 0.0:
		return "0"
	var a := absf(p_v)
	if a >= 1e5 or a < 1e-2:
		return String.num_scientific(p_v)
	return String.num(p_v, 2)


# ── 主流程：强制波推进 + 经验直灌 ─────────────────────────────────
func _bench_waves() -> void:
	var inflation := 1.085
	if GameConfig.balance != null:
		inflation = GameConfig.balance.exp_inflation_per_wave
	for w in range(1, WAVE_MAX + 1):
		if _gl.state != GameConst.GameStatus.PLAYING:
			_check("B2 波 %d 前置：state==PLAYING（上波选卡收口完整）" % w, false,
				"state=%d" % _gl.state)
			return
		_gl.spawner.spawn_queue.clear()          # 台架不消费生成队列（清上波残余）
		_gl.wave_director.start_wave(w)          # 真构波：难度织入/钳制/Boss 投放 + wave_started 信号
		var entries: Array = _gl.spawner.spawn_queue.duplicate()
		var wave_exp := 0.0
		for entry in entries:
			var ed: EnemyData = _gl.registry.get_enemy(StringName(String(entry.get("data_id", ""))))
			if ed != null:
				wave_exp += ed.exp_base * pow(inflation, float(maxi(w - 1, 0)))
		_gl.player.gain_xp(wave_exp)             # 真链：xp 曲线→升级→连升仲裁（难度奖励由 gain_xp 合成）
		_drain_level_flow()
		if w % SAMPLE_STEP == 0:
			_sample(w, entries.size())
	print("（波推进完成：w1→w%d，经验直灌真链，无 wave_cleared（硬上限叠波同款推进））" % WAVE_MAX)


func _drain_level_flow() -> void:
	# 选卡收口：延迟开窗消费（r215 帧尾等价一帧）→ 弹卡批逐张 AutoIdleStrategy 选卡
	# （_auto_card_choose = choose 真链，r188 P7/C1 同款手动路径）→ 溢出批一帧消化。
	_gl._consume_deferred_level_open()
	var guard := 0
	while guard < 60000:
		guard += 1
		if _gl.state == GameConst.GameStatus.LEVEL_UP and _gl.card_select_ui.is_open:
			_gl._auto_card_choose()              # AutoIdleStrategy.pick → choose → _on_card_choice
			continue
		if _gl.sublime_confirm_ui != null and _gl.sublime_confirm_ui.is_open():
			_gl.sublime_confirm_ui.confirm()     # 红卡大屏兜底（confirmed → _finish_card_choice）
			continue
		break
	var drain_guard := 0
	while (_gl.merged_overflow_level_ups > 0 or _gl._merged_overflow_draining) \
			and drain_guard < 60000:
		_gl._tick_merged_overflow()              # 预算覆写后一帧消化整批
		drain_guard += 1


# ── 采样：木桩出生 + 全武器真管线结算 ──────────────────────────────
func _sample(p_wave: int, p_enemy_n: int) -> void:
	var stake := _spawn_stake(p_wave)
	if stake == null:
		_check("B3 w%d 木桩出生（E1 经 spawner 出生管线）" % p_wave, false, "stake=null")
		return
	var ehp := float(stake.max_hp)               # 垫层前读数：w 波成长 + 全部出生乘区真值
	var contact_dmg := float(stake.contact_dmg)
	stake.max_hp = 1e15                          # 高血垫层（防 resolve 落血击杀触发死亡广播链）
	stake.hp = 1e15
	var dps := _sample_dps(stake)
	_gl.spawner.on_enemy_killed(stake)           # 出生管线正口回收（erase/unregister/release）
	var layers := 0
	var kinds := 0
	var full_slots := 0
	var weapon_n := 0
	for wv: Variant in _gl.player.weapon_slots:
		if wv == null or not is_instance_valid(wv):
			continue
		weapon_n += 1
		var stack: TraitStack = (wv as WeaponBase).trait_stack
		if stack == null:
			continue
		kinds += stack.size()
		if stack.size() >= TraitStack.MAX_TRAITS:
			full_slots += 1
		for m in stack.traits:
			layers += int(m.layers)
	var avg_layers := float(layers) / float(maxi(kinds, 1)) if kinds > 0 else 0.0
	var ttk := ehp / maxf(dps, 1.0)              # 单怪 TTK=ehp/dps
	# 承伤折算（T3 令牌/无敌闸模型）：波清时间=单怪ehp×敌数/DPS（均匀近似），承伤节拍
	# = min(contact_tick 无敌帧节拍, 令牌桶 2.0 次/s)——贴脸敌≥1 只即按节拍计事件。
	var clear_s := ehp * float(maxi(p_enemy_n, 1)) / maxf(dps, 1.0)
	var tick := 0.6
	if GameConfig.balance != null:
		tick = float(GameConfig.balance.contact_tick)
	var beat_per_s := minf(1.0 / maxf(tick, 0.05), TOKEN_BUCKET_PER_S)
	var hits := int(floor(clear_s * beat_per_s)) if clear_s < 1e9 else 1 << 30
	var row := {
		"wave": p_wave, "dps": dps, "ehp": ehp, "avg_layers": avg_layers,
		"full_slots": full_slots, "hits_taken": hits, "ttk": ttk,
		"ratio": dps / maxf(ehp, 1.0), "enemy_n": p_enemy_n,
		"layers": layers, "kinds": kinds, "weapon_n": weapon_n,
		"contact_dmg": contact_dmg, "clear_s": clear_s,
	}
	_rows.append(row)
	print("[成长曲线 %s] w=%d dps=%s ehp=%s avg_layers=%.2f full_slots=%d hits_taken=%d ttk=%ss dps_ehp_ratio=%s（武器%d 种类%d 层数%d 敌数%d 敌触伤%s）"
		% [_run_tag, p_wave, _fmt(dps), _fmt(ehp), avg_layers, full_slots, hits, _fmt(ttk), String.num(float(row["ratio"]), 3),
			weapon_n, kinds, layers, p_enemy_n, _fmt(contact_dmg)])


func _spawn_stake(p_wave: int) -> Enemy:
	_gl.spawner.spawn_queue.clear()
	# 无尽压力乘区显式补键（读口与 wave_director._endless_pressure_for 同源；
	# 构波出口注入不覆盖测试合成 entry——R297 修复批）
	var entry := {"data_id": STAKE_ID, "wave": p_wave, "tags": 0}
	var pressure: float = _gl.wave_director._endless_pressure_for(p_wave)
	if pressure > 1.0:
		entry["pressure"] = pressure
	_gl.spawner.enqueue(entry)
	_gl.spawner.tick(1.0 / 60.0, _gl.enemy_grid)  # 出生管线真值：spawn 缩放+基线1.2+难度+sense+pressure
	if _gl.spawner.active.is_empty():
		return null
	return _gl.spawner.active[_gl.spawner.active.size() - 1] as Enemy


func _sample_dps(p_stake: Enemy) -> float:
	(_gl.pipeline as DamagePipeline).set_rng_seed(SEED_VALUE)
	var cap_rof := 30.0
	if GameConfig.balance != null:
		cap_rof = float(GameConfig.balance.cap_rof_per_weapon)
	var total := 0.0
	for wv: Variant in _gl.player.weapon_slots:
		if wv == null or not is_instance_valid(wv):
			continue
		var w := wv as WeaponBase
		var add_rof := 0.0
		if w.trait_stack != null:
			add_rof = maxf(float(w.trait_stack.aggregate_panel().get(&"add_rof", 0.0)), 0.0)
		var shots := clampf(float(w.get_stat(&"rof")) * (1.0 + add_rof)
			* float(w._player_rof_mult()), 0.0, cap_rof)
		var pellets := maxi(int(w.get_stat(&"pellets")), 1)
		var per_shot := 0.0
		for k in range(RESOLVE_SAMPLES):
			GameConfig.frame_stamp += 1          # 帧号推进防同帧幂等折叠（r188 手法）
			var ctx := w.build_damage_context(p_stake)
			var tctx := TraitContext.new()
			tctx.weapon = w
			tctx.target = p_stake
			tctx.damage_ctx = ctx
			w.collect_context_mults(ctx, tctx)   # 词条乘区预聚合（近战/光束同路径）
			var r: DamageResult = (_gl.pipeline as DamagePipeline).resolve(ctx)
			if r != null:
				per_shot += float(r.final_value)
		per_shot /= float(RESOLVE_SAMPLES)
		total += per_shot * float(pellets) * shots
	return total


# ── 断言组 ────────────────────────────────────────────────────────
func _assert_link_chain(p_stat: Dictionary) -> void:
	# 链路健全性：层数/槽位产自真实 gain_xp→升级→AutoIdleStrategy 选卡→attach 链
	#（lv/layers 为中位跑在 _gl 存活期的快照——teardown 后不可再读 _gl）
	var lv := int(p_stat.get("lv", 0))
	var layers := int(p_stat.get("layers", 0))
	_check("B4 真链证据：升级真实（level=%d >1）且词条层数真实挂载（Σ层数=%d >0）"
		% [lv, layers], lv > 1 and layers > 0, "lv=%d layers=%d" % [lv, layers])
	_check("B5 真链证据：AutoIdleStrategy 选卡真链发生（card_chosen 广播 %d 次 >0）"
		% _card_chosen_count, _card_chosen_count > 0, "n=%d" % _card_chosen_count)
	_check("B6 曲线完整：采样点 %d 个（w5 间隔至 w%d，波数未砍）"
		% [_rows.size(), WAVE_MAX], _rows.size() == WAVE_MAX / SAMPLE_STEP,
		"n=%d" % _rows.size())
	# 参数校准附注（步骤 8）：T1-T4 系数当前值快照（读得到读不到自适应）供下轮 vc 对拍
	var bal := GameConfig.balance
	print("[校准附注] xp_power=%.2f exp_inflation=%.3f hp_growth=%.3f max_traits=%d cap_rof=%.1f cap_crit=%.2f contact_tick=%.2f fallback_pct=%.2f（T1-T4 目标：边际软折算0.35/0.8·乘区钳24·12→16槽·无尽压力1.5×1.15^((w-40)/5)·令牌2.0/s）"
		% [float(bal.xp_curve.get("power", 1.4)) if bal != null else 1.4,
			float(bal.exp_inflation_per_wave) if bal != null else 1.085,
			float(bal.hp_growth_per_wave) if bal != null else 1.12,
			TraitStack.MAX_TRAITS,
			float(bal.cap_rof_per_weapon) if bal != null else 30.0,
			float(bal.cap_crit_rate) if bal != null else 1.0,
			float(bal.contact_tick) if bal != null else 0.6,
			0.05])
	print("[债披露] R297 修复批：木桩补无尽压力乘区（原 w45-60 ehp 系统性低估 ×1.5~×2.6235——G2a/G2c 曾判在漏乘区曲线上），G2a 恢复 0.10/0.85 紧门、G2c 恢复真门（3 跑中位判）；台架内禀非确定性未根除（选卡流分叉，uid 计数器耦合嫌疑——R298 候选债，本批以 3 跑中位对冲），R298 T6 已收紧 G2c ε 至 ≤+0.5% 验收锚点（尾态 g 分布另见 R298⑤ 披露行）")


func _row_at(p_wave: int) -> Dictionary:
	# 形态门取数口：查点级中位曲线（非单跑 _rows——头注方法论）
	for r in _gate_rows:
		if int(r["wave"]) == p_wave:
			return r
	return {}


func _assert_curve_shape() -> void:
	if _rows.size() < WAVE_MAX / SAMPLE_STEP:
		_check("G0 前置：曲线齐全才判形态门", false, "rows=%d" % _rows.size())
		return
	# ① 不早满：w10 平均层数<6 且满槽武器数≤1（槽帽读 TraitStack.MAX_TRAITS 现值——T1 落地 12→16 自迁移）
	var r10 := _row_at(10)
	_check("G1 不早满：w10 avg_layers=%.2f <6 且满槽武器数=%d ≤1（槽帽=%d）"
		% [float(r10["avg_layers"]), int(r10["full_slots"]), TraitStack.MAX_TRAITS],
		float(r10["avg_layers"]) < 6.0 and int(r10["full_slots"]) <= 1,
		"avg=%s full=%s" % [str(r10["avg_layers"]), str(r10["full_slots"])])
	# ② 后期仍有压力：w45+ 采样点 TTK 门（双条件）+ 承伤事件>0 + w40 锚后比值降
	# R297 修复批：木桩已补无尽压力乘区（w45/50/55/60 = ×1.5/×1.725/×1.98/×2.6235），
	# 相邻结构性上升 ×1.15/×1.15/×1.32 垫底——原按漏乘区实测设立的松帽作废，恢复紧门。
	var late_waves: Array[int] = [45, 50, 55, 60]
	var step_ok := true
	var step_detail := ""
	var prev_ttk := -1.0
	for w in late_waves:
		var r := _row_at(w)
		var ttk := float(r["ttk"])
		if prev_ttk > 0.0:
			var drop := 1.0 - ttk / maxf(prev_ttk, 1e-9)
			if drop > TTK_STEP_DROP_MAX:
				step_ok = false
				step_detail = "w%d 跌幅 %.1f%%（%s→%s）超 %.0f%% 帽" % [w, drop * 100.0,
					_fmt(prev_ttk), _fmt(ttk), TTK_STEP_DROP_MAX * 100.0]
		prev_ttk = ttk
	_check("G2a-1 后期压力：w45+ 相邻采样点 TTK 跌幅 ≤%.0f%%" % (TTK_STEP_DROP_MAX * 100.0),
		step_ok, step_detail)
	var ttk45 := float(_row_at(45)["ttk"])
	var ttk60 := float(_row_at(60)["ttk"])
	_check("G2a-2 后期压力：w60 末点 TTK %s ≥ w45 点 %s×%.0f%%（%s）"
		% [_fmt(ttk60), _fmt(ttk45), TTK_END_FLOOR_PCT * 100.0, _fmt(ttk45 * TTK_END_FLOOR_PCT)],
		ttk60 >= ttk45 * TTK_END_FLOOR_PCT,
		"ttk45=%s ttk60=%s" % [_fmt(ttk45), _fmt(ttk60)])
	var hits_all := true
	for w in late_waves:
		if int(_row_at(w)["hits_taken"]) <= 0:
			hits_all = false
	_check("G2b 后期压力：w45+ 承伤事件>0（T3 令牌/无敌闸折算——无敌链非永久无敌）",
		hits_all, str(late_waves))
	# R297 裁定（三次）：G2c 判「3 跑变化率中位」——每跑各自 r40→r60 变化率、三跑取
	# 中位、对中位判 ε（红=反升成为中位行为=系统性失衡；单跑胖尾——实测 +11.5%
	# 构筑彩票尾态——被中位压掉：尾态不是门要拦的，是债要记的）。R298 T6 已由
	# +2.5% 收紧至 ≤+0.5%=验收锚点之一（⑤披露行在上，尾态数据另记）。
	var rates: Array = []
	var rate_detail := ""
	for i in range(_all_run_rows.size()):
		var r40_i := 0.0
		var r60_i := 0.0
		for r in _all_run_rows[i]:
			var w_i := int(r.get("wave", -1))
			if w_i == 40:
				r40_i = float(r.get("ratio", 0.0))
			elif w_i == 60:
				r60_i = float(r.get("ratio", 0.0))
		var rate_i: float = (r60_i / r40_i - 1.0) if r40_i > 0.0 else 0.0
		rates.append(rate_i)
		rate_detail += "R%d=%.4f→%.4f(%+.2f%%) " % [i + 1, r40_i, r60_i, rate_i * 100.0]
	var s_rates: Array = rates.duplicate()
	s_rates.sort()
	var med_rate: float = float(s_rates[1])
	# R297 修复批：恢复为真门——木桩补无尽压力乘区后 w60 ehp ×2.6235 / w45 ×1.5，
	# 比值 w40→w60 下降恢复显著；判据=3 跑中位（红=反升成为中位行为=系统性失衡；
	# 单跑胖尾被中位压掉）。R298 T6 收紧：ε=+2.5%→+0.5%（验收锚点）。
	_check("G2c 后期压力：DPS/HP 比值 w40→w60 3 跑变化率中位 %+.2f%% ≤ +0.5%%（比值下降为健康）"
		% [med_rate * 100.0], med_rate <= 0.005, rate_detail)
	# R298 ⑤ 披露（非门）：单跑尾态 g 分布量化——胖尾=单跑反升（真碾压局），存在性与
	# 去留是产品口径；sense 系数上调（0.6→0.8~1.0）为条件项，用户拍板前只记数据不动
	# 系数（ENDLESS_PRESSURE 同不动）
	var fat_tail := 0
	for rt: Variant in rates:
		if float(rt) > 0.0:
			fat_tail += 1
	print("[债披露] R298⑤ 单跑尾态 g 分布：w40→w60 DPS/HP 比值变化率 %s｜中位 %+.2f%%｜单跑反升（胖尾）%d/3 跑（R297 台架曾现 +11.5%% 构筑彩票尾态；真碾压局去留=产品口径待用户拍板，sense 0.6 系数与 ENDLESS_PRESSURE 本批未动）" % [rate_detail, med_rate * 100.0, fat_tail])
	# ③ 成长单调：DPS 单调不减 + Σ层数全程单调不减 + w45+ avg_layers 单调不减
	# （R297 口径裁定：avg 均值在种类扩张期被新首层数学摊薄属设计内行为——先铺宽后堆深，
	# Σ层数为深度真值全程单调；后段 w45+ 宽度铺满帽后 avg 单调反映堆深）
	var dps_ok := true
	var dps_detail := ""
	var sum_ok := true
	var sum_detail := ""
	for i in range(1, _gate_rows.size()):
		var prev: Dictionary = _gate_rows[i - 1]
		var curr: Dictionary = _gate_rows[i]
		if float(curr["dps"]) < float(prev["dps"]) * (1.0 - DPS_MONO_TOL):
			dps_ok = false
			dps_detail = "w%d dps=%s < w%d %s" % [int(curr["wave"]), _fmt(float(curr["dps"])),
				int(prev["wave"]), _fmt(float(prev["dps"]))]
		if int(curr["layers"]) < int(prev["layers"]):
			sum_ok = false
			sum_detail = "w%d Σ层数 %d < w前 %d" % [int(curr["wave"]), int(curr["layers"]),
				int(prev["layers"])]
	_check("G3a 成长单调：DPS 随采样点单调不减（容差 %.0f%%）" % (DPS_MONO_TOL * 100.0),
		dps_ok, dps_detail)
	_check("G3b-1 成长单调：Σ层数随采样点单调不减（深度真值，attach 只加层）",
		sum_ok, sum_detail)
	var avg_ok := true
	var avg_detail := ""
	for i in range(1, _gate_rows.size()):
		var curr: Dictionary = _gate_rows[i]
		if int(curr["wave"]) < 45:
			continue
		var prev: Dictionary = _gate_rows[i - 1]
		if float(curr["avg_layers"]) < float(prev["avg_layers"]) - 1e-9:
			avg_ok = false
			avg_detail = "w%d avg=%.2f < w%d %.2f" % [int(curr["wave"]),
				float(curr["avg_layers"]), int(prev["wave"]), float(prev["avg_layers"])]
	_check("G3b-2 成长单调：w45+ avg_layers 单调不减（宽度铺满帽后堆深期）", avg_ok, avg_detail)
	# ④ 无断崖：相邻采样点 DPS 环比跌幅<30%
	var cliff_ok := true
	var cliff_detail := ""
	for i in range(1, _gate_rows.size()):
		var prev: Dictionary = _gate_rows[i - 1]
		var curr: Dictionary = _gate_rows[i]
		var drop := 1.0 - float(curr["dps"]) / maxf(float(prev["dps"]), 1e-9)
		if drop >= DPS_CLIFF_PCT:
			cliff_ok = false
			cliff_detail = "w%d 环比跌幅 %.1f%%（%s→%s）" % [int(curr["wave"]), drop * 100.0,
				_fmt(float(prev["dps"])), _fmt(float(curr["dps"]))]
	_check("G4 无断崖：相邻采样点 DPS 环比跌幅 <%.0f%%" % (DPS_CLIFF_PCT * 100.0),
		cliff_ok, cliff_detail)


func _assert_runtime() -> void:
	_check("T1 时长：3 跑最大单跑 %.1fs ≤ %.0fs（60 波不砍波数，仅隔波采样）"
		% [float(_run_ms) / 1000.0, RUN_BUDGET_S],
		_run_ms <= RUN_BUDGET_S * 1000.0, "ms=%.0f" % _run_ms)
