#!/usr/bin/env bash
#
# Dispatch System — Part 153c: memo fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part153c-memo-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- app/Support/Speed/Memo.php
mkdir -p 'app/Support/Speed'
cat > 'app/Support/Speed/Memo.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Support\Speed;

/**
 * Part 153: remember a lookup for one page load (one request, one queue job, one test).
 * A page that asks the same thing for every row then asks the database once.
 * A group is named "table+table:what". Any insert, update or delete on one of its tables (Eloquent or not)
 * forgets the group at once, so a page never shows old data after a change in the same request.
 */
class Memo
{
    protected static array $data = [];

    /** The app (one per request or test) the data belongs to. An object id can be reused, a weak reference cannot. */
    protected static ?\WeakReference $app = null;

    public static function get(string $group, string|int $key, \Closure $load): mixed
    {
        static::fresh();
        if (! array_key_exists($group, static::$data) || ! array_key_exists($key, static::$data[$group])) {
            if (count(static::$data[$group] ?? []) > 5000) {
                static::$data[$group] = [];
            }
            static::$data[$group][$key] = $load();
        }

        return static::$data[$group][$key];
    }

    public static function forget(string ...$groups): void
    {
        static::fresh();
        foreach ($groups as $g) {
            unset(static::$data[$g]);
        }
    }

    public static function flush(): void
    {
        static::$data = [];
    }

    /** Watch every write (AppServiceProvider). MySQL quotes table names with `, SQLite (tests) with ". */
    public static function watch(): void
    {
        \Illuminate\Support\Facades\DB::listen(function ($q): void {
            if (static::$data === [] || ! preg_match('/^\s*(?:insert\s+(?:ignore\s+)?into|update|delete\s+from|replace\s+into)\s+[`"]?(\w+)[`"]?/i', $q->sql, $m)) {
                return;
            }
            static::forgetTable(strtolower($m[1]));
        });
    }

    public static function forgetTable(string $table): void
    {
        foreach (array_keys(static::$data) as $g) {
            if (in_array($table, explode('+', strstr($g, ':', true) ?: $g), true)) {
                unset(static::$data[$g]);
            }
        }
    }

    protected static function fresh(): void
    {
        $app = app();
        if (static::$app?->get() !== $app) {
            static::$app = \WeakReference::create($app);
            static::$data = [];
        }
    }
}
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="Part153|TripSteps|CrewBoard|WarehouseCount|CityTrip" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
