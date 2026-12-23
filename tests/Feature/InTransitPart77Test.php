<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Connectors\Codes;
use App\Support\Connectors\Recorder;
use App\Support\Connectors\Suggest;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Storage;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    // a hub the trip goes TO (another hub delivers it)
    $from = Logistichub::findOrFail($this->trip->logistichub_id);
    $this->toHub = function (bool $partner) use ($from): Logistichub {
        $h = $from->replicate();
        $h->fill(['hub_name' => $partner ? 'Ilocos Partner' : 'Ilocos Hub', 'hub_code' => $partner ? 'ILP' : 'ILH', 'is_company' => $partner]);
        $h->save();

        return $h;
    };
});

it('sends In transit to local hub (not Out for delivery) when a box is loaded on a trip to a partner hub, when the truck leaves', function () {
    $hub = ($this->toHub)(true);
    $this->trip->forceFill(['assigned_to' => $hub->id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();

    app(TripAssignment::class)->markLoaded($this->box->fresh());

    $e = ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'ds.partner_out')->sole();
    expect($e->state)->toBe('trip')->and($e->place)->toBe('Ilocos Partner')
        ->and(ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'like', 'ds.load.%')->count())->toBe(0);

    TripFlow::take($this->trip->fresh(), $this->driver);
    expect($e->fresh()->state)->toBe('ready');
});

it('sends In transit to provincial hub when the trip goes to an own hub', function () {
    $hub = ($this->toHub)(false);
    $this->trip->forceFill(['assigned_to' => $hub->id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();

    app(TripAssignment::class)->markLoaded($this->box->fresh());

    $e = ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'ds.transfer_out')->sole();
    expect($e->state)->toBe('trip')->and($e->place)->toBe('Ilocos Hub');
});

it('still sends Out for delivery on a normal delivery trip', function () {
    $this->trip->forceFill(['assigned_to' => $this->trip->logistichub_id, 'taken_at' => null])->save();
    $this->box->forceFill(['is_loaded' => false])->save();
    app(TripAssignment::class)->markLoaded($this->box->fresh());
    expect(ConnectorEvent::where('invoice_id', $this->inv->id)->where('code', 'ds.load.1')->count())->toBe(1)
        ->and(ConnectorEvent::whereIn('code', ['ds.transfer_out', 'ds.partner_out'])->count())->toBe(0);
});

it('sends In transit when loaded on a warehouse trip, after the 10-minute hold, and cancels it when taken off', function () {
    $to = Warehouse::where('id', '!=', (int) $this->inv->warehouse_id)->first()
        ?? tap(Warehouse::firstOrFail()->replicate()->fill(['name' => 'Cavite']))->save();
    $user = User::whereNotNull('warehouse_id')->firstOrFail();
    $wt = Whdeliverylog::create(['truck_id' => $this->trip->truck_id, 'warehouse_id' => $to->id, 'user_whid' => $user->warehouse_id,
        'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $user->id]);
    $wt->forceFill(['left_at' => now()])->saveQuietly(); // Part 128: the truck already left (a box added on the road)
    $row = Whtripinvoice::create(['whdeliverylog_id' => $wt->id, 'user_id' => $user->id, 'truck_id' => $this->trip->truck_id,
        'warehouse_id' => $to->id, 'invoice_id' => $this->inv->id, 'is_loaded' => false]);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->count())->toBe(0);

    $row->update(['is_loaded' => true]);
    $e = ConnectorEvent::where('code', 'ds.transfer_out')->sole();
    expect($e->state)->toBe('hold')->and($e->place)->toBe($to->name)->and($e->send_after)->not->toBeNull();

    $row->update(['is_loaded' => false]);
    expect($e->fresh()->state)->toBe('cancelled');

    $row->update(['is_loaded' => true]);
    $again = ConnectorEvent::where('code', 'ds.transfer_out')->where('state', 'hold')->sole();
    $row->delete();
    expect($again->fresh()->state)->toBe('cancelled');
});

it('lists the two new events for the mapping, with standard names and suggestions', function () {
    expect(Codes::ALL)->toHaveKeys(['ds.transfer_out', 'ds.partner_out'])
        ->and(Codes::STANDARD['ds.transfer_out'])->toBe('In transit to provincial hub')
        ->and(Codes::STANDARD['ds.partner_out'])->toBe('In transit to local hub')
        ->and(collect(Codes::rows())->pluck('code')->unique())->toContain('ds.transfer_out', 'ds.partner_out');

    $theirs = [['id' => 3, 'name' => 'Delivered'], ['id' => 8, 'name' => 'In transit to local hub'], ['id' => 9, 'name' => 'Arrived at local hub']];
    expect(Suggest::for('ds.partner_out', null, $theirs)[0]['id'] ?? null)->toBe(8);
});
