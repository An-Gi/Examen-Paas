---
title: "Examen en casa — PaaS"
subtitle: "Redes - IC-7602"
author:
  - "Angie Esquivel López - 2023088908"
  - "Alejandro Quesada Calderón - 2019150208"
date: "II-2026"
lang: es
toc: true
numbersections: true
geometry: margin=2.5cm
---


# Introducción


Las organizaciones rara vez dependen de un solo servicio: necesitan resolver nombres, guardar datos, publicar un sitio web, compartir archivos, comunicarse por correo y dar acceso remoto seguro a sus usuarios. Cada uno de esos servicios habla un protocolo distinto de la capa de aplicación (DNS, HTTP/HTTPS, SMTP/IMAP, FTP, SMB, LDAP, MySQL, OpenVPN), y el trabajo de un administrador de redes consiste tanto en ponerlos a funcionar como en lograr que convivan en una misma red sin estorbarse y sin exponer más de lo necesario.

Este examen plantea montar esa infraestructura completa, una pequeña *plataforma como servicio* (PaaS), sobre **una sola máquina física**. Para lograrlo, la virtualización es la pieza central: una LAN virtual privada (`10.10.10.0/24`, dominio interno `paas.internal`) agrupa varias máquinas virtuales, y cada una cumple un papel concreto. La seguridad es un requisito explícito, no un agregado: el sitio web debe servirse también por HTTPS con un certificado emitido por **nuestra propia entidad certificadora** (creada con OpenSSL), el acceso remoto pasa por una VPN y los secretos nunca se guardan en el repositorio.

El enunciado lista muchos servicios posibles, pero la evaluación premia seis resultados concretos. Por eso decidimos implementar exactamente lo que se califica y hacerlo de forma demostrable:

- **WordPress sin contenedores**, con la base de datos MySQL en un servidor distinto del servidor web, servido por HTTP y por HTTPS.
- **Seis servicios con Docker Compose**: DNS (BIND9), directorio LDAP sincronizado con Active Directory, correo electrónico, OwnCloud, DHCP y una lista de correo cifrada (Schleuder).
- **Un FileServer en FreeBSD con jails** (FTP, SMB y NFS) y un **Windows Domain Controller** (Active Directory en AWS), como pidió el profesor en las consultas.
- **El mismo CMS desplegado en Kubernetes** (k3s), para comparar ambos modelos de publicación.
- **Una VPN OpenVPN (TCP, interfaz TAP) en Amazon Web Services**, creada y configurada como infraestructura como código con Terraform y Ansible.
- **Acceso público al CMS** con el dominio **`examenpaas.tech`**: el tráfico llega a la instancia en AWS y viaja por el túnel VPN hasta el servidor web de la LAN.

Más allá de la nota, el objetivo es entender cada protocolo lo suficiente para explicar qué ocurre en la red cuando algo funciona y, sobre todo, cuando falla. Como la calificación depende de una defensa en la que ambos integrantes deben poder responder sobre cualquier parte, repartimos el trabajo por peso en la rúbrica (Angie Esquivel: la cadena AWS → VPN → dominio público y los servicios ligados al DNS; Alejandro Quesada: la cadena WordPress → CA → Kubernetes y los servicios de archivos), pero cada cambio pasa por la revisión del otro. Este documento recoge el diseño, la instalación de cada servicio, las decisiones tomadas y lo aprendido en el proceso.

# Ambiente de desarrollo


| Herramienta | Versión | Uso |
|---|---|---|
| VirtualBox | 7.2 | Hipervisor de la LAN virtual (red host-only `lan-paas`) |
| Ubuntu Server | 26.04 LTS (ARM64) | SO de las VMs de la LAN |
| Ubuntu Server | 24.04 LTS (amd64) | SO de la EC2 (AMI de Canonical) |
| Terraform | 1.17.2 (proveedores `hashicorp/aws` 6.74.0 y `hashicorp/local` 2.9.1) | Aprovisionamiento en AWS |
| Ansible | core 2.22.0 | Configuración de OpenVPN, BIND público y Nginx |
| AWS CLI | 2.42.4 | Perfil `examen-paas` y verificación de que no queden recursos |
| OpenVPN | 2.6.19 en la EC2 · 2.7.2 en el Mac (cliente) | VPN TCP/TAP y TCP/TUN |
| BIND (EC2) | 9.18.39 (Ubuntu 24.04) | DNS autoritativo de `examenpaas.tech` |
| Nginx / certbot | 1.24.0 / 2.9.0 (Ubuntu 24.04) | Reverse proxy y certificado de Let's Encrypt |
| Windows Server | 2025 Full Base, inglés (AMI oficial de Amazon) | Active Directory (AD DS + AD CS) en EC2 |
| Docker / Compose | 29.10 / plugin 5.8 (repositorio oficial de Docker) | 6 servicios en contenedores |
| k3s | v1.37.2+k3s1 | Kubernetes de un nodo |
| OpenSSL | 4.0.3 (Homebrew, en el Mac de Alejandro) | Entidad certificadora |
| MySQL Server | 8.4.13 (paquete de Ubuntu) | Base de datos en `db01` |
| Apache / PHP | 2.4.66 / 8.5.4 | Servidor web en `web01` |
| WordPress | 7.1.5 | CMS |
| Imágenes de los servicios de Angie | `ubuntu/bind9:9.20-26.04`, `osixia/openldap:1.5.0`, `mailserver/docker-mailserver:16.0.1`, `roundcube/roundcubemail:1.6.22-apache`, Schleuder 5.0.1 (Debian trixie) | Servicios en Docker |
| Git / GitHub | 2.54.0 | Control de versiones (PR con revisión cruzada) |
| pandoc | 3.11 (con XeLaTeX) | Generación de este PDF |

Máquina anfitriona: MacBook Pro con Apple M2 Pro (arm64), 16 GB de RAM y macOS 26 ([ADR-0002](decisiones/0002-anfitriona-mac-arm64.md)). Las seis VMs suman ~10 GB; en la defensa, Docker Desktop queda cerrado.

# Diseño

<!-- Angie · Decisiones (resumen de docs/decisiones/), diagrama y justificación. -->

## Diagrama de red

![Diagrama de red](img/red.png){height=20cm}

## Decisiones principales

<!-- Una subsección por decisión: contexto → decisión → alternativas descartadas. -->

### Alcance según la rúbrica

**Contexto.** El enunciado lista más servicios de los que la rúbrica califica, y el tiempo era de una semana con dos personas. **Decisión** (ADR-0001 y ADR-0003): implementar lo que puntúa y hacerlo demostrable, y montar **ocho servicios del enunciado**: seis en Docker Compose (DNS, LDAP, Email, OwnCloud, DHCP y Schleuder), el FileServer en FreeBSD con jails y el Active Directory. Así, cuente como cuente el profesor el FileServer y el AD, el rubro de 30 % y los dos extras quedan cubiertos. **Descartados:** servicios fuera del enunciado como extras (Prometheus, Grafana, Uptime Kuma: el profesor indicó que un extra debe ser un servicio del enunciado) y servicios poco fiables en la demo (Thin Client con PXE sobre VMs ARM).

### Plataforma de virtualización y direccionamiento

**Contexto.** La única máquina con RAM suficiente es un Mac con Apple Silicon (ARM64). **Decisión** (ADR-0002): VirtualBox 7.2 con VMs Ubuntu 26.04 ARM64. Cada VM tiene dos NIC: **NAT** (salida a Internet, DNS en el reenviador `10.0.2.3`) y una red **host-only** `10.10.10.0/24` con IPs fijas, donde el Mac es `10.10.10.1`. Todas las redes son privadas (RFC 1918) y **no se solapan**, porque se enrutan entre sí: LAN `10.10.10.0/24`, VPN `10.8.0.0/24` (TAP) y `10.9.0.0/24` (TUN), VPC de AWS `172.31.0.0/16`, redes de Docker `10.210.0.0/16` (se movieron desde `172.17–172.31` para no chocar con la ruta hacia el AD) y `wan-dhcp` `10.10.20.0/24`. Dominio interno `paas.internal`: `.internal` está reservado por ICANN para uso privado y `.local` chocaría con mDNS. **Descartados:** UTM/QEMU con x86 emulado (5–10 veces más lento) y la PC de Alejandro (no va a la defensa).

### VPN TCP/TAP en AWS y su uso como camino del acceso público

**Contexto.** El enunciado pide una VPN **TCP** y **TAP** en la nube, creada con IaC, y acceso público al CMS con un dominio, pero el CMS vive en una LAN sin IP pública. **Decisión:** una sola EC2 en AWS cumple tres roles: servidor OpenVPN, DNS autoritativo de `examenpaas.tech` y reverse proxy. `web01` se conecta como **cliente** VPN con IP fija (`10.8.0.20`); Nginx en la EC2 termina TLS y reenvía por el túnel. Así la VPN y el acceso público se demuestran juntos. El dominio se delega a nuestro BIND (registros *glue* `ns1`/`ns2`) para cumplir "DNS con BIND para el dominio seleccionado"; la IP elástica vive en un estado de Terraform aparte para que la delegación no cambie entre pruebas. El Active Directory va en una segunda EC2 sin IP pública, porque no existe Windows Server para ARM64 (ADR-0004). **Descartados:** UDP (más eficiente, pero el enunciado pide TCP), TUN para todos (el enunciado pide TAP; solo el teléfono usa TUN, aceptado por el profesor), Cloudflare Tunnel (no demuestra la VPN) y un registro A en el DNS de name.com (no sería BIND).

### Servicios elegidos para Docker Compose

**Contexto.** Seis servicios en Docker Compose en una VM de 3,5 GB, con imágenes que tengan variante arm64. **Decisión:** un servicio por carpeta (`docker/NN-nombre`), con versiones fijas, datos en volúmenes con nombre y puertos publicados solo en `10.10.10.30`. Los contenedores auxiliares (Roundcube, phpLDAPadmin, MariaDB, Redis, el sincronizador) no cuentan como servicio aparte. Los servicios de Angie dependen entre sí: BIND publica el MX del correo, Schleuder se apoya en el correo y el LDAP se sincroniza con el AD por la VPN. La seguridad se diseñó en cada uno: correo sin relay abierto ni salida a Internet, LDAP sin lectura anónima y sincronización por LDAPS verificado, DNS sin transferencias de zona. **Descartados:** filtros antispam y antivirus del correo (ClamAV solo usa ~1 GB y el correo no sale de la LAN), LSC para la sincronización (Java y configuración extensa: un script de ~150 líneas se defiende línea por línea) y FTP/SMB en Docker como servicio principal (quedan de respaldo: el profesor pidió FreeBSD).

### Kubernetes con k3s

**Contexto.** El mismo CMS debe publicarse también en Kubernetes, en una VM con 3 GB. **Decisión:** k3s de un nodo en `k8s01` (Traefik como Ingress incluido) con WordPress en un Deployment escalable y la base de datos en `db01` a través de un Service sin selector con su EndpointSlice, para no duplicar MySQL dentro del clúster. Detalle en *CMS en Kubernetes* (§4, Alejandro Quesada). **Descartados:** Kubernetes completo con kubeadm (más memoria y pasos) y MySQL dentro del clúster (sería otra base distinta de la del rubro nativo).

# Instalación de servicios

<!-- Cada quien documenta lo suyo: comandos reales, archivos de configuración relevantes y la prueba que demuestra que funciona. -->

## Entidad certificadora (OpenSSL) — Alejandro Quesada

La CA vive solo en el Mac de Alejandro, en `ca/`. Todo el procedimiento está en `ca/scripts/ca.sh`, y la configuración en `ca/openssl-ca.cnf` (CA) y `ca/web01.cnf` (petición de `web01`).

**Herramienta.** Se usa OpenSSL 4 de Homebrew. El `/usr/bin/openssl` de macOS es **LibreSSL 3.3.6**: no reconoce `x509 -ext` y cifra las llaves con PBKDF2 sobre SHA-1 y 2048 iteraciones. La primera CA se creó con él por accidente, se descartó y se regeneró. Desde entonces `ca.sh` rechaza LibreSSL y busca un OpenSSL real.

**1. Estructura** (`ca.sh init`). Crea `private/` con permisos `700`, la base de datos `index.txt` (un renglón por certificado emitido) y `serial`, que empieza en `1000`.

**2. Raíz** (`ca.sh ca`):

```bash
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:4096 -aes-256-cbc -out private/ca.key
openssl req -config openssl-ca.cnf -new -x509 -key private/ca.key -days 3650 -sha256 \
  -extensions ext_ca -out certs/ca.crt
```

- La llave es RSA de 4096 bits, cifrada con AES-256 y una *passphrase* guardada en el gestor de contraseñas. Se generó con `umask 077`.
- El certificado es autofirmado (emisor = sujeto = `CN=Examen PaaS Root CA`) y dura 10 años.
- `ext_ca` le pone `basicConstraints = critical, CA:TRUE` y `keyUsage = keyCertSign, cRLSign`: solo sirve para firmar otros certificados.

**3. Petición de `web01`** (`ca.sh csr web01`). La llave es RSA de 2048 bits **sin** passphrase: Apache tiene que poder leerla al arrancar sin que nadie la escriba. El CSR lleva el **SAN** `DNS:web01.paas.internal, DNS:www.paas.internal, IP:10.10.10.20`. Los navegadores ignoran el CN y validan solo contra el SAN (RFC 2818 y requisitos del CA/B Forum).

**4. Firma** (`ca.sh firmar web01`):

```bash
openssl ca -config openssl-ca.cnf -batch -extensions ext_servidor -in csr/web01.csr -out certs/web01.crt
openssl verify -CAfile certs/ca.crt certs/web01.crt        # certs/web01.crt: OK
```

- `ext_servidor` fija `CA:FALSE` y `extendedKeyUsage = serverAuth`: el certificado no puede firmar otros, aunque el CSR lo pidiera.
- `copy_extensions = copy` trae el SAN del CSR. Una extensión del CSR solo se copia si `ext_servidor` no la define, así que un CSR que pidiera `CA:TRUE` no lo conseguiría. El riesgo que queda es que acepte nombres arbitrarios en el SAN; por eso la CA solo firma CSRs que generamos nosotros.
- La vigencia es de 397 días, el máximo que aceptan los navegadores para un certificado de servidor.
- `default_md = sha256`: la firma usa SHA-256 (SHA-1 ya no lo acepta ningún navegador).
- `policy = politica_flexible`: del sujeto solo se exige el `CN`. País y organización son opcionales porque los navegadores validan contra el SAN.
- `unique_subject = no`: permite volver a firmar un certificado con el mismo `CN` (por ejemplo, al renovar `web01` o al agregarle un nombre al SAN) sin revocar el anterior.
- `subjectKeyIdentifier` y `authorityKeyIdentifier`: cada certificado lleva la huella de su propia llave y de la llave de la CA que lo firmó. Así el cliente encuentra el emisor correcto aunque haya más de una CA con el mismo nombre.

**5. Distribución.**
- `nativo/desplegar.sh web01` copia a la VM `ca.crt`, `web01.crt` y `web01.key`. La llave de la CA nunca sale del Mac. El instalador deja el certificado en `/etc/ssl/paas/web01.crt` (644) y la llave en `/etc/ssl/private/web01.key` (640, `root:ssl-cert`).
- La raíz se agrega al almacén del sistema de `web01` (`update-ca-certificates`), al llavero del Mac (`security add-trusted-cert`) y a Firefox, que usa su propio almacén.
- En Git solo están `certs/*.crt`. `.gitignore` y el hook `detect-private-key` impiden subir llaves.

## Servidor de base de datos (MySQL en db01) — Alejandro Quesada

`nativo/db01/instalar.sh` instala MySQL 8.4 desde los paquetes de Ubuntu y lo configura con `nativo/db01/mysqld.cnf`, que se instala como `/etc/mysql/mysql.conf.d/zz-paas.cnf`:

- `bind-address = 10.10.10.10`: escucha solo en la LAN, no en la NIC NAT ni en `0.0.0.0`.
  - **Problema encontrado:** el archivo se llamaba `99-paas.cnf` y MySQL seguía en `127.0.0.1`.
  - **Causa:** MySQL lee la carpeta en orden alfabético y el último valor gana. Los dígitos van antes que las letras, así que el `mysqld.cnf` de Ubuntu (`bind-address = 127.0.0.1`) se leía después.
  - **Arreglo:** el archivo pasó a `zz-paas.cnf`, y el instalador ahora comprueba el valor efectivo con `my_print_defaults mysqld`.
- `mysqlx = OFF`: el X Protocol (puerto 33060) no lo usa WordPress.
- **Memoria.** Con los valores por defecto MySQL ocupaba ~480 MB de los ~940 MB de la VM. Junto con un *upgrade* automático, el kernel lo mató 10 veces seguidas por falta de memoria (`Out of memory: Killed process … (mysqld)` en `journalctl -k`) y la VM dejó de responder. Se apagó `performance_schema` y se acotaron los buffers (`innodb_buffer_pool_size = 128M`, `max_connections = 40`): ahora ocupa ~225 MB. También se agregó swap (ver `scripts/vm/ajustes-demo.sh`).

Después el instalador:
- **Endurece** la instalación: borra usuarios anónimos, `root` remoto y la base `test`. `root` entra por `auth_socket`, o sea, solo el root del sistema y sin contraseña de red.
- **Crea** las bases y los usuarios:

| Base | Usuario | Puede conectarse desde | Privilegios |
|---|---|---|---|
| `wordpress` | `wp` | `10.10.10.20` (`web01`) | `SELECT, INSERT, UPDATE, DELETE, CREATE, ALTER, INDEX, DROP, CREATE TEMPORARY TABLES, LOCK TABLES` sobre su base |
| `wordpress_k8s` | `wp_k8s` | `10.10.10.40` (`k8s01`, F4) | Los mismos, sobre su base |

Es privilegio mínimo: lo que WordPress necesita para su contenido y para crear o actualizar sus tablas. No incluye `GRANT OPTION`, `FILE`, `PROCESS` ni `SUPER`. Las contraseñas se piden por teclado y se insertan con `envsubst`, así que no quedan en el repositorio ni en el historial del shell.

- **Firewall.** Además de `bind-address`, `ufw` deja pasar SSH y el 3306 **solo** desde `10.10.10.20` y `10.10.10.40`. `bind-address` decide en qué interfaz escucha MySQL; `ufw` decide quién llega. Si una de las dos medidas falla, la otra sigue protegiendo la base.

**Pruebas (2026-11-27):**

```text
db01$ ss -tln | grep 3306
LISTEN 0  40  10.10.10.10:3306  0.0.0.0:*        # ni 127.0.0.1 ni 33060
web01$ mysql -h 10.10.10.10 -u wp -p wordpress -e 'SELECT CURRENT_USER();'
wp@10.10.10.20
mac$ nc -z -G 3 10.10.10.10 3306                 # anfitrión, no autorizado
(sin respuesta: lo descarta ufw)
```

## Servidor web y CMS (Apache + WordPress en web01) — Alejandro Quesada

`nativo/web01/instalar.sh` instala Apache 2.4, PHP 8.5 con sus extensiones y el **cliente** de MySQL (no el servidor: la base de datos vive en `db01`, como exige el enunciado). Luego:

1. **Descarga WordPress** de `wordpress.org`, verifica su SHA-1 publicado y lo deja en `/var/www/wordpress` con dueño `www-data`.
2. **Genera `wp-config.php`:**
   - con `DB_HOST = 10.10.10.10`;
   - con *salts* de `openssl rand`;
   - dueño `root:www-data` y permisos `640`: el proceso web lo lee, pero no puede reescribirlo;
   - con `DISALLOW_FILE_EDIT`, para que no haya editor de PHP en el panel.
3. **Calcula la URL del sitio en cada petición.** El mismo WordPress se abre como `http://web01…`, `https://web01…` y, en la F5, como `https://cms.examenpaas.tech` a través de Nginx en la EC2. Dos protecciones:
   - solo se aceptan los `Host` conocidos, y cualquier otro se reemplaza por `web01.paas.internal`;
   - `X-Forwarded-Proto: https` solo se cree si la petición viene del proxy por el túnel (`10.8.0.1`).
4. **Instala el certificado** de la CA propia y habilita dos *virtual hosts* (`nativo/web01/apache/`):
   - `:80`, **sin redirección** a HTTPS, porque la rúbrica pide el servidor sin cifrado;
   - `:443`, con `SSLProtocol -all +TLSv1.2 +TLSv1.3` y sin HSTS, porque HSTS obligaría al navegador a usar HTTPS también en el `:80`.
   - Los dos niegan servir `wp-config.php`. Apache elige el vhost por el encabezado `Host` (en `:443`, por el SNI del saludo TLS) comparándolo con `ServerName` y `ServerAlias`.

La instalación de WordPress (título del sitio y administrador) se terminó en el navegador. La contraseña del administrador está en el gestor de contraseñas.

**Pruebas (2026-11-27):**

| Prueba | Resultado |
|---|---|
| `curl http://web01.paas.internal/` | `200`, sin redirección a HTTPS |
| `curl https://web01.paas.internal/` (Mac con la raíz en el llavero) | `200`, certificado válido (`ssl_verify_result = 0`) |
| Firefox en `https://web01.paas.internal` | Candado sin advertencias (raíz importada en Firefox) |
| `curl -H 'Host: evil.example' http://10.10.10.20/` | Enlaces siguen apuntando a `web01.paas.internal` |
| `curl -H 'X-Forwarded-Proto: https' http://web01…/` | Enlaces siguen en `http://`: el encabezado se ignora fuera del proxy |
| `curl http://web01.paas.internal/wp-config.php` | `403` |
| `openssl s_client -tls1_1` / `-tls1_2` / `-tls1_3` | Rechaza / acepta / acepta |
| `systemctl is-active mysql` en `web01` | `inactive`, el paquete no está instalado |

## VPN con IaC (Terraform + Ansible + OpenVPN) — Angie Esquivel

La VPN se crea con **infraestructura como código** en dos capas: **Terraform** crea los recursos de AWS de forma declarativa (estado deseado → `plan` → `apply`, y `destroy` sin olvidar nada) y **Ansible** configura el software dentro de la EC2 de forma idempotente. Terraform genera el inventario de Ansible, así que nada se edita a mano. Todo se maneja desde el `Makefile`: `make tf-apply`, `make vpn`, `make dns-publico`, `make proxy` y `make tf-destroy`.

### Terraform

`terraform/` (estado local, porque un solo operador lo aplica). Región **us-east-2**: la cuenta es un proyecto de "Sign up for AWS" dentro de una organización con una SCP que solo permite EC2 en esa región; las demás dan *explicit deny* aunque el usuario IAM tenga permisos.

| Recurso | Qué hace y por qué |
|---|---|
| `data.aws_ami.ubuntu` | Ubuntu 24.04 amd64 del dueño oficial de Canonical (`099720109477`), no una imagen de terceros |
| `aws_key_pair.admin` | Sube solo la llave **pública** SSH; la privada no sale del Mac de Angie |
| `data.aws_vpc` / `data.aws_subnet.vpn` | VPC por defecto y su subred de `us-east-2a`. Fijar la zona mantiene la IP privada del AD en `172.31.0.50` |
| `aws_security_group.vpn` + reglas | Firewall *stateful*: SSH solo desde la IP de administración (`/32`); OpenVPN TCP 1194 y 1195, HTTP/HTTPS y DNS 53 (UDP/TCP) abiertos; salida libre (la EC2 es la puerta de enlace de los clientes VPN) |
| `aws_instance.vpn` | t3.micro, disco gp3 de 8 GB **cifrado**, **IMDSv2 obligatorio** (protege los metadatos contra SSRF), `ignore_changes = [ami]` para no recrearla cuando sale una AMI nueva |
| `data.aws_eip.publica` + `aws_eip_association.vpn` | Asocia la IP fija `13.58.25.199`, que vive en `terraform/ip-publica/` con su propio estado y sobrevive a los `destroy` |
| `local_file.inventario_ansible` | Escribe `ansible/inventories/aws.ini` con la IP actual |
| `ad.tf` (con `crear_ad = true`) | Windows Server 2025 t3.medium sin IP pública; su SG solo acepta tráfico del SG de la VPN (ver *LDAP sincronizado con Active Directory*) |

Las contraseñas del AD son variables `sensitive` en `terraform.tfvars` (ignorado por Git). Usuario IAM con solo `AmazonEC2FullAccess`, MFA en la cuenta raíz y presupuesto con alertas.

### Ansible

Rol `openvpn` (`ansible/roles/openvpn`, `make vpn`):

1. **PKI con easy-rsa:** CA propia de la VPN, certificado del servidor y uno por cliente.
2. **`tls-crypt`:** una llave compartida que cifra y autentica todo el canal de control desde el primer paquete. Sin ella el servidor no responde: se oculta el servicio y se frenan escaneos y ataques de denegación de servicio sobre el saludo TLS. Encima, la autenticación es por certificado (`remote-cert-tls server` en los clientes).
3. **Criptografía:** ECDHE (`dh none`), TLS 1.2 o superior y datos con AES-256-GCM, AES-128-GCM o ChaCha20-Poly1305.
4. **Dos instancias** (`openvpn-server@server` y `@movil`): **TCP/TAP 1194** (`10.8.0.0/24`) para la laptop, `web01` y `docker01`, y **TCP/TUN 1195** (`10.9.0.0/24`) para el teléfono. Dos procesos no pueden escuchar en el mismo puerto TCP.
5. **IPs fijas por cliente** con `client-config-dir`: `web01` → `10.8.0.20` (destino del proxy) y `docker01` → `10.8.0.30`. **Sin `client-to-client`:** los clientes no se ven entre sí.
6. **Enrutamiento:** `push "redirect-gateway def1"` (rutas `0.0.0.0/1` y `128.0.0.0/1` por el túnel, que ganan a la ruta por defecto sin borrarla), `net.ipv4.ip_forward = 1` persistente y **MASQUERADE** de las dos redes VPN hacia la interfaz pública, guardado con `iptables-persistent`. Sin MASQUERADE, Internet respondería a `10.8.0.x`, que no es enrutable.
7. Genera los `.ovpn` con CA, certificado, llave y `tls-crypt` embebidos y los trae a `ansible/clientes-ovpn/` (ignorado por Git: contienen llaves privadas). Al final verifica que cada instancia escuche en su puerto.

Los roles `bind_publico` y `nginx_proxy` (Fase 5) se describen en *Acceso público al CMS con dominio*.

### Clientes (laptop, teléfono, web01, docker01)

| Cliente | Instancia | IP | Rutas | Uso |
|---|---|---|---|---|
| `laptop` | TAP 1194 | dinámica `10.8.0.x` | `redirect-gateway`: todo su tráfico sale por AWS | Demostrar TAP y salida por la nube. macOS no tiene TAP nativo: se usa desde Linux |
| `telefono` | TUN 1195 | dinámica `10.9.0.x` | `redirect-gateway` | Android e iOS no soportan TAP sin root; el profesor aceptó TUN para el teléfono (TAP con root valía +7,5 %, descartado) |
| `web01` | TAP 1194 | fija `10.8.0.20` | `pull-filter ignore "redirect-gateway"`: solo el túnel | Destino del reverse proxy (servicio `openvpn-client@web01`) |
| `docker01` | TAP 1194 | fija `10.8.0.30` | Solo `172.31.0.0/16` por el túnel (*split tunneling*) | Llegar al AD por LDAPS; sus servicios siguen saliendo por la LAN |

**Cada `terraform apply` crea una EC2 y una PKI nuevas:** los `.ovpn` anteriores dejan de servir y hay que reinstalarlos en `web01` y `docker01` (`/etc/openvpn/client/<vm>.conf`). Con un perfil viejo, el servidor registra `tls-crypt unwrap error: packet authentication failed`.

**Pruebas:**

| Fecha | Prueba | Resultado |
|---|---|---|
| 2026-11-26 | `terraform apply` + `make vpn` (dos corridas) | Sin errores; las dos instancias escuchan en 1194 y 1195 |
| 2026-11-26 | Laptop (TAP), `web01` y teléfono (TUN) | Conectan; el teléfono muestra la IP pública de la EC2 como su IP |
| 2026-12-01 | `web01` y `docker01` con IP fija | `10.8.0.20` y `10.8.0.30`; desde la EC2, `ping` a `web01` 3/3 (~92 ms); `docker01` llega a `172.31.0.50` (AD) |
| 2026-12-01 | `.ovpn` de una prueba anterior | Rechazado: `tls-crypt unwrap error`. Con los perfiles del día, conectan |
| 2026-12-06 | Teléfono con `telefono.ovpn` | `VERIFY OK: CN=telefono`, IP `10.9.0.2` en la instancia `movil`, `PUSH_REPLY` con `redirect-gateway def1`; 1170 paquetes (212 KB) por el MASQUERADE de `10.9.0.0/24` |
| Cada sesión | `terraform destroy` | AWS CLI: 0 instancias, discos, snapshots, SG y llaves; solo queda la IP fija |

## Servicios con Docker Compose

### DNS (BIND9) — Angie Esquivel

`docker/01-dns-bind9`: BIND 9.20 (`ubuntu/bind9:9.20-26.04`; la imagen de ISC solo tiene amd64, ADR-0002). Sirve la zona interna `paas.internal` en `10.10.10.30:53` (UDP y TCP).

- **Zonas:**
  - **Directa** `paas.internal` (`db.paas.internal`): nodos, servicios y el `MX 10 mail.paas.internal` que usa el Email.
  - **Inversa** `10.10.10.in-addr.arpa` (`db.10.10.10`): un `PTR` por nodo.
  - Los nombres salen de `docs/convenciones.md`. En cada cambio se sube el serial (`AAAAMMDDNN`).
- **Recursión** solo para la LAN, la VPN y la red interna de Docker (`allow-recursion`). Lo demás se reenvía a `1.1.1.1` y `8.8.8.8`, con validación DNSSEC.
- **Sin transferencias de zona** (`allow-transfer { none; }`). No hay servidor secundario, así que nadie necesita copiar la zona. Si se permitiera, cualquiera en la LAN o la VPN podría listar todos los nombres e IPs de la red con un `AXFR`.
- **Solo en la IP de la LAN.** El puerto 53 se publica en `10.10.10.30`, no en `0.0.0.0`, porque `systemd-resolved` ya usa `127.0.0.53:53` en Ubuntu.
- **Imagen sin shell.** `ubuntu/bind9` es una imagen *chiseled* (Ubuntu Rocks): no trae `sh` ni `dig`, así que el contenedor no tiene healthcheck y la configuración se valida antes de levantarlo:

  ```bash
  docker run --rm -v "$PWD/config:/etc/bind:ro" --entrypoint named-checkconf ubuntu/bind9:9.20-26.04 -z
  ```

**Pruebas (2026-11-28, Docker local en el Mac con `IP_DOCKER01=127.0.0.1`). En `docker01` (2026-11-30) no arrancaba hasta corregir los permisos de `desplegar.sh`; después, `web01.paas.internal` y el `MX` responden igual:**

| Prueba | Resultado |
|---|---|
| `named-checkconf -z` | Las dos zonas cargan con el serial `2026112801` |
| `dig @10.10.10.30 web01.paas.internal +short` | `10.10.10.20` (también por TCP) |
| `dig @10.10.10.30 -x 10.10.10.20 +short` | `web01.paas.internal.` |
| `dig @10.10.10.30 paas.internal MX +short` | `10 mail.paas.internal.` |
| `dig @10.10.10.30 ftp.paas.internal +short` | `docker01.paas.internal.` → `10.10.10.30` (CNAME) |
| `dig @10.10.10.30 example.com +short` | Resuelve por los reenviadores |
| `dig @10.10.10.30 paas.internal AXFR` | `Transfer failed.` |
| Reinicio del contenedor | Sigue respondiendo |

### LDAP (OpenLDAP) sincronizado con Active Directory — Angie Esquivel

`docker/02-ldap` + `terraform/ad.tf` ([ADR-0004](decisiones/0004-active-directory-ec2-sincronizacion.md)). El enunciado pide que el Linux Domain Controller se sincronice con Active Directory, y el profesor lo hizo obligatorio (C3, ADR-0003).

- **Windows Domain Controller en EC2.** No existe Windows Server para ARM64, así que corre en una t3.medium (Windows Server 2025 con escritorio) **sin IP pública**: solo acepta tráfico del servidor VPN. Terraform la crea con `crear_ad = true` (~USD 0,06/h) y un script de cuatro etapas la deja lista sin intervención:
  1. Contraseña de Administrator y nombre `dc01`.
  2. Bosque `ad.paas.internal` (NetBIOS `PAAS`) con DNS integrado.
  3. `OU=Usuarios`, grupo `Estudiantes`, `ana.mora`, `luis.vargas` y la cuenta de solo lectura `svc-sync`.
  4. CA empresarial `PAAS-AD-CA` (AD CS), que le emite al DC su certificado para LDAPS.
- **`docker01` llega al AD por la VPN** (`docker01.ovpn`, IP fija `10.8.0.30`). Ignora el `redirect-gateway` y solo enruta `172.31.0.0/16` por el túnel. El AD tiene siempre la IP `172.31.0.50`, porque la subred está fijada en `us-east-2a`.
- **OpenLDAP 2.4** (`osixia/openldap:1.5.0`, arm64) con `ou=usuarios` y `ou=grupos`, y **phpLDAPadmin** en el 8081.
- **Sincronizador propio** (`sincronizador/sincronizar.py`, Python + `ldap3`, ~150 líneas), que corre como tercer contenedor cada 120 s:
  - lee por **LDAPS verificado** los usuarios activos y los grupos de `OU=Usuarios`;
  - aplica altas, cambios y bajas en OpenLDAP, y solo toca las entradas con la marca `ad-sync`;
  - asigna `uidNumber` = 10000 + RID del SID;
  - **si una búsqueda falla, no toca nada.** `ldap3` no lanza excepciones por defecto: una búsqueda en una base que no existe (OU renombrada, `AD_BASE` mal escrita) devuelve `False` y 0 entradas, y el sincronizador lo habría tomado como "el AD no tiene usuarios" y borrado todo lo sincronizado. Todas las búsquedas pasan por `buscar()`, que lanza un error si el servidor no responde `success` (revisión de Alejandro, 2026-11-30);
  - no arranca con la contraseña de ejemplo (`copiar-del-gestor`) ni sin la raíz del AD: así no hay un inicio de sesión fallido de `svc-sync` cada 120 s, y el mensaje dice qué falta.
- **¿Por qué LDAPS?** Windows Server 2025 rechaza el *bind* simple sin firma ni TLS por el 389 (`Strong(er) authentication required`). En lugar de apagar esa protección, se instaló AD CS. La raíz se obtiene una vez con `--obtener-ca` (confianza en el primer uso) y desde entonces cada conexión verifica el certificado y el nombre `dc01.ad.paas.internal`.
- **Las contraseñas no se copian**: el AD nunca entrega sus hashes por LDAP. Es una limitación documentada (ver ADR-0004).

**Puesta en marcha en `docker01`:** `crear_ad = true` + `make tf-apply` + `make vpn`. Después se instala `docker01.ovpn`, se definen `AD_SYNC_PASSWORD` y `AD_IP` en `.env` y se ejecuta `./compose.sh 02-ldap run --rm -u root sincronizador --obtener-ca` seguido de `./compose.sh 02-ldap up -d`.

**Pruebas (2026-11-28, AD real en EC2; OpenLDAP en Docker local del Mac, con un contenedor Linux como cliente VPN `docker01`):**

| Prueba | Resultado |
|---|---|
| Bind simple de `svc-sync` por el 389 | `Strong(er) authentication required` (por eso LDAPS) |
| `openssl s_client -connect 172.31.0.50:636` | Certificado `CN=dc01.ad.paas.internal`, emisor `PAAS-AD-CA` |
| `--obtener-ca` | Raíz guardada; huella SHA-256 `D4A4FC22…6370` |
| Primera sincronización | Alta de `ana.mora`, `luis.vargas` y `Estudiantes` (2 miembros); `uidNumber` 11105 y 11106 |
| En el AD: alta de `carla.rojas`, apellido de `ana.mora`, `luis.vargas` deshabilitado | Alta, cambio (`sn`, `cn`), baja y cambio de `member` en el grupo |
| Segunda ejecución | 0 altas, 0 cambios, 0 bajas (idempotente) |
| `uid=local.prueba` creado a mano en OpenLDAP | Intacto (no tiene la marca) |
| Sincronizador con las CA públicas en vez de `PAAS-AD-CA` | `CERTIFICATE_VERIFY_FAILED` |
| Modo continuo | Una sincronización cada `AD_SYNC_INTERVALO` segundos |
| Memoria | OpenLDAP ~44 MB, phpLDAPadmin ~95 MB, sincronizador ~28 MB |

**Pruebas en `docker01` sin el AD (2026-11-30, revisión de Alejandro; el AD y la VPN de `docker01` quedan para la prueba conjunta):**

| Prueba | Resultado |
|---|---|
| `./compose.sh 02-ldap up -d --build` | OpenLDAP *healthy* con `ou=usuarios` y `ou=grupos`; phpLDAPadmin responde 200 |
| Búsqueda anónima desde la LAN | `No such object (32)`: sin lectura anónima |
| Sincronizador antes de la corrección | `python3: can't open file '/usr/local/bin/sincronizar.py': [Errno 13] Permission denied` en bucle (el archivo llegaba en `600` y el contenedor corre como `nobody`); ahora `COPY --chmod=644` |
| `nobody` entra a `ad-ca/` | Antes: `Permission denied` (carpeta en `700`). Ahora sí |
| `ldap3` con una base inexistente | Antes: `False`, 0 entradas y sin excepción. Ahora `buscar()` y `leer_ldap()` lanzan `RuntimeError: … noSuchObject` |
| Sincronizador con `AD_SYNC_PASSWORD=copiar-del-gestor` | Se detiene: "tiene el valor de ejemplo" |
| Sincronizador sin `ad-ca.crt` | `falta /ad-ca/ad-ca.crt: correr una vez 'sincronizador --obtener-ca'` |

**Prueba conjunta en `docker01` con el AD real (2026-12-01, Angie y Alejandro; capturas en el equipo):**

| Prueba | Resultado |
|---|---|
| `docker01.ovpn` en `docker01` (`openvpn-client@docker01`) | Conectado con `10.8.0.30`; `ping 172.31.0.50` responde |
| Instalación del AD (4 etapas) | ~25 min; LDAPS 636 abierto desde la VPN |
| `./compose.sh 02-ldap run --rm -u root sincronizador --obtener-ca` | Raíz `PAAS-AD-CA` guardada; la huella SHA-256 coincide con la del almacén de raíces del AD |
| `./compose.sh 02-ldap up -d` | Altas de `ana.mora` y `luis.vargas` |
| Escritorio remoto al AD por un túnel SSH a través de `docker01` (`ssh -L 3389:172.31.0.50:3389`): usuario nuevo, cambio de apellido y usuario deshabilitado | `alta`, `cambio` y `baja` en `docker logs ldap_sincronizador` |

**Problemas de la prueba conjunta:**
1. **`tls-crypt unwrap error: packet authentication failed`** en el servidor VPN: `web01` y `docker01` tenían los `.ovpn` de pruebas anteriores. Cada `terraform apply` crea una EC2 nueva con una PKI nueva, así que los perfiles viejos dejan de servir. Se instalaron los del día y conectaron. **El día de la defensa hay que repetirlo.**
2. **El log del AD terminó con un error en la etapa 3** (`Get-PfxCertificate: Command cannot find any of the specified files`). `certutil -ca.cert` no llegó a exportar la raíz (el servicio de la CA aún no respondía) y el script se cortó antes de la etapa 4. El AD y LDAPS sí funcionaban: solo faltaba la línea con la huella. La huella se leyó a mano con `Get-ChildItem Cert:\LocalMachine\Root`. El script ahora la lee de ese almacén y espera a que aparezca, sin depender de `certutil`.

### Correo (docker-mailserver + Roundcube) — Angie Esquivel

`docker/03-email`: docker-mailserver 16.0.1 (Postfix para SMTP y Dovecot para IMAP) y Roundcube 1.6.22 como correo web. Son dos contenedores, pero **un** servicio del enunciado (pregunta #2). Ambas imágenes tienen arm64 (ADR-0002).

- **TLS con nuestra CA.** El certificado de `mail.paas.internal` (SAN: `mail`, `webmail` y `10.10.10.30`, en `ca/mail.cnf`) lo firma la CA de la §4 (`ca.sh csr mail` + `ca.sh firmar mail`, en el Mac de Alejandro). `preparar-tls.sh` comprueba la cadena y que el certificado corresponda a la llave, y lo copia a `03-email/tls/`; la llave nunca va a Git. Dovecot exige TLS: un inicio de sesión en texto plano por el 143 se rechaza.
- **Roundcube verifica el certificado.** Se conecta a `tls://mail.paas.internal` (STARTTLS) por un alias de red de Compose, para que el nombre coincida con el SAN. PHP solo confía en las CA públicas, así que `roundcube/tls.inc.php` le agrega la raíz de nuestra CA (`cafile`). Sin ese archivo, la conexión se rechaza.
- **Cuentas antes del primer arranque.** docker-mailserver no arranca Dovecot sin al menos una cuenta (espera 120 s y se apaga). `crear-cuentas.sh` crea `usuario1` y `usuario2` con un contenedor temporal (`compose run`) que solo escribe los hashes en `dms/config/`, y agrega el alias obligatorio `postmaster@`. Las contraseñas salen de `docker/.env`, no se imprimen y se pasan por la entrada estándar (no como argumento, que cualquier usuario de `docker01` vería con `ps`).
- **Sin suplantación.**
  - Por 587 y 465 (autenticado): `SPOOF_PROTECTION=1`, cada usuario solo puede enviar como su propia dirección.
  - Por el 25 (sin autenticación): `SPOOF_PROTECTION` no aplica ahí. En la revisión en `docker01` (2026-11-30), un correo "de" `usuario1@paas.internal` enviado al 25 sin contraseña llegó al buzón de `usuario2`. `postfix-main.cf` ahora rechaza en el 25 cualquier remitente de `paas.internal` (y sus subdominios) con `554 5.7.1`: nuestras cuentas siempre envían autenticadas por el 587. Las reglas del 587 y el 465 no cambian, porque `master.cf` les pone las suyas (`mua_sender_restrictions`).
- **Sin relay abierto.** `PERMIT_DOCKER=none`: ninguna red es "de confianza" para Postfix, así que todo envío a otro dominio exige usuario y contraseña. Roundcube también envía autenticado, por el 587. La primera versión usaba `connected-networks`, que agrega la red de Docker (`172.x/16`) a `mynetworks`. En la prueba local resultó un **relay abierto**: las conexiones publicadas llegaban desde la puerta de enlace de Docker y Postfix las aceptaba sin contraseña.
- **Solo entrega dentro de `paas.internal`.** `postfix-main.cf` pone `default_transport = error:…`: un correo a cualquier dominio externo se rebota en el acto, sin conectarse a Internet. No se puede contar con que el puerto 25 de salida esté bloqueado: en la red de Angie no lo estaba, y durante la prueba del relay abierto un aviso de no entrega llegó al servidor real de un dominio externo (2026-11-28).
- **Filtros apagados** (ClamAV, SpamAssassin, Rspamd, Amavis, DKIM, DMARC, SPF, Postgrey, Fail2ban). El correo no entra ni sale de Internet, y `docker01` tiene ~3,5 GB para todos los servicios: solo ClamAV usaría ~1 GB. Así, el servicio completo usa **~95 MB**.
- **Datos en volúmenes con nombre** (`mail_data`, `mail_state`, `roundcube_data`), y las cuentas en `dms/config/` (ignorado por Git).
- **Permisos en `docker01`.** Roundcube corre PHP como `www-data`: con los archivos en `600` no podía leer `tls.inc.php` ni `tls/ca.crt` (`Permission denied` en el log), y entonces no confiaba en el certificado de `mail`. En Docker Desktop del Mac no se nota porque no aplica los permisos igual. Ver "Permisos" en la preparación de `docker01`: ahora los archivos conservan los permisos del repo (`644`) y `mail.key` sigue en `600` (la lee docker-mailserver como root).
- **Roundcube va por HTTP (8082), sin TLS.** La contraseña del correo web viaja sin cifrar entre el navegador y `docker01`. Se acepta para la demo porque esa red es la host-only del Mac (`10.10.10.0/24`), que no sale del anfitrión. En producción iría detrás de HTTPS con el mismo certificado, que ya incluye `webmail.paas.internal` en el SAN.

**Pruebas (2026-11-28, Docker local en el Mac con `IP_DOCKER01=127.0.0.1` y una CA de prueba desechable):**

| Prueba | Resultado |
|---|---|
| `openssl s_client -connect …:993 -verify_hostname mail.paas.internal -CAfile ca.crt` | `Verify return code: 0 (ok)` (igual en el 587 con `-starttls smtp`) |
| `usuario1` envía a `usuario2` por SMTP 587 (STARTTLS + autenticación) | Aceptado |
| `usuario2` lee su buzón por IMAPS 993 | Llega `From: usuario1@paas.internal`, `Subject: Prueba F3` |
| Inicio de sesión IMAP en el 143 **sin** TLS | `Login denied` |
| `usuario1` envía con remitente `usuario2@…` | `553` (rechazado por `SPOOF_PROTECTION`) |
| Contraseña incorrecta (IMAP y Roundcube) | `Login denied` / `401` |
| Roundcube: inicio de sesión como `usuario2` (sin `@paas.internal`) | `302` a la bandeja; aparece "Prueba F3" |
| Roundcube: `usuario1` envía a `usuario2` | Llega "Desde Roundcube"; el log muestra `sasl_username=usuario1@paas.internal` |
| Envío por el 25 **sin** autenticación hacia `@gmail.com` | `554 Relay access denied` |
| `usuario1` autenticado envía a `@example.com` | Rebotado al instante (`relay=none`, "solo entrega dentro de paas.internal"); la cola queda vacía |
| PHP en el contenedor de Roundcube, sin y con la CA del examen | "certificado no confiable" / "conexión verificada" |
| `docker compose down` + `up` | Arranca *healthy* en ~7 s; el correo y las cuentas siguen ahí |

**Pruebas en `docker01` con el certificado de la CA real (2026-11-30, revisión de Alejandro, desde el Mac):**

| Prueba | Resultado |
|---|---|
| `openssl s_client -connect 10.10.10.30:<puerto> -CAfile ca/certs/ca.crt -verify_hostname mail.paas.internal -verify_return_error` en 993, 465, 587 (`-starttls smtp`), 143 (`-starttls imap`) y 25 (`-starttls smtp`) | TLSv1.3 y `Verified peername: mail.paas.internal` en los cinco |
| Lo mismo con `-verify_hostname evil.paas.internal` | `hostname mismatch`: se rechaza |
| `CAPABILITY` en el 143 antes de STARTTLS | `LOGINDISABLED` |
| `EHLO` en el 587 antes de STARTTLS | Solo ofrece `STARTTLS`, no `AUTH` |
| Puerto 25 sin autenticar: remitente `usuario1@paas.internal` hacia `usuario2` | Antes: **aceptado y entregado**. Ahora: `554 5.7.1 Sender address rejected` (igual con `x@sub.paas.internal`) |
| Puerto 25 sin autenticar hacia `@example.com` | `554 Relay access denied` |
| `sendmail` dentro del contenedor hacia `@example.com` | `status=bounced` ("solo entrega dentro de paas.internal"), sin conexión a Internet |
| PHP de Roundcube como `www-data`: lee `tls.inc.php` y abre `ssl://mail.paas.internal:993` con la CA | Antes: `Permission denied`. Ahora: conexión verificada |
| Roundcube: inicio de sesión como `usuario1` | Entra a la bandeja |
| `crear-cuentas.sh` con la clave por stdin (cuenta desechable, luego borrada) | Hash `SHA512-CRYPT` creado y `doveadm pw -t` confirma la clave |
| `preparar-tls.sh` y `ca.sh` con el LibreSSL de macOS primero en el `PATH` | Ambos eligen OpenSSL de Homebrew (`ca/scripts/openssl.sh`) y terminan sin error |
| Memoria | `mailserver` ~118 MB, `roundcube` ~28 MB |

### Preparación de docker01 (común a ambos)

1. **Estabilidad y Docker.**
   - `scripts/vm/ajustes-demo.sh` agrega 1 GB de swap y apaga las actualizaciones automáticas (ver §4, db01).
   - `docker/instalar-docker.sh` instala Docker 29.10 y el plugin Compose 5.8 desde el repositorio oficial de Docker (ya tiene Ubuntu 26.04 en arm64).
   - También limita los logs de cada contenedor a 3 × 10 MB y agrega `zekken` al grupo `docker`. Ese grupo equivale a root en la VM, así que solo lo tiene quien la administra.
   - **Subredes de Docker en `10.210.0.0/16`** (bloques `/24`, `default-address-pools` en `daemon.json`). Por defecto Docker usa `172.17.0.0/16`…`172.31.0.0/16`, una por red de Compose, y `docker01` ya iba por la `172.22`. Como `docker01` enruta `172.31.0.0/16` (la VPC donde vive el AD) por la VPN (ADR-0004), una red de Docker en esa `/16` haría chocar la ruta. `10.210.0.0/16` no se cruza con la LAN, las VPN, el NAT de VirtualBox ni las redes del TEC o de AWS. Después de cambiarlo, cada servicio se baja y se vuelve a levantar para recrear su red (los volúmenes no se tocan).
2. **Secretos.** `docker/generar-env.sh` crea `docker/.env` (permisos 600) a partir de `.env.example`:
   - cada valor `cambiar` se reemplaza por una contraseña aleatoria alfanumérica de 24 caracteres (`openssl rand`), sin imprimirla;
   - las variables que ya existen no se tocan, así que A puede volver a correrlo para agregar las suyas.

   - las que deben coincidir con otro sistema (`AD_SYNC_PASSWORD`, igual a la del AD) vienen como `copiar-del-gestor`, y el script avisa cuáles faltan.

   El `.env` vive solo en la VM y en el gestor de contraseñas. `docker/desplegar.sh` copia `docker/` desde el Mac excluyéndolo.
3. **Permisos.** `desplegar.sh` deja `~/paas` en `700` (ningún otro usuario de la VM entra) y los archivos con los permisos del repo (`644`/`755`). Los secretos ya están en `600` (`tls/mail.key`) o nunca se copian (`.env`). Antes hacía `chmod -R go-rwx` sobre todo, y los contenedores que leen sus montajes con un usuario que no es root fallaban con `Permission denied`: Roundcube (`www-data`), BIND9 (`bind`, no arrancaba) y el sincronizador de LDAP (`nobody`). Revisión de Alejandro, 2026-11-30.
4. **Imágenes.** Todas con versión fija y comprobadas para arm64 en Docker Hub (ADR-0002). Los puertos se publican solo en `10.10.10.30`.

### OwnCloud — Alejandro Quesada

`docker/04-owncloud`: OwnCloud 10.16.8 con MariaDB 10.11.19 (base de datos) y Redis 7.4.7 (caché y bloqueo de archivos). Son tres contenedores, pero **un** servicio del enunciado (pregunta #2).

- **Arranque ordenado.** MariaDB y Redis tienen *healthcheck*, y OwnCloud espera a que estén sanos (`depends_on: condition: service_healthy`). OwnCloud tiene su propio *healthcheck* (`/usr/bin/healthcheck`).
- **Solo OwnCloud publica un puerto** (`10.10.10.30:8080`). MariaDB y Redis solo son alcanzables dentro de la red del proyecto de Compose.
- **Dominios de confianza:** `cloud.paas.internal`, `docker01.paas.internal` y `10.10.10.30`. Con otro `Host`, OwnCloud responde 400.
- **Memoria acotada,** porque `docker01` comparte ~3 GB con los servicios de Angie: buffer de InnoDB de 128 MB y Redis con 64 MB. El conjunto usa ~300 MB.
- **Datos en volúmenes con nombre** (`owncloud_files`, `owncloud_mysql`, `owncloud_redis`): sobreviven a `down`/`up`, pero no a `down -v`.

**Pruebas (2026-11-27):**

| Prueba | Resultado |
|---|---|
| `docker exec owncloud occ status` | `installed: true`, versión 10.16.8 |
| `curl http://10.10.10.30:8080/status.php` y con `Host: cloud.paas.internal` | `200`, `"installed":true` |
| La misma petición con `Host: evil.example` | `400` (dominio no confiable) |
| `curl http://10.10.10.30:8080/remote.php/webdav/` sin credenciales | `401` |
| `nc -z 10.10.10.30 3306` desde el anfitrión | Cerrado: MariaDB no se publica |
| `occ config:system:get memcache.locking` | `\OC\Memcache\Redis` |
| Navegador del Mac en `http://10.10.10.30:8080` | Inicio de sesión como `admin` y subida de un archivo: `PUT /remote.php/dav/files/admin/… 201` desde `10.10.10.1` en el log, y el archivo aparece en el volumen `owncloud_files` |

### FTP (pure-ftpd) — Alejandro Quesada

> **Respaldo.** Según la consulta C1 del profesor, el FileServer va en FreeBSD con jails ([FileServer en FreeBSD](#fileserver-freebsd)). Esta versión en Docker se conserva como respaldo, apagado (perfil `respaldo`), y su configuración se reutilizó en las jails.

`docker/90-respaldo-ftp` (antes `05-ftp`): pure-ftpd 1.0.54 (`crazymax/pure-ftpd`; `stilliard/pure-ftpd` no tiene arm64).

- **Dos conexiones.** FTP usa una conexión de **control** (puerto 21; dentro del contenedor, 2100) y otra de **datos**.
  - En modo **pasivo**, el servidor anuncia una IP y un puerto, y el cliente abre la conexión de datos hacia ellos.
  - Por eso se publica el rango `30000–30009` y se fuerza `PASSIVE_IP=10.10.10.30`. Sin eso, el contenedor anunciaría su IP interna de Docker (`172.x`) y el cliente no podría conectarse.
- **Usuarios virtuales** (`AUTH_METHOD=puredb`): `ftpuser` existe solo para FTP, no en el sistema. `90-respaldo-ftp/crear-usuario.sh` lo crea con `pure-pw useradd` (UID/GID 1000), tomando la contraseña de `.env` por la entrada estándar.
- **Banderas** (`pureftpd.flags`):
  - Cada usuario queda encerrado en su carpeta (`--chrooteveryone`). No hay anónimos, no se resuelven nombres, y no se pueden escribir archivos ocultos.
  - El "modo seguro" de la imagen se apagó porque incluye `--norename`, que rompe `mv` en el punto de montaje.
- **Sin cifrado:** FTP manda la contraseña en claro. Es aceptable dentro de la LAN host-only. FTPS con un certificado de nuestra CA queda como mejora posible.

**Montaje en un cliente Linux** (lo pide el enunciado). `docker/probar-montajes.sh ftp` se corre en `web01`:

- Monta el FTP en `/mnt/ftp` con **`rclone mount`** (FUSE) y escribe y lee un archivo.
- **Problema encontrado:** `curlftpfs`, el cliente clásico, no funciona en Ubuntu 26.04. Con libcurl 8.18 falla con `Error setting curl:` antes de conectarse, incluso con credenciales falsas.
- La credencial queda en `/root/.config/rclone/rclone.conf` (600), ofuscada con `rclone obscure`. Ofuscar no es cifrar: la protegen los permisos. No se pasa por la línea de comandos porque se vería en `ps`.
- `--vfs-cache-mode writes` arma cada archivo en un caché local y lo sube completo, porque FTP no permite escribir a mitad de un archivo.

### SMB (Samba) — Alejandro Quesada

> **Respaldo**, como el FTP en Docker.

`docker/90-respaldo-smb` (antes `06-smb`): Samba 4.23.10 (`dockurr/samba`). Recurso `//10.10.10.30/compartido` (volumen `smb_data`), con usuario `smbuser` y archivos con UID/GID 1000.

- **Solo el TCP 445.** SMB 2/3 va directo sobre TCP; el 139 es NetBIOS (SMB1) y no se publica.
- **Montaje:** `docker/probar-montajes.sh smb` en `web01` monta el recurso en `/mnt/smb` con `mount -t cifs`, dialecto **3.1.1** (el más nuevo, con firma y cifrado). Las credenciales van en un archivo temporal (600) que se borra después de montar.

**Pruebas de FTP y SMB (2026-11-27):**

| Prueba | Resultado |
|---|---|
| `curl ftp://10.10.10.30/` (login anónimo) | `530 Login authentication failed` |
| `smbutil view -N //guest@10.10.10.30` (invitado) | `Authentication error` |
| `probar-montajes.sh todos` en `web01` | `/mnt/ftp` (`fuse.rclone`) y `/mnt/smb` (`cifs`, `vers=3.1.1`) montados; archivo escrito y leído en ambos |
| Contenido de los volúmenes en `docker01` | `ftpuser/prueba-web01-124300.txt` ("hola desde web01 por ftp") y `prueba-web01-124316.txt` ("hola desde web01 por smb"), ambos con dueño 1000 |

## FileServer en FreeBSD con jails (FTP, SMB y NFS) — Alejandro Quesada {#fileserver-freebsd}

El profesor pidió el FileServer en **FreeBSD con jails** y con los **tres** protocolos (consultas C1 y C2, [ADR-0003 §6](decisiones/0003-alcance-servicios-respuestas-profesor.md)). Corre en una VM nueva, `files01` (FreeBSD 15.1-RELEASE arm64, 1 GB, `10.10.10.50`), con una jail por protocolo. Detalle, problemas y preguntas de defensa en [`freebsd/README.md`](../freebsd/README.md).

| Jail | IP | Servicio | Red de la jail |
|---|---|---|---|
| `ftp` | 10.10.10.51 | pure-ftpd 1.0.54 (usuario virtual, pasivo 30000–30009) | Alias en `em1` |
| `smb` | 10.10.10.52 | Samba 4.23 (`compartido`, solo TCP 445, SMB 3.1.1 mínimo) | Alias en `em1` |
| `nfs` | 10.10.10.53 | `nfsd` NFSv4 del sistema base, solo TCP | VNET con la NIC `em2` |

**Instalación.** Tres scripts, en orden:

1. `freebsd/crear-vm.sh` crea la VM (EFI, NAT + dos NIC en `lan-paas`).
2. `freebsd/instalar-por-consola.sh` instala FreeBSD sin menús: escribe en la consola con `VBoxManage keyboardputstring` y corre `bsdinstall script` con `freebsd/installerconfig`.
3. `freebsd/crear-jails.sh` (en `files01`, con `sudo`) extrae el sistema base en cada jail, instala los paquetes desde el anfitrión (`pkg -r`), escribe la configuración de cada servicio y `/etc/jail.conf`, arranca las jails y crea los usuarios de FTP y SMB.

**Decisiones:**

- **Jails con alias para FTP y SMB.** Es lo más liviano: la jail usa la pila de red del anfitrión, limitada a su IP. Como cada jail tiene una IP real de la LAN, el FTP pasivo ya no necesita `PASSIVE_IP` como en Docker.
- **Jail VNET para NFS.** `nfsd` y `mountd` solo corren en una jail con pila de red propia y `allow.nfsd` (jail(8)). La raíz de la jail tiene que ser un punto de montaje: se monta con nullfs sobre sí misma antes de crearla. La jail recibe una NIC entera de VirtualBox (`em2`) en lugar de un bridge con `epair`, que pediría modo promiscuo en la red host-only de macOS.
- **NFS sin usuario ni clave:** solo acepta `10.10.10.0/24` y `-mapall=1000:1000` guarda todo como uid 1000, así que ningún cliente escribe como root.
- **DNS de las jails = BIND de `docker01`.** Una jail con alias solo puede usar su IP de la LAN como origen, y el NAT de VirtualBox (10.0.2.3) no le responde.

**Problemas encontrados:**

- El `disc1` de 15.x ya no trae los conjuntos `kernel.txz`/`base.txz`, y `bsdinstall script` pierde el DNS al bajarlos. Se bajan antes, desde la shell, y se verifican contra el `MANIFEST`.
- `nfsd` no arrancaba en la jail VNET ("can't Add UDP socket"): solo TCP (`nfs_server_flags="-t"`).
- Samba no podía montar `fdescfs` dentro de la jail: lo monta el anfitrión desde `jail.conf`.
- El cliente SMB cortaba la conexión: cada consulta DNS de la jail al NAT tardaba 15 s, y Samba busca su propio nombre al negociar. Se resolvió con el BIND y `/etc/hosts`.

**Pruebas (2026-12-01)**, con `docker/probar-montajes.sh todos` en `web01`:

| Prueba | Resultado |
|---|---|
| `jls` en `files01` | Las tres jails: `ftp` (10.10.10.51), `smb` (10.10.10.52) y `nfs` (VNET) |
| FTP | `/mnt/ftp` (`fuse.rclone`); archivo escrito y leído, guardado en la jail con dueño 1000 |
| SMB | `/mnt/smb` (`cifs`, `vers=3.1.1`); archivo escrito y leído en `compartido` |
| NFS | `/mnt/nfs` (`nfs4`, `vers=4.2`, TCP); archivo escrito y leído, guardado en la jail con dueño 1000 |
| DNS | `ftp`, `smb`, `nfs` y `files01.paas.internal` resuelven en el BIND, con PTR |

## CMS en Kubernetes (k3s) — Alejandro Quesada

k3s **v1.37.2+k3s1** de un nodo en `k8s01` (10.10.10.40), instalado con `k8s/instalar-k3s.sh`.

- **Versión fija** (`INSTALL_K3S_VERSION`), para que el clúster del ensayo sea el mismo que el de la defensa.
- **`--node-ip 10.10.10.40 --flannel-iface enp0s9`**: el clúster usa la LAN y no la NIC NAT. El nombre de la NIC se detecta por la IP, porque en ARM está al revés que en x86 (ADR-0002).
- **`--write-kubeconfig-mode 600`**: el kubeconfig es una credencial de administrador del clúster. Queda solo para root y se copia a `~/.kube/config` de `zekken` (600).
- k3s trae **Traefik** como Ingress Controller, el aprovisionador **local-path** para volúmenes, CoreDNS y metrics-server.

### Diseño

| Objeto | Para qué |
|---|---|
| `Namespace cms` | Agrupa todo el CMS; borrarlo borra el CMS completo |
| `Secret wordpress-db` | Contraseña de `wp_k8s` y las 8 *salts* de WordPress. Lo crea `k8s/crear-secret.sh` (pide la contraseña por teclado), así que no existe ningún archivo con credenciales |
| `Service mysql` sin selector + `EndpointSlice` a `10.10.10.10:3306` | La base es **externa** (ADR-0003 §4). Los pods usan el nombre `mysql`, que resuelve a `10.43.105.80` (ClusterIP), y el tráfico llega a `db01` |
| `PVC wordpress-contenido` (2 Gi, `local-path`, RWO) | `/var/www/html` (núcleo, temas, subidas). Sobrevive a que se borren los pods |
| `Deployment wordpress` (`wordpress:7.1.5-php8.5-apache`) | Misma versión de WordPress y PHP que `web01`. Recursos, `readinessProbe` HTTP y `livenessProbe` TCP |
| `Service wordpress` + `Ingress` (Traefik) | `http://cms-k8s.paas.internal` → pods; Traefik enruta por el encabezado `Host` |

**Decisiones:**
- **Base de datos fuera del clúster.**
  - El enunciado dice que la base del CMS no puede estar en el mismo servidor. Con un clúster de un nodo, un MySQL en StatefulSet estaría en `k8s01`, igual que WordPress.
  - Al salir del clúster, flannel hace SNAT a la IP del nodo. Por eso `db01` ve `10.10.10.40`, y el usuario `wp_k8s@10.10.10.40` y la regla de `ufw` alcanzan para autorizar a todos los pods (y a nadie más).
- **Salts en el Secret.** La imagen oficial genera salts aleatorias por contenedor si no se le dan. Con varias réplicas, una cookie de sesión firmada en un pod no sería válida en otro, y el usuario "perdería la sesión" al azar.
- **readiness no es lo mismo que liveness.**
  - La de preparación pide `/` (PHP + base): si `db01` cae, el pod deja de recibir tráfico.
  - La de vida solo abre el puerto 80: reiniciar el pod no arreglaría la base, y reiniciarlo en bucle empeoraría todo.
- **Una réplica al instalar.** Con el PVC vacío, la imagen copia WordPress en `/var/www/html` al arrancar, y dos pods a la vez competirían por escribir los mismos archivos. Después de la primera instalación se escala sin problema.
- **`ReadWriteOnce` con 3 réplicas** funciona porque el clúster tiene un solo nodo. En multinodo haría falta un volumen RWX (por ejemplo, NFS).

### Pruebas (2026-11-27)

| Prueba | Resultado |
|---|---|
| `kubectl apply -k manifests/ --dry-run=server` y luego `apply` | Todos los objetos creados; `rollout status` en ~50 s (incluye descargar la imagen) |
| `curl -H 'Host: cms-k8s.paas.internal' http://10.10.10.40/` | `302 → /wp-admin/install.php` |
| `curl http://10.10.10.40/` (sin ese `Host`) | `404` de Traefik: el Ingress enruta por nombre |
| Conexión desde el pod (`mysqli` con las variables del Secret) | `conectado como wp_k8s@10.10.10.40 a wordpress_k8s en db01` |
| `kubectl -n cms scale deploy/wordpress --replicas=3` | 3/3 `Ready` en 12 s |
| `kubectl -n cms delete pod <uno>` | El ReplicaSet crea otro; 3/3 `Ready` en 13 s |
| `docker01 → db01:3306` | Bloqueado por `ufw` (solo `web01` y `k8s01` llegan) |
| Instalación de WordPress en el navegador del Mac (`http://cms-k8s.paas.internal`) y una entrada de prueba | Sitio "WP in K8s", entrada "Prueba" publicada |
| `kubectl -n cms delete pod -l app=wordpress` (las 3 réplicas a la vez) | 3/3 recreadas y `Ready` en 33 s; el título y las entradas siguen ahí (`?rest_route=/wp/v2/posts`) |
| `sha256(WORDPRESS_AUTH_KEY)` en cada réplica | El mismo valor en las 3: las salts vienen del Secret |

## Acceso público al CMS con dominio — Angie Esquivel

```
navegador ──DNS──► ns1.examenpaas.tech (BIND en la EC2) ── cms = 13.58.25.199
navegador ──HTTPS──► 13.58.25.199 (Nginx en la EC2, TLS de Let's Encrypt)
                         └─HTTP por el túnel OpenVPN──► web01 10.8.0.20:80 (Apache + WordPress)
```

El CMS vive en `web01`, dentro de la LAN del Mac y sin ninguna IP pública. Para publicarlo, `web01` se conecta como **cliente** a la VPN de AWS (`web01.ovpn`, IP fija `10.8.0.20`, sin `redirect-gateway`). La EC2 sí es alcanzable desde Internet, así que hace de puerta de entrada.

### IP fija y DNS autoritativo

- **IP fija.** `terraform/ip-publica` reserva la IP elástica `13.58.25.199` en un estado de Terraform aparte, así que **sobrevive a los `destroy`** de la VPN. El `main.tf` principal la busca por su etiqueta y la asocia a la EC2 en cada `apply`. Sin esto, la IP cambiaría en cada prueba y habría que volver a delegar el dominio, lo que tarda hasta 48 h. Costo: ~USD 0,005/h mientras no esté asociada.
- **BIND autoritativo** (rol `bind_publico`, `make dns-publico`). Sirve la zona `examenpaas.tech` (`ns1`, `ns2`, `cms` → IP fija, más `CAA` que solo permite certificados de Let's Encrypt).
  - Medidas de seguridad: no hace recursión (no es un resolvedor abierto que se pueda usar en ataques de amplificación), no permite transferencias de zona, oculta la versión y limita la tasa de respuestas.
  - La zona se valida con `named-checkzone` antes de instalarse.
- **Delegación en name.com.** Primero se registran los *glue* `ns1`/`ns2.examenpaas.tech` → IP fija, y después se cambian los *nameservers* del dominio a esos dos nombres.

### Reverse proxy (rol `nginx_proxy`, `make proxy`)

- Nginx en la EC2 **termina TLS** y reenvía por HTTP a `10.8.0.20` a través del túnel, que ya va cifrado por OpenVPN. La petición sale de la EC2 con su IP del túnel, `10.8.0.1`, que es la única desde la que WordPress acepta `X-Forwarded-Proto: https` (ver *Servidor web y CMS*). Por eso los enlaces del sitio salen en `https://cms.examenpaas.tech`.
- **Certificado de Let's Encrypt** con `certbot certonly --webroot` (reto HTTP-01 en el puerto 80):
  - El rol solo lo pide si `cms.examenpaas.tech` ya resuelve a la EC2 desde Internet (lo comprueba con `dig @1.1.1.1`). Si no, deja el sitio en HTTP y avisa, para no gastar intentos del límite de Let's Encrypt (5 certificados por semana para el mismo nombre).
  - Nginx se configura en dos pasadas: primero HTTP, para que Let's Encrypt pueda validar el dominio, y después HTTP → HTTPS.
  - `certbot.timer` renueva el certificado automáticamente, y un gancho recarga Nginx cuando lo hace.
- **Protecciones:**
  - Una petición a la IP sin el nombre recibe `444`: Nginx cierra la conexión sin responder, como ocurre con los bots que recorren Internet.
  - En TLS, un nombre ajeno se rechaza en el saludo (`ssl_reject_handshake`).
  - Se oculta la versión de Nginx y solo se aceptan TLS 1.2 y 1.3.
  - **Sin HSTS:** si el certificado fallara el día de la defensa, el navegador no dejaría entrar ni por HTTP.
- **Si `web01` no está conectado**, Nginx responde en 5 s o menos con una página 502 propia ("el proxy funciona, pero no llega a `web01` por el túnel"), en lugar de dejar la conexión colgada. En la demo, esto separa los dos puntos de falla: AWS o túnel.

**Pruebas locales (2026-11-30, `nginx:1.24`, la versión de Ubuntu 24.04):** las dos variantes de la configuración (sin certificado y con certificado) pasan `nginx -t`.

| Prueba | Resultado |
|---|---|
| `curl http://<ip>/` sin nombre | Conexión cerrada (`444`) |
| `curl -H 'Host: cms.examenpaas.tech' http://…/wp-login.php` | `301` → `https://cms.examenpaas.tech/wp-login.php` |
| TLS con SNI `otro.com` | Saludo rechazado |
| `https://cms.examenpaas.tech` con `web01` apagado | `502` con la página propia en 0,06 s |

**Prueba real de extremo a extremo (2026-12-01, Angie y Alejandro):**

| Prueba | Resultado |
|---|---|
| Delegación en el registro `.tech` | `NS ns1/ns2.examenpaas.tech` con *glue* `13.58.25.199` |
| `dig +norec cms.examenpaas.tech @13.58.25.199` | Bandera `aa` (respuesta autoritativa) → `13.58.25.199` |
| `dig cms.examenpaas.tech @1.1.1.1` y `@8.8.8.8` | `13.58.25.199`: resuelve desde Internet |
| `make proxy` | Certificado de Let's Encrypt (emisor `YE1`, válido hasta el 2027-03-02) obtenido en la primera pasada |
| `http://cms.examenpaas.tech/` | `301` → `https://` |
| `https://cms.examenpaas.tech/` sin `web01` | `502` con la página propia; certificado válido (`verify=0`) |
| `web01.ovpn` instalado (`openvpn-client@web01`) | `10.8.0.20`; desde la EC2: `ping` 3/3 (~92 ms) y HTTP `200` por el túnel |
| `https://cms.examenpaas.tech/` con `web01` | `200`, sitio "PaaS website"; todos los enlaces en `https://cms.examenpaas.tech` |
| Teléfono con datos móviles (sin Wi-Fi) | Sitio con candado, `/wp-admin` y redirección de HTTP a HTTPS (capturas en el equipo) |

`dig +trace` desde la red de Angie no funcionó porque su router no deja consultar directamente a los servidores raíz; la cadena se comprobó por partes (registro `.tech` y luego nuestro BIND).

## Extras

<!-- Extras = servicios del enunciado por encima de los seis (respuesta del profesor a la pregunta #4, ADR-0003). -->

### Encrypted Mail List Server (Schleuder) — Angie Esquivel

`docker/08-schleuder` monta una lista de correo cifrada con OpenPGP sobre el servidor de correo (`03-email`). La lista tiene **su propio par de llaves**:
- los miembros le escriben cifrando con la llave pública de la lista;
- Schleuder descifra el mensaje, verifica la firma del remitente y envía **una copia cifrada con la llave de cada miembro**.

En ningún buzón ni en el disco del servidor queda el texto en claro.

```
usuario1 ──587 (auth)──► docker-mailserver ──25──► Schleuder (Postfix → "schleuder work")
                                                     │ descifra, verifica firma, re-cifra por miembro
usuario1, usuario2 ◄──── buzones ◄──25 (STARTTLS)────┘
```

- **Imagen propia** sobre Debian trixie (paquete `schleuder` 5.0.1, arm64), porque no hay imagen oficial.
  - Su Postfix solo **recibe** para `listas.paas.internal` y le pasa cada mensaje a `schleuder work` (transporte `pipe`).
  - Schleuder envía directamente a docker-mailserver, con STARTTLS verificado contra la raíz de nuestra CA.
  - El certificado y la clave de la API se generan en el primer arranque, dentro del volumen: no quedan en la imagen ni en Git.
- **En docker-mailserver** (`03-email/postfix-main.cf`): `relay_domains` + `transport_maps` reenvían `@listas.paas.internal` al contenedor `schleuder`. El DNS interno tiene `listas IN MX 10 mail.paas.internal.`
- **Seguridad:**
  - La regla de Alejandro rechaza en el puerto 25 los remitentes `paas.internal` sin autenticar. Schleuder es la única excepción, y solo desde su **IP fija** (`10.210.250.25`, en la red `paas-correo` con subred fija `10.210.250.0/24`).
  - El Postfix de Schleuder no hace *relay* y no publica puertos.
  - No se consultan servidores de llaves en Internet: las llaves las carga el administrador.
- **Administración** con `08-schleuder/lista.sh crear|suscribir|ver`, que usa `schleuder-cli` dentro del contenedor. La versión 0.1.0 que trae Debian no deduce la huella de una llave con subllave de cifrado, y su `keys import` falla con Schleuder 5. Por eso el script la calcula con `gpg` y la asigna explícitamente.
- **Roundcube con Enigma** (OpenPGP en el navegador): cada usuario crea o importa su llave en *Configuración → PGP Keys*, y lee y escribe a la lista cifrado.
  - Limitación: Enigma guarda la llave privada en el servidor web, protegida con la frase de paso. En un uso real se usaría un cliente local (Thunderbird).

**Pruebas (2026-12-01, `docker` del Mac con la misma configuración y una CA de prueba):**

| Prueba | Resultado |
|---|---|
| `usuario1` envía por el 587 (STARTTLS verificado) un mensaje firmado y cifrado a `cifrada@listas.paas.internal` | docker-mailserver lo pasa a Schleuder (`relay=schleuder[10.210.250.25]:25`) y llega una copia a `usuario1` y otra a `usuario2` |
| Copia de `usuario2` leída por IMAP 993 | `multipart/encrypted`, cifrada **solo** a la subllave de `usuario2`. Al descifrarla aparecen el texto original y `Sig: Good signature from … usuario1` |
| Descifrar la copia de `usuario2` con la llave de `usuario1` | `No secret key` |
| Maildir de `usuario2` en el servidor | Solo `BEGIN PGP MESSAGE`, sin el texto |
| Otro contenedor envía por el 25 como `cifrada-bounce@listas.paas.internal` | `554 5.7.1 Sender address rejected` |
| Usar el Postfix de Schleuder como relay hacia `gmail.com` | `454 Relay access denied` |
| Correo a una lista inexistente | Rebote al remitente (vuelve por docker-mailserver) |
| Roundcube: login de `usuario2` → *PGP Keys* | Página de Enigma con *Create* / *Import* |

**Problemas encontrados al probar:**
1. Escribí `inline:{ clave = valor }` sin las llaves internas que exige Postfix cuando hay espacios. La búsqueda en `transport_maps` fallaba **para todo el correo**, no solo el de la lista (`451 Temporary lookup failure`). Se corrigió a `inline:{ { clave = valor } }`.
2. Schleuder no podía entregar (`Net::ReadTimeout`): *postscreen* de docker-mailserver retrasa el saludo del 25 unos 6 s, y la librería de Ruby espera 5 s. Se subió `read_timeout` a 30 s.
3. Un montaje de un solo archivo (`postfix-main.cf`) no ve el archivo nuevo si se reemplaza, porque cambia el inodo. Después de un `desplegar.sh` que cambie ese archivo hay que hacer `./compose.sh 03-email up -d --force-recreate mailserver`.

### DHCP (dhcpd) — Alejandro Quesada

`docker/07-dhcp`: ISC dhcpd 4.4 (`networkboot/dhcpd:1.3.0`) en `docker01`. El enunciado dice que el DHCP "se publicará para la WAN" y puede estar fuera de la LAN, así que sirve en una **red interna de VirtualBox aparte**, `wan-dhcp` (`10.10.20.0/24`), y no en `lan-paas`, donde ya responde el DHCP de vmnet ([ADR-0003 §3](decisiones/0003-alcance-servicios-respuestas-profesor.md)). Detalle y preguntas de defensa en [`docker/07-dhcp/README.md`](../docker/07-dhcp/README.md).

- **Red:** `docker01` recibió una 3.ª NIC (`enp0s10`) en `wan-dhcp` con la IP fija `10.10.20.1` (`ip-wan.sh`, netplan). La VM `cliente-dhcp` es un clon enlazado de la plantilla con 512 MB y **una sola NIC**, en `wan-dhcp`: sin NAT ni `lan-paas`, solo tiene red si este DHCP se la da (`crear-red-wan.sh`).
- **Contenedor con `network_mode: host`:** el cliente pide IP por broadcast antes de tener una, y un puerto publicado de Docker no recibe broadcasts. El contenedor escucha solo en `enp0s10`.
- **Opciones que entrega:** rango `10.10.20.100–150`, puerta de enlace `10.10.20.1`, DNS `10.10.10.30` (BIND) y dominio `paas.internal`, con concesiones de 10 minutos. El cliente llega al BIND por su puerta de enlace porque `10.10.10.30` es una IP del propio `docker01`. Para eso, el BIND acepta consultas de `10.10.20.0/24`.

**Pruebas (2026-12-01):**

| Prueba | Resultado |
|---|---|
| `docker logs dhcpd` al arrancar el cliente | `DHCPDISCOVER` → `DHCPOFFER on 10.10.20.100` → `DHCPREQUEST` → `DHCPACK` |
| `ip -4 -br addr` / `ip route` en `cliente-dhcp` | `10.10.20.100/24`, `default via 10.10.20.1 … proto dhcp` |
| `resolvectl` en el cliente | DNS `10.10.10.30`; `web01.paas.internal` → `10.10.10.20`; PTR `10.10.10.50` → `files01.paas.internal` |
| `ping 10.10.10.30` desde el cliente | 0 % de pérdida |

# Actividades realizadas por estudiante

<!-- horas:inicio -->

## Angie Esquivel (@An-Gi)

| Fecha | Actividad | Horas | Fase |
|----------|--------------------------------------------------|-----:|----:|
| 2026-11-25 | Kick-off (A+B): lectura del enunciado y rúbrica, roles A/B y dominio público examenpaas.tech | 2 | F0 |
| 2026-11-26 | AWS cuenta nueva: MFA del usuario root y presupuesto de USD 5 con alertas | 0.5 | F0 |
| 2026-11-26 | AWS: cuenta, usuario IAM terraform-examen, perfil CLI; diagnóstico del SCP (región us-east-2); terraform plan | 2.5 | F0 |
| 2026-11-26 | Dominio examenpaas.tech (GitHub Student Pack): name.com, quitar parking, prueba de registro A con dig | 2 | F0 |
| 2026-11-26 | Herramientas: Homebrew, Terraform (tap de HashiCorp), AWS CLI, Ansible, pre-commit; make verificar ROL=a | 1 | F0 |
| 2026-11-26 | Prueba real de la VPN: terraform apply, make vpn x2, clientes laptop (TAP), web01 y teléfono (TUN), destroy | 1 | F2 |
| 2026-11-28 | BIND9 en Docker: imagen arm64, zonas paas.internal, allow-transfer none y pruebas con dig en local | 1 | F3 |
| 2026-11-28 | Email (docker-mailserver + Roundcube, TLS de la CA) y LDAP sincronizado con AD en EC2 (LDAPS, AD CS); pruebas | 3.5 | F3 |
| 2026-11-28 | IP fija aparte y BIND autoritativo de examenpaas.tech; cambio de nameservers en name.com | 1 | F5 |
| 2026-11-30 | Revisión del PR #14 y rol nginx_proxy (Nginx + Let's Encrypt) | 1.5 | F5 |
| 2026-12-01 | Prueba de punta a punta de F5 en AWS y corrección del script del AD | 2 | F5 |
| 2026-12-01 | Schleuder: imagen, integración con el correo, Enigma y pruebas | 2.5 | F6 |
| 2026-12-01 | Sesión de pruebas conjunta (A y B): VPN en web01 y docker01, sincronización AD → LDAP en Docker y demás servicios | 3 | F3 |
| 2026-12-02 | Revisión de los PRs #16–#20, guion y chequeo de la defensa, PRs #21 y #22 | 1 | F7 |
| 2026-12-06 | Encendidos de prueba, observaciones de la revisión (#24) y documentación (§1–§5, diagrama, reporte de commits) | 1.5 | F7 |
| 2026-12-06 | Pruebas finales | 3 | F7 |
| **Total** | | **29** | |

## Alejandro Quesada (@AleQuesada2012)

| Fecha | Actividad | Horas | Fase |
|----------|--------------------------------------------------|-----:|----:|
| 2026-11-25 | Kick-off (A+B): lectura del enunciado y rúbrica, roles A/B y dominio público examenpaas.tech | 2 | F0 |
| 2026-11-25 | Preparación de las máquinas virtuales a partir de la plantilla, configuración de SSH y dependencias | 2.5 | F0 |
| 2026-11-27 | CA con OpenSSL, MySQL en db01 y WordPress en web01 (HTTP/HTTPS), con pruebas | 1.5 | F1 |
| 2026-11-27 | Diagnóstico de falta de memoria en db01, ajustes de estabilidad y snapshots fase1-ok | 0.5 | F1 |
| 2026-11-27 | Docker en docker01; OwnCloud, FTP y SMB con montajes rclone/cifs probados desde web01 | 1 | F3 |
| 2026-11-27 | Respuestas del profesor (#2–#9) y ADR-0003: alcance de servicios y extras | 0.5 | F0 |
| 2026-11-27 | Router Linksys E1200 V2 (DD-WRT) en la red del TEC para la defensa, con pruebas de salida y documentación | 1 | F7 |
| 2026-11-27 | k3s en k8s01 y WordPress con la base de db01; pruebas de escalado y autorrecuperación | 1 | F4 |
| 2026-11-30 | DNS de las VMs fijo en el reenviador del NAT de VirtualBox (dns-nat.sh), con pruebas tras reiniciar | 0.33 | F0 |
| 2026-11-30 | Revisión del PR #12 (correo) en docker01 con la CA real: mail.crt, suplantación por el 25, permisos y LibreSSL | 2 | F3 |
| 2026-11-30 | Revisión del PR #13 (LDAP + AD): conflictos, permisos en docker01, borrado masivo del sincronizador y subredes | 1.5 | F3 |
| 2026-12-01 | Extra DHCP: red interna wan-dhcp, 3.ª NIC de docker01, dhcpd en 07-dhcp y VM cliente-dhcp probada | 1 | F6 |
| 2026-12-01 | FileServer en FreeBSD: spike de files01 (15.1 arm64), jails ftp/smb/nfs y montajes probados desde web01 | 2 | F3 |
| 2026-12-01 | Sesión de pruebas conjunta (A y B): VPN en web01 y docker01, sincronización AD → LDAP en Docker y demás servicios | 3 | F3 |
| 2026-12-02 | Chequeo previo a la defensa (chequeo-previo.sh), guion con 6 VMs y audio apagado en las VMs (caída de VBox) | 0.5 | F7 |
| 2026-12-02 | Router DD-WRT: sitios del TEC sin resolver (No DNS Rebind), DHCP recuperado, Telnet apagado y documentación | 1 | F7 |
| 2026-12-04 | Ensayo general de la defensa (ensayo-general.md), estado del README y pendientes; revisión de los PR #21 y #22 | 0.5 | F7 |
| 2026-12-06 | Pruebas finales | 3 | F7 |
| **Total** | | **24.83** | |

## Resumen por fase

| Integrante | F0 | F1 | F2 | F3 | F4 | F5 | F6 | F7 | Total |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Angie Esquivel | 8 | — | 1 | 7.5 | — | 4.5 | 2.5 | 5.5 | **29** |
| Alejandro Quesada | 5.33 | 2 | — | 9.5 | 1 | — | 1 | 6 | **24.83** |
| **Grupo** | 13.33 | 2 | 1 | 17 | 1 | 4.5 | 3.5 | 11.5 | **53.83** |

Fases: F0 preparación · F1 nativo y CA · F2 VPN con IaC · F3 servicios en Docker, AD y FileServer · F4 Kubernetes · F5 acceso público · F6 extras · F7 documentación y defensa.

<!-- horas:fin -->

# Autoevaluación

<!-- Alejandro · con aporte de Angie. Honesta: el profesor compara contra lo demostrado. -->

## Estado final

Todos los rubros están implementados y probados; las pruebas de cada uno están en su sección de la §4.

| Rubro | Estado | Evidencia |
|--------------------|---------|----------------------------------------------|
| DataBase, WebServer y CMS sin contenedores | Completo | `db01` (MySQL solo en la LAN, usuario limitado a `web01`) y `web01` (Apache + WordPress por HTTP y HTTPS con la CA propia) |
| VPN con IaC | Completo | Terraform + Ansible; TCP/TAP 1194 y TCP/TUN 1195; clientes laptop, teléfono, `web01` y `docker01` probados |
| CMS con Kubernetes | Completo | k3s en `k8s01`: escalado a 3 réplicas y autorrecuperación, con la base de `db01` |
| Acceso público al CMS con dominio | Completo | `https://cms.examenpaas.tech` desde un teléfono con datos móviles: BIND autoritativo delegado, Let's Encrypt y túnel hasta `web01` |
| 6 servicios con Docker Compose | Completo | DNS, LDAP sincronizado con AD, Email, OwnCloud, DHCP y Schleuder |
| Documentación | Completo | Este documento, ADR-0001 a ADR-0004, README por carpeta, guion y ensayo general de la defensa |
| Extras | Completo | FileServer (FTP, SMB y NFS) en FreeBSD con jails y Windows Domain Controller (AD) en AWS; DHCP y Schleuder si el profesor cuenta esos dos como extras (ADR-0003) |

## Problemas encontrados

Los más importantes, con su solución (el detalle está en la §4 de cada servicio):

| Problema | Causa | Solución |
|----------------------|------------------------------|------------------------------|
| `terraform plan` con *explicit deny* | La cuenta de AWS es un proyecto dentro de una organización con una SCP que solo permite EC2 en `us-east-2` | Todo el proyecto en `us-east-2` |
| No hay Windows Server para ARM64 | El anfitrión es un Mac con Apple Silicon | AD en una EC2 sin IP pública, alcanzable por la VPN (ADR-0004) |
| El arranque del AD se quedaba en la etapa 1 | `Restart-Computer` cortaba al agente y EC2Launch v2 ignora `<persist>` | `exit 3010` y formato YAML con `frequency: always` |
| Windows Server 2025 rechazaba el *bind* simple | Exige firma LDAP | AD CS y LDAPS verificado contra la raíz `PAAS-AD-CA` |
| Relay abierto y un rebote que salió a Internet | `PERMIT_DOCKER=connected-networks` y el puerto 25 de salida abierto en la red de Angie | `PERMIT_DOCKER: none` y `default_transport = error` |
| Suplantación por el puerto 25 | `SPOOF_PROTECTION` solo cubre a usuarios autenticados | Regla que rechaza remitentes de `paas.internal` sin autenticar |
| El sincronizador habría borrado todo si una búsqueda fallaba | `ldap3` no lanza excepciones por defecto | `buscar()` falla si el resultado no es `success` |
| Choque de rutas con la VPC | Docker creaba redes en `172.17–172.31` | Redes de Docker en `10.210.0.0/16` |
| VMs sin DNS al cambiar el Mac de red | El NAT de VirtualBox entrega los DNS del momento del arranque | DNS fijo en el reenviador `10.0.2.3` |
| `nfsd` y Samba no arrancaban en las jails | UDP falla en la jail VNET y una jail no puede montar `fdescfs` | NFS solo por TCP y `fdescfs` montado desde el anfitrión |
| Perfiles VPN rechazados (`tls-crypt unwrap error`) | Cada `terraform apply` crea una PKI nueva | Reinstalar los `.ovpn` después de cada `apply` (ensayo general, paso 3.1) |
| Error de sintaxis que bloqueaba todo el correo | `inline:{ clave = valor }` sin llaves internas en Postfix | `inline:{ { clave = valor } }`, detectado al probar Schleuder antes de desplegar |
| Tres VMs `aborted` | Caída de `VBoxHeadless` en CoreAudio al cambiar la salida de audio del Mac | Audio apagado en todas las VMs |

## Limitaciones

- **Roundcube se sirve por HTTP** (puerto 8082): la contraseña del usuario viaja sin cifrar entre el navegador y `docker01`, dentro de la red host-only. La conexión de Roundcube con IMAP y SMTP sí usa TLS verificado.
- **Las contraseñas no se sincronizan** del AD a OpenLDAP: el AD nunca entrega sus hashes por LDAP. Los usuarios existen en OpenLDAP sin contraseña.
- **El dominio depende de la EC2:** con la EC2 apagada `examenpaas.tech` no resuelve, y `ns1` y `ns2` apuntan a la misma IP (no hay un segundo servidor independiente).
- **Cada encendido de AWS** genera una PKI de la VPN y una CA del AD nuevas: hay que reinstalar los `.ovpn` en `web01` y `docker01` y repetir `--obtener-ca`. El AD tarda ~25 min en instalarse.
- **Enigma guarda las llaves privadas en el servidor** de Roundcube (protegidas con la frase de paso); en un uso real se usaría un cliente local.
- **FTP sin TLS:** la clave de `ftpuser` viaja en claro por la LAN.
- **Let's Encrypt** permite 5 certificados por semana para el mismo nombre: no se pueden hacer encendidos ilimitados de prueba.
- Todo corre en una sola máquina física: si el Mac anfitrión falla, cae la LAN completa.

## Reporte de commits

<!-- commits:inicio -->

Generado el 2026-12-06 desde `origin/main` (6722a13). Las identidades de cada integrante (terminal y GitHub web) se unen con `.mailmap`; las líneas no cuentan los commits de merge.

### Resumen por integrante

| Integrante | Commits propios | Líneas agregadas | Líneas quitadas | Merges |
|---|---:|---:|---:|---:|
| Alejandro Quesada | 40 | 3566 | 610 | 10 |
| Angie Esquivel | 33 | 5615 | 299 | 22 |

### Pull requests integrados

Salvo los dos commits iniciales del repositorio (2026-11-24), todo entró a la rama principal por un PR revisado por el otro integrante. La columna de merges del resumen incluye además los merges de `main` en una rama para resolver conflictos.

| PR | Fecha | Integrado por | Rama |
|----:|----------|-------------|-----------------------------|
| #1 | 2026-11-26 | Angie Esquivel | `feat/f0-kickoff-anfitriona` |
| #2 | 2026-11-26 | Angie Esquivel | `feat/f2-vpn-iac` |
| #3 | 2026-11-26 | Alejandro Quesada | `docs/f0-bitacora-a` |
| #4 | 2026-11-26 | Alejandro Quesada | `feat/f2-vpn-tun` |
| #5 | 2026-11-27 | Angie Esquivel | `docs/f0-respuestas-profesor` |
| #6 | 2026-11-27 | Angie Esquivel | `feat/f1-ca-nativo` |
| #7 | 2026-11-27 | Angie Esquivel | `feat/f3-archivos` |
| #8 | 2026-11-27 | Angie Esquivel | `feat/f4-k8s` |
| #9 | 2026-11-27 | Angie Esquivel | `docs/f7-red-defensa` |
| #10 | 2026-11-30 | Alejandro Quesada | `docs/f0-adr-0003-actualizacion` |
| #11 | 2026-11-30 | Alejandro Quesada | `feat/f3-dns-bind9` |
| #12 | 2026-11-30 | Alejandro Quesada | `feat/f3-email` |
| #13 | 2026-11-30 | Angie Esquivel | `feat/f3-ldap-ad` |
| #14 | 2026-11-30 | Angie Esquivel | `fix/f0-dns-nat-vms` |
| #15 | 2026-11-30 | Angie Esquivel | `docs/f3-bitacora-b` |
| #16 | 2026-12-01 | Angie Esquivel | `feat/f3-fileserver-freebsd` |
| #17 | 2026-12-02 | Angie Esquivel | `feat/f6-dhcp` |
| #18 | 2026-12-02 | Angie Esquivel | `docs/router-dns-rebind` |
| #19 | 2026-12-02 | Angie Esquivel | `docs/backlog-b-fileserver` |
| #20 | 2026-12-02 | Angie Esquivel | `feat/f7-chequeo-defensa` |
| #21 | 2026-12-04 | Alejandro Quesada | `feat/f5-acceso-publico` |
| #22 | 2026-12-04 | Alejandro Quesada | `feat/f6-schleuder` |
| #23 | 2026-12-06 | Angie Esquivel | `docs/f7-ensayo-general` |
| #24 | 2026-12-06 | Alejandro Quesada | `fix/f5-revision-b` |

### Historial (sin merges)

| Fecha | Integrante | Commit | Mensaje |
|----------|-------------|-------|------------------------------------------------------|
| 2026-12-06 | Angie Esquivel | `6565083` | fix(f5): observaciones de B en #21 y #22 |
| 2026-12-04 | Alejandro Quesada | `50947a0` | docs(demo): ensayo general de la defensa y estado del proyecto en Fase 7 |
| 2026-12-02 | Angie Esquivel | `d372cd2` | feat(schleuder): en compose.sh todos, serial de la zona y comandos de la demo |
| 2026-12-02 | Angie Esquivel | `4437493` | docs(demo): comandos de A en el guion y chequeo del AD y del BIND público |
| 2026-12-02 | Angie Esquivel | `3e2fdb7` | fix(dns): permitir las redes de Docker 10.210.0.0/16 en el BIND interno |
| 2026-12-02 | Alejandro Quesada | `24b7544` | feat(demo): chequeo previo a la defensa y guion con las seis VMs (F7) |
| 2026-12-02 | Alejandro Quesada | `f89bfa8` | docs(division): backlog de B con el FileServer en FreeBSD y tareas de la F7 |
| 2026-12-02 | Alejandro Quesada | `8a0e935` | docs(bitacora): horas de B del 2026-12-02 (router DD-WRT y DNS del TEC) |
| 2026-12-02 | Alejandro Quesada | `05a4138` | docs(red): router DD-WRT sin No DNS Rebind para que resuelvan los sitios del TEC |
| 2026-12-01 | Angie Esquivel | `747b262` | feat(schleuder): lista de correo cifrada sobre el email (extra f6) |
| 2026-12-01 | Angie Esquivel | `41ed846` | fix(ad): huella de la raíz desde el almacén de certificados y pruebas conjuntas |
| 2026-12-01 | Alejandro Quesada | `84c1c9f` | docs(dhcp): cliente-dhcp renombrado; el nombre nuevo se ve en el DORA al reiniciar |
| 2026-12-01 | Alejandro Quesada | `1e7343b` | docs(bitacora): sesión de pruebas conjunta (A y B) y extra DHCP de B |
| 2026-12-01 | Alejandro Quesada | `5339583` | feat(dhcp): DHCPD en la red interna wan-dhcp (07-dhcp) con VM cliente (F6) |
| 2026-12-01 | Alejandro Quesada | `b2da3e3` | refactor(docker): FTP y SMB en Docker pasan a respaldo (90-respaldo-ftp, 90-respaldo-smb) |
| 2026-12-01 | Alejandro Quesada | `47b28bc` | docs(bitacora): horas de B del 2026-12-01 (FileServer en FreeBSD) |
| 2026-12-01 | Alejandro Quesada | `6053ddb` | feat(dns): ftp, smb, nfs y files01 apuntan a las jails de files01 |
| 2026-12-01 | Alejandro Quesada | `0fdca51` | feat(freebsd): FileServer con FTP, SMB y NFS en jails de files01 (F3) |
| 2026-11-30 | Angie Esquivel | `78cfcc1` | feat(proxy): nginx en la ec2 con let's encrypt hacia web01 por el túnel |
| 2026-11-30 | Alejandro Quesada | `8fe1422` | docs(bitacora): horas de B del 2026-11-30 (revisión del PR #13) |
| 2026-11-30 | Alejandro Quesada | `e2ab25b` | docs(ldap): pruebas en docker01 y correcciones de la revisión de B |
| 2026-11-30 | Alejandro Quesada | `e9bd2a7` | fix(tf): contraseñas del AD en variables dentro del script de arranque |
| 2026-11-30 | Alejandro Quesada | `357e609` | feat(docker): subredes de Compose en 10.210.0.0/16 |
| 2026-11-30 | Alejandro Quesada | `7479e1b` | fix(ldap): el sincronizador no borra todo si una búsqueda falla |
| 2026-11-30 | Alejandro Quesada | `841fa87` | fix(docker): desplegar.sh protege solo ~/paas y conserva los permisos del repo |
| 2026-11-30 | Alejandro Quesada | `369b9dd` | docs(bitacora): horas de B del 2026-11-30 (revisión del PR #12 y DNS de las VMs) |
| 2026-11-30 | Alejandro Quesada | `773891d` | fix(vm): DNS de las VMs fijo en el reenviador del NAT de VirtualBox |
| 2026-11-30 | Alejandro Quesada | `9b8ffb1` | docs(email): pruebas en docker01 con la CA real y correcciones de la revisión |
| 2026-11-30 | Alejandro Quesada | `fcac5ea` | fix(docker): permisos que Roundcube pueda leer y chmod solo sobre archivos propios |
| 2026-11-30 | Alejandro Quesada | `70eded6` | fix(email): rechazar remitentes de paas.internal sin autenticar en el puerto 25 |
| 2026-11-30 | Alejandro Quesada | `1f19ac3` | fix(ca): elegir OpenSSL en vez de LibreSSL también en preparar-tls.sh |
| 2026-11-30 | Alejandro Quesada | `2550b24` | feat(ca): certificado de mail.paas.internal firmado por la CA real |
| 2026-11-28 | Angie Esquivel | `7eccd1a` | feat(dns): ip pública fija aparte y bind9 autoritativo de examenpaas.tech en la ec2 |
| 2026-11-28 | Angie Esquivel | `657548d` | docs(bitacora): registro de horas F3 del 2026-11-28 (email y ldap con ad) |
| 2026-11-28 | Angie Esquivel | `b2727ec` | docs(ldap): diseño y prueba real de la sincronización con AD (adr-0004 y §4) |
| 2026-11-28 | Angie Esquivel | `25060d6` | feat(ldap): sincronizador por ldaps verificado contra la raíz del AD |
| 2026-11-28 | Angie Esquivel | `44b7c65` | fix(tf): arranque del AD con formato yaml de ec2launch v2 y etapa de AD CS |
| 2026-11-28 | Angie Esquivel | `e968f51` | docs(ldap): adr-0004, active directory en ec2 y sincronización con openldap |
| 2026-11-28 | Angie Esquivel | `38398e4` | feat(ldap): openldap, phpldapadmin y sincronizador ad -> openldap |
| 2026-11-28 | Angie Esquivel | `6759216` | feat(vpn): cliente docker01 con ip fija y ruta solo hacia la vpc del ad |
| 2026-11-28 | Angie Esquivel | `baa6139` | feat(tf): windows domain controller en ec2 (opcional con crear_ad) |
| 2026-11-28 | Angie Esquivel | `01ff3f0` | fix(email): cerrar el relay abierto y no entregar fuera de paas.internal |
| 2026-11-28 | Angie Esquivel | `b89f359` | docs(email): diseño y pruebas del correo en Docker local; contrato del certificado con B |
| 2026-11-28 | Angie Esquivel | `079912e` | feat(email): docker-mailserver 16.0.1 y roundcube 1.6.22 con TLS de nuestra CA |
| 2026-11-28 | Angie Esquivel | `ad63275` | feat(dns): BIND9 arm64 con zonas de paas.internal (F3, parte de A) |
| 2026-11-27 | Angie Esquivel | `9b4f822` | docs(docs): actualizar ADR-0003 con FileServer en FreeBSD y sincronización con AD |
| 2026-11-27 | Alejandro Quesada | `444400f` | docs(bitacora): horas de B del 2026-11-27 (F7) |
| 2026-11-27 | Alejandro Quesada | `cf81b1c` | docs(demo): red de la defensa con el Linksys E1200 V2 (DD-WRT) y pruebas en el TEC |
| 2026-11-27 | Alejandro Quesada | `06bc07a` | docs(bitacora): horas de B del 2026-11-27 (F4) |
| 2026-11-27 | Alejandro Quesada | `0096119` | feat(k8s): WordPress en k3s con la base de datos de db01 (F4) |
| 2026-11-27 | Alejandro Quesada | `68e37ce` | docs(bitacora): horas de B del 2026-11-27 (F3) |
| 2026-11-27 | Alejandro Quesada | `1bf30c1` | feat(docker): OwnCloud, FTP y SMB en docker01 (F3, parte de B) |
| 2026-11-27 | Alejandro Quesada | `22986c2` | docs(bitacora): horas de B del 2026-11-27 (F0 y F1) |
| 2026-11-27 | Alejandro Quesada | `5d1d41f` | feat(nativo): CA propia, MySQL en db01 y WordPress en web01 (F1) |
| 2026-11-27 | Alejandro Quesada | `3f8f488` | docs: respuestas del profesor y alcance de servicios (ADR-0003) |
| 2026-11-26 | Angie Esquivel | `7e5800e` | docs(bitacora): registro de horas F2 del 2026-11-26 |
| 2026-11-26 | Angie Esquivel | `8b4cde7` | docs(vpn): resultados de la prueba real de la F2 y limitación de TAP en macOS |
| 2026-11-26 | Angie Esquivel | `698d841` | feat(vpn): instancia TUN en TCP 1195 para el teléfono |
| 2026-11-26 | Angie Esquivel | `1b1cdb5` | docs(vpn): respuesta del profesor sobre TAP en el teléfono |
| 2026-11-26 | Angie Esquivel | `fbab446` | docs(bitacora): registro de horas F0 del 2026-11-26 |
| 2026-11-26 | Angie Esquivel | `e95af1a` | fix(tf): región us-east-2 y lock de proveedores |
| 2026-11-26 | Angie Esquivel | `b0fa39f` | fix(infra): makefile con tabuladores, compatible con make 3.81 de macos |
| 2026-11-26 | Angie Esquivel | `b03c246` | feat(vpn): rol openvpn con pki easy-rsa, tcp/tap, nat y clientes .ovpn |
| 2026-11-26 | Angie Esquivel | `b432cf7` | feat(tf): key pair, security group, ec2, ip elástica e inventario de ansible |
| 2026-11-26 | Angie Esquivel | `f131949` | chore(infra): gitignore de secretos y hooks de pre-commit |
| 2026-11-25 | Alejandro Quesada | `2f3f5fe` | docs(bitacora): horas de B del 2026-11-25 y nombres completos |
| 2026-11-25 | Alejandro Quesada | `9ae0a95` | fix(infra): NIC NAT de los clones por nombre, no por MAC |
| 2026-11-25 | Alejandro Quesada | `b28f159` | feat(infra): anfitriona Mac con VMs Ubuntu 26.04 ARM64 (ADR-0002) |
| 2026-11-25 | Alejandro Quesada | `0a5caf0` | docs: roles, dominio examenpaas.tech e introducción (kick-off) |
| 2026-11-25 | Alejandro Quesada | `0c03624` | fix(infra): Makefile compatible con make 3.81 de macOS |
| 2026-11-25 | Alejandro Quesada | `9d02076` | chore(infra): gitignore, pre-commit con gitleaks y plantillas de GitHub |
| 2026-11-24 | Angie Esquivel | `1d46e23` | Initial structure |
| 2026-11-24 | Angie Esquivel | `73590bb` | Initial commit |

<!-- commits:fin -->

## Calificación según la rúbrica (0 a 10)

| Rubro | Peso | Nota (0–10) | Comentario |
|--------------------|-----:|-----:|------------------------------------------|
| DataBase, WebServer y CMS sin contenedores | 20 % | 10 | Base y web en servidores distintos, sin contenedores; HTTP y HTTPS con la CA propia |
| VPN con IaC | 20 % | 10 | TCP y TAP con Terraform + Ansible; ruteo por AWS probado desde laptop y teléfono |
| CMS con Kubernetes | 10 % | 10 | El mismo WordPress en k3s, con escalado y autorrecuperación |
| Acceso público al CMS con nombre de dominio (DNS) | 10 % | 10 | Dominio propio delegado a nuestro BIND, HTTPS con Let's Encrypt, probado desde Internet |
| 6 servicios con Docker Compose | 30 % | 10 | Seis servicios del enunciado en Docker, cada uno con su prueba de demo |
| Documentación | 10 % | 10 | Las 9 secciones, decisiones (ADR), diagrama, bitácoras y reporte de commits |
| Extra (máx. 2 servicios) | 10 % | 10 | FileServer en FreeBSD con jails y Windows Domain Controller (y DHCP y Schleuder, según cómo se cuenten) |

## Autoevaluación (1 a 5)

Escala: [1] Muy malo · [2] Malo · [3] Regular · [4] Bueno · [5] Muy bueno

| Rubro | Angie Esquivel | Alejandro Quesada |
|---|:-:|:-:|
| Aprendizaje de servicios | 5 | 5 |
| Aprendizaje de IaC | 5 | 5 |
| Aprendizaje de PaaS | 5 | 5 |

# Lecciones aprendidas

Para quien lleve el curso en el futuro:

1. **Probar antes de desplegar, siempre.** Un error de sintaxis en `postfix-main.cf` bloqueaba todo el correo, no solo el servicio nuevo. Lo detectamos porque cada cambio se probaba primero en un entorno aparte (Docker en el Mac) con la misma configuración.
2. **El plan de direcciones se diseña al inicio.** Dos redes que se enrutan entre sí no pueden solaparse: el rango por defecto de Docker (`172.17–172.31`) chocó con la VPC de AWS (`172.31.0.0/16`). Una tabla de redes en las convenciones del proyecto evita horas de depuración.
3. **No desactivar una protección para que algo funcione.** Windows Server 2025 rechazó el *bind* simple de LDAP; desactivar la firma era lo rápido, pero instalar AD CS y usar LDAPS verificado era lo correcto, y costó solo una etapa más.
4. **Leer los mensajes de error completos.** `tls-crypt unwrap error` decía exactamente que el perfil no correspondía al servidor; `451 Temporary lookup failure` apuntaba a un mapa de Postfix mal escrito.
5. **La infraestructura como código se paga sola.** Crear y destruir la EC2 en cada prueba costó centavos y nunca dejó recursos olvidados; reconstruir a mano habría sido lento y propenso a errores. Pero hay que planear lo que no debe cambiar entre `apply` (la IP del dominio vive en un estado de Terraform aparte).
6. **Los cambios de DNS son lentos: se hacen temprano.** La delegación del dominio tardó más de una hora en publicarse en el registro `.tech`, y en general puede tardar hasta 48 h.
7. **Revisión cruzada por pull request.** El otro integrante encontró problemas reales que el autor no vio (suplantación por el puerto 25, borrado masivo en el sincronizador, contraseñas en el log, permisos). Además, ambos terminan entendiendo el trabajo del otro para la defensa.
8. **Documentar el mismo día.** Las bitácoras, los ADR y las pruebas escritas al momento hicieron que esta documentación fuera un resumen, no una reconstrucción de memoria.
9. **Conocer la plataforma:** Apple Silicon limita las imágenes y los sistemas operativos disponibles (sin Windows Server ARM64, imágenes sin arm64), y macOS no tiene interfaces TAP. Verificarlo con un *spike* corto antes de comprometerse ahorra días.

<!-- Angie y Alejandro · Dirigidas a un estudiante que lleve el curso en el futuro. -->

# Bibliografía

[1] OpenVPN Inc., "Reference manual for OpenVPN 2.6." [En línea]. Disponible: https://openvpn.net/community-resources/reference-manual-for-openvpn-2-6/

[2] HashiCorp, "AWS Provider — Terraform Registry." [En línea]. Disponible: https://registry.terraform.io/providers/hashicorp/aws/latest/docs

[3] Red Hat, "Ansible Documentation." [En línea]. Disponible: https://docs.ansible.com/

[4] Amazon Web Services, "Amazon EC2 User Guide" y "EC2Launch v2." [En línea]. Disponible: https://docs.aws.amazon.com/ec2/

[5] Internet Systems Consortium, "BIND 9 Administrator Reference Manual." [En línea]. Disponible: https://bind9.readthedocs.io/

[6] W. Venema, "Postfix Documentation" y "Postfix Postscreen Howto." [En línea]. Disponible: https://www.postfix.org/documentation.html

[7] docker-mailserver, "docker-mailserver Documentation." [En línea]. Disponible: https://docker-mailserver.github.io/docker-mailserver/latest/

[8] Roundcube, "roundcubemail-docker." [En línea]. Disponible: https://github.com/roundcube/roundcubemail-docker

[9] Schleuder, "Schleuder Documentation." [En línea]. Disponible: https://schleuder.org/schleuder/docs/

[10] Let's Encrypt, "Challenge Types" y "Rate Limits." [En línea]. Disponible: https://letsencrypt.org/docs/

[11] Microsoft, "Active Directory Domain Services" y "LDAP signing." [En línea]. Disponible: https://learn.microsoft.com/windows-server/identity/ad-ds/

[12] G. Leroy, "ldap3 Documentation." [En línea]. Disponible: https://ldap3.readthedocs.io/

[13] The FreeBSD Project, "FreeBSD Handbook — Jails and Containers." [En línea]. Disponible: https://docs.freebsd.org/en/books/handbook/jails/

[14] SUSE / Rancher, "K3s Documentation." [En línea]. Disponible: https://docs.k3s.io/

[15] Docker Inc., "Docker Compose Documentation." [En línea]. Disponible: https://docs.docker.com/compose/

[16] Oracle, "Oracle VirtualBox User Guide." [En línea]. Disponible: https://www.virtualbox.org/manual/

[17] OpenSSL Project, "OpenSSL Documentation." [En línea]. Disponible: https://docs.openssl.org/

[18] WordPress.org, "Advanced Administration Handbook." [En línea]. Disponible: https://developer.wordpress.org/advanced-administration/

[19] Y. Rekhter *et al.*, "Address Allocation for Private Internets," RFC 1918, IETF, 1996.

[20] P. Mockapetris, "Domain Names — Implementation and Specification," RFC 1035, IETF, 1987.

[21] J. Klensin, "Simple Mail Transfer Protocol," RFC 5321, IETF, 2008.

[22] P. Wouters *et al.*, "OpenPGP," RFC 9580, IETF, 2024.

[23] E. Rescorla, "The Transport Layer Security (TLS) Protocol Version 1.3," RFC 8446, IETF, 2018.

[24] J. Sermersheim, "Lightweight Directory Access Protocol (LDAP): The Protocol," RFC 4511, IETF, 2006.

<!-- Angie y Alejandro · Agregar fuentes conforme se usan (no al final). Formato APA o IEEE, consistente. -->

# Documentación del código fuente

<!-- Angie y Alejandro · Indicar dónde y cómo está documentado el código. -->

El código está comentado en su origen:

| Componente | Ubicación | Convención |
|---|---|---|
| Terraform | `terraform/*.tf` | Encabezado por archivo y comentario por recurso |
| Ansible | `ansible/roles/*/tasks/main.yml` | `name:` descriptivo en cada tarea y comentarios en las decisiones |
| Docker Compose | `docker/*/docker-compose.yml` | Encabezado con responsable y prueba de demo |
| Kubernetes | `k8s/manifests/*.yaml` | Encabezado por manifest |
| CA | `ca/scripts/ca.sh`, `ca/*.cnf` | Comentario por paso |
| Scripts | `scripts/**` | Uso y propósito en el encabezado |
