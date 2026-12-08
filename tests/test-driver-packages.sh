#!/usr/bin/env bash
# No downloads/builds: validate CLI safety and extension source synchronization.
set -Eeuo pipefail
helpers="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
labs=${1:-$helpers/../linux-drivers-labs}
labs="$(readlink -f "$labs")"
test_root="$(mktemp -d /tmp/driver-packages-test.XXXXXX)"
trap 'rm -rf -- "$test_root"' EXIT
args=(--br2-external "$labs" --drivers kmod-hello,evtbuf --target qemu --root "$test_root/work")
for selection in 'kernel-module module' 'linux-kernel-extensions module' 'linux-kernel-extensions builtin'; do
    read -r method mode <<<"$selection"
    "$helpers/driver.sh" build "${args[@]}" --method "$method" --mode "$mode" --dry-run >"$test_root/out"
    grep -q 'kmod-hello,evtbuf' "$test_root/out"
    [[ ! -e "$test_root/work" ]]
done
fail() {
    if "$helpers/driver.sh" build "${args[@]}" "$@" >"$test_root/out" 2>&1; then
        printf 'Unexpected success: %s\n' "$*" >&2; exit 1
    fi
    [[ ! -e "$test_root/work" ]]
}
fail --method kernel-module --mode builtin
fail --method kernel-module
fail --mode module
fail --method kernel-module --mode module --drivers evtbuf,evtbuf
fail --method kernel-module --mode module --drivers 'evtbuf,,kmod-hello'
fail --method kernel-module --mode module --drivers '../evtbuf'
fail --method kernel-module --mode module --drivers evtbuf,missing
fail --method kernel-module --mode module --drivers evtbuf,stm32evt
"$helpers/driver.sh" paths "${args[@]}" >"$test_root/out"
"$helpers/driver.sh" show-config "${args[@]}" >"$test_root/out"
[[ ! -e "$test_root/work" ]]
printf 'PASS: three combinations, invalid selections, dry-run and inspection do not mutate\n'

linux="$test_root/linux"
mkdir -p "$linux/drivers/misc" "$test_root/sources"
printf 'menu "Misc"\nendmenu\n' >"$linux/drivers/misc/Kconfig"
printf '# upstream Kbuild\n' >"$linux/drivers/misc/Makefile"
cp -a "$labs/package/evtbuf/src" "$test_root/sources/evtbuf"
cp -a "$labs/package/kmod-hello/src" "$test_root/sources/kmod-hello"
sync_sources() {
    "$labs/support/sync-kernel.sh" "$linux" "$@"
}
sync_sources evtbuf "$test_root/sources/evtbuf" kmod-hello "$test_root/sources/kmod-hello"
course="$linux/drivers/misc/linux_drivers_labs"
[[ -s "$course/evtbuf/evtbuf.c" && -s "$course/kmod-hello/kmod_hello.c" ]]
printf 'old source\n' >"$test_root/sources/evtbuf/obsolete.c"
sync_sources evtbuf "$test_root/sources/evtbuf"
[[ -f "$course/evtbuf/obsolete.c" && ! -e "$course/kmod-hello" ]]
rm -- "$test_root/sources/evtbuf/obsolete.c"
printf '\n/* changed in the student repository */\n' >>"$test_root/sources/evtbuf/evtbuf.c"
sync_sources evtbuf "$test_root/sources/evtbuf"
[[ ! -e "$course/evtbuf/obsolete.c" ]]
cmp "$course/evtbuf/evtbuf.c" "$test_root/sources/evtbuf/evtbuf.c"
[[ $(grep -c '^obj-y += linux_drivers_labs/$' "$linux/drivers/misc/Makefile") == 1 ]]
[[ $(grep -c '^source "drivers/misc/linux_drivers_labs/Kconfig"$' "$linux/drivers/misc/Kconfig") == 1 ]]
printf 'PASS: multiple drivers, changed/deleted sources, deselection and idempotent Kbuild hooks\n'

# Exercise the same package hook as Buildroot: retain bookkeeping, not stale C/o.
mkdir "$test_root/package-build"
touch "$test_root/package-build/.stamp_configured" "$test_root/package-build/.files-list.txt"
printf 'stale source\n' >"$test_root/package-build/deleted.c"
printf 'stale object\n' >"$test_root/package-build/evtbuf.o"
cat >"$test_root/package.mk" <<'MAKE'
include $(BR2_EXTERNAL_LINUX_DRIVERS_LABS_PATH)/external.mk
$(BUILD)/.stamp_rsynced: PKG=EVTBUF
$(BUILD)/.stamp_rsynced:
	$(LDL_SYNC_PACKAGE)
MAKE
make -s -f "$test_root/package.mk" BR2_EXTERNAL_LINUX_DRIVERS_LABS_PATH="$labs" \
    EVTBUF_SITE="$test_root/sources/evtbuf" BUILD="$test_root/package-build" \
    "$test_root/package-build/.stamp_rsynced"
[[ ! -e "$test_root/package-build/deleted.c" && ! -e "$test_root/package-build/evtbuf.o" ]]
[[ -f "$test_root/package-build/.stamp_configured" && -f "$test_root/package-build/.files-list.txt" ]]
cmp "$test_root/package-build/evtbuf.c" "$test_root/sources/evtbuf/evtbuf.c"
printf 'PASS: package synchronization removes stale sources/objects, preserving Buildroot stamps\n'
