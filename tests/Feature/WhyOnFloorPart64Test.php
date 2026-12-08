<?php

use App\Filament\Resources\Inventories\Pages\ListInventories as AdminInventory;
use App\Filament\Shared\Inventory\WhyOnFloorWidget;
use App\Filament\Warehouse\Resources\Inventories\Pages\ListInventories as WarehouseInventory;
use App\Models\Boxes\BoxEvent;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\FloorFix;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Inventory;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Services\TripAssignment;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\SectionCounts;
use App\Support\Inventory\FloorFixes;
use App\Support\Inventory\FloorReasons;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    BoxEvents::forget();
    FloorFixes::forget();
    FloorReasons::flush();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->calgary = Warehouse::where('name', 'Calgary Warehouse')->firstOrFail();
    $this->b = fn (string $no) => Invoice::where('invoice', $no)->firstOrFail();

    // Demo: INV4-6 on a trip, not loaded; INV7-8 waiting. Make one box of each reason.
    $trip = Deliverylog::find(Tripinvoice::where('invoice', 'INV00004')->value('deliverylog_id'));
    $trip->forceFill(['delivery_date' => today()->subDays(3)])->saveQuietly();          // INV4: trip over, never loaded
    app(TripAssignment::class)->returnToInventory(Tripinvoice::where('invoice', 'INV00005')->firstOrFail());
    app(TripAssignment::class)->returnToInventory(Tripinvoice::where('invoice', 'INV00006')->firstOrFail());
    CountFlag::create(['count_type' => 'section', 'warehouse_id' => $this->calgary->id, 'invoice_id' => ($this->b)('INV00006')->id,
        'code' => 'INV00006', 'kind' => 'missing', 'detail' => 'not found in section A']);                       // INV6: missing in count
    Invoice::where('invoice', 'INV00007')->update(['warehouse_id' => null]);                             // INV7: no warehouse
    DB::table('invoices')->where('invoice', 'INV00008')->update(['updated_at' => now()->subDays(40), 'verified_at' => now()->subDays(40)]); // INV8: old
    WhSection::create(['warehouse_id' => $this->calgary->id, 'code' => 'A', 'name' => 'Area A', 'kind' => 'area', 'provinces' => ['Cebu'], 'color' => '#1d6fb8']);
    DB::table('invoices')->where('invoice', 'INV00005')->update(['updated_at' => now(), 'wh_section_id' => null]); // INV5: no section
});

function why64(string $no): ?string
{
    FloorReasons::flush();

    return FloorReasons::classify(null)[Invoice::where('invoice', $no)->value('id')] ?? null;
}

it('gives every box on the floor its likely reason', function () {
    expect(why64('INV00004'))->toBe('trip')
        ->and(why64('INV00005'))->toBe('none')
        ->and(why64('INV00006'))->toBe('miss')
        ->and(why64('INV00007'))->toBe('nowh')
        ->and(why64('INV00008'))->toBe('old');

    // a warehouse never sees the No warehouse group
    expect(FloorReasons::counts($this->calgary->id))->not->toHaveKey('nowh')
        ->and(FloorReasons::counts(null)['nowh'])->toBeGreaterThanOrEqual(1);

    WhSection::query()->update(['is_active' => true]);
    DB::table('invoices')->where('invoice', 'INV00005')->update(['wh_section_id' => WhSection::value('id')]);
    expect(why64('INV00005'))->toBe('ok');
});

it('takes a box out of the inventory without deleting anything or sending a status, and puts it back', function () {
    $box = ($this->b)('INV00008');
    expect(FloorFixes::apply($box->id, 'out', $this->admin, ['grp' => 'old']))->toBe('Out of inventory');

    expect(Inventory::onFloor()->pluck('invoice'))->not->toContain('INV00008')
        ->and(SectionCounts::inventory($this->calgary->id)->pluck('invoice'))->not->toContain('INV00008')
        ->and(Invoice::find($box->id)->is_delivered)->toBeFalsy()
        ->and(BoxEvent::where('invoice_id', $box->id)->latest('id')->value('title'))->toBe('Out of inventory: not on the floor');

    FloorFixes::undo(FloorFix::firstOrFail(), $this->admin);
    expect(Inventory::onFloor()->pluck('invoice'))->toContain('INV00008')
        ->and(BoxEvent::where('invoice_id', $box->id)->latest('id')->value('title'))->toBe('Back in inventory');
});

it('takes a box that is really here off its old trip, or out when it left on it', function () {
    $four = ($this->b)('INV00004');
    $keep = (array) DB::table('tripinvoices')->where('invoice_id', $four->id)->first();
    expect(FloorFixes::apply($four->id, 'here', $this->admin, ['grp' => 'trip']))->toBe('It is here · off the old trip')
        ->and(Tripinvoice::where('invoice_id', $four->id)->exists())->toBeFalse()
        ->and(Invoice::find($four->id)->is_assigned)->toBeFalsy()
        ->and(why64('INV00004'))->not->toBe('trip');

    // put a stale trip back for another box: left on its trip takes it out, no load scan faked
    $five = ($this->b)('INV00005');
    $trip = Deliverylog::whereDate('delivery_date', '<', today())->firstOrFail();
    $tpl = $keep;
    DB::table('tripinvoices')->insert(array_merge($tpl, ['id' => null, 'invoice_id' => $five->id, 'invoice' => 'INV00005', 'deliverylog_id' => $trip->id, 'is_loaded' => false, 'is_delivered' => false]));
    expect(FloorFixes::apply($five->id, 'left_on_trip', $this->admin))->toBe('Left on trip '.$trip->trip_number)
        ->and(Tripinvoice::where('invoice_id', $five->id)->value('is_loaded'))->toBeFalsy()
        ->and(Inventory::onFloor()->pluck('invoice'))->not->toContain('INV00005');
});

it('opens a Missing box issue and closes the count flag', function () {
    $six = ($this->b)('INV00006');
    expect(FloorFixes::apply($six->id, 'missing', $this->admin))->toStartWith('Missing · box issue #');

    expect(Invoiceissue::where('invoice_id', $six->id)->exists())->toBeTrue()
        ->and(CountFlag::where('invoice_id', $six->id)->value('resolved_at'))->not->toBeNull()
        ->and(Inventory::onFloor()->pluck('invoice'))->not->toContain('INV00006');
});

it('lets the Admin put a box with no warehouse in one, and does it again after a Database refresh', function () {
    $seven = ($this->b)('INV00007');
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(WhyOnFloorWidget::class)
        ->assertSee('Why on floor?')->assertSee('No warehouse')
        ->call('pickGroup', 'nowh')->set('toWh', $this->calgary->id)
        ->call('fix', $seven->id, 'warehouse')->assertSet('done.'.$seven->id, 'In Calgary Warehouse');
    expect(Invoice::find($seven->id)->warehouse_id)->toBe($this->calgary->id);

    // the refresh copies the old box again (no warehouse): the kept fix is done again
    Invoice::whereKey($seven->id)->update(['warehouse_id' => null]);
    expect(FloorFixes::reapply())->toBe(1)
        ->and(Invoice::find($seven->id)->warehouse_id)->toBe($this->calgary->id);
});

it('shows Why on floor on both Inventory pages; a warehouse sees and fixes only its own boxes', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Livewire::test(AdminInventory::class)->assertSuccessful()->assertSeeLivewire(WhyOnFloorWidget::class);

    $wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $wh->forceFill(['warehouse_id' => $this->calgary->id])->save();
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($wh);
    Livewire::test(WarehouseInventory::class)->assertSuccessful()->assertSeeLivewire(WhyOnFloorWidget::class);

    $w = Livewire::test(WhyOnFloorWidget::class)->assertSee('Trip over, not loaded')->assertDontSee('Put in warehouse');
    $w->call('fix', ($this->b)('INV00007')->id, 'out'); // no warehouse: not this warehouse's box
    expect(FloorFix::count())->toBe(0);

    $w->call('pickGroup', 'old')->call('fixAll', 'out');
    expect(FloorFix::where('action', 'out')->pluck('code')->all())->toBe(['INV00008']);
    $w->call('pickGroup', 'out')->assertSee('INV00008')->call('undo', FloorFix::value('id'));
    expect(FloorFix::value('undone_at'))->not->toBeNull();
});
