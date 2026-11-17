# scripts/core/fission_sim.gd
# R299 全量模拟核开关门（space_grid.gd R239 原生第一刀同款纪律）：
# NATIVE_SIM 默认 false=纯 GDScript 原路径零扰动（关侧逐位不变承重墙——桌面/headless/
# 测试默认态零原生调用）；开且 ClassDB 注册 FissionSimCore 时门面实例走原生，扩展缺失
# 自动回退（native_available 判定，.gdextension 加载坑见 space_grid.gd :24-25 注）。
# 判定缓存 static（扩展加载态进程内不变——与 SpaceGrid._native_state 同口径）。
class_name FissionSim
extends RefCounted

static var NATIVE_SIM: bool = true             # 模拟核总门（R298 交付默认开——对拍双臂等价全绿；单点翻回 false 即回退）
static var _native_state: int = -1             # -1 未判定 / 0 扩展不可用 / 1 可用


static func native_available() -> bool:
	if _native_state == -1:
		_native_state = 1 if (ClassDB.class_exists("FissionSimCore") and ClassDB.can_instantiate("FissionSimCore")) else 0
	return _native_state == 1
