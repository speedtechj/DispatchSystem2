<?php

namespace App\Support\Boxes;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 161 (board 170): one number on two boxes. An old box that is still open here (delivered long ago, before
 * Dispatch System or outside it) can be picked by mistake: planned on a trip, scanned, and its status sent to the
 * wrong consolidator. Old open box = imported over 120 days ago and nothing happened to it for 60 days.
 * Closing it marks it delivered here (it was) and keeps all its history; it can be opened again.
 * Two new boxes with the same number are both kept: the Scan app asks which one.
 */
class OldBoxes
{
    public const QUIET = 60;

    public static function ready(): bool
    {
        return Schema::hasColumn('invoices', 'closed_at');
    }

    public static function days(): int
    {
        return max(30, (int) AppSetting::get('boxes.old_days', 120));
    }

    public static function auto(): bool
    {
        return (bool) AppSetting::get('boxes.old_auto', false);
    }

    /** Open boxes imported long ago with nothing done to them lately. */
    public static function query(): Builder
    {
        $quiet = now()->subDays(static::QUIET);

        return Invoice::query()
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNull('closed_at')
            ->where('invoices.created_at', '<', now()->subDays(static::days()))
            ->whereNotExists(fn ($q) => $q->select(DB::raw(1))->from('box_events')->whereColumn('box_events.invoice_id', 'invoices.id')->where('box_events.created_at', '>=', $quiet))
            ->whereNotExists(fn ($q) => $q->select(DB::raw(1))->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')
                ->where(fn ($w) => $w->where('tripinvoices.updated_at', '>=', $quiet)->orWhereExists(fn ($d) => $d->select(DB::raw(1))->from('deliverylogs')
                    ->whereColumn('deliverylogs.id', 'tripinvoices.deliverylog_id')->where('deliverylogs.is_active', true))))
            ->when(Schema::hasTable('whtripinvoices'), fn ($q) => $q->whereNotExists(fn ($w) => $w->select(DB::raw(1))->from('whtripinvoices')
                ->whereColumn('whtripinvoices.invoice_id', 'invoices.id')->where('whtripinvoices.updated_at', '>=', $quiet)));
    }

    public static function isOld(Invoice $i): bool
    {
        return static::ready() && static::query()->whereKey($i->id)->exists();
    }

    /** Close boxes (ids). Returns how many. Never a box on an open trip (the query checks). */
    public static function close(array $ids, ?User $by, string $note, bool $check = true): int
    {
        if (! static::ready() || ! $ids) {
            return 0;
        }
        $ids = $check ? static::query()->whereIn('invoices.id', $ids)->pluck('invoices.id')->all() : $ids;
        $n = 0;
        foreach (array_chunk($ids, 500) as $chunk) {
            $n += Invoice::query()->whereIn('id', $chunk)->whereNull('closed_at')
                ->update(['is_delivered' => true, 'closed_at' => now(), 'closed_by' => $by?->id, 'closed_note' => mb_substr($note, 0, 150), 'updated_at' => now()]);
            foreach ($chunk as $id) {
                BoxEvents::log((int) $id, 'closed', 'Closed: old open box', ['detail' => $note, 'user' => $by]);
            }
        }

        return $n;
    }

    public static function reopen(Invoice $i, ?User $by): bool
    {
        if (! static::ready() || ! $i->closed_at) {
            return false;
        }
        Invoice::query()->whereKey($i->id)->update(['is_delivered' => false, 'closed_at' => null, 'closed_by' => null, 'closed_note' => null, 'updated_at' => now()]);
        BoxEvents::log($i->id, 'closed', 'Opened again (was closed as an old box)', ['user' => $by]);

        return true;
    }

    /**
     * Boxes imported since $since whose number is also on another open box.
     *
     * @return array{old: Collection, new: Collection} pairs [new invoice, other invoice]
     */
    public static function sameNumberSince(\DateTimeInterface $since): array
    {
        $out = ['old' => collect(), 'new' => collect()];
        if (! static::ready()) {
            return $out;
        }
        $fresh = Invoice::query()->where('created_at', '>=', $since)->get(['id', 'invoice', 'location_code', 'container_id', 'created_at']);
        if ($fresh->isEmpty()) {
            return $out;
        }
        $others = Invoice::query()->whereIn('invoice', $fresh->pluck('invoice')->unique())->whereNotIn('id', $fresh->pluck('id'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNull('closed_at')
            ->get(['id', 'invoice', 'location_code', 'container_id', 'created_at'])->groupBy('invoice');
        if ($others->isEmpty()) {
            return $out;
        }
        $old = static::query()->whereIn('invoices.id', $others->flatten()->pluck('id'))->pluck('invoices.id')->flip();
        foreach ($fresh as $n) {
            foreach ($others->get($n->invoice, collect()) as $o) {
                $out[isset($old[$o->id]) ? 'old' : 'new']->push([$n, $o]);
            }
        }

        return $out;
    }

    /** Weekly (Monday): close the old open boxes when switched on. Returns how many. */
    public static function weekly(): int
    {
        if (! static::ready() || ! static::auto()) {
            return 0;
        }
        $n = static::close(static::query()->limit(5000)->pluck('invoices.id')->all(), null, 'Closed by itself: old open box (weekly)', false);
        AppSetting::put('boxes.old_last_auto', json_encode(['at' => now()->toDateTimeString(), 'n' => $n])); // settings keep text

        return $n;
    }
}
