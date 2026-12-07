#!/usr/bin/env bash
# Genera el reporte de commits para la Autoevaluación (documentación §6).
# Uso: bash scripts/git/reporte-commits.sh > docs/build/commits.md     (o: make commits, que además lo
#      inserta en docs/documentacion.md entre <!-- commits:inicio --> y <!-- commits:fin -->)
# Las identidades de cada integrante (terminal y GitHub web) se unen con .mailmap (%aN).
# Se toma la rama principal (origin/main si existe): es la historia integrada que el profesor revisa.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
REF=$(git rev-parse --verify -q origin/main >/dev/null && echo origin/main || echo HEAD)

echo "Generado el $(date +%F) desde \`$REF\` ($(git rev-parse --short "$REF")). Solo commits propios: no incluye los commits de merge. Las identidades de cada integrante (terminal y GitHub web) se unen con \`.mailmap\`."
echo
echo "### Resumen por integrante"
echo
echo "| Integrante | Commits | Líneas agregadas | Líneas quitadas |"
echo "|---|---:|---:|---:|"
git log "$REF" --format='%aN' | sort -u | while IFS= read -r autor; do
  propios=$(git log "$REF" --no-merges --author="$autor" --use-mailmap --format=%h | wc -l | tr -d ' ')
  read -r mas menos < <(git log "$REF" --no-merges --author="$autor" --use-mailmap --numstat --format= \
    | awk '$1 ~ /^[0-9]+$/ {a += $1; q += $2} END {print a + 0, q + 0}')
  echo "| $autor | $propios | $mas | $menos |"
done
echo
echo "### Historial"
echo
# Guiones de distinto largo: pandoc reparte el ancho de las columnas en esa proporción (el mensaje, más ancho)
echo "| Fecha | Integrante | Commit | Mensaje |"
echo "|----------|-------------|-------|------------------------------------------------------|"
git log "$REF" --no-merges --use-mailmap --date=short --format='%ad|%aN|%h|%s' \
  | sort -t'|' -k1,1r -s \
  | awk -F'|' '{msg = $4; for (i = 5; i <= NF; i++) msg = msg "\\|" $i; printf "| %s | %s | `%s` | %s |\n", $1, $2, $3, msg}'
