<?php

// Part 89 (board 124): same set-up as WarehouseSectionsTest

use App\Filament\Pages\WarehouseSections;
use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Boxes\SetSplit;
use App\Models\Boxes\WhSection;
use App\Models\Boxes\WhSpot;
use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\TripOverride;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Boxes\Crossdock;
use App\Support\Boxes\Sections;
use App\Support\Boxes\TruckSets;
use App\Support\Trips\TripRules;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Sections::forget();
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $base = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user = $base->replicate()->fill(['email' => 'sec-wh@example.com']);
    $this->user->save();
    $this->wade = $base->replicate()->fill(['email' => 'wade2@example.com', 'first_name' => 'Wade']);
    $this->wade->save();
    $this->wh = $this->user->warehouse_id;
    $this->tarlac = Warehouse::create(['name' => 'Tarlac Warehouse', 'address' => 'MacArthur Hwy', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'zip_code' => '2300', 'mobile_number' => '0917', 'email' => 't@example.com', 'user_id' => $this->user->id]);
    $this->main = Logistichub::where('is_company', false)->firstOrFail();
    $this->cebu = Logistichub::where('is_company', true)->firstOrFail();

    $mk = fn ($code, $name, $kind, $prov, $extra = []) => WhSection::create(['warehouse_id' => $this->wh, 'code' => $code, 'name' => $name, 'kind' => $kind, 'provinces' => $prov, 'color' => '#1d6fb8'] + $extra);
    $this->A = $mk('A', 'Manila trucks', 'area', ['Metro Manila', 'Cavite'], ['logistichub_id' => $this->main->id]);
    $this->C = $mk('C', 'Cebu hub', 'area', ['Cebu', 'Bohol'], ['logistichub_id' => $this->cebu->id]);
    $this->T = $mk('T', 'Tarlac', 'area', ['Tarlac', 'Nueva Ecija'], ['to_warehouse_id' => $this->tarlac->id]);
    $this->X = $mk('X', 'Check address', 'check', null);

    $demo = Container::where('warehouse_id', $this->wh)->firstOrFail();
    $this->container = $demo->replicate()->fill(['container_no' => 'MSKU7712040', 'is_unloaded' => false, 'is_active' => true]);
    $this->container->save();
    $other = $demo->replicate()->fill(['container_no' => 'OTHR0000001', 'is_unloaded' => false, 'is_active' => true]);
    $other->save();
    $tpl = Invoice::where('container_id', $demo->id)->firstOrFail();
    $box = function (string $no, string $name, string $province, ?int $container = null) use ($tpl) {
        $b = $tpl->replicate()->fill(['invoice' => $no, 'container_id' => $container ?? $this->container->id, 'receiver_name' => $name, 'receiver_mobile_no' => '0917'.crc32($name),
            'receiver_province' => $province, 'receiver_city' => 'Mandaue City', 'is_verified' => false, 'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh, 'verified_by' => null, 'wh_section_id' => null, 'set_key' => null]);
        $b->save();

        return $b;
    };
    $this->maria1 = $box('S-101', 'Maria Santos', 'Province of Cebu');
    $this->maria2 = $box('S-102', 'Maria Santos', 'Cebu');
    $this->liza1 = $box('S-201', 'Liza Gomez', 'Cebu');
    $this->liza2 = $box('S-202', 'Liza Gomez', 'Cebu', $other->id);
    $this->rosa = $box('S-301', 'Rosa Lim', 'Tarlac');
    $this->ben = $box('S-302', 'Ben Uy', 'Nueva Ecija');
    $this->nop = $box('S-401', 'Joy Tan', '');
    $this->otherContainer = $other;
    $this->box = $box;
});

function unloadLanes($test)
{
    return Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $test->container->id)->call('loadExtras');
}

// Part 89 (board 124): COMBO lane / SINGLE lane on the unload screen; Scan and Take picture unchanged
it('says COMBO LANE when 2 or more boxes of the customer came in this container, else SINGLE LANE', function () {
    $this->actingAs($this->user);
    unloadLanes($this)->call('scan', 'S-101')
        ->assertSet('route.code', 'C')->assertSet('route.lane', 'combo')->assertSee('COMBO LANE')->assertSee('box 1 of 2')
        ->call('dismiss')->call('scan', 'S-201')   // Liza's other box is in another container: alone here
        ->assertSet('route.lane', 'single')->assertSee('SINGLE LANE')->assertSee('in another container')
        ->call('dismiss')->call('scan', 'S-401')   // Check address: no lane
        ->assertSet('route.code', 'X')->assertDontSee('SINGLE LANE')->assertDontSee('COMBO LANE');
});

it('lists the combos of a container: complete or not, and what is missing', function () {
    $this->actingAs($this->user);
    $this->maria1->forceFill(['is_verified' => true, 'wh_section_id' => $this->C->id])->save();

    $combos = \App\Support\Boxes\Lanes::combos($this->container->fresh());
    expect($combos)->toHaveCount(1)
        ->and($combos[0]['name'])->toBe('Maria Santos')->and($combos[0]['section'])->toBe('C')
        ->and($combos[0]['off'])->toBe(1)->and($combos[0]['of'])->toBe(2)->and($combos[0]['missing'])->toBe(['S-102']);

    $this->get(route('containers.combos', $this->container->id))->assertOk()
        ->assertSee('Customers with 2+ boxes')->assertSee('Maria Santos')->assertSee('Missing: S-102')
        ->assertDontSee('Liza Gomez'); // only one of her boxes is in this container
});

it('prints a COMBO and a SINGLE sign for every section', function () {
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->get(route('sections.lane-signs', ['warehouse' => $this->wh]))->assertOk()
        ->assertSee('COMBO')->assertSee('SINGLE')->assertSee('Cebu hub')->assertSee('Tarlac')->assertDontSee('Check address');
});

it('shows the box type after each box number (Part 120, board 150 A)', function () {
    $this->actingAs($this->user);
    $this->maria1->forceFill(['is_verified' => true, 'boxtype' => 'jumbo'])->save();
    \App\Models\Invoice::where('invoice', 'S-102')->update(['boxtype' => 'Regular']);

    $combos = \App\Support\Boxes\Lanes::combos($this->container->fresh());
    expect($combos[0]['types'])->toMatchArray(['S-102' => 'Regular'])
        ->and(array_values($combos[0]['types']))->toContain('Jumbo');

    $this->get(route('containers.combos', $this->container->id))->assertOk()
        ->assertSee('Box types')->assertSee('Jumbo')->assertSee('Regular')->assertSee('Missing: S-102');
});
