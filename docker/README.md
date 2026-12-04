# 6 servicios con Docker Compose

**Responsables:** Estudiante A (01–03) y Estudiante B (04–06) · **Fase:** 3 · **Rubro:** 30 % (el de mayor peso)

Todos corren en `docker01` (10.10.10.30). Los puertos se publican **solo en esa IP** (tabla en [`docs/convenciones.md`](../docs/convenciones.md)).

| # | Carpeta | Servicio (lista del enunciado) | Resp. | Prueba de demo | Estado |
|---|---|---|---|---|---|
| 1 | `01-dns-bind9` | DNS · BIND9 | A | `dig @10.10.10.30 web01.paas.internal +short` | ✅ responde en `docker01` |
| 2 | `02-ldap` | Linux Domain Controller · LDAP, sincronizado con AD (EC2) | A | Usuario nuevo en el AD → aparece en OpenLDAP (`docker logs ldap_sincronizador`) | 🟨 probado contra el AD real; en `docker01` falta la prueba conjunta con el AD y la VPN |
| 3 | `03-email` | Email Server | A | Correo de usuario1 a usuario2 por Roundcube | ✅ probado en `docker01` con la CA real |
| 4 | `04-owncloud` | OwnCloud | B | Login y subida de un archivo | ✅ |
| — | `90-respaldo-ftp` | Respaldo del FileServer · FTP (perfil `respaldo`) | B | `SERVIDOR=10.10.10.30 probar-montajes.sh ftp` | ✅ respaldo, apagado (no se cuenta, C1) |
| — | `90-respaldo-smb` | Respaldo del FileServer · SMB (perfil `respaldo`) | B | `SERVIDOR=10.10.10.30 probar-montajes.sh smb` | ✅ respaldo, apagado (no se cuenta, C1) |
| — | [`freebsd/`](../freebsd/README.md) | **FileServer · FTP + SMB + NFS en jails de FreeBSD** (`files01`) | B | `probar-montajes.sh todos` desde `web01` | ✅ los tres montajes probados (2026-12-01) |
| 7 | [`07-dhcp`](07-dhcp/README.md) | DHCP · DHCPD (extra), en la red interna `wan-dhcp` | B | `cliente-dhcp` recibe `10.10.20.100` (DORA en `docker logs dhcpd`) | ✅ probado (2026-12-01) |
| 8 | `08-schleuder` | Encrypted Mail List · Schleuder (extra) | A | Correo cifrado a la lista llega re-cifrado a cada miembro | 🟨 probado en el Docker del Mac; falta desplegarlo en `docker01` |
| — | `extras/uptime-kuma` | Panel de apoyo (no se cuenta como servicio) | B | Todos los servicios en verde | ⬜ |

Se montan **ocho servicios del enunciado** para que el 30 % y los extras no dependan de si el profesor cuenta FTP y SMB como uno o como dos ([ADR-0003](../docs/decisiones/0003-alcance-servicios-respuestas-profesor.md)). Prometheus + Grafana (`extras/monitoreo`) ya no es extra: no está en el enunciado.

## Uso

```bash
cd docker
cp .env.example .env               # contraseñas reales desde el gestor compartido
./compose.sh 01-dns-bind9 up -d    # un servicio
./compose.sh todos up -d           # los 6 calificables
./compose.sh 04-owncloud logs -f
```

## Reglas

- **Un servicio por carpeta**, con su `docker-compose.yml` y un encabezado que indica responsable y prueba de demo.
- Contenedores auxiliares (bases de datos, interfaces web) van en la **misma** carpeta y no cuentan como servicio aparte (pregunta #2).
- **Fijar las versiones de las imágenes** (nada de `latest` en la defensa). Las marcadas con `TODO` se fijan en la Fase 3.
- Datos en **volúmenes con nombre**, para que sobrevivan a un `down`/`up`.
- Evitar NFS en contenedor: necesita módulos del kernel y modo privilegiado, y suele fallar.
- El correo solo se entrega dentro de `paas.internal`: `03-email/postfix-main.cf` rebota cualquier destino externo. No se confía en que el ISP bloquee el puerto 25 (en la red de A no lo bloquea).

## Preparar docker01 (una vez, quien llegue primero)

```bash
# En el Mac, desde la raíz del repo: copia docker/ (sin .env) a docker01
bash docker/desplegar.sh
# En docker01 (pide sudo):
sudo bash ~/paas/scripts/vm/ajustes-demo.sh     # swap y sin actualizaciones automáticas (rama F1)
sudo bash ~/paas/docker/instalar-docker.sh      # Docker oficial + Compose; zekken al grupo docker
bash ~/paas/docker/generar-env.sh               # .env con contraseñas aleatorias -> pasarlas al gestor
./compose.sh 04-owncloud up -d                  # y así cada servicio
bash 03-email/crear-cuentas.sh                  # cuentas de correo, ANTES del up de 03-email
./compose.sh 08-schleuder up -d --build         # extra: lista cifrada, DESPUÉS de 03-email (red paas-correo)
# El certificado del correo lo firma B en su Mac antes del desplegar.sh:
#   bash ca/scripts/ca.sh csr mail && bash ca/scripts/ca.sh firmar mail && bash docker/03-email/preparar-tls.sh
```

Prueba de montajes desde otra VM: `bash docker/desplegar.sh web01` y, en `web01`, `sudo bash ~/paas/docker/probar-montajes.sh todos`.

## Preguntas probables en la defensa

- ¿Diferencia entre volumen con nombre y *bind mount*?
- ¿Por qué el puerto 53 se publica solo en 10.10.10.30? (`systemd-resolved`)
- ¿Por qué FTP necesita puertos pasivos y qué es `PUBLICHOST`?
- ¿Qué pasa con los datos si se ejecuta `docker compose down -v`?
