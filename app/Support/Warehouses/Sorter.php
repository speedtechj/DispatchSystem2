<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Hubs\HubAreas;
use App\Models\Warehouses\SortScan;
use App\Services\TripAssignment;
use App\Support\BoxSizes;
use App\Support\Trips\CityTrips;
use App\Support\TruckSpace;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Scan app › Sort to trips (Part 57, board 99). The picker opens today's route trips at once, takes any box off
 * the top of the pile and scans it: the box goes on the trip of its route (➜ MM-Central), or it is
 * NOT ALLOWED (another route, no route, another trip…) and goes back. Routes and rules decide; never the AI.
 */
class Sorter
{
    public const BAD = ['wrong_route', 'no_route', 'other_trip', 'delivered', 'unknown', 'not_here', 'not_unloaded', 'locked', 'hold', 'wrong_kind'];

    /** Part 68: what the picker fills. Direct = Cavite's own route trips; Hub = trips to a hub or partner hub; Warehouse = trips to another warehouse. */
    public const KINDS = ['direct' => 'Direct', 'hub' => 'Hub', 'wh' => 'Warehouse'];

    public const WH_COLOR = '#0f9fb5';

    protected static ?bool $kindCol = null;

    public static function kind(?string $k): string
    {
        return isset(static::KINDS[$k]) ? $k : 'direct';
    }

    public static function ready(): bool
    {
        return Schema::hasTable('sort_scans') && Routes::ready() && Routes::tripColumn();
    }

    /** May this person sort? A warehouse person whose warehouse has routes. */
    public static function allowed(?User $u): bool
    {
        if (! $u || ! static::ready() || ! $u->warehouse_id || ! $u->logistichub_id) {
            return false;
        }

        // Part 68: also without routes, when a trip to a hub or to another warehouse is open
        return Routes::has((int) $u->warehouse_id) || static::openTrips($u, 'hub')->isNotEmpty() || static::openTrips($u, 'wh')->isNotEmpty();
    }

    /** Open route trips of the person's warehouse: direct, with a route, not locked, not on the road. */
    public static function openTrips(User $u, string $kind = 'direct'): Collection
    {
        $kind = static::kind($kind);
        if ($kind === 'hub') {
            // trips of this hub that another hub (own or partner) delivers
            return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereNotNull('assigned_to')->whereColumn('assigned_to', '!=', 'logistichub_id')
                ->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
                ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
                ->orderBy('departure_date')->orderBy('id')->get();
        }
        if ($kind === 'wh') {
            // Part 144: only transfers still being loaded here: not after Truck left, not once the other warehouse receives
            return Whdeliverylog::with('truck', 'warehouse:id,name')->where('user_whid', $u->warehouse_id)->where('is_active', true)
                ->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
                ->when(Schema::hasColumn('whdeliverylogs', 'left_at'), fn ($q) => $q->whereNull('left_at'))
                ->whereDoesntHave('whtripinvoices', fn ($q) => $q->where('is_unloaded', true))
                ->orderBy('departure_date')->orderBy('id')->get();
        }
        // Part 58d: only trips whose route belongs to the user's own warehouse, so two warehouses on one hub never mix
        $routeIds = \App\Models\Warehouses\WarehouseRoute::where('warehouse_id', (int) $u->warehouse_id)->pluck('id');

        return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereColumn('assigned_to', 'logistichub_id')
            ->whereIn('route_id', $routeIds)->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
            ->orderBy('departure_date')->orderBy('id')->get();
    }

    /** All open trips of every kind (the number on the Scan app card). */
    public static function openCount(User $u): int
    {
        return collect(array_keys(static::KINDS))->sum(fn ($k) => static::openTrips($u, $k)->count());
    }

    /** What the picker sees of a trip. */
    public static function info(Deliverylog|Whdeliverylog $t): array
    {
        if ($t instanceof Whdeliverylog) {
            return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => null, 'name' => 'To '.($t->warehouse?->name ?? 'warehouse'), 'color' => static::WH_COLOR,
                'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => static::spaceOn($t), 'kind' => 'wh', 'to' => (int) $t->warehouse_id,
                'boxes' => Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', false)->count(), 'date' => $t->departure_date ? \Illuminate\Support\Carbon::parse($t->departure_date)->format('D, M j') : null];
        }
        if ($t->assigned_to && (int) $t->assigned_to !== (int) $t->logistichub_id) {
            $hub = (int) $t->assigned_to;

            return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => null, 'name' => HubAreas::name($hub), 'color' => HubAreas::color($hub),
                'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => static::spaceOn($t), 'kind' => 'hub', 'to' => $hub,
                'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(), 'date' => $t->departure_date?->format('D, M j')];
        }
        $r = Routes::ofTrip($t);
        $space = static::spaceOn($t);

        return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => $r?->id, 'name' => $r?->name ?? 'Route', 'color' => $r?->color ?? '#64748b',
            'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => $space, 'kind' => 'direct', 'to' => $r?->id, 'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(),
            'date' => $t->departure_date?->format('D, M j')];
    }

    public static function cap(Deliverylog|Whdeliverylog $t): int
    {
        return $t->truck ? TruckSpace::usable($t->truck, CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY;
    }

    /** Space taken on a trip (box sizes when they are on, else 1 a box). */
    public static function spaceOn(Deliverylog|Whdeliverylog $t): float
    {
        if ($t instanceof Whdeliverylog) {
            return (float) DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')->where('whtripinvoices.whdeliverylog_id', $t->id)
                ->where('whtripinvoices.is_unloaded', false)->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
        }
        return (float) DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
    }

    /** The trips this person is filling now (kept for the day). */
    public static function selection(User $u, string $kind = 'direct'): array
    {
        return array_values(array_map('intval', (array) Cache::get(static::selKey($u, $kind), [])));
    }

    public static function select(User $u, array $ids, string $kind = 'direct'): array
    {
        $ok = static::openTrips($u, $kind)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $ids = array_values(array_unique(array_filter(array_map('intval', $ids), fn ($i) => in_array($i, $ok, true))));
        Cache::put(static::selKey($u, $kind), $ids, now()->endOfDay());

        return $ids;
    }

    /** Direct keeps its old key, so a picker sorting during the update keeps the trips. */
    protected static function selKey(User $u, string $kind): string
    {
        $kind = static::kind($kind);

        return 'sort.open.'.$u->id.($kind === 'direct' ? '' : '.'.$kind);
    }

    /** The kind the picker used last today (Direct when none). */
    public static function lastKind(User $u): string
    {
        return static::kind(Cache::get('sort.kind.'.$u->id));
    }

    public static function rememberKind(User $u, string $kind): void
    {
        Cache::put('sort.kind.'.$u->id, static::kind($kind), now()->endOfDay());
    }

    /** @deprecated Part 58c: no docks any more. Kept so old callers still work. */
    public static function dock(array $ids, int $tripId): int
    {
        $at = array_search($tripId, $ids, true);

        return $at === false ? 0 : $at + 1;
    }

    /**
     * Scan one box.
     *
     * @return array{kind: string, code: string, big: string, sub: string, combo: ?string, btn: string, dock: ?int, color: ?string, trip: ?int}
     */
    public static function scan(User $u, array $ids, string $code, string $kind = 'direct'): array
    {
        // Part 60: this scan writes its own Box history event; the model hooks stay quiet meanwhile
        \App\Support\Boxes\BoxEvents::$quiet = true;
        try {
            return static::scanBox($u, $ids, $code, static::kind($kind));
        } finally {
            \App\Support\Boxes\BoxEvents::$quiet = false;
        }
    }

    protected static function scanBox(User $u, array $ids, string $code, string $kind = 'direct'): array
    {
        $code = Str::upper(trim($code));
        $out = fn (string $kind, string $big, string $sub, array $more = []) => static::record($u, $code, $kind, $more + ['big' => $big, 'sub' => $sub]) + ['kind' => $kind, 'code' => $code, 'big' => $big, 'sub' => $sub,
            'combo' => $more['combo'] ?? null, 'btn' => $more['btn'] ?? 'OK, scan next', 'dock' => $more['dock'] ?? null, 'color' => $more['color'] ?? null, 'trip' => $more['trip'] ?? null, 'set' => $more['set'] ?? null, 'rname' => $more['rname'] ?? null,
            'invoice' => $more['invoice'] ?? null, 'wh' => $more['wh'] ?? null, // Part 105: the box, for its photo
            'over' => $more['over'] ?? null]; // Part 113: over the truck space (a warning, not a stop)
        if ($code === '') {
            return $out('unknown', 'Box not found', 'Scan the box sticker or type its number.', ['btn' => 'OK']);
        }
        $boxes = Invoice::with('whSection')->where('invoice', $code)->latest('id')->get();
        $box = $boxes->first(fn ($b) => ! $b->is_delivered && (int) $b->warehouse_id === (int) $u->warehouse_id) ?? $boxes->first(fn ($b) => ! $b->is_delivered) ?? $boxes->first();
        if (! $box) {
            return $out('unknown', 'Box not found', 'No box '.$code.'. Check the number on the sticker, or type it.', ['btn' => 'OK']);
        }
        $where = trim(Str::title((string) $box->receiver_city).', '.Str::title((string) $box->receiver_province), ', ');
        $tag = $box->invoice.' · '.Str::limit((string) $box->receiver_name, 22).' · '.$where;
        $more = ['invoice' => $box->id, 'province' => $box->receiver_province, 'city' => $box->receiver_city, 'kind' => $kind];
        $back = $box->whSection ? 'Section '.$box->whSection->code.' · '.$box->whSection->name : 'its place in the warehouse';
        if ($box->is_delivered) {
            return $out('delivered', 'Delivered already', $tag.'. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        // Part 121: the customer picks it up here: it goes on no trip
        if ($pk = \App\Support\Pickups\CustomerPickups::waitingOf($box)) {
            return $out('hold', 'FOR CUSTOMER PICKUP', $tag.'. '.\App\Support\Pickups\CustomerPickups::line($pk).'. Keep it here, the customer is coming.', $more + ['btn' => 'OK, I\'ll keep it aside']);
        }
        // Part 65: a box on hold goes on no trip
        if ($hold = \App\Support\Boxes\Holds::of($box)) {
            return $out('hold', 'ON HOLD', $tag.'. '.\App\Support\Boxes\Holds::line($hold).'. Put it in section H.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $on = Tripinvoice::with('deliverylog')->where('invoice_id', $box->id)->whereHas('deliverylog')->latest('id')->first();
        // Part 68: a box already on a warehouse trip (not unloaded yet)
        $onWh = Whtripinvoice::with('whdeliverylog')->where('invoice_id', $box->id)->whereHas('whdeliverylog')->where('is_unloaded', false)->latest('id')->first();
        if ($kind === 'wh' && $onWh && in_array((int) $onWh->whdeliverylog_id, $ids, true)) {
            return $out('dup', '↺ Already scanned', 'It is on '.static::info($onWh->whdeliverylog)['name'].' already. Nothing changed.', $more + ['wh' => (int) $onWh->whdeliverylog_id]);
        }
        if ($onWh) {
            return $out('other_trip', 'On another trip', $tag.' is on warehouse trip '.$onWh->whdeliverylog?->trip_number.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if ($kind !== 'wh' && $on && in_array((int) $on->deliverylog_id, $ids, true)) {
            $info = static::info($on->deliverylog);

            return $out('dup', '↺ Already scanned', 'It is on '.$info['name'].' already. Nothing changed.', $more + ['trip' => (int) $on->deliverylog_id]);
        }
        if ($on) {
            return $out('other_trip', 'On another trip', $tag.' is on trip '.$on->deliverylog?->trip_number.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if ((int) $box->warehouse_id !== (int) $u->warehouse_id) {
            return $out('not_here', 'Not in this warehouse', $tag.' belongs to another warehouse. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        if (! $box->is_verified) {
            return $out('not_unloaded', 'Not unloaded yet', $tag.' was not scanned at Unload container. Unload it first.', $more + ['btn' => 'OK']);
        }
        if ($kind !== 'direct') {
            return static::scanTo($u, $ids, $box, $kind, $out, $more, $tag, $where, $back);
        }
        $rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city);
        if (! $rid && ($other = static::goesBy($u, $box, 'direct'))) {
            return $out('wrong_kind', 'Not Direct · goes by '.$other, $tag.' goes by '.$other.'. Put it back: '.$back.'. Sort it when '.Str::before($other, ' ·').' is chosen.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if (! $rid) {
            return $out('no_route', 'No route for '.(Str::title((string) $box->receiver_city) ?: 'this city'), $tag.' is on no route. Put it aside; the office is told.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $trips = Deliverylog::with('truck')->whereIn('id', $ids)->get()->sortBy(fn ($t) => array_search((int) $t->id, $ids, true))->values();
        $mine = $trips->where('route_id', $rid);
        $route = Routes::find((int) $u->warehouse_id, $rid);
        if ($mine->isEmpty()) {
            $open = $trips->map(fn ($t) => Routes::ofTrip($t)?->name)->filter()->unique()->join(', ') ?: 'none';

            return $out('wrong_route', 'Not for these trips', $where.' is on route '.($route?->name ?? '?').'. The open trips are '.$open.'. Put it back: '.$back.'.', $more + ['route' => $rid, 'btn' => 'OK, I\'ll put it back']);
        }
        $size = BoxSizes::spaceOf($box->boxtype);
        // Part 113 (board 145): no stop when the trucks are full: the box goes on the trip with the most room, with a warning
        [$trip, $over] = static::pickTrip($mine, $size);
        if ($trip->is_lock) {
            return $out('locked', 'Trip locked', 'Trip '.$trip->trip_number.' is locked. Ask the office.', $more + ['btn' => 'OK']);
        }
        app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        $over && static::tellOver($trip, $u, $route?->name ?? $trip->trip_number);

        return $out('ok', '➜ '.($route?->name ?? $trip->trip_number), $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').'. Take it to the truck.',
            $more + ['over' => $over ? ['space' => static::spaceOn($trip), 'cap' => static::cap($trip)] : null, 'route' => $rid, 'trip' => (int) $trip->id, 'dock' => null, 'color' => $route?->color, 'combo' => static::comboText($box, $trip), 'set' => static::setInfo($box, $trip), 'rname' => $route?->name]);
    }

    /**
     * Part 68: Hub and Warehouse. The box goes to the open trip of its hub (Hub areas) or of the warehouse its
     * section goes to (the box's assigned warehouse, as in Warehouse load). Anything else is NOT ALLOWED.
     */
    protected static function scanTo(User $u, array $ids, Invoice $box, string $kind, \Closure $out, array $more, string $tag, string $where, string $back): array
    {
        $to = $kind === 'hub' ? HubAreas::hubOf($box) : ($box->whSection?->to_warehouse_id ? (int) $box->whSection->to_warehouse_id : null);
        $label = static::KINDS[$kind];
        if (! $to) {
            $other = static::goesBy($u, $box, $kind);
            if ($other) {
                return $out('wrong_kind', 'Not '.$label.' · goes by '.$other, $tag.' goes by '.$other.'. Put it back: '.$back.'. Sort it when '.Str::before($other, ' ·').' is chosen.', $more + ['btn' => 'OK, I\'ll put it back']);
            }
            $why = $kind === 'hub' ? 'No hub covers '.($where ?: 'this place').' (Hub areas).' : 'Its section goes to no other warehouse.';

            return $out('no_route', $kind === 'hub' ? 'No hub for '.(Str::title((string) $box->receiver_city) ?: 'this city') : 'Not for another warehouse', $tag.'. '.$why.' Put it aside; the office is told.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $trips = ($kind === 'wh' ? Whdeliverylog::with('truck', 'warehouse:id,name') : Deliverylog::with('truck'))->whereIn('id', $ids)->get()
            ->sortBy(fn ($t) => array_search((int) $t->id, $ids, true))->values();
        $mine = $trips->filter(fn ($t) => (int) ($kind === 'wh' ? $t->warehouse_id : $t->assigned_to) === $to)->values();
        $name = $kind === 'wh' ? 'To '.(\App\Models\Warehouse::whereKey($to)->value('name') ?? 'warehouse') : HubAreas::name($to);
        if ($mine->isEmpty()) {
            $open = $trips->map(fn ($t) => static::info($t)['name'])->unique()->join(', ') ?: 'none';

            return $out('wrong_route', 'Not for these trips', $where.' goes to '.$name.'. The open trips are '.$open.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        $size = BoxSizes::spaceOf($box->boxtype);
        [$trip, $over] = static::pickTrip($mine, $size); // Part 113: no stop when full
        if ($kind === 'wh') {
            app(TripAssignment::class)->addToWarehouseTrip($trip, [$box]);
            static::loadedBySort($trip, $box, $u); // Part 124 (board 153): sorted onto a transfer trip = loaded, one scan
        } else {
            app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        }
        $info = static::info($trip);
        $over && static::tellOver($trip, $u, $name);

        return $out('ok', '➜ '.$name, $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').($kind === 'wh' ? '. Sorted and loaded in one scan. No need to scan it again at Load truck.' : '. Take it to the truck.'),
            $more + ['over' => $over ? ['space' => static::spaceOn($trip), 'cap' => static::cap($trip)] : null, $kind === 'wh' ? 'wh' : 'trip' => (int) $trip->id, 'dock' => null, 'color' => $info['color'], 'rname' => $name,
                'combo' => $kind === 'wh' ? null : static::comboText($box, $trip), 'set' => $kind === 'wh' ? null : static::setInfo($box, $trip)]);
    }

    /**
     * Part 124 (board 153): a box sorted onto a warehouse transfer trip is loaded too (who, when). Saving it sends
     * "In transit to provincial hub" to the consolidator (10-minute hold), the same as Warehouse load.
     */
    protected static function loadedBySort(Whdeliverylog $trip, Invoice $box, User $u): void
    {
        $row = Whtripinvoice::where('whdeliverylog_id', $trip->id)->where('invoice_id', $box->id)
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))->first();
        if (! $row) {
            return;
        }
        $row->forceFill(['is_loaded' => true, 'loaded_by' => $u->id, 'loaded_at' => now()])->save();
        \App\Support\Boxes\BoxEvents::log($box->id, 'wh_load', 'Loaded', ['user' => $u, 'result' => 'ok', 'ref_type' => 'wh_trip', 'ref_id' => $trip->id,
            'detail' => 'Sorted and loaded on transfer '.$trip->trip_number]);
    }

    /**
     * Part 113: the first trip with room; when none has room, the one with the most room (over the space).
     * @return array{0: Deliverylog|Whdeliverylog, 1: bool}
     */
    protected static function pickTrip($mine, float $size): array
    {
        $fit = $mine->first(fn ($t) => static::spaceOn($t) + $size <= static::cap($t));
        if ($fit) {
            return [$fit, false];
        }

        return [$mine->sortBy(fn ($t) => static::spaceOn($t) / max(1, static::cap($t)))->first(), true];
    }

    /** Part 113: the office bell, once a trip, when a box goes over the truck space. */
    protected static function tellOver(Deliverylog|Whdeliverylog $trip, User $u, string $name): void
    {
        if (! \Illuminate\Support\Facades\Cache::add('sort-over:'.($trip instanceof Whdeliverylog ? 'w' : 'd').$trip->id, 1, now()->addDays(14))) {
            return;
        }
        try {
            $office = User::where('is_admin', true)->get()->merge(User::role('super_admin')->get())->unique('id');
            \Filament\Notifications\Notification::make()->title('Over the truck space · trip '.$trip->trip_number)
                ->body($name.': '.\App\Support\BoxSizes::fmt(static::spaceOn($trip)).' / '.static::cap($trip).' on '.($trip->truck?->plate_no ?? 'the truck').' (sorted by '.$u->first_name.'). Check it fits, or move boxes to another trip.')
                ->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** Part 68: where else the box goes ("Hub · Baguio Hub"), for a box that is not for the kind being sorted. */
    public static function goesBy(User $u, Invoice $box, string $not): ?string
    {
        if ($not !== 'direct' && ($rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city))) {
            return 'Direct · '.(Routes::find((int) $u->warehouse_id, $rid)?->name ?? 'route');
        }
        if ($not !== 'hub' && ($hub = HubAreas::hubOf($box))) {
            return 'Hub · '.HubAreas::name($hub);
        }
        if ($not !== 'wh' && ($to = $box->whSection?->to_warehouse_id)) {
            return 'Warehouse · '.(\App\Models\Warehouse::whereKey($to)->value('name') ?? 'another warehouse');
        }

        return null;
    }

    /** "INV00412: 1 of 3 boxes of this customer. Find 2 more (Section C · Parañaque)." */
    public static function comboText(Invoice $box, Deliverylog $trip): ?string
    {
        if (! $box->set_key) {
            return null;
        }
        $set = Invoice::with('whSection')->where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get();
        if ($set->count() < 2) {
            return null;
        }
        $on = Tripinvoice::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $set->pluck('id'))->pluck('invoice_id')->flip();
        $left = $set->reject(fn ($b) => isset($on[$b->id]));
        if ($left->isEmpty()) {
            return 'Combo of '.$set->count().' boxes: all '.$set->count().' on this truck ✓';
        }
        $where = $left->map(fn ($b) => $b->whSection ? 'Section '.$b->whSection->code : null)->filter()->unique()->join(', ');

        return 'Combo: '.count($on).' of '.$set->count().' boxes of this customer. Find '.$left->count().' more'.($where ? ' ('.$where.')' : '').'.';
    }

    /**
     * Part 63: this customer's boxes (set) on this trip: total, on the trip, left in the pile, and one dot per box
     * (ok = on the trip before, now = this scan, wait = still in the pile). Null for a box alone.
     */
    public static function setInfo(Invoice $box, Deliverylog $trip): ?array
    {
        if (! $box->set_key) {
            return null;
        }
        $set = Invoice::with('whSection:id,code')->where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->orderBy('id')->get();
        if ($set->count() < 2) {
            return null;
        }
        $on = Tripinvoice::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $set->pluck('id'))->pluck('invoice_id')->flip();
        $left = $set->reject(fn ($b) => isset($on[$b->id]));

        return [
            'name' => Str::title((string) $box->receiver_name),
            'total' => $set->count(),
            'on' => count($on),
            'left' => $left->count(),
            'dots' => $set->values()->map(fn ($b, $i) => ['n' => $i + 1, 'state' => $b->id === $box->id ? 'now' : (isset($on[$b->id]) ? 'ok' : 'wait')])->all(),
            'where' => $left->map(fn ($b) => $b->whSection ? 'section '.$b->whSection->code : (! $b->is_verified ? 'not unloaded yet' : null))->filter()->unique()->join(', '),
        ];
    }

    /**
     * Part 63: at Done, the sets on these trips that are not complete, with where the missing boxes were last seen.
     *
     * @return Collection<int, array{name: string, inv: string, have: int, total: int, trip: string, missing: list<array{inv: string, where: string}>}>
     */
    public static function incompleteSets(array $tripIds): Collection
    {
        if (! $tripIds) {
            return collect();
        }
        $tis = Tripinvoice::with('deliverylog:id,trip_number')->whereIn('deliverylog_id', $tripIds)->get(['invoice_id', 'deliverylog_id']);
        $on = Invoice::whereIn('id', $tis->pluck('invoice_id'))->whereNotNull('set_key')->get(['id', 'invoice', 'set_key', 'receiver_name']);
        if ($on->isEmpty()) {
            return collect();
        }
        $tripOf = $tis->mapWithKeys(fn ($t) => [$t->invoice_id => $t->deliverylog?->trip_number]);
        $all = Invoice::with('whSection:id,code')->whereIn('set_key', $on->pluck('set_key')->unique())
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get()->groupBy('set_key');

        return $on->groupBy('set_key')->map(function ($have, $key) use ($all, $tripOf) {
            $every = $all[$key] ?? collect();
            $missing = $every->reject(fn ($b) => $have->contains('id', $b->id));

            return ['name' => Str::title((string) $have->first()->receiver_name), 'inv' => $have->first()->invoice, 'have' => $have->count(), 'total' => $every->count(),
                'trip' => (string) ($tripOf[$have->first()->id] ?? ''),
                'missing' => $missing->map(fn ($b) => ['inv' => $b->invoice, 'where' => $b->whSection ? 'last seen in section '.$b->whSection->code : (! $b->is_verified ? 'not unloaded yet' : 'not in a section')])->values()->all()];
        })->filter(fn ($c) => $c['total'] > $c['have'])->sortByDesc(fn ($c) => $c['total'] - $c['have'])->values();
    }

    /** Take back the person's last box put on a trip (↶ Undo). */
    public static function undo(User $u): ?string
    {
        $last = SortScan::where('user_id', $u->id)->where('result', 'ok')->whereNull('undone_at')->where('created_at', '>=', now()->subHours(12))->latest('id')->first();
        if (! $last) {
            return null;
        }
        if (! empty($last->whdeliverylog_id)) { // Part 68: off the warehouse trip
            $row = Whtripinvoice::with('whdeliverylog')->where('invoice_id', $last->invoice_id)->where('whdeliverylog_id', $last->whdeliverylog_id)->where('is_unloaded', false)->first();
            if ($row) { // Part 124: sorted = loaded, so Undo takes it off the trip even when loaded; the waiting status is not sent
                \App\Support\Connectors\Recorder::cancelWaiting('whload:'.$row->id);
                $row->delete();
                Invoice::whereKey($last->invoice_id)->update(['wh_is_assigned' => false]);
            }
            $last->update(['undone_at' => now()]);
            \App\Support\Boxes\BoxEvents::log($last->invoice_id, 'undo', 'Sort undone', ['user' => $u, 'code' => $last->code, 'result' => 'warn', 'ref_type' => 'wh_trip', 'ref_id' => $last->whdeliverylog_id,
                'detail' => 'Taken off '.($row?->whdeliverylog?->trip_number ? 'warehouse trip '.$row->whdeliverylog->trip_number : 'the warehouse trip')]);

            return $last->code;
        }
        $ti = Tripinvoice::with('deliverylog')->where('invoice_id', $last->invoice_id)->where('deliverylog_id', $last->deliverylog_id)->first();
        if ($ti && ! $ti->is_loaded) {
            app(TripAssignment::class)->removeFromDeliveryTrip($ti);
        }
        $last->update(['undone_at' => now()]);
        \App\Support\Boxes\BoxEvents::log($last->invoice_id, 'undo', 'Sort undone', ['user' => $u, 'code' => $last->code, 'result' => 'warn', 'ref_type' => 'trip', 'ref_id' => $last->deliverylog_id,
            'detail' => 'Taken off '.($ti?->deliverylog?->trip_number ? 'trip '.$ti->deliverylog->trip_number : 'the trip')]);

        return $last->code;
    }

    protected static function record(User $u, string $code, string $kind, array $more): array
    {
        SortScan::create(['user_id' => $u->id, 'warehouse_id' => $u->warehouse_id, 'logistichub_id' => $u->logistichub_id, 'invoice_id' => $more['invoice'] ?? null,
            'code' => Str::limit($code, 60, ''), 'deliverylog_id' => $more['trip'] ?? null, 'route_id' => $more['route'] ?? null, 'result' => $kind]
            + ((static::$kindCol ??= Schema::hasColumn('sort_scans', 'kind')) ? ['kind' => $more['kind'] ?? 'direct', 'whdeliverylog_id' => $more['wh'] ?? null] : []) + [
            'province' => isset($more['province']) ? Str::limit((string) $more['province'], 120, '') : null, 'city' => isset($more['city']) ? Str::limit((string) $more['city'], 120, '') : null]);
        if ($code !== '') {
            $ok = $kind === 'ok';
            \App\Support\Boxes\BoxEvents::log($more['invoice'] ?? null, 'sort', $ok ? 'Sorted to '.ltrim((string) ($more['big'] ?? ''), '➜ ') : 'Sort refused · '.($more['big'] ?? $kind),
                ['user' => $u, 'code' => $code, 'result' => $ok ? 'ok' : (in_array($kind, ['full', 'dup'], true) ? 'warn' : 'bad'), 'detail' => $more['sub'] ?? null,
                    'ref_type' => isset($more['trip']) ? 'trip' : (isset($more['wh']) ? 'wh_trip' : null), 'ref_id' => $more['trip'] ?? $more['wh'] ?? null]);
        }

        return [];
    }

    /**
     * Stops of a trip in delivery order (the order of the route's places, then the rest), with the load order:
     * the last stop goes on the truck first, so the first stop is at the door.
     *
     * @return list<array{city: string, province: string, boxes: int, load: int}>
     */
    public static function loadOrder(Deliverylog $t): array
    {
        $route = Routes::ofTrip($t);
        $order = $route ? $route->places()->orderBy('id')->get()->map(fn ($p) => $p->province_key.'|'.($p->city_key ?? ''))->values()->flip() : collect();
        $stops = DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->get(['invoices.receiver_province as p', 'invoices.receiver_city as c'])
            ->groupBy(fn ($r) => Routes::pk($r->p).'|'.Routes::ck($r->c))
            ->map(fn ($g, $k) => ['city' => Str::title((string) $g->first()->c), 'province' => Str::title((string) $g->first()->p), 'boxes' => $g->count(),
                'rank' => $order[$k] ?? $order[Str::before($k, '|').'|'] ?? 999])
            ->sortBy(fn ($s) => [$s['rank'], $s['city']])->values();
        $n = $stops->count();

        return $stops->values()->map(fn ($s, $i) => ['city' => $s['city'], 'province' => $s['province'], 'boxes' => $s['boxes'], 'load' => $n - $i])->all();
    }

    /** Today's sorting of a warehouse hub: per trip, rejects, combos still missing (the office's live view). */
    public static function today(int $hubId, ?int $warehouseId = null): array
    {
        $scans = SortScan::where('logistichub_id', $hubId)->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))->whereDate('created_at', today())->whereNull('undone_at')->latest('id')->get();

        return [
            'scans' => $scans,
            'ok' => $scans->where('result', 'ok')->count(),
            'bad' => $scans->whereIn('result', static::BAD)->count(),
            'full' => $scans->where('result', 'full')->count(),
            'byTrip' => $scans->where('result', 'ok')->countBy('deliverylog_id')->all(),
            'noRoute' => $scans->where('result', 'no_route')->groupBy(fn ($s) => Routes::pk($s->province).'|'.Routes::ck($s->city))
                ->map(fn ($g) => ['province' => Str::title((string) $g->first()->province), 'city' => Str::title((string) $g->first()->city), 'n' => $g->count(), 'codes' => $g->pluck('code')->unique()->take(5)->values()->all()])
                ->sortByDesc('n')->values(),
            'people' => $scans->groupBy('user_id')->map(fn ($g) => ['name' => $g->first()->user?->first_name ?? 'Someone', 'n' => $g->where('result', 'ok')->count()])->values(),
        ];
    }

    /** Combos of the open trips that are not whole yet: customer, boxes on the trip / all, where the rest are. */
    public static function openCombos(array $tripIds): Collection
    {
        if (! $tripIds) {
            return collect();
        }
        $on = Invoice::with('whSection')->whereIn('id', Tripinvoice::whereIn('deliverylog_id', $tripIds)->pluck('invoice_id'))->whereNotNull('set_key')->get();
        $sets = $on->groupBy('set_key');
        $all = Invoice::with('whSection')->whereIn('set_key', $sets->keys())->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get()->groupBy('set_key');

        return $sets->map(function ($g, $k) use ($all) {
            $every = $all[$k] ?? collect();
            $left = $every->reject(fn ($b) => $g->contains('id', $b->id));

            return ['name' => (string) $g->first()->receiver_name, 'inv' => $g->first()->invoice, 'have' => $g->count(), 'total' => $every->count(),
                'where' => $left->map(fn ($b) => $b->whSection ? 'Section '.$b->whSection->code : null)->filter()->unique()->join(', ')];
        })->filter(fn ($c) => $c['total'] > $c['have'])->values();
    }
}
