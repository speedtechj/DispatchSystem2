<?php

use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\NotScanned;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 137 (board 164): boxes loaded on a transfer but not scanned at the warehouse it goes to; Not on the truck. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'user_whid' => $this->user->warehouse_id])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_unloaded' => false]);
    $this->first = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->firstOrFail();
    $this->first->update(['is_unloaded' => true]);
});

it('lists the boxes loaded but not scanned, without the ones received', function () {
    $rows = NotScanned::rows($this->trip);
    $total = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->count();
    expect($rows->count())->toBe($total - 1)
        ->and($rows->pluck('id'))->not->toContain($this->first->id);
});

it('Not on the truck writes the box history once and shows as reported', function () {
    $row = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->where('is_unloaded', false)->first()
        ?? tap($this->first)->update(['is_unloaded' => false]);
    expect(NotScanned::notOnTruck($row, $this->user))->toBeTrue()
        ->and(NotScanned::notOnTruck($row, $this->user))->toBeFalse()
        ->and(NotScanned::reported($this->trip))->toHaveKey($row->invoice_id)
        ->and(NotScanned::rows($this->trip)->firstWhere('id', $row->id)['reported'])->toBeTrue();
});

it('Part 138: Home lists the trip, and no scan for 30 minutes tells the office once', function () {
    $wh = (int) $this->trip->warehouse_id;
    \Illuminate\Support\Facades\Cache::flush();
    expect(collect(NotScanned::forWarehouse($wh))->pluck('id'))->toContain($this->trip->id);

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['updated_at' => now()->subHour()]);
    expect(NotScanned::alertIdle())->toBe(1)->and(NotScanned::alertIdle())->toBe(0);
});

it('Part 138: leaving Warehouse unload with boxes not scanned asks first', function () {
    $u = User::where('warehouse_id', $this->trip->warehouse_id)->first();
    if (! $u) {
        $this->markTestSkipped('No user at the receiving warehouse in the demo.');
    }
    \Filament\Facades\Filament::setCurrentPanel(\Filament\Facades\Filament::getPanel('scan'));
    $this->actingAs($u);
    // mode and choice are locked: open them the way the phone does
    $p = \Livewire\Livewire::test(\App\Filament\Scan\Pages\ScanApp::class)
        ->call('open', 'wh_unload')->call('pick', $this->trip->id);
    if ($p->get('screen') !== 'scan') {
        $this->markTestSkipped('The demo trip is not open for this user in Warehouse unload.');
    }
    $p->call('back');
    expect($p->get('leaveAsk'))->not->toBeNull()->and($p->get('screen'))->toBe('scan');
    $p->call('leaveAnyway');
    expect($p->get('screen'))->toBe('pick');
});
