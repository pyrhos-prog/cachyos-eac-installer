# Arquitectura

```
cachyos-eac-setup.sh   CLI, menú, despacho, lock (flock)
lib/common.sh          salida [OK]/[FAIL]…, logs, as_root/ro_root/run_mut (dry-run), confirm/confirm_strict
lib/hardware.sh        detección dinámica (DMI, CPU, GPU, UEFI, ESP, TPM, IOMMU, red)
lib/secureboot.sh      estado SB/Setup Mode (efivars), CA enrolada, 5 escenarios, guías de BIOS
lib/bootloader.sh      cargador (misma detección que eac-setup), entrada EAC según el modo, ficheros de la ESP
lib/eac.sh             dependencias, eac-setup/eac-status, explicaciones, verificación dinámica
lib/iommu.sh           diagnóstico IOMMU (solo lectura)
lib/state.sh           máquina de estados (deducida del sistema)
lib/backup.sh          copias y restauración compatible
lib/diagnostics.sh     auditoría, status, diagnose, repair, flujo install/resume
tests/                 framework propio + mocks (PATH) + sandbox de sysfs/procfs/ESP
```

Principios: orquestar lo oficial; la fase se **deduce** del sistema (el fichero `/var/lib/cachyos-eac-setup/state` es informativo);
`ro_root` (sudo -n, nunca pregunta) para lecturas, `run_mut` para mutaciones (respeta `--dry-run`); `ro_root` devuelve 126 = «desconocido»,
no error; las acciones destructivas se confirman en TTY; un máximo de 5 iteraciones de fase por ejecución evita bucles; nunca reinicia solo.

Dos modos de entrada EAC, igual que `eac-setup boot`:
- systemd-boot: `ESP/loader/entries/cachyos-eac.conf` en el propio systemd-boot.
- Limine/rEFInd/GRUB: además `ESP/EFI/cachyos-eac/systemd-bootx64.efi` y la entrada UEFI «CachyOS EAC» (BootNext).

La detección del cargador replica la de `eac-setup`: `EAC_BOOT_MANAGER`, luego la etiqueta de BootCurrent o de la primera
de BootOrder (ignorando «CachyOS EAC»), y si no, los ficheros instalados. systemd-boot se registra como «Linux Boot Manager»,
que no coincide por etiqueta, así que se reconoce por `EFI/systemd/systemd-bootx64.efi`.

Privilegios: `sudo` o `doas` (`priv_cmd`). sudo limpia el entorno, así que `EAC_BOOT_MANAGER` se pasa con `env`.

Variables para pruebas: `CEI_SYS CEI_PROC CEI_ETC CEI_ESP CEI_BOOT_DIR CEI_STATE_DIR CEI_SBCTL_DIR CEI_ASSUME_ROOT CEI_PRIV_CMD CEI_OFFLINE`.
