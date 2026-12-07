#!/usr/bin/env bash
#
# Dispatch System — Part 58d: own warehouse trips only
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part58d-own-warehouse.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/SortLive.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/SortLive.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Services\TripAssignment;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
use App\Support\Warehouses\Sorter;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/**
 * Warehouse → Sort to trips (Parts 57–58, board 99 B–F): the office's live view of the Scan app's
 * Sort to trips. Trips filling up, combos not whole, every scan, the boxes that were NOT ALLOWED,
 * the route a no-route box most likely belongs to (rules, or the AI when on), and the end-of-sort note.
 */
class SortLive extends Page
{
    protected string $view = 'filament.warehouse.sort-live';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowsRightLeft;

    protected static ?string $navigationLabel = 'Sort to trips';

    protected static ?string $title = 'Sort to trips';

    protected static ?string $slug = 'sort-to-trips';

    /** @var list<string> the end-of-sort note, once written */
    public array $note = [];

    public bool $noteAi = false;

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return Sorter::ready() && $u?->warehouse_id && $u->logistichub_id;
    }

    public function getTitle(): string|Htmlable
    {
        return 'Sort to trips';
    }

    public function getSubheading(): ?string
    {
        return 'Live from the Scan app: boxes taken off the pile go on the trip of their route. Not allowed boxes go back. Updates every 10 seconds.';
    }

    /** Put a city that has no route on the route suggested (the office approves). */
    public function addPlace(string $province, string $city, int $routeId): void
    {
        $u = Auth::user();
        if (! Routes::find((int) $u->warehouse_id, $routeId)) {
            return;
        }
        Routes::setPlace((int) $u->warehouse_id, $routeId, $province, $city ?: null, true, $u);
        Notification::make()->title(($city ?: $province).' is now on '.Routes::find((int) $u->warehouse_id, $routeId)?->name)->body('Its boxes can be sorted onto that route’s trips.')->success()->send();
    }

    /** The office puts a NOT ALLOWED box on a trip anyway (only the office can). */
    public function putAnyway(int $invoiceId, int $tripId): void
    {
        $u = Auth::user();
        $trip = Sorter::openTrips($u)->firstWhere('id', $tripId);
        $box = Invoice::where('warehouse_id', $u->warehouse_id)->find($invoiceId);
        if (! $trip || ! $box) {
            return;
        }
        try {
            $n = app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        } catch (\Throwable $e) {
            Notification::make()->title('Could not add it')->body($e->getMessage())->danger()->send();

            return;
        }
        Notification::make()->title($n ? $box->invoice.' is on '.$trip->trip_number : $box->invoice.' is on a trip already')->success()->send();
    }

    public function writeNote(bool $ai = false): void
    {
        $u = Auth::user();
        $trips = Sorter::openTrips($u)->map(fn (Deliverylog $t) => Sorter::info($t))->values()->all();
        $s = SortAi::summary((int) $u->warehouse_id, (int) $u->logistichub_id, $trips, $ai);
        $this->note = $s['lines'];
        $this->noteAi = $s['ai'];
    }

    protected function getViewData(): array
    {
        $u = Auth::user();
        $wh = (int) $u->warehouse_id;
        $hub = (int) $u->logistichub_id;
        $open = Sorter::openTrips($u);
        $trips = $open->map(fn (Deliverylog $t) => Sorter::info($t) + ['stops' => Sorter::loadOrder($t)])->values();
        $today = Sorter::today($hub, $wh);
        $bad = $today['scans']->whereIn('result', [...Sorter::BAD, 'full'])->take(12)
            ->map(fn ($s) => ['s' => $s, 'route' => $s->result === 'no_route' ? SortAi::routeFor($wh, $s->province, $s->city, $s->invoice?->receiver_address) : null,
                'into' => $s->route_id ? $trips->firstWhere('route', $s->route_id) : null]);

        return [
            'noRoutes' => ! Routes::has($wh),
            'trips' => $trips, 'today' => $today, 'bad' => $bad,
            'combos' => Sorter::openCombos($trips->pluck('id')->all()),
            'fixes' => SortAi::routeFixes($wh, $hub),
            'aiOn' => SortAi::on(),
            'log' => $today['scans']->take(25),
            'routesUrl' => \App\Filament\Warehouse\Pages\Routes::getUrl(),
            'labels' => ['ok' => '✅', 'dup' => '↺', 'full' => '⚠️', 'undo' => '↶'],
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Warehouses/SortAi.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/SortAi.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Warehouses;

use App\Models\User;
use App\Models\Warehouses\SortScan;
use App\Support\Ai\Ai;
use App\Support\Ai\AiUnavailable;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Str;

/**
 * Part 58 (board 99 F): help for Sort to trips. The rules always give an answer; the AI (Settings → AI →
 * "Sort to trips helper") only reads messy addresses and writes the end-of-sort summary. The office approves
 * every change; the scan itself is decided by the routes, never by the AI.
 */
class SortAi
{
    public const FEATURE = 'sort_ai';

    public static function on(): bool
    {
        try {
            return Ai::enabled(static::FEATURE);
        } catch (\Throwable) {
            return false;
        }
    }

    /**
     * 1 · Before sorting: which trips to open, and routes of today with waiting boxes but no trip yet.
     *
     * @param  list<array>  $open  Sorter::info() of the open trips
     * @return array{open: list<array{name: string, color: string, wait: int}>, missing: list<array{name: string, color: string, wait: int}>}
     */
    public static function tripsToOpen(User $u, array $open, array $waiting): array
    {
        $routes = Routes::of((int) $u->warehouse_id);
        $hasTrip = collect($open)->pluck('route')->filter()->flip();
        $out = ['open' => [], 'missing' => []];
        foreach ($routes as $r) {
            $w = (int) ($waiting[$r->id] ?? 0);
            if (! $w) {
                continue;
            }
            $row = ['name' => $r->name, 'color' => $r->color, 'wait' => $w];
            if (isset($hasTrip[$r->id])) {
                $out['open'][] = $row;
            } elseif (Routes::isDay($r)) {
                $out['missing'][] = $row;
            }
        }
        usort($out['open'], fn ($a, $b) => $b['wait'] <=> $a['wait']);

        return $out;
    }

    /**
     * 2 · A box whose city is on no route: the route it most likely belongs to.
     * Rules: the route that has the most places in the same province. AI (when on): reads the full address.
     *
     * @return array{route: int, name: string, color: string, why: string, ai: bool}|null
     */
    public static function routeFor(int $warehouseId, ?string $province, ?string $city, ?string $address = null): ?array
    {
        $routes = Routes::of($warehouseId);
        if ($routes->isEmpty()) {
            return null;
        }
        $pk = Routes::pk($province);
        $byProv = $routes->map(fn ($r) => ['r' => $r, 'n' => $r->places->where('province_key', $pk)->count()])->filter(fn ($x) => $x['n'] > 0)->sortByDesc('n');
        $rule = $byProv->first();
        $pick = $rule ? ['route' => (int) $rule['r']->id, 'name' => $rule['r']->name, 'color' => $rule['r']->color,
            'why' => 'Same province: '.$rule['r']->name.' has '.$rule['n'].' '.Str::plural('place', $rule['n']).' in '.Str::title((string) $province).'.', 'ai' => false] : null;
        if (! static::on()) {
            return $pick;
        }
        $key = 'sortai.route.'.$warehouseId.'.'.md5($pk.'|'.Routes::ck($city).'|'.$address.'|'.$routes->max('updated_at'));
        try {
            $ai = Cache::remember($key, now()->addDay(), fn () => Ai::json(static::FEATURE,
                'You help a Philippine delivery warehouse. A box address is on no delivery route. Pick the one route whose places are nearest to the address, '
                .'by road, inside the same area. Answer as {"route_id": id, "reason": "one short sentence"}; answer {"route_id": null} when none is near.',
                json_encode(['address' => $address, 'city' => $city, 'province' => $province,
                    'routes' => $routes->map(fn ($r) => ['id' => $r->id, 'name' => $r->name, 'places' => $r->places->map(fn ($p) => trim(($p->city ? $p->city.', ' : 'all of ').$p->province))->values()])->values()], JSON_UNESCAPED_UNICODE),
                'fast', 300));
            $r = isset($ai['route_id']) ? $routes->firstWhere('id', (int) $ai['route_id']) : null;
            if ($r) {
                return ['route' => (int) $r->id, 'name' => $r->name, 'color' => $r->color, 'why' => Str::limit((string) ($ai['reason'] ?? ''), 180), 'ai' => true];
            }
        } catch (AiUnavailable|\Throwable) {
            // the rules' answer stays
        }

        return $pick;
    }

    /**
     * 3 · Routes to fix: cities rejected as "no route" this week, with the route they most likely belong to.
     *
     * @return list<array{province: string, city: string, n: int, route: ?array}>
     */
    public static function routeFixes(int $warehouseId, int $hubId): array
    {
        return SortScan::where('logistichub_id', $hubId)->where('warehouse_id', $warehouseId)->where('result', 'no_route')->whereNull('undone_at')->where('created_at', '>=', now()->subDays(7))
            ->get(['province', 'city', 'code'])
            ->groupBy(fn ($s) => Routes::pk($s->province).'|'.Routes::ck($s->city))
            ->reject(fn ($g) => Routes::routeIdFor($warehouseId, $g->first()->province, $g->first()->city)) // fixed already
            ->map(fn ($g) => ['province' => Str::title((string) $g->first()->province), 'city' => Str::title((string) $g->first()->city), 'n' => $g->pluck('code')->unique()->count(),
                'route' => static::routeFor($warehouseId, $g->first()->province, $g->first()->city)])
            ->sortByDesc('n')->values()->take(8)->all();
    }

    /**
     * 4 · The end-of-sort summary: what went well, what is missing, what to do tomorrow.
     * Rules write it; the AI (when on) writes it in plain words from the same numbers.
     *
     * @return array{lines: list<string>, ai: bool}
     */
    public static function summary(int $warehouseId, int $hubId, array $trips, bool $useAi = false): array
    {
        $t = Sorter::today($hubId, $warehouseId);
        $combos = Sorter::openCombos(collect($trips)->pluck('id')->all());
        $full = collect($trips)->filter(fn ($x) => $x['cap'] && $x['space'] >= $x['cap'])->pluck('name')->all();
        $waiting = Routes::waiting($warehouseId, $hubId);
        $bad = $t['scans']->whereIn('result', Sorter::BAD)->countBy('result');
        $lines = [
            '✅ '.$t['ok'].' '.Str::plural('box', $t['ok']).' sorted onto '.count($t['byTrip']).' '.Str::plural('trip', count($t['byTrip'])).($full ? '; full: '.implode(', ', $full) : '').'.',
            '❌ '.$t['bad'].' not allowed'.($bad->isNotEmpty() ? ' ('.$bad->map(fn ($n, $k) => $n.' '.str_replace('_', ' ', $k))->join(', ').')' : '').'.',
        ];
        if ($combos->isNotEmpty()) {
            $lines[] = '📦 Combos not whole: '.$combos->take(3)->map(fn ($c) => $c['inv'].' ('.$c['have'].'/'.$c['total'].($c['where'] ? ', '.$c['where'] : '').')')->join(', ').'.';
        }
        $next = Routes::of($warehouseId)->filter(fn ($r) => ($waiting[$r->id] ?? 0) > 0)->map(fn ($r) => $r->name.' '.$waiting[$r->id])->take(4)->join(', ');
        if ($next !== '') {
            $lines[] = '➡ Still waiting by route: '.$next.'.';
        }
        if (! $useAi || ! static::on()) {
            return ['lines' => $lines, 'ai' => false];
        }
        try {
            $text = Ai::text(static::FEATURE,
                'You write a short end-of-shift note for a warehouse office in the Philippines, in plain English. Use the numbers given, nothing else. '
                .'Three to five short lines: what went well, what is missing, and one or two concrete things to do tomorrow (which route trips to open early, which cities to put on a route).',
                implode("\n", $lines).' Rejected cities with no route this week: '.collect(static::routeFixes($warehouseId, $hubId))->map(fn ($f) => $f['city'].' ('.$f['n'].')')->join(', '),
                'fast', 400);
            $ai = array_values(array_filter(array_map('trim', preg_split('/\R/', $text))));

            return ['lines' => $ai ?: $lines, 'ai' => (bool) $ai];
        } catch (AiUnavailable|\Throwable) {
            return ['lines' => $lines, 'ai' => false];
        }
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Warehouses/Sorter.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Sorter.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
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
    public const BAD = ['wrong_route', 'no_route', 'other_trip', 'delivered', 'unknown', 'not_here', 'not_unloaded', 'locked'];

    public static function ready(): bool
    {
        return Schema::hasTable('sort_scans') && Routes::ready() && Routes::tripColumn();
    }

    /** May this person sort? A warehouse person whose warehouse has routes. */
    public static function allowed(?User $u): bool
    {
        return $u && static::ready() && $u->warehouse_id && $u->logistichub_id && Routes::has((int) $u->warehouse_id);
    }

    /** Open route trips of the person's warehouse: direct, with a route, not locked, not on the road. */
    public static function openTrips(User $u): Collection
    {
        // Part 58d: only trips whose route belongs to the user's own warehouse, so two warehouses on one hub never mix
        $routeIds = \App\Models\Warehouses\WarehouseRoute::where('warehouse_id', (int) $u->warehouse_id)->pluck('id');

        return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereColumn('assigned_to', 'logistichub_id')
            ->whereIn('route_id', $routeIds)->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
            ->orderBy('departure_date')->orderBy('id')->get();
    }

    /** What the picker sees of a trip. */
    public static function info(Deliverylog $t): array
    {
        $r = Routes::ofTrip($t);
        $space = static::spaceOn($t);

        return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => $r?->id, 'name' => $r?->name ?? 'Route', 'color' => $r?->color ?? '#64748b',
            'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => $space, 'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(),
            'date' => $t->departure_date?->format('D, M j')];
    }

    public static function cap(Deliverylog $t): int
    {
        return $t->truck ? TruckSpace::usable($t->truck, CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY;
    }

    /** Space taken on a trip (box sizes when they are on, else 1 a box). */
    public static function spaceOn(Deliverylog $t): float
    {
        return (float) DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
    }

    /** The trips this person is filling now (kept for the day). */
    public static function selection(User $u): array
    {
        return array_values(array_map('intval', (array) Cache::get('sort.open.'.$u->id, [])));
    }

    public static function select(User $u, array $ids): array
    {
        $ok = static::openTrips($u)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $ids = array_values(array_unique(array_filter(array_map('intval', $ids), fn ($i) => in_array($i, $ok, true))));
        Cache::put('sort.open.'.$u->id, $ids, now()->endOfDay());

        return $ids;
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
    public static function scan(User $u, array $ids, string $code): array
    {
        $code = Str::upper(trim($code));
        $out = fn (string $kind, string $big, string $sub, array $more = []) => static::record($u, $code, $kind, $more) + ['kind' => $kind, 'code' => $code, 'big' => $big, 'sub' => $sub,
            'combo' => $more['combo'] ?? null, 'btn' => $more['btn'] ?? 'OK, scan next', 'dock' => $more['dock'] ?? null, 'color' => $more['color'] ?? null, 'trip' => $more['trip'] ?? null];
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
        $more = ['invoice' => $box->id, 'province' => $box->receiver_province, 'city' => $box->receiver_city];
        $back = $box->whSection ? 'Section '.$box->whSection->code.' · '.$box->whSection->name : 'its place in the warehouse';
        if ($box->is_delivered) {
            return $out('delivered', 'Delivered already', $tag.'. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        $on = Tripinvoice::with('deliverylog')->where('invoice_id', $box->id)->whereHas('deliverylog')->latest('id')->first();
        if ($on && in_array((int) $on->deliverylog_id, $ids, true)) {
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
        $rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city);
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
        $trip = $mine->first(fn ($t) => static::spaceOn($t) + $size <= static::cap($t));
        if (! $trip) {
            $t = $mine->first();

            return $out('full', '⚠ Truck full: '.($route?->name ?? 'route'), static::spaceOn($t).' / '.static::cap($t).' space on '.($t->truck?->plate_no ?? 'the truck').'. Put it aside for the next '.($route?->name ?? '').' trip, or ask the office for one more trip.',
                $more + ['route' => $rid, 'trip' => (int) $t->id, 'btn' => 'OK, I\'ll put it aside']);
        }
        if ($trip->is_lock) {
            return $out('locked', 'Trip locked', 'Trip '.$trip->trip_number.' is locked. Ask the office.', $more + ['btn' => 'OK']);
        }
        app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);

        return $out('ok', '➜ '.($route?->name ?? $trip->trip_number), $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').'. Take it to the truck.',
            $more + ['route' => $rid, 'trip' => (int) $trip->id, 'dock' => null, 'color' => $route?->color, 'combo' => static::comboText($box, $trip)]);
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

    /** Take back the person's last box put on a trip (↶ Undo). */
    public static function undo(User $u): ?string
    {
        $last = SortScan::where('user_id', $u->id)->where('result', 'ok')->whereNull('undone_at')->where('created_at', '>=', now()->subHours(12))->latest('id')->first();
        if (! $last) {
            return null;
        }
        $ti = Tripinvoice::with('deliverylog')->where('invoice_id', $last->invoice_id)->where('deliverylog_id', $last->deliverylog_id)->first();
        if ($ti && ! $ti->is_loaded) {
            app(TripAssignment::class)->removeFromDeliveryTrip($ti);
        }
        $last->update(['undone_at' => now()]);

        return $last->code;
    }

    protected static function record(User $u, string $code, string $kind, array $more): array
    {
        SortScan::create(['user_id' => $u->id, 'warehouse_id' => $u->warehouse_id, 'logistichub_id' => $u->logistichub_id, 'invoice_id' => $more['invoice'] ?? null,
            'code' => Str::limit($code, 60, ''), 'deliverylog_id' => $more['trip'] ?? null, 'route_id' => $more['route'] ?? null, 'result' => $kind,
            'province' => isset($more['province']) ? Str::limit((string) $more['province'], 120, '') : null, 'city' => isset($more['city']) ? Str::limit((string) $more['city'], 120, '') : null]);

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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/SortTripsPart56Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortTripsPart56Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Scan\Pages\SortTrips;
use App\Filament\Warehouse\Pages\PlanTrips;
use App\Filament\Warehouse\Pages\SortLive;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\SortScan;
use App\Models\Warehouses\WarehouseRoute;
use App\Services\TripAssignment;
use App\Support\Warehouses\RoutePlan;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
use App\Support\Warehouses\Sorter;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    Cache::flush();
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true]);
    Truck::query()->update(['is_assigned' => false, 'is_active' => true]);
    DB::table('hub_areas')->delete();
    $trucks = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->get();
    $this->t1 = $trucks[0];
    $this->t2 = $trucks[1] ?? $trucks[0];
    $base = Invoice::firstOrFail();
    $n = 0;
    $this->box = function (string $prov, string $city, ?string $no = null, array $more = []) use ($base, &$n) {
        $n++;
        $i = $base->replicate();
        $i->forceFill(array_merge(['invoice' => $no ?? 'S'.str_pad((string) $n, 5, '0', STR_PAD_LEFT), 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true,
            'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'boxtype' => 'Regular',
            'receiver_name' => 'Customer '.$n, 'receiver_mobile_no' => '0917'.str_pad((string) $n, 7, '0', STR_PAD_LEFT), 'set_key' => null], $more))->save();

        return $i->fresh();
    };
    $this->south = Routes::save($this->wh->id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => [], 'truck_id' => $this->t1->id], $this->user);
    $this->cav = Routes::save($this->wh->id, null, ['name' => 'Cavite', 'color' => '#f59e0b', 'days' => [], 'truck_id' => $this->t2->id], $this->user);
    $off = collect(Routes::DAYS)->keys()->reject(fn ($d) => $d === strtolower(today()->format('D')))->values()->all();
    $this->bat = Routes::save($this->wh->id, null, ['name' => 'Batangas', 'color' => '#0ea5a4', 'days' => array_slice($off, 0, 2), 'truck_id' => null], $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Parañaque', true, $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Pasay', true, $this->user);
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, true, $this->user);
    Routes::setPlace($this->wh->id, $this->bat->id, 'Batangas', 'Lipa', true, $this->user);
    Routes::forget();
});

it('plans Direct by route on Plan trips: one trip per route, off-day routes switched off with a suggestion, and creates trips with their route', function () {
    foreach (range(1, 3) as $i) {
        ($this->box)('Metro Manila', 'Parañaque');
    }
    ($this->box)('Metro Manila', 'Pasay');
    ($this->box)('Cavite', 'Bacoor');
    ($this->box)('Cavite', 'Imus');
    ($this->box)('Batangas', 'Lipa');
    ($this->box)('Laguna', 'Calamba'); // no route

    $page = Livewire::test(PlanTrips::class)->assertSee('By route')->assertSet('planMode', 'route')
        ->assertSee('MM-South')->assertSee('Cavite')->assertSee('Not a day of this route')->assertSee('No route · 1 box');
    $trips = collect($page->get('routeTrips'));
    $south = $trips->firstWhere('route', $this->south->id);
    $bat = $trips->firstWhere('route', $this->bat->id);
    expect($south['boxes'])->toBe(4)->and($south['on'])->toBeTrue()->and($south['truck_id'])->toBe($this->t1->id)
        ->and($bat['on'])->toBeFalse()->and($bat['mergeInto'])->not->toBeNull();

    $page->call('mergeRouteTrip', $trips->search(fn ($t) => $t['route'] === $this->bat->id));
    expect(collect($page->get('routeTrips'))->pluck('name')->join('|'))->toContain(' + Batangas');

    $page->call('createRouteAll')->assertHasNoErrors();
    $made = Deliverylog::whereNotNull('route_id')->get();
    expect($made)->toHaveCount(2)->and($made->pluck('route_id')->sort()->values()->all())->toBe([$this->south->id, $this->cav->id])
        ->and(Tripinvoice::where('deliverylog_id', $made->firstWhere('route_id', $this->south->id)->id)->count())->toBe(5) // 4 + Lipa (Batangas put on MM-South)
        ->and(Invoice::where('receiver_city', 'Lipa')->value('is_assigned'))->toBeTruthy()
        ->and(Invoice::where('receiver_city', 'Calamba')->value('is_assigned'))->toBeFalsy();

    $page->call('setPlanMode', 'ai')->assertSet('planMode', 'ai');
    expect(RoutePlan::byRoute($this->wh->id))->toBeFalse();
});

it('splits a route that is bigger than its truck', function () {
    $this->t1->forceFill(['capacity' => 2, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Pasay');
    $page = Livewire::test(PlanTrips::class);
    $south = collect($page->get('routeTrips'))->where('route', $this->south->id)->values();
    expect($south)->toHaveCount(2)->and($south[0]['name'])->toBe('MM-South · 1/2')->and($south[0]['split'])->toBeTrue();
});

function routeTrip(object $t, int $routeId, ?int $truckId): Deliverylog
{
    return Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $t->user->logistichub_id,
        'assigned_to' => $t->user->logistichub_id, 'user_id' => $t->user->id, 'made_by' => 'manual', 'route_id' => $routeId, 'truck_id' => $truckId]);
}

it('sorts a scanned box onto the trip of its route, and refuses the rest', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id, $b->id]);
    $p = ($this->box)('NCR', 'Paranaque City', 'SRT001');
    ($this->box)('Cavite', 'Bacoor', 'SRT002');
    ($this->box)('Batangas', 'Lipa', 'SRT003');
    ($this->box)('Laguna', 'Calamba', 'SRT004');
    $other = routeTrip($this, $this->south->id, null);
    $on = ($this->box)('Metro Manila', 'Pasay', 'SRT005');
    app(TripAssignment::class)->addToDeliveryTrip($other, [$on]);

    $r = Sorter::scan($this->user, $ids, 'srt001');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ MM-South')->and($r['trip'])->toBe($a->id)
        ->and(Tripinvoice::where('deliverylog_id', $a->id)->where('invoice_id', $p->id)->exists())->toBeTrue();
    expect(Sorter::scan($this->user, $ids, 'SRT002')['big'])->toBe('➜ Cavite')
        ->and(Sorter::scan($this->user, $ids, 'SRT001')['kind'])->toBe('dup')
        ->and(Sorter::scan($this->user, $ids, 'SRT003'))->toMatchArray(['kind' => 'wrong_route', 'big' => 'Not for these trips', 'btn' => 'OK, I\'ll put it back'])
        ->and(Sorter::scan($this->user, $ids, 'SRT004')['kind'])->toBe('no_route')
        ->and(Sorter::scan($this->user, $ids, 'SRT005')['kind'])->toBe('other_trip')
        ->and(Sorter::scan($this->user, $ids, 'NOPE1')['kind'])->toBe('unknown');

    // the truck is full: not added
    $this->t1->forceFill(['capacity' => 1, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Pasay', 'SRT006');
    expect(Sorter::scan($this->user, $ids, 'SRT006')['kind'])->toBe('full')
        ->and(Invoice::where('invoice', 'SRT006')->value('is_assigned'))->toBeFalsy();

    // undo takes the last box back off its trip
    expect(Sorter::undo($this->user))->toBe('SRT002')
        ->and(Invoice::where('invoice', 'SRT002')->value('is_assigned'))->toBeFalsy()
        ->and(SortScan::where('result', 'ok')->whereNotNull('undone_at')->count())->toBe(1);
});

it('tells the picker about a combo that is not whole, and gives the load order', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $ids = Sorter::select($this->user, [$a->id]);
    $same = ['receiver_name' => 'Ana Cruz', 'receiver_mobile_no' => '09170000001'];
    ($this->box)('Metro Manila', 'Parañaque', 'CMB001', $same);
    ($this->box)('Metro Manila', 'Parañaque', 'CMB002', $same);
    ($this->box)('Metro Manila', 'Pasay', 'CMB003');
    $r = Sorter::scan($this->user, $ids, 'CMB001');
    expect($r['combo'])->toContain('1 of 2 boxes')->and($r['combo'])->toContain('Find 1 more');
    expect(Sorter::scan($this->user, $ids, 'CMB002')['combo'])->toContain('all 2 on this truck');
    Sorter::scan($this->user, $ids, 'CMB003');
    $order = Sorter::loadOrder($a);
    expect(collect($order)->pluck('city')->all())->toBe(['Parañaque', 'Pasay'])
        ->and($order[0]['load'])->toBe(2)->and($order[1]['load'])->toBe(1);
});

it('runs Sort to trips in the Scan app: pick the trips, scan, NOT ALLOWED blocks until OK, done shows the load order', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    ($this->box)('Metro Manila', 'Pasay', 'APP001');
    ($this->box)('Batangas', 'Lipa', 'APP002');
    ($this->box)('Cavite', 'Imus', 'APP003');

    Livewire::test(ScanApp::class)->call('loadHome')->assertSee('Sort to trips')->assertSee('Scan any box on top');
    $page = Livewire::test(SortTrips::class)->assertSee('Which trips are you filling?')->assertSee('MM-South')->assertDontSee('Dock 1')
        ->set('tick', [])->call('toggle', $b->id)->call('toggle', $a->id)->call('start')->assertSet('screen', 'scan')->assertSet('picked', [$b->id, $a->id])
        ->call('sortScan', 'APP001')->assertSee('➜ MM-South')->assertDontSee('DOCK')->assertDispatched('ds-sort-result', kind: 'ok')
        ->call('sortScan', 'APP002')->assertSee('NOT ALLOWED')->assertSee('Not for these trips')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'APP003'); // blocked until OK
    expect(Invoice::where('invoice', 'APP003')->value('is_assigned'))->toBeFalsy();
    $page->call('ok')->call('sortScan', 'APP003')->assertSee('➜ Cavite');
    $page->call('done')->assertSee('Load the trucks in this order')->assertSee('Load Pasay');
    expect(Sorter::selection($this->user))->toBe([$b->id, $a->id]);
});

it('shows the office the live view, suggests a route for a no-route box, and writes the end-of-sort note', function () {
    $a = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id]);
    ($this->box)('Cavite', 'Silang', 'LIV001');
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, false, $this->user); // Cavite has only its cities now
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', 'Bacoor', true, $this->user);
    Routes::forget();
    expect(Sorter::scan($this->user, $ids, 'LIV001')['kind'])->toBe('no_route');
    $s = SortAi::routeFor($this->wh->id, 'Cavite', 'Silang');
    expect($s['route'])->toBe($this->cav->id)->and($s['ai'])->toBeFalse();
    expect(SortAi::routeFixes($this->wh->id, $this->user->logistichub_id)[0]['city'])->toBe('Silang');

    Livewire::test(SortLive::class)->assertSee('Sort to trips')->assertSee('Trips filling up')->assertSee('Not allowed today')->assertSee('LIV001')
        ->assertSee('Add Silang to Cavite')->call('addPlace', 'Cavite', 'Silang', $this->cav->id)
        ->call('writeNote')->assertSee('1 not allowed (1 no route)');
    Routes::forget();
    expect(Routes::routeIdFor($this->wh->id, 'Cavite', 'Silang'))->toBe($this->cav->id);

    $sug = SortAi::tripsToOpen($this->user, [Sorter::info($a)], ['x' => 0] + [$this->south->id => 3, $this->cav->id => 2]);
    expect(collect($sug['missing'])->pluck('name')->all())->toContain('MM-South')->and(collect($sug['open'])->pluck('name')->all())->toContain('Cavite');
});

it('keeps Sort to trips and By route out of other panels and warehouses without routes', function () {
    WarehouseRoute::query()->update(['is_active' => false]);
    Routes::forget();
    expect(Sorter::allowed($this->user))->toBeFalse();
    Livewire::test(PlanTrips::class)->assertDontSee('By route');
});

it('puts Sort to trips as a wide card on top of Daily work so the rest pair up in 2 columns', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    routeTrip($this, $this->south->id, $this->t1->id);

    $html = Livewire::test(ScanApp::class)->call('loadHome')->html();
    $daily = \Illuminate\Support\Str::between($html, 'Daily work', 'ds-sa__label');
    expect(substr_count($daily, 'is-wide'))->toBeGreaterThanOrEqual(1)
        ->and(strpos($daily, 'Sort to trips'))->toBeLessThan(strpos($daily, 'Unload container') ?: PHP_INT_MAX)
        ->and(preg_match('/ds-sh__tile is-wide[^>]*>\s*<span class="ds-sh__chip">.*?<strong>Sort to trips/s', $daily))->toBe(1);
});

it('shows only trips of the user own warehouse routes when two warehouses share one hub (Part 58d)', function () {
    $tarlac = $this->wh->replicate();
    $tarlac->forceFill(['name' => 'Tarlac'])->save();
    $tarlacUser = $this->user->replicate();
    $tarlacUser->forceFill(['email' => 'tarlac@example.com', 'warehouse_id' => $tarlac->id])->save();
    $tc = Routes::save($tarlac->id, null, ['name' => 'Tarlac City', 'color' => '#7c3aed', 'days' => [], 'truck_id' => null], $tarlacUser);
    Routes::forget();

    $cavTrip = routeTrip($this, $this->south->id, $this->t1->id);
    $tarTrip = routeTrip($this, $tc->id, $this->t2->id);

    expect(Sorter::openTrips($this->user)->pluck('id')->all())->toBe([$cavTrip->id])
        ->and(Sorter::openTrips($tarlacUser)->pluck('id')->all())->toBe([$tarTrip->id])
        ->and(Sorter::select($this->user, [$cavTrip->id, $tarTrip->id]))->toBe([$cavTrip->id]);
});
DISPATCH_FILE_END_3

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
