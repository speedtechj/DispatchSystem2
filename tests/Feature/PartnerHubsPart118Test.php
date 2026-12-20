<?php

use App\Filament\Pages\PartnerHubs;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Hubs\PartnerHubBoard;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 118 (board 147): Admin › Partner hubs, a separate page to watch and help each partner hub. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Activity::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->partner = Logistichub::where('is_company', true)->firstOrFail();
    $this->main = Logistichub::where('is_company', false)->firstOrFail();
});

it('lists partner hubs only and opens every tab', function () {
    $ids = PartnerHubBoard::hubs()->pluck('id')->all();
    expect($ids)->toContain($this->partner->id)->not->toContain($this->main->id);

    $page = Livewire::test(PartnerHubs::class)->assertOk()->assertSee($this->partner->hub_name)->assertSet('hubId', $this->partner->id);
    foreach (array_keys(PartnerHubs::TABS) as $tab) {
        $page->call('setTab', $tab)->assertOk()->assertSet('tab', $tab);
    }
});

it('creates a trip for the partner hub with the hub number, and marks a favorite', function () {
    $truck = Truck::firstOrFail()->replicate();
    $truck->forceFill(['plate_no' => 'PHB 118', 'registration_no' => 'REG-118', 'logistichub_id' => $this->partner->id, 'is_active' => 1, 'is_assigned' => 0])->save();

    Livewire::test(PartnerHubs::class)->call('pick', $this->partner->id)
        ->callAction('newTrip', data: ['truck_id' => $truck->id, 'departure_date' => today()->toDateString(), 'eta' => today()->addDay()->toDateString(), 'trip_day' => 1])
        ->assertHasNoActionErrors();

    $trip = Deliverylog::where('logistichub_id', $this->partner->id)->latest('id')->firstOrFail();
    expect($trip->trip_number)->toStartWith($this->partner->hub_code)
        ->and((int) $trip->truck_id)->toBe($truck->id)
        ->and((int) $trip->assigned_to)->toBe($this->partner->id);

    $row = PartnerHubBoard::rows(collect([$this->partner]))[$this->partner->id];
    expect(array_sum($row['counts']))->toBeGreaterThanOrEqual(1);

    Livewire::test(PartnerHubs::class)->call('fav', $this->partner->id);
    \App\Models\AppSetting::forgetMemo();
    expect(PartnerHubBoard::favs($this->admin->id))->toContain($this->partner->id);
});
