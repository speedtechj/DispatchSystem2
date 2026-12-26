#!/usr/bin/env bash
#
# Dispatch System — Part 152: cache auto-on
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part152-keep-cache.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Console/Commands/SpeedKeepCached.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/SpeedKeepCached.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Support\Dev\KeepCached;
use Illuminate\Console\Command;

/** Part 152: turn the Laravel cache back on when an update left it off. */
class SpeedKeepCached extends Command
{
    protected $signature = 'speed:keep-cached';

    protected $description = 'Turn the Laravel cache (settings, routes, views) back on when it is off';

    public function handle(): int
    {
        $this->info('Laravel cache: '.KeepCached::run());

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Dev/Health.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/Health.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Dev;

use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Part 49 (board 91, Health): how the server is doing, in one look. Never shows a password or key. */
class Health
{
    /** @return list<array{t: string, v: string, d: string, warn: bool}> */
    public static function tiles(): array
    {
        $seen = (int) (Cache::get('schedule.seen') ?: Cache::get('connectors.schedule.seen') ?: Cache::get('photos.schedule.seen') ?: 0);
        $mins = $seen ? (int) floor((time() - $seen) / 60) : null;
        $jobs = Schema::hasTable('jobs') ? DB::table('jobs')->count() : 0;
        $failed = Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0;
        $worker = (int) Cache::get('photos.queue.seen', 0);
        [$pending, $last] = static::migrations();
        $free = @disk_free_space(base_path()) ?: 0;
        $total = @disk_total_space(base_path()) ?: 0;
        $log = static::logFile();
        $ssl = static::sslDays();

        return [
            ['t' => 'Scheduler', 'v' => $mins === null ? 'hindi pa nakikita' : ($mins <= 2 ? '✓ '.max(1, $mins).' min ang nakaraan' : $mins.' min ang nakaraan'), 'd' => 'schedule:run bawat minuto (Plesk › Scheduled Tasks)', 'warn' => $mins === null || $mins > 5],
            ['t' => 'Queue', 'v' => $jobs.' naghihintay · '.$failed.' bumagsak', 'd' => (config('queue.split') ? collect(\App\Support\Queues::waiting())->map(fn ($n, $q) => $q.': '.$n)->join(' · ') : 'iisang pila (patakbuhin ang setup-worker.sh para hiwalay)').' · '.($worker ? 'huling worker: '.(int) floor((time() - $worker) / 60).' min ang nakaraan' : 'queue:work'), 'warn' => $failed > 0 || $jobs > 50],
            ['t' => 'Migrations', 'v' => $pending ? $pending.' hindi pa tapos' : '✓ lahat na', 'd' => $pending ? 'php artisan migrate --force' : 'huli: '.$last, 'warn' => $pending > 0],
            ['t' => 'SSL', 'v' => $ssl === null ? '—' : ($ssl.' araw na lang'), 'd' => $ssl === null ? 'hindi masilip mula rito' : 'mag-e-expire '.now()->addDays($ssl)->format('M j, Y'), 'warn' => $ssl !== null && $ssl <= 21],
            ['t' => 'Disk', 'v' => $total ? round(100 - $free / $total * 100).'% gamit' : '—', 'd' => 'log: '.($log ? static::size(filesize($log)) : '0 B'), 'warn' => $total && $free / $total < 0.1],
            ['t' => 'Bersyon', 'v' => 'Laravel '.app()->version(), 'd' => 'PHP '.PHP_VERSION.' · '.config('app.env'), 'warn' => false],
        ];
    }

    /** @return array{0: int, 1: string} pending migrations, the last one that ran */
    public static function migrations(): array
    {
        try {
            $m = app('migrator');
            $files = array_keys($m->getMigrationFiles([database_path('migrations')]));
            $ran = $m->getRepository()->repositoryExists() ? $m->getRepository()->getRan() : [];
            $last = collect($ran)->sort()->last() ?? '—';

            return [count(array_diff($files, $ran)), str($last)->limit(48)->toString()];
        } catch (\Throwable) {
            return [0, '—'];
        }
    }

    /** Settings that are set or missing. Shows only “naka-set” or “kulang”, never the value. @return list<array{k: string, ok: bool, note: string}> */
    public static function settings(): array
    {
        $url = (string) config('app.url');
        $bucket = Schema::hasTable('storage_buckets') && \App\Models\Photos\StorageBucket::query()->get()->contains(fn ($b) => $b->isSet());

        return [
            ['k' => 'APP_KEY', 'ok' => filled(config('app.key')), 'note' => 'huwag palitan kapag may laman na'],
            ['k' => 'APP_URL', 'ok' => filled($url) && ! str_ends_with($url, '/'), 'note' => str_ends_with($url, '/') ? 'may “/” sa dulo: tanggalin' : $url],
            ['k' => 'APP_DEBUG', 'ok' => ! (config('app.debug') && app()->environment('production')), 'note' => config('app.debug') ? 'naka-on' : 'naka-off'],
            ['k' => 'Database', 'ok' => static::dbOk(), 'note' => config('database.connections.'.config('database.default').'.database')],
            ['k' => 'Mail', 'ok' => filled(config('mail.mailers.'.config('mail.default').'.host')) || config('mail.default') === 'log', 'note' => (string) config('mail.default')],
            KeepCached::healthRow(), // Part 152
            ['k' => 'Photo storage (R2)', 'ok' => $bucket, 'note' => $bucket ? 'Settings › Photo storage' : 'wala pa: nasa server ang photos'],
        ];
    }

    /** The last errors in the log, newest first. @return list<array{t: string, m: string}> */
    public static function errors(int $n = 20): array
    {
        $f = static::logFile();
        if (! $f) {
            return [];
        }
        $size = filesize($f);
        $h = fopen($f, 'r');
        fseek($h, max(0, $size - 400000));
        $chunk = (string) stream_get_contents($h);
        fclose($h);
        preg_match_all('/^\[(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\] \w+\.(ERROR|CRITICAL|ALERT|EMERGENCY): (.*)$/m', $chunk, $mm, PREG_SET_ORDER);
        $out = [];
        foreach (array_reverse($mm) as $m) {
            $msg = preg_replace('/ \{.*$/', '', $m[3]);
            $out[] = ['t' => \Illuminate\Support\Carbon::parse($m[1])->format('M j · g:i A'), 'm' => str($msg)->limit(220)->toString()];
            if (count($out) >= $n) {
                break;
            }
        }

        return $out;
    }

    protected static function logFile(): ?string
    {
        $files = glob(storage_path('logs/laravel*.log')) ?: [];
        usort($files, fn ($a, $b) => filemtime($b) <=> filemtime($a));

        return $files[0] ?? null;
    }

    protected static function dbOk(): bool
    {
        try {
            DB::select('select 1');

            return true;
        } catch (\Throwable) {
            return false;
        }
    }

    /** Days until the site's certificate runs out (looked at once every 6 hours). */
    public static function sslDays(): ?int
    {
        $host = parse_url((string) config('app.url'), PHP_URL_HOST);
        if (! $host || ! str_starts_with((string) config('app.url'), 'https') || in_array($host, ['localhost', '127.0.0.1'], true) || str_ends_with($host, '.test')) {
            return null;
        }

        return Cache::remember('dev.ssl.'.$host, 21600, function () use ($host) {
            try {
                $ctx = stream_context_create(['ssl' => ['capture_peer_cert' => true, 'verify_peer' => false, 'verify_peer_name' => false]]);
                $c = @stream_socket_client('ssl://'.$host.':443', $e, $es, 3, STREAM_CLIENT_CONNECT, $ctx);
                if (! $c) {
                    return null;
                }
                $cert = openssl_x509_parse(stream_context_get_params($c)['options']['ssl']['peer_certificate'] ?? null);

                return $cert ? (int) floor(($cert['validTo_time_t'] - time()) / 86400) : null;
            } catch (\Throwable) {
                return null;
            }
        });
    }

    public static function size(int $b): string
    {
        foreach (['B', 'KB', 'MB', 'GB'] as $u) {
            if ($b < 1024) {
                return round($b, 1).' '.$u;
            }
            $b /= 1024;
        }

        return round($b, 1).' TB';
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Dev/KeepCached.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/KeepCached.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Dev;

use App\Models\AppSetting;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Process;

/**
 * Part 152: the Laravel cache (settings, routes, events, views) makes every page faster.
 * An update clears it and turns it on again at the end; when that fails it stayed off.
 * This turns it back on by itself (scheduled every 10 minutes). Never on a computer with
 * the test tools, never while an update is writing files, and if the routes break after
 * caching, everything goes back to off as before.
 */
class KeepCached
{
    /** Files written less than this many seconds ago mean an update is running. */
    public const QUIET = 180;

    public static function isOn(): bool
    {
        return app()->configurationIsCached() && app()->routesAreCached();
    }

    /** The test tools are installed (the Mac): caching there gets in the way of changing code. */
    public static function devMachine(): bool
    {
        return is_file(base_path('vendor/bin/pest'));
    }

    /** An update script wrote files a moment ago. */
    public static function updating(?int $now = null): bool
    {
        $now ??= time();
        foreach (['app', 'routes', 'config', 'resources/views', 'bootstrap/providers.php', 'composer.lock'] as $p) {
            $path = base_path($p);
            if (! file_exists($path)) {
                continue;
            }
            if ($now - (int) filemtime($path) < static::QUIET) {
                return true;
            }
            if (is_dir($path)) {
                foreach (new \RecursiveIteratorIterator(new \RecursiveDirectoryIterator($path, \FilesystemIterator::SKIP_DOTS)) as $f) {
                    if ($now - $f->getMTime() < static::QUIET) {
                        return true;
                    }
                }
            }
        }

        return false;
    }

    /** Why it would not run now, or null when it may. */
    public static function skipReason(): ?string
    {
        return match (true) {
            static::devMachine() => 'dev computer',
            function_exists('posix_geteuid') && posix_geteuid() === 0 => 'root user (files would belong to root)',
            SystemSwitch::isOff() => 'system is off',
            static::isOn() => 'already on',
            static::updating() => 'update running',
            default => null,
        };
    }

    /** @return string what happened: on | skipped: … | failed */
    public static function run(): string
    {
        if ($why = static::skipReason()) {
            return 'skipped: '.$why;
        }
        $art = fn (string $cmd) => Process::path(base_path())->timeout(120)->run([PHP_BINARY, 'artisan', $cmd]);
        $ok = $art('optimize')->successful();
        if ($ok) {
            $art('filament:optimize');
            // a fresh run reads the cached files: if the routes open, the cache is good
            $ok = $art('route:list')->successful();
        }
        if (! $ok) {
            $art('optimize:clear');
            $art('filament:optimize-clear');
            Log::warning('Laravel cache could not be turned on: left off as before.');
            AppSetting::put('speed.cache_failed_at', now()->toDateTimeString());

            return 'failed';
        }
        AppSetting::put('speed.cache_on_at', now()->toDateTimeString());
        Log::info('Laravel cache was off: turned on again.');

        return 'on';
    }

    /** For Dev › Health. @return array{k: string, ok: bool, note: string} */
    public static function healthRow(): array
    {
        $on = static::isOn();
        $at = AppSetting::get('speed.cache_on_at');
        $failed = AppSetting::get('speed.cache_failed_at');
        $note = $on ? 'naka-on' : (static::devMachine() ? 'naka-off (dev computer: ok)' : 'naka-off: kusang i-o-on sa loob ng 10 min');
        if ($at) {
            $note .= ' · huling kusang in-on '.\Illuminate\Support\Carbon::parse($at)->format('M j, g:i A');
        }
        if ($failed && (! $at || $failed > $at)) {
            $note .= ' · pumalya '.\Illuminate\Support\Carbon::parse($failed)->format('M j, g:i A');
        }

        return ['k' => 'Laravel cache', 'ok' => $on || static::devMachine(), 'note' => $note];
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- routes/console.php
mkdir -p 'routes'
cat > 'routes/console.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Support\Photos\BoxPhotos;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Artisan::command('photos:prune', function () {
    $this->info(BoxPhotos::prune().' old box photos deleted.');
})->purpose('Delete box photos older than the keep time in Settings → Box photos');

Artisan::command('photos:work {--seconds=50}', function () {
    \Illuminate\Support\Facades\Cache::put('photos.schedule.seen', time(), 3600);
    $n = \App\Support\Photos\Storage\PhotoWork::work((int) $this->option('seconds'));
    $n && $this->info($n.' photos moved or copied.');
})->purpose('Settings → Photo storage: go on with moves and copies (the scheduler runs it every minute)');

Artisan::command('damage-emails:send', function () {
    $n = \App\Support\Mail\DamageEmails::sendDue();
    if ($n) {
        $this->info($n.' damage email(s) sent');
    }
})->purpose('Part 75: send the damage emails whose wait is over (the scheduler runs it every minute)');

Artisan::command('connectors:send {--seconds=50}', function () {
    if (! \App\Support\Connectors\Recorder::ready()) {
        return;
    }
    \Illuminate\Support\Facades\Cache::put('connectors.schedule.seen', time(), 3600);
    $r = \App\Support\Connectors\Sender::run((int) $this->option('seconds'));
    ($r['sent'] || $r['released']) && $this->info("{$r['sent']} statuses sent ({$r['saved']} saved), {$r['released']} out of the hold.");
})->purpose('Settings → Consolidator connections: send the Outbox to the connectors (the scheduler runs it every minute)');

Schedule::command('photos:prune')->dailyAt('02:30')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('floor:remind')->weekdays()->at('07:45')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 66: boxes on the floor only in the system
Schedule::command('holds:due')->dailyAt('07:40')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 65: holds that end today
Schedule::command('box-history:prune')->dailyAt('02:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 60: Box history kept 1 year
Schedule::command('photos:work')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('transfers:not-scanned')->everyFiveMinutes()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 138: boxes not scanned, no scan for 30 min
Schedule::command('ai:work')->everyFifteenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('aging:summary')->hourly()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('track:check')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('sms:work')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('track:summary')->dailyAt('18:00')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:shrink')->everyTenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
// Part 71: proof that the cron runs, even in Test mode (Send check in Consolidator connections)
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 3600))->everyMinute()->name('schedule-heartbeat');
Schedule::command('connectors:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
// Part 75 (board 112): damage emails to the consolidator whose wait is over (held in Test mode, like the statuses)
Schedule::command('damage-emails:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('hubcounts:check')->dailyAt('09:15')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());

// Part 49: the Developer panel's Health sees that the scheduler runs
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 7200))->everyMinute()->name('schedule-seen');

// Part 51: keep Reverb running when Live is set up (does nothing otherwise), and keep chats for the days set
Schedule::command('reverb:keep')->everyMinute()->withoutOverlapping(5)->runInBackground();
Schedule::command('chat:prune')->dailyAt('03:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('speed:keep-cached')->everyTenMinutes()->withoutOverlapping(10); // Part 152: Laravel cache back on when an update left it off
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/KeepCachedPart152Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/KeepCachedPart152Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Support\Dev\KeepCached;

// Part 152: the Laravel cache turns itself back on (scheduled), never on the dev computer.

it('never caches on the computer with the test tools', function () {
    expect(KeepCached::devMachine())->toBeTrue()
        ->and(KeepCached::skipReason())->toBe('dev computer')
        ->and(KeepCached::run())->toBe('skipped: dev computer');
});

it('sees an update running from fresh files', function () {
    touch(base_path('routes/console.php'));
    expect(KeepCached::updating(time()))->toBeTrue()
        ->and(KeepCached::updating(time() + 10 * 365 * 86400))->toBeFalse();
});

it('shows the cache in Dev Health', function () {
    $row = collect(\App\Support\Dev\Health::settings())->firstWhere('k', 'Laravel cache');
    expect($row)->not->toBeNull()->and($row['ok'])->toBeTrue()->and($row['note'])->toContain('naka-');
});

it('is scheduled every 10 minutes', function () {
    $this->artisan('speed:keep-cached')->expectsOutputToContain('Laravel cache: skipped')->assertSuccessful();
    expect(file_get_contents(base_path('routes/console.php')))->toContain("command('speed:keep-cached')->everyTenMinutes()");
});
DISPATCH_FILE_END_4

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="KeepCachedPart152" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo "▶ Part 152: who runs the scheduler"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; else
  ME=$(whoami); echo "  this script runs as: $ME"
  (crontab -l 2>/dev/null | grep -q "schedule:run") && echo "  ✓ scheduler runs as $ME: the cache check will work" || echo "  ⚠ no schedule:run in the crontab of $ME (send this line)"
fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
