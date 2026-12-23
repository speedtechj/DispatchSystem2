#!/usr/bin/env bash
#
# Dispatch System — Part 134b: Section provinces from boxes + transfer box totals
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part134b-section-provinces.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

# ---------------------------------------------------------------- app/Filament/Pages/WarehouseSections.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/WarehouseSections.php' <<'DISPATCH_FILE_END_0'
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
        for ($n = 1; $this->codeOwner($code) || collect($this->rows)->contains(fn ($r) => static::cleanCode($r['code'] ?? '') === $code); $n++) {
            $code = substr($base, 0, self::CODE_MAX - strlen((string) $n)).$n;
        }
        $this->rows[] = ['id' => null, 'code' => $code, 'name' => (string) $hub->hub_name, 'color' => self::COLORS[count($this->rows) % count(self::COLORS)], 'kind' => 'area', 'to' => 'hub:'.$hub->id, 'provinces' => [], 'cities' => [], 'use_spots' => false, 'spots' => []];
        $this->openPick(count($this->rows) - 1);
    }

    public static function cleanCode(?string $code): string
    {
        return mb_strtoupper(preg_replace('/\s+/', '', (string) $code));
    }

    /** The name of the section that already has this code (other than row $except), or null. */
    protected function codeOwner(string $code, ?int $except = null): ?string
    {
        foreach ($this->rows as $i => $r) {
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
        foreach ($this->rows as $i => $r) {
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
        unset($this->rows[$i]);
        $this->rows = array_values($this->rows);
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
            foreach ($this->rows as $r) {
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
            foreach (array_values($this->rows) as $i => $r) {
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
        foreach ($this->rows as $i => $r) {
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
            foreach ($this->rows as $i => $r) {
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
        foreach ($this->rows as $i => $r) {
            $c = static::cleanCode($r['code'] ?? '');
            if ($c !== '' && ($owner = $this->codeOwner($c, $i)) && $this->firstWithCode($c) !== $i) {
                $dupes[$i] = "{$c} is already used by \"{$owner}\". Pick another code.";
            }
        }
        $try = null;
        if (trim($this->tryCity.$this->tryProvince) !== '') {
            $hit = Sections::match($this->rows, $this->by, trim($this->tryCity) ?: null, trim($this->tryProvince) ?: null);
            $check = collect($this->rows)->firstWhere('kind', 'check');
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

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Schemas/WhdeliverylogForm.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Schemas'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Schemas/WhdeliverylogForm.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Schemas;

use App\Models\Truck;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Forms\Components\Toggle;
use Filament\Forms\Components\ToggleButtons;
use Filament\Schemas\Components\Utilities\Get;
use App\Models\Warehouse;
use App\Support\Hubs\HubBoxes;
use Filament\Schemas\Schema;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;

class WhdeliverylogForm
{
    public static function configure(Schema $schema): Schema
    {
        return $schema
            ->components([
                Select::make('truck_id')
                    ->searchable()
                    ->preload()
                    ->options(fn ($record) => \App\Support\Rentals::usable(Truck::query()
                        ->where('is_assigned', 0)
                        ->where('logistichub_id', '=', Auth::user()->logistichub_id)
                        ->where('is_active', 1))
                        ->pluck('plate_no', 'id')
                        // Part 97: the trip's own truck is in use (assigned), so it was missing here and showed as its number
                        ->union($record?->truck_id ? Truck::whereKey($record->truck_id)->pluck('plate_no', 'id') : []))
                    ->getOptionLabelUsing(fn ($value) => Truck::whereKey($value)->value('plate_no') ?? $value)
                    ->label('Truck')
                    ->required(),
                // Part 134 (board 163b): the other warehouses as chips with the boxes waiting for each, most boxes first
                ToggleButtons::make('warehouse_id')
                    ->inline()
                    ->options(fn () => static::warehouseChoices())
                    ->label('Warehouse')
                    ->helperText(fn (Get $get) => static::waitingText($get('warehouse_id')))
                    ->live()
                    ->required(),
                DatePicker::make('departure_date')
                    ->native()
                    ->required(),
                DatePicker::make('delivery_date')
                    ->native()
                    ->required(),
            ]);
    }

    /** Part 134: "Tarlac warehouse · 37" for each other warehouse, most boxes first. */
    public static function warehouseChoices(): array
    {
        $counts = HubBoxes::forWarehouses(Auth::user()?->warehouse_id);
        $names = Warehouse::query()->when(Auth::user()?->warehouse_id, fn (Builder $q, $id) => $q->where('id', '!=', $id))->orderBy('name')->pluck('name', 'id');

        return $names->sortBy(fn ($n, $id) => [-($counts[$id]['boxes'] ?? 0), mb_strtolower((string) $n)])
            ->mapWithKeys(fn ($n, $id) => [$id => $counts->isEmpty() ? $n : $n.' · '.($counts[$id]['boxes'] ?? 0)])->all();
    }

    /** Part 134: "37 boxes waiting for Tarlac warehouse · in sections T (25), N (12)". */
    public static function waitingText(mixed $warehouseId): string
    {
        $counts = HubBoxes::forWarehouses(Auth::user()?->warehouse_id);
        if (! $warehouseId) {
            return $counts->isEmpty() ? '' : 'Other warehouses · most boxes first · boxes waiting here, not on a trip';
        }
        $r = $counts[(int) $warehouseId] ?? null;
        $name = Warehouse::whereKey($warehouseId)->value('name') ?? 'this warehouse';
        if (! $r || ! $r['boxes']) {
            return 'No boxes waiting for '.$name.' in a section.';
        }

        return $r['boxes'].' '.($r['boxes'] === 1 ? 'box' : 'boxes').' waiting for '.$name.' · in sections '
            .collect($r['sections'])->filter()->map(fn ($n, $c) => $c.' ('.$n.')')->implode(', ');
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Boxes/Sections.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/Sections.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Boxes;

use App\Models\AppSetting;
use App\Models\Boxes\WhSection;
use App\Models\Boxes\WhSpot;
use App\Models\Invoice;
use App\Support\Hubs\HubAreas;
use App\Support\Maps\Barangays;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Which section of the warehouse a box goes to, from the receiver's province.
 * Each warehouse sets its own sections (Admin → Settings → Warehouse sections);
 * sections with no warehouse are for every warehouse.
 */
class Sections
{
    /** @var array<int, Collection<int, WhSection>> */
    protected static array $memo = [];

    public static function ready(): bool
    {
        return Schema::hasTable('wh_sections');
    }

    /** The sections of a warehouse, in order. */
    public static function of(?int $warehouseId): Collection
    {
        if (! static::ready()) {
            return collect();
        }

        return static::$memo[spl_object_id(app()).':'.(int) $warehouseId] ??= WhSection::query()->with(array_merge(['hub:id,hub_name', 'toWarehouse:id,name'], Schema::hasTable('wh_spots') ? ['spots'] : []))
            ->where('is_active', true)
            ->where(fn ($q) => $q->whereNull('warehouse_id')->when($warehouseId, fn ($q) => $q->orWhere('warehouse_id', $warehouseId)))
            ->orderBy('sort')->orderBy('code')->get();
    }

    public static function forget(): void
    {
        static::$memo = [];
    }

    /** Does this warehouse use sections at all? */
    public static function used(?int $warehouseId): bool
    {
        return static::of($warehouseId)->where('kind', 'area')->isNotEmpty();
    }

    /** "Cebu" for "Province of Cebu", "cebu ", "CEBU PROV." */
    public static function clean(?string $province): string
    {
        $p = Str::lower(Str::squish((string) $province));
        $p = preg_replace('/\b(province of|prov\.?|province)\b/u', '', $p);
        $p = trim(preg_replace('/[^\p{L}\p{N} ]+/u', ' ', $p));
        $p = Str::squish($p);

        return match ($p) {
            'ncr', 'metro manila', 'national capital region', 'manila' => 'metro manila',
            default => $p,
        };
    }

    /** "province" (default), "city", or "both" (Part 59: provinces and cities, a city wins over its province). */
    public static function by(?int $warehouseId): string
    {
        $v = AppSetting::get('sections.by.'.(int) $warehouseId);

        return in_array($v, ['city', 'both'], true) ? $v : 'province';
    }

    public static function setBy(?int $warehouseId, string $by): void
    {
        AppSetting::put('sections.by.'.(int) $warehouseId, in_array($by, ['city', 'both'], true) ? $by : null);
    }

    /** "San Jose · Nueva Ecija": a city always with its province (two San Jose are two places). */
    public static function cityLabel(?string $city, ?string $province): string
    {
        return Str::title(Str::squish((string) $city)).' · '.Str::title(Str::squish((string) $province));
    }

    /** "san jose|nueva ecija" for a city label or a city and its province. */
    public static function cityKey(?string $city, ?string $province = null): string
    {
        if ($province === null && str_contains((string) $city, ' · ')) {
            [$city, $province] = explode(' · ', (string) $city, 2);
        }

        return Barangays::cityKey((string) $city).'|'.static::clean($province);
    }

    /** All provinces, A to Z. */
    public static function provinceOptions(): array
    {
        $all = collect(HubAreas::REGIONS)->flatten()->merge(static::boxProvinces())->all();
        sort($all);

        return $all;
    }

    /**
     * Part 134 (board 163): provinces written on box addresses that are not on the official list
     * (e.g. "Cagayan Valley", a region name), so a section can have them.
     * @return list<string>
     */
    public static function boxProvinces(): array
    {
        return Cache::remember('sections.box-provinces', 600, function () {
            $official = collect(HubAreas::REGIONS)->flatten()->map(fn ($p) => static::clean($p))->flip();

            return Invoice::query()->whereNotNull('receiver_province')->where('receiver_province', '!=', '')
                ->distinct()->limit(2000)->pluck('receiver_province')
                ->map(fn ($p) => Str::title(Str::squish((string) $p)))
                ->reject(fn ($p) => static::clean($p) === '' || $official->has(static::clean($p)))
                ->unique(fn ($p) => static::clean($p))->sort()->values()->all();
        });
    }

    /**
     * Part 134 (board 163): after the sections are saved, boxes on the floor in Check address or with no section
     * that a section now has move to it, so the counts are right at once. Boxes in another section stay.
     * @return array<string, int> "N · North Luzon" => boxes moved, and '_boxes' => list of box numbers (first 30)
     */
    public static function resort(int $warehouseId): array
    {
        static::forget();
        $sections = static::of($warehouseId);
        if ($sections->where('kind', 'area')->isEmpty()) {
            return [];
        }
        $check = $sections->where('kind', 'check')->pluck('id')->all();
        $by = static::by($warehouseId);
        $moves = [];
        $boxes = [];
        \App\Support\Hubs\HubBoxes::waiting($warehouseId)
            ->where(fn ($q) => $q->whereNull('invoices.wh_section_id')->when($check, fn ($w) => $w->orWhereIn('invoices.wh_section_id', $check)))
            ->select(['invoices.id', 'invoices.invoice', 'invoices.receiver_city', 'invoices.receiver_province'])
            ->orderBy('invoices.id')
            ->chunk(1000, function ($rows) use ($sections, $by, &$moves, &$boxes) {
                foreach ($rows as $r) {
                    $hit = static::match($sections, $by, $r->receiver_city, $r->receiver_province);
                    if ($hit) {
                        $moves[$hit->id][] = $r->id;
                        if (count($boxes) < 30) {
                            $boxes[] = (string) $r->invoice;
                        }
                    }
                }
            });
        $out = [];
        foreach ($moves as $sid => $ids) {
            foreach (array_chunk($ids, 1000) as $part) {
                $set = ['wh_section_id' => $sid, 'sectioned_at' => now()];
                if (Schema::hasColumn('invoices', 'wh_spot_id')) {
                    $set['wh_spot_id'] = null;
                }
                Invoice::query()->whereIn('id', $part)->update($set);
            }
            $s = $sections->firstWhere('id', $sid);
            $out[$s->code.' · '.$s->name] = count($ids);
        }
        if ($out) {
            $out['_boxes'] = $boxes;
        }

        return $out;
    }

    /** Cities and municipalities with their province, from the addresses of the boxes, A to Z. */
    public static function cityOptions(): array
    {
        return Cache::remember('sections.city-options', 600, fn () => Invoice::query()
            ->whereNotNull('receiver_city')->where('receiver_city', '!=', '')->whereNotNull('receiver_province')->where('receiver_province', '!=', '')
            ->distinct()->limit(5000)->get(['receiver_city', 'receiver_province'])
            ->map(fn ($r) => static::cityLabel($r->receiver_city, $r->receiver_province))
            ->unique(fn ($l) => static::cityKey($l))->sort()->values()->all());
    }

    // ---------------------------------------------------------------- spots (optional, board 50)

    /** Spots inside sections are used in this warehouse. */
    public static function spotsOn(?int $warehouseId): bool
    {
        return (bool) AppSetting::get('sections.spots.'.(int) $warehouseId, false) && Schema::hasTable('wh_spots');
    }

    public static function setSpotsOn(?int $warehouseId, bool $on): void
    {
        AppSetting::put('sections.spots.'.(int) $warehouseId, $on ? '1' : null);
    }

    /** The spots of a section, when spots are on for its warehouse and this section uses them. */
    public static function spotsOf(?WhSection $s): Collection
    {
        if (! $s || ! $s->use_spots || ! static::spotsOn($s->warehouse_id)) {
            return collect();
        }

        return $s->relationLoaded('spots') ? $s->spots : $s->spots()->get();
    }

    /** The spot a spot-label QR names ("SPOT-7"), or null. */
    public static function spotFromCode(string $code): ?WhSpot
    {
        return preg_match('/^SPOT-(\d+)$/', $code, $m) && Schema::hasTable('wh_spots') ? WhSpot::find((int) $m[1]) : null;
    }

    /**
     * The section for a box: by its province, or by its city when the warehouse chose City.
     * A box with no province (or city), or one no section has, goes to Check address (when the warehouse has one).
     */
    public static function forInvoice(Invoice $invoice, ?int $warehouseId = null): ?WhSection
    {
        $wh = $warehouseId ?? $invoice->warehouse_id;
        $sections = static::of($wh);
        if ($sections->isEmpty()) {
            return null;
        }
        $hit = static::match($sections, static::by($wh), $invoice->receiver_city, $invoice->receiver_province);

        return $hit ?? $sections->firstWhere('kind', 'check');
    }

    /**
     * The area section for a city and province, from sections as models or as page rows (arrays).
     * "city": cities only. "province": provinces only. "both": a city first, then its province.
     */
    public static function match(iterable $sections, string $by, ?string $city, ?string $province): mixed
    {
        $get = fn ($s, $k) => is_array($s) ? ($s[$k] ?? null) : $s->{$k};
        $areas = collect($sections)->filter(fn ($s) => $get($s, 'kind') === 'area');
        if ($by !== 'province' && filled($city)) {
            $key = static::cityKey($city, $province);
            foreach ($areas as $s) {
                foreach ((array) $get($s, 'cities') as $c) {
                    if (static::cityKey($c) === $key) {
                        return $s;
                    }
                }
            }
        }
        $p = static::clean($province);
        if ($by !== 'city' && $p !== '') {
            foreach ($areas as $s) {
                foreach ((array) $get($s, 'provinces') as $x) {
                    if (static::clean($x) === $p) {
                        return $s;
                    }
                }
            }
        }

        return null;
    }

    /** Part 59: how big a section code is drawn, by its length (1–2 full, 3 smaller, 4 smallest). */
    public static function codeSize(?string $code): string
    {
        return match (mb_strlen((string) $code)) { 0, 1, 2 => 'is-len2', 3 => 'is-len3', default => 'is-len4' };
    }

    /** Why a box went to Check address (shown in the Scan app). */
    public static function whyCheck(Invoice $invoice): string
    {
        $by = static::by($invoice->warehouse_id);
        if ($by === 'both') {
            return blank($invoice->receiver_city) && blank($invoice->receiver_province) ? 'No city or province in the address.'
                : 'No section is set for "'.static::cityLabel($invoice->receiver_city, $invoice->receiver_province).'" or its province.';
        }
        if ($by === 'city') {
            return blank($invoice->receiver_city) ? 'No city in the address.'
                : 'No section is set for "'.static::cityLabel($invoice->receiver_city, $invoice->receiver_province).'".';
        }

        return blank($invoice->receiver_province)
            ? 'No province in the address.'
            : 'No section is set for "'.Str::title($invoice->receiver_province).'".';
    }

    /** The section a section-label QR names ("SEC-12"), or null. */
    public static function fromCode(string $code): ?WhSection
    {
        return preg_match('/^SEC-(\d+)$/', $code, $m) && static::ready() ? WhSection::find((int) $m[1]) : null;
    }

    /** The section for boxes going to another warehouse (for "put in section instead"). */
    public static function forWarehouse(?int $warehouseId, int $toWarehouseId): ?WhSection
    {
        return static::of($warehouseId)->firstWhere('to_warehouse_id', $toWarehouseId);
    }

    /** Also scan the section label at unload? Off by default, set for each warehouse. */
    public static function labelScan(?int $warehouseId): bool
    {
        return (bool) AppSetting::get('sections.label_scan.'.(int) $warehouseId, false);
    }

    public static function setLabelScan(?int $warehouseId, bool $on): void
    {
        AppSetting::put('sections.label_scan.'.(int) $warehouseId, $on ? '1' : null);
    }

    /** For the Scan app: the big tile. */
    public static function tile(?WhSection $s): ?array
    {
        return $s ? ['code' => $s->code, 'name' => $s->name ?: $s->goesTo(), 'color' => $s->color, 'kind' => $s->kind] : null;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Hubs/HubBoxes.php
mkdir -p 'app/Support/Hubs'
cat > 'app/Support/Hubs/HubBoxes.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Hubs;

use App\Models\Boxes\WhSection;
use App\Models\Inventory;
use App\Models\Logistichub;
use App\Support\Boxes\Holds;
use Illuminate\Support\Collection;

/**
 * Part 127 (boards 158, 158b, 158c): which partner hubs belong to a warehouse, and how many boxes wait for each.
 * A hub belongs to a warehouse when one of its sections "Goes to" the hub (Settings › Warehouse sections).
 * Boxes: on the floor of that warehouse, in those sections, on no trip, not on hold, not for customer pickup.
 * Counted fresh every time (nothing stored).
 */
class HubBoxes
{
    /** @return Collection<int, array{hub: Logistichub, sections: list<string>, boxes: int}> keyed by hub id, most boxes first */
    public static function forWarehouse(?int $warehouseId): Collection
    {
        if (! WhSection::query()->exists()) {
            return collect();
        }
        // Part 127c: an account with no warehouse (the office) sees every warehouse together
        $sections = WhSection::query()->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))
            ->whereNotNull('logistichub_id')->orderBy('code')->get(['id', 'code', 'logistichub_id']);
        if ($sections->isEmpty()) {
            return collect();
        }
        $counts = static::countBySection($warehouseId, $sections->pluck('id')->all());
        $hubs = Logistichub::query()->whereIn('id', $sections->pluck('logistichub_id')->unique())->get()->keyBy('id');

        return $sections->groupBy('logistichub_id')
            ->filter(fn ($g, $hubId) => $hubs->has($hubId))
            ->map(fn ($g, $hubId) => ['hub' => $hubs[$hubId], 'sections' => $g->pluck('code')->unique()->values()->all(),
                'boxes' => (int) $g->sum(fn ($s) => $counts[$s->id] ?? 0)])
            ->sortBy(fn ($r) => [-$r['boxes'], mb_strtolower((string) $r['hub']->hub_name)]);
    }

    /** Active hubs that no section of any warehouse goes to. */
    public static function withoutSection(?int $exceptHubId = null): Collection
    {
        $linked = WhSection::query()->whereNotNull('logistichub_id')->distinct()->pluck('logistichub_id');

        return Logistichub::query()->where('is_active', true)->whereNotIn('id', $linked)
            ->when($exceptHubId, fn ($q) => $q->where('id', '!=', $exceptHubId))->orderBy('hub_name')->get();
    }

    /**
     * Part 134 (board 163b): the other warehouses this warehouse sends to, with the boxes waiting for each.
     * @return Collection<int, array{boxes: int, sections: array<string, int>}> keyed by warehouse id, most boxes first
     */
    public static function forWarehouses(?int $warehouseId): Collection
    {
        if (! WhSection::query()->exists()) {
            return collect();
        }
        $sections = WhSection::query()->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))
            ->whereNotNull('to_warehouse_id')->orderBy('code')->get(['id', 'code', 'to_warehouse_id']);
        if ($sections->isEmpty()) {
            return collect();
        }
        $counts = static::countBySection($warehouseId, $sections->pluck('id')->all());

        return $sections->groupBy('to_warehouse_id')
            ->map(function ($g) use ($counts) {
                $by = [];
                foreach ($g as $s) {
                    $by[$s->code] = ($by[$s->code] ?? 0) + ($counts[$s->id] ?? 0);
                }

                return ['boxes' => array_sum($by), 'sections' => $by];
            })
            ->sortByDesc('boxes');
    }

    /**
     * Part 134 (board 163): boxes waiting on the floor by the province written on the address (cleaned), same rule as the section totals.
     * @return array<string, int> clean province => boxes
     */
    public static function byProvince(?int $warehouseId): array
    {
        $out = [];
        foreach (static::waiting($warehouseId)->toBase()->selectRaw('invoices.receiver_province as p, count(*) as n')->groupBy('invoices.receiver_province')->get() as $r) {
            $k = \App\Support\Boxes\Sections::clean($r->p);
            if ($k !== '') {
                $out[$k] = ($out[$k] ?? 0) + (int) $r->n;
            }
        }

        return $out;
    }

    /** Part 134: boxes on the floor of a warehouse, on no open trip, not on hold (the one rule for every count). */
    public static function waiting(?int $warehouseId)
    {
        $q = Inventory::query()->onFloor($warehouseId)
            ->whereDoesntHave('tripInvoices', fn ($t) => $t->whereHas('deliverylog')->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')))
            ->whereDoesntHave('whTripInvoices', fn ($m) => $m->whereHas('whdeliverylog')->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')));
        Holds::exclude($q, 'invoices.id');

        return $q;
    }

    /** @return array<int, int> section id => boxes waiting */
    protected static function countBySection(?int $warehouseId, array $sectionIds): array
    {
        $q = Inventory::query()->onFloor($warehouseId)
            ->whereIn('invoices.wh_section_id', $sectionIds)
            ->whereDoesntHave('tripInvoices', fn ($t) => $t->whereHas('deliverylog')->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')))
            ->whereDoesntHave('whTripInvoices', fn ($m) => $m->whereHas('whdeliverylog')->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')));
        Holds::exclude($q, 'invoices.id');

        return $q->toBase()->selectRaw('invoices.wh_section_id as s, count(*) as n')->groupBy('invoices.wh_section_id')
            ->pluck('n', 's')->map(fn ($n) => (int) $n)->all();
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/boxes/sections.blade.php
mkdir -p 'resources/views/filament/boxes'
cat > 'resources/views/filament/boxes/sections.blade.php' <<'DISPATCH_FILE_END_4'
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

    <section class="ds-board__panel ds-ws__list">
        <div @class(['ds-ws__row', 'is-head', 'has-spots' => $spotsOn])><span>Code</span><span>Name</span><span>Kind</span><span>Goes to</span><span>{{ ['city' => 'Receiver cities and municipalities', 'both' => 'Receiver provinces and cities'][$by] ?? 'Receiver provinces' }}</span>@if ($spotsOn)<span class="ds-ws__new">Spots (optional)</span>@endif<span></span></div>
        @forelse ($rows as $i => $r)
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
                <button type="button" class="ds-ws__del" wire:click="removeRow({{ $i }})" wire:confirm="Remove section {{ $r['code'] }}?" aria-label="Remove">✕</button>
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
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/SectionProvincesPart134Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SectionProvincesPart134Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Support\Boxes\Sections;
use App\Support\Hubs\HubBoxes;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Schemas\WhdeliverylogForm;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;

uses(RefreshDatabase::class);

/** Part 134 (boards 163, 163b): provinces from box addresses in sections, boxes moved on Save, boxes per warehouse on a transfer. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->wh = (int) $this->u->warehouse_id;
    $this->check = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'XQ', 'name' => 'Check address', 'kind' => 'check']);
    $this->box = Invoice::findOrFail(\App\Models\Inventory::query()->whereDoesntHave('tripInvoices')->whereDoesntHave('whTripInvoices')->value('id'));
    $this->box->forceFill(['warehouse_id' => $this->wh, 'wh_section_id' => $this->check->id, 'is_verified' => true, 'is_delivered' => false,
        'receiver_province' => 'Zqv Valley', 'receiver_city' => 'Zqv Town'])->saveQuietly();
    Cache::forget('sections.box-provinces');
    Sections::forget();
});

it('lists a province written on box addresses that is not official, with its boxes on the floor', function () {
    expect(Sections::boxProvinces())->toContain('Zqv Valley')
        ->and(Sections::provinceOptions())->toContain('Zqv Valley')->toContain('Cagayan')
        ->and(HubBoxes::byProvince($this->wh)['zqv valley'] ?? 0)->toBe(1);
});

it('moves boxes in Check address to the section that now has their province, and leaves others', function () {
    $sec = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'ZQ', 'name' => 'North', 'kind' => 'area', 'provinces' => ['Zqv Valley']]);
    $moved = Sections::resort($this->wh);
    expect($moved['ZQ · North'] ?? 0)->toBe(1)
        ->and($moved['_boxes'])->toContain((string) $this->box->invoice)
        ->and($this->box->fresh()->wh_section_id)->toBe($sec->id);

    // a box already in a real section stays
    $other = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'ZO', 'name' => 'Other', 'kind' => 'area', 'provinces' => ['Nowhere']]);
    $this->box->forceFill(['wh_section_id' => $other->id])->saveQuietly();
    Sections::resort($this->wh);
    expect($this->box->fresh()->wh_section_id)->toBe($other->id);
});

it('counts the boxes waiting for another warehouse and shows them on the transfer chips', function () {
    // the demo has one warehouse: copy it (every required column filled) as the other warehouse
    $to = Warehouse::where('id', '!=', $this->wh)->first() ?? tap(Warehouse::findOrFail($this->wh)->replicate()->fill(['name' => 'Zqv Warehouse']))->save();
    $sec = WhSection::create(['warehouse_id' => $this->wh, 'code' => 'TW', 'name' => 'To there', 'kind' => 'area', 'to_warehouse_id' => $to->id, 'provinces' => ['Zqv Valley']]);
    $this->box->forceFill(['wh_section_id' => $sec->id])->saveQuietly();
    $this->actingAs($this->u);
    expect(HubBoxes::forWarehouses($this->wh)[$to->id]['boxes'])->toBe(1)
        ->and(WhdeliverylogForm::warehouseChoices()[$to->id])->toEndWith(' · 1')
        ->and(WhdeliverylogForm::waitingText($to->id))->toContain('1 box waiting')->toContain('TW (1)');
});
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="SectionProvincesPart134Test|HubBoxesPart127Test|WarehouseSectionsTest|ReceiveSectionPart126Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
