# Bitácora — Estudiante B (Alejandro Quesada · @AleQuesada2012)

<!--
  Reglas:
  - Una fila por actividad que impactó directamente el trabajo. Se anota EL MISMO DÍA.
  - Fecha AAAA-MM-DD · actividad en una línea (≤ 120 caracteres) · horas con decimal (0.5 = 30 min) · fase F0–F7.
  - `make horas` suma y valida el formato. Las filas con otra fecha se ignoran.
  Ejemplo: | 2026-11-24 | Red host-only, plantilla Ubuntu 24.04 y 4 clones configurados | 2.0 | F0 |
-->

| Fecha | Actividad | Horas | Fase |
|---|---|---:|---|
| 2026-11-25 | Kick-off (A+B): lectura del enunciado y rúbrica, roles A/B y dominio público examenpaas.tech | 2.0 | F0 |
| 2026-11-25 | Preparación de las máquinas virtuales a partir de la plantilla, configuración de SSH y dependencias | 2.5 | F0 |
| 2026-11-27 | Respuestas del profesor (#2–#9) y ADR-0003: alcance de servicios y extras | 0.5 | F0 |
| 2026-11-27 | CA con OpenSSL, MySQL en db01 y WordPress en web01 (HTTP/HTTPS), con pruebas | 1.5 | F1 |
| 2026-11-27 | Diagnóstico de falta de memoria en db01, ajustes de estabilidad y snapshots fase1-ok | 0.5 | F1 |
| 2026-11-27 | Docker en docker01; OwnCloud, FTP y SMB con montajes rclone/cifs probados desde web01 | 1.0 | F3 |
| 2026-11-27 | k3s en k8s01 y WordPress con la base de db01; pruebas de escalado y autorrecuperación | 1.0 | F4 |
| 2026-11-27 | Router Linksys E1200 V2 (DD-WRT) en la red del TEC para la defensa, con pruebas de salida y documentación | 1.0 | F7 |
| 2026-11-30 | Revisión del PR #12 (correo) en docker01 con la CA real: mail.crt, suplantación por el 25, permisos y LibreSSL | 2.0 | F3 |
| 2026-11-30 | DNS de las VMs fijo en el reenviador del NAT de VirtualBox (dns-nat.sh), con pruebas tras reiniciar | 0.33 | F0 |
| 2026-11-30 | Revisión del PR #13 (LDAP + AD): conflictos, permisos en docker01, borrado masivo del sincronizador y subredes | 1.5 | F3 |
| 2026-12-01 | FileServer en FreeBSD: spike de files01 (15.1 arm64), jails ftp/smb/nfs y montajes probados desde web01 | 2.0 | F3 |
| 2026-12-01 | Sesión de pruebas conjunta (A y B): VPN en web01 y docker01, sincronización AD → LDAP en Docker y demás servicios | 3.0 | F3 |
| 2026-12-01 | Extra DHCP: red interna wan-dhcp, 3.ª NIC de docker01, dhcpd en 07-dhcp y VM cliente-dhcp probada | 1.0 | F6 |
| 2026-12-02 | Router DD-WRT: sitios del TEC sin resolver (No DNS Rebind), DHCP recuperado, Telnet apagado y documentación | 1.0 | F7 |
| 2026-12-02 | Chequeo previo a la defensa (chequeo-previo.sh), guion con 6 VMs y audio apagado en las VMs (caída de VBox) | 0.5 | F7 |
| 2026-12-04 | Ensayo general de la defensa (ensayo-general.md), estado del README y pendientes; revisión de los PR #21 y #22 | 0.5 | F7 |
| 2026-12-06 | Pruebas finales | 3.0 | F7 |
