extends GpuTest
## Copies of built-in materials must keep the maps that make a surface glint unevenly.


func _run() -> void:
	var map := GradientTexture2D.new()
	var source := StandardMaterial3D.new()
	source.roughness_texture = map
	source.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	source.metallic_texture = map
	source.metallic_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_BLUE
	source.ao_texture = map
	var copy := RadianceMaterial.from_standard(source)
	check(is_same(copy.get_shader_parameter(&"roughness_texture"), map), "the roughness map is copied")
	check(is_same(copy.get_shader_parameter(&"roughness_channel"), Vector4(0, 1, 0, 0)), "it is read from green")
	check(is_same(copy.get_shader_parameter(&"metallic_channel"), Vector4(0, 0, 1, 0)), "metal is read from blue")
	check(is_same(copy.get_shader_parameter(&"occlusion_texture"), null), "a map that is switched off is left out")
	finish()
