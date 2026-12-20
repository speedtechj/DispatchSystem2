<?php

use App\Models\Activity\ActivityLog;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 115 (board 147): Activity writes down what changed, with from → to. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Activity::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->trip = Deliverylog::firstOrFail();
});

it('writes trip and truck changes with from and to, and skips fields it does not watch', function () {
    $before = ActivityLog::count();
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    $line = ActivityLog::latest('id')->first();
    expect($line->kind)->toBe('trip')->and($line->trip_id)->toBe($this->trip->id)
        ->and($line->changes[0]['field'])->toBe('Locked')->and($line->user_name)->toBe($this->admin->full_name);

    $truck = Truck::firstOrFail();
    $cap = (int) $truck->capacity + 7;
    $truck->update(['capacity' => $cap]);
    $line = ActivityLog::where('subject_type', 'truck')->where('subject_id', $truck->id)->latest('id')->first();
    expect($line?->whatChanged())->toContain('Capacity')->toContain((string) $cap);

    $n = ActivityLog::count();
    $this->trip->touch();
    expect(ActivityLog::count())->toBe($n)->and($n)->toBeGreaterThan($before);
});

it('marks what the office did for another hub', function () {
    $other = Logistichub::where('id', '!=', $this->admin->logistichub_id)->value('id');
    if (! $other) {
        $h = Logistichub::findOrFail($this->admin->logistichub_id)->replicate();
        $h->save();
        $other = $h->id;
    }
    $this->trip->forceFill(['logistichub_id' => $other])->saveQuietly();
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    expect(ActivityLog::latest('id')->first()->who())->toContain('(office)');
});

it('writes the crew change and shows the Activity page and the trip history', function () {
    if (TripFlow::ready()) {
        $driver = User::where('email', 'driver@example.com')->firstOrFail();
        TripFlow::setCrew($this->trip, [$driver->id]);
        TripFlow::setCrew($this->trip, []);
        expect(ActivityLog::where('kind', 'crew')->where('trip_id', $this->trip->id)->count())->toBeGreaterThanOrEqual(1);
    }
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    Livewire::test(\App\Filament\Pages\ActivityLogs::class)->assertOk()->assertSee('Trip '.$this->trip->trip_number);
});
