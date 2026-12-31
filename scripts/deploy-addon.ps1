$ErrorActionPreference = "Stop"

$sourceAddons = Join-Path $PSScriptRoot "..\addons"
$targetAddons = "C:\Users\pamel\OneDrive\Desktop\Apps\Godot_Projects\01_Plugin_Test\plugin-test\addons"

$sourceAddons = (Resolve-Path $sourceAddons).Path

if (Test-Path $targetAddons) {
    Remove-Item -LiteralPath $targetAddons -Recurse -Force
}

New-Item -ItemType Directory -Path (Split-Path $targetAddons -Parent) -Force | Out-Null
Copy-Item -LiteralPath $sourceAddons -Destination $targetAddons -Recurse -Force

Write-Host "Deployed addons to $targetAddons"
