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

    /** Part 127 (board 158): show the hubs that have no section at this warehouse too. */
    public bool $allHubs = false;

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
            // Part 127: the hub of this warehouse with the most boxes first
            $this->hub = $this->hubBoard()->keys()->first() ?? $this->hubs()->first()?->id;
        }
    }

    public function toggleAllHubs(): void
    {
        $this->allHubs = ! $this->allHubs;
    }

    /** Part 127 (board 158): this warehouse's hubs (a section goes to them) with the boxes waiting, most first. */
    protected function hubBoard()
    {
        return \App\Support\Hubs\HubBoxes::forWarehouse(Auth::user()?->warehouse_id)
            ->reject(fn ($r, $id) => (int) $id === (int) Auth::user()?->logistichub_id || ! $r['hub']->is_active);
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
            'hubBoard' => $hubBoard = (static::$atHub ? collect() : $this->hubBoard()), // Part 127
            'otherHubs' => $hubs->reject(fn ($h) => $hubBoard->has($h->id))->values(),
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
