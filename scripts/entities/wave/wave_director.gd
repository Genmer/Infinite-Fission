# scripts/entities/wave/wave_director.gd
# M-04 WaveDirector（架构 §2.13）：波表驱动 + 公式 fallback + 窗口/清空/叠波调度 + 事件波。
# 数据源：WaveTableData（M-14 注入，表缺失/缺波 → 公式回退，E-08 降级不崩溃）。
# 查波顺序（分图无尽 P1 2026-08-31）：entries 主体段 → endless_entries 无尽段（表内无尽优先
# 消费）→ 表尽/无表 → 公式回退（主表既有行为不变）。
# 事件波调度（A3 §2.4）：精英散布 {8,12,16,22,24,26,28}（fallback 常量）/ Boss 逢 10；
# 无尽段（w>30，A3 §2.6）：TP=110×1.03^(w−30)、窗口 min(30+0.2(w−30),40)、精英 w mod 4==0、Boss w mod 10==0；
# 表内无尽段：构成/TP/窗口/Boss（events=BOSS 逢 5）由 endless_entries 承载。
# 编排说明（§2.17）：tick(game_delta) 由 GameLoop ⑥ 驱动；内部驱动 EnemySpawner 节流出队。
class_name WaveDirector
extends Node

var wave_table: WaveTableData = null          # M-14 注入（null → 公式 fallback）
signal shop_requested(wave: int)              # 商店波清空（events 含 SHOP → 战地黑市，M7）
var spawner: EnemySpawner = null
var registry: DataRegistry = null             # 注入（fallback 构成/敌人 id 解析）
var enemy_grid: SpaceGrid = null              # 注入（spawner.tick 转递；E-10 预留）
var current_wave: int = 0
var tp_budget: float = 0.0                    # TP = 14 + 3.2w（无尽段 110×1.03^(w−30)）
var window_left: float = 0.0                  # 18 + 0.4w（无尽段 min(30+0.2(w−30), 40)）
var buffer_left: float = 0.0                  # 波间缓冲 1s + loot_buffer 3s
var enemies_alive: int = 0
var wave_first_kill_done: bool = false        # SYN_FIRST_STRIKE 重置位
var advance_blocked: bool = false             # R62：通关收尾窗闸——true 时 BUFFER 到点不开下一波
                                               #（GameLoop 收尾窗 2.2s > 波间缓冲 1.8s，不闸则第
                                               #  final+1 波被短暂开出 → 每局通关误记 endless_depth=1）

enum WavePhase { IDLE, SPAWNING, CLEARING, BUFFER }

const SLOT2_UNLOCK_WAVE := 2                  # 槽2 解锁波（R5.12-P1 构筑提速②：原 w3 提前至 w2）

var _phase: int = WavePhase.IDLE
var _wave_elapsed: float = 0.0
var _hard_cap_left: float = 0.0
var _boss_wave: bool = false
var difficulty: int = 0                         # R72 难度档（GameLoop 开局注入；波表织入新形态敌）
var _boss_ref: Node2D = null                  # 本波 Boss 实例（boss_spawned 记录；死亡即停伴随流水）
var _boss_seen: bool = false                  # 本波 Boss 是否实际登场（false = Boss 数据缺失降级波）
var _trickle_left: float = 0.0
var _clamp_warned: bool = false               # R188 档3：钳制一次告警闸（后续仅 DebugStats 计数）
var _wave_enqueue_requests: int = 0           # R194：本波入队生成请求数（早清零请求守卫判据）
var _empty_comp_counted: bool = false         # R194：本波空构成已计数闸（守卫逐帧命中不刷计数）
var _empty_comp_errored: bool = false         # R194：空构成 push_error 会话一次闸（同 _clamp_warned 先例）
var _escort_interval: float = BOSS_TRICKLE_INTERVAL   # 本波伴随怪节奏（start_wave 解析）
var _escort_cap: int = BOSS_TRICKLE_CAP
var _escort_mix: Array[EnemyData] = []                # 本波伴随敌池（空 = 最便宜敌 fallback）
var _escort_cursor: int = 0                           # 混合轮转游标（确定性）
var _owed_shop_waves: Array[int] = []                 # D19/R199：硬上限跳波欠账的商店行
                                                      #（下一次自然 wave_cleared 一并补发）

const HARD_CAP_BONUS := 8.0                   # wave_hard_cap = spawn_window + 8s（A3 §1.3）
const INTER_WAVE_BUFFER := 0.6                # 波间缓冲（R26：1.0→0.6——「打完很久没怪」）
const LOOT_BUFFER := 1.2                       # 全清后拾取缓冲（R26：3.0→1.2——碎片磁吸秒收不再需要长窗）
const EARLY_CLEAR_WINDOW := 0.8                # R92 快清截断窗（窗口内全清→剩窗钳到 0.8s）
const WAVE_COUNT_CLAMP := 200                 # R188 档3：单波生成请求数钳制（深层无尽结构性失控——
                                              # 公式回退 count=TP/最便宜成本无钳，w233 建波单帧 41ms/
                                              # w293 221.7ms + RSS +165MB 根源；变强不变多）
# R297 T2 无尽压力基线：w>40 起 HP 压力乘区 1.5×1.15^floor((w−40)/5)（每 5 波一档，
# w41-44 档 1.5 / w45-49 档 1.725 / w60 档 2.6235）——全走乘区不加怪数（R188 先例，
# WAVE_COUNT_CLAMP 与深载红线不动）
const ENDLESS_PRESSURE_BASE := 1.5
const ENDLESS_PRESSURE_GROWTH := 1.15
const ENDLESS_PRESSURE_STEP := 5
const ENDLESS_PRESSURE_FROM_WAVE := 40        # w>40 生效（w≤40 无注入）
const BOSS_TRICKLE_INTERVAL := 2.5             # Boss 伴随怪节奏 fallback（A3 §2.4 w10 行：×1/2.5s 场上≤12）
const BOSS_TRICKLE_CAP := 12
# Boss 波伴随怪分波节奏（包 4 遗留项；真源 A3 §2.4 波表行原文：w10「Boss1+G×1/2.5s（场上≤12）」、
# w20「Boss2+R×1/2.5s（场上≤12）」、w30「Boss3+混合怪×1/2s（场上≤14）」；无尽段 Boss（w>30）沿用 w30。
# 敌种按波表 composition 首现序的基础敌池驱动（_base_enemy_pool）；表缺/池空 → 最便宜敌 fallback
#（行为与 pkg2 冻结用例一致）。
const ESCORT_RUNNER_WAVE := 20                # w20 起：伴 R（波表基础敌池第 2 首现敌）
const ESCORT_MIX_WAVE := 30                   # w30 起：混合怪 ×1/2s 场上≤14
const ESCORT_MIX_INTERVAL := 2.0
const ESCORT_MIX_CAP := 14
const ELITE_SCATTER: Array[int] = [8, 12, 16, 22, 24, 26, 28]   # A3 §2.4 精英散布（fallback）
const TP_FALLBACK := {"base": 14.0, "slope": 3.2, "elite_wave_mult": 1.25}   # A3 §1.4
const ENDLESS_FALLBACK := {
	"tp_base": 110.0, "tp_growth": 1.03, "window_base": 30.0, "window_slope": 0.2,
	"window_cap": 40.0, "elite_mod": 4, "boss_mod": 10,
}
# 无尽/表缺 Boss 回退轮换池（per-map，分图无尽延伸 P1 2026-08-31）：成员 = 各图 w10/w20
# 已用 Boss 组成（真源 = 各图波表）；键 = WaveTableData.id（无表 → main 口径不变）。
# 主表（草原）轮换 boss1~3；frost=boss1+E17 / demon=boss2+E18 / grove=boss1+E19 / swamp=boss2+E20。
# 表内 Boss 波仍以 composition 为真源（_find_boss_data 第一优先），本池仅作用于回退段。
const BOSS_ROTATION: Dictionary = {
	&"main": [&"E6_boss1", &"E6_boss2", &"E6_boss3"],
	&"frost": [&"E6_boss1", &"E17_frost_sovereign"],
	&"demon": [&"E6_boss2", &"E18_demon_lord"],
	&"grove": [&"E6_boss1", &"E19_grove_warden"],
	&"swamp": [&"E6_boss2", &"E20_swamp_hydra"],
}


func _ready() -> void:
	EventBus.enemy_killed.connect(_on_enemy_killed_event)
	EventBus.boss_spawned.connect(_on_boss_spawned)


func start_wave(p_wave: int) -> void:
	# 读表/公式生成构成 → enqueue → 波窗口/硬上限计时 → wave_started 事件
	# D19/R199：开局/重开回跳波号（start_wave 只会自然 +1 递进；restart_run 从 w1
	# 重入）→ 清上一局遗留的欠账商店行（跨局不漏发不串店）。
	if p_wave < current_wave:
		_owed_shop_waves.clear()
	current_wave = p_wave
	wave_first_kill_done = false
	_boss_wave = _is_boss_wave(p_wave)
	_boss_ref = null
	_boss_seen = false
	var rhythm := _escort_rhythm(p_wave)
	_escort_interval = float(rhythm["interval"])
	_escort_cap = int(rhythm["cap"])
	_escort_mix.clear()
	_escort_mix.assign(rhythm["mix"])            # assign 搬运（Dictionary 取出为 untyped Array）
	_escort_cursor = 0
	_wave_enqueue_requests = 0                   # R194：本波请求数归零（spawner 缺失时保持 0）
	_empty_comp_counted = false                  # R194：空构成计数/守卫随波重臂
	tp_budget = _tp_for_wave(p_wave)
	window_left = _window_for_wave(p_wave)
	_wave_elapsed = 0.0
	_hard_cap_left = window_left + HARD_CAP_BONUS
	_trickle_left = _escort_interval
	_phase = WavePhase.SPAWNING
	if spawner != null:
		var composition := _roll_composition(p_wave)
		_wave_enqueue_requests = composition.size()
		for entry in composition:
			spawner.enqueue(entry)
		if _boss_wave:
			_spawn_boss(p_wave)
	EventBus.emit_wave_started(p_wave)
	# F-19：w21 保底解锁武器槽5 / w31 保底解锁武器槽6（R183 帽扩 6——Boss 未击杀兜底；
	# 玩家侧 unlock_slot 幂等且受难度帽截断：普通帽 5 内 w31 无效）
	if p_wave >= 31:
		EventBus.emit_slot_unlocked(6)
	if p_wave >= 21:
		EventBus.emit_slot_unlocked(5)


func tick(p_game_delta: float) -> void:
	# 窗口计时 → 硬上限强制叠波 → Boss 伴随怪流水 → 清空检测 → wave_cleared → 缓冲 → 下一波
	if spawner == null:
		return
	enemies_alive = spawner.active_count()
	match _phase:
		WavePhase.SPAWNING, WavePhase.CLEARING:
			_wave_elapsed += p_game_delta
			_hard_cap_left -= p_game_delta
			spawner.tick(p_game_delta, enemy_grid)
			window_left -= p_game_delta
			# R92 快清快开（用户反馈「打太快怪卡挺久才出来」）：窗口内已全清（非 Boss 波
			# ——Boss 波有伴随怪流水语义）→ 剩余窗口截断到 0.8s，不再干等整个刷怪窗。
			# R194 零请求守卫（bug#4 RC3 静默降级可见化）：本波入队请求 == 0（构成空/
			# 注册表空 → 无怪可刷）时不钳早清窗——走满窗 + 波间缓冲自然推波（原口径
			# 0.8s + 1.8s ≈ 2.6s/波静默狂涨零怪）；计数 + push_error 会话一次。R92/R26
			# 常量不动（有请求波早清语义原样）。
			if _phase == WavePhase.SPAWNING and not _boss_wave 					and spawner.queue_empty() and spawner.active_count() == 0:
				if _wave_enqueue_requests == 0:
					if not _empty_comp_counted:
						_empty_comp_counted = true
						DebugStats.count(&"wave_empty_composition")
						if not _empty_comp_errored:
							_empty_comp_errored = true
							push_error("[WaveDirector] 波 %d 零生成请求（构成空/注册表空）——R92 早清钳禁用，走满窗+缓冲（诊断 counter=wave_empty_composition）" % current_wave)
				else:
					window_left = minf(window_left, EARLY_CLEAR_WINDOW)
			if window_left <= 0.0:
				window_left = 0.0
				_phase = WavePhase.CLEARING
			# Boss 波伴随怪流水（Boss 存活期间刷，A3 §2.4 语义；审查 Fix 3：此前无存活闸，
			# Boss 死后仍刷满 12 只 → 清空判据永不可达 → wave_cleared 永不派发）。
			# Boss 数据缺失的降级波（_boss_seen=false）保持旧流水口径（降级不崩溃）
			if _boss_wave and _escort_gate_open():
				_trickle_left -= p_game_delta
				if _trickle_left <= 0.0 and spawner.active_count() < _escort_cap:
					var companion := _next_companion()
					if companion != null:
						# R298 债①：伴随流水注无尽压力键（此前无键——Boss 波伴随怪压力裸奔）
						var companion_entry := {"data_id": companion.id, "wave": current_wave, "tags": 0}
						_apply_endless_pressure_entry(companion_entry, current_wave)
						spawner.enqueue(companion_entry)
					_trickle_left = _escort_interval
			# 硬上限：到时未清完强制叠波（压力叠加，不清场直接开下一波）
			if _hard_cap_left <= 0.0:
				_record_owed_shop(current_wave)     # D19/R199：跳波不丢商店行（记欠账）
				start_wave(current_wave + 1)
				return
			# 清空检测：窗口结束 + 队列排空 + 场上清空
			if _phase == WavePhase.CLEARING and spawner.queue_empty() and spawner.active_count() == 0:
				EventBus.emit_wave_cleared(current_wave)
				# 战地黑市（M7）：本波 events 含 SHOP → 请求开店（GameLoop 仲裁开面板）
				var shop_entry := _table_entry(current_wave)
				if shop_entry != null and shop_entry.events.has(&"SHOP"):
					shop_requested.emit(current_wave)
				_drain_owed_shops()                 # D19/R199：补发欠账商店行（同口同源）
				# F-19：w2 槽2（R183 开局默认已 2——留作旧档兜底）/ w7 波后解锁槽3
				if current_wave == SLOT2_UNLOCK_WAVE:
					EventBus.emit_slot_unlocked(2)
				elif current_wave == 7:
					EventBus.emit_slot_unlocked(3)
				buffer_left = INTER_WAVE_BUFFER + LOOT_BUFFER
				_phase = WavePhase.BUFFER
		WavePhase.BUFFER:
			buffer_left -= p_game_delta
			if buffer_left <= 0.0 and not advance_blocked:
				start_wave(current_wave + 1)
		_:
			pass


func _record_owed_shop(p_wave: int) -> void:
	# D19/R199：硬上限跳波时，被跳波次的波表 SHOP 行不再静默丢失——记「欠账商店行」，
	# 随下一次自然 wave_cleared 一并补发 shop_requested（战前补给/黑市排程两口由
	# GameLoop 挂在 wave_cleared 上，自然清波照常触发、延迟不丢；本口只补波表 SHOP
	# 行语义）。重复跳过同一波幂等去重。
	var entry := _table_entry(p_wave)
	if entry != null and entry.events.has(&"SHOP") and not _owed_shop_waves.has(p_wave):
		_owed_shop_waves.append(p_wave)


func _drain_owed_shops() -> void:
	# D19/R199：补发欠账商店行（与当波自己的 SHOP 行同信号同口；同帧多口时消费侧
	# PLAYING 仲裁只开一面、后发自然让位——不崩溃、不重复扣账）。
	while not _owed_shop_waves.is_empty():
		shop_requested.emit(_owed_shop_waves.pop_front())


func on_enemy_killed(p_enemy: Node2D) -> void:
	# 存活计数由 tick 从 spawner 刷新（无漂移）；Boss 掉落武器槽（F-19）；首杀位重置
	if not wave_first_kill_done:
		wave_first_kill_done = true
	var enemy_tags := int(p_enemy.get("tags")) if p_enemy.get("tags") != null else 0
	if (enemy_tags & GameConst.TAG_BOSS) != 0:
		if current_wave >= 30:
			EventBus.emit_slot_unlocked(6)      # R183：Boss3 掉落武器槽6（帽 6 难度可用）
		elif current_wave >= 20:
			EventBus.emit_slot_unlocked(5)      # Boss2 击杀提前解锁（F-19）
		elif current_wave >= 10:
			EventBus.emit_slot_unlocked(4)      # Boss1 掉落武器槽4（F-19）


func _on_enemy_killed_event(p_enemy: Node2D) -> void:
	on_enemy_killed(p_enemy)


func _on_boss_spawned(p_enemy: Node2D) -> void:
	# Boss 登场记录（伴随流水存活闸的真源；spawner 实际生成时派发）
	if _boss_wave:
		_boss_ref = p_enemy
		_boss_seen = true


func _escort_gate_open() -> bool:
	# 伴随流水闸：Boss 未登场（数据缺失降级波）→ 保持旧流水口径；已登场 → Boss 存活才刷
	#（dead 置位先于 enemy_killed 派发，同帧即关闸——Boss 死 → 停刷 → active 可清零）
	if not _boss_seen:
		return true
	return is_instance_valid(_boss_ref) and not bool(_boss_ref.get("dead"))


func _roll_composition(p_wave: int) -> Array[Dictionary]:
	# 表驱动优先，表缺失回退公式（TP 逐类扣减）；返回逐敌生成请求数组。
	# R188 档3：两路径出口统一过 _clamp_wave_count（单波请求 ≤200，溢出转 HP/攻乘区）
	var out: Array[Dictionary] = []
	var entry := _table_entry(p_wave)
	if entry != null:
		for comp in entry.composition:
			var id := StringName(String(comp.get("enemy_id", "")))
			var count := int(comp.get("count", 0))
			var tags := int(comp.get("tags", 0))
			# D18/R199：表行 Boss 位不再随表行入队（此前表行 1 只 + _spawn_boss 1 只 =
			# 每图 Boss 波实刷 2 只满血 Boss；对齐公式回退路 `if _boss_wave: return out`
			# 守卫语义）——TAG_BOSS 敌唯一投放口收敛到 _spawn_boss（登场位/掉槽/TAG_BOSS
			# 语义随迁；波表行 Boss 位 tags=6 的 TAG_FINAL_BOSS 收官规格由 _spawn_boss
			# 合并保留，见 :_spawn_boss）。
			if _is_comp_boss(id):
				continue
			for i in range(count):
				out.append({"data_id": id, "wave": p_wave, "tags": tags})
		_apply_difficulty_weave(out, p_wave)   # R72 难度织入（普通零改动）
		_clamp_wave_count(out, p_wave)
		_apply_endless_pressure(out, p_wave)   # R297：w>40 无尽压力基线（表驱动出口）
		return out
	# —— 公式 fallback：最便宜敌填满 TP 预算（floor 扣减）；Boss 波伴随怪由 tick 流水补 ——
	# R188 档3：钳制在构环前（O(count) 建波结构性消除——w293 曾 ~44k 请求单帧 221.7ms，
	# 事后 resize 仍是 O(count)，必须在 append 环前收口）
	if _boss_wave:
		return out
	var cheapest := _cheapest_enemy()
	if cheapest == null:
		# R194 空构成诊断（P0-4）：注册表无敌人数据 → 本波构成必空。R198（r194-1 单源化）：
		# 此处原复用 wave_empty_composition 与 tick 守卫侧（start_wave 后零请求）双写同名
		# 计数器——空数据波单波计 2（回退分支 1 次 + 守卫 1 次），计数语义漂移。改独立
		# 计数器 wave_composition_registry_empty（DebugStats.count 直创无预声明面），
		# wave_empty_composition 单源归 tick 守卫侧（每波恰 1 次，_empty_comp_counted 旗）。
		# push_warning 保留（逐波降级提示）。
		DebugStats.count(&"wave_composition_registry_empty")
		push_warning("[WaveDirector] 注册表无敌人数据，波 %d 公式构成为空（降级不崩溃）" % p_wave)
		return out
	var raw_count := int(tp_budget / maxf(cheapest.tp_cost, 0.01))
	var count := mini(raw_count, WAVE_COUNT_CLAMP)
	for i in range(count):
		out.append({"data_id": cheapest.id, "wave": p_wave, "tags": 0})
	# 精英散布（fallback 按 A3 §2.4 常量集；精英模板乘区在 Enemy.spawn 生效）。
	# N09/R199：改入带 elite_mult 模板的真精英（表内精英波同款 E5_elite 优先，与表内
	# 精英波强度对齐）；注册表无模板精英（测试桩/降级）→ 回退旧最便宜敌挂标口径
	#（降级不崩溃）。
	if _is_elite_wave(p_wave):
		var elite := _elite_template_enemy()
		var elite_id: StringName = elite.id if elite != null else cheapest.id
		out.append({"data_id": elite_id, "wave": p_wave, "tags": GameConst.TAG_ELITE})
	# N07/R199：R72 难度织入补供——主体波表用尽后的公式 fallback 波（主图 w41 起、
	# frost/demon/grove 主题图 w31 起、swamp w37 起）此前静默断供，高难无尽后期退化
	# 为纯杂兵洪流；对齐表驱动分支「织入 → 压力乘区」出口次序。
	_apply_difficulty_weave(out, p_wave)
	if raw_count > count:
		_apply_wave_pressure(out, float(raw_count) / float(WAVE_COUNT_CLAMP), p_wave)
	_apply_endless_pressure(out, p_wave)   # R297：w>40 无尽压力基线（公式出口，取 max 融合）
	return out


func _apply_wave_pressure(p_out: Array[Dictionary], p_pressure: float, p_wave: int) -> void:
	# R188 档3：钳后波内全体挂 HP/攻乘区（「变强不变多」——乘区经请求字典 "pressure" 键
	# 下发，EnemySpawner 出生管线单次应用；总血量预算守恒、攻击 √p 折算防单触秒杀）
	for entry in p_out:
		entry["pressure"] = p_pressure
	DebugStats.count(&"wave_count_clamped")
	if not _clamp_warned:                     # 一次告警（深层无尽段每波钳制不刷屏；计数持续可拉）
		_clamp_warned = true
		push_warning("[WaveDirector] 波 %d 生成请求钳制 →%d（溢出转 HP×%.2f/攻×%.2f）——后续钳制仅计数" % [
			p_wave, WAVE_COUNT_CLAMP, p_pressure, sqrt(p_pressure)])


func _endless_pressure_for(p_wave: int) -> float:
	# R297 无尽压力基线读口：1.5×1.15^floor((w−40)/5)，w≤40 恒 1.0（无注入哨兵）
	if p_wave <= ENDLESS_PRESSURE_FROM_WAVE:
		return 1.0
	var tiers := (p_wave - ENDLESS_PRESSURE_FROM_WAVE) / ENDLESS_PRESSURE_STEP   # int 整除 = floor
	return ENDLESS_PRESSURE_BASE * pow(ENDLESS_PRESSURE_GROWTH, float(tiers))


func _apply_endless_pressure(p_out: Array[Dictionary], p_wave: int) -> void:
	# R297：w>40 构波出口全体 entry 注入无尽压力（与 R188 count 钳乘区同 "pressure" 键
	# ——取 max 不覆盖既有更强压力；消费侧 enemy_spawner 出生管线既有 HP×p/攻×√p）
	if _endless_pressure_for(p_wave) <= 1.0:
		return
	for entry in p_out:
		_apply_endless_pressure_entry(entry, p_wave)


func _apply_endless_pressure_entry(p_entry: Dictionary, p_wave: int) -> void:
	# R298 债①单点注入：Boss 本体（_spawn_boss）与伴随流水（tick）两口共用——此前两口
	# 均不注键，旗舰关反而最松；w≤40 恒 1.0 不注键（c7 语义保持），max 融合同上
	var pr := _endless_pressure_for(p_wave)
	if pr <= 1.0:
		return
	var existing: Variant = p_entry.get("pressure", null)
	var cur := 1.0 if existing == null else float(existing)
	p_entry["pressure"] = maxf(cur, pr)


func _clamp_wave_count(p_out: Array[Dictionary], p_wave: int) -> void:
	# R188 档3 深层无尽结构钳制（表驱动路径出口）：authored composition 超帽 → 收缩到
	# ≤200 + 溢出转 HP/攻乘区（公式路径已在构环前钳制，不经此处——O(count) 建波消除）
	if p_out.size() <= WAVE_COUNT_CLAMP:
		return
	_apply_wave_pressure(p_out, float(p_out.size()) / float(WAVE_COUNT_CLAMP), p_wave)
	p_out.resize(WAVE_COUNT_CLAMP)


func _apply_difficulty_weave(p_out: Array[Dictionary], p_wave: int) -> void:
	# R72 难度织入（用户裁定「新形态怪分摊到困难和地狱」）：普通局波表零改动；
	# 困难起把新形态敌混入每波伴随；地狱全量 + 更高频 + 高波精英化。普通波表
	# 语义不变（同表复用——用户「复用这些关卡」）
	if difficulty < GameConst.Difficulty.HARD:
		return
	var pool: Array[StringName] = [&"E25_phase_bomber", &"E26_shield_lancer", &"E28_hexcaster"]
	if p_wave >= 6:
		pool.append(&"E29_longbowhawk")        # 长弓：中波解锁（前几波走位教学期不压满）
	if difficulty >= GameConst.Difficulty.HELL:
		pool.append(&"E27_warden_orb")
		pool.append(&"E30_hellfire_revenant")
	var extra := 2 if difficulty == GameConst.Difficulty.HARD else 4
	if _boss_wave:
		extra = maxi(extra / 2, 1)             # Boss 波伴随减半（Boss 本体已是主威胁）
	for k in range(extra):
		p_out.append({"data_id": _weave_pick(pool), "wave": p_wave, "tags": 0})
	# 地狱高波：最后一只伴随怪精英化（新形态 + 精英词缀 = 组合压力）
	if difficulty >= GameConst.Difficulty.HELL and p_wave >= 8 and not _boss_wave and not p_out.is_empty():
		p_out[p_out.size() - 1]["tags"] = int(GameConst.TAG_ELITE)


const _WEAVE_WEIGHT_E28 := 2                        # R251 咒术师织入权重（其余池成员 3）
const _WEAVE_WEIGHT_REST := 3


func _weave_pick(p_pool: Array[StringName]) -> StringName:
	# R251 需求② 织入加权随机（原均匀 `pool[randi() % size]` 退役）：E28_hexcaster
	# 权重 2、其余成员权重 3——「法师还是巫师兵」降频主刀之一。池成员与顺序零改动
	#（R72 ≥ 阈值锁：extra/池总量/普通局 return 均不动，只降 E28 被抽中份额）。
	# 池中无 E28 时退化为均匀（权重全等——普通局不触本路径，防御口径）。
	var total := 0
	for id in p_pool:
		total += _WEAVE_WEIGHT_E28 if id == &"E28_hexcaster" else _WEAVE_WEIGHT_REST
	if total <= 0:
		return p_pool[randi() % p_pool.size()]
	var roll := randi() % total
	for id in p_pool:
		roll -= _WEAVE_WEIGHT_E28 if id == &"E28_hexcaster" else _WEAVE_WEIGHT_REST
		if roll < 0:
			return id
	return p_pool[p_pool.size() - 1]


func _tp_for_wave(p_wave: int) -> float:
	# 波威胁预算：表 tp_override 优先 → 公式（14+3.2w；精英波 ×1.25）→ 无尽段 110×1.03^(w−30)
	var entry := _table_entry(p_wave)
	if entry != null and entry.tp_override > 0.0:
		return entry.tp_override
	var base := float(TP_FALLBACK["base"])
	var slope := float(TP_FALLBACK["slope"])
	var elite_mult := float(TP_FALLBACK["elite_wave_mult"])
	if wave_table != null and not wave_table.tp_formula.is_empty():
		base = float(wave_table.tp_formula.get("base", base))
		slope = float(wave_table.tp_formula.get("slope", slope))
		elite_mult = float(wave_table.tp_formula.get("elite_wave_mult", elite_mult))
	if p_wave > 30:
		var endless := _endless_params(p_wave)
		return float(endless["tp_base"]) * pow(float(endless["tp_growth"]), float(p_wave - 30))
	var tp := base + slope * float(p_wave)
	if _is_elite_wave(p_wave):
		tp *= elite_mult                     # 含精英的波 ×1.25（A3 §1.4）
	return tp


func _window_for_wave(p_wave: int) -> float:
	# 波窗口：表 window 优先 → 18+0.4w → 无尽段 min(30+0.2(w−30), 40)
	var entry := _table_entry(p_wave)
	if entry != null and entry.window > 0.0:
		return entry.window
	if p_wave > 30:
		var endless := _endless_params(p_wave)
		return minf(float(endless["window_base"]) + float(endless["window_slope"]) * float(p_wave - 30),
			float(endless["window_cap"]))
	return 18.0 + 0.4 * float(p_wave)


func _endless_params(p_wave: int) -> Dictionary:
	# 无尽段参数（w>30；A3 §2.6）：表 endless 覆写 fallback 常量
	var endless := ENDLESS_FALLBACK.duplicate()
	if wave_table != null and not wave_table.endless.is_empty():
		for key in wave_table.endless:
			endless[key] = wave_table.endless[key]
	return endless


func _is_boss_wave(p_wave: int) -> bool:
	# Boss 逢 10：表 events 含 BOSS 标记优先；表缺波/无表 → w mod 10 == 0
	var entry := _table_entry(p_wave)
	if entry != null:
		return entry.events.has(&"BOSS")
	return p_wave > 0 and p_wave % 10 == 0


func _is_elite_wave(p_wave: int) -> bool:
	# 精英散布：表驱动时由表构成承载（此处不判）；fallback 按 A3 §2.4 集合 / 无尽段 w mod 4==0
	if _table_entry(p_wave) != null:
		return false
	if p_wave > 30:
		var elite_mod := int(ENDLESS_FALLBACK["elite_mod"])
		if wave_table != null and not wave_table.endless.is_empty():
			elite_mod = int(wave_table.endless.get("elite_mod", elite_mod))
		return p_wave % elite_mod == 0 and not _is_boss_wave(p_wave)
	return ELITE_SCATTER.has(p_wave)


func _table_entry(p_wave: int) -> WaveEntryData:
	# 波表条目（分图无尽 P1：entries 主体段优先 → endless_entries 无尽段 → 均缺失 → null
	# → 调用方走公式 fallback；剔除波同口径，E-08）
	if wave_table == null:
		return null
	for entry in wave_table.entries:
		if entry.index == p_wave:
			return entry
	for entry in wave_table.endless_entries:
		if entry.index == p_wave:
			return entry
	return null


func _escort_rhythm(p_wave: int) -> Dictionary:
	# Boss 波伴随怪节奏（分波驱动；真源 A3 §2.4 波表三行，见常量块注释）。
	# 敌种：波表基础敌池切片；表缺/池空 → mix 空 → _next_companion 走最便宜敌 fallback（pkg2 兼容）。
	var pool := _base_enemy_pool()
	if pool.is_empty():
		return {"interval": BOSS_TRICKLE_INTERVAL, "cap": BOSS_TRICKLE_CAP, "mix": []}
	if p_wave >= ESCORT_MIX_WAVE:
		# w30+（含无尽 Boss）：混合怪 ×1/2s 场上≤14（全池轮转）
		return {"interval": ESCORT_MIX_INTERVAL, "cap": ESCORT_MIX_CAP, "mix": pool}
	if p_wave >= ESCORT_RUNNER_WAVE:
		# w20~29：伴 R（波表基础敌池第 2 首现敌 = 疾冲者；池不足 2 种时取末位）×1/2.5s ≤12
		return {"interval": BOSS_TRICKLE_INTERVAL, "cap": BOSS_TRICKLE_CAP,
			"mix": [pool[mini(1, pool.size() - 1)]]}
	# w10~19（及其它 Boss 波）：伴 G（池首个基础敌）×1/2.5s ≤12
	return {"interval": BOSS_TRICKLE_INTERVAL, "cap": BOSS_TRICKLE_CAP, "mix": [pool[0]]}


func _base_enemy_pool() -> Array[EnemyData]:
	# 波表 composition 首现序的基础敌池（排除 Boss / 精英模板敌；悬空 id 跳过）
	var out: Array[EnemyData] = []
	if wave_table == null or registry == null:
		return out
	var seen: Dictionary = {}
	var entries: Array = wave_table.entries.duplicate()
	entries.sort_custom(func(a: WaveEntryData, b: WaveEntryData) -> bool: return a.index < b.index)
	for entry in entries:
		for comp in entry.composition:
			var id := StringName(String(comp.get("enemy_id", "")))
			if seen.has(id):
				continue
			seen[id] = true
			var e := registry.get_enemy(id)
			if e == null or (e.tags & GameConst.TAG_BOSS) != 0:
				continue
			if not e.elite_mult.is_empty():
				continue                       # 精英模板敌不入伴随池（A3 波表伴随仅基础怪）
			out.append(e)
	return out


func _next_companion() -> EnemyData:
	# 伴随怪选取：mix 池轮转（混合怪/单一种类）；池空 → 最便宜敌 fallback（pkg2 冻结行为）
	if not _escort_mix.is_empty():
		var e := _escort_mix[_escort_cursor % _escort_mix.size()]
		_escort_cursor += 1
		return e
	return _cheapest_enemy()


func _cheapest_enemy() -> EnemyData:
	# 注册表内 tp_cost 最低敌人（同价按 id 排序——确定性）
	if registry == null:
		return null
	var best: EnemyData = null
	for id in registry.enemies:
		var e: EnemyData = registry.enemies[id]
		if e == null or e.tp_cost <= 0.0:
			continue
		if best == null or e.tp_cost < best.tp_cost or (e.tp_cost == best.tp_cost and String(e.id) < String(best.id)):
			best = e
	return best


func _elite_template_enemy() -> EnemyData:
	# N09/R199：fallback 精英波真精英选取——表内精英波同款 E5_elite 优先（×4.2 模板，
	# A3 §1.2 精英恒等式锚 72×4.2=302.4；main w22/w24/w26/w28 与 endless 精英位同源）；
	# 注册表无 E5 → 任意 elite_mult 模板真精英里 tp_cost 最低者（同价按 id 排序，
	# 确定性）；全无（测试桩/降级）→ null，调用方回退旧口径。
	# 假精英根因：最便宜杂兵 elite_mult={}，挂 TAG_ELITE 只有词缀+皇冠+1.55×视觉，
	# 血/伤不吃模板（Enemy.spawn 以 elite_mult 非空为第二门）。
	if registry == null:
		return null
	var e5: EnemyData = registry.get_enemy(&"E5_elite")
	if e5 != null and not e5.elite_mult.is_empty():
		return e5
	var best: EnemyData = null
	for id in registry.enemies:
		var e: EnemyData = registry.enemies[id]
		if e == null or e.tp_cost <= 0.0 or e.elite_mult.is_empty():
			continue
		if best == null or e.tp_cost < best.tp_cost or (e.tp_cost == best.tp_cost and String(e.id) < String(best.id)):
			best = e
	return best


func _is_comp_boss(p_id: StringName) -> bool:
	# D18/R199：表行敌人是否 Boss 位（TAG_BOSS 敌唯一投放口 = _spawn_boss）。
	# 注册表缺失/悬空 id → 无法判别，保持旧入队口径（降级不崩溃，与 _find_boss_data
	# 的 null 警告路径一致）。
	if registry == null:
		return false
	var e := registry.get_enemy(p_id)
	return e != null and (e.tags & GameConst.TAG_BOSS) != 0


func _spawn_boss(p_wave: int) -> void:
	# Boss 波：Boss 入列（boss_spawned 事件由 spawner 实际生成时派发）
	var boss := _find_boss_data(p_wave)
	if boss == null:
		push_warning("[WaveDirector] Boss 数据缺失（波 %d）：降级为伴随怪流水波" % p_wave)
		return
	var size := Vector2(720.0, 1280.0)
	if GameConfig.balance != null:
		size = Vector2(GameConfig.balance.res_logic)
	# D18/R199：Boss 唯一投放口后，波表行 Boss 位 tags 语义随迁——TAG_FINAL_BOSS 收官
	# 规格（×5.0 登场）由行 tags=6 承载（main/frost/demon/grove 既有行为保持，swamp
	# w30 随 N10 补齐）；无表回退路无行可读 → 维持 boss.tags | TAG_BOSS 原口径。
	var boss_tags := int(boss.tags) | GameConst.TAG_BOSS
	var entry := _table_entry(p_wave)
	if entry != null:
		for comp in entry.composition:
			if StringName(String(comp.get("enemy_id", ""))) == boss.id:
				boss_tags |= int(comp.get("tags", 0))
				break
	# R289 修轮 2（评审 P2-4）：优先入队——深载 40 帽下 Boss 不被整波小怪排后。
	# R289 修轮 4（评审 P1-2）：优先仅深载生效——boost 关/桌面/headless 仍追加队尾，
	# 「boost 关侧逐位不变」承重墙不被全局行为变更击穿。
	# R298 债①：Boss 本体注无尽压力键（此前 _spawn_boss 入队无键——w50/w60 旗舰关压力裸奔）
	var boss_entry := {
		"data_id": boss.id,
		"wave": p_wave,
		"tags": boss_tags,
		"pos": Vector2(size.x * 0.5, size.y * 0.12),
	}
	_apply_endless_pressure_entry(boss_entry, p_wave)
	spawner.enqueue(boss_entry, PerfGovernor.deep_load())


func _find_boss_data(p_wave: int) -> EnemyData:
	# Boss 数据选取：波表 composition 内的 TAG_BOSS 敌优先——composition 即该图 Boss 波
	# 名额的真源（P1「每图专属 Boss」2026-08-31 + 分图无尽 P1：主体段 w10/w20 与无尽段
	# 逢 5 Boss 波均在表内编入本图 Boss）。表缺/无表/composition 无 Boss 条目（公式
	# fallback 波/表尽段）→ per-map 轮换池（BOSS_ROTATION，按 wave_table.id 取；无表 →
	# main）按 id 排序逢 10 轮换（slot = (w/10 − 1) % 池深；主表 w10/20/30 选取与旧版一致）。
	if registry == null:
		return null
	var entry := _table_entry(p_wave)
	if entry != null:
		for comp in entry.composition:
			var e := registry.get_enemy(StringName(String(comp.get("enemy_id", ""))))
			if e != null and (e.tags & GameConst.TAG_BOSS) != 0:
				return e
	var pool_ids: Array = BOSS_ROTATION.get(_rotation_key(), BOSS_ROTATION[&"main"])
	var bosses: Array[EnemyData] = []
	for pid: Variant in pool_ids:
		var e := registry.get_enemy(StringName(String(pid)))
		if e != null and (e.tags & GameConst.TAG_BOSS) != 0:
			bosses.append(e)
	if bosses.is_empty():
		# per-map 池在注册表全缺（测试桩注册表/自定义 Boss id）→ 旧全局口径回退：
		# 注册表全部 TAG_BOSS 敌按 id 排序轮换（pkg2 冻结行为兼容）
		for id in registry.enemies:
			var global_e: EnemyData = registry.enemies[id]
			if global_e != null and (global_e.tags & GameConst.TAG_BOSS) != 0:
				bosses.append(global_e)
	if bosses.is_empty():
		return null
	bosses.sort_custom(func(a: EnemyData, b: EnemyData) -> bool: return String(a.id) < String(b.id))
	var slot := (p_wave / 10 - 1) % bosses.size()
	return bosses[slot]


func _rotation_key() -> StringName:
	# 回退轮换池键：当前波表 id（无表 → main——pkg2 无表 Boss 波口径不变）
	return wave_table.id if wave_table != null else &"main"
