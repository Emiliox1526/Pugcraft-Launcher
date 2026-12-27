#!/usr/bin/env python3
# pugcraft-servidor.py - el servidor de Minecraft de Pugcraft para Linux (o cualquier sistema con Python 3).
# Hace lo mismo que iniciar.ps1: antes de abrir el servidor copia del modpack publicado los mods y la
# configuracion nuevos (sin los que solo sirven en el juego del jugador); mientras esta abierto mira cada
# minuto si publicaste otra version, avisa en el chat, se cierra, se actualiza y vuelve a abrirse solo.
# Lo que escribas en la consola (o la consola de Crafty) llega al servidor tal cual.
#
#   python3 pugcraft-servidor.py                  abre el servidor
#   python3 pugcraft-servidor.py --solo-actualizar  solo copia el modpack y sale
import hashlib, io, json, os, re, shutil, subprocess, sys, tarfile, threading, time, urllib.parse, urllib.request, zipfile

RAIZ = os.path.dirname(os.path.abspath(__file__))
os.chdir(RAIZ)
CONF = os.path.join(RAIZ, 'servidor.json')
ESTADO = os.path.join(RAIZ, 'sincronizado.json')
LISTA = os.path.join(RAIZ, 'solo-cliente.txt')
LADOS = os.path.join(RAIZ, 'modrinth-lados.json')
MODS = os.path.join(RAIZ, 'mods')
APARTE = os.path.join(RAIZ, 'mods-solo-cliente')
FUERA = os.path.join(RAIZ, 'mods-fuera-del-modpack')
CARPETAS = ('mods/', 'config/', 'defaultconfigs/')
WIN = os.name == 'nt'


def say(m):
    print(time.strftime('[%H:%M:%S] ') + '[Pugcraft] ' + m, flush=True)


def leer_json(p):
    try:
        with open(p, encoding='utf-8-sig') as f:
            return json.load(f)
    except Exception:
        return None


def guardar_json(p, o):
    t = p + '.tmp'
    with open(t, 'w', encoding='utf-8') as f:
        json.dump(o, f, indent=1, ensure_ascii=False)
    os.replace(t, p)


def bajar(url, seg=30):
    sep = '&' if '?' in url else '?'
    rq = urllib.request.Request(url + sep + '_=' + str(time.time_ns()), headers={'User-Agent': 'Pugcraft-Servidor'})
    with urllib.request.urlopen(rq, timeout=seg) as r:
        return r.read()


def texto(url):
    return bajar(url).decode('utf-8')


def sha256(b):
    return hashlib.sha256(b).hexdigest()


def sha_archivo(p, alg='sha256'):
    h = hashlib.new(alg)
    with open(p, 'rb') as f:
        for c in iter(lambda: f.read(1 << 20), b''):
            h.update(c)
    return h.hexdigest()


def valor(toml, clave):
    m = re.search(r'(?m)^\s*' + re.escape(clave) + r'\s*=\s*"([^"]*)"', toml)
    return m.group(1) if m else ''


# ---------------------------------------------------------------- configuracion
conf = leer_json(CONF) or {}
if not conf.get('url'):
    say('Falta la dirección del modpack (la misma que usa el launcher) en servidor.json, por ejemplo:')
    say('  {"url": "https://.../<carpeta>"}')
    if sys.stdin.isatty():
        u = input('Pega la dirección: ').strip().rstrip('/')
        if not re.match(r'^https?://\S+$', u):
            sys.exit('Esa dirección no es válida.')
        conf['url'] = u
        guardar_json(CONF, conf)
    else:
        say('Se abre con los archivos que ya tiene, sin actualizarse solo.')
URL = (conf.get('url') or '').rstrip('/')


# ---------------------------------------------------------------- Java 21
def version_java(j):
    try:
        r = subprocess.run([j, '-version'], capture_output=True, text=True, timeout=30)
        m = re.search(r'version "(\d+)', r.stderr + r.stdout)
        return int(m.group(1)) if m else 0
    except Exception:
        return 0


def buscar_java():
    propio = os.path.join(RAIZ, 'java', 'bin', 'java.exe' if WIN else 'java')
    for j in (conf.get('java'), os.environ.get('PUGCRAFT_JAVA'), propio, 'java'):
        if j and version_java(j) >= 21:
            return j
    if WIN:
        sys.exit('Hace falta Java 21. Instálalo o pon su ruta en servidor.json ("java").')
    say('No hay Java 21: lo descargo (solo la primera vez)...')
    arch = {'x86_64': 'x64', 'amd64': 'x64', 'aarch64': 'aarch64', 'arm64': 'aarch64'}.get(os.uname().machine.lower(), 'x64')
    b = bajar('https://api.adoptium.net/v3/binary/latest/21/ga/linux/%s/jre/hotspot/normal/eclipse' % arch, 300)
    dest = os.path.join(RAIZ, 'java')
    shutil.rmtree(dest, ignore_errors=True)
    with tarfile.open(fileobj=io.BytesIO(b)) as t:
        raiz = t.getnames()[0].split('/')[0]
        t.extractall(RAIZ)
    os.replace(os.path.join(RAIZ, raiz), dest)
    if version_java(propio) < 21:
        sys.exit('No se pudo preparar Java 21.')
    return propio


JAVA = buscar_java()


# ---------------------------------------------------------------- mods que solo sirven al jugador
def lista_solo_cliente():
    try:
        with open(LISTA, encoding='utf-8-sig') as f:
            return [x.split('#')[0].strip().lower() for x in f if x.split('#')[0].strip()]
    except OSError:
        return []


_ids = {}


def id_mod(jar):
    k = (jar, os.path.getmtime(jar))
    if k in _ids:
        return _ids[k]
    r = ''
    try:
        with zipfile.ZipFile(jar) as z:
            for n in ('META-INF/neoforge.mods.toml', 'META-INF/mods.toml'):
                if n in z.namelist():
                    m = re.search(r'(?s)\[\[mods\]\].*?modId\s*=\s*"([\w\-]+)"', z.read(n).decode('utf-8', 'ignore'))
                    if m:
                        r = m.group(1).lower()
                    break
    except Exception:
        pass
    _ids[k] = r
    return r


sin_uso = set()


def actualizar_sin_uso():
    """Mods que segun su pagina de Modrinth no hacen nada en un servidor (graficos, menus, sonidos...)."""
    global sin_uso
    sin_uso = set()
    # los que Modrinth marca como "solo cliente" se apartan para ahorrar memoria, salvo los que abren un canal
    # de red (ver usa_red). Con "todosLosMods": true en servidor.json el servidor los lleva todos.
    if conf.get('todosLosMods'):
        return
    cache = leer_json(LADOS) or {}
    por_hash = {}
    for d in (MODS, APARTE):
        for n in os.listdir(d) if os.path.isdir(d) else []:
            if n.endswith('.jar'):
                por_hash[sha_archivo(os.path.join(d, n), 'sha1')] = n
    faltan = [h for h in por_hash if h not in cache]
    if faltan:
        try:
            h = {'User-Agent': 'pugcraft-launcher', 'Content-Type': 'application/json'}
            rq = urllib.request.Request('https://api.modrinth.com/v2/version_files', json.dumps({'hashes': faltan, 'algorithm': 'sha1'}).encode(), h)
            vers = json.load(urllib.request.urlopen(rq, timeout=30))
            proy = {k: v['project_id'] for k, v in vers.items()}
            ids = sorted(set(proy.values()))
            lado = {}
            for i in range(0, len(ids), 100):
                u = 'https://api.modrinth.com/v2/projects?ids=' + urllib.parse.quote(json.dumps(ids[i:i + 100]))
                for x in json.load(urllib.request.urlopen(urllib.request.Request(u, headers=h), timeout=30)):
                    lado[x['id']] = x['server_side']
            for k in faltan:
                cache[k] = lado.get(proy.get(k), 'desconocido')
            guardar_json(LADOS, cache)
        except Exception as e:
            say('No se pudo preguntar a Modrinth qué mods sirven en el servidor (%s); se dejan todos.' % e)
    sin_uso = {n.lower() for k, n in por_hash.items() if cache.get(k) == 'unsupported' and not usa_red(k, n)}


def usa_red(h, n):
    """Si el mod abre un canal de red, el juego del jugador lo exige tambien en el servidor para dejarle entrar
    ("This channel is missing on the server side"), aunque Modrinth diga que en el servidor no hace nada."""
    cache = leer_json(LADOS) or {}
    if ('red:' + h) in cache:
        return cache['red:' + h]
    red = False
    for d in (MODS, APARTE):
        f = os.path.join(d, n)
        if os.path.exists(f):
            try:
                with zipfile.ZipFile(f) as z:
                    for e in z.namelist():
                        if e.endswith('.class'):
                            b = z.read(e)
                            if b'PayloadRegistrar' in b or b'RegisterPayloadHandlersEvent' in b:
                                red = True
                                break
            except Exception:
                pass
            break
    cache['red:' + h] = red
    guardar_json(LADOS, cache)
    return red


def es_solo_cliente(jar, lista):
    n = os.path.basename(jar).lower()
    if n in sin_uso:
        return True
    i = id_mod(jar)
    return any((i and i == x) or n.startswith(x) for x in lista)


# ---------------------------------------------------------------- NeoForge
def archivo_args(neo):
    return os.path.join(RAIZ, 'libraries', 'net', 'neoforged', 'neoforge', neo, 'win_args.txt' if WIN else 'unix_args.txt')


def instalar_neoforge(neo):
    if not neo or os.path.exists(archivo_args(neo)):
        return
    say('Instalando NeoForge %s (solo la primera vez o cuando cambia)...' % neo)
    jar = os.path.join(RAIZ, 'neoforge-installer.jar')
    with open(jar, 'wb') as f:
        f.write(bajar('https://maven.neoforged.net/releases/net/neoforged/neoforge/%s/neoforge-%s-installer.jar' % (neo, neo), 300))
    with open(os.path.join(RAIZ, 'instalacion.log'), 'w') as log:
        subprocess.run([JAVA, '-jar', jar, '--installServer', RAIZ], stdout=log, stderr=subprocess.STDOUT)
    for f in (jar, jar + '.log', 'run.bat', 'run.sh'):
        try:
            os.remove(os.path.join(RAIZ, f))
        except OSError:
            pass
    if not os.path.exists(archivo_args(neo)):
        sys.exit('No se pudo instalar NeoForge %s. Mira instalacion.log.' % neo)


# ---------------------------------------------------------------- copiar el modpack publicado
def mover(src, carpeta):
    os.makedirs(carpeta, exist_ok=True)
    os.replace(src, os.path.join(carpeta, os.path.basename(src)))


def sincronizar():
    if not URL:
        raise RuntimeError('sin dirección del modpack')
    pack = texto(URL + '/pack.toml')
    version, mc, neo = valor(pack, 'version'), valor(pack, 'minecraft'), valor(pack, 'neoforge')
    instalar_neoforge(neo)
    m = re.search(r'(?ms)^\[index\].*?^\s*file\s*=\s*"([^"]+)"', pack)
    index = texto(URL + '/' + (m.group(1) if m else 'index.toml'))
    remoto = {}
    for b in re.findall(r'(?ms)^\[\[files\]\](.*?)(?=^\[\[files\]\]|\Z)', index):
        f, h = valor(b, 'file'), valor(b, 'hash').lower()
        if not f or not h or '..' in f.split('/') or f.startswith('/') or ':' in f or not f.startswith(CARPETAS):
            continue
        remoto[f] = h
    est = leer_json(ESTADO) or {}
    antes = est.get('archivos') or {}
    lista = lista_solo_cliente()
    nuevos = quitados = apartados = fuera = 0
    os.makedirs(APARTE, exist_ok=True)
    for f, h in list(remoto.items()):
        dest = os.path.join(RAIZ, *f.split('/'))
        aparte = os.path.join(APARTE, os.path.basename(f)) if f.startswith('mods/') else ''
        esta = dest if os.path.exists(dest) else (aparte if aparte and os.path.exists(aparte) else '')
        # ya esta y no cambio en el modpack: se respeta (asi tus cambios en config no se pierden)
        if esta and antes.get(f) == h:
            continue
        if esta and f not in antes and sha_archivo(esta) == h:
            continue
        b = bajar(URL + '/' + urllib.parse.quote(f), 120)
        if sha256(b) != h:
            say('No coincide la descarga de %s; se deja para la próxima.' % f)
            if f in antes:
                remoto[f] = antes[f]
            else:
                del remoto[f]
            continue
        if esta:
            os.remove(esta)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, 'wb') as o:
            o.write(b)
        nuevos += 1
    # lo que ya no esta en el modpack (solo lo que puso este programa)
    for f in antes:
        if f in remoto:
            continue
        for p in (os.path.join(RAIZ, *f.split('/')), os.path.join(APARTE, os.path.basename(f)) if f.startswith('mods/') else ''):
            if p and os.path.exists(p):
                os.remove(p)
                quitados += 1
    # mods que no estan en el modpack: el juego de los jugadores no los tiene y no dejarian entrar a nadie
    en_pack = {os.path.basename(f) for f in remoto if f.startswith('mods/')}
    os.makedirs(MODS, exist_ok=True)
    if en_pack:
        for n in os.listdir(MODS):
            if n.endswith('.jar') and n not in en_pack:
                mover(os.path.join(MODS, n), FUERA)
                fuera += 1
                say('Fuera del servidor (no está en el modpack): ' + n)
    actualizar_sin_uso()
    for n in os.listdir(APARTE):
        p = os.path.join(APARTE, n)
        if n.endswith('.jar') and n in en_pack and not es_solo_cliente(p, lista):
            mover(p, MODS)
    for n in os.listdir(MODS):
        p = os.path.join(MODS, n)
        if n.endswith('.jar') and es_solo_cliente(p, lista):
            mover(p, APARTE)
            apartados += 1
    guardar_json(ESTADO, {'version': version, 'minecraft': mc, 'neoforge': neo, 'archivos': remoto})
    det = [x for x in (nuevos and '%d archivos nuevos' % nuevos, quitados and '%d quitados' % quitados,
                       apartados and '%d mods de jugador apartados' % apartados, fuera and '%d mods que no son del modpack apartados' % fuera) if x]
    say('Modpack %s%s' % (version, ': ' + ', '.join(det) if det else ', ya estaba al día'))
    return version


def version_remota():
    if not URL:
        return ''
    try:
        return valor(texto(URL + '/pack.toml'), 'version')
    except Exception:
        return ''


# ---------------------------------------------------------------- server.properties de la primera vez
def preparar_propiedades():
    p = os.path.join(RAIZ, 'server.properties')
    if os.path.exists(p) and (leer_json(ESTADO) or {}).get('propiedades'):
        return
    lineas = open(p, encoding='utf-8').read().splitlines() if os.path.exists(p) else []
    d = {}
    for x in lineas:
        m = re.match(r'^\s*([^#=][^=]*)=(.*)$', x)
        if m:
            d[m.group(1).strip()] = m.group(2)
    # Pugcraft deja entrar con cuenta premium o sin ella; la lista blanca evita que entre cualquiera
    d.setdefault('online-mode', 'false')
    d.setdefault('white-list', 'true')
    d.setdefault('enforce-whitelist', 'true')
    with open(p, 'w', encoding='utf-8') as f:
        f.write('\n'.join('%s=%s' % kv for kv in d.items()) + '\n')
    e = leer_json(ESTADO) or {}
    e['propiedades'] = True
    guardar_json(ESTADO, e)


def arreglar_puerto_voz():
    """Simple Voice Chat y Sable usan los dos UDP: si el chat de voz va al puerto del juego (o -1, que es lo mismo),
    choca con Sable y Java se cierra nada mas arrancar. Se le da su puerto propio, 24454."""
    v = os.path.join(RAIZ, 'config', 'voicechat', 'voicechat-server.properties')
    if not os.path.exists(v):
        return
    juego = '25565'
    sp = os.path.join(RAIZ, 'server.properties')
    if os.path.exists(sp):
        m = re.search(r'(?m)^server-port=(\d+)', open(sp, encoding='utf-8', errors='ignore').read())
        if m:
            juego = m.group(1)
    t = open(v, encoding='utf-8', errors='ignore').read()
    m = re.search(r'(?m)^port=(-?\d+)\s*$', t)
    if m and m.group(1) in ('-1', juego):
        nuevo = '24454' if juego != '24454' else '24455'
        with open(v, 'w', encoding='utf-8') as f:
            f.write(t[:m.start()] + 'port=' + nuevo + t[m.end():])
        say('El chat de voz usaba el puerto del juego (%s), que ya usa Sable; ahora usa el %s (UDP).' % (juego, nuevo))


# ---------------------------------------------------------------- playit.gg: chat de voz sin abrir puertos
# Con "playit": true en servidor.json se abre un tunel gratis de playit.gg hacia el chat de voz (UDP 24454), para
# cuando no puedes abrir puertos en el router ni en Docker. La primera vez sale en la consola un enlace: lo abres,
# inicias sesion en playit.gg y apruebas el programa. Su clave queda solo en playit/secreto.toml de este servidor.
PLAYIT_VER = '2.1.1'
PLAYIT_SHA = {
    'playit-linux-amd64': 'b7ec3d5894257881b47b0955f67c5e23961338c934e5fdbbabfe44ad9330eb09',
    'playit-cli-linux-amd64': '10d8dfae6868c3915d8c01472235b80d77e1f53c42efe79064a550de53a2ca4c',
    'playit-linux-aarch64': '99e3ad83e8c84976be530cd16f08edf952319cb4f3a3e84d2a2117e689c6373f',
    'playit-cli-linux-aarch64': '52560eb02b4bb3abd46f28290495dab76e5fdf21b0d9feb711f82492b5f46e96',
}
PLAYIT_DIR = os.path.join(RAIZ, 'playit')
playit_proc = {}


def playit_binario(nombre):
    """Baja el programa oficial de playit (GitHub) si falta y comprueba su huella. Devuelve una ruta ejecutable."""
    os.makedirs(PLAYIT_DIR, exist_ok=True)
    dest = os.path.join(PLAYIT_DIR, nombre)
    if not (os.path.exists(dest) and sha_archivo(dest) == PLAYIT_SHA[nombre]):
        b = bajar('https://github.com/playit-cloud/playit-agent/releases/download/v%s/%s' % (PLAYIT_VER, nombre), 300)
        if sha256(b) != PLAYIT_SHA[nombre]:
            raise Exception('la descarga de %s no coincide con la oficial' % nombre)
        with open(dest + '.tmp', 'wb') as f:
            f.write(b)
        os.replace(dest + '.tmp', dest)
    os.chmod(dest, 0o755)
    try:
        subprocess.run([dest, '--version'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=20)
        return dest
    except OSError:
        # la carpeta del servidor no deja ejecutar programas: se usa una copia en /tmp
        tmp = os.path.join('/tmp', 'pugcraft-' + nombre)
        shutil.copyfile(dest, tmp)
        os.chmod(tmp, 0o755)
        return tmp


def playit_reclamar(cli, secreto):
    """Primera vez: enlaza este servidor con la cuenta de playit.gg. La clave se guarda sin mostrarse."""
    while True:
        codigo = subprocess.run([cli, 'claim', 'generate'], capture_output=True, text=True, timeout=30).stdout.strip()
        codigo = re.sub(r'[^0-9a-f]', '', codigo)
        q = subprocess.Popen([cli, 'claim', 'exchange', codigo], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             stdin=subprocess.DEVNULL, text=True)
        avisado = False
        ultima = ''
        for linea in q.stdout:
            linea = linea.strip()
            if not linea:
                continue
            if 'playit.gg/claim/' in linea and not avisado:
                avisado = True
                say('Chat de voz: abre este enlace, inicia sesión en playit.gg (gratis) y aprueba el programa: '
                    'https://playit.gg/claim/%s' % codigo)
            ultima = linea
        q.wait()
        if q.returncode == 0 and re.fullmatch(r'[0-9a-f]{16,}', ultima):
            fd = os.open(secreto + '.tmp', os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
            with os.fdopen(fd, 'w') as f:
                f.write('secret_key = "%s"\n' % ultima)
            os.replace(secreto + '.tmp', secreto)
            say('playit.gg enlazado. Falta crear en playit.gg el túnel «Simple Voice Chat» hacia 127.0.0.1, puerto 24454.')
            return
        say('No se aprobó playit.gg. Se pide otro enlace en 1 minuto.')
        time.sleep(60)


def playit_parar():
    q = playit_proc.get('p')
    if q and q.poll() is None:
        q.terminate()
        try:
            q.wait(10)
        except Exception:
            q.kill()


def playit_hilo():
    try:
        maq = os.uname().machine
        arq = 'amd64' if maq in ('x86_64', 'amd64') else 'aarch64' if maq in ('aarch64', 'arm64') else ''
        if not arq:
            say('playit.gg: este servidor (%s) no está soportado; el chat de voz sigue sin túnel.' % maq)
            return
        daemon = playit_binario('playit-linux-' + arq)
        secreto = os.path.join(PLAYIT_DIR, 'secreto.toml')
        if not os.path.exists(secreto):
            playit_reclamar(playit_binario('playit-cli-linux-' + arq), secreto)
        # un playit que quedara abierto de un arranque anterior usaria la misma clave dos veces
        pidf = os.path.join(PLAYIT_DIR, 'playit.pid')
        try:
            viejo = int(open(pidf).read().strip())
            if 'playit' in open('/proc/%d/cmdline' % viejo, 'rb').read().decode(errors='ignore'):
                os.kill(viejo, 15)
                time.sleep(2)
        except Exception:
            pass
        while True:
            log = open(os.path.join(PLAYIT_DIR, 'salida.txt'), 'w')
            q = subprocess.Popen([daemon, '--secret-path', secreto, '--platform-docker',
                                  '--socket-path', '/tmp/pugcraft-playit.sock',
                                  '--log-path', os.path.join(PLAYIT_DIR, 'playit.log')],
                                 stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, cwd=PLAYIT_DIR)
            playit_proc['p'] = q
            with open(pidf, 'w') as f:
                f.write(str(q.pid))
            say('playit.gg abierto: el chat de voz llega por el túnel.')
            t0 = time.time()
            q.wait()
            log.close()
            if playit_proc.get('fin'):
                return
            say('playit.gg se cerró (código %s). Se vuelve a abrir en %d segundos.' % (q.returncode, 10 if time.time() - t0 > 60 else 60))
            time.sleep(10 if time.time() - t0 > 60 else 60)
    except Exception as e:
        say('playit.gg no se pudo abrir (%s). El servidor sigue sin el túnel del chat de voz.' % e)


def playit_iniciar():
    if WIN or not conf.get('playit'):
        return
    import atexit, signal
    atexit.register(playit_parar)
    previo = signal.getsignal(signal.SIGTERM)

    def al_terminar(s, f):
        # Crafty apaga con SIGTERM: playit se cierra tambien y luego se sigue como antes
        playit_proc['fin'] = True
        playit_parar()
        if callable(previo):
            previo(s, f)
        else:
            signal.signal(signal.SIGTERM, signal.SIG_DFL)
            os.kill(os.getpid(), signal.SIGTERM)

    signal.signal(signal.SIGTERM, al_terminar)
    threading.Thread(target=playit_hilo, daemon=True).start()


# ---------------------------------------------------------------- mods de jugador que tumban el arranque
def mods_que_fallan(desde):
    ids = set()
    for f in ('logs/latest.log', 'logs/errores-consola.txt'):
        p = os.path.join(RAIZ, f)
        if not os.path.exists(p) or os.path.getmtime(p) < desde:
            continue
        t = open(p, encoding='utf-8', errors='ignore').read()
        L = t.splitlines()
        for i, l in enumerate(L):
            if re.match(r'\s*(Caused by|java\.lang|Exception)', l) and re.search(r'invalid dist DEDICATED_SERVER|ClassNotFoundException: net\.minecraft\.client|NoClassDefFoundError: (net/minecraft/client|org/lwjgl)', l):
                for x in L[i + 1:i + 80]:
                    m = re.search(r'at (?:TRANSFORMER|LAYER [A-Z]+)/([\w\-]+?)(?:_service)?@', x)
                    if m and m.group(1) not in ('minecraft', 'neoforge', 'fml_loader', 'cpw.mods.modlauncher'):
                        ids.add(m.group(1).lower())
                        break
        ids |= {x.lower() for x in re.findall(r'Failed to create mod instance\. ModID: ([\w\-]+)', t)}
        for mod in re.findall(r'Module \S+ not found, required by (\S+)', t):
            tok = mod.split('.')[-1].lower()
            for n in os.listdir(MODS):
                try:
                    with zipfile.ZipFile(os.path.join(MODS, n)) as z:
                        if any(tok in x.lower() and x.endswith('.jar') for x in z.namelist()):
                            ids.add(n.lower())
                except Exception:
                    pass
    return sorted(ids)


# ---------------------------------------------------------------- principal
def principal():
    solo = '--solo-actualizar' in sys.argv
    version = ''
    intentos = 0
    caidas = []
    if not solo:
        playit_iniciar()
    while True:
        try:
            version = sincronizar()
        except Exception as e:
            say('No se pudo actualizar desde el modpack (%s). Se abre con lo que ya hay.' % e)
            version = version or (leer_json(ESTADO) or {}).get('version', '')
        if solo:
            return 0
        est = leer_json(ESTADO) or {}
        neo = est.get('neoforge', '')
        args = archivo_args(neo) if neo else ''
        if not args or not os.path.exists(args):
            sys.exit('Falta NeoForge. Revisa la dirección del modpack en servidor.json.')
        preparar_propiedades()
        arreglar_puerto_voz()
        if not os.path.exists(os.path.join(RAIZ, 'user_jvm_args.txt')):
            with open(os.path.join(RAIZ, 'user_jvm_args.txt'), 'w') as f:
                f.write('-Xmx%s\n' % conf.get('memoria', '5G'))
        say('Abriendo el servidor (modpack %s). Escribe stop para apagarlo.' % version)
        t0 = time.time()
        os.makedirs(os.path.join(RAIZ, 'logs'), exist_ok=True)
        rel = os.path.relpath(args, RAIZ).replace('\\', '/')
        err = open(os.path.join(RAIZ, 'logs', 'errores-consola.txt'), 'w')
        p = subprocess.Popen([JAVA, '@user_jvm_args.txt', '@' + rel, 'nogui'], stdin=subprocess.PIPE, stderr=err, cwd=RAIZ)
        apagado = {'usuario': False}

        def consola():
            # lo que se escribe aqui (o en la consola de Crafty) va al servidor
            for linea in sys.stdin:
                if p.poll() is not None:
                    break
                if linea.strip().lower() in ('stop', '/stop', 'end'):
                    apagado['usuario'] = True
                try:
                    p.stdin.write(linea.encode())
                    p.stdin.flush()
                except Exception:
                    break
            else:
                # sin consola (stdin cerrado): no se apaga por eso
                pass

        threading.Thread(target=consola, daemon=True).start()

        def enviar(cmd):
            try:
                p.stdin.write((cmd + '\n').encode())
                p.stdin.flush()
                return True
            except Exception:
                return False

        motivo = ''
        mirada = time.time()
        while p.poll() is None:
            time.sleep(2)
            if time.time() - mirada < 60 or not version:
                continue
            mirada = time.time()
            v = version_remota()
            if v and v != version:
                say('Publicaste la versión %s. El servidor se reinicia en 60 segundos para actualizarse.' % v)
                enviar('say Nueva versión del modpack (%s). El servidor se reinicia en 1 minuto; actualiza el launcher y vuelve a entrar.' % v)
                time.sleep(50)
                enviar('say Reiniciando...')
                time.sleep(10)
                enviar('stop')
                motivo = 'actualizar'
                try:
                    p.wait(120)
                except subprocess.TimeoutExpired:
                    p.kill()
        err.close()
        if motivo == 'actualizar':
            intentos = 0
            continue
        log = os.path.join(RAIZ, 'logs', 'latest.log')
        listo = os.path.exists(log) and os.path.getmtime(log) >= t0 and 'Done (' in open(log, encoding='utf-8', errors='ignore').read()
        if not listo:
            malos = mods_que_fallan(t0)
            if malos and intentos < 8:
                intentos += 1
                say('Estos mods son solo para el juego del jugador y no dejan arrancar el servidor: %s. Se apartan y se vuelve a intentar.' % ', '.join(malos))
                with open(LISTA, 'a', encoding='utf-8') as f:
                    for x in malos:
                        f.write('%s    # apartado solo al fallar el %s\n' % (x, time.strftime('%Y-%m-%d')))
                continue
            say('El servidor no llegó a arrancar. Mira la carpeta logs (o crash-reports).')
            if not version or not conf.get('url'):
                return 1
            # suele ser un fallo del modpack (p. ej. falta una librería): en cuanto publiques otra versión, se vuelve a intentar solo
            say('Cuando publiques una versión nueva del modpack, se actualiza y lo vuelve a intentar solo.')
            while True:
                time.sleep(60)
                v = version_remota()
                if v and v != version:
                    say('Publicaste la versión %s. Se actualiza y se vuelve a intentar.' % v)
                    break
            intentos = 0
            continue
        if apagado['usuario'] or p.returncode == 0:
            return 0
        # se cayo estando en marcha (crash o congelado): se vuelve a abrir solo, salvo que caiga sin parar
        caidas = [c for c in caidas if time.time() - c < 1800] + [time.time()]
        if len(caidas) >= 4:
            say('El servidor se ha caído 4 veces en 30 minutos; se deja apagado para que lo revises.')
            return 1
        say('El servidor se cayó. Se vuelve a abrir en 10 segundos.')
        time.sleep(10)


if __name__ == '__main__':
    sys.exit(principal())
