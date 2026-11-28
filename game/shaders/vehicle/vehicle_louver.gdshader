shader_type spatial;
render_mode specular_disabled, cull_back;

#define VEHICLE_LOUVER_SLATS
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"
#include "res://shaders/lib/surface/base_albedo_contract.gdshaderinc"
#include "res://shaders/lib/vehicle/dirt_overlay.gdshaderinc"
#include "res://shaders/lib/vehicle/paint_bands.gdshaderinc"
#include "res://shaders/lib/vehicle/psx_glass_stylized.gdshaderinc"
#include "res://shaders/lib/vehicle/louver_slats.gdshaderinc"
#include "res://shaders/lib/vehicle/toon_core.gdshaderinc"
