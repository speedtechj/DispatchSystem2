<?php

use Filament\Facades\Filament;

/** Part 141: on slow mobile data the apps refresh only when no scan/tap is on its way, and the bell checks every 2 minutes. */
it('checks the bell every 2 minutes in the Scan app and the Driver app', function () {
    expect(Filament::getPanel('scan')->getDatabaseNotificationsPollingInterval())->toBe('120s')
        ->and(Filament::getPanel('delivery')->getDatabaseNotificationsPollingInterval())->toBe('120s');
});

it('refreshes the app screens only when nothing is on its way', function () {
    foreach (['filament/scan/app.blade.php', 'filament/delivery/pages/dashboard.blade.php'] as $v) {
        $src = file_get_contents(resource_path('views/'.$v));
        expect($src)->not->toContain('wire:poll')->toContain('window.__dsBusy');
    }
    expect(file_get_contents(resource_path('views/pwa/body.blade.php')))->toContain("Livewire.hook('commit'");
});
