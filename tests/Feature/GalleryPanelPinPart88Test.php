<?php

use App\Filament\Auth\DeliveryLogin;
use App\Filament\Resources\Deliverylogs\Pages\ListDeliverylogs;
use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Auth\DriverPins;
use App\Support\Deliveries\GalleryPhotos;
use App\Support\Deliveries\OfficeDelivery;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    GalleryPhotos::forget();
    DriverPins::forget();
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->driver->forceFill(['mobile_number' => '0917 123 4567'])->save();
    $this->trip = Deliverylog::firstOrFail();
});

it('shows "Driver can’t use the app?" with Allow gallery photos in the trip panel, only while on the road', function () {
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    // the panel is a slide-over: its content is drawn on its own (the buttons are stubs here)
    $stub = new class
    {
        public function getModalAction(string $name): \Illuminate\Support\HtmlString
        {
            return new \Illuminate\Support\HtmlString('<button>'.$name.'</button>');
        }
    };
    $panel = fn () => view('filament.trips.list.details', ['trip' => $this->trip->fresh(), 'action' => $stub, 'editUrl' => null])->render();

    // Part 142: the actions are registered on the trip panel (checked in the source: outside a page they have no Livewire)
    expect(file_get_contents(app_path('Filament/Tables/TripList.php')))->toContain('GalleryActions::allow()')->toContain('GalleryActions::turnOff()')
        ->and($panel())->not->toContain('Driver can’t use the app?'); // not on the road yet

    $this->trip->forceFill(['taken_at' => now()->subHours(3), 'back_at' => null, 'is_active' => true])->save();
    expect($panel())->toContain('Driver can’t use the app?')->toContain('<button>allowGallery</button>')
        ->not->toContain('Mark delivered for the driver');

    GalleryPhotos::allow($this->trip, User::where('email', 'warehouse@example.com')->firstOrFail(), '2h', null, 'App logged out, no signal');
    expect($panel())->toContain('Gallery photos allowed until')->toContain('<button>turnOffGallery</button>')->not->toContain('Driver can’t use the app?');

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $other = tap(\App\Models\Logistichub::query()->firstOrFail()->replicate()->fill(['hub_name' => 'Zqv other hub']))->save();
    $this->trip->forceFill(['logistichub_id' => $other->id, 'assigned_to' => $other->id])->saveQuietly();
    expect($panel())->not->toContain('Gallery photos allowed until'); // Part 142: partner hubs see it on their own trips only

});

it('has no "Mark delivered for the driver" any more', function () {
    expect(method_exists(OfficeDelivery::class, 'markForDriver'))->toBeFalse();
});

it('remembers the driver after Sign out, and fills in the last email', function () {
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    DriverPins::set($this->driver, '824613');

    Livewire::test(DeliveryLogin::class)
        ->fillForm(['email' => 'driver@example.com', 'password' => 'password'])
        ->call('authenticate')->assertRedirect();
    $jar = app('cookie');
    expect($jar->queued(DriverPins::COOKIE)?->getValue())->toBe((string) $this->driver->id)
        ->and($jar->queued(DriverPins::WHO_COOKIE)?->getValue())->toBe('driver@example.com');

    auth()->logout();
    Livewire::withCookies([DriverPins::COOKIE => (string) $this->driver->id, DriverPins::WHO_COOKIE => 'driver@example.com'])
        ->test(DeliveryLogin::class)->assertSet('mode', 'quick')->assertSee('Hi Dan');
});

it('uses the copy in the phone’s memory when the cookie is gone', function () {
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    DriverPins::set($this->driver, '824613');

    Livewire::test(DeliveryLogin::class)->assertSet('mode', 'password')
        ->call('fromPhone', DriverPins::token($this->driver), '0917 123 4567')
        ->assertSet('mode', 'quick')->assertSet('who', '0917 123 4567')->assertSee('Hi Dan')
        ->call('pinSignIn', '824613')->assertRedirect();
    expect(auth()->id())->toBe($this->driver->id);

    auth()->logout();
    Livewire::test(DeliveryLogin::class)->call('fromPhone', 'not-a-token', null)->assertSet('mode', 'password');
});

it('fills in a remembered email on the password form, and Not Dan? forgets it', function () {
    Filament::setCurrentPanel(Filament::getPanel('delivery'));

    Livewire::withCookies([DriverPins::WHO_COOKIE => 'driver@example.com'])->test(DeliveryLogin::class)
        ->assertSet('data.email', 'driver@example.com')->assertSet('mode', 'password');

    DriverPins::set($this->driver, '824613');
    Livewire::test(DeliveryLogin::class)->call('fromPhone', DriverPins::token($this->driver), null)
        ->call('notMe')->assertSet('mode', 'pin')->assertSet('quickId', null)->assertSet('who', '');
});
