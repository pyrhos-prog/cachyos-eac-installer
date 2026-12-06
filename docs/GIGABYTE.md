# Placas Gigabyte / AORUS

Verificado en una **B550M AORUS ELITE (BIOS FHb)**. Los nombres de menú pueden variar con la versión de BIOS.

## Entrar en Setup Mode
Si reinicias con F10 tras «Reset To Setup Mode», la BIOS restaura las claves de fábrica y Setup Mode vuelve a quedar desactivado.
Lo que funcionó:
1. `systemctl reboot --firmware-setup`
2. Boot → Secure Boot, con Secure Boot **desactivado**.
3. Secure Boot Mode: **Custom**.
4. **Reset To Setup Mode**, confirma la primera advertencia.
5. **Rechaza** la segunda pregunta de reiniciar sin guardar, si aparece.
6. Save & Exit → **Boot Override** → Limine.
7. `sudo sbctl status` → `Setup Mode: Enabled`, `Secure Boot: Disabled`, `Vendor Keys: none`.

## Claves duplicadas
En Gigabyte/ASUS **no** uses `sbctl enroll-keys --firmware-builtin`: puede duplicar `builtin-db` y causar «Secure Boot Violation»
(guía oficial de CachyOS). `eac-setup` ya lo evita en estas placas (usa `--microsoft --custom`). El instalador avisa si
`sbctl status` muestra `builtin-db` repetido; recuperación: volver a Setup Mode y registrar sin `--firmware-builtin`.

## Activar Secure Boot
Secure Boot: Enabled · Mode: Custom · CSM: Disabled · System Mode: User.
No uses: Restore Factory Keys, Reset To Setup Mode, Clear TPM.
