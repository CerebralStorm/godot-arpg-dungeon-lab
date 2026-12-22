# ARPG radiance cascades for Godot

A Godot 4 (Forward+) plugin for global illumination in top-down action RPGs. Every fireball casts soft shadows, everything bright on screen bounces colored light onto nearby floors, walls and characters, and corners darken, all in real time.

![Thirty moving spells in the test room](docs/images/thirty_spells.jpg)

![An ordinary lamp whose light bounces off a red wall](docs/images/scene_light.jpg)

The plugin is the folder [addons/arpg_radiance_cascades](addons/arpg_radiance_cascades). Its [README](addons/arpg_radiance_cascades/README.md) covers installation, settings and limits. The rest of this repository tests it.

## Try it

The project works in Godot 4.7 and 4.8. The scripts expect it at `/Applications/Godot.app`. Set `GODOT` to use another copy.

| Command | What it does |
| --- | --- |
| `tools/run_scene.sh rc_arpg_test` | A fireball and a lightning orb circle a room with a thin dividing wall |
| `tools/run_scene.sh rc_stress_test` | Thirty moving spells |
| `tools/run_scene.sh rc_arpg_test capture` | Saves screenshots to `debug_captures/` |
| `tools/run_scene.sh rc_stress_test benchmark 2560x1440` | Logs frame times and the time of each GPU pass. Godot 4.7 needs `vulkan` at the end to report passes |
| `tools/check.sh` | Boots every scene without a window and fails on any error or warning |
| `tools/run_tests.sh` | Runs the GPU tests in small windows |

## Measured results

Thirty moving spells, camera panning at walking pace, 600 frames, Godot 4.8 on an Apple M2 Pro (16-core GPU) with Metal and VSync off:

| Resolution | Average | Median frame | Slowest 1% |
| --- | --- | --- | --- |
| 1920 x 1080 | 143 FPS | 6.7 ms | 10.0 ms |
| 2560 x 1440 | 97 FPS | 10.2 ms | 12.5 ms |

The plugin's own GPU work is about 3.1 ms of that at 1080p. At 1440p the same scene takes about 4 ms without the plugin. A full game leaves less room than this small test scene does.

The GPU tests check that:

- total bounce light is within 15% of a brute-force traced reference (currently 14% above it);
- a spell right behind a 15 cm wall adds less than 1% of its light to the far side (currently 0.00%);
- walling up a doorway while the camera moves gives the same light as a level that always had that wall;
- an ordinary Godot lamp bounces off a red wall, and that light goes out with the lamp even at 40 times the normal bounce;
- a closed corner gets less ambient light than open floor;
- without scene light, the plugin stops working when no spell is lit, and starts again with the next one.

## License

[MIT](LICENSE). Probe layout, ray directions and the triangle tree are adapted from [gomezzz/godot-3d-radiance-cascades](https://github.com/gomezzz/godot-3d-radiance-cascades), also MIT.
