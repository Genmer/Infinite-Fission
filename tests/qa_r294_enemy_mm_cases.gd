# tests/qa_r294_enemy_mm_cases.gd
# R294 item B 独立验收用例体：敌镜像态免 reparent + 弹 boost 全程免 reparent +
# Telegraph 三链（SpellRing/BlinkRing/BossMine）池化防别名。
# 契约来源（验收点 ①-⑤）：
#   点1 桶 draw call 结构（qa_r293_multimesh_cases.gd 1g 同式）：每个在册贴图桶恰
#       1 个 BodyMM 且 visible_instance_count==在册活口数；桶内非 MM 子件不因本刀
#       新增（敌根留出生桶=原有敌根面；弹桶=弹根恒池根零非 MM 子件）。
#   点2 一键回退开关：Enemy.BODY_MM=false / ProjectileBodyMM.BODY_MM=false 后被测
#       敌/弹 sprite 复显、mirror_count 回基线、place 路径复原 reparent（r214 关态
#       口径逐位不变承重墙）。
#   点3 免 reparent：镜像态闪白窗（敌）与变体切换（弹）前后 owner.get_parent()
#       引用逐位不变。
#   点4 池遥测+防别名：三链 _pool_news 稳态零增长且复用计数>0；敌 A 释放回池→敌 B
#       取走同节点后，A 的进度推进调用不再改动该圈（B 圈 progress 不变——holder 校验
#       硬门）。
#   点5 boost 关对照臂：原 place/unplace 行为逐位（弹落桶/换桶 reparent/归还池根）。
# 夹具：main.tscn 真链 boot（qa_r293_multimesh_cases 同款：MENU 态战斗循环停摆，
# 手动 acquire+spawn 注入敌/弹）；静态面只走 PerfGovernor.boost_override 注入口
# （零 Meta 写——收尾仍按 R270 配方消毒）。await 全部上提 run()（R2 结构整改纪律）。
# timer 纪律：真 SceneTreeTimer 释放路径仅 4a 一处实证（唯一释放者=回调，无手工
# 双释放）；4b 起施法 delay 钉 60s（套件内永不到期——手工 release 为唯一释放者，
# 防 timer 迟到双释放/别名扰动）；4e/4f 直走 acquire/release 生产协议构造别名态。
extends RefCounted

const MAIN_SCENE := "res://scenes/main.tscn"
const EXPECTED_TOTAL := 30
const MM := preload("res://scripts/render/projectile_body_mm.gd")

var tree: SceneTree
var _gl: GameLoop = null
var _pass: int = 0
var _fail: int = 0
var _failures: Array[String] = []
var _saved_settings: Dictionary = {}
var _phase_gaps: Array[String] = []
var _phase_tally: int = 0
# 敌/弹夹具持有与跨相位基线
var _live_b: Array[ProjectileBase] = []
var _live_e: Array[Enemy] = []
var _mine_parent: Node2D = null
var _mine_rings: Array = []
var _e_mc0: int = -1                 # 敌 host mirror_count 相位基线（p1 起点捕获）
var _p_mc0: int = -1                 # 弹 host mirror_count 相位基线（p2 起点捕获）
var _e1: Enemy = null                # 点1/点3 承载敌（跨相位）
var _e1_parent0: Node = null         # 免 reparent 断言基线


func _tally_phase(p_name: String, p_expect: int) -> void:
	var got: int = _pass + _fail - _phase_tally
	if got != p_expect:
		_phase_gaps.append("%s:%d/%d" % [p_name, got, p_expect])
	_phase_tally = _pass + _fail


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


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	seed(20261025)
	_saved_settings = Meta._settings.duplicate()
	_boot_game_loop()
	var boot_frames := 0
	while boot_frames < 600 and not bool(_gl.get("boot_ready")):
		await tree.process_frame
		boot_frames += 1
	_p0_boot()
	_tally_phase("p0", 2)
	# ── 点1 敌侧桶结构 + 点3 敌闪白免 reparent ──
	_p1_enemy_place()
	_tally_phase("p1a", 2)
	await tree.process_frame
	await tree.process_frame
	_p1_enemy_counts()
	_tally_phase("p1g", 1)
	_p1_flash_apply()
	_tally_phase("p1f1", 2)
	await tree.process_frame
	await tree.process_frame
	_p1_flash_struct()
	_tally_phase("p1f2", 2)
	_p1_flash_end()
	_tally_phase("p1f3", 1)
	# ── 点1 弹侧桶结构 + 点3 弹变体免 reparent（boost 全程池根） ──
	_p2_proj_place()
	_tally_phase("p2a", 2)
	await tree.process_frame
	await tree.process_frame
	_p2_counts()
	_tally_phase("p2g", 1)
	_p2_variant()
	_tally_phase("p2v", 2)
	# ── 点2 一键回退开关（敌/弹各自单点） ──
	_p3_enemy_rollback()
	_tally_phase("p3e", 3)
	_p3_proj_rollback()
	_tally_phase("p3p", 2)
	# ── 点4 池遥测+防别名 ──
	_p4_spell_cast()
	_tally_phase("p4c", 0)
	await tree.create_timer(0.3).timeout        # 真 SceneTreeTimer 到期（delay=0.05 必炸）
	_p4_spell_done()
	_tally_phase("p4t", 1)
	_p4_chain_spell()
	_tally_phase("p4s", 1)
	_p4_chain_blink()
	_tally_phase("p4b", 1)
	# BossMine 链三发（每发 queue_free 需帧落地出树→_exit_tree 池归还）
	for i in range(3):
		_p4_mine_spawn(i)
		await tree.process_frame
		await tree.process_frame
	_p4_mine_done()
	_tally_phase("p4m", 1)
	_p4_alias_spell()
	_tally_phase("p4as", 1)
	_p4_alias_blink()
	_tally_phase("p4ab", 1)
	# ── 点5 boost 关对照臂（翻转拆收泵帧后干净基线） ──
	PerfGovernor.boost_override = 0
	await tree.process_frame
	await tree.process_frame
	_p5_off_side()
	_tally_phase("p5", 3)
	_cleanup()
	await tree.process_frame
	_check("⑧ 套件总项数（EXPECTED=%d——R231 假绿教训）" % EXPECTED_TOTAL,
		_pass + _fail + 1 == EXPECTED_TOTAL, "实得 %d" % (_pass + _fail + 1))
	print("────────────────────────────────────────")
	print("汇总：PASS %d / FAIL %d（共 %d 项）" % [_pass, _fail, _pass + _fail])
	if not _failures.is_empty():
		for f in _failures:
			print("  FAIL 详情：%s" % f)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	if _fail > 0:
		var mismatch := ""
		if _pass + _fail != EXPECTED_TOTAL:   # ⑧ 已计入 _pass/_fail（勿再 +1——R294 修环订正）
			mismatch = "｜计数缺口：%d≠%d（有用例中途未执行）" % [_pass + _fail, EXPECTED_TOTAL]
		if not _phase_gaps.is_empty():
			mismatch += "｜阶段缺口：" + "、".join(_phase_gaps)
		print("FAIL 合并明细：%s%s" % [" ⦿ ".join(_failures), mismatch])


func _boot_game_loop() -> void:
	var scene: PackedScene = load(MAIN_SCENE)
	_gl = scene.instantiate() as GameLoop
	_gl.name = "R294EnemyMMGameLoopUnderTest"
	tree.get_root().add_child(_gl)
	_gl.state = GameConst.GameStatus.MENU
	_gl.current_map_id = MapTable.FIRST_MAP_ID
	_gl.start_run()
	_gl.state = GameConst.GameStatus.MENU
	_gl.player.global_position = Vector2(360.0, 900.0)
	_mine_parent = Node2D.new()
	_mine_parent.name = "R294MineParent"
	tree.get_root().add_child(_mine_parent)


func _enemy_pool() -> EnemyPool:
	return _gl.pools[&"enemy"] as EnemyPool


func _pool() -> ProjectilePool:
	return _gl.pools[&"projectile"] as ProjectilePool


func _ehost() -> TexBucketHost:
	return _enemy_pool().bucket_host as TexBucketHost


func _phost() -> TexBucketHost:
	return _pool().bucket_host as TexBucketHost


func _spawn_grunt(p_pos: Vector2) -> Enemy:
	var ep := _enemy_pool()
	var e := ep.acquire()
	if e == null:
		_check("夹具：敌 acquire 得活件", false, "enemy 池满？")
		return null
	e.bucket_host = ep.bucket_host
	e.spawn(_gl.registry.get_enemy(&"E1_grunt"), 16, 0)
	e.global_position = p_pos
	_live_e.append(e)
	return e


func _spawn_caster(p_pos: Vector2, p_delay: float) -> Enemy:
	var e := _spawn_grunt(p_pos)
	if e != null:
		e.behavior = GameConst.EnemyBehavior.RANGED
		e._is_caster = true
		e._spell_cfg = {"radius": 95.0, "delay": p_delay, "atk_ratio": 1.0}
		e._blink_target = Vector2(300.0, 600.0)
	return e


func _spawn_bullet(p_team: int, p_element: int, p_extra: Dictionary = {}) -> ProjectileBase:
	var pb := _pool().acquire(p_team)
	if pb == null:
		_check("夹具：弹 acquire 得活弹", false, "pool 满？")
		return null
	pb.pool = _pool()
	pb.enemy_grid = null
	pb.elemental = null
	pb.damage_pipeline = null
	var params := {
		"velocity": Vector2(240.0, 0.0) if p_team == 0 else Vector2(-140.0, 0.0),
		"lifetime": 30.0,
		"pierce": 1,
		"bounces": 0,
		"hitbox_radius": 8.0,
		"element": p_element,
		"team": p_team,
		"position": Vector2(90.0 + float(_live_b.size() * 37.0),
			210.0 + float((_live_b.size() % 7) * 61.0)),
	}
	params.merge(p_extra, true)
	pb.spawn(params)
	_live_b.append(pb)
	return pb


func _release_bullets() -> void:
	for pb in _live_b.duplicate():
		if pb != null and is_instance_valid(pb):
			_pool().release(pb)
	_live_b.clear()


func _release_enemies() -> void:
	for e in _live_e.duplicate():
		if e != null and is_instance_valid(e):
			_enemy_pool().release(e)
	_live_e.clear()


# ═══ 点0 夹具 ═══════════════════════════════════════════════════════
func _p0_boot() -> void:
	print("── 点0 夹具 ──")
	_check("0a boot 成功（main.tscn 真链）",
		_gl != null and bool(_gl.get("boot_ready")), str(_gl.get("boot_fatal")))
	_check("0b 敌/弹双池桶宿主在位（TexBucketHost 且具备镜像能力）",
		_ehost() != null and _ehost().has_method(&"mirror_register")
			and _phost() != null and _phost().has_method(&"mirror_register"),
		"e=%s p=%s" % [str(_ehost() != null), str(_phost() != null)])


# ═══ 点1 敌侧桶结构（①）+ 闪白免 reparent（③） ═════════════════════
func _p1_enemy_place() -> void:
	print("── 点1 敌侧桶结构 + 闪白免 reparent ──")
	var host := _ehost()
	_e_mc0 = host.mirror_count()
	var e1 := _spawn_grunt(Vector2(200.0, 400.0))
	var e2 := _spawn_grunt(Vector2(260.0, 400.0))
	var e3 := _spawn_grunt(Vector2(320.0, 400.0))
	_e1 = e1
	_e1_parent0 = e1.get_parent() if e1 != null else null
	var all_mirrored := e1 != null and e2 != null and e3 != null
	for e in [e1, e2, e3]:
		if e == null or e._sprite.visible or not e._mm_on \
				or host.mirror_tex_of(e) != e._sprite.texture:
			all_mirrored = false
	_check("1a 三敌全镜像在册（sprite 恒隐、镜像键==本体贴图、_mm_on 置位）",
		all_mirrored, "mc=%d" % host.mirror_count())
	var tex: Texture2D = e1._sprite.texture if e1 != null else null
	var bucket: Node2D = host._buckets.get(tex) if tex != null else null
	var mmi_n := 0
	var non_mm: Array = []
	if bucket != null:
		for c in bucket.get_children():
			if c is MultiMeshInstance2D:
				mmi_n += 1
			else:
				non_mm.append(c)
	var roots_ok := non_mm.size() == 3
	for e in _live_e:
		if not non_mm.has(e):
			roots_ok = false
	_check("1b kind 桶恰 1 个 BodyMM；桶内非 MM 子件==敌根数（不因本刀新增）",
		bucket != null and mmi_n == 1 and roots_ok,
		"bucket=%s mmi=%d nonmm=%d/3" % [str(bucket != null), mmi_n, non_mm.size()])


func _p1_enemy_counts() -> void:
	var host := _ehost()
	var tex: Texture2D = _e1._sprite.texture if _e1 != null else null
	var mmi: MultiMeshInstance2D = host._mm_meshes.get(tex) if tex != null else null
	_check("1c kind 桶 visible_instance_count==在册活口数（3——1g 同式）",
		mmi != null and mmi.multimesh.visible_instance_count == 3,
		"vis=%d" % (mmi.multimesh.visible_instance_count if mmi != null else -1))


func _p1_flash_apply() -> void:
	var host := _ehost()
	if _e1 != null:
		_e1._apply_flash(0.7)                  # 强闪（≥0.5 白变体贴图——换键路径）
	var tex_flash: Texture2D = _e1._sprite.texture if _e1 != null else null
	_check("1d 闪白窗免 reparent：敌根 parent 逐位不变 且 镜像换键（白变体贴图）",
		_e1 != null and _e1.get_parent() == _e1_parent0
			and tex_flash != null and host.mirror_tex_of(_e1) == tex_flash,
		"same_parent=%s keyed=%s" % [str(_e1 != null and _e1.get_parent() == _e1_parent0),
			str(host.mirror_tex_of(_e1) == tex_flash if _e1 != null else false)])
	_check("1d2 换键守恒：敌 host mirror_count 恒基线+3（换键不增册）",
		host.mirror_count() == _e_mc0 + 3, "mc=%d/%d" % [host.mirror_count(), _e_mc0 + 3])


func _p1_flash_struct() -> void:
	var host := _ehost()
	var tex_flash: Texture2D = _e1._sprite.texture if _e1 != null else null
	var bucket: Node2D = host._buckets.get(tex_flash) if tex_flash != null else null
	var mmi_n := 0
	var non_mm_n := 0
	if bucket != null:
		for c in bucket.get_children():
			if c is MultiMeshInstance2D:
				mmi_n += 1
			else:
				non_mm_n += 1
	var mmi: MultiMeshInstance2D = host._mm_meshes.get(tex_flash) if tex_flash != null else null
	_check("1e 白变体桶：恰 1 个 BodyMM、桶内零非 MM 子件（敌根不迁移）且 visible==1",
		bucket != null and mmi_n == 1 and non_mm_n == 0
			and mmi != null and mmi.multimesh.visible_instance_count == 1,
		"mmi=%d nonmm=%d vis=%d" % [mmi_n, non_mm_n,
			(mmi.multimesh.visible_instance_count if mmi != null else -1)])
	var tex_kind: Texture2D = TextureFactory.enemy_tex(&"grunt")
	var mmi_kind: MultiMeshInstance2D = host._mm_meshes.get(tex_kind)
	_check("1e2 kind 桶 visible==2（闪白敌迁册后旧桶 -1）",
		mmi_kind != null and mmi_kind.multimesh.visible_instance_count == 2,
		"vis=%d" % (mmi_kind.multimesh.visible_instance_count if mmi_kind != null else -1))


func _p1_flash_end() -> void:
	var host := _ehost()
	if _e1 != null:
		_e1._apply_flash(0.0)                  # 闪毕回本体贴图回原键（含回桶守卫路径）
	var tex_kind: Texture2D = TextureFactory.enemy_tex(&"grunt")
	_check("1f 闪毕回原键且 parent 仍逐位不变（免 2×子树摘挂全窗成立）",
		_e1 != null and _e1.get_parent() == _e1_parent0
			and host.mirror_tex_of(_e1) == tex_kind
			and host.mirror_count() == _e_mc0 + 3,
		"same_parent=%s keyed=%s" % [str(_e1 != null and _e1.get_parent() == _e1_parent0),
			str(host.mirror_tex_of(_e1) == tex_kind if _e1 != null else false)])
	# e2/e3 归还（点3 回退只用 e1——敌 host 计数面收窄）
	for e in [_live_e[2] if _live_e.size() > 2 else null,
			_live_e[1] if _live_e.size() > 1 else null]:
		if e != null and is_instance_valid(e):
			_enemy_pool().release(e)
			_live_e.erase(e)


# ═══ 点1 弹侧桶结构（①）+ 变体切换免 reparent（③） ══════════════════
func _p2_proj_place() -> void:
	print("── 点1/3 弹侧桶结构 + 变体免 reparent（boost 全程池根） ──")
	PerfGovernor.boost_override = 1
	var host := _phost()
	var pool := _pool()
	_p_mc0 = host.mirror_count()
	_spawn_bullet(0, GameConst.Element.KIN)
	_spawn_bullet(0, GameConst.Element.KIN)
	_spawn_bullet(0, GameConst.Element.FIR)
	var all_ok := _live_b.size() == 3
	for pb in _live_b:
		if pb == null or pb._sprite.visible or host.mirror_tex_of(pb) != pb._sprite.texture:
			all_ok = false
	_check("2a 三弹全镜像在册且弹根恒在池根（boost 全程免 reparent——is_eligible 不 place）",
		all_ok and _live_b[0].get_parent() == pool and _live_b[2].get_parent() == pool,
		"p0=%s p2=%s" % [str(_live_b[0].get_parent() == pool), str(_live_b[2].get_parent() == pool)])
	var struct_ok := true
	var struct_detail := ""
	for tex in host._mm_meshes:
		var b: Node2D = host._buckets.get(tex)
		var mmi_n := 0
		var non_mm_n := 0
		if b != null:
			for c in b.get_children():
				if c is MultiMeshInstance2D:
					mmi_n += 1
				else:
					non_mm_n += 1
		if b == null or mmi_n != 1 or non_mm_n != 0:
			struct_ok = false
			struct_detail += "桶(%s) mmi=%d nonmm=%d " % [str(b != null), mmi_n, non_mm_n]
	_check("2b 各在册桶恰 1 个 BodyMM 且零非 MM 子件（弹根不进桶——桶内非 MM 子件不因本刀新增）",
		struct_ok, struct_detail)


func _p2_counts() -> void:
	var host := _phost()
	var tex_kin: Texture2D = TextureFactory.bead(PopPalette.PLAYER, 64)
	var tex_fir: Texture2D = TextureFactory.bead(
		PopPalette.ELEMENT_COLORS[GameConst.Element.FIR], 64)
	var ok := true
	var detail := ""
	for t in [[tex_kin, 2], [tex_fir, 1]]:
		var mmi: MultiMeshInstance2D = host._mm_meshes.get(t[0])
		var vis_n := mmi.multimesh.visible_instance_count if mmi != null else -1
		if vis_n != int(t[1]):
			ok = false
			detail += "%d/%d " % [vis_n, int(t[1])]
	_check("2c 分桶 visible_instance_count==在册活口数（2/1——1g 同式）", ok, detail)


func _p2_variant() -> void:
	var host := _phost()
	var pool := _pool()
	var b3: ProjectileBase = _live_b[2] if _live_b.size() > 2 else null
	var parent0: Node = b3.get_parent() if b3 != null else null
	var tex_ice: Texture2D = TextureFactory.bead(
		PopPalette.ELEMENT_COLORS[GameConst.Element.ICE], 64)
	if b3 != null:
		b3.element = GameConst.Element.ICE
		b3._vis_variant = -1                   # 变体失效点（跨变体切换同链路）
		b3._sync_visual()                      # → _apply_visual_variant 尾 _place_in_bucket
	_check("2d 弹变体切换免 reparent：parent 逐位不变（仍池根）且镜像换键迁册",
		b3 != null and b3.get_parent() == parent0 and b3.get_parent() == pool
			and host.mirror_tex_of(b3) == tex_ice and not b3._sprite.visible,
		"same=%s keyed=%s" % [str(b3 != null and b3.get_parent() == parent0),
			str(host.mirror_tex_of(b3) == tex_ice if b3 != null else false)])
	_check("2d2 换键守恒：弹 host mirror_count 恒基线+3（换键不增册）",
		host.mirror_count() == _p_mc0 + 3, "mc=%d/%d" % [host.mirror_count(), _p_mc0 + 3])


# ═══ 点2 一键回退开关（②） ═════════════════════════════════════════
func _p3_enemy_rollback() -> void:
	print("── 点2 一键回退开关：Enemy.BODY_MM ──")
	var host := _ehost()
	var mc0 := host.mirror_count()            # == _e_mc0+1（仅 e1 在册）
	Enemy.BODY_MM = false
	if _e1 != null:
		_e1._place_in_bucket()
	_check("3a Enemy.BODY_MM=false：sprite 复显+注销+mirror_count 回基线（-1）",
		_e1 != null and _e1._sprite.visible and host.mirror_tex_of(_e1) == null
			and host.mirror_count() == mc0 - 1,
		"vis=%s mc=%d/%d" % [str(_e1 != null and _e1._sprite.visible),
			host.mirror_count(), mc0 - 1])
	var tex_other: Texture2D = TextureFactory.enemy_tex(&"volatile")
	if _e1 != null:
		_e1._sprite.texture = tex_other       # 贴图定档后唯一口（换桶语义）
		_e1._place_in_bucket()
	_check("3b 敌侧 place 路径复原 reparent：换贴图后敌根迁入新贴图桶（r214 口径回归）",
		_e1 != null and _e1.get_parent() == host._buckets.get(tex_other),
		"parent_is_bucket=%s" % str(_e1 != null
			and _e1.get_parent() == host._buckets.get(tex_other)))
	Enemy.BODY_MM = true
	if _e1 != null:
		_e1._sprite.texture = TextureFactory.enemy_tex(&"grunt")
		_e1._place_in_bucket()
	_check("3c 门恢复：再落桶复镜像复隐（单点双向无残留）",
		_e1 != null and not _e1._sprite.visible and host.mirror_tex_of(_e1) != null
			and host.mirror_count() == mc0,
		"hid=%s mc=%d/%d" % [str(_e1 != null and not _e1._sprite.visible),
			host.mirror_count(), mc0])
	if _e1 != null and is_instance_valid(_e1):
		_enemy_pool().release(_e1)
		_live_e.erase(_e1)
	_e1 = null


func _p3_proj_rollback() -> void:
	print("── 点2 一键回退开关：ProjectileBodyMM.BODY_MM ──")
	var host := _phost()
	var pool := _pool()
	var mc0 := host.mirror_count()            # == _p_mc0+3（点2 尾态）
	var b1: ProjectileBase = _live_b[0] if not _live_b.is_empty() else null
	var tex_b1: Texture2D = b1._sprite.texture if b1 != null else null
	MM.BODY_MM = false
	if b1 != null:
		b1._place_in_bucket()
	_check("3d MM.BODY_MM=false：sprite 复显+注销+place 复原 reparent（弹根迁入贴图桶）",
		b1 != null and b1._sprite.visible and host.mirror_tex_of(b1) == null
			and host.mirror_count() == mc0 - 1
			and b1.get_parent() == host._buckets.get(tex_b1),
		"vis=%s mc=%d/%d inbucket=%s" % [str(b1 != null and b1._sprite.visible),
			host.mirror_count(), mc0 - 1,
			str(b1 != null and b1.get_parent() == host._buckets.get(tex_b1))])
	MM.BODY_MM = true
	if b1 != null:
		b1._place_in_bucket()
	_check("3e 门恢复：再注册复隐（单点双向无残留）",
		b1 != null and not b1._sprite.visible and host.mirror_tex_of(b1) == tex_b1,
		str(b1 != null))
	_release_bullets()


# ═══ 点4 池遥测+防别名（④） ═════════════════════════════════════════
func _p4_spell_cast() -> void:
	print("── 点4 Telegraph 三链池化+防别名 ──")
	var e := _spawn_caster(Vector2(150.0, 500.0), 0.05)
	if e != null:
		e._cast_spell(_gl.player)              # delay=0.05（钳下限）——真 timer 唯一释放者


func _p4_spell_done() -> void:
	var e: Enemy = _live_e[_live_e.size() - 1] if not _live_e.is_empty() else null
	_check("4a SpellRing 真 timer 释放路径：到期归池且宿主引用断链（holder 清 null+隐藏+进度归零）",
		e != null and e._spell_ring == null,
		"ring_ref=%s" % str(e != null and e._spell_ring == null))


func _p4_chain_spell() -> void:
	var news0: int = Telegraph.TelegraphCircle._pool_news
	var hits0: int = Telegraph.TelegraphCircle._pool_hits
	var e: Enemy = _live_e[_live_e.size() - 1] if not _live_e.is_empty() else null
	var same_node := e != null
	var prev = null
	if e != null:
		e._spell_cfg = {"radius": 95.0, "delay": 60.0, "atk_ratio": 1.0}   # 套件内永不到期
		for i in range(3):
			e._cast_spell(_gl.player)
			var r = e._spell_ring
			if prev != null and r != prev:
				same_node = false
			prev = r
			Telegraph.TelegraphCircle.release(r)   # 同生产 release 协议（timer 回调同函数）
			if e._spell_ring == r:
				e._spell_ring = null                # 同 timer 回调断链口径
	_check("4b SpellRing 链：_pool_news 稳态零增长（4a 归池件承接——全程零 new）且复用计数>0（同节点 LIFO）",
		same_node
			and Telegraph.TelegraphCircle._pool_news == news0
			and Telegraph.TelegraphCircle._pool_hits >= hits0 + 2,
		"same=%s news=%d/%d hits>=%d" % [str(same_node),
			Telegraph.TelegraphCircle._pool_news, news0, hits0 + 2])


func _p4_chain_blink() -> void:
	var news0: int = Telegraph.TelegraphCircle._pool_news
	var hits0: int = Telegraph.TelegraphCircle._pool_hits
	var e: Enemy = _live_e[_live_e.size() - 1] if not _live_e.is_empty() else null
	var same_node := e != null
	var prev = null
	if e != null:
		for i in range(3):
			e._blink_teleport()
			var r = e._blink_ring
			if prev != null and r != prev:
				same_node = false
			prev = r
			e._clear_blink_ring()              # 生产释放口（release+置 null）
	_check("4c BlinkRing 链：_pool_news 稳态零增长且复用计数>0（同节点 LIFO）",
		same_node
			and Telegraph.TelegraphCircle._pool_news == news0
			and Telegraph.TelegraphCircle._pool_hits >= hits0 + 3,
		"same=%s news=%d/%d hits>=%d" % [str(same_node),
			Telegraph.TelegraphCircle._pool_news, news0, hits0 + 3])


func _p4_mine_spawn(p_i: int) -> void:
	var mine = Enemy.BossMine.new()
	mine.name = "R294Mine%d" % p_i
	mine.position = Vector2(200.0 + float(p_i) * 40.0, 700.0)
	mine.blast_r = 90.0
	mine.telegraph_s = 0.7
	mine.arm_s = 0.8
	_mine_parent.add_child(mine)               # _ready 池取件（挂雷父层——池件持久父）
	_mine_rings.append(mine._ring)
	mine.queue_free()                          # 帧末出树→_exit_tree 池归还单点收口


func _p4_mine_done() -> void:
	_check("4d BossMine 链：三发同节点复用（_exit_tree 归还→下发 _ready 取同圈）",
		_mine_rings.size() == 3 and _mine_rings[0] != null
			and _mine_rings[1] == _mine_rings[0] and _mine_rings[2] == _mine_rings[0],
		"r0=%s r1==r0:%s r2==r0:%s" % [str(_mine_rings[0] != null),
			str(_mine_rings.size() > 1 and _mine_rings[1] == _mine_rings[0]),
			str(_mine_rings.size() > 2 and _mine_rings[2] == _mine_rings[0])])


func _p4_alias_spell() -> void:
	var a := _spawn_caster(Vector2(120.0, 300.0), 60.0)   # 长读条敌 A（不真施法）
	var b := _spawn_caster(Vector2(560.0, 300.0), 60.0)   # 敌 B
	if a != null and b != null:
		var r = Telegraph.TelegraphCircle.acquire(a, a.get_parent())
		a._spell_ring = r                       # 敌 A 施法态（_cast_spell 同构——免 timer 悬挂）
		a._spell_delay = 0.05
		Telegraph.TelegraphCircle.release(r)    # 释放回池（A 引用悬留——别名场景构造）
		var r2 = Telegraph.TelegraphCircle.acquire(b, b.get_parent())
		b._spell_ring = r2                      # 敌 B 取走同节点（LIFO 栈顶）
		b._spell_delay = 0.05
		var same: bool = r2 == r
		var prog0: float = r2.progress
		a._tick_ranged(0.016, _gl.player, 1.0)  # A 的进度推进调用（holder 硬门应拦）
		var prog_a: float = r2.progress
		b._tick_ranged(0.016, _gl.player, 1.0)  # B 的推进照常生效
		var prog_b: float = r2.progress
		_check("4e 防别名 SpellRing：A 推进不改动 B 圈（progress 不变）且 B 推进生效",
			same and absf(prog_a - prog0) < 0.0001 and prog_b > prog0 + 0.1,
			"same=%s p0=%.3f pa=%.3f pb=%.3f" % [str(same), prog0, prog_a, prog_b])
		b._spell_ring = null
		a._spell_ring = null
		Telegraph.TelegraphCircle.release(r2)   # 夹具收口
	else:
		_check("4e 防别名 SpellRing：A 推进不改动 B 圈（progress 不变）且 B 推进生效",
			false, "夹具空件")


func _p4_alias_blink() -> void:
	var a := _spawn_caster(Vector2(120.0, 260.0), 60.0)
	var b := _spawn_caster(Vector2(560.0, 260.0), 60.0)
	if a != null and b != null:
		var r = Telegraph.TelegraphCircle.acquire(a, a.get_parent())
		a._blink_ring = r                       # 敌 A 落地引信态（_blink_teleport 同构）
		a._blink_state = 2
		a._blink_left = 0.8
		a._blink_fuse = 0.8
		Telegraph.TelegraphCircle.release(r)    # A 引用悬留（不经 _clear_blink_ring）
		var r2 = Telegraph.TelegraphCircle.acquire(b, b.get_parent())
		b._blink_ring = r2                      # B 取走同节点
		b._blink_state = 2
		b._blink_left = 0.8
		b._blink_fuse = 0.8
		var same: bool = r2 == r
		var prog0: float = r2.progress
		a._tick_blink(0.4, _gl.player, 1.0)     # A 推进（holder 硬门应拦）
		var prog_a: float = r2.progress
		b._tick_blink(0.4, _gl.player, 1.0)     # B 推进照常生效
		var prog_b: float = r2.progress
		_check("4f 防别名 BlinkRing：A 推进不改动 B 圈（progress 不变）且 B 推进生效",
			same and absf(prog_a - prog0) < 0.0001 and prog_b > prog0 + 0.1,
			"same=%s p0=%.3f pa=%.3f pb=%.3f" % [str(same), prog0, prog_a, prog_b])
		b._clear_blink_ring()                   # 夹具收口（生产释放口；r==r2 已随 b 释放）
		a._blink_ring = null                    # A 悬留引用手动断（夹具自清）
		a._blink_state = 0
	else:
		_check("4f 防别名 BlinkRing：A 推进不改动 B 圈（progress 不变）且 B 推进生效",
			false, "夹具空件")


# ═══ 点5 boost 关对照臂（⑤） ═════════════════════════════════════════
func _p5_off_side() -> void:
	print("── 点5 boost 关对照臂（r214 关态口径逐位） ──")
	var host := _phost()
	var pool := _pool()
	var mc0 := host.mirror_count()
	var track0 := MM.tracked_count()
	var a := _spawn_bullet(0, GameConst.Element.KIN, {"position": Vector2(200.0, 200.0)})
	var tex_a: Texture2D = a._sprite.texture if a != null else null
	_check("5a 关态 spawn：sprite 照绘+零注册+弹根落桶（place 逐位）",
		a != null and a._sprite.visible and host.mirror_tex_of(a) == null
			and host.mirror_count() == mc0 and MM.tracked_count() == track0
			and a.get_parent() == host._buckets.get(tex_a),
		"vis=%s reg=%s inbucket=%s" % [str(a != null and a._sprite.visible),
			str(host.mirror_tex_of(a) == null if a != null else false),
			str(a != null and a.get_parent() == host._buckets.get(tex_a))])
	if a != null:
		a.element = GameConst.Element.FIR
		a._vis_variant = -1
		a._sync_visual()                       # 换贴图 → place 换桶（reparent 链活）
	var tex_fir: Texture2D = TextureFactory.bead(
		PopPalette.ELEMENT_COLORS[GameConst.Element.FIR], 64)
	_check("5b 关态变体切换：reparent 到新贴图桶（place 换桶链不受扰）",
		a != null and a.get_parent() == host._buckets.get(tex_fir),
		"parent_is_bucket=%s" % str(a != null
			and a.get_parent() == host._buckets.get(tex_fir)))
	if a != null:
		pool.release(a)
		_live_b.erase(a)
	_check("5c 关态 release：归位池根（unplace 逐位）",
		a != null and a.get_parent() == pool,
		"parent_is_pool=%s" % str(a != null and a.get_parent() == pool))


func _cleanup() -> void:
	print("── 收尾（夹具归还/静态面复位/Meta 消毒/树释放） ──")
	_release_bullets()
	_release_enemies()
	if _mine_parent != null:
		_mine_parent.queue_free()
		_mine_parent = null
	PerfGovernor.boost_override = -1
	PerfGovernor.deep_override = -1
	MM.BODY_MM = true
	Enemy.BODY_MM = true
	MM.teardown_mirrors()               # 复原残留 sprite+懒挂层自拆（幂等）
	TexBucketHost.shortcircuit_place = false   # 防御复位防跨套件泄漏（本套未触）
	TexBucketHost.shortcircuit_sync = false
	Meta._settings = _saved_settings.duplicate()
	Meta._settings.erase("perf_boost")
	Meta._settings.erase("boost_res")
	Meta._save()
	RunSave.clear()
	if _gl != null:
		_gl.queue_free()
		_gl = null
