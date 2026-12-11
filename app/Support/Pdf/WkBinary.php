<?php

namespace App\Support\Pdf;

use App\Models\AppSetting;
use App\Models\User;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Cache;
use Symfony\Component\Process\Process;
use Throwable;

/**
 * Finds the PDF program (wkhtmltopdf) on any computer or domain.
 *
 * Plesk keeps each domain in /var/www/vhosts/<domain>/ (open_basedir): PHP may not even look at a file
 * outside it, and the PDF library checks the file before running it, so a program outside that folder
 * cannot be used by the website even when it runs. Part 76 (board 113): only places PHP may look at are
 * used, in this order: the one saved by Dev panel › System status › Fix for me, WKHTML_PDF_BINARY in .env,
 * <this domain>/bin, the project's bin folder, then the usual system places. The answer is kept for a day,
 * apart for each open_basedir (the command line has none, the website has one).
 */
class WkBinary
{
    /** Tests only: pretend this open_basedir and this domain copy. */
    public static ?string $basedir = null;

    public static ?string $copyPath = null;

    public static function key(): string
    {
        return 'pdf.wk-binary.'.md5(implode('|', [base_path(), (string) (static::$basedir ?? ini_get('open_basedir')), (string) AppSetting::get('pdf.binary'),
            (string) env('WKHTML_PDF_BINARY'), json_encode(config('snappy.pdf.search')), (string) config('snappy.pdf.binary')]));
    }

    public static function find(): ?string
    {
        return Cache::remember(static::key(), 86400, function (): ?string {
            foreach (static::candidates() as $path) {
                if (static::works($path)) {
                    return $path;
                }
            }

            return null;
        }) ?: null;
    }

    public static function forget(): void
    {
        Cache::forget(static::key());
    }

    /** @return list<string> */
    public static function candidates(): array
    {
        if (config('snappy.pdf.search') === false) {
            return array_values(array_filter([config('snappy.pdf.binary')], 'is_string')); // only the set path (tests)
        }
        $list = [AppSetting::get('pdf.binary'), env('WKHTML_PDF_BINARY'), config('snappy.pdf.binary'), static::domainCopy()];
        $list[] = base_path('bin/wkhtmltopdf');
        $list[] = dirname(base_path()).'/bin/wkhtmltopdf';
        $list[] = '/var/www/vhosts/icargoxpress.net/bin/wkhtmltopdf';
        array_push($list, ...static::SYSTEM);

        return array_values(array_unique(array_filter($list, fn ($p) => is_string($p) && $p !== '')));
    }

    public const SYSTEM = ['/usr/local/bin/wkhtmltopdf', '/usr/bin/wkhtmltopdf', '/opt/homebrew/bin/wkhtmltopdf', '/opt/wkhtmltopdf/bin/wkhtmltopdf'];

    /** Where "Fix for me" puts the copy: <domain>/bin on Plesk, else the folder next to the project. */
    public static function domainCopy(): string
    {
        if (static::$copyPath) {
            return static::$copyPath;
        }

        return preg_match('~^(/var/www/vhosts/[^/]+)~', base_path(), $m) ? $m[1].'/bin/wkhtmltopdf' : dirname(base_path()).'/bin/wkhtmltopdf';
    }

    /** May PHP look at this file (open_basedir)? */
    public static function allowed(string $path): bool
    {
        $base = static::$basedir ?? (string) ini_get('open_basedir');
        if ($base === '') {
            return true;
        }
        foreach (explode(PATH_SEPARATOR, $base) as $dir) {
            $dir = rtrim($dir, '/');
            if ($dir !== '' && ($path === $dir || str_starts_with($path, $dir.'/'))) {
                return true;
            }
        }

        return false;
    }

    /** Usable by the website: PHP may look at it (the PDF library checks it), and it is a program. */
    public static function works(string $path): bool
    {
        return static::allowed($path) && @is_file($path) && @is_executable($path);
    }

    /** "wkhtmltopdf 0.12.6", or null when it does not run. Running is allowed even outside open_basedir. */
    public static function version(string $path): ?string
    {
        try {
            $p = new Process([$path, '--version']);
            $p->setTimeout(10);
            $p->run();
            $out = trim($p->getOutput().$p->getErrorOutput());

            return $p->isSuccessful() && str_contains(strtolower($out), 'wkhtmltopdf') ? (preg_match('/wkhtmltopdf\s+[\d.]+/i', $out, $m) ? $m[0] : 'wkhtmltopdf') : null;
        } catch (Throwable) {
            return null;
        }
    }

    // ---------------------------------------------------------------- Dev panel › System status (board 113)

    /** What the 🖨 PDF printing card shows. */
    public static function status(): array
    {
        static::forget();
        $using = static::find();
        $env = (string) env('WKHTML_PDF_BINARY');
        $copy = static::domainCopy();
        $outside = collect([$env, ...static::SYSTEM])->filter()->first(fn ($p) => ! static::allowed($p) && static::version($p));
        $last = AppSetting::get('pdf.last_print');
        $last = is_string($last) ? json_decode($last, true) : (is_array($last) ? $last : null);
        $test = AppSetting::get('pdf.last_test');
        $test = is_string($test) ? json_decode($test, true) : (is_array($test) ? $test : null);

        return [
            'ok' => (bool) $using && ! ($last && ! ($last['ok'] ?? true) && ($last['at'] ?? 0) > (int) AppSetting::get('pdf.fixed_at', 0) && ($last['path'] ?? null) === $using),
            'using' => $using, 'version' => $using ? static::version($using) : null,
            'env' => $env, 'envAllowed' => $env === '' || static::allowed($env), 'envWorks' => $env !== '' && static::works($env),
            'copy' => $copy, 'copyWorks' => static::works($copy), 'copyAllowed' => static::allowed($copy),
            'outside' => $outside, 'outsideVersion' => $outside ? static::version($outside) : null,
            'saved' => AppSetting::get('pdf.binary'),
            'last' => $last, 'test' => $test, 'basedir' => (string) (static::$basedir ?? ini_get('open_basedir')),
            'canFix' => ! $using && (bool) $outside && static::allowed($copy),
        ];
    }

    /** "Fix for me": copy the program that runs into the domain, and use it from now on (saved here, not in .env). */
    public static function fix(?User $by = null): array
    {
        $dest = static::domainCopy();
        $src = collect([(string) env('WKHTML_PDF_BINARY'), ...static::SYSTEM])->filter()->first(fn ($p) => $p !== $dest && static::version($p));
        if (static::works($dest) && static::version($dest)) {
            $src = null; // already there
        } elseif (! $src) {
            return [false, 'No working wkhtmltopdf on this server to copy. Install it (apt install wkhtmltopdf), then press Fix again.'];
        } elseif (! static::allowed($dest)) {
            return [false, 'This site may not write to '.dirname($dest).'. Copy it there by hand.'];
        }
        if ($src) {
            try {
                @mkdir(dirname($dest), 0755, true);
                // cp runs as a program, so it may read the file outside open_basedir
                $p = new Process(['cp', $src, $dest]);
                $p->setTimeout(30);
                $p->run();
                if (! $p->isSuccessful()) {
                    return [false, 'Could not copy: '.trim($p->getErrorOutput() ?: $p->getOutput())];
                }
                @chmod($dest, 0755);
            } catch (Throwable $e) {
                return [false, 'Could not copy: '.$e->getMessage()];
            }
        }
        if (! static::works($dest) || ! static::version($dest)) {
            return [false, 'Copied, but it does not run from '.$dest.'.'];
        }
        // the signed receipt picture uses wkhtmltoimage next to it: copy that too when it is missing
        $img = dirname($dest).'/wkhtmltoimage';
        if (! static::works($img)) {
            foreach (array_filter([$src ? dirname($src).'/wkhtmltoimage' : null, '/usr/local/bin/wkhtmltoimage', '/usr/bin/wkhtmltoimage']) as $from) {
                try {
                    $p = new Process(['cp', $from, $img]);
                    $p->setTimeout(30);
                    $p->run();
                    if ($p->isSuccessful()) {
                        @chmod($img, 0755);
                        break;
                    }
                } catch (Throwable) {
                }
            }
        }
        AppSetting::put('pdf.binary', $dest);
        AppSetting::put('pdf.fixed_at', time());
        static::forget();
        Dev::log('pdf_fix', ['from' => $src, 'to' => $dest], 'done', $by);

        return [true, 'Fixed. Receipts use '.$dest.' from now on.'];
    }

    /** Remember the last print for the card (one small row, no box data). */
    public static function remember(string $key, bool $ok, array $extra = []): void
    {
        try {
            AppSetting::put($key, json_encode(['ok' => $ok, 'at' => time(), 'path' => static::find()] + $extra));
        } catch (Throwable) {
        }
    }
}
