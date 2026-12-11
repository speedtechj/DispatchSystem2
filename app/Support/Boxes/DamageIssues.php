<?php

namespace App\Support\Boxes;

use App\Models\BoxPhoto;
use App\Models\Boxissue;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\User;
use Filament\Notifications\Notification;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 72 (boards 108–109): a photo that is not Good (Damaged, Wet, Open), at any step of the Scan app,
 * makes an Invoice issue by itself: one per box and kind, later photos are added to it. The office sees it
 * as NEW until someone opens it, and gets one bell notice per box.
 */
class DamageIssues
{
    /** words that find the Box issue type for each kind */
    public const WORDS = ['damaged' => ['damag', 'broken', 'sira'], 'wet' => ['wet', 'water', 'basa'], 'open' => ['open', 'tamper', 'bukas']];

    public static function ready(): bool
    {
        return Schema::hasColumn('invoiceissues', 'source');
    }

    /** New: made by the system (it has a source) and nobody in the office opened it yet. */
    public static function newOnes(Builder $q): Builder
    {
        return static::ready() ? $q->whereNotNull('invoiceissues.source')->whereNull('invoiceissues.seen_at') : $q->whereRaw('1 = 0');
    }

    public static function newCount(): int
    {
        return static::ready() ? static::newOnes(Invoiceissue::query())->count() : 0;
    }

    public static function typeFor(string $condition): ?int
    {
        foreach (array_merge(static::WORDS[$condition] ?? [], static::WORDS['damaged']) as $w) {
            if ($id = Boxissue::where('issue_type', 'like', '%'.$w.'%')->value('id')) {
                return (int) $id;
            }
        }

        return Boxissue::query()->value('id');
    }

    public static function fromPhoto(BoxPhoto $p, ?User $by): ?Invoiceissue
    {
        if (! static::ready() || ! $p->invoice_id || ! $p->condition || $p->condition === 'good' || $p->step === 'chat') {
            return null;
        }
        $box = Invoice::find($p->invoice_id);
        $type = static::typeFor($p->condition);
        if (! $box || ! $type) {
            return null;
        }
        $copy = static::copyPhoto($p);
        $issue = Invoiceissue::where('invoice_id', $box->id)->where('boxissue_id', $type)->where('source', 'like', 'scan:%')
            ->where('created_at', '>=', now()->subDays(30))->latest('id')->first();
        if ($issue) { // the same box and kind again: the photo is added, no second issue
            $issue->attachment_pic = array_values(array_filter(array_merge((array) $issue->attachment_pic, [$copy])));
            $issue->save();
            static::email($issue, $p);

            return $issue;
        }
        $step = BoxPhoto::SHORT[$p->step] ?? $p->step;
        $cond = BoxPhoto::CONDITIONS[$p->condition] ?? ucfirst($p->condition);
        $where = collect([
            $p->container_id ? \App\Models\Container::whereKey($p->container_id)->value('container_no') : null,
            $p->deliverylog_id ? 'Trip '.\App\Models\Deliverylog::whereKey($p->deliverylog_id)->value('trip_number') : null,
        ])->filter()->join(' · ');
        $issue = Invoiceissue::create([
            'invoice' => $box->invoice, 'invoice_id' => $box->id, 'container_id' => $p->container_id ?: $box->container_id,
            'boxissue_id' => $type, 'user_id' => $by?->id ?? $p->user_id,
            'remarks' => Str::limit(trim('📷 '.$step.' · '.$cond.($where ? ' · '.$where : '').($p->note ? ' · “'.$p->note.'”' : '')), 250, ''),
            'attachment_pic' => $copy ? [$copy] : [],
            'source' => 'scan:'.$p->step,
        ]);
        static::tellOffice($issue, $step, $by);
        static::email($issue, $p);

        return $issue;
    }

    /** Part 75 (board 112): the damage email to the consolidator, after a short wait. */
    protected static function email(Invoiceissue $issue, BoxPhoto $p): void
    {
        try {
            \App\Support\Mail\DamageEmails::queue($issue, $p);
        } catch (Throwable $e) {
            report($e);
        }
    }

    /** The photo goes with the issue (the issue files live on the public disk). */
    protected static function copyPhoto(BoxPhoto $p): ?string
    {
        try {
            $to = 'invoiceissue-attachments/scan-'.$p->id.'-'.Str::random(6).'.jpg';
            Storage::disk('public')->put($to, (string) Storage::disk('box')->get($p->path));

            return $to;
        } catch (Throwable $e) {
            report($e);

            return null;
        }
    }

    protected static function tellOffice(Invoiceissue $i, string $step, ?User $by): void
    {
        try {
            $office = User::where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->whereIn('code', ['adm', 'whse']))->get();
            Notification::make()->title('Bagong damage · '.$i->invoice)
                ->body($step.' · '.($i->boxissue?->issue_type ?? 'issue').($by ? ' · ni '.$by->first_name : ''))
                ->warning()->sendToDatabase($office);
        } catch (Throwable $e) {
            report($e);
        }
    }

    /** The first person in the office who opens it. */
    public static function seen(Invoiceissue $i, ?User $by): void
    {
        if (static::ready() && $i->source && ! $i->seen_at) {
            $i->forceFill(['seen_at' => now(), 'seen_by' => $by?->id])->saveQuietly();
        }
    }

    public static function seenAll(?User $by): int
    {
        return static::ready() ? static::newOnes(Invoiceissue::query())->update(['seen_at' => now(), 'seen_by' => $by?->id]) : 0;
    }

    /** "📷 Scan app · Unload", "🚚 Driver app", "✨ AI photo check" */
    public static function sourceLabel(?string $source): ?string
    {
        if (! $source) {
            return null;
        }
        if (str_starts_with($source, 'scan:')) {
            return '📷 Scan app · '.(BoxPhoto::SHORT[substr($source, 5)] ?? substr($source, 5));
        }

        return ['driver' => '🚚 Driver app', 'ai' => '✨ AI photo check'][$source] ?? $source;
    }
}
