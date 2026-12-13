#!/usr/bin/env bash
#
# Dispatch System — Part 90c · test fix
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part90c-test-fix.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 1 files"

# ---------------------------------------------------------------- tests/Feature/FindBoxPart90Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/FindBoxPart90Test.php' <<'DISPATCH_FILE_END_0'
<?php

use App\Filament\Resources\Searchinvs\Pages\FindBox;
use App\Filament\Resources\Searchinvs\SearchinvResource;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\BoxFinder;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->box = Invoice::whereNotNull('container_id')->orderBy('id')->firstOrFail();
    $this->box->forceFill(['receiver_name' => 'NINA HERRERA', 'sender_name' => 'Rosa Herrera', 'receiver_mobile_no' => '09175551234'])->save();
});

it('knows what was typed', function () {
    expect(BoxFinder::kind('0076344'))->toBe('number')
        ->and(BoxFinder::kind('0917 555 1234'))->toBe('mobile')
        ->and(BoxFinder::kind('+63 917 555 1234'))->toBe('mobile')
        ->and(BoxFinder::kind('MSKU7712040'))->toBe('container')
        ->and(BoxFinder::kind('batch 73'))->toBe('batch')
        ->and(BoxFinder::kind('nina herrera'))->toBe('name')
        ->and(BoxFinder::tooShort('ni', 'all'))->toBeTrue()
        ->and(BoxFinder::tooShort('', 'priority'))->toBeFalse();
});

it('finds a box by invoice, name (any word), mobile, container and batch', function () {
    $ids = fn (string $q) => BoxFinder::search($q)['rows']->pluck('id')->all();
    $c = $this->box->container;
    $c->forceFill(['batch_no' => '7301'])->save();

    expect($ids(substr($this->box->invoice, 0, 5)))->toContain($this->box->id) // INV00…
        ->and($ids('herrera'))->toContain($this->box->id)      // a surname
        ->and($ids('nina herr'))->toContain($this->box->id)
        ->and($ids('0917555'))->toContain($this->box->id)
        ->and($ids('09175551234'))->toContain($this->box->id)
        ->and($ids($c->container_no))->toContain($this->box->id)
        ->and($ids('batch 7301'))->toContain($this->box->id)
        ->and($ids('zzzz nobody'))->toBe([]);
});

it('shows 25 at a time, with Show more', function () {
    $tpl = $this->box;
    foreach (range(1, 27) as $n) {
        $tpl->replicate()->fill(['invoice' => 'HERR'.str_pad((string) $n, 4, '0', STR_PAD_LEFT), 'set_key' => null])->save();
    }
    $found = BoxFinder::search('herrera');
    expect($found['rows'])->toHaveCount(25)->and($found['more'])->toBeTrue();
    expect(BoxFinder::search('herrera', 'all', 50)['rows']->count())->toBeGreaterThan(25);
});

it('shows the container by batch when the box has no container', function () {
    $c = $this->box->container;
    $c->forceFill(['batch_no' => '7302'])->save();
    $orphan = $this->box->replicate()->fill(['invoice' => 'ORPH0001', 'container_id' => 999999, // a container that is gone (container_id can't be empty)
        'batchno' => '7302', 'set_key' => null]);
    $orphan->save();

    $card = BoxFinder::cards(collect([$orphan->fresh('container')]))[$orphan->id];
    expect($card['byBatch'])->toBeTrue()->and($card['container'])->toBe($c->container_no.' · 7302');
});

it('lists, opens the side panel, and switches Priority on the page', function () {
    Livewire::test(FindBox::class)
        ->assertSee('Type at least 3 letters')
        ->set('q', 'herrera')
        ->assertSee($this->box->invoice)->assertSee('Nina Herrera')->assertSee('Container · batch')
        ->call('openBox', $this->box->id)
        ->assertSee('Box history')->assertSee('Same customer')->assertSee('0917 *** 1234')->assertDontSee('09175551234')
        ->call('togglePriority', $this->box->id);
    expect((bool) $this->box->fresh()->is_priority)->toBeTrue();

    Livewire::test(FindBox::class)->call('setChip', 'priority')->assertSee($this->box->invoice);
    expect(SearchinvResource::getUrl('table'))->toEndWith('/table'); // the old table is kept
});

it('works in the warehouse Find box too', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs(User::where('email', 'warehouse@example.com')->firstOrFail());
    Livewire::test(\App\Filament\Warehouse\Resources\Searchinvs\Pages\FindBox::class)
        ->set('q', $this->box->invoice)->assertSee('Nina Herrera');
});
DISPATCH_FILE_END_0

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="FindBoxPart90" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
