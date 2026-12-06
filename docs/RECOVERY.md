# Recuperación

| Elemento | ¿Reversible por el instalador? | Cómo |
|---|---|---|
| `/etc/default/limine`, `limine.conf`, `loader/` de la ESP | Sí | `--rollback` |
| `BootOrder` | Sí | `--rollback` |
| Snapshot Btrfs (snapper `root`) | Si existe | `snapper rollback` |
| Claves en el firmware (CA de EAC, sbctl, Microsoft) | **No** | BIOS: borrar/restaurar claves (puede pedir BitLocker/LUKS) |
| Paquetes instalados | **No** | `sudo pacman -Rns linux-cachyos-eac systemd-boot-cachyos-signed …` |

Copias: `/var/lib/cachyos-eac-setup/backups/<fecha>/` (700). Incluyen `efibootmgr -v`, estado de sbctl, certificados públicos
enrolados y un `.tar.gz` (600) de `/var/lib/sbctl` **con claves privadas**: no lo compartas ni lo subas. Las variables UEFI no se
vuelcan en bruto (no hay procedimiento seguro y portable).

Si el PC no arranca tras tocar Secure Boot: BIOS → desactiva Secure Boot (o restaura claves de fábrica) y arranca Limine/Windows.
Windows Boot Manager nunca se modifica.
