#!/usr/bin/env bash
# Crea la VM files01 (FreeBSD 15.1 arm64) para el FileServer con jails (ADR-0003 §6).
# Ejecutar en el Mac anfitrión. Responsable: Estudiante B (F3)
#
# Uso: bash freebsd/crear-vm.sh            (y después: bash freebsd/instalar-por-consola.sh)
#   ISO=~/Downloads/FreeBSD-15.1-RELEASE-arm64-aarch64-disc1.iso
#   Descarga: https://download.freebsd.org/releases/arm64/aarch64/ISO-IMAGES/15.1/ (verificar con CHECKSUM.SHA256-*)
#
# Igual que las VMs Ubuntu (ADR-0002): NIC 1 = NAT (em0, Internet) y NIC 2 = lan-paas (em1, 10.10.10.50).
# NIC 3 = lan-paas (em2), sin IP en el anfitrión: crear-jails.sh se la entrega entera a la jail nfs (VNET).
# 1 GB de RAM y 1 CPU: las jails comparten el kernel, así que tres jails cuestan poco más que la VM sola.
set -euo pipefail

VM="${VM:-files01}"
ISO="${ISO:-$HOME/Downloads/FreeBSD-15.1-RELEASE-arm64-aarch64-disc1.iso}"
NET_NAME="${NET_NAME:-lan-paas}"
DISCO_MB="${DISCO_MB:-12288}"

[[ -f $ISO ]] || { echo "No está la ISO: $ISO"; exit 1; }
if VBoxManage showvminfo "$VM" >/dev/null 2>&1; then
  echo "$VM ya existe; no se toca."; exit 0
fi

DIR="$(VBoxManage list systemproperties | sed -n 's/^Default machine folder: *//p')/$VM"
VBoxManage createvm --name "$VM" --platform-architecture arm --ostype FreeBSD_arm64 --register
# e1000 (82540EM) como en la plantilla Ubuntu: FreeBSD lo maneja con el driver em(4).
VBoxManage modifyvm "$VM" --firmware efi --memory 1024 --cpus 1 --graphicscontroller vmsvga --vram 16 \
  --nic1 nat --nictype1 82540EM --nic2 hostonlynet --host-only-net2 "$NET_NAME" --nictype2 82540EM \
  --nic3 hostonlynet --host-only-net3 "$NET_NAME" --nictype3 82540EM \
  --mouse usbtablet --keyboard usb --usbxhci on --audio-enabled off --boot1 disk --boot2 dvd
VBoxManage storagectl "$VM" --name VirtioSCSI --add virtio-scsi --bootable on
VBoxManage createmedium disk --filename "$DIR/$VM.vdi" --size "$DISCO_MB" --format VDI
VBoxManage storageattach "$VM" --storagectl VirtioSCSI --port 0 --device 0 --type hdd --medium "$DIR/$VM.vdi"
VBoxManage storageattach "$VM" --storagectl VirtioSCSI --port 1 --device 0 --type dvddrive --medium "$ISO"
VBoxManage startvm "$VM" --type headless
echo "$VM arrancando desde la ISO. Siguiente: bash freebsd/instalar-por-consola.sh"
