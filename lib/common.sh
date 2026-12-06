#!/usr/bin/env bash
# shellcheck shell=bash
# common.sh - utilidades compartidas: salida, logs, privilegios, dry-run, locks.

# Variables globales usadas desde otros módulos.
# shellcheck disable=SC2034
CEI_VERSION="1.1.0"
CEI_SYS="${CEI_SYS:-/sys}"
CEI_PROC="${CEI_PROC:-/proc}"
CEI_ETC="${CEI_ETC:-/etc}"
CEI_SBCTL_DIR="${CEI_SBCTL_DIR:-/var/lib/sbctl}"
CEI_STATE_DIR="${CEI_STATE_DIR:-/var/lib/cachyos-eac-setup}"
CEI_LOCK_FILE="${CEI_LOCK_FILE:-/run/lock/cachyos-eac-setup.lock}"
# shellcheck disable=SC2034
CEI_ISSUE_URL="https://github.com/CachyOS/CachyOS-Settings/issues"
# shellcheck disable=SC2034
CEI_WIKI_URL="https://wiki.cachyos.org/configuration/easy_anti_cheat/"
DRY_RUN="${DRY_RUN:-0}"
VERBOSE="${VERBOSE:-0}"
ASSUME_YES="${ASSUME_YES:-0}"
LOG_FILE="${LOG_FILE:-}"

C_RED=""; C_GRN=""; C_YLW=""; C_BLU=""; C_CYN=""; C_BLD=""; C_RST=""

init_colors() {
    if [[ -z "${NO_COLOR:-}" && -t 1 && "${TERM:-dumb}" != dumb ]]; then
        C_RED=$'\e[31m'; C_GRN=$'\e[32m'; C_YLW=$'\e[33m'; C_BLU=$'\e[34m'
        C_CYN=$'\e[36m'; C_BLD=$'\e[1m'; C_RST=$'\e[0m'
    else
        C_RED=""; C_GRN=""; C_YLW=""; C_BLU=""; C_CYN=""; C_BLD=""; C_RST=""
    fi
}

# ---------- logging (nunca se registran secretos: no se leen claves privadas) ----------
init_log() {
    [[ "$DRY_RUN" == 1 ]] && return 0
    local dir="$CEI_STATE_DIR/logs"
    if ! (umask 077; mkdir -p "$dir" 2>/dev/null) || [[ ! -w "$dir" ]]; then
        dir="${XDG_STATE_HOME:-${HOME:-/tmp}/.local/state}/cachyos-eac-setup"
        (umask 077; mkdir -p "$dir" 2>/dev/null) || return 0
    fi
    LOG_FILE="$dir/setup.log"
    : >>"$LOG_FILE" 2>/dev/null || LOG_FILE=""
}

_log() {
    if [[ -n "$LOG_FILE" && "$DRY_RUN" != 1 ]]; then
        printf '%s %s\n' "$(date -Is)" "$*" >>"$LOG_FILE" 2>/dev/null || true
    fi
    return 0
}

_emit() {
    local tag="$1" color="$2"
    shift 2
    printf '%s%s%s %s\n' "$color" "$tag" "$C_RST" "$*"
    _log "$tag $*"
}
ok()     { _emit "[OK]"              "$C_GRN" "$@"; }
fail()   { _emit "[FAIL]"            "$C_RED" "$@"; }
warn()   { _emit "[WARN]"            "$C_YLW" "$@"; }
info()   { _emit "[INFO]"            "$C_BLU" "$@"; }
skip()   { _emit "[SKIP]"            "$C_CYN" "$@"; }
action() { _emit "[ACTION REQUIRED]" "$C_YLW$C_BLD" "$@"; }
debug()  { if [[ "$VERBOSE" == 1 ]]; then _emit "[DEBUG]" "$C_CYN" "$@"; fi; return 0; }
note()   { printf '       %s\n' "$*"; _log "       $*"; }
title()  { printf '\n%s━━ %s ━━%s\n' "$C_BLD" "$*" "$C_RST"; _log "== $* =="; }
die()    { fail "$*"; exit 1; }

# ---------- utilidades ----------
have() { command -v "$1" >/dev/null 2>&1; }
strip_ansi() { sed -E 's/\x1b\[[0-9;]*[A-Za-z]//g'; }

is_root() { [[ "${CEI_ASSUME_ROOT:-0}" == 1 || "$(id -u)" -eq 0 ]]; }

# Herramienta de privilegios: sudo o doas (override para pruebas: CEI_PRIV_CMD).
priv_cmd() {
    if [[ "${CEI_PRIV_CMD:-}" == none ]]; then return 0
    elif [[ -n "${CEI_PRIV_CMD:-}" ]]; then printf '%s' "$CEI_PRIV_CMD"
    elif have sudo; then printf sudo
    elif have doas; then printf doas
    fi
}
priv_name() { local p; p="$(priv_cmd)"; printf '%s' "${p:-sudo}"; }

# ¿Hay privilegios disponibles SIN pedir contraseña?
priv_noninteractive_ok() {
    is_root && return 0
    local p; p="$(priv_cmd)"
    [[ -n "$p" ]] && "$p" -n true 2>/dev/null
}

# Pide credenciales una vez (interactivo).
priv_validate() {
    is_root && return 0
    case "$(priv_cmd)" in
        sudo) sudo -v ;;
        doas) doas true ;;
        *) fail "No hay sudo ni doas para obtener privilegios."; return 1 ;;
    esac
}

# Comando que necesita root y modifica el sistema.
as_root() {
    if is_root; then "$@"; return; fi
    local p; p="$(priv_cmd)"
    [[ -n "$p" ]] || { fail "No hay sudo ni doas: ejecuta el instalador como root."; return 1; }
    "$p" "$@"
}

# Comando de solo lectura que necesita root: nunca pide contraseña.
# Devuelve 126 si no hay privilegios disponibles (resultado "desconocido").
ro_root() {
    if is_root; then
        "$@"
    elif priv_noninteractive_ok; then
        "$(priv_cmd)" -n "$@"
    else
        return 126
    fi
}

# Ejecuta una operación que MODIFICA el sistema; respeta --dry-run.
run_mut() {
    local desc="$1"
    shift
    if [[ "$DRY_RUN" == 1 ]]; then
        printf '%s[DRY-RUN]%s %s: %s\n' "$C_CYN" "$C_RST" "$desc" "$*"
        return 0
    fi
    _log "EXEC ($desc): $*"
    as_root "$@"
}

confirm() {
    local q="$1" a
    [[ "$DRY_RUN" == 1 ]] && return 0
    [[ "$ASSUME_YES" == 1 ]] && return 0
    if [[ ! -t 0 ]]; then
        warn "Sin terminal interactivo: no puedo pedir confirmación para «$q»."
        return 1
    fi
    read -r -p "${C_YLW}?${C_RST} $q [s/N] " a
    [[ "$a" =~ ^[sSyY]$ ]]
}

# Confirmación que IGNORA --yes (reinicios, cambios de firmware).
confirm_strict() {
    local q="$1" a
    if [[ "$DRY_RUN" == 1 ]]; then info "[dry-run] se pediría confirmación: $q"; return 0; fi
    if [[ ! -t 0 ]]; then warn "Sin terminal interactivo: no se hace «$q»."; return 1; fi
    read -r -p "${C_YLW}?${C_RST} $q [s/N] " a
    [[ "$a" =~ ^[sSyY]$ ]]
}

pause() {
    [[ -t 0 ]] || return 0
    read -r -p "Pulsa Enter para continuar..." _ || true
}

acquire_lock() {
    [[ "$DRY_RUN" == 1 ]] && return 0
    if ! have flock; then warn "flock no disponible: sin protección de ejecuciones simultáneas."; return 0; fi
    local dir
    dir="$(dirname "$CEI_LOCK_FILE")"
    if [[ ! -w "$dir" ]]; then CEI_LOCK_FILE="${XDG_RUNTIME_DIR:-/tmp}/cachyos-eac-setup.lock"; fi
    exec 9>"$CEI_LOCK_FILE" || die "No puedo crear el lock $CEI_LOCK_FILE"
    flock -n 9 || die "Hay otra instancia del instalador en ejecución ($CEI_LOCK_FILE)."
}

# Lee un fichero de texto de sysfs/procfs sin fallar.
read_file() { cat "$1" 2>/dev/null || true; }

# Lee el byte de valor de una variable EFI estándar (SecureBoot, SetupMode). Imprime 0/1 o nada.
efivar_byte() {
    local f="$CEI_SYS/firmware/efi/efivars/$1-8be4df61-93ca-11d2-aa0d-00e098032b8c" b
    [[ -r "$f" ]] || return 0
    b=$(tail -c +5 "$f" 2>/dev/null | od -An -tu1 | tr -d ' ')
    printf '%s' "$b"
}

# ids estables de fase (lo usan state.sh y los tests)
# shellcheck disable=SC2034
CEI_PHASES=(AUDIT BACKUP DEPENDENCIES WAITING_FOR_SETUP_MODE KEY_ENROLLMENT EAC_CONFIGURATION
            WAITING_FOR_SECURE_BOOT WAITING_FOR_EAC_BOOT VALIDATION TROUBLESHOOTING COMPLETED)
