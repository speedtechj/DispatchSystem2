#!/usr/bin/env bash
#
# Dispatch System — Part 143: Sort to trips, nothing ticked by itself
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part143-sort-no-tick.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 2 files"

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

# ---------------------------------------------------------------- tests/Feature/SortNoTickPart143Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortNoTickPart143Test.php' <<'DISPATCH_FILE_END_1'
<?php

/** Part 143: Sort to trips ticks no trip by itself; the loader picks the trips (Start stays off until then). */
it('does not tick trips by itself', function () {
    $src = file_get_contents(app_path('Filament/Scan/Pages/SortTrips.php'));
    expect($src)->not->toContain('array_slice($open, 0, 3)')->toContain('$this->tick = $this->picked;')
        ->and(file_get_contents(resource_path('views/filament/scan/sort.blade.php')))->toContain('@disabled(! $tick)');
});
DISPATCH_FILE_END_1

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
