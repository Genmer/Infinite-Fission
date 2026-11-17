#ifndef FISSION_SIM_PROJECTILE_H
#define FISSION_SIM_PROJECTILE_H

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_int64_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <unordered_map>
#include <vector>

namespace godot {

// R299 弹模拟核（wave2 T2）：弹 tick 运动学全族 + 窄相批产的原生步进，自包含独立类
// （主控授权 dwfq-cfb3b1cf-3——不往敌核 sim_core.h 塞弹 API）。纪律同 sim_core.h：
// 零 RNG、零持久 Object 引用、SoA 分域（几何 f32 / 状态 f64）、-ffp-contract=off、
// 截断点逐式对齐 GDScript（标量链 double，Vector2 乘处窄化 real_t）。
// 事件/命中对出批口径：events 按弹内发生序；pairs=弹 tick 序×格行主序×桶内插入序
// （消费端 _flush_hit_pairs 零改动）。六大事件派发/DamageContext/回收链/视觉族全留 GDScript。
class FissionProjCore : public RefCounted {
	GDCLASS(FissionProjCore, RefCounted)

public:
	// 运动族（spawn 期定型；族内再按 flags 分Overlay）
	static constexpr int32_t MOT_LINEAR = 0;      // ProjectileBase._move
	static constexpr int32_t MOT_BALLISTIC = 1;   // Ballistic._move（accel/traveled/射程/边反弹内嵌）
	static constexpr int32_t MOT_HOMING = 2;      // Homing._move（arm/转向/重索敌）

	// register flags
	static constexpr int32_t FLAG_BOOM = 1;       // 回旋刃 overlay（_boom_step）
	static constexpr int32_t FLAG_AXE = 2;        // 掷斧幽灵飞行（_axe_step）
	static constexpr int32_t FLAG_CORRIDOR = 4;   // 回廊反弹镜像
	static constexpr int32_t FLAG_CONV_AUTHORED = 8; // 收束让位（武器侧已指焦点）
	static constexpr int32_t FLAG_EFAST = 16;     // 敌弹快路径（_tick_fast 语义）
	static constexpr int32_t FLAG_PFAST = 32;     // 玩家直线快路径（_tick_fast_player 语义）

	// drive_slot 事件码（ev[]/evx[] 平行；evpos[]/evvel[] 为事件时刻弹态快照）
	static constexpr int32_t EV_RECYCLE = 1;      // evx=RecycleReason
	static constexpr int32_t EV_AXE_LAND = 2;
	static constexpr int32_t EV_BOOM_EXPIRE_FIRE = 3;
	static constexpr int32_t EV_BOUNCE = 4;
	static constexpr int32_t EV_CONTACT_EFAST = 5;
	static constexpr int32_t EV_RETARGET = 7;     // evx=敌镜像下标（-1=未得）

	// writeback 脏位组（dirty 位 → 对应字段组随批出）
	static constexpr int32_t DIRTY_TRAVELED = 1;
	static constexpr int32_t DIRTY_COUNTERS = 2;  // bounces_left/bounces_done
	static constexpr int32_t DIRTY_BOOM = 4;      // _boom_phase/_boom_return_speed
	static constexpr int32_t DIRTY_CONV = 8;      // _conv_gap/_conv_done
	static constexpr int32_t DIRTY_HOMING = 16;   // _arm_left/_retarget_left/_speed_cur/_last_dir
	static constexpr int32_t DIRTY_TARGET = 32;   // target_uid

private:
	// ── 弹槽 SoA ──
	int32_t cap = 0;
	std::vector<int32_t> free_slots;
	std::vector<int32_t> slot_order;              // 注册序（保序删除——插值批/门面对账平行源）
	std::vector<uint8_t> used, slot_dead;
	// 几何域 f32
	std::vector<float> px, py, vx, vy, swx, swy;
	std::vector<float> boom_ox, boom_oy, target_pt_x, target_pt_y;
	std::vector<float> ldir_x, ldir_y;
	std::vector<float> ip_prev_x, ip_prev_y, ip_curr_x, ip_curr_y;
	// 状态域 f64
	std::vector<double> lifetime_left, range_left, traveled, radius;
	std::vector<double> accel, boom_range, boom_return_speed;
	std::vector<double> conv_gap, conv_gap0, conv_dist, conv_done;
	std::vector<double> screen_x, screen_y, panel_base_atk;
	std::vector<double> h_turn_rate, h_speed_max, h_accel, h_arm_left, h_retarget_left, h_speed_cur;
	// 整数/位域
	std::vector<int32_t> team, motion, bounces_left, bounces_done, boom_phase, target_idx;
	std::vector<int64_t> target_uid;
	std::vector<uint32_t> flags;
	std::vector<uint8_t> had_bounces, target_bound;   // target_bound=GDScript _target 非空镜像
	// ── 敌镜像（④ 头整帧喂入；CSR 候选序=格行主序×插入序，与 SpaceGrid 双循环一致）──
	int32_t en_cols = 0, en_rows = 0;
	float en_origin_x = 0.0f, en_origin_y = 0.0f;
	double en_max_r = 64.0;
	int32_t en_n = 0;
	std::vector<float> en_x, en_y;
	std::vector<double> en_hr;
	std::vector<int64_t> en_uid;
	std::vector<uint8_t> en_dead;
	std::vector<int32_t> en_cell, en_bucket_off, en_bucket_flat;
	std::unordered_map<int64_t, int32_t> en_uid_idx;   // uid→镜像下标（homing 初锁/跨帧重绑）
	// 帧上下文（feed_frame）
	Vector2 ctx_player_pos;
	bool ctx_player_valid = false, ctx_swept = false, ctx_collect = false;
	double ctx_player_r = 0.0;
	// 出批缓冲（成员复用）
	PackedInt32Array out_ev, out_evx, out_pairs;
	PackedVector2Array out_evpos, out_evvel, out_ip;
	std::vector<int32_t> out_ev_slot;               // 事件归属槽（批驱槽位流）
	std::vector<int32_t> out_pair_slot;             // 命中对归属槽（批驱槽位流）
	int32_t _drive_emit_slot = -1;                  // 当前步进槽（_emit 归属标记）

	void _grow(int32_t p_new_cap);
	bool _slot_ok(int32_t p_slot) const;
	void _emit(int32_t p_code, int32_t p_aux, const Vector2 &p_pos, const Vector2 &p_vel);
	void _edge_bounce(int32_t s);
	void _homing_track(int32_t s, double p_dt);
	void _resolve_initial_target(int32_t s);
	void _retarget_query(int32_t s);
	bool _target_valid(int32_t s) const;
	int32_t _cell_of(float p_x, float p_y) const;
	void _collect_pairs(int32_t s);
	int32_t _query_nearest_idx(int32_t s, int32_t p_exclude, double p_radius) const;
	double _seg_point_dist_sq(const Vector2 &p_a, const Vector2 &p_b, const Vector2 &p_p) const;
	void _drive_step(int32_t s, double p_delta);   // 单槽步进（drive_slot/drive_batch 共体）
	int32_t _last_dirty = 0;                        // _drive_step 产出的脏位（批出用）

protected:
	static void _bind_methods();

public:
	FissionProjCore();
	~FissionProjCore();

	// ── 槽管理 ──
	int32_t register_slot(int32_t p_motion, int32_t p_flags, int32_t p_team,
			const Vector2 &p_pos, const Vector2 &p_vel, double p_lifetime,
			double p_radius, double p_range_left, double p_accel,
			int32_t p_bounces, bool p_had_bounces,
			double p_screen_x, double p_screen_y, double p_panel_base_atk,
			const Vector2 &p_boom_origin, double p_boom_range,
			double p_conv_gap, double p_conv_gap0, double p_conv_dist, double p_conv_done,
			const Vector2 &p_target_point,
			const Vector2 &p_last_dir, double p_turn_rate, double p_speed_max,
			double p_h_accel, double p_arm_left, double p_speed_cur, int64_t p_target_uid);
	void unregister_slot(int32_t p_slot);
	int32_t slot_count() const;

	// ── 敌镜像/帧上下文 ──
	void feed_enemies(const PackedVector2Array &p_pos, const PackedFloat64Array &p_hitbox_r,
			const PackedInt64Array &p_uid, const PackedInt32Array &p_dead,
			int32_t p_cols, int32_t p_rows, float p_origin_x, float p_origin_y,
			double p_max_entity_radius);
	void mark_enemy_dead(int32_t p_idx);
	void feed_frame(const Vector2 &p_player_pos, bool p_player_valid, double p_player_r,
			bool p_swept, bool p_collect);
	void push_state(int32_t p_slot, const Vector2 &p_pos, const Vector2 &p_vel, int32_t p_team);
	void push_states(const PackedInt32Array &p_slots, const PackedVector2Array &p_pos,
			const PackedVector2Array &p_vel, const PackedInt32Array &p_team);
	void bind_target(int32_t p_slot, int32_t p_idx, bool p_bound);

	// ── 步进 ──
	// drive_slot：一弹一调用（混合回落臂/白盒——与 GDScript 逐弹 tick 槽位同构交错）。
	// drive_batch：整池批驱（生产主路径——出批全 SoA 平行数组，事件/命中对带槽位流；
	// 序=入参槽序=④ 分区倒序串接）。两臂同体 _drive_step，数值/事件面逐位一致。
	Dictionary drive_slot(int32_t p_slot, double p_delta);
	Dictionary drive_batch(const PackedInt32Array &p_slots, double p_delta);

	// ── 插值三口（弹段；批出 slots/pos 平行数组对齐注册序） ──
	void ip_snapshot_step();
	Dictionary ip_restore_batch() const;
	Dictionary ip_render_batch(double p_alpha);

	// ── 诊断/白盒口 ──
	Vector2 probe_pos(int32_t p_slot) const;
	Vector2 probe_vel(int32_t p_slot) const;
	int64_t drive_count() const { return n_drive; }
	int64_t pair_out_count() const { return n_pairs_out; }
	int64_t enemy_mirror_count() const { return en_n; }

private:
	int64_t n_drive = 0, n_pairs_out = 0;
};

} // namespace godot

#endif // FISSION_SIM_PROJECTILE_H
