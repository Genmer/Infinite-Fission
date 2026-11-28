# tests/qa_r302_e2_diag_cases.gd —— M2-E2 观测补齐用例体。
# 夹具：DiagStub（qa_r293 同款最小桩）+ 真 DamagePipeline 开态小夹具（qa_r301_m1_queue
# 的 StubTarget/注入写法）。守恒式口径：累入 = 累落 + 累弃 + 队深；累顺 = 累冲 + 累弃。
extends RefCounted

# 累计段 14 键（键序冻结——与 debug_stats.gd 行尾拼接顺序一致）
const M2_KEYS := [" 累入", " 累落", " 累冲", " 累弃", " 累顺", " 累直结", " 累闸停", " 累超载",
	" 累派顺", " 累派弃", " 累队峰", " 累延峰", " 累专用落", " 队深"]
# gate/r301_gate.py DIAG_KEYS 同款 9 键（取法 ' '+键+数字 首匹配）
const GATE_KEYS := ["结", "顺", "冲", "弃", "反应", "直结", "时间闸停", "队峰", "延峰"]
# 挂件 v3 S 行列名（含 sec，与 steps_hook.gd COLS / r301_steps.py NAMES 冻结一致）
const S_NAMES := ["sec", "pf", "tus", "st", "pc", "spin", "draw", "x", "tier", "load", "state",
	"entry", "player", "mv", "wp", "shard", "net", "proj", "enemy", "wave", "cdrain", "fshard",
	"feel", "fx", "disp", "popup", "ui", "open", "other",
	"slot", "q", "enq", "enq_a", "enq_p", "enq_r", "lnd", "lnd_a", "lnd_p", "lnd_r", "drp", "qage",
	"wait", "w1", "w2", "w3", "w4", "w5", "w6", "w7", "w8", "w9", "wO",
	"n_set", "n_def", "n_flu", "n_stl", "n_dead", "n_reu", "n_ovr", "n_rxn", "n_dpe",
	"l_ctx", "l_chk", "l_core", "l_apl", "l_done", "l_rel", "l_n", "l_all", "hk",
	"enq_b", "enq_f", "enq_o", "lnd_b", "lnd_f", "lnd_o", "dir", "hit", "kil", "defc", "idl", "l_fast"]

var tree: SceneTree
var _pass: int = 0
var _fail: int = 0
var _targets: Array = []
var _pipe: DamagePipeline = null
var _saved := {}


# 结算目标桩：uid/dead/hitbox_r/hp 用原生字段；take_result 只扣血，不走闪白/死亡广播
class StubTarget extends Enemy:
	func take_result(p_r: DamageResult) -> void:
		if p_r == null:
			return
		hp -= p_r.final_value
		if hp <= 0.0:
			dead = true


class DiagStub extends Node:
	# 诊断行最小桩（_diag_format_line 鸭式消费面——qa_r293_fpscap DiagStub 同款）
	var state: int = 0
	var stage_probe_us: Dictionary = {}
	var stage_probe_us_peak: Dictionary = {}
	var counts: Dictionary = {}

	func diag_counts() -> Dictionary:
		return counts

	func diag_reset_stage_peaks() -> void:
		pass

	func diag_reset_stage_win_sums() -> void:
		pass


func fail_count() -> int:
	return _fail


func _check(p_name: String, p_cond: bool, p_detail: String = "") -> void:
	if p_cond:
		_pass += 1
		print("  PASS | %s" % p_name)
	else:
		_fail += 1
		print("  FAIL | %s（%s）" % [p_name, p_detail])


func run(p_tree: SceneTree) -> void:
	tree = p_tree
	_t1_diag_segment()
	_t2_pipeline_conservation()
	_t3_gate_keys()
	_t4_texbake()
	_t5_hook_rows()
	print("用例体跑完：%d/%d" % [_pass, _pass + _fail])


# ── E2-1：桩行累计段无条件在场、键序冻结、桩下全 0、紧贴入队段 ──────────────
func _t1_diag_segment() -> void:
	print("── E2-1 DIAG 行尾累计段（桩行） ──")
	var stub := DiagStub.new()
	var line: String = DebugStats._diag_format_line(stub, Time.get_ticks_msec())
	stub.free()
	var rx := RegEx.new()
	rx.compile(" 累入(\\d+) 累落(\\d+) 累冲(\\d+) 累弃(\\d+) 累顺(\\d+) 累直结(\\d+) 累闸停(\\d+) 累超载(\\d+)"
		+ " 累派顺(\\d+) 累派弃(\\d+) 累队峰(\\d+) 累延峰(\\d+) 累专用落(\\d+) 队深(\\d+)")
	var m := rx.search(line)
	_check("累计段整段匹配（14 键在场）", m != null, line.right(180))
	if m == null:
		return
	var zero := true
	for i in range(1, 15):
		if m.get_string(i) != "0":
			zero = false
	_check("桩下 14 键全 0（无计数、缺读口恒 0）", zero, line.right(180))
	var pos_ok := true
	var last := -1
	for k in M2_KEYS:
		var p := line.find(k)
		if p <= last:
			pos_ok = false
		last = p
	_check("键序冻结（14 键位置严格递增）", pos_ok, line.right(180))
	_check("新段紧贴入队段（「 其他入N落N」后即「  累入N」——段间连接空格+段首空格）", line.contains("其他入0落0  累入0"), line.right(180))
	_check("新段在行尾（无尖峰段时以 队深N 收尾）", line.ends_with("队深0"), line.right(60))


# ── E2-2：开态真管线小夹具——当步落地 + 顺延 + 跨步落地，守恒式与计数器对账 ──
func _mk_targets(p_n: int, p_uid0: int) -> void:
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	for i in range(p_n):
		var t := StubTarget.new()
		t.uid = p_uid0 + i
		t.hitbox_r = 12.0
		t.hp = 100000.0
		t.max_hp = 100000.0
		t.position = Vector2(360.0 + 40.0 * float(i), 640.0)
		tree.root.add_child(t)
		_targets.append(t)


func _mk_ctx(p_src: int, p_tgt: StubTarget, p_frame: int, p_base: float) -> DamageContext:
	var c := DamageContext.make()
	c.source_uid = p_src
	c.target = p_tgt
	c.target_uid = p_tgt.uid
	c.frame_stamp = p_frame
	c.base_atk = p_base
	c.pos = p_tgt.position
	return c


func _begin(p_frame: int) -> void:
	GameConfig.frame_stamp = p_frame
	_pipe.begin_frame(p_frame, true)


func _set_statics(p_budget: int) -> void:
	DamagePipeline.settle_budget_override = p_budget
	DamagePipeline.queue_override = 1          # 强制开态（Q1 真值表：override=1 → 真）
	DamagePipeline.landing_cap_override = -1
	DamagePipeline.stale_force_cap = -1
	DamagePipeline.time_gate_override = -1
	DamagePipeline.time_gate_factor = 1.0
	DamagePipeline.flush_deadline_us = 11000
	DamagePipeline.land_probe = false
	PerfGovernor.boost_override = -1
	PerfGovernor.mode_override = -1
	GameConfig.mobile_override = -1


func _m2_vals(p_line: String) -> Dictionary:
	var out := {}
	for k in M2_KEYS:
		var m := RegEx.new()
		m.compile(" " + k.strip_edges() + "(\\d+)")
		var mm := m.search(p_line)
		out[k] = int(mm.get_string(1)) if mm != null else -1
	return out


func _t2_pipeline_conservation() -> void:
	print("── E2-2 开态小夹具守恒（当步落地/顺延/跨步落地） ──")
	_saved = {"budget": DamagePipeline.settle_budget_override, "qov": DamagePipeline.queue_override,
		"capov": DamagePipeline.landing_cap_override, "stale": DamagePipeline.stale_force_cap,
		"tgov": DamagePipeline.time_gate_override, "tgf": DamagePipeline.time_gate_factor,
		"dl": DamagePipeline.flush_deadline_us, "lp": DamagePipeline.land_probe,
		"boost": PerfGovernor.boost_override, "mov": PerfGovernor.mode_override,
		"mob": GameConfig.mobile_override}
	# 帧 100：预算 8 → 5 条全部当步落地（fresh，Q4 口径：同帧冲刷=当步落地）；帧 101：
	# 预算 0 → 3 条全顺延；帧 102：冲刷 → 3 条跨步落地（flush）——队列排空
	_set_statics(8)
	_mk_targets(5, 8100)
	_pipe = DamagePipeline.new()
	_pipe.set_rng_seed(42)
	_begin(100)
	for i in range(5):
		_pipe.resolve(_mk_ctx(8100 + i, _targets[i], 100, 20.0))
	_pipe.flush_queue()
	_pipe.end_frame()
	_set_statics(0)
	_mk_targets(3, 8200)
	_begin(101)
	for i in range(3):
		_pipe.resolve(_mk_ctx(8200 + i, _targets[i], 101, 20.0))
	_pipe.flush_queue()
	_pipe.end_frame()
	_set_statics(8)
	_begin(102)
	_pipe.flush_queue()
	_pipe.end_frame()
	var enq_c: int = DebugStats.get_counter(&"damage.settle_enqueued")
	var stub := DiagStub.new()
	var line: String = DebugStats._diag_format_line(stub, Time.get_ticks_msec())
	stub.free()
	var v := _m2_vals(line)
	_check("累入 = DebugStats.get_counter（入队 8）", v[" 累入"] == enq_c and enq_c == 8,
		"累入=%d counter=%d" % [v[" 累入"], enq_c])
	_check("累顺 = settle_deferred 计数器", v[" 累顺"] == DebugStats.get_counter(&"damage.settle_deferred"),
		"累顺=%d counter=%d" % [v[" 累顺"], DebugStats.get_counter(&"damage.settle_deferred")])
	_check("累入 = 累落 + 累弃 + 队深（队列已排空）",
		v[" 累入"] == v[" 累落"] + v[" 累弃"] + v[" 队深"], str(v))
	_check("累顺 = 累冲 + 累弃", v[" 累顺"] == v[" 累冲"] + v[" 累弃"], str(v))
	_check("累超载 = 0 且 累派弃 = 0", v[" 累超载"] == 0 and v[" 累派弃"] == 0, str(v))
	_check("累专用落 ≤ 累落", v[" 累专用落"] <= v[" 累落"], str(v))
	_check("累落 = settle_land_fresh + settle_flush 计数器",
		v[" 累落"] == DebugStats.get_counter(&"damage.settle_land_fresh") + DebugStats.get_counter(&"damage.settle_flush"), str(v))
	_pipe = null
	for t in _targets:
		if is_instance_valid(t):
			t.free()
	_targets.clear()
	DamagePipeline.settle_budget_override = _saved["budget"]
	DamagePipeline.queue_override = _saved["qov"]
	DamagePipeline.landing_cap_override = _saved["capov"]
	DamagePipeline.stale_force_cap = _saved["stale"]
	DamagePipeline.time_gate_override = _saved["tgov"]
	DamagePipeline.time_gate_factor = _saved["tgf"]
	DamagePipeline.flush_deadline_us = _saved["dl"]
	DamagePipeline.land_probe = _saved["lp"]
	PerfGovernor.boost_override = _saved["boost"]
	PerfGovernor.mode_override = _saved["mov"]
	GameConfig.mobile_override = _saved["mob"]


# ── E2-3：gate 同款取键——新段在场与否，9 键首匹配结果逐键相同 ─────────────
func _t3_gate_keys() -> void:
	print("── E2-3 gate 取键不串扰（新段以「累」前缀避开既有键） ──")
	var head := "[0:59 P] fps60 dc900 o400 | 玩3 网1 | 余44ms 敌5 弹6 结12 自5 调1 顺3 冲9 弃4" \
		+ " 载0 刀窗0 砍0 跳字N0 跳活0 排N0 绘分-:0 加首-:0 反应2" \
		+ "  入9 队峰7 延峰5 冲µs9 时间闸停1 直结1 弧斩入3落3 弹入2落2 迸裂入0落0 反应入2落2 力场入0落0 其他入0落0"
	var m2 := "  累入11 累落4 累冲3 累弃1 累顺4 累直结1 累闸停1 累超载0 累派顺0 累派弃0 累队峰9 累延峰5 累专用落0 队深2"
	var tail := " 尖峰玩12ms"
	var line := head + m2 + tail
	var line_no_m2 := head + tail
	var ok := true
	var detail := ""
	for k in GATE_KEYS:
		var rx := RegEx.new()
		rx.compile(" " + k + "(\\d+)")
		var a := rx.search(line)
		var b := rx.search(line_no_m2)
		var va := int(a.get_string(1)) if a != null else -1
		var vb := int(b.get_string(1)) if b != null else -1
		if va != vb:
			ok = false
			detail += " %s:%d≠%d" % [k, va, vb]
	_check("9 键首匹配逐键相同（含/不含 M2 累计段）", ok, detail)
	var rx2 := RegEx.new()
	rx2.compile(" 队峰(\\d+)")
	_check("「累队峰」不抢「 队峰」首匹配（仍取入队段读数 7）",
		int(rx2.search(line).get_string(1)) == 7, "")


# ── E2-4：TEXBAKE 行前缀逐位冻结、新字段在场（源级守卫 + 实调一次） ──────────
func _t4_texbake() -> void:
	print("── E2-4 TEXBAKE 追踪行字段 ──")
	var code: String = (load("res://scripts/ui/texture_factory.gd") as GDScript).source_code
	var pfx := "TEXBAKE key=%s us=%d f=%d frame=%d"
	var p := code.find(pfx)
	_check("TEXBAKE 前缀逐位在场（_texbake_log 内）", p >= 0, "")
	if p >= 0:
		_check("前缀之后紧跟 fn/kind/in/th/via 新字段",
			code.substr(p, pfx.length() + 40).begins_with(pfx + " fn=%s kind=%s in=%d th=%d via=%s"), "")
	_check("取栈只在 ≥1000µs 分支内（平时零成本）", code.find("if p_us >= 1000:") >= 0
		and code.find("get_stack()") > code.find("if p_us >= 1000:"), "")
	_check("敌闪白调用点传 enemy_tex_flash/flash",
		code.contains('_texbake_log(key, Time.get_ticks_usec() - t0, "enemy_tex_flash", "flash")'), "")
	_check("_render 调用点传 _render/tex", code.contains('"_render", "tex")'), "")
	_check("_render_keep 调用点传 _render_keep/tex", code.contains('"_render_keep", "tex")'), "")
	# 实调一次（产物行打印到本套件日志，供判读 via/in/th 实际取值；不抛错即可）
	TextureFactory._texbake_log("qa_e2_probe", 1500, "_render", "tex")
	_pass += 1
	print("  PASS | _texbake_log 实调无错（见上方日志行）")


# ── E2-5：挂件 v3 S 行列数冻结 + 新旧行素材导出（供 r301_steps.py 判读） ────
func _s_row(p_body: String, p_sec: int) -> String:
	return "S %d %s" % [p_sec, p_body]


func _t5_hook_rows() -> void:
	print("── E2-5 挂件 v3 产物素材（S 行列数 / v2 补 0 / D 行计数器） ──")
	_check("v3 列名总数 = 82（与 COLS/NAMES 冻结一致）", S_NAMES.size() == 82, str(S_NAMES.size()))
	# 依列名构造 v3 行体（81 值）：三个步——入队 5/当步落 2、跨步落 3、入队 1/当步落 1
	var vals := {
		1: {"tus": 1500000, "q": 3, "enq": 5, "enq_a": 5, "lnd": 2, "lnd_a": 2, "drp": 0, "qage": 0,
			"n_set": 2, "n_def": 3, "n_flu": 0, "st": 4000, "pc": 4200, "entry": 100,
			"player": 200, "idl": 1200, "hk": 40},
		2: {"tus": 2500000, "q": 0, "enq": 0, "enq_a": 0, "lnd": 3, "lnd_a": 3, "drp": 0, "qage": 0,
			"n_set": 3, "n_def": 0, "n_flu": 3, "st": 3900, "pc": 4100, "entry": 90,
			"player": 180, "idl": 800, "hk": 42},
		3: {"tus": 3500000, "q": 0, "enq": 1, "enq_a": 1, "lnd": 1, "lnd_a": 1, "drp": 0, "qage": 0,
			"n_set": 1, "n_def": 0, "n_flu": 0, "st": 4100, "pc": 4300, "entry": 110,
			"player": 210, "idl": 900, "hk": 38},
	}
	var rows: Array = []
	for sec in [1, 2, 3]:
		var d: Dictionary = vals[sec]
		var fields := PackedStringArray()
		for col in S_NAMES:
			if col == "sec":
				continue
			fields.append(str(d[col]) if d.has(col) else "0")
		var body := " ".join(fields)
		rows.append([_s_row(body, sec), body])
	_check("v3 S 行体 81 列（= COLS 项数 − sec，sec 由秒边界补在行首）",
		rows[0][1].split(" ").size() == S_NAMES.size() - 1, str(rows[0][1].split(" ").size()))
	# v2 旧行 = v3 行体去掉行尾 12 列（判读侧补 0 后两行都应可读）
	var v2_body := " ".join(rows[0][1].split(" ").slice(0, S_NAMES.size() - 13))
	var counters_csv := "0,0,0,0,0,0,0,0,0,0,0,0,0,0,0"
	var diag_rest := " 结5 自5 调1 顺3 冲2 弃1 载0 反应2  入5 队峰3 延峰2 冲µs9 时间闸停0 直结1 弧斩入5落2 弹入0落0 迸裂入0落0 反应入0落0 力场入0落0 其他入0落0 累入6 累落6 累冲3 累弃0 累顺3 累直结1 累闸停0 累超载0 累派顺0 累派弃0 累队峰3 累延峰2 累专用落0 队深0"
	var text := "# r301_steps v3\n"
	text += "# cols (挂件 v3——列序见 COLS)\n"
	for r in rows:
		text += r[0] + "\n"
	text += _s_row(v2_body, 1) + "\n"
	text += "L 1500000 90 1\nL 3500000 210 3\n"
	text += "D 1500000 500 %s | %s\n" % [counters_csv, diag_rest]
	text += "D 2500000 600 %s | %s\n" % [counters_csv, diag_rest]
	text += "# end step=4 line=2 diag=2\n"
	var keep: bool = not OS.get_environment("R302_E2_STEPS_OUT").is_empty()   # 指定了输出路径才留着
	var out := OS.get_environment("R302_E2_STEPS_OUT")
	if out.is_empty():
		out = OS.get_user_data_dir().path_join("qa_r302_e2_steps.txt")
	var f := FileAccess.open(out, FileAccess.WRITE)
	if f != null:
		f.store_string(text)
		f.close()
		print("  素材已写 %s（喂 r301_steps.py：--warm 0 --to 3；要留着请设 R302_E2_STEPS_OUT）" % out)
	_check("素材写出（v3 3 行 + v2 旧行 1 行 + D 行 2 行 + 结束标记）", f != null, out)
	if not keep and f != null:
		DirAccess.remove_absolute(ProjectSettings.globalize_path(out))   # 默认路径在测试档里：验完即删
