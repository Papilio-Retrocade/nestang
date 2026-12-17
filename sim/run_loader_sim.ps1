# run_loader_sim.ps1 - Compile and run tb_loader.v (end-to-end GameLoader sim)
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File run_loader_sim.ps1
#
# What this tests:
#   The spi_active fix in nes_tang20k.v.
#   Streams the full battlecity.nes ROM via simulated SPI, verifies
#   GameLoader's loader_done asserts after all 24576 data bytes are written.
#
# Pass criterion:
#   "RESULT: PASS" and write_count = 24576
#
# Failure means:
#   The last ROM byte is still being lost, NES would stay in reset on hardware.

$ErrorActionPreference = "Stop"

$SimDir   = $PSScriptRoot
$SrcDir   = Join-Path $PSScriptRoot "..\src"
$RomPath  = "C:\Users\jackg\Downloads\nes\battlecity.nes"
$OutVvp   = Join-Path $SimDir "tb_loader.vvp"

Write-Host "=== tb_loader simulation ===" -ForegroundColor Cyan
Write-Host "Sim dir : $SimDir"
Write-Host "Src dir : $SrcDir"
Write-Host "ROM     : $RomPath"
Write-Host ""

# Verify ROM exists
if (!(Test-Path $RomPath)) {
    Write-Error "ROM not found: $RomPath`nPlace battlecity.nes there or edit this script."
}

# Compile
Write-Host "Compiling..." -ForegroundColor Yellow
$CompileCmd = "iverilog -g2012 -o `"$OutVvp`" " +
              "`"$SimDir\tb_loader.v`" " +
              "`"$SimDir\srom_dut.v`" " +
              "`"$SrcDir\misc\mcu_spi.v`" " +
              "`"$SrcDir\game_loader.v`""

$result = Invoke-Expression $CompileCmd 2>&1
if ($LASTEXITCODE -ne 0) {
    Write-Host $result -ForegroundColor Red
    Write-Error "iverilog compile FAILED (exit $LASTEXITCODE)"
}
Write-Host "Compile OK" -ForegroundColor Green

# Run simulation — pass ROM path via +rom=
Write-Host ""
Write-Host "Running simulation (streaming $RomPath)..." -ForegroundColor Yellow
Write-Host "This will take ~30-60 seconds for 24592 ROM bytes."
Write-Host ""

$SimStart = Get-Date
& vvp $OutVvp "+rom=$RomPath"
$SimEnd   = Get-Date
$Elapsed  = ($SimEnd - $SimStart).TotalSeconds

Write-Host ""
Write-Host "Simulation finished in $([math]::Round($Elapsed, 1)) seconds" -ForegroundColor Cyan

# Check exit code
if ($LASTEXITCODE -ne 0) {
    Write-Host "vvp exited with code $LASTEXITCODE" -ForegroundColor Red
}
