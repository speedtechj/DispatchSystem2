<?php

namespace App\Support\Trips;

use Illuminate\Support\Facades\DB;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use App\Support\Connectors\Recorder;
use Illuminate\Database\Eloquent\Builder;

/**
 * Part 132 (board 161): before a trip is closed, the boxes with no result.
 * Delivery trip: loaded, not delivered, no delivery attempt (not returned: a returned box is off the trip).
 * Warehouse transfer: loaded, not received at the other warehouse.
 */
class CloseCheck
{
    /** Boxes of a delivery trip (or a partner hub's own trip) with no result. */
    public static function noResult(Deliverylog $t): Builder
    {
        return Tripinvoice::query()
            ->where(fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $t->id)->where('is_loaded', true)->where(fn ($x) => $x->whereNull('deliveryloghub_id')->orWhere('deliveryloghub_id', '!=', $t->id)))
                ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $t->id)->where('is_loaded_hub', true)))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereDoesntHave('deliveryAttempts');
    }

    /** ↩ Back to the warehouse (or the hub's own boxes back to the hub): off the trip, waiting for the next one. */
    public static function returnAll(Deliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::noResult($t)->get() as $row) {
            try {
                (int) $row->deliveryloghub_id === (int) $t->id && (int) $row->deliverylog_id !== (int) $t->id
                    ? app(TripAssignment::class)->returnToHubInventory($row)
                    : app(TripAssignment::class)->returnToInventory($row); // like the driver's return: works on a locked trip too
                BoxEvents::log($row->invoice_id, 'office', 'Returned when the trip closed', ['user' => $by, 'result' => 'warn',
                    'detail' => 'Trip '.$t->trip_number.': no result, back to the warehouse', 'ref_type' => 'trip', 'ref_id' => $t->id]);
                $n++;
            } catch (\DomainException) {
                // delivered or locked meanwhile: left as it is
            }
        }
        static::note($t, $by, $n.' boxes with no result returned');

        return $n;
    }

    /** ➜ To another open trip (same place), still loaded. */
    public static function moveAll(Deliverylog $t, Deliverylog $to, User $by): int
    {
        $n = 0;
        foreach (static::noResult($t)->get() as $row) {
            $hubRow = (int) $row->deliveryloghub_id === (int) $t->id && (int) $row->deliverylog_id !== (int) $t->id;
            $row->forceFill($hubRow ? ['deliveryloghub_id' => $to->id] : ['deliverylog_id' => $to->id])->save();
            BoxEvents::log($row->invoice_id, 'office', 'Moved when the trip closed', ['user' => $by, 'result' => 'info',
                'detail' => 'Trip '.$t->trip_number.' → Trip '.$to->trip_number, 'ref_type' => 'trip', 'ref_id' => $to->id]);
            $n++;
        }
        static::note($t, $by, $n.' boxes with no result moved to Trip '.$to->trip_number);

        return $n;
    }

    /** Open trips the boxes can move to: same hub, same destination, not this one. */
    public static function moveTargets(Deliverylog $t): array
    {
        return Deliverylog::query()->where('is_active', true)->where('id', '!=', $t->id)
            ->where('logistichub_id', $t->logistichub_id)
            ->where(fn ($q) => $t->assigned_to ? $q->where('assigned_to', $t->assigned_to) : $q->whereNull('assigned_to')->orWhereColumn('assigned_to', 'logistichub_id'))
            ->latest('id')->limit(50)->get()->mapWithKeys(fn ($d) => [$d->id => 'Trip '.$d->trip_number.($d->departure_date ? ' · '.$d->departure_date->format('M j') : '')])->all();
    }

    // ------------------------------------------------------------------ warehouse transfers

    public static function notReceived(Whdeliverylog $t): Builder
    {
        return Whtripinvoice::query()->where('whdeliverylog_id', $t->id)->where('is_loaded', true)
            ->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'));
    }

    /** ↩ Back to the sending warehouse: off the transfer (the box never left); a waiting In transit is not sent. */
    public static function backToSender(Whdeliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::notReceived($t)->get() as $row) {
            Recorder::cancelWaiting('whload:'.$row->id);
            BoxEvents::log($row->invoice_id, 'office', 'Back to the warehouse', ['user' => $by, 'result' => 'warn',
                'detail' => 'Transfer '.$t->trip_number.' closed: the box never left', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
            $row->delete();
            $n++;
        }
        static::note($t, $by, $n.' boxes back to the sending warehouse');

        return $n;
    }

    /** ⚠ Missing: they stay on the closed transfer, so Warehouse transfers › Missing lists them. */
    public static function reportMissing(Whdeliverylog $t, User $by): int
    {
        $rows = static::notReceived($t)->get();
        foreach ($rows as $row) {
            BoxEvents::log($row->invoice_id, 'office', 'Missing on transfer', ['user' => $by, 'result' => 'bad',
                'detail' => 'Transfer '.$t->trip_number.' closed: loaded, never received', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
        }
        static::note($t, $by, $rows->count().' boxes reported missing');

        return $rows->count();
    }

    /**
     * Part 148: boxes the old Release took off this trip ("Returned when the trip closed") that can go back on it:
     * not delivered since, not on another open trip, not already on this trip.
     * @return \Illuminate\Support\Collection<int, \App\Models\Invoice>
     */
    public static function returnedByRelease(Deliverylog $t): \Illuminate\Support\Collection
    {
        // Part 153: the table asks this for every trip, twice: one look per trip per page (index on ref_type + ref_id)
        $ids = \App\Support\Speed\Memo::get('box_events:returned', $t->id, fn () => \App\Models\Boxes\BoxEvent::query()->where('ref_type', 'trip')->where('ref_id', $t->id)
            ->where('title', 'Returned when the trip closed')->pluck('invoice_id')->unique()->values()->all());
        if (! $ids) {
            return collect();
        }

        return \App\Models\Invoice::query()->whereIn('id', $ids)
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereDoesntHave('tripInvoices', fn ($r) => $r->where('deliverylog_id', $t->id)
                ->orWhereHas('deliverylog', fn ($d) => $d->where('is_active', true)))
            ->get(['id', 'invoice']);
    }

    /** Part 148: put them back on the trip, loaded, as they were before the Release. */
    public static function putBack(Deliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::returnedByRelease($t) as $inv) {
            DB::transaction(function () use ($t, $inv, $by, &$n) {
                Tripinvoice::create(['deliverylog_id' => $t->id, 'logistichub_id' => $t->assigned_to, 'invoice' => $inv->invoice, 'invoice_id' => $inv->id, 'is_loaded' => true]);
                \App\Models\Invoice::whereKey($inv->id)->update(['is_assigned' => true, 'is_returned' => false]);
                BoxEvents::log($inv->id, 'office', 'Put back on the trip', ['user' => $by, 'result' => 'ok',
                    'detail' => 'Trip '.$t->trip_number.': taken off by Release by mistake, back on the trip (loaded)', 'ref_type' => 'trip', 'ref_id' => $t->id]);
                $n++;
            });
            static::undoReturn((int) $inv->id, $by, 'Trip '.$t->trip_number.': box put back on the trip (Release took it off by mistake)');
        }
        if ($n) {
            static::note($t, $by, $n.' boxes put back on the trip (taken off by Release)');
        }

        return $n;
    }

    /** Part 158: the "Returned to warehouse" sent when Release took the box off is undone in their CMS. */
    public static function undoReturn(int $invoiceId, ?User $by, string $why): void
    {
        try {
            \App\Support\Connectors\Recorder::undoWrongReturn($invoiceId, $by, $why);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    protected static function note(Deliverylog|Whdeliverylog $t, User $by, string $what): void
    {
        try {
            Activity::write(['kind' => 'trip', 'action' => 'close_check', 'subject_type' => $t instanceof Whdeliverylog ? 'warehouse trip' : 'delivery trip',
                'subject_id' => $t->id, 'label' => 'Trip '.$t->trip_number, 'note' => $what], $by->id);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
