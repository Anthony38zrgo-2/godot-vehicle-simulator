@tool
class_name RallyPsxCompositorEffect
extends CompositorEffect
## Single POST_TRANSPARENT pass compatible with Godot 4.7 Mobile & Forward+:
## 1) Compute shader: Unified Depth Fog + PS1 4x4 ordered dithering + RGB444 by default into cached storage texture.
## 2) Fullscreen triangle blit into the resolved Mobile color attachment (no STORAGE_BIT / CAN_COPY_TO_BIT required).

const SHADER_PATH := "res://shaders/post/psx_compositor.glsl"
const CONTEXT_NAME := &"psx_compositor"
const OUT_TEX_NAME := &"out_color"

const BLIT_VERT_GLSL := """#version 450
void main() {
	vec2 pos = vec2((gl_VertexIndex << 1) & 2, gl_VertexIndex & 2);
	gl_Position = vec4(pos * 2.0 - 1.0, 0.0, 1.0);
}
"""

const BLIT_FRAG_GLSL := """#version 450
layout(set = 0, binding = 0) uniform sampler2D src_tex;
layout(location = 0) out vec4 frag_color;
void main() {
	frag_color = texelFetch(src_tex, ivec2(gl_FragCoord.xy), 0);
}
"""

@export var fog_color: Color = Color(0.68, 0.76, 0.86)
@export var fog_begin: float = 25.0
@export var fog_end: float = 260.0
@export_range(0.0, 1.0) var fog_max: float = 0.85
@export_range(0.0, 1.0) var fog_sky_affect: float = 0.08
@export_range(0.0, 64.0) var fog_bands: float = 64.0
@export_range(0.0, 1.5) var dither_strength: float = 0.85
@export_range(2, 8) var color_bits: int = 4

var _rd: RenderingDevice
var _compute_shader: RID
var _compute_pipeline: RID
var _blit_shader: RID
var _blit_pipelines: Dictionary = {} # framebuffer_format -> RID
var _nearest_sampler: RID


func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	needs_normal_roughness = false
	access_resolved_color = true
	access_resolved_depth = true
	_rd = RenderingServer.get_rendering_device()
	if _rd != null:
		RenderingServer.call_on_render_thread(_initialize_shaders)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		if _rd != null:
			for pipe_rid in _blit_pipelines.values():
				if pipe_rid is RID and (pipe_rid as RID).is_valid():
					_rd.free_rid(pipe_rid)
			_blit_pipelines.clear()
			if _blit_shader.is_valid():
				_rd.free_rid(_blit_shader)
			if _compute_pipeline.is_valid():
				_rd.free_rid(_compute_pipeline)
			if _compute_shader.is_valid():
				_rd.free_rid(_compute_shader)
			if _nearest_sampler.is_valid():
				_rd.free_rid(_nearest_sampler)


func _initialize_shaders() -> void:
	if _rd == null:
		return
	if not FileAccess.file_exists(SHADER_PATH):
		push_error("RallyPsxCompositorEffect: missing shader at %s" % SHADER_PATH)
		return

	var compute_src := RDShaderSource.new()
	compute_src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	compute_src.source_compute = FileAccess.get_file_as_string(SHADER_PATH)
	var compute_spirv: RDShaderSPIRV = _rd.shader_compile_spirv_from_source(compute_src)
	if not compute_spirv.compile_error_compute.is_empty():
		push_error("RallyPsxCompositorEffect compute compile error: %s" % compute_spirv.compile_error_compute)
		return
	_compute_shader = _rd.shader_create_from_spirv(compute_spirv)
	if not _compute_shader.is_valid():
		return
	_compute_pipeline = _rd.compute_pipeline_create(_compute_shader)

	var blit_src := RDShaderSource.new()
	blit_src.language = RenderingDevice.SHADER_LANGUAGE_GLSL
	blit_src.source_vertex = BLIT_VERT_GLSL
	blit_src.source_fragment = BLIT_FRAG_GLSL
	var blit_spirv: RDShaderSPIRV = _rd.shader_compile_spirv_from_source(blit_src)
	if not blit_spirv.compile_error_vertex.is_empty() or not blit_spirv.compile_error_fragment.is_empty():
		push_error("RallyPsxCompositorEffect blit compile error: %s %s" % [blit_spirv.compile_error_vertex, blit_spirv.compile_error_fragment])
		return
	_blit_shader = _rd.shader_create_from_spirv(blit_spirv)

	var sampler_state := RDSamplerState.new()
	sampler_state.min_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler_state.mag_filter = RenderingDevice.SAMPLER_FILTER_NEAREST
	sampler_state.repeat_u = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	sampler_state.repeat_v = RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE
	_nearest_sampler = _rd.sampler_create(sampler_state)


func _get_blit_pipeline(fb_format: int) -> RID:
	if _blit_pipelines.has(fb_format):
		return _blit_pipelines[fb_format] as RID
	var raster_state := RDPipelineRasterizationState.new()
	raster_state.cull_mode = RenderingDevice.POLYGON_CULL_DISABLED
	var multisample_state := RDPipelineMultisampleState.new()
	var depth_stencil_state := RDPipelineDepthStencilState.new()
	var blend_state := RDPipelineColorBlendState.new()
	var blend_att := RDPipelineColorBlendStateAttachment.new()
	blend_att.enable_blend = false
	blend_state.attachments = [blend_att]
	var pipe := _rd.render_pipeline_create(
		_blit_shader,
		fb_format,
		RenderingDevice.INVALID_FORMAT_ID,
		RenderingDevice.RENDER_PRIMITIVE_TRIANGLES,
		raster_state,
		multisample_state,
		depth_stencil_state,
		blend_state
	)
	_blit_pipelines[fb_format] = pipe
	return pipe


func _ensure_output_texture(buffers: RenderSceneBuffersRD, size: Vector2i) -> void:
	if buffers.has_texture(CONTEXT_NAME, OUT_TEX_NAME):
		var tf: RDTextureFormat = buffers.get_texture_format(CONTEXT_NAME, OUT_TEX_NAME)
		if tf.width != size.x or tf.height != size.y:
			buffers.clear_context(CONTEXT_NAME)
	if not buffers.has_texture(CONTEXT_NAME, OUT_TEX_NAME):
		var usage := RenderingDevice.TEXTURE_USAGE_STORAGE_BIT | RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT
		buffers.create_texture(
			CONTEXT_NAME,
			OUT_TEX_NAME,
			RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT,
			usage,
			RenderingDevice.TEXTURE_SAMPLES_1,
			size,
			buffers.get_view_count(),
			1,
			true,
			false
		)


func _render_callback(p_effect_callback_type: int, p_render_data: RenderData) -> void:
	if _rd == null or not _compute_pipeline.is_valid() or not _blit_shader.is_valid() or not _nearest_sampler.is_valid():
		return
	if p_effect_callback_type != EFFECT_CALLBACK_TYPE_POST_TRANSPARENT:
		return
	var render_scene_buffers := p_render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var render_scene_data := p_render_data.get_render_scene_data()
	if render_scene_buffers == null or render_scene_data == null:
		return

	var size: Vector2i = render_scene_buffers.get_internal_size()
	if size.x <= 0 or size.y <= 0:
		return

	_ensure_output_texture(render_scene_buffers, size)

	var x_groups := int((size.x - 1) / 8) + 1
	var y_groups := int((size.y - 1) / 8) + 1

	var cam_proj: Projection = render_scene_data.get_cam_projection()
	var z_near := maxf(cam_proj.get_z_near(), 0.001)
	var z_far := maxf(cam_proj.get_z_far(), z_near + 1.0)
	var inv_proj_x := 1.0 / maxf(absf(cam_proj.x.x), 0.0001)
	var inv_proj_y := 1.0 / maxf(absf(cam_proj.y.y), 0.0001)
	var up_view: Vector3 = render_scene_data.get_cam_transform().basis.inverse() * Vector3.UP
	var fog_lin := fog_color.srgb_to_linear()

	var push_constant := PackedFloat32Array([
		float(size.x), float(size.y), fog_begin, fog_end,
		fog_lin.r, fog_lin.g, fog_lin.b, fog_max,
		z_near, z_far, inv_proj_x, inv_proj_y,
		fog_sky_affect, fog_bands, dither_strength, float(color_bits),
		up_view.x, up_view.y, up_view.z, 0.0,
	])
	var push_bytes := push_constant.to_byte_array()

	var view_count := render_scene_buffers.get_view_count()
	for view in view_count:
		var color_image: RID = render_scene_buffers.get_color_layer(view)
		var depth_image: RID = render_scene_buffers.get_depth_layer(view)
		var out_image: RID = render_scene_buffers.get_texture_slice(CONTEXT_NAME, OUT_TEX_NAME, view, 0, 1, 1)
		if not color_image.is_valid() or not depth_image.is_valid() or not out_image.is_valid():
			continue

		# 1) Compute pass: Depth Fog + Bayer 4x4 + RGB555 -> out_image
		var u_color := RDUniform.new()
		u_color.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u_color.binding = 0
		u_color.add_id(_nearest_sampler)
		u_color.add_id(color_image)

		var u_depth := RDUniform.new()
		u_depth.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u_depth.binding = 1
		u_depth.add_id(_nearest_sampler)
		u_depth.add_id(depth_image)

		var u_out := RDUniform.new()
		u_out.uniform_type = RenderingDevice.UNIFORM_TYPE_IMAGE
		u_out.binding = 2
		u_out.add_id(out_image)

		var compute_set: RID = UniformSetCacheRD.get_cache(_compute_shader, 0, [u_color, u_depth, u_out])
		if not compute_set.is_valid():
			continue

		var compute_list := _rd.compute_list_begin()
		_rd.compute_list_bind_compute_pipeline(compute_list, _compute_pipeline)
		_rd.compute_list_bind_uniform_set(compute_list, compute_set, 0)
		_rd.compute_list_set_push_constant(compute_list, push_bytes, push_bytes.size())
		_rd.compute_list_dispatch(compute_list, x_groups, y_groups, 1)
		_rd.compute_list_end()

		# 2) Fullscreen triangle blit: out_image -> color_image attachment
		var fb: RID = FramebufferCacheRD.get_cache_multipass([color_image], [], 1)
		if not fb.is_valid():
			continue
		var fb_format := _rd.framebuffer_get_format(fb)
		var blit_pipe := _get_blit_pipeline(fb_format)
		if not blit_pipe.is_valid():
			continue

		var u_src := RDUniform.new()
		u_src.uniform_type = RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE
		u_src.binding = 0
		u_src.add_id(_nearest_sampler)
		u_src.add_id(out_image)

		var blit_set: RID = UniformSetCacheRD.get_cache(_blit_shader, 0, [u_src])
		if not blit_set.is_valid():
			continue

		var draw_list := _rd.draw_list_begin(
			fb,
			RenderingDevice.DRAW_IGNORE_ALL,
			PackedColorArray(),
			1.0,
			0,
			Rect2(),
			0
		)
		_rd.draw_list_bind_render_pipeline(draw_list, blit_pipe)
		_rd.draw_list_bind_uniform_set(draw_list, blit_set, 0)
		_rd.draw_list_draw(draw_list, false, 1, 3)
		_rd.draw_list_end()
