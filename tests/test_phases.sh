#!/usr/bin/env bash
# Máquina de estados: la fase se DEDUCE del sistema, no del fichero.

test_clean_install_missing_packages() {            # instalación limpia
    given_pkgs bash
    assert_eq "$(state_detect)" DEPENDENCIES
}
test_clean_install_waits_for_setup_mode() {        # Setup Mode desactivado
    given_setupmode 0; given_sb 0
    assert_eq "$(state_detect)" WAITING_FOR_SETUP_MODE
    assert_eq "$(sb_classify | cut -d'|' -f1)" 1
}
test_setup_mode_enabled_goes_to_key_enrollment() { # Setup Mode activado
    given_setupmode 1; given_sb 0
    assert_eq "$(state_detect)" KEY_ENROLLMENT
    assert_eq "$(sb_classify | cut -d'|' -f1)" 2
}
test_partial_install_needs_eac_configuration() {   # instalación parcial: CA sí, entrada EAC no
    given_ca; given_sb 0; given_setupmode 0
    assert_eq "$(state_detect)" EAC_CONFIGURATION
}
test_partial_keys_scenario5() {                    # claves registradas parcialmente
    given_ca; given_sb 0; given_setupmode 0          # CA enrolada pero sin clave db de sbctl
    assert_eq "$(sb_classify | cut -d'|' -f1)" 5
}
test_waits_for_secure_boot() {
    given_ca; given_eac_entry; given_sb 0
    assert_eq "$(state_detect)" WAITING_FOR_SECURE_BOOT
}
test_waits_for_eac_boot() {
    given_ca; given_eac_entry; given_sb 1
    assert_eq "$(state_detect)" WAITING_FOR_EAC_BOOT
}
test_secure_boot_correct_scenario3() {             # Secure Boot correctamente configurado
    given_ca; given_sb 1
    assert_eq "$(sb_classify | cut -d'|' -f1)" 3
}
test_secure_boot_incompatible_certs_scenario4() {  # certificados incompatibles
    given_sb 1; : >"$MOCK_DIR/enrolled"
    assert_eq "$(sb_classify | cut -d'|' -f1)" 4
}
test_completed_installation() {                    # instalación completada
    given_ca; given_eac_entry; given_sb 1; given_eac_boot; status_all_ok
    assert_eq "$(state_detect)" COMPLETED
}
test_failed_official_check_is_not_completed() {    # nunca COMPLETED con FAIL oficial
    given_ca; given_eac_entry; given_sb 1; given_eac_boot
    printf '[ OK ] Secure Boot is enabled\n[FAIL] IOMMU is bypassed by 0000:06:00.0\n' | given_eac_status
    assert_eq "$(state_detect)" TROUBLESHOOTING
}
test_interruption_between_phases_trusts_real_state() {   # interrupción entre fases
    printf 'phase=COMPLETED\n' >"$CEI_STATE_DIR/state"          # el fichero miente
    given_sb 0; given_setupmode 0
    assert_eq "$(state_detect)" WAITING_FOR_SETUP_MODE
    out="$(status_show)"; assert_contains "$out" "no coincide"
}
test_rerun_is_idempotent_when_completed() {        # ejecución repetida
    given_ca; given_eac_entry; given_sb 1; given_eac_boot; status_all_ok
    flow_install 0 >/dev/null; flow_install 1 >/dev/null
    assert_no_calls
    assert_eq "$(state_detect)" COMPLETED
}
test_state_file_written_with_restrictive_perms() {
    given_ca; given_eac_entry; given_sb 1; given_eac_boot
    flow_install 0 >/dev/null
    assert_eq "$(stat -c %a "$CEI_STATE_DIR/state")" 600
}
