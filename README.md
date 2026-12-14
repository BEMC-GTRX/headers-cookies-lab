# Headers y Cookies — Local Tech Lab

Laboratorio práctico para entender, **viéndolo de verdad**, qué son los headers HTTP, qué es una cookie de sesión, cómo se roba una sesión y cómo se defiende con los atributos `HttpOnly`, `Secure` y `SameSite`.

Montas un `nginx` con HTTPS y una pequeña app "banco" con login. Tiene dos modos (**inseguro** y **seguro**) para que ataques el primero y lo arregles con el segundo.

> ⚠️ **Uso ético.** Todo corre en tu propia máquina (`lab.local`, IP de loopback `10.0.0.5`) y no sale a internet. Practica estas técnicas **solo en tus propios laboratorios o con permiso por escrito**. El XSS reflejado de `/buscar` es intencional y está aislado en este lab.

---

## Requisitos

- Linux (probado en Debian/Ubuntu/Parrot)
- `nginx`, `python3` (solo biblioteca estándar), `openssl`, `curl`
- Permisos de `root` (crea un alias de IP, edita `/etc/hosts` y certificados)

## Instalación y uso

```bash
sudo ./lab.sh instalar     # IP del lab, /etc/hosts, CA propia + certificados, config de nginx
sudo ./lab.sh inseguro     # arranca la app en modo inseguro (cookie sin atributos)
sudo ./lab.sh seguro       # arranca la app en modo seguro (HttpOnly; Secure; SameSite=Lax)
sudo ./lab.sh parar        # detiene la app y el atacante
sudo ./lab.sh limpiar      # deshace todo (IP, hosts, config)
```

Como el lab trae su **propia CA** (`ca.crt`), puedes usar `curl` sin `-k`:

```bash
export no_proxy="lab.local,evil.local,10.0.0.5"   # si estás tras un proxy
curl --cacert ca.crt https://lab.local/
```

Credenciales de prueba: usuaria **`ana`**, clave **`ana123`**.

### Confiar la CA del lab en el navegador (opcional)

Para abrir `https://lab.local` sin la advertencia de certificado, importa `ca.crt` como autoridad de confianza:

- **Firefox:** Ajustes → Privacidad y seguridad → Certificados → Ver certificados → Autoridades → Importar → marca "Confiar para identificar sitios web".
- **Chrome/Chromium (Linux):** usa el almacén NSS del sistema:
  ```bash
  sudo apt install libnss3-tools
  certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "Local Tech Lab CA" -i ca.crt
  ```
  (o `chrome://settings/certificates` → Administrar certificados → Autoridades → Importar).

La CA del lab lleva una **restricción de nombres** (`nameConstraints`): solo puede firmar certificados para `lab.local` y `evil.local`, así que importarla no te expone a que falsifique otros sitios. Al terminar, `sudo ./lab.sh limpiar` y borra la CA del navegador.

> Si prefieres no tocar el navegador, todo el lab funciona por terminal con `curl --cacert ca.crt`.

## Demostración guiada

```bash
sudo ./lab.sh inseguro
./demo.sh        # ejecuta los 6 pasos y guarda cada salida real en capturas/
```

### 1. La petición y sus headers
```bash
curl -v https://lab.local/
#  > GET / HTTP/1.1
#  > Host: lab.local
#  > User-Agent: curl/8.5.0
#  > Accept: */*
```
Las líneas con `>` son los **headers que tú envías**.

### 2. La respuesta: `Set-Cookie`
```bash
curl -i -d "user=ana&pass=ana123" https://lab.local/login
#  HTTP/1.1 200 OK
#  Set-Cookie: sid=...; Path=/          <- modo inseguro
```

### 3. La cookie mantiene la sesión
```bash
curl -b cookies.txt https://lab.local/perfil
#  Perfil de ana / Saldo: $12,480.00
```
HTTP no tiene memoria: la cookie es la "pulsera" que te identifica en cada petición.

### 4. Secuestro de sesión
```bash
curl -H "Cookie: sid=<robada>" https://lab.local/perfil
#  Perfil de ana / Saldo: $12,480.00   <- sin usuario ni contraseña
```
Para el servidor, **esa cookie eres tú**.

### 5. Defensa `HttpOnly` (navegador)
En la consola del navegador, en `https://lab.local/` tras iniciar sesión:
```js
document.cookie
// modo inseguro -> "sid=..."   (JavaScript la lee: un XSS la roba)
// modo seguro   -> ""          (HttpOnly: JavaScript ya no puede verla)
```

### 6. Defensa `Secure`
```bash
curl -i -d "user=ana&pass=ana123" http://lab.local/login   # SIN cifrar
# inseguro -> la cookie viaja en claro
# seguro   -> no se envía: Secure la limita a HTTPS
```

### 7. Defensa `SameSite`
Evita que el navegador adjunte tu cookie en peticiones que **nacen en otro sitio** (base del CSRF). La cookie segura final:
```
Set-Cookie: sid=...; Path=/; HttpOnly; Secure; SameSite=Lax
```

## Estructura

```
headers-cookies-lab/
├── lab.sh             # instalar / inseguro / seguro / parar / limpiar
├── demo.sh            # ejecuta la demostración y guarda capturas/
├── app/
│   ├── app.py         # el "banco": login y cookie de sesión (modo por LAB_MODE)
│   └── atacante.py    # servidor del atacante (evil.local) que registra lo robado
├── nginx/lab.conf     # HTTP + HTTPS para lab.local y evil.local
├── capturas/          # salidas reales de la última ejecución de demo.sh
└── ca.crt             # CA del lab (la genera lab.sh instalar)
```

## Reto para ti

Antes de ver la resolución, intenta tú:

1. Con el lab en **modo inseguro**, inicia sesión como `ana` y lee la cookie de sesión desde la consola del navegador (`document.cookie`).
2. Reutiliza esa cookie con `curl` para abrir `/perfil` sin usuario ni contraseña.
3. Cambia a **modo seguro** y repite el paso 1. ¿Qué devuelve ahora `document.cookie`? ¿Por qué?
4. Haz una petición por **HTTP** (sin cifrar) en cada modo y compara si la cookie viaja.

## Cómo lo arreglarías en producción
- `Set-Cookie: ...; HttpOnly; Secure; SameSite=Lax` (o `Strict`) siempre.
- HTTPS en todo el sitio + `HSTS`; nunca cookies de sesión por HTTP.
- Rotar el identificador de sesión al iniciar sesión y caducarlo en el servidor.
- Corregir el XSS de raíz (escapar/validar la entrada); `HttpOnly` reduce el impacto, no sustituye el arreglo.
- Protección CSRF (token por formulario) además de `SameSite`.

---
Local Tech Lab · YouTube [@localtechlab-d7e](https://youtube.com/@localtechlab-d7e)
