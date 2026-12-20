<?php

use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Trips\TripDelete;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

uses(RefreshDatabase::class);

/** Part 119 (speed): "a status was sent for this trip" reads the indexed trip_no; the empty-trip check is worked out once. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $full = Deliverylog::firstOrFail();
    $this->empty = Deliverylog::create(['truck_id' => $full->truck_id, 'logistichub_id' => $full->logistichub_id, 'assigned_to' => $full->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
});

it('has the trip_no column and finds a sent status by trip number (text or number in the payload)', function () {
    expect(Schema::hasColumn('connector_events', 'trip_no'))->toBeTrue()
        ->and(TripDelete::blocker($this->empty))->toBeNull();

    $no = (string) $this->empty->trip_number;
    DB::table('connector_events')->insert(['uid' => 'speed-119', 'connector_link_id' => 1, 'invoice' => 'X1', 'code' => 'intransit',
        'payload' => json_encode(['trip' => $no, 'code' => 'intransit']), 'state' => 'sent', 'happened_at' => now(), 'created_at' => now(), 'updated_at' => now()]);

    expect(DB::table('connector_events')->where('trip_no', $no)->exists())->toBeTrue()
        ->and(TripDelete::statusSent($no))->toBeTrue()
        ->and(TripDelete::statusSent('NO-SUCH-TRIP'))->toBeFalse();

    // the row was written without the model: forget the remembered answer (a status sent through the app does this by itself)
    TripDelete::forget();
    expect(TripDelete::blocker($this->empty->fresh()))->toBe('A status was sent')
        ->and(TripDelete::delete($this->empty->fresh(), $this->admin))->toBeFalse();
});

it('forgets the remembered answer when a box joins the trip', function () {
    expect(TripDelete::blocker($this->empty))->toBeNull();
    $box = \App\Models\Tripinvoice::firstOrFail()->replicate();
    $box->forceFill(['deliverylog_id' => $this->empty->id])->save();
    expect(TripDelete::blocker($this->empty))->toStartWith('Has ');
});
