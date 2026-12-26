<?php

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Support\Pickups\CustomerPickups;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 150: Customer pickup: a box is "on a trip" only while that trip is open; on a closed (released) trip it is here. */
it('lets the customer pick up a box left on a closed trip, not one on an open trip', function () {
    $this->seed(DemoSeeder::class);
    $row = Tripinvoice::query()->firstOrFail();
    $row->forceFill(['is_delivered' => false])->saveQuietly();
    $box = Invoice::findOrFail($row->invoice_id);
    $box->forceFill(['is_assigned' => true, 'is_delivered' => false, 'is_verified' => true])->saveQuietly();
    $place = ['type' => 'warehouse', 'id' => (int) $box->warehouse_id];

    Deliverylog::whereKey($row->deliverylog_id)->update(['is_active' => true]);
    expect(CustomerPickups::stateOf($box->fresh(), $place))->toBe('trip');

    Deliverylog::whereKey($row->deliverylog_id)->update(['is_active' => false]);
    expect(CustomerPickups::stateOf($box->fresh(), $place))->toBe('here');
});

it('Part 151: Mark for pickup refuses a box on an open trip and says which trip', function () {
    $this->seed(DemoSeeder::class);
    $admin = \App\Models\User::where('email', 'admin@example.com')->firstOrFail();
    $row = Tripinvoice::query()->firstOrFail();
    $row->forceFill(['is_delivered' => false])->saveQuietly();
    $box = Invoice::findOrFail($row->invoice_id);
    $box->forceFill(['is_assigned' => true, 'is_delivered' => false])->saveQuietly();
    $trip = Deliverylog::findOrFail($row->deliverylog_id);
    $trip->forceFill(['is_active' => true])->saveQuietly();

    $n = CustomerPickups::mark(collect([$box->fresh()]), ['type' => 'warehouse', 'id' => (int) $box->warehouse_id], $admin);
    expect($n)->toBe(0)->and(CustomerPickups::$refused)->toBe([(string) $box->invoice => (string) $trip->trip_number]);
});
