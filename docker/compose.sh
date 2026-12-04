#!/usr/bin/env bash
# Atajo para operar cada servicio con el .env común de docker/.
# Uso:
#   ./compose.sh <carpeta> <comando de compose...>
#   ./compose.sh 01-dns-bind9 up -d
#   ./compose.sh 04-owncloud logs -f
#   ./compose.sh todos up -d          # los servicios del enunciado en Docker (ADR-0003)
#   ./compose.sh 90-respaldo-ftp --profile respaldo up -d   # un respaldo (no está en "todos")
#   ./compose.sh todos ps
set -euo pipefail
cd "$(dirname "$0")"

[[ -f .env ]] || { echo "Falta docker/.env  ->  cp .env.example .env"; exit 1; }

# 08-schleuder va después de 03-email: se une a su red paas-correo. FTP y SMB ya no: el FileServer está en files01.
SERVICIOS=(01-dns-bind9 02-ldap 03-email 04-owncloud 07-dhcp 08-schleuder)
objetivo="${1:?Uso: ./compose.sh <carpeta|todos> <comando...>}"
shift

if [[ $objetivo == todos ]]; then
  lista=("${SERVICIOS[@]}")
else
  objetivo="${objetivo%/}"
  [[ -f "$objetivo/docker-compose.yml" ]] || { echo "No existe $objetivo/docker-compose.yml"; exit 1; }
  lista=("$objetivo")
fi

for s in "${lista[@]}"; do
  echo "==> $s: docker compose $*"
  docker compose --env-file .env --project-directory "$s" -f "$s/docker-compose.yml" "$@"
done
