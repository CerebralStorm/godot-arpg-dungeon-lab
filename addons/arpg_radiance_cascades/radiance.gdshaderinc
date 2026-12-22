// Adds spell light and bounce light to a spatial shader. After setting ALBEDO, NORMAL,
// ROUGHNESS and METALLIC in fragment(), write:
//   AO *= radiance_openness(FRAGCOORD.xy, VERTEX);
//   EMISSION += radiance_light(FRAGCOORD.xy, VERTEX, NORMAL, VIEW, INV_VIEW_MATRIX,
//           ALBEDO, ROUGHNESS, METALLIC, AO);

global uniform sampler2D radiance_bounce : filter_nearest, repeat_disable;
global uniform sampler2D radiance_direct : filter_nearest, repeat_disable;
global uniform sampler2D radiance_direction : filter_nearest, repeat_disable;
// Brightness of bounce light, or negative while the plugin is not running.
global uniform float radiance_intensity;

// The normal after bump mapping, which Godot itself applies only after fragment().
vec3 radiance_mapped_normal(vec3 normal, vec3 tangent, vec3 binormal, vec3 map, float depth) {
	vec2 tilt = map.xy * 2.0 - 1.0;
	float up = sqrt(max(0.0, 1.0 - dot(tilt, tilt)));
	return normalize(mix(normal, tangent * tilt.x + binormal * tilt.y + normal * up, depth));
}

// GGX highlight times the cosine term, without the light color.
vec3 radiance_highlight(vec3 normal, vec3 view, vec3 light, vec3 base_reflectance, float roughness, float widening) {
	vec3 middle = normalize(view + light);
	float n_l = max(dot(normal, light), 0.0);
	float n_v = max(dot(normal, view), 0.05);
	float n_h = max(dot(normal, middle), 0.0);
	float alpha = max(roughness * roughness, 0.002);
	// A glowing ball spreads its reflection instead of shrinking to a point.
	float wide_alpha = min(alpha + widening, 1.0);
	float denominator = n_h * n_h * (alpha * alpha - 1.0) + 1.0;
	float distribution = alpha * alpha / (denominator * denominator) * (alpha * alpha) / (wide_alpha * wide_alpha);
	float masking = 0.5 / mix(2.0 * n_l * n_v, n_l + n_v, alpha);
	vec3 fresnel = base_reflectance + (1.0 - base_reflectance) * pow(1.0 - max(dot(view, middle), 0.0), 5.0);
	return distribution * masking * fresnel * n_l;
}

vec4 radiance_sample(sampler2D source, ivec2 texel) {
	return texelFetch(source, clamp(texel, ivec2(0), textureSize(source, 0) - 1), 0);
}

// Weights of the four half resolution samples around a pixel. Favors the ones that lie
// on the same surface.
vec4 radiance_blend(vec2 pixel, vec3 view_position, out ivec2 corner) {
	vec2 spot = (pixel - 0.5) * 0.5;
	corner = ivec2(floor(spot));
	vec2 blend = spot - vec2(corner);
	float tolerance = 0.01 * -view_position.z + 2.0 * fwidth(view_position.z);
	vec4 weights;
	for (int i = 0; i < 4; i++) {
		ivec2 offset = ivec2(i & 1, i >> 1);
		vec2 near = mix(1.0 - blend, blend, vec2(offset));
		float mismatch = abs(radiance_sample(radiance_bounce, corner + offset).a + view_position.z) / tolerance;
		weights[i] = (near.x * near.y + 0.001) / (1.0 + pow(mismatch, 4.0));
	}
	return weights / (weights.x + weights.y + weights.z + weights.w);
}

// How much ambient light reaches this place, from 0 in a closed corner to 1 in the open.
float radiance_openness(vec2 pixel, vec3 view_position) {
	if (radiance_intensity < 0.0) {
		return 1.0;
	}
	ivec2 corner;
	vec4 weights = radiance_blend(pixel, view_position, corner);
	float openness = 0.0;
	for (int i = 0; i < 4; i++) {
		openness += radiance_sample(radiance_direct, corner + ivec2(i & 1, i >> 1)).a * weights[i];
	}
	return openness;
}

vec3 radiance_light(vec2 pixel, vec3 view_position, vec3 normal, vec3 view, mat4 view_to_world,
		vec3 albedo, float roughness, float metallic, float occlusion) {
	if (radiance_intensity < 0.0) {
		return vec3(0.0);
	}
	ivec2 corner;
	vec4 weights = radiance_blend(pixel, view_position, corner);
	vec3 bounce = vec3(0.0);
	vec3 direct = vec3(0.0);
	vec4 direction_spread = vec4(0.0);
	for (int i = 0; i < 4; i++) {
		ivec2 texel = corner + ivec2(i & 1, i >> 1);
		bounce += radiance_sample(radiance_bounce, texel).rgb * weights[i];
		direct += radiance_sample(radiance_direct, texel).rgb * weights[i];
		direction_spread += radiance_sample(radiance_direction, texel) * weights[i];
	}
	vec3 world_normal = normalize(mat3(view_to_world) * normal);
	vec3 world_view = normalize(mat3(view_to_world) * view);
	vec3 base_reflectance = mix(vec3(0.04), albedo, metallic);
	// The average direction is shorter where spells shine from opposite sides, which
	// is exactly how much weaker their summed light is there.
	vec3 diffuse = direct * max(dot(world_normal, direction_spread.xyz), 0.0);
	diffuse += bounce * occlusion * radiance_intensity;
	float focus = length(direction_spread.xyz);
	vec3 highlight = focus < 0.001 ? vec3(0.0) : direct * focus * radiance_highlight(world_normal, world_view,
			direction_spread.xyz / focus, base_reflectance, roughness, direction_spread.w);
	return diffuse * albedo * (1.0 - metallic) + highlight;
}
