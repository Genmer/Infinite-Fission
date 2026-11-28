# scripts/core/damage/damage_queue_entry.gd
# M1 统一结算队列条目（三形态）。不写 class_name——消费方 preload 后作类型标注
# （headless -s 不重扫类缓存，weapon_base.gd:31-33 先例）。
extends RefCounted

const KIND_CTX := 0     # 持有完整结算上下文（拷入或所有权转移）
const KIND_BURST := 1   # 票据：落地时按标量建最小 ctx
const KIND_RXN := 2     # 反应：持有 ctx 拷贝 + snapshot_atk + coefficient

var kind: int = 0
var idem_key: int = -1                 # 入队帧幂等键
var enq_frame: int = -1                # 入队步序号（取 ctx.frame_stamp）
var crit: int = 0                      # 入队时预掷的暴击标记；票据与反应恒 0
var source: int = 0                    # SOURCE_*
var counted: bool = false              # 已计入「顺」
var ctx: DamageContext = null          # KIND_CTX / KIND_RXN
var ctx_from_pool: bool = false        # 为真则落地后还回 _ctx_pool
var ph: DamageResult = null            # 占位结果；落地完成从 ph.landings 取
var b_source_uid: int = 0
var b_target: Enemy = null
var b_target_uid: int = 0
var b_frame: int = 0
var b_base_atk: float = 0.0
var b_hit_flags: int = 0
var b_pos: Vector2 = Vector2.ZERO
var r_snapshot_atk: float = 0.0
var r_coefficient: float = 0.0


func clear() -> void:
	# 取槽位复用前调用；引用型字段全部置空，防旧条目的 ctx/ph 泄漏进新条目
	ctx = null
	ph = null
	b_target = null
	counted = false
	ctx_from_pool = false
