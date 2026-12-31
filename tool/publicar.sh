#!/usr/bin/env bash
# Publica una versión en GitHub, con la sesión que ya guarda git en este equipo:
#   tool/publicar.sh <versión> <notas.md> <archivo>...
# La etiqueta v<versión> tiene que estar ya subida. Queda en borrador hasta que todo ha llegado entero.
set -euo pipefail
version=$1 notas=$2; shift 2
repo=jorgemilioh/eme_rep
api=https://api.github.com/repos/$repo

datos=$(cygpath -m "$(mktemp)"); trap 'rm -f "$datos"' EXIT

# La clave solo pasa de git a curl: ni se enseña ni se guarda, y no aparece entre los argumentos.
clave=$(printf 'protocol=https\nhost=github.com\n\n' | GCM_INTERACTIVE=never GIT_TERMINAL_PROMPT=0 git credential fill | sed -n 's/^password=//p')
[ -n "$clave" ] || { echo "git no tiene sesión de GitHub en este equipo" >&2; exit 1; }
github() { printf 'header = "Authorization: Bearer %s"\n' "$clave" | curl -sS --fail-with-body -K - -H 'Accept: application/vnd.github+json' "$@"; }
leer() { perl -MJSON::PP -e 'local $/; my $d = decode_json(<STDIN>); print $d->{$ARGV[0]} // ""' "$1"; }

git ls-remote --exit-code origin "refs/tags/v$version" >/dev/null || { echo "Falta subir la etiqueta v$version" >&2; exit 1; }
perl -MJSON::PP -e 'local $/; open my $f, "<:encoding(UTF-8)", $ARGV[1] or die $!;
  print JSON::PP->new->ascii->encode({tag_name => "v$ARGV[0]", name => "Eme Rep $ARGV[0]", body => <$f>, draft => JSON::PP::true})' \
  "$version" "$notas" > "$datos"
nueva=$(github -X POST --data-binary "@$datos" "$api/releases") || { echo "$nueva" >&2; exit 1; }
id=$(leer id <<<"$nueva")

for archivo in "$@"; do
  subido=$(github -X POST -H 'Content-Type: application/octet-stream' --data-binary "@$archivo" \
    "https://uploads.github.com/repos/$repo/releases/$id/assets?name=$(basename "$archivo")") || { echo "$subido" >&2; exit 1; }
  [ "$(leer digest <<<"$subido")" = "sha256:$(sha256sum "$archivo" | cut -d' ' -f1)" ] ||
    { echo "$(basename "$archivo") no ha llegado entero; la versión sigue en borrador" >&2; exit 1; }
  echo "subido: $(basename "$archivo")"
done

github -X PATCH -d '{"draft": false, "make_latest": "true"}' "$api/releases/$id" | leer html_url
echo
