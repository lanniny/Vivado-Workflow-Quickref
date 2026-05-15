---
name: vivado-workflow-quickref
description: Use for AMD/Xilinx Vivado and Vitis Zynq-7000 workflows: project setup, Block Design, synthesis, implementation, bitstream, XSA export, Vitis/empyro BSP and ELF builds, xsdb JTAG download, SD-card BOOT.BIN creation, quiet FSBL rebuilds, bootgen, QSPI programming, and debugging PS7/ps7_init/FSBL startup mismatches.
metadata:
  short-description: Vivado/Vitis Zynq build, boot, and flash workflow
---

# Vivado / Vitis Workflow Quickref

Use this skill when working on AMD/Xilinx Vivado and Vitis projects, especially Zynq-7000 designs that need a repeatable path from hardware design to JTAG download or persistent SD-card boot.

## When To Use

- Create or repair a Vivado project, Block Design, synthesis, implementation, bitstream, or XSA export flow.
- Build a Vitis or `empyro` BSP/application and locate the resulting ELF.
- Download bitstream and ELF over JTAG with `xsdb`.
- Generate a Zynq SD-card `BOOT.BIN` with `bootgen`.
- Rebuild a quiet FSBL from the current hardware BSP instead of reusing stale `fsbl.elf` files.
- Diagnose "JTAG works but SD boot behaves differently" problems.
- Troubleshoot Vivado/Vitis 2025.x path, `xsdb`, `bootgen`, `program_flash`, `ps7_init`, or FSBL issues.

## Core Workflow

```text
RTL/IP/BD -> synth/impl -> bitstream + XSA -> BSP + application ELF
                                              |
                                              +-> JTAG: xsdb fpga + ps7_init + dow
                                              +-> SD:   FSBL + bit + ELF -> bootgen -> BOOT.BIN
                                              +-> QSPI: program flash if hardware has a QSPI device
```

For Zynq-7000, JTAG and SD boot must be logically equivalent:

```text
ps7_init -> FPGA bitstream -> ps7_post_config -> handoff to application ELF
```

If JTAG is correct but SD boot is wrong, suspect the boot image first: stale FSBL, mismatched hardware handoff files, missing `ps7_post_config`, wrong boot image order, or FSBL debug output polluting a UART-connected device.

## Suggested Project Layout

```text
firmware/
├── vivado/
│   ├── project_name/                 # .xpr, srcs, runs
│   ├── build_project.tcl             # batch rebuild entry
│   ├── project_name.xsa              # exported hardware platform
│   └── jtag_download.tcl
└── vitis/
    ├── app/src/                      # PS C/C++ source
    ├── app/build/                    # app ELF output
    ├── bsp/                          # BSP with include/lib/hw_artifacts
    ├── sdt_manual/                   # optional extracted ps7_init.{c,h,tcl}
    ├── fsbl_sd_manual/               # generated FSBL work directory
    └── boot/                         # fsbl.elf, boot.bif, BOOT.BIN
```

Prefer ASCII-only paths for AMD tooling. If a project is under a path containing non-ASCII characters, create a junction/symlink with an ASCII path and run Vivado/Vitis commands through that path.

## Tool Locations

Vivado/Vitis installations vary. Common Windows paths:

```text
C:\Xilinx\Vivado\<version>\bin\vivado.bat
C:\Xilinx\Vivado\<version>\bin\xsdb.bat
C:\Xilinx\Vivado\<version>\bin\bootgen.bat
C:\Xilinx\Vitis\<version>\bin\...
```

For AMD unified installs, the paths may look like:

```text
C:\AMDDesignTools\<version>\Vivado\bin\vivado.bat
C:\AMDDesignTools\<version>\Vivado\bin\xsdb.bat
C:\AMDDesignTools\<version>\Vivado\bin\bootgen.bat
```

In some 2025.x installations, `xsdb` is under `Vivado\bin`, not `Vitis\bin`. Verify the actual binary before writing scripts.

## Batch Vivado Pattern

Use batch Tcl for repeatable builds:

```tcl
set PROJECT_DIR "C:/work/my_zynq_project/firmware/vivado/my_project"
set XPR "$PROJECT_DIR/my_project.xpr"
set XSA_OUTPUT "C:/work/my_zynq_project/firmware/vivado/my_project.xsa"

open_project $XPR
open_bd_design "$PROJECT_DIR/my_project.srcs/sources_1/bd/design_1/design_1.bd"

# Make PS7, AXI, GPIO, clocking, or address changes here.
# Example:
# set_property -dict [list CONFIG.PCW_QSPI_PERIPHERAL_ENABLE {1}] [get_bd_cells processing_system7_0]

validate_bd_design
save_bd_design
generate_target all [get_files design_1.bd]

reset_run synth_1
launch_runs synth_1 -jobs 8
wait_on_run synth_1
if {[string first "Complete" [get_property STATUS [get_runs synth_1]]] < 0} {
    return -code error "synthesis failed"
}

reset_run impl_1
launch_runs impl_1 -to_step write_bitstream -jobs 8
wait_on_run impl_1
if {[string first "Complete" [get_property STATUS [get_runs impl_1]]] < 0} {
    return -code error "implementation failed"
}

write_hw_platform -fixed -include_bit -force -file $XSA_OUTPUT
```

## JTAG Download Pattern

Create an `xsdb` script similar to:

```tcl
set BIT    "C:/work/my_zynq_project/firmware/vivado/my_project/my_project.runs/impl_1/design_1_wrapper.bit"
set ELF    "C:/work/my_zynq_project/firmware/vitis/app/build/application.elf"
set PSINIT "C:/work/my_zynq_project/firmware/vitis/sdt_manual/ps7_init.tcl"

connect
targets -set -filter {name =~ "APU"}
catch {rst -system}
after 200
targets -set -filter {name =~ "ARM Cortex-A9 MPCore #0"}
catch {stop}
fpga -file $BIT
source $PSINIT
ps7_init
ps7_post_config
dow $ELF
con
exit
```

Run it with the Vivado `xsdb`:

```powershell
& "C:\Xilinx\Vivado\2025.2\bin\xsdb.bat" .\jtag_download.tcl
```

## SD BOOT.BIN Pattern

The minimum Zynq boot image order is:

```bif
the_ROM_image:
{
    [bootloader] C:/work/my_zynq_project/firmware/vitis/boot/fsbl.elf
    C:/work/my_zynq_project/firmware/vivado/my_project/my_project.runs/impl_1/design_1_wrapper.bit
    C:/work/my_zynq_project/firmware/vitis/app/build/application.elf
}
```

Use `bootgen`:

```powershell
& "C:\Xilinx\Vivado\2025.2\bin\bootgen.bat" -image .\boot.bif -arch zynq -o .\BOOT.BIN -w on
```

For robust SD boot, rebuild the FSBL from the current hardware BSP. Do not keep reusing an old `fsbl.elf` when hardware handoff files changed.

This skill includes a helper script:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_zynq_sd_boot.ps1 `
  -ProjectRoot C:\work\my_zynq_project `
  -VivadoRoot C:\Xilinx\Vivado\2025.2 `
  -BitFile C:\work\my_zynq_project\firmware\vivado\my_project\my_project.runs\impl_1\design_1_wrapper.bit `
  -AppElf C:\work\my_zynq_project\firmware\vitis\app\build\application.elf
```

The script expects a BSP containing:

- `include/xparameters.h`
- `hw_artifacts/ps7_init.c`
- `hw_artifacts/ps7_init.h`
- `lib/` with the BSP libraries and `Xilinx.spec`

It builds a quiet FSBL from AMD's bundled `zynq_fsbl` sources, verifies key symbols, writes `boot.bif`, and runs `bootgen`.

## Quiet FSBL Rules

- Rebuild FSBL after PS7, MIO, clocking, DDR, or hardware platform changes.
- Avoid `FSBL_DEBUG` and `FSBL_DEBUG_INFO` when UART0 is connected to an HMI or any strict serial protocol.
- Verify `fsbl.elf` does not contain stale paths from another project.
- Verify symbols such as `ps7_init`, `ps7_post_config`, `InitSD`, `SDAccess`, and `XTime_SetTime` exist.
- Confirm `BOOT.BIN`, `fsbl.elf`, bitstream, and app ELF timestamps match the intended build.

## Troubleshooting

| Symptom | Likely Cause | Action |
|---|---|---|
| JTAG works but SD boot is wrong | Stale/mismatched FSBL or boot image order | Rebuild quiet FSBL from current BSP and regenerate `BOOT.BIN` |
| `xsdb` not found under Vitis | Tool moved or install layout differs | Search under `Vivado\bin` |
| `program_flash.bat` wrapper fails | Broken wrapper or environment setup | Use the toolchain's documented loader/programming entry directly |
| QSPI programming reads invalid JEDEC ID | Board lacks QSPI flash or wiring differs | Inspect hardware; use SD boot if no flash is fitted |
| `lopper`/BSP generation fails under localized path | Non-ASCII path/tooling bug | Use an ASCII-only junction/symlink |
| UART device shows startup garbage | FSBL/app debug output on protocol UART | Build quiet FSBL and disable application startup prints |
| ELF download unstable after reset | Target not settled | Add delays after `rst -system` and explicitly select CPU target |

## Reference Docs

- AMD/Xilinx UG908: Programming and Debugging
- AMD/Xilinx UG821: Zynq-7000 Software Developers Guide
- AMD/Xilinx UG973: Vivado Design Suite Release Notes, Installation, and Licensing
