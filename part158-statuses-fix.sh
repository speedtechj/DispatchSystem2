#!/usr/bin/env bash
#
# Dispatch System — Part 157-160: sea, returned, Mindanao, lighter updates (includes 157)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part158-statuses-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Console/Commands/ConnectorsFixReturned.php' 'app/Console/Commands/ConnectorsSeaWaiting.php' 'app/Support/Connectors/Codes.php' 'app/Support/Connectors/Hooks.php' 'app/Support/Connectors/Recorder.php' 'app/Support/Connectors/StandardMap.php' 'app/Support/Trips/CloseCheck.php' 'app/Support/Trips/Reopen.php' 'resources/views/filament/pages/consolidator-tracking.blade.php' 'tests/Feature/IslandStatusesPart159Test.php' 'tests/Feature/ReturnUndoPart158Test.php' 'tests/Feature/SeaWaitingPart157Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 12 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Console/Commands/ConnectorsFixReturned.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/ConnectorsFixReturned.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Connectors\Codes;
use App\Support\Connectors\Recorder;
use Illuminate\Console\Command;

/**
 * Part 158 (once): boxes whose newest status in the consolidator CMS is "Returned to warehouse" (sent when Release
 * took them off a trip) while they are loaded on a trip again (put back, reopened or a second trip).
 * The return is undone: not sent yet = cancelled; sent = the box goes back to its status before.
 * Prints box numbers and trips only.
 */
class ConnectorsFixReturned extends Command
{
    protected $signature = 'connectors:fix-returned {--dry : only list}';

    protected $description = 'Undo "Returned to warehouse" for boxes that are on a trip again (Part 158)';

    public function handle(): int
    {
        if (! Recorder::ready()) {
            $this->info('connectors not set up');

            return self::SUCCESS;
        }
        $ids = ConnectorEvent::query()->where('code', 'ds.return_to_warehouse')->whereNull('corrects')->whereNull('undone_by')
            ->whereIn('state', ['hold', 'trip', 'ready', 'busy', 'retry', 'sent', 'saved'])->distinct()->pluck('invoice_id')->filter();
        $todo = [];
        foreach ($ids as $invId) {
            $wrong = Recorder::wrongReturn((int) $invId);
            if (! $wrong) {
                continue; // a later status went: their newest is not the return
            }
            // on a trip again after the return: loaded, not delivered, on an open trip, added or loaded after it
            $row = Tripinvoice::query()->where('invoice_id', $invId)->where(fn ($q) => $q->where('is_loaded', true)->orWhere('is_loaded_hub', true))
                ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
                ->where('updated_at', '>=', $wrong->created_at->copy()->subMinutes(2))
                ->latest('id')->first();
            $trip = $row ? Deliverylog::query()->whereKey($row->deliveryloghub_id ?: $row->deliverylog_id)->where('is_active', true)->first() : null;
            if (! $trip) {
                continue; // really back in the warehouse: the return is right
            }
            $prev = ConnectorEvent::query()->where('connector_link_id', $wrong->connector_link_id)->where('invoice_id', $invId)
                ->where('id', '<', $wrong->id)->whereNull('corrects')->whereNull('undone_by')->whereIn('state', ['saved', 'sent'])->latest('id')->first();
            $todo[] = [$wrong, $trip, $prev];
            $this->line(sprintf('  box %s · trip %s · %s · will show: %s', $wrong->invoice, $trip->trip_number,
                $wrong->sent_at || $wrong->state === 'saved' ? 'sent' : 'not sent yet',
                $prev ? (Codes::ALL[$prev->code][0] ?? $prev->code).($prev->place ? ' · '.$prev->place : '') : 'its status now'));
        }
        $this->info('returned to warehouse but on a trip again: '.count($todo));
        if ($this->option('dry') || ! $todo) {
            return self::SUCCESS;
        }
        $n = 0;
        foreach ($todo as [$wrong, $trip]) {
            try {
                Recorder::undo($wrong, null, 'Trip '.$trip->trip_number.': the box is on the trip (Release took it off by mistake)');
                $n++;
            } catch (\Throwable $e) {
                report($e);
                $this->warn('  box '.$wrong->invoice.': '.class_basename($e));
            }
        }
        $this->info('fixed: '.$n);

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Console/Commands/ConnectorsSeaWaiting.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/ConnectorsSeaWaiting.php.ds-new' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Console\Commands;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use Illuminate\Console\Command;

/**
 * Part 157 (once): "Loaded for partner hub / In transit" statuses that wait for a trip that went by sea.
 * They are cancelled here (ours only): nothing is sent to or removed from the consolidators' CMS.
 */
class ConnectorsSeaWaiting extends Command
{
    protected $signature = 'connectors:sea-waiting {--dry : only count}';

    protected $description = 'Cancel In transit statuses that wait for a sea trip (Part 157)';

    public function handle(): int
    {
        if (! Recorder::ready()) {
            $this->info('connectors not set up');

            return self::SUCCESS;
        }
        $waiting = ConnectorEvent::query()->where('state', 'trip')->whereIn('code', ['ds.partner_out', 'ds.transfer_out'])
            ->where('source', 'like', 'load:%')->get(['id', 'source']);
        $rows = Tripinvoice::query()->whereIn('id', $waiting->map(fn ($e) => (int) substr($e->source, 5)))->get(['id', 'deliverylog_id', 'deliveryloghub_id'])->keyBy('id');
        $trips = [];
        $cancel = [];
        foreach ($waiting as $e) {
            $row = $rows[(int) substr($e->source, 5)] ?? null;
            $tripId = $row ? (int) ($row->deliveryloghub_id ?: $row->deliverylog_id) : 0;
            if (! $tripId) {
                continue;
            }
            $sea = $trips[$tripId] ??= (($t = Deliverylog::query()->find($tripId)) ? Hooks::isSeaTrip($t) : false);
            if ($sea) {
                $cancel[$tripId][] = $e->id;
            }
        }
        $n = collect($cancel)->flatten()->count();
        $this->info('waiting: '.$waiting->count().' · on sea trips: '.$n.' (trips: '.implode(', ', array_keys($cancel)).')');
        if ($this->option('dry') || ! $n) {
            return self::SUCCESS;
        }
        $done = ConnectorEvent::query()->whereKey(collect($cancel)->flatten()->all())->where('state', 'trip')
            ->update(['state' => 'cancelled', 'message' => 'Sea trip: the sea statuses tell the trip', 'updated_at' => now()]);
        $this->info('cancelled: '.$done);

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Connectors/Codes.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Codes.php.ds-new' <<'DISPATCH_FILE_END_2'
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
        // Part 110 (board 143): a box of the set stayed when the container was sealed (sent only when ticked)
        'ds.next_shipment' => ['Left behind · waiting for the next shipment', 'Sea shipment', null, 'now'],
        // Part 112 (board 144): the partner hub's own truck took the box at our warehouse (island per box)
        'ds.partner_pickup' => ['Picked up by partner hub', 'Partner hub', 'island', 'now'],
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
        // Part 121: the customer picks up at a warehouse or partner hub (no trip)
        'ds.ready_for_pickup' => ['Ready for customer pickup', 'Customer pickup', null, 'hold'],
        'ds.customer_pickup' => ['Delivered · picked up by the customer', 'Customer pickup', null, 'hold'],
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
        'ds.next_shipment' => 'Waiting for the next shipment',
        'ds.partner_pickup' => 'Picked up by partner hub for shipping',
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
        // Part 125 (board 157): customer pickup
        'ds.ready_for_pickup' => 'Ready for pickup',
        'ds.customer_pickup' => 'Picked up by customer',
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
        if ($kind === 'island') { // Part 159: forgotten as soon as a hub changes (Memo watches the writes)
            return \App\Support\Speed\Memo::get('logistichubs:islands', 1, fn () => static::islandPlaces());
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
            default => [],
        };
    }

    /**
     * Part 159: the islands boxes go to by sea. A "per box" hub sends boxes to Visayas and Mindanao (never "Per_Box");
     * a sea or pickup hub with no island set uses its suggested island.
     *
     * @return list<string>
     */
    public static function islandPlaces(): array
    {
        if (! Schema::hasColumn('logistichubs', 'island')) {
            return [];
        }
        $out = [];
        foreach (Logistichub::query()->get() as $hub) {
            $i = (string) $hub->island;
            if ($i === \App\Support\Shipping\Islands::PER_BOX) {
                array_push($out, 'visayas', 'mindanao');
            } elseif ($i !== '') {
                $out[] = $i;
            } elseif (\App\Support\Shipping\Islands::ready() && (\App\Support\Shipping\Islands::bySea($hub) || \App\Support\Shipping\Islands::pickup($hub))) {
                $out[] = \App\Support\Shipping\Islands::islandOf($hub);
            }
        }

        return collect($out)->map(fn ($i) => Str::title(strtolower(trim($i))))->filter()->unique()->sort()->values()->all();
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Connectors/Hooks.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Hooks.php.ds-new' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Connectors/Recorder.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Recorder.php.ds-new' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Connectors;

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use Carbon\CarbonInterface;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Puts a status in the Outbox (Part 47). Nothing here talks to a connector:
 * scans stay fast, and Sender sends the Outbox in the background.
 */
class Recorder
{
    /** @var array<string, int>|null location code => link id */
    protected static ?array $links = null;

    protected static ?int $linksApp = null;

    protected static ?bool $ready = null;

    protected static ?int $readyApp = null;

    /** The tables exist (checked once per app). */
    public static function ready(): bool
    {
        if (static::$readyApp !== spl_object_id(app())) {
            static::$readyApp = spl_object_id(app());
            static::$ready = null;
        }

        return static::$ready ??= Schema::hasTable('connector_events');
    }

    /** location code => link id, for paired connectors that are not off. @return array<string, int> */
    public static function links(): array
    {
        if (static::$linksApp !== spl_object_id(app())) {
            static::$linksApp = spl_object_id(app());
            static::$links = null;
        }
        if (! static::ready()) {
            return [];
        }

        return static::$links ??= Cache::remember('connectors.links', 300, fn () => ConnectorLink::query()
            ->join('consolidators', 'consolidators.id', '=', 'connector_links.consolidator_id')
            ->whereNotNull('connector_links.key_id')->where('connector_links.state', '!=', 'off')
            ->pluck('connector_links.id', 'consolidators.code')->map(fn ($v) => (int) $v)->all());
    }

    public static function forgetLinks(): void
    {
        Cache::forget('connectors.links');
        static::$links = null;
    }

    public static function linkIdFor(?string $locationCode): ?int
    {
        return blank($locationCode) ? null : (static::links()[(string) $locationCode] ?? null);
    }

    /**
     * Put one status in the Outbox.
     *
     * @param  array{at?: CarbonInterface|null, user?: User|int|null, trip?: string|null, location?: string|null,
     *               note?: string|null, source?: string|null, manual?: bool, reason?: string|null, corrects?: string|null,
     *               state?: string|null, send_now?: bool, link_id?: int|null}  $o
     */
    public static function record(Invoice $inv, string $code, ?string $place = null, array $o = []): ?ConnectorEvent
    {
        $linkId = $o['link_id'] ?? static::linkIdFor($inv->location_code);
        if (! $linkId || ! isset(Codes::ALL[$code])) {
            return null;
        }

        // The same thing twice (a page saved again): keep the one waiting.
        if (filled($o['source'] ?? null) && empty($o['corrects'])) {
            $same = ConnectorEvent::query()->where('connector_link_id', $linkId)->where('source', $o['source'])
                ->where('code', $code)->whereIn('state', ['hold', 'trip', 'ready'])->first();
            if ($same) {
                return $same;
            }
        }

        $user = $o['user'] ?? Auth::user();
        $user = is_int($user) ? User::find($user) : $user;
        $at = $o['at'] ?? now();
        $rules = Rules::all();

        $when = $o['state'] ?? Codes::when($code);
        $sendNow = ($o['send_now'] ?? false) || filled($o['corrects'] ?? null);
        [$state, $after] = match (true) {
            $sendNow, $when === 'ready' => ['ready', now()],
            $when === 'trip' => ['trip', null],
            $when === 'now', ! $rules['hold'] => ['ready', now()],
            default => ['hold', now()->addMinutes(Rules::HOLD_MINUTES)],
        };
        $first = filled($o['corrects'] ?? null) || str_starts_with($code, 'ds.delivered');

        $uid = (string) Str::ulid();
        $label = Codes::label($code, $place);
        $payload = array_filter([
            'id' => $uid,
            'code' => $code,
            'place' => $place,
            'label' => $label,
            'invoice' => (string) $inv->invoice,
            'location_code' => (string) $inv->location_code,
            'at' => $at->toIso8601String(),
            'by' => $user ? array_filter(['name' => Str::limit((string) $user->full_name, 100, ''), 'role' => static::role($user)]) : null,
            'location' => filled($o['location'] ?? $place) ? Str::upper(Str::limit((string) ($o['location'] ?? $place), 180, '')) : null,
            'trip' => $o['trip'] ?? null,
            'note' => filled($o['note'] ?? null) ? Str::limit((string) $o['note'], 500, '') : null,
            'corrects' => $o['corrects'] ?? null,
            'reason' => filled($o['reason'] ?? null) ? Str::limit((string) $o['reason'], 200, '') : null,
        ], fn ($v) => $v !== null && $v !== []);

        return ConnectorEvent::query()->create([
            'uid' => $uid,
            'connector_link_id' => $linkId,
            'invoice_id' => $inv->getKey(),
            'invoice' => (string) $inv->invoice,
            'code' => $code,
            'place' => $place,
            'label' => $label,
            'payload' => $payload,
            'state' => $state,
            'priority' => $first && $rules['prio'] ? 1 : 5,
            'send_after' => $after,
            'source' => $o['source'] ?? null,
            'corrects' => $o['corrects'] ?? null,
            'user_id' => $user?->getKey(),
            'manual' => (bool) ($o['manual'] ?? false),
            'happened_at' => $at,
        ]);
    }

    /** Role shown with the name: "driver", "office", … */
    public static function role(User $u): ?string
    {
        try {
            $r = $u->getRoleNames()->first();
        } catch (\Throwable) {
            $r = null;
        }

        return $r ? Str::limit(str_replace(['_', '-'], ' ', (string) $r), 50, '') : null;
    }

    /** Statuses of this source that have not gone yet are cancelled. Returns how many. */
    public static function cancelWaiting(string $source, ?array $codes = null): int
    {
        if (! static::ready() || ! static::links()) {
            return 0;
        }

        return ConnectorEvent::query()->where('source', $source)->whereIn('state', ['hold', 'trip', 'ready'])
            ->when($codes, fn ($q) => $q->whereIn('code', $codes))
            ->update(['state' => 'cancelled', 'message' => 'Cancelled before sending', 'updated_at' => now()]);
    }

    /**
     * Undo a status. Not sent yet: it is cancelled (their CMS never sees it).
     * Already sent: an undo event (the right status, with "corrects") goes first.
     */
    public static function undo(ConnectorEvent $wrong, ?User $by = null, ?string $reason = null): ?ConnectorEvent
    {
        if (in_array($wrong->state, ['hold', 'trip', 'ready', 'busy', 'retry'], true) && ! $wrong->sent_at) {
            $wrong->update(['state' => 'cancelled', 'message' => 'Undone before sending: never reached their CMS']);

            return null;
        }
        if (in_array($wrong->state, ['cancelled', 'refused', 'skipped'], true) || filled($wrong->undone_by)) {
            return null;
        }

        // The box goes back to the status before the wrong one.
        $prev = ConnectorEvent::query()->where('connector_link_id', $wrong->connector_link_id)->where('invoice_id', $wrong->invoice_id)
            ->where('id', '<', $wrong->id)->whereNull('corrects')->whereNull('undone_by')
            ->whereIn('state', ['saved', 'sent'])->latest('id')->first();
        $inv = $wrong->invoiceRow ?? Invoice::query()->where('invoice', $wrong->invoice)->first();
        if (! $inv) {
            return null;
        }
        $undo = static::record($inv, $prev->code ?? static::nowCode($inv, $wrong->code), $prev->place ?? null, [
            'user' => $by, 'reason' => $reason ?: 'Undone in Dispatch System', 'corrects' => $wrong->uid,
            'link_id' => $wrong->connector_link_id, 'trip' => $prev?->payload['trip'] ?? null,
            'location' => $prev?->payload['location'] ?? null, 'source' => 'undo:'.$wrong->id,
        ]);
        if ($undo) {
            $wrong->update(['undone_by' => $undo->uid]);
        }

        return $undo;
    }

    /**
     * Where the box is in Dispatch System now (for an undo when no earlier status
     * was sent), leaving out the status being undone.
     */
    public static function nowCode(Invoice $inv, ?string $wrong = null): string
    {
        $wrongDelivered = $wrong !== null && str_starts_with($wrong, 'ds.delivered');
        $row = Tripinvoice::query()->where('invoice_id', $inv->id)->latest('id')->first();
        $tries = \App\Models\DeliveryAttempt::query()->where('invoice_id', $inv->id)->count();
        if ($row && $row->is_delivered && ! $wrongDelivered) {
            return 'ds.delivered';
        }
        if ($row && ($row->is_loaded || $row->is_loaded_hub) && ! str_starts_with((string) $wrong, 'ds.load')) {
            return 'ds.load.'.min(3, $tries + 1);
        }
        if ($tries > 0 && ! str_starts_with((string) $wrong, 'ds.back_to_hub')) {
            return 'ds.back_to_hub.'.min(3, $tries + 1);
        }
        if ($inv->is_verified && $wrong !== 'ds.unloaded') {
            return 'ds.unloaded';
        }

        return 'ds.correction';
    }

    /**
     * Part 158: "Returned to warehouse" went when Release took the box off a trip; the trip was opened again or the
     * box put back (or it is on another trip now). Undo it when it is still their newest status: not sent yet = cancelled,
     * sent = the box goes back to its status before (the connector removes its own row).
     */
    public static function wrongReturn(int $invoiceId): ?ConnectorEvent
    {
        if (! static::ready() || ! static::links()) {
            return null;
        }
        $live = ['hold', 'trip', 'ready', 'busy', 'retry', 'sent', 'saved']; // going, or in their CMS
        $wrong = ConnectorEvent::query()->where('invoice_id', $invoiceId)->where('code', 'ds.return_to_warehouse')
            ->whereNull('corrects')->whereNull('undone_by')->whereIn('state', $live)->latest('id')->first();
        if (! $wrong) {
            return null;
        }
        $later = ConnectorEvent::query()->where('connector_link_id', $wrong->connector_link_id)->where('invoice_id', $invoiceId)
            ->where('id', '>', $wrong->id)->whereNull('corrects')->whereIn('state', $live)->exists();

        return $later ? null : $wrong; // a later status went (or goes): their newest is not the return
    }

    public static function undoWrongReturn(int $invoiceId, ?User $by, string $why): ?ConnectorEvent
    {
        $wrong = static::wrongReturn($invoiceId);

        return $wrong ? static::undo($wrong, $by, Str::limit($why, 200, '')) : null;
    }

    /** Undo the newest status of these codes for a box (Undo delivery, unscan). */
    public static function undoLatest(int $invoiceId, array $codes, ?User $by = null, ?string $reason = null): ?ConnectorEvent
    {
        if (! static::ready() || ! static::links()) {
            return null;
        }
        $wrong = ConnectorEvent::query()->where('invoice_id', $invoiceId)->whereIn('code', $codes)
            ->whereNull('corrects')->whereNull('undone_by')->whereNotIn('state', ['cancelled'])->latest('id')->first();

        return $wrong ? static::undo($wrong, $by, $reason) : null;
    }

    /**
     * Part 157: the trip became a sea shipment after its boxes were loaded. Nobody takes a sea trip, so its
     * "In transit / Loaded for partner hub" would wait forever (and go late, after "Arrived at port").
     * The sea statuses tell the trip: the ones still waiting are cancelled. Nothing is sent or removed in their CMS.
     */
    public static function seaTripWaiting(Deliverylog $trip): int
    {
        if (! static::ready()) {
            return 0;
        }
        $ids = Tripinvoice::query()->where(fn ($q) => $q->where('deliverylog_id', $trip->id)->orWhere('deliveryloghub_id', $trip->id))->pluck('id');
        $n = 0;
        foreach ($ids->chunk(500) as $chunk) {
            $n += ConnectorEvent::query()->whereIn('source', $chunk->map(fn ($id) => 'load:'.$id)->all())->where('state', 'trip')
                ->whereIn('code', ['ds.partner_out', 'ds.transfer_out'])
                ->update(['state' => 'cancelled', 'message' => 'Sea trip: the sea statuses tell the trip', 'updated_at' => now()]);
        }

        return $n;
    }

    /** The trip left (driver took it): its "Load on truck" statuses go now, dated when it left. */
    public static function tripLeft(Deliverylog $trip): int
    {
        if (! static::ready() || ! static::links()) {
            return 0;
        }
        $ids = Tripinvoice::query()->where(fn ($q) => $q->where('deliverylog_id', $trip->id)->orWhere('deliveryloghub_id', $trip->id))->pluck('id');
        $n = 0;
        // Part 100b: a sea trip sends no "In transit": the ones waiting for the trip are cancelled
        $sea = Hooks::isSeaTrip($trip);
        foreach ($ids->chunk(500) as $chunk) {
            $sources = $chunk->map(fn ($id) => 'load:'.$id)->all();
            foreach (ConnectorEvent::query()->whereIn('source', $sources)->where('state', 'trip')->get() as $ev) {
                if ($sea && in_array($ev->code, ['ds.partner_out', 'ds.transfer_out'], true)) {
                    $ev->update(['state' => 'cancelled', 'message' => 'Sea trip: the sea statuses tell the trip (Part 100b)']);

                    continue;
                }
                $at = $trip->taken_at ?? now();
                $ev->update(['state' => 'ready', 'send_after' => now(), 'happened_at' => $at,
                    'payload' => ['at' => $at->toIso8601String()] + $ev->payload]);
                $n++;
            }
        }

        return $n;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Connectors/StandardMap.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/StandardMap.php.ds-new' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Connectors;

use App\Models\AppSetting;
use App\Models\Connectors\ConnectorLink;
use App\Models\Connectors\ConnectorMapping;
use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Throwable;

/**
 * Part 101 (board 137): one standard mapping for every consolidator (sea, land, delivery).
 * Stored as  mapping key (code or code@place) => their status NAME. Each CMS numbers its statuses
 * differently, so it is applied by matching names. Applying changes only the mapping (the next
 * statuses); what was already sent is never touched. A consolidator may keep its own pick ("Own").
 */
class StandardMap
{
    public const KEY = 'connectors.standard';

    /** @return array<string, string> key => name */
    public static function all(): array
    {
        $v = AppSetting::get(static::KEY, []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        $v = collect($v)->map(fn ($n) => trim((string) $n))->filter()->all();
        // Part 159: islands added later (Mindanao of a per box hub) get our names; nothing named "Per_Box" is suggested
        foreach (static::ourNames() as $key => $name) {
            if (! isset($v[$key]) && (Codes::ALL[explode('@', $key)[0]][2] ?? null) === 'island') {
                $v[$key] = $name;
            }
        }

        return collect($v)->reject(fn ($n, $k) => str_ends_with((string) $k, '@per_box'))->all();
    }

    /** Part 101b: rows never shown to consolidators ("Don't send" at every consolidator). @return list<string> */
    public static function hidden(): array
    {
        $v = AppSetting::get(static::KEY.'.hidden', []);
        $v = is_string($v) ? (json_decode($v, true) ?: []) : (array) $v;

        return static::withIslandSiblings(array_values(array_unique(array_map('strval', $v))));
    }

    /**
     * Part 159: a sea status hidden for one island is hidden for every island (a new Mindanao row of a hidden
     * "Handed to shipping line" is hidden too, and never added to their CMS).
     *
     * @param  list<string>  $keys
     * @return list<string>
     */
    public static function withIslandSiblings(array $keys): array
    {
        $codes = collect($keys)->map(fn ($k) => explode('@', $k)[0])
            ->filter(fn ($c) => (Codes::ALL[$c][2] ?? null) === 'island')->unique();
        foreach ($codes as $code) {
            foreach (Codes::places('island') as $place) {
                $keys[] = Codes::key($code, $place);
            }
        }

        return array_values(array_unique($keys));
    }

    /** Part 159: island rows of this consolidator set to "Don't send" make the other islands' rows "Don't send" too. @return list<string> */
    public static function skippedFor(ConnectorLink $link): array
    {
        return static::withIslandSiblings($link->mappings()->where('skip', true)->pluck('key')->map(fn ($k) => (string) $k)->all());
    }

    /** @param array<string, string|null> $names  @param list<string>|null $hidden */
    public static function save(array $names, ?array $hidden = null): void
    {
        $known = collect(Codes::rows())->pluck('key')->all();
        $clean = collect($names)->only($known)->map(fn ($n) => trim((string) $n))->filter()->all();
        AppSetting::put(static::KEY, json_encode($clean, JSON_UNESCAPED_UNICODE));
        if ($hidden !== null) {
            AppSetting::put(static::KEY.'.hidden', json_encode(array_values(array_intersect(array_unique($hidden), $known))));
        }
    }

    /**
     * Part 101b: Dispatch System's names, written for the customer (board 137 list):
     * every "any" row, the island rows (Visayas / Mindanao), and "In transit to <place>" on the place rows
     * that already have an "arrived" name (so loaded and arrived are never the same status).
     *
     * @param  array<string, string>  $now
     * @return array<string, string>
     */
    public static function ourNames(array $now = []): array
    {
        $out = $now;
        foreach (Codes::rows() as $r) {
            [$code, $place, $key] = [$r['code'], $r['place'], $r['key']];
            if ($code === 'ds.correction') {
                continue;
            }
            if ($place === null) {
                $out[$key] = Codes::STANDARD[$code] ?? ($out[$key] ?? null);

                continue;
            }
            $kind = Codes::ALL[$code][2] ?? null;
            if ($kind === 'island') {
                $out[$key] = match ($code) {
                    'ds.to_port' => 'Handed to shipping line for '.$place,
                    'ds.sailing' => 'In transit by sea to '.$place,
                    'ds.arrived_port' => 'Arrived at '.$place.' port',
                    'ds.partner_pickup' => 'Picked up by partner hub for shipping to '.$place,
                    default => $out[$key] ?? null,
                };
            } elseif (in_array($code, ['ds.transfer_out', 'ds.partner_out'], true)) {
                $arrived = $code === 'ds.transfer_out' ? 'ds.transfer' : 'ds.partner_hub';
                if (isset($out[$key]) || isset($out[Codes::key($arrived, $place)])) {
                    $out[$key] = 'In transit to '.$place;
                }
            }
        }

        return collect($out)->filter()->map(fn ($n) => (string) $n)->all();
    }

    /** The standard from a consolidator whose mapping is already right. @return array<string, string> */
    public static function fromLink(ConnectorLink $link): array
    {
        return $link->mappings()->get()->filter(fn ($m) => ! $m->skip && $m->status_name)
            ->mapWithKeys(fn ($m) => [$m->key => (string) $m->status_name])->all();
    }

    /** Their active statuses (Philippines list), by lower-case name. */
    public static function theirs(ConnectorLink $link): Collection
    {
        $s = $link->statuses ?? [];
        $ph = $s['ph_branch_id'] ?? null;

        return collect($s['list'] ?? [])
            ->filter(fn ($x) => ($x['active'] ?? true) && ($ph === null || ($x['branch_id'] ?? null) === null || (int) $x['branch_id'] === (int) $ph))
            ->keyBy(fn ($x) => static::norm((string) $x['name']));
    }

    public static function norm(string $name): string
    {
        return mb_strtolower(preg_replace('/\s+/', ' ', trim($name)));
    }

    /** Is this row of a consolidator the standard one? */
    public static function follows(?string $theirName, string $key, ?array $std = null): bool
    {
        $std ??= static::all();

        return isset($std[$key]) && $theirName !== null && static::norm($theirName) === static::norm($std[$key]);
    }

    /** The consolidators to apply to: paired connectors. */
    public static function links(): Collection
    {
        return ConnectorLink::query()->with('consolidator')->get()->filter(fn ($l) => $l->isPaired())->values();
    }

    /**
     * What applying would do for one consolidator.
     *
     * @return array{match: list<string>, set: list<string>, add: list<string>, different: list<array{key: string, now: string, std: string}>}
     */
    public static function plan(ConnectorLink $link, ?array $std = null): array
    {
        $std ??= static::all();
        $theirs = static::theirs($link);
        $now = $link->mappings()->get()->keyBy('key');
        $out = ['match' => [], 'set' => [], 'add' => [], 'different' => []];
        // Part 101b: hidden rows become "Don't send" (Part 159: and the other islands of a row they do not send)
        $hidden = array_values(array_unique(array_merge(static::hidden(), static::skippedFor($link))));
        foreach ($hidden as $key) {
            $m = $now->get($key);
            if ($m && $m->skip) {
                $out['match'][] = $key;
            } elseif ($m && $m->status_name) {
                $out['different'][] = ['key' => $key, 'now' => (string) $m->status_name, 'std' => '🚫 Not sent'];
            } else {
                $out['set'][] = $key;
            }
        }
        $std = array_diff_key($std, array_flip($hidden));
        foreach ($std as $key => $name) {
            $m = $now->get($key);
            $cur = $m && ! $m->skip ? $m->status_name : null;
            if ($cur !== null && static::norm($cur) === static::norm($name)) {
                $out['match'][] = $key;
            } elseif ($cur !== null || ($m && $m->skip)) {
                $out['different'][] = ['key' => $key, 'now' => $m->skip ? '(not sent)' : (string) $cur, 'std' => $name,
                    'new' => ! $theirs->has(static::norm($name))]; // Part 101d: Use standard will add this name
            } elseif ($theirs->has(static::norm($name))) {
                $out['set'][] = $key;
            } else {
                $out['add'][] = $key;
            }
        }

        return $out;
    }

    /** "3 of 4" for a standard name: how many consolidators have that status in their CMS. */
    public static function usage(string $name, ?Collection $links = null): array
    {
        $links ??= static::links();
        $has = $links->filter(fn ($l) => static::theirs($l)->has(static::norm($name)))->count();

        return [$has, $links->count()];
    }

    /**
     * Apply to one consolidator: map the rows that match by name, the different rows you chose,
     * and (if asked) add the missing names to their CMS first. Returns what was done.
     *
     * @param  list<string>  $replace  keys of "different" rows to replace with the standard
     * @return array{mapped: int, added: int, missing: int, pushed: bool, error: ?string}
     */
    public static function apply(ConnectorLink $link, array $replace = [], bool $addMissing = false, ?User $by = null, ?array $std = null): array
    {
        $std ??= static::all();
        $plan = static::plan($link, $std);
        $added = 0;
        $error = null;
        $got = []; // Part 101c: the ids from their answer (like "＋ Add our standard statuses"), by lower-case name
        // Part 101d: also the names of the ⚠ rows you chose "Use standard" for, when their CMS does not have them yet
        $theirsNow = static::theirs($link);
        $hiddenNow = array_values(array_unique(array_merge(static::hidden(), static::skippedFor($link)))); // Part 159
        $toAdd = collect($plan['add'])->merge(array_values(array_intersect($replace, array_column($plan['different'], 'key'))))
            ->reject(fn ($k) => in_array($k, $hiddenNow, true) || ! isset($std[$k]) || $theirsNow->has(static::norm($std[$k])))
            ->unique()->values()->all();
        if ($addMissing && $toAdd) {
            if (! $link->isPush()) {
                $error = 'Pull mode: missing names cannot be added from here; add them in their CMS.';
            } else {
                // the connector takes the status code as key (no place), one row per name
                $names = collect($toAdd)->map(fn ($k) => ['name' => $std[$k], 'key' => explode('@', $k)[0]])->unique('name')->values()->all();
                try {
                    $res = (new Client($link))->send('POST', '/api/v1/statuses', [
                        'statuses' => $names, 'by' => array_filter(['name' => $by?->full_name, 'role' => $by ? Recorder::role($by) : null]),
                    ]);
                    foreach ($res['statuses'] ?? [] as $x) {
                        if (! isset($x['id'], $x['name']) || ($x['result'] ?? '') === 'exists_off') {
                            continue; // turned off in their CMS: not used
                        }
                        $got[static::norm((string) $x['name'])] = ['id' => (int) $x['id'], 'name' => (string) $x['name'], 'active' => true];
                        $added += ($x['result'] ?? '') === 'added' ? 1 : 0;
                    }
                } catch (ConnectorError $e) {
                    $error = match ((int) $e->getCode()) {
                        404 => 'Their connector is older than 2.6 and cannot add statuses: update it first.',
                        403 => 'Their connector may not add statuses yet: their IT runs the grant once (Status mapping › Add our standard statuses shows it).',
                        default => 'Could not add the missing names: '.$e->getMessage(),
                    };
                } catch (Throwable $e) {
                    $error = 'Could not add the missing names: '.$e->getMessage();
                }
                try {
                    Sender::refreshStatuses($link);
                    $link->refresh();
                } catch (Throwable) {
                    // the ids from the answer are enough
                }
            }
        }
        $theirs = static::theirs($link)->union($got);
        $keys = array_merge($plan['set'], $plan['add'], array_values(array_intersect($replace, array_column($plan['different'], 'key'))));
        $mapped = 0;
        $missing = 0;
        $hidden = $hiddenNow; // Part 159: with the islands of rows this consolidator does not send
        DB::transaction(function () use ($link, $keys, $std, $theirs, $hidden, &$mapped, &$missing) {
            foreach ($keys as $key) {
                if (in_array($key, $hidden, true)) { // Part 101b: never shown to this consolidator
                    ConnectorMapping::query()->updateOrCreate(['connector_link_id' => $link->id, 'key' => $key],
                        ['trackstatus_id' => null, 'status_name' => null, 'skip' => true]);
                    $mapped++;

                    continue;
                }
                $t = $theirs->get(static::norm($std[$key]));
                if (! $t) {
                    $missing++;

                    continue; // not in their CMS (not added): the row stays as it is
                }
                ConnectorMapping::query()->updateOrCreate(['connector_link_id' => $link->id, 'key' => $key],
                    ['trackstatus_id' => (int) $t['id'], 'status_name' => (string) $t['name'], 'skip' => false]);
                $mapped++;
            }
        });
        $pushed = false;
        if ($mapped && $link->isPush()) {
            try {
                Sender::pushMapping($link);
                $pushed = true;
            } catch (Throwable $e) {
                $error = trim(($error ? $error.' ' : '').'Saved here, but their connector did not take it: '.$e->getMessage());
            }
        }

        return ['mapped' => $mapped, 'added' => $added, 'missing' => $missing, 'pushed' => $pushed, 'error' => $error];
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Support/Trips/CloseCheck.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/CloseCheck.php.ds-new' <<'DISPATCH_FILE_END_6'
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
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/Trips/Reopen.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/Reopen.php.ds-new' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Transfers\MarkLoaded;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 139 (board 166): open a closed delivery trip again (office only), when boxes on it are not delivered.
 * The boxes stay as they are. The truck goes back on the trip when no other open trip uses it; otherwise the trip
 * opens with no truck (Change truck). Saved in Activity with the reason.
 */
class Reopen
{
    public static function can(?User $u, Deliverylog $t): bool
    {
        return MarkLoaded::isOffice($u) && ! $t->is_active && static::notDelivered($t) > 0;
    }

    public static function notDelivered(Deliverylog $t): int
    {
        return Tripinvoice::where('deliverylog_id', $t->id)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->count();
    }

    /** The open trip using the truck now, if any. */
    public static function truckBusyOn(Deliverylog $t): ?Deliverylog
    {
        return $t->truck_id ? Deliverylog::where('truck_id', $t->truck_id)->where('is_active', true)->whereKeyNot($t->id)->latest('id')->first() : null;
    }

    /** How it was closed: "Dec 24, 10:33 AM by Ana · no Release truck" (from the trip and Activity). */
    public static function closedText(Deliverylog $t): string
    {
        $at = Schema::hasColumn('deliverylogs', 'closed_at') ? $t->closed_at : null;
        $reason = Schema::hasColumn('deliverylogs', 'release_reason') ? $t->release_reason : null;
        $log = Schema::hasTable('activity_logs') ? DB::table('activity_logs')->where('trip_id', $t->id)->where('changes', 'like', '%"Open"%')->latest('id')->first() : null;
        $when = $at ?: $log?->created_at;
        $who = $log?->user_name ?: ($log?->user_id ? User::whereKey($log->user_id)->value('first_name') : null);

        return trim(($when ? 'Closed '.\Illuminate\Support\Carbon::parse($when)->format('M j, g:i A') : 'Closed').($who ? ' by '.$who : '')
            .' · '.($reason ? 'Release truck ('.(\App\Support\TripFlow::RELEASE_REASONS[$reason] ?? $reason).')' : 'no Release truck'));
    }

    public static function run(Deliverylog $t, string $why, ?User $by): string
    {
        $busy = static::truckBusyOn($t);
        DB::transaction(function () use ($t, $busy) {
            $set = ['is_active' => true];
            if (Schema::hasColumn('deliverylogs', 'closed_at')) {
                $set['closed_at'] = null;
            }
            if (Schema::hasColumn('deliverylogs', 'release_reason')) {
                $set['release_reason'] = null;
            }
            if ($t->truck_id && ! $busy) {
                $set['is_current'] = true;
                $t->truck?->update(['is_assigned' => true]);
            } elseif ($busy) {
                $set['truck_id'] = null;
                $set['is_current'] = false;
            }
            $t->update($set);
        });
        // Part 158: boxes still on the trip had "Returned to warehouse" sent when it closed: undo it in their CMS
        foreach (\App\Models\Tripinvoice::query()->where(fn ($q) => $q->where('deliverylog_id', $t->id)->orWhere('deliveryloghub_id', $t->id))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->pluck('invoice_id')->unique() as $invId) {
            CloseCheck::undoReturn((int) $invId, $by, 'Trip '.$t->trip_number.' opened again: the box is on the trip');
        }
        Activity::write(['kind' => 'trip', 'action' => 'reopened', 'subject_type' => 'deliverylog', 'subject_id' => $t->id,
            'hub_id' => $t->logistichub_id, 'trip_id' => $t->id, 'label' => 'Trip '.$t->trip_number.' opened again', 'note' => mb_substr($why, 0, 250)], $by?->id);

        return $busy ? 'Opened with no truck: the truck is on trip '.$busy->trip_number.'. Pick a truck with Change truck.' : 'Opened again'.($t->truck_id ? ' with its truck.' : '.');
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/pages/consolidator-tracking.blade.php
mkdir -p 'resources/views/filament/pages'
cat > 'resources/views/filament/pages/consolidator-tracking.blade.php.ds-new' <<'DISPATCH_FILE_END_8'
@php
    $pill = 'w-fit rounded-full px-2.5 py-0.5 text-[11.5px] font-extrabold';
    $stCls = fn ($s) => match ($s) {
        'saved' => 'bg-[#17895e]/12 text-[#17895e]', 'hold', 'trip', 'ready' => 'bg-[#e8f1fb] text-[#2f6fb0]',
        'skipped', 'cancelled', 'undone' => 'bg-slate-100 text-slate-500', 'needs_mapping', 'refused' => 'bg-[#d64236]/12 text-[#d64236]',
        default => 'bg-[#fff6d6] text-[#8a6400]',
    };
    $stT = fn ($s) => ['saved' => 'Saved', 'hold' => 'In 10-min hold', 'trip' => 'Waits for the trip', 'ready' => 'Ready', 'skipped' => 'Skipped', 'cancelled' => 'Cancelled',
        'undone' => 'Undone', 'needs_mapping' => 'Needs mapping', 'refused' => 'Refused', 'not_found' => 'Waiting · not in their CMS', 'sent' => 'Sent',
        'failed' => 'Will retry', 'retry' => 'Will retry', 'busy' => 'Will retry'][$s] ?? $s;
@endphp
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="flex flex-wrap items-end gap-3">
        <form wire:submit="findBox" class="flex gap-2">
            <label class="flex flex-col gap-1"><b class="text-[13px]">A box</b>
                <input type="text" wire:model="box" placeholder="0110457" aria-label="Box number" class="h-11 w-52 rounded-xl border-0 bg-white px-3.5 font-mono text-[15px] ring-1 ring-slate-200 dark:bg-white/5"></label>
            <x-filament::button type="submit" class="self-end">Show</x-filament::button>
        </form>
        <form wire:submit="findContainer" class="flex gap-2">
            <label class="flex flex-col gap-1"><b class="text-[13px]">A container (every box)</b>
                <input type="text" wire:model="container" placeholder="MSKU 482 7716" aria-label="Container number" class="h-11 w-56 rounded-xl border-0 bg-white px-3.5 font-mono text-[15px] ring-1 ring-slate-200 dark:bg-white/5"></label>
            <x-filament::button type="submit" color="gray" class="self-end">Show</x-filament::button>
        </form>
    </div>
    @if ($notice)<span class="rounded-lg bg-[#fff6d6] px-3 py-2 text-[13px] text-[#8a6400]">{{ $notice }}</span>@endif

    @if ($theirs)
        @php($last = collect($theirs['rows'])->first())
        <div class="flex flex-col gap-4 rounded-2xl bg-white p-6 shadow-[0_30px_60px_-34px_rgb(14_36_51/.45)] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <span class="flex flex-wrap items-center gap-3">
                <span class="grid size-11 place-items-center rounded-xl bg-[#0e2433] text-[14px] font-black text-white">{{ $theirs['code'] }}</span>
                <span class="flex flex-1 flex-col"><b class="text-[18px]">Box {{ $theirs['box'] }} · {{ $theirs['consolidator'] }}</b><small class="text-[12.5px] text-slate-500">{{ $theirs['receiver'] }}{{ $last ? ' · their newest: '.$last['status'].' ('.$last['date'].')' : '' }}</small></span>
                @if ($theirs['ok'] && $theirs['found'])
                    <span class="{{ $pill }} bg-[#17895e]/12 text-[#17895e]">In their CMS · {{ count($theirs['rows']) }} rows</span>
                @elseif ($theirs['ok'])
                    <span class="{{ $pill }} bg-[#fff6d6] text-[#8a6400]">Not in their CMS</span>
                @endif
            </span>
            @if ($theirs['offline'])
                <span class="rounded-xl bg-[#fff6d6] px-4 py-3 text-[13.5px] text-[#8a6400] ring-1 ring-[#f6be00]/40">Their connector is not answering ({{ $theirs['message'] }}). {{ $theirs['read_at'] ? 'Showing what it said last time, at '.$theirs['read_at'].'.' : '' }} Our statuses still wait safely in the Outbox.</span>
            @elseif (! $theirs['ok'])
                <span class="rounded-xl bg-[#f6f8fa] px-4 py-3 text-[13.5px] text-slate-600 ring-1 ring-slate-200">{{ $theirs['message'] }}</span>
            @endif
            <div class="grid gap-5 lg:grid-cols-2">
                <div class="flex flex-col gap-2">
                    <span class="flex items-center justify-between"><b class="text-[14.5px]">Their tracking ({{ $theirs['consolidator'] }} CMS)</b>
                        <small class="text-[12px] text-slate-500">{{ $theirs['read_at'] ? 'read '.$theirs['read_at'].' · ' : '' }}<button type="button" wire:click="refresh" class="font-bold text-[#0e2433] dark:text-white">↻ Refresh</button></small></span>
                    @forelse ($theirs['rows'] as $r)
                        <div @class(['flex flex-col gap-0.5 rounded-xl px-4 py-2.5 ring-1', 'bg-[#e8f1fb]/60 ring-[#2f6fb0]/20' => ($r['by'] ?? '') === 'dispatch', 'bg-white ring-slate-200 dark:bg-white/5' => ($r['by'] ?? '') !== 'dispatch', 'opacity-70' => $r['abroad'] ?? false])>
                            <span class="flex items-center justify-between gap-3"><b class="text-[14px]">{{ $r['status'] ?? '#'.$r['status_id'] }}</b><small class="text-[12px] text-slate-500">{{ $r['date'] }}</small></span>
                            <small class="text-[12.5px] text-slate-600">{{ $r['by_name'] ?? (($r['by'] ?? '') === 'dispatch' ? 'Dispatch System' : 'their staff') }}{{ filled($r['location'] ?? null) ? ' · '.$r['location'] : '' }}{{ ($r['abroad'] ?? false) ? ' · abroad' : '' }}</small>
                            @if (filled($r['remarks'] ?? null))<small class="text-[12px] italic text-slate-500">"{{ $r['remarks'] }}"</small>@endif
                        </div>
                    @empty
                        <p class="rounded-xl bg-[#f6f8fa] px-4 py-4 text-[13px] text-slate-500 dark:bg-white/5">Nothing to show.</p>
                    @endforelse
                </div>
                <div class="flex flex-col gap-2">
                    <b class="text-[14.5px]">Ours (Dispatch System)</b>
                    @forelse ($theirs['ours'] as $o)
                        <div class="flex flex-col gap-0.5 rounded-xl bg-[#f6f8fa] px-4 py-2.5 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
                            <span class="flex items-center justify-between gap-3"><b class="text-[14px]">{{ $o['t'] }}</b><small class="text-[12px] text-slate-500">{{ $o['at'] }}</small></span>
                            <small class="text-[12.5px] text-slate-600">{{ $o['who'] ?: '—' }}</small>
                            <span class="flex flex-wrap items-center gap-2"><span class="{{ $pill }} {{ $stCls($o['state']) }}">{{ $o['state'] === 'cancelled' && str_starts_with((string) $o['msg'], 'Sea trip') ? 'Not sent · sea trip' : $stT($o['state']) }}</span><small class="text-[11.5px] text-slate-500">{{ $o['msg'] ?: ($o['row'] ? 'row '.$o['row'] : '') }}</small></span>
                            {{-- Part 109 (board 142): Change status… on a row we saved --}}
                            @if (! empty($o['fix']))
                                @if ($fixing === $o['id'])
                                    @php($opts = \App\Support\Connectors\FixStatus::options(\App\Models\Connectors\ConnectorEvent::find($o['id'])))
                                    @php($others = \App\Support\Connectors\FixStatus::others(\App\Models\Connectors\ConnectorEvent::find($o['id']))->count())
                                    <div class="mt-2 flex flex-col gap-2 rounded-xl bg-white p-3 ring-1 ring-slate-200 dark:bg-white/5" wire:key="fix-{{ $o['id'] }}">
                                        <b class="text-[13.5px]">Change their status for box {{ $theirs['box'] }}</b>
                                        <label class="flex flex-col gap-1 text-[12px] text-slate-500">Right status (their list)
                                            <select wire:model="fixKey" class="rounded-lg border-slate-300 text-[13.5px] text-slate-900 dark:bg-white/5 dark:text-white">
                                                <option value="">Pick one…</option>
                                                @foreach ($opts as $op)<option value="{{ $op['key'] }}">{{ $op['name'] }}</option>@endforeach
                                            </select></label>
                                        <label class="flex flex-col gap-1 text-[12px] text-slate-500">Why (required)
                                            <input type="text" wire:model="fixWhy" maxlength="150" placeholder="e.g. Cebu box, not Mindanao" class="rounded-lg border-slate-300 text-[13.5px] text-slate-900 dark:bg-white/5 dark:text-white"></label>
                                        @if ($others)
                                            <label class="flex items-center gap-2 text-[13px]"><input type="checkbox" wire:model="fixAll" class="rounded">Fix the same status for the other <b>{{ $others }} {{ Str::plural('box', $others) }}</b> sent with it</label>
                                        @endif
                                        <small class="text-[11.5px] text-slate-500">Our wrong row is removed and the right one added, through the connector. Rows they added themselves are never touched.</small>
                                        <span class="flex justify-end gap-2">
                                            <button type="button" wire:click="openFix(null)" class="rounded-lg px-3 py-1.5 text-[13px] font-bold ring-1 ring-slate-300">Cancel</button>
                                            <button type="button" wire:click="sendFix" wire:loading.attr="disabled" class="rounded-lg bg-[#0e2433] px-3 py-1.5 text-[13px] font-bold text-white">Send correction</button>
                                        </span>
                                    </div>
                                @else
                                    <button type="button" wire:click="openFix({{ $o['id'] }})" class="self-end rounded-lg bg-white px-3 py-1 text-[12.5px] font-bold ring-1 ring-slate-300 dark:bg-white/5">Change status…</button>
                                @endif
                            @endif
                        </div>
                    @empty
                        <p class="rounded-xl bg-[#f6f8fa] px-4 py-4 text-[13px] text-slate-500 dark:bg-white/5">Nothing sent from Dispatch System for this box yet.</p>
                    @endforelse
                </div>
            </div>
            <small class="text-[12.5px] text-slate-500">Read only. Only statuses, dates, places, remarks and who updated (their switch "Share staff names" can hide the names). Blue rows were added by Dispatch System.</small>
        </div>
    @endif

    @if ($cont)
        <div class="flex flex-col gap-3 rounded-2xl bg-white p-6 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10">
            <span class="flex flex-wrap items-center gap-3"><b class="flex-1 text-[16px]">{{ $cont['no'] }} · {{ number_format($cont['total']) }} boxes · their newest status</b><small class="text-[12px] text-slate-500">asked {{ number_format($cont['total']) }} at once · {{ $cont['took'] }} s</small></span>
            @if ($cont['message'])<span class="rounded-lg bg-[#fff6d6] px-3 py-2 text-[13px] text-[#8a6400]">{{ $cont['message'] }}</span>@endif
            @foreach ($cont['groups'] as $i => $g)
                @php($k = $g['kind'].'|'.$g['t'])
                @php($w = (int) (round($g['n'] / max(1, $cont['total']) * 20) * 5))
                <div wire:key="grp-{{ $i }}" @class(['flex flex-col gap-1.5 rounded-xl px-4 py-2.5 ring-1', 'ring-2 ring-[#0e2433]' => $open === $k, 'ring-slate-200 dark:ring-white/10' => $open !== $k])>
                    <button type="button" wire:click="openGroup(@js($k))" class="flex flex-col gap-1.5 text-left" aria-expanded="{{ $open === $k ? 'true' : 'false' }}">
                        <span class="flex w-full items-center justify-between gap-3"><b class="text-[13.5px]">{{ $g['t'] }}</b><b class="text-[14px]">{{ number_format($g['n']) }}</b></span>
                        {{-- w-[0%] w-[5%] w-[10%] w-[15%] w-[20%] w-[25%] w-[30%] w-[35%] w-[40%] w-[45%] w-[50%] w-[55%] w-[60%] w-[65%] w-[70%] w-[75%] w-[80%] w-[85%] w-[90%] w-[95%] w-[100%] --}}
                        <span class="h-2 w-full overflow-hidden rounded-full bg-slate-100 dark:bg-white/10"><span class="block h-full rounded-full w-[{{ max(5, $w) }}%] {{ match ($g['kind']) { 'status' => 'bg-[#17895e]', 'mismatch' => 'bg-[#d64236]', 'missing' => 'bg-[#e0a100]', default => 'bg-slate-400' } }}"></span></span>
                    </button>
                    @if ($open === $k)
                        <span class="flex flex-wrap gap-1.5 pt-1">
                            @foreach (array_slice($g['boxes'], 0, 200) as $b)
                                <button type="button" wire:click="showBox(@js($b))" class="rounded-md bg-[#f6f8fa] px-2 py-0.5 font-mono text-[12.5px] ring-1 ring-slate-200 hover:bg-[#e8f1fb] dark:bg-white/5">{{ $b }}</button>
                            @endforeach
                            @if (count($g['boxes']) > 200)<small class="text-[12px] text-slate-500">… and {{ count($g['boxes']) - 200 }} more</small>@endif
                        </span>
                    @endif
                </div>
            @endforeach
            <small class="text-[12.5px] text-slate-500">Click a group to see its boxes, and a box to open it. "Their staff changed it after us": their newest row was typed by their staff after the last status we saved.</small>
        </div>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- tests/Feature/IslandStatusesPart159Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/IslandStatusesPart159Test.php.ds-new' <<'DISPATCH_FILE_END_9'
<?php

use App\Models\Logistichub;
use App\Support\Connectors\Codes;
use App\Support\Connectors\StandardMap;
use App\Support\Shipping\Islands;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 159: a per box hub gives Visayas and Mindanao statuses (never "Per_Box"); hidden sea statuses stay hidden. */
it('lists Visayas and Mindanao for a per box hub, never Per_Box', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no island column');
    }
    $this->seed(DemoSeeder::class);
    $hub = Logistichub::firstOrFail()->replicate();
    $hub->fill(['hub_name' => 'Per Box Partner', 'hub_code' => 'PBP', 'is_company' => true, 'island' => Islands::PER_BOX])->save();

    expect(Codes::islandPlaces())->toContain('Visayas')->toContain('Mindanao')->not->toContain('Per_Box')->not->toContain('Per Box');
    expect(StandardMap::ourNames())->toMatchArray([
        'ds.sailing@mindanao' => 'In transit by sea to Mindanao',
        'ds.arrived_port@mindanao' => 'Arrived at Mindanao port',
    ]);
});

it('keeps a hidden sea status hidden on every island', function () {
    $keys = StandardMap::withIslandSiblings(['ds.to_port@visayas', 'ds.unloaded']);
    expect($keys)->toContain('ds.to_port@visayas')->toContain('ds.unloaded');
    foreach (Codes::places('island') as $p) {
        expect($keys)->toContain(Codes::key('ds.to_port', $p));
    }
});
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- tests/Feature/ReturnUndoPart158Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ReturnUndoPart158Test.php.ds-new' <<'DISPATCH_FILE_END_10'
<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use App\Support\Trips\CloseCheck;
use App\Support\Trips\Reopen;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;

uses(RefreshDatabase::class);

/** Part 158: "Returned to warehouse" from a Release is undone when the box is on the trip again. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    Hooks::returned($this->inv->id, 'warehouse', 'Cavite');
    $this->ret = ConnectorEvent::where('code', 'ds.return_to_warehouse')->sole();
});

it('cancels a return that was not sent yet when the box goes back on the trip', function () {
    expect($this->ret->state)->toBe('hold');
    CloseCheck::undoReturn($this->inv->id, $this->admin, 'put back');
    expect($this->ret->fresh()->state)->toBe('cancelled');
});

it('sends the status before when the return already reached their CMS', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now()])->save();
    CloseCheck::undoReturn($this->inv->id, $this->admin, 'put back');
    $fix = ConnectorEvent::where('corrects', $this->ret->uid)->sole();
    expect($this->ret->fresh()->undone_by)->toBe($fix->uid);
});

it('leaves the return when a later status went, and undoes it when the trip is opened again', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now()])->save();
    $later = $this->ret->replicate()->fill(['uid' => 'later-1', 'code' => 'ds.unloaded', 'state' => 'saved']);
    $later->save();
    expect(Recorder::wrongReturn($this->inv->id))->toBeNull();
    $later->delete();

    $this->trip->forceFill(['is_active' => false])->save();
    $this->box->forceFill(['is_delivered' => false])->save();
    Reopen::run($this->trip->fresh(), 'by mistake', $this->admin);
    expect($this->ret->fresh()->undone_by)->not->toBeNull();
});

it('lists then fixes boxes returned but on a trip again', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now(), 'created_at' => now()->subHour()])->save();
    $this->trip->forceFill(['is_active' => true])->save();
    $this->box->forceFill(['is_loaded' => true, 'is_delivered' => false, 'updated_at' => now()])->save();

    Artisan::call('connectors:fix-returned', ['--dry' => true]);
    expect(Artisan::output())->toContain('on a trip again: 1')->toContain('box '.$this->inv->invoice)
        ->and($this->ret->fresh()->undone_by)->toBeNull();
    Artisan::call('connectors:fix-returned');
    expect(Artisan::output())->toContain('fixed: 1')->and($this->ret->fresh()->undone_by)->not->toBeNull();
});
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- tests/Feature/SeaWaitingPart157Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SeaWaitingPart157Test.php.ds-new' <<'DISPATCH_FILE_END_11'
<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Connectors\Recorder;
use Illuminate\Support\Facades\Artisan;
use App\Support\Shipping\Islands;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 157: loaded, then the trip became a sea trip and nobody takes it: the waiting In transit is cancelled. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    $this->hub = Logistichub::findOrFail($this->trip->logistichub_id)->replicate();
    $this->hub->fill(['hub_name' => 'Cebu Partner', 'hub_code' => 'CEP', 'is_company' => true])->save();
    $this->trip->forceFill(['assigned_to' => $this->hub->id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();
});


it('cancels the waiting In transit when the trip turns into a sea shipment', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no by_sea column');
    }
    $this->hub->forceFill(['by_sea' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    $e = ConnectorEvent::where('code', 'ds.partner_out')->sole();
    expect($e->state)->toBe('trip');

    expect(Recorder::seaTripWaiting($this->trip->fresh()))->toBe(1)
        ->and($e->fresh()->state)->toBe('cancelled')
        ->and($e->fresh()->sent_at)->toBeNull();
});

it('cleans up the ones already stuck on sea trips, and leaves road trips waiting', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no by_sea column');
    }
    $this->hub->forceFill(['by_sea' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    $e = ConnectorEvent::where('code', 'ds.partner_out')->sole();

    Artisan::call('connectors:sea-waiting');
    expect($e->fresh()->state)->toBe('trip'); // by road: still waits for the trip to leave

    $this->hub->forceFill(['by_sea' => true])->save();
    Artisan::call('connectors:sea-waiting', ['--dry' => true]);
    expect(Artisan::output())->toContain('on sea trips: 1')->and($e->fresh()->state)->toBe('trip');
    Artisan::call('connectors:sea-waiting');
    expect(Artisan::output())->toContain('cancelled: 1')->and($e->fresh()->state)->toBe('cancelled');
});
DISPATCH_FILE_END_11

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Console/Commands/ConnectorsFixReturned.php.ds-new' 'app/Console/Commands/ConnectorsFixReturned.php'
mv -f 'app/Console/Commands/ConnectorsSeaWaiting.php.ds-new' 'app/Console/Commands/ConnectorsSeaWaiting.php'
mv -f 'app/Support/Connectors/Codes.php.ds-new' 'app/Support/Connectors/Codes.php'
mv -f 'app/Support/Connectors/Hooks.php.ds-new' 'app/Support/Connectors/Hooks.php'
mv -f 'app/Support/Connectors/Recorder.php.ds-new' 'app/Support/Connectors/Recorder.php'
mv -f 'app/Support/Connectors/StandardMap.php.ds-new' 'app/Support/Connectors/StandardMap.php'
mv -f 'app/Support/Trips/CloseCheck.php.ds-new' 'app/Support/Trips/CloseCheck.php'
mv -f 'app/Support/Trips/Reopen.php.ds-new' 'app/Support/Trips/Reopen.php'
mv -f 'resources/views/filament/pages/consolidator-tracking.blade.php.ds-new' 'resources/views/filament/pages/consolidator-tracking.blade.php'
mv -f 'tests/Feature/IslandStatusesPart159Test.php.ds-new' 'tests/Feature/IslandStatusesPart159Test.php'
mv -f 'tests/Feature/ReturnUndoPart158Test.php.ds-new' 'tests/Feature/ReturnUndoPart158Test.php'
mv -f 'tests/Feature/SeaWaitingPart157Test.php.ds-new' 'tests/Feature/SeaWaitingPart157Test.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ReturnUndoPart158|IslandStatusesPart159|SeaWaitingPart157|SeaNoInTransitPart100b|ConnectorStandard|StandardMap|Reopen|InTransitPart77" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo "▶ Part 157: In transit stuck on sea trips"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; else
  php artisan connectors:sea-waiting | sed 's/^/  /'
fi
echo "▶ Part 158: Returned to warehouse, but on a trip again"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; else
  echo "  -- list --"; php artisan connectors:fix-returned --dry
  echo "  -- fixing --"; php artisan connectors:fix-returned | tail -3
fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
