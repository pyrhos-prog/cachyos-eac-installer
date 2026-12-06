#!/usr/bin/env bash
# shellcheck shell=bash
# bootloader.sh - cargador de arranque, entradas UEFI y ficheros EAC de la ESP.
#
# Replica la lógica de eac-setup (cachyos-settings) para los 4 cargadores soportados:
#   systemd-boot      → la entrada EAC va en el propio systemd-boot (sin entrada UEFI aparte);
#                       «eac-setup boot» usa «systemctl reboot --boot-loader-entry».
#   Limine/rEFInd/GRUB → systemd-boot firmado en ESP/EFI/cachyos-eac + entrada UEFI «CachyOS EAC»
#                       que se arranca una vez con BootNext. El cargador principal sigue siendo el predeterminado.

ESP=""
bl_init_esp() { ESP="$(hw_esp_path 2>/dev/null || true)"; }

# test de fichero con root de solo lectura: 0 existe, 1 no existe, 126 desconocido
ro_test() { ro_root test "$@" 2>/dev/null; }

# Igual que boot_manager_of() de eac-setup.
bl_manager_of_label() {
    case "${1,,}" in
        *cachyos-eac*) ;;
        *limine*) echo limine ;;
        *refind*) echo refind ;;
        *grub*) echo grub ;;
        *systemd*) echo systemd-boot ;;
    esac
}

# Imprime: limine | refind | grub | systemd-boot | unknown | ambiguous:<a>,<b>
# Orden (como eac-setup): EAC_BOOT_MANAGER, la entrada que arrancó el sistema / la primera de
# BootOrder, y si no lo dicen, los cargadores instalados en disco.
bl_detect() {
    bl_init_esp
    if [[ -n "${EAC_BOOT_MANAGER:-}" ]]; then echo "$EAC_BOOT_MANAGER"; return 0; fi
    local num found entries
    entries="$(efibootmgr 2>/dev/null || true)"
    while IFS= read -r num; do
        [[ -n "$num" ]] || continue
        found="$(bl_manager_of_label "$(grep "^Boot$num" <<<"$entries" || true)")"
        if [[ -n "$found" ]]; then echo "$found"; return 0; fi
    done < <(sed -n 's/^BootCurrent: \([0-9A-F]\{4\}\)$/\1/p; s/^BootOrder: \([0-9A-F]\{4\}\).*/\1/p' <<<"$entries")
    local -a installed=()
    if [[ -f "$CEI_ETC/default/limine" ]] && [[ -n "$ESP" ]] && ro_test -f "$ESP/limine.conf"; then installed+=(limine); fi
    if [[ -n "$ESP" ]] && ro_test -f "$ESP/EFI/refind/refind_x64.efi"; then installed+=(refind); fi
    if [[ -d "${CEI_BOOT_DIR:-/boot}/grub" ]]; then installed+=(grub); fi
    if [[ -n "$ESP" ]] && ro_test -f "$ESP/EFI/systemd/systemd-bootx64.efi"; then installed+=(systemd-boot); fi
    case "${#installed[@]}" in
        0) echo unknown ;;
        1) echo "${installed[0]}" ;;
        *) local IFS=,; echo "ambiguous:${installed[*]}" ;;
    esac
}

bl_pretty() {
    case "$1" in
        limine) echo Limine ;; refind) echo rEFInd ;; grub) echo GRUB ;; systemd-boot) echo systemd-boot ;;
        ambiguous:*) echo "varios (${1#ambiguous:})" ;; *) echo desconocido ;;
    esac
}

# ¿Usa la entrada UEFI aparte «CachyOS EAC»?  (todos menos systemd-boot)
bl_uses_firmware_entry() { [[ "$1" != systemd-boot ]]; }

bl_limine_uki_enabled() { grep -Eq '^[[:space:]]*ENABLE_UKI[[:space:]]*=[[:space:]]*"?yes' "$CEI_ETC/default/limine" 2>/dev/null; }

# Número (XXXX) de la entrada de firmware "CachyOS EAC" (activa o no).
bl_eac_firmware_entry() {
    have efibootmgr || return 0
    efibootmgr 2>/dev/null | sed -n 's/^Boot\([0-9A-Fa-f]\{4\}\)\*\{0,1\}[[:space:]]\{1,2\}CachyOS EAC.*/\1/p' | head -1
}

bl_boot_order() { efibootmgr 2>/dev/null | sed -n 's/^BootOrder: //p'; }
bl_boot_current() { efibootmgr 2>/dev/null | sed -n 's/^BootCurrent: //p'; }
bl_first_boot_label() {
    local first; first="$(bl_boot_order | cut -d, -f1)"
    [[ -n "$first" ]] && efibootmgr 2>/dev/null | sed -n "s/^Boot${first}\*\{0,1\}[[:space:]]\{1,2\}//p" | cut -f1
}

# ¿Está lista la entrada EAC? ready | missing | unknown
# Misma condición que «eac-setup boot»: siempre loader/entries/cachyos-eac.conf; y si existe
# ESP/EFI/cachyos-eac (Limine/rEFInd/GRUB), además la entrada UEFI «CachyOS EAC».
bl_eac_entry_state() {
    bl_init_esp
    local fw rc=0 rc2=0
    fw="$(bl_eac_firmware_entry)"
    if [[ -z "$ESP" ]]; then
        if [[ -n "$fw" ]]; then echo unknown; else echo missing; fi
        return 0
    fi
    ro_test -f "$ESP/loader/entries/cachyos-eac.conf" || rc=$?
    if [[ $rc -eq 126 ]]; then
        if [[ -n "$fw" ]]; then echo unknown; else echo missing; fi
        return 0
    fi
    [[ $rc -eq 0 ]] || { echo missing; return 0; }
    ro_test -d "$ESP/EFI/cachyos-eac" || rc2=$?
    if [[ $rc2 -eq 0 ]]; then
        # modo Limine/rEFInd/GRUB
        if [[ -n "$fw" ]] && ro_test -f "$ESP/EFI/cachyos-eac/systemd-bootx64.efi"; then echo ready; else echo missing; fi
    else
        # modo systemd-boot: basta la entrada en loader/entries
        echo ready
    fi
}

bl_describe() {
    local kind; kind="$(bl_detect)"
    if [[ "$kind" == ambiguous:* || "$kind" == unknown ]]; then
        warn "Cargador principal: $(bl_pretty "$kind") (ESP: ${ESP:-no detectada})"
    else
        ok "Cargador principal: $(bl_pretty "$kind") (ESP: ${ESP:-no detectada})"
    fi
    local first; first="$(bl_first_boot_label)"
    [[ -n "$first" ]] && info "Primera entrada de BootOrder: $first"
    if has_windows; then ok "Windows Boot Manager presente (no se toca)"; else info "No se detecta Windows Boot Manager"; fi
    if [[ "$kind" == limine ]]; then
        if bl_limine_uki_enabled; then fail "ENABLE_UKI=yes en /etc/default/limine (EAC no lo admite)"; else ok "Limine sin UKI"; fi
    fi
    return 0
}

# Consejo de «no arranques esto a mano» según el cargador.
bl_wrong_entry_hint() {
    case "$1" in
        systemd-boot) note "En el menú de systemd-boot elige «CachyOS (EAC)», no «linux-cachyos-eac»." ;;
        grub)         note "En GRUB no arranques «linux-cachyos-eac» directamente (no pasa las comprobaciones)." ;;
        *)            note "No arranques el kernel EAC desde el menú de $(bl_pretty "$1"): no pasa las comprobaciones." ;;
    esac
}
