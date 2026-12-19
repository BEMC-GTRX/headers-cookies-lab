#!/usr/bin/env bash
# Ejecuta la demostración completa del lab y guarda cada salida real en capturas/.
# Cada captura muestra el comando EXACTO que se ejecutó (puedes copiarlo y pegarlo).
# Uso (SIN sudo, con el lab ya instalado):  ./demo.sh
set -uo pipefail
cd "$(dirname "$0")"
if [ "$(id -u)" -eq 0 ]; then echo "Ejecuta ./demo.sh sin sudo."; exit 1; fi
[ -f ca.crt ] || { echo "Falta ca.crt. Ejecuta primero: sudo ./lab.sh instalar"; exit 1; }
export no_proxy="lab.local,evil.local,10.0.0.5,127.0.0.1,localhost"   # por si usas un proxy
export NO_PROXY="$no_proxy"
OUT=capturas; mkdir -p "$OUT"
rm -f cookies.txt cookies_seguro.txt

modo() { ./lab.sh "$1" >/dev/null || { echo "No pude arrancar el modo $1 (mira el mensaje de ./lab.sh $1)"; exit 1; }; }
# cap ARCHIVO 'comando' ['filtro']: guarda "$ comando" y su salida real (filtrada) en capturas/
cap() {
  local f="$OUT/$1" cmd="$2" filtro="${3:-cat}"
  { echo "\$ $cmd"; bash -c "$cmd" 2>&1 | tr -d '\r' | bash -c "$filtro"; } >>"$f"
}
for f in 01_request 02_setcookie_inseguro 03_perfil 04_robo 05_secure 06_setcookie_seguro; do : >"$OUT/$f.txt"; done

modo inseguro

# 1) La petición y sus headers (líneas que empiezan por "> ": lo que TÚ envías)
cap 01_request.txt 'curl -v --cacert ca.crt https://lab.local/ -o /dev/null' "grep -E '^> '"

# 2) Login y Set-Cookie (modo inseguro). -c guarda la cookie en cookies.txt
cap 02_setcookie_inseguro.txt 'curl -i --cacert ca.crt -c cookies.txt -d "user=ana&pass=ana123" https://lab.local/login' "grep -iE '^HTTP/|^set-cookie'"

# 3) La cookie mantiene la sesión. -b envía la cookie guardada en cookies.txt
cap 03_perfil.txt 'curl -s --cacert ca.crt -b cookies.txt https://lab.local/perfil' "grep -oE 'Perfil de <b>[a-z]*|Saldo: [0-9\$,.]*' | sed 's/<b>//'"

# 4) Robo de sesión: solo con el valor de la cookie, sin usuario ni contraseña
SID=$(awk '$6=="sid"{print $7}' cookies.txt)
echo "# El atacante consiguió:  sid=$SID" >"$OUT/04_robo.txt"
cap 04_robo.txt "curl -s --cacert ca.crt -H 'Cookie: sid=$SID' https://lab.local/perfil" "grep -oE 'Perfil de <b>[a-z]*|Saldo: [0-9\$,.]*' | sed 's/<b>//'"

# 5) Secure y HTTP
echo "# a) MODO INSEGURO, login por HTTP: la cookie viaja en claro" >>"$OUT/05_secure.txt"
cap 05_secure.txt 'curl -s -i -d "user=ana&pass=ana123" http://lab.local/login' "grep -iE '^HTTP/|^set-cookie'"
modo seguro
echo "# b) MODO SEGURO, login por HTTP: el servidor no da cookie, solo redirige a HTTPS" >>"$OUT/05_secure.txt"
cap 05_secure.txt 'curl -s -i -d "user=ana&pass=ana123" http://lab.local/login' "grep -iE '^HTTP/|^location|^set-cookie'"
echo "# c) Lo que hace Secure en el CLIENTE: con la cookie guardada por HTTPS," >>"$OUT/05_secure.txt"
echo "#    una petición por HTTP no la envía (no aparece ninguna línea '> Cookie:')" >>"$OUT/05_secure.txt"
cap 05_secure.txt 'curl -s --cacert ca.crt -c cookies_seguro.txt -d "user=ana&pass=ana123" https://lab.local/login -o /dev/null && grep -c sid cookies_seguro.txt' 'sed "s/^/cookies guardadas: /"'
cap 05_secure.txt 'curl -s -v -b cookies_seguro.txt http://lab.local/perfil -o /dev/null' "grep -iE '^> (GET|Cookie)' || echo '(sin header Cookie)'"
cap 05_secure.txt 'curl -s -v --cacert ca.crt -b cookies_seguro.txt https://lab.local/perfil -o /dev/null' "grep -iE '^> (GET|Cookie)' | sed -E 's/(sid=)[0-9a-f]+/\1.../'"

# 6) Set-Cookie seguro (tres atributos)
cap 06_setcookie_seguro.txt 'curl -s -i --cacert ca.crt -d "user=ana&pass=ana123" https://lab.local/login' "grep -i '^set-cookie'"

modo inseguro
echo "Listo (el lab queda en modo inseguro)."
for f in "$OUT"/*.txt; do echo "===== $f"; cat "$f"; echo; done
