<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\CreateWhdeliverylog;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Boxes\Sections;
use App\Support\Transfers\TransferPlan;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 136 (board 163d): New warehouse transfer: cards of the other warehouses, own warehouse never listed, summary. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->wh = (int) $this->u->warehouse_id;
    $this->to = Warehouse::where('id', '!=', $this->wh)->first() ?? tap(Warehouse::findOrFail($this->wh)->replicate()->fill(['name' => 'Zqv Warehouse']))->save();
    $sec = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'TW', 'name' => 'To there', 'kind' => 'area', 'color' => '#2563eb', 'to_warehouse_id' => $this->to->id, 'provinces' => ['Zqv Valley']]);
    $box = Invoice::findOrFail(\App\Models\Inventory::query()->whereDoesntHave('tripInvoices')->whereDoesntHave('whTripInvoices')->value('id'));
    $box->forceFill(['warehouse_id' => $this->wh, 'wh_section_id' => $sec->id, 'sectioned_at' => now()->subDays(3), 'is_verified' => true, 'is_delivered' => false])->saveQuietly();
    Sections::forget();
});

it('lists the other warehouses with boxes, sections and the oldest box, never its own', function () {
    $plan = collect(TransferPlan::destinations($this->wh));
    $w = $plan->firstWhere('id', $this->to->id);
    expect($plan->pluck('id'))->not->toContain($this->wh)
        ->and($w['boxes'])->toBe(1)->and($w['sections'][0]['code'])->toBe('TW')
        ->and($w['oldest'])->toBe(3)->and($w['days'])->toBeGreaterThanOrEqual(1);
});

it('shows the cards and the summary on New warehouse transfer, and picks a delivery date', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->u);
    $p = Livewire::test(CreateWhdeliverylog::class)
        ->assertSee('New warehouse transfer')->assertSee('Where are the boxes going?')->assertSee('box waiting')->assertSee($this->to->name)
        ->assertSee('This transfer')->assertSee('so it is not listed')
        ->set('data.warehouse_id', $this->to->id);
    expect($p->get('data.delivery_date'))->not->toBeNull();
    $p->assertSee('usually take');
});

it('refuses the own warehouse', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->u);
    Livewire::test(CreateWhdeliverylog::class)->set('data.warehouse_id', $this->wh)->call('create')
        ->assertHasFormErrors(['warehouse_id']);
});
