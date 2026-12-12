# Cumulus Field — Scene 1 Design Spec

Date: 2026-12-11
Status: Approved

## 1. Goal

A first-person, story-free exploration scene: an endless, near-flat grass plain under
towering, light, fluffy cumulus clouds whose bases sink below the horizon. Liminal,
quiet, beautiful. First of several liminal scenes that will later be stitched into one game.

Reference mood: warm, slightly faded film photograph (reference image 1) with the
wind-combed grass motion of reference image 2.

### Success criteria

- Clouds read as **light and low-density** (soft, translucent edges, glowing silver lining),
  yet **deep and vertically thick** (towers 2–4x taller than wide, clear top-to-bottom light gradient).
- Cloud bases are hidden by the horizon (curved ground), not floating above it.
- Grass looks dense near the player and continuous to the horizon, moving in rolling gust waves.
- **1440p @ 60 FPS** on a mid-range GPU (RTX 3060 / RX 6700 class), target GPU frame <= 12 ms.
- Walking in any direction never reaches an edge or visible repetition seam.

### Non-goals (this build)

Story, UI/menus, saving, cloud shadows on ground, day/night cycle, scene stitching, DX12 port.

## 2. Technology — "hybrid" strategy

- **Engine:** Summer Engine (Godot 4, Forward+ renderer, Vulkan/D3D12 backend).
- **Custom rendering** lives in self-contained **GLSL compute shaders** driven through
  Godot's `RenderingDevice` / `CompositorEffect`. Shader logic is kept engine-agnostic
  (no Godot-specific built-ins inside the core cloud/grass functions) so it can later be
  ported to HLSL (C++/DX12) or WGSL (Bevy) if profiling demands it.
- Likely port trigger: grass density limited by lack of mesh shaders, or clouds needing async compute.
- All code written by Claude.

## 3. Architecture

```
res://
  core/                      shared across all future liminal scenes
    liminal_scene.tscn       base scene: player, sun/sky env, audio bus, debug overlay
    player/                  first-person controller
    audio/                   ambient wind + rustle
    debug/                   F1 overlay (FPS, frame ms, per-pass GPU ms)
    shaders/common/          noise, curvature, color helpers (portable GLSL)
  rendering/
    clouds/                  CloudsEffect (CompositorEffect) + compute shaders + noise baker
    grass/                   GrassSystem node + compute/vertex shaders
    terrain/                 TerrainSystem node + shader
    post/                    film grade canvas shader (post-tonemap)
  scenes/
    cumulus_field/           scene 1: instances liminal_scene, configures clouds/grass/grade
```

Each unit has one job and a small parameter interface (exported properties / a `Resource`
settings object), so scene 1 is just configuration and future scenes swap settings.

### Shared world conventions

- Units: meters. Y up. Sun direction fixed (late afternoon, ~20° elevation, warm white).
- **Floating origin / tile wrap:** player stays near origin conceptually; terrain and grass
  tiles are positioned relative to player cell so distance never accumulates float error.
- **Planet curvature:** world-space height drop `h = d² / (2R)`, R = 6,371 km, applied in
  terrain/grass vertex shaders and in cloud ray setup (ground hit test against sphere).
  Horizon at eye height 1.7 m ≈ 4.6 km.

## 4. Clouds

### Shape
- 12–20 discrete **cumulus towers**, procedurally placed in an annulus 9–35 km from the player,
  seeded and stable (they drift with wind; wrap to the opposite side past 37 km).
- Each tower = 6–15 soft spheres stacked vertically so height:width ≈ 2–4:1 (AABB ratio ≥ 1.5).
  **Tower bottoms sit 150–600 m below ground level** so the curved horizon hides them — on a
  real-radius planet a 1.2 km-high base would only sink below the horizon ~120 km away, so this is
  the deliberate art cheat that produces the "clouds below the horizon" look. Tops reach 2–7.5 km.
- Towers can never be reached: density fades out between 4–6 km from the player and between
  31–37 km (so wrap/respawn never pops); a tower closer than 3 km respawns on the far side.
- Density = base field, remapped by low-frequency **Perlin-Worley** 3D noise (128³), then
  eroded at edges by **inverted Worley** detail noise (32³) for cauliflower billows.
  Erosion is stronger at the bottom (wispy) and weaker at the top (crisp domes).
- Noise textures baked once at startup by a compute shader (or loaded from cached .res).

### Lighting (the "light but deep" look)
- Low extinction coefficient (soft, translucent).
- Sun light march: 6 steps per sample toward sun, cone-jittered.
- Beer–Lambert transmittance × **powder** term (dark-edge effect on lit side).
- **Dual-lobe Henyey–Greenstein** phase (forward g≈0.8, back g≈−0.3) → silver lining.
- Multiple-scattering approximation: 3 octaves (Wrenninge-style), attenuating extinction and phase.
- Ambient: height gradient from cool blue-grey bottom to warm bright top — main cue for vertical thickness.
- Aerial perspective: distance-based haze blending toward sky color; far towers soften.

### Performance
- Raymarch at **half resolution**, **1/4 pixels per frame** (checkerboard 2×2 Bayer pattern),
  with **temporal reprojection** + neighborhood clamp to reconstruct, then depth-aware bilateral
  upsample and composite over the scene (respecting scene depth).
- Ray bounded per tower (ray–AABB/sphere test) to skip empty space; adaptive step size
  (large in empty, small in dense); early exit at transmittance < 0.01.
- **Cached lighting volume:** each tower's light transmittance baked into a low-res 3D texture
  (e.g. 64³ per tower in an atlas), refreshed round-robin (one tower per few frames) as
  clouds drift. Primary march samples cached light instead of marching to the sun.
- Budget: ~4–5 ms at 1440p on target GPU.

### Motion
- Slow lateral drift (~3–6 m/s) plus slow detail-noise scrolling for gentle billowing.

## 5. Terrain

- Endless near-flat plain: low-amplitude noise (±0.5–1.5 m undulation) plus planet curvature.
- Grid of tiles around player (clipmap-style rings, coarser with distance), recentered as player moves.
- Ground shader: grassy color variation (noise), far-field grass texture/normal so distant
  ground reads as grass beyond the blade range; blends into haze at horizon.

## 6. Grass

- **Near (0–32 m):** dense individual blades (5-segment tapered strips). Instanced with
  `MultiMesh` tiles on a world-anchored grid; the **vertex shader** does all per-blade work
  (hash jitter, yaw, height, terrain + curvature, wind bend), so there is no CPU per-blade cost.
  Tiles give per-tile frustum culling. (A compute/mesh-shader generator is the port path.)
- **Mid (26–124 m):** sparser, wider 3-segment blades; radial cross-fade with the near layer.
- **Far (>120 m):** none; terrain shader carries the look.
- Density, blade height, width randomized per blade; colors from film palette with tip
  yellowing and per-clump hue variation.
- **Wind:** scrolling low-frequency gust noise drives bend amount + direction; gust fronts
  visibly roll across the field; bending blades brighten (specular/translucency sheen).
- Budget: ~5–6 ms at 1440p on target GPU. Density is a single scalar setting for tuning.

## 7. Film grade (post)

- Warm white balance, slightly lifted/faded blacks, gentle highlight rolloff (filmic tonemap + LUT-style curve).
- Film grain (luminance-weighted, animated), soft bloom/halation on bright cloud edges,
  light vignette, subtle chromatic aberration at frame edges.
- Bloom/tonemap from `Environment` (glow + ACES); the grade itself is a full-screen
  `canvas_item` shader on a `CanvasLayer` (runs after tonemapping, which Godot's compositor
  callbacks do not reach). Budget ~1 ms.

## 8. Player, audio, debug

- First-person controller: slow walk (~1.4 m/s), Shift for gentle jog (~3 m/s), soft head-bob, mouse look.
- Collision with terrain via height function sampled on CPU (same noise as shader).
- Audio: procedurally synthesized (no asset files) wind bed + grass rustle layer whose level
  follows gust intensity at the player position.
- **F1 debug overlay:** FPS, total GPU/CPU frame time, clouds GPU time (RenderingDevice
  timestamps). F2 toggles grass, F3 toggles clouds, so grass cost is measured as an A/B delta.

## 9. Testing & verification

- Run the scene in Summer, capture screenshots from fixed camera bookmarks
  (looking at horizon, looking up into a tower, walking shot), compare against reference images.
- Read per-pass GPU timings from the debug overlay at 1440p.
- Walk test: move several km in one direction; confirm no seams, popping, or precision jitter.
- Check shader compile errors / debugger output after each step.

## 10. Risks

- Godot `CompositorEffect` API access to depth/motion vectors — mitigated by Forward+ which exposes both.
- Temporal reprojection ghosting on drifting clouds — mitigated by neighborhood clamping and low drift speed.
- Grass instance generation cost — density scalar + LOD distances are tunable; mesh-shader port is the escape hatch.
