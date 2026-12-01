#!/usr/bin/env bash
# Docker Engine + Compose en docker01 — Estudiantes A y B (Fase 3, una sola vez)
# Uso (en docker01):  sudo bash ~/paas/docker/instalar-docker.sh
# Repositorio oficial de Docker (https://docs.docker.com/engine/install/ubuntu/): ya publica
# paquetes para Ubuntu 26.04 "resolute" en arm64. Es idempotente.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo"; exit 1; }
USUARIO="${SUDO_USER:-zekken}"
. /etc/os-release

echo "== 1. Repositorio oficial de Docker (firmado con su llave GPG)"
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q ca-certificates curl
install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod a+r /etc/apt/keyrings/docker.asc
cat > /etc/apt/sources.list.d/docker.sources <<SRC
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: ${UBUNTU_CODENAME:-$VERSION_CODENAME}
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
SRC

echo "== 2. Paquetes"
apt-get update -q
apt-get install -y -q docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

echo "== 3. daemon.json: rotación de logs y subredes propias para las redes de Compose"
# Logs: si no se rotan, crecen sin límite en el disco de 24 GB.
# Subredes: por defecto Docker usa 172.17.0.0/16 ... 172.31.0.0/16, una /16 por red de Compose.
# docker01 es cliente VPN y enruta 172.31.0.0/16 (la VPC de AWS, donde vive el AD) por el túnel
# (ADR-0004); si alguna red de Docker tomara esa /16, la ruta chocaría y el AD dejaría de responder.
# 10.210.0.0/16 en bloques /24 no se cruza con la LAN (10.10.10.0/24), las VPN (10.8 y 10.9), el NAT
# de VirtualBox (10.0.2.0/24) ni las redes del TEC y de AWS (172.x), y alcanza para 256 redes.
install -d /etc/docker
cat > /etc/docker/daemon.json <<'JSON'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "default-address-pools": [ { "base": "10.210.0.0/16", "size": 24 } ]
}
JSON
systemctl enable --now docker
systemctl restart docker

echo "== 4. $USUARIO en el grupo docker (equivale a root en esta VM: solo para quien administra)"
usermod -aG docker "$USUARIO"

docker version --format 'Docker {{.Server.Version}} ({{.Server.Arch}})'
docker compose version
echo "Listo. Cerrar la sesión SSH y volver a entrar para que el grupo docker se aplique."
