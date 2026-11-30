<?php

use App\Filament\Dev\Pages\DatabaseRefresh;
use App\Filament\Dev\Pages\Health;
use App\Filament\Dev\Pages\Maintenance;
use App\Filament\Dev\Pages\SetupGuide as SetupGuidePage;
use App\Filament\Dev\Pages\SystemStatus;
use App\Filament\Resources\UserResource;
use App\Http\Middleware\SystemOffGate;
use App\Models\Boxes\WhSection;
use App\Models\DevEvent;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Dev\DbRefresh;
use App\Support\Dev\SetupGuide;
use App\Support\Dev\SystemSwitch;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Request;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $this->dev = User::where('email', 'dev@example.com')->firstOrFail();
});

/** What the gate answers for this user on this panel (the middleware itself, no browser session needed). */
function gate(?User $u, string $panel): int
{
    Filament::setCurrentPanel(Filament::getPanel($panel));
    $u ? test()->actingAs($u) : auth()->logout();

    return (new SystemOffGate)->handle(Request::create('/x'), fn () => response('ok'))->getStatusCode();
}

it('gives the Developer panel only to a developer, and hides developers from Admin › Users', function () {
    expect($this->dev->is_developer)->toBeTrue()
        ->and($this->dev->canAccessPanel(Filament::getPanel('dev')))->toBeTrue()
        ->and($this->dev->canAccessPanel(Filament::getPanel('admin')))->toBeTrue()
        ->and($this->admin->canAccessPanel(Filament::getPanel('dev')))->toBeFalse()
        ->and(UserResource::getEloquentQuery()->pluck('email'))->not->toContain('dev@example.com')->toContain('admin@example.com');

    $this->actingAs($this->admin);
    expect(SystemStatus::canAccess())->toBeFalse();

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    foreach ([SystemStatus::class, SetupGuidePage::class, Health::class, Maintenance::class, DatabaseRefresh::class] as $page) {
        expect($page::canAccess())->toBeTrue();
        Livewire::test($page)->assertOk();
    }
    Livewire::test(DatabaseRefresh::class)->assertSee('Sa server lang ito gumagana');

    $this->artisan('dev:reset-password', ['email' => 'dev@example.com'])->assertSuccessful();
    $this->artisan('dev:reset-password', ['email' => 'admin@example.com'])->assertFailed();
});

it('turns the whole system off for everyone but the developer, and on again', function () {
    expect(gate($this->admin, 'admin'))->toBe(200);

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    Livewire::test(SystemStatus::class)->call('ask')->set('reason', '')->call('confirmOff')->assertHasErrors('reason')
        ->set('reason', 'Update sa database')->call('confirmOff')->assertSee('Naka-OFF ang buong system');

    expect(SystemSwitch::isOff())->toBeTrue()
        ->and(gate($this->admin, 'admin'))->toBe(503)
        ->and(gate(User::where('email', 'driver@example.com')->first(), 'delivery'))->toBe(503)
        ->and(gate($this->dev, 'admin'))->toBe(200)
        ->and(gate($this->dev, 'dev'))->toBe(200)
        ->and(DevEvent::where('kind', 'system_off')->exists())->toBeTrue()
        ->and($this->admin->notifications()->count())->toBeGreaterThan(0);

    $this->artisan('system:on')->assertSuccessful();
    expect(SystemSwitch::isOff())->toBeFalse()->and(gate($this->admin, 'admin'))->toBe(200);
});

it('waits for the trips on the road when asked to turn off after today\'s trips', function () {
    $trip = \App\Models\Deliverylog::firstOrFail();
    $trip->forceFill(['taken_at' => now()->subHour(), 'back_at' => null, 'closed_at' => null])->save();
    SystemSwitch::turnOff($this->dev, 'Gabi na update', null, null, true);
    expect(SystemSwitch::isPending())->toBeTrue()->and(SystemSwitch::isOff())->toBeFalse();

    $trip->forceFill(['back_at' => now()])->save();
    expect(SystemSwitch::isOff())->toBeTrue();
    SystemSwitch::turnOn($this->dev);
});

it('finds what is missing and what is wrong in the setup, from the data', function () {
    $wh = $this->admin->warehouse_id;
    WhSection::create(['warehouse_id' => $wh, 'code' => 'B', 'name' => 'Leyte', 'kind' => 'area', 'provinces' => ['Leyte']]);
    WhSection::create(['warehouse_id' => $wh, 'code' => 'C', 'name' => 'Samar', 'kind' => 'area', 'provinces' => ['Samar', 'Leyte']]);
    $main = Logistichub::where('is_company', false)->firstOrFail();
    User::where('email', 'company@example.com')->update(['logistichub_id' => $main->id]);

    $r = SetupGuide::results(true);
    $bad = SetupGuide::problems('bad')->pluck('t')->join(' | ');
    expect($r['sections']['st'])->toBe('bad')->and($r['hubusers']['st'])->toBe('bad')
        ->and($bad)->toContain('Section B at C: parehong may Leyte')->toContain('(co): naka-hub na hindi partner')
        ->and($r['sms']['st'])->toBe('opt')
        ->and(SetupGuide::readyToGoLive())->toBeFalse();

    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs($this->dev);
    Livewire::test(SetupGuidePage::class)->set('tab', 'bad')->assertSee('parehong may Leyte')->call('pick', 'hubusers')->assertSet('tab', 'step')->assertSee('Users ng partner hub');
});

it('does not start a final refresh before the setup is done, and never after it is locked', function () {
    expect(fn () => DbRefresh::start(true, true, $this->dev))->toThrow(RuntimeException::class, 'Hindi pa puwede ang huling refresh');
    \App\Models\AppSetting::put('dev.refresh.locked', true);
    expect(fn () => DbRefresh::start(true, false, $this->dev))->toThrow(RuntimeException::class, 'Naka-lock');
});
