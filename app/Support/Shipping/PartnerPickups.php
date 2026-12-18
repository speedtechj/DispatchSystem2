<?php

namespace App\Support\Shipping;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Shipping\PartnerPickup;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use App\Support\TripFlow;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 112 (board 144): a partner hub whose own truck takes the boxes at our warehouse.
 * The warehouse hands the trip over (their plate and driver, count, photos, signature); the trip closes here;
 * the partner receives it in their partner panel (Receive truck) when it arrives.
 */
class PartnerPickups
{
    public static function ready(): bool
    {
        static $r = [null, false];
        if ($r[0] !== spl_object_id(app())) {
            $r = [spl_object_id(app()), Schema::hasTable('partner_pickups') && Schema::hasColumn('logistichubs', 'partner_pickup')];
        }

        return $r[1];
    }

    /** The partner hub of the trip, when it picks up at our warehouse. */
    public static function hubOf(?Deliverylog $trip): ?Logistichub
    {
        if (! $trip || ! static::ready() || ! $trip->assigned_to || (int) $trip->assigned_to === (int) $trip->logistichub_id) {
            return null;
        }
        $hub = Logistichub::find((int) $trip->assigned_to);

        return $hub && Islands::pickup($hub) ? $hub : null;
    }

    public static function of(Deliverylog $trip): ?PartnerPickup
    {
        return static::ready() ? PartnerPickup::where('deliverylog_id', $trip->id)->first() : null;
    }

    /** Boxes loaded and on the trip, with their island when the hub is "per box". @return array{total: int, loaded: int, islands: array<string, int>, unknown: int} */
    public static function counts(Deliverylog $trip, Logistichub $hub): array
    {
        $rows = Tripinvoice::where('deliverylog_id', $trip->id);
        $loadedIds = (clone $rows)->where('is_loaded', true)->pluck('invoice_id');
        $islands = [];
        $unknown = 0;
        foreach (Invoice::whereKey($loadedIds)->get(['id', 'receiver_province']) as $b) {
            $islands[Islands::forBox($hub, $b)] = ($islands[Islands::forBox($hub, $b)] ?? 0) + 1;
            if (Islands::perBox($hub) && Islands::unknownProvince($b)) {
                $unknown++;
            }
        }

        return ['total' => (clone $rows)->count(), 'loaded' => $loadedIds->count(), 'islands' => $islands, 'unknown' => $unknown];
    }

    /**
     * Hand the trip over. @param array{plate: string, driver: string, boxes: int, photos: list<string>, signature: ?string} $d
     */
    public static function handover(Deliverylog $trip, array $d, ?User $by): ?PartnerPickup
    {
        $hub = static::hubOf($trip);
        if (! $hub || static::of($trip)) {
            return null;
        }

        return DB::transaction(function () use ($trip, $hub, $d, $by) {
            $p = PartnerPickup::create([
                'deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id,
                'plate' => Str::upper(Str::limit(trim((string) $d['plate']), 40, '')), 'driver' => Str::limit(trim((string) $d['driver']), 120, ''),
                'boxes' => (int) $d['boxes'], 'photos' => array_values($d['photos'] ?? []), 'signature' => $d['signature'] ?? null,
                'user_id' => $by?->id, 'picked_at' => now(),
            ]);
            $ids = Tripinvoice::where('deliverylog_id', $trip->id)->where('is_loaded', true)->pluck('invoice_id');
            BoxEvents::many($ids, 'hub', 'Picked up by '.$hub->hub_name, ['user' => $by, 'ref_type' => 'trip', 'ref_id' => $trip->id,
                'detail' => collect(['truck '.$p->plate, 'driver '.$p->driver, $p->boxes.' boxes', $p->signature ? 'signed' : null])->filter()->join(' · ')]);
            if (Recorder::ready() && Recorder::links()) {
                foreach (Invoice::whereKey($ids)->get() as $i) {
                    if (Recorder::linkIdFor($i->location_code)) {
                        $place = Hooks::seaIsland($hub->id, $i);
                        Recorder::record($i, 'ds.partner_pickup', $place, ['user' => $by, 'source' => 'pickup:'.$trip->id.':'.$i->id,
                            'trip' => $trip->trip_number, 'location' => Str::upper($hub->hub_name)]);
                    }
                }
            }
            // the trip closes here: the partner's truck has the boxes
            if ($trip->is_active) {
                TripFlow::ready() ? TripFlow::release($trip, 'hub') : $trip->update(['is_active' => false]);
            }

            return $p;
        });
    }
}
