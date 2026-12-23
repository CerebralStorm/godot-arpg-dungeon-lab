#[compute]
#version 450
// Shrinks the last finished frame to an eighth. Rays read it where they land, so
// whatever is bright on screen lights its surroundings, at a cost that never changes.
#include "common.glslinc"
#include "probe_buffers.glslinc"
layout(local_size_x = 8, local_size_y = 8) in;
layout(set = 1, binding = 0) uniform sampler2D last_color;
layout(set = 1, binding = 1) uniform sampler2D last_bounce;
layout(set = 1, binding = 2, rgba16f) uniform writeonly image2D screen_light;
layout(set = 1, binding = 3, rgba16f) uniform writeonly image2D screen_bounce;

// Keeps a few glaring pixels from flickering across a whole room.
#define BRIGHTEST 8.0

void main() {
	ivec2 texel = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(texel, imageSize(screen_light)))) return;
	ivec2 last = ivec2(frame.screen.xy) - 1;
	// The bounce image holds each surface's depth, at half resolution.
	float depth = texelFetch(last_bounce, min(texel * 4 + 2, last), 0).a;
	vec3 total = vec3(0.0);
	vec3 total_bounce = vec3(0.0);
	float count = 0.0;
	for (int i = 0; i < 16; ++i) {
		ivec2 half_pixel = min(texel * 4 + ivec2(i & 3, i >> 2), last);
		vec4 bounce = texelFetch(last_bounce, half_pixel, 0);
		if (abs(bounce.a - depth) > 0.05 * depth) continue;
		total += clamp(texelFetch(last_color, half_pixel * 2, 0).rgb, 0.0, BRIGHTEST);
		total_bounce += bounce.rgb;
		count += 1.0;
	}
	imageStore(screen_light, texel, vec4(total / max(count, 1.0), depth));
	imageStore(screen_bounce, texel, vec4(total_bounce / max(count, 1.0), 0.0));
}
