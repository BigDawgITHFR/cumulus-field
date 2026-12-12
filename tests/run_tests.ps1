if (-not $env:GODOT) { Write-Error "Set `$env:GODOT to the Summer/Godot executable"; exit 1 }
$root = Split-Path -Parent $PSScriptRoot
& $env:GODOT --headless --path $root --import | Out-Null
# Piping makes PowerShell wait for the (GUI-subsystem) engine exe and record its exit code.
& $env:GODOT --headless --path $root -s res://tests/run_tests.gd | Write-Output
exit $LASTEXITCODE
