<?php

namespace App\Support\Boxes;

use App\Models\Boxes\WhCount;
use App\Models\Boxes\WhCountScan;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Whtripinvoice;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * Count a section: scan every box on it. Boxes that belong elsewhere are moved here
 * (the system now says they are in this section). Missing boxes are listed at the end.
 */
class SectionCount
{
    protected static function saved(): string
    {
        return CountFlags::ready() ? ' Saved for the office.' : '';
    }

    public static function ready(): bool
    {
        return Schema::hasTable('wh_counts');
    }

    /** Boxes the system says are in this section now (not on a loaded truck, not delivered). */
    public static function expected(WhSection $s): Builder
    {
        return static::onShelf(Invoice::query()->where('wh_section_id', $s->id));
    }

    /**
     * Part 130 (speed): the boxes on the shelf — verified, not delivered, not loaded on a trip or a moving transfer.
     * NOT EXISTS per box (uses the invoice_id index) in place of NOT IN over every loaded row (2 s for the count list).
     */
    public static function onShelf(Builder $q): Builder
    {
        return $q->where('invoices.is_verified', true)
            ->where(fn ($w) => $w->where('invoices.is_delivered', false)->orWhereNull('invoices.is_delivered'))
            ->whereNotExists(fn ($x) => $x->selectRaw('1')->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')->where('tripinvoices.is_loaded', true))
            ->whereNotExists(fn ($x) => $x->selectRaw('1')->from('whtripinvoices')->whereColumn('whtripinvoices.invoice_id', 'invoices.id')
                ->where('whtripinvoices.is_loaded', true)->where('whtripinvoices.is_unloaded', false));
    }

    /** Part 130: boxes on the shelf of many sections, in one question. @return array<int, int> section id => boxes */
    public static function expectedCounts(array $sectionIds): array
    {
        if (! $sectionIds) {
            return [];
        }

        return static::onShelf(Invoice::query()->whereIn('invoices.wh_section_id', $sectionIds))->toBase()
            ->selectRaw('invoices.wh_section_id as s, count(*) as n')->groupBy('invoices.wh_section_id')
            ->pluck('n', 's')->map(fn ($n) => (int) $n)->all();
    }

    /** The open count, if one was started. */
    public static function current(WhSection $s): ?WhCount
    {
        return WhCount::where('wh_section_id', $s->id)->whereNull('finished_at')->latest('id')->first();
    }

    /** The open count of the section (every phone joins the same one). */
    public static function open(WhSection $s): WhCount
    {
        return WhCount::where('wh_section_id', $s->id)->whereNull('finished_at')->latest('id')->first()
            ?? WhCount::create(['wh_section_id' => $s->id, 'user_id' => Auth::id()]);
    }

    /**
     * @return array{status: string, message: string, invoice: ?Invoice}
     */
    /** @param  int|null  $pin  the box (invoice id) picked in Which one? (board 58) */
    public static function scan(WhCount $count, string $code, ?int $warehouseId, ?int $pin = null): array
    {
        $s = $count->section;
        // two boxes can share a number (board 57/58): the one meant for this section, not delivered, first
        $all = Invoice::with('whSection:id,code')->where('invoice', $code)
            ->when($warehouseId, fn ($q) => $q->where(fn ($q) => $q->where('warehouse_id', $warehouseId)->orWhereNull('warehouse_id')))
            ->orderByRaw('case when wh_section_id = ? then 0 else 1 end', [$s->id])
            ->orderByRaw('coalesce(is_delivered, 0) asc')
            ->latest('id')->get();
        $counted = $all->isEmpty() ? collect() : WhCountScan::where('wh_count_id', $count->id)->whereIn('invoice_id', $all->pluck('id'))->pluck('invoice_id');
        $open = $all->filter(fn ($b) => ! $b->is_delivered && ! $counted->contains($b->id))->values();
        if (! $pin && $open->count() > 1) {
            return ['status' => 'which', 'message' => $open->count()." boxes have number {$code}. Which one?", 'invoice' => null, 'boxes' => $open];
        }
        $box = ($pin ? $all->firstWhere('id', $pin) : null) ?? $open->first() ?? $all->first();
        if (! $box) {
            CountFlags::flag('section', $count->id, null, $code, 'unknown', 'Walang ganitong box sa bodegang ito.', ['warehouse_id' => $s->warehouse_id]);

            return ['status' => 'danger', 'message' => "{$code} is not in this warehouse. Keep it aside.".static::saved(), 'invoice' => null];
        }
        $place = ['warehouse_id' => $s->warehouse_id];
        if ($box->is_delivered) {
            // part 48 (board 88): every orange is saved for the office, no one has to write it down
            $d = Tripinvoice::with('deliverer:id,first_name,last_name')->where('invoice_id', $box->id)->where('is_delivered', true)->latest('id')->first();
            $when = $d?->delivered_at?->format('M j, g:i A');
            CountFlags::flag('section', $count->id, $box, $code, 'delivered', 'Na-deliver'.($when ? ' noong '.$when : '').($d?->deliverer ? ' ni '.trim($d->deliverer->first_name.' '.$d->deliverer->last_name) : '').'. Baka maling pindot o ibang box ang naiabot.', $place);

            return ['status' => 'warning', 'message' => "{$code} was already delivered. Take it out and tell the office.".static::saved(), 'invoice' => $box];
        }
        if (Tripinvoice::where('invoice_id', $box->id)->where('is_loaded', true)->exists()) {
            $trip = Tripinvoice::with('deliverylog:id,trip_number,taken_at')->where('invoice_id', $box->id)->where('is_loaded', true)->latest('id')->first();
            $no = $trip?->deliverylog?->trip_number;
            $left = $trip?->deliverylog?->taken_at;
            CountFlags::flag('section', $count->id, $box, $code, 'trip', 'Naka-load sa '.$no.($left ? ' · umalis '.$left->format('M j, g:i A') : ' · hindi pa umaalis').'. Naiwan ang box sa bodega.', $place);

            return ['status' => 'warning', 'message' => "{$code} is loaded on trip {$no}. It should be on the truck.".static::saved(), 'invoice' => $box];
        }
        $wt = Whtripinvoice::with('whdeliverylog.warehouse')->where('invoice_id', $box->id)->where('is_loaded', true)->where('is_unloaded', false)->latest('id')->first();
        if ($wt) {
            // part 48: a box loaded on a transfer truck to another warehouse, but still here
            $no = $wt->whdeliverylog?->trip_number;
            $to = $wt->whdeliverylog?->warehouse?->name;
            CountFlags::flag('section', $count->id, $box, $code, 'transfer', 'Naka-load sa transfer '.$no.($to ? ' papuntang '.$to : '').' · hindi pa na-receive doon.', $place);

            return ['status' => 'warning', 'message' => "{$code} is loaded on transfer {$no}".($to ? " to {$to}" : '').'. It should be on that truck.'.static::saved(), 'invoice' => $box];
        }
        $prev = WhCountScan::where('wh_count_id', $count->id)->where('invoice_id', $box->id)->first();
        if ($prev) {
            return ['status' => 'warning', 'message' => "{$code} was already counted. Not counted again.", 'invoice' => $box];
        }
        $from = $box->wh_section_id && (int) $box->wh_section_id !== (int) $s->id ? $box->whSection : null;
        WhCountScan::create(['wh_count_id' => $count->id, 'invoice_id' => $box->id, 'user_id' => Auth::id(), 'moved_from' => $from?->id ?? ($box->wh_section_id ? null : 0), 'created_at' => now()]);
        if ((int) $box->wh_section_id !== (int) $s->id) {
            $box->forceFill(['wh_section_id' => $s->id, 'sectioned_at' => now(), 'is_verified' => true])->save();

            return ['status' => 'success', 'message' => "{$code} moved to section {$s->code}".($from ? " (it was in {$from->code})" : '').'.', 'invoice' => $box];
        }

        return ['status' => 'success', 'message' => "{$code} counted in section {$s->code}.", 'invoice' => $box];
    }

    /** @return array{expected: int, found: int, missing: list<string>, moved: int} */
    public static function result(WhCount $count): array
    {
        $scanned = WhCountScan::where('wh_count_id', $count->id)->pluck('invoice_id')->all();
        $missing = static::expected($count->section)->whereNotIn('id', $scanned ?: [0])->orderBy('invoice')->pluck('invoice')->all();
        $moved = WhCountScan::where('wh_count_id', $count->id)->whereNotNull('moved_from')->count();

        return ['expected' => count($scanned) - $moved + count($missing), 'found' => count($scanned), 'missing' => $missing, 'moved' => $moved];
    }

    public static function finish(WhCount $count): array
    {
        $r = static::result($count);
        // part 48: the missing boxes go to the office list too (Missing tab, Excel)
        if (CountFlags::ready() && $r['missing']) {
            $s = $count->section;
            $boxes = static::expected($s)->whereIn('invoice', $r['missing'])->get(['id', 'invoice', 'container_id']);
            foreach ($boxes as $b) {
                CountFlags::flag('section', $count->id, $b, $b->invoice, 'missing', 'Nasa system bilang Section '.$s->code.', pero hindi na-scan sa count na ito.', ['warehouse_id' => $s->warehouse_id]);
            }
        }
        $count->update(['expected' => $r['expected'], 'found' => $r['found'], 'missing' => count($r['missing']), 'moved_in' => $r['moved'], 'finished_at' => now()]);

        return $r;
    }
}
