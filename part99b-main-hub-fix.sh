#!/usr/bin/env bash
#
# Dispatch System — Part 99b: Admin and Warehouse work as the main hub
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part99b-main-hub-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Support/Photos/PhotoRights.php
mkdir -p 'app/Support/Photos'
cat > 'app/Support/Photos/PhotoRights.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Support\Photos;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;

/**
 * Part 95 (board 131): who may add and delete photos in Box photos.
 * Admin / Warehouse: every step (now with Delivery); only super_admin deletes (as before).
 * Partner hub: their own boxes only, the hub's steps only, and may delete what their hub uploaded.
 */
class PhotoRights
{
    /** The steps of a partner hub. Unload, Load and WH transfer belong to the main hub. */
    public const HUB_STEPS = ['hub_receive', 'hub_load', 'return', 'delivery'];

    public static function hub(?User $user): ?Logistichub
    {
        static $memo = [];
        // Part 99b: in the Admin and Warehouse panels everyone works as the main hub,
        // even when their account is linked to a partner hub. Partner hub rules are for the Company panel.
        if (in_array(\Filament\Facades\Filament::getCurrentPanel()?->getId(), ['admin', 'warehouse'], true)) {
            return null;
        }
        $id = (int) $user?->logistichub_id;
        if (! $id) {
            return null;
        }
        $hub = $memo[$id] ??= Logistichub::find($id) ?? false;

        return $hub && $hub->is_company ? $hub : null;
    }

    /** @return array<string, string> step => label */
    public static function steps(?User $user): array
    {
        $all = collect(BoxPhoto::SHORT)->except('chat');

        return (static::hub($user) ? $all->only(self::HUB_STEPS) : $all)->all();
    }

    /** A partner hub adds photos to its own boxes only. */
    public static function ownsBox(?User $user, Invoice $box): bool
    {
        $hub = static::hub($user);

        return ! $hub || Tripinvoice::where('invoice_id', $box->id)->where('logistichub_id', $hub->id)->exists();
    }

    /** The delivery trip the box is on (latest), for the Delivery step. */
    public static function deliveryRow(Invoice $box): ?Tripinvoice
    {
        return Tripinvoice::where('invoice_id', $box->id)
            ->where(fn ($q) => $q->whereNotNull('deliverylog_id')->orWhereNotNull('deliveryloghub_id'))
            ->latest('id')->first();
    }

    /** Partner hub: photos taken or added by someone of their hub (even if super_admin). Main hub: super_admin, any scan photo. */
    public static function canDelete(?User $user, BoxPhoto $photo): bool
    {
        if (! $user) {
            return false;
        }
        // a partner hub: only what their hub uploaded, whatever their role
        if ($hub = static::hub($user)) {
            return (int) $photo->user?->logistichub_id === (int) $hub->id;
        }

        return $user->hasRole('super_admin');
    }

    /** "Delivered · Dec 14, 10:42 AM" or "Not delivered yet · Trip 011553", for the Delivery step. */
    public static function deliveryStatus(?Invoice $box): ?array
    {
        $row = $box ? static::deliveryRow($box) : null;
        if (! $row) {
            return null;
        }
        $trip = $row->deliveryloghub_id ? $row->hubTrip?->trip_number : $row->deliverylog?->trip_number;

        return $row->is_delivered
            ? ['done' => true, 'text' => 'Delivered'.($row->delivered_at ? ' · '.\Illuminate\Support\Carbon::parse($row->delivered_at)->format('M j, g:i A') : '').'. Photo only: shown under Delivered with the driver’s photos. The driver’s photos stay. Nothing is sent.']
            : ['done' => false, 'text' => 'Not delivered yet'.($trip ? ' · Trip '.$trip : '').'. Photo only: the status stays not delivered. Nothing is sent to the consolidator. The driver still marks it in the app.'];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/DeliveryPhotoPart95Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/DeliveryPhotoPart95Test.php' <<'DISPATCH_FILE_END_1'
<?php

use App\Models\Boxes\BoxEvent;
use App\Models\BoxPhoto;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Photos\PhotoRights;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 95 (board 131): Delivery step in Add photo (photo only); partner hub adds and deletes its own. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('box');
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->with('invdata')->firstOrFail();
    $this->row->forceFill(['is_delivered' => false])->saveQuietly();
    $this->box = $this->row->invdata;
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->hubUser = User::where('email', 'company@example.com')->firstOrFail();
    $this->hub = Logistichub::findOrFail($this->hubUser->logistichub_id);
});

it('adds a Delivery photo without changing the status', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $this->box->invoice, 'step' => 'delivery', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('d.jpg', 640, 480)], 'note' => 'Messenger'])
        ->assertHasNoActionErrors();

    $p = BoxPhoto::where('invoice_id', $this->box->id)->sole();
    expect($p->step)->toBe('delivery')->and((int) $p->deliverylog_id)->toBe((int) $this->row->deliverylog_id)
        ->and((bool) $this->row->fresh()->is_delivered)->toBeFalse(); // photo only
    expect(BoxPhoto::SHORT['delivery'])->toBe('Delivery')
        ->and(PhotoRights::deliveryStatus($this->box)['done'])->toBeFalse();
});

it('says Delivery is only for boxes on a delivery trip', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    Tripinvoice::where('invoice_id', $this->box->id)->delete();

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $this->box->invoice, 'step' => 'delivery', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('d.jpg', 640, 480)]]);
    expect(BoxPhoto::count())->toBe(0);
});

it('gives a partner hub only its steps and its own boxes', function () {
    Filament::setCurrentPanel(Filament::getPanel('company'));
    expect(array_keys(PhotoRights::steps($this->hubUser)))->toEqualCanonicalizing(PhotoRights::HUB_STEPS)
        ->and(array_keys(PhotoRights::steps($this->admin)))->toContain('unload', 'delivery');

    expect(PhotoRights::ownsBox($this->hubUser, $this->box))->toBeFalse();
    $this->row->forceFill(['logistichub_id' => $this->hub->id])->saveQuietly();
    expect(PhotoRights::ownsBox($this->hubUser, $this->box))->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->hubUser);
    Livewire::test(\App\Filament\Company\Pages\BoxPhotos::class)
        ->callAction('addPhoto', data: ['invoice' => $this->box->invoice, 'step' => 'hub_receive', 'condition' => 'good',
            'photos' => [UploadedFile::fake()->image('h.jpg', 640, 480)]])
        ->assertHasNoActionErrors();
    $p = BoxPhoto::where('invoice_id', $this->box->id)->sole();
    expect((int) $p->logistichub_id)->toBe($this->hub->id)->and($p->step)->toBe('hub_receive');
});

it('lets a partner hub delete only what their hub uploaded', function () {
    $this->row->forceFill(['logistichub_id' => $this->hub->id])->saveQuietly();
    $mine = BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => $this->box->invoice, 'step' => 'hub_receive', 'path' => 'x/a.jpg',
        'user_id' => $this->hubUser->id, 'logistichub_id' => $this->hub->id, 'taken_at' => now()]);
    $main = BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => $this->box->invoice, 'step' => 'unload', 'path' => 'x/b.jpg',
        'user_id' => $this->admin->id, 'taken_at' => now()]);

    Filament::setCurrentPanel(Filament::getPanel('company'));
    expect(PhotoRights::canDelete($this->hubUser, $mine))->toBeTrue()
        ->and(PhotoRights::canDelete($this->hubUser, $main))->toBeFalse();
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    expect(PhotoRights::canDelete($this->admin, $main))->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('company'));
    $this->actingAs($this->hubUser);
    Livewire::test(\App\Filament\Company\Pages\BoxPhotos::class)
        ->callAction('delete', arguments: ['key' => 'p:'.$main->id])
        ->callAction('delete', arguments: ['key' => 'p:'.$mine->id]);

    expect(BoxPhoto::find($mine->id))->toBeNull()->and(BoxPhoto::find($main->id))->not->toBeNull();
    expect(BoxEvent::where('title', 'like', 'Photo deleted%')->count())->toBe(1);
});

it('shows only the photos of the chosen place, not every photo of the box', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);
    foreach (['unload', 'load', 'load'] as $i => $step) {
        Storage::disk('box')->put("x/$i.jpg", 'jpg');
        BoxPhoto::create(['invoice_id' => $this->box->id, 'invoice' => $this->box->invoice, 'step' => $step, 'path' => "x/$i.jpg",
            'user_id' => $this->admin->id, 'taken_at' => now()]);
    }

    $page = Livewire::test(\App\Filament\Pages\BoxPhotos::class)->set('q', $this->box->invoice);
    expect($page->viewData('boxes')->first()['items'])->toHaveCount(3);

    $page->set('place', 'unload');
    expect($page->viewData('boxes')->first()['items']->pluck('step')->unique()->all())->toBe(['unload'])
        ->and($page->viewData('photoCount'))->toBe(1);

    $page->set('place', 'return');
    expect($page->viewData('boxes'))->toBeEmpty();
});
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/DriverPhotoDeletePart99Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/DriverPhotoDeletePart99Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\Boxes\BoxEvent;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Photos\DriverPhotos;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 99 (board 134): delete the driver's photos (super_admin, with why, one proof stays, still Delivered). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('public');
    Storage::fake('box');
    $this->row = Tripinvoice::whereNotNull('deliverylog_id')->with('invdata')->firstOrFail();
    $paths = [];
    foreach ([1, 2, 3, 4] as $n) {
        Storage::disk('public')->put($paths[] = 'delivery/drv-'.$n.'.jpg', 'x');
    }
    $this->row->forceFill(['is_delivered' => true, 'delivered_at' => now(), 'delivery_picture' => $paths])->saveQuietly();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin');
    $this->hubUser = User::where('email', 'company@example.com')->firstOrFail();
    $this->keys = fn (array $ns) => array_map(fn ($n) => 'd:'.$this->row->id.':'.$n, $ns);
});

it('deletes the chosen driver photos, asks why, logs it and keeps Delivered', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('deletePhotos', data: ['why' => 'shows the receiver ID'], arguments: ['keys' => ($this->keys)([0, 2])])
        ->assertHasNoActionErrors();

    $row = $this->row->fresh();
    expect(array_values($row->delivery_picture))->toBe(['delivery/drv-2.jpg', 'delivery/drv-4.jpg'])
        ->and((bool) $row->is_delivered)->toBeTrue();
    Storage::disk('public')->assertMissing('delivery/drv-1.jpg');
    Storage::disk('public')->assertExists('delivery/drv-2.jpg');
    if (\App\Support\Boxes\BoxEvents::ready()) {
        expect(BoxEvent::where('invoice_id', $row->invoice_id)->where('title', 'like', 'Driver’s photo deleted%')->exists())->toBeTrue();
    }
});

it('needs a reason', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs($this->admin);

    Livewire::test(\App\Filament\Pages\BoxPhotos::class)
        ->callAction('deletePhotos', data: ['why' => ''], arguments: ['keys' => ($this->keys)([0])])
        ->assertHasActionErrors(['why' => 'required']);
    expect($this->row->fresh()->delivery_picture)->toHaveCount(4);
});

it('always keeps one proof of delivery', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $plan = DriverPhotos::plan(collect(($this->keys)([0, 1, 2, 3]))->map(fn ($k) => ['key' => $k, 'kind' => 'delivered']), $this->admin);
    expect($plan['driverCount'])->toBe(3)->and($plan['kept'])->toBe(1);

    DriverPhotos::run($plan, $this->admin, 'blurry');
    expect($this->row->fresh()->delivery_picture)->toHaveCount(1);
});

it('lets only the main hub super_admin delete the driver photos', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    expect(DriverPhotos::canDelete($this->admin))->toBeTrue()
        ->and(DriverPhotos::canDelete(null))->toBeFalse();
    // a super_admin linked to a partner hub: main hub in Admin, partner in Company (Part 99b)
    $this->hubUser->assignRole('super_admin');
    expect(DriverPhotos::canDelete($this->hubUser))->toBeTrue();
    Filament::setCurrentPanel(Filament::getPanel('company'));
    expect(DriverPhotos::canDelete($this->hubUser))->toBeFalse();

    $plan = DriverPhotos::plan(collect(($this->keys)([0]))->map(fn ($k) => ['key' => $k, 'kind' => 'delivered']), $this->hubUser);
    expect($plan['driverCount'])->toBe(0)->and($plan['skipped'])->toBe(1);
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="DriverPhotoDeletePart99Test|DeliveryPhotoPart95Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
