<?php

namespace App\Support\Maps;

use App\Models\Deliverylog;
use App\Models\Maps\TripRoute;
use App\Models\Maps\TripStop;
use App\Models\Tripinvoice;
use App\Support\Trips\Odometer;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;

/**
 * Part 96 (board 128): the stops in the order the truck was really loaded (Load truck scan times).
 * The stop loaded last is at the door, so it is delivered first. Once loading is done the Driver app
 * follows this order by itself, unless the office picks "Planned" for the trip.
 */
class AsLoadedStops
{
    public static function ready(): bool
    {
        static $ready;

        return $ready ??= Schema::hasTable('trip_routes') && Schema::hasColumn('trip_routes', 'follow');
    }

    /**
     * The stops as loaded: door first. Each stop gets ->plan_no (its planned number) and ->loaded_last.
     * Stops with no box scanned at Load keep their planned order, at the end.
     */
    public static function stops(Deliverylog $trip): Collection
    {
        $stops = TripSorter::stops($trip);
        $times = Tripinvoice::whereIn('id', $stops->flatMap(fn ($s) => $s->box_ids ?? [])->all() ?: [0])
            ->whereNotNull('loaded_at')->pluck('loaded_at', 'id');
        $stops->each(function (TripStop $s) use ($times) {
            $s->plan_no = $s->stop_no;
            $last = collect($s->box_ids ?? [])->map(fn ($id) => $times[$id] ?? null)->filter()->max();
            $s->loaded_last = $last ? Carbon::parse($last) : null;
        });
        [$scanned, $not] = $stops->partition(fn ($s) => $s->loaded_last !== null);

        return $scanned->sortBy(fn ($s) => [-$s->loaded_last->getTimestamp(), $s->stop_no])
            ->concat($not->sortBy('stop_no'))->values();
    }

    /** Every box on the trip is loaded, and at least one was scanned (so there is an order). */
    public static function loadingDone(Deliverylog $trip): bool
    {
        $hubTrip = Tripinvoice::where('deliveryloghub_id', $trip->id)->exists();
        $col = $hubTrip ? 'deliveryloghub_id' : 'deliverylog_id';
        $loaded = $hubTrip ? 'is_loaded_hub' : 'is_loaded';
        $boxes = Tripinvoice::where($col, $trip->id)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));

        return (clone $boxes)->exists()
            && ! (clone $boxes)->where(fn ($q) => $q->where($loaded, false)->orWhereNull($loaded))->exists()
            && Tripinvoice::where($col, $trip->id)->whereNotNull('loaded_at')->exists();
    }

    /** How many stops are not where the plan put them. */
    public static function outOfOrder(Deliverylog $trip): int
    {
        return static::stops($trip)->values()->filter(fn ($s, $i) => $s->loaded_last && (int) $s->plan_no !== $i + 1)->count();
    }

    public static function mode(Deliverylog $trip): string
    {
        return static::ready() && TripRoute::where('deliverylog_id', $trip->id)->value('follow') === 'planned' ? 'planned' : 'auto';
    }

    /** The Driver app goes by the loading order: loading is done, it differs from the plan, and the office did not pick Planned. */
    public static function driverFollows(Deliverylog $trip): bool
    {
        return static::ready() && static::mode($trip) === 'auto' && static::outOfOrder($trip) > 0 && static::loadingDone($trip);
    }

    /** The office: "Back to Planned" (planned) or "Follow as loaded" (auto). */
    public static function setMode(Deliverylog $trip, string $mode): void
    {
        if (static::ready()) {
            TripRoute::updateOrCreate(['deliverylog_id' => $trip->id], ['follow' => $mode === 'planned' ? 'planned' : null]);
        }
    }

    /** The stops in the order the Driver app uses. */
    public static function forDriver(Deliverylog $trip): Collection
    {
        return static::driverFollows($trip) ? static::stops($trip) : TripSorter::stops($trip);
    }

    // ------------------------------------------------------------------ kilometres

    /**
     * Kilometres for stops in this order, from the start pin: straight lines × 1.35 (roads are longer),
     * the same way for the plan and as loaded, so the two can be compared. Null without pins.
     */
    public static function km(Deliverylog $trip, Collection $stops): ?float
    {
        $pins = $stops->filter(fn (TripStop $s) => $s->hasPin())->map(fn ($s) => [(float) $s->lat, (float) $s->lng])->values();
        if ($pins->isEmpty()) {
            return null;
        }
        $start = MapSettings::startFor($trip->user?->warehouse_id, $trip->logistichub_id);
        $prev = $start ? [(float) $start[0], (float) $start[1]] : null;
        $km = 0.0;
        foreach ($pins as $p) {
            if ($prev) {
                $km += RoutePlanner::km($prev, $p);
            }
            $prev = $p;
        }

        return round($km * 1.35, 1);
    }

    /** ['planned' => 62.0, 'loaded' => 81.0, 'diff' => 19.0, 'driven' => 74, 'out' => 2] */
    public static function summary(Deliverylog $trip): array
    {
        $planned = static::km($trip, TripSorter::stops($trip));
        $loaded = static::outOfOrder($trip) > 0 ? static::km($trip, static::stops($trip)) : $planned;

        return [
            'planned' => $planned, 'loaded' => $loaded,
            'diff' => $planned !== null && $loaded !== null ? round($loaded - $planned, 1) : null,
            'driven' => Odometer::driven($trip),
            'out' => static::outOfOrder($trip),
            'scanned' => static::stops($trip)->filter(fn ($s) => $s->loaded_last)->count(),
        ];
    }
}
