# STM32 ROMFS: preserve contiguous RAM for process launches

## The problem: enough free RAM, but no large enough block

The STM32F429 Cortex-M4 has no MMU. Large no-MMU process mappings need
physically contiguous RAM, unlike the usual MMU-based Linux case where
virtual addresses can hide scattered physical pages.

The kernel runs execute-in-place from Flash, and ROMFS stores the root
filesystem in Flash. Neither means our applications execute in-place:
BusyBox is a bFLT executable loaded into RAM. Launching even a small applet
such as `cat`, `insmod` or `rmmod` starts that BusyBox executable. In the
tested images, its process allocation rounds up to a 512 KiB block.

An allocation failure can therefore happen with several MiB still free.
This is external fragmentation, not necessarily a RAM leak or a driver bug.
In particular, an `rmmod` process can fail to start before the module's
cleanup function has even been called.

## The kernel setting and its tradeoff

**These STM32 ROMFS branches set `CONFIG_NOMMU_INITIAL_TRIM_EXCESS=0` in
`stm32_romfs/linux.fragment`.** Buildroot merges the fragment into the
effective Linux configuration, normally at
`~/uclinux/outputs/stm32/build/linux-6.1.133/.config`.

The allocator supplies blocks in powers of two times the page size. A
mapping can need less memory than the rounded-up block it receives.

| Setting | Treatment of the unused tail | Tradeoff |
| --- | --- | --- |
| `1` (upstream default) | Return excess pages to the allocator | More free RAM, but other allocations can occupy the tail and prevent later coalescing |
| `0` (our ROMFS policy) | Keep the tail until the mapping is released | More internal waste while the mapping lives, but better reuse of whole contiguous blocks |

Zero does not reserve a fixed amount at boot. Its RAM cost depends on the
sizes and number of live mappings; the retained pages are released with
their mapping. It is not a leak and does not guarantee that all future
fragmentation or out-of-memory conditions disappear.

This policy is not specific to loadable modules: normal commands, pipelines
and small standalone applications can also change the allocation history.
It does not enlarge ROMFS or its Flash partition. Flash headroom and
contiguous RAM are different budgets.

## Hardware evidence and limits

Comparison on 2026-12-07 used the same STM32F429I-DISC1 with 8 MiB SDRAM.
All eight ROMFS variants built, passed verified programming, booted and
completed 100 mixed command cycles with `0`, including two-process pipelines.
The modular LED image also completed 100 `modprobe`/`rmmod` cycles. The modular
framebuffer image completed 100 full six-module `insmod`/`rmmod` cycles,
then 100 `modprobe`/`rmmod` cycles, checking `/dev/fb0` appearance and removal.

During the initial diagnostic snapshots, `0` left 416-636 KiB less free RAM
than `1`, depending on the image. After the workloads, `0` left 3,816-4,128 KiB
free while diagnostic `cat` ran. These are measurements, not fixed overheads
or idle-RAM figures. No progressively growing memory loss was observed in
the successful runs.

The gyroscope application returned the correct WHO_AM_I value ten times in
both configurations, but the subsequent process workload failed with `1`:
5,184 KiB were free, with no free block of 512 KiB or larger. With `0`, the
same sequence completed. The kernel configurations differed only in this
setting; ROMFS content was identical except for the rebuilt gyroscope
program's bFLT build-date metadata. The DTB was identical.

An earlier framebuffer-module sequence failed with `1` on cycle 8 despite
4,968 KiB free. The later full matrix passed that image with both settings.
Fragmentation depends on allocation history: the failure is not systematic.
The evidence supports choosing `0` for more predictable teaching sessions,
not promising unlimited module cycles or arbitrary process concurrency.

The tests checked software interfaces, not every peripheral's physical
behavior. Large student applications and concurrent workloads still need
their own RAM checks. No conclusion is claimed for initramfs variants:
their unpacked rootfs also occupies RAM, so this tradeoff needs separate
measurement. QEMU uses `CONFIG_MMU=y`; this no-MMU option does not apply there.

## Updating an existing output after a same-branch pull

A fresh build or normal branch reset applies the new fragment. A same-branch
pull does not reset an existing kernel configuration automatically. If that
output still uses `1`, regenerate the effective kernel configuration once:

```sh
make -C "$HOME/uclinux/buildroot" O="$HOME/uclinux/outputs/stm32" linux-reconfigure
./4_uclinux_stm32_dl_and_build.sh
```

Adjust the workspace paths if you do not use `~/uclinux`. Reconfiguration
keeps the existing patched sources, toolchain and reusable build objects;
it is not a complete Buildroot rebuild. The normal helper then regenerates
the images and checks that the effective setting is `0`.

Read it back with:

```sh
grep '^CONFIG_NOMMU_INITIAL_TRIM_EXCESS=' \
    "$HOME/uclinux/outputs/stm32/build/linux-6.1.133/.config"
```

Finally, flash the new images using the branch's normal flash command.
Do not edit only the generated `.config` as a permanent fix: the tracked
fragment is what makes this policy survive a later reconfiguration.

## Upstream explanations

The Linux 6.1 [Kconfig help for NOMMU_INITIAL_TRIM_EXCESS](https://github.com/torvalds/linux/blob/v6.1/mm/Kconfig)
describes this exact fragmentation/internal-waste tradeoff. The
[no-MMU mmap documentation](https://www.kernel.org/doc/html/v6.1/admin-guide/mm/nommu-mmap.html)
explains the mapping constraints. The option initializes a tunable; changing
it at runtime would require the relevant sysctl support. Our policy uses
the kernel fragment, without another runtime script.
