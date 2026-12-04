#!/usr/bin/env bash
# Chequeo previo a la defensa (F7) — Estudiante B
# Se corre en el Mac anfitrión, desde la raíz del repo. Solo lee: no cambia nada en las VMs.
#
#   bash docs/demo/chequeo-previo.sh               # todo, también la VPN y el acceso público (EC2)
#   bash docs/demo/chequeo-previo.sh --sin-ec2     # con la EC2 apagada: omite VPN, dominio público y sincronización del AD
#   bash docs/demo/chequeo-previo.sh --arrancar    # antes, enciende (headless) las VMs apagadas o abortadas
#   bash docs/demo/chequeo-previo.sh --montajes    # al final, monta FTP, SMB y NFS desde web01 (pide sudo y claves)
#
# Sale con código 1 si hay algún ❌. Los ⚠️ no bloquean la demo, pero hay que leerlos.
# Necesita: SSH por llave a zekken@ en cada VM (sin contraseña), dig, curl y nc en el Mac.
# Compatible con el bash 3.2 de macOS.
set -uo pipefail
cd "$(dirname "$0")/../.."

SIN_EC2=0; ARRANCAR=0; MONTAJES=0
for a in "$@"; do
  case $a in
    --sin-ec2)  SIN_EC2=1 ;;
    --arrancar) ARRANCAR=1 ;;
    --montajes) MONTAJES=1 ;;
    -h|--help)  sed -n '2,12p' "$0"; exit 0 ;;
    *) echo "Opción desconocida: $a (ver --help)"; exit 2 ;;
  esac
done

# --- Inventario (docs/convenciones.md) --------------------------------------------------------
VMS="db01 docker01 files01 web01 k8s01 cliente-dhcp"   # orden de arranque: BIND y DHCP antes que sus clientes
IP_db01=10.10.10.10; IP_web01=10.10.10.20; IP_docker01=10.10.10.30; IP_k8s01=10.10.10.40; IP_files01=10.10.10.50
CLIENTE_DHCP_IP="${CLIENTE_DHCP_IP:-10.10.20.100}"     # primera IP del rango de 07-dhcp
DNS=10.10.10.30
CA=ca/certs/ca.crt
DOMINIO_PUBLICO=cms.examenpaas.tech
IP_EC2=13.58.25.199                 # IP fija (terraform/ip-publica): NS del dominio y servidor VPN
USUARIO=zekken

# --- Salida ------------------------------------------------------------------------------------
fallas=0; avisos=0; omitidos=0
ok()      { printf "  ✅ %s\n" "$*"; }
falla()   { printf "  ❌ %s\n" "$*"; fallas=$((fallas + 1)); }
aviso()   { printf "  ⚠️  %s\n" "$*"; avisos=$((avisos + 1)); }
omitido() { printf "  ⏭️  %s\n" "$*"; omitidos=$((omitidos + 1)); }
titulo()  { printf "\n== %s\n" "$*"; }
# si <descripción> <comando...>: ✅ si el comando sale con 0, ❌ si no
si() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else falla "$d"; fi; }

SSH_OPTS="-o BatchMode=yes -o ConnectTimeout=5 -o LogLevel=ERROR"
en()        { local h=$1; shift; ssh $SSH_OPTS "$USUARIO@$h" "$@"; }                       # en <ip> <comando>
en_dhcp()   { ssh $SSH_OPTS -J "$USUARIO@$IP_docker01" "$USUARIO@$CLIENTE_DHCP_IP" "$@"; }
puerto()    { nc -z -G 3 -w 3 "$1" "$2"; }                                                   # TCP abierto desde el Mac
http_code() { curl -s -o /dev/null -m 8 -w '%{http_code}' "$@"; }
vm_estado() { VBoxManage showvminfo "$1" --machinereadable 2>/dev/null | sed -n 's/^VMState="\(.*\)"/\1/p'; }
ip_de()     { eval "echo \${IP_$1:-}"; }

# --- 0. Anfitrión --------------------------------------------------------------------------------
titulo "0. Mac anfitrión y VirtualBox"
for c in VBoxManage dig curl nc ssh; do command -v $c >/dev/null || falla "Falta '$c' en el Mac"; done

if [[ $ARRANCAR == 1 ]]; then
  for vm in $VMS; do
    case $(vm_estado "$vm") in
      running) ;;
      *) echo "  · Encendiendo $vm"; VBoxManage startvm "$vm" --type headless >/dev/null || falla "No arrancó $vm"
         [[ $vm == docker01 ]] && sleep 20 ;;   # que el BIND y el dhcpd estén antes que los clientes
    esac
  done
  echo "  · Esperando SSH (hasta 3 min)..."
  for vm in db01 web01 docker01 k8s01 files01; do
    for _ in $(seq 1 36); do en "$(ip_de $vm)" true 2>/dev/null && break; sleep 5; done
  done
  for _ in $(seq 1 24); do en_dhcp true 2>/dev/null && break; sleep 5; done
fi

for vm in $VMS; do
  st=$(vm_estado "$vm")
  if [[ $st == running ]]; then ok "$vm encendida"
  elif [[ -z $st ]]; then falla "$vm no existe en VirtualBox"
  else falla "$vm está '$st' (usar --arrancar o VBoxManage startvm $vm --type headless)"; fi
  # VirtualBox 7.2 se cae (SIGSEGV en CoreAudio) cuando cambia la salida de audio del Mac,
  # por ejemplo al conectar el proyector o unos audífonos. Pasó el 2026-12-02 con db01, web01 y k8s01.
  if VBoxManage showvminfo "$vm" --machinereadable 2>/dev/null | grep -q '^audio="none"'; then :
  else falla "$vm tiene el audio encendido: se cae al cambiar la salida de audio (modifyvm $vm --audio-enabled off, con la VM apagada)"; fi
  VBoxManage snapshot "$vm" list --machinereadable 2>/dev/null | grep -q '^SnapshotName[-0-9]*="pre-defensa"' \
    || aviso "$vm sin snapshot 'pre-defensa'"
done

ifconfig 2>/dev/null | grep -q 'inet 10\.10\.10\.1 ' && ok "Red host-only lan-paas en el Mac (10.10.10.1)" \
  || falla "El Mac no tiene 10.10.10.1: la red lan-paas no está activa (¿hay alguna VM encendida?)"

gw=$(route -n get default 2>/dev/null | awk '/gateway:/{print $2}')
ifz=$(route -n get default 2>/dev/null | awk '/interface:/{print $2}')
wifi=$(networksetup -listallhardwareports 2>/dev/null | awk '/Wi-Fi/{getline; print $2}')
if [[ $gw == 192.168.50.1 ]]; then
  ok "Salida por el router de la defensa (192.168.50.1, $ifz)"
  puerto 192.168.50.1 23 && aviso "Telnet del router abierto (desactivarlo en Services → Telnet)"
else
  aviso "La ruta por defecto va por $ifz (gateway ${gw:-ninguno}), no por el router de la defensa (192.168.50.1)"
fi
[[ -n $wifi && $ifz == "$wifi" ]] && aviso "Se está saliendo por Wi-Fi ($wifi). En la defensa: Wi-Fi del TEC apagado y cable al router"
http_code https://wordpress.org/ | grep -q '^[23]' && ok "Internet desde el Mac" || falla "Sin Internet desde el Mac"

# El navegador de la demo no pregunta al BIND: usa /etc/hosts o /etc/resolver/paas.internal (guion-defensa.md)
sin_nombre=""
for n in web01 www cms-k8s cloud webmail ldap; do
  dscacheutil -q host -a name "$n.paas.internal" 2>/dev/null | grep -q '^ip_address' || sin_nombre="$sin_nombre $n"
done
[[ -z $sin_nombre ]] && ok "El Mac resuelve los nombres de la demo (*.paas.internal)" \
  || aviso "El navegador del Mac no resuelve:$sin_nombre (.paas.internal). Ver 'Antes de entrar' en guion-defensa.md"

mem=$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/{print $2}' | tr -d '%')
if [[ -n $mem ]]; then
  [[ $mem -ge 10 ]] && ok "Memoria libre del Mac: $mem %" || aviso "Memoria libre del Mac: $mem % (cerrar apps: las VMs usan ~10 GB)"
fi

# --- 1. Red de las VMs ---------------------------------------------------------------------------
titulo "1. SSH a las VMs"
for vm in db01 web01 docker01 k8s01 files01; do
  si "SSH a $vm ($(ip_de $vm))" en "$(ip_de $vm)" true
done
si "SSH a cliente-dhcp ($CLIENTE_DHCP_IP, por docker01)" en_dhcp true

# --- 2. DNS (BIND en docker01) -------------------------------------------------------------------
titulo "2. DNS · BIND9 (docker01) — A"
resuelve() { [[ $(dig +short +time=3 +tries=1 @"$DNS" "$1" "${3:-A}" | tail -1) == "$2" ]]; }
si "web01.paas.internal → 10.10.10.20"     resuelve web01.paas.internal 10.10.10.20
si "www.paas.internal → 10.10.10.20"       resuelve www.paas.internal 10.10.10.20
si "cms-k8s.paas.internal → 10.10.10.40"   resuelve cms-k8s.paas.internal 10.10.10.40
si "cloud.paas.internal → 10.10.10.30"     resuelve cloud.paas.internal 10.10.10.30
si "ftp/smb/nfs → jails .51/.52/.53"       bash -c "$(declare -f resuelve); DNS=$DNS; resuelve ftp.paas.internal 10.10.10.51 && resuelve smb.paas.internal 10.10.10.52 && resuelve nfs.paas.internal 10.10.10.53"
si "PTR 10.10.10.20 → web01"               bash -c "dig +short +time=3 @$DNS -x 10.10.10.20 | grep -q web01"
si "MX de paas.internal"                   bash -c "dig +short +time=3 @$DNS paas.internal MX | grep -q ."

# --- 3. DB + WebServer + CMS nativo + CA (20 %) --------------------------------------------------
titulo "3. Nativo: db01 + web01 + CA — B (20 %)"
si "db01: MySQL activo"                      en $IP_db01 systemctl is-active --quiet mysql
escucha=$(en $IP_db01 "ss -Htln 'sport = :3306'" 2>/dev/null | awk '{print $4}' | tr '\n' ' ')
[[ $escucha == "10.10.10.10:3306 " ]] && ok "db01: 3306 solo en 10.10.10.10 (bind-address)" || falla "db01: 3306 escucha en '${escucha}' (se esperaba solo 10.10.10.10:3306)"
en $IP_db01 "ss -Htln 'sport = :33060'" 2>/dev/null | grep -q . && falla "db01: X Protocol (33060) abierto" || ok "db01: X Protocol (33060) apagado"
tcp_desde() { en "$1" "timeout 3 bash -c '</dev/tcp/10.10.10.10/3306'" 2>/dev/null; }
si "web01 → db01:3306 permitido"             tcp_desde $IP_web01
si "k8s01 → db01:3306 permitido"             tcp_desde $IP_k8s01
tcp_desde $IP_docker01 && falla "docker01 → db01:3306 debería estar bloqueado (ufw)" || ok "docker01 → db01:3306 bloqueado (ufw)"
puerto 10.10.10.10 3306 && falla "Mac → db01:3306 debería estar bloqueado (ufw)" || ok "Mac → db01:3306 bloqueado (ufw)"
si "web01: Apache activo"                    en $IP_web01 systemctl is-active --quiet apache2
en $IP_web01 'systemctl cat mysql.service' >/dev/null 2>&1 && falla "web01 tiene MySQL instalado" || ok "web01 sin MySQL (la base está en db01)"
en $IP_web01 'command -v docker' >/dev/null 2>&1 && falla "web01 tiene Docker" || ok "web01 sin Docker"
c=$(http_code --resolve web01.paas.internal:80:10.10.10.20 http://web01.paas.internal/)
[[ $c == 200 ]] && ok "http://web01.paas.internal → 200 (sin cifrado, sin redirección)" || falla "http://web01.paas.internal → $c"
c=$(http_code --cacert "$CA" --resolve web01.paas.internal:443:10.10.10.20 https://web01.paas.internal/)
[[ $c == 200 ]] && ok "https://web01.paas.internal → 200, certificado válido con la CA propia" || falla "https://web01.paas.internal → $c (¿certificado o CA?)"
fin=$(echo | openssl s_client -connect 10.10.10.20:443 -servername web01.paas.internal 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
if [[ -n $fin ]]; then
  echo | openssl s_client -connect 10.10.10.20:443 -servername web01.paas.internal 2>/dev/null | openssl x509 -noout -checkend $((14 * 86400)) >/dev/null \
    && ok "Certificado de web01 vigente hasta $fin" || aviso "El certificado de web01 vence pronto ($fin)"
fi
security verify-cert -c "$CA" >/dev/null 2>&1 && ok "Raíz de la CA de confianza en el llavero del Mac (candado en Safari/Chrome)" \
  || aviso "La raíz de la CA no es de confianza en el llavero del Mac: el navegador no mostrará candado (ver ca/README.md)"

# --- 4. Docker Compose (30 %) --------------------------------------------------------------------
titulo "4. Docker Compose en docker01 — A (DNS, LDAP, Email) · B (OwnCloud)"
ps=$(en $IP_docker01 "docker ps -a --format '{{.Names}}|{{.Status}}'" 2>/dev/null)
if [[ -z $ps ]]; then
  falla "No se pudo leer 'docker ps' en docker01"
else
  for c in bind9 openldap phpldapadmin mailserver roundcube schleuder owncloud owncloud_mariadb owncloud_redis dhcpd ldap_sincronizador; do
    st=$(printf '%s\n' "$ps" | awk -F'|' -v n="$c" '$1==n{print $2}')
    if [[ $c == ldap_sincronizador && $SIN_EC2 == 1 ]]; then
      omitido "contenedor ldap_sincronizador (necesita el AD en la EC2): '${st:-no existe}'"; continue
    fi
    case $st in
      "")              falla "contenedor $c no existe" ;;
      Up*unhealthy*)   falla "contenedor $c: $st" ;;
      Up*starting*)    aviso "contenedor $c: $st (volver a correr en un minuto)" ;;
      Up*)             ok "contenedor $c: $st" ;;
      *)               falla "contenedor $c: $st" ;;
    esac
  done
  printf '%s\n' "$ps" | grep -qE '^(pure-ftpd|samba|ftp|smb)[^|]*\|Up' && aviso "Hay un respaldo de FTP/SMB encendido en docker01; el FileServer que se presenta es files01"
fi
si "LDAP: rootDSE responde en 10.10.10.30:389"   bash -c "ldapsearch -x -H ldap://10.10.10.30 -s base -b '' namingContexts 2>/dev/null | grep -qi 'dc=paas'"
c=$(http_code http://10.10.10.30:8081/); [[ $c =~ ^(200|302)$ ]] && ok "phpLDAPadmin :8081 → $c" || falla "phpLDAPadmin :8081 → $c"
for p in 25 587 993; do si "Email: puerto $p abierto en docker01" puerto 10.10.10.30 $p; done
c=$(http_code --resolve webmail.paas.internal:8082:10.10.10.30 http://webmail.paas.internal:8082/); [[ $c == 200 ]] && ok "Roundcube :8082 → 200" || falla "Roundcube :8082 → $c"
st=$(curl -s -m 8 --resolve cloud.paas.internal:8080:10.10.10.30 http://cloud.paas.internal:8080/status.php)
[[ $st == *'"installed":true'* && $st == *'"maintenance":false'* ]] && ok "OwnCloud :8080 instalado y sin mantenimiento" || falla "OwnCloud status.php: ${st:-sin respuesta}"

# --- 5. FileServer en FreeBSD ---------------------------------------------------------------------
titulo "5. FileServer · jails de files01 (FreeBSD) — B"
jails=$(en $IP_files01 'jls name' 2>/dev/null | sort | tr '\n' ' ')
[[ $jails == "ftp nfs smb " ]] && ok "jls: ftp, nfs y smb corriendo" || falla "jls muestra '${jails:-nada}' (se esperaban ftp, nfs y smb)"
si "FTP: 10.10.10.51:21"    puerto 10.10.10.51 21
si "SMB: 10.10.10.52:445"   puerto 10.10.10.52 445
si "NFS: 10.10.10.53:2049"  puerto 10.10.10.53 2049
si "web01 tiene el script de montajes (~/paas/docker/probar-montajes.sh)" en $IP_web01 test -f paas/docker/probar-montajes.sh

# --- 6. Kubernetes (10 %) -------------------------------------------------------------------------
titulo "6. CMS en Kubernetes (k3s en k8s01) — B (10 %)"
# Por SSH no se lee ~/.bashrc, y el kubectl de k3s solo usa ~/.kube/config si KUBECONFIG lo indica
KC='KUBECONFIG=$HOME/.kube/config kubectl'
en $IP_k8s01 "$KC get nodes --no-headers" 2>/dev/null | grep -qw Ready && ok "k3s: nodo Ready" || falla "k3s: el nodo no está Ready"
listos=$(en $IP_k8s01 "$KC -n cms get deploy wordpress -o jsonpath='{.status.readyReplicas}/{.spec.replicas}'" 2>/dev/null)
[[ -n $listos && ${listos%%/*} -ge 1 ]] 2>/dev/null && ok "deploy/wordpress listo: $listos réplicas" || falla "deploy/wordpress: '${listos:-sin datos}'"
[[ -n $listos && ${listos#*/} != 1 ]] && aviso "wordpress quedó con ${listos#*/} réplicas; para la demo de escalado conviene empezar en 1"
c=$(http_code --resolve cms-k8s.paas.internal:80:10.10.10.40 http://cms-k8s.paas.internal/)
[[ $c == 200 ]] && ok "http://cms-k8s.paas.internal → 200 (Ingress → pod → MySQL en db01)" || falla "http://cms-k8s.paas.internal → $c"

# --- 7. DHCP (extra) -------------------------------------------------------------------------------
titulo "7. DHCP en wan-dhcp (extra) — B"
si "docker01: enp0s10 con 10.10.20.1"  bash -c "ssh $SSH_OPTS $USUARIO@$IP_docker01 'ip -4 -br addr show enp0s10' | grep -q '10.10.20.1/'"
dir=$(en_dhcp 'ip -4 -br addr' 2>/dev/null | awk '$3 ~ /^10\.10\.20\./{print $3}')
[[ -n $dir ]] && ok "cliente-dhcp recibió $dir" || falla "cliente-dhcp sin IP de wan-dhcp"
si "cliente-dhcp: ruta por defecto vía 10.10.20.1 (proto dhcp)" bash -c "ssh $SSH_OPTS -J $USUARIO@$IP_docker01 $USUARIO@$CLIENTE_DHCP_IP 'ip route' | grep -q 'default via 10.10.20.1.*dhcp'"
ack=$(en $IP_docker01 "docker logs dhcpd 2>&1 | grep DHCPACK | tail -1" 2>/dev/null)
[[ -n $ack ]] && ok "Último ACK: ${ack#*DHCPACK }" || aviso "Sin DHCPACK en el log de dhcpd (reiniciar cliente-dhcp para mostrar el DORA)"

# --- 8. VPN y acceso público (EC2) -----------------------------------------------------------------
titulo "8. VPN con IaC y acceso público (EC2) — A (20 % + 10 %)"
if [[ $SIN_EC2 == 1 ]]; then
  omitido "tap0 de web01 (10.8.0.20) y ping a 10.8.0.1"
  omitido "VPN de docker01 hacia el AD"
  omitido "BIND público de la EC2 (respuesta autoritativa, sin recursión)"
  omitido "$DOMINIO_PUBLICO (DNS público y HTTPS)"
else
  si "web01: tap0 con 10.8.0.20"         bash -c "ssh $SSH_OPTS $USUARIO@$IP_web01 'ip -4 -br addr show tap0' | grep -q '10.8.0.20/'"
  si "web01 → servidor VPN 10.8.0.1"     en $IP_web01 ping -c1 -W3 10.8.0.1
  si "docker01 → servidor VPN 10.8.0.1"  en $IP_docker01 ping -c1 -W3 10.8.0.1
  # docker01 solo enruta la VPC por el túnel (split tunneling) y llega al AD por LDAPS (ADR-0004)
  si "docker01 → AD por LDAPS (172.31.0.50:636)" en $IP_docker01 "timeout 3 bash -c '</dev/tcp/172.31.0.50/636'"
  # BIND autoritativo de examenpaas.tech en la EC2 (rol bind_publico): bandera aa y sin recursión
  si "BIND público: respuesta autoritativa (aa)" bash -c "dig +norec +time=3 +tries=1 $DOMINIO_PUBLICO @$IP_EC2 | grep -q 'flags:.* aa'"
  si "BIND público: rechaza recursión (no es resolvedor abierto)" bash -c "dig +norec +time=3 +tries=1 wordpress.org @$IP_EC2 | grep -q REFUSED"
  ip_pub=$(dig +short +time=3 "$DOMINIO_PUBLICO" A | tail -1)
  [[ -n $ip_pub ]] && ok "$DOMINIO_PUBLICO → $ip_pub" || falla "$DOMINIO_PUBLICO no resuelve"
  c=$(http_code "https://$DOMINIO_PUBLICO/"); [[ $c == 200 ]] && ok "https://$DOMINIO_PUBLICO → 200 (Let's Encrypt)" || falla "https://$DOMINIO_PUBLICO → $c"
fi

# --- 9. Montajes (interactivo) ---------------------------------------------------------------------
if [[ $MONTAJES == 1 ]]; then
  titulo "9. Montajes FTP, SMB y NFS desde web01 (pide sudo y las claves de FTP y SMB)"
  ssh -t "$USUARIO@$IP_web01" 'sudo bash ~/paas/docker/probar-montajes.sh todos' && ok "Montajes probados" || falla "Falló probar-montajes.sh"
fi

# --- Resumen -----------------------------------------------------------------------------------------
printf "\n== Resumen: %d ❌ · %d ⚠️ · %d ⏭️\n" "$fallas" "$avisos" "$omitidos"
[[ $fallas -eq 0 ]]
