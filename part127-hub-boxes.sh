#!/usr/bin/env bash
#
# Dispatch System — Part 127: hubs of a warehouse + boxes waiting
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part127-hub-boxes.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 9 files"

# ---------------------------------------------------------------- app/Filament/Pages/HubIslands.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/HubIslands.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\Logistichub;
use App\Support\Shipping\Islands;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/**
 * Settings → Hubs · island & sea: where each hub is, and whether boxes go there by sea.
 * Only hubs reached by sea show in Sea shipments → trip to the port.
 */
class HubIslands extends Page
{
    protected string $view = 'filament.shipping.hub-islands';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedMap;

    protected static ?string $navigationLabel = 'Hubs · island & sea';

    protected static ?string $title = 'Hubs · island & sea';

    protected static ?string $slug = 'hub-islands';

    protected static ?int $navigationSort = 94;

    /** Part 127 (board 158c): no menu of its own; it is a tab of Warehouse coverage. The URL still works. */
    public static function shouldRegisterNavigation(): bool
    {
        return false;
    }

    public static function canAccess(): bool
    {
        return Islands::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function setIsland(int $id, string $island): void
    {
        if ($hub = Logistichub::find($id)) {
            $hub->forceFill(['island' => array_key_exists($island, Islands::ISLANDS) || $island === Islands::PER_BOX ? $island : null])->save();
        }
    }

    public function toggleSea(int $id): void
    {
        if ($hub = Logistichub::find($id)) {
            $hub->forceFill(['by_sea' => ! Islands::bySea($hub)])->save();
        }
    }

    /** Part 112 (board 144): By truck, By sea or Partner picks up. */
    public function setWay(int $id, string $way): void
    {
        $hub = Logistichub::find($id);
        if (! $hub || ! $hub->is_company || ! in_array($way, ['truck', 'sea', 'pick'], true)) {
            return;
        }
        $fill = ['by_sea' => $way === 'sea'];
        if (\App\Support\Shipping\PartnerPickups::ready()) {
            $fill['partner_pickup'] = $way === 'pick';
        } elseif ($way === 'pick') {
            return;
        }
        $hub->forceFill($fill)->save();
    }

    public function setPort(int $id, string $port): void
    {
        if ($hub = Logistichub::find($id)) {
            $hub->forceFill(['port' => trim(mb_substr($port, 0, 80)) ?: null])->save();
        }
    }

    protected function getViewData(): array
    {
        return [
            'hubs' => Logistichub::orderByDesc('is_company')->orderBy('hub_name')->get()->map(fn ($h) => [
                'h' => $h, 'island' => Islands::perBox($h) ? Islands::PER_BOX : Islands::islandOf($h), 'set' => (bool) $h->island, 'sea' => Islands::bySea($h),
                'pick' => Islands::pickup($h), // Part 112
                'seaSet' => $h->by_sea !== null, 'suggest' => Islands::suggest($h), 'port' => $h->port, 'lastPort' => Islands::port($h),
            ]),
            'islands' => Islands::ISLANDS + [Islands::PER_BOX => 'Per box (from the receiver\'s province)'],
            'canPick' => \App\Support\Shipping\PartnerPickups::ready(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Pages/WarehouseSections.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/WarehouseSections.php' <<'DISPATCH_FILE_END_1'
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
        $this->loadRows();
        Notification::make()->title('Warehouse sections saved')->success()->send();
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
            $options = collect($all)->reject(fn ($v) => isset($mine[$keyOf($v)]))
                ->filter(fn ($v) => $q === '' || str_contains(mb_strtolower($v), $q))->take(200)
                ->map(fn ($v) => ['value' => $v, 'in' => $owner[$keyOf($v)] ?? null])->values()->all();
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/Trips/NewTripRecord.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/NewTripRecord.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Support\Hubs\HubAreas;
use App\Support\Trips\CityTrips;
use App\Support\Warehouses\Routes;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\CreateRecord;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * New trip by hand (board 44): where it goes, the truck (cards with space and crew), when, paperwork,
 * and a live summary. Used by the Admin, Warehouse and Partner hub panels.
 */
abstract class NewTripRecord extends CreateRecord
{
    protected string $view = 'filament.trips.new-trip';

    /** A partner hub's own trips always go direct to its customers. */
    protected static bool $atHub = false;

    /** The panel's Assign invoice page (Admin Routeinvoice, Warehouse Hubroute, Partner hub Routeinvoice). */
    protected static ?string $assignPage = null;

    /** Part 55: the Warehouse panel picks a route (Delivery routes) under "Direct to customers". */
    protected static bool $routes = false;

    public ?int $route = null;

    public string $go = 'direct';

    public ?int $hub = null;

    /** Part 127 (board 158): show the hubs that have no section at this warehouse too. */
    public bool $allHubs = false;

    public ?int $truck = null;

    public string $day = 'today';

    public string $date = '';

    public string $eta = '';

    public int $tripDay = 1;

    public string $waybill = '';

    public string $container = '';

    public function mount(): void
    {
        parent::mount();
        $this->date = today()->toDateString();
        $this->eta = today()->addDay()->toDateString();
        $this->truck = $this->trucks()->firstWhere('state', 'free')['id'] ?? null;
    }

    public function getTitle(): string|Htmlable
    {
        return 'New trip by hand';
    }

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function getBreadcrumbs(): array
    {
        return [];
    }

    protected function trucks()
    {
        $kinds = Truck::where('logistichub_id', Auth::user()->logistichub_id)->pluck('category', 'id');

        return (new CityTrips(Auth::user()))->trucks()->map(fn ($t) => $t + ['kind' => (string) ($kinds[$t['id']] ?? '')]);
    }

    protected function routesOn(): bool
    {
        return static::$routes && ! static::$atHub && Routes::has(Auth::user()?->warehouse_id);
    }

    /** Part 55: pick a route (null = no route); its default truck is picked when it is not off. */
    public function pickRoute(?int $id = null): void
    {
        $r = $id ? Routes::find(Auth::user()?->warehouse_id, $id) : null;
        $this->route = $r?->id;
        if ($r?->truck_id) {
            $t = $this->trucks()->firstWhere('id', (int) $r->truck_id);
            if ($t && $t['state'] !== 'off') {
                $this->truck = (int) $r->truck_id;
            }
        }
    }

    public function pickGo(string $go): void
    {
        $this->go = $go === 'hub' && ! static::$atHub ? 'hub' : 'direct';
        if ($this->go === 'hub') {
            $this->route = null;
        }
        if ($this->go === 'hub' && ! $this->hub) {
            // Part 127: the hub of this warehouse with the most boxes first
            $this->hub = $this->hubBoard()->keys()->first() ?? $this->hubs()->first()?->id;
        }
    }

    public function toggleAllHubs(): void
    {
        $this->allHubs = ! $this->allHubs;
    }

    /** Part 127 (board 158): this warehouse's hubs (a section goes to them) with the boxes waiting, most first. */
    protected function hubBoard()
    {
        return \App\Support\Hubs\HubBoxes::forWarehouse(Auth::user()?->warehouse_id)
            ->reject(fn ($r, $id) => (int) $id === (int) Auth::user()?->logistichub_id || ! $r['hub']->is_active);
    }

    public function pickHub(int $id): void
    {
        $this->hub = $id;
    }

    public function pickTruck(int $id): void
    {
        $t = $this->trucks()->firstWhere('id', $id);
        if ($t && $t['state'] !== 'off') {
            $this->truck = $id;
        }
    }

    public function setDay(string $day): void
    {
        $this->day = in_array($day, ['today', 'tomorrow', 'date'], true) ? $day : 'today';
        if ($this->day !== 'date') {
            $this->date = ($this->day === 'tomorrow' ? today()->addDay() : today())->toDateString();
        }
        $this->eta = Carbon::parse($this->date)->addDay()->toDateString();
    }

    public function updatedDate(): void
    {
        $this->day = 'date';
        $this->eta = Carbon::parse($this->date ?: today())->addDay()->toDateString();
    }

    protected function hubs()
    {
        return Logistichub::query()->where('is_active', true)->where('id', '!=', Auth::user()->logistichub_id)
            ->orderByDesc('is_company')->orderBy('hub_name')->get();
    }

    public function waybillOk(): ?bool
    {
        return $this->waybill === '' ? null : (bool) preg_match('/^[A-Z]{1,4}-?\d{3,}$/i', trim($this->waybill));
    }

    /** Create the trip; $addBoxes opens Assign invoice for it. */
    public function createTrip(bool $addBoxes = false): void
    {
        $this->validate([
            'date' => 'required|date', 'eta' => 'required|date', 'tripDay' => 'required|integer|min:1|max:9',
            'truck' => static::$atHub ? 'required|integer' : 'nullable|integer',
            'waybill' => 'nullable|string|max:60', 'container' => 'nullable|string|max:60',
        ], ['truck.required' => 'Pick the truck.']);
        $u = Auth::user();
        $to = ! static::$atHub && $this->go === 'hub' && $this->hub ? $this->hub : $u->logistichub_id;
        $paper = trim(collect([trim($this->waybill), trim($this->container)])->filter()->join(' / '));
        $trip = Deliverylog::create([
            'truck_id' => $this->truck, 'trip_day' => $this->tripDay, 'eta' => $this->eta, 'departure_date' => $this->date,
            'assigned_to' => $to, 'logistichub_id' => $u->logistichub_id, 'user_id' => $u->id,
            'waybill_number' => $paper ?: null,
        ] + (Schema::hasColumn('deliverylogs', 'made_by') ? ['made_by' => 'manual'] : [])
          + ($this->routesOn() && $this->go === 'direct' && $this->route && Routes::tripColumn() && Routes::find($u->warehouse_id, $this->route) ? ['route_id' => $this->route] : []));
        if ($this->truck && ! static::$atHub) {
            Truck::whereKey($this->truck)->update(['is_assigned' => 1]);
        }
        $this->record = $trip;
        Notification::make()->title('Trip '.$trip->trip_number.' created')->success()->send();

        $assign = static::$assignPage;
        $this->redirect($addBoxes && $assign ? $assign::getUrl(['ownerRecord' => $trip->id]) : static::getResource()::getUrl('edit', ['record' => $trip]));
    }

    protected function getViewData(): array
    {
        $trucks = $this->trucks();
        $sel = $trucks->firstWhere('id', $this->truck);
        $hubs = static::$atHub ? collect() : $this->hubs();
        $plan = collect(Filament::getCurrentPanel()?->getPages() ?? [])->first(fn ($p) => is_subclass_of($p, PlanTripsPage::class));

        $routesOn = $this->routesOn();
        $wh = Auth::user()?->warehouse_id;
        $routes = $routesOn ? Routes::of($wh) : collect();
        $selRoute = $routesOn && $this->route ? $routes->firstWhere('id', $this->route) : null;

        return [
            'routesOn' => $routesOn, 'routes' => $routes, 'selRoute' => $selRoute,
            'routeWaiting' => $routesOn ? Routes::waiting((int) $wh, Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null) : [],
            'routeDay' => fn ($r) => Routes::isDay($r, Carbon::parse($this->date ?: today())),
            'routeDays' => fn ($r) => Routes::daysText($r),
            'atHub' => static::$atHub, 'trucks' => $trucks, 'sel' => $sel, 'hubs' => $hubs,
            'hubBoard' => $hubBoard = (static::$atHub ? collect() : $this->hubBoard()), // Part 127
            'otherHubs' => $hubs->reject(fn ($h) => $hubBoard->has($h->id))->values(),
            'hubName' => Logistichub::whereKey(Auth::user()->logistichub_id)->value('hub_name'),
            'toName' => $this->go === 'hub' ? ($hubs->firstWhere('id', $this->hub)?->hub_name ?? '—') : null,
            'planUrl' => $plan ? $plan::getUrl() : null,
            'listUrl' => static::getResource()::getUrl('index'),
            'waybillOk' => $this->waybillOk(),
            'color' => fn (int $id) => class_exists(HubAreas::class) ? HubAreas::color($id) : '#1d6fb8',
            'fmt' => fn (?string $d) => $d ? Carbon::parse($d)->format('D, M j') : '—',
        ];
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
        if (! $warehouseId || ! WhSection::query()->exists()) {
            return collect();
        }
        $sections = WhSection::query()->where('warehouse_id', $warehouseId)->whereNotNull('logistichub_id')->orderBy('code')->get(['id', 'code', 'logistichub_id']);
        if ($sections->isEmpty()) {
            return collect();
        }
        $counts = static::countBySection($warehouseId, $sections->pluck('id')->all());
        $hubs = Logistichub::query()->whereIn('id', $sections->pluck('logistichub_id')->unique())->get()->keyBy('id');

        return $sections->groupBy('logistichub_id')
            ->filter(fn ($g, $hubId) => $hubs->has($hubId))
            ->map(fn ($g, $hubId) => ['hub' => $hubs[$hubId], 'sections' => $g->pluck('code')->all(),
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

    /** @return array<int, int> section id => boxes waiting */
    protected static function countBySection(int $warehouseId, array $sectionIds): array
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
                                        <button type="button" wire:click="addPlace(@js($o['value']))"><b>{{ $o['value'] }}</b>@if ($o['in'])<small>In Section {{ $o['in'] }} · pick to move it here</small>@endif</button>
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

# ---------------------------------------------------------------- resources/views/filament/shipping/hub-islands.blade.php
mkdir -p 'resources/views/filament/shipping'
cat > 'resources/views/filament/shipping/hub-islands.blade.php' <<'DISPATCH_FILE_END_5'
<x-filament-panels::page>
<div class="ds-sp">
{{-- Part 127 (board 158c): Hubs · island & sea is a tab of Warehouse coverage --}}
@php($dsCovTabs = \Filament\Facades\Filament::getCurrentPanel()?->getId() === 'admin' && \App\Filament\Pages\HubIslands::canAccess() && \App\Filament\Pages\WarehouseCoverage::canAccess())
@if ($dsCovTabs)
    <span class="ds-nt__chips" style="margin-bottom: .75rem">
        <a href="{{ \App\Filament\Pages\WarehouseCoverage::getUrl() }}" @class(['ds-nt__chip', 'is-on' => false])>Provinces</a>
        <a href="{{ \App\Filament\Pages\HubIslands::getUrl() }}" @class(['ds-nt__chip', 'is-on' => true])>Hubs · island &amp; sea</a>
    </span>
@endif
    <p class="ds-board__muted">Only hubs reached <b>by sea</b> show in Sea shipments → trip to the port. Visayas and Mindanao start as By sea, Luzon as By truck. Change a hub if you reach it differently (for example a Luzon hub by RoRo, like Palawan or Mindoro).</p>
    <section class="ds-board__panel ds-sp__table">
        <div class="ds-sp__tr is-isl is-head"><span>Hub</span><span>Island group</span><span>How boxes get there</span><span>Usual port</span></div>
        @foreach ($hubs as $r)
            <div class="ds-sp__tr is-isl" wire:key="hi-{{ $r['h']->id }}">
                <span><b>{{ $r['h']->hub_name }}</b><small>{{ $r['h']->is_company ? 'Partner hub' : 'Main hub' }}{{ $r['set'] ? '' : ' · suggested from '.$r['suggest']['from'] }}</small></span>
                <span><select wire:change="setIsland({{ $r['h']->id }}, $event.target.value)" aria-label="Island of {{ $r['h']->hub_name }}">@foreach ($islands as $k => $l)<option value="{{ $k }}" @selected($r['island'] === $k)>{{ $l }}{{ ! $r['set'] && $r['island'] === $k ? ' (suggested)' : '' }}</option>@endforeach</select></span>
                <span>
                    @if ($r['h']->is_company)
                        @if ($canPick)
                            {{-- Part 112 (board 144): three ways --}}
                            <span style="display: flex; gap: .3rem; flex-wrap: wrap">
                                @foreach (['truck' => '🚚 By truck', 'sea' => '🚢 By sea', 'pick' => '🤝 Partner picks up'] as $wk => $wl)
                                    @php($on = $wk === 'pick' ? $r['pick'] : ($wk === 'sea' ? ($r['sea'] && ! $r['pick']) : (! $r['sea'] && ! $r['pick'])))
                                    <button type="button" wire:click="setWay({{ $r['h']->id }}, '{{ $wk }}')" @class(['ds-sp__way', 'is-sea' => $on]) style="flex: 1; white-space: nowrap">{{ $wl }}</button>
                                @endforeach
                            </span>
                            @if ($r['pick'])<small>Their truck takes the boxes at our warehouse. They ship them themselves.</small>@endif
                        @else
                            <button type="button" wire:click="toggleSea({{ $r['h']->id }})" @class(['ds-sp__way', 'is-sea' => $r['sea']])>{{ $r['sea'] ? '🚢 By sea · shows in Sea shipments' : '🚚 By truck' }}</button>
                        @endif
                    @else
                        <small>Main hub: the boxes start here</small>
                    @endif
                </span>
                <span>@if ($r['h']->is_company)<input type="text" value="{{ $r['port'] }}" placeholder="{{ $r['lastPort'] ?: 'e.g. Cebu Port' }}" wire:change="setPort({{ $r['h']->id }}, $event.target.value)" aria-label="Usual port">@endif</span>
            </div>
        @endforeach
    </section>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- resources/views/filament/trips/new-trip.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/new-trip.blade.php' <<'DISPATCH_FILE_END_6'
<x-filament-panels::page>
<div class="ds-nt">
    <div class="ds-nt__top">
        <span class="ds-te__title"><a href="{{ $listUrl }}" class="ds-te__link">‹ Delivery trips</a><h1>New trip by hand</h1><small>For a trip Plan trips does not make. Most days, ✦ Plan trips makes them for you.</small></span>
        @if ($planUrl)<a href="{{ $planUrl }}" class="ds-nt__plan">✦ Use Plan trips instead</a>@endif
    </div>
    <div class="ds-nt__grid">
        <div class="ds-nt__steps">
            @if (! $atHub)
                <section class="ds-cb__card ds-nt__card">
                    <span class="ds-nt__h"><i>1</i><b>Where does it go?</b></span>
                    <span class="ds-nt__two">
                        <button type="button" wire:click="pickGo('direct')" @class(['ds-nt__opt', 'is-on' => $go === 'direct'])><em>🏠</em><span><b>Direct to customers</b><small>Our truck delivers to each receiver{{ $hubName ? ' · from '.$hubName : '' }}</small></span></button>
                        <button type="button" wire:click="pickGo('hub')" @class(['ds-nt__opt', 'is-on' => $go === 'hub'])><em>⌂</em><span><b>To a partner hub</b><small>The hub delivers with its own trucks</small></span></button>
                    </span>
                    @if ($go === 'hub')
                        @if ($hubBoard->isNotEmpty())
                            {{-- Part 127 (board 158): the hubs of this warehouse, with the boxes waiting here --}}
                            <small class="ds-te__hint">Partner hubs of this warehouse · most boxes first · boxes waiting here, not on a trip</small>
                            <span class="ds-nt__chips">
                                @foreach ($hubBoard as $hid => $r)
                                    <button type="button" wire:click="pickHub({{ $hid }})" @class(['ds-nt__chip', 'is-on' => $hub === $hid, 'is-offday' => ! $r['boxes']]) title="Sections {{ implode(', ', $r['sections']) }}"><i style="background: {{ $color($hid) }}"></i>{{ $r['hub']->hub_name }} <small>{{ $r['boxes'] }} {{ \Illuminate\Support\Str::plural('box', $r['boxes']) }}</small></button>
                                @endforeach
                            </span>
                            @if ($otherHubs->isNotEmpty())
                                <button type="button" wire:click="toggleAllHubs" class="ds-te__link" style="font-size: .8rem">{{ $allHubs ? '▾ Hide other hubs' : '▸ Show all hubs ('.$otherHubs->count().')' }}</button>
                            @endif
                        @endif
                        @if ($hubBoard->isEmpty() || $allHubs)
                        <span class="ds-nt__chips">
                            @forelse ($hubBoard->isEmpty() ? $hubs : $otherHubs as $h)
                                <button type="button" wire:click="pickHub({{ $h->id }})" @class(['ds-nt__chip', 'is-on' => $hub === $h->id, 'is-offday' => $hubBoard->isNotEmpty()])><i style="background: {{ $color($h->id) }}"></i>{{ $h->hub_name }}</button>
                            @empty
                                <small class="ds-te__hint">No other active hub.</small>
                            @endforelse
                        </span>
                        @endif
                    @endif
                    @if ($routesOn && $go === 'direct')
                        {{-- Part 55 (board 98b): the route, under Direct --}}
                        <div class="ds-nt__route">
                            <b>└ 🛣️ Which route? <em>optional</em></b>
                            <span class="ds-nt__chips">
                                <button type="button" wire:click="pickRoute" @class(['ds-nt__chip', 'is-on' => ! $route])><i style="background: #cbd5e1"></i>No route</button>
                                @foreach ($routes as $r)
                                    <button type="button" wire:click="pickRoute({{ $r->id }})" @class(['ds-nt__chip', 'is-on' => $route === $r->id, 'is-offday' => ! $routeDay($r)])><i style="background: {{ $r->color }}"></i>{{ $r->name }} <small>{{ $routeWaiting[$r->id] ?? 0 }}</small></button>
                                @endforeach
                            </span>
                            <small class="ds-te__hint">@if ($selRoute)✓ {{ $selRoute->truck_id ? 'The default truck of '.$selRoute->name.' is picked (⭐).' : $selRoute->name.' has no default truck.' }} On the next page (Assign invoices) only the boxes of {{ $selRoute->name }} show.@else No route: every box shows on Assign invoices, as before.@endif</small>
                            @if ($selRoute && ! $routeDay($selRoute))<small class="ds-nt__offday">⚠️ Not a day of this route ({{ $routeDays($selRoute) }}); you can still make the trip.</small>@endif
                        </div>
                    @endif
                </section>
            @endif
            <section class="ds-cb__card ds-nt__card">
                <span class="ds-nt__h"><i>{{ $atHub ? 1 : 2 }}</i><b>Truck</b><small>Check its space first: a full truck is safe, an overloaded one is not</small></span>
                <span class="ds-nt__trucks">
                    @forelse ($trucks as $t)
                        <button type="button" wire:click="pickTruck({{ $t['id'] }})" @disabled($t['state'] === 'off') @class(['ds-nt__truck', 'is-on' => $truck === $t['id'], 'is-off' => $t['state'] === 'off'])>
                            <span class="ds-nt__trow"><b>{{ $t['plate'] }}</b><em class="is-{{ $t['state'] }}">{{ $t['state'] === 'busy' && $t['on'] ? 'On '.$t['on'] : $t['label'] }}</em></span>
                            <small>{{ $t['kind'] ?: 'Truck' }} · {{ $t['capacity'] }} space</small>
                            <small class="ds-nt__crew">👥 {{ $t['state'] === 'free' ? $t['sub'] : ($t['state'] === 'busy' ? 'Crew on '.$t['on'] : '—') }}</small>
                            @if ($selRoute && (int) $selRoute->truck_id === (int) $t['id'])<small class="ds-nt__def">⭐ Default truck of {{ $selRoute->name }}</small>@endif
                        </button>
                    @empty
                        <small class="ds-te__hint">No trucks in this hub yet.</small>
                    @endforelse
                </span>
                @if ($sel && $sel['state'] === 'busy')
                    <span class="ds-wc__asked">{{ $sel['plate'] }} is still on {{ $sel['on'] }}: this trip waits and starts when it closes. The crew sees it as soon as the truck is free.</span>
                @endif
                @error('truck')<small class="ds-nt__err">{{ $message }}</small>@enderror
            </section>
            <section class="ds-cb__card ds-nt__card">
                <span class="ds-nt__h"><i>{{ $atHub ? 2 : 3 }}</i><b>When</b></span>
                <span class="ds-nt__when">
                    <label><small>Leaves</small><span class="ds-nt__chips">@foreach (['today' => 'Today', 'tomorrow' => 'Tomorrow', 'date' => 'Pick a date'] as $k => $l)<button type="button" wire:click="setDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => $day === $k])>{{ $l }}</button>@endforeach</span>
                        @if ($day === 'date')<input type="date" wire:model.live="date" class="ds-te__input">@endif</label>
                    <label><small>Arrives (ETA)</small><input type="date" wire:model="eta" class="ds-te__input"></label>
                    <label><small>Trip day</small><span class="ds-nt__chips">@foreach ([1, 2, 3] as $n)<button type="button" wire:click="$set('tripDay', {{ $n }})" @class(['ds-nt__chip', 'is-on' => $tripDay === $n])>Day {{ $n }}</button>@endforeach</span></label>
                </span>
            </section>
            <section class="ds-cb__card ds-nt__card">
                <span class="ds-nt__h"><i>{{ $atHub ? 3 : 4 }}</i><b>Paperwork</b><small>optional</small></span>
                <span class="ds-nt__two">
                    <label><small>Waybill no.</small><span class="ds-nt__field"><input type="text" wire:model.live.debounce.400ms="waybill" class="ds-te__input" placeholder="WB-12345">@if ($waybillOk === true)<em class="is-ok">✓ looks right</em>@elseif ($waybillOk === false)<em class="is-bad">format: WB-12345</em>@endif</span></label>
                    <label><small>Container no.</small><input type="text" wire:model="container" class="ds-te__input" placeholder="CN-12345"></label>
                </span>
            </section>
        </div>
        <aside class="ds-cb__card ds-nt__sum">
            <b class="ds-nt__sumh">Trip summary</b>
            @foreach ([
                'Going to' => $atHub ? 'Direct to customers' : ($go === 'hub' ? '→ '.$toName : 'Direct to customers'),
                    ...(! $atHub && $go === 'hub' && $hub && $hubBoard->has($hub) ? ['Boxes waiting' => $hubBoard[$hub]['boxes'].' · in sections '.implode(', ', $hubBoard[$hub]['sections'])] : []),
            ] + ($routesOn && $go === 'direct' ? ['🛣️ Route' => $selRoute?->name ?? 'No route'] : []) + [
                'Truck' => $sel ? $sel['plate'].' · '.$sel['capacity'].' space' : 'No truck yet',
                'Crew' => $sel && $sel['state'] === 'free' ? $sel['sub'] : ($sel ? 'Crew of '.$sel['plate'] : '—'),
                'Leaves' => $fmt($date),
                'Arrives' => $fmt($eta),
                'Trip day' => 'Day '.$tripDay,
                'Made by' => '✎ By hand · '.(auth()->user()?->first_name ?? 'you'),
            ] as $k => $v)
                <span class="ds-nt__row"><span>{{ $k }}</span><b>{{ $v }}</b></span>
            @endforeach
            <span class="ds-nt__space"><small>Truck space</small><span class="ds-tl__bar"><i style="width: 0%"></i></span><small>0 of {{ $sel['capacity'] ?? 0 }} · boxes are added after Create</small></span>
            <button type="button" class="ds-nt__go" wire:click="createTrip(true)" wire:loading.attr="disabled">Create trip and add boxes</button>
            <button type="button" class="ds-nt__only" wire:click="createTrip(false)" wire:loading.attr="disabled">Create only</button>
            <a href="{{ $listUrl }}" class="ds-nt__cancel">Cancel</a>
            <small class="ds-te__hint">Saved as “✎ By hand” in Delivery trips. The trip number is given when you press Create. Delivered date fills itself when the last box is delivered.</small>
        </aside>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/filament/warehouses/coverage.blade.php
mkdir -p 'resources/views/filament/warehouses'
cat > 'resources/views/filament/warehouses/coverage.blade.php' <<'DISPATCH_FILE_END_7'
<x-filament-panels::page>
<div class="ds-fl ds-wc">
{{-- Part 127 (board 158c): Hubs · island & sea is a tab of Warehouse coverage --}}
@php($dsCovTabs = \Filament\Facades\Filament::getCurrentPanel()?->getId() === 'admin' && \App\Filament\Pages\HubIslands::canAccess() && \App\Filament\Pages\WarehouseCoverage::canAccess())
@if ($dsCovTabs)
    <span class="ds-nt__chips" style="margin-bottom: .75rem">
        <a href="{{ \App\Filament\Pages\WarehouseCoverage::getUrl() }}" @class(['ds-nt__chip', 'is-on' => true])>Provinces</a>
        <a href="{{ \App\Filament\Pages\HubIslands::getUrl() }}" @class(['ds-nt__chip', 'is-on' => false])>Hubs · island &amp; sea</a>
    </span>
@endif
    <span class="ds-te__title"><small>Settings › Warehouse coverage</small><h1>Which warehouse delivers each province</h1><small>Each province belongs to one warehouse. Boxes unloaded at the other warehouse are transferred, at most once.</small></span>
    <div class="ds-wc__grid">
        @foreach ($warehouses as $c)
            @php($w = $c['w'])
            <section class="ds-cb__card ds-wc__card" wire:key="w-{{ $w->id }}">
                <span class="ds-wc__head">
                    <span><b>{{ $w->name }}</b><small>{{ $c['default'] ? 'Main · gets every province not listed elsewhere' : $c['provinces']->count().' '.Str::plural('province', $c['provinces']->count()).($w->city ? ' · '.$w->city : '') }}</small></span>
                    @if ($c['default'])<span class="ds-cb__pill is-info">Default</span>
                    @else<span class="ds-cb__pill is-warn">{{ $c['provinces']->count() }} {{ Str::plural('province', $c['provinces']->count()) }}</span>@endif
                </span>
                <span class="ds-wc__chips">
                    @foreach ($c['provinces'] as $p)
                        <span @class(['ds-wc__chip', 'is-own' => ! $c['default']])>{{ $p->province }}@if ($c['edit'])<button type="button" wire:click="remove({{ $p->id }})" wire:confirm="Remove {{ $p->province }} from {{ $w->name }}?" aria-label="Remove {{ $p->province }}">✕</button>@endif</span>
                    @endforeach
                    @foreach ($c['rest'] as $p)<span class="ds-wc__chip">{{ $p }}</span>@endforeach
                    @if ($c['restMore'])<span class="ds-wc__chip">+ {{ $c['restMore'] }} more</span>@endif
                    @if (! $c['default'] && $c['provinces']->isEmpty())<small class="ds-te__hint">No provinces yet: add the ones this warehouse delivers.</small>@endif
                </span>
                @if ($c['edit'])
                    <span class="ds-wc__add">
                        @foreach ($c['suggest'] as $s)<button type="button" class="ds-wc__plus" wire:click="addProvince({{ $w->id }}, @js($s))">+ {{ $s }}</button>@endforeach
                        <form wire:submit="addProvince({{ $w->id }})" class="ds-wc__form"><input type="text" list="provinces" wire:model="newProvince.{{ $w->id }}" class="ds-te__input" placeholder="Add a province…"><button type="submit" class="ds-te__btn">Add</button></form>
                    </span>
                @endif
                <span class="ds-wc__towns">
                    <b>Town exceptions</b>
                    @forelse ($c['towns'] as $t)
                        <span><span>{{ $t->city }}, {{ $t->province }}</span><span class="ds-te__hint">→ {{ $w->name }}@if ($c['edit']) <button type="button" class="ds-te__link is-bad" wire:click="remove({{ $t->id }})">✕</button>@endif</span></span>
                    @empty
                        <span class="ds-te__hint">None yet</span>
                    @endforelse
                    @if ($c['edit'])<form wire:submit="addTown({{ $w->id }})" class="ds-wc__form"><input type="text" wire:model="newTown.{{ $w->id }}" class="ds-te__input" placeholder="Town, Province → {{ $w->name }}"><button type="submit" class="ds-te__btn">Add</button></form>@endif
                </span>
                @if ($admin && ! $c['default'])<button type="button" class="ds-te__link" wire:click="makeDefault({{ $w->id }})" wire:confirm="Make {{ $w->name }} the default warehouse (gets every province not listed elsewhere)?">Make this the default warehouse</button>@endif
            </section>
        @endforeach
        <div class="ds-wc__side">
            @if ($conflict)
                <section class="ds-wc__conflict">
                    <b>{{ $conflict['province'] }} belongs to {{ \App\Support\Warehouses\Coverage::name($conflict['owner']) }}</b>
                    <span>A province has one warehouse only. {{ $admin ? 'Move '.$conflict['province'].' to '.\App\Support\Warehouses\Coverage::name($conflict['warehouse']).'?' : 'Ask the admin to move '.$conflict['province'].' to '.\App\Support\Warehouses\Coverage::name($conflict['warehouse']).'?' }}</span>
                    <span class="ds-wc__btns"><button type="button" class="ds-te__btn is-main" wire:click="resolveConflict">{{ $admin ? 'Move it' : 'Ask to move' }}</button><button type="button" class="ds-te__btn ds-wc__ghost" wire:click="cancelConflict">Cancel</button></span>
                </section>
            @endif
            @foreach ($myRequests as $p)<span class="ds-wc__asked">⏳ Asked the admin to move {{ $p }}. Until then the other warehouse keeps it.</span>@endforeach
            @if ($admin && $requests->isNotEmpty())
                <section class="ds-cb__card ds-wc__card">
                    <b class="ds-ad__h">Requests</b>
                    @foreach ($requests as $r)
                        <span class="ds-wc__req"><span><b>{{ $r->warehouse?->name }}</b> asks for <b>{{ $r->province }}</b><small>now {{ $r->fromWarehouse?->name }} · {{ $r->user?->first_name }} · {{ $r->created_at->format('M j') }}</small></span>
                            <span class="ds-wc__btns"><button type="button" class="ds-te__btn is-main ds-ad__sm" wire:click="decide({{ $r->id }}, true)">Move it</button><button type="button" class="ds-te__btn ds-ad__sm" wire:click="decide({{ $r->id }}, false)">Refuse</button></span></span>
                    @endforeach
                </section>
            @endif
            <section class="ds-cb__card ds-wc__card">
                <b class="ds-ad__h">Check</b>
                <span class="ds-wc__ok">✓ No province in two warehouses</span>
                <span class="ds-wc__ok">✓ Every province has a home ({{ \App\Support\Warehouses\Coverage::name(\App\Support\Warehouses\Coverage::defaultId()) ?: 'the default warehouse' }} takes the rest)</span>
                <span class="ds-wc__info">{{ $active ? 'In use: unloading, transfers and Plan trips follow this list.' : 'Not in use yet: add a province to a warehouse to start.' }} Partner hubs (Cebu, Davao…) still get their boxes by sea as today.</span>
            </section>
            <section class="ds-cb__card ds-wc__card">
                <b class="ds-ad__h">Changes</b>
                @forelse ($log as $l)<small class="ds-te__hint">{{ \Illuminate\Support\Carbon::parse($l->created_at)->format('M j') }} · {{ $users[$l->user_id] ?? 'System' }} · {{ $l->text }}</small>
                @empty<small class="ds-te__hint">No changes yet.</small>@endforelse
            </section>
        </div>
    </div>
    <datalist id="provinces">@foreach ($known as $k)<option value="{{ $k }}">@endforeach</datalist>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- tests/Feature/HubBoxesPart127Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/HubBoxesPart127Test.php' <<'DISPATCH_FILE_END_8'
<?php

use App\Filament\Pages\WarehouseSections;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Boxes\Sections;
use App\Support\Hubs\HubBoxes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 127 (boards 158, 158b, 158c): hubs of a warehouse (a section goes to them) and the boxes waiting there. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->hub = Logistichub::whereKey(User::where('email', 'company@example.com')->value('logistichub_id'))->firstOrFail();
    $this->sec = WhSection::create(['warehouse_id' => $this->u->warehouse_id, 'code' => 'PH1', 'name' => 'To the partner', 'kind' => 'area', 'logistichub_id' => $this->hub->id, 'provinces' => ['Zzz']]);
    Sections::forget();
    $this->box = Invoice::whereDoesntHave('tripInvoices')->whereDoesntHave('whTripInvoices')->firstOrFail();
    $this->box->forceFill(['warehouse_id' => $this->u->warehouse_id, 'wh_section_id' => $this->sec->id, 'is_verified' => true, 'is_delivered' => false])->saveQuietly();
});

it('counts the boxes waiting for each hub of the warehouse', function () {
    $board = HubBoxes::forWarehouse($this->u->warehouse_id);
    expect($board->keys()->all())->toBe([$this->hub->id])
        ->and($board[$this->hub->id]['boxes'])->toBe(1)
        ->and($board[$this->hub->id]['sections'])->toBe(['PH1'])
        ->and(HubBoxes::withoutSection()->pluck('id'))->not->toContain($this->hub->id);
});

it('shows them in Create trip › To a partner hub', function () {
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->actingAs($this->u);
    Livewire::test(\App\Filament\Warehouse\Resources\Deliverylogs\Pages\CreateDeliverylog::class)
        ->call('pickGo', 'hub')->assertSet('hub', $this->hub->id)
        ->assertSee('Partner hubs of this warehouse')->assertSee('1 box')->assertSee('Boxes waiting');
});

it('Warehouse sections: + Add section makes a row going to the hub', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $other = Logistichub::where('id', '!=', $this->hub->id)->whereNotIn('id', WhSection::whereNotNull('logistichub_id')->pluck('logistichub_id'))->first()
        ?? Logistichub::create(['hub_name' => 'Zeta Hub', 'is_active' => true]);
    $other->forceFill(['is_active' => true])->save();
    $p = Livewire::test(WarehouseSections::class)->assertSee('Hubs with no section yet')->call('addHubSection', $other->id);
    expect(collect($p->get('rows'))->last()['to'])->toBe('hub:'.$other->id);
});
DISPATCH_FILE_END_8

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="HubBoxesPart127Test|TripFormsTest|SeaShipmentsTest|WarehouseSectionsTest|WarehouseCoverageTest|SectionsHistoryPhotosPart59Test|RoutesPart55Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
