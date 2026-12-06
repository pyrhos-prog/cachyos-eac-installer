#!/usr/bin/env bash
# testlib.sh — mini framework de pruebas (equivalente a Bats, sin dependencias).
# Cada test_* se ejecuta en un subshell con un SANDBOX nuevo: sysfs/procfs/ESP falsos y
# mocks de pacman/sbctl/efibootmgr/eac-*/sudo/systemctl... NADA toca el sistema real ni la UEFI.

T_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EFI_GLOBAL=8be4df61-93ca-11d2-aa0d-00e098032b8c
EAC_REQ_STR="lockdown=integrity lsm=landlock,lockdown,yama,integrity,bpf iommu.passthrough=0 intel_iommu=on module.sig_enforce=1 sysctl.kernel.kexec_load_disabled=1"

REQUIRED_PKGS="sbctl sbsigntools tpm2-tools efibootmgr cachyos-eac-signing-key linux-cachyos-eac systemd-boot-cachyos-signed"

# ---------- aserciones ----------
_fail() { echo "ASSERT FAIL: $*" >&2; exit 1; }
assert_eq()       { [[ "$1" == "$2" ]] || _fail "esperado «$2», obtenido «$1» ${3:+($3)}"; }
assert_contains() { grep -qF -- "$2" <<<"$1" || _fail "no contiene «$2» en:"$'\n'"$1"; }
assert_not_contains() { ! grep -qF -- "$2" <<<"$1" || _fail "contiene «$2» (no debía) en:"$'\n'"$1"; }
assert_no_calls() { [[ ! -s "$MOCK_DIR/calls" ]] || _fail "se ejecutaron comandos mutadores: $(cat "$MOCK_DIR/calls")"; }
assert_called()   { grep -qF -- "$1" "$MOCK_DIR/calls" 2>/dev/null || _fail "no se llamó a «$1»; calls: $(cat "$MOCK_DIR/calls" 2>/dev/null)"; }
assert_rc()       { [[ "$1" == "$2" ]] || _fail "código de salida $1 ≠ $2"; }

# ---------- sandbox ----------
mk_efivar() { # nombre valor(0/1)
    mkdir -p "$CEI_SYS/firmware/efi/efivars"
    { printf '\007\000\000\000'; printf "\\00$2"; } >"$CEI_SYS/firmware/efi/efivars/$1-$EFI_GLOBAL"
}
given_sb()        { mk_efivar SecureBoot "$1"; }
given_setupmode() { mk_efivar SetupMode "$1"; }
given_pkgs()      { printf '%s\n' "$@" >"$MOCK_DIR/pkgs"; }
# shellcheck disable=SC2086,SC2120
given_all_pkgs()  { given_pkgs $REQUIRED_PKGS "$@"; }
given_ca()        { printf 'db:\n  CachyOS EAC CA\n' >"$MOCK_DIR/enrolled"; }
given_dmi()       { mkdir -p "$CEI_SYS/class/dmi/id"; echo "$1" >"$CEI_SYS/class/dmi/id/board_vendor"; echo "$2" >"$CEI_SYS/class/dmi/id/board_name"; echo FHb >"$CEI_SYS/class/dmi/id/bios_version"; }
given_cpu()       { printf 'vendor_id\t: %s\nmodel name\t: Test CPU\n' "$1" >"$CEI_PROC/cpuinfo"; }
given_cmdline()   { echo "$1" >"$CEI_PROC/cmdline"; }
given_eac_boot()  { given_cmdline "quiet root=/dev/x $EAC_REQ_STR"; }
given_eac_entry() {
    mkdir -p "$CEI_ESP/loader/entries" "$CEI_ESP/EFI/cachyos-eac"
    : >"$CEI_ESP/loader/entries/cachyos-eac.conf"; : >"$CEI_ESP/EFI/cachyos-eac/systemd-bootx64.efi"
    printf 'BootCurrent: 0003\nBootOrder: 0003,0001\nBoot0003* Limine\tHD(1)\nBoot0001* Windows Boot Manager\tHD(1)\nBoot0000* CachyOS EAC\tHD(1)/File(\\EFI\\cachyos-eac\\systemd-bootx64.efi)\n' >"$MOCK_DIR/efibootmgr"
}
given_tpm()       { mkdir -p "$CEI_SYS/class/tpm/tpm0"; echo 2 >"$CEI_SYS/class/tpm/tpm0/tpm_version_major"; }
given_iommu_acpi(){ mkdir -p "$CEI_SYS/firmware/acpi/tables"; : >"$CEI_SYS/firmware/acpi/tables/IVRS"; }
given_group()     { # n tipo slot [vendor class driver]
    local n="$1" type="$2" slot="$3" vendor="${4:-0x1022}" class="${5:-0x130000}" drv="${6:-}"
    mkdir -p "$CEI_SYS/kernel/iommu_groups/$n/devices/$slot" "$CEI_SYS/bus/pci/devices/$slot"
    echo "$type" >"$CEI_SYS/kernel/iommu_groups/$n/type"
    echo "$vendor" >"$CEI_SYS/bus/pci/devices/$slot/vendor"; echo "$class" >"$CEI_SYS/bus/pci/devices/$slot/class"
    if [[ -n "$drv" ]]; then mkdir -p "$CEI_SYS/bus/pci/drivers/$drv"; ln -s "$CEI_SYS/bus/pci/drivers/$drv" "$CEI_SYS/bus/pci/devices/$slot/driver"; fi
    echo "${slot#0000:} Test device [$vendor:0000]" >>"$MOCK_DIR/lspci"
}
given_eac_status() { cat >"$MOCK_DIR/eac_status"; }
given_efi_entries() { # BootCurrent BootOrder y líneas "XXXX Etiqueta"
    local cur="$1" order="$2"; shift 2
    { echo "BootCurrent: $cur"; echo "BootOrder: $order"; local l; for l in "$@"; do printf 'Boot%s* %s\tHD(1)\n' "${l%% *}" "${l#* }"; done; } >"$MOCK_DIR/efibootmgr"
}
given_vanilla_arch() { printf 'NAME="Arch Linux"\nPRETTY_NAME="Arch Linux"\nID=arch\n' >"$CEI_ETC/os-release"; : >"$CEI_ETC/arch-release"; }
status_all_ok() {
    given_eac_status <<'EOF'
[ OK ] Secure Boot is enabled
[ OK ] Setup Mode is disabled
[ OK ] TPM 2.0 found
[ OK ] CachyOS EAC CA is enrolled
[ OK ] lockdown=integrity
[ OK ] IOMMU is enabled
[ OK ] Boot was verified by CachyOS EAC CA
EOF
}

setup_sandbox() {
    SB="$(mktemp -d)"; trap 'rm -rf "$SB"' EXIT
    export MOCK_DIR="$SB/mock" CEI_SYS="$SB/sys" CEI_PROC="$SB/proc" CEI_ETC="$SB/etc" \
           CEI_STATE_DIR="$SB/state" CEI_ESP="$SB/esp" CEI_SBCTL_DIR="$SB/sbctl" CEI_LOCK_FILE="$SB/lock" \
           CEI_ASSUME_ROOT=1 CEI_OFFLINE=1 NO_COLOR=1 DRY_RUN=0 VERBOSE=0 ASSUME_YES=0 LOG_FILE="" \
           CEI_LIB="$T_ROOT/lib" PATH="$T_ROOT/tests/mocks:$PATH" CEI_BOOT_DIR="$SB/boot" CEI_PRIV_CMD=sudo
    unset EAC_BOOT_MANAGER
    mkdir -p "$MOCK_DIR" "$CEI_SYS/firmware/efi/efivars" "$CEI_PROC" "$CEI_ETC/default" "$CEI_ESP" "$CEI_STATE_DIR"
    : >"$MOCK_DIR/calls"; : >"$MOCK_DIR/lspci"
    printf 'BootCurrent: 0003\nBootOrder: 0003,0001\nBoot0003* Limine\tHD(1)\nBoot0001* Windows Boot Manager\tHD(1)\n' >"$MOCK_DIR/efibootmgr"
    # estado por defecto: AMD + Gigabyte, todo instalado, Secure Boot apagado, arranque normal
    given_dmi "Gigabyte Technology Co., Ltd." "B550M AORUS ELITE"; given_cpu AuthenticAMD
    given_tpm; given_iommu_acpi; given_all_pkgs; given_sb 0; given_setupmode 0
    given_cmdline "quiet root=/dev/x"; status_all_ok
    echo 'ENABLE_UKI=no' >"$CEI_ETC/default/limine"
    printf 'NAME="CachyOS Linux"\nPRETTY_NAME="CachyOS"\nID=cachyos\nID_LIKE=arch\n' >"$CEI_ETC/os-release"
    mkdir -p "$CEI_BOOT_DIR"
    for m in common hardware secureboot bootloader eac iommu state backup diagnostics; do
        # shellcheck disable=SC1090
        source "$CEI_LIB/$m.sh"
    done
}

# ---------- ejecución ----------
T_PASS=0; T_FAIL=0; T_FAILED=()
run_test() {
    local fn="$1" log; log="$(mktemp)"
    if ( setup_sandbox; "$fn" ) >"$log" 2>&1; then
        T_PASS=$((T_PASS+1)); printf '  \e[32mok\e[0m   %s\n' "$fn"
    else
        T_FAIL=$((T_FAIL+1)); T_FAILED+=("$fn"); printf '  \e[31mFAIL\e[0m %s\n' "$fn"; sed 's/^/        | /' "$log" | tail -25
    fi
    rm -f "$log"
}
