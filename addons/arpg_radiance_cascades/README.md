# ARPG Radiance Cascades

Real-time global illumination for top-down games in Godot 4 Forward+. Spells cast soft shadows, everything bright on screen bounces light onto its surroundings, and enclosed places are darker.

## Set up

1. Copy this folder to `addons/arpg_radiance_cascades` and enable the plugin in Project Settings > Plugins. That adds four `radiance_` shader globals. Restart the editor if shaders report them missing.
2. Create a `RadianceCascadesEffect` resource, save it, and add it to the `Compositor` of your camera or `WorldEnvironment`.
3. Add a `RadianceWorld3D` node to the level. Give it the same effect resource and the node that holds the level's static meshes.
4. Add a `RadianceEmitter3D` to each spell. Move it, fade its `energy` and free it like any other node.
5. Add the light to every material that should receive it, after it sets its surface values:

```glsl
#include "res://addons/arpg_radiance_cascades/radiance.gdshaderinc"

void fragment() {
	// ALBEDO, NORMAL, ROUGHNESS, METALLIC and AO are set here.
	float occlusion = AO;
	EMISSION += radiance_light(FRAGCOORD.xy, VERTEX, NORMAL, VIEW, INV_VIEW_MATRIX,
			ALBEDO, ROUGHNESS, METALLIC, occlusion);
	AO = occlusion;
}
```

The light is added on top of the game's own, so existing lights stay as they are. Ambient light gets darker in enclosed places, so Godot's SSAO can usually be turned off, which wins back part of the cost. For a `StandardMaterial3D`, use the copy that `RadianceMaterial.from_standard(material)` returns. It keeps color, cut-out alpha, normal map, backlight, culling, UV1 and plain roughness, metallic and specular values, and leaves out the rest.

Put the `#include` above the material's own uniforms. Below them, a uniform with a common name such as `roughness` stops the shader from compiling. Godot applies `NORMAL_MAP` only after `fragment()`, so a material that uses one should pass `radiance_mapped_normal(NORMAL, TANGENT, BINORMAL, NORMAL_MAP, NORMAL_MAP_DEPTH)` as its normal, or spell light will look flat.

## Emitters

| Shape | Use |
| --- | --- |
| Sphere | Projectiles and orbs |
| Capsule | Beams and blades, along local Y |
| Burst | Explosions. Grows and fades by itself; `restart_burst()` plays it again |

Up to 64 emitters light the scene at once. Beyond that, the ones nearest the camera win.

## Effect settings

| Setting | Default | Meaning |
| --- | --- | --- |
| `scene_light` | on | Bounces everything bright on screen: sunlit ground, lamps, glowing things. Off, only spells bounce, and the effect rests while there are none |
| `intensity` | 1.0 | Brightness of bounce light only. 1 is physically right. Dark ground or strong ambient light can hide that, so try 3 to 6 there |
| `occlusion_reach` | 3 m | Surroundings closer than this darken ambient light |
| `max_distance` | 16 m | Longest bounce |
| `cascade_count` | 4 | Each one more doubles the reach of bounce light, at a cost |
| `bounce_falloff` | 0.2 | Extra light lost at every bounce |
| `probe_spacing` | 0.5 m | Detail of bounce light. Also sets the lit area: 40 x 12 x 40 probes, or 20 x 6 x 20 m |
| `focus_distance` | 14 m | How far ahead of the camera the lit area is centered. Use the distance to the player |
| `responsiveness` | 0.25 | How quickly bounce light follows a moving spell. Flashes such as lightning always show at once |

## How it works

- **Spell light** comes straight from the emitters. A half resolution pass adds up all spells with their shadows, so materials do the same work for one spell as for sixty. Shadows blur with the size of the spell and the distance from what casts them. Spells that add less than 10% of the light at a pixel use the shadows of the nearest probe.
- **Rays** step through a distance field: a 3D image around the camera that stores how far the nearest surface is, so their cost does not grow with the detail of the level. It is filled from the level's triangles, and only where the camera has just arrived. Shadows closer than 35 cm come from the depth image instead.
- **Bounce light** comes from probes in four radiance cascades. Coarser cascades have fewer probes but more and longer rays. All keep full detail in height, because game levels are wide and low, and all but the finest skip steep upward rays.
- **Leaks** are stopped by rays, not guesses: a probe lights a pixel, or passes light to another probe, only if nothing stands between them.
- **Scene light** comes from the last frame: where a ray lands on something visible, it reads what was drawn there. That includes every light in the game, with its own shadows, at a cost that never changes.
- **Without `scene_light`** the effect does no GPU work once the last spell has faded.

## Limits

- Only static `MeshInstance3D` and `MultiMeshInstance3D` geometry blocks and bounces light. Moving characters receive light but cast only short contact shadows from it.
- Only triangle meshes block light. Lines, points and `ImmediateMesh` are skipped.
- Cut-out materials, such as leaves on cards, do not block light. A custom shader counts as solid unless its material has the metadata `radiance_cutout` set to `true`. Small copies in a `MultiMesh` are skipped too; see `smallest_copy`.
- The distance field holds details down to about 12 cm (a quarter of `probe_spacing`). Finer ones cast rounded shadows or none.
- Scene light is only known where the camera has looked. A lit wall that leaves the picture is remembered while it stays within about 10 m of the view's center, at 77% of its glow in the test. One that was never on screen adds nothing, and a lamp that goes out off screen keeps glowing until the camera looks there again.
- Light from spells bounces off screen in one color per mesh: the `radiance_albedo` metadata (a `Color`), or else the albedo of its `StandardMaterial3D`, or else gray.
- Call `rebuild_geometry()` after changing the level. It simplifies each new mesh once, in the background, and the old lighting stays until all are ready. `is_preparing()` tells when that is.
- On Godot 4.8, new meshes are copied from the GPU without holding up a frame. Godot 4.7 has no way to do that, so there each new mesh makes one frame wait for the GPU. So does a compressed mesh with several surfaces on either version. Load those behind a loading screen.
- With only a few spells, an ordinary `OmniLight3D` with shadows is cheaper and can look much the same outdoors. Compare both in your own level first.
- Transparent materials are not supported, since light is worked out for the opaque surface behind them.
- Contact shadows are a guess from the depth image, so very thin things may cast none.
- The first launch on a computer compiles the shaders, which can stall for a few seconds. Add the effect while a loading screen is up, and call `RadianceMaterial.prepare_all()` there if `from_standard()` is used later. Later launches are quick.
- Where spells of different colors shine on a bumpy surface from opposite sides, the bumps show their average direction.
- Tested with Godot 4.7.2 and 4.8 on an Apple M2 Pro, with Metal and with Vulkan through MoltenVK. An earlier version was also timed with Godot 4.8 on an Apple M2 Max and on Windows with a GeForce RTX 5060 laptop.

MIT license, see [LICENSE](LICENSE).
