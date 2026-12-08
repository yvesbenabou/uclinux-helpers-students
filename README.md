# STM32F429 afboot, ROMFS, and framebuffer flash layout

This branch adds the on-board LTDC/ILI9341 framebuffer, keeps the small
Buildroot `afboot` loader, and stores the root filesystem separately from the
execute-in-place Linux kernel. The custom DTB mounts ROMFS as `mtd0`.

Board kernel changes are applied by Buildroot through `BR2_GLOBAL_PATCH_DIR`.
Kernel and BusyBox settings use their respective Buildroot
configuration-fragment variables; the source trees remain unmodified.

| Flash range | Purpose |
| --- | --- |
| `0x08000000-0x08003fff` | afboot, maximum 16 KiB |
| `0x08004000-0x0800bfff` | Linux DTB, maximum 32 KiB |
| `0x0800c000-0x0817ffff` | execute-in-place Linux kernel and kernel growth |
| `0x08180000-0x081fffff` | exact read-only ROMFS partition, 512 KiB |

The boundaries follow the STM32F429 Flash erase sectors. afboot occupies the
first 16 KiB sector, the DTB uses the next two sectors, and Linux starts at
`0x0800c000`, as required by the Buildroot afboot configuration. Starting the
ROMFS at `0x08180000` leaves the last four 128 KiB sectors for the rootfs.

The DT maps the complete 2 MiB internal Flash as the parent `mtd-rom` device,
then describes the ROMFS as a fixed partition at relative offset `0x180000`
with size `0x080000`. The full-size parent is deliberate: a direct physmap
whose size is not a power of two can be rounded down by `map_rom`. The fixed
child preserves the exact 512 KiB partition and appears as `mtd0`.

The trimmed framebuffer ROMFS is 296,960 bytes, leaving 227,328 bytes for
additions. Its branch-local BusyBox fragment removes unused storage, SCSI,
checksum, xattr, runit-control, and miscellaneous applets.
The compact simplefb variant leaves substantial space for student exercises.
The build reports the current headroom and rejects kernel/ROMFS overlap.

## Switching helpers branches

[Guide des branches, commandes et renommage des anciens noms](BRANCHES.md).


Each target output records its prepared Git branch in `.helpers-branch`, for
example `~/uclinux/outputs/stm32/.helpers-branch`. Setup (step 2) and builds
(steps 3 and 4) use the same preparation function in `uclinux_common.sh`.

On the same branch, with an existing Buildroot `.config`, preparation does
nothing and the build is incremental. Changing branches, deleting `.config`,
or using an output without a marker regenerates the branch configuration and
resets Linux and BusyBox (also U-Boot when selected). The first build recompiles
those packages. Downloads, host tools, the cross-toolchain and sysroot survive.

The reset also deletes the generated `target/`, `images/` and rootfs assembly
directory. It invalidates target-package configuration and target/image
installation stamps so Buildroot regenerates its package-file accounting and
reinstalls the selected packages. Target packages can be rebuilt during this
step; host packages keep their stamps. Put source
files in a versioned project and deploy through package rules or a post-build
script: manual additions inside `target/` are discarded on a branch change.

The marker is written after preparation, before compilation, so a failed build
can resume without another reset. Git switching itself runs no hook. Updates
within the same branch do not trigger a reset; this mechanism does not track
same-branch changes to kernel patches or configuration fragments.

On driver-course branches, `driver.sh build` calls the same preparation
function before selecting the requested BR2_EXTERNAL driver packages. Inspection
commands never reset the output. Driver sources remain in the separate student
repository.

Older helpers cloned Linux into `~/uclinux/linux-<version>` and wrote a
`LINUX_OVERRIDE_SRCDIR` assignment in each output's `local.mk`. Such an override
skips Buildroot's normal patch phase, including the course framebuffer patches.
Preparation now removes only the exact legacy helpers assignment and triggers
the normal reset once, even on an unchanged branch. The source clone and other
`local.mk` settings are preserved. An unrecognized Linux override stops the
build with an explanation rather than silently changing user settings.

Locating an extracted kernel only reads `build/linux-*`: Linux headers are
excluded, kernel source files are checked, and multiple candidates cause an
error. Before extraction, no candidate is normal; after a build, exactly one
is required. This lookup never calls `make printvars` or rewrites
`.br2-external.mk`, and is not a substitute for applying patches.

Run the isolated Bash regression tests with `bash tests/test-linux-sources.sh`.
They do not download or build packages and do not touch existing outputs.

A branch reset drops Buildroot's remembered external package tree unless
`BR2_EXTERNAL` is supplied explicitly. On an unchanged branch, its remembered
external tree and package selections remain available.

## STM32 kernel change: preserve contiguous RAM

**This ROMFS branch sets `CONFIG_NOMMU_INITIAL_TRIM_EXCESS=0`.** It favors
reusable contiguous process allocations over reclaiming their unused tails.
On the no-MMU STM32, several MiB free do not guarantee that another program
can start: it can still need one physically contiguous 512 KiB block.

Hardware tests passed with `0` on all eight tested ROMFS variants. The observed
tradeoff was 416-636 KiB less free RAM during the initial diagnostic snapshot,
not a fixed reservation or a memory leak. QEMU's MMU configuration is unchanged.

[Why this setting, hardware evidence, limits, and how to update an existing build](docs/nommu-memory.md).

## Driver package workflow

`driver.sh` now selects multiple packages from a `BR2_EXTERNAL` tree with
`--drivers`, an explicit `--method` and `--mode`. See
[the package workflow and migration guide](docs/driver-packages.md).

For the framebuffer, see [how both display drivers share the DT parameters](docs/framebuffer-dt.md).
