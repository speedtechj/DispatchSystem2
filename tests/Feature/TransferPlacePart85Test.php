<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Connectors\Recorder;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

it('says the warehouse the transfer goes to (Tarlac), not the one it left (Cavite), as the scan pages load the row', function () {
    $this->seed(DemoSeeder::class);
    $trip = Deliverylog::firstOrFail();
    $inv = Invoice::findOrFail(Tripinvoice::where('deliverylog_id', $trip->id)->value('invoice_id'));
    ConnectorLink::create(['consolidator_id' => Consolidator::where('code', $inv->location_code)->value('id'), 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    $cavite = Warehouse::firstOrFail();
    $cavite->update(['name' => 'Cavite']);
    $tarlac = tap($cavite->replicate()->fill(['name' => 'Tarlac']))->save();
    $user = User::whereNotNull('warehouse_id')->firstOrFail();
    $wt = Whdeliverylog::create(['truck_id' => $trip->truck_id, 'warehouse_id' => $tarlac->id, 'user_whid' => $cavite->id,
        'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $user->id, 'trip_number' => '236']);
    // the row keeps the loading warehouse, as on the server
    $id = Whtripinvoice::create(['whdeliverylog_id' => $wt->id, 'user_id' => $user->id, 'truck_id' => $trip->truck_id,
        'warehouse_id' => $cavite->id, 'invoice_id' => $inv->id, 'is_loaded' => false])->id;

    // the scan pages load the trip with only id and trip_number
    $row = fn () => Whtripinvoice::with('whdeliverylog:id,trip_number')->findOrFail($id);
    $row()->update(['is_loaded' => true]);
    $row()->update(['is_unloaded' => true]);

    expect(ConnectorEvent::where('code', 'ds.transfer_out')->sole()->place)->toBe('Tarlac')
        ->and(ConnectorEvent::where('code', 'ds.transfer')->sole()->place)->toBe('Tarlac')
        ->and(ConnectorEvent::where('code', 'ds.transfer')->sole()->payload['trip'] ?? null)->toBe('236');
});
