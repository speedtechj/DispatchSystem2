<?php

use App\Support\Dev\DbRefresh;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Schema;

uses(RefreshDatabase::class);

it('keeps the warehouse routes and their places through a Database refresh', function () {
    expect(DbRefresh::KEEP)->toContain('warehouse_routes')->toContain('warehouse_route_places')
        ->and(Schema::hasTable('warehouse_routes'))->toBeTrue()
        ->and(Schema::hasTable('warehouse_route_places'))->toBeTrue();

    // the route goes into the kept list before its places, so the places find their route when loaded back
    $kept = array_values(array_filter(DbRefresh::KEEP, fn ($t) => str_starts_with($t, 'warehouse_route')));
    expect($kept)->toBe(['warehouse_routes', 'warehouse_route_places']);
});

it('says Routes are kept on the Database refresh page', function () {
    expect(file_get_contents(resource_path('views/filament/dev/database-refresh.blade.php')))->toContain('Warehouse sections, Routes, Box sizes');
});
