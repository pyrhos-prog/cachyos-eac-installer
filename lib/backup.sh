#!/usr/bin/env bash
# shellcheck shell=bash
# backup.sh - copias de seguridad previas y restauración compatible.
#
# REVERSIBLE automáticamente: /etc/default/limine, limine.conf, entradas de la ESP
#   (EFI/cachyos-eac, loader/), BootOrder, snapshot Btrfs (si hay snapper).
# NO reversible automáticamente: las CLAVES de Secure Boot ya registradas en el firmware
#   (hay que borrarlas desde la BIOS) y los paquetes instalados (pacman -Rns manual).

BACKUP_ROOT() { printf '%s/backups' "$CEI_STATE_DIR"; }

backup_latest() { find "$(BACKUP_ROOT)" -mindepth 1 -maxdepth 1 -type d 2>/dev/null | sort | tail -1; }

backup_create() {
    title "Fase 1 · Copia de seguridad"
    bl_init_esp
    local ts dir; ts="$(date +%Y%m%d-%H%M%S)"; dir="$(BACKUP_ROOT)/$ts"
    info "Destino: $dir (permisos 700; las claves privadas NO se escriben en logs)"
    if [[ "$DRY_RUN" == 1 ]]; then
        skip "[dry-run] se guardarían: config del cargador, ESP, efibootmgr, sbctl, paquetes, snapshot"; return 0
    fi
    priv_validate || { fail "Se necesitan privilegios para la copia."; return 1; }

    # Comillas simples a propósito: el script corre como root y recibe los valores como
    # argumentos posicionales ($1..$5), sin interpolarlos en el código.
    # shellcheck disable=SC2016
    as_root bash -c '
        set -e
        umask 077
        dir="$1"; esp="$2"; sys_keys="$3"; etc="$4"; boot="$5"
        mkdir -p "$dir"
        chmod 700 "$dir" "$(dirname "$dir")"
        # Copia opcional: si el origen no existe se omite; si no se puede copiar, avisa
        # pero NO aborta el resto de la copia de seguridad.
        cpo() { [ -e "$1" ] || return 0; cp -a "$1" "$2" 2>/dev/null || echo "[WARN] No se pudo copiar $1" >&2; }
        cpo "$etc/default/limine" "$dir/etc-default-limine"
        cpo "$etc/default/grub" "$dir/etc-default-grub"
        cpo "$boot/grub/grub.cfg" "$dir/grub.cfg"
        if [ -n "$esp" ]; then
            cpo "$esp/limine.conf" "$dir/limine.conf"
            cpo "$esp/loader" "$dir/esp-loader"
            cpo "$esp/EFI/cachyos-eac" "$dir/esp-EFI-cachyos-eac"
            cpo "$esp/EFI/limine" "$dir/esp-EFI-limine"
            cpo "$esp/EFI/refind/refind.conf" "$dir/refind.conf"
        fi
        command -v efibootmgr >/dev/null && efibootmgr -v > "$dir/efibootmgr-v.txt" 2>&1 || true
        if command -v sbctl >/dev/null; then
            sbctl status > "$dir/sbctl-status.txt" 2>&1 || true
            sbctl list-files > "$dir/sbctl-files.txt" 2>&1 || true
            sbctl list-enrolled-keys > "$dir/sbctl-enrolled-keys.txt" 2>&1 || true
            # Certificados PÚBLICOS enrolados (no contiene claves privadas)
            sbctl --disable-landlock --quiet export-enrolled-keys --dir "$dir/enrolled-public-certs" >/dev/null 2>&1 || true
        fi
        if [ -d "$sys_keys" ]; then
            if tar -C "$(dirname "$sys_keys")" -czf "$dir/sbctl-dir.tar.gz" "$(basename "$sys_keys")" 2>/dev/null; then
                chmod 600 "$dir/sbctl-dir.tar.gz"
            else
                echo "[WARN] No se pudo guardar $sys_keys (claves de sbctl)" >&2
            fi
        fi
        pacman -Qe > "$dir/pacman-explicit.txt" 2>&1 || true
        pacman -Q  > "$dir/pacman-all.txt" 2>&1 || true
        cp -a /proc/cmdline "$dir/cmdline.txt" 2>/dev/null || true
    ' _ "$dir" "$ESP" "$CEI_SBCTL_DIR" "$CEI_ETC" "${CEI_BOOT_DIR:-/boot}" || { fail "Falló la copia de seguridad"; return 1; }
    ok "Copia creada: $dir"
    note "La copia de /var/lib/sbctl incluye claves PRIVADAS: queda en un directorio 700, fichero 600."

    if have snapper && snapper list-configs 2>/dev/null | grep -q '^root'; then
        if as_root snapper -c root create -d "cachyos-eac-setup $ts" >/dev/null 2>&1; then ok "Snapshot snapper creado (config root)"; else warn "No se pudo crear el snapshot snapper"; fi
    elif have timeshift && ro_root timeshift --list >/dev/null 2>&1; then
        if confirm "¿Crear también un snapshot de Timeshift? (en modo rsync puede tardar)"; then
            if as_root timeshift --create --scripted --comments "cachyos-eac-setup $ts" >/dev/null 2>&1; then ok "Snapshot Timeshift creado"; else warn "No se pudo crear el snapshot Timeshift"; fi
        else
            skip "Snapshot Timeshift omitido"
        fi
    else
        skip "Sin snapper (config root) ni Timeshift configurado: no se crea snapshot"
    fi
    note "Las variables UEFI de Secure Boot no se vuelcan en bruto (no hay un procedimiento seguro y portable);"
    note "se guardan los certificados públicos enrolados y el estado de sbctl."
    return 0
}

backup_rollback() {
    title "Restauración de configuración compatible"
    local dir; dir="$(backup_latest)"
    [[ -n "$dir" ]] || { fail "No hay copias en $(BACKUP_ROOT)"; return 1; }
    info "Copia más reciente: $dir"
    note "Se restaurará lo que haya en la copia: config de Limine/GRUB/rEFInd, loader/ de la ESP y BootOrder."
    note "NO se desregistran claves de Secure Boot ni se desinstalan paquetes (manual: BIOS / pacman -Rns)."
    bl_init_esp
    confirm_strict "¿Restaurar desde esa copia?" || { skip "Cancelado"; return 1; }

    [[ -f "$dir/etc-default-limine" ]] && run_mut "restaurar /etc/default/limine" cp -a "$dir/etc-default-limine" "$CEI_ETC/default/limine"
    if [[ -n "$ESP" ]]; then
        [[ -f "$dir/limine.conf" ]] && run_mut "restaurar limine.conf" cp -a "$dir/limine.conf" "$ESP/limine.conf"
        [[ -d "$dir/esp-loader" ]] && run_mut "restaurar loader/" cp -a "$dir/esp-loader/." "$ESP/loader/"
        [[ -f "$dir/refind.conf" ]] && run_mut "restaurar refind.conf" cp -a "$dir/refind.conf" "$ESP/EFI/refind/refind.conf"
    fi
    [[ -f "$dir/etc-default-grub" ]] && run_mut "restaurar /etc/default/grub" cp -a "$dir/etc-default-grub" "$CEI_ETC/default/grub"
    [[ -f "$dir/grub.cfg" ]] && run_mut "restaurar grub.cfg" cp -a "$dir/grub.cfg" "${CEI_BOOT_DIR:-/boot}/grub/grub.cfg"
    local order; order="$(sed -n 's/^BootOrder: //p' "$dir/efibootmgr-v.txt" 2>/dev/null | head -1)"
    if [[ -n "$order" ]]; then run_mut "restaurar BootOrder" efibootmgr --quiet --bootorder "$order"; fi
    ok "Restauración compatible terminada."
    note "Si quieres volver a un estado sin EAC: borra las claves desde la BIOS y/o 'sudo pacman -Rns linux-cachyos-eac systemd-boot-cachyos-signed'."
    return 0
}
