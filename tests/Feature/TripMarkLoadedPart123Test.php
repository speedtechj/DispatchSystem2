<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\TripMarkLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 123 (board 155b): a delivery trip marks boxes that are not loaded as loaded, by hand. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 2)->firstOrFail();
    $this->trip->forceFill(['is_lock' => false])->saveQuietly();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_loaded' => false, 'loaded_at' => null, 'loaded_by' => null, 'is_delivered' => false]);
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    $this->rows[0]->forceFill(['is_delivered' => true])->saveQuietly();
});

it('marks all not-loaded boxes as loaded: who, when, box history; skips delivered', function () {
    $n = $this->rows->count();
    expect(TripMarkLoaded::level())->toBe('office')->and(TripMarkLoaded::allowed($this->admin))->toBeTrue()
        ->and(TripMarkLoaded::count($this->trip))->toBe($n - 1);

    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableActionVisible('markAllLoaded')
        ->callTableAction('markAllLoaded', data: ['reason' => 'Removed by mistake'])
        ->assertHasNoTableActionErrors();

    $rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    expect($rows->count())->toBe($n)
        ->and((bool) $rows[0]->is_loaded)->toBeFalse()
        ->and($rows->slice(1)->every(fn ($r) => $r->is_loaded && (int) $r->loaded_by === $this->admin->id && $r->loaded_at))->toBeTrue()
        ->and(BoxEvent::where('invoice_id', $rows[1]->invoice_id)->where('title', 'Loaded by hand')->exists())->toBeTrue();
});

it('is hidden when Off, and not on a locked trip', function () {
    TripMarkLoaded::setLevel('off');
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableActionHidden('markAllLoaded');

    TripMarkLoaded::setLevel('anyone');
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(TripMarkLoaded::open($this->trip->fresh()))->toBeFalse();
});
