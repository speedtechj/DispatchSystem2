<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouses\WarehouseRoute;
use App\Models\Warehouses\WarehouseRoutePlace;
use App\Support\Hubs\HubAreas;
use App\Support\Maps\Barangays;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Routes (Part 55, board 98): the routes of a warehouse. A route is a list of cities (or whole provinces)
 * that the warehouse delivers direct (no partner hub). A city belongs to one route of a warehouse; a city
 * route wins over a whole-province route. Only the Warehouse panel uses routes.
 */
class Routes
{
    public const DAYS = ['mon' => 'Mon', 'tue' => 'Tue', 'wed' => 'Wed', 'thu' => 'Thu', 'fri' => 'Fri', 'sat' => 'Sat', 'sun' => 'Sun'];

    public const COLORS = ['#2fb36b', '#1d6fe0', '#8b5cf6', '#f59e0b', '#ec4899', '#0ea5a4', '#e5483b', '#64748b'];

    /** @var array<string, mixed> per-request memo */
    protected static array $memo = [];

    /** The memo lives for one app instance (one request, one test). */
    protected static function fresh(): void
    {
        if ((static::$memo['app'] ?? null) !== spl_object_id(app())) {
            static::$memo = ['app' => spl_object_id(app())];
        }
    }

    public static function ready(): bool
    {
        static::fresh();

        return static::$memo['ready'] ??= Schema::hasTable('warehouse_routes') && Schema::hasTable('warehouse_route_places');
    }

    public static function forget(): void
    {
        static::$memo = ['app' => spl_object_id(app())];
    }

    /** Province key: "NCR", "Metro Manila" and "Manila" are one; accents do not matter (Parañaque = Paranaque). */
    public static function pk(?string $province): string
    {
        return Coverage::key(Str::ascii((string) $province));
    }

    public static function ck(?string $city): string
    {
        return Barangays::cityKey(Str::ascii((string) $city));
    }

    /** Active routes of a warehouse, with their places, in order. */
    public static function of(?int $warehouseId): Collection
    {
        if (! $warehouseId || ! static::ready()) {
            return collect();
        }

        return static::$memo['of'][$warehouseId] ??= WarehouseRoute::with('places', 'truck:id,plate_no')
            ->where('warehouse_id', $warehouseId)->where('is_active', true)->orderBy('sort')->orderBy('id')->get();
    }

    public static function has(?int $warehouseId): bool
    {
        return static::of($warehouseId)->isNotEmpty();
    }

    public static function find(?int $warehouseId, ?int $routeId): ?WarehouseRoute
    {
        return $routeId ? static::of($warehouseId)->firstWhere('id', $routeId) : null;
    }

    /** place key => route id, for one warehouse: "pk|ck" (a city) and "pk|" (a whole province). */
    protected static function index(int $warehouseId): array
    {
        static::fresh();

        return static::$memo['index'][$warehouseId] ??= static::of($warehouseId)
            ->flatMap(fn (WarehouseRoute $r) => $r->places->mapWithKeys(fn ($p) => [$p->province_key.'|'.($p->city_key ?? '') => (int) $r->id]))
            ->all();
    }

    /** The route of a place in this warehouse (a city route wins over a whole-province route). */
    public static function routeIdFor(?int $warehouseId, ?string $province, ?string $city): ?int
    {
        if (! $warehouseId || ! static::ready()) {
            return null;
        }
        $ix = static::index($warehouseId);
        $pk = static::pk($province);
        $ck = static::ck($city);

        return $ix[$pk.'|'.$ck] ?? $ix[$pk.'|'] ?? null;
    }

    public static function routeFor(?int $warehouseId, ?string $province, ?string $city): ?WarehouseRoute
    {
        return static::find($warehouseId, static::routeIdFor($warehouseId, $province, $city));
    }

    /**
     * Boxes waiting in this warehouse for a direct trip (verified, not delivered, not on a trip, no partner hub).
     *
     * @return Collection<int, array{id: int, province: string, city: string, pk: string, ck: string, route: ?int}>
     */
    public static function pool(int $warehouseId, ?int $ownHub = null): Collection
    {
        static::fresh();

        return static::$memo['pool'][$warehouseId.'|'.$ownHub] ??= (function () use ($warehouseId, $ownHub) {
            $map = HubAreas::ready() ? HubAreas::map() : [];

            return Invoice::query()->where('warehouse_id', $warehouseId)->where('is_verified', true)
                ->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q)) // Part 64
                ->tap(fn ($q) => \App\Support\Boxes\Holds::exclude($q)) // Part 65
                ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
                ->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))
                ->get(['id', 'receiver_province', 'receiver_city', 'receiver_barangay'])
                ->filter(function (Invoice $i) use ($map, $ownHub) {
                    if ($map === []) {
                        return true;
                    }
                    $i->setRelation('barangayFill', null);
                    $hub = HubAreas::hubOf($i, $map);

                    return $hub === null || $hub === $ownHub;
                })
                ->map(fn (Invoice $i) => ['id' => (int) $i->id, 'province' => Str::title(Str::squish((string) $i->receiver_province)),
                    'city' => Str::title(Str::squish((string) $i->receiver_city)), 'pk' => static::pk($i->receiver_province), 'ck' => static::ck($i->receiver_city),
                    'route' => static::routeIdFor($warehouseId, $i->receiver_province, $i->receiver_city)])
                ->values();
        })();
    }

    /** Boxes waiting per route: route id => count (0 = no route). */
    public static function waiting(int $warehouseId, ?int $ownHub = null): array
    {
        return static::pool($warehouseId, $ownHub)->countBy(fn ($b) => $b['route'] ?? 0)->all();
    }

    /** Invoice ids of the waiting boxes of a route (0 = the boxes with no route). */
    public static function ids(int $warehouseId, ?int $ownHub, int $routeId): array
    {
        return static::pool($warehouseId, $ownHub)->filter(fn ($b) => (int) ($b['route'] ?? 0) === $routeId)->pluck('id')->all();
    }

    /**
     * Provinces and their cities for the Routes page: from the waiting boxes and the routes' own places.
     *
     * @return array<string, array{province: string, n: int, route: ?int, cities: array<string, array{city: string, n: int, route: ?int}>}>
     */
    public static function places(int $warehouseId, ?int $ownHub = null): array
    {
        $out = [];
        foreach (static::pool($warehouseId, $ownHub) as $b) {
            if ($b['pk'] === '') {
                continue;
            }
            $out[$b['pk']] ??= ['province' => $b['province'], 'n' => 0, 'cities' => []];
            $out[$b['pk']]['n']++;
            if ($b['ck'] !== '') {
                $out[$b['pk']]['cities'][$b['ck']] ??= ['city' => $b['city'], 'n' => 0];
                $out[$b['pk']]['cities'][$b['ck']]['n']++;
            }
        }
        foreach (static::of($warehouseId) as $r) {
            foreach ($r->places as $p) {
                $out[$p->province_key] ??= ['province' => $p->province, 'n' => 0, 'cities' => []];
                if ($p->city_key) {
                    $out[$p->province_key]['cities'][$p->city_key] ??= ['city' => $p->city, 'n' => 0];
                }
            }
        }
        $ix = static::index($warehouseId);
        foreach ($out as $pk => &$p) {
            $p['route'] = $ix[$pk.'|'] ?? null;
            foreach ($p['cities'] as $ck => &$c) {
                $c['route'] = $ix[$pk.'|'.$ck] ?? null;
            }
            unset($c);
            uasort($p['cities'], fn ($a, $b) => [$b['n'], $a['city']] <=> [$a['n'], $b['city']]);
        }
        unset($p);
        uasort($out, fn ($a, $b) => [$b['n'], $a['province']] <=> [$a['n'], $b['province']]);

        return $out;
    }

    /** Cities with waiting boxes but no route (and not inside a whole-province route). */
    public static function lone(int $warehouseId, ?int $ownHub = null): Collection
    {
        return static::pool($warehouseId, $ownHub)->whereNull('route')->filter(fn ($b) => $b['pk'] !== '')
            ->groupBy(fn ($b) => $b['pk'].'|'.$b['ck'])
            ->map(fn ($g) => ['province' => $g->first()['province'], 'city' => $g->first()['city'], 'n' => $g->count()])
            ->sortByDesc('n')->values();
    }

    /** Create or change a route. */
    public static function save(int $warehouseId, ?int $routeId, array $data, ?User $by): WarehouseRoute
    {
        $name = Str::limit(Str::squish((string) ($data['name'] ?? '')), 60, '') ?: 'New route';
        $days = array_values(array_intersect(array_keys(static::DAYS), (array) ($data['days'] ?? [])));
        $color = in_array($data['color'] ?? null, static::COLORS, true) ? $data['color'] : static::COLORS[0];
        $route = $routeId ? WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId) : new WarehouseRoute(['warehouse_id' => $warehouseId,
            'sort' => (int) WarehouseRoute::where('warehouse_id', $warehouseId)->max('sort') + 1, 'user_id' => $by?->id]);
        $route->fill(['name' => $name, 'color' => $color, 'days' => $days, 'truck_id' => ($data['truck_id'] ?? null) ?: null, 'is_active' => true])->save();
        Coverage::log($warehouseId, Coverage::name($warehouseId).' · route '.$name.($routeId ? ' changed' : ' added'), $by);
        static::forget();

        return $route;
    }

    /**
     * Put a city (or a whole province, $city null) on a route, or take it off ($on false).
     * A place belongs to one route of the warehouse: putting it on moves it from any other route.
     */
    public static function setPlace(int $warehouseId, int $routeId, string $province, ?string $city, bool $on, ?User $by): void
    {
        $route = WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId);
        $pk = static::pk($province);
        $ck = filled($city) ? static::ck($city) : null;
        if ($pk === '') {
            return;
        }
        $same = fn ($q) => $ck ? $q->where('city_key', $ck) : $q->whereNull('city_key');
        if (! $on) {
            WarehouseRoutePlace::where('warehouse_route_id', $route->id)->where('province_key', $pk)->where($same)->delete();
        } else {
            WarehouseRoutePlace::where('warehouse_id', $warehouseId)->where('province_key', $pk)->where($same)->delete();
            WarehouseRoutePlace::create(['warehouse_route_id' => $route->id, 'warehouse_id' => $warehouseId,
                'province' => Str::title(Str::squish($province)), 'province_key' => $pk,
                'city' => $ck ? Str::title(Str::squish((string) $city)) : null, 'city_key' => $ck]);
        }
        Coverage::log($warehouseId, 'Route '.$route->name.': '.($on ? '+ ' : '− ').($ck ? Str::title((string) $city).', ' : '').Str::title($province), $by);
        static::forget();
    }

    public static function remove(int $warehouseId, int $routeId, ?User $by): void
    {
        $route = WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId);
        WarehouseRoutePlace::where('warehouse_route_id', $route->id)->delete();
        $route->update(['is_active' => false]);
        Coverage::log($warehouseId, 'Route '.$route->name.' removed', $by);
        static::forget();
    }

    /** Is it a day of the route? No days set = every day. */
    public static function isDay(WarehouseRoute $r, ?Carbon $date = null): bool
    {
        $days = (array) ($r->days ?? []);

        return $days === [] || in_array(Str::lower(($date ?? today())->format('D')), $days, true);
    }

    public static function daysText(WarehouseRoute $r): string
    {
        $days = (array) ($r->days ?? []);

        return $days === [] ? 'Every day' : collect(static::DAYS)->only($days)->values()->join(' · ');
    }

    /** The route of a trip (Warehouse panel only). */
    public static function ofTrip(Deliverylog $trip): ?WarehouseRoute
    {
        if (! static::ready() || ! static::tripColumn() || ! $trip->route_id) {
            return null;
        }

        return static::$memo['trip'][$trip->route_id] ??= WarehouseRoute::find($trip->route_id);
    }

    public static function tripColumn(): bool
    {
        static::fresh();

        return static::$memo['col'] ??= Schema::hasTable('deliverylogs') && Schema::hasColumn('deliverylogs', 'route_id');
    }
}
