# cachyos-eac-installer

Instalador, verificador y diagnosticador **interactivo e idempotente** del entorno oficial de
Easy Anti-Cheat (Linux v2) de **CachyOS**, para CachyOS y para Arch Linux con los repositorios de CachyOS.

No reimplementa nada crítico: orquesta las herramientas oficiales `eac-setup` y `eac-status`
(paquete `cachyos-settings`) y añade auditoría, comprobaciones previas, copias de seguridad, una máquina de
estados reanudable entre reinicios, guías de BIOS por fabricante y diagnóstico de IOMMU.

> **Compatibilidad técnica ≠ soporte del juego.** Que `eac-status` salga en verde significa que el sistema
> cumple los requisitos de EAC Linux v2; no garantiza que Fortnite u otro juego funcione en Linux.

## Uso rápido

```bash
git clone https://github.com/<usuario>/cachyos-eac-installer.git
cd cachyos-eac-installer
bash cachyos-eac-setup.sh          # menú ("botón gordo": opción 2, y tras cada reinicio la 3)
```

Se lanza igual desde Fish, Bash o Zsh. **No** lo ejecutes como root: pide privilegios (sudo o doas) solo cuando hacen falta.

| Acción | Qué hace |
|---|---|
| `--install` / `--resume` | Avanza por las fases hasta que hace falta una acción tuya (BIOS o reinicio) |
| `--status` | Fase real y siguiente paso |
| `--check` | Ejecuta `eac-status` y explica cada fallo |
| `--diagnose`, `--diagnose-iommu [--report]` | Diagnósticos de solo lectura |
| `--repair` | Copia + dependencias + `eac-setup` (idempotente) |
| `--backup`, `--rollback` | Copia y restauración de la parte reversible |
| `--boot-eac`, `--bios` | Reinicio único en modo EAC / en la BIOS (siempre pregunta) |
| `--audit`, `--logs` | Auditoría de solo lectura / logs |
| `--dry-run` `--verbose` `--no-color` `--yes` | Modificadores |

Variable útil: `EAC_BOOT_MANAGER=<limine|grub|refind|systemd-boot>` si tienes varios cargadores instalados
(la misma que entiende `eac-setup`; el instalador la pasa a través de sudo).

## Compatibilidad

| | Estado |
|---|---|
| CachyOS | Soportado |
| Arch Linux + repo `[cachyos]` | Soportado, con aviso: `cachyos-settings` aplica también ajustes de sistema de CachyOS, y la wiki avisa de que `[cachyos]` incluye un pacman modificado |
| Arch Linux sin repos de CachyOS | Se detecta y se explica cómo añadirlos ([guía oficial](https://wiki.cachyos.org/features/optimized_repos/)). El instalador **no** añade repositorios por su cuenta |
| Otras distros | No (los paquetes EAC solo existen en los repos de CachyOS) |
| Limine · rEFInd · GRUB | Entrada UEFI aparte «CachyOS EAC» con BootNext; tu cargador sigue siendo el predeterminado (GRUB: experimental en `eac-setup`) |
| systemd-boot | Entrada «CachyOS (EAC)» dentro del propio systemd-boot; la ESP debe estar en `/boot` |
| AMD / Intel, NVIDIA (open o 580xx) / AMD / Intel GPU | Detectado dinámicamente |
| Placas Gigabyte/AORUS, ASUS, MSI | Instrucciones de BIOS específicas; el resto recibe instrucciones genéricas |
| sudo · doas | Ambos |
| Probado en hardware real | Gigabyte B550M AORUS ELITE + Ryzen 5700G + RTX 3060 Ti + Limine + Windows 11 (dual boot) |

El resto de combinaciones están cubiertas por pruebas con mocks, no por hardware real. Los reportes de otros equipos
son bienvenidos (adjunta `--audit` y, si aplica, `--diagnose-iommu --report`, que oculta UUIDs y rutas de disco).

## Garantías de seguridad

- `--dry-run` no escribe archivos, paquetes, claves, UEFI ni estado.
- Reinicios y `eac-setup` se confirman siempre en una terminal real. Ni `--yes` ni la entrada por tubería los saltan.
- Antes de tocar nada comprueba las condiciones en las que `eac-setup` se detendría, y aborta explicando el motivo.
- Nunca usa `curl | bash`, `--force`, `--noconfirm` ni `pacman -Sy` parcial.
- Nunca firma ficheros oficiales con claves propias, ni cambia el cargador predeterminado, ni toca Windows Boot Manager.
- Jamás desactiva, elimina ni oculta dispositivos PCI ni falsea `eac-status`.
- Los logs no contienen secretos y las copias van en directorios `700`.

## Desarrollo

```bash
bash tests/run-tests.sh                                   # 71 pruebas con mocks y sandbox: no tocan el sistema ni la UEFI
shellcheck -x -s bash -S style cachyos-eac-setup.sh lib/*.sh
```

El CI (`.github/workflows/ci.yml`) ejecuta ShellCheck y los tests en Arch Linux y en Ubuntu en cada push.

Documentación: [INSTALLATION](docs/INSTALLATION.md) · [GIGABYTE](docs/GIGABYTE.md) ·
[TROUBLESHOOTING](docs/TROUBLESHOOTING.md) · [RECOVERY](docs/RECOVERY.md) · [ARCHITECTURE](docs/ARCHITECTURE.md)

Proyecto independiente, no afiliado a CachyOS ni a Epic Games. Licencia MIT.
