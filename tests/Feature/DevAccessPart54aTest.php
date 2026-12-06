<?php

use App\Models\User;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

it('lets a developer open the admin pages the Setup guide links to, even without a role', function () {
    $this->seed(DemoSeeder::class);
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    $dev = User::where('email', 'dev@example.com')->first();
    expect($dev->roles()->count())->toBe(0);

    // the pages themselves (no HTTP request: on a Mac with Herd, APP_URL decides the host and a plain GET is redirected)
    Filament\Facades\Filament::setCurrentPanel(Filament\Facades\Filament::getPanel('admin'));
    $this->actingAs($dev);
    expect(App\Filament\Resources\Warehouses\WarehouseResource::canViewAny())->toBeTrue()
        ->and(App\Filament\Resources\Logistichubs\LogistichubResource::canViewAny())->toBeTrue();
    Livewire\Livewire::test(App\Filament\Resources\Warehouses\Pages\ListWarehouses::class)->assertOk();
    Livewire\Livewire::test(App\Filament\Resources\Logistichubs\Pages\ListLogistichubs::class)->assertOk();

    // an ordinary user without the permission still cannot
    $plain = tap(User::where('email', 'driver@example.com')->first()->replicate()->fill(['email' => 'plain@example.com']))->save();
    $plain->roles()->detach();
    expect($plain->can('viewAny', App\Models\Warehouse::class))->toBeFalse()->and($dev->can('viewAny', App\Models\Warehouse::class))->toBeTrue();
});
