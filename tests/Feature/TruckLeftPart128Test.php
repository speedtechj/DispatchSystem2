<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Connectors\ConnectorEvent;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\Transfers;
use App\Support\Transfers\TruckLeft;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 128 (board 159): a transfer trip is Loading until the truck left (button, Lock, or receiving started). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'is_lock' => false, 'left_at' => null, 'user_whid' => $this->user->warehouse_id, 'delivery_date' => now()->addDay()])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_unloaded' => false]);
    $this->stage = fn () => Transfers::stage(Transfers::find($this->trip->id));
});

it('stays Loading with every box loaded, then On the way after 🚚 Truck left; Not left yet goes back', function () {
    expect(($this->stage)())->toBe('loading')
        ->and(Transfers::why(Transfers::find($this->trip->id)))->toContain('waiting for the truck to leave');

    Livewire::test(ListWhdeliverylogs::class)->callAction('truckLeft', arguments: ['trip' => $this->trip->id]);
    expect(($this->stage)())->toBe('road')->and($this->trip->fresh()->left_by)->toBe($this->user->id);

    Livewire::test(ListWhdeliverylogs::class)->call('notLeft', $this->trip->id);
    expect(($this->stage)())->toBe('loading');
});

it('Lock counts as left, and so does the first box received', function () {
    $this->trip->update(['is_lock' => true]);
    expect($this->trip->fresh()->left_at)->not->toBeNull();

    $this->trip->forceFill(['is_lock' => false, 'left_at' => null])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->first()->update(['is_unloaded' => true]);
    expect(TruckLeft::left($this->trip->fresh()))->toBeTrue();
});

it('sends nothing while the truck is here; Truck left sends each box once', function () {
    $row = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->first();
    $row->update(['is_loaded' => false]);
    $row->update(['is_loaded' => true]);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->where('source', 'whload:'.$row->id)->where('state', '!=', 'cancelled')->count())->toBe(0);

    TruckLeft::mark($this->trip, $this->user);
    $n = ConnectorEvent::where('code', 'ds.transfer_out')->where('state', '!=', 'cancelled')->count();
    TruckLeft::undo($this->trip->fresh());
    TruckLeft::mark($this->trip->fresh(), $this->user);
    expect(ConnectorEvent::where('code', 'ds.transfer_out')->where('state', '!=', 'cancelled')->count())->toBe($n);
});

it('Part 128b: the row button opens the panel on the question; Truck left there saves and sends', function () {
    Livewire::test(ListWhdeliverylogs::class)->call('askTruckLeft', $this->trip->id)
        ->assertSet('open', $this->trip->id)->assertSet('askLeft', true)->assertSee('truck left?')
        ->call('truckLeft', $this->trip->id)->assertSet('askLeft', false);
    expect(Transfers::stage(Transfers::find($this->trip->id)))->toBe('road');
});

it('Part 128c: a truck that left after its due date is On the way (not late, nothing missing) until the day after', function () {
    $this->trip->forceFill(['delivery_date' => now()->subDay()])->saveQuietly();
    TruckLeft::mark($this->trip, $this->user);
    $t = Transfers::find($this->trip->id);
    expect(Transfers::stage($t))->toBe('road')->and(Transfers::isLate($t))->toBeFalse();

    $this->trip->forceFill(['left_at' => now()->subDays(3)])->saveQuietly();
    expect(Transfers::isLate(Transfers::find($this->trip->id)))->toBeTrue();
});

it('Part 149: a transfer that leaves on a later day is not listed or received at the other warehouse before Truck left', function () {
    $this->trip->forceFill(['departure_date' => now()->addDay()->toDateString()])->saveQuietly();
    $ids = fn () => \App\Models\Whdeliverylog::query()->whereKey($this->trip->id)
        ->where(fn ($l) => $l->whereNotNull('left_at')->orWhere('is_lock', true)->orWhereNull('departure_date')->orWhereDate('departure_date', '<=', today()))->exists();
    expect($ids())->toBeFalse();
    TruckLeft::mark($this->trip, $this->user);
    expect($ids())->toBeTrue();
});

it('Part 149: transfers:fix-early-receive puts a trip received while still loading back to Loading', function () {
    $this->trip->forceFill(['left_at' => now()->subDays(4), 'left_by' => null])->saveQuietly();
    $first = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->firstOrFail();
    $first->forceFill(['is_unloaded' => true])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['loaded_at' => now()]); // loaded after "left"
    $this->artisan('transfers:fix-early-receive')->assertSuccessful();
    expect($this->trip->fresh()->left_at)->toBeNull()->and((bool) $first->fresh()->is_unloaded)->toBeFalse()
        ->and(($this->stage)())->toBe('loading');
});
