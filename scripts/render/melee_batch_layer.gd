# scripts/render/melee_batch_layer.gd
# R301：宿主绘制节点。一个 MultiMeshInstance2D 把本宿主的刀窗/力场部件按 MeleeBake 的图集格
# 画出来。实例变换只在 tick（物理步）里由 write 写入；_process 每渲染帧至多整包上传一次——
# 门的忙等注入落在冲刷哨兵之后，_process 里的逐实例循环会被固定地板吞掉、测不到。
# 不声明 class_name（纪律同 melee_bake.gd）。
extends Node2D

const Bake := preload("res://scripts/render/melee_bake.gd")

# 实例颜色：rg = 格原点（图集 UV），b = (log2 格宽 + 16 × log2 格高) / 256，a = 透明度。
# 图集按预乘 alpha 存（透明底 SubViewport 的出图就是预乘的），采样后乘实例透明度直接叠加。
const SHADER_CODE := "
shader_type canvas_item;
render_mode unshaded, blend_premul_alpha;

void vertex() {
	float code = floor(COLOR.b * 256.0 + 0.5);
	float ly = floor(code / 16.0);
	float lx = code - ly * 16.0;
	vec2 cell = exp2(vec2(lx, ly));
	// QuadMesh 的 UV.y=0 在下沿（格图第 0 行在上），这里翻回来
	UV = (COLOR.rg * vec2(2048.0, 2048.0) + vec2(0.5) + vec2(UV.x, 1.0 - UV.y) * (cell - vec2(1.0))) / vec2(2048.0, 2048.0);
	COLOR = vec4(1.0, 1.0, 1.0, COLOR.a);
}

void fragment() {
	// gl_compatibility 4.3 实测：片元输出按 (rgb·a, a²) 进混色，半透明内容会被压暗一次，先开方抵消
	vec4 t = texture(TEXTURE, UV);
	float a = sqrt(max(t.a * COLOR.a, 0.0));
	COLOR = vec4(t.rgb / max(t.a, 1e-5) * a, a);
}
"

const WINDOW_PARTS := 6                          # 一个刀窗的部件数（= ArcSlash.PART_COUNT：拖尾残影刀 0/1、前导残影刀 0/1、本体刀、刀尖弧光）
static var per_frame_loop_iters: int = 0       # _process 内循环迭代数（应恒为 0）
static var _material_res: ShaderMaterial = null

var kind: StringName = &"arc"                  # arc（挥斩）/ field（力场）——commands_per_step 分项用
var _mm: MultiMesh = null
var _mmi: MultiMeshInstance2D = null
var _buf: PackedFloat32Array = PackedFloat32Array()
var _count: int = 0
var _dirty: bool = false
var _tile_of: PackedInt32Array = PackedInt32Array()   # 每实例当前引用的格号（-1 = 空）
var _packs: Array = []                         # 槽位持有的图集格集合（图集搬移期保活）
var _color_gen: int = -1


func setup(p_count: int, p_kind: StringName, p_slots: int = 0) -> void:
	kind = p_kind
	_count = p_count
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_2D
	mm.use_colors = true          # 必须先于 instance_count——后开则实例颜色到不了着色器（A-T0 ③b）
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	mm.mesh = quad
	mm.instance_count = p_count
	_buf.resize(p_count * 12)
	mm.buffer = _buf
	_mm = mm
	_tile_of.resize(p_count)
	_packs.resize(p_slots)
	for i in range(p_count):
		_tile_of[i] = -1
	var mmi := MultiMeshInstance2D.new()
	mmi.name = "MMI"
	mmi.multimesh = mm
	mmi.texture = Bake.atlas()
	mmi.material = _material()
	_mmi = mmi
	add_child(mmi)


static func _material() -> ShaderMaterial:
	if _material_res == null:
		var sh := Shader.new()
		sh.code = SHADER_CODE
		_material_res = ShaderMaterial.new()
		_material_res.shader = sh
	return _material_res


func _enter_tree() -> void:
	Bake.layer_track(self)


func _exit_tree() -> void:
	Bake.layer_untrack(self)


func write(p_i: int, p_pos: Vector2, p_rot: float, p_size: float, p_tile: int,
		p_alpha: float) -> void:
	# 单实例写入。p_size = 该部件的真实尺寸基准（刀体 = 视觉缩放、刀尖 = 判定半径、其余 = 1）；
	# 格内容以盒心对齐 p_pos，绕 p_rot 旋转。p_tile < 0 = 该实例清空。
	if p_i < 0 or p_i >= _count:
		return
	var o := p_i * 12
	if p_tile < 0:
		_buf[o] = 0.0
		_buf[o + 1] = 0.0
		_buf[o + 4] = 0.0
		_buf[o + 5] = 0.0
		_tile_of[p_i] = -1                     # 不复位则再写同格号时跳过颜色（图集搬移后格原点已变）
		_dirty = true
		return
	var p := Bake.place()
	var t := p_tile * 12
	if t + 9 > p.size():
		return                                    # 格号已不在当前图集（烘焙节点重建后残留的旧集合）
	var tr := p[t + 2] * p_size
	var cs := cos(p_rot)
	var sn := sin(p_rot)
	var bx := p[t] * tr
	var by := p[t + 1] * tr
	var sx := p[t + 4] * p[t + 3] * p_size
	var sy := p[t + 5] * p[t + 3] * p_size
	# 实例缓冲每实例 12 浮点，按行存：[x.x, y.x, 0, 原点x, x.y, y.y, 0, 原点y, r, g, b, a]
	#（A-T0 T4 实测 x=(0.6,0.8) y=(-0.8,0.6) → [0.6,-0.8,0,11,0.8,0.6,0,22]——按列存会把旋转镜像）
	_buf[o] = cs * sx
	_buf[o + 1] = -sn * sy
	_buf[o + 3] = p_pos.x + bx * cs - by * sn
	_buf[o + 4] = sn * sx
	_buf[o + 5] = cs * sy
	_buf[o + 7] = p_pos.y + bx * sn + by * cs
	_buf[o + 11] = p_alpha
	if _tile_of[p_i] != p_tile:
		_buf[o + 8] = p[t + 6]
		_buf[o + 9] = p[t + 7]
		_buf[o + 10] = p[t + 8]
		_tile_of[p_i] = p_tile
	_dirty = true


func write_window(p_base: int, p_pos: Vector2, p_bscale: float, p_sweep: float, p_tip_rot: float,
		p_tip_size: float, p_rot: Array[float], p_trail_drawn: int, p_lead_drawn: int,
		p_tiles: PackedInt32Array) -> void:
	# 整窗批量写：p_base 起 6 个部件（ArcSlash.PART_*：拖尾残影刀 0/1、前导残影刀 0/1、本体刀、刀尖弧光）的
	# 旋转 / 尺寸 / 格号 / 透明度按 ArcSlash._pose_write 的同一规则定，没画的部件清空，逐部件与 write 同逻辑同序。
	# 之后函数体会换成原生实现而调用点不动，所以部件的书写规则全收在这里、调用方只传算好的姿态。
	var p := PackedFloat32Array()
	var got_p := false
	for k in range(WINDOW_PARTS):
		var i := p_base + k
		if i < 0 or i >= _count:
			continue
		var rot := 0.0
		var size := 0.0
		var tile := -1
		if k < 2:
			if k < p_trail_drawn:
				rot = p_rot[k]
				size = p_bscale
				tile = p_tiles[k]
		elif k < 4:
			if k - 2 < p_lead_drawn:
				rot = p_rot[k]
				size = p_bscale
				tile = p_tiles[k]
		elif k == 4:
			rot = p_sweep
			size = p_bscale
			tile = p_tiles[4]
		else:
			rot = p_tip_rot
			size = p_tip_size
			tile = p_tiles[5]
		var o := i * 12
		if tile < 0:
			_buf[o] = 0.0
			_buf[o + 1] = 0.0
			_buf[o + 4] = 0.0
			_buf[o + 5] = 0.0
			_tile_of[i] = -1                     # 同 write：不复位则再写同格号时跳过颜色
			_dirty = true
			continue
		if not got_p:
			p = Bake.place()                     # 同 write：清空分支不取摆放表
			got_p = true
		var t := tile * 12
		if t + 9 > p.size():
			continue                            # 格号已不在当前图集
		var tr := p[t + 2] * size
		var cs := cos(rot)
		var sn := sin(rot)
		var bx := p[t] * tr
		var by := p[t + 1] * tr
		var sx := p[t + 4] * p[t + 3] * size
		var sy := p[t + 5] * p[t + 3] * size
		_buf[o] = cs * sx
		_buf[o + 1] = -sn * sy
		_buf[o + 3] = p_pos.x + bx * cs - by * sn
		_buf[o + 4] = sn * sx
		_buf[o + 5] = cs * sy
		_buf[o + 7] = p_pos.y + bx * sn + by * cs
		_buf[o + 11] = 1.0
		if _tile_of[i] != tile:
			_buf[o + 8] = p[t + 6]
			_buf[o + 9] = p[t + 7]
			_buf[o + 10] = p[t + 8]
			_tile_of[i] = tile
		_dirty = true


func _process(_delta: float) -> void:
	if _dirty:
		_mm.buffer = _buf
		_dirty = false


func _physics_process(_delta: float) -> void:
	var gen := Bake.atlas_gen()
	if gen != _color_gen:
		_color_gen = gen
		_rewrite_colors()


func _rewrite_colors() -> void:
	# 图集搬移后格原点变了——按每实例现引用的格号重写颜色（在物理步里做，不进 _process）
	var p := Bake.place()
	for i in range(_count):
		var id := _tile_of[i]
		if id >= 0 and id * 12 + 9 <= p.size():
			var o := i * 12
			_buf[o + 8] = p[id * 12 + 6]
			_buf[o + 9] = p[id * 12 + 7]
			_buf[o + 10] = p[id * 12 + 8]
	_dirty = true


func note_pack(p_slot: int, p_pack) -> void:
	if p_slot >= 0 and p_slot < _packs.size():
		_packs[p_slot] = p_pack


func collect_live_packs(p_out: Array) -> void:
	for s in _packs:
		if s != null and s.alive and not p_out.has(s):
			p_out.append(s)


static func commands_per_step() -> Dictionary:
	# 每步绘制命令条数：{arc, field, label, fallback, sprites, total}
	# arc/field = 在画的宿主绘制节点数；label = 力场数值标注节点数；
	# fallback = 仍走脚本绘制的刀窗/力场折算条数；sprites = 力场下可见 Sprite2D 数（仅披露）。
	var out := {"arc": 0, "field": 0, "label": 0, "fallback": 0, "sprites": 0, "total": 0}
	var tree := Engine.get_main_loop() as SceneTree
	if tree != null:
		_walk(tree.root, out)
	out["total"] = int(out["arc"]) + int(out["field"]) + int(out["label"]) + int(out["fallback"])
	return out


static func _walk(p_node: Node, p_out: Dictionary) -> void:
	if p_node is SubViewport:
		return
	if p_node is ArcSlash:
		var a := p_node as ArcSlash
		if a.visible and a.window_left > 0.0 and not a._baked_on:
			p_out["fallback"] = int(p_out["fallback"]) + a.immediate_command_count()
	elif p_node is OrbitField:
		var f := p_node as OrbitField
		if f.visible:
			if f._baked_on:
				p_out["label"] = int(p_out["label"]) + 1   # 实体在子节点 FieldLayer（下面按节点计）
			else:
				p_out["fallback"] = int(p_out["fallback"]) + f.immediate_command_count()
		for c in f.get_children():
			if c is Sprite2D and (c as Sprite2D).visible:
				p_out["sprites"] = int(p_out["sprites"]) + 1
	elif p_node.has_method(&"write") and p_node.has_method(&"collect_live_packs"):
		var layer := p_node as Node2D
		if layer.visible and layer._mmi != null and layer._mmi.visible:
			if layer.kind == &"field":
				p_out["field"] = int(p_out["field"]) + 1
			else:
				p_out["arc"] = int(p_out["arc"]) + 1
	for c in p_node.get_children():
		_walk(c, p_out)
