# tests/qa_r299_render_layers_cases.gd（R299 渲染收尾刀1-3 独立验收用例体——入口运行时加载）
# 契约来源 = T5 施工说明验收①②③结构面：
#   A boost 关侧承重墙：三新层恒 null（懒建只在 boost 开侧发射口可达）、四池
#     （DeathPop/PoisonSplash/MissileBlastFx/GroundShockFx）协议与池帽原样、
#     R230 K2c 豁免/并发帽原样、TelegraphCircle 池/holder 协议原样、关侧池件
#     visible=true 自绘路径；
#   B boost 开侧让位：池件 visible=false + DeathFxLayer 活件表登记、
#     登记数=池内活跃件数一致性（含先非空再空生命周期）、K2c 帽 boost 收缩 4 +
#     Boss 豁免、TelegraphLayer 登记让位（含 .new() 直建 FuseRing 拦截路径）、
#     TrailLayer 上报/残项清理、boost 关帧 teardown 复原、层件数 ≤5 结构面；
#   真机项（headless 无法代跑，如实标注）：diag drawcallsN 对拍——死亡/拖尾/
#   Telegraph 族 dc 坍缩至 ≤5 层件。
# 口径：headless 无渲染（_draw 回调不触发）——Telegraph 拦截路径用 _draw_r271 直调
# 白盒（boost 开侧早退分支不落基元，直调安全）；源级接线锚照 qa_r293 先例；
# 发射口 pop/spawn 返回 void——取件经前后快照差分（池复用不新增子件，禁按末位子取）。
extends RefCounted

const EnemySrc := preload("res://scripts/entities/enemy/enemy.gd")
const TelegraphSrc := preload("res://scripts/entities/enemy/telegraph.gd")
const DeathLayerGd := preload("res://scripts/render/death_fx_layer.gd")
const TrailLayerGd := preload("res://scripts/render/trail_layer.gd")
const TelegraphLayerGd := preload("res://scripts/render/telegraph_layer.gd")
const MissileSrc := preload("res://scripts/gamefeel/elemental_fx_layer.gd")
const ShockSrc := preload("res://scripts/combat/weapon/melee/ground_axe_weapon.gd")

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _host: Node2D = null                     # 池件测试父节点
var _holder: Node2D = null                   # TelegraphCircle 持有者桩


class StubProj extends Node2D:
	# TrailLayer 残项清理判定面（层按 _live 鸭读——非弹类专用桩）
	var _live := true


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(299)
	_host = Node2D.new()
	_host.name = "R299FxHost"
	tree.root.add_child(_host)
	_holder = Node2D.new()
	_holder.name = "R299Holder"
	tree.root.add_child(_holder)
	_a_boost_off_structure()
	await _b_boost_on_yield()
	_cleanup()
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	for f in _failures:
		print("  失败项 | " + f)
	print("真机项标注：drawcallsN 对拍（死亡/拖尾/Telegraph 族 dc ≤5 层件）需用户真机跑 diag——headless 无渲染恒 0 不判")


func fail_count() -> int:
	return _fail


func _check(p_ok: bool, p_name: String, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | " + p_name)
	else:
		_fail += 1
		_failures.append(p_name + ("" if p_detail == "" else " | " + p_detail))
		print("FAIL | " + p_name + ("" if p_detail == "" else " | " + p_detail))


# ══ A 组：boost 关侧承重墙（显式强关臂） ═══════════════════════════════

func _a_boost_off_structure() -> void:
	print("── A 组 boost 关侧结构 ──")
	PerfGovernor.boost_override = 0
	# A1 三层恒 null（无活动期）
	_check(DeathLayerGd.layer_node() == null and TrailLayerGd.layer_node() == null
		and TelegraphLayerGd.layer_node() == null, "A1 三新层 boost 关态恒 null（懒建承诺）")
	# A2 DeathPop 关侧：visible=true 自绘 + 池协议原样
	var pop_item = _pop_death(false)
	_check(pop_item != null and pop_item.visible == true, "A2a DeathPop 关侧 visible=true 自绘路径")
	_check(DeathLayerGd.layer_node() == null and DeathLayerGd.table_size() == 0,
		"A2b DeathPop 关侧层不建/活件表零登记")
	_check(int(EnemySrc.DeathPop.POOL_MAX) == 96 and int(EnemySrc.PoisonSplash.POOL_MAX) == 8,
		"A2c 死亡族池帽原样（DeathPop 96 / PoisonSplash 8）")
	_pump_release(pop_item)
	# A3 K2c 帽关侧原值：deathpop_cap_override=1（headless 直入）→ cap 10 抢占
	EnemySrc.deathpop_cap_override = 1
	var capped_items: Array = []
	for i in range(12):
		var it = _pop_death(false)
		if it != null:
			capped_items.append(it)
	_check(int(EnemySrc.DeathPop._active) == 10 and EnemySrc._death_fx_live.size() == 10,
		"A3 K2c 关侧并发帽原值 10（12 发抢 2——活口/注册表 ==10）",
		"active=%d live=%d" % [int(EnemySrc.DeathPop._active), EnemySrc._death_fx_live.size()])
	EnemySrc.deathpop_cap_override = -1
	for it in capped_items:
		_pump_release(it)
	# A4 PoisonSplash 关侧（Boss 豁免臂：不入 K2c 册）
	EnemySrc.deathpop_cap_override = 1
	var ps_item = _pop_poison(true)
	_check(ps_item != null and ps_item.visible == true and EnemySrc._death_fx_live.size() == 0,
		"A4 PoisonSplash 关侧自绘 + Boss 豁免不入册")
	EnemySrc.deathpop_cap_override = -1
	_pump_release(ps_item)
	# A5 MissileBlastFx / GroundShockFx 关侧自绘
	var missile = _spawn_missile()
	_check(missile != null and missile.visible == true and int(EnemySrc.DeathPop._active) == 0
		and DeathLayerGd.layer_node() == null, "A5a MissileBlastFx 关侧 visible=true 自绘")
	_pump_release(missile)
	var shock = _spawn_shock()
	_check(shock != null and shock.visible == true and shock.z_index == 2
		and shock.top_level == true, "A5b GroundShockFx 关侧自绘（z=2/top_level 出厂口径）")
	_pump_release(shock)
	# A6 TelegraphCircle 关侧：池/holder 协议 + visible 通道
	var ring = TelegraphSrc.TelegraphCircle.acquire(_holder, _host)
	_check(ring != null and ring.visible == true and ring.holder == _holder,
		"A6a TelegraphCircle 关侧 visible=true + holder 协议")
	_check(int(TelegraphSrc.TelegraphCircle.POOL_MAX) == 48
		and TelegraphLayerGd.layer_node() == null, "A6b Telegraph 池帽 48 原样 + 层不建")
	TelegraphSrc.TelegraphCircle.release(ring)
	_check(ring.holder == null and ring.visible == false
		and TelegraphLayerGd.table_size() == 0, "A6c release 复位 + 层登记销册")
	# A7 源级接线锚（qa_r293 源锚纪律）
	var tele_src := FileAccess.get_file_as_string("res://scripts/entities/enemy/telegraph.gd")
	_check(tele_src.contains("_FxLayer.register_self(self)") and tele_src.contains("_FxLayer.boost_on()"),
		"A7a telegraph.gd 让位拦截接线锚在场")
	var proj_src := FileAccess.get_file_as_string("res://scripts/combat/projectile/projectile_base.gd")
	_check(proj_src.count("_trail_layer_report()") >= 3,
		"A7b projectile_base.gd 拖尾门两族上报接线 + 上报体定义在场（≥3 处）",
		"count=%d" % proj_src.count("_trail_layer_report()"))


# ══ B 组：boost 开侧让位 ═══════════════════════════════════════════════

func _b_boost_on_yield() -> void:
	print("── B 组 boost 开侧让位 ──")
	PerfGovernor.boost_override = 1
	# B1 DeathPop 让位：隐藏 + 活件表 + 层懒建
	var dp = _pop_death(false)
	_check(dp != null and dp.visible == false, "B1a DeathPop boost 开侧池件 visible=false 让位")
	_check(DeathLayerGd.layer_node() != null and DeathLayerGd.table_size() == 1
		and DeathLayerGd.layer_node().top_level == true,
		"B1b DeathFxLayer 懒建（top_level 世界坐标直绘）+ 活件表登记 1")
	_check(int(EnemySrc.DeathPop._active) == 1, "B1c 登记数=池活跃数（DeathPop 表 1==活跃 1）")
	# B2 四池混合登记一致性
	var ps = _pop_poison(false)
	var ms = _spawn_missile()
	var gs = _spawn_shock()
	var dp2 = _pop_death(false)
	var tracked: Array = [dp, dp2, ps, ms, gs]
	var others := int(EnemySrc.DeathPop._active) + int(EnemySrc.PoisonSplash._active) \
		+ int(_missile_active())
	_check(DeathLayerGd.table_size() == others + _shock_active_count(),
		"B2a 活件表登记数=四池活跃件数合计（含 GroundShock 无计数器池按标记计）",
		"table=%d 合计=%d" % [DeathLayerGd.table_size(), others + _shock_active_count()])
	_check(_count_layer_nodes("DeathFxLayer") == 1, "B2b DeathFxLayer 全场唯一（单层件）")
	# B3 生命周期：先非空再空（直接泵 _process 至过期——确定性无帧时依赖）
	for it in tracked:
		_pump_release(it)
	_check(DeathLayerGd.table_size() == 0 and int(EnemySrc.DeathPop._active) == 0
		and int(EnemySrc.PoisonSplash._active) == 0 and _missile_active() == 0
		and _shock_active_count() == 0,
		"B3 活件表先非空再空（四池全过期 → 登记归零）")
	# B4 K2c boost 收缩 4 + Boss 豁免（四池协议原样承载）
	var k2_items: Array = []
	for i in range(6):
		var it = _pop_death(false)
		if it != null:
			k2_items.append(it)
	for i in range(2):
		var it = _pop_death(true)
		if it != null:
			k2_items.append(it)
	_check(int(EnemySrc.DeathPop._active) == 6 and EnemySrc._death_fx_live.size() == 4
		and DeathLayerGd.table_size() == 6,
		"B4 K2c boost 开侧帽收缩 4（8 发抢 2）+ Boss 豁免（6 活/册 4/表 6）",
		"active=%d live=%d table=%d" % [int(EnemySrc.DeathPop._active),
			EnemySrc._death_fx_live.size(), DeathLayerGd.table_size()])
	for it in k2_items:
		_pump_release(it)
	# B5 Telegraph 让位：acquire 登记 + visible 宿主通道 + release 销册
	var ring = TelegraphSrc.TelegraphCircle.acquire(_holder, _host)
	ring.radius = 120.0
	ring.progress = 0.5
	_check(ring != null and ring.visible == true and TelegraphLayerGd.table_size() == 1
		and TelegraphLayerGd.layer_node() != null,
		"B5a TelegraphCircle acquire 让位登记（visible 通道保留宿主语义）")
	TelegraphSrc.TelegraphCircle.release(ring)
	_check(TelegraphLayerGd.table_size() == 0, "B5b TelegraphCircle release 销册")
	# B6 FuseRing 直建拦截路径（.new() 不经 acquire——_draw_r271 白盒直调，
	# boost 开侧早退分支不落基元故 headless 直调安全）
	var fuse = TelegraphSrc.TelegraphCircle.new()
	_host.add_child(fuse)
	fuse.visible = true
	fuse._draw_r271()
	_check(TelegraphLayerGd.table_size() == 1, "B6a FuseRing 直建圈经 _draw 拦截登记")
	TelegraphLayerGd.unregister(fuse)
	fuse.queue_free()
	_check(TelegraphLayerGd.table_size() == 0, "B6b 直建圈白盒销册")
	# B7 TrailLayer：上报/残项清理（回收零改——层 _process 清表兜底）
	var stub := StubProj.new()
	_host.add_child(stub)
	TrailLayerGd.report(stub, PackedVector2Array([Vector2.ZERO, Vector2(10.0, 0.0)]),
		PackedColorArray([Color.WHITE]), PackedFloat32Array([4.0]))
	_check(TrailLayerGd.entry_count() == 1 and TrailLayerGd.layer_node() != null,
		"B7a TrailLayer 折线上报登记 + 层懒建")
	stub._live = false
	await tree.process_frame
	await tree.process_frame
	_check(TrailLayerGd.entry_count() == 0, "B7b 弹亡残项清理（_live=false → 层清表）")
	stub.queue_free()
	# B8 teardown 翻转：boost 关帧 → 三层拆收 + 在册件复原自绘
	var dp3 = _pop_death(false)
	_check(dp3 != null and DeathLayerGd.table_size() == 1, "B8a 翻转前在册 1 件")
	PerfGovernor.boost_override = 0
	await tree.process_frame
	await tree.process_frame
	await tree.process_frame
	_check(DeathLayerGd.layer_node() == null and TrailLayerGd.layer_node() == null
		and TelegraphLayerGd.layer_node() == null and DeathLayerGd.table_size() == 0
		and TrailLayerGd.entry_count() == 0, "B8b boost 关帧三层拆收（节点亡+表清）")
	_check(dp3 != null and dp3.visible == true, "B8c 在册件复原 visible=true 续自绘")
	_pump_release(dp3)
	# B9 层件数 ≤5 结构面（真机 dc 判读键的结构前置——真机 drawcallsN 需用户跑 diag）
	PerfGovernor.boost_override = 1
	var dp4 = _pop_death(false)
	var ring2 = TelegraphSrc.TelegraphCircle.acquire(_holder, _host)
	var stub2 := StubProj.new()
	_host.add_child(stub2)
	TrailLayerGd.report(stub2, PackedVector2Array([Vector2.ZERO, Vector2(5.0, 0.0)]),
		PackedColorArray([Color.WHITE]), PackedFloat32Array([3.0]))
	await tree.process_frame
	var total_layers := _count_layer_nodes("DeathFxLayer") + _count_layer_nodes("TrailLayer") \
		+ _count_layer_nodes("TelegraphLayer")
	_check(total_layers <= 5 and _count_layer_nodes("DeathFxLayer") == 1
		and _count_layer_nodes("TrailLayer") == 1
		and _count_layer_nodes("TelegraphLayer") == 1,
		"B9 三层各唯一、层件合计 ≤5（dc 坍缩结构面）", "total=%d" % total_layers)
	_pump_release(dp4)
	TelegraphSrc.TelegraphCircle.release(ring2)
	stub2.queue_free()


# ══ 夹具：发射口取件（前后快照差分——pop/spawn 返回 void） ═════════════

func _pop_death(p_is_boss: bool):
	var before := _active_of(EnemySrc.DeathPop, func(c): return not EnemySrc.DeathPop._free.has(c))
	EnemySrc.DeathPop.pop(_host, Vector2(100.0 + randf() * 40.0, 100.0 + randf() * 40.0),
		Color.WHITE, p_is_boss)
	return _diff_new(before, _active_of(EnemySrc.DeathPop,
		func(c): return not EnemySrc.DeathPop._free.has(c)))


func _pop_poison(p_is_boss: bool):
	var before := _active_of(EnemySrc.PoisonSplash,
		func(c): return not EnemySrc.PoisonSplash._free.has(c))
	EnemySrc.PoisonSplash.pop(_host, Vector2(60.0, 60.0), 60.0, p_is_boss)
	return _diff_new(before, _active_of(EnemySrc.PoisonSplash,
		func(c): return not EnemySrc.PoisonSplash._free.has(c)))


func _spawn_missile():
	var before := _active_of(MissileSrc.MissileBlastFx, func(c): return float(c.get("_t")) < 0.72)
	MissileSrc.MissileBlastFx.spawn(_host, Vector2(120.0, 120.0), 80.0, 2, 1.0)
	return _diff_new(before, _active_of(MissileSrc.MissileBlastFx,
		func(c): return float(c.get("_t")) < 0.72))


func _spawn_shock():
	var before := _active_of(ShockSrc.GroundShockFx, func(c): return float(c.get("_age")) < 0.35)
	ShockSrc.GroundShockFx.spawn(_host, Vector2(140.0, 140.0), 96.0, 150.0)
	return _diff_new(before, _active_of(ShockSrc.GroundShockFx,
		func(c): return float(c.get("_age")) < 0.35))


func _active_of(p_cls: GDScript, p_pred: Callable) -> Array:
	# _host 下该类活跃件列表（script 全等 + 谓词标记——池内件/释亡件剔除）
	var out: Array = []
	if _host == null or not is_instance_valid(_host):
		return out
	for c in _host.get_children():
		if is_instance_valid(c) and c.get_script() == p_cls and bool(p_pred.call(c)):
			out.append(c)
	return out


func _diff_new(p_before: Array, p_after: Array):
	for it in p_after:
		if not p_before.has(it):
			return it
	return null


func _missile_active() -> int:
	return int(MissileSrc.MissileBlastFx._active)


func _shock_active_count() -> int:
	return _active_of(ShockSrc.GroundShockFx, func(c): return float(c.get("_age")) < 0.35).size()


func _pump_release(p_item) -> void:
	# 确定性过期：直接泵 _process 大步长（各池件 _process 到期自 _release）；
	# 非活跃件（已被 K2c 抢占释放/已过期）跳过——防重复 _release 记账漂移
	if p_item == null or not is_instance_valid(p_item):
		return
	var cls: GDScript = p_item.get_script()
	if cls == EnemySrc.DeathPop:
		if EnemySrc.DeathPop._free.has(p_item):
			return
		p_item._process(0.25)
	elif cls == EnemySrc.PoisonSplash:
		if EnemySrc.PoisonSplash._free.has(p_item):
			return
		p_item._process(0.5)
	elif cls == MissileSrc.MissileBlastFx:
		if float(p_item.get("_t")) >= 0.72:
			return
		p_item._process(0.8)
	elif cls == ShockSrc.GroundShockFx:
		if float(p_item.get("_age")) >= 0.35:
			return
		p_item._process(0.4)


func _count_layer_nodes(p_name: String) -> int:
	if tree == null or tree.root == null:
		return 0
	return tree.root.find_children(p_name, "", true, false).size()


func _cleanup() -> void:
	# 状态还原（静态注入面）+ 节点清场（层节点经 teardown 自拆）
	PerfGovernor.boost_override = -1
	EnemySrc.deathpop_cap_override = -1
	DeathLayerGd.teardown()
	TrailLayerGd.teardown()
	TelegraphLayerGd.teardown()
	if _host != null:
		_host.queue_free()
	if _holder != null:
		_holder.queue_free()
