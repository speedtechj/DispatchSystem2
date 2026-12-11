<?php

use App\Filament\Resources\Searchinvs\Pages\ListSearchinvs;
use App\Models\Invoice;
use App\Models\Searchinv;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
});

it('searches Find a box a moment after typing (no longer waits for a blur that Enter never gave)', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    [$a, $b] = Invoice::query()->orderBy('id')->take(2)->get()->all();

    Livewire::test(ListSearchinvs::class)
        ->assertSeeHtml('wire:model.live.debounce.800ms="tableColumnSearches.invoice"')
        ->assertDontSeeHtml('wire:model.live.blur="tableColumnSearches.invoice"')
        ->set('tableColumnSearches.invoice', $a->invoice)
        ->assertCanSeeTableRecords([Searchinv::find($a->id)])
        ->assertCanNotSeeTableRecords(Searchinv::where('invoice', '!=', $a->invoice)->whereKey($b->id)->get());
});

it('does the same in the warehouse Search Invoices', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs(User::where('email', 'warehouse@example.com')->firstOrFail());

    Livewire::test(\App\Filament\Warehouse\Resources\Searchinvs\Pages\ListSearchinvs::class)
        ->assertSeeHtml('wire:model.live.debounce.800ms="tableColumnSearches.invoice"');
});
