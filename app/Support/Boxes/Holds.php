<?php

namespace App\Support\Boxes;

use App\Models\AppSetting;
use App\Models\Boxissue;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\User;
use App\Support\Inventory\FloorFixes;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 65 (board 103): a hold is a Box issue whose type “holds the box” (Customer, Consolidator or Office asked).
 * While a hold is on, the box stays in the inventory but is not planned, sorted, loaded or delivered.
 * Every hold, release, extension and pickup is in the Box history.
 */
class Holds
{
    public const WHO = ['customer' => 'Customer', 'consolidator' => 'Consolidator', 'office' => 'Office'];

    /** The section code the Unload screen shows for a box on hold. */
    public const SECTION = 'H';

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasColumn('invoiceissues', 'hold_status') && Schema::hasColumn('boxissues', 'holds_box');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /** box ids on hold, as a sub-query */
    public static function heldIds(): Builder
    {
        return Invoiceissue::query()->where('hold_status', 'on')->whereNotNull('invoice_id')->select('invoice_id');
    }

    /** Leave out the boxes on hold (planning, sorting, picking). $col is the box id column of the query. */
    public static function exclude(Builder $q, string $col = 'id'): Builder
    {
        $q = static::ready() ? $q->whereNotIn($col, static::heldIds()) : $q;

        // Part 121: boxes waiting for the customer to pick them up go on no trip either
        return \App\Support\Pickups\CustomerPickups::exclude($q, $col);
    }

    /** The hold on a box, or null. */
    public static function of(int|Invoice|null $box): ?Invoiceissue
    {
        $id = $box instanceof Invoice ? $box->id : $box;
        if (! $id || ! static::ready()) {
            return null;
        }

        return Invoiceissue::with('boxissue')->where('invoice_id', $id)->where('hold_status', 'on')->latest('id')->first();
    }

    /** The holds among a list of box ids: box id => hold */
    public static function among(iterable $ids): Collection
    {
        $ids = collect($ids)->filter()->all();
        if (! $ids || ! static::ready()) {
            return collect();
        }

        return Invoiceissue::with('boxissue')->whereIn('invoice_id', $ids)->where('hold_status', 'on')->orderBy('id')->get()->keyBy('invoice_id');
    }

    /** One line for screens: “Hold · customer not home · until Dec 20 · Customer” */
    public static function line(Invoiceissue $h): string
    {
        return trim(($h->boxissue?->issue_type ?? 'On hold').' · '.static::until($h).' · '.(static::WHO[$h->boxissue?->asked_by] ?? 'Office'), ' ·');
    }

    public static function until(Invoiceissue $h): string
    {
        if (! $h->hold_until) {
            return 'until released';
        }
        $d = Carbon::parse($h->hold_until);

        return match (true) {
            $d->isToday() => 'ends today',
            $d->isPast() => $d->diffInDays(today()).' '.Str::plural('day', $d->diffInDays(today())).' past',
            default => 'until '.$d->format('M j'),
        };
    }

    public static function due(Invoiceissue $h): bool
    {
        return $h->hold_until && Carbon::parse($h->hold_until)->lte(today());
    }

    /** The issue types that hold the box. */
    public static function types(): Collection
    {
        return static::ready() ? Boxissue::where('holds_box', true)->orderBy('issue_type')->get() : collect();
    }

    /** The other boxes of the same customer, not delivered. */
    public static function setOf(Invoice $box): Collection
    {
        if (! $box->set_key) {
            return collect([$box]);
        }

        return Invoice::where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->orderBy('id')->get();
    }

    /**
     * Put a box (and its set) on hold. Needs at least one photo. Returns the holds made.
     *
     * @param  array<int, string>  $photos  public-disk paths
     */
    public static function put(Invoice $box, Boxissue $type, User $by, ?string $until, string $remarks, array $photos, bool $wholeSet = true, bool $tell = false): Collection
    {
        if (! $type->holds_box) {
            throw new \InvalidArgumentException('That issue type does not hold the box.');
        }
        if (! $photos) {
            throw new \InvalidArgumentException('Add at least 1 photo.');
        }
        $date = $until ? Carbon::parse($until)->toDateString() : null;
        $boxes = $wholeSet ? static::setOf($box) : collect([$box]);

        $made = DB::transaction(fn () => $boxes->map(function (Invoice $b) use ($type, $by, $date, $remarks, $photos) {
            if ($old = static::of($b)) {
                return $old; // already on hold
            }
            $i = Invoiceissue::create(['invoice' => $b->invoice, 'invoice_id' => $b->id, 'container_id' => $b->container_id, 'boxissue_id' => $type->id,
                'remarks' => $remarks ?: null, 'attachment_pic' => array_values($photos), 'user_id' => $by->id,
                'hold_status' => 'on', 'hold_until' => $date]);
            BoxEvents::log($b, 'office', 'On hold: '.$type->issue_type, ['user' => $by, 'result' => 'warn',
                'detail' => trim(($date ? 'until '.Carbon::parse($date)->format('M j') : 'until released').' · '.(static::WHO[$type->asked_by] ?? 'Office').' asked'.($remarks ? ' · '.Str::limit($remarks, 80) : '')),
                'meta' => ['photos' => count($photos)], 'ref_type' => 'issue', 'ref_id' => $i->id]);

            return $i;
        }));

        if ($tell && $type->asked_by === 'customer' && class_exists(\App\Support\Sms\SmsSender::class)) {
            rescue(fn () => \App\Support\Sms\SmsSender::send('hold', $box->receiver_mobile_no, Str::title((string) $box->receiver_name),
                'Hi '.Str::title((string) $box->receiver_name).', your box '.$box->invoice.' is on hold as you asked'.($date ? ' until '.Carbon::parse($date)->format('M j') : '').'. We will deliver it after.',
                ['invoice_ids' => $boxes->pluck('id')->all(), 'user_id' => $by->id]), null, false);
        }

        return $made;
    }

    /** May this person release this hold? A consolidator’s hold: Admin only. */
    public static function canRelease(Invoiceissue $h, bool $admin): bool
    {
        return $admin || ($h->boxissue?->asked_by ?? 'office') !== 'consolidator';
    }

    /** Release (back to the next trip) or picked up (out of the inventory, signed at the warehouse). */
    public static function release(Invoiceissue $h, User $by, string $how = 'released'): bool
    {
        if ($h->hold_status !== 'on') {
            return false;
        }
        $h->forceFill(['hold_status' => $how === 'picked' ? 'picked' : 'released', 'released_at' => now(), 'released_by' => $by->id])->save();
        if ($how === 'picked') {
            if (FloorFixes::ready()) {
                FloorFixes::apply((int) $h->invoice_id, 'delivered', $by, ['grp' => 'hold', 'date' => today()->toDateString()]);
            }
            BoxEvents::log($h->invoice_id, 'office', 'Picked up at the warehouse', ['user' => $by, 'code' => $h->invoice, 'result' => 'ok', 'detail' => 'Hold done · out of the inventory']);
        } else {
            BoxEvents::log($h->invoice_id, 'office', 'Hold released', ['user' => $by, 'code' => $h->invoice, 'result' => 'ok', 'detail' => 'Goes on the next trip of its route']);
        }

        return true;
    }

    public static function extend(Invoiceissue $h, User $by, string $until): bool
    {
        if ($h->hold_status !== 'on') {
            return false;
        }
        $d = Carbon::parse($until);
        $h->forceFill(['hold_until' => $d->toDateString()])->save();
        BoxEvents::log($h->invoice_id, 'office', 'Hold extended', ['user' => $by, 'code' => $h->invoice, 'result' => 'info', 'detail' => 'until '.$d->format('M j')]);

        return true;
    }

    /** Holds whose date is today or past. */
    public static function dueQuery(): Builder
    {
        return Invoiceissue::query()->where('hold_status', 'on')->whereNotNull('hold_until')->whereDate('hold_until', '<=', today());
    }

    // ------------------------------------------------------------------ kept through a Database refresh

    /** Save which types hold the box, so a Database refresh (the old system's list) can set them again. */
    public static function rememberTypes(): void
    {
        if (static::ready()) {
            AppSetting::put('issues.hold_types', json_encode(Boxissue::where('holds_box', true)->get(['id', 'issue_type', 'asked_by'])
                ->map(fn ($b) => ['id' => $b->id, 'type' => $b->issue_type, 'asked_by' => $b->asked_by])->values()->all()));
        }
    }

    /** After a Database refresh: the hold types again (made again if the old list does not have them). */
    public static function reapplyTypes(): int
    {
        static::forget();
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        $saved = AppSetting::get('issues.hold_types');
        foreach ((array) (is_string($saved) ? json_decode($saved, true) : $saved) as $t) {
            $row = Boxissue::find($t['id'] ?? 0);
            if (! $row || $row->issue_type !== ($t['type'] ?? null)) {
                $row = Boxissue::firstOrCreate(['issue_type' => $t['type'] ?? 'On hold']);
            }
            $row->forceFill(['holds_box' => true, 'asked_by' => $t['asked_by'] ?? 'office'])->saveQuietly();
            $n++;
        }

        return $n;
    }
}
