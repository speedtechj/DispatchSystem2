<?php

use App\Filament\Resources\Deliverylogs\Pages\ListDeliverylogs;
use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Shipping\Shipments;
use App\Support\TripFlow;
use App\Support\Trips\ScanTrips;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->new = Deliverylog::firstOrFail();
    $this->old = $this->new->replicate()->fill(['trip_number' => 'OLD0001']);
    $this->old->save();
    $this->old->forceFill(['created_at' => now()->subDays(30)])->saveQuietly();
    $this->cut = now()->subDays(10)->toDateString();
});

it('keeps the scan stations only when nothing was chosen (as before)', function () {
    ScanTrips::save($this->cut, array_keys(ScanTrips::GROUPS)); // the Scan app page
    expect(ScanTrips::on('delivery'))->toBeTrue()->and(ScanTrips::on('trips'))->toBeFalse();
});

it('saves all the places from Dev, and the Scan app page keeps the office ones', function () {
    $all = array_keys(ScanTrips::allGroups());
    ScanTrips::save($this->cut, ['delivery', 'trips', 'wh_trips', 'sea'], $all);
    expect(ScanTrips::groups())->toEqualCanonicalizing(['delivery', 'trips', 'wh_trips', 'sea']);

    ScanTrips::save($this->cut, ['delivery', 'return']); // Scan app page: scan groups only
    expect(ScanTrips::groups())->toEqualCanonicalizing(['delivery', 'return', 'trips', 'wh_trips', 'sea']);

    ScanTrips::save(null, [], $all);
    expect(ScanTrips::on('trips'))->toBeFalse(); // blank = show all
});

it('hides old trips in the Trips list, with Show them anyway', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->old->forceFill(['logistichub_id' => $this->new->logistichub_id])->saveQuietly();

    Livewire::test(ListDeliverylogs::class)->set('activeTab', null)->assertCanSeeTableRecords([$this->old]);

    ScanTrips::save($this->cut, ['trips'], array_keys(ScanTrips::allGroups()));
    Livewire::test(ListDeliverylogs::class)->set('activeTab', null)
        ->assertCanNotSeeTableRecords([$this->old])->assertSee('Show them anyway')
        ->set('showOld', true)->assertCanSeeTableRecords([$this->old]);
});

it('hides old trips from Sea shipments and the Driver app when chosen', function () {
    ScanTrips::save($this->cut, ['sea', 'driver'], array_keys(ScanTrips::allGroups()));
    expect(Shipments::tripsFor(null, true)->pluck('id'))->not->toContain($this->old->id);

    $driver = User::where('email', 'driver@example.com')->firstOrFail();
    Deliverylog::query()->update(['is_active' => false]);
    $this->old->forceFill(['is_active' => true])->saveQuietly();
    expect(TripFlow::tripFor($driver)?->id)->not->toBe($this->old->id);

    expect(ScanTrips::stillOpen($this->cut)['n'])->toBeInt();
});
