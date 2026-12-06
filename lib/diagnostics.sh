#!/usr/bin/env bash
# shellcheck shell=bash
# diagnostics.sh - auditoría (fase 0), estado, diagnóstico, reparación y flujo de instalación.

# ---------- Comprobaciones previas ----------
# Reproduce las condiciones en las que eac-setup se detiene, para explicarlas ANTES de ejecutarlo.
# Deja en PF_BLOCKERS el número de problemas que impiden continuar.
PF_BLOCKERS=0
_pf_block() { fail "$1"; shift; local n; for n in "$@"; do note "$n"; done; PF_BLOCKERS=$((PF_BLOCKERS+1)); }

preflight() {
    PF_BLOCKERS=0
    title "Comprobaciones previas"
    is_arch_based || _pf_block "No es un sistema basado en Arch Linux."

    if cachyos_repo_configured; then
        ok "Repositorio [cachyos] configurado"
        if ! is_cachyos; then
            warn "Arch Linux con repositorios de CachyOS (no CachyOS)."
            note "eac-setup viene en el paquete cachyos-settings, que además aplica ajustes de sistema"
            note "de CachyOS (sysctl, udev, etc.). Revísalo antes: pacman -Si cachyos-settings"
        fi
    else
        _pf_block "Falta el repositorio [cachyos] en pacman." \
            "cachyos-settings (eac-setup), cachyos-eac-signing-key y systemd-boot-cachyos-signed solo están ahí." \
            "Guía oficial para añadirlo a Arch: https://wiki.cachyos.org/features/optimized_repos/" \
            "Aviso de la wiki: [cachyos] incluye un pacman modificado. Este instalador NO añade repos por ti."
    fi

    if is_uefi; then ok "Arranque UEFI"; else _pf_block "El sistema no arrancó en modo UEFI." "Cambia a UEFI (sin CSM) en la BIOS; puede requerir reinstalar el cargador."; fi
    if tpm2_present; then ok "TPM 2.0"; else _pf_block "No se encuentra TPM 2.0." "Actívalo en la BIOS (AMD fTPM / Intel PTT / «Security Device Support»)."; fi
    if iommu_acpi_present; then ok "IOMMU expuesto por el firmware"; else _pf_block "El IOMMU está desactivado en la BIOS." "Actívalo: AMD «IOMMU»/«AMD-Vi», Intel «VT-d»."; fi
    if booted_from_snapshot; then _pf_block "Has arrancado desde un snapshot." "Arranca tu sistema normal antes de configurar EAC."; fi
    if ! is_root && [[ -z "$(priv_cmd)" ]]; then _pf_block "No hay sudo ni doas." "Instala uno de ellos o ejecuta el instalador como root."; fi

    bl_init_esp
    if [[ -n "$ESP" ]]; then ok "ESP: $ESP"; else _pf_block "No se encuentra la partición EFI (ESP) montada." "Debe estar montada (normalmente en /boot, /efi o /boot/efi)."; fi

    local bm; bm="$(bl_detect)"
    case "$bm" in
        unknown) _pf_block "No se detecta un cargador soportado." "eac-setup soporta systemd-boot, Limine, rEFInd y GRUB." ;;
        ambiguous:*) _pf_block "Hay varios cargadores instalados (${bm#ambiguous:})." \
                        "Indica el que usas, p. ej.:  EAC_BOOT_MANAGER=${bm#ambiguous:} $0 --install" ;;
        *) ok "Cargador: $(bl_pretty "$bm")" ;;
    esac
    case "$bm" in
        limine) if bl_limine_uki_enabled; then _pf_block "ENABLE_UKI=yes en /etc/default/limine: EAC no lo admite." "Pon ENABLE_UKI=no y ejecuta: sudo limine-update"; fi ;;
        systemd-boot|refind)
            if [[ -n "$ESP" && "$ESP" != /boot ]]; then _pf_block "Con $(bl_pretty "$bm") la ESP debe estar montada en /boot (está en $ESP)."; fi ;;
        grub)
            warn "El soporte de GRUB en eac-setup es experimental (según el propio eac-setup)."
            if boot_is_encrypted; then _pf_block "/boot está cifrado: no soportado con GRUB (el initramfs se copia a la ESP sin cifrar)."; fi ;;
    esac

    if has_luks; then
        if luks_tpm_bound; then warn "Disco LUKS ligado al TPM: tras cambiar claves de Secure Boot pedirá la contraseña. Tenla a mano."
        else info "Disco LUKS detectado (no ligado al TPM): no debería verse afectado."; fi
    fi
    has_bitlocker && warn "BitLocker detectado: ten la clave de recuperación antes de tocar el firmware."
    have lspci || warn "lspci no está instalado (paquete pciutils): el diagnóstico de GPU/IOMMU será limitado."

    if [[ $PF_BLOCKERS -eq 0 ]]; then ok "Sin bloqueos previos"; else action "$PF_BLOCKERS problema(s) a resolver antes de continuar."; fi
    return 0
}

# ---------- Fase 0: auditoría (SOLO LECTURA) ----------
audit_system() {
    title "Fase 0 · Auditoría del sistema (solo lectura)"
    local v

    info "Sistema: $(hw_os) · kernel $(hw_kernel) · $(hw_arch)"
    if [[ "$(hw_kernel)" == *eac* ]]; then
        if eac_running_in_eac_boot; then ok "Arrancado en el kernel EAC con los parámetros requeridos"
        else warn "Kernel EAC en ejecución pero SIN los parámetros requeridos (¿lo arrancaste desde el menú del cargador en vez de con «eac-setup boot»?)"; fi
    else
        info "Kernel normal en ejecución (el modo EAC es un arranque aparte)"
    fi
    info "Placa: $(hw_board_vendor) $(hw_board_name) · BIOS $(hw_bios_version) ($(hw_bios_date))"
    info "CPU: $(hw_cpu_model) [$(hw_cpu_vendor)]"
    v="$(hw_gpus)"; if [[ -n "$v" ]]; then while IFS= read -r l; do info "GPU: $l"; done <<<"$v"; fi
    v="$(hw_gpu_drivers | tr '\n' ' ')"; [[ -n "$v" ]] && info "Paquetes de driver: $v"

    if is_uefi; then ok "Modo UEFI"; else fail "No arrancado en UEFI"; fi
    bl_init_esp
    if [[ -n "$ESP" ]]; then ok "ESP en $ESP ($(hw_esp_source "$ESP"))"; else warn "No se detecta la ESP (vfat montada en /boot, /efi o /boot/efi)"; fi
    bl_describe

    local e; e="$(bl_eac_firmware_entry)"
    if [[ -n "$e" ]]; then ok "Entrada UEFI «CachyOS EAC»: Boot$e"; else info "Aún no existe la entrada UEFI «CachyOS EAC»"; fi
    info "BootOrder: $(bl_boot_order)  (actual: $(bl_boot_current))"

    # Secure Boot
    local en sm cls; en="$(sb_enabled_raw)"; sm="$(sb_setupmode_raw)"
    case "$en" in 1) ok "Secure Boot: activado" ;; 0) info "Secure Boot: desactivado" ;; *) warn "Secure Boot: no legible" ;; esac
    case "$sm" in 1) info "Setup Mode: ACTIVADO" ;; 0) ok "Setup Mode: desactivado" ;; *) warn "Setup Mode: no legible" ;; esac
    cls="$(sb_classify)"; info "Escenario de claves: ${cls%%|*} (${cls#*|})"
    if [[ "$(sb_vendor_keys_duplicated)" == 1 ]]; then
        warn "«Vendor Keys» muestra builtin-db DUPLICADO: riesgo de «Secure Boot Violation» en Gigabyte/ASUS."
        note "Solución: re-entrar en Setup Mode (borrar claves en BIOS) y registrar SIN --firmware-builtin."
    fi

    # TPM / IOMMU
    if tpm2_present; then ok "TPM 2.0 presente"; else fail "No se detecta TPM 2.0"; fi
    local banks; banks="$(tpm2_pcr_banks)"
    if [[ -n "$banks" ]]; then info "Bancos PCR: $banks"; else note "Bancos PCR: sin privilegios para leerlos (se comprueba con eac-status)"; fi
    if iommu_acpi_present; then ok "IOMMU expuesto por el firmware (IVRS/DMAR)"; else fail "IOMMU no expuesto por el firmware"; fi
    if iommu_active; then info "Grupos IOMMU activos: $(find "$CEI_SYS/kernel/iommu_groups" -mindepth 1 -maxdepth 1 | wc -l)"; fi

    # Paquetes y firmas
    local p; for p in $(eac_required_pkgs); do
        if pacman -Qq "$p" >/dev/null 2>&1; then ok "paquete $p"; else info "falta el paquete $p"; fi
    done
    if eac_tools_present; then ok "eac-setup y eac-status disponibles"; else warn "eac-setup/eac-status no disponibles"; fi
    info "Firmas de cargadores/kernels: las verifica eac-status (fase 7)"

    has_bitlocker && warn "BitLocker detectado: ten la clave de recuperación antes de tocar el firmware."
    info "Espacio libre en /: $(free_space_mb /) MiB · en ESP: $( [[ -n "$ESP" ]] && free_space_mb "$ESP" || echo '?') MiB"
    if repo_reachable; then ok "Repositorios oficiales alcanzables"; else warn "No se pudo contactar con el mirror (sin red o sin curl)"; fi
    preflight
    return 0
}

# ---------- Estado ----------
status_show() {
    title "Estado actual"
    local real rec
    real="$(state_detect)"; rec="$(state_recorded)"
    info "Fase REAL (deducida del sistema): ${C_BLD}$real${C_RST} — $(state_describe "$real")"
    [[ -n "$rec" ]] && info "Última fase registrada en disco: $rec$([[ "$rec" != "$real" ]] && echo ' (no coincide: manda el sistema real)')"
    action_hint="$(state_next_step "$real")"
    info "Siguiente paso: $action_hint"
    if ! priv_noninteractive_ok; then
        note "Sin privilegios no se pueden leer las claves ni ejecutar eac-status: ejecuta con '$(priv_name)' para un estado exacto."
    fi
    [[ "$DRY_RUN" != 1 ]] && state_write "$real"
    return 0
}

# ---------- Diagnóstico general ----------
diagnose() {
    title "Diagnóstico"
    local rc=0
    eac_verify || rc=$?
    echo
    info "Comprobaciones adicionales:"
    # entrada equivocada
    if [[ "$(hw_kernel)" == *eac* ]] && ! eac_running_in_eac_boot; then
        fail "Estás en el kernel EAC pero sin los parámetros: arrancaste la entrada equivocada."
        note "→ Reinicia con la opción 10 (eac-setup boot)."; bl_wrong_entry_hint "$(bl_detect)"
    fi
    # Limine/UKI
    [[ "$(bl_detect)" == limine ]] && bl_limine_uki_enabled && fail "ENABLE_UKI=yes: ponlo a 'no' en /etc/default/limine y ejecuta limine-update."
    # entrada de firmware
    case "$(bl_eac_entry_state)" in
        ready)   ok "Entrada de arranque EAC lista" ;;
        missing) warn "Falta la entrada de arranque EAC → opción 6 (reparar) o 3." ;;
        *)       info "No puedo comprobar la entrada EAC sin privilegios." ;;
    esac
    # BootOrder: no debe empezar por EAC
    local first; first="$(bl_first_boot_label)"
    if [[ "$first" == *"CachyOS EAC"* ]]; then warn "«CachyOS EAC» es la PRIMERA entrada de BootOrder: arrancará siempre en modo EAC."; fi
    # claves duplicadas
    [[ "$(sb_vendor_keys_duplicated)" == 1 ]] && fail "Claves de fábrica duplicadas (builtin-db repetido) → ver docs/GIGABYTE.md"
    # IOMMU
    if grep -q 'IOMMU is bypassed by' <<<"$EAC_STATUS_OUT" 2>/dev/null; then
        info "Hay un fallo de IOMMU: usa la opción 7 (--diagnose-iommu)."
    fi
    return "$rc"
}

# ---------- Reparación ----------
repair() {
    title "Reparar configuración"
    info "Reparar = copia de seguridad + dependencias + 'eac-setup' (idempotente: solo rehace lo que falta)."
    preflight
    if [[ $PF_BLOCKERS -gt 0 ]]; then fail "Resuelve primero lo marcado como [FAIL]."; return 1; fi
    confirm "¿Continuar?" || { skip "Cancelado"; return 1; }
    backup_create || return 1
    eac_install_deps || return 1
    eac_run_setup || return 1
    state_write "$(state_detect)"
    eac_verify || true
    return 0
}

show_logs() {
    title "Logs"
    local f="${LOG_FILE:-}"
    [[ -n "$f" && -r "$f" ]] || f="$CEI_STATE_DIR/logs/setup.log"
    [[ -r "$f" ]] || f="${XDG_STATE_HOME:-${HOME:-/tmp}/.local/state}/cachyos-eac-setup/setup.log"
    if [[ -r "$f" ]]; then info "Fichero: $f"; tail -n 60 "$f"; else info "Todavía no hay logs."; fi
}

# ---------- BIOS ----------
reboot_firmware() {
    title "Reiniciar en la BIOS"
    local ph; ph="$(state_detect)"
    case "$ph" in
        WAITING_FOR_SETUP_MODE|KEY_ENROLLMENT) sb_show_setup_mode_instructions ;;
        *) sb_show_enable_instructions ;;
    esac
    confirm_strict "¿Reiniciar AHORA en la configuración del firmware?" || { skip "Reinicio cancelado"; return 1; }
    run_mut "reinicio al firmware" systemctl reboot --firmware-setup
}

# ---------- Flujo de instalación / reanudación ----------
# Avanza por las fases no bloqueantes y se detiene en las que requieren acción humana.
flow_install() {
    local resume="${1:-0}" phase prev="" backed=0
    if [[ "$resume" == 1 ]]; then title "Reanudar instalación"; else title "Instalación"; fi
    local rec; rec="$(state_recorded)"
    [[ -n "$rec" ]] && info "Última fase registrada: $rec (se verifica contra el estado real)"
    preflight
    if [[ $PF_BLOCKERS -gt 0 ]]; then
        state_write AUDIT
        fail "No se puede continuar hasta resolver lo marcado como [FAIL]. Después: $0 --resume"
        return 1
    fi

    for _ in 1 2 3 4 5; do
        phase="$(state_detect)"
        info "Fase real: ${C_BLD}$phase${C_RST} — $(state_describe "$phase")"
        state_write "$phase"
        [[ "$phase" == "$prev" ]] && { warn "Sin progreso en la fase $phase; me detengo para evitar bucles."; break; }
        prev="$phase"
        case "$phase" in
            DEPENDENCIES)
                [[ $backed == 0 ]] && { backup_create || return 1; backed=1; }
                eac_install_deps || return 1 ;;
            WAITING_FOR_SETUP_MODE)
                action "Hay que poner el firmware en Setup Mode (la BIOS puede pedirte acciones manuales)."
                sb_show_setup_mode_instructions
                note "Cuando lo hayas hecho, vuelve a ejecutar:  $0 --resume"
                note "Para reiniciar a la BIOS ahora: opción 11 del menú / $0 --bios"
                return 0 ;;
            KEY_ENROLLMENT|EAC_CONFIGURATION)
                [[ $backed == 0 ]] && { backup_create || return 1; backed=1; }
                if hw_is_gigabyte; then
                    info "Placa Gigabyte/AORUS: eac-setup ya evita --firmware-builtin (claves duplicadas)."
                fi
                eac_run_setup || return 1 ;;
            WAITING_FOR_SECURE_BOOT)
                action "Activa Secure Boot en la BIOS."
                sb_show_enable_instructions
                note "Después: $0 --boot-eac"
                return 0 ;;
            WAITING_FOR_EAC_BOOT)
                action "Falta arrancar en modo EAC."
                note "Ejecuta:  $0 --boot-eac   (opción 10). El reinicio siempre te lo pregunto."
                return 0 ;;
            VALIDATION|TROUBLESHOOTING)
                local vrc=0
                eac_verify || vrc=$?
                if [[ $vrc -eq 126 ]]; then return 126; fi
                if [[ $vrc -ne 0 ]]; then
                    warn "Hay comprobaciones fallidas: usa --diagnose y --diagnose-iommu."
                    state_write TROUBLESHOOTING; return 1
                fi
                state_write COMPLETED; return 0 ;;
            COMPLETED)
                ok "Instalación COMPLETADA: todas las comprobaciones oficiales pasan."
                note "Compatibilidad técnica ≠ soporte garantizado de cada juego."
                return 0 ;;
        esac
    done
    return 0
}
