<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truckcrew;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\TripFlow;
use Illuminate\Support\Collection;

/**
 * Part 107 (board 141): what keeps open delivery trips out of the driver app.
 * - a truck with more than one open trip: the newer ones wait until the oldest is released
 * - open trips with no crew (no one sees them)
 * - a truck team or trip crew from another hub
 * $hub null = every hub (Admin).
 */
class TripHealth
{
    protected static function open(?int $hub)
    {
        return Deliverylog::query()->where('is_active', true)
            ->when($hub, fn ($q) => $q->where('logistichub_id', $hub))
            ->whereNotIn('id', \App\Support\Shipping\SeaTrucks::riderTripIds());
    }

    /** @return Collection<int, array{truck: int, plate: string, hub: ?string, n: int, oldest: Deliverylog, stage: string, done: int, total: int, waiting: list<string>}> */
    public static function stacked(?int $hub): Collection
    {
        $trips = static::open($hub)->whereNotNull('truck_id')->with('truck:id,plate_no')->orderBy('id')->get()->groupBy('truck_id')->filter(fn ($g) => $g->count() > 1);
        $hubs = Logistichub::pluck('hub_name', 'id');

        return $trips->map(function (Collection $g, $truck) use ($hubs) {
            $running = TripFlow::ready() ? (TripFlow::runningOn((int) $truck) ?? $g->first()) : $g->first();
            $boxes = \App\Models\Tripinvoice::where('deliverylog_id', $running->id)->selectRaw('count(*) as t, sum(case when is_delivered = 1 then 1 else 0 end) as d')->first();

            return [
                'truck' => (int) $truck, 'plate' => (string) ($running->truck?->plate_no ?? 'Truck '.$truck), 'hub' => $hubs[$running->logistichub_id] ?? null,
                'n' => $g->count(), 'oldest' => $running, 'stage' => TripFlow::ready() ? TripFlow::stage($running) : '',
                'done' => (int) ($boxes->d ?? 0), 'total' => (int) ($boxes->t ?? 0),
                'waiting' => $g->where('id', '!=', $running->id)->pluck('trip_number')->map(fn ($n) => (string) $n)->values()->all(),
            ];
        })->sortByDesc('n')->values();
    }

    /** Open trips that no one sees in the driver app: no trip crew and no truck team to copy. */
    public static function noCrew(?int $hub): Collection
    {
        if (! TripFlow::ready()) {
            return collect();
        }
        $teams = Truckcrew::query()->join('users', 'users.id', '=', 'truckcrews.crew')->where('users.is_active', true)->distinct()->pluck('truckcrews.truck_id')->all();

        return static::open($hub)->whereNotIn('id', TripCrew::query()->select('deliverylog_id'))
            ->where(fn ($q) => $q->whereNull('truck_id')->orWhereNotIn('truck_id', $teams ?: [0]))
            ->with('truck:id,plate_no')->latest('id')->get();
    }

    /** Truck teams and trip crews with people of another hub. @return list<array{kind: string, id: int, label: string, n: int, hub: string}> */
    public static function otherHub(?int $hub): array
    {
        if (! $hub) {
            return [];
        }
        $hubs = Logistichub::pluck('hub_name', 'id');
        $out = [];
        $trucks = \App\Models\Truck::where('logistichub_id', $hub)->pluck('plate_no', 'id');
        foreach (Truckcrew::whereIn('truck_id', $trucks->keys())->get()->groupBy('truck_id') as $truck => $rows) {
            $far = User::whereIn('id', $rows->pluck('crew'))->where('is_active', true)->whereNotNull('logistichub_id')->where('logistichub_id', '!=', $hub)->get();
            if ($far->isNotEmpty()) {
                $out[] = ['kind' => 'truck', 'id' => (int) $truck, 'label' => (string) $trucks[$truck], 'n' => $far->count(), 'hub' => $far->pluck('logistichub_id')->unique()->map(fn ($h) => $hubs[$h] ?? 'another hub')->join(', ')];
            }
        }
        if (TripFlow::ready()) {
            $open = static::open($hub)->pluck('trip_number', 'id');
            foreach (TripCrew::whereIn('deliverylog_id', $open->keys())->get()->groupBy('deliverylog_id') as $trip => $rows) {
                $far = User::whereIn('id', $rows->pluck('user_id'))->whereNotNull('logistichub_id')->where('logistichub_id', '!=', $hub)->get();
                if ($far->isNotEmpty()) {
                    $out[] = ['kind' => 'trip', 'id' => (int) $trip, 'label' => (string) $open[$trip], 'n' => $far->count(), 'hub' => $far->pluck('logistichub_id')->unique()->map(fn ($h) => $hubs[$h] ?? 'another hub')->join(', ')];
                }
            }
        }

        return $out;
    }

    /**
     * People on more than one open trip: the driver app shows only one of them (the newest that is not waiting),
     * so the other trips look "gone" for them. @return list<array{user: string, trips: list<array{id: int, number: string}>, shown: ?string}>
     */
    public static function onMany(?int $hub): array
    {
        if (! TripFlow::ready()) {
            return [];
        }
        $open = static::open($hub)->pluck('trip_number', 'id');
        $out = [];
        foreach (TripCrew::whereIn('deliverylog_id', $open->keys())->get()->groupBy('user_id') as $uid => $rows) {
            if ($rows->count() < 2 || ! ($u = User::find($uid)) || ! $u->is_active) {
                continue;
            }
            $out[] = ['user' => (string) $u->full_name, 'trips' => $rows->sortBy('deliverylog_id')->map(fn ($r) => ['id' => (int) $r->deliverylog_id, 'number' => (string) $open[$r->deliverylog_id]])->values()->all(),
                'shown' => TripFlow::tripFor($u)?->trip_number];
        }

        return $out;
    }
}
