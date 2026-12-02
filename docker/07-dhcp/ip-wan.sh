#!/usr/bin/env bash
# IP fija de docker01 en la red interna wan-dhcp (10.10.20.1/24). Estudiante B (F6)
# Uso (en docker01): sudo bash ~/paas/docker/07-dhcp/ip-wan.sh      WAN_IFACE=enp0s10
# docker01 es el servidor DHCP de esa red, así que su IP no puede venir por DHCP.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo"; exit 1; }
WAN_IFACE="${WAN_IFACE:-enp0s10}"   # NIC 3 en ARM: enp0s8 = NAT, enp0s9 = lan-paas (ADR-0002)
ip link show "$WAN_IFACE" >/dev/null 2>&1 \
  || { echo "No existe $WAN_IFACE: ¿falta la NIC 3? (crear-red-wan.sh en el Mac)"; exit 1; }

cat > /etc/netplan/61-wan-dhcp.yaml <<EOF
# Generado por docker/07-dhcp/ip-wan.sh — red interna wan-dhcp (DHCP extra, ADR-0003 §3)
network:
  version: 2
  ethernets:
    ${WAN_IFACE}:
      dhcp4: false
      dhcp6: false
      accept-ra: false
      link-local: []
      addresses: [10.10.20.1/24]
      optional: true   # sin esto, systemd-networkd-wait-online traba el arranque (ver configurar-vm)
EOF
chmod 600 /etc/netplan/61-wan-dhcp.yaml
netplan apply
ip -br addr show "$WAN_IFACE"
