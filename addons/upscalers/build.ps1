<#
.SYNOPSIS
  Builds addons/upscalers/bin/upscalers.windows.x86_64.dll (MSVC + Ninja via the VS developer environment).

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File addons/upscalers/build.ps1 -GodotCpp C:\src\godot-cpp `
      -FfxSdk C:\sdk\FidelityFX-SDK-2.4.0 -XessSdk C:\sdk\xess

  -GodotCpp   godot-cpp checkout (git clone https://github.com/godotengine/godot-cpp; master builds against 4.7).
  -Godot      engine exe; its API is dumped (--dump-extension-api / --dump-gdextension-interface-json) and
              godot-cpp is generated from that exact JSON. Defaults to $env:GODOT or the Summer install.
  -FfxSdk     optional: AMD FSR SDK root; copies the signed Vulkan loader/upscaler DLLs into bin/.
  -XessSdk    optional: Intel XeSS SDK root; copies libxess.dll into bin/.
  -BuildDir   intermediate dir (default %TEMP%\upscalers_build).
#>
param(
    [Parameter(Mandatory = $true)][string]$GodotCpp,
    [string]$Godot = $(if ($env:GODOT) { $env:GODOT } else { "$env:LOCALAPPDATA\SummerEngine\current\Summer.exe" }),
    [string]$FfxSdk = "",
    [string]$XessSdk = "",
    [string]$VsRoot = "C:\Program Files (x86)\Microsoft Visual Studio\18\BuildTools",
    [string]$VulkanSdk = $(if ($env:VULKAN_SDK) { $env:VULKAN_SDK } else { "C:\VulkanSDK\1.4.363.0" }),
    # Kept short and outside the project: MSVC/CMake try-compiles break past MAX_PATH.
    [string]$BuildDir = (Join-Path $env:TEMP "upscalers_build")
)
$ErrorActionPreference = "Stop"
$addon = $PSScriptRoot
$build = $BuildDir
$api = Join-Path $build "api"
New-Item -ItemType Directory -Force $api | Out-Null

# 1. Dump the exact engine API (only replace the cached copy when it changed: avoids regenerating godot-cpp).
$dump = Join-Path $build "api_dump"
New-Item -ItemType Directory -Force $dump | Out-Null
Push-Location $dump
& $Godot --headless --dump-extension-api --dump-gdextension-interface-json | Out-Null
Pop-Location
foreach ($f in "extension_api.json", "gdextension_interface.json") {
    if (-not (Test-Path "$dump\$f")) { throw "API dump failed (expected $f in $dump)" }
    if (-not (Test-Path "$api\$f") -or (Get-FileHash "$dump\$f").Hash -ne (Get-FileHash "$api\$f").Hash) {
        Copy-Item "$dump\$f" "$api\$f" -Force
    }
}

# 2. Import the VS x64 developer environment.
$vcvars = Join-Path $VsRoot "VC\Auxiliary\Build\vcvars64.bat"
cmd /c "`"$vcvars`" >nul && set" | ForEach-Object {
    if ($_ -match "^([^=]+)=(.*)$") { [Environment]::SetEnvironmentVariable($Matches[1], $Matches[2]) }
}
$cmake = Join-Path $VsRoot "Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe"
$ninja = Join-Path $VsRoot "Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe"

# 3. Configure + build.
& $cmake -S $addon -B "$build\cmake" -G Ninja "-DCMAKE_MAKE_PROGRAM=$ninja" -DCMAKE_BUILD_TYPE=Release `
    "-DGODOT_CPP_DIR=$GodotCpp" "-DGODOT_API_DIR=$api" "-DVULKAN_INCLUDE_DIR=$VulkanSdk\Include"
if ($LASTEXITCODE -ne 0) { throw "cmake configure failed" }
& $cmake --build "$build\cmake" --config Release --target upscalers
if ($LASTEXITCODE -ne 0) { throw "build failed" }

# 4. Redistributables (signed vendor binaries, unmodified) + their licenses.
$bin = Join-Path $addon "bin"
if ($FfxSdk) {
    $signed = Join-Path $FfxSdk "Kits\FidelityFX\signedbin"
    Copy-Item "$signed\amd_fidelityfx_loader_vk.dll", "$signed\amd_fidelityfx_upscaler_vk.dll" $bin -Force
    Copy-Item (Join-Path $FfxSdk "Kits\FidelityFX\docs\license.md") "$bin\LICENSE.amd_fidelityfx.md" -Force
}
if ($XessSdk) {
    Copy-Item "$XessSdk\bin\libxess.dll" $bin -Force
    Copy-Item "$XessSdk\LICENSE.txt" "$bin\LICENSE.intel_xess.txt" -Force
    Copy-Item "$XessSdk\third-party-programs.txt" "$bin\third-party-programs.intel_xess.txt" -Force
}
Get-ChildItem $bin | Format-Table Name, Length
