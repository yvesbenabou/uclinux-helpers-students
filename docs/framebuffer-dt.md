# One framebuffer description, two drivers

The STM32 initializer and upstream `simplefb` now read the same active
`compatible = "simple-framebuffer"` node. No `fb0:` label or private
`st,framebuffer` property is required. Zero or multiple active framebuffer
nodes cause an explicit error rather than an arbitrary selection.

The initializer reads `reg`, `width`, `height`, `stride`, and `format`, then
follows `display = <&ltdc>` to obtain the controller node. Its register mapping,
clocks, reset and pinctrl come from that controller, not a global search for
the first compatible LTDC. `simplefb` independently reads the same framebuffer
description to expose the pixel memory through `/dev/fb0`.

Consequently, no framebuffer address or selected width/height/stride is baked
into the initializer. The panel address window and LTDC active area are derived
from the DT dimensions; the LTDC memory address and pitch follow `reg` and
`stride`. A probe message reports the actual geometry and memory resource.

The driver rejects missing properties, unsupported formats, invalid dimensions,
an insufficient or misaligned buffer, an invalid pitch and a missing, disabled
or incompatible `display` target before sending commands to the panel.
Only RGB565 and dimensions within the panel's physical 240-by-320 limit are
supported. Those limits describe the hardware, not the selected framebuffer.

This remains a small board-specific initializer: pixel clock, porches, signal
polarities and the ILI9341 power/gamma sequence remain unchanged in C. Register
offsets and bit definitions also remain in C. This is not a general display-mode
driver. `simplefb` and its standard DT binding are not patched.

## Source and build copies

The persistent driver source is provided by
`stm32_romfs/patches/linux/0002-fbdev-add-stm32f429-disco-simplefb-init.patch`.
The framebuffer DT description is in `stm32_romfs/stm32f429-disco-romfs.dts`.
`driver.sh` derives `~/uclinux/.setup_validate_state/driver-lab/stm32/stm32f429-disco-current.dts`
when adding lab devices. Do not edit the generated copies as course sources.

The framebuffer allocation must still be covered by the DT's matching
`/reserved-memory` region. If moving the buffer, update both DT `reg` properties;
the reservation can be larger than the visible buffer due to page rounding.
No C address change is needed.

After changing this kernel patch, run `./4_uclinux_stm32_dl_and_build.sh`:
its Linux-input fingerprint re-extracts Linux to apply the updated patch.
`linux-rebuild` alone does not reapply patches. On `romfs_fb_mods`, load the
initializer before `simplefb`, and unload `simplefb` before its initializer.
On `romfs_fb`, both drivers are built into the kernel and initialize at boot.

## Observe the boundary between module and device

The initializer reports the values it read, for example:

```text
ILI9341/LTDC from DT: 240x320, stride 480, [mem 0x907d8000-0x907fd7ff]
```

For a controlled fault, use an invalid `stride` or remove `display` in a test
DTB and reboot. The parser must reject the description before initializing the
panel. Inspect `dmesg` and the SPI device's `driver` symlink.

An unsuccessful `probe()` does not necessarily make `modprobe` fail: the SPI
driver can register successfully but bind to no device. Presence in
`/sys/module/stm32f429_disco_simplefb` proves module loading, not successful
hardware initialization. On this board, the successful binding is visible at
`/sys/bus/spi/devices/spi0.1/driver`.

## Board validation on romfs_fb_mods

The rebuilt image was flashed and checked on the STM32F429I-DISC1. Ten
load/unload cycles succeeded. A temporary DTB changed both the framebuffer
address (with its reservation) and the stride, without changing the module:

| DTB | Buffer address | Stride | LTDC L1CFBAR | LTDC L1CFBLR |
| --- | --- | --- | --- | --- |
| Normal | `0x907d8000` | 480 | `0x907d8000` | `0x01e001e3` |
| Temporary | `0x907d7000` | 484 | `0x907d7000` | `0x01e401e3` |

Both drivers reported the changed parameters; writes through `/dev/fb0` were
verified in the corresponding physical pixel memory. Bad stride, bad format,
missing `display`, disabled framebuffer and multiple active framebuffers were
rejected with diagnostics and no SPI device binding. The normal DTB was then
restored and the framebuffer loaded again. These tests checked register and
memory state; they did not include a new visual confirmation of the panel.
