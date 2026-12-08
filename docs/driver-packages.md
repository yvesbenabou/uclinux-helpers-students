# Driver packages: BR2_EXTERNAL, multiple drivers, two build methods

This interface replaces positional profiles and `--project`. The source of
truth is the student's external tree, not a Linux Git checkout or a wrapper
catalogue. Existing course sources move to `package/<driver>/src/`.

```sh
./driver.sh build --br2-external ../linux-drivers-labs \
  --drivers kmod-hello,evtbuf --target qemu \
  --method kernel-module --mode module --dry-run

./driver.sh build --br2-external ../linux-drivers-labs \
  --drivers kmod-hello,evtbuf --target qemu \
  --method kernel-module --mode module

./driver.sh build --br2-external ../linux-drivers-labs \
  --drivers evtbuf,stm32evt --target stm32 \
  --method linux-kernel-extensions --mode builtin

./driver.sh build --br2-external ../linux-drivers-labs \
  --drivers evtbuf,stm32evt --target stm32 \
  --method linux-kernel-extensions --mode module
```

The drivers list is the exact current selection, not an addition to the last
one. A shared explicit method and mode apply to all listed drivers. Invalid
combinations, duplicates, unknown packages and unsupported targets are
rejected before writing configuration. `builtin + kernel-module` is invalid.

## Responsibilities

| Component | Responsibility |
| --- | --- |
| `driver.sh` | Validate the selection, configure Buildroot/fragments, invoke package targets and assemble images |
| Package `Config.in` / `.mk` | Buildroot selection, local source location, licensing and infrastructure |
| Source `Kconfig` / `Makefile` | Linux selection and Kbuild objects |
| Linux extension | Prepare the disposable Linux source tree for integrated builds |
| Student | Version sources, load/unload, exercise interfaces and diagnose failures |

For `kernel-module`, `<driver>-rebuild` refreshes local sources, builds with
`M=` and installs `.ko` files. Once the Linux configuration is current, the
wrapper does not explicitly rebuild Linux for each external-module edit.
Buildroot still owns the dependency on the prepared, built kernel.
The local-source hook mirrors the small package source tree, including
deletions, while preserving Buildroot's bookkeeping. Old objects in that
package are discarded, not objects in the Linux tree.

For `linux-kernel-extensions`, Buildroot's preparation hook integrates
sources before patching on the first build. For subsequent source edits,
the external tree's explicit `drivers-sync` target refreshes the selected
source packages and reconstructs only `drivers/misc/linux_drivers_labs/`.
Kconfig/Kbuild parent hooks are idempotent. Then `linux-reconfigure` is used
when configuration changes, otherwise `linux-rebuild`. Only the small
course subtree loses its build objects during synchronization, not the
whole kernel. Source deletions and driver deselection are reflected too.

`obj-m` is used for external builds. In integrated builds,
`obj-$(CONFIG_<DRIVER>)` chooses builtin (`y`) or loadable (`m`). Selecting a
Buildroot package (`BR2_PACKAGE_<DRIVER>=y`) is not the Linux linkage choice.
For `kernel-module`, no custom Linux `CONFIG_<DRIVER>` is needed.

## External tree contract

The accompanying `linux-drivers-labs` external tree supplies the method
choice and the `drivers-sync` target. This wrapper is not a generic parser
for arbitrary package Makefiles. Names follow these conventions:

- `package/evtbuf/Config.in` defines `BR2_PACKAGE_EVTBUF`
- `package/evtbuf/evtbuf.mk` defines the package `evtbuf`
- `package/evtbuf/src/` contains the driver and its Kconfig/Makefile
- The Linux symbol is `CONFIG_EVTBUF`, the module file is `evtbuf.ko`
- Hyphens become underscores in symbols/module filenames: `kmod-hello` becomes `KMOD_HELLO` / `kmod_hello.ko`
- `linux/linux-ext-evtbuf.mk` provides the extension route
- Optional `package/evtbuf/linux.fragment` contains kernel prerequisites
- Optional `package/evtbuf/device.dtsi` describes hardware
- Optional `package/evtbuf/targets` lists supported targets, one per line

The package's optional `targets` file gives an early CLI check. Buildroot's
`Config.in` dependencies remain authoritative. Ordinary application
packages without a driver `src/Kconfig` are not deselected by the wrapper.
Other remembered external application trees are retained, not silently
replaced by the drivers tree.

Only known course `.ko` files are removed from the target before rebuilding;
unrelated modules are preserved. Module installation and final `depmod`
are handled by Buildroot, including on STM32. There is no generated
post-build script that copies a single driver manually into the ROMFS.

The two STM32 exercises currently describe the same PF6/PG2 pins. They may
be built together, but completed implementations that request the same GPIO
descriptors cannot own those resources simultaneously. Select one hardware
exercise, or explicitly change its DT wiring before using both.

## Inspect and run

```sh
./driver.sh paths --br2-external ../linux-drivers-labs \
  --drivers evtbuf --target stm32
./driver.sh show-config --br2-external ../linux-drivers-labs \
  --drivers evtbuf --target stm32
./driver.sh show-dtb --br2-external ../linux-drivers-labs \
  --drivers stm32evt --target stm32
```

These commands and `--dry-run` do not create logs/configuration or invoke
make. The inspection output identifies the stored selection, requested
fragment and effective `.config` path. It must not be confused with a new
build request. Flashing/QEMU, `modprobe`, `rmmod` and testing remain explicit.

If an output still contains the old wrapper's `uclinux_course` Kbuild hook,
perform this one-time migration, then rerun the new wrapper:

```sh
make -C "$HOME/uclinux/buildroot" O="$HOME/uclinux/outputs/stm32" linux-dirclean
```

Use the QEMU output path for a QEMU output. This re-extracts only Linux;
it does not delete the toolchain or the student repository. Updating only
`driver.sh` is insufficient: use the matching packaged `linux-drivers-labs`.
The initial packaged layout is committed there as `12ecd6b`.

Run the fast, isolated regressions with:

```sh
bash tests/test-linux-sources.sh
bash tests/test-driver-packages.sh ../linux-drivers-labs
```
