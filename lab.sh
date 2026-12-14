#!/usr/bin/env bash
# Local Tech Lab - Headers y Cookies
#   sudo ./lab.sh instalar    prepara IP, hosts, certificados y nginx
#   ./lab.sh inseguro         arranca el banco con la cookie sin proteger
#   ./lab.sh seguro           arranca el banco con la cookie protegida
#   ./lab.sh parar            detiene el banco y el atacante
#   sudo ./lab.sh limpiar     deshace todo lo que hizo instalar
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
IP=10.0.0.5                  # IP del lab: alias en la interfaz loopback (solo tu máquina)
CERTS=/etc/nginx/lab-certs   # CA y certificados del lab
RUN="$DIR/.run"              # pids y registros, dentro de tu carpeta (sin root)

uso() {
  cat <<EOF
Uso:
  sudo $0 instalar    prepara IP, hosts, certificados y nginx
  $0 inseguro         arranca el banco con la cookie sin proteger
  $0 seguro           arranca el banco con la cookie protegida
  $0 parar            detiene el banco y el atacante
  sudo $0 limpiar     deshace todo lo que hizo instalar
EOF
  exit 1
}

necesita_root() { [ "$(id -u)" -eq 0 ] || { echo "Este paso necesita root:  sudo $0 $1"; exit 1; }; }

recargar_nginx() {
  if [ -d /run/systemd/system ]; then systemctl reload-or-restart nginx
  else nginx -s reload 2>/dev/null || nginx; fi
}

instalar() {
  necesita_root instalar
  if ! command -v nginx >/dev/null; then
    echo "Instalando nginx..."
    apt-get update -qq && apt-get install -y -qq nginx >/dev/null
  fi

  echo "[1/5] IP del lab ($IP) en la interfaz loopback"
  ip addr show lo | grep -q " $IP/32" || ip addr add "$IP/32" dev lo

  echo "[2/5] Nombres lab.local y evil.local en /etc/hosts"
  grep -q "lab.local evil.local" /etc/hosts || echo "$IP lab.local evil.local" >> /etc/hosts

  echo "[3/5] CA propia del lab y certificados HTTPS"
  mkdir -p "$CERTS"
  if [ ! -f "$CERTS/ca.crt" ]; then
    # nameConstraints: esta CA solo puede firmar certificados para lab.local y evil.local
    openssl req -x509 -newkey rsa:2048 -nodes -days 365 -subj "/CN=Local Tech Lab CA" \
      -addext "keyUsage=critical,keyCertSign,cRLSign" \
      -addext "nameConstraints=critical,permitted;DNS:lab.local,permitted;DNS:evil.local" \
      -keyout "$CERTS/ca.key" -out "$CERTS/ca.crt" 2>/dev/null
    for h in lab.local evil.local; do
      openssl req -newkey rsa:2048 -nodes -subj "/CN=$h" \
        -keyout "$CERTS/$h.key" -out "$CERTS/$h.csr" 2>/dev/null
      openssl x509 -req -in "$CERTS/$h.csr" -CA "$CERTS/ca.crt" -CAkey "$CERTS/ca.key" \
        -CAcreateserial -days 365 -out "$CERTS/$h.crt" \
        -extfile <(printf 'basicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\nsubjectAltName=DNS:%s\n' "$h") \
        2>/dev/null
    done
    chmod 600 "$CERTS"/*.key
  fi
  install -m 644 "$CERTS/ca.crt" "$DIR/ca.crt"
  if [ -n "${SUDO_UID:-}" ]; then chown "$SUDO_UID:$SUDO_GID" "$DIR/ca.crt"; fi

  echo "[4/5] Configuración de nginx"
  cp "$DIR/nginx/lab.conf" /etc/nginx/conf.d/lab.conf
  nginx -t -q

  echo "[5/5] Recargando nginx"
  recargar_nginx
  echo "Lab instalado: https://lab.local ($IP)"
}

parar() {
  for p in app atacante; do
    f="$RUN/$p.pid"
    [ -f "$f" ] || continue
    pid="$(cat "$f")"
    kill "$pid" 2>/dev/null || true
    for _ in $(seq 30); do kill -0 "$pid" 2>/dev/null || break; sleep 0.1; done
    rm -f "$f"
  done
}

arrancar() {
  ip addr show lo | grep -q " $IP/32" \
    || { echo "Falta la IP del lab (¿reiniciaste?). Ejecuta: sudo $0 instalar"; exit 1; }
  parar
  mkdir -p "$RUN"
  LAB_MODE="$1" nohup python3 "$DIR/app/app.py" >"$RUN/app.out" 2>&1 &
  echo $! >"$RUN/app.pid"
  LAB_RUN="$RUN" nohup python3 "$DIR/app/atacante.py" >"$RUN/atacante.out" 2>&1 &
  echo $! >"$RUN/atacante.pid"
  sleep 0.5
  for p in app atacante; do
    kill -0 "$(cat "$RUN/$p.pid")" 2>/dev/null \
      || { echo "No arrancó $p (¿puerto 8000 o 9000 ocupado?). Revisa $RUN/$p.out"; parar; exit 1; }
  done
  for port in 8000 9000; do
    for _ in $(seq 30); do
      curl -s --noproxy '*' -o /dev/null "http://127.0.0.1:$port/" && break
      sleep 0.1
    done
  done
  echo "Lab en modo $1  ->  https://lab.local"
}

limpiar() {
  necesita_root limpiar
  parar
  rm -f /etc/nginx/conf.d/lab.conf
  if command -v nginx >/dev/null; then recargar_nginx || true; fi
  rm -rf "$CERTS" "$RUN" "$DIR/ca.crt"
  ip addr del "$IP/32" dev lo 2>/dev/null || true
  sed -i '/lab\.local evil\.local/d' /etc/hosts
  echo "Lab eliminado. Si importaste ca.crt en tu navegador, bórrala también."
}

case "${1:-}" in
  instalar)        instalar ;;
  inseguro|seguro) arrancar "$1" ;;
  parar)           parar; echo "Lab detenido" ;;
  limpiar)         limpiar ;;
  *)               uso ;;
esac
