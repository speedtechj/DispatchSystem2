<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

it('lets the Scan app choose Auto, Light or Dark from the avatar, and ships the light theme', function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $this->actingAs(User::where('email', 'warehouse@example.com')->firstOrFail());

    Livewire::test(ScanApp::class)->assertSee('Itsura')->assertSee('Auto')->assertSee('Light')->assertSee('Dark')->assertSee('Sign out')
        ->assertSeeHtml("dsSetTheme('light')");

    $head = view('pwa.head', ['panel' => 'scan', 'name' => 'Scan app', 'version' => 1])->render();
    expect($head)->toContain('ds-app-theme')->toContain('window.dsSetTheme')->toContain('prefers-color-scheme');

    $css = file_get_contents(resource_path('css/filament/admin/theme.css'));
    expect($css)->toContain('Part 50: light theme')->toContain('html[data-app-theme="light"] .ds-sa ')
        ->and(substr_count($css, 'html[data-app-theme="light"]'))->toBeGreaterThan(200);
});
