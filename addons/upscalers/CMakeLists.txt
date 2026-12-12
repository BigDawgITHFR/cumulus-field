cmake_minimum_required(VERSION 3.22)
project(upscalers LANGUAGES CXX)

# godot-cpp checkout (not vendored). build.ps1 passes it in.
set(GODOT_CPP_DIR "" CACHE PATH "Path to a godot-cpp checkout")
# extension_api.json / gdextension_interface.json dumped from the exact engine build.
set(GODOT_API_DIR "" CACHE PATH "Directory with extension_api.json + gdextension_interface.json")
set(VULKAN_INCLUDE_DIR "$ENV{VULKAN_SDK}/Include" CACHE PATH "Vulkan headers")

if(NOT EXISTS "${GODOT_CPP_DIR}/CMakeLists.txt")
    message(FATAL_ERROR "GODOT_CPP_DIR does not point at godot-cpp: '${GODOT_CPP_DIR}'")
endif()

set(GODOTCPP_GDEXTENSION_DIR "${GODOT_API_DIR}" CACHE PATH "" FORCE)
set(GODOTCPP_CUSTOM_API_FILE "${GODOT_API_DIR}/extension_api.json" CACHE FILEPATH "" FORCE)
set(GODOTCPP_TARGET "template_release" CACHE STRING "" FORCE)
set(GODOTCPP_USE_STATIC_CPP ON CACHE BOOL "" FORCE)
add_subdirectory("${GODOT_CPP_DIR}" godot-cpp EXCLUDE_FROM_ALL)

add_library(upscalers SHARED
    src/register_types.cpp
    src/upscaler_bridge.cpp
)
target_compile_features(upscalers PRIVATE cxx_std_17)
target_include_directories(upscalers PRIVATE
    src
    thirdparty/ffx/api/include
    thirdparty/ffx/upscalers/include
    thirdparty/xess/inc
    "${VULKAN_INCLUDE_DIR}"
)
# Vulkan entry points are fetched at runtime from Godot's instance/device; never link vulkan-1.lib.
target_compile_definitions(upscalers PRIVATE VK_NO_PROTOTYPES WIN32_LEAN_AND_MEAN NOMINMAX)
target_link_libraries(upscalers PRIVATE godot::cpp)
if(MSVC)
    target_compile_options(upscalers PRIVATE /W3 /utf-8)
    set_property(TARGET upscalers PROPERTY MSVC_RUNTIME_LIBRARY "MultiThreaded")
endif()
set_target_properties(upscalers PROPERTIES
    OUTPUT_NAME "upscalers.windows.x86_64"
    PREFIX ""
    RUNTIME_OUTPUT_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}/bin"
    RUNTIME_OUTPUT_DIRECTORY_RELEASE "${CMAKE_CURRENT_SOURCE_DIR}/bin"
)
