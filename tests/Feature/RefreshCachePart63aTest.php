<?php

use App\Models\AppSetting;
use App\Support\Dev\DbRefresh;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Schema;

uses(RefreshDatabase::class);

afterEach(function () {
    DbRefresh::markBusy(false);
    @unlink(storage_path('app/'.DbRefresh::BACKUPS.'/.run.json'));
});

it('finds mysql without the database cache, even when the cache table is gone (the bug of Dec 8)', function () {
    config(['cache.default' => 'database']);
    Schema::drop('cache');

    // before Part 63a this asked the cache table and threw “Table cache doesn't exist”
    $was = DbRefresh::cacheOff();
    expect($was)->toBe('database')->and(config('cache.default'))->toBe('file');
    DbRefresh::bin('client');
    Cache::put('x', 1, 60);
    AppSetting::get('anything');

    DbRefresh::cacheBack($was, ['dev.setup', 'app.settings']);
    expect(config('cache.default'))->toBe('database');
});

it('makes Laravel’s own tables again when the old database has none', function () {
    Schema::drop('cache');
    Schema::drop('sessions');
    DbRefresh::frameworkTables();

    expect(Schema::hasTable('cache'))->toBeTrue()
        ->and(Schema::hasTable('cache_locks'))->toBeTrue()
        ->and(Schema::hasTable('sessions'))->toBeTrue()
        ->and(Schema::hasTable('jobs'))->toBeTrue();
});

it('shows Refresh in progress instead of an error while the tables are replaced', function () {
    @mkdir(storage_path('app/'.DbRefresh::BACKUPS), 0700, true);
    file_put_contents(storage_path('app/'.DbRefresh::BACKUPS.'/.run.json'), json_encode(['id' => 1, 'status' => 'running',
        'data' => json_encode(['steps' => ['env' => ['at' => '1'], 'backup' => ['at' => '1'], 'dump' => ['at' => '1']]])]));
    DbRefresh::markBusy(true);

    $this->get(route('filament.admin.auth.login'))->assertStatus(503)->assertSee('Refresh in progress')->assertSee('Ilagay ang kopya sa bago');

    // a run that stopped long ago does not keep the site closed
    touch(DbRefresh::busyPath(), time() - 3600);
    $this->get(route('filament.admin.auth.login'))->assertOk();

    DbRefresh::markBusy(false);
    $this->get(route('filament.admin.auth.login'))->assertOk();
});

it('reloads the whole page for a Livewire request instead of a popup over the page', function () {
    DbRefresh::markBusy(true);

    $this->withHeader('X-Livewire', 'true')->post('/livewire/update')
        ->assertStatus(503)->assertSee('location.reload()', false)->assertDontSee('Refresh in progress');
});
