#!/usr/bin/env bash
# DNS de las VMs siempre por el NAT de VirtualBox (10.0.2.3) — Estudiante B (Fase 0, corrección)
# Uso (desde el Mac, ver docs/convenciones.md): se copia a la VM y se corre con sudo. Es idempotente.
#
# Problema: el DHCP del NAT de VirtualBox le pasa a la VM los servidores DNS que tenía el Mac
# AL ARRANCAR la VM (p. ej. los del TEC, 172.20.10.x). Si después el Mac cambia de red (casa,
# hotspot, el router de la defensa), esos servidores ya no responden y la VM no resuelve nada:
# fallan apt, docker pull y cualquier nombre externo, aunque haya Internet.
# Solución: ignorar el DNS que llega por DHCP (IPv4) y por anuncios de router (IPv6) y usar
# siempre 10.0.2.3. Esa dirección es el reenviador DNS del NAT de VirtualBox 7.2: pregunta al DNS
# que el Mac tenga EN ESE MOMENTO, así que sigue al Mac cuando cambia de red, sin reiniciar la VM.
# VirtualBox 7.2 ya no tiene --natdnsproxy/--natdnshostresolver: por eso el ajuste va en la VM.
# configurar-vm.sh escribe lo mismo en los clones nuevos.
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Ejecutar con sudo"; exit 1; }

DNS_NAT=10.0.2.3
NAT_IFACE=$(ip -o route show default | awk '{print $5; exit}')
NAT_IFACE="${NAT_IFACE:-enp0s8}"

echo "== Netplan: $NAT_IFACE con DHCP para la IP y $DNS_NAT como único DNS"
cat > /etc/netplan/00-installer-config.yaml <<EOF
# Generado por dns-nat.sh / configurar-vm — adaptador NAT (salida a Internet), por nombre y no por MAC
# DNS fijo en el reenviador del NAT de VirtualBox: sigue al Mac aunque cambie de red.
network:
  version: 2
  ethernets:
    ${NAT_IFACE}:
      dhcp4: true
      dhcp4-overrides:
        use-dns: false
        use-domains: false
      ra-overrides:
        use-dns: false
        use-domains: false
      nameservers:
        addresses: [${DNS_NAT}]
EOF
chmod 600 /etc/netplan/00-installer-config.yaml
netplan generate
netplan apply

echo "== Verificación"
for i in $(seq 1 10); do
  resolvectl dns "$NAT_IFACE" 2>/dev/null | grep -q "$DNS_NAT" && break
  sleep 1
done
resolvectl dns "$NAT_IFACE"
for nombre in archive.ubuntu.com registry-1.docker.io; do
  ip=$(getent ahostsv4 "$nombre" | awk '{print $1; exit}')
  [[ -n $ip ]] || { echo "ERROR: $nombre no resuelve"; exit 1; }
  printf '   %-24s %s\n' "$nombre" "$ip"
done
echo "Listo."
