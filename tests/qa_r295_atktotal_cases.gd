# tests/qa_r295_atktotal_cases.gd（R295 用例体——运行时加载）
# 口径：裸 Player（不入树）+ PauseOverlay 直挂；经 EventBus 真链 PAUSED 态开详情。
# 分项断言全部相对 Meta.atk_pct() 运行时真值（盘档进度可能非零——R270 盘档毒先例）。
extends RefCounted

var _pass := 0
var _fail := 0


func _check(p_name: String, p_ok: bool, p_detail: String) -> void:
	if p_ok:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func fail_count() -> int:
	return _fail


func _parse_atk_row(p_text: String) -> Array:
	# 解析「全武器攻击 +T%（养成+A 角色+B 局内+C）」四个数（%前允许负号）
	var out: Array = []
	for m: RegExMatch in RegEx.create_from_string("([+-]?\\d+(?:\\.\\d+)?)").search_all(p_text):
		out.append(float(m.get_string(1)))
	return out


func _find_atk_label(p_po: Node) -> Label:
	var list: Node = p_po.get("_details_list")
	if list == null or not is_instance_valid(list):
		return null
	for sec in list.get_children():
		for c in (sec as Node).get_children():
			if c is Label and String((c as Label).text).begins_with("全武器攻击"):
				return c
	return null


func run(p_tree) -> void:
	var po: CanvasLayer = (load("res://scripts/ui/pause_overlay.gd") as GDScript).new()
	p_tree.root.add_child(po)
	await p_tree.process_frame
	var pl: Area2D = (load("res://scripts/entities/player/player.gd") as GDScript).new()
	pl.set("character_atk_pct", 0.05)
	pl.set("run_fallback_atk_pct", 0.10)

	# 真链进 PAUSED → 详情模式（_on_state_changed 置 _root.visible 后 open_details 才重建）
	po.call("_on_state_changed", int(GameConst.GameStatus.PAUSED))
	po.call("open_details", pl, [])
	await p_tree.process_frame

	var meta_pct: float = float(Meta.atk_pct())
	var row: Label = _find_atk_label(po)
	_check("a1 全武器攻击行上墙（个人属性区第 4 行）", row != null, str(po.get("_details_list")))
	if row == null:
		_finish(p_tree)
		return
	var nums: Array = _parse_atk_row(String(row.text))
	_check("a2 行文本四数齐（终值+三分项）", nums.size() == 4, "text=%s nums=%s" % [String(row.text), str(nums)])
	var exp_total: float = (meta_pct + 0.05 + 0.10) * 100.0
	if nums.size() == 4:
		_check("a3 终值=合成真值（相对 Meta 运行值）", absf(nums[0] - exp_total) <= 0.15,
			"got=%.2f exp=%.2f meta=%.3f" % [nums[0], exp_total, meta_pct])
		_check("a4 分项和=终值（养成+角色+局内）", absf(nums[1] + nums[2] + nums[3] - nums[0]) <= 0.15,
			"%s" % str(nums))
		_check("a5 角色分项=注入 5.0", absf(nums[2] - 5.0) <= 0.05, "got=%.2f" % nums[2])
		_check("a6 局内分项=注入 10.0", absf(nums[3] - 10.0) <= 0.05, "got=%.2f" % nums[3])
	_check("a7 player.global_atk_pct 读口=三注入点同式",
		is_equal_approx(float(pl.call("global_atk_pct")), meta_pct + 0.05 + 0.10),
		"got=%s" % str(pl.call("global_atk_pct")))

	# 真实授予口叠加 + 重建后行随动
	pl.call("add_fallback_atk", 0.05)
	_check("b1 add_fallback_atk 叠加（0.10→0.15）",
		is_equal_approx(float(pl.get("run_fallback_atk_pct")), 0.15),
		"got=%s" % str(pl.get("run_fallback_atk_pct")))
	po.call("toggle_details")   # 详情→暂停卡
	po.call("toggle_details")   # 暂停卡→详情（重建）
	await p_tree.process_frame
	var row2: Label = _find_atk_label(po)
	var nums2: Array = _parse_atk_row(String(row2.text)) if row2 != null else []
	_check("b2 重建后行随动（局内 10.0→15.0）",
		nums2.size() == 4 and absf(nums2[3] - 15.0) <= 0.05,
		"text=%s" % (String(row2.text) if row2 != null else "<行丢失>"))
	_finish(p_tree)


func _finish(p_tree) -> void:
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
