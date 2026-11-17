#ifndef FISSION_SIM_CORE_H
#define FISSION_SIM_CORE_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <vector>

namespace godot {

// R299 全量模拟核（90Hz 阶梯第二档·敌 tick 原生化）。接口一次定稿（wave2 冻结）。
//
// 不变量（本头注明文）：
//   · 核零 RNG 消费——一切掷骰（RANGED 射击/BLINK 闪现/Boss 弹幕/词缀技）留 GDScript；
//   · 核零持久 Object 引用——槽位只存 int/数值（SoA），敌节点由 GDScript 门面按槽解析；
//   · SoA 分域：状态域 f64（speed/hitbox_r/hp/计时器/伤害标量——GDScript float 即 double），
//     几何域 f32（pos/knock_vel/速度估计——与 Vector2 同宽）；截断点对齐 GDScript 引擎
//     运算（double 乘 Vector2 逐级窄化），对拍 ULP 分叉只修对齐点、禁放宽容差；
//   · -ffp-contract=off（SConstruct）禁 FMA 收缩。
//
// 槽位语义（sim_core.cpp 槽管理）：
//   register_slot 顺序 = spawner.active 顺序（门面桥内 active 表 diff 追加序），
//   step 全量步进按槽序倒序遍历——与 GameLoop ⑤ 敌循环（倒序）同构；
//   unregister 保序删除（活跃表 erase 同款 O(n) 移位语义）。
//   register flags：bit0=FULL_NATIVE（CHASE 族全量步进——dart/自爆在位随行为分型展开）、
//   bit1=KIND_DART（_tick_dart_chase 分型）、bit2=KIND_VOLATILE（E4 自爆）。
//   非 FULL_NATIVE 槽（RANGED/BLINK/Boss/词缀=混合 tick）核只持镜像（位/血/计时随
//   写口与门面同步），wave1 不步进；wave2 按 T2/T3 填充。
//
// 两族接口：
//   A. 核→GDScript：step()（帧批出——enemy_deaths FIFO / contact 批 / enemy_events /
//      writeback 表现目标值批）+ render_write_enemies(alpha)（插值写位批）。
//   B. GDScript→核批写口（当帧活口）：apply_damage / apply_knockback / apply_displacement
//      / teleport / set_status + 帧前喂入口 feed_frame_context（sf/守卫旗标——
//      elemental.get_speed_factor 等对象侧输入，核不持引用每帧喂）。
//      set_status 键：1=fuse_mark{duration,amp} 2=ext_slow{mult,left}
//      3=marks{guard_left,charge_cd_left,detonate_icd_left} 4=cancel_fuse{}
//      5=hp_sync{hp,dead}（混合槽/死亡标记同步）。
class FissionSimCore : public RefCounted {
	GDCLASS(FissionSimCore, RefCounted)

public:
	// register flags（冻结）
	static constexpr int32_t FLAG_FULL_NATIVE = 1;
	static constexpr int32_t FLAG_KIND_DART = 2;
	static constexpr int32_t FLAG_KIND_VOLATILE = 4;

	// set_status 键（冻结）
	static constexpr int32_t STATUS_FUSE_MARK = 1;
	static constexpr int32_t STATUS_EXT_SLOW = 2;
	static constexpr int32_t STATUS_MARKS = 3;
	static constexpr int32_t STATUS_CANCEL_FUSE = 4;
	static constexpr int32_t STATUS_HP_SYNC = 5;

private:
	// ── 槽管理（SoA；index=槽号） ──
	int32_t cap = 0;
	std::vector<int32_t> free_slots;              // 空槽栈（LIFO）
	std::vector<uint8_t> used;                    // 槽占用
	std::vector<int32_t> order;                   // 在册槽序（=active 追加序；保序删除）
	// 分型/旗标
	std::vector<uint8_t> full_native, is_dart, is_volatile, is_dead;
	std::vector<int32_t> behavior;
	// 状态域 f64
	std::vector<double> st_speed, st_hitbox_r, st_hp, st_contact_dmg;
	std::vector<double> t_ext_slow_left, t_ext_slow_mult, t_fuse_mark_left;
	std::vector<double> t_guard_left, t_charge_cd_left, t_detonate_icd_left, t_reflect_cd;
	std::vector<double> t_fuse_left;
	// 几何域 f32（Vector2 同宽）
	std::vector<float> pos_x, pos_y, knock_x, knock_y;
	std::vector<float> vest_x, vest_y;            // _player_vel_est 镜像
	std::vector<float> last_px, last_py;          // _last_player_pos 镜像
	std::vector<uint8_t> last_valid;              // 镜像锚点已建立（非 INF）
	std::vector<int32_t> dash_state;              // E2 疾冲状态机（0..3）
	std::vector<double> dash_left;
	std::vector<float> dash_dir_x, dash_dir_y;
	std::vector<uint8_t> fuse_armed;              // E4 自爆引导
	// 渲染插值缓冲（render_prev/render_curr——帧末快照节奏由核在 step 尾/teleport 维护）
	std::vector<float> rprev_x, rprev_y, rcurr_x, rcurr_y;
	// 帧前喂入（feed_frame_context）
	std::vector<double> sf_feed;                  // 逐槽 elemental sf（f64 全程——sf 乘区在 double 域）
	double ctx_sanctuary_r = 0.0;
	bool ctx_contact_radial = false;
	bool ctx_boost_geom = false;
	bool ctx_player_valid = false;
	float ctx_world_x = 720.0f, ctx_world_y = 1280.0f;
	// 帧事件缓冲（step 头清空、步进中追加）
	std::vector<int32_t> death_fifo;
	std::vector<int32_t> contact_slots;
	std::vector<double> contact_dmg;
	int64_t contact_suppressed = 0;
	std::vector<String> event_types;
	std::vector<int32_t> event_slots;
	// 内嵌 CSR：全量步进槽步进序表（每 step 重建——order 倒序压排，wave2 弹/结算域
	// 复用同构建器铺空间索引）
	std::vector<int32_t> step_csr;                // 长度=全量槽数+1（前缀）；散布即步进序
	std::vector<uint8_t> wb_mark;                 // 本 step 实际步进标记（步内死亡槽位仍需
	                                             // writeback——位置/引信表现值要落到节点）
	std::vector<uint8_t> wb_was;                  // 上次已发送的活跃组位（脏位=当前活跃∨曾活跃
	                                             // ——归零帧末次发送后停发；vel_est 走值比较）
	std::vector<float> s_vest_x, s_vest_y;        // vel_est/last_pos 已发送镜像（值比较脏位）
	std::vector<float> s_last_px, s_last_py;
	std::vector<uint8_t> s_last_valid;
	// 反向写口计数（白盒：门面断言=字段变更数）
	int64_t port_damage_n = 0, port_knock_n = 0, port_status_n = 0;
	int64_t port_teleport_n = 0, port_displace_n = 0, port_ctx_n = 0;

	void _grow(int32_t p_new_cap);
	bool _slot_ok(int32_t p_slot) const;
	void _step_full_slots(double p_delta, const Vector2 &p_player_pos, double p_player_r);   // sim_enemy.cpp（行为分型步进）
	void _render_advance(int32_t p_slot, const Vector2 &p_pos);                              // 帧末快照节奏（prev=curr;curr=pos）
	void _wb_clear();                                                                         // 本 step 步进标记清零（step 头调用）
	int32_t _wb_active(int32_t p_slot) const;                                                 // 当前活跃组位（writeback 脏位=活跃∨曾活跃；int32 承载 bit8）

protected:
	static void _bind_methods();

public:
	// ── 槽管理 ──
	int32_t register_slot(int32_t p_behavior, int32_t p_flags, const Vector2 &p_pos,
			double p_speed, double p_hitbox_r, double p_hp, double p_contact_dmg);
	void unregister_slot(int32_t p_slot);
	int32_t slot_count() const;

	// ── 帧前喂入口（每 step 前一次；slots 与 sfs 平行同长，只喂全量槽） ──
	void feed_frame_context(const PackedInt32Array &p_slots, const PackedFloat64Array &p_sfs,
			double p_sanctuary_r, bool p_contact_radial, bool p_boost_geom,
			bool p_player_valid, const Vector2 &p_world_size);

	// ── A 族：核→GDScript ──
	Dictionary step(int64_t p_frame_stamp, double p_delta,
			const Vector2 &p_player_pos, const Vector2 &p_player_vel, double p_player_r);
	PackedVector2Array render_write_enemies(double p_alpha) const;

	// ── B 族：GDScript→核批写口 ──
	void apply_damage(int32_t p_slot, double p_amount);
	void apply_knockback(int32_t p_slot, const Vector2 &p_vel_delta);
	void apply_displacement(const PackedInt32Array &p_slots, const PackedVector2Array &p_deltas);
	void teleport(int32_t p_slot, const Vector2 &p_pos);
	void set_status(int32_t p_slot, int32_t p_key, const Dictionary &p_vals);

	// ── wave2 T3：伤害结算批口（纯函数——零 RNG/零槽位状态/零持久引用；实现 sim_damage.cpp）。
	// 入出参全走 Dictionary 内 SoA（与 step() 批出同风格）；批 schema 冻结于 sim_damage.cpp 头注。
	// T1 冻结面加法式扩展（主控授权 dwfq-cfb3b1cf-4）。
	Dictionary resolve_damage_batch(const Dictionary &p_batch);

	// ── 诊断/白盒口 ──
	double probe_hp(int32_t p_slot) const;
	Vector2 probe_pos(int32_t p_slot) const;
	Vector2 probe_knock(int32_t p_slot) const;
	int64_t write_port_damage_count() const;
	int64_t write_port_knock_count() const;
	int64_t write_port_status_count() const;
	int64_t write_port_teleport_count() const;
	int64_t write_port_displace_count() const;
	int64_t write_port_ctx_count() const;

	FissionSimCore();
	~FissionSimCore();
};

} // namespace godot

#endif // FISSION_SIM_CORE_H
