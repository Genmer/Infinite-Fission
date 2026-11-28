# scripts/core/damage/settle_landing.gd
# M1 落地完成记录（占位结果上的元素附着请求）。不写 class_name——调用方 preload 后
# SettleLanding.new()；挂在 DamageResult.landings 上，条目落地成功后统一 run()。
extends RefCounted

const SNAP_FIXED := 0   # snapshot 取登记值
const SNAP_PANEL := 1   # snapshot 取 result.panel_snapshot
const SNAP_FINAL := 2   # snapshot 取 result.final_value
const HD_FIXED := 0     # hit_damage 取登记值
const HD_FINAL := 1     # hit_damage 取 result.final_value

var elemental: ElementalSystem = null
var requests: Array[Dictionary] = []    # {element, value, snapshot, hit_damage, overrides, snap_mode, hd_mode}


func add(p_element: int, p_value: float, p_snapshot: float, p_hit_damage: float,
		p_overrides: Dictionary, p_snap_mode: int, p_hd_mode: int) -> void:
	requests.append({
		"element": p_element, "value": p_value, "snapshot": p_snapshot,
		"hit_damage": p_hit_damage, "overrides": p_overrides,
		"snap_mode": p_snap_mode, "hd_mode": p_hd_mode,
	})


func run(p_target: Node2D, p_result: DamageResult) -> void:
	if p_result == null or p_target == null or elemental == null \
			or not is_instance_valid(elemental):
		return
	for req in requests:
		var s := float(req["snapshot"])
		if int(req["snap_mode"]) == SNAP_PANEL:
			s = p_result.panel_snapshot
		elif int(req["snap_mode"]) == SNAP_FINAL:
			s = p_result.final_value
		var h := float(req["hit_damage"])
		if int(req["hd_mode"]) == HD_FINAL:
			h = p_result.final_value
		elemental.apply_attach(p_target, int(req["element"]), float(req["value"]),
			{"snapshot": s, "hit_damage": h, "overrides": req["overrides"]})
