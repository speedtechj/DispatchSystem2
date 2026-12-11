#!/usr/bin/env bash
#
# Dispatch System — Part 77: In transit statuses
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part77-in-transit-statuses.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Support/Connectors/Codes.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Codes.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Support\Connectors;

use App\Models\Logistichub;
use App\Models\Warehouse;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * The events Dispatch System sends (docs/PROTOCOL.md of the connector). The
 * list is ours; each consolidator maps every one to their own status.
 */
class Codes
{
    /**
     * code => [label, group, place kind, when it is sent]
     * place kind: warehouse | hub | partner | island | null (no place)
     * when: hold (10-minute hold) | trip (when the trip leaves) | now
     */
    public const ALL = [
        'ds.unloaded' => ['Unload container', 'Warehouse', 'warehouse', 'hold'],
        // Part 77 (board 116): loaded for another warehouse or own hub (warehouse trip: 10-minute hold; hub trip: when the truck leaves)
        'ds.transfer_out' => ['Transfer · loaded (to warehouse / hub)', 'Warehouse', 'hub', 'hold'],
        'ds.transfer' => ['Transfer to warehouse / hub', 'Warehouse', 'hub', 'hold'],
        'ds.return_to_warehouse' => ['Return to warehouse', 'Warehouse', 'warehouse', 'hold'],
        'ds.to_port' => ['Sea shipment · to port', 'Sea shipment', 'island', 'hold'],
        'ds.sailing' => ['Sea shipment · sailing', 'Sea shipment', 'island', 'now'],
        'ds.arrived_port' => ['Sea shipment · arrived', 'Sea shipment', 'island', 'now'],
        // Part 77 (board 116): loaded on the truck to a partner hub (sent when the truck leaves)
        'ds.partner_out' => ['Loaded for partner hub', 'Partner hub', 'partner', 'trip'],
        'ds.partner_hub' => ['Arrived at partner hub', 'Partner hub', 'partner', 'hold'],
        'ds.load.1' => ['Load on truck · 1st try', 'Delivery', null, 'trip'],
        'ds.load.2' => ['Load on truck · 2nd try', 'Delivery', null, 'trip'],
        'ds.load.3' => ['Load on truck · 3rd try', 'Delivery', null, 'trip'],
        'ds.back_to_hub.2' => ['Not delivered · back to hub (2nd try next)', 'Delivery', null, 'hold'],
        'ds.back_to_hub.3' => ['Not delivered · back to hub (3rd try next)', 'Delivery', null, 'hold'],
        'ds.waiting_next_try' => ['Waiting at hub for next try', 'Delivery', null, 'hold'],
        'ds.delivered' => ['Delivered', 'Delivery', null, 'hold'],
        'ds.delivered_damaged' => ['Delivered · damaged (signed)', 'Delivery', null, 'hold'],
        'ds.correction' => ['Correction (rarely used: an undo when nothing was sent before)', 'Other', null, 'now'],
    ];

    /**
     * Dispatch System's standard status names (board 85): written for the customer,
     * the same at every consolidator. "Add our standard statuses" adds the missing ones.
     * Delivered · damaged is plain "Delivered" for the customer.
     */
    public const STANDARD = [
        'ds.unloaded' => 'Arrived at Philippine Warehouse',
        'ds.transfer_out' => 'In transit to provincial hub',
        'ds.transfer' => 'Arrived at provincial hub',
        'ds.return_to_warehouse' => 'Returned to warehouse',
        'ds.to_port' => 'Preparing for inter-island shipment',
        'ds.sailing' => 'Shipped to island (in transit by sea)',
        'ds.arrived_port' => 'Arrived at island port',
        'ds.partner_out' => 'In transit to local hub',
        'ds.partner_hub' => 'Arrived at local hub',
        'ds.load.1' => 'Out for delivery',
        'ds.load.2' => 'Out for delivery (2nd attempt)',
        'ds.load.3' => 'Out for delivery (3rd attempt)',
        'ds.back_to_hub.2' => 'Delivery rescheduled',
        'ds.back_to_hub.3' => 'Delivery rescheduled',
        'ds.waiting_next_try' => 'Waiting for next delivery schedule',
        'ds.delivered' => 'Delivered',
        'ds.delivered_damaged' => 'Delivered',
    ];

    public static function label(string $code, ?string $place = null): string
    {
        $l = static::ALL[$code][0] ?? $code;

        return $place ? $l.' · '.$place : $l;
    }

    public static function when(string $code): string
    {
        return static::ALL[$code][3] ?? 'hold';
    }

    /** The mapping key the connector uses: code, or code@place (place in lower case, spaces → _). */
    public static function key(string $code, ?string $place): string
    {
        $slug = $place === null ? '' : Str::slug($place, '_');

        return $slug === '' || $slug === 'any' ? $code : $code.'@'.$slug;
    }

    /** Places for a place kind (the rows of the mapping table). @return list<string> */
    public static function places(?string $kind): array
    {
        static $memo = [], $app = null;
        if ($kind === null) {
            return [];
        }
        if ($app !== spl_object_id(app())) { // a new app (worker restart, test) reads them again
            [$memo, $app] = [[], spl_object_id(app())];
        }

        return $memo[$kind] ??= match ($kind) {
            'warehouse' => Warehouse::query()->orderBy('name')->pluck('name')->filter()->values()->all(),
            'hub' => array_values(array_unique(array_merge(
                Warehouse::query()->orderBy('name')->pluck('name')->filter()->all(),
                Logistichub::query()->where('is_company', false)->orderBy('hub_name')->pluck('hub_name')->filter()->all(),
            ))),
            'partner' => Logistichub::query()->where('is_company', true)->orderBy('hub_name')->pluck('hub_name')->filter()->values()->all(),
            'island' => Schema::hasColumn('logistichubs', 'island')
                ? Logistichub::query()->whereNotNull('island')->distinct()->orderBy('island')->pluck('island')->map(fn ($i) => Str::title((string) $i))->filter()->values()->all()
                : [],
            default => [],
        };
    }

    /**
     * Every row of the mapping table: one "any place" row per code, plus one per place.
     *
     * @return list<array{key: string, code: string, place: ?string, label: string, group: string}>
     */
    public static function rows(): array
    {
        $rows = [];
        foreach (static::ALL as $code => [$label, $group, $kind]) {
            foreach (static::places($kind) as $p) {
                $rows[] = ['key' => static::key($code, $p), 'code' => $code, 'place' => $p, 'label' => $label, 'group' => $group];
            }
            $rows[] = ['key' => $code, 'code' => $code, 'place' => null, 'label' => $label, 'group' => $group];
        }

        return $rows;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Connectors/Hooks.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Hooks.php' <<'DISPATCH_FILE_END_1'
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
        $whId = $w->whdeliverylog?->warehouse_id ?? $w->warehouse_id;
        $name = $whId ? Warehouse::query()->whereKey($whId)->value('name') : null;
        Recorder::record($inv, 'ds.transfer', $name, [
            'user' => $w->user_id ? (int) $w->user_id : null, 'source' => 'transfer:'.$w->id,
            'trip' => $w->whdeliverylog?->trip_number, 'location' => $name,
        ]);
    }

    /** Part 77 (board 116): loaded on a warehouse trip → "In transit to provincial hub" (10-minute hold; taken off → nothing). */
    protected static function transferLoaded(Whtripinvoice $w): void
    {
        if (! $w->is_loaded) {
            Recorder::cancelWaiting('whload:'.$w->id);

            return;
        }
        $inv = Invoice::query()->find($w->invoice_id);
        if (! $inv || ! Recorder::linkIdFor($inv->location_code)) {
            return;
        }
        $whId = $w->whdeliverylog?->warehouse_id ?? $w->warehouse_id;
        $name = $whId ? Warehouse::query()->whereKey($whId)->value('name') : null;
        Recorder::record($inv, 'ds.transfer_out', $name, [
            'user' => $w->user_id ? (int) $w->user_id : null, 'source' => 'whload:'.$w->id,
            'trip' => $w->whdeliverylog?->trip_number, 'location' => $name,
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

    protected static function seaShipment(SeaShipment $s): void
    {
        if (! $s->wasChanged('status')) {
            return;
        }
        $code = ['at_port' => 'ds.to_port', 'sailed' => 'ds.sailing', 'arrived' => 'ds.arrived_port'][$s->status] ?? null;
        if (! $code) {
            return;
        }
        $island = $s->logistichub_id ? Logistichub::query()->whereKey($s->logistichub_id)->value('island') : null;
        $place = $island ? Str::title((string) $island) : null;
        $ids = Tripinvoice::query()->where('deliverylog_id', $s->deliverylog_id)->pluck('invoice_id');
        foreach (Invoice::query()->whereKey($ids)->get() as $i) {
            if (Recorder::linkIdFor($i->location_code)) {
                Recorder::record($i, $code, $place, ['source' => 'sea:'.$s->id.':'.$i->id, 'trip' => $s->code, 'location' => $s->port_to ?: $place]);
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Connectors/Suggest.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Suggest.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Connectors;

use Illuminate\Support\Str;

/** ✨ Suggestions for the mapping: their status names that match our event (by words). */
class Suggest
{
    /** code => [words that should be there, words that must not] */
    public const WORDS = [
        'ds.unloaded' => [['unload', 'unloaded', 'warehouse', 'philippine', 'ph'], ['2nd', '3rd', 'transfer', 'return']],
        'ds.transfer_out' => [['transit', 'transfer', 'loaded', 'hub', 'warehouse', 'way'], ['arrived', 'delivered', 'port', 'island']],
        'ds.transfer' => [['transfer', 'transferred', 'hub', 'warehouse'], ['shipping', 'port', 'inter', 'island']],
        'ds.return_to_warehouse' => [['return', 'returned', 'warehouse'], ['hub', 'unloaded', 'unload', 'philippine']],
        'ds.to_port' => [['shipping', 'line', 'port', 'transfer'], ['arrived']],
        'ds.sailing' => [['transit', 'sailing', 'vessel', 'shipped'], ['arrived']],
        'ds.arrived_port' => [['arrived', 'port'], ['philippine', 'warehouse']],
        'ds.partner_out' => [['transit', 'local', 'partner', 'hub', 'loaded', 'way'], ['arrived', 'delivered', 'port']],
        'ds.partner_hub' => [['inter', 'island', 'transferred', 'hub', 'arrived'], ['shipping', 'port', 'return']],
        'ds.load.1' => [['loaded', 'load', 'truck', 'delivery', 'out'], ['2nd', '3rd', 'second', 'third', 'attempt']],
        'ds.load.2' => [['loaded', 'truck', '2nd', 'second', 'attempt', 're'], ['3rd', 'third']],
        'ds.load.3' => [['loaded', 'truck', '3rd', 'third', 'attempt'], ['2nd', 'second']],
        'ds.back_to_hub.2' => [['return', 'returned', 'back', 'hub', '2nd', 'second'], ['3rd', 'loaded', 'warehouse', 'delivered']],
        'ds.back_to_hub.3' => [['return', 'returned', 'back', 'hub', '3rd', 'third'], ['2nd', 'loaded', 'warehouse', 'delivered']],
        'ds.waiting_next_try' => [['waiting', 'next', 'redelivery', 'hold', 'hub'], ['loaded']],
        'ds.delivered' => [['delivered'], ['not', 'damaged', 'undelivered']],
        'ds.delivered_damaged' => [['delivered', 'damaged', 'damage'], ['not', 'undelivered']],
        'ds.correction' => [['correction', 'update', 'remarks'], []],
    ];

    /** A 2nd or 3rd try is only matched by a status that says so. */
    public const MUST = [
        'ds.load.2' => ['2nd', 'second'], 'ds.load.3' => ['3rd', 'third'],
        'ds.back_to_hub.2' => ['2nd', 'second'], 'ds.back_to_hub.3' => ['3rd', 'third'],
    ];

    /**
     * @param  list<array{id: int, name: string}>  $statuses
     * @return list<array{id: int, name: string, score: int}> best first, at most 3
     */
    public static function for(string $code, ?string $place, array $statuses): array
    {
        [$want, $not] = static::WORDS[$code] ?? [[], []];
        $placeWords = $place ? static::words($place) : [];
        $out = [];
        foreach ($statuses as $s) {
            $w = static::words($s['name']);
            if (isset(static::MUST[$code]) && ! array_intersect(static::MUST[$code], $w)) {
                continue;
            }
            $score = 0;
            foreach ($want as $k) {
                $score += in_array($k, $w, true) ? 2 : 0;
            }
            foreach ($not as $k) {
                $score -= in_array($k, $w, true) ? 4 : 0;
            }
            foreach ($placeWords as $p) {
                $score += in_array($p, $w, true) ? 5 : 0;
            }
            if ($w && ! array_diff($w, $want)) {
                $score += 2; // the whole name is what we look for ("Delivered")
            }
            if ($place === null && static::hasPlaceName($w)) {
                $score -= 1; // "any place" fits a general status better
            }
            if ($score >= 3) {
                $out[] = ['id' => (int) $s['id'], 'name' => $s['name'], 'score' => $score];
            }
        }
        usort($out, fn ($a, $b) => $b['score'] <=> $a['score'] ?: $a['id'] <=> $b['id']);

        return array_slice($out, 0, 3);
    }

    /** @return list<string> */
    public static function words(string $text): array
    {
        $t = Str::lower(Str::ascii($text));
        $t = preg_replace('/(\d)(st|nd|rd|th)\b/', '$1$2 ', $t);

        return array_values(array_filter(preg_split('/[^a-z0-9]+/', $t)));
    }

    protected static function hasPlaceName(array $w): bool
    {
        return (bool) array_intersect($w, ['tarlac', 'isabela', 'benguet', 'visayas', 'mindanao', 'masbate', 'palawan', 'mindoro', 'cavite', 'manila']);
    }

    /** Percent shown next to a suggestion. */
    public static function percent(int $score): int
    {
        return min(99, 40 + $score * 6);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/InTransitPart77Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/InTransitPart77Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Connectors\Codes;
use App\Support\Connectors\Recorder;
use App\Support\Connectors\Suggest;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Storage;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    // a hub the trip goes TO (another hub delivers it)
    $from = Logistichub::findOrFail($this->trip->logistichub_id);
    $this->toHub = function (bool $partner) use ($from): Logistichub {
        $h = $from->replicate();
        $h->fill(['hub_name' => $partner ? 'Ilocos Partner' : 'Ilocos Hub', 'hub_code' => $partner ? 'ILP' : 'ILH', 'is_company' => $partner]);
        $h->save();

        return $h;
    };
});

it('sends In transit to local hub (not Out for delivery) when a box is loaded on a trip to a partner hub, when the truck leaves', function () {
    $hub = ($this->toHub)(true);
    $this->trip->forceFill(['assigned_to' => $hub->id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();

    app(TripAssignment::class)->markLoaded($this->box->fresh());

    $e = ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'ds.partner_out')->sole();
    expect($e->state)->toBe('trip')->and($e->place)->toBe('Ilocos Partner')
        ->and(ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'like', 'ds.load.%')->count())->toBe(0);

    TripFlow::take($this->trip->fresh(), $this->driver);
    expect($e->fresh()->state)->toBe('ready');
});

it('sends In transit to provincial hub when the trip goes to an own hub', function () {
    $hub = ($this->toHub)(false);
    $this->trip->forceFill(['assigned_to' => $hub->id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();

    app(TripAssignment::class)->markLoaded($this->box->fresh());

    $e = ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'ds.transfer_out')->sole();
    expect($e->state)->toBe('trip')->and($e->place)->toBe('Ilocos Hub');
});

it('still sends Out for delivery on a normal delivery trip', function () {
    $this->trip->forceFill(['assigned_to' => $this->trip->logistichub_id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    expect(ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'ds.load.1')->count())->toBe(1)
        ->and(ConnectorEvent::whereIn('code', ['ds.transfer_out', 'ds.partner_out'])->count())->toBe(0);
});

it('sends In transit when loaded on a warehouse trip, after the 10-minute hold, and cancels it when taken off', function () {
    $to = Warehouse::where('id', '!=', (int) $this->inv->warehouse_id)->first()
        ?? Warehouse::create(['name' => 'Cavite']);
    $user = User::whereNotNull('warehouse_id')->firstOrFail();
    $wt = Whdeliverylog::create(['truck_id' => $this->trip->truck_id, 'warehouse_id' => $to->id, 'user_whid' => $user->warehouse_id,
        'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $user->id]);
    $row = Whtripinvoice::create(['whdeliverylog_id' => $wt->id, 'user_id' => $user->id, 'truck_id' => $this->trip->truck_id,
        'warehouse_id' => $to->id, 'invoice_id' => $this->inv->id, 'is_loaded' => false]);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->count())->toBe(0);

    $row->update(['is_loaded' => true]);
    $e = ConnectorEvent::where('code', 'ds.transfer_out')->sole();
    expect($e->state)->toBe('hold')->and($e->place)->toBe($to->name)->and($e->send_after)->not->toBeNull();

    $row->update(['is_loaded' => false]);
    expect($e->fresh()->state)->toBe('cancelled');

    $row->update(['is_loaded' => true]);
    $again = ConnectorEvent::where('code', 'ds.transfer_out')->where('state', 'hold')->sole();
    $row->delete();
    expect($again->fresh()->state)->toBe('cancelled');
});

it('lists the two new events for the mapping, with standard names and suggestions', function () {
    expect(Codes::ALL)->toHaveKeys(['ds.transfer_out', 'ds.partner_out'])
        ->and(Codes::STANDARD['ds.transfer_out'])->toBe('In transit to provincial hub')
        ->and(Codes::STANDARD['ds.partner_out'])->toBe('In transit to local hub')
        ->and(collect(Codes::rows())->pluck('code')->unique())->toContain('ds.transfer_out', 'ds.partner_out');

    $theirs = [['id' => 3, 'name' => 'Delivered'], ['id' => 8, 'name' => 'In transit to local hub'], ['id' => 9, 'name' => 'Arrived at local hub']];
    expect(Suggest::for('ds.partner_out', null, $theirs)[0]['id'] ?? null)->toBe(8);
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="InTransitPart77Test|ConnectorOutboxTest|ConnectorTrackingTest|ConnectorManualTest" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
