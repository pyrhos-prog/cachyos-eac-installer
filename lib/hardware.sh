#!/usr/bin/env bash
# shellcheck shell=bash
# hardware.sh - detección dinámica de hardware y firmware (solo lectura).

dmi() { read_file "$CEI_SYS/class/dmi/id/$1"; }
hw_board_vendor() { dmi board_vendor; }
hw_board_name()   { dmi board_name; }
hw_bios_version() { dmi bios_version; }
hw_bios_date()    { dmi bios_date; }
hw_is_gigabyte()  { local v; v="$(hw_board_vendor)"; [[ "${v,,}" == *gigabyte* || "${v,,}" == *aorus* ]]; }
hw_is_asus()      { local v; v="$(hw_board_vendor)"; [[ "${v,,}" == *asus* ]]; }
hw_is_msi()       { local v; v="$(hw_board_vendor)"; [[ "${v,,}" == *micro-star* || "${v,,}" == *msi* ]]; }

hw_cpu_model()  { sed -n 's/^model name[[:space:]]*:[[:space:]]*//p' "$CEI_PROC/cpuinfo" 2>/dev/null | head -1; }
hw_cpu_vendor() {
    local v
    v="$(sed -n 's/^vendor_id[[:space:]]*:[[:space:]]*//p' "$CEI_PROC/cpuinfo" 2>/dev/null | head -1)"
    case "$v" in
        AuthenticAMD) echo AMD ;;
        GenuineIntel) echo Intel ;;
        *) echo "${v:-desconocido}" ;;
    esac
}

hw_os()     { sed -n 's/^PRETTY_NAME="\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' "$CEI_ETC/os-release" 2>/dev/null | head -1; }
hw_kernel() { uname -r; }
hw_arch()   { uname -m; }

hw_gpus() {
    have lspci || return 0
    lspci -nn 2>/dev/null | grep -Ei 'vga|3d controller|display controller' || true
}
hw_has_nvidia() { hw_gpus | grep -qi nvidia; }
hw_has_amd_gpu() { hw_gpus | grep -Eqi 'AMD|ATI|Radeon'; }
hw_gpu_drivers() {
    have pacman || return 0
    pacman -Qq 2>/dev/null | grep -E '^(nvidia|linux-cachyos(-eac)?-nvidia|mesa|vulkan-radeon)' || true
}

is_uefi() { [[ -d "$CEI_SYS/firmware/efi" ]]; }

# Punto de montaje de la ESP. Igual que eac-setup: «bootctl --print-esp-path»; si no se
# puede (sin root), busca una vfat montada en /efi, /boot o /boot/efi (en ese orden, el de bootctl).
hw_esp_path() {
    if [[ -n "${CEI_ESP:-}" ]]; then printf '%s' "$CEI_ESP"; return 0; fi
    local p fs
    if have bootctl; then
        p="$(ro_root bootctl --print-esp-path 2>/dev/null || bootctl --print-esp-path 2>/dev/null || true)"
        if [[ -n "$p" ]]; then printf '%s' "$p"; return 0; fi
    fi
    for p in /efi /boot /boot/efi; do
        [[ -d "$p" ]] || continue
        ls "$p" >/dev/null 2>&1 || true          # dispara un posible automount (systemd-gpt-auto)
        fs="$(findmnt -no FSTYPE --mountpoint "$p" 2>/dev/null || true)"
        if [[ "$fs" == vfat ]]; then printf '%s' "$p"; return 0; fi
    done
    return 1
}
hw_esp_source() { findmnt -no SOURCE "$1" 2>/dev/null || true; }

tpm2_present() { [[ "$(read_file "$CEI_SYS/class/tpm/tpm0/tpm_version_major")" == 2 ]]; }
tpm2_pcr_banks() { ro_root tpm2_pcrread 2>/dev/null | grep -E '^\s+(sha1|sha256|sha384)' | tr -d ' ' | tr '\n' ' ' || true; }

# IOMMU: tabla ACPI del firmware (IVRS en AMD, DMAR en Intel) y grupos activos.
iommu_acpi_present() {
    compgen -G "$CEI_SYS/firmware/acpi/tables/IVRS*" >/dev/null || compgen -G "$CEI_SYS/firmware/acpi/tables/DMAR*" >/dev/null
}
iommu_active() { [[ -n "$(ls -A "$CEI_SYS/kernel/iommu_groups" 2>/dev/null)" ]]; }

sb_enabled_raw()   { efivar_byte SecureBoot; }
sb_setupmode_raw() { efivar_byte SetupMode; }

has_windows() { have efibootmgr && efibootmgr 2>/dev/null | grep -qi 'Windows Boot Manager'; }
has_bitlocker() { have lsblk && lsblk -rno FSTYPE 2>/dev/null | grep -qi bitlocker; }

free_space_mb() { df -Pm "${1:-/}" 2>/dev/null | awk 'NR==2{print $4}'; }

# Conectividad con los repositorios oficiales (HEAD al primer mirror configurado).
repo_reachable() {
    have curl || return 2
    local ml url
    for ml in /etc/pacman.d/cachyos-mirrorlist /etc/pacman.d/mirrorlist; do
        [[ -r "$ml" ]] || continue
        url="$(sed -n 's/^[[:space:]]*Server[[:space:]]*=[[:space:]]*//p' "$ml" | head -1)"
        [[ -n "$url" ]] || continue
        url="${url//\$repo/core}"; url="${url//\$arch/x86_64}"; url="${url//\$arch_v3/x86_64_v3}"
        curl -fsI --max-time 6 "${url%%\$*}" >/dev/null 2>&1 && return 0
    done
    return 1
}

# ---------- Distribución y repositorios ----------
os_id() { sed -n 's/^ID=//p' "$CEI_ETC/os-release" 2>/dev/null | tr -d '"' | head -1; }
is_cachyos() { [[ "$(os_id)" == cachyos ]]; }
is_arch_based() { [[ -f "$CEI_ETC/arch-release" ]] || grep -Eq '^ID(_LIKE)?=.*arch' "$CEI_ETC/os-release" 2>/dev/null; }
# Los paquetes EAC (cachyos-settings → eac-setup, cachyos-eac-signing-key, systemd-boot-cachyos-signed)
# solo están en el repo [cachyos]; el kernel también en cachyos-v3/v4.
cachyos_repo_configured() { pacman-conf --repo-list 2>/dev/null | grep -qx cachyos; }

# ---------- Cifrado ----------
has_luks() { have lsblk && lsblk -rno FSTYPE 2>/dev/null | grep -qx crypto_LUKS; }
luks_tpm_bound() { grep -Eqs 'tpm2-device' "$CEI_ETC/crypttab" "$CEI_ETC/crypttab.initramfs"; }
booted_from_snapshot() { grep -q '\.snapshots' "$CEI_PROC/cmdline" 2>/dev/null; }
boot_is_encrypted() {
    local dev; dev="$(findmnt -no SOURCE --target "${CEI_BOOT_DIR:-/boot}" 2>/dev/null || true)"
    [[ -n "$dev" ]] && lsblk -sno TYPE "${dev%%\[*}" 2>/dev/null | grep -qx crypt
}
