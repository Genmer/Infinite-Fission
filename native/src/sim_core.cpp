#include "sim_core.h"

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_int32_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>

#include <algorithm>

using namespace godot;

namespace {
constexpr int32_t SIM_INITIAL_CAP = 64;
constexpr int32_t SIM_MAX_CAP = 512;     // 敌池 128 容量 ×裕量（静载阀门先例口径）
} // namespace

FissionSimCore::FissionSimCore() {
	_grow(SIM_INITIAL_CAP);
}

FissionSimCore::~FissionSimCore() {}

void FissionSimCore::_bind_methods() {
	ClassDB::bind_method(D_METHOD("register_slot", "behavior", "flags", "pos", "speed", "hitbox_r", "hp", "contact_dmg"), &FissionSimCore::register_slot);
	ClassDB::bind_method(D_METHOD("unregister_slot", "slot"), &FissionSimCore::unregister_slot);
	ClassDB::bind_method(D_METHOD("slot_count"), &FissionSimCore::slot_count);
	ClassDB::bind_method(D_METHOD("feed_frame_context", "slots", "sfs", "sanctuary_r", "contact_radial", "boost_geom", "player_valid", "world_size"), &FissionSimCore::feed_frame_context);
	ClassDB::bind_method(D_METHOD("step", "frame_stamp", "delta", "player_pos", "player_vel", "player_r"), &FissionSimCore::step);
	ClassDB::bind_method(D_METHOD("render_write_enemies", "alpha"), &FissionSimCore::render_write_enemies);
	ClassDB::bind_method(D_METHOD("apply_damage", "slot", "amount"), &FissionSimCore::apply_damage);
	ClassDB::bind_method(D_METHOD("apply_knockback", "slot", "vel_delta"), &FissionSimCore::apply_knockback);
	ClassDB::bind_method(D_METHOD("apply_displacement", "slots", "deltas"), &FissionSimCore::apply_displacement);
	ClassDB::bind_method(D_METHOD("teleport", "slot", "pos"), &FissionSimCore::teleport);
	ClassDB::bind_method(D_METHOD("set_status", "slot", "key", "vals"), &FissionSimCore::set_status);
	ClassDB::bind_method(D_METHOD("resolve_damage_batch", "batch"), &FissionSimCore::resolve_damage_batch);   // wave2 T3 结算批口（加法式扩展·主控授权 dwfq-cfb3b1cf-4）
	ClassDB::bind_method(D_METHOD("probe_hp", "slot"), &FissionSimCore::probe_hp);
	ClassDB::bind_method(D_METHOD("probe_pos", "slot"), &FissionSimCore::probe_pos);
	ClassDB::bind_method(D_METHOD("probe_knock", "slot"), &FissionSimCore::probe_knock);
	ClassDB::bind_method(D_METHOD("write_port_damage_count"), &FissionSimCore::write_port_damage_count);
	ClassDB::bind_method(D_METHOD("write_port_knock_count"), &FissionSimCore::write_port_knock_count);
	ClassDB::bind_method(D_METHOD("write_port_status_count"), &FissionSimCore::write_port_status_count);
	ClassDB::bind_method(D_METHOD("write_port_teleport_count"), &FissionSimCore::write_port_teleport_count);
	ClassDB::bind_method(D_METHOD("write_port_displace_count"), &FissionSimCore::write_port_displace_count);
	ClassDB::bind_method(D_METHOD("write_port_ctx_count"), &FissionSimCore::write_port_ctx_count);
}

void FissionSimCore::_grow(int32_t p_new_cap) {
	if (p_new_cap <= cap) {
		return;
	}
	p_new_cap = std::min(p_new_cap, SIM_MAX_CAP);
	const int32_t old_cap = cap;
	cap = p_new_cap;
	used.resize(cap);
	full_native.resize(cap);
	is_dart.resize(cap);
	is_volatile.resize(cap);
	is_dead.resize(cap);
	behavior.resize(cap);
	st_speed.resize(cap);
	st_hitbox_r.resize(cap);
	st_hp.resize(cap);
	st_contact_dmg.resize(cap);
	t_ext_slow_left.resize(cap);
	t_ext_slow_mult.resize(cap);
	t_fuse_mark_left.resize(cap);
	t_guard_left.resize(cap);
	t_charge_cd_left.resize(cap);
	t_detonate_icd_left.resize(cap);
	t_reflect_cd.resize(cap);
	t_fuse_left.resize(cap);
	pos_x.resize(cap);
	pos_y.resize(cap);
	knock_x.resize(cap);
	knock_y.resize(cap);
	vest_x.resize(cap);
	vest_y.resize(cap);
	last_px.resize(cap);
	last_py.resize(cap);
	last_valid.resize(cap);
	dash_state.resize(cap);
	dash_left.resize(cap);
	dash_dir_x.resize(cap);
	dash_dir_y.resize(cap);
	fuse_armed.resize(cap);
	rprev_x.resize(cap);
	rprev_y.resize(cap);
	rcurr_x.resize(cap);
	rcurr_y.resize(cap);
	sf_feed.resize(cap);
	wb_mark.resize(cap);
	wb_was.resize(cap);
	s_vest_x.resize(cap);
	s_vest_y.resize(cap);
	s_last_px.resize(cap);
	s_last_py.resize(cap);
	s_last_valid.resize(cap);
	for (int32_t s = old_cap; s < cap; ++s) {
		free_slots.push_back(s);
		used[s] = 0;
	}
}

bool FissionSimCore::_slot_ok(int32_t p_slot) const {
	return p_slot >= 0 && p_slot < cap && used[p_slot] != 0;
}

int32_t FissionSimCore::register_slot(int32_t p_behavior, int32_t p_flags, const Vector2 &p_pos,
		double p_speed, double p_hitbox_r, double p_hp, double p_contact_dmg) {
	if (free_slots.empty()) {
		const int32_t before = cap;
		_grow(cap * 2);
		if (cap == before) {
			return -1;                      // 容量顶（SIM_MAX_CAP）——门面回落不登记
		}
	}
	const int32_t slot = free_slots.back();
	free_slots.pop_back();
	used[slot] = 1;
	full_native[slot] = (p_flags & FLAG_FULL_NATIVE) != 0 ? 1 : 0;
	is_dart[slot] = (p_flags & FLAG_KIND_DART) != 0 ? 1 : 0;
	is_volatile[slot] = (p_flags & FLAG_KIND_VOLATILE) != 0 ? 1 : 0;
	is_dead[slot] = 0;
	behavior[slot] = p_behavior;
	st_speed[slot] = p_speed;
	st_hitbox_r[slot] = p_hitbox_r;
	st_hp[slot] = p_hp;
	st_contact_dmg[slot] = p_contact_dmg;
	// 出生态计时器全组清零（spawn/_reset_marks/_reset_state 三路收口的核侧同款）
	t_ext_slow_left[slot] = 0.0;
	t_ext_slow_mult[slot] = 1.0;
	t_fuse_mark_left[slot] = 0.0;
	t_guard_left[slot] = 0.0;
	t_charge_cd_left[slot] = 0.0;
	t_detonate_icd_left[slot] = 0.0;
	t_reflect_cd[slot] = 0.0;
	t_fuse_left[slot] = 0.0;
	fuse_armed[slot] = 0;
	wb_mark[slot] = 0;
	wb_was[slot] = 0;
	s_vest_x[slot] = 0.0f;
	s_vest_y[slot] = 0.0f;
	s_last_valid[slot] = 0;
	pos_x[slot] = p_pos.x;
	pos_y[slot] = p_pos.y;
	knock_x[slot] = 0.0f;
	knock_y[slot] = 0.0f;
	vest_x[slot] = 0.0f;
	vest_y[slot] = 0.0f;
	last_valid[slot] = 0;
	dash_state[slot] = 0;
	dash_left[slot] = 0.0;
	dash_dir_x[slot] = 0.0f;
	dash_dir_y[slot] = 0.0f;
	sf_feed[slot] = 1.0;
	rprev_x[slot] = p_pos.x;
	rprev_y[slot] = p_pos.y;
	rcurr_x[slot] = p_pos.x;
	rcurr_y[slot] = p_pos.y;
	order.push_back(slot);
	return slot;
}

void FissionSimCore::unregister_slot(int32_t p_slot) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	used[p_slot] = 0;
	auto it = std::find(order.begin(), order.end(), p_slot);   // 保序删除（活跃表 erase 同款）
	if (it != order.end()) {
		order.erase(it);
	}
	free_slots.push_back(p_slot);
}

int32_t FissionSimCore::slot_count() const {
	return static_cast<int32_t>(order.size());
}

void FissionSimCore::feed_frame_context(const PackedInt32Array &p_slots, const PackedFloat64Array &p_sfs,
		double p_sanctuary_r, bool p_contact_radial, bool p_boost_geom,
		bool p_player_valid, const Vector2 &p_world_size) {
	const int32_t n = static_cast<int32_t>(p_slots.size());
	for (int32_t i = 0; i < n; ++i) {
		const int32_t s = p_slots[i];
		if (_slot_ok(s)) {
			sf_feed[s] = i < static_cast<int32_t>(p_sfs.size()) ? p_sfs[i] : 1.0;
		}
	}
	ctx_sanctuary_r = p_sanctuary_r;
	ctx_contact_radial = p_contact_radial;
	ctx_boost_geom = p_boost_geom;
	ctx_player_valid = p_player_valid;
	ctx_world_x = p_world_size.x;
	ctx_world_y = p_world_size.y;
	++port_ctx_n;
}

void FissionSimCore::_render_advance(int32_t p_slot, const Vector2 &p_pos) {
	rprev_x[p_slot] = rcurr_x[p_slot];
	rprev_y[p_slot] = rcurr_y[p_slot];
	rcurr_x[p_slot] = p_pos.x;
	rcurr_y[p_slot] = p_pos.y;
}

void FissionSimCore::_wb_clear() {
	for (int32_t s : order) {
		wb_mark[s] = 0;
	}
}

// 当前活跃组位（writeback 脏位协议，与门面 consume 位序冻结一致）：
//   bit0 pos 恒发 / bit1 knock_vel / bit2 ext_slow / bit3 fuse_mark / bit4 marks 三计时
//   / bit5 reflect_cd / bit6 自爆引导组 / bit7 dart 组 / bit8 vel_est+last_pos（值比较）
int32_t FissionSimCore::_wb_active(int32_t s) const {
	int32_t cur = 1;
	if (knock_x[s] != 0.0f || knock_y[s] != 0.0f) {
		cur |= 2;
	}
	if (t_ext_slow_left[s] > 0.0 || t_ext_slow_mult[s] != 1.0) {
		cur |= 4;
	}
	if (t_fuse_mark_left[s] > 0.0) {
		cur |= 8;
	}
	if (t_guard_left[s] > 0.0 || t_charge_cd_left[s] > 0.0 || t_detonate_icd_left[s] > 0.0) {
		cur |= 16;
	}
	if (t_reflect_cd[s] > 0.0) {
		cur |= 32;
	}
	if (fuse_armed[s] != 0 || t_fuse_left[s] > 0.0) {
		cur |= 64;
	}
	if (dash_state[s] != 0 || dash_left[s] > 0.0) {
		cur |= 128;
	}
	if (vest_x[s] != s_vest_x[s] || vest_y[s] != s_vest_y[s] || last_valid[s] != s_last_valid[s]
			|| (last_valid[s] != 0 && (last_px[s] != s_last_px[s] || last_py[s] != s_last_py[s]))) {
		cur |= 256;
	}
	return cur;
}

Dictionary FissionSimCore::step(int64_t p_frame_stamp, double p_delta,
		const Vector2 &p_player_pos, const Vector2 &p_player_vel, double p_player_r) {
	death_fifo.clear();
	contact_slots.clear();
	contact_dmg.clear();
	contact_suppressed = 0;
	event_types.clear();
	event_slots.clear();
	_wb_clear();
	_step_full_slots(p_delta, p_player_pos, p_player_r);

	// writeback 批（全量步进槽；SoA 平行数组——门面按槽解包写 Enemy 成员；脏位组
	// 协议见 _wb_active 注：未置位组门面跳过读写——典型敌帧只有 pos 一写）
	PackedInt32Array wb_slots;
	PackedVector2Array wb_pos, wb_knock, wb_dash_dir, wb_vest, wb_last;
	PackedFloat64Array wb_esl, wb_esm, wb_fml, wb_gl, wb_ccl, wb_dil, wb_rcd, wb_fl, wb_dl;
	PackedInt32Array wb_fuse_armed, wb_dash_state, wb_last_valid, wb_dirty;
	// player_vel 参数为本帧玩家速度（步进不消费——速度估计差分口径在槽内自持锚点；
	// 形参冻结供 wave2 弹侧消费）
	for (int32_t i = static_cast<int32_t>(order.size()) - 1; i >= 0; --i) {
		const int32_t s = order[i];
		if (!full_native[s] || !wb_mark[s]) {        // wb_mark=本 step 实际步进（步内死亡含）
			continue;
		}
		const int32_t cur_active = _wb_active(s);   // int32 承载 bit8（uint8 会截断成死位）
		const int32_t dirty = cur_active | wb_was[s];
		wb_was[s] = cur_active;                      // 归零帧末次发送后停发（was 拍清）
		if (cur_active & 256) {                      // vel_est/last 已发送镜像随发随更
			s_vest_x[s] = vest_x[s];
			s_vest_y[s] = vest_y[s];
			s_last_valid[s] = last_valid[s];
			s_last_px[s] = last_px[s];
			s_last_py[s] = last_py[s];
		}
		wb_slots.push_back(s);
		wb_dirty.push_back(dirty);
		wb_pos.push_back(Vector2(pos_x[s], pos_y[s]));
		wb_knock.push_back(Vector2(knock_x[s], knock_y[s]));
		wb_esl.push_back(t_ext_slow_left[s]);
		wb_esm.push_back(t_ext_slow_mult[s]);
		wb_fml.push_back(t_fuse_mark_left[s]);
		wb_gl.push_back(t_guard_left[s]);
		wb_ccl.push_back(t_charge_cd_left[s]);
		wb_dil.push_back(t_detonate_icd_left[s]);
		wb_rcd.push_back(t_reflect_cd[s]);
		wb_fl.push_back(t_fuse_left[s]);
		wb_fuse_armed.push_back(fuse_armed[s] ? 1 : 0);
		wb_dash_state.push_back(dash_state[s]);
		wb_dl.push_back(dash_left[s]);
		wb_dash_dir.push_back(Vector2(dash_dir_x[s], dash_dir_y[s]));
		wb_vest.push_back(Vector2(vest_x[s], vest_y[s]));
		wb_last.push_back(last_valid[s] ? Vector2(last_px[s], last_py[s]) : Vector2(INFINITY, INFINITY));
		wb_last_valid.push_back(last_valid[s] ? 1 : 0);
	}
	Dictionary writeback;
	writeback["slots"] = wb_slots;
	writeback["dirty"] = wb_dirty;
	writeback["pos"] = wb_pos;
	writeback["knock_vel"] = wb_knock;
	writeback["ext_slow_left"] = wb_esl;
	writeback["ext_slow_mult"] = wb_esm;
	writeback["fuse_mark_left"] = wb_fml;
	writeback["guard_left"] = wb_gl;
	writeback["charge_cd_left"] = wb_ccl;
	writeback["detonate_icd_left"] = wb_dil;
	writeback["reflect_cd"] = wb_rcd;
	writeback["fuse_left"] = wb_fl;
	writeback["fuse_armed"] = wb_fuse_armed;
	writeback["dash_state"] = wb_dash_state;
	writeback["dash_left"] = wb_dl;
	writeback["dash_dir"] = wb_dash_dir;
	writeback["vel_est"] = wb_vest;
	writeback["last_player_pos"] = wb_last;
	writeback["last_valid"] = wb_last_valid;

	PackedInt32Array deaths;
	for (int32_t s : death_fifo) {
		deaths.push_back(s);
	}
	PackedInt32Array c_slots;
	PackedFloat64Array c_dmg;
	for (size_t i = 0; i < contact_slots.size(); ++i) {
		c_slots.push_back(contact_slots[i]);
		c_dmg.push_back(contact_dmg[i]);
	}
	Array events;
	for (size_t i = 0; i < event_types.size(); ++i) {
		Dictionary ev;
		ev["type"] = event_types[i];
		ev["slot"] = event_slots[i];
		events.append(ev);
	}
	Dictionary out;
	out["frame_stamp"] = p_frame_stamp;
	out["enemy_deaths"] = deaths;
	out["contact_slots"] = c_slots;
	out["contact_dmg"] = c_dmg;
	out["contact_suppressed"] = contact_suppressed;
	out["enemy_events"] = events;
	out["writeback"] = writeback;
	return out;
}

PackedVector2Array FissionSimCore::render_write_enemies(double p_alpha) const {
	PackedVector2Array out;
	const real_t a = static_cast<real_t>(p_alpha);   // GDScript lerp 权重 f64→f32 同截断点
	for (int32_t s : order) {
		Vector2 prev(rprev_x[s], rprev_y[s]);
		Vector2 curr(rcurr_x[s], rcurr_y[s]);
		out.push_back(prev.lerp(curr, a));
	}
	return out;
}

void FissionSimCore::apply_damage(int32_t p_slot, double p_amount) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	++port_damage_n;
	st_hp[p_slot] -= std::max(p_amount, 0.0);
	if (st_hp[p_slot] <= 0.0) {
		st_hp[p_slot] = 0.0;
		is_dead[p_slot] = 1;
		if (std::find(death_fifo.begin(), death_fifo.end(), p_slot) == death_fifo.end()) {
			death_fifo.push_back(p_slot);            // FIFO 幂等（同帧多次写血只入队一次）
		}
	}
}

void FissionSimCore::apply_knockback(int32_t p_slot, const Vector2 &p_vel_delta) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	++port_knock_n;
	knock_x[p_slot] += p_vel_delta.x;
	knock_y[p_slot] += p_vel_delta.y;
}

void FissionSimCore::apply_displacement(const PackedInt32Array &p_slots, const PackedVector2Array &p_deltas) {
	const int32_t n = static_cast<int32_t>(p_slots.size());
	for (int32_t i = 0; i < n; ++i) {
		const int32_t s = p_slots[i];
		if (!_slot_ok(s)) {
			continue;
		}
		++port_displace_n;
		pos_x[s] += p_deltas[i].x;
		pos_y[s] += p_deltas[i].y;
		rcurr_x[s] = pos_x[s];                       // 步内写位帧末统一收编（_ip_curr=真位口径）
		rcurr_y[s] = pos_y[s];
	}
}

void FissionSimCore::teleport(int32_t p_slot, const Vector2 &p_pos) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	++port_teleport_n;
	pos_x[p_slot] = p_pos.x;
	pos_y[p_slot] = p_pos.y;
	rcurr_x[p_slot] = p_pos.x;                       // prev 不动——同帧渲染 lerp(prev,curr) 沿 GDScript 快照节奏
	rcurr_y[p_slot] = p_pos.y;
}

void FissionSimCore::set_status(int32_t p_slot, int32_t p_key, const Dictionary &p_vals) {
	if (!_slot_ok(p_slot)) {
		return;
	}
	++port_status_n;
	switch (p_key) {
		case STATUS_FUSE_MARK: {
			// apply_fuse_mark 幂等刷新（enemy.gd:1220——重复命中取 max）
			const double dur = std::max((double)p_vals.get("duration", 0.0), 0.0);
			const double amp = std::max((double)p_vals.get("amp", 1.0), 1.0);
			t_fuse_mark_left[p_slot] = std::max(t_fuse_mark_left[p_slot], dur);
			// amp 镜像仅观测（步进不消费——引爆乘区在武器侧结算）；
			// 记到 ext_slow_mult 之外的观测位无意义，忽略 amp 值本身。
			break;
		}
		case STATUS_EXT_SLOW: {
			t_ext_slow_mult[p_slot] = (double)p_vals.get("mult", 1.0);
			t_ext_slow_left[p_slot] = (double)p_vals.get("left", 0.0);
			break;
		}
		case STATUS_MARKS: {
			if (p_vals.has("guard_left")) {
				t_guard_left[p_slot] = (double)p_vals["guard_left"];
			}
			if (p_vals.has("charge_cd_left")) {
				t_charge_cd_left[p_slot] = (double)p_vals["charge_cd_left"];
			}
			if (p_vals.has("detonate_icd_left")) {
				t_detonate_icd_left[p_slot] = (double)p_vals["detonate_icd_left"];
			}
			break;
		}
		case STATUS_CANCEL_FUSE: {
			fuse_armed[p_slot] = 0;
			t_fuse_left[p_slot] = 0.0;
			break;
		}
		case STATUS_HP_SYNC: {
			st_hp[p_slot] = (double)p_vals.get("hp", st_hp[p_slot]);
			const int32_t dead = (int32_t)p_vals.get("dead", 0);
			if (dead != 0 && !is_dead[p_slot]) {
				is_dead[p_slot] = 1;
				if (std::find(death_fifo.begin(), death_fifo.end(), p_slot) == death_fifo.end()) {
					death_fifo.push_back(p_slot);
				}
			}
			break;
		}
		default:
			break;
	}
}

double FissionSimCore::probe_hp(int32_t p_slot) const {
	return _slot_ok(p_slot) ? st_hp[p_slot] : -1.0;
}

Vector2 FissionSimCore::probe_pos(int32_t p_slot) const {
	return _slot_ok(p_slot) ? Vector2(pos_x[p_slot], pos_y[p_slot]) : Vector2();
}

Vector2 FissionSimCore::probe_knock(int32_t p_slot) const {
	return _slot_ok(p_slot) ? Vector2(knock_x[p_slot], knock_y[p_slot]) : Vector2();
}

int64_t FissionSimCore::write_port_damage_count() const { return port_damage_n; }
int64_t FissionSimCore::write_port_knock_count() const { return port_knock_n; }
int64_t FissionSimCore::write_port_status_count() const { return port_status_n; }
int64_t FissionSimCore::write_port_teleport_count() const { return port_teleport_n; }
int64_t FissionSimCore::write_port_displace_count() const { return port_displace_n; }
int64_t FissionSimCore::write_port_ctx_count() const { return port_ctx_n; }
