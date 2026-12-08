<?php

use App\Filament\Pages\Scaninvoice;
use App\Filament\Pages\Scanload;
use App\Filament\Resources\Invoiceissues\InvoiceissueResource;
use App\Filament\Shared\Widgets\ModuleBoard;
use App\Models\Boxes\BoxEvent;
use App\Models\Boxissue;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\Holds;
use App\Support\Inventory\FloorReasons;
use App\Support\Warehouses\Routes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    Holds::forget();
    BoxEvents::forget();
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->notHome = Boxissue::create(['issue_type' => 'Hold · customer not home', 'holds_box' => true, 'asked_by' => 'customer']);
    $this->unpaid = Boxissue::create(['issue_type' => 'Hold · unpaid balance', 'holds_box' => true, 'asked_by' => 'consolidator']);
    $this->damaged = Boxissue::where('issue_type', 'Damaged box')->firstOrFail();
});

function holdBox(Invoice $box, Boxissue $type, ?string $until = null): Invoiceissue
{
    return Holds::put($box, $type, User::where('email', 'admin@example.com')->first(), $until, 'Customer called', ['invoiceissue-attachments/a.jpg'], false)->first();
}

it('puts a box on hold with photos only through a type that holds the box', function () {
    $box = Invoice::where('invoice', 'INV00007')->firstOrFail();
    expect(fn () => Holds::put($box, $this->notHome, $this->admin, null, '', [], false))->toThrow(InvalidArgumentException::class)
        ->and(fn () => Holds::put($box, $this->damaged, $this->admin, null, '', ['x.jpg'], false))->toThrow(InvalidArgumentException::class);

    $h = holdBox($box, $this->notHome, today()->addDays(12)->toDateString());
    expect($h->hold_status)->toBe('on')->and($h->attachment_pic)->toBe(['invoiceissue-attachments/a.jpg'])
        ->and(Holds::of($box)?->id)->toBe($h->id)
        ->and(BoxEvent::where('invoice_id', $box->id)->latest('id')->value('title'))->toBe('On hold: Hold · customer not home')
        ->and(Holds::line($h))->toContain('until '.today()->addDays(12)->format('M j'))->toContain('Customer');

    // on the floor for Why on floor, but not planned
    FloorReasons::flush();
    expect(FloorReasons::classify(null)[$box->id])->toBe('hold')
        ->and(Holds::exclude(Invoice::query())->pluck('invoice'))->not->toContain('INV00007');
});

it('refuses a box on hold at Load, and loads it again after Release', function () {
    $tripId = Tripinvoice::where('invoice', 'INV00004')->value('deliverylog_id');
    $h = holdBox(Invoice::where('invoice', 'INV00004')->firstOrFail(), $this->notHome);

    $load = Livewire::test(Scanload::class)->set('data.deliverylog_id', $tripId)->call('scan', 'INV00004')
        ->assertSet('lastStatus', 'danger');
    expect($load->get('lastMessage'))->toStartWith('ON HOLD · do not load')
        ->and($load->instance()->voiceText())->toBe('On hold. Put it aside.')
        ->and(Tripinvoice::where('invoice', 'INV00004')->value('is_loaded'))->toBeFalsy();

    Holds::release($h, $this->admin);
    Livewire::test(Scanload::class)->set('data.deliverylog_id', $tripId)->call('scan', 'INV00004')->assertSet('lastStatus', 'success');
});

it('shows H at Unload for a box on hold', function () {
    $c = Container::firstOrFail();
    $box = Invoice::where('container_id', $c->id)->where('is_verified', false)->firstOrFail();
    holdBox($box, $this->notHome);

    $page = Livewire::test(Scaninvoice::class)->set('data.container_id', $c->id)->call('scan', $box->invoice)->assertSet('lastStatus', 'success');
    expect($page->get('route')['code'])->toBe('H')->and($page->get('lastMessage'))->toStartWith('ON HOLD · put it in H');
});

it('lets only the Admin release a consolidator hold; picked up takes the box out', function () {
    $box = Invoice::where('invoice', 'INV00008')->firstOrFail();
    $h = holdBox($box, $this->unpaid);
    expect(Holds::canRelease($h->load('boxissue'), false))->toBeFalse()->and(Holds::canRelease($h, true))->toBeTrue();

    $seven = holdBox(Invoice::where('invoice', 'INV00007')->firstOrFail(), $this->notHome);
    Holds::release($seven, $this->admin, 'picked');
    expect($seven->fresh()->hold_status)->toBe('picked')
        ->and(\App\Models\Inventory::onFloor()->pluck('invoice'))->not->toContain('INV00007');
});

it('puts on hold from the Box issues board with a photo, then releases and extends there', function () {
    $w = Livewire::test(ModuleBoard::class, ['board' => 'issues', 'resource' => InvoiceissueResource::class])
        ->assertSee('⏸ On hold')->assertSee('⏸ Put on hold')
        ->call('openHold')->set('holdCode', 'INV00007')->set('holdType', $this->notHome->id)->set('holdSet', false)
        ->call('putOnHold')->assertHasErrors('holdPhotos')
        ->set('holdPhotos', [UploadedFile::fake()->image('box.jpg')])->set('holdUntil', today()->addDays(3)->toDateString())
        ->call('putOnHold')->assertHasNoErrors();

    $h = Invoiceissue::where('hold_status', 'on')->sole();
    expect($h->invoice)->toBe('INV00007')->and($h->attachment_pic)->toHaveCount(1);
    Storage::disk('public')->assertExists($h->attachment_pic[0]);

    $w->set('chip', 'hold')->assertSee('ON HOLD')->call('extendHold', $h->id);
    expect($h->fresh()->hold_until->toDateString())->toBe(today()->addDays(10)->toDateString());
    $w->call('releaseHold', $h->id);
    expect($h->fresh()->hold_status)->toBe('released');
});

it('keeps the hold types through a Database refresh and tells the office about holds that end today', function () {
    Holds::rememberTypes();
    Boxissue::query()->update(['holds_box' => false, 'asked_by' => null]);
    expect(Holds::reapplyTypes())->toBe(2)->and(Holds::types()->pluck('issue_type')->all())->toContain('Hold · unpaid balance');

    holdBox(Invoice::where('invoice', 'INV00007')->firstOrFail(), $this->notHome, today()->toDateString());
    $this->artisan('holds:due')->expectsOutputToContain('1 due')->assertSuccessful();
    expect($this->admin->notifications()->count())->toBeGreaterThan(0);
});
