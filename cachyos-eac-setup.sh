#!/usr/bin/env bash
# =============================================================================
#  cachyos-eac-setup.sh — instalador/diagnosticador de Easy Anti-Cheat (Linux v2)
#  para CachyOS. Orquesta las herramientas OFICIALES (eac-setup / eac-status).
#  Guía: https://wiki.cachyos.org/configuration/easy_anti_cheat/
# =============================================================================
set -Eeuo pipefail

if [[ -z "${BASH_VERSION:-}" ]]; then echo "Ejecuta con bash: bash $0"; exit 1; fi

CEI_DIR="$(cd -- "$(dirname -- "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
CEI_LIB="${CEI_LIB:-$CEI_DIR/lib}"
for m in common hardware secureboot bootloader eac iommu state backup diagnostics; do
    # shellcheck disable=SC1090
    source "$CEI_LIB/$m.sh"
done

trap 'rc=$?; [[ $rc -ne 0 ]] && printf "\n[FAIL] Error inesperado (código %s) en la línea %s. Consulta los logs (--logs).\n" "$rc" "$LINENO" >&2' ERR

usage() {
    cat <<EOF
cachyos-eac-setup $CEI_VERSION — instalador de CachyOS Easy Anti-Cheat

Uso: $0 [opciones] [acción]     (sin acción: menú interactivo)

Acciones:
  --install          Instalar y configurar EAC (idempotente)
  --resume           Continuar la instalación pendiente
  --status           Mostrar la fase actual y el siguiente paso
  --check            Verificar con eac-status (sudo)
  --diagnose         Diagnóstico general
  --repair           Reparar (copia + dependencias + eac-setup)
  --diagnose-iommu   Diagnóstico avanzado de IOMMU (con --report: informe para GitHub)
  --backup           Crear copia de seguridad
  --rollback         Restaurar la copia más reciente (parte compatible)
  --boot-eac         Reiniciar UNA vez en modo EAC (eac-setup boot)
  --bios             Reiniciar en la BIOS (muestra instrucciones antes)
  --audit            Auditoría del sistema (solo lectura)
  --logs             Mostrar logs
Opciones:
  --dry-run   No modifica nada (ni archivos, paquetes, claves, UEFI ni estado)
  --verbose   Salida de depuración      --no-color  Sin colores ANSI
  --yes       Responde «sí» a confirmaciones NO críticas (reinicios y eac-setup siempre se preguntan)
  --report    Con --diagnose-iommu, escribe un informe sin datos personales
  --version   --help
EOF
}

ACTION=""; REPORT=0
# Modifica globales definidas en lib/common.sh.
# shellcheck disable=SC2034
parse_args() {
    local a
    for a in "$@"; do
        case "$a" in
            --help|-h) usage; exit 0 ;;
            --version) echo "$CEI_VERSION"; exit 0 ;;
            --dry-run) DRY_RUN=1 ;;
            --verbose) VERBOSE=1 ;;
            --no-color) NO_COLOR=1 ;;
            --yes|-y) ASSUME_YES=1 ;;
            --report) REPORT=1 ;;
            --install|--resume|--status|--check|--diagnose|--repair|--diagnose-iommu|--backup|--rollback|--boot-eac|--bios|--audit|--logs)
                [[ -z "$ACTION" ]] || { echo "Solo se admite una acción a la vez."; exit 2; }
                ACTION="${a#--}" ;;
            *) echo "Opción desconocida: $a"; usage; exit 2 ;;
        esac
    done
}

# Acciones que NO modifican el sistema: no necesitan lock ni credenciales.
readonly_action() { case "$1" in status|check|diagnose|diagnose-iommu|audit|logs|"") return 0 ;; *) return 1 ;; esac; }

run_action() {
    local rc=0
    case "$1" in
        install)         flow_install 0 || rc=$? ;;
        resume)          flow_install 1 || rc=$? ;;
        status)          status_show || rc=$? ;;
        check)           eac_verify || rc=$? ;;
        diagnose)        diagnose || rc=$? ;;
        repair)          repair || rc=$? ;;
        diagnose-iommu)  iommu_diagnose || rc=$?
                         if [[ "$REPORT" == 1 ]]; then iommu_write_report "${PWD}/eac-iommu-report.txt" && ok "Informe: ${PWD}/eac-iommu-report.txt"; fi ;;
        backup)          backup_create || rc=$? ;;
        rollback)        backup_rollback || rc=$? ;;
        boot-eac)        eac_boot_now || rc=$? ;;
        bios)            reboot_firmware || rc=$? ;;
        audit)           audit_system || rc=$? ;;
        logs)            show_logs || rc=$? ;;
    esac
    return "$rc"
}

menu() {
    local c
    while true; do
        echo
        printf '%s╔══════════════════════════════════════════════════════════╗\n║   CachyOS · Easy Anti-Cheat — instalador (v%s)        ║\n╚══════════════════════════════════════════════════════════╝%s\n' "$C_BLD" "$CEI_VERSION" "$C_RST"
        info "Fase actual: $(state_detect) — $(state_describe "$(state_detect)")"
        cat <<'EOF'
   1) Auditar el sistema              8) Crear copia de seguridad
   2) Instalar y configurar EAC       9) Restaurar configuración compatible
   3) Continuar instalación pendiente 10) Reiniciar en modo EAC
   4) Verificar configuración         11) Reiniciar en la BIOS
   5) Diagnosticar errores            12) Mostrar logs
   6) Reparar configuración           13) Salir
   7) Diagnosticar IOMMU
EOF
        read -r -p "Elige una opción [1-13]: " c || return 0
        case "$c" in
            1) run_action audit ;;       2) run_action install ;;   3) run_action resume ;;
            4) run_action check ;;       5) run_action diagnose ;;  6) run_action repair ;;
            7) run_action diagnose-iommu ;; 8) run_action backup ;; 9) run_action rollback ;;
            10) run_action boot-eac ;;   11) run_action bios ;;     12) run_action logs ;;
            13|q|Q) return 0 ;;
            *) warn "Opción no válida" ;;
        esac
        pause
    done
}

main() {
    parse_args "$@"
    init_colors
    if [[ "$(uname -m)" != x86_64 ]]; then die "Arquitectura no soportada: $(uname -m)"; fi
    if ! have pacman; then die "No es un sistema basado en Arch (no hay pacman)."; fi
    if [[ "$DRY_RUN" == 1 ]]; then info "${C_BLD}Modo --dry-run${C_RST}: no se modificará nada."; fi
    if ! readonly_action "$ACTION"; then acquire_lock; fi
    init_log
    _log "=== inicio: acción='${ACTION:-menu}' dry_run=$DRY_RUN uid=$(id -u) ==="

    if [[ -z "$ACTION" ]]; then
        [[ -t 0 ]] || { usage; exit 2; }
        menu
    else
        local rc=0
        run_action "$ACTION" || rc=$?
        # 126 = faltan privilegios para una comprobación: no es un error inesperado
        if [[ $rc -eq 126 ]]; then exit 3; fi
        exit "$rc"
    fi
}

main "$@"
