<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Models\Boxissue;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\User;
use App\Support\Boxes\Holds;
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
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->notHome = Boxissue::create(['issue_type' => 'Hold · customer not home', 'holds_box' => true, 'asked_by' => 'customer']);
    $container = Container::where('warehouse_id', $this->user->warehouse_id)->firstOrFail();
    $this->box = Invoice::where('container_id', $container->id)->where('is_verified', false)->firstOrFail();
    $this->lw = Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $container->id)->call('scan', $this->box->invoice)->assertSet('status', 'success');
});

it('puts on hold with photos from the big camera, one at a time, up to 5, and can remove one', function () {
    $lw = $this->lw->call('openHold')->assertSet('holdOpen', true)
        ->assertSee('📷 Take photo (0/5)')->assertSee('Big camera, same as Unload')->assertSeeHtml('dsTakePhoto');

    foreach (range(1, 6) as $i) {
        $lw->set('holdShot', UploadedFile::fake()->image("h{$i}.jpg"))->call('addHoldShot');
    }
    $lw->assertCount('holdPhotos', 5)->assertSet('holdShot', null)->assertDontSee('📷 Take photo (5/5)');

    $lw->call('removeHoldPhoto', 0)->assertCount('holdPhotos', 4)->assertSee('📷 Take photo (4/5)');

    $lw->set('holdType', $this->notHome->id)->call('saveHold')->assertHasNoErrors();
    $h = Invoiceissue::where('invoice_id', $this->box->id)->where('hold_status', 'on')->sole();
    expect($h->attachment_pic)->toHaveCount(4);
});

it('still asks for at least one photo, and a non-image is refused', function () {
    $this->lw->call('openHold')->set('holdType', $this->notHome->id)->call('saveHold')->assertHasErrors('holdPhotos');
    $this->lw->set('holdShot', UploadedFile::fake()->create('a.pdf', 10, 'application/pdf'))->call('addHoldShot')
        ->assertHasErrors('holdShot')->assertCount('holdPhotos', 0);
});

it('uses the same camera in chat (camera or gallery) and in the Driver app', function () {
    $js = file_get_contents(resource_path('js/photo-camera.js'));
    expect($js)->toContain('window.dsTakePhoto')->toContain('opts.note')->toContain('sharp: true');
    expect(file_get_contents(public_path('js/app/photo-camera.js')))->toBe($js);

    $chat = file_get_contents(resource_path('views/filament/chat/phone.blade.php'));
    expect($chat)->toContain('camera()')->toContain('Choose from gallery')->toContain('x-ref="gal"');
    expect(file_get_contents(resource_path('views/filament/chat/head.blade.php')))->toContain('async camera()')->toContain('dsTakePhoto');

    $driver = file_get_contents(resource_path('views/filament/delivery/pages/driver-app.blade.php'));
    expect($driver)->toContain('window.dsTakePhoto')->toContain('The house, the box at the door, the receiver');
});
