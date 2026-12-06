shader_type spatial;
render_mode cull_disabled, vertex_lighting, diffuse_lambert, specular_disabled;

#define PSX_OBJECT_ALPHA_SCISSOR
#define PSX_OBJECT_VEGETATION_RANGE
#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/props/vegetation_range.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"
#include "res://shaders/lib/retro/psx_quantize_uniforms.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"
#include "res://shaders/lib/props/psx_object_base.gdshaderinc"
