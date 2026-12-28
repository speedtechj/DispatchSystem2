<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Connectors\Recorder;
use Illuminate\Support\Facades\Artisan;
use App\Support\Shipping\Islands;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 157: loaded, then the trip became a sea trip and nobody takes it: the waiting In transit is cancelled. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    $this->hub = Logistichub::findOrFail($this->trip->logistichub_id)->replicate();
    $this->hub->fill(['hub_name' => 'Cebu Partner', 'hub_code' => 'CEP', 'is_company' => true])->save();
    $this->trip->forceFill(['assigned_to' => $this->hub->id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();
});


it('cancels the waiting In transit when the trip turns into a sea shipment', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no by_sea column');
    }
    $this->hub->forceFill(['by_sea' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    $e = ConnectorEvent::where('code', 'ds.partner_out')->sole();
    expect($e->state)->toBe('trip');

    expect(Recorder::seaTripWaiting($this->trip->fresh()))->toBe(1)
        ->and($e->fresh()->state)->toBe('cancelled')
        ->and($e->fresh()->sent_at)->toBeNull();
});

it('cleans up the ones already stuck on sea trips, and leaves road trips waiting', function () {
    if (! Islands::ready()) {
        $this->markTestSkipped('no by_sea column');
    }
    $this->hub->forceFill(['by_sea' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    $e = ConnectorEvent::where('code', 'ds.partner_out')->sole();

    Artisan::call('connectors:sea-waiting');
    expect($e->fresh()->state)->toBe('trip'); // by road: still waits for the trip to leave

    $this->hub->forceFill(['by_sea' => true])->save();
    Artisan::call('connectors:sea-waiting', ['--dry' => true]);
    expect(Artisan::output())->toContain('on sea trips: 1')->and($e->fresh()->state)->toBe('trip');
    Artisan::call('connectors:sea-waiting');
    expect(Artisan::output())->toContain('cancelled: 1')->and($e->fresh()->state)->toBe('cancelled');
});
