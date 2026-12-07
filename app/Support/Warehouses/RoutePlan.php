<?php

namespace App\Support\Warehouses;

use App\Models\AppSetting;
use App\Support\Trips\CityTrips;
use Illuminate\Support\Carbon;
use Illuminate\Support\Str;

/**
 * Part 56 (board 98 B): Plan trips › Direct › 🛣️ By route. One trip card per route that has waiting boxes;
 * a route bigger than its truck is split (1/2, 2/2); a route that is not on today's days is switched off,
 * with a suggestion to put it on another route's trip that has room. The route's default truck goes first.
 */
class RoutePlan
{
    /** Is "By route" (true) or "By AI" (false) the way this warehouse plans? Remembered per warehouse. */
    public static function byRoute(?int $warehouseId): bool
    {
        return Routes::has($warehouseId) && AppSetting::get('plan.mode.'.(int) $warehouseId, 'route') !== 'ai';
    }

    public static function setMode(?int $warehouseId, string $mode): void
    {
        AppSetting::put('plan.mode.'.(int) $warehouseId, $mode === 'ai' ? 'ai' : 'route');
    }

    /**
     * The trip cards.
     *
     * @return array{trips: list<array>, none: array{boxes: int, cities: list<string>}}
     */
    public static function build(CityTrips $c, int $warehouseId, Carbon $date): array
    {
        $routes = Routes::of($warehouseId);
        $covered = $c->covered();
        $places = $c->places()->reject(fn ($p) => $p['unclear'] || isset($covered[$p['key']]));
        $trucks = $c->trucks()->keyBy('id');
        $used = [];
        $pickTruck = function (?int $want) use ($trucks, &$used) {
            if ($want && isset($trucks[$want]) && $trucks[$want]['state'] !== 'off' && ! in_array($want, $used, true)) {
                $used[] = $want;

                return $want;
            }
            $free = $trucks->first(fn ($t) => $t['state'] === 'free' && ! in_array($t['id'], $used, true));
            if ($free) {
                $used[] = $free['id'];
            }

            return $free['id'] ?? null;
        };

        $byRoute = $places->groupBy(fn ($p) => (int) (Routes::routeIdFor($warehouseId, $p['province'], $p['city']) ?? 0));
        $trips = [];
        foreach ($routes as $r) {
            $cities = ($byRoute[$r->id] ?? collect())->sortBy(fn ($p) => [-($p['prio'] + $p['retry']), -$p['days'], -$p['space']])->values();
            if ($cities->isEmpty()) {
                continue;
            }
            $day = Routes::isDay($r, $date);
            $firstTruck = $day ? $pickTruck($r->truck_id ? (int) $r->truck_id : null) : null;
            $cap = (int) ($firstTruck ? ($trucks[$firstTruck]['capacity'] ?? CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY);
            // split the route into truckloads: whole cities, the biggest city alone when it is bigger than a truck
            $parts = [];
            $cur = ['cities' => [], 'load' => 0, 'boxes' => 0, 'days' => 0];
            foreach ($cities as $p) {
                if ($cur['cities'] && $cap < $cur['load'] + $p['space']) {
                    $parts[] = $cur;
                    $cur = ['cities' => [], 'load' => 0, 'boxes' => 0, 'days' => 0];
                }
                $cur['cities'][] = ['key' => $p['key'], 'province' => $p['province'], 'city' => $p['city'], 'boxes' => (int) $p['boxes'], 'space' => (int) $p['space']];
                $cur['load'] += (int) $p['space'];
                $cur['boxes'] += (int) $p['boxes'];
                $cur['days'] = max($cur['days'], (int) $p['days']);
            }
            $parts[] = $cur;
            foreach ($parts as $n => $part) {
                $truck = $n === 0 ? $firstTruck : ($day ? $pickTruck(null) : null);
                $tcap = (int) ($truck ? ($trucks[$truck]['capacity'] ?? CityTrips::DEFAULT_CAPACITY) : $cap);
                $trips[] = [
                    'route' => (int) $r->id, 'name' => $r->name.(count($parts) > 1 ? ' · '.($n + 1).'/'.count($parts) : ''), 'color' => $r->color,
                    'names' => [$r->name], 'cities' => $part['cities'], 'load' => (int) $part['load'], 'boxes' => $part['boxes'],
                    'cap' => $tcap, 'truck_id' => $truck, 'days' => $part['days'], 'day' => $day, 'daysText' => Routes::daysText($r),
                    'on' => $day, 'split' => count($parts) > 1, 'madeAs' => null,
                    'why' => 'Route '.$r->name.(count($parts) > 1 ? ', part '.($n + 1).' of '.count($parts) : '').': '.collect($part['cities'])->pluck('city')->join(', '),
                ];
            }
        }
        $none = $byRoute[0] ?? collect();

        return ['trips' => static::suggest($trips), 'none' => ['boxes' => (int) $none->sum('boxes'), 'cities' => $none->pluck('city')->unique()->take(6)->values()->all()]];
    }

    /** A route that is not on today's days: put it on a trip of today that has room ("Laguna + Batangas"). */
    public static function suggest(array $trips): array
    {
        foreach ($trips as $i => &$t) {
            $t['mergeInto'] = null;
            if ($t['day'] || ! empty($t['madeAs'])) {
                continue;
            }
            foreach ($trips as $j => $o) {
                if ($j !== $i && $o['day'] && empty($o['madeAs']) && $o['cap'] >= $o['load'] + $t['load']) {
                    $t['mergeInto'] = $j;
                    $t['mergeText'] = 'Put it on '.$o['name'].' ('.$o['load'].' + '.$t['load'].' = '.($o['load'] + $t['load']).' of '.$o['cap'].', fits)';
                    break;
                }
            }
        }
        unset($t);

        return $trips;
    }

    /** Move trip $i onto trip $j (its cities and boxes); the route of $j stays the trip's route. */
    public static function merge(array $trips, int $i, int $j): array
    {
        if (! isset($trips[$i], $trips[$j]) || $i === $j) {
            return $trips;
        }
        $a = $trips[$i];
        $trips[$j]['cities'] = array_merge($trips[$j]['cities'], $a['cities']);
        $trips[$j]['load'] += $a['load'];
        $trips[$j]['boxes'] += $a['boxes'];
        $trips[$j]['names'] = array_values(array_unique(array_merge($trips[$j]['names'], $a['names'])));
        $trips[$j]['name'] = implode(' + ', $trips[$j]['names']);
        $trips[$j]['why'] .= ' · with '.Str::lower($a['name']).': '.collect($a['cities'])->pluck('city')->join(', ');
        unset($trips[$i]);

        return static::suggest(array_values($trips));
    }
}
