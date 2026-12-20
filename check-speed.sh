#!/usr/bin/env bash
# check-speed.sh — read only. Looks at why the system may be slow. Changes nothing.
# Prints counts, sizes and times only: no passwords, keys or customer data.
# Run in the app folder on the server (see the run command). Output is also saved to check-speed-output.txt
set -u
OUT="check-speed-output.txt"
exec > >(tee "$OUT") 2>&1

if [ ! -f artisan ]; then echo "✗ Run this in the app folder (where artisan is)."; exit 1; fi
PHP_BIN="$(command -v php)"
line() { echo; echo "════ $1"; }

line "1 · Server"
echo "CPU cores: $(nproc 2>/dev/null || echo ?)"
echo "Load (1/5/15 min): $(cut -d' ' -f1-3 /proc/loadavg 2>/dev/null)"
free -m 2>/dev/null | awk 'NR==1||NR==2{print}'
df -h . 2>/dev/null | awk 'NR==2{print "Disk: "$3" used of "$2" ("$5")"}'

line "2 · PHP"
echo "PHP: $($PHP_BIN -r 'echo PHP_VERSION;')  ($PHP_BIN)"
echo "Extensions: $($PHP_BIN -m 2>/dev/null | grep -Ei '^(opcache|zend opcache|redis|apcu|igbinary)$' | tr '\n' ' ')"
for INI in /opt/plesk/php/8.4/etc/php.ini /opt/plesk/php/8.4/etc/php.d/*opcache*.ini; do
  [ -f "$INI" ] && grep -HiE '^\s*opcache\.(enable|memory_consumption|max_accelerated_files|validate_timestamps|revalidate_freq|jit)\s*=' "$INI" 2>/dev/null
done
echo "Web PHP handler (PHP-FPM pools running): $(pgrep -fc 'php-fpm' 2>/dev/null || echo 0) processes"

line "3 · Laravel settings (names only, no secrets)"
for K in APP_ENV APP_DEBUG LOG_LEVEL CACHE_STORE SESSION_DRIVER QUEUE_CONNECTION DB_CONNECTION BROADCAST_CONNECTION FILESYSTEM_DISK; do
  V=$(grep -E "^${K}=" .env 2>/dev/null | head -1 | cut -d= -f2- | tr -d '"' )
  echo "$K=${V:-(not set)}"
done
grep -qE '^REDIS_HOST=' .env && echo "REDIS_HOST is set" || echo "REDIS_HOST not set"
command -v redis-server >/dev/null && echo "redis-server installed" || echo "redis-server not installed"
pgrep -x redis-server >/dev/null && echo "redis-server running" || echo "redis-server not running"

line "4 · Laravel caches (missing = slower)"
for F in bootstrap/cache/config.php bootstrap/cache/routes-v7.php bootstrap/cache/events.php bootstrap/cache/packages.php bootstrap/cache/services.php; do
  [ -f "$F" ] && echo "✓ $F" || echo "✗ $F (not cached)"
done
[ -d bootstrap/cache/filament ] && echo "✓ Filament components cached" || echo "✗ Filament components not cached"
echo "Compiled views: $(ls storage/framework/views 2>/dev/null | wc -l)"
echo "Log folder: $(du -sh storage/logs 2>/dev/null | cut -f1)  · laravel.log: $(du -sh storage/logs/laravel.log 2>/dev/null | cut -f1)"

line "5 · Background workers"
echo "queue:work processes: $(pgrep -fc 'artisan queue:work' 2>/dev/null || echo 0)"
echo "reverb processes: $(pgrep -fc 'artisan reverb' 2>/dev/null || echo 0)"
echo "schedule (cron) lines: $(crontab -l 2>/dev/null | grep -c 'schedule:run')"

line "6 · Database and app timings"
TMP=$(mktemp /tmp/speedcheck-XXXXXX.php)
cat > "$TMP" <<'PHPEOF'
<?php
$base = getcwd();
require $base.'/vendor/autoload.php';
$app = require $base.'/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
$ms = function (callable $f) { $t = microtime(true); try { $f(); } catch (\Throwable $e) { return 'error ('.class_basename($e).')'; } return round((microtime(true) - $t) * 1000).' ms'; };
$db = DB::connection();
$name = $db->getDatabaseName();
echo 'Database: '.$db->getDriverName().' '.rescue(fn () => DB::selectOne('select version() as v')->v, '?', false)."\n";
foreach (['innodb_buffer_pool_size', 'slow_query_log', 'long_query_time', 'max_connections'] as $v) {
    $r = rescue(fn () => DB::selectOne('show variables like ?', [$v]), null, false);
    echo '  '.$v.' = '.($r ? ($v === 'innodb_buffer_pool_size' ? round($r->Value / 1048576).' MB' : $r->Value) : '?')."\n";
}
echo "\nBiggest tables (rows · MB):\n";
foreach (rescue(fn () => DB::select('select table_name t, table_rows r, round((data_length+index_length)/1048576,1) mb from information_schema.tables where table_schema = ? order by (data_length+index_length) desc limit 15', [$name]), [], false) as $r) {
    printf("  %-28s %10s rows  %8s MB\n", $r->t, number_format((int) $r->r), $r->mb);
}
echo "\nRows that pile up:\n";
foreach (['sessions', 'cache', 'jobs', 'failed_jobs', 'activity_logs', 'notifications', 'truck_positions', 'connector_events', 'box_events'] as $t) {
    if (Schema::hasTable($t)) { echo '  '.str_pad($t, 20).number_format(DB::table($t)->count())."\n"; }
}
echo "\nTimings:\n";
echo '  100 × Schema::hasColumn          '.$ms(function () { for ($i = 0; $i < 100; $i++) { Schema::hasColumn('deliverylogs', 'taken_at'); } })."\n";
echo '  1 × Schema::hasTable             '.$ms(fn () => Schema::hasTable('trip_crews'))."\n";
echo '  open trips (count)               '.$ms(fn () => App\Models\Deliverylog::where('is_active', true)->count())."\n";
echo '  hub box counts (fresh)           '.$ms(fn () => App\Support\HubBoxes::counts(true))."\n";
echo '  trip warnings (all hubs)         '.$ms(fn () => App\Support\Trips\TripHealth::stacked(null))."\n";
echo '  empty-trip check × 20 trips      '.$ms(function () { foreach (App\Models\Deliverylog::latest('id')->limit(20)->get() as $t) { App\Support\Trips\TripDelete::blocker($t); } })."\n";
echo '  cache write + read               '.$ms(function () { cache()->put('speedcheck', 1, 10); cache()->get('speedcheck'); cache()->forget('speedcheck'); })."\n";
echo "\nIndexes on busy columns (✗ = no index):\n";
$want = ['tripinvoices' => ['deliverylog_id', 'deliveryloghub_id', 'invoice_id', 'logistichub_id'], 'whtripinvoices' => ['whdeliverylog_id', 'invoice_id'],
    'deliverylogs' => ['truck_id', 'logistichub_id', 'is_active'], 'invoices' => ['invoice'], 'box_events' => ['invoice_id'], 'box_photos' => ['invoice_id'],
    'delivery_attempts' => ['deliverylog_id'], 'trip_crews' => ['deliverylog_id', 'user_id'], 'activity_logs' => ['created_at', 'hub_id'], 'sessions' => ['user_id', 'last_activity']];
foreach ($want as $t => $cols) {
    if (! Schema::hasTable($t)) { continue; }
    $idx = collect(rescue(fn () => DB::select('show index from `'.$t.'`'), [], false))->where('Seq_in_index', 1)->pluck('Column_name')->all();
    $line = [];
    foreach ($cols as $c) { if (Schema::hasColumn($t, $c)) { $line[] = (in_array($c, $idx, true) ? '✓ ' : '✗ ').$c; } }
    echo '  '.str_pad($t, 20).implode('  ', $line)."\n";
}
PHPEOF
$PHP_BIN "$TMP" 2>&1 | grep -v -iE 'password|secret|token|key='
rm -f "$TMP"

line "7 · Page time from this server (3 tries, login page)"
URL=$(grep -E '^APP_URL=' .env | head -1 | cut -d= -f2- | tr -d '"')
if [ -n "$URL" ] && command -v curl >/dev/null; then
  for i in 1 2 3; do curl -s -o /dev/null -w "  try $i: %{http_code} · %{time_total}s\n" "$URL/admin/login"; done
else
  echo "  skipped"
fi

echo
echo "✓ Done. Nothing was changed. Please send the whole text above (also saved in $OUT)."
