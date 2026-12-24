#!/usr/bin/env bash
#
# Dispatch System — Part 143b: Sort to trips, nothing ticked by itself
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part143b-sort-no-tick.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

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

# ---------------------------------------------------------------- tests/Feature/SortKindsPart68Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortKindsPart68Test.php' <<'DISPATCH_FILE_END_1'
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/SortNoTickPart143Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortNoTickPart143Test.php' <<'DISPATCH_FILE_END_2'
<?php

/** Part 143: Sort to trips ticks no trip by itself; the loader picks the trips (Start stays off until then). */
it('does not tick trips by itself', function () {
    $src = file_get_contents(app_path('Filament/Scan/Pages/SortTrips.php'));
    expect($src)->not->toContain('array_slice($open, 0, 3)')->toContain('$this->tick = $this->picked;')
        ->and(file_get_contents(resource_path('views/filament/scan/sort.blade.php')))->toContain('@disabled(! $tick)');
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="SortNoTickPart143Test|SortTripsPart56Test|SortKindsPart68Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
