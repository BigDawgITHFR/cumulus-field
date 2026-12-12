#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/rid.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>

#include <vulkan/vulkan.h>

#include <ffx_api.h>
#include <ffx_api_loader.h>
#include <xess/xess_vk.h>

namespace godot {

/// Runs AMD FSR 4.x (FidelityFX API, Vulkan) or Intel XeSS (Vulkan) on Godot's own VkDevice/VkQueue.
///
/// Godot 4.7 exposes no hook into its command buffers, so the bridge records its own VkCommandBuffer
/// and submits it to Godot's main queue from RenderingServer.frame_post_draw (render thread), i.e.
/// right after Godot submitted frame N and before frame N+1 is recorded. Queue submission order then
/// serialises Godot(N) -> upscale(N) -> Godot(N+1); the upscaled image is sampled by the canvas of N+1.
class UpscalerBridge : public RefCounted {
	GDCLASS(UpscalerBridge, RefCounted);

public:
	enum Backend {
		BACKEND_NONE = 0,
		BACKEND_FSR = 1,
		BACKEND_XESS = 2,
	};
	enum Quality {
		QUALITY_NATIVE_AA = 0, // 1.0x
		QUALITY_QUALITY = 1, // 1.5x
	};

	UpscalerBridge();
	~UpscalerBridge() override;

	/// Loads the vendor DLLs (once) and reports what is available. Never fails hard.
	Dictionary probe();
	/// Creates the upscaler context + output/depth/velocity textures. false -> see get_last_error().
	bool create(int p_backend, int p_quality, Vector2i p_display_size, bool p_allow_unsafe);
	/// Waits for in-flight upscales, destroys the context and frees textures.
	void destroy();
	bool is_active() const { return backend != BACKEND_NONE; }

	Vector2i get_render_size() const { return render_size; }
	Vector2i get_display_size() const { return display_size; }
	RID get_output_texture() const { return output_tex; }
	RID get_depth_texture() const { return depth_tex; }
	RID get_velocity_texture() const { return velocity_tex; }
	int get_jitter_phase_count() const;
	/// Sub-pixel jitter (render pixels, in [-0.5, 0.5]) for frame index p_index of the active backend's sequence.
	Vector2 get_jitter(int p_index) const;

	/// RD texture rid of the (tonemapped) colour input for the next frames.
	void set_color_input(RID p_color) { color_tex = p_color; }
	/// Queue the per-frame parameters for the frame that is about to be drawn. Keys:
	/// jitter (Vector2 px), mv_scale (Vector2), near, far, fov_y (radians), dt_ms, reset (bool), sharpness.
	void submit_frame(const Dictionary &p_params);

	String get_backend_name() const;
	String get_backend_version() const { return backend_version; }
	String get_last_error() const { return last_error; }
	Dictionary get_stats() const;
	PackedStringArray get_log() const { return log_lines; }
	void set_debug_view(bool p_enable) { debug_view = p_enable; }
	/// FSR provider to request: "4." (default, ML upscaler) or e.g. "3." for FSR 3.1 (A/B tests).
	void set_fsr_version_prefix(const String &p_prefix) { fsr_version_prefix = p_prefix; }

protected:
	static void _bind_methods();

private:
	struct Slot {
		VkCommandBuffer cmd = VK_NULL_HANDLE;
		VkFence fence = VK_NULL_HANDLE;
		VkQueryPool queries = VK_NULL_HANDLE;
		bool pending = false;
		bool has_timestamps = false;
	};
	static constexpr int SLOT_COUNT = 3;

	struct VkFns {
		PFN_vkGetInstanceProcAddr GetInstanceProcAddr = nullptr;
		PFN_vkGetDeviceProcAddr GetDeviceProcAddr = nullptr;
		PFN_vkGetPhysicalDeviceProperties GetPhysicalDeviceProperties = nullptr;
		PFN_vkEnumerateDeviceExtensionProperties EnumerateDeviceExtensionProperties = nullptr;
		PFN_vkCreateCommandPool CreateCommandPool = nullptr;
		PFN_vkDestroyCommandPool DestroyCommandPool = nullptr;
		PFN_vkAllocateCommandBuffers AllocateCommandBuffers = nullptr;
		PFN_vkBeginCommandBuffer BeginCommandBuffer = nullptr;
		PFN_vkEndCommandBuffer EndCommandBuffer = nullptr;
		PFN_vkResetCommandBuffer ResetCommandBuffer = nullptr;
		PFN_vkCmdPipelineBarrier CmdPipelineBarrier = nullptr;
		PFN_vkCmdResetQueryPool CmdResetQueryPool = nullptr;
		PFN_vkCmdWriteTimestamp CmdWriteTimestamp = nullptr;
		PFN_vkQueueSubmit QueueSubmit = nullptr;
		PFN_vkQueueWaitIdle QueueWaitIdle = nullptr;
		PFN_vkCreateFence CreateFence = nullptr;
		PFN_vkDestroyFence DestroyFence = nullptr;
		PFN_vkWaitForFences WaitForFences = nullptr;
		PFN_vkResetFences ResetFences = nullptr;
		PFN_vkCreateQueryPool CreateQueryPool = nullptr;
		PFN_vkDestroyQueryPool DestroyQueryPool = nullptr;
		PFN_vkGetQueryPoolResults GetQueryPoolResults = nullptr;
	};

	struct XessFns {
		decltype(&xessGetVersion) GetVersion = nullptr;
		decltype(&xessVKGetRequiredInstanceExtensions) GetRequiredInstanceExtensions = nullptr;
		decltype(&xessVKGetRequiredDeviceExtensions) GetRequiredDeviceExtensions = nullptr;
		decltype(&xessVKGetRequiredDeviceFeatures) GetRequiredDeviceFeatures = nullptr;
		decltype(&xessVKCreateContext) CreateContext = nullptr;
		decltype(&xessVKInit) Init = nullptr;
		decltype(&xessVKExecute) Execute = nullptr;
		decltype(&xessDestroyContext) DestroyContext = nullptr;
		decltype(&xessSetVelocityScale) SetVelocityScale = nullptr;
		decltype(&xessSetJitterScale) SetJitterScale = nullptr;
		decltype(&xessGetInputResolution) GetInputResolution = nullptr;
		decltype(&xessSetLoggingCallback) SetLoggingCallback = nullptr;
		decltype(&xessIsOptimalDriver) IsOptimalDriver = nullptr;
	};

	// --- setup helpers
	bool _acquire_device();
	bool _load_fsr();
	bool _load_xess();
	bool _create_vk_objects();
	void _destroy_vk_objects();
	bool _create_textures();
	void _free_textures();
	bool _create_fsr(int p_quality);
	bool _create_xess(int p_quality, bool p_allow_unsafe);
	void _fail(const String &p_msg);
	void _log(const String &p_msg);

	// --- per frame
	void _on_frame_post_draw();
	void _collect_slot(Slot &p_slot);
	bool _record_and_submit(Slot &p_slot);
	void _barrier(VkCommandBuffer p_cmd, VkImage p_image, VkImageLayout p_from, VkImageLayout p_to,
			VkAccessFlags p_src_access, VkAccessFlags p_dst_access, VkPipelineStageFlags p_src_stage, VkPipelineStageFlags p_dst_stage);

	// device
	VkInstance vk_instance = VK_NULL_HANDLE;
	VkPhysicalDevice vk_physical = VK_NULL_HANDLE;
	VkDevice vk_device = VK_NULL_HANDLE;
	VkQueue vk_queue = VK_NULL_HANDLE;
	uint32_t vk_queue_family = 0;
	float timestamp_period_ns = 1.0f;
	VkFns vk;
	VkCommandPool cmd_pool = VK_NULL_HANDLE;
	Slot slots[SLOT_COUNT];
	int slot_index = 0;

	// libraries
	void *ffx_module = nullptr;
	ffxFunctions ffx = {};
	void *xess_module = nullptr;
	XessFns xs;
	bool fsr_loaded = false;
	bool xess_loaded = false;

	// state
	Backend backend = BACKEND_NONE;
	int quality = QUALITY_NATIVE_AA;
	ffxContext fsr_ctx = nullptr;
	xess_context_handle_t xess_ctx = nullptr;
	String backend_version;
	String last_error;
	PackedStringArray log_lines;
	Vector2i render_size;
	Vector2i display_size;
	RID color_tex;
	RID output_tex;
	RID depth_tex;
	RID velocity_tex;
	bool connected = false;
	bool debug_view = false;
	String fsr_version_prefix = "4.";

	// queued frame
	bool frame_queued = false;
	Dictionary frame_params;
	uint64_t frames_dispatched = 0;
	uint64_t frames_skipped = 0;
	uint64_t dispatch_errors = 0;
	double last_gpu_ms = -1.0;
	bool post_draw_on_render_thread = false;
	uint64_t post_draw_thread_id = 0;
	uint64_t main_thread_id = 0;
	int warmup_frames = 0;
};

} // namespace godot

VARIANT_ENUM_CAST(UpscalerBridge::Backend);
VARIANT_ENUM_CAST(UpscalerBridge::Quality);
