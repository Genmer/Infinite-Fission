# tests/qa_r297_blade_curve.gd — R297 T4 砍刀曲线验收口（W8 天狼刀 / W9 旋风刀 / W13 连带）。
# 契约行：
# · 数量轴：谐振轨道折算表 extra = round(v)×min(L,2)+ceil(v/2)×max(L−2,0)（金 3.77
#   L1/2/3/6=4/8/10/16；白 1.45 L12=12），orbs ≤16 实例帽恒成立；
# · 尺寸轴：knife_scale = 1+v×min(L,2)+0.5×v×max(L−2,0)（金 0.65 L2=2.3/L8=4.25/
#   L12=5.55，改前 L12=8.8）；视觉消费侧帽 VISUAL_KNIFE_CAP=2.4、实体刀绘制 ≤10；
# · 广域轴：OrbitWeapon 族软乘区 1+x/(1+0.8x)（0.54→1.377 / 2.246→1.803）；
# · 巨刃轴：G_eff=min(G,2)+0.4×max(G−2,0)（G=6→3.6，×1.72 vs 原 ×2.2）；
# · 当量轴：crit_mass = v×min(L,4)+0.4×v×max(L−4,0)（v=1.0：L4=4.0/L8=5.6，改前 8.0）；
# · 弧窗视觉帽：blade_visual_scale ≤2.4（判定半径独立轴零波及）；
# · 同批交叉锚：MEC_BOUNCE 白 v=2.0 L12=15（T1 次线性契约）。
# 双文件结构（-s 直跑入口编译期看不到 autoload，用例体独立文件——qa_r268 先例）。
extends SceneTree

const CASES_PATH := "res://tests/qa_r297_blade_curve_cases.gd"


func _initialize() -> void:
	_run()


func _run() -> void:
	await process_frame
	await process_frame
	var body: GDScript = load(CASES_PATH)
	if body == null or not body.can_instantiate():
		print("QA FAIL | R297：用例体加载失败：%s" % CASES_PATH)
		quit(1)
		return
	var cases: Object = body.new()
	await cases.run(self)
	var fails: int = int(cases.call("fail_count"))
	quit(1 if fails > 0 else 0)
