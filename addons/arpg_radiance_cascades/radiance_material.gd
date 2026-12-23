class_name RadianceMaterial
extends RefCounted
## Makes copies of Godot's built-in materials that also receive spell light.

const STANDARD := preload("radiance_standard.gdshader")
## Set on copies of materials with see-through parts, which must not block light.
const CUTOUT_META := &"radiance_cutout"

static var _variants: Dictionary[String, Shader] = {}


## Copies color, cut-out alpha, backlight, culling, UV1, specular, and the values and maps for
## normals, roughness, metal and ambient occlusion. Other features are left out.
static func from_standard(source: BaseMaterial3D) -> ShaderMaterial:
	var copy := ShaderMaterial.new()
	copy.shader = _variant(is_cutout(source), source.cull_mode == BaseMaterial3D.CULL_DISABLED)
	copy.set_shader_parameter(&"albedo", source.albedo_color)
	copy.set_shader_parameter(&"albedo_texture", source.albedo_texture)
	if source.normal_enabled:
		copy.set_shader_parameter(&"normal_texture", source.normal_texture)
		copy.set_shader_parameter(&"normal_scale", source.normal_scale)
	copy.set_shader_parameter(&"alpha_cut", source.alpha_scissor_threshold)
	copy.set_shader_parameter(&"roughness", source.roughness)
	copy.set_shader_parameter(&"metallic", source.metallic)
	_copy_map(copy, &"roughness", source.roughness_texture, source.roughness_texture_channel)
	_copy_map(copy, &"metallic", source.metallic_texture, source.metallic_texture_channel)
	if source.ao_enabled:
		_copy_map(copy, &"occlusion", source.ao_texture, source.ao_texture_channel)
	copy.set_shader_parameter(&"specular", source.metallic_specular)
	if source.backlight_enabled:
		copy.set_shader_parameter(&"backlight", source.backlight)
	copy.set_shader_parameter(&"uv_scale", source.uv1_scale)
	copy.set_shader_parameter(&"uv_offset", source.uv1_offset)
	copy.set_meta(CUTOUT_META, is_cutout(source))
	return copy


## Compiles every kind of copy, which can stall the first launch on a computer. Call it
## behind a loading screen if from_standard() is used later, for example on streamed ground.
## Drivers compile only what is in a world, so this leaves four specks far below `parent`.
static func prepare_all(parent: Node3D) -> void:
	var speck := QuadMesh.new()
	speck.size = Vector2.ONE * 0.001
	for cutout: bool in [false, true]:
		for two_sided: bool in [false, true]:
			var material := ShaderMaterial.new()
			material.shader = _variant(cutout, two_sided)
			var instance := MeshInstance3D.new()
			instance.mesh = speck
			instance.material_override = material
			instance.position.y = -1000.0
			parent.add_child(instance)


static func is_cutout(material: Material) -> bool:
	var base := material as BaseMaterial3D
	if base:
		return base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	return material != null and material.has_meta(CUTOUT_META) and material.get_meta(CUTOUT_META) == true


static func _copy_map(copy: ShaderMaterial, use: String, map: Texture2D, channel: BaseMaterial3D.TextureChannel) -> void:
	if not map:
		return
	var mask := Vector4.ONE / 3.0
	mask.w = 0.0
	if channel != BaseMaterial3D.TEXTURE_CHANNEL_GRAYSCALE:
		mask = Vector4.ZERO
		mask[channel] = 1.0
	copy.set_shader_parameter(use + "_texture", map)
	copy.set_shader_parameter(use + "_channel", mask)


static func _variant(cutout: bool, two_sided: bool) -> Shader:
	var defines := ("#define CUTOUT\n" if cutout else "") + ("#define TWO_SIDED\n" if two_sided else "")
	if not _variants.has(defines):
		var shader := Shader.new()
		shader.code = defines + STANDARD.code
		_variants[defines] = shader
	return _variants[defines]
