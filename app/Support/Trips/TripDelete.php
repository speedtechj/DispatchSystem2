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
    /** Part 119: answers of this request (app id, kind, trip id, last change). */
    protected static array $memo = [];

    protected static ?array $tripNo = null;

    protected static ?int $watching = null;

    protected static function memo(string $kind, $trip, \Closure $work): ?string
    {
        // kept 10 seconds at most (queue workers live long), and forgotten when a box joins or leaves a trip
        $key = spl_object_id(app()).':'.intdiv(time(), 10).':'.$kind.':'.$trip->id.':'.($trip->updated_at?->getTimestamp() ?? 0).':'.(int) $trip->is_lock;
        if (static::$watching !== spl_object_id(app())) {
            static::$watching = spl_object_id(app());
            static::$memo = [];
            $forget = function (): void {
                static::$memo = [];
            };
            foreach ([\App\Models\Tripinvoice::class, \App\Models\Whtripinvoice::class, \App\Models\Connectors\ConnectorEvent::class] as $m) {
                if (class_exists($m)) {
                    $m::created($forget);
                    $m::updated($forget);
                    $m::deleted($forget);
                }
            }
        }
        if (! array_key_exists($key, static::$memo)) {
            if (count(static::$memo) > 2000) {
                static::$memo = [];
            }
            static::$memo[$key] = $work();
        }

        return static::$memo[$key];
    }

    /** Forget the remembered answers (after a change made without the models). */
    public static function forget(): void
    {
        static::$memo = [];
    }

    /** Was a status sent to the consolidator with this trip number? Part 119: uses the indexed trip_no when it is there. */
    public static function statusSent($tripNumber): bool
    {
        if (blank($tripNumber)) {
            return false;
        }
        if (static::$tripNo === null || static::$tripNo[0] !== spl_object_id(app())) {
            static::$tripNo = [spl_object_id(app()), Schema::hasTable('connector_events'), Schema::hasTable('connector_events') && Schema::hasColumn('connector_events', 'trip_no')];
        }
        if (! static::$tripNo[1]) {
            return false;
        }

        return static::$tripNo[2]
            ? DB::table('connector_events')->where('trip_no', (string) $tripNumber)->exists()
            : DB::table('connector_events')->where('payload->trip', (string) $tripNumber)->exists();
    }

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
        // Part 119: asked several times per row on a list (hidden, heading, action): worked out once per request
        // the sent-status check is not remembered: it reads an index and must always be fresh
        return static::memo('d', $trip, fn () => static::findBlocker($trip)) ?? (static::statusSent($trip->trip_number) ? 'A status was sent' : null);
    }

    protected static function findBlocker(Deliverylog $trip): ?string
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

        return null;
    }

    public static function delete(Deliverylog $trip, ?User $by): bool
    {
        static::$memo = [];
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
        return static::memo('w', $trip, fn () => static::findWhBlocker($trip)) ?? (static::statusSent($trip->trip_number) ? 'A status was sent' : null);
    }

    protected static function findWhBlocker(Whdeliverylog $trip): ?string
    {
        if ($trip->is_lock) {
            return 'It is locked';
        }
        foreach (['whtripinvoices' => 'boxes', 'box_photos' => 'photos', 'wh_crossdocks' => 'cross-dock boxes'] as $table => $what) {
            if (Schema::hasTable($table) && Schema::hasColumn($table, 'whdeliverylog_id') && DB::table($table)->where('whdeliverylog_id', $trip->id)->exists()) {
                return 'Has '.$what;
            }
        }

        return null;
    }

    public static function deleteWh(Whdeliverylog $trip, ?User $by): bool
    {
        static::$memo = [];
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
