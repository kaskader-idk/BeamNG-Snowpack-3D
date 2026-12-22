param(
    [string]$Game = $env:BEAMNG_HOME,
    [string]$LuaJit = 'luajit',
    [string]$LuaLibrary,
    [string]$Node = 'node',
    [switch]$Standalone
)
$ErrorActionPreference = 'Stop'
$oldGame = $env:BEAMNG_HOME
$oldPlow = $env:SNOW_TEST_STOCK_POINTS
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    if (!$Standalone) {
        if (!$Game) { throw 'Set BEAMNG_HOME or supply -Game pointing to BeamNG.drive.' }
        $env:BEAMNG_HOME = (Resolve-Path -LiteralPath $Game).Path
        & "$PSScriptRoot/Read-Plow.ps1"
    }
    $files = Get-ChildItem -LiteralPath tests -File -Filter '*.lua' | Sort-Object Name
    if ($Standalone) {
        $files = $files | Where-Object Name -In 'terrain14.lua','displacement.lua','test-field.lua','banks.lua','contour.lua','trees.lua','lag.lua','noloss.lua','edge20.lua','granular20.lua','bumper22.lua','front22.lua','spin22.lua','wake22.lua','roadside.lua','polemesh.lua'
    }
    foreach ($case in $files) {
        Write-Host $case.Name
        # A separate Lua VM per test keeps all engine globals isolated.
        if ($LuaLibrary) {
            & (Get-Process -Id $PID).Path -NoProfile -File "$PSScriptRoot/Invoke-Lua.ps1" -Path $case.FullName -Library $LuaLibrary
        } else {
            & $LuaJit -e "print(dofile('tests/$($case.Name)'))"
        }
        if ($LASTEXITCODE -ne 0) { throw "Failed: $($case.Name)" }
    }
    if (Get-Command $Node -ErrorAction SilentlyContinue) {
        & $Node tests/menu.cjs
        if ($LASTEXITCODE -ne 0) { throw 'Failed menu test' }
    } else { Write-Host 'Node unavailable. Skipped tests/menu.cjs.' }
    Write-Host "$($files.Count) Lua cases passed."
} finally {
    Pop-Location
    $env:BEAMNG_HOME = $oldGame
    $env:SNOW_TEST_STOCK_POINTS = $oldPlow
}
