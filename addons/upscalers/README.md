# Upscalers (experimental): AMD FSR 4.x and Intel XeSS on Vulkan

A GDExtension (`UpscalerBridge`) plus the `Upscaler` autoload (`res://core/render/upscaler.gd`).
FSR 2.2, the engine's built-in upscaler, stays the default. **F4** cycles
FSR 2.2 → FSR 4 Native AA → FSR 4 Quality → XeSS Native AA → XeSS Quality → Off. **F1** shows the active
mode, the runtime-reported upscaler version, the render size and GPU times. If a mode fails to start, it
logs a warning, falls back to FSR 2.2 and shows the reason in the overlay.

See **Status** at the end for what works on the test machine (RX 7600, Summer 0.8.8 / Godot 4.7.2).

## Design (and why it looks like this)

Godot 4.7's `RenderingDevice` has no way to inject native commands into its own command buffers. It
does expose the raw handles (`get_driver_resource`: VkInstance, VkPhysicalDevice, VkDevice, VkQueue,
the queue family, and the VkImage/VkImageView of any RD texture). So the bridge:

1. Renders the 3D world through a `SubViewport` at render size, using a mirror of the player's
   `Camera3D` (`PROJECTION_FRUSTUM`; the near-plane size is set from the source FOV so the FOV stays the
   same). The sub-pixel jitter comes from the upscaler's own sequence: `ffxQuery` jitter for FSR,
   Halton(2,3) for XeSS. It is applied as `frustum_offset`. The root viewport sets `disable_3d`, so the
   world is drawn only once.
2. `UpscalerCaptureEffect` is a post-transparent `CompositorEffect` (`needs_motion_vectors`). It is
   added to the mirror camera's compositor next to the world's effects, so the clouds are composited
   in 3D and get upscaled too. It copies depth (reverse-Z) and velocity into bridge-owned R32F/RG16F
   textures with an RD compute pass inside Godot's frame.
3. The colour input is the SubViewport texture itself, after Godot's tonemap, glow, fog and clouds,
   sRGB-encoded RGBA8. A 1-px probe `TextureRect` samples it from the root canvas, so Godot's render
   graph leaves it in `SHADER_READ_ONLY_OPTIMAL` at the end of the frame.
4. On `RenderingServer.frame_post_draw`, Godot has already submitted frame N. The bridge then records
   its own `VkCommandBuffer` and submits it to Godot's main `VkQueue`. That command buffer holds:
   barriers into the layouts the upscaler needs, `ffxDispatch` or `xessVKExecute` into a display-size
   RGBA8 RD texture, then barriers back to the layouts Godot's graph expects. The submission order on
   the queue is Godot(N) → upscale(N) → Godot(N+1).
5. A full-screen `TextureRect` with a `Texture2DRD` shows the output on canvas layer 5. The film grade
   (layer 10) and the debug overlay (layer 20) draw on top.

**Latency:** the upscaled frame N is shown by the canvas pass of frame N+1, which is one extra frame of
latency compared with the built-in modes.

**Threading:** `frame_post_draw` is emitted on the render thread. The project uses the default
thread model, so that is also the main thread; `get_stats().post_draw_on_render_thread` checks this at
runtime. Vulkan requires external synchronisation of a `VkQueue`. In this build Godot submits only
from that same thread (checked with `VK_LAYER_LUNARG_api_dump`), so our submit cannot race Godot's.
Do not use the separate-render-thread model with this plugin.

## Vulkan requirements vs what Godot enables

Godot creates the `VkDevice` itself. The plugin never patches the engine, so any extension or feature
a vendor library needs must already be enabled. Godot 4.7.2 enables exactly these 20 device extensions
(captured with the api_dump layer and listed in `upscaler_bridge.cpp`):
16bit_storage, acceleration_structure, buffer_device_address, create_renderpass2,
deferred_host_operations, depth_stencil_resolve, driver_properties, fragment_shading_rate,
image_format_list, maintenance2, multiview, ray_tracing_pipeline, shader_float16_int8,
storage_buffer_storage_class, swapchain, synchronization2 (feature bit not enabled),
vulkan_memory_model, EXT_device_fault, EXT_pipeline_creation_cache_control, EXT_subgroup_size_control
(feature struct not chained). The instance is created with apiVersion 1.2.

* **XeSS (SDK 3.0.2)** needs `VK_EXT_mutable_descriptor_type` + `mutableDescriptorType`, which Godot
  does not enable. `create()` refuses XeSS for that reason; this is a blocker. Setting
  `Upscaler.allow_unsafe_xess = true` tries anyway, which is undefined behaviour and for experiments
  only. To unblock it, the engine has to add the extension and feature to its device-creation chain.
* **FSR 4.x** (`amd_fidelityfx_upscaler_vk.dll`) checks the device for `VK_KHR_cooperative_matrix`,
  `VK_EXT_shader_float8`, `VK_EXT_subgroup_size_control` and `VK_KHR_shader_float16_int8`, but only
  as *supported* by the GPU, not as *enabled* on Godot's device. On RDNA3 it runs its INT8 model, and
  the validation layer shows it uses features Godot never enabled (see Status). It works on the AMD
  driver, but per the Vulkan spec it is undefined behaviour.

## Building

Needs VS 2022+ Build Tools (MSVC, CMake, Ninja), the Vulkan SDK headers and a godot-cpp checkout.
Python is used by godot-cpp's generator.

```powershell
git clone https://github.com/godotengine/godot-cpp C:\src\godot-cpp
powershell -ExecutionPolicy Bypass -File addons/upscalers/build.ps1 -GodotCpp C:\src\godot-cpp `
    -FfxSdk <FidelityFX-SDK-2.4.0 root> -XessSdk <XeSS_SDK_3.0.2 root>
```

The script first dumps `extension_api.json` and `gdextension_interface.json` from the engine exe it
is given (`-Godot`, default `$env:GODOT` or the Summer install), so godot-cpp is generated against the
exact API of the running engine. Vulkan entry points are resolved at runtime from Godot's own
instance and device, so the plugin never links `vulkan-1.lib`. The vendor DLLs are loaded with
`LoadLibrary` from this `bin/` folder. If they are missing, the custom modes simply fail and fall back.

## Redistributed files (`bin/`)

| File | Source | License |
|---|---|---|
| `amd_fidelityfx_loader_vk.dll`, `amd_fidelityfx_upscaler_vk.dll` | AMD FSR SDK v2.4.0 (`Kits/FidelityFX/signedbin`, signed, unmodified), github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK | `LICENSE.amd_fidelityfx.md` |
| `libxess.dll` (**not committed**, 78 MB and blocked anyway; `build.ps1 -XessSdk` copies it in) | Intel XeSS SDK 3.0.2, github.com/intel/xess | `LICENSE.intel_xess.txt`, `third-party-programs.intel_xess.txt` |
| `upscalers.windows.x86_64.dll` | built from `src/` | project |

`thirdparty/` holds only the C headers needed to compile (FidelityFX API: MIT; XeSS headers: Intel
license), with their license files.

## Known limits

* One extra frame of latency (see the design section).
* The colour input is LDR (post-tonemap, sRGB), so the upscaler never sees HDR. Godot's glow is
  applied before upscaling.
* Grass wind is animated in the vertex shader. Godot does not write motion vectors for that, so the
  upscaler sees the motion only as a change in shading.
* The renderer must be Forward+ on Vulkan, Windows x86_64 only, with a single view (no XR).
* Resizing the window rebuilds the context, and that resets the history.
* The upscaler leaves output alpha undefined (FSR writes 0), so the output rect draws with an
  opaque canvas shader (`shaders/opaque_output.gdshader`).

## Debug / bench flags

Pass these after `--` on the command line (`Summer.exe --path <project> -- --upscaler=fsr4_native_aa`):

| Flag | Effect |
|---|---|
| `--upscaler=<mode>` | start in a mode (`fsr2_2`, `fsr4_native_aa`, `fsr4_quality`, `xess_native_aa`, `xess_quality`, `off`) |
| `--upscaler-bench=<dir>` | run `core/render/upscaler_bench.gd`: fixed view (yaw 3.75, pitch -0.1), wind frozen, per mode 120 settle + 240 measured frames, then screenshots, a 2x zoom crop, a mid-turn frame and `aa2_results.json` in `<dir>`, then quit |
| `--upscaler-bench-modes=a,b` | modes for the bench |
| `--upscaler-fsr-version=3.` | request another FSR provider (A/B against FSR 3.1) |
| `--upscaler-debug-view` | FSR debug visualisation |
| `--upscaler-mv=x,y`, `--upscaler-jitter=x,y`, `--upscaler-lag=n` | sign/timing experiments for motion vectors and jitter |

## Status (RX 7600, Adrenalin driver, Summer 0.8.8 / Godot 4.7.2, 2026-12-12)

* **FSR 4:** works. The runtime offers [4.1.2, 3.1.6, 2.3.4]. The context is created with an explicit
  4.1.2 override, and `ffxQueryGetProviderVersion` confirms 4.1.2 at runtime (no silent fallback to 3.1).
  Render size at 2560x1440: 2560x1440 (Native AA), 1706x960 (Quality).
* **Motion vectors:** Godot's velocity buffer holds (previous - current) in UV, jitter included
  (measured with a static camera: velocity x size == -(jitter delta)). So the scale is +render size
  with `MOTION_VECTORS_JITTER_CANCELLATION`. The opposite sign looks plausible in a still image but
  breaks the history (shimmer score about 10 instead of 0.35).
* **XeSS:** blocked. Godot does not enable `VK_EXT_mutable_descriptor_type` / `mutableDescriptorType`.
  The modes fall back to FSR 2.2 with that reason in the F1 overlay.
* **Validation layer (Khronos, SDK 1.4.363) with FSR 4.1.2:** the following are reported and are not
  present in the FSR 2.2 / Off baseline:
  * pipelines with a required subgroup size while `subgroupSizeControl` is not enabled;
  * SPIR-V that uses `SPV_KHR_integer_dot_product` / `DotProduct*` without `shaderIntegerDotProduct`;
  * `SPV_KHR_compute_shader_derivatives` without the extension (the FSR 3.1.6 provider does this too);
  * `PARTIALLY_BOUND` descriptor bindings without `descriptorBindingPartiallyBound`;
  * `OpImageWrite` with fewer components than the view format.

  Our own pass is clean (an sRGB view on the UNORM output image was fixed with shareable formats).
  To make FSR 4 spec-valid, Godot's `vkCreateDevice` would have to enable these features. Until then,
  treat FSR 4 here as experimental.
* **Cost (fullscreen 2560x1440, vsync off, wind frozen; CPU frame time = mean delta over 240 frames;
  GPU = Godot's viewport GPU time plus our own timestamp queries around the upscale command buffer):**

  | Mode | frame ms | 3D GPU ms | upscale GPU ms | static shimmer* |
  |---|---|---|---|---|
  | FSR 2.2 (default) | 10.3 | 10.0 (incl. FSR 2.2) | - | 0.42 |
  | FSR 4 Native AA | 16.9 | 8.4 | 7.7 | 0.22 |
  | FSR 4 Quality | 13.8 | 5.6 | 7.5 | 0.23 |
  | Off | 8.3 | 8.0 | - | 0 (aliased) |

  \*Mean absolute 8-bit difference of a grass crop between consecutive static frames, averaged over
  12 pairs, with the film grade hidden. It measures temporal noise/shimmer, not sharpness.
