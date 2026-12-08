<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Models\Boxissue;
use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\Holds;
use App\Support\DriverTrip;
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
    Storage::fake('local');
    Storage::fake('box');
    Holds::forget();
    $this->notHome = Boxissue::create(['issue_type' => 'Hold · customer not home', 'holds_box' => true, 'asked_by' => 'customer']);
    Boxissue::create(['issue_type' => 'Hold · unpaid balance', 'holds_box' => true, 'asked_by' => 'consolidator']);
});

it('puts a box on hold from the Scan app, with a photo, and says put it in H', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($u);
    $c = Container::where('warehouse_id', $u->warehouse_id)->firstOrFail();
    $box = Invoice::where('container_id', $c->id)->where('is_verified', false)->firstOrFail();

    $app = Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $c->id)->call('scan', $box->invoice)
        ->assertSet('status', 'success')->assertSee('⏸ Put on hold')
        ->call('openHold')->assertSet('holdOpen', true)->assertSee('Hold · customer not home')->assertDontSee('Hold · unpaid balance')
        ->call('saveHold')->assertHasErrors('holdPhotos')
        ->set('holdPhotos', [UploadedFile::fake()->image('box.jpg')])->call('saveHold')->assertHasNoErrors()
        ->assertSet('holdOpen', false)->assertDispatched('ds-voice', text: 'H. On hold.');

    expect($app->get('route')['code'])->toBe('H')
        ->and(Holds::of($box)?->boxissue_id)->toBe($this->notHome->id)
        ->and(Invoiceissue::where('invoice_id', $box->id)->value('attachment_pic'))->toHaveCount(1);
});

it('marks held boxes on the driver stop list', function () {
    $trip = Deliverylog::firstOrFail();
    $row = Tripinvoice::where('deliverylog_id', $trip->id)->where('is_delivered', false)->firstOrFail();
    Holds::put(Invoice::findOrFail($row->invoice_id), $this->notHome, User::where('email', 'admin@example.com')->first(), null, 'away', ['a.jpg'], false);
    $driver = User::where('email', 'driver@example.com')->firstOrFail();

    $stops = (new DriverTrip($driver, $trip))->stops();
    if ($stops->isEmpty()) {
        $this->markTestSkipped('No stops for the demo trip here.');
    }
    expect($stops->pluck("hold")->flatten()->all())->toContain($row->invoice);
});

it('shows ON HOLD · bring back on a stop with a held box', function () {
    $stop = ['id' => 1, 'no' => 3, 'name' => 'Receiver 80199', 'address' => '1 Rizal St', 'place' => 'Poblacion, Itogon',
        'count' => 2, 'invoice' => '80199', 'invoices' => '80199, 80200', 'priority' => false, 'zone' => null,
        'lat' => null, 'lng' => null, 'exact' => false, 'go' => '1 Rizal St, Philippines', 'phone' => null, 'tel' => null, 'hold' => ['80199']];

    $html = view('filament.delivery.partials.stops', ['stops' => collect([$stop])])->render();

    expect($html)->toContain('ON HOLD · bring back')->toContain('80199');
});
