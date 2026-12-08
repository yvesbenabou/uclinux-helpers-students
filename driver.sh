#!/usr/bin/env bash
# Driver packages own their Buildroot/Kbuild integration; this wrapper selects them.
set -Eeuo pipefail
umask 022
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
source "$SCRIPT_DIR/uclinux_common.sh"
COMMAND=${1:---help}
EXTERNAL= DRIVER_LIST= TARGET= METHOD= MODE=
DRY_RUN=0
DRIVERS=() AVAILABLE=()
usage() {
    cat <<'USAGE'
Usage : ./driver.sh build|paths|show-config|show-dtb [options]
  --br2-external PATH    Arbre externe contenant package/<driver>/src/
  --drivers a,b,c        Packages, sélection exacte et non cumulative
  --target qemu|stm32    Toujours explicite
  --method METHOD       kernel-module ou linux-kernel-extensions (build)
  --mode builtin|module Obligatoire pour build, commun aux pilotes sélectionnés
  --root PATH           Atelier, défaut : $UCLINUX_ROOT ou $HOME/uclinux
  --dry-run             Valider et afficher sans modifier ni appeler make
  --quiet               Journaux plutôt que sortie détaillée
  --debug               Tracer les fonctions communes
  -h, --help            Cette aide

kernel-module : M=, module seulement, <driver>-rebuild
linux-kernel-extensions : drivers-sync, puis linux-rebuild ou linux-reconfigure
Le wrapper ne flashe pas et ne charge pas les modules à la place de l'étudiant.
USAGE
}
case "$COMMAND" in
    -h|--help) usage; exit 0 ;;
    build|paths|show-config|show-dtb) shift ;;
    *) die "commande inconnue : $COMMAND" ;;
esac
while (($#)); do
    case "$1" in
        --br2-external|--drivers|--target|--method|--mode|--root)
            [[ $# -ge 2 && -n "$2" && "$2" != --* ]] || die "$1 attend une valeur"
            case "$1" in
                --br2-external) EXTERNAL=$2 ;; --drivers) DRIVER_LIST=$2 ;;
                --target) TARGET=$2 ;; --method) METHOD=$2 ;; --mode) MODE=$2 ;;
                --root) WORK_ROOT=$2 ;;
            esac
            shift 2 ;;
        --dry-run) DRY_RUN=1; shift ;; --quiet) QUIET=1; shift ;;
        --debug) DEBUG_TRACE=1; shift ;; -h|--help) usage; exit 0 ;;
        *) die "option inconnue : $1 (voir --help)" ;;
    esac
done
symbol() { printf '%s\n' "${1^^}" | tr '-' '_'; }
contains_driver() { [[ ",$DRIVER_LIST," == *",$1,"* ]]; }
# Validate the entire selection before creating any directories/configuration.
[[ -n "$EXTERNAL" && -n "$DRIVER_LIST" ]] || die "--br2-external et --drivers sont obligatoires"
case "$TARGET" in qemu|stm32) ;; *) die "--target qemu|stm32 est obligatoire" ;; esac
if [[ "$COMMAND" == build ]]; then
    case "$METHOD" in kernel-module|linux-kernel-extensions) ;; *) die "--method kernel-module|linux-kernel-extensions est obligatoire" ;; esac
    case "$MODE" in builtin|module) ;; *) die "--mode builtin|module est obligatoire" ;; esac
    [[ "$METHOD:$MODE" != kernel-module:builtin ]] || die "builtin est incompatible avec kernel-module ; utiliser linux-kernel-extensions"
fi
[[ "$DRIVER_LIST" =~ ^[a-z][a-z0-9-]*(,[a-z][a-z0-9-]*)*$ ]] || die "--drivers attend des noms a,b,c, sans espace ni chemin"
EXTERNAL="$(uclinux_realpath "$EXTERNAL")"
WORK_ROOT="$(uclinux_realpath "$WORK_ROOT")"
for path in "$SCRIPT_DIR" "$WORK_ROOT" "$EXTERNAL"; do
    [[ "$path" != *[[:space:]]* && "$path" != *:* ]] || die "espaces et ':' non supportés dans les chemins Buildroot : $path"
done
for file in external.desc external.mk Config.in; do check_file_nonempty "$EXTERNAL/$file"; done
IFS=, read -ra DRIVERS <<<"$DRIVER_LIST"
seen=,
for driver in "${DRIVERS[@]}"; do
    [[ "$seen" != *",$driver,"* ]] || die "pilote répété : $driver"
    seen+="$driver,"
    for file in Config.in "$driver.mk" src/Kconfig src/Makefile; do
        check_file_nonempty "$EXTERNAL/package/$driver/$file"
    done
    if [[ -f "$EXTERNAL/package/$driver/targets" ]]; then
        grep -qx "$TARGET" "$EXTERNAL/package/$driver/targets" || die "$driver ne prend pas en charge $TARGET"
    fi
    if [[ "$METHOD" == linux-kernel-extensions ]]; then
        check_file_nonempty "$EXTERNAL/linux/linux-ext-$driver.mk"
    fi
done
for file in "$EXTERNAL"/package/*/src/Kconfig; do
    [[ -f "$file" ]] || continue
    driver="$(basename -- "$(dirname -- "$(dirname -- "$file")")")"
    [[ "$driver" =~ ^[a-z][a-z0-9-]*$ ]] || die "nom de package impropre : $driver"
    AVAILABLE+=("$driver")
done
uclinux_resolve_paths
case "$TARGET" in qemu) OUT=$QEMU_OUT ;; stm32) OUT=$STM32_OUT ;; esac
MANAGED="$STATE_DIR/driver-lab/$TARGET"
FRAGMENT="$MANAGED/linux-current.fragment"
BUSYBOX_FRAGMENT="$MANAGED/busybox-modules.fragment"
DTS="$MANAGED/stm32f429-disco-current.dts"
SELECTION="$MANAGED/current-selection"
STAMP="$MANAGED/applied-linux-config.sha256"
show_selection() {
    printf 'Pilotes : %s\nCible : %s\nBR2_EXTERNAL : %s\nSortie : %s\n' "$DRIVER_LIST" "$TARGET" "$EXTERNAL" "$OUT"
    if [[ -s "$SELECTION" ]]; then
        printf 'Sélection enregistrée (%s) :\n' "$SELECTION"
        sed 's/^/  /' "$SELECTION"
    fi
}
case "$COMMAND" in
    paths)
        show_selection
        printf 'Buildroot : %s\nLinux : %s\nFragment : %s\n' "$BUILDROOT_DIR" "$(uclinux_linux_build_dir "$OUT" || true)" "$FRAGMENT"
        for driver in "${DRIVERS[@]}"; do printf 'Sources : %s/package/%s/src/\n' "$EXTERNAL" "$driver"; done
        exit 0 ;;
    show-config)
        show_selection
        printf '\nBuildroot : %s/.config\n' "$OUT"
        for driver in "${DRIVERS[@]}"; do
            [[ ! -s "$OUT/.config" ]] || grep -E "^(# )?BR2_(PACKAGE|LINUX_KERNEL_EXT)_$(symbol "$driver")(=| is not set)" "$OUT/.config" || true
        done
        printf '\nFragment demandé : %s\n' "$FRAGMENT"
        [[ ! -s "$FRAGMENT" ]] || sed -n '1,$p' "$FRAGMENT"
        linux_dir="$(uclinux_linux_build_dir "$OUT" || true)"
        printf '\nConfiguration Linux effective : %s\n' "${linux_dir:+$linux_dir/.config}"
        if [[ -n "$linux_dir" && -f "$linux_dir/.config" && -f "$FRAGMENT" ]]; then
            while read -r key; do
                grep -E "^$key=|^# $key is not set$" "$linux_dir/.config" || printf '%s=<absent de .config>\n' "$key"
            done < <(sed -nE 's/^(# )?(CONFIG_[A-Z0-9_]+)(=.*| is not set)$/\2/p' "$FRAGMENT" | sort -u)
        fi
        exit 0 ;;
    show-dtb)
        [[ "$TARGET" == stm32 ]] || die "show-dtb concerne la cible stm32"
        name="$(uclinux_stm32_dtb_name "$OUT/.config" || true)"
        if [[ -n "$name" && -s "$OUT/images/${name##*/}.dtb" ]]; then
            exec dtc -I dtb -O dts "$OUT/images/${name##*/}.dtb"
        fi
        [[ -s "$DTS" ]] || die "aucun DTS généré ni DTB construit"
        exec sed -n '1,$p' "$DTS" ;;
esac
show_selection
printf 'Méthode : %s\nLiaison : %s\n' "$METHOD" "$MODE"
if [[ "$METHOD" == kernel-module ]]; then
    printf 'Plan : préparer/configurer Linux ; compiler et installer chaque package avec M=\n'
    for driver in "${DRIVERS[@]}"; do printf '  make %s-rebuild\n' "$driver"; done
else
    printf 'Plan : make linux-patch ; make drivers-sync ; linux-reconfigure si configuration modifiée, sinon linux-rebuild\n'
fi
printf 'Puis make pour installer les modules sélectionnés et régénérer les images\n'
((DRY_RUN == 0)) || exit 0

# Preserve unrelated external application trees, replacing only our previous tree.
previous_external=""
[[ ! -s "$SELECTION" ]] || previous_external="$(sed -n 's/^external=//p' "$SELECTION")"
BR2_EXTERNAL=$EXTERNAL
if [[ -f "$OUT/.br2-external.mk" ]]; then
    while IFS= read -r path; do
        [[ "$path" == "$EXTERNAL" || "$path" == "$previous_external" ]] && continue
        BR2_EXTERNAL+="${BR2_EXTERNAL:+:}$path"
    done < <(sed -n 's/^BR2_EXTERNAL_DIRS += //p' "$OUT/.br2-external.mk")
fi
export BR2_EXTERNAL
UCLINUX_BR2_EXTERNAL_SET=1
uclinux_begin_logging driver-build
uclinux_prepare_buildroot "$TARGET"
mkdir -p "$MANAGED"
update_file() {
    local dest=$1 temp
    temp="$(mktemp "$dest.XXXXXX")"
    cat >"$temp"
    if cmp -s "$temp" "$dest"; then rm -f -- "$temp"; else mv -- "$temp" "$dest"; fi
}
without_managed() {
    local word
    for word in $1; do
        case "$word" in "$STATE_DIR"/driver-lab/*) ;; *) printf '%s ' "$word" ;; esac
    done
}
{
    for driver in "${DRIVERS[@]}"; do
        [[ ! -f "$EXTERNAL/package/$driver/linux.fragment" ]] || sed -n '1,$p' "$EXTERNAL/package/$driver/linux.fragment"
    done
    if [[ "$MODE" == module ]]; then printf 'CONFIG_MODULES=y\nCONFIG_MODULE_UNLOAD=y\n'; fi
    for driver in "${AVAILABLE[@]}"; do
        key="CONFIG_$(symbol "$driver")"
        if [[ "$METHOD" == linux-kernel-extensions ]] && contains_driver "$driver"; then
            value=y; [[ "$MODE" != module ]] || value=m
            printf '%s=%s\n' "$key" "$value"
        else
            printf '# %s is not set\n' "$key"
        fi
    done
} | update_file "$FRAGMENT"
kernel_fragments="$(without_managed "$(br_config_value "$OUT/.config" BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES)")$FRAGMENT"
busybox_fragments="$(without_managed "$(br_config_value "$OUT/.config" BR2_PACKAGE_BUSYBOX_CONFIG_FRAGMENT_FILES)")"
if [[ "$MODE" == module ]]; then
    check_file_nonempty "$EXTERNAL/config/busybox-modules.fragment"
    update_file "$BUSYBOX_FRAGMENT" <"$EXTERNAL/config/busybox-modules.fragment"
    busybox_fragments+="$BUSYBOX_FRAGMENT"
fi
config_args=(--file "$OUT/.config"
    --set-str BR2_LINUX_KERNEL_CONFIG_FRAGMENT_FILES "$kernel_fragments"
    --set-str BR2_PACKAGE_BUSYBOX_CONFIG_FRAGMENT_FILES "$busybox_fragments"
    --set-str BR2_ROOTFS_POST_BUILD_SCRIPT "$(without_managed "$(br_config_value "$OUT/.config" BR2_ROOTFS_POST_BUILD_SCRIPT)")"
    --disable BR2_LINUX_KERNEL_INSTALL_TARGET
    --disable BR2_LDL_KERNEL_MODULE --disable BR2_LDL_LINUX_EXTENSIONS)
case "$METHOD" in
    kernel-module) config_args+=(--enable BR2_LDL_KERNEL_MODULE) ;;
    linux-kernel-extensions) config_args+=(--enable BR2_LDL_LINUX_EXTENSIONS) ;;
esac
for driver in "${AVAILABLE[@]}"; do
    config_args+=(--disable "BR2_PACKAGE_$(symbol "$driver")" --disable "BR2_LINUX_KERNEL_EXT_$(symbol "$driver")")
done
for driver in "${DRIVERS[@]}"; do config_args+=(--enable "BR2_PACKAGE_$(symbol "$driver")"); done
if [[ "$TARGET" == stm32 ]]; then
    {
        sed -n '1,$p' "$SCRIPT_DIR/stm32_romfs/stm32f429-disco-romfs.dts"
        for driver in "${DRIVERS[@]}"; do
            [[ ! -f "$EXTERNAL/package/$driver/device.dtsi" ]] || sed -n '1,$p' "$EXTERNAL/package/$driver/device.dtsi"
        done
    } | update_file "$DTS"
    config_args+=(--set-str BR2_LINUX_KERNEL_CUSTOM_DTS_PATH "$DTS" --set-str BR2_LINUX_KERNEL_INTREE_DTS_NAME "")
fi
run_with_log "$LOG_DIR/drivers-buildroot-$TIMESTAMP.log" "$BUILDROOT_DIR/utils/config" "${config_args[@]}"
run_with_log "$LOG_DIR/drivers-olddefconfig-$TIMESTAMP.log" make_br "$OUT" olddefconfig
for driver in "${DRIVERS[@]}"; do
    grep -qx "BR2_PACKAGE_$(symbol "$driver")=y" "$OUT/.config" || die "package $driver non sélectionnable ; lire ses dépendances dans Config.in"
done
run_with_log "$LOG_DIR/drivers-patch-$TIMESTAMP.log" make_br "$OUT" linux-patch
LINUX_DIR="$(uclinux_linux_build_dir "$OUT")" || die "arbre Linux absent"
if grep -q 'uclinux_course' "$LINUX_DIR/drivers/misc/Makefile"; then
    die "ancien raccordement driver.sh ; exécuter make linux-dirclean dans cette sortie puis relancer (docs/driver-packages.md)"
fi
# Delete only known course modules, never the whole modules directory.
modules_root="$OUT/target/lib/modules"
[[ ! -L "$OUT/target" && ! -L "$OUT/target/lib" && ! -L "$modules_root" ]] || die "répertoire de modules via lien symbolique refusé"
if [[ -d "$modules_root" ]]; then
    cleanup_drivers=("${AVAILABLE[@]}")
    if [[ -s "$SELECTION" ]]; then
        IFS=, read -ra previous_drivers <<<"$(sed -n 's/^drivers=//p' "$SELECTION")"
        for driver in "${previous_drivers[@]}"; do
            [[ "$driver" =~ ^[a-z][a-z0-9-]*$ ]] || die "ancien nom de pilote impropre : $driver"
            cleanup_drivers+=("$driver")
        done
    fi
    for driver in "${cleanup_drivers[@]}"; do find "$modules_root" -type f -name "${driver//-/_}.ko" -delete; done
fi
if [[ "$METHOD" == linux-kernel-extensions ]]; then
    run_with_log "$LOG_DIR/drivers-sync-$TIMESTAMP.log" make_br "$OUT" drivers-sync
fi
fingerprint="$({
    printf '%s\n' "$METHOD" "$MODE" "$DRIVER_LIST" "$BR2_EXTERNAL"
    for path in $kernel_fragments; do sha256sum "$path"; done
    for driver in "${DRIVERS[@]}"; do sha256sum "$EXTERNAL/package/$driver/src/Kconfig"; done
    if [[ "$TARGET" == stm32 ]]; then sha256sum "$DTS"; fi
} | sha256sum | cut -d' ' -f1)"
if [[ ! -s "$STAMP" || ! -s "$LINUX_DIR/.config" || "$(<"$STAMP")" != "$fingerprint" ]]; then
    run_with_log "$LOG_DIR/drivers-linux-$TIMESTAMP.log" make_br "$OUT" linux-reconfigure
elif [[ "$METHOD" == linux-kernel-extensions ]]; then
    run_with_log "$LOG_DIR/drivers-linux-$TIMESTAMP.log" make_br "$OUT" linux-rebuild
fi
if [[ "$METHOD" == kernel-module ]]; then
    for driver in "${DRIVERS[@]}"; do
        run_with_log "$LOG_DIR/driver-$driver-$TIMESTAMP.log" make_br "$OUT" "$driver-rebuild"
    done
fi
run_with_log "$LOG_DIR/drivers-images-$TIMESTAMP.log" make_br "$OUT"
for driver in "${DRIVERS[@]}"; do
    if [[ "$MODE" == module ]]; then
        find "$modules_root" -type f -name "${driver//-/_}.ko" -print -quit | grep -q . || die "$driver.ko non installé dans le rootfs"
    else
        grep -qx "CONFIG_$(symbol "$driver")=y" "$LINUX_DIR/.config" || die "$driver n'est pas builtin dans .config"
    fi
done
printf '%s\n' "$fingerprint" >"$STAMP"
printf 'external=%s\ndrivers=%s\nmethod=%s\nmode=%s\ntarget=%s\n' "$EXTERNAL" "$DRIVER_LIST" "$METHOD" "$MODE" "$TARGET" >"$SELECTION"
ok "images reconstruites ; utiliser explicitement flash/QEMU, insmod/modprobe et les tests"
