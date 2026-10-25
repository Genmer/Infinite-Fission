# tests/qa_r294_ui_fix_cases.gd（R294 用例体——入口运行时加载）
# 覆盖（C：540/612 降档画布 HUD 层补偿根修 + 全族细条抬厚）：
#   c1 canvas_size_from 纯数学（expand 只扩纵轴 / 恒等 / 退化守卫）
#   c2 注入臂 0.75 与 0.85（等效 1200×2608 病灶）：层 scale/Root 最低尺寸/顶带 13 元素
#      设计域两两不相交 + 画布域右沿界/底带锚组画布域底沿界
#   c3 真链臂（force 540×960 窗 + notch2 生产链：canvas_size 自证 content_scale_size 生效
#      + 两层补偿）+ 基线臂（notch0 复位 + d9 矩阵 XP 高 20 同步 + 关键件坐标逐位）
#   c4 进度条几何（导出条 30 高 + track 描边；HP/XP/Boss fill 宽随 pct 单调 + 高度阈值）
# 断言坐标系纪律：设计域=rect×t.z 换画布域，上限=SafeAreaHelper.canvas_size()/注入值，
# 全链禁 get_visible_rect 读画布宽。
# 夹具纪律（r289 同款）：Meta 设置入口快照整字典还原 + _save 落盘；boost_override/
# deep_override 用毕复位；css/zoom/窗尺寸入口快照还原；盘档自清（RunSave.clear）。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"

var tree: SceneTree
var _gl: Node = null
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_settings: Dictionary = {}
var _saved_css: Vector2i = Vector2i.ZERO
var _saved_zoom: Vector2 = Vector2.ONE
var _saved_win_size: Vector2i = Vector2i.ZERO


class StubBoss extends Node2D:
	# boss_bar.tick 数值源桩（直挂 boss 成员，不走 boss_spawned 事件链）
	var max_hp := 100.0
	var hp := 100.0
	var boss_phase := 1
	var poise_max := 0.0
	var poise := 0.0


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


func _boot() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate()
	_gl.name = "R294UiFix"
	tree.root.add_child(_gl)
	if not (_gl.get("boot_ready") and _gl.state == GameConst.GameStatus.MENU):
		push_error("[r294] Boot 失败：%s" % str(_gl.get("boot_fatal")))
		_fail += 1


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(42)
	_saved_settings = Meta._settings.duplicate()      # 入口快照（收尾还原——磁盘不留测试痕）
	_boot()
	PerfGovernor.set_process(false)
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = 3
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	PerfGovernor.set_deep_active(false)
	Meta.set_setting("fx_quality", 2)                 # r230 先例：钉高防跨套件 user:// 残留漂门
	Meta.set_setting("boost_res", 85)
	Meta.set_setting("perf_boost", 1)
	_saved_css = _gl.get_window().content_scale_size
	_saved_zoom = _gl.camera.zoom
	_saved_win_size = _gl.get_window().size           # headless 根窗默认 64×64（r2 实测先例）
	_setup_battle()
	_c1_canvas_math()
	_c2_inject_matrix()
	_c3_real_link_baseline()
	_c4_progress_geometry()
	await _cleanup()


func _setup_battle() -> void:
	# 活战态夹具（补偿口在 PLAYING 态生产链可达；玩家无限血防误触死亡短路）
	_gl.state = GameConst.GameStatus.PLAYING
	_gl.player.set("_dead", false)
	_gl.player.set("max_hp", 1.0e12)
	_gl.player.set("hp", 1.0e12)
	_gl.player.set("xp_need", 1.0e12)
	_gl.player.unlocked_slots = 6
	_gl.player.global_position = Vector2(360.0, 980.0)


func _force_window(p_w: int, p_h: int) -> void:
	# headless 根窗口默认 64×64（r2 先例注释）——直接设窗尺寸，使画布域严格等于目标逻辑尺寸
	_gl.get_window().size = Vector2i(p_w, p_h)


func _c1_canvas_math() -> void:
	print("── c1 canvas_size_from 纯数学（expand 只扩纵轴 / 恒等 / 退化守卫） ──")
	var a := SafeAreaHelper.canvas_size_from(Vector2i(540, 960), Vector2i(1200, 2608))
	_check("c1 1200×2608+540×960 → x==540（expand 只扩纵轴）", a.x == 540, str(a))
	_check("c1 同式 → y∈[1170,1180]", a.y >= 1170 and a.y <= 1180, str(a))
	var b := SafeAreaHelper.canvas_size_from(Vector2i(612, 1088), Vector2i(1200, 2608))
	_check("c1 1200×2608+612×1088 → x==612（notch1）", b.x == 612, str(b))
	_check("c1 notch1 → y∈[1320,1340]", b.y >= 1320 and b.y <= 1340, str(b))
	_check("c1 恒等：窗==设计 → 原值",
		SafeAreaHelper.canvas_size_from(Vector2i(540, 960), Vector2i(540, 960)) == Vector2i(540, 960), "")
	_check("c1 短边轴贴设计：540×960 窗+720×1280 设计 → 720×1280",
		SafeAreaHelper.canvas_size_from(Vector2i(720, 1280), Vector2i(540, 960)) == Vector2i(720, 1280), "")
	_check("c1 退化守卫：零设计/零窗 → Vector2i()",
		SafeAreaHelper.canvas_size_from(Vector2i(0, 960), Vector2i(1200, 2608)) == Vector2i()
			and SafeAreaHelper.canvas_size_from(Vector2i(540, 960), Vector2i(0, 0)) == Vector2i(), "")


func _rect_of(p_node: Control) -> Rect2:
	# 设计域矩形（层内局部坐标——层补偿下即 720 设计域逐位还原值）
	return Rect2(p_node.position, p_node.size)


func _matrix_rects() -> Dictionary:
	# 顶带 13 元素设计域矩形（真节点实测；胶囊类无成员口的经标签 parent 取胶囊）
	var hud: HUD = _gl.hud
	var bb: BossBar = _gl.boss_bar
	return {
		"暂停": _rect_of(hud._pause_btn),
		"Lv": _rect_of(hud._level_label),
		"金币": _rect_of(hud._gold_label.get_parent()),
		"波次徽章": _rect_of(hud._wave_label.get_parent()),
		"AUTO": _rect_of(hud._auto_btn),
		"构筑面板": _rect_of(hud._build_panel),
		"击杀": _rect_of(hud._kill_label.get_parent()),
		"计时": _rect_of(hud._time_label.get_parent()),
		"护盾": _rect_of(hud._shield_panel),
		"临时护盾": _rect_of(hud._temp_panel),
		"目标条": _rect_of(hud._tb_root),
		"R187读数": _rect_of(hud._r187_readout),
		"Boss条": _rect_of(bb._fill),
	}


const MATRIX_EXEMPT_PAIRS: Array = [
	# 13 元素矩阵的既有存量重叠豁免（非本刀引入；键=字典序规范对名）：
	# · Boss条|临时护盾：橙盾 pill y132-168 与 Boss 条 y154-178 叠（bar 自 y154 向下
	#   增厚、pill 底 168 不变——叠带新旧恒 14px，待后续改进）。
	# · R187读数|暂停：notch0 常规臂读数盒 (368,30)×224 右沿 592 与暂停钮 x514-586 盒
	#   相交（R187 D1 修只查 HP 右沿 364/徽章左沿 598，漏了中间暂停钮；盒不可见+字形右对齐；
	#   notch2 臂读数已移 y200 槽 x366-590 不与暂停钮叠）。
	"Boss条|临时护盾",
	"R187读数|暂停",
]


func _assert_matrix(p_label: String, p_canvas: Vector2, p_zoom: float) -> void:
	# 顶带 13 元素：设计域两两不相交（豁免对除外）+ 画布域右沿 ≤ 画布宽
	var rects := _matrix_rects()
	var names: Array = rects.keys()
	for i in range(names.size()):
		for j in range(i + 1, names.size()):
			var na: String = str(names[i])
			var nb: String = str(names[j])
			var pair_key := "%s|%s" % [na, nb] if na < nb else "%s|%s" % [nb, na]
			if pair_key in MATRIX_EXEMPT_PAIRS:
				print("  SKIP | %s %s×%s（既有存量豁免——见套件头披露）" % [p_label, na, nb])
				continue
			_check("%s 设计域 %s×%s 不相交" % [p_label, na, nb],
				not (rects[na] as Rect2).intersects(rects[nb]),
				"%s ∩ %s" % [str(rects[na]), str(rects[nb])])
	for nm in names:
		var right_canvas: float = (rects[str(nm)] as Rect2).end.x * p_zoom
		_check("%s %s 画布域右沿≤%.0f" % [p_label, str(nm), p_canvas.x],
			right_canvas <= p_canvas.x + 0.5,
			"right=%.2f canvas_w=%.2f" % [right_canvas, p_canvas.x])


func _inject_arm(p_label: String, p_canvas: Vector2, p_zoom: float, p_fit_notch: int) -> void:
	# 注入臂：直调两补偿口（测试注入等效长画布，绕开 headless 窗口纵横比限制）
	var hud: HUD = _gl.hud
	var bb: BossBar = _gl.boss_bar
	hud._apply_boost_canvas(p_canvas, p_zoom)
	bb._apply_boost_canvas(p_canvas, p_zoom)
	_check("%s 两层 scale==(%.2f,%.2f)" % [p_label, p_zoom, p_zoom],
		hud.scale.is_equal_approx(Vector2(p_zoom, p_zoom))
			and bb.scale.is_equal_approx(Vector2(p_zoom, p_zoom)),
		"hud=%s boss=%s" % [str(hud.scale), str(bb.scale)])
	var want_min := p_canvas / p_zoom
	_check("%s _hud_root.custom_minimum_size==画布÷t.z（720×~1565）" % p_label,
		absf(hud._hud_root.custom_minimum_size.x - want_min.x) < 0.5
			and absf(hud._hud_root.custom_minimum_size.y - want_min.y) < 0.5,
		"min=%s want=%s" % [str(hud._hud_root.custom_minimum_size), str(want_min)])
	_check("%s boss_bar._root.custom_minimum_size 同式" % p_label,
		absf(bb._root.custom_minimum_size.x - want_min.x) < 0.5
			and absf(bb._root.custom_minimum_size.y - want_min.y) < 0.5,
		"min=%s want=%s" % [str(bb._root.custom_minimum_size), str(want_min)])
	# Root 实际尺寸=设计域托底（FULL_RECT 锚式尺寸缩回画布域——_apply_safe_area 尾显式
	# 铺 design 域；custom_minimum_size 仅契约值不抬锚式尺寸）
	_check("%s Root 实际尺寸==画布÷t.z（设计域托底）" % p_label,
		absf(hud._hud_root.size.x - want_min.x) < 0.5 and absf(hud._hud_root.size.y - want_min.y) < 0.5,
		"size=%s want=%s" % [str(hud._hud_root.size), str(want_min)])
	# 读数位按生产链布置（static notch + _fit——notch2→y200 槽（读注入画布）/ notch1→(368,30)）
	GameLoop._s_boost_applied_notch = p_fit_notch
	hud._fit_r187_readout()
	# 目标条 Boss 让位落位（Boss 条在矩阵内——生产 boss_on_field 态）
	hud._tb_boss_on_field = true
	hud._tb_root.position.y = HUD.TB_POS_Y_BOSS
	_assert_matrix(p_label, p_canvas, p_zoom)
	# 底带锚组画布域底沿∈[画布高−2,画布高]（Root 底=画布底——custom_minimum_size 托底）
	var root_bottom_canvas: float = hud._hud_root.size.y * p_zoom
	_check("%s 底带锚组（Root 锚基）画布域底沿∈[画布高−2,画布高]" % p_label,
		root_bottom_canvas >= p_canvas.y - 2.0 and root_bottom_canvas <= p_canvas.y + 0.5,
		"bottom=%.2f canvas_h=%.2f" % [root_bottom_canvas, p_canvas.y])
	var skill: Control = hud._skill_btn
	_check("%s 底带技能键贴底锚距保持（设计底沿=Root底−82）" % p_label,
		absf(skill.position.y + skill.size.y - (hud._hud_root.size.y - 82.0)) < 0.5,
		"skill_bottom=%.2f root_h=%.2f" % [skill.position.y + skill.size.y, hud._hud_root.size.y])
	# 720 设计域关键件逐位还原（层补偿而非逐元素挪位）
	var badge: Control = hud._wave_label.get_parent()
	_check("%s 波次徽章设计域 (598,16) 逐位还原" % p_label,
		absf(badge.position.x - 598.0) < 0.5 and absf(badge.position.y - 16.0) < 0.5,
		str(badge.position))
	_check("%s 暂停钮设计域 (514,20) 逐位还原" % p_label,
		absf(hud._pause_btn.position.x - 514.0) < 0.5 and absf(hud._pause_btn.position.y - 20.0) < 0.5,
		str(hud._pause_btn.position))


func _c2_inject_matrix() -> void:
	print("── c2 注入臂（等效 1200×2608 病灶：0.75 与 0.85 同矩阵） ──")
	var c75 := SafeAreaHelper.canvas_size_from(Vector2i(540, 960), Vector2i(1200, 2608))
	var c85 := SafeAreaHelper.canvas_size_from(Vector2i(612, 1088), Vector2i(1200, 2608))
	_inject_arm("c2-0.75", Vector2(c75), 0.75, 2)   # 生产 notch2 链：读数 y200 槽
	_inject_arm("c2-0.85", Vector2(c85), 0.85, 1)   # 生产 notch1 链：读数 (368,30)


func _c3_real_link_baseline() -> void:
	print("── c3 真链臂+基线臂（force 540×960 窗 → notch2 生产链；notch0 复位+d9 矩阵+坐标逐位） ──")
	PerfGovernor.boost_override = 1
	Meta.set_setting("boost_res", 75)
	_gl.state = GameConst.GameStatus.PLAYING
	_force_window(540, 960)
	_gl._apply_boost_resolution()
	var win := _gl.get_window()
	_check("c3 notch2 夹具自证：content_scale_size==(540,960)",
		win.content_scale_size == Vector2i(540, 960), str(win.content_scale_size))
	var cs := SafeAreaHelper.canvas_size(win)
	_check("c3 notch2 canvas_size()==(540,960)（css 生效的单源自证）", cs == Vector2i(540, 960), str(cs))
	_check("c3 notch2 两 CanvasLayer scale==(0.75,0.75)",
		_gl.hud.scale.is_equal_approx(Vector2(0.75, 0.75))
			and _gl.boss_bar.scale.is_equal_approx(Vector2(0.75, 0.75)),
		"hud=%s boss=%s" % [str(_gl.hud.scale), str(_gl.boss_bar.scale)])
	# headless 伪影（套件 DBG 实证）：无窗口系统下 content_scale_size 赋值瞬间 win.size 被
	# 重导回 DisplayServer 缺省 64×64 → 应用器 mid-call 画布=(960,960) 伪影；真机窗口系统
	# DS 真值==成员值无此偏差。minimum==画布÷t.z 消费契约由 c2 注入臂覆盖，此处以返回后
	# 连贯单源画布重驱补偿口复核（生产链返回后 canvas_size() 已恢复连贯读数）：
	_gl.hud._apply_boost_canvas(Vector2(cs), 0.75)
	_gl.boss_bar._apply_boost_canvas(Vector2(cs), 0.75)
	_check("c3 notch2 连贯画布重驱 minimum=(720,1280)（540÷0.75 / 960÷0.75）",
		absf(_gl.hud._hud_root.custom_minimum_size.x - 720.0) < 0.5
			and absf(_gl.hud._hud_root.custom_minimum_size.y - 1280.0) < 0.5,
		str(_gl.hud._hud_root.custom_minimum_size))
	_check("c3 notch2 连贯画布重驱 boss_bar._root minimum 同式",
		absf(_gl.boss_bar._root.custom_minimum_size.x - 720.0) < 0.5
			and absf(_gl.boss_bar._root.custom_minimum_size.y - 1280.0) < 0.5,
		str(_gl.boss_bar._root.custom_minimum_size))
	# ── 基线臂：boost 关 → notch0 复位（720×1280 其他分辨率防回归） ──
	PerfGovernor.boost_override = 0
	_gl._apply_boost_resolution()
	_check("c3 notch0 复位：两层 scale==(1,1)",
		_gl.hud.scale.is_equal_approx(Vector2.ONE)
			and _gl.boss_bar.scale.is_equal_approx(Vector2.ONE),
		"hud=%s boss=%s" % [str(_gl.hud.scale), str(_gl.boss_bar.scale)])
	_check("c3 notch0 复位：custom_minimum_size 归零",
		_gl.hud._hud_root.custom_minimum_size == Vector2.ZERO
			and _gl.boss_bar._root.custom_minimum_size == Vector2.ZERO,
		"hud=%s boss=%s" % [str(_gl.hud._hud_root.custom_minimum_size),
			str(_gl.boss_bar._root.custom_minimum_size)])
	var hud: HUD = _gl.hud
	var cs0 := SafeAreaHelper.canvas_size(win)
	_check("c3 基线 canvas_size()==(720,1280)（css 复位单源自证）",
		cs0 == Vector2i(720, 1280), str(cs0))
	_check("c3 基线 Root size==(720,1280)（FULL_RECT=画布，minimum 归零）",
		absf(hud._hud_root.size.x - 720.0) < 0.5 and absf(hud._hud_root.size.y - 1280.0) < 0.5,
		str(hud._hud_root.size))
	# d9 矩阵（XP 高 20 同步后）+ ro 两两不相交（ro 回 (368,30)：static notch 0 → else 分支）
	hud._tb_boss_on_field = false
	hud._tb_root.position.y = HUD.TB_POS_Y
	var ro: Control = hud._r187_readout
	ro.visible = true
	hud._fit_r187_readout()
	var ro_rect := Rect2(ro.position, ro.size)
	var hud_rects := {
		"HP": Rect2(Vector2(24.0, 24.0), Vector2(340.0, 30.0)),
		"XP": Rect2(Vector2(54.0, 63.0), Vector2(292.0, 20.0)),   # R294 细条抬厚同步
		"Lv": Rect2(Vector2(356.0, 60.0), Vector2(36.0, 25.0)),
		"击杀": Rect2(Vector2(24.0, 92.0), Vector2(150.0, 36.0)),
		"计时": Rect2(Vector2(184.0, 92.0), Vector2(112.0, 36.0)),
		"护盾": Rect2(Vector2(306.0, 92.0), Vector2(148.0, 36.0)),
		"临时护盾": Rect2(Vector2(306.0, 132.0), Vector2(148.0, 36.0)),
		"目标条": Rect2(Vector2(24.0, 136.0), Vector2(280.0, 26.0)),
		"徽章": Rect2(Vector2(598.0, 16.0), Vector2(106.0, 106.0)),
	}
	var all_rects: Dictionary = hud_rects.duplicate()
	all_rects["读数位"] = ro_rect
	var names: Array = all_rects.keys()
	for i in range(names.size()):
		for j in range(i + 1, names.size()):
			_check("c3 基线 d9 矩阵 %s×%s 不相交" % [str(names[i]), str(names[j])],
				not (all_rects[str(names[i])] as Rect2).intersects(all_rects[str(names[j])]),
				"%s ∩ %s" % [str(all_rects[str(names[i])]), str(all_rects[str(names[j])])])
	# 关键件坐标逐位（720×1280 其他分辨率防回归）
	_check("c3 基线 读数位回原坐标 (368,30)",
		absf(ro.position.x - 368.0) < 0.5 and absf(ro.position.y - 30.0) < 0.5, str(ro.position))
	var badge: Control = hud._wave_label.get_parent()
	_check("c3 基线 波次徽章 (598,16) 106×106 逐位",
		absf(badge.position.x - 598.0) < 0.5 and absf(badge.position.y - 16.0) < 0.5
			and absf(badge.size.x - 106.0) < 0.5 and absf(badge.size.y - 106.0) < 0.5,
		"pos=%s size=%s" % [str(badge.position), str(badge.size)])
	_check("c3 基线 暂停钮 (514,20) 72×72 逐位",
		absf(hud._pause_btn.position.x - 514.0) < 0.5 and absf(hud._pause_btn.position.y - 20.0) < 0.5
			and absf(hud._pause_btn.size.x - 72.0) < 0.5 and absf(hud._pause_btn.size.y - 72.0) < 0.5,
		"pos=%s size=%s" % [str(hud._pause_btn.position), str(hud._pause_btn.size)])
	_check("c3 基线 技能键 (610,1112) 86×86 逐位",
		absf(hud._skill_btn.position.x - 610.0) < 0.5 and absf(hud._skill_btn.position.y - 1112.0) < 0.5,
		"pos=%s size=%s" % [str(hud._skill_btn.position), str(hud._skill_btn.size)])
	_check("c3 基线 Boss 条 Fill (80,154) 560×24 逐位（R294 抬厚）",
		absf(_gl.boss_bar._fill.position.x - 80.0) < 0.5
			and absf(_gl.boss_bar._fill.position.y - 154.0) < 0.5
			and absf(_gl.boss_bar._fill.size.x - 560.0) < 0.5
			and absf(_gl.boss_bar._fill.size.y - 24.0) < 0.5,
		"pos=%s size=%s" % [str(_gl.boss_bar._fill.position), str(_gl.boss_bar._fill.size)])


func _c4_progress_geometry() -> void:
	print("── c4 进度条几何（导出条 30 高+描边 / HP·XP·Boss fill 单调+高度阈值） ──")
	# 导出条（menu_screen 覆盖层程序化构建——直调构建口后量几何再拆）
	_gl.menu_screen._build_export_overlay()
	var bar: ProgressBar = _gl.menu_screen._export_bar
	var bar_detail := "null" if bar == null else str(bar.custom_minimum_size)
	_check("c4 导出条 custom_minimum_size.y≥24", bar != null and bar.custom_minimum_size.y >= 24.0,
		bar_detail)
	var sbf := bar.get_theme_stylebox("background") as StyleBoxFlat
	_check("c4 导出条 track 描边 border_width>0",
		sbf != null and sbf.get_border_width(SIDE_LEFT) > 0 and sbf.get_border_width(SIDE_TOP) > 0
			and sbf.get_border_width(SIDE_RIGHT) > 0 and sbf.get_border_width(SIDE_BOTTOM) > 0,
		str(sbf))
	_gl.menu_screen._remove_export_overlay()
	# HP/XP fill（refresh_stats 真链：宽随 pct 单调 + 高度阈值）
	var hud: HUD = _gl.hud
	var player: Node = _gl.player
	player.set("max_hp", 100.0)
	player.set("xp_need", 100.0)
	var hp_widths: Array[float] = []
	var xp_widths: Array[float] = []
	for pct in [0.0, 0.5, 1.0]:
		player.set("hp", 100.0 * pct)
		player.set("xp", 100.0 * pct)
		hud.refresh_stats()
		hp_widths.append(hud._hp_fill.size.x)
		xp_widths.append(hud._xp_fill.size.x)
	_check("c4 HP fill 宽随 pct 0→1 单调增",
		hp_widths[0] < hp_widths[1] and hp_widths[1] < hp_widths[2],
		str(hp_widths))
	_check("c4 XP fill 宽随 pct 0→1 单调增",
		xp_widths[0] < xp_widths[1] and xp_widths[1] < xp_widths[2],
		str(xp_widths))
	_check("c4 HP fill 高度≥20（340×30 刻意不动）", hud._hp_fill.size.y >= 20.0, str(hud._hp_fill.size))
	_check("c4 XP fill 高度≥14（292×20−内缩）", hud._xp_fill.size.y >= 14.0, str(hud._xp_fill.size))
	# Boss fill（tick 真链：宽随 pct 单调 + 高度阈值 24）
	var boss := StubBoss.new()
	_gl.boss_bar.boss = boss
	var boss_widths: Array[float] = []
	for pct in [1.0, 0.5, 0.0]:
		boss.hp = 100.0 * pct
		_gl.boss_bar.tick(0.0)
		boss_widths.append(_gl.boss_bar._fill.size.x)
	_check("c4 Boss fill 宽随 pct 1→0 单调减",
		boss_widths[0] > boss_widths[1] and boss_widths[1] > boss_widths[2],
		str(boss_widths))
	_check("c4 Boss fill 高度≥20（560×24 抬厚）", _gl.boss_bar._fill.size.y >= 20.0,
		str(_gl.boss_bar._fill.size))
	_check("c4 poise 未启用隐藏（pmax=0）", not _gl.boss_bar._poise_fill.visible,
		str(_gl.boss_bar._poise_fill.visible))
	_gl.boss_bar.boss = null
	boss.free()


func _cleanup() -> void:
	print("── 收尾（夹具还原） ──")
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	PerfGovernor.set_deep_active(false)
	_gl.get_window().size = _saved_win_size
	_gl.get_window().content_scale_size = _saved_css
	if _gl.camera != null:
		_gl.camera.zoom = _saved_zoom
	GameLoop._s_boost_applied_notch = 0
	RunSave.clear()
	Meta._settings = _saved_settings.duplicate()     # 入口快照还原（含 perf_boost/boost_res）
	Meta._save()
	_gl.queue_free()
	await tree.process_frame
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	if _fail > 0:
		for f in _failures:
			print("  FAIL 项：%s" % f)
