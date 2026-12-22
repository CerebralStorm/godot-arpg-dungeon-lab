// Adds spell light and bounce light to a spatial shader. After setting ALBEDO, NORMAL,
// ROUGHNESS and METALLIC in fragment(), write:
//   EMISSION += radiance_light(FRAGCOORD.xy, VERTEX, NORMAL, VIEW, INV_VIEW_MATRIX,
//           ALBEDO, ROUGHNESS, METALLIC, AO);

global uniform sampler2D radiance_bounce : filter_nearest, repeat_disable;
global uniform sampler2D radiance_visibility : filter_nearest, repeat_disable;
global uniform sampler2D radiance_emitters : filter_nearest, repeat_disable;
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

vec3 radiance_light(vec2 pixel, vec3 view_position, vec3 normal, vec3 view, mat4 view_to_world,
		vec3 albedo, float roughness, float metallic, float occlusion) {
	if (radiance_intensity < 0.0) {
		return vec3(0.0);
	}
	// Blend the four half resolution samples that lie on the same surface.
	ivec2 last = textureSize(radiance_bounce, 0) - 1;
	vec2 spot = (pixel - 0.5) * 0.5;
	ivec2 corner = ivec2(floor(spot));
	vec2 blend = spot - vec2(corner);
	float tolerance = 0.01 * -view_position.z + 2.0 * fwidth(view_position.z);
	vec3 bounce = vec3(0.0);
	uvec4 bits[4];
	int parity[4];
	vec4 weights;
	uvec4 any_bits = uvec4(0u);
	for (int i = 0; i < 4; i++) {
		ivec2 offset = ivec2(i & 1, i >> 1);
		ivec2 texel = clamp(corner + offset, ivec2(0), last);
		vec4 texel_light = texelFetch(radiance_bounce, texel, 0);
		vec2 near = mix(1.0 - blend, blend, vec2(offset));
		float mismatch = abs(texel_light.a + view_position.z) / tolerance;
		weights[i] = (near.x * near.y + 0.001) / (1.0 + pow(mismatch, 4.0));
		bounce += texel_light.rgb * weights[i];
		bits[i] = uvec4(round(texelFetch(radiance_visibility, texel, 0) * 65535.0));
		any_bits |= bits[i];
		parity[i] = (texel.x + texel.y) & 1;
	}
	float total_weight = weights.x + weights.y + weights.z + weights.w;
	weights /= total_weight;
	bounce /= total_weight;

	vec3 position = (view_to_world * vec4(view_position, 1.0)).xyz;
	vec3 world_normal = normalize(mat3(view_to_world) * normal);
	vec3 world_view = normalize(mat3(view_to_world) * view);
	vec3 base_reflectance = mix(vec3(0.04), albedo, metallic);
	vec3 diffuse = bounce * occlusion * radiance_intensity;
	vec3 highlight = vec3(0.0);
	for (int group = 0; group < 4; group++) {
		for (uint left = any_bits[group]; left != 0u; left &= left - 1u) {
			int bit = int(findLSB(left));
			int emitter = group * 16 + bit;
			vec4 start_radius = texelFetch(radiance_emitters, ivec2(0, emitter), 0);
			vec4 end_range = texelFetch(radiance_emitters, ivec2(1, emitter), 0);
			vec3 light = texelFetch(radiance_emitters, ivec2(2, emitter), 0).rgb;
			// Only two of the four samples tested this spell; see light_screen.glsl.
			float visible = 0.0;
			float tested = 1e-6;
			for (int i = 0; i < 4; i++) {
				if (parity[i] == (emitter & 1)) {
					visible += weights[i] * float((bits[i][group] >> uint(bit)) & 1u);
					tested += weights[i];
				}
			}
			vec3 span = end_range.xyz - start_radius.xyz;
			float along = dot(position - start_radius.xyz, span) / max(dot(span, span), 1e-6);
			vec3 offset = start_radius.xyz + span * clamp(along, 0.0, 1.0) - position;
			float reach = length(offset);
			float edge = reach / end_range.w;
			float window = max(1.0 - edge * edge * edge * edge, 0.0);
			light *= visible / tested * window * window / (reach * reach + start_radius.w * start_radius.w);
			vec3 direction = offset / max(reach, 1e-4);
			diffuse += light * max(dot(world_normal, direction), 0.0);
			highlight += light * radiance_highlight(world_normal, world_view, direction,
					base_reflectance, roughness, start_radius.w / (2.0 * max(reach, 1e-3)));
		}
	}
	return diffuse * albedo * (1.0 - metallic) + highlight;
}
