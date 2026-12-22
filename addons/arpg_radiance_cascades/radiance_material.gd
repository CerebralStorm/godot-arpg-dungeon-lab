class_name RadianceMaterial
extends RefCounted
## Makes copies of Godot's built-in materials that also receive spell light.

const STANDARD := preload("radiance_standard.gdshader")
## Set on copies of materials with see-through parts, which must not block light.
const CUTOUT_META := &"radiance_cutout"

static var _variants: Dictionary[String, Shader] = {}


## Copies color, cut-out alpha, normal map, backlight, culling, UV1, and the plain
## roughness, metallic and specular values. Other features are left out.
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
	copy.set_shader_parameter(&"specular", source.metallic_specular)
	if source.backlight_enabled:
		copy.set_shader_parameter(&"backlight", source.backlight)
	copy.set_shader_parameter(&"uv_scale", source.uv1_scale)
	copy.set_shader_parameter(&"uv_offset", source.uv1_offset)
	copy.set_meta(CUTOUT_META, is_cutout(source))
	return copy


static func is_cutout(material: Material) -> bool:
	var base := material as BaseMaterial3D
	if base:
		return base.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED
	return material != null and material.has_meta(CUTOUT_META) and material.get_meta(CUTOUT_META) == true


static func _variant(cutout: bool, two_sided: bool) -> Shader:
	var defines := ("#define CUTOUT\n" if cutout else "") + ("#define TWO_SIDED\n" if two_sided else "")
	if not _variants.has(defines):
		var shader := Shader.new()
		shader.code = defines + STANDARD.code
		_variants[defines] = shader
	return _variants[defines]
