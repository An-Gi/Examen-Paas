#!/usr/bin/env bash
# Red interna wan-dhcp y VM cliente para el DHCP extra (ADR-0003 §3). Estudiante B (F6)
# Ejecutar en el Mac anfitrión, con docker01 APAGADA (VirtualBox no agrega NICs en caliente):
#   ssh -t zekken@10.10.10.30 'sudo poweroff'
#   bash docker/07-dhcp/crear-red-wan.sh
#
# - docker01 recibe la NIC 3 en la red interna "wan-dhcp" (enp0s10; su IP la pone ip-wan.sh).
# - cliente-dhcp: clon enlazado de la plantilla con UNA sola NIC, en wan-dhcp. No tiene NAT ni
#   lan-paas: su única forma de tener red es la IP que le dé el dhcpd de docker01. Se entra por
#   SSH saltando por docker01 (ssh -J), que es su puerta de enlace.
# Una red interna (intnet) no tiene DHCP de VirtualBox ni de vmnet, a diferencia de lan-paas.
set -euo pipefail

DOCKER_VM="${DOCKER_VM:-docker01}"
CLIENTE="${CLIENTE:-cliente-dhcp}"
RED="${RED:-wan-dhcp}"
PLANTILLA="${PLANTILLA:-ubuntu2604-plantilla}"
SNAPSHOT="${SNAPSHOT:-base}"

estado() { VBoxManage showvminfo "$1" --machinereadable | sed -n 's/^VMState="\(.*\)"/\1/p'; }

nic3=$(VBoxManage showvminfo "$DOCKER_VM" --machinereadable | sed -n 's/^intnet3="\(.*\)"/\1/p')
if [[ $nic3 == "$RED" ]]; then
  echo "· $DOCKER_VM ya tiene la NIC 3 en $RED"
else
  [[ $(estado "$DOCKER_VM") == poweroff ]] \
    || { echo "Apagar $DOCKER_VM primero: ssh -t zekken@10.10.10.30 'sudo poweroff'"; exit 1; }
  echo "· $DOCKER_VM: NIC 3 en la red interna $RED"
  VBoxManage modifyvm "$DOCKER_VM" --nic3 intnet --intnet3 "$RED" --nictype3 82540EM
fi

if VBoxManage showvminfo "$CLIENTE" >/dev/null 2>&1; then
  echo "· $CLIENTE ya existe"
else
  echo "· Clonando $CLIENTE (512 MB, 1 CPU, solo NIC 1 en $RED)"
  VBoxManage clonevm "$PLANTILLA" --name "$CLIENTE" --snapshot "$SNAPSHOT" \
    --options=Link --mode=machine --register
  # 512 MB alcanzan para Ubuntu Server sin servicios: solo pide IP y responde SSH.
  VBoxManage modifyvm "$CLIENTE" --memory 512 --cpus 1 \
    --nic1 intnet --intnet1 "$RED" --nictype1 82540EM --nic2 none
fi

[[ $(estado "$DOCKER_VM") == running ]] || VBoxManage startvm "$DOCKER_VM" --type headless
cat <<EOF

Siguiente:
  1. IP de docker01 en $RED:  ssh -t zekken@10.10.10.30 'sudo bash ~/paas/docker/07-dhcp/ip-wan.sh'
  2. DHCP arriba:             ssh zekken@10.10.10.30 '~/paas/docker/compose.sh 07-dhcp up -d'
  3. Cliente:                 VBoxManage startvm $CLIENTE --type headless
EOF
