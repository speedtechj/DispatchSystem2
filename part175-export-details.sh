#!/usr/bin/env bash
#
# Dispatch System — Part 175: section export every detail
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part175-export-details.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Warehouse/Pages/Sections.php' 'tests/Feature/CountLeftPart164Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 2 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Sections.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Sections.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Models\Boxes\WhCount;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Whtripinvoice;
use App\Support\Boxes\SectionCount;
use App\Support\Boxes\Sections as SectionList;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/** Warehouse → Sections: the sections of this warehouse (set by Admin), boxes in each, find a box, print labels. */
class Sections extends Page
{
    protected string $view = 'filament.boxes.sections-view';

    protected static string|UnitEnum|null $navigationGroup = 'Warehouse';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedSquares2x2;

    protected static ?string $navigationLabel = 'Sections';

    protected static ?string $title = 'Warehouse sections';

    protected static ?string $slug = 'sections';

    public string $find = '';

    /** Part 164d (board 173): the section opened below the list, and its tab (left / counted / all). */
    public ?int $openSec = null;

    public string $secTab = 'left';

    public function openSection(?int $id): void
    {
        $this->openSec = $this->openSec === $id ? null : $id;
        $this->secTab = 'left';
    }

    public function setSecTab(string $t): void
    {
        $this->secTab = in_array($t, ['left', 'counted', 'all'], true) ? $t : 'left';
    }

    /** Part 165: the open section's boxes of this tab (left / counted / all) as a file for Excel. */
    public function exportSection(): ?\Symfony\Component\HttpFoundation\StreamedResponse
    {
        $d = $this->openSec ? $this->sectionDetail(SectionList::of(Auth::user()?->warehouse_id), 5000) : null;
        if (! $d) {
            return null;
        }
        $tab = ['left' => 'left', 'counted' => 'counted', 'all' => 'all'][$this->secTab] ?? 'left';
        $name = 'section-'.preg_replace('/[^A-Za-z0-9]+/', '', $d['s']->code).'-'.$tab.'-'.now()->format('Ymd-Hi').'.csv';

        $more = static::exportDetails($d['rows']->pluck('id')->all());

        return response()->streamDownload(function () use ($d, $tab, $more) {
            $out = fopen('php://output', 'w');
            fwrite($out, "\xEF\xBB\xBF"); // Excel reads the letters right
            fputcsv($out, ['Box', 'Consolidator', 'Container', 'Batch', 'Sender', 'Receiver', 'Address', 'Barangay', 'City', 'Province', 'Section', 'State', 'Trip', 'Trip type']);
            foreach ($d['rows'] as $b) {
                $m = $more[$b->id] ?? [];
                fputcsv($out, [$b->invoice, $b->consolidator?->company_name ?? $b->location_code, $m['container'] ?? '', $m['batch'] ?? '',
                    $m['sender'] ?? '', $m['receiver'] ?? '', $m['address'] ?? '', $m['barangay'] ?? '', $b->receiver_city, $b->receiver_province,
                    $d['s']->code, $tab === 'all' ? '' : ucfirst($tab), $m['trip'] ?? '', $m['tripType'] ?? '']);
            }
            fclose($out);
        }, $name, ['Content-Type' => 'text/csv; charset=UTF-8']);
    }

    /**
     * Part 175: more columns for the export, read in a few queries for all boxes at once:
     * container, batch, sender, receiver, address, barangay, and the open trip the box is on.
     *
     * @param  array<int, int>  $ids
     * @return array<int, array<string, string>>
     */
    public static function exportDetails(array $ids): array
    {
        $out = [];
        foreach (array_chunk($ids, 1000) as $chunk) {
            $boxes = \Illuminate\Support\Facades\DB::table('invoices')->leftJoin('containers', 'containers.id', '=', 'invoices.container_id')->whereIn('invoices.id', $chunk)
                ->get(['invoices.id', 'invoices.sender_name', 'invoices.receiver_name', 'invoices.receiver_address', 'invoices.receiver_barangay', 'invoices.batchno', 'containers.container_no', 'containers.batch_no']);
            foreach ($boxes as $b) {
                $out[$b->id] = ['container' => (string) $b->container_no, 'batch' => (string) ($b->batchno ?: $b->batch_no),
                    'sender' => (string) $b->sender_name, 'receiver' => (string) $b->receiver_name, 'address' => (string) $b->receiver_address, 'barangay' => (string) $b->receiver_barangay];
            }
            foreach (\Illuminate\Support\Facades\DB::table('tripinvoices')->join('deliverylogs', 'deliverylogs.id', '=', 'tripinvoices.deliverylog_id')
                ->whereIn('tripinvoices.invoice_id', $chunk)->where('deliverylogs.is_active', true)->orderBy('tripinvoices.id')->get(['tripinvoices.invoice_id', 'deliverylogs.trip_number']) as $t) {
                $out[$t->invoice_id]['trip'] = (string) $t->trip_number;
                $out[$t->invoice_id]['tripType'] = 'Delivery trip';
            }
            if (\Illuminate\Support\Facades\Schema::hasTable('whtripinvoices')) {
                foreach (\Illuminate\Support\Facades\DB::table('whtripinvoices')->join('whdeliverylogs', 'whdeliverylogs.id', '=', 'whtripinvoices.whdeliverylog_id')
                    ->whereIn('whtripinvoices.invoice_id', $chunk)->where('whdeliverylogs.is_active', true)->orderBy('whtripinvoices.id')->get(['whtripinvoices.invoice_id', 'whdeliverylogs.trip_number']) as $t) {
                    if (empty($out[$t->invoice_id]['trip'])) {
                        $out[$t->invoice_id]['trip'] = (string) $t->trip_number;
                        $out[$t->invoice_id]['tripType'] = 'Warehouse trip';
                    }
                }
            }
        }

        return $out;
    }

    /** @return array<string, mixed>|null */
    protected function sectionDetail(\Illuminate\Support\Collection $list, int $limit = 200): ?array
    {
        $s = $this->openSec ? $list->firstWhere('id', $this->openSec) : null;
        if (! $s || ! SectionCount::ready()) {
            return null;
        }
        $c = SectionCount::current($s);
        $scanned = $c ? \App\Models\Boxes\WhCountScan::where('wh_count_id', $c->id)->pluck('invoice_id')->all() : [];
        $cols = ['invoices.id', 'invoices.invoice', 'invoices.location_code', 'invoices.receiver_city', 'invoices.receiver_province'];
        $all = SectionCount::expected($s);
        $left = (clone $all)->whereNotIn('invoices.id', $scanned ?: [0]);
        $q = match ($this->secTab) {
            'counted' => Invoice::query()->whereIn('id', $scanned ?: [0]),
            'all' => clone $all,
            default => clone $left,
        };

        return ['s' => $s, 'count' => $c, 'who' => $c?->user_id ? \App\Models\User::whereKey($c->user_id)->value('first_name') : null,
            'inSystem' => (clone $all)->count(), 'counted' => count($scanned), 'left' => (clone $left)->count(),
            'rows' => $q->with('consolidator:id,code,company_name')->orderBy('invoice')->limit($limit)->get($this->secTab === 'counted' ? ['id', 'invoice', 'location_code', 'receiver_city', 'receiver_province'] : $cols)];
    }

    public static function canAccess(): bool
    {
        return SectionList::ready() && (bool) Auth::user()?->warehouse_id;
    }

    protected function getViewData(): array
    {
        $wh = Auth::user()?->warehouse_id;
        // Part 153: every section counted with two queries (one per section was 3.9 s)
        $list = SectionList::of($wh);
        $ids = $list->pluck('id')->all();
        $ready = SectionCount::ready();
        $boxes = $ready ? SectionCount::expectedCounts($ids)
            : Invoice::query()->whereIn('wh_section_id', $ids)->toBase()->selectRaw('wh_section_id as s, count(*) as n')->groupBy('wh_section_id')->pluck('n', 's')->all();
        $last = $ready && $ids ? WhCount::query()->whereIn('wh_section_id', $ids)->whereNotNull('finished_at')
            ->whereIn('id', WhCount::query()->toBase()->selectRaw('max(id)')->whereIn('wh_section_id', $ids)->whereNotNull('finished_at')->groupBy('wh_section_id'))
            ->get()->keyBy('wh_section_id') : collect();
        $open = $ready && $ids ? WhCount::query()->whereIn('wh_section_id', $ids)->whereNull('finished_at')->get()->keyBy('wh_section_id') : collect();
        $sections = $list->map(fn ($s) => [
            's' => $s,
            'boxes' => (int) ($boxes[$s->id] ?? 0),
            'counted' => $last[$s->id] ?? null,
            'open' => $open[$s->id] ?? null, // Part 164d: a count going on now
        ]);
        $hits = [];
        $code = mb_strtoupper(trim($this->find));
        if ($code !== '') {
            // two boxes can share a number (board 57): every box not delivered, this warehouse first; none open: the last one
            $all = Invoice::with(['whSection', 'verifiedBy:id,first_name,last_name', 'container:id,container_no,batch_no'])->where('invoice', $code)->latest('id')->get();
            $open = $all->reject(fn ($b) => (bool) $b->is_delivered)->sortBy(fn ($b) => $wh && (int) $b->warehouse_id === (int) $wh ? 0 : 1)->values();
            foreach (($open->isNotEmpty() ? $open : $all->take(1)) as $box) {
                $trip = Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->latest('id')->first();
                $wtrip = Whtripinvoice::with('whdeliverylog:id,trip_number')->where('invoice_id', $box->id)->where('is_unloaded', false)->latest('id')->first();
                $hits[] = ['box' => $box, 'from' => $box->sender_name, 'where' => match (true) {
                    (bool) $box->is_delivered => 'Delivered',
                    (bool) $trip?->is_loaded => 'Loaded on trip '.$trip->deliverylog?->trip_number,
                    (bool) $wtrip?->is_loaded => 'On the truck to another warehouse (trip '.$wtrip->whdeliverylog?->trip_number.')',
                    (bool) $box->whSection => 'Section '.$box->whSection->code.' · '.$box->whSection->name.($trip ? ' · on trip '.$trip->deliverylog?->trip_number.', not loaded yet' : ''),
                    ! $box->is_verified => 'Not unloaded yet (container '.$box->container?->container_no.')',
                    default => 'In the warehouse, no section',
                }];
            }
        }

        $secDetail = $this->sectionDetail($list);

        return [
            'secDetail' => $secDetail, // Part 164d
            'sections' => $sections,
            'labelScan' => SectionList::labelScan($wh),
            'labelsUrl' => $wh && $sections->isNotEmpty() ? route('sections.labels', ['warehouse' => $wh]) : null,
            'hits' => $hits, 'hit' => $hits[0] ?? null, 'code' => $code,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- tests/Feature/CountLeftPart164Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CountLeftPart164Test.php.ds-new' <<'DISPATCH_FILE_END_1'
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

it('shows the office the boxes left of a section while it is counted (Part 164d)', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'count')->call('pick', $this->C->id)->call('scan', 'CNT-1');
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(WarehouseSectionsView::class)->assertSee('Counting now')
        ->call('openSection', $this->C->id)->assertSee('in the system')->assertSee('CNT-2')
        ->call('setSecTab', 'counted')->assertSee('CNT-1');
});

it('exports the boxes left of a section for Excel (Part 165)', function () {
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Livewire::test(WarehouseSectionsView::class)->call('openSection', $this->C->id)
        ->call('exportSection')->assertFileDownloaded();
});

it('puts container, batch, sender, receiver, address, barangay and trip in the export (Part 175)', function () {
    $this->b->forceFill(['sender_name' => 'Test Sender', 'receiver_name' => 'Test Receiver', 'receiver_address' => '12 Test St.', 'receiver_barangay' => 'Brgy. Test', 'batchno' => 'B-99'])->saveQuietly();
    $m = \App\Filament\Warehouse\Pages\Sections::exportDetails([$this->b->id, $this->c->id]);
    expect($m[$this->b->id]['sender'])->toBe('Test Sender')
        ->and($m[$this->b->id]['receiver'])->toBe('Test Receiver')
        ->and($m[$this->b->id]['address'])->toBe('12 Test St.')
        ->and($m[$this->b->id]['barangay'])->toBe('Brgy. Test')
        ->and($m[$this->b->id]['batch'])->toBe('B-99')
        ->and($m)->toHaveKey($this->c->id);
});
DISPATCH_FILE_END_1

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Warehouse/Pages/Sections.php.ds-new' 'app/Filament/Warehouse/Pages/Sections.php'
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
