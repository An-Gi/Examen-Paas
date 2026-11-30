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
# Permisos: solo ~/paas queda en 700, así ningún otro usuario de la VM puede entrar ni leer nada.
# Los archivos conservan los permisos del repo (rsync -a): 644 y 755, salvo los secretos, que ya
# vienen en 600 (tls/mail.key) o nunca se copian (.env, que vive solo en la VM).
# No se hace chmod -R go-rwx: los contenedores leen sus montajes y su contexto de build con usuarios
# que no son root (www-data en Roundcube, bind en BIND9, nobody en el sincronizador de LDAP) y con
# 600 fallaban con "Permission denied". Además, chmod -R no puede tocar los archivos que crean los
# contenedores como root (p. ej. 03-email/dms/config) y cortaba el despliegue.
ssh "$USUARIO@$IP" 'chmod 700 ~/paas'
echo "Copiado a $USUARIO@$IP:~/paas/"
