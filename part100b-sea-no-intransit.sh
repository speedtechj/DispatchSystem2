#!/usr/bin/env bash
#
# Dispatch System — Part 100b: sea trip sends no In transit
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part100b-sea-no-intransit.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Support/Connectors/Hooks.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Hooks.php' <<'DISPATCH_FILE_END_0'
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

        return $to && \App\Support\Shipping\Islands::ready() && \App\Support\Shipping\Islands::bySea($to);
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Connectors/Recorder.php
mkdir -p 'app/Support/Connectors'
cat > 'app/Support/Connectors/Recorder.php' <<'DISPATCH_FILE_END_1'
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/SeaNoInTransitPart100bTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SeaNoInTransitPart100bTest.php' <<'DISPATCH_FILE_END_2'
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
use App\Support\Shipping\Islands;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 100b: a sea trip sends no "In transit to local hub"; a trip by road still does. */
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

it('sends no In transit when the hub is reached by sea', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no by_sea column');
    }
    $this->hub->forceFill(['by_sea' => true])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    expect(ConnectorEvent::whereIn('code', ['ds.partner_out', 'ds.transfer_out'])->whereNotIn('state', ['cancelled'])->count())->toBe(0);
});

it('cancels an In transit that waits for the trip when the trip goes by sea', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no by_sea column');
    }
    $this->hub->forceFill(['by_sea' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    $e = ConnectorEvent::where('code', 'ds.partner_out')->sole();
    expect($e->state)->toBe('trip');

    $this->hub->forceFill(['by_sea' => true])->save(); // the trip became a sea trip before it left
    TripFlow::take($this->trip->fresh(), $this->driver);
    expect($e->fresh()->state)->toBe('cancelled');
});

it('still sends In transit by road', function () {
    if (Islands::ready()) {
        $this->hub->forceFill(['by_sea' => false])->save();
    }
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    $e = ConnectorEvent::where('code', 'ds.partner_out')->sole();
    TripFlow::take($this->trip->fresh(), $this->driver);
    expect($e->fresh()->state)->toBe('ready');
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="SeaNoInTransitPart100bTest|InTransitPart77Test|ConnectorOutboxTest" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
