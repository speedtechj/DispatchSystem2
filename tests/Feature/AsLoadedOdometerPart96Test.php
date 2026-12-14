<?php

use App\Filament\Delivery\Pages\Dashboard as DriverDashboard;
use App\Models\Deliverylog;
use App\Models\Maps\TripRoute;
use App\Models\Maps\TripStop;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Maps\AsLoadedStops;
use App\Support\Trips\GoingTo;
use App\Support\Trips\Odometer;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 96 (boards 128 + 128b): stops as loaded, the Driver app follows them, kilometres, odometer. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->boxes = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->take(3)->get();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->whereNotIn('id', $this->boxes->pluck('id'))->delete();

    // plan: stop 1 (box 0), stop 2 (box 1), stop 3 (box 2), with pins in a line
    TripRoute::updateOrCreate(['deliverylog_id' => $this->trip->id], ['locked' => true, 'source' => 'manual', 'boxes_hash' => \App\Support\Maps\TripSorter::hash($this->trip)]);
    foreach ($this->boxes as $i => $b) {
        TripStop::create(['deliverylog_id' => $this->trip->id, 'stop_no' => $i + 1, 'receiver_key' => 'r'.$i, 'name' => 'Stop '.($i + 1),
            'zone' => ['back', 'middle', 'front'][$i], 'boxes' => 1, 'box_ids' => [$b->id], 'lat' => 14.0 + $i * 0.1, 'lng' => 121.0]);
    }
    // loaded: stop 3 first (deep inside), then stop 1, stop 2 last (at the door) — stops 1 and 2 swapped
    foreach ([2 => 30, 0 => 20, 1 => 10] as $i => $ago) {
        $this->boxes[$i]->forceFill(['is_loaded' => true, 'loaded_at' => now()->subMinutes($ago)])->saveQuietly();
    }
});

it('lists the stops as loaded, door first, and counts the stops out of order', function () {
    $stops = AsLoadedStops::stops($this->trip);
    expect($stops->pluck('plan_no')->all())->toBe([2, 1, 3])
        ->and(AsLoadedStops::outOfOrder($this->trip))->toBe(2)
        ->and(AsLoadedStops::loadingDone($this->trip))->toBeTrue();

    $k = AsLoadedStops::summary($this->trip);
    expect($k['planned'])->toBeFloat()->and($k['loaded'])->toBeGreaterThan($k['planned'])->and($k['diff'])->toBeGreaterThan(0);
});

it('makes the Driver app follow the loading order by itself, unless the office picks Planned', function () {
    expect(AsLoadedStops::driverFollows($this->trip))->toBeTrue()
        ->and(AsLoadedStops::forDriver($this->trip)->pluck('stop_no')->all())->toBe([2, 1, 3]);

    AsLoadedStops::setMode($this->trip, 'planned');
    expect(AsLoadedStops::driverFollows($this->trip))->toBeFalse()
        ->and(AsLoadedStops::forDriver($this->trip)->pluck('stop_no')->all())->toBe([1, 2, 3]);

    AsLoadedStops::setMode($this->trip, 'auto');
    $this->boxes[2]->forceFill(['is_loaded' => false])->saveQuietly(); // not done loading yet
    expect(AsLoadedStops::driverFollows($this->trip))->toBeFalse();
});

it('saves the odometer at I take the trip and Back at the hub, and refuses a smaller end', function () {
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->actingAs($this->driver);
    $this->trip->truck?->update(['is_assigned' => true]);
    $this->trip->update(['is_lock' => true]);

    Livewire::test(DriverDashboard::class)->assertSee('Odometer now')->call('takeTrip', '45,210');
    $trip = $this->trip->fresh();
    expect($trip->taken_at)->not->toBeNull()->and($trip->odo_start)->toBe(45210);

    Livewire::test(DriverDashboard::class)->call('backAtHub', '45184');
    expect($this->trip->fresh()->back_at)->toBeNull()->and($this->trip->fresh()->odo_end)->toBeNull(); // smaller: not saved, not back

    Livewire::test(DriverDashboard::class)->call('backAtHub', '45284');
    $trip = $this->trip->fresh();
    expect($trip->odo_end)->toBe(45284)->and(Odometer::driven($trip))->toBe(74);
});

it('lets the driver skip the odometer, and the office fix it (written down)', function () {
    expect(Odometer::problem($this->trip, 'start', 0))->not->toBeNull();
    $this->trip->forceFill(['odo_start' => 45210])->saveQuietly();
    expect(Odometer::problem($this->trip->fresh(), 'end', 48000))->toContain('in one trip');

    Odometer::fix($this->trip->fresh(), 45210, 45284, 'driver typed it wrong', $this->admin);
    $trip = $this->trip->fresh();
    expect(Odometer::driven($trip))->toBe(74)
        ->and(GoingTo::history($trip)->first()['title'])->toContain('Odometer fixed');
});

it('shows the switch, the badges and the follow choice on Stops & loading', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::withQueryParams(['trip' => $this->trip->id])->test(\App\Filament\Pages\TripStops::class)
        ->assertSee('As loaded: ≈')->assertSee('Driver app follows: As loaded')->assertSee('Back to Planned')
        ->set('order', 'loaded')->assertSee('plan: stop 2')
        ->call('setFollow', 'planned')->assertSee('Follow as loaded (automatic)');
    expect(AsLoadedStops::mode($this->trip))->toBe('planned');
});

it('lists trips on the Kilometers page', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    $this->trip->forceFill(['taken_at' => now(), 'odo_start' => 100, 'odo_end' => 160])->saveQuietly();
    Livewire::test(\App\Filament\Pages\KilometersReport::class)->assertSee($this->trip->trip_number)->assertSee('60 km');
});
