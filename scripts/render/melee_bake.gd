# scripts/render/melee_bake.gd
# R301：近战烘焙缓存。宿主登记「图集格键 + 画笔回调」，自驱烘焙节点用共享 SubViewport
# 出图写入一张全局图集（2048×2048，64px 栅格上的 2 的幂格），melee_batch_layer 的实例按
# 「格原点 + 格尺寸档」取格。图集放不下时先丢无人引用的格，仍不够则整包搬移。
# 手机恒开；电脑保帧开且有渲染器时同走（desktop_auto_on）。
# 不声明 class_name（headless -s 套件不刷类缓存——projectile_body_mm.gd 同款纪律）。
extends RefCounted

const ATLAS_W := 2048
const ATLAS_H := 2048                                # 改尺寸须同步 melee_batch_layer 着色器里的两处常量
const UNIT := 64
const KMAX := 1.0                                # 每画笔 px 的 texel 数上限（1 = 原生分辨率出图；内部恒按 720 设计分辨率渲染，再超采样只会被双线性缩糊）
const VIEWPORTS := 4
const PAUSE_BUDGET := 4
const BATTLE_BUDGET := 1
const RENDER_TIMEOUT := 8                      # 出图等待上限帧
const MAX_FAILS := 3
const FAIL_COOLDOWN_MSEC := 5000
const GS_PLAYING := 2                          # GameConst.GameStatus.PLAYING

const ST_PENDING := 0
const ST_INFLIGHT := 1
const ST_READY := 2
const ST_FAILED := 3
const ST_EVICTED := 4                         # 图集搬移时放不下被丢掉（不是失败）
const ST_WAIT_UPLOAD := 5                     # 已写入图集内存、还没传到显存（传完才算就绪）
const BATTLE_BATCH_FRAMES := 12               # 战斗中每多少帧开一批烘焙（一批 ≤ VIEWPORTS 格，同帧取图）
const UPLOAD_GAP_MSEC := 500                  # 战斗中两次图集上传的最小间隔（整张 16MB，桌面实测约 4.5ms/次）
const SPARE_KEEP_RATIO := 0.8                 # 搬移后无人引用的已烘格最多留到这个图集占用率，其余让给新格


class Tile extends RefCounted:
	var id: int = -1
	var key: String = ""
	var paint: Callable                         # func(p_host: Node2D) -> Dictionary {node, box, unit?}
	var painter_obj: RefCounted = null           # 画笔对象的强引用（Callable 不保活引用计数对象）
	var cells: Array = []                       # 候选格尺寸（Vector2i，小到大）
	var true_ref: float = 1.0                   # 每单位 p_size 对应的表缩放 1 像素数
	var unit: float = 1.0                       # 每 1 画笔 px = 多少表缩放 1 像素（刀体 1/q）
	var state: int = ST_PENDING
	var rect: Rect2i = Rect2i()                 # 图集上的格（texel）
	var cell: Vector2i = Vector2i.ZERO
	var k: float = 1.0
	var box: Rect2 = Rect2()                    # 画笔 px 计的内容包围盒
	var holders: int = 0                        # 在用图集格集合的引用数
	var fails: int = 0
	var fail_msec: int = 0
	var ready_msec: int = 0
	var frames: int = 0
	var fail_reason: String = ""                # 最近一次失败原因（诊断读口）


class TilePack extends RefCounted:
	# 一组同取同用的图集格（一个刀窗 / 一个力场的全部部件）
	var key: String = ""
	var tiles: PackedInt32Array = PackedInt32Array()   # 部件序 → 格号（-1 = 该部件无图）
	var holders: int = 0                         # 力场等长期持有者数
	var alive: bool = true


class Alloc extends RefCounted:
	# 2 的幂格的二分分配器（单位 UNIT；不合并——碎片靠图集搬移回收）
	var free: Array[Rect2i] = [Rect2i(0, 0, ATLAS_W / UNIT, ATLAS_H / UNIT)]

	func alloc(p_w: int, p_h: int) -> Rect2i:
		var best := Rect2i()
		for r in free:
			if r.size.x >= p_w and r.size.y >= p_h \
					and (best.size == Vector2i.ZERO or r.get_area() < best.get_area()):
				best = r
		if best.size == Vector2i.ZERO:
			return Rect2i()
		free.erase(best)
		var cur := best
		while cur.size.x > p_w or cur.size.y > p_h:
			if cur.size.x > p_w and (cur.size.y <= p_h or cur.size.x >= cur.size.y):
				cur.size.x /= 2
				free.append(Rect2i(cur.position.x + cur.size.x, cur.position.y, cur.size.x, cur.size.y))
			else:
				cur.size.y /= 2
				free.append(Rect2i(cur.position.x, cur.position.y + cur.size.y, cur.size.x, cur.size.y))
		return cur

	func release(p_rect: Rect2i) -> void:
		free.append(p_rect)


class Bake extends Node:
	# 自驱烘焙节点（常驻根下、暂停照跑）；全部可变状态在本实例，外层只做静态门面。
	var vps: Array[SubViewport] = []
	var hosts: Array[Node2D] = []
	var painters: Array[Node2D] = []
	var jobs: Array = []                        # 每视口在烘的格（Tile / null）
	var loop: Node = null                       # GameLoop 实例（根下按类型找一次）
	var battle_first := true
	var provider: Callable                      # 测试桩：func(key) -> Texture2D；非贴图 = 失败
	var state_provider: Callable                # 测试桩：func() -> bool（true = 战斗中）
	var alloc: Alloc = Alloc.new()
	var atlas_img: Image = Image.create(ATLAS_W, ATLAS_H, false, Image.FORMAT_RGBA8)
	var atlas_tex: ImageTexture = ImageTexture.create_from_image(atlas_img)
	var atlas_dirty := false
	var atlas_gen: int = 0                      # 图集搬移世代（层据此重写实例颜色）
	var tiles: Dictionary = {}                  # 键 → Tile（失败/被丢后移除；格号不复用）
	var ids: Array = []                         # 格号 → Tile
	var packs: Dictionary = {}                  # 集合键 → TilePack
	var queue: Array = []                       # 待烘 FIFO（弹出时校验仍 PENDING）
	var place: PackedFloat32Array = PackedFloat32Array()   # 每格 12 浮点摆放参数
	var layers: Dictionary = {}                 # 层实例 id → 层（搬移期问各层槽位持有的集合）
	var fallback_hits: int = 0
	var paint_calls: int = 0
	var compactions: int = 0
	var baked_n: int = 0
	var evicted_n: int = 0
	var battle_every: int = BATTLE_BATCH_FRAMES  # 战斗中开批的帧间隔（1 = 每帧 1 格，改前行为）
	var upload_gap: int = UPLOAD_GAP_MSEC       # 战斗中上传最小间隔 ms（< 0 不限频）
	var frame_ctr: int = 0
	var upload_wait: Array[Tile] = []           # 已出图、等图集上传的格
	var upload_n: int = 0
	var last_upload_msec: int = 0
	var upload_force: bool = false              # 图集搬移当帧必传
	var similar: Dictionary = {}                # 精确集合键 → 近似集合（pack_similar 缓存）
	var tm: Dictionary = {}                     # 分项计时：键 → [累计µs, 次数, 单次最大µs]
	var free_ids: Array[int] = []               # 可复用的格号（被挤掉 / 放弃重试的格让出）：多局下来格号表不随局数涨

	func _tm(p_key: String, p_us: int) -> void:
		var e: Array = tm.get(p_key, [0, 0, 0])
		e[0] += p_us
		e[1] += 1
		e[2] = maxi(int(e[2]), p_us)
		tm[p_key] = e

	func _init() -> void:
		process_mode = Node.PROCESS_MODE_ALWAYS
		for i in range(VIEWPORTS):
			var vp := SubViewport.new()
			vp.name = "BakeVP%d" % i
			vp.transparent_bg = true
			vp.disable_3d = true
			vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
			add_child(vp)
			vps.append(vp)
			var host := Node2D.new()
			vp.add_child(host)
			hosts.append(host)
			painters.append(null)
			jobs.append(null)

	func _process(_delta: float) -> void:
		var t0 := Time.get_ticks_usec()
		if loop == null:
			for c in get_tree().get_root().get_children():
				if c is GameLoop:
					loop = c
					break
		frame_ctr += 1
		for i in range(VIEWPORTS):
			var t: Tile = jobs[i]
			if t != null:
				t.frames += 1
				if _finish(t, i):
					jobs[i] = null
		var budget := _budget()
		for i in range(VIEWPORTS):
			if budget <= 0:
				break
			if jobs[i] != null:
				continue
			var t: Tile = _pop()
			if t == null:
				break
			_start(t, i)
			budget -= 1
		if atlas_dirty and _upload_due():
			_upload()
		_tm("process", Time.get_ticks_usec() - t0)

	func _playing() -> bool:
		if state_provider.is_valid():
			return bool(state_provider.call())
		return loop != null and is_instance_valid(loop) and int(loop.get("state")) == GS_PLAYING

	func _budget() -> int:
		if not _playing():
			return PAUSE_BUDGET
		if not battle_first:
			return 0
		if battle_every <= 1:
			return BATTLE_BUDGET
		return VIEWPORTS if frame_ctr % battle_every == 0 else 0

	func _upload_due() -> bool:
		# 搬移当帧必传（层下一步就按新原点重写实例）；非战斗或未开限频每帧可传；战斗中按间隔。
		if upload_force or upload_gap < 0 or not _playing():
			return true
		return Time.get_ticks_msec() - last_upload_msec >= upload_gap

	func _upload() -> void:
		var t0 := Time.get_ticks_usec()
		atlas_tex.update(atlas_img)
		_tm("upload", Time.get_ticks_usec() - t0)
		atlas_dirty = false
		upload_force = false
		last_upload_msec = Time.get_ticks_msec()
		upload_n += 1
		for t in upload_wait:
			if t.state == ST_WAIT_UPLOAD:
				t.state = ST_READY
				t.ready_msec = last_upload_msec
		upload_wait.clear()

	func _pop() -> Tile:
		while not queue.is_empty():
			var t: Tile = queue.pop_front()
			if t.state == ST_PENDING:
				return t
		return null

	func _pick_cell(p_t: Tile, p_box: Rect2) -> int:
		var best_i := -1
		var best_k := 0.0
		for ci in range(p_t.cells.size()):
			var c: Vector2i = p_t.cells[ci]
			var k := minf(minf(float(c.x) / p_box.size.x, float(c.y) / p_box.size.y), KMAX)
			if k >= 1.0:
				return ci
			if k > best_k:
				best_k = k
				best_i = ci
		return best_i

	func _start(p_t: Tile, p_i: int) -> void:
		paint_calls += 1
		if DisplayServer.get_name() == "headless" and not provider.is_valid():
			_fail(p_t)                          # 无渲染器：直接判失败，窗口回落即时绘制
			return
		if provider.is_valid():
			# 测试桩：不出图，供料为贴图即记就绪（取最小候选格，省图集）
			var stub: Variant = provider.call(p_t.key)
			if not (stub is Texture2D) or not _reserve(p_t, 0,
					Rect2(-8.0, -8.0, 16.0, 16.0), 1.0, 1.0):
				_fail(p_t)
			else:
				p_t.state = ST_READY
				p_t.ready_msec = Time.get_ticks_msec()
				baked_n += 1
			return
		var t0 := Time.get_ticks_usec()
		var info: Variant = p_t.paint.call(hosts[p_i])
		if info is Dictionary and (info as Dictionary).get("cancel", false):
			_drop(p_t)                             # 登记方出图前已释放：撤销这一格，不计失败、不进冷却
			return
		if not (info is Dictionary) or not (info.get("node") is Node2D) \
				or not (info.get("box") is Rect2):
			_fail(p_t, "bad_paint")
			return
		var node: Node2D = info["node"]
		var box: Rect2 = info["box"]
		var unit: float = float(info.get("unit", 1.0))
		if box.size.x <= 0.0 or box.size.y <= 0.0 or unit <= 0.0:
			_fail(p_t, "bad_box")
			return
		var ci := _pick_cell(p_t, box)
		if ci < 0:
			_fail(p_t, "no_cell")
			return
		# k 须按候选格算——p_t.cell 要到 _reserve 成功后才定
		var cell: Vector2i = p_t.cells[ci]
		var k := minf(minf(float(cell.x) / box.size.x, float(cell.y) / box.size.y), KMAX)
		if not _reserve(p_t, ci, box, k, unit):
			_fail(p_t, "no_room")
			return
		var host := hosts[p_i]
		for c in host.get_children():
			if c != node:
				(c as Node2D).visible = false       # 换画笔：上一把留在挂点下只藏不摘
		if node.get_parent() != host:
			if node.get_parent() != null:
				node.get_parent().remove_child(node)
			host.add_child(node)
		vps[p_i].size = p_t.cell
		node.visible = true
		node.scale = Vector2(p_t.k, p_t.k)
		node.position = Vector2(p_t.cell) * 0.5 - box.get_center() * p_t.k
		node.queue_redraw()
		vps[p_i].render_target_update_mode = SubViewport.UPDATE_ONCE
		painters[p_i] = node
		p_t.state = ST_INFLIGHT
		p_t.frames = 0
		jobs[p_i] = p_t
		_tm("paint", Time.get_ticks_usec() - t0)

	func _reserve(p_t: Tile, p_ci: int, p_box: Rect2, p_k: float, p_unit: float = 1.0) -> bool:
		var cell: Vector2i = p_t.cells[p_ci]
		var rect := alloc.alloc(cell.x / UNIT, cell.y / UNIT)
		if rect.size == Vector2i.ZERO:
			rect = compact(cell)                  # 搬移时先给本格留位，否则图集被旧格占满后新格永远排不进
		if rect.size == Vector2i.ZERO:
			return false
		p_t.cell = cell
		p_t.rect = Rect2i(rect.position * UNIT, cell)
		p_t.box = p_box
		p_t.k = maxf(p_k, 0.001)
		p_t.unit = p_unit
		_place_tile(p_t)
		return true

	func _finish(p_t: Tile, p_i: int) -> bool:
		if p_t.state != ST_INFLIGHT:
			return true                            # 图集搬移时被作废的在烘格：出图丢弃
		if p_t.frames < 1:
			return false
		var t0 := Time.get_ticks_usec()
		var img: Image = vps[p_i].get_texture().get_image()
		if img == null:
			if p_t.frames >= RENDER_TIMEOUT:
				_fail(p_t, "no_image")
				return true
			return false
		if img.is_compressed():
			img.decompress()
		if img.get_format() != Image.FORMAT_RGBA8:
			img.convert(Image.FORMAT_RGBA8)
		_tm("read", Time.get_ticks_usec() - t0)
		var w := img.get_width()
		var h := img.get_height()
		if w != p_t.cell.x or h != p_t.cell.y:
			_fail(p_t, "size %dx%d != %s" % [w, h, str(p_t.cell)])
			return true
		t0 = Time.get_ticks_usec()
		var max_a := 0
		var y := 0
		while y < h:
			var x := 0
			while x < w:
				var a := img.get_pixel(x, y).a8
				if a > max_a:
					max_a = a
				x += 4
			y += 4
		_tm("scan", Time.get_ticks_usec() - t0)
		if max_a == 0:
			_fail(p_t, "empty")
			return true
		t0 = Time.get_ticks_usec()
		atlas_img.blit_rect(img, Rect2i(0, 0, w, h), p_t.rect.position)
		_tm("blit", Time.get_ticks_usec() - t0)
		atlas_dirty = true
		if painters[p_i] != null and is_instance_valid(painters[p_i]):
			painters[p_i].visible = false
		p_t.state = ST_WAIT_UPLOAD               # 本帧 _process 尾部若该上传则就地转就绪
		upload_wait.append(p_t)
		baked_n += 1
		return true

	func _fail(p_t: Tile, p_reason: String = "") -> void:
		p_t.fail_reason = p_reason
		if p_t.rect.size != Vector2i.ZERO:
			alloc.release(Rect2i(p_t.rect.position / UNIT, p_t.rect.size / UNIT))
			p_t.rect = Rect2i()
		p_t.state = ST_FAILED
		p_t.fails += 1
		p_t.fail_msec = Time.get_ticks_msec()

	func request_tile(p_key: String, p_paint: Callable, p_cells: Array, p_true_ref: float) -> void:
		var t: Tile = tiles.get(p_key)
		if t != null:
			if t.state == ST_FAILED:
				# 失败格改认这次登记的画笔（上一位登记者可能早已释放）再排重试
				t.paint = p_paint
				t.painter_obj = p_paint.get_object() as RefCounted
				t.cells = p_cells.duplicate()
				t.true_ref = p_true_ref
			retry(t)
			return
		t = Tile.new()
		t.key = p_key
		t.paint = p_paint
		t.painter_obj = p_paint.get_object() as RefCounted
		t.cells = p_cells.duplicate()
		t.true_ref = p_true_ref
		t.id = free_ids.pop_back() if not free_ids.is_empty() else ids.size()
		if t.id == ids.size():
			ids.append(t)
		else:
			ids[t.id] = t
		tiles[p_key] = t
		queue.append(t)

	func retry(p_t: Tile) -> void:
		if p_t.state != ST_FAILED:
			return
		if Time.get_ticks_msec() - p_t.fail_msec < FAIL_COOLDOWN_MSEC:
			return
		if p_t.fails >= MAX_FAILS:
			tiles.erase(p_t.key)                   # 放弃本格：下次登记重新建格（不永久占键）
			p_t.painter_obj = null
			free_ids.append(p_t.id)
			return
		p_t.state = ST_PENDING
		queue.append(p_t)

	func pending() -> int:
		var n := 0
		for t: Tile in ids:
			if t.state == ST_PENDING or t.state == ST_INFLIGHT:
				n += 1
		return n

	func pack_cached(p_key: String) -> TilePack:
		var s: TilePack = packs.get(p_key)
		if s != null and s.alive:
			return s
		return null

	func pack_acquire(p_key: String, p_keys: PackedStringArray) -> TilePack:
		# 键全就绪 → 建/取集合；否则返回 null（缺的键须先 request_tile）
		var s := pack_cached(p_key)
		if s != null:
			return s
		var arr := PackedInt32Array()
		arr.resize(p_keys.size())
		for i in range(p_keys.size()):
			var key := p_keys[i]
			if key == "":
				arr[i] = -1
				continue
			var t: Tile = tiles.get(key)
			if t == null or t.state != ST_READY:
				return null
			arr[i] = t.id
		s = TilePack.new()
		s.key = p_key
		s.tiles = arr
		packs[p_key] = s
		return s

	func _nearest_ready(p_key: String) -> String:
		# 同族（键最后一段之前全同）、最后一段（缩放档 / 半径档）数值最近的就绪格；没有则空串
		var cut := p_key.rfind("|")
		if cut < 0:
			return ""
		var prefix := p_key.substr(0, cut + 1)
		var want := int(p_key.substr(cut + 1))
		var best := ""
		var best_d := 1 << 30
		for k: String in tiles:
			if not k.begins_with(prefix):
				continue
			var t: Tile = tiles[k]
			if t.state != ST_READY:
				continue
			var d := absi(int(k.substr(cut + 1)) - want)
			if d < best_d:
				best_d = d
				best = k
		return best

	func pack_similar(p_exact: String, p_keys: PackedStringArray) -> TilePack:
		# 精确键未就绪时的近似集合：各部件换同族最近档的就绪格。实例按当前半径出缩放，
		# 换档只差清晰度不差大小位置——新键还在烘 / 等上传的窗口不至于回落即时绘制。
		var s: TilePack = similar.get(p_exact)
		if s != null and s.alive:
			return s
		var keys := PackedStringArray()
		keys.resize(p_keys.size())
		for i in range(p_keys.size()):
			if p_keys[i] == "":
				keys[i] = ""
				continue
			keys[i] = _nearest_ready(p_keys[i])
			if keys[i] == "":
				return null
		s = pack_acquire("|".join(keys), keys)
		similar[p_exact] = s
		return s

	func _drop(p_t: Tile) -> void:
		# 登记方已释放的待烘格：键让出（下一位登记者带着自己的画笔重新建格），格号回收
		p_t.state = ST_EVICTED
		p_t.paint = Callable()
		p_t.painter_obj = null
		tiles.erase(p_t.key)
		free_ids.append(p_t.id)

	func _evict(p_t: Tile) -> void:
		# 图集搬移时放不下：丢格不记失败，放掉画笔引用
		p_t.state = ST_EVICTED
		p_t.rect = Rect2i()
		p_t.paint = Callable()
		p_t.painter_obj = null
		tiles.erase(p_t.key)
		free_ids.append(p_t.id)
		evicted_n += 1

	func _exp2i(p_v: int) -> int:
		var e := 0
		while (1 << e) < p_v:
			e += 1
		return e

	func _place_tile(p_t: Tile) -> void:
		# 盒心按画笔 px 存（刀体 = 表盒 × q），后面两项才乘 unit——层里 origin = pos + R·盒心 × (项2×p_size)
		var o := p_t.id * 12
		while place.size() < o + 12:
			place.append(0.0)
		var u := p_t.unit
		place[o] = p_t.box.get_center().x
		place[o + 1] = p_t.box.get_center().y
		place[o + 2] = p_t.true_ref * u
		place[o + 3] = p_t.true_ref * u / p_t.k
		place[o + 4] = float(p_t.cell.x)
		place[o + 5] = float(p_t.cell.y)
		place[o + 6] = float(p_t.rect.position.x) / float(ATLAS_W)
		place[o + 7] = float(p_t.rect.position.y) / float(ATLAS_H)
		place[o + 8] = float(_exp2i(p_t.cell.x) + 16 * _exp2i(p_t.cell.y)) / 256.0

	func compact(p_reserve: Vector2i = Vector2i.ZERO) -> Rect2i:
		var t0 := Time.get_ticks_usec()
		# 丢无人引用的格，其余按面积降序搬进新图集（像素整块拷贝，不重烘）。
		# 已烘好但暂无人用的格按「新近烘好的先留」尽量留下——开战前预登记、还没开窗的键
		# 不至于一搬移就全丢再重烘。
		for t: Tile in ids:
			t.holders = 0
		var live_packs: Array = []
		for s: TilePack in packs.values():
			if s.holders > 0:
				live_packs.append(s)
		for layer: Node in layers.values():
			if is_instance_valid(layer):
				layer.call(&"collect_live_packs", live_packs)
		for s: TilePack in live_packs:
			for id in s.tiles:
				if id >= 0:
					(ids[id] as Tile).holders += 1
		var keep: Array[Tile] = []
		var spare: Array[Tile] = []
		for t: Tile in ids:
			if t.holders > 0 or t.state == ST_PENDING or t.state == ST_INFLIGHT \
					or t.state == ST_WAIT_UPLOAD:
				keep.append(t)
			elif t.state == ST_READY:
				spare.append(t)
		keep.sort_custom(func(a: Tile, b: Tile) -> bool:
			return a.rect.get_area() > b.rect.get_area())
		spare.sort_custom(func(a: Tile, b: Tile) -> bool:
			return a.ready_msec > b.ready_msec)
		var old_img := atlas_img
		var na := Alloc.new()
		var held := Rect2i()
		if p_reserve != Vector2i.ZERO:
			held = na.alloc(p_reserve.x / UNIT, p_reserve.y / UNIT)
		var img := Image.create(ATLAS_W, ATLAS_H, false, Image.FORMAT_RGBA8)
		var order: Array[Tile] = []
		order.append_array(keep)
		order.append_array(spare)
		var spare_cap := int(float(ATLAS_W * ATLAS_H) * SPARE_KEEP_RATIO)
		var used_area := held.get_area()
		for t in order:
			if t.rect.size == Vector2i.ZERO:
				continue                          # 尚未选格的待烘键不占位
			# 无人引用的已烘格占到上限就丢：留出余量，免得每来一个新键就搬一次图集
			if t.holders == 0 and t.state == ST_READY and used_area + t.rect.get_area() > spare_cap:
				_evict(t)
				continue
			var rect := na.alloc(t.cell.x / UNIT, t.cell.y / UNIT)
			if rect.size == Vector2i.ZERO:
				_evict(t)                         # 搬不进的已烘格作废（引用它的集合随之失效）
				continue
			var pos := rect.position * UNIT
			if t.state == ST_READY or t.state == ST_WAIT_UPLOAD:
				img.blit_rect(old_img, Rect2i(t.rect.position, t.cell), pos)
			t.rect = Rect2i(pos, t.cell)
			used_area += t.rect.get_area()
			_place_tile(t)
		for s: TilePack in packs.values():
			for id in s.tiles:
				if id >= 0 and (ids[id] as Tile).state >= ST_FAILED:
					s.alive = false
					break
		for k in packs.keys():
			if not (packs[k] as TilePack).alive:
				packs.erase(k)
		for k in similar.keys():
			if not (similar[k] as TilePack).alive:
				similar.erase(k)
		alloc = na
		atlas_img = img
		atlas_dirty = true
		upload_force = true                      # 本帧 _process 尾部必传
		atlas_gen += 1
		compactions += 1
		_tm("compact", Time.get_ticks_usec() - t0)
		return held

	func stats() -> Dictionary:
		var ready := 0
		var failed := 0
		var evicted := 0
		var reason := ""
		for t: Tile in ids:
			if t.state == ST_READY:
				ready += 1
			elif t.state == ST_FAILED and tiles.has(t.key):   # 放弃重试的旧记录不再算在失败里
				failed += 1
				if reason == "" and t.fail_reason != "":
					reason = t.key + ": " + t.fail_reason
			elif t.state == ST_EVICTED:
				evicted += 1
		return {"ready": ready, "failed": failed, "evicted": evicted,
			"wait_upload": upload_wait.size(), "uploads": upload_n, "fallback_hits": fallback_hits,
			"pending": pending(), "baked": baked_n, "paints": paint_calls, "last_fail": reason,
			"compactions": compactions, "timing": timing()}

	func timing() -> Dictionary:
		var out := {}
		for k: String in tm:
			var e: Array = tm[k]
			out[k] = {"n": int(e[1]), "mean_us": float(e[0]) / float(maxi(int(e[1]), 1)),
				"max_us": int(e[2])}
		return out


static var bake_override: int = -1             # -1 自动（手机；电脑保帧开且有渲染器同走）/ 0 强关 / 1 强开
static var in_battle_first_bake := true:
	set(p_v):
		in_battle_first_bake = p_v
		if _node() != null:
			_node().battle_first = p_v
static var bake_provider_override: Callable:
	set(p_v):
		bake_provider_override = p_v
		if _node() != null:
			_node().provider = p_v
static var state_provider_override: Callable:
	set(p_v):
		state_provider_override = p_v
		if _node() != null:
			_node().state_provider = p_v

static var battle_bake_frames: int = BATTLE_BATCH_FRAMES:
	set(p_v):
		battle_bake_frames = p_v
		if _node() != null:
			_node().battle_every = p_v
static var upload_gap_msec: int = UPLOAD_GAP_MSEC:
	set(p_v):
		upload_gap_msec = p_v
		if _node() != null:
			_node().upload_gap = p_v

static var _bake: Bake = null


static func desktop_auto_on() -> bool:
	# 电脑自动档 = 电脑上保帧模式开着且有渲染器（近战烘焙与手机同走）；无头没有渲染器、出图必失败，所以不算
	return not GameConfig.is_mobile() and PerfGovernor.boost_mode() \
			and DisplayServer.get_name() != "headless"


static func bake_on() -> bool:
	if bake_override == 0:
		return false
	if bake_override == 1:
		return true
	return GameConfig.is_mobile() or desktop_auto_on()


static func bake_key(p_part, p_style, p_tint: Color, p_transcended: bool, p_crystal: bool,
		p_quality: int, p_scale_step: int) -> String:
	# 格键：部件 × 刀样式 × 染色（8 位量化）× 质变 × 水晶路径 × 特效质量档 × 缩放档
	return "S%s|%s|%08x|%d|%d|%d|%d" % [str(p_part), str(p_style), p_tint.to_rgba32(),
		1 if p_transcended else 0, 1 if p_crystal else 0, p_quality, p_scale_step]


static func tint8(p_c: Color) -> Color:
	# 键里的 8 位量化色还原（画笔按量化色画——同键必同图）
	var v := p_c.to_rgba32()
	return Color(float((v >> 24) & 255) / 255.0, float((v >> 16) & 255) / 255.0,
		float((v >> 8) & 255) / 255.0, float(v & 255) / 255.0)


static func _node() -> Bake:
	if _bake != null and is_instance_valid(_bake):
		return _bake
	if not Engine.is_editor_hint():
		var tree := Engine.get_main_loop() as SceneTree
		if tree != null:
			_bake = Bake.new()
			_bake.name = "MeleeBake"
			_bake.battle_first = in_battle_first_bake
			_bake.battle_every = battle_bake_frames
			_bake.upload_gap = upload_gap_msec
			_bake.provider = bake_provider_override
			_bake.state_provider = state_provider_override
			tree.root.add_child.call_deferred(_bake)
	return _bake


static func request_tile(p_key: String, p_paint: Callable, p_cells: Array,
		p_true_ref: float = 1.0) -> void:
	# 登记一格。p_paint: func(p_host: Node2D) -> Dictionary {node: Node2D, box: Rect2}
	#（box = 画笔局部系内容包围盒，缩放 1）；p_cells = 候选格尺寸（Vector2i，小到大）。
	_node().request_tile(p_key, p_paint, p_cells, p_true_ref)


static func request(p_keys: Array) -> int:
	# 已登记过的键保活/重试（未知键忽略）；返回其中尚未就绪的键数
	var n := 0
	var b := _node()
	for k in p_keys:
		var t: Tile = b.tiles.get(String(k))
		if t == null:
			n += 1
			continue
		b.retry(t)
		if t.state != ST_READY:
			n += 1
	return n


static func tile_state(p_key: String) -> int:
	var t: Tile = _node().tiles.get(p_key)
	return ST_FAILED if t == null else t.state


static func is_ready(p_key: String) -> bool:
	var t: Tile = _node().tiles.get(p_key)
	return t != null and t.state == ST_READY


static func pending() -> int:
	return _node().pending()


static func tex(p_key: String) -> Texture2D:
	var b := _node()
	var t: Tile = b.tiles.get(p_key)
	return b.atlas_tex if t != null and t.state == ST_READY else null


static func atlas(p_host_key: String = "") -> Texture2D:
	return _node().atlas_tex


static func atlas_gen() -> int:
	return _bake.atlas_gen if _bake != null and is_instance_valid(_bake) else 0


static func place() -> PackedFloat32Array:
	# 每格 12 浮点：[盒心x, 盒心y, 每 p_size 单位的画笔 px, 前项/k, 格宽, 格高, 原点u, 原点v, 尺寸码, 0, 0, 0]
	return _node().place


static func stats() -> Dictionary:
	return _node().stats()


static func fallback_hit() -> void:
	_node().fallback_hits += 1


static func tile_id(p_key: String) -> int:
	var t: Tile = _node().tiles.get(p_key)
	return t.id if t != null else -1


static func tile_rect(p_key: String) -> Rect2i:
	var t: Tile = _node().tiles.get(p_key)
	return t.rect if t != null else Rect2i()


static func pack_cached(p_key: String) -> TilePack:
	return _node().pack_cached(p_key)


static func pack_acquire(p_key: String, p_keys: PackedStringArray) -> TilePack:
	return _node().pack_acquire(p_key, p_keys)


static func pack_similar(p_exact: String, p_keys: PackedStringArray) -> TilePack:
	return _node().pack_similar(p_exact, p_keys)


static func pack_hold(p_pack: TilePack) -> void:
	if p_pack != null:
		p_pack.holders += 1


static func pack_release(p_pack: TilePack) -> void:
	if p_pack != null:
		p_pack.holders -= 1


static func layer_track(p_layer: Node) -> void:
	_node().layers[p_layer.get_instance_id()] = p_layer


static func layer_untrack(p_layer: Node) -> void:
	_node().layers.erase(p_layer.get_instance_id())


static func reset_for_tests() -> void:
	if _bake != null and is_instance_valid(_bake):
		_bake.queue_free()
	_bake = null
