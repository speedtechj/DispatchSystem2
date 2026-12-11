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
            'mail.from.name' => \App\Support\Branding::mailName($s->from_name), // Part 79: Company info name when not set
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
                $m->getHeaders()->addTextHeader('X-DS-Kind', 'test');
            });
            $ok = true;
            $msg = 'Sent. Look in Inbox or Spam.';
        } catch (Throwable $e) {
            $ok = false;
            $msg = static::why($e->getMessage(), $mode);
            EmailUsage::log('test', $to, 'Test email', false, ['error' => $msg]);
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
