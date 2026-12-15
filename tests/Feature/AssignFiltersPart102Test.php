<?php

use App\Filament\Warehouse\Pages\Hubroute;
use App\Filament\Warehouse\Pages\Routeinvoice;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Support\Hubs\HubAreas;
use App\Support\Trips\AssignFilters;
use App\Support\Warehouses\Coverage;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 102 (board 138b): Assign boxes opens filtered by Hub areas (🏠) or Warehouse coverage (🏭). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true, 'wh_is_assigned' => true]);
    $base = Invoice::firstOrFail();
    $this->box = function (string $prov, string $city, string $no) use ($base) {
        $i = $base->replicate();
        $i->forceFill(['invoice' => $no, 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true, 'is_assigned' => false,
            'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'set_key' => null])->save();

        return $i->fresh();
    };
    $this->ben = ($this->box)('Benguet', 'La Trinidad', 'H-1001');
    $this->tar = ($this->box)('Tarlac', 'Tarlac City', 'H-1002');
    $this->mm = ($this->box)('Metro Manila', 'Makati', 'H-1003');
});

it('opens Assign for a trip to a hub with only the boxes of its areas', function () {
    $hub = Logistichub::where('is_company', true)->firstOrFail();
    $hub->forceFill(['is_active' => true])->saveQuietly();
    HubAreas::add($hub->id, 'Benguet', null, null, $this->user);
    $trip = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $hub->id, 'user_id' => $this->user->id, 'made_by' => 'manual']);

    expect(AssignFilters::hubOfTrip($trip))->toBe($hub->id)
        ->and(AssignFilters::hubIds($this->wh->id, $hub->id))->toBe([$this->ben->id]);

    Livewire::withQueryParams(['ownerRecord' => $trip->id])->test(Hubroute::class)
        ->assertSee('of its areas waiting')
        ->assertCanSeeTableRecords([$this->ben])->assertCanNotSeeTableRecords([$this->mm])
        ->removeTableFilter('hubarea')->assertCanSeeTableRecords([$this->mm]);
    Livewire::withQueryParams([]);
});

it('has no hub filter on a direct trip', function () {
    $trip = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual']);
    expect(AssignFilters::hubOfTrip($trip))->toBeNull();
});

it('opens Assign for a transfer with only the boxes of the receiving warehouse coverage', function () {
    if (! Coverage::ready()) {
        $this->markTestSkipped('no coverage table');
    }
    $w2 = $this->wh->replicate();
    $w2->forceFill(['name' => 'Warehouse 2 Tarlac'] + (\Illuminate\Support\Facades\Schema::hasColumn('warehouses', 'is_default') ? ['is_default' => false] : []))->save();
    Coverage::add($w2->id, 'Tarlac', null, $this->user, true);
    Coverage::forget();
    $wt = Whdeliverylog::create(['truck_id' => \App\Models\Truck::value('id'), 'warehouse_id' => $w2->id, 'user_whid' => $this->wh->id,
        'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $this->user->id]);

    expect(AssignFilters::coverageIds($this->wh->id, $w2->id))->toBe([$this->tar->id]);
    Livewire::withQueryParams(['ownerRecord' => $wt->id])->test(Routeinvoice::class)
        ->assertSee('here belong to it')
        ->assertCanSeeTableRecords([$this->tar])->assertCanNotSeeTableRecords([$this->mm]);
    Livewire::withQueryParams([]);
});
