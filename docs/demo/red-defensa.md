# Red de la defensa: Linksys E1200 V2 con DD-WRT

El profesor permitió usar un punto de acceso propio (pregunta #7 de [`preguntas-profesor.md`](../preguntas-profesor.md)). Con el router del grupo, la demo no depende del Wi-Fi de la universidad: el Mac y el teléfono quedan en una red privada nuestra, y lo único que se usa del TEC es la salida a Internet por el cable.

Probado en la red del TEC (cable de pared) el 2026-11-27.

## Topología

```text
Toma de pared TEC (DHCP 172.30.16.0/20, DNS del TEC)
        │ cable
   [WAN] Linksys E1200 V2 · DD-WRT · NAT
        │ 192.168.50.1/24
        ├── LAN 1 (cable) ── Mac anfitrión (adaptador USB, 192.168.50.x)
        │                      ├── VirtualBox host-only 10.10.10.0/24 (db01, web01, docker01, k8s01, files01)
        │                      ├── VirtualBox red interna wan-dhcp 10.10.20.0/24 (cliente-dhcp, DHCP de docker01)
        │                      └── VirtualBox NAT de cada VM → sale por el Mac → router
        └── Wi-Fi 2.4 GHz WPA2-AES ── teléfono (cliente OpenVPN TUN)
                                         │
                       Internet ── EC2 (OpenVPN, Nginx, cms.examenpaas.tech)
```

- **El Mac va por cable** a LAN 1: es más estable que el Wi-Fi en un aula llena.
- **192.168.50.0/24** no choca con nada del proyecto: ni el TEC (172.30.x, DNS en 172.20.10.x), ni las VMs (10.10.10.0/24), ni las VPN (10.8.0.0/24 y 10.9.0.0/24), ni el 192.168.1.0/24 que traen casi todos los routers y hotspots.
- Hay doble NAT (router + TEC). OpenVPN sale como cliente hacia la EC2, así que no hace falta abrir ningún puerto entrante.

## Configuración en DD-WRT

La clave del panel de administración y la del Wi-Fi están en el gestor de contraseñas del grupo; no se versionan.

| Pantalla | Opción | Valor |
|---|---|---|
| Setup → Basic Setup | WAN Connection Type | Automatic Configuration – DHCP |
| | Router IP / máscara | `192.168.50.1` / `255.255.255.0` |
| | DHCP Server | Activado, desde `192.168.50.100`, 50 direcciones |
| | Static DNS | Vacío: usa el DNS que entrega el TEC por la WAN |
| | Time Zone | America/Costa_Rica |
| Setup → MAC Address Clone | WAN MAC | Solo si la toma no da IP al router: la MAC del adaptador USB del Mac (`ifconfig en7`), que la toma ya acepta. Con la MAC clonada, el adaptador no se conecta a la pared al mismo tiempo |
| Wireless → Basic Settings | Modo / red | AP, Mixed |
| | Canal / ancho | **1**, 20 MHz (el 6, 9, 11 y 13 estaban ocupados en el aula) |
| Wireless → Wireless Security | Seguridad | WPA2 Personal, solo **AES** (sin TKIP) |
| Administration → Management | Remote Management | Desactivado |
| | Info Site | Protegido con contraseña |
| Services → Services | Telnet | **Desactivado** (2026-12-02) |
| | No DNS Rebind | **Desactivado**: el DNS del TEC da IPs privadas a sus propios sitios (ver [Sitios del TEC que no resuelven](#sitios-del-tec-que-no-resuelven-2026-12-02)) |
| | Additional DNSMasq Options | Vacío: esta versión de dnsmasq no acepta `rebind-domain-ok` |
| NAT/QoS → UPnP | UPnP | Desactivado |

El E1200 V2 solo tiene 2.4 GHz. El día de la defensa se vuelve a mirar qué canales están libres en el aula (*Status → Wireless → Site Survey*) y se cambia a 1, 6 u 11, el que tenga menos redes.

## Pruebas (2026-11-27, desde el Mac por LAN 1)

| Prueba | Comando | Resultado |
|---|---|---|
| IP y ruta por defecto | `route -n get default`, `ipconfig getpacket en7` | `192.168.50.103`, gateway y DNS `192.168.50.1` |
| Latencia al router / a Internet | `ping 192.168.50.1`, `ping 1.1.1.1` | ~1 ms / ~57 ms |
| DNS | `dig +short wordpress.org` | Resuelve |
| Salida TCP | `nc -z portquiz.net 22 80 443 1194` | Los cuatro abiertos: OpenVPN en TCP 1194 sale sin el plan de TCP 443 |
| HTTPS | `curl https://wordpress.org/` | 200 |
| Internet desde una VM (NAT de VirtualBox) | En web01: `curl http://ports.ubuntu.com/` | 200; la VM recibe `192.168.50.1` como DNS |
| Panel del router desde la LAN | `curl http://192.168.50.1/` | 401 (pide clave) |
| Telnet del router | `nc -z 192.168.50.1 23` | **Abierto**: hay que desactivarlo. Desactivado y comprobado cerrado el 2026-12-02 |

## Sitios del TEC que no resuelven (2026-12-02)

**Síntoma:** detrás del router, `tecdigital.tec.ac.cr`, `www.tec.ac.cr` y `tec.ac.cr` daban `dnsNotFound` en Firefox. El resto de Internet funcionaba.

**Causa:** el DNS del TEC (`172.20.10.15`) responde distinto según quién pregunte: a los equipos del campus les da la **IP privada** de sus sitios (`tecdigital` → `10.0.1.100`, `www` → `10.0.1.55`), y el DNS público da la IP pública (`201.204.122.10`). La opción **No DNS Rebind** de DD-WRT (`stop-dns-rebind` en dnsmasq) descarta toda respuesta de afuera que apunte a una IP privada. Es una protección contra *DNS rebinding*: que una página externa use el DNS para llegar a equipos de la red local. El router devolvía `NOERROR` sin ninguna dirección, y Firefox lo muestra como `dnsNotFound`.

| Pregunta | Respuesta |
|---|---|
| `dig tecdigital.tec.ac.cr @172.20.10.15` (DNS del TEC) | `10.0.1.100` |
| `dig tecdigital.tec.ac.cr @1.1.1.1` (DNS público) | `201.204.122.10` |
| `dig tecdigital.tec.ac.cr @192.168.50.1` (router, antes) | `NOERROR` sin respuesta |
| `dig 10.0.1.77.nip.io @192.168.50.1` (nombre de prueba que apunta a una IP privada) | Vacío por el router, `10.0.1.77` por el TEC: confirma el filtro |

Las dos IPs del servidor responden desde detrás del router (HTTPS 302), así que el problema era solo el DNS.

**Lo que no funcionó:** dejar el filtro y exceptuar los dominios del TEC con `rebind-domain-ok=/tec.ac.cr/itcr.ac.cr/` en *Additional DNSMasq Options*. La sintaxis es correcta, pero la versión de dnsmasq de este firmware no reconoce la opción: dnsmasq no arrancó y, como en DD-WRT hace a la vez de **DNS y DHCP**, el router dejó de dar ambos. El Mac quedó con una IP autoasignada (`169.254.x.x`) y el puerto 53 del router cerrado.

**Solución:** borrar esa línea y desactivar **No DNS Rebind** (*Services → Services*), con **Save** y después **Apply Settings** (solo Save no reinicia dnsmasq). Comprobación:

```bash
dig +short tecdigital.tec.ac.cr @192.168.50.1    # 10.0.1.100
```

Después, vaciar la caché de DNS de Firefox en `about:networking#dns`.

**Riesgo aceptado:** sin el filtro, una página maliciosa podría intentar alcanzar equipos de `192.168.50.0/24` (como el panel del router) por DNS rebinding. La red solo la usamos nosotros durante la defensa y el panel pide clave.

### Si el router deja de dar IP

Pasa si dnsmasq no arranca, por ejemplo por una opción que no reconoce. El panel web sigue respondiendo; solo hay que llegar a él con una IP fija:

```bash
sudo ipconfig set en7 MANUAL 192.168.50.10 255.255.255.0    # por Wi-Fi del router: en0
```

Abrir `http://192.168.50.1` (sin `https`: el router no tiene HTTPS), corregir y aplicar, y volver al DHCP con `sudo ipconfig set en7 DHCP`. Con Telnet apagado y sin SSH, **el panel web es la única entrada**; si se pierde la clave, solo queda el reset de fábrica.

En *Administration → Commands*, el shell del router (BusyBox) no acepta `head -1` (usar `head -n 1`), y el formulario rompe los comandos con `&`: para ver errores, `comando 2>/tmp/err.txt; cat /tmp/err.txt` en lugar de `2>&1`.

## Para la Central Telefónica

Usa el mismo router. Si un teléfono o la central se conecta por un **nombre** que resuelve a una IP privada (un servidor del TEC en `10.x` o la central en `192.168.50.x`), ahora funciona porque el filtro está apagado. Si se conectan por IP, el DNS no interviene.

## Pendiente

- [x] **B:** desactivar Telnet en *Services → Services → Telnet* y comprobar que `nc -z 192.168.50.1 23` falla (2026-12-02).
- [ ] **B:** en *Administration → Management*, revisar que el panel web se pueda abrir desde el Wi-Fi del router (opción de acceso web inalámbrico) y probarlo una vez sin el cable.
- [ ] **A:** probar **UDP 1194** detrás del router contra la EC2 (`portquiz.net` solo prueba TCP). Si UDP no sale, el plan B es OpenVPN en TCP 1194, que sí sale.
- [ ] **A:** ~~`examenpaas.tech` todavía usa los servidores DNS por defecto de name.com~~. Al 2026-12-02 el registro `.tech` ya delega la zona a `ns1`/`ns2.examenpaas.tech` → `13.58.25.199` (BIND de la EC2). Con la EC2 apagada el dominio no resuelve desde ningún lado (ni `1.1.1.1`); falta probarlo con la EC2 encendida, detrás del router.
- [ ] Probar el teléfono conectado al Wi-Fi del router con el perfil VPN cargado.
- [ ] El día de la defensa: apagar el Wi-Fi del TEC en el Mac (o bajarlo en el orden de servicios) para que todo salga por el router. Aunque el adaptador USB esté primero en el orden, el 2026-12-02 el Mac usaba la ruta y el DNS de wTEC: probar todo una vez con el Wi-Fi apagado.
