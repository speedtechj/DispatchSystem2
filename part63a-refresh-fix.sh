#!/usr/bin/env bash
#
# Dispatch System — Part 63a: safe Database refresh and restore
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part63a-refresh-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 8 files"

# ---------------------------------------------------------------- app/Console/Commands/DevRestore.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/DevRestore.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Models\AppSetting;
use App\Support\Dev\DbRefresh;
use Illuminate\Console\Command;

/** Part 54: put back a backup of the new database (Developer › Paglipat › Ibalik). Run in the background by the page. */
class DevRestore extends Command
{
    protected $signature = 'dev:restore {file : a backup in storage/app/dev-backups} {--yes}';

    protected $description = 'Put back a backup of this database (all tables are replaced)';

    public function handle(): int
    {
        $path = DbRefresh::backupPath((string) $this->argument('file'));
        if (! $path) {
            $this->error('No such backup.');

            return self::FAILURE;
        }
        if (! $this->option('yes') && ! $this->confirm('Replace ALL tables of this database with '.basename($path).'?')) {
            return self::FAILURE;
        }
        // Part 63a: the cache table is dropped with the rest: use the file cache, and find mysql before dropping anything
        $cache = DbRefresh::cacheOff();
        if (! DbRefresh::bin('client')) {
            $this->error('No mysql program on this server.');

            return self::FAILURE;
        }
        $status = storage_path('app/'.DbRefresh::BACKUPS.'/.restore.json');
        file_put_contents($status, json_encode(['file' => basename($path), 'state' => 'running', 'at' => now()->toIso8601String()]));
        try {
            $c = DbRefresh::target();
            $pdo = new \PDO("mysql:host={$c['host']};port={$c['port']};dbname={$c['db']};charset=utf8mb4", $c['user'], $c['pass'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION]);
            DbRefresh::markBusy(true);
            $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
            foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
                $pdo->exec('DROP TABLE `'.str_replace('`', '``', $t).'`');
            }
            $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
            DbRefresh::load($c, $path);
            \App\Support\SchemaMemo::flush();
            \Illuminate\Support\Facades\DB::purge();
            \Illuminate\Support\Facades\DB::reconnect();
            DbRefresh::frameworkTables();
            AppSetting::put('dev.refresh.locked', false);
            file_put_contents($status, json_encode(['file' => basename($path), 'state' => 'done', 'at' => now()->toIso8601String()]));
            $this->info('Restored '.basename($path));

            return self::SUCCESS;
        } catch (\Throwable $e) {
            file_put_contents($status, json_encode(['file' => basename($path), 'state' => 'failed', 'error' => mb_substr($e->getMessage(), 0, 300), 'at' => now()->toIso8601String()]));
            $this->error($e->getMessage());

            return self::FAILURE;
        } finally {
            DbRefresh::markBusy(false);
            DbRefresh::cacheBack($cache, ['dev.setup', 'app.settings']);
        }
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Http/Middleware/RefreshBusy.php
mkdir -p 'app/Http/Middleware'
cat > 'app/Http/Middleware/RefreshBusy.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Http\Middleware;

use App\Support\Dev\DbRefresh;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 63a: while a Database refresh or a restore replaces the tables, every page answers
 * “Refresh in progress” (503, reloads itself) instead of a 500 error. Reads a file only, never the database.
 */
class RefreshBusy
{
    public function handle(Request $request, Closure $next): Response
    {
        if (! DbRefresh::busy()) {
            return $next($request);
        }
        $html = view('refresh-busy', ['steps' => DbRefresh::busySteps()])->render();

        return response($html, 503, ['Retry-After' => '10', 'Cache-Control' => 'no-store']);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Models/AppSetting.php
mkdir -p 'app/Models'
cat > 'app/Models/AppSetting.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Schema;

/** Small settings changed in Admin, read with AppSetting::get('key', default). */
class AppSetting extends Model
{
    protected $table = 'app_settings';

    protected $fillable = ['key', 'value'];

    protected static ?array $memo = null;

    /** The app the memo belongs to (a new app per test or per worker restart starts clean). */
    protected static ?int $memoApp = null;

    public static function get(string $key, mixed $default = null): mixed
    {
        if (static::$memoApp !== spl_object_id(app())) {
            static::$memoApp = spl_object_id(app());
            static::$memo = null;
        }
        $all = static::$memo ??= Cache::remember('app.settings', 600, fn () => Schema::hasTable('app_settings') ? static::pluck('value', 'key')->all() : []);

        return array_key_exists($key, $all) && $all[$key] !== null ? $all[$key] : $default;
    }

    /** Part 63a: forget the settings read in this request (the cache store changed, or the tables were replaced). */
    public static function forgetMemo(): void
    {
        static::$memo = null;
    }

    public static function put(string $key, mixed $value): void
    {
        static::updateOrCreate(['key' => $key], ['value' => $value]);
        Cache::forget('app.settings');
        static::$memo = null;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Boxes/BoxEvents.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/BoxEvents.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Boxes;

use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 60: Box history (audit trail). Every scan and office step of a box, one row each, never edited.
 * Writing is one small insert and never stops the work: a failure here is swallowed.
 * Shown only in the Admin, Warehouse and Company panels (not in the Scan app). Kept 1 year.
 */
class BoxEvents
{
    public const KEEP_DAYS = 365;

    /** step => [label, heroicon] */
    public const STEPS = [
        'arrived' => ['Arrived', 'heroicon-o-inbox-arrow-down'],
        'unload' => ['Unload', 'heroicon-o-arrow-down-tray'],
        'count' => ['Section count', 'heroicon-o-calculator'],
        'pick' => ['Pick', 'heroicon-o-hand-raised'],
        'sort' => ['Sort to trips', 'heroicon-o-arrows-right-left'],
        'load' => ['Load truck', 'heroicon-o-truck'],
        'hub_load' => ['Hub load', 'heroicon-o-truck'],
        'wh_load' => ['Warehouse transfer load', 'heroicon-o-arrow-up-tray'],
        'wh_unload' => ['Warehouse transfer unload', 'heroicon-o-arrow-down-tray'],
        'hub_receive' => ['Receive at hub', 'heroicon-o-building-storefront'],
        'hub_count' => ['Hub count', 'heroicon-o-calculator'],
        'port_check' => ['Port check', 'heroicon-o-clipboard-document-check'],
        'return' => ['Return', 'heroicon-o-arrow-uturn-left'],
        'return_receive' => ['Return received', 'heroicon-o-arrow-uturn-left'],
        'sea' => ['Sea shipment', 'heroicon-o-globe-asia-australia'],
        'trip' => ['Trip', 'heroicon-o-map'],
        'deliver' => ['Delivery', 'heroicon-o-check-badge'],
        'fail' => ['Not delivered', 'heroicon-o-no-symbol'],
        'undo' => ['Undo', 'heroicon-o-arrow-uturn-left'],
        'photo' => ['Photo', 'heroicon-o-camera'],
        'issue' => ['Issue', 'heroicon-o-exclamation-triangle'],
        'label' => ['Box says different', 'heroicon-o-tag'],
        'address' => ['Address', 'heroicon-o-map-pin'],
        'office' => ['Office', 'heroicon-o-computer-desktop'],
    ];

    /** Steps that are a scan on a phone (the rest are office work or the system). */
    public const SCAN_STEPS = ['unload', 'count', 'pick', 'sort', 'load', 'hub_load', 'wh_load', 'wh_unload', 'hub_receive', 'hub_count', 'port_check', 'return', 'return_receive'];

    /** Set while a scan station works, so the model hooks do not write the same step twice. */
    public static bool $quiet = false;

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('box_events');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /**
     * Write one event. $o: result, detail, code, ref_type, ref_id, meta, user, warehouse_id, logistichub_id.
     */
    public static function log(Invoice|int|null $invoice, string $step, string $title, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        try {
            BoxEvent::insert([static::row($invoice, $step, $title, $o)]);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** The same event for many boxes at once (a sea shipment that sailed, a trip that left). */
    public static function many(iterable $invoiceIds, string $step, string $title, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        $rows = collect($invoiceIds)->filter()->unique()->map(fn ($id) => static::row((int) $id, $step, $title, $o))->values();
        try {
            foreach ($rows->chunk(500) as $chunk) {
                BoxEvent::insert($chunk->all());
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    protected static function row(Invoice|int|null $invoice, string $step, string $title, array $o): array
    {
        $user = array_key_exists('user', $o) ? $o['user'] : Auth::user();
        $id = $invoice instanceof Invoice ? $invoice->getKey() : $invoice;
        $code = $o['code'] ?? ($invoice instanceof Invoice ? $invoice->invoice : null);

        return [
            'invoice_id' => $id,
            'code' => $code ? Str::limit((string) $code, 40, '') : null,
            'step' => Str::limit($step, 24, ''),
            'result' => in_array($o['result'] ?? 'ok', ['ok', 'warn', 'bad', 'info'], true) ? ($o['result'] ?? 'ok') : 'ok',
            'title' => Str::limit($title, 160, ''),
            'detail' => isset($o['detail']) && $o['detail'] !== '' ? Str::limit((string) $o['detail'], 255, '') : null,
            'user_id' => $user instanceof User ? $user->id : (is_int($user) ? $user : null),
            'warehouse_id' => $o['warehouse_id'] ?? ($user instanceof User ? $user->warehouse_id : null),
            'logistichub_id' => $o['logistichub_id'] ?? ($user instanceof User ? $user->logistichub_id : null),
            'ref_type' => $o['ref_type'] ?? null,
            'ref_id' => $o['ref_id'] ?? null,
            'device' => $o['device'] ?? static::device(),
            'meta' => isset($o['meta']) ? json_encode($o['meta']) : null,
            'created_at' => $o['at'] ?? now(),
        ];
    }

    /** "Samsung SM-A145F", "iPhone", "Laptop": short, from the browser's user agent. */
    public static function device(): ?string
    {
        if (app()->runningInConsole() && ! app()->runningUnitTests()) {
            return 'System';
        }
        $ua = (string) request()?->userAgent();
        if ($ua === '') {
            return null;
        }
        if (preg_match('/Android [\d.]+; ([^;)]+?)(?: Build|\))/', $ua, $m)) {
            $model = trim($m[1]);

            return Str::limit($model === 'K' ? 'Android phone' : $model, 60, '');
        }
        if (str_contains($ua, 'iPhone')) {
            return 'iPhone';
        }
        if (str_contains($ua, 'iPad')) {
            return 'iPad';
        }

        return str_contains($ua, 'Mobile') ? 'Phone' : 'Computer';
    }

    // ------------------------------------------------------------------ from the scan stations

    /** A scan station gave its result (ScansInvoices::scanResult): one event for the box. */
    public static function fromStation(object $station, string $status, string $message, ?Invoice $invoice): void
    {
        if (! $invoice && $status === 'success') {
            return;
        }
        $step = static::stationStep($station);
        [$refType, $refId] = static::stationRef($station);
        static::log($invoice, $step, $status === 'success' ? (static::okTitle($step, $station) ?? $message) : $message, [
            'result' => ['success' => 'ok', 'warning' => 'warn', 'danger' => 'bad'][$status] ?? 'info',
            'detail' => $status === 'success' ? static::stationDetail($station, $message) : null,
            'code' => $invoice?->invoice ?? (property_exists($station, 'lastCode') ? $station->lastCode : null),
            'ref_type' => $refType, 'ref_id' => $refId,
        ]);
    }

    public static function stationStep(object $station): string
    {
        $p = method_exists($station, 'photoStep') ? $station->photoStep() : null;

        return $p ?? match (class_basename($station)) {
            'PickStation' => 'pick',
            'SectionCountStation' => 'count',
            'HubCountStation' => 'hub_count',
            'ReturnReceiveStation' => 'return_receive',
            'ShipmentScanStation' => 'port_check',
            default => Str::limit(Str::snake(str_replace(['Station', 'Page'], '', class_basename($station))), 24, ''),
        };
    }

    /** @return array{0: ?string, 1: ?int} */
    protected static function stationRef(object $station): array
    {
        $data = property_exists($station, 'data') ? (array) $station->data : [];
        foreach (['container_id' => 'container', 'deliverylog_id' => 'trip', 'whdeliverylog_id' => 'wh_trip', 'sea_shipment_id' => 'sea', 'logistichub_id' => 'hub', 'wh_section_id' => 'section'] as $field => $type) {
            if (! empty($data[$field]) && is_numeric($data[$field])) {
                return [$type, (int) $data[$field]];
            }
        }

        return [null, null];
    }

    protected static function okTitle(string $step, object $station): ?string
    {
        return match ($step) {
            'unload' => 'Unloaded',
            'count' => 'Counted in the section',
            'pick' => 'Picked',
            'load' => 'Loaded on the truck',
            'hub_load' => 'Loaded on the hub truck',
            'wh_load' => 'Loaded for the warehouse transfer',
            'wh_unload' => 'Received from the warehouse transfer',
            'hub_receive' => 'Received at the hub',
            'hub_count' => 'Counted at the hub',
            'port_check' => 'Checked at the port',
            'return' => 'Returned',
            'return_receive' => 'Return received',
            default => null,
        };
    }

    protected static function stationDetail(object $station, string $message): ?string
    {
        $route = property_exists($station, 'route') ? $station->route : null;
        if (is_array($route) && ! empty($route['code']) && ($route['kind'] ?? '') !== 'truck') {
            return 'Section '.$route['code'].(! empty($route['name']) ? ' · '.$route['name'] : '');
        }

        return Str::limit($message, 255, '');
    }

    // ------------------------------------------------------------------ reading

    /** Events of a box, oldest first, with the people and the places named. */
    public static function timeline(Invoice $box): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $rows = BoxEvent::where('invoice_id', $box->id)->orderBy('created_at')->orderBy('id')->get();
        $users = \App\Models\User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');
        $refs = static::refNames($rows);

        $out = $rows->map(fn (BoxEvent $e) => [
            'id' => $e->id, 'at' => $e->created_at, 'step' => $e->step, 'result' => $e->result,
            'title' => $e->title, 'detail' => $e->detail, 'ref' => $refs[$e->ref_type.':'.$e->ref_id] ?? null,
            'who' => $e->user_id ? ($users[$e->user_id]->full_name ?? 'User #'.$e->user_id) : 'System',
            'role' => $e->user_id ? static::roleOf($users[$e->user_id] ?? null) : '',
            'device' => $e->device, 'meta' => (array) $e->meta, 'old' => false,
        ]);

        // boxes from before Part 60: what the box itself still says
        $first = $rows->first()?->created_at;

        return static::before($box, $first)->concat($out)->values();
    }

    /** "Before history started": the last who and when the box row still has. */
    protected static function before(Invoice $box, $first): Collection
    {
        $old = collect();
        $add = function ($at, string $step, string $title, $userId = null, ?string $detail = null) use (&$old, $first) {
            if (! $at) {
                return;
            }
            $at = $at instanceof \DateTimeInterface ? \Illuminate\Support\Carbon::instance($at) : \Illuminate\Support\Carbon::parse((string) $at); // some box columns are plain text dates
            if ($first && $at >= $first) {
                return;
            }
            $u = $userId ? \App\Models\User::find($userId) : null;
            $old->push(['id' => null, 'at' => $at, 'step' => $step, 'result' => 'info', 'title' => $title, 'detail' => $detail, 'ref' => null,
                'who' => $u?->full_name ?? '—', 'role' => static::roleOf($u), 'device' => null, 'meta' => [], 'old' => true]);
        };
        $add($box->created_at, 'arrived', 'Added from the consolidator list', null, $box->container?->container_no ? 'Container '.$box->container->container_no : null);
        $add($box->verified_at ?? null, 'unload', 'Unloaded', $box->verified_by ?? null);
        foreach (\App\Models\Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->get() as $t) {
            $add($t->loaded_at ?? null, 'load', 'Loaded on the truck', $t->loaded_by ?? null, $t->deliverylog?->trip_number ? 'Trip '.$t->deliverylog->trip_number : null);
            $add($t->delivered_at ?? null, 'deliver', 'Delivered', $t->delivered_by ?? null);
        }

        return $old->sortBy('at')->values();
    }

    protected static function roleOf(?User $u): string
    {
        if (! $u) {
            return '';
        }
        try {
            $r = $u->getRoleNames()->first();
        } catch (\Throwable) {
            $r = null;
        }
        $r = $r ? Str::of($r)->replace('_', ' ')->title()->toString() : null;
        $where = $u->logistichub_id ? (\App\Models\Logistichub::whereKey($u->logistichub_id)->value('hub_name')) : null;

        return trim(($r ?? 'Staff').($where ? ' · '.$where : ''), ' ·');
    }

    /** "container:5" => "Container CNT-0412", "trip:9" => "Trip MNL16" … */
    protected static function refNames(Collection $rows): array
    {
        $out = [];
        $ids = fn (string $t) => $rows->where('ref_type', $t)->pluck('ref_id')->filter()->unique()->all();
        if ($c = $ids('container')) {
            foreach (DB::table('containers')->whereIn('id', $c)->pluck('container_no', 'id') as $id => $no) {
                $out['container:'.$id] = 'Container '.$no;
            }
        }
        if ($t = $ids('trip')) {
            foreach (DB::table('deliverylogs')->whereIn('id', $t)->pluck('trip_number', 'id') as $id => $no) {
                $out['trip:'.$id] = 'Trip '.$no;
            }
        }
        if (($s = $ids('sea')) && Schema::hasTable('sea_shipments')) {
            foreach (DB::table('sea_shipments')->whereIn('id', $s)->pluck('code', 'id') as $id => $no) {
                $out['sea:'.$id] = 'Sea shipment '.$no;
            }
        }
        if ($h = $ids('hub')) {
            foreach (DB::table('logistichubs')->whereIn('id', $h)->pluck('hub_name', 'id') as $id => $no) {
                $out['hub:'.$id] = $no;
            }
        }

        return $out;
    }

    /** Can this user see the history of this box (Admin: all; Warehouse: own warehouse; Company: own hub)? */
    public static function canSee(?User $u, Invoice $box, string $panel): bool
    {
        if (! $u) {
            return false;
        }

        return match ($panel) {
            'admin' => true,
            'warehouse' => $u->warehouse_id && ((int) $box->warehouse_id === (int) $u->warehouse_id
                || BoxEvent::where('invoice_id', $box->id)->where('warehouse_id', $u->warehouse_id)->exists()),
            'company' => $u->logistichub_id && \App\Models\Tripinvoice::where('invoice_id', $box->id)
                ->where(fn ($q) => $q->where('logistichub_id', $u->logistichub_id)
                    // also boxes on their way TO this hub (a trip or a sea shipment going to it)
                    ->orWhereHas('deliverylog', fn ($d) => $d->where('logistichub_id', $u->logistichub_id)->orWhere('assigned_to', $u->logistichub_id)))->exists(),
            default => false,
        };
    }

    /** Delete events older than a year (nightly). */
    public static function prune(int $days = self::KEEP_DAYS): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        do {
            $ids = BoxEvent::where('created_at', '<', now()->subDays($days))->limit(5000)->pluck('id');
            $n += $ids->isEmpty() ? 0 : BoxEvent::whereIn('id', $ids)->delete();
        } while ($ids->count() === 5000);

        return $n;
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Dev/DbRefresh.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/DbRefresh.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use App\Models\DevEvent;
use Dotenv\Dotenv;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use RuntimeException;
use Symfony\Component\Process\Process;

/**
 * Part 49 (board 92 v2): a whole copy of the old system's database (warehouse) into this system's (warehouse2).
 * No configuration: the old database is read from the .env of the old site next to this one (wms beside wmsv2).
 * The old database is only read (mysqldump --single-transaction). This one is backed up first; on any error it is put back.
 */
class DbRefresh
{
    public const BACKUPS = 'dev-backups';

    public const COMPARE = ['invoices' => 'Box (invoices)', 'containers' => 'Container', 'deliverylogs' => 'Trip', 'delivered' => 'Delivered', 'users' => 'Users'];

    /** Settings of the new system, kept through a refresh when “Itago ang settings” is on (SMS and AI are not kept). */
    public const KEEP = ['wh_sections', 'wh_spots', 'box_sizes', 'app_settings', 'connector_links', 'connector_mappings', 'help_guides', 'brand_assets',
        'photo_settings', 'storage_buckets', 'ai_aging_limits', 'hub_areas', 'warehouse_coverages', 'ports', 'forwarders', 'forwarder_branches', 'rental_companies'];

    /** Kept always, even without “Itago ang settings”: this panel's history, and the sign-ins (no one is logged out). */
    public const ALWAYS = ['dev_events', 'sessions'];

    /** Part 63a: while the tables are being replaced, every web page shows “Refresh in progress” instead of an error. */
    public const BUSY = '.busy';

    /** Part 63a: the paths of mysql and mysqldump, found once per run, never in the database cache (its table is dropped). */
    protected static array $bins = [];

    /** Emptied after the copy: the old system's cache and queued jobs are not for this system. */
    public const EMPTY = ['cache', 'cache_locks', 'jobs', 'job_batches'];

    /** logistichubs columns of the new system (Hub counts), kept per hub. */
    public const HUB_COLS = ['count_mode', 'count_every', 'count_day', 'count_days', 'count_grace', 'count_spot'];

    public const STEPS = [
        'env' => ['Basahin ang .env ng luma at bago', 'walang password na kailangan mo'],
        'backup' => ['Backup ng bago', ''],
        'dump' => ['Kopyahin ang luma', 'buong kopya · hindi binabago ang luma'],
        'load' => ['Ilagay ang kopya sa bago', ''],
        'migrate' => ['php artisan migrate --force', 'ang mga table at column ng bagong system'],
        'restore' => ['Ibalik ang settings at i-pause ang Connections', ''],
        'compare' => ['Ihambing ang luma at bago', 'bilang ng bawat table'],
    ];

    // ------------------------------------------------------------------ where

    /** Why it cannot run here, in plain words, or null when it can. */
    public static function whyNot(): ?string
    {
        if (! in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true)) {
            return 'Sa server lang ito gumagana (MySQL o MariaDB). Sa Mac na naka-SQLite, walang lumang database na makokopya.';
        }
        if (! function_exists('proc_open') || in_array('proc_open', array_map('trim', explode(',', (string) ini_get('disable_functions'))), true)) {
            return 'Hindi pinapayagan ng PHP ng website na magpatakbo ng command (proc_open). Gamitin sa SSH: bash refresh-db.sh';
        }
        if (! static::bin('dump')) {
            return 'Walang mysqldump na makita sa server. Sa SSH, tingnan: command -v mysqldump';
        }

        return null;
    }

    public static function supported(): bool
    {
        return in_array(config('database.connections.'.config('database.default').'.driver'), ['mysql', 'mariadb'], true) && (bool) static::bin('dump');
    }

    public static function locked(): bool
    {
        return (bool) AppSetting::get('dev.refresh.locked', false);
    }

    public static function testMode(): bool
    {
        return (bool) AppSetting::get('dev.test_mode', false);
    }

    /** The database of this system. */
    public static function target(): array
    {
        $c = config('database.connections.'.config('database.default'));

        return ['db' => (string) ($c['database'] ?? ''), 'host' => $c['host'] ?? '127.0.0.1', 'port' => (string) ($c['port'] ?? 3306), 'user' => (string) ($c['username'] ?? ''), 'pass' => (string) ($c['password'] ?? ''), 'site' => parse_url((string) config('app.url'), PHP_URL_HOST) ?: basename(base_path())];
    }

    /** The old site's database, found by its .env in a folder next to this one. */
    public static function source(): ?array
    {
        return Cache::remember('dev.refresh.source', 300, function () {
            $me = static::target();
            $paths = ($env = env('DEV_REFRESH_SOURCE')) ? [$env] : array_map(fn ($d) => $d.'/.env', glob(dirname(base_path()).'/*', GLOB_ONLYDIR) ?: []);
            $found = [];
            foreach ($paths as $p) {
                if (realpath(dirname($p)) === realpath(base_path()) || ! is_file($p) || ! is_file(dirname($p).'/artisan')) {
                    continue;
                }
                try {
                    $e = Dotenv::parse((string) file_get_contents($p));
                } catch (\Throwable) {
                    continue;
                }
                $c = ['db' => $e['DB_DATABASE'] ?? '', 'host' => $e['DB_HOST'] ?? '127.0.0.1', 'port' => (string) ($e['DB_PORT'] ?? 3306), 'user' => $e['DB_USERNAME'] ?? '', 'pass' => (string) ($e['DB_PASSWORD'] ?? ''),
                    'site' => parse_url((string) ($e['APP_URL'] ?? ''), PHP_URL_HOST) ?: basename(dirname($p)), 'path' => dirname($p)];
                if (! in_array($e['DB_CONNECTION'] ?? 'mysql', ['mysql', 'mariadb'], true) || ! $c['db'] || $c['db'] === $me['db']) {
                    continue;
                }
                try {
                    if (! static::pdo($c)->query("SHOW TABLES LIKE 'invoices'")->fetch()) {
                        continue;
                    }
                } catch (\Throwable) {
                    continue;
                }
                $found[] = $c;
            }
            // more than one: the folder whose name starts this one's (wms for wmsv2)
            usort($found, fn ($a, $b) => (int) str_starts_with(basename(base_path()), basename($b['path'])) <=> (int) str_starts_with(basename(base_path()), basename($a['path'])));

            return $found[0] ?? null;
        });
    }

    protected static function pdo(array $c): \PDO
    {
        return new \PDO("mysql:host={$c['host']};port={$c['port']};dbname={$c['db']};charset=utf8mb4", $c['user'], $c['pass'], [\PDO::ATTR_ERRMODE => \PDO::ERRMODE_EXCEPTION, \PDO::ATTR_TIMEOUT => 5]);
    }

    /** @return array<string, array{a: ?int, b: ?int}> */
    public static function compare(?array $src = null, int $addedDevs = 0): array
    {
        $src ??= static::source();
        $q = fn (\PDO $p, string $sql) => (int) $p->query($sql)->fetchColumn();
        $sql = ['invoices' => 'select count(*) from invoices', 'containers' => 'select count(*) from containers', 'deliverylogs' => 'select count(*) from deliverylogs',
            'delivered' => 'select count(*) from invoices where is_delivered = 1', 'users' => 'select count(*) from users'];
        $a = $src ? static::pdo($src) : null;
        $b = DB::connection()->getPdo();
        $out = [];
        foreach ($sql as $k => $s) {
            $out[$k] = ['a' => $a ? $q($a, $s) : null, 'b' => $q($b, $s) - ($k === 'users' ? $addedDevs : 0)];
        }
        $out['newest'] = ['a' => $a ? $a->query('select max(created_at) from invoices')->fetchColumn() : null, 'b' => $b->query('select max(created_at) from invoices')->fetchColumn()];

        return $out;
    }

    // ------------------------------------------------------------------ run

    public static function running(): ?DevEvent
    {
        return DevEvent::where('kind', 'refresh')->where('status', 'running')->where('updated_at', '>=', now()->subMinutes(30))->latest('id')->first();
    }

    public static function start(bool $keep, bool $final, ?\App\Models\User $by): DevEvent
    {
        if (static::running()) {
            throw new RuntimeException('May tumatakbo nang refresh.');
        }
        if (static::locked()) {
            throw new RuntimeException('Naka-lock na ang refresh: tapos na ang paglipat.');
        }
        if ($final && ! SetupGuide::readyToGoLive()) {
            throw new RuntimeException('Hindi pa puwede ang huling refresh: may Kulang o Mali pa sa Setup guide.');
        }

        return Dev::log('refresh', ['keep' => $keep, 'final' => $final, 'steps' => []], 'running', $by);
    }

    /** Run the refresh in the background (from the page). Returns false when the server does not allow it. */
    public static function launch(DevEvent $e): bool
    {
        $php = static::php();
        try {
            Process::fromShellCommandline('nohup '.escapeshellarg($php).' artisan dev:refresh --event='.$e->id.' >> '.escapeshellarg(storage_path('logs/dev-refresh.log')).' 2>&1 &', base_path())->run();

            return true;
        } catch (\Throwable $ex) {
            report($ex);

            return false;
        }
    }

    /** Do every step. $say gets each step as it finishes (the command prints it). */
    public static function run(DevEvent $e, ?callable $say = null): DevEvent
    {
        $d = $e->data ?? [];
        $keep = (bool) ($d['keep'] ?? true);
        $final = (bool) ($d['final'] ?? false);
        $dir = storage_path('app/'.self::BACKUPS);
        @mkdir($dir, 0700, true);
        $stamp = now()->format('Y-m-d-His');
        $tmp = [];
        $loaded = false;
        $backup = null;
        $step = function (string $k, string $note = '') use (&$d, $e, $say) {
            $d['steps'][$k] = ['at' => now()->format('H:i:s'), 'note' => $note];
            static::persist($e, 'running', $d);
            static::busy() && static::markBusy(true);
            $say && $say($k, $note);
        };
        // Part 63a: the database cache is dropped with the other tables, so nothing here may use it
        $cache = static::cacheOff();
        try {
            if (! static::bin('client') || ! static::bin('dump')) {
                throw new RuntimeException('Walang mysql o mysqldump na makita sa server.');
            }
            $src = static::source() ?? throw new RuntimeException('Walang nakitang lumang site sa tabi ng site na ito (folder na may .env at table na invoices).');
            $dst = static::target();
            $d['src'] = $src['db'].' · '.$src['site'];
            $d['dst'] = $dst['db'].' · '.$dst['site'];
            $step('env', $src['db'].' → '.$dst['db']);

            $backup = $dir.'/'.$dst['db'].'-'.$stamp.'.sql.gz';
            static::dump($dst, $backup);
            $d['backup'] = basename($backup);
            $step('backup', basename($backup).' · '.Health::size(filesize($backup)));

            $srcFile = $tmp[] = $dir.'/.source-'.$stamp.'.sql.gz';
            static::dump($src, $srcFile);
            $step('dump', Health::size(filesize($srcFile)).' · hindi binabago ang luma');

            // what is kept: the settings tables, Hub count settings, and the developer accounts
            $tables = array_values(array_filter(array_merge(self::ALWAYS, $keep ? self::KEEP : []), fn ($t) => Schema::hasTable($t)));
            $keepFile = $tmp[] = $dir.'/.keep-'.$stamp.'.sql';
            static::dump($dst, $keepFile, $tables, true);
            $kept = ['tables' => $tables, 'settings' => $keep, 'hubs' => $keep && Schema::hasColumn('logistichubs', 'count_mode') ? DB::table('logistichubs')->get(array_merge(['id'], self::HUB_COLS))->map(fn ($r) => (array) $r)->all() : []];
            $devs = Schema::hasColumn('users', 'is_developer') ? DB::table('users')->where('is_developer', true)->get()->map(fn ($r) => (array) $r)->all() : [];

            $loaded = true;
            static::markBusy(true);
            static::dropAll($dst);
            static::load($dst, $srcFile);
            $step('load', $keep ? 'pinalitan ang laman' : 'pinalitan ang lahat ng laman');

            \App\Support\SchemaMemo::flush();
            static::artisan(['migrate', '--force']);
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::frameworkTables();
            $d['steps']['load']['at'] ??= now()->format('H:i:s');
            $restored = static::restore($dst, $kept, $keepFile, $devs, $final);
            $d['added_devs'] = $restored['added'];
            static::persist($e, 'running', $d);
            $step('migrate', 'tapos');
            $step('restore', $restored['note']);

            $cmp = static::compare($src, $restored['added']);
            $bad = collect($cmp)->except('newest')->filter(fn ($r) => $r['a'] !== $r['b'])->keys();
            $d['compare'] = $cmp;
            if ($bad->isNotEmpty()) {
                throw new RuntimeException('Hindi tugma pagkatapos ng kopya: '.$bad->map(fn ($k) => self::COMPARE[$k] ?? $k)->join(', '));
            }
            $step('compare', 'tugma: '.number_format($cmp['invoices']['b']).' box, '.number_format($cmp['containers']['b']).' container, '.number_format($cmp['deliverylogs']['b']).' trip');

            if ($final) {
                AppSetting::put('dev.refresh.locked', true);
            }
            $d['done_at'] = now()->toIso8601String();
            static::persist($e, 'done', $d);
        } catch (\Throwable $ex) {
            $d['error'] = str($ex->getMessage())->limit(400)->toString();
            if ($loaded && $backup && is_file($backup)) {
                try {
                    static::dropAll(static::target());
                    static::load(static::target(), $backup);
                    \App\Support\SchemaMemo::flush();
                    DB::purge();
                    DB::reconnect();
                    static::frameworkTables();
                    $d['rolled_back'] = true;
                } catch (\Throwable $ex2) {
                    $d['error'] .= ' · Hindi naibalik: '.str($ex2->getMessage())->limit(200);
                }
            }
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
            static::persist($e, ! empty($d['rolled_back']) ? 'rolled_back' : 'failed', $d);
            $say && $say('error', $d['error']);
        } finally {
            foreach ($tmp as $f) {
                @unlink($f);
            }
            static::prune($dir);
            static::markBusy(false);
            static::cacheBack($cache, ['dev.setup', 'dev.refresh.source', 'app.settings']);
        }

        return DevEvent::find($e->id) ?? $e;
    }

    /** The run's progress, in the database when the table is there, and always in a file (the tables are replaced while it runs). */
    protected static function persist(DevEvent $e, string $status, array $d): void
    {
        $row = ['kind' => 'refresh', 'status' => $status, 'data' => json_encode($d), 'user_id' => $e->user_id, 'created_at' => $e->created_at, 'updated_at' => now()];
        @file_put_contents(storage_path('app/'.self::BACKUPS.'/.run.json'), json_encode(['id' => $e->id] + $row));
        try {
            DB::table('dev_events')->updateOrInsert(['id' => $e->id], $row);
        } catch (\Throwable) {
            // the table is being replaced: the file has it
        }
    }

    /** The progress of a run, from the database or, while its tables are replaced, from the file. */
    public static function progress(int $id): ?array
    {
        try {
            if ($e = DevEvent::find($id)) {
                return ['status' => $e->status, 'data' => $e->data ?? [], 'at' => $e->updated_at];
            }
        } catch (\Throwable) {
        }
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);

        return $f && (int) $f['id'] === $id ? ['status' => $f['status'], 'data' => json_decode($f['data'], true) ?? [], 'at' => now()] : null;
    }

    // ------------------------------------------------------------------ the database work

    /** @return array{note: string, added: int} */
    protected static function restore(array $dst, array $kept, string $keepFile, array $devs, bool $final): array
    {
        $notes = [];
        $added = 0;
        if ($kept['tables']) {
            foreach ($kept['tables'] as $t) {
                if (Schema::hasTable($t)) {
                    DB::statement('SET FOREIGN_KEY_CHECKS=0');
                    DB::table($t)->truncate();
                }
            }
            static::load($dst, $keepFile);
            foreach ($kept['hubs'] as $h) {
                DB::table('logistichubs')->where('id', $h['id'])->update(array_intersect_key($h, array_flip(self::HUB_COLS)));
            }
            if (Schema::hasTable('app_settings')) {
                DB::table('app_settings')->where('key', 'like', 'sms.%')->delete();
            }
            if ($kept['settings']) {
                $notes[] = 'ibinalik ang settings ('.(count($kept['tables']) - count(array_intersect($kept['tables'], self::ALWAYS))).' table)';
            }
        }
        foreach (self::EMPTY as $t) {
            if (Schema::hasTable($t)) {
                DB::table($t)->truncate();
            }
        }
        // developer accounts: the old database has none
        foreach ($devs as $u) {
            $have = DB::table('users')->where('email', $u['email'])->first();
            if ($have) {
                DB::table('users')->where('id', $have->id)->update(['is_developer' => true, 'is_active' => true]);
            } else {
                unset($u['id']);
                DB::table('users')->insert(array_intersect_key($u, array_flip(Schema::getColumnListing('users'))));
                $added++;
            }
        }
        AppSetting::put('dev.test_mode', ! $final);
        if (Schema::hasTable('connector_links')) {
            $mine = array_map('intval', (array) json_decode((string) AppSetting::get('dev.paused_links', '[]'), true));
            if ($final) {
                // go-live: the connections this panel paused for testing run again
                DB::table('connector_links')->whereIn('id', $mine)->update(['paused_at' => null]);
                AppSetting::put('dev.paused_links', '[]');
                $mine && $notes[] = 'tuloy na ulit ang Connections';
            } else {
                $ids = DB::table('connector_links')->whereNull('paused_at')->pluck('id')->all();
                DB::table('connector_links')->whereIn('id', $ids)->update(['paused_at' => now()]);
                AppSetting::put('dev.paused_links', json_encode(array_values(array_unique(array_merge($mine, $ids)))));
                $notes[] = 'naka-pause ang Connections (test)';
            }
        }
        DB::statement('SET FOREIGN_KEY_CHECKS=1');

        return ['note' => implode(' · ', $notes) ?: 'tapos', 'added' => $added];
    }

    public static function bin(string $what): ?string
    {
        $names = $what === 'dump' ? ['mysqldump', 'mariadb-dump'] : ['mysql', 'mariadb'];

        if (array_key_exists($what, static::$bins)) {
            return static::$bins[$what];
        }
        foreach ($names as $n) {
            foreach (['/usr/bin/', '/usr/local/bin/', '/opt/plesk/mysql/bin/', ''] as $dir) {
                if ($found = static::runnable($dir.$n)) {
                    return static::$bins[$what] = $found;
                }
            }
        }

        return static::$bins[$what] = null;
    }

    /**
     * The full path of a program that can be run, or null. Asked through the shell, because Plesk's open_basedir
     * does not let PHP itself look at /usr/bin or /opt/plesk (is_file would fail there).
     */
    protected static function runnable(string $path): ?string
    {
        try {
            $p = new Process(['bash', '-c', str_contains($path, '/') ? 'test -x '.escapeshellarg($path).' && echo '.escapeshellarg($path) : 'command -v '.escapeshellarg($path)]);
            $p->run();
            $out = trim($p->getOutput());

            return $p->isSuccessful() && $out !== '' ? $out : null;
        } catch (\Throwable) {
            return null;
        }
    }

    /** The command-line PHP (the web runs PHP-FPM, so PHP_BINARY is not it there). */
    public static function php(): string
    {
        if (PHP_SAPI === 'cli') {
            return PHP_BINARY;
        }

        return static::$bins['php'] ??= static::runnable(PHP_BINDIR.'/php') ?? static::runnable('php') ?? 'php';
    }

    /** A file with the login for the mysql tools, readable only by this user, so no password is on a command line. */
    protected static function cnf(array $c): string
    {
        $f = tempnam(sys_get_temp_dir(), 'devdb');
        chmod($f, 0600);
        $q = fn ($v) => '"'.str_replace(['\\', '"'], ['\\\\', '\\"'], (string) $v).'"';
        file_put_contents($f, "[client]\nuser={$q($c['user'])}\npassword={$q($c['pass'])}\nhost={$q($c['host'])}\nport={$c['port']}\n");

        return $f;
    }

    protected static function shell(string $cmd, string $cnf): void
    {
        $p = new Process(['bash', '-c', 'set -o pipefail; '.$cmd], base_path(), null, null, 3600);
        $p->run();
        @unlink($cnf);
        if (! $p->isSuccessful()) {
            throw new RuntimeException(str(trim($p->getErrorOutput()) ?: 'error '.$p->getExitCode())->replace(["\n"], ' ')->limit(300)->toString());
        }
    }

    public static function dump(array $c, string $file, array $tables = [], bool $dataOnly = false): void
    {
        $cnf = static::cnf($c);
        $opts = '--single-transaction --quick --routines --triggers --no-tablespaces --default-character-set=utf8mb4'.($dataOnly ? ' --no-create-info --complete-insert --skip-triggers' : '');
        $list = $tables ? ' '.implode(' ', array_map('escapeshellarg', $tables)) : '';
        $out = str_ends_with($file, '.gz') ? ' | gzip > '.escapeshellarg($file) : ' > '.escapeshellarg($file);
        static::shell(escapeshellarg(static::bin('dump')).' --defaults-extra-file='.escapeshellarg($cnf).' '.$opts.' '.escapeshellarg($c['db']).$list.$out, $cnf);
    }

    public static function load(array $c, string $file): void
    {
        $cnf = static::cnf($c);
        $in = str_ends_with($file, '.gz') ? 'gzip -dc '.escapeshellarg($file).' | ' : 'cat '.escapeshellarg($file).' | ';
        static::shell($in.escapeshellarg(static::bin('client')).' --defaults-extra-file='.escapeshellarg($cnf).' --init-command='.escapeshellarg('SET FOREIGN_KEY_CHECKS=0').' '.escapeshellarg($c['db']), $cnf);
    }

    protected static function dropAll(array $c): void
    {
        $pdo = static::pdo($c);
        $pdo->exec('SET FOREIGN_KEY_CHECKS=0');
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'BASE TABLE'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP TABLE `'.str_replace('`', '``', $t).'`');
        }
        foreach ($pdo->query("SHOW FULL TABLES WHERE Table_type = 'VIEW'")->fetchAll(\PDO::FETCH_NUM) as [$t]) {
            $pdo->exec('DROP VIEW `'.str_replace('`', '``', $t).'`');
        }
        $pdo->exec('SET FOREIGN_KEY_CHECKS=1');
    }

    protected static function artisan(array $args): void
    {
        $php = static::php();
        // the cache table may not be there yet: migrate uses the file cache
        $p = new Process(array_merge([$php, 'artisan'], $args), base_path(), ['CACHE_STORE' => 'file'], null, 1800);
        $p->run();
        if (! $p->isSuccessful()) {
            throw new RuntimeException('migrate: '.str(trim($p->getErrorOutput() ?: $p->getOutput()))->replace("\n", ' ')->limit(300));
        }
    }

    // ------------------------------------------------------------------ Part 63a: safe while the tables are replaced

    /** Use the file cache from here on when the cache is in the database. Returns the store to go back to. */
    public static function cacheOff(): ?string
    {
        $was = config('cache.default');
        if (config('cache.stores.'.$was.'.driver') !== 'database') {
            return null;
        }
        app('cache')->setDefaultDriver('file');
        \App\Models\AppSetting::forgetMemo();

        return $was;
    }

    /** Back to the database cache, and forget these keys in both stores; never fails, even with no cache table. */
    public static function cacheBack(?string $was, array $forget = []): void
    {
        foreach ($forget as $k) {
            rescue(fn () => Cache::forget($k), null, false);
        }
        if ($was) {
            app('cache')->setDefaultDriver($was);
            \App\Models\AppSetting::forgetMemo();
            foreach ($forget as $k) {
                rescue(fn () => Cache::forget($k), null, false);
            }
        }
    }

    /** Laravel's own tables (cache, sessions, jobs): the old database may not have them. */
    public static function frameworkTables(): void
    {
        $s = Schema::connection(null);
        if (! $s->hasTable('cache')) {
            $s->create('cache', function ($t) {
                $t->string('key')->primary();
                $t->mediumText('value');
                $t->integer('expiration')->index();
            });
        }
        if (! $s->hasTable('cache_locks')) {
            $s->create('cache_locks', function ($t) {
                $t->string('key')->primary();
                $t->string('owner');
                $t->integer('expiration')->index();
            });
        }
        if (! $s->hasTable('sessions')) {
            $s->create('sessions', function ($t) {
                $t->string('id')->primary();
                $t->foreignId('user_id')->nullable()->index();
                $t->string('ip_address', 45)->nullable();
                $t->text('user_agent')->nullable();
                $t->longText('payload');
                $t->integer('last_activity')->index();
            });
        }
        if (! $s->hasTable('jobs')) {
            $s->create('jobs', function ($t) {
                $t->id();
                $t->string('queue')->index();
                $t->longText('payload');
                $t->unsignedTinyInteger('attempts');
                $t->unsignedInteger('reserved_at')->nullable();
                $t->unsignedInteger('available_at');
                $t->unsignedInteger('created_at');
            });
        }
        if (! $s->hasTable('job_batches')) {
            $s->create('job_batches', function ($t) {
                $t->string('id')->primary();
                $t->string('name');
                $t->integer('total_jobs');
                $t->integer('pending_jobs');
                $t->integer('failed_jobs');
                $t->longText('failed_job_ids');
                $t->mediumText('options')->nullable();
                $t->integer('cancelled_at')->nullable();
                $t->integer('created_at');
                $t->integer('finished_at')->nullable();
            });
        }
        if (! $s->hasTable('failed_jobs')) {
            $s->create('failed_jobs', function ($t) {
                $t->id();
                $t->string('uuid')->unique();
                $t->text('connection');
                $t->text('queue');
                $t->longText('payload');
                $t->longText('exception');
                $t->timestamp('failed_at')->useCurrent();
            });
        }
    }

    public static function busyPath(): string
    {
        return storage_path('app/'.self::BACKUPS.'/'.self::BUSY);
    }

    /** Mark (or clear) the time the tables are being replaced. Touched at every step, so a stopped run frees the site after 30 minutes. */
    public static function markBusy(bool $on): void
    {
        $f = static::busyPath();
        if ($on) {
            @mkdir(dirname($f), 0700, true);
            @touch($f);
        } else {
            @unlink($f);
        }
    }

    /** True while a refresh or a restore is replacing the tables (and it was alive in the last 30 minutes). */
    public static function busy(): bool
    {
        $f = static::busyPath();
        clearstatcache(true, $f);

        return is_file($f) && filemtime($f) >= time() - 1800;
    }

    /** The steps done so far, for the “Refresh in progress” page: read from the file only, never the database. */
    public static function busySteps(): array
    {
        $f = @json_decode((string) @file_get_contents(storage_path('app/'.self::BACKUPS.'/.run.json')), true);
        $d = is_array($f) ? (json_decode((string) ($f['data'] ?? ''), true) ?? []) : [];

        return collect(self::STEPS)->map(fn ($s, $k) => ['t' => $s[0], 'done' => isset($d['steps'][$k])])->all();
    }

    /** Keep the last 5 backups. */
    protected static function prune(string $dir): void
    {
        $files = glob($dir.'/*.sql.gz') ?: [];
        usort($files, fn ($a, $b) => filemtime($b) <=> filemtime($a));
        foreach (array_slice($files, 5) as $f) {
            @unlink($f);
        }
    }

    public static function backupPath(string $name): ?string
    {
        $p = storage_path('app/'.self::BACKUPS.'/'.basename($name));

        return is_file($p) && str_ends_with($p, '.sql.gz') ? $p : null;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- bootstrap/app.php
mkdir -p 'bootstrap'
cat > 'bootstrap/app.php' <<'DISPATCH_FILE_END_5'
<?php

use Illuminate\Foundation\Application;
use Illuminate\Foundation\Configuration\Exceptions;
use Illuminate\Foundation\Configuration\Middleware;

return Application::configure(basePath: dirname(__DIR__))
    ->withRouting(
        web: __DIR__.'/../routes/web.php',
        commands: __DIR__.'/../routes/console.php',
        health: '/up',
    )
    ->withMiddleware(function (Middleware $middleware) {
        // Plain Laravel routes (e.g. the PDF receipt) send guests to the Filament login.
        $middleware->redirectGuestsTo(fn () => route('filament.admin.auth.login'));
        // Part 63a: “Refresh in progress” instead of a 500 while a Database refresh replaces the tables
        $middleware->prepend(\App\Http\Middleware\RefreshBusy::class);
    })
    ->withExceptions(function (Exceptions $exceptions) {
        //
    })->create();
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- resources/views/refresh-busy.blade.php
mkdir -p 'resources/views'
cat > 'resources/views/refresh-busy.blade.php' <<'DISPATCH_FILE_END_6'
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta http-equiv="refresh" content="10">
<title>Refresh in progress</title>
<style>
body{margin:0;min-height:100vh;display:flex;align-items:center;justify-content:center;background:#f3f5f7;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;color:#0e2433}
.card{background:#fff;border-radius:18px;padding:28px 32px;max-width:440px;width:calc(100% - 48px);box-shadow:0 0 0 1px #e2e8f0}
h1{font-size:20px;margin:0 0 6px}p{margin:0 0 18px;color:#5b6b78;font-size:14px;line-height:1.5}
li{list-style:none;display:flex;gap:10px;align-items:center;font-size:14px;padding:6px 0}ul{margin:0;padding:0}
.d{width:20px;height:20px;border-radius:50%;display:inline-flex;align-items:center;justify-content:center;font-size:12px;background:#eef2f5;color:#5b6b78}
.ok .d{background:#17895e;color:#fff}.now .d{background:#f0c043;color:#0e2433}
</style>
</head>
<body>
<div class="card">
<h1>Refresh in progress</h1>
<p>The database is being updated. This page opens again by itself when it is done, usually in a few minutes.</p>
<ul>
@php($cur = collect($steps)->search(fn ($s) => ! $s['done']))
@foreach ($steps as $k => $s)
<li class="{{ $s['done'] ? 'ok' : ($k === $cur ? 'now' : '') }}"><span class="d">{{ $s['done'] ? '✓' : ($k === $cur ? '…' : '') }}</span>{{ $s['t'] }}</li>
@endforeach
</ul>
</div>
</body>
</html>
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- tests/Feature/RefreshCachePart63aTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RefreshCachePart63aTest.php' <<'DISPATCH_FILE_END_7'
<?php

use App\Models\AppSetting;
use App\Support\Dev\DbRefresh;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Schema;

uses(RefreshDatabase::class);

afterEach(function () {
    DbRefresh::markBusy(false);
    @unlink(storage_path('app/'.DbRefresh::BACKUPS.'/.run.json'));
});

it('finds mysql without the database cache, even when the cache table is gone (the bug of Dec 8)', function () {
    config(['cache.default' => 'database']);
    Schema::drop('cache');

    // before Part 63a this asked the cache table and threw “Table cache doesn't exist”
    $was = DbRefresh::cacheOff();
    expect($was)->toBe('database')->and(config('cache.default'))->toBe('file');
    DbRefresh::bin('client');
    Cache::put('x', 1, 60);
    AppSetting::get('anything');

    DbRefresh::cacheBack($was, ['dev.setup', 'app.settings']);
    expect(config('cache.default'))->toBe('database');
});

it('makes Laravel’s own tables again when the old database has none', function () {
    Schema::drop('cache');
    Schema::drop('sessions');
    DbRefresh::frameworkTables();

    expect(Schema::hasTable('cache'))->toBeTrue()
        ->and(Schema::hasTable('cache_locks'))->toBeTrue()
        ->and(Schema::hasTable('sessions'))->toBeTrue()
        ->and(Schema::hasTable('jobs'))->toBeTrue();
});

it('shows Refresh in progress instead of an error while the tables are replaced', function () {
    @mkdir(storage_path('app/'.DbRefresh::BACKUPS), 0700, true);
    file_put_contents(storage_path('app/'.DbRefresh::BACKUPS.'/.run.json'), json_encode(['id' => 1, 'status' => 'running',
        'data' => json_encode(['steps' => ['env' => ['at' => '1'], 'backup' => ['at' => '1'], 'dump' => ['at' => '1']]])]));
    DbRefresh::markBusy(true);

    $this->get(route('filament.admin.auth.login'))->assertStatus(503)->assertSee('Refresh in progress')->assertSee('Ilagay ang kopya sa bago');

    // a run that stopped long ago does not keep the site closed
    touch(DbRefresh::busyPath(), time() - 3600);
    $this->get(route('filament.admin.auth.login'))->assertOk();

    DbRefresh::markBusy(false);
    $this->get(route('filament.admin.auth.login'))->assertOk();
});
DISPATCH_FILE_END_7

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter='RefreshCachePart63aTest|DeveloperPanelPart49Test' || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
