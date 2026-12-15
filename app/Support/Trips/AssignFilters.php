<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Hubs\HubArea;
use App\Models\Invoice;
use App\Support\Hubs\HubAreas;
use App\Support\Warehouses\Coverage;
use Illuminate\Support\Facades\Schema;

/**
 * Part 102 (board 138b): Assign boxes opens already filtered, like the delivery route (🛣️):
 * a trip to a hub shows the boxes of that hub's Hub areas (🏠), a warehouse transfer shows the
 * boxes of the receiving warehouse's Warehouse coverage (🏭). A filter only: nothing is put on the trip.
 */
class AssignFilters
{
    /** @var array<string, list<int>> per-request memo */
    protected static array $memo = [];

    protected static ?int $memoApp = null;

    protected static function fresh(): void
    {
        if (static::$memoApp !== spl_object_id(app())) {
            [static::$memo, static::$memoApp] = [[], spl_object_id(app())];
        }
    }

    /** The hub a delivery trip goes to, when it is another hub that has areas. */
    public static function hubOfTrip(?Deliverylog $trip): ?int
    {
        if (! $trip || ! HubAreas::ready()) {
            return null;
        }
        $to = (int) $trip->assigned_to;
        if (! $to || $to === (int) $trip->logistichub_id) {
            return null; // direct (the warehouse's own hub)
        }

        return HubArea::query()->where('logistichub_id', $to)->exists() ? $to : null;
    }

    /** Invoice ids in this warehouse, still to deliver, that the hub's areas cover. @return list<int> */
    public static function hubIds(int $warehouseId, int $hubId): array
    {
        static::fresh();

        return static::$memo['hub|'.$warehouseId.'|'.$hubId] ??= (function () use ($warehouseId, $hubId) {
            $map = HubAreas::map();
            if ($map === []) {
                return [];
            }

            return static::waiting($warehouseId, 'is_assigned')
                ->filter(function (Invoice $i) use ($map, $hubId) {
                    $i->setRelation('barangayFill', null);

                    return HubAreas::hubOf($i, $map) === $hubId;
                })->pluck('id')->map(fn ($id) => (int) $id)->values()->all();
        })();
    }

    /** The receiving warehouse of a transfer, when it has its own coverage. */
    public static function coverageOfTrip($trip): ?int
    {
        $to = (int) ($trip?->warehouse_id ?? 0);

        return $to && Coverage::ready() && Coverage::covers($to) ? $to : null;
    }

    /** Invoice ids here whose home (Warehouse coverage) is the receiving warehouse. @return list<int> */
    public static function coverageIds(int $here, int $to): array
    {
        static::fresh();

        return static::$memo['wh|'.$here.'|'.$to] ??= static::waiting($here, 'wh_is_assigned')
            ->filter(fn (Invoice $i) => (int) Coverage::homeOf($i->receiver_province, $i->receiver_city) === $to)
            ->pluck('id')->map(fn ($id) => (int) $id)->values()->all();
    }

    /** Boxes in a warehouse that are still to deliver and not on a trip of that kind. */
    protected static function waiting(int $warehouseId, string $assignedColumn)
    {
        $cols = ['id', 'receiver_province', 'receiver_city'];
        if (Schema::hasColumn('invoices', 'receiver_barangay')) {
            $cols[] = 'receiver_barangay';
        }

        return Invoice::query()->where('warehouse_id', $warehouseId)
            ->where(fn ($q) => $q->where($assignedColumn, false)->orWhereNull($assignedColumn))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->get($cols);
    }
}
