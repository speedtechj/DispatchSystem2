<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\GoingTo;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill(['assigned_to' => $this->trip->logistichub_id])->save(); // Direct
    $this->partner = Logistichub::where('id', '!=', $this->trip->logistichub_id)->firstOrFail();
});

it('asks first, needs a reason, then moves all boxes and writes it down', function () {
    $n = Tripinvoice::where('deliverylog_id', $this->trip->id)->count();

    $page = Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->partner->id])
        ->call('save')
        ->assertActionMounted('confirmGoingTo');
    expect((int) $this->trip->fresh()->assigned_to)->toBe((int) $this->trip->logistichub_id); // not saved yet

    $page->setActionData(['why' => ''])->callMountedAction()->assertHasActionErrors(['why' => 'required']);
    $page->setActionData(['why' => 'Tarlac hub will deliver these'])->callMountedAction();

    $trip = $this->trip->fresh();
    expect((int) $trip->assigned_to)->toBe($this->partner->id)
        ->and(Tripinvoice::where('deliverylog_id', $trip->id)->where('logistichub_id', $this->partner->id)->count())->toBe($n);

    $row = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->sole();
    expect($row->from)->toContain('· Direct')->and($row->to)->toBe($this->partner->hub_name)
        ->and($row->why)->toBe('Tarlac hub will deliver these')->and((int) $row->boxes)->toBeGreaterThan(0);
    expect(BoxEvent::where('title', 'like', 'Moved to '.$this->partner->hub_name.'%')->count())->toBe((int) $row->boxes);
    expect(GoingTo::history($trip)->first()['title'])->toContain('→ '.$this->partner->hub_name);
});

it('saves other changes without asking', function () {
    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['trip_day' => 3])->call('save')
        ->assertActionNotMounted('confirmGoingTo');
    expect((int) $this->trip->fresh()->trip_day)->toBe(3)
        ->and(DB::table('trip_changes')->count())->toBe(0);
});

it('works back from a partner hub to Direct too', function () {
    $this->trip->forceFill(['assigned_to' => $this->partner->id])->save();
    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->trip->logistichub_id])->call('save')
        ->assertActionMounted('confirmGoingTo')
        ->setActionData(['why' => 'Our own truck delivers'])->callMountedAction();
    expect(DB::table('trip_changes')->value('to'))->toContain('· Direct');
});

// Part 91b: the route of a Direct trip
it('asks for the route when the trip becomes Direct, and clears it for a partner hub', function () {
    if (! \App\Support\Warehouses\Routes::tripColumn()) {
        $this->markTestSkipped('No routes in this database.');
    }
    $admin = auth()->user();
    $wh = \App\Models\Warehouse::query()->value('id');
    $admin->forceFill(['warehouse_id' => $wh])->save();
    $route = \App\Models\Warehouses\WarehouseRoute::create(['warehouse_id' => $wh, 'name' => 'Laguna', 'is_active' => true]);
    $this->trip->forceFill(['assigned_to' => $this->partner->id, 'route_id' => null])->save();

    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->trip->logistichub_id])->call('save')
        ->assertActionMounted('confirmGoingTo')
        ->setActionData(['route' => $route->id, 'why' => 'Our truck delivers'])->callMountedAction();
    expect((int) $this->trip->fresh()->route_id)->toBe($route->id)
        ->and(DB::table('trip_changes')->latest('id')->value('to'))->toContain('route Laguna');

    Livewire::test(EditDeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->fillForm(['assigned_to' => $this->partner->id])->call('save')
        ->setActionData(['why' => 'Cebu hub delivers'])->callMountedAction();
    expect($this->trip->fresh()->route_id)->toBeNull();
});
