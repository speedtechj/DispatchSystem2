<?php

use App\Filament\Auth\DeliveryLogin;
use App\Filament\Delivery\Pages\Dashboard;
use App\Filament\Delivery\Pages\SetPin;
use App\Models\AppSetting;
use App\Models\DriverPin;
use App\Models\User;
use App\Support\Auth\DriverPins;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    DriverPins::forget();
    Filament::setCurrentPanel(Filament::getPanel('delivery'));
    $this->driver = User::where('email', 'driver@example.com')->firstOrFail();
    $this->driver->forceFill(['mobile_number' => '0917 123 4567'])->save();
    $this->office = User::where('email', 'warehouse@example.com')->firstOrFail();
});

it('refuses easy PINs and keeps only the hash', function () {
    foreach (['123456', '111111', '654321', '123123', '121212', '234567', '12345'] as $bad) {
        expect(DriverPins::weak($bad))->not->toBeNull();
    }
    expect(DriverPins::weak('234567', '0917 123 4567'))->not->toBeNull()
        ->and(DriverPins::weak('824613'))->toBeNull();

    DriverPins::set($this->driver, '824613');
    $row = DriverPin::firstWhere('user_id', $this->driver->id);
    expect($row->pin_hash)->not->toBe('824613')->and(password_verify('824613', $row->pin_hash))->toBeTrue();
});

it('finds the driver by mobile in any format, or by email', function () {
    expect(DriverPins::find('09171234567')?->id)->toBe($this->driver->id)
        ->and(DriverPins::find('+63 917 123 4567')?->id)->toBe($this->driver->id)
        ->and(DriverPins::find('DRIVER@example.com')?->id)->toBe($this->driver->id)
        ->and(DriverPins::find('warehouse@example.com'))->toBeNull(); // not a driver
});

it('signs the driver in with mobile + PIN, then the phone asks only for the PIN', function () {
    DriverPins::set($this->driver, '824613');

    Livewire::test(DeliveryLogin::class)
        ->assertSee('Sign in with PIN')
        ->call('usePin')->assertSet('mode', 'pin')->assertSee('Mobile number or email')
        ->set('who', '0917 123 4567')
        ->call('pinSignIn', '824613')->assertRedirect();

    $guard = auth()->guard();
    expect(auth()->id())->toBe($this->driver->id)
        ->and($guard->getCookieJar()->queued($guard->getRecallerName())?->getExpiresTime())->toBeLessThan(now()->addDays(31)->timestamp)
        ->and(DriverPin::firstWhere('user_id', $this->driver->id)->last_at)->not->toBeNull();

    auth()->logout();
    Livewire::withCookie(DriverPins::COOKIE, (string) $this->driver->id)->test(DeliveryLogin::class)
        ->assertSet('mode', 'quick')->assertSee('Hi Dan')->assertSee('Not Dan?')
        ->call('pinSignIn', '824613')->assertRedirect();
    expect(auth()->id())->toBe($this->driver->id);
});

it('counts wrong PINs and locks for 15 minutes after 5, until the office unlocks', function () {
    DriverPins::set($this->driver, '824613');
    $page = Livewire::test(DeliveryLogin::class)->call('usePin')->set('who', 'driver@example.com');

    $page->call('pinSignIn', '000001')->assertSet('pinError', 'Wrong PIN · 4 tries left.');
    foreach (range(1, 3) as $i) {
        $page->call('pinSignIn', '000001');
    }
    $page->call('pinSignIn', '000001')->assertSee('Too many tries');
    $page->call('pinSignIn', '824613')->assertSee('Too many tries'); // even the right PIN waits
    expect(auth()->check())->toBeFalse()
        ->and(DriverPins::status($this->driver)['kind'])->toBe('locked');

    DriverPins::unlock($this->driver, $this->office);
    $page->call('pinSignIn', '824613')->assertRedirect();
    expect(auth()->id())->toBe($this->driver->id);
});

it('asks once after signing in, and the driver sets a PIN typed twice', function () {
    $this->actingAs($this->driver);
    Livewire::test(Dashboard::class)->assertSee('Sign in faster next time?')
        ->call('pinLater')->assertDontSee('Sign in faster next time?');

    Livewire::test(SetPin::class)
        ->call('save', '824613', '824614')->assertSet('error', 'The two PINs are not the same. Try again.')
        ->call('save', '123456', '123456')->assertSet('error', 'Too easy to guess. Pick other numbers.')
        ->call('save', '824613', '824613')->assertRedirect(Dashboard::getUrl());

    expect(DriverPins::hasPin($this->driver))->toBeTrue();
    Livewire::test(Dashboard::class)->assertDontSee('Sign in faster next time?');
});

it('PIN only: hides email and password, and a reset gives the office a one-time code', function () {
    DriverPins::drivers()->get()->each(fn ($u) => DriverPins::set($u, '824613'));
    AppSetting::put('driver.sign_in', 'pin_only');

    Livewire::test(DeliveryLogin::class)->assertSet('mode', 'pin')->assertDontSee('Use email and password')
        ->call('authenticate')->assertHasErrors();

    $code = DriverPins::reset($this->driver, $this->office);
    expect($code)->toMatch('/^\d{6}$/')->and(DriverPins::hasPin($this->driver))->toBeFalse();

    Livewire::test(DeliveryLogin::class)->set('who', '09171234567')->call('pinSignIn', $code)
        ->assertRedirect(SetPin::getUrl());
    expect(auth()->id())->toBe($this->driver->id)->and(session('pin.must_set'))->toBeTrue();

    // the code works once
    auth()->logout();
    Livewire::test(DeliveryLogin::class)->set('who', '09171234567')->call('pinSignIn', $code)
        ->assertSet('pinError', 'Wrong mobile number, email or PIN.');
});

it('lists drivers without a PIN, and warns about shared mobiles', function () {
    expect(DriverPins::withoutPin()->pluck('id'))->toContain($this->driver->id);

    $other = $this->driver->replicate()->fill(['email' => 'driver2@example.com', 'first_name' => 'Jun', 'remember_token' => null]);
    $other->save();
    expect(DriverPins::mobileProblems([$this->driver])[$this->driver->id] ?? null)->toBe('Same mobile as Jun '.\App\Support\People\People::nice($other->last_name))
        ->and(DriverPins::find('09171234567'))->toBeNull(); // two drivers share it: email only
});

it('signs a driver out of every phone', function () {
    $this->driver->forceFill(['remember_token' => 'old-token'])->save();
    DriverPins::signOutEverywhere($this->driver, $this->office);

    expect($this->driver->fresh()->remember_token)->not->toBe('old-token')
        ->and(DriverPins::history($this->driver)->first())->toContain('Signed out of all phones')->toContain('by ');
});
