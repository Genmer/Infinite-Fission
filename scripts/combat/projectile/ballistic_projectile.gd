# scripts/combat/projectile/ballistic_projectile.gd
# M-09 BallisticProjectile（架构 §2.7.2）：直线/穿透/反弹。
# 初速与散射已由武器侧算好入参（velocity 即最终初速）；射程过期走 range 快照或寿命兜底。
class_name BallisticProjectile
extends ProjectileBase

var acceleration: float = 0.0                 # 加特林变体可 >0；手枪/霰弹 = 0（匀速直线）
# R231 刀B：range_left/_traveled 上收 ProjectileBase（声明位上移，语义/初值/清零口不变
# ——快路径 _tick_fast_player 需在基类内联超射程回收，分析 AC-6；本类读写不动）


func _read_form_params(p_params: Dictionary) -> void:
	# 形态参数：{accel（默认 0）, range（默认 0）}——可选键，缺省即匀速/无射程判定
	acceleration = float(p_params.get("accel", 0.0))
	range_left = maxf(float(p_params.get("range", 0.0)), 0.0)
	_traveled = 0.0


func _reset_form_state() -> void:
	acceleration = 0.0
	range_left = 0.0
	_traveled = 0.0


func _move(p_game_delta: float) -> void:
	# 匀速/加速直线 + 屏幕四边反射判定（bounces_left>0 时）+ 超射程过期
	# R299 T2：核开态本覆写运动学由 FissionProjCore MOT_BALLISTIC 臂同构承担
	# （acceleration/range_left/_traveled spawn 期已喂核）；本原体=关态/回退臂逐位不变。
	if acceleration != 0.0:
		var dir := velocity.normalized()
		if dir != Vector2.ZERO:
			var spd := maxf(velocity.length() + acceleration * p_game_delta, 1.0)
			velocity = dir * spd
	global_position += velocity * p_game_delta
	_traveled += velocity.length() * p_game_delta
	# R15：带反弹预算 = 射程无限（用户裁定「打空必达边界」）——跳过射程回收，
	# 生命周期由边界反弹次数接管（预算耗尽 → 边缘 BOUNCE_DEPLETED 回收）
	# R78：回旋刃同样豁免——range 语义 = 甩满距离（翻转点），寿命由返航/3.2s 兜底
	if range_left > 0.0 and _traveled >= range_left and bounces_left <= 0 and not _boomerang:
		_recycle(GameConst.RecycleReason.EXPIRED)   # 超射程（range 快照）→ EXPIRED
		return
	_check_edge_bounce()
