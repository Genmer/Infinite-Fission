# autoload/perf_governor.gd —— 注册名 PerfGovernor（不声明 class_name，§0.1-3 纪律同款）
# R220 模式地基（方案 2026-10-02-R219「优先模式」/拆解契约 §2.1 API 冻结）：
# 「优先模式」两档的全局性能调速器——档位 tier 3高/2中/1低，按 EMA 帧率与模式阈值升降：
# · 帧率优先（perf_mode=0，默认）：EMA < target×0.90 持续 2s 降档（地板 1）、
#   EMA > target×0.95 持续 5s 升档（帽 3）——刀12 弹生成配额/刀13 数值面/刀14 镜预算的
#   生效模式（消费点归火段包按 frame_priority() 分支接线）。
# · 特效优先（perf_mode=1）：EMA < target×0.70 降（地板 2）、> target×0.85 升——保画面的
#   宽松档（降档更迟、地板更高）。
# 采样：每 SAMPLE_S=0.5s 采 Engine.get_frames_per_second() 入 EMA（EMA_ALPHA=0.25，首采
# 直接赋值）；PROCESS_MODE_ALWAYS——暂停/选卡期 _process 照跑（模式观测/节拍累计不停），
# 但 R223 Fix Q 起**非战斗采样整段跳过**（EMA 只收战斗帧率）：vc29 实锤 0:15 降档后
# 0:21 选卡窗 fps120 混入 EMA → 6s 有效性校验假「有效」→ 地板后无新降档可重臂校验
# → tier1 钉死 66 分钟；且长选卡/暂停后污染 EMA 还会开出假升档窗（恢复通道同根病）。
# 转换计时与 R221 Fix B 校验计时本就只在「GameLoop.state==PLAYING ∧ ¬tree.paused」内
# 累计（选卡/暂停期挂起：计时冻结不清零、不清 EMA——主控决策#2）。target = min(fps_cap, 120, 屏幕刷新率)，fps_cap=0（不限）
# 取 120；刷新率不可知（headless/查询失败）不参与钳制（R220 修轮帽语义——上限≠目标）。
# 立即生效：消费端每读 frame_priority()/fx_quality_cap() 直查设置/档——零推送零滞后；
# 模式切换（perf_mode 写口或 mode_override 变化）→ 双侧转换计时清零重累计、tier/EMA
# 保持（防切换瞬间假触发——契约 §2.1 行为5；检测在 _process 模式观测口，单源）。
# 本轮应用面仅 Enemy._fx_q 档帽合成（契约 A5）；其余消费点归弹段/火段包接线。
extends Node

# ── 冻结常量（契约 §2.1 主控照抄） ──────────────────────────────────
const FRAME_DROP_RATIO := 0.90                # 帧率优先：降档阈值（EMA < target×0.90）
const FRAME_RECOVER_RATIO := 0.95             # 帧率优先：升档阈值（EMA > target×0.95）
const FX_DROP_RATIO := 0.70                   # 特效优先：降档阈值（EMA < target×0.70）
const FX_RECOVER_RATIO := 0.85                # 特效优先：升档阈值（EMA > target×0.85）
const DROP_SUSTAIN_S := 2.0                   # 降档持续门槛（秒）
const RECOVER_SUSTAIN_S := 5.0                # 升档持续门槛（秒）
const FX_FLOOR_TIER := 2                      # 特效优先降档地板（帧率优先地板 1）
const EMA_ALPHA := 0.25                       # EMA 平滑系数
const SAMPLE_S := 0.5                         # 采样节拍（秒）
const EFFECT_CHECK_S := 6.0                   # R221 Fix B：降档后有效性校验窗（秒）
const EFFECT_MIN_GAIN := 0.05                 # R221 Fix B：窗末 EMA 改善 <5% = 降档无效

# ── 冻结静态读口/注入口（契约 §2.1；消费方 enemy.gd / player.gd /
#    ballistic_weapon.gd / homing_weapon.gd / trait_effect_bounce.gd /
#    mirror_weapon.gd——按契约 §1 各包接线） ─────────────────────────
static var tier: int = 3                      # 3高/2中/1低，默认 3（真值档位——仅真采样驱动档变改写）
static var tier_override: int = -1            # 测试注入 1..3；-1=真值（注入时不跑转换、不计数）
static var mode_override: int = -1            # 测试注入 0/1；-1=真值
static var transitions: int = 0               # 档变计数（含 _ema_inject 伪采样驱动的档变；
                                              # tier_override 直驱的档变不计数——契约行为6）

# ── R269 A 轨：保帧模式（perf_boost）读口/注入口（设计 §3.1） ─────────
# 用户可见、可关的显式降载模式（mobile 垫值默认开 85 档、桌面窗口默认开 100 档、headless 默认关）——与 tier 自动调速器
# 的关系=手动钉地板不参与自动降档：boost 不改 tier 真值、不进 EMA/转换判定；两系统
# 共享面（fx_quality_cap/_deathpop_cap_on）均为「boost 只会更省」单向阀（§3.1 定案）。
static var boost_override: int = -1           # R269：测试注入口（mode_override 同款先例）：
                                              # -1=真值 / 0=强关 / 1=强开


static func boost_mode() -> bool:
	# R269：保帧模式读口。读序：boost_override(0/1) > Meta.settings("perf_boost")（缺省 0）。
	# 每读直查零订阅（frame_priority 同款契约）——设置行写口后下一读即翻转。
	if boost_override == 0:
		return false
	if boost_override == 1:
		return true
	var raw: Variant = Meta.settings("perf_boost")
	var v: int = 0 if raw == null else clampi(int(raw), 0, 1)
	return v == 1


static func lossless_opt_on() -> bool:
	# 无损性能优化门：保帧模式开时恒开；非 headless 渲染窗口（真机/桌面）默认「特效优先」下也开启无损合批与批冲刷优化
	if boost_mode():
		return true
	return DisplayServer.get_name() != "headless"


static func vfx_cut_allowed() -> bool:
	# 仅当用户手动选择「帧率优先」或开启「保帧模式」时，才允许自动砍特效/抽稀/隐藏装饰
	return frame_priority() or boost_mode()


static func strategic_boost_active() -> bool:
	# 策略级降载特性统一生效门，直接锚定既有 boost_mode()
	return boost_mode()


static func boost_res_notch() -> int:
	# R269：分辨率档读口（100/85/75——仅 boost_mode() 为真时被消费；boost 关时值无意义但
	# 保持档值不回写，重开沿用 §3.1 写口关系）。≤75 归 75、≥100 归 100、其余归 85
	#（脏值归 85——_normalized_setting 同口径）。
	var raw: Variant = Meta.settings("boost_res")
	var v: int = 85 if raw == null else int(raw)
	if v <= 75:
		return 75
	return 100 if v >= 100 else 85


static func boost_diag_state() -> int:
	# R269：促%d 单源纯函数（0=关/1=开85%/2=开75%/3=开100%——诊断行状态键与设置行文案同源，
	# 防显示态与 促%d 不一致；「模式没生效」类报障预防，R230 帽N 零激活盲区教训）。
	# R291 UI 定格（用户反馈 vc89「连血条都动态…页面变来变去互相遮挡」）：深载自动
	# 降档整刀删除——促键恒=用户档真值（战斗中画布不再变档，2 仅出现在用户手选 75；
	# 真机实证促2 生效期 fps 仍 19-24=降档不买帧，瓶颈在物理侧）。
	if not boost_mode():
		return 0
	var notch := boost_res_notch()
	if notch == 100:
		return 3
	return 2 if notch == 75 else 1


# ── R289 深载门（A/B/C 三刀共用单源谓词） ─────────────────────────────
# 判据：boost_mode() ∧ 深载闩（GameLoop._update_deep_load_at 战斗态滞回写入：
# fps<34 持续 2s 置位 / fps>45 持续 4s 且驻留≥10s 且场地安静（R290 负载门）清位；
# 34..45 死区清高帧侧计时、保留低帧累计（R290）；选卡/暂停冻结、菜单/结算清位）。
# 消费面（禁任何一刀脱钩）：A weapon_lod_on（武器隔帧节流）/ B
# 玩家弹帽 120（R290：200→120）/ C 分辨率应急档已删（R291 UI 定格）+ R291 新增：
# 副武四分频（Player）/ W9 命中帽减半+消弹查询半频（arc_slash）/ 弹道拖尾重绘深载
# 门×2（projectile_base）。boost 关 → deep_load 恒 false（关态/桌面/headless 逐位不变承重墙）。
static var deep_override: int = -1            # 测试注入口（-1 真值 / 0 强关 / 1 强开）
static var _deep_active: bool = false         # 滞回闩真值（GameLoop 唯一写点）
static var load_tier_override: int = -1       # R301 测试注入口：-1 不钉 / 0..3 钉降载档位
static var _load_tier: int = 0                # R301 分级调速器写入的降载档位（0 无 / 1 武器隔步 / 2 深载 / 3 隐藏残影）


static func load_tier() -> int:
	# R301 降载档位读口。调速器未接管时（_load_tier 恒 0）仍取既有深载闩，旧读口行为不变。
	if not boost_mode():
		return 0
	if load_tier_override >= 0:
		return load_tier_override
	if deep_override >= 0:
		return 2 if deep_override == 1 else 0
	return maxi(_load_tier, 2 if _deep_active else 0)


static func visual_trim_on() -> bool:
	return load_tier() >= 3


static func deep_load() -> bool:
	return load_tier() >= 2


static func deep_active() -> bool:
	return _deep_active


static func set_deep_active(p_on: bool) -> void:
	_deep_active = p_on


static func weapon_lod_on() -> bool:
	# R289 A：武器侧隔帧节流门（与 B/C 同源——单谓词防半回退态）；R301 起僚机副本四分频落在档位 1
	return load_tier() >= 1


# ── R301 分级调速器（仅手机；GameLoop._update_deep_load_at 战斗态喂入） ─────────
# 升档要看两个信号：真机上步冲刷耗时与墙钟帧间隔都大；探针的忙等注入落在冲刷哨兵之后
# （只进帧间隔），只看任何一个都会漏掉一侧。计时全按喂入的 dt（游戏时间）——僚机副本
# 持续 10 s 是游戏时间，最小驻留同口径才能保证副本期内不来回切换。
const LADDER_WINDOW_S := 0.25                 # 窗长（窗内取均值）
const LADDER_CALM_W := 12                     # 降档条件连续窗数（3 s）
const LADDER_DWELL_MIN_W := 32                # 最小驻留窗数（8 s）
const LADDER_DWELL_MAX_W := 240               # 观察窗回退后翻倍的上限（60 s）
const LADDER_OBSERVE_W := 4                   # 降档后观察窗（1 s）
const LADDER_EPS_MS := 1.0e-6                 # 阈值比较容差（纳秒级——均值除法的舍入不让等号翻向）
static var ladder_busy_up_ms: float = 12.0    # 升档：窗均步冲刷耗时 >
static var ladder_gap_up_ms: float = 17.5     # 升档：窗均墙钟帧间隔 >
static var ladder_busy_jump2_ms: float = 24.0  # 热连首窗 > → 至少到 2
static var ladder_gap_jump2_ms: float = 35.0
static var ladder_busy_jump3_ms: float = 40.0  # 热连首窗 > → 直接到 3
static var ladder_gap_jump3_ms: float = 70.0
static var ladder_busy_down1_ms: float = 8.5   # 降档 1 → 0：窗均步冲刷耗时 <
static var ladder_busy_down2_ms: float = 7.0   # 降档 2 → 1：窗均步冲刷耗时 <（另加场地安静）
static var ladder_gap_down_ms: float = 16.9   # 降档：窗均墙钟帧间隔 ≤
static var ladder_override: int = -1          # -1 自动 / 0 关（手机回现行 fps 闩）
static var ladder_busy_scale: float = 1.0     # 门注入手机等效系数：PC 实耗乘它才与手机同口径升档（产品恒 1.0）
static var load_tier_changes: int = 0         # 档变计数（notify_new_run 清位不计）
static var _lad_win_t: float = 0.0
static var _lad_win_n: int = 0
static var _lad_busy_sum: float = 0.0
static var _lad_gap_sum: float = 0.0
static var _lad_gap_n: int = 0
static var _lad_hot: bool = false             # 上一窗满足升档条件（首窗跳档只看热连的第一窗）
static var _lad_dwell_w: int = 0
static var _lad_dwell_need_w: int = LADDER_DWELL_MIN_W
static var _lad_calm_w: int = 0
static var _lad_observe_w: int = 0


static func ladder_on() -> bool:
	# 调速器是否接管手机分支（平台门唯一真源 GameConfig.is_mobile()；非手机恒走现行 fps 闩）
	return ladder_override != 0 and GameConfig.is_mobile()


static func ladder_feed(p_dt: float, p_busy_ms: float, p_interval_ms: float, p_quiet: bool) -> int:
	# 帧间隔 < 0 = 无样本（只判步冲刷耗时；降档条件不成立）。注入口生效期间不运行、状态冻结。
	# 窗均值按帧等权（手机每帧至多一个物理步）——阈值等号要逐位可比，不做 dt 加权。
	if deep_override >= 0 or load_tier_override >= 0:
		return _load_tier
	_lad_win_t += clampf(p_dt, 0.0, 0.1)
	_lad_win_n += 1
	_lad_busy_sum += p_busy_ms
	if p_interval_ms >= 0.0:
		_lad_gap_sum += p_interval_ms
		_lad_gap_n += 1
	if _lad_win_t < LADDER_WINDOW_S - 1.0e-4:
		return _load_tier
	var busy := _lad_busy_sum / float(_lad_win_n)
	var gap := (_lad_gap_sum / float(_lad_gap_n)) if _lad_gap_n > 0 else -1.0
	_lad_win_t = 0.0
	_lad_win_n = 0
	_lad_busy_sum = 0.0
	_lad_gap_sum = 0.0
	_lad_gap_n = 0
	if busy > ladder_busy_up_ms + LADDER_EPS_MS \
			or (gap >= 0.0 and gap > ladder_gap_up_ms + LADDER_EPS_MS):
		_lad_close_hot(busy, gap)
	else:
		_lad_close_calm(busy, gap, p_quiet)
	return _load_tier


static func ladder_reset() -> void:
	# 新局 / 保帧关 / 菜单·结算·启动 清位。读口取档位与深载闩的较大值——只清一侧会残留。
	if _load_tier != 0:
		_deep_active = false
	_load_tier = 0
	_lad_win_t = 0.0
	_lad_win_n = 0
	_lad_busy_sum = 0.0
	_lad_gap_sum = 0.0
	_lad_gap_n = 0
	_lad_hot = false
	_lad_dwell_w = 0
	_lad_dwell_need_w = LADDER_DWELL_MIN_W
	_lad_calm_w = 0
	_lad_observe_w = 0


static func ladder_debug() -> Dictionary:
	return {
		"tier": _load_tier,
		"dwell_w": _lad_dwell_w,
		"dwell_need_w": _lad_dwell_need_w,
		"calm_w": _lad_calm_w,
		"observe_w": _lad_observe_w,
		"hot": _lad_hot,
	}


static func _lad_close_hot(p_busy: float, p_gap: float) -> void:
	var target := _load_tier + 1
	if not _lad_hot:
		if p_busy > ladder_busy_jump2_ms + LADDER_EPS_MS \
				or p_gap > ladder_gap_jump2_ms + LADDER_EPS_MS:
			target = maxi(target, 2)
		if p_busy > ladder_busy_jump3_ms + LADDER_EPS_MS \
				or p_gap > ladder_gap_jump3_ms + LADDER_EPS_MS:
			target = 3
	if _lad_observe_w > 0:
		# 降档后观察窗内升档条件再现 = 降档过早
		_lad_dwell_need_w = mini(_lad_dwell_need_w * 2, LADDER_DWELL_MAX_W)
	_lad_hot = true
	_lad_calm_w = 0
	var before := _load_tier
	_lad_write(mini(target, 3))
	if before == _load_tier:
		_lad_dwell_w += 1                 # 已在 3 档：驻留照计（从最近一次档变起算）


static func _lad_close_calm(p_busy: float, p_gap: float, p_quiet: bool) -> void:
	_lad_hot = false
	if _load_tier == 0:
		return
	if _lad_dwell_w >= _lad_dwell_need_w and _lad_down_ok(p_busy, p_gap, p_quiet):
		_lad_calm_w += 1
		if _lad_calm_w >= LADDER_CALM_W:
			_lad_write(_load_tier - 1)
			_lad_observe_w = LADDER_OBSERVE_W
			return
	else:
		_lad_calm_w = 0
	if _lad_observe_w > 0:
		_lad_observe_w -= 1
	_lad_dwell_w += 1


static func _lad_down_ok(p_busy: float, p_gap: float, p_quiet: bool) -> bool:
	if p_gap < 0.0 or p_gap > ladder_gap_down_ms + LADDER_EPS_MS:
		return false
	if _load_tier == 3:
		return true                 # 纯视觉降档不降步耗时
	if _load_tier == 1:
		return p_busy < ladder_busy_down1_ms - LADDER_EPS_MS
	return p_busy < ladder_busy_down2_ms - LADDER_EPS_MS and p_quiet


static func _lad_write(p_tier: int) -> void:
	if p_tier == _load_tier:
		return
	_load_tier = p_tier
	_deep_active = p_tier >= 2
	load_tier_changes += 1
	_lad_dwell_w = 0
	_lad_calm_w = 0
	_lad_observe_w = 0


static func frame_priority() -> bool:
	# true=帧率优先。读序：mode_override(0/1) > Meta.settings("perf_mode")（缺省 0）。
	# 每读直查——设置行写口（set_setting）后下一读即翻转，零订阅零滞后。
	if mode_override == 0:
		return true
	if mode_override == 1:
		return false
	var raw: Variant = Meta.settings("perf_mode")
	var v: int = 0 if raw == null else clampi(int(raw), 0, 1)
	return v == 0


static func effective_tier() -> int:
	# 档读口：tier_override 注入时 tier 直接取注入值（不跑转换——契约行为6）；否则真值 tier。
	# diag 行「调」读数（弹段包 B2）等展示面用本口，勿裸读 tier（注入态会看到旧真值）。
	if tier_override >= 1:
		return clampi(tier_override, 1, 3)
	return tier


static func fx_quality_cap() -> int:
	# tier→fx_quality 帽：3→2 / 2→1 / 1→0。生效门（契约 §2.1，顺序冻结）：
	# ① tier_override∈[1,3] → 按注入值映射（测试直驱，无视平台）；
	# ② R269：boost_mode() → 0（保帧模式钉 0 档——用户显式开关非调速器耦合；插在
	#    tier_override 注入之后=注入优先序保测试通道，压过一切 tier 映射的单向阀）；
	# ③ 否则 GameConfig.is_mobile() → 按 tier 映射（R203 mobile 门同款平台门先例）；
	# ④ 非 mobile 且无注入 → 恒 2（零扰动桌面/headless 既有口径——r202_g3/fx_quality
	#   旧断言在默认 tier=3 下逐位不变；契约 §8 #12 承重墙，A 包不得省略）
	if tier_override >= 1:
		return clampi(tier_override, 1, 3) - 1
	if boost_mode():
		return 0                              # R269：保帧模式钉 0 档（用户显式开关，非调速器耦合）
	if GameConfig.is_mobile() and frame_priority():
		return clampi(tier, 1, 3) - 1
	return 2


# 可测性注入口（契约 §2.1 补充，不进产品读口）
static var _ema_inject: float = -1.0          # <0=真值 EMA；测试注入伪 EMA 驱动转换序

# ── 运行期状态（实例侧；测试经 _test_reset 复位 / 直驱 _process 确定性步进） ──
var _ema: float = -1.0                        # EMA（<0=未初始化，首采直接赋值）
var _sample_acc: float = 0.0                  # 采样节拍累计（SAMPLE_S 结清）
var _drop_acc: float = 0.0                    # 降档持续计时（独立于升档侧；条件翻转即清零）
var _recover_acc: float = 0.0                 # 升档持续计时（独立于降档侧；条件翻转即清零）
var _last_mode: int = -1                      # 上次观测模式（0/1；变化→双侧计时清零，tier/EMA 保持）
var _gl_ref: WeakRef = null                   # GameLoop 弱引用缓存（照 DebugStats._diag_find_game_loop 先例）
var _drop_ema: float = -1.0                   # R221 Fix B：最近降档时刻 EMA 快照（<0=无待校验降档）
var _drop_hold: float = 0.0                   # R221 Fix B：降档后战斗态累计时长（秒）
var _drop_frozen: bool = false                # R221 Fix B：降档无效冻结（本局不再降档；模式切换清）


func _ready() -> void:
	# 暂停/选卡期采样不停（PROCESS_MODE_ALWAYS——契约行为1/3；转换计时另受战斗态门）
	process_mode = Node.PROCESS_MODE_ALWAYS


func notify_new_run() -> void:
	# R222 Fix G（vc28 日志 ❌：调1 变2 全程钉死——上一局 tier1 跨局带入，本局地板
	# 无降可发 ⇒ Fix B 有效性反馈无触发面，自然升档深载不可达 ⇒ 会话级永久最低特效）：
	# **新局重臂 tier=3**——GameLoop 三新局入口（start_run / restart_run / continue_run）
	# change_state 成功后直调（正信号）；continue_endless 同局延续/暂停恢复/选卡收口
	# **不**调（评审修轮：状态观测闩（GAME_OVER/MENU 置位）在暂停重开漏臂、无尽继续
	# 误臂两处语义不符——闩方案已拆）。重臂后深载新局自动重走 2s×2 降档+6s 有效性
	# 校验（vc27/vc28 型钉死在 Fix B 局内反馈下自愈：无效→回升+冻结）。
	# transitions 不计（非真采样档变）；EMA/_last_mode 保持（契约：只动 tier/冻结/计时）。
	tier = 3
	_drop_frozen = false
	_drop_ema = -1.0
	_drop_hold = 0.0
	_drop_acc = 0.0
	_recover_acc = 0.0
	ladder_reset()                             # R301：新局降载档位 0、最小驻留回 8 s


func _process(delta: float) -> void:
	# 模式切换检测（perf_mode 写口或 mode_override 变化——轮询单源，覆盖两通道；测试
	# 直驱 _process 亦走本路径）：双侧转换计时清零重累计、tier/EMA 保持（契约行为5）
	var mode_now := 0 if frame_priority() else 1
	if _last_mode < 0:
		_last_mode = mode_now
	elif mode_now != _last_mode:
		_last_mode = mode_now
		_drop_acc = 0.0
		_recover_acc = 0.0
		# R221 Fix B：模式切换=新阈值体系——降档冻结/校验窗一并清零重计
		_drop_ema = -1.0
		_drop_hold = 0.0
		_drop_frozen = false
	# 采样节拍常走（暂停/选卡期不停——挂起的只是转换计时）
	_sample_acc += delta
	while _sample_acc >= SAMPLE_S:
		_sample_acc -= SAMPLE_S
		_sample_tick()


func _sample_tick() -> void:
	# 单次采样：EMA 更新 +（战斗态 ∧ ¬paused ∧ 无 tier_override 注入时）转换判定。
	# R223 Fix Q：战斗门提前到 EMA 更新之前——非战斗采样（选卡/暂停/菜单）整段跳过，
	# EMA=纯战斗帧率（vc29 ❌：选卡窗 fps120 污染校验窗/假升档窗，见文件头注）。
	if not _in_battle():
		return
	var sample := _ema_inject if _ema_inject >= 0.0 else float(Engine.get_frames_per_second())
	if _ema < 0.0:
		_ema = sample                           # EMA 未初始化：首采直接赋值
	else:
		_ema = _ema * (1.0 - EMA_ALPHA) + sample * EMA_ALPHA
	if tier_override >= 1:
		return                                  # tier_override 直驱：不跑转换（契约行为6）
	var target := _target_fps()
	var fx_mode := not frame_priority()         # 特效优先
	var drop_ratio := FX_DROP_RATIO if fx_mode else FRAME_DROP_RATIO
	var recover_ratio := FX_RECOVER_RATIO if fx_mode else FRAME_RECOVER_RATIO
	var floor_tier := FX_FLOOR_TIER if fx_mode else 1
	# 双侧独立持续判定：条件翻转即清零该侧计时（契约行为4）
	if _ema < float(target) * drop_ratio:
		_drop_acc += SAMPLE_S
	else:
		_drop_acc = 0.0
	if _ema > float(target) * recover_ratio:
		_recover_acc += SAMPLE_S
	else:
		_recover_acc = 0.0
	# R221 Fix B：待校验降档的计时推进（战斗态采样内——与转换计时同门）
	if _drop_ema >= 0.0:
		_drop_hold += SAMPLE_S
	# 档变（真采样驱动）：transitions+=1 并即时生效——fx_quality_cap() 即时读档无需推送
	if _drop_acc >= DROP_SUSTAIN_S and tier > floor_tier and not _drop_frozen:
		tier -= 1
		transitions += 1
		_drop_acc = 0.0                         # 同侧再降需重新累计满 2s
		_recover_acc = 0.0
		# R221 Fix B：降档快照重臂校验窗（连续再降以最近一次降档为校验基准）
		_drop_ema = _ema
		_drop_hold = 0.0
	elif _recover_acc >= RECOVER_SUSTAIN_S and tier < 3:
		tier += 1
		transitions += 1
		_recover_acc = 0.0
		_drop_acc = 0.0
		_drop_ema = -1.0                        # 自然升档已还档——校验窗作废
		_drop_hold = 0.0
	elif _drop_ema >= 0.0 and _drop_hold >= EFFECT_CHECK_S:
		# R221 Fix B：有效性反馈（vc27 回归 #2——降档对模拟成本型卡顿无效仍钉死
		# tier1 整局）：降档 EFFECT_CHECK_S 后 EMA 改善 < EFFECT_MIN_GAIN 判无效
		# → 回升一档 + _drop_frozen 冻结本局后续降档（升档通道保持——真好转仍可升）。
		# 改善达标 → 窗关闭，特效档保持（降档正在起作用，下次恶化重走 2s 降档）。
		var gain := 1.0
		if _drop_ema > 0.0:
			gain = (_ema - _drop_ema) / _drop_ema
		_drop_ema = -1.0
		_drop_hold = 0.0
		if gain < EFFECT_MIN_GAIN and tier < 3:
			tier += 1
			transitions += 1
			_recover_acc = 0.0
			_drop_frozen = true


func _battle_gl() -> Node:
	# GameLoop 解析（R222 Fix G 抽出——_process 局间闩与 _in_battle 共用）
	var gl: Node = null
	if _gl_ref != null:
		gl = _gl_ref.get_ref() as Node
	if gl == null or not is_instance_valid(gl):
		gl = _find_game_loop()
		if gl == null:
			return null
		_gl_ref = weakref(gl)
	return gl


func _in_battle() -> bool:
	# 战斗态判定：GameLoop 在树 ∧ state==PLAYING ∧ ¬tree.paused（契约行为3）。
	# PROCESS_MODE_ALWAYS 下本函数在暂停期照跑——paused 检查即挂起口。
	var tree := get_tree()
	if tree == null or tree.paused:
		return false
	var gl := _battle_gl()
	return gl != null and int(gl.get("state")) == GameConst.GameStatus.PLAYING


func _find_game_loop() -> Node:
	# GameLoop 非 autoload（main.tscn 根「Main」；测试套件另起实例名）——照
	# DebugStats._diag_find_game_loop() 先例：root "Main" 短路 + has_method("diag_counts")
	# 特征扫描，找不到返回 null（非战斗态挂起口径）
	var tree := get_tree()
	if tree == null or tree.get_root() == null:
		return null
	var gl := tree.get_root().get_node_or_null("Main")
	if gl != null and gl.has_method("diag_counts"):
		return gl
	for child in tree.get_root().get_children():
		if child != self and child.has_method("diag_counts"):
			return child
	return null


static func _target_fps() -> int:
	# target = min(fps_cap, 120, 屏幕刷新率)；fps_cap=0（不限）取 120（契约行为2——
	# clampi(0,1,120) 会得 1，故 0/负值显式归 120 再钳帽）。
	# R220 修轮（评审产品）：「帧率上限」是帽不是保底目标——vsync/面板刷新率决定可达
	# 帧率。60Hz 面板 + cap120/不限 时 EMA≈60 < 0.90×120 恒降档钉死 tier1 且
	# 0.95×120 永不可达=永不升档（稳态=特效最差+帧率依旧上不去）。target 与屏幕刷新率
	# 取小修正帽语义；刷新率不可知（headless/查询失败 → -1/0）不钳，保持旧口径。
	var raw: Variant = Meta.settings("fps_cap")
	var v: int = 120 if raw == null else int(raw)
	if v <= 0:
		v = 120
	v = mini(v, 120)
	var refresh := _screen_refresh_cap()
	if refresh > 0:
		v = mini(v, refresh)
	return v


static var _refresh_cap_cache: int = -2      # -2=未查询（首查缓存）/ -1=不可知（不钳）

static func _screen_refresh_cap() -> int:
	# 屏幕刷新率帽（静态缓存一次——会话内显示器不热插拔的工程假设；窗口跨屏移动的
	# 边缘场景接受首屏值）。headless 返回 -1（本会话探针实证）→ 不参与钳制。
	if _refresh_cap_cache == -2:
		var rr := DisplayServer.screen_get_refresh_rate()
		_refresh_cap_cache = int(rr) if rr > 0.0 else -1
	return _refresh_cap_cache


func _test_reset() -> void:
	# 测试隔离口（不进产品读口）：只复位实例侧（EMA/节拍/双侧计时/模式观测/GL 缓存）——
	# EMA 清空使下一采直接赋值（注入值即刻生效）。静态面（tier/transitions 与注入口
	# tier_override/mode_override/_ema_inject）由用例显式管理（冻结 API，勿在此暗改）
	_ema = -1.0
	_sample_acc = 0.0
	_drop_acc = 0.0
	_recover_acc = 0.0
	_last_mode = -1
	_gl_ref = null
	_drop_ema = -1.0
	_drop_hold = 0.0
	_drop_frozen = false
