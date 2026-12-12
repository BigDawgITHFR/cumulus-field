# Cumulus Field (Scene 1) Implementation Plan

> **For agentic workers:** implement this plan task-by-task, in order, checking off each step as it lands. Steps use checkbox (`- [ ]`) syntax for tracking. Dispatch a fresh subagent per task where the tasks are independent (see dispatching-parallel-agents), otherwise execute inline with a review checkpoint after each task.

**Goal:** An endless near-flat grass plain under light, deep, raymarched cumulus towers whose bases sink below the horizon, at 1440p/60 on a mid-range GPU, with a warm film grade.

**Architecture:** Summer Engine (Godot 4.3+, Forward+). Clouds are a `CompositorEffect` running four portable GLSL compute shaders (noise bake, light-volume bake, checkerboard march, temporal reconstruct + composite). Terrain is a camera-following radial mesh displaced in a vertex shader; grass is world-anchored `MultiMesh` tiles whose vertex shader does all per-blade work. Shared noise/curvature math exists once in GDScript (`WorldMath`) and once in an identical shader include, so CPU (player, audio) and GPU agree.

**Tech Stack:** Summer Engine / Godot 4.3+ (GDScript, Godot shading language, GLSL 450 compute via `RenderingDevice`), a tiny custom headless test runner (no addons).

Spec: `.summer/specs/2026-12-11-cumulus-field-design.md`

---

## Conventions used by every task

- Project root = this folder (contains `project.godot`). All `res://` paths are relative to it.
- `$env:GODOT` = path to the Summer/Godot editor executable. Find it once in Task 1 (Summer's `headless-scripting` skill documents where Summer installs it).
- **Unit tests:** `powershell -File tests/run_tests.ps1` → prints `PASS`/`FAIL` lines and `N tests, M failed`; exit code 0 only when all pass.
- **Runtime checks (GPU work cannot run headless):** with the project open in Summer — `summer_play`, wait ~3 s, `summer_screenshot`, `summer_get_debugger_errors`, `summer_get_console`, then `summer_stop`.
- Tabs for indentation in all `.gd` / `.gdshader` files.
- Commit after every task.

## File map

| File | Responsibility |
|---|---|
| `project.godot` | Renderer, window 2560×1440, main scene, global shader uniforms |
| `tests/test_case.gd`, `tests/run_tests.gd`, `tests/run_tests.ps1` | Minimal test framework + runner |
| `core/world/world_math.gd` | Hash/value noise, terrain height, curvature, wind gust (CPU) |
| `core/shaders/common/world.gdshaderinc` | Same functions for spatial shaders (GPU) |
| `core/player/player.gd`, `player.tscn` | First-person walker, head bob, sets `player_position` global |
| `core/liminal_scene.gd`, `liminal_scene.tscn` | Base scene: environment, sun, all systems wired together |
| `rendering/terrain/terrain_mesh_builder.gd` | Builds radial ring mesh |
| `rendering/terrain/terrain_system.gd`, `terrain.gdshader` | Follows player; displaces + colours ground |
| `rendering/grass/grass_layout.gd` | Tile origin / blade grid math |
| `rendering/grass/grass_blade_mesh.gd` | Blade strip mesh |
| `rendering/grass/grass_system.gd`, `grass.gdshader` | Near/mid MultiMesh layers + wind shader |
| `rendering/clouds/cloud_field.gd` | Tower generation, drift, wrap, GPU packing (CPU) |
| `rendering/clouds/clouds_effect.gd` | CompositorEffect: GPU resources + dispatches |
| `rendering/clouds/cloud_system.gd` | Owns CloudField, feeds the effect each frame |
| `rendering/clouds/shaders/*.glsl` | params, common, noise bake, light bake, march, reconstruct, composite |
| `rendering/post/film_grade.gdshader` | Post-tonemap film look |
| `core/audio/ambience.gd` | Procedural wind + rustle |
| `core/debug/debug_overlay.gd` | F1 stats, F2/F3 toggles |
| `scenes/cumulus_field/cumulus_field.tscn` | Scene 1 = inherited liminal scene + settings |

---

### Task 1: Project scaffold and test harness

**Files:**
- Create: `project.godot`, `.gitignore`, `tests/test_case.gd`, `tests/run_tests.gd`, `tests/run_tests.ps1`, `tests/unit/test_harness.gd`

- [ ] **Step 1: Write `project.godot`**

```ini
; Engine configuration file.
config_version=5

[application]
config/name="Liminal"
run/main_scene="res://scenes/cumulus_field/cumulus_field.tscn"
config/features=PackedStringArray("4.3", "Forward Plus")

[display]
window/size/viewport_width=2560
window/size/viewport_height=1440

[rendering]
renderer/rendering_method="forward_plus"
anti_aliasing/quality/use_taa=true

[shader_globals]
player_position={
"type": "vec3",
"value": Vector3(0, 0, 0)
}
wind_time={
"type": "float",
"value": 0.0
}
```

- [ ] **Step 2: Write `.gitignore`**

```
.godot/
*.import
```

(`*.import` is ignored because no binary assets exist; shaders re-import from source.)

- [ ] **Step 3: Write the test framework `tests/test_case.gd`**

```gdscript
extends RefCounted

var failures: Array[String] = []

func assert_true(cond: bool, msg: String = "") -> void:
	if not cond:
		failures.append("expected true: " + msg)

func assert_eq(a, b, msg: String = "") -> void:
	if a != b:
		failures.append("%s: expected %s, got %s" % [msg, str(b), str(a)])

func assert_near(a: float, b: float, eps: float, msg: String = "") -> void:
	if absf(a - b) > eps:
		failures.append("%s: expected %f±%f, got %f" % [msg, b, eps, a])

func assert_between(a: float, lo: float, hi: float, msg: String = "") -> void:
	if a < lo or a > hi:
		failures.append("%s: %f not in [%f, %f]" % [msg, a, lo, hi])
```

- [ ] **Step 4: Write the runner `tests/run_tests.gd`**

```gdscript
extends SceneTree

func _init() -> void:
	var total := 0
	var failed := 0
	var dir := DirAccess.open("res://tests/unit")
	if dir == null:
		push_error("missing res://tests/unit")
		quit(1)
		return
	for file in dir.get_files():
		if not (file.begins_with("test_") and file.ends_with(".gd")):
			continue
		var script: GDScript = load("res://tests/unit/" + file)
		for m in script.get_script_method_list():
			var method: String = m["name"]
			if not method.begins_with("test_"):
				continue
			var t = script.new()
			t.call(method)
			total += 1
			if t.failures.is_empty():
				print("PASS %s::%s" % [file, method])
			else:
				failed += 1
				for f in t.failures:
					print("FAIL %s::%s  %s" % [file, method, f])
	print("%d tests, %d failed" % [total, failed])
	quit(1 if failed > 0 else 0)
```

- [ ] **Step 5: Write `tests/run_tests.ps1`** (the `--import` pass builds the global `class_name` cache that headless scripts need)

```powershell
if (-not $env:GODOT) { Write-Error "Set `$env:GODOT to the Summer/Godot executable"; exit 1 }
$root = Split-Path -Parent $PSScriptRoot
& $env:GODOT --headless --path $root --import | Out-Null
& $env:GODOT --headless --path $root -s res://tests/run_tests.gd
exit $LASTEXITCODE
```

- [ ] **Step 6: Write a failing sanity test `tests/unit/test_harness.gd`**

```gdscript
extends "res://tests/test_case.gd"

func test_harness_reports_failure() -> void:
	assert_eq(1 + 1, 3, "deliberately wrong")
```

- [ ] **Step 7: Run it — expect FAIL**

Run: `powershell -File tests/run_tests.ps1`
Expected: `FAIL test_harness.gd::test_harness_reports_failure ...`, `1 tests, 1 failed`, non-zero exit.

- [ ] **Step 8: Fix the test to `assert_eq(1 + 1, 2, "math")`, rerun — expect `1 tests, 0 failed`.**

- [ ] **Step 9: Check the engine version** — with Summer, `summer_projects_open_local` on this folder, then `summer_get_project_context`. Required: Godot ≥ 4.3 (CompositorEffect + reverse-Z). If older, stop and report.

- [ ] **Step 10: Commit**

```bash
git init
git add -A
git commit -m "chore: scaffold Godot project and headless test harness"
```

---

### Task 2: Shared world math (CPU + shader include)

**Files:**
- Create: `core/world/world_math.gd`, `core/shaders/common/world.gdshaderinc`
- Test: `tests/unit/test_world_math.gd`

- [ ] **Step 1: Write the failing tests**

```gdscript
extends "res://tests/test_case.gd"

const WM := preload("res://core/world/world_math.gd")

func test_hash_is_deterministic_and_in_range() -> void:
	assert_eq(WM.hash2(12, -7), WM.hash2(12, -7), "deterministic")
	for i in 200:
		assert_between(WM.hash2(i * 31 - 3000, i * -17 + 50), 0.0, 1.0, "hash range")

func test_value_noise_is_continuous() -> void:
	var p := Vector2(123.4, -56.7)
	assert_near(WM.value_noise(p), WM.value_noise(p + Vector2(0.001, 0.0)), 0.01, "continuity")

func test_terrain_height_is_bounded() -> void:
	for i in 1000:
		var p := Vector2(i * 37.3 - 15000.0, i * -11.9 + 4000.0)
		assert_between(WM.terrain_height(p), -WM.TERRAIN_AMP, WM.TERRAIN_AMP, "height")

func test_curvature_drop_at_horizon() -> void:
	assert_near(WM.curvature_drop(4600.0), 1.6607, 0.001, "drop at 4.6 km")
	assert_eq(WM.curvature_drop(0.0), 0.0, "no drop at origin")

func test_wind_gust_range_and_travel() -> void:
	var p := Vector2(10.0, 20.0)
	for i in 100:
		assert_between(WM.wind_gust(p + Vector2(i, i * 2), i * 0.37), 0.0, 1.0, "gust range")
	var t := 3.0
	var moved := p + WM.WIND_DIR * WM.GUST_SPEED * t
	assert_near(WM.wind_gust(moved, t), WM.wind_gust(p, 0.0), 1e-5, "gust pattern travels with wind")
```

- [ ] **Step 2: Run — expect FAIL** (`world_math.gd` missing → load error / failures).

- [ ] **Step 3: Implement `core/world/world_math.gd`**

```gdscript
class_name WorldMath
extends RefCounted
## CPU twin of core/shaders/common/world.gdshaderinc. Keep both in sync.

const PLANET_RADIUS := 6371000.0
const TERRAIN_AMP := 1.2
const WIND_DIR := Vector2(0.8, 0.6)
const GUST_SCALE := 38.0
const GUST_SPEED := 6.0

static func hash2(ix: int, iz: int) -> float:
	var h := (ix * 374761393 + iz * 668265263) & 0xFFFFFFFF
	h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF
	h = h ^ (h >> 16)
	return float(h & 0xFFFFFF) / 16777216.0

static func value_noise(p: Vector2) -> float:
	var i := Vector2i(floori(p.x), floori(p.y))
	var f := p - Vector2(i)
	var u := f * f * (Vector2(3.0, 3.0) - 2.0 * f)
	var a := hash2(i.x, i.y)
	var b := hash2(i.x + 1, i.y)
	var c := hash2(i.x, i.y + 1)
	var d := hash2(i.x + 1, i.y + 1)
	return lerpf(lerpf(a, b, u.x), lerpf(c, d, u.x), u.y)

static func terrain_height(xz: Vector2) -> float:
	var n := 0.7 * value_noise(xz / 180.0) + 0.3 * value_noise(xz / 45.0 + Vector2(17.3, 9.1))
	return (n - 0.5) * 2.0 * TERRAIN_AMP

static func curvature_drop(dist: float) -> float:
	return dist * dist / (2.0 * PLANET_RADIUS)

static func wind_gust(xz: Vector2, t: float) -> float:
	var p := (xz - WIND_DIR * GUST_SPEED * t) / GUST_SCALE
	var g := 0.65 * value_noise(p) + 0.35 * value_noise(p * 2.3 + Vector2(5.2, 1.7))
	return clampf((g - 0.3) / 0.5, 0.0, 1.0)
```

- [ ] **Step 4: Implement `core/shaders/common/world.gdshaderinc`** (identical math; uint ops wrap mod 2³² like the masked GDScript)

```glsl
global uniform vec3 player_position;
global uniform float wind_time;

const float PLANET_RADIUS = 6371000.0;
const float TERRAIN_AMP = 1.2;
const vec2 WIND_DIR = vec2(0.8, 0.6);
const float GUST_SCALE = 38.0;
const float GUST_SPEED = 6.0;

float wm_hash2(int ix, int iz) {
	uint h = uint(ix) * 374761393u + uint(iz) * 668265263u;
	h = (h ^ (h >> 13u)) * 1274126177u;
	h = h ^ (h >> 16u);
	return float(h & 16777215u) / 16777216.0;
}

float value_noise(vec2 p) {
	ivec2 i = ivec2(floor(p));
	vec2 f = p - floor(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	float a = wm_hash2(i.x, i.y);
	float b = wm_hash2(i.x + 1, i.y);
	float c = wm_hash2(i.x, i.y + 1);
	float d = wm_hash2(i.x + 1, i.y + 1);
	return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float terrain_height(vec2 xz) {
	float n = 0.7 * value_noise(xz / 180.0) + 0.3 * value_noise(xz / 45.0 + vec2(17.3, 9.1));
	return (n - 0.5) * 2.0 * TERRAIN_AMP;
}

float curvature_drop(float dist) {
	return dist * dist / (2.0 * PLANET_RADIUS);
}

float wind_gust(vec2 xz, float t) {
	vec2 p = (xz - WIND_DIR * GUST_SPEED * t) / GUST_SCALE;
	float g = 0.65 * value_noise(p) + 0.35 * value_noise(p * 2.3 + vec2(5.2, 1.7));
	return clamp((g - 0.3) / 0.5, 0.0, 1.0);
}
```

- [ ] **Step 5: Run tests — expect all PASS.**

- [ ] **Step 6: Commit** — `git add -A && git commit -m "feat: shared world math (noise, terrain, curvature, wind)"`

---

### Task 3: First-person player

**Files:**
- Create: `core/player/player.gd`, `core/player/player.tscn`, `core/liminal_scene.gd` (only the static `wind_time()` for now)
- Test: `tests/unit/test_player.gd`

- [ ] **Step 1: Write the failing tests**

```gdscript
extends "res://tests/test_case.gd"

const Player := preload("res://core/player/player.gd")

func test_forward_input_moves_toward_negative_z() -> void:
	var v := Vector3.ZERO
	for i in 120:
		v = Player.step_velocity(v, Vector2(0, -1), 0.0, 1.4, 6.0, 1.0 / 60.0)
	assert_near(v.z, -1.4, 0.01, "reaches walk speed forward")
	assert_near(v.x, 0.0, 0.001, "no sideways drift")

func test_diagonal_is_not_faster() -> void:
	var v := Vector3.ZERO
	for i in 240:
		v = Player.step_velocity(v, Vector2(1, -1), 0.7, 3.0, 6.0, 1.0 / 60.0)
	assert_near(v.length(), 3.0, 0.01, "diagonal clamped to speed")

func test_bob_is_zero_when_standing() -> void:
	assert_eq(Player.bob_offset(1.3, 0.0, 0.035), 0.0, "no bob at rest")
	assert_between(Player.bob_offset(0.8, 1.0, 0.035), -0.035, 0.035, "bob amplitude")
```

- [ ] **Step 2: Run — expect FAIL.**

- [ ] **Step 3: Implement `core/liminal_scene.gd` (static clock only; extended in Task 4)**

```gdscript
class_name LiminalScene
extends Node3D

static func wind_time() -> float:
	return Time.get_ticks_msec() / 1000.0
```

- [ ] **Step 4: Implement `core/player/player.gd`**

```gdscript
class_name LiminalPlayer
extends Node3D

@export var walk_speed := 1.4
@export var jog_speed := 3.0
@export var eye_height := 1.7
@export var mouse_sensitivity := 0.0022
@export var accel := 6.0
@export var bob_amount := 0.035

@onready var camera: Camera3D = $Camera

var velocity := Vector3.ZERO
var yaw := 0.0
var pitch := 0.0
var bob_phase := 0.0

func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	_snap_to_ground()

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		yaw -= event.relative.x * mouse_sensitivity
		pitch = clampf(pitch - event.relative.y * mouse_sensitivity, -1.45, 1.45)
	elif event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

func _process(delta: float) -> void:
	var input := Vector2(
		float(Input.is_physical_key_pressed(KEY_D)) - float(Input.is_physical_key_pressed(KEY_A)),
		float(Input.is_physical_key_pressed(KEY_S)) - float(Input.is_physical_key_pressed(KEY_W)))
	var speed := jog_speed if Input.is_physical_key_pressed(KEY_SHIFT) else walk_speed
	velocity = step_velocity(velocity, input, yaw, speed, accel, delta)
	position.x += velocity.x * delta
	position.z += velocity.z * delta
	_snap_to_ground()
	var horiz := Vector2(velocity.x, velocity.z).length()
	bob_phase += horiz * delta * 1.8
	rotation = Vector3(0.0, yaw, 0.0)
	camera.rotation = Vector3(pitch, 0.0, 0.0)
	camera.position = Vector3(0.0, eye_height + bob_offset(bob_phase, horiz / jog_speed, bob_amount), 0.0)
	RenderingServer.global_shader_parameter_set("player_position", global_position)

func _snap_to_ground() -> void:
	position.y = WorldMath.terrain_height(Vector2(position.x, position.z))

static func step_velocity(v: Vector3, input: Vector2, yaw_angle: float, speed: float, acceleration: float, delta: float) -> Vector3:
	var dir := Vector3(input.x, 0.0, input.y)
	if dir.length_squared() > 1.0:
		dir = dir.normalized()
	dir = dir.rotated(Vector3.UP, yaw_angle)
	return v.lerp(dir * speed, clampf(acceleration * delta, 0.0, 1.0))

static func bob_offset(phase: float, intensity: float, amount: float) -> float:
	return sin(phase * 2.0) * amount * clampf(intensity, 0.0, 1.0)
```

- [ ] **Step 5: Write `core/player/player.tscn`**

```
[gd_scene format=3]

[ext_resource type="Script" path="res://core/player/player.gd" id="1"]

[node name="Player" type="Node3D"]
script = ExtResource("1")

[node name="Camera" type="Camera3D" parent="."]
fov = 70.0
near = 0.05
far = 40000.0
current = true
```

- [ ] **Step 6: Run tests — expect all PASS.**

- [ ] **Step 7: Commit** — `git commit -am "feat: first-person walker with head bob"` (use `git add -A` first).

---

### Task 4: Base liminal scene + Scene 1 shell (sky, sun, fog, player)

**Files:**
- Modify: `core/liminal_scene.gd`
- Create: `core/liminal_scene.tscn`, `scenes/cumulus_field/cumulus_field.tscn`

- [ ] **Step 1: Replace `core/liminal_scene.gd`**

```gdscript
class_name LiminalScene
extends Node3D
## Base for every liminal scene: fixed sun, wind clock, shared systems.

@export var sun_elevation_deg := 20.0
@export var sun_azimuth_deg := 215.0

@onready var sun: DirectionalLight3D = $Sun

static func wind_time() -> float:
	return Time.get_ticks_msec() / 1000.0

func _ready() -> void:
	sun.rotation = Vector3(deg_to_rad(-sun_elevation_deg), deg_to_rad(sun_azimuth_deg), 0.0)

func _process(_delta: float) -> void:
	RenderingServer.global_shader_parameter_set("wind_time", wind_time())

## Unit vector pointing TOWARD the sun.
func sun_direction() -> Vector3:
	return sun.global_transform.basis.z
```

- [ ] **Step 2: Write `core/liminal_scene.tscn`**

```
[gd_scene format=3]

[ext_resource type="Script" path="res://core/liminal_scene.gd" id="1"]
[ext_resource type="PackedScene" path="res://core/player/player.tscn" id="2"]

[sub_resource type="ProceduralSkyMaterial" id="skymat"]
sky_top_color = Color(0.13, 0.36, 0.62, 1)
sky_horizon_color = Color(0.56, 0.68, 0.78, 1)
ground_bottom_color = Color(0.3, 0.36, 0.2, 1)
ground_horizon_color = Color(0.56, 0.66, 0.72, 1)
sun_angle_max = 20.0

[sub_resource type="Sky" id="sky"]
sky_material = SubResource("skymat")

[sub_resource type="Environment" id="env"]
background_mode = 2
sky = SubResource("sky")
ambient_light_source = 3
tonemap_mode = 3
glow_enabled = true
glow_intensity = 0.6
glow_bloom = 0.08
glow_hdr_threshold = 1.2
fog_enabled = true
fog_light_color = Color(0.62, 0.72, 0.82, 1)
fog_density = 0.00006
fog_aerial_perspective = 0.6
fog_sky_affect = 0.0

[node name="LiminalScene" type="Node3D"]
script = ExtResource("1")

[node name="WorldEnvironment" type="WorldEnvironment" parent="."]
environment = SubResource("env")

[node name="Sun" type="DirectionalLight3D" parent="."]
light_color = Color(1, 0.93, 0.82, 1)
light_energy = 1.3
shadow_enabled = true
directional_shadow_max_distance = 60.0

[node name="Player" parent="." instance=ExtResource("2")]
```

- [ ] **Step 3: Write `scenes/cumulus_field/cumulus_field.tscn`** (inherited scene; later scenes copy this pattern)

```
[gd_scene format=3]

[ext_resource type="PackedScene" path="res://core/liminal_scene.tscn" id="1"]

[node name="CumulusField" instance=ExtResource("1")]
sun_elevation_deg = 20.0
sun_azimuth_deg = 215.0
```

- [ ] **Step 4: Runtime check** — `summer_play`, `summer_screenshot`, `summer_get_debugger_errors`, `summer_stop`.
Expected: blue gradient sky with sun glow, no errors. (No ground yet; the view is all sky.)

- [ ] **Step 5: Commit** — `git add -A && git commit -m "feat: base liminal scene with sky, sun, fog"`

---

### Task 5: Endless terrain

**Files:**
- Create: `rendering/terrain/terrain_mesh_builder.gd`, `rendering/terrain/terrain_system.gd`, `rendering/terrain/terrain.gdshader`
- Modify: `core/liminal_scene.tscn`
- Test: `tests/unit/test_terrain_mesh.gd`

- [ ] **Step 1: Write the failing tests**

```gdscript
extends "res://tests/test_case.gd"

const Builder := preload("res://rendering/terrain/terrain_mesh_builder.gd")

func test_rings_reach_twenty_km() -> void:
	var r := Builder.ring_radii(0.5, 1.045, 172)
	assert_eq(r.size(), 172, "ring count")
	assert_near(r[0], 0.5, 1e-6, "first ring")
	assert_true(r[171] > 20000.0, "last ring beyond 20 km, got %f" % r[171])

func test_mesh_vertex_and_index_counts() -> void:
	var mesh := Builder.build(0.5, 1.045, 10, 16)
	var arrays := mesh.surface_get_arrays(0)
	assert_eq((arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 1 + 10 * 16, "verts")
	assert_eq((arrays[Mesh.ARRAY_INDEX] as PackedInt32Array).size(), 16 * 3 + 9 * 16 * 6, "indices")
```

- [ ] **Step 2: Run — expect FAIL.**

- [ ] **Step 3: Implement `rendering/terrain/terrain_mesh_builder.gd`**

```gdscript
class_name TerrainMeshBuilder
extends RefCounted
## Radial grid centred on the origin; ring spacing grows geometrically.

static func ring_radii(first: float, growth: float, count: int) -> PackedFloat32Array:
	var r := PackedFloat32Array()
	var radius := first
	var step := first
	for i in count:
		r.append(radius)
		step *= growth
		radius += step
	return r

static func build(first: float, growth: float, ring_count: int, segments: int) -> ArrayMesh:
	var radii := ring_radii(first, growth, ring_count)
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	verts.append(Vector3.ZERO)
	normals.append(Vector3.UP)
	for r in radii:
		for s in segments:
			var a := TAU * float(s) / float(segments)
			verts.append(Vector3(cos(a) * r, 0.0, sin(a) * r))
			normals.append(Vector3.UP)
	for s in segments:
		var s1 := (s + 1) % segments
		indices.append_array([0, 1 + s1, 1 + s])
	for ring in ring_count - 1:
		var a0 := 1 + ring * segments
		var b0 := a0 + segments
		for s in segments:
			var s1 := (s + 1) % segments
			indices.append_array([a0 + s, a0 + s1, b0 + s, a0 + s1, b0 + s1, b0 + s])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
```

- [ ] **Step 4: Run tests — expect PASS.**

- [ ] **Step 5: Implement `rendering/terrain/terrain.gdshader`**

```glsl
shader_type spatial;
render_mode cull_disabled;

#include "res://core/shaders/common/world.gdshaderinc"

uniform vec3 grass_dark : source_color = vec3(0.16, 0.24, 0.07);
uniform vec3 grass_light : source_color = vec3(0.42, 0.48, 0.16);
uniform vec3 grass_dry : source_color = vec3(0.55, 0.5, 0.22);

varying vec3 world_pos;

void vertex() {
	vec3 wp = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	float d = length(wp.xz - player_position.xz);
	wp.y = terrain_height(wp.xz) - curvature_drop(d);
	world_pos = wp;
	float e = 0.5;
	float hx = terrain_height(wp.xz + vec2(e, 0.0)) - terrain_height(wp.xz - vec2(e, 0.0));
	float hz = terrain_height(wp.xz + vec2(0.0, e)) - terrain_height(wp.xz - vec2(0.0, e));
	VERTEX = wp - MODEL_MATRIX[3].xyz;
	NORMAL = normalize(vec3(-hx, 2.0 * e, -hz));
}

void fragment() {
	vec2 xz = world_pos.xz;
	float n1 = value_noise(xz / 9.0);
	float n2 = value_noise(xz / 2.3 + 31.0);
	float dry = smoothstep(0.55, 0.85, value_noise(xz / 60.0 + 7.0));
	vec3 col = mix(grass_dark, grass_light, n1 * 0.7 + n2 * 0.3);
	col = mix(col, grass_dry, dry * 0.5);
	col *= 1.0 + 0.15 * wind_gust(xz, wind_time);
	ALBEDO = col;
	ROUGHNESS = 0.95;
	SPECULAR = 0.2;
}
```

- [ ] **Step 6: Implement `rendering/terrain/terrain_system.gd`**

```gdscript
class_name TerrainSystem
extends MeshInstance3D

@export var target: Node3D
@export var snap := 4.0

func _ready() -> void:
	mesh = TerrainMeshBuilder.build(0.5, 1.045, 172, 192)
	var mat := ShaderMaterial.new()
	mat.shader = preload("res://rendering/terrain/terrain.gdshader")
	material_override = mat
	custom_aabb = AABB(Vector3(-25000, -100, -25000), Vector3(50000, 200, 50000))
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

func _process(_delta: float) -> void:
	if target:
		global_position = Vector3(snappedf(target.global_position.x, snap), 0.0, snappedf(target.global_position.z, snap))
```

- [ ] **Step 7: Wire into `core/liminal_scene.tscn`** — add after the existing `ext_resource` lines:

```
[ext_resource type="Script" path="res://rendering/terrain/terrain_system.gd" id="3"]
```

and append at the end of the file:

```
[node name="Terrain" type="MeshInstance3D" parent="."]
script = ExtResource("3")
target = NodePath("../Player")
```

- [ ] **Step 8: Runtime check** — play, screenshot, errors.
Expected: green ground to a straight horizon that fades into blue haze; holding W shows ground moving, no seams or flicker; no shader errors.

- [ ] **Step 9: Commit** — `git add -A && git commit -m "feat: endless curved terrain"`

---

### Task 6: Grass

**Files:**
- Create: `rendering/grass/grass_layout.gd`, `rendering/grass/grass_blade_mesh.gd`, `rendering/grass/grass.gdshader`, `rendering/grass/grass_system.gd`
- Modify: `core/liminal_scene.tscn`
- Test: `tests/unit/test_grass.gd`

- [ ] **Step 1: Write the failing tests**

```gdscript
extends "res://tests/test_case.gd"

const Layout := preload("res://rendering/grass/grass_layout.gd")
const Blade := preload("res://rendering/grass/grass_blade_mesh.gd")

func test_near_layer_tile_count_and_snapping() -> void:
	var o := Layout.tile_origins(Vector2(13.7, -5.2), 8.0, 4, 0)
	assert_eq(o.size(), 64, "8x8 tiles")
	for v in o:
		assert_near(fposmod(v.x, 8.0), 0.0, 1e-4, "x snapped")
		assert_near(fposmod(v.y, 8.0), 0.0, 1e-4, "z snapped")

func test_mid_layer_skips_centre() -> void:
	var o := Layout.tile_origins(Vector2.ZERO, 16.0, 8, 1)
	assert_eq(o.size(), 256 - 4, "16x16 minus 2x2 centre")
	assert_true(not o.has(Vector2(0, 0)), "centre tile skipped")

func test_player_tile_is_covered() -> void:
	var c := Vector2(1003.3, -77.9)
	var o := Layout.tile_origins(c, 8.0, 4, 0)
	var covered := false
	for v in o:
		if c.x >= v.x and c.x < v.x + 8.0 and c.y >= v.y and c.y < v.y + 8.0:
			covered = true
	assert_true(covered, "player inside a near tile")

func test_grid_positions_fill_tile() -> void:
	var p := Layout.grid_positions(8.0, 0.5)
	assert_eq(p.size(), 16 * 16, "count")
	for v in p:
		assert_between(v.x, 0.0, 8.0, "x in tile")
		assert_between(v.y, 0.0, 8.0, "z in tile")

func test_blade_mesh_shape() -> void:
	var m := Blade.build(5, 0.035)
	var a := m.surface_get_arrays(0)
	assert_eq((a[Mesh.ARRAY_VERTEX] as PackedVector3Array).size(), 11, "2 per segment + tip")
	assert_eq((a[Mesh.ARRAY_INDEX] as PackedInt32Array).size(), 4 * 6 + 3, "triangles")
```

- [ ] **Step 2: Run — expect FAIL.**

- [ ] **Step 3: Implement `rendering/grass/grass_layout.gd`**

```gdscript
class_name GrassLayout
extends RefCounted

## World-space XZ min-corners of a (2*half)^2 grid of tiles around `center`,
## skipping the inner (2*skip)^2 tiles when skip > 0.
static func tile_origins(center: Vector2, tile_size: float, half: int, skip: int) -> Array[Vector2]:
	var base := Vector2(floorf(center.x / tile_size), floorf(center.y / tile_size))
	var out: Array[Vector2] = []
	for j in range(-half, half):
		for i in range(-half, half):
			if skip > 0 and i >= -skip and i < skip and j >= -skip and j < skip:
				continue
			out.append((base + Vector2(i, j)) * tile_size)
	return out

## Regular blade roots inside one tile, local coordinates in [0, tile_size).
static func grid_positions(tile_size: float, spacing: float) -> PackedVector2Array:
	var n := maxi(1, int(tile_size / spacing))
	var step := tile_size / float(n)
	var out := PackedVector2Array()
	for j in n:
		for i in n:
			out.append(Vector2((i + 0.5) * step, (j + 0.5) * step))
	return out
```

- [ ] **Step 4: Implement `rendering/grass/grass_blade_mesh.gd`**

```gdscript
class_name GrassBladeMesh
extends RefCounted

## Tapered strip, height 0..1 on Y (scaled in the shader), width on X.
static func build(segments: int, base_width: float) -> ArrayMesh:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	for s in segments:
		var t := float(s) / float(segments)
		var w := base_width * (1.0 - t * 0.85) * 0.5
		verts.append(Vector3(-w, t, 0.0))
		verts.append(Vector3(w, t, 0.0))
		uvs.append(Vector2(0.0, t))
		uvs.append(Vector2(1.0, t))
		normals.append(Vector3.BACK)
		normals.append(Vector3.BACK)
	verts.append(Vector3(0.0, 1.0, 0.0))
	uvs.append(Vector2(0.5, 1.0))
	normals.append(Vector3.BACK)
	for s in segments - 1:
		var a := s * 2
		idx.append_array([a, a + 1, a + 2, a + 1, a + 3, a + 2])
	var last := (segments - 1) * 2
	idx.append_array([last, last + 1, segments * 2])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh
```

- [ ] **Step 5: Run tests — expect PASS.**

- [ ] **Step 6: Implement `rendering/grass/grass.gdshader`** (MultiMesh instance transforms are pure translations, so `MODEL_MATRIX[3]` is the blade root)

```glsl
shader_type spatial;
render_mode cull_disabled;

#include "res://core/shaders/common/world.gdshaderinc"

uniform float spacing = 0.14;
uniform float fade_in_start = -2.0;
uniform float fade_in_end = -1.0;
uniform float fade_out_start = 26.0;
uniform float fade_out_end = 32.0;
uniform float height_min = 0.45;
uniform float height_max = 0.9;
uniform float width_scale = 1.0;
uniform float bend_strength = 0.9;
uniform vec3 base_color : source_color = vec3(0.10, 0.17, 0.04);
uniform vec3 tip_color : source_color = vec3(0.46, 0.55, 0.17);
uniform vec3 dry_tip_color : source_color = vec3(0.66, 0.60, 0.26);

varying float v_t;
varying float v_hue;
varying float v_gust;
varying float v_dry;

void vertex() {
	vec3 root = MODEL_MATRIX[3].xyz;
	int ix = int(floor(root.x * 64.0));
	int iz = int(floor(root.z * 64.0));
	float r1 = wm_hash2(ix, iz);
	float r2 = wm_hash2(ix + 9127, iz - 331);
	float r3 = wm_hash2(ix - 4421, iz + 7719);
	vec2 base_xz = root.xz + (vec2(r1, r2) - 0.5) * spacing;
	float dist = length(base_xz - player_position.xz);
	float fade = smoothstep(fade_in_start, fade_in_end, dist) * (1.0 - smoothstep(fade_out_start, fade_out_end, dist));
	float clump = value_noise(base_xz / 3.0);
	float h = mix(height_min, height_max, r3 * 0.6 + clump * 0.4) * fade;
	float yaw = r1 * 6.2831853;
	vec2 side = vec2(cos(yaw), sin(yaw));
	float t = VERTEX.y;
	float gust = wind_gust(base_xz, wind_time);
	float sway = sin(wind_time * 2.3 + r2 * 6.28 + base_xz.x * 0.3) * 0.12;
	float bend = (0.15 + gust * bend_strength + sway) * t * t;
	vec3 wp;
	wp.xz = base_xz + side * VERTEX.x * width_scale + WIND_DIR * bend * h;
	wp.y = terrain_height(base_xz) - curvature_drop(dist) + t * h * (1.0 - 0.35 * bend * bend);
	VERTEX = wp - root;
	vec3 facing = vec3(-side.y, 0.0, side.x);
	NORMAL = normalize(mix(facing, vec3(0.0, 1.0, 0.0), 0.6));
	v_t = t;
	v_hue = clump * 0.6 + r3 * 0.4;
	v_gust = gust;
	v_dry = smoothstep(0.55, 0.85, value_noise(base_xz / 60.0 + 7.0));
}

void fragment() {
	vec3 tip = mix(tip_color, dry_tip_color, v_dry * 0.6 + v_hue * 0.25);
	vec3 col = mix(base_color, tip, smoothstep(0.0, 1.0, v_t));
	col *= 0.85 + 0.3 * v_hue;
	col *= 1.0 + 0.25 * v_gust * v_t;
	ALBEDO = col;
	ROUGHNESS = 0.6 - 0.25 * v_gust;
	SPECULAR = 0.35;
	BACKLIGHT = vec3(0.35, 0.4, 0.1) * v_t;
	AO = mix(0.35, 1.0, v_t);
	AO_LIGHT_AFFECT = 0.6;
}
```

- [ ] **Step 7: Implement `rendering/grass/grass_system.gd`**

```gdscript
class_name GrassSystem
extends Node3D

@export var target: Node3D
@export_range(0.1, 2.0) var density_scale := 1.0

const NEAR_TILE := 8.0
const NEAR_HALF := 4
const MID_TILE := 16.0
const MID_HALF := 8
const MID_SKIP := 1

var _near: Array[MultiMeshInstance3D] = []
var _mid: Array[MultiMeshInstance3D] = []

func _ready() -> void:
	var near_spacing := 0.14 / sqrt(density_scale)
	var mid_spacing := 0.45 / sqrt(density_scale)
	var near_mat := ShaderMaterial.new()
	near_mat.shader = preload("res://rendering/grass/grass.gdshader")
	near_mat.set_shader_parameter("spacing", near_spacing)
	near_mat.set_shader_parameter("fade_in_start", -2.0)
	near_mat.set_shader_parameter("fade_in_end", -1.0)
	near_mat.set_shader_parameter("fade_out_start", 26.0)
	near_mat.set_shader_parameter("fade_out_end", 32.0)
	var mid_mat := near_mat.duplicate() as ShaderMaterial
	mid_mat.set_shader_parameter("spacing", mid_spacing)
	mid_mat.set_shader_parameter("fade_in_start", 26.0)
	mid_mat.set_shader_parameter("fade_in_end", 32.0)
	mid_mat.set_shader_parameter("fade_out_start", 108.0)
	mid_mat.set_shader_parameter("fade_out_end", 124.0)
	mid_mat.set_shader_parameter("width_scale", 2.6)
	_near = _make_layer(NEAR_TILE, NEAR_HALF, 0, near_spacing, GrassBladeMesh.build(5, 0.035), near_mat)
	_mid = _make_layer(MID_TILE, MID_HALF, MID_SKIP, mid_spacing, GrassBladeMesh.build(3, 0.035), mid_mat)

func _make_layer(tile: float, half: int, skip: int, spacing: float, mesh: Mesh, mat: Material) -> Array[MultiMeshInstance3D]:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	var pts := GrassLayout.grid_positions(tile, spacing)
	mm.instance_count = pts.size()
	for k in pts.size():
		mm.set_instance_transform(k, Transform3D(Basis(), Vector3(pts[k].x, 0.0, pts[k].y)))
	var count := GrassLayout.tile_origins(Vector2.ZERO, tile, half, skip).size()
	var out: Array[MultiMeshInstance3D] = []
	for c in count:
		var inst := MultiMeshInstance3D.new()
		inst.multimesh = mm
		inst.material_override = mat
		inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		inst.extra_cull_margin = 3.0
		add_child(inst)
		out.append(inst)
	return out

func _process(_delta: float) -> void:
	if target == null:
		return
	var c := Vector2(target.global_position.x, target.global_position.z)
	_place(_near, GrassLayout.tile_origins(c, NEAR_TILE, NEAR_HALF, 0))
	_place(_mid, GrassLayout.tile_origins(c, MID_TILE, MID_HALF, MID_SKIP))

func _place(layer: Array[MultiMeshInstance3D], origins: Array[Vector2]) -> void:
	for k in origins.size():
		layer[k].global_position = Vector3(origins[k].x, 0.0, origins[k].y)
```

- [ ] **Step 8: Wire into `core/liminal_scene.tscn`** — add ext_resource and node:

```
[ext_resource type="Script" path="res://rendering/grass/grass_system.gd" id="4"]
```

```
[node name="Grass" type="Node3D" parent="."]
script = ExtResource("4")
target = NodePath("../Player")
```

- [ ] **Step 9: Runtime check** — play, screenshot, errors; also screenshot after holding W for 5 s (`summer_game_input`).
Expected: dense blades near the camera fading into the terrain colour by ~120 m, gust waves rolling across the field, no visible tile seams or bald rings at 26–32 m. If ground and far grass colours differ, tune `grass_dark/grass_light` in `terrain.gdshader` toward the mid-layer tip colour.

- [ ] **Step 10: Commit** — `git add -A && git commit -m "feat: instanced wind-blown grass with two LODs"`

---

### Task 7: Cloud field (CPU placement, drift, packing)

**Files:**
- Create: `rendering/clouds/cloud_field.gd`
- Test: `tests/unit/test_cloud_field.gd`

- [ ] **Step 1: Write the failing tests**

```gdscript
extends "res://tests/test_case.gd"

const CF := preload("res://rendering/clouds/cloud_field.gd")

func _field() -> RefCounted:
	var f = CF.new()
	f.generate(7, 16, Vector2.ZERO)
	return f

func test_generates_requested_towers_in_annulus() -> void:
	var f = _field()
	assert_eq(f.towers.size(), 16, "count")
	for t in f.towers:
		var p: Vector3 = t["pos"]
		assert_between(Vector2(p.x, p.z).length(), 9000.0, 35000.0, "distance")

func test_towers_are_tall_and_sink_below_ground() -> void:
	for t in _field().towers:
		var lo: Vector3 = t["lo"]
		var hi: Vector3 = t["hi"]
		var width := maxf(hi.x - lo.x, hi.z - lo.z)
		assert_true((hi.y - lo.y) / width >= 1.5, "taller than wide")
		var p: Vector3 = t["pos"]
		assert_between(p.y, -600.0, -150.0, "bottom below ground")
		assert_between((t["blobs"] as Array).size(), 6, CF.MAX_BLOBS - 1, "blob count")

func test_pack_layout() -> void:
	var f = _field()
	var data: PackedFloat32Array = f.pack()
	assert_eq(data.size(), CF.MAX_TOWERS * CF.FLOATS_PER_TOWER, "packed size")
	var t: Dictionary = f.towers[0]
	var lo: Vector3 = (t["pos"] as Vector3) + (t["lo"] as Vector3)
	assert_near(data[0], lo.x, 0.01, "lo.x")
	assert_eq(int(data[3]), (t["blobs"] as Array).size(), "blob count in lo.w")

func test_far_tower_wraps_to_opposite_side() -> void:
	var f = _field()
	f.towers[0]["pos"] = Vector3(38000.0, -300.0, 0.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(p.x < 0.0, "moved to opposite side")
	assert_between(Vector2(p.x, p.z).length(), 30000.0, 37000.0, "respawn distance")

func test_close_tower_respawns_far() -> void:
	var f = _field()
	f.towers[0]["pos"] = Vector3(1000.0, -300.0, 500.0)
	f.update(0.0, Vector2.ZERO)
	var p: Vector3 = f.towers[0]["pos"]
	assert_true(Vector2(p.x, p.z).length() > 30000.0, "respawned far away")

func test_drift_moves_with_wind() -> void:
	var f = _field()
	var before: Vector3 = f.towers[3]["pos"]
	f.update(10.0, Vector2.ZERO)
	var after: Vector3 = f.towers[3]["pos"]
	assert_near((after - before).length(), f.wind.length() * 10.0, 0.01, "drift distance")
```

- [ ] **Step 2: Run — expect FAIL.**

- [ ] **Step 3: Implement `rendering/clouds/cloud_field.gd`**

```gdscript
class_name CloudField
extends RefCounted
## Tower = {pos: Vector3 (base centre, world), lo/hi: Vector3 (AABB relative to pos),
##          blobs: Array[Vector4] (xyz relative to pos, w radius)}

const MAX_TOWERS := 20
const MAX_BLOBS := 16
const FLOATS_PER_TOWER := (2 + MAX_BLOBS) * 4

var inner_radius := 9000.0
var outer_radius := 35000.0
var respawn_radius := 36500.0
var wrap_radius := 37000.0
var too_close := 3000.0
var wind := Vector3(4.0, 0.0, 3.0)
var towers: Array[Dictionary] = []

func generate(seed: int, count: int, center: Vector2) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed
	towers.clear()
	for k in mini(count, MAX_TOWERS):
		var ang := rng.randf() * TAU
		var r := sqrt(lerpf(inner_radius * inner_radius, outer_radius * outer_radius, rng.randf()))
		towers.append(_make_tower(rng, Vector2(center.x + cos(ang) * r, center.y + sin(ang) * r)))

func _make_tower(rng: RandomNumberGenerator, at: Vector2) -> Dictionary:
	var hw := rng.randf_range(500.0, 1100.0)
	var height := 2.0 * hw * rng.randf_range(2.2, 3.4)
	var n := rng.randi_range(6, MAX_BLOBS - 1)
	var blobs: Array[Vector4] = []
	var lo := Vector3(INF, 0.0, INF)
	var hi := Vector3(-INF, height, -INF)
	for i in n:
		var t := float(i) / float(n - 1)
		var rad := hw * lerpf(1.0, 0.55, t) * rng.randf_range(0.85, 1.1)
		var spread := hw * 0.35 * (1.0 - 0.5 * t)
		var c := Vector3(rng.randf_range(-spread, spread), lerpf(rad, height - rad, t), rng.randf_range(-spread, spread))
		blobs.append(Vector4(c.x, c.y, c.z, rad))
		lo.x = minf(lo.x, c.x - rad)
		lo.z = minf(lo.z, c.z - rad)
		hi.x = maxf(hi.x, c.x + rad)
		hi.z = maxf(hi.z, c.z + rad)
	return {"pos": Vector3(at.x, rng.randf_range(-600.0, -150.0), at.y), "lo": lo, "hi": hi, "blobs": blobs}

func update(delta: float, center: Vector2) -> void:
	for t in towers:
		var pos: Vector3 = t["pos"] + wind * delta
		var rel := Vector2(pos.x - center.x, pos.z - center.y)
		var d := rel.length()
		if d > wrap_radius or d < too_close:
			var dir := rel.normalized() if d > 0.001 else Vector2.RIGHT
			rel = -dir * respawn_radius
			pos = Vector3(center.x + rel.x, pos.y, center.y + rel.y)
		t["pos"] = pos

func pack() -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(MAX_TOWERS * FLOATS_PER_TOWER)
	out.fill(0.0)
	for k in towers.size():
		var t: Dictionary = towers[k]
		var pos: Vector3 = t["pos"]
		var lo: Vector3 = pos + (t["lo"] as Vector3)
		var hi: Vector3 = pos + (t["hi"] as Vector3)
		var blobs: Array = t["blobs"]
		var o := k * FLOATS_PER_TOWER
		out[o] = lo.x; out[o + 1] = lo.y; out[o + 2] = lo.z; out[o + 3] = float(blobs.size())
		out[o + 4] = hi.x; out[o + 5] = hi.y; out[o + 6] = hi.z; out[o + 7] = float(k)
		for b in blobs.size():
			var bb: Vector4 = blobs[b]
			var bo := o + 8 + b * 4
			out[bo] = pos.x + bb.x; out[bo + 1] = pos.y + bb.y; out[bo + 2] = pos.z + bb.z; out[bo + 3] = bb.w
	return out
```

Note: `respawn_radius` (36.5 km) puts the tower > 36.5 km away: inside `wrap_radius` (no immediate re-wrap) and where the shader's far fade (31–37 km) has it ~invisible, so the jump never pops. The respawn test accepts 30–37 km.

- [ ] **Step 4: Run tests — expect PASS.**

- [ ] **Step 5: Commit** — `git add -A && git commit -m "feat: cumulus tower placement, drift and GPU packing"`

---

### Task 8: Volumetric clouds — full-resolution pipeline

Builds the complete look first (noise, cached sun light, march, composite) at full resolution; Task 9 makes it fast.

**Files:**
- Create: `rendering/clouds/shaders/clouds_params.glsl`, `clouds_common.glsl`, `cloud_noise_bake.glsl`, `cloud_light_bake.glsl`, `cloud_march.glsl`, `cloud_composite.glsl`
- Create: `rendering/clouds/clouds_effect.gd`, `rendering/clouds/cloud_system.gd`
- Modify: `core/liminal_scene.tscn`

- [ ] **Step 1: `rendering/clouds/shaders/clouds_params.glsl`** (shared UBO + camera helpers; include-only file, no `#[compute]` header)

```glsl
layout(set = 0, binding = 0, std140) uniform Params {
	vec4 cam_pos;     // xyz camera, w time (s)
	vec4 cam_right;   // xyz, w tan(half fov x)
	vec4 cam_up;      // xyz, w tan(half fov y)
	vec4 cam_fwd;     // xyz, w frame index
	vec4 prev_pos;    // xyz previous camera, w far fade distance (m)
	vec4 prev_right;  // xyz, w tan x
	vec4 prev_up;     // xyz, w tan y
	vec4 prev_fwd;    // xyz
	vec4 sun_dir;     // xyz toward sun, w tower count
	vec4 sun_color;   // rgb radiance, w density scale
	vec4 amb_bottom;  // rgb, w extinction sigma_t (1/m)
	vec4 amb_top;     // rgb, w haze distance (m)
	vec4 haze_color;  // rgb, w unused
	vec4 wind;        // xyz accumulated wind offset, w shape noise scale (1/m)
	vec4 misc;        // x detail scale, y erosion, z near fade distance, w planet radius
	vec4 sizes;       // xy full res, zw target res
} P;

vec3 ray_dir(vec2 uv) {
	vec2 ndc = uv * 2.0 - 1.0;
	return normalize(P.cam_fwd.xyz + ndc.x * P.cam_right.w * P.cam_right.xyz - ndc.y * P.cam_up.w * P.cam_up.xyz);
}

vec2 prev_uv(vec3 wp) {
	vec3 v = wp - P.prev_pos.xyz;
	float z = dot(v, P.prev_fwd.xyz);
	if (z <= 0.0) return vec2(-1.0);
	vec2 ndc = vec2(dot(v, P.prev_right.xyz) / (z * P.prev_right.w), dot(v, P.prev_up.xyz) / (z * P.prev_up.w));
	return vec2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
}

float ign(vec2 px, float frame) {
	px += 5.588238 * mod(frame, 64.0);
	return fract(52.9829189 * fract(0.06711056 * px.x + 0.00583715 * px.y));
}
```

- [ ] **Step 2: `rendering/clouds/shaders/clouds_common.glsl`** (density, phase, lighting; define `NO_LIGHT_VOLUME` before including to omit binding 4)

```glsl
#include "clouds_params.glsl"

#define MAX_TOWERS 20
#define MAX_BLOBS 16
#define LIGHT_RES 48.0
#define PI 3.14159265

struct Tower { vec4 lo; vec4 hi; vec4 blobs[MAX_BLOBS]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer Towers { Tower towers[]; };
layout(set = 0, binding = 2) uniform sampler3D shape_noise;
layout(set = 0, binding = 3) uniform sampler3D detail_noise;
#ifndef NO_LIGHT_VOLUME
layout(set = 0, binding = 4) uniform sampler3D light_volume;
#endif

float remap(float v, float a, float b, float c, float d) {
	return c + (clamp(v, a, b) - a) / max(b - a, 1e-5) * (d - c);
}

vec2 ray_box(vec3 ro, vec3 inv_rd, vec3 lo, vec3 hi) {
	vec3 t0 = (lo - ro) * inv_rd;
	vec3 t1 = (hi - ro) * inv_rd;
	vec3 tmin = min(t0, t1);
	vec3 tmax = max(t0, t1);
	return vec2(max(max(tmin.x, tmin.y), max(tmin.z, 0.0)), min(min(tmax.x, tmax.y), tmax.z));
}

// Distance along rd to the planet surface below a camera at height h (precision-safe form).
float ray_ground(float h, vec3 rd) {
	float R = P.misc.w;
	if (rd.y >= 0.0) return 1e30;
	float b = (R + h) * rd.y;
	float disc = b * b - h * (2.0 * R + h);
	if (disc < 0.0) return 1e30;
	return -b - sqrt(disc);
}

float tower_fade(int ti) {
	vec2 c = 0.5 * (towers[ti].lo.xz + towers[ti].hi.xz);
	float d = length(c - P.cam_pos.xz);
	float far_d = P.prev_pos.w;
	return smoothstep(P.misc.z * 0.66, P.misc.z, d) * (1.0 - smoothstep(far_d - 6000.0, far_d, d));
}

float tower_field(int ti, vec3 p) {
	int n = int(towers[ti].lo.w);
	float f = 0.0;
	for (int i = 0; i < n; i++) {
		vec4 b = towers[ti].blobs[i];
		vec3 d = p - b.xyz;
		float q = 1.0 - dot(d, d) / (b.w * b.w);
		if (q > 0.0) f += q * q;
	}
	return f;
}

// lod 0 = full detail, lod 1 = shape only (light bake).
float cloud_density(int ti, vec3 p, float lod) {
	float field = tower_field(ti, p);
	if (field <= 0.0) return 0.0;
	vec3 lo = towers[ti].lo.xyz;
	vec3 hi = towers[ti].hi.xyz;
	float h = clamp((p.y - lo.y) / (hi.y - lo.y), 0.0, 1.0);
	field = clamp(field, 0.0, 1.0) * smoothstep(0.0, 0.06, h);
	vec4 sn = textureLod(shape_noise, (p - P.wind.xyz) * P.wind.w, 0.0);
	float shape = sn.r * 0.625 + sn.g * 0.25 + sn.b * 0.125;
	float d = remap(field, 1.0 - shape, 1.0, 0.0, 1.0);
	if (d <= 0.0) return 0.0;
	if (lod < 0.5) {
		vec3 dp = (p - P.wind.xyz * 1.6 + vec3(0.0, P.cam_pos.w * 2.0, 0.0)) * P.misc.x;
		vec4 dn = textureLod(detail_noise, dp, 0.0);
		float detail = dn.r * 0.625 + dn.g * 0.25 + dn.b * 0.125;
		float dmod = mix(detail, 1.0 - detail, clamp(h * 3.0, 0.0, 1.0));
		d = remap(d, dmod * P.misc.y, 1.0, 0.0, 1.0);
	}
	return d * P.sun_color.w;
}

float hg(float c, float g) {
	float g2 = g * g;
	return (1.0 - g2) / (4.0 * PI * pow(1.0 + g2 - 2.0 * g * c, 1.5));
}

float dual_phase(float c, float k) {
	return mix(hg(c, -0.3 * k), hg(c, 0.8 * k), 0.7);
}

#ifndef NO_LIGHT_VOLUME
float sun_optical_depth(int ti, vec3 p) {
	vec3 lo = towers[ti].lo.xyz;
	vec3 hi = towers[ti].hi.xyz;
	vec3 uvw = clamp((p - lo) / (hi - lo), vec3(0.5 / LIGHT_RES), vec3(1.0 - 0.5 / LIGHT_RES));
	uvw.z = (uvw.z + float(ti)) / float(MAX_TOWERS);
	return textureLod(light_volume, uvw, 0.0).r;
}

// Radiance scattered toward the camera per unit scattering at p.
vec3 in_scatter(int ti, vec3 p, float mu, float d) {
	float sigma = P.amb_bottom.w;
	float od = sun_optical_depth(ti, p);
	float sun = 0.0;
	float a = 1.0, b = 1.0, c = 1.0;
	for (int o = 0; o < 3; o++) {          // multiple-scattering octaves
		sun += a * exp(-b * od * sigma) * dual_phase(mu, c);
		a *= 0.5; b *= 0.5; c *= 0.5;
	}
	float powder = 1.0 - exp(-d * sigma * 600.0);
	sun *= mix(powder, 1.0, 0.5 + 0.5 * mu);
	vec3 lo = towers[ti].lo.xyz;
	vec3 hi = towers[ti].hi.xyz;
	float h = clamp((p.y - lo.y) / (hi.y - lo.y), 0.0, 1.0);
	vec3 amb = mix(P.amb_bottom.rgb, P.amb_top.rgb, pow(h, 0.7)) * mix(0.6, 1.0, h);
	return P.sun_color.rgb * sun + amb;
}
#endif
```

- [ ] **Step 3: `rendering/clouds/shaders/cloud_noise_bake.glsl`** (tileable Perlin-Worley + Worley fBm)

```glsl
#[compute]
#version 450

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
layout(rgba8, set = 0, binding = 0) uniform restrict writeonly image3D out_noise;
layout(push_constant, std430) uniform PC { int size; int mode; int seed; int pad; } pc;

vec3 hash33(vec3 p) {
	uvec3 q = uvec3(ivec3(p) + pc.seed * 131) * uvec3(1597334673u, 3812015801u, 2798796415u);
	q = (q.x ^ q.y ^ q.z) * uvec3(1597334673u, 3812015801u, 2798796415u);
	return vec3(q) * (1.0 / 4294967295.0);
}

float worley(vec3 p, float freq) {
	vec3 x = p * freq;
	vec3 i = floor(x);
	vec3 f = fract(x);
	float md = 1.0;
	for (int z = -1; z <= 1; z++)
	for (int y = -1; y <= 1; y++)
	for (int k = -1; k <= 1; k++) {
		vec3 o = vec3(k, y, z);
		vec3 pt = o + hash33(mod(i + o, freq)) - f;
		md = min(md, dot(pt, pt));
	}
	return 1.0 - clamp(sqrt(md), 0.0, 1.0);
}

float worley_fbm(vec3 p, float freq) {
	return worley(p, freq) * 0.625 + worley(p, freq * 2.0) * 0.25 + worley(p, freq * 4.0) * 0.125;
}

float gdot(vec3 i, vec3 o, vec3 f, float freq) {
	return dot(normalize(hash33(mod(i + o, freq)) * 2.0 - 1.0 + 1e-4), f - o);
}

float perlin(vec3 p, float freq) {
	vec3 x = p * freq;
	vec3 i = floor(x);
	vec3 f = fract(x);
	vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
	float a = mix(gdot(i, vec3(0, 0, 0), f, freq), gdot(i, vec3(1, 0, 0), f, freq), u.x);
	float b = mix(gdot(i, vec3(0, 1, 0), f, freq), gdot(i, vec3(1, 1, 0), f, freq), u.x);
	float c = mix(gdot(i, vec3(0, 0, 1), f, freq), gdot(i, vec3(1, 0, 1), f, freq), u.x);
	float d = mix(gdot(i, vec3(0, 1, 1), f, freq), gdot(i, vec3(1, 1, 1), f, freq), u.x);
	return mix(mix(a, b, u.y), mix(c, d, u.y), u.z) * 0.5 + 0.5;
}

float perlin_fbm(vec3 p, float freq) {
	float s = 0.0, a = 0.5, tot = 0.0;
	for (int k = 0; k < 4; k++) { s += a * perlin(p, freq); tot += a; freq *= 2.0; a *= 0.5; }
	return s / tot;
}

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.size)))) return;
	vec3 p = (vec3(id) + 0.5) / float(pc.size);
	vec4 o;
	if (pc.mode == 0) {
		float pf = perlin_fbm(p, 4.0);
		float w = worley_fbm(p, 4.0);
		float pw = clamp((pf - (w - 1.0)) / (2.0 - w), 0.0, 1.0); // remap(pf, w-1, 1, 0, 1)
		o = vec4(pw, worley_fbm(p, 8.0), worley_fbm(p, 16.0), 1.0);
	} else {
		o = vec4(worley_fbm(p, 4.0), worley_fbm(p, 8.0), worley_fbm(p, 16.0), 1.0);
	}
	imageStore(out_noise, id, o);
}
```

- [ ] **Step 4: `rendering/clouds/shaders/cloud_light_bake.glsl`** (per-tower optical depth toward the sun → 3D atlas slice)

```glsl
#[compute]
#version 450

layout(local_size_x = 4, local_size_y = 4, local_size_z = 4) in;
#define NO_LIGHT_VOLUME
#include "clouds_common.glsl"

layout(r16f, set = 1, binding = 0) uniform restrict writeonly image3D out_light;
layout(push_constant, std430) uniform PC { int tower; int res; int pad0; int pad1; } pc;

void main() {
	ivec3 id = ivec3(gl_GlobalInvocationID);
	if (any(greaterThanEqual(id, ivec3(pc.res)))) return;
	vec3 lo = towers[pc.tower].lo.xyz;
	vec3 hi = towers[pc.tower].hi.xyz;
	vec3 p = lo + (vec3(id) + 0.5) / float(pc.res) * (hi - lo);
	vec3 L = P.sun_dir.xyz;
	float len = max(ray_box(p, 1.0 / (L + sign(L) * 1e-6 + vec3(1e-7)), lo, hi).y, 0.0);
	float od = 0.0;
	const int STEPS = 10;
	for (int s = 0; s < STEPS; s++) {
		float a = float(s) / float(STEPS);
		float b = float(s + 1) / float(STEPS);
		float t0 = a * a * len;
		float t1 = b * b * len;
		od += cloud_density(pc.tower, p + L * (0.5 * (t0 + t1)), 1.0) * (t1 - t0);
	}
	imageStore(out_light, id + ivec3(0, 0, pc.tower * pc.res), vec4(od));
}
```

- [ ] **Step 5: `rendering/clouds/shaders/cloud_march.glsl`**

```glsl
#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "clouds_common.glsl"

layout(rgba16f, set = 1, binding = 0) uniform restrict writeonly image2D out_cloud; // rgb inscatter, a transmittance
layout(r32f, set = 1, binding = 1) uniform restrict writeonly image2D out_dist;
layout(push_constant, std430) uniform PC { ivec2 pixel_offset; ivec2 pixel_stride; } pc;

void main() {
	ivec2 id = ivec2(gl_GlobalInvocationID.xy);
	if (any(greaterThanEqual(id, imageSize(out_cloud)))) return;
	ivec2 tpx = id * pc.pixel_stride + pc.pixel_offset;
	vec2 uv = (vec2(tpx) + 0.5) / P.sizes.zw;
	vec3 ro = P.cam_pos.xyz;
	vec3 rd = ray_dir(uv);
	vec3 inv_rd = 1.0 / (rd + vec3(1e-7));
	float t_ground = ray_ground(max(ro.y, 0.5), rd);
	float jitter = ign(vec2(tpx), P.cam_fwd.w);
	float mu = dot(rd, P.sun_dir.xyz);
	float sigma = P.amb_bottom.w;

	vec2 iv[MAX_TOWERS];
	int ids[MAX_TOWERS];
	int n = 0;
	int count = int(P.sun_dir.w);
	for (int i = 0; i < count; i++) {
		vec2 t = ray_box(ro, inv_rd, towers[i].lo.xyz, towers[i].hi.xyz);
		t.y = min(t.y, t_ground);
		if (t.x < t.y) {
			int j = n;
			while (j > 0 && iv[j - 1].x > t.x) { iv[j] = iv[j - 1]; ids[j] = ids[j - 1]; j--; }
			iv[j] = t;
			ids[j] = i;
			n++;
		}
	}

	vec3 scatter = vec3(0.0);
	float trans = 1.0;
	float dist_acc = 0.0;
	float w_acc = 0.0;
	for (int k = 0; k < n && trans > 0.01; k++) {
		int ti = ids[k];
		float fade = tower_fade(ti);
		if (fade <= 0.0) continue;
		float len = iv[k].y - iv[k].x;
		int steps = int(clamp(len / 60.0, 24.0, 96.0));
		float dt = len / float(steps);
		float t = iv[k].x + dt * jitter;
		for (int s = 0; s < steps && trans > 0.01; s++, t += dt) {
			vec3 p = ro + rd * t;
			float d = cloud_density(ti, p, 0.0) * fade;
			if (d > 0.001) {
				float tr = exp(-d * sigma * dt);
				float w = trans * (1.0 - tr);
				scatter += w * in_scatter(ti, p, mu, d);
				dist_acc += t * w;
				w_acc += w;
				trans *= tr;
			}
		}
	}
	float dist = w_acc > 0.0 ? dist_acc / w_acc : 1e6;
	float haze = 1.0 - exp(-dist / P.amb_top.w);
	scatter = mix(scatter, P.haze_color.rgb * (1.0 - trans), haze);
	imageStore(out_cloud, id, vec4(scatter, trans));
	imageStore(out_dist, id, vec4(dist));
}
```

- [ ] **Step 6: `rendering/clouds/shaders/cloud_composite.glsl`** (clouds only over sky pixels; terrain/grass occlude them)

```glsl
#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
layout(rgba16f, set = 0, binding = 0) uniform image2D color_image;
layout(set = 0, binding = 1) uniform sampler2D depth_tex;
layout(set = 0, binding = 2) uniform sampler2D cloud_tex;
layout(push_constant, std430) uniform PC { vec2 size; float sky_depth; float pad; } pc;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	if (px.x >= int(pc.size.x) || px.y >= int(pc.size.y)) return;
	float depth = texelFetch(depth_tex, px, 0).r;
	if (abs(depth - pc.sky_depth) > 1e-6) return;
	vec4 c = textureLod(cloud_tex, (vec2(px) + 0.5) / pc.size, 0.0);
	vec4 scene = imageLoad(color_image, px);
	imageStore(color_image, px, vec4(scene.rgb * c.a + c.rgb, scene.a));
}
```

- [ ] **Step 7: `rendering/clouds/clouds_effect.gd`**

```gdscript
@tool
class_name CloudsEffect
extends CompositorEffect

const MAX_TOWERS := 20
const LIGHT_RES := 48
const SHAPE_RES := 128
const DETAIL_RES := 32
const SHADER_DIR := "res://rendering/clouds/shaders/"

@export var sun_color := Color(1.0, 0.95, 0.86)
@export var sun_intensity := 25.0
@export var density_scale := 1.0
@export var extinction := 0.006
@export var ambient_bottom := Color(0.30, 0.36, 0.48)
@export var ambient_top := Color(0.95, 0.97, 1.0)
@export var haze_color := Color(0.62, 0.72, 0.82)
@export var haze_distance := 60000.0
@export var shape_scale := 1.0 / 2500.0
@export var detail_scale := 1.0 / 300.0
@export var erosion := 0.35
@export var near_fade := 6000.0
@export var far_fade := 37000.0
@export var planet_radius := 6371000.0

# Fed every frame by CloudSystem (main thread).
var sun_direction := Vector3(0.0, 0.34, -0.94)
var tower_data := PackedFloat32Array()
var tower_count := 0
var wind_offset := Vector3.ZERO
var time := 0.0

var rd: RenderingDevice
var _shaders := {}
var _pipelines := {}
var _params_buf: RID
var _towers_buf: RID
var _shape_tex: RID
var _detail_tex: RID
var _light_tex: RID
var _lin_repeat: RID
var _lin_clamp: RID
var _nearest: RID
var _march_tex: RID
var _dist_tex: RID
var _size := Vector2i.ZERO
var _frame := 0
var _bake_tower := 0
var _baked := false
var _prev := {}

func _init() -> void:
	effect_callback_type = EFFECT_CALLBACK_TYPE_POST_TRANSPARENT
	rd = RenderingServer.get_rendering_device()
	RenderingServer.call_on_render_thread(_create_resources)

func _notification(what: int) -> void:
	if what != NOTIFICATION_PREDELETE or rd == null:
		return
	for rid in _owned_rids():
		if rid.is_valid():
			rd.free_rid(rid)
	for s in _shaders.values():
		rd.free_rid(s)

func _owned_rids() -> Array[RID]:
	return [_params_buf, _towers_buf, _shape_tex, _detail_tex, _light_tex, _lin_repeat, _lin_clamp, _nearest, _march_tex, _dist_tex]

# ---------- setup ----------

func _create_resources() -> void:
	for key in ["noise", "light", "march", "composite"]:
		_load_shader(key)
	_params_buf = rd.uniform_buffer_create(256)
	_towers_buf = rd.storage_buffer_create(MAX_TOWERS * 72 * 4)
	_shape_tex = _make_tex3d(SHAPE_RES, SHAPE_RES, SHAPE_RES, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_detail_tex = _make_tex3d(DETAIL_RES, DETAIL_RES, DETAIL_RES, RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM)
	_light_tex = _make_tex3d(LIGHT_RES, LIGHT_RES, LIGHT_RES * MAX_TOWERS, RenderingDevice.DATA_FORMAT_R16_SFLOAT)
	_lin_repeat = _make_sampler(RenderingDevice.SAMPLER_REPEAT_MODE_REPEAT, true)
	_lin_clamp = _make_sampler(RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE, true)
	_nearest = _make_sampler(RenderingDevice.SAMPLER_REPEAT_MODE_CLAMP_TO_EDGE, false)
	_bake_noise()

func _load_shader(key: String) -> void:
	var file: RDShaderFile = load(SHADER_DIR + "cloud_%s.glsl" % key)
	var spirv := file.get_spirv()
	if spirv.compile_error_compute != "":
		push_error("cloud_%s.glsl: %s" % [key, spirv.compile_error_compute])
		return
	var s := rd.shader_create_from_spirv(spirv)
	_shaders[key] = s
	_pipelines[key] = rd.compute_pipeline_create(s)

func _make_tex3d(w: int, h: int, d: int, fmt: int) -> RID:
	var tf := RDTextureFormat.new()
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_3D
	tf.width = w
	tf.height = h
	tf.depth = d
	tf.format = fmt
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return rd.texture_create(tf, RDTextureView.new())

func _make_tex2d(size: Vector2i, fmt: int) -> RID:
	var tf := RDTextureFormat.new()
	tf.texture_type = RenderingDevice.TEXTURE_TYPE_2D
	tf.width = size.x
	tf.height = size.y
	tf.format = fmt
	tf.usage_bits = RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_STORAGE_BIT
	return rd.texture_create(tf, RDTextureView.new())

func _make_sampler(repeat: int, linear: bool) -> RID:
	var ss := RDSamplerState.new()
	var filter := RenderingDevice.SAMPLER_FILTER_LINEAR if linear else RenderingDevice.SAMPLER_FILTER_NEAREST
	ss.min_filter = filter
	ss.mag_filter = filter
	ss.repeat_u = repeat
	ss.repeat_v = repeat
	ss.repeat_w = repeat
	return rd.sampler_create(ss)

# ---------- uniform helpers ----------

func _u(type: int, binding: int, ids: Array[RID]) -> RDUniform:
	var u := RDUniform.new()
	u.uniform_type = type
	u.binding = binding
	for id in ids:
		u.add_id(id)
	return u

func _u_image(binding: int, tex: RID) -> RDUniform:
	return _u(RenderingDevice.UNIFORM_TYPE_IMAGE, binding, [tex])

func _u_sampled(binding: int, sampler: RID, tex: RID) -> RDUniform:
	return _u(RenderingDevice.UNIFORM_TYPE_SAMPLER_WITH_TEXTURE, binding, [sampler, tex])

func _common_uniforms(with_light: bool) -> Array[RDUniform]:
	var u: Array[RDUniform] = [
		_u(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, [_params_buf]),
		_u(RenderingDevice.UNIFORM_TYPE_STORAGE_BUFFER, 1, [_towers_buf]),
		_u_sampled(2, _lin_repeat, _shape_tex),
		_u_sampled(3, _lin_repeat, _detail_tex),
	]
	if with_light:
		u.append(_u_sampled(4, _lin_clamp, _light_tex))
	return u

func _dispatch(key: String, sets: Array, push: PackedByteArray, groups: Vector3i) -> void:
	var cl := rd.compute_list_begin()
	rd.compute_list_bind_compute_pipeline(cl, _pipelines[key])
	for i in sets.size():
		rd.compute_list_bind_uniform_set(cl, sets[i], i)
	rd.compute_list_set_push_constant(cl, push, push.size())
	rd.compute_list_dispatch(cl, groups.x, groups.y, groups.z)
	rd.compute_list_end()

# ---------- resolution policy (Task 9 changes these four) ----------

func _target_size(full: Vector2i) -> Vector2i:
	return full

func _march_size(full: Vector2i) -> Vector2i:
	return full

func _march_offset() -> Vector2i:
	return Vector2i.ZERO

func _march_stride() -> int:
	return 1

# ---------- per frame ----------

func _bake_noise() -> void:
	for job in [[_shape_tex, SHAPE_RES, 0], [_detail_tex, DETAIL_RES, 1]]:
		var set := UniformSetCacheRD.get_cache(_shaders["noise"], 0, [_u_image(0, job[0])])
		var g := ceili(job[1] / 4.0)
		_dispatch("noise", [set], PackedInt32Array([job[1], job[2], 7, 0]).to_byte_array(), Vector3i(g, g, g))

func _render_callback(_type: int, render_data: RenderData) -> void:
	if _pipelines.size() < 4 or tower_count == 0:
		return
	var buffers := render_data.get_render_scene_buffers() as RenderSceneBuffersRD
	var scene := render_data.get_render_scene_data() as RenderSceneDataRD
	if buffers == null or scene == null:
		return
	var size := buffers.get_internal_size()
	if size.x == 0 or size.y == 0:
		return
	rd.capture_timestamp("clouds_begin")
	_ensure_targets(size)
	_upload(scene, size)
	_bake_light()
	_march()
	_composite(buffers, size)
	rd.capture_timestamp("clouds_end")
	_frame += 1

func _ensure_targets(size: Vector2i) -> void:
	if size == _size:
		return
	_size = size
	for rid in [_march_tex, _dist_tex]:
		if rid.is_valid():
			rd.free_rid(rid)
	var ms := _march_size(size)
	_march_tex = _make_tex2d(ms, RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
	_dist_tex = _make_tex2d(ms, RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	_on_resize(size)

func _on_resize(_full: Vector2i) -> void:
	pass

func _sky_depth() -> float:
	return 0.0 if Engine.get_version_info().hex >= 0x040300 else 1.0

func _v4(f: PackedFloat32Array, v: Vector3, w: float) -> void:
	f.append_array([v.x, v.y, v.z, w])

func _c3(c: Color) -> Vector3:
	return Vector3(c.r, c.g, c.b)

func _upload(scene: RenderSceneDataRD, size: Vector2i) -> void:
	var cam := scene.get_cam_transform()
	var proj := scene.get_cam_projection()
	var cur := {
		"pos": cam.origin, "right": cam.basis.x.normalized(), "up": cam.basis.y.normalized(),
		"fwd": -cam.basis.z.normalized(), "tx": 1.0 / proj.x.x, "ty": 1.0 / proj.y.y,
	}
	if _prev.is_empty():
		_prev = cur
	var ts := _target_size(size)
	var f := PackedFloat32Array()
	_v4(f, cur["pos"], time)
	_v4(f, cur["right"], cur["tx"])
	_v4(f, cur["up"], cur["ty"])
	_v4(f, cur["fwd"], float(_frame))
	_v4(f, _prev["pos"], far_fade)
	_v4(f, _prev["right"], _prev["tx"])
	_v4(f, _prev["up"], _prev["ty"])
	_v4(f, _prev["fwd"], 0.0)
	_v4(f, sun_direction.normalized(), float(tower_count))
	_v4(f, _c3(sun_color) * sun_intensity, density_scale)
	_v4(f, _c3(ambient_bottom), extinction)
	_v4(f, _c3(ambient_top), haze_distance)
	_v4(f, _c3(haze_color), 0.0)
	_v4(f, wind_offset, shape_scale)
	f.append_array([detail_scale, erosion, near_fade, planet_radius])
	f.append_array([size.x, size.y, ts.x, ts.y])
	rd.buffer_update(_params_buf, 0, f.size() * 4, f.to_byte_array())
	var td := tower_data
	if td.size() > 0:
		rd.buffer_update(_towers_buf, 0, td.size() * 4, td.to_byte_array())
	_prev = cur

func _bake_light() -> void:
	var todo := tower_count if not _baked else 1
	var set0 := UniformSetCacheRD.get_cache(_shaders["light"], 0, _common_uniforms(false))
	var set1 := UniformSetCacheRD.get_cache(_shaders["light"], 1, [_u_image(0, _light_tex)])
	var g := ceili(LIGHT_RES / 4.0)
	for i in todo:
		_bake_tower = (_bake_tower + 1) % tower_count
		_dispatch("light", [set0, set1], PackedInt32Array([_bake_tower, LIGHT_RES, 0, 0]).to_byte_array(), Vector3i(g, g, g))
	_baked = true

func _march() -> void:
	var set0 := UniformSetCacheRD.get_cache(_shaders["march"], 0, _common_uniforms(true))
	var set1 := UniformSetCacheRD.get_cache(_shaders["march"], 1, [_u_image(0, _march_tex), _u_image(1, _dist_tex)])
	var off := _march_offset()
	var st := _march_stride()
	var ms := _march_size(_size)
	_dispatch("march", [set0, set1], PackedInt32Array([off.x, off.y, st, st]).to_byte_array(), Vector3i(ceili(ms.x / 8.0), ceili(ms.y / 8.0), 1))
	_after_march()

func _after_march() -> void:
	pass

func _composite_source() -> RID:
	return _march_tex

func _composite(buffers: RenderSceneBuffersRD, size: Vector2i) -> void:
	for view in buffers.get_view_count():
		var color := buffers.get_color_layer(view)
		var depth := buffers.get_depth_layer(view)
		var set := UniformSetCacheRD.get_cache(_shaders["composite"], 0, [
			_u_image(0, color), _u_sampled(1, _nearest, depth), _u_sampled(2, _lin_clamp, _composite_source())])
		_dispatch("composite", [set], PackedFloat32Array([size.x, size.y, _sky_depth(), 0.0]).to_byte_array(), Vector3i(ceili(size.x / 8.0), ceili(size.y / 8.0), 1))
```

- [ ] **Step 8: `rendering/clouds/cloud_system.gd`**

```gdscript
class_name CloudSystem
extends Node

@export var target: Node3D
@export var world_environment: WorldEnvironment
@export var sun: DirectionalLight3D
@export var seed := 7
@export var tower_count := 16
@export var effect: CloudsEffect

var field := CloudField.new()
var enabled := true
var _time := 0.0

func _ready() -> void:
	if effect == null:
		effect = CloudsEffect.new()
	var comp := world_environment.compositor
	if comp == null:
		comp = Compositor.new()
		world_environment.compositor = comp
	var effects := comp.compositor_effects
	effects.append(effect)
	comp.compositor_effects = effects
	field.generate(seed, tower_count, _center())

func set_enabled(on: bool) -> void:
	enabled = on
	effect.enabled = on

func _center() -> Vector2:
	return Vector2(target.global_position.x, target.global_position.z)

func _process(delta: float) -> void:
	_time += delta
	field.update(delta, _center())
	effect.tower_data = field.pack()
	effect.tower_count = field.towers.size()
	effect.wind_offset = field.wind * _time
	effect.time = _time
	effect.sun_direction = sun.global_transform.basis.z
```

- [ ] **Step 9: Wire into `core/liminal_scene.tscn`**

```
[ext_resource type="Script" path="res://rendering/clouds/cloud_system.gd" id="5"]
```

```
[node name="Clouds" type="Node" parent="."]
script = ExtResource("5")
target = NodePath("../Player")
world_environment = NodePath("../WorldEnvironment")
sun = NodePath("../Sun")
```

- [ ] **Step 10: Runtime check** — play; `summer_get_console` must show no `cloud_*.glsl` compile errors; screenshot looking at the horizon, then rotate (`summer_game_input` mouse motion) and screenshot again.
Expected: 12–16 tall white towers resting on the horizon, bases hidden by the ground, bright sunlit side, soft translucent edges, bluish-grey lower/inner regions, far ones hazier. FPS will be low (full-res march) — that is fixed in Task 9.
Troubleshooting checklist (fix, re-check, don't move on with any of these):
  - Clouds upside-down or mirrored → negate the `ndc.y` term in `ray_dir` (projection Y convention).
  - Clouds drawn over grass → `sky_depth` wrong for this engine build; log `texelFetch` depth of a sky pixel and set `_sky_depth()` to it.
  - Clouds solid/dark grey → lower `extinction` (0.003) or raise `sun_intensity`; too transparent → raise `extinction`.
  - Flat-bottomed "blobs" with no cauliflower → raise `erosion` (0.5) or lower `detail_scale`.
Compare against reference images 1 and 2 and tune exports in the inspector until the clouds read light and deep.

- [ ] **Step 11: Commit** — `git add -A && git commit -m "feat: raymarched cumulus towers with cached sun lighting"`

---

### Task 9: Clouds performance — half-res checkerboard + temporal reconstruction

**Files:**
- Create: `rendering/clouds/shaders/cloud_reconstruct.glsl`
- Modify: `rendering/clouds/clouds_effect.gd`

- [ ] **Step 1: `rendering/clouds/shaders/cloud_reconstruct.glsl`**

```glsl
#[compute]
#version 450

layout(local_size_x = 8, local_size_y = 8, local_size_z = 1) in;
#include "clouds_params.glsl"

layout(set = 1, binding = 0) uniform sampler2D march_tex;   // quarter res, this frame
layout(set = 1, binding = 1) uniform sampler2D march_dist;
layout(set = 1, binding = 2) uniform sampler2D hist_tex;    // half res, previous frame
layout(set = 1, binding = 3) uniform sampler2D hist_dist;
layout(rgba16f, set = 1, binding = 4) uniform restrict writeonly image2D out_hist;
layout(r32f, set = 1, binding = 5) uniform restrict writeonly image2D out_dist;
layout(push_constant, std430) uniform PC { ivec2 offset; int reset; int pad; } pc;

void main() {
	ivec2 px = ivec2(gl_GlobalInvocationID.xy);
	ivec2 hs = imageSize(out_hist);
	if (any(greaterThanEqual(px, hs))) return;
	ivec2 msz = textureSize(march_tex, 0);
	ivec2 q = min(px / 2, msz - 1);
	vec4 fresh = texelFetch(march_tex, q, 0);
	float dist = texelFetch(march_dist, q, 0).r;
	vec4 result = fresh;
	if (pc.reset == 0 && !all(equal(px % 2, pc.offset))) {
		vec4 mn = vec4(1e9);
		vec4 mx = vec4(-1e9);
		for (int y = -1; y <= 1; y++)
		for (int x = -1; x <= 1; x++) {
			vec4 s = texelFetch(march_tex, clamp(q + ivec2(x, y), ivec2(0), msz - 1), 0);
			mn = min(mn, s);
			mx = max(mx, s);
		}
		vec2 uv = (vec2(px) + 0.5) / vec2(hs);
		vec2 puv = prev_uv(P.cam_pos.xyz + ray_dir(uv) * min(dist, 1e5));
		if (all(greaterThanEqual(puv, vec2(0.0))) && all(lessThanEqual(puv, vec2(1.0)))) {
			result = clamp(textureLod(hist_tex, puv, 0.0), mn, mx);
			dist = textureLod(hist_dist, puv, 0.0).r;
		}
	}
	imageStore(out_hist, px, result);
	imageStore(out_dist, px, vec4(dist));
}
```

- [ ] **Step 2: Load the new shader** — in `_create_resources`, change the key list:

```gdscript
	for key in ["noise", "light", "march", "reconstruct", "composite"]:
```

and in `_render_callback` change the guard to `if _pipelines.size() < 5 or tower_count == 0:`.

- [ ] **Step 3: Replace the resolution-policy block in `clouds_effect.gd`**

```gdscript
const BAYER := [Vector2i(0, 0), Vector2i(1, 1), Vector2i(1, 0), Vector2i(0, 1)]

var _hist: Array[RID] = [RID(), RID()]
var _hist_dist: Array[RID] = [RID(), RID()]
var _reset := true

func _target_size(full: Vector2i) -> Vector2i:
	return (full + Vector2i.ONE) / 2

func _march_size(full: Vector2i) -> Vector2i:
	return (_target_size(full) + Vector2i.ONE) / 2

func _march_offset() -> Vector2i:
	return BAYER[_frame % 4]

func _march_stride() -> int:
	return 2
```

- [ ] **Step 4: Replace `_on_resize`, `_after_march`, `_composite_source`**

```gdscript
func _on_resize(full: Vector2i) -> void:
	for i in 2:
		for rid in [_hist[i], _hist_dist[i]]:
			if rid.is_valid():
				rd.free_rid(rid)
		_hist[i] = _make_tex2d(_target_size(full), RenderingDevice.DATA_FORMAT_R16G16B16A16_SFLOAT)
		_hist_dist[i] = _make_tex2d(_target_size(full), RenderingDevice.DATA_FORMAT_R32_SFLOAT)
	_reset = true

func _after_march() -> void:
	var w := _frame % 2
	var r := 1 - w
	var set0 := UniformSetCacheRD.get_cache(_shaders["reconstruct"], 0, [_u(RenderingDevice.UNIFORM_TYPE_UNIFORM_BUFFER, 0, [_params_buf])])
	var set1 := UniformSetCacheRD.get_cache(_shaders["reconstruct"], 1, [
		_u_sampled(0, _nearest, _march_tex), _u_sampled(1, _nearest, _dist_tex),
		_u_sampled(2, _lin_clamp, _hist[r]), _u_sampled(3, _nearest, _hist_dist[r]),
		_u_image(4, _hist[w]), _u_image(5, _hist_dist[w])])
	var off := _march_offset()
	var ts := _target_size(_size)
	_dispatch("reconstruct", [set0, set1], PackedInt32Array([off.x, off.y, 1 if _reset else 0, 0]).to_byte_array(), Vector3i(ceili(ts.x / 8.0), ceili(ts.y / 8.0), 1))
	_reset = false

func _composite_source() -> RID:
	return _hist[_frame % 2]
```

- [ ] **Step 5: Free history textures** — replace `_owned_rids`:

```gdscript
func _owned_rids() -> Array[RID]:
	return [_params_buf, _towers_buf, _shape_tex, _detail_tex, _light_tex, _lin_repeat, _lin_clamp, _nearest, _march_tex, _dist_tex, _hist[0], _hist[1], _hist_dist[0], _hist_dist[1]]
```

- [ ] **Step 6: Runtime check** — play at 2560×1440, screenshot standing still and while turning the camera.
Expected: identical look to Task 8 (slightly softer), no checkerboard pattern when still, only faint softening (no smearing trails) when turning; FPS much higher. Clouds GPU time is measured in Task 12 — target ≤ 5 ms.

- [ ] **Step 7: Commit** — `git add -A && git commit -m "perf: half-res checkerboard cloud march with temporal reconstruction"`

---

### Task 10: Film grade

**Files:**
- Create: `rendering/post/film_grade.gdshader`
- Modify: `core/liminal_scene.tscn`

- [ ] **Step 1: `rendering/post/film_grade.gdshader`**

```glsl
shader_type canvas_item;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform vec3 lift = vec3(0.06, 0.055, 0.045);
uniform float fade = 0.08;
uniform vec3 warmth = vec3(1.04, 1.0, 0.9);
uniform float saturation = 0.88;
uniform float grain = 0.05;
uniform float vignette = 0.35;
uniform float aberration = 0.6;
uniform float halation = 0.25;

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 c = uv - 0.5;
	float r2 = dot(c, c);
	vec2 off = c * r2 * aberration * 0.01;
	vec3 col;
	col.r = textureLod(screen_tex, uv + off, 0.0).r;
	col.g = textureLod(screen_tex, uv, 0.0).g;
	col.b = textureLod(screen_tex, uv - off, 0.0).b;
	vec3 blur = textureLod(screen_tex, uv, 4.0).rgb;
	col += max(blur - 0.6, vec3(0.0)) * vec3(1.0, 0.45, 0.25) * halation;
	col *= warmth;
	float l = dot(col, vec3(0.299, 0.587, 0.114));
	col = mix(vec3(l), col, saturation);
	col = col * (1.0 - fade) + lift;
	col *= 1.0 - vignette * smoothstep(0.15, 0.5, r2);
	float n = fract(sin(dot(FRAGCOORD.xy + fract(TIME * 13.0) * 100.0, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
	col += n * grain * (1.0 - l * 0.5);
	COLOR = vec4(col, 1.0);
}
```

- [ ] **Step 2: Wire into `core/liminal_scene.tscn`** — add (sub_resources go above the first `[node`):

```
[ext_resource type="Shader" path="res://rendering/post/film_grade.gdshader" id="6"]

[sub_resource type="ShaderMaterial" id="grade_mat"]
shader = ExtResource("6")
```

```
[node name="FilmGrade" type="CanvasLayer" parent="."]
layer = 10

[node name="Grade" type="ColorRect" parent="FilmGrade"]
material = SubResource("grade_mat")
anchors_preset = 15
anchor_right = 1.0
anchor_bottom = 1.0
mouse_filter = 2
```

- [ ] **Step 3: Runtime check** — screenshot next to reference image 1.
Expected: warmer, slightly faded image with soft blacks, fine moving grain, gentle vignette and a faint warm glow on bright cloud edges. Tune `lift/fade/warmth/saturation` until it reads like a film photo without looking muddy.

- [ ] **Step 4: Commit** — `git add -A && git commit -m "feat: film grade post effect"`

---

### Task 11: Ambient audio

**Files:**
- Create: `core/audio/ambience.gd`
- Modify: `core/liminal_scene.tscn`
- Test: `tests/unit/test_ambience.gd`

- [ ] **Step 1: Write the failing test**

```gdscript
extends "res://tests/test_case.gd"

const Amb := preload("res://core/audio/ambience.gd")

func test_levels_rise_with_gust() -> void:
	var calm: Vector2 = Amb.levels_for_gust(0.0)
	var mid: Vector2 = Amb.levels_for_gust(0.5)
	var strong: Vector2 = Amb.levels_for_gust(1.0)
	assert_true(calm.x < mid.x and mid.x < strong.x, "wind rises")
	assert_true(calm.y < mid.y and mid.y < strong.y, "rustle rises")
	assert_true(calm.x > 0.0, "never fully silent")
	assert_true(strong.x <= 1.0 and strong.y <= 1.0, "no clipping gain")
```

- [ ] **Step 2: Run — expect FAIL.**

- [ ] **Step 3: Implement `core/audio/ambience.gd`**

```gdscript
class_name Ambience
extends AudioStreamPlayer
## Procedural wind bed (brown noise) + grass rustle (high-passed noise), driven by gust strength.

@export var target: Node3D

const MIX_RATE := 22050.0

var _pb: AudioStreamGeneratorPlayback
var _rng := RandomNumberGenerator.new()
var _brown := [0.0, 0.0]
var _lp := [0.0, 0.0]
var _gust_target := 0.0
var _gust := 0.0

## x = wind gain, y = rustle gain.
static func levels_for_gust(g: float) -> Vector2:
	return Vector2(0.25 + 0.35 * g, 0.05 + 0.4 * g * g)

func _ready() -> void:
	var gen := AudioStreamGenerator.new()
	gen.mix_rate = MIX_RATE
	gen.buffer_length = 0.15
	stream = gen
	volume_db = -6.0
	play()
	_pb = get_stream_playback()

func _process(_delta: float) -> void:
	if target:
		_gust_target = WorldMath.wind_gust(Vector2(target.global_position.x, target.global_position.z), LiminalScene.wind_time())
	_fill()

func _fill() -> void:
	var frames := _pb.get_frames_available()
	for i in frames:
		_gust = lerpf(_gust, _gust_target, 0.0002)
		var lv := levels_for_gust(_gust)
		var out := Vector2.ZERO
		for ch in 2:
			var white := _rng.randf() * 2.0 - 1.0
			_brown[ch] = (_brown[ch] + 0.02 * white) / 1.02
			_lp[ch] += 0.3 * (white - _lp[ch])
			var s: float = _brown[ch] * 3.5 * lv.x + (white - _lp[ch]) * lv.y * 0.5
			out[ch] = clampf(s, -1.0, 1.0)
		_pb.push_frame(out)
```

- [ ] **Step 4: Run tests — expect PASS.**

- [ ] **Step 5: Wire into `core/liminal_scene.tscn`**

```
[ext_resource type="Script" path="res://core/audio/ambience.gd" id="7"]
```

```
[node name="Ambience" type="AudioStreamPlayer" parent="."]
script = ExtResource("7")
target = NodePath("../Player")
```

- [ ] **Step 6: Runtime check** — play; `summer_get_console` shows no audio underrun warnings. Ask the user to listen: soft constant wind that swells, with a brighter rustle during visible gusts.

- [ ] **Step 7: Commit** — `git add -A && git commit -m "feat: procedural wind and grass ambience"`

---

### Task 12: Debug overlay and GPU timing

**Files:**
- Create: `core/debug/debug_overlay.gd`
- Modify: `core/liminal_scene.tscn`
- Test: `tests/unit/test_debug_overlay.gd`

- [ ] **Step 1: Write the failing test**

```gdscript
extends "res://tests/test_case.gd"

const Dbg := preload("res://core/debug/debug_overlay.gd")

func test_timestamp_delta() -> void:
	var names := PackedStringArray(["frame", "clouds_begin", "x", "clouds_end"])
	var times := PackedInt64Array([0, 1000, 2500, 4250])
	assert_near(Dbg.timestamp_delta_ms(names, times, "clouds_begin", "clouds_end"), 3.25, 1e-6, "delta")
	assert_eq(Dbg.timestamp_delta_ms(names, times, "nope", "clouds_end"), -1.0, "missing name")
```

- [ ] **Step 2: Run — expect FAIL.**

- [ ] **Step 3: Implement `core/debug/debug_overlay.gd`**

```gdscript
class_name DebugOverlay
extends CanvasLayer

@export var grass: Node3D
@export var clouds: CloudSystem

@onready var label: Label = $Label

func _ready() -> void:
	visible = false
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)

func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.physical_keycode:
		KEY_F1:
			visible = not visible
		KEY_F2:
			grass.visible = not grass.visible
		KEY_F3:
			clouds.set_enabled(not clouds.enabled)

func _process(_delta: float) -> void:
	if not visible:
		return
	var vp := get_viewport().get_viewport_rid()
	var size := get_viewport().get_visible_rect().size
	label.text = "FPS %d\nGPU %.2f ms\nCPU %.2f ms\nClouds %.2f ms\nGrass %s (F2)  Clouds %s (F3)\n%dx%d" % [
		Engine.get_frames_per_second(),
		RenderingServer.viewport_get_measured_render_time_gpu(vp),
		RenderingServer.viewport_get_measured_render_time_cpu(vp) + RenderingServer.get_frame_setup_time_cpu(),
		clouds_ms(),
		"on" if grass.visible else "off",
		"on" if clouds.enabled else "off",
		int(size.x), int(size.y)]

static func timestamp_delta_ms(names: PackedStringArray, times_usec: PackedInt64Array, begin: String, end: String) -> float:
	var b := names.find(begin)
	var e := names.find(end)
	if b < 0 or e < 0:
		return -1.0
	return float(times_usec[e] - times_usec[b]) / 1000.0

func clouds_ms() -> float:
	var rd := RenderingServer.get_rendering_device()
	var names := PackedStringArray()
	var times := PackedInt64Array()
	for i in rd.get_captured_timestamps_count():
		names.append(rd.get_captured_timestamp_name(i))
		times.append(rd.get_captured_timestamp_gpu_time(i))
	return timestamp_delta_ms(names, times, "clouds_begin", "clouds_end")
```

- [ ] **Step 4: Run tests — expect PASS.**

- [ ] **Step 5: Wire into `core/liminal_scene.tscn`**

```
[ext_resource type="Script" path="res://core/debug/debug_overlay.gd" id="8"]
```

```
[node name="Debug" type="CanvasLayer" parent="."]
layer = 20
script = ExtResource("8")
grass = NodePath("../Grass")
clouds = NodePath("../Clouds")

[node name="Label" type="Label" parent="Debug"]
offset_left = 16.0
offset_top = 16.0
theme_override_colors/font_color = Color(1, 1, 1, 1)
theme_override_colors/font_outline_color = Color(0, 0, 0, 1)
theme_override_constants/outline_size = 4
```

- [ ] **Step 6: Runtime check** — play, press F1, screenshot. Then F2 (grass off) screenshot, F2 back on, F3 (clouds off) screenshot.
Expected: overlay shows non-negative Clouds ms; GPU ms drops when each system is toggled off. Record: total GPU, clouds ms, grass delta.

- [ ] **Step 7: Commit** — `git add -A && git commit -m "feat: F1 debug overlay with GPU timings and system toggles"`

---

### Task 13: Final verification and tuning pass

**Files:**
- Modify (tuning only): exports on `CloudsEffect` (stored as a sub-resource on the `Clouds` node in `scenes/cumulus_field/cumulus_field.tscn`), `GrassSystem.density_scale`, film grade uniforms.

- [ ] **Step 1: Run all unit tests** — `powershell -File tests/run_tests.ps1` → `0 failed`.

- [ ] **Step 2: Performance at 1440p** — play fullscreen at 2560×1440 (or the largest available; note the actual resolution from the overlay). Record FPS / GPU ms / clouds ms / grass delta. Targets: GPU ≤ 12 ms, clouds ≤ 5 ms, grass ≤ 6 ms. If over budget, in this order: lower `GrassSystem.density_scale` (0.8), raise march step size (`len / 80.0` in `cloud_march.glsl`), cap steps at 64, then enable FSR2 (`rendering/scaling_3d/mode=1`, scale 0.77).

- [ ] **Step 3: Look check** — screenshots from three views: (a) eye level at the horizon, (b) pitched up 25° into a tower, (c) mid-walk. Compare with reference images. Clouds must read light (translucent edges, silver lining toward the sun) and deep (clear darker, cooler lower and inner regions). Save the tuned `CloudsEffect` values into `cumulus_field.tscn` (override the `Clouds` node's `effect` with a sub-resource containing them).

- [ ] **Step 4: Walk test** — hold W+Shift for 3 minutes (`summer_game_input`), screenshot every 30 s. Expected: no seams, no grass popping rings, no jitter, clouds stay put at the horizon and never get closer than ~6 km.

- [ ] **Step 5: Errors** — `summer_get_debugger_errors` and `summer_get_debugger_warnings` are empty.

- [ ] **Step 6: Commit** — `git add -A && git commit -m "chore: tune Cumulus Field for 1440p target"`
