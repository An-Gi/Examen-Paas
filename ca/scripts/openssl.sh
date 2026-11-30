# Elige un OpenSSL de verdad (no LibreSSL) — Estudiante B (Fase 1). Se carga con `source`.
# El enunciado pide OpenSSL. /usr/bin/openssl de macOS es LibreSSL: no entiende varias opciones
# (x509 -ext) y cifra la llave con valores viejos (PBKDF2 con SHA-1). Se usa el de Homebrew.
# Después de cargarlo, `openssl ...` llama al binario elegido. Se puede forzar con OPENSSL=/ruta.
OPENSSL="${OPENSSL:-openssl}"
if "$OPENSSL" version | grep -q LibreSSL; then
  for alt in /opt/homebrew/bin/openssl /usr/local/bin/openssl; do
    [[ -x $alt ]] && ! "$alt" version | grep -q LibreSSL && { OPENSSL=$alt; break; }
  done
  "$OPENSSL" version | grep -q LibreSSL && { echo "Se necesita OpenSSL 3 o más reciente: brew install openssl"; exit 1; }
fi
openssl() { command "$OPENSSL" "$@"; }
