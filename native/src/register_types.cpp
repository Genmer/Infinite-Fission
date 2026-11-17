#include "register_types.h"
#include "sim_core.h"
#include "sim_projectile.h"
#include "space_grid_native.h"

#include <gdextension_interface.h>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

using namespace godot;

void initialize_fission_space_grid_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	ClassDB::register_class<FissionSpaceGrid>();
	ClassDB::register_class<FissionSimCore>();   // R299 模拟核（wave2 冻结注册面）
	ClassDB::register_class<FissionProjCore>();  // R299 弹核（wave2 T2 自包含类——主控授权
	                                             // dwfq-cfb3b1cf-3 加法式注册，纯增量）
}

void uninitialize_fission_space_grid_module(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
}

extern "C" {
GDExtensionBool GDE_EXPORT fission_space_grid_library_init(GDExtensionInterfaceGetProcAddress p_get_proc_address, GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	godot::GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_fission_space_grid_module);
	init_obj.register_terminator(uninitialize_fission_space_grid_module);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
