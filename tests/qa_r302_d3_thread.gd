# tests/qa_r302_d3_thread.gd
# R302 M2-D3 探针：无头强制 bake_thread_override = 1，后台线程焙的像素对拍同步焙。
# 覆盖面（贴图计划都取自 TextureFactory 的 _plan_* 口，与预热泵开态同一批函数）：grunt / boss3 怒相
# 96×96 / marshmaw / star 44 / crown / bead / ring_tex / 武器图标（W1 与委托 W8 W9 W11 W12 W13）/
# 质变图标（委托 W8 W9 W11 W12 W13）/ 技能图标（哨兵）。断言：逐项 get_data() 逐字节相同、敌基图 _img_cache 同字节、
# 委托脚本 _icon_cache 与 _delegate_tex 落的是同一个对象、主线程每次 bake_poll ≤0.3 ms（粗界）、bake_shutdown() 后线程不存活。
# 入口编译期先于 autoload 注册——零工程类名直引，脚本运行时 load、经 call 取用。
# 用法：godot --headless --path <工程> -s tests/qa_r302_d3_thread.gd
extends SceneTree

const TF_PATH := "res://scripts/ui/texture_factory.gd"
const PAL_PATH := "res://scripts/ui/palette.gd"
const WEAPON_DIR := "res://scripts/combat/weapon/melee/"
const POLL_US_MAX := 300

var _pass: int = 0
var _fail: int = 0


func _initialize() -> void:
	_run()


func _check(p_ok: bool, p_name: String, p_detail: String = "") -> void:
	if p_ok:
		_pass += 1
		print("PASS | " + p_name)
	else:
		_fail += 1
		print("FAIL | " + p_name + ("" if p_detail == "" else " | " + p_detail))


func _item(p_name: String, p_plan: Dictionary, p_ref: String, p_args: Array) -> Dictionary:
	return {&"name": p_name, &"plan": p_plan, &"ref": p_ref, &"args": p_args}


func _build_items(p_tf: GDScript) -> Array:
	var consts: Dictionary = (load(PAL_PATH) as GDScript).get_script_constant_map()
	var xp: Color = consts["XP"]
	var items: Array = []
	for spec: Array in [[&"grunt", false], [&"boss3", true], [&"marshmaw", false]]:
		var kind: StringName = spec[0]
		var angry: bool = spec[1]
		items.append(_item(String(kind), p_tf.call("_plan_enemy_tex", kind, angry), "enemy_tex",
			[kind, angry]))
	var fill := Color(0.2, 0.6, 1.0)
	items.append(_item("star44", p_tf.call("_plan_star", 44, xp), "star", [44, xp]))
	items.append(_item("crown", p_tf.call("_plan_crown"), "crown", []))
	items.append(_item("bead64", p_tf.call("_plan_bead", Color(1.0, 0.5, 0.3), 64, true), "bead",
		[Color(1.0, 0.5, 0.3)]))
	items.append(_item("ring36", p_tf.call("_plan_ring_tex", fill, 36, 5.0), "ring_tex", [fill, 36, 5.0]))
	for spec: Array in [["W1_pistol", false], ["W8_orbit_field", true], ["W9_arc_slash", true],
			["W11_spirit_sword", true], ["W12_ground_axe", true], ["W13_great_sword", true]]:
		var wid := StringName(spec[0])
		items.append(_item("icon_" + String(wid), p_tf.call("_plan_weapon_icon", wid), "weapon_icon",
			[wid, bool(spec[1])]))
	items.append(_item("skill_sentinel", p_tf.call("_plan_skill_icon", &"sentinel"), "skill_icon",
		[&"sentinel"]))
	# 质变图标（追加在末尾：后面的断言按旧下标取 items[1] / items[4] / items[7]）
	for wid in ["W8_orbit_field", "W9_arc_slash", "W11_spirit_sword", "W12_ground_axe", "W13_great_sword"]:
		items.append(_item("icon_t2_" + wid, p_tf.call("_plan_weapon_icon", StringName(wid), true),
			"weapon_icon_t2", [StringName(wid)]))
	return items


func _sync_tex(p_tf: GDScript, p_it: Dictionary) -> ImageTexture:
	var args: Array = p_it[&"args"]
	match String(p_it[&"ref"]):
		"enemy_tex":
			return p_tf.call("enemy_tex", args[0], args[1]) as ImageTexture
		"weapon_icon", "skill_icon":
			return p_tf.call(String(p_it[&"ref"]), args[0]) as ImageTexture
		"weapon_icon_t2":
			return p_tf.call("weapon_icon_t2", args[0]) as ImageTexture
		"star":
			return p_tf.call("star", args[0], args[1]) as ImageTexture
		"bead":
			return p_tf.call("bead", args[0]) as ImageTexture
		"ring_tex":
			return p_tf.call("ring_tex", args[0], args[1], args[2]) as ImageTexture
		"crown":
			return p_tf.call("crown") as ImageTexture
	return null


func _clear_caches(p_tf: GDScript) -> void:
	for key in ["_cache", "_img_cache", "_delegate_tex", "_delegate_has_tex"]:
		(p_tf.get(key) as Dictionary).clear()
	for base in ["orbit_field", "arc_slash", "ground_axe_weapon", "orbit_weapon"]:
		var ic: Variant = (load(WEAPON_DIR + base + ".gd") as GDScript).get("_icon_cache")
		if ic is Dictionary:
			(ic as Dictionary).clear()


func _watchdog() -> void:
	print("FAIL | 探针 180 秒没跑完——看门狗退出（不算通过）")
	quit(3)


func _run() -> void:
	print("══════════ R302 M2-D3 后台线程焙像素 · 探针 ════════")
	create_timer(180.0).timeout.connect(_watchdog)
	await process_frame
	await process_frame
	var tf: GDScript = load(TF_PATH)
	var items: Array = _build_items(tf)
	tf.set("bake_thread_override", -1)
	_check(not tf.call("bake_enabled"), "无头 + override -1（自动）→ 线程关")
	tf.set("bake_thread_override", 0)
	_check(not tf.call("bake_enabled"), "override 0 → 线程关")
	_check(int(tf.call("bake_inflight")) == 0, "起始在焙数 0")
	# ① 同步参考像素（关态）
	var ref_data: Array = []
	for it: Dictionary in items:
		var tex := _sync_tex(tf, it)
		_check(tex != null, "%s 同步焙非空" % String(it[&"name"]))
		ref_data.append(tex.get_image().get_data() if tex != null else PackedByteArray())
	_check(not (items[7][&"plan"] as Dictionary).is_empty(), "W1 武器图标计划非空",
		"owner=%s layers=%d" % [str((items[7][&"plan"] as Dictionary).get(&"owner")),
			((items[7][&"plan"] as Dictionary).get(&"layers", []) as Array).size()])
	# ② 清缓存后开线程提交同一批
	_clear_caches(tf)
	tf.set("bake_thread_override", 1)
	_check(tf.call("bake_enabled"), "override 1 → 线程开")
	var submitted := 0
	var expected := 0
	for it: Dictionary in items:
		var plan: Dictionary = it[&"plan"]
		if plan.is_empty():
			_check(true, "%s 计划为空 → 保持同步焙" % String(it[&"name"]))
			continue
		expected += 1
		if bool(tf.call("bake_submit", plan)):
			submitted += 1
	_check(submitted == expected and submitted > 0, "%d 项计划全部提交（实 %d）" % [expected, submitted], "")
	_check(int(tf.call("bake_inflight")) == expected, "提交后在焙数 = %d" % expected, "")
	var first_plan: Dictionary = {}
	for it: Dictionary in items:
		if not (it[&"plan"] as Dictionary).is_empty():
			first_plan = it[&"plan"]
			break
	_check(not bool(tf.call("bake_submit", first_plan)), "同键在焙时再提交 → false")
	var th: Thread = tf.get("_bake_thread")
	var alive_false := 0
	for i in range(200):
		if th != null and not th.is_alive():
			alive_false += 1
	_check(th != null and alive_false == 0, "线程已起且起跑后 is_alive 恒真（false 次数 %d）" % alive_false, "")
	# ③ 逐帧落账，记主线程每次 bake_poll 耗时
	var max_poll_us := 0
	var polls := 0
	var landed_total := 0
	var guard := 0
	while int(tf.call("bake_inflight")) > 0 and guard < 20000:
		var t0 := Time.get_ticks_usec()
		var landed: int = tf.call("bake_poll")
		var us := int(Time.get_ticks_usec()) - t0
		landed_total += landed
		if landed > 0:
			polls += 1
			max_poll_us = maxi(max_poll_us, us)
		guard += 1
		if int(tf.call("bake_inflight")) > 0:
			await process_frame
	_check(int(tf.call("bake_inflight")) == 0, "全部落账（轮询 %d 次，落账 %d 条）" % [guard, landed_total], "")
	print("  主线程落账 %d 次，每次 bake_poll 最大耗时 %d µs" % [polls, max_poll_us])
	_check(max_poll_us <= POLL_US_MAX, "主线程每次 bake_poll ≤ %d µs（实 %d）" % [POLL_US_MAX, max_poll_us], "")
	# ④ 逐项像素逐字节相同；委托臂落账后各缓存是同一个对象
	var cache: Dictionary = tf.get("_cache")
	var img_cache: Dictionary = tf.get("_img_cache")
	var delegate_tex: Dictionary = tf.get("_delegate_tex")
	for i in range(items.size()):
		var it: Dictionary = items[i]
		var key: String = it[&"plan"].get(&"key", "")
		var label: String = String(it[&"name"])
		var plan: Dictionary = it[&"plan"]
		if plan.is_empty():
			continue
		if not cache.has(key):
			_check(false, "%s 落账后 _cache 有键 %s" % [label, key])
			continue
		var tex: ImageTexture = cache[key]
		var data := tex.get_image().get_data()
		_check(data == ref_data[i], "%s 像素逐字节相同（%d 字节，%dx%d，owner=%s）" % [label, data.size(),
			int(plan[&"w"]), int(plan[&"h"]), "脚本" if plan[&"owner"] != null else "null"], "")
		if bool(plan[&"keep"]):
			_check(img_cache.has(key) and (img_cache[key] as Image).get_data() == ref_data[i],
				"%s 敌基图 _img_cache 同字节" % label, "")
		if plan[&"owner"] != null:
			var owner: GDScript = plan[&"owner"]
			var t2 := bool(plan.get(&"t2", false))
			var dkey := "%s|%s" % [key.substr(12).trim_suffix("_t2"), t2]
			_check((owner.get("_icon_cache") as Dictionary).get("t2" if t2 else "base") == tex
				and delegate_tex.get(dkey) == tex and owner.call("weapon_icon_tex", t2) == tex,
				"%s 委托脚本 _icon_cache / _delegate_tex / weapon_icon_tex 与 _cache 是同一个纹理对象" % label,
				"")
		elif plan.has(&"id"):
			_check(delegate_tex.get("%s|%s" % [String(plan[&"id"]), bool(plan.get(&"t2", false))]) == tex,
				"%s 没有落账口的委托脚本：_delegate_tex 直调口命中落账的纹理" % label, "")
	# ⑤ 在焙同键时惰性调用：像素相同、缓存只有一个对象、后台结果丢弃（用 96×96 的 boss3 保证惰性调用发生在焙完之前）
	_clear_caches(tf)
	var heavy_key := "enemy_boss3_true"
	_check(bool(tf.call("bake_submit", tf.call("_plan_enemy_tex", &"boss3", true))), "boss3 怒相重新提交")
	var lazy: ImageTexture = tf.call("enemy_tex", &"boss3", true)
	var lazy_data := lazy.get_image().get_data()
	_check(lazy != null and lazy_data == ref_data[1], "在焙同键时惰性调用照旧同步焙，像素同参考")
	tf.call("bake_flush_sync")
	_check(int(tf.call("bake_inflight")) == 0 and (cache[heavy_key] as ImageTexture) == lazy
		and (img_cache[heavy_key] as Image).get_data() == lazy_data,
		"后台同键结果落账时缓存已有 → 丢弃（_cache 与 _img_cache 里仍是惰性那次的对象）")
	# 已焙完未落账的项：惰性调用当场落账返回（不重复焙）
	cache.erase(heavy_key)
	img_cache.erase(heavy_key)
	_check(bool(tf.call("bake_submit", tf.call("_plan_enemy_tex", &"boss3", true))), "boss3 怒相再次提交")
	var worker: Object = tf.get("_bake_worker")
	var waited := 0
	while int(tf.call("bake_inflight")) > 0 and (worker.get("done") as Array).is_empty() and waited < 20000:
		await process_frame
		waited += 1
	_check(not (worker.get("done") as Array).is_empty(), "等到工作线程焙完（%d 帧）而主线程还没落账" % waited, "")
	var tl0 := Time.get_ticks_usec()
	var lazy2: ImageTexture = tf.call("enemy_tex", &"boss3", true)
	var lazy2_us := int(Time.get_ticks_usec()) - tl0
	_check(lazy2 != null and lazy2.get_image().get_data() == ref_data[1] and lazy2 != lazy
		and int(tf.call("bake_inflight")) == 0 and cache.get(heavy_key) == lazy2
		and img_cache.get(heavy_key) != null,
		"已焙完未落账的键被惰性调用时当场落账返回（%d µs，没有重复焙；在焙数归 0）" % lazy2_us,
		"inflight=%d" % int(tf.call("bake_inflight")))
	# ⑥ 关线程：不存活；关后可重新起线程
	tf.call("bake_shutdown")
	_check(tf.get("_bake_thread") == null and th != null and not th.is_started(),
		"bake_shutdown() 后线程不存活")
	tf.call("bake_shutdown")
	_check(tf.get("_bake_thread") == null, "bake_shutdown() 重复调无害")
	cache.erase("crown")
	_check(bool(tf.call("bake_submit", tf.call("_plan_crown"))), "关线程后 bake_submit 能重新起线程")
	var th2: Thread = tf.get("_bake_thread")
	tf.call("bake_flush_sync")
	_check(int(tf.call("bake_inflight")) == 0 and cache.has("crown")
		and (cache["crown"] as ImageTexture).get_image().get_data() == ref_data[4],
		"bake_flush_sync 落账皇冠且像素同参考")
	tf.call("bake_shutdown")
	_check(tf.get("_bake_thread") == null and th2 != null and not th2.is_started(), "重起的线程也能关")
	tf.set("bake_thread_override", -1)
	print("验收汇总：%d/%d 通过" % [_pass, _pass + _fail])
	quit(1 if _fail > 0 else 0)
