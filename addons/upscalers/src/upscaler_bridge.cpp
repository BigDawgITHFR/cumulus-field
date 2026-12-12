#include "upscaler_bridge.h"

#include <godot_cpp/classes/os.hpp>
#include <godot_cpp/classes/rd_texture_format.hpp>
#include <godot_cpp/classes/rd_texture_view.hpp>
#include <godot_cpp/classes/rendering_device.hpp>
#include <godot_cpp/classes/rendering_server.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/callable_method_pointer.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <ffx_upscale.h>
#include <vk/ffx_api_vk.h>

#include <cmath>
#include <cstring>
#include <string>
#include <vector>

using namespace godot;

namespace {

// Device extensions Godot 4.7.2 (Summer 0.8.8) enables in vkCreateDevice on this RX 7600, captured with
// VK_LAYER_LUNARG_api_dump. There is no Vulkan query for "enabled" extensions on a VkDevice, so a
// requirement that is not in this list is treated as NOT enabled. Feature structs chained by Godot:
// Vulkan11Features (16-bit storage, multiview), ray tracing pipeline, acceleration structure, device fault,
// pipeline creation cache control, fragment shading rate, vulkan memory model, buffer device address,
// shader float16/int8. NOT chained: Vulkan12/13 features, subgroup size control, synchronization2,
// descriptor indexing, mutable descriptor type, cooperative matrix, integer dot product.
const char *const kGodotEnabledDeviceExtensions[] = {
	"VK_KHR_16bit_storage", "VK_KHR_acceleration_structure", "VK_KHR_buffer_device_address",
	"VK_KHR_create_renderpass2", "VK_KHR_deferred_host_operations", "VK_KHR_depth_stencil_resolve",
	"VK_KHR_driver_properties", "VK_KHR_fragment_shading_rate", "VK_KHR_image_format_list",
	"VK_KHR_maintenance2", "VK_KHR_multiview", "VK_KHR_ray_tracing_pipeline", "VK_KHR_shader_float16_int8",
	"VK_KHR_storage_buffer_storage_class", "VK_KHR_swapchain", "VK_KHR_synchronization2",
	"VK_KHR_vulkan_memory_model", "VK_EXT_device_fault", "VK_EXT_pipeline_creation_cache_control",
	"VK_EXT_subgroup_size_control",
};

// Extensions the FSR4 runtime / XeSS look for (strings found in the vendor DLLs + XeSS docs).
const char *const kInterestingExtensions[] = {
	"VK_KHR_cooperative_matrix", "VK_EXT_shader_float8", "VK_KHR_shader_integer_dot_product",
	"VK_EXT_subgroup_size_control", "VK_KHR_shader_float16_int8", "VK_EXT_mutable_descriptor_type",
	"VK_EXT_scalar_block_layout", "VK_EXT_descriptor_indexing", "VK_KHR_synchronization2",
};

bool godot_enables(const char *p_ext) {
	for (const char *e : kGodotEnabledDeviceExtensions) {
		if (std::strcmp(e, p_ext) == 0) {
			return true;
		}
	}
	return false;
}

UpscalerBridge *g_log_target = nullptr; // vendor callbacks are plain C function pointers

String wide_to_string(const wchar_t *p_msg) {
	if (!p_msg) {
		return String();
	}
	return String(p_msg);
}

void ffx_message_cb(uint32_t p_type, const wchar_t *p_message) {
	String msg = String("[FFX ") + (p_type == FFX_API_MESSAGE_TYPE_ERROR ? "error" : "warning") + "] " + wide_to_string(p_message);
	UtilityFunctions::print_verbose(msg);
	if (p_type == FFX_API_MESSAGE_TYPE_ERROR) {
		UtilityFunctions::push_warning(msg);
	}
}

void xess_log_cb(const char *p_message, xess_logging_level_t p_level) {
	if (p_level >= XESS_LOGGING_LEVEL_WARNING) {
		UtilityFunctions::push_warning(String("[XeSS] ") + String::utf8(p_message));
	} else {
		UtilityFunctions::print_verbose(String("[XeSS] ") + String::utf8(p_message));
	}
}

std::wstring module_dir() {
	HMODULE self = nullptr;
	GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
			reinterpret_cast<LPCWSTR>(&module_dir), &self);
	wchar_t path[MAX_PATH] = {};
	GetModuleFileNameW(self, path, MAX_PATH);
	std::wstring p(path);
	size_t slash = p.find_last_of(L"\\/");
	return slash == std::wstring::npos ? std::wstring() : p.substr(0, slash + 1);
}

HMODULE load_next_to_us(const wchar_t *p_name) {
	std::wstring full = module_dir() + p_name;
	if (GetFileAttributesW(full.c_str()) == INVALID_FILE_ATTRIBUTES) {
		return nullptr;
	}
	return LoadLibraryExW(full.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
}

uint32_t ffx_format_for(RenderingDevice::DataFormat p_fmt) {
	switch (p_fmt) {
		case RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM:
			return FFX_API_SURFACE_FORMAT_R8G8B8A8_UNORM;
		case RenderingDevice::DATA_FORMAT_R8G8B8A8_SRGB:
			return FFX_API_SURFACE_FORMAT_R8G8B8A8_SRGB;
		case RenderingDevice::DATA_FORMAT_B8G8R8A8_UNORM:
			return FFX_API_SURFACE_FORMAT_B8G8R8A8_UNORM;
		case RenderingDevice::DATA_FORMAT_A2B10G10R10_UNORM_PACK32:
			return FFX_API_SURFACE_FORMAT_R10G10B10A2_UNORM;
		case RenderingDevice::DATA_FORMAT_R16G16B16A16_SFLOAT:
			return FFX_API_SURFACE_FORMAT_R16G16B16A16_FLOAT;
		case RenderingDevice::DATA_FORMAT_R16G16_SFLOAT:
			return FFX_API_SURFACE_FORMAT_R16G16_FLOAT;
		case RenderingDevice::DATA_FORMAT_R32_SFLOAT:
			return FFX_API_SURFACE_FORMAT_R32_FLOAT;
		default:
			return FFX_API_SURFACE_FORMAT_UNKNOWN;
	}
}

FfxApiResource ffx_tex(VkImage p_image, uint32_t p_format, Vector2i p_size, bool p_uav) {
	FfxApiResource r = {};
	r.resource = reinterpret_cast<void *>(p_image);
	r.description.type = FFX_API_RESOURCE_TYPE_TEXTURE2D;
	r.description.format = p_format;
	r.description.width = uint32_t(p_size.x);
	r.description.height = uint32_t(p_size.y);
	r.description.depth = 1;
	r.description.mipCount = 1;
	r.description.flags = FFX_API_RESOURCE_FLAGS_NONE;
	r.description.usage = p_uav ? FFX_API_RESOURCE_USAGE_UAV : FFX_API_RESOURCE_USAGE_READ_ONLY;
	r.state = p_uav ? FFX_API_RESOURCE_STATE_UNORDERED_ACCESS : FFX_API_RESOURCE_STATE_COMPUTE_READ;
	return r;
}

float halton(int p_index, int p_base) {
	float f = 1.0f, r = 0.0f;
	int i = p_index;
	while (i > 0) {
		f /= float(p_base);
		r += f * float(i % p_base);
		i /= p_base;
	}
	return r;
}

RenderingDevice *rd() {
	RenderingServer *rs = RenderingServer::get_singleton();
	return rs ? rs->get_rendering_device() : nullptr;
}

} // namespace

UpscalerBridge::UpscalerBridge() {
	main_thread_id = OS::get_singleton() ? OS::get_singleton()->get_main_thread_id() : 0;
}

UpscalerBridge::~UpscalerBridge() {
	destroy();
	if (g_log_target == this) {
		g_log_target = nullptr;
	}
}

void UpscalerBridge::_log(const String &p_msg) {
	log_lines.push_back(p_msg);
	UtilityFunctions::print(String("[Upscaler] ") + p_msg);
}

void UpscalerBridge::_fail(const String &p_msg) {
	last_error = p_msg;
	log_lines.push_back(String("ERROR: ") + p_msg);
	UtilityFunctions::push_warning(String("[Upscaler] ") + p_msg);
}

// ---------------------------------------------------------------------------------------------- setup

bool UpscalerBridge::_acquire_device() {
	if (vk_device != VK_NULL_HANDLE) {
		return true;
	}
	RenderingDevice *device = rd();
	if (!device) {
		_fail("No RenderingDevice (headless or Compatibility renderer).");
		return false;
	}
	vk_instance = reinterpret_cast<VkInstance>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TOPMOST_OBJECT, RID(), 0));
	vk_physical = reinterpret_cast<VkPhysicalDevice>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_PHYSICAL_DEVICE, RID(), 0));
	vk_device = reinterpret_cast<VkDevice>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_LOGICAL_DEVICE, RID(), 0));
	vk_queue = reinterpret_cast<VkQueue>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_COMMAND_QUEUE, RID(), 0));
	vk_queue_family = uint32_t(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_QUEUE_FAMILY, RID(), 0));
	if (!vk_instance || !vk_physical || !vk_device || !vk_queue) {
		_fail("RenderingDevice did not return Vulkan handles (not running on Vulkan?).");
		vk_device = VK_NULL_HANDLE;
		return false;
	}
	HMODULE loader = GetModuleHandleW(L"vulkan-1.dll");
	if (!loader) {
		_fail("vulkan-1.dll is not loaded in this process.");
		vk_device = VK_NULL_HANDLE;
		return false;
	}
	vk.GetInstanceProcAddr = reinterpret_cast<PFN_vkGetInstanceProcAddr>(GetProcAddress(loader, "vkGetInstanceProcAddr"));
#define VK_I(name) vk.name = reinterpret_cast<PFN_vk##name>(vk.GetInstanceProcAddr(vk_instance, "vk" #name))
#define VK_D(name) vk.name = reinterpret_cast<PFN_vk##name>(vk.GetDeviceProcAddr(vk_device, "vk" #name))
	VK_I(GetDeviceProcAddr);
	VK_I(GetPhysicalDeviceProperties);
	VK_I(EnumerateDeviceExtensionProperties);
	VK_D(CreateCommandPool);
	VK_D(DestroyCommandPool);
	VK_D(AllocateCommandBuffers);
	VK_D(BeginCommandBuffer);
	VK_D(EndCommandBuffer);
	VK_D(ResetCommandBuffer);
	VK_D(CmdPipelineBarrier);
	VK_D(CmdResetQueryPool);
	VK_D(CmdWriteTimestamp);
	VK_D(QueueSubmit);
	VK_D(QueueWaitIdle);
	VK_D(CreateFence);
	VK_D(DestroyFence);
	VK_D(WaitForFences);
	VK_D(ResetFences);
	VK_D(CreateQueryPool);
	VK_D(DestroyQueryPool);
	VK_D(GetQueryPoolResults);
#undef VK_I
#undef VK_D
	if (!vk.GetDeviceProcAddr || !vk.QueueSubmit || !vk.CmdPipelineBarrier || !vk.CreateFence) {
		_fail("Failed to resolve Vulkan entry points.");
		vk_device = VK_NULL_HANDLE;
		return false;
	}
	VkPhysicalDeviceProperties props = {};
	vk.GetPhysicalDeviceProperties(vk_physical, &props);
	timestamp_period_ns = props.limits.timestampPeriod;
	return true;
}

bool UpscalerBridge::_load_fsr() {
	if (fsr_loaded) {
		return true;
	}
	if (!ffx_module) {
		ffx_module = load_next_to_us(L"amd_fidelityfx_loader_vk.dll");
	}
	if (!ffx_module) {
		return false;
	}
	ffxLoadFunctions(&ffx, ffx_module);
	fsr_loaded = ffx.CreateContext && ffx.DestroyContext && ffx.Dispatch && ffx.Query && ffx.Configure;
	return fsr_loaded;
}

bool UpscalerBridge::_load_xess() {
	if (xess_loaded) {
		return true;
	}
	if (!xess_module) {
		xess_module = load_next_to_us(L"libxess.dll");
	}
	if (!xess_module) {
		return false;
	}
	HMODULE m = static_cast<HMODULE>(xess_module);
#define XS(field, sym) xs.field = reinterpret_cast<decltype(xs.field)>(GetProcAddress(m, #sym))
	XS(GetVersion, xessGetVersion);
	XS(GetRequiredInstanceExtensions, xessVKGetRequiredInstanceExtensions);
	XS(GetRequiredDeviceExtensions, xessVKGetRequiredDeviceExtensions);
	XS(GetRequiredDeviceFeatures, xessVKGetRequiredDeviceFeatures);
	XS(CreateContext, xessVKCreateContext);
	XS(Init, xessVKInit);
	XS(Execute, xessVKExecute);
	XS(DestroyContext, xessDestroyContext);
	XS(SetVelocityScale, xessSetVelocityScale);
	XS(SetJitterScale, xessSetJitterScale);
	XS(GetInputResolution, xessGetInputResolution);
	XS(SetLoggingCallback, xessSetLoggingCallback);
	XS(IsOptimalDriver, xessIsOptimalDriver);
#undef XS
	xess_loaded = xs.GetVersion && xs.CreateContext && xs.Init && xs.Execute && xs.DestroyContext && xs.GetRequiredDeviceExtensions;
	return xess_loaded;
}

Dictionary UpscalerBridge::probe() {
	Dictionary d;
	d["vulkan"] = _acquire_device();
	d["fsr_loader"] = _load_fsr();
	d["xess_library"] = _load_xess();
	if (vk_device == VK_NULL_HANDLE) {
		d["error"] = last_error;
		return d;
	}
	// Extension support (GPU) vs enabled (Godot's VkDevice).
	uint32_t count = 0;
	vk.EnumerateDeviceExtensionProperties(vk_physical, nullptr, &count, nullptr);
	std::vector<VkExtensionProperties> exts(count);
	vk.EnumerateDeviceExtensionProperties(vk_physical, nullptr, &count, exts.data());
	Dictionary ext_status;
	for (const char *name : kInterestingExtensions) {
		bool supported = false;
		for (const VkExtensionProperties &e : exts) {
			if (std::strcmp(e.extensionName, name) == 0) {
				supported = true;
			}
		}
		ext_status[String(name)] = String(supported ? "supported" : "unsupported") + (godot_enables(name) ? "+enabled" : "");
	}
	d["device_extensions"] = ext_status;

	if (fsr_loaded) {
		VkDeviceContext dc = { vk_device, vk_physical, vk.GetDeviceProcAddr };
		ffxQueryDescGetVersions q = {};
		q.header.type = FFX_API_QUERY_DESC_TYPE_GET_VERSIONS;
		q.createDescType = FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE;
		q.device = &dc;
		uint64_t n = 0;
		q.outputCount = &n;
		ffx.Query(nullptr, &q.header);
		std::vector<uint64_t> ids(static_cast<size_t>(n));
		std::vector<const char *> names(static_cast<size_t>(n));
		q.versionIds = ids.data();
		q.versionNames = names.data();
		ffx.Query(nullptr, &q.header);
		PackedStringArray versions;
		for (uint64_t i = 0; i < n; i++) {
			versions.push_back(String(names[i] ? names[i] : "?"));
		}
		d["fsr_versions"] = versions;
	}
	if (xess_loaded) {
		xess_version_t v = {};
		xs.GetVersion(&v);
		d["xess_version"] = vformat("%d.%d.%d", v.major, v.minor, v.patch);
		uint32_t n = 0;
		const char *const *names = nullptr;
		PackedStringArray req, missing;
		if (xs.GetRequiredDeviceExtensions(vk_instance, vk_physical, &n, &names) == XESS_RESULT_SUCCESS) {
			for (uint32_t i = 0; i < n; i++) {
				req.push_back(String(names[i]));
				if (!godot_enables(names[i])) {
					missing.push_back(String(names[i]));
				}
			}
		}
		uint32_t api = 0;
		uint32_t in = 0;
		const char *const *inames = nullptr;
		PackedStringArray ireq;
		if (xs.GetRequiredInstanceExtensions && xs.GetRequiredInstanceExtensions(&in, &inames, &api) == XESS_RESULT_SUCCESS) {
			for (uint32_t i = 0; i < in; i++) {
				ireq.push_back(String(inames[i]));
			}
		}
		d["xess_required_device_extensions"] = req;
		d["xess_missing_device_extensions"] = missing;
		d["xess_required_instance_extensions"] = ireq;
		d["xess_min_api"] = vformat("%d.%d", VK_API_VERSION_MAJOR(api), VK_API_VERSION_MINOR(api));
	}
	return d;
}

bool UpscalerBridge::_create_vk_objects() {
	VkCommandPoolCreateInfo pci = { VK_STRUCTURE_TYPE_COMMAND_POOL_CREATE_INFO };
	pci.flags = VK_COMMAND_POOL_CREATE_RESET_COMMAND_BUFFER_BIT;
	pci.queueFamilyIndex = vk_queue_family;
	if (vk.CreateCommandPool(vk_device, &pci, nullptr, &cmd_pool) != VK_SUCCESS) {
		_fail("vkCreateCommandPool failed");
		return false;
	}
	for (Slot &s : slots) {
		VkCommandBufferAllocateInfo ai = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_ALLOCATE_INFO };
		ai.commandPool = cmd_pool;
		ai.level = VK_COMMAND_BUFFER_LEVEL_PRIMARY;
		ai.commandBufferCount = 1;
		VkFenceCreateInfo fi = { VK_STRUCTURE_TYPE_FENCE_CREATE_INFO };
		VkQueryPoolCreateInfo qi = { VK_STRUCTURE_TYPE_QUERY_POOL_CREATE_INFO };
		qi.queryType = VK_QUERY_TYPE_TIMESTAMP;
		qi.queryCount = 2;
		if (vk.AllocateCommandBuffers(vk_device, &ai, &s.cmd) != VK_SUCCESS || vk.CreateFence(vk_device, &fi, nullptr, &s.fence) != VK_SUCCESS) {
			_fail("command buffer / fence creation failed");
			return false;
		}
		if (timestamp_period_ns > 0.0f && vk.CreateQueryPool(vk_device, &qi, nullptr, &s.queries) != VK_SUCCESS) {
			s.queries = VK_NULL_HANDLE;
		}
		s.pending = false;
	}
	slot_index = 0;
	return true;
}

void UpscalerBridge::_destroy_vk_objects() {
	if (vk_device == VK_NULL_HANDLE) {
		return;
	}
	for (Slot &s : slots) {
		if (s.fence) {
			vk.DestroyFence(vk_device, s.fence, nullptr);
		}
		if (s.queries) {
			vk.DestroyQueryPool(vk_device, s.queries, nullptr);
		}
		s = Slot();
	}
	if (cmd_pool) {
		vk.DestroyCommandPool(vk_device, cmd_pool, nullptr);
		cmd_pool = VK_NULL_HANDLE;
	}
}

bool UpscalerBridge::_create_textures() {
	RenderingDevice *device = rd();
	Ref<RDTextureView> view;
	view.instantiate();
	auto make = [&](Vector2i p_size, RenderingDevice::DataFormat p_fmt, const String &p_name) -> RID {
		Ref<RDTextureFormat> tf;
		tf.instantiate();
		tf->set_texture_type(RenderingDevice::TEXTURE_TYPE_2D);
		tf->set_format(p_fmt);
		tf->set_width(p_size.x);
		tf->set_height(p_size.y);
		tf->set_usage_bits(RenderingDevice::TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice::TEXTURE_USAGE_STORAGE_BIT |
				RenderingDevice::TEXTURE_USAGE_CAN_COPY_TO_BIT | RenderingDevice::TEXTURE_USAGE_CAN_COPY_FROM_BIT |
				RenderingDevice::TEXTURE_USAGE_CAN_UPDATE_BIT);
		if (p_fmt == RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM) {
			// The canvas samples it through an sRGB view as well -> VK_IMAGE_CREATE_MUTABLE_FORMAT_BIT.
			tf->add_shareable_format(RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM);
			tf->add_shareable_format(RenderingDevice::DATA_FORMAT_R8G8B8A8_SRGB);
		}
		RID r = device->texture_create(tf, view);
		if (r.is_valid()) {
			device->set_resource_name(r, p_name);
			device->texture_clear(r, Color(0, 0, 0, 1), 0, 1, 0, 1);
		}
		return r;
	};
	output_tex = make(display_size, RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM, "upscaler_output");
	depth_tex = make(render_size, RenderingDevice::DATA_FORMAT_R32_SFLOAT, "upscaler_depth");
	velocity_tex = make(render_size, RenderingDevice::DATA_FORMAT_R16G16_SFLOAT, "upscaler_velocity");
	if (!output_tex.is_valid() || !depth_tex.is_valid() || !velocity_tex.is_valid()) {
		_fail("RD texture creation failed");
		return false;
	}
	return true;
}

void UpscalerBridge::_free_textures() {
	RenderingDevice *device = rd();
	for (RID *r : { &output_tex, &depth_tex, &velocity_tex }) {
		if (r->is_valid() && device) {
			device->free_rid(*r);
		}
		*r = RID();
	}
	color_tex = RID();
}

bool UpscalerBridge::_create_fsr(int p_quality) {
	if (!_load_fsr()) {
		_fail("amd_fidelityfx_loader_vk.dll not found next to the extension DLL.");
		return false;
	}
	ffxConfigureDescGlobalDebug dbg = {};
	dbg.header.type = FFX_API_CONFIGURE_DESC_TYPE_GLOBALDEBUG;
	dbg.fpMessage = &ffx_message_cb;
	dbg.debugLevel = FFX_API_CONFIGURE_GLOBALDEBUG_LEVEL_WARNINGS;

	VkDeviceContext dc = { vk_device, vk_physical, vk.GetDeviceProcAddr };

	// Enumerate provider versions and explicitly pick the newest 4.x (ML) upscaler.
	ffxQueryDescGetVersions q = {};
	q.header.type = FFX_API_QUERY_DESC_TYPE_GET_VERSIONS;
	q.createDescType = FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE;
	q.device = &dc;
	uint64_t n = 0;
	q.outputCount = &n;
	ffx.Query(nullptr, &q.header);
	std::vector<uint64_t> ids(static_cast<size_t>(n));
	std::vector<const char *> names(static_cast<size_t>(n));
	q.versionIds = ids.data();
	q.versionNames = names.data();
	ffx.Query(nullptr, &q.header);
	int pick = -1;
	String listed;
	for (uint64_t i = 0; i < n; i++) {
		String name = names[i] ? String(names[i]) : String("?");
		listed += (i ? ", " : "") + name;
		if (name.begins_with(fsr_version_prefix) && pick < 0) {
			pick = int(i); // list is ordered newest first
		}
	}
	_log("FSR upscaler versions offered by the runtime: [" + listed + "]");
	if (pick < 0) {
		_fail("No FSR " + fsr_version_prefix + "x upscaler version offered by amd_fidelityfx_upscaler_vk.dll for this device (offered: [" + listed + "]).");
		return false;
	}

	ffxCreateBackendVKDesc backend_desc = {};
	backend_desc.header.type = FFX_API_CREATE_CONTEXT_DESC_TYPE_BACKEND_VK;
	backend_desc.deviceContext = dc;
	ffxCreateContextDescUpscaleVersion version_desc = {};
	version_desc.header.type = FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE_VERSION;
	version_desc.version = FFX_UPSCALER_VERSION;
	ffxOverrideVersion override_desc = {};
	override_desc.header.type = FFX_API_DESC_TYPE_OVERRIDE_VERSION;
	override_desc.versionId = ids[size_t(pick)];

	ffxCreateContextDescUpscale cd = {};
	cd.header.type = FFX_API_CREATE_CONTEXT_DESC_TYPE_UPSCALE;
	cd.flags = FFX_UPSCALE_ENABLE_DEPTH_INVERTED | FFX_UPSCALE_ENABLE_MOTION_VECTORS_JITTER_CANCELLATION |
			FFX_UPSCALE_ENABLE_NON_LINEAR_COLORSPACE | FFX_UPSCALE_ENABLE_AUTO_EXPOSURE | FFX_UPSCALE_ENABLE_DEBUG_VISUALIZATION;
	cd.maxRenderSize = { uint32_t(render_size.x), uint32_t(render_size.y) };
	cd.maxUpscaleSize = { uint32_t(display_size.x), uint32_t(display_size.y) };
	cd.fpMessage = &ffx_message_cb;
	cd.header.pNext = &version_desc.header;
	version_desc.header.pNext = &backend_desc.header;
	backend_desc.header.pNext = &override_desc.header;

	ffxReturnCode_t rc = ffx.CreateContext(&fsr_ctx, &cd.header, nullptr);
	if (rc != FFX_API_RETURN_OK || !fsr_ctx) {
		fsr_ctx = nullptr;
		_fail(vformat("ffxCreateContext(upscale, override=%s) failed with code %d", String(names[size_t(pick)]), int(rc)));
		return false;
	}
	ffx.Configure(&fsr_ctx, &dbg.header);

	ffxQueryGetProviderVersion pv = {};
	pv.header.type = FFX_API_QUERY_DESC_TYPE_GET_PROVIDER_VERSION;
	ffx.Query(&fsr_ctx, &pv.header);
	backend_version = pv.versionName ? String(pv.versionName) : String("unknown");
	_log(vformat("FSR context created: requested %s, runtime reports provider %s (id 0x%s)", String(names[size_t(pick)]), backend_version, String::num_uint64(pv.versionId, 16)));
	if (!backend_version.begins_with(fsr_version_prefix)) {
		_fail("FSR runtime fell back to " + backend_version + " instead of " + fsr_version_prefix + "x");
		ffx.DestroyContext(&fsr_ctx, nullptr);
		fsr_ctx = nullptr;
		return false;
	}
	(void)p_quality;
	return true;
}

bool UpscalerBridge::_create_xess(int p_quality, bool p_allow_unsafe) {
	if (!_load_xess()) {
		_fail("libxess.dll not found next to the extension DLL.");
		return false;
	}
	uint32_t n = 0;
	const char *const *names = nullptr;
	String missing;
	if (xs.GetRequiredDeviceExtensions(vk_instance, vk_physical, &n, &names) == XESS_RESULT_SUCCESS) {
		for (uint32_t i = 0; i < n; i++) {
			if (!godot_enables(names[i])) {
				missing += String(missing.is_empty() ? "" : ", ") + names[i];
			}
		}
	}
	if (!missing.is_empty()) {
		String msg = "XeSS requires device extension(s) Godot did not enable at vkCreateDevice: " + missing +
				" (plus VkPhysicalDeviceMutableDescriptorTypeFeaturesEXT::mutableDescriptorType).";
		if (!p_allow_unsafe) {
			_fail(msg);
			return false;
		}
		_log("UNSAFE: continuing anyway: " + msg);
	}
	xess_result_t r = xs.CreateContext(vk_instance, vk_physical, vk_device, &xess_ctx);
	if (r != XESS_RESULT_SUCCESS || !xess_ctx) {
		xess_ctx = nullptr;
		_fail(vformat("xessVKCreateContext failed: %d", int(r)));
		return false;
	}
	if (xs.SetLoggingCallback) {
		xs.SetLoggingCallback(xess_ctx, XESS_LOGGING_LEVEL_WARNING, &xess_log_cb);
	}
	xess_vk_init_params_t ip = {};
	ip.outputResolution = { uint32_t(display_size.x), uint32_t(display_size.y) };
	ip.qualitySetting = p_quality == QUALITY_NATIVE_AA ? XESS_QUALITY_SETTING_AA : XESS_QUALITY_SETTING_QUALITY;
	ip.initFlags = XESS_INIT_FLAG_INVERTED_DEPTH | XESS_INIT_FLAG_JITTERED_MV | XESS_INIT_FLAG_LDR_INPUT_COLOR;
	r = xs.Init(xess_ctx, &ip);
	if (r != XESS_RESULT_SUCCESS) {
		_fail(vformat("xessVKInit failed: %d", int(r)));
		xs.DestroyContext(xess_ctx);
		xess_ctx = nullptr;
		return false;
	}
	xess_version_t v = {};
	xs.GetVersion(&v);
	backend_version = vformat("%d.%d.%d", v.major, v.minor, v.patch);
	_log("XeSS context created, library " + backend_version);
	return true;
}

bool UpscalerBridge::create(int p_backend, int p_quality, Vector2i p_display_size, bool p_allow_unsafe) {
	destroy();
	last_error = String();
	if (p_display_size.x < 64 || p_display_size.y < 64) {
		_fail("display size too small");
		return false;
	}
	if (!_acquire_device()) {
		return false;
	}
	quality = p_quality;
	display_size = p_display_size;
	const float ratio = p_quality == QUALITY_NATIVE_AA ? 1.0f : 1.5f;
	render_size = Vector2i(int(std::lround(display_size.x / ratio)), int(std::lround(display_size.y / ratio)));

	if (!_create_vk_objects() || !_create_textures()) {
		destroy();
		return false;
	}
	bool ok = false;
	if (p_backend == BACKEND_FSR) {
		if (_load_fsr() && p_quality != QUALITY_NATIVE_AA) {
			// Ask the runtime for its render size for this quality mode.
			uint32_t w = 0, h = 0;
			ffxQueryDescUpscaleGetRenderResolutionFromQualityMode rq = {};
			rq.header.type = FFX_API_QUERY_DESC_TYPE_UPSCALE_GETRENDERRESOLUTIONFROMQUALITYMODE;
			rq.displayWidth = uint32_t(display_size.x);
			rq.displayHeight = uint32_t(display_size.y);
			rq.qualityMode = FFX_UPSCALE_QUALITY_MODE_QUALITY;
			rq.pOutRenderWidth = &w;
			rq.pOutRenderHeight = &h;
			if (ffx.Query(nullptr, &rq.header) == FFX_API_RETURN_OK && w > 0 && h > 0 && (int(w) != render_size.x || int(h) != render_size.y)) {
				render_size = Vector2i(int(w), int(h));
				_free_textures();
				if (!_create_textures()) {
					destroy();
					return false;
				}
			}
		}
		backend = BACKEND_FSR;
		ok = _create_fsr(p_quality);
	} else if (p_backend == BACKEND_XESS) {
		backend = BACKEND_XESS;
		ok = _create_xess(p_quality, p_allow_unsafe);
		if (ok && xs.GetInputResolution) {
			xess_2d_t out = { uint32_t(display_size.x), uint32_t(display_size.y) };
			xess_2d_t in = {};
			if (xs.GetInputResolution(xess_ctx, &out, p_quality == QUALITY_NATIVE_AA ? XESS_QUALITY_SETTING_AA : XESS_QUALITY_SETTING_QUALITY, &in) == XESS_RESULT_SUCCESS &&
					in.x > 0 && (int(in.x) != render_size.x || int(in.y) != render_size.y)) {
				render_size = Vector2i(int(in.x), int(in.y));
				_free_textures();
				ok = _create_textures();
			}
		}
	} else {
		_fail("unknown backend");
	}
	if (!ok) {
		const String err = last_error;
		destroy();
		last_error = err;
		return false;
	}
	_log(vformat("%s %s active: render %dx%d -> display %dx%d", get_backend_name(), backend_version, render_size.x, render_size.y, display_size.x, display_size.y));
	warmup_frames = 2;
	frames_dispatched = frames_skipped = dispatch_errors = 0;
	if (!connected) {
		RenderingServer::get_singleton()->connect("frame_post_draw", callable_mp(this, &UpscalerBridge::_on_frame_post_draw));
		connected = true;
	}
	return true;
}

void UpscalerBridge::destroy() {
	if (connected && RenderingServer::get_singleton()) {
		RenderingServer::get_singleton()->disconnect("frame_post_draw", callable_mp(this, &UpscalerBridge::_on_frame_post_draw));
		connected = false;
	}
	if (vk_device != VK_NULL_HANDLE && cmd_pool != VK_NULL_HANDLE) {
		// Only our own submissions can be pending on our fences; QueueWaitIdle is called from the render
		// thread, the only thread that submits to this queue in this build.
		vk.QueueWaitIdle(vk_queue);
	}
	if (fsr_ctx) {
		ffx.DestroyContext(&fsr_ctx, nullptr);
		fsr_ctx = nullptr;
	}
	if (xess_ctx) {
		xs.DestroyContext(xess_ctx);
		xess_ctx = nullptr;
	}
	_destroy_vk_objects();
	_free_textures();
	backend = BACKEND_NONE;
	frame_queued = false;
	backend_version = String();
}

// ------------------------------------------------------------------------------------------- per frame

int UpscalerBridge::get_jitter_phase_count() const {
	if (backend == BACKEND_FSR && fsr_ctx) {
		int32_t count = 0;
		ffxQueryDescUpscaleGetJitterPhaseCount q = {};
		q.header.type = FFX_API_QUERY_DESC_TYPE_UPSCALE_GETJITTERPHASECOUNT;
		q.renderWidth = uint32_t(render_size.x);
		q.displayWidth = uint32_t(display_size.x);
		q.pOutPhaseCount = &count;
		ffxContext ctx = fsr_ctx;
		if (ffx.Query(&ctx, &q.header) == FFX_API_RETURN_OK && count > 0) {
			return count;
		}
	}
	if (backend == BACKEND_NONE) {
		return 1;
	}
	// XeSS guidance: Halton(2,3) with >= 8 * (display/render)^2 phases.
	const float r = float(display_size.x) / float(MAX(render_size.x, 1));
	return MAX(8, int(std::ceil(8.0f * r * r)));
}

Vector2 UpscalerBridge::get_jitter(int p_index) const {
	const int phases = get_jitter_phase_count();
	const int i = ((p_index % phases) + phases) % phases;
	if (backend == BACKEND_FSR && fsr_ctx) {
		float x = 0.0f, y = 0.0f;
		ffxQueryDescUpscaleGetJitterOffset q = {};
		q.header.type = FFX_API_QUERY_DESC_TYPE_UPSCALE_GETJITTEROFFSET;
		q.index = i;
		q.phaseCount = phases;
		q.pOutX = &x;
		q.pOutY = &y;
		ffxContext ctx = fsr_ctx;
		if (ffx.Query(&ctx, &q.header) == FFX_API_RETURN_OK) {
			return Vector2(x, y);
		}
	}
	if (backend == BACKEND_NONE) {
		return Vector2();
	}
	return Vector2(halton(i + 1, 2) - 0.5f, halton(i + 1, 3) - 0.5f);
}

void UpscalerBridge::submit_frame(const Dictionary &p_params) {
	if (backend == BACKEND_NONE) {
		return;
	}
	frame_params = p_params.duplicate();
	frame_queued = true;
}

void UpscalerBridge::_barrier(VkCommandBuffer p_cmd, VkImage p_image, VkImageLayout p_from, VkImageLayout p_to,
		VkAccessFlags p_src_access, VkAccessFlags p_dst_access, VkPipelineStageFlags p_src_stage, VkPipelineStageFlags p_dst_stage) {
	VkImageMemoryBarrier b = { VK_STRUCTURE_TYPE_IMAGE_MEMORY_BARRIER };
	b.srcAccessMask = p_src_access;
	b.dstAccessMask = p_dst_access;
	b.oldLayout = p_from;
	b.newLayout = p_to;
	b.srcQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
	b.dstQueueFamilyIndex = VK_QUEUE_FAMILY_IGNORED;
	b.image = p_image;
	b.subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
	vk.CmdPipelineBarrier(p_cmd, p_src_stage, p_dst_stage, 0, 0, nullptr, 0, nullptr, 1, &b);
}

void UpscalerBridge::_collect_slot(Slot &p_slot) {
	if (!p_slot.pending) {
		return;
	}
	vk.WaitForFences(vk_device, 1, &p_slot.fence, VK_TRUE, UINT64_MAX);
	vk.ResetFences(vk_device, 1, &p_slot.fence);
	p_slot.pending = false;
	if (p_slot.has_timestamps) {
		uint64_t ts[2] = {};
		if (vk.GetQueryPoolResults(vk_device, p_slot.queries, 0, 2, sizeof(ts), ts, sizeof(uint64_t), VK_QUERY_RESULT_64_BIT) == VK_SUCCESS && ts[1] >= ts[0]) {
			last_gpu_ms = double(ts[1] - ts[0]) * double(timestamp_period_ns) / 1.0e6;
		}
	}
}

void UpscalerBridge::_on_frame_post_draw() {
	RenderingServer *rs = RenderingServer::get_singleton();
	post_draw_on_render_thread = rs->is_on_render_thread();
	post_draw_thread_id = OS::get_singleton()->get_thread_caller_id();
	if (backend == BACKEND_NONE || !frame_queued) {
		frames_skipped++;
		return;
	}
	frame_queued = false;
	if (warmup_frames > 0) {
		// Output/depth/velocity were just created; let Godot use them once so its layout tracking is settled.
		warmup_frames--;
		frames_skipped++;
		return;
	}
	if (!color_tex.is_valid() || !rd()->texture_is_valid(color_tex)) {
		frames_skipped++;
		return;
	}
	Slot &slot = slots[slot_index];
	slot_index = (slot_index + 1) % SLOT_COUNT;
	_collect_slot(slot);
	if (!_record_and_submit(slot)) {
		dispatch_errors++;
	} else {
		frames_dispatched++;
	}
}

bool UpscalerBridge::_record_and_submit(Slot &p_slot) {
	RenderingDevice *device = rd();
	VkImage color_img = reinterpret_cast<VkImage>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TEXTURE, color_tex, 0));
	VkImage depth_img = reinterpret_cast<VkImage>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TEXTURE, depth_tex, 0));
	VkImage vel_img = reinterpret_cast<VkImage>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TEXTURE, velocity_tex, 0));
	VkImage out_img = reinterpret_cast<VkImage>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TEXTURE, output_tex, 0));
	if (!color_img || !depth_img || !vel_img || !out_img) {
		return false;
	}
	Ref<RDTextureFormat> color_fmt = device->texture_get_format(color_tex);
	const RenderingDevice::DataFormat cfmt = color_fmt.is_valid() ? color_fmt->get_format() : RenderingDevice::DATA_FORMAT_R8G8B8A8_UNORM;
	const Vector2i color_size = color_fmt.is_valid() ? Vector2i(int(color_fmt->get_width()), int(color_fmt->get_height())) : render_size;
	if (color_size != render_size) {
		return false; // SubViewport resized but bridge not recreated yet.
	}

	const Vector2 jitter = frame_params.get("jitter", Vector2());
	const Vector2 mv_scale = frame_params.get("mv_scale", Vector2(render_size.x, render_size.y));
	const bool reset = frame_params.get("reset", false);

	VkCommandBuffer cmd = p_slot.cmd;
	vk.ResetCommandBuffer(cmd, 0);
	VkCommandBufferBeginInfo bi = { VK_STRUCTURE_TYPE_COMMAND_BUFFER_BEGIN_INFO };
	bi.flags = VK_COMMAND_BUFFER_USAGE_ONE_TIME_SUBMIT_BIT;
	if (vk.BeginCommandBuffer(cmd, &bi) != VK_SUCCESS) {
		return false;
	}
	p_slot.has_timestamps = p_slot.queries != VK_NULL_HANDLE;
	if (p_slot.has_timestamps) {
		vk.CmdResetQueryPool(cmd, p_slot.queries, 0, 2);
		vk.CmdWriteTimestamp(cmd, VK_PIPELINE_STAGE_TOP_OF_PIPE_BIT, p_slot.queries, 0);
	}

	// Layouts as Godot's render graph left them at the end of the frame:
	//  colour  : SHADER_READ_ONLY (sampled by the 1-px probe rect in the root canvas, its last use)
	//  depth/mv: GENERAL (last use: storage write by the capture CompositorEffect)
	//  output  : SHADER_READ_ONLY (sampled by the display TextureRect)
	const VkPipelineStageFlags ALL = VK_PIPELINE_STAGE_ALL_COMMANDS_BIT;
	const VkPipelineStageFlags CS = VK_PIPELINE_STAGE_COMPUTE_SHADER_BIT;
	const VkAccessFlags RW = VK_ACCESS_MEMORY_READ_BIT | VK_ACCESS_MEMORY_WRITE_BIT;
	_barrier(cmd, color_img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT, ALL, CS);
	_barrier(cmd, depth_img, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT, ALL, CS);
	_barrier(cmd, vel_img, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_MEMORY_WRITE_BIT, VK_ACCESS_SHADER_READ_BIT, ALL, CS);
	_barrier(cmd, out_img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL, RW, VK_ACCESS_SHADER_READ_BIT | VK_ACCESS_SHADER_WRITE_BIT, ALL, CS);

	bool ok = true;
	if (backend == BACKEND_FSR) {
		ffxDispatchDescUpscale dd = {};
		dd.header.type = FFX_API_DISPATCH_DESC_TYPE_UPSCALE;
		dd.commandList = cmd;
		dd.color = ffx_tex(color_img, ffx_format_for(cfmt), render_size, false);
		dd.depth = ffx_tex(depth_img, FFX_API_SURFACE_FORMAT_R32_FLOAT, render_size, false);
		dd.motionVectors = ffx_tex(vel_img, FFX_API_SURFACE_FORMAT_R16G16_FLOAT, render_size, false);
		dd.output = ffx_tex(out_img, FFX_API_SURFACE_FORMAT_R8G8B8A8_UNORM, display_size, true);
		dd.jitterOffset = { float(jitter.x), float(jitter.y) };
		dd.motionVectorScale = { float(mv_scale.x), float(mv_scale.y) };
		dd.renderSize = { uint32_t(render_size.x), uint32_t(render_size.y) };
		dd.upscaleSize = { uint32_t(display_size.x), uint32_t(display_size.y) };
		dd.enableSharpening = float(frame_params.get("sharpness", 0.0)) > 0.0f;
		dd.sharpness = float(frame_params.get("sharpness", 0.0));
		dd.frameTimeDelta = float(frame_params.get("dt_ms", 16.6));
		dd.preExposure = 1.0f;
		dd.reset = reset;
		dd.cameraNear = float(frame_params.get("near", 0.05));
		dd.cameraFar = float(frame_params.get("far", 4000.0));
		dd.cameraFovAngleVertical = float(frame_params.get("fov_y", 1.2217));
		dd.viewSpaceToMetersFactor = 1.0f;
		dd.flags = FFX_UPSCALE_FLAG_NON_LINEAR_COLOR_SRGB | (debug_view ? FFX_UPSCALE_FLAG_DRAW_DEBUG_VIEW : 0u);
		ffxReturnCode_t rc = ffx.Dispatch(&fsr_ctx, &dd.header);
		if (rc != FFX_API_RETURN_OK) {
			if (dispatch_errors < 5) {
				_fail(vformat("ffxDispatch(upscale) failed: %d", int(rc)));
			}
			ok = false;
		}
	} else if (backend == BACKEND_XESS) {
		auto view_info = [&](RID p_rid, VkImage p_img, VkFormat p_fmt, Vector2i p_size) {
			xess_vk_image_view_info v = {};
			v.image = p_img;
			v.imageView = reinterpret_cast<VkImageView>(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TEXTURE_VIEW, p_rid, 0));
			v.format = p_fmt;
			v.width = uint32_t(p_size.x);
			v.height = uint32_t(p_size.y);
			v.subresourceRange = { VK_IMAGE_ASPECT_COLOR_BIT, 0, 1, 0, 1 };
			return v;
		};
		const VkFormat color_vk = VkFormat(device->get_driver_resource(RenderingDevice::DRIVER_RESOURCE_TEXTURE_DATA_FORMAT, color_tex, 0));
		xess_vk_execute_params_t ep = {};
		ep.colorTexture = view_info(color_tex, color_img, color_vk, render_size);
		ep.velocityTexture = view_info(velocity_tex, vel_img, VK_FORMAT_R16G16_SFLOAT, render_size);
		ep.depthTexture = view_info(depth_tex, depth_img, VK_FORMAT_R32_SFLOAT, render_size);
		ep.outputTexture = view_info(output_tex, out_img, VK_FORMAT_R8G8B8A8_UNORM, display_size);
		ep.jitterOffsetX = float(jitter.x);
		ep.jitterOffsetY = float(jitter.y);
		ep.exposureScale = 1.0f;
		ep.resetHistory = reset ? 1u : 0u;
		ep.inputWidth = uint32_t(render_size.x);
		ep.inputHeight = uint32_t(render_size.y);
		if (xs.SetVelocityScale) {
			xs.SetVelocityScale(xess_ctx, float(mv_scale.x), float(mv_scale.y));
		}
		xess_result_t r = xs.Execute(xess_ctx, cmd, &ep);
		if (r != XESS_RESULT_SUCCESS) {
			if (dispatch_errors < 5) {
				_fail(vformat("xessVKExecute failed: %d", int(r)));
			}
			ok = false;
		}
	}

	// Restore what Godot's render graph believes, and make our writes visible to frame N+1.
	_barrier(cmd, color_img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, 0, 0, CS, ALL);
	_barrier(cmd, depth_img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL, 0, RW, CS, ALL);
	_barrier(cmd, vel_img, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_IMAGE_LAYOUT_GENERAL, 0, RW, CS, ALL);
	_barrier(cmd, out_img, VK_IMAGE_LAYOUT_GENERAL, VK_IMAGE_LAYOUT_SHADER_READ_ONLY_OPTIMAL, VK_ACCESS_SHADER_WRITE_BIT, VK_ACCESS_MEMORY_READ_BIT, CS, ALL);
	if (p_slot.has_timestamps) {
		vk.CmdWriteTimestamp(cmd, VK_PIPELINE_STAGE_BOTTOM_OF_PIPE_BIT, p_slot.queries, 1);
	}
	if (vk.EndCommandBuffer(cmd) != VK_SUCCESS) {
		return false;
	}
	VkSubmitInfo si = { VK_STRUCTURE_TYPE_SUBMIT_INFO };
	si.commandBufferCount = 1;
	si.pCommandBuffers = &cmd;
	// Must run on the render thread: VkQueue access is externally synchronised and Godot submits from it.
	if (vk.QueueSubmit(vk_queue, 1, &si, p_slot.fence) != VK_SUCCESS) {
		_fail("vkQueueSubmit failed");
		return false;
	}
	p_slot.pending = true;
	return ok;
}

String UpscalerBridge::get_backend_name() const {
	switch (backend) {
		case BACKEND_FSR:
			return "FSR";
		case BACKEND_XESS:
			return "XeSS";
		default:
			return "none";
	}
}

Dictionary UpscalerBridge::get_stats() const {
	Dictionary d;
	d["backend"] = get_backend_name();
	d["version"] = backend_version;
	d["render_size"] = render_size;
	d["display_size"] = display_size;
	d["frames_dispatched"] = int64_t(frames_dispatched);
	d["frames_skipped"] = int64_t(frames_skipped);
	d["dispatch_errors"] = int64_t(dispatch_errors);
	d["gpu_ms"] = last_gpu_ms;
	d["post_draw_on_render_thread"] = post_draw_on_render_thread;
	d["post_draw_thread_id"] = int64_t(post_draw_thread_id);
	d["main_thread_id"] = int64_t(main_thread_id);
	d["last_error"] = last_error;
	return d;
}

void UpscalerBridge::_bind_methods() {
	ClassDB::bind_method(D_METHOD("probe"), &UpscalerBridge::probe);
	ClassDB::bind_method(D_METHOD("create", "backend", "quality", "display_size", "allow_unsafe"), &UpscalerBridge::create);
	ClassDB::bind_method(D_METHOD("destroy"), &UpscalerBridge::destroy);
	ClassDB::bind_method(D_METHOD("is_active"), &UpscalerBridge::is_active);
	ClassDB::bind_method(D_METHOD("get_render_size"), &UpscalerBridge::get_render_size);
	ClassDB::bind_method(D_METHOD("get_display_size"), &UpscalerBridge::get_display_size);
	ClassDB::bind_method(D_METHOD("get_output_texture"), &UpscalerBridge::get_output_texture);
	ClassDB::bind_method(D_METHOD("get_depth_texture"), &UpscalerBridge::get_depth_texture);
	ClassDB::bind_method(D_METHOD("get_velocity_texture"), &UpscalerBridge::get_velocity_texture);
	ClassDB::bind_method(D_METHOD("get_jitter_phase_count"), &UpscalerBridge::get_jitter_phase_count);
	ClassDB::bind_method(D_METHOD("get_jitter", "index"), &UpscalerBridge::get_jitter);
	ClassDB::bind_method(D_METHOD("set_color_input", "color"), &UpscalerBridge::set_color_input);
	ClassDB::bind_method(D_METHOD("submit_frame", "params"), &UpscalerBridge::submit_frame);
	ClassDB::bind_method(D_METHOD("get_backend_name"), &UpscalerBridge::get_backend_name);
	ClassDB::bind_method(D_METHOD("get_backend_version"), &UpscalerBridge::get_backend_version);
	ClassDB::bind_method(D_METHOD("get_last_error"), &UpscalerBridge::get_last_error);
	ClassDB::bind_method(D_METHOD("get_stats"), &UpscalerBridge::get_stats);
	ClassDB::bind_method(D_METHOD("get_log"), &UpscalerBridge::get_log);
	ClassDB::bind_method(D_METHOD("set_debug_view", "enable"), &UpscalerBridge::set_debug_view);
	ClassDB::bind_method(D_METHOD("set_fsr_version_prefix", "prefix"), &UpscalerBridge::set_fsr_version_prefix);
	BIND_ENUM_CONSTANT(BACKEND_NONE);
	BIND_ENUM_CONSTANT(BACKEND_FSR);
	BIND_ENUM_CONSTANT(BACKEND_XESS);
	BIND_ENUM_CONSTANT(QUALITY_NATIVE_AA);
	BIND_ENUM_CONSTANT(QUALITY_QUALITY);
}
