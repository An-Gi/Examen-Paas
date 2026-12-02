# Convenciones (fuente única de verdad)

Si algo de aquí cambia, se cambia **primero en este archivo**, en un PR, y después en el código.

## Máquina anfitriona

| Campo | Valor |
|---|---|
| Equipo elegido | MacBook de B · Apple M2 Pro (arm64) · 16 GB RAM · macOS 26 ([ADR-0002](decisiones/0002-anfitriona-mac-arm64.md)) |
| Hipervisor | VirtualBox 7.2 (Apple Silicon) · invitados **Ubuntu Server 26.04 LTS ARM64** |
| Red host-only | `hostonlynet` **`lan-paas`** (macOS no tiene `vboxnet0`) · anfitrión `10.10.10.1/24` · IPs fijas en las VMs |

## Inventario de nodos

| Nodo | IP LAN | NIC LAN | Rol | RAM | CPU | Responsable |
|---|---|---|---|---|---|---|
| anfitrión | 10.10.10.1 | `bridgeN` (vmnet) | Navegador de la demo, cliente VPN | — | — | A + B |
| `db01` | 10.10.10.10 | enp0s9 | MySQL 8 nativo | 1 GB | 1 | B |
| `web01` | 10.10.10.20 | enp0s9 | Apache + PHP + WordPress, cliente VPN | 1,5 GB | 1 | B |
| `docker01` | 10.10.10.30 | enp0s9 | Docker Compose (8 servicios del enunciado, ADR-0003) | 3,5 GB | 2 | A + B |
| `k8s01` | 10.10.10.40 | enp0s9 | k3s + WordPress | 3 GB | 2 | B |
| `files01` | 10.10.10.50 | em1 | FreeBSD 15.1 · FileServer en jails: `ftp` .51, `smb` .52, `nfs` .53 ([ADR-0003 §6](decisiones/0003-alcance-servicios-respuestas-profesor.md)) | 1 GB | 1 | B |
| `cliente-dhcp` | 10.10.20.100–150 (DHCP) | enp0s8 (única NIC, en `wan-dhcp`) | Cliente de la demo del DHCP extra; sin NAT ni `lan-paas` | 512 MB | 1 | B |
| EC2 `vpn` | IP elástica | ens5 | OpenVPN + Nginx reverse proxy | t3.micro | 2 | A |

- VMs ARM64 ([ADR-0002](decisiones/0002-anfitriona-mac-arm64.md), comprobado en la plantilla): **`enp0s8` = NAT** (salida a Internet, ruta por defecto) y **`enp0s9` = LAN**, sin gateway. Es al revés que en x86 (`enp0s3` NAT, `enp0s8` LAN); los scripts detectan la NIC de la LAN en lugar de suponer el nombre.
- RAM total de las VMs: 10 GB con `files01`, 10,5 GB con `cliente-dhcp` (recortada para la anfitriona de 16 GB; `cliente-dhcp` solo se enciende para la demo del DHCP).
- Rango `10.10.10.2–9`: DHCP de vmnet en `lan-paas` (el anfitrión toma `.1`). Nunca usar esas IPs como fijas. El DHCP de Docker (`07-dhcp`) **no** sirve en `lan-paas`: va en la red interna `wan-dhcp` (ADR-0003 §3).
- Red interna **`wan-dhcp`** (`intnet` de VirtualBox, sin DHCP propio): `10.10.20.0/24`. `docker01` es `10.10.20.1` (NIC 3, `enp0s10`, IP fija) y dhcpd reparte `10.10.20.100–150` con puerta de enlace `.1` y DNS `10.10.10.30`. Detalle en [`docker/07-dhcp/README.md`](../docker/07-dhcp/README.md).
- Usuario de las VMs: **`zekken`** (creado al instalar la plantilla y heredado por los clones), con acceso solo por llave SSH y `sudo`.

## Red VPN

| Elemento | Valor |
|---|---|
| Protocolo / interfaz | TCP / TAP, puerto 1194 (plan B: TCP 443) · instancia `server` |
| Subred | `10.8.0.0/24` · servidor `10.8.0.1` |
| `web01` (IP fija por CCD) | `10.8.0.20`, sin `redirect-gateway` |
| Laptop | Dinámica del pool, con `redirect-gateway` |
| Teléfono | Instancia `movil`: TCP / **TUN**, puerto 1195, subred `10.9.0.0/24`, con `redirect-gateway`. Aceptado por el profesor sin root ([pregunta #1](preguntas-profesor.md)); TAP con root/jailbreak = extra +7,5 % |

## Dominios y nombres

| Dominio | Uso |
|---|---|
| `paas.internal` | Zona interna en BIND9 (`docker01`). Se usa `.internal` porque ICANN lo reservó en 2024 para redes privadas, así que nunca va a chocar con un dominio público. |
| `examenpaas.tech` | **Público.** Registrado en name.com con el GitHub Student Developer Pack (2026-11-25). Sin registros ni redirecciones aún |
| `cms.examenpaas.tech` | Registro A → IP elástica de EC2 → Nginx → VPN → `web01` |

| Nombre interno | Apunta a | Servicio |
|---|---|---|
| `db01`, `web01`, `docker01`, `k8s01`, `files01` | su IP | Nodos |
| `www.paas.internal` | web01 | WordPress nativo |
| `cms-k8s.paas.internal` | k8s01 | WordPress en Kubernetes (Ingress) |
| `ns1`, `ldap`, `mail`, `webmail`, `cloud`, `ftp`, `smb`, `grafana`, `kuma` | docker01 | Servicios Docker |

## Puertos publicados en `docker01`

Todos se publican **solo en `10.10.10.30`**, no en `0.0.0.0`. Así se evita, por ejemplo, el choque con `systemd-resolved`, que usa `127.0.0.53:53`.

| Puerto | Servicio | Carpeta | Responsable |
|---|---|---|---|
| 53/udp, 53/tcp | BIND9 | `01-dns-bind9` | A |
| 389, 636 | OpenLDAP | `02-ldap` | A |
| 8081 | phpLDAPadmin | `02-ldap` | A |
| 25, 143, 465, 587, 993 | docker-mailserver | `03-email` | A |
| 8082 | Roundcube | `03-email` | A |
| 8080 | OwnCloud | `04-owncloud` | B |
| 21, 30000–30009 | pure-ftpd (pasivo) · **respaldo**, apagado: el FileServer real está en `files01` | `90-respaldo-ftp` | B |
| 445 | Samba · **respaldo**, apagado | `90-respaldo-smb` | B |
| 67/udp (host, solo en `enp0s10`, red `wan-dhcp`) | DHCP (extra) | `07-dhcp` | B |
| 3001 | Uptime Kuma (panel de apoyo, no se cuenta) | `extras/uptime-kuma` | B |

## Puertos del FileServer en `files01` (jails de FreeBSD)

Cada jail tiene su propia IP en `lan-paas`, así que los puertos son los estándar ([`freebsd/README.md`](../freebsd/README.md)).

| Jail | IP | Puertos | Servicio |
|---|---|---|---|
| `ftp` | 10.10.10.51 | 21, 30000–30009 (pasivo) | pure-ftpd 1.0.54 |
| `smb` | 10.10.10.52 | 445 | Samba 4.23 (SMB 3.1.1 mínimo) |
| `nfs` | 10.10.10.53 | 2049 (y 111 rpcbind, mountd) | nfsd NFSv4 (jail VNET con la NIC `em2`) |

## Secretos

- Valores reales: **solo** en el gestor de contraseñas compartido y en archivos ignorados por Git (`.env`, `terraform.tfvars`, `01-secret.yaml`).
- En el repo solo existen los `*.example`, con valores `cambiar`.
- El `.env` de `docker/` se crea con `cp .env.example .env`.

## Snapshots de VirtualBox

`base` (plantilla) → `fase0-ok` → `fase1-ok` → … → `pre-defensa`. Se toma uno **siempre antes** de un cambio riesgoso en algo que ya funciona.

**Sin actualizaciones automáticas.** `scripts/vm/ajustes-demo.sh` agrega 1 GB de swap y apaga `unattended-upgrades`, los timers `apt-daily*` y el aviso de actualizaciones al iniciar sesión. El 2026-11-27 un upgrade automático, MySQL y ese aviso dejaron sin memoria a `db01` (1 GB): el kernel mató MySQL 10 veces y la VM dejó de responder. Se corre **en cada VM existente y en la plantilla**:
- los clones enlazados no heredan cambios hechos en la plantilla después de clonarlos;
- las VMs nuevas (por ejemplo, el cliente de `wan-dhcp`) salen de la plantilla.

**DNS fijo en el NAT de VirtualBox.** `scripts/vm/dns-nat.sh` hace que cada VM use siempre `10.0.2.3` como DNS en vez del que le pasa el DHCP del NAT. Ese DHCP entrega los servidores DNS que tenía el Mac **al arrancar la VM**. El 2026-11-30, `docker01` había arrancado en la red del TEC (172.20.10.x), el Mac pasó a otra red y la VM dejó de resolver nombres externos (`apt` y `docker pull` fallaban) aunque tenía Internet. `10.0.2.3` es el reenviador DNS del NAT: pregunta al DNS que tenga el Mac en ese momento, así que las VMs siguen funcionando cuando el Mac cambia de red (casa, hotspot, el router de la defensa) sin reiniciarlas. VirtualBox 7.2 ya no tiene `--natdnsproxy`, por eso el ajuste va dentro de la VM. `configurar-vm.sh` lo aplica a los clones nuevos. Ya está aplicado en las cuatro VMs (2026-11-30); **restaurar un snapshot anterior lo deshace**, así que después de restaurar uno se vuelve a correr:

```bash
# Desde la raíz del repo en el Mac: copia el script (un snapshot viejo puede no tenerlo) y lo corre
for h in 10 20 30 40; do
  scp -q scripts/vm/dns-nat.sh zekken@10.10.10.$h:/tmp/ && ssh -t zekken@10.10.10.$h 'sudo bash /tmp/dns-nat.sh'
done
```

**Rutina antes de cada snapshot de fase** (con la VM ya funcionando):

```bash
sudo apt update && sudo apt full-upgrade -y     # a mano: es el único momento en que se actualiza
[ -f /var/run/reboot-required ] && sudo reboot   # si hubo kernel nuevo, reiniciar y volver a probar
# ... prueba de demo de la fase (README de la carpeta) ...
sudo poweroff                                    # snapshot con la VM apagada: MySQL queda consistente
```

```bash
VBoxManage snapshot <vm> take faseN-ok --description "qué funciona en este punto"
```

**Congelamiento:** la última actualización se hace 2–3 días antes de la defensa. Después se prueba todo y se toma `pre-defensa`, y no se actualiza más. Si algo se rompe el día de la defensa, se vuelve a `pre-defensa` y no se depura en vivo.

**Plantilla:** `base` no se borra mientras existan clones enlazados que dependen de él. Después de correr `ajustes-demo.sh` en la plantilla se toma `base-ajustes`, y los clones nuevos salen de ahí (`SNAPSHOT=base-ajustes bash scripts/vm/clonar-vms.sh`).

## Git

Ver [`CONTRIBUTING.md`](../CONTRIBUTING.md): ramas `feat/<fase>-<tema>`, Conventional Commits con alcance y PR revisado por el otro estudiante.
