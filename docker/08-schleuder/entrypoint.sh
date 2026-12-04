#!/bin/sh
# Arranque del contenedor de Schleuder — Estudiante A (Fase 6)
# 1. Primer arranque: certificado TLS y clave de la API propios de esta instalación (en el volumen,
#    nunca en la imagen ni en Git).
# 2. Base de datos de Schleuder al día (migraciones idempotentes).
# 3. API en segundo plano (solo localhost: la usa schleuder-cli desde lista.sh).
# 4. Postfix en primer plano: recibe el correo de las listas y se lo pasa a "schleuder work".
set -eu
API=/var/lib/schleuder/api
como_schleuder() { su -s /bin/sh schleuder -c "$*"; }

install -d -o schleuder -g schleuder -m 700 /var/lib/schleuder "$API" /var/lib/schleuder/lists /var/lib/schleuder/logs
[ -s "$API/clave" ] || { como_schleuder 'schleuder new_api_key' > "$API/clave"; chmod 600 "$API/clave"; }

# La clave de la API se agrega a una copia de la configuración base de la imagen
{ cat /etc/schleuder/schleuder.base.yml; printf '  valid_api_keys:\n    - %s\n' "$(cat "$API/clave")"; } \
  > /etc/schleuder/schleuder.yml
chown root:schleuder /etc/schleuder/schleuder.yml
chmod 640 /etc/schleuder/schleuder.yml

[ -s "$API/certificado.pem" ] || como_schleuder 'schleuder cert generate' >/dev/null
# Igual que el postinst de Debian: migraciones desde la carpeta del paquete y sin volcar schema.rb
# ("schleuder install" lo intenta escribir en una carpeta de solo lectura y falla)
como_schleuder 'cd /usr/lib/ruby/vendor_ruby/schleuder && SCHEMA=/dev/null rake db:migrate' >/dev/null

# schleuder-cli (root, dentro del contenedor) confía solo en la huella de este certificado
mkdir -p /root/.schleuder-cli
huella=$(como_schleuder 'schleuder cert fingerprint' | awk '{print $NF}')
umask 077
printf 'host: localhost\nport: 4443\ntls_fingerprint: %s\napi_key: %s\n' "$huella" "$(cat "$API/clave")" \
  > /root/.schleuder-cli/schleuder-cli.yml

como_schleuder 'schleuder-api-daemon' &

exec postfix start-fg
