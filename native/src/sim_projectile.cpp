#include "sim_projectile.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/math.hpp>

#include <algorithm>
#include <cmath>
#include <limits>

using namespace godot;

// sim_projectile.cpp（R299 wave2 T2 弹核）：逐式镜像 projectile_base.tick/_tick_fast/
// _tick_fast_player 与 ballistic/homing 两 _move 覆写的模拟面。六大事件派发/DamageContext/
// 回收链/视觉族/ON_TICK 留 GDScript 门面（proj_sim_facade.gd 逐弹交错驱动+事件重放）。
//
// 截断点对齐纪律（sim_enemy.cpp 同款，T1 六万样本对拍验证过的口径）：
//   · 标量链（寿命/射程/收束/回旋标量）全程 double；Vector2 乘处窄化 real_t；
//   · Vector2 链保持 GDScript 左结合序（perp*shift*sign 逐级窄化，不合并）；
//   · Vector2 方法（normalized/lerp/distance_*/rotated）走 godot-cpp f32 实现，
//     比较处升 double 与 GDScript 字面量语义一致。
// 数值常量真源=projectile_base.gd/homing_projectile.gd 常量块。
namespace {

constexpr int32_t PROJ_INITIAL_CAP = 256;
constexpr int32_t PROJ_MAX_CAP = 2048;          // 池硬帽 2000 + 裕量（register 顶=回退 GDScript 臂）
constexpr double OFFSCREEN_MARGIN = 96.0;       // projectile_base.OFFSCREEN_MARGIN
constexpr double AXE_ARRIVE_DIST = 24.0;        // projectile_base.AXE_ARRIVE_DIST
constexpr double BOOM_SPEED_FLOOR = 60.0;       // _boom_step 速度地板
constexpr double BOOM_RETURN_MAX = 860.0;       // 回程返航末速
constexpr double BOOM_RETURN_ACC = 1500.0;      // 回程加速度
constexpr double BOOM_CATCH_DIST = 28.0;        // 收回判定距
constexpr double BOOM_DECAY_BASE = 0.55;        // 出程衰减底
constexpr double CONVERGE_SPD_FLOOR = 1.0;      // _apply_converge_steer 速度门槛
constexpr double HOMING_RETARGET_INTERVAL = 0.2;   // homing_projectile.RETARGET_INTERVAL
constexpr double HOMING_SEARCH_RADIUS = 1600.0;    // homing_projectile.TARGET_SEARCH_RADIUS
constexpr double CELL_SIZE = 128.0;             // space_grid.CELL_SIZE

// GameConst.RecycleReason（game_const.gd 枚举序）
constexpr int32_t RR_EXPIRED = 0;
constexpr int32_t RR_PIERCE_DEPLETED = 1;
constexpr int32_t RR_BOUNCE_DEPLETED = 2;
constexpr int32_t RR_FORCED = 4;

inline double move_toward_d(double p_from, double p_to, double p_delta) {
	// @GlobalScope.move_toward 逐式（double 域）
	const double d = p_to - p_from;
	if (std::fabs(d) <= p_delta) {
		return p_to;
	}
	return p_from + (d < 0.0 ? -p_delta : p_delta);
}

inline int32_t clampi_max_wins(int32_t p_v, int32_t p_min, int32_t p_max) {
	// GDScript clampi 语义（min>max 时 max 胜出——_cells_in_range 覆盖格收缩口径）
	int32_t v = p_v;
	if (v < p_min) { v = p_min; }
	if (v > p_max) { v = p_max; }
	return v;
}

} // namespace

FissionProjCore::FissionProjCore() {
	_grow(PROJ_INITIAL_CAP);
}

FissionProjCore::~FissionProjCore() {}

void FissionProjCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("register_slot", "motion", "flags", "team", "pos", "vel",
			"lifetime", "radius", "range_left", "accel", "bounces", "had_bounces",
			"screen_x", "screen_y", "panel_base_atk", "boom_origin", "boom_range",
			"conv_gap", "conv_gap0", "conv_dist", "conv_done", "target_point",
			"last_dir", "turn_rate", "speed_max", "h_accel", "arm_left", "speed_cur", "target_uid"),
			&FissionProjCore::register_slot);
	ClassDB::bind_method(D_METHOD("unregister_slot", "slot"), &FissionProjCore::unregister_slot);
	ClassDB::bind_method(D_METHOD("slot_count"), &FissionProjCore::slot_count);
	ClassDB::bind_method(D_METHOD("feed_enemies", "pos", "hitbox_r", "uid", "dead",
			"cols", "rows", "origin_x", "origin_y", "max_entity_radius"),
			&FissionProjCore::feed_enemies);
	ClassDB::bind_method(D_METHOD("mark_enemy_dead", "idx"), &FissionProjCore::mark_enemy_dead);
	ClassDB::bind_method(D_METHOD("feed_frame", "player_pos", "player_valid", "player_r",
			"swept", "collect"), &FissionProjCore::feed_frame);
	ClassDB::bind_method(D_METHOD("push_state", "slot", "pos", "vel", "team"), &FissionProjCore::push_state);
	ClassDB::bind_method(D_METHOD("push_states", "slots", "pos", "vel", "team"), &FissionProjCore::push_states);
	ClassDB::bind_method(D_METHOD("bind_target", "slot", "idx", "bound"), &FissionProjCore::bind_target);
	ClassDB::bind_method(D_METHOD("drive_slot", "slot", "delta"), &FissionProjCore::drive_slot);
	ClassDB::bind_method(D_METHOD("drive_batch", "slots", "delta"), &FissionProjCore::drive_batch);
	ClassDB::bind_method(D_METHOD("ip_snapshot_step"), &FissionProjCore::ip_snapshot_step);
	ClassDB::bind_method(D_METHOD("ip_restore_batch"), &FissionProjCore::ip_restore_batch);
	ClassDB::bind_method(D_METHOD("ip_render_batch", "alpha"), &FissionProjCore::ip_render_batch);
	ClassDB::bind_method(D_METHOD("probe_pos", "slot"), &FissionProjCore::probe_pos);
	ClassDB::bind_method(D_METHOD("probe_vel", "slot"), &FissionProjCore::probe_vel);
	ClassDB::bind_method(D_METHOD("drive_count"), &FissionProjCore::drive_count);
	ClassDB::bind_method(D_METHOD("pair_out_count"), &FissionProjCore::pair_out_count);
	ClassDB::bind_method(D_METHOD("enemy_mirror_count"), &FissionProjCore::enemy_mirror_count);
}

void FissionProjCore::_grow(int32_t p_new_cap) {
	if (p_new_cap <= cap) {
		return;
	}
	p_new_cap = std::min(p_new_cap, PROJ_MAX_CAP);
	const int32_t old_cap = cap;
	cap = p_new_cap;
	used.resize(cap); slot_dead.resize(cap);
	px.resize(cap); py.resize(cap); vx.resize(cap); vy.resize(cap); swx.resize(cap); swy.resize(cap);
	boom_ox.resize(cap); boom_oy.resize(cap); target_pt_x.resize(cap); target_pt_y.resize(cap);
	ldir_x.resize(cap); ldir_y.resize(cap);
	ip_prev_x.resize(cap); ip_prev_y.resize(cap); ip_curr_x.resize(cap); ip_curr_y.resize(cap);
	lifetime_left.resize(cap); range_left.resize(cap); traveled.resize(cap); radius.resize(cap);
	accel.resize(cap); boom_range.resize(cap); boom_return_speed.resize(cap);
	conv_gap.resize(cap); conv_gap0.resize(cap); conv_dist.resize(cap); conv_done.resize(cap);
	screen_x.resize(cap); screen_y.resize(cap); panel_base_atk.resize(cap);
	h_turn_rate.resize(cap); h_speed_max.resize(cap); h_accel.resize(cap);
	h_arm_left.resize(cap); h_retarget_left.resize(cap); h_speed_cur.resize(cap);
	team.resize(cap); motion.resize(cap); bounces_left.resize(cap); bounces_done.resize(cap);
	boom_phase.resize(cap); target_idx.resize(cap); target_uid.resize(cap);
	flags.resize(cap); had_bounces.resize(cap); target_bound.resize(cap);
	for (int32_t s = old_cap; s < cap; ++s) {
		free_slots.push_back(s);
		used[s] = 0;
	}
}

bool FissionProjCore::_slot_ok(int32_t p_slot) const {
	return p_slot >= 0 && p_slot < cap && used[p_slot] != 0;
}

void FissionProjCore::_emit(int32_t p_code, int32_t p_aux, const Vector2 &p_pos, const Vector2 &p_vel) {
	// 事件快照=发生时刻弹态（分裂落点/反弹词条派发读位口径——非终态事件禁用步末值）
	out_ev.push_back(p_code);
	out_evx.push_back(p_aux);
	out_evpos.push_back(p_pos);
	out_evvel.push_back(p_vel);
	out_ev_slot.push_back(_drive_emit_slot);   // 批驱槽位流（drive_slot 单弹路径随清随弃）
}

int32_t FissionProjCore::register_slot(int32_t p_motion, int32_t p_flags, int32_t p_team,
		const Vector2 &p_pos, const Vector2 &p_vel, double p_lifetime,
		double p_radius, double p_range_left, double p_accel,
		int32_t p_bounces, bool p_had_bounces,
		double p_screen_x, double p_screen_y, double p_panel_base_atk,
		const Vector2 &p_boom_origin, double p_boom_range,
		double p_conv_gap, double p_conv_gap0, double p_conv_dist, double p_conv_done,
		const Vector2 &p_target_point,
		const Vector2 &p_last_dir, double p_turn_rate, double p_speed_max,
		double p_h_accel, double p_arm_left, double p_speed_cur, int64_t p_target_uid) {
	if (free_slots.empty()) {
		const int32_t before = cap;
		_grow(cap * 2);
		if (cap == before) {
			return -1;                      // 容量顶——门面回落 GDScript 臂
		}
	}
	const int32_t s = free_slots.back();
	free_slots.pop_back();
	used[s] = 1;
	slot_dead[s] = 0;
	motion[s] = p_motion;
	flags[s] = (uint32_t)p_flags;
	team[s] = p_team;
	px[s] = p_pos.x; py[s] = p_pos.y;
	vx[s] = p_vel.x; vy[s] = p_vel.y;
	swx[s] = p_pos.x; swy[s] = p_pos.y;
	lifetime_left[s] = p_lifetime;
	radius[s] = p_radius;
	range_left[s] = p_range_left;
	traveled[s] = 0.0;
	accel[s] = p_accel;
	bounces_left[s] = p_bounces;
	bounces_done[s] = 0;
	had_bounces[s] = p_had_bounces ? 1 : 0;
	screen_x[s] = p_screen_x;
	screen_y[s] = p_screen_y;
	panel_base_atk[s] = p_panel_base_atk;
	boom_ox[s] = p_boom_origin.x; boom_oy[s] = p_boom_origin.y;
	boom_range[s] = p_boom_range;
	boom_return_speed[s] = 0.0;
	boom_phase[s] = 0;
	conv_gap[s] = p_conv_gap;
	conv_gap0[s] = p_conv_gap0;
	conv_dist[s] = p_conv_dist;
	conv_done[s] = p_conv_done;
	target_pt_x[s] = p_target_point.x; target_pt_y[s] = p_target_point.y;
	ldir_x[s] = p_last_dir.x; ldir_y[s] = p_last_dir.y;
	h_turn_rate[s] = p_turn_rate;
	h_speed_max[s] = p_speed_max;
	h_accel[s] = p_h_accel;
	h_arm_left[s] = p_arm_left;
	h_retarget_left[s] = HOMING_RETARGET_INTERVAL;
	h_speed_cur[s] = p_speed_cur;
	target_uid[s] = p_target_uid;
	target_idx[s] = -1;
	target_bound[s] = 0;                    // 初锁在首 tick _track 内补（与 GDScript spawn 期解析等价已证）
	ip_prev_x[s] = p_pos.x; ip_prev_y[s] = p_pos.y;
	ip_curr_x[s] = p_pos.x; ip_curr_y[s] = p_pos.y;
	slot_order.push_back(s);
	return s;
}

void FissionProjCore::unregister_slot(int32_t p_slot) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	used[p_slot] = 0;
	auto it = std::find(slot_order.begin(), slot_order.end(), p_slot);
	if (it != slot_order.end()) {
		slot_order.erase(it);               // 保序删除
	}
	free_slots.push_back(p_slot);
}

int32_t FissionProjCore::slot_count() const {
	return static_cast<int32_t>(slot_order.size());
}

// ── 敌镜像（④ 头整帧喂入；计数排序 CSR=格行主序×桶内插入序，与 SpaceGrid 双循环一致）──

int32_t FissionProjCore::_cell_of(float p_x, float p_y) const {
	// space_grid._cell_index 同式：double 域除法→向零截断→钳制
	const int32_t col = clampi_max_wins((int32_t)std::trunc(((double)p_x - (double)en_origin_x) / CELL_SIZE), 0, en_cols - 1);
	const int32_t row = clampi_max_wins((int32_t)std::trunc(((double)p_y - (double)en_origin_y) / CELL_SIZE), 0, en_rows - 1);
	return row * en_cols + col;
}

void FissionProjCore::feed_enemies(const PackedVector2Array &p_pos, const PackedFloat64Array &p_hitbox_r,
		const PackedInt64Array &p_uid, const PackedInt32Array &p_dead,
		int32_t p_cols, int32_t p_rows, float p_origin_x, float p_origin_y,
		double p_max_entity_radius) {
	en_cols = p_cols > 0 ? p_cols : 1;
	en_rows = p_rows > 0 ? p_rows : 1;
	en_origin_x = p_origin_x;
	en_origin_y = p_origin_y;
	en_max_r = p_max_entity_radius;
	en_n = (int32_t)p_pos.size();
	en_x.resize(en_n); en_y.resize(en_n);
	en_hr.resize(en_n); en_uid.resize(en_n); en_dead.resize(en_n);
	for (int32_t i = 0; i < en_n; ++i) {
		en_x[i] = p_pos[i].x;
		en_y[i] = p_pos[i].y;
		en_hr[i] = i < (int32_t)p_hitbox_r.size() ? (double)p_hitbox_r[i] : 0.0;
		en_uid[i] = i < (int32_t)p_uid.size() ? (int64_t)p_uid[i] : 0;
		en_dead[i] = (i < (int32_t)p_dead.size() && p_dead[i] != 0) ? 1 : 0;
	}
	const int32_t nb = en_cols * en_rows;
	en_cell.resize(en_n);
	en_bucket_off.assign(nb + 1, 0);
	en_bucket_flat.resize(en_n);
	for (int32_t i = 0; i < en_n; ++i) {
		const int32_t c = _cell_of(en_x[i], en_y[i]);
		en_cell[i] = c;
		++en_bucket_off[c + 1];
	}
	for (int32_t c = 0; c < nb; ++c) {
		en_bucket_off[c + 1] += en_bucket_off[c];
	}
	std::vector<int32_t> cursor(nb);
	for (int32_t c = 0; c < nb; ++c) {
		cursor[c] = en_bucket_off[c];
	}
	for (int32_t i = 0; i < en_n; ++i) {
		en_bucket_flat[cursor[en_cell[i]]++] = i;   // 稳定散布=桶内喂入序
	}
	en_uid_idx.clear();
	for (int32_t i = 0; i < en_n; ++i) {
		en_uid_idx[en_uid[i]] = i;
	}
	// 跨帧重绑：在册 homing 槽 target_uid 反查新镜像下标（node 身份绑定由门面 bind_target 每帧覆盖）
	for (int32_t s : slot_order) {
		if (motion[s] == MOT_HOMING && target_bound[s] != 0) {
			auto it = en_uid_idx.find(target_uid[s]);
			target_idx[s] = (it != en_uid_idx.end()) ? it->second : -1;
		}
	}
}

void FissionProjCore::mark_enemy_dead(int32_t p_idx) {
	if (p_idx >= 0 && p_idx < en_n) {
		en_dead[p_idx] = 1;
	}
}

void FissionProjCore::feed_frame(const Vector2 &p_player_pos, bool p_player_valid, double p_player_r,
		bool p_swept, bool p_collect) {
	ctx_player_pos = p_player_pos;
	ctx_player_valid = p_player_valid;
	ctx_player_r = p_player_r;
	ctx_swept = p_swept;
	ctx_collect = p_collect;
}

void FissionProjCore::push_state(int32_t p_slot, const Vector2 &p_pos, const Vector2 &p_vel, int32_t p_team) {
	// 提交链外写（反弹盾折返/回旋命中轻弹开）回推核镜像——下步以真值续算
	if (!_slot_ok(p_slot)) {
		return;
	}
	px[p_slot] = p_pos.x;
	py[p_slot] = p_pos.y;
	vx[p_slot] = p_vel.x;
	vy[p_slot] = p_vel.y;
	team[p_slot] = p_team;
	ip_curr_x[p_slot] = p_pos.x;            // 同帧插值锚随推（teleport 口径——prev 不动）
	ip_curr_y[p_slot] = p_pos.y;
}

void FissionProjCore::push_states(const PackedInt32Array &p_slots, const PackedVector2Array &p_pos,
		const PackedVector2Array &p_vel, const PackedInt32Array &p_team) {
	// push_state 批口（整池一次——门面批驱前冲刷期外写回推）
	const int32_t n = (int32_t)p_slots.size();
	for (int32_t i = 0; i < n; ++i) {
		if (!_slot_ok(p_slots[i])) {
			continue;
		}
		const int32_t s = p_slots[i];
		const Vector2 pos = p_pos[i];
		const Vector2 vel = p_vel[i];
		px[s] = pos.x;
		py[s] = pos.y;
		vx[s] = vel.x;
		vy[s] = vel.y;
		team[s] = p_team[i];
		ip_curr_x[s] = pos.x;
		ip_curr_y[s] = pos.y;
	}
}

void FissionProjCore::bind_target(int32_t p_slot, int32_t p_idx, bool p_bound) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	target_idx[p_slot] = p_idx;
	target_bound[p_slot] = p_bound ? 1 : 0;
}

// ── 边界反弹（_check_edge_bounce/_apply_bounce 逐式——R235 慢路径口径基准臂） ──
void FissionProjCore::_edge_bounce(int32_t s) {
	if (bounces_left[s] == 0 && had_bounces[s] == 0) {
		return;
	}
	const double r = radius[s];
	Vector2 pos(px[s], py[s]);
	Vector2 vel(vx[s], vy[s]);
	Vector2 normal(0.0f, 0.0f);
	if ((double)pos.x <= r) {
		normal = Vector2(1.0f, 0.0f);
	} else if ((double)pos.x >= screen_x[s] - r) {
		normal = Vector2(-1.0f, 0.0f);
	} else if ((double)pos.y <= r) {
		normal = Vector2(0.0f, 1.0f);
	} else if ((double)pos.y >= screen_y[s] - r) {
		normal = Vector2(0.0f, -1.0f);
	}
	if (normal == Vector2(0.0f, 0.0f)) {
		return;
	}
	if ((double)vel.dot(normal) > 0.0) {
		return;                             // 已在离面方向（同帧双调幂等）
	}
	if (bounces_left[s] > 0) {
		// _apply_bounce：反射角镜像 + 壁面钳位 + 计数 + 回廊镜像（派发/音留事件面）
		vel = vel - normal * (real_t)(2.0 * (double)vel.dot(normal));
		if ((double)normal.x > 0.0) {
			pos.x = (real_t)r;
		} else if ((double)normal.x < 0.0) {
			pos.x = (real_t)(screen_x[s] - r);
		}
		if ((double)normal.y > 0.0) {
			pos.y = (real_t)r;
		} else if ((double)normal.y < 0.0) {
			pos.y = (real_t)(screen_y[s] - r);
		}
		bounces_left[s] -= 1;
		bounces_done[s] += 1;
		if ((flags[s] & FLAG_CORRIDOR) != 0 && std::fabs(conv_gap[s]) > 0.01
				&& (double)vel.length_squared() > 1.0) {
			const Vector2 perp = vel.normalized().orthogonal();
			pos += (perp * (real_t)2.0) * (real_t)conv_gap[s];
			conv_gap[s] = -conv_gap[s];
		}
		_emit(EV_BOUNCE, 0, pos, vel);      // 派发时刻=反射/钳位/回廊后（源序）
	} else if (had_bounces[s] != 0) {
		_emit(EV_RECYCLE, RR_BOUNCE_DEPLETED, pos, vel);
		slot_dead[s] = 1;
	}
	px[s] = pos.x; py[s] = pos.y;
	vx[s] = vel.x; vy[s] = vel.y;
}

// ── Homing 转向/索敌（homing_projectile._track/_retarget/_resolve_target 逐式） ──
bool FissionProjCore::_target_valid(int32_t s) const {
	const int32_t ti = target_idx[s];
	if (ti < 0 || ti >= en_n) {
		return false;
	}
	return en_dead[ti] == 0 && en_uid[ti] == target_uid[s];
}

int32_t FissionProjCore::_query_nearest_idx(int32_t p_slot, int32_t p_exclude, double p_radius) const {
	// query_nearest 同式：候选=覆盖格行主序×插入序；reach=radius+max_r（double）；
	// 距离平方 f32 精判升 double；严格 < 保首见（平局取行主序先到者）
	const Vector2 pos(px[p_slot], py[p_slot]);
	const double reach = p_radius + en_max_r;
	const double reach_sq = reach * reach;
	int32_t best = -1;
	double best_d = std::numeric_limits<double>::infinity();
	const int32_t c0 = clampi_max_wins((int32_t)std::trunc(((double)pos.x - reach - (double)en_origin_x) / CELL_SIZE), 0, en_cols - 1);
	const int32_t c1 = clampi_max_wins((int32_t)std::trunc(((double)pos.x + reach - (double)en_origin_x) / CELL_SIZE), 0, en_cols - 1);
	const int32_t r0 = clampi_max_wins((int32_t)std::trunc(((double)pos.y - reach - (double)en_origin_y) / CELL_SIZE), 0, en_rows - 1);
	const int32_t r1 = clampi_max_wins((int32_t)std::trunc(((double)pos.y + reach - (double)en_origin_y) / CELL_SIZE), 0, en_rows - 1);
	for (int32_t row = r0; row <= r1; ++row) {
		const int32_t row_base = row * en_cols;
		for (int32_t col = c0; col <= c1; ++col) {
			const int32_t b = row_base + col;
			for (int32_t k = en_bucket_off[b]; k < en_bucket_off[b + 1]; ++k) {
				const int32_t i = en_bucket_flat[k];
				if (i == p_exclude) {
					continue;
				}
				const double d = (double)Vector2(en_x[i], en_y[i]).distance_squared_to(pos);
				if (d <= reach_sq && d < best_d) {
					best_d = d;
					best = i;
				}
			}
		}
	}
	return best;
}

void FissionProjCore::_resolve_initial_target(int32_t s) {
	// _resolve_target 同式：query_circle(1600) 候选首个 uid 匹配且未死者（uid 唯一→序无关）
	auto it = en_uid_idx.find(target_uid[s]);
	if (it != en_uid_idx.end() && en_dead[it->second] == 0) {
		target_idx[s] = it->second;
		target_bound[s] = 1;
		_emit(EV_RETARGET, it->second, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));
	}
}

void FissionProjCore::_retarget_query(int32_t s) {
	// _retarget 同式：先初锁臂（_target==null 且 uid!=0），成功即返；否则 query_nearest
	//（dead 过滤后落绑——target_uid 更新+RETARGET 事件面）
	if (target_bound[s] == 0 && target_uid[s] != 0) {
		_resolve_initial_target(s);
		if (target_bound[s] != 0) {
			return;
		}
	}
	const int32_t found = _query_nearest_idx(s, target_idx[s], HOMING_SEARCH_RADIUS);
	if (found >= 0 && en_dead[found] == 0) {
		target_idx[s] = found;
		target_uid[s] = en_uid[found];
		target_bound[s] = 1;
		_emit(EV_RETARGET, found, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));
	}
}

void FissionProjCore::_homing_track(int32_t s, double p_dt) {
	Vector2 ldir(ldir_x[s], ldir_y[s]);
	if (target_bound[s] == 0 && target_uid[s] != 0) {
		_retarget_query(s);                 // 初锁补锁（_track 首行）
	}
	if (!_target_valid(s)) {
		h_retarget_left[s] -= p_dt;
		if (h_retarget_left[s] <= 0.0) {
			_retarget_query(s);
			h_retarget_left[s] = HOMING_RETARGET_INTERVAL;
		}
		const Vector2 vel = ldir * (real_t)h_speed_cur[s];
		vx[s] = vel.x; vy[s] = vel.y;
		return;
	}
	h_retarget_left[s] = HOMING_RETARGET_INTERVAL;
	const int32_t ti = target_idx[s];
	const Vector2 pos(px[s], py[s]);
	const Vector2 desired = (Vector2(en_x[ti], en_y[ti]) - pos).normalized();
	const double max_turn = Math::deg_to_rad(h_turn_rate[s]) * p_dt;
	// _rotate_toward 逐式：angle_to f32 升 double 比较；rotated 实参窄化
	const double angle = (double)ldir.angle_to(desired);
	if (angle <= max_turn || angle < 0.0001) {
		ldir = desired.normalized();
	} else {
		const real_t cross = ldir.cross(desired);
		const double sgn = cross < 0.0f ? -1.0 : (cross > 0.0f ? 1.0 : 0.0);
		ldir = ldir.rotated((real_t)(sgn * max_turn));
	}
	const Vector2 vel = ldir * (real_t)h_speed_cur[s];
	vx[s] = vel.x; vy[s] = vel.y;
	ldir_x[s] = ldir.x; ldir_y[s] = ldir.y;
}

// ── 点到线段距离平方（_seg_point_dist_sq 逐式——f32 几何 + double 钳制） ──
double FissionProjCore::_seg_point_dist_sq(const Vector2 &p_a, const Vector2 &p_b, const Vector2 &p_p) const {
	const Vector2 ab = p_b - p_a;
	const real_t len_sq = ab.length_squared();
	if ((double)len_sq <= 0.0) {
		return (double)p_p.distance_squared_to(p_a);
	}
	const real_t dot = (p_p - p_a).dot(ab);
	double t = (double)dot / (double)len_sq;
	if (t < 0.0) { t = 0.0; }
	if (t > 1.0) { t = 1.0; }
	return (double)p_p.distance_squared_to(p_a + ab * (real_t)t);
}

// ── 窄相批产（_collect_hit_pairs/_check_collision 查询+窄相段；候选序=格行主序×插入序） ──
void FissionProjCore::_collect_pairs(int32_t s) {
	const Vector2 pos(px[s], py[s]);
	const Vector2 swept_prev(swx[s], swy[s]);
	const double er = radius[s];
	double query_r = er;
	if (ctx_swept) {
		query_r += (double)(pos - swept_prev).length() * 0.5;
	}
	const double reach = std::max(query_r, 0.0) + en_max_r;
	const double reach_sq = reach * reach;
	const int32_t c0 = clampi_max_wins((int32_t)std::trunc(((double)pos.x - reach - (double)en_origin_x) / CELL_SIZE), 0, en_cols - 1);
	const int32_t c1 = clampi_max_wins((int32_t)std::trunc(((double)pos.x + reach - (double)en_origin_x) / CELL_SIZE), 0, en_cols - 1);
	const int32_t r0 = clampi_max_wins((int32_t)std::trunc(((double)pos.y - reach - (double)en_origin_y) / CELL_SIZE), 0, en_rows - 1);
	const int32_t r1 = clampi_max_wins((int32_t)std::trunc(((double)pos.y + reach - (double)en_origin_y) / CELL_SIZE), 0, en_rows - 1);
	for (int32_t row = r0; row <= r1; ++row) {
		const int32_t row_base = row * en_cols;
		for (int32_t col = c0; col <= c1; ++col) {
			const int32_t b = row_base + col;
			for (int32_t k = en_bucket_off[b]; k < en_bucket_off[b + 1]; ++k) {
				const int32_t i = en_bucket_flat[k];
				const Vector2 ep(en_x[i], en_y[i]);
				if ((double)ep.distance_squared_to(pos) > reach_sq) {
					continue;               // 粗判（保守半径超集）
				}
				const double nreach = er + en_hr[i];
				const bool hit = ctx_swept
					? _seg_point_dist_sq(swept_prev, pos, ep) <= nreach * nreach
					: (double)pos.distance_squared_to(ep) <= nreach * nreach;
				if (hit) {
					out_pairs.push_back(i);
					out_pair_slot.push_back(s);
				}
			}
		}
	}
}

// ── 单槽步进共体（drive_slot 单弹臂 / drive_batch 批驱臂——数值/事件/命中对面逐位一致） ──
void FissionProjCore::_drive_step(int32_t s, double p_delta) {
	++n_drive;
	_drive_emit_slot = s;

	// 旧值快照（writeback 脏位=新旧比较）
	const double old_traveled = traveled[s];
	const int32_t old_b_left = bounces_left[s], old_b_done = bounces_done[s];
	const int32_t old_boom_phase = boom_phase[s];
	const double old_boom_rs = boom_return_speed[s];
	const double old_conv_gap = conv_gap[s], old_conv_done = conv_done[s];
	const double old_arm = h_arm_left[s], old_rtl = h_retarget_left[s], old_spd = h_speed_cur[s];
	const float old_ldx = ldir_x[s], old_ldy = ldir_y[s];
	const int64_t old_tuid = target_uid[s];

	if ((flags[s] & FLAG_EFAST) != 0) {
		// _tick_fast（敌弹快路径）逐式：寿命→位移→出界→撞玩家
		lifetime_left[s] -= p_delta;
		if (lifetime_left[s] <= 0.0) {
			_emit(EV_RECYCLE, RR_EXPIRED, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));
			slot_dead[s] = 1;
		} else {
			swx[s] = px[s]; swy[s] = py[s];
			Vector2 pos(px[s], py[s]);
			const Vector2 vel(vx[s], vy[s]);
			pos += vel * (real_t)p_delta;
			px[s] = pos.x; py[s] = pos.y;
			const double m = radius[s] + OFFSCREEN_MARGIN;
			if ((double)px[s] < -m || (double)px[s] > screen_x[s] + m
					|| (double)py[s] < -m || (double)py[s] > screen_y[s] + m) {
				_emit(EV_RECYCLE, RR_EXPIRED, pos, vel);
				slot_dead[s] = 1;
			} else if (ctx_player_valid) {
				const double reach = radius[s] + ctx_player_r;
				if ((double)pos.distance_squared_to(ctx_player_pos) <= reach * reach) {
					// 撞玩家：伤害读 _panel_base_atk（门面重放）+ PIERCE_DEPLETED 回收
					_emit(EV_CONTACT_EFAST, 0, pos, vel);
					slot_dead[s] = 1;
				}
			}
		}
	} else if ((flags[s] & FLAG_PFAST) != 0) {
		// _tick_fast_player 逐式（资格判据已排除 bounce/axe/boom/converge/LTG/EF_SIZE）：
		// 寿命→直线→超射程→出界→接触预检+窄相
		lifetime_left[s] -= p_delta;
		if (lifetime_left[s] <= 0.0) {
			_emit(EV_RECYCLE, RR_EXPIRED, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));
			slot_dead[s] = 1;
		} else {
			swx[s] = px[s]; swy[s] = py[s];
			Vector2 pos(px[s], py[s]);
			const Vector2 vel(vx[s], vy[s]);
			pos += vel * (real_t)p_delta;
			px[s] = pos.x; py[s] = pos.y;
			traveled[s] += (double)vel.length() * p_delta;
			if (range_left[s] > 0.0 && traveled[s] >= range_left[s] && bounces_left[s] <= 0
					&& (flags[s] & FLAG_BOOM) == 0) {
				_emit(EV_RECYCLE, RR_EXPIRED, pos, vel);
				slot_dead[s] = 1;
			} else {
				const double m = radius[s] + OFFSCREEN_MARGIN;
				if ((double)px[s] < -m || (double)px[s] > screen_x[s] + m
						|| (double)py[s] < -m || (double)py[s] > screen_y[s] + m) {
					_emit(EV_RECYCLE, RR_EXPIRED, pos, vel);
					slot_dead[s] = 1;
				} else if (en_n > 0 && team[s] == 0) {
					_collect_pairs(s);      // 预检+窄相同口径合一（候选超集语义不变；
					                        // team 门=反弹盾折返翻 1 后走 GDScript 撞玩家臂）
				}
			}
		}
	} else {
		// tick() 慢路径逐式：寿命→斧/回旋→stash→_move→收束→边反弹→出界→接触/命中
		lifetime_left[s] -= p_delta;
		if (lifetime_left[s] <= 0.0) {
			if ((flags[s] & FLAG_AXE) != 0) {
				_emit(EV_AXE_LAND, 0, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));   // 寿命兜底=现场落地
			} else {
				_emit(EV_RECYCLE, RR_EXPIRED, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));
			}
			slot_dead[s] = 1;
		} else {
			if ((flags[s] & FLAG_AXE) != 0) {
				// _axe_step 逐式
				const Vector2 pos(px[s], py[s]);
				const Vector2 vel(vx[s], vy[s]);
				const Vector2 to_target = Vector2(target_pt_x[s], target_pt_y[s]) - pos;
				const double dist = (double)to_target.length();
				const double step = (double)vel.length() * p_delta;
				if (dist <= AXE_ARRIVE_DIST || (step > 0.0 && dist <= step)) {
					_emit(EV_AXE_LAND, 0, pos, vel);
					slot_dead[s] = 1;
				} else if (step > 0.0) {
					const Vector2 nv = to_target.normalized() * (real_t)(double)vel.length();
					vx[s] = nv.x; vy[s] = nv.y;
				}
			}
			if (slot_dead[s] == 0 && (flags[s] & FLAG_BOOM) != 0) {
				// _boom_step 逐式（_boom_icd 清扫在门面——时点等价）
				Vector2 vel(vx[s], vy[s]);
				if (boom_phase[s] == 0) {
					vel = vel * (real_t)std::pow(BOOM_DECAY_BASE, p_delta);
					const double d = (double)Vector2(px[s], py[s]).distance_to(Vector2(boom_ox[s], boom_oy[s]));
					if (d >= boom_range[s]) {
						_emit(EV_BOOM_EXPIRE_FIRE, 0, Vector2(px[s], py[s]), vel);   // ON_EXPIRE 前移闸
						boom_phase[s] = 1;
						boom_return_speed[s] = (double)vel.length();
					} else if ((double)vel.length() <= BOOM_SPEED_FLOOR) {
						_emit(EV_BOOM_EXPIRE_FIRE, 0, Vector2(px[s], py[s]), vel);   // 速度地板兜底翻相
						boom_phase[s] = 1;
						boom_return_speed[s] = 160.0;
					}
					vx[s] = vel.x; vy[s] = vel.y;
				} else if (ctx_player_valid) {
					const Vector2 pos(px[s], py[s]);
					const Vector2 to_player = ctx_player_pos - pos;
					boom_return_speed[s] = move_toward_d(boom_return_speed[s], BOOM_RETURN_MAX, BOOM_RETURN_ACC * p_delta);
					const Vector2 nv = to_player.normalized() * (real_t)boom_return_speed[s];
					vx[s] = nv.x; vy[s] = nv.y;
					if ((double)to_player.length() <= BOOM_CATCH_DIST) {
						_emit(EV_RECYCLE, RR_FORCED, pos, nv);   // 收回（双程伤害结算完毕）
						slot_dead[s] = 1;
					}
				}
				// phase 1 无锚点：velocity 不改写（漂移交由寿命兜底）
			}
			if (slot_dead[s] == 0) {
				swx[s] = px[s]; swy[s] = py[s];    // _swept_prev 步前暂存
				if (motion[s] == MOT_BALLISTIC) {
					// Ballistic._move 逐式（含内嵌 _check_edge_bounce 首调）
					Vector2 vel(vx[s], vy[s]);
					if (accel[s] != 0.0) {
						const Vector2 dir = vel.normalized();
						if (dir != Vector2(0.0f, 0.0f)) {
							const double spd = std::max((double)vel.length() + accel[s] * p_delta, 1.0);
							vel = dir * (real_t)spd;
							vx[s] = vel.x; vy[s] = vel.y;
						}
					}
					Vector2 pos(px[s], py[s]);
					pos += vel * (real_t)p_delta;
					px[s] = pos.x; py[s] = pos.y;
					traveled[s] += (double)vel.length() * p_delta;
					if (range_left[s] > 0.0 && traveled[s] >= range_left[s]
							&& bounces_left[s] <= 0 && (flags[s] & FLAG_BOOM) == 0) {
						_emit(EV_RECYCLE, RR_EXPIRED, pos, vel);
						slot_dead[s] = 1;
					} else {
						_edge_bounce(s);      // _move 尾首调
					}
				} else if (motion[s] == MOT_HOMING) {
					// Homing._move 逐式：加速 clamp → arm 直飞 / 转向 → 位移
					h_speed_cur[s] = std::min(h_speed_cur[s] + h_accel[s] * p_delta, h_speed_max[s]);
					if (h_arm_left[s] > 0.0) {
						h_arm_left[s] -= p_delta;
						const Vector2 ldir(ldir_x[s], ldir_y[s]);
						const Vector2 nv = ldir * (real_t)h_speed_cur[s];
						vx[s] = nv.x; vy[s] = nv.y;
					} else {
						_homing_track(s, p_delta);
					}
					Vector2 pos(px[s], py[s]);
					const Vector2 vel(vx[s], vy[s]);
					pos += vel * (real_t)p_delta;
					px[s] = pos.x; py[s] = pos.y;
				} else {
					Vector2 pos(px[s], py[s]);
					const Vector2 vel(vx[s], vy[s]);
					pos += vel * (real_t)p_delta;
					px[s] = pos.x; py[s] = pos.y;
				}
				if (slot_dead[s] == 0) {
					// _apply_converge_steer 逐式
					if (conv_gap[s] != 0.0 && conv_dist[s] > 0.0 && conv_done[s] < conv_dist[s]
							&& (flags[s] & FLAG_CONV_AUTHORED) == 0) {
						const double spd = (double)Vector2(vx[s], vy[s]).length();
						if (spd > CONVERGE_SPD_FLOOR) {
							const double step = std::min(spd * p_delta, conv_dist[s] - conv_done[s]);
							double shift = std::fabs(conv_gap0[s]) * (step / conv_dist[s]);
							const Vector2 perp = Vector2(vx[s], vy[s]).normalized().orthogonal();
							shift = std::min(shift, std::fabs(conv_gap[s]));
							const double sgn = conv_gap[s] < 0.0 ? -1.0 : 1.0;   // signf（守卫前非零）
							Vector2 p2(px[s], py[s]);
							p2 -= (perp * (real_t)shift) * (real_t)sgn;
							px[s] = p2.x; py[s] = p2.y;
							conv_gap[s] -= shift * sgn;
							conv_done[s] += step;
						}
					}
					_edge_bounce(s);          // tick 尾二调（Ballistic 双调幂等；其余族单弹调）
					if (slot_dead[s] == 0) {
						const double m = radius[s] + OFFSCREEN_MARGIN;   // _check_offscreen 逐式
						if ((double)px[s] < -m || (double)px[s] > screen_x[s] + m
								|| (double)py[s] < -m || (double)py[s] > screen_y[s] + m) {
							_emit(EV_RECYCLE, RR_EXPIRED, Vector2(px[s], py[s]), Vector2(vx[s], vy[s]));
							slot_dead[s] = 1;
						}
					}
				}
			}
			if (slot_dead[s] == 0 && team[s] == 0) {
				if ((flags[s] & FLAG_AXE) == 0 && en_n > 0) {
					_collect_pairs(s);        // 玩家弹窄相批产（掷斧幽灵飞行跳过）
				}
			}
			// team==1 慢路径接触判定不在此产事件——门面 writeback 后直调 pb._check_player_hit()
			// 真体（伤害源 panel_snapshot 口径与距离精判逐位保持）
		}
	}

	int32_t dirty = 0;
	if (traveled[s] != old_traveled) { dirty |= DIRTY_TRAVELED; }
	if (bounces_left[s] != old_b_left || bounces_done[s] != old_b_done) { dirty |= DIRTY_COUNTERS; }
	if (boom_phase[s] != old_boom_phase || boom_return_speed[s] != old_boom_rs) { dirty |= DIRTY_BOOM; }
	if (conv_gap[s] != old_conv_gap || conv_done[s] != old_conv_done) { dirty |= DIRTY_CONV; }
	if (h_arm_left[s] != old_arm || h_retarget_left[s] != old_rtl || h_speed_cur[s] != old_spd
			|| ldir_x[s] != old_ldx || ldir_y[s] != old_ldy) {
		dirty |= DIRTY_HOMING;
	}
	if (target_uid[s] != old_tuid) { dirty |= DIRTY_TARGET; }
	_last_dirty = dirty;
}

// ── 单弹臂（混合回落/白盒——与 GDScript 逐弹 tick 槽位同构交错） ──
Dictionary FissionProjCore::drive_slot(int32_t p_slot, double p_delta) {
	Dictionary out;
	out["live"] = false;
	out["dirty"] = 0;
	out["pos"] = Vector2();
	out["vel"] = Vector2();
	out["swept"] = Vector2();
	out["pairs"] = PackedInt32Array();
	out["ev"] = PackedInt32Array();
	out["evx"] = PackedInt32Array();
	out["evpos"] = PackedVector2Array();
	out["evvel"] = PackedVector2Array();
	if (!_slot_ok(p_slot)) {
		return out;
	}
	const int32_t s = p_slot;
	out_ev.clear(); out_evx.clear(); out_pairs.clear();
	out_evpos.clear(); out_evvel.clear();
	out_ev_slot.clear(); out_pair_slot.clear();
	_drive_step(s, p_delta);
	out["live"] = slot_dead[s] == 0;
	out["pos"] = Vector2(px[s], py[s]);
	out["vel"] = Vector2(vx[s], vy[s]);
	out["swept"] = Vector2(swx[s], swy[s]);
	out["dirty"] = _last_dirty;
	out["d_traveled"] = traveled[s];
	out["i_b_left"] = bounces_left[s];
	out["i_b_done"] = bounces_done[s];
	out["i_boom_phase"] = boom_phase[s];
	out["d_boom_rs"] = boom_return_speed[s];
	out["d_conv_gap"] = conv_gap[s];
	out["d_conv_done"] = conv_done[s];
	out["d_arm"] = h_arm_left[s];
	out["d_rtl"] = h_retarget_left[s];
	out["d_spd"] = h_speed_cur[s];
	out["v_ldir"] = Vector2(ldir_x[s], ldir_y[s]);
	out["d_tuid"] = target_uid[s];
	out["ev"] = out_ev;
	out["evx"] = out_evx;
	out["evpos"] = out_evpos;
	out["evvel"] = out_evvel;
	out["pairs"] = out_pairs;
	n_pairs_out += (int64_t)out_pairs.size();
	return out;
}

// ── 批驱臂（整池一次；出批全 SoA 平行数组+槽位流——序=入参槽序） ──
Dictionary FissionProjCore::drive_batch(const PackedInt32Array &p_slots, double p_delta) {
	Dictionary out;
	const int32_t n = (int32_t)p_slots.size();
	PackedInt32Array r_slots, r_dirty, r_b_left, r_b_done, r_boom_phase;
	PackedByteArray r_live;
	PackedVector2Array r_pos, r_vel, r_swept, r_ldir;
	PackedFloat64Array r_traveled, r_boom_rs, r_conv_gap, r_conv_done, r_arm, r_rtl, r_spd;
	PackedInt64Array r_tuid;
	r_slots.resize(n);
	r_live.resize(n);
	r_dirty.resize(n);
	r_pos.resize(n);
	r_vel.resize(n);
	r_swept.resize(n);
	r_traveled.resize(n);
	r_b_left.resize(n);
	r_b_done.resize(n);
	r_boom_phase.resize(n);
	r_boom_rs.resize(n);
	r_conv_gap.resize(n);
	r_conv_done.resize(n);
	r_arm.resize(n);
	r_rtl.resize(n);
	r_spd.resize(n);
	r_ldir.resize(n);
	r_tuid.resize(n);
	out_ev.clear(); out_evx.clear(); out_pairs.clear();
	out_evpos.clear(); out_evvel.clear();
	out_ev_slot.clear(); out_pair_slot.clear();
	for (int32_t i = 0; i < n; ++i) {
		const int32_t s = p_slots[i];
		r_slots[i] = s;                     // 行→槽回看（未登记占位行 slot=-1 门面跳过）
		if (!_slot_ok(s)) {
			r_live[i] = 0;
			r_dirty[i] = 0;
			r_pos[i] = Vector2();
			r_vel[i] = Vector2();
			r_swept[i] = Vector2();
			r_traveled[i] = 0.0;
			r_b_left[i] = 0;
			r_b_done[i] = 0;
			r_boom_phase[i] = 0;
			r_boom_rs[i] = 0.0;
			r_conv_gap[i] = 0.0;
			r_conv_done[i] = 0.0;
			r_arm[i] = 0.0;
			r_rtl[i] = 0.0;
			r_spd[i] = 0.0;
			r_ldir[i] = Vector2();
			r_tuid[i] = 0;
			continue;
		}
		_drive_step(s, p_delta);
		r_live[i] = slot_dead[s] == 0 ? 1 : 0;
		r_dirty[i] = _last_dirty;
		r_pos[i] = Vector2(px[s], py[s]);
		r_vel[i] = Vector2(vx[s], vy[s]);
		r_swept[i] = Vector2(swx[s], swy[s]);
		r_traveled[i] = traveled[s];
		r_b_left[i] = bounces_left[s];
		r_b_done[i] = bounces_done[s];
		r_boom_phase[i] = boom_phase[s];
		r_boom_rs[i] = boom_return_speed[s];
		r_conv_gap[i] = conv_gap[s];
		r_conv_done[i] = conv_done[s];
		r_arm[i] = h_arm_left[s];
		r_rtl[i] = h_retarget_left[s];
		r_spd[i] = h_speed_cur[s];
		r_ldir[i] = Vector2(ldir_x[s], ldir_y[s]);
		r_tuid[i] = target_uid[s];
	}
	PackedInt32Array ev, evx, ev_slot, pair_slot, pair_idx;
	ev.resize((int32_t)out_ev.size());
	evx.resize((int32_t)out_ev.size());
	ev_slot.resize((int32_t)out_ev_slot.size());
	for (int32_t i = 0; i < (int32_t)out_ev.size(); ++i) {
		ev[i] = out_ev[i];
		evx[i] = out_evx[i];
	}
	for (int32_t i = 0; i < (int32_t)out_ev_slot.size(); ++i) {
		ev_slot[i] = out_ev_slot[i];
	}
	pair_slot.resize((int32_t)out_pair_slot.size());
	pair_idx.resize((int32_t)out_pairs.size());
	for (int32_t i = 0; i < (int32_t)out_pair_slot.size(); ++i) {
		pair_slot[i] = out_pair_slot[i];
	}
	for (int32_t i = 0; i < (int32_t)out_pairs.size(); ++i) {
		pair_idx[i] = out_pairs[i];
	}
	out["n"] = n;
	out["slots"] = r_slots;
	out["live"] = r_live;
	out["dirty"] = r_dirty;
	out["pos"] = r_pos;
	out["vel"] = r_vel;
	out["swept"] = r_swept;
	out["d_traveled"] = r_traveled;
	out["i_b_left"] = r_b_left;
	out["i_b_done"] = r_b_done;
	out["i_boom_phase"] = r_boom_phase;
	out["d_boom_rs"] = r_boom_rs;
	out["d_conv_gap"] = r_conv_gap;
	out["d_conv_done"] = r_conv_done;
	out["d_arm"] = r_arm;
	out["d_rtl"] = r_rtl;
	out["d_spd"] = r_spd;
	out["v_ldir"] = r_ldir;
	out["d_tuid"] = r_tuid;
	out["ev"] = ev;
	out["evx"] = evx;
	out["ev_slot"] = ev_slot;
	out["evpos"] = out_evpos;
	out["evvel"] = out_evvel;
	out["pair_slot"] = pair_slot;
	out["pair_idx"] = pair_idx;
	n_pairs_out += (int64_t)out_pairs.size();
	return out;
}

// ── 插值三口（注册序批出；slots/pos 平行） ──
void FissionProjCore::ip_snapshot_step() {
	for (int32_t s : slot_order) {
		ip_prev_x[s] = ip_curr_x[s];
		ip_prev_y[s] = ip_curr_y[s];
		ip_curr_x[s] = px[s];
		ip_curr_y[s] = py[s];
	}
}

Dictionary FissionProjCore::ip_restore_batch() const {
	PackedInt32Array slots;
	PackedVector2Array poss;
	for (int32_t s : slot_order) {
		slots.push_back(s);
		poss.push_back(Vector2(ip_curr_x[s], ip_curr_y[s]));
	}
	Dictionary out;
	out["slots"] = slots;
	out["pos"] = poss;
	return out;
}

Dictionary FissionProjCore::ip_render_batch(double p_alpha) {
	PackedInt32Array slots;
	PackedVector2Array poss;
	const real_t a = (real_t)p_alpha;        // GDScript lerp 权重 f64→f32 同截断点
	for (int32_t s : slot_order) {
		slots.push_back(s);
		poss.push_back(Vector2(ip_prev_x[s], ip_prev_y[s]).lerp(Vector2(ip_curr_x[s], ip_curr_y[s]), a));
	}
	Dictionary out;
	out["slots"] = slots;
	out["pos"] = poss;
	return out;
}

Vector2 FissionProjCore::probe_pos(int32_t p_slot) const {
	return _slot_ok(p_slot) ? Vector2(px[p_slot], py[p_slot]) : Vector2();
}

Vector2 FissionProjCore::probe_vel(int32_t p_slot) const {
	return _slot_ok(p_slot) ? Vector2(vx[p_slot], vy[p_slot]) : Vector2();
}
