<?php

use App\Filament\Warehouse\Pages\Whunloaded;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\Sections;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 126 (boards 156, 156b): Receive transfer says the section here and COMBO / SINGLE; the scan is not changed. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->tarlac = Warehouse::create(['name' => 'Tarlac Warehouse', 'address' => 'Tarlac', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'user_id' => 1]);
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $u->forceFill(['warehouse_id' => $this->tarlac->id])->save();
    $this->actingAs($u);
    $rows = Whtripinvoice::orderBy('id')->take(3)->get();
    expect($rows)->toHaveCount(3);
    $this->trip = Whdeliverylog::create(['truck_id' => $rows[0]->truck_id, 'warehouse_id' => $this->tarlac->id, 'user_whid' => $rows[0]->warehouse_id,
        'departure_date' => now(), 'delivery_date' => now()->addDay(), 'user_id' => $rows[0]->user_id, 'trip_number' => 'WT-126']);
    Whtripinvoice::whereIn('id', $rows->pluck('id'))->update(['whdeliverylog_id' => $this->trip->id, 'is_loaded' => true, 'is_unloaded' => false]);
    $this->boxes = Invoice::whereIn('id', $rows->pluck('invoice_id'))->orderBy('id')->get();
    // boxes 0 and 1: one customer (combo); box 2 alone
    foreach ($this->boxes as $i => $b) {
        $b->forceFill(['receiver_province' => 'Tarlac', 'receiver_city' => 'Tarlac City', 'set_key' => $i < 2 ? 'SET-126' : 'SET-126-B'])->saveQuietly();
    }
    Invoice::where('set_key', 'SET-126')->whereNotIn('id', $this->boxes->pluck('id'))->update(['set_key' => null]);
});

it('says the section here and COMBO / SINGLE, and saves the section on the box', function () {
    $sec = WhSection::create(['warehouse_id' => $this->tarlac->id, 'code' => 'T3', 'name' => 'Tarlac City', 'kind' => 'area', 'provinces' => ['Tarlac']]);
    Sections::forget();

    $p = Livewire::test(Whunloaded::class)->set('data.deliverylog_id', $this->trip->id)
        ->call('scan', $this->boxes[0]->invoice)->assertSet('lastStatus', 'success');
    expect($p->get('route')['code'])->toBe('T3')->and($p->get('route')['lane'])->toBe('combo')
        ->and($p->get('route')['why'])->toContain('1 more on this truck')
        ->and((int) $this->boxes[0]->fresh()->wh_section_id)->toBe($sec->id);

    $p->call('scan', $this->boxes[2]->invoice)->assertSet('lastStatus', 'success');
    expect($p->get('route')['lane'])->toBe('single');
});

it('still receives when the warehouse has no sections: receiving area, no lane', function () {
    $p = Livewire::test(Whunloaded::class)->set('data.deliverylog_id', $this->trip->id)
        ->call('scan', $this->boxes[2]->invoice)->assertSet('lastStatus', 'success');
    expect($p->get('route')['code'])->toBe('RCV')->and($p->get('route'))->not->toHaveKey('lane')
        ->and((bool) Whtripinvoice::where('invoice_id', $this->boxes[2]->id)->value('is_unloaded'))->toBeTrue();
});
