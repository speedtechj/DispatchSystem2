<?php

use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Boxes\Sections;
use App\Support\Hubs\HubBoxes;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Schemas\WhdeliverylogForm;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;

uses(RefreshDatabase::class);

/** Part 134 (boards 163, 163b): provinces from box addresses in sections, boxes moved on Save, boxes per warehouse on a transfer. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->wh = (int) $this->u->warehouse_id;
    $this->check = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'XQ', 'name' => 'Check address', 'kind' => 'check']);
    $this->box = Invoice::findOrFail(\App\Models\Inventory::query()->whereDoesntHave('tripInvoices')->whereDoesntHave('whTripInvoices')->value('id'));
    $this->box->forceFill(['warehouse_id' => $this->wh, 'wh_section_id' => $this->check->id, 'is_verified' => true, 'is_delivered' => false,
        'receiver_province' => 'Zqv Valley', 'receiver_city' => 'Zqv Town'])->saveQuietly();
    Cache::forget('sections.box-provinces');
    Sections::forget();
});

it('lists a province written on box addresses that is not official, with its boxes on the floor', function () {
    expect(Sections::boxProvinces())->toContain('Zqv Valley')
        ->and(Sections::provinceOptions())->toContain('Zqv Valley')->toContain('Cagayan')
        ->and(HubBoxes::byProvince($this->wh)['zqv valley'] ?? 0)->toBe(1);
});

it('moves boxes in Check address to the section that now has their province, and leaves others', function () {
    $sec = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'ZQ', 'name' => 'North', 'kind' => 'area', 'provinces' => ['Zqv Valley']]);
    $moved = Sections::resort($this->wh);
    expect($moved['ZQ · North'] ?? 0)->toBe(1)
        ->and($moved['_boxes'])->toContain((string) $this->box->invoice)
        ->and($this->box->fresh()->wh_section_id)->toBe($sec->id);

    // a box already in a real section stays
    $other = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'ZO', 'name' => 'Other', 'kind' => 'area', 'provinces' => ['Nowhere']]);
    $this->box->forceFill(['wh_section_id' => $other->id])->saveQuietly();
    Sections::resort($this->wh);
    expect($this->box->fresh()->wh_section_id)->toBe($other->id);
});

it('counts the boxes waiting for another warehouse and shows them on the transfer chips', function () {
    // the demo has one warehouse: copy it (every required column filled) as the other warehouse
    $to = Warehouse::where('id', '!=', $this->wh)->first() ?? tap(Warehouse::findOrFail($this->wh)->replicate()->fill(['name' => 'Zqv Warehouse']))->save();
    $sec = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'TW', 'name' => 'To there', 'kind' => 'area', 'to_warehouse_id' => $to->id, 'provinces' => ['Zqv Valley']]);
    $this->box->forceFill(['wh_section_id' => $sec->id])->saveQuietly();
    $this->actingAs($this->u);
    expect(HubBoxes::forWarehouses($this->wh)[$to->id]['boxes'])->toBe(1)
        ->and(WhdeliverylogForm::warehouseChoices()[$to->id])->toEndWith(' · 1')
        ->and(WhdeliverylogForm::waitingText($to->id))->toContain('1 box waiting')->toContain('TW (1)');
});
