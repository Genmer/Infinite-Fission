# scripts/core/proj_sim_facade.gd
# R299 wave1 空壳：④弹桥 + 插值弹段三口直通现状（逐字等价——wave2 T2 填充弹核后
# 本文件成为弹核门面；本批仅预埋挂点，行为零差）。静态直通：game_loop ④ 弹段与
# _ip_restore/_ip_snapshot/_ip_render_write 弹段（弹池+homing 双池）三口经此调用。
class_name ProjSimFacade
extends RefCounted


static func tick_bridge(p_gl: GameLoop, p_gd: float) -> void:
	# ④弹桥直通（关态=现状 _tick_projectiles 逐字）
	p_gl._tick_projectiles(p_gd)


static func ip_restore_pool(p_pool: ProjectilePool) -> void:
	# 插值弹段·恢复口直通（_ip_restore_pass 弹池段现状逐字）
	for proj in p_pool.active_projectiles():
		if is_instance_valid(proj):
			var pb := proj as ProjectileBase
			if pb != null and pb.is_inside_tree():
				pb.global_position = pb._ip_curr


static func ip_snapshot_pool(p_pool: ProjectilePool) -> void:
	# 插值弹段·快照口直通（_ip_snapshot_pass 弹池段现状逐字）
	for proj in p_pool.active_projectiles():
		if is_instance_valid(proj):
			var pb := proj as ProjectileBase
			if pb != null and pb.is_inside_tree():
				pb._ip_prev = pb._ip_curr
				pb._ip_curr = pb.global_position


static func ip_render_write_pool(p_pool: ProjectilePool, p_alpha: float) -> void:
	# 插值弹段·渲染写口直通（_ip_render_write 弹池段现状逐字）
	for proj in p_pool.active_projectiles():
		if is_instance_valid(proj):
			var pb := proj as ProjectileBase
			if pb != null and pb.is_inside_tree():
				pb.global_position = pb._ip_prev.lerp(pb._ip_curr, p_alpha)
