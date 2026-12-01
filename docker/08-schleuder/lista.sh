#!/usr/bin/env bash
# Administración de las listas cifradas de Schleuder — Estudiante A (Fase 6)
# Uso (en docker01, con 08-schleuder arriba):
#   bash 08-schleuder/lista.sh crear     <lista> <usuario-admin> <llave-publica.asc>
#   bash 08-schleuder/lista.sh suscribir <lista> <usuario>       <llave-publica.asc>
#   bash 08-schleuder/lista.sh ver       <lista>
# <lista> y <usuario> sin dominio: "cifrada" = cifrada@listas.paas.internal, "usuario2" = usuario2@paas.internal.
# La llave pública de cada miembro se exporta desde Roundcube (Configuración > Llaves > Exportar).
# "crear" deja la llave pública de la lista en <lista>.asc: los miembros la importan para escribirle cifrado
# (también la devuelve un correo vacío a <lista>-sendkey@listas.paas.internal).
# Usa schleuder-cli dentro del contenedor: la API de Schleuder no se publica fuera de él.
set -euo pipefail
DOMINIO=${DOMINIO_LAN:-paas.internal}
cli() { docker exec -i schleuder schleuder-cli "$@"; }

# Copia la llave al contenedor (por stdin: el archivo puede estar en cualquier carpeta del anfitrión) y
# deja en $huella la de su llave principal. schleuder-cli 0.1.0 no la deduce sola cuando la llave trae
# subllave de cifrado ("contains more than one key") y suscribiría al miembro SIN llave.
copiar_llave() {
  [[ -f $1 ]] || { echo "No existe la llave $1"; exit 1; }
  grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$1" || { echo "$1 no es una llave pública OpenPGP en ASCII"; exit 1; }
  docker exec -i schleuder sh -c 'umask 077; cat > /tmp/llave.asc' < "$1"
  huella=$(docker exec schleuder gpg --batch --with-colons --import-options show-only --import /tmp/llave.asc 2>/dev/null \
           | awk -F: '$1 == "pub" {p = 1} p && $1 == "fpr" {print $10; exit}')
  [[ -n $huella ]] || { echo "No se pudo leer la huella de $1"; exit 1; }
}

accion=${1:?Uso: lista.sh crear|suscribir|ver <lista> ...}
lista="${2:?falta la lista}@listas.$DOMINIO"
case $accion in
  crear)
    admin="${3:?falta el usuario administrador}@$DOMINIO"
    copiar_llave "${4:?falta la llave pública del administrador}"
    cli lists new "$lista" "$admin" /tmp/llave.asc | grep -v fingerprint || true
    cli subscriptions set "$lista" "$admin" fingerprint "$huella" >/dev/null
    # schleuder-cli keys export solo muestra un resumen: la llave se exporta del llavero de la lista
    huella_lista=$(cli lists show "$lista" fingerprint | tr -d '[:space:]')
    docker exec schleuder su -s /bin/sh schleuder -c \
      "gpg --homedir /var/lib/schleuder/lists/listas.$DOMINIO/${2} --armor --export $huella_lista" > "${2}.asc"
    echo "Lista $lista creada (llave $huella_lista). Llave pública de la lista: ${2}.asc"
    ;;
  suscribir)
    miembro="${3:?falta el usuario}@$DOMINIO"
    copiar_llave "${4:?falta la llave pública del miembro}"
    # "keys import" de schleuder-cli 0.1.0 falla con Schleuder 5: la llave se importa al suscribir
    # (con el archivo) y la huella se fija después, igual que con el administrador
    cli subscriptions new "$lista" "$miembro" /tmp/llave.asc | grep -v fingerprint || true
    cli subscriptions set "$lista" "$miembro" fingerprint "$huella" >/dev/null
    ;;
  ver)
    cli subscriptions list "$lista"
    ;;
  *)
    echo "Acción desconocida: $accion (crear|suscribir|ver)"; exit 1
    ;;
esac
