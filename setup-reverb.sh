#!/usr/bin/env bash
# Part 51 (board 95, Paraan B): Live updates (Laravel Reverb) in one go. Run as root on the server:
#   sudo bash setup-reverb.sh
# It: makes the keys in .env, adds a systemd service (runs as the owner of the site), adds the nginx lines in Plesk,
# reloads, and tests. Safe to run again. It never prints the secret.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$DIR"
[ "$(id -u)" = "0" ] || { echo "Kailangan bilang root: sudo bash setup-reverb.sh"; exit 1; }
[ -f artisan ] && [ -f .env ] || { echo "Wala ang artisan o .env sa $DIR"; exit 1; }

OWNER="$(stat -c %U "$DIR")"
GROUP="$(stat -c %G "$DIR")"
PHP="${PHP:-}"
for p in /opt/plesk/php/8.4/bin/php /opt/plesk/php/8.3/bin/php "$(command -v php || true)"; do
  [ -z "$PHP" ] && [ -n "$p" ] && [ -x "$p" ] && PHP="$p"
done
[ -n "$PHP" ] || { echo "Walang php. Halimbawa: PHP=/opt/plesk/php/8.4/bin/php sudo -E bash setup-reverb.sh"; exit 1; }
APP_URL="$(grep -E '^APP_URL=' .env | head -1 | cut -d= -f2- | tr -d '"' | tr -d "'")"
DOMAIN="${DOMAIN:-$(echo "$APP_URL" | sed -E 's#^https?://##; s#/.*$##')}"
PORT="$(grep -E '^REVERB_SERVER_PORT=' .env | cut -d= -f2 || true)"; PORT="${PORT:-8080}"
SERVICE="reverb-${DOMAIN//./-}"
art() { sudo -u "$OWNER" "$PHP" artisan "$@"; }

echo "== Site: $DOMAIN · folder $DIR · owner $OWNER · php $PHP"

echo "== 1/5 Package"
if [ ! -d vendor/laravel/reverb ]; then
  echo "   Wala pa ang laravel/reverb. Patakbuhin muna bilang $OWNER: composer require laravel/reverb"; exit 1
fi
echo "   ✓ laravel/reverb"

echo "== 2/5 Keys sa .env"
art live:setup >/dev/null 2>&1 || true
grep -q '^REVERB_APP_KEY=' .env && echo "   ✓ REVERB keys (hindi ipinapakita)" || { echo "   ✕ hindi nagawa ang keys"; exit 1; }

echo "== 3/5 Service ($SERVICE)"
cat > "/etc/systemd/system/$SERVICE.service" <<UNIT
[Unit]
Description=Laravel Reverb for $DOMAIN
After=network.target

[Service]
User=$OWNER
Group=$GROUP
WorkingDirectory=$DIR
ExecStart=$PHP artisan reverb:start --host=127.0.0.1 --port=$PORT
Restart=always
RestartSec=3

[Install]
WantedBy=multi-user.target
UNIT
# a Reverb started by the scheduler (reverb:keep) would hold the port: stop it, the service takes over
pkill -u "$OWNER" -f "artisan reverb:start" 2>/dev/null || true
systemctl daemon-reload
systemctl enable --now "$SERVICE" >/dev/null
systemctl restart "$SERVICE"
sleep 2
systemctl is-active --quiet "$SERVICE" && echo "   ✓ tumatakbo" || { echo "   ✕ hindi tumakbo: journalctl -u $SERVICE -n 30"; exit 1; }

echo "== 4/5 nginx (Plesk)"
CONF="/var/www/vhosts/system/$DOMAIN/conf/vhost_nginx.conf"
if [ ! -d "$(dirname "$CONF")" ]; then
  echo "   ✕ walang $(dirname "$CONF"). Gamitin ang Paraan A (Plesk › Apache & nginx Settings)."; exit 1
fi
touch "$CONF"
if grep -qF 'location ^~ /app/' "$CONF"; then
  echo "   ✓ nandoon na"
else
  cp "$CONF" "$CONF.bak-$(date +%Y%m%d%H%M%S)"
  cat >> "$CONF" <<NGX

# Part 51: Live (Reverb)
location ^~ /app/ {
    proxy_http_version 1.1;
    proxy_set_header Upgrade \$http_upgrade;
    proxy_set_header Connection "Upgrade";
    proxy_set_header Host \$host;
    proxy_read_timeout 60s;
    proxy_pass http://127.0.0.1:$PORT;
}
location ^~ /apps/ {
    proxy_set_header Host \$host;
    proxy_pass http://127.0.0.1:$PORT;
}
NGX
  /usr/local/psa/admin/sbin/httpdmng --reconfigure-domain "$DOMAIN"
  if ! nginx -t >/dev/null 2>&1; then
    echo "   ✕ mali ang nginx: ibinabalik ang dati"
    cp "$(ls -t "$CONF".bak-* | head -1)" "$CONF"
    /usr/local/psa/admin/sbin/httpdmng --reconfigure-domain "$DOMAIN"
    exit 1
  fi
  echo "   ✓ naidagdag at na-reload"
fi

echo "== 5/5 Subukan"
art config:clear >/dev/null 2>&1 || true
art live:setup --test || { echo "May kulang pa: tingnan sa Developer › Live (Reverb)."; exit 1; }
echo "== Tapos. Live na ang chat."
