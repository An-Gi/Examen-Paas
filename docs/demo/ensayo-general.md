# Ensayo general: chequeo completo antes de la defensa

Este documento es la corrida **completa** del sistema, en el mismo orden que el día de la defensa: red, VMs, AWS, chequeo automático, pruebas manuales y ensayo cronometrado. Si todo pasa, se toman los snapshots `pre-defensa` y el sistema queda listo. Se hace **juntos**: A en su Mac (Terraform y Ansible) y B en el Mac anfitrión (VirtualBox).

- Chequeo automático: [`chequeo-previo.sh`](chequeo-previo.sh). Solo lee; no cambia nada en las VMs.
- Guion de 20 minutos y comandos de cada rubro: [`guion-defensa.md`](guion-defensa.md).
- Red del aula: [`red-defensa.md`](red-defensa.md).

**Duración:** unos 90 minutos. Lo que más tarda es el AD en la EC2, unos 25 minutos.

## 0. Requisitos (una sola vez)

| # | Qué | Quién | Cómo se comprueba |
|---|---|---|---|
| 0.1 | PRs #21 (acceso público) y #22 (Schleuder) fusionados en `main`, y `main` actualizado en los dos Mac | A + B | `git log --oneline -1` igual en ambos |
| 0.2 | Schleuder desplegado en `docker01`, con la lista `cifrada` y `usuario1`/`usuario2` suscritos | A | Pasos de despliegue del PR #22; `bash 08-schleuder/lista.sh ver cifrada` |
| 0.3 | Raíz de la CA en el llavero del Mac y en Firefox | B | El chequeo marca ✅ "Raíz de la CA de confianza" |
| 0.4 | `/etc/resolver/paas.internal` con `nameserver 10.10.10.30` | B | ✅ (hecho el 2026-12-03) |
| 0.5 | Teléfono con OpenVPN Connect y `telefono.ovpn` del último `make vpn` | A | El perfil importado conecta |
| 0.6 | Contraseñas en el gestor: `wp`, FTP, SMB, OwnCloud `admin`, `usuario1`/`usuario2` del correo, `admin` del LDAP, sudo de las VMs, router | A + B | Se abren sin buscarlas |
| 0.7 | La llave SSH se carga sola en el agente después de reiniciar el Mac | B | Ver el paso 2.1 |

## 1. Red (T−90)

1. Conectar el router a la toma de pared (WAN) y el Mac a **LAN 1** con el adaptador USB.
2. **Apagar el Wi-Fi del Mac.** El 2026-12-02 el Mac salía por wTEC aunque el adaptador estuviera primero en el orden de servicios.
3. Comprobar desde el Mac:

```bash
route -n get default | grep -E 'gateway|interface'   # gateway 192.168.50.1 · interface en7 (no en0)
ping -c2 192.168.50.1 && ping -c2 1.1.1.1
dig +short wordpress.org                              # resuelve: "No DNS Rebind" apagado a propósito
```

4. Teléfono conectado al Wi-Fi del router. Abrir `http://192.168.50.1` desde el teléfono para confirmar que el panel se abre por Wi-Fi (pendiente de [`red-defensa.md`](red-defensa.md)).

## 2. VMs y servicios de la LAN (T−85)

### 2.1 Llave SSH en el agente

Después de reiniciar el Mac, el agente queda vacío y todas las conexiones a las VMs fallan con `Permission denied (publickey)`. El chequeo lo reporta como ❌ en "1. SSH a las VMs". Cargarla una vez (pide la *passphrase*):

```bash
ssh-add --apple-use-keychain ~/.ssh/id_ed25519
```

Para no repetirlo después de cada reinicio, agregar en `~/.ssh/config` del Mac:

```text
Host 10.10.10.* 10.10.20.*
  User zekken
  IdentityFile ~/.ssh/id_ed25519
  AddKeysToAgent yes
  UseKeychain yes
```

### 2.2 Encender todo y primer chequeo (sin AWS)

```bash
bash docs/demo/chequeo-previo.sh --arrancar --sin-ec2
```

**Esperado:** `0 ❌`. Los ⚠️ aceptables en este punto son solo "sin snapshot `pre-defensa`". Cualquier ❌ se corrige antes de seguir: AWS cuesta dinero mientras corre.

Si una VM queda `aborted`, ver la tabla [Si algo falla](guion-defensa.md#si-algo-falla-durante-la-demo) del guion.

## 3. AWS (T−80, A)

En el Mac de A, desde la raíz del repo. La IP fija (`13.58.25.199`) ya existe (`make ip-fija`, una sola vez) y no se toca.

```bash
make tf-plan                    # lo que se va a crear: EC2, SG, asociación de la IP fija y el AD
make tf-apply                   # la EC2 tarda ~3 min; el AD sigue instalándose ~25 min
make vpn                        # PKI nueva y .ovpn nuevos en ansible/clientes-ovpn/
make dns-publico                # BIND autoritativo de examenpaas.tech
make proxy                      # Nginx + Let's Encrypt (pide el certificado solo si el nombre ya resuelve)
make vpn | grep -o 'changed=[0-9]*'   # idempotencia: changed=0
make tf-plan                    # idempotencia: "No changes"
```

### 3.1 Clientes VPN de `web01` y `docker01`

Cada `apply` genera una PKI nueva, así que los `.ovpn` anteriores dejan de servir. A le pasa a B `web01.ovpn` y `docker01.ovpn` por un canal seguro (no por Git ni por chat). B los instala desde el Mac anfitrión (sudo pide la clave de `zekken`):

```bash
for vm in web01:10.10.10.20 docker01:10.10.10.30; do
  n=${vm%%:*}; ip=${vm#*:}
  scp ~/Downloads/$n.ovpn zekken@$ip:/tmp/$n.ovpn
  ssh -t zekken@$ip "sudo install -m 600 -o root -g root /tmp/$n.ovpn /etc/openvpn/client/$n.conf && rm /tmp/$n.ovpn \
    && sudo systemctl enable --now openvpn-client@$n && sudo systemctl restart openvpn-client@$n"
done
rm ~/Downloads/web01.ovpn ~/Downloads/docker01.ovpn   # contienen llaves privadas
ssh zekken@10.10.10.20 'ip -4 -br addr show tap0; ping -c2 10.8.0.1'      # 10.8.0.20
ssh zekken@10.10.10.30 'ip route | grep 172.31; ping -c2 10.8.0.1'        # solo la VPC por el túnel
```

### 3.2 Raíz del AD en `docker01` (cuando el AD termine)

La raíz `PAAS-AD-CA` cambia en cada instalación del AD (ADR-0004):

```bash
ssh zekken@10.10.10.30 'cd ~/paas/docker && ./compose.sh 02-ldap run --rm -u root sincronizador --obtener-ca \
  && ./compose.sh 02-ldap up -d && sleep 20 && docker logs --tail 5 ldap_sincronizador'
```

Comparar la huella SHA-256 con la línea `Raíz PAAS-AD-CA SHA256` del log de arranque del AD.

## 4. Chequeo completo (T−45)

```bash
bash docs/demo/chequeo-previo.sh --montajes
```

**Esperado:** `0 ❌ · 0 ⏭️`. Ahora la sección 8 (VPN, AD por LDAPS, BIND público y `cms.examenpaas.tech`) también cuenta. `--montajes` pide sudo y las claves de FTP y SMB y deja montados `/mnt/ftp`, `/mnt/smb` y `/mnt/nfs` en `web01`.

## 5. Pruebas manuales (T−40)

Lo que el script no puede probar: el navegador, el teléfono, las contraseñas y el correo. Anotar ✅ o ❌ en cada una.

| # | Rubro | Prueba | Esperado | Quién |
|---|---|---|---|---|
| 5.1 | Nativo | Safari/Chrome y Firefox: `http://web01.paas.internal` y `https://web01.paas.internal` | WordPress en ambos; candado válido en HTTPS (emisor: Examen PaaS Root CA) | B |
| 5.2 | Nativo | `ssh -t zekken@10.10.10.20 "mysql -h 10.10.10.10 -u wp -p -e 'SHOW DATABASES;'"` | Lista `wordpress` | B |
| 5.3 | Nativo | `ssh -t zekken@10.10.10.10 'sudo ufw status numbered'` | 3306 solo desde `10.10.10.20` y `10.10.10.40` | B |
| 5.4 | Docker | Roundcube (`http://webmail.paas.internal:8082`): `usuario1` → `usuario2` | Llega a la bandeja de `usuario2` | A |
| 5.5 | Docker | Usuario nuevo en el AD (RDP) → aparece en OpenLDAP | `docker logs ldap_sincronizador` lo muestra; `ldapsearch` con `cn=admin` lo encuentra | A |
| 5.6 | Docker | OwnCloud (`http://cloud.paas.internal:8080`): entrar como `admin` y subir un archivo | El archivo aparece en la lista | B |
| 5.7 | FileServer | `ssh zekken@10.10.10.20 'mount \| grep /mnt/'` después del paso 4 | `fuse.rclone`, `cifs` (`vers=3.1.1`) y `nfs4` | B |
| 5.8 | Kubernetes | En `k8s01`: `scale --replicas=3`, después borrar los pods (comandos del guion) | 3 pods en ~12 s; se recrean solos; `cms-k8s.paas.internal` sigue respondiendo | B |
| 5.9 | VPN | Teléfono con **datos móviles** + `telefono.ovpn` → buscar "mi IP" | `13.58.25.199` | A |
| 5.10 | VPN | Teléfono en el **Wi-Fi del router** + `telefono.ovpn` | Conecta igual (pendiente de `red-defensa.md`) | A + B |
| 5.11 | VPN | Cliente TAP Linux con `laptop.ovpn` (comandos del guion) | `tap0` con `10.8.0.x`; `checkip.amazonaws.com` = `13.58.25.199` | A |
| 5.12 | Público | Teléfono con datos móviles: `https://cms.examenpaas.tech` y `/wp-admin` | Candado de Let's Encrypt; el inicio de sesión funciona | A |
| 5.13 | Público | Parar `openvpn-client@web01` → recargar → volver a arrancarlo | Página "no está disponible" (502) y después el sitio otra vez | A + B |
| 5.14 | Extra DHCP | Reiniciar `cliente-dhcp` con el log de `dhcpd` abierto (guion) | `DISCOVER → OFFER → REQUEST → ACK` en vivo | B |
| 5.15 | Extra Schleuder | `usuario1` escribe cifrado a `cifrada@listas.paas.internal` (Roundcube + Enigma) | `usuario2` lo recibe cifrado a **su** llave; en el buzón solo hay `BEGIN PGP MESSAGE` | A |
| 5.16 | Extra Schleuder | Recrear Roundcube (`./compose.sh 03-email up -d --force-recreate`) y volver a abrir Enigma | Las llaves de `usuario1` y `usuario2` siguen ahí (volumen `roundcube_enigma`) | A |

## 6. Ensayo cronometrado (T−25)

Correr el [guion](guion-defensa.md) completo con cronómetro, **con los roles invertidos** (A presenta lo de B y viceversa). Anotar el resultado en *Registro de ensayos* del guion: duración, errores y qué se corrigió.

Al terminar, dejar la demo en su estado inicial:

```bash
ssh zekken@10.10.10.40 'KUBECONFIG=~/.kube/config kubectl -n cms scale deploy/wordpress --replicas=1'
ssh -t zekken@10.10.10.20 'sudo umount /mnt/ftp /mnt/smb /mnt/nfs'
```

## 7. Luz verde

El sistema está listo cuando se cumplen **todas** estas condiciones:

- [ ] `chequeo-previo.sh` (sin `--sin-ec2`): `0 ❌ · 0 ⏭️`, y los únicos ⚠️ son los snapshots pendientes
- [ ] Las 16 pruebas manuales en ✅
- [ ] Guion completo en 20 minutos o menos, con los roles invertidos
- [ ] Cada uno respondió las *Preguntas probables* del README de las carpetas del otro

## 8. Snapshots `pre-defensa` (solo con luz verde)

Con las VMs encendidas y la demo en su estado inicial. Sin `--live`, que falla con `NS_ERROR_FAILURE`:

```bash
for vm in db01 web01 docker01 k8s01 files01 cliente-dhcp; do
  VBoxManage snapshot "$vm" take pre-defensa --description "Ensayo general OK $(date +%F)"
done
bash docs/demo/chequeo-previo.sh --sin-ec2 | tail -1   # ya sin el aviso de snapshots
```

Restaurar uno durante la defensa (unos 30 s):

```bash
VBoxManage controlvm <vm> poweroff; VBoxManage snapshot <vm> restore pre-defensa; VBoxManage startvm <vm> --type headless
```

Si se repite el ensayo con otro `terraform apply`, los `.ovpn` instalados en el snapshot ya no sirven: repetir el paso 3.1 después de restaurar.

## 9. Apagar (para no gastar créditos)

```bash
make tf-destroy                                           # A: la IP fija se conserva
for vm in cliente-dhcp k8s01 web01 db01 docker01; do VBoxManage controlvm $vm acpipowerbutton; done
ssh -t zekken@10.10.10.50 'sudo shutdown -p now'          # files01 (FreeBSD)
```
