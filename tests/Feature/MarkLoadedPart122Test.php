<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\EditWhdeliverylog;
use App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers\WhtripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\MarkLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 122 (board 154): a transfer trip marks boxes as loaded by hand; Trip rules can turn it off. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'is_lock' => false, 'user_whid' => $this->user->warehouse_id])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => false, 'is_unloaded' => false, 'loaded_by' => null, 'loaded_at' => null]);
    $this->n = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->count();
});

it('marks all boxes as loaded by hand: who, when, box history', function () {
    expect($this->n)->toBeGreaterThan(0)->and(MarkLoaded::level())->toBe('anyone');
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertTableActionVisible('markAllLoaded')
        ->callTableAction('markAllLoaded', data: ['reason' => 'Sorted, on the truck'])
        ->assertHasNoTableActionErrors();

    $rows = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->get();
    expect($rows->every(fn ($r) => $r->is_loaded && (int) $r->loaded_by === $this->user->id && $r->loaded_at))->toBeTrue()
        ->and(BoxEvent::where('invoice_id', $rows->first()->invoice_id)->where('title', 'Loaded by hand')->exists())->toBeTrue();
});

it('hides the buttons when the setting is Off, Office only, or the trip is locked', function () {
    MarkLoaded::setLevel('off');
    expect(MarkLoaded::allowed($this->user))->toBeFalse();
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertTableActionHidden('markAllLoaded');

    MarkLoaded::setLevel('office');
    expect(MarkLoaded::allowed($this->user))->toBe((bool) $this->user->is_admin)
        ->and(MarkLoaded::allowed(User::where('email', 'admin@example.com')->first()))->toBeTrue();

    MarkLoaded::setLevel('anyone');
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(MarkLoaded::open($this->trip->fresh()))->toBeFalse();
});
