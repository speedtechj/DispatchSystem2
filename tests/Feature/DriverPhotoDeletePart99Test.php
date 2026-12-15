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
