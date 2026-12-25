# Visuals

[![Discord](https://img.shields.io/badge/Discord-Join%20us-5865F2?logo=discord&logoColor=white)](https://discord.gg/Yt55FpTN77)

GLSL shaders for Minecraft 1.21.11 visuals: procedural skies, raymarched crystals, liquid interface effects and post-processing.

The collection has 70 shader files and about 7,900 lines of GLSL 330. It is a selection of shader sources, not a playable mod: the Java code that loads the shaders and supplies their uniforms is not included.

## Contents

- [Skies](#skies)
- [World skies](#world-skies)
- [Crystals](#crystals)
- [Interface](#interface)
- [Post-processing](#post-processing)
- [Hand, material and particle effects](#hand-material-and-particle-effects)
- [Techniques](#techniques)
- [Using the shaders](#using-the-shaders)
- [Built with Claude](#built-with-claude)
- [Credits](#credits)

## Skies

Files are in `shaders/sky`. They share the vertex shader `fullscreen.vsh`, which turns each pixel into a world-space view direction.

### Space

| Shader | Description |
| --- | --- |
| `blackhole` | Raymarched black hole with a gas disc, haze and bent light |
| `blood_eclipse` | Dark disc with a glowing ring and winding strands |
| `blue_cosmos` | Star cluster, gas and meteors above a sea of clouds |
| `core_nebula` | Themed nebula with stars |
| `crystal_galaxy` | Prismatic aurora arcs, diamond stars and constellation lines |
| `nebula` | Billowing gas lit by a young star cluster |
| `ringed_giant` | Ringed planet with a moon |
| `starfall` | Milky Way and a meteor shower with a single radiant |
| `starlight_veil` | Twilight dome, Milky Way veil and four-point hero stars |

### Weather and landscapes

| Shader | Description |
| --- | --- |
| `aurora` | Hanging aurora curtains with exact ray intersections |
| `christmas` | Snowfall over a lit fir forest, with a moon and a guiding star |
| `dark_storm` | Monochrome storm clouds with lightning |
| `purple_storm` | Spinning violet cyclone with an electric eye |
| `sandstorm` | Dust wall, veiled sun and grit over dune ridges |
| `solar_astral` | Golden-hour clouds below an indigo, starry sky |
| `sunset` | Sunset with drifting clouds and stars |
| `thunderstorm` | Layered clouds with lightning crawling sideways |
| `volcano` | Erupting cone, ash plume, embers and lightning |

### Abstract

| Shader | Description |
| --- | --- |
| `caustic` | Light focused by a rippled surface |
| `core_caustic` | Lightweight caustic flow built from sine and cosine warps |
| `plasma` | Thread-like plasma |
| `shattered_sky` | Sky broken into glass cells around an impact point |
| `voronoi` | Cell-based pattern |
| `water` | Water surface with caustic light |

`pearl` is a small textured sprite shader that is stored with the skies.

## World skies

Files are in `shaders/world_sky`.

| Shader | Description |
| --- | --- |
| `nebula` | Triplanar nebula with no longitude seam or pole distortion |
| `silver_galaxy` | Monochrome Milky Way with dust and a sharp star field |
| `caustics` | Layered caustic light in direction space |
| `dome.vsh` | Projects the sky as directions, so view bobbing does not shift it |

## Crystals

Files are in `shaders/crystal`.

| Shader | Description |
| --- | --- |
| `shape` | Gem shapes raymarched inside a camera-facing quad, with a soft halo |
| `skin` | Prismatic, Electric and Inferno styles over the end crystal model |
| `pop` | Explosion burst with sparks and a ground ring |

`CRYSTAL_VARIANT` selects the variant at compile time.

## Interface

Files are in `shaders/gui` and `shaders/menu`.

| Shader | Description |
| --- | --- |
| `gui/aurora` | Three animated backdrops: Aurora, Nebula and Waves |
| `gui/goo` | Letters swell into liquid that merges with a droplet following the pointer |
| `gui/rounded` | Rounded panels with a light that travels around the outline |
| `gui/sdf` | Signed distance field text that stays sharp at any scale |
| `gui/snapshot` | Pieces of the interface used in its closing animation |
| `menu/nebula` | Domain-warped nebula menu background that reacts to the pointer |

## Post-processing

Files are in `shaders/post`.

| Shader | Description |
| --- | --- |
| `blur_down`, `blur_up` | Dual filtering blur |
| `blur_h`, `blur_v` | Separable blur |
| `blur_panel` | Blurred background clipped to a rounded panel |
| `bloom` | Scales a blurred layer for additive glow |
| `motion_blur` | Camera motion blur that leaves the player's hand sharp |
| `motion_accumulate`, `motion_present` | History-based motion blur |
| `distance_fog` | Height-aware fog with sunset and sun glow colors |
| `refraction` | Screen-space distortion that protects nearer surfaces |
| `world_color` | Saturation, contrast, exposure, split toning, gamma and vignette |

## Hand, material and particle effects

| Shader | Description |
| --- | --- |
| `hand/echo_hand` | Glowing afterimages of the player's hand |
| `hand/hand_flame` | Heat simulation that wraps the hand in fire and sparks |
| `material/droplet_surface`, `material/droplet_composite` | Water droplets drawn as ray-intersected spheres |
| `material/underwater` | Underwater view with surface noise and rain ripples |
| `jump/jumpring` | Ring and smoke styles for jumps |
| `particle/snow` | Six-armed snow crystals that soften at a distance |
| `particle/sprite` | Sprites with optional soft edges and dithered fading |

## Techniques

- **Cheaper noise.** Many skies read value noise from `visuals_noise.png`. One bilinear fetch replaces eight hash calls.
- **Stable over long sessions.** Noise cells wrap to the texture period, so patterns stay exact as the clouds drift.
- **Stars without distortion.** Stars are placed in 3D cells around the viewer, which avoids stretching at the poles.
- **Less flicker.** Small stars keep a minimum size of one pixel and lose brightness instead.
- **Less banding.** Several skies add ordered dither to dark gradients.
- **Fire that flows.** The hand flame moves heat through a divergence-free curl noise field.

These points come from the shader source and its comments. No benchmark results are included.

## Using the shaders

1. Place the files in your mod's shader folder.
2. Update the paths. Files were regrouped for this repository, so `visuals:` imports need adjusting.
3. Supply the uniform blocks and textures declared in each shader.

Things to know:

- Some shaders import Minecraft's own GLSL includes, which are not part of this repository.
- `world_sky/nebula` and `world_sky/silver_galaxy` need a `NebulaClouds` texture, which is not included.
- The shaders have not been compiled or tested in this regrouped form.

## Built with Claude

I made these shaders with [Claude](https://claude.com). Three of them started from existing CC0 shaders, listed under [Credits](#credits).

I also used Claude Code to prepare this repository. Claude helped to:

- review the original project and choose which shaders to publish
- leave out third-party models and textures that had no clear license
- organize the files and write this documentation

## Community

News and help are on [Discord](https://discord.gg/Yt55FpTN77).

## Credits

- `sky/blackhole`, `sky/core_caustic` and `sky/sunset` are adapted from CC0 shaders, as noted in the files.
- `post/blur_down` and `post/blur_up` use the dual filtering method from Bjorge, "Bandwidth-Efficient Rendering", SIGGRAPH 2015.
- `post/blur_panel` uses a rounded box distance function after Inigo Quilez.
