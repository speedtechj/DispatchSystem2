#!/usr/bin/env bash
#
# Dispatch System — Part 120: Combos with box type
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part120-combos-boxtype.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Support/Boxes/Lanes.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/Lanes.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Support\Boxes;

use App\Models\Boxes\WhSection;
use App\Models\Container;
use App\Models\Invoice;
use Illuminate\Support\Collection;
use Illuminate\Support\Str;

/**
 * Part 89 (board 124): every section has a COMBO lane and a SINGLE lane on the floor. At unload the
 * screen says which one: COMBO when 2 or more boxes of the same customer came in this container, so a
 * box whose other boxes are in another container is SINGLE. Scan and Take picture are not changed.
 */
class Lanes
{
    /** ['lane' => 'combo'|'single'] for a normal section; nothing for trucks, transfers, returns, check. */
    public static function forRoute(?WhSection $section, ?array $setInfo): array
    {
        if (! $section || ($section->kind ?? 'area') !== 'area') {
            return [];
        }

        return ['lane' => ($setInfo['here'] ?? 1) >= 2 ? 'combo' : 'single'];
    }

    /**
     * The combos of a container: customers with 2 or more boxes in it, complete or not.
     *
     * @return Collection<int, array{name: string, section: ?string, boxes: array, of: int, off: int, missing: array}>
     */
    public static function combos(Container $container): Collection
    {
        $boxes = Invoice::query()->where('container_id', $container->id)->whereNotNull('set_key')
            ->with('whSection:id,code')->orderBy('invoice')
            ->get(['id', 'invoice', 'set_key', 'receiver_name', 'is_verified', 'wh_section_id', 'container_id', 'boxtype']);

        return $boxes->groupBy('set_key')->filter(fn ($g) => $g->count() >= 2)
            ->map(fn ($g) => [
                'name' => Str::title((string) $g->first()->receiver_name),
                'section' => $g->first(fn ($b) => $b->whSection)?->whSection?->code,
                'boxes' => $g->pluck('invoice')->all(),
                'of' => $g->count(),
                'off' => $g->where('is_verified', true)->count(),
                'missing' => $g->where('is_verified', '!=', true)->pluck('invoice')->all(),
                // Part 120 (board 150 A): the box type of each box, box number => type ('' when none)
                'types' => $g->mapWithKeys(fn ($b) => [(string) $b->invoice => Str::title(trim((string) $b->boxtype))])->all(),
            ])
            ->sortBy(fn ($c) => [($c['missing'] ? 0 : 1), $c['section'] ?? 'ZZZ', $c['name']])->values();
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/boxes/container-combos.blade.php
mkdir -p 'resources/views/boxes'
cat > 'resources/views/boxes/container-combos.blade.php' <<'DISPATCH_FILE_END_1'
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Combos · {{ $container->container_no }}</title>
<style>
    @page { size: A4; margin: 12mm; }
    body { margin: 0; font-family: system-ui, -apple-system, "Segoe UI", sans-serif; color: #0b1620; font-size: 14px; }
    .bar { padding: 14px 18px; display: flex; gap: 12px; align-items: center; justify-content: space-between; background: #f3f5f7; }
    .bar button { padding: 10px 16px; border: 0; border-radius: 10px; background: #f6be00; font-weight: 800; cursor: pointer; }
    main { padding: 18px; display: flex; flex-direction: column; gap: 14px; max-width: 900px; }
    .tiles { display: grid; grid-template-columns: repeat(3, 1fr); gap: 10px; }
    .tiles span { padding: 10px 12px; border-radius: 12px; background: #f5f6f8; }
    .tiles small { color: #5b6b78; display: block; }
    .tiles b { font-size: 20px; }
    h2 { margin: 6px 0 0; font-size: 16px; }
    table { width: 100%; border-collapse: collapse; }
    td, th { text-align: left; padding: 7px 8px; border-bottom: 1px solid #e6eaee; vertical-align: top; }
    th { font-size: 12px; color: #5b6b78; }
    .sec { font-weight: 900; color: #1d6fb8; }
    .miss { color: #c0392b; font-weight: 800; }
    .open h2 { color: #c0392b; }
    .ok h2 { color: #1f8a5b; }
    .bt { display: inline-block; margin-left: 3px; padding: 0 6px; border-radius: 999px; font-size: 11px; font-weight: 800; line-height: 17px; vertical-align: 1px; }
    .tiles.four { grid-template-columns: repeat(4, 1fr); }
    @media print { .bar { display: none; } .bt { border: 1px solid currentColor; } }
</style>
</head>
<body>
{{-- Part 89 (board 124): customers with 2 or more boxes in this container, complete or not (read-only) --}}
<div class="bar"><strong>Combos · container {{ $container->container_no }}</strong><button type="button" onclick="window.print()">Print</button></div>
@php
    // Part 120 (board 150 A): a box type tag after each box number; the same type always gets the same colour
    $palette = ['#7c3aed', '#0f766e', '#b45309', '#be185d', '#1d4ed8', '#15803d', '#9a3412', '#475569'];
    $tag = function (string $no, array $types) use ($palette): string {
        $t = $types[$no] ?? '';
        if ($t === '') {
            return e($no);
        }
        $c = $palette[crc32(strtolower($t)) % count($palette)];

        return e($no).'<span class="bt" style="background:'.$c.'1a;color:'.$c.'">'.e($t).'</span>';
    };
    $allTypes = $combos->flatMap(fn ($r) => array_values($r['types'] ?? []))->map(fn ($t) => $t === '' ? '—' : $t)->countBy()->sortDesc();
@endphp
<main>
    <div class="tiles four">
        <span><small>Customers with 2+ boxes</small><b>{{ $combos->count() }}</b></span>
        <span><small>Combo boxes</small><b>{{ $combos->sum('of') }}</b></span>
        <span><small>Not complete</small><b>{{ $open->count() }}</b></span>
        <span><small>Box types</small><b style="font-size:14px;line-height:1.35;display:block">{{ $allTypes->map(fn ($n, $t) => $n.' '.$t)->take(5)->join(' · ') ?: '—' }}</b></span>
    </div>
    @foreach (['open' => ['Not complete', $open], 'ok' => ['Complete', $done]] as $k => [$title, $rows])
        <section class="{{ $k }}">
            <h2>{{ $title }} · {{ $rows->count() }}</h2>
            @if ($rows->isEmpty())
                <p style="color:#5b6b78">None.</p>
            @else
                <table>
                    <tr><th>Section</th><th>Customer</th><th>Off the container</th><th>Boxes</th></tr>
                    @foreach ($rows as $r)
                        <tr>
                            <td class="sec">{{ $r['section'] ?? '—' }}</td>
                            <td>{{ $r['name'] }}</td>
                            <td>{{ $r['off'] }} of {{ $r['of'] }}</td>
                            <td>{!! collect($r['boxes'])->map(fn ($b) => $tag((string) $b, $r['types'] ?? []))->join(', ') !!}@if ($r['missing'])<br><span class="miss">Missing: {!! collect($r['missing'])->map(fn ($b) => $tag((string) $b, $r['types'] ?? []))->join(', ') !!}</span>@endif</td>
                        </tr>
                    @endforeach
                </table>
            @endif
        </section>
    @endforeach
</main>
</body>
</html>
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/ComboLanePart89Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ComboLanePart89Test.php' <<'DISPATCH_FILE_END_2'
<?php

// Part 89 (board 124): same set-up as WarehouseSectionsTest

use App\Filament\Pages\WarehouseSections;
use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Models\Boxes\SetSplit;
use App\Models\Boxes\WhSection;
use App\Models\Boxes\WhSpot;
use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\TripOverride;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Boxes\Crossdock;
use App\Support\Boxes\Sections;
use App\Support\Boxes\TruckSets;
use App\Support\Trips\TripRules;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Sections::forget();
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $base = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user = $base->replicate()->fill(['email' => 'sec-wh@example.com']);
    $this->user->save();
    $this->wade = $base->replicate()->fill(['email' => 'wade2@example.com', 'first_name' => 'Wade']);
    $this->wade->save();
    $this->wh = $this->user->warehouse_id;
    $this->tarlac = Warehouse::create(['name' => 'Tarlac Warehouse', 'address' => 'MacArthur Hwy', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'zip_code' => '2300', 'mobile_number' => '0917', 'email' => 't@example.com', 'user_id' => $this->user->id]);
    $this->main = Logistichub::where('is_company', false)->firstOrFail();
    $this->cebu = Logistichub::where('is_company', true)->firstOrFail();

    $mk = fn ($code, $name, $kind, $prov, $extra = []) => WhSection::create(['warehouse_id' => $this->wh, 'code' => $code, 'name' => $name, 'kind' => $kind, 'provinces' => $prov, 'color' => '#1d6fb8'] + $extra);
    $this->A = $mk('A', 'Manila trucks', 'area', ['Metro Manila', 'Cavite'], ['logistichub_id' => $this->main->id]);
    $this->C = $mk('C', 'Cebu hub', 'area', ['Cebu', 'Bohol'], ['logistichub_id' => $this->cebu->id]);
    $this->T = $mk('T', 'Tarlac', 'area', ['Tarlac', 'Nueva Ecija'], ['to_warehouse_id' => $this->tarlac->id]);
    $this->X = $mk('X', 'Check address', 'check', null);

    $demo = Container::where('warehouse_id', $this->wh)->firstOrFail();
    $this->container = $demo->replicate()->fill(['container_no' => 'MSKU7712040', 'is_unloaded' => false, 'is_active' => true]);
    $this->container->save();
    $other = $demo->replicate()->fill(['container_no' => 'OTHR0000001', 'is_unloaded' => false, 'is_active' => true]);
    $other->save();
    $tpl = Invoice::where('container_id', $demo->id)->firstOrFail();
    $box = function (string $no, string $name, string $province, ?int $container = null) use ($tpl) {
        $b = $tpl->replicate()->fill(['invoice' => $no, 'container_id' => $container ?? $this->container->id, 'receiver_name' => $name, 'receiver_mobile_no' => '0917'.crc32($name),
            'receiver_province' => $province, 'receiver_city' => 'Mandaue City', 'is_verified' => false, 'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh, 'verified_by' => null, 'wh_section_id' => null, 'set_key' => null]);
        $b->save();

        return $b;
    };
    $this->maria1 = $box('S-101', 'Maria Santos', 'Province of Cebu');
    $this->maria2 = $box('S-102', 'Maria Santos', 'Cebu');
    $this->liza1 = $box('S-201', 'Liza Gomez', 'Cebu');
    $this->liza2 = $box('S-202', 'Liza Gomez', 'Cebu', $other->id);
    $this->rosa = $box('S-301', 'Rosa Lim', 'Tarlac');
    $this->ben = $box('S-302', 'Ben Uy', 'Nueva Ecija');
    $this->nop = $box('S-401', 'Joy Tan', '');
    $this->otherContainer = $other;
    $this->box = $box;
});

function unloadLanes($test)
{
    return Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $test->container->id)->call('loadExtras');
}

// Part 89 (board 124): COMBO lane / SINGLE lane on the unload screen; Scan and Take picture unchanged
it('says COMBO LANE when 2 or more boxes of the customer came in this container, else SINGLE LANE', function () {
    $this->actingAs($this->user);
    unloadLanes($this)->call('scan', 'S-101')
        ->assertSet('route.code', 'C')->assertSet('route.lane', 'combo')->assertSee('COMBO LANE')->assertSee('box 1 of 2')
        ->call('dismiss')->call('scan', 'S-201')   // Liza's other box is in another container: alone here
        ->assertSet('route.lane', 'single')->assertSee('SINGLE LANE')->assertSee('in another container')
        ->call('dismiss')->call('scan', 'S-401')   // Check address: no lane
        ->assertSet('route.code', 'X')->assertDontSee('SINGLE LANE')->assertDontSee('COMBO LANE');
});

it('lists the combos of a container: complete or not, and what is missing', function () {
    $this->actingAs($this->user);
    $this->maria1->forceFill(['is_verified' => true, 'wh_section_id' => $this->C->id])->save();

    $combos = \App\Support\Boxes\Lanes::combos($this->container->fresh());
    expect($combos)->toHaveCount(1)
        ->and($combos[0]['name'])->toBe('Maria Santos')->and($combos[0]['section'])->toBe('C')
        ->and($combos[0]['off'])->toBe(1)->and($combos[0]['of'])->toBe(2)->and($combos[0]['missing'])->toBe(['S-102']);

    $this->get(route('containers.combos', $this->container->id))->assertOk()
        ->assertSee('Customers with 2+ boxes')->assertSee('Maria Santos')->assertSee('Missing: S-102')
        ->assertDontSee('Liza Gomez'); // only one of her boxes is in this container
});

it('prints a COMBO and a SINGLE sign for every section', function () {
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->get(route('sections.lane-signs', ['warehouse' => $this->wh]))->assertOk()
        ->assertSee('COMBO')->assertSee('SINGLE')->assertSee('Cebu hub')->assertSee('Tarlac')->assertDontSee('Check address');
});

it('shows the box type after each box number (Part 120, board 150 A)', function () {
    $this->actingAs($this->user);
    $this->maria1->forceFill(['is_verified' => true, 'boxtype' => 'jumbo'])->save();
    \App\Models\Invoice::where('invoice', 'S-102')->update(['boxtype' => 'Regular']);

    $combos = \App\Support\Boxes\Lanes::combos($this->container->fresh());
    expect($combos[0]['types'])->toMatchArray(['S-102' => 'Regular'])
        ->and(array_values($combos[0]['types']))->toContain('Jumbo');

    $this->get(route('containers.combos', $this->container->id))->assertOk()
        ->assertSee('Box types')->assertSee('Jumbo')->assertSee('Regular')->assertSee('Missing: S-102');
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ComboLanePart89Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
