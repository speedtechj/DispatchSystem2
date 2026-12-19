<?php

use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Trips\TripDelete;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 114 (board 146): only an empty trip can be deleted. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->full = Deliverylog::firstOrFail();
});

it('keeps a trip with boxes and deletes an empty one', function () {
    expect(TripDelete::blocker($this->full))->toStartWith('Has ')
        ->and(TripDelete::delete($this->full, $this->admin))->toBeFalse();

    $empty = Deliverylog::create(['truck_id' => $this->full->truck_id, 'logistichub_id' => $this->full->logistichub_id, 'assigned_to' => $this->full->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    expect(TripDelete::blocker($empty))->toBeNull()
        ->and(TripDelete::delete($empty, $this->admin))->toBeTrue()
        ->and(Deliverylog::find($empty->id))->toBeNull()
        ->and(Deliverylog::find($this->full->id))->not->toBeNull();
});
