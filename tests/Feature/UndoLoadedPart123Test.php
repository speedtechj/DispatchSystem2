<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\UndoLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 123 (board 155): a delivery trip sets loaded boxes back to not loaded; they stay on the trip. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 2)->firstOrFail();
    $this->trip->forceFill(['is_lock' => false])->saveQuietly();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_delivered' => false]);
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    $this->rows[0]->forceFill(['is_delivered' => true])->saveQuietly();
});

it('undoes all loaded boxes but keeps them on the trip, skips delivered, writes box history', function () {
    $n = $this->rows->count();
    expect(UndoLoaded::level())->toBe('office')->and(UndoLoaded::allowed($this->admin))->toBeTrue()
        ->and(UndoLoaded::count($this->trip))->toBe($n - 1);

    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableActionVisible('undoAllLoaded')
        ->callTableAction('undoAllLoaded', data: ['reason' => 'Wrong truck'])
        ->assertHasNoTableActionErrors();

    $rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    expect($rows->count())->toBe($n)
        ->and((bool) $rows[0]->is_loaded)->toBeTrue()
        ->and($rows->slice(1)->every(fn ($r) => ! $r->is_loaded && ! $r->loaded_at))->toBeTrue()
        ->and(BoxEvent::where('invoice_id', $rows[1]->invoice_id)->where('title', 'Loaded undone')->exists())->toBeTrue();
});

it('needs a reason, and is hidden when Off or on a locked trip', function () {
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->callTableAction('undoAllLoaded', data: ['reason' => ''])
        ->assertHasTableActionErrors(['reason' => 'required']);

    UndoLoaded::setLevel('off');
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableActionHidden('undoAllLoaded');

    UndoLoaded::setLevel('anyone');
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(UndoLoaded::open($this->trip->fresh()))->toBeFalse();
});
