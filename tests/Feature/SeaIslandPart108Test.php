<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Support\Connectors\Recorder;
use App\Support\Shipping\Shipments;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Schema;

uses(RefreshDatabase::class);

/** Part 108: a container with two stops sends each box the island of its own stop. */
it('sends a Cebu stop box Visayas even when the main stop is in Mindanao', function () {
    if (! Shipments::stopsReady() || ! Schema::hasColumn('logistichubs', 'island')) {
        $this->markTestSkipped('no stops or island');
    }
    $this->seed(DemoSeeder::class);
    $trip = Deliverylog::firstOrFail();
    $row = Tripinvoice::where('deliverylog_id', $trip->id)->firstOrFail();
    $inv = Invoice::findOrFail($row->invoice_id);
    $con = Consolidator::where('code', $inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-108', 'secret' => 'sec-108', 'key_id' => 'key-108', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();

    $base = Logistichub::findOrFail($trip->logistichub_id);
    $cdo = $base->replicate(); $cdo->fill(['hub_name' => 'CDO Hub', 'hub_code' => 'CDO'])->forceFill(['island' => 'mindanao'])->save();
    $cebu = $base->replicate(); $cebu->fill(['hub_name' => 'Cebu Hub', 'hub_code' => 'CEB'])->forceFill(['island' => 'visayas'])->save();
    $main = $trip->replicate(); $main->forceFill(['assigned_to' => $cdo->id, 'trip_number' => 'M108'])->save();
    $trip->forceFill(['assigned_to' => $cebu->id])->save();

    $s = Shipments::create([$main, $trip]);
    $s->update(['status' => 'at_port']);

    $e = ConnectorEvent::where('invoice_id', $inv->id)->where('code', 'ds.to_port')->latest('id')->first();
    expect($e)->not->toBeNull()->and($e->place)->toBe('Visayas');
});

/** Part 108b: a hub with only a suggested island (not saved) still sends its island. */
it('uses the suggested island when none is saved', function () {
    if (! Schema::hasColumn('logistichubs', 'island')) {
        $this->markTestSkipped('no island');
    }
    $this->seed(DemoSeeder::class);
    $hub = Logistichub::firstOrFail()->replicate();
    $hub->fill(['hub_name' => 'Cebu(JV)', 'hub_code' => 'CJV'])->forceFill(['island' => null])->save();
    expect(\App\Support\Connectors\Hooks::seaIsland($hub->id))->toBe('Visayas');
});
