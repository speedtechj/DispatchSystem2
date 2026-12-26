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
