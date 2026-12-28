<?php

namespace App\Support\Connectors;

use App\Models\DeliveryAttempt;
use App\Models\DeliveryReversal;
use App\Models\DeliverySignature;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\SeaShipmentScan;
use App\Models\Shipping\TruckReceiptScan;
use App\Models\Tripinvoice;
use App\Models\Warehouse;
use App\Models\Whtripinvoice;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 47: what happens in Dispatch System becomes a status in the Outbox.
 * A hook never stops a scan: any error is only reported.
 */
class Hooks
{
    public static function register(): void
    {
        Invoice::saved(fn (Invoice $i) => static::safe(fn () => static::invoiceSaved($i)));
        // Part 128 (board 159): the truck left when the trip is locked or its first box is received (with or without consolidators)
        Whtripinvoice::saved(fn (Whtripinvoice $w) => \App\Support\Transfers\TruckLeft::onBoxSaved($w));
        \App\Models\Whdeliverylog::updated(fn (\App\Models\Whdeliverylog $t) => \App\Support\Transfers\TruckLeft::onTripUpdated($t));
        Whtripinvoice::saved(fn (Whtripinvoice $w) => static::safe(fn () => static::transferSaved($w)));
        Tripinvoice::saved(fn (Tripinvoice $t) => static::safe(fn () => static::tripBoxSaved($t)));
        Tripinvoice::deleted(fn (Tripinvoice $t) => static::safe(fn () => Recorder::cancelWaiting('load:'.$t->id)));
        Whtripinvoice::deleted(fn (Whtripinvoice $w) => static::safe(fn () => Recorder::cancelWaiting('whload:'.$w->id))); // Part 77
        DeliveryAttempt::created(fn (DeliveryAttempt $a) => static::safe(fn () => static::notDelivered($a)));
        DeliveryReversal::created(fn (DeliveryReversal $r) => static::safe(fn () => static::undoDelivery($r)));
        Deliverylog::updated(function (Deliverylog $trip): void {
            if ($trip->taken_at && $trip->wasChanged('taken_at') && ! $trip->getOriginal('taken_at')) {
                static::safe(fn () => Recorder::tripLeft($trip));
            }
        });
        if (class_exists(SeaShipment::class)) {
            SeaShipment::updated(fn (SeaShipment $s) => static::safe(fn () => static::seaShipment($s)));
        }
        if (class_exists(TruckReceiptScan::class)) {
            TruckReceiptScan::created(fn (TruckReceiptScan $s) => static::safe(fn () => static::hubReceived($s)));
        }
        if (class_exists(SeaShipmentScan::class)) {
            // Receive container (sea shipment arriving at a partner hub): each box scanned in
            SeaShipmentScan::created(fn (SeaShipmentScan $s) => static::safe(fn () => static::seaReceived($s)));
        }
    }

    protected static function safe(callable $fn): void
    {
        try {
            if (Recorder::ready() && Recorder::links()) {
                $fn();
            }
        } catch (Throwable $e) {
            report($e);
        }
    }

    /** Unload: the box was scanned out of the container. */
    protected static function invoiceSaved(Invoice $i): void
    {
        if (! $i->wasChanged('is_verified') || ! Recorder::linkIdFor($i->location_code)) {
            return;
        }
        if ($i->is_verified && $i->verified_at) {
            $wh = $i->warehouse_id ? Warehouse::query()->whereKey($i->warehouse_id)->value('name') : null;
            $wh ??= $i->container?->warehouse_id ? Warehouse::query()->whereKey($i->container->warehouse_id)->value('name') : null;
            Recorder::record($i, 'ds.unloaded', $wh, [
                'at' => $i->verified_at, 'user' => $i->verified_by ? (int) $i->verified_by : null,
                'source' => 'unload:'.$i->id, 'location' => $wh,
            ]);
        } elseif (! $i->is_verified) {
            Recorder::cancelWaiting('unload:'.$i->id) || Recorder::undoLatest($i->id, ['ds.unloaded'], Auth::user(), 'Unload scan taken back');
        }
    }

    /** Warehouse transfer: loaded on the truck (Part 77), then unloaded at the other warehouse. */
    protected static function transferSaved(Whtripinvoice $w): void
    {
        if ($w->wasChanged('is_loaded') || ($w->wasRecentlyCreated && ! $w->wasChanged() && $w->is_loaded)) {
            static::transferLoaded($w);
        }
        if (! $w->wasChanged('is_unloaded') || ! $w->is_unloaded) {
            return;
        }
        $inv = Invoice::query()->find($w->invoice_id);
        if (! $inv || ! Recorder::linkIdFor($inv->location_code)) {
            return;
        }
        [$whId, $tripNo] = static::transferTo($w);
        $name = $whId ? Warehouse::query()->whereKey($whId)->value('name') : null;
        Recorder::record($inv, 'ds.transfer', $name, [
            'user' => $w->user_id ? (int) $w->user_id : null, 'source' => 'transfer:'.$w->id,
            'trip' => $tripNo, 'location' => $name,
        ]);
    }

    /** Part 77 (board 116): loaded on a warehouse trip → "In transit to provincial hub" (10-minute hold; taken off → nothing). */
    /**
     * Part 85: where the transfer trip goes, read from the trip itself. The scan pages load the trip with only
     * id and trip_number, so $w->whdeliverylog->warehouse_id was empty and the box's own (loading) warehouse was used.
     *
     * @return array{0: ?int, 1: ?string}
     */
    public static function transferTo(Whtripinvoice $w): array
    {
        $trip = $w->whdeliverylog_id ? \App\Models\Whdeliverylog::query()->whereKey($w->whdeliverylog_id)->first(['id', 'warehouse_id', 'trip_number']) : null;

        return [$trip?->warehouse_id ? (int) $trip->warehouse_id : ($w->warehouse_id ? (int) $w->warehouse_id : null), $trip?->trip_number];
    }

    protected static function transferLoaded(Whtripinvoice $w): void
    {
        if (! $w->is_loaded) {
            Recorder::cancelWaiting('whload:'.$w->id);

            return;
        }
        // Part 128 (board 159): nothing while the truck is still here; 🚚 Truck left sends it
        if (! \App\Support\Transfers\TruckLeft::leftById($w->whdeliverylog_id ? (int) $w->whdeliverylog_id : null)) {
            return;
        }
        static::transferOut($w);
    }

    /** Part 128: "In transit to provincial hub" for one loaded box, once (not again when it was already sent). */
    public static function transferOut(Whtripinvoice $w): void
    {
        if (\App\Models\Connectors\ConnectorEvent::query()->where('source', 'whload:'.$w->id)->where('code', 'ds.transfer_out')
            ->where('state', '!=', 'cancelled')->exists()) {
            return;
        }
        $inv = Invoice::query()->find($w->invoice_id);
        if (! $inv || ! Recorder::linkIdFor($inv->location_code)) {
            return;
        }
        [$whId, $tripNo] = static::transferTo($w);
        $name = $whId ? Warehouse::query()->whereKey($whId)->value('name') : null;
        Recorder::record($inv, 'ds.transfer_out', $name, [
            'user' => $w->user_id ? (int) $w->user_id : null, 'source' => 'whload:'.$w->id,
            'trip' => $tripNo, 'location' => $name,
        ]);
    }

    /** Part 77: a trip of this hub that another hub (own or partner) delivers: the box only goes TO that hub. */
    public static function hubTripTarget(?Deliverylog $trip): ?Logistichub
    {
        if (! $trip || ! $trip->assigned_to || (int) $trip->assigned_to === (int) $trip->logistichub_id) {
            return null;
        }

        return Logistichub::query()->find((int) $trip->assigned_to);
    }

    /** Part 100b: a trip on a sea shipment, or to a hub reached by sea. */
    public static function isSeaTrip(?Deliverylog $trip, ?Logistichub $to = null): bool
    {
        if (! $trip) {
            return false;
        }
        if (\App\Support\Shipping\Shipments::ready() && \App\Support\Shipping\Shipments::forTrip($trip->id)) {
            return true;
        }
        $to ??= static::hubTripTarget($trip);

        // Part 112: a partner that picks up at our warehouse gets "Picked up by partner hub", not "In transit"
        return $to && \App\Support\Shipping\Islands::ready() && (\App\Support\Shipping\Islands::bySea($to) || \App\Support\Shipping\Islands::pickup($to));
    }

    /** Load on truck (sent when the trip leaves) and Delivered. */
    protected static function tripBoxSaved(Tripinvoice $t): void
    {
        $inv = null;
        $get = function () use ($t, &$inv) {
            return $inv ??= Invoice::query()->find($t->invoice_id);
        };

        foreach (['is_loaded' => 'deliverylog_id', 'is_loaded_hub' => 'deliveryloghub_id'] as $col => $tripCol) {
            if (! $t->wasChanged($col)) {
                continue;
            }
            if (! $t->{$col}) {
                Recorder::cancelWaiting('load:'.$t->id);

                continue;
            }
            $i = $get();
            if (! $i || ! Recorder::linkIdFor($i->location_code)) {
                return;
            }
            $trip = $t->{$tripCol} ? Deliverylog::query()->find($t->{$tripCol}) : null;
            // Part 77 (board 116): on a trip TO another hub, the box is in transit to that hub, not out for delivery
            if ($col === 'is_loaded' && ($to = static::hubTripTarget($trip))) {
                // Part 100b: a sea trip sends no "In transit": the sea statuses tell the trip (to port, sailing, arrived, at the hub)
                if (static::isSeaTrip($trip, $to)) {
                    Recorder::cancelWaiting('load:'.$t->id);

                    continue;
                }
                $ev = Recorder::record($i, $to->is_company ? 'ds.partner_out' : 'ds.transfer_out', $to->hub_name, [
                    'source' => 'load:'.$t->id, 'trip' => $trip->trip_number, 'location' => $to->hub_name, 'state' => 'trip',
                ]);
                if ($ev && $ev->state === 'trip' && $trip->taken_at) {
                    Recorder::tripLeft($trip); // the trip already left (box added on the road)
                }

                continue;
            }
            $try = min(3, DeliveryAttempt::query()->where('invoice_id', $t->invoice_id)->count() + 1);
            $hub = $trip?->logistichub_id ? Logistichub::query()->whereKey($trip->logistichub_id)->value('hub_name') : null;
            $ev = Recorder::record($i, 'ds.load.'.$try, null, [
                'source' => 'load:'.$t->id, 'trip' => $trip?->trip_number, 'location' => $hub,
            ]);
            if ($ev && $ev->state === 'trip' && $trip?->taken_at) {
                Recorder::tripLeft($trip); // the trip already left (box added on the road)
            }
        }

        if ($t->wasChanged('is_delivered') && $t->is_delivered) {
            $i = $get();
            if (! $i || ! Recorder::linkIdFor($i->location_code)) {
                return;
            }
            $trip = Deliverylog::query()->find($t->deliveryloghub_id ?: $t->deliverylog_id);
            Recorder::record($i, 'ds.delivered', null, [
                'at' => $t->delivered_at, 'user' => $t->delivered_by ? (int) $t->delivered_by : null,
                'source' => 'deliver:'.$t->id, 'trip' => $trip?->trip_number,
                'location' => $trip?->logistichub_id ? Logistichub::query()->whereKey($trip->logistichub_id)->value('hub_name') : null,
            ]);
        }
    }

    protected static function notDelivered(DeliveryAttempt $a): void
    {
        $i = Invoice::query()->find($a->invoice_id);
        if (! $i || ! Recorder::linkIdFor($i->location_code)) {
            return;
        }
        $next = min(3, DeliveryAttempt::query()->where('invoice_id', $a->invoice_id)->count() + 1);
        $trip = $a->deliverylog_id ? Deliverylog::query()->find($a->deliverylog_id) : null;
        Recorder::record($i, 'ds.back_to_hub.'.max(2, $next), null, [
            'at' => $a->created_at, 'user' => (int) $a->user_id, 'source' => 'attempt:'.$a->id,
            'trip' => $trip?->trip_number, 'reason' => $a->reason?->getLabel(),
            'location' => $trip?->logistichub_id ? Logistichub::query()->whereKey($trip->logistichub_id)->value('hub_name') : null,
        ]);
    }

    protected static function undoDelivery(DeliveryReversal $r): void
    {
        $why = is_object($r->reason) && method_exists($r->reason, 'getLabel') ? $r->reason->getLabel() : (string) $r->reason;
        $src = $r->tripinvoice_id ? 'deliver:'.$r->tripinvoice_id : null;
        if ($src && Recorder::cancelWaiting($src)) {
            return; // still in the 10-minute hold: never sent
        }
        Recorder::undoLatest((int) $r->invoice_id, ['ds.delivered', 'ds.delivered_damaged'], $r->user, Str::limit('Undo delivery: '.$why, 200, ''));
    }

    /** The island name of a hub, as the consolidator statuses use it (Visayas, Mindanao). */
    public static function seaIsland(?int $hubId, ?Invoice $box = null): ?string
    {
        // Part 108b: the saved island, else the suggested one (Settings › Hubs · island & sea shows "(suggested)")
        // Part 112: a "per box" hub: the island of the box's province
        $hub = $hubId ? Logistichub::query()->find($hubId) : null;
        $island = $hub ? \App\Support\Shipping\Islands::forBox($hub, $box) : null;

        return $island ? Str::title((string) $island) : null;
    }

    protected static function seaShipment(SeaShipment $s): void
    {
        if (! $s->wasChanged('status')) {
            return;
        }
        $code = ['at_port' => 'ds.to_port', 'sailed' => 'ds.sailing', 'arrived' => 'ds.arrived_port'][$s->status] ?? null;
        if (! $code) {
            return;
        }
        // Part 108: each stop of the container with its own island (a Cebu box says Visayas, not the main hub's Mindanao)
        foreach (\App\Support\Shipping\Shipments::stops($s) as $stop) {
            // Part 157: loaded before the trip became a sea shipment: its waiting "In transit" never goes
            if ($stopTrip = Deliverylog::query()->find($stop->deliverylog_id)) {
                Recorder::seaTripWaiting($stopTrip);
            }
            $ids = Tripinvoice::query()->where('deliverylog_id', $stop->deliverylog_id)->pluck('invoice_id');
            foreach (Invoice::query()->whereKey($ids)->get() as $i) {
                $place = static::seaIsland($stop->logistichub_id ?: $s->logistichub_id, $i);
                if (Recorder::linkIdFor($i->location_code)) {
                    Recorder::record($i, $code, $place, ['source' => 'sea:'.$s->id.':'.$i->id, 'trip' => $s->code, 'location' => $s->port_to ?: $place]);
                }
            }
        }
    }

    protected static function hubReceived(TruckReceiptScan $s): void
    {
        $i = Invoice::query()->find($s->invoice_id);
        if (! $i || ! Recorder::linkIdFor($i->location_code)) {
            return;
        }
        $hub = Logistichub::query()->find($s->logistichub_id);
        if (! $hub) {
            return;
        }
        $trip = Deliverylog::query()->find($s->deliverylog_id);
        Recorder::record($i, $hub->is_company ? 'ds.partner_hub' : 'ds.transfer', $hub->hub_name, [
            'user' => $s->user_id ? (int) $s->user_id : null, 'source' => 'hub:'.$s->id,
            'trip' => $trip?->trip_number, 'location' => $hub->hub_name,
        ]);
    }

    protected static function seaReceived(SeaShipmentScan $s): void
    {
        if ($s->step !== 'received') {
            return;
        }
        $i = Invoice::query()->find($s->invoice_id);
        if (! $i || ! Recorder::linkIdFor($i->location_code)) {
            return;
        }
        $ship = SeaShipment::query()->find($s->sea_shipment_id);
        $by = $s->user_id ? \App\Models\User::query()->find($s->user_id) : null;
        $hubId = Tripinvoice::query()->where('invoice_id', $i->id)->latest('id')->value('logistichub_id')
            ?: ($by?->logistichub_id ?: $ship?->logistichub_id);
        $hub = $hubId ? Logistichub::query()->find($hubId) : null;
        Recorder::record($i, 'ds.partner_hub', $hub?->hub_name, [
            'user' => $by, 'source' => 'seahub:'.$s->sea_shipment_id.':'.$i->id, 'trip' => $ship?->code, 'location' => $hub?->hub_name,
        ]);
    }

    /**
     * A box came back from a trip (called by TripAssignment and Returns): to the
     * warehouse = Returned to warehouse; to the partner hub's list = Waiting for the next try.
     */
    public static function returned(int $invoiceId, string $where, ?string $placeName = null): void
    {
        static::safe(function () use ($invoiceId, $where, $placeName) {
            $i = Invoice::query()->find($invoiceId);
            if (! $i || ! Recorder::linkIdFor($i->location_code)) {
                return;
            }
            $user = \Illuminate\Support\Facades\Auth::user();
            if ($where === 'hub') {
                $hub = $placeName ?? ($user?->logistichub_id ? Logistichub::query()->whereKey($user->logistichub_id)->value('hub_name') : null);
                Recorder::record($i, 'ds.waiting_next_try', null, ['source' => 'hubback:'.$i->id.':'.now()->format('YmdHi'), 'location' => $hub]);

                return;
            }
            $wh = $placeName ?? ($i->warehouse_id ? Warehouse::query()->whereKey($i->warehouse_id)->value('name') : null);
            Recorder::record($i, 'ds.return_to_warehouse', $wh, ['source' => 'whback:'.$i->id.':'.now()->format('YmdHi'), 'location' => $wh]);
        });
    }

    /** Delivered with a "damaged" signature: sent as Delivered · damaged. */
    public static function isDamaged(?int $tripinvoiceId): bool
    {
        return $tripinvoiceId && class_exists(DeliverySignature::class)
            && DeliverySignature::query()->where('tripinvoice_id', $tripinvoiceId)->where('why', 'damaged')->exists();
    }
}
