<?php

use App\Filament\Tables\TripBoxes;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Trips\CloseCheck;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 132 (board 161): boxes with no result — the tab, the tile, and what happens when the trip is closed. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 2)->firstOrFail();
    $this->trip->forceFill(['is_lock' => false, 'is_active' => true])->saveQuietly();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'is_delivered' => false]);
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->whereDoesntHave('deliveryAttempts')->get();
});

it('counts the boxes with no result in the tile', function () {
    $tile = collect(TripBoxes::tiles($this->trip))->firstWhere('l', 'No result');
    expect($tile['v'])->toBe(CloseCheck::noResult($this->trip)->count())->and($tile['v'])->toBeGreaterThan(0);
});

it('returns them all to the warehouse, or moves them to another trip', function () {
    // the demo has one trip: a second one to move to (a copy of it)
    $other = $this->trip->replicate();
    $other->forceFill(['trip_number' => $this->trip->trip_number.'-B', 'is_active' => true])->saveQuietly();
    $first = $this->rows->first();
    $n = CloseCheck::noResult($this->trip)->count();

    expect(CloseCheck::moveAll($this->trip, $other, $this->admin))->toBe($n)
        ->and((int) $first->fresh()->deliverylog_id)->toBe($other->id);

    Tripinvoice::whereIn('id', $this->rows->pluck('id'))->update(['deliverylog_id' => $this->trip->id]);
    expect(CloseCheck::returnAll($this->trip, $this->admin))->toBe($n)
        ->and(Tripinvoice::find($first->id))->toBeNull()
        ->and((bool) Invoice::find($first->invoice_id)->is_returned)->toBeTrue();
});

it('transfer: back to the sending warehouse, or missing, when it is closed', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($u);
    $wt = Whdeliverylog::firstOrFail();
    $wt->forceFill(['is_active' => true, 'user_whid' => $u->warehouse_id])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $wt->id)->update(['is_loaded' => true, 'is_unloaded' => false]);
    $n = Whtripinvoice::where('whdeliverylog_id', $wt->id)->count();

    Livewire::test(ListWhdeliverylogs::class)->call('closeTripWhy', $wt->id, 'never left', 'back');
    expect(Whtripinvoice::where('whdeliverylog_id', $wt->id)->count())->toBe(0)
        ->and((bool) $wt->fresh()->is_active)->toBeFalse()
        ->and($n)->toBeGreaterThan(0);
});

it('Part 148: Release never offers to take loaded boxes off, and Put back returns the ones taken off before', function () {
    $src = file_get_contents(app_path('Filament/Shared/Trips/TripActions.php'));
    expect($src)->toContain("->default('stay')")->not->toContain("'return' => '↩ Return them all")
        ->and($src)->toContain("take them off this trip (back on the floor)')->default(false)");

    $first = $this->rows->first();
    $n = CloseCheck::returnAll($this->trip, $this->admin); // what the old Release did
    expect($n)->toBeGreaterThan(0)->and(Tripinvoice::find($first->id))->toBeNull()
        ->and(CloseCheck::returnedByRelease($this->trip)->count())->toBe($n);

    expect(CloseCheck::putBack($this->trip, $this->admin))->toBe($n)
        ->and(Tripinvoice::where('deliverylog_id', $this->trip->id)->where('invoice_id', $first->invoice_id)->value('is_loaded'))->toBeTruthy()
        ->and((bool) Invoice::find($first->invoice_id)->is_returned)->toBeFalse()
        ->and(CloseCheck::returnedByRelease($this->trip)->count())->toBe(0);
});

it('Part 148c: the one-time command puts back every box the old Release took off', function () {
    $first = $this->rows->first();
    $n = CloseCheck::returnAll($this->trip, $this->admin);
    $this->artisan('trips:put-back-released', ['--dry' => true])->assertSuccessful();
    expect(Tripinvoice::where('deliverylog_id', $this->trip->id)->where('invoice_id', $first->invoice_id)->exists())->toBeFalse();
    $this->artisan('trips:put-back-released')->assertSuccessful();
    expect(Tripinvoice::where('deliverylog_id', $this->trip->id)->count())->toBeGreaterThanOrEqual($n)
        ->and(CloseCheck::returnedByRelease($this->trip)->count())->toBe(0);
});
