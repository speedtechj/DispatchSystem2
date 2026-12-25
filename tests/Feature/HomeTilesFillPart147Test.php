<?php

/** Part 147 (board 168d): Scan app Home tiles in one 2-column grid (no gaps), the group named inside each tile, white icons. */
it('puts every tile in one grid with its group inside the tile', function () {
    $home = file_get_contents(resource_path('views/filament/scan/app.blade.php'));
    $css = file_get_contents(resource_path('views/filament/scan/home-tiles-3d.blade.php'));
    expect(substr_count($home, '<div class="ds-sh__grid">'))->toBe(1)
        ->and($home)->toContain('<em class="ds-sh__group">{{ $t[\'group\'] }}</em>')->not->toContain('<p class="ds-sa__label">{{ $name }}</p>')
        ->and($css)->toContain('html[data-app-theme="light"] .ds-sh__grid .ds-sh__chip { color: #ffffff;');
});
