# scripts/ui/texture_factory.gd
# 方向 C「晴空糖果」程序贴图工厂（美术派发单：无外部资源，程序化生成 + 惰性缓存）。
# 全部贴图 = SDF 光栅化（本体填充 + 厚描边 + AA），Boot 后首次使用时生成一次并缓存；
# 运行期零重生成（静态缓存命中）。亮底风格三件套：厚描边 / 高饱和填充 / 白高光点。
class_name TextureFactory
extends RefCounted

static var _cache: Dictionary = {}            # 键 -> ImageTexture（惰性生成）
# 二cv#8 帧率：敌基图 CPU 旁缓存（键同 _cache 的 enemy_* 基图键——新增旁表，不改共享
# 键空间语义）。烤图期把 create_from_image 前的 Image 留一份引用，enemy_tex_flash 取
# 色免 GPU 回读（get_image()=GL→CPU 回读是战斗帧内 5-40ms 怪物帧大头）；代价
# ~16-37KB/键×约百键，可忽略。仅敌基图入表（其余贴图无闪白变体消费方）。
static var _img_cache: Dictionary = {}        # enemy 基图键 -> Image（同源旁表）
# 烤图计时观测口（R301_TEXBAKE=1 开）：单次 ≥1000µs 打印 TEXBAKE 行，量局内一次性大烘焙
static var texbake_trace: bool = OS.get_environment("R301_TEXBAKE") == "1"
# M2-D3 后台线程焙像素开关：-1 自动（无头关、其余开）/ 0 关（原同步路径）/ 1 强制开（测试用）
static var bake_thread_override: int = -1


# ── 实体贴图 ──────────────────────────────────────────────────────
static func bead(p_fill: Color, p_size: int = 64, p_highlight: bool = true) -> ImageTexture:
	# 圆珠（弹幕/卫星/相位点）：厚描边圆 + 左上白高光点（亮底辨识度核心）。
	# 描边占径 ~18%——小半径弹珠（r5~14）缩放后描边仍 ≥1.6px，亮底可辨
	var key := "bead_%s_%d_%s" % [p_fill.to_html(), p_size, str(p_highlight)]
	return _cached(key, func() -> ImageTexture:
		return _bake_plan_sync(_plan_bead(p_fill, p_size, p_highlight)))


static func ship(p_silhouette: bool = false) -> ImageTexture:
	# 玩家「哨兵-9」拦截机（用户试玩反馈 2026-08-29：圆舰像救生艇 → 重设计有主角相的
	# 小机甲战机，贴纸厚描边风）：锐利三角翼主体 + 双侧引擎舱 + 机头炮塔 + 座舱盖
	#（白高光玻璃感，内嵌哨兵-9 机器人驾驶员剪影——圆头 + 天线，呼应菜单吉祥物）。
	# 96px 画布；本体半径口径 38 不变（Player._ready 缩放换算零改动）。
	var key := "ship_%s" % str(p_silhouette)
	return _cached(key, func() -> ImageTexture:
		if p_silhouette:
			# 受击闪白剪影（白色战机轮廓，叠加在机体上）
			return _render(96, 96, _shade([
				{"sd": _poly_sd(_ship_body_pts()), "fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(-20.0, 26.0), Vector2(8.5, 11.0), 6.5, 0.0),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(20.0, 26.0), Vector2(8.5, 11.0), 6.5, 0.0),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_at(Vector2(0.0, -34.0), Vector2(2.4, 7.5), 1.4),
					"fill": Color.WHITE, "ow": 0.0},
			]))
		var deep := PopPalette.PLAYER.lerp(PopPalette.OUTLINE, 0.32)   # 派生深空蓝（引擎舱/炮塔）
		var glass := Color(1.0, 1.0, 1.0, 0.96)
		var body := {"sd": _poly_sd(_ship_body_pts()), "fill": PopPalette.PLAYER, "ow": 7.0}
		var pod_l := {"sd": _box_rot_at(Vector2(-20.0, 26.0), Vector2(8.5, 11.0), 6.5, 0.0),
			"fill": deep, "ow": 5.0}
		var pod_r := {"sd": _box_rot_at(Vector2(20.0, 26.0), Vector2(8.5, 11.0), 6.5, 0.0),
			"fill": deep, "ow": 5.0}
		var stripe_l := {"sd": _box_rot_at(Vector2(-19.0, 13.0), Vector2(2.2, 6.0), 1.0, 0.62),
			"fill": PopPalette.XP, "ow": 0.0}
		var stripe_r := {"sd": _box_rot_at(Vector2(19.0, 13.0), Vector2(2.2, 6.0), 1.0, -0.62),
			"fill": PopPalette.XP, "ow": 0.0}
		var barrel := {"sd": _box_at(Vector2(0.0, -34.0), Vector2(2.4, 7.5), 1.4),
			"fill": deep, "ow": 3.0}
		var turret := {"sd": _circle_at(Vector2(0.0, -26.0), 6.5), "fill": deep, "ow": 4.0}
		var canopy := {"sd": _box_at(Vector2(0.0, -6.0), Vector2(11.0, 13.0), 8.0),
			"fill": glass, "ow": 3.5}
		# 座舱驾驶员「哨兵-9」剪影：圆头 + 天线 + 珊瑚红天线珠（菜单吉祥物呼应）
		var pilot_head := {"sd": _circle_at(Vector2(0.0, -9.0), 4.6), "fill": PopPalette.OUTLINE, "ow": 0.0}
		var pilot_ant := {"sd": _box_at(Vector2(0.0, -17.0), Vector2(0.9, 3.4), 0.4),
			"fill": PopPalette.OUTLINE, "ow": 0.0}
		var pilot_tip := {"sd": _circle_at(Vector2(0.0, -21.2), 1.5), "fill": PopPalette.ENEMY, "ow": 0.0}
		var glass_hi := {"sd": _circle_at(Vector2(-4.2, -13.0), 2.6), "fill": Color(1.0, 1.0, 1.0, 0.9), "ow": 0.0}
		var tip_l := {"sd": _circle_at(Vector2(-29.5, 19.5), 2.2), "fill": Color.WHITE, "ow": 0.0}
		var tip_r := {"sd": _circle_at(Vector2(29.5, 19.5), 2.2), "fill": Color.WHITE, "ow": 0.0}
		return _render(96, 96, _shade([pod_l, pod_r, body, stripe_l, stripe_r, barrel, turret,
			canopy, pilot_head, pilot_ant, pilot_tip, glass_hi, tip_l, tip_r])))


static func _ship_body_pts() -> PackedVector2Array:
	# 拦截机三角翼主体剪影（锐利机鼻 + 后掠翼尖 + 尾部内凹）
	return PackedVector2Array([
		Vector2(0.0, -38.0), Vector2(33.0, 24.0), Vector2(0.0, 14.0), Vector2(-33.0, 24.0),
	])


static func engine_flame() -> ImageTexture:
	# 双引擎喷焰（朝下锥形；青蓝外焰 + 白内焰；挂两侧引擎舱，运行期只做缩放抖动）
	var key := "engine_flame"
	return _cached(key, func() -> ImageTexture:
		var cyan := PopPalette.PLAYER.lerp(PopPalette.SUCCESS, 0.38)   # 派生青蓝（表内 lerp 派生）
		var pts_outer := PackedVector2Array([
			Vector2(-10.0, -16.0), Vector2(10.0, -16.0), Vector2(0.0, 22.0),
		])
		var pts_inner := PackedVector2Array([
			Vector2(-5.0, -13.0), Vector2(5.0, -13.0), Vector2(0.0, 12.0),
		])
		return _render(40, 56, _shade([
			{"sd": _poly_sd(pts_outer), "fill": cyan, "ow": 4.0},
			{"sd": _poly_sd(pts_inner), "fill": Color(1.0, 1.0, 1.0, 0.92), "ow": 0.0},
		])))


static func enemy_tex(p_kind: StringName, p_angry: bool = false) -> ImageTexture:
	# 敌人分型贴图（64px 画布，逻辑半径 32 = hitbox 口径；Boss 96px 画布）。
	# 「晴空糖果」敌人角色化套装（美术深化 2026-08-29）：厚描边 + 圆润填充 + 分型剪影/表情：
	#   grunt=E1 杂兵（珊瑚圆球 + 好奇眼睛 + 腮红 + 呆毛）/ dart=E2 疾冲（尖头飞镖 + 怒目缝眼）/
	#   bastion=E3 重甲（内芯脸板 / 外甲板 / 裂纹外甲板 三张贴，引擎侧双层错位）/
	#   volatile=E4 爆虫（calm 好奇 → scared 惊恐 → detonate 闭眼引爆 三段脸）/
	#   elite=E5 精英（基底 + 金腹徽 + 呆毛，引擎侧加皇冠/悬浮阴影/微光）/
	#   boss1~7=大型聚合体（剪影互异：黏菌冠 / 裂变核独眼 / 多眼裂母 / 冰晶冠霜魄 /
	#   尖角熔核魔尊 / 年轮目古树 / 三头沼龙；angry=二阶段变脸）。
	# （图层装配拆至 _enemy_layers——lambda 体不以 match 臂收尾，规避 Godot 4.3 解析器限制）
	var key := "enemy_%s_%s" % [String(p_kind), str(p_angry)]
	return _cached(key, func() -> ImageTexture:
		return _bake_plan_sync(_plan_enemy_tex(p_kind, p_angry)))


static func enemy_tex_flash(p_kind: StringName, p_angry: bool, p_strong: bool) -> ImageTexture:
	# R237 闪白换桶刀：敌贴图白变体烘焙缓存（满载档受击闪白贴图化）。
	# 两档强度对齐 R217 刀A 量化（敌侧 p_amount>=0.5 强/弱分档）：
	#   p_strong=true  → 纯白剪影（RGB 全通道白 / alpha 保留——经典 hit-flash 观感）
	#   p_strong=false → 半白混合（与原色 0.5 混白）
	# 基图取 enemy_tex 同 kind/angry 已缓存贴图像素级重烤（形状逐位一致，不重跑 SDF）；
	# 键=kind+angry+强度档，运行时烘焙进 _cache（无新文件、不进 export include）。
	# 两变体=至多 2 个闪白桶=至多 2 批（bounded——替代满载闪白窗内 modulate≠WHITE
	# 逐敌同桶交错断批，R237 渲染轴归因 F1 主源刀）。
	var key := "enemy_%s_%s_flash_%s" % [String(p_kind), str(p_angry), "s" if p_strong else "w"]
	var builder := func() -> ImageTexture:
		# 二cv#8 帧率：优先读烤图期 CPU 旁缓存（像素与上传源逐位同源，零 GPU 回读）；
		# 旁缓存缺席（异常序兜底）回落旧 get_image() 路径保语义。像素混白算式零触碰
		#（r237_flashtex ⑥a-c 逐像素断言口径不变）。
		var t0 := 0
		if texbake_trace:
			t0 = Time.get_ticks_usec()
		var base: Image = _img_cache.get("enemy_%s_%s" % [String(p_kind), str(p_angry)])
		if base == null:
			base = enemy_tex(p_kind, p_angry).get_image()
		var w: int = base.get_width()
		var h: int = base.get_height()
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		for y in range(h):
			for x in range(w):
				var c: Color = base.get_pixel(x, y)
				if c.a <= 0.0005:
					continue                     # 全透明像素保持零（RGB 无意义不写）
				if p_strong:
					c.r = 1.0
					c.g = 1.0
					c.b = 1.0
				else:
					c.r = lerpf(c.r, 1.0, 0.5)
					c.g = lerpf(c.g, 1.0, 0.5)
					c.b = lerpf(c.b, 1.0, 0.5)
				img.set_pixel(x, y, c)
		var tex := ImageTexture.create_from_image(img)
		if texbake_trace:
			_texbake_log(key, Time.get_ticks_usec() - t0, "enemy_tex_flash", "flash")
		return tex
	return _cached(key, builder)


static func prewarm_shared() -> int:
	# R215 刀C：共享域 boot 预热（敌/弹/XP 星/底影/微光珠——敌分型走 game_loop
	# _boot_prewarm_textures 的真 spawn 路径，本函数只管稳定参数域）。返回新建数。
	var built := _cache.size()
	var fills: Array = [PopPalette.PLAYER, PopPalette.ENEMY, PopPalette.GOLD]
	for c in PopPalette.ELEMENT_COLORS.values():
		if not fills.has(c):
			fills.append(c)
	for f in fills:
		bead(f, 64)                            # 弹珠 TEX_SIZE 口径（projectile_base）
	bead(PopPalette.GOLD, 16, false)           # 精英微光珠（enemy._ensure_sparkles）
	star(44, Color.WHITE)                      # XP 星（pickup R211 白底口径）
	shadow_ellipse()                           # boss/精英底影
	# R267 视觉刀 §2.5-5：水晶刃缺省色域预烤（三弹体 × 七元素 × 档2 = 21 键，
	# CrystalBladeFactory 自持缓存——不进 _cache，返回值口径不变）；首击元素弹体
	# 零冷 miss（§2.6 微基准计数断言的烤源）。〔实施注：prewarm_shared 在产品侧
	# 为测试/诊断口（game_loop 拆粒建队另走）——产品首击 miss 兜底见工厂缓存单键
	# ≤10ms 预算，此处登记保整域口语义完整〕
	CrystalBladeFactory.prewarm_default_domain()
	return _cache.size() - built


static func _enemy_layers(p_kind: StringName, p_angry: bool) -> Array:
	# 分型图层装配（普通函数体内的 match，无解析器歧义）。取色只经 PopPalette（允许
	# 表内常量的 lerp 派生——单源不变）。腮红/软色 = 珊瑚红向白插值的派生浅珊瑚。
	var blush := PopPalette.ENEMY.lerp(Color.WHITE, 0.45)
	match p_kind:
		&"phase":
			# R72 E25 幻影爆袭者（闪现自爆）：深紫菱晶浮幻 + 重影环 + 空洞双眸——
			# 重影层半透明错位（引擎侧微旋 = 「相位不稳定」读感）
			var ph_body := PackedVector2Array([
				Vector2(0.0, -28.0), Vector2(17.0, 0.0), Vector2(0.0, 28.0),
				Vector2(-17.0, 0.0),
			])
			return [
				{"sd": _poly_sd(ph_body), "fill": PopPalette.SHOCK.lerp(PopPalette.ENEMY, 0.35), "ow": 6.0},
				{"sd": _circle_at(Vector2(-3.0, 3.0), 21.0), "fill": Color(0.7, 0.5, 1.0, 0.22), "ow": 0.0},
				{"sd": _circle_at(Vector2(-6.0, -7.0), 5.2), "fill": Color.WHITE, "ow": 2.2},
				{"sd": _circle_at(Vector2(6.0, -7.0), 5.2), "fill": Color.WHITE, "ow": 2.2},
				{"sd": _circle_at(Vector2(-6.0, -6.2), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(6.0, -6.2), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(0.0, 10.0), 4.6), "fill": PopPalette.OUTLINE, "ow": 0.0},
			]
		&"shieldlancer":
			# R72 E26 壁垒枪兵（带盾兵）：顶置厚重弧盾（贴图朝上 = 盾面朝玩家，引擎侧
			# 旋转）+ 底部圆躯 + 侧探矛尖——「打正面没用，绕后」一眼可读
			return [
				{"sd": _box_at(Vector2(0.0, -18.0), Vector2(44.0, 15.0), 7.0),
					"fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.25), "ow": 6.0},
				{"sd": _box_at(Vector2(0.0, -18.0), Vector2(34.0, 7.0), 4.0),
					"fill": PopPalette.INK, "ow": 0.0},
				{"sd": _circle_at(Vector2(0.0, 7.0), 15.0), "fill": PopPalette.ENEMY, "ow": 5.5},
				{"sd": _circle_at(Vector2(-5.5, 4.0), 4.4), "fill": Color.WHITE, "ow": 1.8},
				{"sd": _circle_at(Vector2(5.5, 4.0), 4.4), "fill": Color.WHITE, "ow": 1.8},
				{"sd": _circle_at(Vector2(-5.0, 4.8), 1.8), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(6.0, 4.8), 1.8), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(21.0, 2.0), Vector2(2.2, 14.0), 1.0, 0.5),
					"fill": PopPalette.INK, "ow": 0.0},
			]
		&"warden":
			# R72 E27 秘纹守卫（反弹盾兵）：六边法核 + 外圈符文环 + 三浮点——
			# 「符文环亮 = 反弹就绪」（引擎侧按冷却调环层透明度）
			var hex := PackedVector2Array()
			for k in range(6):
				var a := TAU * float(k) / 6.0 - PI * 0.5
				hex.append(Vector2(cos(a), sin(a)) * 17.0)
			var ward: Array = [
				{"sd": _poly_sd(hex), "fill": PopPalette.SHOCK.lerp(PopPalette.INK, 0.4), "ow": 5.5},
				{"sd": _circle_at(Vector2.ZERO, 24.0), "fill": Color(0.7, 0.5, 1.0, 0.28), "ow": 0.0},
				{"sd": _circle_at(Vector2.ZERO, 8.5), "fill": Color.WHITE, "ow": 2.4},
			]
			for k in range(3):
				var ra := TAU * float(k) / 3.0
				ward.append({"sd": _circle_at(Vector2(cos(ra), sin(ra)) * 24.0, 3.4),
					"fill": Color.WHITE, "ow": 1.6})
			return ward
		&"hexcaster":
			# R72 E28 咒术师（法术兵）：尖顶法帽 + 圆脸 + 前伸法杖星点——
			# 紫色系施法者读感（法术圈同色）
			var hat := PackedVector2Array([
				Vector2(-15.0, -8.0), Vector2(15.0, -8.0), Vector2(3.0, -30.0),
			])
			return [
				{"sd": _circle_at(Vector2(0.0, 6.0), 14.5), "fill": PopPalette.SHOCK.lerp(PopPalette.ENEMY, 0.5), "ow": 5.5},
				{"sd": _poly_sd(hat), "fill": PopPalette.SHOCK.lerp(PopPalette.INK, 0.35), "ow": 4.5},
				{"sd": _circle_at(Vector2(-5.5, 5.0), 4.0), "fill": Color.WHITE, "ow": 1.8},
				{"sd": _circle_at(Vector2(5.5, 5.0), 4.0), "fill": Color.WHITE, "ow": 1.8},
				{"sd": _circle_at(Vector2(-5.0, 5.6), 1.7), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(6.0, 5.6), 1.7), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(19.0, 6.0), Vector2(2.0, 16.0), 1.0, 0.7),
					"fill": PopPalette.INK, "ow": 0.0},
				{"sd": _circle_at(Vector2(24.5, -1.5), 4.2), "fill": Color(0.8, 0.6, 1.0), "ow": 1.8},
			]
		&"longbow":
			# R72 E29 长弓隼卫（射箭兵）：尖喙隼形（朝上）+ 后掠翼 + 预判缝眼——
			# 「快箭 + 会预判」的猎手剪影
			var hawk := PackedVector2Array([
				Vector2(0.0, -29.0), Vector2(9.0, -10.0), Vector2(27.0, 14.0),
				Vector2(8.0, 9.0), Vector2(0.0, 18.0), Vector2(-8.0, 9.0),
				Vector2(-27.0, 14.0), Vector2(-9.0, -10.0),
			])
			return [
				{"sd": _poly_sd(hawk), "fill": PopPalette.ENEMY.lerp(Color(1.0, 0.75, 0.3), 0.4), "ow": 6.0},
				{"sd": _box_rot_at(Vector2(0.0, -18.0), Vector2(4.4, 9.0), 1.6, 0.0),
					"fill": Color(1.0, 0.85, 0.4), "ow": 2.0},
				{"sd": _box_rot_at(Vector2(-5.0, -4.0), Vector2(5.8, 2.0), 1.0, -0.35),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(5.0, -4.0), Vector2(5.8, 2.0), 1.0, 0.35),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-4.6, -3.4), 1.5), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(5.4, -3.4), 1.5), "fill": PopPalette.OUTLINE, "ow": 0.0},
			]
		&"revenant":
			# R72 E30 狱焰归魂（地狱特化闪现自爆）：暗红幽灵火苗 + 空洞骷眼 +
			# 底部余烬飘点——地狱难度门面怪
			var flame := PackedVector2Array([
				Vector2(0.0, -30.0), Vector2(12.0, -12.0), Vector2(20.0, -2.0),
				Vector2(16.0, 16.0), Vector2(0.0, 24.0), Vector2(-16.0, 16.0),
				Vector2(-20.0, -2.0), Vector2(-12.0, -12.0),
			])
			return [
				{"sd": _poly_sd(flame), "fill": PopPalette.ENEMY.lerp(Color(0.55, 0.1, 0.15), 0.55), "ow": 6.0},
				{"sd": _circle_at(Vector2(0.0, -20.0), 7.0), "fill": Color(1.0, 0.55, 0.2, 0.85), "ow": 0.0},
				{"sd": _circle_at(Vector2(-6.5, 0.0), 5.6), "fill": PopPalette.INK, "ow": 2.0},
				{"sd": _circle_at(Vector2(6.5, 0.0), 5.6), "fill": PopPalette.INK, "ow": 2.0},
				{"sd": _box_at(Vector2(0.0, 11.0), Vector2(7.0, 3.4), 1.6), "fill": PopPalette.INK, "ow": 0.0},
				{"sd": _circle_at(Vector2(-13.0, 22.0), 2.2), "fill": Color(1.0, 0.5, 0.2, 0.8), "ow": 0.0},
				{"sd": _circle_at(Vector2(11.0, 24.0), 1.7), "fill": Color(1.0, 0.5, 0.2, 0.7), "ow": 0.0},
			]
		&"dart":
			# E2 疾冲者：尖头飞镖（朝上，引擎侧旋转）——尖吻 + 后掠翼 + 怒目缝眼
			var body := PackedVector2Array([
				Vector2(0.0, -30.0), Vector2(11.0, -6.0), Vector2(26.0, 16.0),
				Vector2(0.0, 10.0), Vector2(-26.0, 16.0), Vector2(-11.0, -6.0),
			])
			var fin_l := PackedVector2Array([
				Vector2(-26.0, 16.0), Vector2(-9.0, 3.0), Vector2(-9.0, 20.0),
			])
			var fin_r := PackedVector2Array([
				Vector2(26.0, 16.0), Vector2(9.0, 3.0), Vector2(9.0, 20.0),
			])
			return [
				{"sd": _poly_sd(body), "fill": PopPalette.ENEMY, "ow": 6.5},
				{"sd": _poly_sd(fin_l), "fill": PopPalette.ENEMY_DEEP, "ow": 3.0},
				{"sd": _poly_sd(fin_r), "fill": PopPalette.ENEMY_DEEP, "ow": 3.0},
				{"sd": _box_rot_at(Vector2(0.0, -14.0), Vector2(1.6, 10.0), 1.4, 0.0),
					"fill": PopPalette.ENEMY_DEEP, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(-6.5, -2.0), Vector2(5.4, 2.1), 1.0, -0.42),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(6.5, -2.0), Vector2(5.4, 2.1), 1.0, 0.42),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-4.4, -3.0), 1.4), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(4.4, -3.0), 1.4), "fill": PopPalette.OUTLINE, "ow": 0.0},
			]
		&"bastion_core":
			# E3 重甲内芯：红脸方芯（引擎侧与外甲板分层错位摆动）
			var layers: Array = [
				{"sd": _box_at(Vector2.ZERO, Vector2(13.0, 13.0), 6.0), "fill": PopPalette.ENEMY, "ow": 5.5},
				{"sd": _circle_at(Vector2(-5.0, -2.0), 3.8), "fill": Color.WHITE, "ow": 2.0},
				{"sd": _circle_at(Vector2(5.0, -2.0), 3.8), "fill": Color.WHITE, "ow": 2.0},
				{"sd": _circle_at(Vector2(-4.4, -1.4), 1.8), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(5.6, -1.4), 1.8), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _box_at(Vector2(0.0, 6.5), Vector2(3.4, 1.1), 1.0), "fill": PopPalette.OUTLINE, "ow": 0.0},
			]
			return layers
		&"bastion_armor":
			# E3 外甲板：深红厚板 + 四铆钉（完整态）
			return _bastion_armor_layers(false)
		&"bastion_armor_cracked":
			# E3 外甲板（受击裂纹态）：裂纹细线 + 缺口崩边
			return _bastion_armor_layers(true)
		&"volatile_scared":
			# E4 爆虫·惊恐态：瞪圆眼 + 张嘴 + 汗滴（引导前期）
			var scared: Array = _volatile_body(false)
			scared.append({"sd": _circle_at(Vector2(-8.0, -4.0), 7.6), "fill": Color.WHITE, "ow": 2.4})
			scared.append({"sd": _circle_at(Vector2(8.0, -4.0), 7.6), "fill": Color.WHITE, "ow": 2.4})
			scared.append({"sd": _circle_at(Vector2(-6.8, -2.4), 1.8), "fill": PopPalette.OUTLINE, "ow": 0.0})
			scared.append({"sd": _circle_at(Vector2(9.2, -2.4), 1.8), "fill": PopPalette.OUTLINE, "ow": 0.0})
			scared.append({"sd": _circle_at(Vector2(0.0, 9.5), 4.4), "fill": PopPalette.OUTLINE, "ow": 0.0})
			scared.append({"sd": _circle_at(Vector2(0.5, 8.0), 1.6), "fill": Color.WHITE, "ow": 0.0})
			scared.append({"sd": _circle_at(Vector2(-16.0, -16.0), 2.4), "fill": Color(1.0, 1.0, 1.0, 0.85), "ow": 0.0})
			return scared
		&"volatile":
			if p_angry:
				# E4 爆虫·引爆态：深红 + 闭眼线 + 张大嘴（最后 0.3s；越滚越大由引擎侧缩放承担）
				var boom: Array = _volatile_body(true)
				boom.append({"sd": _box_rot_at(Vector2(-8.0, -5.0), Vector2(4.6, 1.3), 0.6, -0.30),
					"fill": Color.WHITE, "ow": 0.0})
				boom.append({"sd": _box_rot_at(Vector2(8.0, -5.0), Vector2(4.6, 1.3), 0.6, 0.30),
					"fill": Color.WHITE, "ow": 0.0})
				boom.append({"sd": _circle_at(Vector2(0.0, 8.0), 6.0), "fill": PopPalette.OUTLINE, "ow": 0.0})
				boom.append({"sd": _circle_at(Vector2(0.0, 6.6), 2.2), "fill": PopPalette.ENEMY_DEEP, "ow": 0.0})
				return boom
			# E4 爆虫·平静态：好奇眼 + 顶部引信小火花（甜甜弹外表）
			var calm: Array = _volatile_body(false)
			calm.append({"sd": _circle_at(Vector2(-8.0, -4.0), 5.8), "fill": Color.WHITE, "ow": 2.4})
			calm.append({"sd": _circle_at(Vector2(8.0, -4.0), 5.8), "fill": Color.WHITE, "ow": 2.4})
			calm.append({"sd": _circle_at(Vector2(-7.0, -3.0), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0})
			calm.append({"sd": _circle_at(Vector2(9.0, -3.0), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0})
			calm.append({"sd": _circle_at(Vector2(0.0, 9.0), 3.2), "fill": PopPalette.OUTLINE, "ow": 0.0})
			return calm
		&"elite":
			# E5 精英：杂兵基底 + 金腹徽（引擎侧再叠皇冠/悬浮阴影/微光粒）
			var g: Array = _grunt_face(blush, 26.0)
			g.append({"sd": _circle_at(Vector2(0.0, 11.0), 8.5), "fill": PopPalette.GOLD, "ow": 2.6})
			g.append({"sd": _poly_sd(_star_pts(3.4, 1.5)), "fill": Color.WHITE, "ow": 0.0})
			return g
		&"boss1":
			# Boss1 聚合体：黏菌冠大球（顶部三鼓包 union）+ 大眼 + 龅牙嘴 + 腮红
			var bumps: Array = [
				[Vector2(0.0, 2.0), 38.0], [Vector2(-28.0, 16.0), 16.0], [Vector2(28.0, 16.0), 16.0],
				[Vector2(-15.0, -28.0), 11.0], [Vector2(0.0, -34.0), 12.0], [Vector2(15.0, -28.0), 11.0],
			]
			return _boss_face(_multi_circle_min(bumps), blush, p_angry)
		&"boss2":
			# Boss2 裂变之核：深红六钝刺核 + 独眼 + 辉光环（angry=瞳孔变红刺变利）
			var layers2: Array = []
			var spike_color := PopPalette.ENEMY if p_angry else PopPalette.ENEMY_DEEP
			for i in range(6):
				var ang := -PI * 0.5 + TAU * float(i) / 6.0
				var pos := Vector2(cos(ang), sin(ang)) * 30.0
				layers2.append({"sd": _box_rot_at(pos, Vector2(7.0, 10.5), 4.0, ang + PI * 0.5),
					"fill": spike_color, "ow": 5.0})
			layers2.append({"sd": _circle_at(Vector2.ZERO, 30.0), "fill": PopPalette.ENEMY_DEEP, "ow": 7.0})
			layers2.append({"sd": _ring_at(19.0, 2.2), "fill": Color(1.0, 1.0, 1.0, 0.35), "ow": 0.0})
			if p_angry:
				layers2.append({"sd": _box_rot_at(Vector2(-9.0, -12.0), Vector2(7.0, 2.0), 1.0, -0.5),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
				layers2.append({"sd": _box_rot_at(Vector2(9.0, -12.0), Vector2(7.0, 2.0), 1.0, 0.5),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers2.append({"sd": _circle_at(Vector2(0.0, -2.0), 10.5), "fill": Color.WHITE, "ow": 3.4})
			layers2.append({"sd": _circle_at(Vector2(1.5, -0.5), 4.6),
				"fill": PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE, "ow": 0.0})
			layers2.append({"sd": _circle_at(Vector2(-8.0, 12.0), 3.2), "fill": Color(1.0, 1.0, 1.0, 0.45), "ow": 0.0})
			return layers2
		&"boss3":
			# Boss3 无穷裂母：多 lob 簇团 + 三眼 + 宽牙嘴（angry=眼色变红 + 怒眉）
			var cluster := _multi_circle_min([
				[Vector2(0.0, 4.0), 22.0], [Vector2(-20.0, -8.0), 14.0], [Vector2(20.0, -8.0), 14.0],
				[Vector2(-13.0, 18.0), 12.0], [Vector2(13.0, 18.0), 12.0], [Vector2(0.0, -24.0), 12.0],
			])
			var layers3: Array = [{"sd": cluster, "fill": PopPalette.ENEMY, "ow": 7.5}]
			var eye_col := PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE
			if p_angry:
				layers3.append({"sd": _box_rot_at(Vector2(-13.0, -16.0), Vector2(6.0, 1.8), 0.9, -0.45),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
				layers3.append({"sd": _box_rot_at(Vector2(13.0, -16.0), Vector2(6.0, 1.8), 0.9, 0.45),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			# 主眼 ×2 + lob 上的三只小眼（「裂母」多眼辨识点）
			layers3.append({"sd": _circle_at(Vector2(-11.0, -4.0), 7.0), "fill": Color.WHITE, "ow": 2.8})
			layers3.append({"sd": _circle_at(Vector2(11.0, -4.0), 7.0), "fill": Color.WHITE, "ow": 2.8})
			layers3.append({"sd": _circle_at(Vector2(-9.5, -2.5), 3.2), "fill": eye_col, "ow": 0.0})
			layers3.append({"sd": _circle_at(Vector2(12.5, -2.5), 3.2), "fill": eye_col, "ow": 0.0})
			layers3.append({"sd": _circle_at(Vector2(-26.0, -14.0), 3.0), "fill": Color.WHITE, "ow": 1.6})
			layers3.append({"sd": _circle_at(Vector2(-25.0, -13.2), 1.4), "fill": eye_col, "ow": 0.0})
			layers3.append({"sd": _circle_at(Vector2(26.0, -14.0), 3.0), "fill": Color.WHITE, "ow": 1.6})
			layers3.append({"sd": _circle_at(Vector2(27.0, -13.2), 1.4), "fill": eye_col, "ow": 0.0})
			layers3.append({"sd": _circle_at(Vector2(0.0, -30.0), 2.6), "fill": Color.WHITE, "ow": 1.5})
			layers3.append({"sd": _circle_at(Vector2(0.0, -29.4), 1.2), "fill": eye_col, "ow": 0.0})
			# 宽嘴 + 双牙
			layers3.append({"sd": _box_at(Vector2(0.0, 12.0), Vector2(10.0, 4.5), 4.0),
				"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers3.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(-5.0, 8.5), Vector2(-1.5, 8.5), Vector2(-3.2, 13.5),
			])), "fill": Color.WHITE, "ow": 0.0})
			layers3.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(1.5, 8.5), Vector2(5.0, 8.5), Vector2(3.2, 13.5),
			])), "fill": Color.WHITE, "ow": 0.0})
			return layers3
		&"boss4":
			# Boss4 霜魄君王（寒霜冰原专属）：冰蓝圆核 + 八根冰刺环 + 菱形冰晶冠 + 独眼
			#（与 boss2 剪影互异：boss2=深红六钝刺无冠小眼辉光环；本型=冰色八利刺+三晶冠大眼；
			# angry=瞳孔转冷紫 + 冰刺转白变长 + 怒眉张口）
			var ice := PopPalette.PLAYER.lerp(Color.WHITE, 0.45)
			var layers4: Array = []
			var spike_ice := PopPalette.PLAYER.lerp(Color.WHITE, 0.75) if p_angry \
				else PopPalette.PLAYER.lerp(Color.WHITE, 0.62)
			for i in range(8):
				var ang4 := -PI * 0.5 + TAU * float(i) / 8.0
				var pos4 := Vector2(cos(ang4), sin(ang4)) * 29.0
				layers4.append({"sd": _box_rot_at(pos4, Vector2(5.5, 11.0 if p_angry else 9.5), 2.4,
					ang4 + PI * 0.5), "fill": spike_ice, "ow": 4.0})
			layers4.append({"sd": _circle_at(Vector2.ZERO, 29.0), "fill": ice, "ow": 7.0})
			# 冰晶冠（顶部三枚菱形晶簇，中晶最高）
			var crown_big := PackedVector2Array([
				Vector2(0.0, -46.0), Vector2(6.5, -36.0), Vector2(0.0, -26.0), Vector2(-6.5, -36.0),
			])
			var crown_l := PackedVector2Array([
				Vector2(-15.0, -38.0), Vector2(-9.5, -30.0), Vector2(-19.0, -27.0),
			])
			var crown_r := PackedVector2Array([
				Vector2(15.0, -38.0), Vector2(19.0, -27.0), Vector2(9.5, -30.0),
			])
			layers4.append({"sd": _poly_sd(crown_big), "fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.85), "ow": 3.4})
			layers4.append({"sd": _poly_sd(crown_l), "fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.7), "ow": 3.0})
			layers4.append({"sd": _poly_sd(crown_r), "fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.7), "ow": 3.0})
			# 霜纹眉（angry）+ 独眼（大）+ 冷紫瞳（angry）/ 藏青瞳 + 嘴
			if p_angry:
				layers4.append({"sd": _box_rot_at(Vector2(-8.5, -12.0), Vector2(6.5, 2.0), 1.0, -0.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
				layers4.append({"sd": _box_rot_at(Vector2(8.5, -12.0), Vector2(6.5, 2.0), 1.0, 0.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers4.append({"sd": _circle_at(Vector2(0.0, -3.0), 11.0), "fill": Color.WHITE, "ow": 3.6})
			layers4.append({"sd": _circle_at(Vector2(1.6, -1.4), 5.0),
				"fill": PopPalette.SHOCK if p_angry else PopPalette.OUTLINE, "ow": 0.0})
			if p_angry:
				layers4.append({"sd": _box_at(Vector2(0.0, 13.0), Vector2(6.5, 3.6), 3.0),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			else:
				layers4.append({"sd": _box_at(Vector2(0.0, 14.0), Vector2(3.6, 1.4), 1.2),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers4.append({"sd": _circle_at(Vector2(-11.0, 6.0), 2.6),
				"fill": Color(1.0, 1.0, 1.0, 0.5), "ow": 0.0})
			return layers4
		&"boss5":
			# Boss5 熔核魔尊（紫晶魔域专属）：暗红宽体 + 双弯巨角 + 獠牙 + 熔裂纹
			#（与 imp/E8 剪影互异：小鬼圆身小角小翼；本型=宽体横霸 + 巨角 + 体表熔岩裂纹；
			# angry=裂纹加长 + 瞳孔变深红 + 怒眉）
			var molten := PopPalette.ENEMY.lerp(PopPalette.OUTLINE, 0.28)
			var horn_l5 := PackedVector2Array([
				Vector2(-18.0, -20.0), Vector2(-31.0, -44.0), Vector2(-7.0, -27.0),
			])
			var horn_r5 := PackedVector2Array([
				Vector2(18.0, -20.0), Vector2(7.0, -27.0), Vector2(31.0, -44.0),
			])
			var wide := _multi_circle_min([
				[Vector2(-15.0, 4.0), 23.0], [Vector2(15.0, 4.0), 23.0],
				[Vector2(0.0, -4.0), 25.0], [Vector2(0.0, 12.0), 21.0],
			])
			var layers5: Array = [
				{"sd": _poly_sd(horn_l5), "fill": molten.lerp(PopPalette.OUTLINE, 0.45), "ow": 4.0},
				{"sd": _poly_sd(horn_r5), "fill": molten.lerp(PopPalette.OUTLINE, 0.45), "ow": 4.0},
				{"sd": wide, "fill": molten, "ow": 7.5},
			]
			# 熔裂纹（体表亮黄裂纹 ×3；angry 加长 ×2）
			var crack_len := 1.55 if p_angry else 1.0
			layers5.append({"sd": _box_rot_at(Vector2(-11.0, -8.0), Vector2(5.0 * crack_len, 1.3), 0.6, -0.7),
				"fill": PopPalette.XP, "ow": 0.0})
			layers5.append({"sd": _box_rot_at(Vector2(9.0, 2.0), Vector2(5.6 * crack_len, 1.3), 0.6, 0.5),
				"fill": PopPalette.XP, "ow": 0.0})
			layers5.append({"sd": _box_rot_at(Vector2(-3.0, 14.0), Vector2(4.2 * crack_len, 1.2), 0.6, -0.15),
				"fill": PopPalette.XP, "ow": 0.0})
			if p_angry:
				layers5.append({"sd": _box_rot_at(Vector2(14.0, -10.0), Vector2(3.6, 1.2), 0.6, 0.9),
					"fill": PopPalette.XP, "ow": 0.0})
				layers5.append({"sd": _box_rot_at(Vector2(-8.0, -18.0), Vector2(5.0, 1.8), 0.9, -0.45),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
				layers5.append({"sd": _box_rot_at(Vector2(8.0, -18.0), Vector2(5.0, 1.8), 0.9, 0.45),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			# 斜吊双目 + 宽嘴 + 双獠牙（上翘白牙）
			layers5.append({"sd": _box_rot_at(Vector2(-10.0, -6.0), Vector2(6.2, 2.4), 1.2, -0.38),
				"fill": Color.WHITE, "ow": 0.0})
			layers5.append({"sd": _box_rot_at(Vector2(10.0, -6.0), Vector2(6.2, 2.4), 1.2, 0.38),
				"fill": Color.WHITE, "ow": 0.0})
			layers5.append({"sd": _circle_at(Vector2(-12.0, -4.4), 2.2),
				"fill": PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE, "ow": 0.0})
			layers5.append({"sd": _circle_at(Vector2(12.0, -4.4), 2.2),
				"fill": PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE, "ow": 0.0})
			layers5.append({"sd": _box_at(Vector2(0.0, 10.0), Vector2(11.0, 3.6), 3.4),
				"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers5.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(-8.0, 7.0), Vector2(-4.0, 7.0), Vector2(-6.0, 1.5),
			])), "fill": Color.WHITE, "ow": 0.0})
			layers5.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(4.0, 7.0), Vector2(8.0, 7.0), Vector2(6.0, 1.5),
			])), "fill": Color.WHITE, "ow": 0.0})
			return layers5
		&"boss6":
			# Boss6 古树守卫（翡翠树海专属）：圆润三瓣树冠 + 树干底座 + 双枝桠臂（叶手）+
			# 年轮目（同心环大单眼）（与 boss1/3 剪影互异：冠顶平整圆润 + 侧枝臂 + 树干；
			# angry=年轮瞳转深红 + 枝桠抬刺 + 怒眉）
			var bark := PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.38)
			var leaf := PopPalette.SUCCESS
			var canopy := _multi_circle_min([
				[Vector2(0.0, -8.0), 26.0], [Vector2(-19.0, 2.0), 18.0],
				[Vector2(19.0, 2.0), 18.0], [Vector2(0.0, 10.0), 20.0],
			])
			var branch_l := PackedVector2Array([
				Vector2(-24.0, 4.0), Vector2(-40.0, -12.0), Vector2(-34.0, -8.0), Vector2(-22.0, 10.0),
			])
			var branch_r := PackedVector2Array([
				Vector2(24.0, 4.0), Vector2(34.0, -8.0), Vector2(40.0, -12.0), Vector2(22.0, 10.0),
			])
			var leaf_l := PackedVector2Array([
				Vector2(-42.0, -14.0), Vector2(-34.0, -24.0), Vector2(-32.0, -12.0),
			])
			var leaf_r := PackedVector2Array([
				Vector2(42.0, -14.0), Vector2(32.0, -12.0), Vector2(34.0, -24.0),
			])
			var layers6: Array = [
				{"sd": _poly_sd(branch_l), "fill": bark, "ow": 4.0},
				{"sd": _poly_sd(branch_r), "fill": bark, "ow": 4.0},
				{"sd": _poly_sd(leaf_l), "fill": leaf.lerp(Color.WHITE, 0.25), "ow": 3.0},
				{"sd": _poly_sd(leaf_r), "fill": leaf.lerp(Color.WHITE, 0.25), "ow": 3.0},
				{"sd": _box_at(Vector2(0.0, 34.0), Vector2(8.0, 9.0), 4.0), "fill": bark, "ow": 5.0},
				{"sd": canopy, "fill": leaf, "ow": 7.5},
			]
			# 冠面苔点（浅绿圆点 ×3）
			layers6.append({"sd": _circle_at(Vector2(-18.0, -14.0), 3.4), "fill": leaf.lerp(Color.WHITE, 0.4), "ow": 0.0})
			layers6.append({"sd": _circle_at(Vector2(16.0, -18.0), 2.6), "fill": leaf.lerp(Color.WHITE, 0.4), "ow": 0.0})
			layers6.append({"sd": _circle_at(Vector2(24.0, 2.0), 3.0), "fill": leaf.lerp(Color.WHITE, 0.4), "ow": 0.0})
			# 年轮目：大眼白 + 同心环 + 瞳（angry 瞳转深红 + 怒眉）
			if p_angry:
				layers6.append({"sd": _box_rot_at(Vector2(-10.0, -14.0), Vector2(6.0, 1.9), 1.0, -0.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
				layers6.append({"sd": _box_rot_at(Vector2(10.0, -14.0), Vector2(6.0, 1.9), 1.0, 0.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers6.append({"sd": _circle_at(Vector2(0.0, -6.0), 10.5), "fill": Color.WHITE, "ow": 3.4})
			var ring_col6 := PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE
			layers6.append({"sd": _ring_at(6.2, 1.5), "fill": ring_col6, "ow": 0.0})
			layers6.append({"sd": _circle_at(Vector2(1.2, -4.8), 2.8),
				"fill": PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE, "ow": 0.0})
			# 树洞嘴（椭圆洞）+ angry 张洞
			if p_angry:
				layers6.append({"sd": _box_at(Vector2(0.0, 12.0), Vector2(7.0, 4.5), 4.0),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			else:
				layers6.append({"sd": _box_at(Vector2(0.0, 12.0), Vector2(4.6, 2.0), 2.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			return layers6
		&"boss7":
			# Boss7 九头沼龙（翠毒沼泽专属）：三头簇（中间大头 + 两侧小头）+ 三条长颈 +
			# 沼绿躯体（与 E16 marshmaw 剪影互异：巨口球单头独眼环触手；本型=三头五眼长颈；
			# angry=五瞳转深红 + 中头 crest 立起 + 怒眉）
			var hydra := PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.5)
			var layers7: Array = [
				{"sd": _box_rot_at(Vector2(-21.0, -6.0), Vector2(4.6, 15.0), 3.0, 0.42),
					"fill": hydra.lerp(PopPalette.OUTLINE, 0.25), "ow": 4.0},
				{"sd": _box_rot_at(Vector2(21.0, -6.0), Vector2(4.6, 15.0), 3.0, -0.42),
					"fill": hydra.lerp(PopPalette.OUTLINE, 0.25), "ow": 4.0},
				{"sd": _box_at(Vector2(0.0, 6.0), Vector2(5.5, 15.0), 3.4),
					"fill": hydra.lerp(PopPalette.OUTLINE, 0.25), "ow": 4.0},
				{"sd": _circle_at(Vector2(0.0, 28.0), 16.0), "fill": hydra.lerp(PopPalette.OUTLINE, 0.2), "ow": 6.0},
			]
			# 三头：侧小头（先画，压在中头下）+ 中大头
			layers7.append({"sd": _circle_at(Vector2(-25.0, -14.0), 9.0), "fill": hydra, "ow": 5.0})
			layers7.append({"sd": _circle_at(Vector2(25.0, -14.0), 9.0), "fill": hydra, "ow": 5.0})
			layers7.append({"sd": _circle_at(Vector2(0.0, -20.0), 15.0), "fill": hydra.lerp(Color.WHITE, 0.1), "ow": 6.0})
			if p_angry:
				# 中头冠刺 ×3（angry 立起）
				for i in range(3):
					var cx := -8.0 + 8.0 * float(i)
					layers7.append({"sd": _poly_sd(PackedVector2Array([
						Vector2(cx - 3.0, -32.0), Vector2(cx, -44.0), Vector2(cx + 3.0, -32.0),
					])), "fill": hydra.lerp(PopPalette.OUTLINE, 0.4), "ow": 2.6})
				layers7.append({"sd": _box_rot_at(Vector2(-8.0, -24.0), Vector2(5.0, 1.8), 0.9, -0.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
				layers7.append({"sd": _box_rot_at(Vector2(8.0, -24.0), Vector2(5.0, 1.8), 0.9, 0.4),
					"fill": PopPalette.OUTLINE, "ow": 0.0})
			# 五眼：中头双目 + 侧头各一目（angry 全瞳转深红）+ 中头宽嘴双牙
			var hydra_eye := PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE
			layers7.append({"sd": _circle_at(Vector2(-5.5, -23.0), 4.2), "fill": Color.WHITE, "ow": 1.8})
			layers7.append({"sd": _circle_at(Vector2(5.5, -23.0), 4.2), "fill": Color.WHITE, "ow": 1.8})
			layers7.append({"sd": _circle_at(Vector2(-4.6, -22.0), 1.9), "fill": hydra_eye, "ow": 0.0})
			layers7.append({"sd": _circle_at(Vector2(6.4, -22.0), 1.9), "fill": hydra_eye, "ow": 0.0})
			layers7.append({"sd": _circle_at(Vector2(-27.0, -16.0), 2.8), "fill": Color.WHITE, "ow": 1.4})
			layers7.append({"sd": _circle_at(Vector2(-26.2, -15.2), 1.3), "fill": hydra_eye, "ow": 0.0})
			layers7.append({"sd": _circle_at(Vector2(27.0, -16.0), 2.8), "fill": Color.WHITE, "ow": 1.4})
			layers7.append({"sd": _circle_at(Vector2(27.8, -15.2), 1.3), "fill": hydra_eye, "ow": 0.0})
			layers7.append({"sd": _box_at(Vector2(0.0, -12.0), Vector2(8.0, 3.2), 3.0),
				"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers7.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(-5.0, -15.0), Vector2(-1.8, -15.0), Vector2(-3.4, -10.0),
			])), "fill": Color.WHITE, "ow": 0.0})
			layers7.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(1.8, -15.0), Vector2(5.0, -15.0), Vector2(3.4, -10.0),
			])), "fill": Color.WHITE, "ow": 0.0})
			return layers7
		&"spitter":
			# E7 喷吐者（远程兵）：深红圆球 + 顶生三叶喷口 + 张开的大管嘴 + 斜吊不爽眼
			var leaf_l := PackedVector2Array([
				Vector2(-4.0, -24.0), Vector2(-20.0, -34.0), Vector2(-8.0, -16.0),
			])
			var leaf_r := PackedVector2Array([
				Vector2(4.0, -24.0), Vector2(20.0, -34.0), Vector2(8.0, -16.0),
			])
			var leaf_c := PackedVector2Array([
				Vector2(0.0, -26.0), Vector2(-4.5, -40.0), Vector2(4.5, -40.0),
			])
			return [
				{"sd": _circle_at(Vector2(0.0, 4.0), 25.0), "fill": PopPalette.ENEMY_DEEP, "ow": 6.5},
				{"sd": _poly_sd(leaf_l), "fill": PopPalette.SUCCESS.lerp(PopPalette.ENEMY, 0.25), "ow": 3.0},
				{"sd": _poly_sd(leaf_r), "fill": PopPalette.SUCCESS.lerp(PopPalette.ENEMY, 0.25), "ow": 3.0},
				{"sd": _poly_sd(leaf_c), "fill": PopPalette.SUCCESS, "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 10.0), 11.0), "fill": PopPalette.OUTLINE, "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 8.0), 6.0), "fill": Color(0.16, 0.09, 0.12, 1.0), "ow": 0.0},
				{"sd": _box_rot_at(Vector2(-10.0, -6.0), Vector2(6.4, 1.9), 1.0, -0.38),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(10.0, -6.0), Vector2(6.4, 1.9), 1.0, 0.38),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-12.5, -4.6), 1.7), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(12.5, -4.6), 1.7), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-18.0, 8.0), 3.4), "fill": blush, "ow": 0.0},
				{"sd": _circle_at(Vector2(18.0, 8.0), 3.4), "fill": blush, "ow": 0.0},
			]
		&"imp":
			# E8 恶魔小鬼（紫晶魔域）：葡萄紫圆身 + 双弯角 + 蝙蝠小翼 + 尖尾 + 獠牙坏笑
			var horn_l := PackedVector2Array([
				Vector2(-11.0, -20.0), Vector2(-19.0, -38.0), Vector2(-4.0, -25.0),
			])
			var horn_r := PackedVector2Array([
				Vector2(11.0, -20.0), Vector2(19.0, -38.0), Vector2(4.0, -25.0),
			])
			var wing_l := PackedVector2Array([
				Vector2(-24.0, 2.0), Vector2(-38.0, -8.0), Vector2(-34.0, 12.0), Vector2(-24.0, 12.0),
			])
			var wing_r := PackedVector2Array([
				Vector2(24.0, 2.0), Vector2(38.0, -8.0), Vector2(34.0, 12.0), Vector2(24.0, 12.0),
			])
			var demon := PopPalette.SHOCK.lerp(PopPalette.ENEMY, 0.25)
			return [
				{"sd": _poly_sd(wing_l), "fill": demon.lerp(PopPalette.OUTLINE, 0.35), "ow": 3.0},
				{"sd": _poly_sd(wing_r), "fill": demon.lerp(PopPalette.OUTLINE, 0.35), "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 2.0), 25.0), "fill": demon, "ow": 6.5},
				{"sd": _poly_sd(horn_l), "fill": demon.lerp(PopPalette.OUTLINE, 0.45), "ow": 3.4},
				{"sd": _poly_sd(horn_r), "fill": demon.lerp(PopPalette.OUTLINE, 0.45), "ow": 3.4},
				{"sd": _box_rot_at(Vector2(-9.0, -4.0), Vector2(6.6, 2.2), 1.2, -0.42),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(9.0, -4.0), Vector2(6.6, 2.2), 1.2, 0.42),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-11.2, -2.2), 2.0), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(11.2, -2.2), 2.0), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(-9.0, 10.0), Vector2(9.0, 10.0), Vector2(0.0, 17.0),
				])), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(-5.5, 10.5), Vector2(-2.5, 10.5), Vector2(-4.0, 13.5),
				])), "fill": Color.WHITE, "ow": 0.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(2.5, 10.5), Vector2(5.5, 10.5), Vector2(4.0, 13.5),
				])), "fill": Color.WHITE, "ow": 0.0},
			]
		&"rift":
			# E24 裂隙爆魔（魔域）：暗紫圆身 + 贯体亮裂隙折线 + 独眼 + 环绕碎裂浮块
			#（「裂隙=要闪现了」的剪影语言；读条期引擎侧闪紫收缩）
			var rift_dark := PopPalette.SHOCK.lerp(PopPalette.OUTLINE, 0.52)
			var rift_hot := PopPalette.SHOCK.lerp(Color.WHITE, 0.6)
			var shard_l := PackedVector2Array([
				Vector2(-24.0, -6.0), Vector2(-33.0, -12.0), Vector2(-28.0, 2.0),
			])
			var shard_r := PackedVector2Array([
				Vector2(24.0, 6.0), Vector2(33.0, 2.0), Vector2(27.0, 14.0),
			])
			return [
				{"sd": _poly_sd(shard_l), "fill": rift_dark.lerp(PopPalette.OUTLINE, 0.35), "ow": 2.6},
				{"sd": _poly_sd(shard_r), "fill": rift_dark.lerp(PopPalette.OUTLINE, 0.35), "ow": 2.6},
				{"sd": _circle_at(Vector2(0.0, 2.0), 25.0), "fill": rift_dark, "ow": 6.5},
				{"sd": _box_rot_at(Vector2(-1.0, -13.0), Vector2(9.0, 2.6), 1.0, 0.5),
					"fill": rift_hot, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(1.0, -4.0), Vector2(9.0, 2.6), 1.0, -0.5),
					"fill": rift_hot, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(-1.0, 5.0), Vector2(9.0, 2.4), 1.0, 0.55),
					"fill": rift_hot, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(0.0, 14.0), Vector2(7.5, 2.2), 1.0, -0.4),
					"fill": rift_hot, "ow": 0.0},
				{"sd": _circle_at(Vector2(0.0, -7.0), 7.0), "fill": Color.WHITE, "ow": 2.6},
				{"sd": _circle_at(Vector2(0.0, -6.0), 3.2), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-1.4, -8.0), 1.2), "fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(15.0, -10.0), 3.0), "fill": blush, "ow": 0.0},
			]
		&"frostling":
			# E9 冰霜仔（寒霜冰原）：冰蓝圆身 + 顶部三根冰晶柱 + 眉霜 + 冻僵小嘴
			var spike_l := PackedVector2Array([
				Vector2(-13.0, -18.0), Vector2(-19.0, -36.0), Vector2(-7.0, -22.0),
			])
			var spike_c := PackedVector2Array([
				Vector2(0.0, -22.0), Vector2(0.0, -42.0), Vector2(7.0, -20.0),
			])
			var spike_r := PackedVector2Array([
				Vector2(13.0, -18.0), Vector2(19.0, -36.0), Vector2(7.0, -22.0),
			])
			var ice := PopPalette.PLAYER.lerp(Color.WHITE, 0.45)
			return [
				{"sd": _circle_at(Vector2(0.0, 4.0), 25.0), "fill": ice, "ow": 6.5},
				{"sd": _poly_sd(spike_l), "fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.62), "ow": 3.2},
				{"sd": _poly_sd(spike_c), "fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.78), "ow": 3.2},
				{"sd": _poly_sd(spike_r), "fill": PopPalette.PLAYER.lerp(Color.WHITE, 0.62), "ow": 3.2},
				{"sd": _box_rot_at(Vector2(-10.0, -4.0), Vector2(6.0, 2.6), 1.0, 0.0),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(10.0, -4.0), Vector2(6.0, 2.6), 1.0, 0.0),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-10.0, -2.0), 2.1), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(10.0, -2.0), 2.1), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _box_at(Vector2(0.0, 10.0), Vector2(3.0, 1.4), 1.0), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-17.0, 8.0), 3.0), "fill": Color(1.0, 1.0, 1.0, 0.7), "ow": 0.0},
				{"sd": _circle_at(Vector2(17.0, 8.0), 3.0), "fill": Color(1.0, 1.0, 1.0, 0.7), "ow": 0.0},
			]
		&"woodbird":
			# E10 林间飞雀（翡翠树海）：薄荷绿鸟身 + 黄喙 + 叶形头冠 + 收拢翅 + 圆眼
			var crest := PackedVector2Array([
				Vector2(0.0, -26.0), Vector2(10.0, -40.0), Vector2(-2.0, -36.0),
			])
			var wing := PackedVector2Array([
				Vector2(-8.0, 4.0), Vector2(-26.0, 14.0), Vector2(-10.0, 20.0),
			])
			var beak := PackedVector2Array([
				Vector2(6.0, 4.0), Vector2(22.0, 8.0), Vector2(6.0, 13.0),
			])
			return [
				{"sd": _poly_sd(wing), "fill": PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.3), "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 4.0), 24.0), "fill": PopPalette.SUCCESS, "ow": 6.5},
				{"sd": _poly_sd(crest), "fill": PopPalette.SUCCESS.lerp(PopPalette.XP, 0.35), "ow": 3.0},
				{"sd": _poly_sd(beak), "fill": PopPalette.XP, "ow": 3.0},
				{"sd": _circle_at(Vector2(-4.0, -4.0), 5.4), "fill": Color.WHITE, "ow": 2.0},
				{"sd": _circle_at(Vector2(-3.2, -3.2), 2.4), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(14.0, 10.0), 2.8), "fill": PopPalette.ENEMY.lerp(Color.WHITE, 0.45), "ow": 0.0},
			]
		&"aquasquirt":
			# E11 水泡怪（寒霜冰原·水域）：青蓝水滴身 + 侧鳍 + 顶水花 + 泡泡大眼
			var fin_l := PackedVector2Array([
				Vector2(-22.0, 8.0), Vector2(-36.0, 2.0), Vector2(-24.0, 18.0),
			])
			var fin_r := PackedVector2Array([
				Vector2(22.0, 8.0), Vector2(36.0, 2.0), Vector2(24.0, 18.0),
			])
			var splash := PackedVector2Array([
				Vector2(-6.0, -22.0), Vector2(0.0, -36.0), Vector2(6.0, -22.0),
			])
			var aqua := PopPalette.PLAYER.lerp(PopPalette.SUCCESS, 0.45)
			return [
				{"sd": _poly_sd(fin_l), "fill": aqua.lerp(PopPalette.OUTLINE, 0.3), "ow": 3.0},
				{"sd": _poly_sd(fin_r), "fill": aqua.lerp(PopPalette.OUTLINE, 0.3), "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 4.0), 25.0), "fill": aqua, "ow": 6.5},
				{"sd": _poly_sd(splash), "fill": aqua.lerp(Color.WHITE, 0.4), "ow": 3.0},
				{"sd": _circle_at(Vector2(-9.0, 0.0), 7.0), "fill": Color.WHITE, "ow": 2.2},
				{"sd": _circle_at(Vector2(9.0, 0.0), 7.0), "fill": Color.WHITE, "ow": 2.2},
				{"sd": _circle_at(Vector2(-7.8, 1.2), 3.0), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(10.2, 1.2), 3.0), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-5.0, -12.0), 2.2), "fill": Color(1.0, 1.0, 1.0, 0.8), "ow": 0.0},
			]
		&"bogslime":
			# E12 毒泡史莱姆：深绿半团 + 顶部毒泡 ×3 + 下垂滴液 + 呆滞双点眼
			var blob := PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.42)
			return [
				{"sd": _circle_at(Vector2(0.0, 6.0), 24.0), "fill": blob, "ow": 6.0},
				{"sd": _circle_at(Vector2(-13.0, 20.0), 7.0), "fill": blob, "ow": 4.0},
				{"sd": _circle_at(Vector2(12.0, 21.0), 5.5), "fill": blob, "ow": 4.0},
				{"sd": _circle_at(Vector2(-9.0, -12.0), 5.0), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.5), "ow": 2.4},
				{"sd": _circle_at(Vector2(3.0, -16.0), 6.2), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.5), "ow": 2.4},
				{"sd": _circle_at(Vector2(13.0, -10.0), 3.8), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.5), "ow": 2.4},
				{"sd": _circle_at(Vector2(-7.0, 2.0), 2.4), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(7.0, 2.0), 2.4), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(4.0, -17.0), 2.0), "fill": Color(1.0, 1.0, 1.0, 0.85), "ow": 0.0},
			]
		&"bogspitter":
			# E13 毒沼喷手：沼泽绿喷口怪——大管嘴 + 三叶喷冠 + 滴毒
			var leaf_l2 := PackedVector2Array([
				Vector2(-4.0, -24.0), Vector2(-20.0, -34.0), Vector2(-8.0, -16.0),
			])
			var leaf_r2 := PackedVector2Array([
				Vector2(4.0, -24.0), Vector2(20.0, -34.0), Vector2(8.0, -16.0),
			])
			var leaf_c2 := PackedVector2Array([
				Vector2(0.0, -26.0), Vector2(-4.5, -40.0), Vector2(4.5, -40.0),
			])
			var bog := PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.3)
			return [
				{"sd": _circle_at(Vector2(0.0, 4.0), 25.0), "fill": bog, "ow": 6.5},
				{"sd": _poly_sd(leaf_l2), "fill": PopPalette.SUCCESS.lerp(PopPalette.ENEMY, 0.2), "ow": 3.0},
				{"sd": _poly_sd(leaf_r2), "fill": PopPalette.SUCCESS.lerp(PopPalette.ENEMY, 0.2), "ow": 3.0},
				{"sd": _poly_sd(leaf_c2), "fill": PopPalette.SUCCESS, "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 10.0), 11.0), "fill": PopPalette.OUTLINE, "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 8.0), 6.0), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.55), "ow": 0.0},
				{"sd": _box_rot_at(Vector2(-10.0, -6.0), Vector2(6.4, 1.9), 1.0, -0.38),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(10.0, -6.0), Vector2(6.4, 1.9), 1.0, 0.38),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-12.5, -4.6), 1.7), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(12.5, -4.6), 1.7), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(3.5, 16.5), 2.0), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.5), "ow": 0.0},
			]
		&"boguard":
			# E14 沼泽卫士：泥绿重体 + 正面厚盾板（铆钉×3）+ 盔沿 + 不爽眼系
			var shield_plate := PackedVector2Array([
				Vector2(-16.0, -18.0), Vector2(16.0, -18.0), Vector2(19.0, 16.0), Vector2(-19.0, 16.0),
			])
			var mud := PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.5)
			return [
				{"sd": _circle_at(Vector2(0.0, 2.0), 26.0), "fill": mud, "ow": 6.5},
				{"sd": _poly_sd(shield_plate), "fill": mud.lerp(Color.WHITE, 0.28), "ow": 4.0},
				{"sd": _circle_at(Vector2(-8.0, -8.0), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(8.0, -8.0), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(0.0, 4.0), 2.2), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _box_at(Vector2(0.0, -22.0), Vector2(14.0, 3.0), 1.5),
					"fill": mud.lerp(Color.WHITE, 0.2), "ow": 2.6},
				{"sd": _box_rot_at(Vector2(-11.0, 0.0), Vector2(4.6, 1.7), 0.9, -0.32),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(11.0, 0.0), Vector2(4.6, 1.7), 0.9, 0.32),
					"fill": Color.WHITE, "ow": 0.0},
				{"sd": _circle_at(Vector2(-13.4, 2.4), 1.6), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(13.4, 2.4), 1.6), "fill": PopPalette.OUTLINE, "ow": 0.0},
			]
		&"bogleaper":
			# E15 毒跳蛙：宽嘴蛙身 + 前撑腿 + 大眼顶置 + 喉囊（突击型）
			var leg_l := PackedVector2Array([
				Vector2(-14.0, 12.0), Vector2(-30.0, 26.0), Vector2(-10.0, 22.0),
			])
			var leg_r := PackedVector2Array([
				Vector2(14.0, 12.0), Vector2(30.0, 26.0), Vector2(10.0, 22.0),
			])
			var leap := PopPalette.SUCCESS.lerp(PopPalette.XP, 0.3)
			return [
				{"sd": _poly_sd(leg_l), "fill": leap.lerp(PopPalette.OUTLINE, 0.3), "ow": 3.0},
				{"sd": _poly_sd(leg_r), "fill": leap.lerp(PopPalette.OUTLINE, 0.3), "ow": 3.0},
				{"sd": _circle_at(Vector2(0.0, 6.0), 22.0), "fill": leap, "ow": 6.5},
				{"sd": _circle_at(Vector2(-8.0, -14.0), 5.6), "fill": Color.WHITE, "ow": 2.2},
				{"sd": _circle_at(Vector2(8.0, -14.0), 5.6), "fill": Color.WHITE, "ow": 2.2},
				{"sd": _circle_at(Vector2(-7.2, -12.8), 2.5), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(8.8, -12.8), 2.5), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(-12.0, 8.0), Vector2(12.0, 8.0), Vector2(0.0, 16.0),
				])), "fill": PopPalette.OUTLINE, "ow": 0.0},
				{"sd": _circle_at(Vector2(0.0, 14.0), 3.4), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.5), "ow": 0.0},
			]
		&"marshmaw":
			# E16 沼泽巨口：暗绿巨口球 + 环体触手 ×5 + 独眼 + 尖牙圈（触手坦克）
			var maw := PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.55)
			var layers_m: Array = []
			for i in range(5):
				var ang := -PI * 0.5 + TAU * float(i) / 5.0 + 0.3
				var tip := Vector2(cos(ang), sin(ang)) * 34.0
				var mid := Vector2(cos(ang), sin(ang)) * 20.0
				layers_m.append({"sd": _poly_sd(PackedVector2Array([
					Vector2(mid.x + cos(ang + PI * 0.5) * 5.0, mid.y + sin(ang + PI * 0.5) * 5.0),
					tip,
					Vector2(mid.x - cos(ang + PI * 0.5) * 5.0, mid.y - sin(ang + PI * 0.5) * 5.0),
				])), "fill": maw.lerp(Color.WHITE, 0.18), "ow": 3.0})
			layers_m.append({"sd": _circle_at(Vector2(0.0, 0.0), 26.0), "fill": maw, "ow": 6.5})
			layers_m.append({"sd": _circle_at(Vector2(0.0, -4.0), 14.0), "fill": PopPalette.OUTLINE, "ow": 3.0})
			layers_m.append({"sd": _circle_at(Vector2(0.0, -4.0), 5.5), "fill": PopPalette.XP, "ow": 0.0})
			layers_m.append({"sd": _circle_at(Vector2(0.0, -4.0), 2.4), "fill": PopPalette.OUTLINE, "ow": 0.0})
			for i in range(6):
				var ta := TAU * float(i) / 6.0
				layers_m.append({"sd": _poly_sd(PackedVector2Array([
					Vector2(cos(ta - 0.16) * 13.0, -4.0 + sin(ta - 0.16) * 13.0),
					Vector2(cos(ta) * 16.0, -4.0 + sin(ta) * 16.0),
					Vector2(cos(ta + 0.16) * 13.0, -4.0 + sin(ta + 0.16) * 13.0),
				])), "fill": Color.WHITE, "ow": 0.0})
			return layers_m
		_:
			# grunt（E1 杂兵）：珊瑚圆球 + 好奇眼睛 + 腮红小嘴 + 顶呆毛（气球结剪影）
			return _grunt_face(blush, 26.0)


static func _grunt_face(p_blush: Color, p_r: float) -> Array:
	# E1 杂兵脸（E5 精英复用基底）：球体 + 双好奇眼 + 腮红 + 小嘴 + 呆毛
	return [
		{"sd": _circle_at(Vector2(0.0, -p_r - 3.0), 3.4), "fill": PopPalette.ENEMY, "ow": 4.0},
		{"sd": _circle_at(Vector2.ZERO, p_r), "fill": PopPalette.ENEMY, "ow": 6.5},
		{"sd": _circle_at(Vector2(-8.5, -4.0), 6.0), "fill": Color.WHITE, "ow": 2.6},
		{"sd": _circle_at(Vector2(8.5, -4.0), 6.0), "fill": Color.WHITE, "ow": 2.6},
		{"sd": _circle_at(Vector2(-7.5, -3.0), 2.6), "fill": PopPalette.OUTLINE, "ow": 0.0},
		{"sd": _circle_at(Vector2(9.5, -3.0), 2.6), "fill": PopPalette.OUTLINE, "ow": 0.0},
		{"sd": _circle_at(Vector2(-16.0, 6.0), 3.4), "fill": p_blush, "ow": 0.0},
		{"sd": _circle_at(Vector2(16.0, 6.0), 3.4), "fill": p_blush, "ow": 0.0},
		{"sd": _box_at(Vector2(0.5, 8.0), Vector2(2.4, 1.2), 1.1), "fill": PopPalette.OUTLINE, "ow": 0.0},
	]


static func _volatile_body(p_charged: bool) -> Array:
	# E4 爆虫躯体（三态共享）：球体 + 顶部引信 + 双小脚；charged=深红充能色
	var body_col := PopPalette.ENEMY_DEEP if p_charged else PopPalette.ENEMY
	return [
		{"sd": _box_rot_at(Vector2(2.0, -25.0), Vector2(1.2, 4.5), 0.6, 0.4),
			"fill": PopPalette.OUTLINE, "ow": 0.0},
		{"sd": _circle_at(Vector2(4.5, -28.0), 2.6), "fill": PopPalette.XP, "ow": 1.8},
		{"sd": _circle_at(Vector2.ZERO, 25.0), "fill": body_col, "ow": 6.5},
		{"sd": _circle_at(Vector2(-8.0, 23.0), 3.6), "fill": body_col, "ow": 4.0},
		{"sd": _circle_at(Vector2(8.0, 23.0), 3.6), "fill": body_col, "ow": 4.0},
	]


static func _bastion_armor_layers(p_cracked: bool) -> Array:
	# E3 外甲板（完整/裂纹双态）：深红厚板 + 四铆钉；裂纹态加折线裂缝 + 崩边缺口
	var layers: Array = [
		{"sd": _box_at(Vector2.ZERO, Vector2(23.0, 23.0), 9.0), "fill": PopPalette.ENEMY_DEEP, "ow": 8.0},
		{"sd": _circle_at(Vector2(-15.0, -15.0), 2.8), "fill": PopPalette.PANEL, "ow": 1.4},
		{"sd": _circle_at(Vector2(15.0, -15.0), 2.8), "fill": PopPalette.PANEL, "ow": 1.4},
		{"sd": _circle_at(Vector2(-15.0, 15.0), 2.8), "fill": PopPalette.PANEL, "ow": 1.4},
		{"sd": _circle_at(Vector2(15.0, 15.0), 2.8), "fill": PopPalette.PANEL, "ow": 1.4},
	]
	if p_cracked:
		layers.append({"sd": _box_rot_at(Vector2(-10.0, -4.0), Vector2(9.0, 1.1), 0.4, 0.5),
			"fill": PopPalette.OUTLINE, "ow": 0.0})
		layers.append({"sd": _box_rot_at(Vector2(2.0, 4.0), Vector2(8.0, 1.1), 0.4, -0.7),
			"fill": PopPalette.OUTLINE, "ow": 0.0})
		layers.append({"sd": _box_rot_at(Vector2(8.0, -10.0), Vector2(6.0, 1.1), 0.4, 0.25),
			"fill": PopPalette.OUTLINE, "ow": 0.0})
		layers.append({"sd": _poly_sd(PackedVector2Array([
			Vector2(23.0, -6.0), Vector2(14.0, -2.0), Vector2(23.0, 3.0),
		])), "fill": PopPalette.BG, "ow": 2.0})
	return layers


static func _boss_face(p_body_sd: Callable, p_blush: Color, p_angry: bool) -> Array:
	# Boss1 聚合体脸（普通/二阶段变脸共用装配）：大眼 + 嘴 + 腮红；angry=怒眉红瞳龇牙
	var layers: Array = [{"sd": p_body_sd, "fill": PopPalette.ENEMY, "ow": 8.0}]
	if p_angry:
		layers.append({"sd": _box_rot_at(Vector2(-14.0, -18.0), Vector2(8.0, 2.2), 1.1, -0.5),
			"fill": PopPalette.OUTLINE, "ow": 0.0})
		layers.append({"sd": _box_rot_at(Vector2(14.0, -18.0), Vector2(8.0, 2.2), 1.1, 0.5),
			"fill": PopPalette.OUTLINE, "ow": 0.0})
	layers.append({"sd": _circle_at(Vector2(-13.0, -8.0), 8.6), "fill": Color.WHITE, "ow": 3.6})
	layers.append({"sd": _circle_at(Vector2(13.0, -8.0), 8.6), "fill": Color.WHITE, "ow": 3.6})
	layers.append({"sd": _circle_at(Vector2(-12.0, -7.0), 4.0),
		"fill": PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE, "ow": 0.0})
	layers.append({"sd": _circle_at(Vector2(14.0, -7.0), 4.0),
		"fill": PopPalette.ENEMY_DEEP if p_angry else PopPalette.OUTLINE, "ow": 0.0})
	if p_angry:
		layers.append({"sd": _box_at(Vector2(0.0, 15.0), Vector2(9.0, 5.0), 4.0),
			"fill": PopPalette.OUTLINE, "ow": 0.0})
		layers.append({"sd": _poly_sd(PackedVector2Array([
			Vector2(-6.0, 10.5), Vector2(-2.0, 10.5), Vector2(-4.0, 16.5),
		])), "fill": Color.WHITE, "ow": 0.0})
		layers.append({"sd": _poly_sd(PackedVector2Array([
			Vector2(2.0, 10.5), Vector2(6.0, 10.5), Vector2(4.0, 16.5),
		])), "fill": Color.WHITE, "ow": 0.0})
	else:
		layers.append({"sd": _circle_at(Vector2(0.0, 16.0), 6.0), "fill": PopPalette.OUTLINE, "ow": 0.0})
	layers.append({"sd": _circle_at(Vector2(-24.0, 10.0), 4.6), "fill": p_blush, "ow": 0.0})
	layers.append({"sd": _circle_at(Vector2(24.0, 10.0), 4.6), "fill": p_blush, "ow": 0.0})
	return layers


static func crown() -> ImageTexture:
	# 精英金色皇冠小标（挂件，引擎侧定位头顶）
	var key := "crown"
	return _cached(key, func() -> ImageTexture:
		return _bake_plan_sync(_plan_crown()))


static func star(p_size: int = 44, p_fill: Color = PopPalette.XP) -> ImageTexture:
	# 经验柠檬五角星（经验碎片/精通卡图标）
	var key := "star_%d_%s" % [p_size, p_fill.to_html()]
	return _cached(key, func() -> ImageTexture:
		return _bake_plan_sync(_plan_star(p_size, p_fill)))


static func blast_star() -> ImageTexture:
	# R94 导弹爆五角星（用户点名「明显的金边五角星」）：白热星体 + 粗金边（oc=金）+
	# 外圈深色衬边（亮底暗底都可读）——110px 大口径，GameLoop 顶层渲染
	var key := "blast_star"
	return _cached(key, func() -> ImageTexture:
		var gold := PopPalette.GOLD
		return _render(110, 110, _shade([
			{"sd": _poly_sd(_star_pts(51.0, 23.0)), "fill": PopPalette.INK,
				"ow": 3.0, "oc": PopPalette.INK},
			{"sd": _poly_sd(_star_pts(47.0, 20.5)), "fill": Color(1.0, 0.97, 0.86, 1.0),
				"ow": 9.0, "oc": gold},
			{"sd": _poly_sd(_star_pts(24.0, 10.0)), "fill": Color.WHITE, "ow": 0.0},
		])))


static func spark4(p_size: int = 48, p_fill: Color = Color.WHITE) -> ImageTexture:
	# 四芒细星（夜间R57：感电落雷命中点专用——五角星粗描边圆角化+高速自旋读作「紫球」；
	# 内径 0.16 尖芒 + 细描边保锐利）
	var key := "spark4_%d_%s" % [p_size, p_fill.to_html()]
	return _cached(key, func() -> ImageTexture:
		var outer := float(p_size) * 0.5 - 2.0
		return _render(p_size, p_size, _shade([
			{"sd": _poly_sd(_star_pts(outer, outer * 0.16, -PI * 0.5, 4)), "fill": p_fill, "ow": outer * 0.10},
		])))


static func shadow_ellipse(p_w: int = 64, p_h: int = 20) -> ImageTexture:
	# 柔边椭圆底影（E5 精英悬浮 / Boss 底影；深藏青低透明，引擎侧只做缩放）
	var key := "shadow_%d_%d" % [p_w, p_h]
	return _cached(key, func() -> ImageTexture:
		var img := Image.create(p_w, p_h, false, Image.FORMAT_RGBA8)
		var cx := float(p_w) * 0.5
		var cy := float(p_h) * 0.5
		for y in range(p_h):
			for x in range(p_w):
				var d := Vector2((float(x) + 0.5 - cx) / cx, (float(y) + 0.5 - cy) / cy).length()
				var a := clampf(1.0 - d, 0.0, 1.0)
				img.set_pixel(x, y, Color(PopPalette.OUTLINE.r, PopPalette.OUTLINE.g,
					PopPalette.OUTLINE.b, 0.30 * a * a))
		return ImageTexture.create_from_image(img))


static func cloud(p_w: int = 190, p_h: int = 110) -> ImageTexture:
	# 大圆/胶囊云（世界基调：淡云蓝白上的低对比云；引擎侧 self_modulate 控制透明度）
	var key := "cloud_%d_%d" % [p_w, p_h]
	return _cached(key, func() -> ImageTexture:
		var body := _multi_circle_min([
			[Vector2(-p_w * 0.26, p_h * 0.12), p_h * 0.3],
			[Vector2(0.0, -p_h * 0.08), p_h * 0.4],
			[Vector2(p_w * 0.26, p_h * 0.12), p_h * 0.3],
		])
		return _render(p_w, p_h, _shade([{"sd": body, "fill": Color.WHITE, "ow": 0.0}])))


static func soft_dot(p_size: int = 64) -> ImageTexture:
	# 径向柔边白点（远层大气泡/粒子贴图）
	var key := "soft_dot_%d" % p_size
	return _cached(key, func() -> ImageTexture:
		var img := Image.create(p_size, p_size, false, Image.FORMAT_RGBA8)
		var c := float(p_size) * 0.5
		for y in range(p_size):
			for x in range(p_size):
				var t := clampf(1.0 - Vector2(float(x) + 0.5 - c, float(y) + 0.5 - c).length() / c, 0.0, 1.0)
				img.set_pixel(x, y, Color(1.0, 1.0, 1.0, t * t))
		return ImageTexture.create_from_image(img))


static func confetti_piece(p_kind: int) -> ImageTexture:
	# 彩纸屑（0=小矩形 1=圆点；单色消费方——当前唯一消费 elemental_fx_layer 电花碎屑固定单色且 α 已过 _qa；多色使用须先过 R229 四分档量化，R262b L7 防断批陷阱）。
	# 圆点用细描边（bead 厚描边在小画布上会反超本体——多色糖粒观感优先）
	var key := "confetti_%d" % p_kind
	return _cached(key, func() -> ImageTexture:
		if p_kind == 0:
			return _render(14, 20, _shade([
				{"sd": _box_at(Vector2.ZERO, Vector2(6.0, 9.0), 2.5), "fill": Color.WHITE, "ow": 0.0},
			]))
		return _render(24, 24, _shade([
			{"sd": _circle_at(Vector2.ZERO, 10.0), "fill": Color.WHITE, "ow": 2.2},
		])))


static func type_icon(p_kind: int, p_pool: int) -> ImageTexture:
	# 选卡类型圆章：白圆章 + 藏青描边，内嵌类别形（ADD 菱 / MULT 三角 / LOCAL 圆角方 /
	# MECH 六边 / ELEM 圆环 / MASTERY 金星 / RELIC 葡萄钻 / FALLBACK 灰菱 / WEAPON 小火箭 /
	# SUBLIME 红环菱——R246 升华卡红品质独占）
	var key := "type_icon_%d_%d" % [p_kind, p_pool]
	return _cached(key, func() -> ImageTexture:
		var layers: Array = [
			{"sd": _circle_at(Vector2.ZERO, 26.0), "fill": PopPalette.PANEL, "ow": 5.0},
		]
		var ink := PopPalette.OUTLINE
		match p_kind:
			1:                                    # TRAIT：按 PoolClass 分形
				match p_pool:
					0: layers.append({"sd": _poly_sd(_regular_pts(4, 13.5)), "fill": PopPalette.SUCCESS, "ow": 0.0})
					1: layers.append({"sd": _poly_sd(_regular_pts(3, 14.5)), "fill": PopPalette.ENEMY, "ow": 0.0})
					2: layers.append({"sd": _box_at(Vector2.ZERO, Vector2(10.5, 10.5), 4.5), "fill": ink, "ow": 0.0})
					3: layers.append({"sd": _poly_sd(_regular_pts(6, 14.0)), "fill": PopPalette.PLAYER, "ow": 0.0})
					_: layers.append({"sd": _ring_at(9.0, 4.6), "fill": PopPalette.SHOCK, "ow": 0.0})
			0: layers.append({"sd": _poly_sd(_star_pts(14.0, 6.4)), "fill": PopPalette.GOLD, "ow": 0.0})   # MASTERY
			2: layers.append({"sd": _poly_sd(_regular_pts(4, 13.5, 0.0)), "fill": PopPalette.SHOCK, "ow": 0.0})  # RELIC
			4:                                     # WEAPON：小火箭（新武器卡，玩家蓝）
				layers.append({"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -14.0), Vector2(8.0, 8.0), Vector2(0.0, 3.0), Vector2(-8.0, 8.0),
				])), "fill": PopPalette.PLAYER, "ow": 0.0})
			6:                                     # R246 SUBLIME：升华卡红圆章——红环 + 红菱
				#（红环菱形；勿重蹈 R185 kind5 无分支落灰菱形前科——kind 6 与
				 # CardKind.SUBLIME 对位，cards 泳道枚举第 7 位）
				layers.append({"sd": _ring_at(18.0, 4.0), "fill": PopPalette.RARITY_SUBLIME, "ow": 0.0})
				layers.append({"sd": _poly_sd(_regular_pts(4, 11.0, 0.0)), "fill": PopPalette.RARITY_SUBLIME, "ow": 0.0})
			_: layers.append({"sd": _poly_sd(_regular_pts(4, 13.5)), "fill": PopPalette.INK_SOFT, "ow": 0.0})  # FALLBACK
		return _render(64, 64, _shade(layers)))


static func ring_tex(p_fill: Color, p_size: int = 32, p_thickness: float = 4.5) -> ImageTexture:
	# 圆环（Boss 相位空心点 / ELEM 章）
	var key := "ring_%s_%d_%.1f" % [p_fill.to_html(), p_size, p_thickness]
	return _cached(key, func() -> ImageTexture:
		return _bake_plan_sync(_plan_ring_tex(p_fill, p_size, p_thickness)))


static func flame_bit() -> ImageTexture:
	# 点燃小火苗（敌人顶部上飘火星/元素 DOT 火星共用）：橙红锥形火苗 + 亮黄内芯
	#（取色 = 表内 ENEMY→XP lerp 派生橙；小尺寸薄描边——confetti 同口径，防描边反超本体）
	var key := "flame_bit"
	return _cached(key, func() -> ImageTexture:
		var orange := PopPalette.ENEMY.lerp(PopPalette.XP, 0.55)
		var pts := PackedVector2Array([
			Vector2(0.0, -10.0), Vector2(5.5, 3.0), Vector2(0.0, 9.0), Vector2(-5.5, 3.0),
		])
		var pts_inner := PackedVector2Array([
			Vector2(0.0, -4.0), Vector2(2.6, 3.0), Vector2(0.0, 6.5), Vector2(-2.6, 3.0),
		])
		return _render(20, 26, _shade([
			{"sd": _poly_sd(pts), "fill": orange, "ow": 2.6},
			{"sd": _poly_sd(pts_inner), "fill": PopPalette.XP, "ow": 0.0},
		])))


static func tracer_tex(p_body: Color = PopPalette.INK) -> ImageTexture:
	# 加特林曳光弹条（R19 用户反馈「手枪和加特林表现没啥不一样」）：横向曳光——
	# 画布 56×12，朝右（弹体按速度方向旋转，高射速下成线束）。
	# R70 深色重做（用户反馈「加黑一点，看的很不清楚」）：R69 版白亮芯曳光在晴空
	# 亮底美术下对比不足——改藏青弹体（中轴微亮塑形）+ 头部白热段（方向读感）+
	# 尾部渐隐；深色在亮底/暗底两头都可读。
	# R208（用户反馈「加特林选了元素没变对应色」）：p_body 弹体基色参数化（缺省
	# 藏青不变）——元素附魔时传元素表色（缓存键带色，同色零重绘）。
	var key := "tracer_tex_%s" % p_body.to_html()
	return _cached(key, func() -> ImageTexture:
		var w := 56
		var h := 12
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		var mid := float(h - 1) * 0.5
		var body := p_body                         # 弹体基色（元素附魔=元素表色）
		for x in range(w):
			var t := float(x) / float(w - 1)             # 0 头 → 1 尾（渐隐）
			for y in range(h):
				var core := 1.0 - absf(float(y) - mid) / mid   # 1 中轴 → 0 边缘
				var col := body.lerp(Color(0.45, 0.5, 0.72), 0.55 * core)
				if t < 0.14:
					# 弹头白热段（航向读感；头 14% 混向白）
					col = col.lerp(Color.WHITE, (0.14 - t) / 0.14 * 0.85)
				var a := (0.62 + 0.38 * core) * pow(1.0 - t, 0.5)
				img.set_pixel(x, y, Color(col.r, col.g, col.b, clampf(a, 0.0, 1.0)))
		return ImageTexture.create_from_image(img))


static func boomerang_tex(p_fill: Color = PopPalette.GOLD, p_quality: int = -1) -> ImageTexture:
	# G4 回旋刃（W10）弹体：金色新月刃——外圆挖偏心内圆的月牙，外缘白热刃口、
	# 藏青描边（晴空亮底可读）；tick 高速自旋下成金色旋轮
	# R241 ②（用户反馈「回旋刃颜色（元素染色）有问题」）：p_fill 刃体基色参数化
	# （R208 加特林曳光同款）——元素附魔时传元素表色（缓存键带色，同色零重绘），
	# KIN 缺省=金色原观感不变。
	# R267 视觉刀 §2.4：元素染色 → 水晶月牙（CrystalBladeFactory 烘焙形态——对应
	# 元素透明刀水晶质感，反馈 B；缓存键含 quality=低特效降级接 §2.5-4）；KIN 金
	# 缺省走原配方逐位不动（§2.2 豁免——projectile_base KIN 传 GOLD 恒落原路径，
	# 旧键 "boomerang_tex_%s" 结构保持）。
	if not CrystalBladeFactory.is_identity_fill(p_fill):
		var q := CrystalBladeFactory.live_fx_quality() if p_quality < 0 \
			else clampi(p_quality, 0, 2)
		return CrystalBladeFactory.crystal_tex(&"boomerang", p_fill, false, q)
	var key := "boomerang_tex_%s" % p_fill.to_html()
	return _cached(key, func() -> ImageTexture:
		var w := 44
		var h := 44
		var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
		var outer_c := Vector2(18.0, 22.0)          # 外圆
		var inner_c := Vector2(13.0, 22.0)          # 偏心内圆（右挖月牙）
		var fill := p_fill
		for x in range(w):
			for y in range(h):
				var p := Vector2(float(x), float(y))
				var sd := maxf(p.distance_to(outer_c) - 15.0,
					-(p.distance_to(inner_c) - 13.5))
				if sd > 0.0:
					continue                          # 画布外
				var col := fill.lerp(fill.darkened(0.45), clampf(-sd / 5.0, 0.0, 1.0))
				if sd > -1.3:
					col = PopPalette.INK.lerp(col, 0.25)   # 藏青描边
				elif sd < -10.5:
					col = col.lerp(Color.WHITE, clampf((-sd - 10.5) / 3.5, 0.0, 1.0) * 0.7)
				img.set_pixel(x, y, col)
		return ImageTexture.create_from_image(img))


static func missile_tex(p_fill: Color = Color(0.78, 0.84, 0.95)) -> ImageTexture:
	# 微型导弹/集束火箭弹体（R13 用户反馈「给个导弹建模」）：灰蓝弹体 + 橙色弹头 +
	# 尾鳍 + 底部尾焰（画布 22×30，朝上——弹体飞行时按速度方向旋转）
	# 簇2 c2-①（R211 收口报告 :128 遗留 #3 收口）：弹体基色参数化（R208 tracer_tex/
	# 二cm boomerang_tex 同款）——元素附魔传元素表色（缓存键带色，同色零重绘）；
	# 缺省=原浅灰蓝保 KIN 原观感（不可用 PopPalette.INK 深藏青，否则全 KIN 导弹骤变深色）。
	# 旧 "missile_tex" 无色键退役（无预烤消费方，首战惰性重烤一次，量级同既有首烤）。
	var key := "missile_tex_%s" % p_fill.to_html()
	return _cached(key, func() -> ImageTexture:
		var body_col := p_fill
		var nose_col := Color(1.0, 0.6, 0.25)
		var fin_col := Color(0.5, 0.58, 0.75)
		var body := PackedVector2Array([
			Vector2(-4.5, -6.0), Vector2(4.5, -6.0), Vector2(4.5, 8.0), Vector2(-4.5, 8.0),
		])
		var nose := PackedVector2Array([
			Vector2(0.0, -13.0), Vector2(4.5, -6.0), Vector2(-4.5, -6.0),
		])
		var fin_l := PackedVector2Array([
			Vector2(-4.5, 3.0), Vector2(-9.0, 10.0), Vector2(-4.5, 9.0),
		])
		var fin_r := PackedVector2Array([
			Vector2(4.5, 3.0), Vector2(9.0, 10.0), Vector2(4.5, 9.0),
		])
		return _render(22, 30, _shade([
			{"sd": _poly_sd(fin_l), "fill": fin_col, "ow": 1.6},
			{"sd": _poly_sd(fin_r), "fill": fin_col, "ow": 1.6},
			{"sd": _poly_sd(body), "fill": body_col, "ow": 2.2},
			{"sd": _poly_sd(nose), "fill": nose_col, "ow": 2.0},
			{"sd": _circle_at(Vector2(0.0, 12.5), 3.2), "fill": PopPalette.XP, "ow": 0.0},
		])))


static func sub_beam_color() -> Color:
	# R187 W4 副激光「第三谱系束色」：主束=玩家蓝谱系、折射残迹退役——副束取电紫谱系
	#（SHOCK 提亮派生；激光组 laser_beam 副束 tint 消费同源，保证图标与实况束色一致）
	return PopPalette.SHOCK.lerp(Color.WHITE, 0.25)


static func mirror_bead(p_fill: Color, p_size: int = 64) -> ImageTexture:
	# R187 镜面弹体（W5 万镜回廊）：冰青珠体 + 银白镜像描边（双层描边=「镜中像」读感；
	# 与本体弹珠的厚单描边区分——镜面弹体镜像描边验收口径）
	var key := "mirror_bead_%s_%d" % [p_fill.to_html(), p_size]
	return _cached(key, func() -> ImageTexture:
		var r := float(p_size) * 0.5 - 10.0
		var ice := PopPalette.PLAYER.lerp(Color.WHITE, 0.62)
		var body_fill := ice if p_fill == PopPalette.PLAYER else p_fill.lerp(ice, 0.5)
		return _render(p_size, p_size, _shade([
			{"sd": _circle_at(Vector2.ZERO, r + 3.2), "fill": Color(0.86, 0.93, 1.0, 0.95), "ow": 0.0},
			{"sd": _circle_at(Vector2.ZERO, r), "fill": body_fill, "ow": 0.0},
			{"sd": _ring_at(r * 0.66, 1.6), "fill": Color(1.0, 1.0, 1.0, 0.55), "ow": 0.0},
			{"sd": _circle_at(Vector2(-r * 0.32, -r * 0.36), r * 0.26),
				"fill": Color(1.0, 1.0, 1.0, 0.95), "ow": 0.0},
		])))


static func gold_bead(p_size: int = 64) -> ImageTexture:
	# R187 W1 黄金弹（TH_BANK_SHOT 反弹 ≥12 升格）：金体 + 白热高光 + 深金描边
	#（金色弹染验收口径；与普通玩家蓝珠/镜面珠三向互异）
	var key := "gold_bead_%d" % p_size
	return _cached(key, func() -> ImageTexture:
		var r := float(p_size) * 0.5 - 9.0
		return _render(p_size, p_size, _shade([
			{"sd": _circle_at(Vector2.ZERO, r), "fill": PopPalette.GOLD, "ow": 9.0,
				"oc": PopPalette.GOLD.lerp(PopPalette.OUTLINE, 0.45)},
			{"sd": _circle_at(Vector2(-r * 0.34, -r * 0.38), r * 0.3),
				"fill": Color(1.0, 1.0, 1.0, 0.95), "ow": 0.0},
		])))


static func ice_shard() -> ImageTexture:
	# 结霜小晶体（菱形冰渣）：淡冰蓝菱形 + 白高光 + 藏青描边（贴纸风统一）
	var key := "ice_shard"
	return _cached(key, func() -> ImageTexture:
		var ice := PopPalette.PLAYER.lerp(Color.WHITE, 0.62)           # 派生淡冰蓝
		var pts := PackedVector2Array([
			Vector2(0.0, -11.0), Vector2(7.0, 0.0), Vector2(0.0, 11.0), Vector2(-7.0, 0.0),
		])
		return _render(26, 26, _shade([
			{"sd": _poly_sd(pts), "fill": ice, "ow": 3.2},
			{"sd": _circle_at(Vector2(-1.8, -3.0), 1.8), "fill": Color.WHITE, "ow": 0.0},
		])))


static func shield_bubble() -> ImageTexture:
	# 格挡力场泡（A3 §4.4 MEC_SHIELD 表现层）：半透青蓝圆 + 亮描边环 + 高光点。
	# 贴图环基准半径 24px（Player.SHIELD_RING_R 换算口径）。
	var key := "shield_bubble"
	return _cached(key, func() -> ImageTexture:
		var cyan := PopPalette.PLAYER.lerp(Color.WHITE, 0.18)
		var bubble_fill := Color(cyan.r, cyan.g, cyan.b, 0.14)
		var ring_col := Color(cyan.r, cyan.g, cyan.b, 0.78)
		return _render(64, 64, _shade([
			{"sd": _circle_at(Vector2.ZERO, 24.0), "fill": bubble_fill, "ow": 0.0},
			{"sd": _ring_at(24.0, 3.6), "fill": ring_col, "ow": 0.0},
			{"sd": _circle_at(Vector2(-9.0, -10.0), 3.2), "fill": Color(1.0, 1.0, 1.0, 0.85), "ow": 0.0},
			{"sd": _circle_at(Vector2(-3.0, -15.0), 1.9), "fill": Color(1.0, 1.0, 1.0, 0.65), "ow": 0.0},
		])))


static func weapon_icon(p_id: StringName) -> ImageTexture:
	# 武器库图标（HUD 构筑面板 + 设定图共用）：10 把武器各一枚贴纸风程序化图形，
	# 56px 画布、玩家蓝填充 + 藏青描边 + 白高光，剪影差异承载辨识度。
	var key := "weapon_icon_%s" % p_id
	return _cached(key, func() -> ImageTexture:
		# R243 三新武器图标委托（§7.1/§8 裁定：委托各武器脚本 static func
		# weapon_icon_tex——置于 match 之前：脚本未交付 → null → 自然落 `_:` 四角星
		# 占位臂，不崩；非新武器 id 本函数恒 null 零波及）
		var delegated := _delegate_weapon_icon(p_id, false)
		if delegated != null:
			return delegated
		return _render(56, 56, _shade(_weapon_icon_layers(p_id))))


static func _weapon_icon_layers(p_id: StringName) -> Array:
	# weapon_icon 的兜底图层：非委托的武器 id 与委托未交付的 id 走这里
	var blue := PopPalette.PLAYER
	var deep := blue.lerp(PopPalette.OUTLINE, 0.32)
	var white := Color(1.0, 1.0, 1.0, 0.9)
	var layers: Array = []
	match String(p_id):
		"W1_pistol":                      # 手枪：L 形枪身 + 握把
			layers = [
				{"sd": _box_at(Vector2(2.0, -7.0), Vector2(17.0, 5.5), 2.5), "fill": blue, "ow": 3.2},
				{"sd": _box_at(Vector2(-6.0, 6.0), Vector2(5.0, 9.0), 2.0), "fill": deep, "ow": 3.0},
				{"sd": _circle_at(Vector2(16.0, -7.0), 2.2), "fill": white, "ow": 0.0},
			]
		"W2_gatling":                     # 加特林：三管 + 供弹鼓
			layers = [
				{"sd": _box_at(Vector2(-2.0, 4.0), Vector2(9.0, 7.0), 3.0), "fill": deep, "ow": 3.0},
				{"sd": _box_at(Vector2(10.0, -6.0), Vector2(11.0, 2.6), 1.3), "fill": blue, "ow": 2.8},
				{"sd": _box_at(Vector2(10.0, 0.0), Vector2(11.0, 2.6), 1.3), "fill": blue, "ow": 2.8},
				{"sd": _box_at(Vector2(10.0, 6.0), Vector2(11.0, 2.6), 1.3), "fill": blue, "ow": 2.8},
			]
		"W3_shotgun":                     # 霰弹：宽双管 + 枪托
			layers = [
				{"sd": _box_at(Vector2(-8.0, 5.0), Vector2(6.0, 7.0), 2.0), "fill": deep, "ow": 3.0},
				{"sd": _box_at(Vector2(7.0, -4.0), Vector2(15.0, 3.4), 1.7), "fill": blue, "ow": 2.8},
				{"sd": _box_at(Vector2(7.0, 4.0), Vector2(15.0, 3.4), 1.7), "fill": blue, "ow": 2.8},
			]
		"W4_pulse_beam":                  # 脉冲光束：发射器 + 主束条 + 裂片副束（细束第三谱系色）
			var sub := sub_beam_color()
			layers = [
				{"sd": _box_at(Vector2(-9.0, 0.0), Vector2(6.0, 8.0), 3.0), "fill": deep, "ow": 3.0},
				# R187 副激光分束视觉：两道细束斜出（±14°，细/短/第三谱系紫）压在主束下层
				{"sd": _box_rot_at(Vector2(10.0, -7.5), Vector2(11.0, 1.1), 0.8, -0.24),
					"fill": sub, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(10.0, 7.5), Vector2(11.0, 1.1), 0.8, 0.24),
					"fill": sub, "ow": 0.0},
				{"sd": _box_at(Vector2(8.0, 0.0), Vector2(17.0, 3.2), 1.6), "fill": blue, "ow": 2.6},
				{"sd": _circle_at(Vector2(22.0, 0.0), 2.6), "fill": white, "ow": 0.0},
			]
		"W5_prism":
			# R187 万镜回廊重绘（用户原话「棱镜图标改为一个棱形镜子」；文案禁「折射/
			# 分光」同口径——图标亦退役折射双线）：菱形镜框（藏青厚框）+ 冰青镜面
			# （银白/冰青读感，禁金色调性——与 R183 金染僚机区分）+ 斜向镜面高光
			# + 右侧映出的小镜影（镜面军团的「映照」语义；与 9 武器像素互异）
			var mirror_frame := PackedVector2Array([
				Vector2(-2.0, -19.0), Vector2(13.0, -4.0), Vector2(-2.0, 11.0), Vector2(-17.0, -4.0),
			])
			var mirror_glass := PackedVector2Array([
				Vector2(-2.0, -13.0), Vector2(7.0, -4.0), Vector2(-2.0, 5.0), Vector2(-11.0, -4.0),
			])
			var mirror_ghost := PackedVector2Array([
				Vector2(9.0, -9.0), Vector2(15.0, -3.0), Vector2(9.0, 3.0), Vector2(3.0, -3.0),
			])
			var ice := PopPalette.PLAYER.lerp(Color.WHITE, 0.62)
			layers = [
				{"sd": _poly_sd(mirror_ghost), "fill": ice.lerp(Color.WHITE, 0.4), "ow": 2.2},
				{"sd": _poly_sd(mirror_frame), "fill": PopPalette.PLAYER.lerp(PopPalette.OUTLINE, 0.5), "ow": 3.0},
				{"sd": _poly_sd(mirror_glass), "fill": ice, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(-4.0, -6.0), Vector2(4.6, 1.1), 0.8, -0.78),
					"fill": Color(1.0, 1.0, 1.0, 0.92), "ow": 0.0},
				{"sd": _circle_at(Vector2(-2.0, -4.0), 1.8), "fill": white, "ow": 0.0},
			]
		"W6_micro_missile":
			# R35 火箭筒化身（用户点名「导弹的悬浮的是火箭筒」）+ R184「W6/W7 图标太像」：
			# 轻型细长单管 + 管口一枚细长自导导弹（小弹体 + 上下小尾翼），冷色钢蓝轻盈读感；
			# 与 W7 靠三轴区分——轮廓（细单管 vs 粗管+弹舱）/ 弹头数（1 vs 3）/ 配色（钢蓝 vs 橙红）
			var steel := PopPalette.PLAYER.lerp(Color.WHITE, 0.30)
			var steel_deep := PopPalette.PLAYER.lerp(PopPalette.OUTLINE, 0.45)
			var pale := PopPalette.PLAYER.lerp(Color.WHITE, 0.58)
			# _box_at 口径 = 半宽；管身水平（+X = 化身朝向口径，旋转后枪口对弹道）
			layers = [
				# 肩托（管尾，轻量窄条）
				{"sd": _box_at(Vector2(-12.8, 4.2), Vector2(2.4, 4.6), 1.6), "fill": steel_deep, "ow": 2.4},
				# 握把（管下垂直）
				{"sd": _box_at(Vector2(-1.5, 8.8), Vector2(1.9, 4.4), 1.4), "fill": steel_deep, "ow": 2.4},
				# 发射管（细长单管，水平指 +X）
				{"sd": _box_at(Vector2(0.5, 1.0), Vector2(10.5, 2.3), 2.4), "fill": steel, "ow": 2.8},  # R187 尺寸差：细长轻管再收一档
				# 管口（深色细箍）
				{"sd": _box_at(Vector2(11.8, 1.0), Vector2(1.7, 3.4), 1.2), "fill": steel_deep, "ow": 2.2},
				# 导弹小尾翼（上下各一片后掠三角，压在弹体下层）
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(17.6, -0.4), Vector2(14.2, -3.6), Vector2(14.2, -0.4),
				])), "fill": steel_deep, "ow": 2.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(17.6, 2.4), Vector2(14.2, 5.6), Vector2(14.2, 2.4),
				])), "fill": steel_deep, "ow": 2.0},
				# 细长导弹弹体（管口仅一枚，浅钢蓝）
				{"sd": _box_at(Vector2(17.6, 1.0), Vector2(4.2, 1.6), 1.5), "fill": pale, "ow": 2.0},
				# 尖锥弹头（饱和蓝点缀）
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(21.4, -0.9), Vector2(24.8, 1.0), Vector2(21.4, 2.9),
				])), "fill": PopPalette.PLAYER, "ow": 2.0},
				# 观瞄小窗（管身上方白点）
				{"sd": _circle_at(Vector2(-4.5, -3.2), 1.7), "fill": white, "ow": 0.0},
			]
		"W7_cluster_rocket":
			# R35 火箭筒化身 + R184「W6/W7 图标太像」：重型粗管 + 顶部弹舱（双装填孔）
			# + 管口三枚粗短集束弹头品字成组，暖色橙红厚重读感——与 W6 三轴区分
			var warm := PopPalette.ENEMY.lerp(PopPalette.XP, 0.45)
			var warm_deep := PopPalette.ENEMY.lerp(PopPalette.OUTLINE, 0.40)
			var hot := PopPalette.XP.lerp(PopPalette.ENEMY, 0.25)
			layers = [
				# 肩托（加厚，重火力读感）
				{"sd": _box_at(Vector2(-14.0, 3.0), Vector2(2.8, 6.0), 1.8), "fill": warm_deep, "ow": 2.4},
				# 握把（加粗）
				{"sd": _box_at(Vector2(-2.0, 11.6), Vector2(2.4, 4.8), 1.6), "fill": warm_deep, "ow": 2.4},
				# 顶部弹舱（集束备弹 + 双装填孔白点）
				{"sd": _box_at(Vector2(-6.5, -6.6), Vector2(4.6, 2.8), 1.6), "fill": warm_deep, "ow": 2.2},
				{"sd": _circle_at(Vector2(-9.0, -6.6), 1.1), "fill": white, "ow": 0.0},
				{"sd": _circle_at(Vector2(-4.0, -6.6), 1.1), "fill": white, "ow": 0.0},
				# 发射管（重型粗管，水平指 +X）
				{"sd": _box_at(Vector2(-0.5, 1.0), Vector2(13.5, 5.0), 2.4), "fill": warm, "ow": 3.0},  # R187 尺寸差：粗管再放一档（W6/W7 大小区分强化）
				# 管口（深色加粗箍）
				{"sd": _box_at(Vector2(11.3, 1.0), Vector2(2.2, 5.6), 1.4), "fill": warm_deep, "ow": 2.4},
				# 三枚粗短集束弹头（品字成组：上/下珊瑚红短弹）
				{"sd": _box_at(Vector2(15.2, -4.6), Vector2(3.4, 2.2), 1.7), "fill": PopPalette.ENEMY, "ow": 2.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(17.7, -6.2), Vector2(21.2, -4.6), Vector2(17.7, -3.0),
				])), "fill": hot, "ow": 2.0},
				{"sd": _box_at(Vector2(15.2, 6.6), Vector2(3.4, 2.2), 1.7), "fill": PopPalette.ENEMY, "ow": 2.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(17.7, 5.0), Vector2(21.2, 6.6), Vector2(17.7, 8.2),
				])), "fill": hot, "ow": 2.0},
				# 中轴主弹（橙红粗弹体 + 金橙钝锥）
				{"sd": _box_at(Vector2(16.0, 1.0), Vector2(3.9, 2.7), 2.0), "fill": warm, "ow": 2.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(18.8, -1.7), Vector2(22.6, 1.0), Vector2(18.8, 3.7),
				])), "fill": hot, "ow": 2.0},
			]
		"W8_orbit_field":
			# R243 图标重绘（§2.4）：环绕力场 → 近战·天狼刀——蓝狼头弯刀（刀身沿 +X=
			# 化身朝向口径，W8 非刃白名单不走 +90° 补偿）：蓝刃身 + 藏青狼首护手
			# （双耳剪影）+ 白獠牙高光；缓存键不变
			var wolf_blade := PackedVector2Array([
				Vector2(21.0, -0.5), Vector2(12.0, -5.0), Vector2(2.0, -6.5),
				Vector2(-7.5, -5.5), Vector2(-7.5, -1.5), Vector2(4.0, -2.0), Vector2(14.5, 1.0),
			])
			var wolf_head := PackedVector2Array([
				Vector2(-6.5, -1.0), Vector2(-10.0, -4.5), Vector2(-12.0, -9.0),
				Vector2(-14.0, -4.0), Vector2(-16.5, -7.5), Vector2(-17.5, -1.5),
				Vector2(-14.5, 3.5), Vector2(-10.0, 2.5),
			])
			layers = [
				{"sd": _box_at(Vector2(-21.5, 0.0), Vector2(3.2, 2.0), 1.6), "fill": deep, "ow": 2.4},
				{"sd": _poly_sd(wolf_head), "fill": deep, "ow": 2.6},
				{"sd": _poly_sd(wolf_blade), "fill": blue, "ow": 2.6},
				# 白獠牙（狼首下颌两枚小尖牙）
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(-8.2, 1.6), Vector2(-9.6, 4.6), Vector2(-10.4, 1.8),
				])), "fill": white, "ow": 0.0},
				# 刃口白高光（上缘细条）
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(17.5, -1.2), Vector2(10.0, -4.4), Vector2(2.0, -5.6),
					Vector2(-5.0, -4.6), Vector2(-5.0, -3.4), Vector2(2.5, -4.4), Vector2(11.0, -3.0),
				])), "fill": Color(1.0, 1.0, 1.0, 0.75), "ow": 0.0},
			]
		"W9_arc_slash":
			# R243 图标重绘（§2.1）：周期挥斩 → 法器·旋风刀——青绿弯月弯刀
			#（深弯月弧刃 _poly_sd + 白刃口高光；画布朝上 -Y 与刃白名单 +90° 补偿同式；
			# 缓存键不变）
			var teal := Color(0.35, 0.92, 0.55)
			var teal_deep := teal.lerp(PopPalette.OUTLINE, 0.35)
			var saber_moon := PackedVector2Array([
				Vector2(5.5, -20.0), Vector2(11.5, -12.0), Vector2(13.0, -3.0),
				Vector2(11.0, 5.0), Vector2(6.5, 11.5), Vector2(3.0, 8.5),
				Vector2(5.2, 1.0), Vector2(5.8, -8.0), Vector2(2.8, -14.5),
			])
			layers = [
				{"sd": _poly_sd(saber_moon), "fill": teal, "ow": 2.6},
				# 白刃口（内缘细弧）
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(4.6, -15.0), Vector2(6.6, -7.5), Vector2(6.2, 2.0),
					Vector2(4.8, 1.4), Vector2(5.2, -7.5), Vector2(3.8, -13.5),
				])), "fill": Color(1.0, 1.0, 1.0, 0.85), "ow": 0.0},
				{"sd": _box_at(Vector2(1.0, 12.5), Vector2(6.5, 1.7), 1.2), "fill": teal_deep, "ow": 2.4},
				{"sd": _box_at(Vector2(1.0, 17.5), Vector2(1.7, 5.0), 1.2), "fill": teal_deep, "ow": 2.4},
			]
		"W11_spirit_sword":
			# R243 占位骨架（w2 交付 weapon_icon_tex 后经委托臂自动接管——委托在
			# match 之前，本臂仅脚本未交付期兜底）：银蓝竖剑剪影（画布朝上 -Y）
			var silver := blue.lerp(Color.WHITE, 0.55)
			layers = [
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -22.0), Vector2(3.5, -14.0), Vector2(-3.5, -14.0),
				])), "fill": blue, "ow": 2.4},
				{"sd": _box_at(Vector2(0.0, -4.5), Vector2(2.0, 9.5), 1.4), "fill": silver, "ow": 2.4},
				{"sd": _box_at(Vector2(0.0, 5.5), Vector2(6.5, 1.8), 1.2), "fill": deep, "ow": 2.2},
				{"sd": _box_at(Vector2(0.0, 11.5), Vector2(1.6, 4.8), 1.2), "fill": deep, "ow": 2.2},
				{"sd": _circle_at(Vector2(0.0, 17.5), 2.0), "fill": white, "ow": 0.0},
			]
		"W12_ground_axe":
			# R243 占位骨架（同上——w2 委托接管）：掷斧剪影（竖柄 + 顶部弧刃，岩金）
			var axe_steel := blue.lerp(PopPalette.XP, 0.35)
			layers = [
				{"sd": _box_at(Vector2(0.0, 4.0), Vector2(1.8, 13.0), 1.2), "fill": deep, "ow": 2.4},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(1.0, -18.0), Vector2(14.0, -14.0), Vector2(16.0, -5.0),
					Vector2(9.0, -2.5), Vector2(1.5, -7.0),
				])), "fill": axe_steel, "ow": 2.6},
				{"sd": _circle_at(Vector2(12.5, -9.0), 1.8), "fill": white, "ow": 0.0},
				{"sd": _circle_at(Vector2(0.0, -18.5), 2.0), "fill": PopPalette.XP, "ow": 2.2},
			]
		"W13_great_sword":
			# R243 占位骨架（同上——w2 委托接管）：黑金巨剑剪影（宽刃 + 金刃口 + 十字护手）
			var dark_steel := Color(0.16, 0.15, 0.2)
			var gold_edge := Color(0.95, 0.78, 0.35)
			layers = [
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -22.0), Vector2(5.5, -16.0), Vector2(-5.5, -16.0),
				])), "fill": dark_steel, "ow": 2.6},
				{"sd": _box_at(Vector2(0.0, -5.5), Vector2(4.2, 10.5), 1.6), "fill": dark_steel, "ow": 2.6},
				{"sd": _box_at(Vector2(0.0, -5.5), Vector2(1.1, 10.0), 0.8), "fill": gold_edge, "ow": 0.0},
				{"sd": _box_at(Vector2(0.0, 3.8), Vector2(8.5, 1.9), 1.2), "fill": gold_edge, "ow": 2.2},
				{"sd": _box_at(Vector2(0.0, 10.5), Vector2(1.7, 5.5), 1.2), "fill": deep, "ow": 2.2},
			]
		"W10_boomerang":                 # G4 回旋刃：金色新月刃 + 外圈旋转轨迹环 + 刃口白高光
			var gold_i := PopPalette.GOLD
			layers = [
				# R267 视觉刀：水晶外壳层（金月牙同形外扩半透——c′ 防混搭特征层；
				# 经本 match 臂换装非 boomerang_tex 复用——§2.4〔v3〕钉死路径）
				{"sd": _poly_sd(CrystalBladeFactory.expand_poly(PackedVector2Array([
					Vector2(0.4, -12.6), Vector2(5.4, -10.0), Vector2(8.8, -5.5), Vector2(10.0, 0.0),
					Vector2(8.8, 5.5), Vector2(5.4, 10.0), Vector2(0.4, 12.6),
					Vector2(-3.7, 10.6), Vector2(0.6, 8.4), Vector2(3.5, 4.7), Vector2(4.5, 0.0),
					Vector2(3.5, -4.7), Vector2(0.6, -8.4), Vector2(-3.7, -10.6),
				]), CrystalBladeFactory.ICON_SHELL_EXPAND)),
					"fill": CrystalBladeFactory.icon_shell_color(gold_i), "ow": 0.0},
				{"sd": _ring_at(21.0, 1.8), "fill": Color(gold_i.r, gold_i.g, gold_i.b, 0.4), "ow": 0.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.4, -12.6), Vector2(5.4, -10.0), Vector2(8.8, -5.5), Vector2(10.0, 0.0),
					Vector2(8.8, 5.5), Vector2(5.4, 10.0), Vector2(0.4, 12.6),
					Vector2(-3.7, 10.6), Vector2(0.6, 8.4), Vector2(3.5, 4.7), Vector2(4.5, 0.0),
					Vector2(3.5, -4.7), Vector2(0.6, -8.4), Vector2(-3.7, -10.6),
				])), "fill": gold_i, "ow": 2.8},
				{"sd": _circle_at(Vector2(9.0, -8.5), 2.2), "fill": white, "ow": 0.0},
			]
			CrystalBladeFactory.note_icon_built(&"W10_boomerang")   # R267 c′ 机制标记
		_:                                # 兜底：四角星
			layers = [
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -16.0), Vector2(4.5, -4.5), Vector2(16.0, 0.0),
					Vector2(4.5, 4.5), Vector2(0.0, 16.0), Vector2(-4.5, 4.5),
					Vector2(-16.0, 0.0), Vector2(-4.5, -4.5),
				])), "fill": blue, "ow": 3.0},
			]
	return layers


static func weapon_icon_t2(p_id: StringName) -> ImageTexture:
	# R243 质变变体入口（§7.1 缓存键机制 <id>_t2）：委托臂同式（p_transcended=true 传各
	# 武器脚本 static func）；W8/W9/W11/W12/W13 五武器均已注册委托（W8/W9 为 R243 评审
	# 修复批补登——质变化身图标此前恒回落基图）。未委托成功的 id 回落基图——缓存键已
	# 分立，后续波次只补本 builder 对应 case 即换质变贴图，消费侧
	#（weapon_orbit_avatars 按 transcended 选键）零改动。
	var key := "weapon_icon_%s_t2" % String(p_id)
	return _cached(key, func() -> ImageTexture:
		var delegated := _delegate_weapon_icon(p_id, true)
		if delegated != null:
			return delegated
		return weapon_icon(p_id))


# R252D P4：委托臂双缓存（第 3 轮复核中采纳的升级——轮 2 原稿只缓存扫描段，但扫描后
# script.call 仍重生成程序化贴图数十 ms，且 _cached 只兜 weapon_icon/_t2 两个包装键、
# 直调口完全绕开）。①_delegate_has_tex：script path → 是否有 weapon_icon_tex 静态方法
#（消每次 load+get_script_method_list 扫描段）；②_delegate_tex："<id>|<transcended>" →
# 成品 ImageTexture（含 null 值——未委托 id/委托返非贴图也入缓存，防反复探测）；
# 直调与包装口（weapon_icon_t2 经 _cached）双路径均命中成品缓存，第二次调用 ≤1ms。
# 跨局贴图不失效（程序化贴图确定性）。
static var _delegate_has_tex: Dictionary = {}
static var _delegate_tex: Dictionary = {}


static func _delegate_weapon_icon(p_id: StringName, p_transcended: bool) -> ImageTexture:
	# R243 委托臂：load 守卫调各武器脚本 static func weapon_icon_tex(p_transcended)。
	# 脚本未交付（文件不存在 / 无该静态方法 / 返回非贴图）→ null（调用方回落占位/基图，
	# 不崩）。W13 无独立脚本（cleave 分支在 OrbitWeapon 内——设计 §1.3 行为载体表）→
	# 委托 orbit_weapon.gd 的同名静态口。
	# R243 评审修复：has_static_method 在 Godot 4.3 GDScript 不存在（Invalid call 运行时
	# 错 → 本函数恒中止返 null → W11/W12/W13 图标恒落占位骨架、_t2 恒=基图）。改扫
	# get_script_method_list()（探针实证该 API 列出 static func；Object.has_method 只查
	# 实例方法面，对 GDScript 资源不适用）。
	# R252D P4-②：入口先查成品缓存（含 null），命中直返——修前基线直调热调 25.5ms
	#（程序化贴图重生成），M3「直调第二次 ≤1ms」由本缓存达成。
	var cache_key := "%s|%s" % [String(p_id), p_transcended]
	if _delegate_tex.has(cache_key):
		var cached: Variant = _delegate_tex[cache_key]
		return cached as ImageTexture
	var path := _delegate_icon_path(p_id)
	if path == "" or not ResourceLoader.exists(path):
		_delegate_tex[cache_key] = null
		return null
	var script: GDScript = load(path)
	if script == null:
		_delegate_tex[cache_key] = null
		return null
	var has_tex := false
	# R252D P4-①：扫描段按 path 缓存（get_script_method_list 全表扫不便宜）
	if _delegate_has_tex.has(path):
		has_tex = bool(_delegate_has_tex[path])
	else:
		for m in script.get_script_method_list():
			if m is Dictionary and String(m.get("name", "")) == "weapon_icon_tex":
				has_tex = true
				break
		_delegate_has_tex[path] = has_tex
	if not has_tex:
		_delegate_tex[cache_key] = null
		return null
	var tex: Variant = script.call("weapon_icon_tex", p_transcended)
	var result := tex as ImageTexture
	_delegate_tex[cache_key] = result        # 含 null（委托返非贴图同入缓存防重探测）
	return result


static func _delegate_icon_path(p_id: StringName) -> String:
	# 委托臂脚本路径（未委托的 id → ""）
	var paths := {
		"W8_orbit_field": "res://scripts/combat/weapon/melee/orbit_field.gd",
		"W9_arc_slash": "res://scripts/combat/weapon/melee/arc_slash.gd",
		"W11_spirit_sword": "res://scripts/combat/weapon/melee/flying_sword_weapon.gd",
		"W12_ground_axe": "res://scripts/combat/weapon/melee/ground_axe_weapon.gd",
		"W13_great_sword": "res://scripts/combat/weapon/melee/orbit_weapon.gd",
	}
	var path: String = paths.get(String(p_id), "")
	return path


static func _script_has(p_script: GDScript, p_method: String) -> bool:
	# get_script_method_list 能列出 static func（Object.has_method 对 GDScript 资源不适用）
	for m in p_script.get_script_method_list():
		if m is Dictionary and String(m.get("name", "")) == p_method:
			return true
	return false


static func skill_icon(p_id: StringName) -> ImageTexture:
	# 角色技能图标（HUD 技能键 + 角色选人卡，2026-08-31 用户反馈「技能好歹画个对应的
	# 图标」）：10 角色各一枚贴纸风程序化图形，64px 画布——剪影 + 主题色承载辨识度
	#（哨兵=盾徽蓝 / 薇拉=爆发箭橙 / 磐=践踏波棕红 / 岚=瞬步残影青 / 零=时锶紫 /
	# 莽=毒爆绿 / 薇拉博士=毒云绿蓝 / 诺亚=僚机环蓝 / 枢=自定义星金 / 伊可=双菱镜紫）
	# R198（二aw-5）：fission/echo 专属两 case 补齐——此前两者落 `_:` 通用星；
	# `_:` 默认分支保留（防未来新角色裸奔）。fission 无技能（no_skill 契约），其图标
	# 仅消费于选人卡 skill_ico；echo 图标 HUD 技能键自动生效（同函数同缓存键）。
	# R246：medic/vortex/reaper 三新角色（_channels.md R247 渠道扩充）逐角色补齐
	#（照二aw-5 口径——医疗十字 / 漩涡奇点 / 镰刃），主题色随角色视觉锚
	#（medic 白绿 / vortex 深紫蓝 / reaper 暗红）。
	var key := "skill_icon_%s" % String(p_id)
	return _cached(key, func() -> ImageTexture:
		return _bake_plan_sync(_plan_skill_icon(p_id)))


static func _skill_icon_layers(p_id: StringName) -> Array:
	# skill_icon 的图层装配（普通函数体内的 match，无解析器歧义）
	var blue := PopPalette.PLAYER
	var deep := blue.lerp(PopPalette.OUTLINE, 0.32)
	var white := Color(1.0, 1.0, 1.0, 0.92)
	var layers: Array = []
	match String(p_id):
		"sentinel":                      # 紧急护盾：盾徽 + 中央十字高光
			var shield_pts := PackedVector2Array([
				Vector2(0.0, -20.0), Vector2(15.0, -14.0), Vector2(15.0, 2.0),
				Vector2(0.0, 20.0), Vector2(-15.0, 2.0), Vector2(-15.0, -14.0),
			])
			layers = [
				{"sd": _poly_sd(shield_pts), "fill": blue, "ow": 4.0},
				{"sd": _box_at(Vector2(0.0, -3.0), Vector2(3.0, 9.0), 1.6), "fill": white, "ow": 0.0},
				{"sd": _box_at(Vector2(0.0, -3.0), Vector2(9.0, 3.0), 1.6), "fill": white, "ow": 0.0},
			]
		"veles":                          # 过载咆哮：双上箭爆发
			layers = [
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -22.0), Vector2(13.0, -6.0), Vector2(6.0, -6.0),
					Vector2(6.0, 4.0), Vector2(-6.0, 4.0), Vector2(-6.0, -6.0),
				])), "fill": PopPalette.ENEMY.lerp(PopPalette.XP, 0.5), "ow": 3.6},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -6.0), Vector2(12.0, 8.0), Vector2(5.0, 8.0),
					Vector2(5.0, 17.0), Vector2(-5.0, 17.0), Vector2(-5.0, 8.0),
				])), "fill": PopPalette.XP, "ow": 3.2},
			]
		"bulwark":                        # 震荡践踏：下压拳 + 双冲击环
			layers = [
				{"sd": _box_at(Vector2(0.0, -12.0), Vector2(11.0, 7.0), 4.0),
					"fill": PopPalette.ENEMY_DEEP, "ow": 3.4},
				{"sd": _box_at(Vector2(0.0, -1.0), Vector2(5.0, 6.0), 2.0), "fill": deep, "ow": 2.6},
				{"sd": _ring_at(14.0, 3.4), "fill": PopPalette.ENEMY.lerp(Color.WHITE, 0.3), "ow": 0.0},
				{"sd": _ring_at(21.0, 2.6), "fill": PopPalette.ENEMY.lerp(Color.WHITE, 0.5), "ow": 0.0},
			]
		"ranger":                         # 影袭瞬步：斜向残影三连
			for i in range(3):
				var fade := 1.0 - 0.28 * float(i)
				var xoff := -13.0 + 11.0 * float(i)
				layers.append({"sd": _poly_sd(PackedVector2Array([
					Vector2(xoff - 4.0, -18.0 + 4.0 * float(i)),
					Vector2(xoff + 7.0, -4.0 + 2.0 * float(i)),
					Vector2(xoff - 1.0, -2.0 + 2.0 * float(i)),
					Vector2(xoff + 4.0, 18.0 - 2.0 * float(i)),
					Vector2(xoff - 7.0, 2.0 - 2.0 * float(i)),
					Vector2(xoff + 1.0, 0.0 - 2.0 * float(i)),
				])), "fill": Color(blue.r * fade, blue.g * fade + 0.12 * float(i),
					blue.b, 1.0).lerp(Color.WHITE, 0.12 * float(i)), "ow": 2.4})
		"zero":                           # 时滞力场：表盘 + 指针 + 外环
			layers = [
				{"sd": _ring_at(21.0, 2.8), "fill": PopPalette.SHOCK.lerp(Color.WHITE, 0.35), "ow": 0.0},
				{"sd": _circle_at(Vector2.ZERO, 16.0), "fill": PopPalette.SHOCK.lerp(Color.WHITE, 0.18), "ow": 3.4},
				{"sd": _box_rot_at(Vector2(3.5, -3.5), Vector2(2.2, 9.0), 1.0, -0.7),
					"fill": white, "ow": 0.0},
				{"sd": _box_rot_at(Vector2(6.0, 2.0), Vector2(2.0, 6.0), 1.0, 1.2),
					"fill": white, "ow": 0.0},
				{"sd": _circle_at(Vector2.ZERO, 2.4), "fill": white, "ow": 0.0},
			]
		"mank":                           # 毒沼绽放：毒液迸爆滴 + 气泡
			var blob := PackedVector2Array([
				Vector2(0.0, -18.0), Vector2(9.0, -6.0), Vector2(13.0, 6.0),
				Vector2(4.0, 17.0), Vector2(-6.0, 14.0), Vector2(-12.0, 3.0), Vector2(-7.0, -8.0),
			])
			layers = [
				{"sd": _poly_sd(blob), "fill": PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.25), "ow": 3.6},
				{"sd": _circle_at(Vector2(-4.0, -5.0), 3.0), "fill": Color(1.0, 1.0, 1.0, 0.75), "ow": 0.0},
				{"sd": _circle_at(Vector2(14.0, -12.0), 3.4), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.4), "ow": 1.6},
				{"sd": _circle_at(Vector2(-15.0, -9.0), 2.4), "fill": PopPalette.SUCCESS.lerp(Color.WHITE, 0.4), "ow": 1.4},
			]
		"vera":                           # 毒云领域：药剂云团 + 下落毒滴
			layers = [
				{"sd": _multi_circle_min([
					[Vector2(-12.0, -8.0), 9.0], [Vector2(0.0, -13.0), 11.0],
					[Vector2(12.0, -7.0), 9.0], [Vector2(0.0, -4.0), 10.0],
				]), "fill": PopPalette.SUCCESS.lerp(PopPalette.PLAYER, 0.3), "ow": 3.4},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, 2.0), Vector2(5.0, 10.0), Vector2(0.0, 18.0), Vector2(-5.0, 10.0),
				])), "fill": PopPalette.SUCCESS.lerp(PopPalette.OUTLINE, 0.2), "ow": 2.6},
			]
		"noah":                           # 召唤僚机：核心 + 双小机环绕
			layers = [
				{"sd": _ring_at(17.0, 2.4), "fill": blue.lerp(Color.WHITE, 0.4), "ow": 0.0},
				{"sd": _circle_at(Vector2.ZERO, 8.0), "fill": blue, "ow": 3.0},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(0.0, -26.0), Vector2(5.0, -18.0), Vector2(0.0, -20.0), Vector2(-5.0, -18.0),
				])), "fill": deep, "ow": 2.4},
				{"sd": _poly_sd(PackedVector2Array([
					Vector2(22.6, 13.0), Vector2(27.0, 20.5), Vector2(21.8, 19.0), Vector2(18.0, 20.5),
				])), "fill": deep, "ow": 2.4},
				{"sd": _circle_at(Vector2(0.0, 0.0), 2.4), "fill": white, "ow": 0.0},
			]
		"fission":                        # R198（二aw-5）初始武装自定义：中央星（PLAYER×GOLD 混色）+ 底部两条槽位短杠——「开局武器任选」读感
			layers = [
				{"sd": _box_at(Vector2(-13.0, 17.0), Vector2(5.0, 1.8), 0.9),
					"fill": PopPalette.GOLD, "ow": 1.6},
				{"sd": _box_at(Vector2(13.0, 17.0), Vector2(5.0, 1.8), 0.9),
					"fill": PopPalette.GOLD, "ow": 1.6},
				{"sd": _poly_sd(_star_pts(14.0, 6.2)),
					"fill": PopPalette.PLAYER.lerp(PopPalette.GOLD, 0.5), "ow": 3.0},
				{"sd": _circle_at(Vector2(-4.0, -4.0), 2.2), "fill": white, "ow": 0.0},
			]
		"echo":                           # R198（二aw-5）双生回响：镜像双菱镜 + 中央连线——「随机双武装」镜像读感（PLAYER×SHOCK 混色）
			var echo_col := PopPalette.PLAYER.lerp(PopPalette.SHOCK, 0.5)
			var echo_deep := echo_col.lerp(PopPalette.OUTLINE, 0.35)   # 镜像深色（像 vs 本体）
			var gem_l := PackedVector2Array([
				Vector2(-19.0, -13.0), Vector2(-8.0, 0.0), Vector2(-19.0, 13.0), Vector2(-30.0, 0.0),
			])
			var gem_r := PackedVector2Array([
				Vector2(19.0, -13.0), Vector2(30.0, 0.0), Vector2(19.0, 13.0), Vector2(8.0, 0.0),
			])
			layers = [
				{"sd": _box_at(Vector2.ZERO, Vector2(6.0, 1.6), 0.8),
					"fill": echo_col, "ow": 0.0},
				{"sd": _poly_sd(gem_l), "fill": echo_col, "ow": 3.0},
				{"sd": _poly_sd(gem_r), "fill": echo_deep, "ow": 3.0},
				{"sd": _circle_at(Vector2.ZERO, 2.4), "fill": white, "ow": 0.0},
			]
		"medic":                          # R246 战地医师·苏·应急修复：医疗十字（白绿）
		                                  # ——单笔十字多边形（双条叠加描边会切穿交点）
			var medic_col := PopPalette.SUCCESS.lerp(Color.WHITE, 0.18)
			var cross_pts := PackedVector2Array([
				Vector2(-7.0, -24.0), Vector2(7.0, -24.0), Vector2(7.0, -7.0),
				Vector2(24.0, -7.0), Vector2(24.0, 7.0), Vector2(7.0, 7.0),
				Vector2(7.0, 24.0), Vector2(-7.0, 24.0), Vector2(-7.0, 7.0),
				Vector2(-24.0, 7.0), Vector2(-24.0, -7.0), Vector2(-7.0, -7.0),
			])
			layers = [
				{"sd": _poly_sd(cross_pts), "fill": medic_col, "ow": 3.4},
				{"sd": _circle_at(Vector2(-7.0, -13.0), 2.4), "fill": white, "ow": 0.0},
			]
		"vortex":                        # R246 坍缩者·汐·奇点坍缩：外环 + 三向内卷涡臂
		                                  # + 深色奇点核（深紫蓝）——「牵引聚拢」读感
			var vt_core := PopPalette.SHOCK.lerp(PopPalette.OUTLINE, 0.3)
			layers = [
				{"sd": _ring_at(21.0, 2.6), "fill": PopPalette.SHOCK.lerp(Color.WHITE, 0.3), "ow": 0.0},
			]
			for i in range(3):
				var ang := -PI * 0.5 + TAU * float(i) / 3.0
				var mid := Vector2(cos(ang), sin(ang)) * 13.0
				layers.append({"sd": _box_rot_at(mid, Vector2(9.0, 3.2), 1.5,
					ang + PI * 0.38),
					"fill": PopPalette.SHOCK.lerp(Color.WHITE, 0.1 * float(i)), "ow": 2.4})
			layers.append({"sd": _circle_at(Vector2.ZERO, 7.0), "fill": vt_core, "ow": 2.6})
			layers.append({"sd": _circle_at(Vector2.ZERO, 2.2), "fill": white, "ow": 0.0})
		"reaper":                        # R246 处刑者·刈·处决时刻：弯月镰刃 + 短柄（暗红）
			var reaper_col := PopPalette.ENEMY.lerp(PopPalette.OUTLINE, 0.25)
			var blade_pts := PackedVector2Array([
				Vector2(14.0, -15.0), Vector2(0.0, -21.0), Vector2(-16.0, -14.0),
				Vector2(-21.0, 2.0), Vector2(-13.0, -8.0), Vector2(-1.0, -14.0),
				Vector2(9.0, -11.0),
			])
			layers = [
				{"sd": _box_rot_at(Vector2(-14.0, 12.0), Vector2(2.2, 13.0), 1.1, -0.6),
					"fill": deep, "ow": 2.6},
				{"sd": _poly_sd(blade_pts), "fill": reaper_col, "ow": 3.0},
				{"sd": _circle_at(Vector2(-10.0, -16.0), 2.2), "fill": white, "ow": 0.0},
			]
		_:
			layers = [
				{"sd": _poly_sd(_star_pts(16.0, 7.0)), "fill": blue, "ow": 3.0},
			]
	return layers


static func ui_glyph(p_kind: int) -> ImageTexture:
	# 暂停按钮贴纸图标（白底圆角方 + 藏青描边 + 藏青图形）：0=⏸ 双竖条 / 1=▶ 三角
	var key := "ui_glyph_%d" % p_kind
	return _cached(key, func() -> ImageTexture:
		var layers: Array = [
			{"sd": _box_at(Vector2.ZERO, Vector2(26.0, 26.0), 14.0), "fill": PopPalette.PANEL, "ow": 5.0},
		]
		if p_kind == 0:
			layers.append({"sd": _box_at(Vector2(-8.0, 0.0), Vector2(4.5, 12.0), 2.0),
				"fill": PopPalette.OUTLINE, "ow": 0.0})
			layers.append({"sd": _box_at(Vector2(8.0, 0.0), Vector2(4.5, 12.0), 2.0),
				"fill": PopPalette.OUTLINE, "ow": 0.0})
		else:
			layers.append({"sd": _poly_sd(PackedVector2Array([
				Vector2(-7.0, -13.0), Vector2(14.0, 0.0), Vector2(-7.0, 13.0),
			])), "fill": PopPalette.OUTLINE, "ow": 0.0})
		return _render(64, 64, _shade(layers)))


static func ui_lock() -> ImageTexture:
	# R196 UI 字形贴纸（apk_menu_no_icons 定案：emoji 字面量禁入 UI 字符串——Android
	# 系统字体链缺 SMP emoji 字形只出字不出图）：挂锁 = 锁梁环段（下半被锁体覆写）+
	# 锁体圆角方 + 锁孔（孔/柄 PANEL 白，体 OUTLINE 藏青）。64×64 惰性缓存
	#（R188 红线：Boot 后一次性生成 + 静态缓存，运行期零重生成零分配）。
	var key := "ui_lock"
	return _cached(key, func() -> ImageTexture:
		var layers: Array = [
			{"sd": _ring_at_c(Vector2(0.0, -7.0), 6.4, 2.4), "fill": PopPalette.OUTLINE, "ow": 0.0},
			{"sd": _box_at(Vector2(0.0, 5.0), Vector2(10.5, 8.0), 3.5),
				"fill": PopPalette.OUTLINE, "ow": 0.0},
			{"sd": _circle_at(Vector2(0.0, 3.5), 2.3), "fill": PopPalette.PANEL, "ow": 0.0},
			{"sd": _box_at(Vector2(0.0, 8.5), Vector2(1.2, 3.2), 1.2),
				"fill": PopPalette.PANEL, "ow": 0.0},
		]
		return _render(64, 64, _shade(layers)))


static func ui_gem() -> ImageTexture:
	# R196 UI 字形贴纸：裂变结晶 = 切面菱形（上部台面亮带 + 左上白高光）。大厅「养成」
	# /角色「解锁」/养成「升级」按钮 icon（Button.icon 原生排版），替代结晶 emoji 字面量。
	var key := "ui_gem"
	return _cached(key, func() -> ImageTexture:
		var gem := PackedVector2Array([
			Vector2(-13.0, -4.0), Vector2(-7.0, -12.0), Vector2(7.0, -12.0),
			Vector2(13.0, -4.0), Vector2(0.0, 14.0),
		])
		var table := PackedVector2Array([
			Vector2(-13.0, -4.0), Vector2(-7.0, -12.0), Vector2(7.0, -12.0),
			Vector2(13.0, -4.0),
		])
		var layers: Array = [
			{"sd": _poly_sd(gem), "fill": PopPalette.XP, "ow": 3.5},
			{"sd": _poly_sd(table), "fill": PopPalette.XP.lightened(0.28), "ow": 0.0},
			{"sd": _circle_at(Vector2(-4.0, -7.0), 2.0), "fill": Color(1.0, 1.0, 1.0, 0.95),
				"ow": 0.0},
		]
		return _render(64, 64, _shade(layers)))


static func stardust_icon() -> ImageTexture:
	# R263 UI 字形贴纸：星尘 = 四芒星（暖金 PopPalette.GOLD + 左上白高光，与 ui_gem
	# 蓝结晶切面菱形双色区分——双轨局外货币不可混）。大厅养成面板星尘行 icon。
	var key := "ui_stardust"
	return _cached(key, func() -> ImageTexture:
		var star := PackedVector2Array([
			Vector2(0.0, -15.0), Vector2(3.4, -3.4), Vector2(15.0, 0.0), Vector2(3.4, 3.4),
			Vector2(0.0, 15.0), Vector2(-3.4, 3.4), Vector2(-15.0, 0.0), Vector2(-3.4, -3.4),
		])
		var layers: Array = [
			{"sd": _poly_sd(star), "fill": PopPalette.GOLD, "ow": 3.2},
			{"sd": _circle_at(Vector2(-4.0, -5.0), 1.8), "fill": Color(1.0, 1.0, 1.0, 0.95),
				"ow": 0.0},
		]
		return _render(64, 64, _shade(layers)))


static func ui_trophy() -> ImageTexture:
	# R196 UI 字形贴纸：奖杯 = 杯体五边 + 双耳环（画在杯体下层，内弧被覆写）+ 杯颈 +
	# 深色底座。成就位/成就 toast 视觉锚，替代奖杯 emoji 字面量。
	var key := "ui_trophy"
	return _cached(key, func() -> ImageTexture:
		var cup := PackedVector2Array([
			Vector2(-10.0, -14.0), Vector2(10.0, -14.0), Vector2(8.0, 2.0),
			Vector2(0.0, 7.0), Vector2(-8.0, 2.0),
		])
		var layers: Array = [
			{"sd": _ring_at_c(Vector2(-13.0, -8.0), 4.2, 2.0), "fill": PopPalette.XP, "ow": 2.5},
			{"sd": _ring_at_c(Vector2(13.0, -8.0), 4.2, 2.0), "fill": PopPalette.XP, "ow": 2.5},
			{"sd": _poly_sd(cup), "fill": PopPalette.XP, "ow": 3.5},
			{"sd": _box_at(Vector2(0.0, 11.0), Vector2(2.5, 3.5), 1.5),
				"fill": PopPalette.XP, "ow": 2.5},
			{"sd": _box_at(Vector2(0.0, 17.0), Vector2(8.0, 2.5), 2.0),
				"fill": PopPalette.OUTLINE, "ow": 0.0},
		]
		return _render(64, 64, _shade(layers)))


# ── 贴图计划（M2-D3）──────────────────────────────────────────────
# 取计划只定键、尺寸、图层；焙 = _bake_plan_sync（同步，惰性入口的 builder）或 bake_submit（后台）。
static func _bake_plan_sync(p_plan: Dictionary) -> ImageTexture:
	if bool(p_plan[&"keep"]):
		return _render_keep(int(p_plan[&"w"]), int(p_plan[&"h"]), _shade(p_plan[&"layers"]),
			String(p_plan[&"key"]))
	return _render(int(p_plan[&"w"]), int(p_plan[&"h"]), _shade(p_plan[&"layers"]))


static func _plan_enemy_tex(p_kind: StringName, p_angry: bool) -> Dictionary:
	# keep = 二cv#8 帧率：烤图 Image 留 _img_cache 旁缓存，闪白变体免 GPU 回读
	var canvas := 96 if String(p_kind).begins_with("boss") else 64
	return {&"key": "enemy_%s_%s" % [String(p_kind), str(p_angry)], &"w": canvas, &"h": canvas,
		&"layers": _enemy_layers(p_kind, p_angry), &"keep": true, &"owner": null}


static func _plan_bead(p_fill: Color, p_size: int, p_highlight: bool) -> Dictionary:
	var r := float(p_size) * 0.5 - 9.0
	var layers: Array = [
		{"sd": _circle_at(Vector2.ZERO, r), "fill": p_fill, "ow": 9.0},
	]
	if p_highlight:
		layers.append({"sd": _circle_at(Vector2(-r * 0.34, -r * 0.38), r * 0.3),
			"fill": Color(1.0, 1.0, 1.0, 0.95), "ow": 0.0})
	return {&"key": "bead_%s_%d_%s" % [p_fill.to_html(), p_size, str(p_highlight)],
		&"w": p_size, &"h": p_size, &"layers": layers, &"keep": false, &"owner": null}


static func _plan_star(p_size: int, p_fill: Color) -> Dictionary:
	var outer := float(p_size) * 0.5 - 5.0
	return {&"key": "star_%d_%s" % [p_size, p_fill.to_html()], &"w": p_size, &"h": p_size,
		&"layers": [{"sd": _poly_sd(_star_pts(outer, outer * 0.46)), "fill": p_fill, "ow": outer * 0.3}],
		&"keep": false, &"owner": null}


static func _plan_crown() -> Dictionary:
	var pts := PackedVector2Array([
		Vector2(-15.0, 11.0), Vector2(-15.0, -3.0), Vector2(-7.5, 4.0), Vector2(0.0, -10.0),
		Vector2(7.5, 4.0), Vector2(15.0, -3.0), Vector2(15.0, 11.0),
	])
	return {&"key": "crown", &"w": 40, &"h": 30,
		&"layers": [{"sd": _poly_sd(pts), "fill": PopPalette.GOLD, "ow": 3.6}],
		&"keep": false, &"owner": null}


static func _plan_ring_tex(p_fill: Color, p_size: int, p_thickness: float) -> Dictionary:
	var r := float(p_size) * 0.5 - 5.0
	return {&"key": "ring_%s_%d_%.1f" % [p_fill.to_html(), p_size, p_thickness],
		&"w": p_size, &"h": p_size,
		&"layers": [{"sd": _ring_at(r, p_thickness), "fill": p_fill, "ow": 0.0}],
		&"keep": false, &"owner": null}


static func _plan_skill_icon(p_id: StringName) -> Dictionary:
	return {&"key": "skill_icon_%s" % String(p_id), &"w": 64, &"h": 64,
		&"layers": _skill_icon_layers(p_id), &"keep": false, &"owner": null}


static func _plan_weapon_icon(p_id: StringName, p_t2 := false) -> Dictionary:
	# 委托臂的图层在委托脚本里，脚本有 _icon_layers 才取得到。有 weapon_icon_store 的落账经它写
	# _icon_cache（owner）；没有本地缓存的落账写本类 _cache 的包装键；有本地缓存却没有落账口的 → {}，
	# 调用方照旧同步焙。委托未交付同同步路径：{} → 兜底臂。
	var plan := {&"key": "weapon_icon_%s%s" % [String(p_id), "_t2" if p_t2 else ""], &"w": 56,
		&"h": 56, &"layers": [], &"keep": false, &"owner": null}
	var path := _delegate_icon_path(p_id)
	if path == "":
		if p_t2:
			return {}                             # 没有委托脚本：质变图标回落基图，没有新贴图要焙
		plan[&"layers"] = _weapon_icon_layers(p_id)
		return plan
	if not ResourceLoader.exists(path):
		return {}
	var script: GDScript = load(path)
	if script == null or not _script_has(script, "_icon_layers"):
		return {}
	if _script_has(script, "weapon_icon_store"):
		plan[&"owner"] = script
	elif script.get("_icon_cache") != null:
		return {}
	plan[&"layers"] = script.call("_icon_layers", p_t2)
	plan[&"id"] = p_id
	if p_t2:
		plan[&"t2"] = true
	return plan


# ── 光栅化内核 ────────────────────────────────────────────────────
static func _rasterize(p_w: int, p_h: int, p_shade: Callable) -> Image:
	# 同步路径与工作线程共用这一个逐像素循环，像素由构造相同
	var img := Image.create(p_w, p_h, false, Image.FORMAT_RGBA8)
	var half_w := float(p_w) * 0.5
	var half_h := float(p_h) * 0.5
	for y in range(p_h):
		var py := float(y) + 0.5 - half_h
		for x in range(p_w):
			img.set_pixel(x, y, p_shade.call(float(x) + 0.5 - half_w, py))
	return img


static func _render(p_w: int, p_h: int, p_shade: Callable) -> ImageTexture:
	# 逐像素着色（Boot/首次使用一次性成本；缓存后运行期零生成）
	var t0 := 0
	if texbake_trace:
		t0 = Time.get_ticks_usec()
	var tex := ImageTexture.create_from_image(_rasterize(p_w, p_h, p_shade))
	if texbake_trace:
		_texbake_log("%dx%d" % [p_w, p_h], Time.get_ticks_usec() - t0, "_render", "tex")
	return tex


static func _render_keep(p_w: int, p_h: int, p_shade: Callable, p_key: String) -> ImageTexture:
	# 二cv#8 帧率：_render 同一逐像素路径 + 烤图 Image 留 _img_cache 旁表（同键）——
	# 供 enemy_tex_flash 直读 CPU 像素（上传源引用，与纹理像素逐位同源），免去受击
	# 首击路径的 GL→CPU 回读。仅新增保留，不碰 _render 既有调用面。
	var t0 := 0
	if texbake_trace:
		t0 = Time.get_ticks_usec()
	var img := _rasterize(p_w, p_h, p_shade)
	_img_cache[p_key] = img
	var tex := ImageTexture.create_from_image(img)
	if texbake_trace:
		_texbake_log(p_key, Time.get_ticks_usec() - t0, "_render_keep", "tex")
	return tex


static func _texbake_log(p_key: String, p_us: int, p_fn: String, p_kind: String) -> void:
	if p_us >= 1000:
		# 取栈只在 ≥1000µs（平时零成本）；via=直接调用方（get_stack 里第一个不在本文件的帧，取不到写 -）。
		var via := "-"
		for fr: Dictionary in get_stack():
			if not String(fr.get("source", "")).contains("texture_factory.gd"):
				via = "%s:%s:%d" % [str(fr.get("function", "?")), str(fr.get("source", "?")), int(fr.get("line", 0))]
				break
		print("TEXBAKE key=%s us=%d f=%d frame=%d fn=%s kind=%s in=%d th=%d via=%s" % [p_key, p_us,
			Engine.get_physics_frames(), Engine.get_process_frames(), p_fn, p_kind,
			1 if Engine.is_in_physics_frame() else 0,
			1 if OS.get_thread_caller_id() == OS.get_main_thread_id() else 0, via])


static func _cached(p_key: String, p_builder: Callable) -> ImageTexture:
	if _cache.has(p_key):
		return _cache[p_key] as ImageTexture
	var tex := _bake_take_done(p_key)
	if tex != null:
		return tex
	tex = p_builder.call() as ImageTexture
	_cache[p_key] = tex
	return tex


# ── 后台线程焙像素（M2-D3）────────────────────────────────────────
# 贴图计划 = {&"key", &"w", &"h", &"layers", &"keep", &"owner"}：owner 为 null 落账写 _cache，
# 为委托武器脚本时经它的 weapon_icon_store 写 _icon_cache。工作线程只跑 _rasterize；建纹理、写缓存、
# 打印 TEXBAKE 行都在主线程的 bake_poll 里。
class _BakeWorker:
	extends RefCounted
	# 锁与两个队列放在本实例里随 Callable 交给工作线程：工作线程不读 TextureFactory 的静态变量
	var mutex := Mutex.new()
	var sem := Semaphore.new()
	var pending: Array[Dictionary] = []     # 待焙队列
	var done: Array[Dictionary] = []        # 已焙完未落账队列（{&"plan", &"img", &"us"}）
	var quit := false                       # 退出标志

	func _loop() -> void:
		while true:
			sem.wait()
			mutex.lock()
			if quit:
				mutex.unlock()
				return
			if pending.is_empty():
				mutex.unlock()
				continue
			var plan: Dictionary = pending.pop_front()
			mutex.unlock()
			var t0 := Time.get_ticks_usec()
			var img := TextureFactory._rasterize(int(plan[&"w"]), int(plan[&"h"]),
				TextureFactory._shade(plan[&"layers"]))
			var us := int(Time.get_ticks_usec() - t0)
			mutex.lock()
			done.append({&"plan": plan, &"img": img, &"us": us})
			mutex.unlock()


static var _bake_thread: Thread = null
static var _bake_worker: _BakeWorker = null
static var _bake_keys: Dictionary = {}       # 在焙键集合：已提交给后台、尚未落账的键（只主线程读写）


static func _bake_take_done(p_key: String) -> ImageTexture:
	# 该键已焙完未落账 → 当场落账返回；没有或还在焙 → null（调用方照旧同步焙，不等待）
	if _bake_thread == null:
		return null
	_bake_worker.mutex.lock()
	for i in range(_bake_worker.done.size()):
		var item: Dictionary = _bake_worker.done[i]
		if String((item[&"plan"] as Dictionary)[&"key"]) == p_key:
			_bake_worker.done.remove_at(i)
			_bake_worker.mutex.unlock()
			_bake_land(item, "bake_take")
			return _cache.get(p_key) as ImageTexture
	_bake_worker.mutex.unlock()
	return null


static func bake_enabled() -> bool:
	if bake_thread_override == 1:
		return true
	if bake_thread_override == 0:
		return false
	return DisplayServer.get_name() != "headless"


static func bake_submit(p_plan: Dictionary) -> bool:
	# 未开、空计划、同键已在焙、缓存已有（owner 为 null 时）→ false，调用方照旧同步焙。线程只起一次。
	if p_plan.is_empty() or not bake_enabled():
		return false
	var key := String(p_plan[&"key"])
	if _bake_keys.has(key) or (p_plan[&"owner"] == null and _cache.has(key)):
		return false
	if _bake_thread == null:
		_bake_worker = _BakeWorker.new()
		_bake_thread = Thread.new()
		# 低优先级：后台焙不与游戏主线程抢 CPU
		if _bake_thread.start(Callable(_bake_worker, "_loop"), Thread.PRIORITY_LOW) != OK:
			_bake_thread = null                # 线程起不来：留同步路径
			return false
	_bake_keys[key] = true
	_bake_worker.mutex.lock()
	_bake_worker.pending.append(p_plan)
	_bake_worker.mutex.unlock()
	_bake_worker.sem.post()
	return true


static func bake_inflight() -> int:
	# 已提交给后台、尚未落账的项数（含已焙完未落账）
	return _bake_keys.size()


static func bake_inflight_or_cached(p_key: String) -> bool:
	# 同键已在焙（含焙完未落账）或已在 _cache（已落账 / 惰性入口已同步焙）——预热泵据此把重复项直接出队
	return _bake_keys.has(p_key) or _cache.has(p_key)


static func bake_poll(p_max: int = 4) -> int:
	# 主线程落账：取回焙完的 Image → 建纹理 → 写缓存 → 打印 TEXBAKE 行；返回本次落账条数
	if _bake_thread == null:
		return 0
	if not _bake_thread.is_alive():
		_bake_reclaim()
	var got: Array[Dictionary] = []
	_bake_worker.mutex.lock()
	while p_max > 0 and not _bake_worker.done.is_empty():
		got.append(_bake_worker.done.pop_front())
		p_max -= 1
	_bake_worker.mutex.unlock()
	for item: Dictionary in got:
		_bake_land(item)
	return got.size()


static func bake_flush_sync() -> void:
	# 主线程：把在焙项等完并落账（测试用）。工作线程已退出就只落账已焙完的。
	while _bake_keys.size() > 0:
		if _bake_thread != null and not _bake_thread.is_alive():
			_bake_reclaim()
		if bake_poll() == 0 and _bake_keys.size() > 0:
			OS.delay_usec(250)


static func bake_shutdown() -> void:
	# 置退出标志、唤醒、等线程返回（GameLoop 退出树时调）；之后下一次 bake_submit 重新起线程。重复调无害。
	if _bake_thread == null:
		return
	_bake_reclaim()


static func _bake_reclaim() -> void:
	# 工作线程函数已退出：收掉线程；待焙与已焙完未落账的项都作废，之后由惰性路径同步焙。
	# 先置退出标志再等——线程若其实还活着，唤醒后自行返回，不会等死。
	_bake_worker.mutex.lock()
	_bake_worker.quit = true
	_bake_worker.mutex.unlock()
	_bake_worker.sem.post()
	_bake_thread.wait_to_finish()
	_bake_thread = null
	_bake_worker.mutex.lock()
	_bake_worker.pending.clear()
	_bake_worker.mutex.unlock()
	_bake_keys.clear()


static func _bake_land(p_item: Dictionary, p_fn: String = "bake_poll") -> void:
	# 缓存已有同键 = 惰性路径抢先同步焙过了 → 丢弃后台结果
	var plan: Dictionary = p_item[&"plan"]
	var key := String(plan[&"key"])
	_bake_keys.erase(key)
	var img: Image = p_item[&"img"]
	if img == null:
		return                                # 工作线程里没焙出图：留给惰性路径同步焙
	var owner: Variant = plan[&"owner"]
	var t2 := bool(plan.get(&"t2", false))
	var tex: ImageTexture
	if owner == null:
		if _cache.has(key):
			return
		if bool(plan[&"keep"]):
			_img_cache[key] = img
		tex = ImageTexture.create_from_image(img)
		_cache[key] = tex
	else:
		tex = ImageTexture.create_from_image(img)
		owner.call("weapon_icon_store", t2, tex)
		tex = owner.call("weapon_icon_tex", t2)  # 已有同键时取回的是原对象（后台结果丢弃）
		if not _cache.has(key):
			_cache[key] = tex
	if plan.has(&"id"):
		_delegate_tex["%s|%s" % [String(plan[&"id"]), t2]] = tex
	if texbake_trace:
		var keep := bool(plan[&"keep"])
		_texbake_log(key if keep else "%dx%d" % [int(plan[&"w"]), int(plan[&"h"])],
			int(p_item[&"us"]), p_fn, "tex")


static func _shade(p_layers: Array) -> Callable:
	# 图层合成器：[{sd: Callable(x,y)->float, fill: Color, ow: 描边宽, oc: 描边色}]
	# 先绘制在下、后绘制在上；描边在下层、填充在上层，统一 1px AA。
	return func(p_x: float, p_y: float) -> Color:
		var col := Color(0.0, 0.0, 0.0, 0.0)
		for layer_v: Variant in p_layers:
			var layer: Dictionary = layer_v
			var sd: Callable = layer["sd"]
			var d: float = sd.call(p_x, p_y)
			var fill: Color = layer["fill"]
			var ow := float(layer.get("ow", 0.0))
			var oc: Color = layer.get("oc", PopPalette.OUTLINE)
			var body := clampf(0.5 - d, 0.0, 1.0)
			var with_edge := clampf(0.5 - d + ow, 0.0, 1.0)
			col = _over(col, Color(oc.r, oc.g, oc.b, oc.a * (with_edge - body)))
			col = _over(col, Color(fill.r, fill.g, fill.b, fill.a * body))
		return col


static func _over(p_dst: Color, p_src: Color) -> Color:
	# src-over 标准合成
	var a := p_src.a + p_dst.a * (1.0 - p_src.a)
	if a <= 0.0005:
		return Color(0.0, 0.0, 0.0, 0.0)
	var c := (p_src * p_src.a + p_dst * (p_dst.a * (1.0 - p_src.a))) / a
	c.a = a
	return c


# ── SDF 基元 ──────────────────────────────────────────────────────
static func _circle_at(p_center: Vector2, p_r: float) -> Callable:
	return func(p_x: float, p_y: float) -> float:
		return sqrt(pow(p_x - p_center.x, 2.0) + pow(p_y - p_center.y, 2.0)) - p_r


static func _multi_circle_min(p_circles: Array) -> Callable:
	# 多圆 union（[[center, radius], ...]）
	return func(p_x: float, p_y: float) -> float:
		var best := 1e9
		for entry: Variant in p_circles:
			var pair: Array = entry
			var c: Vector2 = pair[0]
			var r: float = pair[1]
			var d := sqrt(pow(p_x - c.x, 2.0) + pow(p_y - c.y, 2.0)) - r
			best = minf(best, d)
		return best


static func _box_at(p_center: Vector2, p_half: Vector2, p_rad: float) -> Callable:
	return func(p_x: float, p_y: float) -> float:
		return _sd_box(p_x - p_center.x, p_y - p_center.y, p_half, p_rad)


static func _box_rot_at(p_center: Vector2, p_half: Vector2, p_rad: float, p_angle: float) -> Callable:
	# 旋转圆角盒（爆虫斜眉）
	return func(p_x: float, p_y: float) -> float:
		var rel := Vector2(p_x - p_center.x, p_y - p_center.y).rotated(-p_angle)
		return _sd_box(rel.x, rel.y, p_half, p_rad)


static func _ring_at(p_r: float, p_thickness: float) -> Callable:
	return func(p_x: float, p_y: float) -> float:
		return absf(sqrt(p_x * p_x + p_y * p_y) - p_r) - p_thickness


static func _ring_at_c(p_center: Vector2, p_r: float, p_thickness: float) -> Callable:
	# 圆环 SDF（圆心偏移版——ui_lock 锁梁 / ui_trophy 杯耳；原点版 _ring_at 既有调用不动）
	return func(p_x: float, p_y: float) -> float:
		var dx := p_x - p_center.x
		var dy := p_y - p_center.y
		return absf(sqrt(dx * dx + dy * dy) - p_r) - p_thickness


static func _poly_sd(p_pts: PackedVector2Array) -> Callable:
	# 多边形 SDF（负在内：交叉计数 + 边最近距离）
	return func(p_x: float, p_y: float) -> float:
		var inside := false
		var best := 1e9
		var n := p_pts.size()
		var p := Vector2(p_x, p_y)
		for i in range(n):
			var a := p_pts[i]
			var b := p_pts[(i + 1) % n]
			var ab := b - a
			var ap := p - a
			var t := clampf(ap.dot(ab) / maxf(ab.length_squared(), 0.0001), 0.0, 1.0)
			best = minf(best, (ap - ab * t).length())
			if (a.y > p_y) != (b.y > p_y):
				var xint := a.x + (p_y - a.y) / (b.y - a.y) * (b.x - a.x)
				if p_x < xint:
					inside = not inside
		return -best if inside else best


static func _sd_box(p_x: float, p_y: float, p_half: Vector2, p_rad: float) -> float:
	var qx := absf(p_x) - p_half.x + p_rad
	var qy := absf(p_y) - p_half.y + p_rad
	return Vector2(maxf(qx, 0.0), maxf(qy, 0.0)).length() + minf(maxf(qx, qy), 0.0) - p_rad


static func _regular_pts(p_sides: int, p_radius: float, p_rot: float = -PI * 0.5) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for i in range(p_sides):
		var a := p_rot + TAU * float(i) / float(p_sides)
		pts.append(Vector2(cos(a), sin(a)) * p_radius)
	return pts


static func _star_pts(p_outer: float, p_inner: float, p_rot: float = -PI * 0.5,
		p_sides: int = 5) -> PackedVector2Array:
	var pts := PackedVector2Array()
	var n := p_sides * 2
	for i in range(n):
		var r := p_outer if i % 2 == 0 else p_inner
		var a := p_rot + TAU * float(i) / float(n)
		pts.append(Vector2(cos(a), sin(a)) * r)
	return pts
