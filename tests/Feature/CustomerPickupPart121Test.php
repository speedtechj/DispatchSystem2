<?php

use App\Filament\Scan\Pages\CustomerPickup as ScanPickup;
use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Pickups\CustomerPickup;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\Holds;
use App\Support\Pickups\CustomerPickups;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 121 (boards 151–151d): customer pickup at a warehouse or partner hub, no trip. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('local');
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->wh = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->co = User::where('email', 'company@example.com')->firstOrFail();
    // one customer with two boxes, both off the container and on no trip
    $this->b7 = Invoice::where('invoice', 'INV00007')->firstOrFail();
    $this->b8 = Invoice::where('invoice', 'INV00008')->firstOrFail();
    Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->update(['set_key' => 'set-121', 'receiver_name' => 'Ana Ramos', 'is_assigned' => false, 'is_verified' => true]);
    $this->place = CustomerPickups::placeOf($this->wh);
    $this->sig = 'data:image/png;base64,'.base64_encode(base64_decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMB/6XqZ1sAAAAASUVORK5CYII='));
});

it('marks a customer for pickup, keeps the boxes off trips, and unmarks', function () {
    expect($this->place['type'])->toBe('warehouse');
    $n = CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh, 'Called, coming Saturday');
    expect($n)->toBe(2)
        ->and(Holds::exclude(Invoice::query())->pluck('id')->all())->not->toContain($this->b7->id)->not->toContain($this->b8->id)
        ->and(CustomerPickups::waitingList($this->place)->first()['boxes'])->toBe(2)
        ->and(CustomerPickups::stateOf($this->b7->fresh(), $this->place))->toBe('here');

    // marking again does nothing
    expect(CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id])->get(), $this->place, $this->wh))->toBe(0);

    CustomerPickups::unmark(CustomerPickups::waitingOf($this->b7), $this->wh);
    expect(Holds::exclude(Invoice::query())->pluck('id')->all())->toContain($this->b7->id)->not->toContain($this->b8->id);
});

it('opens Customer pickups in Admin, Warehouse and the partner hub panel, and marks from the page', function () {
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(\App\Filament\Warehouse\Pages\CustomerPickups::class)->assertOk()->assertSee('Customer pickups')
        ->callAction('mark', data: ['box' => $this->b7->id, 'boxes' => [$this->b7->id, $this->b8->id], 'note' => 'coming Saturday'])
        ->assertHasNoActionErrors()->assertSee('Ana Ramos')->call('setTab', 'released')->assertOk();
    expect(CustomerPickup::where('state', 'waiting')->count())->toBe(2);

    $this->actingAs($this->co);
    Filament::setCurrentPanel(Filament::getPanel('company'));
    Livewire::test(\App\Filament\Company\Pages\CustomerPickups::class)->assertOk()->assertDontSee('Ana Ramos'); // not their place

    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(\App\Filament\Pages\CustomerPickups::class)->assertOk()->assertSee('Ana Ramos')->assertSee('Where: All');
});

it('releases in the Scan app: scan + picture each box, ID, photos, signature → delivered, and the receipt is filled', function () {
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh);
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('scan'));

    $page = Livewire::test(ScanPickup::class)->assertOk()->assertSee('Ana Ramos')
        ->call('openCustomer', $this->b7->id)->assertSet('screen', 'scan')->assertSet('customerBox', $this->b7->id)
        ->call('scanBox', 'INV00001')->assertSet('msg.tone', 'bad')                    // not her box
        ->call('scanBox', 'INV00007')->assertSet('msg.tone', 'ok')->call('photoQueued', $this->b7->id)
        ->call('toProof')->assertSet('screen', 'scan')                                  // INV00008 not scanned yet
        ->call('scanBox', 'INV00008')->call('photoQueued', $this->b8->id)->call('setCond', $this->b8->id, 'damaged')
        ->call('toProof')->assertSet('screen', 'proof')
        ->call('release')->assertHasErrors(['pickedBy', 'idType', 'idLast4', 'idPhoto', 'personPhoto', 'signature']);

    $page->set('pickedBy', 'Ben Ramos')->set('relationship', 'Family')->set('idType', 'Passport')->set('idLast4', '4821')
        ->set('idShot', UploadedFile::fake()->image('id.jpg'))->call('addIdShot')
        ->set('personShot', UploadedFile::fake()->image('p.jpg'))->call('addPersonShot')
        ->set('signature', $this->sig)
        ->call('release')->assertHasNoErrors()->assertSet('screen', 'done')->assertSee('2 boxes released');

    expect($this->b7->fresh()->is_delivered)->toBeTrue()->and($this->b8->fresh()->is_delivered)->toBeTrue()
        ->and(CustomerPickup::where('state', 'released')->count())->toBe(2)
        ->and(BoxEvent::where('invoice_id', $this->b7->id)->where('step', 'deliver')->where('title', 'like', 'Picked up at%')->exists())->toBeTrue();

    $fill = CustomerPickups::receiptFill($this->b8->fresh());
    expect($fill['name'])->toBe('Ben Ramos')->and($fill['id_number'])->toBe('•••• 4821')->and($fill['damaged'])->toBeTrue()
        ->and($fill['stamp'])->toStartWith('PICKED UP AT')->and($fill['sig'])->toStartWith('data:image/png');

    // as the receipt controller does: the driver, assistant and truck lines replaced (array_merge, not +)
    $html = view('invoices.pdfinvoice', array_merge(\App\Http\Controllers\InvoiceController::receiptData($this->b7->fresh()), [
        'driver' => (object) ['full_name' => 'Customer pickup'], 'leadman' => (object) ['full_name' => '—'],
        'truck' => (object) ['plate_no' => '—'], 'signed' => CustomerPickups::receiptFill($this->b7->fresh())]))->render();
    expect($html)->toContain('PICKED UP AT')->toContain('Customer pickup')->toContain('Passport')->toContain('Ben Ramos');

    // the plain delivery receipt has no stamp
    $plain = view('invoices.pdfinvoice', \App\Http\Controllers\InvoiceController::receiptData(Invoice::where('invoice', 'INV00001')->first()))->render();
    expect($plain)->not->toContain('PICKED UP AT');

    // the proof is for the office and this warehouse only
    $rel = \App\Models\Pickups\CustomerPickupRelease::firstOrFail();
    $this->get(route('pickups.proof', ['release' => $rel->id, 'what' => 'id']))->assertOk();
    $this->actingAs($this->co)->get(route('pickups.proof', ['release' => $rel->id, 'what' => 'id']))->assertForbidden();
});

it('releases at a partner hub: the hub box is delivered on its hub row', function () {
    $hub = Logistichub::findOrFail($this->co->logistichub_id);
    $box = Invoice::where('invoice', 'INV00011')->firstOrFail();
    // the box came to the hub on a trip from the warehouse
    $t = Tripinvoice::create(['invoice' => $box->invoice, 'invoice_id' => $box->id, 'deliverylog_id' => \App\Models\Deliverylog::firstOrFail()->id, 'is_loaded' => true, 'logistichub_id' => $hub->id]);
    $place = CustomerPickups::placeOf($this->co);
    expect($place)->toBe(['type' => 'hub', 'id' => $hub->id])->and(CustomerPickups::stateOf($box, $place))->toBe('here');

    $rel = CustomerPickups::release($place, [$box->id => 'good'], ['picked_by' => 'Elmer Sy', 'relationship' => 'Receiver', 'id_type' => 'UMID', 'id_last4' => '1234'], $this->co);
    expect($rel->boxes)->toBe(1)->and($t->fresh()->is_delivered)->toBeTrue()->and($box->fresh()->is_delivered)->toBeTrue()
        ->and(CustomerPickup::where('invoice_id', $box->id)->value('note'))->toBe('Walk-in');

    // a box not here cannot be released
    $far = Invoice::where('invoice', 'INV00012')->firstOrFail();
    expect(fn () => CustomerPickups::release($place, [$far->id => 'good'], ['picked_by' => 'X', 'relationship' => 'Other', 'id_type' => 'UMID', 'id_last4' => '9999'], $this->co))
        ->toThrow(InvalidArgumentException::class);
});

it('prints the receipt before the pickup from Waiting: stamped FOR PICKUP, lines blank (Part 121d, board 151e)', function () {
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh, 'Coming Saturday');
    $p = CustomerPickup::where('state', 'waiting')->orderBy('id')->firstOrFail();

    $pages = \App\Http\Controllers\PickupReceiptController::waitingPages($p);
    expect($pages)->toHaveCount(2)
        ->and($pages[0])->toContain('FOR PICKUP AT')->toContain('Customer pickup')->toContain('For customer pickup at')->toContain('Coming Saturday')
        ->not->toContain('PICKED UP AT')->not->toMatch('/name="sixside"\s+checked/');

    // the office page shows the button; another place may not print it
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(\App\Filament\Warehouse\Pages\CustomerPickups::class)->assertSee(route('pickups.waiting-receipt', ['pickup' => $p->id]), false);
    $this->actingAs($this->co)->get(route('pickups.waiting-receipt', ['pickup' => $p->id]))->assertForbidden();
});

it('lets Admin pick a warehouse or a partner hub, not the company’s own hub (Part 121e)', function () {
    $own = Logistichub::where('is_company', false)->firstOrFail();
    $partner = Logistichub::where('is_company', true)->firstOrFail();
    $keys = array_keys(CustomerPickups::places());
    expect($keys)->toContain('warehouse:'.$this->wh->warehouse_id)->toContain('hub:'.$partner->id)->not->toContain('hub:'.$own->id);

    // marked by Admin for the warehouse: the warehouse panel sees it
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id])->get(), ['type' => 'warehouse', 'id' => (int) $this->wh->warehouse_id], $this->admin);
    expect(CustomerPickups::waitingList(CustomerPickups::placeOf($this->wh))->count())->toBe(1);
});

it('counts the box scanned to find the customer: camera first, no Start step (Part 121g, board 152)', function () {
    CustomerPickups::mark(Invoice::whereIn('id', [$this->b7->id, $this->b8->id])->get(), $this->place, $this->wh);
    $this->actingAs($this->wh);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $page = Livewire::test(ScanPickup::class)->assertOk()->assertSee('Scan a box of the customer')
        ->call('scanCode', 'INV00008')->assertSet('customerBox', $this->b8->id)->assertSet('screen', 'scan')
        ->assertSee('box 1 of 2')->assertSee('Take picture');
    expect($page->get('picked')[$this->b8->id]['scanned'])->toBeTrue()
        ->and($page->get('picked')[$this->b7->id]['scanned'])->toBeFalse();
    $page->call('scanCode', 'INV00007')->assertSee('box 2 of 2')->call('backToList')->assertSet('customerBox', null);
});
