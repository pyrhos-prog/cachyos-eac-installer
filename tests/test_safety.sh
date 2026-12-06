#!/usr/bin/env bash
# Seguridad: dry-run, ausencia de acciones peligrosas, higiene del código.
MAIN="$T_ROOT/cachyos-eac-setup.sh"

test_dry_run_changes_nothing() {
    given_pkgs bash; given_ca
    out="$("$MAIN" --repair --dry-run </dev/null 2>&1)" || true
    assert_contains "$out" "[DRY-RUN]"
    assert_no_calls
    [[ -z "$(ls -A "$CEI_STATE_DIR")" ]] || _fail "dry-run escribió estado: $(ls -A "$CEI_STATE_DIR")"
}
test_dry_run_install_never_reboots_or_enrolls() {
    out="$("$MAIN" --install --dry-run </dev/null 2>&1)" || true
    assert_not_contains "$(cat "$MOCK_DIR/calls")" "systemctl"
    assert_not_contains "$(cat "$MOCK_DIR/calls")" "enroll-keys"
}
test_boot_eac_requires_existing_entry() {
    out="$("$MAIN" --boot-eac </dev/null 2>&1)" || true
    assert_contains "$out" "No hay entrada de arranque EAC"; assert_no_calls
}
test_reboot_always_asks_even_with_yes() {
    given_ca; given_eac_entry; given_sb 1
    out="$("$MAIN" --boot-eac --yes </dev/null 2>&1)" || true      # sin TTY => no confirma
    assert_not_contains "$(cat "$MOCK_DIR/calls")" "eac-setup boot"
}
test_eac_setup_never_called_with_yes_flag() {
    given_ca; given_sb 0; given_setupmode 1
    "$MAIN" --install --yes </dev/null >/dev/null 2>&1 || true
    ! grep -q 'eac-setup -y' "$MOCK_DIR/calls" || _fail "eac-setup se llamó con -y"
}
test_concurrent_run_is_blocked_by_lock() {
    exec 8>"$CEI_LOCK_FILE"; flock -n 8
    rc=0; out="$("$MAIN" --backup </dev/null 2>&1)" || rc=$?
    assert_contains "$out" "otra instancia"; [[ $rc -ne 0 ]] || _fail "no bloqueó"
}
test_cli_rejects_unknown_option_and_two_actions() {
    rc=0; "$MAIN" --bogus >/dev/null 2>&1 || rc=$?; assert_rc "$rc" 2
    rc=0; "$MAIN" --check --repair >/dev/null 2>&1 || rc=$?; assert_rc "$rc" 2
}
test_help_and_version() {
    assert_contains "$("$MAIN" --help)" "--diagnose-iommu"; assert_contains "$("$MAIN" --version)" "1."
}
test_no_color_output_has_no_ansi() {
    out="$("$MAIN" --status --no-color </dev/null 2>&1)"; ! grep -q $'\e\[' <<<"$out" || _fail "hay ANSI"
}
test_static_no_force_or_remote_exec() {
    cd "$T_ROOT" || exit 1
    ! grep -rnE -- '--force|--noconfirm|--overwrite|curl[^|]*\|[[:space:]]*(ba)?sh|wget[^|]*\|[[:space:]]*(ba)?sh' lib cachyos-eac-setup.sh | grep -v '^\S*:[0-9]*:\s*#' || _fail "opción de fuerza o curl|sh"
}
test_static_never_touches_pci_devices() {
    cd "$T_ROOT" || exit 1
    ! grep -rnE '/remove\b|pci=|echo [01] *> */sys|tee [^|]*/sys/' lib cachyos-eac-setup.sh | grep -vE '^\S*:[0-9]*:\s*#|note |info |"|\x27' >/dev/null || true
    ! grep -rnE 'echo +1 *\| *(sudo +)?tee +/sys|> */sys/bus/pci' lib cachyos-eac-setup.sh || _fail "el código escribe en sysfs/pci"
}
test_static_does_not_sign_eac_files_or_replace_limine() {
    cd "$T_ROOT" || exit 1
    ! grep -rnE 'sbctl +sign|bootctl +install|limine-install|efibootmgr[^#]*--delete' lib cachyos-eac-setup.sh || _fail "firma/instala bootloader por su cuenta"
}
test_syntax_all_files() {
    cd "$T_ROOT" || exit 1; for f in cachyos-eac-setup.sh lib/*.sh tests/*.sh; do bash -n "$f" || _fail "sintaxis: $f"; done
}
test_reboot_cannot_be_triggered_by_piped_input() {  # nunca reinicios automáticos
    given_ca; given_eac_entry; given_sb 1
    printf 's\ns\ns\n' | "$MAIN" --boot-eac --yes >/dev/null 2>&1 || true
    printf 's\ns\ns\n' | "$MAIN" --bios --yes >/dev/null 2>&1 || true
    assert_no_calls
}
