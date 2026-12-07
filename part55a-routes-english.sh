#!/usr/bin/env bash
#
# Dispatch System — Part 55a: Delivery routes in English, + New route makes the route at once
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part55a-routes-english.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 13 files"

# ---------------------------------------------------------------- app/Filament/Resources/Warehouses/Tables/WarehousesTable.php
mkdir -p 'app/Filament/Resources/Warehouses/Tables'
cat > 'app/Filament/Resources/Warehouses/Tables/WarehousesTable.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Resources\Warehouses\Tables;

use App\Models\Warehouse;
use App\Support\Warehouses\Coverage;
use Filament\Actions\Action;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Notifications\Notification;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Table;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

class WarehousesTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->columns([
                TextColumn::make('name')
                    ->searchable(),
                // Part 55: which warehouse is the default (new containers, and every province not in Warehouse coverage)
                IconColumn::make('is_default')
                    ->label('Default')
                    ->boolean()
                    ->trueIcon('heroicon-o-check-circle')
                    ->falseIcon('heroicon-o-minus')
                    ->visible(fn () => Schema::hasColumn('warehouses', 'is_default')),
                TextColumn::make('city')
                    ->searchable(),
                TextColumn::make('province')
                    ->searchable(),
                TextColumn::make('zip_code')
                    ->searchable(),
                TextColumn::make('mobile_number')
                    ->searchable(),
                TextColumn::make('email')
                    ->label('Email address')
                    ->searchable(),
                TextColumn::make('user.full_name')
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
            ])
            ->filters([
                //
            ])
            ->recordActions([
                Action::make('makeDefault')
                    ->label('Make default')
                    ->icon('heroicon-o-star')
                    ->color('warning')
                    ->visible(fn (Warehouse $record) => Schema::hasColumn('warehouses', 'is_default') && ! $record->is_default)
                    ->requiresConfirmation()
                    ->modalHeading(fn (Warehouse $record) => 'Make '.$record->name.' the default warehouse?')
                    ->modalDescription('New containers go here, and so does every province that is not in Warehouse coverage. Only one warehouse is the default.')
                    ->action(function (Warehouse $record) {
                        Warehouse::query()->update(['is_default' => false]);
                        Warehouse::whereKey($record->id)->update(['is_default' => true]);
                        Coverage::log($record->id, $record->name.' is now the default warehouse', Auth::user());
                        Coverage::forget();
                        Notification::make()->title($record->name.' is now the default warehouse')->success()->send();
                    }),
                EditAction::make(),
                DeleteAction::make(),

            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    // DeleteBulkAction::make(),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Shared/Trips/NewTripRecord.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/NewTripRecord.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Support\Hubs\HubAreas;
use App\Support\Trips\CityTrips;
use App\Support\Warehouses\Routes;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\CreateRecord;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * New trip by hand (board 44): where it goes, the truck (cards with space and crew), when, paperwork,
 * and a live summary. Used by the Admin, Warehouse and Partner hub panels.
 */
abstract class NewTripRecord extends CreateRecord
{
    protected string $view = 'filament.trips.new-trip';

    /** A partner hub's own trips always go direct to its customers. */
    protected static bool $atHub = false;

    /** The panel's Assign invoice page (Admin Routeinvoice, Warehouse Hubroute, Partner hub Routeinvoice). */
    protected static ?string $assignPage = null;

    /** Part 55: the Warehouse panel picks a route (Delivery routes) under "Direct to customers". */
    protected static bool $routes = false;

    public ?int $route = null;

    public string $go = 'direct';

    public ?int $hub = null;

    public ?int $truck = null;

    public string $day = 'today';

    public string $date = '';

    public string $eta = '';

    public int $tripDay = 1;

    public string $waybill = '';

    public string $container = '';

    public function mount(): void
    {
        parent::mount();
        $this->date = today()->toDateString();
        $this->eta = today()->addDay()->toDateString();
        $this->truck = $this->trucks()->firstWhere('state', 'free')['id'] ?? null;
    }

    public function getTitle(): string|Htmlable
    {
        return 'New trip by hand';
    }

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function getBreadcrumbs(): array
    {
        return [];
    }

    protected function trucks()
    {
        $kinds = Truck::where('logistichub_id', Auth::user()->logistichub_id)->pluck('category', 'id');

        return (new CityTrips(Auth::user()))->trucks()->map(fn ($t) => $t + ['kind' => (string) ($kinds[$t['id']] ?? '')]);
    }

    protected function routesOn(): bool
    {
        return static::$routes && ! static::$atHub && Routes::has(Auth::user()?->warehouse_id);
    }

    /** Part 55: pick a route (null = no route); its default truck is picked when it is not off. */
    public function pickRoute(?int $id = null): void
    {
        $r = $id ? Routes::find(Auth::user()?->warehouse_id, $id) : null;
        $this->route = $r?->id;
        if ($r?->truck_id) {
            $t = $this->trucks()->firstWhere('id', (int) $r->truck_id);
            if ($t && $t['state'] !== 'off') {
                $this->truck = (int) $r->truck_id;
            }
        }
    }

    public function pickGo(string $go): void
    {
        $this->go = $go === 'hub' && ! static::$atHub ? 'hub' : 'direct';
        if ($this->go === 'hub') {
            $this->route = null;
        }
        if ($this->go === 'hub' && ! $this->hub) {
            $this->hub = $this->hubs()->first()?->id;
        }
    }

    public function pickHub(int $id): void
    {
        $this->hub = $id;
    }

    public function pickTruck(int $id): void
    {
        $t = $this->trucks()->firstWhere('id', $id);
        if ($t && $t['state'] !== 'off') {
            $this->truck = $id;
        }
    }

    public function setDay(string $day): void
    {
        $this->day = in_array($day, ['today', 'tomorrow', 'date'], true) ? $day : 'today';
        if ($this->day !== 'date') {
            $this->date = ($this->day === 'tomorrow' ? today()->addDay() : today())->toDateString();
        }
        $this->eta = Carbon::parse($this->date)->addDay()->toDateString();
    }

    public function updatedDate(): void
    {
        $this->day = 'date';
        $this->eta = Carbon::parse($this->date ?: today())->addDay()->toDateString();
    }

    protected function hubs()
    {
        return Logistichub::query()->where('is_active', true)->where('id', '!=', Auth::user()->logistichub_id)
            ->orderByDesc('is_company')->orderBy('hub_name')->get();
    }

    public function waybillOk(): ?bool
    {
        return $this->waybill === '' ? null : (bool) preg_match('/^[A-Z]{1,4}-?\d{3,}$/i', trim($this->waybill));
    }

    /** Create the trip; $addBoxes opens Assign invoice for it. */
    public function createTrip(bool $addBoxes = false): void
    {
        $this->validate([
            'date' => 'required|date', 'eta' => 'required|date', 'tripDay' => 'required|integer|min:1|max:9',
            'truck' => static::$atHub ? 'required|integer' : 'nullable|integer',
            'waybill' => 'nullable|string|max:60', 'container' => 'nullable|string|max:60',
        ], ['truck.required' => 'Pick the truck.']);
        $u = Auth::user();
        $to = ! static::$atHub && $this->go === 'hub' && $this->hub ? $this->hub : $u->logistichub_id;
        $paper = trim(collect([trim($this->waybill), trim($this->container)])->filter()->join(' / '));
        $trip = Deliverylog::create([
            'truck_id' => $this->truck, 'trip_day' => $this->tripDay, 'eta' => $this->eta, 'departure_date' => $this->date,
            'assigned_to' => $to, 'logistichub_id' => $u->logistichub_id, 'user_id' => $u->id,
            'waybill_number' => $paper ?: null,
        ] + (Schema::hasColumn('deliverylogs', 'made_by') ? ['made_by' => 'manual'] : [])
          + ($this->routesOn() && $this->go === 'direct' && $this->route && Routes::tripColumn() && Routes::find($u->warehouse_id, $this->route) ? ['route_id' => $this->route] : []));
        if ($this->truck && ! static::$atHub) {
            Truck::whereKey($this->truck)->update(['is_assigned' => 1]);
        }
        $this->record = $trip;
        Notification::make()->title('Trip '.$trip->trip_number.' created')->success()->send();

        $assign = static::$assignPage;
        $this->redirect($addBoxes && $assign ? $assign::getUrl(['ownerRecord' => $trip->id]) : static::getResource()::getUrl('edit', ['record' => $trip]));
    }

    protected function getViewData(): array
    {
        $trucks = $this->trucks();
        $sel = $trucks->firstWhere('id', $this->truck);
        $hubs = static::$atHub ? collect() : $this->hubs();
        $plan = collect(Filament::getCurrentPanel()?->getPages() ?? [])->first(fn ($p) => is_subclass_of($p, PlanTripsPage::class));

        $routesOn = $this->routesOn();
        $wh = Auth::user()?->warehouse_id;
        $routes = $routesOn ? Routes::of($wh) : collect();
        $selRoute = $routesOn && $this->route ? $routes->firstWhere('id', $this->route) : null;

        return [
            'routesOn' => $routesOn, 'routes' => $routes, 'selRoute' => $selRoute,
            'routeWaiting' => $routesOn ? Routes::waiting((int) $wh, Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null) : [],
            'routeDay' => fn ($r) => Routes::isDay($r, Carbon::parse($this->date ?: today())),
            'routeDays' => fn ($r) => Routes::daysText($r),
            'atHub' => static::$atHub, 'trucks' => $trucks, 'sel' => $sel, 'hubs' => $hubs,
            'hubName' => Logistichub::whereKey(Auth::user()->logistichub_id)->value('hub_name'),
            'toName' => $this->go === 'hub' ? ($hubs->firstWhere('id', $this->hub)?->hub_name ?? '—') : null,
            'planUrl' => $plan ? $plan::getUrl() : null,
            'listUrl' => static::getResource()::getUrl('index'),
            'waybillOk' => $this->waybillOk(),
            'color' => fn (int $id) => class_exists(HubAreas::class) ? HubAreas::color($id) : '#1d6fb8',
            'fmt' => fn (?string $d) => $d ? Carbon::parse($d)->format('D, M j') : '—',
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/Widgets/RoutesToday.php
mkdir -p 'app/Filament/Shared/Widgets'
cat > 'app/Filament/Shared/Widgets/RoutesToday.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared\Widgets;

use App\Models\Deliverylog;
use App\Support\Warehouses\Routes;
use Filament\Widgets\Widget;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

/**
 * Part 55 (board 98b): "🛣️ Today by route" on top of the Warehouse's Delivery trips.
 * One card per route: today's trips and boxes, how far the delivery is, boxes still without a trip.
 * Click a card to show only that route's trips in the list.
 */
class RoutesToday extends Widget
{
    protected string $view = 'filament.widgets.routes-today';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    public static function canView(): bool
    {
        return Routes::tripColumn() && Routes::has(Auth::user()?->warehouse_id);
    }

    public function pick(int $id): void
    {
        $this->dispatch('ds-route-filter', id: $id);
    }

    protected function getViewData(): array
    {
        $u = Auth::user();
        $wh = (int) $u->warehouse_id;
        $hub = $u->logistichub_id ? (int) $u->logistichub_id : null;
        $routes = Routes::of($wh);
        $waiting = Routes::waiting($wh, $hub);
        $trips = Deliverylog::query()->where('logistichub_id', $hub)->whereIn('route_id', $routes->pluck('id'))
            ->whereDate('departure_date', today())->get(['id', 'route_id']);
        $boxes = $trips->isEmpty() ? collect() : DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
            ->whereIn('tripinvoices.deliverylog_id', $trips->pluck('id'))
            ->selectRaw('tripinvoices.deliverylog_id t, count(*) n, sum(case when invoices.is_delivered = 1 then 1 else 0 end) d')
            ->groupBy('tripinvoices.deliverylog_id')->get()->keyBy('t');

        $cards = $routes->map(function ($r) use ($trips, $boxes, $waiting) {
            $mine = $trips->where('route_id', $r->id);
            $n = $mine->sum(fn ($t) => (int) ($boxes[$t->id]->n ?? 0));
            $d = $mine->sum(fn ($t) => (int) ($boxes[$t->id]->d ?? 0));
            $day = Routes::isDay($r);

            return ['id' => $r->id, 'name' => $r->name, 'color' => $r->color, 'day' => $day, 'days' => Routes::daysText($r),
                'trips' => $mine->count(), 'boxes' => $n, 'pct' => $n ? (int) round($d / $n * 100) : 0, 'wait' => (int) ($waiting[$r->id] ?? 0)];
        });

        return ['cards' => $cards, 'none' => (int) ($waiting[0] ?? 0), 'routesUrl' => \App\Filament\Warehouse\Pages\Routes::getUrl()];
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Tables/TripList.php
mkdir -p 'app/Filament/Tables'
cat > 'app/Filament/Tables/TripList.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Tables;

use App\Models\Deliverylog;
use App\Models\TripCity;
use App\Models\TripCrew;
use App\Models\TripOverride;
use App\Support\Hubs\HubAreas;
use App\Support\TripFlow;
use App\Support\Trips\TripRules;
use App\Support\Warehouses\Routes;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Forms\Components\ToggleButtons;
use Filament\Schemas\Components\Tabs\Tab;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Tables\Columns\ViewColumn;
use Filament\Tables\Filters\Filter;
use Illuminate\Contracts\Pagination\Paginator;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Delivery trips list (board 42): one clear row per trip, who made it (✦ AI, ✦ Plan trips, changed, by hand),
 * where it goes, truck and crew, boxes, status; tabs, Made by and Going to filters, details on the side.
 */
class TripList
{
    public const MADE = [
        'ai' => ['✦ AI', 'ai'],
        'plan' => ['✦ Plan trips', 'plan'],
        'changed' => ['✦ Plan trips · changed', 'changed'],
        'manual' => ['✎ By hand', 'manual'],
    ];

    /** Rows loaded once for the whole page by prime(): trip id => cities, cities from boxes, crew. */
    protected static array $primed = ['app' => null, 'cities' => [], 'boxCities' => [], 'crew' => []];

    protected static function primed(string $kind, int $id)
    {
        return static::$primed['app'] === spl_object_id(app()) ? (static::$primed[$kind][$id] ?? null) : null;
    }

    /** Load what every row needs in a few queries instead of several per trip (speed). */
    public static function prime(iterable $trips): void
    {
        $trips = collect($trips instanceof Paginator ? $trips->items() : $trips)->filter(fn ($t) => $t instanceof Model);
        if ($trips->isEmpty()) {
            return;
        }
        (new Collection($trips->all()))->loadMissing(['truck', 'user', 'destination']);
        $ids = $trips->pluck('id')->all();
        TripFlow::known($trips);
        static::$primed = ['app' => spl_object_id(app()), 'cities' => [], 'boxCities' => [], 'crew' => []];
        $cities = TripCity::whereIn('deliverylog_id', $ids)->get()->groupBy('deliverylog_id');
        $crew = TripCrew::with('user.workposition')->whereIn('deliverylog_id', $ids)->get()->groupBy('deliverylog_id');
        $noCities = array_values(array_diff($ids, $cities->keys()->all()));
        $box = collect();
        if ($noCities) {
            $sel = fn (string $col) => DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                ->whereIn('tripinvoices.'.$col, $noCities)->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                ->select('tripinvoices.'.$col.' as trip', 'invoices.receiver_province as province', 'invoices.receiver_city as city')->distinct()->get();
            $box = $sel('deliverylog_id')->concat($sel('deliveryloghub_id'))->groupBy('trip');
        }
        foreach ($ids as $id) {
            static::$primed['cities'][$id] = $cities->get($id, collect());
            static::$primed['crew'][$id] = $crew->get($id, collect());
            static::$primed['boxCities'][$id] = $box->get($id, collect())->unique(fn ($r) => $r->province.'|'.$r->city)->take(6)->values();
        }
    }

    protected static function citiesOf(Model $trip)
    {
        return static::primed('cities', $trip->id) ?? TripCity::where('deliverylog_id', $trip->id)->get();
    }

    protected static function hasMade(): bool
    {
        static $has = null;

        return $has ??= Schema::hasColumn('deliverylogs', 'made_by');
    }

    /** How the trip was made. Old trips: Plan trips when they have cities, else by hand. */
    public static function madeKey(Model $trip): string
    {
        $m = static::hasMade() ? $trip->made_by : null;
        if ($m && isset(self::MADE[$m])) {
            return $m;
        }

        return static::citiesOf($trip)->isNotEmpty() ? 'plan' : 'manual';
    }

    public static function isHubTrip(Model $trip): bool
    {
        return $trip->assigned_to && (int) $trip->assigned_to !== (int) $trip->logistichub_id;
    }

    /** @return array{to: string, cities: string, dot: string} */
    public static function goes(Model $trip): array
    {
        $cities = static::citiesOf($trip);
        if ($cities->isEmpty()) {
            $rows = static::primed('boxCities', $trip->id) ?? DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                ->where(fn ($q) => $q->where('tripinvoices.deliverylog_id', $trip->id)->orWhere('tripinvoices.deliveryloghub_id', $trip->id))
                ->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                ->select('invoices.receiver_province as province', 'invoices.receiver_city as city')->distinct()->limit(6)->get();
            $prov = Str::title((string) ($rows->first()->province ?? ''));
            $list = $rows->pluck('city')->map(fn ($c) => Str::title($c))->unique();
        } else {
            $prov = (string) $cities->first()->province;
            $list = $cities->pluck('city')->unique();
        }
        $cityText = $list->isEmpty() ? 'No boxes yet' : $list->take(3)->join(', ').($list->count() > 3 ? ' +'.($list->count() - 3) : '');
        if (static::isHubTrip($trip)) {
            $color = class_exists(HubAreas::class) ? HubAreas::color((int) $trip->assigned_to) : '#1d6fb8';

            return ['to' => '→ '.($trip->destination?->hub_name ?? 'Hub'), 'cities' => $cityText, 'dot' => $color];
        }

        // Part 55: a warehouse trip with a route shows the route (🛣️ MM-South) in its colour
        $route = $trip instanceof Deliverylog && Routes::tripColumn() && $trip->route_id ? Routes::ofTrip($trip) : null;
        if ($route) {
            return ['to' => '🛣️ '.$route->name, 'cities' => $cityText, 'dot' => $route->color];
        }

        return ['to' => $prov ?: ($list->isEmpty() ? 'Not set yet' : 'Direct'), 'cities' => $cityText, 'dot' => '#17895e'];
    }

    /** Every city and municipality of the trip, in stop order (board 47). */
    public static function cityNames(Model $trip): array
    {
        $cities = TripCity::where('deliverylog_id', $trip->id)->orderBy('id')->pluck('city');
        if ($cities->isEmpty()) {
            $cities = DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
                ->where(fn ($q) => $q->where('tripinvoices.deliverylog_id', $trip->id)->orWhere('tripinvoices.deliveryloghub_id', $trip->id))
                ->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                ->orderBy('invoices.receiver_city')->distinct()->pluck('invoices.receiver_city');
        }

        return $cities->map(fn ($c) => Str::title(Str::squish((string) $c)))->unique()->values()->all();
    }

    public static function crew(Model $trip)
    {
        return (static::primed('crew', $trip->id) ?? TripCrew::with('user.workposition')->where('deliverylog_id', $trip->id)->get())->sortBy(fn ($c) => TripFlow::isLead($c) ? 0 : 1)->values();
    }

    /** @return array{label: string, tone: string, when: string} */
    public static function status(Model $trip): array
    {
        $stage = TripFlow::ready() ? TripFlow::stage($trip) : ($trip->is_active ? 'loading' : 'closed');
        $label = $stage === 'back' ? 'Coming back' : (TripFlow::STAGES[$stage][0] ?? Str::title($stage));
        if ($stage === 'closed' && $trip->release_reason === 'auto') {
            $label = 'Done';
        }
        $when = match ($stage) {
            'road' => $trip->taken_at ? 'Left '.$trip->taken_at->format('g:i A') : 'On the road',
            'back' => ($n = TripFlow::left($trip)) > 0 ? $n.' '.Str::plural('return', $n).' to scan at the office' : ($trip->back_at ? 'Back '.$trip->back_at->format('g:i A') : 'Back at the hub'),
            'closed' => $trip->closed_at ? 'Done '.$trip->closed_at->format('M j g:i A') : 'Done',
            'ready' => $trip->ready_at ? 'Locked '.$trip->ready_at->format('g:i A') : 'Locked',
            'waiting' => 'Waits for the truck',
            default => $trip->departure_date ? 'Leaves '.Carbon::parse($trip->departure_date)->format('M j') : '',
        };

        return ['label' => $label, 'tone' => $stage, 'when' => $when];
    }

    /** "How this trip was made" lines for the details panel. */
    public static function how(Deliverylog $trip): array
    {
        $key = static::madeKey($trip);
        $note = static::hasMade() ? $trip->made_note : null;
        $lines = [];
        $lines[] = match ($key) {
            'ai' => ['✦', 'Plan trips with the AI'.($note ? ': “'.$note.'”' : '').'.'],
            'changed' => ['✎', 'Plan trips, changed before Create'.($note ? ': '.$note : '').'.'],
            'plan' => ['✦', ($note ?: (static::isHubTrip($trip) ? 'Plan trips › To hubs' : 'Plan trips')).' (system rules).'],
            default => ['✎', 'Made by hand in Delivery trips › New trip.'],
        };
        if ($trip->plan_why) {
            $lines[] = ['💬', 'Why: '.$trip->plan_why];
        }
        if (static::isHubTrip($trip)) {
            $lines[] = ['⌂', ($trip->destination?->hub_name ?? 'The hub').' delivers the boxes with its own trucks.'];
        }
        if (TripRules::ready()) {
            foreach (TripOverride::where('trip_id', $trip->id)->latest('id')->limit(4)->get() as $o) {
                $lines[] = ['⇄', (TripRules::RULES[$o->rule][0] ?? $o->rule).($o->box ? ' · '.$o->box : '').($o->reason ? ': '.$o->reason : '').' ('.$o->status.')'];
            }
        }

        return $lines;
    }

    /** @return list<ViewColumn> */
    public static function columns(): array
    {
        return [
            ViewColumn::make('trip_number')->label('Trip · made by')->view('filament.trips.list.trip')->searchable()->sortable(),
            ViewColumn::make('goes')->label('Going to')->view('filament.trips.list.goes'),
            ViewColumn::make('truck_view')->label('Truck · crew')->view('filament.trips.list.truck')
                ->searchable(query: fn (Builder $query, string $search) => $query->whereHas('truck', fn ($t) => $t->where('plate_no', 'like', "%{$search}%"))),
            ViewColumn::make('boxes_bar')->label('Boxes')->view('filament.trips.list.boxes'),
            ViewColumn::make('stage_view')->label('Status')->view('filament.trips.list.status'),
        ];
    }

    /** Made by and Going to, as chips above the list. */
    public static function filters(): array
    {
        return [
            Filter::make('made')
                ->schema([ToggleButtons::make('v')->label('Made by')->inline()->options(['all' => 'All', 'ai' => '✦ AI', 'plan' => '✦ Plan trips', 'manual' => '✎ By hand'])->default('all')])
                ->query(function (Builder $query, array $data) {
                    $q = $query;
                    $v = $data['v'] ?? 'all';
                    if ($v === 'all' || ! $v) {
                        return $q;
                    }
                    $hasCities = fn ($w) => $w->select(DB::raw(1))->from('trip_cities')->whereColumn('trip_cities.deliverylog_id', 'deliverylogs.id');
                    $made = static::hasMade();

                    return match ($v) {
                        'ai' => $made ? $q->where('deliverylogs.made_by', 'ai') : $q->whereRaw('1 = 0'),
                        'plan' => $q->where(fn ($w) => $made
                            ? $w->whereIn('deliverylogs.made_by', ['plan', 'changed'])->orWhere(fn ($n) => $n->whereNull('deliverylogs.made_by')->whereExists($hasCities))
                            : $w->whereExists($hasCities)),
                        'manual' => $q->where(fn ($w) => $made
                            ? $w->where('deliverylogs.made_by', 'manual')->orWhere(fn ($n) => $n->whereNull('deliverylogs.made_by')->whereNotExists($hasCities))
                            : $w->whereNotExists($hasCities)),
                        default => $q,
                    };
                })
                ->columnSpan(2)
                ->indicateUsing(fn (array $data) => ($data['v'] ?? 'all') !== 'all' ? 'Made by: '.(['ai' => 'AI', 'plan' => 'Plan trips', 'manual' => 'By hand'][$data['v']] ?? '') : null),
            Filter::make('going')
                ->schema(array_values(array_filter([
                    ToggleButtons::make('v')->label('Going to')->inline()->options(['all' => 'All', 'direct' => 'Direct', 'hub' => 'To hubs'])->default('all')->live(),
                    // Part 55 (board 98b): the routes, under Direct (Warehouse panel with routes only)
                    static::routeOptions() ? ToggleButtons::make('r')->label('└ Direct · 🛣️ which route?')->inline()->options(fn () => static::routeOptions())->default('all')
                        ->visible(fn (Get $get) => $get('v') === 'direct') : null,
                ])))
                ->query(function (Builder $query, array $data) {
                    $query = match ($data['v'] ?? 'all') {
                        'direct' => $query->whereColumn('deliverylogs.assigned_to', 'deliverylogs.logistichub_id'),
                        'hub' => $query->whereColumn('deliverylogs.assigned_to', '!=', 'deliverylogs.logistichub_id'),
                        default => $query,
                    };
                    $r = $data['r'] ?? 'all';
                    if (($data['v'] ?? 'all') !== 'direct' || $r === 'all' || $r === null || ! Routes::tripColumn()) {
                        return $query;
                    }

                    return $r === 'none' ? $query->whereNull('deliverylogs.route_id') : $query->where('deliverylogs.route_id', (int) $r);
                })
                ->columnSpan(static::routeOptions() ? 2 : 1)
                ->indicateUsing(function (array $data) {
                    $v = $data['v'] ?? 'all';
                    if ($v === 'all') {
                        return null;
                    }
                    $r = $data['r'] ?? 'all';
                    $route = $v === 'direct' && $r !== 'all' && $r !== null ? (static::routeOptions()[$r] ?? null) : null;

                    return 'Going to: '.(['direct' => 'Direct', 'hub' => 'To hubs'][$v] ?? '').($route ? ' · '.$route : '');
                }),
        ];
    }

    /** Part 55: route chips for the Going to filter (Warehouse panel, when the warehouse has routes). */
    protected static function routeOptions(): array
    {
        $user = auth()->user();
        if (! $user || ! Routes::tripColumn() || Filament::getCurrentPanel()?->getId() !== 'warehouse' || ! Routes::has($user->warehouse_id)) {
            return [];
        }

        return ['all' => 'All Direct'] + Routes::of($user->warehouse_id)->mapWithKeys(fn ($r) => [(string) $r->id => '🛣️ '.$r->name])->all() + ['none' => 'No route'];
    }

    /** Click a trip: its details on the side. */
    public static function details(): Action
    {
        return Action::make('details')
            ->label('Details')
            ->icon('heroicon-o-ellipsis-horizontal')
            ->iconButton()
            ->slideOver()
            ->modalWidth('lg')
            ->modalHeading(fn (Deliverylog $record) => 'Trip '.$record->trip_number)
            ->modalContent(fn (Deliverylog $record, $livewire) => view('filament.trips.list.details', ['trip' => $record,
                'editUrl' => method_exists($livewire, 'getResource') ? $livewire::getResource()::getUrl('edit', ['record' => $record]) : null]))
            ->modalSubmitAction(false)
            ->modalCancelActionLabel('Close');
    }

    /** All / Planned / Loading / On the road / Done. */
    public static function tabs(Builder $base): array
    {
        // speed: two EXISTS, one per column, so each uses its index (an OR across two columns scans every box)
        $on = fn (string $col) => fn ($w) => $w->select(DB::raw(1))->from('tripinvoices')->where('tripinvoices.is_loaded', true)->whereColumn('tripinvoices.'.$col, 'deliverylogs.id');
        $hasLoaded = fn (Builder $b) => $b->where(fn ($x) => $x->whereExists($on('deliverylog_id'))->orWhereExists($on('deliveryloghub_id')));
        $noneLoaded = fn (Builder $b) => $b->whereNotExists($on('deliverylog_id'))->whereNotExists($on('deliveryloghub_id'));
        $taken = Schema::hasColumn('deliverylogs', 'taken_at');
        $back = Schema::hasColumn('deliverylogs', 'back_at');
        $q = [
            'work' => fn (Builder $b) => $b->where('deliverylogs.is_active', true),
            'planned' => fn (Builder $b) => $b->where('deliverylogs.is_active', true)->when($taken, fn ($x) => $x->whereNull('deliverylogs.taken_at'))->tap($noneLoaded),
            'loading' => fn (Builder $b) => $b->where('deliverylogs.is_active', true)->when($taken, fn ($x) => $x->whereNull('deliverylogs.taken_at'))->tap($hasLoaded),
            'road' => fn (Builder $b) => $b->where('deliverylogs.is_active', true)->when($taken, fn ($x) => $x->whereNotNull('deliverylogs.taken_at'), fn ($x) => $x->whereRaw('1 = 0'))
                ->when($back, fn ($x) => $x->whereNull('deliverylogs.back_at')),
            'back' => fn (Builder $b) => $b->where('deliverylogs.is_active', true)->when($back, fn ($x) => $x->whereNotNull('deliverylogs.back_at'), fn ($x) => $x->whereRaw('1 = 0')),
            'done' => fn (Builder $b) => $b->where('deliverylogs.is_active', false),
            'all' => fn (Builder $b) => $b,
        ];
        // board 45c: only trips still at work by default; done trips stay in the Done tab
        $labels = ['work' => 'Still at work', 'planned' => 'Planned', 'loading' => 'Loading', 'road' => 'On the road', 'back' => 'Coming back', 'done' => 'Done', 'all' => 'All'];

        // speed: the 7 tab counts are counted once and kept 30 seconds, not on every filter click
        $counts = null;
        $count = function (string $k) use (&$counts, $q, $base) {
            $counts ??= Cache::remember('trip-tabs:'.md5($base->toSql().serialize($base->getBindings())), 30,
                fn () => collect($q)->map(fn ($fn) => $fn(clone $base)->count())->all());

            return $counts[$k] ?? null;
        };

        return collect($q)->mapWithKeys(fn ($fn, $k) => [$k => Tab::make($labels[$k])
            ->badge(fn () => $count($k))
            ->modifyQueryUsing(fn (Builder $query) => $fn($query))])->all();
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Hubroute.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Hubroute.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Concerns\ResolvesOwnerTrip;
use App\Filament\Exports\RouteinvoiceExporter;
use App\Filament\Tables\InvoicePickerTable;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;
use App\Models\Invoice;
use App\Services\TripAssignment;
use App\Support\Warehouses\Routes;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportBulkAction;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Pick warehouse invoices and put them on a hub delivery trip.
 * Opened from a trip's "Assign invoice" button (?ownerRecord={trip id}).
 */
class Hubroute extends Page implements HasTable
{
    use InteractsWithTable;
    use ResolvesOwnerTrip;

    protected string $view = 'filament.warehouse.pages.hubroute';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $title = 'Assign invoices';

    protected function ownerTripQuery(): Builder
    {
        return DeliverylogResource::getEloquentQuery();
    }

    /** Part 55: "Trip MNL12 · 🛣️ MM-Central · 19 boxes of the route waiting" under the title. */
    public function getSubheading(): ?string
    {
        $trip = $this->ownerTripQuery()->find($this->ownerRecord);
        if (! $trip) {
            return null;
        }
        $route = Routes::tripColumn() && $trip->route_id ? Routes::find(Auth::user()?->warehouse_id, (int) $trip->route_id) : null;
        $n = $route ? count(Routes::ids((int) Auth::user()->warehouse_id, Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null, $route->id)) : 0;

        return 'Trip '.$trip->trip_number.($route ? ' · 🛣️ '.$route->name.' · '.$n.' '.($n === 1 ? 'box' : 'boxes').' of the route waiting (tap ✕ on the 🛣️ filter to see every box)' : '');
    }

    /** Part 55 (board 98b): boxes of the trip's route only (the 🛣️ chip; clear it to see every box). */
    protected function routeFilter(): array
    {
        $wh = Auth::user()?->warehouse_id;
        if (! Routes::has($wh)) {
            return [];
        }
        $hub = Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null;

        return [SelectFilter::make('ruta')
            ->label('🛣️ Route')
            ->options(fn () => Routes::of($wh)->pluck('name', 'id')->all() + [0 => 'No route'])
            ->default(fn () => Routes::tripColumn() && $this->ownerRecord ? $this->ownerTripQuery()->whereKey($this->ownerRecord)->value('route_id') : null)
            ->query(fn (Builder $query, array $data) => ($data['value'] ?? null) === null || $data['value'] === ''
                ? $query
                : $query->whereIn('invoices.id', Routes::ids((int) $wh, $hub, (int) $data['value'])))
            ->indicateUsing(fn (array $data) => ($data['value'] ?? null) === null || $data['value'] === '' ? null
                : '🛣️ '.((int) $data['value'] === 0 ? 'No route' : (Routes::find($wh, (int) $data['value'])?->name ?? 'Route')))];
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(InvoicePickerTable::query()
                ->where('warehouse_id', Auth::user()->warehouse_id)
                ->where('is_assigned', false))
            ->defaultGroup('receiver_name')
            ->groups(InvoicePickerTable::groups())
            ->searchable(InvoicePickerTable::searchable())
            ->columns(InvoicePickerTable::columns())
            ->filters([...$this->routeFilter(), ...InvoicePickerTable::filters()])
            ->deferFilters(false)
            ->striped()
            ->emptyStateIcon(Heroicon::OutlinedInboxStack)
            ->emptyStateHeading('No invoices waiting for a trip')
            ->emptyStateDescription('Every verified invoice is already assigned. Try clearing the filters.')
            ->headerActions([
                Action::make('done')
                    ->label('Back to trip')
                    ->icon(Heroicon::ArrowUturnLeft)
                    ->color('gray')
                    ->url(fn () => DeliverylogResource::getUrl('edit', ['record' => $this->ownerRecord])),
            ])
            ->recordActions([
                Action::make('addinvoice')
                    ->label('Add')
                    ->button()
                    ->size('sm')
                    ->icon(Heroicon::Plus)
                    ->action(fn (Invoice $record) => $this->assignAndNotify(
                        fn () => app(TripAssignment::class)->addToDeliveryTrip($this->ownerTrip(), [$record]),
                        1,
                    )),
            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    BulkAction::make('addSelected')
                        ->label('Add to trip')
                        ->icon(Heroicon::PlusCircle)
                        ->color('primary')
                        ->deselectRecordsAfterCompletion()
                        ->action(fn (Collection $records) => $this->assignAndNotify(
                            fn () => app(TripAssignment::class)->addToDeliveryTrip($this->ownerTrip(), $records),
                            $records->count(),
                        )),
                    ExportBulkAction::make()
                        ->label('Export')
                        ->color('success')
                        ->icon(Heroicon::CloudArrowDown)
                        ->exporter(RouteinvoiceExporter::class),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Routes.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Routes.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Models\Truck;
use App\Models\Warehouse;
use App\Support\Warehouses\Routes as RouteList;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/**
 * Warehouse → Delivery routes (Part 55, board 98 A; English and "+ New route" in 55a): the routes of this warehouse. Each route has its cities
 * (or whole provinces), days, default truck and colour. Used by New trip by hand, Assign invoices and
 * Delivery trips. Only the Warehouse panel has routes.
 */
class Routes extends Page
{
    protected string $view = 'filament.warehouse.routes';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedMap;

    protected static ?string $navigationLabel = 'Delivery routes';

    protected static ?string $title = 'Delivery routes';

    protected static ?string $slug = 'routes';

    public ?int $sel = null;

    public ?string $prov = null;

    public string $name = '';

    public string $color = '#2fb36b';

    /** @var list<string> */
    public array $days = [];

    public ?int $truckId = null;

    public bool $isNew = false;

    public string $newProv = '';

    public string $newCity = '';

    public static function canAccess(): bool
    {
        return RouteList::ready() && (bool) Auth::user()?->warehouse_id;
    }

    public function getTitle(): string|Htmlable
    {
        return 'Delivery routes';
    }

    public function getSubheading(): ?string
    {
        return 'The cities this warehouse delivers itself (no partner hub), split into routes. Used by New trip by hand, Assign invoices and Delivery trips.';
    }

    protected function wh(): int
    {
        return (int) Auth::user()->warehouse_id;
    }

    protected function hub(): ?int
    {
        return Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null;
    }

    public function mount(): void
    {
        $first = RouteList::of($this->wh())->first();
        $first ? $this->pick($first->id) : $this->blank();
    }

    /** No route yet: an empty form; "Create route" makes the first one. */
    protected function blank(): void
    {
        $this->isNew = true;
        $this->sel = null;
        $this->name = '';
        $this->color = RouteList::COLORS[0];
        $this->days = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
        $this->truckId = null;
    }

    public function pick(int $id): void
    {
        $r = RouteList::find($this->wh(), $id);
        if (! $r) {
            return;
        }
        $this->isNew = false;
        $this->sel = $r->id;
        $this->name = $r->name;
        $this->color = $r->color;
        $this->days = (array) ($r->days ?? []);
        $this->truckId = $r->truck_id;
        $this->prov = $r->places->first()?->province_key ?? $this->prov;
    }

    /** "+ New route" (55a): the route is made at once ("New route 2"), shown in the list and picked; type its name. */
    public function newRoute(): void
    {
        $routes = RouteList::of($this->wh());
        $used = $routes->pluck('color')->all();
        $n = $routes->count() + 1;
        while ($routes->contains('name', 'New route '.$n)) {
            $n++;
        }
        $r = RouteList::save($this->wh(), null, ['name' => 'New route '.$n,
            'color' => collect(RouteList::COLORS)->first(fn ($c) => ! in_array($c, $used, true)) ?? RouteList::COLORS[0],
            'days' => ['mon', 'tue', 'wed', 'thu', 'fri', 'sat'], 'truck_id' => null], Auth::user());
        $this->pick($r->id);
        $this->dispatch('ds-route-name');
        Notification::make()->title('Route added: '.$r->name)->body('Type its name, pick the days and truck, then tap the cities below.')->success()->send();
    }

    public function toggleDay(string $d): void
    {
        if (! isset(RouteList::DAYS[$d])) {
            return;
        }
        $this->days = in_array($d, $this->days, true) ? array_values(array_diff($this->days, [$d])) : [...$this->days, $d];
    }

    public function pickColor(string $c): void
    {
        if (in_array($c, RouteList::COLORS, true)) {
            $this->color = $c;
        }
    }

    public function pickProv(string $pk): void
    {
        $this->prov = $pk;
    }

    public function save(): void
    {
        $this->validate(['name' => 'required|string|max:60', 'truckId' => 'nullable|integer'], ['name.required' => 'Type a name for the route.']);
        if ($this->truckId && ! Truck::whereKey($this->truckId)->where('logistichub_id', $this->hub())->exists()) {
            $this->truckId = null;
        }
        $had = $this->sel;
        $r = RouteList::save($this->wh(), $this->sel, ['name' => $this->name, 'color' => $this->color, 'days' => $this->days, 'truck_id' => $this->truckId], Auth::user());
        $this->isNew = false;
        $this->sel = $r->id;
        Notification::make()->title(($had ? 'Route saved: ' : 'Route created: ').$r->name)->success()->send();
    }

    /** Put a city on the selected route, or take it off (a city of another route moves here). */
    public function toggleCity(string $province, string $city): void
    {
        if (! $this->sel) {
            Notification::make()->title('Create the route first')->body('Type a name and tap “Create route”, then pick the cities.')->warning()->send();

            return;
        }
        $mine = RouteList::routeIdFor($this->wh(), $province, $city) === $this->sel
            && RouteList::of($this->wh())->firstWhere('id', $this->sel)?->places->contains(fn ($p) => $p->province_key === RouteList::pk($province) && $p->city_key === RouteList::ck($city));
        RouteList::setPlace($this->wh(), $this->sel, $province, $city, ! $mine, Auth::user());
    }

    /** The whole province on the selected route (every city not on another route). */
    public function toggleProvince(string $province): void
    {
        if (! $this->sel) {
            return;
        }
        $pk = RouteList::pk($province);
        $mine = (bool) RouteList::of($this->wh())->firstWhere('id', $this->sel)?->places->contains(fn ($p) => $p->province_key === $pk && $p->city_key === null);
        RouteList::setPlace($this->wh(), $this->sel, $province, null, ! $mine, Auth::user());
    }

    public function addLone(string $province, string $city): void
    {
        if ($this->sel) {
            RouteList::setPlace($this->wh(), $this->sel, $province, $city ?: null, true, Auth::user());
        }
    }

    /** Type a place that has no box yet (a city, or a whole province when City is empty). */
    public function addPlace(): void
    {
        $this->validate(['newProv' => 'required|string|max:120', 'newCity' => 'nullable|string|max:120'], ['newProv.required' => 'Type the province.']);
        if (! $this->sel) {
            return;
        }
        RouteList::setPlace($this->wh(), $this->sel, $this->newProv, $this->newCity ?: null, true, Auth::user());
        $this->prov = RouteList::pk($this->newProv);
        $this->newProv = $this->newCity = '';
    }

    public function remove(): void
    {
        if ($this->sel) {
            RouteList::remove($this->wh(), $this->sel, Auth::user());
            $first = RouteList::of($this->wh())->first();
            $first ? $this->pick($first->id) : $this->blank();
            Notification::make()->title('Route removed')->success()->send();
        }
    }

    protected function getViewData(): array
    {
        $wh = $this->wh();
        $routes = RouteList::of($wh);
        $waiting = RouteList::waiting($wh, $this->hub());
        $places = RouteList::places($wh, $this->hub());
        if ($this->prov === null || ! isset($places[$this->prov])) {
            $this->prov = array_key_first($places);
        }
        $sel = $this->sel ? $routes->firstWhere('id', $this->sel) : null;

        return [
            'routes' => $routes, 'waiting' => $waiting, 'places' => $places, 'selRoute' => $sel,
            'byId' => $routes->keyBy('id'),
            'lone' => RouteList::lone($wh, $this->hub())->take(8),
            'trucks' => Truck::where('logistichub_id', $this->hub())->where('is_active', true)->orderBy('plate_no')->get(['id', 'plate_no', 'category']),
            'whName' => Warehouse::whereKey($wh)->value('name') ?? 'Warehouse',
            'dayNames' => RouteList::DAYS, 'colors' => RouteList::COLORS,
            'daysText' => fn ($r) => RouteList::daysText($r),
        ];
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Support/Dev/SetupSteps.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/SetupSteps.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Support\Dev;

/**
 * Part 49 (board 90 v2): the 27 steps of the Setup guide, in order. Words only; the checks are in SetupGuide.
 * key => [phase, name, menu, page (admin class short name or null), who, when, why, need, how[], cols[], rows[][], checks[], oops[]]
 */
class SetupSteps
{
    public const PHASES = [
        ['Ang kumpanya', 'Araw 1'],
        ['Mga lugar at bodega', 'Bago ang 1st container'],
        ['Container at box', 'Bago ang 1st unload'],
        ['Mga tao at truck', 'Bago ang 1st trip'],
        ['Partner hub at phones', 'Bago sumali ang hub'],
        ['Resibo, connector, test run', 'Bago ang go-live'],
    ];

    public const WHO = ['dev' => ['Dev', 'Developer (ikaw)'], 'off' => ['Office', 'Office admin'], 'hub' => ['Hub', 'Partner hub, kasama ang office'], 'all' => ['Lahat', 'Office, bodega, hub at driver']];

    public const ALL = [
        'company' => [0, 'Company info', 'Admin › Settings · company & people › Company info', 'Pages\\Companyinfo', 'off', 'Araw 1, bago ang lahat.', 'Lumalabas sa bawat resibo at sa itaas ng bawat panel.', 'Wala, ito ang una.',
            ['Buksan ang Company info.', 'Ilagay ang pangalan, address, email at telepono.', 'I-upload ang logo (parisukat, 512×512).', 'Save.'],
            ['Field', 'Halimbawa'], [['Pangalan', 'Dispatch System Inc.'], ['Address', '1 Main St, Poblacion, Makati'], ['Telepono', '0917 000 0000'], ['Logo', 'logo.png · 512×512']],
            ['Lumalabas ang logo sa resibo ng test delivery'], ['Malabo o pahabang logo']],
        'accounts' => [0, 'Account types at Job positions', 'Admin › Settings · company & people › Account types', 'Resources\\PanelcategoryResource', 'dev', 'Araw 1, bago gumawa ng user.', 'Ang account type ang nagbubukas ng panel ng tao.', 'Company info',
            ['Tiyaking may adm, whse, co, drv (eksaktong ganito ang sulat).', 'Sa Job positions: gumawa ng Driver at Helper (i-check ang crew), at Staff.'],
            ['Code', 'Para kanino', 'Panel'], [['adm', 'Office', 'Admin /'], ['whse', 'Bodega', '/warehouse, /scan'], ['co', 'Partner hub', '/company, /scan'], ['drv', 'Driver at helper', '/delivery']],
            ['Apat na code, eksaktong ganito ang sulat'], ['Pinalitan ang code: wala nang makakapag-login']],
        'warehouses' => [0, 'Warehouses', 'Admin › Settings · places & routes › Warehouses', 'Resources\\Warehouses\\WarehouseResource', 'off', 'Araw 1.', 'Dito naka-unload ang bawat container.', 'Company info',
            ['New warehouse: pangalan, address, lungsod.', 'Sa listahan ng Warehouses: pindutin ang “Make default” sa pangunahing bodega (o sa Warehouse coverage › Make this the default warehouse).'],
            ['Pangalan', 'Lungsod', 'Default'], [['Manila Warehouse', 'Pasig', 'Oo'], ['Cebu Warehouse', 'Mandaue', 'Hindi']],
            ['Lumalabas sa Containers › New', 'May ✓ sa Default ng isang bodega'], ['Walang default na bodega']],
        'hubs' => [0, 'Logistic hubs', 'Admin › Settings · places & routes › Logistic hubs', 'Resources\\Logistichubs\\LogistichubResource', 'off', 'Araw 1. Isang hub bawat partner.', 'Ang hub ang nagde-deliver; nakatali rito ang trip, user, truck at bilangan.', 'Warehouses',
            ['Gawin ang main hub (atin).', 'Gawin ang bawat partner hub: i-check ang Company hub at Active.', 'Ilagay ang address at contact ng hub.'],
            ['Code', 'Hub', 'Uri', 'Active'], [['MNL', 'Manila Main Hub', 'Main (atin)', 'Oo'], ['CEB', 'Cebu Partner Hub', 'Company hub ✓', 'Oo'], ['DVO', 'Davao Partner Hub', 'Company hub ✓', 'Oo']],
            ['Lumalabas ang hub sa Plan trips'], ['Hindi naka-check ang Company hub']],
        'routeareas' => [1, 'Route areas', 'Admin › Settings · places & routes › Route areas', 'Resources\\RouteareaResource', 'off', 'Bago ang 1st container.', 'Pinagpapangkat ang mga lugar para sa trip.', 'Logistic hubs',
            ['Gumawa ng route area bawat grupo ng lugar na sabay idine-deliver.'],
            ['Route area', 'Mga lugar'], [['Metro Manila North', 'QC, Caloocan, Valenzuela'], ['Cebu Metro', 'Cebu City, Mandaue, Lapu-Lapu']],
            ['Bawat box ay may route area pagkatapos ng unload'], ['Isang lungsod sa dalawang route area']],
        'hubareas' => [1, 'Hub areas at Hub islands', 'Admin › Settings · places & routes › Hub areas', 'Pages\\HubAreas', 'off', 'Bago ang 1st container.', 'Dito nalalaman kung aling hub ang magde-deliver sa address ng box.', 'Logistic hubs, Route areas',
            ['Piliin ang hub.', 'Idagdag ang mga probinsya at lungsod na sakop nito.', 'Sa Hub islands: aling isla ang bawat hub (para sa barko o RoRo).'],
            ['Probinsya', 'Hub', 'Isla'], [['Metro Manila', 'Manila Main Hub', 'Luzon'], ['Cebu, Bohol', 'Cebu Partner Hub', 'Visayas'], ['Davao del Sur', 'Davao Partner Hub', 'Mindanao']],
            ['Walang box sa Addresses to check pagkatapos ng unload'], ['May probinsyang naiwan']],
        'coverage' => [1, 'Maps at Warehouse coverage', 'Admin › Settings · places & routes › Warehouse coverage', 'Pages\\WarehouseCoverage', 'off', 'Bago ang 1st container.', 'Aling bodega ang humahawak sa bawat lugar, at ang mapa para sa trip.', 'Warehouses, Hub areas',
            ['Sa Warehouse coverage: itali ang mga probinsya sa bodega.', 'Sa Maps & routes: tingnan kung tama ang pin ng bawat hub.'],
            ['Bodega', 'Sakop'], [['Manila Warehouse', 'Luzon, Visayas, Mindanao'], ['Cebu Warehouse', 'Cebu, Bohol (direkta)']],
            ['Tama ang bodega sa bawat bagong container'], ['Maling pin ng hub sa mapa']],
        'sections' => [1, 'Warehouse sections', 'Admin › Settings · places & routes › Warehouse sections', 'Pages\\WarehouseSections', 'off', 'Bago ang 1st unload.', 'Sa unload, sinasabi ng Scan app kung saang section ilalagay ang box. Base rin ito ng Count a section.', 'Warehouses, Hub areas',
            ['Piliin ang bodega.', 'Gumawa ng section: code (A, B…), pangalan, kulay.', 'Idagdag ang mga probinsya ng bawat section. Isang probinsya, isang section lang.', 'I-print ang QR label ng bawat section at idikit sa sahig o rack.'],
            ['Section', 'Pangalan', 'Mga probinsya', 'Kulay'], [['A', 'Cebu', 'Cebu, Bohol', 'Dilaw'], ['B', 'Leyte', 'Leyte, Samar', 'Asul'], ['C', 'Davao', 'Davao del Sur', 'Berde'], ['D', 'Manila', 'Metro Manila, Rizal', 'Pula']],
            ['Sa Scan app › Unload: “Section A · Cebu” sa box na pang-Cebu', 'Walang box na “walang section”'], ['Dalawang section para sa iisang probinsya']],
        'ports' => [1, 'Ports at Forwarders (kung may barko)', 'Admin › Settings · places & routes › Ports, Forwarders', 'Pages\\Ports', 'off', 'Bago ang 1st sea shipment.', 'Para sa box na isinasakay sa barko papuntang partner hub.', 'Hub islands',
            ['Idagdag ang mga pantalan.', 'Idagdag ang forwarder at ang mga ruta nila.'],
            ['Port', 'Forwarder', 'Ruta'], [['Manila North Harbor', '2GO Freight', 'Manila → Cebu'], ['Cebu Pier 4', '2GO Freight', 'Cebu → Davao']],
            ['Lumalabas sa Sea shipments › New'], ['Walang port ang isla ng hub']],
        'consolidators' => [2, 'Consolidators at Agents', 'Admin › Settings · trucks & boxes › Consolidators', 'Resources\\ConsolidatorResource', 'off', 'Bago ang 1st container.', 'Galing sa consolidator ang container at listahan ng box.', 'Warehouses',
            ['Gumawa ng consolidator: code at pangalan.', 'Idagdag ang mga agent kung meron.'],
            ['Code', 'Consolidator', 'Lugar'], [['FX', 'Forex Cargo', 'Calgary, AB'], ['IX', 'Icargo Xpress', 'Calgary, AB']],
            ['Lumalabas sa Containers › New'], ['Hindi tugma ang code sa location code ng manifest']],
        'boxes' => [2, 'Box sizes at Box issue types', 'Admin › Settings · trucks & boxes › Box sizes', 'Pages\\BoxSizeSettings', 'off', 'Bago ang 1st unload.', 'Para sa espasyo sa truck at sa mga problema ng box.', 'Consolidators',
            ['Box sizes: pagsamahin ang pareho pero iba ang sulat (“Bulilit” = “Small”).', 'Box issue types: may Damaged. (Ang Missing box, Left behind at Unmanifested box ay kusang ginagawa ng system.)'],
            ['Box size', 'Espasyo', 'Kapareho'], [['Regular', '1.0', 'REG, Standard'], ['Jumbo', '1.8', 'XL, X-LARGE'], ['Bulilit', '0.5', 'Small']],
            ['Walang “hindi kilalang size” sa container'], ['Walang Damaged: walang uri para sa sirang box']],
        'photos' => [2, 'Box photos at Photo storage', 'Admin › Settings · trucks & boxes › Photo storage', 'Pages\\PhotoStorage', 'dev', 'Bago ang 1st unload.', 'Dito naka-save ang photo ng box at ng delivery.', 'Isang R2 bucket',
            ['Sa Photo storage: ilagay ang R2 bucket at i-test.', 'Sa Box photo settings: kailan kailangan ng photo, gaano katagal itatago.'],
            ['Setting', 'Halimbawa'], [['Storage', 'R2 · dispatch-photos'], ['Itago', '90 araw'], ['Photo sa unload', 'Optional · hindi humaharang']],
            ['May photo sa resibo ng test delivery'], ['Key na nailagay sa chat']],
        'users' => [3, 'Users ng office at bodega', 'Admin › Settings · company & people › Users', 'Resources\\UserResource', 'off', 'Bago ang 1st unload.', 'Bawat tao may sariling login; naka-record kung sino ang gumawa.', 'Account types, Warehouses, Hubs',
            ['New user: pangalan, email, account type.', 'Ilagay ang hub at bodega niya.', 'Active: on.'],
            ['Tao', 'Account', 'Hub', 'Bodega'], [['Ramon Cruz', 'adm', 'Manila Main Hub', 'Manila Warehouse'], ['Wade Santos', 'whse', 'Manila Main Hub', 'Manila Warehouse']],
            ['Nakakapag-login sa tamang panel'], ['Iisang account para sa lahat ng tao sa bodega']],
        'drivers' => [3, 'Mga driver at helper', 'Admin › Settings · company & people › Users', 'Resources\\UserResource', 'off', 'Bago ang 1st trip.', 'Ang driver ang makakakita ng trip sa Driver app.', 'Job positions (crew)',
            ['New user: account drv, posisyon Driver o Helper (crew).', 'Ilagay ang hub ng driver.', 'Mobile number para sa tawag ng office.'],
            ['Tao', 'Account', 'Posisyon', 'Hub'], [['Pedro Lim', 'drv', 'Driver', 'Manila Main Hub'], ['Jun Bautista', 'drv', 'Helper', 'Manila Main Hub']],
            ['Lumalabas sa Truck teams bilang crew'], ['Hindi crew ang posisyon: hindi mapipili sa truck']],
        'trucks' => [3, 'Trucks at Truck teams', 'Admin › Settings · trucks & boxes › Trucks', 'Pages\\Fleet', 'off', 'Bago ang 1st trip.', 'Kailangan ng truck at crew ang bawat trip.', 'Mga driver at helper',
            ['Trucks: plate, uri, kapasidad, hub.', 'Truck teams: itali ang driver at helper sa truck.', 'Rental trucks: kung may inuupahan, ilagay ang mga araw.'],
            ['Plate', 'Uri', 'Kapasidad', 'Crew'], [['GAB 5678', '6-wheeler', '150 box', 'Pedro + Jun'], ['NBC 2201', 'L300 van', '60 box', 'Carlo']],
            ['Lumalabas sa Plan trips', 'Nakikita ng driver ang trip'], ['Walang crew ang truck']],
        'rules' => [3, 'Trip rules at Aging limits', 'Admin › Settings · trucks & boxes › Trip rules, Aging limits', 'Pages\\TripRules', 'off', 'Bago ang 1st trip.', 'Ang mga patakaran ng Plan trips, at kailan “matagal na” ang box.', 'Trucks',
            ['Trip rules: sino ang puwedeng lumampas, at ang mga dahilan.', 'Aging limits: ilang araw sa bodega at sa hub bago magbabala.'],
            ['Setting', 'Halimbawa'], [['Lumampas sa kapasidad', 'Office lang'], ['Aging sa bodega', '5 araw'], ['Aging sa hub', '7 araw']],
            ['May “Aging” sa Dashboard', 'Hindi lumalampas ang trip sa kapasidad'], ['Default pa ang aging: baka hindi tugma sa inyo']],
        'fuel' => [3, 'Fuel at Truck tracking', 'Admin › Settings · trucks & boxes › Fuel settings', 'Pages\\FuelSettings', 'off', 'Bago ang 1st trip.', 'Para sa gastos sa fuel at kung nasaan ang truck.', 'Trucks',
            ['Fuel: presyo ng diesel at gasolina, limit bawat trip.', 'Tracking: gaano kadalas, at kailan magbabala.'],
            ['Setting', 'Halimbawa'], [['Diesel', '₱62 / L'], ['Tracking', 'bawat 5 minuto'], ['Babala', 'tumigil ng 30 minuto']],
            ['Nakikita ang truck sa Truck tracking'], ['Naka-off ang location sa phone ng driver']],
        'hubusers' => [4, 'Users ng partner hub', 'Admin › Settings · company & people › Users', 'Resources\\UserResource', 'off', 'Kapag pumayag ang hub, bago ang 1st trip papunta sa kanila.', 'Ang hub ang tatanggap, magpaplano at magde-deliver ng sarili nilang box.', 'Logistic hubs (company hub ✓)',
            ['New user: account co.', 'Hub: ang partner hub nila (hindi ang Manila).', 'Isang account bawat tao sa hub.'],
            ['Tao', 'Account', 'Hub'], [['Liza Reyes', 'co', 'Cebu Partner Hub'], ['Carla Diaz', 'co', 'Cebu Partner Hub']],
            ['Sa /company, mga box ng sariling hub lang ang makikita'], ['Naka-main hub: makikita ang box ng iba']],
        'hubfleet' => [4, 'Driver at truck ng hub', 'Company panel › Drivers, Fleet (gawa ng hub)', null, 'hub', 'Bago ang 1st Hub load ng hub.', 'Ang hub ang nagde-deliver gamit ang sarili nilang driver at truck.', 'Users ng partner hub',
            ['Ang hub mismo ang gagawa sa /company › Drivers at Fleet.', 'Itali ang driver sa truck nila.'],
            ['Truck', 'Uri', 'Driver'], [['CEB 1234', 'L300 van', 'Nonoy'], ['CEB 5566', 'Multicab', 'Boy']],
            ['Lumalabas sa Company › Plan trips'], ['Truck na walang driver']],
        'myarea' => [4, 'Lugar ng hub (My area)', 'Company panel › My area', null, 'hub', 'Bago ang 1st trip papunta sa hub.', 'Tinitingnan ng hub kung tama ang mga lungsod na sakop nila.', 'Hub areas',
            ['Buksan ng hub ang My area.', 'Sabihin sa office kung may kulang o sobra (request).'],
            ['Lungsod', 'Sakop'], [['Cebu City', 'Lahat ng barangay'], ['Lapu-Lapu', 'Lahat'], ['Bantayan', 'Hindi (barko pa)']],
            ['Walang bukas na request sa Hub areas'], ['Lungsod na sakop ng dalawang hub']],
        'phones' => [4, 'Scan app at Driver app sa phone', 'Company › Install apps · Warehouse › Install apps', null, 'all', 'Bago ang 1st unload (bodega) at 1st trip (driver).', 'Ang phone ang gamit sa pag-scan at pag-deliver.', 'Users',
            ['Buksan ang Install apps sa phone at sundan ang link (Add to Home Screen).', 'Payagan ang camera at location.', 'Mag-login: whse/co sa Scan app, drv sa Driver app.', 'Mag-scan ng isang test box.'],
            ['Phone ng', 'App', 'Pahintulot'], [['Wade (bodega)', 'Scan app', 'Camera'], ['Liza (Cebu hub)', 'Scan app', 'Camera'], ['Pedro (driver)', 'Driver app', 'Camera, location']],
            ['Lumalabas ang “Online · every scan is saved”'], ['Hindi pinayagan ang camera: walang scan']],
        'hubcounts' => [4, 'Hub counts (optional)', 'Admin › Settings · places & routes › Hub counts', 'Pages\\HubCountSettings', 'off', 'Kapag pumayag ang hub. Optional.', 'Bilangan ng box na hawak ng hub.', 'Users ng hub, Scan app',
            ['Piliin ang Off, Optional o Scheduled bawat hub.', 'Kung Scheduled: gaano kadalas, araw, aling box, palugit.'],
            ['Hub', 'Bilangan'], [['Cebu Partner Hub', 'Scheduled · Weekly · Lunes'], ['Davao Partner Hub', 'Optional']],
            ['Lumalabas ang Count our boxes sa Scan app ng hub'], ['In-Scheduled nang hindi kinakausap ang hub']],
        'sms' => [5, 'SMS (optional, may bayad)', 'Admin › Settings · messages & AI › SMS settings', 'Pages\\SmsSettings', 'dev', 'Kung gagamitin lang. Optional.', 'Text sa receiver kapag paparating at na-deliver ang box.', 'Account sa SMS provider',
            ['Ilagay ang key sa SMS settings.', 'I-on lang ang mga text na gusto.', 'Mag-test sa sariling number.'],
            ['Text', 'Halimbawa'], [['Paparating', 'Darating ang box mo bukas, Dec 1'], ['Na-deliver', 'Na-deliver ang INV00013. Salamat!']],
            ['Natanggap ang test SMS; nasa SMS log'], ['Hindi nag-test bago i-on']],
        'ai' => [5, 'AI (optional, may bayad)', 'Admin › Settings · messages & AI › AI', 'Pages\\AiSettings', 'dev', 'Kahit kailan. Optional.', 'Tumutulong sa trip, address, photos at manifest. Tingnan ang tab na “Paano gumagana ang AI”.', 'Account at key ng AI',
            ['Ilagay ang key sa Settings › AI.', 'I-on ang mga helper isa-isa, hindi lahat nang sabay.'],
            ['Helper', 'Simula'], [['AI address cleaning', 'On'], ['Trip helper', 'On'], ['AI photo check', 'Mamaya']],
            ['Hindi grey ang type box sa Plan trips'], ['Inasahang AI ang magpapasya: suhestiyon lang ito']],
        'print' => [5, 'Print at resibo', 'Admin › Settings · company & people › Print settings, App icons', 'Pages\\PrintSettings', 'off', 'Bago ang 1st delivery.', 'Hitsura ng resibo at ng icon ng app sa phone.', 'Company info',
            ['Piliin ang laki ng papel at ang mga ipapakita.', 'App icons: logo sa home screen ng phone.'],
            ['Setting', 'Halimbawa'], [['Papel', '80 mm thermal'], ['Ipakita', 'Pirma, photo, oras']],
            ['Tama ang resibo sa test delivery'], ['Maliit na logo sa icon']],
        'connections' => [5, 'Consolidator connections', 'Admin › Sea & partner hubs › Consolidator connections', 'Pages\\ConsolidatorConnections', 'dev', 'Huli, kapag gumagana na ang lahat.', 'Ipinapadala ang status ng box pabalik sa CMS ng consolidator.', 'Consolidators, connector sa CMS nila',
            ['I-install ang connector sa CMS (C10).', 'Status mapping: ✨ Suggest, saka i-check.', 'Mag-test ng isang status.'],
            ['Consolidator', 'Connector', 'Status'], [['Forex Cargo', 'C10', 'Arrived, Out for delivery, Delivered'], ['Icargo Xpress', 'wala pa', '—']],
            ['Lumalabas ang status sa CMS nila'], ['Inuna bago ang hub at section']],
        'testrun' => [5, 'Test run: isang container hanggang customer', 'Lahat ng panel', null, 'all', 'Isang araw bago ang go-live.', 'Dito mo makikita kung tama ang lahat bago ang totoong box.', 'Hakbang 1 hanggang 26',
            ['Admin › Containers: test container na may 10 box (o basahin ang manifest).', 'Scan app (bodega) › Unload: i-scan ang 10 box; tingnan ang section.', 'Admin › Plan trips: piliin ang hub at ang truck; Create trip.', 'Scan app › Pick boxes, tapos Load truck.', 'Scan app (hub) › Receive truck.', 'Company › Plan trips: trip ng hub; Hub load.', 'Driver app: Deliver, pirma at photo; tingnan ang resibo.', 'Count a section at Count our boxes: dapat 0 Missing.'],
            ['Hakbang', 'Sino', 'Inaasahan'], [['Unload', 'Bodega · Scan app', '10 / 10, may section'], ['Plan trips', 'Office · Admin', '1 trip, 10 box'], ['Receive truck', 'Hub · Scan app', '10 / 10'], ['Deliver', 'Driver app', 'resibo, pirma, photo']],
            ['May delivery na may pirma at photo', 'Walang pula sa Mali ang setup'], ['Sinimulan sa totoong container nang walang test']],
    ];
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/Navigation/Menu.php
mkdir -p 'app/Support/Navigation'
cat > 'app/Support/Navigation/Menu.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support\Navigation;

use App\Models\Shipping\WrongHubBox;
use App\Support\Shipping\Shipments;
use App\Support\Tracking\Tracker;
use App\Support\Trips\TripFill;
use Filament\Navigation\NavigationGroup;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;

/**
 * The side menu of the Admin, Warehouse and Partner hub panels, in one place:
 * the groups (in the order of the work of the day) and, per page, its group, name and place.
 * Pages not listed here keep their own group and name.
 */
class Menu
{
    /** Panel => [group name => folded at first]. */
    public const GROUPS = [
        'admin' => [
            'Boxes' => false, 'Trips & delivery' => false, 'Sea & partner hubs' => false, 'Money' => false,
            'AI helpers' => true, 'Scan on this computer' => false,
            'Settings · company & people' => true, 'Settings · places & routes' => true,
            'Settings · trucks & boxes' => true, 'Settings · messages & AI' => true, 'Help' => false,
        ],
        'warehouse' => [
            'Boxes' => false, 'Trips' => false, 'Sea & returns' => false, 'Scan on this computer' => false,
            'Trucks' => false, 'AI helpers' => true, 'Settings & help' => true,
        ],
        'company' => [
            'Coming in' => false, 'Delivery' => false, 'Returns' => false, 'Scan on this computer' => false,
            'Trucks & people' => false, 'AI helpers' => true, 'Settings & help' => true,
        ],
    ];

    /** Panel => [page or resource class (short, after the panel's namespace) => [group, name or null to keep, sort]]. */
    public const ITEMS = [
        'admin' => [
            'Resources\\ContainerResource' => ['Boxes', null, 1],
            'Resources\\Unmanifesteds\\UnmanifestedResource' => ['Boxes', null, 2],
            'Resources\\Inventories\\InventoryResource' => ['Boxes', 'Inventory', 3],
            'Pages\\WhereToUnload' => ['Boxes', null, 1],
            'Resources\\Boxsummaries\\BoxsummaryResource' => ['Boxes', 'Box summary', 4],
            'Resources\\Searchinvs\\SearchinvResource' => ['Boxes', 'Find a box', 5],
            'Resources\\Invoiceissues\\InvoiceissueResource' => ['Boxes', 'Box issues', 6],
            'Pages\\BoxPhotos' => ['Boxes', 'Box photos', 7],
            'Pages\\SectionCounts' => ['Boxes', 'Section counts', 8],

            'Resources\\Deliverylogs\\DeliverylogResource' => ['Trips & delivery', 'Delivery trips', 1],
            'Resources\\Deliveryinvs\\DeliveryinvResource' => ['Trips & delivery', 'Delivery invoices', 2],
            'Pages\\PlanTrips' => ['Trips & delivery', null, 0],
            'Pages\\NewBoxes' => ['Trips & delivery', null, 0],
            'Pages\\Picking' => ['Trips & delivery', null, 1],
            'Pages\\Redelivery' => ['Trips & delivery', null, 1],
            'Pages\\AddressesToCheck' => ['Trips & delivery', null, 2],
            'Pages\\Overrides' => ['Trips & delivery', null, 2],
            'Pages\\WarehouseTransfers' => ['Trips & delivery', null, 2],
            'Pages\\CrewBoard' => ['Trips & delivery', null, 3],
            'Pages\\TruckTracking' => ['Trips & delivery', null, 4],
            'Pages\\TruckDay' => ['Trips & delivery', null, 5],

            'Pages\\SeaShipments' => ['Sea & partner hubs', null, 1],
            'Pages\\WrongHub' => ['Sea & partner hubs', null, 2],
            'Pages\\HubCounts' => ['Sea & partner hubs', 'Hub counts', 3],

            'Pages\\CostPerBox' => ['Money', null, 1],
            'Pages\\Fuel' => ['Money', null, 2],

            'Pages\\Scaninvoice' => ['Scan on this computer', 'Unload container', 1],
            'Pages\\Scanload' => ['Scan on this computer', 'Load truck', 2],
            'Pages\\ReturnBoxes' => ['Scan on this computer', 'Return boxes', 3],

            'Pages\\Companyinfo' => ['Settings · company & people', 'Company info', 1],
            'Pages\\AppIcons' => ['Settings · company & people', null, 2],
            'Pages\\PrintSettings' => ['Settings · company & people', null, 3],
            'Resources\\UserResource' => ['Settings · company & people', null, 4],
            '\\BezhanSalleh\\FilamentShield\\Resources\\Roles\\RoleResource' => ['Settings · company & people', null, 5],
            'Resources\\Workpositions\\WorkpositionResource' => ['Settings · company & people', 'Job positions', 6],
            'Resources\\PanelcategoryResource' => ['Settings · company & people', 'Account types', 7],

            'Resources\\Warehouses\\WarehouseResource' => ['Settings · places & routes', null, 1],
            'Pages\\WarehouseSections' => ['Settings · places & routes', null, 2],
            'Pages\\WarehouseCoverage' => ['Settings · places & routes', null, 2],
            'Pages\\HubAreas' => ['Settings · places & routes', null, 2],
            'Resources\\Logistichubs\\LogistichubResource' => ['Settings · places & routes', 'Logistic hubs', 3],
            'Pages\\HubIslands' => ['Settings · places & routes', null, 4],
            'Pages\\HubCountSettings' => ['Settings · places & routes', 'Hub counts', 5],
            'Pages\\Forwarders' => ['Settings · places & routes', 'Forwarders', 4],
            'Pages\\Ports' => ['Settings · places & routes', 'Ports', 4],
            'Resources\\RouteareaResource' => ['Settings · places & routes', 'Route areas', 5],
            'Pages\\MapsRoutes' => ['Settings · places & routes', null, 6],

            'Pages\\Fleet' => ['Settings · trucks & boxes', 'Trucks', 1],
            'Pages\\RentalTrucks' => ['Settings · trucks & boxes', null, 1],
            'Resources\\Truckteams\\TruckteamResource' => ['Settings · trucks & boxes', 'Truck teams', 2],
            'Pages\\TrackingSettings' => ['Settings · trucks & boxes', 'Truck tracking settings', 3],
            'Pages\\FuelSettings' => ['Settings · trucks & boxes', 'Fuel settings', 4],
            'Pages\\BoxSizeSettings' => ['Settings · trucks & boxes', null, 5],
            'Pages\\TripRules' => ['Settings · trucks & boxes', null, 5],
            'Resources\\Boxissues\\BoxissueResource' => ['Settings · trucks & boxes', 'Box issue types', 6],
            'Pages\\BoxPhotoSettings' => ['Settings · trucks & boxes', 'Box photo settings', 7],
            'Pages\\PhotoStorage' => ['Settings · trucks & boxes', 'Photo storage', 7],
            'Pages\\AgingLimits' => ['Settings · trucks & boxes', null, 8],
            'Resources\\ConsolidatorResource' => ['Settings · trucks & boxes', null, 9],
            'Resources\\CompanyResource' => ['Settings · trucks & boxes', 'Agents', 10],

            'Pages\\SmsSettings' => ['Settings · messages & AI', null, 1],
            'Pages\\SmsLog' => ['Settings · messages & AI', null, 2],
            'Pages\\AiSettings' => ['Settings · messages & AI', 'AI settings', 3],
            'Pages\\ChatSettings' => ['Settings · messages & AI', 'Chat', 5],
            'Pages\\Chats' => ['Trips & delivery', 'Chats', 9],
            'Pages\\AddressAi' => ['Settings · messages & AI', null, 4],
            'Resources\\HelpGuides\\HelpGuideResource' => ['Settings · messages & AI', 'Help guides (edit)', 4],

            'Pages\\HelpGuide' => ['Help', null, 1],
        ],
        'warehouse' => [
            'Resources\\Containers\\ContainerResource' => ['Boxes', null, 1],
            'Resources\\Inventories\\InventoryResource' => ['Boxes', 'Inventory', 2],
            'Pages\\Sections' => ['Boxes', null, 3],
            'Resources\\Searchinvs\\SearchinvResource' => ['Boxes', 'Find a box', 4],
            'Resources\\Deliveryinvs\\DeliveryinvResource' => ['Boxes', 'Delivery invoices', 5],
            'Resources\\Invoiceissues\\InvoiceissueResource' => ['Boxes', 'Box issues', 6],
            'Pages\\BoxPhotos' => ['Boxes', 'Box photos', 7],
            'Pages\\SectionCounts' => ['Boxes', 'Section counts', 8],

            'Resources\\Deliverylogs\\DeliverylogResource' => ['Trips', 'Delivery trips', 1],
            'Resources\\Whdeliverylogs\\WhdeliverylogResource' => ['Trips', 'Transfers to other warehouses', 2],
            'Pages\\PlanTrips' => ['Trips', null, 0],
            'Pages\\NewBoxes' => ['Trips', null, 0],
            'Pages\\Routes' => ['Trips', 'Delivery routes', 0],
            'Pages\\Picking' => ['Trips', null, 1],
            'Pages\\Redelivery' => ['Trips', null, 1],
            'Pages\\AddressesToCheck' => ['Trips', null, 2],
            'Pages\\Overrides' => ['Trips', null, 2],
            'Pages\\WarehouseTransfers' => ['Trips', null, 2],
            'Pages\\CrewBoard' => ['Trips', null, 3],
            'Pages\\TruckTracking' => ['Trips', null, 3],
            'Pages\\TruckDay' => ['Trips', null, 4],
            'Pages\\Fuel' => ['Trips', null, 5],

            'Pages\\SeaShipments' => ['Sea & returns', null, 1],
            'Pages\\ComingBack' => ['Sea & returns', null, 2],

            'Pages\\Unloadedcontainer' => ['Scan on this computer', 'Unload container', 1],
            'Pages\\Hubloaded' => ['Scan on this computer', 'Load delivery truck', 2],
            'Pages\\HubReturnBoxes' => ['Scan on this computer', 'Return boxes', 3],
            'Pages\\Whloaded' => ['Scan on this computer', 'Load transfer truck', 4],
            'Pages\\Whunloaded' => ['Scan on this computer', 'Receive transfer truck', 5],

            'Pages\\Chats' => ['Boxes', 'Chats', 9],
            'Pages\\Fleet' => ['Trucks', 'Trucks', 1],
            'Pages\\RentalTrucks' => ['Trucks', null, 2],
            'Pages\\Crew' => ['Trucks', 'Crew', 2],

            'Pages\\MapsRoutes' => ['Settings & help', null, 1],
            'Pages\\WarehouseCoverage' => ['Settings & help', null, 1],
            'Pages\\InstallApps' => ['Settings & help', null, 2],
            'Pages\\HelpGuide' => ['Settings & help', null, 3],
        ],
        'company' => [
            'Pages\\IncomingShipments' => ['Coming in', null, 1],
            'Pages\\IncomingBoxes' => ['Coming in', null, 2],

            'Pages\\PlanTrips' => ['Delivery', null, 0],
            'Pages\\Picking' => ['Delivery', null, 1],
            'Resources\\Deliverylogs\\DeliverylogResource' => ['Delivery', 'Delivery trips', 1],
            'Resources\\Deliveryinvs\\DeliveryinvResource' => ['Delivery', 'Delivery invoices', 2],
            'Pages\\NotDelivered' => ['Delivery', null, 3],
            'Pages\\AddressesToCheck' => ['Delivery', null, 3],
            'Pages\\TrackBox' => ['Delivery', null, 4],
            'Pages\\Chats' => ['Delivery', 'Chats', 9],
            'Pages\\MyArea' => ['Settings & help', 'My area', 0],

            'Pages\\WrongHub' => ['Returns', null, 1],
            'Pages\\BoxCounts' => ['Coming in', 'Box counts', 9],

            'Pages\\LoadTruck' => ['Scan on this computer', 'Load truck', 1],
            'Pages\\ReturnBoxes' => ['Scan on this computer', 'Return boxes', 2],

            'Pages\\Fleet' => ['Trucks & people', 'Trucks', 1],
            'Pages\\RentalTrucks' => ['Trucks & people', null, 2],
            'Pages\\CrewBoard' => ['Trucks & people', null, 2],
            'Pages\\HubDrivers' => ['Trucks & people', null, 2],
            'Pages\\Crew' => ['Trucks & people', 'Crew', 3],
            'Pages\\TruckTracking' => ['Trucks & people', null, 4],
            'Pages\\TruckDay' => ['Trucks & people', null, 5],
            'Pages\\Fuel' => ['Trucks & people', null, 6],

            'Pages\\BoxPhotos' => ['Settings & help', 'Box photos', 1],
            'Pages\\MapsRoutes' => ['Settings & help', null, 2],
            'Pages\\InstallApps' => ['Settings & help', null, 3],
            'Pages\\HelpGuide' => ['Settings & help', null, 4],
        ],
    ];

    /** Pages with a number of what waits: panel => [short class => counter]. */
    public const BADGES = [
        'admin' => ['Pages\\Chats' => 'chat', 'Pages\\SeaShipments' => 'sea', 'Pages\\WrongHub' => 'wrongHub', 'Pages\\NewBoxes' => 'newBoxes'],
        'warehouse' => ['Pages\\Chats' => 'chat', 'Pages\\SeaShipments' => 'sea', 'Pages\\ComingBack' => 'comingBack', 'Pages\\NewBoxes' => 'newBoxes'],
        'company' => ['Pages\\Chats' => 'chat', 'Pages\\IncomingShipments' => 'sea', 'Pages\\WrongHub' => 'wrongHub'],
    ];

    protected const BASE = ['admin' => 'App\\Filament\\', 'warehouse' => 'App\\Filament\\Warehouse\\', 'company' => 'App\\Filament\\Company\\'];

    public static function has(?string $panel): bool
    {
        return isset(self::GROUPS[$panel ?? '']);
    }

    /** @return array<NavigationGroup> */
    public static function groups(string $panel): array
    {
        return collect(self::GROUPS[$panel] ?? [])
            ->map(fn (bool $folded, string $name) => NavigationGroup::make($name)->collapsible()->collapsed($folded))
            ->values()->all();
    }

    protected static function full(string $panel, string $short): string
    {
        return str_starts_with($short, '\\') ? ltrim($short, '\\') : self::BASE[$panel].$short;
    }

    /** @return array<class-string, array{0: string, 1: ?string, 2: int}> */
    public static function items(string $panel): array
    {
        return collect(self::ITEMS[$panel] ?? [])->mapWithKeys(fn ($v, $k) => [static::full($panel, $k) => $v])->all();
    }

    /** @return array<class-string, string> */
    public static function badges(string $panel): array
    {
        return collect(self::BADGES[$panel] ?? [])->mapWithKeys(fn ($v, $k) => [static::full($panel, $k) => $v])->all();
    }

    /** The number shown beside a page, kept for a minute; null when nothing waits. */
    public static function count(string $panel, string $counter): ?string
    {
        $user = Auth::user();
        if (! $user) {
            return null;
        }
        try {
            if ($counter === 'chat') {
                // Part 51: unread chat messages (kept 15 seconds: a chat moves faster than boxes)
                $n = Cache::remember("menu:chat:{$user->getKey()}", 15, fn (): int => \App\Support\Chat\Chats::ready() ? array_sum(\App\Support\Chat\Chats::unread($user)) : 0);

                return $n > 0 ? (string) $n : null;
            }
            $n = Cache::remember("menu:{$panel}:{$user->getKey()}:{$counter}", 60, function () use ($panel, $user, $counter): int {
                if ($counter === 'newBoxes') {
                    // new boxes of cities that already have a trip (board 45b)
                    return (int) collect(TripFill::newBoxes($user))->sum('n');
                }
                if (! Shipments::ready()) {
                    return 0;
                }
                $hub = Tracker::hubFor($user, $panel);
                if ($hub === false) {
                    return 0;
                }

                return match ($counter) {
                    'sea' => Shipments::visible($hub)->where('status', '!=', 'received')->count(),
                    'wrongHub' => WrongHubBox::query()->when(is_int($hub), fn ($q) => $q->where('logistichub_id', $hub))->where('status', 'waiting')->count(),
                    'comingBack' => WrongHubBox::query()->where('status', 'returning')->count(),
                    default => 0,
                };
            });
        } catch (\Throwable) {
            return null;
        }

        return $n > 0 ? (string) $n : null;
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Support/Warehouses/Routes.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Routes.php' <<'DISPATCH_FILE_END_8'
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
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- resources/views/filament/trips/new-trip.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/new-trip.blade.php' <<'DISPATCH_FILE_END_9'
<x-filament-panels::page>
<div class="ds-nt">
    <div class="ds-nt__top">
        <span class="ds-te__title"><a href="{{ $listUrl }}" class="ds-te__link">‹ Delivery trips</a><h1>New trip by hand</h1><small>For a trip Plan trips does not make. Most days, ✦ Plan trips makes them for you.</small></span>
        @if ($planUrl)<a href="{{ $planUrl }}" class="ds-nt__plan">✦ Use Plan trips instead</a>@endif
    </div>
    <div class="ds-nt__grid">
        <div class="ds-nt__steps">
            @if (! $atHub)
                <section class="ds-cb__card ds-nt__card">
                    <span class="ds-nt__h"><i>1</i><b>Where does it go?</b></span>
                    <span class="ds-nt__two">
                        <button type="button" wire:click="pickGo('direct')" @class(['ds-nt__opt', 'is-on' => $go === 'direct'])><em>🏠</em><span><b>Direct to customers</b><small>Our truck delivers to each receiver{{ $hubName ? ' · from '.$hubName : '' }}</small></span></button>
                        <button type="button" wire:click="pickGo('hub')" @class(['ds-nt__opt', 'is-on' => $go === 'hub'])><em>⌂</em><span><b>To a partner hub</b><small>The hub delivers with its own trucks</small></span></button>
                    </span>
                    @if ($go === 'hub')
                        <span class="ds-nt__chips">
                            @forelse ($hubs as $h)
                                <button type="button" wire:click="pickHub({{ $h->id }})" @class(['ds-nt__chip', 'is-on' => $hub === $h->id])><i style="background: {{ $color($h->id) }}"></i>{{ $h->hub_name }}</button>
                            @empty
                                <small class="ds-te__hint">No other active hub.</small>
                            @endforelse
                        </span>
                    @endif
                    @if ($routesOn && $go === 'direct')
                        {{-- Part 55 (board 98b): the route, under Direct --}}
                        <div class="ds-nt__route">
                            <b>└ 🛣️ Which route? <em>optional</em></b>
                            <span class="ds-nt__chips">
                                <button type="button" wire:click="pickRoute" @class(['ds-nt__chip', 'is-on' => ! $route])><i style="background: #cbd5e1"></i>No route</button>
                                @foreach ($routes as $r)
                                    <button type="button" wire:click="pickRoute({{ $r->id }})" @class(['ds-nt__chip', 'is-on' => $route === $r->id, 'is-offday' => ! $routeDay($r)])><i style="background: {{ $r->color }}"></i>{{ $r->name }} <small>{{ $routeWaiting[$r->id] ?? 0 }}</small></button>
                                @endforeach
                            </span>
                            <small class="ds-te__hint">@if ($selRoute)✓ {{ $selRoute->truck_id ? 'The default truck of '.$selRoute->name.' is picked (⭐).' : $selRoute->name.' has no default truck.' }} On the next page (Assign invoices) only the boxes of {{ $selRoute->name }} show.@else No route: every box shows on Assign invoices, as before.@endif</small>
                            @if ($selRoute && ! $routeDay($selRoute))<small class="ds-nt__offday">⚠️ Not a day of this route ({{ $routeDays($selRoute) }}); you can still make the trip.</small>@endif
                        </div>
                    @endif
                </section>
            @endif
            <section class="ds-cb__card ds-nt__card">
                <span class="ds-nt__h"><i>{{ $atHub ? 1 : 2 }}</i><b>Truck</b><small>Check its space first: a full truck is safe, an overloaded one is not</small></span>
                <span class="ds-nt__trucks">
                    @forelse ($trucks as $t)
                        <button type="button" wire:click="pickTruck({{ $t['id'] }})" @disabled($t['state'] === 'off') @class(['ds-nt__truck', 'is-on' => $truck === $t['id'], 'is-off' => $t['state'] === 'off'])>
                            <span class="ds-nt__trow"><b>{{ $t['plate'] }}</b><em class="is-{{ $t['state'] }}">{{ $t['state'] === 'busy' && $t['on'] ? 'On '.$t['on'] : $t['label'] }}</em></span>
                            <small>{{ $t['kind'] ?: 'Truck' }} · {{ $t['capacity'] }} space</small>
                            <small class="ds-nt__crew">👥 {{ $t['state'] === 'free' ? $t['sub'] : ($t['state'] === 'busy' ? 'Crew on '.$t['on'] : '—') }}</small>
                            @if ($selRoute && (int) $selRoute->truck_id === (int) $t['id'])<small class="ds-nt__def">⭐ Default truck of {{ $selRoute->name }}</small>@endif
                        </button>
                    @empty
                        <small class="ds-te__hint">No trucks in this hub yet.</small>
                    @endforelse
                </span>
                @if ($sel && $sel['state'] === 'busy')
                    <span class="ds-wc__asked">{{ $sel['plate'] }} is still on {{ $sel['on'] }}: this trip waits and starts when it closes. The crew sees it as soon as the truck is free.</span>
                @endif
                @error('truck')<small class="ds-nt__err">{{ $message }}</small>@enderror
            </section>
            <section class="ds-cb__card ds-nt__card">
                <span class="ds-nt__h"><i>{{ $atHub ? 2 : 3 }}</i><b>When</b></span>
                <span class="ds-nt__when">
                    <label><small>Leaves</small><span class="ds-nt__chips">@foreach (['today' => 'Today', 'tomorrow' => 'Tomorrow', 'date' => 'Pick a date'] as $k => $l)<button type="button" wire:click="setDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => $day === $k])>{{ $l }}</button>@endforeach</span>
                        @if ($day === 'date')<input type="date" wire:model.live="date" class="ds-te__input">@endif</label>
                    <label><small>Arrives (ETA)</small><input type="date" wire:model="eta" class="ds-te__input"></label>
                    <label><small>Trip day</small><span class="ds-nt__chips">@foreach ([1, 2, 3] as $n)<button type="button" wire:click="$set('tripDay', {{ $n }})" @class(['ds-nt__chip', 'is-on' => $tripDay === $n])>Day {{ $n }}</button>@endforeach</span></label>
                </span>
            </section>
            <section class="ds-cb__card ds-nt__card">
                <span class="ds-nt__h"><i>{{ $atHub ? 3 : 4 }}</i><b>Paperwork</b><small>optional</small></span>
                <span class="ds-nt__two">
                    <label><small>Waybill no.</small><span class="ds-nt__field"><input type="text" wire:model.live.debounce.400ms="waybill" class="ds-te__input" placeholder="WB-12345">@if ($waybillOk === true)<em class="is-ok">✓ looks right</em>@elseif ($waybillOk === false)<em class="is-bad">format: WB-12345</em>@endif</span></label>
                    <label><small>Container no.</small><input type="text" wire:model="container" class="ds-te__input" placeholder="CN-12345"></label>
                </span>
            </section>
        </div>
        <aside class="ds-cb__card ds-nt__sum">
            <b class="ds-nt__sumh">Trip summary</b>
            @foreach ([
                'Going to' => $atHub ? 'Direct to customers' : ($go === 'hub' ? '→ '.$toName : 'Direct to customers'),
            ] + ($routesOn && $go === 'direct' ? ['🛣️ Route' => $selRoute?->name ?? 'No route'] : []) + [
                'Truck' => $sel ? $sel['plate'].' · '.$sel['capacity'].' space' : 'No truck yet',
                'Crew' => $sel && $sel['state'] === 'free' ? $sel['sub'] : ($sel ? 'Crew of '.$sel['plate'] : '—'),
                'Leaves' => $fmt($date),
                'Arrives' => $fmt($eta),
                'Trip day' => 'Day '.$tripDay,
                'Made by' => '✎ By hand · '.(auth()->user()?->first_name ?? 'you'),
            ] as $k => $v)
                <span class="ds-nt__row"><span>{{ $k }}</span><b>{{ $v }}</b></span>
            @endforeach
            <span class="ds-nt__space"><small>Truck space</small><span class="ds-tl__bar"><i style="width: 0%"></i></span><small>0 of {{ $sel['capacity'] ?? 0 }} · boxes are added after Create</small></span>
            <button type="button" class="ds-nt__go" wire:click="createTrip(true)" wire:loading.attr="disabled">Create trip and add boxes</button>
            <button type="button" class="ds-nt__only" wire:click="createTrip(false)" wire:loading.attr="disabled">Create only</button>
            <a href="{{ $listUrl }}" class="ds-nt__cancel">Cancel</a>
            <small class="ds-te__hint">Saved as “✎ By hand” in Delivery trips. The trip number is given when you press Create. Delivered date fills itself when the last box is delivered.</small>
        </aside>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- resources/views/filament/warehouse/routes.blade.php
mkdir -p 'resources/views/filament/warehouse'
cat > 'resources/views/filament/warehouse/routes.blade.php' <<'DISPATCH_FILE_END_10'
<x-filament-panels::page>
<div class="ds-rt" x-data>
    <span class="ds-rt__pill">🏭 {{ $whName }} · delivers direct, no partner hub · only the Warehouse panel has routes</span>
    <div class="ds-rt__grid">
        {{-- left: the routes --}}
        <section class="ds-cb__card ds-rt__list">
            <span class="ds-rt__head"><b>Routes</b><small>{{ $routes->count() }} {{ $routes->count() === 1 ? 'route' : 'routes' }} · {{ array_sum($waiting) }} boxes waiting</small>
                <button type="button" wire:click="newRoute" wire:loading.attr="disabled" class="ds-rt__add">+ New route</button></span>
            @forelse ($routes as $r)
                <button type="button" wire:click="pick({{ $r->id }})" @class(['ds-rt__route', 'is-on' => $sel === $r->id])>
                    <i style="background: {{ $r->color }}"></i>
                    <span class="ds-rt__rname"><b>{{ $r->name }}</b><small>{{ $r->places->map(fn ($p) => $p->city ?: 'All of '.$p->province)->take(6)->join(', ') ?: 'No cities yet' }}{{ $r->places->count() > 6 ? ' +'.($r->places->count() - 6) : '' }}</small></span>
                    <span class="ds-rt__rnum"><b>{{ $waiting[$r->id] ?? 0 }} boxes</b><small>{{ $daysText($r) }}</small></span>
                </button>
            @empty
                <span class="ds-rt__empty">No routes yet. Tap <b>+ New route</b>, or type a name on the right (e.g. MM-South) and tap <b>Create route</b>. Then tap the cities of the route.</span>
            @endforelse
            @if ($lone->isNotEmpty())
                <div class="ds-rt__lone">
                    <b>⚠️ {{ $lone->count() }} {{ $lone->count() === 1 ? 'city has' : 'cities have' }} boxes but no route</b>
                    @foreach ($lone as $l)
                        <span><em>{{ $l['city'] ?: 'All of '.$l['province'] }}, {{ $l['province'] }} · {{ $l['n'] }} {{ $l['n'] === 1 ? 'box' : 'boxes' }}</em>
                            @if ($selRoute)<button type="button" wire:click="addLone(@js($l['province']), @js($l['city']))">Add to {{ $selRoute->name }}</button>@endif</span>
                    @endforeach
                    <small>Boxes with no route still show on Plan trips and Assign invoices (“No route”), so no box is left behind. If a partner hub delivers a province, add it to Hub areas instead.</small>
                </div>
            @endif
        </section>

        {{-- right: the selected route --}}
        <section class="ds-cb__card ds-rt__edit">
            <span class="ds-rt__head"><i class="ds-rt__dot" style="background: {{ $color }}"></i><b>{{ $selRoute ? $selRoute->name : 'New route' }}</b>
                @if ($selRoute)<small>{{ $waiting[$selRoute->id] ?? 0 }} boxes waiting · {{ $selRoute->places->count() }} {{ $selRoute->places->count() === 1 ? 'place' : 'places' }}</small>@endif</span>
            <div class="ds-rt__form">
                <label><b>Name</b><input type="text" wire:model="name" x-ref="routeName" x-on:ds-route-name.window="$nextTick(() => { $refs.routeName.focus(); $refs.routeName.select() })" class="ds-te__input" placeholder="Type a name, e.g. MM-South" maxlength="60">@error('name')<small class="ds-nt__err">{{ $message }}</small>@enderror</label>
                <span><b>Days of the trips</b><span class="ds-nt__chips">@foreach ($dayNames as $k => $d)<button type="button" wire:click="toggleDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => in_array($k, $days, true)])>{{ $d }}</button>@endforeach</span><small class="ds-te__hint">None picked = every day.</small></span>
                <label><b>Default truck</b><select wire:model="truckId" class="ds-te__input"><option value="">— none —</option>@foreach ($trucks as $t)<option value="{{ $t->id }}">{{ $t->plate_no }}{{ $t->category ? ' · '.$t->category : '' }}</option>@endforeach</select><small class="ds-te__hint">Picked by itself on New trip by hand; the truck's crew is the driver.</small></label>
                <span><b>Colour</b><span class="ds-rt__colors">@foreach ($colors as $c)<button type="button" wire:click="pickColor('{{ $c }}')" @class(['is-on' => $color === $c]) style="background: {{ $c }}" title="{{ $c }}"></button>@endforeach</span></span>
            </div>
            <span class="ds-rt__save"><button type="button" wire:click="save" class="ds-nt__go">{{ $selRoute ? 'Save route' : 'Create route' }}</button>
                @if ($selRoute)<button type="button" wire:click="remove" wire:confirm="Remove the route {{ $selRoute->name }}? Trips already made keep it." class="ds-rt__del">Remove route</button>@endif</span>

            <div @class(['ds-rt__places', 'is-locked' => ! $selRoute])>
                <b>Places of the route</b>
                @if (! $selRoute)<small class="ds-te__hint">Create the route first, then pick its cities.</small>@endif
                <span class="ds-nt__chips">
                    @foreach ($places as $pk => $p)
                        <button type="button" wire:click="pickProv(@js($pk))" @class(['ds-nt__chip', 'is-on' => $prov === $pk])>{{ $p['province'] }} <small>{{ $p['n'] }}</small></button>
                    @endforeach
                </span>
                @if ($prov && isset($places[$prov]))
                    @php($pp = $places[$prov])
                    <span class="ds-rt__whole">
                        <button type="button" wire:click="toggleProvince(@js($pp['province']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $pp['route'] === $selRoute->id, 'is-other' => $pp['route'] && (! $selRoute || $pp['route'] !== $selRoute->id)])>
                            <em>{{ $selRoute && $pp['route'] === $selRoute->id ? '✓' : ($pp['route'] ? '●' : '+') }}</em>All of {{ $pp['province'] }}
                            @if ($pp['route'] && isset($byId[$pp['route']]))<small style="color: {{ $byId[$pp['route']]->color }}">{{ $byId[$pp['route']]->name }}</small>@endif</button>
                        <small class="ds-te__hint">Every city of the province, except cities on another route.</small>
                    </span>
                    <span class="ds-rt__cities">
                        @foreach ($pp['cities'] as $ck => $c)
                            @php($own = $c['route'])
                            <button type="button" wire:click="toggleCity(@js($pp['province']), @js($c['city']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $own === $selRoute->id, 'is-other' => $own && (! $selRoute || $own !== $selRoute->id), 'is-none' => ! $own && ! $pp['route']])>
                                <em>{{ $selRoute && $own === $selRoute->id ? '✓' : ($own ? '●' : '+') }}</em>{{ $c['city'] }} <small>{{ $c['n'] }}</small>
                                @if ($own && isset($byId[$own]) && (! $selRoute || $own !== $selRoute->id))<small style="color: {{ $byId[$own]->color }}">{{ $byId[$own]->name }}</small>@endif
                            </button>
                        @endforeach
                    </span>
                    <small class="ds-te__hint">✓ on this route · ● on another route (tap to move it here) · + no route yet. A city is on one route only.</small>
                @elseif (empty($places))
                    <small class="ds-te__hint">No boxes are waiting in this warehouse now. Type a place below.</small>
                @endif
                @if ($selRoute)
                    <span class="ds-rt__type"><input type="text" wire:model="newProv" class="ds-te__input" placeholder="Province (e.g. Cavite)"><input type="text" wire:model="newCity" class="ds-te__input" placeholder="City (empty = the whole province)"><button type="button" wire:click="addPlace" class="ds-nt__chip">+ Add</button></span>
                    @error('newProv')<small class="ds-nt__err">{{ $message }}</small>@enderror
                @endif
            </div>
        </section>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- resources/views/filament/widgets/routes-today.blade.php
mkdir -p 'resources/views/filament/widgets'
cat > 'resources/views/filament/widgets/routes-today.blade.php' <<'DISPATCH_FILE_END_11'
<x-filament-widgets::widget>
<section class="ds-cb__card ds-rd">
    <span class="ds-rd__head"><b>🛣️ Today by route</b><small>{{ now()->format('D, M j') }} · tap a route to see only its trips</small><a href="{{ $routesUrl }}">Delivery routes ›</a></span>
    <div class="ds-rd__grid">
        @foreach ($cards as $c)
            <button type="button" wire:click="pick({{ $c['id'] }})" @class(['ds-rd__card', 'is-off' => ! $c['day']])>
                <span class="ds-rd__name"><i style="background: {{ $c['color'] }}"></i><b>{{ $c['name'] }}</b></span>
                <small>{{ $c['day'] || $c['trips'] ? $c['trips'].' '.($c['trips'] === 1 ? 'trip' : 'trips').' · '.$c['boxes'].' '.($c['boxes'] === 1 ? 'box' : 'boxes') : 'No trips today' }}</small>
                <span class="ds-rd__bar"><i style="width: {{ $c['pct'] }}%; background: {{ $c['color'] }}"></i></span>
                @if (! $c['day'] && ! $c['trips'])
                    <small class="ds-rd__muted">{{ $c['days'] }} · {{ $c['wait'] }} waiting</small>
                @elseif ($c['wait'])
                    <small class="ds-rd__warn">⚠️ {{ $c['wait'] }} {{ $c['wait'] === 1 ? 'box has' : 'boxes have' }} no trip yet</small>
                @else
                    <small class="ds-rd__ok">✓ every box has a trip</small>
                @endif
            </button>
        @endforeach
    </div>
    @if ($none)<small class="ds-rd__muted">{{ $none }} {{ $none === 1 ? 'box has' : 'boxes have' }} no route · <a href="{{ $routesUrl }}">give them a route ›</a></small>@endif
</section>
</x-filament-widgets::widget>
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- tests/Feature/RoutesPart55Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RoutesPart55Test.php' <<'DISPATCH_FILE_END_12'
<?php

use App\Filament\Resources\Warehouses\Pages\ListWarehouses;
use App\Filament\Shared\Widgets\RoutesToday;
use App\Filament\Tables\TripList;
use App\Filament\Warehouse\Pages\Hubroute;
use App\Filament\Warehouse\Pages\Routes as RoutesPage;
use App\Filament\Warehouse\Resources\Deliverylogs\Pages\CreateDeliverylog;
use App\Filament\Warehouse\Resources\Deliverylogs\Pages\ListDeliverylogs;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\WarehouseRoute;
use App\Models\Warehouses\WarehouseRoutePlace;
use App\Support\Dev\SetupGuide;
use App\Support\Warehouses\Coverage;
use App\Support\Warehouses\Routes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true]);
    Truck::query()->update(['is_assigned' => false, 'is_active' => true]);
    $this->truck = Truck::where('logistichub_id', $this->user->logistichub_id)->firstOrFail();
    $base = Invoice::firstOrFail();
    $this->box = function (string $prov, string $city, string $no) use ($base) {
        $i = $base->replicate();
        $i->forceFill(['invoice' => $no, 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true, 'is_assigned' => false,
            'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'set_key' => null])->save();

        return $i->fresh();
    };
    $this->south = Routes::save($this->wh->id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => ['mon', 'wed', 'fri'], 'truck_id' => $this->truck->id], $this->user);
    $this->cav = Routes::save($this->wh->id, null, ['name' => 'Cavite', 'color' => '#f59e0b', 'days' => [], 'truck_id' => null], $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Parañaque', true, $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Las Piñas', true, $this->user);
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, true, $this->user);
    ($this->box)('Metro Manila', 'Parañaque City', 'R-1001');
    ($this->box)('NCR', 'Las Pinas', 'R-1002');
    ($this->box)('Cavite', 'Bacoor', 'R-1003');
    ($this->box)('Cavite', 'Imus', 'R-1004');
    ($this->box)('Batangas', 'Lipa', 'R-1005');
    Routes::forget();
});

it('finds the route of a place: a city route wins, one route per city, and the waiting boxes by route', function () {
    $wh = $this->wh->id;
    expect(Routes::routeIdFor($wh, 'NCR', 'Paranaque'))->toBe($this->south->id)
        ->and(Routes::routeIdFor($wh, 'Province of Cavite', 'Dasmariñas City'))->toBe($this->cav->id)
        ->and(Routes::routeIdFor($wh, 'Batangas', 'Lipa'))->toBeNull();

    // a city of Cavite moved to MM-South wins over the whole-province route
    Routes::setPlace($wh, $this->south->id, 'Cavite', 'Bacoor', true, $this->user);
    expect(Routes::routeIdFor($wh, 'Cavite', 'Bacoor'))->toBe($this->south->id)
        ->and(Routes::routeIdFor($wh, 'Cavite', 'Imus'))->toBe($this->cav->id);
    // putting a city on another route moves it (never two routes)
    Routes::setPlace($wh, $this->cav->id, 'Cavite', 'Bacoor', true, $this->user);
    expect(WarehouseRoutePlace::where('city_key', 'bacoor')->count())->toBe(1)
        ->and(Routes::routeIdFor($wh, 'Cavite', 'Bacoor'))->toBe($this->cav->id);

    $waiting = Routes::waiting($wh, $this->user->logistichub_id);
    expect($waiting[$this->south->id])->toBe(2)->and($waiting[$this->cav->id])->toBe(2)->and($waiting[0])->toBe(1)
        ->and(Routes::lone($wh)->first()['city'])->toBe('Lipa')
        ->and(Routes::isDay($this->cav->fresh()))->toBeTrue()
        ->and(Routes::daysText($this->south->fresh()))->toBe('Mon · Wed · Fri')
        ->and(Routes::daysText($this->cav->fresh()))->toBe('Every day');
});

it('lets the warehouse make, fill and remove a route on the Delivery routes page', function () {
    Livewire::test(RoutesPage::class)->assertSee('Delivery routes')->assertSee('MM-South')->assertSee('Cavite')
        ->assertSee('has boxes but no route')->assertSee('Lipa')
        ->call('newRoute')->assertSet('name', 'New route 3')->set('name', 'Batangas')->call('toggleDay', 'tue')->call('save')->assertHasNoErrors()
        ->call('addLone', 'Batangas', 'Lipa')
        ->set('newProv', 'Batangas')->set('newCity', 'Tanauan')->call('addPlace')->assertHasNoErrors();
    Routes::forget();
    $bat = Routes::of($this->wh->id)->firstWhere('name', 'Batangas');
    expect($bat)->not->toBeNull()->and($bat->places->pluck('city')->sort()->values()->all())->toBe(['Lipa', 'Tanauan'])
        ->and(Routes::routeIdFor($this->wh->id, 'Batangas', 'Lipa'))->toBe($bat->id);

    Livewire::test(RoutesPage::class)->call('pick', $bat->id)->call('toggleCity', 'Batangas', 'Lipa')->call('remove');
    Routes::forget();
    expect(Routes::of($this->wh->id)->pluck('name')->all())->not->toContain('Batangas')
        ->and(Routes::routeIdFor($this->wh->id, 'Batangas', 'Lipa'))->toBeNull();
});

it('puts the route under Direct on New trip by hand, picks its truck and saves it on the trip', function () {
    $other = Truck::where('logistichub_id', $this->user->logistichub_id)->where('id', '!=', $this->truck->id)->first();
    $page = Livewire::test(CreateDeliverylog::class)->assertSee('Which route?')->assertSee('MM-South')->assertSee('No route');
    if ($other) {
        $page->call('pickTruck', $other->id);
    }
    $page->call('pickRoute', $this->south->id)->assertSet('truck', $this->truck->id)->assertSee('Default truck of MM-South')
        ->assertSee('🛣️ Route')->call('createTrip', true)->assertHasNoErrors()->assertRedirectContains('ownerRecord=');
    $trip = Deliverylog::latest('id')->firstOrFail();
    expect((int) $trip->route_id)->toBe($this->south->id)->and((int) $trip->truck_id)->toBe($this->truck->id);

    // To a partner hub: no route
    $hub = User::where('email', 'company@example.com')->value('logistichub_id');
    Livewire::test(CreateDeliverylog::class)->call('pickRoute', $this->south->id)->call('pickGo', 'hub')->call('pickHub', $hub)
        ->assertDontSee('Which route?')->call('createTrip', false)->assertHasNoErrors();
    expect(Deliverylog::latest('id')->value('route_id'))->toBeNull();
});

it('has no routes on the Admin New trip page', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $admin->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(App\Filament\Resources\Deliverylogs\Pages\CreateDeliverylog::class)->assertDontSee('Which route?')
        ->call('pickRoute', $this->south->id)->call('createTrip', false)->assertHasNoErrors();
    expect(Deliverylog::latest('id')->value('route_id'))->toBeNull();
});

it('shows only the route boxes on Assign invoices, and every box when the chip is cleared', function () {
    $trip = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual', 'route_id' => $this->cav->id]);
    $mine = Invoice::whereIn('invoice', ['R-1003', 'R-1004'])->get();
    $rest = Invoice::whereIn('invoice', ['R-1001', 'R-1005'])->get();
    Livewire::withQueryParams(['ownerRecord' => $trip->id])->test(Hubroute::class)
        ->assertCanSeeTableRecords($mine)->assertCanNotSeeTableRecords($rest)
        ->removeTableFilter('ruta')->assertCanSeeTableRecords($rest);
    Livewire::withQueryParams([]);
});

it('shows the route on Delivery trips, filters Direct by route, and has the route cards on top', function () {
    $a = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual', 'route_id' => $this->south->id]);
    $b = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual']);
    expect(TripList::goes($a)['to'])->toBe('🛣️ MM-South')->and(TripList::goes($a)['dot'])->toBe('#2fb36b');

    Livewire::test(ListDeliverylogs::class)->assertCanSeeTableRecords([$a, $b])
        ->filterTable('going', ['v' => 'direct', 'r' => (string) $this->south->id])->assertCanSeeTableRecords([$a])->assertCanNotSeeTableRecords([$b])
        ->filterTable('going', ['v' => 'direct', 'r' => 'none'])->assertCanSeeTableRecords([$b])->assertCanNotSeeTableRecords([$a])
        ->call('routeFilter', $this->south->id)->assertCanSeeTableRecords([$a])->assertCanNotSeeTableRecords([$b]);

    Livewire::test(RoutesToday::class)->assertSee('Today by route')->assertSee('MM-South')->assertSee('no trip yet')
        ->call('pick', $this->south->id)->assertDispatched('ds-route-filter');
});

it('no longer calls a province in Warehouse coverage a problem, and sets the default warehouse from the Warehouses list', function () {
    DB::table('hub_areas')->insert(['logistichub_id' => User::where('email', 'company@example.com')->value('logistichub_id'),
        'province' => 'Cebu', 'p_key' => 'cebu', 'c_key' => '', 'b_key' => '', 'created_at' => now(), 'updated_at' => now()]);
    Coverage::add($this->wh->id, 'Cavite', null, $this->user, true);
    $probs = collect(SetupGuide::results(true)['hubareas']['probs'] ?? [])->pluck('t')->join(' | ');
    expect($probs)->not->toContain('Cavite')->and($probs)->toContain('Batangas')->and($probs)->toContain('wala sa Warehouse coverage');

    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $other = Warehouse::create(['name' => 'Tarlac warehouse', 'address' => 'x', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'user_id' => $admin->id]);
    Livewire::test(ListWarehouses::class)->assertTableColumnExists('is_default')
        ->callTableAction('makeDefault', $other)->assertHasNoTableActionErrors();
    expect((bool) $other->fresh()->is_default)->toBeTrue()->and((bool) $this->wh->fresh()->is_default)->toBeFalse()
        ->and(Coverage::defaultId())->toBe($other->id);
});

it('makes a route at once with + New route, and starts empty when there is no route (55a)', function () {
    WarehouseRoute::query()->delete();
    WarehouseRoutePlace::query()->delete();
    Routes::forget();
    Livewire::test(RoutesPage::class)->assertSee('No routes yet')->assertSee('Create route')->assertSet('sel', null)
        ->call('save')->assertHasErrors(['name'])->assertSee('Type a name for the route.')
        ->call('newRoute')->assertSet('name', 'New route 1')->assertDispatched('ds-route-name')->assertSee('Save route')
        ->set('name', 'MM-North')->call('save')->assertHasNoErrors();
    Routes::forget();
    expect(Routes::of($this->wh->id)->pluck('name')->all())->toBe(['MM-North']);
});
DISPATCH_FILE_END_12

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter=RoutesPart55Test || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
