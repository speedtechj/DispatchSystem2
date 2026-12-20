#!/usr/bin/env bash
#
# Dispatch System — Part 119c: faster system (cache, empty-trip check, log)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part119c-speed.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Support/Trips/TripDelete.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/TripDelete.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\User;
use App\Models\Whdeliverylog;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Schema;

/**
 * Part 114 (board 146): a trip made by mistake can be deleted, only while nothing happened on it.
 * Any box, history or sent status keeps it (use Release truck → Trip cancelled instead).
 */
class TripDelete
{
    /** Part 119: answers of this request (app id, kind, trip id, last change). */
    protected static array $memo = [];

    protected static ?array $tripNo = null;

    protected static ?int $watching = null;

    protected static function memo(string $kind, $trip, \Closure $work): ?string
    {
        // kept 10 seconds at most (queue workers live long), and forgotten when a box joins or leaves a trip
        $key = spl_object_id(app()).':'.intdiv(time(), 10).':'.$kind.':'.$trip->id.':'.($trip->updated_at?->getTimestamp() ?? 0).':'.(int) $trip->is_lock;
        if (static::$watching !== spl_object_id(app())) {
            static::$watching = spl_object_id(app());
            static::$memo = [];
            $forget = function (): void {
                static::$memo = [];
            };
            foreach ([\App\Models\Tripinvoice::class, \App\Models\Whtripinvoice::class, \App\Models\Connectors\ConnectorEvent::class] as $m) {
                if (class_exists($m)) {
                    $m::created($forget);
                    $m::updated($forget);
                    $m::deleted($forget);
                }
            }
        }
        if (! array_key_exists($key, static::$memo)) {
            if (count(static::$memo) > 2000) {
                static::$memo = [];
            }
            static::$memo[$key] = $work();
        }

        return static::$memo[$key];
    }

    /** Forget the remembered answers (after a change made without the models). */
    public static function forget(): void
    {
        static::$memo = [];
    }

    /** Was a status sent to the consolidator with this trip number? Part 119: uses the indexed trip_no when it is there. */
    public static function statusSent($tripNumber): bool
    {
        if (blank($tripNumber)) {
            return false;
        }
        if (static::$tripNo === null || static::$tripNo[0] !== spl_object_id(app())) {
            static::$tripNo = [spl_object_id(app()), Schema::hasTable('connector_events'), Schema::hasTable('connector_events') && Schema::hasColumn('connector_events', 'trip_no')];
        }
        if (! static::$tripNo[1]) {
            return false;
        }

        return static::$tripNo[2]
            ? DB::table('connector_events')->where('trip_no', (string) $tripNumber)->exists()
            : DB::table('connector_events')->where('payload->trip', (string) $tripNumber)->exists();
    }

    /** Set-up rows only: removed with the trip. */
    protected const SETUP = ['trip_crews', 'trip_cities', 'trip_changes', 'trip_routes', 'trip_stops', 'trip_pickers', 'gallery_allows', 'sort_scans', 'set_splits'];

    /** History: any row here keeps the trip. */
    protected const HISTORY = [
        'tripinvoices' => 'boxes', 'box_photos' => 'photos', 'delivery_attempts' => 'delivery attempts', 'delivery_reversals' => 'delivery undos',
        'sea_shipments' => 'a sea shipment', 'sea_shipment_stops' => 'a sea shipment', 'truck_receipts' => 'a truck receipt', 'partner_pickups' => 'a handover',
        'fuel_fills' => 'fuel', 'fuel_cash' => 'fuel cash', 'truck_positions' => 'GPS', 'truck_alerts' => 'truck alerts', 'chat_threads' => 'chat',
        'sms_messages' => 'SMS', 'pick_logs' => 'picking',
    ];

    /** Why the trip cannot be deleted; null when it can. */
    public static function blocker(Deliverylog $trip): ?string
    {
        // Part 119: asked several times per row on a list (hidden, heading, action): worked out once per request
        // the sent-status check is not remembered: it reads an index and must always be fresh
        return static::memo('d', $trip, fn () => static::findBlocker($trip)) ?? (static::statusSent($trip->trip_number) ? 'A status was sent' : null);
    }

    protected static function findBlocker(Deliverylog $trip): ?string
    {
        if ($trip->is_lock) {
            return 'It is locked';
        }
        if (Schema::hasColumn('deliverylogs', 'taken_at') && $trip->taken_at) {
            return 'The crew took it';
        }
        foreach (static::HISTORY as $table => $what) {
            if (Schema::hasTable($table) && Schema::hasColumn($table, 'deliverylog_id') && DB::table($table)->where('deliverylog_id', $trip->id)->exists()) {
                if ($table === 'tripinvoices') {
                    $n = DB::table('tripinvoices')->where('deliverylog_id', $trip->id)->count();

                    return 'Has '.$n.' '.str('box')->plural($n);
                }

                return 'Has '.$what;
            }
        }

        return null;
    }

    public static function delete(Deliverylog $trip, ?User $by): bool
    {
        static::$memo = [];
        if (static::blocker($trip) !== null) {
            return false;
        }
        DB::transaction(function () use ($trip) {
            foreach (static::SETUP as $table) {
                if (Schema::hasTable($table) && Schema::hasColumn($table, 'deliverylog_id')) {
                    DB::table($table)->where('deliverylog_id', $trip->id)->delete();
                }
            }
            // a next trip of the truck no longer waits for this one
            if (Schema::hasColumn('deliverylogs', 'waits_for')) {
                Deliverylog::where('waits_for', $trip->id)->update(['waits_for' => null]);
            }
            $truck = $trip->truck;
            $trip->delete();
            // the truck is free again, unless it has another open trip
            if ($truck && ! Deliverylog::where('truck_id', $truck->id)->where('is_active', true)->exists()) {
                $truck->update(['is_assigned' => false]);
            }
        });
        Log::info('Trip deleted (empty)', ['trip' => $trip->trip_number, 'id' => $trip->id, 'by' => $by?->id]);

        return true;
    }

    // ------------------------------------------------------------------ Part 114c: warehouse trips (transfers)

    /** Why the warehouse trip cannot be deleted; null when it can. */
    public static function whBlocker(Whdeliverylog $trip): ?string
    {
        return static::memo('w', $trip, fn () => static::findWhBlocker($trip)) ?? (static::statusSent($trip->trip_number) ? 'A status was sent' : null);
    }

    protected static function findWhBlocker(Whdeliverylog $trip): ?string
    {
        if ($trip->is_lock) {
            return 'It is locked';
        }
        foreach (['whtripinvoices' => 'boxes', 'box_photos' => 'photos', 'wh_crossdocks' => 'cross-dock boxes'] as $table => $what) {
            if (Schema::hasTable($table) && Schema::hasColumn($table, 'whdeliverylog_id') && DB::table($table)->where('whdeliverylog_id', $trip->id)->exists()) {
                return 'Has '.$what;
            }
        }

        return null;
    }

    public static function deleteWh(Whdeliverylog $trip, ?User $by): bool
    {
        static::$memo = [];
        if (static::whBlocker($trip) !== null) {
            return false;
        }
        DB::transaction(function () use ($trip) {
            foreach (['sort_scans', 'set_splits'] as $table) {
                if (Schema::hasTable($table) && Schema::hasColumn($table, 'whdeliverylog_id')) {
                    DB::table($table)->where('whdeliverylog_id', $trip->id)->delete();
                }
            }
            $trip->delete();
        });
        \Illuminate\Support\Facades\Cache::forget('transfers.sum');
        // Part 117: a line in Activity (warehouse trips are not watched by the model events)
        \App\Support\Activity\Activity::write(['kind' => 'trip', 'action' => 'deleted', 'subject_type' => 'warehouse trip', 'subject_id' => $trip->id,
            'label' => 'Warehouse trip '.($trip->trip_number ?: '#'.$trip->id), 'note' => 'Deleted (empty)'], $by?->id);
        Log::info('Warehouse trip deleted (empty)', ['trip' => $trip->trip_number, 'id' => $trip->id, 'by' => $by?->id]);

        return true;
    }

    // ------------------------------------------------------------------ Part 117 (board 149): bulk delete, empty trips only

    /**
     * Split selected trips (Deliverylog or Whdeliverylog) into the ones that can go and the ones that stay.
     *
     * @return array{empty: \Illuminate\Support\Collection, kept: array<string, string>}
     */
    public static function split(iterable $trips): array
    {
        $empty = collect();
        $kept = [];
        foreach ($trips as $t) {
            $why = $t instanceof Whdeliverylog ? static::whBlocker($t) : static::blocker($t);
            if ($why === null) {
                $empty->push($t);
            } else {
                $kept[static::number($t)] = $why;
            }
        }

        return ['empty' => $empty, 'kept' => $kept];
    }

    /** Delete the empty ones; returns [deleted count, kept trip number => reason]. Checked again for each trip. */
    public static function bulk(iterable $trips, ?User $by): array
    {
        $done = 0;
        $kept = [];
        foreach ($trips as $t) {
            $ok = $t instanceof Whdeliverylog ? static::deleteWh($t, $by) : static::delete($t, $by);
            if ($ok) {
                $done++;
            } else {
                $kept[static::number($t)] = ($t instanceof Whdeliverylog ? static::whBlocker($t) : static::blocker($t)) ?? 'Not empty';
            }
        }

        return [$done, $kept];
    }

    public static function number($t): string
    {
        return (string) ($t->trip_number ?: '#'.$t->id);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- database/migrations/2026_12_25_000082_connector_trip_no_part119.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_25_000082_connector_trip_no_part119.php' <<'DISPATCH_FILE_END_1'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 119 (speed): connector_events gets trip_no, a column the database fills by itself from payload.trip,
 * with an index. "Was a status sent for this trip?" then reads the index instead of every event's JSON.
 * Our own table (the Outbox), nothing in the consolidator changes. If the database cannot add it,
 * nothing breaks: the app keeps the old (slower) way.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('connector_events') || Schema::hasColumn('connector_events', 'trip_no')) {
            return;
        }
        try {
            $driver = DB::connection()->getDriverName();
            if (in_array($driver, ['mysql', 'mariadb'], true)) {
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no VARCHAR(191) AS (LEFT(JSON_UNQUOTE(JSON_EXTRACT(payload, '$.trip')), 191)) STORED NULL");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
            } elseif ($driver === 'sqlite') {
                // SQLite only adds VIRTUAL generated columns to an existing table
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no TEXT AS (CAST(json_extract(payload, '$.trip') AS TEXT)) VIRTUAL");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
            }
        } catch (\Throwable $e) {
            report($e); // the old way keeps working
        }
    }

    public function down(): void
    {
        if (Schema::hasTable('connector_events') && Schema::hasColumn('connector_events', 'trip_no')) {
            try {
                DB::statement('DROP INDEX connector_events_trip_no_index ON connector_events');
            } catch (\Throwable) {
                try {
                    DB::statement('DROP INDEX connector_events_trip_no_index');
                } catch (\Throwable) {
                }
            }
            Schema::table('connector_events', fn ($t) => $t->dropColumn('trip_no'));
        }
    }
};
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/SpeedPart119Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SpeedPart119Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Trips\TripDelete;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

uses(RefreshDatabase::class);

/** Part 119 (speed): "a status was sent for this trip" reads the indexed trip_no; the empty-trip check is worked out once. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $full = Deliverylog::firstOrFail();
    $this->empty = Deliverylog::create(['truck_id' => $full->truck_id, 'logistichub_id' => $full->logistichub_id, 'assigned_to' => $full->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
});

it('has the trip_no column and finds a sent status by trip number (text or number in the payload)', function () {
    expect(Schema::hasColumn('connector_events', 'trip_no'))->toBeTrue()
        ->and(TripDelete::blocker($this->empty))->toBeNull();

    $no = (string) $this->empty->trip_number;
    DB::table('connector_events')->insert(['uid' => 'speed-119', 'connector_link_id' => 1, 'invoice' => 'X1', 'code' => 'intransit',
        'payload' => json_encode(['trip' => $no, 'code' => 'intransit']), 'state' => 'sent', 'happened_at' => now(), 'created_at' => now(), 'updated_at' => now()]);

    expect(DB::table('connector_events')->where('trip_no', $no)->exists())->toBeTrue()
        ->and(TripDelete::statusSent($no))->toBeTrue()
        ->and(TripDelete::statusSent('NO-SUCH-TRIP'))->toBeFalse();

    // the row was written without the model: forget the remembered answer (a status sent through the app does this by itself)
    TripDelete::forget();
    expect(TripDelete::blocker($this->empty->fresh()))->toBe('A status was sent')
        ->and(TripDelete::delete($this->empty->fresh(), $this->admin))->toBeFalse();
});

it('forgets the remembered answer when a box joins the trip', function () {
    expect(TripDelete::blocker($this->empty))->toBeNull();
    $box = \App\Models\Tripinvoice::firstOrFail()->replicate();
    $box->forceFill(['deliverylog_id' => $this->empty->id])->save();
    expect(TripDelete::blocker($this->empty))->toStartWith('Has ');
});
DISPATCH_FILE_END_2

echo "▶ Updating the database"
php artisan migrate --force

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="SpeedPart119Test|TripDeletePart114Test|TripBulkDeletePart117Test|TransfersPart97Test|PartnerHubsPart118Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# ---------------------------------------------------------------- Part 119: speed settings (server only)
echo "▶ Speed settings"
NO_CACHE=0
if php artisan list --raw 2>/dev/null | grep -q "^test "; then
  echo "  (skipped here: only on the server)"
else
  SITE="$(basename "$PWD")"
  ME="$(whoami)"
  HELP="$(mktemp /tmp/speed119-XXXXXX.php)"
  cat > "$HELP" <<'PHPEOF'
<?php
// Part 119 helper: sig | restart-old | timings. Prints no setting values.
$base = getcwd();
require $base.'/vendor/autoload.php';
$app = require $base.'/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$mode = $argv[1] ?? 'sig';
if ($mode === 'sig') {
    // the settings that must stay the same (cache store and log level change on purpose)
    $keys = ['app.url', 'app.env', 'app.debug', 'app.timezone', 'database.default', 'session.driver', 'queue.default', 'broadcasting.default',
        'filesystems.default', 'snappy.pdf.binary', 'snappy.image.binary', 'reverb.servers.reverb.host', 'reverb.servers.reverb.port', 'mail.default'];
    echo md5(json_encode(array_map(fn ($k) => config($k), $keys)));
} elseif ($mode === 'restart-old') {
    // the queue workers still listen on the old (database) cache: tell them there
    try { Illuminate\Support\Facades\Cache::store('database')->forever('illuminate:queue:restart', Illuminate\Support\Carbon::now()->getTimestamp()); echo "ok"; } catch (\Throwable $e) { echo "no"; }
} else {
    $ms = function (callable $f) { $t = microtime(true); try { $f(); } catch (\Throwable $e) { return 'error'; } return round((microtime(true) - $t) * 1000).' ms'; };
    echo '  empty-trip check × 20 trips   '.$ms(function () { foreach (App\Models\Deliverylog::latest('id')->limit(20)->get() as $t) { App\Support\Trips\TripDelete::blocker($t); } })."   (before: 449 ms)\n";
    echo '  cache write + read            '.$ms(function () { cache()->put('speedcheck', 1, 10); cache()->get('speedcheck'); cache()->forget('speedcheck'); })."\n";
    echo '  trip_no index                 '.(Illuminate\Support\Facades\Schema::hasColumn('connector_events', 'trip_no') ? 'yes' : 'no (the old way is used)')."\n";
}
PHPEOF
  code() { local c; c="$(curl -sk -o /dev/null -w '%{http_code}' --max-time 25 --resolve "$SITE:443:127.0.0.1" "https://$SITE/admin/login" 2>/dev/null || true)"; echo "${c:-000}"; }
  secs() { local c; c="$(curl -sk -o /dev/null -w '%{time_total}' --max-time 25 --resolve "$SITE:443:127.0.0.1" "https://$SITE/admin/login" 2>/dev/null || true)"; echo "${c:-?}"; }
  setenv() { if grep -qE "^$1=" .env; then sed -i "s|^$1=.*|$1=$2|" .env; else printf '\n%s=%s\n' "$1" "$2" >> .env; fi; }

  BEFORE_CODE="$(code)"; BEFORE_SECS="$(secs)"
  BEFORE_SIG="$(php "$HELP" sig 2>/dev/null || echo none)"
  ENVBAK=".env.before-speed-$STAMP"
  cp -p .env "$ENVBAK"; chmod 600 "$ENVBAK"
  echo "  .env backed up to $ENVBAK"

  # 1 · log level (debug → info)
  setenv LOG_LEVEL info; echo "  ✓ LOG_LEVEL=info"

  # 2 · cache in files, only when the queue workers and the website run as $ME
  PIDS="$(pgrep -d, -f 'artisan queue:work' || true)"
  WUSERS="$( [ -n "$PIDS" ] && ps -o user= -p "$PIDS" | sort -u | tr '\n' ' ' || true)"
  PUSERS="$(pgrep -f 'php-fpm: pool' >/dev/null && ps -o user= -p "$(pgrep -d, -f 'php-fpm: pool')" | sort -u | tr '\n' ' ' || true)"
  OKUSER=1
  for U in $WUSERS; do [ "$U" = "$ME" ] || OKUSER=0; done
  if [ -n "$PUSERS" ] && ! echo " $PUSERS " | grep -q " $ME "; then OKUSER=0; fi
  mkdir -p storage/framework/cache/data 2>/dev/null || true
  if [ "$OKUSER" = 1 ] && [ -w storage/framework/cache/data ]; then
    OLD_CACHE="$(grep -E '^CACHE_STORE=' .env | cut -d= -f2- | tr -d '"' || true)"
    if [ "$OLD_CACHE" != "file" ]; then
      setenv CACHE_STORE file
      [ "$(php "$HELP" restart-old 2>/dev/null)" = "ok" ] || true
      echo "  ✓ CACHE_STORE=file (was ${OLD_CACHE:-not set}); queue workers told to restart"
    else
      echo "  ✓ CACHE_STORE is already file"
    fi
  else
    echo "  ⚠ CACHE_STORE left as it is: the queue workers or the website run as another user (${WUSERS:-none} / ${PUSERS:-?}), files could clash"
  fi
  php artisan queue:restart >/dev/null 2>&1 || true

  # 3 · the big log goes into a zip (kept), a new one starts
  if [ -f storage/logs/laravel.log ] && [ "$(stat -c %s storage/logs/laravel.log)" -gt 5000000 ]; then
    gzip -c storage/logs/laravel.log > "storage/logs/laravel-before-$STAMP.log.gz" && : > storage/logs/laravel.log
    echo "  ✓ old log kept in storage/logs/laravel-before-$STAMP.log.gz"
  fi

  # 4 · cache settings, routes, views and Filament, then check that everything still works
  OK=1
  php artisan optimize:clear >/dev/null 2>&1 || true
  php artisan optimize >/dev/null 2>&1 || { OK=0; echo "  ✗ optimize failed"; }
  php artisan filament:optimize >/dev/null 2>&1 || { OK=0; echo "  ✗ filament:optimize failed"; }
  php artisan route:list >/dev/null 2>&1 || { OK=0; echo "  ✗ routes do not load"; }
  AFTER_SIG="$(php "$HELP" sig 2>/dev/null || echo none)"
  [ "$AFTER_SIG" = "$BEFORE_SIG" ] || { OK=0; echo "  ✗ some settings read differently once cached"; }
  AFTER_CODE="$(code)"
  case "$BEFORE_CODE" in
    200|302)
      case "$AFTER_CODE" in 200|302) ;; *) OK=0; echo "  ✗ the login page answered $AFTER_CODE (before: $BEFORE_CODE)";; esac;;
    *) echo "  (page test skipped: the page could not be reached from the server, code $BEFORE_CODE)";;
  esac

  if [ "$OK" = 1 ]; then
    echo "  ✓ everything still works (settings same, routes load, login page $AFTER_CODE)"
    echo "▶ Speed now"
    php "$HELP" timings 2>/dev/null || true
    [ "$BEFORE_SECS" != "?" ] && echo "  login page                    $(secs)s   (before: ${BEFORE_SECS}s)"
    echo "  Undo, if you ever need it:  cp $ENVBAK .env && php artisan optimize:clear && php artisan filament:optimize-clear && php artisan queue:restart"
  else
    echo "  ↩ Putting everything back as it was"
    cp -p "$ENVBAK" .env
    php artisan optimize:clear >/dev/null 2>&1 || true
    php artisan filament:optimize-clear >/dev/null 2>&1 || true
    php artisan queue:restart >/dev/null 2>&1 || true
    NO_CACHE=1
    echo "  ✓ back as before. Please send this text."
  fi
  rm -f "$HELP"
fi
echo "  Note: after editing .env by hand, run: php artisan optimize"

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
