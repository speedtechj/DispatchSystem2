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
