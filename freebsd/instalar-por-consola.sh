#!/usr/bin/env bash
# Instala FreeBSD en files01 sin pasar por los menús: escribe en la consola de la VM con
# VBoxManage keyboardputstring y corre `bsdinstall script` con freebsd/installerconfig.
# Ejecutar en el Mac, con files01 recién arrancada desde la ISO (crear-vm.sh), en la pantalla de bienvenida.
# Responsable: Estudiante B (F3)
#
# Por qué así (probado el 2026-12-01):
#  - El disc1 de 15.x ya no trae kernel.txz/base.txz (trae paquetes pkgbase), así que hay que bajarlos.
#  - `bsdinstall script` rehace su /etc temporal y pierde el DNS: falla con "Transient resolver failure"
#    si los baja él. Por eso se bajan antes, desde la shell, y se le pasa BSDINSTALL_DISTDIR.
#  - El /tmp de la ISO tiene 20 MB: los conjuntos (~186 MB) van a un tmpfs de 250 MB.
#  - Servir el installerconfig por HTTP desde el Mac no sirve: el firewall de macOS retiene la conexión.
#  - keyboardputstring pierde caracteres con textos largos: se manda en trozos de 16.
# Cada fase deja una captura en $CAPTURAS y espera Enter para seguir.
set -euo pipefail

VM="${VM:-files01}"
VERSION="${VERSION:-15.1-RELEASE}"
SITIO="http://download.freebsd.org/releases/arm64/aarch64/$VERSION"
LLAVES_DESDE="${LLAVES_DESDE:-zekken@10.10.10.10}"   # db01: sus authorized_keys tienen las llaves de A y B
CAPTURAS="${CAPTURAS:-${TMPDIR:-/tmp}/files01-instalacion}"
RAIZ="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$CAPTURAS"

enter() { VBoxManage controlvm "$VM" keyboardputscancode 1c 9c; }
escribir() {   # escribe una línea en la consola, en trozos, y presiona Enter
  local s=$1
  while [[ -n $s ]]; do VBoxManage controlvm "$VM" keyboardputstring "${s:0:16}"; s=${s:16}; sleep 0.15; done
  enter; sleep 0.3
}
captura() {
  VBoxManage controlvm "$VM" screenshotpng "$CAPTURAS/$1.png"
  echo "Captura: $CAPTURAS/$1.png — revisarla y presionar Enter para seguir (Ctrl-C para cortar)"; read -r
}

# Config con las llaves públicas reales (no van en Git: el comentario de cada llave lleva el correo)
CONFIG=$(mktemp); LLAVES=$(mktemp)
trap 'rm -f "$CONFIG" "$LLAVES"' EXIT
ssh "$LLAVES_DESDE" 'cat ~/.ssh/authorized_keys' > "$LLAVES"
[[ -s $LLAVES ]] || { echo "No se pudieron leer las llaves de $LLAVES_DESDE"; exit 1; }
sed -e "/^@LLAVES@\$/r $LLAVES" -e '/^@LLAVES@$/d' "$RAIZ/installerconfig" > "$CONFIG"
if LC_ALL=C grep -q '[^ -~]' "$CONFIG"; then echo "installerconfig tiene caracteres no ASCII"; exit 1; fi

echo "== Shell de la ISO, red y DNS"
VBoxManage controlvm "$VM" keyboardputscancode 1f 9f   # tecla S = [Shell] en la bienvenida
sleep 3
escribir "dhclient em0"; sleep 8
escribir "mkdir -p /tmp/bsdinstall_etc /tmp/dist; echo nameserver 10.0.2.3 > /tmp/bsdinstall_etc/resolv.conf"

echo "== Conjuntos kernel y base (~186 MB) a un tmpfs, verificados contra el MANIFEST"
escribir "clear; mount -t tmpfs -o size=250m tmpfs /tmp/dist && cd /tmp/dist && for f in MANIFEST kernel.txz base.txz; do fetch -q $SITIO/\$f || echo FALLO \$f; done"
escribir "for f in kernel.txz base.txz; do [ \"\$(sha256 -q \$f)\" = \"\$(awk -v f=\$f '\$1==f {print \$2}' MANIFEST)\" ] && echo \"\$f OK\" || echo \"\$f MAL\"; done; cd /"
sleep 120
captura 1-conjuntos   # debe decir "kernel.txz OK" y "base.txz OK"

echo "== installerconfig"
escribir "clear"
escribir "cat > /tmp/installerconfig <<'ZZEOF'"
while IFS= read -r linea; do escribir "$linea"; done < "$CONFIG"
escribir "ZZEOF"
escribir "clear; md5 -q /tmp/installerconfig"
echo "md5 esperado: $(md5 -q "$CONFIG")"
captura 2-config      # los dos md5 deben coincidir

echo "== Instalación (borra da0)"
escribir "clear; gpart destroy -F da0; export BSDINSTALL_DISTDIR=/tmp/dist; bsdinstall script /tmp/installerconfig; echo FIN=\$?"
sleep 240
captura 3-instalacion # debe terminar en "Installation Completed" y FIN=0

echo "== Sacar la ISO y arrancar desde el disco"
VBoxManage controlvm "$VM" poweroff; sleep 3
VBoxManage storageattach "$VM" --storagectl VirtioSCSI --port 1 --device 0 --type dvddrive --medium emptydrive
VBoxManage startvm "$VM" --type headless
echo "Listo. En ~1 min: ssh zekken@10.10.10.50 (primero ssh-keygen -R 10.10.10.50 si la IP se usó antes)."
echo "Después, poner clave y bloquear root: ver freebsd/README.md"
