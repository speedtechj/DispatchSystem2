<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\User;
use App\Models\Whdeliverylog;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Schema;

/**
 * Part 114 (board 146): a trip made by mistake can be deleted, only while nothing happened on it.
 * Any box, history or sent status keeps it (use Release truck → Trip cancelled instead).
 */
class TripDelete
{
    /** Set-up rows only: removed with the trip. */
    protected const SETUP = ['trip_crews', 'trip_cities', 'trip_changes', 'trip_routes', 'trip_stops', 'trip_pickers', 'gallery_allows', 'sort_scans', 'set_splits'];

    /** History: any row here keeps the trip. */
    protected const HISTORY = [
        'tripinvoices' => 'boxes', 'box_photos' => 'photos', 'delivery_attempts' => 'delivery attempts', 'delivery_reversals' => 'delivery undos',
        'sea_shipments' => 'a sea shipment', 'sea_shipment_stops' => 'a sea shipment', 'truck_receipts' => 'a truck receipt', 'partner_pickups' => 'a handover',
        'fuel_fills' => 'fuel', 'fuel_cash' => 'fuel cash', 'truck_positions' => 'GPS', 'truck_alerts' => 'truck alerts', 'chat_threads' => 'chat',
        'sms_messages' => 'SMS', 'pick_logs' => 'picking',
    ];

    /** Why the trip cannot be deleted; null when it can. */
    public static function blocker(Deliverylog $trip): ?string
    {
        if ($trip->is_lock) {
            return 'It is locked';
        }
        if (Schema::hasColumn('deliverylogs', 'taken_at') && $trip->taken_at) {
            return 'The crew took it';
        }
        foreach (static::HISTORY as $table => $what) {
            if (Schema::hasTable($table) && Schema::hasColumn($table, 'deliverylog_id') && DB::table($table)->where('deliverylog_id', $trip->id)->exists()) {
                if ($table === 'tripinvoices') {
                    $n = DB::table('tripinvoices')->where('deliverylog_id', $trip->id)->count();

                    return 'Has '.$n.' '.str('box')->plural($n);
                }

                return 'Has '.$what;
            }
        }
        if (Schema::hasTable('connector_events') && $trip->trip_number
            && DB::table('connector_events')->where('payload->trip', (string) $trip->trip_number)->exists()) {
            return 'A status was sent';
        }

        return null;
    }

    public static function delete(Deliverylog $trip, ?User $by): bool
    {
        if (static::blocker($trip) !== null) {
            return false;
        }
        DB::transaction(function () use ($trip) {
            foreach (static::SETUP as $table) {
                if (Schema::hasTable($table) && Schema::hasColumn($table, 'deliverylog_id')) {
                    DB::table($table)->where('deliverylog_id', $trip->id)->delete();
                }
            }
            // a next trip of the truck no longer waits for this one
            if (Schema::hasColumn('deliverylogs', 'waits_for')) {
                Deliverylog::where('waits_for', $trip->id)->update(['waits_for' => null]);
            }
            $truck = $trip->truck;
            $trip->delete();
            // the truck is free again, unless it has another open trip
            if ($truck && ! Deliverylog::where('truck_id', $truck->id)->where('is_active', true)->exists()) {
                $truck->update(['is_assigned' => false]);
            }
        });
        Log::info('Trip deleted (empty)', ['trip' => $trip->trip_number, 'id' => $trip->id, 'by' => $by?->id]);

        return true;
    }

    // ------------------------------------------------------------------ Part 114c: warehouse trips (transfers)

    /** Why the warehouse trip cannot be deleted; null when it can. */
    public static function whBlocker(Whdeliverylog $trip): ?string
    {
        if ($trip->is_lock) {
            return 'It is locked';
        }
        foreach (['whtripinvoices' => 'boxes', 'box_photos' => 'photos', 'wh_crossdocks' => 'cross-dock boxes'] as $table => $what) {
            if (Schema::hasTable($table) && Schema::hasColumn($table, 'whdeliverylog_id') && DB::table($table)->where('whdeliverylog_id', $trip->id)->exists()) {
                return 'Has '.$what;
            }
        }
        if (Schema::hasTable('connector_events') && $trip->trip_number
            && DB::table('connector_events')->where('payload->trip', (string) $trip->trip_number)->exists()) {
            return 'A status was sent';
        }

        return null;
    }

    public static function deleteWh(Whdeliverylog $trip, ?User $by): bool
    {
        if (static::whBlocker($trip) !== null) {
            return false;
        }
        DB::transaction(function () use ($trip) {
            foreach (['sort_scans', 'set_splits'] as $table) {
                if (Schema::hasTable($table) && Schema::hasColumn($table, 'whdeliverylog_id')) {
                    DB::table($table)->where('whdeliverylog_id', $trip->id)->delete();
                }
            }
            $trip->delete();
        });
        \Illuminate\Support\Facades\Cache::forget('transfers.sum');
        // Part 117: a line in Activity (warehouse trips are not watched by the model events)
        \App\Support\Activity\Activity::write(['kind' => 'trip', 'action' => 'deleted', 'subject_type' => 'warehouse trip', 'subject_id' => $trip->id,
            'label' => 'Warehouse trip '.($trip->trip_number ?: '#'.$trip->id), 'note' => 'Deleted (empty)'], $by?->id);
        Log::info('Warehouse trip deleted (empty)', ['trip' => $trip->trip_number, 'id' => $trip->id, 'by' => $by?->id]);

        return true;
    }

    // ------------------------------------------------------------------ Part 117 (board 149): bulk delete, empty trips only

    /**
     * Split selected trips (Deliverylog or Whdeliverylog) into the ones that can go and the ones that stay.
     *
     * @return array{empty: \Illuminate\Support\Collection, kept: array<string, string>}
     */
    public static function split(iterable $trips): array
    {
        $empty = collect();
        $kept = [];
        foreach ($trips as $t) {
            $why = $t instanceof Whdeliverylog ? static::whBlocker($t) : static::blocker($t);
            if ($why === null) {
                $empty->push($t);
            } else {
                $kept[static::number($t)] = $why;
            }
        }

        return ['empty' => $empty, 'kept' => $kept];
    }

    /** Delete the empty ones; returns [deleted count, kept trip number => reason]. Checked again for each trip. */
    public static function bulk(iterable $trips, ?User $by): array
    {
        $done = 0;
        $kept = [];
        foreach ($trips as $t) {
            $ok = $t instanceof Whdeliverylog ? static::deleteWh($t, $by) : static::delete($t, $by);
            if ($ok) {
                $done++;
            } else {
                $kept[static::number($t)] = ($t instanceof Whdeliverylog ? static::whBlocker($t) : static::blocker($t)) ?? 'Not empty';
            }
        }

        return [$done, $kept];
    }

    public static function number($t): string
    {
        return (string) ($t->trip_number ?: '#'.$t->id);
    }
}
