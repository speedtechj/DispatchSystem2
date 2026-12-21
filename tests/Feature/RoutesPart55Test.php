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

/** Part 106 → 119g: Remove route asks in its own window (no wire:confirm, no in-page ask). */
it('asks before removing a route', function () {
    $id = Routes::of($this->wh->id)->first()->id;
    Livewire::test(RoutesPage::class)->call('pick', $id)->assertSee('Remove route')->assertDontSee('wire:confirm', false)
        ->mountAction('removeRoute')->assertActionMounted('removeRoute');
});

it('removes a route with the Remove route button and its window (Part 119g)', function () {
    $first = Routes::of($this->wh->id)->first();
    Livewire::test(RoutesPage::class)->call('pick', $first->id)
        ->assertActionVisible('removeRoute')
        ->callAction('removeRoute')
        ->assertHasNoActionErrors();
    Routes::forget();
    expect(Routes::of($this->wh->id)->pluck('id')->all())->not->toContain($first->id);
});
