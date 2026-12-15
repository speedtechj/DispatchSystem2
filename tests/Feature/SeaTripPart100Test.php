<?php

use App\Filament\Shared\Trips\TripActions;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Shipping\Shipments;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 100 (board 136): Truck to port only after the trip is taken; Mark as left; Back from the port closes the trip. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->cebu = Logistichub::where('is_company', true)->firstOrFail();
    $this->cebu->forceFill(['by_sea' => true, 'port' => 'Port of Cebu', 'is_active' => true])->save();
    $this->trip = Deliverylog::create(['truck_id' => Truck::value('id'), 'logistichub_id' => $this->admin->logistichub_id, 'assigned_to' => $this->cebu->id,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $this->s = Shipments::create($this->trip);
    $this->s->update(['status' => 'sealed', 'seal_no' => '52969']);
});

it('keeps Truck to port until the trip is taken', function () {
    expect(Shipments::notTaken($this->s->fresh())->pluck('id')->all())->toBe([$this->trip->id])
        ->and(Shipments::blockers($this->s->fresh(), 'to_port'))->toContain('The driver has not taken trip '.$this->trip->trip_number.'. Ask the leadman to press I take the trip, or Mark as left.')
        ->and(Shipments::move($this->s->fresh(), 'to_port'))->toBeFalse();

    TripFlow::take($this->trip->fresh(), $this->admin);
    expect(Shipments::notTaken($this->s->fresh()))->toBeEmpty()
        ->and(Shipments::move($this->s->fresh(), 'to_port'))->toBeTrue();
});

it('lets the office mark the trip as left from the sea shipment page', function () {
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    Livewire::test(\App\Filament\Pages\SeaShipment::class, ['shipmentId' => $this->s->id])
        ->assertSee('Trip '.$this->trip->trip_number.' not taken yet')
        ->callAction('markLeft', data: ['at' => now()->subMinutes(20)->format('Y-m-d H:i'), 'why' => 'Rental truck, no app'], arguments: ['trip' => $this->trip->id])
        ->assertHasNoActionErrors();
    expect($this->trip->fresh()->taken_at)->not->toBeNull()
        ->and(TripFlow::stage($this->trip->fresh()))->toBe('road');
});

it('shows Mark as left on the trip page only while ready and not taken', function () {
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(TripActions::markLeft()->record($this->trip->fresh())->isVisible())->toBeTrue();
    TripFlow::take($this->trip->fresh(), $this->admin);
    expect(TripActions::markLeft()->record($this->trip->fresh())->isVisible())->toBeFalse();
});

it('closes a sea trip and frees the truck when the driver is back from the port', function () {
    TripFlow::take($this->trip->fresh(), $this->admin);
    expect(Shipments::backFromPort($this->trip->fresh())?->id)->toBe($this->s->id);

    TripFlow::back($this->trip->fresh());
    if (Shipments::backFromPort($this->trip) && $this->trip->fresh()->is_active) {
        TripFlow::release($this->trip->fresh(), 'done', auto: true); // what the driver app does
    }
    expect((bool) $this->trip->fresh()->is_active)->toBeFalse();
    // the shipment is not touched: the hub still receives it
    expect($this->s->fresh()->status)->toBe('sealed');
});
