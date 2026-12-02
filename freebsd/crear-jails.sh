#!/bin/sh
# FileServer en FreeBSD con jails (ADR-0003 §6): una jail por protocolo en files01.
#   ftp  10.10.10.51  pure-ftpd, usuarios virtuales, pasivo 30000-30009     (jail con alias en em1)
#   smb  10.10.10.52  Samba 4.23, solo TCP 445 y SMB 3.1.1                  (jail con alias en em1)
#   nfs  10.10.10.53  nfsd NFSv4 (base de FreeBSD)                          (jail VNET con la NIC em2)
# Responsable: Estudiante B (F3). Idempotente: se puede volver a correr.
#
# Uso (desde el Mac; pide la clave de sudo y las de FTP y SMB, que están en el gestor):
#   scp freebsd/crear-jails.sh zekken@10.10.10.50:/tmp/ && ssh -t zekken@10.10.10.50 'sudo sh /tmp/crear-jails.sh'
#
# ¿Por qué NFS va en una jail VNET con su propia NIC? nfsd/mountd solo corren en una jail con pila
# de red propia (VNET) y `allow.nfsd` (jail(8)). La NIC em2 (3.ª de la VM, en lan-paas) se le
# entrega entera a la jail: así no hace falta un bridge con epair, que exigiría modo promiscuo en
# la red host-only de macOS. Las jails de FTP y SMB comparten la pila del anfitrión, cada una con
# su IP como alias de em1: es la forma clásica y más liviana.
set -eu
[ "$(id -u)" -eq 0 ] || { echo "Ejecutar con sudo"; exit 1; }
# em2 está en el anfitrión, o ya dentro de la jail nfs si el script corrió antes (vnet.interface la mueve)
ifconfig em2 >/dev/null 2>&1 || jexec nfs ifconfig em2 >/dev/null 2>&1 || \
  { echo "Falta em2: agregar la 3.ª NIC en lan-paas (freebsd/README.md)"; exit 1; }

JAILS=/usr/local/jails
VERSION=$(freebsd-version -u | sed 's/-p[0-9]*$//')          # 15.1-RELEASE
SITIO="https://download.freebsd.org/releases/$(uname -m)/$(uname -p)/$VERSION"
FTP_USER=${FTP_USER:-ftpuser}
SMB_USER=${SMB_USER:-smbuser}
UID_DATOS=1000                                               # dueño de los archivos, como en Docker

pedir() {   # pedir <texto> -> clave por stdout, sin eco
  printf '%s: ' "$1" >&2; stty -echo; IFS= read -r v; stty echo; printf '\n' >&2
  [ -n "$v" ] || { echo "Vacía: se cancela" >&2; exit 1; }
  printf '%s' "$v"
}
FTP_PASS=$(pedir "Clave FTP de $FTP_USER (la de docker/.env, en el gestor)")
SMB_PASS=$(pedir "Clave SMB de $SMB_USER (la de docker/.env, en el gestor)")

echo "== Anfitrión: nfsd, jails al arrancar, em2 sin IP (es de la jail nfs)"
# fdescfs: Samba lo necesita montado en la jail smb (ver jail.conf); una jail no puede cargar módulos
sysrc -q kld_list+=nfsd kld_list+=fdescfs >/dev/null
kldload -n nfsd fdescfs
# NFSv4 manda dueños como texto ("1000"); sin esto el servidor espera nfsuserd y nombres
for s in vfs.nfsd.enable_stringtouid=1 vfs.nfs.enable_uidtostring=1; do
  grep -qx "$s" /etc/sysctl.conf 2>/dev/null || echo "$s" >> /etc/sysctl.conf
done
sysctl vfs.nfsd.enable_stringtouid=1 vfs.nfs.enable_uidtostring=1 >/dev/null
sysrc -q jail_enable=YES jail_list="ftp smb nfs" ifconfig_em2=up >/dev/null

echo "== Sistema base para las jails ($VERSION)"
mkdir -p "$JAILS/media"
BASE="$JAILS/media/$VERSION-base.txz"
if [ ! -f "$BASE" ]; then
  fetch -q -o "$JAILS/media/MANIFEST" "$SITIO/MANIFEST"
  fetch -q -o "$BASE.part" "$SITIO/base.txz"
  esperado=$(awk '$1 == "base.txz" {print $2}' "$JAILS/media/MANIFEST")
  [ "$(sha256 -q "$BASE.part")" = "$esperado" ] || { echo "base.txz no coincide con el MANIFEST"; exit 1; }
  mv "$BASE.part" "$BASE"
fi

preparar_jail() {   # preparar_jail <nombre>: árbol base + ajustes comunes
  r="$JAILS/$1"
  if [ ! -x "$r/bin/sh" ]; then
    echo "   extrayendo base en $r"
    mkdir -p "$r"
    tar -xf "$BASE" -C "$r" --unlink
  fi
  # DNS: el BIND de docker01. El 10.0.2.3 del anfitrión (NAT de VirtualBox) NO sirve en las jails:
  # solo pueden usar su IP de la LAN como origen y el NAT no les responde. Cada consulta se cuelga
  # 15 s, y Samba busca su propio nombre al negociar: el cliente cortaba la conexión (2026-12-01).
  printf 'search paas.internal\nnameserver 10.10.10.30\n' > "$r/etc/resolv.conf"
  cp /etc/localtime "$r/etc/localtime" 2>/dev/null || true
  # Los nombres de las jails, por si docker01 no está arriba
  { cat /etc/hosts
    echo "10.10.10.51 ftp.paas.internal ftp"
    echo "10.10.10.52 smb.paas.internal smb"
    echo "10.10.10.53 nfs.paas.internal nfs"; } > "$r/etc/hosts"
  sysrc -R "$r" -q sendmail_enable=NONE syslogd_flags="-ss" >/dev/null
}

echo "== Jail ftp (pure-ftpd)"
R="$JAILS/ftp"
preparar_jail ftp
pkg -r "$R" install -q -y pure-ftpd
pw -R "$R" groupshow ftpusers >/dev/null 2>&1 || pw -R "$R" groupadd ftpusers -g $UID_DATOS
pw -R "$R" usershow ftpusers >/dev/null 2>&1 || \
  pw -R "$R" useradd ftpusers -u $UID_DATOS -g ftpusers -d /nonexistent -s /usr/sbin/nologin -c "Dueno de los archivos FTP"
install -d -o $UID_DATOS -g $UID_DATOS -m 755 "$R/srv/ftp"
# Mismas banderas que docker/90-respaldo-ftp/pureftpd.flags. La jail tiene su propia IP (10.10.10.51), así
# que el puerto 21 y el modo pasivo usan esa IP sin traducir nada (en Docker hacía falta PASSIVE_IP).
cat > "$R/usr/local/etc/pure-ftpd.conf" <<'EOF'
# pure-ftpd en la jail ftp de files01 — generado por freebsd/crear-jails.sh
ChrootEveryone          yes
NoAnonymous             yes
PureDB                  /usr/local/etc/pureftpd.pdb
MaxClientsNumber        20
MaxClientsPerIP         10
DontResolve             yes
ProhibitDotFilesWrite   yes
CustomerProof           yes
CreateHomeDir           yes
PassivePortRange        30000 30009
IPV4Only                yes
Daemonize               yes
SyslogFacility          ftp
Umask                   133:022
EOF
sysrc -R "$R" -q pureftpd_enable=YES >/dev/null

echo "== Jail smb (Samba)"
R="$JAILS/smb"
preparar_jail smb
pkg -r "$R" install -q -y samba423
pw -R "$R" groupshow "$SMB_USER" >/dev/null 2>&1 || pw -R "$R" groupadd "$SMB_USER" -g $UID_DATOS
pw -R "$R" usershow "$SMB_USER" >/dev/null 2>&1 || \
  pw -R "$R" useradd "$SMB_USER" -u $UID_DATOS -g "$SMB_USER" -d /nonexistent -s /usr/sbin/nologin -c "Usuario SMB"
install -d -o $UID_DATOS -g $UID_DATOS -m 770 "$R/srv/compartido"
mkdir -p "$R/var/db/samba4/private" "$R/var/log/samba4" "$R/var/run/samba4/fd"
# Igual que docker/90-respaldo-smb: recurso "compartido", solo TCP 445 (sin NetBIOS) y SMB 3.1.1 como mínimo
cat > "$R/usr/local/etc/smb4.conf" <<EOF
# Samba en la jail smb de files01 — generado por freebsd/crear-jails.sh
[global]
   workgroup = PAAS
   server string = FileServer SMB (jail smb en files01)
   server role = standalone server
   # La jail solo tiene IPv4: sin esto smbd intenta abrir [::]:445 ("Protocol not supported")
   interfaces = 10.10.10.52
   bind interfaces only = yes
   disable netbios = yes
   smb ports = 445
   server min protocol = SMB3_11
   map to guest = never
   passdb backend = tdbsam
   load printers = no
   printing = bsd
   printcap name = /dev/null
   disable spoolss = yes
   log file = /var/log/samba4/log.%m
   max log size = 1000

[compartido]
   path = /srv/compartido
   valid users = $SMB_USER
   read only = no
   force user = $SMB_USER
   create mask = 0664
   directory mask = 0775
EOF
sysrc -R "$R" -q samba_server_enable=YES nmbd_enable=NO winbindd_enable=NO >/dev/null

echo "== Jail nfs (nfsd NFSv4, VNET)"
R="$JAILS/nfs"
preparar_jail nfs
install -d -o $UID_DATOS -g $UID_DATOS -m 775 "$R/srv/nfs"
# NFSv4: el cliente monta 10.10.10.53:/nfs (relativo a la raíz V4 /srv). -mapall: todo lo que
# escriba cualquier cliente queda como uid/gid 1000, igual que en FTP y SMB.
cat > "$R/etc/exports" <<'EOF'
V4: /srv -network 10.10.10.0/24
/srv/nfs -mapall=1000:1000 -network 10.10.10.0/24
EOF
# nfs_server_flags="-t": nfsd abre TCP y UDP por defecto (-u -t), y en la jail VNET el UDP falla
# ("can't Add UDP socket", 2026-12-01) y nfsd no arranca. NFSv4 solo usa TCP.
# mountd avisa "exporting /srv/nfs exports entire / file system": es normal, la jail es un solo
# sistema de archivos (el nullfs); lo que limita el acceso es la raíz V4 y la línea de /srv/nfs.
sysrc -R "$R" -q ifconfig_em2="inet 10.10.10.53/24" rpcbind_enable=YES mountd_enable=YES \
  nfs_server_enable=YES nfsv4_server_enable=YES nfs_server_flags="-t" >/dev/null

echo "== /etc/jail.conf"
cat > /etc/jail.conf <<'EOF'
# Jails del FileServer — generado por freebsd/crear-jails.sh (ADR-0003 §6)
exec.start = "/bin/sh /etc/rc";
exec.stop = "/bin/sh /etc/rc.shutdown";
exec.clean;
mount.devfs;
path = "/usr/local/jails/$name";
host.hostname = "$name.paas.internal";

ftp {
  ip4.addr = "em1|10.10.10.51/32";
}

smb {
  ip4.addr = "em1|10.10.10.52/32";
  # Samba en FreeBSD trabaja con descriptores de /var/run/samba4/fd (fdescfs). Su script de
  # arranque lo monta, pero dentro de la jail no puede ("cannot fdescfs mount"), y sin eso smbd
  # corta cada conexión (2026-12-01). Lo monta el anfitrión al crear la jail.
  mount += "fdescfs /usr/local/jails/smb/var/run/samba4/fd fdescfs rw,nodup 0 0";
}

nfs {
  vnet;
  vnet.interface = "em2";
  allow.nfsd;
  # jail(8): con allow.nfsd la raíz de la jail tiene que ser un punto de montaje y
  # enforce_statfs no puede ser 0; 2 alcanza porque solo se exporta el sistema de la jail.
  enforce_statfs = 2;
  devfs_ruleset = 5;          # devfsrules_jail_vnet
  exec.prepare = "mount -t nullfs /usr/local/jails/nfs /usr/local/jails/nfs";
  exec.release = "umount /usr/local/jails/nfs";
}
EOF

echo "== Arranque"
for j in ftp smb nfs; do
  if jls -j "$j" jid >/dev/null 2>&1; then service jail restart "$j"; else service jail start "$j"; fi
done
sleep 2

echo "== Usuarios (con las jails arriba: pure-pw y smbpasswd necesitan el /dev de la jail)"
if jexec ftp pure-pw show "$FTP_USER" >/dev/null 2>&1; then
  printf '%s\n%s\n' "$FTP_PASS" "$FTP_PASS" | jexec ftp pure-pw passwd "$FTP_USER" -m >/dev/null
else
  printf '%s\n%s\n' "$FTP_PASS" "$FTP_PASS" | \
    jexec ftp pure-pw useradd "$FTP_USER" -u ftpusers -g ftpusers -d "/srv/ftp/$FTP_USER" -m >/dev/null
fi
printf '%s\n%s\n' "$SMB_PASS" "$SMB_PASS" | jexec smb smbpasswd -s -a "$SMB_USER" >/dev/null
echo "   $FTP_USER (FTP) y $SMB_USER (SMB) listos"
echo
jls
echo
for j in ftp smb; do echo "-- $j"; sockstat -4 -l -j "$j" | sed 1d; done
echo "-- nfs"; jexec nfs sockstat -4 -l | grep -E 'nfsd|mountd|rpcbind' || true
jexec nfs sockstat -4 -l | grep -q ':2049' || echo "ERROR: nfsd no escucha en 2049 (ver /usr/local/jails/nfs/var/log/messages)"
jexec nfs showmount -e 127.0.0.1 || true
echo
echo "Listo. Prueba desde web01: sudo bash ~/paas/docker/probar-montajes.sh todos (con las IPs de las jails)"
