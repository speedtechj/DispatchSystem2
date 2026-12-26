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
