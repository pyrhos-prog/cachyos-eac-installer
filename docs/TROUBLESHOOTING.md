# Solución de problemas

Orden de trabajo: `sudo bash cachyos-eac-setup.sh --check` → `--diagnose` → (IOMMU) `--diagnose-iommu`.

| Síntoma | Causa / solución |
|---|---|
| Opciones de EAC «missing from the kernel command line» | Arrancaste la entrada equivocada → `--boot-eac` |
| «has 2 signatures» / «Database Key» | Un fichero oficial fue re-firmado → `sudo pacman -Syu && sudo eac-setup` (`--repair`) |
| «Boot was not verified by CachyOS EAC CA» | Si es lo único que falla, el firmware no registró la CA (en MSI: ver wiki). Arranca con `--boot-eac` |
| Limine arranca en vez de EAC | Falta la entrada UEFI «CachyOS EAC» → `--repair` |
| Un módulo no carga en el kernel EAC | Los DKMS no están firmados; usa los paquetes `linux-cachyos-eac-*` |
| Setup Mode se desactiva solo (Gigabyte) | Ver GIGABYTE.md |
| «Hay varios cargadores instalados» | Indica el tuyo: `EAC_BOOT_MANAGER=limine bash cachyos-eac-setup.sh --install` |
| «Falta el repositorio [cachyos]» (Arch) | Ver INSTALLATION.md → Arch Linux |
| systemd-boot con la ESP en `/efi` o `/boot/efi` | `eac-setup` exige la ESP en `/boot` con systemd-boot y rEFInd |

## `[FAIL] IOMMU is bypassed by <dispositivo>`
`eac-status` marca como fallo cualquier dispositivo en dominio IOMMU `identity` que no sea una GPU AMD. El `amd_iommu` del kernel pone
dispositivos de la plataforma AMD en `identity` incluso con `iommu.passthrough=0`.

- Incidencias oficiales, ambas **cerradas**: CachyOS-Settings [#296](https://github.com/CachyOS/CachyOS-Settings/issues/296) y
  [#321](https://github.com/CachyOS/CachyOS-Settings/issues/321). Los mantenedores indican que es un falso FAIL que se corrige con el kernel **7.4**; #321 informa de que Fortnite arranca y juega pese al aviso.
- Ojo: esos casos son de GPU y NPU. Con un dispositivo distinto (por ejemplo el «PCIe Dummy Function» 1022:145a de los Ryzen 5000G) el mecanismo es el mismo, pero no es el mismo caso. El instalador lo clasifica de forma heurística y así lo indica.
- El informe de `--report` oculta UUIDs, PARTUUIDs y rutas de disco de la cmdline; revísalo antes de publicarlo.
- Qué hacer: actualizar el kernel EAC cuando salga 7.4, asegurar IOMMU «Enabled» en BIOS, o reportar con `--diagnose-iommu --report`.
- Qué **no** hace el instalador a propósito: «remove» de dispositivos PCI, ocultarlos o falsear `eac-status`.
- Mientras exista algún FAIL oficial, el instalador **no** declara COMPLETED.
