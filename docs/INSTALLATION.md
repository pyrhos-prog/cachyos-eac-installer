# Instalación paso a paso

Requisitos: CachyOS (o Arch Linux con el repositorio `[cachyos]`), UEFI, TPM 2.0 (fTPM/PTT sirve), IOMMU activo en BIOS,
`cachyos-settings ≥ 1.4.4`, y uno de los cargadores que soporta `eac-setup`: systemd-boot, Limine, rEFInd o GRUB (experimental).

## Arch Linux (sin CachyOS)
Los paquetes necesarios (`cachyos-settings`, que trae `eac-setup`, `cachyos-eac-signing-key` y `systemd-boot-cachyos-signed`)
solo están en el repositorio `[cachyos]`. Añádelo siguiendo la [guía oficial](https://wiki.cachyos.org/features/optimized_repos/)
y lee sus avisos antes: `[cachyos]` incluye un pacman modificado. Además, `cachyos-settings` aplica ajustes de sistema de CachyOS.
El instalador detecta si falta el repositorio y se detiene explicándolo, pero **no** lo añade por ti.

## Comprobaciones previas (bloquean la instalación)
Sin UEFI, sin TPM 2.0, IOMMU desactivado en BIOS, arranque desde snapshot, ESP no encontrada, cargador desconocido o
varios a la vez (usa `EAC_BOOT_MANAGER=`), `ENABLE_UKI=yes` en Limine, ESP fuera de `/boot` con systemd-boot/rEFInd,
`/boot` cifrado con GRUB, o sin sudo/doas.

1. `bash cachyos-eac-setup.sh --audit` — solo lectura.
2. `bash cachyos-eac-setup.sh --install`. Fases (la real se deduce del sistema, no del fichero de estado):

| Fase | Qué ocurre | ¿Acción tuya? |
|---|---|---|
| AUDIT / BACKUP | Inventario y copia en `/var/lib/cachyos-eac-setup/backups/<fecha>` | No |
| DEPENDENCIES | `pacman -S --needed` de sbctl, sbsigntools, tpm2-tools, efibootmgr, cachyos-eac-signing-key, linux-cachyos-eac, systemd-boot-cachyos-signed (+ driver NVIDIA EAC si procede). Si falta algo en la base de datos se ofrece `pacman -Syu` completo | Confirmar |
| WAITING_FOR_SETUP_MODE | El firmware debe estar en Setup Mode | **BIOS** (ver GIGABYTE.md) |
| KEY_ENROLLMENT / EAC_CONFIGURATION | `eac-setup` oficial | Confirmar |
| WAITING_FOR_SECURE_BOOT | Activar Secure Boot | **BIOS** |
| WAITING_FOR_EAC_BOOT | `--boot-eac` (`eac-setup boot`): un solo arranque en modo EAC | Confirmar reinicio |
| VALIDATION / TROUBLESHOOTING | `eac-status` | Con `sudo` |
| COMPLETED | Cero fallos oficiales | — |

3. Tras cada reinicio, vuelve a lanzar `--resume`.
4. No arranques el kernel `linux-cachyos-eac` desde el menú de tu cargador: no pasa las comprobaciones. Usa siempre `--boot-eac`
   (con systemd-boot también vale elegir «CachyOS (EAC)» en su menú).

Aviso: cambiar claves de Secure Boot puede pedir la clave de recuperación de BitLocker o la contraseña de un LUKS ligado al TPM.
