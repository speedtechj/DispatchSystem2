#!/usr/bin/env bash
# Dispatch System · Part 49: copy the old database into this system's database (same as Developer panel › Database refresh).
# No configuration: the old database is read from the .env of the old site next to this one.
#   bash refresh-db.sh                 test refresh (settings of the new system kept)
#   bash refresh-db.sh --no-settings   test refresh, everything replaced
#   bash refresh-db.sh --final         last refresh at go-live (locked after)
set -euo pipefail
cd "$(dirname "$0")"
PHP="${PHP:-$(ls -d /opt/plesk/php/*/bin/php 2>/dev/null | sort -V | tail -1)}"
PHP="${PHP:-php}"
OWNER="$(stat -c %U .)"
if [ "$(id -u)" = "0" ] && [ "$OWNER" != "root" ]; then
  exec sudo -u "$OWNER" "$PHP" artisan dev:refresh "$@"
fi
exec "$PHP" artisan dev:refresh "$@"
