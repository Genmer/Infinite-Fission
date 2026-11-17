// native/src/sim_damage.cpp
// R299 wave2 T3：伤害结算批核（damage_pipeline._resolve_core ③-⑨ 的原生批化）。
// T1 冻结面加法式扩展（主控授权 dwfq-cfb3b1cf-4）——纯函数：零 RNG（暴击掷骰由
// GDScript 预掷按命中序喂入）、零槽位状态、零持久引用，批内逐命中保序循环。
//
// 批 schema（Dictionary SoA；n=命中数，u=唯一目标数）：
//   入参：n / flat_ratio_cap / cap_mul_count / cap_prod / r_alarm_ratio（帧级标量）；
//   base_atk[] f64 / flat_bonus[] / crit_chance[] / crit_mult[] / crit_rand[]（仅
//   0<chance<1 命中持有当帧掷值，其余槽 0.0）/ shield_mult[]（正面盾折算因子，缺省
//   1.0）/ target_resist[] / target_vuln[] / add_total[]（③ 预聚合跨池和——GDScript
//   侧 ModifierStack.fold 同序折算，核内直通）；
//   hit_flags[] i32 / target_idx[] i32（→hp0 下标）；immune[] u8；
//   hp0[] f64（唯一目标血初值）/ target_dead0[] u8；
//   mp_off[] i32(n+1) + mp_pool[] i32 / mp_uid[] i32 / mp_prio[] i32 / mp_contrib[]
//   f64 / mp_cap[] f64（乘区条目 SoA）；lp_off[] i32(n+1) + lp_pool[] i32 /
//   lp_contrib[] f64 / lp_cap[] f64（Local 条目 SoA）；
//   pool_key_rank[] i32（interned 池键的字典序名次——⑤d 决胜破序键，核内不比字符串）。
//   出参：panel[] / mult_product[] / local_product[] / target_factor[] / final_value[]
//   / ratio[] f64；crit_flag[] / killed[] / immune[] / clamped_flat[] / compressed[]
//   / alarm[] u8；pool_count[] i32；outcome[] u8（0=结算 / 1=亡目标防御丢弃）；
//   hp_after[] f64（唯一目标批后血）/ dead_after[] u8；
//   bd_off[] i32(n+1) + bd_pool[] i32 / bd_agg[] f64（pool_breakdown 保序明细）；
//   trunc_off[] i32(n+1) + trunc_pool[] i32；dd_off[] i32(n+1) + dd_pool[] i32 /
//   dd_uid[] i32（dedup_defense 审计序）；fallback=true=⑤d 近似并列（is_equal_approx
//   容差带内不等值）→ 调用方整批回退逐命中 GDScript 路径（位级保真）。
// 浮点纪律：f64 全程、-ffp-contract=off、运算式与 GDScript 逐项同序（对拍容差 0）。
#include "sim_core.h"

#include <godot_cpp/core/math.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>

#include <algorithm>
#include <cmath>
#include <vector>

using namespace godot;

namespace {

// ⑤ 批内单池聚合（pool_id 键已 intern 成 int；uid 插入序/取优语义同 by_source 字典）
struct DamagePoolAgg {
	int32_t key = 0;
	double cap = 0.0;
	int32_t prio = 0;
	std::vector<int32_t> uids;
	std::vector<double> vals;
};

} // namespace

Dictionary FissionSimCore::resolve_damage_batch(const Dictionary &p_batch) {
	Dictionary out;
	const int32_t n = int32_t(p_batch.get("n", 0));
	out["n"] = n;
	if (n <= 0) {
		return out;
	}
	const double flat_ratio_cap = double(p_batch.get("flat_ratio_cap", 0.5));
	const int32_t cap_mul_count = int32_t(p_batch.get("cap_mul_count", 10));
	const double cap_prod = double(p_batch.get("cap_prod", 12.0));
	const double r_alarm_ratio = double(p_batch.get("r_alarm_ratio", 500.0));

	const PackedFloat64Array base_atk = p_batch.get("base_atk", PackedFloat64Array());
	const PackedFloat64Array flat_bonus = p_batch.get("flat_bonus", PackedFloat64Array());
	const PackedFloat64Array crit_chance = p_batch.get("crit_chance", PackedFloat64Array());
	const PackedFloat64Array crit_mult = p_batch.get("crit_mult", PackedFloat64Array());
	const PackedFloat64Array crit_rand = p_batch.get("crit_rand", PackedFloat64Array());
	const PackedFloat64Array shield_mult = p_batch.get("shield_mult", PackedFloat64Array());
	const PackedFloat64Array target_resist = p_batch.get("target_resist", PackedFloat64Array());
	const PackedFloat64Array target_vuln = p_batch.get("target_vuln", PackedFloat64Array());
	const PackedFloat64Array add_total = p_batch.get("add_total", PackedFloat64Array());
	const PackedInt32Array hit_flags = p_batch.get("hit_flags", PackedInt32Array());
	const PackedInt32Array target_idx = p_batch.get("target_idx", PackedInt32Array());
	const PackedByteArray immune = p_batch.get("immune", PackedByteArray());
	const PackedFloat64Array hp0 = p_batch.get("hp0", PackedFloat64Array());
	const PackedByteArray target_dead0 = p_batch.get("target_dead0", PackedByteArray());
	const PackedInt32Array mp_off = p_batch.get("mp_off", PackedInt32Array());
	const PackedInt32Array mp_pool = p_batch.get("mp_pool", PackedInt32Array());
	const PackedInt32Array mp_uid = p_batch.get("mp_uid", PackedInt32Array());
	const PackedInt32Array mp_prio = p_batch.get("mp_prio", PackedInt32Array());
	const PackedFloat64Array mp_contrib = p_batch.get("mp_contrib", PackedFloat64Array());
	const PackedFloat64Array mp_cap = p_batch.get("mp_cap", PackedFloat64Array());
	const PackedInt32Array lp_off = p_batch.get("lp_off", PackedInt32Array());
	const PackedInt32Array lp_pool = p_batch.get("lp_pool", PackedInt32Array());
	const PackedFloat64Array lp_contrib = p_batch.get("lp_contrib", PackedFloat64Array());
	const PackedFloat64Array lp_cap = p_batch.get("lp_cap", PackedFloat64Array());
	const PackedInt32Array pool_key_rank = p_batch.get("pool_key_rank", PackedInt32Array());

	const int32_t n_targets = int32_t(hp0.size());
	std::vector<double> hp(hp0.ptr(), hp0.ptr() + n_targets);
	std::vector<uint8_t> tdead(n_targets, 0);
	for (int32_t i = 0; i < n_targets && i < target_dead0.size(); i++) {
		tdead[i] = target_dead0[i] != 0 ? 1 : 0;
	}

	// 出参 SoA（resize 预铺——批内按下标写；明细族 append + 跨命中偏移计数）
	PackedFloat64Array o_panel, o_mprod, o_lprod, o_factor, o_final, o_ratio;
	PackedByteArray o_crit, o_killed, o_immune, o_cflat, o_compressed, o_alarm;
	PackedInt32Array o_pool_count, o_bd_off, o_bd_pool, o_trunc_off, o_trunc_pool,
			o_dd_off, o_dd_pool, o_dd_uid;
	PackedFloat64Array o_bd_agg;
	PackedByteArray o_outcome;
	PackedFloat64Array o_hp_after;
	PackedByteArray o_dead_after;
	o_panel.resize(n); o_mprod.resize(n); o_lprod.resize(n); o_factor.resize(n);
	o_final.resize(n); o_ratio.resize(n);
	o_crit.resize(n); o_killed.resize(n); o_immune.resize(n); o_cflat.resize(n);
	o_compressed.resize(n); o_alarm.resize(n);
	o_pool_count.resize(n); o_outcome.resize(n);
	o_bd_off.resize(n + 1); o_trunc_off.resize(n + 1); o_dd_off.resize(n + 1);
	o_hp_after.resize(n_targets); o_dead_after.resize(n_targets);
	int32_t bd_n = 0, trunc_n = 0, dd_n = 0;

	// ⑤/⑥ 批内工作缓冲（逐命中复用——核零跨命中状态）
	std::vector<DamagePoolAgg> pools;
	std::vector<int32_t> lids;
	std::vector<double> lsums, lcaps;
	std::vector<int32_t> order;
	std::vector<double> agg, merged_m;
	std::vector<int32_t> dd_pool_tmp, dd_uid_tmp;

	for (int32_t i = 0; i < n; i++) {
		const int32_t t = target_idx[i];
		if (t < 0 || t >= n_targets || tdead[t]) {
			// 防御丢弃（亡目标）——批分块边界保证常态不可达；对齐 resolve ② 短路语义
			o_outcome[i] = 1;
			o_panel[i] = 0.0; o_mprod[i] = 1.0; o_lprod[i] = 1.0;
			o_factor[i] = 1.0; o_final[i] = 0.0; o_ratio[i] = 0.0;
			o_crit[i] = 0; o_killed[i] = 0; o_immune[i] = 0; o_cflat[i] = 0;
			o_compressed[i] = 0; o_alarm[i] = 0; o_pool_count[i] = 0;
			o_bd_off[i] = bd_n; o_trunc_off[i] = trunc_n; o_dd_off[i] = dd_n;
			continue;
		}
		o_outcome[i] = 0;
		const double base = base_atk[i];
		// ④ Flat 比例钳制（cap 乘序同 GDScript：ratio_cap × base）
		const double flat_cap = flat_ratio_cap * base;
		const double flat_sum = flat_bonus[i];
		double flat_clamped = flat_sum;
		uint8_t clamped_flat = 0;
		if (flat_sum > flat_cap) {
			flat_clamped = flat_cap;
			clamped_flat = 1;
		}
		// ⑤ 乘区聚合（首现分组 → uid0 线性合并/同实例取优 → 单区钳 → top-N → 整体钳）
		pools.clear();
		dd_pool_tmp.clear();
		dd_uid_tmp.clear();
		const int32_t mp_begin = mp_off[i];
		const int32_t mp_end = (i + 1 < mp_off.size()) ? mp_off[i + 1] : mp_begin;
		for (int32_t j = mp_begin; j < mp_end; j++) {
			const int32_t key = mp_pool[j];
			DamagePoolAgg *pg = nullptr;
			for (auto &p : pools) {
				if (p.key == key) { pg = &p; break; }
			}
			if (pg == nullptr) {
				pools.emplace_back();
				pg = &pools.back();
				pg->key = key;
			}
			const int32_t uid = mp_uid[j];
			const double contrib = mp_contrib[j];
			int32_t uidx = -1;
			for (size_t k = 0; k < pg->uids.size(); k++) {
				if (pg->uids[k] == uid) { uidx = int32_t(k); break; }
			}
			if (uid == 0) {
				if (uidx < 0) { pg->uids.push_back(0); pg->vals.push_back(contrib); }
				else { pg->vals[uidx] = pg->vals[uidx] + contrib; }
			} else if (uidx >= 0) {
				if (contrib > pg->vals[uidx]) { pg->vals[uidx] = contrib; }
				dd_pool_tmp.push_back(key);
				dd_uid_tmp.push_back(uid);
			} else {
				pg->uids.push_back(uid);
				pg->vals.push_back(contrib);
			}
			const double capf = mp_cap[j];
			if (capf > pg->cap) { pg->cap = capf; }
			const int32_t prio = mp_prio[j];
			if (prio > pg->prio) { pg->prio = prio; }
		}
		// ⑤a 求和 + ⑤c 单区钳 → M_p = 1 + min(Σ, cap)（池序=首现序）
		const size_t np = pools.size();
		agg.assign(np, 0.0);
		merged_m.assign(np, 1.0);
		for (size_t p = 0; p < np; p++) {
			double a = 0.0;
			for (double v : pools[p].vals) { a += v; }
			if (pools[p].cap > 0.0 && a > pools[p].cap) { a = pools[p].cap; }
			agg[p] = a;
			merged_m[p] = 1.0 + a;
		}
		// ⑤d 近似并列护栏：容差带内不等值 → 排序全序破坏（is_equal_approx 非传递），
		// 整批复回 GDScript 逐命中路径（位级保真优先；常态构造不可达）
		bool approx_tie = false;
		for (size_t a = 0; a < np && !approx_tie; a++) {
			for (size_t b = a + 1; b < np; b++) {
				if (merged_m[a] != merged_m[b] && Math::is_equal_approx(merged_m[a], merged_m[b])) {
					approx_tie = true;
					break;
				}
			}
		}
		if (approx_tie) {
			out["fallback"] = true;
			return out;
		}
		// ⑤d 名额截断：M 降序 → priority 降序 → 池键字典序（rank 升序代理）——rank 唯一
		// ⇒ 全序确定（任意排序算法同结果）
		order.resize(np);
		for (size_t p = 0; p < np; p++) { order[p] = int32_t(p); }
		const int32_t *rank_ptr = pool_key_rank.ptr();
		std::sort(order.begin(), order.end(), [&](int32_t a, int32_t b) {
			if (!Math::is_equal_approx(merged_m[a], merged_m[b])) {
				return merged_m[a] > merged_m[b];
			}
			if (pools[a].prio != pools[b].prio) {
				return pools[a].prio > pools[b].prio;
			}
			const int32_t ra = (pools[a].key < pool_key_rank.size()) ? rank_ptr[pools[a].key] : pools[a].key;
			const int32_t rb = (pools[b].key < pool_key_rank.size()) ? rank_ptr[pools[b].key] : pools[b].key;
			return ra < rb;
		});
		const int32_t keep = std::max(cap_mul_count, 0);
		const int32_t kept = std::min(keep, int32_t(np));
		double raw_product = 1.0;
		for (int32_t k = 0; k < kept; k++) {
			raw_product *= merged_m[order[k]];
		}
		const double product_clamped = std::min(raw_product, cap_prod);
		const uint8_t compressed = raw_product > cap_prod ? 1 : 0;
		// ⑥ Local 池独立聚合（首现序求和/钳/积）
		lids.clear(); lsums.clear(); lcaps.clear();
		const int32_t lp_begin = lp_off[i];
		const int32_t lp_end = (i + 1 < lp_off.size()) ? lp_off[i + 1] : lp_begin;
		for (int32_t j = lp_begin; j < lp_end; j++) {
			const int32_t lid = lp_pool[j];
			int32_t li = -1;
			for (size_t k = 0; k < lids.size(); k++) {
				if (lids[k] == lid) { li = int32_t(k); break; }
			}
			if (li < 0) {
				lids.push_back(lid); lsums.push_back(lp_contrib[j]); lcaps.push_back(lp_cap[j]);
			} else {
				lsums[li] = lsums[li] + lp_contrib[j];
				if (lp_cap[j] > lcaps[li]) { lcaps[li] = lp_cap[j]; }
			}
		}
		double local_product = 1.0;
		for (size_t k = 0; k < lids.size(); k++) {
			double a = lsums[k];
			if (lcaps[k] > 0.0 && a > lcaps[k]) { a = lcaps[k]; }
			local_product *= 1.0 + a;
		}
		// ⑦ 暴击（预掷值消费——HIT_NO_CRIT/边界 0/1 短路不消费，同 _roll_crit 条件）
		const int32_t flags = hit_flags[i];
		uint8_t crit = 0;
		if ((flags & 24) == 0) {
			const double chance = Math::clamp(double(crit_chance[i]), 0.0, 1.0);
			if (chance >= 1.0) {
				crit = 1;
			} else if (chance > 0.0) {
				crit = (double(crit_rand[i]) < chance) ? 1 : 0;
			}
		}
		// ⑧ 目标侧：免疫 → V=0 且先清暴击（is_crit=false 时序在 ⑨a 前——ratio/final 口径）
		const uint8_t is_immune = immune[i] != 0 ? 1 : 0;
		if (is_immune != 0) {
			crit = 0;
		}
		const double v_val = is_immune != 0
				? 0.0
				: (1.0 - double(target_resist[i])) * (1.0 + double(target_vuln[i]));
		// ⑦b 四段中间量：S = base×(1+Σ_add) + flat_clamped（add_total=GDScript 侧同序折算）
		const double s_val = base * (1.0 + double(add_total[i])) + flat_clamped;
		// ⑨a 终值钳制 + R_alarm（抗性前口径）
		const double c_val = crit != 0 ? double(crit_mult[i]) : 1.0;
		const double raw = s_val * product_clamped * local_product * c_val * v_val;
		double final_val = Math::clamp(raw, 0.0, std::max(base * r_alarm_ratio, 0.0));
		if (std::isnan(final_val)) { final_val = 0.0; }
		double ratio_audit = 0.0;
		uint8_t alarm = 0;
		if (base > 0.0) {
			ratio_audit = s_val * product_clamped * local_product * c_val / base;
			if (ratio_audit > r_alarm_ratio) { alarm = 1; }
		}
		// ⑨b 写血/killed（同 take_result→apply_damage 算术：盾乘子折入 shield_mult；
		// hp -= max(dmg,0)；hp≤0 → 0 + dead——与节点侧回放逐位一致）
		const double hp_dmg = std::max(final_val * double(shield_mult[i]), 0.0);
		hp[t] -= hp_dmg;
		uint8_t killed = 0;
		if (hp[t] <= 0.0) {
			hp[t] = 0.0;
			tdead[t] = 1;
			killed = 1;
		}
		// 出参回填
		o_panel[i] = s_val;
		o_mprod[i] = product_clamped;
		o_lprod[i] = local_product;
		o_factor[i] = v_val;
		o_final[i] = final_val;
		o_ratio[i] = ratio_audit;
		o_crit[i] = crit;
		o_killed[i] = killed;
		o_immune[i] = is_immune;
		o_cflat[i] = clamped_flat;
		o_compressed[i] = compressed;
		o_alarm[i] = alarm;
		o_pool_count[i] = kept;
		o_bd_off[i] = bd_n;
		o_trunc_off[i] = trunc_n;
		o_dd_off[i] = dd_n;
		for (int32_t k = 0; k < kept; k++) {
			o_bd_pool.append(pools[order[k]].key);
			o_bd_agg.append(agg[order[k]]);
			bd_n++;
		}
		for (int32_t k = kept; k < int32_t(np); k++) {
			o_trunc_pool.append(pools[order[k]].key);
			trunc_n++;
		}
		for (size_t k = 0; k < dd_pool_tmp.size(); k++) {
			o_dd_pool.append(dd_pool_tmp[k]);
			o_dd_uid.append(dd_uid_tmp[k]);
			dd_n++;
		}
	}
	o_bd_off[n] = bd_n;
	o_trunc_off[n] = trunc_n;
	o_dd_off[n] = dd_n;
	for (int32_t t = 0; t < n_targets; t++) {
		o_hp_after[t] = hp[t];
		o_dead_after[t] = tdead[t];
	}

	out["panel"] = o_panel;
	out["mult_product"] = o_mprod;
	out["local_product"] = o_lprod;
	out["target_factor"] = o_factor;
	out["final_value"] = o_final;
	out["ratio"] = o_ratio;
	out["crit_flag"] = o_crit;
	out["killed"] = o_killed;
	out["immune"] = o_immune;
	out["clamped_flat"] = o_cflat;
	out["compressed"] = o_compressed;
	out["alarm"] = o_alarm;
	out["pool_count"] = o_pool_count;
	out["outcome"] = o_outcome;
	out["hp_after"] = o_hp_after;
	out["dead_after"] = o_dead_after;
	out["bd_pool"] = o_bd_pool;
	out["bd_agg"] = o_bd_agg;
	out["bd_off"] = o_bd_off;
	out["trunc_pool"] = o_trunc_pool;
	out["trunc_off"] = o_trunc_off;
	out["dd_pool"] = o_dd_pool;
	out["dd_uid"] = o_dd_uid;
	out["dd_off"] = o_dd_off;
	return out;
}
