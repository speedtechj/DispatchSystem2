#!/usr/bin/env bash
#
# Dispatch System — Part 166: section remove with confirm box
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part166-section-remove.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Pages/WarehouseSections.php' 'resources/views/filament/boxes/sections.blade.php' 'tests/Feature/SectionRemovePart166Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 3 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Pages/WarehouseSections.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/WarehouseSections.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\Boxes\WhSection;
use App\Models\Boxes\WhSpot;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Warehouse;
use App\Support\Boxes\Sections;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use UnitEnum;

/**
 * Admin → Settings → Warehouse sections: each section of a warehouse is for one destination,
 * chosen by the receiver's province. The Scan app shows the section for each box at unload.
 */
class WarehouseSections extends Page
{
    protected string $view = 'filament.boxes.sections';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedSquares2x2;

    protected static ?string $navigationLabel = 'Warehouse sections';

    protected static ?string $title = 'Settings · Warehouse sections';

    protected static ?string $slug = 'warehouse-sections';

    protected static ?int $navigationSort = 93;

    public ?int $warehouseId = null;

    /** @var list<array{id: ?int, code: string, name: string, color: string, kind: string, to: string, provinces: list<string>, cities: list<string>, use_spots: bool, spots: list<string>}> */
    public array $rows = [];

    public bool $labelScan = false;

    /** Sections by "province" (default), "city" (board 50b) or "both" (Part 59: a city wins over its province). */
    public string $by = 'province';

    /** In "both": which list of the open row is being picked, provinces or cities. */
    public string $pickKind = 'provinces';

    /** Part 59: the new section, typed by the user (code first). */
    public string $newCode = '';

    public string $newName = '';

    /** Part 59: "Try an address". */
    public string $tryCity = '';

    public string $tryProvince = '';

    /** Section codes: 1 to 4 letters or numbers, so they stay big in the Scan app and on labels. */
    public const CODE_MAX = 4;

    /** Spots inside sections (C1, C2…), optional (board 50). */
    public bool $spotsOn = false;

    /** The row whose province or city list is open, and what is typed in its search. */
    public ?int $pickRow = null;

    public string $pickQ = '';

    public const COLORS = ['#1d6fb8', '#17895e', '#8a4bd1', '#e8590c', '#c8372d', '#0e2433', '#b07400', '#0f8b8d'];

    public static function canAccess(): bool
    {
        return Sections::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->warehouseId = Auth::user()?->warehouse_id ?? Warehouse::orderBy('id')->value('id');
        $this->loadRows();
    }

    public function updatedWarehouseId(): void
    {
        $this->loadRows();
    }

    protected function loadRows(): void
    {
        $spots = Schema::hasTable('wh_spots');
        $this->rows = WhSection::where('warehouse_id', $this->warehouseId)->when($spots, fn ($q) => $q->with('spots'))->orderBy('sort')->orderBy('code')->get()
            ->map(fn (WhSection $s) => ['id' => $s->id, 'code' => $s->code, 'name' => $s->name, 'color' => $s->color, 'kind' => $s->kind,
                'to' => $s->logistichub_id ? 'hub:'.$s->logistichub_id : ($s->to_warehouse_id ? 'wh:'.$s->to_warehouse_id : ''),
                'provinces' => array_values((array) $s->provinces), 'cities' => array_values((array) $s->cities),
                'use_spots' => (bool) $s->use_spots, 'spots' => $spots ? $s->spots->pluck('code')->all() : []])->all();
        $this->labelScan = Sections::labelScan($this->warehouseId);
        $this->by = Sections::by($this->warehouseId);
        $this->spotsOn = Sections::spotsOn($this->warehouseId);
        $this->pickRow = null;
    }

    /** Part 59: the user types the code and the name of a new section (no more A, B, C by itself). */
    public function addRow(): void
    {
        $code = static::cleanCode($this->newCode);
        $this->resetErrorBag('newCode');
        if ($code === '' || ! preg_match('/^[A-Z0-9]{1,'.self::CODE_MAX.'}$/', $code)) {
            $this->addError('newCode', 'Type a code: 1 to '.self::CODE_MAX.' letters or numbers, e.g. DV.');

            return;
        }
        if ($owner = $this->codeOwner($code)) {
            $this->addError('newCode', "{$code} is already used by \"{$owner}\". Pick another code.");

            return;
        }
        $this->rows[] = ['id' => null, 'code' => $code, 'name' => trim($this->newName), 'color' => self::COLORS[count($this->rows) % count(self::COLORS)], 'kind' => 'area', 'to' => '', 'provinces' => [], 'cities' => [], 'use_spots' => false, 'spots' => []];
        $this->newCode = '';
        $this->newName = '';
    }

    /** Part 127 (board 158c): "+ Add section" for a hub that no section goes to yet: a new row going to it (Save as usual). */
    public function addHubSection(int $hubId): void
    {
        $hub = Logistichub::find($hubId);
        if (! $hub) {
            return;
        }
        $base = substr(preg_replace('/[^A-Z0-9]/', '', strtoupper((string) $hub->hub_name)) ?: 'H', 0, 3);
        $code = $base;
        for ($n = 1; $this->codeOwner($code) || collect($this->liveRows())->contains(fn ($r) => static::cleanCode($r['code'] ?? '') === $code); $n++) {
            $code = substr($base, 0, self::CODE_MAX - strlen((string) $n)).$n;
        }
        $this->rows[] = ['id' => null, 'code' => $code, 'name' => (string) $hub->hub_name, 'color' => self::COLORS[count($this->rows) % count(self::COLORS)], 'kind' => 'area', 'to' => 'hub:'.$hub->id, 'provinces' => [], 'cities' => [], 'use_spots' => false, 'spots' => []];
        $this->openPick((int) array_key_last($this->rows));
    }

    public static function cleanCode(?string $code): string
    {
        return mb_strtoupper(preg_replace('/\s+/', '', (string) $code));
    }

    /** The name of the section that already has this code (other than row $except), or null. */
    protected function codeOwner(string $code, ?int $except = null): ?string
    {
        foreach ($this->liveRows() as $i => $r) {
            if ($i !== $except && static::cleanCode($r['code'] ?? '') === $code) {
                return trim($r['name']) ?: 'Section '.$code;
            }
        }

        return null;
    }

    public function updatedRows(mixed $value, string $key): void
    {
        if (str_ends_with($key, '.code')) {
            $i = (int) explode('.', $key)[0];
            $this->rows[$i]['code'] = static::cleanCode($value);
        }
    }

    // ---------------------------------------------------------------- provinces or cities (board 50b)

    public function setBy(string $by): void
    {
        $this->by = in_array($by, ['city', 'both'], true) ? $by : 'province';
        $this->pickQ = '';
        $this->pickRow = null;
    }

    protected function listKey(): string
    {
        return match ($this->by) { 'city' => 'cities', 'both' => $this->pickKind === 'cities' ? 'cities' : 'provinces', default => 'provinces' };
    }

    public function openPick(int $i, ?string $kind = null): void
    {
        $kind = $kind === 'cities' ? 'cities' : 'provinces';
        $this->pickRow = $this->pickRow === $i && ($this->by !== 'both' || $this->pickKind === $kind) ? null : $i;
        $this->pickKind = $kind;
        $this->pickQ = '';
    }

    public function closePick(): void
    {
        $this->pickRow = null;
        $this->pickQ = '';
    }

    /** Add a province or city to the open row; it leaves any other section (one place, one section). */
    public function addPlace(string $value): void
    {
        if ($this->pickRow === null || ! isset($this->rows[$this->pickRow])) {
            return;
        }
        $k = $this->listKey();
        $same = fn ($v) => $k === 'cities' ? Sections::cityKey($v) === Sections::cityKey($value) : Sections::clean($v) === Sections::clean($value);
        foreach ($this->liveRows() as $i => $r) {
            $this->rows[$i][$k] = array_values(array_filter((array) ($r[$k] ?? []), fn ($v) => ! $same($v)));
        }
        $list = [...$this->rows[$this->pickRow][$k], $value];
        sort($list);
        $this->rows[$this->pickRow][$k] = $list;
        $this->pickQ = '';
    }

    public function removePlace(int $i, string $value, ?string $kind = null): void
    {
        $k = $kind === 'cities' || $kind === 'provinces' ? $kind : $this->listKey();
        if (isset($this->rows[$i])) {
            $this->rows[$i][$k] = array_values(array_filter((array) $this->rows[$i][$k], fn ($v) => $v !== $value));
        }
    }

    // ---------------------------------------------------------------- spots (board 50)

    public function toggleSpots(int $i): void
    {
        if (! isset($this->rows[$i])) {
            return;
        }
        $this->rows[$i]['use_spots'] = ! $this->rows[$i]['use_spots'];
        if ($this->rows[$i]['use_spots'] && ! $this->rows[$i]['spots']) {
            $c = mb_strtoupper(trim($this->rows[$i]['code']));
            $this->rows[$i]['spots'] = [$c.'1', $c.'2', $c.'3'];
        }
    }

    public function addSpot(int $i): void
    {
        if (! isset($this->rows[$i])) {
            return;
        }
        $c = mb_strtoupper(trim($this->rows[$i]['code']));
        $n = count($this->rows[$i]['spots']) + 1;
        while (in_array($c.$n, $this->rows[$i]['spots'], true)) {
            $n++;
        }
        $this->rows[$i]['spots'][] = $c.$n;
    }

    public function removeSpot(int $i, string $code): void
    {
        if (isset($this->rows[$i])) {
            $this->rows[$i]['spots'] = array_values(array_diff($this->rows[$i]['spots'], [$code]));
        }
    }

    public function removeRow(int $i): void
    {
        // Part 166c: the row is only marked removed and hidden; nothing on screen moves, so every row stays with its own section.
        // Save leaves it out (and deletes it).
        if (isset($this->rows[$i])) {
            $this->rows[$i]['gone'] = true;
        }
        if ($this->pickRow === $i) {
            $this->pickRow = null;
        }
    }

    /** Part 166c: the rows still on screen (a removed row waits for Save). Keys are kept. */
    protected function liveRows(): array
    {
        return array_filter($this->rows, fn ($r) => empty($r['gone']));
    }

    /** A first set of sections: one per partner hub, plus Returns (R) and Check address (X). */
    public function suggest(): void
    {
        if ($this->rows) {
            return;
        }
        foreach (Logistichub::where('is_active', true)->orderBy('id')->get() as $i => $hub) {
            $this->rows[] = ['id' => null, 'code' => chr(65 + $i), 'name' => $hub->hub_name, 'color' => self::COLORS[$i % count(self::COLORS)], 'kind' => 'area', 'to' => 'hub:'.$hub->id, 'provinces' => [], 'cities' => [], 'use_spots' => false, 'spots' => []];
        }
        $this->rows[] = ['id' => null, 'code' => 'R', 'name' => 'Returns & wrong hub', 'color' => '#c8372d', 'kind' => 'returns', 'to' => '', 'provinces' => [], 'cities' => [], 'use_spots' => false, 'spots' => []];
        $this->rows[] = ['id' => null, 'code' => 'X', 'name' => 'Check address', 'color' => '#b07400', 'kind' => 'check', 'to' => '', 'provinces' => [], 'cities' => [], 'use_spots' => false, 'spots' => []];
    }

    public function save(): void
    {
        $this->pickRow = null;
        $this->validate([
            'warehouseId' => 'required|integer|exists:warehouses,id',
            'rows' => 'array',
            'rows.*.code' => ['required', 'string', 'max:'.self::CODE_MAX, 'regex:/^[A-Za-z0-9]+$/', 'distinct:ignore_case'],
            'rows.*.name' => 'required|string|max:80',
            'rows.*.color' => ['required', 'regex:/^#[0-9a-fA-F]{6}$/'],
            'rows.*.kind' => 'required|in:'.implode(',', array_keys(WhSection::KINDS)),
            'rows.*.to' => ['nullable', 'regex:/^(hub|wh):\d+$/'],
            'rows.*.provinces' => 'nullable|array|max:120',
            'rows.*.cities' => 'nullable|array|max:600',
            'rows.*.spots' => 'nullable|array|max:60',
            'rows.*.spots.*' => 'string|max:12',
        ], ['rows.*.code.distinct' => 'Two sections have the same code.', 'rows.*.code.max' => 'A code is 1 to '.self::CODE_MAX.' letters or numbers.', 'rows.*.code.regex' => 'A code has letters and numbers only.', 'rows.*.code.required' => 'Every section needs a code.', 'rows.*.name.required' => 'Give each section a name.']);

        // a province (or a city) can only be in one section
        foreach (['provinces' => 'A province', 'cities' => 'A city'] as $k => $what) {
            $seen = [];
            foreach ($this->liveRows() as $r) {
                foreach ((array) ($r[$k] ?? []) as $p) {
                    $key = $k === 'cities' ? Sections::cityKey($p) : Sections::clean($p);
                    if (isset($seen[$key]) && $seen[$key] !== $r['code']) {
                        $this->addError('rows', "\"{$p}\" is in section {$seen[$key]} and {$r['code']}. {$what} can be in one section only.");

                        return;
                    }
                    $seen[$key] = $r['code'];
                }
            }
        }

        DB::transaction(function () {
            $keep = [];
            foreach (array_values($this->liveRows()) as $i => $r) {
                [$type, $id] = array_pad(explode(':', (string) $r['to']), 2, null);
                $s = ($r['id'] ? WhSection::where('warehouse_id', $this->warehouseId)->find($r['id']) : null) ?? new WhSection(['warehouse_id' => $this->warehouseId]);
                $s->fill([
                    'code' => mb_strtoupper(trim($r['code'])), 'name' => trim($r['name']), 'color' => $r['color'], 'kind' => $r['kind'],
                    'logistichub_id' => $type === 'hub' ? (int) $id : null, 'to_warehouse_id' => $type === 'wh' ? (int) $id : null,
                    'provinces' => $this->provinceList($r['provinces'] ?? []) ?: null, 'sort' => $i, 'is_active' => true,
                ] + (Schema::hasColumn('wh_sections', 'cities') ? [
                    'cities' => collect((array) ($r['cities'] ?? []))->map(fn ($c) => trim($c))->filter()->unique(fn ($c) => Sections::cityKey($c))->values()->all() ?: null,
                    'use_spots' => (bool) ($r['use_spots'] ?? false),
                ] : []))->save();
                $keep[] = $s->id;
                $this->saveSpots($s, (array) ($r['spots'] ?? []));
            }
            WhSection::where('warehouse_id', $this->warehouseId)->whereNotIn('id', $keep ?: [0])->delete();
        });
        Sections::setLabelScan($this->warehouseId, $this->labelScan);
        Sections::setBy($this->warehouseId, $this->by);
        Sections::setSpotsOn($this->warehouseId, $this->spotsOn);
        Sections::forget();
        \Illuminate\Support\Facades\Cache::forget('sections.box-provinces');
        // Part 134 (board 163): boxes on the floor in Check address or with no section move to the section that now has them
        @set_time_limit(180);
        $moved = Sections::resort((int) $this->warehouseId);
        $this->loadRows();
        $boxes = $moved['_boxes'] ?? [];
        unset($moved['_boxes']);
        $n = array_sum($moved);
        Notification::make()->title($n ? 'Saved. '.$n.' '.($n === 1 ? 'box' : 'boxes').' moved to their section' : 'Warehouse sections saved')
            ->body($n ? collect($moved)->map(fn ($c, $s) => $s.': '.$c)->implode(' · ').'. Put them on their shelves.'.($boxes ? ' Boxes: '.implode(', ', $boxes).($n > count($boxes) ? ' …' : '') : '') : null)
            ->success()->persistent($n > 0)->send();
    }

    protected function firstWithCode(string $code): ?int
    {
        foreach ($this->liveRows() as $i => $r) {
            if (static::cleanCode($r['code'] ?? '') === $code) {
                return $i;
            }
        }

        return null;
    }

    /** @return list<string> */
    protected function provinceList(array|string|null $list): array
    {
        $list = is_array($list) ? $list : preg_split('/[,;\n]+/', (string) $list);

        return collect($list)->map(fn ($p) => trim((string) $p))->filter()->unique(fn ($p) => Sections::clean($p))->values()->all();
    }

    /** Keep spots by code (boxes keep their spot); spots taken away leave their boxes in the section. */
    protected function saveSpots(WhSection $s, array $codes): void
    {
        if (! Schema::hasTable('wh_spots')) {
            return;
        }
        $codes = collect($codes)->map(fn ($c) => mb_strtoupper(trim((string) $c)))->filter()->unique()->values();
        $have = WhSpot::where('wh_section_id', $s->id)->get()->keyBy('code');
        foreach ($codes as $i => $c) {
            ($have[$c] ?? new WhSpot(['wh_section_id' => $s->id, 'code' => $c]))->fill(['sort' => $i])->save();
        }
        $gone = $have->keys()->diff($codes);
        if ($gone->isNotEmpty()) {
            $ids = $have->only($gone->all())->pluck('id');
            Invoice::whereIn('wh_spot_id', $ids)->update(['wh_spot_id' => null]);
            WhSpot::whereIn('id', $ids)->delete();
        }
    }

    protected function getViewData(): array
    {
        // the open list: every province (or city) A to Z, without the ones this row has; search by what is typed
        $options = [];
        if ($this->pickRow !== null && isset($this->rows[$this->pickRow])) {
            $k = $this->listKey();
            $all = $k === 'cities' ? Sections::cityOptions() : Sections::provinceOptions();
            $keyOf = fn ($v) => $k === 'cities' ? Sections::cityKey($v) : Sections::clean($v);
            $mine = collect($this->rows[$this->pickRow][$k])->map($keyOf)->flip();
            $owner = [];
            foreach ($this->liveRows() as $i => $r) {
                foreach ((array) ($r[$k] ?? []) as $v) {
                    $owner[$keyOf($v)] = $r['code'];
                }
            }
            $q = mb_strtolower(trim($this->pickQ));
            // Part 134 (board 163): provinces from box addresses are tagged, and each province shows its boxes on the floor
            $fromBoxes = $k === 'cities' ? [] : collect(Sections::boxProvinces())->map(fn ($p) => Sections::clean($p))->flip()->all();
            $counts = $k === 'cities' ? [] : \App\Support\Hubs\HubBoxes::byProvince($this->warehouseId);
            $options = collect($all)->reject(fn ($v) => isset($mine[$keyOf($v)]))
                ->filter(fn ($v) => $q === '' || str_contains(mb_strtolower($v), $q))->take(200)
                ->map(fn ($v) => ['value' => $v, 'in' => $owner[$keyOf($v)] ?? null, 'boxes' => $k === 'cities' ? null : ($counts[$keyOf($v)] ?? 0), 'fromBoxes' => isset($fromBoxes[$keyOf($v)])])->values()->all();
        }

        // Part 59: a code used twice, shown under the field as it is typed
        $dupes = [];
        foreach ($this->liveRows() as $i => $r) {
            $c = static::cleanCode($r['code'] ?? '');
            if ($c !== '' && ($owner = $this->codeOwner($c, $i)) && $this->firstWithCode($c) !== $i) {
                $dupes[$i] = "{$c} is already used by \"{$owner}\". Pick another code.";
            }
        }
        $try = null;
        if (trim($this->tryCity.$this->tryProvince) !== '') {
            $hit = Sections::match($this->rows, $this->by, trim($this->tryCity) ?: null, trim($this->tryProvince) ?: null);
            $check = collect($this->liveRows())->firstWhere('kind', 'check');
            $try = $hit ? ['code' => $hit['code'], 'name' => $hit['name'], 'color' => $hit['color'], 'why' => $this->by !== 'province' && collect((array) $hit['cities'])->contains(fn ($c) => Sections::cityKey($c) === Sections::cityKey($this->tryCity, $this->tryProvince)) ? 'by its city' : 'by its province']
                : ['code' => $check['code'] ?? '—', 'name' => $check['name'] ?? 'No section', 'color' => $check['color'] ?? '#888888', 'why' => 'no section has it'];
        }

        return [
            'dupes' => $dupes,
            'hubBoard' => \App\Support\Hubs\HubBoxes::forWarehouse($this->warehouseId), // Part 127 (board 158c)
            'noSection' => \App\Support\Hubs\HubBoxes::withoutSection(),
            'try' => $try,
            'codeMax' => self::CODE_MAX,
            'options' => $options,
            'warehouses' => Warehouse::orderBy('name')->pluck('name', 'id'),
            'targets' => collect(['' => '— nobody (returns, check address)'])
                ->merge(Logistichub::orderBy('hub_name')->get()->mapWithKeys(fn ($h) => ['hub:'.$h->id => 'Hub · '.$h->hub_name]))
                ->merge(Warehouse::where('id', '!=', $this->warehouseId)->orderBy('name')->get()->mapWithKeys(fn ($w) => ['wh:'.$w->id => 'Warehouse · '.$w->name])),
            'kinds' => WhSection::KINDS,
            'colors' => self::COLORS,
            'labelsUrl' => $this->warehouseId ? route('sections.labels', ['warehouse' => $this->warehouseId]) : null,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/filament/boxes/sections.blade.php
mkdir -p 'resources/views/filament/boxes'
cat > 'resources/views/filament/boxes/sections.blade.php.ds-new' <<'DISPATCH_FILE_END_1'
<x-filament-panels::page>
<form wire:submit="save" class="ds-ws">
    <div class="ds-ws__by">
        <span><small>Sections by</small>
            <span class="ds-ws__seg">
                <button type="button" wire:click="setBy('province')" @class(['is-on' => $by === 'province'])>Province · default</button>
                <button type="button" wire:click="setBy('city')" @class(['is-on' => $by === 'city'])>City</button>
                <button type="button" wire:click="setBy('both')" @class(['is-on' => $by === 'both'])>Province and city</button>
            </span></span>
    </div>
    @if ($by === 'both')
        <p class="ds-ws__citynote">Province and city: add provinces, cities, or both to a section. A city always wins over its province, so a Zamboanga City box goes to the section that has Zamboanga City even if another section has Zamboanga del Sur.</p>
    @elseif ($by === 'city')
        <p class="ds-ws__citynote">City mode: each section lists cities and municipalities, always with their province (San Jose, Nueva Ecija is not San Jose, Batangas). Your province choices are kept: switch back to Province any time.</p>
    @endif
    <div class="ds-ws__top">
        <label class="ds-ws__wh"><span>Warehouse</span>
            <select wire:model.live="warehouseId">@foreach ($warehouses as $id => $name)<option value="{{ $id }}">{{ $name }}</option>@endforeach</select>
        </label>
        <span class="ds-ws__acts">
            @if ($labelsUrl && count($rows))<x-filament::button tag="a" :href="$labelsUrl" target="_blank" color="gray" icon="heroicon-o-printer">Print QR labels</x-filament::button>@endif
            {{-- Part 89 (board 124) --}}
            @if ($labelsUrl && count($rows))<x-filament::button tag="a" :href="route('sections.lane-signs', ['warehouse' => $this->warehouseId])" target="_blank" color="warning" icon="heroicon-o-printer">Print lane signs</x-filament::button>@endif
        </span>
    </div>

    {{-- Part 127 (board 158c): the partner hubs of this warehouse, and the hubs no section goes to yet --}}
    <section class="ds-board__panel ds-ws__box" style="display: grid; gap: .6rem">
        <b>⌂ Partner hubs of {{ $warehouses[$this->warehouseId] ?? 'this warehouse' }} · {{ $hubBoard->count() }} <small class="ds-te__hint">boxes waiting here, not on a trip</small></b>
        <span class="ds-nt__chips">
            @forelse ($hubBoard as $hid => $r)
                <span class="ds-nt__chip"><i style="background: {{ \App\Support\Hubs\HubAreas::color($hid) }}"></i>{{ $r['hub']->hub_name }} · {{ implode(', ', $r['sections']) }} <small>{{ $r['boxes'] }}</small></span>
            @empty
                <small class="ds-te__hint">No section here goes to a hub yet (“Goes to”).</small>
            @endforelse
        </span>
        @if ($noSection->isNotEmpty())
            <div style="border-radius: .6rem; background: #fff7ed; padding: .6rem .8rem; display: grid; gap: .4rem">
                <b>⚠ Hubs with no section yet · {{ $noSection->count() }} <small class="ds-te__hint">not in Create trip until a section goes to them</small></b>
                <span class="ds-nt__chips">@foreach ($noSection as $h)<button type="button" class="ds-nt__chip" wire:click="addHubSection({{ $h->id }})">{{ $h->hub_name }} <small>+ Add section</small></button>@endforeach</span>
            </div>
        @endif
    </section>

    {{-- Part 166d: confirm box for removing a section --}}
    <div x-data="{ open: false, i: null, code: '', name: '' }" x-cloak
         x-on:ds-ask-remove.window="i = $event.detail.i; code = ($wire.rows[i] || {}).code || '?'; name = ($wire.rows[i] || {}).name || ''; open = true"
         x-on:keydown.escape.window="open = false">
        <div x-show="open" x-transition.opacity style="position: fixed; inset: 0; z-index: 60; display: grid; place-items: center; background: rgba(15, 23, 42, .45); padding: 1rem" x-on:click.self="open = false">
            <div role="dialog" aria-modal="true" aria-labelledby="ds-rm-title" style="width: 100%; max-width: 24rem; background: #fff; color: #1f2937; border-radius: .9rem; padding: 1.25rem; box-shadow: 0 20px 50px rgba(0,0,0,.25)">
                <h3 id="ds-rm-title" style="font-size: 1.1rem; font-weight: 800; margin: 0 0 .4rem">Remove section <span x-text="code"></span>?</h3>
                <p style="margin: 0 0 .3rem; font-weight: 600" x-text="name"></p>
                <p style="margin: 0 0 1rem; font-size: .9rem; color: #4b5563">It is removed when you press Save. Boxes in it move to the section that has their province, or to Check address.</p>
                <div style="display: flex; justify-content: flex-end; gap: .5rem">
                    <button type="button" x-on:click="open = false" style="padding: .5rem 1rem; border-radius: .6rem; border: 1px solid #d1d5db; font-weight: 700">Cancel</button>
                    <button type="button" x-on:click="$wire.removeRow(i); open = false" style="padding: .5rem 1rem; border-radius: .6rem; background: #d64236; color: #fff; font-weight: 800">Remove</button>
                </div>
            </div>
        </div>
    </div>

    <section class="ds-board__panel ds-ws__list">
        <div @class(['ds-ws__row', 'is-head', 'has-spots' => $spotsOn])><span>Code</span><span>Name</span><span>Kind</span><span>Goes to</span><span>{{ ['city' => 'Receiver cities and municipalities', 'both' => 'Receiver provinces and cities'][$by] ?? 'Receiver provinces' }}</span>@if ($spotsOn)<span class="ds-ws__new">Spots (optional)</span>@endif<span></span></div>
        @forelse ($rows as $i => $r)
            @continue(! empty($r['gone']))
            <div @class(['ds-ws__row', 'has-spots' => $spotsOn]) wire:key="sec-{{ $r['id'] ?? 'n'.$i }}">
                <span @class(['ds-ws__code', 'is-dupe' => isset($dupes[$i])]) style="--c: {{ $r['color'] }}">
                    <b @class(['ds-ws__badge', \App\Support\Boxes\Sections::codeSize($r['code'])])>{{ $r['code'] ?: '?' }}</b>
                    <span class="ds-ws__codein"><input type="text" wire:model.live.debounce.400ms="rows.{{ $i }}.code" maxlength="{{ $codeMax }}" aria-label="Code" placeholder="Code"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M4 20h4L19 9l-4-4L4 16v4Z"/><path d="m13.5 6.5 4 4"/></svg></span>
                    <select wire:model.live="rows.{{ $i }}.color" aria-label="Color">@foreach ($colors as $c)<option value="{{ $c }}">{{ $c }}</option>@endforeach</select>
                    @if (isset($dupes[$i]))<small class="ds-ws__codeerr">{{ $dupes[$i] }}</small>@endif
                </span>
                <input type="text" wire:model="rows.{{ $i }}.name" placeholder="Cebu hub" aria-label="Name">
                <select wire:model.live="rows.{{ $i }}.kind" aria-label="Kind">@foreach ($kinds as $k => $l)<option value="{{ $k }}">{{ $l }}</option>@endforeach</select>
                <select wire:model="rows.{{ $i }}.to" aria-label="Goes to">@foreach ($targets as $k => $l)<option value="{{ $k }}">{{ $l }}</option>@endforeach</select>
                @if ($r['kind'] === 'area')
                    <span class="ds-ws__places">
                        @foreach ($by === 'both' ? ['provinces', 'cities'] : [$by === 'city' ? 'cities' : 'provinces'] as $lk)
                            @php($list = $r[$lk] ?? [])
                            @php($isCity = $lk === 'cities')
                            @if ($by !== 'both' || $list || $lk === 'provinces' || ($pickRow === $i && $pickKind === 'cities'))
                            <span @class(['ds-ws__field', 'is-open' => $pickRow === $i && ($by !== 'both' || $pickKind === $lk)])>
                                @if ($by === 'both')<small class="ds-ws__lk">{{ $isCity ? 'Cities' : 'Provinces' }}</small>@endif
                                @foreach ($list as $v)
                                    <span @class(['ds-ws__chip', 'is-city' => $isCity])>{{ $isCity ? '📍 ' : '' }}{{ $v }}<button type="button" wire:click="removePlace({{ $i }}, @js($v), '{{ $lk }}')" aria-label="Remove {{ $v }}">✕</button></span>
                                @endforeach
                                <button type="button" class="ds-ws__add" wire:click="openPick({{ $i }}, '{{ $lk }}')">{{ $list ? ($isCity ? '+ add a city' : '+ add a province') : ($isCity ? 'Pick cities…' : 'Pick provinces…') }}</button>
                            </span>
                            @endif
                        @endforeach
                        @if ($by === 'both' && empty($r['cities']) && ! ($pickRow === $i && $pickKind === 'cities'))
                            <button type="button" class="ds-ws__add ds-ws__addcity" wire:click="openPick({{ $i }}, 'cities')">+ City</button>
                        @endif
                        @if ($pickRow === $i)
                            <span class="ds-ws__pop">
                                <input type="text" wire:model.live.debounce.250ms="pickQ" placeholder="{{ ($by === 'city' || ($by === 'both' && $pickKind === 'cities')) ? 'Type to search: san jose…' : 'Type to search: nue…' }}" aria-label="Search" autofocus>
                                <span class="ds-ws__opts">
                                    @forelse ($options as $o)
                                        <button type="button" wire:click="addPlace(@js($o['value']))" @if (! empty($o['fromBoxes'])) style="background: #eff6ff" @endif><b>{{ $o['value'] }}@if (! empty($o['fromBoxes'])) <span style="font-size: .65rem; font-weight: 900; color: #fff; background: #2563eb; border-radius: 999px; padding: 1px 7px; margin-left: 4px; vertical-align: middle">FROM BOXES</span>@endif @if (($o['boxes'] ?? null) !== null)<span style="float: right; font-weight: 800; color: {{ $o['boxes'] ? '#15803d' : '#5b6b78' }}">{{ $o['boxes'] }} {{ $o['boxes'] === 1 ? 'box' : 'boxes' }}</span>@endif</b>@if ($o['in'])<small>In Section {{ $o['in'] }} · pick to move it here</small>@endif</button>
                                    @empty
                                        <small class="ds-ws__none">{{ ($by === 'city' || ($by === 'both' && $pickKind === 'cities')) ? 'No city with that name.' : 'No province with that name.' }}</small>
                                    @endforelse
                                </span>
                                <button type="button" class="ds-ws__done" wire:click="closePick">Done</button>
                            </span>
                        @endif
                    </span>
                @else
                    <small class="ds-ws__muted">{{ $r['kind'] === 'check' ? 'Boxes with no '.(['city' => 'city', 'both' => 'city or province'][$by] ?? 'province').', or one no section has.' : 'Boxes coming back from the hubs.' }}</small>
                @endif
                @if ($spotsOn)
                    <span class="ds-ws__spots">
                        <span class="ds-ws__spotsw"><button type="button" role="switch" aria-checked="{{ $r['use_spots'] ? 'true' : 'false' }}" wire:click="toggleSpots({{ $i }})" @class(['ds-te__switch', 'is-on' => $r['use_spots']])><i></i></button><small>{{ $r['use_spots'] ? count($r['spots']).' '.Str::plural('spot', count($r['spots'])) : 'No spots · one area' }}</small></span>
                        @if ($r['use_spots'])
                            <span class="ds-ws__spotlist">@foreach ($r['spots'] as $sp)<span class="ds-ws__spot">{{ $sp }}<button type="button" wire:click="removeSpot({{ $i }}, @js($sp))" aria-label="Remove spot {{ $sp }}">✕</button></span>@endforeach<button type="button" class="ds-ws__addspot" wire:click="addSpot({{ $i }})">+ add</button></span>
                        @endif
                    </span>
                @endif
                {{-- Part 166d: ✕ always opens a confirm box on the page (no browser pop-up) --}}
                <button type="button" class="ds-ws__del" x-data x-on:click="$dispatch('ds-ask-remove', { i: {{ $i }} })" aria-label="Remove">✕</button>
            </div>
        @empty
            <div class="ds-ws__empty">
                <p>No sections yet for this warehouse. Without sections, unloading works as before.</p>
                <x-filament::button type="button" wire:click="suggest">Start with one section per hub</x-filament::button>
            </div>
        @endforelse
        <div class="ds-ws__newrow">
            <b>New section</b>
            <label><small>Code</small><input type="text" wire:model="newCode" maxlength="{{ $codeMax }}" placeholder="e.g. DV" aria-label="New section code" wire:keydown.enter.prevent="addRow"></label>
            <label class="is-name"><small>Name</small><input type="text" wire:model="newName" placeholder="e.g. Davao area" aria-label="New section name" wire:keydown.enter.prevent="addRow"></label>
            <x-filament::button type="button" color="gray" wire:click="addRow" icon="heroicon-o-plus">Add section</x-filament::button>
            @error('newCode')<small class="ds-ws__codeerr">{{ $message }}</small>@enderror
        </div>
        @error('rows')<p class="ds-ws__err">{{ $message }}</p>@enderror
        @foreach ($errors->get('rows.*') as $msgs)<p class="ds-ws__err">{{ $msgs[0] }}</p>@break @endforeach
    </section>

    <div class="ds-ws__two">
        <section class="ds-board__panel ds-ws__box">
            <h3>At unload</h3>
            <label class="ds-ws__toggle"><input type="checkbox" wire:model="labelScan"><span><b>Also scan the section label</b><small>Off: a box is saved in its section when it is scanned at the container. On: the crew also scans the QR on the section (once for a cartful of boxes).</small></span></label>
            <label class="ds-ws__toggle is-new"><input type="checkbox" wire:model.live="spotsOn"><span><b>Use spots inside sections (C1, C2…) <em class="ds-ws__newpill">new</em></b><small>{{ $spotsOn ? 'On: switch spots on for the sections that have racks (Spots column). At unload the crew scans the spot’s QR, taps it, or presses Skip.' : 'Off: sections only, like today.' }}</small></span></label>
            <p class="ds-ws__muted">Start with this off, for speed. Switch it on if boxes are often not where the system says.</p>
        </section>
        <section class="ds-board__panel ds-ws__box ds-ws__try">
            <h3>Try an address</h3>
            <p class="ds-ws__muted">Which section a box goes to, with the sections on this page (saved or not).</p>
            <span class="ds-ws__tryin"><input type="text" wire:model.live.debounce.400ms="tryCity" placeholder="City, e.g. Zamboanga City" aria-label="City"><input type="text" wire:model.live.debounce.400ms="tryProvince" placeholder="Province, e.g. Zamboanga del Sur" aria-label="Province"></span>
            @if ($try)
                <span class="ds-ws__tryout" style="--c: {{ $try['color'] }}"><b @class(['ds-ws__badge', \App\Support\Boxes\Sections::codeSize($try['code'])])>{{ $try['code'] }}</b><span><strong>{{ $try['name'] }}</strong><small>{{ $try['why'] }}</small></span></span>
            @endif
        </section>
        <section class="ds-board__panel ds-ws__box">
            <h3>How it works</h3>
            <p class="ds-ws__muted">At unload the Scan app shows the section for each box, from the receiver's {{ ['city' => 'city', 'both' => 'city (or else its province)'][$by] ?? 'province' }}, and keeps a customer's boxes together ("box 2 of 3"). A box with no {{ ['city' => 'city', 'both' => 'city or province'][$by] ?? 'province' }}, or one no section has, goes to <b>Check address</b>. Boxes for another warehouse can go straight onto a waiting truck.</p>
            <p class="ds-ws__muted ds-ws__spotnote"><b>Spots:</b> only in the sections where you switch them on. At unload the crew scans the spot’s QR, taps it, or presses Skip; a box with no spot is still in its section.</p>
        </section>
    </div>
    <div><x-filament::button type="submit">Save</x-filament::button></div>
</form>
</x-filament-panels::page>
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/SectionRemovePart166Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SectionRemovePart166Test.php.ds-new' <<'DISPATCH_FILE_END_2'
<?php

use App\Filament\Pages\WarehouseSections;
use App\Models\Boxes\WhSection;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 166b: removing a section in the middle keeps every other section with its own name, hub and provinces. */
it('removes one section and leaves the others as they were', function () {
    $this->seed(DemoSeeder::class);
    $wh = (int) User::where('email', 'warehouse@example.com')->value('warehouse_id');
    WhSection::where('warehouse_id', $wh)->delete();
    foreach ([['QA', 'Alpha', ['Abra']], ['QB', 'Bravo', ['Cebu']], ['QC', 'Charlie', ['Iloilo']], ['QD', 'Delta', ['Davao del Sur']]] as $n => [$c, $name, $pr]) {
        WhSection::create(['warehouse_id' => $wh, 'code' => $c, 'name' => $name, 'kind' => 'area', 'provinces' => $pr, 'sort' => $n]);
    }
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('admin'));

    $page = Livewire::test(WarehouseSections::class)->set('warehouseId', $wh);
    $i = collect($page->get('rows'))->search(fn ($r) => $r['code'] === 'QB');
    $page->call('removeRow', $i);
    // nothing moves: every row keeps its place, the removed one is only hidden until Save
    expect(collect($page->get('rows'))->pluck('code')->all())->toBe(['QA', 'QB', 'QC', 'QD'])
        ->and($page->get("rows.$i.gone"))->toBeTrue()
        ->and($page->get('rows.'.($i + 1).'.name'))->toBe('Charlie');
    $page->assertDontSeeHtml('>QB</b>')->assertSeeHtml('>QC</b>')->assertSee('Remove section');
    $page->call('save')->assertHasNoErrors();
    expect(collect($page->get('rows'))->pluck('code')->all())->toBe(['QA', 'QC', 'QD']);

    $saved = WhSection::where('warehouse_id', $wh)->orderBy('sort')->get()->map(fn ($s) => [$s->code, $s->name, array_values((array) $s->provinces)])->all();
    expect($saved)->toBe([['QA', 'Alpha', ['Abra']], ['QC', 'Charlie', ['Iloilo']], ['QD', 'Delta', ['Davao del Sur']]]);
});
DISPATCH_FILE_END_2

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Pages/WarehouseSections.php.ds-new' 'app/Filament/Pages/WarehouseSections.php'
mv -f 'resources/views/filament/boxes/sections.blade.php.ds-new' 'resources/views/filament/boxes/sections.blade.php'
mv -f 'tests/Feature/SectionRemovePart166Test.php.ds-new' 'tests/Feature/SectionRemovePart166Test.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="SectionRemovePart166|WarehouseSectionsTest|SectionsHistoryPhotosPart59" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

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
