<?php

namespace App\Support\Mail;

use App\Models\AppSetting;
use App\Models\Mail\EmailLog;
use Illuminate\Mail\Events\MessageSent;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;
use Throwable;

/** Part 75 (board 112): count every email the system sends, and the daily limit (Gmail about 500). */
class EmailUsage
{
    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        try {
            return static::$ready ??= Schema::hasTable('email_logs');
        } catch (Throwable) {
            return false;
        }
    }

    public static function limit(): int
    {
        return max(1, (int) AppSetting::get('mail.daily_limit', 500));
    }

    public static function today(): int
    {
        return static::ready() ? EmailLog::where('ok', true)->where('created_at', '>=', today())->count() : 0;
    }

    public static function full(): bool
    {
        return static::today() >= static::limit();
    }

    /** From Laravel's MessageSent: every email that left, whatever sent it. */
    public static function sent(MessageSent $e): void
    {
        if (! static::ready()) {
            return;
        }
        try {
            $m = $e->message;
            $kind = $m->getHeaders()->get('X-DS-Kind')?->getBodyAsString();
            $class = (string) ($e->data['__laravel_mailable'] ?? $e->data['__laravel_notification'] ?? '');
            $kind = $kind ?: match (true) {
                str_contains($class, 'IssueMail') => 'issue',
                str_contains($class, 'BoxPhotosMail') => 'ai',
                str_contains($class, 'ResetPassword') => 'reset',
                default => 'other',
            };
            $to = collect($m->getTo())->map(fn ($a) => $a->getAddress())->join(', ');
            static::log($kind, $to, (string) $m->getSubject(), true, [
                'photos' => collect($m->getAttachments())->count(),
                'consolidator_id' => ($c = $m->getHeaders()->get('X-DS-Consolidator')?->getBodyAsString()) ? (int) $c : null,
                'invoice' => $m->getHeaders()->get('X-DS-Invoice')?->getBodyAsString(),
            ]);
        } catch (Throwable $ex) {
            report($ex);
        }
    }

    public static function log(string $kind, ?string $to, ?string $subject, bool $ok, array $o = []): void
    {
        if (! static::ready()) {
            return;
        }
        EmailLog::create([
            'kind' => isset(EmailLog::KINDS[$kind]) ? $kind : 'other', 'to' => Str::limit((string) $to, 250, ''), 'subject' => Str::limit((string) $subject, 250, ''),
            'ok' => $ok, 'photos' => (int) ($o['photos'] ?? 0), 'error' => isset($o['error']) ? Str::limit((string) $o['error'], 290, '') : null,
            'consolidator_id' => $o['consolidator_id'] ?? null, 'invoice' => $o['invoice'] ?? null, 'created_at' => now(),
        ]);
    }

    /** Numbers for Dev panel › Email › Usage. */
    public static function summary(): array
    {
        if (! static::ready()) {
            return ['today' => 0, 'limit' => static::limit(), 'month' => 0, 'monthOk' => 0, 'monthFail' => 0, 'days' => [], 'kinds' => [], 'cons' => [], 'waiting' => 0, 'next' => null];
        }
        $start = now()->startOfMonth();
        $month = EmailLog::where('created_at', '>=', $start);
        $days = EmailLog::where('ok', true)->where('created_at', '>=', today()->subDays(29))
            ->get(['created_at'])->groupBy(fn ($r) => $r->created_at->toDateString())->map->count();
        $series = collect(range(29, 0))->mapWithKeys(fn ($d) => [today()->subDays($d)->toDateString() => (int) ($days[today()->subDays($d)->toDateString()] ?? 0)]);
        $names = \App\Models\Consolidator::query()->pluck('company_name', 'id');
        $waiting = Schema::hasTable('damage_emails') ? \App\Models\Mail\DamageEmail::where('state', 'hold') : null;

        return [
            'today' => static::today(), 'limit' => static::limit(),
            'month' => (clone $month)->count(), 'monthOk' => (clone $month)->where('ok', true)->count(), 'monthFail' => (clone $month)->where('ok', false)->count(),
            'days' => $series->all(),
            'kinds' => (clone $month)->where('ok', true)->selectRaw('kind, count(*) n')->groupBy('kind')->pluck('n', 'kind')->all(),
            'cons' => (clone $month)->where('ok', true)->whereNotNull('consolidator_id')->selectRaw('consolidator_id, count(*) n')->groupBy('consolidator_id')->pluck('n', 'consolidator_id')
                ->mapWithKeys(fn ($n, $id) => [($names[$id] ?? '#'.$id) => $n])->all(),
            'waiting' => $waiting ? (clone $waiting)->count() : 0,
            'next' => $waiting ? (clone $waiting)->min('send_after') : null,
        ];
    }
}
