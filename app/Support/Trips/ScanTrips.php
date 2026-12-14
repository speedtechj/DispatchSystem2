<?php

namespace App\Support\Trips;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;

/**
 * Part 81 (board 118 D5): Admin › Settings › Scan app › "Show trips made on or after".
 * Trips made before the day the new system started are hidden from the scan stations (not deleted:
 * the office still has them in Trips, Box history and Find a box).
 */
class ScanTrips
{
    public const KEY = 'scan.trips_from';

    public const GROUPS_KEY = 'scan.trips_from_groups';

    public const GROUPS = [
        'delivery' => 'Load truck · Hub load',
        'transfer' => 'Warehouse load · Warehouse unload',
        'return' => 'Return boxes',
    ];

    /** Part 92 (board 127): Dev › Hide old trips also hides them here (off until chosen). */
    public const OFFICE_GROUPS = [
        'trips' => 'Trips lists (Admin, Warehouse, Partner hub)',
        'wh_trips' => 'Warehouse transfer trips list',
        'sea' => 'Sea shipments · New shipment',
        'assign' => 'Trip pickers · Active trips',
        'driver' => 'Driver app',
    ];

    /** Every place, for Dev › Hide old trips. */
    public static function allGroups(): array
    {
        return array_map(fn ($l) => 'Scan stations: '.$l, self::GROUPS) + self::OFFICE_GROUPS;
    }

    public static function from(): ?Carbon
    {
        $v = (string) AppSetting::get(self::KEY, '');

        return $v === '' ? null : rescue(fn () => Carbon::parse($v)->startOfDay(), null, false);
    }

    /** @return list<string> */
    public static function groups(): array
    {
        $v = json_decode((string) AppSetting::get(self::GROUPS_KEY, ''), true);

        // never saved: the scan stations only (as before Part 92)
        return is_array($v) ? array_values(array_intersect(array_keys(static::allGroups()), $v)) : array_keys(self::GROUPS);
    }

    /**
     * Save the date and the places. $only: the places this page shows (the others keep their setting);
     * the Scan app page passes the scan groups, Dev › Hide old trips passes them all.
     */
    public static function save(?string $date, array $groups, ?array $only = null): void
    {
        $only ??= array_keys(self::GROUPS);
        $keep = array_diff(static::groups(), $only);
        AppSetting::put(self::KEY, $date ? Carbon::parse($date)->toDateString() : '');
        AppSetting::put(self::GROUPS_KEY, json_encode(array_values(array_intersect(array_keys(static::allGroups()), array_merge($keep, array_intersect($only, $groups))))));
    }

    public static function on(string $group): bool
    {
        return static::from() !== null && in_array($group, static::groups(), true);
    }

    /** Old trips that still have boxes not delivered (so they are not forgotten): [n, trip numbers]. */
    public static function stillOpen(?string $date = null): array
    {
        $from = $date ? rescue(fn () => Carbon::parse($date)->startOfDay(), null, false) : static::from();
        if (! $from) {
            return ['n' => 0, 'trips' => []];
        }
        $q = Deliverylog::query()->where('created_at', '<', $from)
            ->whereHas('tripinvoices', fn ($t) => $t->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')));

        return ['n' => (clone $q)->count(), 'trips' => (clone $q)->latest('id')->limit(30)->pluck('trip_number')->all()];
    }

    /** Only trips made on or after the date, for this kind of scan. */
    public static function limit(Builder $q, string $group): Builder
    {
        $from = static::from();
        if ($from && in_array($group, static::groups(), true)) {
            $q->where($q->qualifyColumn('created_at'), '>=', $from);
        }

        return $q;
    }

    /** How many trips the date hides: [total, place => n]. */
    public static function hidden(?string $date = null): array
    {
        $from = $date ? rescue(fn () => Carbon::parse($date)->startOfDay(), null, false) : static::from();
        if (! $from) {
            return ['total' => 0, 'places' => []];
        }
        $places = [];
        $hubs = Logistichub::query()->pluck('hub_name', 'id');
        foreach (Deliverylog::query()->where('created_at', '<', $from)->selectRaw('logistichub_id, count(*) as n')->groupBy('logistichub_id')->get() as $r) {
            $p = $hubs[$r->logistichub_id] ?? 'No hub';
            $places[$p] = ($places[$p] ?? 0) + (int) $r->n;
        }
        if (Schema::hasTable('whdeliverylogs')) {
            $whs = Warehouse::query()->pluck('name', 'id');
            foreach (Whdeliverylog::query()->where('created_at', '<', $from)->selectRaw('user_whid, count(*) as n')->groupBy('user_whid')->get() as $r) {
                $p = $whs[$r->user_whid] ?? 'No warehouse';
                $places[$p] = ($places[$p] ?? 0) + (int) $r->n;
            }
        }
        arsort($places);

        return ['total' => array_sum($places), 'places' => $places];
    }
}
