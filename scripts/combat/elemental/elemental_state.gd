# scripts/combat/elemental/elemental_state.gd
# M-11 ElementalState（架构 §2.10）：单敌状态容器（A2 §4.1 附着—衰减—触发—消耗）。
# · gauges：附着计量 G（8 槽，下标 = GameConst.Element 枚举值直索引：KIN=0 槽恒 0 弃用，
#   FIR/ICE/LTG = 1/2/3，HYD/ANE/GEO/DEN = 4/5/6/7（R192 追加不重排）；容量 100。
#   满槽语义分派：旧三元素清槽并触发状态（F19/F20 稳态免疫线）；新四元素满槽钳制
#   GAUGE_MAX 存续不清零不触发——纯反应载体（燃料），消耗走 clear_element）。
# · 状态运行时：点燃 DOT（15%ATK/0.5s×3s，层 ≤5——第 6 次附着拒绝）；寒滞（−40% 移速）
#   + 易伤（×1.25 独立乘区，vuln 池注入）；二次满槽 → 完全冻结 1.2s（定身，受 immune_mask）；
#   感电连锁参数（3 目标/160px/35%每跳/深度 2 衰减 60%——执行在 ElementalSystem）。
# · λ 比例衰减：G *= (1 − λ_ele×dt)（F-22；λ 数组真源 BalanceTables.element_decay_lambda）。
# · 绽放载体（R192）：bloom_timer/bloom_snapshot_atk（HYD+DEN 延迟 AoE 快照）——tick 推进，
#   consume_bloom_expired 到期消费（照 consume_superconduct_expired 模式，调度在 ElementalSystem）。
# · 超导账本（M0 修复）：superconduct_delta 记录本次削抗幅度——激活期重触只刷新时长
#   （不重扣）；到期由系统按记录 delta 恢复一次（净 0，修原 +0.3 硬编码不对称）。
class_name ElementalState
extends RefCounted

const GAUGE_MAX: float = 100.0
# 满槽触发码（apply 返回值；0 = 无状态触发）
const TRIGGER_NONE: int = 0
const TRIGGER_BURN: int = 1
const TRIGGER_CHILL: int = 2
const TRIGGER_FREEZE: int = 3
const TRIGGER_SHOCK: int = 4

var gauges: Array[float] = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]  # 元素枚举直索引（KIN 槽恒 0 弃用）：FIR/ICE/LTG = 1/2/3，HYD/ANE/GEO/DEN = 4/5/6/7
var immune_mask: int = 0                       # 宿主 Enemy 注入（F-17 免疫矩阵）
# 状态运行时
var burn_layers: int = 0                       # ≤5（第 6 次附着拒绝）
var burn_timer: float = 0.0
var dot_tick_left: float = 0.5                 # 每 0.5s 一跳
var burn_tick: float = 0.5                     # 跳伤间隔快照（触发期写入）
var burn_dot_ratio: float = 0.15               # DOT 比例（ELE_IGNITE 层 2 → 0.22 覆写）
var burn_snapshot_atk: float = 0.0             # 攻击者面板快照 S（15%ATK 基数）
var chill_timer: float = 0.0                   # 寒滞（移速 −40%）
var chill_slow: float = 0.4
var freeze_timer: float = 0.0                  # 完全冻结（定身，受 immune_mask）
var vuln_timer: float = 0.0                    # 易伤 ×1.25（目标侧独立乘区）
var vuln_mult: float = 1.25
var shock_chain_cd: float = 0.0
var shock_chain_targets: int = 3               # ELE_SHOCK 层 2 → 4 覆写
var shock_chain_decay: float = 0.6             # 感电每跳衰减（ELE_SHOCK 层 2 质变 → 0.75 覆写）
var burn_spread_radius: float = 0.0            # 点燃蔓延半径（ELE_IGNITE 层 2 质变 → 燃烧者死亡传火；0=未启用）
var reaction_cd: Dictionary = {}               # rxn -> 剩余（cd_rxn=2s；到期键 erase）
var superconduct_left: float = 0.0             # 超导削抗剩余（−30% 全抗，6s）
var superconduct_active: bool = false
var superconduct_delta: float = 0.0            # M0：本次削抗幅度记录（到期按此恢复一次；重触不叠记）
var last_attach_snapshot: float = 0.0          # 最近一次附着的攻击者面板快照（过载 120%ATK 基数）
var bloom_timer: float = 0.0                   # R192 绽放延迟臂剩余（HYD+DEN 触发时置位）
var bloom_snapshot_atk: float = 0.0            # 绽放爆发快照面板 S_snap
var bloom_active: bool = false                 # 绽放调度标记（照 superconduct_active 模式）
var _chill_from_full: bool = false             # 寒滞已由满槽触发（二次满槽 → 冻结判定位）
var _expired_scratch: Array = []                # R202 ⑧：反应 CD 到期键暂存复用（原每次
                                               # tick 新建 []——空 CD 稳态下逐宿主逐帧分配；
                                               # 成员缓冲 clear+append 容量复用零稳态分配）


func apply(p_element: int, p_value: float, p_snapshot: float = 0.0,
		p_overrides: Dictionary = {}) -> int:
	# 附着：计量累计 → 满槽分派（快照为攻击者面板 S）。
	# 守卫按枚举界（KIN 槽弃用 + 越界拒绝——新元素扩容后仍封闭）
	if p_element <= GameConst.Element.KIN or p_element >= GameConst.Element.size():
		return TRIGGER_NONE
	if p_snapshot > 0.0:
		last_attach_snapshot = p_snapshot
	gauges[p_element] = minf(gauges[p_element] + maxf(p_value, 0.0), GAUGE_MAX * 2.0)
	if gauges[p_element] < GAUGE_MAX:
		return TRIGGER_NONE
	# 满槽分派按元素身份（禁按返回码分支——免疫/层满拒绝与触发共用 TRIGGER_NONE）：
	# 旧三元素 = 清槽 → _trigger（逐字节不变）；新四元素 = 钳制 GAUGE_MAX 存续为反应燃料
	if p_element <= GameConst.Element.LTG:
		gauges[p_element] = 0.0
		return _trigger(p_element, p_overrides)
	gauges[p_element] = GAUGE_MAX
	return TRIGGER_NONE


func tick(p_game_delta: float, p_decay_lambdas: Array[float], p_facs: PackedFloat64Array = PackedFloat64Array()) -> void:
	# λ 比例衰减（F-22）+ 全部状态计时
	# 槽 0（KIN）弃用跳过；λ 数组真源 BalanceTables.element_decay_lambda 为 7 项
	# （FIR..DEN，无 KIN 位）——槽 i≥1 取 p_decay_lambdas[i − 1]，欠长槽兜底 0.35。
	# p_facs 满 7 项 = 系统侧本步算好的因子；空数组走原逐槽算式（直调方旧签名兼容）。
	for i in range(1, gauges.size()):
		if p_facs.size() >= 7:
			gauges[i] *= p_facs[i - 1]
		else:
			var lambda := 0.35
			if i - 1 < p_decay_lambdas.size():
				lambda = p_decay_lambdas[i - 1]
			gauges[i] *= maxf(1.0 - lambda * p_game_delta, 0.0)
	if burn_timer > 0.0:
		burn_timer = maxf(burn_timer - p_game_delta, 0.0)
		dot_tick_left -= p_game_delta
		if burn_timer <= 0.0:
			burn_layers = 0               # 燃尽：层清零（重复附着重新累计）
	if chill_timer > 0.0:
		chill_timer = maxf(chill_timer - p_game_delta, 0.0)
		if chill_timer <= 0.0:
			_chill_from_full = false
	freeze_timer = maxf(freeze_timer - p_game_delta, 0.0)
	vuln_timer = maxf(vuln_timer - p_game_delta, 0.0)
	shock_chain_cd = maxf(shock_chain_cd - p_game_delta, 0.0)
	# 反应 CD：到期键 erase（字典回落——长期局 CD 键不再常驻）
	# R202 ⑧：is_empty 守卫（多数帧无 CD 键——空字典迭代+缓冲清空直接跳过）+ 成员缓冲复用
	if not reaction_cd.is_empty():
		_expired_scratch.clear()
		for rxn in reaction_cd:
			reaction_cd[rxn] = maxf(float(reaction_cd[rxn]) - p_game_delta, 0.0)
			if float(reaction_cd[rxn]) <= 0.0:
				_expired_scratch.append(rxn)
		for rxn in _expired_scratch:
			reaction_cd.erase(rxn)
	if superconduct_active:
		superconduct_left = maxf(superconduct_left - p_game_delta, 0.0)
	if bloom_timer > 0.0:
		bloom_timer = maxf(bloom_timer - p_game_delta, 0.0)   # 绽放延迟臂推进


func get_speed_factor() -> float:
	# 寒滞/冻结 → 0.6 / 0.0（行为修正；Boss 免疫定身但保留减速，F-17）
	if freeze_timer > 0.0:
		return 0.0
	if chill_timer > 0.0:
		return 1.0 - chill_slow
	return 1.0


func get_vuln_factor() -> float:
	# 易伤激活 → ×1.25（注入 vuln 乘区，A2 §1.8）
	return vuln_mult if vuln_timer > 0.0 else 1.0


func is_state_active(p_element: int) -> bool:
	# 条件乘区词条自评（SYN_FROST_EXEC 对寒滞/冻结、SYN_BURN_DEVOUR 对点燃等）
	match p_element:
		GameConst.Element.FIR:
			return burn_timer > 0.0
		GameConst.Element.ICE:
			return chill_timer > 0.0 or freeze_timer > 0.0 or vuln_timer > 0.0
		GameConst.Element.LTG:
			return gauges[GameConst.Element.LTG] > 0.0
	return false


func has_both(p_a: int, p_b: int) -> bool:
	# 反应条件（帧末检测）：双槽附着量均非零
	return gauges[p_a] > 0.0 and gauges[p_b] > 0.0


func clear_element(p_element: int) -> void:
	# 反应消耗/死亡清理
	if p_element >= 0 and p_element < gauges.size():
		gauges[p_element] = 0.0


func remaining_dot_total() -> float:
	# 碎裂（融化）结算基数：点燃剩余 DOT 总额（剩余跳数 × 每跳伤害）
	if burn_timer <= 0.0 or burn_layers <= 0:
		return 0.0
	var ticks_left := ceili(burn_timer / maxf(burn_tick, 0.01))
	return burn_dot_ratio * burn_snapshot_atk * float(burn_layers) * float(ticks_left)


func consume_dot_due() -> bool:
	# DOT 跳伤到期消费（ElementalSystem.tick 轮询：到期 → 结算一跳 → 复位间隔）
	if burn_timer > 0.0 and dot_tick_left <= 0.0:
		dot_tick_left += burn_tick
		return true
	return false


func consume_superconduct_expired() -> bool:
	# 超导到期消费（ElementalSystem 按 superconduct_delta 记录恢复抗性一次）
	if superconduct_active and superconduct_left <= 0.0:
		superconduct_active = false
		return true
	return false


func apply_superconduct(p_delta: float, p_duration: float) -> void:
	# 超导：全抗 −|p_delta|，持续 p_duration（抗性改写在宿主 Enemy.resist，系统侧执行）。
	# M0 账本：首触记录 delta；激活期重触只刷新时长（抗性已削过——不重扣不叠记），
	# 到期由系统按记录 delta 恢复一次（持续期 N 次重触 → 恢复恰一次，净 0）。
	if superconduct_active:
		superconduct_left = p_duration
		return
	superconduct_delta = p_delta
	superconduct_active = true
	superconduct_left = p_duration


func arm_bloom(p_delay: float, p_snapshot: float) -> void:
	# 绽放延迟臂置位（R192 RXN_HYD_DEN 触发期调用）：delay 后由系统到期消费爆发
	bloom_active = true
	bloom_timer = maxf(p_delay, 0.0)
	bloom_snapshot_atk = p_snapshot


func consume_bloom_expired() -> bool:
	# 绽放到期消费（照 consume_superconduct_expired 模式；爆发调度在 ElementalSystem）
	if bloom_active and bloom_timer <= 0.0:
		bloom_active = false
		return true
	return false


func reset() -> void:
	# 归还清零（AC-11.1：死亡/回收清 DOT）
	gauges = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]
	burn_layers = 0
	burn_timer = 0.0
	dot_tick_left = 0.5
	burn_tick = 0.5
	burn_dot_ratio = 0.15
	burn_snapshot_atk = 0.0
	chill_timer = 0.0
	chill_slow = 0.4
	freeze_timer = 0.0
	vuln_timer = 0.0
	vuln_mult = 1.25
	shock_chain_cd = 0.0
	shock_chain_targets = 3
	shock_chain_decay = 0.6
	burn_spread_radius = 0.0
	reaction_cd.clear()
	superconduct_left = 0.0
	superconduct_active = false
	superconduct_delta = 0.0
	last_attach_snapshot = 0.0
	bloom_timer = 0.0
	bloom_snapshot_atk = 0.0
	bloom_active = false
	_chill_from_full = false


# ── 内部 ──────────────────────────────────────────────────────────
func _trigger(p_element: int, p_overrides: Dictionary) -> int:
	# 满槽状态触发（快照/覆写按 ELE 词条层 2 递进写入；免疫位检查 F-17）。
	# 仅旧三元素有臂——新四元素满槽在 apply 已按身份分派钳制，不入此路径。
	match p_element:
		GameConst.Element.FIR:
			if (immune_mask & GameConst.IMMUNE_BURN) != 0:
				return TRIGGER_NONE
			var max_layers := 5
			if p_overrides.has("max_layers"):
				max_layers = int(p_overrides["max_layers"])
			if burn_layers >= max_layers:
				return TRIGGER_NONE       # 第 6 次附着拒绝
			burn_layers += 1
			burn_dot_ratio = float(p_overrides.get("dot_ratio", 0.15))
			burn_snapshot_atk = last_attach_snapshot
			burn_tick = 0.5
			burn_timer = 3.0              # 3s（重复命中刷新时长）
			dot_tick_left = burn_tick
			# 点燃蔓延质变（ELE_IGNITE 层 2：燃烧者死亡时向半径内传火——覆写键存半径）
			burn_spread_radius = float(p_overrides.get("spread_radius", 0.0))
			return TRIGGER_BURN
		GameConst.Element.ICE:
			# 夜间R5：冰状态免疫位（IMMUNE_CHILL 桥接自冰免疫怪）——整段不吃
			# 寒滞/易伤/冻结（此前该位无消费者，冰免疫怪照样被控）
			if (immune_mask & GameConst.IMMUNE_CHILL) != 0:
				return TRIGGER_NONE
			if chill_timer > 0.0 or _chill_from_full:
				# 二次满槽 → 完全冻结（定身；Boss 免疫定身仅保留寒滞/易伤，F-17）
				if (immune_mask & GameConst.IMMUNE_FREEZE) == 0:
					freeze_timer = 1.2
					chill_timer = 2.5
					vuln_timer = 3.0
					_chill_from_full = true
					return TRIGGER_FREEZE
			chill_timer = 2.5             # 寒滞（移速 −40%）
			vuln_timer = 3.0              # 易伤 ×1.25 3s（目标侧独立乘区）
			_chill_from_full = true
			return TRIGGER_CHILL
		GameConst.Element.LTG:
			if (immune_mask & GameConst.IMMUNE_SHOCK) != 0:
				return TRIGGER_NONE
			shock_chain_targets = int(p_overrides.get("chain_targets", 3))
			# 感电质变（ELE_SHOCK 层 2：衰减 0.6→0.75——连锁跳得更远更痛）
			if p_overrides.has("chain_decay"):
				shock_chain_decay = float(p_overrides["chain_decay"])
			return TRIGGER_SHOCK
	return TRIGGER_NONE
