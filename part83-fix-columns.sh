#!/usr/bin/env bash
#
# Dispatch System — Part 83: Fix columns from manifest
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part83-fix-columns.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Maintenance.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Maintenance.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Dev\Dev;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Part 49 (board 91, Maintenance at accounts). */
class Maintenance extends Page
{
    use DevOnly;
    use \Livewire\WithFileUploads;

    /** Part 83 (board 119): Fix columns from manifest. */
    public string $fixSearch = '';

    public ?int $fixContainer = null;

    public $fixFile = null;

    public ?string $fixPath = null;

    public ?string $fixName = null;

    /** @var list<string> */
    public array $fixHeaders = [];

    public $fixInvoiceCol = null;

    public $fixReceiverCol = null;

    /** @var array<string, ?int> */
    public array $fixMap = [];

    /** @var array<string, bool> */
    public array $fixOn = [];

    public ?array $fixPlan = null;

    public bool $fixOnlyChanges = false;

    public ?array $fixDone = null;

    public function pickFixContainer(int $id): void
    {
        $this->fixContainer = $id;
        $this->fixPlan = null;
        $this->fixDone = null;
    }

    public function updatedFixFile(): void
    {
        $this->validate(['fixFile' => 'required|file|max:20480']);
        $ext = strtolower($this->fixFile->getClientOriginalExtension());
        try {
            $this->fixName = $this->fixFile->getClientOriginalName();
            $this->fixPath = $this->fixFile->storeAs('fix-columns', now()->format('YmdHis').'-'.\Illuminate\Support\Str::random(6).'.'.$ext, 'local');
            $read = \App\Support\Manifest\FixColumns::read(\Illuminate\Support\Facades\Storage::disk('local')->path($this->fixPath), $ext);
        } catch (\Throwable $e) {
            $this->fixPath = null;
            Notification::make()->title('Could not read the file')->body($e->getMessage())->danger()->send();

            return;
        }
        $this->fixHeaders = $read['headers'];
        $g = \App\Support\Manifest\FixColumns::guess($read['headers']);
        $this->fixInvoiceCol = $g['invoice'];
        $this->fixReceiverCol = $g['receiver_name'];
        foreach (array_keys(\App\Support\Manifest\FixColumns::FIELDS) as $f) {
            $this->fixMap[$f] = $g[$f] ?? null;
            $this->fixOn[$f] = in_array($f, \App\Support\Manifest\FixColumns::DEFAULT_ON, true);
        }
        $this->fixPlan = null;
        $this->fixDone = null;
        $this->fixFile = null;
    }

    /** @return array{0: ?\App\Models\Container, 1: array} */
    protected function fixBuild(): array
    {
        $c = $this->fixContainer ? \App\Models\Container::find($this->fixContainer) : null;
        $map = collect($this->fixOn)->filter()->keys()->mapWithKeys(fn ($f) => [$f => $this->fixMap[$f] ?? null])->filter(fn ($v) => $v !== null && $v !== '')->map(fn ($v) => (int) $v)->all();
        if (! $c || ! $this->fixPath || $this->fixInvoiceCol === null || $this->fixInvoiceCol === '' || ! $map) {
            return [$c, []];
        }
        $ext = pathinfo($this->fixPath, PATHINFO_EXTENSION);
        $rows = \App\Support\Manifest\FixColumns::read(\Illuminate\Support\Facades\Storage::disk('local')->path($this->fixPath), $ext)['rows'];

        return [$c, \App\Support\Manifest\FixColumns::plan($c, $rows, (int) $this->fixInvoiceCol, $this->fixReceiverCol === null || $this->fixReceiverCol === '' ? null : (int) $this->fixReceiverCol, $map)];
    }

    public function previewFix(): void
    {
        [$c, $plan] = $this->fixBuild();
        if (! $plan) {
            Notification::make()->title('Pick the container, the file, the invoice column and at least one column to fix.')->warning()->send();

            return;
        }
        $this->fixPlan = $plan;
        $this->fixDone = null;
    }

    public function applyFix(): void
    {
        [$c, $plan] = $this->fixBuild();
        if (! $plan || ! $this->fixPlan) {
            return;
        }
        $n = \App\Support\Manifest\FixColumns::apply($c, $plan, \Illuminate\Support\Facades\Auth::user(), (string) $this->fixName);
        $this->fixDone = ['n' => $n, 'fields' => collect($this->fixOn)->filter()->keys()->map(fn ($f) => \App\Support\Manifest\FixColumns::FIELDS[$f])->join(' and '),
            'file' => $this->fixName, 'by' => \Illuminate\Support\Facades\Auth::user()?->first_name, 'at' => now()->format('g:i A')];
        $this->fixPlan = null;
        Notification::make()->title($n.' boxes fixed')->success()->send();
    }

    protected string $view = 'filament.dev.maintenance';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedWrenchScrewdriver;

    protected static ?string $navigationLabel = 'Maintenance at accounts';

    protected static ?string $title = 'Maintenance at accounts';

    protected static ?string $slug = 'maintenance';

    protected static ?int $navigationSort = 4;

    /** Part 81 (board 118): Clean old trips. Check first (nothing changes), then Fix. */
    public ?array $stale = null;

    public ?array $staleDone = null;

    public function checkStale(): void
    {
        $this->stale = \App\Support\Trips\StaleTrips::check();
        $this->staleDone = null;
        \App\Models\AppSetting::put('dev.stale_checked', now()->toIso8601String());
    }

    public function fixStale(): void
    {
        if (! $this->stale) {
            Notification::make()->title('Check old trips first.')->warning()->send();

            return;
        }
        $this->staleDone = \App\Support\Trips\StaleTrips::fix(\Illuminate\Support\Facades\Auth::user());
        $this->staleDone['by'] = \Illuminate\Support\Facades\Auth::user()?->first_name;
        $this->staleDone['at'] = now()->format('g:i A');
        $this->staleDone['office'] = $this->stale['office'] ?? 0;
        $this->stale = null;
        Notification::make()->title($this->staleDone['total'].' fixed')->body('Backup: '.$this->staleDone['file'])->success()->send();
    }

    public function clearCache(): void
    {
        Artisan::call('optimize:clear');
        if (app()->environment('production')) {
            Artisan::call('optimize');
        }
        Dev::log('tool', ['tool' => 'clear_cache']);
        Notification::make()->title('Na-clear ang cache.')->success()->send();
    }

    public function retryFailed(): void
    {
        $n = Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0;
        if ($n) {
            Artisan::call('queue:retry', ['id' => ['all']]);
        }
        Dev::log('tool', ['tool' => 'retry_failed', 'n' => $n]);
        Notification::make()->title($n ? $n.' job ang ibinalik sa queue.' : 'Walang bumagsak na job.')->success()->send();
    }

    /** Demo data: local only, and only in an empty database (a fresh Mac install). */
    public static function canDemo(): bool
    {
        return app()->environment('local') && Schema::hasTable('invoices') && Invoice::count() === 0;
    }

    public function demo(): void
    {
        abort_unless(static::canDemo(), 403);
        Artisan::call('db:seed', ['--class' => 'Database\\Seeders\\DemoSeeder', '--force' => true]);
        Dev::log('tool', ['tool' => 'demo_data']);
        Notification::make()->title('Nailagay ang demo data. Password ng lahat: password')->success()->send();
    }

    protected function getViewData(): array
    {
        return [
            'fixContainers' => \App\Models\Container::query()->when(trim($this->fixSearch) !== '', fn ($q) => $q->where('container_no', 'like', '%'.trim($this->fixSearch).'%'))
                ->with(['consolidator:id,company_name'])->withCount('invoices')->latest('id')->take(6)->get(),
            'fixPicked' => $this->fixContainer ? \App\Models\Container::withCount('invoices')->find($this->fixContainer) : null,
            'staleChecked' => rescue(fn () => ($v = \App\Models\AppSetting::get('dev.stale_checked')) ? \Illuminate\Support\Carbon::parse($v)->format('M j · g:i A') : null, null, false),
            'failed' => Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0,
            'canDemo' => static::canDemo(),
            'devs' => Dev::ready() ? User::where('is_developer', true)->orderBy('email')->get(['id', 'email', 'first_name', 'is_active', 'updated_at']) : collect(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Manifest/FixColumns.php
mkdir -p 'app/Support/Manifest'
cat > 'app/Support/Manifest/FixColumns.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Manifest;

use App\Models\Container;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use Illuminate\Support\Facades\DB;
use OpenSpout\Reader\CSV\Reader as CsvReader;
use OpenSpout\Reader\XLSX\Reader as XlsxReader;

/**
 * Part 83 (board 119): Dev panel › Maintenance › Fix columns from manifest.
 * A container imported with the wrong columns (e.g. the mobile in Boxtype) is fixed from its manifest file:
 * only the ticked columns change, matched by invoice number (and receiver when two boxes share a number).
 * Nothing is deleted or added, no status is sent.
 */
class FixColumns
{
    public const FIELDS = [
        'receiver_mobile_no' => 'Mobile No',
        'boxtype' => 'Boxtype',
        'receiver_home_no' => 'Home No',
        'receiver_name' => 'Receiver',
        'receiver_address' => 'Address',
        'receiver_province' => 'Province',
        'receiver_city' => 'City',
        'receiver_barangay' => 'Barangay',
    ];

    /** Ticked at first: the two columns that were mixed up. */
    public const DEFAULT_ON = ['receiver_mobile_no', 'boxtype'];

    /** Words in a header that point to a column. */
    protected const GUESS = [
        'invoice' => ['invoice', 'inv no', 'inv#', 'box no', 'box #', 'tracking', 'hawb', 'waybill'],
        'receiver_name' => ['receiver name', 'consignee name', 'receiver', 'consignee', 'recipient'],
        'receiver_mobile_no' => ['mobile', 'cell', 'contact', 'phone', 'cp no', 'cp#'],
        'receiver_home_no' => ['home', 'landline', 'tel'],
        'boxtype' => ['box type', 'boxtype', 'box size', 'type of box', 'box'],
        'receiver_address' => ['address', 'street'],
        'receiver_province' => ['province'],
        'receiver_city' => ['city', 'municipality', 'town'],
        'receiver_barangay' => ['barangay', 'brgy'],
    ];

    /**
     * The first sheet: the header row (the first row with 3 or more filled cells) and the rows under it.
     *
     * @return array{headers: list<string>, rows: list<list<string>>}
     */
    public static function read(string $path, string $ext): array
    {
        $ext = strtolower($ext);
        if (! in_array($ext, ['xlsx', 'csv', 'txt'], true)) {
            throw new \InvalidArgumentException('Use the manifest as Excel (.xlsx) or CSV. For an old .xls file, open it in Excel and save it as .xlsx.');
        }
        if ($ext === 'xlsx') {
            $reader = new XlsxReader;
        } else {
            // CSV: comma, semicolon or tab, whichever the first line uses most
            $first = (string) fgets(fopen($path, 'r'));
            $opt = new \OpenSpout\Reader\CSV\Options;
            $opt->FIELD_DELIMITER = collect([',' => substr_count($first, ','), ';' => substr_count($first, ';'), "\t" => substr_count($first, "\t")])->sortDesc()->keys()->first() ?: ',';
            $reader = new CsvReader($opt);
        }
        $reader->open($path);
        $headers = null;
        $rows = [];
        foreach ($reader->getSheetIterator() as $sheet) {
            foreach ($sheet->getRowIterator() as $row) {
                $cells = array_map(fn ($v) => $v instanceof \DateTimeInterface ? $v->format('Y-m-d') : trim((string) $v), $row->toArray());
                if (count(array_filter($cells, fn ($c) => $c !== '')) === 0) {
                    continue;
                }
                if ($headers === null) {
                    if (count(array_filter($cells, fn ($c) => $c !== '')) >= 3) {
                        $headers = $cells;
                    }

                    continue;
                }
                $rows[] = $cells;
                if (count($rows) >= 10000) {
                    break 2;
                }
            }
            break; // first sheet only
        }
        $reader->close();

        return ['headers' => array_values($headers ?? []), 'rows' => $rows];
    }

    /** @return array<string, ?int> field (and 'invoice') => the column it most likely is */
    public static function guess(array $headers): array
    {
        $out = [];
        $taken = [];
        foreach (self::GUESS as $field => $words) {
            $out[$field] = null;
            foreach ($words as $w) {
                foreach ($headers as $i => $h) {
                    $h = strtolower(trim((string) $h));
                    if ($h !== '' && ! in_array($i, $taken, true) && str_contains($h, $w)) {
                        $out[$field] = $i;
                        $taken[] = $i;
                        break 2;
                    }
                }
            }
        }

        return $out;
    }

    /** Invoice numbers match even when Excel dropped the leading zeros (0141764 = 141764). */
    public static function key(?string $v): string
    {
        $v = strtoupper(preg_replace('/\s+/', '', trim((string) $v)));

        return ctype_digit($v) ? (ltrim($v, '0') ?: '0') : $v;
    }

    protected static function norm(?string $v): string
    {
        return strtoupper(preg_replace('/\s+/', ' ', trim((string) $v)));
    }

    /**
     * What would change. Nothing is saved.
     *
     * @param  array<string, int>  $map  field => column of the file (ticked fields only)
     * @return array{change: int, same: int, missing: int, extra: int, rows: list<array>}
     */
    public static function plan(Container $c, array $rows, int $invoiceCol, ?int $receiverCol, array $map): array
    {
        $byInvoice = [];
        foreach ($rows as $r) {
            $no = trim((string) ($r[$invoiceCol] ?? ''));
            if ($no !== '') {
                $byInvoice[self::key($no)][] = $r;
            }
        }
        $boxes = Invoice::where('container_id', $c->id)->orderBy('id')->get(array_merge(['id', 'invoice', 'receiver_name'], array_keys($map)));
        $seen = [];
        $out = ['change' => 0, 'same' => 0, 'missing' => 0, 'extra' => 0, 'rows' => []];
        foreach ($boxes as $box) {
            $key = self::key($box->invoice);
            $cands = $byInvoice[$key] ?? [];
            if (count($cands) > 1 && $receiverCol !== null) {
                $cands = array_values(array_filter($cands, fn ($r) => self::norm($r[$receiverCol] ?? '') === self::norm($box->receiver_name))) ?: $cands;
            }
            if (! $cands) {
                $out['missing']++;
                $out['rows'][] = ['id' => $box->id, 'invoice' => $box->invoice, 'receiver' => $box->receiver_name, 'state' => 'missing', 'diff' => []];

                continue;
            }
            $seen[$key] = true;
            $file = $cands[0];
            $diff = [];
            foreach ($map as $field => $col) {
                $new = trim((string) ($file[$col] ?? ''));
                $old = (string) $box->{$field};
                if ($new !== '' && $new !== trim($old)) {
                    $diff[$field] = [$old, mb_substr($new, 0, 255)];
                }
            }
            $diff ? $out['change']++ : $out['same']++;
            $out['rows'][] = ['id' => $box->id, 'invoice' => $box->invoice, 'receiver' => $box->receiver_name, 'state' => $diff ? 'change' : 'same', 'diff' => $diff];
        }
        $out['extra'] = count(array_diff_key($byInvoice, $seen));

        return $out;
    }

    /** Save the changes of a plan; one Box history line per box. Returns how many boxes changed. */
    public static function apply(Container $c, array $plan, ?User $by, string $file): int
    {
        $n = 0;
        DB::transaction(function () use ($c, $plan, $by, $file, &$n) {
            foreach ($plan['rows'] as $r) {
                if ($r['state'] !== 'change') {
                    continue;
                }
                // a query update: no model events, so no status goes to the consolidator
                Invoice::whereKey($r['id'])->where('container_id', $c->id)->update(array_map(fn ($d) => $d[1], $r['diff']));
                $what = collect($r['diff'])->map(fn ($d, $f) => (self::FIELDS[$f] ?? $f).': '.($d[0] === '' ? '—' : $d[0]).' → '.$d[1])->join(' · ');
                BoxEvents::log((int) $r['id'], 'office', 'Fixed from manifest: '.collect(array_keys($r['diff']))->map(fn ($f) => self::FIELDS[$f] ?? $f)->join(', '),
                    ['user' => $by, 'detail' => mb_substr($what.' · '.$file, 0, 250), 'result' => 'info']);
                $n++;
            }
        });
        \App\Support\Dev\Dev::log('tool', ['tool' => 'fix_columns', 'container' => $c->container_no, 'changed' => $n, 'file' => $file]);

        return $n;
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/dev/maintenance.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/maintenance.blade.php' <<'DISPATCH_FILE_END_2'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Clear cache</b><small class="text-[12.5px] text-slate-500">Kapag hindi lumalabas ang bagong page o menu pagkatapos ng update.</small><button type="button" wire:click="clearCache" class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">I-clear</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Retry failed jobs</b><small class="text-[12.5px] text-slate-500">{{ $failed }} job ang bumagsak.</small><button type="button" wire:click="retryFailed" @disabled(! $failed) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Retry</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Demo data</b><small class="text-[12.5px] text-slate-500">Sa Mac lang (local) at sa walang lamang database. Patay sa server.</small><button type="button" wire:click="demo" wire:confirm="Ilagay ang demo data?" @disabled(! $canDemo) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Ilagay</button></span>
    </div>
    {{-- Part 83 (board 119): Fix columns from manifest (developer only) --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Fix columns from manifest</b><small class="rounded-full bg-slate-100 px-2 py-0.5 font-bold text-slate-500 dark:bg-white/10">Developer only</small></div>
        <small class="text-slate-500">For a container imported with the wrong columns. Nothing is deleted or added, no status is sent.</small>

        <b class="text-[14px]">1 · Container</b>
        @if ($fixPicked)
            <div class="ds-cot__grp"><span><b>{{ $fixPicked->container_no }}</b> · {{ $fixPicked->invoices_count }} boxes</span><button type="button" wire:click="$set('fixContainer', null)" class="font-bold text-[#2f6fb0]">Change</button></div>
        @else
            <input type="search" wire:model.live.debounce.500ms="fixSearch" placeholder="Container number" class="rounded-lg border-0 px-3 py-2 ring-1 ring-slate-300 dark:bg-white/5 dark:ring-white/20">
            <div class="flex flex-col gap-1">
                @foreach ($fixContainers as $c)
                    <button type="button" wire:click="pickFixContainer({{ $c->id }})" class="ds-cot__grp text-left"><span><b>{{ $c->container_no }}</b> · {{ $c->consolidator?->company_name ?? '—' }} · {{ $c->invoices_count }} boxes</span><small>{{ $c->created_at?->format('M j') }}</small></button>
                @endforeach
            </div>
        @endif

        @if ($fixPicked)
            <b class="text-[14px]">2 · The manifest of {{ $fixPicked->container_no }} (Excel .xlsx or CSV)</b>
            <input type="file" wire:model="fixFile" accept=".xlsx,.csv,.txt">
            <div wire:loading wire:target="fixFile"><small>Reading the file…</small></div>
            @if ($fixPath && $fixHeaders)
                <small class="text-slate-500">📄 {{ $fixName }} · {{ count($fixHeaders) }} columns</small>
                <div class="grid grid-cols-[11rem_1fr] items-center gap-2 text-[14px]">
                    <b>Match by invoice</b>
                    <select wire:model="fixInvoiceCol" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">Column…</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                    <span>+ Receiver <small class="text-slate-500">(two boxes, same number)</small></span>
                    <select wire:model="fixReceiverCol" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">None</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                    <b class="col-span-2 mt-1">Fix these columns</b>
                    @foreach (\App\Support\Manifest\FixColumns::FIELDS as $f => $label)
                        <label class="flex items-center gap-2"><input type="checkbox" wire:model.live="fixOn.{{ $f }}" class="rounded"> {{ $label }}</label>
                        @if ($fixOn[$f] ?? false)
                            <select wire:model="fixMap.{{ $f }}" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">Column…</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                        @else
                            <span class="text-slate-400">—</span>
                        @endif
                    @endforeach
                </div>
                <small class="text-slate-500">Columns not ticked are not touched.</small>
                <button type="button" wire:click="previewFix" class="ds-cot__btn is-dark">Preview</button>
            @endif
        @endif

        @if ($fixPlan)
            <b class="text-[14px]">3 · Preview: nothing changed yet</b>
            <div class="flex flex-wrap gap-2 text-[13px] font-bold">
                <span class="rounded-full bg-amber-100 px-2.5 py-1 text-amber-800">{{ $fixPlan['change'] }} will change</span>
                <span class="rounded-full bg-emerald-100 px-2.5 py-1 text-emerald-800">{{ $fixPlan['same'] }} same</span>
                <span class="rounded-full bg-slate-100 px-2.5 py-1 text-slate-600">{{ $fixPlan['missing'] }} not in the file</span>
                <span class="rounded-full bg-slate-100 px-2.5 py-1 text-slate-600">{{ $fixPlan['extra'] }} in the file, not in this container</span>
            </div>
            <label class="flex items-center gap-2 text-[13px]"><input type="checkbox" wire:model.live="fixOnlyChanges" class="rounded"> Show only the ones that change</label>
            <div class="overflow-x-auto">
                <table class="w-full text-[13px]">
                    <tr class="text-left text-slate-500"><th class="p-1.5">Invoice</th><th class="p-1.5">Receiver</th><th class="p-1.5">Changes</th><th class="p-1.5"></th></tr>
                    @foreach (collect($fixPlan['rows'])->when($fixOnlyChanges, fn ($r) => $r->where('state', 'change'))->take(60) as $r)
                        <tr class="border-t border-slate-100 dark:border-white/10">
                            <td class="p-1.5 font-bold">{{ $r['invoice'] }}</td>
                            <td class="p-1.5">{{ $r['receiver'] }}</td>
                            <td class="p-1.5">
                                @forelse ($r['diff'] as $f => [$old, $new])
                                    <div>{{ \App\Support\Manifest\FixColumns::FIELDS[$f] }}: <span class="text-red-600 line-through">{{ $old !== '' ? $old : '—' }}</span> → <b>{{ $new }}</b></div>
                                @empty
                                    <span class="text-slate-400">{{ $r['state'] === 'missing' ? 'Not in the file · stays as it is' : '—' }}</span>
                                @endforelse
                            </td>
                            <td class="p-1.5"><span @class(['rounded-full px-2 py-0.5 text-[12px] font-bold', 'bg-amber-100 text-amber-800' => $r['state'] === 'change', 'bg-emerald-100 text-emerald-800' => $r['state'] === 'same', 'bg-slate-100 text-slate-600' => $r['state'] === 'missing'])>{{ ['change' => 'will change', 'same' => 'same', 'missing' => 'not in file'][$r['state']] }}</span></td>
                        </tr>
                    @endforeach
                </table>
            </div>
            <small class="text-slate-500">Showing up to 60 of {{ count($fixPlan['rows']) }}.</small>
            <div class="flex gap-2">
                <button type="button" wire:click="applyFix" wire:confirm="Fix {{ $fixPlan['change'] }} boxes now?" @disabled($fixPlan['change'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $fixPlan['change'] }} boxes</button>
                <button type="button" wire:click="$set('fixPlan', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Back</button>
            </div>
        @endif

        @if ($fixDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $fixDone['n'] }} boxes fixed</b><br><small>{{ $fixDone['fields'] }} from {{ $fixDone['file'] }} · by {{ $fixDone['by'] }} · {{ $fixDone['at'] }}</small></div>
            <small>Box history of each box: “Fixed from manifest” (old → new). You can run it again: boxes already right show as same.</small>
        @endif
    </div>

    {{-- Part 81 (board 118 A3): Clean old trips: one button, no terminal --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Clean old trips</b><small class="text-slate-500">Last checked: {{ $staleChecked ?? 'never' }}</small></div>
        @if ($staleDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $staleDone['total'] }} fixed</b><br><small>Backup: {{ $staleDone['file'] }} · by {{ $staleDone['by'] }} · {{ $staleDone['at'] }}</small></div>
            @if ($staleDone['office'] > 0)<small class="text-slate-500">{{ $staleDone['office'] }} left for the office: Inventory › Why on floor.</small>@endif
            <button type="button" wire:click="checkStale" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">🔍 Check again</button>
        @elseif ($stale)
            <b class="text-[16px]">Found {{ $stale['fix'] }} to fix · {{ $stale['office'] }} for the office</b>
            @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label, $office])
                @isset($stale['groups'][$k])
                    <div class="ds-cot__grp"><span><b class="font-mono">{{ $code }}</b> · {{ $label }}</span><b @class(['is-office' => $office])>{{ $stale['groups'][$k]['n'] }}</b></div>
                @endisset
            @endforeach
            <small class="text-slate-500">@foreach ($stale['places'] as $p => $n){{ $p }} {{ $n }}@if (! $loop->last) · @endif @endforeach</small>
            <details><summary class="cursor-pointer font-bold text-[#2f6fb0]">See the list</summary>
                @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label])
                    @if (! empty($stale['groups'][$k]['items']))
                        <b class="mt-2 block">{{ $code }} · {{ $label }}</b>
                        @foreach ($stale['groups'][$k]['items'] as $line)<div class="font-mono">{{ $line }}</div>@endforeach
                        @if ($stale['groups'][$k]['n'] > count($stale['groups'][$k]['items']))<div>…and {{ $stale['groups'][$k]['n'] - count($stale['groups'][$k]['items']) }} more</div>@endif
                    @endif
                @endforeach
            </details>
            <div class="flex gap-2">
                <button type="button" wire:click="fixStale" wire:confirm="Fix {{ $stale['fix'] }} now? A backup is saved first. D and G are not touched." @disabled($stale['fix'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $stale['fix'] }} now</button>
                <button type="button" wire:click="$set('stale', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Cancel</button>
            </div>
            <small class="text-slate-500">A backup is saved before anything changes.</small>
        @else
            <small class="text-slate-500">Checks every warehouse. Nothing changes until you press Fix.</small>
            <button type="button" wire:click="checkStale" class="ds-cot__btn">🔍 Check old trips</button>
        @endif
    </div>

    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Developer accounts (dito lang makikita, wala sa Admin › Users)</b>
        @foreach ($devs as $d)
            <div class="flex flex-wrap items-center gap-3 rounded-xl bg-white px-4 py-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>{{ $d->email }}</b><span class="text-slate-500">{{ $d->first_name }} · {{ $d->is_active ? 'active' : 'naka-off' }}</span></div>
        @endforeach
        <div class="rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[12.5px] text-slate-200">php artisan dev:grant email@… [--new | --revoke] · php artisan dev:reset-password email@…</div>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/FixColumnsPart83Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/FixColumnsPart83Test.php' <<'DISPATCH_FILE_END_3'
<?php

use App\Filament\Dev\Pages\Maintenance;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Manifest\FixColumns;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('local');
    $this->c = Container::query()->whereHas('invoices')->firstOrFail();
    $this->boxes = Invoice::where('container_id', $this->c->id)->orderBy('id')->take(2)->get();
    // the wrong import: the receiver name in Mobile No, the mobile in Boxtype
    foreach ($this->boxes as $b) {
        Invoice::whereKey($b->id)->update(['receiver_mobile_no' => $b->receiver_name, 'boxtype' => '0917000'.$b->id, 'is_verified' => true]);
    }
    [$a, $b] = $this->boxes->all();
    $this->csv = "Invoice No.;Receiver;Contact No.;Box Type\n"
        .ltrim($a->invoice, '0').";{$a->receiver_name};0917000{$a->id};JUMBO\n"   // Excel dropped the leading zeros
        ."{$b->invoice};{$b->receiver_name};0917000{$b->id};REGULAR\n"
        ."NOTHERE1;Someone;0917;REGULAR\n";
});

it('reads a CSV, guesses the columns and plans only the ticked columns', function () {
    $path = tempnam(sys_get_temp_dir(), 'm').'.csv';
    file_put_contents($path, $this->csv);
    $read = FixColumns::read($path, 'csv');
    $g = FixColumns::guess($read['headers']);
    expect($read['headers'])->toBe(['Invoice No.', 'Receiver', 'Contact No.', 'Box Type'])
        ->and($g['invoice'])->toBe(0)->and($g['receiver_mobile_no'])->toBe(2)->and($g['boxtype'])->toBe(3);

    $plan = FixColumns::plan($this->c, $read['rows'], 0, 1, ['receiver_mobile_no' => 2, 'boxtype' => 3]);
    expect($plan['change'])->toBe(2)->and($plan['extra'])->toBe(1);
});

it('fixes Mobile No and Boxtype from the Dev panel, keeps everything else, writes the Box history', function () {
    $this->artisan('dev:grant', ['email' => 'dev@example.com', '--new' => true])->assertSuccessful();
    Filament::setCurrentPanel(Filament::getPanel('dev'));
    $this->actingAs(User::where('email', 'dev@example.com')->firstOrFail());
    [$a, $b] = $this->boxes->all();

    Livewire::test(Maintenance::class)->assertSee('Fix columns from manifest')
        ->call('pickFixContainer', $this->c->id)
        ->set('fixFile', UploadedFile::fake()->createWithContent('manifest.csv', $this->csv))
        ->assertSet('fixInvoiceCol', 0)->assertSet('fixMap.boxtype', 3)->assertSet('fixOn.receiver_name', false)
        ->call('previewFix')->assertSee('2 will change')->assertSee('JUMBO')
        ->call('applyFix')->assertSee('✓ 2 boxes fixed');

    $a = $a->fresh();
    expect($a->receiver_mobile_no)->toBe('0917000'.$a->id)->and($a->boxtype)->toBe('JUMBO')
        ->and($a->is_verified)->toBeTrue()->and($b->fresh()->boxtype)->toBe('REGULAR')
        ->and(Invoice::where('invoice', 'NOTHERE1')->exists())->toBeFalse()
        ->and(\App\Models\Boxes\BoxEvent::where('invoice_id', $a->id)->where('title', 'like', 'Fixed from manifest%')->exists())->toBeTrue();
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="FixColumnsPart83Test|StaleTripsPart81Test|DeveloperPanelPart49Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
