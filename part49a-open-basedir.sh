#!/usr/bin/env bash
#
# Dispatch System — Part 49a · Database refresh: ayos sa open_basedir ng Plesk
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part49a-open-basedir.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/DatabaseRefresh.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/DatabaseRefresh.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\DevEvent;
use App\Support\Dev\DbRefresh;
use App\Support\Dev\SetupGuide;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;
use Livewire\Attributes\Url;

/** Part 49 (board 92 v2): Database refresh, warehouse → warehouse2, one button. */
class DatabaseRefresh extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.database-refresh';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedCircleStack;

    protected static ?string $navigationLabel = 'Database refresh';

    protected static ?string $title = 'Database refresh';

    protected static ?string $slug = 'refresh';

    protected static ?int $navigationSort = 5;

    public string $mode = 'test';

    public bool $asking = false;

    public bool $keep = true;

    public bool $dl = true;

    #[Url]
    public ?int $run = null;

    public function mount(): void
    {
        $this->run ??= DbRefresh::running()?->id;
    }

    public function ask(): void
    {
        $this->asking = true;
    }

    public function cancel(): void
    {
        $this->asking = false;
    }

    public function start(): void
    {
        try {
            $e = DbRefresh::start($this->keep, $this->mode === 'final', Auth::user());
        } catch (\Throwable $ex) {
            Notification::make()->title($ex->getMessage())->danger()->send();

            return;
        }
        $this->asking = false;
        $this->run = $e->id;
        if (! DbRefresh::launch($e)) {
            $e->forceFill(['status' => 'failed', 'data' => ['error' => 'Hindi mapatakbo mula sa page. Sa SSH: bash refresh-db.sh']])->save();
            Notification::make()->title('Hindi mapatakbo mula sa page. Sa SSH: bash refresh-db.sh')->warning()->send();
        }
    }

    public function startOver(): void
    {
        $this->run = null;
        Cache::forget('dev.refresh.compare');
    }

    public function download(string $name)
    {
        $p = DbRefresh::backupPath($name);
        abort_unless($p, 404);

        return response()->download($p);
    }

    protected function getViewData(): array
    {
        $whyNot = DbRefresh::whyNot();
        $supported = $whyNot === null;
        $src = $supported ? rescue(fn () => DbRefresh::source(), null, false) : null;
        $p = $this->run ? DbRefresh::progress($this->run) : null;
        $running = $p && $p['status'] === 'running';
        $cmp = $src && ! $running ? rescue(fn () => Cache::remember('dev.refresh.compare', 60, fn () => DbRefresh::compare($src, \App\Models\User::where('is_developer', true)->count())), null, false) : null;
        if ($p && in_array($p['status'], ['done'], true) && ! empty($p['data']['compare'])) {
            $cmp = $p['data']['compare'];
        }

        return [
            'supported' => $supported, 'whyNot' => $whyNot, 'src' => $src, 'dst' => DbRefresh::target(), 'cmp' => $cmp,
            'locked' => DbRefresh::locked(), 'testMode' => DbRefresh::testMode(), 'ready' => SetupGuide::readyToGoLive(),
            'blockers' => SetupGuide::problems()->take(6), 'testrun' => (SetupGuide::results()['testrun']['st'] ?? '') === 'ok',
            'p' => $p, 'running' => $running, 'steps' => DbRefresh::STEPS,
            'history' => rescue(fn () => DevEvent::with('user:id,first_name')->where('kind', 'refresh')->latest('id')->limit(6)->get(), collect(), false),
            'last' => rescue(fn () => DevEvent::where('kind', 'refresh')->where('status', 'done')->latest('id')->first(), null, false),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Dev/DbRefresh.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/DbRefresh.php' <<'DISPATCH_FILE_END_1'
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
            $say && $say($k, $note);
        };
        try {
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
            static::dropAll($dst);
            static::load($dst, $srcFile);
            $step('load', $keep ? 'pinalitan ang laman' : 'pinalitan ang lahat ng laman');

            \App\Support\SchemaMemo::flush();
            static::artisan(['migrate', '--force']);
            \App\Support\SchemaMemo::flush();
            DB::purge();
            DB::reconnect();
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
            Cache::forget('dev.setup');
            Cache::forget('dev.refresh.source');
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

        return Cache::remember('dev.refresh.bin.'.$what, 3600, function () use ($names) {
            foreach ($names as $n) {
                foreach (['/usr/bin/', '/usr/local/bin/', '/opt/plesk/mysql/bin/', ''] as $dir) {
                    if ($found = static::runnable($dir.$n)) {
                        return $found;
                    }
                }
            }

            return null;
        }) ?: null;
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

        return Cache::remember('dev.refresh.php', 3600, fn () => static::runnable(PHP_BINDIR.'/php') ?? static::runnable('php') ?? 'php');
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
        $p = new Process(array_merge([$php, 'artisan'], $args), base_path(), null, null, 1800);
        $p->run();
        if (! $p->isSuccessful()) {
            throw new RuntimeException('migrate: '.str(trim($p->getErrorOutput() ?: $p->getOutput()))->replace("\n", ' ')->limit(300));
        }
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/dev/database-refresh.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/database-refresh.blade.php' <<'DISPATCH_FILE_END_2'
<x-filament-panels::page>
@php
    $d = $p['data'] ?? [];
    $st = $p['status'] ?? null;
    $good = $st === 'done';
    $failed = in_array($st, ['failed', 'rolled_back'], true);
    $finished = $good || $failed;
@endphp
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white" @if ($running) wire:poll.2s @endif>
    @if (! $supported)
        <div class="rounded-2xl bg-[#f6f8fa] px-5 py-4 text-[14px] ring-1 ring-slate-200 dark:bg-white/5">{{ $whyNot }}</div>
    @else
    <div class="flex flex-wrap items-center gap-2">
        <small class="text-[13.5px] text-slate-500">Buong kopya ng luma papunta sa bago. Hindi binabago ang luma. May backup muna, at ibinabalik ang dati kapag may error.</small>
        <span class="ml-auto flex gap-2">
            @foreach (['test' => 'Test refresh', 'final' => 'Huling refresh (paglipat)'] as $k => $t)
                <button type="button" wire:click="$set('mode', '{{ $k }}')" @class(['h-9 rounded-xl px-3 text-[12.5px] font-bold', 'bg-[#0e2433] text-white' => $mode === $k, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => $mode !== $k])>{{ $t }}</button>
            @endforeach
        </span>
    </div>

    <div class="flex flex-col items-stretch gap-4 md:flex-row">
        <div class="flex flex-1 flex-col gap-1.5 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Luma · {{ $src['site'] ?? 'hindi makita' }}</b><span class="rounded-full bg-[#f6f8fa] px-2.5 py-0.5 text-[12px] font-extrabold ring-1 ring-slate-200 dark:bg-white/5">binabasa lang</span></span>
            <span class="font-mono text-[13.5px]">{{ $src['db'] ?? '—' }}</span>
            <small class="text-[13px] text-slate-500">{{ $src ? 'Nakita sa '.$src['path'].'/.env' : 'Walang nakitang lumang site sa tabi ng site na ito (folder na may .env, artisan at table na invoices).' }}</small>
        </div>
        <div class="hidden w-[110px] shrink-0 flex-col items-center justify-center text-center md:flex"><span class="text-[30px] text-slate-400">→</span><small class="text-[12px] font-bold text-slate-500">buong kopya</small></div>
        <div @class(['flex flex-1 flex-col gap-1.5 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $good])>
            <span class="flex flex-wrap items-center gap-2"><b class="text-[17px]">Bago · {{ $dst['site'] }}</b><span @class(['rounded-full px-2.5 py-0.5 text-[12px] font-extrabold', 'bg-[#17895e] text-white' => $good, 'bg-[#fff1dc] text-[#8a5a00]' => $testMode && ! $good, 'bg-[#f6f8fa] ring-1 ring-slate-200 dark:bg-white/5' => ! $good && ! $testMode])>{{ $good ? '✓ bagong kopya' : ($testMode ? 'test mode' : ($last ? 'kopya noong '.$last->updated_at->format('M j') : 'wala pang refresh')) }}</span></span>
            <span class="font-mono text-[13.5px]">{{ $dst['db'] }}</span>
            <small class="text-[13px] text-slate-500">{{ $testMode ? 'Test mode: naka-pause ang Connections at ang SMS hanggang sa huling refresh.' : 'Ang database ng bagong system.' }}</small>
        </div>
    </div>

    @if ($cmp)
        <div class="flex flex-col gap-2">
            <b class="text-[16px]">{{ $good ? 'Paghahambing pagkatapos ng refresh' : 'Ano ang bago sa luma (madadala ng refresh)' }}</b>
            <div class="overflow-x-auto rounded-xl ring-1 ring-slate-200 dark:ring-white/10">
                <table class="w-full min-w-[640px] text-left text-[13.5px]"><thead class="bg-[#f6f8fa] text-[12.5px] text-slate-500 dark:bg-white/5"><tr><th class="px-4 py-2.5">Table</th><th class="px-4 py-2.5">Luma ({{ $src['db'] ?? '' }})</th><th class="px-4 py-2.5">Bago ({{ $dst['db'] }})</th><th class="px-4 py-2.5">{{ $good ? 'Resulta' : 'Pagkakaiba' }}</th></tr></thead>
                <tbody>
                    @foreach (\App\Support\Dev\DbRefresh::COMPARE as $k => $label)
                        @php($a = $cmp[$k]['a'] ?? null)
                        @php($b = $cmp[$k]['b'] ?? null)
                        <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">{{ $label }}</td><td class="px-4 py-2.5 tabular-nums">{{ $a === null ? '—' : number_format($a) }}</td><td class="px-4 py-2.5 tabular-nums">{{ number_format($b) }}</td>
                            <td @class(['px-4 py-2.5 font-bold', 'text-[#17895e]' => $a === $b, 'text-[#b97412]' => $a !== $b])>{{ $a === $b ? '✓ tugma' : (($a - $b > 0 ? '+' : '').number_format($a - $b).($good ? ' · hindi tugma' : ' madadala')) }}</td></tr>
                    @endforeach
                    <tr class="border-t border-slate-100 dark:border-white/10"><td class="px-4 py-2.5 font-bold">Pinakabagong box</td><td class="px-4 py-2.5">{{ $cmp['newest']['a'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['a'])->format('M j · g:i A') : '—' }}</td><td class="px-4 py-2.5">{{ $cmp['newest']['b'] ? \Illuminate\Support\Carbon::parse($cmp['newest']['b'])->format('M j · g:i A') : '—' }}</td><td></td></tr>
                </tbody></table>
            </div>
        </div>
    @endif

    @if ($locked)
        <div class="flex items-center gap-3 rounded-2xl bg-[#0b1620] px-5 py-4 text-white"><span class="text-[20px]">🔒</span><span class="flex flex-col"><b>Naka-lock na ang refresh</b><small class="text-slate-300">Tapos na ang huling refresh (paglipat). Totoong trabaho na ang nasa {{ $dst['db'] }}, kaya hindi na ito mabubura ng refresh.</small></span></div>
    @elseif ($mode === 'final' && ! $ready)
        <div class="flex flex-col gap-2 rounded-2xl bg-[#f6f8fa] p-5 ring-1 ring-slate-300 dark:bg-white/5">
            <span class="flex items-center gap-3"><span class="grid size-10 place-items-center rounded-full bg-[#0e2433] text-[16px] text-white">🔒</span><span class="flex flex-col"><b class="text-[16px]">Hindi pa puwede ang huling refresh</b><small class="text-[13px] text-slate-500">Tapusin muna ang setup: walang Kulang at walang Mali, at tapos ang Test run.</small></span></span>
            @foreach ($blockers as $b)
                <a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => $b['step']]) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b @class(['text-[#d64236]' => $b['k'] === 'bad', 'text-[#b97412]' => $b['k'] === 'miss'])>{{ $b['k'] === 'bad' ? '✗ Mali' : '! Kulang' }}</b><span class="flex-1">{{ $b['t'] }}</span><span class="font-bold">Ayusin ›</span></a>
            @endforeach
            @if (! $testrun)<a href="{{ \App\Filament\Dev\Pages\SetupGuide::getUrl(['sel' => 'testrun']) }}" class="flex items-center gap-3 rounded-lg bg-white px-3 py-2 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5"><b class="text-slate-500">! Hindi pa</b><span class="flex-1">Test run: isang container hanggang customer</span><span class="font-bold">Ayusin ›</span></a>@endif
        </div>
    @endif

    @if (! $locked && ! $running && ! $asking && ! $finished && ($mode === 'test' || $ready))
        <div class="flex flex-wrap items-center gap-4 rounded-2xl bg-[#fff6d6] px-5 py-4 ring-1 ring-[#f6be00] dark:bg-[#f6be00]/10">
            <span class="flex flex-col"><b class="text-[16px]">{{ $last ? 'Huling refresh: '.$last->updated_at->format('M j · g:i A') : 'Wala pang refresh' }}</b><small class="text-[13px]">{{ $mode === 'test' && $blockers->isNotEmpty() ? 'May babala: '.$blockers->count().'+ Kulang o Mali sa Setup guide, pero puwede ang test refresh.' : ($mode === 'final' ? 'Huling refresh: pagkatapos nito, ititigil ang lumang system at naka-lock na ito.' : 'Puwede ang test refresh kahit kailan.') }}</small></span>
            <button type="button" wire:click="ask" @disabled(! $src) class="ml-auto h-11 rounded-xl bg-[#0e2433] px-5 text-[14px] font-black text-white disabled:opacity-40">{{ $mode === 'final' ? 'Huling refresh' : 'I-refresh ngayon' }}</button>
        </div>
    @endif

    @if ($asking && ! $running && ! $locked)
        <div class="flex flex-col gap-3 rounded-2xl bg-[#fff6f5] p-5 ring-2 ring-[#d64236] dark:bg-white/5">
            <b class="text-[17px]">I-refresh ang {{ $dst['db'] }}?</b>
            <span class="text-[14px]">Papalitan ang laman ng {{ $dst['db'] }} ng kopya ng {{ $src['db'] ?? '' }} ngayon. Mawawala ang mga test (trip, scan, count) na ginawa sa bago{{ $last ? ' mula '.$last->updated_at->format('M j') : '' }}.</span>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="keep" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Itago ang settings ng bagong system</b><small class="text-[12.5px] text-slate-500">Warehouse sections, Box sizes, Aging, Hub areas, Coverage, Ports, Hub counts, Photo storage, Help guides, Connections, at mga setting sa Admin. Hindi kasama ang SMS at ang mga test na box, trip at scan.</small></span></label>
            <label class="flex cursor-pointer items-start gap-3 rounded-xl bg-white px-4 py-3 ring-1 ring-slate-200 dark:bg-white/5"><input type="checkbox" wire:model="dl" class="mt-1 size-4 rounded"><span class="flex flex-col"><b class="text-[14px]">Ipakita ang download ng .sql ng {{ $dst['db'] }} pagkatapos ng backup</b><small class="text-[12.5px] text-slate-500">May backup din sa server, kusa (huling 5). Ito ay dagdag na kopya sa computer mo.</small></span></label>
            <span class="flex gap-2"><button type="button" wire:click="cancel" class="rounded-xl bg-white px-4 py-2.5 text-[13.5px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Huwag na</button><button type="button" wire:click="start" wire:confirm="Simulan ang refresh ng {{ $dst['db'] }}?" class="rounded-xl bg-[#d64236] px-5 py-2.5 text-[13.5px] font-black text-white">Simulan ang refresh</button></span>
        </div>
    @endif

    @if ($p)
        <div @class(['flex flex-col gap-2 rounded-2xl p-5 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/30' => $good, 'bg-[#fde7e4]/40 ring-[#d64236]/30' => $failed, 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $finished])>
            <div class="flex flex-wrap items-center gap-3">
                <b class="text-[17px]">{{ $good ? '✓ Tapos ang refresh' : ($st === 'rolled_back' ? '✗ Hindi natuloy · ibinalik ang dati' : ($failed ? '✗ Hindi natuloy' : 'Tumatakbo ang refresh…')) }}</b>
                <small class="text-[13px] text-slate-500">{{ $failed ? ($d['error'] ?? '') : ($good ? 'Puwede nang mag-test.' : 'Puwedeng isara ang page · may record sa History') }}</small>
                @if ($finished)<button type="button" wire:click="startOver" class="ml-auto rounded-xl bg-[#f6f8fa] px-4 py-2 text-[13px] font-bold ring-1 ring-slate-200 dark:bg-white/5">Balik sa simula</button>@endif
            </div>
            @php($doneKeys = array_keys($d['steps'] ?? []))
            @foreach ($steps as $k => [$t, $sub])
                @php($ok = isset($d['steps'][$k]))
                @php($now = ! $finished && ! $ok && $k === (array_keys($steps)[count($doneKeys)] ?? null))
                <div @class(['flex items-center gap-3 rounded-xl px-4 py-2 ring-1', 'bg-[#17895e]/5 ring-[#17895e]/25' => $ok, 'bg-[#fff6d6] ring-[#f6be00]' => $now, 'ring-slate-200 dark:ring-white/10' => ! $ok && ! $now, 'opacity-60' => $failed && ! $ok])>
                    <span @class(['grid size-7 shrink-0 place-items-center rounded-full text-[12.5px] font-black', 'bg-[#17895e] text-white' => $ok, 'bg-[#f6be00] text-[#0e2433]' => $now, 'bg-slate-100 text-slate-500' => ! $ok && ! $now])>{{ $ok ? '✓' : ($now ? '…' : ($failed ? '–' : $loop->iteration)) }}</span>
                    <span class="flex min-w-0 flex-1 flex-col"><b class="text-[14px]">{{ $t }}</b><small class="text-[12.5px] text-slate-500">{{ $d['steps'][$k]['note'] ?? $sub }}</small></span>
                    <span class="shrink-0 font-mono text-[12.5px] text-slate-500">{{ $d['steps'][$k]['at'] ?? '' }}</span>
                    @if ($k === 'backup' && $ok && $dl && ! empty($d['backup']))<button type="button" wire:click="download('{{ $d['backup'] }}')" class="shrink-0 rounded-lg bg-[#17895e] px-3 py-1.5 text-[12.5px] font-bold text-white">⬇ .sql</button>@endif
                </div>
            @endforeach
            @if ($st === 'rolled_back')<div class="flex items-center gap-3 rounded-xl bg-[#fff1dc] px-4 py-2 text-[13.5px] ring-1 ring-[#f0a93b]/50"><b>↺ Ibinalik ang dating {{ $dst['db'] }}</b> mula sa backup. Walang nasira. Ipadala ang pulang text.</div>@endif
        </div>
    @endif

    <div class="grid gap-4 md:grid-cols-2">
        <div class="flex flex-col gap-2 rounded-2xl bg-white p-5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <b class="text-[16px]">History</b>
            @forelse ($history as $h)
                <span class="flex flex-wrap items-center gap-3 rounded-lg bg-[#f6f8fa] px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5"><b class="w-[130px] shrink-0">{{ $h->created_at->format('M j · g:i A') }}</b>
                    <span @class(['w-[90px] shrink-0 font-extrabold', 'text-[#17895e]' => $h->status === 'done', 'text-[#b97412]' => in_array($h->status, ['rolled_back', 'running'], true), 'text-[#d64236]' => $h->status === 'failed'])>{{ ['done' => '✓ Tapos', 'rolled_back' => '↺ Ibinalik', 'failed' => '✗ Bigo', 'running' => '… Tumatakbo'][$h->status] ?? $h->status }}</span>
                    <span class="text-slate-600 dark:text-slate-300">{{ ! empty($h->data['final']) ? 'Huling refresh · ' : '' }}{{ isset($h->data['compare']['invoices']['b']) ? number_format($h->data['compare']['invoices']['b']).' box' : ($h->data['error'] ?? '') }}</span>
                    @if (! empty($h->data['backup']) && \App\Support\Dev\DbRefresh::backupPath($h->data['backup']))<button type="button" wire:click="download('{{ $h->data['backup'] }}')" class="ml-auto font-bold text-[#17895e]">⬇ .sql</button>@endif
                </span>
            @empty
                <span class="text-[13px] text-slate-500">Wala pa.</span>
            @endforelse
        </div>
        <div class="flex flex-col gap-2 rounded-2xl bg-[#0b1620] p-5 text-white">
            <b class="text-[15px]">Walang configuration</b>
            @foreach (['Binabasa ang database ng luma at bago mula sa .env nila', 'Backup ng bago bago palitan (huling 5 ang itinatago)', 'Paghahambing ng luma at bago, kusa', 'Ibinabalik ang dati kapag may error, kusa', 'Test refresh: naka-pause ang Connections at SMS; huling refresh: tuloy na ulit'] as $t)
                <span class="text-[13.5px] text-slate-300">✓ {{ $t }}</span>
            @endforeach
            <span class="pt-1 font-mono text-[12.5px] text-slate-400">o sa SSH: bash refresh-db.sh</span>
        </div>
    </div>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_2

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear

echo "▶ Running the tests"
php artisan test --filter=DeveloperPanelPart49 || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
