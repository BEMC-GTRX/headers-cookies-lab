#!/usr/bin/env python3
"""Local Tech Lab - Headers y Cookies.
App web mínima (solo biblioteca estándar) detrás de nginx.

LAB_MODE=inseguro -> cookie de sesión SIN atributos de seguridad; acepta login por HTTP
LAB_MODE=seguro   -> cookie con HttpOnly; Secure; SameSite=Lax, y por HTTP solo redirige
                     a HTTPS (nunca envía la cookie por un canal sin cifrar)

AVISO: /buscar tiene un XSS reflejado A PROPÓSITO en ambos modos, para mostrar que
HttpOnly impide que JavaScript LEA la cookie aunque exista el fallo. Ojo: el XSS sigue
pudiendo hacer peticiones como la víctima (el navegador adjunta la cookie igual).
Úsalo solo en local.
"""
import html, os, secrets
from http.cookies import SimpleCookie
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

MODE = os.environ.get("LAB_MODE", "inseguro")
USERS = {"ana": "ana123"}          # usuario de prueba del lab
SESSIONS = {}                      # sid -> usuario (en memoria)

def cookie_header(sid):
    if MODE == "seguro":
        return f"sid={sid}; Path=/; HttpOnly; Secure; SameSite=Lax"
    return f"sid={sid}; Path=/"

PAGE = """<!doctype html><html lang="es"><head><meta charset="utf-8">
<title>Banco del Lab</title><style>
body{{font-family:system-ui,sans-serif;background:#0b0f14;color:#e8eef5;max-width:640px;margin:40px auto;padding:0 20px}}
.card{{background:#141c26;border:1px solid #243244;border-radius:14px;padding:22px;margin:16px 0}}
.tag{{display:inline-block;padding:4px 10px;border-radius:99px;font-size:13px;background:{tagbg};color:#0b0f14;font-weight:700}}
input,button{{font-size:16px;padding:8px 10px;border-radius:8px;border:1px solid #243244}}
button{{background:#34d680;border:0;font-weight:700}} code{{color:#40bef5}}</style></head>
<body><h1>Banco del Lab</h1><span class="tag">modo {mode}</span>{body}</body></html>"""

class H(BaseHTTPRequestHandler):
    server_version = "LabApp/1.0"
    sys_version = ""

    def user(self):
        c = SimpleCookie(self.headers.get("Cookie", ""))
        return SESSIONS.get(c["sid"].value) if "sid" in c else None

    def send(self, code, body, extra=()):
        data = PAGE.format(mode=MODE, body=body, tagbg="#34d680" if MODE == "seguro" else "#f25c5c").encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        for k, v in extra:
            self.send_header(k, v)
        self.end_headers()
        if self.command != "HEAD":      # HEAD: solo headers, sin cuerpo
            self.wfile.write(data)

    def por_http_en_modo_seguro(self):
        """En modo seguro, una petición que llegó por HTTP solo recibe una redirección.

        El atributo Secure es una orden para el NAVEGADOR (no enviar la cookie por HTTP y
        rechazar una cookie Secure que llegue por HTTP). No impide que el SERVIDOR mande
        el Set-Cookie por HTTP: eso lo tiene que evitar el propio servidor, como aquí.
        """
        if MODE == "seguro" and self.headers.get("X-Forwarded-Proto") == "http":
            host = self.headers.get("Host", "lab.local")
            # 308 = redirección permanente que conserva el método (POST sigue siendo POST)
            self.send(308, '<div class="card">Usa HTTPS</div>', [("Location", f"https://{host}{self.path}")])
            return True
        return False

    def do_GET(self):
        if self.por_http_en_modo_seguro():
            return
        u = urlparse(self.path)
        if u.path == "/":
            who = self.user()
            body = (f'<div class="card">Hola, <b>{html.escape(who)}</b>. <a href="/perfil">Ver perfil</a></div>' if who else
                    '<div class="card"><form method="post" action="/login">'
                    '<input name="user" placeholder="usuario"> <input name="pass" type="password" placeholder="clave"> '
                    '<button>Entrar</button></form></div>')
            return self.send(200, body)
        if u.path == "/perfil":
            who = self.user()
            if not who:
                return self.send(401, '<div class="card">401 · No te conozco. Inicia sesión.</div>')
            return self.send(200, f'<div class="card">Perfil de <b>{html.escape(who)}</b><br>Saldo: $12,480.00</div>')
        if u.path == "/buscar":
            q = parse_qs(u.query).get("q", [""])[0]
            # XSS reflejado intencional: q se inserta sin escapar
            return self.send(200, f'<div class="card">Resultados para: {q}</div>')
        self.send(404, '<div class="card">404</div>')

    do_HEAD = do_GET                    # para que funcione curl -I

    def do_POST(self):
        if self.por_http_en_modo_seguro():
            return
        if urlparse(self.path).path != "/login":
            return self.send(404, '<div class="card">404</div>')
        n = int(self.headers.get("Content-Length", 0))
        f = parse_qs(self.rfile.read(n).decode())
        user, pw = f.get("user", [""])[0], f.get("pass", [""])[0]
        if USERS.get(user) != pw:
            return self.send(401, '<div class="card">Usuario o clave incorrectos</div>')
        sid = secrets.token_hex(16)
        SESSIONS[sid] = user
        self.send(200, f'<div class="card">Bienvenida, <b>{html.escape(user)}</b>. <a href="/perfil">Ver perfil</a></div>',
                  [("Set-Cookie", cookie_header(sid))])

    def log_message(self, *a):
        pass  # nginx ya registra cada petición

if __name__ == "__main__":
    print(f"App del lab en 127.0.0.1:8000 (modo {MODE})", flush=True)
    ThreadingHTTPServer(("127.0.0.1", 8000), H).serve_forever()
