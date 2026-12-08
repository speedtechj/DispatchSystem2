#!/usr/bin/env bash
#
# Dispatch System — Part 63b: clean screen during Database refresh
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd ~/Desktop/Project/DispatchSystem
#   bash ~/Desktop/Project/part63b-refresh-screen.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

# ---------------------------------------------------------------- app/Http/Middleware/RefreshBusy.php
mkdir -p 'app/Http/Middleware'
cat > 'app/Http/Middleware/RefreshBusy.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Http\Middleware;

use App\Support\Dev\DbRefresh;
use Closure;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 63a: while a Database refresh or a restore replaces the tables, every page answers
 * “Refresh in progress” (503, reloads itself) instead of a 500 error. Reads a file only, never the database.
 */
class RefreshBusy
{
    public function handle(Request $request, Closure $next): Response
    {
        if (! DbRefresh::busy()) {
            return $next($request);
        }
        // Part 63b: a Livewire request (a page asking the server) would show this page in a popup over the old page:
        // reload the whole browser page instead, so the person sees “Refresh in progress” full screen, then a clean page
        if ($request->hasHeader('X-Livewire')) {
            return response('<script>(window.top || window).location.reload()</script>', 503, ['Retry-After' => '10', 'Cache-Control' => 'no-store']);
        }
        $html = view('refresh-busy', ['steps' => DbRefresh::busySteps()])->render();

        return response($html, 503, ['Retry-After' => '10', 'Cache-Control' => 'no-store']);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/RefreshCachePart63aTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RefreshCachePart63aTest.php' <<'DISPATCH_FILE_END_1'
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
DISPATCH_FILE_END_1

echo "▶ Rebuilding the design"
npm run build

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter='RefreshCachePart63aTest' || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
echo "  On the server after deploying:  php artisan optimize:clear && php artisan queue:restart"
echo "  Start the app with:  PHP_CLI_SERVER_WORKERS=4 php artisan serve   (or open https://dispatchsystem.test in Herd)"
