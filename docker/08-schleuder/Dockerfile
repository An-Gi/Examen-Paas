# Schleuder (lista de correo cifrada con OpenPGP) — Estudiante A (Fase 6, extra)
# No hay imagen oficial: se usa el paquete de Debian trixie (Schleuder 5.0.1, arm64), que trae su
# propio Postfix solo para RECIBIR el correo de las listas y pasárselo a "schleuder work".
FROM debian:trixie-slim
RUN apt-get update \
 && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
      schleuder schleuder-cli postfix ca-certificates \
 && rm -rf /var/lib/apt/lists/* \
 # El paquete genera el certificado de la API al instalarse: no se deja dentro de la imagen
 && rm -f /etc/schleuder/schleuder-certificate.pem /etc/schleuder/schleuder-private-key.pem
COPY --chmod=644 postfix-main.cf /etc/postfix/main.cf
COPY --chmod=644 schleuder.yml /etc/schleuder/schleuder.base.yml
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh
# Postfix entrega cada mensaje de una lista a Schleuder (un destinatario por ejecución) y sin chroot:
# dentro de un contenedor el chroot no aísla nada y exigiría copiar resolv.conf y las librerías.
RUN printf '%s\n' \
      'schleuder unix - n n - - pipe' \
      '  flags=DRhu user=schleuder argv=/usr/bin/schleuder work ${recipient}' >> /etc/postfix/master.cf \
 && postconf -F '*/*/chroot = n'
EXPOSE 25
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
