// Registers the extension's classes with Godot: the native scatter generator (TTScatterNative),
// the terraforming derive (TerraDerive), the manner frame fitter (TTMannerNative), and the
// 2D/3D visibility & light-pool engine (TTVisibilityNative). GDScript never names these classes
// as identifiers: callers find them through ClassDB, so every script still parses where this
// library is absent.
#include <gdextension_interface.h>

#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/core/defs.hpp>
#include <godot_cpp/godot.hpp>

#include "fire_native.h"
#include "manner_native.h"
#include "map_codec_native.h"
#include "scatter_native.h"
#include "terra_derive.h"
#include "tree_tables_native.h"
#include "visibility_native.h"
#include "water_bodies_native.h"

using namespace godot;

static void initialize_ttscatter(ModuleInitializationLevel p_level) {
	if (p_level != MODULE_INITIALIZATION_LEVEL_SCENE) {
		return;
	}
	GDREGISTER_CLASS(TTScatterNative);
	GDREGISTER_CLASS(TerraDerive); // docs/systems/terraform.md
	GDREGISTER_CLASS(TTMannerNative);
	GDREGISTER_CLASS(TTMapCodecNative);
	GDREGISTER_CLASS(TTVisibilityNative);
	GDREGISTER_CLASS(TTWaterBodiesNative);
	GDREGISTER_CLASS(TTTreeTablesNative);
	GDREGISTER_CLASS(TTFireNative);
}

static void uninitialize_ttscatter(ModuleInitializationLevel p_level) {
}

extern "C" {
GDExtensionBool GDE_EXPORT ttscatter_library_init(GDExtensionInterfaceGetProcAddress p_get_proc_address,
		GDExtensionClassLibraryPtr p_library, GDExtensionInitialization *r_initialization) {
	GDExtensionBinding::InitObject init_obj(p_get_proc_address, p_library, r_initialization);
	init_obj.register_initializer(initialize_ttscatter);
	init_obj.register_terminator(uninitialize_ttscatter);
	init_obj.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
	return init_obj.init();
}
}
