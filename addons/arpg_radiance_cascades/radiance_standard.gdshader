// Stands in for a StandardMaterial3D that should receive spell light. RadianceMaterial
// fills it in, and defines CUTOUT and TWO_SIDED where the original needs them.
shader_type spatial;
#ifdef TWO_SIDED
render_mode cull_disabled;
#endif
#include "res://addons/arpg_radiance_cascades/radiance.gdshaderinc"

uniform vec4 albedo : source_color = vec4(1.0);
uniform sampler2D albedo_texture : source_color, filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D normal_texture : hint_normal, filter_linear_mipmap_anisotropic;
uniform float normal_scale = 0.0;
// Each of these is one channel of a texture, chosen by its mask.
uniform sampler2D roughness_texture : filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D metallic_texture : filter_linear_mipmap_anisotropic, hint_default_white;
uniform sampler2D occlusion_texture : filter_linear_mipmap_anisotropic, hint_default_white;
uniform vec4 roughness_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform vec4 metallic_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform vec4 occlusion_channel = vec4(1.0, 0.0, 0.0, 0.0);
uniform float alpha_cut = 0.5;
uniform float roughness = 1.0;
uniform float metallic = 0.0;
uniform float specular = 0.5;
uniform vec3 backlight : source_color = vec3(0.0);
uniform vec3 uv_scale = vec3(1.0);
uniform vec3 uv_offset = vec3(0.0);

void fragment() {
	vec2 place = UV * uv_scale.xy + uv_offset.xy;
	vec4 color = albedo * texture(albedo_texture, place);
#ifdef CUTOUT
	if (color.a < alpha_cut) discard;
#endif
	ALBEDO = color.rgb;
	ROUGHNESS = roughness * dot(texture(roughness_texture, place), roughness_channel);
	METALLIC = metallic * dot(texture(metallic_texture, place), metallic_channel);
	SPECULAR = specular;
	BACKLIGHT = backlight;
	NORMAL_MAP = texture(normal_texture, place).rgb;
	NORMAL_MAP_DEPTH = normal_scale;
	vec3 normal = radiance_mapped_normal(NORMAL, TANGENT, BINORMAL, NORMAL_MAP, NORMAL_MAP_DEPTH);
	float occlusion = dot(texture(occlusion_texture, place), occlusion_channel);
	EMISSION += radiance_light(FRAGCOORD.xy, VERTEX, normal, VIEW, INV_VIEW_MATRIX,
			ALBEDO, ROUGHNESS, METALLIC, occlusion);
	AO = occlusion;
}
