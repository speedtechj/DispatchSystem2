<?php

use App\Models\Hubs\HubArea;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Hubs\HubAreas;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 99d: ✕ on a hub's place removes it at once; Undo puts it back. */
it('removes a place with one click and can undo it', function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    $hub = Logistichub::where('is_company', true)->firstOrFail();
    $hub->forceFill(['is_active' => true])->saveQuietly();
    expect(HubAreas::add($hub->id, 'Benguet', null, null, null)['ok'] ?? false)->toBeTrue();
    $area = HubArea::where('logistichub_id', $hub->id)->sole();

    $page = Livewire::test(\App\Filament\Pages\HubAreas::class)
        ->call('removeArea', $area->id)
        ->assertSet('undo.label', 'Benguet')
        ->assertSee('Undo');
    expect(HubArea::count())->toBe(0);

    $page->call('undoRemove')->assertSet('undo', null);
    expect(HubArea::where('logistichub_id', $hub->id)->where('province', 'Benguet')->exists())->toBeTrue();
});
