# DHCP (ISC dhcpd) en la red `wan-dhcp` — extra

**Responsable:** Estudiante B · **Fase:** 6 · **Decisión:** [ADR-0003 §3](../../docs/decisiones/0003-alcance-servicios-respuestas-profesor.md) · **Rubro:** extra (+5 % de B)

El enunciado dice que el DHCP "se publicará para la WAN, por lo que este servicio puede estar fuera de la LAN". En `lan-paas` ya responde el DHCP de vmnet (`.2–.9`), y con dos servidores en un segmento gana la primera oferta. Por eso dhcpd sirve en una **red interna de VirtualBox aparte**, `wan-dhcp`, que no tiene ningún otro DHCP.

| Elemento | Valor |
|---|---|
| Red | `wan-dhcp`: red interna de VirtualBox (`intnet`), `10.10.20.0/24` |
| Servidor | contenedor `dhcpd` (`networkboot/dhcpd:1.3.0`, ISC dhcpd 4.4) en `docker01`, `network_mode: host`, escucha solo en `enp0s10` |
| `docker01` en esa red | NIC 3, `enp0s10`, `10.10.20.1/24` fija ([`ip-wan.sh`](ip-wan.sh)) |
| Rango | `10.10.20.100–150`, concesión de 10 min (máx. 2 h) |
| Opciones | puerta de enlace `10.10.20.1`, DNS `10.10.10.30` (BIND), dominio `paas.internal` |
| Cliente | VM `cliente-dhcp`: clon enlazado de la plantilla, 512 MB, **una sola NIC**, en `wan-dhcp` |

El cliente no tiene NAT ni `lan-paas`: si tiene red, es porque se la dio este DHCP. Llega al BIND (`10.10.10.30`) por su puerta de enlace, porque esa IP es del propio `docker01`; `docker01` no reenvía tráfico de `wan-dhcp` hacia la LAN ni hacia Internet.

## Instalación

```bash
# 1. Mac: NIC 3 de docker01 (apagada) y VM cliente
ssh -t zekken@10.10.10.30 'sudo poweroff'
bash docker/07-dhcp/crear-red-wan.sh
# 2. docker01: copiar docker/, IP fija en wan-dhcp, levantar dhcpd y recargar el BIND (ACL nueva)
bash docker/desplegar.sh
ssh -t zekken@10.10.10.30 'sudo bash ~/paas/docker/07-dhcp/ip-wan.sh'
ssh zekken@10.10.10.30 'cd ~/paas/docker && ./compose.sh 07-dhcp up -d && ./compose.sh 01-dns-bind9 restart'
# 3. Mac: arrancar el cliente
VBoxManage startvm cliente-dhcp --type headless
```

`./compose.sh todos up -d` ya incluye `07-dhcp`. Las concesiones quedan en `data/dhcpd.leases` (fuera de git).

## Prueba de la demo

```bash
ssh zekken@10.10.10.30 'docker logs dhcpd 2>&1 | grep DHCP'            # DISCOVER → OFFER → REQUEST → ACK
ssh -J zekken@10.10.10.30 zekken@10.10.20.100 \
  'ip -4 -br addr; ip route; resolvectl query web01.paas.internal'      # IP, ruta y DNS que dio el DHCP
```

El clon nace con el nombre de la plantilla (`ubuntu2604-plantilla`). Para que el log muestre `cliente-dhcp` (una vez, ya hecho el 2026-12-01):

```bash
ssh -t -J zekken@10.10.10.30 zekken@10.10.20.100 'sudo hostnamectl set-hostname cliente-dhcp'
VBoxManage controlvm cliente-dhcp acpipowerbutton    # y después: VBoxManage startvm cliente-dhcp --type headless
```

`networkctl renew` no alcanza: la renovación sigue mandando el nombre viejo, porque `systemd-networkd` lo toma al arrancar el cliente DHCP. Al reiniciar, el DORA nuevo ya lleva `cliente-dhcp`.

**Resultado (2026-12-01):**

| Prueba | Resultado |
|---|---|
| `dhcpd -t` (sintaxis) | Sin errores |
| Log de `dhcpd` al arrancar | `Listening on LPF/enp0s10/…/10.10.20.0/24` |
| Arranque de `cliente-dhcp` | `DHCPDISCOVER` → `DHCPOFFER on 10.10.20.100` → `DHCPREQUEST` → `DHCPACK` |
| `ip -4 -br addr` en el cliente | `enp0s8 10.10.20.100/24` |
| `ip route` en el cliente | `default via 10.10.20.1 … proto dhcp` |
| `networkctl status enp0s8` | `10.10.20.100 (DHCPv4 via 10.10.20.1)` |
| DNS en el cliente | Servidor `10.10.10.30`; `web01.paas.internal` → `10.10.10.20` y PTR de `10.10.10.50` → `files01` |
| `ping 10.10.10.30` desde el cliente | 0 % de pérdida |
| SSH al cliente | Por salto: `ssh -J zekken@10.10.10.30 zekken@10.10.20.100` |
| Nombre del cliente | Después de `hostnamectl` y reiniciar: `DHCPOFFER on 10.10.20.100 to … (cliente-dhcp)` y `DHCPACK … (cliente-dhcp)` |

## Problemas y decisiones

| Tema | Detalle |
|---|---|
| `network_mode: host` | El cliente pide IP con broadcast (`255.255.255.255`) sin tener IP. Un puerto publicado (`-p 67:67/udp`) pasa por el NAT de Docker y el broadcast no llega al contenedor. |
| Solo `enp0s10` | El argumento del contenedor es la interfaz. Si escuchara en `enp0s9`, competiría con el DHCP de vmnet en `lan-paas`. |
| DNS para el cliente | `allow-query` y `allow-recursion` del BIND solo aceptaban la LAN, la VPN y Docker: se agregó `10.10.20.0/24` en `01-dns-bind9/config/named.conf` (archivo de A). |
| NIC 3 sin configurar | Ubuntu le aplicaba la regla genérica de dracut (`zzzz-dracut-default.network`, DHCP). `ip-wan.sh` la fija con netplan, que tiene prioridad. Esa misma regla es la que hace que el clon pida IP sin tocar nada. |
| ISC dhcpd | ISC lo dejó sin mantenimiento en 2022 y recomienda Kea. Se usa porque el enunciado pide "DHCPD". |

## Preguntas probables en la defensa

- ¿Qué es DORA? Discover (broadcast del cliente), Offer (el servidor propone una IP), Request (el cliente la pide, también por broadcast, para que los demás servidores sepan cuál eligió) y Ack (el servidor confirma y empieza la concesión).
- ¿Por qué no en `lan-paas`? Ya hay un DHCP (vmnet). Con dos, gana el que responde primero. Además, el enunciado lo ubica en la WAN.
- ¿Qué hace `authoritative`? El servidor responde DHCPNAK a un cliente que pide una IP que no es de esta red (por ejemplo, una concesión vieja de otra red), y el cliente vuelve a empezar en lugar de esperar.
- ¿Por qué 10 minutos de concesión? Para ver la renovación en la demo: a la mitad (T1) el cliente renueva directamente con el servidor (unicast).
- ¿Cómo se reserva una IP fija? Un bloque `host` con `hardware ethernet <MAC>; fixed-address <IP>;` fuera del rango dinámico.
