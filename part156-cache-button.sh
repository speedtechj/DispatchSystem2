#!/usr/bin/env bash
#
# Dispatch System — Part 156: cache button
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part156-cache-button.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Health.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Health.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Support\Dev\Health as H;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;

/** Part 49 (board 91, Health at errors). */
class Health extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.health';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedHeart;

    protected static ?string $navigationLabel = 'Health at errors';

    protected static ?string $title = 'Health at errors';

    protected static ?string $slug = 'health';

    protected static ?int $navigationSort = 3;

    /** Part 156: the ⚡ Turn on cache button on the Laravel cache row. */
    public function turnOnCache(): void
    {
        $r = \App\Support\Dev\KeepCached::run(true);
        $n = \Filament\Notifications\Notification::make();
        match (true) {
            $r === 'on' => $n->title('Laravel cache is on')->success(),
            $r === 'failed' => $n->title('Cache could not be turned on')->body(\App\Support\Dev\KeepCached::lastError())->danger()->persistent(),
            default => $n->title(ucfirst($r))->info(),
        };
        $n->send();
    }

    protected function getViewData(): array
    {
        return ['tiles' => H::tiles(), 'settings' => H::settings(), 'errors' => H::errors()];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Dev/KeepCached.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/KeepCached.php' <<'DISPATCH_FILE_END_1'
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

    /** Why it would not run now, or null when it may. By hand (the Health button) an update does not hold it back. */
    public static function skipReason(bool $byHand = false): ?string
    {
        return match (true) {
            static::devMachine() => 'dev computer',
            function_exists('posix_geteuid') && posix_geteuid() === 0 => 'root user (files would belong to root)',
            SystemSwitch::isOff() => 'system is off',
            static::isOn() => 'already on',
            ! $byHand && static::updating() => 'update running',
            default => null,
        };
    }

    /** @return string what happened: on | skipped: … | failed */
    public static function run(bool $byHand = false): string
    {
        if ($why = static::skipReason($byHand)) {
            return 'skipped: '.$why;
        }
        // Part 156: 512 MB (the command line has 128 MB) and the error kept, so a failure says why
        $art = fn (string $cmd) => Process::path(base_path())->timeout(180)->run([PHP_BINARY, '-d', 'memory_limit=512M', 'artisan', $cmd]);
        $error = null;
        foreach (['optimize', 'filament:optimize', 'route:list'] as $cmd) { // a fresh route:list reads the cached files
            $r = $art($cmd);
            if (! $r->successful()) {
                $error = $cmd.': '.static::firstError($r->errorOutput()."\n".$r->output());
                break;
            }
        }
        if ($error) {
            $art('optimize:clear');
            $art('filament:optimize-clear');
            Log::warning('Laravel cache could not be turned on: '.$error);
            AppSetting::put('speed.cache_failed_at', now()->toDateTimeString());
            AppSetting::put('speed.cache_error', $error);

            return 'failed';
        }
        AppSetting::put('speed.cache_error', null);
        AppSetting::put('speed.cache_on_at', now()->toDateTimeString());
        Log::info('Laravel cache was off: turned on again.');

        return 'on';
    }

    /** The line that says what went wrong (no stack trace). */
    public static function firstError(string $out): string
    {
        $lines = collect(preg_split('/\R/', $out))->map(fn ($l) => trim($l))->filter();
        $line = $lines->first(fn ($l) => preg_match('/error|exception|exhausted|failed|not found|undefined/i', $l)) ?? $lines->last() ?? 'no message';

        return \Illuminate\Support\Str::limit($line, 240);
    }

    public static function lastError(): ?string
    {
        return AppSetting::get('speed.cache_error') ?: null;
    }

    /** For Dev › Health. @return array{k: string, ok: bool, note: string} */
    public static function healthRow(): array
    {
        $on = static::isOn();
        $at = AppSetting::get('speed.cache_on_at');
        $failed = AppSetting::get('speed.cache_failed_at');
        $note = $on ? 'naka-on' : (static::devMachine() ? 'naka-off (dev computer: ok)' : 'naka-off: kusang i-o-on sa loob ng 5 min');
        if ($at) {
            $note .= ' · huling kusang in-on '.\Illuminate\Support\Carbon::parse($at)->format('M j, g:i A');
        }
        if ($failed && (! $at || $failed > $at)) {
            $note .= ' · pumalya '.\Illuminate\Support\Carbon::parse($failed)->format('M j, g:i A').(static::lastError() ? ': '.static::lastError() : '');
        }

        return ['k' => 'Laravel cache', 'ok' => $on || static::devMachine(), 'note' => $note];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/dev/health.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/health.blade.php' <<'DISPATCH_FILE_END_2'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        @foreach ($tiles as $t)
            <span @class(['flex flex-col gap-0.5 rounded-xl px-4 py-3 ring-1', 'bg-[#fff1dc] ring-[#f0a93b]/50 dark:bg-[#f0a93b]/10' => $t['warn'], 'bg-white ring-slate-200 dark:bg-white/5 dark:ring-white/10' => ! $t['warn']])><small class="text-[12px] font-bold text-slate-500">{{ $t['t'] }}</small><b class="text-[18px]">{{ $t['v'] }}</b><small class="text-[12px] text-slate-500">{{ $t['d'] }}</small></span>
        @endforeach
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Settings check · naka-set o kulang lang, hindi ipinapakita ang value</b>
        <div class="grid gap-2 md:grid-cols-3">
            @foreach ($settings as $e)
                <span class="flex items-center justify-between gap-3 rounded-lg bg-white px-3 py-2 text-[13px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><span class="flex flex-col"><span class="font-mono">{{ $e['k'] }}</span><small class="text-[11.5px] text-slate-500">{{ $e['note'] }}</small></span><span class="flex shrink-0 items-center gap-2">@if ($e['k'] === 'Laravel cache' && ! $e['ok'])<button type="button" wire:click="turnOnCache" wire:loading.attr="disabled" wire:target="turnOnCache" class="rounded-md bg-[#0e2433] px-2.5 py-1 text-[12px] font-bold text-white disabled:opacity-50 dark:bg-white dark:text-[#0e2433]"><span wire:loading.remove wire:target="turnOnCache">⚡ Turn on cache</span><span wire:loading wire:target="turnOnCache">Turning on…</span></button>@endif<b @class(['text-[#17895e]' => $e['ok'], 'text-[#d64236]' => ! $e['ok']])>{{ $e['ok'] ? 'naka-set' : 'kulang' }}</b></span></span>
            @endforeach
        </div>
    </div>
    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Mga huling error (storage/logs)</b>
        @forelse ($errors as $e)
            <span class="flex gap-3 rounded-lg bg-[#fde7e4]/60 px-3 py-2 font-mono text-[12.5px] dark:bg-[#d64236]/10"><b class="w-[130px] shrink-0">{{ $e['t'] }}</b><span class="break-all">{{ $e['m'] }}</span></span>
        @empty
            <span class="rounded-lg bg-[#17895e]/5 px-3 py-2 text-[13px] text-[#17895e]">Walang error sa log. ✓</span>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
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
Schedule::command('speed:keep-cached')->everyFiveMinutes()->withoutOverlapping(10); // Part 152/156: Laravel cache back on when an update left it off
Schedule::command('server:watch-notify')->everyFiveMinutes()->withoutOverlapping(5); // Part 155: server watch acted → bell for admins
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/CacheButtonPart156Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CacheButtonPart156Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Support\Dev\KeepCached;

// Part 156: the cache says why it failed, and Dev › Health has ⚡ Turn on cache.

it('keeps the line that says what went wrong', function () {
    $out = "\n  INFO  Caching...\n\n  PHP Fatal error:  Allowed memory size of 134217728 bytes exhausted (tried to allocate 2097152 bytes)\n  #0 vendor/x.php(12)\n";
    expect(KeepCached::firstError($out))->toStartWith('PHP Fatal error:  Allowed memory size')
        ->and(KeepCached::firstError("just one line"))->toBe('just one line')
        ->and(KeepCached::firstError(''))->toBe('no message');
});

it('does not cache by hand on the dev computer either', function () {
    expect(KeepCached::run(true))->toBe('skipped: dev computer');
});

it('has the button on the Laravel cache row and retries with more memory', function () {
    expect(file_get_contents(resource_path('views/filament/dev/health.blade.php')))->toContain('wire:click="turnOnCache"')->toContain('⚡ Turn on cache')
        ->and(file_get_contents(app_path('Filament/Dev/Pages/Health.php')))->toContain('KeepCached::run(true)')
        ->and(file_get_contents(app_path('Support/Dev/KeepCached.php')))->toContain("'memory_limit=512M'");
});
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/KeepCachedPart152Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/KeepCachedPart152Test.php' <<'DISPATCH_FILE_END_5'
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

it('is scheduled every 5 minutes', function () {
    $this->artisan('speed:keep-cached')->expectsOutputToContain('Laravel cache: skipped')->assertSuccessful();
    expect(file_get_contents(base_path('routes/console.php')))->toContain("command('speed:keep-cached')->everyFiveMinutes()");
});
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CacheButtonPart156|KeepCachedPart152" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
