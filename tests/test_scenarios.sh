#!/usr/bin/env bash
# Hardware, paquetes, IOMMU, errores.

test_tpm_absent_is_reported() {
    rm -rf "$CEI_SYS/class/tpm"
    out="$(audit_system)"; assert_contains "$out" "[FAIL] No se detecta TPM 2.0"
}
test_kernel_eac_missing_detected() {
    given_pkgs sbctl sbsigntools tpm2-tools efibootmgr cachyos-eac-signing-key systemd-boot-cachyos-signed
    assert_contains "$(eac_missing_pkgs)" linux-cachyos-eac
    assert_eq "$(state_detect)" DEPENDENCIES
}
test_nvidia_open_maps_to_eac_variant() {           # NVIDIA
    given_all_pkgs linux-cachyos-nvidia-open
    assert_contains "$(eac_required_pkgs)" linux-cachyos-eac-nvidia-open
}
test_nvidia_580xx_maps_to_eac_variant() {
    given_all_pkgs nvidia-580xx-dkms
    assert_contains "$(eac_required_pkgs)" linux-cachyos-eac-nvidia-580xx
}
test_amd_only_has_no_nvidia_package() {            # AMD
    given_all_pkgs mesa
    assert_not_contains "$(eac_required_pkgs)" nvidia
}
test_nvidia_without_driver_warns() {
    echo "01:00.0 VGA compatible controller [0300]: NVIDIA Corporation GA104 [10de:2489]" >>"$MOCK_DIR/lspci"
    out="$(eac_nvidia_warning)"; assert_contains "$out" "no puede deducir el driver EAC"
}
test_windows_dual_boot_detected_and_untouched() {  # dual boot con Windows
    has_windows || _fail "no detecta Windows"
    out="$(bl_describe)"; assert_contains "$out" "no se toca"
    flow_install 0 >/dev/null 2>&1 || true
    assert_not_contains "$(cat "$MOCK_DIR/calls")" "--delete"
}
test_bitlocker_warning() {
    echo BitLocker >"$MOCK_DIR/lsblk"
    out="$(sb_show_enable_instructions)"; assert_contains "$out" "BitLocker"
}
test_gigabyte_procedure_shown_when_waiting_for_setup_mode() {
    out="$(flow_install 0)"; assert_contains "$out" "PLACAS GIGABYTE"; assert_contains "$out" "Boot Override"
    assert_contains "$out" "RECHÁZALA"
}
test_non_gigabyte_gets_generic_instructions() {
    given_dmi "Micro-Star International Co., Ltd." "B550"
    out="$(sb_show_setup_mode_instructions)"; assert_not_contains "$out" "PLACAS GIGABYTE"; assert_contains "$out" "MSI"
}
test_wrong_signature_explained() {                 # firma incorrecta
    printf '[FAIL] /boot/x/vmlinuz has 2 signatures\n' | given_eac_status
    out="$(eac_verify)"; assert_contains "$out" "re-firmado"
}
test_wrong_boot_entry_explained() {
    printf '[FAIL] The EAC options are missing from the kernel command line, the wrong boot entry was started\n' | given_eac_status
    out="$(eac_verify)"; assert_contains "$out" "entrada equivocada"
}
test_verification_counts_are_dynamic() {
    printf '[ OK ] a\n[ OK ] b\n[WARN] c\n[FAIL] d\n[FAIL] e\n[ OK ] f\n' | given_eac_status
    eac_verify >/dev/null || true
    assert_eq "$EAC_N_OK" 3; assert_eq "$EAC_N_WARN" 1; assert_eq "$EAC_N_FAIL" 2
}
test_iommu_bypass_platform_amd_is_false_positive_candidate() {   # IOMMU con bypass
    given_group 1 DMA-FQ 0000:01:00.0 0x10de 0x030000
    given_group 12 identity 0000:06:00.0 0x1022 0x130000
    out="$(iommu_diagnose)"
    assert_contains "$out" "0000:06:00.0"; assert_contains "$out" PLATFORM_AMD_FALSE_POSITIVE
    assert_contains "$out" "#296"; assert_contains "$out" "7.4"
}
test_iommu_amd_gpu_is_tolerated() {
    given_group 3 identity 0000:65:00.0 0x1002 0x030000
    assert_contains "$(iommu_diagnose)" AMD_GPU
}
test_iommu_device_with_driver_is_not_called_false_positive() {
    given_cpu GenuineIntel
    given_group 5 identity 0000:03:00.0 0x8086 0x020000 e1000e
    out="$(iommu_diagnose)"; assert_contains "$out" DRIVER_DEVICE; assert_not_contains "$out" "PLATFORM_AMD_FALSE_POSITIVE"
}
test_iommu_device_is_never_modified() {
    given_group 12 identity 0000:06:00.0
    iommu_diagnose >/dev/null
    [[ -d "$CEI_SYS/bus/pci/devices/0000:06:00.0" && -d "$CEI_SYS/kernel/iommu_groups/12/devices/0000:06:00.0" ]] || _fail "el dispositivo fue alterado"
    [[ ! -e "$CEI_SYS/bus/pci/devices/0000:06:00.0/remove" ]]
    assert_no_calls
}
test_iommu_disabled_in_firmware() {
    rm -rf "$CEI_SYS/firmware/acpi"
    out="$(iommu_diagnose || true)"; assert_contains "$out" "desactivado en la BIOS"
}
test_iommu_report_has_no_personal_identifiers() {
    given_group 12 identity 0000:06:00.0
    given_cmdline "quiet root=UUID=11111111-2222-3333 resume=/dev/nvme0n1p3 cryptdevice=PARTUUID=abcd:root"
    out="$(iommu_write_report)"
    assert_not_contains "$out" "11111111"; assert_not_contains "$out" "nvme0n1p3"; assert_not_contains "$out" "abcd"
    assert_not_contains "$out" "$HOME"
    # el generador nunca consulta hostname ni usuario
    ! declare -f iommu_write_report | grep -Eq 'hostname|uname -n|HOSTNAME|\$USER|whoami|/etc/machine-id' || _fail "lee datos identificativos"
}
test_package_install_error_is_reported() {         # error de instalación de paquetes
    given_pkgs bash
    export MOCK_PACMAN_S_FAIL=1 ASSUME_YES=1
    rc=0; out="$(eac_install_deps)" || rc=$?
    assert_rc "$rc" 1; assert_contains "$out" "La instalación de paquetes falló"
}
test_unknown_package_requires_full_upgrade_not_partial() {
    given_pkgs bash; echo bash >"$MOCK_DIR/repo"; export ASSUME_YES=0
    rc=0; out="$(eac_install_deps </dev/null)" || rc=$?
    assert_contains "$out" "nunca una sincronización parcial"
    assert_not_contains "$(cat "$MOCK_DIR/calls")" "-Sy "
}
test_backup_creates_private_dir_without_leaking_keys_to_log() {
    mkdir -p "$CEI_SBCTL_DIR/keys/db"; echo SECRETKEY >"$CEI_SBCTL_DIR/keys/db/db.key"
    LOG_FILE="$SB/log"; : >"$LOG_FILE"
    backup_create >/dev/null
    d="$(backup_latest)"; [[ -d "$d" ]] || _fail "sin copia"
    assert_eq "$(stat -c %a "$d")" 700; assert_eq "$(stat -c %a "$d/sbctl-dir.tar.gz")" 600
    ! grep -q SECRETKEY "$LOG_FILE" || _fail "clave privada en el log"
    [[ -f "$d/etc-default-limine" ]] || _fail "falta la copia de Limine"
}
test_rollback_restores_limine_config() {
    backup_create >/dev/null; echo 'ENABLE_UKI=yes' >"$CEI_ETC/default/limine"
    export ASSUME_YES=1 DRY_RUN=0
    confirm_strict() { return 0; }
    backup_rollback >/dev/null
    assert_contains "$(cat "$CEI_ETC/default/limine")" "ENABLE_UKI=no"
}
test_permission_failure_degrades_gracefully() {    # fallos de permisos
    export CEI_ASSUME_ROOT=0 MOCK_SUDO_DENY=1
    rc=0; out="$(eac_verify)" || rc=$?
    assert_rc "$rc" 126; assert_contains "$out" "Sin privilegios"
    assert_eq "$(sb_ca_state)" unknown
    assert_eq "$(state_detect)" "$( [[ "$(sb_enabled_raw)" == 1 ]] && echo VALIDATION || echo WAITING_FOR_SETUP_MODE)"
}
test_module_signature_failure_is_wrong_entry_not_resign() {   # regresión SC2221
    printf '[FAIL] Module signatures are not enforced\n' | given_eac_status
    out="$(eac_verify)"; assert_contains "$out" "entrada equivocada"; assert_not_contains "$out" "re-firmado"
}
test_backup_survives_unreadable_optional_file() {   # regresión: grub.cfg ilegible abortaba la copia
    [[ "$(id -u)" -eq 0 ]] && return 0                # como root todo es legible: no aplica
    mkdir -p "$CEI_BOOT_DIR/grub"; echo x >"$CEI_BOOT_DIR/grub/grub.cfg"; chmod 000 "$CEI_BOOT_DIR/grub/grub.cfg"
    mkdir -p "$CEI_SBCTL_DIR/keys"
    rc=0; out="$(backup_create 2>&1)" || rc=$?
    chmod 600 "$CEI_BOOT_DIR/grub/grub.cfg"
    assert_rc "$rc" 0; assert_contains "$out" "No se pudo copiar"; assert_contains "$out" "Copia creada"
    [[ -f "$(backup_latest)/sbctl-dir.tar.gz" ]] || _fail "la copia quedó incompleta"
}
