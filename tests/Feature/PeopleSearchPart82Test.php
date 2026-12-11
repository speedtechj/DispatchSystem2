<?php

use App\Filament\Resources\UserResource\Pages\ListUsers;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
});

it('finds only the person searched by name, full name, email or mobile', function () {
    $carlo = User::where('email', 'driver@example.com')->firstOrFail();
    $carlo->update(['first_name' => 'Carlo', 'last_name' => 'Arbias', 'mobile_number' => '09171234567']);
    $other = User::where('email', 'admin@example.com')->firstOrFail();

    foreach (['arbias', 'Carlo Arbias', 'driver@example', '1234567'] as $q) {
        Livewire::test(ListUsers::class)->set('tableSearch', $q)
            ->assertCanSeeTableRecords([$carlo])->assertCanNotSeeTableRecords([$other]);
    }
});
