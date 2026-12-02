# FileServer en FreeBSD con jails (`files01`)

**Responsable:** Estudiante B · **Fase:** 3 · **Decisión:** [ADR-0003 §6](../docs/decisiones/0003-alcance-servicios-respuestas-profesor.md) (consultas C1 y C2 del profesor: FileServer en FreeBSD con jails, con FTP, SMB y NFS)

| Campo | Valor |
|---|---|
| VM | `files01` · FreeBSD **15.1-RELEASE arm64** · 1 GB RAM · 1 CPU · disco de 12 GB (UFS) |
| NIC 1 · NAT | `em0` (DHCP de VirtualBox, DNS fijo en `10.0.2.3`) |
| NIC 2 · LAN | `em1` · `10.10.10.50/24` en `lan-paas`; lleva los alias de las jails `ftp` y `smb` |
| NIC 3 · LAN | `em2`, sin IP en el anfitrión: es de la jail `nfs` (VNET) |
| Acceso | `ssh zekken@10.10.10.50`, solo con llave; `sudo` para el grupo `wheel`; `root` bloqueado |

| Jail | IP | Servicio | Tipo de jail | Datos |
|---|---|---|---|---|
| `ftp` | 10.10.10.51 | pure-ftpd 1.0.54, usuario virtual `ftpuser`, pasivo 30000–30009 | Alias en `em1` (pila de red del anfitrión) | `/srv/ftp/ftpuser` |
| `smb` | 10.10.10.52 | Samba 4.23, recurso `compartido`, solo TCP 445 y SMB 3.1.1 mínimo | Alias en `em1` | `/srv/compartido` |
| `nfs` | 10.10.10.53 | `nfsd` NFSv4 (sistema base), solo TCP | **VNET** con `em2` y `allow.nfsd` | `/srv/nfs` (`-mapall=1000:1000`) |

Los datos de las tres quedan con dueño uid/gid 1000, igual que en el respaldo Docker. Las jails están en `/usr/local/jails/<nombre>` (sistema base completo, `jail.conf` en `/etc/jail.conf`) y arrancan con la VM (`jail_enable`).

## Instalación

```bash
# En el Mac, desde la raíz del repo (ISO ya descargada y verificada, ver crear-vm.sh):
bash freebsd/crear-vm.sh
bash freebsd/instalar-por-consola.sh   # ~8 min; pide Enter después de revisar cada captura
# Primer ingreso: ver abajo. Después, las jails (pide sudo y las claves de FTP y SMB del gestor):
scp freebsd/crear-jails.sh zekken@10.10.10.50:/tmp/ && ssh -t zekken@10.10.10.50 'sudo sh /tmp/crear-jails.sh'
```

- `instalar-por-consola.sh` escribe en la consola de la VM y corre `bsdinstall script` con [`installerconfig`](installerconfig): partición automática UFS, `kernel` + `base`, red, DNS, usuario `zekken` con las llaves de A y B, SSH solo con llave y `sudo`.
- [`crear-jails.sh`](crear-jails.sh) es idempotente: se puede volver a correr para aplicar cambios de configuración (reinicia las jails).

**Primer ingreso** (lo hace cada estudiante, no Claude): `zekken` se crea sin clave y `root` queda sin clave.

```bash
ssh -t zekken@10.10.10.50 passwd                  # clave de zekken (la pide sudo); guardarla en el gestor
```

```bash
ssh -t zekken@10.10.10.50 'sudo pw lock root'     # root sin acceso directo: se administra con sudo
```

**Apagar:** `ssh -t zekken@10.10.10.50 'sudo shutdown -p now'`. El botón de apagado ACPI de VirtualBox (`controlvm acpipowerbutton`) no hace nada en esta VM arm64.

## Prueba de la demo

```bash
ssh zekken@10.10.10.50 jls                                                  # las tres jails
ssh -t zekken@10.10.10.20 'sudo bash ~/paas/docker/probar-montajes.sh todos' # monta los tres desde web01
```

**Resultado (2026-12-01):**

| Prueba | Resultado |
|---|---|
| `jls` en `files01` | `ftp` 10.10.10.51, `smb` 10.10.10.52 y `nfs` (VNET, sin IP visible desde el anfitrión) |
| Puertos desde `web01` | 21, 445 y 2049 abiertos |
| FTP desde `web01` | `/mnt/ftp` (`fuse.rclone`); archivo escrito y leído, aparece en `jails/ftp/srv/ftp/ftpuser/` con dueño 1000 |
| SMB desde `web01` | `/mnt/smb` (`cifs`, `vers=3.1.1`); archivo escrito y leído, aparece en `jails/smb/srv/compartido/` |
| NFS desde `web01` | `/mnt/nfs` (`nfs4`, `vers=4.2`, `proto=tcp`); archivo escrito y leído, aparece en `jails/nfs/srv/nfs/` con dueño 1000 |
| DNS | `ftp`, `smb`, `nfs` y `files01.paas.internal` resuelven en el BIND de `docker01`, con PTR |

## Problemas encontrados (y cómo se resolvieron)

| Problema | Causa | Solución |
|---|---|---|
| ¿Corre FreeBSD arm64 en VirtualBox sobre Apple Silicon? (riesgo de ADR-0003) | No se había probado | **Sí**: la ISO `disc1` de 15.1 arranca con EFI y ve las NIC `82540EM` (`em`) y el disco VirtIO-SCSI (`da0`) |
| El instalador no encontraba `kernel.txz`/`base.txz` | El `disc1` de 15.x trae paquetes pkgbase, no los conjuntos clásicos | Se bajan del sitio oficial y se verifican contra el `MANIFEST` |
| `bsdinstall script` fallaba con "Transient resolver failure" | Rehace su `/etc` temporal y pierde el DNS | Los conjuntos se bajan antes, desde la shell, a un tmpfs (`/tmp` de la ISO tiene 20 MB) |
| `nfsd` no arrancaba: "can't Add UDP socket" | Por defecto abre TCP y UDP (`-u -t`); en la jail VNET el UDP falla | `nfs_server_flags="-t"`: NFSv4 solo usa TCP |
| Samba no podía montar `fdescfs` | Una jail no puede montar sistemas de archivos ni cargar módulos | El anfitrión carga `fdescfs` y lo monta en la jail desde `jail.conf` (`mount +=`) |
| El cliente SMB cortaba la conexión ("Server abruptly closed") | Las jails usaban el DNS del NAT (10.0.2.3), que no responde a su IP de la LAN: cada consulta tardaba 15 s y Samba busca su propio nombre al negociar | Las jails usan el BIND de `docker01` y tienen los nombres de las jails en su `/etc/hosts` |
| `smbd` intentaba abrir `[::]:445` ("Protocol not supported") | La jail solo tiene IPv4 | `interfaces = 10.10.10.52` y `bind interfaces only = yes` |

## Preguntas probables en la defensa

- ¿Qué es una jail y en qué se diferencia de un contenedor Docker y de una VM? Comparte el kernel del anfitrión, como un contenedor, pero es una función nativa del kernel de FreeBSD (desde el 2000), con su propio árbol de archivos, usuarios, procesos e IP. Una VM tiene su propio kernel.
- ¿Por qué `ftp` y `smb` usan un alias y `nfs` una jail VNET? Un alias es lo más liviano: la jail usa la pila de red del anfitrión, restringida a su IP. `nfsd`/`mountd` necesitan su propia pila de red (VNET) y `allow.nfsd` (jail(8)). Se le entrega una NIC entera (`em2`) en lugar de un bridge con `epair`, que exigiría modo promiscuo en la red host-only de macOS.
- ¿Por qué la raíz de la jail `nfs` es un montaje nullfs sobre sí misma? jail(8): con `allow.nfsd`, la raíz de la jail tiene que ser un punto de montaje para que `mountd` pueda exportarla.
- ¿Cómo se protege el NFS sin usuario ni clave? Solo acepta la red `10.10.10.0/24` (`/etc/exports`) y `-mapall` guarda todo como uid 1000: ningún cliente puede escribir como root.
- ¿Por qué el DNS de las jails es el BIND y no el del NAT? Ver la tabla de problemas: una jail con alias solo puede usar su IP de la LAN como origen.
