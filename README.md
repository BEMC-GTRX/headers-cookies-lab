# Headers y Cookies — Local Tech Lab

Laboratorio práctico para entender, **viéndolo de verdad**, qué son los headers HTTP, qué es una cookie de sesión, cómo se roba una sesión y cómo se defiende con los atributos `HttpOnly`, `Secure` y `SameSite`.

Montas un `nginx` con HTTPS y una pequeña app "banco" con login. Tiene dos modos (**inseguro** y **seguro**) para que ataques el primero y lo arregles con el segundo.

> ⚠️ **Uso ético.** Todo corre en tu propia máquina y nada sale a internet. `lab.local` apunta a `10.0.0.5`: una IP **privada** que el script añade como alias en la interfaz de loopback (`lo`), y nginx solo atiende peticiones que salen de tu propio equipo. Ojo: `10.0.0.5` no es una dirección de loopback (esas son `127.0.0.0/8`); solo vive en la interfaz `lo`. Practica estas técnicas **solo en tus propios laboratorios o con permiso por escrito**. El XSS reflejado de `/buscar` es intencional y está aislado en este lab.

---

## Requisitos

- Linux (probado en Ubuntu 24.04; pensado para Debian/Ubuntu/Parrot)
- `nginx`, `python3` (solo biblioteca estándar), `openssl`, `curl` (si falta alguno, `lab.sh instalar` lo instala con `apt`)
- `sudo` solo para **instalar** y **limpiar** (crea el alias de IP, edita `/etc/hosts`, crea certificados y configura nginx).
- En sistemas con systemd, `instalar` crea un pequeño servicio (`lab-local-ip`) que vuelve a poner la IP del lab al reiniciar, para que nginx pueda arrancar. `limpiar` lo borra.
- Si tu red de casa usa direcciones `10.0.0.x`: mientras el lab esté instalado, tu equipo no podrá comunicarse con el aparato real que tenga la IP `10.0.0.5` (`lab.sh instalar` te avisa). Con `sudo ./lab.sh limpiar` vuelve a la normalidad. La app vulnerable se arranca **sin sudo**.

## Instalación y uso

```bash
sudo ./lab.sh instalar     # IP del lab, /etc/hosts, CA propia + certificados, config de nginx
./lab.sh inseguro          # arranca la app en modo inseguro (cookie sin atributos)   <- SIN sudo
./lab.sh seguro            # arranca la app en modo seguro (HttpOnly; Secure; SameSite=Lax) <- SIN sudo
./lab.sh parar             # detiene la app y el atacante
sudo ./lab.sh limpiar      # deshace todo (IP, hosts, certificados, config)
```

> ¿Por qué sin sudo? La app tiene un fallo a propósito. Una app vulnerable nunca debe correr como `root`. Si `lab.sh` te dice que algo "lo arrancó otro usuario", ejecuta una vez `sudo ./lab.sh parar` y vuelve a arrancar sin sudo.

El lab trae su **propia CA** (`ca.crt`, en la carpeta del lab). Tu sistema no la conoce, así que **todos los `curl` por HTTPS llevan `--cacert ca.crt`** (sin eso, curl falla con `curl: (60) SSL certificate problem: unable to get local issuer certificate`). Ejecuta los comandos desde la carpeta del lab:

```bash
export no_proxy="lab.local,evil.local,10.0.0.5"   # solo si estás tras un proxy
curl --cacert ca.crt https://lab.local/
```

Credenciales de prueba: usuaria **`ana`**, clave **`ana123`**.

### Hacer que el navegador confíe en la CA del lab (opcional)

Para abrir `https://lab.local` sin la advertencia de certificado, importa `ca.crt` como autoridad de confianza:

- **Firefox:** Ajustes → Privacidad y seguridad → Certificados → Ver certificados → Autoridades → Importar → marca "Confiar en esta CA para identificar sitios web".
- **Chrome/Chromium (Linux):** usa el almacén NSS de tu usuario. Abre Chrome al menos una vez antes (crea `~/.pki/nssdb`; si no existe, `certutil` falla con `SEC_ERROR_BAD_DATABASE`):
  ```bash
  sudo apt install libnss3-tools
  certutil -d sql:$HOME/.pki/nssdb -A -t "C,," -n "Local Tech Lab CA" -i ca.crt
  ```
  (o `chrome://settings/certificates` → Administrar certificados → Autoridades → Importar). En Ubuntu, Chromium instalado como **snap** usa otra carpeta (`~/snap/chromium/current/.pki/nssdb`); ahí es más fácil importarla desde la pantalla de ajustes.

La CA del lab lleva una **restricción de nombres** (`nameConstraints`): solo puede firmar certificados para `lab.local`, `evil.local` y sus subdominios (por ejemplo `x.lab.local`); un certificado para cualquier otro dominio (por ejemplo `google.com`) no es válido. Al terminar, ejecuta `sudo ./lab.sh limpiar` y borra la CA del navegador.

> Si prefieres no tocar el navegador, todo el lab funciona por terminal con `curl --cacert ca.crt`.

## Demostración guiada

```bash
./lab.sh inseguro
./demo.sh        # ejecuta los pasos y guarda cada salida real en capturas/ (sin sudo)
```

### 1. La petición y sus headers
```bash
curl -v --cacert ca.crt https://lab.local/ -o /dev/null
#  > GET / HTTP/1.1
#  > Host: lab.local
#  > User-Agent: curl/8.5.0      <- tu versión de curl puede ser otra
#  > Accept: */*
```
Las líneas con `>` son los **headers que tú envías**. Las que empiezan por `<` son los que te responde el servidor.

### 2. La respuesta: `Set-Cookie`
```bash
curl -i --cacert ca.crt -c cookies.txt -d "user=ana&pass=ana123" https://lab.local/login
#  HTTP/1.1 200 OK
#  Set-Cookie: sid=...; Path=/          <- modo inseguro
```
`-c cookies.txt` guarda en ese archivo la cookie que te dio el servidor (el "bote de cookies" de curl).

### 3. La cookie mantiene la sesión
```bash
curl --cacert ca.crt -b cookies.txt https://lab.local/perfil
#  Perfil de ana / Saldo: $12,480.00
```
`-b cookies.txt` envía la cookie guardada. HTTP no tiene memoria: la cookie es la "pulsera" que te identifica en cada petición.

### 4. Secuestro de sesión
```bash
curl --cacert ca.crt -H "Cookie: sid=<robada>" https://lab.local/perfil
#  Perfil de ana / Saldo: $12,480.00   <- sin usuario ni contraseña
```
Cambia `<robada>` por el valor de `sid` (lo ves en el paso 2 o en `cookies.txt`). Para el servidor, **esa cookie eres tú**.

### 5. Defensa `HttpOnly` (navegador)
En la consola del navegador (F12), en `https://lab.local/`, **justo después de iniciar sesión en ese modo** (al cambiar de modo, vuelve a iniciar sesión: la cookie vieja sigue guardada en el navegador hasta que el servidor la reemplace):
```js
document.cookie
// modo inseguro -> "sid=..."   (JavaScript la lee: un XSS la roba)
// modo seguro   -> ""          (HttpOnly: JavaScript ya no puede leerla)
```
Ojo: `HttpOnly` impide **leer** la cookie, no impide **usarla**. Si hay un XSS, el código del atacante puede hacer peticiones desde tu navegador y este adjunta la cookie igual. Por eso el XSS hay que arreglarlo de raíz.

### 6. Defensa `Secure`
`Secure` es una orden para el **navegador**: "envía esta cookie solo por HTTPS" (y el navegador rechaza una cookie `Secure` que le llegue por HTTP). **No** impide que el servidor la mande por HTTP: eso lo tiene que evitar el propio servidor redirigiendo a HTTPS, que es lo que hace el modo seguro del lab.

```bash
curl -i -d "user=ana&pass=ana123" http://lab.local/login   # SIN cifrar
# inseguro -> HTTP/1.1 200 OK + Set-Cookie: sid=...; Path=/   (la cookie viaja en claro)
# seguro   -> HTTP/1.1 308 Permanent Redirect + Location: https://lab.local/login   (no hay cookie)
```
Y para ver `Secure` en acción en el cliente (curl respeta `Secure` igual que un navegador):
```bash
./lab.sh seguro
curl --cacert ca.crt -c cookies.txt -d "user=ana&pass=ana123" https://lab.local/login -o /dev/null
curl -v -b cookies.txt http://lab.local/perfil -o /dev/null                    # no aparece "> Cookie:"
curl -v --cacert ca.crt -b cookies.txt https://lab.local/perfil -o /dev/null   # aparece "> Cookie: sid=..."
```

### 7. Defensa `SameSite`
`SameSite` decide si el navegador adjunta tu cookie en peticiones que **nacen en otro sitio** (por ejemplo, una página de `evil.local` que envía un formulario a `lab.local`: la base del CSRF). Con `SameSite=Lax`:
- **No** se envía en peticiones entre sitios "de fondo": formularios `POST`, `fetch()`, imágenes, `<iframe>`.
- **Sí** se envía si el usuario navega a `lab.local` desde otro sitio con un método seguro, como hacer clic en un enlace (`GET`).

Con `SameSite=Strict` no se envía en ninguna petición que venga de otro sitio. Si no pones `SameSite`, Chrome y Edge aplican `Lax` por defecto (con una excepción de 2 minutos para `POST` justo después de crear la cookie); Firefox y Safari no, así que ponlo siempre explícito.

La cookie segura final:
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
│   └── atacante.py    # servidor del atacante (evil.local) que registra lo robado en .run/robado.log
├── nginx/lab.conf     # HTTP + HTTPS para lab.local y evil.local, solo en 10.0.0.5
├── capturas/          # salidas reales de la última ejecución de demo.sh
└── ca.crt             # CA del lab (la genera lab.sh instalar; no se sube a git)
```

## Reto para ti

Antes de ver la resolución, intenta tú:

1. Con el lab en **modo inseguro**, inicia sesión como `ana` en el navegador y lee la cookie de sesión desde la consola (`document.cookie`).
2. Reutiliza esa cookie con `curl --cacert ca.crt` para abrir `/perfil` sin usuario ni contraseña.
3. Cambia a **modo seguro**, vuelve a iniciar sesión y repite el paso 1. ¿Qué devuelve ahora `document.cookie`? ¿Por qué?
4. Haz el login por **HTTP** (sin cifrar) en cada modo y compara qué responde el servidor.

## Cómo lo arreglarías en producción
- `Set-Cookie: ...; HttpOnly; Secure; SameSite=Lax` (o `Strict`) siempre. Mejor aún con el prefijo `__Host-` (por ejemplo `__Host-sid=...; Path=/; Secure; HttpOnly; SameSite=Lax`): el navegador solo la acepta si llega por HTTPS, con `Secure`, con `Path=/` y sin `Domain`.
- HTTPS en todo el sitio: el puerto 80 solo redirige a HTTPS, más `HSTS`. Nunca cookies de sesión por HTTP.
- Rotar el identificador de sesión al iniciar sesión y caducarlo en el servidor.
- Corregir el XSS de raíz (escapar/validar la entrada); `HttpOnly` reduce el impacto, no sustituye el arreglo.
- Protección CSRF (token por formulario) además de `SameSite`.

---
Local Tech Lab · YouTube [@localtechlab-d7e](https://youtube.com/@localtechlab-d7e)
