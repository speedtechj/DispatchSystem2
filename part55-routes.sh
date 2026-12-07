#!/usr/bin/env bash
#
# Dispatch System — Part 55: Mga ruta (warehouse routes), route on New trip, Assign invoices and Delivery trips; Setup guide and Warehouses default
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part55-routes.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 20 files"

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
                    ->label('Gawing default')
                    ->icon('heroicon-o-star')
                    ->color('warning')
                    ->visible(fn (Warehouse $record) => Schema::hasColumn('warehouses', 'is_default') && ! $record->is_default)
                    ->requiresConfirmation()
                    ->modalHeading(fn (Warehouse $record) => 'Gawing default ang '.$record->name.'?')
                    ->modalDescription('Dito mapupunta ang bagong container, at ang bawat probinsyang wala sa Warehouse coverage. Isang bodega lang ang default.')
                    ->action(function (Warehouse $record) {
                        Warehouse::query()->update(['is_default' => false]);
                        Warehouse::whereKey($record->id)->update(['is_default' => true]);
                        Coverage::log($record->id, $record->name.' is now the default warehouse', Auth::user());
                        Coverage::forget();
                        Notification::make()->title($record->name.' na ang default na bodega')->success()->send();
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

    /** Part 55: the Warehouse panel picks a route (Mga ruta) under "Direct to customers". */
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
 * Part 55 (board 98b): "🛣️ Ngayong araw ayon sa ruta" on top of the Warehouse's Delivery trips.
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
                    static::routeOptions() ? ToggleButtons::make('r')->label('└ Direct · 🛣️ aling ruta?')->inline()->options(fn () => static::routeOptions())->default('all')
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

        return ['all' => 'Lahat ng Direct'] + Routes::of($user->warehouse_id)->mapWithKeys(fn ($r) => [(string) $r->id => '🛣️ '.$r->name])->all() + ['none' => 'Walang ruta'];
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

    /** Part 55: "Trip MNL12 · 🛣️ MM-Central · 19 box ng ruta" under the title. */
    public function getSubheading(): ?string
    {
        $trip = $this->ownerTripQuery()->find($this->ownerRecord);
        if (! $trip) {
            return null;
        }
        $route = Routes::tripColumn() && $trip->route_id ? Routes::find(Auth::user()?->warehouse_id, (int) $trip->route_id) : null;
        $n = $route ? count(Routes::ids((int) Auth::user()->warehouse_id, Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null, $route->id)) : 0;

        return 'Trip '.$trip->trip_number.($route ? ' · 🛣️ '.$route->name.' · '.$n.' box ng ruta ang naghihintay (pindutin ang ✕ sa 🛣️ para makita ang lahat)' : '');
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
            ->label('🛣️ Ruta')
            ->options(fn () => Routes::of($wh)->pluck('name', 'id')->all() + [0 => 'Walang ruta'])
            ->default(fn () => Routes::tripColumn() && $this->ownerRecord ? $this->ownerTripQuery()->whereKey($this->ownerRecord)->value('route_id') : null)
            ->query(fn (Builder $query, array $data) => ($data['value'] ?? null) === null || $data['value'] === ''
                ? $query
                : $query->whereIn('invoices.id', Routes::ids((int) $wh, $hub, (int) $data['value'])))
            ->indicateUsing(fn (array $data) => ($data['value'] ?? null) === null || $data['value'] === '' ? null
                : '🛣️ '.((int) $data['value'] === 0 ? 'Walang ruta' : (Routes::find($wh, (int) $data['value'])?->name ?? 'Ruta')))];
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
 * Warehouse → Mga ruta (Part 55, board 98 A): the routes of this warehouse. Each route has its cities
 * (or whole provinces), days, default truck and colour. Used by New trip by hand, Assign invoices and
 * Delivery trips. Only the Warehouse panel has routes.
 */
class Routes extends Page
{
    protected string $view = 'filament.warehouse.routes';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedMap;

    protected static ?string $navigationLabel = 'Mga ruta';

    protected static ?string $title = 'Mga ruta';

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
        return 'Mga ruta';
    }

    public function getSubheading(): ?string
    {
        return 'Ang mga lungsod na direktang dine-deliver ng bodega (walang partner hub), hinati sa ruta. Ginagamit sa New trip by hand, Assign invoices at Delivery trips.';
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
        $first ? $this->pick($first->id) : $this->newRoute();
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

    public function newRoute(): void
    {
        $used = RouteList::of($this->wh())->pluck('color')->all();
        $this->isNew = true;
        $this->sel = null;
        $this->name = '';
        $this->color = collect(RouteList::COLORS)->first(fn ($c) => ! in_array($c, $used, true)) ?? RouteList::COLORS[0];
        $this->days = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
        $this->truckId = null;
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
        $this->validate(['name' => 'required|string|max:60', 'truckId' => 'nullable|integer'], ['name.required' => 'Lagyan ng pangalan ang ruta.']);
        if ($this->truckId && ! Truck::whereKey($this->truckId)->where('logistichub_id', $this->hub())->exists()) {
            $this->truckId = null;
        }
        $r = RouteList::save($this->wh(), $this->sel, ['name' => $this->name, 'color' => $this->color, 'days' => $this->days, 'truck_id' => $this->truckId], Auth::user());
        $this->isNew = false;
        $this->sel = $r->id;
        Notification::make()->title('Na-save ang ruta '.$r->name)->success()->send();
    }

    /** Put a city on the selected route, or take it off (a city of another route moves here). */
    public function toggleCity(string $province, string $city): void
    {
        if (! $this->sel) {
            Notification::make()->title('I-save muna ang ruta')->body('Pindutin ang “I-save ang ruta”, saka pumili ng lungsod.')->warning()->send();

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
        $this->validate(['newProv' => 'required|string|max:120', 'newCity' => 'nullable|string|max:120'], ['newProv.required' => 'Ilagay ang probinsya.']);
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
            $first ? $this->pick($first->id) : $this->newRoute();
            Notification::make()->title('Inalis ang ruta')->success()->send();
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
            'whName' => Warehouse::whereKey($wh)->value('name') ?? 'Bodega',
            'dayNames' => RouteList::DAYS, 'colors' => RouteList::COLORS,
            'daysText' => fn ($r) => RouteList::daysText($r),
        ];
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/Pages/CreateDeliverylog.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/Pages/CreateDeliverylog.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Filament\Warehouse\Resources\Deliverylogs\Pages;

use App\Filament\Shared\Trips\NewTripRecord;
use App\Filament\Warehouse\Pages\Hubroute;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;

/** New trip by hand (board 44), with the route under Direct (Part 55, board 98b). */
class CreateDeliverylog extends NewTripRecord
{
    protected static string $resource = DeliverylogResource::class;

    protected static ?string $assignPage = Hubroute::class;

    protected static bool $routes = true;
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/Pages/ListDeliverylogs.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/Pages/ListDeliverylogs.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Filament\Warehouse\Resources\Deliverylogs\Pages;

use App\Filament\Shared\Trips\ListsTrips;
use App\Filament\Shared\Widgets\RoutesToday;
use App\Filament\Shared\Widgets\TripBoard;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;
use Filament\Resources\Pages\ListRecords;
use Livewire\Attributes\On;

class ListDeliverylogs extends ListRecords
{
    use ListsTrips;

    protected static string $resource = DeliverylogResource::class;

    protected function getHeaderWidgets(): array
    {
        return [
            RoutesToday::class,
            TripBoard::make(['kind' => 'delivery', 'resource' => DeliverylogResource::class]),
        ];
    }

    /** Part 55: a route card was clicked: show Direct · that route. */
    #[On('ds-route-filter')]
    public function routeFilter(int $id): void
    {
        $this->tableFilters['going'] = ['v' => 'direct', 'r' => (string) $id];
        $this->resetPage();
    }

    public function getWidgetData(): array
    {
        return ['activeCard' => data_get($this->tableFilters, 'board.value')];
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Models/Warehouses/WarehouseRoute.php
mkdir -p 'app/Models/Warehouses'
cat > 'app/Models/Warehouses/WarehouseRoute.php' <<'DISPATCH_FILE_END_8'
<?php

namespace App\Models\Warehouses;

use App\Models\Truck;
use App\Models\Warehouse;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;

/** A route of a warehouse (Mga ruta, board 98): cities it delivers direct, days, default truck, colour. */
class WarehouseRoute extends Model
{
    protected $guarded = [];

    protected function casts(): array
    {
        return ['days' => 'array', 'is_active' => 'boolean'];
    }

    public function places(): HasMany
    {
        return $this->hasMany(WarehouseRoutePlace::class);
    }

    public function warehouse(): BelongsTo
    {
        return $this->belongsTo(Warehouse::class);
    }

    public function truck(): BelongsTo
    {
        return $this->belongsTo(Truck::class);
    }
}
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- app/Models/Warehouses/WarehouseRoutePlace.php
mkdir -p 'app/Models/Warehouses'
cat > 'app/Models/Warehouses/WarehouseRoutePlace.php' <<'DISPATCH_FILE_END_9'
<?php

namespace App\Models\Warehouses;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;

/** One city (or a whole province when city is empty) of a warehouse route. */
class WarehouseRoutePlace extends Model
{
    protected $guarded = [];

    public function route(): BelongsTo
    {
        return $this->belongsTo(WarehouseRoute::class, 'warehouse_route_id');
    }
}
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- app/Support/Dev/SetupGuide.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/SetupGuide.php' <<'DISPATCH_FILE_END_10'
<?php

namespace App\Support\Dev;

use App\Models\User;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 49 (board 90 v2): looks at the data and says, for each step of the Setup guide,
 * ok (tapos) · miss (kulang: no data yet) · bad (mali: data that will cause trouble) · todo (hindi pa) · opt (optional, not used).
 * Only reads. Kept for 5 minutes; “Tingnan ulit” clears it.
 */
class SetupGuide
{
    public const SEV = ['Mataas' => 3, 'Katamtaman' => 2, 'Mababa' => 1];

    /** @return array<string, array{st: string, probs: list<array{k: string, sev: string, t: string, why: string}>}> */
    public static function results(bool $fresh = false): array
    {
        if ($fresh) {
            Cache::forget('dev.setup');
        }

        return Cache::remember('dev.setup', 300, function () {
            $out = [];
            foreach (array_keys(SetupSteps::ALL) as $key) {
                try {
                    $out[$key] = static::check($key);
                } catch (\Throwable $e) {
                    $out[$key] = ['st' => 'todo', 'probs' => []];
                }
            }

            return $out;
        });
    }

    /** Problems of all steps, worst first. @return Collection<int, array> */
    public static function problems(?string $kind = null): Collection
    {
        return collect(static::results())->flatMap(fn ($r, $key) => collect($r['probs'])->map(fn ($p) => $p + ['step' => $key]))
            ->when($kind, fn ($c) => $c->where('k', $kind))->sortByDesc(fn ($p) => self::SEV[$p['sev']] ?? 0)->values();
    }

    /** Ready for the final refresh (go-live): nothing missing or wrong, and the test run done. */
    public static function readyToGoLive(): bool
    {
        $r = static::results();

        return static::problems()->isEmpty() && ($r['testrun']['st'] ?? '') === 'ok';
    }

    protected static function p(string $k, string $sev, string $t, string $why): array
    {
        return ['k' => $k, 'sev' => $sev, 't' => $t, 'why' => $why];
    }

    protected static function res(array $probs, bool $has, bool $optional = false): array
    {
        $st = collect($probs)->contains('k', 'bad') ? 'bad' : (collect($probs)->contains('k', 'miss') ? 'miss' : ($has ? 'ok' : ($optional ? 'opt' : 'todo')));

        return ['st' => $st, 'probs' => $probs];
    }

    protected static function has(string $t): bool
    {
        return Schema::hasTable($t) && DB::table($t)->exists();
    }

    protected static function setting(string $prefix): bool
    {
        return Schema::hasTable('app_settings') && DB::table('app_settings')->where('key', 'like', $prefix.'%')->whereNotNull('value')->exists();
    }

    /** Users by account code, developers left out. */
    protected static function users(string $code)
    {
        return User::query()->where('is_active', true)->whereHas('panelcategory', fn ($q) => $q->where('code', $code))
            ->when(Schema::hasColumn('users', 'is_developer'), fn ($q) => $q->where(fn ($w) => $w->where('is_developer', false)->orWhereNull('is_developer')));
    }

    protected static function norm(?string $s): string
    {
        return trim(preg_replace('/\s+/', ' ', mb_strtoupper((string) $s)));
    }

    protected static function names(Collection $c, int $n = 3): string
    {
        return $c->take($n)->join(', ').($c->count() > $n ? ' at '.($c->count() - $n).' pa' : '');
    }

    protected static function check(string $key): array
    {
        $hubs = fn () => DB::table('logistichubs')->where('is_active', true)->where('is_company', true)->get(['id', 'hub_name']);

        return match ($key) {
            'company' => (function () {
                $c = Schema::hasTable('companyprofiles') ? DB::table('companyprofiles')->first() : null;
                $probs = $c && blank($c->company_logo) ? [static::p('miss', 'Mababa', 'Walang logo sa Company info', 'Walang logo ang resibo at ang panel.')] : [];

                return static::res($probs, (bool) $c);
            })(),
            'accounts' => (function () {
                $codes = DB::table('panelcategories')->pluck('code')->all();
                $miss = array_diff(['adm', 'whse', 'co', 'drv'], $codes);
                $probs = $miss ? [static::p('bad', 'Mataas', 'Kulang ang account type: '.implode(', ', $miss), 'Walang makakapag-login sa panel na iyon.')] : [];
                if (! DB::table('workpositions')->where('is_crew', true)->exists()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang Job position na crew (Driver o Helper)', 'Walang mapipiling crew sa truck.');
                }

                return static::res($probs, (bool) $codes);
            })(),
            'warehouses' => (function () {
                $n = DB::table('warehouses')->count();
                $probs = $n && ! DB::table('warehouses')->where('is_default', true)->exists() ? [static::p('bad', 'Katamtaman', 'Walang default na bodega', 'Hindi alam ng system kung saan ilalagay ang bagong container.')] : [];

                return static::res($probs, $n > 0);
            })(),
            'hubs' => static::res([], DB::table('logistichubs')->where('is_active', true)->exists()),
            'routeareas' => static::res([], static::has('routeareas')),
            'hubareas' => (function () use ($hubs) {
                if (! Schema::hasTable('hub_areas')) {
                    return static::res([], false);
                }
                $probs = [];
                $areaHubs = DB::table('hub_areas')->distinct()->pluck('logistichub_id')->all();
                $none = $hubs()->whereNotIn('id', $areaHubs)->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang Hub area: '.static::names($none), 'Walang box na mapupunta sa hub na iyon.');
                }
                $covered = DB::table('hub_areas')->pluck('province')->map(fn ($p) => static::norm($p))->filter()->unique()->flip();
                if ($covered->isNotEmpty()) {
                    // Part 55: a province in Warehouse coverage is delivered direct by that warehouse: not a problem
                    $direct = Schema::hasTable('warehouse_coverages')
                        ? DB::table('warehouse_coverages')->whereNull('city_key')->pluck('province_key')->map(fn ($k) => \App\Support\Warehouses\Coverage::key($k))->flip()
                        : collect();
                    $open = DB::table('invoices')->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNotNull('receiver_province')
                        ->selectRaw('receiver_province p, count(*) n')->groupBy('receiver_province')->get()
                        ->filter(fn ($r) => ! $covered->has(static::norm($r->p)) && ! $direct->has(\App\Support\Warehouses\Coverage::key($r->p)))
                        ->groupBy(fn ($r) => \App\Support\Warehouses\Coverage::key($r->p))->map(fn ($g) => (object) ['p' => $g->first()->p, 'n' => $g->sum('n')])
                        ->sortByDesc('n');
                    $default = \App\Support\Warehouses\Coverage::name(\App\Support\Warehouses\Coverage::defaultId()) ?: 'ang default na bodega';
                    foreach ($open->take(3) as $r) {
                        $probs[] = static::p('miss', 'Katamtaman', number_format($r->n).' box sa '.$r->p.': walang Hub area at wala sa Warehouse coverage',
                            'Direktang dine-deliver ng '.$default.'. Kung tama iyon, idagdag sa Warehouse coverage; kung hub ang magde-deliver, idagdag sa Hub areas.');
                    }
                }

                return static::res($probs, DB::table('hub_areas')->exists());
            })(),
            'coverage' => static::res([], static::has('warehouse_coverages')),
            'sections' => (function () {
                if (! Schema::hasTable('wh_sections')) {
                    return static::res([], false);
                }
                $probs = [];
                $secs = DB::table('wh_sections')->where('is_active', true)->get(['warehouse_id', 'code', 'provinces']);
                foreach ($secs->groupBy('warehouse_id') as $list) {
                    $seen = [];
                    foreach ($list as $s) {
                        foreach ((array) json_decode((string) $s->provinces, true) as $p) {
                            $seen[static::norm($p)][] = $s->code;
                        }
                    }
                    foreach ($seen as $p => $codes) {
                        if (count(array_unique($codes)) > 1) {
                            $probs[] = static::p('bad', 'Mataas', 'Section '.implode(' at ', array_unique($codes)).': parehong may '.mb_convert_case($p, MB_CASE_TITLE), 'Hindi alam ng Scan app kung saan ilalagay ang box.');
                        }
                    }
                }
                if ($secs->isNotEmpty()) {
                    $n = DB::table('invoices')->where('is_verified', true)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->whereNull('wh_section_id')->count();
                    if ($n) {
                        $probs[] = static::p('miss', 'Katamtaman', number_format($n).' box sa bodega na walang section', 'Lalabas sa “Hindi nabilang kahit saan” hanggang mabilang ang mga section.');
                    }
                }

                return static::res(array_slice($probs, 0, 5), $secs->isNotEmpty());
            })(),
            'ports' => (function () {
                $sea = Schema::hasColumn('logistichubs', 'by_sea') && DB::table('logistichubs')->where('is_active', true)->where('by_sea', true)->exists();
                $probs = $sea && ! static::has('ports') ? [static::p('miss', 'Katamtaman', 'May hub na by sea pero walang Port', 'Hindi makakagawa ng Sea shipment.')] : [];

                return static::res($probs, static::has('ports'), ! $sea);
            })(),
            'consolidators' => static::res([], DB::table('consolidators')->exists()),
            'boxes' => (function () {
                // Missing box, Left behind, Unmanifested box are made by the system when needed; Damaged is the one people need
                $issues = DB::table('boxissues')->pluck('issue_type');
                $probs = $issues->isNotEmpty() && ! $issues->contains(fn ($t) => str_contains(mb_strtolower((string) $t), 'damag')) ? [static::p('miss', 'Mababa', 'Walang Box issue type na Damaged', 'Ito ang gamit ng Driver app at ng photo check para sa sirang box.')] : [];

                return static::res($probs, static::has('box_sizes') || $issues->isNotEmpty());
            })(),
            'photos' => (function () {
                $set = Schema::hasTable('storage_buckets') && \App\Models\Photos\StorageBucket::query()->get()->contains(fn ($b) => $b->isSet());
                $photos = static::has('box_photos') || static::has('delivery_signatures');

                return static::res($set ? [] : ($photos ? [static::p('miss', 'Mataas', 'Walang Photo storage (R2)', 'Nasa server ang photos; mapupuno ang disk.')] : []), $set);
            })(),
            'users' => (function () {
                $probs = [];
                if (! static::users('whse')->exists()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang user ng bodega (whse)', 'Walang makakapag-unload sa Scan app.');
                }

                return static::res($probs, static::users('adm')->exists());
            })(),
            'drivers' => (function () {
                $bad = static::users('drv')->whereHas('workposition', fn ($q) => $q->where('is_crew', false))->pluck('first_name');
                $probs = $bad->isNotEmpty() ? [static::p('bad', 'Katamtaman', static::names($bad).' (drv): hindi crew ang posisyon', 'Hindi sila mapipili bilang crew ng truck.')] : [];

                return static::res($probs, static::users('drv')->exists());
            })(),
            'trucks' => (function () {
                $crewed = DB::table('truckcrews')->distinct()->pluck('truck_id');
                $bare = DB::table('trucks')->where('is_active', true)->whereNotIn('id', $crewed)->pluck('plate_no');
                $probs = $bare->isNotEmpty() ? [static::p('bad', 'Katamtaman', 'Truck na walang crew: '.static::names($bare), 'Walang makakakita ng trip ng truck na ito sa Driver app.')] : [];

                return static::res($probs, DB::table('trucks')->where('is_active', true)->exists());
            })(),
            'rules' => (function () {
                $probs = [];
                if (! static::has('ai_aging_limits')) {
                    $probs[] = static::p('miss', 'Mababa', 'Default pa ang Aging limits', 'Baka hindi tugma sa bilis ng inyong delivery; tingnan sa Aging limits.');
                }

                return static::res($probs, static::setting('rules.') || static::has('ai_aging_limits'));
            })(),
            'fuel' => static::res([], static::setting('fuel.') || static::setting('track.')),
            'hubusers' => (function () use ($hubs) {
                $company = $hubs()->pluck('id');
                $wrong = static::users('co')->whereNotIn('logistichub_id', $company)->pluck('first_name');
                $probs = $wrong->isNotEmpty() ? [static::p('bad', 'Mataas', static::names($wrong).' (co): naka-hub na hindi partner', 'Makikita nila ang box ng ibang hub. Ilagay ang tamang partner hub.')] : [];
                $none = $hubs()->reject(fn ($h) => static::users('co')->where('logistichub_id', $h->id)->exists())->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang user ang '.static::names($none), 'Walang tatanggap ng truck sa hub na iyon.');
                }

                return static::res($probs, static::users('co')->exists());
            })(),
            'hubfleet' => (function () use ($hubs) {
                $probs = [];
                $none = $hubs()->reject(fn ($h) => DB::table('trucks')->where('is_active', true)->where('logistichub_id', $h->id)->exists())->pluck('hub_name');
                if ($none->isNotEmpty()) {
                    $probs[] = static::p('miss', 'Katamtaman', 'Walang truck ang '.static::names($none), 'Hindi makakagawa ng sariling trip ang hub.');
                }

                return static::res($probs, $hubs()->isNotEmpty() && $none->count() < $hubs()->count());
            })(),
            'myarea' => (function () {
                $open = Schema::hasTable('hub_area_requests') ? DB::table('hub_area_requests')->where('status', 'pending')->count() : 0;
                $probs = $open ? [static::p('miss', 'Mababa', $open.' bukas na request sa Hub areas', 'May hub na humihingi ng pagbabago sa lugar nila.')] : [];

                return static::res($probs, static::has('hub_areas'));
            })(),
            'phones' => (function () {
                $people = static::users('drv')->pluck('first_name', 'id');
                $seen = \App\Support\People\People::lastActive($people->keys()->all());
                $never = $people->reject(fn ($n, $id) => isset($seen[$id]));
                $probs = $seen && $never->isNotEmpty() ? [static::p('miss', 'Katamtaman', $never->count().' driver: hindi pa nakaka-login', 'Hindi pa naka-install o hindi pa nasubukan ang Driver app.')] : [];

                return static::res($probs, (bool) $seen);
            })(),
            'hubcounts' => static::res([], Schema::hasColumn('logistichubs', 'count_mode') && DB::table('logistichubs')->where('count_mode', '!=', 'off')->exists(), true),
            'sms' => static::res([], static::setting('sms.key'), true),
            'ai' => static::res([], Schema::hasTable('ai_settings') && \App\Models\Ai\AiSetting::current()->hasKey(), true),
            'print' => static::res([], static::setting('print.') || static::has('brand_assets')),
            'connections' => static::res([], Schema::hasTable('connector_links') && DB::table('connector_links')->whereNotNull('paired_at')->exists()),
            'testrun' => static::res([], Schema::hasTable('delivery_signatures') && DB::table('delivery_signatures')->whereNotNull('signed_at')->exists()),
            default => ['st' => 'todo', 'probs' => []],
        };
    }
}
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- app/Support/Dev/SetupSteps.php
mkdir -p 'app/Support/Dev'
cat > 'app/Support/Dev/SetupSteps.php' <<'DISPATCH_FILE_END_11'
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
            ['New warehouse: pangalan, address, lungsod.', 'Sa listahan ng Warehouses: pindutin ang “Gawing default” sa pangunahing bodega (o sa Warehouse coverage › Make this the default warehouse).'],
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
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- app/Support/Navigation/Menu.php
mkdir -p 'app/Support/Navigation'
cat > 'app/Support/Navigation/Menu.php' <<'DISPATCH_FILE_END_12'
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
            'Pages\\Routes' => ['Trips', 'Mga ruta', 0],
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
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- app/Support/Warehouses/Routes.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Routes.php' <<'DISPATCH_FILE_END_13'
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
 * Mga ruta (Part 55, board 98): the routes of a warehouse. A route is a list of cities (or whole provinces)
 * that the warehouse delivers direct (no partner hub). A city belongs to one route of a warehouse; a city
 * route wins over a whole-province route. Only the Warehouse panel uses routes.
 */
class Routes
{
    public const DAYS = ['mon' => 'Lun', 'tue' => 'Mar', 'wed' => 'Miy', 'thu' => 'Huw', 'fri' => 'Biy', 'sat' => 'Sab', 'sun' => 'Lin'];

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
     * Provinces and their cities for the Mga ruta page: from the waiting boxes and the routes' own places.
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
        $name = Str::limit(Str::squish((string) ($data['name'] ?? '')), 60, '') ?: 'Bagong ruta';
        $days = array_values(array_intersect(array_keys(static::DAYS), (array) ($data['days'] ?? [])));
        $color = in_array($data['color'] ?? null, static::COLORS, true) ? $data['color'] : static::COLORS[0];
        $route = $routeId ? WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId) : new WarehouseRoute(['warehouse_id' => $warehouseId,
            'sort' => (int) WarehouseRoute::where('warehouse_id', $warehouseId)->max('sort') + 1, 'user_id' => $by?->id]);
        $route->fill(['name' => $name, 'color' => $color, 'days' => $days, 'truck_id' => ($data['truck_id'] ?? null) ?: null, 'is_active' => true])->save();
        Coverage::log($warehouseId, Coverage::name($warehouseId).' · ruta '.$name.($routeId ? ' changed' : ' added'), $by);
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
        Coverage::log($warehouseId, 'Ruta '.$route->name.': '.($on ? '+ ' : '− ').($ck ? Str::title((string) $city).', ' : '').Str::title($province), $by);
        static::forget();
    }

    public static function remove(int $warehouseId, int $routeId, ?User $by): void
    {
        $route = WarehouseRoute::where('warehouse_id', $warehouseId)->findOrFail($routeId);
        WarehouseRoutePlace::where('warehouse_route_id', $route->id)->delete();
        $route->update(['is_active' => false]);
        Coverage::log($warehouseId, 'Ruta '.$route->name.' removed', $by);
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

        return $days === [] ? 'Araw-araw' : collect(static::DAYS)->only($days)->values()->join(' · ');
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
DISPATCH_FILE_END_13

# ---------------------------------------------------------------- database/migrations/2026_12_09_000064_create_warehouse_routes_part55.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_09_000064_create_warehouse_routes_part55.php' <<'DISPATCH_FILE_END_14'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 55 (board 98): routes of a warehouse (Mga ruta). A route is a list of cities (or whole provinces)
 * that the warehouse delivers direct, with its days, default truck and colour. A trip may carry its route.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('warehouse_routes')) {
            Schema::create('warehouse_routes', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('warehouse_id')->index();
                $t->string('name', 60);
                $t->string('color', 9)->default('#2fb36b');
                $t->json('days')->nullable();
                $t->unsignedBigInteger('truck_id')->nullable();
                $t->unsignedInteger('sort')->default(0);
                $t->boolean('is_active')->default(true);
                $t->unsignedBigInteger('user_id')->nullable();
                $t->timestamps();
            });
        }
        if (! Schema::hasTable('warehouse_route_places')) {
            Schema::create('warehouse_route_places', function (Blueprint $t) {
                $t->id();
                $t->unsignedBigInteger('warehouse_route_id')->index();
                $t->unsignedBigInteger('warehouse_id')->index();
                $t->string('province', 120);
                $t->string('province_key', 120);
                $t->string('city', 120)->nullable();
                $t->string('city_key', 120)->nullable();
                $t->timestamps();
                $t->index(['warehouse_id', 'province_key', 'city_key'], 'wrp_place');
            });
        }
        if (Schema::hasTable('deliverylogs') && ! Schema::hasColumn('deliverylogs', 'route_id')) {
            Schema::table('deliverylogs', fn (Blueprint $t) => $t->unsignedBigInteger('route_id')->nullable()->index());
        }
    }

    public function down(): void
    {
        if (Schema::hasColumn('deliverylogs', 'route_id')) {
            Schema::table('deliverylogs', fn (Blueprint $t) => $t->dropColumn('route_id'));
        }
        Schema::dropIfExists('warehouse_route_places');
        Schema::dropIfExists('warehouse_routes');
    }
};
DISPATCH_FILE_END_14

# ---------------------------------------------------------------- resources/css/filament/admin/theme.css
mkdir -p 'resources/css/filament/admin'
cat > 'resources/css/filament/admin/theme.css' <<'DISPATCH_FILE_END_15'
@import '../../../../vendor/filament/filament/resources/css/theme.css';

/* The Archivo font comes with the app (no internet needed): pages open fast even on a slow connection. */
@import '@fontsource/archivo/latin-400.css';
@import '@fontsource/archivo/latin-500.css';
@import '@fontsource/archivo/latin-600.css';
@import '@fontsource/archivo/latin-700.css';
@import '@fontsource/archivo/latin-800.css';
@import '@fontsource/archivo/latin-900.css';

@source '../../../../app/Filament/**/*';
@source '../../../../resources/views/filament/**/*';
@source '../../../../resources/views/components/**/*';

/*
 * Dispatch theme — "manifest & signal".
 * Harbour navy for the frame, signal yellow for action, colour only where it
 * carries meaning (scan outcomes, progress). Shared by all four panels.
 */
:root {
    --ds-navy: #0e2433;
    --ds-navy-2: #16334a;
    --ds-navy-3: #24465f;
    --ds-signal: #f6be00;
    --ds-steel: #5b6b78;
    --ds-deck: #f3f5f7;
    --ds-ok: #17895e;
    --ds-warn: #e08a00;
    --ds-bad: #cf3b3b;
    --ds-radius-lg: 0.875rem;
    --ds-radius: 0.625rem;
}

body {
    font-feature-settings: 'tnum' 1, 'ss01' 1;
}

/* ------------------------------------------------------------------ frame */

.fi-body {
    background: var(--ds-deck);
}

.dark .fi-body {
    background: #0a1a26;
}

.fi-sidebar {
    background: var(--ds-navy);
    border-inline-end: 0;
}

.fi-sidebar-header {
    background: var(--ds-navy);
    box-shadow: none;
    border-bottom: 1px solid rgb(255 255 255 / 0.06);
}

.fi-sidebar .fi-sidebar-group-label,
.fi-sidebar .fi-sidebar-group-btn {
    color: rgb(255 255 255 / 0.5);
}

.fi-sidebar .fi-sidebar-item-btn {
    color: rgb(255 255 255 / 0.78);
    border-radius: var(--ds-radius);
}

.fi-sidebar .fi-sidebar-item-icon {
    color: rgb(255 255 255 / 0.45);
}

.fi-sidebar .fi-sidebar-item-label {
    color: inherit;
}

.fi-sidebar .fi-sidebar-item-btn:hover,
.fi-sidebar .fi-sidebar-item-btn:focus-visible {
    background: var(--ds-navy-2);
    color: #fff;
}

/* Active item: a signal-yellow tab on the left edge, like a door stripe. */
.fi-sidebar .fi-sidebar-item.fi-active > .fi-sidebar-item-btn {
    background: var(--ds-navy-3);
    color: #fff;
    box-shadow: inset 3px 0 0 var(--ds-signal);
}

.fi-sidebar .fi-sidebar-item.fi-active .fi-sidebar-item-icon {
    color: var(--ds-signal);
}

.fi-sidebar .fi-sidebar-item-grouped-border-part {
    background: rgb(255 255 255 / 0.18);
}

.fi-sidebar-footer,
.ds-sidebar-footer {
    color: rgb(255 255 255 / 0.4);
    font-size: 0.75rem;
    padding: 0.75rem 1.25rem 1rem;
}

.fi-topbar > nav,
.fi-topbar {
    background: rgb(255 255 255 / 0.92);
    backdrop-filter: blur(8px);
    box-shadow: 0 1px 0 rgb(14 36 51 / 0.08);
}

.dark .fi-topbar > nav,
.dark .fi-topbar {
    background: rgb(14 36 51 / 0.92);
}

/* Brand mark */
.ds-brand {
    display: inline-flex;
    align-items: center;
    gap: 0.625rem;
    line-height: 1;
}

.ds-brand__mark {
    width: 2.1rem;
    height: 2.1rem;
    flex: none;
}

.ds-brand__text {
    display: flex;
    flex-direction: column;
    gap: 0.2rem;
}

.ds-brand__name {
    font-weight: 800;
    font-size: 1.05rem;
    letter-spacing: -0.01em;
    color: var(--ds-navy);
}

.ds-brand__area {
    font-size: 0.72rem;
    font-weight: 600;
    color: var(--ds-steel);
}

.fi-sidebar .ds-brand__name,
.dark .ds-brand__name {
    color: #fff;
}

.fi-sidebar .ds-brand__area,
.dark .ds-brand__area {
    color: var(--ds-signal);
}

.fi-sidebar .ds-brand__mark rect:first-child {
    fill: #23435b;
}

/* ---------------------------------------------------------------- content */

.fi-header-heading {
    letter-spacing: -0.02em;
    font-weight: 800;
}

.fi-section,
.fi-ta-ctn,
.fi-wi-stats-overview-stat {
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06);
}

.fi-ta-header-cell {
    font-weight: 600;
    color: var(--ds-steel);
}

.fi-wi-stats-overview-stat {
    position: relative;
    overflow: hidden;
}

.fi-wi-stats-overview-stat-value {
    font-weight: 800;
    letter-spacing: -0.02em;
}

/* --------------------------------------------------------------- sign-in */

.fi-simple-layout {
    background:
        repeating-linear-gradient(90deg, transparent 0 46px, rgb(255 255 255 / 0.035) 46px 48px),
        var(--ds-navy);
}

.fi-simple-main {
    border-radius: 1.25rem;
    box-shadow: 0 30px 60px -20px rgb(0 0 0 / 0.45);
    border-top: 6px solid var(--ds-signal);
}

/* ------------------------------------------------------------ scan station */

.ds-station {
    display: grid;
    gap: 1.25rem;
    align-items: start;
}

@media (min-width: 1100px) {
    .ds-station {
        grid-template-columns: minmax(22rem, 2fr) 3fr;
    }
}

.ds-station__panel,
.ds-station__result {
    display: flex;
    flex-direction: column;
    gap: 1.25rem;
}

.ds-station__panel {
    background: #fff;
    border-radius: var(--ds-radius-lg);
    padding: 1.25rem;
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05);
}

.dark .ds-station__panel {
    background: rgb(255 255 255 / 0.04);
    box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08);
}

.ds-station__title {
    display: flex;
    gap: 0.875rem;
    align-items: center;
}

.ds-station__title h2 {
    font-size: 1.125rem;
    font-weight: 750;
    color: var(--ds-navy);
}

.dark .ds-station__title h2 {
    color: #fff;
}

.ds-station__title p {
    font-size: 0.875rem;
    color: var(--ds-steel);
    max-width: 38ch;
}

.ds-station__badge {
    display: grid;
    place-items: center;
    width: 2.75rem;
    height: 2.75rem;
    border-radius: 0.75rem;
    background: var(--ds-navy);
    color: var(--ds-signal);
    flex: none;
}

/* Progress */
.ds-progress__head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: 1rem;
    margin-bottom: 0.5rem;
    font-size: 0.875rem;
}

.ds-progress__label {
    color: var(--ds-steel);
    font-weight: 600;
}

.ds-progress__count strong {
    font-size: 1.5rem;
    font-weight: 800;
    color: var(--ds-navy);
}

.dark .ds-progress__count strong {
    color: #fff;
}

.ds-progress__pct {
    margin-inline-start: 0.5rem;
    color: var(--ds-steel);
}

.ds-progress__track {
    height: 0.75rem;
    border-radius: 999px;
    background: rgb(14 36 51 / 0.08);
    overflow: hidden;
}

.dark .ds-progress__track {
    background: rgb(255 255 255 / 0.1);
}

.ds-progress__bar {
    height: 100%;
    border-radius: inherit;
    background: var(--ds-signal);
    transition: width 0.35s ease;
}

.ds-progress.is-done .ds-progress__bar {
    background: var(--ds-ok);
}

.ds-progress__done {
    display: flex;
    align-items: center;
    gap: 0.4rem;
    margin-top: 0.625rem;
    color: var(--ds-ok);
    font-weight: 600;
    font-size: 0.875rem;
}

/* Result card — the invoice number painted large, like on a container door. */
.ds-result {
    --ds-tone: var(--ds-ok);
    background: #fff;
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05);
    border-inline-start: 0.6rem solid var(--ds-tone);
    padding: 1.25rem 1.5rem 1.5rem;
}

.dark .ds-result {
    background: rgb(255 255 255 / 0.04);
}

.ds-result--warning {
    --ds-tone: var(--ds-warn);
}

.ds-result--danger {
    --ds-tone: var(--ds-bad);
}

.ds-result__head {
    display: flex;
    align-items: center;
    gap: 1rem;
}

.ds-result__icon {
    color: var(--ds-tone);
    flex: none;
}

.ds-result__eyebrow {
    font-size: 0.875rem;
    font-weight: 600;
    color: var(--ds-tone);
}

.ds-result__invoice {
    font-size: clamp(2.25rem, 5vw, 3.5rem);
    line-height: 1;
    font-weight: 900;
    letter-spacing: 0.01em;
    color: var(--ds-navy);
    word-break: break-all;
}

.dark .ds-result__invoice {
    color: #fff;
}

.ds-result__message {
    font-size: 1.25rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-result__message {
    color: #fff;
}

.ds-result__chip {
    margin-inline-start: auto;
    align-self: flex-start;
    padding: 0.3rem 0.7rem;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-size: 0.8rem;
    font-weight: 700;
    white-space: nowrap;
}

.ds-result__grid {
    display: grid;
    gap: 0.875rem 1.5rem;
    margin-top: 1.25rem;
    padding-top: 1.25rem;
    border-top: 1px dashed rgb(14 36 51 / 0.15);
}

@media (min-width: 640px) {
    .ds-result__grid {
        grid-template-columns: 1fr 1fr;
    }
}

.ds-result__grid dt {
    font-size: 0.78rem;
    color: var(--ds-steel);
}

.ds-result__grid dd {
    font-size: 1rem;
    color: rgb(14 36 51 / 0.9);
}

.dark .ds-result__grid dd {
    color: rgb(255 255 255 / 0.88);
}

.ds-result__strong {
    font-size: 1.2rem !important;
    font-weight: 700;
}

.ds-result__actions {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 1.25rem;
}

.ds-result__actions:empty {
    display: none;
}

/* Household list */
.ds-household {
    background: #fff;
    border-radius: var(--ds-radius-lg);
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    padding: 1rem 1.25rem;
}

.dark .ds-household {
    background: rgb(255 255 255 / 0.04);
}

.ds-household__head {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-household__head {
    color: #fff;
}

.ds-household__sub {
    margin-inline-start: auto;
    font-weight: 500;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-household__list {
    margin-top: 0.75rem;
    display: grid;
    gap: 0.25rem;
}

.ds-household__list li {
    display: grid;
    grid-template-columns: auto 1fr auto auto;
    gap: 0.75rem;
    align-items: center;
    padding: 0.5rem 0.25rem;
    border-top: 1px solid rgb(14 36 51 / 0.06);
    color: var(--ds-steel);
    font-size: 0.9rem;
}

.ds-household__list li.is-done {
    color: var(--ds-ok);
}

.ds-household__invoice {
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-household__invoice {
    color: #fff;
}

/* Empty state */
.ds-empty {
    display: grid;
    justify-items: center;
    text-align: center;
    gap: 0.5rem;
    padding: 3.5rem 1.5rem;
    border-radius: var(--ds-radius-lg);
    border: 2px dashed rgb(14 36 51 / 0.14);
    color: var(--ds-steel);
}

.ds-empty__title {
    font-size: 1.125rem;
    font-weight: 700;
    color: var(--ds-navy);
}

.dark .ds-empty__title {
    color: #fff;
}

.ds-empty__text {
    max-width: 36ch;
    font-size: 0.9rem;
}

/* Trip progress (dashboard table) */
.ds-trip-progress {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    min-width: 12rem;
    padding-inline: 0.75rem;
}

.ds-trip-progress__track {
    position: relative;
    flex: 1;
    height: 0.5rem;
    border-radius: 999px;
    background: rgb(14 36 51 / 0.08);
    overflow: hidden;
}

.ds-trip-progress__track > span {
    position: absolute;
    inset-block: 0;
    left: 0;
    border-radius: inherit;
}

.ds-trip-progress__loaded {
    background: var(--ds-signal);
}

.ds-trip-progress__delivered {
    background: var(--ds-ok);
}

.ds-trip-progress__nums {
    font-size: 0.85rem;
    font-weight: 700;
    white-space: nowrap;
}

.ds-trip-progress__nums span {
    font-weight: 400;
    color: var(--ds-steel);
}

@media (prefers-reduced-motion: reduce) {
    .ds-progress__bar {
        transition: none;
    }
}

/* Larger stat labels on the inventory widget (kept from the original theme). */
.fi-wi-stats-overview-stat-label {
    font-weight: 600;
}

/* The station's result card already shows the last scan (with the right colour). */
.ds-station .bb-scanner__last {
    display: none;
}

/* =================================================================
 * Sign-in pages — one design per panel (Admin, Partner hub,
 * Warehouse, Delivery). Filament's own form is placed inside.
 * ================================================================= */

.ds-auth-main {
    min-height: 100vh;
    min-height: 100dvh;
}

.ds-auth {
    --ds-input-h: 3.25rem;
    min-height: 100vh;
    min-height: 100dvh;
    color: var(--ds-navy);
    font-family: Archivo, ui-sans-serif, system-ui, sans-serif;
}

/* Company name + logo */
.ds-company {
    display: inline-flex;
    align-items: center;
    gap: 0.875rem;
}

.ds-company__logo {
    width: 3.25rem;
    height: 3.25rem;
    border-radius: 0.75rem;
    object-fit: contain;
    background: #fff;
    flex: none;
}

.ds-company__logo--initials {
    display: grid;
    place-items: center;
    background: var(--ds-signal);
    color: var(--ds-navy);
    font-weight: 900;
    font-size: 1.1rem;
}

.ds-company--sm .ds-company__logo {
    width: 2.5rem;
    height: 2.5rem;
    border-radius: 0.6rem;
    font-size: 0.9rem;
}

.ds-company--lg .ds-company__logo {
    width: 3.75rem;
    height: 3.75rem;
}

.ds-company__text {
    display: flex;
    flex-direction: column;
    gap: 0.2rem;
}

.ds-company__name {
    font-size: 1.2rem;
    font-weight: 800;
    letter-spacing: -0.01em;
    line-height: 1.15;
}

.ds-company--lg .ds-company__name {
    font-size: 1.75rem;
}

.ds-company--sm .ds-company__name {
    font-size: 1.05rem;
}

.ds-company__sub {
    font-size: 0.8rem;
    font-weight: 600;
    color: var(--ds-steel);
}

.ds-company--dark {
    color: #fff;
}

.ds-company--dark .ds-company__sub {
    color: #8fa3b3;
}

.ds-company__sub--accent,
.ds-company--dark .ds-company__sub--accent {
    color: var(--ds-signal);
}

/* Shared form styling */
.ds-auth__form {
    width: 100%;
    max-width: 26.5rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

.ds-auth__chip {
    align-self: flex-start;
    font-size: 0.8rem;
    font-weight: 700;
    padding: 0.35rem 0.75rem;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
}

.ds-auth__title {
    margin: 0.5rem 0 0;
    font-size: 2.1rem;
    font-weight: 800;
    letter-spacing: -0.02em;
    line-height: 1.1;
}

.ds-auth__title--xl {
    font-size: clamp(2.2rem, 4vw, 2.75rem);
    letter-spacing: -0.03em;
}

.ds-auth__lead {
    margin: 0 0 1.25rem;
    font-size: 1rem;
    color: var(--ds-steel);
}

.ds-auth__help {
    margin: 1.25rem 0 0;
    font-size: 0.82rem;
    line-height: 1.5;
    color: var(--ds-steel);
    max-width: 26.5rem;
}

.ds-auth .fi-fo-field-label-content {
    font-weight: 600;
    color: var(--ds-navy);
}

.ds-auth .fi-input-wrp {
    min-height: var(--ds-input-h);
    border-radius: 0.65rem;
    align-items: center;
}

.ds-auth .fi-input {
    font-size: 1rem;
}

.ds-auth form .fi-btn {
    min-height: 3.4rem;
    border-radius: 0.65rem;
    font-size: 1.05rem;
    font-weight: 800;
}

.ds-auth--company form .fi-btn,
.ds-auth--warehouse form .fi-btn,
.ds-auth--delivery form .fi-btn {
    background: var(--ds-navy);
    color: #fff;
}

.ds-auth--company form .fi-btn:hover,
.ds-auth--warehouse form .fi-btn:hover,
.ds-auth--delivery form .fi-btn:hover {
    background: var(--ds-navy-3);
}

.ds-auth--company form .fi-btn,
.ds-auth--delivery form .fi-btn {
    border-radius: 999px;
}

/* ---------- Admin: navy story + form */
.ds-auth--admin {
    display: grid;
    background: var(--ds-deck);
}

@media (min-width: 1024px) {
    .ds-auth--admin {
        grid-template-columns: minmax(28rem, 44%) 1fr;
    }
}

.ds-auth-admin__story {
    position: relative;
    overflow: hidden;
    background: var(--ds-navy);
    color: #fff;
    padding: 2.5rem 1.75rem;
    display: flex;
    flex-direction: column;
    gap: 2rem;
}

@media (min-width: 1024px) {
    .ds-auth-admin__story {
        padding: 3.5rem 4rem;
        justify-content: space-between;
    }
}

.ds-auth-admin__pitch {
    position: relative;
    z-index: 1;
    display: flex;
    flex-direction: column;
    gap: 1.5rem;
}

.ds-auth-admin__pitch h1 {
    margin: 0;
    font-size: clamp(2.1rem, 4.2vw, 3.5rem);
    line-height: 1.03;
    font-weight: 800;
    letter-spacing: -0.03em;
    max-width: 14ch;
}

.ds-auth-admin__pitch p {
    margin: 0;
    font-size: 1.05rem;
    line-height: 1.55;
    color: #b7c4cf;
    max-width: 34ch;
}

.ds-auth-admin__foot {
    position: relative;
    z-index: 1;
    padding-top: 1.25rem;
    border-top: 1px solid rgb(255 255 255 / 0.12);
    font-size: 0.9rem;
    color: #8fa3b3;
}

.ds-auth-admin__ribs {
    position: absolute;
    right: -9rem;
    top: 7rem;
    width: 26rem;
    height: 35rem;
    border-radius: 1.75rem;
    background: repeating-linear-gradient(90deg, #12304a 0 34px, var(--ds-navy) 34px 46px);
    opacity: 0.7;
}

@media (max-width: 1023px) {
    .ds-auth-admin__foot,
    .ds-auth-admin__pitch p {
        display: none;
    }

    .ds-auth-admin__ribs {
        display: none;
    }
}

@media (max-width: 1023px) {
    /* On small screens the card already shows the company. */
    .ds-auth-warehouse__brand {
        display: none;
    }
}

.ds-auth__form-side {
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 2.5rem 1.75rem 3rem;
}

/* ---------- Partner hub: form + yellow steps */
.ds-auth--company {
    display: grid;
    background: var(--ds-signal);
}

@media (min-width: 1024px) {
    .ds-auth--company {
        grid-template-columns: minmax(30rem, 42%) 1fr;
    }
}

.ds-auth__form-side--white {
    background: #fff;
    flex-direction: column;
    align-items: stretch;
    justify-content: space-between;
    gap: 2.5rem;
}

@media (min-width: 1024px) {
    .ds-auth__form-side--white {
        padding: 4rem 5.5rem;
    }
}

.ds-auth-company__story {
    padding: 3rem 1.75rem;
    display: flex;
    flex-direction: column;
    justify-content: center;
    gap: 2.5rem;
}

@media (min-width: 1024px) {
    .ds-auth-company__story {
        padding: 4.5rem 5rem;
    }
}

.ds-auth-company__story h1 {
    margin: 0;
    font-size: clamp(2.25rem, 4.5vw, 4rem);
    line-height: 0.98;
    font-weight: 900;
    letter-spacing: -0.035em;
    max-width: 14ch;
}

.ds-auth-company__steps {
    margin: 0;
    padding: 0;
    list-style: none;
    display: flex;
    flex-direction: column;
    max-width: 35rem;
}

.ds-auth-company__steps li {
    position: relative;
    display: grid;
    grid-template-columns: 2.75rem 1fr;
    gap: 1.25rem;
    padding-bottom: 1.6rem;
}

.ds-auth-company__steps li:not(:last-child)::before {
    content: '';
    position: absolute;
    left: calc(1.375rem - 1.5px);
    top: 2.9rem;
    bottom: 0.3rem;
    width: 3px;
    background: rgb(14 36 51 / 0.35);
}

.ds-auth-company__num {
    width: 2.75rem;
    height: 2.75rem;
    border-radius: 999px;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-weight: 800;
    font-size: 1.1rem;
}

.ds-auth-company__steps strong {
    display: block;
    padding-top: 0.45rem;
    font-size: 1.25rem;
    font-weight: 800;
}

.ds-auth-company__steps span:not(.ds-auth-company__num) {
    display: block;
    margin-top: 0.25rem;
    font-size: 0.95rem;
    color: #3b3000;
}

/* ---------- Warehouse: container side + card */
.ds-auth--warehouse {
    position: relative;
    overflow: hidden;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    gap: 2rem;
    padding: 2.5rem 1.25rem;
    background: repeating-linear-gradient(90deg, var(--ds-navy) 0 52px, #12304a 52px 60px, #0b1f2d 60px 64px);
}

.ds-auth-warehouse__stripe {
    position: absolute;
    inset-block: 0;
    left: 0;
    width: 1.125rem;
    background: var(--ds-signal);
}

@media (min-width: 1024px) {
    .ds-auth-warehouse__brand {
        position: absolute;
        left: 4.5rem;
        top: 4rem;
    }
}

.ds-auth-warehouse__card {
    position: relative;
    width: 100%;
    max-width: 30rem;
    background: #fff;
    border-radius: 1.4rem;
    padding: 2.75rem 2rem 2.25rem;
    box-shadow: 0 40px 80px -30px rgb(0 0 0 / 0.6);
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

@media (min-width: 640px) {
    .ds-auth-warehouse__card {
        padding: 2.75rem 3rem 2.5rem;
    }
}

.ds-auth-warehouse__tab {
    position: absolute;
    left: 3rem;
    right: 3rem;
    top: 0;
    height: 6px;
    border-radius: 0 0 6px 6px;
    background: var(--ds-signal);
}

.ds-auth-warehouse__card .ds-auth__title {
    margin-bottom: 0.75rem;
    font-size: 1.6rem;
}

/* ---------- Delivery: phone first */
.ds-auth--delivery {
    display: flex;
    flex-direction: column;
    background: #fff;
    max-width: 34rem;
    margin-inline: auto;
}

@media (min-width: 640px) {
    .ds-auth-main:has(.ds-auth--delivery) {
        background: var(--ds-navy);
        padding: 3rem 1rem;
    }

    .ds-auth--delivery {
        min-height: auto;
        border-radius: 1.5rem;
        overflow: hidden;
        box-shadow: 0 40px 80px -30px rgb(0 0 0 / 0.6);
    }
}

.ds-auth-delivery__top {
    background: var(--ds-signal);
    padding: 2.25rem 1.75rem 2rem;
    display: flex;
    flex-direction: column;
    gap: 1.4rem;
}

.ds-auth-delivery__top .ds-company__sub {
    color: var(--ds-navy);
    font-weight: 700;
}

.ds-auth-delivery__top h1 {
    margin: 0;
    font-size: 2.25rem;
    line-height: 1;
    font-weight: 900;
    letter-spacing: -0.035em;
    max-width: 12ch;
}

.ds-auth-delivery__form {
    flex: 1;
    padding: 1.75rem 1.75rem 2.5rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

.ds-auth-delivery__form .ds-auth__title {
    margin-top: 0;
    font-size: 1.75rem;
}

.ds-auth--delivery {
    --ds-input-h: 3.5rem;
}

.dark .ds-auth--admin .ds-auth__form-side,
.dark .ds-auth__form-side--white,
.dark .ds-auth-warehouse__card,
.dark .ds-auth--delivery {
    color-scheme: light;
}

/* On yellow backgrounds the initials badge flips to navy. */
.ds-auth-delivery__top .ds-company__logo--initials {
    background: var(--ds-navy);
    color: var(--ds-signal);
}

/* Sign-in pages are always light: readable text even if dark mode slips through. */
.ds-auth {
    color-scheme: light;
}

.ds-auth .fi-input-wrp {
    background-color: #fff;
}

.ds-auth .fi-input,
.ds-auth .fi-input-wrp input {
    color: var(--ds-navy);
    -webkit-text-fill-color: var(--ds-navy);
    caret-color: var(--ds-navy);
}

.ds-auth .fi-input::placeholder {
    color: #8b98a3;
    -webkit-text-fill-color: #8b98a3;
}

/* Safari / Chrome autofill keeps a readable white box. */
.ds-auth input:-webkit-autofill {
    -webkit-box-shadow: 0 0 0 1000px #fff inset;
    -webkit-text-fill-color: var(--ds-navy);
}

/* Uploaded company logo in the panel header. */
.ds-brand__mark--image {
    object-fit: contain;
    border-radius: 0.5rem;
    background: #fff;
}

.ds-brand__name {
    max-width: 11rem;
    overflow: hidden;
    text-overflow: ellipsis;
    white-space: nowrap;
}

/* Delivery attempts history (dispatcher view). */
.ds-attempts {
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

.ds-attempts__item {
    padding: 0.875rem 1rem;
    border-radius: var(--ds-radius);
    background: rgb(14 36 51 / 0.04);
}

.dark .ds-attempts__item {
    background: rgb(255 255 255 / 0.05);
}

.ds-attempts__head {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    justify-content: space-between;
    gap: 0.5rem;
}

.ds-attempts__when,
.ds-attempts__who {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-attempts__who {
    margin-top: 0.4rem;
}

.ds-attempts__note {
    margin-top: 0.4rem;
    font-size: 0.95rem;
}

.ds-attempts__photos {
    display: flex;
    flex-wrap: wrap;
    gap: 0.5rem;
    margin-top: 0.6rem;
}

.ds-attempts__photos img {
    width: 6rem;
    height: 6rem;
    object-fit: cover;
    border-radius: 0.5rem;
}

/* =================================================================
 * Driver dashboard (Delivery panel) — phone first.
 * ================================================================= */
.ds-driver {
    display: flex;
    flex-direction: column;
    gap: 1.25rem;
    max-width: 40rem;
    color: var(--ds-navy);
}

.dark .ds-driver {
    color: #fff;
}

.ds-driver h2 {
    margin: 0;
    font-size: 1.15rem;
    font-weight: 800;
    display: flex;
    align-items: center;
    gap: 0.5rem;
}

.ds-driver__muted {
    display: block;
    font-size: 0.78rem;
    color: #8fa3b3;
}

.ds-driver__soft {
    display: block;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

/* Trip card */
.ds-driver__trip {
    background: var(--ds-navy);
    color: #fff;
    border-radius: 1.1rem;
    padding: 1.25rem;
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-driver__trip .ds-driver__soft {
    color: #b7c4cf;
}

.ds-driver__trip-head {
    display: flex;
    justify-content: space-between;
    align-items: flex-start;
    gap: 0.75rem;
}

.ds-driver__trip-no {
    display: block;
    font-size: 1.9rem;
    font-weight: 900;
    letter-spacing: 0.01em;
    line-height: 1.1;
}

.ds-driver__pill {
    padding: 0.35rem 0.8rem;
    border-radius: 999px;
    background: var(--ds-signal);
    color: var(--ds-navy);
    font-size: 0.8rem;
    font-weight: 800;
    white-space: nowrap;
}

.ds-driver__trip-grid {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 0.75rem;
    font-size: 0.9rem;
}

.ds-driver__trip-grid strong {
    display: block;
    font-weight: 700;
}

.ds-driver__progress-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    margin-bottom: 0.5rem;
    color: #b7c4cf;
}

.ds-driver__progress-head strong {
    font-size: 1.75rem;
    font-weight: 900;
    color: #fff;
}

.ds-driver__left {
    font-weight: 700;
    color: var(--ds-signal);
}

.ds-driver__bar {
    height: 0.75rem;
    border-radius: 999px;
    background: rgb(255 255 255 / 0.12);
    overflow: hidden;
}

.ds-driver__bar > span {
    display: block;
    height: 100%;
    border-radius: inherit;
    background: var(--ds-signal);
}

.ds-driver__warn {
    margin-top: 0.6rem;
    font-size: 0.85rem;
    color: #ffd7d7;
}

/* All delivered */
.ds-driver__trip--done {
    background: var(--ds-ok);
}

.ds-driver__trip--done .ds-driver__bar {
    background: rgb(255 255 255 / 0.25);
}

.ds-driver__trip--done .ds-driver__bar > span {
    background: #fff;
}

.ds-driver__done-title {
    font-size: 1.8rem;
    font-weight: 900;
    line-height: 1.05;
}

.ds-driver__done-sub {
    color: #d4f0e4;
}

.ds-driver__card {
    background: #fff;
    border-radius: 1rem;
    padding: 1.1rem;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
}

.dark .ds-driver__card {
    background: rgb(255 255 255 / 0.05);
}

/* Big buttons */
.ds-driver__actions {
    display: grid;
    grid-template-columns: repeat(2, minmax(0, 1fr));
    gap: 0.75rem;
}

.ds-driver__action {
    min-height: 4rem;
    border-radius: 0.9rem;
    display: flex;
    align-items: center;
    justify-content: center;
    gap: 0.6rem;
    font-weight: 800;
    font-size: 1rem;
    background: #fff;
    color: var(--ds-navy);
    box-shadow: inset 0 0 0 1.5px #d5dde3;
}

.ds-driver__action--primary {
    background: var(--ds-signal);
    box-shadow: none;
}

.ds-driver__action:focus-visible {
    outline: 3px solid var(--ds-navy);
    outline-offset: 2px;
}

/* Sections */
.ds-driver__section {
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
}

.ds-driver__section-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
    gap: 1rem;
}

.ds-driver__count {
    font-size: 0.8rem;
    padding: 0.1rem 0.55rem;
    border-radius: 999px;
    background: var(--ds-signal);
    color: var(--ds-navy);
}

/* Stop card */
.ds-stop {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.85rem 0.9rem;
    border-radius: 0.9rem;
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-stop {
    background: rgb(255 255 255 / 0.05);
}

.ds-stop--priority {
    background: #fff8db;
    box-shadow: inset 0 0 0 1.5px var(--ds-signal);
}

.ds-stop--problem {
    box-shadow: inset 0 0 0 1.5px #f2c4c4;
}

.ds-stop--soft {
    background: var(--ds-deck);
    box-shadow: none;
}

.dark .ds-stop--priority,
.dark .ds-stop--soft {
    background: rgb(255 255 255 / 0.06);
}

.ds-stop__text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 0.15rem;
}

.ds-stop__label {
    font-size: 0.8rem;
    font-weight: 700;
    color: #b02e2e;
}

.ds-stop__invoice {
    font-weight: 900;
    font-size: 1.02rem;
    word-break: break-word;
}

.ds-stop__name {
    font-weight: 700;
}

.ds-stop__address,
.ds-stop__remark {
    font-size: 0.88rem;
    color: #4a5865;
}

.dark .ds-stop__address,
.dark .ds-stop__remark {
    color: #b7c4cf;
}

.ds-stop__count {
    font-size: 0.82rem;
    font-weight: 700;
    color: #2f6f9f;
}

.ds-stop__call {
    width: 3rem;
    height: 3rem;
    flex: none;
    border-radius: 999px;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: #fff;
}

/* Areas */
.ds-driver__areas {
    background: #fff;
    border-radius: 1rem;
    overflow: hidden;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-driver__areas {
    background: rgb(255 255 255 / 0.04);
}

.ds-driver__area + .ds-driver__area {
    border-top: 1px solid #e8edf1;
}

.ds-driver__area-btn {
    width: 100%;
    min-height: 4rem;
    padding: 0.75rem 1rem;
    display: flex;
    align-items: center;
    gap: 0.75rem;
    text-align: left;
}

.ds-driver__area-name {
    flex: 1;
    display: flex;
    flex-direction: column;
    gap: 0.1rem;
}

.ds-driver__area-name span,
.ds-driver__area-count span {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-driver__area-count {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
}

.ds-driver__area-count strong {
    font-size: 1.15rem;
    font-weight: 900;
}

.ds-driver__chev {
    color: var(--ds-steel);
    transition: transform 0.2s;
}

.ds-driver__chev.is-open {
    transform: rotate(180deg);
}

.ds-driver__stops {
    padding: 0 1rem 0.9rem;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
}

/* Delivered today */
.ds-driver__list {
    background: #fff;
    border-radius: 1rem;
    padding: 0.25rem 1rem;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.dark .ds-driver__list {
    background: rgb(255 255 255 / 0.04);
}

.ds-driver__done-row {
    display: flex;
    align-items: center;
    gap: 0.75rem;
    padding: 0.75rem 0;
}

.ds-driver__done-row + .ds-driver__done-row {
    border-top: 1px solid #e8edf1;
}

.ds-driver__done-row img,
.ds-driver__nophoto {
    width: 3.25rem;
    height: 3.25rem;
    border-radius: 0.6rem;
    object-fit: cover;
    flex: none;
}

.ds-driver__nophoto {
    display: grid;
    place-items: center;
    background: #e4e9ed;
    color: var(--ds-steel);
}

.ds-driver__done-text {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
}

.ds-driver__done-text span,
.ds-driver__done-when span:last-child {
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-driver__done-when {
    display: flex;
    flex-direction: column;
    align-items: flex-end;
}

.ds-driver__ok {
    font-size: 0.82rem;
    font-weight: 700;
    color: var(--ds-ok);
}

/* Not on a trip */
.ds-driver__empty {
    border: 2px dashed #c9d3da;
    border-radius: 1.1rem;
    padding: 2.25rem 1.5rem;
    display: flex;
    flex-direction: column;
    align-items: center;
    text-align: center;
    gap: 0.85rem;
}

.ds-driver__empty h2 {
    font-size: 1.35rem;
}

.ds-driver__empty p {
    max-width: 30ch;
    color: #4a5865;
}

.dark .ds-driver__empty p {
    color: #b7c4cf;
}

.ds-driver__empty-icon {
    width: 4.5rem;
    height: 4.5rem;
    border-radius: 1.25rem;
    display: grid;
    place-items: center;
    background: var(--ds-navy);
    color: var(--ds-signal);
}

@media (prefers-reduced-motion: reduce) {
    .ds-driver__chev {
        transition: none;
    }
}

/* Undo on "Delivered today" */
.ds-driver__done-when {
    gap: 0.3rem;
}

.ds-driver__undo {
    display: flex;
    align-items: center;
    gap: 0.4rem;
}

.ds-driver__undo > span {
    font-size: 0.75rem;
    color: var(--ds-steel);
}

.ds-driver__locked {
    display: inline-flex;
    align-items: center;
    gap: 0.25rem;
    font-size: 0.78rem;
    color: var(--ds-steel);
}

.ds-attempts__item--undo {
    border-left: 3px solid var(--ds-warn, #e08a00);
}

/* ------------------------------------------------------------------ trip board (Delivery Log widgets) */

.ds-board {
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-board__cards {
    display: grid;
    grid-template-columns: repeat(4, minmax(0, 1fr));
    gap: 0.875rem;
}

@media (max-width: 1024px) {
    .ds-board__cards { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.ds-board__card {
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
    padding: 1rem 1.1rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    color: var(--ds-navy);
    text-decoration: none;
    transition: box-shadow 0.15s;
}

.ds-board__card:hover { box-shadow: 0 0 0 1px rgb(14 36 51 / 0.2); }
.ds-board__card:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }
.ds-board__card.is-active { box-shadow: inset 0 0 0 2px var(--ds-navy); }

.ds-board__card-head {
    display: flex;
    justify-content: space-between;
    align-items: center;
    font-size: 0.875rem;
    font-weight: 600;
    color: #4a5865;
}

.ds-board__card-value {
    font-size: 2.1rem;
    font-weight: 800;
    line-height: 1;
}

.ds-board__card-sub,
.ds-board__muted {
    font-size: 0.8rem;
    color: var(--ds-steel);
}

.ds-board__dot { width: 0.6rem; height: 0.6rem; border-radius: 999px; }
.ds-board__dot--navy { background: var(--ds-navy); }
.ds-board__dot--yellow { background: var(--ds-signal); }
.ds-board__dot--ok { background: var(--ds-ok); }
.ds-board__dot--bad { background: var(--ds-bad); }

.ds-board__bar {
    display: block;
    width: 100%;
    height: 0.4rem;
    border-radius: 999px;
    background: #e8edf1;
    overflow: hidden;
}

.ds-board__bar-fill { display: block; height: 100%; border-radius: 999px; background: var(--ds-navy); }
.ds-board__bar-fill--yellow { background: var(--ds-signal); }
.ds-board__bar-fill--ok { background: var(--ds-ok); }
.ds-board__bar-fill--warn { background: var(--ds-warn); }

.ds-board__panel {
    padding: 1.1rem 1.25rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.75rem;
}

.ds-board__panel-head {
    display: flex;
    justify-content: space-between;
    align-items: baseline;
}

.ds-board__panel-head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-board__panel-head span { font-size: 0.8rem; color: var(--ds-steel); }

.ds-board__attention li {
    display: grid;
    grid-template-columns: 9.5rem minmax(0, 1fr) auto auto;
    gap: 1rem;
    align-items: center;
    padding: 0.7rem 0;
}

.ds-board__attention li + li { border-top: 1px solid #eef1f4; }

.ds-board__attention-text { font-size: 0.9rem; color: var(--ds-navy); }
.ds-board__detail { display: block; font-size: 0.8rem; color: #4a5865; }
.ds-board__truck { white-space: nowrap; }

@media (max-width: 768px) {
    .ds-board__attention li { grid-template-columns: 1fr auto; }
    .ds-board__attention-text { grid-column: 1 / -1; }
    .ds-board__truck { display: none; }
}

.ds-board__tag {
    padding: 0.2rem 0.6rem;
    border-radius: 999px;
    font-size: 0.75rem;
    font-weight: 700;
    text-align: center;
    background: #eef1f4;
    color: #4a5865;
}

.ds-board__tag--bad { background: #fdecea; color: var(--ds-bad); }
.ds-board__tag--warn { background: #fff1dc; color: #9a5b00; }

.ds-board__trends {
    display: grid;
    grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr);
    gap: 0.875rem;
}

@media (max-width: 1024px) {
    .ds-board__trends { grid-template-columns: 1fr; }
}

.ds-board__chart {
    display: flex;
    align-items: flex-end;
    gap: 0.4rem;
    height: 11rem;
}

.ds-board__col {
    flex: 1;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: flex-end;
    gap: 0.25rem;
    height: 100%;
}

.ds-board__col-n,
.ds-board__col-day { font-size: 0.7rem; color: var(--ds-steel); }

.ds-board__col-bar {
    width: 100%;
    max-width: 1.75rem;
    border-radius: 4px 4px 0 0;
    background: var(--ds-navy);
}

.ds-board__col-bar.is-today { background: var(--ds-signal); }
.ds-board__col-bar.is-zero { background: #d5dde3; }

.ds-board__reason { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-board__reason .ds-board__bar { height: 0.5rem; background: #eef1f4; }
.ds-board__reason-row { display: flex; justify-content: space-between; font-size: 0.875rem; color: var(--ds-navy); }

.dark .ds-board__card,
.dark .ds-board__panel { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); color: #e6edf3; }
.dark .ds-board__card.is-active { box-shadow: inset 0 0 0 2px var(--ds-signal); }
.dark .ds-board__card-head,
.dark .ds-board__detail { color: #b7c4cf; }
.dark .ds-board__panel-head h2,
.dark .ds-board__attention-text,
.dark .ds-board__reason-row { color: #e6edf3; }
.dark .ds-board__attention li + li { border-color: rgb(255 255 255 / 0.08); }
.dark .ds-board__col-bar { background: #7fa3bf; }
.dark .ds-board__col-bar.is-today { background: var(--ds-signal); }

/* ------------------------------------------------------------------ install as an app (PWA) */

.ds-pwa-install { display: none; }
html[data-pwa-installable] .ds-pwa-install { display: block; }

.ds-pwa-sheet:not([hidden]) {
    position: fixed;
    inset: 0;
    z-index: 60;
    display: flex;
    align-items: flex-end;
    justify-content: center;
}

.ds-pwa-sheet__backdrop { position: absolute; inset: 0; background: rgb(14 36 51 / 0.45); }

.ds-pwa-sheet__panel {
    position: relative;
    width: 100%;
    max-width: 30rem;
    padding: 1.4rem 1.4rem calc(1.9rem + env(safe-area-inset-bottom));
    border-radius: 1.4rem 1.4rem 0 0;
    background: #fff;
    color: var(--ds-navy);
    display: flex;
    flex-direction: column;
    gap: 1rem;
}

.ds-pwa-sheet__grip { align-self: center; width: 2.5rem; height: 0.3rem; border-radius: 999px; background: #d5dde3; }
.ds-pwa-sheet__head { display: flex; gap: 0.9rem; align-items: center; }
.ds-pwa-sheet__head img { width: 3.5rem; height: 3.5rem; border-radius: 0.9rem; flex: none; }
.ds-pwa-sheet__head > span { display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pwa-sheet__head strong { font-size: 1.1rem; }
.ds-pwa-sheet__head span span { font-size: 0.875rem; color: #4a5865; }

.ds-pwa-sheet__steps { display: flex; flex-direction: column; gap: 0.6rem; }

.ds-pwa-sheet__steps li {
    display: flex;
    gap: 0.75rem;
    align-items: center;
    padding: 0.75rem 0.9rem;
    border-radius: 0.75rem;
    background: var(--ds-deck);
    font-size: 0.95rem;
}

.ds-pwa-sheet__steps li > span:first-child {
    width: 1.75rem;
    height: 1.75rem;
    flex: none;
    border-radius: 999px;
    background: var(--ds-navy);
    color: var(--ds-signal);
    font-weight: 800;
    display: flex;
    align-items: center;
    justify-content: center;
}

.ds-pwa-share { display: inline-block; padding: 0 0.35rem; border: 1.5px solid #0a84ff; border-radius: 0.35rem; color: #0a84ff; font-size: 0.8rem; }

.ds-pwa-sheet__close,
.ds-pwa-offline button {
    height: 3.1rem;
    border-radius: 0.75rem;
    font: inherit;
    font-weight: 700;
    font-size: 1rem;
    cursor: pointer;
}

.ds-pwa-sheet__close { border: 1.5px solid #d5dde3; background: #fff; color: var(--ds-navy); }

.ds-pwa-offline:not([hidden]) {
    position: fixed;
    inset: 0;
    z-index: 70;
    display: flex;
    align-items: center;
    justify-content: center;
    padding: 1.75rem;
    background: var(--ds-deck);
    color: var(--ds-navy);
}

.ds-pwa-offline__body { width: 100%; max-width: 28rem; display: flex; flex-direction: column; gap: 1.1rem; }

.ds-pwa-offline__icon {
    width: 4.5rem;
    height: 4.5rem;
    border-radius: 1.4rem;
    background: #fff1dc;
    color: var(--ds-warn);
    display: flex;
    align-items: center;
    justify-content: center;
}

.ds-pwa-offline h2 { font-size: 1.75rem; font-weight: 800; line-height: 1.15; }
.ds-pwa-offline p { font-size: 1rem; line-height: 1.5; color: #4a5865; }

.ds-pwa-offline ul {
    padding: 0.9rem 1rem;
    border-radius: 0.9rem;
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
    display: flex;
    flex-direction: column;
    gap: 0.6rem;
    font-size: 0.95rem;
}

.ds-pwa-offline li { display: flex; gap: 0.6rem; }
.ds-pwa-offline .is-ok { color: var(--ds-ok); font-weight: 800; }
.ds-pwa-offline .is-warn { color: var(--ds-warn); font-weight: 800; }
.ds-pwa-offline button { border: 0; background: var(--ds-signal); color: var(--ds-navy); font-weight: 800; height: 3.5rem; }
.ds-pwa-offline button[disabled] { background: #d5dde3; color: #4a5865; }

.ds-pwa-sheet button:focus-visible,
.ds-pwa-offline button:focus-visible { outline: 3px solid var(--ds-navy); outline-offset: 3px; }

/* App icon & favicon page */
.ds-icons-preview {
    display: flex;
    flex-wrap: wrap;
    align-items: center;
    gap: 1.25rem 2rem;
    padding: 1rem 1.25rem;
    border-radius: var(--ds-radius-lg);
    background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}

.ds-icons-preview__tab {
    display: flex;
    align-items: center;
    gap: 0.5rem;
    min-width: 12rem;
    padding: 0.5rem 0.9rem;
    border-radius: 0.6rem 0.6rem 0 0;
    background: var(--ds-deck);
    font-size: 0.85rem;
    color: var(--ds-navy);
}

.ds-icons-preview__phone {
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 0.4rem;
    padding: 0.9rem 1.2rem;
    border-radius: 1rem;
    background: linear-gradient(160deg, #2b4d66, #0e2433);
    color: #fff;
    font-size: 0.75rem;
}

.ds-icons-preview__phone img { border-radius: 0.9rem; }

.ds-icons-preview p {
    flex: 1 1 18rem;
    font-size: 0.85rem;
    line-height: 1.5;
    color: var(--ds-steel);
}

.dark .ds-icons-preview { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-icons-preview__tab { background: #0e2433; color: #e6edf3; }
.dark .ds-icons-preview p { color: #b7c4cf; }

/* Scan progress: left, last scan, problems */
.ds-progress__meta {
    display: flex;
    flex-wrap: wrap;
    gap: 0.35rem 1rem;
    margin-top: 0.6rem;
    font-size: 0.85rem;
    color: var(--ds-steel);
}

.ds-progress__left { font-weight: 700; color: var(--ds-navy); }
.dark .ds-progress__left { color: var(--ds-signal); }
.ds-progress__problems { color: var(--ds-bad); font-weight: 600; }

/* Module boards (Containers, Vehicles, Invoice Issue) — extend the trip board styles */
.ds-board__card--static:hover { box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
.ds-board__card-value.is-alert { color: var(--ds-bad); }
.ds-board__dot--steel { background: var(--ds-steel); }
.ds-board__dot--warn { background: var(--ds-warn); }
.ds-board__bar-fill--teal { background: #3fa7b9; }
.ds-board__bar-fill--bad { background: var(--ds-bad); }
.ds-board__trends--even { grid-template-columns: repeat(2, minmax(0, 1fr)); }

@media (max-width: 1024px) {
    .ds-board__trends--even { grid-template-columns: 1fr; }
}

.ds-board__photos {
    display: grid;
    grid-template-columns: repeat(5, minmax(0, 1fr));
    gap: 0.75rem;
}

@media (max-width: 1024px) {
    .ds-board__photos { grid-template-columns: repeat(2, minmax(0, 1fr)); }
}

.ds-board__photos figure { position: relative; display: flex; flex-direction: column; gap: 0.4rem; margin: 0; }
.ds-board__photos img,
.ds-board__photo-none { width: 100%; height: 7rem; border-radius: 0.6rem; object-fit: cover; background: var(--ds-deck); }
.ds-board__photo-none { display: flex; align-items: center; justify-content: center; font-size: 0.8rem; color: var(--ds-steel); }
.ds-board__photos .ds-board__tag { position: absolute; left: 0.4rem; top: 0.4rem; }
.ds-board__photos figcaption { display: flex; flex-direction: column; font-size: 0.8rem; color: var(--ds-steel); }
.ds-board__photos figcaption strong { font-size: 0.9rem; color: var(--ds-navy); }
.dark .ds-board__photos figcaption strong { color: #e6edf3; }

/* Open issues slider (Invoice Issue widget) */
.ds-slider { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-slider__viewport { overflow: hidden; margin: 0 -0.4rem; }
.ds-slider__track { display: flex; transition: transform 0.5s ease; }
.ds-slider__slide { flex: 0 0 25%; margin: 0; padding: 0 0.4rem; box-sizing: border-box; }

.ds-slider__card {
    height: 100%;
    display: flex;
    flex-direction: column;
    gap: 0.5rem;
    padding: 0.6rem;
    border-radius: 0.8rem;
    background: var(--ds-deck);
}

.ds-slider__photo { position: relative; }
.ds-slider__photo img,
.ds-slider__photo .ds-board__photo-none { width: 100%; height: 8.5rem; border-radius: 0.6rem; object-fit: cover; background: #e3e8ec; display: flex; }
.ds-slider__photo .ds-board__tag { position: absolute; left: 0.4rem; top: 0.4rem; }
.ds-slider__card figcaption { display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.8rem; color: var(--ds-steel); flex: 1; }
.ds-slider__card figcaption strong { font-size: 0.95rem; color: var(--ds-navy); }
.ds-slider__note { color: #4a5865; line-height: 1.35; }

.ds-slider__controls { display: flex; align-items: center; justify-content: center; gap: 0.75rem; }

.ds-slider__arrow {
    width: 2.25rem;
    height: 2.25rem;
    border-radius: 999px;
    border: 1.5px solid #d5dde3;
    background: #fff;
    color: var(--ds-navy);
    display: flex;
    align-items: center;
    justify-content: center;
    cursor: pointer;
}

.ds-slider__dots { display: flex; gap: 0.4rem; }
.ds-slider__dot { width: 0.55rem; height: 0.55rem; border-radius: 999px; border: 0; padding: 0; background: #d5dde3; cursor: pointer; }
.ds-slider__dot.is-active { width: 1.4rem; background: var(--ds-navy); }
.ds-slider__arrow:focus-visible,
.ds-slider__dot:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }

.ds-slider__empty { display: flex; align-items: center; gap: 0.5rem; font-size: 0.9rem; color: var(--ds-ok); }

@media (prefers-reduced-motion: reduce) {
    .ds-slider__track { transition: none; }
}

.dark .ds-slider__card { background: #0e2433; }
.dark .ds-slider__card figcaption strong { color: #e6edf3; }
.dark .ds-slider__note { color: #b7c4cf; }
.dark .ds-slider__arrow { background: #10283a; border-color: rgb(255 255 255 / 0.15); color: #e6edf3; }
.dark .ds-slider__dot.is-active { background: var(--ds-signal); }
.ds-slider__counter { min-width: 4.5rem; text-align: center; font-size: 0.85rem; font-weight: 700; color: var(--ds-navy); font-variant-numeric: tabular-nums; }
.dark .ds-slider__counter { color: #e6edf3; }

/* Boxes by hub (Admin dashboard) */
.ds-board__dot--teal { background: #3fa7b9; }
.ds-hubs__head { display: flex; justify-content: space-between; align-items: flex-start; gap: 1rem; flex-wrap: wrap; }
.ds-hubs__head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-hubs__legend { display: flex; flex-wrap: wrap; gap: 0.35rem 1rem; margin-top: 0.35rem; font-size: 0.8rem; color: #4a5865; }
.ds-hubs__legend span { display: inline-flex; align-items: center; gap: 0.35rem; }
.ds-hubs__legend i { width: 0.75rem; height: 0.75rem; border-radius: 3px; }
.ds-hubs .is-wait { background: #3fa7b9; }
.ds-hubs .is-load { background: var(--ds-signal); }
.ds-hubs .is-out { background: var(--ds-navy); }
.ds-hubs .is-done { background: var(--ds-ok); }
.ds-hubs__sort { display: flex; gap: 0.35rem; }
.ds-hubs__sort button { height: 2rem; padding: 0 0.75rem; border-radius: 0.5rem; border: 0; background: #eef1f4; color: #4a5865; font-size: 0.8rem; font-weight: 700; cursor: pointer; }
.ds-hubs__sort button.is-active { background: var(--ds-navy); color: #fff; }
.ds-hubs__sort button:focus-visible, .ds-hubs__row:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }

.ds-hubs__table { display: flex; flex-direction: column; overflow-x: auto; }
.ds-hubs__row {
    display: grid;
    grid-template-columns: 13rem minmax(8rem, 1fr) 5rem 5rem 5.5rem 5.5rem 6.5rem 5rem;
    align-items: center;
    min-width: 54rem;
    padding: 0.7rem 0.25rem;
    border-top: 1px solid #f0f3f5;
    font-size: 0.9rem;
    color: var(--ds-navy);
    text-decoration: none;
    font-variant-numeric: tabular-nums;
}
.ds-hubs__row > span:nth-child(n + 3) { text-align: right; }
a.ds-hubs__row:hover { background: #f8fafb; }
.ds-hubs__row--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }
.ds-hubs__row--total { font-weight: 800; background: #f8fafb; border-top: 1px solid #e8edf1; }
.ds-hubs__name { display: flex; flex-direction: column; }
.ds-hubs__name small { font-size: 0.75rem; color: var(--ds-steel); }
.ds-hubs__bar { display: flex; align-items: center; gap: 0.6rem; padding-right: 1rem; }
.ds-hubs__bar b { min-width: 2.5rem; text-align: right; font-size: 0.85rem; }
.ds-hubs__track { flex: 1; display: flex; height: 0.85rem; border-radius: 4px; overflow: hidden; background: var(--ds-deck); }
.ds-hubs__track span { display: block; height: 100%; }
.ds-hubs .is-good { color: var(--ds-ok); font-weight: 700; background: none; }
.ds-hubs .is-muted { color: #4a5865; }
.ds-hubs .is-bad { color: var(--ds-bad); font-weight: 700; }

.dark .ds-hubs__row { color: #e6edf3; border-color: rgb(255 255 255 / 0.08); }
.dark a.ds-hubs__row:hover, .dark .ds-hubs__row--total { background: #0e2433; }
.dark .ds-hubs__head h2 { color: #e6edf3; }
.dark .ds-hubs .is-out { background: #7fa3bf; }
.dark .ds-hubs__track { background: #0e2433; }
.dark .ds-hubs__sort button { background: #0e2433; color: #b7c4cf; }
.dark .ds-hubs__sort button.is-active { background: var(--ds-signal); color: var(--ds-navy); }
.dark .ds-hubs .is-muted { color: #b7c4cf; }

/* Partner hub: your boxes as steps */
.ds-hubsteps { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-hubsteps h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-hubsteps__row { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.75rem; counter-reset: step; }
@media (max-width: 900px) { .ds-hubsteps__row { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.ds-hubsteps__step {
    display: flex; flex-direction: column; gap: 0.35rem;
    padding: 1rem 1.1rem; border-radius: var(--ds-radius-lg); background: #fff;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); border-top: 4px solid var(--ds-navy);
}
.ds-hubsteps__step.is-wait { border-top-color: #3fa7b9; }
.ds-hubsteps__step.is-load { border-top-color: var(--ds-signal); }
.ds-hubsteps__step.is-done { border-top-color: var(--ds-ok); }
.ds-hubsteps__label { font-size: 0.85rem; font-weight: 600; color: #4a5865; }
.ds-hubsteps__value { font-size: 2rem; font-weight: 800; line-height: 1; color: var(--ds-navy); font-variant-numeric: tabular-nums; }
.ds-hubsteps__sub, .ds-hubsteps__note { font-size: 0.8rem; color: var(--ds-steel); }
.ds-hubsteps__alert {
    display: flex; align-items: center; gap: 1rem; padding: 1rem 1.1rem;
    border-radius: var(--ds-radius-lg); background: #fff8db; box-shadow: 0 0 0 1px #f3d77a; color: var(--ds-navy);
}
.ds-hubsteps__alert > span { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.9rem; }
.ds-hubsteps__alert > span > span { color: #4a5865; }
@media (max-width: 640px) { .ds-hubsteps__alert { flex-wrap: wrap; } }
.dark .ds-hubsteps h2, .dark .ds-hubsteps__value { color: #e6edf3; }
.dark .ds-hubsteps__step { background: #10283a; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-hubsteps__label { color: #b7c4cf; }
.dark .ds-hubsteps__alert { background: rgb(120 90 0 / 0.25); box-shadow: 0 0 0 1px rgb(243 215 122 / 0.4); color: #e6edf3; }
.dark .ds-hubsteps__alert > span > span { color: #d8c690; }

/* ------------------------------------------------------------------ partner hub (Company) panel */
.ds-co { display: flex; flex-direction: column; gap: 1rem; }
.ds-co__h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); margin-bottom: 1rem; }
.ds-co__link { font-size: 0.85rem; font-weight: 700; color: #2f6f9f; white-space: nowrap; }
.ds-co__num { font-variant-numeric: tabular-nums; }

.ds-co__tabs { display: flex; gap: 0.35rem; }
.ds-co__tabs button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.5rem; border: 0; background: #eef1f4; color: #4a5865; font-size: 0.85rem; font-weight: 700; cursor: pointer; }
.ds-co__tabs button.is-active { background: var(--ds-navy); color: #fff; }

.ds-co__empty { display: flex; flex-direction: column; align-items: center; gap: 0.35rem; padding: 2.5rem 1rem; border-radius: var(--ds-radius-lg); background: #fff; color: var(--ds-steel); text-align: center; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
.ds-co__empty strong { color: var(--ds-navy); font-size: 1rem; }

/* incoming boxes */
.ds-co__areas { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-co__area {
    display: grid; grid-template-columns: 1.4rem minmax(0, 1fr) minmax(6rem, 12rem) 4rem 8.5rem; gap: 1rem; align-items: center;
    width: 100%; padding: 0.8rem 1rem; border: 0; border-radius: 0.8rem; background: #fff; color: var(--ds-navy); text-align: left; cursor: pointer;
    box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06);
}
.ds-co__area.is-on { background: #fff8db; box-shadow: inset 0 0 0 2px var(--ds-signal); }
.ds-co__area:focus-visible { outline: 3px solid var(--ds-signal); outline-offset: 2px; }
.ds-co__check { width: 1.4rem; height: 1.4rem; border-radius: 0.4rem; display: flex; align-items: center; justify-content: center; font-weight: 900; color: transparent; box-shadow: inset 0 0 0 2px #b7c4cf; }
.ds-co__area.is-on .ds-co__check { background: var(--ds-navy); color: var(--ds-signal); box-shadow: none; }
.ds-co__area-name { display: flex; flex-direction: column; min-width: 0; }
.ds-co__area-name small { font-size: 0.75rem; color: var(--ds-steel); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-co__age { justify-self: end; padding: 0.2rem 0.6rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-co__age.is-ok { background: #e3f5ed; color: var(--ds-ok); }
.ds-co__age.is-warn { background: #fff1dc; color: #9a5b00; }
.ds-co__age.is-bad { background: #fdecea; color: var(--ds-bad); }
@media (max-width: 768px) { .ds-co__area { grid-template-columns: 1.4rem 1fr 3rem; } .ds-co__area .ds-board__bar, .ds-co__area .ds-co__age { display: none; } }

.ds-co__oldest { display: grid; grid-template-columns: 8rem 1fr 1.2fr 7rem 6rem; gap: 0.75rem; align-items: center; padding: 0.6rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__oldest--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }

.ds-co__tripbar {
    position: sticky; bottom: 0.75rem; z-index: 5; display: flex; align-items: center; gap: 0.75rem;
    padding: 0.9rem 1.1rem; border-radius: var(--ds-radius-lg); background: var(--ds-navy); color: #fff;
}
.ds-co__tripbar > span { flex: 1; display: flex; flex-direction: column; }
.ds-co__tripbar strong { font-size: 1.05rem; }
.ds-co__tripbar small { color: #b7c4cf; font-size: 0.8rem; }

/* drivers */
.ds-co__driver { display: grid; grid-template-columns: 2rem 2.5rem minmax(0, 1fr) 5.5rem 9rem 6.5rem minmax(0, 1fr); gap: 0.85rem; align-items: center; padding: 0.7rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__driver--head { border-top: 0; font-size: 0.75rem; font-weight: 600; color: var(--ds-steel); }
.ds-co__rank { font-weight: 800; color: #8a97a2; text-align: center; }
.ds-co__avatar { width: 2.5rem; height: 2.5rem; border-radius: 999px; background: #24465f; color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 800; font-size: 0.85rem; text-transform: uppercase; }
.ds-co__rate { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-co__rate b.is-ok { color: var(--ds-ok); }
.ds-co__rate b.is-warn { color: var(--ds-warn); }
@media (max-width: 900px) { .ds-co__driver { grid-template-columns: 2rem 2.5rem 1fr 4rem; } .ds-co__driver > :nth-child(n + 5) { display: none; } }

/* not delivered */
.ds-co__group { border-left: 4px solid var(--ds-warn); }
.ds-co__group.is-danger { border-left-color: var(--ds-bad); }
.ds-co__group.is-info, .ds-co__group.is-gray { border-left-color: #3fa7b9; }
.ds-co__group-head { display: flex; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-co__group-head h2 { font-size: 1.05rem; font-weight: 800; color: var(--ds-navy); }
.ds-co__group-head h2 span { font-weight: 600; font-size: 0.9rem; color: var(--ds-steel); }
.ds-co__tip { flex: 1; font-size: 0.85rem; color: #4a5865; }
.ds-co__retry { display: grid; grid-template-columns: 7.5rem minmax(0, 1fr) minmax(0, 1fr) 4.5rem 7.5rem auto; gap: 0.75rem; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__tries { font-size: 0.75rem; font-weight: 700; color: var(--ds-steel); }
.ds-co__tries.is-bad { color: var(--ds-bad); }
.ds-co__retry-actions { display: flex; gap: 0.4rem; justify-content: flex-end; }
@media (max-width: 900px) { .ds-co__retry { grid-template-columns: 1fr auto; } .ds-co__retry > :nth-child(n + 2):not(.ds-co__retry-actions) { display: none; } }

/* track a box */
.ds-co__search { display: flex; align-items: center; gap: 0.6rem; padding: 0.4rem 0.4rem 0.4rem 0.9rem; border-radius: 0.8rem; background: #fff; box-shadow: 0 0 0 2px var(--ds-signal); color: var(--ds-steel); }
.ds-co__search input { flex: 1; min-width: 0; border: 0; background: transparent; font-size: 1.05rem; font-weight: 600; color: var(--ds-navy); outline: none; box-shadow: none; }
.ds-co__search--small { box-shadow: 0 0 0 1px #d5dde3; padding: 0.15rem 0.75rem; width: 15rem; }
.ds-co__search--small input { font-size: 0.9rem; font-weight: 500; padding: 0.45rem 0; }
.ds-co__track { display: grid; grid-template-columns: minmax(0, 1fr) 20rem; gap: 1rem; align-items: start; }
@media (max-width: 1024px) { .ds-co__track { grid-template-columns: 1fr; } }
.ds-co__timeline { display: flex; flex-direction: column; }
.ds-co__timeline li { position: relative; display: grid; grid-template-columns: 1.6rem minmax(0, 1fr) auto; gap: 0.75rem; padding-bottom: 1.1rem; }
.ds-co__timeline li:not(:last-child)::before { content: ''; position: absolute; left: 0.5rem; top: 1.2rem; bottom: 0; width: 2px; background: #e3e8ec; }
.ds-co__dot { width: 1.1rem; height: 1.1rem; margin-top: 0.15rem; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 3px #b7c4cf; z-index: 1; }
.ds-co__timeline li.is-ok .ds-co__dot { background: var(--ds-ok); box-shadow: none; }
.ds-co__timeline li.is-warn .ds-co__dot { background: var(--ds-warn); box-shadow: none; }
.ds-co__event { display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.9rem; color: var(--ds-navy); }
.ds-co__event > span { color: #4a5865; font-size: 0.85rem; }
.ds-co__event img { margin-top: 0.4rem; width: 10rem; height: 6.5rem; object-fit: cover; border-radius: 0.6rem; }
.ds-co__timeline time { font-size: 0.8rem; white-space: nowrap; }
.ds-co__boxcard { gap: 0.4rem; }
.ds-co__boxno { font-size: 1.3rem; color: var(--ds-navy); }
.ds-co__boxcard dl { display: grid; gap: 0.2rem; margin-top: 0.5rem; padding-top: 0.75rem; border-top: 1px solid #eef1f4; font-size: 0.9rem; }
.ds-co__boxcard dt { color: var(--ds-steel); font-size: 0.8rem; margin-top: 0.4rem; }
.ds-co__boxcard dd { color: var(--ds-navy); }
.ds-co__boxcard dd a { font-weight: 700; color: #2f6f9f; margin-left: 0.4rem; }
.ds-co__status { align-self: flex-start; padding: 0.2rem 0.7rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; background: #e6edf3; color: var(--ds-navy); white-space: nowrap; }
.ds-co__status.is-ok, .ds-co__status.is-done { background: #e3f5ed; color: var(--ds-ok); }
.ds-co__status.is-loading { background: #fff6d6; color: #8a6a00; }

/* dashboard */
.ds-co__hello { display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap; margin-bottom: 0.5rem; }
.ds-co__hello > div { flex: 1; min-width: 14rem; }
.ds-co__hello-title { font-size: 1.6rem; font-weight: 800; color: var(--ds-navy); line-height: 1.2; }
.ds-co__today { display: grid; grid-template-columns: minmax(0, 1.5fr) minmax(0, 1fr); gap: 0.875rem; align-items: start; }
.ds-co__today--even { grid-template-columns: repeat(2, minmax(0, 1fr)); }
@media (max-width: 1024px) { .ds-co__today, .ds-co__today--even { grid-template-columns: 1fr; } }
.ds-co__trip { display: grid; grid-template-columns: 2.5rem minmax(0, 1fr) 10rem 6.5rem; gap: 0.85rem; align-items: center; padding: 0.65rem 0; border-top: 1px solid #eef1f4; }
.ds-co__trip .ds-co__status { justify-self: end; }
@media (max-width: 640px) { .ds-co__trip { grid-template-columns: 2.5rem 1fr; } .ds-co__trip > :nth-child(n + 3) { grid-column: 2; justify-self: start; } }
.ds-co__attn { display: grid; grid-template-columns: auto minmax(0, 1fr) auto; gap: 0.75rem; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; font-size: 0.85rem; }

.dark .ds-co__area, .dark .ds-co__empty { background: #10283a; color: #e6edf3; box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-co__area.is-on { background: rgb(246 190 0 / 0.12); }
.dark .ds-co__hello-title, .dark .ds-co__h2, .dark .ds-co__group-head h2, .dark .ds-co__event, .dark .ds-co__boxno, .dark .ds-co__boxcard dd, .dark .ds-co__empty strong { color: #e6edf3; }
.dark .ds-co__search { background: #10283a; }
.dark .ds-co__search input { color: #e6edf3; }
.dark .ds-co__tabs button { background: #0e2433; color: #b7c4cf; }
.dark .ds-co__tabs button.is-active { background: var(--ds-signal); color: var(--ds-navy); }
.dark .ds-co__driver, .dark .ds-co__retry, .dark .ds-co__trip, .dark .ds-co__attn, .dark .ds-co__oldest { border-color: rgb(255 255 255 / 0.08); }
.ds-co__clear { height: 2.25rem; padding: 0 0.9rem; border-radius: 0.5rem; border: 1.5px solid rgb(255 255 255 / 0.35); background: transparent; color: #fff; font-weight: 700; font-size: 0.85rem; cursor: pointer; }
.ds-co__clear:hover { background: rgb(255 255 255 / 0.1); }

/* ------------------------------------------------------------------ box photos */
.ds-ph { display: flex; flex-direction: column; gap: 0.7rem; margin-top: 0.9rem; padding: 0.9rem 1rem; border-radius: var(--ds-radius); background: #fff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.08); }
.ds-ph__cond > span { display: block; font-size: 0.8rem; font-weight: 700; color: var(--ds-navy); margin-bottom: 0.4rem; }
.ds-ph__cond > div { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.4rem; }
.ds-ph__chip { min-height: 2.5rem; border-radius: 0.6rem; font-size: 0.85rem; font-weight: 700; background: #e3f5ed; color: #17895e; }
.ds-ph__chip.is-damaged { background: #fdecea; color: #cf3b3b; }
.ds-ph__chip.is-wet { background: #e3f0fb; color: #1f6fb2; }
.ds-ph__chip.is-open { background: #fff1dc; color: #9a5b00; }
.ds-ph__chip.is-on { color: #fff; background: #17895e; }
.ds-ph__chip.is-damaged.is-on { background: #cf3b3b; }
.ds-ph__chip.is-wet.is-on { background: #1f6fb2; }
.ds-ph__chip.is-open.is-on { background: #9a5b00; }
.ds-ph__tip { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fff8db; color: #6b4a00; font-size: 0.82rem; }
.ds-ph__note { width: 100%; border: 1px solid #d5dce2; border-radius: 0.6rem; padding: 0.5rem 0.7rem; font-size: 0.875rem; background: #fff; color: var(--ds-navy); }
.ds-ph__shots { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; }
.ds-ph__shots img { width: 3.5rem; height: 3.5rem; object-fit: cover; border-radius: 0.5rem; }
.ds-ph__shots span { font-size: 0.78rem; color: var(--ds-steel); margin-left: 0.25rem; }
.ds-ph__add { display: flex; align-items: center; justify-content: center; gap: 0.5rem; min-height: 2.9rem; border-radius: 0.7rem; background: var(--ds-navy); color: #fff; font-weight: 700; }
.ds-ph__add:disabled { opacity: 0.7; }
.ds-ph__batch { display: flex; align-items: center; gap: 0.5rem; padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: var(--ds-navy); color: #fff; font-size: 0.82rem; }
.ds-ph__batch span { flex: 1; }
.ds-ph__batch button { padding: 0.4rem 0.8rem; border-radius: 0.5rem; background: var(--ds-signal); color: var(--ds-navy); font-weight: 800; }
.ds-ph__batch button.is-skip { background: #24465f; color: #fff; }
.ds-ph__err { margin: 0; color: var(--ds-bad); font-size: 0.82rem; }
.ds-gm__status.is-good { color: var(--ds-ok); }
.ds-gm__status.is-damaged { color: var(--ds-bad); }
.ds-gm__status.is-wet { color: #1f6fb2; }
.ds-gm__status.is-open { color: var(--ds-warn); }
.ds-phs { display: flex; flex-direction: column; gap: 0.75rem; }
.ds-phs__big { width: 100%; max-height: 26rem; object-fit: contain; border-radius: var(--ds-radius); background: #000; }
.ds-phs__thumbs { display: flex; flex-wrap: wrap; gap: 0.5rem; }
.ds-phs__thumbs button { width: 6rem; border-radius: 0.5rem; overflow: hidden; opacity: 0.7; text-align: left; font-size: 0.7rem; background: var(--ds-deck); }
.ds-phs__thumbs button.is-on { opacity: 1; box-shadow: 0 0 0 3px var(--ds-signal); }
.ds-phs__thumbs img { width: 100%; height: 4.2rem; object-fit: cover; }
.ds-phs__thumbs span { display: block; padding: 0.15rem 0.35rem; color: var(--ds-navy); }
.ds-ps__row { display: grid; grid-template-columns: auto 1fr auto; align-items: center; padding: 0.55rem 0; border-top: 1px solid #eef1f4; }
/* layout helpers used by the photo pages */
.ds-tp { display: flex; flex-direction: column; gap: 1rem; }
.ds-tp__recent { display: flex; flex-direction: column; margin: 0; padding: 0; list-style: none; }
.ds-tp__recent li { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); gap: 0.75rem; padding: 0.45rem 0; border-top: 1px solid #eef1f4; font-size: 0.85rem; }
.ds-gm input[type=number] { border: 1px solid #d5dce2; border-radius: 0.5rem; padding: 0.4rem 0.6rem; background: #fff; color: var(--ds-navy); font-size: 0.875rem; }
.ds-gm__field { display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.8rem; color: var(--ds-steel); }
.ds-gm__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(14rem, 1fr)); gap: 0.9rem; }
.ds-gm__check { display: flex; align-items: center; gap: 0.6rem; font-size: 0.875rem; }
.ds-gm__save { display: flex; justify-content: flex-end; }
.ds-gm__status { font-size: 0.78rem; font-weight: 600; color: var(--ds-steel); }

/* ------------------------------------------------------------------ Box Photos (v2) */
.ds-bp {
    --bp-bg: #f3f5f7; --bp-surf: #ffffff; --bp-raised: #f6f8fa; --bp-line: rgb(14 36 51 / 0.09);
    --bp-text: #0e2433; --bp-muted: #5b6b78; --bp-pill-on: #0e2433; --bp-pill-on-text: #ffffff;
    --bp-ok: #17895e; --bp-bad: #d64236; --bp-wet: #2f7fc4; --bp-warn: #b97412; --bp-gold: #f6be00;
    --bp-shadow: 0 18px 40px rgb(14 36 51 / 0.08);
    display: flex; flex-direction: column; gap: 1.1rem; color: var(--bp-text); padding-bottom: 6rem;
}
.dark .ds-bp {
    --bp-surf: #122230; --bp-raised: #172b3a; --bp-line: rgb(255 255 255 / 0.08);
    --bp-text: #e9eff3; --bp-muted: #8ea2b0; --bp-pill-on: #e9eff3; --bp-pill-on-text: #0b1620;
    --bp-ok: #2fb37f; --bp-bad: #ef5a4f; --bp-wet: #4f9be0; --bp-warn: #e8a33a; --bp-shadow: 0 18px 40px rgb(0 0 0 / 0.35);
}
.ds-bp__head { display: flex; align-items: flex-end; justify-content: space-between; gap: 1.25rem; flex-wrap: wrap; }
.ds-bp__head h1 { margin: 0; font-size: 2.1rem; font-weight: 900; letter-spacing: -0.02em; line-height: 1.1; }
.ds-bp__head p { margin: 0.35rem 0 0; color: var(--bp-muted); }
.ds-bp__stats { display: flex; gap: 0.5rem; }
.ds-bp__stats span { display: flex; flex-direction: column; align-items: flex-end; padding: 0.5rem 0.9rem; border-radius: 0.9rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__stats strong { font-size: 1.25rem; font-variant-numeric: tabular-nums; line-height: 1.1; }
.ds-bp__stats small { font-size: 0.72rem; color: var(--bp-muted); }
.ds-bp__stats .is-bad strong { color: var(--bp-bad); }
.ds-bp__stats .is-wet strong { color: var(--bp-wet); }
.ds-bp__search { display: flex; align-items: center; gap: 0.85rem; height: 3.9rem; padding: 0 1.2rem; border-radius: 1.1rem; background: var(--bp-surf); color: var(--bp-muted);
    box-shadow: inset 0 0 0 1px var(--bp-line), 0 0 0 4px rgb(246 190 0 / 0.12); }
.ds-bp__search:focus-within { box-shadow: inset 0 0 0 2px var(--bp-gold), 0 0 0 5px rgb(246 190 0 / 0.18); }
.ds-bp__search input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--bp-text); font-size: 1.15rem; font-weight: 700; letter-spacing: 0.01em; }
.ds-bp__search input::placeholder { color: var(--bp-muted); font-weight: 500; }
.ds-bp__search input::-webkit-search-cancel-button { display: none; }
.ds-bp__clear { width: 1.9rem; height: 1.9rem; border-radius: 50%; background: var(--bp-raised); color: var(--bp-muted); font-size: 0.75rem; }
.ds-bp__hint { font-size: 0.75rem; padding: 0.3rem 0.6rem; border-radius: 0.5rem; background: var(--bp-raised); white-space: nowrap; }
.ds-bp__empty { display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 4.5rem 1.25rem; border-radius: 1.5rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); text-align: center; }
.ds-bp__empty.is-small { padding: 2.5rem 1.25rem; }
.ds-bp__empty-icon { display: grid; place-items: center; width: 4rem; height: 4rem; border-radius: 1.25rem; background: var(--bp-raised); color: var(--bp-gold); margin-bottom: 0.4rem; }
.ds-bp__empty h2 { margin: 0; font-size: 1.35rem; font-weight: 800; letter-spacing: -0.01em; }
.ds-bp__empty p { margin: 0; max-width: 30rem; color: var(--bp-muted); line-height: 1.5; }
.ds-bp__recent { display: flex; flex-wrap: wrap; justify-content: center; align-items: center; gap: 0.45rem; margin-top: 0.5rem; }
.ds-bp__recent span { font-size: 0.8rem; color: var(--bp-muted); }
.ds-bp__recent button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.65rem; background: var(--bp-raised); box-shadow: inset 0 0 0 1px var(--bp-line); font-weight: 700; font-size: 0.85rem; color: var(--bp-text); }
.ds-bp__pills { display: flex; flex-wrap: wrap; align-items: center; gap: 0.45rem; }
.ds-bp__pills button { display: inline-flex; align-items: center; gap: 0.4rem; height: 2.2rem; padding: 0 0.9rem; border-radius: 999px; font-size: 0.82rem; font-weight: 700;
    background: var(--bp-surf); color: var(--bp-text); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__pills button.is-on { background: var(--bp-pill-on); color: var(--bp-pill-on-text); box-shadow: none; }
.ds-bp__sep { width: 1px; height: 1.4rem; margin: 0 0.3rem; background: var(--bp-line); }
.ds-bp__dot { display: inline-block; width: 0.55rem; height: 0.55rem; border-radius: 50%; background: var(--bp-muted); flex: none; }
.ds-bp__dot.is-ok { background: var(--bp-ok); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-ok) 22%, transparent); }
.ds-bp__dot.is-bad { background: var(--bp-bad); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-bad) 22%, transparent); }
.ds-bp__dot.is-wet { background: var(--bp-wet); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-wet) 22%, transparent); }
.ds-bp__dot.is-warn { background: var(--bp-warn); box-shadow: 0 0 0 3px color-mix(in srgb, var(--bp-warn) 22%, transparent); }
.ds-bp__count { margin: 0; font-size: 0.82rem; color: var(--bp-muted); }
.ds-bp__layout { display: grid; grid-template-columns: minmax(0, 1fr) minmax(20rem, 29rem); gap: 1.25rem; align-items: start; }
.ds-bp__list { display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-bp__box { display: flex; flex-direction: column; gap: 0.9rem; padding: 1.1rem 1.25rem; border-radius: 1.15rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); transition: box-shadow 0.15s; }
.ds-bp__box.is-open { box-shadow: 0 0 0 2px var(--bp-gold), var(--bp-shadow); }
.ds-bp__boxhead { display: grid; grid-template-columns: auto auto auto 1fr; align-items: center; gap: 0.3rem 0.6rem; text-align: left; color: inherit; }
.ds-bp__inv { font-size: 1.3rem; font-weight: 800; letter-spacing: -0.01em; font-variant-numeric: tabular-nums; }
.ds-bp__n { justify-self: end; grid-column: 4; font-size: 0.78rem; color: var(--bp-muted); }
.ds-bp__who { grid-column: 1 / -1; font-size: 0.82rem; color: var(--bp-muted); }
.ds-bp__chip { display: inline-flex; align-items: center; padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.72rem; font-weight: 800; color: var(--bp-muted); background: var(--bp-raised); }
.ds-bp__chip.is-ok { color: var(--bp-ok); background: color-mix(in srgb, var(--bp-ok) 14%, transparent); }
.ds-bp__chip.is-bad { color: var(--bp-bad); background: color-mix(in srgb, var(--bp-bad) 14%, transparent); }
.ds-bp__chip.is-wet { color: var(--bp-wet); background: color-mix(in srgb, var(--bp-wet) 14%, transparent); }
.ds-bp__chip.is-warn { color: var(--bp-warn); background: color-mix(in srgb, var(--bp-warn) 14%, transparent); }
.ds-bp__journey { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem 0; margin: 0; padding: 0; list-style: none; }
.ds-bp__journey li { display: inline-flex; align-items: center; gap: 0.45rem; font-size: 0.76rem; font-weight: 600; color: var(--bp-muted); }
.ds-bp__journey li + li::before { content: ''; width: 1.4rem; height: 2px; margin: 0 0.45rem; background: var(--bp-line); border-radius: 2px; }
.ds-bp__thumbs { display: flex; flex-wrap: wrap; gap: 0.6rem; }
.ds-bp__thumb { position: relative; display: flex; flex-direction: column; gap: 0.3rem; width: 6.5rem; }
.ds-bp__img { position: relative; display: block; width: 6.5rem; height: 4.8rem; border-radius: 0.75rem; overflow: hidden; background: var(--bp-raised); }
.ds-bp__img img { width: 100%; height: 100%; object-fit: cover; }
.ds-bp__img .ds-bp__dot { position: absolute; left: 0.45rem; bottom: 0.45rem; }
.ds-bp__thumb.is-cur .ds-bp__img { outline: 2px solid var(--bp-gold); outline-offset: 2px; }
.ds-bp__thumb small { font-size: 0.68rem; color: var(--bp-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-bp__tick { position: absolute; right: 0.35rem; top: 0.35rem; display: grid; place-items: center; width: 1.4rem; height: 1.4rem; border-radius: 0.45rem; font-size: 0.75rem; font-weight: 900;
    background: rgb(11 22 32 / 0.5); color: transparent; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.85); }
.ds-bp__thumb.is-sel .ds-bp__tick { background: var(--bp-gold); color: #0e2433; box-shadow: none; }
.ds-bp__card { display: flex; flex-direction: column; gap: 0.75rem; padding: 0.85rem 0.95rem; border-radius: 0.95rem; }
.ds-bp__card.is-ok { --c: var(--bp-ok); }
.ds-bp__card.is-warn { --c: var(--bp-warn); }
.ds-bp__card { background: color-mix(in srgb, var(--c) 9%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 35%, transparent); }
.ds-bp__cardhead { display: flex; align-items: center; gap: 0.7rem; }
.ds-bp__cardhead > span:nth-child(2) { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.ds-bp__cardhead strong { color: var(--c); font-size: 0.92rem; }
.ds-bp__cardhead small { font-size: 0.75rem; color: var(--bp-muted); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-bp__cardhead em { font-style: normal; font-size: 0.75rem; color: var(--bp-muted); }
.ds-bp__badge { display: grid; place-items: center; width: 2rem; height: 2rem; border-radius: 0.65rem; background: var(--c); color: #0b1620; font-weight: 900; flex: none; }
.ds-bp__cardnote { margin: 0; font-size: 0.8rem; color: var(--bp-muted); font-style: italic; }
.ds-bp__viewer { position: sticky; top: 5rem; display: flex; flex-direction: column; gap: 0.85rem; padding: 0.9rem; border-radius: 1.35rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__big { position: relative; aspect-ratio: 4 / 3; border-radius: 0.9rem; overflow: hidden; background: #000; }
.ds-bp__big img { width: 100%; height: 100%; object-fit: contain; }
.ds-bp__pos { position: absolute; right: 0.6rem; top: 0.6rem; padding: 0.2rem 0.55rem; border-radius: 999px; background: rgb(14 36 51 / 0.72); color: #fff; font-size: 0.75rem; font-variant-numeric: tabular-nums; }
.ds-bp__nav { position: absolute; top: 50%; transform: translateY(-50%); width: 2.2rem; height: 2.2rem; border-radius: 50%; background: rgb(14 36 51 / 0.6); color: #fff; font-size: 1.3rem; line-height: 1; }
.ds-bp__nav.is-prev { left: 0.6rem; }
.ds-bp__nav.is-next { right: 0.6rem; }
.ds-bp__strip { display: flex; gap: 0.45rem; overflow-x: auto; }
.ds-bp__strip button { flex: none; width: 4.4rem; height: 3.3rem; border-radius: 0.6rem; overflow: hidden; opacity: 0.55; }
.ds-bp__strip button.is-on { opacity: 1; outline: 2px solid var(--bp-gold); outline-offset: 2px; }
.ds-bp__strip img { width: 100%; height: 100%; object-fit: cover; }
.ds-bp__vhead { display: flex; align-items: flex-start; justify-content: space-between; gap: 0.75rem; }
.ds-bp__vhead > span:first-child { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.ds-bp__vhead strong { font-size: 1.05rem; }
.ds-bp__vhead small { font-size: 0.8rem; color: var(--bp-muted); }
.ds-bp__quote { margin: 0; padding: 0.6rem 0.85rem; border-radius: 0.7rem; background: var(--bp-raised); font-style: italic; font-size: 0.88rem; border-left: 3px solid var(--bp-gold); }
.ds-bp__meta { display: grid; grid-template-columns: 6rem 1fr; gap: 0.45rem 0.75rem; margin: 0; font-size: 0.85rem; }
.ds-bp__meta dt { color: var(--bp-muted); }
.ds-bp__meta dd { margin: 0; overflow-wrap: anywhere; }
.ds-bp__meta .is-mono { font-family: ui-monospace, SFMono-Regular, Menlo, monospace; font-size: 0.8rem; }
.ds-bp__vactions { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-bp__vactions a, .ds-bp__vactions button { display: flex; align-items: center; justify-content: center; height: 2.6rem; border-radius: 0.75rem; font-size: 0.88rem; font-weight: 700;
    background: var(--bp-raised); color: var(--bp-text); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__del { align-self: flex-start; font-size: 0.8rem; color: var(--bp-bad); text-decoration: underline; }
.ds-bp__dock { position: fixed; left: 50%; bottom: 1.5rem; z-index: 40; transform: translateX(-50%); display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0.55rem 0.55rem 0.85rem;
    border-radius: 1.25rem; background: #0e2433; color: #fff; box-shadow: 0 24px 60px rgb(0 0 0 / 0.4), inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-bp__dockn { display: grid; place-items: center; min-width: 1.9rem; height: 1.9rem; padding: 0 0.4rem; border-radius: 999px; background: var(--bp-gold); color: #0e2433; font-weight: 900; font-variant-numeric: tabular-nums; }
.ds-bp__docktext { display: flex; flex-direction: column; margin-right: 1rem; }
.ds-bp__docktext small { font-size: 0.72rem; color: #9fb3c1; }
.ds-bp__dock > button { height: 2.5rem; padding: 0 0.95rem; border-radius: 0.8rem; font-weight: 700; font-size: 0.88rem; }
.ds-bp__dock > .is-ghost { color: #9fb3c1; }
.ds-bp__dock > .is-dark { background: #24465f; color: #fff; }
.ds-bp__panel { padding: 1rem 1.2rem; border-radius: 1.15rem; background: var(--bp-surf); box-shadow: inset 0 0 0 1px var(--bp-line); }
.ds-bp__panel h3 { margin: 0 0 0.4rem; font-size: 0.95rem; font-weight: 800; }
.ds-bp__mails { margin: 0; padding: 0; list-style: none; }
.ds-bp__mails li { display: grid; grid-template-columns: minmax(0, 1fr) auto minmax(0, 1fr); gap: 0.75rem; padding: 0.5rem 0; border-top: 1px solid var(--bp-line); font-size: 0.85rem; }
.ds-bp__mails small { color: var(--bp-muted); text-align: right; }
@media (max-width: 64rem) { .ds-bp__layout { grid-template-columns: 1fr; } .ds-bp__viewer { position: static; order: -1; } }
@media (max-width: 40rem) { .ds-bp__hint, .ds-bp__stats { display: none; } .ds-bp__dock { left: 0.75rem; right: 0.75rem; transform: none; flex-wrap: wrap; } }
.ds-phs__link { font-size: 0.8rem; text-decoration: underline; }

/* ------------------------------------------------------------------ Scan app (/scan) */
.fi-panel-scan, .fi-panel-scan .fi-layout, .fi-panel-scan .fi-main-ctn { background: #0a1219; }
.fi-panel-scan .fi-main { padding: 0 !important; max-width: none !important; }
.fi-panel-scan .fi-page > .fi-header, .fi-panel-scan .fi-page-header-main-ctn > .fi-header { display: none; }
.fi-panel-scan .fi-page-content, .fi-panel-scan .fi-page-main { gap: 0 !important; }
.ds-sa {
    --sa-text: #eef3f6; --sa-muted: #7f93a1; --sa-line: rgb(255 255 255 / 0.07); --sa-glass: rgb(255 255 255 / 0.045);
    --sa-gold: #f6be00; --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b;
    position: fixed; inset: 0; z-index: 20; overflow: hidden auto; color: var(--sa-text); font-feature-settings: 'tnum';
    background: radial-gradient(120% 70% at 0% 0%, #15293a 0%, #0a1219 55%);
    -webkit-tap-highlight-color: transparent;
}
.ds-sa button { cursor: pointer; }
.ds-sa__screen { min-height: 100%; box-sizing: border-box; display: flex; flex-direction: column; gap: 1.25rem; max-width: 34rem; margin: 0 auto;
    padding: calc(env(safe-area-inset-top) + 1.25rem) 1.35rem calc(env(safe-area-inset-bottom) + 1.5rem); animation: sa-in .35s ease-out; }
@keyframes sa-in { from { opacity: 0; transform: translateY(8px); } to { opacity: 1; transform: none; } }
@keyframes sa-up { from { transform: translateY(100%); } to { transform: none; } }
@keyframes sa-pulse { from { box-shadow: 0 0 0 0 rgb(52 195 143 / 0.55); } to { box-shadow: 0 0 0 22px rgb(52 195 143 / 0); } }
@keyframes sa-shake { 0%,100% { transform: none; } 20% { transform: translateX(-8px); } 40% { transform: translateX(7px); } 60% { transform: translateX(-5px); } 80% { transform: translateX(3px); } }
@keyframes sa-sweep { 0% { top: 12%; opacity: 0; } 15%, 85% { opacity: 1; } 100% { top: 86%; opacity: 0; } }
@keyframes sa-ring { from { stroke-dashoffset: 302; } }
.ds-sa__hello { display: flex; align-items: center; justify-content: space-between; gap: 1rem; }
.ds-sa__hello > span:first-child { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-sa__hello small { font-size: 0.875rem; color: var(--sa-muted); }
.ds-sa__hello strong { font-size: 1.85rem; font-weight: 700; letter-spacing: -0.025em; line-height: 1.15; }
.ds-sa__avatar { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 50%; flex: none; font-weight: 800; color: #0a1219; background: linear-gradient(135deg, #f6be00, #e08a00); }
.ds-sa__today { display: flex; align-items: center; gap: 1.1rem; padding: 1.1rem; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__today dl { flex: 1; display: grid; grid-template-columns: 1fr auto; gap: 0.6rem 0.75rem; margin: 0; font-size: 0.9rem; }
.ds-sa__today dt { color: var(--sa-muted); }
.ds-sa__today dd { margin: 0; font-weight: 700; }
.ds-sa .is-bad { color: #ff8a7e; }
.ds-sa__ring { position: relative; flex: none; width: 5.25rem; height: 5.25rem; }
.ds-sa__ring svg { width: 100%; height: 100%; transform: rotate(-90deg); }
.ds-sa__ring circle { fill: none; stroke-width: 9; }
.ds-sa__ring .is-track { stroke: rgb(255 255 255 / 0.08); }
.ds-sa__ring .is-fill { stroke: var(--sa-gold); stroke-linecap: round; stroke-dasharray: 289; transition: stroke-dashoffset .6s cubic-bezier(.2,.8,.2,1); }
.ds-sa__ring .is-fill.is-ok { stroke: var(--sa-ok); animation: sa-ring 1.1s cubic-bezier(.2,.8,.2,1); }
.ds-sa__ring > span { position: absolute; inset: 0; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.ds-sa__ring > span strong { font-size: 1.35rem; letter-spacing: -0.02em; }
.ds-sa__ring > span small { font-size: 0.65rem; color: var(--sa-muted); }
.ds-sa__ring.is-small { width: 3.25rem; height: 3.25rem; }
.ds-sa__ring.is-small circle { stroke-width: 10; }
.ds-sa__ring.is-small b { font-size: 0.72rem; }
.ds-sa__ring.is-tiny { width: 3rem; height: 3rem; }
.ds-sa__ring.is-tiny circle { stroke-width: 11; }
.ds-sa__ring.is-big { width: 9.5rem; height: 9.5rem; align-self: center; margin-top: 1.5rem; }
.ds-sa__ring.is-big circle { stroke-width: 7; }
.ds-sa__ring.is-big i { display: grid; place-items: center; width: 4.75rem; height: 4.75rem; border-radius: 50%; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
.ds-sa__ring.is-big i svg { width: 2.4rem; height: 2.4rem; transform: none; }
.ds-sa__label { margin: 0 0 -0.6rem; font-size: 0.8rem; font-weight: 600; color: var(--sa-muted); }
.ds-sa__list { display: flex; flex-direction: column; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); overflow: hidden; }
.ds-sa__row { display: flex; align-items: center; gap: 0.9rem; width: 100%; padding: 0.95rem 1rem; text-align: left; color: inherit; transition: background .2s, transform .12s; }
.ds-sa__row + .ds-sa__row { box-shadow: inset 0 1px 0 var(--sa-line); }
.ds-sa__row:active { background: rgb(255 255 255 / 0.05); transform: scale(.99); }
.ds-sa__chip { display: grid; place-items: center; width: 2.65rem; height: 2.65rem; border-radius: 0.9rem; flex: none; color: var(--sa-gold); background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.18); }
.ds-sa__chip svg { width: 1.25rem; height: 1.25rem; }
.ds-sa__rowtext { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-sa__rowtext strong { font-size: 1rem; }
.ds-sa__rowtext small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__chev { font-size: 1.5rem; color: #4f6472; line-height: 1; }
.ds-sa__foot { margin-top: auto; display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__online { display: inline-flex; align-items: center; gap: 0.5rem; }
.ds-sa__online i { width: 0.45rem; height: 0.45rem; border-radius: 50%; background: var(--sa-ok); box-shadow: 0 0 0 4px rgb(52 195 143 / 0.18); }
.ds-sa__footlinks { display: flex; gap: 0.9rem; }
.ds-sa__footlinks button { color: var(--sa-muted); text-decoration: underline; }
.ds-sa__footlinks .ds-pwa-install { display: none; }
html[data-pwa-installable] .ds-sa__footlinks .ds-pwa-install { display: inline; }
.ds-sa__note { padding: 0.9rem 1rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); font-size: 0.875rem; color: #a9b8c2; line-height: 1.5; }
.ds-sa__pill { align-self: flex-start; display: inline-flex; align-items: center; gap: 0.4rem; height: 2.4rem; padding: 0 0.9rem 0 0.7rem; border-radius: 999px; background: rgb(255 255 255 / 0.06); color: inherit; font-weight: 600; font-size: 0.875rem; }
.ds-sa__title { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-sa__title small { font-size: 0.875rem; color: var(--sa-muted); }
.ds-sa__title strong { font-size: 1.75rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-sa__choice { display: flex; align-items: center; gap: 0.9rem; width: 100%; padding: 1.1rem; border-radius: 1.5rem; text-align: left; color: inherit; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); animation: sa-in .35s ease-out both; transition: transform .12s; }
.ds-sa__choice:active { transform: scale(.98); }
.ds-sa__choicetext { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.3rem; }
.ds-sa__choicetext strong { font-size: 1.1rem; letter-spacing: -0.01em; }
.ds-sa__choicetext small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__choicetext .is-num { color: #c9d5dc; }
.ds-sa__scan { padding: 0; max-width: none; gap: 0; position: relative; min-height: 100dvh; }
.ds-sa__cam { position: absolute; inset: 0; background: radial-gradient(90% 60% at 50% 38%, #2a3a45, #0b141b 75%); overflow: hidden; }
.ds-sa__cam video { position: absolute; inset: 0; width: 100%; height: 100%; object-fit: cover; }
.ds-sa__frame { position: absolute; left: 50%; top: 38%; width: min(72vw, 17rem); height: min(46vw, 11rem); transform: translate(-50%, -50%); }
.ds-sa__frame i { position: absolute; width: 2.1rem; height: 2.1rem; border: 3px solid #fff; transition: border-color .15s; }
.ds-sa__frame i:nth-child(1) { left: 0; top: 0; border-right: 0; border-bottom: 0; border-top-left-radius: 1.1rem; }
.ds-sa__frame i:nth-child(2) { right: 0; top: 0; border-left: 0; border-bottom: 0; border-top-right-radius: 1.1rem; }
.ds-sa__frame i:nth-child(3) { left: 0; bottom: 0; border-right: 0; border-top: 0; border-bottom-left-radius: 1.1rem; }
.ds-sa__frame i:nth-child(4) { right: 0; bottom: 0; border-left: 0; border-top: 0; border-bottom-right-radius: 1.1rem; }
.ds-sa__frame.is-hit i { border-color: var(--sa-ok); }
.ds-sa__sweep { position: absolute; left: 0.75rem; right: 0.75rem; height: 2px; border-radius: 2px; background: linear-gradient(90deg, transparent, var(--sa-gold), transparent); box-shadow: 0 0 14px var(--sa-gold); animation: sa-sweep 2.4s ease-in-out infinite; }
.ds-sa__camtext { position: absolute; left: 1.5rem; right: 1.5rem; top: 58%; margin: 0; text-align: center; font-size: 0.875rem; color: rgb(238 243 246 / 0.8); }
.ds-sa__camtext.is-error, .ds-sa__camtext.is-hint { top: 60%; padding: 0.6rem 0.8rem; border-radius: 0.8rem; background: rgb(10 18 25 / 0.75); color: #ffd8d3; }
.ds-sa__controls { position: absolute; left: 0; right: 0; bottom: 0; display: flex; flex-direction: column; gap: 1rem; padding: 1rem 1.25rem calc(env(safe-area-inset-bottom) + 1.6rem); background: linear-gradient(180deg, transparent, rgb(10 18 25 / 0.85) 40%); }
.ds-sa__type { display: flex; align-items: center; height: 3rem; padding: 0 0.35rem 0 1rem; border-radius: 1rem; background: rgb(10 18 25 / 0.6); backdrop-filter: blur(14px); -webkit-backdrop-filter: blur(14px); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); }
.ds-sa__type input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--sa-text); font-size: 1rem; font-weight: 600; }
.ds-sa__type input::placeholder { color: var(--sa-muted); font-weight: 500; }
.ds-sa__type button { width: 2.4rem; height: 2.4rem; border-radius: 0.75rem; background: rgb(255 255 255 / 0.1); color: var(--sa-text); font-size: 1.1rem; }
.ds-sa__buttons { display: grid; grid-template-columns: 1fr auto 1fr; align-items: center; justify-items: center; }
.ds-sa__round { grid-column: 1; display: grid; place-items: center; width: 3.25rem; height: 3.25rem; border-radius: 50%; background: rgb(255 255 255 / 0.1); backdrop-filter: blur(10px); color: var(--sa-text); }
.ds-sa__round svg { width: 1.35rem; height: 1.35rem; }
.ds-sa__round.is-on { background: var(--sa-gold); color: #0a1219; }
.ds-sa__round.is-text { grid-column: 3; font-size: 0.78rem; font-weight: 700; }
.ds-sa__shutter { grid-column: 2; display: grid; place-items: center; width: 5.4rem; height: 5.4rem; border-radius: 50%; box-shadow: 0 0 0 4px rgb(255 255 255 / 0.9); transition: transform .12s; }
.ds-sa__shutter:active { transform: scale(.94); }
.ds-sa__shutter > span { display: grid; place-items: center; width: 4.4rem; height: 4.4rem; border-radius: 50%; background: rgb(255 255 255 / 0.15); color: #fff; transition: background .25s; }
.ds-sa__shutter > span.is-live { background: var(--sa-gold); color: #0a1219; }
.ds-sa__shutter svg { width: 1.75rem; height: 1.75rem; }
.ds-sa__bar { position: absolute; top: calc(env(safe-area-inset-top) + 0.75rem); left: 1rem; right: 1rem; z-index: 2; display: flex; align-items: center; gap: 0.75rem; padding: 0.5rem; border-radius: 1.5rem;
    background: rgb(10 18 25 / 0.55); backdrop-filter: blur(18px); -webkit-backdrop-filter: blur(18px); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-sa__back { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-size: 1.3rem; }
.ds-sa__bartext { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.ds-sa__bartext small { font-size: 0.75rem; color: #9fb0bc; }
.ds-sa__bartext strong { font-size: 0.95rem; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-sa__count { display: flex; flex-direction: column; align-items: flex-end; padding-right: 0.5rem; }
.ds-sa__count strong { font-size: 1.05rem; }
.ds-sa__count small { font-size: 0.7rem; color: #9fb0bc; }
.ds-sa__sheet { position: fixed; left: 0; right: 0; bottom: 0; z-index: 25; max-width: 34rem; margin: 0 auto; display: flex; flex-direction: column; gap: 0.95rem; padding: 0.6rem 1.25rem calc(env(safe-area-inset-bottom) + 1.6rem);
    border-radius: 1.9rem 1.9rem 0 0; background: rgb(15 24 32 / 0.985); backdrop-filter: blur(24px); -webkit-backdrop-filter: blur(24px);
    box-shadow: 0 -20px 50px rgb(0 0 0 / 0.45), inset 0 1px 0 rgb(255 255 255 / 0.08); animation: sa-up .38s cubic-bezier(.2,.9,.2,1); }
.ds-sa__sheet.is-bad { background: rgb(32 16 18 / 0.985); box-shadow: 0 -20px 50px rgb(0 0 0 / 0.45), inset 0 1px 0 rgb(255 107 94 / 0.25); }
.ds-sa__sheet.is-warn { background: rgb(34 26 12 / 0.985); }
.ds-sa__grab { align-self: center; width: 2.5rem; height: 0.3rem; border-radius: 3px; background: rgb(255 255 255 / 0.2); }
.ds-sa__hit { display: flex; align-items: center; gap: 0.85rem; }
.ds-sa__hit > span:nth-child(2) { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-sa__hit strong { font-size: 1.7rem; letter-spacing: -0.02em; line-height: 1.05; overflow-wrap: anywhere; }
.ds-sa__hit small { font-size: 0.82rem; color: #6fd6ad; }
.ds-sa__sheet.is-bad .ds-sa__hit small { color: #ff9d93; }
.ds-sa__sheet.is-warn .ds-sa__hit small { color: #f3c98a; }
.ds-sa__hit em { font-style: normal; padding: 0.3rem 0.7rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); font-size: 0.75rem; font-weight: 600; color: #c9d5dc; }
.ds-sa__hit.is-shake { animation: sa-shake .45s ease-in-out .3s; }
.ds-sa__mark { display: grid; place-items: center; width: 3.1rem; height: 3.1rem; border-radius: 50%; flex: none; font-weight: 900; font-size: 1.4rem; }
.ds-sa__mark svg { width: 1.5rem; height: 1.5rem; }
.ds-sa__mark.is-ok { background: var(--sa-ok); color: #0a1219; animation: sa-pulse 1s ease-out; }
.ds-sa__mark.is-bad { background: var(--sa-bad); color: #fff; }
.ds-sa__mark.is-warn { background: var(--sa-warn); color: #0a1219; }
.ds-sa__msg { margin: 0; font-size: 0.95rem; line-height: 1.5; color: #e9cfcc; }
.ds-sa__who { display: flex; align-items: center; gap: 0.75rem; padding: 0.75rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.04); }
.ds-sa__who > span:first-child { display: grid; place-items: center; width: 2.25rem; height: 2.25rem; border-radius: 50%; flex: none; background: rgb(255 255 255 / 0.08); font-size: 0.8rem; font-weight: 700; }
.ds-sa__who > span:last-child { display: flex; flex-direction: column; min-width: 0; }
.ds-sa__who small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-sa__seg { position: relative; display: grid; grid-template-columns: repeat(4, 1fr); padding: 4px; border-radius: 1rem; background: rgb(255 255 255 / 0.05); }
.ds-sa__segthumb { position: absolute; top: 4px; bottom: 4px; width: calc((100% - 8px) / 4); border-radius: 0.75rem; transition: left .28s cubic-bezier(.2,.9,.2,1), background .28s; background: var(--sa-ok); }
.ds-sa__segthumb.is-damaged { background: var(--sa-bad); }
.ds-sa__segthumb.is-wet { background: var(--sa-wet); }
.ds-sa__segthumb.is-open { background: var(--sa-warn); }
.ds-sa__seg button { position: relative; z-index: 1; display: flex; align-items: center; justify-content: center; gap: 0.35rem; height: 2.65rem; font-size: 0.8rem; font-weight: 700; color: #c9d5dc; transition: color .2s; }
.ds-sa__seg button.is-on { color: #0a1219; }
.ds-sa__seg i { width: 0.45rem; height: 0.45rem; border-radius: 50%; }
.ds-sa__seg i.is-good { background: var(--sa-ok); }
.ds-sa__seg i.is-damaged { background: var(--sa-bad); }
.ds-sa__seg i.is-wet { background: var(--sa-wet); }
.ds-sa__seg i.is-open { background: var(--sa-warn); }
.ds-sa__seg button.is-on i { background: #0a1219; }
.ds-sa__note-in { height: 2.9rem; padding: 0 1rem; border: 0; border-radius: 0.9rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-size: 0.95rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-sa__photos { display: flex; flex-wrap: wrap; align-items: center; gap: 0.6rem; }
.ds-sa__shot img { width: 3.5rem; height: 3.5rem; border-radius: 0.9rem; object-fit: cover; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.15); animation: sa-in .25s ease-out; }
.ds-sa__addphoto { flex: 1; min-width: 10rem; display: flex; align-items: center; justify-content: center; gap: 0.5rem; height: 3.5rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.1); color: var(--sa-text); font-weight: 600; }
.ds-sa__addphoto svg { width: 1.25rem; height: 1.25rem; }
.ds-sa__err { width: 100%; margin: 0; font-size: 0.8rem; color: #ff9d93; }
.ds-sa__primary { height: 3.6rem; border-radius: 1.15rem; background: var(--sa-gold); color: #0a1219; font-size: 1.05rem; font-weight: 700; transition: transform .12s; }
.ds-sa__secondary { height: 3rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-size: 0.95rem; font-weight: 600; }
.ds-sa__primary:active, .ds-sa__secondary:active { transform: scale(.98); }
.ds-sa__sheet .fi-btn { height: 3.4rem; border-radius: 1.1rem; }
.ds-sa__done { align-items: stretch; text-align: center; }
.ds-sa__done h2 { margin: 0.5rem 0 0; font-size: 1.75rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-sa__done > p { margin: 0; color: var(--sa-muted); }
.ds-sa__totals { display: grid; grid-template-columns: repeat(3, 1fr); margin-top: 0.75rem; border-radius: 1.4rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__totals span { display: flex; flex-direction: column; gap: 0.15rem; padding: 1rem 0.4rem; }
.ds-sa__totals span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
.ds-sa__totals strong { font-size: 1.5rem; }
.ds-sa__totals small { font-size: 0.75rem; color: var(--sa-muted); }
.ds-sa__done .ds-sa__note { text-align: left; }
.ds-sa__done .ds-sa__primary { margin-top: auto; }
@media (prefers-reduced-motion: reduce) { .ds-sa *, .ds-sa *::before { animation: none !important; transition: none !important; } }
/* scan app sign-in */
.ds-auth--scan .ds-auth-delivery__top h1 { max-width: 14ch; }
.ds-sa__waiting { padding: 0.2rem 0.6rem; border-radius: 999px; font-size: 0.72rem; font-weight: 700; color: var(--sa-gold); background: rgb(246 190 0 / 0.12); white-space: nowrap; }
.ds-sa__waiting.is-none { color: var(--sa-muted); background: rgb(255 255 255 / 0.05); }
.ds-sa__choice.is-finished { opacity: 0.5; }
.ds-sa__choice.is-finished .ds-sa__ring .is-fill { stroke: var(--sa-ok); }
.ds-sa__more { align-self: center; padding: 0.5rem 1rem; border-radius: 999px; font-size: 0.85rem; font-weight: 600; color: var(--sa-muted); text-decoration: underline; }

/* ------------------------------------------------------------------ Driver app (delivery home) */
.fi-panel-delivery .fi-main:has(.ds-dr) { padding: 0 !important; max-width: none !important; }
.fi-panel-delivery .fi-page:has(.ds-dr) .fi-header { display: none; }
.ds-sa__avatar.is-green { background: linear-gradient(135deg, #34c38f, #1f9a6c); }
.ds-sa__ring.is-mid { width: 6rem; height: 6rem; }
.ds-sa__ring.is-mid > span strong { font-size: 1.5rem; }
.ds-sa__ring.is-mid > span small { font-size: 0.6rem; text-align: center; max-width: 4.5rem; line-height: 1.2; }
.ds-sa__ring .is-fill.is-green { stroke: var(--sa-ok); }
.ds-sa__today dd.is-ok { color: #6fd6ad; }
.ds-sa__today dd.is-warn { color: var(--sa-warn); }
.ds-dr__scanbtn { display: flex; align-items: center; justify-content: center; gap: 0.6rem; height: 4rem; border-radius: 1.4rem; font-size: 1.1rem; font-weight: 800; box-shadow: 0 14px 34px rgb(246 190 0 / 0.22); }
.ds-dr__scanbtn svg { width: 1.5rem; height: 1.5rem; }
.ds-dr__labelrow { display: flex; justify-content: space-between; align-items: baseline; margin-bottom: -0.6rem; }
.ds-dr__labelrow .ds-sa__label { margin: 0; }
.ds-dr__labelrow button { color: var(--sa-gold); font-size: 0.82rem; font-weight: 700; }
.ds-sa__list.is-warn { box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.35); }
.ds-sa__list.is-warn .ds-sa__rowtext strong { color: #f3c98a; }
.ds-dr__done { cursor: default; }
.ds-dr__thumb { width: 2.6rem; height: 2.6rem; border-radius: 0.7rem; object-fit: cover; flex: none; }
.ds-dr__undo { padding: 0.45rem 0.7rem; border-radius: 0.7rem; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-size: 0.75rem; font-weight: 700; white-space: nowrap; }
.ds-dr__office { font-size: 0.72rem; color: var(--sa-muted); white-space: nowrap; }
.ds-dr__crew { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 0.9rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); font-size: 0.82rem; color: #a9b8c2; }
.ds-dr__crew span { display: flex; align-items: center; gap: 0.6rem; }
.ds-dr__crew i { display: grid; place-items: center; width: 1.9rem; height: 1.9rem; border-radius: 50%; background: rgb(255 255 255 / 0.08); font-style: normal; font-weight: 700; font-size: 0.7rem; color: var(--sa-text); }
.ds-dr__celebrate { display: flex; flex-direction: column; align-items: center; gap: 0.5rem; text-align: center; padding: 1rem 0; }
.ds-dr__celebrate strong { font-size: 1.5rem; letter-spacing: -0.02em; }
.ds-dr__celebrate p { margin: 0; color: var(--sa-muted); }
.ds-sa__empty { display: flex; flex-direction: column; align-items: center; gap: 0.6rem; padding: 3rem 1rem; text-align: center; border-radius: 1.6rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sa__empty-icon { display: grid; place-items: center; width: 3.5rem; height: 3.5rem; border-radius: 1.1rem; background: rgb(246 190 0 / 0.1); color: var(--sa-gold); }
.ds-sa__empty-icon svg { width: 1.6rem; height: 1.6rem; }
.ds-sa__empty strong { font-size: 1.2rem; }
.ds-sa__empty p { margin: 0; color: var(--sa-muted); font-size: 0.9rem; line-height: 1.5; }
.ds-dr__listhead { display: flex; align-items: center; gap: 0.7rem; }
.ds-dr__listhead strong { flex: 1; font-size: 1.6rem; font-weight: 700; letter-spacing: -0.025em; }
.ds-dr__scanmini { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; }
.ds-dr__scanmini svg { width: 1.25rem; height: 1.25rem; }
.ds-dr__search { display: flex; align-items: center; gap: 0.6rem; height: 3rem; padding: 0 0.9rem; border-radius: 1rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-muted); }
.ds-dr__search svg { width: 1.1rem; height: 1.1rem; flex: none; }
.ds-dr__search input { flex: 1; min-width: 0; border: 0; outline: 0; background: transparent; color: var(--sa-text); font-size: 1rem; }
.ds-dr__search input::-webkit-search-cancel-button { filter: invert(1); }
.ds-sa__seg.is-3 { grid-template-columns: repeat(3, 1fr); }
.ds-sa__seg.is-3 .ds-sa__segthumb { width: calc((100% - 8px) / 3); }
.ds-sa__segthumb.is-light { background: var(--sa-text); }
.ds-sa__seg.is-3 button { font-size: 0.74rem; }
.ds-dr__rows { display: flex; flex-direction: column; gap: 0.6rem; }
.ds-dr__card { display: flex; align-items: center; gap: 0.75rem; padding: 0.85rem 1rem; border-radius: 1.25rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); animation: sa-in .3s ease-out both; }
.ds-dr__cardmain { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; text-align: left; color: inherit; }
.ds-dr__cardtop { display: flex; align-items: baseline; gap: 0.5rem; }
.ds-dr__cardtop strong { font-size: 1rem; }
.ds-dr__cardtop em { font-style: normal; font-size: 0.7rem; font-weight: 700; padding: 0.1rem 0.5rem; border-radius: 999px; color: #c9d5dc; background: rgb(255 255 255 / 0.07); }
.ds-dr__cardtop em.is-ok { color: #6fd6ad; background: rgb(52 195 143 / 0.14); }
.ds-dr__cardtop em.is-warn { color: #f3c98a; background: rgb(240 169 59 / 0.14); }
.ds-dr__name { font-size: 0.9rem; }
.ds-dr__cardmain small { font-size: 0.75rem; color: var(--sa-muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dr__call { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
.ds-dr__call svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__toast { position: fixed; top: calc(env(safe-area-inset-top) + 5.5rem); left: 1rem; right: 1rem; z-index: 26; max-width: 32rem; margin: 0 auto; display: flex; align-items: center; gap: 0.75rem; padding: 0.75rem 0.75rem 0.75rem 0.9rem; border-radius: 1.25rem;
    background: rgb(15 43 35 / 0.96); backdrop-filter: blur(18px); box-shadow: 0 16px 40px rgb(0 0 0 / 0.4), inset 0 0 0 1px rgb(52 195 143 / 0.4); animation: dr-toast .35s cubic-bezier(.2,.9,.2,1); }
@keyframes dr-toast { from { transform: translateY(-140%); } to { transform: none; } }
@keyframes dr-count { from { stroke-dashoffset: 0; } to { stroke-dashoffset: 113; } }
.ds-dr__toast .ds-sa__mark { width: 2.2rem; height: 2.2rem; }
.ds-dr__toast .ds-sa__mark svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__toast > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-dr__toast small { font-size: 0.75rem; color: #9fd8c0; }
.ds-dr__toast button { display: flex; align-items: center; gap: 0.45rem; height: 2.5rem; padding: 0 0.85rem 0 0.6rem; border-radius: 0.8rem; background: rgb(255 255 255 / 0.1); color: var(--sa-text); font-weight: 700; }
.ds-dr__toast button svg { width: 1.35rem; height: 1.35rem; transform: rotate(-90deg); }
.ds-dr__toast circle { fill: none; stroke-width: 4; }
.ds-dr__toast .is-track { stroke: rgb(255 255 255 / 0.15); }
.ds-dr__toast .is-fill { stroke: var(--sa-gold); stroke-dasharray: 113; animation: dr-count 15s linear forwards; }
.ds-dr__tags { display: flex; align-items: center; gap: 0.6rem; }
.ds-dr__ontruck { padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(52 195 143 / 0.14); color: #6fd6ad; font-size: 0.75rem; font-weight: 700; }
.ds-dr__tags strong { font-size: 0.95rem; color: #c9d5dc; }
.ds-dr__tags em { margin-left: auto; font-style: normal; padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); font-size: 0.75rem; font-weight: 600; color: #c9d5dc; }
.ds-dr__receiver { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-dr__receiver strong { font-size: 1.6rem; letter-spacing: -0.02em; line-height: 1.1; }
.ds-dr__receiver span { font-size: 0.9rem; color: #a9b8c2; line-height: 1.45; }
.ds-dr__two { display: grid; grid-template-columns: repeat(auto-fit, minmax(0, 1fr)); gap: 0.5rem; }
.ds-dr__two a { display: flex; align-items: center; justify-content: center; gap: 0.5rem; height: 3rem; border-radius: 0.9rem; background: rgb(255 255 255 / 0.06); color: var(--sa-text); font-weight: 600; font-size: 0.9rem; }
.ds-dr__two svg { width: 1.1rem; height: 1.1rem; }
.ds-dr__meta { font-size: 0.8rem; color: var(--sa-muted); }
.ds-dr__prev { font-size: 0.8rem; color: #f3c98a; }
.ds-sa__primary.is-green { background: var(--sa-ok); }
.ds-sa__primary.is-amber { background: var(--sa-warn); }
.ds-sa__primary.is-off { background: rgb(255 255 255 / 0.08); color: var(--sa-muted); }
.ds-dr__link { height: 2.6rem; color: var(--sa-muted); font-weight: 600; }
.ds-dr__sheethead { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-dr__sheethead small { font-size: 0.8rem; color: var(--sa-muted); }
.ds-dr__sheethead.is-warn small { color: #c9b08a; }
.ds-dr__sheethead strong { font-size: 1.45rem; letter-spacing: -0.02em; }
.ds-dr__sheethead > span { font-size: 0.88rem; color: #a9b8c2; }
.ds-dr__grid { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.6rem; }
.ds-dr__proof { position: relative; aspect-ratio: 1; border-radius: 1.1rem; overflow: hidden; animation: sa-in .25s ease-out; }
.ds-dr__proof img { width: 100%; height: 100%; object-fit: cover; }
.ds-dr__proof b { position: absolute; left: 0.45rem; bottom: 0.45rem; padding: 0.05rem 0.5rem; border-radius: 999px; background: rgb(10 18 25 / 0.75); font-size: 0.7rem; }
.ds-dr__proof button { position: absolute; right: 0.35rem; top: 0.35rem; width: 1.6rem; height: 1.6rem; border-radius: 50%; background: rgb(10 18 25 / 0.7); color: #fff; font-size: 0.7rem; }
.ds-dr__proof.is-small { width: 3.5rem; height: 3.5rem; aspect-ratio: auto; border-radius: 0.9rem; }
/* Board 68: bigger proof photos (2 a row), tap to open full screen */
.ds-dr__grid.is-big { grid-template-columns: repeat(2, 1fr); }
.ds-dr__grid.is-big .ds-dr__proof, .ds-dr__grid.is-big .ds-dr__add { aspect-ratio: 4 / 3; }
.ds-dr__proof img { cursor: zoom-in; }
.ds-dr__proof em { position: absolute; right: 0.45rem; bottom: 0.45rem; padding: 0.15rem 0.55rem; border-radius: 999px; background: rgb(10 18 25 / 0.75); color: #fff; font-size: 0.72rem; font-style: normal; font-weight: 700; cursor: pointer; }
.ds-dr__proof.is-small img { cursor: zoom-in; }
.ds-dr__other { display: flex; align-items: center; gap: 0.5rem; padding: 0.65rem 0.75rem; border-radius: 1rem; background: rgb(255 196 61 / 0.14); box-shadow: inset 0 0 0 1px rgb(255 196 61 / 0.45); animation: sa-in .2s ease-out; }
.ds-dr__other > span { flex: 1; display: flex; flex-direction: column; gap: 0.1rem; min-width: 0; }
.ds-dr__other b { font-size: 0.85rem; color: #ffd27a; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dr__other small { font-size: 0.75rem; color: var(--sa-text); opacity: 0.8; }
.ds-dr__other button { padding: 0.45rem 0.8rem; border-radius: 999px; background: #ffc43d; color: #0a1219; font-weight: 800; font-size: 0.8rem; }
.ds-dr__other button.is-x { padding: 0; width: 2rem; height: 2rem; background: rgb(255 255 255 / 0.1); color: #fff; }
.ds-snap .ds-sa__shot { cursor: zoom-in; }
.ds-dr__add { aspect-ratio: 1; border-radius: 1.1rem; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 0.35rem; background: rgb(255 255 255 / 0.05); box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / 0.18); color: var(--sa-text); font-size: 0.8rem; font-weight: 600; }
.ds-dr__add svg { width: 1.6rem; height: 1.6rem; }
.ds-dr__chips { display: flex; flex-wrap: wrap; gap: 0.45rem; }
.ds-dr__chips button { height: 2.35rem; padding: 0 0.85rem; border-radius: 999px; background: rgb(255 255 255 / 0.07); color: var(--sa-text); font-size: 0.8rem; font-weight: 700; transition: background .2s, color .2s; }
.ds-dr__chips button.is-on { background: var(--sa-warn); color: #0a1219; }
.ds-sa__sheet.is-warn .ds-sa__note-in { background: rgb(255 255 255 / 0.06); }
.ds-sa.ds-dr { z-index: 32; }

/* ===================================================================== AI helpers */
.ds-ai {
    --ai-surf: #fff; --ai-raised: #f6f8fa; --ai-line: #e8edf1; --ai-text: #0e2433; --ai-muted: #5b6b78;
    --ai-violet: #6c55d9; --ai-violet-soft: #f2efff; --ai-violet-text: #3f3380;
    --ai-ok: #17895e; --ai-ok-soft: #e5f6ee; --ai-bad: #c2382f; --ai-bad-soft: #fde8e6; --ai-warn: #a76400; --ai-warn-soft: #fff2d9;
    --ai-blue: #1f6fa5; --ai-blue-soft: #e5f1fa; --ai-gold: #d4a72c;
    display: flex; flex-direction: column; gap: 1rem; color: var(--ai-text);
}
.dark .ds-ai {
    --ai-surf: #142430; --ai-raised: #1a2d3b; --ai-line: rgb(255 255 255 / 0.08); --ai-text: #e9eff3; --ai-muted: #93a6b4;
    --ai-violet-soft: rgb(108 85 217 / 0.18); --ai-violet-text: #cdc3ff;
    --ai-ok-soft: rgb(23 137 94 / 0.2); --ai-bad-soft: rgb(194 56 47 / 0.2); --ai-warn-soft: rgb(167 100 0 / 0.22); --ai-blue-soft: rgb(31 111 165 / 0.22);
    --ai-ok: #4fd09d; --ai-bad: #ff8a7e; --ai-warn: #f3c06b; --ai-blue: #8cc4ff;
}
.ds-ai__card { background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-ai__card-head { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; flex-wrap: wrap; }
.ds-ai__card-head b { font-size: 1rem; }
.ds-ai__bar { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; flex-wrap: wrap; }
.ds-ai__seg { display: inline-flex; flex-wrap: wrap; gap: 0.3rem; align-items: center; }
.ds-ai__seg button { height: 2.1rem; padding: 0 0.85rem; border-radius: 0.65rem; font-size: 0.85rem; font-weight: 700; color: var(--ai-text); background: var(--ai-surf); box-shadow: inset 0 0 0 1px var(--ai-line); }
.ds-ai__seg.is-small button { height: 1.85rem; padding: 0 0.65rem; font-size: 0.78rem; background: var(--ai-raised); box-shadow: none; }
.ds-ai__seg button.is-on { background: var(--ds-navy); color: #fff; box-shadow: none; }
.dark .ds-ai__seg button.is-on { background: #e9eff3; color: #0b1620; }
.ds-ai__seg button i { font-style: normal; margin-left: 0.3rem; padding: 0 0.4rem; border-radius: 999px; background: #f0a93b; color: #fff; font-size: 0.72rem; }
.ds-ai__stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(10rem, 1fr)); gap: 0.75rem; }
.ds-ai__stats > div { background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 0.85rem 1rem; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-ai__stats.is-small > div { background: var(--ai-raised); box-shadow: none; }
.ds-ai__stats small { font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__stats b { font-size: 1.6rem; font-weight: 900; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; }
.ds-ai__stats b span { font-size: 0.9rem; font-weight: 600; color: var(--ai-muted); }
.ds-ai__stats em { font-style: normal; font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai .is-red { color: var(--ai-bad); } .ds-ai .is-amber { color: var(--ai-warn); } .ds-ai .is-green { color: var(--ai-ok); }
.ds-ai__split { display: grid; grid-template-columns: minmax(0, 1fr) 24rem; gap: 1rem; align-items: start; }
.ds-ai__split.is-even { grid-template-columns: repeat(auto-fit, minmax(22rem, 1fr)); }
@media (max-width: 1100px) { .ds-ai__split { grid-template-columns: 1fr; } }
.ds-ai__list { padding: 0; gap: 0; overflow: hidden; }
.ds-ai__list > .ds-ai__card-head { padding: 0.8rem 1rem; border-bottom: 1px solid var(--ai-line); }
.ds-ai__row { width: 100%; display: flex; align-items: center; gap: 0.8rem; padding: 0.7rem 1rem; text-align: left; border-top: 1px solid var(--ai-line); background: var(--ai-surf); color: inherit; }
.ds-ai__row:first-of-type { border-top: 0; }
.ds-ai__row:hover { background: var(--ai-raised); }
.ds-ai__row.is-sel { background: var(--ai-warn-soft); box-shadow: inset 3px 0 0 var(--ai-gold); }
.ds-ai__row img { width: 4.2rem; height: 3.2rem; border-radius: 0.55rem; object-fit: cover; flex: none; background: var(--ai-raised); }
.ds-ai__row-main { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.15rem; font-size: 0.85rem; }
.ds-ai__row-main b { font-size: 0.95rem; }
.ds-ai__row-main small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai__tag { display: inline-block; font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.72rem; font-weight: 800; background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__tag.is-damaged, .ds-ai__tag.is-no_box { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__tag.is-wet { background: var(--ai-blue-soft); color: var(--ai-blue); }
.ds-ai__tag.is-open { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__tag.is-blurry { background: var(--ai-violet-soft); color: var(--ai-violet-text); }
.ds-ai__tag.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__state { flex: none; padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__state.is-damaged, .ds-ai__state.is-removed { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__state.is-fine, .ds-ai__state.is-texted, .ds-ai__state.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__state.is-open { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__empty { padding: 1.5rem 1rem; color: var(--ai-muted); text-align: center; margin: 0; }
.ds-ai__detail { position: sticky; top: 5rem; }
.ds-ai__photo { position: relative; display: block; border-radius: 0.8rem; overflow: hidden; background: var(--ai-raised); }
.ds-ai__photo img { width: 100%; max-height: 18rem; object-fit: contain; display: block; }
.ds-ai__photo span { position: absolute; left: 0.6rem; top: 0.6rem; padding: 0.15rem 0.55rem; border-radius: 999px; background: rgb(14 36 51 / 0.75); color: #fff; font-size: 0.75rem; font-weight: 700; }
.ds-ai__detail-head { display: flex; align-items: baseline; justify-content: space-between; gap: 0.5rem; }
.ds-ai__detail-head b { font-size: 1.15rem; } .ds-ai__detail-head small { color: var(--ai-muted); font-size: 0.8rem; }
.ds-ai__said { display: flex; gap: 0.7rem; padding: 0.8rem 0.9rem; border-radius: 0.8rem; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.9rem; line-height: 1.5; }
.ds-ai__said > span:last-child { display: flex; flex-direction: column; gap: 0.35rem; flex: 1; min-width: 0; }
.ds-ai__said small { font-size: 0.85rem; opacity: 0.9; }
.ds-ai__badge { width: 1.7rem; height: 1.7rem; flex: none; border-radius: 0.5rem; background: var(--ai-violet); color: #fff; display: grid; place-items: center; font-size: 0.7rem; font-weight: 900; }
.ds-ai__two { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-ai__two > * { flex: 1 1 auto; }
.ds-ai__done { margin: 0; padding: 0.7rem 0.85rem; border-radius: 0.7rem; font-size: 0.85rem; font-weight: 600; }
.ds-ai__done.is-damaged { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__done.is-fine { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__link { color: var(--ai-violet); font-weight: 700; font-size: 0.8rem; margin-left: 0.4rem; text-decoration: none; }
.dark .ds-ai__link { color: #b9a8ff; }
.ds-ai__err { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: var(--ai-bad-soft, #fde8e6); color: var(--ai-bad, #b3261e); font-size: 0.85rem; }
.ds-ai__test { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; font-size: 0.9rem; font-weight: 600; }
.ds-ai__test.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ai__test.is-bad { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__paused { display: flex; gap: 0.6rem; align-items: center; padding: 0.7rem 0.9rem; border-radius: 0.8rem; background: var(--ai-warn-soft); color: var(--ai-warn); font-size: 0.9rem; }
.ds-ai__paused b { padding: 0.1rem 0.5rem; border-radius: 999px; background: #f0a93b; color: #fff; font-size: 0.75rem; }
.ds-ai__pill { padding: 0.15rem 0.6rem; border-radius: 999px; font-size: 0.75rem !important; font-weight: 700; }
.ds-ai__pill.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok) !important; }
.ds-ai__pill.is-off { background: var(--ai-warn-soft); color: var(--ai-warn) !important; }
/* settings */
.ds-ai-set { gap: 1rem; }
.ds-ai-set__steps { margin: 0; padding-left: 1.2rem; display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.9rem; }
.ds-ai-set__steps a, .ds-ai-set__notes a { color: var(--ai-violet); font-weight: 700; }
.ds-ai-set__key { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-ai-set__key input { flex: 1 1 18rem; min-width: 0; height: 2.6rem; padding: 0 0.8rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); font-family: ui-monospace, monospace; }
.ds-ai-set__feat { display: grid; grid-template-columns: auto 1fr auto; gap: 0.8rem; align-items: start; padding: 0.75rem 0; border-top: 1px solid var(--ai-line); cursor: pointer; }
.ds-ai-set__feat input { margin-top: 0.25rem; }
.ds-ai-set__feat > span:nth-child(2) { display: flex; flex-direction: column; gap: 0.15rem; }
.ds-ai-set__feat small { font-size: 0.85rem; color: var(--ai-muted); }
.ds-ai-set__feat em { font-style: normal; font-size: 0.75rem; font-weight: 700; color: var(--ai-violet); }
.ds-ai-set__use { display: flex; flex-direction: column; align-items: flex-end; font-variant-numeric: tabular-nums; }
.ds-ai-set__use small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ai-set__save { display: flex; justify-content: flex-end; }
.ds-ai-set__spend { display: flex; flex-direction: column; gap: 0.4rem; }
.ds-ai-set__spend i { display: block; height: 0.5rem; border-radius: 999px; background: var(--ai-raised); overflow: hidden; }
.ds-ai-set__spend s { display: block; height: 100%; background: var(--ai-ok); border-radius: 999px; text-decoration: none; }
.ds-ai-set__spend s.is-bad { background: var(--ai-bad); }
.ds-ai-set__notes { margin: 0; padding-left: 1.2rem; display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.9rem; }
.ds-ai-set code, .ds-ai-set__steps code { font-size: 0.85em; padding: 0.05rem 0.3rem; border-radius: 0.3rem; background: var(--ai-raised); }
/* ask */
.ds-ai__chat { padding: 0; gap: 0; min-height: 34rem; }
.ds-ai__msgs { flex: 1; max-height: 60vh; min-height: 22rem; overflow: auto; padding: 1.2rem 1.4rem; display: flex; flex-direction: column; gap: 0.8rem; }
.ds-ai__hello { margin: auto; text-align: center; display: flex; flex-direction: column; gap: 0.3rem; color: var(--ai-muted); }
.ds-ai__hello b { font-size: 1.1rem; color: var(--ai-text); }
.ds-ai__msg { align-self: flex-start; max-width: 46rem; padding: 0.7rem 0.95rem; border-radius: 1rem 1rem 1rem 0.25rem; background: var(--ai-raised); font-size: 0.95rem; line-height: 1.55; }
.ds-ai__msg.is-me { align-self: flex-end; background: var(--ds-navy); color: #fff; border-radius: 1rem 1rem 0.25rem 1rem; }
.ds-ai__typing { align-self: flex-start; align-items: center; gap: 0.3rem; padding: 0.6rem 0.9rem; border-radius: 1rem; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.85rem; }
.ds-ai__typing i { width: 0.4rem; height: 0.4rem; border-radius: 50%; background: var(--ai-violet); animation: ds-ai-dot 1s infinite; }
.ds-ai__typing i:nth-child(2) { animation-delay: 0.15s; } .ds-ai__typing i:nth-child(3) { animation-delay: 0.3s; }
.ds-ai__typing span { margin-left: 0.3rem; }
@keyframes ds-ai-dot { 0%, 80%, 100% { opacity: 0.25; } 40% { opacity: 1; } }
.ds-ai__ask { border-top: 1px solid var(--ai-line); padding: 0.8rem 1rem 1rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-ai__chips { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-ai__chips button { height: 1.9rem; padding: 0 0.75rem; border-radius: 999px; background: var(--ai-violet-soft); color: var(--ai-violet-text); font-size: 0.8rem; font-weight: 700; }
.ds-ai__chips button.is-plain { background: var(--ai-raised); color: var(--ai-muted); }
.ds-ai__askrow { display: flex; gap: 0.5rem; }
.ds-ai__askrow input, .ds-ai__text, .ds-ai__select { flex: 1; min-width: 0; height: 2.75rem; padding: 0 0.9rem; border-radius: 0.7rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); font-size: 0.95rem; }
.ds-ai__text { height: auto; padding: 0.7rem 0.9rem; line-height: 1.5; resize: vertical; }
.ds-ai__select { flex: 0 1 14rem; height: 2.2rem; }
/* manifest */
.ds-ai__upload { max-width: 44rem; }
.ds-ai__upload select { height: 2.6rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); padding: 0 0.7rem; }
.ds-ai__drop { display: flex; flex-direction: column; align-items: center; gap: 0.3rem; padding: 1.6rem 1rem; border-radius: 0.9rem; background: var(--ai-raised); box-shadow: inset 0 0 0 1.5px dashed var(--ai-line); border: 1.5px dashed #c9d3db; cursor: pointer; text-align: center; }
.ds-ai__drop input { max-width: 100%; font-size: 0.85rem; }
.ds-ai__drop small { color: var(--ai-muted); }
.ds-ai__table { overflow: auto; max-height: 62vh; border-radius: 0.7rem; box-shadow: 0 0 0 1px var(--ai-line); }
.ds-ai__tr { display: grid; grid-template-columns: 2rem 7rem minmax(10rem, 1.2fr) minmax(14rem, 2fr) 8rem 5rem minmax(12rem, 1.4fr); gap: 0.6rem; align-items: start; padding: 0.55rem 0.8rem; border-top: 1px solid var(--ai-line); font-size: 0.83rem; min-width: 64rem; }
.ds-ai__tr.is-head { position: sticky; top: 0; z-index: 1; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); border-top: 0; }
.ds-ai__tr small { display: block; color: var(--ai-muted); font-size: 0.73rem; }
.ds-ai__tr.is-off { opacity: 0.55; }
.ds-ai__tr.is-warn { background: var(--ai-warn-soft); }
.ds-ai__notes { display: flex; flex-direction: column; gap: 0.2rem; align-items: flex-start; }
.ds-ai__notes .ds-ai__tag { white-space: normal; }
.ds-ai__foot { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; }
.ds-ai__foot > span { flex: 1 1 20rem; font-size: 0.85rem; color: var(--ai-muted); }
/* risky */
.ds-ai__score { width: 3rem; height: 3rem; flex: none; border-radius: 0.8rem; display: grid; place-items: center; font-weight: 900; font-size: 0.9rem; background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ai__score.is-high { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__why { margin: 0; padding-left: 1.1rem; display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.88rem; }
.ds-ai__label { font-size: 0.85rem; }
.ds-ai__btn { display: inline-flex; align-items: center; justify-content: center; height: 2.25rem; padding: 0 0.9rem; border-radius: 0.55rem; font-weight: 700; font-size: 0.875rem; text-decoration: none; }
.ds-ai__btn.is-green { background: var(--ai-ok); color: #fff; }
/* alerts */
.ds-ai__alert { display: flex; gap: 0.85rem; align-items: flex-start; padding: 0.9rem 0.2rem; border-top: 1px solid var(--ai-line); }
.ds-ai__alert:first-child { border-top: 0; }
.ds-ai__alert-ic { width: 2.5rem; height: 2.5rem; flex: none; border-radius: 0.75rem; display: grid; place-items: center; font-size: 1.1rem; background: var(--ai-blue-soft); }
.ds-ai__alert.is-high .ds-ai__alert-ic { background: var(--ai-bad-soft); }
.ds-ai__alert.is-mid .ds-ai__alert-ic { background: var(--ai-warn-soft); }
.ds-ai__alert-act { display: flex; flex-direction: column; gap: 0.35rem; align-items: stretch; width: 9rem; flex: none; }
.ds-ai__alert-act small { color: var(--ai-muted); font-size: 0.75rem; text-align: center; }
/* insights */
.ds-ai__bars { display: flex; align-items: flex-end; gap: 0.35rem; height: 13rem; padding-top: 0.5rem; overflow-x: auto; }
.ds-ai__barcol { flex: 1 0 2.4rem; display: flex; flex-direction: column; align-items: center; justify-content: flex-end; gap: 0.3rem; height: 100%; }
.ds-ai__barcol em { font-style: normal; font-size: 0.68rem; font-weight: 700; color: var(--ai-muted); font-variant-numeric: tabular-nums; }
.ds-ai__barcol i { position: relative; display: block; width: 1.3rem; border-radius: 0.3rem 0.3rem 0 0; min-height: 2px; }
.ds-ai__barcol i.is-past { background: #c9d3db; }
.dark .ds-ai__barcol i.is-past { background: #3a4f5f; }
.ds-ai__barcol i.is-next { background: #e9b730; }
.ds-ai__barcol i s { position: absolute; left: -0.25rem; right: -0.25rem; height: 2px; background: var(--ai-text); opacity: 0.55; }
.ds-ai__barcol small { font-size: 0.66rem; color: var(--ai-muted); white-space: nowrap; }
/* driver app + scan app */
.ds-dr__risk { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.7rem 0.85rem; border-radius: 0.9rem; background: rgb(240 169 59 / 0.14); box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.4); color: #f3c98a; font-size: 0.82rem; line-height: 1.45; }
.ds-dr__risk b { color: #ffd28f; font-size: 0.85rem; }
.ds-dr__voice { display: flex; align-items: center; gap: 0.8rem; padding: 0.6rem 0.7rem; border-radius: 1rem; background: rgb(108 85 217 / 0.16); }
.ds-dr__voice button { width: 3.2rem; height: 3.2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #8b78ff; color: #fff; }
.ds-dr__voice button.is-on { background: #ff6b5e; animation: ds-ai-pulse 1s infinite; }
.ds-dr__voice button svg { width: 1.5rem; height: 1.5rem; }
.ds-dr__voice > span { display: flex; flex-direction: column; gap: 0.1rem; min-width: 0; }
.ds-dr__voice b { font-size: 0.9rem; } .ds-dr__voice small { font-size: 0.75rem; color: #c9c0ff; }
@keyframes ds-ai-pulse { 0% { box-shadow: 0 0 0 0 rgb(255 107 94 / 0.55); } 100% { box-shadow: 0 0 0 16px rgb(255 107 94 / 0); } }
.ds-sa__aiflag { position: relative; z-index: 6; display: flex; align-items: center; flex-wrap: wrap; gap: 0.6rem; margin: 0 0 0.6rem; padding: 0.7rem 0.8rem; border-radius: 1rem; background: rgb(108 85 217 / 0.2); box-shadow: inset 0 0 0 1px rgb(139 120 255 / 0.5); color: #eef3f6; }
.ds-sa__aiflag > span:nth-child(2) { flex: 1 1 10rem; display: flex; flex-direction: column; font-size: 0.85rem; }
.ds-sa__aiflag small { color: #c9c0ff; font-size: 0.75rem; }
.ds-sa__aiflag button { height: 2.3rem; padding: 0 0.8rem; border-radius: 0.7rem; background: #ff6b5e; color: #fff; font-weight: 800; font-size: 0.8rem; }
.ds-sa__aiflag button.is-plain { background: rgb(255 255 255 / 0.1); }
.ds-sa__aibadge { width: 1.8rem; height: 1.8rem; flex: none; border-radius: 0.55rem; display: grid; place-items: center; background: #8b78ff; color: #fff; font-size: 0.7rem; font-weight: 900; }
/* AI trip helper */
.ds-ai__plan { flex-direction: row; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.6rem; }
.ds-ai__plan > input { flex: 1 1 18rem; min-width: 0; height: 2.5rem; padding: 0 0.8rem; border-radius: 0.6rem; border: 0; background: var(--ai-raised); color: var(--ai-text); }
.ds-ai__date { display: flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__date input { height: 2.5rem; padding: 0 0.6rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); }
.ds-ai__split.is-trips { grid-template-columns: 20rem minmax(0, 1fr); }
@media (max-width: 1100px) { .ds-ai__split.is-trips { grid-template-columns: 1fr; } }
.ds-ai__tree { display: flex; flex-direction: column; gap: 0.7rem; max-height: 55vh; overflow: auto; }
.ds-ai__tree > div { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-ai__tree > div > b { font-size: 0.85rem; }
.ds-ai__tree small { color: var(--ai-muted); font-weight: 600; }
.ds-ai__tree span { display: flex; flex-direction: column; gap: 0.1rem; padding-left: 0.6rem; border-left: 2px solid var(--ai-line); font-size: 0.82rem; }
.ds-ai__tree span small { font-weight: 400; line-height: 1.45; }
.ds-ai__two.is-left > * { flex: 0 0 auto; }
.ds-ai__tripcol { display: flex; flex-direction: column; gap: 0.8rem; min-width: 0; }
.ds-ai__trips { display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: 0.8rem; }
.ds-ai__trip { display: flex; flex-direction: column; gap: 0.6rem; padding: 0.9rem; border-radius: 1rem; background: var(--ai-surf); box-shadow: 0 0 0 1px var(--ai-line); }
.ds-ai__trip.is-over { box-shadow: 0 0 0 1.5px var(--ai-bad); }
.ds-ai__select.is-full { flex: none; width: 100%; }
.ds-ai__dest { display: flex; align-items: center; gap: 0.5rem; font-size: 0.8rem; color: var(--ai-muted); }
.ds-ai__dest .ds-ai__select { flex: 1; }
.ds-ai__fill { display: flex; justify-content: space-between; font-size: 0.85rem; font-variant-numeric: tabular-nums; }
.ds-ai__meter { display: block; height: 0.45rem; border-radius: 999px; background: var(--ai-raised); overflow: hidden; }
.ds-ai__meter s { display: block; height: 100%; border-radius: 999px; background: var(--ai-ok); text-decoration: none; }
.ds-ai__meter s.is-warn { background: #e0a400; } .ds-ai__meter s.is-bad { background: var(--ai-bad); }
.ds-ai__place { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 0.45rem 0.65rem; border-radius: 0.6rem; background: var(--ai-raised); text-align: left; font-size: 0.85rem; color: var(--ai-text); }
.ds-ai__place:hover { box-shadow: inset 0 0 0 1px var(--ai-violet); }
.ds-ai__place > span:first-child { display: flex; flex-direction: column; min-width: 0; }
.ds-ai__place small { color: var(--ai-muted); font-size: 0.72rem; }
.ds-ai__place > span:last-child { color: var(--ai-muted); font-variant-numeric: tabular-nums; white-space: nowrap; }
.ds-ai__why1 { color: var(--ai-violet); font-size: 0.78rem; line-height: 1.4; }
.dark .ds-ai__why1 { color: #b9a8ff; }
.ds-ai__chipbtn { height: 1.9rem; padding: 0 0.7rem; border-radius: 999px; background: var(--ai-raised); font-size: 0.8rem; font-weight: 700; color: var(--ai-text); }
.ds-ai__chipbtn.is-prio { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ai__made { display: flex; align-items: center; gap: 0.8rem; }
.ds-ai__made > span:first-child { width: 2.6rem; height: 2.6rem; border-radius: 50%; background: var(--ai-ok); color: #fff; display: grid; place-items: center; font-size: 1.2rem; font-weight: 900; }
.ds-ai__made > span:last-child { display: flex; flex-direction: column; }
.ds-ai__made b { font-size: 1.15rem; } .ds-ai__made small { color: var(--ai-muted); }
.ds-ai__madeRow { display: grid; grid-template-columns: 8rem 9rem 1fr auto; gap: 0.8rem; align-items: center; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: var(--ai-raised); font-size: 0.9rem; }
.ds-ai__madeRow small { grid-column: 1 / -1; }
.ds-ai__card.ds-ai__foot { flex-direction: row; flex-wrap: wrap; align-items: center; }
.ds-ai__card.ds-ai__foot > span { flex: 1 1 20rem; }
/* Box aging */
.ds-ag .ds-ai__stats > button { text-align: left; background: var(--ai-surf); border-radius: 1rem; box-shadow: 0 0 0 1px var(--ai-line); padding: 0.85rem 1rem; display: flex; flex-direction: column; gap: 0.15rem; color: inherit; }
.ds-ag .ds-ai__stats > button:hover { box-shadow: 0 0 0 1.5px var(--ai-violet); }
.ds-ai__said > span:last-child > span { display: block; }
.ds-ag__table { padding: 0; gap: 0; overflow: auto; }
.ds-ag__tr { display: grid; grid-template-columns: minmax(15rem, 1.6fr) repeat(4, minmax(5rem, 1fr)) 6rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid var(--ai-line); min-width: 44rem; }
.ds-ag__tr.is-head { border-top: 0; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); }
.ds-ag__tr > span { display: flex; flex-direction: column; } .ds-ag__tr > span:not(:first-child) { align-items: center; }
.ds-ag__tr small { font-size: 0.75rem; color: var(--ai-muted); }
.ds-ag__cell { min-width: 3.4rem; height: 2rem; border-radius: 0.55rem; font-weight: 800; font-variant-numeric: tabular-nums; }
.ds-ag__cell.is-ok { background: var(--ai-ok-soft); color: var(--ai-ok); }
.ds-ag__cell.is-warn { background: var(--ai-warn-soft); color: var(--ai-warn); }
.ds-ag__cell.is-late { background: var(--ai-bad-soft); color: var(--ai-bad); }
.ds-ag__cell.is-zero { color: var(--ai-muted); opacity: 0.45; }
.ds-ag__cell.is-sel { box-shadow: 0 0 0 2px var(--ai-text); }
.ds-ag__late { text-align: right; font-size: 1.1rem; font-variant-numeric: tabular-nums; }
.ds-ag__box { display: grid; grid-template-columns: 6.5rem 1fr 4.5rem; gap: 0.6rem; align-items: center; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: var(--ai-raised); font-size: 0.85rem; }
.ds-ag__box > span:nth-child(2) { display: flex; flex-direction: column; min-width: 0; }
.ds-ag__box small { color: var(--ai-muted); font-size: 0.72rem; }
.ds-ag__age { display: flex; flex-direction: column; align-items: flex-end; font-weight: 800; font-variant-numeric: tabular-nums; }
.ds-ag__age.is-late { color: var(--ai-bad); } .ds-ag__age.is-warn { color: var(--ai-warn); } .ds-ag__age.is-ok { color: var(--ai-ok); }
.ds-ag__bar { display: grid; grid-template-columns: 1fr 10rem 4.5rem; gap: 0.6rem; align-items: center; font-size: 0.85rem; }
.ds-ag__bar small { color: var(--ai-muted); }
.ds-ag__bar i { display: flex; height: 0.6rem; border-radius: 999px; overflow: hidden; background: var(--ai-raised); }
.ds-ag__bar s { display: block; height: 100%; text-decoration: none; }
.ds-ag__bar s.is-ok { background: #34c38f; } .ds-ag__bar s.is-warn { background: #f0a93b; } .ds-ag__bar s.is-late { background: #d9534a; }
.ds-ag__bar b { text-align: right; font-size: 0.8rem; }
.ds-agl__tr { display: grid; grid-template-columns: minmax(14rem, 1.5fr) 6rem 9rem 9rem minmax(14rem, 2fr); gap: 0.7rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid var(--ai-line); min-width: 56rem; }
.ds-agl__tr.is-head { border-top: 0; background: var(--ai-raised); font-size: 0.75rem; font-weight: 700; color: var(--ai-muted); }
.ds-agl__tr.is-changed { background: var(--ai-warn-soft); }
.ds-agl__tr > span:first-child { display: flex; flex-direction: column; } .ds-agl__tr small { color: var(--ai-muted); font-size: 0.75rem; }
.ds-agl__num { display: flex; align-items: center; gap: 0.35rem; }
.ds-agl__num button { width: 1.7rem; height: 1.7rem; border-radius: 0.45rem; background: var(--ai-raised); font-weight: 800; }
.ds-agl__num b { min-width: 3.4rem; text-align: center; font-variant-numeric: tabular-nums; }
.ds-agl__why { font-size: 0.78rem; color: var(--ai-violet); line-height: 1.4; }
.dark .ds-agl__why { color: #b9a8ff; }
.ds-ai .ds-gm__field input { height: 2.4rem; padding: 0 0.7rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px var(--ai-line); background: var(--ai-surf); color: var(--ai-text); }
/* Install QR codes */
.ds-qr { display: flex; flex-direction: column; gap: 0.8rem; }
.ds-qr__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(24rem, 1fr)); gap: 1rem; }
.ds-qr.is-compact .ds-qr__grid { grid-template-columns: repeat(auto-fit, minmax(20rem, 1fr)); }
.ds-qr__card { display: flex; gap: 1rem; align-items: center; padding: 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; }
.dark .ds-qr__card { background: rgb(255 255 255 / 0.04); box-shadow: 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-qr__code { flex: none; padding: 10px; border-radius: 0.8rem; background: #fff; box-shadow: inset 0 0 0 1px #e6ebef; line-height: 0; }
.ds-qr__code svg { display: block; }
.ds-qr.is-off .ds-qr__code { opacity: 0.25; filter: grayscale(1); }
.ds-qr__info { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.5rem; }
.ds-qr__title { display: flex; align-items: center; gap: 0.6rem; }
.ds-qr__title img { width: 36px; height: 36px; border-radius: 9px; }
.ds-qr__title b { font-size: 1.1rem; }
.ds-qr__info small { color: #5b6b78; font-size: 0.82rem; line-height: 1.45; }
.dark .ds-qr__info small { color: #93a6b4; }
.ds-qr__link { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.4rem 0.4rem 0.7rem; border-radius: 0.6rem; background: #f3f5f7; }
.dark .ds-qr__link { background: rgb(255 255 255 / 0.06); }
.ds-qr__link code { flex: 1; min-width: 0; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-size: 0.8rem; }
.ds-qr__link button { padding: 0.25rem 0.6rem; border-radius: 0.45rem; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; font-size: 0.75rem; font-weight: 700; color: #0e2433; }
.ds-qr__info ol { margin: 0; padding-left: 1.1rem; font-size: 0.82rem; line-height: 1.6; }
.ds-qr__actions { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-qr__actions a { padding: 0.45rem 0.8rem; border-radius: 0.6rem; background: #eef1f4; color: #0e2433; font-size: 0.82rem; font-weight: 700; text-decoration: none; }
.ds-qr__actions a.is-main { background: #d4a72c; color: #1d1600; }
.dark .ds-qr__actions a:not(.is-main) { background: rgb(255 255 255 / 0.08); color: #e9eff3; }
.ds-qr__warn { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: #fde8e6; color: #8f2a22; font-size: 0.85rem; }
.ds-qr__warn.is-amber { background: #fff2d9; color: #7a5200; }
.ds-qr__ok { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.6rem; background: #e5f6ee; color: #0f5c3f; font-size: 0.85rem; }
.ds-qr__note { color: #8a99a5; font-size: 0.78rem; }
.ds-qr__hide { font-size: 0.8rem; font-weight: 700; color: #5b6b78; }
.ds-qr-set { display: flex; flex-direction: column; gap: 0.8rem; }
.ds-qr-set__base { display: flex; gap: 0.6rem; align-items: flex-end; flex-wrap: wrap; }
.ds-qr-set__base .ds-gm__field { flex: 1 1 24rem; }
.ds-qr-set__base input { height: 2.5rem; padding: 0 0.7rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; width: 100%; }
.ds-qr__info ol { list-style: decimal; }

/* ============================================================ Maps & routes */
.ds-mp { display: flex; flex-direction: column; gap: 1rem; }
.ds-mp__chain { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.6rem; }
.ds-mp__step { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.75rem; border-radius: 0.8rem; background: #f3f5f7; color: #5b6b78; }
.ds-mp__step.is-on { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__stephead { display: flex; align-items: center; gap: 0.5rem; font-size: 0.9rem; }
.ds-mp__stephead i { width: 1.5rem; height: 1.5rem; border-radius: 50%; display: inline-flex; align-items: center; justify-content: center; font-style: normal; font-size: 0.75rem; font-weight: 900; color: #fff; background: #c9d1d8; }
.ds-mp__step.is-on .ds-mp__stephead i { background: #17895e; }
.ds-mp__step strong { font-size: 0.85rem; }
.ds-mp__step small { font-size: 0.78rem; line-height: 1.4; opacity: .85; }
.ds-mp__warn { margin: 0; padding: 0.5rem 0.75rem; border-radius: 0.6rem; background: #fff1d6; color: #7a5200; font-size: 0.85rem; }
.ds-mp__providers { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.75rem; }
.ds-mp__provider { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.9rem; border-radius: 0.9rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e6ebef; text-align: left; }
.ds-mp__provider.is-picked { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-mp__provhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
.ds-mp__provhead em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; background: #eef1f4; color: #6b7b88; }
.ds-mp__provhead em.is-on { background: #17895e; color: #fff; }
.ds-mp__provider small { font-size: 0.8rem; color: #5b6b78; line-height: 1.45; }
.ds-mp__provider code { font-size: 0.75rem; color: #33424e; }
.ds-mp__keyrow { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-mp__keyrow input, .ds-mp__testaddr input, .ds-mp__starts input, .ds-mp__fix input { flex: 1; min-width: 12rem; height: 2.5rem; padding: 0 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.9rem; }
.ds-mp__testaddr { display: flex; align-items: center; gap: 0.6rem; font-size: 0.85rem; color: #5b6b78; }
.ds-mp__result { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fde8e6; color: #8c1d18; font-size: 0.85rem; }
.ds-mp__result.is-ok { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__two { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
.ds-mp__two.is-one { grid-template-columns: minmax(0, 40rem); }
.ds-mp__toggle { align-self: flex-start; height: 2.3rem; padding: 0 0.9rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.85rem; background: #eef1f4; color: #5b6b78; }
.ds-mp__toggle.is-on { background: #e5f6ee; color: #17895e; }
.ds-mp__starts { display: flex; flex-direction: column; gap: 0.45rem; }
.ds-mp__starts label { display: flex; align-items: center; gap: 0.6rem; font-size: 0.85rem; }
.ds-mp__starts label > span { width: 45%; font-weight: 700; }
.ds-mp__starts small { font-weight: 400; color: #8a99a5; }
.ds-mp__stats { display: flex; flex-wrap: wrap; gap: 0.5rem 1.5rem; font-size: 0.85rem; }
.ds-mp__stats small { color: #8a99a5; }
.ds-mp__fix { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-mp__fix > div { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.5rem 0.6rem; border-radius: 0.6rem; background: #f6f8fa; }
.ds-mp__fix > div > span { flex: 2; min-width: 14rem; display: flex; flex-direction: column; font-size: 0.85rem; }
.ds-mp__fix small { color: #6b7b88; }
.ds-mp__fix input { flex: 1; }

.ds-mp__badges { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-mp__badges > span:not(.ds-mp__badgeactions) { padding: 0.45rem 0.75rem; border-radius: 0.6rem; font-size: 0.82rem; font-weight: 700; background: #eef1f4; }
.ds-mp__badges .is-ok { background: #e5f6ee; color: #0f5c3f; }
.ds-mp__badges .is-ai { background: #f2efff; color: #4b3aa8; }
.ds-mp__badges .is-warn { background: #fff1d6; color: #7a5200; }
.ds-mp__badgeactions { margin-left: auto; display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-mp__truck { flex-direction: row; align-items: stretch; gap: 0; padding: 0.75rem; }
.ds-mp__cab { width: 4rem; border-radius: 1rem 0.3rem 0.3rem 1rem; background: #0e2433; color: #f6be00; font-size: 0.75rem; font-weight: 900; display: flex; align-items: center; justify-content: center; }
.ds-mp__zone { flex: 1; display: flex; flex-direction: column; justify-content: center; gap: 0.15rem; padding: 0.6rem 0.8rem; min-height: 4.5rem; box-shadow: inset -2px 0 0 #fff; }
.ds-mp__zone b { font-size: 0.9rem; }
.ds-mp__zone small { font-size: 0.75rem; opacity: .85; }
.ds-mp__zone.is-front { background: #e7f0fb; color: #1f5f9e; }
.ds-mp__zone.is-middle { background: #f2efff; color: #4b3aa8; }
.ds-mp__zone.is-back { background: #fff1d6; color: #8a5a00; }
.ds-mp__door { width: 3.5rem; display: flex; align-items: center; justify-content: center; font-size: 0.7rem; font-weight: 800; color: #6b7b88; border-left: 4px dashed #0e2433; }
.ds-mp__grid { display: grid; grid-template-columns: minmax(0, 1.1fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
.ds-mp__map { height: 30rem; border-radius: 0.8rem; overflow: hidden; background: #e8eef2; z-index: 0; }
.ds-mp__legend { margin: 0; display: flex; flex-wrap: wrap; gap: 0.4rem 1rem; font-size: 0.75rem; color: #5b6b78; }
.ds-mp__legend .is-ok { color: #17895e; } .ds-mp__legend .is-area { color: #9a6400; } .ds-mp__legend .is-prio { color: #b3261e; }
.ds-mp__stops { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-mp__stops li { display: grid; grid-template-columns: 1rem 1.8rem minmax(0, 1fr) auto auto auto auto; gap: 0.5rem; align-items: center; padding: 0.5rem 0.6rem; border-radius: 0.6rem; background: #f6f8fa; }
.ds-mp__stops li.is-over { box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-mp__grab { color: #a8b3bb; cursor: grab; }
.ds-mp__no { width: 1.7rem; height: 1.7rem; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 0.78rem; }
.ds-mp__who { font-size: 0.85rem; min-width: 0; }
.ds-mp__tags { display: flex; gap: 0.25rem; flex-wrap: wrap; margin-top: 0.15rem; }
.ds-mp__tags em { font-style: normal; padding: 0 0.45rem; border-radius: 999px; font-size: 0.68rem; font-weight: 800; }
.ds-mp__tags .is-prio { background: #fde8e6; color: #b3261e; }
.ds-mp__tags .is-warn, .ds-mp__tags .is-area { background: #fff1d6; color: #9a6400; }
.ds-mp__n { font-size: 0.8rem; white-space: nowrap; }
.ds-mp__spot { padding: 0.15rem 0.55rem; border-radius: 999px; font-size: 0.7rem; font-weight: 900; }
.ds-mp__spot.is-front { background: #e7f0fb; color: #1f5f9e; } .ds-mp__spot.is-middle { background: #f2efff; color: #4b3aa8; } .ds-mp__spot.is-back { background: #fff1d6; color: #8a5a00; }
.ds-mp__load { font-size: 0.75rem; font-weight: 800; color: #1f6fa5; white-space: nowrap; }
.ds-mp__updown { display: flex; flex-direction: column; }
.ds-mp__updown button { font-size: 0.6rem; line-height: 1; padding: 0.1rem 0.3rem; color: #6b7b88; }
.ds-mp__updown button:disabled { opacity: .25; }
.ds-map__pin { display: flex !important; align-items: center; justify-content: center; border-radius: 50%; color: #fff; font: 900 13px/1 Archivo, sans-serif; border: 3px solid #fff; box-shadow: 0 1px 4px rgb(0 0 0 / .35); background: #17895e; }
.ds-map__pin.is-area { background: #f0a93b; } .ds-map__pin.is-prio { background: #d9534a; }
.ds-map__pin.is-start { border-radius: 0.5rem; background: #0e2433; color: #f6be00; font-size: 11px; }
.dark .ds-mp__step, .dark .ds-mp__provider, .dark .ds-mp__stops li, .dark .ds-mp__fix > div { background: rgb(255 255 255 / 0.05); color: #e6edf3; box-shadow: none; }
.dark .ds-mp__step.is-on { background: rgb(23 137 94 / .2); color: #8ee0bd; }
.dark .ds-mp__provider.is-picked { box-shadow: inset 0 0 0 2px #d4a72c; }
.dark .ds-mp__keyrow input, .dark .ds-mp__testaddr input, .dark .ds-mp__starts input, .dark .ds-mp__fix input { background: rgb(255 255 255 / .06); color: #e6edf3; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .15); }
@media (max-width: 1024px) { .ds-mp__grid, .ds-mp__two, .ds-mp__chain, .ds-mp__providers { grid-template-columns: 1fr; } }

/* Load truck: what to load next, and "too early" */
.ds-ld__next { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.8rem 0.9rem; border-radius: 0.9rem; background: #eef4fb; box-shadow: inset 0 0 0 1px #c8dcf2; color: #0e2433; }
.ds-ld__next small { font-size: 0.72rem; font-weight: 800; letter-spacing: .04em; color: #1f5f9e; }
.ds-ld__next small b { padding: 0 0.4rem; border-radius: 999px; background: #1f5f9e; color: #fff; }
.ds-ld__next small b.is-middle { background: #4b3aa8; } .ds-ld__next small b.is-back { background: #8a5a00; }
.ds-ld__next strong { font-size: 1.15rem; }
.ds-ld__next > span { font-size: 0.85rem; opacity: .85; }
.ds-ld__bar { display: flex; gap: 0.25rem; margin-top: 0.2rem; }
.ds-ld__bar i { flex: 1; height: 0.45rem; border-radius: 999px; background: rgb(14 36 51 / .12); }
.ds-ld__bar i.is-done { background: #34c38f; } .ds-ld__bar i.is-now { background: #3b8fe0; }
.ds-ld__ends { display: flex; justify-content: space-between; font-size: 0.68rem; opacity: .7; }
.ds-ld__next.is-dark { position: absolute; top: calc(env(safe-area-inset-top) + 5.2rem); left: 1rem; right: 1rem; z-index: 3; background: rgb(10 18 25 / .82); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .35); color: #eef3f6; backdrop-filter: blur(8px); }
.ds-ld__next.is-dark small { color: #8cc4ff; }
.ds-ld__next.is-dark .ds-ld__bar i { background: rgb(255 255 255 / .14); }
.ds-ld__next.is-dark .ds-ld__bar i.is-done { background: #34c38f; } .ds-ld__next.is-dark .ds-ld__bar i.is-now { background: #8cc4ff; }
.ds-ld__early { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem 0.8rem; padding: 0.7rem 0.9rem; border-radius: 0.8rem; background: #fff1d6; color: #7a5200; font-size: 0.9rem; }
.ds-ld__kicker { display: block; font-size: 0.72rem; font-weight: 900; letter-spacing: .06em; color: #f3c98a; }
.ds-ld__spot { display: flex; align-items: baseline; gap: 0.6rem; padding: 0.55rem 0.8rem; border-radius: 0.8rem; background: rgb(140 196 255 / .14); color: #8cc4ff; }
.ds-ld__spot strong { font-size: 1.4rem; font-weight: 900; letter-spacing: .02em; }
.ds-ld__spot span { font-size: 0.85rem; color: #c9d5dc; }
.ds-ld__spot.is-middle { background: rgb(176 160 255 / .14); color: #c2b6ff; }
.ds-ld__spot.is-back { background: rgb(240 169 59 / .14); color: #f3c98a; }

/* Driver app: your stops and Navigate */
.ds-nav { display: contents; }
.ds-nav__next { display: flex; align-items: center; gap: 0.7rem; padding: 0.8rem 0.9rem; border-radius: 1rem; background: rgb(246 190 0 / .1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .35); }
.ds-nav__next > span { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-nav__next small { font-size: 0.75rem; color: #f6d36b; font-weight: 700; }
.ds-nav__next strong { font-size: 1rem; }
.ds-nav__next em { font-style: normal; font-size: 0.8rem; color: #a9b8c2; }
.ds-nav__next button { height: 2.5rem; padding: 0 1rem; border-radius: 0.7rem; background: var(--sa-gold, #f6be00); color: #0a1219; font-weight: 800; }
.ds-nav__row { gap: 0.7rem; }
.ds-nav__no { width: 2rem; height: 2rem; flex: none; border-radius: 50%; display: flex; align-items: center; justify-content: center; font-weight: 900; font-size: 0.85rem; background: rgb(255 255 255 / .1); }
.ds-nav__no.is-next { background: #f6be00; color: #0a1219; }
.ds-nav__no.is-prio { box-shadow: 0 0 0 2px #d9534a; }
.ds-nav__who { flex: 1; padding: 0; min-width: 0; display: flex; flex-direction: column; align-items: flex-start; text-align: left; }
.ds-nav__go { height: 2.1rem; padding: 0 0.75rem; border-radius: 0.6rem; background: rgb(140 196 255 / .14); color: #8cc4ff; font-size: 0.8rem; font-weight: 800; }
.ds-nav__hint { margin: 0; font-size: 0.78rem; color: #7f93a1; text-align: center; }
.ds-nav__hint button { color: #8cc4ff; font-weight: 700; }
.ds-nav__veil { position: fixed; inset: 0; z-index: 60; background: rgb(0 0 0 / .55); display: flex; align-items: flex-end; }
.ds-nav__sheet { width: 100%; max-width: 32rem; margin: 0 auto; padding: 1rem 1.1rem 1.6rem; border-radius: 1.6rem 1.6rem 0 0; background: #101c25; color: #eef3f6; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-nav__sheet > small { font-size: 0.75rem; color: #7f93a1; }
.ds-nav__sheet > strong { font-size: 1.3rem; }
.ds-nav__addr { font-size: 0.9rem; color: #c9d5dc; line-height: 1.45; }
.ds-nav__chips { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-nav__chips em { font-style: normal; padding: 0.2rem 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .08); font-size: 0.78rem; }
.ds-nav__ask { margin-top: 0.3rem; font-size: 0.85rem; }
.ds-nav__app { display: flex; align-items: center; gap: 0.75rem; height: 3.6rem; padding: 0 0.9rem; border-radius: 0.9rem; background: rgb(255 255 255 / .07); color: #fff; text-align: left; font-size: 1.2rem; }
.ds-nav__app > span { flex: 1; display: flex; flex-direction: column; font-size: 1rem; }
.ds-nav__app small { font-size: 0.75rem; color: #a9b8c2; }
.ds-nav__app i { width: 2.4rem; height: 2.4rem; flex: none; border-radius: 0.7rem; display: flex; align-items: center; justify-content: center; font-style: normal; font-weight: 900; font-size: 1.1rem; }
.ds-nav__app .is-waze { background: #33ccff; color: #0a1219; } .ds-nav__app .is-google { background: #fff; color: #1a73e8; } .ds-nav__app .is-apple { background: #e9eef2; color: #0e2433; }
.ds-nav__remember { display: flex; align-items: center; gap: 0.5rem; font-size: 0.82rem; color: #a9b8c2; }
.ds-nav__two { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-nav__soft { height: 2.8rem; border-radius: 0.8rem; background: rgb(140 196 255 / .12); color: #8cc4ff; font-weight: 800; font-size: 0.88rem; display: flex; align-items: center; justify-content: center; }
.ds-nav__soft.is-warn { background: rgb(240 169 59 / .14); color: #f3c98a; }
.ds-nav__back { display: flex; flex-direction: column; gap: 0.5rem; padding: 1rem; border-radius: 1.2rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
.ds-nav__back small { font-size: 0.78rem; font-weight: 800; color: #6fe0b5; }
.ds-nav__back strong { font-size: 1.2rem; }
.ds-nav__back > span { font-size: 0.85rem; color: #c9d5dc; }
.ds-nav__link { font-size: 0.8rem; color: #7f93a1; }

/* ============================================================ Truck tracking */
.ds-tm { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-tm__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-tm__tabs { display: inline-flex; gap: 0.25rem; padding: 0.25rem; border-radius: 0.75rem; background: #e6ebef; }
.ds-tm__tabs button { height: 2rem; padding: 0 0.9rem; border-radius: 0.55rem; font-size: 0.82rem; font-weight: 800; color: #5b6b78; }
.ds-tm__tabs button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 2px rgb(0 0 0 / .12); }
.ds-mp__badges .is-bad { background: #fde8e6; color: #8c1d18; }
.ds-tm__grid { display: grid; grid-template-columns: minmax(0, 1fr) 22rem; gap: 0.9rem; align-items: start; }
.ds-tm__map { height: 36rem; border-radius: 0.8rem; overflow: hidden; background: #e8eef2; z-index: 0; }
.ds-tm__map.is-small { height: 30rem; }
.ds-tm__side { display: flex; flex-direction: column; gap: 0.75rem; min-width: 0; }
.ds-tm__list { padding: 0.5rem; gap: 0.3rem; max-height: 22rem; overflow: auto; }
.ds-tm__row { display: flex; flex-direction: column; align-items: flex-start; gap: 0.15rem; width: 100%; padding: 0.55rem 0.65rem; border-radius: 0.6rem; background: #f6f8fa; text-align: left; }
.ds-tm__row.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-tm__row > span { display: flex; justify-content: space-between; gap: 0.5rem; width: 100%; font-size: 0.85rem; }
.ds-tm__row small { font-size: 0.75rem; color: #5b6b78; }
.ds-tm em.is-ok, .ds-tm em.is-warn, .ds-tm em.is-bad { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; white-space: nowrap; }
.ds-tm em.is-ok { background: #e5f6ee; color: #17895e; } .ds-tm em.is-warn { background: #fff1d6; color: #9a6400; } .ds-tm em.is-bad { background: #fde8e6; color: #b3261e; }
.ds-tm__cardhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 0.95rem; }
.ds-tm__crew { font-size: 0.82rem; color: #33424e; }
.ds-tm__facts { display: grid; grid-template-columns: 1fr 1fr; gap: 0.4rem; }
.ds-tm__facts span { display: flex; flex-direction: column; padding: 0.5rem 0.6rem; border-radius: 0.55rem; background: #f6f8fa; font-size: 0.72rem; color: #6b7b88; }
.ds-tm__facts b { font-size: 0.82rem; color: #0e2433; }
.ds-tm__btns { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-tm__replay { display: flex; align-items: center; gap: 0.7rem; padding: 0.2rem 0.3rem; }
.ds-tm__replay button { width: 2.1rem; height: 2.1rem; border-radius: 50%; background: #0e2433; color: #fff; flex: none; }
.ds-tm__replay input { flex: 1; accent-color: #1f6fa5; }
.ds-tm__replay small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__who { display: flex; align-items: center; gap: 0.8rem; }
.ds-tm__who b { font-size: 1.15rem; }
.ds-tm__who small { color: #5b6b78; font-size: 0.82rem; }
.ds-tm__who small b { font-size: 0.82rem; color: #0e2433; }
.ds-tm__icon { width: 3rem; height: 3rem; border-radius: 0.9rem; background: #0e2433; display: grid; place-items: center; font-size: 1.4rem; flex: none; }
.ds-tm__stats { display: grid; grid-template-columns: repeat(6, minmax(0, 1fr)); gap: 0.5rem; }
.ds-tm__stats.is-four { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.ds-tm__stats > span { padding: 0.65rem 0.8rem; gap: 0.1rem; }
.ds-tm__stats small { font-size: 0.72rem; color: #6b7b88; }
.ds-tm__stats b { font-size: 1.2rem; }
.ds-tm__stats b.is-ok { color: #17895e; }
.ds-tm__stats em { font-style: normal; font-size: 0.7rem; color: #8a99a5; }
.ds-tm__now { margin: 0; font-size: 0.85rem; line-height: 1.6; }
.ds-tm__events { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; }
.ds-tm__events li { display: grid; grid-template-columns: 2.6rem 0.8rem 1fr; gap: 0.5rem; align-items: start; min-height: 2rem; font-size: 0.8rem; line-height: 1.35; }
.ds-tm__events small { color: #6b7b88; font-size: 0.75rem; }
.ds-tm__events i { width: 0.7rem; height: 0.7rem; margin-top: 0.2rem; border-radius: 50%; background: #c9d1d8; box-shadow: 0 0 0 3px #fff; }
.ds-tm__events .is-start i { background: #0e2433; } .ds-tm__events .is-ok i { background: #17895e; } .ds-tm__events .is-warn i { background: #f0a93b; }
.ds-tm__events .is-bad i { background: #d9534a; } .ds-tm__events .is-now i { background: #1f6fa5; }
.ds-tm__table { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-tm__table > div { display: grid; grid-template-columns: 6rem 6rem 9rem 4rem 5rem 5.5rem minmax(0, 1fr) 5.5rem; gap: 0.5rem; align-items: center; padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.82rem; }
.ds-tm__table > div.is-head { background: none; font-size: 0.72rem; font-weight: 800; color: #6b7b88; padding-top: 0; padding-bottom: 0; }
.ds-tm__table > div.is-sel { box-shadow: inset 0 0 0 2px #1f6fa5; }
.ds-tm__table .is-ok { color: #17895e; font-weight: 800; } .ds-tm__table .is-warn { color: #9a6400; font-weight: 800; }
.ds-tm__table small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__table button { color: #1f6fa5; font-weight: 800; font-size: 0.8rem; }
.ds-tm__alerts { display: flex; flex-direction: column; gap: 0.45rem; }
.ds-tm__alerts > div { display: flex; align-items: center; gap: 0.7rem; flex-wrap: wrap; padding: 0.65rem 0.75rem; border-radius: 0.7rem; background: #f6f8fa; }
.ds-tm__aicon { font-size: 1.1rem; }
.ds-tm__atext { flex: 1; min-width: 14rem; display: flex; flex-direction: column; gap: 0.1rem; font-size: 0.85rem; }
.ds-tm__atext small { color: #5b6b78; font-size: 0.75rem; }
.ds-tm__when { color: #6b7b88; font-size: 0.75rem; white-space: nowrap; }
.ds-tm__alerts input { height: 2.1rem; min-width: 12rem; padding: 0 0.6rem; border-radius: 0.5rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.8rem; }
.ds-tm__srcs { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.4rem; }
.ds-tm__srcs label, .ds-tm__form label { display: flex; justify-content: space-between; align-items: center; gap: 0.6rem; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.85rem; }
.ds-tm__srcs small { color: #8a99a5; }
.ds-tm__srcs select, .ds-tm__form select, .ds-tm__form input { height: 2.1rem; padding: 0 0.5rem; border-radius: 0.5rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.82rem; }
.ds-tm__form .is-ok, .ds-tm__srcs .is-ok { color: #17895e; }
.ds-tm__link { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.75rem; border-radius: 0.7rem; background: #f3f5f7; font-size: 0.82rem; }
.ds-tm__link code { font-size: 0.75rem; word-break: break-all; }
.ds-tm__pin { display: flex !important; align-items: center; justify-content: center; border-radius: 999px; color: #fff; font: 900 12px/1 Archivo, sans-serif; border: 2px solid #fff; box-shadow: 0 1px 4px rgb(0 0 0 / .35); background: #0e2433; white-space: nowrap; }
.ds-tm__pin.is-done { background: #17895e; } .ds-tm__pin.is-mark { background: #f0a93b; }
.ds-tm__pin.is-start { border-radius: 0.5rem; color: #f6be00; font-size: 11px; }
.ds-tm__pin.is-truck { padding: 0 0.5rem; font-size: 12px; }
.ds-tm__pin.is-truck.is-warn { background: #9a6400; } .ds-tm__pin.is-truck.is-bad { background: #b3261e; }
.ds-tm__pin.is-truck.is-sel { box-shadow: 0 0 0 3px #f6be00, 0 2px 6px rgb(0 0 0 / .3); z-index: 1000 !important; }
.ds-tm__pin.is-ghost { background: #1f6fa5; font-size: 16px; }
.dark .ds-tm__row, .dark .ds-tm__facts span, .dark .ds-tm__table > div:not(.is-head), .dark .ds-tm__alerts > div, .dark .ds-tm__srcs label, .dark .ds-tm__form label, .dark .ds-tm__link { background: rgb(255 255 255 / .05); color: #e6edf3; }
.dark .ds-tm__facts b { color: #e6edf3; }
@media (max-width: 1100px) { .ds-tm__grid { grid-template-columns: 1fr; } .ds-tm__stats { grid-template-columns: repeat(3, 1fr); } .ds-tm__table > div { grid-template-columns: repeat(4, 1fr); } }

/* Driver app: tracking */
.ds-trk__ask { display: flex; flex-direction: column; gap: 0.7rem; margin: 0 0 1rem; padding: 1.2rem; border-radius: 1.5rem; background: rgb(140 196 255 / .07); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .25); }
.ds-trk__pin { width: 3.2rem; height: 3.2rem; border-radius: 1rem; background: rgb(140 196 255 / .14); display: grid; place-items: center; font-size: 1.5rem; }
.ds-trk__ask strong { font-size: 1.35rem; letter-spacing: -0.02em; }
.ds-trk__ask p { margin: 0; font-size: 0.9rem; color: #c9d5dc; line-height: 1.5; }
.ds-trk__ask ul { margin: 0; padding: 0; list-style: none; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-trk__ask li { display: flex; gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.8rem; background: rgb(255 255 255 / .05); font-size: 0.85rem; }
.ds-trk__ask li b { color: #6fe0b5; } .ds-trk__ask li i { color: #8cc4ff; font-style: normal; font-weight: 900; }
.ds-trk__ask small { font-size: 0.75rem; color: #7f93a1; text-align: center; }
.ds-trk__bar { display: flex; align-items: center; gap: 0.6rem; width: 100%; margin: 0 0 0.8rem; padding: 0.55rem 0.8rem; border-radius: 0.9rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .35); text-align: left; color: inherit; }
.ds-trk__bar i { width: 0.6rem; height: 0.6rem; flex: none; border-radius: 50%; background: #34c38f; box-shadow: 0 0 0 4px rgb(52 195 143 / .2); }
.ds-trk__bar > span { display: flex; flex-direction: column; }
.ds-trk__bar b { font-size: 0.82rem; } .ds-trk__bar small { font-size: 0.72rem; color: #a9b8c2; }
.ds-trk__bar.is-off { background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); }
.ds-trk__bar.is-off i { background: #f0a93b; box-shadow: 0 0 0 4px rgb(240 169 59 / .2); }

/* ============================================================ SMS + AI helpers */
.ds-sms__providers { grid-template-columns: repeat(4, minmax(0, 1fr)); }
.ds-sms__fields { display: grid; grid-template-columns: repeat(auto-fill, minmax(15rem, 1fr)); gap: 0.6rem; }
.ds-sms__fields label { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.8rem; font-weight: 700; }
.ds-sms__fields small { font-weight: 400; }
.ds-sms__fields small.is-ok { color: #17895e; font-weight: 700; }
.ds-sms__fields input, .ds-sms__fields select, .ds-sms__test input, .ds-sms__text { height: 2.5rem; padding: 0 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: inset 0 0 0 1px #dfe5ea; background: #fff; font-size: 0.88rem; font-weight: 400; }
.ds-sms__test { display: inline-flex; gap: 0.4rem; margin-left: auto; }
.ds-sms__grid { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.15fr); gap: 1rem; align-items: start; }
.ds-sms__kind { display: flex; align-items: center; gap: 0.7rem; padding: 0.65rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-sms__kind.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-sms__kind > small { color: #6b7b88; font-size: 0.75rem; white-space: nowrap; }
.ds-sms__kindtext { flex: 1; display: flex; flex-direction: column; text-align: left; font-size: 0.88rem; }
.ds-sms__kindtext small { color: #5b6b78; font-size: 0.75rem; }
.ds-sms__switch { width: 2.5rem; height: 1.5rem; flex: none; padding: 0.15rem; border-radius: 999px; background: #c9d1d8; display: flex; justify-content: flex-start; }
.ds-sms__switch.is-on { background: #17895e; justify-content: flex-end; }
.ds-sms__switch i { width: 1.2rem; height: 1.2rem; border-radius: 50%; background: #fff; box-shadow: 0 1px 2px rgb(0 0 0 / .2); }
.ds-sms__text { height: auto; padding: 0.7rem 0.8rem; line-height: 1.5; font-family: ui-monospace, Menlo, monospace; resize: vertical; width: 100%; }
.ds-sms__blanks { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-sms__blanks em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; background: #f2efff; color: #4b3aa8; font-size: 0.7rem; font-weight: 800; }
.ds-sms__ai { display: flex; flex-wrap: wrap; gap: 0.35rem; align-items: center; }
.ds-sms__ai button { height: 2.1rem; padding: 0 0.75rem; border-radius: 0.55rem; background: #f2efff; color: #4b3aa8; font-weight: 800; font-size: 0.8rem; }
.ds-sms__ai small { color: #6b7b88; font-size: 0.75rem; }
.ds-sms__ainote { display: flex; align-items: center; gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.65rem; background: #f2efff; color: #4b3aa8; font-size: 0.82rem; font-weight: 700; }
.ds-sms__ainote button { margin-left: auto; padding: 0.25rem 0.6rem; border-radius: 0.45rem; background: #fff; font-weight: 800; }
.ds-sms__checks { display: flex; flex-direction: column; gap: 0.3rem; }
.ds-sms__checks span { padding: 0.4rem 0.6rem; border-radius: 0.5rem; font-size: 0.8rem; }
.ds-sms__checks .is-ok { background: #e5f6ee; color: #0f5c3f; } .ds-sms__checks .is-warn { background: #fff1d6; color: #7a5200; }
.ds-sms__label { font-size: 0.82rem; margin-top: 0.3rem; }
.ds-sms__phone { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.8rem; border-radius: 1rem; background: #eef1f4; }
.ds-sms__phone small { text-align: center; font-size: 0.7rem; color: #6b7b88; }
.ds-sms__phone span { align-self: flex-start; max-width: 92%; padding: 0.6rem 0.75rem; border-radius: 1rem 1rem 1rem 0.3rem; background: #fff; font-size: 0.88rem; line-height: 1.45; color: #0e2433; }
.ds-sms__other { display: grid; grid-template-columns: 5rem 1fr; gap: 0.6rem; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; text-align: left; font-size: 0.8rem; }
.ds-sms__other span { color: #33424e; }
.ds-tm__stats.is-five { grid-template-columns: repeat(5, minmax(0, 1fr)); }
.ds-tm__stats b em { font-style: normal; font-size: 0.75rem; color: #6b7b88; font-weight: 400; }
.ds-tm__stats b.is-bad { color: #b3261e; }
.ds-tm__ainote { display: flex; flex-direction: column; gap: 0.1rem; margin-top: 0.3rem; padding: 0.5rem 0.65rem; border-radius: 0.55rem; background: #f2efff; color: #2c2470; font-size: 0.8rem; line-height: 1.45; }
.ds-tm__ainote small { color: #4b3aa8; font-weight: 800; font-size: 0.7rem; }
.ds-tm__aiacts { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-top: 0.25rem; }
.ds-tm__aiacts i { font-style: normal; padding: 0.15rem 0.5rem; border-radius: 0.4rem; background: #eef1f4; font-size: 0.72rem; font-weight: 700; }
.ds-tm__daytext { background: #f2efff; }
.ds-tm__daytext small { color: #4b3aa8; font-weight: 800; font-size: 0.75rem; }
.ds-tm__daytext p { margin: 0; font-size: 0.98rem; line-height: 1.55; color: #2c2470; }
.ds-tm__daygrid { display: grid; grid-template-columns: repeat(auto-fill, minmax(17rem, 1fr)); gap: 0.6rem; }
.ds-tm__daycard { display: flex; flex-direction: column; align-items: flex-start; gap: 0.25rem; padding: 0.8rem; border-radius: 0.9rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; text-align: left; }
.ds-tm__daycard.is-sel { background: #fff8e6; box-shadow: inset 0 0 0 2px #d4a72c; }
.ds-tm__daycard > span:first-child { display: flex; justify-content: space-between; width: 100%; }
.ds-tm__daycard small { color: #5b6b78; font-size: 0.78rem; }
.ds-tm__daycard em { font-style: normal; padding: 0.1rem 0.5rem; border-radius: 999px; font-size: 0.7rem; font-weight: 800; }
.ds-tm__daycard em.is-ok { background: #e5f6ee; color: #17895e; } .ds-tm__daycard em.is-mid { background: #eef4fb; color: #1f5f9e; } .ds-tm__daycard em.is-warn { background: #fff1d6; color: #9a6400; }
.ds-tm__daynums { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.25rem; width: 100%; margin-top: 0.2rem; }
.ds-tm__daynums i { font-style: normal; display: flex; flex-direction: column; padding: 0.35rem; border-radius: 0.45rem; background: #f6f8fa; font-size: 0.65rem; color: #6b7b88; }
.ds-tm__daynums b { font-size: 0.85rem; color: #0e2433; }
.ds-tm__aibox { margin: 0; display: flex; flex-direction: column; gap: 0.15rem; padding: 0.7rem 0.85rem; border-radius: 0.7rem; background: #f2efff; color: #2c2470; line-height: 1.55; }
.ds-tm__aibox small { color: #4b3aa8; font-weight: 800; font-size: 0.7rem; }
.ds-tm__goodbad { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-tm__goodbad span { display: flex; flex-direction: column; padding: 0.6rem 0.75rem; border-radius: 0.6rem; font-size: 0.82rem; line-height: 1.45; }
.ds-tm__goodbad .is-ok { background: #e5f6ee; color: #0f5c3f; } .ds-tm__goodbad .is-warn { background: #fff1d6; color: #7a5200; }
.dark .ds-sms__kind, .dark .ds-sms__other, .dark .ds-tm__daycard, .dark .ds-tm__daynums i { background: rgb(255 255 255 / .05); color: #e6edf3; box-shadow: none; }
.dark .ds-sms__fields input, .dark .ds-sms__fields select, .dark .ds-sms__test input, .dark .ds-sms__text { background: rgb(255 255 255 / .06); color: #e6edf3; }
@media (max-width: 1100px) { .ds-sms__grid, .ds-sms__providers { grid-template-columns: 1fr; } .ds-tm__stats.is-five { grid-template-columns: repeat(2, 1fr); } }

/* ============================== Help guide ============================== */
.ds-help { --h-ink: var(--ds-navy); --h-muted: #5b6b77; --h-card: #fff; --h-line: rgb(14 36 51 / 0.1); --h-soft: #f3f6f8; --h-accent: var(--ds-signal);
    display: flex; flex-direction: column; gap: 1rem; color: var(--h-ink); max-width: 60rem; }
.dark .ds-help { --h-ink: #e6edf3; --h-muted: #93a5b3; --h-card: #10283a; --h-line: rgb(255 255 255 / 0.09); --h-soft: rgb(255 255 255 / 0.04); }
.ds-help button { cursor: pointer; }
.ds-help__hero { display: flex; align-items: flex-start; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ds-help__hero h1 { font-size: 1.75rem; font-weight: 800; letter-spacing: -0.02em; line-height: 1.15; margin: 0; }
.ds-help__hero p { margin: 0.3rem 0 0; color: var(--h-muted); }
.ds-help__lang { display: inline-flex; padding: 0.2rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); flex: none; }
.ds-help__lang button { padding: 0.3rem 0.8rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; color: var(--h-muted); }
.ds-help__lang button.is-on { background: var(--ds-navy); color: #fff; }
.dark .ds-help__lang button.is-on { background: var(--ds-signal); color: #0e2433; }
.ds-help__search { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.4rem 0.4rem 0.9rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line), 0 6px 20px -12px rgb(14 36 51 / 0.35); }
.ds-help__search:focus-within { box-shadow: 0 0 0 2px var(--ds-signal), 0 6px 20px -12px rgb(14 36 51 / 0.35); }
.ds-help__search-icon { color: var(--h-muted); display: flex; }
.ds-help__search input { flex: 1; min-width: 0; border: 0; background: transparent; font-size: 1rem; padding: 0.55rem 0; color: inherit; outline: none; box-shadow: none; }
.ds-help__search input::-webkit-search-cancel-button { display: none; }
.ds-help__clear { width: 2rem; height: 2rem; border-radius: 50%; color: var(--h-muted); font-size: 1.2rem; }
.ds-help__ask { padding: 0.6rem 1.1rem; border-radius: 0.75rem; font-weight: 800; background: var(--ds-navy); color: #fff; white-space: nowrap; }
.dark .ds-help__ask { background: var(--ds-signal); color: #0e2433; }
.ds-help__tries { display: flex; flex-wrap: wrap; align-items: center; gap: 0.4rem; margin: -0.25rem 0 0; font-size: 0.85rem; color: var(--h-muted); }
.ds-help__tries button { padding: 0.3rem 0.7rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); color: var(--h-ink); }
.ds-help__tries button:hover { box-shadow: inset 0 0 0 1px var(--ds-signal); }
.ds-help__ai { display: flex; gap: 0.85rem; align-items: flex-start; padding: 1rem 1.1rem; border-radius: 1rem; background: linear-gradient(120deg, rgb(246 190 0 / 0.16), rgb(246 190 0 / 0.04)); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.45); }
.ds-help__ai.is-off { background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); }
.ds-help__ai-icon { font-size: 1.4rem; line-height: 1; }
.ds-help__ai strong { display: block; font-weight: 800; }
.ds-help__ai p { margin: 0.2rem 0 0; color: var(--h-muted); font-size: 0.9rem; }
.ds-help__answer { padding: 1rem 1.1rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); }
.ds-help__answer.is-ai { box-shadow: inset 4px 0 0 var(--ds-signal), 0 0 0 1px var(--h-line); }
.ds-help__answer small { font-size: 0.75rem; font-weight: 800; color: var(--h-muted); }
.ds-help__answer p { margin: 0.35rem 0 0.6rem; font-size: 1.02rem; line-height: 1.5; }
.ds-help__answer-open { font-weight: 800; color: var(--ds-navy); text-decoration: underline; text-underline-offset: 3px; text-align: left; }
.dark .ds-help__answer-open { color: var(--ds-signal); }
.ds-help__results, .ds-help__related { display: flex; flex-direction: column; gap: 0.4rem; }
.ds-help h3 { font-size: 0.85rem; font-weight: 800; color: var(--h-muted); margin: 0.25rem 0; }
.ds-help__muted { color: var(--h-muted); font-size: 0.9rem; margin: 0; }
.ds-help__row { display: flex; align-items: center; gap: 0.8rem; width: 100%; padding: 0.75rem 0.9rem; border-radius: 0.9rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); text-align: left; color: inherit; }
.ds-help__row:hover { box-shadow: 0 0 0 1px var(--ds-signal); }
.ds-help__row-icon { width: 2.25rem; height: 2.25rem; display: grid; place-items: center; border-radius: 0.7rem; background: var(--h-soft); flex: none; font-size: 1.1rem; }
.ds-help__row-text { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-help__row-text strong { font-weight: 750; }
.ds-help__row-text small { color: var(--h-muted); font-size: 0.82rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-help__row-n { font-size: 0.75rem; color: var(--h-muted); white-space: nowrap; }
.ds-help__chev { color: var(--h-muted); font-size: 1.2rem; }
.ds-help__topics { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.75rem; }
.ds-help__topic { padding: 1rem; border-radius: 1rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); }
.ds-help__topic h3 { display: flex; align-items: center; gap: 0.45rem; color: var(--h-ink); font-size: 0.95rem; margin: 0 0 0.5rem; }
.ds-help__topic h3 small { margin-left: auto; font-size: 0.75rem; color: var(--h-muted); font-weight: 700; }
.ds-help__topic ul { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; }
.ds-help__topic li button { width: 100%; text-align: left; padding: 0.35rem 0; font-size: 0.9rem; color: inherit; border-top: 1px solid var(--h-line); }
.ds-help__topic li:first-child button { border-top: 0; }
.ds-help__topic li button:hover { color: #b48800; }
.dark .ds-help__topic li button:hover { color: var(--ds-signal); }
.ds-help__bar { display: flex; align-items: center; gap: 0.6rem; }
.ds-help__bar > .ds-help__lang { margin-left: auto; }
.ds-help__bar-title { font-size: 1.15rem; font-weight: 800; }
.ds-help__back { font-weight: 800; color: var(--h-ink); padding: 0.35rem 0.2rem; }
.ds-help__x { width: 2.2rem; height: 2.2rem; border-radius: 50%; background: var(--h-soft); font-size: 1.3rem; line-height: 1; color: var(--h-ink); }
.ds-help__guide { display: flex; flex-direction: column; gap: 1rem; }
.ds-help__ghead { display: flex; align-items: flex-start; gap: 0.9rem; flex-wrap: wrap; }
.ds-help__ghead > div { flex: 1; min-width: 14rem; }
.ds-help__gicon { width: 3rem; height: 3rem; display: grid; place-items: center; border-radius: 0.9rem; font-size: 1.5rem; background: rgb(246 190 0 / 0.18); flex: none; }
.ds-help__ghead h2 { font-size: 1.45rem; font-weight: 800; letter-spacing: -0.015em; line-height: 1.2; margin: 0; }
.ds-help__ghead p { margin: 0.3rem 0 0; color: var(--h-muted); line-height: 1.5; }
.ds-help__doit { padding: 0.6rem 1rem; border-radius: 0.75rem; background: var(--ds-signal); color: #0e2433; font-weight: 800; white-space: nowrap; }
.ds-help__when, .ds-help__result { margin: 0; padding: 0.75rem 0.9rem; border-radius: 0.8rem; background: var(--h-soft); line-height: 1.5; }
.ds-help__when strong, .ds-help__result strong { display: block; font-size: 0.8rem; color: var(--h-muted); }
.ds-help__result { background: rgb(23 137 94 / 0.1); }
.ds-help__result strong { color: var(--ds-ok); }
.ds-help__steps { list-style: none; margin: 0; padding: 0; display: flex; flex-direction: column; gap: 0; }
.ds-help__steps li { display: flex; gap: 0.9rem; padding-bottom: 1.1rem; position: relative; }
.ds-help__steps li:not(:last-child)::before { content: ''; position: absolute; left: 0.95rem; top: 2.1rem; bottom: 0.2rem; width: 2px; background: var(--h-line); }
.ds-help__n { width: 1.9rem; height: 1.9rem; flex: none; display: grid; place-items: center; border-radius: 50%; background: var(--ds-navy); color: #fff; font-weight: 800; font-size: 0.9rem; }
.dark .ds-help__n { background: var(--ds-signal); color: #0e2433; }
.ds-help__steps strong { display: block; font-weight: 800; margin-top: 0.2rem; }
.ds-help__steps p { margin: 0.2rem 0 0; line-height: 1.55; max-width: 40rem; }
.ds-help__shot { display: block; width: fit-content; margin-top: 0.6rem; max-width: min(100%, 26rem); border-radius: 0.8rem; overflow: hidden; box-shadow: 0 0 0 1px var(--h-line), 0 8px 24px -14px rgb(0 0 0 / 0.5); }
.ds-help__shot img { display: block; max-width: 100%; max-height: 30rem; width: auto; height: auto; }
.ds-help__problems details { border-radius: 0.8rem; background: var(--h-card); box-shadow: 0 0 0 1px var(--h-line); margin-bottom: 0.4rem; }
.ds-help__problems summary { padding: 0.7rem 0.9rem; font-weight: 700; cursor: pointer; }
.ds-help__problems details p { margin: 0; padding: 0 0.9rem 0.8rem; line-height: 1.5; color: var(--h-muted); }
.ds-help__vote { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; padding-top: 0.75rem; border-top: 1px solid var(--h-line); font-size: 0.9rem; color: var(--h-muted); }
.ds-help__vote button { padding: 0.35rem 0.8rem; border-radius: 999px; background: var(--h-soft); box-shadow: inset 0 0 0 1px var(--h-line); color: var(--h-ink); font-weight: 700; }
.ds-help__center-link { margin-top: auto; padding-top: 0.75rem; font-weight: 800; font-size: 0.9rem; color: var(--h-muted); }
/* "?" in the top bar */
.ds-help-q { width: 2.1rem; height: 2.1rem; border-radius: 50%; display: grid; place-items: center; font-weight: 900; font-size: 1rem; color: var(--ds-navy); background: rgb(246 190 0 / 0.25); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.7); margin-right: 0.35rem; }
.ds-help-q:hover { background: var(--ds-signal); }
.dark .ds-help-q { color: var(--ds-signal); background: rgb(246 190 0 / 0.12); }
/* the panel that "?" opens */
.ds-help-drawer { position: fixed; inset: 0; z-index: 60; display: flex; justify-content: flex-end; }
.ds-help-drawer__shade { position: absolute; inset: 0; background: rgb(6 16 24 / 0.45); border: 0; }
.ds-help-drawer__panel { position: relative; width: min(30rem, 100%); max-width: none; height: 100%; overflow-y: auto; box-sizing: border-box; padding: 1.1rem 1.2rem 1.5rem; background: #f7f9fa; box-shadow: -20px 0 50px -20px rgb(0 0 0 / 0.45); animation: help-in .22s ease-out; }
.dark .ds-help-drawer__panel { background: #0b1c28; }
@keyframes help-in { from { transform: translateX(24px); opacity: 0; } to { transform: none; opacity: 1; } }
.ds-help-drawer__panel .ds-help__topics { grid-template-columns: 1fr; }
.ds-help-drawer__panel .ds-help__shot { max-width: 100%; }
/* Scan app and Driver app: the whole phone screen, dark like the apps */
.ds-help-drawer.is-phone .ds-help-drawer__panel { width: 100%; max-width: 34rem; margin: 0 auto; box-shadow: none; animation: sa-up .25s ease-out;
    padding: calc(env(safe-area-inset-top) + 1rem) 1.2rem calc(env(safe-area-inset-bottom) + 1.5rem);
    --h-ink: #eef3f6; --h-muted: #8fa3b1; --h-card: rgb(255 255 255 / 0.05); --h-line: rgb(255 255 255 / 0.08); --h-soft: rgb(255 255 255 / 0.05); }
.ds-help-drawer.is-phone { background: radial-gradient(120% 70% at 0% 0%, #15293a 0%, #0a1219 55%); justify-content: center; }
.ds-help-drawer.is-phone .ds-help-drawer__panel { background: transparent; }
.ds-help-drawer.is-phone .ds-help__lang button.is-on, .ds-help-drawer.is-phone .ds-help__ask, .ds-help-drawer.is-phone .ds-help__n { background: var(--ds-signal); color: #0a1219; }
.ds-help-drawer.is-phone .ds-help__answer-open { color: var(--ds-signal); }
.ds-help-drawer.is-phone .ds-help__search { box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.12); }
.ds-help-drawer.is-phone .ds-help__row, .ds-help-drawer.is-phone .ds-help__topic li button { min-height: 2.75rem; }
.ds-help-drawer.is-phone .ds-help__topic li button:hover { color: var(--ds-signal); }
.ds-help-drawer.is-phone .ds-help__row-text small { white-space: normal; }
.ds-sa__help { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; font-weight: 900; font-size: 1.05rem; color: var(--sa-gold); background: rgb(246 190 0 / 0.12); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); }
.ds-sa__hello .ds-sa__help { margin-left: auto; margin-right: -0.4rem; }
.ds-sa__title--help { flex-direction: row; align-items: center; justify-content: space-between; }
.ds-sa__title--help > span { display: flex; flex-direction: column; gap: 0.25rem; }
@media (max-width: 40rem) { .ds-help__row-n { display: none; } .ds-help__hero h1 { font-size: 1.45rem; } }
@media (prefers-reduced-motion: reduce) { .ds-help-drawer__panel { animation: none !important; } }

/* ------------------------------------------------------------------ Fuel (office) */
.ds-fu { display: flex; flex-direction: column; gap: 1rem; }
.ds-fu__top { display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 0.75rem; }
.ds-fu__month, .ds-fu__form select, .ds-fu__form input[type=text], .ds-fu__tr select, .ds-fu__tr input { height: 2.25rem; padding: 0 0.7rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; }
.dark .ds-fu__month, .dark .ds-fu__form select, .dark .ds-fu__form input[type=text], .dark .ds-fu__tr select, .dark .ds-fu__tr input { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-fu .ds-tm__stats em { display: block; }
.ds-fu .is-bad { color: #c8372d; }
.ds-fu .is-ok { color: #17895e; }
.dark .ds-fu .is-bad { color: #ff8a7e; }
.dark .ds-fu .is-ok { color: #4fd3a0; }
.ds-fu__alertbar { text-align: left; padding: 0.7rem 1rem; border-radius: 0.75rem; background: #fff4e0; color: #7a4a00; font-weight: 700; font-size: 0.88rem; }
.dark .ds-fu__alertbar { background: rgb(240 169 59 / .14); color: #f6c46b; }
.ds-fu__table { padding: 0.25rem 0; overflow-x: auto; }
.ds-fu__tr { display: grid; gap: 0.75rem; align-items: center; width: 100%; padding: 0.65rem 1rem; text-align: left; font-size: 0.88rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 40rem; }
.dark .ds-fu__tr { border-color: rgb(255 255 255 / .07); }
.ds-fu__tr.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
button.ds-fu__tr:hover { background: rgb(0 0 0 / .025); }
.dark button.ds-fu__tr:hover { background: rgb(255 255 255 / .03); }
.ds-fu__tr small { display: block; font-size: 0.74rem; color: #6b7b88; }
.ds-fu__tr.is-trucks { grid-template-columns: 2fr 1fr 1fr 1.2fr 1fr 1.6fr; }
.ds-fu__tr.is-weeks { grid-template-columns: 1fr 1fr 1fr; min-width: 0; }
.ds-fu__tr.is-vat { grid-template-columns: 0.7fr 2fr 1fr 1fr 1fr 1fr 1fr; }
.ds-fu__tr.is-set { grid-template-columns: 2fr 1fr 1fr 1fr; }
.ds-fu__chg { margin-left: 0.35rem; font-style: normal; font-size: 0.74rem; font-weight: 700; color: #6b7b88; }
.ds-fu__filter { margin: 0; font-size: 0.88rem; }
.ds-fu__filter button, .ds-fu__link { text-decoration: underline; color: #1d6fb8; }
.ds-fu__fills { display: flex; flex-direction: column; gap: 0.6rem; }
.ds-fu__fill { display: grid; grid-template-columns: 4.5rem 1fr auto; gap: 1rem; align-items: center; padding: 0.75rem 1rem; }
.ds-fu__photo { width: 4.5rem; height: 4.5rem; border-radius: 0.6rem; overflow: hidden; background: #eef2f5; display: grid; place-items: center; font-size: 0.7rem; color: #8a99a5; }
.dark .ds-fu__photo { background: rgb(255 255 255 / .05); }
.ds-fu__photo img { width: 100%; height: 100%; object-fit: cover; }
.ds-fu__fillmain { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-fu__fillmain small { color: #6b7b88; font-size: 0.78rem; }
.ds-fu__chips { display: flex; flex-wrap: wrap; gap: 0.3rem; margin-top: 0.2rem; }
.ds-fu__chips em, .ds-fu__line em { font-style: normal; font-size: 0.72rem; font-weight: 700; padding: 0.15rem 0.5rem; border-radius: 999px; background: #eef2f5; color: #3d4f5c; }
.dark .ds-fu__chips em, .dark .ds-fu__line em { background: rgb(255 255 255 / .06); color: #c9d5de; }
.ds-fu__chips em.is-bad, .ds-fu__line em.is-bad { background: #fde8e6; }
.ds-fu__chips em.is-ok, .ds-fu__line em.is-ok { background: #e2f5ec; }
.dark .ds-fu__chips em.is-bad, .dark .ds-fu__line em.is-bad { background: rgb(255 107 94 / .14); }
.dark .ds-fu__chips em.is-ok, .dark .ds-fu__line em.is-ok { background: rgb(52 195 143 / .14); }
.ds-fu__fillnums { display: flex; flex-direction: column; align-items: flex-end; gap: 0.1rem; font-size: 0.8rem; color: #6b7b88; }
.ds-fu__fillnums b { font-size: 1.05rem; color: inherit; }
.ds-fu__fillnums b { color: #0e2433; }
.dark .ds-fu__fillnums b { color: #e6edf3; }
.ds-fu__alerts { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-fu__alert { display: grid; grid-template-columns: 2.25rem 1fr auto; gap: 0.75rem; align-items: start; padding: 0.8rem 1rem; border-radius: 0.8rem; background: #fff8ec; box-shadow: inset 3px 0 0 #f0a93b; }
.ds-fu__alert.is-red { background: #fff1ef; box-shadow: inset 3px 0 0 #e0473b; }
.dark .ds-fu__alert { background: rgb(240 169 59 / .08); }
.dark .ds-fu__alert.is-red { background: rgb(255 107 94 / .09); }
.ds-fu__alert b { display: block; font-size: 0.9rem; }
.ds-fu__alert small { display: block; font-size: 0.8rem; color: #5b6b78; margin-top: 0.15rem; }
.dark .ds-fu__alert small { color: #a9b8c3; }
.ds-fu__alerticon { font-size: 1.25rem; line-height: 1.5rem; }
.ds-fu__when { white-space: nowrap; font-size: 0.74rem; color: #8a99a5; }
.ds-fu__two { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.4fr); gap: 1rem; align-items: start; }
.ds-fu__two > section, .ds-fu__steps > section { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.7rem; }
.ds-fu h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-fu__where { margin: 0; padding-left: 1.1rem; font-size: 0.82rem; list-style: disc; display: flex; flex-direction: column; gap: 0.2rem; }
.ds-fu__form { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-fu__form input[type=file] { font-size: 0.8rem; max-width: 100%; }
.ds-fu__form.is-stack { flex-direction: column; align-items: stretch; }
.ds-fu__form.is-stack label { display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.78rem; color: #6b7b88; }
.ds-fu__err { margin: 0; color: #c8372d; font-size: 0.8rem; }
.ds-fu__counts { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-fu__counts button { padding: 0.25rem 0.65rem; border-radius: 999px; font-size: 0.75rem; font-weight: 700; background: #eef2f5; color: #3d4f5c; }
.ds-fu__counts button.is-on { background: #0e2433; color: #fff; }
.dark .ds-fu__counts button { background: rgb(255 255 255 / .06); color: #c9d5de; }
.dark .ds-fu__counts button.is-on { background: #e6edf3; color: #0e2433; }
.ds-fu__lines { display: flex; flex-direction: column; max-height: 32rem; overflow-y: auto; }
.ds-fu__line { display: grid; grid-template-columns: 1fr auto auto; gap: 0.75rem; align-items: center; padding: 0.5rem 0; border-top: 1px solid rgb(0 0 0 / .06); font-size: 0.84rem; }
.dark .ds-fu__line { border-color: rgb(255 255 255 / .07); }
.ds-fu__line small { color: #6b7b88; font-size: 0.75rem; }
.ds-fu__prices { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-fu__prices span { display: flex; flex-direction: column; padding: 0.75rem; border-radius: 0.7rem; background: #f3f6f8; }
.dark .ds-fu__prices span { background: rgb(255 255 255 / .04); }
.ds-fu__prices small, .ds-fu__prices em { font-size: 0.74rem; color: #6b7b88; font-style: normal; }
.ds-fu__prices b { font-size: 1.4rem; }
.ds-fu__vat { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)) auto; gap: 0.6rem; align-items: stretch; }
.ds-fu__vat > span { padding: 0.7rem 0.9rem; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-fu__vat small, .ds-fu__vat em { font-size: 0.74rem; color: #6b7b88; font-style: normal; }
.ds-fu__vat b { font-size: 1.2rem; }
.ds-fu__vat > span.is-ok b { color: #17895e; }
.ds-fu__vat > span.is-bad b { color: #c8372d; }
.ds-fu__export { display: grid; place-items: center; padding: 0 1.1rem; border-radius: 0.75rem; background: #17895e; color: #fff; font-weight: 800; font-size: 0.88rem; }
.ds-fu__steps { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.8rem; align-items: start; }
.ds-fu__num { display: inline-grid; place-items: center; width: 1.5rem; height: 1.5rem; margin-right: 0.35rem; border-radius: 50%; background: #0e2433; color: #fff; font-size: 0.75rem; }
.dark .ds-fu__num { background: #e6edf3; color: #0e2433; }
.ds-fu__calc { display: grid; grid-template-columns: auto 1fr; gap: 0.35rem 0.75rem; margin: 0; font-size: 0.84rem; }
.ds-fu__calc dt { color: #6b7b88; }
.ds-fu__calc dd { margin: 0; text-align: right; }
.ds-fu__calc small { display: block; font-size: 0.7rem; color: #8a99a5; }
.ds-fu__big { margin: 0; font-size: 1.9rem; font-weight: 800; letter-spacing: -0.02em; }
.ds-fu__hint { margin: 0; padding: 0.5rem 0.7rem; border-radius: 0.6rem; background: #eef5fb; font-size: 0.8rem; }
.dark .ds-fu__hint { background: rgb(90 168 255 / .1); }
@media (max-width: 1100px) { .ds-fu__two, .ds-fu__steps { grid-template-columns: 1fr; } .ds-fu__vat { grid-template-columns: 1fr 1fr; } }
@media (max-width: 640px) { .ds-fu__fill { grid-template-columns: 3.5rem 1fr; } .ds-fu__fillnums { grid-column: 2; align-items: flex-start; } .ds-fu__photo { width: 3.5rem; height: 3.5rem; } }

/* ------------------------------------------------------------------ Fuel (Driver app) */
.ds-fd__home { display: grid; grid-template-columns: 2.6rem 1fr auto; gap: 0.8rem; align-items: center; padding: 0.85rem 1rem; border-radius: 1.2rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-fd__home > span:first-child { display: grid; place-items: center; width: 2.6rem; height: 2.6rem; border-radius: 0.8rem; background: rgb(246 190 0 / .14); font-size: 1.3rem; }
.ds-fd__home b { display: block; font-size: 1rem; }
.ds-fd__home small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-fd__top { display: grid; grid-template-columns: 2.5rem 1fr auto; gap: 0.75rem; align-items: center; }
.ds-fd__top > span:nth-child(2) { display: flex; flex-direction: column; }
.ds-fd__top small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-fd__top strong { font-size: 1.5rem; font-weight: 700; letter-spacing: -0.02em; }
.ds-fd__back { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; background: rgb(255 255 255 / .06); color: var(--sa-text); font-size: 1.6rem; line-height: 1; }
.ds-fd__dots { display: flex; gap: 0.3rem; }
.ds-fd__dots i { width: 0.5rem; height: 0.5rem; border-radius: 50%; background: rgb(255 255 255 / .15); }
.ds-fd__dots i.is-done { background: var(--sa-ok); }
.ds-fd__dots i.is-on { background: var(--sa-gold); width: 1.3rem; border-radius: 999px; }
.ds-fd__cash { padding: 0.75rem 0.95rem; border-radius: 1rem; background: rgb(52 195 143 / .1); font-size: 0.9rem; }
.ds-fd__cash small { display: block; color: var(--sa-muted); font-size: 0.76rem; margin-top: 0.15rem; }
.ds-fd__intro { display: flex; flex-direction: column; align-items: center; text-align: center; gap: 0.5rem; margin-top: 1.5rem; }
.ds-fd__intro strong { font-size: 1.35rem; }
.ds-fd__intro p { margin: 0; color: var(--sa-muted); font-size: 0.92rem; max-width: 26rem; }
.ds-fd__big { display: grid; place-items: center; width: 5rem; height: 5rem; border-radius: 50%; background: rgb(255 255 255 / .06); font-size: 2.3rem; }
.ds-fd__big.is-ok { background: rgb(52 195 143 / .16); color: var(--sa-ok); font-weight: 800; }
.ds-fd__tin { padding: 0.6rem 0.8rem; border-radius: 0.8rem; background: rgb(246 190 0 / .1); color: var(--sa-text) !important; }
.ds-fd__actions { display: flex; flex-direction: column; gap: 0.6rem; margin-top: auto; }
.ds-fd__actions .ds-sa__primary, .ds-fd__actions .ds-sa__secondary { width: 100%; }
.ds-fd__thumb { display: grid; grid-template-columns: 4rem 1fr; gap: 0.8rem; align-items: center; padding: 0.5rem; border-radius: 1rem; background: var(--sa-glass); color: var(--sa-muted); font-size: 0.85rem; }
.ds-fd__thumb img { width: 4rem; height: 4rem; object-fit: cover; border-radius: 0.65rem; }
.ds-fd__odo { width: 100%; max-height: 14rem; object-fit: cover; border-radius: 1rem; }
.ds-fd__warn { padding: 0.7rem 0.9rem; border-radius: 0.9rem; background: rgb(240 169 59 / .14); color: #f6c46b; font-size: 0.88rem; }
.ds-fd__warn.is-bad { background: rgb(255 107 94 / .15); color: #ff9d93; }
.ds-fd__seg { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 0.3rem; padding: 0.3rem; border-radius: 1rem; background: rgb(255 255 255 / .05); }
.ds-fd__seg button { height: 2.9rem; border-radius: 0.75rem; color: var(--sa-muted); font-weight: 700; }
.ds-fd__seg button.is-on { background: var(--sa-gold); color: #0a1219; }
.ds-fd__seg.is-small button { height: 2.3rem; padding: 0 0.8rem; font-size: 0.85rem; }
.ds-fd__form { display: grid; grid-template-columns: 1fr 1fr; gap: 0.6rem; }
.ds-fd__form label { display: flex; flex-direction: column; gap: 0.25rem; }
.ds-fd__form label.is-wide, .ds-fd__form .ds-sa__err { grid-column: 1 / -1; }
.ds-fd__form small { font-size: 0.76rem; color: var(--sa-muted); }
.ds-fd__form input { height: 3rem; padding: 0 0.85rem; border-radius: 0.85rem; border: 0; background: rgb(255 255 255 / .07); color: var(--sa-text); font-size: 1rem; color-scheme: dark; }
.ds-fd__form input:focus { outline: 2px solid var(--sa-gold); }
.ds-fd__form .is-total input { height: 3.4rem; font-size: 1.35rem; font-weight: 700; }
.ds-fd__ask { display: flex; align-items: center; justify-content: space-between; gap: 0.75rem; font-size: 0.9rem; }
.ds-fd__kml { display: grid; grid-template-columns: 1fr 1fr; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-fd__kml span { display: flex; flex-direction: column; padding: 0.8rem 1rem; }
.ds-fd__kml span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
.ds-fd__kml small { color: var(--sa-muted); font-size: 0.76rem; }
.ds-fd__kml b { font-size: 1.4rem; }
.ds-fd__btn { display: grid; place-items: center; margin-top: auto; }

/* ------------------------------------------------------------------ Warehouse sections, sets, truck waiting (Scan app) */
.ds-sx__tile { display: flex; flex-direction: column; align-items: center; gap: 0.15rem; padding: 0.9rem 1rem; border-radius: 1.2rem; background: var(--sx, #1d6fb8); color: #fff; text-align: center; animation: ds-sx-in .2s ease-out; }
.ds-sx__tile small { font-size: 0.8rem; font-weight: 700; opacity: .85; }
.ds-sx__tile strong { font-size: 3.6rem; line-height: 1; font-weight: 900; letter-spacing: -0.02em; }
.ds-sx__tile span { font-size: 1.05rem; font-weight: 800; }
.ds-sx__tile em { font-style: normal; font-size: 0.8rem; opacity: .9; }
.ds-sx__tile.is-truck strong { font-size: 3.6rem; letter-spacing: 0.02em; }
.ds-sx__setrows { list-style: none; margin: 0.25rem 0 0; padding: 0; display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.8rem; color: var(--sa-text); }
.ds-sx__setrows li { display: grid; grid-template-columns: 1.4rem 1fr; }
.ds-sx__setadd { margin-top: 0.35rem; min-height: 2.8rem; border-radius: 0.75rem; background: #f6be00; color: #0a1219; font-weight: 800; font-size: 0.9rem; padding: 0 0.8rem; }
.ds-sx__here { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 0.55rem 0.8rem; border-radius: 0.8rem; background: rgb(246 140 0 / .16); color: #ffd39a; font-size: 0.85rem; }
@keyframes ds-sx-in { from { transform: scale(.96); opacity: .4; } to { transform: none; opacity: 1; } }
@media (prefers-reduced-motion: reduce) { .ds-sx__tile { animation: none; } }
.ds-sx__set { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.7rem 0.9rem; border-radius: 1rem; background: rgb(255 255 255 / .06); font-size: 0.92rem; }
.ds-sx__set small { color: var(--sa-muted); font-size: 0.8rem; }
.ds-sx__set.is-done { background: rgb(52 195 143 / .14); }
.ds-sx__set.is-split { background: rgb(240 169 59 / .14); }
.ds-sx__set.is-split small { color: #f6c46b; }
.ds-sx__dots { display: flex; gap: 0.25rem; }
.ds-sx__dots i { flex: 1; max-width: 2.2rem; height: 0.4rem; border-radius: 999px; background: rgb(255 255 255 / .15); }
.ds-sx__dots i.is-on { background: var(--sa-ok); }
.ds-sx__link { align-self: center; padding: 0.35rem 0.6rem; color: var(--sa-gold); font-size: 0.88rem; font-weight: 700; text-decoration: underline; text-underline-offset: 3px; }
.ds-sx__team { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sx__team span { padding: 0.25rem 0.65rem; border-radius: 999px; background: rgb(255 255 255 / .06); font-size: 0.8rem; color: var(--sa-muted); }
.ds-sx__team span.is-me { color: var(--sa-gold); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .4); }
.ds-sx__team b { color: var(--sa-text); margin-left: 0.2rem; }
.ds-sx__truck { display: flex; flex-direction: column; gap: 0.5rem; padding: 0.75rem 0.9rem; border-radius: 1rem; background: rgb(232 89 12 / .16); box-shadow: inset 0 0 0 1px rgb(232 89 12 / .5); }
.ds-sx__truck.is-paused { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sx__truckhead { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 0.9rem; }
.ds-sx__truckhead button { padding: 0.3rem 0.6rem; border-radius: 0.6rem; background: rgb(255 255 255 / .1); color: var(--sa-text); font-size: 0.78rem; font-weight: 700; margin-left: 0.25rem; }
.ds-sx__truckn { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.4rem; font-size: 0.74rem; color: var(--sa-muted); }
.ds-sx__truckn b { display: block; font-size: 1.15rem; color: var(--sa-text); }
.ds-sx__picker { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem; border-radius: 1rem; background: rgb(255 255 255 / .05); }
.ds-sx__picker > button:not(.ds-sx__link) { display: flex; flex-direction: column; align-items: flex-start; padding: 0.65rem 0.8rem; border-radius: 0.8rem; background: rgb(255 255 255 / .07); color: var(--sa-text); text-align: left; }
.ds-sx__picker small, .ds-sx__picker p { color: var(--sa-muted); font-size: 0.8rem; margin: 0; }
.ds-sx__open { display: flex; flex-direction: column; gap: 0.6rem; width: 100%; padding: 0.9rem; border-radius: 1rem; background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); text-align: left; }
.ds-sx__open > small { color: var(--sa-muted); font-size: 0.78rem; }
.ds-sx__openrow { display: flex; flex-direction: column; gap: 0.35rem; font-size: 0.9rem; }
.ds-sx__miss { display: flex; flex-direction: column; gap: 0.3rem; padding: 0.5rem 0.6rem; border-radius: 0.7rem; background: rgb(255 255 255 / .05); }
.ds-sx__miss small { color: var(--sa-muted); }
.ds-sx__why { display: flex; flex-wrap: wrap; gap: 0.3rem; }
.ds-sx__why button { padding: 0.3rem 0.55rem; border-radius: 999px; background: rgb(255 255 255 / .08); color: var(--sa-muted); font-size: 0.74rem; font-weight: 700; }
.ds-sx__why button.is-on { background: var(--sa-gold); color: #0a1219; }

/* ------------------------------------------------------------------ Settings · Warehouse sections */
.ds-ws { display: flex; flex-direction: column; gap: 1rem; }
.ds-ws__top { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: flex-end; gap: 0.75rem; }
.ds-ws__wh { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.8rem; color: #6b7b88; }
.ds-ws__acts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-ws select, .ds-ws input[type=text], .ds-ws textarea { min-height: 2.25rem; padding: 0.35rem 0.6rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; width: 100%; box-sizing: border-box; }
.dark .ds-ws select, .dark .ds-ws input[type=text], .dark .ds-ws textarea { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-ws__list { padding: 0.25rem 0; overflow-x: auto; }
.ds-ws__row { display: grid; grid-template-columns: 7.5rem 1.2fr 0.9fr 1.3fr 2fr 4rem 2rem; gap: 0.6rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 62rem; }
.dark .ds-ws__row { border-color: rgb(255 255 255 / .07); }
.ds-ws__row.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
.ds-ws__code { display: grid; grid-template-columns: 2.6rem 1fr; gap: 0.3rem; align-items: center; }
.ds-ws__code input { text-align: center; font-weight: 900; font-size: 1.05rem !important; color: #fff !important; background: var(--c) !important; border-color: var(--c) !important; }
.ds-ws__code select { font-size: 0.7rem !important; padding: 0.2rem !important; }
.ds-ws__muted { color: #6b7b88; font-size: 0.8rem; margin: 0; }
.ds-ws__del { width: 2rem; height: 2rem; border-radius: 0.5rem; color: #c8372d; }
.ds-ws__del:hover { background: #fde8e6; }
.ds-ws__empty { padding: 1.25rem; display: flex; flex-direction: column; align-items: flex-start; gap: 0.75rem; }
.ds-ws__empty p { margin: 0; color: #6b7b88; }
.ds-ws__err { margin: 0.5rem 1rem; color: #c8372d; font-size: 0.85rem; }
.ds-ws__two { display: grid; grid-template-columns: 1fr 1fr; gap: 1rem; }
.ds-ws__box { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-ws__box h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-ws__toggle { display: flex; gap: 0.7rem; align-items: flex-start; cursor: pointer; }
.ds-ws__toggle input { margin-top: 0.25rem; width: 1.1rem; height: 1.1rem; }
.ds-ws__toggle small { display: block; color: #6b7b88; font-size: 0.8rem; margin-top: 0.15rem; }
@media (max-width: 900px) { .ds-ws__two { grid-template-columns: 1fr; } }
.ds-ws__result { display: flex; gap: 0.9rem; align-items: center; margin-top: 0.75rem; padding: 0.75rem 1rem; border-radius: 0.9rem; background: color-mix(in srgb, var(--c) 12%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 40%, transparent); }
.ds-ws__result > strong { display: grid; place-items: center; min-width: 3rem; height: 3rem; padding: 0 0.4rem; border-radius: 0.7rem; background: var(--c); color: #fff; font-size: 1.6rem; font-weight: 900; }
.ds-ws__result small { display: block; color: #6b7b88; font-size: 0.8rem; }

/* ------------------------------------------------------------------ Sea shipments, wrong hub & returns */
.ds-sp { display: flex; flex-direction: column; gap: 1rem; }
.ds-sp h3 { margin: 0; font-size: 0.98rem; font-weight: 800; }
.ds-sp select, .ds-sp input[type=text], .ds-sp input[type=number], .ds-sp input[type=date] { min-height: 2.25rem; padding: 0.35rem 0.6rem; border-radius: 0.55rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.85rem; color: inherit; box-sizing: border-box; }
.dark .ds-sp select, .dark .ds-sp input[type=text], .dark .ds-sp input[type=number], .dark .ds-sp input[type=date] { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-sp__new { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.6rem; }
.ds-sp__newrow { display: flex; flex-wrap: wrap; gap: 0.5rem; align-items: center; }
.ds-sp__newrow select, .ds-sp__newrow input { flex: 1 1 12rem; }
.ds-sp__err { margin: 0; color: #c8372d; font-size: 0.85rem; }
.ds-sp__filter { display: flex; gap: 0.35rem; }
.ds-sp__filter button { padding: 0.35rem 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; background: #eef2f5; color: #3d4f5c; }
.ds-sp__filter button.is-on { background: #0e2433; color: #fff; }
.dark .ds-sp__filter button { background: rgb(255 255 255 / .06); color: #c9d5de; }
.dark .ds-sp__filter button.is-on { background: #e6edf3; color: #0e2433; }
.ds-sp__list { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-sp__item { display: grid; grid-template-columns: 2.5rem 1fr auto auto; gap: 1rem; align-items: center; padding: 0.8rem 1rem; }
.ds-sp__icon { font-size: 1.5rem; }
.ds-sp__main { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-sp__main small, .ds-sp__nums small { color: #6b7b88; font-size: 0.78rem; }
.ds-sp__bar { display: flex; gap: 0.2rem; margin-top: 0.25rem; max-width: 20rem; }
.ds-sp__bar i { flex: 1; height: 0.35rem; border-radius: 999px; background: #dfe5ea; }
.ds-sp__bar i.is-done { background: #17895e; }
.ds-sp__bar i.is-now { background: #f6be00; }
.dark .ds-sp__bar i { background: rgb(255 255 255 / .1); }
.ds-sp__nums { display: flex; flex-direction: column; align-items: flex-end; }
.ds-sp__nums b { font-size: 1.2rem; }
.ds-sp__state { padding: 0.25rem 0.7rem; border-radius: 999px; font-size: 0.75rem; font-weight: 800; background: #eef5fb; color: #1d6fb8; white-space: nowrap; }
.ds-sp__state.is-received { background: #e2f5ec; color: #17895e; }
.ds-sp__state.is-preparing { background: #eef2f5; color: #3d4f5c; }
.ds-sp__steps { display: grid; grid-auto-flow: column; grid-auto-columns: 1fr; gap: 0.5rem; padding: 1rem; overflow-x: auto; }
.ds-sp__step { display: flex; flex-direction: column; gap: 0.3rem; min-width: 6rem; font-size: 0.85rem; color: #8a99a5; }
.ds-sp__step i { height: 0.4rem; border-radius: 999px; background: #dfe5ea; }
.ds-sp__step.is-done { color: inherit; }
.ds-sp__step.is-done i { background: #17895e; }
.ds-sp__step.is-now { color: inherit; }
.ds-sp__step.is-now i { background: #f6be00; }
.ds-sp__step small { font-size: 0.72rem; color: #8a99a5; }
.ds-sp__head { display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 0.75rem; }
.ds-sp__track { display: flex; gap: 0.75rem; align-items: center; font-size: 1rem; }
.ds-sp__track > span:first-child { font-size: 1.6rem; }
.ds-sp__track small { display: block; color: #6b7b88; font-size: 0.78rem; }
.ds-sp__acts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-sp__block { display: flex; flex-direction: column; gap: 0.25rem; padding: 0.7rem 1rem; border-radius: 0.75rem; background: #fff4e0; color: #7a4a00; font-size: 0.88rem; }
.dark .ds-sp__block { background: rgb(240 169 59 / .14); color: #f6c46b; }
.ds-sp__grid { display: grid; grid-template-columns: 1.4fr 1fr; gap: 1rem; align-items: start; }
.ds-sp__box { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.7rem; }
.ds-sp__nums4 { display: grid; grid-template-columns: repeat(4, 1fr); gap: 0.5rem; }
.ds-sp__nums4 span { display: flex; flex-direction: column; padding: 0.7rem; border-radius: 0.7rem; background: #f3f6f8; }
.dark .ds-sp__nums4 span { background: rgb(255 255 255 / .04); }
.ds-sp__nums4 small { font-size: 0.72rem; color: #6b7b88; }
.ds-sp__nums4 b { font-size: 1.4rem; }
.ds-sp__nums4 .is-bad b { color: #c8372d; }
.ds-sp__warn { margin: 0; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fde8e6; color: #a3281f; font-size: 0.85rem; }
.dark .ds-sp__warn { background: rgb(255 107 94 / .12); color: #ff9d93; }
.ds-sp__sets { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.85rem; padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: #eef5fb; }
.dark .ds-sp__sets { background: rgb(90 168 255 / .08); }
.ds-sp__dl { display: grid; grid-template-columns: 1fr auto; gap: 0.35rem 0.75rem; margin: 0; font-size: 0.88rem; }
.ds-sp__dl dt { color: #6b7b88; }
.ds-sp__dl dd { margin: 0; text-align: right; font-variant-numeric: tabular-nums; }
.ds-sp__perbox { display: flex; justify-content: space-between; align-items: baseline; margin: 0; padding: 0.7rem 0.9rem; border-radius: 0.7rem; background: #eef5fb; font-weight: 800; }
.ds-sp__perbox b { font-size: 1.4rem; }
.dark .ds-sp__perbox { background: rgb(90 168 255 / .08); }
.ds-sp__pics { display: flex; gap: 0.5rem; }
.ds-sp__pics a { display: flex; flex-direction: column; gap: 0.2rem; font-size: 0.72rem; color: #6b7b88; }
.ds-sp__pics img { width: 5rem; height: 5rem; object-fit: cover; border-radius: 0.6rem; }
.ds-sp__form { padding: 1rem 1.15rem; display: flex; flex-direction: column; gap: 0.8rem; }
.ds-sp__fields { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; }
.ds-sp__fields label { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; }
.ds-sp__fields .is-wide { grid-column: span 2; }
.ds-sp__fields input[type=file] { font-size: 0.78rem; }
.ds-sp__table { padding: 0.25rem 0; overflow-x: auto; }
.ds-sp__tr { display: grid; grid-template-columns: 1.4fr 1fr 1.6fr auto; gap: 0.8rem; align-items: center; padding: 0.7rem 1rem; border-top: 1px solid rgb(0 0 0 / .06); min-width: 46rem; font-size: 0.88rem; }
.dark .ds-sp__tr { border-color: rgb(255 255 255 / .07); }
.ds-sp__tr.is-head { border-top: 0; font-size: 0.72rem; font-weight: 700; color: #6b7b88; }
.ds-sp__tr > span { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-sp__tr small { color: #6b7b88; font-size: 0.76rem; }
.ds-sp__tr select { font-size: 0.75rem; min-height: 1.9rem; }
.ds-sp__tag { align-self: flex-start; font-style: normal; font-size: 0.72rem; font-weight: 800; padding: 0.15rem 0.55rem; border-radius: 999px; background: #eef2f5; color: #3d4f5c; }
.ds-sp__tag.is-bad { background: #fde8e6; color: #a3281f; }
.ds-sp__ok { color: #17895e; }
.ds-sp__btns { flex-direction: row !important; gap: 0.35rem; flex-wrap: wrap; justify-content: flex-end; }
.ds-sp__pad { padding: 1rem; }
.ds-sp__barrow { display: grid; grid-template-columns: 11rem 1fr 2.5rem; gap: 0.6rem; align-items: center; font-size: 0.86rem; }
.ds-sp__barrow i { height: 0.7rem; border-radius: 999px; background: #eef2f5; overflow: hidden; }
.ds-sp__barrow i b { display: block; height: 100%; background: #1d6fb8; border-radius: 999px; }
@media (max-width: 1000px) { .ds-sp__grid { grid-template-columns: 1fr; } .ds-sp__fields { grid-template-columns: 1fr 1fr; } .ds-sp__nums4 { grid-template-columns: 1fr 1fr; } }
.ds-sx__stop { margin: 0; padding: 0.7rem 0.9rem; border-radius: 0.9rem; background: rgb(255 107 94 / .15); color: #ff9d93; font-weight: 700; font-size: 0.9rem; text-align: left; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; min-width: 48rem; }
.ds-ws__row.is-view > span { display: flex; flex-direction: column; }
.ds-ws__badge { display: grid !important; place-items: center; width: 2.6rem; height: 2.6rem; border-radius: 0.6rem; background: var(--c); color: #fff; font-weight: 900; font-size: 1.15rem; }
.ds-ws__pad { padding: 1rem; }
.ds-ws__box input[type=text] { max-width: 22rem; }
.ds-sp__tr.is-cost { grid-template-columns: 1.6fr 1fr 1.2fr 1.2fr 1fr; min-width: 40rem; }
.ds-sp__barrow.is-plain { grid-template-columns: 1fr auto auto; }
/* ============================== Box sizes ============================== */
.ds-bx { display: flex; flex-direction: column; gap: 1rem; }
.ds-bx__head { display: flex; align-items: center; justify-content: space-between; gap: 1rem; flex-wrap: wrap; }
.ds-bx__head p { margin: 0; max-width: 46rem; color: var(--ds-steel); }
.ds-bx__switch { display: inline-flex; align-items: center; gap: 0.6rem; padding: 0.5rem 0.9rem 0.5rem 0.5rem; border-radius: 0.8rem; font-weight: 800; background: #fff; color: var(--ds-steel); box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.12); cursor: pointer; }
.ds-bx__switch i { position: relative; width: 2.4rem; height: 1.4rem; border-radius: 999px; background: #c7d0d7; }
.ds-bx__switch i::after { content: ''; position: absolute; top: 0.2rem; left: 0.2rem; width: 1rem; height: 1rem; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-bx__switch.is-on { background: #e7f5ee; color: #17694a; box-shadow: none; }
.ds-bx__switch.is-on i { background: var(--ds-ok); }
.ds-bx__switch.is-on i::after { left: 1.2rem; }
.ds-bx__two { display: grid; grid-template-columns: minmax(0, 1.25fr) minmax(0, 1fr); gap: 1rem; align-items: start; }
@media (max-width: 64rem) { .ds-bx__two { grid-template-columns: 1fr; } }
.ds-bx__types, .ds-bx__trucks, .ds-bx__same { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-bx__side { display: flex; flex-direction: column; gap: 1rem; }
.ds-bx__type { display: grid; grid-template-columns: minmax(0, 1fr) auto 4rem; align-items: center; gap: 0.75rem; padding: 0.7rem 0.8rem; border-radius: 0.8rem; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.08); }
.ds-bx__type.is-new { background: #fff8e0; box-shadow: inset 0 0 0 1px #f2dc8c; }
.ds-bx__type.is-plain { background: rgb(14 36 51 / 0.03); box-shadow: none; }
.ds-bx__name { display: flex; flex-direction: column; gap: 0.2rem; min-width: 0; }
.ds-bx__name > span:first-child { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; }
.ds-bx__name small { color: var(--ds-steel); font-size: 0.78rem; }
.ds-bx__tag { font-style: normal; font-size: 0.65rem; font-weight: 800; padding: 0.1rem 0.45rem; border-radius: 999px; }
.ds-bx__tag.is-base { background: var(--ds-navy); color: #fff; }
.ds-bx__tag.is-new { background: #fff1c2; color: #7a5600; }
.ds-bx__links { display: flex; gap: 0.75rem; }
.ds-bx__links button { font-size: 0.75rem; font-weight: 700; color: var(--ds-steel); text-decoration: underline; text-underline-offset: 2px; }
.ds-bx__step { display: inline-flex; align-items: center; gap: 0.35rem; }
.ds-bx__step button { width: 2rem; height: 2rem; border-radius: 0.5rem; background: rgb(14 36 51 / 0.07); font-weight: 800; font-size: 1.05rem; }
.ds-bx__step b { min-width: 2.2rem; text-align: center; font-size: 1.05rem; font-variant-numeric: tabular-nums; }
.ds-bx__step input { width: 4rem; text-align: center; padding: 0.3rem; border-radius: 0.5rem; border: 1px solid rgb(14 36 51 / 0.15); font-weight: 800; background: transparent; }
.ds-bx__pic { display: flex; align-items: flex-end; justify-content: center; height: 2.6rem; }
.ds-bx__pic i { display: block; border-radius: 4px; background: var(--ds-navy-3); }
.ds-bx__same > div, .ds-bx__trucks > div { display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0; border-top: 1px solid rgb(14 36 51 / 0.08); }
.ds-bx__same > div > span, .ds-bx__trucks > div > span:first-child { flex: 1; display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; }
.ds-bx__same small, .ds-bx__trucks small { color: var(--ds-steel); font-size: 0.78rem; }
.ds-bx__trucks small.ds-bx__past { color: #5b46c2; }
.ds-bx__ai { align-self: flex-start; padding: 0.55rem 0.9rem; border-radius: 0.7rem; font-weight: 800; background: #f1eefc; color: #3b2f7a; box-shadow: inset 0 0 0 1px #d9d1f7; }
.dark .ds-bx__type { box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.dark .ds-bx__type.is-new { background: rgb(246 190 0 / 0.08); }
.dark .ds-bx__switch { background: #10283a; }
.dark .ds-bx__step button { background: rgb(255 255 255 / 0.08); }
.dark .ds-bx__pic i { background: var(--ds-signal); }
.ds-sa__size { background: rgb(246 190 0 / 0.18) !important; color: #f6be00 !important; font-weight: 800; }
.ds-sa__count small.ds-sa__space { color: #f6be00; font-weight: 700; }
.ds-bx__note { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: #fff8e0; color: #7a5600; font-size: 0.9rem; }
.ds-bx__dims { display: flex; flex-wrap: wrap; align-items: center; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; margin-top: 0.25rem; }
.ds-bx__dims input { width: 3.6rem; height: 1.8rem; padding: 0 0.35rem; border-radius: 0.4rem; border: 1px solid #d5dde3; background: #fff; font-size: 0.78rem; color: inherit; }
.dark .ds-bx__dims input { background: #0b1d2a; border-color: rgb(255 255 255 / .12); }
.ds-bx__dims button { margin-left: 0.25rem; padding: 0.15rem 0.5rem; border-radius: 999px; background: #eef5fb; color: #1d6fb8; font-weight: 700; font-size: 0.72rem; }
.ds-sx__topup { display: flex; flex-direction: column; gap: 0.45rem; width: 100%; padding: 0.9rem; border-radius: 1rem; background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); text-align: left; }
.ds-sx__topup > small { color: var(--sa-muted); font-size: 0.78rem; }
.ds-sx__toprow { display: grid; grid-template-columns: 1fr auto; gap: 0.5rem; align-items: center; padding: 0.5rem 0.6rem; border-radius: 0.7rem; background: rgb(255 255 255 / .05); font-size: 0.86rem; }
.ds-sx__toprow small { display: block; color: var(--sa-muted); font-size: 0.76rem; }
.ds-sx__toprow button { padding: 0.35rem 0.7rem; border-radius: 0.6rem; background: var(--sa-ok); color: #0a1219; font-weight: 800; font-size: 0.78rem; }
.ds-sp__lines { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sp__line { display: inline-flex; align-items: center; gap: 0.35rem; padding: 0.3rem 0.4rem 0.3rem 0.7rem; border-radius: 999px; background: #eef2f5; font-size: 0.8rem; }
.dark .ds-sp__line { background: rgb(255 255 255 / .06); }
.ds-sp__x { width: 1.4rem; height: 1.4rem; border-radius: 50%; color: #c8372d; }
.ds-sp__search { display: flex; align-items: center; gap: 0.5rem; padding: 0 0.75rem; min-height: 2.6rem; border-radius: 0.7rem; box-shadow: inset 0 0 0 1.5px #0e2433; background: #fff; }
.dark .ds-sp__search { background: #0b1d2a; box-shadow: inset 0 0 0 1.5px rgb(255 255 255 / .3); }
.ds-sp__search input { flex: 1; border: 0 !important; box-shadow: none !important; background: transparent !important; outline: none; font-size: 0.92rem; padding: 0 !important; }
.ds-sp__search button { width: 1.5rem; height: 1.5rem; border-radius: 50%; background: #eef2f5; font-size: 0.7rem; }
.ds-sp__group { margin-top: 0.4rem; font-size: 0.72rem; color: #6b7b88; }
.ds-sp__pick { display: grid; grid-template-columns: 1.1rem 1fr auto; gap: 0.7rem; align-items: center; padding: 0.7rem 0.8rem; border-radius: 0.75rem; text-align: left; box-shadow: inset 0 0 0 1px #e6ebef; }
.dark .ds-sp__pick { box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.ds-sp__pick i { width: 1.1rem; height: 1.1rem; border-radius: 50%; box-shadow: inset 0 0 0 2px #b7c4cf; }
.ds-sp__pick.is-on { box-shadow: inset 0 0 0 2px #0e2433; background: #f3f6f8; }
.dark .ds-sp__pick.is-on { box-shadow: inset 0 0 0 2px #e6edf3; background: rgb(255 255 255 / .04); }
.ds-sp__pick.is-on i { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-sp__pick span { display: flex; flex-direction: column; }
.ds-sp__pick small { color: #6b7b88; font-size: 0.76rem; }
.ds-sp__pick em { font-style: normal; font-size: 0.78rem; font-weight: 800; color: #3d4f5c; }
.ds-sp__none { margin: 0; padding: 0.8rem; border-radius: 0.7rem; background: #f6f8fa; color: #5b6b78; font-size: 0.88rem; }
.dark .ds-sp__none { background: rgb(255 255 255 / .04); }
.ds-sp__lbl { display: flex; flex-direction: column; gap: 0.25rem; font-size: 0.75rem; color: #6b7b88; }
.ds-sp__tr.is-isl { grid-template-columns: 1.6fr 1fr 1.6fr 1.2fr; }
.ds-sp__way { justify-self: start; padding: 0.35rem 0.8rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; }
.ds-sp__way.is-sea { background: #0e2433; color: #fff; box-shadow: none; }
.dark .ds-sp__way.is-sea { background: #e6edf3; color: #0e2433; }
.ds-pt__q { font-size: 1.25rem; }
.ds-pt__count { display: grid; grid-template-columns: 3.5rem 1fr 3.5rem; gap: 0.8rem; align-items: center; padding: 1rem; border-radius: 1.3rem; background: rgb(255 255 255 / .05); }
.ds-pt__count button { height: 3.5rem; border-radius: 1rem; background: rgb(255 255 255 / .08); color: var(--sa-text); font-size: 1.6rem; }
.ds-pt__count input { width: 100%; text-align: center; border: 0; background: transparent; color: var(--sa-text); font-size: 3.2rem; font-weight: 800; font-variant-numeric: tabular-nums; outline: none; }
.ds-pt__hint { margin: 0; text-align: center; color: var(--sa-muted); font-size: 0.82rem; }

/* Sea shipment: one container, more hubs */
.ds-sp__stop { display: flex; align-items: center; gap: 0.6rem; padding: 0.55rem 0.7rem; border-radius: 0.75rem; background: rgb(127 147 161 / .1); }
.ds-sp__stop > span { flex: 1; display: flex; flex-direction: column; }
.ds-sp__stop small { color: rgb(107 123 136); font-size: 0.78rem; }
.ds-sp__stopn { width: 1.75rem; height: 1.75rem; flex: none; border-radius: 999px; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 0.85rem; }

/* Driver app · trip steps */
.ds-ts { display: flex; flex-direction: column; gap: 0.35rem; padding: 1rem 1.1rem; border-radius: 1.2rem; background: #1d3a52; color: #fff; margin-bottom: 0.75rem; }
.ds-ts small { opacity: .8; font-weight: 700; }
.ds-ts strong { font-size: 1.35rem; line-height: 1.2; }
.ds-ts span { font-size: 0.9rem; opacity: .92; }
.ds-ts .ds-sa__primary { margin-top: 0.5rem; }
.ds-ts--loading, .ds-ts--back { background: #8a5a00; }
.ds-ts--ready { background: #5b2f99; }
.ds-ts--closed { background: #0e2433; }
.ds-ts--next { background: #eef6ff; color: #1d5f99; }

/* Today's crew board (matches mockup boards 29 and 32) */
.ds-cb { display: flex; flex-direction: column; gap: 1.25rem; }
.ds-cb__groups { display: flex; flex-wrap: wrap; gap: 0.75rem; align-items: flex-start; }
.ds-cb__group { min-width: 18rem; flex: 0 1 auto; border-radius: 14px; background: #fff4d6; color: #6b4e00; }
.ds-cb__group.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-cb__group summary { display: flex; align-items: center; gap: 0.6rem; padding: 0.7rem 0.9rem; cursor: pointer; list-style: none; font-size: 0.9rem; }
.ds-cb__group summary::-webkit-details-marker { display: none; }
.ds-cb__gicon { font-size: 1rem; }
.ds-cb__gshow { margin-left: auto; font-size: 0.78rem; font-weight: 700; opacity: .75; }
.ds-cb__group[open] .ds-cb__gshow { visibility: hidden; }
.ds-cb__group ul { list-style: none; margin: 0; padding: 0 0.9rem 0.8rem; display: flex; flex-direction: column; gap: 0.35rem; max-height: 16rem; overflow: auto; }
.ds-cb__group li { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.45rem 0.6rem; border-radius: 10px; background: rgb(255 255 255 / .7); font-size: 0.85rem; }
.ds-cb__group li a, .ds-cb__group li button { flex: none; font-weight: 800; font-size: 0.8rem; color: #0e2433; }
.ds-cb__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(20rem, 1fr)); gap: 1.25rem; align-items: start; }
.ds-cb__card { display: flex; flex-direction: column; gap: 0.5rem; padding: 18px; border-radius: 20px; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); color: #0e2433; }
.ds-cb__card header { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 17px; }
.ds-cb__label, .ds-cb__muted, .ds-cb__note { color: #6b7b88; font-size: 0.8rem; margin: 0; }
.ds-cb__pill { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #e6f4ff; color: #1d5f99; white-space: nowrap; }
.ds-cb__pill.is-free, .ds-cb__pill.is-waiting, .ds-cb__pill.is-closed { background: #eef1f4; color: #33424e; }
.ds-cb__pill.is-loading, .ds-cb__pill.is-back { background: #fff0d1; color: #8a5a00; }
.ds-cb__pill.is-ready { background: #efe6fb; color: #5b2f99; }
.ds-cb__pill.is-road { background: #e6f6ef; color: #17895e; }
.ds-cb__count { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; }
.ds-cb__person { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; padding: 8px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-cb__person > span { display: flex; flex-direction: column; min-width: 0; }
.ds-cb__person b { font-size: 14px; }
.ds-cb__person small { color: #6b7b88; font-size: 12px; }
.ds-cb__person > button { color: #6b7b88; padding: 0 0.25rem; }
.ds-cb__person.is-inactive { background: #fff8ea; box-shadow: inset 0 0 0 1px #f39a1e; }
.ds-cb__none { color: #8a1f1f; font-size: 0.85rem; margin: 0; }
.ds-cb__add, .ds-cb__put { border: 0; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; background: transparent; color: #6b7b88; font-size: 13px; padding: 8px 12px; }
.ds-cb__put { padding: 6px 10px; flex: none; }
.ds-cb__same { align-self: flex-start; font-size: 13px; font-weight: 700; padding: 6px 12px; border-radius: 10px; background: #eef1f4; color: #33424e; }
.ds-cb__next { padding: 8px 12px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; box-shadow: inset 0 0 0 1px #9cc7f0; }
.dark .ds-cb__card { background: rgb(255 255 255 / .05); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); color: inherit; }
.dark .ds-cb__person { background: rgb(255 255 255 / .06); }
.dark .ds-cb__person.is-inactive { background: rgb(243 154 30 / .12); }
.dark .ds-cb__group li { background: rgb(255 255 255 / .5); }

/* Trip page */
.ds-tp { display: flex; flex-direction: column; gap: 1rem; max-width: 60rem; }
.ds-tp__steps { display: flex; gap: 0.4rem; flex-wrap: wrap; }
.ds-tp__step { display: flex; flex-direction: column; min-width: 8.5rem; padding: 0.45rem 0.8rem; border-radius: 0.75rem; box-shadow: inset 0 0 0 1px rgb(127 147 161 / .35); }
.ds-tp__step small { font-size: 0.75rem; opacity: .75; }
.ds-tp__step.is-now { background: #0e2433; color: #fff; box-shadow: none; }
.ds-tp__step.is-done { background: #e6f6ef; color: #17895e; box-shadow: none; }
.ds-tp__card { display: flex; flex-direction: column; gap: 0.7rem; }
.ds-tp__head { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; font-size: 1.3rem; }
.ds-tp__tiles { display: grid; grid-template-columns: repeat(auto-fit, minmax(11rem, 1fr)); gap: 0.6rem; }
.ds-tp__tiles > span { display: flex; flex-direction: column; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: rgb(127 147 161 / .1); }
.ds-tp__tiles small, .ds-tp__crewhead small, .ds-tp__person small, .ds-tp__next small { color: rgb(107 123 136); font-size: 0.78rem; }
.ds-tp__crewhead { display: flex; justify-content: space-between; align-items: baseline; gap: 0.5rem; flex-wrap: wrap; margin-top: 0.25rem; }
.ds-tp__person { display: flex; align-items: center; gap: 0.75rem; padding: 0.55rem 0.75rem; border-radius: 0.75rem; box-shadow: inset 0 0 0 1px rgb(127 147 161 / .3); }
.ds-tp__person.is-swap { box-shadow: inset 0 0 0 1px #f39a1e; background: #fff8ea; }
.ds-tp__person > span { display: flex; flex-direction: column; }
.ds-tp__person i { width: 2.25rem; height: 2.25rem; flex: none; border-radius: 999px; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-weight: 800; font-size: 0.85rem; }
.ds-tp__warn { margin: 0; padding: 0.6rem 0.8rem; border-radius: 0.75rem; background: #fff4d6; color: #6b4e00; font-size: 0.875rem; }
.ds-tp__warn.is-ok { background: #e6f6ef; color: #17895e; }
.ds-tp__next { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.7rem 0.9rem; border-radius: 0.75rem; background: #eef6ff; box-shadow: inset 0 0 0 1px #9cc7f0; }
.ds-tp__next > span { display: flex; flex-direction: column; }
@media (max-width: 640px) { .ds-tp__tiles { grid-template-columns: 1fr; } }

/* Trucks (board 34) and rental trucks (board 33) */
.ds-fl { display: flex; flex-direction: column; gap: 1.1rem; }
.ds-fl__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-fl__summary { color: #6b7b88; }
.ds-fl__tools { display: flex; gap: 0.6rem; align-items: center; }
.ds-fl__search { width: 17.5rem; height: 42px; border: 0; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; padding: 0 14px; font-size: 14px; }
.ds-fl__add { height: 42px; padding: 0 18px; border-radius: 12px; background: #0e2433; color: #fff; font-weight: 800; display: inline-flex; align-items: center; }
.ds-fl__chips { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-fl__chip { height: 34px; padding: 0 14px; border-radius: 999px; font-weight: 700; font-size: 13px; background: #fff; color: #33424e; box-shadow: inset 0 0 0 1px #dfe5ea; }
.ds-fl__chip span { opacity: .6; margin-left: 4px; }
.ds-fl__chip.is-on { background: #0e2433; color: #fff; box-shadow: none; }
.ds-fl__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(19rem, 1fr)); gap: 1.1rem; }
.ds-fl__card { gap: 0.75rem; transition: transform .15s ease, box-shadow .15s ease; }
.ds-fl__card:hover { transform: translateY(-2px); box-shadow: 0 1px 0 #e3e8ec, 0 18px 36px -18px rgb(14 36 51 / .35); }
.ds-fl__card.is-dim { opacity: .72; }
.ds-fl__head { display: flex; justify-content: space-between; align-items: flex-start; gap: 0.5rem; }
.ds-fl__head > span:first-child { display: flex; flex-direction: column; }
.ds-fl__head small, .ds-tk__id small { color: #6b7b88; font-size: 12px; }
.ds-fl__plate { font-size: 22px; letter-spacing: .02em; }
.ds-fl__plate.is-big { font-size: 30px; }
.ds-fl__tags { display: flex; flex-direction: column; align-items: flex-end; gap: 6px; }
.ds-cb__pill.is-own { background: #e6f6ef; color: #17895e; }
.ds-cb__pill.is-rent, .ds-cb__pill.is-warn { background: #fff0d1; color: #8a5a00; }
.ds-cb__pill.is-info { background: #e6f4ff; color: #1d5f99; }
.ds-cb__pill.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-cb__pill.is-muted { background: #eef1f4; color: #6b7b88; }
.ds-fl__mid { display: flex; justify-content: space-between; align-items: flex-end; }
.ds-fl__truck { position: relative; width: 120px; height: 56px; flex: none; }
.ds-fl__truck i { position: absolute; display: block; }
.ds-fl__truck .b { left: 2px; top: 8px; width: 74px; height: 34px; border-radius: 5px; background: var(--tc); }
.ds-fl__truck .c { left: 78px; top: 18px; width: 34px; height: 24px; border-radius: 4px 12px 2px 2px; background: #0e2433; }
.ds-fl__truck .w { left: 84px; top: 22px; width: 13px; height: 9px; border-radius: 2px; background: #9cc7f0; }
.ds-fl__truck .r1, .ds-fl__truck .r2 { top: 39px; width: 14px; height: 14px; border-radius: 50%; background: #0e2433; box-shadow: inset 0 0 0 4px #0e2433, inset 0 0 0 7px #c3ccd4; }
.ds-fl__truck .r1 { left: 15px; } .ds-fl__truck .r2 { left: 87px; }
.ds-fl__truck.is-big { transform: scale(1.4); transform-origin: left center; margin-right: 50px; }
.ds-fl__crew { display: flex; align-items: center; }
.ds-fl__crew span { width: 30px; height: 30px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 800; box-shadow: 0 0 0 2px #fff; }
.ds-fl__crew span + span { margin-left: -4px; }
.ds-fl__load { display: flex; justify-content: space-between; font-size: 12px; color: #6b7b88; }
.ds-fl__bar { height: 8px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-fl__bar i { display: block; height: 100%; border-radius: 999px; background: #34c38f; }
.ds-fl__bar i.is-full { background: #f6be00; }
.ds-fl__note { font-size: 12px; padding: 6px 10px; border-radius: 10px; background: #f6f8fa; color: #33424e; }
.ds-fl__note.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-fl__note.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-fl__note.is-muted { color: #6b7b88; }
.ds-fl__seg { display: inline-flex; gap: 6px; padding: 4px; border-radius: 12px; background: #e8ecef; align-self: flex-start; }
.ds-fl__seg button { height: 34px; padding: 0 14px; border-radius: 9px; font-weight: 800; color: #6b7b88; }
.ds-fl__seg button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 2px rgb(0 0 0 / .08); }
.ds-tk__back { align-self: flex-start; color: #6b7b88; font-size: 14px; }
.ds-tk__head { flex-direction: row; align-items: center; gap: 1.5rem; padding: 22px 24px; }
.ds-tk__id { flex: 1; display: flex; flex-direction: column; gap: 6px; }
.ds-tk__line { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-tk__btn { height: 40px; padding: 0 16px; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; display: inline-flex; align-items: center; font-weight: 700; flex: none; }
.ds-tk__tiles { display: grid; grid-template-columns: repeat(4, 1fr); gap: 14px; }
.ds-tk__tiles .ds-cb__card { gap: 4px; padding: 16px 18px; }
.ds-tk__big { font-size: 20px; }
.ds-tk__two { display: grid; grid-template-columns: 1fr 1fr; gap: 18px; align-items: start; }
.ds-tk__narrow { max-width: 45rem; }
.ds-tk__details { display: grid; grid-template-columns: repeat(3, 1fr); gap: 16px; max-width: 70rem; }
.ds-tk__field { display: flex; flex-direction: column; gap: 4px; }
.ds-tk__field small { color: #6b7b88; font-size: 12px; }
.ds-tk__row { grid-column: 1 / -1; display: flex; justify-content: space-between; align-items: center; gap: 1rem; padding: 12px 14px; border-radius: 12px; background: #f6f8fa; }
.ds-tk__row > span { display: flex; flex-direction: column; }
.ds-tk__row small { color: #6b7b88; font-size: 12px; }
.ds-tk__switch { width: 46px; height: 26px; border-radius: 999px; background: #c3ccd4; position: relative; flex: none; }
.ds-tk__switch i { position: absolute; top: 3px; left: 3px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-tk__switch.is-on { background: #17895e; } .ds-tk__switch.is-on i { left: 23px; }
.ds-tk__table { padding: 8px 18px; gap: 0; max-width: 78rem; }
.ds-tk__tr { display: grid; grid-template-columns: 1fr 1.5fr 1.2fr .7fr 1.4fr; gap: 10px; padding: 11px 0; font-size: 14px; border-bottom: 1px solid #eef1f4; }
.ds-tk__table.is-rent .ds-tk__tr { grid-template-columns: .8fr 1.5fr 1.5fr 1fr .7fr .8fr; }
.ds-tk__tr.is-head { font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-tk__tr .is-ok { color: #17895e; font-weight: 700; }
.ds-tk__tr .is-bad { color: #8a1f1f; font-weight: 700; }
.ds-tk__month { display: inline-flex; align-items: center; gap: 0.5rem; font-weight: 700; color: #33424e; }
.ds-tk__month.is-big { font-size: 1.25rem; }
.ds-tk__month button { width: 28px; height: 28px; border-radius: 8px; background: #eef1f4; }
.ds-tk__cal { display: grid; grid-template-columns: repeat(7, 1fr); gap: 4px; text-align: center; }
.ds-tk__cal small { color: #6b7b88; font-size: 12px; }
.ds-tk__cal button { height: 34px; border-radius: 8px; background: #f6f8fa; font-size: 13px; font-weight: 700; color: #33424e; }
.ds-tk__cal button.is-today { background: #eef6ff; }
.ds-tk__cal button.is-on { background: #0e2433; color: #fff; }
.ds-tk__ai { max-width: 78rem; padding: 14px 16px; font-size: 14px; }
.ds-tk__addco { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-tk__addco input { height: 40px; border: 0; border-radius: 10px; box-shadow: inset 0 0 0 1px #c3ccd4; padding: 0 12px; font-size: 14px; flex: 1; min-width: 9rem; }
@media (max-width: 900px) { .ds-tk__tiles, .ds-tk__two, .ds-tk__details { grid-template-columns: 1fr; } }
.dark .ds-fl__search, .dark .ds-fl__chip { background: rgb(255 255 255 / .05); color: inherit; }

/* ───── Part 19b · Edit / Add truck (board 35) ───── */
.ds-te { display: flex; flex-direction: column; gap: 16px; color: #0e2433; }
.ds-te [x-cloak] { display: none; }
.ds-te__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-te__title { display: flex; flex-direction: column; gap: 4px; }
.ds-te__title small { color: #6b7b88; font-size: 13px; }
.ds-te__title h1 { margin: 0; font-size: 28px; font-weight: 900; letter-spacing: -0.02em; }
.ds-te__actions { display: flex; align-items: center; gap: 10px; }
.ds-te__dirty { color: #8a5a00; font-size: 13px; }
.ds-te__btn { height: 40px; padding: 0 16px; border-radius: 10px; font-weight: 800; background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; display: inline-flex; align-items: center; flex: none; }
.ds-te__btn.is-main { background: #0e2433; color: #fff; box-shadow: none; }
.ds-te__btn:disabled { opacity: .6; }
.ds-te__errors { padding: 10px 14px; border-radius: 12px; background: #fde8e8; color: #8a1f1f; font-size: 14px; }
.ds-te__grid { display: grid; grid-template-columns: 340px 1fr; gap: 20px; align-items: start; }
.ds-te__side, .ds-te__form { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-te__card { gap: 14px; padding: 20px; }
.ds-te__muted { color: #6b7b88; font-size: 12px; }
.ds-te__stage { height: 120px; border-radius: 16px; background: linear-gradient(180deg, #eef3f7, #f8fafb); display: flex; align-items: center; justify-content: center; }
.ds-te__truck { position: relative; width: calc(var(--bw) + 50px); height: 70px; display: block; transition: width .2s; }
.ds-te__truck i { position: absolute; display: block; transition: left .2s, width .2s, background .2s; }
.ds-te__truck .b { left: 0; top: 6px; width: var(--bw); height: 44px; border-radius: 7px; background: var(--tc); }
.ds-te__truck .c { left: calc(var(--bw) + 4px); top: 18px; width: 44px; height: 32px; border-radius: 5px 16px 3px 3px; background: #0e2433; }
.ds-te__truck .w { left: calc(var(--bw) + 12px); top: 24px; width: 16px; height: 11px; border-radius: 3px; background: #9cc7f0; }
.ds-te__truck .r1, .ds-te__truck .r2 { top: 44px; width: 20px; height: 20px; border-radius: 50%; background: #0e2433; box-shadow: inset 0 0 0 6px #0e2433, inset 0 0 0 10px #c3ccd4; }
.ds-te__truck .r1 { left: 14px; } .ds-te__truck .r2 { left: calc(var(--bw) + 16px); }
.ds-te__id { display: flex; justify-content: space-between; align-items: flex-start; gap: .5rem; }
.ds-te__id > span:first-child { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-te__plate { font-size: 26px; letter-spacing: .02em; overflow-wrap: anywhere; }
.ds-te__plate.is-empty, .ds-te .is-empty { color: #9aa7b2; }
.ds-te__facts { display: flex; flex-direction: column; gap: 8px; }
.ds-te__facts > span { display: flex; justify-content: space-between; gap: .5rem; padding: 9px 12px; border-radius: 12px; background: #f6f8fa; color: #33424e; font-size: 13px; }
.ds-te__facts > span.is-rent { background: #fff8ea; color: #6b4e00; }
.ds-te__facts > span.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-te__facts > span.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-te__facts > span.is-muted { color: #9aa7b2; }
.ds-te__drop { min-height: 130px; border-radius: 14px; border: 2px dashed #c9d3db; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 4px; color: #6b7b88; font-size: 13px; cursor: pointer; overflow: hidden; text-align: center; padding: 8px; }
.ds-te__drop:hover { border-color: #0e2433; }
.ds-te__drop b { color: #0e2433; }
.ds-te__drop img { width: 100%; max-height: 180px; object-fit: cover; border-radius: 10px; }
.ds-te__drop-icon { font-size: 26px; }
.ds-te__photo-tools { display: flex; gap: 14px; }
.ds-te__link { border: 0; background: transparent; padding: 0; text-align: left; font-size: 13px; font-weight: 700; color: #1d5f99; cursor: pointer; }
.ds-te__link.is-bad { color: #8a1f1f; }
.ds-te__active { flex-direction: row; align-items: center; justify-content: space-between; gap: 12px; padding: 16px 18px; }
.ds-te__active > span { display: flex; flex-direction: column; gap: 2px; }
.ds-te__switch { flex: none; width: 50px; height: 28px; border-radius: 999px; background: #c3ccd4; position: relative; }
.ds-te__switch i { position: absolute; top: 4px; left: 4px; width: 20px; height: 20px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-te__switch.is-on { background: #17895e; }
.ds-te__switch.is-on i { left: 26px; }
.ds-te__sec { gap: 14px; padding: 20px 22px; }
.ds-te__head { display: flex; flex-direction: column; gap: 2px; }
.ds-te__head b { font-size: 17px; }
.ds-te__head small { color: #6b7b88; font-size: 12px; }
.ds-te__cols3 { display: grid; grid-template-columns: repeat(3, 1fr); gap: 14px; }
.ds-te__cols2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.ds-te__cols12 { display: grid; grid-template-columns: 1fr 2fr; gap: 14px; }
.ds-te__cols-r { display: grid; grid-template-columns: 1.3fr 1fr; gap: 14px; }
.ds-te__field { display: flex; flex-direction: column; gap: 6px; font-size: 13px; font-weight: 700; color: #33424e; min-width: 0; }
.ds-te__input { height: 42px; width: 100%; border: 0; border-radius: 12px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; padding: 0 14px; font-size: 15px; font-weight: 400; color: #0e2433; }
.ds-te__input:focus { outline: none; background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-te__input::placeholder { color: #9aa7b2; }
.ds-te__input.is-fixed { display: flex; align-items: center; color: #33424e; }
.ds-te__text { height: auto; min-height: 76px; padding: 12px 14px; line-height: 1.5; resize: vertical; }
.ds-te__hint { font-size: 12px; font-weight: 400; color: #6b7b88; }
.ds-te__err { font-size: 12px; font-weight: 600; color: #b42318; }
.ds-te__kinds { display: grid; grid-template-columns: repeat(5, 1fr); gap: 10px; }
.ds-te__kind { display: flex; flex-direction: column; align-items: flex-start; gap: 4px; padding: 12px; border-radius: 14px; text-align: left; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-te__kind:hover { box-shadow: inset 0 0 0 1px #9aa7b2; }
.ds-te__kind.is-on { background: #fffaeb; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-te__kind b { font-size: 13px; }
.ds-te__kind small { color: #6b7b88; font-weight: 400; font-size: 12px; }
.ds-te__mini { display: flex; align-items: flex-end; gap: 2px; height: 22px; }
.ds-te__mini i { display: block; height: 16px; border-radius: 3px; }
.ds-te__mini i + i { width: 10px; height: 11px; border-radius: 2px 5px 1px 1px; background: #0e2433; }
.ds-te__owners { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
.ds-te__owner { display: flex; align-items: center; gap: 12px; padding: 14px 16px; border-radius: 14px; text-align: left; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-te__owner.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-te__owner > span:nth-child(2) { display: flex; flex-direction: column; gap: 2px; }
.ds-te__owner b { font-size: 15px; }
.ds-te__owner small { color: #6b7b88; font-size: 12px; }
.ds-te__owner-icon { font-size: 22px; }
.ds-te__radio { margin-left: auto; flex: none; width: 20px; height: 20px; border-radius: 50%; box-shadow: inset 0 0 0 2px #c3ccd4; }
.ds-te__owner.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-te__row { display: flex; gap: 8px; align-items: center; }
.ds-te__row.hidden { display: none; }
.ds-te__charge { display: flex; align-items: center; gap: 12px; flex-wrap: wrap; }
.ds-te__money { height: 42px; width: 200px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 2px #0e2433; display: flex; align-items: center; gap: 8px; padding: 0 14px; }
.ds-te__money > span { color: #6b7b88; }
.ds-te__money input { flex: 1; min-width: 0; border: 0; padding: 0; background: transparent; font-size: 15px; font-weight: 800; color: #0e2433; }
.ds-te__money input:focus { outline: none; box-shadow: none; }
.ds-te__money small { color: #6b7b88; font-weight: 400; font-size: 12px; white-space: nowrap; }
.ds-te__booked { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; }
.ds-te__pair { display: grid; grid-template-columns: 1fr 1fr; gap: 16px; align-items: stretch; }
.ds-te__note { padding: 9px 12px; border-radius: 12px; font-size: 13px; background: #f6f8fa; color: #6b7b88; }
.ds-te__note.is-ok { background: #e6f6ef; color: #17895e; }
.ds-te__note.is-warn { background: #fff4d6; color: #6b4e00; }
.ds-te__note.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-te__stepper { display: flex; align-items: center; gap: 12px; }
.ds-te__stepper button { width: 42px; height: 42px; flex: none; border-radius: 12px; background: #e8ecef; font-size: 20px; font-weight: 800; color: #0e2433; }
.ds-te__stepper button:hover { background: #dfe5ea; }
.ds-te__stepper > span { display: flex; flex-direction: column; align-items: center; min-width: 90px; }
.ds-te__stepper > span b { font-size: 30px; }
.ds-te__stepper > span small { color: #6b7b88; font-size: 12px; }
.ds-te__stepper .ds-te__hint { flex: 1; }
.ds-te__size { display: flex; align-items: center; gap: 8px; font-size: 13px; color: #6b7b88; }
.ds-te__size .ds-te__input { width: 76px; padding: 0 10px; }
.ds-te__size .ds-te__input.is-pct { width: 64px; }
.ds-te button:focus-visible, .ds-te a:focus-visible, .ds-te__drop:focus-within { outline: 3px solid #f6be00; outline-offset: 2px; }
@media (max-width: 1100px) {
  .ds-te__grid, .ds-te__pair { grid-template-columns: 1fr; }
  .ds-te__kinds { grid-template-columns: repeat(3, 1fr); }
}
@media (max-width: 640px) {
  .ds-te__cols3, .ds-te__cols12, .ds-te__cols-r, .ds-te__owners, .ds-te__cols2 { grid-template-columns: 1fr; }
  .ds-te__kinds { grid-template-columns: repeat(2, 1fr); }
}

/* ───── Part 19c · Duplicate trucks (board 36) ───── */
.ds-fl__dupes { display: flex; flex-direction: column; gap: 12px; padding: 18px 20px; box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-fl__dupes-head { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-fl__dupes-head > span { display: flex; flex-direction: column; gap: 2px; }
.ds-fl__dupes-head b { font-size: 17px; }
.ds-fl__dupes-head small { color: #6b7b88; font-size: 12px; }
.ds-fl__dupe { display: flex; align-items: center; gap: 14px; padding: 12px 14px; border-radius: 14px; background: #fffaeb; flex-wrap: wrap; }
.ds-fl__dupe > b { font-size: 18px; min-width: 110px; }
.ds-fl__dupe-copies { flex: 1; display: flex; gap: 8px; flex-wrap: wrap; }
.ds-fl__dupe-copies span { padding: 6px 10px; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #f3d58a; font-size: 13px; }
.ds-fl__card.is-dupe { box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(26rem, 1fr)); gap: 20px; }
.ds-dp__copy { display: flex; flex-direction: column; gap: 16px; padding: 22px; border-radius: 20px; background: #fff; color: #0e2433; text-align: left; box-shadow: inset 0 0 0 1px #e1e7ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__copy.is-on { box-shadow: inset 0 0 0 3px #0e2433, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-dp__copy.is-on .ds-te__radio { box-shadow: inset 0 0 0 7px #0e2433; }
.ds-dp__copy .ds-te__radio { width: 24px; height: 24px; }
.ds-dp__top { display: flex; align-items: center; gap: 16px; }
.ds-dp__id { flex: 1; display: flex; flex-direction: column; gap: 4px; min-width: 0; }
.ds-dp__id small { color: #6b7b88; font-size: 12px; }
.ds-dp__plate { font-size: 26px; letter-spacing: .02em; }
.ds-dp__stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
.ds-dp__stats > span { padding: 10px 12px; border-radius: 12px; background: #f6f8fa; display: flex; flex-direction: column; min-width: 0; }
.ds-dp__stats small { color: #6b7b88; font-size: 12px; }
.ds-dp__stats b { font-size: 18px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-dp__foot { color: #6b7b88; font-size: 12px; }
.ds-dp__foot.is-ok { color: #17895e; }
.ds-dp__what { flex-direction: row; align-items: center; gap: 20px; padding: 18px 20px; flex-wrap: wrap; }
.ds-dp__what-text { flex: 1; display: flex; flex-direction: column; gap: 6px; min-width: 18rem; font-size: 14px; color: #33424e; }
.ds-dp__what-text > b { font-size: 16px; color: #0e2433; }
.ds-dp__what-text small { color: #6b7b88; font-size: 13px; }
.ds-dp__btns { display: flex; gap: 10px; flex-wrap: wrap; justify-content: center; }
.ds-dp__go { height: 48px; padding: 0 22px; font-size: 15px; }
.ds-dp__done { align-items: center; gap: 12px; max-width: 760px; align-self: center; margin-top: 40px; padding: 28px; text-align: center; color: #33424e; }
.ds-dp__tick { width: 64px; height: 64px; border-radius: 50%; background: #e6f6ef; color: #17895e; font-size: 30px; display: flex; align-items: center; justify-content: center; }
.ds-dp__done-title { font-size: 24px; color: #0e2433; }
.ds-dp__soft { padding: 10px 14px; border-radius: 12px; background: #f6f8fa; color: #6b7b88; font-size: 13px; }
.ds-te__exists { display: flex; align-items: center; gap: 14px; padding: 14px 16px; border-radius: 14px; background: #fff4d6; color: #6b4e00; flex-wrap: wrap; }
.ds-te__exists.is-info { background: #eef6ff; color: #1d5f99; }
.ds-te__exists > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 14rem; }
.ds-te__exists small { font-size: 12px; }
.ds-te__exists-icon { font-size: 22px; }
.ds-te__input.is-clash { box-shadow: inset 0 0 0 2px #f39a1e; }
.ds-te__input.is-free { box-shadow: inset 0 0 0 2px #17895e; }
.ds-te__okline { padding: 10px 14px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }

/* ───── Part 20a · Missing barangay (boards 37, 38) ───── */
.ds-ad { gap: 18px; }
.ds-ad__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-ad__pick { width: auto; min-width: 14rem; background: #fff; }
.ds-ad__tile { gap: 4px; padding: 16px 18px; }
.ds-ad__tile.is-ring { box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-ad__big { font-size: 26px; }
.ds-ad__pending { display: flex; justify-content: space-between; align-items: center; gap: 1rem; padding: 10px 14px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 13px; flex-wrap: wrap; }
.ds-ad__table { padding: 6px 18px; gap: 0; }
.ds-ad__row { display: grid; grid-template-columns: 1.1fr 2.2fr 1.5fr 1.3fr 1.2fr; gap: 12px; padding: 12px 0; border-bottom: 1px solid #eef1f4; align-items: center; font-size: 14px; }
.ds-ad__row.is-head { padding: 10px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ad__who { display: flex; flex-direction: column; min-width: 0; }
.ds-ad__who small, .ds-ad__as small, .ds-ad__how small { color: #6b7b88; font-size: 12px; }
.ds-ad__who b.is-empty { color: #9aa7b2; }
.ds-ad__as { color: #33424e; display: flex; flex-direction: column; min-width: 0; overflow-wrap: anywhere; }
.ds-ad__how { display: flex; flex-direction: column; gap: 4px; align-items: flex-start; }
.ds-ad__act { display: flex; gap: 6px; justify-content: flex-end; flex-wrap: wrap; }
.ds-ad__sm { height: 34px; }
.ds-ad__done { color: #17895e; font-weight: 700; font-size: 12px; text-align: right; }
.ds-ad__done.is-muted { color: #6b7b88; font-weight: 400; }
.ds-ad__empty { padding: 18px 0; }
.ds-ad__moreb { padding: 12px 0; }
.ds-cb__pill.is-warn { background: #fff4d6; color: #8a5a00; }
.ds-ad__one { display: grid; grid-template-columns: 1.15fr 1fr; gap: 20px; align-items: start; }
.ds-ad__col { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-ad__card { gap: 12px; padding: 20px 22px; }
.ds-ad__h { font-size: 16px; }
.ds-ad__addr { padding: 14px 16px; border-radius: 14px; background: #f6f8fa; font-size: 17px; line-height: 1.7; }
.ds-ad__mark { background: #e6f6ef; border-radius: 4px; padding: 0 4px; color: inherit; }
.ds-ad__mark.is-subdivision { background: #fff0d1; }
.ds-ad__mark.is-landmark { background: #e6f4ff; }
.ds-ad__opt { display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 14px; color: #0e2433; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; }
.ds-ad__opt > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-ad__opt small { color: #6b7b88; font-size: 12px; }
.ds-ad__opt.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-ad__opt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-ad__use { display: flex; gap: 12px; align-items: center; flex-wrap: wrap; margin-top: 4px; }
.ds-ad__go { height: 44px; }
.ds-ad__go:disabled { opacity: .5; }
.ds-ad__also { display: flex; gap: 8px; align-items: center; font-size: 13px; color: #33424e; }
.ds-ad__map { width: 100%; height: 380px; border: 0; border-radius: 14px; background: #e9efe6; }
.ds-ad__nomap { height: 380px; border-radius: 14px; background: linear-gradient(135deg, #e9efe6, #dfe9f0); display: flex; align-items: center; justify-content: center; text-align: center; padding: 20px; color: #33424e; }
.ds-ad__more { display: inline-block; margin-top: 4px; font-size: 12px; font-weight: 700; color: #1d5f99; }
.ds-ad__master { display: flex; align-items: center; gap: 12px; }
.ds-ad__model { font-size: 12px; padding: 5px 12px; }
.ds-ad__bigswitch { width: 54px; height: 30px; }
.ds-ad__bigswitch i { width: 22px; height: 22px; }
.ds-ad__bigswitch.is-on i { left: 28px; }
.ds-ad__set { display: grid; grid-template-columns: 1.4fr 1fr; gap: 20px; align-items: start; }
.ds-ad__set.is-off { opacity: .5; }
.ds-ad__optrow { display: flex; align-items: center; gap: 14px; padding: 13px 4px; border-top: 1px solid #eef1f4; color: #0e2433; text-align: left; }
.ds-ad__icon { font-size: 20px; width: 28px; flex: none; }
.ds-ad__optt { flex: 1; display: flex; flex-direction: column; gap: 2px; }
.ds-ad__optt > span { display: flex; gap: 8px; align-items: center; }
.ds-ad__optt small { color: #6b7b88; font-size: 12px; }
.ds-ad__smswitch { width: 44px; height: 24px; }
.ds-ad__smswitch i { top: 3px; left: 3px; width: 18px; height: 18px; }
.ds-ad__smswitch.is-on i { left: 23px; }
.ds-ad__level { display: flex; align-items: center; gap: 12px; padding: 14px 4px 4px; border-top: 1px solid #eef1f4; flex-wrap: wrap; }
.ds-ad__level > span:first-child { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 14rem; }
.ds-ad__level small { color: #6b7b88; font-size: 12px; }
.ds-ad__step { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-ad__step.is-ai { background: #fffaeb; }
.ds-ad__step > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-ad__step small { color: #6b7b88; font-size: 12px; }
.ds-ad__step .ds-cb__pill { background: #fff; }
.ds-ad__num { width: 26px; height: 26px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 12px; flex: none; }
.ds-ad__month { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-ad__month > span { padding: 10px 12px; border-radius: 12px; background: #f6f8fa; display: flex; flex-direction: column; }
.ds-ad__month small { color: #6b7b88; font-size: 12px; }
.ds-ad__month b { font-size: 20px; }
.ds-ad__try { display: grid; grid-template-columns: 1fr 1.2fr; gap: 20px; align-items: start; }
.ds-ad__sample { display: flex; flex-direction: column; gap: 2px; padding: 12px 14px; border-radius: 14px; color: #0e2433; text-align: left; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-ad__sample.is-on { background: #fff; box-shadow: inset 0 0 0 2px #0e2433; }
.ds-ad__sample small { color: #6b7b88; font-size: 12px; }
.ds-ad__rhead { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
.ds-ad__tag { font-size: 12px; padding: 5px 12px; }
.ds-ad__tag.is-used, .ds-ad__kv.is-used, .ds-ad__next.is-used { background: #e6f6ef; color: #17895e; }
.ds-ad__tag.is-check, .ds-ad__kv.is-check { background: #fff4d6; color: #8a5a00; }
.ds-ad__tag.is-none, .ds-ad__kv.is-none { background: #eef1f4; color: #6b7b88; }
.ds-ad__kv { display: flex; flex-direction: column; gap: 4px; }
.ds-ad__kv > span, .ds-ad__kv > b { padding: 12px 14px; border-radius: 12px; background: #f6f8fa; font-size: 15px; }
.ds-ad__kv.is-plain > span { background: transparent; padding: 0; font-size: 14px; color: #33424e; }
.ds-ad__kv small { color: #6b7b88; font-size: 12px; }
.ds-ad__two { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-ad__two .ds-ad__kv { padding: 12px 14px; border-radius: 12px; background: #f6f8fa; }
.ds-ad__two .ds-ad__kv > b { padding: 0; background: transparent; font-size: 22px; color: #0e2433; }
.ds-ad__two .ds-ad__kv.is-used { background: #e6f6ef; } .ds-ad__two .ds-ad__kv.is-check { background: #fff4d6; } .ds-ad__two .ds-ad__kv.is-none { background: #eef1f4; }
.ds-ad__next { padding: 10px 14px; border-radius: 12px; font-size: 13px; background: #f6f8fa; color: #6b7b88; }
.ds-ad__next.is-check { background: #fff4d6; color: #6b4e00; }
.ds-ad__cmp { display: grid; grid-template-columns: 1.1fr 1.2fr 1.2fr; gap: 16px; padding: 13px 0; border-bottom: 1px solid #eef1f4; font-size: 14px; align-items: center; }
.ds-ad__cmp.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ad__muted { color: #6b7b88; }
.ds-ad__tick { color: #17895e; font-weight: 800; margin-right: 8px; }
.ds-ad__info { padding: 12px 16px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 14px; }
.ds-mp__brgy { font-style: normal; font-size: 11px; font-weight: 700; padding: 1px 6px; border-radius: 999px; background: #eef1f4; color: #6b7b88; }
.ds-mp__brgy.is-ai { background: #fff4d6; color: #8a5a00; }
.ds-mp__brgy.is-ok { background: #e6f6ef; color: #17895e; }
@media (max-width: 1100px) {
  .ds-ad__one, .ds-ad__set, .ds-ad__try { grid-template-columns: 1fr; }
  .ds-ad__row { grid-template-columns: 1fr 1fr; }
  .ds-ad__row.is-head { display: none; }
}

/* ───── Part 20b · Plan trips by city (board 30b) ───── */
.ds-pt { display: flex; flex-direction: column; gap: 18px; color: #0e2433; }
.ds-pt__top { display: flex; align-items: flex-end; justify-content: space-between; gap: 24px; flex-wrap: wrap; }
.ds-pt__title { display: flex; flex-direction: column; gap: 6px; flex: 1; min-width: 20rem; max-width: 64rem; }
.ds-pt__days { flex: none; }
.ds-pt__title small { color: #6b7b88; font-size: 15px; }
.ds-pt__h { display: flex; align-items: center; gap: 10px; }
.ds-pt__h h1 { margin: 0; font-size: 28px; font-weight: 900; letter-spacing: -0.02em; }
.ds-pt__logo { width: 34px; height: 34px; border-radius: 10px; background: #0e2433; color: #f6be00; display: flex; align-items: center; justify-content: center; font-weight: 900; }
.ds-pt__days { display: flex; gap: 8px; align-items: center; }
.ds-pt__date { width: auto; background: #fff; }
.ds-pt__ask { flex-direction: row; align-items: center; gap: 14px; padding: 14px 16px; flex-wrap: wrap; }
.ds-pt__spark { font-size: 20px; }
.ds-pt__asktext { flex: 1; display: flex; flex-direction: column; gap: 8px; min-width: 18rem; }
.ds-pt__asktext b { font-size: 14px; }
.ds-pt__chips { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-pt__chip { height: 34px; padding: 0 14px; border-radius: 999px; font-weight: 700; font-size: 13px; background: #eef1f4; color: #33424e; }
.ds-pt__chip.is-on { background: #0e2433; color: #fff; }
.ds-pt__type { width: 360px; max-width: 100%; }
.ds-pt__type .ds-te__input { background: #fff; box-shadow: inset 0 0 0 1px #e3e8ec; font-size: 14px; }
.ds-pt__grid { display: grid; grid-template-columns: 330px 1fr 340px; gap: 20px; align-items: start; }
.ds-pt__left { gap: 10px; }
.ds-pt__lhead { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.ds-pt__lhead b { font-size: 17px; }
.ds-pt__lhead small, .ds-pt__muted { color: #6b7b88; font-size: 12px; }
.ds-pt__big { font-size: 18px !important; }
.ds-pt__prov { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #eef1f4; }
.ds-pt__prov.is-planned { background: #f6f8fa; box-shadow: none; }
.ds-pt__provhead { display: flex; justify-content: space-between; align-items: baseline; color: #0e2433; text-align: left; }
.ds-pt__provhead b { font-size: 14px; }
.ds-pt__provhead span { font-size: 13px; color: #6b7b88; }
.ds-pt__bar { height: 6px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-pt__bar i { display: block; height: 100%; border-radius: 999px; background: #1d9e75; }
.ds-pt__bar i.is-mid { background: #ef9f27; } .ds-pt__bar i.is-old { background: #e24b4a; }
.ds-pt__provfoot { display: flex; justify-content: space-between; font-size: 12px; color: #6b7b88; }
.ds-pt__provfoot b { color: #8a5a00; } .ds-pt__provfoot b.is-in { color: #17895e; }
.ds-pt__cities { display: flex; flex-direction: column; gap: 4px; padding-top: 4px; border-top: 1px dashed #dfe5ea; }
.ds-pt__cities > span { display: flex; justify-content: space-between; gap: 8px; font-size: 13px; }
.ds-pt__cities em { font-style: normal; color: #17895e; font-size: 12px; }
.ds-pt__unclear { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 12px; background: #fff4d6; color: #6b4e00; font-size: 12px; }
.ds-pt__mid { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ds-pt__made { padding: 14px 16px; border-radius: 16px; background: #e6f6ef; color: #17895e; font-weight: 700; }
.ds-pt__trip { gap: 12px; }
.ds-pt__trip.is-off { opacity: .45; }
.ds-pt__trow { display: flex; align-items: center; gap: 12px; }
.ds-pt__tname { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-pt__tname b { font-size: 18px; }
.ds-pt__tname b span { color: #6b7b88; font-weight: 700; }
.ds-pt__tname small { color: #6b7b88; font-size: 12px; }
.ds-pt__truck { display: flex; align-items: center; gap: 8px; height: 38px; padding: 0 12px; border-radius: 12px; background: #eef1f4; color: #33424e; font-weight: 800; flex: none; }
.ds-pt__truck span { opacity: .6; }
.ds-pt__truck.is-free { background: #e6f6ef; color: #17895e; }
.ds-pt__truck.is-busy { background: #fff0d1; color: #8a5a00; }
.ds-pt__stops { display: flex; align-items: flex-start; flex-wrap: wrap; padding: 4px 0 2px; row-gap: 8px; }
.ds-pt__stop { display: flex; flex-direction: column; align-items: center; gap: 4px; min-width: 96px; font-size: 12px; text-align: center; }
.ds-pt__dot { width: 12px; height: 12px; border-radius: 50%; background: #0e2433; box-shadow: 0 0 0 4px #e8ecef; }
.ds-pt__line { width: 48px; height: 2px; background: #c9d2d9; margin-top: 5px; }
.ds-pt__fillrow { display: flex; align-items: center; gap: 12px; }
.ds-pt__fill { flex: 1; height: 34px; border-radius: 10px; background: #eef1f4; position: relative; overflow: hidden; }
.ds-pt__fill i { position: absolute; inset: 0 auto 0 0; background: #bfe6d4; }
.ds-pt__fill i.is-full { background: #f6d77a; }
.ds-pt__fill span { position: absolute; inset: 0; display: flex; align-items: center; padding: 0 12px; font-size: 13px; font-weight: 800; }
.ds-pt__age { font-size: 12px; font-weight: 800; padding: 6px 10px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-pt__age.is-mid { background: #fff0d1; color: #8a5a00; } .ds-pt__age.is-old { background: #fde8e8; color: #8a1f1f; }
.ds-pt__why { display: flex; gap: 8px; align-items: flex-start; font-size: 13px; color: #33424e; }
.ds-pt__why > span:first-child { color: #c99a00; }
.ds-pt__sum { display: flex; align-items: center; justify-content: space-between; gap: 12px; padding: 14px 16px; border-radius: 16px; background: #0e2433; color: #fff; flex-wrap: wrap; }
.ds-pt__sum > span { display: flex; flex-direction: column; }
.ds-pt__sum small { opacity: .7; font-size: 12px; }
.ds-pt__sum button { height: 46px; padding: 0 22px; border-radius: 12px; background: #f6be00; color: #0a1219; font-weight: 900; font-size: 15px; }
.ds-pt__sum button:disabled { opacity: .5; }
.ds-pt__side { display: flex; flex-direction: column; gap: 14px; min-width: 0; }
.ds-pt__card { gap: 10px; }
.ds-pt__h3 { font-size: 17px; }
.ds-pt__trk { display: flex; align-items: center; gap: 10px; padding: 10px 12px; border-radius: 14px; background: #f6f8fa; }
.ds-pt__trk > i { width: 10px; height: 10px; border-radius: 50%; flex: none; }
.ds-pt__trk > span { flex: 1; display: flex; flex-direction: column; min-width: 0; }
.ds-pt__trk > span b { font-size: 14px; }
.ds-pt__trk > span small { color: #6b7b88; font-size: 12px; }
.ds-pt__trk > small { font-weight: 800; font-size: 12px; }
.ds-pt__trk .is-free { background: #17895e; color: #17895e; } .ds-pt__trk .is-busy { background: #c97a00; color: #c97a00; }
.ds-pt__trk .is-kept { background: #6b7b88; color: #6b7b88; } .ds-pt__trk .is-off { background: #c3ccd4; color: #9aa7b2; }
.ds-pt__trk > small.is-free, .ds-pt__trk > small.is-busy, .ds-pt__trk > small.is-kept, .ds-pt__trk > small.is-off { background: transparent; }
.ds-pt__free { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 10px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; font-size: 14px; color: #33424e; }
.ds-pt__free .ds-te__btn { align-self: flex-start; }
.ds-pt__fhead { display: flex; align-items: center; gap: 8px; color: #0e2433; }
.ds-pt__fhead span { color: #c99a00; }
.ds-pt__un { display: flex; justify-content: space-between; gap: 8px; font-size: 13px; padding: 6px 0; border-bottom: 1px solid #e3e8ec; }
.ds-pt__un b { color: #33424e; } .ds-pt__un b.is-here { color: #17895e; }
@media (max-width: 1280px) { .ds-pt__grid { grid-template-columns: 1fr 1fr; } .ds-pt__mid { grid-column: 1 / -1; order: -1; } }
@media (max-width: 800px) { .ds-pt__grid { grid-template-columns: 1fr; } }
.ds-tp__cities { margin: 0; padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; display: flex; flex-direction: column; gap: 2px; }
.ds-tp__cities small { color: #33424e; }

/* ───── Two warehouses (board 40) ───── */
.ds-wc { gap: 16px; }
.ds-wc__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(22rem, 1fr)); gap: 18px; align-items: start; }
.ds-wc__card { gap: 12px; padding: 18px 20px; }
.ds-wc__head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-wc__head > span:first-child { display: flex; flex-direction: column; }
.ds-wc__head b { font-size: 19px; }
.ds-wc__head small { color: #6b7b88; font-size: 12px; }
.ds-cb__pill.is-info { background: #e6f4ff; color: #1d5f99; }
.ds-wc__chips { display: flex; flex-wrap: wrap; gap: 8px; }
.ds-wc__chip { height: 32px; padding: 0 12px; border-radius: 999px; background: #eef1f4; color: #33424e; font-size: 13px; font-weight: 700; display: inline-flex; align-items: center; gap: 6px; }
.ds-wc__chip.is-own { background: #fff0d1; color: #8a5a00; }
.ds-wc__chip button { opacity: .5; font-size: 12px; } .ds-wc__chip button:hover { opacity: 1; }
.ds-wc__add { display: flex; gap: 8px; flex-wrap: wrap; align-items: center; }
.ds-wc__plus { height: 32px; padding: 0 12px; border-radius: 999px; box-shadow: inset 0 0 0 1px #c3ccd4; background: #fff; font-size: 13px; font-weight: 700; color: #33424e; }
.ds-wc__form { display: flex; gap: 8px; flex: 1; min-width: 14rem; }
.ds-wc__form .ds-te__input { height: 36px; font-size: 14px; }
.ds-wc__towns { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #f6f8fa; font-size: 13px; }
.ds-wc__towns > span { display: flex; justify-content: space-between; gap: 8px; }
.ds-wc__towns .ds-te__input { background: #fff; }
.ds-wc__side { display: flex; flex-direction: column; gap: 14px; }
.ds-wc__conflict { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 10px; background: #fff4d6; box-shadow: inset 0 0 0 1px #f6d77a; color: #6b4e00; font-size: 13px; }
.ds-wc__conflict b { color: #0e2433; font-size: 15px; }
.ds-wc__btns { display: flex; gap: 8px; }
.ds-wc__ghost { background: transparent; box-shadow: none; color: #6b4e00; }
.ds-wc__asked { padding: 12px 14px; border-radius: 14px; background: #eef6ff; color: #1d5f99; font-size: 13px; }
.ds-wc__req { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 10px 0; border-top: 1px solid #eef1f4; font-size: 13px; flex-wrap: wrap; }
.ds-wc__req > span:first-child { display: flex; flex-direction: column; }
.ds-wc__req small { color: #6b7b88; }
.ds-wc__ok { padding: 9px 12px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }
.ds-wc__info { padding: 9px 12px; border-radius: 12px; background: #f6f8fa; color: #33424e; font-size: 13px; }
.ds-wc__tgrid { display: grid; grid-template-columns: 1.3fr 1fr; gap: 20px; align-items: start; }
.ds-wc__prow { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 14px; background: #f6f8fa; }
.ds-wc__prow b { font-size: 14px; }
.ds-wc__pick { display: flex; gap: 8px; margin-top: 6px; }
.ds-wc__sel { height: 34px; border-radius: 10px; border: 0; background: rgb(255 255 255 / .12); color: #fff; padding: 0 10px; font-size: 13px; }
.ds-wc__sel option { color: #0e2433; }
.ds-wc__stop { border-radius: 20px; padding: 18px; display: flex; flex-direction: column; gap: 8px; background: #fde8e8; color: #8a1f1f; font-size: 13px; }
.ds-wc__stop b { font-size: 15px; }
.ds-wc__row { display: grid; grid-template-columns: 1.2fr .7fr 2fr 1.6fr 1.3fr; gap: 12px; padding: 14px 0; border-bottom: 1px solid #eef1f4; align-items: center; font-size: 14px; }
.ds-wc__row.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-wc__split { display: flex; flex-direction: column; gap: 6px; }
.ds-wc__bar { display: flex; height: 12px; border-radius: 999px; overflow: hidden; background: #eef1f4; }
.ds-wc__bar i { display: block; height: 100%; }
.ds-wc__tip { font-size: 13px; }
.ds-wc__row .ds-fl__seg button { height: 30px; font-size: 12px; }
.ds-pt__transfer { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 9px 12px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 12px; }
@media (max-width: 1100px) { .ds-wc__tgrid { grid-template-columns: 1fr; } .ds-wc__row { grid-template-columns: 1fr 1fr; } .ds-wc__row.is-head { display: none; } }

/* ───── Part 21 · top-up, truck full, bypass (board 39) ───── */
.ds-ld__early.is-full { background: #fde8e8; color: #8a1f1f; }
.ds-ld__bypass, .ds-ld__citytop { display: flex; flex-wrap: wrap; align-items: center; gap: .4rem .8rem; padding: .7rem .9rem; border-radius: .8rem; font-size: .9rem; }
.ds-ld__bypass { background: #eef6ff; color: #1d5f99; }
.ds-ld__citytop { background: #fff8e1; color: #6b4e00; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-ld__reasons { display: flex; gap: .4rem; flex-wrap: wrap; }
.ds-sx__citytop { margin: 10px 0; padding: 16px; border-radius: 18px; background: #2a2410; box-shadow: inset 0 0 0 1px #6b5a1c; display: flex; flex-direction: column; gap: 10px; color: #eef3f6; }
.ds-sx__citytop > b { color: #f6d77a; }
.ds-sx__reasons { display: flex; flex-direction: column; gap: 8px; }
.ds-sx__reasons button { height: 46px; border-radius: 12px; background: rgb(255 255 255 / .08); color: #eef3f6; font-weight: 700; text-align: left; padding: 0 14px; }
.ds-pt__top { display: flex; flex-direction: column; gap: 10px; padding: 14px; border-radius: 14px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-pt__top > b span { color: #c99a00; }
.ds-pt__topopt { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; text-align: left; color: #0e2433; }
.ds-pt__topopt.is-on { background: #fff; }
.ds-pt__topopt .ds-te__radio { box-shadow: inset 0 0 0 2px #c9a64a; width: 18px; height: 18px; }
.ds-pt__topopt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #0e2433; }
.ds-pt__topopt > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-pt__topopt small { color: #6b4e00; font-size: 12px; }
.ds-pt__topopt .ds-cb__pill { background: #fff; color: #6b4e00; }
.ds-pt__topbtns { display: flex; gap: 8px; }
.ds-pt__ok { color: #17895e; font-weight: 700; font-size: 13px; }
.ds-pt__sets { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; background: #f6f8fa; }
.ds-pt__set { display: flex; justify-content: space-between; align-items: center; gap: 8px; font-size: 13px; padding: 6px 0; border-top: 1px solid #e3e8ec; }
.ds-pt__how { display: flex; gap: 10px; font-size: 13px; color: #33424e; }
.ds-pt__how b { width: 24px; height: 24px; border-radius: 50%; background: #0e2433; color: #fff; display: flex; align-items: center; justify-content: center; font-size: 12px; flex: none; }
.ds-pt__sum .ds-wc__sel { max-width: 15rem; }
.ds-tr__grid { display: grid; grid-template-columns: 1.5fr 1fr; gap: 20px; align-items: start; }
.ds-tr__row { display: grid; grid-template-columns: 1.4fr 2fr; gap: 14px; padding: 14px 0; border-bottom: 1px solid #eef1f4; align-items: center; }
.ds-tr__row.is-head { padding: 12px 0; font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-tr__row .ds-fl__seg button { height: 32px; font-size: 12px; }
.ds-tr__note { padding: 12px 0; }
.ds-tr__reason { display: flex; justify-content: space-between; padding: 8px 12px; border-radius: 12px; background: #f6f8fa; font-size: 14px; }
.ds-ov__row { display: grid; grid-template-columns: .9fr 1.3fr .8fr 1.5fr 1.3fr; gap: 10px; padding: 11px 0; border-bottom: 1px solid #eef1f4; font-size: 13px; align-items: center; }
.ds-ov__row.is-head { font-size: 12px; color: #6b7b88; font-weight: 700; border-bottom-color: #e3e8ec; }
.ds-ov__row > span { display: flex; flex-direction: column; }
.ds-ov__row small { color: #6b7b88; font-size: 12px; }
.ds-ov__row .ds-ad__act { flex-direction: row; }
.ds-ov__bar { display: flex; flex-direction: column; gap: 4px; font-size: 13px; }
@media (max-width: 1100px) { .ds-tr__grid { grid-template-columns: 1fr; } .ds-ov__row { grid-template-columns: 1fr 1fr; } .ds-ov__row.is-head { display: none; } }
.ds-pt__top, .ds-pt__sets { align-self: stretch; align-items: stretch; text-align: left; width: 100%; }
.ds-pt__topopt { width: 100%; }
.ds-pt__topbtns { justify-content: flex-start; }
.ds-ov__row .ds-ad__act { flex-wrap: nowrap; gap: 6px; justify-content: flex-end; }
.ds-ov__row { grid-template-columns: .9fr 1.2fr .7fr 1.4fr 1.6fr; }
.ds-pt__provs { display: flex; flex-direction: column; gap: inherit; }
.ds-ha__grid { display: grid; grid-template-columns: 1fr 1fr 380px; gap: 18px; align-items: start; }
.ds-ha__name { display: flex; align-items: center; gap: 10px; }
.ds-ha__name i { width: 14px; height: 14px; border-radius: 4px; background: var(--hub, #1d6fb8); flex: none; }
.ds-ha__name > span { display: flex; flex-direction: column; }
.ds-ha__chip { background: color-mix(in srgb, var(--hub, #1d6fb8) 12%, #fff); color: color-mix(in srgb, var(--hub, #1d6fb8) 80%, #000); }
.ds-ha__add { display: grid; grid-template-columns: 1fr 1fr 1fr auto; gap: 6px; }
.ds-ha__split { display: flex; height: 14px; border-radius: 999px; overflow: hidden; background: #e8ecef; }
.ds-ha__split i { background: #1d6fb8; }
.ds-ha__split i.is-b { background: #c97a00; }
.ds-ha__req { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #f6f8fa; }
.ds-ha__ok { padding: 9px 12px; border-radius: 12px; background: #e6f6ef; color: #17895e; font-size: 13px; }
.ds-ha__warn { padding: 9px 12px; border-radius: 12px; background: #fff4d6; color: #6b4e00; font-size: 13px; }
.ds-ha__off { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 16px; background: #fde8e8; color: #8a1f1f; font-size: 13px; }
.ds-ha__off b { font-size: 14px; }
.ds-ha__btnbad { background: #8a1f1f !important; color: #fff !important; }
@media (max-width: 1200px) { .ds-ha__grid { grid-template-columns: 1fr; } .ds-ha__add { grid-template-columns: 1fr; } }
.ds-hs__grid { display: grid; grid-template-columns: 380px 1fr 380px; gap: 18px; align-items: start; }
.ds-hs__form { display: flex; flex-direction: column; gap: 10px; }
.ds-hs__form label { display: flex; flex-direction: column; gap: 4px; }
.ds-hs__form small { color: #6b7b88; font-weight: 700; font-size: 12px; }
.ds-hs__sug { display: flex; align-items: center; gap: 12px; padding: 10px 12px; border-radius: 12px; background: #eef6ff; text-align: left; width: 100%; }
.ds-hs__sug.is-off { background: #f6f8fa; opacity: .6; }
.ds-hs__sug i { width: 20px; height: 20px; border-radius: 6px; background: #1d6fb8; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 13px; flex: none; }
.ds-hs__sug.is-off i { background: #c3ccd4; }
.ds-hs__sug > span { flex: 1; display: flex; flex-direction: column; }
.ds-hs__sug small { color: #6b7b88; font-size: 12px; }
.ds-hs__switch { display: flex; justify-content: space-between; align-items: center; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-hs__sw { width: 44px; height: 24px; border-radius: 999px; background: #c3ccd4; position: relative; }
.ds-hs__sw i { position: absolute; top: 3px; left: 3px; width: 18px; height: 18px; border-radius: 50%; background: #fff; transition: left .15s; }
.ds-hs__sw.is-on { background: #17895e; }
.ds-hs__sw.is-on i { left: 23px; }
@media (max-width: 1200px) { .ds-hs__grid { grid-template-columns: 1fr; } }
.ds-ma__grid { display: grid; grid-template-columns: 1fr 420px; gap: 20px; align-items: start; }
.ds-ma__row { display: flex; justify-content: space-between; padding: 12px 14px; border-radius: 14px; background: #f6f8fa; font-size: 14px; }
.ds-ma__row.is-prov { background: #fff0d1; color: #8a5a00; }
@media (max-width: 1100px) { .ds-ma__grid { grid-template-columns: 1fr; } }
.ds-pt__tabs { display: flex; gap: 8px; border-bottom: 1px solid #dfe5ea; }
.ds-pt__tabs button { height: 44px; padding: 0 16px; display: flex; align-items: center; gap: 8px; font-weight: 800; color: #6b7b88; }
.ds-pt__tabs button.is-on { color: #0e2433; box-shadow: inset 0 -3px 0 #f6be00; }
.ds-pt__tabs button span { padding: 2px 9px; border-radius: 999px; background: #e8ecef; color: #6b7b88; font-size: 12px; }
.ds-pt__tabs button.is-on span { background: #0e2433; color: #fff; }
.ds-pt__sms { display: flex; align-items: center; gap: 8px; font-size: 13px; font-weight: 700; color: #0e2433; text-align: left; }
.ds-pt__sms i { width: 18px; height: 18px; border-radius: 5px; background: #c3ccd4; color: #fff; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; flex: none; }
.ds-pt__sms.is-on i { background: #1d6fb8; }
.ds-pt__sms small { font-weight: 400; color: #6b7b88; }
.ds-pt__sms:disabled { opacity: .5; }
.ds-pt__smslink { text-decoration: underline; color: inherit; }
.ds-ph__ai { display: flex; gap: 14px; padding: 14px 18px; border-radius: 18px; background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
.ds-ph__aitext { display: flex; flex-direction: column; gap: 4px; font-size: 14px; color: #4a3800; }
.ds-ph__why { display: flex; flex-direction: column; gap: 8px; padding: 12px 16px; border-radius: 14px; background: #fff4d6; }
.ds-ph__reasons { display: flex; gap: 6px; flex-wrap: wrap; }
.ds-ph__reasons button { height: 32px; padding: 0 12px; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 1px #e5c46a; font-size: 13px; font-weight: 700; color: #6b4e00; }
.ds-ph__reasons button.is-cancel { box-shadow: none; background: transparent; }
.ds-ph__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(340px, 1fr)); gap: 14px; align-items: start; }
.ds-ph__card { display: flex; flex-direction: column; gap: 10px; padding: 16px 18px; box-shadow: inset 4px 0 0 var(--hub, #1d6fb8), 0 1px 0 #e3e8ec, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-ph__head { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-ph__head > span:first-child { display: flex; flex-direction: column; }
.ds-ph__head b { font-size: 17px; }
.ds-ph__head small { color: #6b7b88; font-size: 12px; }
.ds-ph__cities { display: flex; flex-direction: column; gap: 4px; }
.ds-ph__cities > span { display: flex; justify-content: space-between; align-items: center; gap: 8px; padding: 6px 10px; border-radius: 10px; background: #f6f8fa; font-size: 13px; }
.ds-ph__cities button { font-size: 12px; font-weight: 700; color: #1d6fb8; white-space: nowrap; }
.ds-ph__when { align-self: flex-start; }
.ds-ph__when button { height: 30px; font-size: 12px; }
.ds-ph__part { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-ph__part .ds-ph__head b { font-size: 14px; }
.ds-ph__part small { font-size: 12px; color: #33424e; }
.ds-ph__bar { height: 24px; border-radius: 8px; background: #e3e8ec; overflow: hidden; display: flex; }
.ds-ph__bar i { background: #bfe6d4; display: flex; align-items: center; padding-left: 10px; font-size: 12px; font-weight: 700; font-style: normal; white-space: nowrap; }
.ds-ph__truck { align-self: flex-start; }
.ds-ph__tip { color: #33424e; font-size: 13px; }
.ds-ph__btns { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-ph__done { padding: 9px 12px; border-radius: 10px; background: #eef1f4; color: #33424e; font-size: 13px; font-weight: 700; }
.ds-ph__done.is-made { background: #e6f6ef; color: #17895e; }
.ds-pt__transfer.is-bad { background: #fde8e8; color: #8a1f1f; }
.ds-sms__follow { display: block; margin: -2px 0 6px; padding: 8px 12px; border-radius: 10px; background: #f6f8fa; color: #6b7b88; font-size: 12px; }
.ds-wc__head > span.ds-ha__name:first-child { flex-direction: row; align-items: center; }
.ds-ha__add { grid-template-columns: 1fr 1fr; }
.ds-ha__add .ds-te__btn { justify-self: start; }
.ds-wc__towns .ds-wc__chips { justify-content: flex-start; }
.ds-ph__truck.is-none { background: #eef1f4; color: #6b7b88; }
.ds-tp__lock { display: flex; flex-direction: column; gap: 8px; padding: 14px 16px; border-radius: 14px; background: #f6f8fa; }
.ds-tp__lock.is-ok { background: #eefaf4; box-shadow: inset 0 0 0 1px #bfe6d4; }
.ds-tp__lockhead { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
.ds-tp__lockhead small, .ds-tp__lock > small { color: #6b7b88; font-size: 12px; }
.ds-tp__check { display: flex; gap: 10px; align-items: center; font-size: 14px; }
.ds-tp__check i { width: 22px; height: 22px; border-radius: 50%; background: #fde8e8; color: #8a1f1f; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; font-weight: 900; flex: none; }
.ds-tp__check.is-ok i { background: #e6f6ef; color: #17895e; }
.ds-tp__check > span { display: flex; flex-direction: column; }
.ds-tp__check small { color: #6b7b88; font-size: 12px; }
.ds-tl__trip { display: flex; flex-direction: column; gap: 4px; align-items: flex-start; }
.ds-tl__trip b { font-size: 15px; color: #0e2433; }
.ds-tl__trip small, .ds-tl__goes small, .ds-tl__truck small, .ds-tl__boxes small, .ds-tl__status small { color: #6b7b88; font-size: 12px; }
.ds-tl__made { display: inline-flex; align-items: center; height: 22px; padding: 0 8px; border-radius: 999px; font-size: 11px; font-weight: 800; white-space: nowrap; }
.ds-tl__made.is-ai { background: #fff0d1; color: #8a5a00; }
.ds-tl__made.is-plan { background: #e6f4ff; color: #1d5f99; }
.ds-tl__made.is-changed { background: #efeafd; color: #5b3fc4; }
.ds-tl__made.is-manual { background: #eef1f4; color: #33424e; }
.ds-tl__goes { display: flex; flex-direction: column; gap: 2px; min-width: 180px; }
.ds-tl__goes > span { display: flex; align-items: center; gap: 6px; }
.ds-tl__goes i { width: 8px; height: 8px; border-radius: 50%; flex: none; }
.ds-tl__truck { display: flex; align-items: center; gap: 8px; }
.ds-tl__truck > i { width: 32px; height: 32px; border-radius: 50%; background: #eef1f4; display: flex; align-items: center; justify-content: center; font-size: 11px; font-weight: 800; font-style: normal; flex: none; }
.ds-tl__truck > span { display: flex; flex-direction: column; }
.ds-tl__boxes { display: flex; flex-direction: column; gap: 5px; min-width: 190px; }
.ds-tl__bar { height: 8px; border-radius: 999px; background: #e8ecef; display: flex; overflow: hidden; }
.ds-tl__bar i { background: #17895e; }
.ds-tl__bar i.is-l { background: #8fd3b4; }
.ds-tl__status { display: flex; flex-direction: column; gap: 3px; align-items: flex-start; }
.ds-tl__pill { display: inline-flex; align-items: center; height: 26px; padding: 0 10px; border-radius: 999px; font-size: 12px; font-weight: 800; white-space: nowrap; background: #eef1f4; color: #33424e; }
.ds-tl__pill.is-planned, .ds-tl__pill.is-ready { background: #eef6ff; color: #1d5f99; }
.ds-tl__pill.is-loading, .ds-tl__pill.is-back { background: #fff4d6; color: #8a5a00; }
.ds-tl__pill.is-road { background: #e6f4ff; color: #1d5f99; }
.ds-tl__pill.is-closed { background: #e6f6ef; color: #17895e; }
.ds-tl__det { display: flex; flex-direction: column; gap: 14px; }
.ds-tl__detpills { display: flex; gap: 6px; }
.ds-tl__how { display: flex; flex-direction: column; gap: 8px; padding: 14px; border-radius: 14px; background: #fff8e1; }
.ds-tl__how.is-manual { background: #f6f8fa; }
.ds-tl__how > span { display: flex; gap: 8px; font-size: 13px; color: #33424e; }
.ds-tl__how em { width: 18px; flex: none; font-style: normal; }
.ds-tl__facts { display: grid; grid-template-columns: 1fr 1fr; gap: 10px; }
.ds-tl__facts > span { display: flex; flex-direction: column; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-tl__facts small { color: #6b7b88; font-size: 12px; }
.ds-tl__facts b { font-size: 14px; }
.ds-tl__cities { display: flex; flex-direction: column; gap: 6px; }
.ds-tl__cities > span { display: flex; flex-wrap: wrap; gap: 6px; }
.ds-tl__cities > b small { float: right; font-weight: 600; color: #6b7b88; }
/* board 47b: 4 columns, top to bottom then the next column */
.ds-tl__cities ul { margin: 0; padding: 12px 14px 12px 30px; list-style: disc; columns: 4; column-gap: 20px; font-size: 13px; font-weight: 700; background: #f8fafb; border-radius: 14px; }
.ds-tl__cities li { break-inside: avoid; padding: 3px 0; line-height: 1.3; }
.dark .ds-tl__cities ul { background: rgb(255 255 255 / .04); }
@media (max-width: 640px) { .ds-tl__cities ul { columns: 2; } }
.ds-tl__cities li::marker { color: #6b7b88; }
.ds-tl__cities i { height: 28px; padding: 0 10px; border-radius: 999px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 700; font-style: normal; display: flex; align-items: center; }
.ds-tl__btns { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-tl__hint { color: #6b7b88; font-size: 12px; }
.ds-tl__no { font-size: 15px; font-weight: 800; color: #0e2433; text-decoration: none; }
.ds-tl__no:hover { color: #1d6fb8; text-decoration: underline; }

/* ── Part 22e · New trip and Edit trip (boards 44, 44b) ─────────────────────────────── */
.ds-et__head { display: flex; flex-direction: column; gap: 6px; }
.ds-et__head .ds-te__link { font-size: 13px; font-weight: 700; text-decoration: none; }
.ds-et__line { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-et__line .ds-tl__made { height: 26px; font-size: 12px; padding: 0 10px; }
.ds-et__tiles { display: grid; grid-template-columns: repeat(5, minmax(0, 1fr)); gap: 12px; }
.ds-et__tile { gap: 2px; padding: 12px 16px; }
.ds-et__tile small { color: #6b7b88; font-size: 13px; }
.ds-et__tile b { font-size: 24px; font-weight: 900; letter-spacing: -0.01em; }
.ds-et__tile.is-ok b { color: #17895e; }
.ds-et__tile.is-bad b { color: #c0392b; }
.ds-et__tile.is-warn b { color: #8a5a00; }
@media (max-width: 900px) { .ds-et__tiles { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
.dark .ds-et__tile small { color: #9aa7b2; }

.ds-nt { display: flex; flex-direction: column; gap: 18px; }
.ds-nt__top { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-nt__top .ds-te__link { text-decoration: none; }
.ds-nt__plan { height: 40px; padding: 0 16px; border-radius: 10px; font-weight: 800; background: #fff4d6; color: #8a5a00; display: inline-flex; align-items: center; text-decoration: none; }
.ds-nt__grid { display: grid; grid-template-columns: minmax(0, 1fr) 340px; gap: 20px; align-items: start; }
.ds-nt__steps { display: flex; flex-direction: column; gap: 16px; min-width: 0; }
.ds-nt__card { gap: 14px; padding: 20px; }
.ds-nt__h { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-nt__h i { width: 26px; height: 26px; border-radius: 999px; background: #0e2433; color: #fff; font-style: normal; font-size: 13px; font-weight: 800; display: inline-flex; align-items: center; justify-content: center; }
.ds-nt__h b { font-size: 17px; }
.ds-nt__h small { color: #6b7b88; font-size: 13px; }
.ds-nt__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
.ds-nt__two label, .ds-nt__when label { display: flex; flex-direction: column; gap: 6px; font-weight: 700; }
.ds-nt__two label > small, .ds-nt__when label > small { color: #6b7b88; font-size: 13px; }
.ds-nt__opt { display: flex; gap: 12px; align-items: center; text-align: left; padding: 14px 16px; border: 0; border-radius: 14px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; cursor: pointer; color: #0e2433; }
.ds-nt__opt em { font-style: normal; font-size: 22px; width: 40px; height: 40px; border-radius: 12px; background: #fff; display: flex; align-items: center; justify-content: center; flex: none; }
.ds-nt__opt span { display: flex; flex-direction: column; gap: 2px; }
.ds-nt__opt small { color: #6b7b88; font-size: 13px; }
.ds-nt__opt.is-on { background: #eef6ff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-nt__chips { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-nt__chip { height: 36px; padding: 0 14px; border: 0; border-radius: 999px; background: #f1f4f6; color: #33424e; font-weight: 700; font-size: 14px; cursor: pointer; display: inline-flex; align-items: center; gap: 8px; }
.ds-nt__chip i { width: 10px; height: 10px; border-radius: 3px; }
.ds-nt__chip.is-on { background: #0e2433; color: #fff; }
.ds-nt__trucks { display: grid; grid-template-columns: repeat(auto-fill, minmax(190px, 1fr)); gap: 10px; }
.ds-nt__truck { display: flex; flex-direction: column; gap: 4px; text-align: left; padding: 12px 14px; border: 0; border-radius: 14px; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; cursor: pointer; color: #0e2433; }
.ds-nt__truck small { color: #6b7b88; font-size: 12px; }
.ds-nt__truck.is-on { background: #eef6ff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-nt__truck.is-off { opacity: .5; cursor: not-allowed; }
.ds-nt__trow { display: flex; justify-content: space-between; align-items: center; gap: 6px; }
.ds-nt__trow em { font-style: normal; font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-nt__trow em.is-free { background: #e6f6ef; color: #17895e; }
.ds-nt__trow em.is-busy { background: #fff4d6; color: #8a5a00; }
.ds-nt__crew { white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-nt__when { display: grid; grid-template-columns: 1.3fr 1fr 1fr; gap: 14px; align-items: start; }
.ds-nt__field { display: flex; flex-direction: column; gap: 4px; }
.ds-nt__field em { font-style: normal; font-size: 12px; font-weight: 700; }
.ds-nt__field em.is-ok { color: #17895e; }
.ds-nt__field em.is-bad { color: #c0392b; }
.ds-nt__err { color: #c0392b; font-weight: 700; }
.ds-nt__sum { gap: 10px; padding: 20px; position: sticky; top: 84px; }
.ds-nt__sumh { font-size: 17px; }
.ds-nt__row { display: flex; justify-content: space-between; gap: 10px; font-size: 14px; padding: 4px 0; border-bottom: 1px solid #eef1f4; }
.ds-nt__row > span { color: #6b7b88; }
.ds-nt__row b { text-align: right; }
.ds-nt__space { display: flex; flex-direction: column; gap: 6px; padding: 6px 0; }
.ds-nt__space small { color: #6b7b88; font-size: 12px; }
.ds-nt__go, .ds-nt__only { height: 44px; border: 0; border-radius: 12px; font-weight: 800; font-size: 15px; cursor: pointer; }
.ds-nt__go { background: #e5b94a; color: #0e2433; }
.ds-nt__only { background: #fff; box-shadow: inset 0 0 0 1px #dfe5ea; color: #33424e; }
.ds-nt__go:disabled, .ds-nt__only:disabled { opacity: .6; }
.ds-nt__cancel { text-align: center; color: #6b7b88; font-weight: 700; text-decoration: none; font-size: 14px; }
@media (max-width: 1100px) { .ds-nt__grid { grid-template-columns: 1fr; } .ds-nt__sum { position: static; } .ds-nt__when, .ds-nt__two { grid-template-columns: 1fr; } }
.dark .ds-nt__opt, .dark .ds-nt__truck, .dark .ds-nt__chip { background: rgb(255 255 255 / .06); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.dark .ds-nt__opt.is-on, .dark .ds-nt__truck.is-on { box-shadow: inset 0 0 0 2px #5aa7e6; }
.dark .ds-nt__chip.is-on { background: #fff; color: #0e2433; }
.dark .ds-nt__row { border-color: rgb(255 255 255 / .08); }

/* ── New boxes since the trips were made (board 45b) ── */
.ds-nb { display: flex; flex-direction: column; gap: 14px; }
.ds-nb__empty { align-items: flex-start; }
.ds-nb__empty small { color: #6b7b88; }
.ds-nb__apply { flex-direction: row; align-items: center; gap: 14px; box-shadow: inset 0 0 0 2px #e5b94a, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-nb__apply > span { flex: 1; display: flex; flex-direction: column; gap: 3px; }
.ds-nb__apply b { font-size: 17px; }
.ds-nb__apply small { color: #6b7b88; }
.ds-nb__apply .ds-nt__go { padding: 0 22px; }
.ds-nb__list { padding: 0; gap: 0; overflow: hidden; }
.ds-nb__row { display: grid; grid-template-columns: 1.3fr 90px 1.8fr 1.6fr; gap: 14px; align-items: center; padding: 14px 18px; border-top: 1px solid #f1f4f6; }
.ds-nb__head { border-top: 0; font-size: 12px; font-weight: 800; color: #6b7b88; padding: 12px 18px; }
.ds-nb__city { display: flex; flex-direction: column; }
.ds-nb__city small { color: #6b7b88; }
.ds-nb__n { font-size: 18px; }
.ds-nb__trip { display: flex; flex-direction: column; gap: 6px; }
.ds-nb__tline { display: flex; gap: 8px; align-items: center; }
.ds-nb__pill { font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; }
.ds-nb__pill.is-open { background: #e6f6ef; color: #17895e; }
.ds-nb__pill.is-full { background: #fff1c2; color: #8a5a00; }
.ds-nb__space { display: flex; align-items: center; gap: 8px; }
.ds-nb__space .ds-tl__bar { flex: 1; }
.ds-nb__space .ds-tl__bar i { background: #8fd3b4; }
.ds-nb__space small { font-weight: 700; color: #33424e; white-space: nowrap; }
.ds-nb__acts { display: flex; gap: 8px; justify-content: flex-end; flex-wrap: wrap; }
.ds-nb__btn { height: 36px; padding: 0 14px; font-size: 13px; }
.ds-nb__btn.is-anyway { color: #8a5a00; box-shadow: inset 0 0 0 1px #e8c873; }
.ds-nt__go.ds-nb__btn.is-anyway { background: #f2c46b; color: #0e2433; box-shadow: none; }
.ds-nb__modal { position: fixed; inset: 0; z-index: 50; background: rgb(14 36 51 / .35); display: flex; align-items: center; justify-content: center; padding: 20px; }
.ds-nb__pick { width: min(640px, 100%); max-height: calc(100vh - 40px); gap: 12px; }
.ds-nb__ph { display: flex; flex-direction: column; gap: 3px; }
.ds-nb__ph b { font-size: 19px; }
.ds-nb__ph small { color: #6b7b88; }
.ds-nb__meter { display: flex; flex-direction: column; gap: 6px; }
.ds-nb__meter .ds-tl__bar { height: 10px; }
.ds-nb__meter i.is-used { background: #b8c3cc; }
.ds-nb__meter i.is-new { background: #17895e; }
.ds-nb__meter i.is-over { background: #e2a23b; }
.ds-nb__meter small { font-weight: 800; color: #17895e; }
.ds-nb__meter small.is-over { color: #8a5a00; }
.ds-nb__items { display: flex; flex-direction: column; max-height: 340px; overflow: auto; border-radius: 12px; box-shadow: inset 0 0 0 1px #e3e8ec; }
.ds-nb__item { display: flex; align-items: center; gap: 12px; padding: 11px 14px; border: 0; border-bottom: 1px solid #f1f4f6; background: #fff; text-align: left; cursor: pointer; font: inherit; color: inherit; }
.ds-nb__item.is-on { background: #fffbea; }
.ds-nb__item > span { flex: 1; display: flex; flex-direction: column; }
.ds-nb__item small { color: #6b7b88; }
.ds-nb__check { width: 20px; height: 20px; border-radius: 6px; flex: none; display: flex; align-items: center; justify-content: center; font-style: normal; font-size: 12px; font-weight: 900; color: #fff; background: #fff; box-shadow: inset 0 0 0 1px #c3ccd4; }
.ds-nb__item.is-on .ds-nb__check { background: #c99a00; box-shadow: none; }
.ds-nb__tag { font-style: normal; font-size: 11px; font-weight: 800; padding: 3px 9px; border-radius: 999px; background: #eef1f4; color: #33424e; white-space: nowrap; }
.ds-nb__tag.is-combo { background: #f3e9ff; color: #6a2fb0; }
.ds-nb__warn { display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 12px; background: #fff1c2; color: #7a5600; font-size: 13px; font-weight: 700; }
.ds-nb__foot { display: flex; justify-content: space-between; align-items: center; gap: 8px; }
.ds-nb__foot > span { display: flex; gap: 8px; align-items: center; }
.dark .ds-nb__item { background: transparent; }
.dark .ds-nb__item.is-on { background: rgb(201 154 0 / .12); }
@media (max-width: 900px) { .ds-nb__row { grid-template-columns: 1fr 60px; } .ds-nb__trip, .ds-nb__acts { grid-column: 1 / -1; } }

/* ── Scan app · Receive truck: the box goes on a hub trip (board 45d) ── */
.ds-ws__trip { display: flex; flex-direction: column; gap: 6px; padding: 14px; border-radius: 16px; background: #d9f2e6; color: #0e2433; }
.ds-ws__trip.is-new { background: #fff1c2; }
.ds-ws__trip.is-anyway { background: #ffe2b8; }
.ds-ws__trip b.ds-ws__to { font-size: 20px; }
.ds-ws__trip small { font-size: 13px; }
.ds-ws__trip button { height: 40px; border: 0; border-radius: 12px; background: #fff; font: inherit; font-weight: 800; color: #8a5a00; cursor: pointer; }

/* ── Plan trips: Create this trip (board 46) ── */
.ds-pt__one { display: flex; justify-content: flex-end; align-items: center; gap: 12px; border-top: 1px solid #eef1f4; padding-top: 12px; }
.ds-pt__one .ds-nt__go { height: 38px; padding: 0 18px; font-size: 13px; }
.ds-pt__one.is-made { justify-content: space-between; }
.ds-pt__madeone { font-size: 13px; font-weight: 800; padding: 7px 12px; border-radius: 999px; background: #e6f6ef; color: #17895e; }
.ds-pt__trip.is-made { box-shadow: inset 0 0 0 2px #8fd3b4, 0 12px 32px -18px rgb(14 36 51 / .25); }
.dark .ds-pt__one { border-color: rgb(255 255 255 / .08); }

/* ── AI settings · Who can use AI (board 48) ── */
.ds-aa__tabs { display: flex; gap: 6px; margin-bottom: 14px; }
.ds-aa__tabs button { height: 36px; padding: 0 14px; border: 0; border-radius: 10px; background: transparent; font: inherit; font-weight: 800; color: #33424e; cursor: pointer; }
.ds-aa__tabs button.is-on { background: #0e2433; color: #fff; }
.ds-aa { display: grid; grid-template-columns: minmax(0, 1fr) 420px; gap: 18px; align-items: start; }
.ds-aa__main, .ds-aa__side { display: flex; flex-direction: column; gap: 14px; }
.ds-aa__card { display: flex; flex-direction: column; gap: 12px; }
.ds-aa__h { display: flex; flex-direction: column; gap: 2px; }
.ds-aa__h b { font-size: 16px; }
.ds-aa__h small, .ds-aa__add > small, .ds-aa__f small { color: #6b7b88; }
.ds-aa__modes { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-aa__modes button { display: flex; flex-direction: column; align-items: flex-start; gap: 2px; padding: 10px 14px; border: 0; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #d3dae0; font: inherit; text-align: left; cursor: pointer; color: inherit; }
.ds-aa__modes button small { opacity: .75; }
.ds-aa__modes button.is-on { background: #fff7dc; box-shadow: inset 0 0 0 2px #e5b94a; }
.ds-aa__chips { display: flex; flex-wrap: wrap; gap: 8px; align-items: center; }
.ds-aa__chip { height: 32px; padding: 0 6px 0 12px; border-radius: 999px; background: #fff7dc; box-shadow: inset 0 0 0 1px #ecd58a; display: inline-flex; align-items: center; gap: 6px; font-weight: 700; font-size: 13px; }
.ds-aa__chip small { color: #6b7b88; font-weight: 600; }
.ds-aa__chip button { width: 22px; height: 22px; border: 0; border-radius: 50%; background: #fff; cursor: pointer; font-weight: 900; color: #8a5a00; }
.ds-aa__chips.is-small .ds-aa__chip { height: 28px; font-size: 12px; }
.ds-aa__warn { color: #8a5a00; font-weight: 700; }
.ds-aa__add { display: flex; flex-direction: column; gap: 8px; padding: 10px 12px; border-radius: 12px; background: #f6f8fa; }
.ds-aa__sel { height: 34px; border-radius: 10px; border: 0; box-shadow: inset 0 0 0 1px #d3dae0; padding: 0 10px; font: inherit; font-size: 13px; font-weight: 700; background: #fff; max-width: 100%; }
.ds-aa__sel.is-all { background: #e6f6ef; box-shadow: inset 0 0 0 1px #8fd3b4; }
.ds-aa__sel.is-own { background: #fff1c2; box-shadow: inset 0 0 0 1px #e8c873; }
.ds-aa__sel.is-mini { height: 28px; font-size: 12px; }
.ds-aa__groups { display: flex; flex-wrap: wrap; gap: 6px; }
.ds-aa__groups button { height: 30px; padding: 0 12px; border: 0; border-radius: 10px; background: #fff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; font: inherit; font-size: 12px; font-weight: 800; cursor: pointer; }
.ds-aa__list { padding: 0 !important; overflow: hidden; gap: 0; }
.ds-aa__row { display: grid; grid-template-columns: 1.5fr 1.1fr 1.8fr; gap: 12px; align-items: center; padding: 9px 18px; border-top: 1px solid #f3f5f7; }
.ds-aa__head { border-top: 0; font-size: 12px; font-weight: 800; color: #6b7b88; padding: 12px 18px; }
.ds-aa__f { display: flex; flex-direction: column; }
.ds-aa__where { color: #33424e; }
.ds-aa__who { display: flex; flex-direction: column; gap: 6px; align-items: flex-start; }
.ds-aa__fixed { font-size: 12px; font-weight: 700; color: #6b7b88; }
.ds-aa__verdict { padding: 10px 12px; border-radius: 12px; font-size: 13px; font-weight: 700; background: #fff1c2; color: #7a5600; }
.ds-aa__verdict.is-ok { background: #e6f6ef; color: #17895e; }
.ds-aa__prev { display: flex; flex-direction: column; gap: 6px; padding: 10px 12px; border-radius: 12px; background: #f3f5f7; color: #6b7b88; font-size: 13px; }
.ds-aa__prev.is-ai { background: #fff7dc; color: #0e2433; }
.ds-aa__prev em { font-style: normal; color: #6b7b88; padding: 6px 10px; border-radius: 10px; background: #fff; }
.ds-aa__spot { display: flex; justify-content: space-between; font-size: 13px; padding: 4px 0; border-bottom: 1px solid #f3f5f7; }
.ds-aa__spot b { color: #8a1f1f; }
.ds-aa__spot b.is-ok { color: #17895e; }
.dark .ds-aa__modes button, .dark .ds-aa__sel, .dark .ds-aa__groups button { background: transparent; }
@media (max-width: 1100px) { .ds-aa { grid-template-columns: 1fr; } }
.ds-pt__noai { color: #6b7b88; font-size: 14px; }

/* ── Warehouse sections: province or city, optional spots (boards 50, 50b) ── */
.ds-ws__row { grid-template-columns: 7.5rem 1.1fr 0.9fr 1.2fr 2.4fr 2rem; }
.ds-ws__row.has-spots { grid-template-columns: 7.5rem 1fr 0.9fr 1.1fr 2.2fr 1.6fr 2rem; min-width: 72rem; }
.ds-ws__row.is-view { grid-template-columns: 4rem 1.3fr 2fr 6rem 1.6fr; }
.ds-ws__row { align-items: start; }
.ds-ws__by { display: flex; justify-content: flex-end; margin-bottom: 0.5rem; }
.ds-ws__by > span { display: flex; flex-direction: column; gap: 4px; align-items: flex-end; }
.ds-ws__by small { font-weight: 800; color: #6b7b88; }
.ds-ws__seg { display: flex; padding: 4px; border-radius: 12px; background: #fff; box-shadow: inset 0 0 0 1px #d3dae0; }
.ds-ws__seg button { height: 34px; padding: 0 14px; border: 0; border-radius: 9px; font: inherit; font-size: 13px; font-weight: 800; cursor: pointer; background: transparent; color: #33424e; }
.ds-ws__seg button.is-on { background: #0e2433; color: #fff; }
.ds-ws__citynote { padding: 10px 14px; border-radius: 12px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 700; margin-bottom: 0.75rem; }
.ds-ws__places { position: relative; display: block; }
.ds-ws__field { min-height: 40px; border-radius: 10px; box-shadow: inset 0 0 0 1px #d3dae0; background: #fff; display: flex; flex-wrap: wrap; align-items: center; gap: 6px; padding: 6px 8px; }
.ds-ws__field.is-open { box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-ws__chip { height: 28px; padding: 0 4px 0 10px; border-radius: 8px; background: #eef6ff; color: #1d5f99; font-size: 13px; font-weight: 800; display: inline-flex; align-items: center; gap: 4px; }
.ds-ws__chip.is-city { background: #eefaf3; color: #17895e; }
.ds-ws__chip button, .ds-ws__spot button { width: 22px; height: 22px; border: 0; border-radius: 6px; background: transparent; color: inherit; font: inherit; font-weight: 900; cursor: pointer; }
.ds-ws__add { flex: 1; min-width: 120px; height: 28px; border: 0; background: transparent; text-align: left; font: inherit; font-size: 13px; color: #6b7b88; cursor: pointer; }
.ds-ws__pop { position: absolute; top: calc(100% + 6px); left: 0; right: 0; z-index: 30; background: #fff; border-radius: 12px; box-shadow: 0 24px 48px -16px rgb(14 36 51 / .4), inset 0 0 0 1px #e3e8ec; display: flex; flex-direction: column; overflow: hidden; min-width: 18rem; }
.ds-ws__pop input { height: 40px; border: 0; border-bottom: 1px solid #eef1f4; padding: 0 12px; font: inherit; background: #fff; }
.ds-ws__opts { max-height: 300px; overflow: auto; display: flex; flex-direction: column; }
.ds-ws__opts button { display: flex; flex-direction: column; align-items: flex-start; gap: 1px; padding: 9px 12px; border: 0; border-bottom: 1px solid #f5f7f9; background: #fff; font: inherit; text-align: left; cursor: pointer; color: inherit; }
.ds-ws__opts button:hover { background: #f6f8fa; }
.ds-ws__opts small { color: #8a5a00; font-weight: 700; }
.ds-ws__none { padding: 12px; color: #6b7b88; }
.ds-ws__done { height: 38px; border: 0; border-top: 1px solid #eef1f4; background: #f6f8fa; font: inherit; font-weight: 800; cursor: pointer; }
.ds-ws__new { color: #1d5f99; }
.ds-ws__spots { display: flex; flex-direction: column; gap: 6px; }
.ds-ws__spotsw { display: flex; align-items: center; gap: 8px; }
.ds-ws__spotsw small { font-weight: 800; color: #33424e; }
.ds-ws__spotlist { display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
.ds-ws__spot { height: 26px; padding: 0 2px 0 8px; border-radius: 7px; background: #f3f5f7; box-shadow: inset 0 0 0 1px #d3dae0; font-size: 12px; font-weight: 800; display: inline-flex; align-items: center; }
.ds-ws__addspot { height: 26px; padding: 0 10px; border: 0; border-radius: 7px; background: #fff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; font: inherit; font-size: 12px; font-weight: 800; cursor: pointer; }
.ds-ws__toggle.is-new { margin-top: 0.6rem; padding: 10px; border-radius: 12px; background: #f4f9ff; box-shadow: inset 0 0 0 1px #b9cfe6; }
.ds-ws__newpill { font-style: normal; font-size: 11px; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #e8f1fb; color: #1d5f99; margin-left: 4px; }
.ds-ws__spotnote { color: #1d5f99; }
.dark .ds-ws__field, .dark .ds-ws__pop, .dark .ds-ws__pop input, .dark .ds-ws__opts button, .dark .ds-ws__seg { background: rgb(255 255 255 / .04); }
/* Scan app · unload: optional spot (board 50) */
.ds-sx__spoth { display: block; font-size: 13px; color: #9fb0bc; font-weight: 800; margin-top: 10px; }
.ds-sx__spots { display: grid; grid-template-columns: repeat(3, 1fr); gap: 8px; margin-top: 6px; }
.ds-sx__spots button { height: 54px; border: 0; border-radius: 14px; background: rgb(255 255 255 / .08); color: #fff; font: inherit; font-weight: 900; font-size: 18px; cursor: pointer; }
.ds-sx__skip { width: 100%; height: 46px; margin-top: 8px; border: 0; border-radius: 14px; background: rgb(255 255 255 / .06); color: #c8d3dc; font: inherit; font-weight: 800; cursor: pointer; }

/* Scan app · Pick boxes (board 49) */
.ds-pk__mine { display: flex; flex-direction: column; gap: 0.4rem; width: 100%; padding: 0.9rem; border-radius: 1.2rem; text-align: left; color: inherit; background: rgb(246 190 0 / .14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
.ds-pk__mine small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__row { display: flex; justify-content: space-between; align-items: center; }
.ds-pk__row b { font-size: 1.15rem; }
.ds-pk__row em { font-style: normal; font-size: 0.75rem; font-weight: 800; color: var(--sa-gold); }
.ds-pk__bar { height: 6px; border-radius: 99px; background: rgb(255 255 255 / .1); overflow: hidden; }
.ds-pk__bar i { display: block; height: 100%; background: var(--sa-ok); }
.ds-pk__open { display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem 0.9rem; border-radius: 1.2rem; background: rgb(255 255 255 / .05); }
.ds-pk__open > span { flex: 1; display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-pk__open small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__open button { height: 2.5rem; padding: 0 0.9rem; border-radius: 0.75rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; flex: none; }
.ds-pk__foot { display: block; color: #7f93a1; font-size: 0.78rem; line-height: 1.45; }
.ds-pk__list { display: flex; flex-direction: column; gap: 0.5rem; }
.ds-pk__group { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.65rem 0.75rem; border-radius: 0.9rem; background: rgb(255 255 255 / .05); }
.ds-pk__gh { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; }
.ds-pk__gh b { font-size: 0.9rem; }
.ds-pk__gh b i { display: inline-block; width: 10px; height: 10px; border-radius: 3px; margin-right: 6px; }
.ds-pk__gh small { font-weight: 800; color: #9fb0bc; }
.ds-pk__gh small.is-done { color: var(--sa-ok); }
.ds-pk__boxes { display: flex; flex-wrap: wrap; gap: 5px; }
.ds-pk__box { height: 28px; padding: 0 9px; border-radius: 8px; font-size: 0.78rem; font-weight: 800; display: inline-flex; align-items: center; gap: 5px; background: rgb(255 255 255 / .08); color: #fff; }
.ds-pk__box small { font-weight: 700; opacity: .75; font-size: 0.68rem; }
.ds-pk__box.is-combo { box-shadow: inset 0 0 0 1px rgb(90 168 255 / .7); }
.ds-pk__box.is-picked { background: rgb(52 195 143 / .16); color: #7fe0b8; }
.ds-pk__box.is-mine { background: rgb(52 195 143 / .3); color: #fff; }
.ds-pk__box.is-missing { background: rgb(240 169 59 / .2); color: #f3c98a; }
.ds-pk__hit { display: flex; justify-content: space-between; align-items: center; }
.ds-pk__hit small { font-weight: 800; color: #c8d3dc; }
.ds-pk__sheet strong { font-size: 1.2rem; }
.ds-pk__sheet.is-ok strong { color: #7fe0b8; }
.ds-pk__sheet.is-warn strong { color: #f3c98a; }
.ds-pk__sheet.is-bad strong { color: #ff9d93; }
.ds-pk__undo { height: 2.6rem; border-radius: 0.8rem; background: #fff; color: #8a1f1f; font-weight: 800; }
.ds-pk__ready { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.9rem; border-radius: 1.1rem; background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .45); }
.ds-pk__ready b { color: #7fe0b8; font-size: 1.05rem; }
.ds-pk__ready span { color: #c8d3dc; font-size: 0.88rem; }

/* Picking (office, board 49) */
.ds-pg { display: flex; flex-direction: column; gap: 1rem; }
.ds-pg__card { background: #fff; border-radius: 1rem; box-shadow: 0 1px 0 #e3e8ec, 0 12px 32px -20px rgb(14 36 51 / .25); overflow: hidden; }
.dark .ds-pg__card { background: rgb(255 255 255 / .04); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .08); }
.ds-pg__head, .ds-pg__row { display: grid; grid-template-columns: 150px 1.1fr 1.6fr 1.3fr 140px; gap: 12px; padding: 11px 16px; align-items: center; }
.ds-pg__head { font-size: 12px; font-weight: 800; color: #6b7b88; border-bottom: 1px solid #eef1f4; }
.ds-pg__row { border-bottom: 1px solid #f3f5f7; }
.dark .ds-pg__head, .dark .ds-pg__row { border-color: rgb(255 255 255 / .06); }
.ds-pg__trip { display: flex; flex-direction: column; }
.ds-pg__trip b { font-size: 15px; }
.ds-pg__trip small, .ds-pg__secs { color: #6b7b88; font-size: 12px; }
.ds-pg__pickers { display: flex; flex-wrap: wrap; gap: 6px; align-items: center; position: relative; }
.ds-pg__chip { height: 28px; padding: 0 5px 0 10px; border-radius: 999px; background: #fff7dc; box-shadow: inset 0 0 0 1px #ecd58a; display: inline-flex; align-items: center; gap: 5px; font-size: 12px; font-weight: 800; color: #0e2433; }
.ds-pg__chip button { width: 20px; height: 20px; border-radius: 50%; background: #fff; font-weight: 900; color: #8a5a00; }
.ds-pg__add { height: 28px; padding: 0 10px; border-radius: 10px; font-size: 12px; font-weight: 800; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; background: #fff; }
.ds-pg__none { color: #8a5a00; font-weight: 700; font-size: 12px; }
.ds-pg__sug { width: 100%; display: flex; gap: 6px; align-items: center; padding: 6px 8px; border-radius: 10px; background: #fff7dc; color: #0e2433; }
.ds-pg__sug small { flex: 1; font-weight: 700; }
.ds-pg__sug small span { color: #6b7b88; font-weight: 600; }
.ds-pg__sug button { height: 26px; padding: 0 12px; border-radius: 10px; background: #e5b94a; font-size: 12px; font-weight: 800; color: #0e2433; }
.ds-pg__pop { position: absolute; z-index: 30; top: 32px; left: 0; width: 240px; max-height: 260px; overflow: auto; background: #fff; border-radius: 12px; box-shadow: 0 18px 40px -16px rgb(14 36 51 / .45), inset 0 0 0 1px #e3e8ec; padding: 6px; display: flex; flex-direction: column; }
.dark .ds-pg__pop { background: #1b2a36; }
.ds-pg__pop button { text-align: left; padding: 7px 10px; border-radius: 8px; font-size: 13px; display: flex; justify-content: space-between; gap: 8px; }
.ds-pg__pop button:hover { background: #f3f5f7; }
.dark .ds-pg__pop button:hover { background: rgb(255 255 255 / .06); }
.ds-pg__pop small { color: #6b7b88; }
.ds-pg__prog { display: flex; flex-direction: column; gap: 5px; }
.ds-pg__prog > span:first-child { height: 8px; border-radius: 99px; background: #eef1f4; overflow: hidden; }
.ds-pg__prog > span:first-child i { display: block; height: 100%; background: #17895e; }
.ds-pg__prog > small { font-weight: 700; color: #33424e; font-size: 12px; }
.dark .ds-pg__prog > small { color: #c8d3dc; }
.ds-pg__miss { color: #8a5a00; font-weight: 700; font-size: 12px; display: flex; flex-wrap: wrap; gap: 4px; align-items: center; }
.ds-pg__miss button { font-size: 11px; font-weight: 800; color: #1d5f99; text-decoration: underline; }
.ds-pg__st { justify-self: start; height: 26px; padding: 0 10px; border-radius: 999px; font-size: 12px; font-weight: 800; display: inline-flex; align-items: center; }
.ds-pg__st.is-ready { background: #e6f6ef; color: #17895e; }
.ds-pg__st.is-picking { background: #e8f1fb; color: #1d5f99; }
.ds-pg__st.is-wait { background: #fff1c2; color: #8a5a00; }
.ds-pg__log { padding: 14px 16px; display: flex; flex-direction: column; gap: 4px; }
.ds-pg__log > span { display: flex; gap: 10px; font-size: 13px; padding: 3px 0; border-bottom: 1px solid #f3f5f7; }
.dark .ds-pg__log > span { border-color: rgb(255 255 255 / .06); }
.ds-pg__log small { color: #6b7b88; width: 64px; flex: none; }
.ds-pg__empty { padding: 28px 16px; color: #6b7b88; text-align: center; }
@media (max-width: 900px) { .ds-pg__head { display: none; } .ds-pg__row { grid-template-columns: 1fr; } }

/* Pick boxes: a shorter camera, the pick list under it */

/* Scan app and Driver app camera (board 51): wide frame for the stickers, camera off, dark, hard to read, photos */
.ds-sa__cam .ds-sa__frame { width: min(86vw, 21rem); height: min(30vw, 7.5rem); }
.ds-cx__off { position: absolute; inset: 0; z-index: 4; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 0.5rem; background: #05090c; color: #fff; text-align: center; padding: 1.5rem; }
.ds-cx__off span { display: grid; place-items: center; width: 4rem; height: 4rem; border-radius: 50%; background: rgb(255 255 255 / .1); font-size: 1.6rem; }
.ds-cx__off b { font-size: 1rem; }
.ds-cx__off small { max-width: 17rem; color: #9fb0bc; font-size: 0.8rem; line-height: 1.4; }
.ds-cx__dark { position: absolute; left: 1rem; right: 1rem; top: 52%; z-index: 3; display: flex; align-items: center; gap: 0.5rem; padding: 0.5rem 0.65rem; border-radius: 0.8rem; background: rgb(10 18 25 / .88); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
.ds-cx__dark span { flex: 1; font-size: 0.82rem; font-weight: 800; color: #ffe08a; }
.ds-cx__dark button { height: 2rem; padding: 0 0.8rem; border-radius: 0.6rem; background: var(--sa-gold); color: #0a1219; font-weight: 900; }
.ds-cx__hard { position: absolute; left: 1rem; right: 1rem; top: 60%; z-index: 3; height: 3.4rem; border-radius: 1rem; background: var(--sa-gold); color: #0a1219; font-size: 1rem; font-weight: 900; }
.ds-cx__type { position: absolute; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; flex-direction: column; gap: 0.5rem; padding: 0.9rem 1rem calc(env(safe-area-inset-bottom) + 1rem); border-radius: 1.5rem 1.5rem 0 0; background: #0f1d27; box-shadow: 0 -16px 40px rgb(0 0 0 / .45); }
.ds-cx__type > small { color: #9fb0bc; font-size: 0.8rem; }
.ds-cx__field { display: flex; align-items: center; gap: 0.5rem; height: 3.2rem; padding-left: 0.9rem; border-radius: 0.9rem; box-shadow: inset 0 0 0 2px var(--sa-gold); }
.ds-cx__field b { font-size: 1.4rem; font-weight: 900; letter-spacing: .08em; }
.ds-cx__field i { width: 2px; height: 1.6rem; background: var(--sa-gold); margin-right: auto; animation: ds-blink 1s steps(2) infinite; }
.ds-cx__field button { height: 100%; padding: 0 1.2rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; font-weight: 900; font-size: 1rem; }
@keyframes ds-blink { 50% { opacity: 0; } }
.ds-cx__keys { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.4rem; }
.ds-cx__keys button { height: 3rem; border-radius: 0.8rem; background: rgb(255 255 255 / .1); color: #fff; font-size: 1.3rem; font-weight: 800; }
.ds-cx__keys button:active { background: rgb(255 255 255 / .2); }
.ds-cx__back { height: 2.4rem; color: #9fb0bc; font-weight: 800; }
.ds-cx__chips { position: absolute; left: 1rem; right: 1rem; top: 50%; z-index: 2; display: flex; flex-wrap: wrap; gap: 0.35rem; pointer-events: none; }
.ds-cx__chips span { height: 1.7rem; padding: 0 0.7rem; border-radius: 999px; font-size: 0.78rem; font-weight: 800; display: inline-flex; align-items: center; pointer-events: auto; }
.ds-cx__chips .is-up { background: rgb(90 168 255 / .22); color: #a8d0ff; }
.ds-cx__chips .is-ok { background: rgb(52 195 143 / .2); color: #7fe0b8; }
.ds-cx__chips .is-bad { background: rgb(255 107 94 / .25); color: #ffb3ab; }
.ds-cx__chips .is-torch { background: rgb(246 190 0 / .2); color: #ffe08a; }
.ds-snap { display: flex; flex-wrap: wrap; align-items: center; gap: 0.5rem; }
.ds-snap .ds-sa__shot { position: relative; width: 3.6rem; height: 3.6rem; flex: none; border-radius: 0.75rem; overflow: hidden; }
.ds-snap .ds-sa__shot img { width: 100%; height: 100%; object-fit: cover; }
.ds-snap .ds-sa__shot b { position: absolute; left: 0; right: 0; bottom: 0; text-align: center; font-size: 0.65rem; font-weight: 900; padding: 1px 0; background: rgb(0 0 0 / .6); color: #a8d0ff; }
.ds-snap .ds-sa__shot b.is-done { color: #7fe0b8; }
.ds-snap .ds-sa__shot b.is-bad { color: #ffb3ab; }
.ds-snap__here { flex: 1; min-width: 9rem; height: 3.6rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0a1219; font-size: 0.95rem; font-weight: 900; }
.ds-snap__app { width: 5.5rem; height: 3.6rem; flex: none; border-radius: 0.9rem; background: rgb(255 255 255 / .1); color: #fff; font-size: 0.78rem; font-weight: 800; line-height: 1.2; display: flex; flex-direction: column; align-items: center; justify-content: center; }
.ds-snap__app small { color: #9fb0bc; font-weight: 700; }
.ds-snap__note { width: 100%; margin: 0; color: #9fb0bc; font-size: 0.8rem; }
.ds-sa__primary.is-light { background: rgb(255 255 255 / .92); color: #0a1219; }
.ds-sx__skel { position: absolute; top: calc(env(safe-area-inset-top) + 5.2rem); left: 1rem; right: 1rem; z-index: 3; display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem 0.9rem; border-radius: 0.9rem; background: rgb(10 18 25 / .82); backdrop-filter: blur(8px); }
.ds-sx__skel i { display: block; height: 0.7rem; border-radius: 0.35rem; background: rgb(255 255 255 / .1); animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sx__skel i:nth-child(1) { width: 60%; } .ds-sx__skel i:nth-child(2) { width: 85%; } .ds-sx__skel i:nth-child(3) { width: 40%; }
.ds-sx__skel small { color: #7f93a1; font-size: 0.75rem; }
@keyframes ds-skel { 50% { opacity: .45; } }

/* Which camera (board 52) */
.ds-cx__cam { position: absolute; left: 1rem; top: 26%; z-index: 2; height: 1.75rem; padding: 0 0.7rem; border-radius: 999px; display: inline-flex; align-items: center; font-size: 0.78rem; font-weight: 800; background: rgb(255 255 255 / .12); color: #e6edf2; backdrop-filter: blur(6px); }
.ds-cx__cam.is-front { background: rgb(255 107 94 / .25); color: #ffb3ab; }
.ds-cx__dark.is-front { box-shadow: inset 0 0 0 1px rgb(255 107 94 / .6); }
.ds-cx__dark.is-front span { color: #ffb3ab; }
.ds-cx__cams > b { font-size: 1.05rem; }
.ds-cx__cams > button:not(.ds-cx__back) { display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem; border-radius: 0.9rem; text-align: left; color: #fff; background: rgb(255 255 255 / .05); }
.ds-cx__cams > button.is-on { background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .5); }
.ds-cx__cams > button.is-front { opacity: .75; }
.ds-cx__cams > button > span:first-child { font-size: 1.1rem; }
.ds-cx__cams > button > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-cx__cams > button small { color: #9fb0bc; font-size: 0.78rem; }
.ds-cx__cams > button em { font-style: normal; font-weight: 900; color: #34c38f; }

/* Scan app start screen (board 54) */
.ds-sh__resume { display: flex; align-items: center; gap: 0.8rem; width: 100%; padding: 0.9rem 1rem; border-radius: 1.4rem; text-align: left; background: var(--sa-gold); color: #0a1219; box-shadow: 0 16px 30px -18px rgb(246 190 0 / .8); transition: transform .12s; }
.ds-sh__resume:active, .ds-sh__tile:active { transform: scale(.96); }
.ds-sh__ring { position: relative; width: 3.3rem; height: 3.3rem; flex: none; border-radius: 50%; background: conic-gradient(#0a1219 calc(var(--p) * 1%), rgb(10 18 25 / .15) 0); display: grid; place-items: center; }
.ds-sh__ring::before { content: ''; position: absolute; inset: 6px; border-radius: 50%; background: var(--sa-gold); }
.ds-sh__ring b { position: relative; font-size: 0.8rem; font-weight: 900; }
.ds-sh__resumetext { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1px; }
.ds-sh__resumetext small { font-size: 0.74rem; font-weight: 800; opacity: .7; }
.ds-sh__resumetext strong { font-size: 1.02rem; font-weight: 900; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-sh__go { flex: none; height: 2rem; padding: 0 0.8rem; border-radius: 999px; background: #0a1219; color: var(--sa-gold); font-size: 0.8rem; font-weight: 900; display: inline-flex; align-items: center; }
.ds-sh__stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: 0.5rem; }
.ds-sh__stats > span { display: flex; flex-direction: column; gap: 2px; padding: 0.6rem 0.75rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-sh__stats b { font-size: 1.25rem; font-weight: 800; }
.ds-sh__stats small { color: var(--sa-muted); font-size: 0.7rem; font-weight: 700; }
.ds-sh__stats .is-bad b { color: #ff9d93; }
.ds-sh__grid { display: grid; grid-template-columns: 1fr 1fr; gap: 0.65rem; }
.ds-sh__tile { position: relative; min-height: 8rem; display: flex; flex-direction: column; align-items: flex-start; gap: 0.35rem; padding: 0.9rem; border-radius: 1.25rem; text-align: left; color: inherit; background: linear-gradient(160deg, rgb(255 255 255 / .09), rgb(255 255 255 / .03)); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .07); transition: transform .12s, opacity .2s; }
.ds-sh__tile.is-done { background: rgb(255 255 255 / .03); }
.ds-sh__tile.is-done strong, .ds-sh__tile.is-done .ds-sh__chip { opacity: .7; }
.ds-sh__chip { width: 2.6rem; height: 2.6rem; border-radius: 0.85rem; display: grid; place-items: center; color: var(--c); background: color-mix(in srgb, var(--c) 16%, transparent); }
.ds-sh__chip svg { width: 1.35rem; height: 1.35rem; }
.ds-sh__tile strong { margin-top: 0.25rem; font-size: 1rem; font-weight: 800; line-height: 1.2; }
.ds-sh__tile small { color: var(--sa-muted); font-size: 0.75rem; line-height: 1.3; }
.ds-sh__badge { position: absolute; top: 0.75rem; right: 0.75rem; min-width: 2.1rem; height: 1.5rem; padding: 0 0.55rem; border-radius: 999px; display: inline-flex; align-items: center; justify-content: center; font-size: 0.7rem; font-weight: 900; color: var(--sa-muted); background: rgb(255 255 255 / .06); }
.ds-sh__badge.is-on { background: var(--c); color: #0a1219; }
.ds-sh__badge.is-wait { animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sh__opening { position: fixed; inset: 0; z-index: 60; flex-direction: column; gap: 0.7rem; padding: calc(env(safe-area-inset-top) + 5.5rem) 1rem 1rem; background: #0b1620; }
.ds-sh__opening i { display: block; height: 5.2rem; border-radius: 1.25rem; background: rgb(255 255 255 / .05); animation: ds-skel 1.2s ease-in-out infinite; }
.ds-sh__opening small { color: var(--sa-muted); text-align: center; }

/* Pick boxes (board 55): full-screen camera, next box on it, short messages, the list in a pull-up sheet */
.ds-sa__scan.is-pick .ds-sa__controls { bottom: calc(env(safe-area-inset-bottom) + 7.4rem); transition: bottom .25s; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__controls { bottom: calc(62dvh + 0.5rem); }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__frame { top: 22%; }
.ds-pk__next { position: absolute; left: 1rem; top: calc(env(safe-area-inset-top) + 5.2rem); z-index: 3; max-width: calc(100% - 2rem); height: 1.9rem; padding: 0 0.8rem; border-radius: 999px; display: inline-flex; align-items: center; font-size: 0.8rem; font-weight: 800; color: #9ef0e6; background: rgb(46 196 182 / .22); backdrop-filter: blur(6px); white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
/* board 56: dark glass messages; only the title, the sign and the edge have the colour */
.ds-pk__msg { position: absolute; left: 1rem; right: 1rem; top: 46%; z-index: 6; display: flex; flex-direction: column; gap: 0.4rem; pointer-events: none; }
.ds-pk__msg > * { pointer-events: auto; }
.ds-sa .ds-pk__toast { --c: #5be3a8; display: flex; align-items: center; gap: 0.6rem; padding: 0.75rem 0.75rem 0.75rem 0.85rem; border-radius: 1.1rem; color: #fff; background: rgb(10 18 25 / .8); -webkit-backdrop-filter: blur(14px) saturate(140%); backdrop-filter: blur(14px) saturate(140%); box-shadow: inset 3px 0 0 var(--c), inset 0 0 0 1px rgb(255 255 255 / .08), 0 16px 30px -18px rgb(0 0 0 / .55); }
.ds-sa .ds-pk__toast.is-warn { --c: #ffd24d; color: #fff; }
.ds-sa .ds-pk__toast.is-bad { --c: #ff8a80; color: #fff; }
.ds-sa .ds-pk__toast.is-ok { color: #fff; }
.ds-pk__sign { width: 2.2rem; height: 2.2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: var(--c); color: #0a1219; font-weight: 900; font-size: 1.05rem; }
.ds-pk__words { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ds-pk__words b { font-size: 1.06rem; font-weight: 900; color: var(--c); }
.ds-pk__words small { font-size: 0.8rem; font-weight: 600; color: rgb(255 255 255 / .92); }
.ds-pk__undo2 { flex: none; height: 2.2rem; padding: 0 0.75rem; border-radius: 0.65rem; background: rgb(255 255 255 / .92); color: #0a1219; font-weight: 800; font-size: 0.8rem; }
.ds-pk__ok { flex: none; height: 2.2rem; padding: 0 0.9rem; border-radius: 0.65rem; background: var(--c); color: #0a1219; font-weight: 900; font-size: 0.85rem; }
.ds-pk__after { align-self: center; display: flex; align-items: center; gap: 0.5rem; }
.ds-pk__after small { color: #fff; font-size: 0.7rem; font-weight: 800; text-shadow: 0 1px 2px rgb(0 0 0 / .6); }
.ds-pk__after button { height: 1.6rem; padding: 0 0.6rem; border-radius: 999px; background: rgb(10 18 25 / .75); color: #fff; font-size: 0.7rem; font-weight: 800; }
.ds-pk__timer { width: 3.5rem; height: 4px; border-radius: 9px; background: rgb(255 255 255 / .25); overflow: hidden; }
.ds-pk__timer i { display: block; height: 100%; background: #5be3a8; transition: width .25s linear; }
.ds-pk__last { position: fixed; left: 1rem; top: calc(env(safe-area-inset-top) + 7.6rem); display: inline-flex; align-items: center; gap: 0.5rem; height: 2rem; padding: 0 0.3rem 0 0.8rem; border-radius: 999px; background: rgb(10 18 25 / .8); box-shadow: inset 0 0 0 1px rgb(91 227 168 / .5); color: #5be3a8; font-size: 0.78rem; }
.ds-pk__last button { height: 1.5rem; padding: 0 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .9); color: #0a1219; font-weight: 800; font-size: 0.72rem; }
.ds-pk__sheet2 { position: fixed; left: 0; right: 0; bottom: 0; z-index: 5; display: flex; flex-direction: column; max-height: 62dvh; padding-bottom: env(safe-area-inset-bottom); border-radius: 1.5rem 1.5rem 0 0; background: #0f1d27; box-shadow: 0 -16px 40px rgb(0 0 0 / .45); }
.ds-pk__sheet2.is-open { height: 62dvh; }
.ds-pk__peek { display: flex; flex-direction: column; gap: 0.5rem; width: 100%; padding: 0.5rem 1rem 0.8rem; text-align: left; color: #fff; }
.ds-pk__peek .ds-sa__grab { align-self: center; }
.ds-pk__peekrow { display: flex; align-items: center; gap: 0.6rem; }
.ds-pk__peekrow > span { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 1px; }
.ds-pk__peekrow b { font-size: 0.95rem; font-weight: 800; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-pk__peekrow small { color: #9fb0bc; font-size: 0.8rem; }
.ds-pk__peekrow em { flex: none; font-style: normal; height: 2rem; padding: 0 0.8rem; border-radius: 999px; background: rgb(255 255 255 / .1); display: inline-flex; align-items: center; font-weight: 800; font-size: 0.82rem; }
.ds-pk__peek .ds-pk__bar i { background: #2ec4b6; }
.ds-pk__goload { margin: 0 1rem 0.8rem; }
.ds-pk__sheet2 .ds-pk__list { flex: 1; overflow-y: auto; padding: 0.2rem 1rem 1rem; }
@media (min-width: 700px) { .ds-pk__sheet2 { left: 50%; right: auto; width: 34rem; transform: translateX(-50%); } }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__type, .ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-cx__cam { display: none; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-sa__frame { top: 17%; transform: translate(-50%, -50%) scale(.85); }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-pk__msg { top: 5.4rem; }
.ds-sa__scan.is-pick:has(.ds-pk__sheet2.is-open) .ds-pk__next { display: none; }

/* Same number on two boxes (board 57): pick the receiver */
.ds-which { gap: 0.6rem; }
.ds-which__head { display: flex; align-items: center; gap: 0.6rem; }
.ds-which__head > span:first-child { width: 2.3rem; height: 2.3rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #ffd24d; color: #0a1219; font-weight: 900; }
.ds-which__head > span:last-child { display: flex; flex-direction: column; gap: 2px; }
.ds-which__head strong { color: #ffd24d; font-size: 1.05rem; }
.ds-which__head small { color: #c8d3dc; font-size: 0.82rem; }
.ds-which__opt { display: flex; align-items: center; gap: 0.75rem; width: 100%; padding: 0.85rem 0.95rem; border-radius: 1rem; text-align: left; color: #fff; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.ds-which__opt:active { transform: scale(.98); }
.ds-which__opt > span { flex: 1; min-width: 0; display: flex; flex-direction: column; gap: 2px; }
.ds-which__opt strong { font-size: 1.3rem; font-weight: 800; letter-spacing: -0.01em; }
.ds-which__opt small { color: #c8d3dc; font-size: 0.82rem; }
.ds-which__opt em { font-style: normal; color: #8fa2b0; font-size: 0.75rem; }
.ds-which__opt > b { color: #9fb0bc; font-size: 1.4rem; }
.ds-ws__same { margin: 0.4rem 0 0.2rem; padding: 0.45rem 0.7rem; border-radius: 0.6rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.85rem; }
.dark .ds-ws__same { background: rgb(255 210 77 / .14); color: #ffd24d; }
.ds-ws__result + .ds-ws__result { margin-top: 0.45rem; }
/* Search Invoices: delivered rows greyed, shared numbers flagged (board 57) */
.fi-ta-row.ds-row-delivered > td { opacity: .5; }
.fi-ta-row.ds-row-delivered:hover > td { opacity: .8; }
.ds-same-no .fi-ta-text-description, .ds-same-no p:last-child { color: #b45309 !important; font-weight: 700; }

/* Which one? on a desk scanner (board 58) */
.ds-which-desk { display: flex; flex-direction: column; gap: 0.7rem; padding: 1rem; margin-bottom: 0.75rem; border-radius: 1rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.dark .ds-which-desk { background: rgb(255 210 77 / .08); box-shadow: inset 0 0 0 1px rgb(255 210 77 / .3); }
.ds-which-desk__head { display: flex; align-items: center; gap: 0.6rem; }
.ds-which-desk__head > span:first-child { width: 2rem; height: 2rem; flex: none; border-radius: 50%; display: grid; place-items: center; background: #ffd24d; color: #0a1219; font-weight: 900; }
.ds-which-desk__head > span:last-child { display: flex; flex-direction: column; }
.ds-which-desk__head strong { font-size: 1rem; }
.ds-which-desk__head small, .ds-which-desk__hint { color: #6b7b88; font-size: 0.8rem; }
.ds-which-desk__grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(14rem, 1fr)); gap: 0.6rem; }
.ds-which-desk__opt { position: relative; display: flex; flex-direction: column; gap: 2px; padding: 0.8rem 0.9rem 0.8rem 2.6rem; border-radius: 0.8rem; text-align: left; background: #fff; box-shadow: 0 1px 0 #e3e8ec, 0 8px 20px -16px rgb(14 36 51 / .4); }
.dark .ds-which-desk__opt { background: rgb(255 255 255 / .05); }
.ds-which-desk__opt:hover { box-shadow: inset 0 0 0 2px #f6be00; }
.ds-which-desk__opt kbd { position: absolute; left: 0.8rem; top: 0.85rem; width: 1.3rem; height: 1.3rem; border-radius: 0.35rem; display: grid; place-items: center; font-size: 0.75rem; font-weight: 800; background: #0e2433; color: #fff; }
.ds-which-desk__opt strong { font-size: 1.1rem; }
.ds-which-desk__opt small { color: #33424e; font-size: 0.82rem; }
.ds-which-desk__opt em { font-style: normal; color: #6b7b88; font-size: 0.75rem; }
.ds-sa .ds-which { z-index: 60; }
.ds-which__of { display: inline-block; margin-left: 0.35rem; padding: 0 0.45rem; border-radius: 999px; background: #ffd24d; color: #0a1219; font-weight: 800; font-size: 0.72rem; }

/* Users and Crew (board 59/60) */
.ds-us__person { display: flex; align-items: center; gap: 0.7rem; min-width: 14rem; }
.ds-us__av { width: 2.4rem; height: 2.4rem; flex: none; border-radius: 50%; display: grid; place-items: center; font-weight: 800; font-size: 0.8rem; color: #fff; object-fit: cover; }
.ds-us__who { display: flex; flex-direction: column; gap: 1px; min-width: 0; }
.ds-us__who > span { display: flex; align-items: center; gap: 0.4rem; }
.ds-us__who b { font-size: 0.92rem; color: #0e2433; }
.dark .ds-us__who b { color: #fff; }
.ds-us__who small { color: #6b7b88; font-size: 0.78rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 18rem; }
.ds-us__admin { font-style: normal; font-size: 0.68rem; font-weight: 800; padding: 1px 7px; border-radius: 999px; background: #0e2433; color: #f6be00; }
.ds-us__works { display: flex; flex-direction: column; align-items: flex-start; gap: 3px; }
.ds-us__chip { font-size: 0.72rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; white-space: nowrap; }
.ds-us__works small { color: #51616d; font-size: 0.78rem; }
.ds-us__status { display: inline-flex; align-items: center; gap: 0.4rem; font-size: 0.82rem; font-weight: 700; color: #17895e; }
.ds-us__status i { width: 0.5rem; height: 0.5rem; border-radius: 50%; background: currentColor; }
.ds-us__status.is-off { color: #9aa7b1; }
.fi-ta-row.ds-us__off > td { opacity: .6; }
.ds-us__noapp { display: block; padding: 0.5rem 0.75rem; border-radius: 0.6rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.82rem; }
.ds-us__panels .fi-fo-toggle-buttons-btn, .ds-us__chips .fi-fo-toggle-buttons-btn { border-radius: 999px; }
.ds-us__av.is-sm { width: 1.8rem; height: 1.8rem; font-size: 0.68rem; }
.ds-cr { display: flex; flex-direction: column; gap: 1rem; }
.ds-cr__top { display: flex; align-items: center; gap: 0.75rem; flex-wrap: wrap; }
.ds-cr__sum { color: #6b7b88; margin-right: auto; }
.ds-cr__tabs { display: flex; gap: 4px; padding: 4px; border-radius: 0.8rem; background: #e9eef2; }
.dark .ds-cr__tabs { background: rgb(255 255 255 / .06); }
.ds-cr__tabs button { height: 2.1rem; padding: 0 0.9rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.85rem; color: #51616d; }
.ds-cr__tabs button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 3px rgb(14 36 51 / .15); }
.ds-cr__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(19rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-cr__truck { display: flex; flex-direction: column; gap: 0.6rem; padding: 1rem; border-radius: 1.1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 34px -28px rgb(14 36 51 / .4); }
.dark .ds-cr__truck, .dark .ds-cr__list { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-cr__truck header { display: flex; align-items: center; gap: 0.6rem; }
.ds-cr__truck header > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-cr__truck header b { font-size: 1.05rem; }
.ds-cr__truck header small, .ds-cr__muted { color: #6b7b88; font-size: 0.8rem; }
.ds-cr__ico { width: 2.6rem; height: 2.6rem; border-radius: 0.75rem; background: #0e2433; display: grid; place-items: center; font-size: 1.2rem; }
.ds-cr__state { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #fff1c2; color: #7a5600; }
.ds-cr__state.is-ok { background: #e6f6ef; color: #17895e; }
.ds-cr__m { display: flex; align-items: center; gap: 0.6rem; padding: 0.5rem 0.6rem; border-radius: 0.75rem; background: #f6f8fa; }
.dark .ds-cr__m { background: rgb(255 255 255 / .05); }
.ds-cr__who { flex: 1; display: flex; flex-direction: column; text-align: left; min-width: 0; }
.ds-cr__who b { font-size: 0.88rem; }
.ds-cr__who small { color: #6b7b88; font-size: 0.76rem; }
.ds-cr__x { width: 1.75rem; height: 1.75rem; border-radius: 50%; background: #fff; color: #8a99a5; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-cr__none { padding: 0.75rem; border-radius: 0.75rem; border: 1.5px dashed #d4dde3; color: #6b7b88; font-size: 0.82rem; text-align: center; }
.ds-cr__add { height: 2.4rem; border-radius: 0.65rem; background: #eef2f5; font-weight: 800; color: #0e2433; }
.ds-cr__add.is-on { background: #f6be00; color: #0a1219; }
.ds-cr__free { display: flex; flex-direction: column; gap: 0.35rem; padding: 0.6rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-cr__free > small { font-weight: 800; color: #7a5600; }
.ds-cr__free button { display: flex; align-items: center; gap: 0.5rem; padding: 0.35rem 0.5rem; border-radius: 0.6rem; background: #fff; text-align: left; }
.ds-cr__free button b { flex: 1; font-size: 0.85rem; color: #0e2433; }
.ds-cr__free button i, .ds-cr__pos { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 8px; border-radius: 999px; background: #eef2f5; color: #33424e; }
.ds-cr__pos.is-app { background: #fff1c2; color: #7a5600; }
.ds-cr__list { display: flex; flex-direction: column; border-radius: 1.1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; overflow: hidden; }
.ds-cr__row { display: grid; grid-template-columns: 2.6rem 1.6fr 1fr 1fr 1fr 0.9fr 0.9fr; gap: 0.75rem; align-items: center; padding: 0.6rem 1rem; border-top: 1px solid #f0f3f6; text-align: left; font-size: 0.85rem; }
.ds-cr__row.is-head { font-size: 0.75rem; font-weight: 800; color: #6b7b88; background: #fafbfc; border-top: 0; }
.dark .ds-cr__row.is-head { background: transparent; }
.ds-cr__row:not(.is-head):hover { background: #fffbea; }
.ds-cr__row.is-off { opacity: .6; }
.ds-cr__row small { color: #6b7b88; }
.ds-cr__hint { color: #6b7b88; }
.ds-cr__where { display: block; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f1f6fb; color: #1d5fa8; font-weight: 700; font-size: 0.82rem; }
.ds-us__photo { width: 5.5rem !important; max-width: 5.5rem; } .ds-us__photo .filepond--root { width: 5.5rem !important; height: 5.5rem !important; } .ds-us__photo .filepond--drop-label { font-size: 0.65rem; }

/* Sea shipment trucks (board 62) */
.ds-sp__goes { display: inline-block; margin-top: 3px; font-style: normal; font-size: 0.72rem; font-weight: 800; padding: 1px 8px; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; }
.ds-sp__goes.is-own { background: #fff1c2; color: #7a5600; }
.ds-sp__trucks { display: grid; grid-template-columns: repeat(auto-fill, minmax(18rem, 1fr)); gap: 0.75rem; }
.ds-sp__truck { display: flex; flex-direction: column; gap: 0.45rem; padding: 0.8rem; border-radius: 0.8rem; background: #f6f8fa; }
.dark .ds-sp__truck { background: rgb(255 255 255 / .05); }
.ds-sp__truckhead { display: flex; flex-direction: column; }
.ds-sp__truckhead b { font-size: 1rem; }
.ds-sp__truckhead small, .ds-sp__truckline span { color: #6b7b88; font-size: 0.8rem; }
.ds-sp__truckline { display: flex; justify-content: space-between; gap: 0.5rem; font-size: 0.82rem; }
.ds-sp__truckcost { display: flex; align-items: center; gap: 0.5rem; font-size: 0.8rem; color: #51616d; }
.ds-sp__truckcost input { width: 7rem; height: 2rem; border-radius: 0.5rem; border: 1px solid #d4dde3; padding: 0 0.5rem; background: #fff; }
.dark .ds-sp__truckcost input { background: transparent; }
.ds-roro { cursor: default; }
.ds-roro__btn { width: 100%; margin: 0.25rem 0 0.75rem; }
.ds-sp__goes { align-self: flex-start; }

/* Forwarders and ports (board 64) */
.ds-fw { display: flex; flex-direction: column; gap: 1rem; }
.ds-fw__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
.ds-fw__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-fw__card { display: flex; flex-direction: column; gap: 0.5rem; padding: 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); }
.dark .ds-fw__card, .dark .ds-fw__port { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-fw__card.is-off, .ds-fw__port.is-off { opacity: .6; }
.ds-fw__card header { display: flex; align-items: center; gap: 0.65rem; }
.ds-fw__card header > span:nth-child(2) { flex: 1; display: flex; flex-direction: column; }
.ds-fw__card header b { font-size: 1rem; }
.ds-fw__card small { color: #6b7b88; font-size: 0.78rem; }
.ds-fw__ini { width: 2.5rem; height: 2.5rem; border-radius: 0.7rem; display: grid; place-items: center; background: #e7f0fb; color: #1d5fa8; font-weight: 900; }
.ds-fw__state { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #eef2f5; color: #5b6b78; }
.ds-fw__state.is-on { background: #e6f6ef; color: #17895e; }
.ds-fw__branch { display: grid; grid-template-columns: 1fr auto; gap: 2px 0.6rem; padding: 0.55rem 0.7rem; border-radius: 0.7rem; background: #f6f8fa; }
.dark .ds-fw__branch { background: rgb(255 255 255 / .05); }
.ds-fw__branch b { font-size: 0.86rem; }
.ds-fw__branch small:nth-of-type(odd) { text-align: right; }
.ds-fw__card footer { display: flex; justify-content: space-between; align-items: center; }
.ds-fw__ports { display: grid; grid-template-columns: repeat(auto-fill, minmax(16rem, 1fr)); gap: 0.6rem; }
.ds-fw__port { display: flex; flex-direction: column; gap: 2px; padding: 0.75rem 0.9rem; border-radius: 0.8rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef; text-align: left; }
.ds-fw__port small { color: #6b7b88; font-size: 0.78rem; }

/* Sea shipment page laid out as board 62 */
.ds-sv__head { display: flex; justify-content: space-between; align-items: flex-end; gap: 1rem; flex-wrap: wrap; }
.ds-sv__head > span:first-child { display: flex; flex-direction: column; gap: 2px; }
.ds-sv__head small { color: #6b7b88; font-weight: 700; font-size: 0.8rem; }
.ds-sv__head b { color: #33424e; font-weight: 600; font-size: 0.92rem; }
.dark .ds-sv__head b { color: #c8d3dc; }
.ds-sv__modes { display: flex; gap: 4px; padding: 4px; border-radius: 0.8rem; background: #e9eef2; }
.dark .ds-sv__modes { background: rgb(255 255 255 / .06); }
.ds-sv__modes button { height: 2.1rem; padding: 0 1rem; border-radius: 0.6rem; font-weight: 800; font-size: 0.88rem; color: #51616d; }
.ds-sv__modes button.is-on { background: #fff; color: #0e2433; box-shadow: 0 1px 3px rgb(14 36 51 / .15); }
.ds-sv__modes button:disabled:not(.is-on) { opacity: .5; cursor: not-allowed; }
.ds-sv__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; }
.ds-sv__facts > span { display: flex; flex-direction: column; gap: 3px; padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: #f6f8fa; }
.dark .ds-sv__facts > span, .dark .ds-sv__trip { background: rgb(255 255 255 / .05); }
.ds-sv__facts small, .ds-sv__lbl { color: #51616d; font-size: 0.75rem; font-weight: 700; }
.ds-sv__grid { display: grid; grid-template-columns: 1fr 1.15fr; gap: 1rem; align-items: start; }
@media (max-width: 1100px) { .ds-sv__grid, .ds-sv__facts { grid-template-columns: 1fr 1fr; } }
.ds-sp__box h3 small { font-weight: 600; color: #6b7b88; font-size: 0.78rem; margin-left: 0.4rem; }
.ds-sp__box h3 .ds-fu__link { float: right; font-size: 0.82rem; }
.ds-sv__trip { display: grid; grid-template-columns: 1fr auto; gap: 2px 0.75rem; padding: 0.65rem 0.8rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-sv__trip > small:first-of-type { color: #6b7b88; font-size: 0.78rem; }
.ds-sv__goes { text-align: right; font-weight: 800; color: #1d5fa8; font-size: 0.78rem; }
.ds-sv__goes.is-own { color: #7a5600; }
.ds-sv__tripacts { grid-column: 1 / -1; display: flex; gap: 0.8rem; }
.ds-sv__add2 { float: right; height: 2rem; padding: 0 0.8rem; border-radius: 0.55rem; background: #eef2f5; font-weight: 800; font-size: 0.82rem; color: #0e2433; }
.ds-sv__second { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.7rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-sv__second small { font-weight: 800; color: #7a5600; }
.ds-sv__secrow { display: flex; align-items: center; gap: 0.5rem; }
.ds-sv__secrow b { flex: 1; font-size: 0.85rem; color: #0e2433; }
.ds-sv__secrow select { height: 2rem; border-radius: 0.5rem; border: 1px solid #d4dde3; padding: 0 0.5rem; background: #fff; }
.ds-sv__tstate { margin-left: auto; font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #fff1c2; color: #7a5600; align-self: flex-start; }
.ds-sv__tstate.is-ok { background: #e6f6ef; color: #17895e; }
.ds-sp__truckhead { flex-direction: row !important; flex-wrap: wrap; align-items: baseline; gap: 0 0.5rem; }
.ds-sp__truckhead small { flex-basis: 100%; order: 3; }
.ds-sv__tbar { height: 0.45rem; border-radius: 9px; background: #e3e8ec; overflow: hidden; }
.ds-sv__tbar i { display: block; height: 100%; background: #17895e; }
.ds-sv__split { display: grid; grid-template-columns: 1fr 1fr; gap: 0.5rem; }
.ds-sv__split > span { display: flex; justify-content: space-between; padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #f6f8fa; font-size: 0.88rem; }
.dark .ds-sv__split > span { background: rgb(255 255 255 / .05); }
.ds-sv__chips { display: flex; flex-wrap: wrap; gap: 0.4rem; }
.ds-sv__chips button, .ds-sv__chipadd { height: 2.1rem; padding: 0 0.85rem; border-radius: 999px; font-weight: 800; font-size: 0.85rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; color: #0e2433; display: inline-flex; align-items: center; }
.ds-sv__chips button.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-sv__chipadd { color: #51616d; background: transparent; box-shadow: inset 0 0 0 1px #d4dde3; }
.ds-sv__row { display: flex; justify-content: space-between; align-items: center; }
.ds-sv__sees { padding: 0.6rem 0.75rem; border-radius: 0.6rem; background: #f1f6fb; color: #1d5fa8; font-weight: 700; font-size: 0.82rem; margin: 0; }

/* Partner hub · Incoming shipments (board 63) */
.ds-hi { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-hi__top { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
.ds-hi__top small { color: #6b7b88; margin-left: 2px; }
.ds-hi__card { display: flex; flex-direction: column; gap: 0.75rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); }
.dark .ds-hi__card { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-hi__card header { display: flex; align-items: center; gap: 0.75rem; }
.ds-hi__card header > span:last-child { display: flex; flex-direction: column; gap: 2px; }
.ds-hi__card header small { color: #6b7b88; font-size: 0.8rem; }
.ds-hi__ico { width: 2.75rem; height: 2.75rem; border-radius: 0.75rem; background: #0e2433; display: grid; place-items: center; font-size: 1.25rem; }
.ds-hi__t { display: flex; align-items: center; gap: 0.5rem; }
.ds-hi__t b { font-size: 1.05rem; }
.ds-hi__tag { font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; }
.ds-hi__tag.is-roro { background: #fff1c2; color: #7a5600; }
.ds-hi__tag.is-lcl { background: #f1eafb; color: #7a4fb0; }
.ds-hi__facts { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.6rem; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.dark .ds-hi__facts { background: rgb(255 255 255 / .05); }
.ds-hi__facts > span { display: flex; flex-direction: column; gap: 2px; min-width: 0; }
.ds-hi__facts small { color: #6b7b88; font-size: 0.72rem; font-weight: 700; }
.ds-hi__facts b { font-size: 0.86rem; overflow-wrap: anywhere; }
.ds-hi__steps { display: flex; align-items: center; gap: 0.4rem; flex-wrap: wrap; }
.ds-hi__steps > span { display: flex; align-items: center; gap: 0.4rem; font-size: 0.8rem; font-weight: 600; color: #8a99a5; }
.ds-hi__steps > span i { width: 1.4rem; height: 1.4rem; border-radius: 50%; display: grid; place-items: center; font-style: normal; font-size: 0.7rem; font-weight: 900; color: #fff; background: #b8c3cc; }
.ds-hi__steps > span.is-done { color: #0e2433; }
.ds-hi__steps > span.is-done i { background: #17895e; }
.ds-hi__steps > span.is-now { color: #0e2433; font-weight: 800; }
.ds-hi__steps > span.is-now i { background: #0e2433; }
.dark .ds-hi__steps > span.is-done, .dark .ds-hi__steps > span.is-now { color: #fff; }
.ds-hi__steps em { flex: 1; min-width: 0.9rem; height: 2px; background: #e1e7ec; }
.ds-hi__steps em.is-done { background: #17895e; }
.ds-hi__todo { display: flex; align-items: center; gap: 0.6rem; flex-wrap: wrap; padding: 0.65rem 0.8rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
.ds-hi__todo > span { flex: 1; min-width: 14rem; font-size: 0.85rem; color: #5a4300; }
.ds-hi__btn { height: 2.25rem; padding: 0 0.9rem; border-radius: 0.6rem; background: #eef2f5; color: #0e2433; font-weight: 800; font-size: 0.85rem; display: inline-flex; align-items: center; }
.ds-hi__btn.is-primary { background: #f6be00; color: #0a1219; }
@media (max-width: 900px) { .ds-hi__facts { grid-template-columns: 1fr 1fr; } }
.ds-hc { display: flex; flex-wrap: wrap; gap: 0.35rem; margin: 0 0 0.4rem; }
.ds-hc span { padding: 0.25rem 0.6rem; border-radius: 999px; background: rgb(255 255 255 / .1); color: #dbe5ec; font-size: 0.78rem; font-weight: 700; }
.ds-hc span b { color: #fff; margin-left: 2px; }
.ds-hc span.is-done { background: rgb(91 227 168 / .18); color: #5be3a8; }
.ds-ld__spot.is-sea { background: #ffd24d; color: #0a1219; }
.ds-ld__spot.is-sea span { color: #3a2e00; }
.ds-sea { display: flex; flex-direction: column; gap: 0.45rem; padding: 1rem; border-radius: 1.2rem; background: rgb(255 255 255 / .06); box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); margin-bottom: 0.75rem; }
.ds-sea > small { color: #9fb0bc; font-weight: 700; }
.ds-sea > b { font-size: 1.25rem; color: #fff; }
.ds-sea__hubs { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-sea__hubs i { font-style: normal; font-size: 0.75rem; font-weight: 800; padding: 2px 9px; border-radius: 999px; background: rgb(140 196 255 / .16); color: #8cc4ff; }
.ds-sea__btn { display: flex; align-items: center; justify-content: center; text-decoration: none; }
.ds-sv__hint { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; padding: 0.6rem 0.8rem; border-radius: 0.7rem; background: #fff6db; color: #7a5300; font-weight: 700; font-size: 0.85rem; margin: 0; }
.dark .ds-sv__hint { background: rgb(255 210 77 / .12); color: #ffd24d; }

/* Part 39 · Transfers to warehouses: manual with space bar + Ask the AI */
.ds-tx { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-tx__tools { display: flex; align-items: center; gap: 0.5rem; flex-wrap: wrap; }
.ds-tx__tools > small { color: #6b7b88; }
.ds-tx__ask { height: 2.6rem; padding: 0 1rem; border-radius: 0.7rem; font-weight: 800; display: inline-flex; align-items: center; gap: 0.5rem; background: #7a4fb0; color: #fff; }
.ds-tx__ask.is-back { background: #eef2f5; color: #0e2433; }
.ds-tx__ask:disabled { opacity: .5; cursor: not-allowed; }
.ds-tx__note, .ds-tx__ai { display: flex; gap: 0.6rem; align-items: center; padding: 0.65rem 0.9rem; border-radius: 0.75rem; background: #eef2f5; color: #33424e; font-size: 0.88rem; }
.ds-tx__note > span, .ds-tx__ai > span { flex: 1; }
.ds-tx__ai { background: #f1eafb; color: #4c2f7a; }
.ds-tx__ai small { color: #7a4fb0; }
.dark .ds-tx__note { background: rgb(255 255 255 / .06); color: inherit; }
.dark .ds-tx__ai { background: rgb(122 79 176 / .2); color: #e2d4f6; }
.ds-tx__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(22rem, 1fr)); gap: 0.9rem; align-items: start; }
.ds-tx__card { display: flex; flex-direction: column; gap: 0.55rem; padding: 0.9rem 1rem; }
.ds-tx__head { display: flex; justify-content: space-between; align-items: center; gap: 0.5rem; font-size: 1rem; }
.ds-tx__row { display: flex; justify-content: space-between; gap: 0.5rem; font-size: 0.85rem; padding: 0.35rem 0; border-top: 1px solid #f0f3f6; }
.ds-tx__row small { color: #6b7b88; }
.dark .ds-tx__row { border-color: rgb(255 255 255 / .08); }
.ds-tx__lbl { color: #6b7b88; font-weight: 700; }
.ds-tx__space { display: flex; justify-content: space-between; font-size: 0.82rem; }
.ds-tx__ok { color: #17895e; }
.ds-tx__bad { color: #c8372d; }
.ds-tx__why { color: #4c2f7a; }
.dark .ds-tx__why { color: #cdb6ef; }
.ds-tx__pill { font-size: 0.75rem; font-weight: 800; padding: 0.2rem 0.6rem; border-radius: 999px; background: #e7f0fb; color: #1d5fa8; white-space: nowrap; }
.ds-tx__pill.is-over { background: #fdecea; color: #c8372d; }
.ds-tx__pill.is-made { background: #e6f6ef; color: #17895e; }
.ds-tx__go { height: 2.6rem; border-radius: 0.7rem; font-weight: 800; background: #0e2433; color: #fff; }
.ds-tx__go.is-warn { background: #fff1c7; color: #7a5600; }
.ds-tx__go.is-off { background: #eef2f5; color: #8a99a5; cursor: not-allowed; }
.ds-tx__go.is-made { background: #e6f6ef; color: #17895e; }
.ds-tx__go:disabled:not(.is-made):not(.is-off) { opacity: .5; }
.ds-tx__only { border-radius: 1rem; border: 2px dashed #d5dde3; padding: 1.1rem; display: flex; flex-direction: column; gap: 0.35rem; justify-content: center; color: #6b7b88; font-size: 0.88rem; }
.ds-tx__only b { color: #33424e; }
.dark .ds-tx__only { border-color: rgb(255 255 255 / .15); }
.dark .ds-tx__only b { color: inherit; }
.ds-tx__later { display: flex; gap: 0.75rem; align-items: center; padding: 0.75rem 1rem; flex-wrap: wrap; }
.ds-tx__later small { flex: 1; color: #6b7b88; }
.ds-tx__all { height: 2.5rem; padding: 0 1rem; border-radius: 0.7rem; font-weight: 800; background: #f6be00; color: #0e2433; }
.ds-tx__all:disabled { background: #e6f6ef; color: #17895e; }
.ds-tx__rules { color: #6b7b88; }
.ds-tx__tools .ds-wc__sel { height: 2.6rem; background: #fff; color: #0e2433; }
.dark .ds-tx__tools .ds-wc__sel { background: rgb(255 255 255 / .06); color: inherit; }
.ds-tx__head b:first-child { flex: 1; }
.ds-tx__head > b:last-child { font-size: 0.85rem; text-align: right; }
.ds-tx .ds-tx__later { flex-direction: row; text-align: left; justify-content: flex-start; }

/* Part 40 · Settings → Photo storage (board 66) */
.ds-pst { display: flex; flex-direction: column; gap: 0.9rem; }
.ds-pst__title { display: flex; flex-direction: column; gap: 0.2rem; }
.ds-pst__title h1 { font-size: 1.65rem; font-weight: 800; }
.ds-pst__title small, .ds-pst__mute { color: #6b7b88; }
.ds-pst__card { background: #fff; border-radius: 1rem; box-shadow: 0 0 0 1px #e6ebef, 0 14px 30px -26px rgb(14 36 51 / .45); padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.65rem; min-width: 0; }
.dark .ds-pst__card { background: rgb(255 255 255 / .04); box-shadow: 0 0 0 1px rgb(255 255 255 / .08); }
.ds-pst__card.is-off { opacity: .6; }
.ds-pst__row { display: flex; justify-content: space-between; align-items: center; gap: 0.75rem; flex-wrap: wrap; }
.ds-pst__col { display: flex; flex-direction: column; gap: 0.15rem; min-width: 0; flex: 1; }
.ds-pst__h { font-size: 1rem; font-weight: 800; }
.ds-pst__h2 { font-size: 1.2rem; font-weight: 800; }
.ds-pst__lbl { font-size: 0.75rem; font-weight: 700; color: #6b7b88; }
.ds-pst__grid4 { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 0.5rem; }
.ds-pst__grid3 { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 0.5rem; }
.ds-pst__two { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.9rem; }
.ds-pst__two.is-tight { gap: 0.4rem; }
@media (max-width: 900px) { .ds-pst__grid4, .ds-pst__grid3, .ds-pst__two { grid-template-columns: 1fr; } }
.ds-pst__chk { padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #fdecea; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pst__chk b { color: #c8372d; }
.ds-pst__chk small { color: #33424e; }
.ds-pst__chk.is-ok { background: #e6f6ef; }
.ds-pst__chk.is-ok b { color: #17895e; }
.dark .ds-pst__chk small { color: inherit; }
.ds-pst__tabs { display: flex; gap: 0.35rem; padding: 0.25rem; border-radius: 0.75rem; background: #e8edf1; align-self: flex-start; flex-wrap: wrap; }
.dark .ds-pst__tabs { background: rgb(255 255 255 / .06); }
.ds-pst__tabs button { height: 2.4rem; padding: 0 1rem; border-radius: 0.55rem; font-weight: 800; font-size: 0.9rem; }
.ds-pst__tabs button.is-on { background: #fff; box-shadow: 0 1px 3px rgb(14 36 51 / .15); color: #0e2433; }
.ds-pst__go, .ds-pst__btn { height: 2.5rem; padding: 0 1rem; border-radius: 0.65rem; font-weight: 800; white-space: nowrap; display: inline-flex; align-items: center; justify-content: center; }
.ds-pst__go { background: #0e2433; color: #fff; }
.ds-pst__go.is-yellow { background: #f6be00; color: #0e2433; height: 2.9rem; padding: 0 1.25rem; }
.ds-pst__go.is-blue { background: #1d5fa8; }
.ds-pst__go.is-purple { background: #7a4fb0; }
.ds-pst__go.is-redbg { background: #c8372d; }
.ds-pst__btn { background: #eef2f5; color: #0e2433; }
.ds-pst__btn.is-red { background: #fdecea; color: #c8372d; }
.ds-pst__go:disabled, .ds-pst__btn:disabled { opacity: .45; cursor: not-allowed; }
.ds-pst__acts { display: flex; gap: 0.5rem; align-items: center; flex-wrap: wrap; }
.ds-pst__pill { font-size: 0.72rem; font-weight: 800; padding: 0.2rem 0.6rem; border-radius: 999px; background: #eef2f5; color: #6b7b88; white-space: nowrap; justify-self: start; }
.ds-pst__pill.is-ok { background: #e6f6ef; color: #17895e; }
.ds-pst__pill.is-warn { background: #fff8e1; color: #a35a00; }
.ds-pst__pill.is-blue { background: #e7f0fb; color: #1d5fa8; }
.ds-pst__where { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-pst__where button { flex: 1; min-width: 12rem; min-height: 4rem; padding: 0.6rem 0.9rem; border-radius: 0.75rem; text-align: left; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; display: flex; flex-direction: column; gap: 0.15rem; }
.ds-pst__where button small { color: #6b7b88; }
.ds-pst__where button.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-pst__where button:disabled { opacity: .5; cursor: not-allowed; }
.dark .ds-pst__where button { background: rgb(255 255 255 / .05); }
.ds-pst__chips { display: flex; gap: 0.35rem; align-items: center; flex-wrap: wrap; }
.ds-pst__chips button, .ds-pst__chip { height: 2rem; padding: 0 0.75rem; border-radius: 999px; font-size: 0.8rem; font-weight: 800; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; }
.ds-pst__chips button.is-on, .ds-pst__chip.is-on { background: #fff8e1; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-pst__fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.6rem; }
.ds-pst__fields label, .ds-pst__fields > span { display: flex; flex-direction: column; gap: 0.25rem; min-width: 0; }
.ds-pst__fields input, .ds-pst__inp { height: 2.4rem; border-radius: 0.55rem; background: #f6f8fa; border: 0; box-shadow: inset 0 0 0 1px #e1e7ec; padding: 0 0.7rem; font-family: ui-monospace, monospace; font-size: 0.85rem; min-width: 0; }
.ds-pst__inp { flex: 1; min-width: 14rem; }
.ds-pst__inp.is-short { flex: 0 1 14rem; min-width: 10rem; font-family: inherit; }
.dark .ds-pst__fields input, .dark .ds-pst__inp { background: rgb(255 255 255 / .06); color: inherit; }
.ds-pst__in { min-height: 2.4rem; border-radius: 0.55rem; background: #f6f8fa; box-shadow: inset 0 0 0 1px #e1e7ec; display: flex; align-items: center; padding: 0 0.7rem; font-family: ui-monospace, monospace; font-size: 0.85rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.dark .ds-pst__in { background: rgb(255 255 255 / .06); }
.ds-pst__res { font-weight: 700; color: #6b7b88; }
.ds-pst__res.is-ok, .ds-pst__ok { color: #17895e; }
.ds-pst__res.is-bad, .ds-pst__bad { color: #c8372d; }
.ds-pst__warn, .ds-pst__mute.is-warn { color: #a35a00; }
.ds-pst__stat { padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; display: flex; flex-direction: column; gap: 0.1rem; }
.ds-pst__stat > b:first-child { font-size: 1.35rem; }
.ds-pst__stat .ds-pst__sm { font-size: 0.85rem; }
.ds-pst__stat.is-ok { background: #e6f6ef; } .ds-pst__stat.is-ok > b:first-child { color: #17895e; }
.ds-pst__stat.is-warn { background: #fff8e1; } .ds-pst__stat.is-warn > b:first-child { color: #a35a00; }
.ds-pst__stat.is-bad { background: #fdecea; } .ds-pst__stat.is-bad > b:first-child { color: #c8372d; }
.dark .ds-pst__stat { background: rgb(255 255 255 / .05); }
.ds-pst__bar { height: 0.5rem; border-radius: 9px; background: #edf1f4; overflow: hidden; display: block; }
.ds-pst__bar i { display: block; height: 100%; background: #17895e; transition: width .4s; }
.ds-pst__bar.is-blue i { background: #1d5fa8; } .ds-pst__bar.is-purple i { background: #7a4fb0; }
.ds-pst__bar.is-dark { background: rgb(255 255 255 / .12); } .ds-pst__bar.is-dark i { background: #f6be00; }
.ds-pst__mv { display: grid; grid-template-columns: 13rem 1fr auto; gap: 0.75rem; align-items: center; padding-top: 0.6rem; border-top: 1px solid #f0f3f6; }
.ds-pst__switch { border-radius: 1rem; padding: 1rem 1.1rem; display: flex; flex-direction: column; gap: 0.65rem; background: #0e2433; color: #fff; }
.ds-pst__switch small { color: #b9c6d0; }
.ds-pst__sstep { padding: 0.55rem 0.7rem; border-radius: 0.6rem; background: rgb(255 255 255 / .07); display: flex; flex-direction: column; gap: 0.1rem; }
.ds-pst__sstep b { color: #b9c6d0; } .ds-pst__sstep b.is-ok { color: #3ddc97; } .ds-pst__sstep b.is-on { color: #f6be00; }
.ds-pst__tog { display: flex; gap: 0.6rem; align-items: center; text-align: left; padding: 0.6rem 0.75rem; border-radius: 0.75rem; background: #f6f8fa; }
.ds-pst__tog.is-dark { background: rgb(255 255 255 / .07); }
.dark .ds-pst__tog { background: rgb(255 255 255 / .05); }
.ds-pst__tog span { display: flex; flex-direction: column; }
.ds-pst__sw { width: 2.5rem; height: 1.5rem; border-radius: 99px; background: #c5ced6; position: relative; flex: none; }
.ds-pst__sw i { position: absolute; top: 3px; left: 3px; width: 1.125rem; height: 1.125rem; border-radius: 99px; background: #fff; transition: left .2s; }
.ds-pst__sw.is-on { background: #17895e; } .ds-pst__sw.is-on i { left: calc(100% - 1.125rem - 3px); }
.ds-pst__runner { flex-direction: row; align-items: center; gap: 0.9rem; }
.ds-pst__dot { width: 0.75rem; height: 0.75rem; border-radius: 99px; background: #c8372d; flex: none; }
.ds-pst__dot.is-ok { background: #17895e; }
.ds-pst__steps { display: grid; grid-template-columns: 18rem minmax(0, 1fr); gap: 0.9rem; align-items: start; }
@media (max-width: 1000px) { .ds-pst__steps { grid-template-columns: 1fr; } }
.ds-pst__nav { gap: 0.2rem; padding: 0.75rem; }
.ds-pst__nav > button { padding: 0.55rem 0.6rem; border-radius: 0.6rem; display: flex; gap: 0.6rem; align-items: center; text-align: left; }
.ds-pst__nav > button.is-on { background: #fff8e1; }
.dark .ds-pst__nav > button.is-on { background: rgb(246 190 0 / .12); }
.ds-pst__nav small { color: #6b7b88; }
.ds-pst__num { width: 1.65rem; height: 1.65rem; border-radius: 99px; flex: none; display: flex; align-items: center; justify-content: center; font-size: 0.8rem; font-weight: 800; background: #e8edf1; color: #0e2433; }
.ds-pst__num.is-ok { background: #17895e; color: #fff; } .ds-pst__num.is-on { background: #f6be00; }
.ds-pst__body { gap: 0.75rem; }
.ds-pst__tr4, .ds-pst__tr5, .ds-pst__tr2 { display: grid; gap: 0.6rem; align-items: center; font-size: 0.83rem; padding: 0.4rem 0; border-top: 1px solid #f0f3f6; }
.dark .ds-pst__tr4, .dark .ds-pst__tr5, .dark .ds-pst__tr2, .dark .ds-pst__mv { border-color: rgb(255 255 255 / .08); }
.ds-pst__tr4 { grid-template-columns: minmax(0, 1.6fr) minmax(0, 1fr) minmax(0, 1fr) 9rem; }
.ds-pst__tr4.is-head { font-size: 0.75rem; font-weight: 700; color: #6b7b88; border: 0; padding: 0; }
.ds-pst__tr5 { grid-template-columns: minmax(0, 1fr) 1rem minmax(0, 1fr) 8rem 7rem; font-size: 0.78rem; }
.ds-pst__tr2 { grid-template-columns: 1.2rem 1fr auto; font-size: 0.9rem; }
.ds-pst__mono { font-family: ui-monospace, monospace; }
.ds-pst__cut { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; min-width: 0; }
.ds-pst__link { color: #1d5fa8; font-weight: 700; }
.ds-pst__pair { display: flex; flex-direction: column; gap: 0.35rem; }
.ds-pst__pair a { position: relative; display: block; height: 8rem; border-radius: 0.6rem; overflow: hidden; background: #3c2f1f; }
.ds-pst__pair img { width: 100%; height: 100%; object-fit: cover; }
.ds-pst__pair em { position: absolute; left: 0.35rem; bottom: 0.35rem; font-style: normal; font-size: 0.7rem; font-weight: 800; padding: 0.15rem 0.5rem; border-radius: 999px; background: rgb(0 0 0 / .55); color: #fff; }
.ds-pst__pair em.is-ok { background: #17895e; }
/* Part 41 · folder map */
.ds-pst__fmap { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 0.35rem 1.2rem; }
.ds-pst__fmap > span { display: flex; justify-content: space-between; gap: 0.75rem; font-size: 0.83rem; padding: 0.3rem 0; border-top: 1px solid #f0f3f6; }
.ds-pst__fmap code { font-family: ui-monospace, monospace; color: #17895e; font-weight: 700; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.dark .ds-pst__fmap > span { border-color: rgb(255 255 255 / .08); }
@media (max-width: 900px) { .ds-pst__fmap { grid-template-columns: 1fr; } }

/* ───────── Part 44 · damaged delivery, receipt signed on the phone, next try (boards 69, 70, 70b) ───────── */
.ds-sa__seg.is-2 { grid-template-columns: repeat(2, 1fr); }
.ds-sa__seg.is-2 .ds-sa__segthumb { width: calc((100% - 8px) / 2); }
.ds-sa__primary.is-red { background: var(--sa-bad); color: #fff; }
.ds-dr__block { display: flex; flex-direction: column; gap: 0.55rem; padding: 0.8rem; border-radius: 1.1rem; background: rgb(255 255 255 / 0.035); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-dr__blocklabel { font-size: 0.74rem; font-weight: 800; color: var(--sa-muted); letter-spacing: 0.02em; }
.ds-dr__hint { margin: 0; font-size: 0.8rem; line-height: 1.4; color: #c9d5dc; }
.ds-dr__need { margin: 0; padding: 0.55rem 0.7rem; border-radius: 0.8rem; background: rgb(255 107 94 / 0.12); color: #ffb3aa; font-size: 0.8rem; font-weight: 700; }
.ds-dr__need.is-done { background: rgb(52 195 143 / 0.12); color: #8fe3c2; }
.ds-dr__chips.is-bad button.is-on { background: var(--sa-bad); color: #fff; }
.ds-dr__chips.is-light button.is-on { background: var(--sa-text); color: #0a1219; }
.ds-dr__field { display: flex; flex-direction: column; gap: 0.3rem; }
.ds-dr__field > span { font-size: 0.74rem; font-weight: 800; color: var(--sa-muted); }
.ds-dr__sign { position: relative; display: flex; flex-direction: column; gap: 0.35rem; }
.ds-dr__signtext { margin: 0; font-size: 0.78rem; color: #c9d5dc; }
.ds-dr__sign canvas { width: 100%; height: 170px; border-radius: 0.9rem; background: #fbfaf6; touch-action: none; box-shadow: inset 0 -2px 0 rgb(14 36 51 / 0.12); }
.ds-dr__signhint { position: absolute; left: 0; right: 0; top: 50%; text-align: center; color: #8a96a0; font-size: 0.9rem; font-weight: 700; pointer-events: none; }
.ds-dr__signbar { display: flex; justify-content: space-between; align-items: center; font-size: 0.8rem; }
.ds-dr__signbar button { padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(255 255 255 / 0.08); color: var(--sa-text); font-weight: 700; }
.ds-dr__signbar span { color: var(--sa-ok); font-weight: 800; }
.ds-dr__cant { display: flex; align-items: center; gap: 0.5rem; font-size: 0.78rem; color: var(--sa-muted); }
.ds-dr__cant input { width: 1.1rem; height: 1.1rem; accent-color: var(--sa-gold); }
.ds-dr__receiptlink { display: inline-block; margin-top: 0.35rem; padding: 0.35rem 0.75rem; border-radius: 999px; background: var(--sa-gold); color: #0a1219; font-size: 0.78rem; font-weight: 800; }
.ds-dr__next { display: flex; flex-direction: column; gap: 0.15rem; margin: 0; padding: 0.65rem 0.8rem; border-radius: 0.9rem; background: rgb(90 168 255 / 0.12); }
.ds-dr__next b { font-size: 0.88rem; color: #bcdcff; }
.ds-dr__next small { font-size: 0.75rem; color: #c9d5dc; }
.ds-dr__next.is-office { background: rgb(240 169 59 / 0.14); }
.ds-dr__next.is-office b { color: #f6cf8c; }
.ds-dr__lasttry { display: flex; flex-direction: column; gap: 0.2rem; padding: 0.7rem 0.8rem; border-radius: 0.9rem; background: rgb(240 169 59 / 0.1); box-shadow: inset 3px 0 0 var(--sa-warn); font-size: 0.8rem; color: #e8d3ad; }
.ds-dr__lasttry b { color: #f6cf8c; font-size: 0.8rem; }
.ds-dr__lasttry q { font-style: italic; color: #d9e2e8; }
.ds-dr__lasttry small { color: var(--sa-text); font-weight: 700; }
.ds-dr__trybadge { align-self: flex-start; padding: 0.1rem 0.55rem; border-radius: 999px; background: var(--sa-warn); color: #0a1219; font-size: 0.7rem; font-weight: 900; }
.ds-dr__cardtop em.is-try { background: rgb(240 169 59 / 0.18); color: #f6cf8c; }
/* Part 44: a tall sheet (damaged + signature) scrolls inside itself, so its top is never cut off */
.ds-sa__sheet { max-height: calc(100dvh - 0.75rem); overflow-y: auto; overscroll-behavior: contain; -webkit-overflow-scrolling: touch; }
.ds-sa__sheet > * { flex-shrink: 0; }

/* Part 50 (board 93): the avatar sheet of the Scan app and the Driver app */
.ds-me { display: contents; }
.ds-me > .ds-sa__avatar { border: 0; cursor: pointer; }
.ds-me__wrap { position: fixed; inset: 0; z-index: 80; display: flex; align-items: flex-end; justify-content: center; background: rgb(5 10 14 / 0.55); -webkit-backdrop-filter: blur(4px); backdrop-filter: blur(4px); }
.ds-me__sheet { width: 100%; max-width: 34rem; box-sizing: border-box; display: flex; flex-direction: column; gap: 0.85rem; padding: 0.7rem 1.25rem calc(env(safe-area-inset-bottom) + 1.25rem); border-radius: 1.75rem 1.75rem 0 0; color: #eef3f6; background: #142230; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08), 0 -20px 40px -20px rgb(0 0 0 / 0.5); animation: sa-up .25s ease-out; font-family: inherit; }
.ds-me__grab { align-self: center; width: 3rem; height: 0.35rem; border-radius: 999px; background: rgb(255 255 255 / 0.18); }
.ds-me__who { display: flex; align-items: center; gap: 0.8rem; }
.ds-me__who > span:last-child { display: flex; flex-direction: column; }
.ds-me__who b { font-size: 1.05rem; }
.ds-me__who small { font-size: 0.82rem; color: #7f93a1; }
.ds-me__label { font-size: 0.9rem; font-weight: 700; }
.ds-me__seg { display: flex; gap: 0.3rem; padding: 0.3rem; border-radius: 1rem; background: rgb(255 255 255 / 0.06); }
.ds-me__seg button { flex: 1; display: flex; flex-direction: column; align-items: center; gap: 0.15rem; padding: 0.6rem 0.25rem; border: 0; border-radius: 0.75rem; font: inherit; font-size: 0.85rem; font-weight: 700; color: #eef3f6; background: transparent; cursor: pointer; }
.ds-me__seg button i { font-style: normal; font-size: 1.1rem; }
.ds-me__seg button.is-on { color: #0a1219; background: #f6be00; }
.ds-me__note { font-size: 0.8rem; color: #7f93a1; }
.ds-me__list { display: flex; flex-direction: column; overflow: hidden; border-radius: 1rem; box-shadow: inset 0 0 0 1px rgb(255 255 255 / 0.08); }
.ds-me__list form { margin: 0; }
.ds-me__list button { width: 100%; display: flex; justify-content: space-between; padding: 0.85rem 1rem; border: 0; border-top: 1px solid rgb(255 255 255 / 0.07); font: inherit; font-size: 0.95rem; font-weight: 700; color: #eef3f6; background: transparent; cursor: pointer; text-align: left; }
.ds-me__list > button:first-child { border-top: 0; }
.ds-me__list button i { font-style: normal; color: #7f93a1; }

/* ===== Part 51: Driver app › Chat (board 94 A). Colours come from the app's variables, so light and dark both work. ===== */
.ds-cht .ds-fd__top strong { font-size: 1.2rem; line-height: 1.25; }
.ds-cht .ds-sa__screen { display: flex; flex-direction: column; gap: 0.75rem; min-height: calc(100dvh - 2rem); }
.ds-cht__live { font-style: normal; font-size: 0.72rem; font-weight: 700; padding: 0.25rem 0.55rem; border-radius: 999px; background: rgb(240 169 59 / 0.18); color: var(--sa-warn); }
.ds-cht__live.is-on { background: rgb(52 195 143 / 0.18); color: var(--sa-ok); }
.ds-cht__row { display: flex; align-items: center; gap: 0.75rem; width: 100%; text-align: left; padding: 0.8rem 0.9rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__row > i { font-style: normal; display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 0.75rem; background: rgb(246 190 0 / 0.14); font-size: 1.1rem; flex: none; }
.ds-cht__row > span { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.ds-cht__row b { font-size: 0.95rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__row small { color: var(--sa-muted); font-size: 0.8rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__row > em { font-style: normal; min-width: 1.4rem; padding: 0 0.35rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.75rem; font-weight: 900; text-align: center; }
.ds-cht__row.is-new { box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.45); }
.ds-cht__list { flex: 1; display: flex; flex-direction: column; gap: 0.6rem; overflow-y: auto; max-height: calc(100dvh - 15rem); padding: 0.25rem 0.1rem; }
.ds-cht__msg { display: flex; flex-direction: column; gap: 0.2rem; max-width: 86%; align-self: flex-start; align-items: flex-start; }
.ds-cht__msg.is-me { align-self: flex-end; align-items: flex-end; }
.ds-cht__msg > small { color: var(--sa-muted); font-size: 0.7rem; }
.ds-cht__msg > span:not(.ds-cht__pics) { white-space: pre-line; overflow-wrap: anywhere; padding: 0.5rem 0.8rem; border-radius: 1rem; font-size: 0.9rem; line-height: 1.35; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__msg.is-me > span:not(.ds-cht__pics) { background: var(--sa-gold); color: #0e2433; box-shadow: none; }
.ds-cht__pics { display: flex; flex-wrap: wrap; gap: 0.35rem; }
.ds-cht__pics img { width: 7.5rem; height: 6rem; object-fit: cover; border-radius: 0.75rem; }
.ds-cht__empty { margin: auto; text-align: center; color: var(--sa-muted); font-size: 0.85rem; }
.ds-cht__seen { align-self: flex-end; color: var(--sa-ok); font-size: 0.7rem; }
.ds-cht__quick { display: flex; gap: 0.4rem; overflow-x: auto; padding-bottom: 0.1rem; }
.ds-cht__quick button { flex: none; height: 2.25rem; padding: 0 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-cht__drafts { display: flex; gap: 0.5rem; flex-wrap: wrap; }
.ds-cht__drafts span { position: relative; }
.ds-cht__drafts img, .ds-cht__drafts i { display: grid; place-items: center; width: 4.5rem; height: 3.6rem; object-fit: cover; border-radius: 0.6rem; background: var(--sa-glass); font-style: normal; }
.ds-cht__drafts button { position: absolute; top: -0.4rem; right: -0.4rem; width: 1.3rem; height: 1.3rem; border-radius: 50%; background: #0e2433; color: #fff; font-size: 0.75rem; }
.ds-cht__err { color: var(--sa-bad); font-size: 0.78rem; }
.ds-cht__busy { color: var(--sa-muted); font-size: 0.78rem; }
.ds-cht__bar { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__bar label { display: grid; place-items: center; width: 2.75rem; height: 2.75rem; border-radius: 50%; flex: none; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); font-size: 1.1rem; cursor: pointer; }
.ds-cht__bar input { flex: 1; min-width: 0; height: 2.75rem; border: 0; border-radius: 999px; padding: 0 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); font-size: 0.9rem; }
.ds-cht__bar button { flex: none; height: 2.75rem; padding: 0 1.1rem; border-radius: 999px; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.9rem; }
.ds-dr__chat { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(246 190 0 / 0.14); color: var(--sa-gold); font-size: 1rem; position: relative; }
.ds-dr__chat em { position: absolute; top: -0.2rem; right: -0.2rem; font-style: normal; min-width: 1.1rem; height: 1.1rem; padding: 0 0.25rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.65rem; font-weight: 900; line-height: 1.1rem; text-align: center; }
.ds-sa__hello .ds-dr__chat { margin-left: auto; }
.ds-sa__hello .ds-dr__chat + .ds-sa__help { margin-left: 0.5rem; }

/* ===== Part 52: chat like Messenger on the phone (board 96 C, D) ===== */
.ds-cht__row > .ds-av, .ds-cht__bar2 > .ds-av { flex: none; display: grid; min-width: 0; }
.ds-cht__head { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__new { display: grid; place-items: center; width: 2.4rem; height: 2.4rem; border-radius: 50%; background: var(--sa-gold); font-size: 1rem; }
.ds-cht__search { height: 2.6rem; width: 100%; border: 0; border-radius: 999px; padding: 0 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); font-size: 0.9rem; }
.ds-cht__label { color: var(--sa-muted); font-size: 0.7rem; font-weight: 800; letter-spacing: 0.02em; margin-top: 0.25rem; }
.ds-cht__top { display: flex; gap: 0.9rem; overflow-x: auto; padding-bottom: 0.25rem; }
.ds-cht__top button { display: flex; flex-direction: column; align-items: center; gap: 0.2rem; width: 3.9rem; flex: none; }
.ds-cht__top small { width: 100%; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; text-align: center; font-size: 0.7rem; color: var(--sa-text); }
.ds-cht__top small + small { margin-top: -0.25rem; font-size: 0.6rem; color: var(--sa-muted); }
.ds-cht__top small.is-on { color: var(--sa-ok); }
.ds-cht__row small.is-unread { color: var(--sa-text); font-weight: 800; }
.ds-cht__row.is-picked { box-shadow: inset 0 0 0 2px #1877f2; }
.ds-cht__tick { background: transparent !important; width: 1.5rem; height: 1.5rem; min-width: 1.5rem !important; border-radius: 50%; box-shadow: inset 0 0 0 2px var(--sa-line); color: #fff !important; display: grid; place-items: center; }
.ds-cht__row.is-picked .ds-cht__tick { background: #1877f2 !important; box-shadow: none; }
.ds-cht__sheet { position: fixed; inset: 0; z-index: 40; display: flex; flex-direction: column; gap: 0.7rem; padding: calc(env(safe-area-inset-top) + 1rem) 1rem 1rem; background: var(--sa-bg, #0b1620); overflow: hidden; }
html[data-app-theme="light"] .ds-cht__sheet { background: #ffffff; }
.ds-cht__pick { flex: 1; overflow-y: auto; display: flex; flex-direction: column; gap: 0.4rem; }
.ds-cht__tabs { display: flex; gap: 0.4rem; }
.ds-cht__tabs button { padding: 0.35rem 0.85rem; border-radius: 999px; font-size: 0.8rem; font-weight: 700; color: var(--sa-muted); }
.ds-cht__tabs button.is-on { background: rgb(24 119 242 / 0.18); color: var(--sa-text); }
.ds-cht__go { height: 3rem; border-radius: 0.9rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.95rem; }
.ds-cht__go:disabled { opacity: 0.4; }
.ds-cht__bar2 { display: flex; align-items: center; gap: 0.6rem; }
.ds-cht__bar2 > span:last-child { display: flex; flex-direction: column; min-width: 0; }
.ds-cht__bar2 b { font-size: 1rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__bar2 small { color: var(--sa-muted); font-size: 0.72rem; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.ds-cht__msg > span:not(.ds-cht__pics):not(.ds-cht__react) { cursor: pointer; }
.ds-cht__msg.is-big > span:not(.ds-cht__pics):not(.ds-cht__react) { background: transparent !important; box-shadow: none !important; font-size: 2.4rem; line-height: 1.1; padding: 0 0.1rem; }
.ds-cht__react { display: flex; gap: 0.1rem; padding: 0.2rem 0.35rem; border-radius: 999px; background: var(--sa-glass); box-shadow: 0 6px 18px -8px rgb(0 0 0 / 0.5), inset 0 0 0 1px var(--sa-line); }
.ds-cht__react button { width: 2.1rem; height: 2.1rem; font-size: 1.2rem; }
.ds-cht__reacted { font-style: normal; margin-top: -0.45rem; padding: 0 0.35rem; border-radius: 999px; font-size: 0.8rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-cht__field { position: relative; flex: 1; min-width: 0; display: flex; align-items: center; }
.ds-cht__bar .ds-cht__field input { padding-right: 2.6rem; width: 100%; }
.ds-cht__field button { position: absolute; right: 0.25rem; width: 2.2rem; height: 2.2rem; border-radius: 50%; font-size: 1.15rem; background: transparent; }
.ds-cht__field button.is-on { background: rgb(255 255 255 / 0.12); }
.ds-cht__bar button.ds-cht__like { background: transparent; padding: 0; width: 2.75rem; font-size: 1.5rem; }
.ds-cht__emoji { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.5rem; border-radius: 1rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
.ds-cht__emoji > span { display: flex; gap: 0.25rem; }
.ds-cht__emoji > span button { padding: 0.2rem 0.5rem; border-radius: 0.5rem; font-size: 1rem; opacity: 0.6; }
.ds-cht__emoji > span button.is-on { opacity: 1; background: rgb(255 255 255 / 0.1); }
.ds-cht__emoji > div { display: grid; grid-template-columns: repeat(8, 1fr); gap: 0.1rem; }
.ds-cht__emoji > div button { height: 2.4rem; font-size: 1.45rem; border-radius: 0.5rem; }
.ds-cht__scanpic { display: flex; align-items: center; gap: 0.5rem; padding: 0.4rem 0.6rem; border-radius: 0.8rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); font-size: 0.78rem; color: var(--sa-muted); }
.ds-cht__scanpic img { width: 3rem; height: 2.4rem; object-fit: cover; border-radius: 0.5rem; }
.ds-cht__scanpic button { margin-left: auto; padding: 0 0.4rem; }
.ds-sa__boxchat { display: grid; place-items: center; height: 2.75rem; margin-top: 0.5rem; border-radius: 0.9rem; font-weight: 800; font-size: 0.9rem; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
.ds-sa .ds-dr__chat { display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; flex: none; background: rgb(246 190 0 / 0.14); color: var(--sa-gold); font-size: 1rem; position: relative; }
.ds-sa .ds-dr__chat em { position: absolute; top: -0.2rem; right: -0.2rem; font-style: normal; min-width: 1.1rem; height: 1.1rem; padding: 0 0.25rem; border-radius: 999px; background: var(--sa-bad); color: #fff; font-size: 0.65rem; font-weight: 900; line-height: 1.1rem; text-align: center; }
.ds-sa__hello .ds-dr__chat { margin-left: auto; }

/* ===== Part 52d: phone chat: 16 px fields (an iPhone zooms in on smaller ones and the screen gets wide), round send button, no sideways scroll ===== */
.ds-cht { overflow-x: hidden; max-width: 100vw; }
.ds-cht .ds-sa__screen { max-width: 40rem; margin-inline: auto; }
.ds-cht input, .ds-cht textarea, .ds-cht__search, .ds-cht__bar .ds-cht__field input { font-size: 16px !important; }
.ds-cht__bar { gap: 0.4rem; }
.ds-cht__bar button[type="submit"] { width: 2.75rem; padding: 0; display: grid; place-items: center; font-size: 1.15rem; }
.ds-cht__bar label, .ds-cht__bar button.ds-cht__like { width: 2.5rem; height: 2.75rem; }
.ds-cht__top { max-width: 100%; }
.ds-cht__msg { max-width: 82%; }
.ds-cht__pics img { max-width: 100%; }

/* ===== Part 54: announcements, normal call (board 97) ===== */
.ds-cht__ann { display: flex; flex-direction: column; gap: 0.4rem; padding: 0.75rem; border-radius: 1rem; background: rgb(246 190 0 / 0.14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.5); color: var(--sa-text); }
.ds-cht__ann > span { display: flex; align-items: center; gap: 0.5rem; }
.ds-cht__ann b { font-size: 0.75rem; color: var(--sa-gold); }
.ds-cht__ann small { margin-left: auto; font-size: 0.7rem; color: var(--sa-muted); }
.ds-cht__ann small.is-ok { margin-left: 0; color: var(--sa-ok); font-weight: 800; }
.ds-cht__ann p { margin: 0; font-size: 0.88rem; line-height: 1.35; white-space: pre-line; }
.ds-cht__ann button { height: 2.5rem; border-radius: 0.8rem; background: var(--sa-gold); color: #0e2433; font-weight: 900; font-size: 0.88rem; }
.ds-dr__annbar { text-decoration: none; margin-bottom: 0.25rem; }
.ds-cht__call { margin-left: auto; display: grid; place-items: center; width: 2.5rem; height: 2.5rem; border-radius: 50%; background: rgb(52 195 143 / 0.18); font-size: 1rem; flex: none; }
.ds-cht__callnote { align-self: center; padding: 0.3rem 0.8rem; border-radius: 999px; background: rgb(52 195 143 / 0.14); color: var(--sa-ok); font-size: 0.72rem; font-weight: 700; }

/* ===== Part 55: Mga ruta, route on New trip and Delivery trips (board 98) ===== */
.ds-rt { display: flex; flex-direction: column; gap: 14px; }
.ds-rt__pill { align-self: flex-start; padding: 6px 12px; border-radius: 999px; background: #fff1dc; color: #8a5a00; font-size: 13px; font-weight: 800; }
.ds-rt__grid { display: grid; grid-template-columns: minmax(300px, 0.9fr) minmax(0, 1.6fr); gap: 16px; align-items: start; }
@media (max-width: 1100px) { .ds-rt__grid { grid-template-columns: 1fr; } }
.ds-rt__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rt__head b { font-size: 17px; }
.ds-rt__head small { color: #6b7b88; font-size: 13px; }
.ds-rt__dot { width: 14px; height: 14px; border-radius: 50%; flex: none; }
.ds-rt__add { margin-left: auto; height: 34px; padding: 0 14px; border-radius: 10px; background: #f6be00; color: #0e2433; font-weight: 900; font-size: 13px; }
.ds-rt__route { display: flex; align-items: center; gap: 12px; padding: 12px 14px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; color: #0e2433; }
.ds-rt__route.is-on { background: #f6fbff; box-shadow: inset 0 0 0 2px #1d6fb8; }
.ds-rt__route > i { width: 14px; height: 14px; border-radius: 50%; flex: none; }
.ds-rt__rname { display: flex; flex-direction: column; min-width: 0; flex: 1; }
.ds-rt__rname small { color: #6b7b88; font-size: 12.5px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
.ds-rt__rnum { display: flex; flex-direction: column; align-items: flex-end; flex: none; }
.ds-rt__rnum small { color: #6b7b88; font-size: 12px; }
.ds-rt__empty { padding: 14px; border-radius: 14px; background: #f6f8fa; color: #6b7b88; font-size: 13.5px; }
.ds-rt__lone { display: flex; flex-direction: column; gap: 6px; padding: 12px 14px; border-radius: 14px; background: #fff6e5; box-shadow: inset 0 0 0 1px rgb(246 190 0 / .6); }
.ds-rt__lone b { color: #8a5a00; font-size: 14px; }
.ds-rt__lone span { display: flex; align-items: center; gap: 8px; font-size: 13.5px; }
.ds-rt__lone em { font-style: normal; flex: 1; }
.ds-rt__lone button { padding: 4px 10px; border-radius: 8px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; font-size: 12.5px; font-weight: 700; }
.ds-rt__lone small { color: #6b7b88; font-size: 12px; }
.ds-rt__form { display: grid; grid-template-columns: 1fr 1fr; gap: 12px 18px; }
.ds-rt__form > label, .ds-rt__form > span { display: flex; flex-direction: column; gap: 6px; font-size: 14px; }
@media (max-width: 760px) { .ds-rt__form { grid-template-columns: 1fr; } }
.ds-rt__colors { display: flex; gap: 8px; }
.ds-rt__colors button { width: 28px; height: 28px; border-radius: 50%; box-shadow: 0 0 0 2px #fff; }
.ds-rt__colors button.is-on { box-shadow: 0 0 0 2px #fff, 0 0 0 4px #0e2433; }
.ds-rt__save { display: flex; align-items: center; gap: 10px; }
.ds-rt__save .ds-nt__go { width: auto; padding: 0 20px; }
.ds-rt__del { margin-left: auto; padding: 8px 12px; border-radius: 10px; color: #a3241b; font-size: 13px; font-weight: 700; }
.ds-rt__places { display: flex; flex-direction: column; gap: 10px; padding-top: 12px; border-top: 1px solid #eef1f4; }
.ds-rt__places.is-locked { opacity: .55; }
.ds-rt__places .ds-nt__chip small { opacity: .7; font-weight: 600; }
.ds-rt__whole { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rt__cities { display: flex; flex-wrap: wrap; gap: 8px; }
.ds-rt__city { display: inline-flex; align-items: center; gap: 6px; height: 36px; padding: 0 12px; border-radius: 999px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; color: #33424e; font-weight: 700; font-size: 13.5px; }
.ds-rt__city em { font-style: normal; font-weight: 900; }
.ds-rt__city small { font-weight: 600; opacity: .75; }
.ds-rt__city.is-mine { background: #0e2433; color: #fff; box-shadow: none; }
.ds-rt__city.is-none { background: #fff6e5; color: #8a5a00; box-shadow: inset 0 0 0 1px rgb(246 190 0 / .6); }
.ds-rt__type { display: flex; gap: 8px; flex-wrap: wrap; }
.ds-rt__type .ds-te__input { flex: 1; min-width: 160px; }
.ds-nt__route { display: flex; flex-direction: column; gap: 8px; margin-top: 4px; padding: 12px 14px; border-radius: 14px; background: #fffaf0; box-shadow: inset 0 0 0 2px #f6be00; }
.ds-nt__route > b { font-size: 14.5px; }
.ds-nt__route > b em { font-style: normal; font-weight: 600; color: #6b7b88; font-size: 12.5px; }
.ds-nt__route .ds-nt__chip small { opacity: .7; font-weight: 600; }
.ds-nt__route .ds-nt__chip.is-offday:not(.is-on) { opacity: .6; }
.ds-nt__route .ds-nt__chip i { border-radius: 50%; }
.ds-nt__offday { color: #8a5a00; font-weight: 700; font-size: 12.5px; }
.ds-nt__def { align-self: flex-start; padding: 2px 8px; border-radius: 999px; background: #fff1dc; color: #8a5a00 !important; font-weight: 800; }
.ds-rd { gap: 12px; box-shadow: inset 0 0 0 2px #f6be00, 0 12px 32px -18px rgb(14 36 51 / .25); }
.ds-rd__head { display: flex; align-items: center; gap: 10px; flex-wrap: wrap; }
.ds-rd__head b { font-size: 16px; }
.ds-rd__head small { color: #6b7b88; font-size: 13px; }
.ds-rd__head a { margin-left: auto; color: #1d6fb8; font-weight: 700; font-size: 13px; }
.ds-rd__grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(170px, 1fr)); gap: 10px; }
.ds-rd__card { display: flex; flex-direction: column; gap: 6px; padding: 12px; border-radius: 14px; background: #fff; box-shadow: inset 0 0 0 1px #e1e7ec; text-align: left; color: #0e2433; }
.ds-rd__card.is-off { background: #f8fafc; }
.ds-rd__card small { font-size: 12px; color: #4b5b68; }
.ds-rd__name { display: flex; align-items: center; gap: 6px; }
.ds-rd__name i { width: 10px; height: 10px; border-radius: 50%; }
.ds-rd__bar { height: 6px; border-radius: 999px; background: #eef1f4; overflow: hidden; }
.ds-rd__bar i { display: block; height: 100%; border-radius: 999px; }
.ds-rd__warn { color: #8a5a00 !important; font-weight: 800; }
.ds-rd__ok { color: #17895e !important; }
.ds-rd__muted { color: #6b7b88 !important; }
.dark .ds-rt__route, .dark .ds-rt__city, .dark .ds-rd__card { background: rgb(255 255 255 / .05); color: inherit; box-shadow: inset 0 0 0 1px rgb(255 255 255 / .1); }
.dark .ds-rt__route.is-on { box-shadow: inset 0 0 0 2px #5aa7e6; }
.dark .ds-rt__city.is-mine { background: #fff; color: #0e2433; }
.dark .ds-nt__route, .dark .ds-rt__lone { background: rgb(246 190 0 / .08); }
.dark .ds-rd__card.is-off { background: rgb(255 255 255 / .02); }

/* ===== Part 50: light theme of the Scan app and Driver app (generated by tools/lighttheme.py, do not edit by hand) ===== */
html[data-app-theme="light"] .ds-sa { background: radial-gradient(120% 70% at 0% 0%, #ffffff 0%, #eef2f5 60%); color-scheme: light; --sa-ok: #17a673; --sa-bad: #c8372b; --sa-wet: #2f6fb0; --sa-warn: #b26b00; }
html[data-app-theme="light"] .ds-result { background: #ffffff; box-shadow: 0 1px 2px rgb(14 36 51 / 0.06), 0 0 0 1px rgb(14 36 51 / 0.05); }
html[data-app-theme="light"] .dark .ds-result { background: #ffffff; }
html[data-app-theme="light"] .ds-result__icon { color: var(--ds-tone); }
html[data-app-theme="light"] .ds-result__eyebrow { color: var(--ds-tone); }
html[data-app-theme="light"] .ds-result__invoice { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-result__invoice { color: #0e2433; }
html[data-app-theme="light"] .ds-result__message { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-result__message { color: #0e2433; }
html[data-app-theme="light"] .ds-result__chip { background: var(--ds-navy); color: var(--ds-signal); }
html[data-app-theme="light"] .ds-result__grid { border-top: 1px dashed rgb(14 36 51 / 0.15); }
html[data-app-theme="light"] .ds-result__grid dt { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-result__grid dd { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-result__grid dd { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-driver { color: var(--ds-navy); }
html[data-app-theme="light"] .dark .ds-driver { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__soft { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__trip { background: var(--ds-navy); color: #0e2433; }
html[data-app-theme="light"] .ds-driver__trip .ds-driver__soft { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__pill { background: var(--ds-signal); color: var(--ds-navy); }
html[data-app-theme="light"] .ds-driver__progress-head { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__progress-head strong { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__left { color: var(--ds-signal); }
html[data-app-theme="light"] .ds-driver__warn { color: #a30000; }
html[data-app-theme="light"] .ds-driver__trip--done { background: var(--ds-ok); }
html[data-app-theme="light"] .ds-driver__done-sub { color: #0e2433; }
html[data-app-theme="light"] .ds-driver__card { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__card { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__action { background: #ffffff; color: var(--ds-navy); box-shadow: inset 0 0 0 1.5px #d5dde3; }
html[data-app-theme="light"] .ds-driver__action--primary { background: var(--ds-signal); box-shadow: none; }
html[data-app-theme="light"] .ds-driver__action:focus-visible { outline: 3px solid var(--ds-navy); }
html[data-app-theme="light"] .ds-driver__count { background: var(--ds-signal); color: var(--ds-navy); }
html[data-app-theme="light"] .ds-stop { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-stop { background: #ffffff; }
html[data-app-theme="light"] .ds-stop--priority { background: #fff8db; box-shadow: inset 0 0 0 1.5px var(--ds-signal); }
html[data-app-theme="light"] .ds-stop--problem { box-shadow: inset 0 0 0 1.5px #f2c4c4; }
html[data-app-theme="light"] .ds-stop--soft { background: var(--ds-deck); box-shadow: none; }
html[data-app-theme="light"] .dark .ds-stop--priority, html[data-app-theme="light"] .dark .ds-stop--soft { background: #ffffff; }
html[data-app-theme="light"] .ds-stop__label { color: #b02e2e; }
html[data-app-theme="light"] .ds-stop__address, html[data-app-theme="light"] .ds-stop__remark { color: #5b6e7c; }
html[data-app-theme="light"] .dark .ds-stop__address, html[data-app-theme="light"] .dark .ds-stop__remark { color: #5b6e7c; }
html[data-app-theme="light"] .ds-stop__count { color: #2f6f9f; }
html[data-app-theme="light"] .ds-stop__call { background: var(--ds-navy); color: #0e2433; }
html[data-app-theme="light"] .ds-driver__areas { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__areas { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__area + .ds-driver__area { border-top: 1px solid #e8edf1; }
html[data-app-theme="light"] .ds-driver__area-name span, html[data-app-theme="light"] .ds-driver__area-count span { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__chev { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__list { background: #ffffff; box-shadow: 0 0 0 1px rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-driver__list { background: #ffffff; }
html[data-app-theme="light"] .ds-driver__done-row + .ds-driver__done-row { border-top: 1px solid #e8edf1; }
html[data-app-theme="light"] .ds-driver__nophoto { background: #e4e9ed; color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__done-text span, html[data-app-theme="light"] .ds-driver__done-when span:last-child { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__ok { color: var(--ds-ok); }
html[data-app-theme="light"] .ds-driver__empty { border: 2px dashed #c9d3da; }
html[data-app-theme="light"] .ds-driver__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .dark .ds-driver__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-driver__empty-icon { background: var(--ds-navy); color: var(--ds-signal); }
html[data-app-theme="light"] .ds-driver__undo > span { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-driver__locked { color: var(--ds-steel); }
html[data-app-theme="light"] .ds-sa { --sa-text: #0e2433; --sa-muted: #5b6e7c; --sa-line: rgb(14 36 51 / 0.12); --sa-glass: #ffffff; --sa-gold: #f6be00; --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b; color: var(--sa-text); background: radial-gradient(120% 70% at 0% 0%, #ffffff 0%, #ffffff 55%); }
html[data-app-theme="light"] .ds-sa__hello small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__avatar { color: #0a1219; background: linear-gradient(135deg, #f6be00, #e08a00); }
html[data-app-theme="light"] .ds-sa__today { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__today dt { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa .is-bad { color: #c8372b; }
html[data-app-theme="light"] .ds-sa__ring circle { fill: none; }
html[data-app-theme="light"] .ds-sa__ring .is-track { stroke: rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__ring .is-fill { stroke: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__ring .is-fill.is-ok { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__ring > span small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__ring.is-big i { background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__label { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__list { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__row { color: inherit; }
html[data-app-theme="light"] .ds-sa__row + .ds-sa__row { box-shadow: inset 0 1px 0 var(--sa-line); }
html[data-app-theme="light"] .ds-sa__row:active { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__chip { color: var(--sa-gold); background: rgb(246 190 0 / 0.1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.18); }
html[data-app-theme="light"] .ds-sa__rowtext small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__chev { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__foot { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__online i { background: var(--sa-ok); box-shadow: 0 0 0 4px rgb(52 195 143 / 0.18); }
html[data-app-theme="light"] .ds-sa__footlinks button { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__note { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__pill { background: #ffffff; color: inherit; }
html[data-app-theme="light"] .ds-sa__title small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__choice { color: inherit; background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__choicetext small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__choicetext .is-num { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__back { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__count small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__sheet { background: rgb(255 255 255 / 0.98); box-shadow: 0 -20px 50px rgb(14 36 51 / 0.18), inset 0 1px 0 rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__sheet.is-bad { background: rgb(255 255 255 / 0.98); box-shadow: 0 -20px 50px rgb(14 36 51 / 0.18), inset 0 1px 0 rgb(255 107 94 / 0.25); }
html[data-app-theme="light"] .ds-sa__sheet.is-warn { background: rgb(255 255 255 / 0.98); }
html[data-app-theme="light"] .ds-sa__grab { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__hit small { color: #10935f; }
html[data-app-theme="light"] .ds-sa__sheet.is-bad .ds-sa__hit small { color: #a30f00; }
html[data-app-theme="light"] .ds-sa__sheet.is-warn .ds-sa__hit small { color: #a36200; }
html[data-app-theme="light"] .ds-sa__hit em { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__mark.is-ok { background: var(--sa-ok); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__mark.is-bad { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-sa__mark.is-warn { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__msg { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__who { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__who > span:first-child { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__who small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__segthumb { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__segthumb.is-damaged { background: var(--sa-bad); }
html[data-app-theme="light"] .ds-sa__segthumb.is-wet { background: var(--sa-wet); }
html[data-app-theme="light"] .ds-sa__segthumb.is-open { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__seg button { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__seg button.is-on { color: #0a1219; }
html[data-app-theme="light"] .ds-sa__seg i.is-good { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__seg i.is-damaged { background: var(--sa-bad); }
html[data-app-theme="light"] .ds-sa__seg i.is-wet { background: var(--sa-wet); }
html[data-app-theme="light"] .ds-sa__seg i.is-open { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__seg button.is-on i { background: #ffffff; }
html[data-app-theme="light"] .ds-sa__note-in { border: 0; background: #ffffff; color: var(--sa-text); box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-sa__addphoto { background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__err { color: #a30f00; }
html[data-app-theme="light"] .ds-sa__primary { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__secondary { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__done > p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__totals { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__totals span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
html[data-app-theme="light"] .ds-sa__totals small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__waiting { color: var(--sa-gold); background: rgb(246 190 0 / 0.12); }
html[data-app-theme="light"] .ds-sa__waiting.is-none { color: var(--sa-muted); background: #ffffff; }
html[data-app-theme="light"] .ds-sa__choice.is-finished .ds-sa__ring .is-fill { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__more { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__avatar.is-green { background: linear-gradient(135deg, #34c38f, #1f9a6c); }
html[data-app-theme="light"] .ds-sa__ring .is-fill.is-green { stroke: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__today dd.is-ok { color: #10935f; }
html[data-app-theme="light"] .ds-sa__today dd.is-warn { color: var(--sa-warn); }
html[data-app-theme="light"] .ds-dr__scanbtn { box-shadow: 0 14px 34px rgb(246 190 0 / 0.22); }
html[data-app-theme="light"] .ds-dr__labelrow button { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__list.is-warn { box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.35); }
html[data-app-theme="light"] .ds-sa__list.is-warn .ds-sa__rowtext strong { color: #a36200; }
html[data-app-theme="light"] .ds-dr__undo { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__office { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__crew { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__crew i { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__celebrate p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sa__empty { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sa__empty-icon { background: rgb(246 190 0 / 0.1); color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sa__empty p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__scanmini { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__search { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__search input { border: 0; outline: 0; background: transparent; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sa__segthumb.is-light { background: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__card { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-dr__cardmain { color: inherit; }
html[data-app-theme="light"] .ds-dr__cardtop em { color: #5b6e7c; background: #ffffff; }
html[data-app-theme="light"] .ds-dr__cardtop em.is-ok { color: #10935f; background: rgb(52 195 143 / 0.14); }
html[data-app-theme="light"] .ds-dr__cardtop em.is-warn { color: #a36200; background: rgb(240 169 59 / 0.14); }
html[data-app-theme="light"] .ds-dr__cardmain small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__call { background: rgb(52 195 143 / 0.14); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-dr__toast { background: rgb(255 255 255 / 0.96); box-shadow: 0 16px 40px rgb(14 36 51 / 0.18), inset 0 0 0 1px rgb(52 195 143 / 0.4); }
html[data-app-theme="light"] .ds-dr__toast small { color: #1b885a; }
html[data-app-theme="light"] .ds-dr__toast button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__toast circle { fill: none; }
html[data-app-theme="light"] .ds-dr__toast .is-track { stroke: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-dr__toast .is-fill { stroke: var(--sa-gold); }
html[data-app-theme="light"] .ds-dr__ontruck { background: rgb(52 195 143 / 0.14); color: #10935f; }
html[data-app-theme="light"] .ds-dr__tags strong { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__tags em { background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__receiver span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__two a { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__meta { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__prev { color: #a36200; }
html[data-app-theme="light"] .ds-sa__primary.is-green { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sa__primary.is-amber { background: var(--sa-warn); }
html[data-app-theme="light"] .ds-sa__primary.is-off { background: rgb(14 36 51 / 0.35); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__link { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__sheethead small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__sheethead.is-warn small { color: #845c1f; }
html[data-app-theme="light"] .ds-dr__sheethead > span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__proof b { background: rgb(255 255 255 / 0.90); }
html[data-app-theme="light"] .ds-dr__proof button { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__proof em { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__other { background: rgb(255 196 61 / 0.14); box-shadow: inset 0 0 0 1px rgb(255 196 61 / 0.45); }
html[data-app-theme="light"] .ds-dr__other b { color: #a36c00; }
html[data-app-theme="light"] .ds-dr__other small { color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__other button { background: #ffc43d; color: #0a1219; }
html[data-app-theme="light"] .ds-dr__other button.is-x { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-dr__add { background: #ffffff; box-shadow: inset 0 0 0 1.5px rgb(14 36 51 / 0.18); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__chips button { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__chips button.is-on { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-sa__sheet.is-warn .ds-sa__note-in { background: #ffffff; }
html[data-app-theme="light"] .ds-dr__risk { background: rgb(240 169 59 / 0.14); box-shadow: inset 0 0 0 1px rgb(240 169 59 / 0.4); color: #a36200; }
html[data-app-theme="light"] .ds-dr__risk b { color: #a36200; }
html[data-app-theme="light"] .ds-dr__voice { background: rgb(108 85 217 / 0.16); }
html[data-app-theme="light"] .ds-dr__voice button { background: #8b78ff; color: #ffffff; }
html[data-app-theme="light"] .ds-dr__voice button.is-on { background: #ff6b5e; }
html[data-app-theme="light"] .ds-dr__voice small { color: #1700a3; }
html[data-app-theme="light"] .ds-sa__aiflag { background: rgb(108 85 217 / 0.2); box-shadow: inset 0 0 0 1px rgb(139 120 255 / 0.5); color: #0e2433; }
html[data-app-theme="light"] .ds-sa__aiflag small { color: #1700a3; }
html[data-app-theme="light"] .ds-sa__aiflag button { background: #ff6b5e; color: #ffffff; }
html[data-app-theme="light"] .ds-sa__aiflag button.is-plain { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sa__aibadge { background: #8b78ff; color: #ffffff; }
html[data-app-theme="light"] .ds-ld__next { background: #eef4fb; box-shadow: inset 0 0 0 1px #c8dcf2; color: #0e2433; }
html[data-app-theme="light"] .ds-ld__next small { color: #1f5f9e; }
html[data-app-theme="light"] .ds-ld__next small b { background: #1f5f9e; color: #ffffff; }
html[data-app-theme="light"] .ds-ld__next small b.is-middle { background: #4b3aa8; }
html[data-app-theme="light"] .ds-ld__next small b.is-back { background: #8a5a00; }
html[data-app-theme="light"] .ds-ld__next.is-dark { background: rgb(255 255 255 / 0.90); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .35); color: #0e2433; }
html[data-app-theme="light"] .ds-ld__next.is-dark small { color: #004fa3; }
html[data-app-theme="light"] .ds-ld__early { background: #fff1d6; color: #7a5200; }
html[data-app-theme="light"] .ds-ld__kicker { color: #a36200; }
html[data-app-theme="light"] .ds-ld__spot { background: rgb(140 196 255 / .14); color: #004fa3; }
html[data-app-theme="light"] .ds-ld__spot span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ld__spot.is-middle { background: rgb(176 160 255 / .14); color: #1b00a3; }
html[data-app-theme="light"] .ds-ld__spot.is-back { background: rgb(240 169 59 / .14); color: #a36200; }
html[data-app-theme="light"] .ds-nav__next { background: rgb(246 190 0 / .1); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .35); }
html[data-app-theme="light"] .ds-nav__next small { color: #a37a00; }
html[data-app-theme="light"] .ds-nav__next em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__next button { background: var(--sa-gold, #f6be00); color: #0a1219; }
html[data-app-theme="light"] .ds-nav__no { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__no.is-next { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-nav__no.is-prio { box-shadow: 0 0 0 2px #d9534a; }
html[data-app-theme="light"] .ds-nav__go { background: rgb(140 196 255 / .14); color: #004fa3; }
html[data-app-theme="light"] .ds-nav__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__hint button { color: #004fa3; }
html[data-app-theme="light"] .ds-nav__veil { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__sheet { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__sheet > small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__addr { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__chips em { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-nav__app { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__app small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__app .is-waze { background: #33ccff; color: #0a1219; }
html[data-app-theme="light"] .ds-nav__app .is-google { background: #ffffff; color: #1a73e8; }
html[data-app-theme="light"] .ds-nav__app .is-apple { background: #e9eef2; color: #0e2433; }
html[data-app-theme="light"] .ds-nav__remember { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__soft { background: rgb(140 196 255 / .12); color: #004fa3; }
html[data-app-theme="light"] .ds-nav__soft.is-warn { background: rgb(240 169 59 / .14); color: #a36200; }
html[data-app-theme="light"] .ds-nav__back { background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
html[data-app-theme="light"] .ds-nav__back small { color: #099b63; }
html[data-app-theme="light"] .ds-nav__back > span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-nav__link { color: #5b6e7c; }
html[data-app-theme="light"] .ds-trk__ask { background: rgb(140 196 255 / .07); box-shadow: inset 0 0 0 1px rgb(140 196 255 / .25); }
html[data-app-theme="light"] .ds-trk__pin { background: rgb(140 196 255 / .14); }
html[data-app-theme="light"] .ds-trk__ask p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-trk__ask li { background: #ffffff; }
html[data-app-theme="light"] .ds-trk__ask li b { color: #099b63; }
html[data-app-theme="light"] .ds-trk__ask li i { color: #004fa3; }
html[data-app-theme="light"] .ds-trk__ask small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__help { color: var(--sa-gold); background: rgb(246 190 0 / 0.12); box-shadow: inset 0 0 0 1px rgb(246 190 0 / 0.35); }
html[data-app-theme="light"] .ds-fd__home { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__home > span:first-child { background: rgb(246 190 0 / .14); }
html[data-app-theme="light"] .ds-fd__home small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__top small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__back { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__dots i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-fd__dots i.is-done { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-fd__dots i.is-on { background: var(--sa-gold); }
html[data-app-theme="light"] .ds-fd__cash { background: rgb(52 195 143 / .1); }
html[data-app-theme="light"] .ds-fd__cash small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__intro p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__big { background: #ffffff; }
html[data-app-theme="light"] .ds-fd__big.is-ok { background: rgb(52 195 143 / .16); color: var(--sa-ok); }
html[data-app-theme="light"] .ds-fd__tin { background: rgb(246 190 0 / .1); color: var(--sa-text) !important; }
html[data-app-theme="light"] .ds-fd__thumb { background: var(--sa-glass); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__warn { background: rgb(240 169 59 / .14); color: #a36800; }
html[data-app-theme="light"] .ds-fd__warn.is-bad { background: rgb(255 107 94 / .15); color: #a30f00; }
html[data-app-theme="light"] .ds-fd__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-fd__seg button { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__seg button.is-on { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-fd__form small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-fd__form input { border: 0; background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-fd__form input:focus { outline: 2px solid var(--sa-gold); }
html[data-app-theme="light"] .ds-fd__kml { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-fd__kml span + span { box-shadow: inset 1px 0 0 var(--sa-line); }
html[data-app-theme="light"] .ds-fd__kml small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__tile { background: var(--sx, #1d6fb8); color: #ffffff; }
html[data-app-theme="light"] .ds-sx__setrows { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__setadd { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-sx__here { background: rgb(246 140 0 / .16); color: #a35c00; }
html[data-app-theme="light"] .ds-sx__set { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__set small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__set.is-done { background: rgb(52 195 143 / .14); }
html[data-app-theme="light"] .ds-sx__set.is-split { background: rgb(240 169 59 / .14); }
html[data-app-theme="light"] .ds-sx__set.is-split small { color: #a36800; }
html[data-app-theme="light"] .ds-sx__dots i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sx__dots i.is-on { background: var(--sa-ok); }
html[data-app-theme="light"] .ds-sx__link { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-sx__team span { background: #ffffff; color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__team span.is-me { color: var(--sa-gold); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .4); }
html[data-app-theme="light"] .ds-sx__team b { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__truck { background: rgb(232 89 12 / .16); box-shadow: inset 0 0 0 1px rgb(232 89 12 / .5); }
html[data-app-theme="light"] .ds-sx__truck.is-paused { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sx__truckhead button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__truckn { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__truckn b { color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__picker { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__picker > button:not(.ds-sx__link) { background: #ffffff; color: var(--sa-text); }
html[data-app-theme="light"] .ds-sx__picker small, html[data-app-theme="light"] .ds-sx__picker p { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__open { background: rgb(240 169 59 / .1); box-shadow: inset 0 0 0 1px rgb(240 169 59 / .4); }
html[data-app-theme="light"] .ds-sx__open > small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__miss { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__miss small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__why button { background: rgb(14 36 51 / 0.35); color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__why button.is-on { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-ws__wh { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws select, html[data-app-theme="light"] .ds-ws input[type=text], html[data-app-theme="light"] .ds-ws textarea { border: 1px solid #d5dde3; background: #ffffff; color: inherit; }
html[data-app-theme="light"] .dark .ds-ws select, html[data-app-theme="light"] .dark .ds-ws input[type=text], html[data-app-theme="light"] .dark .ds-ws textarea { background: #ffffff; border-color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-ws__row { border-top: 1px solid rgb(14 36 51 / 0.06); }
html[data-app-theme="light"] .dark .ds-ws__row { border-color: rgb(14 36 51 / 0.11); }
html[data-app-theme="light"] .ds-ws__row.is-head { border-top: 0; color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__code input { color: #0e2433 !important; background: var(--c) !important; border-color: var(--c) !important; }
html[data-app-theme="light"] .ds-ws__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__del { color: #c8372d; }
html[data-app-theme="light"] .ds-ws__del:hover { background: #fde8e6; }
html[data-app-theme="light"] .ds-ws__empty p { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__err { color: #c8372d; }
html[data-app-theme="light"] .ds-ws__toggle small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__result { background: color-mix(in srgb, var(--c) 12%, transparent); box-shadow: inset 0 0 0 1px color-mix(in srgb, var(--c) 40%, transparent); }
html[data-app-theme="light"] .ds-ws__result > strong { background: var(--c); color: #0e2433; }
html[data-app-theme="light"] .ds-ws__result small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sx__stop { background: rgb(255 107 94 / .15); color: #a30f00; }
html[data-app-theme="light"] .ds-ws__badge { background: var(--c); color: #0e2433; }
html[data-app-theme="light"] .ds-sa__size { background: rgb(246 190 0 / 0.18) !important; color: #9a6f00 !important; }
html[data-app-theme="light"] .ds-sa__count small.ds-sa__space { color: #9a6f00; }
html[data-app-theme="light"] .ds-sx__topup { background: rgb(52 195 143 / .1); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .4); }
html[data-app-theme="light"] .ds-sx__topup > small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__toprow { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__toprow small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sx__toprow button { background: var(--sa-ok); color: #0a1219; }
html[data-app-theme="light"] .ds-pt__count { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__count button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-pt__count input { border: 0; background: transparent; color: var(--sa-text); outline: none; }
html[data-app-theme="light"] .ds-pt__hint { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-pt { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__title small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__logo { background: #ffffff; color: #9a6f00; }
html[data-app-theme="light"] .ds-pt__date { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__chip { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__chip.is-on { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__lhead small, html[data-app-theme="light"] .ds-pt__muted { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__prov { background: #ffffff; box-shadow: inset 0 0 0 1px #eef1f4; }
html[data-app-theme="light"] .ds-pt__prov.is-planned { background: #f6f8fa; box-shadow: none; }
html[data-app-theme="light"] .ds-pt__provhead { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__provhead span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__provfoot { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__provfoot b { color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__provfoot b.is-in { color: #17895e; }
html[data-app-theme="light"] .ds-pt__cities { border-top: 1px dashed #dfe5ea; }
html[data-app-theme="light"] .ds-pt__cities em { color: #17895e; }
html[data-app-theme="light"] .ds-pt__unclear { background: #fff4d6; color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__made { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__tname b span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tname small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__truck { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__truck.is-free { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__truck.is-busy { background: #fff0d1; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__dot { background: #ffffff; box-shadow: 0 0 0 4px #e8ecef; }
html[data-app-theme="light"] .ds-pt__line { background: #c9d2d9; }
html[data-app-theme="light"] .ds-pt__fill { background: #eef1f4; }
html[data-app-theme="light"] .ds-pt__fill i { background: #bfe6d4; }
html[data-app-theme="light"] .ds-pt__fill i.is-full { background: #f6d77a; }
html[data-app-theme="light"] .ds-pt__age { background: #eef1f4; color: #33424e; }
html[data-app-theme="light"] .ds-pt__age.is-mid { background: #fff0d1; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__age.is-old { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-pt__why { color: #33424e; }
html[data-app-theme="light"] .ds-pt__why > span:first-child { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__sum { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sum button { background: #f6be00; color: #0a1219; }
html[data-app-theme="light"] .ds-pt__trk { background: #f6f8fa; }
html[data-app-theme="light"] .ds-pt__trk > span small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__trk .is-free { background: #17895e; color: #17895e; }
html[data-app-theme="light"] .ds-pt__trk .is-busy { background: #c97a00; color: #c97a00; }
html[data-app-theme="light"] .ds-pt__trk .is-kept { background: #6b7b88; color: #6b7b88; }
html[data-app-theme="light"] .ds-pt__trk .is-off { background: #c3ccd4; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__trk > small.is-free, html[data-app-theme="light"] .ds-pt__trk > small.is-busy, html[data-app-theme="light"] .ds-pt__trk > small.is-kept, html[data-app-theme="light"] .ds-pt__trk > small.is-off { background: transparent; }
html[data-app-theme="light"] .ds-pt__free { background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; color: #33424e; }
html[data-app-theme="light"] .ds-pt__fhead { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__fhead span { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__un { border-bottom: 1px solid #e3e8ec; }
html[data-app-theme="light"] .ds-pt__un b { color: #33424e; }
html[data-app-theme="light"] .ds-pt__un b.is-here { color: #17895e; }
html[data-app-theme="light"] .ds-pt__transfer { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ld__early.is-full { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-ld__bypass { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ld__citytop { background: #fff8e1; color: #6b4e00; box-shadow: inset 0 0 0 1px #f6d77a; }
html[data-app-theme="light"] .ds-sx__citytop { background: #ffffff; box-shadow: inset 0 0 0 1px #6b5a1c; color: #eef3f6; }
html[data-app-theme="light"] .ds-sx__citytop > b { color: #a37a00; }
html[data-app-theme="light"] .ds-sx__reasons button { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-pt__top { background: #fff8e1; box-shadow: inset 0 0 0 1px #f6d77a; }
html[data-app-theme="light"] .ds-pt__top > b span { color: #a37d00; }
html[data-app-theme="light"] .ds-pt__topopt { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__topopt.is-on { background: #ffffff; }
html[data-app-theme="light"] .ds-pt__topopt .ds-te__radio { box-shadow: inset 0 0 0 2px #c9a64a; }
html[data-app-theme="light"] .ds-pt__topopt.is-on .ds-te__radio { box-shadow: inset 0 0 0 6px #dbe3e9; }
html[data-app-theme="light"] .ds-pt__topopt small { color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__topopt .ds-cb__pill { background: #ffffff; color: #6b4e00; }
html[data-app-theme="light"] .ds-pt__ok { color: #17895e; }
html[data-app-theme="light"] .ds-pt__sets { background: #f6f8fa; }
html[data-app-theme="light"] .ds-pt__set { border-top: 1px solid #e3e8ec; }
html[data-app-theme="light"] .ds-pt__how { color: #33424e; }
html[data-app-theme="light"] .ds-pt__how b { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__tabs { border-bottom: 1px solid #dfe5ea; }
html[data-app-theme="light"] .ds-pt__tabs button { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tabs button.is-on { color: #0e2433; box-shadow: inset 0 -3px 0 #f6be00; }
html[data-app-theme="light"] .ds-pt__tabs button span { background: #e8ecef; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__tabs button.is-on span { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms { color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms i { background: #c3ccd4; color: #0e2433; }
html[data-app-theme="light"] .ds-pt__sms.is-on i { background: #1d6fb8; }
html[data-app-theme="light"] .ds-pt__sms small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pt__smslink { color: inherit; }
html[data-app-theme="light"] .ds-pt__transfer.is-bad { background: #fde8e8; color: #8a1f1f; }
html[data-app-theme="light"] .ds-ws__trip { background: #d9f2e6; color: #0e2433; }
html[data-app-theme="light"] .ds-ws__trip.is-new { background: #fff1c2; }
html[data-app-theme="light"] .ds-ws__trip.is-anyway { background: #ffe2b8; }
html[data-app-theme="light"] .ds-ws__trip button { border: 0; background: #ffffff; color: #8a5a00; }
html[data-app-theme="light"] .ds-pt__one { border-top: 1px solid #eef1f4; }
html[data-app-theme="light"] .ds-pt__madeone { background: #e6f6ef; color: #17895e; }
html[data-app-theme="light"] .ds-pt__trip.is-made { box-shadow: inset 0 0 0 2px #8fd3b4, 0 12px 32px -18px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-pt__one { border-color: rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-pt__noai { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__by small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__seg { background: #ffffff; box-shadow: inset 0 0 0 1px #d3dae0; }
html[data-app-theme="light"] .ds-ws__seg button { border: 0; background: transparent; color: #33424e; }
html[data-app-theme="light"] .ds-ws__seg button.is-on { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-ws__citynote { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__field { box-shadow: inset 0 0 0 1px #d3dae0; background: #ffffff; }
html[data-app-theme="light"] .ds-ws__field.is-open { box-shadow: inset 0 0 0 2px #1d6fb8; }
html[data-app-theme="light"] .ds-ws__chip { background: #eef6ff; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__chip.is-city { background: #eefaf3; color: #17895e; }
html[data-app-theme="light"] .ds-ws__chip button, html[data-app-theme="light"] .ds-ws__spot button { border: 0; background: transparent; color: inherit; }
html[data-app-theme="light"] .ds-ws__add { border: 0; background: transparent; color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__pop { background: #ffffff; box-shadow: 0 24px 48px -16px rgb(14 36 51 / 0.18), inset 0 0 0 1px #e3e8ec; }
html[data-app-theme="light"] .ds-ws__pop input { border: 0; border-bottom: 1px solid #eef1f4; background: #ffffff; }
html[data-app-theme="light"] .ds-ws__opts button { border: 0; border-bottom: 1px solid #f5f7f9; background: #ffffff; color: inherit; }
html[data-app-theme="light"] .ds-ws__opts button:hover { background: #f6f8fa; }
html[data-app-theme="light"] .ds-ws__opts small { color: #8a5a00; }
html[data-app-theme="light"] .ds-ws__none { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__done { border: 0; border-top: 1px solid #eef1f4; background: #f6f8fa; }
html[data-app-theme="light"] .ds-ws__new { color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__spotsw small { color: #33424e; }
html[data-app-theme="light"] .ds-ws__spot { background: #f3f5f7; box-shadow: inset 0 0 0 1px #d3dae0; }
html[data-app-theme="light"] .ds-ws__addspot { border: 0; background: #ffffff; box-shadow: inset 0 0 0 1px #b9cfe6; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__toggle.is-new { background: #f4f9ff; box-shadow: inset 0 0 0 1px #b9cfe6; }
html[data-app-theme="light"] .ds-ws__newpill { background: #e8f1fb; color: #1d5f99; }
html[data-app-theme="light"] .ds-ws__spotnote { color: #1d5f99; }
html[data-app-theme="light"] .dark .ds-ws__field, html[data-app-theme="light"] .dark .ds-ws__pop, html[data-app-theme="light"] .dark .ds-ws__pop input, html[data-app-theme="light"] .dark .ds-ws__opts button, html[data-app-theme="light"] .dark .ds-ws__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-sx__spoth { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sx__spots button { border: 0; background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-sx__skip { border: 0; background: #ffffff; color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__mine { color: inherit; background: rgb(246 190 0 / .14); box-shadow: inset 0 0 0 1px rgb(246 190 0 / .5); }
html[data-app-theme="light"] .ds-pk__mine small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__row em { color: var(--sa-gold); }
html[data-app-theme="light"] .ds-pk__open { background: #ffffff; }
html[data-app-theme="light"] .ds-pk__open small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__open button { background: var(--sa-gold); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__foot { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__group { background: #ffffff; }
html[data-app-theme="light"] .ds-pk__gh small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__gh small.is-done { color: var(--sa-ok); }
html[data-app-theme="light"] .ds-pk__box { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__box.is-combo { box-shadow: inset 0 0 0 1px rgb(90 168 255 / .7); }
html[data-app-theme="light"] .ds-pk__box.is-picked { background: rgb(52 195 143 / .16); color: #0b985e; }
html[data-app-theme="light"] .ds-pk__box.is-mine { background: rgb(52 195 143 / .3); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__box.is-missing { background: rgb(240 169 59 / .2); color: #a36200; }
html[data-app-theme="light"] .ds-pk__hit small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__sheet.is-ok strong { color: #0b985e; }
html[data-app-theme="light"] .ds-pk__sheet.is-warn strong { color: #a36200; }
html[data-app-theme="light"] .ds-pk__sheet.is-bad strong { color: #a30f00; }
html[data-app-theme="light"] .ds-pk__undo { background: #ffffff; color: #8a1f1f; }
html[data-app-theme="light"] .ds-pk__ready { background: rgb(52 195 143 / .14); box-shadow: inset 0 0 0 1px rgb(52 195 143 / .45); }
html[data-app-theme="light"] .ds-pk__ready b { color: #0b985e; }
html[data-app-theme="light"] .ds-pk__ready span { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__primary.is-light { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-sx__skel { background: rgb(255 255 255 / 0.90); }
html[data-app-theme="light"] .ds-sx__skel i { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-sx__skel small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sh__resume { background: var(--sa-gold); color: #0a1219; box-shadow: 0 16px 30px -18px rgb(246 190 0 / .8); }
html[data-app-theme="light"] .ds-sh__ring { background: conic-gradient(#ffffff calc(var(--p) * 1%), rgb(14 36 51 / 0.35) 0); }
html[data-app-theme="light"] .ds-sh__ring::before { background: var(--sa-gold); }
html[data-app-theme="light"] .ds-sh__stats > span { background: var(--sa-glass); box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-sh__stats small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sh__stats .is-bad b { color: #a30f00; }
html[data-app-theme="light"] .ds-sh__tile { color: inherit; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.11); }
html[data-app-theme="light"] .ds-sh__tile.is-done { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__chip { color: var(--c); background: color-mix(in srgb, var(--c) 16%, transparent); }
html[data-app-theme="light"] .ds-sh__tile small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-sh__badge { color: var(--sa-muted); background: #ffffff; }
html[data-app-theme="light"] .ds-sh__badge.is-on { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-sh__opening { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__opening i { background: #ffffff; }
html[data-app-theme="light"] .ds-sh__opening small { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-pk__next { color: #01a28e; background: rgb(46 196 182 / .22); }
html[data-app-theme="light"] .ds-sa .ds-pk__toast { color: #0e2433; background: rgb(255 255 255 / 0.90); box-shadow: inset 3px 0 0 var(--c), inset 0 0 0 1px rgb(14 36 51 / 0.13), 0 16px 30px -18px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-warn { color: #0e2433; }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-bad { color: #0e2433; }
html[data-app-theme="light"] .ds-sa .ds-pk__toast.is-ok { color: #0e2433; }
html[data-app-theme="light"] .ds-pk__sign { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__words b { color: var(--c); }
html[data-app-theme="light"] .ds-pk__words small { color: rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__undo2 { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__ok { background: var(--c); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__after small { color: #0e2433; text-shadow: 0 1px 2px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__after button { background: rgb(255 255 255 / 0.90); color: #0e2433; }
html[data-app-theme="light"] .ds-pk__timer { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-pk__timer i { background: #5be3a8; }
html[data-app-theme="light"] .ds-pk__last { background: rgb(255 255 255 / 0.90); box-shadow: inset 0 0 0 1px rgb(91 227 168 / .5); color: #138a5e; }
html[data-app-theme="light"] .ds-pk__last button { background: rgb(14 36 51 / 0.35); color: #0a1219; }
html[data-app-theme="light"] .ds-pk__sheet2 { background: #ffffff; box-shadow: 0 -16px 40px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-pk__peek { color: #0e2433; }
html[data-app-theme="light"] .ds-pk__peekrow small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-pk__peekrow em { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-which__head > span:first-child { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-which__head strong { color: #9a6f00; }
html[data-app-theme="light"] .ds-which__head small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt { color: #0e2433; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); }
html[data-app-theme="light"] .ds-which__opt small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__opt > b { color: #5b6e7c; }
html[data-app-theme="light"] .ds-ws__same { background: #fff6db; color: #7a5300; }
html[data-app-theme="light"] .dark .ds-ws__same { background: rgb(255 210 77 / .14); color: #9a6f00; }
html[data-app-theme="light"] .ds-which-desk { background: #fff8e1; box-shadow: inset 0 0 0 1px #f3d37a; }
html[data-app-theme="light"] .dark .ds-which-desk { background: rgb(255 210 77 / .08); box-shadow: inset 0 0 0 1px rgb(255 210 77 / .3); }
html[data-app-theme="light"] .ds-which-desk__head > span:first-child { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-which-desk__head small, html[data-app-theme="light"] .ds-which-desk__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which-desk__opt { background: #ffffff; box-shadow: 0 1px 0 #e3e8ec, 0 8px 20px -16px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .dark .ds-which-desk__opt { background: #ffffff; }
html[data-app-theme="light"] .ds-which-desk__opt:hover { box-shadow: inset 0 0 0 2px #f6be00; }
html[data-app-theme="light"] .ds-which-desk__opt kbd { background: #ffffff; color: #0e2433; }
html[data-app-theme="light"] .ds-which-desk__opt small { color: #33424e; }
html[data-app-theme="light"] .ds-which-desk__opt em { color: #5b6e7c; }
html[data-app-theme="light"] .ds-which__of { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-hc span { background: rgb(14 36 51 / 0.35); color: #0e2433; }
html[data-app-theme="light"] .ds-hc span b { color: #0e2433; }
html[data-app-theme="light"] .ds-hc span.is-done { background: rgb(91 227 168 / .18); color: #138a5e; }
html[data-app-theme="light"] .ds-ld__spot.is-sea { background: #ffd24d; color: #0a1219; }
html[data-app-theme="light"] .ds-ld__spot.is-sea span { color: #3a2e00; }
html[data-app-theme="light"] .ds-sea { background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.16); }
html[data-app-theme="light"] .ds-sea > small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sea > b { color: #0e2433; }
html[data-app-theme="light"] .ds-sea__hubs i { background: rgb(140 196 255 / .16); color: #004fa3; }
html[data-app-theme="light"] .ds-sa__primary.is-red { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-dr__block { background: #ffffff; box-shadow: inset 0 0 0 1px var(--sa-line); }
html[data-app-theme="light"] .ds-dr__blocklabel { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__hint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__need { background: rgb(255 107 94 / 0.12); color: #a31100; }
html[data-app-theme="light"] .ds-dr__need.is-done { background: rgb(52 195 143 / 0.12); color: #0c9760; }
html[data-app-theme="light"] .ds-dr__chips.is-bad button.is-on { background: var(--sa-bad); color: #ffffff; }
html[data-app-theme="light"] .ds-dr__chips.is-light button.is-on { background: var(--sa-text); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__field > span { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__signtext { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__sign canvas { background: #fbfaf6; box-shadow: inset 0 -2px 0 rgb(14 36 51 / 0.12); }
html[data-app-theme="light"] .ds-dr__signhint { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__signbar button { background: rgb(14 36 51 / 0.35); color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__signbar span { color: var(--sa-ok); }
html[data-app-theme="light"] .ds-dr__cant { color: var(--sa-muted); }
html[data-app-theme="light"] .ds-dr__cant input { accent-color: var(--sa-gold); }
html[data-app-theme="light"] .ds-dr__receiptlink { background: var(--sa-gold); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__next { background: rgb(90 168 255 / 0.12); }
html[data-app-theme="light"] .ds-dr__next b { color: #004ea3; }
html[data-app-theme="light"] .ds-dr__next small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-dr__next.is-office { background: rgb(240 169 59 / 0.14); }
html[data-app-theme="light"] .ds-dr__next.is-office b { color: #a36700; }
html[data-app-theme="light"] .ds-dr__lasttry { background: rgb(240 169 59 / 0.1); box-shadow: inset 3px 0 0 var(--sa-warn); color: #94650f; }
html[data-app-theme="light"] .ds-dr__lasttry b { color: #a36700; }
html[data-app-theme="light"] .ds-dr__lasttry q { color: #0e2433; }
html[data-app-theme="light"] .ds-dr__lasttry small { color: var(--sa-text); }
html[data-app-theme="light"] .ds-dr__trybadge { background: var(--sa-warn); color: #0a1219; }
html[data-app-theme="light"] .ds-dr__cardtop em.is-try { background: rgb(240 169 59 / 0.18); color: #a36700; }
html[data-app-theme="light"] .ds-me > .ds-sa__avatar { border: 0; }
html[data-app-theme="light"] .ds-me__wrap { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-me__sheet { color: #0e2433; background: #ffffff; box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13), 0 -20px 40px -20px rgb(14 36 51 / 0.18); }
html[data-app-theme="light"] .ds-me__grab { background: rgb(14 36 51 / 0.35); }
html[data-app-theme="light"] .ds-me__who small { color: #5b6e7c; }
html[data-app-theme="light"] .ds-me__seg { background: #ffffff; }
html[data-app-theme="light"] .ds-me__seg button { border: 0; color: #0e2433; background: transparent; }
html[data-app-theme="light"] .ds-me__seg button.is-on { color: #0a1219; background: #f6be00; }
html[data-app-theme="light"] .ds-me__note { color: #5b6e7c; }
html[data-app-theme="light"] .ds-me__list { box-shadow: inset 0 0 0 1px rgb(14 36 51 / 0.13); }
html[data-app-theme="light"] .ds-me__list button { border: 0; border-top: 1px solid rgb(14 36 51 / 0.11); color: #0e2433; background: transparent; }
html[data-app-theme="light"] .ds-me__list > button:first-child { border-top: 0; }
html[data-app-theme="light"] .ds-me__list button i { color: #5b6e7c; }
html[data-app-theme="light"] .ds-sa__scan { --sa-text: #eef3f6; --sa-muted: #7f93a1; --sa-line: rgb(255 255 255 / 0.07); --sa-glass: rgb(255 255 255 / 0.045); --sa-ok: #34c38f; --sa-bad: #ff6b5e; --sa-wet: #5aa8ff; --sa-warn: #f0a93b; color: #eef3f6; }
html[data-app-theme="light"] .ds-sa__scan .ds-sa__sheet { --sa-text: #0e2433; --sa-muted: #5b6e7c; --sa-line: rgb(14 36 51 / 0.12); --sa-glass: #ffffff; --sa-ok: #17a673; --sa-bad: #c8372b; --sa-wet: #2f6fb0; --sa-warn: #b26b00; color: #0e2433; }
DISPATCH_FILE_END_15

# ---------------------------------------------------------------- resources/views/filament/trips/new-trip.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/new-trip.blade.php' <<'DISPATCH_FILE_END_16'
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
                            <b>└ 🛣️ Aling ruta? <em>opsyonal</em></b>
                            <span class="ds-nt__chips">
                                <button type="button" wire:click="pickRoute" @class(['ds-nt__chip', 'is-on' => ! $route])><i style="background: #cbd5e1"></i>Walang ruta</button>
                                @foreach ($routes as $r)
                                    <button type="button" wire:click="pickRoute({{ $r->id }})" @class(['ds-nt__chip', 'is-on' => $route === $r->id, 'is-offday' => ! $routeDay($r)])><i style="background: {{ $r->color }}"></i>{{ $r->name }} <small>{{ $routeWaiting[$r->id] ?? 0 }}</small></button>
                                @endforeach
                            </span>
                            <small class="ds-te__hint">@if ($selRoute)✓ {{ $selRoute->truck_id ? 'Napili ang default na truck ng '.$selRoute->name.' (⭐).' : 'Walang default na truck ang '.$selRoute->name.'.' }} Sa susunod na page (Assign invoices), box lang ng {{ $selRoute->name }} ang lalabas.@else Walang ruta: lahat ng box ang lalabas sa Assign invoices, gaya ng dati.@endif</small>
                            @if ($selRoute && ! $routeDay($selRoute))<small class="ds-nt__offday">⚠️ Hindi araw ng ruta ngayon ({{ $routeDays($selRoute) }}); puwede pa rin.</small>@endif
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
                            @if ($selRoute && (int) $selRoute->truck_id === (int) $t['id'])<small class="ds-nt__def">⭐ Default ng ruta {{ $selRoute->name }}</small>@endif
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
            ] + ($routesOn && $go === 'direct' ? ['🛣️ Ruta' => $selRoute?->name ?? 'Walang ruta'] : []) + [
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
DISPATCH_FILE_END_16

# ---------------------------------------------------------------- resources/views/filament/warehouse/routes.blade.php
mkdir -p 'resources/views/filament/warehouse'
cat > 'resources/views/filament/warehouse/routes.blade.php' <<'DISPATCH_FILE_END_17'
<x-filament-panels::page>
<div class="ds-rt">
    <span class="ds-rt__pill">🏭 {{ $whName }} · direct, walang hub · Warehouse panel lang ang may ruta</span>
    <div class="ds-rt__grid">
        {{-- left: the routes --}}
        <section class="ds-cb__card ds-rt__list">
            <span class="ds-rt__head"><b>Mga ruta</b><small>{{ $routes->count() }} ruta · {{ array_sum($waiting) }} box na naghihintay</small>
                <button type="button" wire:click="newRoute" class="ds-rt__add">+ Bagong ruta</button></span>
            @forelse ($routes as $r)
                <button type="button" wire:click="pick({{ $r->id }})" @class(['ds-rt__route', 'is-on' => $sel === $r->id])>
                    <i style="background: {{ $r->color }}"></i>
                    <span class="ds-rt__rname"><b>{{ $r->name }}</b><small>{{ $r->places->map(fn ($p) => $p->city ?: 'Buong '.$p->province)->take(6)->join(', ') ?: 'Wala pang lungsod' }}{{ $r->places->count() > 6 ? ' +'.($r->places->count() - 6) : '' }}</small></span>
                    <span class="ds-rt__rnum"><b>{{ $waiting[$r->id] ?? 0 }} box</b><small>{{ $daysText($r) }}</small></span>
                </button>
            @empty
                <span class="ds-rt__empty">Wala pang ruta. Gumawa ng una sa kanan: pangalan (hal. MM-South), araw, truck, tapos pindutin ang mga lungsod.</span>
            @endforelse
            @if ($lone->isNotEmpty())
                <div class="ds-rt__lone">
                    <b>⚠️ {{ $lone->count() }} lungsod na may box pero walang ruta</b>
                    @foreach ($lone as $l)
                        <span><em>{{ $l['city'] ?: 'Buong '.$l['province'] }}, {{ $l['province'] }} · {{ $l['n'] }} box</em>
                            @if ($selRoute)<button type="button" wire:click="addLone(@js($l['province']), @js($l['city']))">Idagdag sa {{ $selRoute->name }}</button>@endif</span>
                    @endforeach
                    <small>Lalabas pa rin sa Plan trips at Assign invoices ang box na walang ruta (“Walang ruta”), kaya walang box na maiiwan.</small>
                </div>
            @endif
        </section>

        {{-- right: the selected route --}}
        <section class="ds-cb__card ds-rt__edit">
            <span class="ds-rt__head"><i class="ds-rt__dot" style="background: {{ $color }}"></i><b>{{ $isNew ? 'Bagong ruta' : $name }}</b>
                @if ($selRoute)<small>{{ $waiting[$selRoute->id] ?? 0 }} box na naghihintay · {{ $selRoute->places->count() }} lugar</small>@endif</span>
            <div class="ds-rt__form">
                <label><b>Pangalan</b><input type="text" wire:model="name" class="ds-te__input" placeholder="MM-South" maxlength="60">@error('name')<small class="ds-nt__err">{{ $message }}</small>@enderror</label>
                <span><b>Araw ng biyahe</b><span class="ds-nt__chips">@foreach ($dayNames as $k => $d)<button type="button" wire:click="toggleDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => in_array($k, $days, true)])>{{ $d }}</button>@endforeach</span><small class="ds-te__hint">Walang napili = araw-araw.</small></span>
                <label><b>Default na truck</b><select wire:model="truckId" class="ds-te__input"><option value="">— wala —</option>@foreach ($trucks as $t)<option value="{{ $t->id }}">{{ $t->plate_no }}{{ $t->category ? ' · '.$t->category : '' }}</option>@endforeach</select><small class="ds-te__hint">Kusang pipiliin sa New trip by hand; ang crew ng truck ang driver.</small></label>
                <span><b>Kulay</b><span class="ds-rt__colors">@foreach ($colors as $c)<button type="button" wire:click="pickColor('{{ $c }}')" @class(['is-on' => $color === $c]) style="background: {{ $c }}" title="{{ $c }}"></button>@endforeach</span></span>
            </div>
            <span class="ds-rt__save"><button type="button" wire:click="save" class="ds-nt__go">{{ $isNew ? 'Gawin ang ruta' : 'I-save ang ruta' }}</button>
                @if ($selRoute)<button type="button" wire:click="remove" wire:confirm="Alisin ang ruta {{ $selRoute->name }}? Hindi gagalaw ang mga trip na nagawa na." class="ds-rt__del">Alisin ang ruta</button>@endif</span>

            <div @class(['ds-rt__places', 'is-locked' => ! $selRoute])>
                <b>Mga lugar ng ruta</b>
                @if (! $selRoute)<small class="ds-te__hint">Gawin muna ang ruta, saka pumili ng mga lungsod.</small>@endif
                <span class="ds-nt__chips">
                    @foreach ($places as $pk => $p)
                        <button type="button" wire:click="pickProv(@js($pk))" @class(['ds-nt__chip', 'is-on' => $prov === $pk])>{{ $p['province'] }} <small>{{ $p['n'] }}</small></button>
                    @endforeach
                </span>
                @if ($prov && isset($places[$prov]))
                    @php($pp = $places[$prov])
                    <span class="ds-rt__whole">
                        <button type="button" wire:click="toggleProvince(@js($pp['province']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $pp['route'] === $selRoute->id, 'is-other' => $pp['route'] && (! $selRoute || $pp['route'] !== $selRoute->id)])>
                            <em>{{ $selRoute && $pp['route'] === $selRoute->id ? '✓' : ($pp['route'] ? '●' : '+') }}</em>Buong {{ $pp['province'] }}
                            @if ($pp['route'] && isset($byId[$pp['route']]))<small style="color: {{ $byId[$pp['route']]->color }}">{{ $byId[$pp['route']]->name }}</small>@endif</button>
                        <small class="ds-te__hint">Lahat ng lungsod ng probinsya, maliban sa nasa ibang ruta.</small>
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
                    <small class="ds-te__hint">✓ nasa rutang ito · ● nasa ibang ruta (pindutin para ilipat dito) · + wala pang ruta. Isang ruta lang bawat lungsod.</small>
                @elseif (empty($places))
                    <small class="ds-te__hint">Walang box na naghihintay sa bodegang ito ngayon.</small>
                @endif
                @if ($selRoute)
                    <span class="ds-rt__type"><input type="text" wire:model="newProv" class="ds-te__input" placeholder="Probinsya (hal. Cavite)"><input type="text" wire:model="newCity" class="ds-te__input" placeholder="Lungsod (blangko = buong probinsya)"><button type="button" wire:click="addPlace" class="ds-nt__chip">+ Idagdag</button></span>
                    @error('newProv')<small class="ds-nt__err">{{ $message }}</small>@enderror
                @endif
            </div>
        </section>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_17

# ---------------------------------------------------------------- resources/views/filament/widgets/routes-today.blade.php
mkdir -p 'resources/views/filament/widgets'
cat > 'resources/views/filament/widgets/routes-today.blade.php' <<'DISPATCH_FILE_END_18'
<x-filament-widgets::widget>
<section class="ds-cb__card ds-rd">
    <span class="ds-rd__head"><b>🛣️ Ngayong araw ayon sa ruta</b><small>{{ now()->format('D, M j') }} · pindutin ang ruta para makita lang ang mga trip nito</small><a href="{{ $routesUrl }}">Mga ruta ›</a></span>
    <div class="ds-rd__grid">
        @foreach ($cards as $c)
            <button type="button" wire:click="pick({{ $c['id'] }})" @class(['ds-rd__card', 'is-off' => ! $c['day']])>
                <span class="ds-rd__name"><i style="background: {{ $c['color'] }}"></i><b>{{ $c['name'] }}</b></span>
                <small>{{ $c['day'] || $c['trips'] ? $c['trips'].' trip · '.$c['boxes'].' box' : 'Walang biyahe ngayon' }}</small>
                <span class="ds-rd__bar"><i style="width: {{ $c['pct'] }}%; background: {{ $c['color'] }}"></i></span>
                @if (! $c['day'] && ! $c['trips'])
                    <small class="ds-rd__muted">{{ $c['days'] }} · {{ $c['wait'] }} box naghihintay</small>
                @elseif ($c['wait'])
                    <small class="ds-rd__warn">⚠️ {{ $c['wait'] }} box wala pang trip</small>
                @else
                    <small class="ds-rd__ok">✓ lahat ng box may trip</small>
                @endif
            </button>
        @endforeach
    </div>
    @if ($none)<small class="ds-rd__muted">{{ $none }} box na walang ruta · <a href="{{ $routesUrl }}">lagyan ng ruta ›</a></small>@endif
</section>
</x-filament-widgets::widget>
DISPATCH_FILE_END_18

# ---------------------------------------------------------------- tests/Feature/RoutesPart55Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RoutesPart55Test.php' <<'DISPATCH_FILE_END_19'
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
        ->and(Routes::daysText($this->south->fresh()))->toBe('Lun · Miy · Biy');
});

it('lets the warehouse make, fill and remove a route on the Mga ruta page', function () {
    Livewire::test(RoutesPage::class)->assertSee('Mga ruta')->assertSee('MM-South')->assertSee('Cavite')
        ->assertSee('lungsod na may box pero walang ruta')->assertSee('Lipa')
        ->call('newRoute')->set('name', 'Batangas')->call('toggleDay', 'tue')->call('save')->assertHasNoErrors()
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
    $page = Livewire::test(CreateDeliverylog::class)->assertSee('Aling ruta?')->assertSee('MM-South')->assertSee('Walang ruta');
    if ($other) {
        $page->call('pickTruck', $other->id);
    }
    $page->call('pickRoute', $this->south->id)->assertSet('truck', $this->truck->id)->assertSee('Default ng ruta MM-South')
        ->assertSee('🛣️ Ruta')->call('createTrip', true)->assertHasNoErrors()->assertRedirectContains('ownerRecord=');
    $trip = Deliverylog::latest('id')->firstOrFail();
    expect((int) $trip->route_id)->toBe($this->south->id)->and((int) $trip->truck_id)->toBe($this->truck->id);

    // To a partner hub: no route
    $hub = User::where('email', 'company@example.com')->value('logistichub_id');
    Livewire::test(CreateDeliverylog::class)->call('pickRoute', $this->south->id)->call('pickGo', 'hub')->call('pickHub', $hub)
        ->assertDontSee('Aling ruta?')->call('createTrip', false)->assertHasNoErrors();
    expect(Deliverylog::latest('id')->value('route_id'))->toBeNull();
});

it('has no routes on the Admin New trip page', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $admin->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(App\Filament\Resources\Deliverylogs\Pages\CreateDeliverylog::class)->assertDontSee('Aling ruta?')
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

    Livewire::test(RoutesToday::class)->assertSee('Ngayong araw ayon sa ruta')->assertSee('MM-South')->assertSee('box wala pang trip')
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
DISPATCH_FILE_END_19

echo "▶ Updating the database (keeps your data)"
php artisan migrate --force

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
