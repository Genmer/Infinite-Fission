#include "sim_core.h"

#include <godot_cpp/core/math.hpp>

#include <algorithm>

using namespace godot;

// sim_enemy.cpp（R299 敌行为分型步进）：逐式镜像 enemy.gd tick 的 CHASE 族全量面
// （计时器全组/击退积分/速度估计差分/dart 状态机/自爆引导/接触+sanctuary）。
// 纯表现段（_tick_visual/闪白/渐显）与混合 tick 面（RANGED/BLINK/Boss/词缀技掷骰）留
// GDScript——本文件只步进 FLAG_FULL_NATIVE 槽。
//
// 截断点对齐纪律（与 GDScript 引擎运算逐处一致）：
//   · 纯标量链（spd=speed*sf*…）全程 double，仅在 Vector2 乘处截断 real_t（godot-cpp
//     Vector2::operator*(const real_t&) 与 GDScript Variant 同式）；
//   · Vector2 链保持 GDScript 源码左结合序（dir*speed*sf*delta 为逐级向量乘——与
//     grunt 的「标量积先乘完再一次截断」不同形，逐式照抄不合并）；
//   · lerp/normalized/distance_to/distance_squared_to 走 godot-cpp 同式实现（real_t=f32，
//     -ffp-contract=off 禁收缩）；权重/阈值比较升 double 与 GDScript 字面量语义一致。
// 数值常量真源=enemy.gd 常量块（本侧镜像值；两臂对拍套件锁等价）。
namespace {

constexpr double VOLATILE_FUSE_TIME = 1.2;       // enemy.gd VOLATILE_FUSE_TIME
constexpr double VOLATILE_CHARGE_SPEED = 260.0;  // enemy.gd VOLATILE_CHARGE_SPEED
constexpr double VOLATILE_TRIGGER_SLACK = 4.0;   // enemy.gd VOLATILE_TRIGGER_SLACK
constexpr double DASH_CHARGE_TIME = 0.3;         // enemy.gd DASH_* 常量组
constexpr double DASH_GO_TIME = 0.35;
constexpr double DASH_RECOVER_TIME = 0.25;
constexpr double DASH_CRUISE_TIME = 0.9;
constexpr double DASH_SPEED_MULT = 1.9;
constexpr double KNOCK_DAMP = 9.0;               // enemy.gd 击退阻尼（9/s）

} // namespace

void FissionSimCore::_step_full_slots(double p_delta, const Vector2 &p_player_pos, double p_player_r) {
	// 内嵌 CSR：order 倒序压排=步进序（与 GameLoop ⑤ 敌循环倒序同构；构建器供 wave2
	// 弹/结算域铺空间索引复用）。
	step_csr.clear();
	step_csr.reserve(order.size() + 1);
	for (int32_t i = static_cast<int32_t>(order.size()) - 1; i >= 0; --i) {
		const int32_t s = order[i];
		if (full_native[s] != 0 && is_dead[s] == 0) {
			step_csr.push_back(s);
		}
	}
	const bool pv = ctx_player_valid;
	for (int32_t idx = 0; idx < static_cast<int32_t>(step_csr.size()); ++idx) {
		const int32_t s = step_csr[idx];
		wb_mark[s] = 1;                              // 本 step 实际步进标记（步内死亡仍 writeback）
		// ── 状态效果速度因子（enemy.gd :876-886）──
		double sf = sf_feed[s];                       // elemental sf（门面喂，double 全程）
		if (t_ext_slow_left[s] > 0.0) {
			t_ext_slow_left[s] = std::max(t_ext_slow_left[s] - p_delta, 0.0);
			if (t_ext_slow_left[s] <= 0.0) {
				t_ext_slow_mult[s] = 1.0;
			} else {
				sf *= t_ext_slow_mult[s];
			}
		}
		// ── 通用标记计时器组（:889-896，f64 max(x−δ,0)）──
		if (t_fuse_mark_left[s] > 0.0) {
			t_fuse_mark_left[s] = std::max(t_fuse_mark_left[s] - p_delta, 0.0);
		}
		if (t_guard_left[s] > 0.0) {
			t_guard_left[s] = std::max(t_guard_left[s] - p_delta, 0.0);
		}
		if (t_charge_cd_left[s] > 0.0) {
			t_charge_cd_left[s] = std::max(t_charge_cd_left[s] - p_delta, 0.0);
		}
		if (t_detonate_icd_left[s] > 0.0) {
			t_detonate_icd_left[s] = std::max(t_detonate_icd_left[s] - p_delta, 0.0);
		}
		Vector2 pos(pos_x[s], pos_y[s]);
		Vector2 kv(knock_x[s], knock_y[s]);
		// ── 击退冲量衰减位移（:899-901）──
		if (kv != Vector2(0, 0)) {
			pos += kv * static_cast<real_t>(p_delta);
			kv = kv.lerp(Vector2(0, 0), static_cast<real_t>(std::min(KNOCK_DAMP * p_delta, 1.0)));
		}
		// ── 玩家速度估计差分（:902-907——逐槽锚点+平滑，per-enemy 状态镜像）──
		if (pv) {
			if (last_valid[s] != 0) {
				const Vector2 lp(last_px[s], last_py[s]);
				const Vector2 diff = p_player_pos - lp;
				// GDScript: diff / maxf(delta, 0.001)——Vector2/real_t 同截断点
				const Vector2 est = diff / static_cast<real_t>(std::max(p_delta, 0.001));
				const Vector2 cur(vest_x[s], vest_y[s]);
				const Vector2 smoothed = cur.lerp(est, static_cast<real_t>(0.35));
				vest_x[s] = smoothed.x;
				vest_y[s] = smoothed.y;
			}
			last_px[s] = p_player_pos.x;
			last_py[s] = p_player_pos.y;
			last_valid[s] = 1;
		}
		// ── 反弹盾冷却（:909-910）──
		if (t_reflect_cd[s] > 0.0) {
			t_reflect_cd[s] = std::max(t_reflect_cd[s] - p_delta, 0.0);
		}
		// ── 行为分型（:911-937——全量槽恒 CHASE 族；enrage/stagger/词缀面不在全量槽）──
		if (behavior[s] == 0 /* GameConst.EnemyBehavior.CHASE */ && pv) {
			if (is_dart[s] != 0) {
				// E2 疾冲状态机（enemy.gd _tick_dart_chase 逐式）
				dash_left[s] -= p_delta;
				if (dash_left[s] <= 0.0) {
					switch (dash_state[s]) {
						case 0:
							dash_state[s] = 1;
							dash_left[s] = DASH_CHARGE_TIME;
							break;
						case 1: {
							const Vector2 d = (p_player_pos - pos).normalized();
							dash_dir_x[s] = d.x;
							dash_dir_y[s] = d.y;
							dash_state[s] = 2;
							dash_left[s] = DASH_GO_TIME;
							break;
						}
						case 2:
							dash_state[s] = 3;
							dash_left[s] = DASH_RECOVER_TIME;
							break;
						default:
							dash_state[s] = 0;
							dash_left[s] = DASH_CRUISE_TIME;
							break;
					}
				}
				switch (dash_state[s]) {
					case 0: {
						const Vector2 dir = (p_player_pos - pos).normalized();
						pos += dir * static_cast<real_t>(st_speed[s]) * static_cast<real_t>(sf) * static_cast<real_t>(p_delta);
						break;
					}
					case 1:
						break;                          // 蓄力：原地（表现层留 GDScript）
					case 2: {
						const Vector2 dd(dash_dir_x[s], dash_dir_y[s]);
						pos += dd * static_cast<real_t>(st_speed[s]) * static_cast<real_t>(DASH_SPEED_MULT) * static_cast<real_t>(p_delta);
						// 撞界/贴身回弹（比较升 double 与 GDScript 字面量语义一致）
						if (static_cast<double>(pos.x) <= st_hitbox_r[s]
								|| static_cast<double>(pos.x) >= static_cast<double>(ctx_world_x) - st_hitbox_r[s]) {
							dash_dir_x[s] = -dash_dir_x[s];
							dash_state[s] = 3;
							dash_left[s] = DASH_RECOVER_TIME;
						} else if (static_cast<double>(pos.y) <= st_hitbox_r[s]
								|| static_cast<double>(pos.y) >= static_cast<double>(ctx_world_y) - st_hitbox_r[s]) {
							dash_dir_y[s] = -dash_dir_y[s];
							dash_state[s] = 3;
							dash_left[s] = DASH_RECOVER_TIME;
						} else if (static_cast<double>(pos.distance_to(p_player_pos)) <= st_hitbox_r[s] + 20.0) {
							dash_state[s] = 3;
							dash_left[s] = DASH_RECOVER_TIME;
						}
						break;
					}
					default: {
						const Vector2 away = (pos - p_player_pos).normalized();
						pos += away * static_cast<real_t>(st_speed[s]) * static_cast<real_t>(0.5) * static_cast<real_t>(sf) * static_cast<real_t>(p_delta);
						break;
					}
				}
			} else {
				// 巡航追击（:917-921）：spd 标量链 double（enrage/stagger 恒 1.0/0 档——
				// 全量槽排除 Boss，形保持 x*sf*1.0*1.0）
				double spd = st_speed[s] * sf * 1.0 * 1.0;
				if (fuse_armed[s] != 0) {
					spd = VOLATILE_CHARGE_SPEED;
				}
				Vector2 dir;
				if (!ctx_boost_geom) {
					dir = (p_player_pos - pos).normalized();
				} else {
					// boost 臂 _get_dir_to_player 缓存式（:335-340）——_to_player/d, d>0.0001
					const Vector2 to = p_player_pos - pos;
					const real_t d = Math::sqrt(to.length_squared());
					dir = static_cast<double>(d) > 0.0001 ? to / d : Vector2(0, 0);
				}
				pos += dir * static_cast<real_t>(spd) * static_cast<real_t>(p_delta);
				// ── E4 自爆引导（_tick_volatile_fuse :1138-1154）──
				if (is_volatile[s] != 0) {
					if (fuse_armed[s] == 0) {
						const double reach = st_hitbox_r[s] + p_player_r + VOLATILE_TRIGGER_SLACK;
						if (static_cast<double>(pos.distance_to(p_player_pos)) <= reach) {
							fuse_armed[s] = 1;
							t_fuse_left[s] = VOLATILE_FUSE_TIME;
							event_types.emplace_back("volatile_armed");
							event_slots.push_back(s);
						}
					} else {
						t_fuse_left[s] -= p_delta;
						if (t_fuse_left[s] <= 0.0) {
							// 引爆：死亡入队+事件（GDScript 门面按事件重放 _explode——
							// 表现/掉落/玩家判定全留 GDScript 真链）
							fuse_armed[s] = 0;
							t_fuse_left[s] = 0.0;
							st_hp[s] = 0.0;
							is_dead[s] = 1;
							if (std::find(death_fifo.begin(), death_fifo.end(), s) == death_fifo.end()) {
								death_fifo.push_back(s);
							}
							event_types.emplace_back("volatile_explode");
							event_slots.push_back(s);
						}
					}
				}
			}
		}
		// ── 接触伤害 + sanctuary（:976-999——径向臂；信号臂留 GDScript 门面）──
		if (pv && ctx_contact_radial) {
			bool sanctuary = false;
			const double sanct_r = ctx_sanctuary_r * 0.6;
			if (sanct_r > 0.0) {
				sanctuary = static_cast<double>(pos.distance_squared_to(p_player_pos)) <= sanct_r * sanct_r;
			}
			const double reach = st_hitbox_r[s] + p_player_r;
			const double dsq = static_cast<double>(pos.distance_squared_to(p_player_pos));
			if (dsq <= reach * reach) {
				if (sanctuary) {
					++contact_suppressed;
				} else {
					contact_slots.push_back(s);
					contact_dmg.push_back(st_contact_dmg[s]);   // 全量槽 _affix_dmg_mult 恒 1.0
				}
			}
		}
		pos_x[s] = pos.x;
		pos_y[s] = pos.y;
		knock_x[s] = kv.x;
		knock_y[s] = kv.y;
		_render_advance(s, pos);                      // 帧末快照节奏（render_prev=curr;curr=步末位）
	}
}
