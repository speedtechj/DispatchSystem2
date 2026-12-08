<?php

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Inventory\FloorReasons;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
});

it('puts the boxes never scanned at Load back on the floor when a trip is closed', function () {
    $trip = Deliverylog::find(Tripinvoice::where('invoice', 'INV00004')->value('deliverylog_id'));
    $before = TripFlow::notLoaded($trip)->count();
    expect($before)->toBeGreaterThan(0);

    $off = TripFlow::unloadUnscanned($trip);
    expect($off)->toBe($before)
        ->and(TripFlow::notLoaded($trip)->count())->toBe(0)
        ->and(Invoice::where('invoice', 'INV00004')->value('is_assigned'))->toBeFalsy();

    // so after the trip is over they are not “Trip over, not loaded”
    $trip->forceFill(['delivery_date' => today()->subDays(3)])->saveQuietly();
    FloorReasons::flush();
    expect(FloorReasons::classify(null)[Invoice::where('invoice', 'INV00004')->value('id')] ?? null)->not->toBe('trip');
});

it('reminds the office in the morning about boxes not seen in 30+ days', function () {
    DB::table('invoices')->where('invoice', 'INV00008')->update(['updated_at' => now()->subDays(40), 'verified_at' => now()->subDays(40)]);
    $this->artisan('floor:remind')->expectsOutputToContain('Told')->assertSuccessful();
    expect(json_encode($this->admin->notifications()->latest()->first()?->data))->toContain('no scan in 30+ days');
});
