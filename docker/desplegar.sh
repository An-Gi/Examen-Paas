#!/usr/bin/env bash
# Copia docker/ a docker01 (o el script de prueba a un cliente) — Estudiantes A y B (Fase 3)
# Uso (en el Mac, desde la raíz del repo):
#   bash docker/desplegar.sh            -> docker01:~/paas/docker  (sin .env: ese vive solo en la VM)
#   bash docker/desplegar.sh web01      -> web01:~/paas/docker/probar-montajes.sh
set -euo pipefail
cd "$(dirname "$0")/.."
USUARIO="${USUARIO:-zekken}"
case "${1:-docker01}" in
  docker01) IP=10.10.10.30; ARCHIVOS=(docker) ;;
  web01)    IP=10.10.10.20; ARCHIVOS=(docker/probar-montajes.sh) ;;
  db01)     IP=10.10.10.10; ARCHIVOS=(docker/probar-montajes.sh) ;;
  *) echo "VM desconocida: $1"; exit 1 ;;
esac
# --exclude .env: nunca se sobrescribe el .env real de la VM con nada del Mac
rsync -aR --exclude '.env' --exclude '.DS_Store' "${ARCHIVOS[@]}" "$USUARIO@$IP:paas/"
# Solo los archivos del usuario: los que crean los contenedores como root (p. ej. 03-email/dms/config)
# no se pueden tocar sin sudo, y chmod -R fallaría ahí y cortaría el despliegue.
ssh "$USUARIO@$IP" 'find ~/paas -user "$(id -u)" -exec chmod go-rwx {} +'
# Excepción: archivos públicos (sin secretos) que un contenedor lee con un usuario que no es root.
# Roundcube corre PHP como www-data: con 600 no puede leer su configuración TLS ni la raíz de la CA,
# y entonces no confía en el certificado de mail y no puede conectarse a IMAP ni a SMTP.
# La llave (tls/mail.key) se queda en 600: la lee docker-mailserver como root.
if [[ ${1:-docker01} == docker01 ]]; then
  ssh "$USUARIO@$IP" 'cd ~/paas/docker/03-email && chmod 644 roundcube/tls.inc.php tls/ca.crt tls/mail.crt 2>/dev/null || true'
fi
echo "Copiado a $USUARIO@$IP:~/paas/"
