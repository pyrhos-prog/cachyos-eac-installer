#!/usr/bin/env bash
# Portabilidad: otros cargadores, Arch sin CachyOS, Intel, doas, cifrado.

test_systemd_boot_detected_and_entry_needs_no_firmware_entry() {
    # bootctl registra «Linux Boot Manager»: como eac-setup, se reconoce por el fichero en la ESP
    given_efi_entries 0001 0001,0002 "0001 Linux Boot Manager" "0002 Windows Boot Manager"
    rm -f "$CEI_ETC/default/limine"
    mkdir -p "$CEI_ESP/EFI/systemd"; : >"$CEI_ESP/EFI/systemd/systemd-bootx64.efi"
    assert_eq "$(bl_detect)" systemd-boot
    mkdir -p "$CEI_ESP/loader/entries"; : >"$CEI_ESP/loader/entries/cachyos-eac.conf"
    assert_eq "$(bl_eac_entry_state)" ready
    given_ca; given_sb 1; given_eac_boot; status_all_ok
    assert_eq "$(state_detect)" COMPLETED
}
test_limine_mode_requires_firmware_entry() {
    mkdir -p "$CEI_ESP/loader/entries" "$CEI_ESP/EFI/cachyos-eac"
    : >"$CEI_ESP/loader/entries/cachyos-eac.conf"; : >"$CEI_ESP/EFI/cachyos-eac/systemd-bootx64.efi"
    assert_eq "$(bl_eac_entry_state)" missing        # no hay entrada UEFI «CachyOS EAC»
    given_eac_entry
    assert_eq "$(bl_eac_entry_state)" ready
}
test_grub_detected_with_experimental_warning() {
    given_efi_entries 0004 0004 "0004 GRUB"
    assert_eq "$(bl_detect)" grub
    out="$(preflight)"; assert_contains "$out" "experimental"
}
test_refind_detected() {
    given_efi_entries 0005 0005 "0005 rEFInd Boot Manager"
    assert_eq "$(bl_detect)" refind
}
test_ambiguous_boot_managers_block_and_override_works() {
    given_efi_entries 0001 0001 "0001 Windows Boot Manager"
    : >"$CEI_ESP/limine.conf"; mkdir -p "$CEI_BOOT_DIR/grub"
    assert_eq "$(bl_detect)" "ambiguous:limine,grub"
    preflight >/dev/null; assert_eq "$PF_BLOCKERS" 1
    export EAC_BOOT_MANAGER=limine
    assert_eq "$(bl_detect)" limine
}
test_eac_boot_manager_survives_privilege_escalation() {
    export EAC_BOOT_MANAGER=grub ASSUME_YES=1
    confirm_strict() { return 0; }
    eac_run_setup >/dev/null
    assert_called "EAC_BOOT_MANAGER=grub"
}
test_systemd_boot_with_esp_outside_boot_blocks() {
    export EAC_BOOT_MANAGER=systemd-boot
    preflight >/dev/null; [[ $PF_BLOCKERS -ge 1 ]] || _fail "no bloqueó"
}
test_limine_uki_blocks() {
    echo 'ENABLE_UKI=yes' >"$CEI_ETC/default/limine"
    out="$(preflight)"; assert_contains "$out" "ENABLE_UKI=yes"
}
test_vanilla_arch_without_cachyos_repo_blocks_install() {
    given_vanilla_arch; printf 'core\nextra\nmultilib\n' >"$MOCK_DIR/repos"; given_pkgs bash
    rc=0; out="$(flow_install 0)" || rc=$?
    assert_rc "$rc" 1; assert_contains "$out" "Falta el repositorio [cachyos]"
    assert_contains "$out" "NO añade repos"
    assert_no_calls
}
test_vanilla_arch_with_cachyos_repo_warns_about_settings() {
    given_vanilla_arch
    out="$(preflight)"; assert_contains "$out" "Arch Linux con repositorios de CachyOS"; assert_eq "$PF_BLOCKERS" 0
}
test_snapshot_boot_blocks() {
    given_cmdline "root=/dev/x rootflags=subvol=/.snapshots/12/snapshot"
    preflight >/dev/null; assert_eq "$PF_BLOCKERS" 1
}
test_missing_tpm_blocks_install_without_side_effects() {
    rm -rf "$CEI_SYS/class/tpm"; given_pkgs bash
    rc=0; flow_install 0 >/dev/null || rc=$?
    assert_rc "$rc" 1; assert_no_calls
}
test_no_uefi_blocks() {
    rm -rf "$CEI_SYS/firmware/efi"
    preflight >/dev/null; [[ $PF_BLOCKERS -ge 1 ]] || _fail "no bloqueó"
}
test_luks_bound_to_tpm_warns() {
    echo crypto_LUKS >"$MOCK_DIR/lsblk"; echo 'root UUID=x none tpm2-device=auto' >"$CEI_ETC/crypttab"
    out="$(preflight)"; assert_contains "$out" "ligado al TPM"
}
test_doas_backend_works() {
    export CEI_ASSUME_ROOT=0 CEI_PRIV_CMD=doas; given_ca
    assert_eq "$(sb_ca_state)" enrolled
    assert_eq "$(priv_name)" doas
}
test_no_privilege_tool_blocks() {
    export CEI_ASSUME_ROOT=0 CEI_PRIV_CMD=none
    preflight >/dev/null; [[ $PF_BLOCKERS -ge 1 ]] || _fail "no bloqueó"
}
test_intel_cpu_iommu_diagnosis() {
    given_cpu GenuineIntel; given_group 1 DMA-FQ 0000:00:02.0 0x8086 0x030000
    out="$(iommu_diagnose)"; assert_contains "$out" "Intel VT-d"; assert_contains "$out" "no hay bypass"
}
test_generic_board_gets_generic_instructions() {
    given_dmi "LENOVO" "ThinkPad"
    out="$(sb_show_setup_mode_instructions)"; assert_contains "$out" "Genérico"; assert_not_contains "$out" "GIGABYTE"
}
