<#
Build a Zynq-7000 SD boot image from the current hardware BSP, bitstream, and app ELF.

The script deliberately rebuilds FSBL instead of reusing stale fsbl.elf artifacts.
It targets Windows AMD/Xilinx Vivado installs and a BSP that contains
include/, lib/, Xilinx.spec, and hw_artifacts/ps7_init.{c,h}.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$ProjectRoot,

    [string]$VivadoRoot = 'C:\Xilinx\Vivado\2025.2',
    [string]$VitisRoot,
    [string]$BspDir,
    [string]$BootDir,
    [string]$BitFile,
    [string]$AppElf,
    [string]$FsblWorkDir,
    [switch]$NoBackup
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Require-Path {
    param([string]$Path, [string]$What)
    if (-not (Test-Path -LiteralPath $Path)) {
        throw "Missing ${What}: $Path"
    }
    return (Resolve-Path -LiteralPath $Path).Path
}

function Bif-Path {
    param([string]$Path)
    return ((Resolve-Path -LiteralPath $Path).Path -replace '\\', '/')
}

function Invoke-Tool {
    param([string]$Tool, [string[]]$ToolArgs)
    & $Tool @ToolArgs
    if ($LASTEXITCODE -ne 0) {
        throw "$Tool failed with exit code $LASTEXITCODE"
    }
}

$ProjectRoot = Require-Path $ProjectRoot 'project root'
if (-not $VitisRoot) { $VitisRoot = Join-Path $ProjectRoot 'firmware\vitis' }
if (-not $BspDir) { $BspDir = Join-Path $VitisRoot 'bsp' }
if (-not $BootDir) { $BootDir = Join-Path $VitisRoot 'boot' }
if (-not $FsblWorkDir) { $FsblWorkDir = Join-Path $VitisRoot 'fsbl_sd_manual' }

$ToolRoot = Split-Path -Parent $VivadoRoot
$GccBin = Join-Path $VivadoRoot 'gnu\aarch32\nt\gcc-arm-none-eabi\bin'
$Bootgen = Join-Path $VivadoRoot 'bin\bootgen.bat'
$FsblSrc = Join-Path $ToolRoot 'data\embeddedsw\lib\sw_apps\zynq_fsbl\src'
$XilffsSrc = Join-Path $ToolRoot 'data\embeddedsw\lib\sw_services\xilffs_v5_5\src'
$XilrsaLib = Join-Path $ToolRoot 'data\embeddedsw\lib\sw_services\xilrsa_v1_8\src'

$BspDir = Require-Path $BspDir 'Vitis BSP'
$BootDir = Require-Path $BootDir 'boot directory'
if (-not $BitFile) { throw 'BitFile is required. Pass -BitFile path\to\design.bit.' }
if (-not $AppElf) { throw 'AppElf is required. Pass -AppElf path\to\application.elf.' }
$BitFile = Require-Path $BitFile 'bitstream'
$AppElf = Require-Path $AppElf 'application ELF'
Require-Path $VivadoRoot 'Vivado root' | Out-Null
Require-Path $GccBin 'ARM GCC bin' | Out-Null
Require-Path $Bootgen 'bootgen.bat' | Out-Null
Require-Path $FsblSrc 'zynq_fsbl source' | Out-Null
Require-Path $XilffsSrc 'xilffs source' | Out-Null
Require-Path $XilrsaLib 'xilrsa library directory' | Out-Null
Require-Path (Join-Path $BspDir 'include\xparameters.h') 'xparameters.h' | Out-Null
Require-Path (Join-Path $BspDir 'hw_artifacts\ps7_init.c') 'ps7_init.c' | Out-Null
Require-Path (Join-Path $BspDir 'hw_artifacts\ps7_init.h') 'ps7_init.h' | Out-Null

$env:PATH = "$GccBin;$env:PATH"
if (-not $env:TEMP) { $env:TEMP = Join-Path $ProjectRoot '.tmp' }
if (-not $env:TMP) { $env:TMP = $env:TEMP }
New-Item -ItemType Directory -Force -Path $env:TEMP, $FsblWorkDir | Out-Null

$xilffsConfig = @"
#ifndef XILFFS_CONFIG_H
#define XILFFS_CONFIG_H

#include "xparameters.h"

#define FILE_SYSTEM_INTERFACE_SD
#define FILE_SYSTEM_READ_ONLY
#define FILE_SYSTEM_NUM_LOGIC_VOL 1
#define FILE_SYSTEM_MAX_SECTOR_SIZE 512

#endif
"@
Set-Content -LiteralPath (Join-Path $FsblWorkDir 'xilffs_config.h') -Value $xilffsConfig -Encoding ASCII

$BuildDir = Join-Path $FsblWorkDir 'build'
$ObjDir = Join-Path $BuildDir 'obj'
New-Item -ItemType Directory -Force -Path $BuildDir, $ObjDir | Out-Null

$CommonFlags = @(
    '-DSDT',
    '-DNEW_PS7_ERR_CODE',
    '-mcpu=cortex-a9',
    '-mfpu=vfpv3',
    '-mfloat-abi=hard',
    '-MMD',
    '-MP',
    "-specs=$BspDir/Xilinx.spec",
    "-I$BspDir/include",
    "-I$BspDir/hw_artifacts",
    "-I$FsblSrc",
    "-I$XilffsSrc/include",
    "-I$FsblWorkDir",
    '-Wall',
    '-Wextra',
    '-Os',
    '-g3',
    '-U__clang__'
)

$TimerStub = Join-Path $FsblWorkDir 'xtime_setup.c'
$timerStubSource = @"
#include "xil_io.h"

#define GLOBAL_TMR_BASE        0xF8F00200u
#define GTIMER_COUNTER_LOWER   0x00u
#define GTIMER_COUNTER_UPPER   0x04u
#define GTIMER_CONTROL         0x08u

void XTime_SetTime(unsigned long long Xtime_Global) {
    Xil_Out32(GLOBAL_TMR_BASE + GTIMER_CONTROL, 0u);
    Xil_Out32(GLOBAL_TMR_BASE + GTIMER_COUNTER_LOWER, (unsigned int)(Xtime_Global));
    Xil_Out32(GLOBAL_TMR_BASE + GTIMER_COUNTER_UPPER, (unsigned int)(Xtime_Global >> 32));
    Xil_Out32(GLOBAL_TMR_BASE + GTIMER_CONTROL, 1u);
}
"@
Set-Content -LiteralPath $TimerStub -Value $timerStubSource -Encoding ASCII

$Sources = @(
    "$FsblSrc/fsbl_hooks.c",
    "$FsblSrc/image_mover.c",
    "$FsblSrc/main.c",
    "$FsblSrc/md5.c",
    "$FsblSrc/nand.c",
    "$FsblSrc/nor.c",
    "$FsblSrc/pcap.c",
    "$FsblSrc/qspi.c",
    "$FsblSrc/rsa.c",
    "$FsblSrc/sd.c",
    "$BspDir/hw_artifacts/ps7_init.c",
    $TimerStub,
    "$XilffsSrc/diskio.c",
    "$XilffsSrc/ff.c",
    "$XilffsSrc/ffsystem.c",
    "$XilffsSrc/ffunicode.c"
)

$Objects = @()
for ($i = 0; $i -lt $Sources.Count; $i++) {
    $src = Require-Path $Sources[$i] 'FSBL source'
    $base = [IO.Path]::GetFileNameWithoutExtension($src)
    $objFile = Join-Path $ObjDir ('{0:D2}_{1}.obj' -f $i, $base)
    Invoke-Tool 'arm-none-eabi-gcc' ($CommonFlags + @('-o', $objFile, '-c', $src))
    $Objects += $objFile
}

$AsmObj = Join-Path $ObjDir 'fsbl_handoff.obj'
Invoke-Tool 'arm-none-eabi-gcc' ($CommonFlags + @('-x', 'assembler-with-cpp', '-o', $AsmObj, '-c', "$FsblSrc/fsbl_handoff.S"))
$Objects += $AsmObj

$FsblElf = Join-Path $BuildDir 'fsbl.elf'
$MapFile = Join-Path $BuildDir 'fsbl.map'
$LinkArgs = @(
    '-Wl,-T',
    "-Wl,$FsblSrc/lscript.ld",
    "-L$BspDir/lib",
    "-L$XilrsaLib",
    "-Wl,-Map,$MapFile",
    '-Wl,--gc-sections',
    '-Wl,--start-group,-lxil,-lxilstandalone,-lxiltimer,-lrsa,-lgcc,-lc',
    '-Wl,--end-group',
    '-o',
    $FsblElf
)
Invoke-Tool 'arm-none-eabi-gcc' ($CommonFlags + $Objects + $LinkArgs)
Invoke-Tool 'arm-none-eabi-size' @('--format=berkeley', $FsblElf)

$nm = & arm-none-eabi-nm $FsblElf
if ($LASTEXITCODE -ne 0) { throw 'arm-none-eabi-nm failed' }
foreach ($sym in @('ps7_init', 'ps7_post_config', 'InitSD', 'SDAccess', 'XTime_SetTime')) {
    if (($nm | Select-String -Pattern "\b$sym$" -Quiet) -eq $false) {
        throw "FSBL missing required symbol: $sym"
    }
}

$BootFsbl = Join-Path $BootDir 'fsbl.elf'
if ((Test-Path -LiteralPath $BootFsbl) -and (-not $NoBackup)) {
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Copy-Item -LiteralPath $BootFsbl -Destination (Join-Path $BootDir "fsbl.elf.old-$stamp.bak")
}
Copy-Item -LiteralPath $FsblElf -Destination $BootFsbl -Force

$BootBif = Join-Path $BootDir 'boot.bif'
$bif = @"
the_ROM_image:
{
    [bootloader] $(Bif-Path $BootFsbl)
    $(Bif-Path $BitFile)
    $(Bif-Path $AppElf)
}
"@
Set-Content -LiteralPath $BootBif -Value $bif -Encoding ASCII

$BootBin = Join-Path $BootDir 'BOOT.BIN'
Invoke-Tool $Bootgen @('-image', $BootBif, '-arch', 'zynq', '-o', $BootBin, '-w', 'on')

Write-Host "FSBL_ELF=$BootFsbl"
Write-Host "BOOT_BIN=$BootBin"
Get-Item -LiteralPath $BootFsbl, $BootBin | Select-Object FullName, Length, LastWriteTime
