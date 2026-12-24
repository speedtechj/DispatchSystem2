<?php

/** Part 143: Sort to trips ticks no trip by itself; the loader picks the trips (Start stays off until then). */
it('does not tick trips by itself', function () {
    $src = file_get_contents(app_path('Filament/Scan/Pages/SortTrips.php'));
    expect($src)->not->toContain('array_slice($open, 0, 3)')->toContain('$this->tick = $this->picked;')
        ->and(file_get_contents(resource_path('views/filament/scan/sort.blade.php')))->toContain('@disabled(! $tick)');
});
