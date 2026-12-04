# División del trabajo

## Criterio

La división se hace por **peso en la rúbrica** y no por número de tareas, y busca que cada estudiante tenga piezas que se apoyan entre sí:

- **A** se queda con la cadena **AWS → VPN → acceso público**, y con los servicios Docker que dependen del DNS (BIND9, Email con su registro MX, LDAP y la lista cifrada Schleuder).
- **B** se queda con la cadena **WordPress → CA → Kubernetes** (el mismo CMS en dos plataformas), con los servicios de archivos (OwnCloud y el FileServer: FTP, SMB y NFS) y con el DHCP.

El alcance de los servicios y los extras sigue las respuestas del profesor ([ADR-0003](decisiones/0003-alcance-servicios-respuestas-profesor.md)): se montan **ocho servicios del enunciado**: seis en Docker Compose, el FileServer (FTP, SMB y NFS) en **FreeBSD con jails** (`files01`, consultas C1 y C2) y el Active Directory fuera de Docker ([ADR-0004](decisiones/0004-active-directory-ec2-sincronizacion.md)). Así el rubro de 30 % y los extras no dependen de cómo cuente el profesor.

| Rubro | Peso | Estudiante A | Estudiante B |
|---|---:|---:|---:|
| 6 servicios con Docker Compose | 30 % | 15 % (DNS, LDAP, Email) | 15 % (OwnCloud; FileServer con FTP, SMB y NFS en FreeBSD) |
| DB + WebServer + CMS sin contenedores | 20 % | — | 20 % |
| VPN con IaC (Terraform + Ansible) | 20 % | 20 % | — |
| CMS con Kubernetes | 10 % | — | 10 % |
| Acceso público al CMS con dominio | 10 % | 10 % | — |
| Documentación | 10 % | 5 % (§2, §3, diagrama) | 5 % (§5, §6, PDF) |
| **Total** | **100 %** | **50 %** | **50 %** |
| Extra (máx. 2 servicios, del enunciado) | +10 % | +5 % (Schleuder) | +5 % (DHCP) |

Las secciones §1 (Introducción), §7 (Lecciones aprendidas) y §8 (Bibliografía) se escriben **entre los dos**. En §4 (Instalación) cada quien documenta sus servicios.

## Backlog por estudiante (horas estimadas)

### Estudiante A — ~49 h

| Fase | Tarea | h | Depende de |
|---|---|---:|---|
| F0 | Kick-off (juntos) | 1 | — |
| F0 | Herramientas, AWS (IAM, perfil, presupuesto), llave SSH, prueba de Terraform | 2 | — |
| F0 | Dominio, preguntas al profesor, issues | 1 | — |
| F2 | Terraform: SG, key pair, EC2, EIP, `local_file` para el inventario | 4 | F0 |
| F2 | Ansible, rol `openvpn`: PKI, `server.conf` TCP/TAP, `ip_forward`, NAT, CCD | 5 | Terraform |
| F2 | Clientes `.ovpn`: laptop, teléfono (TUN si aplica) y `web01` (entregar a B) | 2 | Rol openvpn |
| F2 | Documentación §4 de la VPN | 1 | — |
| F3 | `01-dns-bind9`: zonas directa e inversa de `paas.internal` | 2 | F0 |
| F3 | `02-ldap`: OpenLDAP + phpLDAPadmin, estructura y usuarios | 2,5 | F0 |
| F3 | `03-email`: docker-mailserver + Roundcube, cuentas y prueba interna | 3,5 | DNS (MX) |
| F3 | Spike de Windows Server: sin ISO ARM64 → AD en EC2 (ADR-0004) | 1 | F2 |
| F3 | AD en EC2 (`terraform/ad.tf`): arranque en 4 etapas (dc01, bosque `ad.paas.internal`, OUs y usuarios, AD CS para LDAPS) | 3 | F2 |
| F3 | Sincronizador AD → OpenLDAP (Python, LDAPS verificado, altas/cambios/bajas) y cliente VPN `docker01` | 2,5 | AD + `02-ldap` |
| F3 | Prueba conjunta en `docker01` con el AD real (juntos) | 0,5 | AD + `docker01` de B |
| F5 | BIND autoritativo de `examenpaas.tech` en la EC2 (rol de Ansible, SG 53/udp+tcp) y delegación en name.com: **cambiar los NS temprano** | 2,5 | F2 |
| F5 | Registro A público, rol `nginx_proxy`, certbot y prueba de extremo a extremo | 5 | F2 + web01 de B |
| F6 | Extra: `08-schleuder`, lista cifrada sobre el Email (llaves GPG de los miembros, prueba de reenvío re-cifrado) | 4 | Email |
| F7 | §2 Ambiente, §3 Diseño, diagrama de red, comentarios en el código propio | 4 | — |
| F7 | Ensayos de defensa (juntos) | 3 | todo |

### Estudiante B — ~43 h

| Fase | Tarea | h | Depende de |
|---|---|---:|---|
| F0 | Kick-off (juntos) | 1 | — |
| F0 | Repositorio, herramientas | 1 | — |
| F0 | Red host-only, plantilla, 4 clones configurados | 2 | — |
| F1 | `db01`: MySQL con `bind-address`; bases `wordpress` (usuario limitado a `web01`) y `wordpress_k8s` (limitado a `k8s01`) | 2 | F0 |
| F1 | CA con OpenSSL: raíz, CSR con SAN, firma, importar en navegador | 3 | F0 |
| F1 | `web01`: Apache + PHP + WordPress, vhosts `:80` y `:443` | 4 | db01, CA |
| F1 | Verificación y documentación §4 (nativo + CA) | 1 | — |
| F2 | Instalar el cliente VPN en `web01` con el `.ovpn` de A | 0,5 | F2 de A |
| F3 | `04-owncloud`: OwnCloud + MariaDB + Redis | 3 | F0 |
| F3 | FTP y SMB en Docker con montajes `rclone mount` y `cifs` desde `web01`. Desde ADR-0003 §6 son **respaldo** (`docker/90-respaldo-ftp`, `docker/90-respaldo-smb`) y quedan apagados | 2 | F0 |
| F3 | Spike de `files01`: FreeBSD 15.1 arm64 en VirtualBox sobre Apple Silicon, instalación y red `lan-paas` | 1,5 | F0 |
| F3 | FileServer en jails de `files01`: `ftp` (pure-ftpd), `smb` (Samba) y `nfs` (NFSv4 en jail VNET con `allow.nfsd`) | 3 | `files01` |
| F3 | Montajes de los tres protocolos desde `web01` (`rclone mount`, `cifs`, `nfs`) y nombres DNS de las jails | 1 | jails, DNS de A |
| F4 | k3s y manifests (Namespace, Secret, Service + Endpoints hacia `db01`, WP Deployment, Ingress) | 3,5 | F1 (`db01`) |
| F4 | Demo de escalado y autorrecuperación, documentación §4 | 2 | — |
| F6 | Extra: `07-dhcp`, DHCPD en la red interna `wan-dhcp` (3.ª NIC de `docker01`) y VM cliente | 2,5 | F3 |
| F7 | §5 Actividades (`make horas`), §6 Autoevaluación y commits, PDF con pandoc | 4 | — |
| F7 | Red de la defensa: router DD-WRT ([`red-defensa.md`](demo/red-defensa.md)) y prueba con el teléfono (con A) | 1,5 | F2 de A |
| F7 | Guion actualizado a las seis VMs, `chequeo-previo.sh` y snapshots `pre-defensa` | 1,5 | todo |
| F7 | Ensayos de defensa (juntos) | 3 | todo |

> Las horas son estimaciones de planificación. En la bitácora solo se anota lo que **realmente** se trabajó. El profesor compara las horas con el producto.

## Puntos de integración (contratos entre A y B)

| Qué | De → A | Cuándo | Detalle |
|---|---|---|---|
| `web01.ovpn` con IP fija 10.8.0.20 | A → B | Fin de F2 | B lo instala en `web01` con `pull-filter ignore redirect-gateway` |
| WordPress que acepte `cms.examenpaas.tech` | B → A | Antes de F5 | `WP_HOME` dinámico (ver `nativo/README.md`) |
| Nombres DNS de la LAN | B → A | F3 | `www`, `cms-k8s`, `cloud`, `files01`, `ftp`, `smb` y `nfs` ya están en la zona (los tres últimos apuntan a las jails de `files01`); avisar si hay nuevos |
| Certificado de la CA para el Email | B → A | F3 (**necesario**: Dovecot exige TLS) | `ca.sh csr mail` + `ca.sh firmar mail` con `ca/mail.cnf`, y `docker/03-email/preparar-tls.sh` antes de `desplegar.sh` |
| NS de `examenpaas.tech` delegados a la EC2 | A → B | F5 | B ya no edita registros en name.com: `cms` vive en la zona de BIND de la EC2 |
| Puertos en `docker01` | A ↔ B | F3 | Tabla en `convenciones.md`; nadie publica un puerto que no esté ahí |
| IPs y dominios | A ↔ B | Siempre | `convenciones.md` es la fuente única |

## Protocolo de transferencia de conocimiento

La defensa exige que **ambos expliquen cualquier parte**. Por eso, en cada fase:

1. **Todo cambio llega por PR** y lo revisa el otro estudiante. El revisor debe entender el cambio, no solo aprobarlo.
2. **Al cerrar cada fase hay una sesión de 30 min**: quien la hizo la explica y el otro **la reproduce siguiendo solo el README** de la carpeta. Si no puede, el README está incompleto y se corrige.
3. Las preguntas que surjan se agregan a la sección *Preguntas probables en la defensa* del README correspondiente.
4. En los ensayos de la F7 **cada uno presenta las partes del otro**.
