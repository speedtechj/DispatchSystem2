<?php

namespace App\Support\Live;

use App\Models\AppSetting;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Str;

/**
 * Part 51 (board 95): Live updates with Laravel Reverb, on this server. The keys are made here, not fetched anywhere.
 * When Reverb is not installed, not set up, or down, everything still works by polling: only slower.
 */
class Live
{
    public static function installed(): bool
    {
        return class_exists(\Laravel\Reverb\ReverbServiceProvider::class);
    }

    public static function configured(): bool
    {
        return filled(config('broadcasting.connections.reverb.key')) && config('broadcasting.default') === 'reverb';
    }

    /** Switched on in Developer › Live (default on once it is set up). */
    public static function enabled(): bool
    {
        return (bool) AppSetting::get('live.on', true);
    }

    public static function on(): bool
    {
        return static::installed() && static::configured() && static::enabled();
    }

    public static function serverHost(): string
    {
        $h = (string) (config('reverb.servers.reverb.host') ?: env('REVERB_SERVER_HOST') ?: '127.0.0.1');

        return in_array($h, ['0.0.0.0', ''], true) ? '127.0.0.1' : $h;
    }

    public static function serverPort(): int
    {
        return (int) (config('reverb.servers.reverb.port') ?: env('REVERB_SERVER_PORT') ?: 8080);
    }

    /**
     * Part 51a: the server sends to Reverb on this machine (127.0.0.1:8080), never through the site's own address:
     * that way a missing nginx line or a blocked own address cannot make a send wait. The phones still use the site's address.
     */
    public static function useLocal(): void
    {
        $opts = (array) config('broadcasting.connections.reverb.options', []);
        if (config('live.public') === null) {
            config(['live.public' => $opts]);
        }
        config([
            'broadcasting.connections.reverb.options' => ['host' => static::serverHost(), 'port' => static::serverPort(), 'scheme' => 'http', 'useTLS' => false, 'timeout' => 3],
            'broadcasting.connections.reverb.client_options' => ['timeout' => 3, 'connect_timeout' => 2],
        ]);
    }

    /** @return array{host?: string, port?: int, scheme?: string} the site's address, as the phones reach Reverb */
    public static function publicOptions(): array
    {
        return (array) (config('live.public') ?? config('broadcasting.connections.reverb.options', []));
    }

    /** Is the Reverb server answering on this machine? (looked at for 15 seconds) */
    public static function up(bool $fresh = false): bool
    {
        if ($fresh) {
            Cache::forget('live.up');
        }

        return (bool) Cache::remember('live.up', 15, function () {
            $s = @fsockopen(static::serverHost(), static::serverPort(), $e, $es, 0.5);
            if ($s) {
                fclose($s);

                return true;
            }

            return false;
        });
    }

    public static function live(): bool
    {
        // after a failed send, rest for a minute (the pages poll meanwhile) instead of making every send wait
        return static::on() && ! Cache::has('live.resting') && static::up();
    }

    /** Seconds between polls: when Live works the open chat comes at once and the list is checked every 10 s, the chosen interval when it does not. */
    public static function poll(): int
    {
        return static::live() ? 10 : max(5, min(10, (int) AppSetting::get('live.poll', 10)));
    }

    /** What the browser needs to connect (the public key only; never the secret). */
    public static function client(): ?array
    {
        if (! static::live()) {
            return null;
        }
        $o = static::publicOptions();

        return ['key' => config('broadcasting.connections.reverb.key'), 'host' => $o['host'] ?? parse_url((string) config('app.url'), PHP_URL_HOST),
            'port' => (int) ($o['port'] ?? 443), 'tls' => ($o['scheme'] ?? 'https') === 'https'];
    }

    /** Send an event to the open pages; when Reverb is down nothing breaks, the pages still poll. */
    public static function broadcast(callable $make): void
    {
        // Part 52d: only through the queue worker, never in the request of the person sending: a slow or stuck Reverb
        // can never make a send wait. Without a worker (queue “sync”) Live is skipped; the pages check every 3 s anyway.
        if (! static::live() || config('queue.default') === 'sync') {
            return;
        }
        try {
            broadcast($make());
        } catch (\Throwable $e) {
            Cache::put('live.last_error', now()->format('M j g:i A').' · '.Str::limit($e->getMessage(), 200), 86400);
        }
    }

    // ------------------------------------------------------------------ set up (Developer › Live (Reverb) › I-setup, or live:setup)

    /** Make the keys and put them in .env (only the ones missing). Returns the names written. */
    public static function setup(): array
    {
        $file = base_path('.env');
        $env = is_file($file) ? (string) file_get_contents($file) : '';
        $url = (string) config('app.url');
        $want = [
            'BROADCAST_CONNECTION' => 'reverb',
            'REVERB_APP_ID' => (string) random_int(100000, 999999),
            'REVERB_APP_KEY' => Str::lower(Str::random(20)),
            'REVERB_APP_SECRET' => Str::lower(Str::random(32)),
            'REVERB_HOST' => parse_url($url, PHP_URL_HOST) ?: 'localhost',
            'REVERB_PORT' => str_starts_with($url, 'https') ? '443' : '80',
            'REVERB_SCHEME' => str_starts_with($url, 'https') ? 'https' : 'http',
            'REVERB_SERVER_HOST' => '127.0.0.1',
            'REVERB_SERVER_PORT' => '8080',
        ];
        $written = [];
        foreach ($want as $k => $v) {
            if (preg_match('/^'.$k.'=(.*)$/m', $env, $m)) {
                if ($k === 'BROADCAST_CONNECTION' && trim($m[1]) !== 'reverb') {
                    $env = preg_replace('/^BROADCAST_CONNECTION=.*$/m', 'BROADCAST_CONNECTION=reverb', $env);
                    $written[] = $k;
                }

                continue;
            }
            $env = rtrim($env)."\n".$k.'='.$v;
            $written[] = $k;
        }
        if ($written) {
            file_put_contents($file, rtrim($env)."\n");
        }
        $cached = app()->configurationIsCached();
        Artisan::call('config:clear');
        if ($cached) {
            Artisan::call('config:cache');
        }
        AppSetting::put('live.on', true);
        Cache::forget('live.up');

        return $written;
    }

    /** The lines for Plesk › Apache & nginx Settings › Additional nginx directives. */
    public static function nginx(): string
    {
        return "location ^~ /app/ {\n    proxy_http_version 1.1;\n    proxy_set_header Upgrade \$http_upgrade;\n    proxy_set_header Connection \"Upgrade\";\n    proxy_set_header Host \$host;\n    proxy_read_timeout 60s;\n    proxy_pass http://".static::serverHost().':'.static::serverPort().";\n}\n"
            ."location ^~ /apps/ {\n    proxy_set_header Host \$host;\n    proxy_pass http://".static::serverHost().':'.static::serverPort().";\n}";
    }

    /** A Pusher-style signed GET path (what Reverb checks on its HTTP API). */
    public static function signed(string $path, string $key, string $secret, ?int $at = null): string
    {
        $q = 'auth_key='.$key.'&auth_timestamp='.($at ?? time()).'&auth_version=1.0';

        return $path.'?'.$q.'&auth_signature='.hash_hmac('sha256', "GET\n".$path."\n".$q, $secret);
    }

    /** Test from the server: Reverb runs here, and the site sends /app to it (nginx). @return array{ok: bool, steps: array<string, array{ok: bool, note: string}>} */
    public static function test(): array
    {
        $steps = [];
        $steps['installed'] = ['ok' => static::installed(), 'note' => static::installed() ? 'laravel/reverb' : 'hindi pa naka-install (composer)'];
        $steps['keys'] = ['ok' => static::configured(), 'note' => static::configured() ? 'naka-set sa .env' : 'pindutin ang I-setup'];
        $steps['running'] = ['ok' => static::up(true), 'note' => static::up() ? static::serverHost().':'.static::serverPort() : 'hindi tumatakbo · pinapaandar ng scheduler bawat minuto'];
        if (static::configured()) {
            $c = config('broadcasting.connections.reverb');
            $o = static::publicOptions();
            $base = ($o['scheme'] ?? 'https').'://'.($o['host'] ?? 'localhost')
                .(in_array((int) ($o['port'] ?? 443), [80, 443], true) ? '' : ':'.$o['port']);
            try {
                // Reverb's own API, signed with our keys: only Reverb answers 200 with "channels"; the site would answer 404
                $r = Http::timeout(5)->withoutVerifying()->get($base.static::signed('/apps/'.$c['app_id'].'/channels', $c['key'], $c['secret']));
                $ok = $r->ok() && is_array($r->json('channels'));
                $note = $ok ? 'dumadaan sa nginx papunta sa Reverb ('.$base.')' : 'sumagot ang site ng '.$r->status().': idagdag ang nginx directives';
            } catch (\Throwable $e) {
                $ok = false;
                $note = 'hindi maabot: '.Str::limit($e->getMessage(), 80);
            }
            $steps['nginx'] = ['ok' => $ok, 'note' => $note];
        } else {
            $steps['nginx'] = ['ok' => false, 'note' => 'pagkatapos ng I-setup'];
        }

        return ['ok' => collect($steps)->every(fn ($s) => $s['ok']), 'steps' => $steps];
    }
}
