# tests/probe_r301_phoneequiv.gd — 手机等效复现探针（只读产品代码，不入电池：probe_ 前缀）
# 目的：电脑上走手机代码路径复刻 vc99 真机构筑（六武满词条+34 遗物+开局祝福），输出
# 帧间隔分位/物理相耗时/逐类 _draw 计时，并把 GameLoop 1Hz 诊断行整环导出（与真机日志
# 同格式，逐段对拍算电脑↔手机系数）。窗口态须带 APPDATA 重定向（写真实存档名）。
# 环境变量：R301_MODE=base|noboost|noW8|noW9|noW4|noW123；R301_DEEP=0|1（强关/强开深载）；
# R301_MOBILE=0|1（默认 1）；R301_SECONDS=N（默认 80）；R301_FPS_CAP=N（默认 60 同手机装机值）；
# R301_TIER=0..3（钉降载档位）；R301_SET=res 路径:静态变量名:值[;…]（切各包静态开关）；
# R301_RELICS=all（快照 34 件遗物之外，注册表里其余遗物也全开）；R301_CROWD=px；R301_COPIES=n；
# R301_SIM90=1（90 档工况：90 档守卫开 + 屏刷新按 90Hz；默认空 = 60 档工况，守卫钉关）；
# R301_SEED=N（钉全局随机流与出生流，对照臂之间同场面；默认空 = 每局随机，同产品）。
extends SceneTree

const MAIN_SCENE := "res://scenes/main.tscn"
const BAKE_SCRIPT := "res://scripts/render/melee_bake.gd"
const LAYER_SCRIPT := "res://scripts/render/melee_batch_layer.gd"
var _bake_fb_last: int = 0              # 上一秒读到的回落累计值（行里打增量）
var _bake_cp_last: int = 0              # 上一秒读到的图集搬移累计值
const BLESSING := "MEC_BULLET_PARRY"
# 用户 vc99 构筑快照（槽位 → 武器 id / 词条 id×层数）
const BUILD := [
	{"w": "W1_pistol", "t": {"MEC_HIT_BURST": 4, "MEC_SHIELD": 4, "AFF_SKILL_HASTE": 2, "ELE_SHOCK": 3,
		"MEC_BOUNCE": 5, "AFF_PROJ_SPD": 3, "AFF_CRIT_DMG": 5, "AFF_MULTI": 3, "AFF_ROF_UP": 4,
		"MEC_KILL_BLAST": 2, "MEC_RICOCHET_HALL": 5, "ELE_IGNITE": 3}},
	{"w": "W8_orbit_field", "t": {"MEC_BULLET_PARRY": 7, "ELE_REACTION_VOID": 19, "MEC_OVERKILL": 6,
		"MEC_ORBIT_LINK": 7, "SYN_FIRST_STRIKE": 3, "AFF_CDR": 3, "AFF_CRIT_RATE": 4,
		"MEC_ORBIT_SWORD": 1, "MEC_CRIT_SHARD": 7, "SYN_FROST_EXEC": 4, "ELE_ARC_SURGE": 4,
		"AFF_RANGE": 8}},
	{"w": "W9_arc_slash", "t": {"AFF_CDR": 4, "AFF_RANGE": 6, "AFF_SKILL_HASTE": 3, "MEC_SLASH_TEMPO": 2,
		"AFF_GOLD": 5, "MEC_FRACTAL": 4, "MEC_HIT_BURST": 7, "AFF_HP_UP": 1, "MEC_ORBIT_LINK": 3,
		"MEC_SHIELD": 3, "ELE_IGNITE": 2, "AFF_CRIT_DMG": 8}},
	{"w": "W2_gatling", "t": {"AFF_PIERCE": 6, "MEC_SHIELD": 4, "ELE_HYDRO": 3, "AFF_CRIT_RATE": 3,
		"SYN_BURN_DEVOUR": 6, "ELE_FREEZE": 3, "ELE_IGNITE": 3, "AFF_ROF_UP": 4, "ELE_ARC_SURGE": 4,
		"MEC_KILL_BLAST": 4, "AFF_PROJ_SPD": 2, "MEC_HIT_BURST": 2, "AFF_ATK_UP": 1}},
	{"w": "W3_shotgun", "t": {"ELE_REACTION_VOID": 4, "MEC_BOUNCE": 3, "SYN_BOUNCE_SPEC": 2,
		"AFF_PROJ_SPD": 4, "AFF_CRIT_RATE": 4, "AFF_HP_UP": 3, "AFF_GOLD": 2, "ELE_SHOCK": 4,
		"ELE_IGNITE": 2, "SYN_BULWARK": 4, "AFF_MULTI": 4, "SYN_PIERCE_EVO": 2}},
	{"w": "W4_pulse_beam", "t": {"SYN_BURN_DEVOUR": 4, "ELE_FREEZE": 2, "MEC_SHIELD": 1,
		"ELE_REACTION_VOID": 10, "SYN_BULWARK": 2, "MEC_SPLIT_PRISM": 3, "AFF_CDR": 6,
		"AFF_CRIT_DMG": 5, "AFF_GOLD": 2, "AFF_CRIT_RATE": 4, "MEC_OVERKILL": 3, "AFF_XP_GAIN": 3}},
]
const RELICS := [
	"REL_DOUBLE_TAP", "REL_LEVEL_TREASURY", "REL_RESONANT_TOUCH", "REL_BLACK_MARKET",
	"REL_BULWARK_PACT", "REL_WAVE_INTEREST", "REL_KILL_FRENZY", "REL_GREED_MATRIX", "REL_PYRE",
	"REL_FROST_WARD", "REL_TIMELORD", "REL_OVERCLOCK", "REL_GUILLOTINE", "REL_FIELD_MEDIC",
	"REL_VANGUARD", "REL_MOMENTUM", "REL_GLASS_CANNON", "REL_HARVEST", "REL_GUARD_INSTINCT",
	"REL_CRIT_LIFESTEAL", "REL_KINGSLAY", "REL_GRAVITY_WELL", "REL_BLOOD_TITHE", "REL_SAFE_ORBIT",
	"REL_CRIT_CHAIN", "REL_LAST_BULWARK", "REL_CROWN_TALLY", "REL_FOCUS_MARK", "REL_MIDAS",
	"REL_BOSS_TROPHY", "REL_ELITE_WINDOW", "REL_ECHO", "REL_AEGIS_CLOCK", "REL_ATTACK_CDR",
]

var _gl: GameLoop = null
var _perf: Node = null
var _mode := "base"
var _run_seconds := 80
var _draw_cache: Dictionary = {}                # 脚本路径 → 是否覆写 _draw
var _draw_prev: CanvasItem = null
var _draw_t0_us: int = 0
var _draw_us: Dictionary = {}                   # 类名 → 本秒 _draw 累计 µs
var _draw_n: Dictionary = {}                    # 类名 → 本秒 _draw 次数
var _frame_gaps: PackedInt64Array = PackedInt64Array()
var _last_frame_us: int = 0
var _last_walk_us: int = 0
var _t0_us: int = 0
var _last_phys_frame: int = -1
var _timer: Timer = null
var _phys_first_us: int = 0                # 本步首个 _physics_process 入口时戳
var _phys_end_us: int = -1                 # 上一步冲刷收口时戳
var _idle_first_us: int = 0
var _idle_end_us: int = -1                 # 本帧闲相冲刷收口时戳
var _predraw_us: int = -1                  # 本帧 frame_pre_draw 时戳
var _postdraw_us: int = -1                 # 上帧 frame_post_draw 时戳
var _step_us: int = 0                      # 本秒：步相墙钟和（入口→冲刷收口，含物理相重绘）
var _segs: Dictionary = {}                 # 本秒五段和：物服/闲相/渲前/渲中/渲后（换页+限帧等待）
var _segs_max: Dictionary = {}
var _draw_all_us: Dictionary = {}          # 全程：类名 → _draw 累计 µs（收尾均值用）
var _draw_all_n: Dictionary = {}
var _step_max: int = 0
var _step_n: int = 0
const SEG_KEYS := ["物服", "闲相", "渲前", "渲中", "渲后"]
var _emul := false                         # 手机等效仿真：步相/脚本绘制按系数忙等补时 + 渲染地板
var _emul_sim := 2.25                      # 步相（不含脚本绘制）× 系数（真机/电脑实测 2.15-2.25）
var _emul_draw := 4.0                      # 脚本绘制 × 系数（真机/电脑 3.5-17，取下沿）
var _emul_floor_a := 1.6                   # 渲染地板 ms = a + b × draw call 数（真机隙 5.5ms@dc2373 反推）
var _emul_floor_b := 0.0016
var _emul_fix := 0.0                      # 每帧固定补时 ms（真机 隙 内与 dc 无关的残差）
var _step_draw_us: int = 0                 # 本步物理相内脚本绘制累计（_acc_draw 累加，步末取走）
var _emul_busy_us: int = 0                 # 本秒注入忙等 µs
var _drain_hit := false                    # 本帧做了选卡收口（卡片界面开合）
var _drain_frame: int = 0                  # 选卡收口所在渲染帧号
var _xgaps: PackedInt64Array = []          # 选卡收口帧的间隔（探针自造尖峰，不入分位）
var _xsteps: int = 0                       # 本秒剔除的选卡收口步数
var _f2: Dictionary = {}                   # 本帧余段累计（最慢帧构成用）
var _f2_step_us: int = 0                   # 本帧各物理步步相和（仿真后）
var _slow_step: Dictionary = {}            # 本秒最慢一步：tot 仿真后 / real 实耗含脚本绘制 / draw 脚本绘制 / pos 秒内步序
var _slow_frame: Dictionary = {}           # 本秒最慢一帧：gap 墙钟间隔 / segs 余段构成 / step 步相和
var _hist: PackedInt32Array = PackedInt32Array()   # 本秒步步相直方（仿真后 ms，2ms 一档，30 档封顶）
const CANARY_N := 1600                     # 机器状态自检的循环次数（本机安静时约 20µs；读数是整数 µs，太短量化太粗）
var _canary_x := 1.0                       # 自检累加器（成员变量，循环不被折叠）
var _can_us: PackedInt32Array = PackedInt32Array()   # 本秒：每步自检耗时 µs（不入手相）
var _fsegs: Dictionary = {}                # 本帧五段（渲前补时取上一帧渲染实测做差）
var _last_render_us: int = 0               # 上帧 物服+闲相+渲前+渲中 实测和
var _last_dc: int = 0                      # 上秒末帧 draw call 数（渲染地板按它算）
var _crowd_r := 0.0                        # R301_CROWD：>0 = 每 6 步把远离玩家的活敌拉回玩家周围（贴身混战工况）
var _open_sum := 0                         # 本秒：开窗弧斩实体数采样和（每 6 步一采）
var _open_n := 0
var _near120 := 0                          # 上次采样：玩家 120px / 300px 内活敌数
var _near300 := 0
var _strike_n := 0                         # 上秒采样：贴身可砍刀数
var _last_sec_us: int = 0                  # 上次秒表时戳（墙钟秒校验——Timer 走 idle delta，非墙钟）
var _rof := 1.0                            # R301_ROF：player.rof_mult（全武器节拍 ÷ 倍率）
var _copies := 0                           # R301_COPIES：0 无 / 1 = W9+W8 各一 / ≥2 = 再加一件 W9 副本
var _fixed_scene := false                  # R301_FIXED=1：固定场面模式（成对测量用，见 _run 内说明）
var _sec_n := 0                            # 秒表行计数（固定场面模式的秒标签）
signal step_done(p_st_us: int, p_spin_us: int, p_draw_us: int, p_x: int)   # 步末回调：导出挂件用，无监听零成本
signal idle_done(p_us: int)                                                 # 闲相末回调：导出挂件取每迭代闲相（M2-E2），无监听零成本


func _renderer_args() -> String:
	# 实际后端按有无 RenderingDevice 判（兼容渲染器没有）——工程设置里桌面/手机两项并存，
	# 读设置项会报错后端；引擎消费掉的启动参数也读不回来
	var rd: bool = RenderingServer.get_rendering_device() != null
	return "%s | %s" % ["RD(forward_plus/mobile)" if rd else "GL(兼容)", RenderingServer.get_video_adapter_name()]


func _initialize() -> void:
	_run()


func _env(p_key: String, p_default: String) -> String:
	var v := OS.get_environment(p_key)
	return v if not v.is_empty() else p_default


func _watchdog() -> void:
	print("PROBE-TIMEOUT %d s" % (_run_seconds + 120))
	quit(3)


func _skip_weapon(p_id: String) -> bool:
	match _mode:
		"noW8":
			return p_id == "W8_orbit_field"
		"noW9":
			return p_id == "W9_arc_slash"
		"noW4":
			return p_id == "W4_pulse_beam"
		"noW123":
			return p_id == "W1_pistol" or p_id == "W2_gatling" or p_id == "W3_shotgun"
	return false


func _run() -> void:
	_mode = _env("R301_MODE", "base")
	_run_seconds = int(_env("R301_SECONDS", "80"))
	# 看门狗：启动期撞上别的脚本的解析错误时流程会卡死并一直占着 Godot 互斥锁，到点强制退出
	create_timer(_run_seconds + 120.0).timeout.connect(_watchdog)
	# 平台门走脚本资源静态成员（-s 入口脚本编译期不可见 autoload 名）
	var cfg_script: GDScript = load("res://autoload/game_config.gd")
	cfg_script.set("mobile_override", int(_env("R301_MOBILE", "1")))
	# 60 档工况必须钉关 90 档守卫：本机是真窗口 + 手机门开，守卫按默认值（开）会自动进 90 物理步档。
	# R301_SIM90=1 改跑 90 档工况（守卫开 + 屏刷新按 90Hz；还需 R301_FPS_CAP 取 0 或 90..144）。
	GameLoop.sim90_guard_enabled = false
	if _env("R301_SIM90", "") == "1":
		GameLoop.sim90_guard_enabled = true
		GameLoop.screen_hz_override = 90.0
	_crowd_r = float(_env("R301_CROWD", "0"))
	_rof = float(_env("R301_ROF", "1"))
	_copies = int(_env("R301_COPIES", "0"))
	_fixed_scene = _env("R301_FIXED", "0") == "1"
	if _env("R301_NATIVE", "1") == "0":
		load("res://scripts/core/fission_sim.gd").set("NATIVE_SIM", false)   # 关模拟核对照臂
	var emul := _env("R301_EMULATE", "").split(",")
	if emul.size() >= 4:
		_emul = true
		_emul_sim = float(emul[0])
		_emul_draw = float(emul[1])
		_emul_floor_a = float(emul[2])
		_emul_floor_b = float(emul[3])
		_emul_fix = float(emul[4]) if emul.size() >= 5 else 0.0
	AudioServer.set_bus_mute(0, true)
	var hidden_desktop: bool = (load("res://tests/_hidden_desktop.gd") as GDScript).call("install")
	print("══ probe r301 mode=%s 后端=%s（vc99 构筑复刻，w65 困难，%ds）══" % [
		_mode, _renderer_args(), _run_seconds])
	if hidden_desktop:
		print("  隐藏桌面：主视口不挂屏（兼容渲染器不交换缓冲，帧率读数不代表真实呈现）")
	if _emul:
		print("  手机等效仿真开：步相×%.2f 绘制×%.1f 渲染地板=%.1fms+%.4f×dc 固定+%.1fms/帧" % [
			_emul_sim, _emul_draw, _emul_floor_a, _emul_floor_b, _emul_fix])
	var main: Node = load(MAIN_SCENE).instantiate()
	root.add_child(main)
	await process_frame
	await process_frame
	for c in root.get_children():
		if c is GameLoop:
			_gl = c
			break
	if _gl == null or not _gl.boot_ready:
		print("PROBE-FAIL Boot")
		quit(1)
		return
	var meta: Variant = root.get_node("/root/Meta")
	_perf = root.get_node("/root/PerfGovernor")
	print("  平台门 is_mobile=%s" % str(root.get_node("/root/GameConfig").call("is_mobile")))
	print("  90 档守卫开=%s 屏刷新注入=%s" % [str(GameLoop.sim90_guard_enabled),
		str(GameLoop.screen_hz_override)])
	if _fixed_scene:
		# 固定场面模式：真实模式同种子两次跑场面也不同——结算队列时间闸按墙钟判、音效播放按墙钟节流且
		# 每播一次在全局随机流上取一次音调。成对测量要同场面：时间闸关（调用方经 R301_SET 注入）、
		# 每物理步一个渲染帧（调用方带 --fixed-fps 60）、这里掐掉音效播放（空播放器表 = play 直接返回）
		if SfxBank.I != null:
			SfxBank.I._players.clear()
	# R301_HOOK：可选挂件脚本（res:// 路径）——开发方自带计时节点自己打印，主探针逻辑不变
	var hook_path := _env("R301_HOOK", "")
	if not hook_path.is_empty() and ResourceLoader.exists(hook_path):
		var hook: Node = (load(hook_path) as GDScript).new()
		root.add_child(hook)
		if hook.has_method("setup"):
			hook.call("setup", _gl)
		print("  探针挂件：%s" % hook_path)
	meta.stardust = 99999
	meta.crystals = 0
	meta.upgrades = {}
	meta.character_id = &"sentinel"
	meta.custom_weapon_id = ""
	meta.blessing_trait_id = BLESSING
	meta._settings = {}
	for tid_v: Variant in _gl.registry.traits.keys():
		meta.codex_traits[String(tid_v)] = true
	for wid_v: Variant in _gl.registry.weapons.keys():
		meta.codex_weapons[String(wid_v)] = true
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl._difficulty = GameConst.Difficulty.HARD
	# 开局保底随机遗物靠 registry 判空拦掉（对拍构筑只要快照里的 34 件）
	var rh: Variant = _gl.relic_handler
	var rh_reg: Variant = rh.registry
	rh.registry = null
	var run_seed := int(_env("R301_SEED", "0"))
	if _env("R301_SEED", "") != "":
		seed(run_seed)
		_gl.spawner.rng.seed = run_seed
	if not _gl.start_run():
		print("PROBE-FAIL start_run")
		quit(1)
		return
	rh.registry = rh_reg
	if _env("R301_SEED", "") != "":
		seed(int(_env("R301_SEED", "")))
		_gl.spawner.rng.seed = int(_env("R301_SEED", ""))
	_perf.boost_override = 0 if _mode == "noboost" else 1
	_perf.deep_override = int(_env("R301_DEEP", "-1"))
	_perf.load_tier_override = int(_env("R301_TIER", "-1"))   # R301_TIER：钉降载档位（-1 不钉，调速器真跑）
	for kv: String in _env("R301_SET", "").split(";", false):
		_apply_set(kv)
	# fps_cap 写口顺带触发手机侧物理 60Hz/追赶帽 1 的应用（桌面缺省 120Hz/帽 8）
	meta.set_setting("fps_cap", int(_env("R301_FPS_CAP", "60")))
	_gl.stage_probe_enabled = true
	_gl.player.unlocked_slots = _gl.player.slot_cap_total()   # 快照 6 槽全开（波次里程碑解锁）
	var granted := 0
	var rejected := 0
	var relics_ok := 0
	for rid: String in RELICS:
		var rid_name := StringName(rid)
		if rh.activate(rid_name):
			relics_ok += 1
			_gl.card_generator.owned_relics.append(rid_name)
	# R301_RELICS=all：快照 34 件之外把注册表里其余遗物也全部激活（「增益与敌人数一起上」的上沿工况）
	if _env("R301_RELICS", "") == "all":
		for rid_v: Variant in (_gl.registry as DataRegistry).relics.keys():
			var rid_name := StringName(String(rid_v))
			if rh.activate(rid_name):
				relics_ok += 1
				_gl.card_generator.owned_relics.append(rid_name)
		print("  遗物全开：%d 件" % relics_ok)
	for slot: Dictionary in BUILD:
		if _skip_weapon(String(slot["w"])):
			continue
		var wd: WeaponData = _gl.registry.get_weapon(StringName(String(slot["w"])))
		if wd == null:
			continue
		var w: WeaponBase = null
		for ws: Variant in _gl.player.weapon_slots:
			if ws != null and is_instance_valid(ws) and ws.data == wd:
				w = ws
				break
		if w == null:
			# add_weapon 自带落槽——再调 equip_weapon 会把同一实例重复占两个槽（首轮 W9/W2 双占、W3/W4 被挤掉）
			w = _gl.player.add_weapon(wd)
			if w == null:
				rejected += 1
				continue
		while w.level < WeaponBase.MAX_LEVEL:
			w.level_up()                     # 正规升满：Lv5 质变置位 + 重铺钩子（直写 level=5 不质变）
		for tid: Variant in slot["t"]:
			var td: TraitData = _gl.registry.get_trait(StringName(String(tid)))
			if td == null:
				continue
			for i in range(int(slot["t"][tid])):
				if w.attach_trait(td.duplicate() as TraitData):
					granted += 1
				else:
					rejected += 1
	print("  构筑：词条层挂载 %d，拒绝 %d；遗物 %d/%d" % [granted, rejected, relics_ok, RELICS.size()])
	for i in range(_gl.player.weapon_slots.size()):
		var ws2: Variant = _gl.player.weapon_slots[i]
		if ws2 == null or not is_instance_valid(ws2):
			continue
		var wb: WeaponBase = ws2
		var tinfo := ""
		if wb.trait_stack != null:
			for tb: TraitBase in wb.trait_stack.traits:
				tinfo += "%s×%d " % [String(tb.data.id) if tb.data != null else "?", tb.layers]
		print("  槽%d %s Lv%d 条%d [%s]" % [i, String(wb.data.id), int(wb.level),
			(0 if wb.trait_stack == null else wb.trait_stack.traits.size()), tinfo])
	print("  槽 %d/%d" % [int(_gl.player.unlocked_slots), _gl.player.slot_cap_total()])
	print("  Engine.max_fps=%d 物理%dHz 追赶帽%d" % [Engine.max_fps, Engine.physics_ticks_per_second,
		Engine.max_physics_steps_per_frame])
	var pipe_b: Variant = _gl.get("pipeline")
	var dps: Script = pipe_b.get_script() as Script if pipe_b is Object else null
	var has_q := false
	if dps != null:
		for m: Dictionary in dps.get_script_method_list():
			has_q = has_q or String(m.get("name", "")) == "queue_on"
	if has_q:
		# 门判读口：queue_on=true 且 时间闸=false = 测到的不是手机行为（r301_gate.py 判 FAIL）
		print("  结算队列 queue_on=%s 时间闸=%s" % [str(dps.call("queue_on")), str(dps.call("time_gate_on"))])
	else:
		print("  结算队列 未接入（管线无 queue_on）")
	if _rof != 1.0:
		_gl.player.rof_mult = _rof
		_gl.player.refresh_weapon_intervals()
		print("  射速倍率 ×%.2f（全武器节拍）" % _rof)
	if _copies > 0:
		var copy_ids: Array[String] = ["W9_arc_slash", "W8_orbit_field"]
		if _copies >= 2:
			copy_ids.append("W9_arc_slash")
		for sid: String in copy_ids:
			var src := _find_weapon(sid)
			if src == null:
				continue
			var copy: WeaponBase = _gl.player._make_weapon_copy(src)
			if copy != null:
				_gl.player._summon_copies.append(copy)
				_gl.player._summon_meta_base.append((src as WeaponBase).meta_atk_pct)
		print("  常驻副本 %d 件（%s）" % [_gl.player._summon_copies.size(), " ".join(copy_ids)])
	await _wait_bake()
	if _env("R301_SEED", "") != "":
		# 开表前再钉一次：烘焙等待的帧数随线程时序变，等待期间常驻节点消耗的全局随机数次数跟着变——
		# 不重钉则同种子两次跑从第一秒起场面就不同，读数漂 25%~60%
		seed(run_seed)
		_gl.spawner.rng.seed = run_seed
		rh.rng.seed = run_seed          # 遗物掷骰流默认带熵种子，不钉则遗物触发逐次运行不同
		if _fixed_scene:
			# 固定场面模式另钉卡池流：升级选卡每次开局重掷，选到的卡不同则构筑走向不同
			_gl.card_generator.rng.seed = run_seed
			_gl.card_generator._sublime_rng.seed = run_seed
	_gl.wave_director.start_wave(65)
	var sent := _FlushSentinel.new()
	sent.probe = self
	root.add_child(sent)
	var phase := _PhaseProbe.new()
	phase.probe = self
	root.add_child(phase)
	RenderingServer.frame_pre_draw.connect(_close_draw_span)
	RenderingServer.frame_post_draw.connect(_on_post_draw)
	process_frame.connect(_on_frame)
	_timer = Timer.new()
	_timer.wait_time = 1.0
	_timer.process_mode = Node.PROCESS_MODE_ALWAYS
	_timer.timeout.connect(_on_second)
	root.add_child(_timer)
	_t0_us = Time.get_ticks_usec()
	_last_frame_us = _t0_us
	_timer.start()


func _apply_set(p_kv: String) -> void:
	# R301_SET=资源路径:静态变量名:值[;…]——探针内切各包静态开关，值按变量现值类型转
	# 路径自带 "res://"，从右往左切两刀（整体按 ":" 切会把路径切碎）；不带协议头的按 res:// 补
	var i_val: int = p_kv.rfind(":")
	var i_name: int = p_kv.rfind(":", i_val - 1)
	var path: String = p_kv.substr(0, i_name) if i_name > 0 else ""
	if not path.begins_with("res://"):
		path = "res://" + path
	if i_val < 0 or i_name <= 0 or not ResourceLoader.exists(path):
		print("  R301_SET 跳过（格式或路径不对）：%s" % p_kv)
		return
	var f: PackedStringArray = PackedStringArray([path, p_kv.substr(i_name + 1, i_val - i_name - 1), p_kv.substr(i_val + 1)])
	var sc: GDScript = load(f[0])
	var cur: Variant = sc.get(f[1]) if sc != null else null
	if cur == null:
		print("  R301_SET 跳过（静态变量不存在）：%s" % p_kv)
		return
	var v: Variant = null
	if cur is bool:
		v = f[2] == "1" or f[2] == "true"
	elif cur is int:
		v = int(f[2])
	elif cur is float:
		v = float(f[2])
	else:
		print("  R301_SET 跳过（只支持 bool/int/float）：%s" % p_kv)
		return
	sc.set(f[1], v)
	print("  R301_SET %s → %s" % [p_kv, str(v)])


func _wait_bake() -> void:
	# 包 A 烘焙键全部就绪/失败（或超 600 帧）再开表——否则门全程走即时绘制，测不到烘焙路径
	if not ResourceLoader.exists(BAKE_SCRIPT):
		return
	var mb: GDScript = load(BAKE_SCRIPT)
	var has := false
	if mb != null:
		for m: Dictionary in mb.get_script_method_list():
			has = has or String(m.get("name", "")) == "pending"
	if not has:
		print("  烘焙等待跳过：%s 无 static pending()" % BAKE_SCRIPT)
		return
	_gl.change_state(GameConst.GameStatus.PAUSED)
	var left := -1
	for i in 600:
		await process_frame
		left = int(mb.call("pending"))
		if left == 0:
			break
	_gl.change_state(GameConst.GameStatus.PLAYING)
	print("  烘焙等待结束：未就绪键 %d" % left)


func _on_second() -> void:
	# 固定场面模式跑得比墙钟快（每步一个渲染帧、不限帧），秒标签改按游戏秒计数——否则两次跑的秒标签对不上
	_sec_n += 1
	var elapsed := _sec_n if _fixed_scene else int((Time.get_ticks_usec() - _t0_us) / 1000000)
	_drain_level_flow()
	if _gl.state == GameConst.GameStatus.PAUSED:
		_gl.change_state(GameConst.GameStatus.PLAYING)   # 离屏窗失焦自动暂停——探针强制续战
	var gaps := _frame_gaps
	_frame_gaps = PackedInt64Array()
	var xn := _xgaps.size()
	_xgaps = PackedInt64Array()
	var en_n: int = _gl.spawner.active.size()
	var pr_n: int = _gl.diag_live_projectiles()
	gaps.sort()
	var n := gaps.size() + xn
	var gn := gaps.size()
	var over17 := 0
	for g: int in gaps:
		if g > 16700:
			over17 += 1
	var draw_total := 0
	var rows: Array = []
	for k: Variant in _draw_us.keys():
		draw_total += int(_draw_us[k])
		rows.append([String(k), int(_draw_n.get(k, 0)), int(_draw_us[k])])
	rows.sort_custom(func(a: Array, b: Array) -> bool: return int(a[2]) > int(b[2]))
	_draw_us.clear()
	_draw_n.clear()
	var top := ""
	for i in range(mini(4, rows.size())):
		var r: Array = rows[i]
		top += " %s×%d=%d" % [String(r[0]), int(r[1]), int(r[2])]
	var cur := Engine.get_physics_frames()
	var wall_us := Time.get_ticks_usec()
	var wall := 0.001 if _last_sec_us <= 0 else float(wall_us - _last_sec_us) / 1000000.0
	_last_sec_us = wall_us
	var w9 := _find_w9()
	if w9 != null and w9.get("orbit_field") != null:
		_strike_n = (w9.get("orbit_field") as OrbitField).collect_engaged_strikes().size()
	var slot: Dictionary = ArcSlash.child_slot_pool_stats()
	# 烘焙读数：回落/失败/搬移取本秒增量（源是累计值）；命令=每步绘制命令条数（合计/仍在脚本绘制）
	var bake_s := ""
	if ResourceLoader.exists(BAKE_SCRIPT) and ResourceLoader.exists(LAYER_SCRIPT):
		var st: Dictionary = (load(BAKE_SCRIPT) as GDScript).call("stats")
		var cm: Dictionary = (load(LAYER_SCRIPT) as GDScript).call("commands_per_step")
		var fb := int(st.get("fallback_hits", 0))
		var cp := int(st.get("compactions", 0))
		bake_s = " | 回落=%d 失败=%d 搬=%d 命令=%d/%d 溢出=%d" % [
			fb - _bake_fb_last, int(st.get("failed", 0)), cp - _bake_cp_last,
			int(cm.get("total", 0)), int(cm.get("fallback", 0)), int(slot["overflow_created"])]
		_bake_fb_last = fb
		_bake_cp_last = cp
	var crowd_s := " | 墙=%5.2f 刀窗=%5.1f 槽活=%2d 新=%4d 近120=%3d 近300=%3d 砍=%d 剔=%d%s" % [
		wall, float(_open_sum) / float(maxi(_open_n, 1)), int(slot["active"]), int(slot["news"]),
		_near120, _near300, _strike_n, maxi(xn, _xsteps), bake_s]
	_xsteps = 0
	_open_sum = 0
	_open_n = 0
	var steps := 0 if _last_phys_frame < 0 else maxi(cur - _last_phys_frame, 0)
	_last_phys_frame = cur
	# 每步口径（步相/注入）分母 = 物理步数；余段是每帧量，分母 = 帧数。不设帧率帽时帧数 > 步数，混用会把步相摊薄
	var sn := maxi(_step_n, 1)
	var fn_ := maxi(n, 1)
	var seg_s := ""
	for k: String in SEG_KEYS:
		seg_s += " %s=%5.2f/%4.1f" % [k, float(_segs.get(k, 0)) / 1000.0 / fn_, float(_segs_max.get(k, 0)) / 1000.0]
	# 分三段拼：长格式串单点出错会整头不出行（R287 先例），拆开才能定位到段
	var head := "t=%3d fps=%3d 模=%2d 帧=%3d 敌=%3d 弹=%3d o=%5d dc=%5d 深%d 载%d" % [
		elapsed, int(Engine.get_frames_per_second()), steps, n, en_n, pr_n,
		int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME)),
		int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)),
		1 if bool(_perf.call("deep_load")) else 0, int(_perf.call("load_tier"))]
	var fram := " | 帧ms p50=%5.1f p95=%5.1f p99=%5.1f max=%6.1f >17:%2d" % [
		_pct(gaps, gn, 0.50) / 1000.0, _pct(gaps, gn, 0.95) / 1000.0, _pct(gaps, gn, 0.99) / 1000.0,
		(float(gaps[gn - 1]) / 1000.0) if gn > 0 else 0.0, over17]
	var tail := " | 步相=%5.2f 峰=%5.1f | 余段(均/峰)%s | 绘Σ%6d%s" % [
		float(_step_us) / 1000.0 / sn, _step_max / 1000.0, seg_s, draw_total, top]
	var emul_s := ""
	if _emul:
		emul_s = " | 注入=%4.1fms/帧" % (float(_emul_busy_us) / 1000.0 / sn)
	_last_dc = int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
	# 慢步=本秒最慢一步（仿真后 实耗含脚本绘制 脚本绘制 秒内步序）；慢帧=本秒最慢一帧（间隔 步相和 余段）
	var ss: Dictionary = _slow_step
	var sf: Dictionary = _slow_frame
	var fs: Dictionary = sf.get("segs", {})
	var slow_s := " | 慢步 %.1f %.1f %.2f %d 慢帧 %.1f %.1f %.1f %.1f %.1f %.1f %.1f" % [
		float(ss.get("tot", 0)) / 1000.0, float(ss.get("real", 0)) / 1000.0, float(ss.get("draw", 0)) / 1000.0,
		int(ss.get("pos", -1)), float(sf.get("gap", 0)) / 1000.0, float(sf.get("step", 0)) / 1000.0,
		float(fs.get("物服", 0)) / 1000.0, float(fs.get("闲相", 0)) / 1000.0, float(fs.get("渲前", 0)) / 1000.0,
		float(fs.get("渲中", 0)) / 1000.0, float(fs.get("渲后", 0)) / 1000.0]
	var stg: Dictionary = ss.get("stages", {})
	var sk: Array = stg.keys()
	sk.sort_custom(func(x: Variant, y: Variant) -> bool: return int(stg[x]) > int(stg[y]))
	for i in range(mini(6, sk.size())):
		slow_s += " %s:%.2f" % [String(sk[i]), float(stg[sk[i]]) / 1000.0]
	var hi := _hist.size() - 1
	while hi > 0 and _hist[hi] == 0:
		hi -= 1
	var hs: Array[String] = []
	for i in range(hi + 1):
		hs.append(str(_hist[i]))
	slow_s += " 直方=" + ":".join(hs)
	_hist.fill(0)
	var can_s := ""
	if not _can_us.is_empty():
		var cs := _can_us
		cs.sort()
		var cn := cs.size()
		can_s = " | 检次=%d 检低=%d 检中=%d 检高=%d 检峰=%d" % [
			CANARY_N, cs[0], cs[cn >> 1], cs[int(float(cn - 1) * 0.9)], cs[cn - 1]]
		_can_us = PackedInt32Array()
	print(head + fram + tail + emul_s + crowd_s + slow_s + can_s)
	_slow_step = {}
	_slow_frame = {}
	_emul_busy_us = 0
	_step_us = 0
	_step_max = 0
	_step_n = 0
	_segs.clear()
	_segs_max.clear()
	if elapsed >= _run_seconds or _gl.state == GameConst.GameStatus.GAME_OVER:
		_finish()


func _pct(p_sorted: PackedInt64Array, p_n: int, p_q: float) -> int:
	if p_n <= 0:
		return 0
	return p_sorted[clampi(int(float(p_n - 1) * p_q), 0, p_n - 1)]


func _on_frame() -> void:
	# 帧入口：帧间隔=相邻两次 process_frame 的墙钟差
	var now := Time.get_ticks_usec()
	if is_instance_valid(_gl.player):
		_gl.player.hp = _gl.player.max_hp      # 探针站桩不走位——锁血保跑完全程
	var gap: int = now - _last_frame_us
	_frame_gaps.append(gap)
	_last_frame_us = now
	if gap > int(_slow_frame.get("gap", 0)) and Engine.get_process_frames() != _drain_frame + 1:
		_slow_frame = {"gap": gap, "segs": _f2.duplicate(), "step": _f2_step_us}
	_f2.clear()
	_f2_step_us = 0
	if _drain_hit and Engine.get_process_frames() == _drain_frame + 1:
		# 选卡收口的下一帧：刚量到的间隔含卡片界面开合，挪出分位统计
		_drain_hit = false
		_xgaps.append(_frame_gaps[_frame_gaps.size() - 1])
		_frame_gaps.resize(_frame_gaps.size() - 1)
	if now - _last_walk_us >= 500000:
		_last_walk_us = now
		_connect_draws_walk(_gl)


func _phys_first() -> void:
	var now := Time.get_ticks_usec()
	if _postdraw_us >= 0:
		_add_seg("渲后", now - _postdraw_us)
	_last_render_us = int(_fsegs.get("物服", 0)) + int(_fsegs.get("闲相", 0)) \
		+ int(_fsegs.get("渲前", 0)) + int(_fsegs.get("渲中", 0))
	_fsegs.clear()
	if _step_n % 6 == 0:
		_crowd_tick()
		now = Time.get_ticks_usec()
	_phys_first_us = now
	_step_n += 1


func _phys_flush_end() -> void:
	var now := Time.get_ticks_usec()
	_close_draw_span()
	var spin: int = 0
	if _emul:
		# 电脑等效慢机：步相（去脚本绘制）与脚本绘制分别按系数补忙等——补时落在步相内，
		# 调速器读到的步耗时/帧耗时即「真机口径」
		spin = int(round((_emul_sim - 1.0) * float(now - _phys_first_us - _step_draw_us)
			+ (_emul_draw - 1.0) * float(_step_draw_us)))
		_spin(spin)
		_emul_busy_us += spin
		now = Time.get_ticks_usec()
	var draw_us: int = _step_draw_us
	_step_draw_us = 0
	if _drain_hit and Engine.get_process_frames() == _drain_frame:
		_xsteps += 1                  # 本步含选卡收口（真机是暂停态，不占游戏帧），不入步相/峰值
		_step_n -= 1
		_phys_end_us = now
		step_done.emit(now - _phys_first_us, spin, draw_us, 1)
		return
	var st: int = now - _phys_first_us
	_f2_step_us += st
	if st > int(_slow_step.get("tot", 0)):
		var g: Node = _gl
		_slow_step = {"tot": st, "real": st - spin, "draw": draw_us,
			"pos": Engine.get_physics_frames() % 60,
			"stages": (g.get("stage_probe_us").duplicate() if g != null and is_instance_valid(g) else {})}
	if _hist.is_empty():
		_hist.resize(30)
	_hist[clampi(int(float(st) / 2000.0), 0, 29)] += 1
	_step_us += st
	_step_max = maxi(_step_max, st)
	_phys_end_us = now
	_can_probe()
	step_done.emit(st, spin, draw_us, 0)


func _can_probe() -> void:
	# 机器状态自检：固定工作量计时，不入步相。后台负载拖慢本进程时这秒读数不可信，判读按它作废（r301_gate.py）
	var c0 := Time.get_ticks_usec()
	for i in CANARY_N:
		_canary_x = _canary_x * 1.0000001 + 1.0e-7
	if _canary_x >= 2.0:
		_canary_x -= 1.0
	_can_us.append(Time.get_ticks_usec() - c0)


func _find_w9() -> Node:
	return _find_weapon("W9_arc_slash")


func _find_weapon(p_id: String) -> Node:
	if _gl == null or not is_instance_valid(_gl.player):
		return null
	for w: Variant in _gl.player.weapon_slots:
		if w != null and is_instance_valid(w) and (w as WeaponBase).data != null \
				and String((w as WeaponBase).data.id) == p_id:
			return w
	return null


func _count_open(p_n: Node) -> int:
	var c := 0
	if p_n is ArcSlash and (p_n as ArcSlash).window_left > 0.0:
		c += 1
	for ch in p_n.get_children():
		c += _count_open(ch)
	return c


func _crowd_tick() -> void:
	# 采样 + 近身围杀工况（在步相计时之外——探针自身开销不入步相）
	var pl: Node2D = _gl.player
	if not is_instance_valid(pl):
		return
	var pos: Vector2 = pl.global_position
	var w9 := _find_w9()
	if w9 != null:
		_open_sum += _count_open(w9)
		_open_n += 1
		var grid = (w9 as WeaponBase).enemy_grid
		if grid != null:
			_near120 = (grid as SpaceGrid).query_circle(pos, 120.0).size()
			_near300 = (grid as SpaceGrid).query_circle(pos, 300.0).size()
	if _crowd_r <= 0.0:
		return
	for e: Node2D in _gl.spawner.active:
		if e == null or not is_instance_valid(e) or bool(e.get("dead")):
			continue
		if e.global_position.distance_to(pos) > _crowd_r:
			e.global_position = pos + Vector2.from_angle(randf() * TAU) \
				* (_crowd_r * (0.55 + 0.45 * randf()))
			EnemySimFacade.report_teleport(e)


func _idle_first() -> void:
	var now := Time.get_ticks_usec()
	if _phys_end_us >= 0:
		_add_seg("物服", now - _phys_end_us)      # 物理服步 + 步后二次冲刷
	_idle_first_us = now


func _idle_flush_end() -> void:
	var now := Time.get_ticks_usec()
	_add_seg("闲相", now - _idle_first_us)
	_close_draw_span()
	_idle_end_us = now
	idle_done.emit(now - _idle_first_us)


func _on_post_draw() -> void:
	var now := Time.get_ticks_usec()
	if _predraw_us >= 0:
		_add_seg("渲中", now - _predraw_us)      # 剔除/合批/光栅提交
	_predraw_us = -1
	_idle_end_us = -1
	_postdraw_us = now


func _spin(p_us: int) -> void:
	if p_us <= 0:
		return
	var end := Time.get_ticks_usec() + p_us
	while Time.get_ticks_usec() < end:
		pass


func _add_seg(p_key: String, p_us: int) -> void:
	_segs[p_key] = int(_segs.get(p_key, 0)) + p_us
	_fsegs[p_key] = int(_fsegs.get(p_key, 0)) + p_us
	_f2[p_key] = int(_f2.get(p_key, 0)) + p_us
	_segs_max[p_key] = maxi(int(_segs_max.get(p_key, 0)), p_us)


func _close_draw_span() -> void:
	if _draw_prev != null and is_instance_valid(_draw_prev):
		_acc_draw(_draw_prev, Time.get_ticks_usec() - _draw_t0_us)
	_draw_prev = null
	var now := Time.get_ticks_usec()
	if _idle_end_us >= 0 and _predraw_us < 0:
		_add_seg("渲前", now - _idle_end_us)      # 闲相收口→frame_pre_draw（帧间隔 glue）
		_predraw_us = now
		if _emul:
			# 渲染地板：真机口径 a+b×dc，扣掉电脑本帧已付的 物服/闲相/渲前 与上帧渲染实测
			var floor_us := int(round((_emul_floor_a + _emul_floor_b * float(_last_dc)
				+ _emul_fix) * 1000.0))
			var paid := int(_fsegs.get("物服", 0)) + int(_fsegs.get("闲相", 0)) + int(_fsegs.get("渲前", 0))
			var extra := maxi(floor_us - paid - _last_render_us, 0)
			_spin(extra)
			_emul_busy_us += extra
			_predraw_us = Time.get_ticks_usec()


func _acc_draw(p_node: CanvasItem, p_us: int) -> void:
	var k := _class_key(p_node)
	_draw_us[k] = int(_draw_us.get(k, 0)) + p_us
	_draw_n[k] = int(_draw_n.get(k, 0)) + 1
	_draw_all_us[k] = int(_draw_all_us.get(k, 0)) + p_us
	_draw_all_n[k] = int(_draw_all_n.get(k, 0)) + 1
	_step_draw_us += p_us


func _class_key(p_node: Node) -> String:
	var scr: Script = p_node.get_script()
	return scr.resource_path.get_file().get_basename() if scr != null else p_node.get_class()


func _on_draw_sig(p_node: CanvasItem) -> void:
	var now := Time.get_ticks_usec()
	if _draw_prev != null and is_instance_valid(_draw_prev):
		_acc_draw(_draw_prev, now - _draw_t0_us)
	_draw_prev = p_node
	_draw_t0_us = now


func _connect_draws_walk(p_node: Node) -> void:
	if p_node is CanvasItem and _is_drawing(p_node):
		var cb := _on_draw_sig.bind(p_node)
		if not (p_node as CanvasItem).draw.is_connected(cb):
			(p_node as CanvasItem).draw.connect(cb)
	for c: Node in p_node.get_children():
		_connect_draws_walk(c)


func _is_drawing(p_node: Node) -> bool:
	var scr: Script = p_node.get_script()
	if scr == null:
		return false
	var path := scr.resource_path
	if not _draw_cache.has(path):
		var has := false
		for m: Dictionary in scr.get_script_method_list():
			if String(m.get("name", "")) == "_draw":
				has = true
				break
		_draw_cache[path] = has
	return bool(_draw_cache[path])


func _drain_level_flow() -> void:
	# 选卡收口（growth_bench 同款手动路径）：LEVEL_UP 开窗 → AutoIdleStrategy 选卡真链
	_gl._consume_deferred_level_open()
	var guard := 0
	while guard < 600:
		guard += 1
		if _gl.state == GameConst.GameStatus.LEVEL_UP and _gl.card_select_ui.is_open:
			_gl._auto_card_choose()
			_drain_hit = true
			_drain_frame = Engine.get_process_frames()
			continue
		break


func _finish() -> void:
	_timer.stop()
	process_frame.disconnect(_on_frame)
	RenderingServer.frame_pre_draw.disconnect(_close_draw_span)
	RenderingServer.frame_post_draw.disconnect(_on_post_draw)
	var ds: Node = root.get_node("/root/DebugStats")
	var hist: Dictionary = ds.get("_diag_added_hist")
	var hk: Array = hist.keys()
	hk.sort()
	var htop := ""
	for k: Variant in hk:
		htop += "%s=%d " % [String(k), int(hist[k])]
	print("  加N 直方图：%s" % htop)
	# 弹核门面懒登记——开打前查恒 false，收尾再读才是本局真值
	var ef: Variant = EnemySimFacade.instance
	var pf: Variant = ProjSimFacade.instance
	print("  模拟核 门=%s 可用=%s 敌=%s 弹=%s" % [str(FissionSim.NATIVE_SIM),
		str(FissionSim.native_available()), str(ef != null and bool(ef.call("native_on"))),
			str(pf != null and bool(pf.call("native_on")))])
	print("  模拟核 混合槽在册数（收尾快照）_hybrid_n=%s" % str(ef.get("_hybrid_n") if ef != null else "无门面"))
	var pipe: Variant = _gl.get("pipeline")
	var pstat: Dictionary = pipe.call(&"stats") if pipe != null and pipe.has_method(&"stats") else {}
	print("  伤害管线统计（整局累计）settles=%d dropped_dupe=%d" % [
		int(pstat.get("settles", 0)), int(pstat.get("dropped_dupe", 0))])
	# M1 整局累计分项：settle_overload_drop（硬帽裁掉=伤害丢失）是门判据，必须为 0
	var m1: String = ""
	for k: String in ["settle_enqueued", "settle_land_fresh", "direct_settles", "settle_flush",
			"settle_stale_flush", "settle_flush_dead", "settle_flush_reuse", "settle_overload_drop",
			"settle_reset_drop", "time_gate_stops", "time_gate_stop_entries"]:
		m1 += " %s=%d" % [k, int(pstat.get(k, 0))]
	print("  结算队列整局累计%s" % m1)
	var drows: Array = []
	for k: Variant in _draw_all_us.keys():
		drows.append([String(k), int(_draw_all_n.get(k, 0)), int(_draw_all_us[k])])
	drows.sort_custom(func(a: Array, b: Array) -> bool: return int(a[2]) > int(b[2]))
	var dtot := ""
	for i in range(mini(10, drows.size())):
		var dr: Array = drows[i]
		dtot += " %s×%d=%.0fµs/次→%dms" % [String(dr[0]), int(dr[1]),
			(float(dr[2]) / float(dr[1])) if int(dr[1]) > 0 else 0.0, int(dr[2]) / 1000]
	print("  逐类绘制（全程）%s" % dtot)
	if OS.get_environment("IF_GODOT_HIDDEN_DESKTOP") == "1":
		print("  隐藏桌面 重摘次数=%d" % int((load("res://tests/_hidden_desktop.gd") as GDScript).call("count")))
	for l: String in (ds.get("_diag_lines") as Array):
		if l.begins_with("["):
			print("DIAG %s" % l)
	print("══ probe r301 结束 mode=%s ══" % _mode)
	quit(0)


class _FlushSentinel extends Node:
	# 物理相/闲相冲刷哨兵：最后一个 _physics_process/_process 入队，冲刷时越过全部重绘件
	var probe

	func _ready() -> void:
		process_priority = 1 << 30
		process_physics_priority = 1 << 30

	func _physics_process(_d: float) -> void:
		probe._phys_flush_end.call_deferred()

	func _process(_d: float) -> void:
		probe._idle_flush_end.call_deferred()


class _PhaseProbe extends Node:
	# 相首探针：最先跑的 _physics_process/_process——记相入口时戳
	var probe

	func _ready() -> void:
		process_priority = -(1 << 30)
		process_physics_priority = -(1 << 30)

	func _physics_process(_d: float) -> void:
		probe._phys_first()

	func _process(_d: float) -> void:
		probe._idle_first()
