<?php

use App\Filament\Pages\CostPerBox;
use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Warehouse\Pages\ComingBack;
use App\Filament\Warehouse\Pages\Sections as WarehouseSectionsView;
use App\Models\Boxes\WhCount;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Shipping\WrongHubBox;
use App\Models\User;
use App\Support\Boxes\Sections;
use App\Support\ScanModes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Sections::forget();
    $base = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user = $base->replicate()->fill(['email' => 'count-wh@example.com']);
    $this->user->save();
    $wh = $this->user->warehouse_id;
    $this->C = WhSection::create(['warehouse_id' => $wh, 'code' => 'C', 'name' => 'Cebu hub', 'kind' => 'area', 'provinces' => ['Cebu']]);
    $this->D = WhSection::create(['warehouse_id' => $wh, 'code' => 'D', 'name' => 'Davao hub', 'kind' => 'area', 'provinces' => ['Davao del Sur']]);
    $tpl = Invoice::firstOrFail();
    $mk = fn ($no, $sec) => tap($tpl->replicate()->fill(['invoice' => $no, 'is_verified' => true, 'is_delivered' => false, 'is_assigned' => false, 'warehouse_id' => $wh, 'wh_section_id' => $sec, 'set_key' => null]))->save();
    $this->a = $mk('CNT-1', $this->C->id);
    $this->b = $mk('CNT-2', $this->C->id);
    $this->c = $mk('CNT-3', $this->D->id);
});


/** Part 164 (board 173): Count section lists the boxes left to find; the choose screen finds a trip or truck by number. */
it('shows how many boxes are left and which ones, shorter with every scan', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $lw = Livewire::test(ScanApp::class)->call('open', 'count')->call('pick', $this->C->id)
        ->assertSee('2 boxes left to find')->call('toggleCountLeft')->assertSee('CNT-1')->assertSee('CNT-2');
    $lw->call('scan', 'CNT-1')->call('dismiss')->assertSee('1 box left to find')->assertDontSee('CNT-1</b>', false)->assertSee('CNT-2')
        ->set('countLeftQ', 'CNT-2')->assertSee('CNT-2');
});

it('finds a section or trip by its number on the choose screen', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'count')->assertSee('Find a trip or truck number')
        ->set('chooseQ', 'zzz-none')->assertSee('No trip or truck matches');
});

it('shows the office the boxes left of a section while it is counted (Part 164d)', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'count')->call('pick', $this->C->id)->call('scan', 'CNT-1');
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(WarehouseSectionsView::class)->assertSee('Counting now')
        ->call('openSection', $this->C->id)->assertSee('in the system')->assertSee('CNT-2')
        ->call('setSecTab', 'counted')->assertSee('CNT-1');
});

it('exports the boxes left of a section for Excel (Part 165)', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(WarehouseSectionsView::class)->call('openSection', $this->C->id)
        ->call('exportSection', 'csv')->assertFileDownloaded()
        ->call('exportSection', 'xlsx')->assertFileDownloaded();
});

it('puts container, batch, sender, receiver, address, barangay and trip in the export (Part 175)', function () {
    $this->b->forceFill(['sender_name' => 'Test Sender', 'receiver_name' => 'Test Receiver', 'receiver_address' => '12 Test St.', 'receiver_barangay' => 'Brgy. Test', 'batchno' => 'B-99'])->saveQuietly();
    $m = \App\Filament\Warehouse\Pages\Sections::exportDetails([$this->b->id, $this->c->id]);
    expect($m[$this->b->id]['sender'])->toBe('Test Sender')
        ->and($m[$this->b->id]['receiver'])->toBe('Test Receiver')
        ->and($m[$this->b->id]['address'])->toBe('12 Test St.')
        ->and($m[$this->b->id]['barangay'])->toBe('Brgy. Test')
        ->and($m[$this->b->id]['batch'])->toBe('B-99')
        ->and($m)->toHaveKey($this->c->id);
});
