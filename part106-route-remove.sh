#!/usr/bin/env bash
#
# Dispatch System — Part 106: Remove route asks in the page
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part106-route-remove.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

# ---------------------------------------------------------------- resources/views/filament/warehouse/routes.blade.php
mkdir -p 'resources/views/filament/warehouse'
cat > 'resources/views/filament/warehouse/routes.blade.php' <<'DISPATCH_FILE_END_0'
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
                {{-- Part 106: ask inside the page (wire:confirm did nothing here) --}}
                @if ($selRoute)<span x-data="{ ask: false }" wire:key="rt-del-{{ $selRoute->id }}" style="display: inline-flex; gap: .5rem; align-items: center; flex-wrap: wrap">
                    <button type="button" x-show="! ask" x-on:click="ask = true" class="ds-rt__del">Remove route</button>
                    <span x-show="ask" x-cloak style="display: inline-flex; gap: .5rem; align-items: center; flex-wrap: wrap; padding: .5rem .75rem; border-radius: .75rem; background: #fdecea">
                        <b style="color: #8a1f14">Remove {{ $selRoute->name }}? Trips already made keep it.</b>
                        <button type="button" x-on:click="ask = false" style="padding: .4rem .8rem; border-radius: .6rem; background: #fff; font-weight: 700">Cancel</button>
                        <button type="button" wire:click="remove" x-on:click="ask = false" wire:loading.attr="disabled" style="padding: .4rem .8rem; border-radius: .6rem; background: #c0392b; color: #fff; font-weight: 800">Yes, remove</button>
                    </span>
                </span>@endif</span>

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
                                <em>{{ $selRoute && $own === $selRoute->id ? '✓' : ($own ? '●' : '+') }}</em>{{ $c['city'] }} <small>{{ $c['n'] }}</small>@if ($h = $hubOf($pp['province'], $c['city']))<i class="ds-rt__hub" title="Also covered by {{ $h }} (Hub areas). Sort to trips: Direct or Hub.">⇢ {{ $h }}</i>@endif
                                @if ($own && isset($byId[$own]) && (! $selRoute || $own !== $selRoute->id))<small style="color: {{ $byId[$own]->color }}">{{ $byId[$own]->name }}</small>@endif
                            </button>
                        @endforeach
                    </span>
                    <small class="ds-te__hint">✓ on this route · ● on another route (tap to move it here) · + no route yet · ⇢ a hub also covers it (Sort to trips: Direct or Hub). A city is on one route only.</small>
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/RoutesPart55Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RoutesPart55Test.php' <<'DISPATCH_FILE_END_1'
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

/** Part 106: Remove route asks inside the page (no wire:confirm). */
it('asks before removing a route inside the page', function () {
    $id = Routes::of($this->wh->id)->first()->id;
    Livewire::test(RoutesPage::class)->call('pick', $id)->assertSee('Yes, remove')->assertDontSee('wire:confirm', false);
});
DISPATCH_FILE_END_1

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="RoutesPart55Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
