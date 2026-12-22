shader_type spatial;
// Plain procedural stone for the test room, lit by the plugin.
#include "res://addons/arpg_radiance_cascades/radiance.gdshaderinc"

uniform vec4 tint : source_color = vec4(0.36, 0.35, 0.34, 1.0);
uniform float slab_size = 1.0;

varying vec3 world_position;
varying vec3 world_normal;

void vertex() {
	world_position = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize(MODEL_NORMAL_MATRIX * NORMAL);
}

float grain(vec2 p) {
	return fract(sin(dot(floor(p), vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec3 facing = abs(world_normal);
	vec2 spot = facing.y > 0.6 ? world_position.xz : (facing.x > facing.z ? world_position.zy : world_position.xy);
	spot /= slab_size;
	vec2 within = abs(fract(spot) - 0.5);
	float edge = max(within.x, within.y);
	float seam = smoothstep(0.455, 0.49, edge);
	ALBEDO = tint.rgb * mix(0.75, 1.1, grain(spot)) * mix(1.0, 0.45, seam);
	ROUGHNESS = mix(mix(0.35, 0.7, grain(spot + 57.0)), 0.95, seam);
	AO *= radiance_openness(FRAGCOORD.xy, VERTEX);
	EMISSION = radiance_light(FRAGCOORD.xy, VERTEX, NORMAL, VIEW, INV_VIEW_MATRIX,
			ALBEDO, ROUGHNESS, METALLIC, 1.0);
}
