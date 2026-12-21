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

    /** Part 119g: Remove route as a Filament action (its own window), the same way the other pages ask. */
    public function removeRouteAction(): \Filament\Actions\Action
    {
        return \Filament\Actions\Action::make('removeRoute')
            ->label('Remove route')
            ->link()
            ->color('danger')
            ->requiresConfirmation()
            ->modalHeading(fn () => 'Remove '.(RouteList::of($this->wh())->firstWhere('id', $this->sel)?->name ?? 'this route').'?')
            ->modalDescription('Its places go back to “no route”. Trips already made keep it.')
            ->modalSubmitActionLabel('Yes, remove')
            ->visible(fn () => (bool) $this->sel)
            ->action(fn () => $this->remove());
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

    /** Part 68: the hub that also covers a place (Hub areas), so Sort to trips can go Direct or Hub. */
    protected function hubOf(): \Closure
    {
        $map = \App\Support\Hubs\HubAreas::ready() ? \App\Support\Hubs\HubAreas::map() : [];
        $mine = (int) $this->hub();

        return function (?string $province, ?string $city) use ($map, $mine): ?string {
            $p = \App\Support\Hubs\HubAreas::pKey($province);
            $hub = ($city ? ($map[$p.'|'.\App\Support\Hubs\HubAreas::cKey($city).'|'] ?? null) : null) ?? ($map[$p.'||'] ?? null);

            return $hub && $hub !== $mine ? \App\Support\Hubs\HubAreas::name($hub) : null;
        };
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
            'hubOf' => $this->hubOf(),
        ];
    }
}
