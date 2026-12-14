#!/usr/bin/env bash
# Ejecuta la demostración completa del lab y guarda cada salida real en capturas/.
set -uo pipefail
cd "$(dirname "$0")"
export no_proxy="lab.local,evil.local,10.0.0.5,127.0.0.1,localhost"   # por si usas un proxy
export NO_PROXY="$no_proxy"
OUT=capturas; mkdir -p "$OUT" .run
J="$PWD/.run/cookies.txt"
CC=(--cacert ca.crt)

# 1) Petición y sus headers (lo que envías)
{ echo '$ curl -v https://lab.local/'
  curl -s -v "${CC[@]}" https://lab.local/ -o /dev/null 2>&1 \
    | grep -E '^> ' ; } > "$OUT/01_request.txt"

# 2) Login y Set-Cookie (modo inseguro)
./lab.sh inseguro >/dev/null
{ echo '$ curl -i -d "user=ana&pass=ana123" https://lab.local/login'
  curl -s -i "${CC[@]}" -c "$J" -d 'user=ana&pass=ana123' https://lab.local/login \
    | grep -iE '^HTTP/|^set-cookie'; } > "$OUT/02_setcookie_inseguro.txt"

# 3) La cookie mantiene la sesión
{ echo '$ curl -b cookies.txt https://lab.local/perfil'
  curl -s "${CC[@]}" -b "$J" https://lab.local/perfil | grep -oE 'Perfil de <b>[a-z]*|Saldo: [0-9$,.]*' | sed 's/<b>//'; } > "$OUT/03_perfil.txt"
SID=$(grep sid "$J" | awk '{print $NF}')

# 4) Robo de sesión
{ echo "# El atacante consiguió:  sid=$SID"
  echo '$ curl -H "Cookie: sid=<robada>" https://lab.local/perfil'
  curl -s "${CC[@]}" -H "Cookie: sid=$SID" https://lab.local/perfil | grep -oE 'Perfil de <b>[a-z]*|Saldo: [0-9$,.]*' | sed 's/<b>//'; } > "$OUT/04_robo.txt"

# 5) Secure por HTTP
./lab.sh inseguro >/dev/null
INS=$(curl -s -i "${CC[@]}" -d 'user=ana&pass=ana123' http://lab.local/login | grep -i '^set-cookie' | tr -d '\r')
./lab.sh seguro >/dev/null
{ echo '$ curl -i -d "..." http://lab.local/login      # petición SIN cifrar'
  echo "modo inseguro -> $INS"
  echo "modo seguro   -> (nada: el atributo Secure impide enviarla por HTTP)"; } > "$OUT/05_secure.txt"

# 6) Set-Cookie seguro (tres atributos)
{ echo '$ curl -i -d "user=ana&pass=ana123" https://lab.local/login'
  curl -s -i "${CC[@]}" -d 'user=ana&pass=ana123' https://lab.local/login | grep -i '^set-cookie' | tr -d '\r'; } > "$OUT/06_setcookie_seguro.txt"

./lab.sh inseguro >/dev/null
echo "Listo."; for f in "$OUT"/*.txt; do echo "===== $f"; cat "$f"; echo; done
