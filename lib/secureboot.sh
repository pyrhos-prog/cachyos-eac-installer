#!/usr/bin/env bash
# shellcheck shell=bash
# secureboot.sh - estado de Secure Boot / claves y guías de BIOS (solo lectura + texto).

SB_DB_KEY="${CEI_SBCTL_DIR:-/var/lib/sbctl}/keys/db/db.key"

sb_status_text() { local o rc=0; o="$(ro_root sbctl status 2>/dev/null)" || rc=$?; [[ $rc -eq 0 ]] || return "$rc"; strip_ansi <<<"$o"; }
sb_is_enabled()      { [[ "$(sb_enabled_raw)" == 1 ]]; }
sb_in_setup_mode()   { [[ "$(sb_setupmode_raw)" == 1 ]]; }

# enrolled | missing | unknown (unknown = sin privilegios para leer las claves)
sb_ca_state() {
    local out rc=0
    out="$(ro_root sbctl list-enrolled-keys 2>/dev/null)" || rc=$?
    if [[ $rc -ne 0 ]]; then echo unknown; return 0; fi
    if grep -q 'CachyOS EAC CA' <<<"$out"; then echo enrolled; else echo missing; fi
}

# Imprime 1 si en "Vendor Keys" de sbctl aparece builtin-db repetido (claves duplicadas).
sb_vendor_keys_duplicated() {
    local st line n
    st="$(sb_status_text)" || { echo unknown; return 0; }
    line="$(grep -i 'vendor keys' <<<"$st" | head -1)"
    n="$(grep -o 'builtin-db' <<<"$line" | wc -l)"
    if [[ "$n" -gt 1 ]]; then echo 1; else echo 0; fi
}

sb_sbctl_installed_flag() {
    local st; st="$(sb_status_text)" || return 2
    grep -i 'installed' <<<"$st" | grep -qi 'is installed' && ! grep -i 'installed' <<<"$st" | grep -qi 'not installed'
}

# Clasifica en los 5 escenarios. Imprime "<n>|<etiqueta>".
sb_classify() {
    local en sm ca
    en="$(sb_enabled_raw)"; sm="$(sb_setupmode_raw)"; ca="$(sb_ca_state)"
    if [[ -z "$en" ]]; then echo "0|sin_efi_o_variables_ilegibles"; return 0; fi
    if [[ "$en" == 1 ]]; then
        case "$ca" in
            enrolled) echo "3|activado_con_certificados_validos" ;;
            missing)  echo "4|activado_con_certificados_incompatibles" ;;
            *)        echo "3|activado_certificados_sin_verificar(necesita_root)" ;;
        esac
        return 0
    fi
    if [[ "$sm" == 1 ]]; then echo "2|desactivado_y_setup_mode_activado"; return 0; fi
    if [[ "$ca" == enrolled ]] && ! ro_root test -f "$SB_DB_KEY"; then echo "5|claves_parcialmente_registradas"; return 0; fi
    if [[ "$ca" == missing ]] && sb_sbctl_installed_flag; then echo "5|claves_parcialmente_registradas"; return 0; fi
    echo "1|desactivado_y_setup_mode_desactivado"
}

# ---------- Guías de BIOS (solo texto) ----------
sb_show_gigabyte_procedure() {
    cat <<'EOF'
   ┌─ PLACAS GIGABYTE / AORUS: procedimiento para entrar en Setup Mode ─────────────┐
   │ (Reproduce el que funcionó en una B550M AORUS ELITE; los nombres exactos de    │
   │  los menús pueden variar según la versión de BIOS.)                            │
   │                                                                                │
   │  1. Reinicia a la BIOS:   systemctl reboot --firmware-setup                    │
   │  2. Ve a  Boot → Secure Boot  y deja Secure Boot DESACTIVADO.                  │
   │  3. Pon  Secure Boot Mode: Custom.                                             │
   │  4. Pulsa  Reset To Setup Mode  y confirma la PRIMERA advertencia.             │
   │  5. Si aparece una SEGUNDA pregunta de reiniciar sin guardar: RECHÁZALA        │
   │     (si reinicias con F10 la BIOS restaura las claves de fábrica y            │
   │     Setup Mode vuelve a quedar desactivado).                                   │
   │  6. Ve a  Save & Exit  →  Boot Override  y elige tu cargador de Linux.         │
   │  7. Ya en Linux:  sudo sbctl status                                            │
   │        debe mostrar  Setup Mode: Enabled · Secure Boot: Disabled.              │
   │                                                                                │
   │  ⚠ En Gigabyte/ASUS NO uses  sbctl enroll-keys --firmware-builtin :            │
   │     puede duplicar claves (builtin-db repetido en «Vendor Keys») y provocar    │
   │     «Secure Boot Violation» antes de cargar el bootloader. eac-setup ya lo     │
   │     evita en estas placas.                                                     │
   └────────────────────────────────────────────────────────────────────────────────┘
EOF
}

sb_show_setup_mode_instructions() {
    if hw_is_gigabyte; then
        sb_show_gigabyte_procedure
    elif hw_is_asus; then
        note "ASUS: Boot → Secure Boot → Secure Boot Mode = Custom → Key Management →"
        note "«Delete all Secure Boot Variables». Mantén Secure Boot sin activar."
        note "Al activarlo después: OS Type = «Windows UEFI Mode» («Other OS» lo desactiva)."
    elif hw_is_msi; then
        note "MSI: Secure Boot Mode = Custom y opción de compatibilidad «maximum security»;"
        note "luego Key Management según la guía. 'Image Execution Policy' = 'Deny Execute'"
        note "para todos los tipos de dispositivo."
    else
        note "Genérico: reinicia con 'systemctl reboot --firmware-setup', busca en Secure Boot"
        note "una opción tipo «Reset to Setup Mode», «Delete all keys» o «Clear Secure Boot keys»,"
        note "mantén Secure Boot DESACTIVADO y arranca de nuevo en Linux."
    fi
    note "Guía de referencia: https://wiki.cachyos.org/configuration/secure_boot_setup/"
}

sb_show_enable_instructions() {
    cat <<'EOF'
   Para ACTIVAR Secure Boot:  systemctl reboot --firmware-setup   y en la BIOS:
     • Secure Boot: Enabled
     • Secure Boot Mode: Custom (cuando corresponda; en Gigabyte/AORUS: sí)
     • CSM Support: Disabled
     • System Mode esperado: User   (si pone «Setup», las claves no están activas)
   NO selecciones:  Restore Factory Keys · Reset To Setup Mode · Clear TPM
   Después guarda (Save & Exit) y arranca con normalidad.
EOF
    if has_windows; then
        warn "Windows detectado. Si usa BitLocker / cifrado de dispositivo, ten a mano la CLAVE DE RECUPERACIÓN antes de tocar el firmware."
    fi
    if has_bitlocker; then
        warn "Se ha detectado una partición BitLocker: cambiar claves/Secure Boot puede pedir la clave de recuperación."
    fi
}
