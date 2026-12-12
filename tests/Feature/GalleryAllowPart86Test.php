<?php

use App\Filament\Auth\DeliveryLogin;
use App\Filament\Delivery\Pages\Dashboard;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Deliveries\GalleryPhotos;
use App\Support\Deliveries\OfficeDelivery;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    GalleryPhotos::forget();
    Carbon::setTestNow(today()->setTime(15, 10));
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->office = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill(['taken_at' => today()->setTime(8, 0), 'is_active' => true])->save();
    $this->boxes = Tripinvoice::where('deliverylog_id', $this->trip->id)->where('is_delivered', false)->orderBy('id')->get();
    $this->box = $this->boxes->first();
    $this->actingAs($this->driver);
});

afterEach(fn () => Carbon::setTestNow());

$ms = fn (int $h, int $m, ?Carbon $day = null) => ($day ?? today())->copy()->setTime($h, $m)->getTimestampMs();

it('hides gallery photos until the office allows them', function () use ($ms) {
    Livewire::test(Dashboard::class)
        ->call('scan', $this->box->invoice)->call('startDeliver')
        ->assertDontSee('From gallery')
        ->set('upload', UploadedFile::fake()->image('g.jpg', 800, 600))->call('saveGalleryPhoto', $ms(11, 20))
        ->assertNotified('Gallery photos are off')->assertSet('photos', []);
});

it('lets the driver deliver with gallery photos and the time from the photo, once the office allows it', function () use ($ms) {
    GalleryPhotos::allow($this->trip, $this->office, 'eod', null, 'App logged out, no signal');

    $page = Livewire::test(Dashboard::class)
        ->assertSee('Office allowed gallery photos until 11:59 PM')
        ->call('scan', $this->box->invoice)->call('startDeliver')
        ->assertSee('From gallery')
        ->set('upload', UploadedFile::fake()->image('a.jpg', 800, 600))->call('saveGalleryPhoto', $ms(11, 25))
        ->set('upload', UploadedFile::fake()->image('b.jpg', 800, 600))->call('saveGalleryPhoto', $ms(11, 20))
        ->assertSet('deliveredAt', today()->format('Y-m-d').'T11:20') // the earliest photo
        ->assertSee('Delivered at')->assertSee('· gallery')
        ->call('confirmDelivered')->assertSet('sheet', null);

    $box = $this->box->fresh();
    expect($box->is_delivered)->toBeTruthy()
        ->and($box->delivered_at->format('H:i'))->toBe('11:20')
        ->and($box->delivered_saved_at->format('H:i'))->toBe('15:10')
        ->and(app(TripAssignment::class)->driverUndoMinutesLeft($box, $this->driver))->toBe(30); // counted from the save

    $ev = BoxEvent::where('invoice_id', $box->invoice_id)->where('ref_type', 'gallery_allow')->sole();
    expect($ev->title)->toContain('Gallery photo · allowed by')
        ->and($ev->detail)->toContain('2 photos from the gallery')->toContain('App logged out, no signal');
    expect(GalleryPhotos::used(GalleryPhotos::active($this->trip)))->toBe(1);
});

it('refuses a gallery photo from before the trip left, and a delivery time in the future', function () use ($ms) {
    GalleryPhotos::allow($this->trip, $this->office, '2h', null, 'Other');

    Livewire::test(Dashboard::class)
        ->call('scan', $this->box->invoice)->call('startDeliver')
        ->set('upload', UploadedFile::fake()->image('old.jpg', 800, 600))->call('saveGalleryPhoto', $ms(7, 30))
        ->assertNotified('Not used: this photo is from before the trip')->assertSet('photos', [])
        ->set('upload', UploadedFile::fake()->image('ok.jpg', 800, 600))->call('saveGalleryPhoto', null)
        ->assertSet('deliveredAt', null)
        ->call('confirmDelivered')->assertNotified('When was it delivered? Set “Delivered at”.')
        ->set('deliveredAt', today()->format('Y-m-d').'T18:00')
        ->call('confirmDelivered')->assertNotified('That time has not come yet.');

    expect($this->box->fresh()->is_delivered)->toBeFalsy();
});

it('allows only the picked boxes, and Turn off hides it again', function () use ($ms) {
    [$a, $b] = [$this->boxes[0], $this->boxes[1]];
    GalleryPhotos::allow($this->trip, $this->office, '2h', [$a->id], 'App logged out, no signal');

    expect(GalleryPhotos::forBox($this->trip, $a->id))->not->toBeNull()
        ->and(GalleryPhotos::forBox($this->trip, $b->id))->toBeNull();
    Livewire::test(Dashboard::class)->call('scan', $b->invoice)->call('startDeliver')->assertDontSee('From gallery');

    GalleryPhotos::turnOff($this->trip, $this->office);
    expect(GalleryPhotos::active($this->trip))->toBeNull();
});

it('marks boxes delivered for the driver from the office, with the delivery time', function () {
    $this->actingAs($this->office);
    Storage::disk('public')->put('delivery/x/1.jpg', 'x');

    $n = OfficeDelivery::markForDriver($this->trip, [$this->boxes[0]->id, $this->boxes[1]->id], today()->setTime(11, 20),
        ['delivery/x/1.jpg'], 'Ben Reyes', 'App logged out, no signal', $this->office);

    expect($n)->toBe(2);
    $box = $this->boxes[0]->fresh();
    expect($box->is_delivered)->toBeTruthy()->and($box->delivered_at->format('H:i'))->toBe('11:20')
        ->and(Invoice::find($box->invoice_id)->is_delivered)->toBeTruthy()
        ->and(BoxEvent::where('invoice_id', $box->invoice_id)->where('step', 'office')->sole()->detail)->toContain('received by Ben Reyes');

    expect(fn () => OfficeDelivery::markForDriver($this->trip, [$this->boxes[0]->id], now()->addHour(), ['delivery/x/1.jpg'], null, 'Other', $this->office))
        ->toThrow(DomainException::class);
});

it('makes the old Add Picture deliver the box properly (time, box, history)', function () {
    $this->actingAs($this->office);
    OfficeDelivery::addPicture($this->box, ['delivery/x/2.jpg'], $this->office);

    $box = $this->box->fresh();
    expect($box->is_delivered)->toBeTruthy()->and($box->delivered_at)->not->toBeNull()
        ->and((int) $box->delivered_by)->toBe($this->office->id)
        ->and(Invoice::find($box->invoice_id)->is_delivered)->toBeTruthy()
        ->and(BoxEvent::where('invoice_id', $box->invoice_id)->where('title', 'Delivered with Add Picture')->exists())->toBeTrue();
});

it('keeps the driver signed in for 30 days', function () {
    auth()->logout();
    Filament::setCurrentPanel(Filament::getPanel('delivery'));

    Livewire::test(DeliveryLogin::class)
        ->fillForm(['email' => 'driver@example.com', 'password' => 'password'])
        ->call('authenticate')->assertRedirect();

    $guard = auth()->guard();
    $cookie = $guard->getCookieJar()->queued($guard->getRecallerName());
    expect(auth()->id())->toBe($this->driver->id)
        ->and($cookie)->not->toBeNull()
        ->and($cookie->getExpiresTime())->toBeGreaterThan(now()->addDays(29)->timestamp)->toBeLessThan(now()->addDays(31)->timestamp)
        ->and($this->driver->fresh()->getRememberToken())->not->toBeEmpty();
    auth()->logout();
    $this->get('/delivery/login')->assertSee('30 days');
});
