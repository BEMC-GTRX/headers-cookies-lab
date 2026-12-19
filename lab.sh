#!/usr/bin/env bash
# Local Tech Lab - Headers y Cookies
#   sudo ./lab.sh instalar    prepara IP, hosts, certificados y nginx
#   ./lab.sh inseguro         arranca el banco con la cookie sin proteger   (SIN sudo)
#   ./lab.sh seguro           arranca el banco con la cookie protegida     (SIN sudo)
#   ./lab.sh parar            detiene el banco y el atacante
#   sudo ./lab.sh limpiar     deshace todo lo que hizo instalar
set -euo pipefail
DIR="$(cd "$(dirname "$0")" && pwd)"
IP=10.0.0.5                  # IP del lab: una IP PRIVADA (RFC 1918), no de loopback.
                             # Se añade como alias en la interfaz "lo" para que exista
                             # solo dentro de tu máquina. (Loopback es 127.0.0.0/8.)
CERTS=/etc/nginx/lab-certs   # CA y certificados del lab
# nginx escucha solo en $IP. Tras reiniciar, el alias desaparece y nginx no podría
# arrancar (bind() ... Cannot assign requested address); este servicio de systemd
# lo vuelve a crear antes de que arranque nginx.
UNIDAD=/etc/systemd/system/lab-local-ip.service
RUN="$DIR/.run"              # pids y registros, dentro de tu carpeta (sin root)

uso() {
  cat <<EOF
Uso:
  sudo $0 instalar    prepara IP, hosts, certificados y nginx
  $0 inseguro         arranca el banco con la cookie sin proteger (sin sudo)
  $0 seguro           arranca el banco con la cookie protegida (sin sudo)
  $0 parar            detiene el banco y el atacante
  sudo $0 limpiar     deshace todo lo que hizo instalar
EOF
  exit 1
}

necesita_root() { [ "$(id -u)" -eq 0 ] || { echo "Este paso necesita root:  sudo $0 $1"; exit 1; }; }

# La app es vulnerable a propósito (XSS): nunca la ejecutes como root.
sin_root() {
  if [ "$(id -u)" -eq 0 ]; then
    echo "No uses sudo para '$1': la app vulnerable no debe correr como root."
    echo "Ejecuta:  $0 $1"
    exit 1
  fi
}

# Quita la línea del lab de /etc/hosts. Se reescribe "en el sitio" (cat >) en vez de sed -i,
# que falla cuando /etc/hosts es un montaje (Docker, algunos contenedores).
quitar_hosts() {
  local tmp; tmp="$(mktemp)"
  grep -v 'lab\.local evil\.local' /etc/hosts >"$tmp" || true
  cat "$tmp" >/etc/hosts; rm -f "$tmp"
}

recargar_nginx() {
  if [ -d /run/systemd/system ]; then systemctl reload-or-restart nginx
  else nginx -s reload 2>/dev/null || nginx; fi
}

instalar() {
  necesita_root instalar
  faltan=()
  for p in nginx:nginx python3:python3 openssl:openssl curl:curl ip:iproute2; do
    command -v "${p%%:*}" >/dev/null || faltan+=("${p##*:}")
  done
  if [ ${#faltan[@]} -gt 0 ]; then
    echo "Instalando: ${faltan[*]}"
    apt-get update -qq && apt-get install -y -qq "${faltan[@]}" >/dev/null
  fi

  echo "[1/5] IP del lab ($IP) como alias en la interfaz lo"
  # Si tu red ya usa 10.0.0.x, mientras el lab esté instalado tu equipo no podrá
  # hablar con el aparato real que tenga la IP 10.0.0.5 (el kernel la cree propia).
  if ip -4 route show to match "$IP" | grep -v '^default' | grep -vq ' dev lo'; then
    echo "  AVISO: tu red incluye $IP. Mientras el lab esté instalado no podrás llegar"
    echo "         al equipo real que tenga esa IP. Al terminar: sudo $0 limpiar"
  fi
  ip addr show lo | grep -q " $IP/32" || ip addr add "$IP/32" dev lo
  if [ -d /run/systemd/system ]; then
    cat >"$UNIDAD" <<EOF
[Unit]
Description=IP del Local Tech Lab ($IP en lo)
Before=nginx.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=-$(command -v ip) addr add $IP/32 dev lo

[Install]
WantedBy=multi-user.target nginx.service
EOF
    systemctl daemon-reload
    systemctl enable -q "$(basename "$UNIDAD")"
  fi

  echo "[2/5] Nombres lab.local y evil.local en /etc/hosts -> $IP"
  quitar_hosts
  echo "$IP lab.local evil.local" >> /etc/hosts

  echo "[3/5] CA propia del lab y certificados HTTPS"
  mkdir -p "$CERTS"
  if [ ! -f "$CERTS/ca.crt" ]; then
    # nameConstraints: esta CA solo puede firmar certificados para lab.local, evil.local
    # y sus subdominios (por ejemplo x.lab.local). Para cualquier otro dominio, falla.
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
  echo "Siguiente paso, SIN sudo:  $0 inseguro"
}

parar() {
  [ -d "$RUN" ] || return 0
  for p in app atacante; do
    f="$RUN/$p.pid"
    [ -f "$f" ] || continue
    pid="$(cat "$f")"
    if ! kill "$pid" 2>/dev/null && ps -p "$pid" >/dev/null 2>&1; then
      echo "No puedo detener $p (pid $pid): lo arrancó otro usuario (¿con sudo?)."
      echo "Ejecuta una vez:  sudo $0 parar   y vuelve a arrancar SIN sudo."
      exit 1
    fi
    for _ in $(seq 30); do ps -p "$pid" >/dev/null 2>&1 || break; sleep 0.1; done
    rm -f "$f" 2>/dev/null || { echo "No puedo borrar $f (es de root). Ejecuta: sudo $0 parar"; exit 1; }
  done
}

arrancar() {
  sin_root "$1"
  ip addr show lo | grep -q " $IP/32" \
    || { echo "Falta la IP del lab (¿reiniciaste?). Ejecuta: sudo $0 instalar"; exit 1; }
  grep -q "^$IP lab.local evil.local" /etc/hosts && [ -f /etc/nginx/conf.d/lab.conf ] \
    || { echo "El lab no está instalado. Ejecuta: sudo $0 instalar"; exit 1; }
  parar
  if [ -d "$RUN" ] && [ ! -w "$RUN" ]; then
    echo "La carpeta $RUN es de root (quedó de un arranque con sudo). Arréglalo con:"
    echo "  sudo $0 parar && sudo rm -rf \"$RUN\""
    exit 1
  fi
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
  parar || true
  rm -f /etc/nginx/conf.d/lab.conf
  if [ -f "$UNIDAD" ]; then
    systemctl disable -q "$(basename "$UNIDAD")" 2>/dev/null || true
    rm -f "$UNIDAD"; systemctl daemon-reload || true
  fi
  if command -v nginx >/dev/null; then recargar_nginx || true; fi
  rm -rf "$CERTS" "$RUN" "$DIR/ca.crt"
  ip addr del "$IP/32" dev lo 2>/dev/null || true
  quitar_hosts
  echo "Lab eliminado. Si importaste ca.crt en tu navegador, bórrala también."
}

case "${1:-}" in
  instalar)        instalar ;;
  inseguro|seguro) arrancar "$1" ;;
  parar)           parar; echo "Lab detenido" ;;
  limpiar)         limpiar ;;
  *)               uso ;;
esac
