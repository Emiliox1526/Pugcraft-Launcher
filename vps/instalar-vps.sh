#!/usr/bin/env bash
# Pugcraft: prepara un VPS (Ubuntu o Debian) para servir las actualizaciones del modpack.
#
# Uso, como root en el VPS:
#   bash instalar-vps.sh "ssh-ed25519 AAAA... pugcraft-admin"
#
# La clave es la que muestra el panel de administrador (Ajustes > En un VPS) en tu PC.
# Crea:
#   - el usuario "pugcraft", que solo sirve para subir el pack (entra con tu clave, sin contraseña)
#   - /srv/pugcraft/www/<secreto>/  donde vive el pack
#   - nginx sirviendo esa carpeta en el puerto 80, sin listados de carpetas
# Al final imprime la URL pública y la carpeta remota, que van en Ajustes del panel de administrador.
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then echo "Ejecútalo como root (sudo bash $0 ...)"; exit 1; fi
PUBKEY="${1:-}"
case "$PUBKEY" in ssh-ed25519\ *|ssh-rsa\ *) ;; *) echo "Pasa la clave pública del panel de administrador entre comillas como primer argumento."; exit 1;; esac

apt-get update -y
DEBIAN_FRONTEND=noninteractive apt-get install -y nginx tar openssl

id pugcraft >/dev/null 2>&1 || useradd --create-home --shell /bin/bash pugcraft
install -d -m 700 -o pugcraft -g pugcraft /home/pugcraft/.ssh
grep -qxF "$PUBKEY" /home/pugcraft/.ssh/authorized_keys 2>/dev/null || echo "$PUBKEY" >> /home/pugcraft/.ssh/authorized_keys
chown pugcraft:pugcraft /home/pugcraft/.ssh/authorized_keys; chmod 600 /home/pugcraft/.ssh/authorized_keys

# Reutiliza el secreto si ya existe, para no romper la URL de los jugadores.
SECRET_FILE=/srv/pugcraft/secreto
install -d -m 755 /srv/pugcraft /srv/pugcraft/www
[ -s "$SECRET_FILE" ] || openssl rand -hex 16 > "$SECRET_FILE"
SECRET=$(cat "$SECRET_FILE")
install -d -m 755 -o pugcraft -g pugcraft "/srv/pugcraft/www/$SECRET"

cat > /etc/nginx/sites-available/pugcraft <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    root /srv/pugcraft/www;
    autoindex off;
    # Solo se sirve la carpeta secreta; cualquier otra ruta da 404.
    location = / { return 404; }
    location /$SECRET/ {
        try_files \$uri =404;
        add_header Cache-Control "no-cache" always;
    }
    location / { return 404; }
    client_max_body_size 1m;
}
EOF
rm -f /etc/nginx/sites-enabled/default
ln -sf /etc/nginx/sites-available/pugcraft /etc/nginx/sites-enabled/pugcraft
nginx -t
systemctl enable --now nginx
systemctl reload nginx

if command -v ufw >/dev/null && ufw status | grep -q "Status: active"; then ufw allow 80/tcp; ufw allow OpenSSH; fi

IP=$(curl -4 -s --max-time 5 https://ifconfig.me || hostname -I | awk '{print $1}')
echo
echo "================ LISTO ================"
echo "URL pública :  http://$IP/$SECRET"
echo "Carpeta     :  /srv/pugcraft/www/$SECRET"
echo "Usuario SSH :  pugcraft"
echo "Copia estos datos en Ajustes del panel de administrador (En un VPS)."
echo "No compartas la URL fuera de tus amigos: es la llave del pack."
