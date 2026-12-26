<?php

namespace App\Support\Mail;

use App\Mail\DamageMail;
use App\Models\AppSetting;
use App\Models\BoxPhoto;
use App\Models\Consolidator;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Unmanifested;
use App\Models\Mail\DamageEmail;
use App\Models\Mail\DamageEmailSetting;
use App\Models\Mail\DamageEmailTemplate;
use App\Models\User;
use App\Support\Ai\Ai;
use App\Support\Ai\EmailLanguages;
use App\Support\Ai\IssueHelper;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 75 (board 112): a damage photo (Damaged, Wet, Open) → the Invoice issue (Part 72) → after a short wait,
 * one email per box and kind to the box's own consolidator, with the photos. Settings per consolidator:
 * auto on/off, send by itself or office checks first, written by the template or by AI.
 */
class DamageEmails
{
    public const DEFAULT_SUBJECT = 'Box {invoice} · {condition} · {container}';

    public const DEFAULT_BODY = "Good day {consolidator} team,\n\nBox {invoice} was found {condition_lower} when we {step_words} {container} at {warehouse} on {date}.\n\n{details}\n{photos}\n\nThe box is kept at the warehouse. Please reply to this email if you need more photos.\n\n{company}";

    public const PLACEHOLDERS = ['{invoice}', '{container}', '{warehouse}', '{condition}', '{note}', '{receiver}', '{taken_by}', '{date}', '{step}', '{photos}', '{details}', '{consolidator}', '{company}'];

    public const CONDITIONS = ['damaged' => 'Damaged', 'wet' => 'Wet', 'open' => 'Open'];

    /** All photos of one email together stay under Gmail's 25 MB. */
    public const MAX_BYTES = 20 * 1024 * 1024;

    public static function ready(): bool
    {
        try {
            return Schema::hasTable('damage_emails');
        } catch (Throwable) {
            return false;
        }
    }

    // ---------------------------------------------------------------- settings

    public static function wait(): int
    {
        return max(0, (int) AppSetting::get('damage_email.wait', 15));
    }

    public static function cc(): ?string
    {
        return filled($v = AppSetting::get('damage_email.cc')) ? (string) $v : null;
    }

    /** @return array<int, string> */
    public static function conditions(): array
    {
        $v = AppSetting::get('damage_email.conditions');
        $v = is_string($v) ? (json_decode($v, true) ?: explode(',', $v)) : (array) $v;
        $v = array_values(array_intersect(array_keys(self::CONDITIONS), $v));

        return $v ?: array_keys(self::CONDITIONS);
    }

    public static function settingFor(?int $consolidatorId): DamageEmailSetting
    {
        $s = $consolidatorId ? DamageEmailSetting::firstWhere('consolidator_id', $consolidatorId) : null;

        return $s ?? new DamageEmailSetting([
            'consolidator_id' => $consolidatorId, 'auto' => false, 'mode' => 'auto', 'writer' => 'template',
            'email_to' => $consolidatorId ? Consolidator::whereKey($consolidatorId)->value('email') : null,
        ]);
    }

    /** ['subject' => …, 'body' => …, 'own' => bool] */
    public static function template(?int $consolidatorId, string $kind = 'damage'): array
    {
        $q = fn () => DamageEmailTemplate::query()->when(static::kinds(), fn ($w) => $w->where('kind', $kind));
        $t = ($consolidatorId ? $q()->where('consolidator_id', $consolidatorId)->first() : null)
            ?? $q()->whereNull('consolidator_id')->first();
        [$subject, $body] = $kind === 'unmanifested' ? [self::UNM_SUBJECT, self::UNM_BODY] : [self::DEFAULT_SUBJECT, self::DEFAULT_BODY];

        return ['subject' => $t->subject ?? $subject, 'body' => $t->body ?? $body, 'own' => (bool) ($t?->consolidator_id && $t->consolidator_id === $consolidatorId)];
    }

    /** Part 78: templates have a kind (damage, unmanifested). */
    public static function kinds(): bool
    {
        static $has = null;

        return $has ??= Schema::hasColumn('damage_email_templates', 'kind');
    }

    // ---------------------------------------------------------------- Part 78 (board 117): unmanifested box

    public const UNM_SUBJECT = 'Unmanifested box {invoice} · {container}';

    public const UNM_BODY = "Good day {consolidator} team,\n\nWhile unloading container {container} at {warehouse} on {date}, we found box {invoice}. It is not on the manifest of this container.\n\n{details}\n{photos}\n\nPlease tell us the details of this box. It is kept at the warehouse.\n\n{company}";

    public static function unmanifestedOn(): bool
    {
        return (bool) AppSetting::get('damage_email.unmanifested', true);
    }

    /** Recorded in the Scan app: the email goes to the consolidator of the container. */
    public static function queueUnmanifested(Unmanifested $u): ?DamageEmail
    {
        if (! static::ready() || ! Schema::hasColumn('damage_emails', 'unmanifested_id') || ! static::unmanifestedOn()) {
            return null;
        }
        $cid = $u->consolidator_id ?: Container::query()->whereKey($u->container_id)->value('consolidator_id');
        $base = ['invoiceissue_id' => 0, 'unmanifested_id' => $u->id, 'invoice' => $u->invoice, 'consolidator_id' => $cid ?: null, 'kind' => 'unm'];
        if (! $cid) {
            return DamageEmail::create($base + ['state' => 'off', 'error' => 'No consolidator on the container']);
        }
        $s = static::settingFor((int) $cid);
        if (! $s->auto || blank($s->email_to)) {
            return DamageEmail::create($base + ['state' => 'off', 'error' => blank($s->email_to) ? 'No email for this consolidator' : 'Auto email is off']);
        }

        return DamageEmail::create($base + [
            'state' => $s->mode === 'check' ? 'check' : 'hold', 'to' => $s->email_to, 'cc' => static::cc(),
            'send_after' => now()->addMinutes(static::wait()), 'writer' => 'template',
        ]);
    }

    /** @return array<int, string> */
    public static function unmPhotos(Unmanifested $u): array
    {
        return collect((array) $u->attachment_pic)->filter(fn ($p) => is_string($p) && $p !== '' && Storage::disk('public')->exists($p))->values()->all();
    }

    public static function unmFacts(Unmanifested $u): array
    {
        $c = Container::query()->find($u->container_id);
        $cid = $u->consolidator_id ?: $c?->consolidator_id;
        $wh = $c?->warehouse_id ? (string) \App\Models\Warehouse::query()->whereKey($c->warehouse_id)->value('name') : '';
        $by = ($u->user_id ?? null) ? User::query()->find($u->user_id) : null;
        $taken = $by ? trim($by->full_name ?? $by->first_name) : null;
        $n = count(static::unmPhotos($u));

        return [
            '{invoice}' => (string) $u->invoice, '{container}' => (string) ($c?->container_no ?? '—'), '{warehouse}' => $wh ?: 'our warehouse',
            '{condition}' => 'Unmanifested', '{condition_lower}' => 'unmanifested', '{note}' => (string) ($u->remarks ?? ''), '{receiver}' => '—',
            '{taken_by}' => $taken ?: '—', '{date}' => ($u->created_at ?? now())->format('M j, Y g:i A'), '{step}' => 'Unload', '{step_words}' => 'unloaded container',
            '{photos}' => $n ? $n.' '.Str::plural('photo', $n).' attached' : 'No photo',
            '{details}' => collect(['Note' => $u->remarks, 'Scanned by' => $taken])->filter()->map(fn ($v, $k) => str_pad($k, 10).': '.$v)->join("\n"),
            '{consolidator}' => $cid ? (string) Consolidator::whereKey($cid)->value('company_name') : 'the',
            '{company}' => \App\Support\Branding::mailName(), // Part 79
        ];
    }

    public static function composeUnm(Unmanifested $u, ?int $cid): array
    {
        $t = static::template($cid, 'unmanifested');
        $f = static::unmFacts($u);

        return ['subject' => static::fill($t['subject'], $f), 'body' => static::fill($t['body'], $f), 'writer' => 'template'];
    }

    protected static function sendUnm(DamageEmail $e, ?User $by, ?array $edited): bool
    {
        $u = Unmanifested::query()->find($e->unmanifested_id);
        if (! $u) {
            $e->update(['state' => 'cancelled', 'error' => 'The unmanifested record was removed']);

            return false;
        }
        if (EmailUsage::full()) {
            $e->update(['state' => 'failed', 'error' => 'Gmail daily limit reached ('.EmailUsage::limit().'). Try again tomorrow.']);
            EmailUsage::log('damage', $e->to, null, false, ['error' => $e->error, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $msg = $edited ?? static::composeUnm($u, $e->consolidator_id);
        $all = static::unmPhotos($u);
        [$files, $left] = static::fit($all, (string) $e->invoice);
        $note = $left ? $left.' more '.Str::plural('photo', $left).' did not fit in this email. Reply and we will send them.' : null;
        try {
            Mail::to(array_map('trim', explode(',', (string) $e->to)))
                ->cc($e->cc ? array_map('trim', explode(',', $e->cc)) : [])
                ->send((new DamageMail($msg['subject'], $msg['body'], $files, $note))->withSymfonyMessage(function ($m) use ($e) {
                    $m->getHeaders()->addTextHeader('X-DS-Invoice', (string) $e->invoice);
                    if ($e->consolidator_id) {
                        $m->getHeaders()->addTextHeader('X-DS-Consolidator', (string) $e->consolidator_id);
                    }
                }));
        } catch (Throwable $ex) {
            $why = MailSettings::why($ex->getMessage(), MailSettings::mode());
            $e->update(['state' => 'failed', 'error' => Str::limit($why, 290, ''), 'user_id' => $by?->id ?? $e->user_id, 'subject' => Str::limit($msg['subject'], 250, '')]);
            EmailUsage::log('damage', $e->to, $msg['subject'], false, ['error' => $why, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $e->update(['state' => 'sent', 'sent_at' => now(), 'error' => null, 'subject' => Str::limit($msg['subject'], 250, ''), 'writer' => 'template',
            'photos' => count($files), 'photos_sent' => count($all), 'user_id' => $by?->id ?? $e->user_id]);
        if ($by) {
            Dev::log('unmanifested_email', ['invoice' => $e->invoice, 'to' => $e->to], 'done', $by);
        }

        return true;
    }

    public static function latestForUnm(int $unmanifestedId): ?DamageEmail
    {
        return static::ready() && Schema::hasColumn('damage_emails', 'unmanifested_id')
            ? DamageEmail::where('unmanifested_id', $unmanifestedId)->latest('id')->first() : null;
    }

    /** "✉️ Email to STAR in 15 min" for one email row. */
    public static function pendingLine(DamageEmail $e): ?string
    {
        if (! in_array($e->state, ['hold', 'check'], true)) {
            return $e->state === 'off' ? 'No email: '.Str::lower((string) $e->error).'.' : null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : 'the consolidator';
        if ($e->state === 'check') {
            return '✉️ Email to '.$who.' after the office checks';
        }

        return '✉️ Email to '.$who.' in '.max(1, (int) ceil(now()->diffInSeconds($e->send_after, false) / 60)).' min';
    }

    public static function consolidatorOf(Invoiceissue $i): ?int
    {
        $inv = $i->invoice_id ? Invoice::with('consolidator:id,code', 'container:id,consolidator_id')->find($i->invoice_id) : null;

        return $inv ? ($inv->consolidator?->id ?? $inv->container?->consolidator_id) : null;
    }

    // ---------------------------------------------------------------- from a photo

    /** Called after Part 72 made or added to the issue. One email per box and kind; photos added in the wait go along. */
    public static function queue(Invoiceissue $issue, BoxPhoto $p): ?DamageEmail
    {
        if (! static::ready() || ! in_array($p->condition, static::conditions(), true)) {
            return null;
        }
        $cid = static::consolidatorOf($issue);
        $s = static::settingFor($cid);
        $rows = DamageEmail::where('invoiceissue_id', $issue->id)->orderBy('id')->get();
        $base = ['invoiceissue_id' => $issue->id, 'invoice_id' => $issue->invoice_id, 'invoice' => $issue->invoice, 'consolidator_id' => $cid];

        if (! $s->auto || blank($s->email_to)) {
            return $rows->isEmpty() ? DamageEmail::create($base + ['state' => 'off', 'error' => blank($s->email_to) ? 'No email for this consolidator' : 'Auto email is off']) : null;
        }
        if ($open = $rows->first(fn ($r) => in_array($r->state, ['hold', 'check'], true))) {
            return $open; // the new photo goes in that email
        }
        $first = $rows->where('kind', 'first')->first();
        if ($first && $first->state === 'off') {
            $first->delete(); // switched on since: this photo sends it
            $first = null;
        }
        $kind = $first && $first->state === 'sent' ? 'more' : 'first';
        if ($first && $kind === 'first' && in_array($first->state, ['failed', 'cancelled'], true)) {
            return $first; // the office decides (Try again)
        }

        return DamageEmail::create($base + [
            'kind' => $kind, 'state' => $s->mode === 'check' ? 'check' : 'hold', 'to' => $s->email_to, 'cc' => static::cc(),
            'send_after' => now()->addMinutes(static::wait()), 'writer' => $s->writer,
        ]);
    }

    // ---------------------------------------------------------------- the email

    /** @return array<int, string> public-disk paths of the issue photos */
    public static function photosOf(Invoiceissue $i): array
    {
        return collect((array) $i->attachment_pic)->filter(fn ($p) => is_string($p) && $p !== '' && Storage::disk('public')->exists($p))->values()->all();
    }

    /** The facts the template and the AI use. */
    public static function facts(Invoiceissue $i): array
    {
        $inv = $i->invoice_id ? Invoice::find($i->invoice_id) : null;
        $p = $i->invoice_id ? BoxPhoto::where('invoice_id', $i->invoice_id)->whereIn('condition', array_keys(self::CONDITIONS))->latest('id')->first() : null;
        $cid = static::consolidatorOf($i);
        $cond = $p ? (BoxPhoto::CONDITIONS[$p->condition] ?? ucfirst((string) $p->condition)) : ($i->boxissue?->issue_type ?? 'Damaged');
        $container = $p?->container?->container_no ?? ($i->container_id ? Container::whereKey($i->container_id)->value('container_no') : null);
        $step = $p ? (BoxPhoto::SHORT[$p->step] ?? $p->step) : 'Check';
        $receiver = trim(($inv->receiver_name ?? '').($inv?->receiver_city ? ' · '.$inv->receiver_city : ''));
        $taken = $p?->user ? trim($p->user->full_name ?? $p->user->first_name) : null;
        $photos = count(static::photosOf($i));

        return [
            '{invoice}' => (string) $i->invoice, '{container}' => $container ?: ($p ? $p->reference() : '—'), '{warehouse}' => $p?->place() ?: ($inv?->warehouse?->name ?? 'our warehouse'),
            '{condition}' => $cond, '{condition_lower}' => Str::lower($cond), '{note}' => (string) ($p->note ?? ''), '{receiver}' => $receiver ?: '—',
            '{taken_by}' => $taken ?: '—', '{date}' => ($p?->taken_at ?? $i->created_at ?? now())->format('M j, Y g:i A'), '{step}' => $step,
            '{step_words}' => match ($p?->step) { 'unload' => 'unloaded container', 'load', 'hub_load', 'wh_load' => 'loaded it for trip', 'return' => 'got it back from', default => 'checked it at' },
            '{photos}' => $photos ? $photos.' '.Str::plural('photo', $photos).' attached' : 'No photo',
            '{details}' => collect(['Receiver' => $receiver, 'Condition' => $cond.($p?->note ? ' · “'.$p->note.'”' : ''), 'Taken by' => $taken, 'Step' => $step])
                ->filter()->map(fn ($v, $k) => str_pad($k, 10).': '.$v)->join("\n"),
            '{consolidator}' => $cid ? (string) Consolidator::whereKey($cid)->value('company_name') : 'the',
            '{company}' => \App\Support\Branding::mailName(), // Part 79
        ];
    }

    public static function fill(string $text, array $facts): string
    {
        return strtr($text, $facts);
    }

    /** ['subject', 'body', 'writer'] — AI when chosen and available, else the template. */
    public static function compose(Invoiceissue $i, ?int $cid, string $kind = 'first', ?string $writer = null): array
    {
        $facts = static::facts($i);
        $t = static::template($cid);
        $out = ['subject' => static::fill($t['subject'], $facts), 'body' => static::fill($t['body'], $facts), 'writer' => 'template'];
        if (($writer ?? static::settingFor($cid)->writer) === 'ai' && Ai::switchedOn('issues')) {
            try {
                $d = IssueHelper::draft($i, EmailLanguages::for($cid));
                if (filled($d['subject'] ?? null) && filled($d['body'] ?? null)) {
                    $out = ['subject' => $d['subject'], 'body' => $d['body'], 'writer' => 'ai'];
                }
            } catch (Throwable $e) {
                report($e); // the template goes out instead
            }
        }
        if ($kind === 'more') {
            $out['subject'] = 'More photos · '.$out['subject'];
            $out['body'] = 'More photos of box '.$i->invoice.", taken after our first email.\n\n".static::fill('{details}', $facts)."\n\n".static::fill('{company}', $facts);
        }

        return $out;
    }

    // ---------------------------------------------------------------- sending

    /** The scheduler: send the emails whose wait is over. */
    public static function sendDue(int $max = 40): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        foreach (DamageEmail::where('state', 'hold')->where('send_after', '<=', now())->orderBy('send_after')->limit($max)->get() as $e) {
            $n += static::send($e) ? 1 : 0;
        }

        return $n;
    }

    /** Send one now (the scheduler, "Send now", "Review & send", "Try again"). Never throws. */
    public static function send(DamageEmail $e, ?User $by = null, ?array $edited = null): bool
    {
        if (in_array($e->state, ['sent', 'cancelled'], true)) {
            return false;
        }
        if ($e->unmanifested_id ?? null) {
            return static::sendUnm($e, $by, $edited); // Part 78
        }
        $issue = Invoiceissue::find($e->invoiceissue_id);
        if (! $issue) {
            $e->update(['state' => 'cancelled', 'error' => 'The issue was removed']);

            return false;
        }
        $last = $issue->invoice_id ? BoxPhoto::where('invoice_id', $issue->invoice_id)->whereNotNull('condition')->where('step', '!=', 'chat')->latest('id')->value('condition') : null;
        if ($last === 'good' && ! $by) {
            $e->update(['state' => 'cancelled', 'error' => 'The box was marked Good']);

            return false;
        }
        if (EmailUsage::full()) {
            $e->update(['state' => 'failed', 'error' => 'Gmail daily limit reached ('.EmailUsage::limit().'). Try again tomorrow.']);
            EmailUsage::log('damage', $e->to, null, false, ['error' => $e->error, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $msg = $edited ?? static::compose($issue, $e->consolidator_id, $e->kind, $e->writer);
        $all = static::photosOf($issue);
        $new = $e->kind === 'more' ? array_slice($all, (int) DamageEmail::where('invoiceissue_id', $issue->id)->where('state', 'sent')->max('photos_sent')) : $all;
        [$paths, $left] = static::fit($new, (string) $e->invoice);
        $note = $left ? $left.' more '.Str::plural('photo', $left).' did not fit in this email. Reply and we will send them.' : null;
        try {
            Mail::to(array_map('trim', explode(',', (string) $e->to)))
                ->cc($e->cc ? array_map('trim', explode(',', $e->cc)) : [])
                ->send((new DamageMail($msg['subject'], $msg['body'], $paths, $note))->withSymfonyMessage(function ($m) use ($e) {
                    $m->getHeaders()->addTextHeader('X-DS-Invoice', (string) $e->invoice);
                    if ($e->consolidator_id) {
                        $m->getHeaders()->addTextHeader('X-DS-Consolidator', (string) $e->consolidator_id);
                    }
                }));
        } catch (Throwable $ex) {
            $why = MailSettings::why($ex->getMessage(), MailSettings::mode());
            $e->update(['state' => 'failed', 'error' => Str::limit($why, 290, ''), 'user_id' => $by?->id ?? $e->user_id, 'subject' => Str::limit($msg['subject'], 250, '')]);
            EmailUsage::log('damage', $e->to, $msg['subject'], false, ['error' => $why, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $e->update([
            'state' => 'sent', 'sent_at' => now(), 'error' => null, 'subject' => Str::limit($msg['subject'], 250, ''), 'writer' => $msg['writer'] ?? 'template',
            'photos' => count($paths), 'photos_sent' => count($all), 'user_id' => $by?->id ?? $e->user_id,
        ]);
        if ($by) {
            Dev::log('damage_email', ['invoice' => $e->invoice, 'to' => $e->to], 'done', $by);
        }

        return true;
    }

    /**
     * The photo files themselves (the public disk may live in R2, so no local path): name and bytes.
     *
     * @return array{0: array<int, array{name: string, data: string}>, 1: int} the photos that fit, and how many did not
     */
    public static function fit(array $paths, string $invoice = 'box'): array
    {
        $out = [];
        $bytes = 0;
        foreach (array_values($paths) as $n => $p) {
            try {
                $data = (string) Storage::disk('public')->get($p);
            } catch (Throwable) {
                continue;
            }
            if ($data === '' || $bytes + strlen($data) > self::MAX_BYTES) {
                if ($data !== '') {
                    break;
                }

                continue;
            }
            $bytes += strlen($data);
            $ext = strtolower(pathinfo($p, PATHINFO_EXTENSION)) ?: 'jpg';
            $out[] = ['name' => $invoice.'-'.($n + 1).'.'.$ext, 'data' => $data];
        }

        return [$out, count($paths) - count($out)];
    }

    public static function cancel(DamageEmail $e, ?User $by): void
    {
        if (in_array($e->state, ['hold', 'check', 'failed'], true)) {
            $e->update(['state' => 'cancelled', 'user_id' => $by?->id, 'error' => 'Cancelled'.($by ? ' by '.$by->first_name : '')]);
        }
    }

    // ---------------------------------------------------------------- shown in the office and the Scan app

    /** Part 153: one look per issue per page (the Email column asked 165 times); forgotten when damage_emails change. */
    public static function latestFor(int $issueId): ?DamageEmail
    {
        return static::ready() ? \App\Support\Speed\Memo::get('damage_emails:latest', $issueId,
            fn () => DamageEmail::where('invoiceissue_id', $issueId)->latest('id')->first()) : null;
    }

    /** [text, color] for the Invoice issues "Email" column. */
    public static function label(?DamageEmail $e): ?array
    {
        if (! $e) {
            return null;
        }
        $who = $e->consolidator_id ? (string) \App\Support\Speed\Memo::get('consolidators:name', $e->consolidator_id, fn () => Consolidator::whereKey($e->consolidator_id)->value('company_name')) : '';

        return match ($e->state) {
            'hold' => ['✉️ Sends '.$e->send_after?->format('g:i A'), 'info'],
            'check' => ['Office checks first', 'warning'],
            'sent' => ['✓ Emailed '.$who.' '.$e->sent_at?->format('g:i A').($e->kind === 'more' ? ' · more photos' : ''), 'success'],
            'failed' => ['✗ Not sent · '.Str::limit((string) $e->error, 40), 'danger'],
            'cancelled' => ['Cancelled', 'gray'],
            'off' => [$e->consolidator_id ? 'Auto email off'.($who ? ' · '.$who : '') : (string) ($e->error ?: 'Auto email off'), 'gray'],
            default => null,
        };
    }

    /** For the Scan app line: "✉️ Email to STAR in 15 min". */
    public static function pendingFor(int $invoiceId): ?string
    {
        if (! static::ready()) {
            return null;
        }
        $e = DamageEmail::where('invoice_id', $invoiceId)->whereIn('state', ['hold', 'check'])->where('created_at', '>=', now()->subDay())->latest('id')->first();
        if (! $e) {
            return null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : 'the consolidator';
        if ($e->state === 'check') {
            return '✉️ Email to '.$who.' after the office checks';
        }
        $min = max(1, (int) ceil(now()->diffInSeconds($e->send_after, false) / 60));

        return '✉️ Email to '.$who.' in '.$min.' min';
    }
}
