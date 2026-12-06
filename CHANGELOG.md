# Changelog

## 1.1.0
- Portabilidad: soporta los 4 cargadores de `eac-setup` (systemd-boot con su entrada propia; Limine, rEFInd y GRUB con entrada UEFI aparte), con la misma detección que `eac-setup` y `EAC_BOOT_MANAGER`.
- ESP obtenida con `bootctl --print-esp-path`, más un respaldo para automount.
- Comprobaciones previas que replican las condiciones en las que `eac-setup` se detiene.
- Arch Linux: detecta si falta el repo `[cachyos]` y avisa de los efectos de `cachyos-settings`.
- sudo o doas; avisos de LUKS ligado al TPM; snapshots con Snapper o Timeshift; copia de la configuración de GRUB y rEFInd.
- Corregido: «Module signatures are not enforced» mostraba la explicación de «fichero re-firmado» (encontrado con ShellCheck SC2221).
- El informe de IOMMU oculta UUIDs y rutas de disco.
- CI en GitHub Actions: ShellCheck y tests en Arch y Ubuntu. 71 pruebas.

## 1.0.0
- Primera versión: auditoría, backups, dependencias, orquestación de `eac-setup`/`eac-status`, máquina de estados,
  guía Gigabyte/AORUS, diagnóstico IOMMU (con referencias a CachyOS-Settings #296/#321), menú y CLI, 52 pruebas.
