<?php

use App\Filament\Pages\BoxChecks;
use App\Filament\Scan\Pages\BoxCheck as BoxCheckPage;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxCheck;
use App\Support\Boxes\Holds;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 129 (boards 160–160c): Scan app › Box check: the problem, what to do, where it is; it only looks. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->ti = Tripinvoice::query()->whereHas('deliverylog')->get()->first(fn ($t) => ! Holds::of((int) $t->invoice_id));
    expect($this->ti)->not->toBeNull();
    $this->box = Invoice::findOrFail($this->ti->invoice_id);
    $this->box->forceFill(['is_verified' => true, 'is_delivered' => false])->saveQuietly();
    $this->trip = Deliverylog::findOrFail($this->ti->deliverylog_id);
    $this->trip->forceFill(['taken_at' => null, 'is_lock' => false])->saveQuietly();
    $this->ti->forceFill(['is_loaded' => false, 'is_delivered' => false])->saveQuietly();
});

it('says Not in any manifest for an unknown number', function () {
    $r = BoxCheck::run('NOPE-000000', $this->u);
    expect($r['found'])->toBeFalse()->and($r['verdict']['title'])->toBe('Not in any manifest');
});

it('says the box is on a trip and not loaded, then left behind when the trip left', function () {
    $r = BoxCheck::run($this->box->invoice, $this->u);
    expect($r['verdict']['title'])->toContain('not loaded yet')->and($r['flow'])->not->toBeEmpty();

    $this->ti->forceFill(['is_loaded' => true, 'loaded_at' => now()])->saveQuietly();
    $this->trip->forceFill(['taken_at' => now()])->saveQuietly();
    $r = BoxCheck::run($this->box->invoice, $this->u);
    expect($r['verdict']['title'])->toContain('left')->and($r['todo'])->toContain('left behind');
});

it('shows it in the Scan app, writes a Box check event, and the office sees it', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->actingAs($this->u);
    Livewire::test(BoxCheckPage::class)->call('scanCode', $this->box->invoice)->assertSee('WHAT TO DO')->assertSee('BOX FLOW')
        ->call('toggleHistory')->assertSee('FULL HISTORY')
        ->assertSee('Scan next box')->call('nextBox')->assertSet('result', null);
    expect(BoxEvent::where('invoice_id', $this->box->id)->where('step', 'check')->exists())->toBeTrue();

    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Livewire::test(BoxChecks::class)->assertSee($this->box->invoice);
});
