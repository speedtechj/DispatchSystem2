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
