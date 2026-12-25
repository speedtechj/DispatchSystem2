<?php

/** Part 145: Map app · Change next to Sign out in the Driver app. Part 146: Scan app Home tiles in 3D, all the same size. */
it('shows the saved map app with Change next to Sign out, and the stops list follows it', function () {
    $app = file_get_contents(resource_path('views/filament/delivery/pages/driver-app.blade.php'));
    $stops = file_get_contents(resource_path('views/filament/delivery/partials/stops.blade.php'));
    expect($app)->toContain("'Map app: ' + (names[app] || app) + ' · Change'")->toContain("new CustomEvent('ds-nav-forget')")
        ->and($stops)->toContain('x-on:ds-nav-forget.window="app = null"')->toContain("new CustomEvent('ds-nav-saved'");
});

it('styles the Scan app Home tiles in 3D for Light and Dark, with no wide tile', function () {
    $css = file_get_contents(resource_path('views/filament/scan/home-tiles-3d.blade.php'));
    $home = file_get_contents(resource_path('views/filament/scan/app.blade.php'));
    expect($css)->toContain('html[data-app-theme="light"] .ds-sh__grid .ds-sh__tile')->toContain('@media (hover: hover)')->toContain('prefers-reduced-motion')
        ->and($home)->toContain("@include('filament.scan.home-tiles-3d')")->not->toContain('is-wide'); // Part 147: no wide tile
});
