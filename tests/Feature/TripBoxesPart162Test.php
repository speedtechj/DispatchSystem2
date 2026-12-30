<?php

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 162 (board 171): the Trip page lists the boxes on the trip, read only, with tabs and search. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('invoice')->get();
});

it('shows the boxes on the trip with their state', function () {
    expect($this->rows)->not->toBeEmpty();
    $this->actingAs($this->admin)->get(\App\Filament\Pages\Trip::getUrl(['trip' => $this->trip->id]))->assertOk()
        ->assertSee('Boxes on this trip')->assertSee($this->rows->first()->invoice);
});

it('counts loaded and not loaded, filters by tab and finds a box', function () {
    $this->rows->each->forceFill(['is_loaded' => false, 'is_delivered' => false])->each->save();
    $first = $this->rows->first();
    $first->forceFill(['is_loaded' => true])->save();
    $this->actingAs($this->admin);

    $lw = Livewire::withQueryParams(['trip' => $this->trip->id])->test(\App\Filament\Pages\Trip::class)
        ->assertSee('Loaded')->call('setBoxTab', 'loaded')->assertSee($first->invoice);
    if ($this->rows->count() > 1) {
        $lw->call('setBoxTab', 'not')->assertSee($this->rows->last()->invoice)
            ->set('boxQ', $first->invoice)->assertSee('Showing 0 of 0');
    }
});
