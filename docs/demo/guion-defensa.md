# Guion de la defensa (20 min)

**Orden: lo de más peso primero.** Si el tiempo se acaba, lo que falte es lo que menos vale.

## Antes de entrar (T−60 min)

- [ ] Las seis VMs encendidas (`db01`, `web01`, `docker01`, `k8s01`, `files01` y `cliente-dhcp`) y `bash docs/demo/chequeo-previo.sh --arrancar` sin ❌ (ver [Chequeo previo](#chequeo-previo)).
- [ ] Snapshot `pre-defensa` en las seis VMs, tomado **después** del chequeo (sin `--live`, que falla con `NS_ERROR_FAILURE`).
- [ ] Audio apagado en todas las VMs (el chequeo lo revisa): al conectar el proyector cambia la salida de audio del Mac y VirtualBox 7.2 tumba las VMs que tengan audio.
- [ ] El navegador del Mac resuelve `*.paas.internal` (el chequeo avisa si falta alguno).
- [ ] `wordpress` de Kubernetes en 1 réplica, para que el escalado se vea.
- [ ] `terraform apply` hecho, playbook aplicado y `cms.examenpaas.tech` respondiendo desde datos móviles.
- [ ] CA importada en el navegador de la demo. Teléfono con el perfil VPN cargado.
- [ ] Este archivo abierto, con los comandos listos para copiar y pegar.
- [ ] Plan B de red: hotspot propio y OpenVPN en TCP 443.

## Chequeo previo

[`chequeo-previo.sh`](chequeo-previo.sh) se corre en el Mac, desde la raíz del repo. Solo lee: no cambia nada en las VMs. Revisa VirtualBox, la red del Mac, el DNS, cada rubro y el extra DHCP, y termina con un resumen de ❌, ⚠️ y ⏭️.

```bash
bash docs/demo/chequeo-previo.sh --arrancar      # enciende las VMs apagadas o abortadas y revisa todo
bash docs/demo/chequeo-previo.sh --sin-ec2       # ensayos con la EC2 apagada: omite VPN, dominio público y sincronización del AD
bash docs/demo/chequeo-previo.sh --montajes      # además monta FTP, SMB y NFS desde web01 (pide sudo y las claves)
```

Sin `--sin-ec2`, la VPN y `cms.examenpaas.tech` cuentan como ❌: el día de la defensa tienen que estar arriba.

Para que el navegador del Mac abra los nombres de la LAN sin depender de `/etc/hosts`, macOS puede preguntarle al BIND de `docker01` solo por `paas.internal` (una vez, con sudo):

```bash
sudo mkdir -p /etc/resolver && echo 'nameserver 10.10.10.30' | sudo tee /etc/resolver/paas.internal
```

Las entradas de `/etc/hosts` siguen teniendo prioridad, así que `web01`, `www` y `cms-k8s` funcionan aunque `docker01` esté apagada.

## Tiempos

| Min | Rubro | Peso | Presenta | Prueba |
|---|---|---:|---|---|
| 0–1 | Diagrama y arquitectura | — | A | `docs/img/red.png` |
| 1–7 | 6 servicios Docker Compose | 30 % | A (3) · B (3) | Ver la tabla de abajo |
| 7–11 | DB + Web + CMS nativo + CA | 20 % | B | HTTP, HTTPS con candado, `mysql` remoto, web01 sin MySQL |
| 11–15 | VPN con IaC | 20 % | A | `terraform plan`, playbook, `curl ifconfig.me` = IP de AWS, teléfono |
| 15–17 | CMS en Kubernetes | 10 % | B | `kubectl get all`, `scale`, borrar un pod |
| 17–19 | Acceso público con dominio | 10 % | A | `cms.examenpaas.tech` desde el teléfono con datos móviles |
| 19–20 | Extras (servicios del enunciado, ADR-0003) | +10 % | A · B | Schleuder: correo cifrado re-cifrado a la lista · DHCP: VM en `wan-dhcp` recibe IP |

> En los ensayos se **invierten los roles** (A presenta lo de B y viceversa), porque el profesor puede preguntarle a cualquiera.

## Comandos

### Docker (docker01)

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'   # en docker01: 6 servicios + auxiliares

# 1 DNS (BIND9): zona directa, inversa y MX
dig @10.10.10.30 web01.paas.internal +short                   # 10.10.10.20
dig @10.10.10.30 -x 10.10.10.52 +short                        # smb.paas.internal. (PTR)
dig @10.10.10.30 paas.internal MX +short                      # 10 mail.paas.internal.
dig @10.10.10.30 paas.internal AXFR | tail -1                 # "Transfer failed": allow-transfer none

# 2 LDAP sincronizado con el AD (EC2 encendida y VPN de docker01 arriba)
ldapsearch -x -H ldap://10.10.10.30 -b dc=paas,dc=internal | tail -1   # sin usuario: no hay lectura anónima
ldapsearch -x -H ldap://10.10.10.30 -D cn=admin,dc=paas,dc=internal -W -b ou=usuarios,dc=paas,dc=internal uid sn employeeType
ssh zekken@10.10.10.30 'docker logs -f --since 5m ldap_sincronizador'   # crear/cambiar/deshabilitar en el AD → alta/cambio/baja
#   AD por escritorio remoto: ssh -L 3389:172.31.0.50:3389 zekken@10.10.10.30 → Windows App a localhost, PAAS\Administrator

# 3 Email: enviar usuario1 → usuario2 en http://webmail.paas.internal:8082 (TLS de nuestra CA)
openssl s_client -connect 10.10.10.30:993 -servername mail.paas.internal -CAfile ca/certs/ca.crt </dev/null 2>/dev/null | grep 'Verify return'
# 4 OwnCloud: login y subir un archivo en http://cloud.paas.internal:8080 (o http://10.10.10.30:8080)
curl -s http://10.10.10.30:8080/status.php                     # "installed":true, versión

# Schleuder (lista cifrada, 08-schleuder): usuario1 y usuario2 con su llave en Roundcube (Configuración → PGP Keys)
ssh zekken@10.10.10.30 'cd ~/paas/docker && bash 08-schleuder/lista.sh ver cifrada'   # miembros y huellas
#   Roundcube: usuario1 escribe a cifrada@listas.paas.internal, cifrado y firmado (Enigma)
#   usuario2 recibe SU copia cifrada: la descifra en Roundcube y ve "Good signature from usuario1"
ssh zekken@10.10.10.30 "docker exec mailserver sh -c 'grep -l \"BEGIN PGP MESSAGE\" /var/mail/paas.internal/usuario2/*/* | tail -1'"   # en el disco: solo cifrado
ssh zekken@10.10.10.30 'docker logs --since 5m mailserver 2>&1 | grep relay=schleuder'   # el MX pasó la lista a Schleuder
```

### FileServer en FreeBSD (B)

```bash
ssh zekken@10.10.10.50 'freebsd-version; jls'                   # FreeBSD 15.1, jails ftp .51, smb .52 y nfs (VNET)
ssh -t zekken@10.10.10.20 'sudo bash ~/paas/docker/probar-montajes.sh todos'
#   FTP (rclone mount), SMB (cifs, SMB 3.1.1) y NFS (nfs4) en /mnt/{ftp,smb,nfs}: escribe y lee un archivo en cada uno
ssh zekken@10.10.10.20 'mount | grep /mnt/'                    # los tres montajes, con su tipo
```

### Nativo (B)

```bash
# Navegador: http://web01.paas.internal (sin cifrado, sin redirección) y https://web01.paas.internal (candado)
curl -sI http://web01.paas.internal | head -1
curl -sI --cacert ca/certs/ca.crt https://web01.paas.internal | head -1
openssl s_client -connect 10.10.10.20:443 -servername web01.paas.internal </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -subject -ext subjectAltName      # emisor: nuestra CA; SAN con los nombres
# web01 no tiene base de datos: usa la de db01
ssh zekken@10.10.10.20 'systemctl status mysql'                 # Unit mysql.service could not be found
ssh -t zekken@10.10.10.20 "mysql -h 10.10.10.10 -u wp -p -e 'SHOW DATABASES;'"   # pide la clave de wp
# db01 escucha solo en la LAN y solo deja entrar a web01 y k8s01
ssh zekken@10.10.10.10 "ss -tln 'sport = :3306'"                # Local Address 10.10.10.10:3306 (no 0.0.0.0:3306)
ssh -t zekken@10.10.10.10 'sudo ufw status numbered'
nc -z -G 3 10.10.10.10 3306 || echo 'bloqueado desde el Mac'     # el Mac (10.10.10.1) no entra
```

### VPN con IaC (A)

```bash
# TODO(A)
```

### Kubernetes (B)

En `k8s01` (`ssh zekken@10.10.10.40`), con la sesión interactiva que carga `KUBECONFIG`:

```bash
kubectl -n cms scale deploy/wordpress --replicas=1               # antes de empezar
kubectl -n cms get all,pvc,ingress,endpointslice
kubectl -n cms scale deploy/wordpress --replicas=3 && kubectl -n cms get pods -w      # ~12 s
kubectl -n cms delete pod -l app=wordpress --wait=false && kubectl -n cms get pods -w  # se recrean solos
kubectl -n cms exec deploy/wordpress -- getent hosts mysql       # IP del Service "mysql" (sin selector)
kubectl -n cms get endpointslice                                 # ...cuyo endpoint es db01 (10.10.10.10:3306)
curl -I http://cms-k8s.paas.internal                             # desde el Mac
```

### DHCP en `wan-dhcp` (extra, B)

```bash
# Terminal 1: el log del servidor
ssh zekken@10.10.10.30 'docker logs -f --since 1m dhcpd 2>&1 | grep --line-buffered DHCP'
# Terminal 2: reiniciar el cliente para ver el DORA completo (DISCOVER → OFFER → REQUEST → ACK)
VBoxManage controlvm cliente-dhcp acpipowerbutton; sleep 15; VBoxManage startvm cliente-dhcp --type headless
# Lo que recibió el cliente (no tiene otra red: si tiene IP, es de este DHCP)
ssh -J zekken@10.10.10.30 zekken@10.10.20.100 'ip -4 -br addr; ip route; resolvectl query web01.paas.internal'
```

### Acceso público (A)

```bash
# TODO(A)
```

## Si algo falla durante la demo

| Síntoma | Causa probable | Qué hacer |
|---|---|---|
| Una VM aparece `aborted` en VirtualBox | Se cayó el proceso de la VM (2026-12-02: audio, al cambiar la salida del Mac) | `VBoxManage startvm <vm> --type headless`; si se repite, restaurar `pre-defensa` y revisar que el audio esté apagado |
| `web01.paas.internal` no abre en el navegador | El Mac sale por el Wi-Fi del TEC, o se perdió `lan-paas` | `route -n get default` debe mostrar `192.168.50.1`; `ifconfig \| grep 10.10.10.1` |
| `cloud.paas.internal` no resuelve | El Mac no consulta el BIND | Usar `http://10.10.10.30:8080` o configurar `/etc/resolver/paas.internal` |
| WordPress: "Error establishing a database connection" | `db01` apagada o MySQL caído | `ssh zekken@10.10.10.10 systemctl is-active mysql` |
| `kubectl` pide permisos sobre `/etc/rancher/k3s/k3s.yaml` | Sesión sin `KUBECONFIG` (por ejemplo, `ssh k8s01 kubectl …`) | Entrar con `ssh` interactivo, o `KUBECONFIG=~/.kube/config kubectl …` |
| Después de restaurar un snapshot, las VMs no resuelven nombres externos | Se perdió el ajuste de `dns-nat.sh` | Volver a correrlo (ver `convenciones.md`) |

## Registro de ensayos

| Fecha | Duración | Errores encontrados | Corregido |
|---|---|---|---|
