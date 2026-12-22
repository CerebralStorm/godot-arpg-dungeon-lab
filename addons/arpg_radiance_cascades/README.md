# ARPG Radiance Cascades

Real-time spell lighting for top-down games in Godot 4 Forward+. Spells cast shadows, and their light bounces off walls and floors.

## Set up

1. Copy this folder to `addons/arpg_radiance_cascades` and enable the plugin in Project Settings > Plugins. That adds four `radiance_` shader globals. Restart the editor if shaders report them missing.
2. Create a `RadianceCascadesEffect` resource, save it, and add it to the `Compositor` of your camera or `WorldEnvironment`.
3. Add a `RadianceWorld3D` node to the level. Give it the same effect resource and the node that holds the level's static meshes.
4. Add a `RadianceEmitter3D` to each spell. Move it, fade its `energy` and free it like any other node.
5. Add the light to every material that should receive it, after it sets its surface values:

```glsl
#include "res://addons/arpg_radiance_cascades/radiance.gdshaderinc"

void fragment() {
	// ALBEDO, NORMAL, ROUGHNESS and METALLIC are set here.
	EMISSION += radiance_light(FRAGCOORD.xy, VERTEX, NORMAL, VIEW, INV_VIEW_MATRIX,
			ALBEDO, ROUGHNESS, METALLIC, AO);
}
```

The light is added on top of the game's own, so existing lights and ambient color stay as they are. For a `StandardMaterial3D`, use the copy that `RadianceMaterial.from_standard(material)` returns. It keeps color, cut-out alpha, normal map, backlight, culling, UV1 and plain roughness, metallic and specular values, and leaves out the rest.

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
| `intensity` | 1.0 | Brightness of bounce light only |
| `max_distance` | 16 m | Longest bounce |
| `cascade_count` | 4 | Each one more doubles the reach of bounce light, at a cost |
| `bounce_falloff` | 0.2 | Extra light lost at every bounce |
| `probe_spacing` | 0.5 m | Detail of bounce light. Also sets the lit area: 40 x 12 x 40 probes, or 20 x 6 x 20 m |
| `focus_distance` | 14 m | How far ahead of the camera the lit area is centered. Use the distance to the player |
| `responsiveness` | 0.25 | How quickly bounce light follows a change |

## How it works

- **Spell light** is computed per pixel in the material. A half resolution pass finds which spells in range each pixel can see.
- **Rays** step through a distance field: a 3D image around the camera that stores how far the nearest surface is, so their cost does not grow with the detail of the level. It is filled from the level's triangles, and only where the camera has just arrived. Shadows closer than 35 cm come from the depth image instead.
- **Bounce light** comes from probes in four radiance cascades. Coarser cascades have fewer probes but more and longer rays. All keep full detail in height, because game levels are wide and low, and all but the finest skip steep upward rays.
- **Leaks** are stopped by rays, not guesses: a probe lights a pixel, or passes light to another probe, only if nothing stands between them.
- **Without spells** the effect does no GPU work once the last light has faded.

## Limits

- Only static `MeshInstance3D` and `MultiMeshInstance3D` geometry blocks and bounces light. Moving characters receive light but cast only short contact shadows from it.
- Cut-out materials, such as leaves on cards, do not block light. A custom shader counts as solid unless its material has the metadata `radiance_cutout` set to `true`. Small copies in a `MultiMesh` are skipped too; see `smallest_copy`.
- The distance field holds details down to about 12 cm (a quarter of `probe_spacing`). Finer ones cast rounded shadows or none.
- Light bounces in one color per mesh: the `radiance_albedo` metadata (a `Color`), or else the albedo of its `StandardMaterial3D`, or else gray.
- Call `rebuild_geometry()` after changing the level. It simplifies each new mesh once, in the background, and the old lighting stays until all are ready. `is_preparing()` tells when that is.
- With only a few spells, an ordinary `OmniLight3D` with shadows is cheaper and can look much the same outdoors. Compare both in your own level first.
- Transparent materials are not supported, since light is worked out for the opaque surface behind them.
- Fine contact shadows look slightly stepped, because shadows are traced at half resolution.
- Tested with Godot 4.7.2 and 4.8 on an Apple M2 Pro, with Metal and with Vulkan through MoltenVK. Not yet tested on Windows.

MIT license, see [LICENSE](LICENSE).
