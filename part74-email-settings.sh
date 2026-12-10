#!/usr/bin/env bash
#
# Dispatch System — Part 74: Dev panel Email + test
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part74-email-settings.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 9 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Email.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Email.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\Mail\MailTest;
use App\Support\Mail\MailSettings;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 74 (board 111): how the system sends email, and a test button. */
class Email extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.email';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedEnvelope;

    protected static ?string $navigationLabel = 'Email';

    protected static ?string $title = 'Email';

    protected static ?string $slug = 'email';

    protected static ?int $navigationSort = 5;

    public string $mode = 'env';

    public string $host = '';

    public string $port = '';

    public string $encryption = 'tls';

    public string $username = '';

    /** Typed only to change it: the saved password is never sent to the page. */
    public string $password = '';

    public bool $changePassword = false;

    public string $from_address = '';

    public string $from_name = '';

    public string $testTo = '';

    public function mount(): void
    {
        $this->fillFromSaved();
        $this->testTo = (string) (Auth::user()?->email ?? '');
    }

    protected function fillFromSaved(): void
    {
        $s = MailSettings::current();
        $this->mode = MailSettings::mode();
        $this->host = (string) ($s?->host ?? '');
        $this->port = (string) ($s?->port ?? '');
        $this->encryption = (string) ($s?->encryption ?: 'tls');
        $this->username = (string) ($s?->username ?? '');
        $this->from_address = (string) ($s?->from_address ?? '');
        $this->from_name = (string) ($s?->from_name ?: config('app.name'));
        $this->password = '';
        $this->changePassword = blank($s?->password);
    }

    public function pick(string $mode): void
    {
        if (isset(MailSettings::MODES[$mode])) {
            $this->mode = $mode;
            $this->resetErrorBag();
        }
    }

    public function save(): void
    {
        $saved = filled(MailSettings::current()?->password);
        $rules = match ($this->mode) {
            'gmail' => ['username' => 'required|email', 'from_name' => 'nullable|max:100', 'password' => ($saved ? 'nullable' : 'required').'|min:16|max:40'],
            'smtp' => ['host' => 'required|max:190', 'port' => 'required|integer|min:1|max:65535', 'encryption' => 'in:tls,ssl,none', 'username' => 'required|max:190', 'from_address' => 'required|email', 'from_name' => 'nullable|max:100', 'password' => ($saved ? 'nullable' : 'required').'|max:190'],
            default => [],
        };
        $this->validate($rules, [
            'password.min' => 'A Gmail App password has 16 letters.',
            'username.email' => 'Type the full Gmail address.',
        ], ['username' => $this->mode === 'gmail' ? 'Gmail address' : 'username', 'password' => $this->mode === 'gmail' ? 'App password' : 'password']);

        MailSettings::save([
            'mode' => $this->mode, 'host' => $this->host, 'port' => $this->port, 'encryption' => $this->encryption,
            'username' => $this->username, 'password' => $this->password, 'from_address' => $this->from_address, 'from_name' => $this->from_name,
        ], Auth::user());
        $this->fillFromSaved();
        Notification::make()->title('Saved. Send a test email to check.')->success()->send();
    }

    public function cancel(): void
    {
        $this->fillFromSaved();
        $this->resetErrorBag();
    }

    public function sendTest(): void
    {
        $this->validate(['testTo' => 'required|email'], [], ['testTo' => 'email']);
        $t = MailSettings::test($this->testTo, Auth::user());
        Notification::make()->title($t->ok ? 'Test email sent to '.$t->to : 'Not sent')->body($t->ok ? 'Look in Inbox or Spam.' : $t->message)
            ->{$t->ok ? 'success' : 'danger'}()->send();
    }

    protected function getViewData(): array
    {
        $saved = MailSettings::current();

        return [
            'status' => MailSettings::status(),
            'modes' => MailSettings::MODES,
            'hasPassword' => filled($saved?->password),
            'savedMode' => MailSettings::mode(),
            'tests' => MailSettings::ready() ? MailTest::latest('id')->limit(8)->get() : collect(),
            'today' => MailSettings::ready() ? MailTest::where('ok', true)->whereDate('created_at', today())->count() : 0,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Models/Mail/MailSetting.php
mkdir -p 'app/Models/Mail'
cat > 'app/Models/Mail/MailSetting.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Models\Mail;

use Illuminate\Database\Eloquent\Model;

/** Part 74: one row, how the system sends email. The password is stored encrypted and never shown. */
class MailSetting extends Model
{
    protected $table = 'mail_settings';

    protected $guarded = ['id'];

    protected $hidden = ['password'];

    protected function casts(): array
    {
        return ['password' => 'encrypted', 'port' => 'integer'];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Models/Mail/MailTest.php
mkdir -p 'app/Models/Mail'
cat > 'app/Models/Mail/MailTest.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Models\Mail;

use App\Models\User;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** Part 74: one "Send test email" and what happened. */
class MailTest extends Model
{
    protected $table = 'mail_tests';

    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['ok' => 'boolean'];
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Providers/AppServiceProvider.php
mkdir -p 'app/Providers'
cat > 'app/Providers/AppServiceProvider.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Providers;

use App\Models\Consolidator;
use App\Support\Navigation\DispatchNavigationManager;
use App\Support\Photos\PhotoShrinker;
use App\Support\SchemaMemo;
use Filament\Actions\DeleteAction;
use Filament\Forms\Components\FileUpload;
use Filament\Navigation\NavigationManager;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Section;
use Filament\Support\Assets\Css;
use Filament\Support\Assets\Js;
use Filament\Support\Facades\FilamentAsset;
use Filament\Tables\Table;
use Illuminate\Console\Events\CommandFinished;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Events\MigrationEnded;
use Illuminate\Database\Events\MigrationsEnded;
use Illuminate\Database\Events\SchemaLoaded;
use Illuminate\Database\QueryException;
use Illuminate\Database\Schema\Builder;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        // Speed: Schema::hasTable / hasColumn answers are remembered (App\Support\SchemaMemo); forgotten when migrations run.
        $this->app->extend('db.schema', fn ($schema) => $schema instanceof Builder ? new SchemaMemo($schema) : $schema);

        // Part 49: the whole system off (Developer panel): every panel checks it, on Livewire calls too.
        \Filament\Panel::configureUsing(fn (\Filament\Panel $panel) => $panel->authMiddleware([\App\Http\Middleware\SystemOffGate::class, \App\Http\Middleware\ChatSeen::class], isPersistent: true));
    }

    public function boot(): void
    {
        // Part 54a: a developer may open every page the Setup guide points to (like the super admin), without a role
        \Illuminate\Support\Facades\Gate::before(fn ($user) => \App\Support\Dev\Dev::is($user) ? true : null);

        // Part 74 (board 111): Dev panel › Email (Gmail or another mail server), put in when mail is first used
        $this->app->afterResolving('mail.manager', fn () => \App\Support\Mail\MailSettings::apply());

        // Part 60: Box history from the office and the Delivery app (scan stations write their own)
        \App\Support\Boxes\BoxEventHooks::register();

        // Part 62: the voice after a scan, on every panel (settings on the Voice page, mute per phone)
        \Filament\Support\Facades\FilamentView::registerRenderHook(\Filament\View\PanelsRenderHook::BODY_END, fn () => view('filament.voice.engine'));

        // Part 51: Live (Reverb) channels, only when the package is installed
        if (\App\Support\Live\Live::installed()) {
            \App\Support\Live\Live::useLocal();
            \Illuminate\Support\Facades\Broadcast::routes(['middleware' => ['web', 'auth']]);
            require base_path('routes/channels.php');
        }

        // Side menus: groups in the order of the work, clear names, numbers on what waits (App\Support\Navigation\Menu).
        $this->app->scoped(NavigationManager::class, fn () => new DispatchNavigationManager);

        // Forms are built with Filament schemas, which only pass the fields they render.
        Model::unguard();

        // Photos on this server or in a bucket (Settings → Photo storage): the public and box disks.
        \Illuminate\Support\Facades\Storage::extend('routed', function ($app, array $config) {
            $adapter = new \App\Support\Photos\Storage\RoutedAdapter($config['name'], $config);

            return new \Illuminate\Filesystem\FilesystemAdapter(new \League\Flysystem\Filesystem($adapter, $config), $adapter, $config);
        });
        // Local only: buckets as folders, to try the page without R2 (PHOTOS_FAKE_BUCKETS=1 in .env).
        if ($this->app->environment('local') && env('PHOTOS_FAKE_BUCKETS')) {
            \App\Support\Photos\Storage\PhotoStore::$fake = true;
        }
        // The page shows if a queue worker runs (Supervisor or Plesk): it is seen here.
        Event::listen(\Illuminate\Queue\Events\Looping::class, function () {
            static $last = 0;
            if (time() - $last > 60) {
                $last = time();
                \Illuminate\Support\Facades\Cache::put('photos.queue.seen', $last, 3600);
            }
        });

        Section::configureUsing(fn (Section $section) => $section->columnSpanFull());

        // Photos are made smaller on the phone before upload (longest side 1600 px), like the
        // Scan app and the Driver app. A 3 MB phone photo becomes a few hundred KB.
        // Non-photo files are not touched; small pictures (logos) are never made bigger.
        FileUpload::configureUsing(fn (FileUpload $upload) => $upload
            ->automaticallyResizeImagesMode('contain')
            ->automaticallyResizeImagesToWidth((string) PhotoShrinker::MAX_SIDE)
            ->automaticallyResizeImagesToHeight((string) PhotoShrinker::MAX_SIDE)
            ->imageResizeUpscale(false));

        // Consistent, roomier tables in every panel.
        Table::configureUsing(fn (Table $table) => $table
            ->paginationPageOptions([10, 25, 50, 100])
            ->defaultPaginationPageOption(25)
            ->striped());

        // Deleting something that is still in use (e.g. a truck that has trips) used to end in a
        // database error page. Show a clear message instead.
        DeleteAction::configureUsing(fn (DeleteAction $action) => $action->using(
            function (Model $record, DeleteAction $action): bool {
                try {
                    return (bool) $record->delete();
                } catch (QueryException $exception) {
                    if (! in_array($exception->getCode(), ['23000', '23503'], true)) {
                        throw $exception;
                    }

                    Notification::make()
                        ->title('Cannot delete this record')
                        ->body('It is still used by other records (for example trips or invoices). Remove those first.')
                        ->danger()
                        ->persistent()
                        ->send();

                    $action->halt();

                    return false;
                }
            },
        ));

        // Queue workers live for hours; start every job with fresh lookups.
        Queue::looping(function () {
            Consolidator::flushNameCache();
            SchemaMemo::reset();
        });

        // Tables changed: forget the remembered Schema answers.
        Event::listen([MigrationsEnded::class, MigrationEnded::class, SchemaLoaded::class], fn () => SchemaMemo::flush());
        Event::listen(CommandFinished::class, function ($e) {
            if (in_array($e->command, ['optimize:clear', 'cache:clear', 'migrate', 'migrate:fresh', 'migrate:rollback', 'migrate:refresh', 'migrate:reset', 'db:wipe'], true)) {
                SchemaMemo::flush();
            }
        });

        FilamentAsset::register([
            Js::make('barcode-scanner', resource_path('js/barcode-scanner.js')),
            Js::make('driver-offline', resource_path('js/driver-offline.js')),
            // Check photos: full screen with zoom, and Use photo / Retake right after a photo (board 68).
            Js::make('photo-viewer', resource_path('js/photo-viewer.js')),
            // Part 72: the big photo camera (board 108): taken only when the white button is pressed.
            Js::make('photo-camera', resource_path('js/photo-camera.js')),
            // The receiver signs on the driver's phone (Part 44).
            Js::make('sign-pad', resource_path('js/sign-pad.js')),
            // Table searches wait for Enter or the scanner (Part 45).
            Js::make('search-enter', resource_path('js/search-enter.js')),
            // Maps & routes: the stops map (Leaflet 1.9.4 + OpenStreetMap), only on the pages that show it.
            // Kept in resources/vendor so the server does not need node_modules (composer runs
            // filament:upgrade, which publishes these files, before any npm step).
            Js::make('leaflet', resource_path('vendor/leaflet/leaflet.js'))->loadedOnRequest(),
            Css::make('leaflet', resource_path('vendor/leaflet/leaflet.css'))->loadedOnRequest(),
            Js::make('trip-map', resource_path('js/trip-map.js'))->loadedOnRequest(),
            Js::make('truck-map', resource_path('js/truck-map.js'))->loadedOnRequest(),
        ]);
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
        'photo_settings', 'storage_buckets', 'ai_aging_limits', 'hub_areas', 'warehouse_coverages', 'ports', 'forwarders', 'forwarder_branches', 'rental_companies',
        'floor_fixes', // Part 64: Why on floor decisions, done again after the copy
        'warehouse_routes', 'warehouse_route_places', // Part 67: routes and their places (Sort to trips needs them)
        'mail_settings', 'mail_tests']; // Part 74: Dev panel › Email, and its tests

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
        // Part 64: the Why on floor fixes on the old system's boxes again
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Inventory\FloorFixes::reapply(), 0, false))) {
            $notes[] = $n.' Why on floor fix'.($n === 1 ? '' : 'es').' done again';
        }
        // Part 66: Setup guide › Fix for me, saved fixes done again on the old system's users, trucks and boxes
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Dev\SetupFixes::reapply(), 0, false))) {
            $notes[] = $n.' saved setup fix'.($n === 1 ? '' : 'es').' done again';
        }
        // Part 65: which Box issue types hold the box
        if ($kept['settings'] && ($n = rescue(fn () => \App\Support\Boxes\Holds::reapplyTypes(), 0, false))) {
            $notes[] = $n.' hold type'.($n === 1 ? '' : 's').' set again';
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
        AppSetting::put('dev.test_mode_at', $final ? null : now()->toIso8601String()); // Part 71: shown in Send check and System status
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

# ---------------------------------------------------------------- app/Support/Mail/MailSettings.php
mkdir -p 'app/Support/Mail'
cat > 'app/Support/Mail/MailSettings.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Mail;

use App\Models\Mail\MailSetting;
use App\Models\Mail\MailTest;
use App\Models\User;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 74 (board 111): Dev panel › Email. Gmail, another mail server (SMTP), or the server .env as before.
 * The chosen setting is put into the mail config when mail is first used, so every email (Box issues,
 * AI helper "Send email", password resets) goes out the same way.
 */
class MailSettings
{
    public const MODES = ['gmail' => '📧 Gmail', 'smtp' => '🖧 Other mail server (SMTP)', 'env' => '📄 Server .env (as now)'];

    protected static ?MailSetting $memo = null;

    public static function ready(): bool
    {
        try {
            return Schema::hasTable('mail_settings');
        } catch (Throwable) {
            return false;
        }
    }

    public static function current(): ?MailSetting
    {
        if (static::$memo) {
            return static::$memo;
        }
        if (! static::ready()) {
            return null;
        }
        $id = Cache::remember('mail.settings.id', 300, fn () => (int) MailSetting::query()->value('id'));

        return static::$memo = $id ? MailSetting::find($id) : null;
    }

    public static function forget(): void
    {
        static::$memo = null;
        Cache::forget('mail.settings.id');
    }

    public static function mode(): string
    {
        $m = static::current()?->mode;

        return isset(self::MODES[$m]) ? $m : 'env';
    }

    /** Put the saved setting into the mail config. Nothing changes for "env". */
    public static function apply(?MailSetting $s = null): void
    {
        $s ??= static::current();
        if (! $s || ! in_array($s->mode, ['gmail', 'smtp'], true) || blank($s->username)) {
            return;
        }
        $gmail = $s->mode === 'gmail';
        $enc = $gmail ? 'tls' : ($s->encryption ?: 'tls');
        $port = $gmail ? 587 : ((int) $s->port ?: ($enc === 'ssl' ? 465 : 587));
        config([
            'mail.default' => 'smtp',
            'mail.mailers.smtp.transport' => 'smtp',
            'mail.mailers.smtp.url' => null,
            'mail.mailers.smtp.host' => $gmail ? 'smtp.gmail.com' : $s->host,
            'mail.mailers.smtp.port' => $port,
            'mail.mailers.smtp.scheme' => $enc === 'ssl' ? 'smtps' : 'smtp',
            'mail.mailers.smtp.username' => $s->username,
            'mail.mailers.smtp.password' => $s->password,
            'mail.mailers.smtp.timeout' => 20,
            'mail.from.address' => $gmail ? $s->username : ($s->from_address ?: $s->username),
            'mail.from.name' => $s->from_name ?: config('app.name'),
        ]);
    }

    /** ['ok' => bool, 'title' => …, 'why' => …] for the status box. */
    public static function status(): array
    {
        $mode = static::mode();
        $mailer = $mode === 'env' ? config('mail.default') : 'smtp';
        $last = static::ready() && Schema::hasTable('mail_tests') ? MailTest::latest('id')->first() : null;
        if ($mode === 'env' && in_array($mailer, ['log', 'array'], true)) {
            return ['ok' => false, 'title' => 'Not sending.', 'why' => 'The server .env says MAIL_MAILER='.$mailer.': emails are only written to the log file.', 'last' => $last];
        }
        if ($mode !== 'env' && blank(static::current()?->password)) {
            return ['ok' => false, 'title' => 'Not ready.', 'why' => 'The password is missing. Type it below and save.', 'last' => $last];
        }
        if ($last && ! $last->ok && $last->mode === $mode) {
            return ['ok' => false, 'title' => 'Last test failed.', 'why' => $last->message, 'last' => $last];
        }
        $who = $mode === 'env' ? 'the server .env ('.$mailer.')' : (self::MODES[$mode].' · '.static::current()->username);

        return ['ok' => true, 'title' => 'Sending with '.preg_replace('/^\S+ /u', '', $who), 'why' => $last ? 'Last test '.$last->created_at->format('g:i A').($last->ok ? ' ✓' : ' ✗') : 'No test yet. Send one below.', 'last' => $last];
    }

    /** Save from the page. A blank password keeps the saved one. */
    public static function save(array $d, ?User $by = null): MailSetting
    {
        $s = MailSetting::query()->first() ?? new MailSetting;
        $mode = isset(self::MODES[$d['mode'] ?? '']) ? $d['mode'] : 'env';
        $s->fill([
            'mode' => $mode,
            'host' => $mode === 'gmail' ? 'smtp.gmail.com' : (Str::squish((string) ($d['host'] ?? '')) ?: null),
            'port' => $mode === 'gmail' ? 587 : ((int) ($d['port'] ?? 0) ?: null),
            'encryption' => $mode === 'gmail' ? 'tls' : (in_array($d['encryption'] ?? '', ['tls', 'ssl', 'none'], true) ? $d['encryption'] : 'tls'),
            'username' => Str::squish((string) ($d['username'] ?? '')) ?: null,
            'from_address' => Str::squish((string) ($d['from_address'] ?? '')) ?: null,
            'from_name' => Str::squish((string) ($d['from_name'] ?? '')) ?: null,
            'updated_by' => $by?->getKey(),
        ]);
        if (filled($d['password'] ?? null)) {
            // Gmail shows the App password in groups of 4: the spaces are not part of it
            $s->password = $mode === 'gmail' ? preg_replace('/\s+/', '', $d['password']) : $d['password'];
        }
        $s->save();
        static::forget();
        Dev::log('mail_saved', ['mode' => $mode, 'user' => $s->username], 'done', $by);

        return $s;
    }

    /** Send one test email now, with the saved setting. Never throws. */
    public static function test(string $to, ?User $by = null): MailTest
    {
        $mode = static::mode();
        $t0 = microtime(true);
        try {
            app('mail.manager')->forgetMailers();
            static::apply();
            if ($mode === 'env' && in_array(config('mail.default'), ['log', 'array'], true)) {
                throw new \RuntimeException('mailer-log');
            }
            Mail::raw("Test email from ".config('app.name')." (Dev panel › Email).\n\nSent with: ".self::MODES[$mode]."\nTime: ".now()->format('M j, Y g:i A')."\n\nIf you can read this, email is working.", function ($m) use ($to) {
                $m->to($to)->subject('Test email · '.config('app.name'));
            });
            $ok = true;
            $msg = 'Sent. Look in Inbox or Spam.';
        } catch (Throwable $e) {
            $ok = false;
            $msg = static::why($e->getMessage(), $mode);
        }
        $row = MailTest::create(['user_id' => $by?->getKey(), 'to' => $to, 'mode' => $mode, 'ok' => $ok, 'ms' => (int) round((microtime(true) - $t0) * 1000), 'message' => Str::limit($msg, 500)]);
        Dev::log('mail_test', ['to' => $to, 'mode' => $mode, 'ok' => $ok], $ok ? 'done' : 'failed', $by);

        return $row;
    }

    /** The mail server's answer in plain words. */
    public static function why(string $raw, string $mode): string
    {
        $r = Str::lower($raw);
        $gmail = $mode === 'gmail';

        return match (true) {
            $raw === 'mailer-log' => 'Not sent: mailer is "log" (written to the log only). Choose Gmail or another mail server.',
            str_contains($r, 'username and password not accepted') || str_contains($r, '535') => ($gmail ? 'Gmail said: username and password not accepted. Use an App password, not the Gmail password. Turn on 2-Step Verification first.' : 'The mail server did not accept the username or password.'),
            str_contains($r, 'application-specific password required') || str_contains($r, '534') => 'Gmail wants an App password. Turn on 2-Step Verification, then make an App password.',
            str_contains($r, 'timed out') || str_contains($r, 'timeout') => 'The mail server did not answer. The server may block port '.($gmail ? '587' : 'this port').', or the host is wrong.',
            str_contains($r, 'connection refused') || str_contains($r, 'could not be established') || str_contains($r, 'getaddrinfo') || str_contains($r, 'name or service not known') => 'Could not reach the mail server. Check the host and port.',
            str_contains($r, 'certificate') || str_contains($r, 'ssl') || str_contains($r, 'tls') => 'Secure connection failed. Try TLS with port 587, or SSL with port 465.',
            str_contains($r, 'daily') || str_contains($r, 'limit') || str_contains($r, '550 5.4.5') => 'The daily sending limit was reached. Try again tomorrow.',
            str_contains($r, 'rfc') || str_contains($r, 'address') => 'The email address looks wrong.',
            default => 'Not sent: '.Str::limit(Str::squish($raw), 200),
        };
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- database/migrations/2026_12_16_000071_mail_settings_part74.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_16_000071_mail_settings_part74.php' <<'DISPATCH_FILE_END_6'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 74 (board 111): Dev panel › Email, how the system sends email, and the test emails. */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('mail_settings')) {
            Schema::create('mail_settings', function (Blueprint $table) {
                $table->id();
                $table->string('mode', 10)->default('env'); // gmail, smtp, env
                $table->string('host')->nullable();
                $table->unsignedInteger('port')->nullable();
                $table->string('encryption', 5)->nullable(); // tls, ssl, none
                $table->string('username')->nullable();
                $table->text('password')->nullable(); // encrypted
                $table->string('from_address')->nullable();
                $table->string('from_name')->nullable();
                $table->unsignedBigInteger('updated_by')->nullable();
                $table->timestamps();
            });
        }
        if (! Schema::hasTable('mail_tests')) {
            Schema::create('mail_tests', function (Blueprint $table) {
                $table->id();
                $table->unsignedBigInteger('user_id')->nullable();
                $table->string('to');
                $table->string('mode', 10);
                $table->boolean('ok')->default(false);
                $table->unsignedInteger('ms')->nullable();
                $table->text('message')->nullable();
                $table->timestamps();
            });
        }
    }

    public function down(): void
    {
        Schema::dropIfExists('mail_tests');
        Schema::dropIfExists('mail_settings');
    }
};
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/filament/dev/email.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/email.blade.php' <<'DISPATCH_FILE_END_7'
{{-- Part 74 (board 111): Dev panel › Email --}}
@php
    $card = 'rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10';
    $field = 'w-full rounded-xl border border-slate-200 bg-white px-3.5 py-2.5 text-[14px] dark:border-white/10 dark:bg-white/5';
    $label = 'flex flex-col gap-1.5 text-[13.5px] font-bold';
    $hint = 'text-[12.5px] font-normal text-slate-500';
@endphp
<x-filament-panels::page>
<div class="ds-ml flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <p class="-mt-2 text-[14px] text-slate-500">How the system sends email: Box issue emails, the AI helper “Send email”, and password resets.</p>

    @if ($status['ok'])
        <div class="flex items-center gap-3 rounded-2xl border border-emerald-200 bg-emerald-50 px-5 py-4 dark:border-emerald-500/30 dark:bg-emerald-500/10">
            <b class="text-[22px] text-emerald-700">✓</b>
            <div><b>{{ $status['title'] }}</b><br><small class="text-slate-500">{{ $status['why'] }}{{ $today ? ' · '.$today.' test '.\Illuminate\Support\Str::plural('email', $today).' today' : '' }}</small></div>
        </div>
    @else
        <div class="flex items-center gap-3 rounded-2xl border border-red-200 bg-red-50 px-5 py-4 dark:border-red-500/30 dark:bg-red-500/10">
            <b class="text-[22px] text-red-700">✗</b>
            <div><b>{{ $status['title'] }}</b> {{ $status['why'] }}<br><small class="text-slate-500">Choose Gmail or another mail server below, save, then send a test.</small></div>
        </div>
    @endif

    <section class="{{ $card }} flex flex-col gap-4">
        <b class="text-[17px]">Send with</b>
        <div class="flex flex-wrap gap-2.5">
            @foreach ($modes as $k => $name)
                <button type="button" wire:click="pick('{{ $k }}')" @class(['rounded-xl border-2 px-4 py-2.5 font-extrabold', 'border-[#0e2433] bg-white dark:border-white dark:bg-white/10' => $mode === $k, 'border-slate-200 bg-slate-50 text-slate-600 dark:border-white/10 dark:bg-white/5 dark:text-slate-300' => $mode !== $k])>{{ $name }}@if ($savedMode === $k)<small class="ml-1.5 font-semibold text-emerald-700">· in use</small>@endif</button>
            @endforeach
        </div>

        @if ($mode === 'gmail')
            <div class="grid gap-4 md:grid-cols-2">
                <label class="{{ $label }}">Gmail address<input type="email" wire:model="username" class="{{ $field }}" placeholder="dispatch@gmail.com" autocomplete="off"><span class="{{ $hint }}">Emails go out from this account.</span>@error('username')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <label class="{{ $label }}">From name<input type="text" wire:model="from_name" class="{{ $field }}"><span class="{{ $hint }}">What the receiver sees.</span></label>
                <div class="{{ $label }}">App password
                    @if ($hasPassword && ! $changePassword)
                        <span class="{{ $field }} flex items-center justify-between font-mono">●●●● ●●●● ●●●● ●●●●<button type="button" wire:click="$set('changePassword', true)" class="font-sans font-bold text-[#2f6fb0]">Change</button></span>
                    @else
                        <input type="password" wire:model="password" class="{{ $field }} font-mono" placeholder="16 letters from Google" autocomplete="new-password">
                    @endif
                    <span class="{{ $hint }}">16 letters from Google. Not your Gmail password. Saved locked (encrypted); never shown again.</span>
                    @error('password')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror
                </div>
                <div class="rounded-xl bg-[#eef5fb] px-4 py-3 text-[13.5px] leading-relaxed dark:bg-white/5"><b>How to get an App password</b><br>1. Google Account › Security › turn on <b>2-Step Verification</b><br>2. Open <b>myaccount.google.com/apppasswords</b> › name it “Dispatch” › Create<br>3. Copy the 16 letters here. Type it in this page only, not in chat.</div>
            </div>
            <small class="text-slate-500">Gmail: smtp.gmail.com · port 587 · TLS, set by itself. Gmail sends up to about 500 emails a day.</small>
        @elseif ($mode === 'smtp')
            <div class="grid gap-4 md:grid-cols-[1fr_140px]">
                <label class="{{ $label }}">Host<input type="text" wire:model="host" class="{{ $field }}" placeholder="mail.yourcompany.com">@error('host')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <label class="{{ $label }}">Port<input type="number" wire:model="port" class="{{ $field }}" placeholder="587">@error('port')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
            </div>
            <div class="flex gap-2">
                @foreach (['tls' => 'TLS', 'ssl' => 'SSL', 'none' => 'None'] as $k => $n)
                    <button type="button" wire:click="$set('encryption', '{{ $k }}')" @class(['rounded-xl border-2 px-4 py-2 font-extrabold', 'border-[#0e2433] dark:border-white' => $encryption === $k, 'border-slate-200 text-slate-500 dark:border-white/10' => $encryption !== $k])>{{ $n }}</button>
                @endforeach
                <small class="self-center text-slate-500">TLS uses port 587, SSL uses 465.</small>
            </div>
            <div class="grid gap-4 md:grid-cols-2">
                <label class="{{ $label }}">Username<input type="text" wire:model="username" class="{{ $field }}" autocomplete="off">@error('username')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <div class="{{ $label }}">Password
                    @if ($hasPassword && ! $changePassword)
                        <span class="{{ $field }} flex items-center justify-between">●●●●●●●●<button type="button" wire:click="$set('changePassword', true)" class="font-bold text-[#2f6fb0]">Change</button></span>
                    @else
                        <input type="password" wire:model="password" class="{{ $field }}" autocomplete="new-password">
                    @endif
                    <span class="{{ $hint }}">Saved locked (encrypted); never shown again.</span>
                    @error('password')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror
                </div>
                <label class="{{ $label }}">From address<input type="email" wire:model="from_address" class="{{ $field }}">@error('from_address')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
                <label class="{{ $label }}">From name<input type="text" wire:model="from_name" class="{{ $field }}"></label>
            </div>
        @else
            <p class="rounded-xl bg-slate-50 px-4 py-3 text-[13.5px] dark:bg-white/5">Uses the <code>MAIL_…</code> lines in the server <code>.env</code>, as before. Now: mailer <b>{{ config('mail.default') }}</b>{{ in_array(config('mail.default'), ['log', 'array'], true) ? ' (written to the log only, not sent)' : '' }}.</p>
        @endif

        <div class="flex gap-2.5">
            <button type="button" wire:click="save" wire:loading.attr="disabled" class="rounded-xl bg-[#0e2433] px-5 py-2.5 font-extrabold text-white dark:bg-white dark:text-[#0e2433]">Save</button>
            <button type="button" wire:click="cancel" class="rounded-xl border border-slate-200 bg-white px-4 py-2.5 font-bold dark:border-white/10 dark:bg-white/5">Cancel</button>
        </div>
    </section>

    <section class="{{ $card }} flex flex-col gap-4">
        <b class="text-[17px]">Send a test email</b>
        <div class="flex flex-wrap items-end gap-3">
            <label class="{{ $label }} w-full max-w-[420px]">Send to<input type="email" wire:model="testTo" class="{{ $field }}"><span class="{{ $hint }}">Your email is filled in. Uses the saved setting.</span>@error('testTo')<span class="text-[12.5px] text-red-600">{{ $message }}</span>@enderror</label>
            <button type="button" wire:click="sendTest" wire:loading.attr="disabled" wire:target="sendTest" class="mb-6 rounded-xl bg-[#f6be00] px-5 py-2.5 font-black text-[#0a1219]"><span wire:loading.remove wire:target="sendTest">✉️ Send test email</span><span wire:loading wire:target="sendTest">Sending…</span></button>
        </div>
        @if ($tests->isNotEmpty())
            <table class="w-full text-[13.5px]">
                <tr class="text-left text-slate-500"><th class="p-2">When</th><th class="p-2">To</th><th class="p-2">With</th><th class="p-2">Result</th></tr>
                @foreach ($tests as $t)
                    <tr class="border-t border-slate-100 dark:border-white/10">
                        <td class="p-2 whitespace-nowrap">{{ $t->created_at->format($t->created_at->isToday() ? 'g:i A' : 'M j · g:i A') }}</td>
                        <td class="p-2">{{ $t->to }}</td>
                        <td class="p-2 whitespace-nowrap">{{ preg_replace('/^\S+ /u', '', $modes[$t->mode] ?? $t->mode) }}</td>
                        <td @class(['p-2 font-bold', 'text-emerald-700' => $t->ok, 'text-red-700' => ! $t->ok])>{{ $t->ok ? '✓ Sent in '.number_format($t->ms / 1000, 1).' s · look in Inbox or Spam' : '✗ '.$t->message }}</td>
                    </tr>
                @endforeach
            </table>
        @endif
    </section>
    <p class="text-[12.5px] text-slate-500">Kept after a Database refresh. Only developers see this page. Every save and test goes in the Dev log.</p>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- tests/Feature/EmailSettingsPart74Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/EmailSettingsPart74Test.php' <<'DISPATCH_FILE_END_8'
<?php

use App\Filament\Dev\Pages\Email;
use App\Models\Mail\MailSetting;
use App\Models\Mail\MailTest;
use App\Models\User;
use App\Support\Dev\DbRefresh;
use App\Support\Mail\MailSettings;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Mail;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    MailSettings::forget();
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->dev = User::where('email', 'dev@example.com')->firstOrFail();
    $this->actingAs($this->dev);
    Filament::setCurrentPanel(Filament::getPanel('dev'));
});

it('shows Not sending while the server .env only writes to the log, and a test says why', function () {
    config(['mail.default' => 'log']);
    $page = Livewire::test(Email::class)->assertSee('Not sending.')->assertSee('MAIL_MAILER=log')
        ->assertSee('Send test email')->assertSet('testTo', 'dev@example.com');

    $page->call('sendTest');
    $t = MailTest::sole();
    expect($t->ok)->toBeFalse()->and($t->mode)->toBe('env')->and($t->message)->toContain('mailer is "log"');
    $page->assertSee('mailer is &quot;log&quot;', false);
});

it('saves Gmail with the App password locked, puts it in the mail config, and never shows it', function () {
    $page = Livewire::test(Email::class)->call('pick', 'gmail')
        ->set('username', 'dispatch.test@gmail.com')->set('password', 'short')->call('save')->assertHasErrors(['password']);

    $page->set('password', 'abcd efgh ijkl mnop')->set('from_name', 'iCargo Dispatch')->call('save')->assertHasNoErrors();

    $s = MailSetting::sole();
    expect($s->mode)->toBe('gmail')->and($s->password)->toBe('abcdefghijklmnop')
        ->and(DB::table('mail_settings')->value('password'))->not->toContain('abcdefghijklmnop');

    MailSettings::forget();
    MailSettings::apply();
    expect(config('mail.default'))->toBe('smtp')->and(config('mail.mailers.smtp.host'))->toBe('smtp.gmail.com')
        ->and(config('mail.mailers.smtp.port'))->toBe(587)->and(config('mail.from.address'))->toBe('dispatch.test@gmail.com')
        ->and(config('mail.from.name'))->toBe('iCargo Dispatch');

    Livewire::test(Email::class)->assertSet('mode', 'gmail')->assertSet('password', '')->assertSee('●●●● ●●●● ●●●● ●●●●')
        ->assertDontSee('abcdefghijklmnop')->assertSee('in use');

    // a blank password on the next save keeps the saved one
    Livewire::test(Email::class)->set('from_name', 'New name')->call('save')->assertHasNoErrors();
    expect(MailSetting::sole()->password)->toBe('abcdefghijklmnop');
});

it('sends a test email with the saved setting and lists it', function () {
    Mail::fake();
    MailSettings::save(['mode' => 'smtp', 'host' => 'mail.example.net', 'port' => 465, 'encryption' => 'ssl', 'username' => 'u@example.net', 'password' => 'secret', 'from_address' => 'u@example.net'], $this->dev);

    Livewire::test(Email::class)->set('testTo', 'me@example.net')->call('sendTest')->assertSee('Sent in');
    expect(MailTest::sole()->ok)->toBeTrue();
    expect(config('mail.mailers.smtp.scheme'))->toBe('smtps')->and(config('mail.mailers.smtp.port'))->toBe(465);
});

it('says what went wrong in plain words, and the settings survive a Database refresh', function () {
    expect(MailSettings::why('Failed to authenticate on SMTP server with username "x": 535-5.7.8 Username and Password not accepted.', 'gmail'))->toContain('Use an App password')
        ->and(MailSettings::why('Connection could not be established with host "smtp.x": timed out', 'smtp'))->toContain('did not answer')
        ->and(MailSettings::why('stream_socket_client(): getaddrinfo failed', 'smtp'))->toContain('Check the host');

    expect(DbRefresh::KEEP)->toContain('mail_settings')->toContain('mail_tests');
});

it('is for developers only', function () {
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->get('/dev/email')->assertForbidden();
});
DISPATCH_FILE_END_8

echo "▶ Updating the database (keeps your data)"
php artisan migrate --force

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="EmailSettingsPart74Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
