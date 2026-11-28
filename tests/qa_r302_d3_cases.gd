# R302 M2-D3 贴图后台线程焙像素用例体（qa_r302_d3 入口运行时 load；无头强制 bake_thread_override = 1）
# 口径见入口文件头。泵只由本套件直调（GameLoop 关 _process）；开线程的段收尾都回到 bake_shutdown()。
# 参考像素 = 同一队列在关态同步排空后逐键 get_data()。
extends RefCounted

const DRAIN_BUDGET_US := 20000       # MENU 口径排空预算（qa_r255_perf_cardwarm 同款）
const PLAY_BUDGET_US := 4000         # PLAYING 口径泵预算（渲染轴尾 4ms/帧）
const POLL_US_MAX := 300             # 已焙完未落账的键被惰性调用当场落账的主线程耗时粗界（µs）
const DRAIN_TIMEOUT_MS := 180000
const TF_PATH := "res://scripts/ui/texture_factory.gd"
const DELEGATES := {
	"W8_orbit_field": "res://scripts/combat/weapon/melee/orbit_field.gd",
	"W9_arc_slash": "res://scripts/combat/weapon/melee/arc_slash.gd",
	"W11_spirit_sword": "res://scripts/combat/weapon/melee/flying_sword_weapon.gd",
	"W12_ground_axe": "res://scripts/combat/weapon/melee/ground_axe_weapon.gd",
	"W13_great_sword": "res://scripts/combat/weapon/melee/orbit_weapon.gd",
}
const STORE_OWNERS := ["W8_orbit_field", "W9_arc_slash", "W12_ground_axe", "W13_great_sword"]   # 落账经 weapon_icon_store 写本脚本 _icon_cache 的

var _tree: SceneTree = null
var _fails: int = 0
var _passes: int = 0
var _gl: GameLoop = null
var _jobs: Array = []               # boot 后的预热队列快照（任何泵调用之前拍）
var _ref: Dictionary = {}           # 键 → 关态同步焙的像素字节
var _ref_img: Dictionary = {}       # 敌基图键 → 关态同步焙的 Image 像素字节
var _sync_calls: Dictionary = {}    # 键 → 同步入口（落账后惰性入口命中同一对象的断言用）
var _n_plan: int = 0                # 队列里能出贴图计划（后台焙）的项数
var _n_sync: int = 0                # 队列里仍走同步焙的项数
var _trace0: bool = false           # 进套件前的 texbake_trace（收尾还原）
var finished: bool = false          # run() 走到收尾（入口据此判「用例体中途停住」）


func _check(p_name: String, p_ok: bool, p_detail: String = "") -> void:
	if p_ok:
		_passes += 1
		print("PASS | " + p_name)
	else:
		_fails += 1
		print("FAIL | " + p_name + ("" if p_detail.is_empty() else "  [got: " + p_detail + "]"))


func fail_count() -> int:
	return _fails


func _thread() -> Thread:
	# 类名上不能直接调 get()：经脚本资源读静态变量（同一个已加载的 GDScript）
	return (load(TF_PATH) as GDScript).get("_bake_thread") as Thread


func run(p_tree: SceneTree) -> int:
	_tree = p_tree
	_trace0 = TextureFactory.texbake_trace
	TextureFactory.bake_thread_override = -1
	_boot()
	_test_source_guards()
	_test_head_of_segment()
	_test_bake_queue_order()
	_snapshot_queue()
	_test_closed_state_sync()
	_drain_closed_reference()
	await _test_open_drain_menu()
	await _test_open_playing_window()
	_test_duplicate_jobs()
	await _test_t2_icons()
	await _test_lazy_during_bake()
	await _test_exit_tree_shutdown()
	await _teardown()
	TextureFactory.texbake_trace = _trace0
	finished = true
	print("R302 M2-D3 后台线程焙像素汇总：PASS %d / FAIL %d（共 %d 项）" % [_passes, _fails, _passes + _fails])
	print("验收汇总：%d/%d 通过" % [_passes, _passes + _fails])
	return _fails


func _boot() -> void:
	_gl = GameLoop.new()
	_gl.name = "R302D3"
	_tree.get_root().add_child(_gl)         # 零 await boot：_ready 同步建完预热队列（qa_r267 先例）
	_gl.set_process(false)                  # 泵只由本套件直调（须在进树之后关）
	_gl.set_physics_process(false)
	_gl.set("_menu_dwell_s", 99.0)          # boss 挂机门放行
	_check("boot 就位（boot_ready / 预热队列非空 / GameLoop 不跑 _process）",
		_gl.boot_ready and not _gl._tex_prewarm_queue.is_empty() and not _gl.is_processing(),
		"boot_ready=%s 队列=%d processing=%s" % [str(_gl.boot_ready), _gl._tex_prewarm_queue.size(),
			str(_gl.is_processing())])
	_check("无头 + override -1（自动）→ 线程关", not TextureFactory.bake_enabled())


# ── 源级守卫 ──
func _test_source_guards() -> void:
	print("── 0) 源级守卫 ──")
	var gl_code: String = (_gl.get_script() as GDScript).source_code
	var p_start := gl_code.find("func _process(p_delta: float) -> void:")
	var p_end := gl_code.find("func _physics_process(")
	var menu_call := "_process_tex_prewarm(" + "4000)"
	var n_menu := 0
	if p_start >= 0 and p_end > p_start:
		n_menu = gl_code.substr(p_start, p_end - p_start).count(menu_call)
	_check("MENU 泵调用点源文本原样（_process 内恰 1 处，实 %d）" % n_menu, n_menu == 1)
	_check("PLAYING 泵调用点源文本原样", gl_code.contains("_process_tex_prewarm(_pw_budget.y, true)"))
	_check("泵函数签名原样",
		gl_code.contains("func _process_tex_prewarm(p_budget_us: int, p_playing: bool = false) -> void:"))
	_check("GameLoop._notification 的 NOTIFICATION_EXIT_TREE 挂了 bake_shutdown()",
		gl_code.contains("if p_what == NOTIFICATION_EXIT_TREE:\n\t\tTextureFactory.bake_shutdown()"))
	var tf_code: String = (load(TF_PATH) as GDScript).source_code
	var loop_a := tf_code.find("func _loop() -> void:")
	var loop_b := tf_code.find("static var _bake_thread")
	var loop_ok := loop_a >= 0 and loop_b > loop_a
	if loop_ok:
		var loop_code: String = tf_code.substr(loop_a, loop_b - loop_a)
		loop_ok = loop_code.contains("TextureFactory._rasterize(") and not loop_code.contains("create_from_image")
		loop_ok = loop_ok and not loop_code.contains("_cache[")
	_check("工作线程函数只跑像素循环（_loop 内有 _rasterize，无 create_from_image / 缓存写入）", loop_ok)
	var land_a := tf_code.find("static func _bake_land(")
	var land_b := tf_code.find("static func _shade(")
	var land_ok := land_a >= 0 and land_b > land_a
	if land_ok:
		var land_code: String = tf_code.substr(land_a, land_b - land_a)
		land_ok = land_code.contains("ImageTexture.create_from_image(") and land_code.contains("p_fn, \"tex\"")
		land_ok = land_ok and not land_code.contains("_rasterize(")
	_check("落账函数（主线程）建纹理 + 写缓存 + TEXBAKE 行（fn=传入的落账入口），不含像素循环", land_ok)
	_check("惰性调用当场落账的那条路标 fn=bake_take",
		tf_code.contains("_bake_land(item, \"bake_take\")"))
	_check("工作线程按低优先级起（不与游戏主线程抢 CPU）", tf_code.contains("Thread.PRIORITY_LOW"))


# ── a) 关态走原同步路径 ──
func _test_closed_state_sync() -> void:
	print("── a) 关态走原同步路径 ──")
	TextureFactory.bake_thread_override = 0
	_check("a override 0 → bake_enabled() 为假", not TextureFactory.bake_enabled())
	var cache: Dictionary = TextureFactory._cache
	var probe_fill := Color(0.33, 0.1, 0.77)
	var probe_plan: Dictionary = TextureFactory._plan_star(44, probe_fill)
	var probe_key := String(probe_plan[&"key"])
	_check("a 关态 bake_submit 返回假（不入后台）", not TextureFactory.bake_submit(probe_plan))
	cache.erase(probe_key)
	var q_before: int = _gl._tex_prewarm_queue.size()
	_gl._tex_prewarm_skip = 0
	_gl._tex_prewarm_queue.push_front({&"op": 3, &"fill": probe_fill})
	_gl._process_tex_prewarm(PLAY_BUDGET_US, true)
	_check("a 关态泵同步出队并当场入 _cache（在焙数 0、线程未起）",
		_gl._tex_prewarm_queue.size() < q_before + 1 and cache.has(probe_key)
			and TextureFactory.bake_inflight() == 0 and _thread() == null)
	cache.erase(probe_key)


# ── b) 段首优先 ──
func _test_head_of_segment() -> void:
	print("── b) 段首优先 ──")
	var lead_char: StringName = Meta.character_id
	var lead_weapon: StringName = _gl._starting_weapon_id(lead_char)
	var first_weapon := &""
	var first_skill := &""
	var weapons: Array[String] = []
	var skills: Array[String] = []
	for it_v: Variant in _gl._tex_prewarm_queue:
		var it: Dictionary = it_v
		if int(it.get(&"op", -1)) != 7:
			continue
		match String(it.get(&"tex", &"")):
			"weapon":
				if first_weapon == &"":
					first_weapon = it[&"id"]
				weapons.append(String(it[&"id"]))
			"skill":
				if first_skill == &"":
					first_skill = it[&"id"]
				skills.append(String(it[&"id"]))
	var reg_weapons: Array[String] = []
	for wid_v: Variant in _gl.registry.weapons:
		reg_weapons.append(String(wid_v))
	var reg_chars: Array[String] = []
	for cd_v: Variant in CharacterTable.CHARACTERS:
		reg_chars.append(String(cd_v.id))
	var detail := "%s / %s" % [String(first_weapon), String(first_skill)]
	_check("b op:7 段第一个武器图标项 = 初始武器（%s）" % String(lead_weapon),
		first_weapon == lead_weapon and _gl.registry.weapons.has(lead_weapon), detail)
	_check("b op:7 段第一个技能图标项 = 所选角色（%s）" % String(lead_char), first_skill == lead_char, detail)
	weapons.sort()
	skills.sort()
	reg_weapons.sort()
	reg_chars.sort()
	_check("b op:7 武器图标项 = 注册表全部武器（%d 项，无增减）" % weapons.size(), weapons == reg_weapons)
	_check("b op:7 技能图标项 = 全部角色（%d 项，无增减）" % skills.size(), skills == reg_chars)


# ── b2) 后台焙开着时的建队顺序 ──
func _test_bake_queue_order() -> void:
	print("── b2) 后台焙开着时的建队顺序 ──")
	var closed: Array = (_gl._tex_prewarm_queue as Array).duplicate(true)
	var lead_char: StringName = Meta.character_id
	var lead_weapon: StringName = _gl._starting_weapon_id(lead_char)
	TextureFactory.bake_thread_override = 1
	_gl._tex_prewarm_queue = []
	_gl._boot_prewarm_textures()
	var q: Array = _gl._tex_prewarm_queue
	var top_ok := q.size() > 1
	if top_ok:
		var j0: Dictionary = q[0]
		var j1: Dictionary = q[1]
		top_ok = int(j0.get(&"op", 0)) == 7 and String(j0.get(&"tex", &"")) == "weapon" \
			and j0.get(&"id") == lead_weapon \
			and int(j1.get(&"op", 0)) == 7 and String(j1.get(&"tex", &"")) == "skill" \
			and j1.get(&"id") == lead_char
	_check("b2 开态整队队首两项 = 初始武器图标 + 所选角色技能图标", top_ok,
		str(q.slice(0, 2)) if not q.is_empty() else "队列为空")
	var first_kind := -1                # 第一个常规 kind 项（op:0）——图标项要全排在它之前
	var last_icon := -1
	var n_t2 := 0
	var n_t2_noplan := 0
	var stray_boss: Array = []          # 常规段里以 boss 开头的 kind（下标:kind）——菜单泵的挂机门会停在它们上
	var tail_ok := 0                    # 队尾 14 项 = boss1~7 各两面
	var open_plain: Array = []
	var open_keys: Array = []
	for i in range(q.size()):
		var it: Dictionary = q[i]
		var op := int(it.get(&"op", 0))
		var kind := String(it.get(&"kind", &""))
		var is_t2 := op == 7 and String(it.get(&"tex", &"")) == "weapon_t2"
		if not is_t2:
			open_keys.append(JSON.stringify(it))
		if op != 7:
			open_plain.append(it)
		if op == 0 and first_kind < 0:
			first_kind = i
		if op == 0 and kind.begins_with("boss") and i < q.size() - 14:
			stray_boss.append("%d:%s" % [i, kind])
		if i >= q.size() - 14:
			var k := i - (q.size() - 14)
			if op == 0 and kind == "boss%d" % (k / 2 + 1) and bool(it.get(&"angry")) == (k % 2 == 1):
				tail_ok += 1
		if op == 7:
			last_icon = i
			if String(it.get(&"tex", &"")) == "weapon_t2":
				n_t2 += 1
				if _gl._tex_prewarm_plan(it).is_empty():
					n_t2_noplan += 1
	print("  开态队列 %d 项；常规段里以 boss 开头的 kind：%s" % [q.size(), str(stray_boss)])
	_check("b2 图标项（含质变图标）全部排在第一个常规 kind 之前（图标末项 %d / 首个 kind %d）" % [
		last_icon, first_kind], first_kind > 2 and last_icon >= 0 and last_icon < first_kind)
	_check("b2 队尾 14 项 = boss1~7 各两面（对上 %d 项）" % tail_ok, tail_ok == 14)
	_check("b2 质变图标项只给出得了贴图计划的武器入队（%d 项，出不了计划的 %d 项）" % [n_t2, n_t2_noplan],
		n_t2 > 0 and n_t2_noplan == 0)
	var closed_plain: Array = []
	var closed_keys: Array = []
	for it_v: Variant in closed:
		var it: Dictionary = it_v
		if int(it.get(&"op", 0)) != 7:
			closed_plain.append(it)
		closed_keys.append(JSON.stringify(it))
	open_keys.sort()
	closed_keys.sort()
	_check("b2 开态队列去掉质变图标项后与关态队列是同一批项（不多不少）", open_keys == closed_keys)
	_check("b2 图标以外的项（字形 / 共享域 / 常规 kind / boss）相对序与关态相同", open_plain == closed_plain)
	TextureFactory.bake_thread_override = 0
	_gl._tex_prewarm_queue = []
	_gl._boot_prewarm_textures()
	_check("b2 后台焙关着重建：队列与 boot 时逐项相同", _gl._tex_prewarm_queue == closed)
	TextureFactory.bake_thread_override = -1
	_gl._tex_prewarm_queue = closed


func _snapshot_queue() -> void:
	_jobs = (_gl._tex_prewarm_queue as Array).duplicate(true)
	for it_v: Variant in _jobs:
		var key := _job_key(it_v as Dictionary)
		if key == "":
			_n_sync += 1
			continue
		_n_plan += 1
		_sync_calls[key] = _sync_call_for(it_v as Dictionary)
	print("  预热队列 %d 项：可后台焙 %d（%d 个键）/ 仍同步 %d" % [_jobs.size(), _n_plan, _sync_calls.size(),
		_n_sync])


func _job_key(p_job: Dictionary) -> String:
	# 队列项的贴图计划键；出不了计划（仍同步焙的项）→ ""
	var plan: Dictionary = _gl._tex_prewarm_plan(p_job)
	return "" if plan.is_empty() else String(plan[&"key"])


func _key_list(p_keys: Array) -> Array[String]:
	var out: Array[String] = []
	for k_v: Variant in p_keys:
		out.append(String(k_v))
	return out


func _sync_call_for(p_job: Dictionary) -> Callable:
	# 预热队列项 → 它在同步路径上调用的 TextureFactory 入口
	var op := int(p_job.get(&"op", -1))
	if op == 0:
		var kind: StringName = p_job[&"kind"]
		var angry: bool = bool(p_job[&"angry"])
		return func() -> ImageTexture:
			return TextureFactory.enemy_tex(kind, angry)
	if op == 2:
		var fill: Color = p_job[&"fill"]
		var size: int = int(p_job.get(&"size", 64))
		var hl: bool = bool(p_job.get(&"hl", true))
		return func() -> ImageTexture:
			return TextureFactory.bead(fill, size, hl)
	if op == 3:
		var sfill: Color = p_job[&"fill"]
		return func() -> ImageTexture:
			return TextureFactory.star(44, sfill)
	if op == 5:
		return func() -> ImageTexture:
			return TextureFactory.crown()
	if op == 7:
		var tex_kind := String(p_job.get(&"tex", &""))
		if tex_kind == "weapon":
			var wid: StringName = p_job[&"id"]
			return func() -> ImageTexture:
				return TextureFactory.weapon_icon(wid)
		if tex_kind == "weapon_t2":
			var t2id: StringName = p_job[&"id"]
			return func() -> ImageTexture:
				return TextureFactory.weapon_icon_t2(t2id)
		if tex_kind == "skill":
			var cid: StringName = p_job[&"id"]
			return func() -> ImageTexture:
				return TextureFactory.skill_icon(cid)
		if tex_kind == "ring":
			var rfill: Color = p_job[&"fill"]
			return func() -> ImageTexture:
				return TextureFactory.ring_tex(rfill, 36, 5.0)
	return Callable()


# ── c) 关态同步排空取参考像素 ──
func _drain_closed_reference() -> void:
	print("── c) 关态同步排空取参考像素 ──")
	var cache: Dictionary = TextureFactory._cache
	# 可后台焙的键若 boot 期已被别处焙过，先清掉——这一遍排空把队列里每个键都焙一遍
	for k_v: Variant in _sync_calls.keys():
		cache.erase(k_v)
	(TextureFactory._img_cache as Dictionary).clear()
	(TextureFactory._delegate_tex as Dictionary).clear()
	(TextureFactory._delegate_has_tex as Dictionary).clear()
	for path_v: Variant in DELEGATES.values():
		var ic: Variant = (load(String(path_v)) as GDScript).get("_icon_cache")
		if ic is Dictionary:
			(ic as Dictionary).clear()
	var pre_keys: Array = cache.keys()
	var t0 := Time.get_ticks_msec()
	var pumps := 0
	while not _gl._tex_prewarm_queue.is_empty() and pumps < 4000:
		_gl._tex_prewarm_skip = 0
		_gl._process_tex_prewarm(DRAIN_BUDGET_US)
		pumps += 1
	_check("c 关态泵排空（%d 次泵 / %d ms）" % [pumps, Time.get_ticks_msec() - t0],
		_gl._tex_prewarm_queue.is_empty())
	for k_v: Variant in cache.keys():
		if pre_keys.has(k_v):
			continue
		var key := String(k_v)
		_ref[key] = (cache[k_v] as ImageTexture).get_image().get_data()
	var img_cache: Dictionary = TextureFactory._img_cache
	for k_v: Variant in _ref.keys():
		if img_cache.has(k_v):
			_ref_img[String(k_v)] = (img_cache[k_v] as Image).get_data()
	_check("c 参考像素取到（贴图 %d 键 / 敌基图 %d 键）" % [_ref.size(), _ref_img.size()],
		_ref.size() > 0 and _ref_img.size() > 0)


# ── d) 开态 MENU 泵排空同一队列 ──
func _test_open_drain_menu() -> void:
	print("── d) 开态 MENU 泵排空同一队列 ──")
	var cache: Dictionary = TextureFactory._cache
	var img_cache: Dictionary = TextureFactory._img_cache
	var delegate_tex: Dictionary = TextureFactory._delegate_tex
	for k_v: Variant in _ref.keys():
		cache.erase(k_v)
	img_cache.clear()
	delegate_tex.clear()
	(TextureFactory._delegate_has_tex as Dictionary).clear()
	for path_v: Variant in DELEGATES.values():
		var ic: Variant = (load(String(path_v)) as GDScript).get("_icon_cache")
		if ic is Dictionary:
			(ic as Dictionary).clear()
	var bake_jobs: Array = []
	var sync_jobs: Array = []
	for it_v: Variant in _jobs:
		if _job_key(it_v as Dictionary) == "":
			sync_jobs.append(it_v)
		else:
			bake_jobs.append(it_v)
	var n_bake: int = bake_jobs.size()
	var n_sync: int = sync_jobs.size()        # 泵就地出队：项数先记下来
	_gl._tex_prewarm_skip = 0
	TextureFactory.bake_thread_override = 1
	_check("d bake_thread_override=1 → bake_enabled() 为真", TextureFactory.bake_enabled())
	var over0: int = DebugStats.get_counter(&"tex_prewarm_atom_overruns")
	var window: int = _gl.TEX_PREWARM_BAKE_WINDOW
	_gl._tex_prewarm_queue = bake_jobs
	var t0 := Time.get_ticks_msec()
	var frames := 0
	var max_inflight := 0
	var max_pump_us := 0
	var max_pump_at := 0
	var pumps_over := 0
	var busy := true
	while busy and Time.get_ticks_msec() - t0 < DRAIN_TIMEOUT_MS:
		var pt0 := Time.get_ticks_usec()
		_gl._process_tex_prewarm(DRAIN_BUDGET_US)
		var pump_us := int(Time.get_ticks_usec() - pt0)
		frames += 1
		if pump_us > max_pump_us:
			max_pump_us = pump_us
			max_pump_at = frames
		if pump_us > PLAY_BUDGET_US:
			pumps_over += 1
		max_inflight = maxi(max_inflight, TextureFactory.bake_inflight())
		busy = not _gl._tex_prewarm_queue.is_empty() or TextureFactory.bake_inflight() > 0
		if busy:
			await _tree.process_frame
	print("  开态排空 %d 项可后台焙的队列项：%d 次泵 / %d ms / 在焙峰值 %d" % [
		n_bake, frames, int(Time.get_ticks_msec() - t0), max_inflight])
	print("  单次泵最大 %d µs（第 %d 次泵）；超 %d µs 的泵 %d 次" % [
		max_pump_us, max_pump_at, PLAY_BUDGET_US, pumps_over])
	_check("d 开态排空：队列空、在焙数 0", _gl._tex_prewarm_queue.is_empty()
		and TextureFactory.bake_inflight() == 0)
	_check("d 排空期间在焙数不超过前瞻窗 %d（峰值 %d）" % [window, max_inflight], max_inflight <= window)
	_check("d tex_prewarm_atom_overruns 增量 0（实 %d）且 _tex_prewarm_skip == 0（实 %d）" % [
		DebugStats.get_counter(&"tex_prewarm_atom_overruns") - over0, _gl._tex_prewarm_skip],
		DebugStats.get_counter(&"tex_prewarm_atom_overruns") - over0 == 0 and _gl._tex_prewarm_skip == 0)
	var bake_keys: Array[String] = _key_list(_sync_calls.keys())
	var bdiff: Array[String] = _diff_keys(bake_keys)
	_check("d 可后台焙的 %d 个键全部落账，像素与关态同步焙逐字节相同（缺或不同 %d）" % [
		bake_keys.size(), bdiff.size()], bdiff.is_empty(), str(bdiff).left(200))
	var idiff: Array[String] = []
	for k_v: Variant in _ref_img.keys():
		var key := String(k_v)
		if not img_cache.has(key) or (img_cache[key] as Image).get_data() != (_ref_img[key] as PackedByteArray):
			idiff.append(key)
	_check("d 敌基图 _img_cache %d 键像素逐字节相同（不同 %d）" % [_ref_img.size(), idiff.size()],
		idiff.is_empty(), str(idiff).left(200))
	var hit_fail: Array[String] = []
	for key in bake_keys:
		var tex: ImageTexture = (_sync_calls[key] as Callable).call() as ImageTexture
		if tex == null or tex != cache.get(key):
			hit_fail.append(key)
	_check("d 落账后惰性入口（敌贴图/珠/星/皇冠/武器图标/技能图标/元素环）直接命中同一对象（不符 %d）" % [
		hit_fail.size()], hit_fail.is_empty(), str(hit_fail).left(200))
	for wid: String in STORE_OWNERS:
		var owner: GDScript = load(String(DELEGATES[wid]))
		var wkey := "weapon_icon_%s" % wid
		var ic: Dictionary = owner.get("_icon_cache") as Dictionary
		var ok: bool = (cache.has(wkey) and ic.has("base") and ic["base"] == cache[wkey]
				and delegate_tex.get("%s|false" % wid) == cache.get(wkey)
				and owner.call("weapon_icon_tex", false) == cache.get(wkey))
		_check("d %s 委托脚本 _icon_cache / _delegate_tex / weapon_icon_tex 与 _cache 是同一个纹理对象" % wid, ok)
	var w11: GDScript = load(String(DELEGATES["W11_spirit_sword"]))
	_check("d W11 没有本地缓存：落账进 TextureFactory._cache 的包装键", w11.get("_icon_cache") == null
		and cache.has("weapon_icon_W11_spirit_sword"))
	# 仍同步焙的项（字形 cell / 底影 / 图鉴类型图标 / 结晶）：开态照旧同步出队。
	# 它们两种状态走同一段同步代码，自身的原子超支不计入上面的断言。
	var sync_over0: int = DebugStats.get_counter(&"tex_prewarm_atom_overruns")
	_gl._tex_prewarm_queue = sync_jobs
	var guard := 0
	while not _gl._tex_prewarm_queue.is_empty() and guard < 4000:
		_gl._tex_prewarm_skip = 0
		_gl._process_tex_prewarm(DRAIN_BUDGET_US)
		guard += 1
	print("  仍同步焙的 %d 项：%d 次泵排空，这些项自身的原子超支 %d 次" % [
		n_sync, guard, DebugStats.get_counter(&"tex_prewarm_atom_overruns") - sync_over0])
	_check("d 仍同步焙的 %d 项开态照旧同步出队（队列空、在焙数 0）" % n_sync,
		_gl._tex_prewarm_queue.is_empty() and TextureFactory.bake_inflight() == 0)
	var other: Array[String] = []
	for k_v: Variant in _ref.keys():
		if not _sync_calls.has(k_v):
			other.append(String(k_v))
	var odiff: Array[String] = _diff_keys(other)
	_check("d 仍同步焙的 %d 个键像素与关态同步焙逐字节相同（缺或不同 %d）" % [other.size(), odiff.size()],
		odiff.is_empty(), str(odiff).left(200))
	var shared := 0
	var seen := {}
	for k_v: Variant in _ref.keys():
		var tex: ImageTexture = cache[k_v]
		if seen.has(tex):
			shared += 1
		seen[tex] = true
	_check("d 每个键各是一个纹理对象（两键共用同一对象的次数 %d）" % shared, shared == 0)
	var w9: GDScript = load(String(DELEGATES["W9_arc_slash"]))
	var w9plan: Dictionary = TextureFactory._plan_weapon_icon(&"W9_arc_slash")
	_check("d W9 委托脚本有落账口 → 贴图计划非空、owner 是该脚本（走后台焙）",
		not w9plan.is_empty() and w9plan.get(&"owner") == w9)


# ── e) 开态 PLAYING 泵：前瞻窗与占位项 ──
func _test_open_playing_window() -> void:
	print("── e) 开态 PLAYING 泵：前瞻窗与占位项 ──")
	var cache: Dictionary = TextureFactory._cache
	var img_cache: Dictionary = TextureFactory._img_cache
	var window: int = _gl.TEX_PREWARM_BAKE_WINDOW
	var sub: Array = []
	var sub_keys: Array[String] = []
	var n_enemy := 0
	for it_v: Variant in _jobs:
		var it: Dictionary = (it_v as Dictionary).duplicate(true)
		var op := int(it.get(&"op", -1))
		var take := op == 7 or (op == 0 and n_enemy < 12 and not String(it.get(&"kind", &"")).begins_with("boss"))
		if not take:
			continue
		var plan: Dictionary = _gl._tex_prewarm_plan(it)
		if plan.is_empty():
			continue
		if op == 0:
			n_enemy += 1
		sub.append(it)
		sub_keys.append(String(plan[&"key"]))
		if sub.size() >= 16:
			break
	var total: int = sub.size()
	for key in sub_keys:
		cache.erase(key)
		img_cache.erase(key)
	for path_v: Variant in DELEGATES.values():
		var ic: Variant = (load(String(path_v)) as GDScript).get("_icon_cache")
		if ic is Dictionary:
			(ic as Dictionary).erase("base")
	(TextureFactory._delegate_tex as Dictionary).clear()
	_gl._tex_prewarm_queue = sub
	_gl._tex_prewarm_skip = 0
	var over0: int = DebugStats.get_counter(&"tex_prewarm_atom_overruns")
	_gl._process_tex_prewarm(PLAY_BUDGET_US, true)
	_check("e 取 %d 项可后台焙的队列项；第一帧只提交前瞻窗 %d 项（在焙 %d，队列 %d → %d）" % [
		total, window, TextureFactory.bake_inflight(), total, _gl._tex_prewarm_queue.size()],
		total > window and TextureFactory.bake_inflight() == window
			and _gl._tex_prewarm_queue.size() == total - window)
	_gl._process_tex_prewarm(PLAY_BUDGET_US, true)
	var q2: int = _gl._tex_prewarm_queue.size()
	var landed2: int = _landed_count(sub_keys)
	_check("e 在焙数到前瞻窗时项不出队（第二次泵后队列 %d；已落账 %d + 在焙 %d + 队列 = 项数）" % [
		q2, landed2, TextureFactory.bake_inflight()],
		q2 <= total - window and TextureFactory.bake_inflight() == window
			and q2 + landed2 + TextureFactory.bake_inflight() == total)
	var frames := 0
	var saw_placeholder := false
	var max_inflight := 0
	var account_ok := true
	var busy := true
	var t0 := Time.get_ticks_msec()
	while busy and Time.get_ticks_msec() - t0 < DRAIN_TIMEOUT_MS:
		_gl._process_tex_prewarm(PLAY_BUDGET_US, true)
		frames += 1
		max_inflight = maxi(max_inflight, TextureFactory.bake_inflight())
		var q: Array = _gl._tex_prewarm_queue
		var placeholder := q.size() == 1 and int((q[0] as Dictionary).get(&"op", -1)) == _gl.TEX_PREWARM_OP_POLL
		if placeholder:
			saw_placeholder = true
		if q.size() - (1 if placeholder else 0) + _landed_count(sub_keys) + TextureFactory.bake_inflight() != total:
			account_ok = false
		busy = not q.is_empty() or TextureFactory.bake_inflight() > 0
		if busy:
			await _tree.process_frame
	_check("e 排空期间「队列 + 已落账 + 在焙」恒等于项数 %d，在焙数不超过前瞻窗（峰值 %d）" % [total, max_inflight],
		account_ok and max_inflight <= window)
	_check("e 队列已空而后台还有在焙项时，队首留占位项（op=%d，%d 帧泵）" % [
		_gl.TEX_PREWARM_OP_POLL, frames], saw_placeholder)
	_check("e 排空后占位项出队（队列空）、在焙数 0", _gl._tex_prewarm_queue.is_empty()
		and TextureFactory.bake_inflight() == 0)
	var diff: Array[String] = _diff_keys(sub_keys)
	_check("e %d 项落账后像素与关态同步焙逐字节相同（不同 %d）" % [total, diff.size()], diff.is_empty(),
		str(diff).left(200))
	_check("e tex_prewarm_atom_overruns 增量 0（实 %d）且 _tex_prewarm_skip == 0（实 %d）" % [
		DebugStats.get_counter(&"tex_prewarm_atom_overruns") - over0, _gl._tex_prewarm_skip],
		DebugStats.get_counter(&"tex_prewarm_atom_overruns") - over0 == 0 and _gl._tex_prewarm_skip == 0)
	_gl._tex_prewarm_queue = [{&"op": 7, &"tex": &"type", &"pool": 0}, {&"op": 4}]
	_gl._process_tex_prewarm(PLAY_BUDGET_US, true)
	_check("e 仍同步焙的 op（图鉴类型图标 / 底影）开态照旧同步出队（队列空、在焙数 0）",
		_gl._tex_prewarm_queue.is_empty() and TextureFactory.bake_inflight() == 0)


func _landed_count(p_keys: Array[String]) -> int:
	var n := 0
	var cache: Dictionary = TextureFactory._cache
	for key in p_keys:
		if cache.has(key):
			n += 1
	return n


func _diff_keys(p_keys: Array[String]) -> Array[String]:
	var out: Array[String] = []
	var cache: Dictionary = TextureFactory._cache
	for key in p_keys:
		if not _ref.has(key):
			continue
		if not cache.has(key) or (cache[key] as ImageTexture).get_image().get_data() != (_ref[key] as PackedByteArray):
			out.append(key)
	return out


# ── h) 队列里同键重复的项 ──
func _test_duplicate_jobs() -> void:
	print("── h) 队列里同键重复的项 ──")
	var cache: Dictionary = TextureFactory._cache
	var img_cache: Dictionary = TextureFactory._img_cache
	var kind := &"boss3"
	var key := String((TextureFactory._plan_enemy_tex(kind, true))[&"key"])
	var job := {&"op": 0, &"kind": kind, &"angry": true}
	cache.erase(key)
	img_cache.erase(key)
	_gl._tex_prewarm_queue = [job, job.duplicate(), job.duplicate()]
	_gl._tex_prewarm_skip = 0
	var t0 := Time.get_ticks_usec()
	_gl._process_tex_prewarm(DRAIN_BUDGET_US)
	var us := int(Time.get_ticks_usec() - t0)
	var q: Array = _gl._tex_prewarm_queue
	var only_placeholder := q.size() == 1 and int((q[0] as Dictionary).get(&"op", -1)) == _gl.TEX_PREWARM_OP_POLL
	var name := "h 同键三项：只提交 1 项后台、其余出队（队首只剩占位项、在焙数 1），主线程没有同步焙（%d µs，键不在 _cache）" % us
	_check(name, only_placeholder and TextureFactory.bake_inflight() == 1 and not cache.has(key))
	TextureFactory.bake_flush_sync()
	var landed: ImageTexture = cache.get(key)
	var same: bool = landed != null and landed.get_image().get_data() == (_ref[key] as PackedByteArray)
	_gl._tex_prewarm_queue = [job]
	_gl._process_tex_prewarm(DRAIN_BUDGET_US)
	_check("h 落账后像素同参考；键已落账后再入队：直接出队（队列空、在焙数 0、还是落账的那个对象）",
		same and _gl._tex_prewarm_queue.is_empty() and TextureFactory.bake_inflight() == 0
			and landed != null and cache.get(key) == landed)


# ── i) 质变图标（weapon_t2）经泵后台焙 ──
func _test_t2_icons() -> void:
	print("── i) 质变图标经泵后台焙 ──")
	var cache: Dictionary = TextureFactory._cache
	var delegate_tex: Dictionary = TextureFactory._delegate_tex
	var jobs: Array = []
	var job_ids: Array = []
	for wid_v: Variant in _gl.registry.weapons:
		var job := {&"op": 7, &"tex": &"weapon_t2", &"id": wid_v}
		if not _gl._tex_prewarm_plan(job).is_empty():
			jobs.append(job)
			job_ids.append(String(wid_v))
	var reg_delegates: Array = DELEGATES.keys()
	reg_delegates.sort()
	job_ids.sort()
	_check("i 有委托脚本的 5 把武器出得了质变图标计划并入队（实 %s）" % str(job_ids),
		job_ids == reg_delegates)
	var ids: Dictionary = {}
	for job_v: Variant in jobs:
		var job: Dictionary = job_v
		ids["weapon_icon_%s_t2" % String(job[&"id"])] = String(job[&"id"])
	# 关态同步焙取参考像素
	TextureFactory.bake_thread_override = 0
	for key: String in ids:
		cache.erase(key)
		delegate_tex.erase("%s|true" % ids[key])
	for wid: String in STORE_OWNERS:
		var ic: Dictionary = (load(String(DELEGATES[wid])) as GDScript).get("_icon_cache") as Dictionary
		ic.erase("t2")
	var ref_data: Dictionary = {}
	for job_v: Variant in jobs:
		var job: Dictionary = job_v
		var key := "weapon_icon_%s_t2" % String(job[&"id"])
		var tex := TextureFactory.weapon_icon_t2(job[&"id"])
		ref_data[key] = tex.get_image().get_data() if tex != null else PackedByteArray()
	var empty: bool = false
	for key: String in ids:
		empty = empty or (ref_data[key] as PackedByteArray).is_empty()
	_check("i 关态同步焙出 %d 枚质变图标（非空）" % ref_data.size(), not ids.is_empty() and not empty)
	# 清缓存后经 MENU 口径的泵后台焙同一批项
	for key: String in ids:
		cache.erase(key)
		delegate_tex.erase("%s|true" % ids[key])
	for wid: String in STORE_OWNERS:
		var ic2: Dictionary = (load(String(DELEGATES[wid])) as GDScript).get("_icon_cache") as Dictionary
		ic2.erase("t2")
	TextureFactory.bake_thread_override = 1
	_gl._tex_prewarm_queue = jobs.duplicate(true)
	_gl._tex_prewarm_skip = 0
	var over0: int = DebugStats.get_counter(&"tex_prewarm_atom_overruns")
	var t0 := Time.get_ticks_msec()
	var pumps := 0
	while (not _gl._tex_prewarm_queue.is_empty() or TextureFactory.bake_inflight() > 0) \
			and Time.get_ticks_msec() - t0 < DRAIN_TIMEOUT_MS:
		_gl._process_tex_prewarm(DRAIN_BUDGET_US)
		pumps += 1
		if not _gl._tex_prewarm_queue.is_empty() or TextureFactory.bake_inflight() > 0:
			await _tree.process_frame
	var miss: Array[String] = []
	var diff: Array[String] = []
	for key: String in ids:
		if not cache.has(key):
			miss.append(key)
		elif (cache[key] as ImageTexture).get_image().get_data() != (ref_data[key] as PackedByteArray):
			diff.append(key)
	_check("i 质变图标经泵后台焙全部落账、像素与同步焙逐字节相同（%d 次泵；缺 %d、不同 %d）" % [
		pumps, miss.size(), diff.size()], miss.is_empty() and diff.is_empty(), str(miss + diff).left(200))
	_check("i 泵主线程没有同步焙（原子超支增量 %d、_tex_prewarm_skip %d、队列空、在焙数 0）" % [
		DebugStats.get_counter(&"tex_prewarm_atom_overruns") - over0, _gl._tex_prewarm_skip],
		DebugStats.get_counter(&"tex_prewarm_atom_overruns") - over0 == 0 and _gl._tex_prewarm_skip == 0
			and _gl._tex_prewarm_queue.is_empty() and TextureFactory.bake_inflight() == 0)
	for wid: String in STORE_OWNERS:
		var owner: GDScript = load(String(DELEGATES[wid]))
		var key := "weapon_icon_%s_t2" % wid
		var ic3: Dictionary = owner.get("_icon_cache") as Dictionary
		var ok: bool = cache.has(key) and ic3.get("t2") == cache.get(key) \
			and delegate_tex.get("%s|true" % wid) == cache.get(key) \
			and owner.call("weapon_icon_tex", true) == cache.get(key) \
			and TextureFactory.weapon_icon_t2(StringName(wid)) == cache.get(key)
		_check("i %s 质变图标：委托脚本 _icon_cache[t2] / _delegate_tex / weapon_icon_tex / weapon_icon_t2 与 _cache 是同一个纹理对象" % wid,
			ok)
	var w11key := "weapon_icon_W11_spirit_sword_t2"
	_check("i W11 质变图标落账进 _cache 包装键，_delegate_tex 直调口命中同一对象",
		cache.has(w11key) and delegate_tex.get("W11_spirit_sword|true") == cache.get(w11key)
			and TextureFactory._delegate_weapon_icon(&"W11_spirit_sword", true) == cache.get(w11key))


# ── f) 在焙同键时惰性调用 ──
func _test_lazy_during_bake() -> void:
	print("── f) 在焙同键时惰性调用 ──")
	var cache: Dictionary = TextureFactory._cache
	var img_cache: Dictionary = TextureFactory._img_cache
	var kind := &"boss3"
	var key := String((TextureFactory._plan_enemy_tex(kind, true))[&"key"])
	# 提交走 MENU 口径的泵：PLAYING 口径对没有 wave 键的 boss 项是跳过不出队
	_gl._tex_prewarm_queue = [{&"op": 0, &"kind": kind, &"angry": true}]
	_gl._tex_prewarm_skip = 0
	cache.erase(key)
	img_cache.erase(key)
	_gl._process_tex_prewarm(DRAIN_BUDGET_US)
	_check("f boss3 怒相经泵提交后台（在焙数 1、尚未入缓存）", TextureFactory.bake_inflight() == 1
		and not cache.has(key))
	var lazy: ImageTexture = TextureFactory.enemy_tex(kind, true)
	var lazy_img: Image = img_cache.get(key)
	_check("f 在焙同键时惰性调用在主线程同步焙出，像素同参考", lazy != null and _ref.has(key)
		and lazy.get_image().get_data() == (_ref[key] as PackedByteArray))
	TextureFactory.bake_flush_sync()
	_check("f 后台同键结果落账时缓存已有 → 丢弃（_cache / _img_cache 仍是惰性那次的两个对象，在焙数 0）",
		TextureFactory.bake_inflight() == 0 and cache.get(key) == lazy and img_cache.get(key) == lazy_img
			and lazy_img != null)
	cache.erase(key)
	img_cache.erase(key)
	_gl._tex_prewarm_queue = [{&"op": 0, &"kind": kind, &"angry": true}]
	_gl._process_tex_prewarm(DRAIN_BUDGET_US)
	_check("f boss3 怒相再次提交后台（在焙数 1）", TextureFactory.bake_inflight() == 1)
	var worker: Object = (load(TF_PATH) as GDScript).get("_bake_worker")
	var waited := 0
	while (worker.get("done") as Array).is_empty() and waited < 400000:
		await _tree.process_frame
		waited += 1
	_check("f 等到工作线程焙完而主线程还没落账（%d 帧）" % waited, not (worker.get("done") as Array).is_empty())
	var t0 := Time.get_ticks_usec()
	var lazy2: ImageTexture = TextureFactory.enemy_tex(kind, true)
	var us := int(Time.get_ticks_usec() - t0)
	_check("f 已焙完未落账的键被惰性调用时当场落账返回（主线程 %d µs ≤ %d；像素同参考；在焙数 0；与惰性那次不是同一对象）" % [
		us, POLL_US_MAX],
		us <= POLL_US_MAX and lazy2 != null and lazy2 != lazy and cache.get(key) == lazy2
			and lazy2.get_image().get_data() == (_ref[key] as PackedByteArray)
			and TextureFactory.bake_inflight() == 0)


# ── g) 收线程 ──
func _test_exit_tree_shutdown() -> void:
	print("── g) 收线程 ──")
	var cache: Dictionary = TextureFactory._cache
	var kind := &"boss3"
	var key := String((TextureFactory._plan_enemy_tex(kind, true))[&"key"])
	cache.erase(key)
	_gl._tex_prewarm_queue = [{&"op": 0, &"kind": kind, &"angry": true}]
	_gl._tex_prewarm_skip = 0
	_gl._process_tex_prewarm(DRAIN_BUDGET_US)
	var th: Thread = _thread()
	_check("g boss3 怒相已提交后台（线程存活）", TextureFactory.bake_inflight() == 1
		and th != null and th.is_alive())
	_tree.get_root().remove_child(_gl)      # → GameLoop._notification(NOTIFICATION_EXIT_TREE)
	await _tree.process_frame
	_check("g GameLoop 退出树 → bake_shutdown()：线程收掉、待焙项作废（在焙数 0、boss3 未入缓存）",
		_thread() == null and TextureFactory.bake_inflight() == 0
			and th != null and not th.is_started() and not cache.has(key))
	_check("g 关后 bake_submit 能重新起线程", bool(TextureFactory.bake_submit(
		TextureFactory._plan_enemy_tex(kind, true))))
	TextureFactory.texbake_trace = true       # 落账行打印到本套件日志（fn=bake_poll），供判读
	TextureFactory.bake_flush_sync()
	TextureFactory.texbake_trace = _trace0
	_check("g 重起后落账 boss3 怒相，像素同参考", TextureFactory.bake_inflight() == 0 and cache.has(key)
		and (cache[key] as ImageTexture).get_image().get_data() == (_ref[key] as PackedByteArray))
	TextureFactory.bake_shutdown()
	_check("g bake_shutdown() 后线程不存活", _thread() == null)


func _teardown() -> void:
	TextureFactory.bake_shutdown()
	TextureFactory.texbake_trace = _trace0
	TextureFactory.bake_thread_override = -1
	_tree.paused = false
	RunSave.clear()
	if _gl != null:
		if _gl.is_inside_tree():
			_gl.state = GameConst.GameStatus.MENU
			_gl.queue_free()
			await _tree.process_frame
			await _tree.process_frame
		else:
			_gl.free()                       # g 段已把它移出树
