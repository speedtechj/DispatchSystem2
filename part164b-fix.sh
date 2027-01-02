#!/usr/bin/env bash
#
# Dispatch System — Part 164b: test fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part164b-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('tests/Feature/CountLeftPart164Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 1 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- tests/Feature/CountLeftPart164Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CountLeftPart164Test.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

use App\Filament\Pages\CostPerBox;
use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Warehouse\Pages\ComingBack;
use App\Filament\Warehouse\Pages\Sections as WarehouseSectionsView;
use App\Models\Boxes\WhCount;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Shipping\WrongHubBox;
use App\Models\User;
use App\Support\Boxes\Sections;
use App\Support\ScanModes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Sections::forget();
    $base = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user = $base->replicate()->fill(['email' => 'count-wh@example.com']);
    $this->user->save();
    $wh = $this->user->warehouse_id;
    $this->C = WhSection::create(['warehouse_id' => $wh, 'code' => 'C', 'name' => 'Cebu hub', 'kind' => 'area', 'provinces' => ['Cebu']]);
    $this->D = WhSection::create(['warehouse_id' => $wh, 'code' => 'D', 'name' => 'Davao hub', 'kind' => 'area', 'provinces' => ['Davao del Sur']]);
    $tpl = Invoice::firstOrFail();
    $mk = fn ($no, $sec) => tap($tpl->replicate()->fill(['invoice' => $no, 'is_verified' => true, 'is_delivered' => false, 'is_assigned' => false, 'warehouse_id' => $wh, 'wh_section_id' => $sec, 'set_key' => null]))->save();
    $this->a = $mk('CNT-1', $this->C->id);
    $this->b = $mk('CNT-2', $this->C->id);
    $this->c = $mk('CNT-3', $this->D->id);
});


/** Part 164 (board 173): Count section lists the boxes left to find; the choose screen finds a trip or truck by number. */
it('shows how many boxes are left and which ones, shorter with every scan', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $lw = Livewire::test(ScanApp::class)->call('open', 'count')->call('pick', $this->C->id)
        ->assertSee('2 boxes left to find')->call('toggleCountLeft')->assertSee('CNT-1')->assertSee('CNT-2');
    $lw->call('scan', 'CNT-1')->call('dismiss')->assertSee('1 box left to find')->assertDontSee('CNT-1</b>', false)->assertSee('CNT-2')
        ->set('countLeftQ', 'CNT-2')->assertSee('CNT-2');
});

it('finds a section or trip by its number on the choose screen', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'count')->assertSee('Find a trip or truck number')
        ->set('chooseQ', 'zzz-none')->assertSee('No trip or truck matches');
});
DISPATCH_FILE_END_0

# all new files go in place together (no half old, half new code while people work)
mv -f 'tests/Feature/CountLeftPart164Test.php.ds-new' 'tests/Feature/CountLeftPart164Test.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CountLeftPart164" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  # Part 156: 512 MB (the command line has 128 MB), one more try after 5 s, and the error shown when it still fails
  ds_cache() { php -d memory_limit=512M artisan optimize >/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan filament:optimize >>/tmp/ds-cache.log 2>&1 && php -d memory_limit=512M artisan route:list >/dev/null 2>>/tmp/ds-cache.log; }
  if ds_cache || { sleep 5; ds_cache; }; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (it turns on by itself within 5 minutes). Why:"; grep -iE "error|exception|exhausted|fail" /tmp/ds-cache.log | head -3 | cut -c1-200 || true; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
