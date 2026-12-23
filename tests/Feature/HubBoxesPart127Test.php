<?php

use App\Filament\Pages\WarehouseSections;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Boxes\Sections;
use App\Support\Hubs\HubBoxes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 127 (boards 158, 158b, 158c): hubs of a warehouse (a section goes to them) and the boxes waiting there. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->hub = Logistichub::whereKey(User::where('email', 'company@example.com')->value('logistichub_id'))->firstOrFail();
    $this->sec = WhSection::create(['warehouse_id' => $this->u->warehouse_id, 'code' => 'PH1', 'name' => 'To the partner', 'kind' => 'area', 'logistichub_id' => $this->hub->id, 'provinces' => ['Zzz']]);
    Sections::forget();
    $this->box = Invoice::findOrFail(\App\Models\Inventory::query()->whereDoesntHave('tripInvoices')->whereDoesntHave('whTripInvoices')->value('id'));
    $this->box->forceFill(['warehouse_id' => $this->u->warehouse_id, 'wh_section_id' => $this->sec->id, 'is_verified' => true, 'is_delivered' => false])->saveQuietly();
});

it('counts the boxes waiting for each hub of the warehouse', function () {
    $board = HubBoxes::forWarehouse($this->u->warehouse_id);
    expect($board->keys()->all())->toBe([$this->hub->id])
        ->and($board[$this->hub->id]['boxes'])->toBe(1)
        ->and($board[$this->hub->id]['sections'])->toBe(['PH1'])
        ->and(HubBoxes::withoutSection()->pluck('id'))->not->toContain($this->hub->id);
});

it('shows them in Create trip › To a partner hub', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->u);
    Livewire::test(\App\Filament\Warehouse\Resources\Deliverylogs\Pages\CreateDeliverylog::class)
        ->call('pickGo', 'hub')->assertSet('hub', $this->hub->id)
        ->assertSee('Partner hubs of this warehouse')->assertSee('1 box')->assertSee('Boxes waiting');
});

it('Warehouse sections: + Add section makes a row going to the hub', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $other = Logistichub::where('id', '!=', $this->hub->id)->whereNotIn('id', WhSection::whereNotNull('logistichub_id')->pluck('logistichub_id'))->first()
        ?? Logistichub::create(['hub_name' => 'Zeta Hub', 'is_active' => true]);
    $other->forceFill(['is_active' => true])->save();
    $p = Livewire::test(WarehouseSections::class)->assertSee('Hubs with no section yet')->call('addHubSection', $other->id);
    expect(collect($p->get('rows'))->last()['to'])->toBe('hub:'.$other->id);
});
