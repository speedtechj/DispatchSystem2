#!/usr/bin/env bash
#
# Dispatch System — Part 143+144c: Sort to trips, nothing ticked, only transfers still loading
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part144c-sort-open-transfers.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

# ---------------------------------------------------------------- app/Filament/Scan/Pages/SortTrips.php
mkdir -p 'app/Filament/Scan/Pages'
cat > 'app/Filament/Scan/Pages/SortTrips.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Scan\Pages;

use App\Models\BoxPhoto;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\PhotoSetting;
use App\Support\ScanModes;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
use App\Support\Warehouses\Sorter;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;

/**
 * Scan app › 🛣️ Sort to trips (Part 57, board 99): pick the trips you are filling (one or more, at once),
 * then take any box off the top of the pile and scan it. The box goes on the trip of its route
 * (➜ MM-Central), or NOT ALLOWED (red, sound, vibrate) and goes back. Done sorting: the load order.
 */
class SortTrips extends Page
{
    protected string $view = 'filament.scan.sort';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'sort';

    protected static ?string $title = 'Sort to trips';

    #[Locked]
    public string $screen = 'pick';

    /** @var list<int> trips being filled, in the order picked */
    #[Locked]
    public array $picked = [];

    /** @var list<int> ticked on the pick screen */
    public array $tick = [];

    #[Locked]
    public ?array $res = null;

    /** Part 68: Direct (routes), Hub (to a hub or partner hub) or Warehouse (to another warehouse) */
    #[Locked]
    public string $kind = 'direct';

    #[Locked]
    public int $n = 0;

    /** Part 105 (board 140): how the sorted box looks, as on Load truck */
    public ?string $condition = null;

    public ?string $note = null;

    /** The sorted box that still needs a photo (Damaged / Wet / Open) */
    #[Locked]
    public ?int $needPhoto = null;

    #[Locked]
    public int $photoNag = 0;

    public static function canAccess(): bool
    {
        return Sorter::allowed(Auth::user());
    }

    public function getHeading(): string
    {
        return '';
    }

    public function mount(): void
    {
        $u = Auth::user();
        $this->kind = Sorter::lastKind($u);
        if (Sorter::openTrips($u, $this->kind)->isEmpty()) { // start on a kind that has trips
            $this->kind = collect(array_keys(Sorter::KINDS))->first(fn ($k) => Sorter::openTrips($u, $k)->isNotEmpty()) ?? 'direct';
        }
        $this->load();
    }

    /** The trips picked for this kind today (none ticked until the loader picks). */
    protected function load(): void
    {
        $this->picked = Sorter::selection(Auth::user(), $this->kind);
        $open = Sorter::openTrips(Auth::user(), $this->kind)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $this->picked = array_values(array_filter($this->picked, fn ($i) => in_array($i, $open, true)));
        $this->tick = $this->picked; // Part 143: nothing ticked by itself; the loader picks the trips (was: the first 3)
        $this->screen = $this->picked ? 'scan' : 'pick';
    }

    public function setKind(string $kind): void
    {
        if (! isset(Sorter::KINDS[$kind]) || $kind === $this->kind) {
            return;
        }
        $this->kind = $kind;
        Sorter::rememberKind(Auth::user(), $kind);
        $this->res = null;
        $this->load();
        $this->screen = 'pick';
        $this->tick = $this->picked; // Part 143
    }

    public function toggle(int $id): void
    {
        $this->tick = in_array($id, $this->tick, true) ? array_values(array_diff($this->tick, [$id])) : [...$this->tick, $id];
    }

    public function start(): void
    {
        $this->picked = Sorter::select(Auth::user(), $this->tick, $this->kind);
        Sorter::rememberKind(Auth::user(), $this->kind);
        if ($this->picked) {
            $this->screen = 'scan';
            $this->res = null;
        }
    }

    public function back(): void
    {
        $this->resetPhoto();
        $this->screen = 'pick';
        $this->tick = $this->picked;
        $this->res = null;
    }

    public function sortScan(string $code): void
    {
        if (! $this->picked || ($this->res && in_array($this->res['kind'], Sorter::BAD, true))) {
            return; // NOT ALLOWED: the picker must tap OK first
        }
        if ($this->photoMissing()) { // Part 105: Damaged / Wet / Open needs its photo first
            $this->photoNag++;
            $this->dispatch('ds-sort-result', kind: 'bad');

            return;
        }
        $this->resetPhoto();
        $this->res = Sorter::scan(Auth::user(), $this->picked, $code, $this->kind);
        $this->n++;
        $bad = in_array($this->res['kind'], Sorter::BAD, true);
        $this->dispatch('ds-sort-result', kind: $bad ? 'bad' : ($this->res['kind'] === 'ok' ? 'ok' : 'warn'));
        // Part 62: say the route ("M M South, set complete") or "Not allowed. Put it back."
        $ok = $this->res['kind'] === 'ok';
        $text = \App\Support\Voice\Voice::phrase(Auth::user(), 'sort', $ok ? 'success' : ($bad ? 'danger' : 'warning'), [
            'route' => $this->res['rname'] ?? ltrim((string) $this->res['big'], '➜ '), 'set' => $this->res['set'] ?? null,
            'not_allowed' => $bad, 'message' => $this->res['kind'] === 'dup' ? 'already' : (string) ($this->res['sub'] ?? ''),
        ]);
        if ($text) {
            $this->dispatch('ds-voice', text: $text);
        }
        $this->dispatch('ds-scanner', paused: $bad);
        $this->allowPhotos();
    }

    public function ok(): void
    {
        if ($this->photoMissing()) {
            $this->photoNag++;
            $this->dispatch('ds-sort-result', kind: 'bad');

            return;
        }
        $this->resetPhoto();
        $this->res = null;
        $this->dispatch('ds-scanner', paused: false);
    }

    public function undo(): void
    {
        $this->resetPhoto();
        $code = Sorter::undo(Auth::user());
        $this->res = $code ? ['kind' => 'undo', 'code' => $code, 'big' => '↶ Taken back', 'sub' => $code.' is off the trip again. Put it back where it was.', 'combo' => null, 'btn' => 'OK, scan next', 'dock' => null, 'color' => null, 'trip' => null]
            : ['kind' => 'undo', 'code' => '', 'big' => 'Nothing to take back', 'sub' => 'No box was put on a trip by you in the last hours.', 'combo' => null, 'btn' => 'OK', 'dock' => null, 'color' => null, 'trip' => null];
        $this->dispatch('ds-scanner', paused: false);
    }

    public function done(): void
    {
        $this->resetPhoto();
        $this->screen = 'done';
        $this->res = null;
        // Part 63: warn by voice when a customer's boxes are not all on the trip
        $n = $this->kind === 'wh' ? 0 : Sorter::incompleteSets($this->picked)->count();
        $v = \App\Support\Voice\Voice::forUser(Auth::user());
        if ($n && \App\Support\Voice\Voice::speaks($v, 'sort', true)) {
            $this->dispatch('ds-voice', text: $v['lang'] === 'tl' ? $n.' set ang kulang' : $n.' '.str('set')->plural($n).' not complete');
        }
    }

    // ------------------------------------------------------------------ Part 105: Good / Damaged + Take photo (as on Load truck)

    public function photoStep(): string
    {
        return $this->kind === 'wh' ? 'wh_load' : 'load';
    }

    public function photosOn(): bool
    {
        return PhotoSetting::current()->allows($this->photoStep());
    }

    /** The box on the sheet, when it was sorted onto a trip. */
    public function sortedBox(): ?int
    {
        return $this->res && $this->res['kind'] === 'ok' && ! empty($this->res['invoice']) ? (int) $this->res['invoice'] : null;
    }

    public function setCondition(?string $condition): void
    {
        if (! $this->sortedBox() || ! $this->photosOn()) {
            return;
        }
        $this->condition = array_key_exists((string) $condition, BoxPhoto::CONDITIONS) ? $condition : null;
        $bad = in_array($this->condition, ['damaged', 'wet', 'open'], true);
        $this->needPhoto = $bad && ! $this->hasPhoto($this->sortedBox()) ? $this->sortedBox() : null;
        $this->dispatch('ds-scanner', paused: $bad); // hold the scan while the photo is taken; OK lets it go
    }

    public function photoMissing(): bool
    {
        if (! $this->needPhoto) {
            return false;
        }
        if ($this->hasPhoto($this->needPhoto)) {
            $this->needPhoto = null;

            return false;
        }

        return true;
    }

    /** The phone queued a photo of this box (it uploads in the back). */
    public function photoQueued(int $invoiceId): void
    {
        if ($this->needPhoto === $invoiceId) {
            $this->needPhoto = null;
        }
    }

    protected function hasPhoto(int $invoiceId): bool
    {
        return BoxPhoto::where('invoice_id', $invoiceId)->where('step', $this->photoStep())->where('created_at', '>=', now()->subHours(2))->exists();
    }

    protected function resetPhoto(): void
    {
        $this->condition = null;
        $this->note = null;
        $this->needPhoto = null;
    }

    /** Let the phone send photos of the sorted box in the back (ScanPhotoController), like the Scan app. */
    protected function allowPhotos(): void
    {
        $inv = $this->sortedBox();
        if (! $inv || ! $this->photosOn()) {
            return;
        }
        $u = Auth::user();
        $context = ($this->kind === 'wh' ? ['whdeliverylog_id' => $this->res['wh'] ?? null] : ['deliverylog_id' => $this->res['trip'] ?? null])
            + ['warehouse_id' => $u?->warehouse_id, 'logistichub_id' => $u?->logistichub_id];
        $ok = collect(session('scan-app.photo-ok', []))->filter(fn ($v) => ($v['at'] ?? 0) > now()->subHours(2)->timestamp)->take(-40)->all();
        $ok[$inv] = ['mode' => 'sort', 'step' => $this->photoStep(), 'context' => $context, 'at' => now()->timestamp];
        session(['scan-app.photo-ok' => $ok]);
    }

    protected function getViewData(): array
    {
        $u = Auth::user();
        $open = Sorter::openTrips($u, $this->kind);
        $info = $open->mapWithKeys(fn ($t) => [(int) $t->id => Sorter::info($t)]);
        $direct = $this->kind === 'direct';
        $waiting = $direct ? Routes::waiting((int) $u->warehouse_id, $u->logistichub_id ? (int) $u->logistichub_id : null) : [];

        return [
            'open' => $info->values(), 'info' => $info,
            'mine' => collect($this->picked)->map(fn ($id) => $info[$id] ?? null)->filter()->values(),
            'waiting' => $waiting,
            'suggest' => $direct && $this->screen === 'pick' ? SortAi::tripsToOpen($u, $info->values()->all(), $waiting) : null,
            'stops' => $this->screen === 'done' ? $open->whereIn('id', $this->picked)->sortBy(fn ($t) => array_search((int) $t->id, $this->picked, true))
                ->map(fn ($t) => ['info' => $info[(int) $t->id], 'stops' => $t instanceof Deliverylog ? Sorter::loadOrder($t) : []])->values() : collect(),
            'sets' => $this->screen === 'done' && $this->kind !== 'wh' ? Sorter::incompleteSets($this->picked) : collect(),
            'kinds' => collect(Sorter::KINDS)->map(fn ($label, $k) => ['key' => $k, 'label' => $label, 'n' => Sorter::openTrips($u, $k)->count()])->values(),
            'kindLabel' => Sorter::KINDS[$this->kind],
            'homeUrl' => ScanApp::getUrl(),
            'bad' => $this->res && in_array($this->res['kind'], Sorter::BAD, true),
            'scanner' => ScanModes::scanner('sortScan', 1500),
            'photoBox' => ($pb = $this->sortedBox()) && $this->photosOn() ? Invoice::find($pb) : null,
            'shots' => $pb && $this->photosOn() ? BoxPhoto::where('invoice_id', $pb)->where('step', $this->photoStep())->where('created_at', '>=', now()->subHours(2))->orderBy('id')->get() : collect(),
            'conditions' => BoxPhoto::CONDITIONS,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Warehouses/Sorter.php
mkdir -p 'app/Support/Warehouses'
cat > 'app/Support/Warehouses/Sorter.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Warehouses;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Hubs\HubAreas;
use App\Models\Warehouses\SortScan;
use App\Services\TripAssignment;
use App\Support\BoxSizes;
use App\Support\Trips\CityTrips;
use App\Support\TruckSpace;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Scan app › Sort to trips (Part 57, board 99). The picker opens today's route trips at once, takes any box off
 * the top of the pile and scans it: the box goes on the trip of its route (➜ MM-Central), or it is
 * NOT ALLOWED (another route, no route, another trip…) and goes back. Routes and rules decide; never the AI.
 */
class Sorter
{
    public const BAD = ['wrong_route', 'no_route', 'other_trip', 'delivered', 'unknown', 'not_here', 'not_unloaded', 'locked', 'hold', 'wrong_kind'];

    /** Part 68: what the picker fills. Direct = Cavite's own route trips; Hub = trips to a hub or partner hub; Warehouse = trips to another warehouse. */
    public const KINDS = ['direct' => 'Direct', 'hub' => 'Hub', 'wh' => 'Warehouse'];

    public const WH_COLOR = '#0f9fb5';

    protected static ?bool $kindCol = null;

    public static function kind(?string $k): string
    {
        return isset(static::KINDS[$k]) ? $k : 'direct';
    }

    public static function ready(): bool
    {
        return Schema::hasTable('sort_scans') && Routes::ready() && Routes::tripColumn();
    }

    /** May this person sort? A warehouse person whose warehouse has routes. */
    public static function allowed(?User $u): bool
    {
        if (! $u || ! static::ready() || ! $u->warehouse_id || ! $u->logistichub_id) {
            return false;
        }

        // Part 68: also without routes, when a trip to a hub or to another warehouse is open
        return Routes::has((int) $u->warehouse_id) || static::openTrips($u, 'hub')->isNotEmpty() || static::openTrips($u, 'wh')->isNotEmpty();
    }

    /** Open route trips of the person's warehouse: direct, with a route, not locked, not on the road. */
    public static function openTrips(User $u, string $kind = 'direct'): Collection
    {
        $kind = static::kind($kind);
        if ($kind === 'hub') {
            // trips of this hub that another hub (own or partner) delivers
            return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereNotNull('assigned_to')->whereColumn('assigned_to', '!=', 'logistichub_id')
                ->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
                ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
                ->orderBy('departure_date')->orderBy('id')->get();
        }
        if ($kind === 'wh') {
            // Part 144: only transfers still being loaded here: not after Truck left, not once the other warehouse receives
            return Whdeliverylog::with('truck', 'warehouse:id,name')->where('user_whid', $u->warehouse_id)->where('is_active', true)
                ->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
                ->when(Schema::hasColumn('whdeliverylogs', 'left_at'), fn ($q) => $q->whereNull('left_at'))
                ->whereDoesntHave('whtripinvoices', fn ($q) => $q->where('is_unloaded', true))
                ->orderBy('departure_date')->orderBy('id')->get();
        }
        // Part 58d: only trips whose route belongs to the user's own warehouse, so two warehouses on one hub never mix
        $routeIds = \App\Models\Warehouses\WarehouseRoute::where('warehouse_id', (int) $u->warehouse_id)->pluck('id');

        return Deliverylog::with('truck')->where('logistichub_id', $u->logistichub_id)->whereColumn('assigned_to', 'logistichub_id')
            ->whereIn('route_id', $routeIds)->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('taken_at'))
            ->orderBy('departure_date')->orderBy('id')->get();
    }

    /** All open trips of every kind (the number on the Scan app card). */
    public static function openCount(User $u): int
    {
        return collect(array_keys(static::KINDS))->sum(fn ($k) => static::openTrips($u, $k)->count());
    }

    /** What the picker sees of a trip. */
    public static function info(Deliverylog|Whdeliverylog $t): array
    {
        if ($t instanceof Whdeliverylog) {
            return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => null, 'name' => 'To '.($t->warehouse?->name ?? 'warehouse'), 'color' => static::WH_COLOR,
                'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => static::spaceOn($t), 'kind' => 'wh', 'to' => (int) $t->warehouse_id,
                'boxes' => Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', false)->count(), 'date' => $t->departure_date ? \Illuminate\Support\Carbon::parse($t->departure_date)->format('D, M j') : null];
        }
        if ($t->assigned_to && (int) $t->assigned_to !== (int) $t->logistichub_id) {
            $hub = (int) $t->assigned_to;

            return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => null, 'name' => HubAreas::name($hub), 'color' => HubAreas::color($hub),
                'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => static::spaceOn($t), 'kind' => 'hub', 'to' => $hub,
                'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(), 'date' => $t->departure_date?->format('D, M j')];
        }
        $r = Routes::ofTrip($t);
        $space = static::spaceOn($t);

        return ['id' => (int) $t->id, 'number' => (string) $t->trip_number, 'route' => $r?->id, 'name' => $r?->name ?? 'Route', 'color' => $r?->color ?? '#64748b',
            'plate' => $t->truck?->plate_no, 'cap' => static::cap($t), 'space' => $space, 'kind' => 'direct', 'to' => $r?->id, 'boxes' => Tripinvoice::where('deliverylog_id', $t->id)->count(),
            'date' => $t->departure_date?->format('D, M j')];
    }

    public static function cap(Deliverylog|Whdeliverylog $t): int
    {
        return $t->truck ? TruckSpace::usable($t->truck, CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY;
    }

    /** Space taken on a trip (box sizes when they are on, else 1 a box). */
    public static function spaceOn(Deliverylog|Whdeliverylog $t): float
    {
        if ($t instanceof Whdeliverylog) {
            return (float) DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')->where('whtripinvoices.whdeliverylog_id', $t->id)
                ->where('whtripinvoices.is_unloaded', false)->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
        }
        return (float) DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->pluck('invoices.boxtype')->sum(fn ($b) => BoxSizes::spaceOf($b));
    }

    /** The trips this person is filling now (kept for the day). */
    public static function selection(User $u, string $kind = 'direct'): array
    {
        return array_values(array_map('intval', (array) Cache::get(static::selKey($u, $kind), [])));
    }

    public static function select(User $u, array $ids, string $kind = 'direct'): array
    {
        $ok = static::openTrips($u, $kind)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $ids = array_values(array_unique(array_filter(array_map('intval', $ids), fn ($i) => in_array($i, $ok, true))));
        Cache::put(static::selKey($u, $kind), $ids, now()->endOfDay());

        return $ids;
    }

    /** Direct keeps its old key, so a picker sorting during the update keeps the trips. */
    protected static function selKey(User $u, string $kind): string
    {
        $kind = static::kind($kind);

        return 'sort.open.'.$u->id.($kind === 'direct' ? '' : '.'.$kind);
    }

    /** The kind the picker used last today (Direct when none). */
    public static function lastKind(User $u): string
    {
        return static::kind(Cache::get('sort.kind.'.$u->id));
    }

    public static function rememberKind(User $u, string $kind): void
    {
        Cache::put('sort.kind.'.$u->id, static::kind($kind), now()->endOfDay());
    }

    /** @deprecated Part 58c: no docks any more. Kept so old callers still work. */
    public static function dock(array $ids, int $tripId): int
    {
        $at = array_search($tripId, $ids, true);

        return $at === false ? 0 : $at + 1;
    }

    /**
     * Scan one box.
     *
     * @return array{kind: string, code: string, big: string, sub: string, combo: ?string, btn: string, dock: ?int, color: ?string, trip: ?int}
     */
    public static function scan(User $u, array $ids, string $code, string $kind = 'direct'): array
    {
        // Part 60: this scan writes its own Box history event; the model hooks stay quiet meanwhile
        \App\Support\Boxes\BoxEvents::$quiet = true;
        try {
            return static::scanBox($u, $ids, $code, static::kind($kind));
        } finally {
            \App\Support\Boxes\BoxEvents::$quiet = false;
        }
    }

    protected static function scanBox(User $u, array $ids, string $code, string $kind = 'direct'): array
    {
        $code = Str::upper(trim($code));
        $out = fn (string $kind, string $big, string $sub, array $more = []) => static::record($u, $code, $kind, $more + ['big' => $big, 'sub' => $sub]) + ['kind' => $kind, 'code' => $code, 'big' => $big, 'sub' => $sub,
            'combo' => $more['combo'] ?? null, 'btn' => $more['btn'] ?? 'OK, scan next', 'dock' => $more['dock'] ?? null, 'color' => $more['color'] ?? null, 'trip' => $more['trip'] ?? null, 'set' => $more['set'] ?? null, 'rname' => $more['rname'] ?? null,
            'invoice' => $more['invoice'] ?? null, 'wh' => $more['wh'] ?? null, // Part 105: the box, for its photo
            'over' => $more['over'] ?? null]; // Part 113: over the truck space (a warning, not a stop)
        if ($code === '') {
            return $out('unknown', 'Box not found', 'Scan the box sticker or type its number.', ['btn' => 'OK']);
        }
        $boxes = Invoice::with('whSection')->where('invoice', $code)->latest('id')->get();
        $box = $boxes->first(fn ($b) => ! $b->is_delivered && (int) $b->warehouse_id === (int) $u->warehouse_id) ?? $boxes->first(fn ($b) => ! $b->is_delivered) ?? $boxes->first();
        if (! $box) {
            return $out('unknown', 'Box not found', 'No box '.$code.'. Check the number on the sticker, or type it.', ['btn' => 'OK']);
        }
        $where = trim(Str::title((string) $box->receiver_city).', '.Str::title((string) $box->receiver_province), ', ');
        $tag = $box->invoice.' · '.Str::limit((string) $box->receiver_name, 22).' · '.$where;
        $more = ['invoice' => $box->id, 'province' => $box->receiver_province, 'city' => $box->receiver_city, 'kind' => $kind];
        $back = $box->whSection ? 'Section '.$box->whSection->code.' · '.$box->whSection->name : 'its place in the warehouse';
        if ($box->is_delivered) {
            return $out('delivered', 'Delivered already', $tag.'. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        // Part 121: the customer picks it up here: it goes on no trip
        if ($pk = \App\Support\Pickups\CustomerPickups::waitingOf($box)) {
            return $out('hold', 'FOR CUSTOMER PICKUP', $tag.'. '.\App\Support\Pickups\CustomerPickups::line($pk).'. Keep it here, the customer is coming.', $more + ['btn' => 'OK, I\'ll keep it aside']);
        }
        // Part 65: a box on hold goes on no trip
        if ($hold = \App\Support\Boxes\Holds::of($box)) {
            return $out('hold', 'ON HOLD', $tag.'. '.\App\Support\Boxes\Holds::line($hold).'. Put it in section H.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $on = Tripinvoice::with('deliverylog')->where('invoice_id', $box->id)->whereHas('deliverylog')->latest('id')->first();
        // Part 68: a box already on a warehouse trip (not unloaded yet)
        $onWh = Whtripinvoice::with('whdeliverylog')->where('invoice_id', $box->id)->whereHas('whdeliverylog')->where('is_unloaded', false)->latest('id')->first();
        if ($kind === 'wh' && $onWh && in_array((int) $onWh->whdeliverylog_id, $ids, true)) {
            return $out('dup', '↺ Already scanned', 'It is on '.static::info($onWh->whdeliverylog)['name'].' already. Nothing changed.', $more + ['wh' => (int) $onWh->whdeliverylog_id]);
        }
        if ($onWh) {
            return $out('other_trip', 'On another trip', $tag.' is on warehouse trip '.$onWh->whdeliverylog?->trip_number.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if ($kind !== 'wh' && $on && in_array((int) $on->deliverylog_id, $ids, true)) {
            $info = static::info($on->deliverylog);

            return $out('dup', '↺ Already scanned', 'It is on '.$info['name'].' already. Nothing changed.', $more + ['trip' => (int) $on->deliverylog_id]);
        }
        if ($on) {
            return $out('other_trip', 'On another trip', $tag.' is on trip '.$on->deliverylog?->trip_number.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if ((int) $box->warehouse_id !== (int) $u->warehouse_id) {
            return $out('not_here', 'Not in this warehouse', $tag.' belongs to another warehouse. Give it to the office.', $more + ['btn' => 'OK, I\'ll give it to the office']);
        }
        if (! $box->is_verified) {
            return $out('not_unloaded', 'Not unloaded yet', $tag.' was not scanned at Unload container. Unload it first.', $more + ['btn' => 'OK']);
        }
        if ($kind !== 'direct') {
            return static::scanTo($u, $ids, $box, $kind, $out, $more, $tag, $where, $back);
        }
        $rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city);
        if (! $rid && ($other = static::goesBy($u, $box, 'direct'))) {
            return $out('wrong_kind', 'Not Direct · goes by '.$other, $tag.' goes by '.$other.'. Put it back: '.$back.'. Sort it when '.Str::before($other, ' ·').' is chosen.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        if (! $rid) {
            return $out('no_route', 'No route for '.(Str::title((string) $box->receiver_city) ?: 'this city'), $tag.' is on no route. Put it aside; the office is told.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $trips = Deliverylog::with('truck')->whereIn('id', $ids)->get()->sortBy(fn ($t) => array_search((int) $t->id, $ids, true))->values();
        $mine = $trips->where('route_id', $rid);
        $route = Routes::find((int) $u->warehouse_id, $rid);
        if ($mine->isEmpty()) {
            $open = $trips->map(fn ($t) => Routes::ofTrip($t)?->name)->filter()->unique()->join(', ') ?: 'none';

            return $out('wrong_route', 'Not for these trips', $where.' is on route '.($route?->name ?? '?').'. The open trips are '.$open.'. Put it back: '.$back.'.', $more + ['route' => $rid, 'btn' => 'OK, I\'ll put it back']);
        }
        $size = BoxSizes::spaceOf($box->boxtype);
        // Part 113 (board 145): no stop when the trucks are full: the box goes on the trip with the most room, with a warning
        [$trip, $over] = static::pickTrip($mine, $size);
        if ($trip->is_lock) {
            return $out('locked', 'Trip locked', 'Trip '.$trip->trip_number.' is locked. Ask the office.', $more + ['btn' => 'OK']);
        }
        app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        $over && static::tellOver($trip, $u, $route?->name ?? $trip->trip_number);

        return $out('ok', '➜ '.($route?->name ?? $trip->trip_number), $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').'. Take it to the truck.',
            $more + ['over' => $over ? ['space' => static::spaceOn($trip), 'cap' => static::cap($trip)] : null, 'route' => $rid, 'trip' => (int) $trip->id, 'dock' => null, 'color' => $route?->color, 'combo' => static::comboText($box, $trip), 'set' => static::setInfo($box, $trip), 'rname' => $route?->name]);
    }

    /**
     * Part 68: Hub and Warehouse. The box goes to the open trip of its hub (Hub areas) or of the warehouse its
     * section goes to (the box's assigned warehouse, as in Warehouse load). Anything else is NOT ALLOWED.
     */
    protected static function scanTo(User $u, array $ids, Invoice $box, string $kind, \Closure $out, array $more, string $tag, string $where, string $back): array
    {
        $to = $kind === 'hub' ? HubAreas::hubOf($box) : ($box->whSection?->to_warehouse_id ? (int) $box->whSection->to_warehouse_id : null);
        $label = static::KINDS[$kind];
        if (! $to) {
            $other = static::goesBy($u, $box, $kind);
            if ($other) {
                return $out('wrong_kind', 'Not '.$label.' · goes by '.$other, $tag.' goes by '.$other.'. Put it back: '.$back.'. Sort it when '.Str::before($other, ' ·').' is chosen.', $more + ['btn' => 'OK, I\'ll put it back']);
            }
            $why = $kind === 'hub' ? 'No hub covers '.($where ?: 'this place').' (Hub areas).' : 'Its section goes to no other warehouse.';

            return $out('no_route', $kind === 'hub' ? 'No hub for '.(Str::title((string) $box->receiver_city) ?: 'this city') : 'Not for another warehouse', $tag.'. '.$why.' Put it aside; the office is told.', $more + ['btn' => 'OK, I\'ll put it aside']);
        }
        $trips = ($kind === 'wh' ? Whdeliverylog::with('truck', 'warehouse:id,name') : Deliverylog::with('truck'))->whereIn('id', $ids)->get()
            ->sortBy(fn ($t) => array_search((int) $t->id, $ids, true))->values();
        $mine = $trips->filter(fn ($t) => (int) ($kind === 'wh' ? $t->warehouse_id : $t->assigned_to) === $to)->values();
        $name = $kind === 'wh' ? 'To '.(\App\Models\Warehouse::whereKey($to)->value('name') ?? 'warehouse') : HubAreas::name($to);
        if ($mine->isEmpty()) {
            $open = $trips->map(fn ($t) => static::info($t)['name'])->unique()->join(', ') ?: 'none';

            return $out('wrong_route', 'Not for these trips', $where.' goes to '.$name.'. The open trips are '.$open.'. Put it back: '.$back.'.', $more + ['btn' => 'OK, I\'ll put it back']);
        }
        $size = BoxSizes::spaceOf($box->boxtype);
        [$trip, $over] = static::pickTrip($mine, $size); // Part 113: no stop when full
        if ($kind === 'wh') {
            app(TripAssignment::class)->addToWarehouseTrip($trip, [$box]);
            static::loadedBySort($trip, $box, $u); // Part 124 (board 153): sorted onto a transfer trip = loaded, one scan
        } else {
            app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        }
        $info = static::info($trip);
        $over && static::tellOver($trip, $u, $name);

        return $out('ok', '➜ '.$name, $tag.'. On trip '.$trip->trip_number.($trip->truck ? ' · truck '.$trip->truck->plate_no : '').($kind === 'wh' ? '. Sorted and loaded in one scan. No need to scan it again at Load truck.' : '. Take it to the truck.'),
            $more + ['over' => $over ? ['space' => static::spaceOn($trip), 'cap' => static::cap($trip)] : null, $kind === 'wh' ? 'wh' : 'trip' => (int) $trip->id, 'dock' => null, 'color' => $info['color'], 'rname' => $name,
                'combo' => $kind === 'wh' ? null : static::comboText($box, $trip), 'set' => $kind === 'wh' ? null : static::setInfo($box, $trip)]);
    }

    /**
     * Part 124 (board 153): a box sorted onto a warehouse transfer trip is loaded too (who, when). Saving it sends
     * "In transit to provincial hub" to the consolidator (10-minute hold), the same as Warehouse load.
     */
    protected static function loadedBySort(Whdeliverylog $trip, Invoice $box, User $u): void
    {
        $row = Whtripinvoice::where('whdeliverylog_id', $trip->id)->where('invoice_id', $box->id)
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))->first();
        if (! $row) {
            return;
        }
        $row->forceFill(['is_loaded' => true, 'loaded_by' => $u->id, 'loaded_at' => now()])->save();
        \App\Support\Boxes\BoxEvents::log($box->id, 'wh_load', 'Loaded', ['user' => $u, 'result' => 'ok', 'ref_type' => 'wh_trip', 'ref_id' => $trip->id,
            'detail' => 'Sorted and loaded on transfer '.$trip->trip_number]);
    }

    /**
     * Part 113: the first trip with room; when none has room, the one with the most room (over the space).
     * @return array{0: Deliverylog|Whdeliverylog, 1: bool}
     */
    protected static function pickTrip($mine, float $size): array
    {
        $fit = $mine->first(fn ($t) => static::spaceOn($t) + $size <= static::cap($t));
        if ($fit) {
            return [$fit, false];
        }

        return [$mine->sortBy(fn ($t) => static::spaceOn($t) / max(1, static::cap($t)))->first(), true];
    }

    /** Part 113: the office bell, once a trip, when a box goes over the truck space. */
    protected static function tellOver(Deliverylog|Whdeliverylog $trip, User $u, string $name): void
    {
        if (! \Illuminate\Support\Facades\Cache::add('sort-over:'.($trip instanceof Whdeliverylog ? 'w' : 'd').$trip->id, 1, now()->addDays(14))) {
            return;
        }
        try {
            $office = User::where('is_admin', true)->get()->merge(User::role('super_admin')->get())->unique('id');
            \Filament\Notifications\Notification::make()->title('Over the truck space · trip '.$trip->trip_number)
                ->body($name.': '.\App\Support\BoxSizes::fmt(static::spaceOn($trip)).' / '.static::cap($trip).' on '.($trip->truck?->plate_no ?? 'the truck').' (sorted by '.$u->first_name.'). Check it fits, or move boxes to another trip.')
                ->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** Part 68: where else the box goes ("Hub · Baguio Hub"), for a box that is not for the kind being sorted. */
    public static function goesBy(User $u, Invoice $box, string $not): ?string
    {
        if ($not !== 'direct' && ($rid = Routes::routeIdFor((int) $u->warehouse_id, $box->receiver_province, $box->receiver_city))) {
            return 'Direct · '.(Routes::find((int) $u->warehouse_id, $rid)?->name ?? 'route');
        }
        if ($not !== 'hub' && ($hub = HubAreas::hubOf($box))) {
            return 'Hub · '.HubAreas::name($hub);
        }
        if ($not !== 'wh' && ($to = $box->whSection?->to_warehouse_id)) {
            return 'Warehouse · '.(\App\Models\Warehouse::whereKey($to)->value('name') ?? 'another warehouse');
        }

        return null;
    }

    /** "INV00412: 1 of 3 boxes of this customer. Find 2 more (Section C · Parañaque)." */
    public static function comboText(Invoice $box, Deliverylog $trip): ?string
    {
        if (! $box->set_key) {
            return null;
        }
        $set = Invoice::with('whSection')->where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get();
        if ($set->count() < 2) {
            return null;
        }
        $on = Tripinvoice::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $set->pluck('id'))->pluck('invoice_id')->flip();
        $left = $set->reject(fn ($b) => isset($on[$b->id]));
        if ($left->isEmpty()) {
            return 'Combo of '.$set->count().' boxes: all '.$set->count().' on this truck ✓';
        }
        $where = $left->map(fn ($b) => $b->whSection ? 'Section '.$b->whSection->code : null)->filter()->unique()->join(', ');

        return 'Combo: '.count($on).' of '.$set->count().' boxes of this customer. Find '.$left->count().' more'.($where ? ' ('.$where.')' : '').'.';
    }

    /**
     * Part 63: this customer's boxes (set) on this trip: total, on the trip, left in the pile, and one dot per box
     * (ok = on the trip before, now = this scan, wait = still in the pile). Null for a box alone.
     */
    public static function setInfo(Invoice $box, Deliverylog $trip): ?array
    {
        if (! $box->set_key) {
            return null;
        }
        $set = Invoice::with('whSection:id,code')->where('set_key', $box->set_key)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->orderBy('id')->get();
        if ($set->count() < 2) {
            return null;
        }
        $on = Tripinvoice::where('deliverylog_id', $trip->id)->whereIn('invoice_id', $set->pluck('id'))->pluck('invoice_id')->flip();
        $left = $set->reject(fn ($b) => isset($on[$b->id]));

        return [
            'name' => Str::title((string) $box->receiver_name),
            'total' => $set->count(),
            'on' => count($on),
            'left' => $left->count(),
            'dots' => $set->values()->map(fn ($b, $i) => ['n' => $i + 1, 'state' => $b->id === $box->id ? 'now' : (isset($on[$b->id]) ? 'ok' : 'wait')])->all(),
            'where' => $left->map(fn ($b) => $b->whSection ? 'section '.$b->whSection->code : (! $b->is_verified ? 'not unloaded yet' : null))->filter()->unique()->join(', '),
        ];
    }

    /**
     * Part 63: at Done, the sets on these trips that are not complete, with where the missing boxes were last seen.
     *
     * @return Collection<int, array{name: string, inv: string, have: int, total: int, trip: string, missing: list<array{inv: string, where: string}>}>
     */
    public static function incompleteSets(array $tripIds): Collection
    {
        if (! $tripIds) {
            return collect();
        }
        $tis = Tripinvoice::with('deliverylog:id,trip_number')->whereIn('deliverylog_id', $tripIds)->get(['invoice_id', 'deliverylog_id']);
        $on = Invoice::whereIn('id', $tis->pluck('invoice_id'))->whereNotNull('set_key')->get(['id', 'invoice', 'set_key', 'receiver_name']);
        if ($on->isEmpty()) {
            return collect();
        }
        $tripOf = $tis->mapWithKeys(fn ($t) => [$t->invoice_id => $t->deliverylog?->trip_number]);
        $all = Invoice::with('whSection:id,code')->whereIn('set_key', $on->pluck('set_key')->unique())
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get()->groupBy('set_key');

        return $on->groupBy('set_key')->map(function ($have, $key) use ($all, $tripOf) {
            $every = $all[$key] ?? collect();
            $missing = $every->reject(fn ($b) => $have->contains('id', $b->id));

            return ['name' => Str::title((string) $have->first()->receiver_name), 'inv' => $have->first()->invoice, 'have' => $have->count(), 'total' => $every->count(),
                'trip' => (string) ($tripOf[$have->first()->id] ?? ''),
                'missing' => $missing->map(fn ($b) => ['inv' => $b->invoice, 'where' => $b->whSection ? 'last seen in section '.$b->whSection->code : (! $b->is_verified ? 'not unloaded yet' : 'not in a section')])->values()->all()];
        })->filter(fn ($c) => $c['total'] > $c['have'])->sortByDesc(fn ($c) => $c['total'] - $c['have'])->values();
    }

    /** Take back the person's last box put on a trip (↶ Undo). */
    public static function undo(User $u): ?string
    {
        $last = SortScan::where('user_id', $u->id)->where('result', 'ok')->whereNull('undone_at')->where('created_at', '>=', now()->subHours(12))->latest('id')->first();
        if (! $last) {
            return null;
        }
        if (! empty($last->whdeliverylog_id)) { // Part 68: off the warehouse trip
            $row = Whtripinvoice::with('whdeliverylog')->where('invoice_id', $last->invoice_id)->where('whdeliverylog_id', $last->whdeliverylog_id)->where('is_unloaded', false)->first();
            if ($row) { // Part 124: sorted = loaded, so Undo takes it off the trip even when loaded; the waiting status is not sent
                \App\Support\Connectors\Recorder::cancelWaiting('whload:'.$row->id);
                $row->delete();
                Invoice::whereKey($last->invoice_id)->update(['wh_is_assigned' => false]);
            }
            $last->update(['undone_at' => now()]);
            \App\Support\Boxes\BoxEvents::log($last->invoice_id, 'undo', 'Sort undone', ['user' => $u, 'code' => $last->code, 'result' => 'warn', 'ref_type' => 'wh_trip', 'ref_id' => $last->whdeliverylog_id,
                'detail' => 'Taken off '.($row?->whdeliverylog?->trip_number ? 'warehouse trip '.$row->whdeliverylog->trip_number : 'the warehouse trip')]);

            return $last->code;
        }
        $ti = Tripinvoice::with('deliverylog')->where('invoice_id', $last->invoice_id)->where('deliverylog_id', $last->deliverylog_id)->first();
        if ($ti && ! $ti->is_loaded) {
            app(TripAssignment::class)->removeFromDeliveryTrip($ti);
        }
        $last->update(['undone_at' => now()]);
        \App\Support\Boxes\BoxEvents::log($last->invoice_id, 'undo', 'Sort undone', ['user' => $u, 'code' => $last->code, 'result' => 'warn', 'ref_type' => 'trip', 'ref_id' => $last->deliverylog_id,
            'detail' => 'Taken off '.($ti?->deliverylog?->trip_number ? 'trip '.$ti->deliverylog->trip_number : 'the trip')]);

        return $last->code;
    }

    protected static function record(User $u, string $code, string $kind, array $more): array
    {
        SortScan::create(['user_id' => $u->id, 'warehouse_id' => $u->warehouse_id, 'logistichub_id' => $u->logistichub_id, 'invoice_id' => $more['invoice'] ?? null,
            'code' => Str::limit($code, 60, ''), 'deliverylog_id' => $more['trip'] ?? null, 'route_id' => $more['route'] ?? null, 'result' => $kind]
            + ((static::$kindCol ??= Schema::hasColumn('sort_scans', 'kind')) ? ['kind' => $more['kind'] ?? 'direct', 'whdeliverylog_id' => $more['wh'] ?? null] : []) + [
            'province' => isset($more['province']) ? Str::limit((string) $more['province'], 120, '') : null, 'city' => isset($more['city']) ? Str::limit((string) $more['city'], 120, '') : null]);
        if ($code !== '') {
            $ok = $kind === 'ok';
            \App\Support\Boxes\BoxEvents::log($more['invoice'] ?? null, 'sort', $ok ? 'Sorted to '.ltrim((string) ($more['big'] ?? ''), '➜ ') : 'Sort refused · '.($more['big'] ?? $kind),
                ['user' => $u, 'code' => $code, 'result' => $ok ? 'ok' : (in_array($kind, ['full', 'dup'], true) ? 'warn' : 'bad'), 'detail' => $more['sub'] ?? null,
                    'ref_type' => isset($more['trip']) ? 'trip' : (isset($more['wh']) ? 'wh_trip' : null), 'ref_id' => $more['trip'] ?? $more['wh'] ?? null]);
        }

        return [];
    }

    /**
     * Stops of a trip in delivery order (the order of the route's places, then the rest), with the load order:
     * the last stop goes on the truck first, so the first stop is at the door.
     *
     * @return list<array{city: string, province: string, boxes: int, load: int}>
     */
    public static function loadOrder(Deliverylog $t): array
    {
        $route = Routes::ofTrip($t);
        $order = $route ? $route->places()->orderBy('id')->get()->map(fn ($p) => $p->province_key.'|'.($p->city_key ?? ''))->values()->flip() : collect();
        $stops = DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')->where('tripinvoices.deliverylog_id', $t->id)
            ->get(['invoices.receiver_province as p', 'invoices.receiver_city as c'])
            ->groupBy(fn ($r) => Routes::pk($r->p).'|'.Routes::ck($r->c))
            ->map(fn ($g, $k) => ['city' => Str::title((string) $g->first()->c), 'province' => Str::title((string) $g->first()->p), 'boxes' => $g->count(),
                'rank' => $order[$k] ?? $order[Str::before($k, '|').'|'] ?? 999])
            ->sortBy(fn ($s) => [$s['rank'], $s['city']])->values();
        $n = $stops->count();

        return $stops->values()->map(fn ($s, $i) => ['city' => $s['city'], 'province' => $s['province'], 'boxes' => $s['boxes'], 'load' => $n - $i])->all();
    }

    /** Today's sorting of a warehouse hub: per trip, rejects, combos still missing (the office's live view). */
    public static function today(int $hubId, ?int $warehouseId = null): array
    {
        $scans = SortScan::where('logistichub_id', $hubId)->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))->whereDate('created_at', today())->whereNull('undone_at')->latest('id')->get();

        return [
            'scans' => $scans,
            'ok' => $scans->where('result', 'ok')->count(),
            'bad' => $scans->whereIn('result', static::BAD)->count(),
            'full' => $scans->where('result', 'full')->count(),
            'byTrip' => $scans->where('result', 'ok')->countBy('deliverylog_id')->all(),
            'noRoute' => $scans->where('result', 'no_route')->groupBy(fn ($s) => Routes::pk($s->province).'|'.Routes::ck($s->city))
                ->map(fn ($g) => ['province' => Str::title((string) $g->first()->province), 'city' => Str::title((string) $g->first()->city), 'n' => $g->count(), 'codes' => $g->pluck('code')->unique()->take(5)->values()->all()])
                ->sortByDesc('n')->values(),
            'people' => $scans->groupBy('user_id')->map(fn ($g) => ['name' => $g->first()->user?->first_name ?? 'Someone', 'n' => $g->where('result', 'ok')->count()])->values(),
        ];
    }

    /** Combos of the open trips that are not whole yet: customer, boxes on the trip / all, where the rest are. */
    public static function openCombos(array $tripIds): Collection
    {
        if (! $tripIds) {
            return collect();
        }
        $on = Invoice::with('whSection')->whereIn('id', Tripinvoice::whereIn('deliverylog_id', $tripIds)->pluck('invoice_id'))->whereNotNull('set_key')->get();
        $sets = $on->groupBy('set_key');
        $all = Invoice::with('whSection')->whereIn('set_key', $sets->keys())->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->get()->groupBy('set_key');

        return $sets->map(function ($g, $k) use ($all) {
            $every = $all[$k] ?? collect();
            $left = $every->reject(fn ($b) => $g->contains('id', $b->id));

            return ['name' => (string) $g->first()->receiver_name, 'inv' => $g->first()->invoice, 'have' => $g->count(), 'total' => $every->count(),
                'where' => $left->map(fn ($b) => $b->whSection ? 'Section '.$b->whSection->code : null)->filter()->unique()->join(', ')];
        })->filter(fn ($c) => $c['total'] > $c['have'])->values();
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/SortKindsPart68Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortKindsPart68Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Filament\Scan\Pages\SortTrips;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\SortScan;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Hubs\HubAreas;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\Sorter;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    Cache::flush();
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Invoice::query()->update(['is_assigned' => true, 'wh_is_assigned' => true]);
    DB::table('hub_areas')->delete();
    $this->truck = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->firstOrFail();
    $base = Invoice::firstOrFail();
    $n = 0;
    $this->box = function (string $prov, string $city, array $more = []) use ($base, &$n) {
        $n++;
        $i = $base->replicate();
        $i->forceFill(array_merge(['invoice' => 'K'.str_pad((string) $n, 5, '0', STR_PAD_LEFT), 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true,
            'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'boxtype' => 'Regular', 'set_key' => null, 'wh_section_id' => null,
            'receiver_name' => 'Customer '.$n], $more))->save();

        return $i->fresh();
    };
    // Direct: Ilocos North route on Cavite's own truck
    $this->ilocos = Routes::save($this->wh->id, null, ['name' => 'Ilocos North', 'color' => '#2f6fe0', 'days' => [], 'truck_id' => $this->truck->id], $this->user);
    Routes::setPlace($this->wh->id, $this->ilocos->id, 'Ilocos Norte', 'Laoag City', true, $this->user);
    Routes::forget();
    // Hub: Ilocos Hub covers Laoag too, La Union Partner covers La Union
    $mk = fn (string $name) => tap(Logistichub::findOrFail($this->user->logistichub_id)->replicate()->fill(['hub_name' => $name])->forceFill(['is_company' => true, 'is_active' => true]))->save();
    $this->hubIlocos = $mk('Ilocos Hub');
    $this->hubLu = $mk('La Union Partner');
    HubAreas::add($this->hubIlocos->id, 'Ilocos Norte', 'Laoag City', null, $this->user);
    HubAreas::add($this->hubLu->id, 'La Union', null, null, $this->user);
    $trip = fn (int $to, ?int $route = null) => Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $to, 'user_id' => $this->user->id, 'made_by' => 'manual', 'route_id' => $route, 'truck_id' => $this->truck->id, 'is_active' => true]);
    Deliverylog::query()->update(['is_active' => false]);
    $this->direct = $trip($this->user->logistichub_id, $this->ilocos->id);
    $this->toIlocos = $trip($this->hubIlocos->id);
    $this->toLu = $trip($this->hubLu->id);
    // Warehouse: Tarlac, through the section that goes there
    Whdeliverylog::query()->update(['is_active' => false]);
    $this->tarlac = Warehouse::create(['name' => 'Tarlac Warehouse', 'address' => 'MacArthur Hwy', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'zip_code' => '2300', 'mobile_number' => '0917', 'email' => 't@example.com', 'user_id' => $this->user->id]);
    $this->secT = WhSection::create(['warehouse_id' => $this->wh->id, 'code' => 'T', 'name' => 'Tarlac', 'kind' => 'area', 'provinces' => ['Tarlac'], 'color' => '#0f9fb5', 'to_warehouse_id' => $this->tarlac->id]);
    $this->toTarlac = Whdeliverylog::create(['truck_id' => $this->truck->id, 'warehouse_id' => $this->tarlac->id, 'user_whid' => $this->wh->id, 'departure_date' => today(), 'delivery_date' => today(), 'is_active' => true, 'user_id' => $this->user->id]);
});

it('lists the open trips of each kind: direct, to a hub, to another warehouse', function () {
    expect(Sorter::openTrips($this->user, 'direct')->pluck('id')->all())->toBe([$this->direct->id])
        ->and(Sorter::openTrips($this->user, 'hub')->pluck('id')->sort()->values()->all())->toBe(collect([$this->toIlocos->id, $this->toLu->id])->sort()->values()->all())
        ->and(Sorter::openTrips($this->user, 'wh')->pluck('id')->all())->toBe([$this->toTarlac->id])
        ->and(Sorter::openCount($this->user))->toBe(4)
        ->and(Sorter::info($this->toLu)['name'])->toBe('La Union Partner')
        ->and(Sorter::info($this->toTarlac)['name'])->toBe('To Tarlac Warehouse');
});

it('puts Laoag on the Cavite truck in Direct, and on Ilocos Hub in Hub', function () {
    $laoag1 = ($this->box)('Ilocos Norte', 'Laoag City');
    $laoag2 = ($this->box)('Ilocos Norte', 'Laoag City');

    $r = Sorter::scan($this->user, [$this->direct->id], $laoag1->invoice, 'direct');
    expect($r['kind'])->toBe('ok')->and($r['rname'])->toBe('Ilocos North')
        ->and(Tripinvoice::where('invoice_id', $laoag1->id)->value('deliverylog_id'))->toBe($this->direct->id);

    $r = Sorter::scan($this->user, [$this->toIlocos->id, $this->toLu->id], $laoag2->invoice, 'hub');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ Ilocos Hub')
        ->and(Tripinvoice::where('invoice_id', $laoag2->id)->value('deliverylog_id'))->toBe($this->toIlocos->id);
});

it('refuses a box of another kind and says where it goes', function () {
    $lu = ($this->box)('La Union', 'San Fernando');
    $tar = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);
    $imus = ($this->box)('Cavite', 'Imus');

    $r = Sorter::scan($this->user, [$this->direct->id], $lu->invoice, 'direct');
    expect($r['kind'])->toBe('wrong_kind')->and($r['big'])->toContain('Hub · La Union Partner');

    $r = Sorter::scan($this->user, [$this->toIlocos->id, $this->toLu->id], $tar->invoice, 'hub');
    expect($r['kind'])->toBe('wrong_kind')->and($r['big'])->toContain('Warehouse · Tarlac Warehouse');

    $r = Sorter::scan($this->user, [$this->toTarlac->id], $imus->invoice, 'wh');
    expect($r['kind'])->toBe('no_route')->and(in_array($r['kind'], Sorter::BAD, true))->toBeTrue();

    $r = Sorter::scan($this->user, [$this->toIlocos->id], $lu->invoice, 'hub'); // its hub trip is not ticked
    expect($r['kind'])->toBe('wrong_route');

    expect(Tripinvoice::whereIn('invoice_id', [$lu->id, $tar->id, $imus->id])->exists())->toBeFalse();
});

it('puts a box whose section goes to Tarlac on the Tarlac warehouse trip, and Undo takes it off', function () {
    $tar = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);

    $r = Sorter::scan($this->user, [$this->toTarlac->id], $tar->invoice, 'wh');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ To Tarlac Warehouse')
        ->and(Whtripinvoice::where('invoice_id', $tar->id)->value('whdeliverylog_id'))->toBe($this->toTarlac->id)
        ->and(SortScan::latest('id')->first()->only(['kind', 'whdeliverylog_id']))->toBe(['kind' => 'wh', 'whdeliverylog_id' => $this->toTarlac->id]);

    expect(Sorter::scan($this->user, [$this->toTarlac->id], $tar->invoice, 'wh')['kind'])->toBe('dup');

    expect(Sorter::undo($this->user))->toBe($tar->invoice)
        ->and(Whtripinvoice::where('invoice_id', $tar->id)->exists())->toBeFalse()
        ->and((bool) $tar->fresh()->wh_is_assigned)->toBeFalse();
});

it('shows Direct / Hub / Warehouse on the Sort page; each shows only its own trips', function () {
    Livewire::test(SortTrips::class)
        ->assertSee('Direct')->assertSee('Hub')->assertSee('Warehouse')
        ->call('setKind', 'hub')->assertSet('kind', 'hub')->assertSee('La Union Partner')->assertDontSee('Ilocos North ·')
        ->call('setKind', 'wh')->assertSee('To Tarlac Warehouse')->assertDontSee('La Union Partner')
        ->assertSet('tick', []) // Part 143: nothing ticked by itself
        ->call('toggle', $this->toTarlac->id)->call('start')->assertSet('screen', 'scan')
        ->call('sortScan', ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id])->invoice)
        ->assertSet('res.kind', 'ok');

    expect(Sorter::lastKind($this->user))->toBe('wh');
});

it('shows Sort to trips without any route when a hub or warehouse trip is open', function () {
    DB::table('warehouse_route_places')->delete();
    DB::table('warehouse_routes')->delete();
    Routes::forget();

    expect(Routes::has($this->wh->id))->toBeFalse()->and(Sorter::allowed($this->user))->toBeTrue();
});

it('stays quick: a Hub scan takes well under a third of a second', function () {
    $codes = collect(range(1, 15))->map(fn () => ($this->box)('La Union', 'San Fernando')->invoice);
    $t = microtime(true);
    foreach ($codes as $c) {
        Sorter::scan($this->user, [$this->toIlocos->id, $this->toLu->id], $c, 'hub');
    }
    $ms = (microtime(true) - $t) / $codes->count() * 1000;

    expect($ms)->toBeLessThan(300);
});

it('Part 124 (board 153): a box sorted onto the transfer trip is loaded too (who, when); Undo takes it off', function () {
    $tar = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);

    $r = Sorter::scan($this->user, [$this->toTarlac->id], $tar->invoice, 'wh');
    $row = Whtripinvoice::where('invoice_id', $tar->id)->first();
    expect($r['kind'])->toBe('ok')->and($r['sub'])->toContain('Sorted and loaded')
        ->and((bool) $row->is_loaded)->toBeTrue()
        ->and((int) $row->loaded_by)->toBe($this->user->id)
        ->and($row->loaded_at)->not->toBeNull();

    expect(Sorter::undo($this->user))->toBe($tar->invoice)
        ->and(Whtripinvoice::where('invoice_id', $tar->id)->exists())->toBeFalse();
});

it('Part 144: a transfer that left, or that the other warehouse receives, is no longer in Sort to trips', function () {
    expect(Sorter::openTrips($this->user, 'wh')->pluck('id'))->toContain($this->toTarlac->id);

    $this->toTarlac->forceFill(['left_at' => now()])->saveQuietly();
    expect(Sorter::openTrips($this->user, 'wh')->pluck('id'))->not->toContain($this->toTarlac->id);

    $this->toTarlac->forceFill(['left_at' => null])->saveQuietly();
    $box = ($this->box)('Tarlac', 'Tarlac City', ['wh_section_id' => $this->secT->id]);
    Whtripinvoice::create(['whdeliverylog_id' => $this->toTarlac->id, 'invoice_id' => $box->id, 'user_id' => $this->user->id,
        'truck_id' => $this->toTarlac->truck_id, 'warehouse_id' => $this->toTarlac->warehouse_id, 'is_loaded' => true, 'is_unloaded' => true]);
    expect(Sorter::openTrips($this->user, 'wh')->pluck('id'))->not->toContain($this->toTarlac->id);
});
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/SortNoTickPart143Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortNoTickPart143Test.php' <<'DISPATCH_FILE_END_3'
<?php

/** Part 143: Sort to trips ticks no trip by itself; the loader picks the trips (Start stays off until then). */
it('does not tick trips by itself', function () {
    $src = file_get_contents(app_path('Filament/Scan/Pages/SortTrips.php'));
    expect($src)->not->toContain('array_slice($open, 0, 3)')->toContain('$this->tick = $this->picked;')
        ->and(file_get_contents(resource_path('views/filament/scan/sort.blade.php')))->toContain('@disabled(! $tick)');
});
DISPATCH_FILE_END_3

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="SortNoTickPart143Test|SortTripsPart56Test|SortKindsPart68Test|TruckLeftPart128Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
