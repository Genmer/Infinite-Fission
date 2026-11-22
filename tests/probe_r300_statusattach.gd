# tests/probe_r300_statusattach.gd — 帧内绘制对象归因探针（只读产品代码，不入电池：probe_ 前缀）
# 目的：vc98 真机 dc 600→3500（帧内对象 1675→4430）归因——复刻用户 w65 困难六武满构筑，
# 逐秒读 o/dc + t=5/t=14 逐节点隐藏归因（o=帧内绘制对象，前向渲染器下与 dc 等值）；R300_MODE 环境变量切归因臂（base/noboost/noW8/noW9/
# noW4/noW123）。窗口态须带隔离项目名（override.cfg）——勿动真实存档。
extends SceneTree

const MAIN_SCENE := "res://scenes/main.tscn"
const RUN_SECONDS := 16
# 用户 vc98 构筑快照（槽位 → 武器 id / 词条 id×层数）
const BUILD := [
	{"w": "W1_pistol", "t": {"MEC_HIT_BURST": 4, "MEC_SHIELD": 4, "AFF_SKILL_HASTE": 2, "ELE_SHOCK": 3,
		"MEC_BOUNCE": 5, "AFF_PROJ_SPD": 3, "AFF_CRIT_DMG": 5, "AFF_MULTI": 3, "AFF_ROF_UP": 4,
		"MEC_KILL_BLAST": 2, "MEC_RICOCHET_HALL": 5, "ELE_IGNITE": 3}},
	{"w": "W8_orbit_field", "t": {"MEC_BULLET_PARRY": 7, "ELE_REACTION_VOID": 19, "MEC_OVERKILL": 6,
		"MEC_ORBIT_LINK": 7, "SYN_FIRST_STRIKE": 3, "AFF_CDR": 3, "AFF_CRIT_RATE": 4,
		"MEC_CRIT_SHARD": 7, "SYN_FROST_EXEC": 4, "ELE_ARC_SURGE": 4, "AFF_RANGE": 8}},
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

var _gl: GameLoop = null
var _mode := "base"
var _draw_cache: Dictionary = {}


func _initialize() -> void:
	_run()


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
	_mode = OS.get_environment("R300_MODE")
	if _mode.is_empty():
		_mode = "base"
	AudioServer.set_bus_mute(0, true)
	print("══ probe r300 mode=%s renderer=%s（vc98 构筑复刻，w65 困难，%ds）══" % [
		_mode, str(ProjectSettings.get_setting("rendering/renderer/rendering_method")), RUN_SECONDS])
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
	# autoload 名（Meta/PerfGovernor）经 get_node 取——-s 入口脚本编译期不可见
	var meta: Variant = root.get_node("/root/Meta")
	meta.stardust = 20
	meta.crystals = 0
	meta.upgrades = {}
	meta.character_id = &"sentinel"
	meta.custom_weapon_id = ""
	meta.blessing_trait_id = ""
	meta._settings = {}
	for tid_v: Variant in _gl.registry.traits.keys():
		meta.codex_traits[String(tid_v)] = true
	for wid_v: Variant in _gl.registry.weapons.keys():
		meta.codex_weapons[String(wid_v)] = true
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl._difficulty = GameConst.Difficulty.HARD
	if not _gl.start_run():
		print("PROBE-FAIL start_run")
		quit(1)
		return
	var perf: Variant = root.get_node_or_null("/root/PerfGovernor")
	if perf != null:
		perf.boost_override = 0 if _mode == "noboost" else 1
	var granted := 0
	var rejected := 0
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
			w = _gl.player.add_weapon(wd)
			if w == null or not _gl.player.equip_weapon(w):
				rejected += 1
				continue
		w.level = 5
		for tid: Variant in slot["t"]:
			var td: TraitData = _gl.registry.get_trait(StringName(String(tid)))
			if td == null:
				continue
			for i in range(int(slot["t"][tid])):
				if w.attach_trait(td.duplicate() as TraitData):
					granted += 1
				else:
					rejected += 1
	print("  构筑：词条层挂载 %d，拒绝 %d" % [granted, rejected])
	_gl.wave_director.start_wave(65)
	for t in range(1, RUN_SECONDS + 1):
		await create_timer(1.0).timeout
		_drain_level_flow()
		if _gl.state == GameConst.GameStatus.PAUSED:
			_gl.change_state(GameConst.GameStatus.PLAYING)   # 离屏窗失焦自动暂停——探针强制续战
		var en_n: int = _gl.spawner.active.size()
		var o_n := _o_count()
		var dc_n := int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME))
		print("t=%2d st=%d 敌=%3d fps=%3d o=%5d dc=%5d" % [t, int(_gl.state), en_n,
			Engine.get_frames_per_second(), o_n, dc_n])
		if t == 5 or t == RUN_SECONDS - 2:
			await _attribute(t)
		if _gl.state == GameConst.GameStatus.GAME_OVER:
			print("  玩家阵亡于 %ds——普查止于此" % t)
			break
	print("══ probe r300 结束 mode=%s ══" % _mode)
	quit(0)


func _drain_level_flow() -> void:
	# 选卡收口（growth_bench 同款手动路径）：LEVEL_UP 开窗 → AutoIdleStrategy 选卡真链
	_gl._consume_deferred_level_open()
	var guard := 0
	while guard < 600:
		guard += 1
		if _gl.state == GameConst.GameStatus.LEVEL_UP and _gl.card_select_ui.is_open:
			_gl._auto_card_choose()
			continue
		break


func _is_drawing(p_node: Node) -> bool:
	# 真绘制件：内置绘制类，或脚本覆写 _draw（按脚本路径缓存）
	if p_node is Sprite2D or p_node is AnimatedSprite2D or p_node is Label or p_node is Line2D \
			or p_node is Polygon2D or p_node is ColorRect or p_node is TextureRect \
			or p_node is NinePatchRect:
		return true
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


func _owner_key(p_node: Node) -> String:
	# 归属键：沿父链上溯到直接挂在 GameLoop/根/CanvasLayer 下的祖先，取其脚本名
	var n: Node = p_node
	var key := ""
	while n != null and n != _gl and n != root and not (n is CanvasLayer):
		var scr: Script = n.get_script()
		key = scr.resource_path.get_file().get_basename() if scr != null else String(n.name)
		n = n.get_parent()
	return key




func _o_count() -> int:
	return int(RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_OBJECTS_IN_FRAME))


func _o_avg(p_frames: int) -> float:
	# 多帧平均（单帧 o 噪声 ±100——归因须均值）
	var s := 0.0
	for i in range(p_frames):
		await process_frame
		s += float(_o_count())
	return s / float(p_frames)






func _sname(p_n: Node) -> String:
	var scr: Script = p_n.get_script()
	return scr.resource_path.get_file().get_basename() if scr != null else p_n.get_class()


func _label(p_n: Node) -> String:
	var par: Node = p_n.get_parent()
	return "%s>%s" % [_sname(par) if par != null else "-", _sname(p_n)]


func _collect_player(p_node: Node, p_out: Array) -> void:
	# 玩家子树全部可见绘制节点（含玩家自身）
	if p_node is CanvasItem and (p_node as CanvasItem).is_visible_in_tree() and _is_drawing(p_node):
		p_out.append(p_node)
	for c: Node in p_node.get_children():
		_collect_player(c, p_out)


func _collect_groups(p_node: Node, p_groups: Dictionary) -> void:
	for c: Node in p_node.get_children():
		if c == _gl.player:
			continue                               # 玩家子树已逐节点归因
		if c is CanvasItem and (c as CanvasItem).is_visible_in_tree() and _is_drawing(c):
			var k := _owner_key(c)
			if p_node is Enemy:
				k = "敌挂件:" + String(c.name)       # 敌子件单列（本体 _draw 与挂件分离归因）
			if not p_groups.has(k):
				p_groups[k] = []
			(p_groups[k] as Array).append(c)
		_collect_groups(c, p_groups)


var _hidden: Array = []                       # frame_pre_draw 前强制隐藏的节点（归因窗口内）
var _late_hooked := false


func _late_hide() -> void:
	# 渲染前最后一刻隐藏（游戏逻辑 _process 里复显也无效——归因不受扰、渲染状态不被破坏）
	for n: Variant in _hidden:
		if n != null and is_instance_valid(n):
			(n as CanvasItem).visible = false


func _sample_hidden(p_nodes: Array, p_frames: int) -> float:
	# 藏一组节点取 o 均值，测完复原可见性
	for n: Node in p_nodes:
		(n as CanvasItem).visible = false
	_hidden = p_nodes
	if not _late_hooked:
		RenderingServer.frame_pre_draw.connect(_late_hide)
		_late_hooked = true
	var s := 0.0
	for i in range(p_frames):
		await process_frame
		s += float(_o_count())
	_hidden = []
	for n: Node in p_nodes:
		if is_instance_valid(n):
			(n as CanvasItem).visible = true
	return s / float(p_frames)


func _attribute(p_t: int) -> void:
	# 归因：玩家子树逐节点隐藏 + 其余归属分组隐藏，各取 16 帧 o 均值差（o=帧内绘制命令数）
	var base0: float = await _o_avg(24)
	print("  ══ 归因 t=%d（基线 o≈%.0f）══" % [p_t, base0])
	var pl_nodes: Array = []
	_collect_player(_gl.player, pl_nodes)
	var rows: Array = []
	for n: Node in pl_nodes:
		if not is_instance_valid(n):
			continue
		var v: float = await _sample_hidden([n], 16)
		rows.append([_label(n), 1, base0 - v])
		await process_frame
	var groups: Dictionary = {}
	_collect_groups(_gl, groups)
	for k: Variant in groups.keys():
		var arr: Array = groups[k]
		var live: Array = []
		for n: Node in arr:
			if is_instance_valid(n):
				live.append(n)
		if live.is_empty():
			continue
		var v: float = await _sample_hidden(live, 16)
		rows.append([String(k), live.size(), base0 - v])
		await process_frame
	var base1: float = await _o_avg(16)
	rows.sort_custom(func(a: Array, b: Array) -> bool: return float(a[2]) > float(b[2]))
	for r: Array in rows:
		if absf(float(r[2])) >= 12.0:
			print("  归因 %-36s 节点=%3d  Δo=%6.0f" % [String(r[0]), int(r[1]), float(r[2])])
	print("  （归因后基线 o≈%.0f；玩家子树绘制节点 %d）" % [base1, pl_nodes.size()])

