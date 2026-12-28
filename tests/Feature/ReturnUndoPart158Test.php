<?php

use App\Models\Connectors\ConnectorEvent;
use App\Models\Connectors\ConnectorLink;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use App\Support\Trips\CloseCheck;
use App\Support\Trips\Reopen;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Artisan;

uses(RefreshDatabase::class);

/** Part 158: "Returned to warehouse" from a Release is undone when the box is on the trip again. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->box = Tripinvoice::where('deliverylog_id', $this->trip->id)->firstOrFail();
    $this->inv = Invoice::findOrFail($this->box->invoice_id);
    $con = Consolidator::where('code', $this->inv->location_code)->firstOrFail();
    ConnectorLink::create(['consolidator_id' => $con->id, 'url' => 'https://conn.test', 'mode' => 'push',
        'token' => 'tok-123', 'secret' => 'sec-456', 'key_id' => 'key-1', 'state' => 'online', 'paired_at' => now()]);
    Recorder::forgetLinks();
    Hooks::returned($this->inv->id, 'warehouse', 'Cavite');
    $this->ret = ConnectorEvent::where('code', 'ds.return_to_warehouse')->sole();
});

it('cancels a return that was not sent yet when the box goes back on the trip', function () {
    expect($this->ret->state)->toBe('hold');
    CloseCheck::undoReturn($this->inv->id, $this->admin, 'put back');
    expect($this->ret->fresh()->state)->toBe('cancelled');
});

it('sends the status before when the return already reached their CMS', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now()])->save();
    CloseCheck::undoReturn($this->inv->id, $this->admin, 'put back');
    $fix = ConnectorEvent::where('corrects', $this->ret->uid)->sole();
    expect($this->ret->fresh()->undone_by)->toBe($fix->uid);
});

it('leaves the return when a later status went, and undoes it when the trip is opened again', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now()])->save();
    $later = $this->ret->replicate(['trip_no'])->fill(['uid' => 'later-1', 'code' => 'ds.unloaded', 'state' => 'saved']);
    $later->save();
    expect(Recorder::wrongReturn($this->inv->id))->toBeNull();
    $later->delete();

    $this->trip->forceFill(['is_active' => false])->save();
    $this->box->forceFill(['is_delivered' => false])->save();
    Reopen::run($this->trip->fresh(), 'by mistake', $this->admin);
    expect($this->ret->fresh()->undone_by)->not->toBeNull();
});

it('lists then fixes boxes returned but on a trip again', function () {
    $this->ret->forceFill(['state' => 'saved', 'sent_at' => now(), 'created_at' => now()->subHour()])->save();
    $this->trip->forceFill(['is_active' => true])->save();
    $this->box->forceFill(['is_loaded' => true, 'is_delivered' => false, 'updated_at' => now()])->save();

    Artisan::call('connectors:fix-returned', ['--dry' => true]);
    expect(Artisan::output())->toContain('on a trip again: 1')->toContain('box '.$this->inv->invoice)
        ->and($this->ret->fresh()->undone_by)->toBeNull();
    Artisan::call('connectors:fix-returned');
    expect(Artisan::output())->toContain('fixed: 1')->and($this->ret->fresh()->undone_by)->not->toBeNull();
});
