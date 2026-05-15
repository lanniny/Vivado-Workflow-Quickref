# Vivado Workflow Quickref

A public Codex skill for AMD/Xilinx Vivado and Vitis Zynq-7000 workflows.

It helps with:

- Vivado project, Block Design, synthesis, implementation, bitstream, and XSA export flows
- Vitis or `empyro` BSP/application builds
- `xsdb` JTAG bitstream + ELF download
- SD-card `BOOT.BIN` generation with `bootgen`
- Quiet FSBL rebuilds from the current hardware BSP
- Debugging "JTAG works but SD boot is wrong" startup problems

## Install

Clone the repository into your Codex skills directory:

```powershell
git clone https://github.com/lanniny/Vivado-Workflow-Quickref.git "$env:USERPROFILE\.codex\skills\vivado-workflow-quickref"
```

Or copy this repository folder to:

```text
%USERPROFILE%\.codex\skills\vivado-workflow-quickref
```

## Invoke

Ask Codex about Vivado, Vitis, Zynq SD boot, BOOT.BIN, FSBL, `xsdb`, `bootgen`, bitstreams, or XSA export.

Example:

```text
Use $vivado-workflow-quickref to rebuild a Zynq SD-card BOOT.BIN from my current BSP, bitstream, and app ELF.
```

## Included Helper

`scripts/build_zynq_sd_boot.ps1` rebuilds a quiet Zynq-7000 FSBL from the current BSP, writes `boot.bif`, and runs `bootgen`.

Example:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build_zynq_sd_boot.ps1 `
  -ProjectRoot C:\work\my_zynq_project `
  -VivadoRoot C:\Xilinx\Vivado\2025.2 `
  -BitFile C:\work\my_zynq_project\firmware\vivado\my_project\my_project.runs\impl_1\design_1_wrapper.bit `
  -AppElf C:\work\my_zynq_project\firmware\vitis\app\build\application.elf
```

The script is intentionally conservative: it avoids reusing stale FSBL artifacts and checks that required boot symbols are present.

## Notes

- Keep AMD toolchain paths ASCII-only when possible.
- Rebuild FSBL after hardware handoff changes.
- Disable FSBL debug output when UART is connected to an HMI or other strict serial protocol.
