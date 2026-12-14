<?php

use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 98 (board 133): one look for popups and alerts on every panel. */
beforeEach(fn () => $this->seed(DemoSeeder::class));

it('puts our own ask-first popup and the Working note on every panel', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->get('/')->assertOk()->assertSee('id="ds-confirm"', false)->assertSee('id="ds-working"', false)->assertSee('__dsConfirmReady', false);
});

it('has the new look in the theme', function () {
    $css = file_get_contents(resource_path('css/filament/admin/theme.css'));
    expect($css)->toContain('Part 98 (board 133)')->toContain('.fi-no-notification:not(.fi-inline).fi-status-danger')->toContain('.fi-modal .fi-modal-window');
});
