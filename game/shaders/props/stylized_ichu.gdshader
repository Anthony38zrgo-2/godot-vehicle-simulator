// Adapted from grass.gdshader by StayAtHomeDev (MIT).
// License: res://assets/rally/cdi_stage1/vegetacion/stylized_grass/license.txt
shader_type spatial;
render_mode cull_disabled, diffuse_lambert, specular_disabled, fog_disabled;

// Each row stores 64 luminance quantiles from the visible texels of pasto_01–04.
uniform sampler2D ichu_palette : source_color, filter_nearest, repeat_disable;
uniform float palette_row;
uniform float mesh_base_y;
uniform bool use_instance_palette_row = false;

#define PSX_OBJECT_STYLIZED_ICHU
#define PSX_OBJECT_VEGETATION_RANGE
#include "res://shaders/lib/math/hash_noise.gdshaderinc"
#include "res://shaders/lib/props/vegetation_range.gdshaderinc"
#include "res://shaders/lib/math/coordinates.gdshaderinc"
#include "res://shaders/lib/atmosphere/global_env_uniforms.gdshaderinc"
#include "res://shaders/lib/retro/dither_quantize_fn.gdshaderinc"
#include "res://shaders/lib/retro/psx_quantize_uniforms.gdshaderinc"
#include "res://shaders/lib/retro/psx_projection.gdshaderinc"
#include "res://shaders/lib/props/psx_object_base.gdshaderinc"
