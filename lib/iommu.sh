#!/usr/bin/env bash
# shellcheck shell=bash
# iommu.sh - diagnóstico avanzado de «IOMMU is bypassed by <dispositivo>».
# SOLO LECTURA: no deshabilita, oculta ni modifica dispositivos PCI, ni altera eac-status.

# Imprime líneas "grupo|slot" de los dispositivos en grupos de tipo identity.
iommu_identity_devices() {
    local g d
    for g in "$CEI_SYS"/kernel/iommu_groups/*; do
        [[ -r "$g/type" ]] || continue
        [[ "$(cat "$g/type")" == identity ]] || continue
        for d in "$g"/devices/*; do
            [[ -e "$d" ]] && printf '%s|%s\n' "$(basename "$g")" "$(basename "$d")"
        done
    done
}

iommu_group_types() {
    local g
    for g in "$CEI_SYS"/kernel/iommu_groups/*; do [[ -r "$g/type" ]] && cat "$g/type"; done | sort | uniq -c | sed 's/^ *//'
}

# Clasificación heurística. Imprime "<categoria>|<explicacion>".
#  AMD_GPU | PLATFORM_AMD_FALSE_POSITIVE | DRIVER_DEVICE | UNKNOWN
iommu_classify_device() {
    local slot="$1" dev="$CEI_SYS/bus/pci/devices/$1" vendor class driver="" pasid="unknown" cpu
    vendor="$(read_file "$dev/vendor")"; class="$(read_file "$dev/class")"
    [[ -L "$dev/driver" ]] && driver="$(basename "$(readlink "$dev/driver")")"
    cpu="$(hw_cpu_vendor)"
    if have lspci; then
        if ro_root lspci -vv -s "$slot" 2>/dev/null | grep -qi 'process address space\|PASID'; then pasid=yes
        elif ro_root true 2>/dev/null; then pasid=no; fi
    fi
    if [[ "$vendor" == 0x1002 && "$class" == 0x03* ]]; then
        echo "AMD_GPU|GPU AMD: el kernel la deja en identity por defecto; eac-status la tolera como aviso."; return 0
    fi
    if [[ "$cpu" == AMD && ( "$vendor" == 0x1022 || "$vendor" == 0x1002 ) ]]; then
        echo "PLATFORM_AMD_FALSE_POSITIVE|Dispositivo de la plataforma AMD (PASID: $pasid, driver: ${driver:-ninguno}). Mismo mecanismo que las incidencias CachyOS-Settings #296/#321 (falso FAIL; los mantenedores indican que se corrige con el kernel 7.4)."; return 0
    fi
    if [[ -n "$driver" ]]; then
        echo "DRIVER_DEVICE|Dispositivo con driver ($driver) en identity: no es el patrón conocido. Revisa la BIOS (IOMMU/ACS) y reporta a CachyOS."; return 0
    fi
    echo "UNKNOWN|No encaja en un patrón conocido."
}

iommu_known_issues() {
    info "Incidencias oficiales relacionadas (CachyOS-Settings):"
    note "#296  «eac-status: [FAIL] IOMMU is bypassed by 0000:0c:00.0»  (cerrada)"
    note "#321  «False FAIL on AMD IPU/NPU (amdxdna) default IOMMU identity domain»  (cerrada)"
    note "Comentarios de mantenedores: «will be fixed with 7.4» / «fixed for all devices» / «you can ignore this»."
    note "En #321 se informa de que Fortnite arranca y juega pese al [FAIL]."
    note "Caveat: esas incidencias son de GPU/NPU; tu dispositivo puede ser distinto aunque el mecanismo sea el mismo."
    if have curl && [[ "${CEI_OFFLINE:-0}" != 1 ]]; then
        local live
        live="$(curl -fsS --max-time 8 -H 'Accept: application/vnd.github+json' \
            'https://api.github.com/search/issues?q=repo:CachyOS/CachyOS-Settings+IOMMU+bypassed&per_page=5' 2>/dev/null \
            | grep -E '^\s{6}"title"' | sed -E 's/^\s*"title": "(.*)",?$/\1/' | head -5 || true)"
        if [[ -n "$live" ]]; then
            info "Búsqueda en vivo (GitHub, solo títulos):"
            while IFS= read -r l; do note "• $l"; done <<<"$live"
        fi
    fi
    note "Buscar más: $CEI_ISSUE_URL"
}

iommu_bios_hints() {
    info "Comprobaciones de BIOS relacionadas con IOMMU (los nombres varían según versión):"
    note "Busca la opción de IOMMU (AMD: «IOMMU»/«AMD-Vi»; Intel: «VT-d») y ponla en «Enabled»"
    note "de forma explícita en vez de «Auto». La ruta exacta del menú depende de la placa y de"
    note "la versión de BIOS y este instalador NO la ha verificado para tu modelo."
    hw_is_gigabyte && note "Gigabyte/AORUS: si no la encuentras, prueba con el modo «Advanced» de la BIOS."
    note "Esto asegura que el IOMMU está activo; NO cambia el dominio «identity» de dispositivos"
    note "de plataforma, que lo decide el kernel (ver las incidencias anteriores)."
}

# Genera un informe de texto para adjuntar a una incidencia (sin datos personales).
iommu_write_report() {
    local out="${1:-}"
    {
        echo "# eac-status IOMMU report (cachyos-eac-setup $CEI_VERSION)"
        echo "kernel: $(hw_kernel)"
        echo "cachyos-settings: $(pacman -Q cachyos-settings 2>/dev/null | awk '{print $2}')"
        echo "board: $(hw_board_vendor) $(hw_board_name)  BIOS: $(hw_bios_version) ($(hw_bios_date))"
        echo "cpu: $(hw_cpu_model)"
        echo "iommu group types:"; iommu_group_types | sed 's/^/  /'
        local slot
        while IFS='|' read -r _ slot; do
            [[ -n "$slot" ]] || continue
            echo "identity device: $slot"
            lspci -nnk -s "$slot" 2>/dev/null | sed 's/^/  /'
        done < <(iommu_identity_devices)
        # sin identificadores del equipo: se ocultan UUID/PARTUUID/LABEL y rutas de dispositivo
        echo "cmdline: $(read_file "$CEI_PROC/cmdline" | sed -E 's/((PART)?UUID|LABEL)=[^ ]+/\1=<oculto>/g; s#(root|resume|cryptdevice)=/dev/[^ ]+#\1=<oculto>#g')"
    } | { if [[ -n "$out" ]]; then cat >"$out"; else cat; fi; }
}

iommu_diagnose() {
    title "Diagnóstico de IOMMU (solo lectura)"
    local cpu vend; cpu="$(hw_cpu_vendor)"
    case "$cpu" in AMD) vend="AMD-Vi (tabla ACPI IVRS)" ;; Intel) vend="Intel VT-d (tabla ACPI DMAR)" ;; *) vend="desconocido" ;; esac
    info "CPU: $(hw_cpu_model) → tecnología IOMMU esperada: $vend"

    # 1. Firmware
    if iommu_acpi_present; then ok "El firmware expone la tabla ACPI del IOMMU (activado en BIOS)"
    else fail "No hay tabla IVRS/DMAR: el IOMMU está desactivado en la BIOS"; iommu_bios_hints; return 1; fi
    if iommu_active; then ok "El kernel tiene grupos IOMMU activos"
    else warn "No hay grupos IOMMU: probablemente estás en el kernel normal (el IOMMU Intel/AMD depende de la cmdline EAC)"; fi

    # 2. Configuración efectiva
    local cmd; cmd="$(read_file "$CEI_PROC/cmdline")"
    if [[ " $cmd " == *" iommu.passthrough=0 "* ]]; then ok "cmdline: iommu.passthrough=0"; else warn "cmdline sin iommu.passthrough=0 (¿arranque normal en lugar de modo EAC?)"; fi
    [[ " $cmd " == *" intel_iommu=on "* ]] && note "intel_iommu=on presente (en CPU AMD el kernel lo ignora; el juego/EAC lo exige)."
    info "Tipos de grupo IOMMU:"; iommu_group_types | while IFS= read -r l; do note "$l"; done

    # 3. Mensajes del kernel
    local msgs
    msgs="$(ro_root dmesg 2>/dev/null | grep -Ei 'AMD-Vi|DMAR|iommu' | head -12 || true)"
    [[ -z "$msgs" ]] && msgs="$(journalctl -k -b 2>/dev/null | grep -Ei 'AMD-Vi|DMAR|Default domain type' | head -12 | sed -E 's/^[A-Za-z]{3} [0-9]+ [0-9:]+ [^ ]+ kernel: //' || true)"
    if [[ -n "$msgs" ]]; then info "Mensajes relevantes del kernel:"; while IFS= read -r l; do note "$l"; done <<<"$msgs"
    else note "(sin acceso a dmesg/journal para estos mensajes)"; fi

    # 4. Dispositivos en identity
    local list n=0 group slot cls cat expl desc fp=0 other=0
    list="$(iommu_identity_devices)"
    if [[ -z "$list" ]]; then
        ok "Ningún dispositivo en dominio identity: no hay bypass de IOMMU."
        return 0
    fi
    while IFS='|' read -r group slot; do
        [[ -n "$slot" ]] || continue
        n=$((n+1))
        desc="$(lspci -nnk -s "$slot" 2>/dev/null | sed -n '1p;/driver in use/p' | tr '\n' ' ' | sed 's/  */ /g')"
        echo
        warn "Dispositivo en identity: $slot (grupo IOMMU $group)"
        note "${desc:-(lspci no disponible)}"
        local others; others="$(find "$CEI_SYS/kernel/iommu_groups/$group/devices" -mindepth 1 -maxdepth 1 -printf '%f ' 2>/dev/null)"
        note "Dispositivos del grupo: ${others:-?}"
        cls="$(iommu_classify_device "$slot")"; cat="${cls%%|*}"; expl="${cls#*|}"
        note "Clasificación (heurística, no concluyente): $cat"
        note "$expl"
        case "$cat" in AMD_GPU) ;; PLATFORM_AMD_FALSE_POSITIVE) fp=$((fp+1)) ;; *) other=$((other+1)) ;; esac
    done <<<"$list"
    echo
    info "Origen probable: ${fp} caso(s) de limitación del kernel/falso positivo, ${other} de otro tipo (firmware/hardware/config por verificar)."
    iommu_known_issues
    iommu_bios_hints
    echo
    info "Qué NO hace este instalador (a propósito): no desactiva ni «remove»-ea dispositivos PCI, no oculta"
    note "dispositivos ni falsea eac-status. Opciones legítimas: actualizar el kernel EAC (7.4 según"
    note "los mantenedores), comprobar BIOS, o reportar con el informe de abajo."
    info "Informe para adjuntar a una incidencia:   $0 --diagnose-iommu --report"
    return 0
}
