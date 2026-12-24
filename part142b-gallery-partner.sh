#!/usr/bin/env bash
#
# Dispatch System — Part 142b: Gallery photos for partner hubs
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part142b-gallery-partner.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/GalleryActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/GalleryActions.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Support\Deliveries\GalleryPhotos;
use App\Support\Deliveries\OfficeDelivery;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\Radio;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Utilities\Get;
use Illuminate\Support\Facades\Auth;

/**
 * Part 86/88 (board 122): "Allow gallery photos" and "Turn off" for a trip, when the driver calls
 * (the app logged out or had no signal). On the Edit trip page and in the trip's panel in Trips.
 */
class GalleryActions
{
    /** Admin and Warehouse, and (Part 142, board 167) partner hubs and company hubs for their own trips, while the trip is on the road. */
    public static function canHelp(): bool
    {
        return GalleryPhotos::ready() && in_array(Filament::getCurrentPanel()?->getId(), ['admin', 'warehouse', 'company'], true);
    }

    /** Part 142: in the company page only the trips of the person's own hub (made by it, or delivered by it). */
    public static function ownsTrip(?Deliverylog $trip): bool
    {
        if (! $trip) {
            return false;
        }
        if (Filament::getCurrentPanel()?->getId() !== 'company') {
            return true;
        }
        $hub = Auth::user()?->logistichub_id;

        return $hub && in_array((int) $hub, [(int) $trip->logistichub_id, (int) $trip->assigned_to], true);
    }

    public static function onTheRoad(?Deliverylog $trip): bool
    {
        return $trip && (bool) $trip->is_active && $trip->taken_at && ! $trip->back_at;
    }

    /** The trip's panel shows the box, or the yellow bar when it is on. */
    public static function show(?Deliverylog $trip): bool
    {
        return static::canHelp() && static::onTheRoad($trip) && static::ownsTrip($trip);
    }

    public static function allow(): Action
    {
        return Action::make('allowGallery')
            ->label('🖼 Allow gallery photos')->color('warning')
            ->visible(fn (Deliverylog $record) => static::show($record) && ! GalleryPhotos::active($record))
            ->modalHeading(fn (Deliverylog $record) => 'Allow gallery photos · Trip '.$record->trip_number.(($d = OfficeDelivery::driverOf($record)) ? ' · '.$d->first_name : ''))
            ->modalDescription('For when the driver called: the app logged out or had no signal, and the photos were taken with the phone camera.')
            ->schema(fn (Deliverylog $record) => [
                Radio::make('length')->label('For how long')->options(GalleryPhotos::LENGTHS)->default('eod')->inline()->required(),
                Radio::make('which')->label('Boxes')->options(['all' => 'All boxes of the trip ('.count(OfficeDelivery::options($record)).' left)', 'pick' => 'Pick boxes…'])
                    ->default('all')->inline()->required()->live(),
                CheckboxList::make('boxes')->label('Which boxes')->options(fn () => OfficeDelivery::options($record))
                    ->searchable()->columns(2)->visible(fn (Get $get) => $get('which') === 'pick')->required(fn (Get $get) => $get('which') === 'pick'),
                Select::make('why')->label('Why')->options(array_combine(GalleryPhotos::REASONS, GalleryPhotos::REASONS))
                    ->default(GalleryPhotos::REASONS[0])->required()->live(),
                TextInput::make('other')->label('Say why')->maxLength(140)
                    ->visible(fn (Get $get) => $get('why') === 'Other')->required(fn (Get $get) => $get('why') === 'Other'),
            ])
            ->modalSubmitActionLabel('Allow')
            ->action(function (array $data, Deliverylog $record): void {
                if (! static::show($record)) {
                    return;
                }
                $why = $data['why'] === 'Other' ? (trim((string) ($data['other'] ?? '')) ?: 'Other') : $data['why'];
                $a = GalleryPhotos::allow($record, Auth::user(), $data['length'], $data['which'] === 'pick' ? ($data['boxes'] ?? []) : null, $why);
                Notification::make()->title('Gallery photos allowed until '.$a->until->format('g:i A'))->body('The driver sees “From gallery” in Proof of delivery.')->success()->send();
            });
    }

    public static function turnOff(): Action
    {
        return Action::make('turnOffGallery')
            ->label('Turn off')->color('gray')
            ->visible(fn (Deliverylog $record) => static::canHelp() && static::ownsTrip($record) && GalleryPhotos::active($record) !== null)
            ->requiresConfirmation()->modalHeading('Turn off gallery photos?')
            ->modalDescription('The driver goes back to the camera only.')
            ->action(function (Deliverylog $record): void {
                if (! static::canHelp() || ! static::ownsTrip($record)) {
                    return;
                }
                GalleryPhotos::turnOff($record, Auth::user());
                Notification::make()->title('Gallery photos turned off')->success()->send();
            });
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripDeliveryActions.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripDeliveryActions.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Shared\Trips;

use Filament\Actions\Action;

/**
 * Part 86 (board 122): on the Edit trip page, for the office (Admin and Warehouse) when the driver calls:
 * "Allow gallery photos" and "Turn off". Part 88: "Mark delivered for the driver" was taken out
 * (the driver delivers in the app, always with proof of delivery).
 */
trait TripDeliveryActions
{
    protected function officeCanHelpDriver(): bool
    {
        return GalleryActions::canHelp() && GalleryActions::ownsTrip($this->record ?? null); // Part 142
    }

    /** @return Action[] */
    protected function driverHelpActions(): array
    {
        if (! $this->officeCanHelpDriver()) {
            return [];
        }

        return [GalleryActions::allow()->record($this->record), GalleryActions::turnOff()->label('Turn off gallery photos')->record($this->record)];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Deliveries/GalleryPhotos.php
mkdir -p 'app/Support/Deliveries'
cat > 'app/Support/Deliveries/GalleryPhotos.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Deliveries;

use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\GalleryAllow;
use App\Models\User;
use Carbon\CarbonInterface;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;

/**
 * Part 86 (board 122): gallery photos in the Driver app are hidden. The office turns them on for one
 * trip (all boxes or some), for 2 hours or until the end of the day, when the driver calls: the app
 * logged out or had no signal, and the photos were taken with the phone's own camera.
 */
class GalleryPhotos
{
    public const REASONS = [
        'App logged out, no signal',
        'The app would not open',
        'Phone camera only',
        'Other',
    ];

    public const LENGTHS = ['2h' => '2 hours', 'eod' => 'Until end of today'];

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('gallery_allows');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    /** The allow that is on now for this trip (null when gallery photos are hidden). */
    public static function active(?Deliverylog $trip): ?GalleryAllow
    {
        if (! $trip || ! static::ready()) {
            return null;
        }

        return GalleryAllow::with('allowedBy')->where('deliverylog_id', $trip->getKey())
            ->whereNull('ended_at')->where('until', '>', now())->latest('id')->first();
    }

    /** The allow that lets the driver use gallery photos for this box of the trip. */
    public static function forBox(?Deliverylog $trip, int $tripinvoiceId): ?GalleryAllow
    {
        $allow = static::active($trip);

        return $allow && $allow->allowsBox($tripinvoiceId) ? $allow : null;
    }

    public static function until(string $length): CarbonInterface
    {
        return $length === '2h' ? now()->addHours(2) : now()->endOfDay()->startOfMinute();
    }

    /** @param  int[]|null  $boxIds  null = every box of the trip */
    public static function allow(Deliverylog $trip, User $by, string $length, ?array $boxIds, string $why): GalleryAllow
    {
        static::turnOff($trip, $by);

        return GalleryAllow::create([
            'deliverylog_id' => $trip->getKey(),
            'boxes' => $boxIds ? array_values(array_map('intval', $boxIds)) : null,
            'until' => static::until($length),
            'reason' => mb_substr(trim($why) ?: 'Other', 0, 160),
            'allowed_by' => $by->getKey(),
        ]);
    }

    public static function turnOff(Deliverylog $trip, User $by): int
    {
        if (! static::ready()) {
            return 0;
        }

        return GalleryAllow::where('deliverylog_id', $trip->getKey())->whereNull('ended_at')->where('until', '>', now())
            ->update(['ended_at' => now(), 'ended_by' => $by->getKey(), 'updated_at' => now()]);
    }

    /** The earliest "Delivered at": when the trip left (or the start of today when it was never taken). */
    public static function earliest(?Deliverylog $trip): CarbonInterface
    {
        return $trip?->taken_at ? Carbon::parse($trip->taken_at) : today();
    }

    /** Why this time can't be the delivery time (null = fine). */
    public static function badTime(?CarbonInterface $at, ?Deliverylog $trip): ?string
    {
        if (! $at) {
            return 'When was it delivered? Set “Delivered at”.';
        }
        if ($at->lt(static::earliest($trip)->copy()->startOfMinute())) {
            return 'Too early: the trip left at '.static::earliest($trip)->format('M j, g:i A').'.';
        }
        if ($at->gt(now()->addMinute())) {
            return 'That time has not come yet.';
        }

        return null;
    }

    /** "by Jay · App logged out, no signal · all boxes" */
    public static function line(GalleryAllow $a): string
    {
        return collect([
            $a->allowedBy ? 'by '.(($h = $a->allowedBy->logistichub) && ! $a->allowedBy->is_admin && $a->allowedBy->panelcategory?->code === 'co' ? $h->hub_name.' · ' : '').\App\Support\People\People::name($a->allowedBy) : null, // Part 142: a partner hub shows its hub
            $a->reason,
            $a->boxes === null ? 'all boxes' : count($a->boxes).' '.str('box')->plural(count($a->boxes)),
        ])->filter()->join(' · ');
    }

    /** How many boxes were delivered with gallery photos under this allow. */
    public static function used(GalleryAllow $a): int
    {
        return BoxEvent::query()->where('ref_type', 'gallery_allow')->where('ref_id', $a->getKey())->count();
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/GalleryPanelPinPart88Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/GalleryPanelPinPart88Test.php' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/GalleryPartnerPart142Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/GalleryPartnerPart142Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Shared\Trips\GalleryActions;
use App\Models\Deliverylog;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 142 (board 167): partner hubs and company hubs can allow gallery photos, only for their own trips on the road. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill(['taken_at' => now()->subHour(), 'is_active' => true, 'back_at' => null])->saveQuietly();
    $this->hubUser = User::query()->whereNotNull('logistichub_id')->firstOrFail();
    Filament::setCurrentPanel(Filament::getPanel('company'));
});

it('shows for a trip of the person\'s own hub on the company page', function () {
    $this->trip->forceFill(['assigned_to' => $this->hubUser->logistichub_id])->saveQuietly();
    $this->actingAs($this->hubUser);
    expect(GalleryActions::canHelp())->toBeTrue()->and(GalleryActions::show($this->trip))->toBeTrue();
});

it('does not show for a trip of another hub on the company page', function () {
    $other = tap(\App\Models\Logistichub::query()->firstOrFail()->replicate()->fill(['hub_name' => 'Zqv other hub']))->save();
    $this->trip->forceFill(['logistichub_id' => $other->id, 'assigned_to' => $other->id])->saveQuietly();
    $this->actingAs($this->hubUser);
    expect(GalleryActions::show($this->trip))->toBeFalse();
});

it('still shows on the warehouse page for any trip on the road', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $other = tap(\App\Models\Logistichub::query()->firstOrFail()->replicate()->fill(['hub_name' => 'Zqv other hub']))->save();
    $this->trip->forceFill(['logistichub_id' => $other->id, 'assigned_to' => $other->id])->saveQuietly();
    $this->actingAs($this->hubUser);
    expect(GalleryActions::show($this->trip))->toBeTrue();
});
DISPATCH_FILE_END_4

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="GalleryPartnerPart142Test|GalleryPanelPinPart88Test|GalleryAllowPart86Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
