#!/usr/bin/env bash
# shellcheck shell=bash
# state.sh - máquina de estados persistente.
# El fichero de estado es solo INFORMATIVO: la fase real SIEMPRE se deduce del sistema.

state_file() { printf '%s/state' "$CEI_STATE_DIR"; }

state_recorded() { sed -n 's/^phase=//p' "$(state_file)" 2>/dev/null | head -1; }

state_write() {
    local phase="$1" f; f="$(state_file)"
    [[ "$DRY_RUN" == 1 ]] && { debug "dry-run: no se escribe el estado ($phase)"; return 0; }
    local boot_id; boot_id="$(read_file "$CEI_PROC/sys/kernel/random/boot_id")"
    local content
    content="$(printf 'phase=%s\nupdated=%s\nboot_id=%s\nversion=%s\n' "$phase" "$(date -Is)" "$boot_id" "$CEI_VERSION")"
    if [[ -w "$CEI_STATE_DIR" ]] || { is_root && mkdir -p "$CEI_STATE_DIR" 2>/dev/null; }; then
        (umask 077; printf '%s\n' "$content" >"$f") 2>/dev/null || true
    elif priv_noninteractive_ok; then
        ro_root install -d -m 700 "$CEI_STATE_DIR" 2>/dev/null || true
        printf '%s\n' "$content" | ro_root tee "$f" >/dev/null 2>&1 || true
        ro_root chmod 600 "$f" 2>/dev/null || true
    fi
    _log "STATE → $phase"
    return 0
}

# Deduce la fase REAL a partir del sistema. Imprime el nombre de la fase.
state_detect() {
    local missing sb sm ca entry
    missing="$(eac_missing_pkgs 2>/dev/null || true)"
    if [[ -n "$missing" ]] || ! eac_tools_present; then echo DEPENDENCIES; return 0; fi

    sb="$(sb_enabled_raw)"; sm="$(sb_setupmode_raw)"; ca="$(sb_ca_state)"
    if [[ "$ca" == unknown ]]; then
        # Sin privilegios no se pueden leer las claves: si Secure Boot está activo y el
        # arranque EAC es válido, se asume registrada; si no, se asume ausente (conservador).
        if [[ "$sb" == 1 ]]; then ca=enrolled; else ca=missing; fi
    fi

    if [[ "$ca" != enrolled ]]; then
        if [[ "$sm" == 1 ]]; then echo KEY_ENROLLMENT; else echo WAITING_FOR_SETUP_MODE; fi
        return 0
    fi

    entry="$(bl_eac_entry_state)"
    if [[ "$entry" == missing ]]; then echo EAC_CONFIGURATION; return 0; fi
    if [[ "$sb" != 1 ]]; then echo WAITING_FOR_SECURE_BOOT; return 0; fi
    if ! eac_running_in_eac_boot; then echo WAITING_FOR_EAC_BOOT; return 0; fi

    local rc=0
    eac_status_capture || rc=$?
    if [[ $rc -eq 126 ]]; then echo VALIDATION; return 0; fi
    if [[ "$EAC_N_FAIL" -gt 0 ]]; then echo TROUBLESHOOTING; else echo COMPLETED; fi
}

state_describe() {
    case "$1" in
        AUDIT)                   echo "Auditoría del sistema" ;;
        BACKUP)                  echo "Copias de seguridad" ;;
        DEPENDENCIES)            echo "Faltan paquetes/herramientas oficiales" ;;
        WAITING_FOR_SETUP_MODE)  echo "Hay que poner el firmware en Setup Mode (acción en la BIOS)" ;;
        KEY_ENROLLMENT)          echo "Firmware en Setup Mode: listo para registrar claves (eac-setup)" ;;
        EAC_CONFIGURATION)       echo "Claves registradas: falta configurar la entrada de arranque EAC (eac-setup)" ;;
        WAITING_FOR_SECURE_BOOT) echo "Hay que ACTIVAR Secure Boot en la BIOS" ;;
        WAITING_FOR_EAC_BOOT)    echo "Todo configurado: falta arrancar en modo EAC (eac-setup boot)" ;;
        VALIDATION)              echo "En modo EAC: falta verificar con eac-status (necesita sudo)" ;;
        TROUBLESHOOTING)         echo "En modo EAC pero hay comprobaciones oficiales fallidas" ;;
        COMPLETED)               echo "Completado: todas las comprobaciones oficiales pasan" ;;
        *)                       echo "Fase desconocida" ;;
    esac
}

# Siguiente acción recomendada para una fase.
state_next_step() {
    case "$1" in
        DEPENDENCIES)            echo "Opción 2/3: instalar dependencias." ;;
        WAITING_FOR_SETUP_MODE)  echo "Opción 11 (reiniciar a la BIOS) y poner Setup Mode; después opción 3." ;;
        KEY_ENROLLMENT|EAC_CONFIGURATION) echo "Opción 3: ejecuta eac-setup." ;;
        WAITING_FOR_SECURE_BOOT) echo "Opción 11: activa Secure Boot en la BIOS; después opción 10." ;;
        WAITING_FOR_EAC_BOOT)    echo "Opción 10: reiniciar en modo EAC." ;;
        VALIDATION)              echo "Opción 4 con sudo para verificar." ;;
        TROUBLESHOOTING)         echo "Opción 5 (diagnóstico) / 7 (IOMMU) / 6 (reparar)." ;;
        COMPLETED)               echo "Nada pendiente." ;;
        *) echo "-" ;;
    esac
}
