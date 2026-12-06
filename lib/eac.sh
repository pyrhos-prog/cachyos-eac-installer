#!/usr/bin/env bash
# shellcheck shell=bash
# eac.sh - dependencias, herramientas oficiales (eac-setup / eac-status) y verificación.

EAC_SETUP_BIN="${EAC_SETUP_BIN:-eac-setup}"
EAC_STATUS_BIN="${EAC_STATUS_BIN:-eac-status}"
EAC_STATUS_OUT=""
EAC_N_OK=0; EAC_N_WARN=0; EAC_N_FAIL=0

eac_tools_present() { have "$EAC_SETUP_BIN" && have "$EAC_STATUS_BIN"; }

# Parámetros de cmdline exigidos: se leen de eac-setup para no desincronizarse.
eac_req() {
    local f req=""
    f="$(command -v "$EAC_SETUP_BIN" 2>/dev/null || true)"
    [[ -n "$f" && -r "$f" ]] && req="$(sed -n 's/^EAC_REQ="\(.*\)"$/\1/p' "$f" | head -1)"
    [[ -n "$req" ]] || req="lockdown=integrity lsm=landlock,lockdown,yama,integrity,bpf iommu.passthrough=0 intel_iommu=on module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1"
    printf '%s' "$req"
}

# ¿Estamos en el arranque EAC? (todos los parámetros presentes en la cmdline)
eac_running_in_eac_boot() {
    local cmd tok
    cmd="$(read_file "$CEI_PROC/cmdline")"
    for tok in $(eac_req); do
        [[ " $cmd " == *" $tok "* ]] || return 1
    done
    return 0
}

# Paquetes que eac-setup instala (verificado contra eac-setup de cachyos-settings 1.4.x).
eac_required_pkgs() {
    local installed; installed="$(pacman -Qq 2>/dev/null || true)"
    printf '%s\n' sbctl sbsigntools tpm2-tools efibootmgr cachyos-eac-signing-key linux-cachyos-eac systemd-boot-cachyos-signed
    if grep -q 'nvidia-580xx' <<<"$installed"; then
        echo linux-cachyos-eac-nvidia-580xx
    elif grep -q 'nvidia-open' <<<"$installed"; then
        echo linux-cachyos-eac-nvidia-open
    fi
    grep -qx 'zfs-utils' <<<"$installed" && echo linux-cachyos-eac-zfs
    grep -qx 'r8125-dkms' <<<"$installed" && echo linux-cachyos-eac-r8125
    return 0
}

eac_missing_pkgs() {
    local p
    while IFS= read -r p; do
        pacman -Qq "$p" >/dev/null 2>&1 || printf '%s\n' "$p"
    done < <(eac_required_pkgs)
}

eac_nvidia_warning() {
    local installed; installed="$(pacman -Qq 2>/dev/null || true)"
    if hw_has_nvidia && ! grep -Eq 'linux-cachyos-eac-nvidia-(open|580xx)' <<<"$installed"; then
        if ! grep -Eq 'nvidia-(open|580xx)' <<<"$installed"; then
            warn "NVIDIA detectada pero no hay paquete nvidia-open/580xx del kernel normal: eac-setup no puede deducir el driver EAC."
            note "RTX 20xx o más nueva → linux-cachyos-eac-nvidia-open ; GTX 9xx/10xx → linux-cachyos-eac-nvidia-580xx"
            note "El EAC no admite DKMS. Instálalo tú y vuelve a ejecutar el instalador."
        fi
    fi
}

# ---------- Fase 2: dependencias ----------
eac_install_deps() {
    title "Fase 2 · Dependencias"
    local missing=() p
    while IFS= read -r p; do [[ -n "$p" ]] && missing+=("$p"); done < <(eac_missing_pkgs)
    eac_nvidia_warning

    if [[ ${#missing[@]} -eq 0 ]]; then
        ok "Todos los paquetes necesarios ya están instalados"
    else
        info "Faltan: ${missing[*]}"
        # Nunca 'pacman -Sy' suelto (actualización parcial): si la base de datos no los
        # conoce, se ofrece un -Syu completo.
        local unknown=()
        for p in "${missing[@]}"; do pacman -Si "$p" >/dev/null 2>&1 || unknown+=("$p"); done
        if [[ ${#unknown[@]} -gt 0 ]]; then
            warn "La base de datos local de pacman no conoce: ${unknown[*]}"
            note "Hace falta actualizar el sistema completo (nunca una sincronización parcial)."
            if confirm "¿Ejecutar 'pacman -Syu' ahora?"; then
                run_mut "actualización completa" pacman -Syu || { fail "pacman -Syu falló"; return 1; }
            else
                action "Ejecuta 'sudo pacman -Syu' y repite el instalador."; return 1
            fi
        fi
        if confirm "¿Instalar ${missing[*]}?"; then
            run_mut "instalar dependencias" pacman -S --needed "${missing[@]}" \
                || { fail "La instalación de paquetes falló. Revisa el log y reintenta."; return 1; }
            ok "Dependencias instaladas"
        else
            skip "Instalación de dependencias cancelada"; return 1
        fi
    fi

    if ! eac_tools_present; then
        fail "No existen eac-setup / eac-status (paquete cachyos-settings ≥ 1.4.4)."
        action "Actualiza con 'sudo pacman -Syu' y repite."
        return 1
    fi
    ok "Herramientas oficiales eac-setup y eac-status disponibles"
    note "No se sustituye ni elimina el kernel convencional."
    return 0
}

# ---------- eac-setup / arranque ----------
eac_run_setup() {
    title "Fases 3-4 · Configuración oficial (eac-setup)"
    eac_tools_present || { fail "eac-setup no está instalado"; return 1; }
    info "eac-setup es idempotente: comprueba cada paso y solo hace lo que falta."
    local bm; bm="$(bl_detect)"
    note "Registra la CA de CachyOS (+ claves de Microsoft y sbctl), firma tu cargador"
    note "($(bl_pretty "$bm")) y los kernels normales con tu clave, e instala systemd-boot firmado."
    if bl_uses_firmware_entry "$bm"; then
        note "Crea una entrada UEFI aparte «CachyOS EAC»; $(bl_pretty "$bm") sigue siendo el predeterminado."
    else
        note "Añade la entrada «CachyOS (EAC)» a tu systemd-boot."
    fi
    note "No toca Windows Boot Manager."
    note "El kernel EAC conserva la firma oficial (no se re-firma con claves propias)."
    if [[ "$DRY_RUN" != 1 ]] && ! is_root; then
        info "Se te pedirá la contraseña de $(priv_name)."
    fi
    confirm_strict "¿Ejecutar 'eac-setup' ahora? (puede registrar certificados en el firmware)" || { skip "eac-setup cancelado"; return 1; }
    # Sin -y: eac-setup pide sus propias confirmaciones antes de enrolar claves.
    # sudo limpia el entorno: EAC_BOOT_MANAGER se pasa explícitamente con env.
    if [[ -n "${EAC_BOOT_MANAGER:-}" ]]; then
        run_mut "eac-setup oficial" env "EAC_BOOT_MANAGER=$EAC_BOOT_MANAGER" "$EAC_SETUP_BIN"
    else
        run_mut "eac-setup oficial" "$EAC_SETUP_BIN"
    fi
}

eac_boot_now() {
    title "Fase 6 · Arranque en modo EAC (oficial)"
    eac_tools_present || { fail "eac-setup no está instalado"; return 1; }
    local st; st="$(bl_eac_entry_state)"
    case "$st" in
        missing) fail "No hay entrada de arranque EAC válida. Ejecuta primero la instalación (eac-setup)."; return 1 ;;
        unknown) warn "No puedo verificar la entrada EAC sin root; eac-setup boot la comprobará." ;;
        ready)   ok "Entrada de arranque EAC presente" ;;
    esac
    if ! sb_is_enabled; then
        warn "Secure Boot sigue DESACTIVADO: el juego no pasará las comprobaciones en ese arranque."
        confirm_strict "¿Arrancar en modo EAC igualmente?" || { skip "Cancelado"; return 1; }
    fi
    info "Esto reinicia el PC UNA vez en modo EAC; el siguiente arranque vuelve a ser el normal."
    bl_wrong_entry_hint "$(bl_detect)"
    confirm_strict "¿Reiniciar ahora en modo EAC?" || { skip "Reinicio cancelado"; return 1; }
    run_mut "reinicio en modo EAC" "$EAC_SETUP_BIN" boot
}

# ---------- Fase 7: verificación ----------
eac_status_capture() {
    local rc=0 out
    out="$(ro_root "$EAC_STATUS_BIN" 2>&1)" || rc=$?
    if [[ $rc -eq 126 ]]; then EAC_STATUS_OUT=""; return 126; fi
    EAC_STATUS_OUT="$(strip_ansi <<<"$out")"
    EAC_N_OK="$(grep -c '^\[ OK \]' <<<"$EAC_STATUS_OUT" || true)"
    EAC_N_WARN="$(grep -c '^\[WARN\]' <<<"$EAC_STATUS_OUT" || true)"
    EAC_N_FAIL="$(grep -c '^\[FAIL\]' <<<"$EAC_STATUS_OUT" || true)"
    return 0
}

eac_explain() {
    local l="${1,,}"
    case "$l" in
        *"secure boot is disabled"*) note "→ Activa Secure Boot en la BIOS (ver «Fase 5»). Con el instalador: opción 2/3." ;;
        *"setup mode"*)              note "→ Las claves aún no están activas. Tras registrarlas, activa Secure Boot en la BIOS (System Mode: User)." ;;
        *"no tpm 2.0"*)              note "→ Activa el TPM en la BIOS (AMD fTPM / Intel PTT / «Security Device Support»)." ;;
        *"pcr bank"*)                note "→ Activa el banco SHA-256 del TPM en la BIOS." ;;
        *"is not enrolled"*|*"is missing, install"*) note "→ Falta la CA de EAC: instala cachyos-eac-signing-key y ejecuta eac-setup (con el firmware en Setup Mode)." ;;
        *"is not the one from"*)     note "→ Hay un certificado con el mismo nombre pero distinto. Re-registra con eac-setup." ;;
        *" has "*" signatures"*|*"database key"*) note "→ Un fichero oficial fue re-firmado con tu clave. Ejecuta: sudo pacman -Syu && sudo eac-setup (opción «Reparar»)." ;;
        *"is not signed by cachyos"*) note "→ Reinstala: sudo pacman -S linux-cachyos-eac systemd-boot-cachyos-signed y ejecuta eac-setup." ;;
        *"eac kernel is missing"*)   note "→ sudo pacman -S linux-cachyos-eac" ;;
        *"copy of the eac kernel"*)  note "→ Ejecuta: sudo eac-setup (actualiza la copia del kernel en la ESP)." ;;
        *"options are missing from the kernel command line"*|*"is missing from the kernel command line"*|*"lockdown is not"*|*"module signatures are not"*|*"kexec is not"*|*"bpf lsm is not"*)
                                     note "→ Arrancaste la entrada equivocada. Usa la opción «Reiniciar en modo EAC» (eac-setup boot)." ;;
        *"iommu is bypassed by the amd gpu"*) note "→ Aviso conocido: el kernel deja las GPU AMD en dominio identity. eac-status ya lo tolera como WARN." ;;
        *"iommu is bypassed"*)       note "→ Dispositivo en dominio IOMMU «identity». Ejecuta la opción «Diagnosticar IOMMU» para analizarlo (puede ser un falso positivo conocido)." ;;
        *"iommu is disabled"*|*"passthrough mode"*) note "→ Activa IOMMU en la BIOS (AMD: IOMMU/AMD-Vi; Intel: VT-d) y arranca el modo EAC." ;;
        *"btf"*)                     note "→ Usa el kernel linux-cachyos-eac actualizado." ;;
        *"acpi tables"*)             note "→ sudo pacman -Syu para actualizar el kernel EAC." ;;
        *"was not verified by"*|*"event log could not be read"*) note "→ El firmware no registró la CA. Ver docs/TROUBLESHOOTING.md (MSI/otras placas) y reintenta tras 'eac-setup boot'." ;;
        *) ;;
    esac
}

eac_verify() {
    title "Fase 7 · Verificación (eac-status oficial)"
    local rc=0
    eac_status_capture || rc=$?
    if [[ $rc -eq 126 ]]; then
        warn "Sin privilegios para ejecutar eac-status. Ejecuta: $(priv_name) $0 --check"
        return 126
    fi
    local line
    while IFS= read -r line; do
        case "$line" in
            "[ OK ]"*)  ok "${line#\[ OK \] }" ;;
            "[WARN]"*)  warn "${line#\[WARN\] }"; eac_explain "$line" ;;
            "[FAIL]"*)  fail "${line#\[FAIL\] }"; eac_explain "$line" ;;
            "") ;;
            *) info "$line" ;;
        esac
    done <<<"$EAC_STATUS_OUT"
    echo
    info "Resultado: $EAC_N_OK correctas · $EAC_N_WARN avisos · $EAC_N_FAIL fallos (recuento dinámico de esta versión de eac-status)"
    if [[ "$EAC_N_FAIL" -eq 0 ]]; then
        ok "Todas las comprobaciones oficiales pasan."
        note "Ojo: que eac-status esté en verde es compatibilidad TÉCNICA del sistema; no garantiza"
        note "que cada juego (Fortnite u otros) esté soportado o funcione con EAC en Linux."
        return 0
    fi
    return 1
}
