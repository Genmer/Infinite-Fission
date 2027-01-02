# tests/qa_r305_vfx_ui_restore_cases.gd
# 覆盖：
#   1. 默认配置为特效优先（perf_mode==1）、保帧关（perf_boost==0）、清晰分辨率（100）
#   2. 旧档一次性迁移（perf_boost=1, perf_mode=0, fx_quality=0 无迁移位 → 迁回默认；二次手动改写重载不覆盖）
#   3. 手机模拟态：特效优先恢复全特效（_fx_q/_fx_quality/live_fx_quality==2、max_active_for==80、
#      fullload_dim==false、_qa 平滑）；切换帧率优先或开保帧模式后降档生效
#   4. PopupManager._agg_label 锚点与屏内验证（720×1280 / 等效长屏 720×1565 / 85% / 75% 手动保帧）
#   5. HUD 4 类动态 toast 挂在 _hud_root 下且不越界
#   6. 6 个活战期弹窗 CanvasLayer 层补偿（85%/75%）+ CardSelectUI 顶锚不随高度漂移
#   7. SafeAreaHelper 手机全面屏底部手势条最小底边距纯函数
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const ElementalFxLayerScript := preload("res://scripts/gamefeel/elemental_fx_layer.gd")
const ArcSlashScript := preload("res://scripts/combat/weapon/melee/arc_slash.gd")
const OrbitFieldScript := preload("res://scripts/combat/weapon/melee/orbit_field.gd")
const CrystalBladeFactoryScript := preload("res://scripts/combat/weapon/melee/crystal_blade_factory.gd")
const MeleeBakeScript := preload("res://scripts/render/melee_bake.gd")

var tree: SceneTree
var _gl: Node = null
var _pass: int = 0
var _fail: int = 0
var _saved_settings: Dictionary = {}
var _saved_migrated: bool = false
var _saved_mobile: bool = false


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func _boot() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate()
	_gl.name = "R305VfxUi"
	tree.root.add_child(_gl)


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_saved_settings = Meta._settings.duplicate()
	_saved_migrated = Meta.fx_default_migrated
	_saved_mobile = GameConfig.mobile_override if GameConfig.get("mobile_override") != null else false
	_boot()
	await tree.process_frame
	_test_defaults_and_migration()
	await _test_mobile_vfx_and_lossless()
	await _test_agg_label_bounds()
	await _test_hud_toasts_parent()
	await _test_popup_boost_comp_and_card_anchor()
	_test_safe_area_gesture_bar()
	await _cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])


func _test_defaults_and_migration() -> void:
	print("── 1. 默认特效优先与旧档一次性迁移 ──")
	_check("SETTINGS_DEFAULTS perf_mode==1 / perf_boost==0 / boost_res==100",
		int(Meta.SETTINGS_DEFAULTS.get("perf_mode", -1)) == 1
		and int(Meta.SETTINGS_DEFAULTS.get("perf_boost", -1)) == 0
		and int(Meta.SETTINGS_DEFAULTS.get("boost_res", -1)) == 100,
		str(Meta.SETTINGS_DEFAULTS))
	_check("_boost_default_for 手机与桌面均为 0",
		Meta._boost_default_for(true) == 0 and Meta._boost_default_for(false) == 0, "")
	_check("_boost_res_default_for 非无头均为 100",
		Meta._boost_res_default_for(true, false) == 100
		and Meta._boost_res_default_for(false, false) == 100
		and Meta._boost_res_default_for(true, true) == 85, "")

	# 构造旧档（未含 fx_default_migrated）
	var cfg := ConfigFile.new()
	cfg.set_value("settings", "values", {
		"perf_boost": 1, "perf_mode": 0, "fx_quality": 0, "boost_res": 85,
	})
	cfg.set_value("codex", "fx_default_migrated", false)
	cfg.save(Meta.save_path())
	Meta._load()
	_check("旧档首次加载迁回特效优先+保帧关+高特效",
		Meta.fx_default_migrated
		and int(Meta.settings("perf_boost")) == 0
		and int(Meta.settings("perf_mode")) == 1
		and int(Meta.settings("fx_quality")) == 2,
		"pb=%s pm=%s fx=%s mig=%s" % [
			str(Meta.settings("perf_boost")), str(Meta.settings("perf_mode")),
			str(Meta.settings("fx_quality")), str(Meta.fx_default_migrated)])
	# 二次手动开启保帧/切帧率优先后重载不得被覆盖
	Meta.set_setting("perf_boost", 1)
	Meta.set_setting("perf_mode", 0)
	Meta.set_setting("fx_quality", 1)
	Meta._load()
	_check("迁移后用户手动改保帧/帧率优先重载不覆盖",
		int(Meta.settings("perf_boost")) == 1
		and int(Meta.settings("perf_mode")) == 0
		and int(Meta.settings("fx_quality")) == 1,
		"pb=%s pm=%s fx=%s" % [
			str(Meta.settings("perf_boost")), str(Meta.settings("perf_mode")),
			str(Meta.settings("fx_quality"))])


func _test_mobile_vfx_and_lossless() -> void:
	print("── 2. 手机模拟态：特效优先全开 vs 帧率优先/保帧降档 ──")
	var saved_mob: int = GameConfig.mobile_override if GameConfig.get("mobile_override") != null else -1
	GameConfig.mobile_override = 1
	PerfGovernor.boost_override = 0
	PerfGovernor.mode_override = 1                # 特效优先
	PerfGovernor.tier_override = -1
	PerfGovernor.tier = 1                         # 模拟低 tier
	Meta.set_setting("fx_quality", 2)
	Enemy._fx_quality_cache = 2
	Enemy.fullload_override = -1
	Enemy._fullload_latched = true                # 曾锁存满载
	var efl: Node = ElementalFxLayerScript.new()
	var arc: Node2D = ArcSlashScript.new()
	var orb: Node2D = OrbitFieldScript.new()
	_check("特效优先(tier1)：PerfGovernor.fx_quality_cap()==2",
		PerfGovernor.fx_quality_cap() == 2, str(PerfGovernor.fx_quality_cap()))
	_check("特效优先：Enemy._fx_q()==2", Enemy._fx_q() == 2, str(Enemy._fx_q()))
	_check("特效优先：ElementalFxLayer._fx_quality()==2",
		efl._fx_quality() == 2, str(efl._fx_quality()))
	_check("特效优先：ArcSlash._fx_quality()==2",
		arc._fx_quality() == 2, str(arc._fx_quality()))
	_check("特效优先：OrbitField._fx_quality()==2",
		orb._fx_quality() == 2, str(orb._fx_quality()))
	_check("特效优先：CrystalBladeFactory.live_fx_quality()==2",
		CrystalBladeFactoryScript.live_fx_quality() == 2,
		str(CrystalBladeFactoryScript.live_fx_quality()))
	_check("特效优先：PopupManager.max_active_for(2)==80",
		PopupManager.max_active_for(2) == 80, str(PopupManager.max_active_for(2)))
	_check("特效优先：Enemy.fullload_dim() 解除锁存为 false",
		not Enemy.fullload_dim(), "")
	_check("特效优先：Enemy/Elemental/DamagePopup _qa 平滑不阶梯量化",
		is_equal_approx(Enemy._qa_a(0.37), 0.37)
		and is_equal_approx(ElementalFxLayerScript._qa(0.37), 0.37)
		and is_equal_approx(DamagePopup._qa(0.37), 0.37),
		"%.2f/%.2f/%.2f" % [Enemy._qa_a(0.37), ElementalFxLayerScript._qa(0.37), DamagePopup._qa(0.37)])
	_check("特效优先：装饰不隐藏（_decor_hidden_now==false）",
		not Enemy._decor_hidden_now(), "")
	_check("特效优先：PopupManager._label_refresh_cap()==0（不限批）",
		_gl.popup_manager._label_refresh_cap() == 0, str(_gl.popup_manager._label_refresh_cap()))

	# 切帧率优先（保帧仍关）→ 允许按需降档
	PerfGovernor.mode_override = 0
	PerfGovernor.tier = 2
	_check("帧率优先(手机 tier2)：fx_quality_cap()==1 / Enemy._fx_q()==1 / max_active_for(2)==40",
		PerfGovernor.fx_quality_cap() == 1
		and Enemy._fx_q() == 1
		and PopupManager.max_active_for(2) == 40,
		"cap=%d q=%d pop=%d" % [PerfGovernor.fx_quality_cap(), Enemy._fx_q(), PopupManager.max_active_for(2)])
	_check("帧率优先：_qa 启用 4 档量化（0.37→0.25）",
		is_equal_approx(ElementalFxLayerScript._qa(0.37), 0.25)
		and is_equal_approx(DamagePopup._qa(0.37), 0.25), "")
	_check("帧率优先：PopupManager._label_refresh_cap()>0",
		_gl.popup_manager._label_refresh_cap() > 0, str(_gl.popup_manager._label_refresh_cap()))

	# 手动开保帧模式 → fx 钉 0
	PerfGovernor.mode_override = 1
	PerfGovernor.boost_override = 1
	_check("手动保帧开：fx_quality_cap()==0 / ElementalFxLayer==0 / Enemy._decor_hidden_now()==true",
		PerfGovernor.fx_quality_cap() == 0
		and efl._fx_quality() == 0
		and Enemy._decor_hidden_now(), "")

	# 无损优化门源语义
	PerfGovernor.boost_override = 0
	_check("无损优化门：保帧关且 headless → false",
		not (PerfGovernor.boost_mode()) and not PerfGovernor.lossless_opt_on(), "")
	PerfGovernor.boost_override = 1
	_check("无损优化门：保帧开 → true",
		PerfGovernor.lossless_opt_on(), "")
	_check("无损优化：melee_bake desktop_auto_on 不再强依赖 boost_mode（headless 仍 false）",
		not MeleeBakeScript.desktop_auto_on(), "")

	efl.free()
	arc.free()
	orb.free()
	PerfGovernor.boost_override = -1
	PerfGovernor.mode_override = -1
	PerfGovernor.tier_override = -1
	PerfGovernor.tier = 3
	Enemy._fullload_latched = false
	GameConfig.mobile_override = saved_mob
	await tree.process_frame


func _test_agg_label_bounds() -> void:
	print("── 3. PopupManager._agg_label 底部提示屏内验证 ──")
	var pm: PopupManager = _gl.popup_manager
	pm._agg_ensure_label()
	var lbl: Label = pm._agg_label
	var root: Control = pm._agg_root
	lbl.text = "12.3万/秒"
	lbl.visible = true
	var cases := [
		["720×1280 基准", Vector2(720, 1280), 1.0],
		["720×1565 长屏", Vector2(720, 1565), 1.0],
		["612×1330 (85% 手动保帧)", Vector2(612, 1330), 0.85],
		["540×1174 (75% 手动保帧)", Vector2(540, 1174), 0.75],
	]
	for c in cases:
		pm._apply_boost_canvas(c[1], float(c[2]))
		if is_equal_approx(float(c[2]), 1.0):
			root.size = c[1]
		await tree.process_frame
		var r := lbl.get_rect()
		var max_y: float = float(c[1].y) / float(c[2])
		var ok := r.position.y >= 0.0 and r.end.y <= max_y + 1.0 and r.size.y > 0.0
		_check("agg_label %s 在屏内" % String(c[0]), ok,
			"rect=%s max_y=%.1f" % [str(r), max_y])
	_check("agg_label 垂直锚为底锚且向上生长",
		lbl.anchor_top == 1.0 and lbl.anchor_bottom == 1.0
		and lbl.grow_vertical == Control.GROW_DIRECTION_BEGIN, "")
	pm._apply_boost_canvas(Vector2(720, 1280), 1.0)
	lbl.visible = false


func _test_hud_toasts_parent() -> void:
	print("── 4. HUD 动态 Toast 挂在 _hud_root 下 ──")
	var hud: HUD = _gl.hud
	var hr: Control = hud._hud_root
	var before := hr.get_children()
	hud._on_mirror_formed_toast("镜面测试")
	hud._on_trait_milestone_toast(&"T_TEST", "测试词条", 1.6)
	hud._on_reroll_toast(1)
	hud._on_achievement_toast(&"ach_first_kill")
	await tree.process_frame
	var added: Array = []
	for k in hr.get_children():
		if not before.has(k) and k is Label:
			added.append(k)
	_check("4 类动态 toast 全部挂在 _hud_root 下", added.size() == 4, "added=%d" % added.size())
	for k in added:
		k.queue_free()
	await tree.process_frame


func _test_popup_boost_comp_and_card_anchor() -> void:
	print("── 5. 6 个活战期弹窗层补偿 + CardSelectUI 顶锚稳定性 ──")
	var layers := [
		["CardSelectUI", _gl.card_select_ui, "_root"],
		["PauseOverlay", _gl.pause_overlay, "_root"],
		["ShopUi", _gl.shop_ui, "_root"],
		["SublimeConfirmUI", _gl.sublime_confirm_ui, "_root"],
		["FirstEncounterCardUI", _gl.first_encounter_card_ui, "_root"],
		["SettingsPanel", _gl.settings_panel, "_root"],
	]
	for entry in layers:
		var node: CanvasLayer = entry[1]
		var r: Control = node.get(entry[2])
		node._apply_boost_canvas(Vector2(540, 1174), 0.75)
		var ok75 := node.scale.is_equal_approx(Vector2(0.75, 0.75)) \
			and r.custom_minimum_size.is_equal_approx(Vector2(540, 1174) / 0.75)
		node._apply_boost_canvas(Vector2(720, 1280), 1.0)
		var ok100 := node.scale.is_equal_approx(Vector2.ONE) \
			and r.custom_minimum_size.is_equal_approx(Vector2.ZERO)
		_check("%s 75%%补偿与100%%复位" % String(entry[0]), ok75 and ok100,
			"scale=%s min=%s" % [str(node.scale), str(r.custom_minimum_size)])
	var csu: CardSelectUI = _gl.card_select_ui
	var top_ok := true
	for b in csu._buttons:
		if b.anchor_top != 0.0 or b.anchor_bottom != 0.0:
			top_ok = false
			break
	_check("CardSelectUI 全部 10 张卡槽均为顶锚（0.0）不随高屏下漂", top_ok, "")


func _test_safe_area_gesture_bar() -> void:
	print("── 6. SafeAreaHelper 全面屏手势条底边距纯函数 ──")
	_check("桌面或非长屏返回 0",
		SafeAreaHelper.mobile_gesture_bar_floor(Vector2(720, 1565), false) == 0.0
		and SafeAreaHelper.mobile_gesture_bar_floor(Vector2(720, 1280), true) == 0.0, "")
	_check("手机长屏(>1.85)返回 32px 底边距兜底",
		SafeAreaHelper.mobile_gesture_bar_floor(Vector2(720, 1565), true) == 32.0, "")


func _cleanup() -> void:
	Meta._settings = _saved_settings.duplicate()
	Meta.fx_default_migrated = _saved_migrated
	Meta._save()
	if _gl != null:
		_gl.free()
		_gl = null
	await tree.process_frame
