#!/usr/bin/env bash
#
# Dispatch System — Part 107d: test fix (second truck)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part107d-test-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- tests/Feature/TripHealthPart107Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TripHealthPart107Test.php' <<'DISPATCH_FILE_END_0'
<?php

use App\Filament\Shared\Widgets\TripHealthWidget;
use App\Models\Deliverylog;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\TripFlow;
use App\Support\Trips\TripHealth;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
});

/** Part 107 (board 141) */
it('warns about a truck with two open trips and releases the old one so the next shows', function () {
    $next = Deliverylog::create(['truck_id' => $this->trip->truck_id, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $s = TripHealth::stacked(null)->firstWhere('truck', $this->trip->truck_id);
    expect($s)->not->toBeNull()->and($s['n'])->toBe(2)->and($s['oldest']->id)->toBe($this->trip->id)->and($s['waiting'])->toBe([(string) $next->trip_number]);

    Livewire::test(TripHealthWidget::class)->assertSee('more than one open trip')->assertSee('Release truck…')->assertSee($next->trip_number)
        ->call('release', $this->trip->id, 'nope')->call('release', $this->trip->id, 'done');
    expect((bool) $this->trip->fresh()->is_active)->toBeFalse()->and($this->trip->fresh()->release_reason)->toBe('done')
        ->and(TripHealth::stacked(null)->firstWhere('truck', $this->trip->truck_id))->toBeNull();
});

it('lists open trips with no crew and none when all is fine', function () {
    $bare = Deliverylog::create(['truck_id' => null, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    expect(TripHealth::noCrew(null)->pluck('id')->all())->toContain($bare->id);
    Livewire::test(TripHealthWidget::class)->assertSee('no crew')->assertSee('Pick crew');

    $bare->update(['is_active' => false]);
    if (TripFlow::ready()) {
        TripFlow::crew($this->trip);
    }
    expect(TripHealth::noCrew(null)->pluck('id')->all())->not->toContain($bare->id);
});

it('flags a trip crew of another hub for the hub', function () {
    if (! TripFlow::ready()) {
        $this->markTestSkipped('trip crew not set up');
    }
    $other = \App\Models\Logistichub::where('id', '!=', $this->trip->logistichub_id)->value('id');
    if (! $other) {
        $h = \App\Models\Logistichub::findOrFail($this->trip->logistichub_id)->replicate();
        $h->save();
        $other = $h->id;
    }
    $far = User::where('email', 'driver@example.com')->firstOrFail()->replicate()->fill(['email' => 'far107@example.com', 'logistichub_id' => $other, 'is_active' => true]);
    $far->save();
    TripCrew::create(['deliverylog_id' => $this->trip->id, 'user_id' => $far->id]);
    expect(collect(TripHealth::otherHub((int) $this->trip->logistichub_id))->where('kind', 'trip')->pluck('id')->all())->toContain($this->trip->id);
});

/** Part 107b/c: two trucks with stacked trips (the 500), and a person on two open trips. */
it('shows two stacked trucks without error and who is on more than one open trip', function () {
    // the demo has one truck: make a second one
    $other = \App\Models\Truck::where('id', '!=', $this->trip->truck_id)->first();
    if (! $other) {
        $other = \App\Models\Truck::findOrFail($this->trip->truck_id)->replicate();
        $other->forceFill(['plate_no' => 'TST 107'])->save();
    }
    $mk = fn ($truck) => Deliverylog::create(['truck_id' => $truck, 'logistichub_id' => $this->trip->logistichub_id, 'assigned_to' => $this->trip->assigned_to,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    $mk($this->trip->truck_id);
    $a = $mk($other->id);
    $b = $mk($other->id);
    Livewire::test(TripHealthWidget::class)->assertOk()->assertSee('2 trucks have more than one open trip');

    if (TripFlow::ready()) {
        $driver = User::where('email', 'driver@example.com')->firstOrFail();
        TripFlow::setCrew($a, [$driver->id], 'other');
        TripFlow::setCrew($b, [$driver->id], 'other');
        $m = collect(TripHealth::onMany(null))->firstWhere('user', $driver->full_name);
        expect($m)->not->toBeNull()->and(count($m['trips']))->toBeGreaterThanOrEqual(2);
        Livewire::test(TripHealthWidget::class)->assertSee('on more than one open trip');
    }
});
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TripHealthPart107Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
