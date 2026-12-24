#!/usr/bin/env bash
#
# Dispatch System — Part 137+138b: Not scanned list and alerts
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part138b-not-scanned-alert.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 7 files"

# ---------------------------------------------------------------- app/Console/Commands/TransfersNotScanned.php
mkdir -p 'app/Console/Commands'
cat > 'app/Console/Commands/TransfersNotScanned.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Console\Commands;

use App\Support\Transfers\NotScanned;
use Illuminate\Console\Command;

/** Part 138 (board 164b): no scan for 30 minutes (setting transfers.not_scanned_alert) and boxes not scanned: tell the scanner and the office. */
class TransfersNotScanned extends Command
{
    protected $signature = 'transfers:not-scanned';

    protected $description = 'Alert when a warehouse transfer stops being received with boxes not scanned';

    public function handle(): int
    {
        $this->info('Trips told: '.NotScanned::alertIdle());

        return self::SUCCESS;
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Scan/Pages/ScanApp.php
mkdir -p 'app/Filament/Scan/Pages'
cat > 'app/Filament/Scan/Pages/ScanApp.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Scan\Pages;

use App\Models\Ai\AiPhotoCheck;
use App\Models\Boxes\SetSplit;
use App\Models\BoxPhoto;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\PhotoSetting;
use App\Models\Unmanifested;
use App\Models\Whdeliverylog;
use App\Services\TripAssignment;
use App\Support\Ai\Ai;
use App\Support\Ai\PhotoCheck;
use App\Support\BoxSizes;
use App\Support\Photos\BoxPhotos;
use App\Support\ScanModes;
use App\Support\Trips\TripRules;
use App\Support\TruckSpace;
use Filament\Actions\Action;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\Textarea;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Panel;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;
use Livewire\Features\SupportFileUploads\TemporaryUploadedFile;

/**
 * The Scan app. One phone screen with four steps: start → pick → scan → done.
 * Scanning is done by the existing scan pages (Unload Container, Load Truck, …):
 * this page only picks the right one for the signed-in person and shows the result.
 */
class ScanApp extends Page
{
    protected string $view = 'filament.scan.app';

    protected static ?string $title = 'Scan';

    #[Locked]
    public string $screen = 'home';

    #[Locked]
    public ?string $mode = null;

    #[Locked]
    public ?int $choice = null;

    /** Part 137 (board 164): the trip whose boxes not scanned are shown (Warehouse unload). */
    public ?int $nsTrip = null;

    /** Part 138 (board 164b): leaving Warehouse unload with boxes not scanned: ['to' => back|finish, 'n' => 2, 'boxes' => [...]] */
    public ?array $leaveAsk = null;

    /** Result of the last scan, from the scan page that handled it. */
    #[Locked]
    public ?string $status = null;

    #[Locked]
    public ?string $message = null;

    #[Locked]
    public ?int $invoiceId = null;

    /** Box not on the container's manifest (Unload container only). */
    #[Locked]
    public ?string $missing = null;

    /** Part 78 (board 117): an already verified box scanned again in Unload: take the photo now (added later). */
    public bool $addPhoto = false;

    /** Part 78: Record as unmanifested with the big camera */
    public bool $unmOpen = false;

    public array $unmPhotos = [];

    public $unmShot = null;

    public string $unmNote = '';

    public ?string $unmDone = null;

    /** Boxes returned on this screen (Return boxes counts them as it goes). */
    #[Locked]
    public int $returned = 0;

    #[Locked]
    public int $sessionScans = 0;

    /** Load truck: the box was too early (its spot is nearer the door than what is loaded now). */
    #[Locked]
    public ?array $early = null;

    /** Load truck: where the box just loaded goes. */
    #[Locked]
    public ?array $spot = null;

    /** Unload: the section (or waiting truck) of the box just scanned. */
    #[Locked]
    public ?array $route = null;

    /** The box's set: "2 of 3 · 1 more still in this container". */
    #[Locked]
    public ?array $setInfo = null;

    /** Partner hub unload: the hub trip the box went on (board 45d). */
    public ?array $hubTrip = null;

    /** Load truck: the box is for another hub. */
    #[Locked]
    public ?array $wrongHub = null;

    /** Show the finished and closed ones on the pick list too (greyed out). */
    public bool $showFinished = false;

    /** The chosen trip or container as shown in the bar (kept, so it is not looked up on every tap). */
    public ?array $targetInfo = null;

    /** Start screen: the tiles show at once, the counts and Continue a moment later (board 54). */
    public bool $homeReady = false;

    /** Load next, space, "Room for more": loaded right after the scan screen shows (board 51). */
    public bool $extrasReady = false;

    /** Pick boxes: a number per scan, so the same message twice still shows again. */
    public int $pickSeq = 0;

    /** Pick boxes: the last result (title, why, tone, undo). */
    public ?array $pickResult = null;

    public ?string $condition = null;

    public string $note = '';

    /** Part 61: the box (invoice id) that still needs its photo before the next scan (Photo settings → Required). */
    public ?int $needPhoto = null;

    /** Part 61: a number per refused scan, so the "take a photo first" warning shows again. */
    public int $photoNag = 0;

    /** Part 61: "Box says different" sheet. */
    public bool $labelOpen = false;

    /** The office was told about the box on the card. */
    public bool $labelSent = false;

    public string $labelKind = 'place';

    public string $labelName = '';

    public string $labelCity = '';

    public string $labelProvince = '';

    /** @var TemporaryUploadedFile|null */
    public $boxPhoto = null;

    /** Part 66: “Put on hold” from the phone, with photos. */
    public bool $holdOpen = false;

    public ?int $holdType = null;

    public string $holdUntil = '';

    public string $holdNote = '';

    /** @var array<int, TemporaryUploadedFile> */
    public array $holdPhotos = [];

    /** Part 73: one photo from the big camera, added to $holdPhotos. */
    public $holdShot = null;

    public static function getRoutePath(Panel $panel): string
    {
        return '/';
    }

    public function getTitle(): string|Htmlable
    {
        return 'Scan';
    }

    public function getHeading(): string
    {
        return '';
    }

    protected function modes(): array
    {
        return ScanModes::for(Auth::user());
    }

    protected function mode(): ?array
    {
        return $this->mode ? ($this->modes()[$this->mode] ?? null) : null;
    }

    /** The existing scan page for this mode, set to the chosen container or trip. */
    protected function station(?int $choice = null, ?string $modeKey = null): ?object
    {
        $mode = $modeKey ? ($this->modes()[$modeKey] ?? null) : $this->mode();
        if (! $mode) {
            return null;
        }

        $station = app($mode['class']);
        $station->data = [$mode['field'] => $choice ?? $this->choice];
        if (property_exists($station, 'returnedCount')) {
            $station->returnedCount = $this->returned;
        }

        return $station;
    }

    // ------------------------------------------------------------------ steps

    public function open(string $mode): void
    {
        if (! isset($this->modes()[$mode])) {
            return;
        }
        $this->mode = $mode;
        $this->choice = null;
        $this->showFinished = false;
        $this->screen = 'pick';
        $this->clearResult();
        // Pick boxes: one trip given to you opens by itself.
        if ($mode === 'pick' && ($mine = $this->station()?->appChoices()->where('mine', true)) && $mine->count() === 1) {
            $this->pick($mine->first()['id']);
        }
        // Count our boxes (part 48b): there is only the hub itself to pick.
        if ($mode === 'hub_count' && ($one = $this->station()?->appChoices()) && $one->count() === 1) {
            $this->pick($one->first()['id']);
        }
    }

    /** Pick boxes: take a trip that has no picker yet. */
    public function takeTrip(int $id): void
    {
        $trip = $this->mode === 'pick' ? $this->station()?->appChoices()->firstWhere('id', $id) : null;
        $model = $trip ? Deliverylog::find($id) : null;
        if (! $model || ! \App\Support\Trips\Picking::take($model, Auth::user())) {
            Notification::make()->title('Someone else took that trip.')->warning()->send();

            return;
        }
        $this->pick($id);
    }

    /** Pick boxes: all picked, go on with Load truck for the same trip. */
    public function goLoad(): void
    {
        $trip = $this->choice;
        $key = collect(['load', 'hub_load'])->first(fn ($k) => isset($this->modes()[$k]));
        if (! $key) {
            return;
        }
        $this->open($key);
        if ($trip && $this->station()?->appChoices()->contains('id', $trip)) {
            $this->pick($trip);
        }
    }

    /** Pick boxes: picked by mistake. */
    public function undoPick(int $rowId): void
    {
        $trip = $this->mode === 'pick' && $this->choice ? Deliverylog::find($this->choice) : null;
        if ($trip && \App\Support\Trips\Picking::isPicker($trip, Auth::user()) && \App\Support\Trips\Picking::undo($trip, $rowId, Auth::user())) {
            $this->pickResult = ['title' => '↶ Undone · back on the list', 'why' => 'Put the box back where it was.', 'tone' => 'warn', 'undo' => null, 'code' => $this->pickResult['code'] ?? ''];
            $this->status = 'warning';
        }
    }

    /** Pick boxes: the box is not in its section. */
    public function notFound(int $rowId): void
    {
        $trip = $this->mode === 'pick' && $this->choice ? Deliverylog::find($this->choice) : null;
        if ($trip && \App\Support\Trips\Picking::isPicker($trip, Auth::user()) && \App\Support\Trips\Picking::notFound($trip, $rowId, Auth::user())) {
            $this->pickResult = ['title' => 'Marked not found', 'why' => 'The office sees it on Picking. Keep picking the rest.', 'tone' => 'warn', 'undo' => null, 'code' => ''];
            $this->status = 'warning';
        }
    }

    public function pick(int $id): void
    {
        $station = $this->station();
        $target = $station?->appChoices()->firstWhere('id', $id);
        if (! $target) {
            Notification::make()->title('That one is not open for you any more.')->warning()->send();

            return;
        }
        $this->targetInfo = ['id' => $id, 'name' => $target['name'] ?? '', 'sub' => $target['sub'] ?? null];
        // for Continue on the start screen
        cache()->put('scan-app.last.'.Auth::id(), ['mode' => $this->mode, 'choice' => $id, 'name' => $target['name'] ?? ''], now()->addHours(16));
        $this->extrasReady = false;
        $this->choice = $id;
        $this->returned = 0;
        $this->screen = 'scan';
        $this->clearResult();
    }

    /** Called by the start screen once it shows. */
    public function loadHome(): void
    {
        $this->homeReady = true;
    }

    /** Continue: back to the job left unfinished. */
    public function continueLast(): void
    {
        $last = cache()->get('scan-app.last.'.Auth::id());
        if (! $last || ! isset($this->modes()[$last['mode']])) {
            return;
        }
        $this->open($last['mode']);
        if ($this->screen === 'pick') {
            $this->pick((int) $last['choice']);
        }
    }

    /** The unfinished job of this person for the Continue card, or null. */
    protected function resume(): ?array
    {
        $last = cache()->get('scan-app.last.'.Auth::id());
        $mode = $last ? ($this->modes()[$last['mode']] ?? null) : null;
        if (! $mode) {
            return null;
        }
        try {
            $p = $this->station((int) $last['choice'], $last['mode'])->progress();
        } catch (\Throwable) {
            return null;
        }
        $total = (int) ($p['total'] ?? 0);
        $done = (int) ($p['loaded'] ?? 0);
        if ($total <= 0 || $done >= $total) {
            return null;
        }

        return ['label' => $mode['label'], 'name' => $last['name'], 'done' => $done, 'total' => $total, 'pct' => (int) round($done / $total * 100)];
    }

    /** Called by the scan screen once it shows. */
    public function loadExtras(): void
    {
        $this->extrasReady = true;
    }

    public function toggleFinished(): void
    {
        $this->showFinished = ! $this->showFinished;
    }

    /**
     * Containers or trips for a scan, with progress. Started ones first, then not started;
     * finished (100%) and closed ones are marked so the list can hide them.
     */
    public function choiceList(string $modeKey): Collection
    {
        $station = $this->station(null, $modeKey);
        if (! $station) {
            return collect();
        }

        $choices = $station->appChoices()->values();
        // one database question for all of them when the scan can do that
        $many = method_exists($station, 'progressMany') ? $station->progressMany($choices->pluck('id')->all()) : null;

        return $choices->map(function (array $c, int $i) use ($modeKey, $many) {
            $p = $many !== null ? ($many[$c['id']] ?? ['loaded' => 0, 'total' => 0]) : $this->station($c['id'], $modeKey)->progress();
            $done = (int) ($p['loaded'] ?? 0);
            $total = (int) ($p['total'] ?? 0);

            return $c + [
                'done' => $done, 'total' => $total, 'order' => $i,
                'finished' => ! ($c['active'] ?? true) || ($total > 0 && $done >= $total),
            ];
        })->sortBy(fn ($c) => in_array($modeKey, ['load', 'hub_load'], true) && isset($c['leaves'])
            // Part 69: Load truck · leaving first (today and late ones on top), finished last
            ? [$c['finished'] ? 2 : 0, $c['leaves'], $c['order']]
            : [$c['finished'] ? 2 : ($c['done'] > 0 ? 0 : 1), $c['order']])->values();
    }

    /** "2 waiting" for each scan on the start screen (kept for a minute). */
    protected function waitingCounts(): array
    {
        $user = Auth::user();

        return cache()->remember('scan-app.waiting.'.$user?->id, 60, fn () => collect(array_keys($this->modes()))
            ->mapWithKeys(fn ($key) => [$key => $this->choiceList($key)->where('finished', false)->count()])->all());
    }

    // ------------------------------------------------------------------ Part 138 (board 164b): alert before leaving, and on Home

    /** Warehouse unload with receiving started and boxes not scanned: ask first (the unload screen stays as it is). */
    protected function askBeforeLeaving(string $to): bool
    {
        if ($this->mode !== 'wh_unload' || $this->screen !== 'scan' || ! $this->choice) {
            return false;
        }
        try {
            $t = \App\Models\Whdeliverylog::find($this->choice);
            if (! $t || ! \App\Support\Transfers\NotScanned::started($t)) {
                return false;
            }
            $open = \App\Support\Transfers\NotScanned::open($t);
        } catch (\Throwable $e) {
            report($e);

            return false;
        }
        if ($open->isEmpty()) {
            return false;
        }
        $this->leaveAsk = ['to' => $to, 'n' => $open->count(),
            'boxes' => $open->take(4)->map(fn ($r) => $r['box'].($r['section'] ? ' ('.$r['section']['code'].')' : ''))->all()];

        return true;
    }

    public function keepScanning(): void
    {
        $this->leaveAsk = null;
    }

    public function leaveSeeList(): void
    {
        $id = $this->choice;
        $this->back(true);
        $this->openNotScanned((int) $id);
    }

    public function leaveAnyway(): void
    {
        $to = $this->leaveAsk['to'] ?? 'back';
        $to === 'finish' ? $this->finish(true) : $this->back(true);
    }

    /** Home banner: open the not-scanned page of that trip. */
    public function openNotScannedHome(int $id): void
    {
        $this->open('wh_unload');
        $this->openNotScanned($id);
    }

    // ------------------------------------------------------------------ Part 137 (board 164): not scanned, outside the unload screen

    protected function nsTripModel(?int $id): ?\App\Models\Whdeliverylog
    {
        if ($this->mode !== 'wh_unload' || ! $id || ! $this->station()?->appChoices()->firstWhere('id', $id)) {
            return null;
        }

        return \App\Models\Whdeliverylog::find($id);
    }

    public function openNotScanned(int $id): void
    {
        $this->nsTrip = $this->nsTripModel($id)?->id;
    }

    public function closeNotScanned(): void
    {
        $this->nsTrip = null;
    }

    /** Found it: go to the unload screen of that trip (as it is) to scan it. */
    public function foundNotScanned(): void
    {
        $id = $this->nsTrip;
        $this->nsTrip = null;
        if ($id) {
            $this->pick($id);
        }
    }

    public function notOnTruck(int $rowId): void
    {
        $t = $this->nsTripModel($this->nsTrip);
        $row = $t ? \App\Models\Whtripinvoice::where('whdeliverylog_id', $t->id)->find($rowId) : null;
        if ($row && \App\Support\Transfers\NotScanned::notOnTruck($row, Auth::user())) {
            Notification::make()->title('Reported missing')->body('The warehouse that sent it sees it now.')->warning()->send();
        }
    }

    public function home(): void
    {
        $this->nsTrip = null;
        cache()->forget('scan-app.waiting.'.Auth::id());
        cache()->forget('scan-app.sort-n.'.Auth::id()); // Part 130
        cache()->forget('scan-app.pickup-n.'.Auth::id());
        $this->reset('mode', 'choice', 'returned');
        $this->homeReady = false;
        $this->screen = 'home';
        $this->clearResult();
    }

    public function back(bool $sure = false): void
    {
        if (! $sure && $this->askBeforeLeaving('back')) {
            return;
        }
        $this->leaveAsk = null;
        $this->screen = 'pick';
        $this->choice = null;
        $this->clearResult();
    }

    public function finish(bool $sure = false): void
    {
        if (! $sure && $this->askBeforeLeaving('finish')) {
            return;
        }
        $this->leaveAsk = null;
        $this->screen = 'done';
        $this->clearResult();
    }

    public function dismiss(): void
    {
        if ($this->photoMissing()) {
            $this->photoNag++;
            $this->dispatch('scan-app-result', status: 'danger');

            return;
        }
        $this->clearResult();
    }

    // ------------------------------------------------------------------ Part 61: required photo

    public function photoRequired(): bool
    {
        $step = $this->photoStep();

        return $step !== null && PhotoSetting::current()->requires($step);
    }

    /** The box on the card still has no photo, and Photo settings say one is required. */
    public function photoMissing(): bool
    {
        if (! $this->needPhoto) {
            return false;
        }
        $step = $this->photoStep();
        if ($step && BoxPhoto::where('invoice_id', $this->needPhoto)->where('step', $step)->where('created_at', '>=', now()->subHours(12))->exists()) {
            $this->needPhoto = null;

            return false;
        }

        return true;
    }

    /** The phone queued a photo of this box (it uploads in the back): the next box can be scanned. */
    public function photoQueued(int $invoiceId): void
    {
        if ($this->needPhoto === $invoiceId) {
            $this->needPhoto = null;
        }
    }

    // ------------------------------------------------------------------ Part 66: put on hold from the phone

    /** The hold types this person may use (a consolidator's hold is put by the Admin). */
    public function holdTypes(): \Illuminate\Support\Collection
    {
        return \App\Support\Boxes\Holds::types()->reject(fn ($t) => $t->asked_by === 'consolidator');
    }

    public function openHold(): void
    {
        if (! $this->invoiceId || ! \App\Support\Boxes\Holds::ready() || \App\Support\Boxes\Holds::of($this->invoiceId) || $this->holdTypes()->isEmpty()) {
            return;
        }
        $this->holdOpen = true;
        $this->labelOpen = false;
        $this->holdType = $this->holdTypes()->first()?->id;
        $this->reset('holdUntil', 'holdNote', 'holdPhotos', 'holdShot');
        $this->resetErrorBag();
        $this->dispatch('ds-scanner', paused: true);
    }

    public function cancelHold(): void
    {
        $this->holdOpen = false;
        $this->reset('holdPhotos');
        $this->dispatch('ds-scanner', paused: false);
    }

    public function addHoldShot(): void
    {
        if (! $this->holdShot) {
            return;
        }
        $this->validate(['holdShot' => 'image|max:8192'], [], ['holdShot' => 'photo']);
        if (count($this->holdPhotos) < 5) {
            $this->holdPhotos[] = $this->holdShot;
        }
        $this->holdShot = null;
        $this->resetErrorBag('holdPhotos');
    }

    public function removeHoldPhoto(int $i): void
    {
        unset($this->holdPhotos[$i]);
        $this->holdPhotos = array_values($this->holdPhotos);
    }

    public function saveHold(): void
    {
        $box = $this->holdOpen && $this->invoiceId ? Invoice::find($this->invoiceId) : null;
        $type = $this->holdTypes()->firstWhere('id', $this->holdType);
        if (! $box) {
            $this->holdOpen = false;

            return;
        }
        $this->validate([
            'holdType' => 'required',
            'holdUntil' => 'nullable|date|after_or_equal:today',
            'holdPhotos' => 'required|array|min:1|max:5',
            'holdPhotos.*' => 'image|max:8192',
        ], ['holdPhotos.required' => 'Take at least 1 photo.', 'holdPhotos.min' => 'Take at least 1 photo.']);
        if (! $type) {
            $this->addError('holdType', 'Choose why it is on hold.');

            return;
        }
        $paths = collect($this->holdPhotos)->map(fn ($f) => $f->store('invoiceissue-attachments', 'public'))->filter()->values()->all();
        $made = \App\Support\Boxes\Holds::put($box, $type, Auth::user(), $this->holdUntil ?: null, trim($this->holdNote), $paths, true, $type->asked_by === 'customer');
        $this->holdOpen = false;
        $this->reset('holdPhotos');
        $hold = $made->first();
        $atHub = $this->mode !== 'unload';
        $this->message = ($atHub ? 'ON HOLD · keep it at the hub. ' : 'ON HOLD · put it in H. ').($hold ? \App\Support\Boxes\Holds::line($hold) : '');
        $this->route = $atHub ? null : ['kind' => 'check', 'code' => \App\Support\Boxes\Holds::SECTION, 'name' => 'On hold · put it in H', 'color' => '#8a5a00', 'why' => $made->count() > 1 ? 'All '.$made->count().' boxes of this customer are on hold' : null];
        $this->dispatch('ds-voice', text: $atHub ? 'On hold, keep it here.' : 'H. On hold.');
        $this->dispatch('ds-scanner', paused: false);
    }

    // ------------------------------------------------------------------ Part 61: Box says different

    public function openLabel(): void
    {
        if ($this->mode !== 'unload' || $this->status !== 'success' || ! $this->invoiceId || ! \App\Support\Boxes\LabelChecks::ready()) {
            return;
        }
        $this->labelOpen = true;
        $this->labelKind = 'place';
        $this->labelName = '';
        $this->labelCity = '';
        $this->labelProvince = '';
        $this->resetErrorBag();
        $this->dispatch('ds-scanner', paused: true);
    }

    public function cancelLabel(): void
    {
        $this->labelOpen = false;
        $this->dispatch('ds-scanner', paused: false);
    }

    public function setLabelKind(string $kind): void
    {
        $this->labelKind = in_array($kind, ['name', 'place', 'both'], true) ? $kind : 'place';
    }

    public function saveLabel(): void
    {
        $box = $this->labelOpen && $this->invoiceId ? Invoice::find($this->invoiceId) : null;
        if (! $box) {
            $this->labelOpen = false;

            return;
        }
        $name = $this->labelKind !== 'place';
        $place = $this->labelKind !== 'name';
        $this->validate([
            'labelName' => $name ? 'required|string|max:120' : 'nullable',
            'labelCity' => $place ? 'required_without:labelProvince|nullable|string|max:120' : 'nullable',
            'labelProvince' => $place ? 'required_without:labelCity|nullable|string|max:120' : 'nullable',
        ], [
            'labelName.required' => 'Type the name on the box.',
            'labelCity.required_without' => 'Type the city or the province on the box.',
            'labelProvince.required_without' => 'Type the city or the province on the box.',
        ]);
        [$row, $sec] = \App\Support\Boxes\LabelChecks::report($box, $this->labelKind, $this->labelName, $this->labelCity, $this->labelProvince, Auth::user());
        $this->labelOpen = false;
        $this->labelSent = true;
        $this->route = $sec
            ? ['kind' => 'area', 'code' => $sec->code, 'name' => $sec->name, 'color' => $sec->color, 'why' => 'Box says '.\App\Support\Boxes\LabelChecks::saysText($row).($row->boxes > 1 ? ' · the other '.($row->boxes - 1).' '.str('box')->plural($row->boxes - 1).' with this number also go here' : '').' · office told']
            : null;
        $this->message = 'Box says different · office told';
        $s = \App\Support\Voice\Voice::forUser(Auth::user());
        if ($sec && \App\Support\Voice\Voice::speaks($s, 'unload')) {
            $this->dispatch('ds-voice', text: \App\Support\Voice\Voice::sectionWords(['code' => $sec->code, 'kind' => 'area', 'name' => null], ['names' => false] + $s, $s['lang'] === 'tl').($s['lang'] === 'tl' ? ', alam na ng office' : ', office told'));
        }
        $this->dispatch('ds-scanner', paused: false);
        $this->dispatch('scan-app-result', status: 'warning');
    }

    protected function clearResult(): void
    {
        $this->reset('status', 'message', 'invoiceId', 'missing', 'condition', 'note', 'boxPhoto', 'early', 'spot', 'route', 'setInfo', 'wrongHub', 'bypass', 'hubTrip', 'pickResult', 'which', 'needPhoto', 'labelOpen', 'labelSent', 'holdOpen', 'holdPhotos', 'addPhoto', 'unmOpen', 'unmPhotos', 'unmShot', 'unmNote');
    }

    /** Board 58: two boxes with the scanned number still to do: ['code' => …, 'options' => [id, name, place, sender]]. */
    public ?array $which = null;

    /** Which one? → the receiver was tapped: scan that exact box. */
    public function chooseBox(int $id): void
    {
        $w = $this->which;
        if (! $w || ! collect($w['options'] ?? [])->contains('id', $id)) {
            return;
        }
        $this->runScan($w['code'], false, $id);
    }

    /** Which one? → Not this box. */
    public function skipBox(): void
    {
        $this->clearResult();
    }

    /** The box on the result card, when it has this number (two boxes can share one). */
    protected function boxShown(string $code): ?int
    {
        return $this->invoiceId && Invoice::whereKey($this->invoiceId)->value('invoice') === $code ? $this->invoiceId : null;
    }

    /** Called by the camera or the typed box number. */
    public function scan(string $code): void
    {
        $this->runScan($code);
    }

    /** Trip rules: the reason buttons (or "Ask the office") after "load it anyway". */
    public ?array $bypass = null;

    /** A city top-up the crew said no to (trip id => true). */
    public array $topUpSkipped = [];

    protected function bypassCtx(string $code): array
    {
        $kind = in_array($this->mode, ['wh_load'], true) ? 'transfer' : 'delivery';
        $model = $kind === 'transfer' ? Whdeliverylog::class : Deliverylog::class;

        return ['kind' => $kind, 'trip_id' => $this->choice, 'trip_number' => $this->choice ? $model::whereKey($this->choice)->value('trip_number') : null,
            'invoice_id' => $this->boxShown($code) ?? \App\Support\Boxes\SameNumber::best($code)?->id, 'box' => $code];
    }

    /** After "too early", "wrong hub", "other city" or "truck full": load that box anyway (with a reason, or ask the office). */
    public function loadAnyway(): void
    {
        $code = $this->early['code'] ?? $this->wrongHub['code'] ?? null;
        if (! $code) {
            return;
        }
        $rule = TripRules::ruleOf($this->early, $this->wrongHub);
        $ctx = $this->bypassCtx($code);
        $need = TripRules::need($rule, Auth::user(), $ctx['trip_id'], $ctx['invoice_id']);
        if ($need === 'free') {
            $this->runScan($code, true);

            return;
        }
        $this->bypass = ['rule' => $rule, 'code' => $code, 'need' => $need, 'title' => TripRules::RULES[$rule][0]];
    }

    public function bypassWith(string $reason): void
    {
        if (! $this->bypass || $this->bypass['need'] !== 'reason' || ! in_array($reason, TripRules::reasons(), true)) {
            return;
        }
        $b = $this->bypass;
        TripRules::record($b['rule'], Auth::user(), $reason, $this->bypassCtx($b['code']));
        $this->bypass = null;
        $this->runScan($b['code'], true);
    }

    public function askOffice(): void
    {
        if (! $this->bypass) {
            return;
        }
        $b = $this->bypass;
        TripRules::ask($b['rule'], Auth::user(), null, $this->bypassCtx($b['code']));
        $this->clearResult();
        $this->status = 'warning';
        $this->message = "Asked the office about {$b['code']}. Keep it aside: when they approve, scan it again.";
    }

    public function cancelBypass(): void
    {
        $this->bypass = null;
    }

    /** City top-up at loading: add the suggested city to the trip. */
    public function cityTopUpAdd(string $key): void
    {
        $station = $this->station();
        if ($this->mode === 'load' && $station && method_exists($station, 'addTopUpCity')) {
            $station->data['deliverylog_id'] = $this->choice;
            $station->addTopUpCity($key);
        }
    }

    public function cityTopUpSkip(): void
    {
        $this->topUpSkipped[(int) $this->choice] = true;
    }

    // ------------------------------------------------------------------ sections, truck waiting, sets

    /** Partner hub unload: Add anyway to the full trip (space is an estimate). */
    public function hubAnyway(): void
    {
        $station = $this->station();
        if (! $this->hubTrip || ! $station || ! method_exists($station, 'hubAnyway')) {
            return;
        }
        $station->hubTrip = $this->hubTrip;
        $station->hubAnyway();
        $this->hubTrip = $station->hubTrip;
    }

    /** Unload: take the box off the waiting truck and keep it in its section. */
    public function putInSection(): void
    {
        $station = $this->station();
        if ($this->mode !== 'unload' || ! $this->invoiceId || ! $station || ! method_exists($station, 'putInSection') || ! $station->putInSection($this->invoiceId)) {
            return;
        }
        $this->route = $station->route;
        $this->message = $station->lastMessage;
    }

    /** Unload: put the box on a spot of its section, or Skip (spots are optional, board 50). */
    public function setSpot(?int $spotId = null): void
    {
        $station = $this->station();
        if ($this->mode !== 'unload' || ! $this->invoiceId || ! $station || ! method_exists($station, 'setSpot') || ! $station->setSpot($this->invoiceId, $spotId)) {
            return;
        }
        $this->route = $station->route;
        $this->message = $station->lastMessage;
    }

    /** Unload, TRUCK screen: bring another box of the customer from its section onto the truck too. */
    public function addSetBox(int $boxId): void
    {
        $station = $this->station();
        if ($this->mode !== 'unload' || ! $this->invoiceId || ! $station || ! method_exists($station, 'addSetBox')) {
            return;
        }
        $code = $station->addSetBox($this->invoiceId, $boxId);
        if (! $code) {
            Notification::make()->title('That box cannot go on the truck now (it is on another trip or not in this warehouse).')->warning()->send();

            return;
        }
        $this->setInfo = $station->setInfo;
        Notification::make()->title($code.' added to the truck: bring it and scan it at the truck door (Load transfer truck).')->success()->send();
    }

    /** Load truck, Done screen: room left on the truck, add a waiting box to this trip. */
    public function topUpAdd(int $invoiceId): void
    {
        $station = $this->station();
        if ($this->mode !== 'load' || ! $station || ! $station->appChoices()->contains('id', $this->choice)) {
            return;
        }
        $trip = Deliverylog::with('truck')->find($this->choice);
        if (! $trip || ! TruckSpace::topUp($trip)['boxes']->contains('id', $invoiceId)) {
            Notification::make()->title('That box does not fit or is not free any more.')->warning()->send();

            return;
        }
        try {
            app(TripAssignment::class)->addToDeliveryTrip($trip, Invoice::whereKey($invoiceId)->get());
        } catch (\DomainException $e) {
            Notification::make()->title($e->getMessage())->warning()->send();

            return;
        }
        Notification::make()->title(Invoice::whereKey($invoiceId)->value('invoice').' added to trip '.$trip->trip_number.': scan it onto the truck')->success()->send();
        $this->pick($this->choice);
    }

    /** Count a section, Done screen: close the count. */
    public function closeCount(): void
    {
        $station = $this->station();
        if (in_array($this->mode, ['count', 'hub_count'], true) && $station && method_exists($station, 'closeCount') && ($r = $station->closeCount())) {
            cache()->forget('scan-app.waiting.'.Auth::id());
            Notification::make()->title('Count closed: '.$r['found'].' found, '.count($r['missing']).' missing'.($r['moved'] ? ', '.$r['moved'].' moved in' : ''))->success()->send();
            $this->home();
        }
    }

    /** Receive truck / Receive container, Done screen: boxes not scanned get a Missing box issue. */
    public function finishReceiving(): void
    {
        $station = $this->station();
        if (! $station || ! method_exists($station, 'finishReceiving')) {
            return;
        }
        $made = $station->finishReceiving();
        if ($made === null) {
            return;
        }
        cache()->forget('scan-app.waiting.'.Auth::id());
        Notification::make()->title('Received')->body($made ? $made.' missing '.str('box')->plural($made).': a Missing box issue was opened for each.' : 'Every box arrived.')->success()->send();
        $this->home();
    }

    /** Load truck, Done screen: why a box of a customer's set stays behind. */
    public function splitReason(int $invoiceId, string $reason): void
    {
        $station = $this->station();
        if ($station && method_exists($station, 'recordSplit')) {
            $station->recordSplit($invoiceId, $reason);
        }
    }

    protected function runScan(string $code, bool $force = false, ?int $pin = null): void
    {
        $station = $this->station();
        if (! $station || ! $this->choice || $this->screen !== 'scan') {
            return;
        }
        // Part 61: a photo is required, and the box on the card has none yet
        if ($this->photoMissing()) {
            $this->photoNag++;
            $this->dispatch('scan-app-result', status: 'danger');

            return;
        }
        $this->labelOpen = false;
        // load anyway after a pick: the same box again, not a new Which one?
        $pin ??= $force ? $this->boxShown(\App\Support\InvoiceLookup::normalize($code)) : null;

        if ($force && property_exists($station, 'forceLoad')) {
            $station->forceLoad = true;
        }
        $pin ? $station->scanPinned($code, $pin) : $station->scan($code);
        session()->forget('filament.notifications'); // this screen shows its own result

        $this->clearResult();
        $this->unmDone = null;
        $this->status = $station->lastStatus;
        $this->message = $station->lastMessage;
        $this->invoiceId = $station->lastInvoiceId;
        $this->missing = property_exists($station, 'missingCode') ? $station->missingCode : null;
        if (property_exists($station, 'returnedCount')) {
            $this->returned = $station->returnedCount;
        }
        $this->early = property_exists($station, 'early') ? $station->early : null;
        $this->spot = property_exists($station, 'spot') ? $station->spot : null;
        $this->route = property_exists($station, 'route') ? $station->route : null;
        $this->setInfo = property_exists($station, 'setInfo') ? $station->setInfo : null;
        $this->wrongHub = property_exists($station, 'wrongHub') ? $station->wrongHub : null;
        $this->hubTrip = property_exists($station, 'hubTrip') ? $station->hubTrip : null;
        $this->pickResult = property_exists($station, 'pick') ? $station->pick : null;
        $this->which = $station->which ?? null;
        if ($this->which) {
            $this->status = 'which';
            $this->dispatch('scan-app-result', status: 'which');

            return;
        }
        if ($this->mode === 'pick') {
            $this->pickSeq++;
        }
        // Part 62: say it ("C B, Cebu", "Loaded", "Already scanned")
        if (method_exists($station, 'voiceText') && ($text = $station->voiceText())) {
            $this->dispatch('ds-voice', text: $text);
        }

        // Part 78 (board 117): already verified (the phone hung, no photo): may add a photo now, not counted again
        if ($this->status === 'warning' && $this->mode === 'unload' && $this->invoiceId && $this->photosOn()
            && ($v = Invoice::query()->whereKey($this->invoiceId)->first(['id', 'is_verified', 'verified_at'])) && $v->is_verified
            && $v->verified_at && \Illuminate\Support\Carbon::parse($v->verified_at)->gte(now()->subDays(3))) {
            $this->addPhoto = true;
            $ok = collect(session('scan-app.photo-ok', []))->filter(fn ($x) => ($x['at'] ?? 0) > now()->subHours(2)->timestamp)->take(-40)->all();
            $ok[$this->invoiceId] = ['mode' => $this->mode, 'choice' => $this->choice, 'at' => now()->timestamp, 'later' => true];
            session(['scan-app.photo-ok' => $ok]);
        }

        if ($this->status === 'success') {
            $this->needPhoto = $this->invoiceId && $this->photoRequired() ? $this->invoiceId : null;
            if ($this->invoiceId && $this->photosOn()) {
                // photos of this box may be sent in the back (ScanPhotoController) for a while
                $ok = collect(session('scan-app.photo-ok', []))->filter(fn ($v) => ($v['at'] ?? 0) > now()->subHours(2)->timestamp)->take(-40)->all();
                $ok[$this->invoiceId] = ['mode' => $this->mode, 'choice' => $this->choice, 'at' => now()->timestamp];
                session(['scan-app.photo-ok' => $ok]);
            }
            $this->sessionScans++;
            $key = 'scan-app.today.'.now()->toDateString();
            session([$key => session($key, 0) + 1]);
        }

        $this->dispatch('scan-app-result', status: $this->status);
    }

    // ------------------------------------------------------------------ photos

    protected function photoStep(): ?string
    {
        return $this->station()?->photoStep();
    }

    public function photosOn(): bool
    {
        $step = $this->photoStep();

        return $step !== null && PhotoSetting::current()->allows($step);
    }

    public function setCondition(?string $condition): void
    {
        $this->condition = array_key_exists((string) $condition, BoxPhoto::CONDITIONS) ? $condition : null;
    }

    public function saveBoxPhoto(): void
    {
        $invoice = $this->status === 'success' && $this->invoiceId ? Invoice::find($this->invoiceId) : null;
        if (! $invoice || ! $this->photosOn()) {
            $this->reset('boxPhoto');

            return;
        }

        $this->validate(['boxPhoto' => 'required|image|max:12288'], ['boxPhoto.image' => 'That file is not a photo.']);

        $station = $this->station();
        BoxPhotos::store($this->boxPhoto, $station->photoStep(), $invoice, $station->photoContext(), Auth::user(), $this->condition, $this->note ?: null);
        $this->reset('boxPhoto');
        $this->photoQueued($invoice->id);
    }

    /** Photos of the last box at this step. */
    public function shots(): Collection
    {
        $step = $this->photoStep();

        return $this->invoiceId && $step
            ? BoxPhoto::where('invoice_id', $this->invoiceId)->where('step', $step)->orderBy('id')->get()
            : collect();
    }

    // ------------------------------------------------------------------ wrong box

    /** Old modal kept for anyone who opens it; the phone now uses the sheet below (Part 78). */
    public function unmanifestedAction(): Action
    {
        return Action::make('unmanifested')
            ->label('Record as unmanifested')
            ->modalHeading(fn () => "Unmanifested box {$this->missing}")
            ->modalDescription('This box is in the container but not on its manifest. Take a photo and add a note.')
            ->schema([
                FileUpload::make('attachment_pic')->label('Photo')->image()->disk('public')->directory(fn () => \App\Support\Photos\Storage\PhotoFolders::dir('unmanifested'))->visibility('private')->required(),
                Textarea::make('remarks')->label('Notes')->rows(3),
            ])
            ->visible(fn () => filled($this->missing) && $this->mode === 'unload')
            ->action(function (array $data): void {
                $this->recordUnmanifested((array) ($data['attachment_pic'] ?? []), $data['remarks'] ?? null);
            });
    }

    // ------------------------------------------------------------------ Part 78 (board 117): unmanifested with the big camera

    public function openUnm(): void
    {
        if (filled($this->missing) && $this->mode === 'unload') {
            $this->unmOpen = true;
            $this->unmDone = null;
        }
    }

    public function addUnmShot(): void
    {
        if (! $this->unmShot) {
            return;
        }
        $this->validate(['unmShot' => 'image|max:12288'], [], ['unmShot' => 'photo']);
        if (count($this->unmPhotos) < 8) {
            $this->unmPhotos[] = $this->unmShot;
        }
        $this->unmShot = null;
        $this->resetErrorBag('unmPhotos');
    }

    public function removeUnmPhoto(int $i): void
    {
        unset($this->unmPhotos[$i]);
        $this->unmPhotos = array_values($this->unmPhotos);
    }

    public function saveUnm(): void
    {
        if (! filled($this->missing) || $this->mode !== 'unload') {
            return;
        }
        if (! $this->unmPhotos) {
            $this->addError('unmPhotos', 'Take at least one photo (the label first).');

            return;
        }
        $this->validate(['unmPhotos.*' => 'image|max:12288', 'unmNote' => 'nullable|string|max:500'], [], ['unmPhotos.*' => 'photo']);
        $dir = \App\Support\Photos\Storage\PhotoFolders::dir('unmanifested');
        $paths = [];
        foreach ($this->unmPhotos as $f) {
            $paths[] = $f->store($dir, 'public');
        }
        $this->recordUnmanifested($paths, $this->unmNote ?: null);
    }

    protected function recordUnmanifested(array $paths, ?string $note): void
    {
        $container = \App\Models\Container::query()->find($this->choice);
        $row = Unmanifested::create(array_filter([
            'invoice' => $this->missing,
            'container_id' => $this->choice,
            'attachment_pic' => array_values($paths) ?: null,
            'remarks' => $note,
            'consolidator_id' => \Illuminate\Support\Facades\Schema::hasColumn('unmanifesteds', 'consolidator_id') ? ($container?->consolidator_id ?: null) : null,
            'user_id' => \Illuminate\Support\Facades\Schema::hasColumn('unmanifesteds', 'user_id') ? Auth::id() : null,
        ], fn ($v) => $v !== null));
        $mail = null;
        try {
            $mail = \App\Support\Mail\DamageEmails::queueUnmanifested($row);
        } catch (\Throwable $e) {
            report($e);
        }
        $done = "✓ Unmanifested {$this->missing} recorded · ".count($paths).' '.\Illuminate\Support\Str::plural('photo', count($paths));
        $this->clearResult();
        $this->unmDone = $done.'|'.($mail ? (string) \App\Support\Mail\DamageEmails::pendingLine($mail) : '');
        Notification::make()->title($done)->success()->send();
    }

    // ------------------------------------------------------------------ view

    protected function getViewData(): array
    {
        $user = Auth::user();
        $modes = $this->modes();
        $mode = $this->mode();

        $choices = collect();
        $finishedCount = 0;
        if ($this->screen === 'pick' && $mode) {
            $all = $this->choiceList($this->mode);
            $finishedCount = $all->where('finished', true)->count();
            $choices = $this->showFinished ? $all : $all->where('finished', false)->values();
        }

        $progress = ['loaded' => 0, 'total' => 0];
        $target = null;
        $loadNext = null;
        $team = [];
        $trucks = [];
        $openSets = [];
        $countResult = null;
        $receiveResult = null;
        $topUp = null;
        if (in_array($this->screen, ['scan', 'done'], true) && $mode && $this->choice) {
            $station = $this->station();
            $progress = $station->progress();
            $target = ($this->targetInfo['id'] ?? null) === $this->choice ? $this->targetInfo : $station->appChoices()->firstWhere('id', $this->choice);
            $extras = $this->extrasReady || $this->screen === 'done';
            $loadNext = $extras && $this->screen === 'scan' && method_exists($station, 'loadNext') ? $station->loadNext() : null;
            $team = $extras && method_exists($station, 'team') ? $station->team() : [];
            $hubCounts = $this->mode === 'load' && method_exists($station, 'hubCounts') ? $station->hubCounts() : null;
            $pickGroups = $this->mode === 'pick' && $this->screen === 'scan' ? $station->groups() : [];
            $trucks = $extras && $this->mode === 'unload' && method_exists($station, 'truckStatus') ? $station->truckStatus() : [];
            $openSets = $this->screen === 'done' && method_exists($station, 'openSets') ? $station->openSets() : [];
            $countResult = $this->screen === 'done' && method_exists($station, 'countResult') ? $station->countResult() : null;
            $receiveResult = $this->screen === 'done' && method_exists($station, 'receiveResult') ? $station->receiveResult() : null;
            // Box sizes: space on the truck while loading (a big box takes more).
            if ($extras && in_array($this->mode, ['load', 'hub_load'], true) && BoxSizes::on() && ($trip = Deliverylog::with('truck')->find($this->choice))) {
                $space = BoxSizes::tripSpace($trip, $this->mode === 'hub_load');
                if ($this->screen === 'done' && $this->mode === 'load' && ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total']) {
                    $topUp = TruckSpace::topUp($trip);
                }
            }
        }

        $todayPhotos = BoxPhoto::where('user_id', $user?->id)->whereDate('taken_at', today());

        return [
            'modes' => $modes,
            'def' => $mode,
            'place' => ScanModes::place($user),
            'firstName' => $user?->first_name ?: 'there',
            'initials' => mb_strtoupper(mb_substr($user?->first_name ?? '', 0, 1).mb_substr($user?->last_name ?? '', 0, 1)) ?: '·',
            'greeting' => now()->hour < 12 ? 'Good morning' : (now()->hour < 18 ? 'Good afternoon' : 'Good evening'),
            'today' => [
                'scans' => (int) session('scan-app.today.'.now()->toDateString(), 0),
                'photos' => (clone $todayPhotos)->count(),
                'problems' => (clone $todayPhotos)->whereIn('condition', ['damaged', 'wet', 'open'])->distinct()->count('invoice_id'),
            ],
            'choices' => $choices,
            // Part 138: trips arriving here with boxes not scanned (Home banner)
            'nsHome' => $this->screen === 'home' && $this->homeReady && isset($modes['wh_unload']) ? \App\Support\Transfers\NotScanned::forWarehouse($user?->warehouse_id) : [],
            // Part 137: the not-scanned page (Warehouse unload)
            'nsRows' => $this->nsTrip && ($nsT = $this->nsTripModel($this->nsTrip)) ? \App\Support\Transfers\NotScanned::rows($nsT) : null,
            'nsName' => $this->nsTrip ? ($choices->firstWhere('id', $this->nsTrip)['name'] ?? null) : null,
            'finishedCount' => $finishedCount,
            'waiting' => $this->screen === 'home' && $this->homeReady ? $this->waitingCounts() : [],
            'resume' => $this->screen === 'home' && $this->homeReady ? $this->resume() : null,
            'homeReady' => $this->homeReady,
            'progress' => $progress,
            'target' => $target,
            'loadNext' => $loadNext,
            'team' => $team,
            'hubCounts' => $hubCounts ?? null,
            'trucks' => $trucks,
            'openSets' => $openSets,
            'countResult' => $countResult,
            'receiveResult' => $receiveResult,
            'topUp' => $topUp,
            'extrasReady' => $this->extrasReady || $this->screen !== 'scan',
            'paused' => $this->screen === 'scan' && $this->mode !== 'pick' && (($this->status !== null && ($this->status !== 'success' || $this->photosOn())) || $this->bypass !== null),
            'cityTopUp' => $this->extrasReady && $this->mode === 'load' && $this->choice && empty($this->topUpSkipped[(int) $this->choice]) && ($st = $this->station()) && method_exists($st, 'cityTopUp')
                ? (function () use ($st) {
                    $st->data['deliverylog_id'] = $this->choice;

                    return $st->cityTopUp();
                })() : null,
            'bypassReasons' => TripRules::reasons(),
            'noReason' => collect($openSets)->filter(fn ($o) => collect($o['missing'])->contains(fn ($m) => ! $m['reason']))->count(),
            'splitReasons' => SetSplit::REASONS,
            'box' => $box = ($this->invoiceId ? Invoice::find($this->invoiceId) : null),
            'space' => $space ?? null,
            'pickGroups' => $pickGroups ?? [],
            'boxSize' => $box && BoxSizes::on() ? ['name' => BoxSizes::nameOfType($box->boxtype), 'space' => BoxSizes::spaceOf($box->boxtype)] : null,
            'conditions' => BoxPhoto::CONDITIONS,
            'shots' => $this->status === 'success' || $this->addPhoto ? $this->shots() : collect(),
            ...$this->aiPhotoFlag(),
        ];
    }

    /** AI photo check: the newest photo of this person that the AI thinks looks damaged while they marked it Good. */
    protected function aiPhotoFlag(): array
    {
        if ($this->screen !== 'scan' || ! Ai::switchedOn('photo_check')) {
            return ['aiFlag' => null, 'aiPending' => false];
        }
        $mine = AiPhotoCheck::where('source', 'scan')
            ->whereIn('box_photo_id', BoxPhoto::where('user_id', Auth::id())->where('taken_at', '>=', now()->subMinutes(20))->select('id'));

        return [
            'aiFlag' => (clone $mine)->where('flagged', true)->whereNull('decision')
                ->where(fn ($q) => $q->whereNull('worker_said')->orWhere('worker_said', 'good'))->latest('id')->first(),
            'aiPending' => (clone $mine)->whereNull('checked_at')->where('created_at', '>=', now()->subMinutes(3))->exists(),
        ];
    }

    public function aiFlagAnswer(int $id, bool $damaged): void
    {
        $check = AiPhotoCheck::whereIn('box_photo_id', BoxPhoto::where('user_id', Auth::id())->select('id'))->find($id);
        if (! $check || $check->decision) {
            return;
        }
        if ($damaged) {
            BoxPhoto::whereKey($check->box_photo_id)->update(['condition' => $check->verdict === 'wet' ? 'wet' : ($check->verdict === 'open' ? 'open' : 'damaged')]);
            PhotoCheck::confirm($check, Auth::user());
        } else {
            PhotoCheck::dismiss($check, Auth::user());
        }
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/Transfers/NotScanned.php
mkdir -p 'app/Support/Transfers'
cat > 'app/Support/Transfers/NotScanned.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Transfers;

use App\Models\Boxes\BoxEvent;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\BoxEvents;
use App\Support\Boxes\Sections;
use Filament\Notifications\Notification;
use Illuminate\Support\Collection;

/**
 * Part 137 (board 164): boxes loaded on a warehouse transfer but not scanned at the warehouse it goes to.
 * Shown in the Scan app (Warehouse unload › trip card › "N not scanned") outside the unload screen, which stays as it is.
 * "Not on the truck" writes the box history and tells the warehouse that sent it.
 */
class NotScanned
{
    public const TITLE = 'Not on the truck';

    /** @return Collection<int, array{id: int, box: string, invoice_id: int, section: ?array, loaded: ?string, reported: bool}> */
    public static function rows(Whdeliverylog $t, int $limit = 300): Collection
    {
        $rows = Whtripinvoice::with('invoice:id,invoice,receiver_city,receiver_province,warehouse_id')
            ->where('whdeliverylog_id', $t->id)->where('is_loaded', true)
            ->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))
            ->orderBy('id')->limit($limit)->get();
        $reported = static::reported($t);

        return $rows->map(function ($r) use ($t, $reported) {
            $sec = $r->invoice ? Sections::forInvoice($r->invoice, (int) $t->warehouse_id) : null;

            return [
                'id' => (int) $r->id, 'box' => (string) ($r->invoice?->invoice ?? '—'), 'invoice_id' => (int) $r->invoice_id,
                'section' => $sec ? ['code' => $sec->code, 'color' => $sec->color] : null,
                'loaded' => $r->loaded_at ? \Illuminate\Support\Carbon::parse($r->loaded_at)->format('M j') : null,
                'reported' => isset($reported[(int) $r->invoice_id]),
            ];
        });
    }

    /** @return array<int, string> invoice id => who reported it ("Not on the truck · reported by Tarlac …") */
    public static function reported(Whdeliverylog $t): array
    {
        return BoxEvent::query()->where('ref_type', 'whtrip')->where('ref_id', $t->id)->where('title', 'like', static::TITLE.'%')
            ->pluck('title', 'invoice_id')->map(fn ($v) => (string) $v)->all();
    }

    /** Report one box as not on the truck: box history + a notification to the warehouse that sent it. */
    public static function notOnTruck(Whtripinvoice $row, ?User $by): bool
    {
        $t = Whdeliverylog::find($row->whdeliverylog_id);
        if (! $t || $row->is_unloaded || isset(static::reported($t)[(int) $row->invoice_id])) {
            return false;
        }
        $here = Warehouse::whereKey($t->warehouse_id)->value('name') ?? 'the warehouse';
        $box = $row->invoice?->invoice ?? \App\Models\Invoice::whereKey($row->invoice_id)->value('invoice');
        BoxEvents::log((int) $row->invoice_id, 'issue', static::TITLE.' · reported by '.$here.' · transfer trip '.$t->trip_number,
            ['user' => $by, 'result' => 'bad', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
        try {
            $to = User::query()->where('warehouse_id', $t->user_whid)->get();
            if ($to->isNotEmpty()) {
                Notification::make()->title('Trip '.$t->trip_number.': 1 box not on the truck')
                    ->body($box.' was loaded here but '.$here.' says it was not on the truck. Look for it here.')
                    ->warning()->sendToDatabase($to);
            }
        } catch (\Throwable $e) {
            report($e);
        }

        return true;
    }

    // ------------------------------------------------------------------ Part 138 (board 164b): alerts

    /** Boxes still not scanned and not reported (the ones to find). */
    public static function open(Whdeliverylog $t): Collection
    {
        return static::rows($t)->where('reported', false)->values();
    }

    /** Receiving started (a box scanned here) and boxes still open. */
    public static function started(Whdeliverylog $t): bool
    {
        return Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->exists();
    }

    /**
     * Trips arriving at a warehouse with receiving started and boxes still open, for the Scan app Home.
     * @return list<array{id: int, name: string, from: ?string, n: int}>
     */
    public static function forWarehouse(?int $warehouseId): array
    {
        if (! $warehouseId) {
            return [];
        }

        return \Illuminate\Support\Facades\Cache::remember('ns.home.'.$warehouseId, 60, function () use ($warehouseId) {
            $out = [];
            $trips = Whdeliverylog::query()->where('warehouse_id', $warehouseId)->where('is_active', true)
                ->whereHas('whtripinvoices', fn ($q) => $q->where('is_unloaded', true))
                ->whereHas('whtripinvoices', fn ($q) => $q->where('is_loaded', true)->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')))
                ->latest('id')->limit(10)->get();
            foreach ($trips as $t) {
                $n = static::open($t)->count();
                if ($n > 0) {
                    $out[] = ['id' => (int) $t->id, 'name' => 'Trip '.$t->trip_number, 'from' => Warehouse::whereKey($t->user_whid)->value('name'), 'n' => $n];
                }
            }

            return array_slice($out, 0, 3);
        });
    }

    public static function idleMinutes(): int
    {
        return (int) \App\Models\AppSetting::get('transfers.not_scanned_alert', 30);
    }

    /**
     * No box scanned for the minutes set and boxes still open: tell the last person who scanned and the office
     * of the warehouse (bell). Once per trip. Returns the trips told.
     */
    public static function alertIdle(): int
    {
        $min = static::idleMinutes();
        if ($min <= 0) {
            return 0;
        }
        $told = 0;
        $trips = Whdeliverylog::query()->where('is_active', true)
            ->whereHas('whtripinvoices', fn ($q) => $q->where('is_unloaded', true))
            ->whereHas('whtripinvoices', fn ($q) => $q->where('is_loaded', true)->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')))
            ->where('updated_at', '>=', now()->subDays(7))->get();
        foreach ($trips as $t) {
            $key = 'transfers.ns_alert.'.$t->id;
            if (\App\Models\AppSetting::get($key)) {
                continue;
            }
            $last = Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->max('updated_at');
            if (! $last || \Illuminate\Support\Carbon::parse($last)->gt(now()->subMinutes($min))) {
                continue;
            }
            $open = static::open($t);
            if ($open->isEmpty()) {
                continue;
            }
            $ids = Whtripinvoice::where('whdeliverylog_id', $t->id)->pluck('invoice_id');
            $scanner = BoxEvent::query()->where('step', 'wh_unload')->whereIn('invoice_id', $ids)->whereNotNull('user_id')->latest('id')->value('user_id');
            $to = User::query()->where(fn ($q) => $q->whereKey($scanner ?: 0)
                ->orWhere(fn ($w) => $w->where('warehouse_id', $t->warehouse_id)->where(fn ($o) => $o->where('is_admin', true)->orWhereHas('panelcategory', fn ($c) => $c->where('code', 'adm')))))
                ->get();
            try {
                if ($to->isNotEmpty()) {
                    Notification::make()->title('Trip '.$t->trip_number.': '.$open->count().' '.($open->count() === 1 ? 'box' : 'boxes').' still not scanned')
                        ->body('No scan for '.$min.' minutes. '.$open->take(5)->pluck('box')->implode(', ').($open->count() > 5 ? ' …' : '').'. Scan app › Warehouse unload › the trip › not scanned.')
                        ->warning()->sendToDatabase($to);
                }
            } catch (\Throwable $e) {
                report($e);
            }
            \App\Models\AppSetting::put($key, now()->toDateTimeString());
            $told++;
        }

        return $told;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/scan/app.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/app.blade.php' <<'DISPATCH_FILE_END_3'
@php
    $ring = fn (int $done, int $total, int $len = 289) => $len - ($total > 0 ? round($len * min($done, $total) / $total) : 0);
    $condOrder = array_keys($conditions);
@endphp
<x-filament-panels::page>
<div class="ds-sa" x-data x-on:scan-app-result.window="if (navigator.vibrate) navigator.vibrate($event.detail.status === 'success' ? 60 : [80, 60, 80])">

    {{-- ============================== start ============================== --}}
    @if ($screen === 'home')
        <section class="ds-sa__screen ds-sa__home" wire:key="home">
            <header class="ds-sa__hello">
                <span><small>{{ $place }}</small><strong>{{ $greeting }}, {{ $firstName }}</strong></span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: 'scan-tips' })" aria-label="Help">?</button>
                @include('filament.partials.app-me', ['initials' => $initials, 'name' => trim(auth()->user()?->first_name.' '.auth()->user()?->last_name), 'place' => $place, 'help' => 'scan-tips'])
            </header>

            @if (! $homeReady)
                <span class="hidden" wire:init="loadHome"></span>
            @endif
            {{-- Part 138 (board 164b): trips arriving here with boxes not scanned yet --}}
            @foreach ($nsHome as $nh)
                <button type="button" wire:click="openNotScannedHome({{ $nh['id'] }})" wire:key="nsh-{{ $nh['id'] }}" style="text-align: left; padding: .75rem .9rem; border-radius: .9rem; background: #fef2f2; border: 0; display: block; width: 100%">
                    <b style="color: #c0392b">⚠ {{ $nh['name'] }}: {{ $nh['n'] }} not scanned ›</b><br>
                    <small style="color: #5b6b78">{{ $nh['from'] ? 'From '.$nh['from'].' · ' : '' }}tap to see the boxes</small>
                </button>
            @endforeach
            @if ($resume)
                <button type="button" class="ds-sh__resume" wire:click="continueLast">
                    <span class="ds-sh__ring" style="--p: {{ $resume['pct'] }}"><b>{{ $resume['pct'] }}%</b></span>
                    <span class="ds-sh__resumetext"><small>Continue · {{ $resume['label'] }}</small><strong>{{ $resume['name'] }}</strong><small>{{ $resume['done'] }} of {{ $resume['total'] }} done · {{ $resume['total'] - $resume['done'] }} left</small></span>
                    <span class="ds-sh__go">Continue ›</span>
                </button>
            @endif
            <div class="ds-sh__stats">
                <span><b>{{ number_format($today['scans']) }}</b><small>scanned today</small></span>
                <span><b>{{ number_format($today['photos']) }}</b><small>photos</small></span>
                <span @class(['is-bad' => $today['problems'] > 0])><b>{{ $today['problems'] }}</b><small>{{ \Illuminate\Support\Str::plural('problem', $today['problems']) }}</small></span>
            </div>
            @if ($modes)
                @php
                    $tiles = collect($modes)->map(fn ($m, $key) => $m + ['key' => $key, 'n' => (int) ($waiting[$key] ?? 0)] + \App\Support\ScanModes::look($key));
                    // Part 57: Sort to trips (warehouse with routes) opens its own screen
                    if (\App\Support\Warehouses\Sorter::allowed(auth()->user())) {
                        $sortN = cache()->remember('scan-app.sort-n.'.auth()->id(), 60, fn () => \App\Support\Warehouses\Sorter::openCount(auth()->user())); // Part 68: direct, hub and warehouse trips · Part 130: kept a minute
                        $sortTile = ['key' => 'sort', 'label' => 'Sort to trips', 'sub' => 'Direct, hub or warehouse trips · scan any box', 'icon' => 'sort', 'n' => $sortN,
                            'url' => \App\Filament\Scan\Pages\SortTrips::getUrl(), 'group' => 'Daily work', 'color' => '#f2c94c'];
                        $after = $tiles->has('pick') ? 'pick' : 'unload';
                        $tiles = $tiles->flatMap(fn ($t, $k) => $k === $after ? [$k => $t, 'sort' => $sortTile] : [$k => $t]);
                        if (! $tiles->has('sort')) {
                            $tiles->put('sort', $sortTile);
                        }
                    }
                    // Part 121 (board 151): Customer pickup opens its own screen (the boxes waiting for their customer here)
                    if (\App\Filament\Scan\Pages\CustomerPickup::canAccess()) {
                        $tiles->put('pickup', ['key' => 'pickup', 'label' => 'Customer pickup', 'sub' => 'The customer gets the boxes here', 'icon' => 'pickup',
                            'n' => cache()->remember('scan-app.pickup-n.'.auth()->id(), 60, fn () => \App\Filament\Scan\Pages\CustomerPickup::waitingCount()), 'url' => \App\Filament\Scan\Pages\CustomerPickup::getUrl(), 'group' => 'Daily work', 'color' => '#e879a6']);
                    }
                    // Part 129 (boards 160–160c): Box check — scan one box, see why it cannot be loaded or received
                    if (\App\Filament\Scan\Pages\BoxCheck::canAccess()) {
                        $tiles->put('boxcheck', ['key' => 'boxcheck', 'label' => 'Box check', 'sub' => 'Why it cannot be loaded or received', 'icon' => 'boxcheck',
                            'n' => null, 'url' => \App\Filament\Scan\Pages\BoxCheck::getUrl(), 'group' => 'Daily work', 'color' => '#38bdf8']);
                    }
                    $groups = $tiles->groupBy('group');
                    $groupOrder = ['Daily work', 'Between warehouses', 'Port and hubs', 'In the warehouse'];
                    $groups = $groups->sortBy(fn ($g, $name) => array_search($name, $groupOrder, true));
                @endphp
                @foreach ($groups as $name => $group)
                    <p class="ds-sa__label">{{ $name }}</p>
                    <div class="ds-sh__grid">
                        @php
                            // Part 58b: cards always pair up in 2 columns. Sort to trips is a wide card on top,
                            // and if a group still has an odd count its last card spans the full row.
                            $list = $group->sortBy(fn ($t) => $t['key'] === 'sort' ? -1 : ($homeReady && $t['n'] > 0 ? 0 : 1))->values();
                            $paired = $list->reject(fn ($t) => $t['key'] === 'sort')->count();
                            $lastKey = $paired % 2 === 1 ? $list->last()['key'] : null;
                        @endphp
                        @foreach ($list as $t)
                            @php $wide = $t['key'] === 'sort' || $t['key'] === $lastKey; @endphp
                            @if (! empty($t['url']))
                            <a href="{{ $t['url'] }}" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => ! $t['n']]) style="--c: {{ $t['color'] }}" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-on' => $t['n']])>{{ $t['n'] ? $t['n'].' to do' : '✓' }}</span>
                            </a>
                            @else
                            <button type="button" @class(['ds-sh__tile', 'is-wide' => $wide, 'is-done' => $homeReady && ! $t['n']]) style="--c: {{ $t['color'] }}" wire:click="open('{{ $t['key'] }}')" wire:key="tile-{{ $t['key'] }}">
                                <span class="ds-sh__chip">@include('filament.scan.icon', ['name' => $t['icon']])</span>
                                <strong>{{ $t['label'] }}</strong>
                                <small>{{ $t['sub'] }}</small>
                                <span @class(['ds-sh__badge', 'is-wait' => ! $homeReady, 'is-on' => $homeReady && $t['n']])>{{ ! $homeReady ? '···' : ($t['n'] ? $t['n'].' to do' : '✓') }}</span>
                            </button>
                            @endif
                        @endforeach
                    </div>
                @endforeach
            @else
                <div class="ds-sa__note">Your account can't scan here. Ask the office to set your account to Warehouse or Company.</div>
            @endif
            <div class="ds-sh__opening" wire:loading.flex wire:target="open,continueLast">
                <i></i><i></i><i></i><i></i><small>Opening…</small>
            </div>
            <footer class="ds-sa__foot">
                <span class="ds-sa__online"><i></i>Online · every scan is saved</span>
                <span class="ds-sa__footlinks">
                    <button type="button" class="ds-pwa-install" onclick="window.dsInstallApp && window.dsInstallApp()">Install app</button>
                    <form method="POST" action="{{ filament()->getLogoutUrl() }}">@csrf<button type="submit">Sign out</button></form>
                </span>
            </footer>
        </section>
    @endif

    {{-- ============================== pick ============================== --}}
    @if ($screen === 'pick' && $def)
        <section class="ds-sa__screen ds-sa__pick" wire:key="pick-{{ $this->mode }}">
            <button type="button" class="ds-sa__pill" wire:click="home"><span aria-hidden="true">‹</span> Back</button>
            <header class="ds-sa__title ds-sa__title--help"><span><small>{{ $def['label'] }}{{ $this->mode === 'hub_load' && auth()->user()?->logistichub_id ? ' · '.\App\Support\Hubs\HubAreas::name((int) auth()->user()->logistichub_id) : '' }}</small><strong>Choose the {{ in_array($this->mode, ['load', 'hub_load'], true) ? 'truck' : $def['kind'] }}</strong></span><button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button></header>

            @if ($this->mode === 'pick')
                @php($mineList = $choices->where('mine', true)->values())
                @php($openList = $choices->where('mine', false)->values())
                <p class="ds-sa__label">My trips</p>
                @forelse ($mineList as $i => $c)
                    <button type="button" class="ds-pk__mine" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:key="pm-{{ $c['id'] }}">
                        <span class="ds-pk__row"><b>{{ $c['name'] }}</b><em>Open ›</em></span>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <span class="ds-pk__bar"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span>
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} picked</small>
                    </button>
                @empty
                    <div class="ds-sa__note">No trip given to you yet. Take one below, or ask the office.</div>
                @endforelse
                <p class="ds-sa__label">No picker yet · your hub</p>
                @forelse ($openList as $c)
                    <div class="ds-pk__open" wire:key="po-{{ $c['id'] }}">
                        <span><b>{{ $c['name'] }}</b><small>{{ $c['total'] }} {{ \Illuminate\Support\Str::plural('box', $c['total']) }}{{ $c['sub'] ? ' · '.$c['sub'] : '' }}</small></span>
                        <button type="button" wire:click="takeTrip({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera()" wire:loading.attr="disabled">Take this trip</button>
                    </div>
                @empty
                    <div class="ds-sa__note">Every trip has a picker.</div>
                @endforelse
                <small class="ds-pk__foot">Trips of other people and trips already picked are not shown here.</small>
            @elseif (in_array($this->mode, ['load', 'hub_load'], true) && $choices->every(fn ($c) => isset($c['plate'])))
                {{-- Part 69: Load truck · the truck in front of you, grouped, leaving first --}}
                @php($withBoxes = $choices->filter(fn ($c) => $c['total'] > 0))
                @php($noBoxes = $choices->filter(fn ($c) => $c['total'] === 0)->values())
                @php($groups = $this->mode === 'hub_load'
                    ? ['mine' => ['Your delivery trips', 'from your hub to the customer']]
                    : ['direct' => ['Direct · routes', 'your trucks deliver to the customer'], 'hub' => ['⇢ To hubs', 'hub or partner hub delivers']])
                <p class="ds-lt__lead">Leaving today first. Pick the truck in front of you.</p>
                @foreach ($groups as $g => [$gTitle, $gSub])
                    @php($rows = $withBoxes->where('group', $g)->values())
                    @if ($rows->isNotEmpty())
                        <p class="ds-lt__group"><b>{{ $gTitle }}</b><small>{{ $gSub }}</small></p>
                        @foreach ($rows as $c)
                            <button type="button" @class(['ds-lt__row', 'is-finished' => $c['finished']]) style="--lt: {{ $c['color'] }}" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="lt-{{ $c['id'] }}">
                                <i class="ds-lt__bar" aria-hidden="true"></i>
                                <span class="ds-lt__text">
                                    <b class="ds-lt__plate">{{ $c['plate'] }}</b>
                                    <span class="ds-lt__where"><b>{{ $c['label'] }}</b></span>
                                    <small>Trip {{ $c['trip'] }} · <span @class(['is-late' => $c['late']])>{{ $c['when'] }}</span>@if ($c['sub'] && str_contains((string) $c['sub'], 'hubs:')) · {{ $c['sub'] }}@endif{{ $c['finished'] ? (($c['active'] ?? true) ? ' · loaded' : ' · closed') : '' }}</small>
                                </span>
                                <span class="ds-lt__count"><b>{{ $c['done'] }}/{{ $c['total'] }}</b><small>loaded</small><span class="ds-lt__prog"><i style="width: {{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%"></i></span></span>
                            </button>
                        @endforeach
                    @endif
                @endforeach
                @if ($withBoxes->isEmpty())
                    <div class="ds-sa__note">No truck has boxes to load yet. The office puts boxes on a trip first.</div>
                @endif
                @if ($noBoxes->isNotEmpty())
                    <div class="ds-lt__empty" x-data="{ open: false }">
                        <button type="button" x-on:click="open = ! open"><b>{{ $noBoxes->count() }} {{ \Illuminate\Support\Str::plural('trip', $noBoxes->count()) }} with no boxes yet</b><span x-text="open ? '˄' : '˅'">˅</span></button>
                        <div x-show="open" x-cloak>
                            @foreach ($noBoxes as $c)
                                <span class="ds-lt__none" wire:key="ltn-{{ $c['id'] }}"><b>{{ $c['plate'] }}</b>{{ $c['label'] }} · Trip {{ $c['trip'] }}<em>0 boxes</em></span>
                            @endforeach
                        </div>
                    </div>
                @endif
            @else
            @forelse ($choices as $i => $c)
                <button type="button" @class(['ds-sa__choice', 'is-finished' => $c['finished']]) style="animation-delay: {{ $i * 50 }}ms" wire:click="pick({{ $c['id'] }})" x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js(\App\Support\ScanModes::scanner()['formats']))" wire:key="c-{{ $c['id'] }}">
                    <span class="ds-sa__choicetext">
                        <strong>{{ $c['name'] }}</strong>
                        @if ($c['sub'])<small>{{ $c['sub'] }}</small>@endif
                        <small class="is-num">{{ $c['done'] }} of {{ $c['total'] }} scanned{{ $c['finished'] ? (($c['active'] ?? true) ? ' · finished' : ' · closed') : '' }}</small>
                    </span>
                    <span class="ds-sa__ring is-small">
                        <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($c['done'], $c['total']) }}"/></svg>
                        <span><b>{{ $c['total'] ? round($c['done'] / $c['total'] * 100) : 0 }}%</b></span>
                    </span>
                </button>
                {{-- Part 137 (board 164): boxes loaded but not scanned here, on a page of their own (the unload screen stays as it is) --}}
                @if ($this->mode === 'wh_unload' && $c['done'] > 0 && $c['done'] < $c['total'])
                    <button type="button" wire:click="openNotScanned({{ $c['id'] }})" wire:key="ns-{{ $c['id'] }}" style="margin: -.35rem 0 .2rem; padding: .55rem .8rem; border-radius: .7rem; background: #fef2f2; color: #c0392b; font-weight: 900; text-align: left; border: 0">{{ $c['total'] - $c['done'] }} not scanned ›</button>
                @endif
            @empty
                <div class="ds-sa__note">Nothing left to scan for {{ strtolower($def['label']) }}. Everything open is 100% scanned.</div>
            @endforelse
            @endif

            @if ($nsRows !== null)
                {{-- Part 137 (board 164): Not scanned · loaded at the other warehouse, not scanned here yet --}}
                <div wire:key="ns-page-{{ $this->nsTrip }}" style="position: fixed; inset: 0; z-index: 60; background: #f3f5f7; overflow-y: auto; display: flex; flex-direction: column">
                    <div style="background: #f6be00; padding: calc(env(safe-area-inset-top) + 1rem) 1rem .9rem; display: flex; align-items: center; gap: .7rem">
                        <button type="button" wire:click="closeNotScanned" aria-label="Back" style="font-size: 1.4rem; font-weight: 900; background: none; border: 0; color: #0e2433">‹</button>
                        <span><small style="font-weight: 800; opacity: .7">{{ $nsName }}</small><br><b style="font-size: 1.2rem; color: #0e2433">Not scanned · {{ $nsRows->where('reported', false)->count() }}</b></span>
                    </div>
                    <div style="padding: 1rem; display: flex; flex-direction: column; gap: .7rem; color: #0e2433">
                        <small style="color: #5b6b78">Loaded at the other warehouse, not scanned here yet. Find each box and scan it, or report it.</small>
                        @forelse ($nsRows as $r)
                            <div wire:key="nsr-{{ $r['id'] }}" style="background: #fff; border-radius: .9rem; padding: .75rem .85rem; box-shadow: 0 0 0 1px #dde3e8; display: flex; flex-direction: column; gap: .55rem">
                                <span style="display: flex; align-items: center; gap: .65rem">
                                    <span style="width: 2.1rem; height: 2.1rem; flex: none; border-radius: .55rem; background: {{ $r['section']['color'] ?? '#94a3b8' }}; color: #fff; font-weight: 900; display: grid; place-items: center; font-size: .8rem">{{ $r['section']['code'] ?? '?' }}</span>
                                    <span style="flex: 1"><b>{{ $r['box'] }}</b><br><small style="color: #5b6b78">{{ $r['loaded'] ? 'Loaded '.$r['loaded'] : 'Loaded' }}</small></span>
                                    @if ($r['reported'])<small style="color: #c0392b; font-weight: 800">Reported missing</small>@endif
                                </span>
                                @unless ($r['reported'])
                                    <span style="display: flex; gap: .45rem">
                                        <button type="button" wire:click="foundNotScanned" style="flex: 1; padding: .6rem; border-radius: .6rem; background: #0e2433; color: #fff; font-weight: 800; border: 0">Found · scan it</button>
                                        <button type="button" wire:click="notOnTruck({{ $r['id'] }})" wire:confirm="Report {{ $r['box'] }} as not on the truck? The warehouse that sent it is told." style="flex: 1; padding: .6rem; border-radius: .6rem; background: #fff; color: #c0392b; font-weight: 800; border: 0; box-shadow: inset 0 0 0 1px #dde3e8">Not on the truck</button>
                                    </span>
                                @endunless
                            </div>
                        @empty
                            <div class="ds-sa__note">Every box was scanned.</div>
                        @endforelse
                        <button type="button" wire:click="closeNotScanned" style="padding: .8rem; border-radius: .8rem; background: #fff; font-weight: 800; border: 0; box-shadow: inset 0 0 0 1px #dde3e8">‹ Back to the trips</button>
                    </div>
                </div>
            @endif

            @if ($finishedCount)
                <button type="button" class="ds-sa__more" wire:click="toggleFinished">
                    {{ $showFinished ? 'Hide finished' : 'Show finished ('.$finishedCount.')' }}
                </button>
            @endif
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan' && $def)
        <section @class(['ds-sa__screen', 'ds-sa__scan', 'is-pick' => $this->mode === 'pick']) wire:key="scan-{{ $this->mode }}-{{ $choice }}">
            @if ($aiFlag)
                <div class="ds-sa__aiflag" wire:key="aiflag-{{ $aiFlag->id }}">
                    <span class="ds-sa__aibadge">AI</span>
                    <span><b>{{ $aiFlag->invoice }} looks {{ strtolower($aiFlag->label()) }}?</b><small>{{ $aiFlag->note }}</small></span>
                    <button type="button" wire:click="aiFlagAnswer({{ $aiFlag->id }}, true)">Yes, mark it</button>
                    <button type="button" class="is-plain" wire:click="aiFlagAnswer({{ $aiFlag->id }}, false)">It's fine</button>
                </div>
            @elseif ($aiPending)
                <span wire:poll.8s class="hidden"></span>
            @endif
            <div class="ds-sa__cam" wire:ignore
                 x-data="barcodeScanner(@js(\App\Support\ScanModes::scanner()))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                @include('filament.scan.cam-extras', ['uploads' => true])

                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type or use a handheld scanner" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round" x-show="torchSupported && scanning" x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Flashlight" x-cloak>
                            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M9 2h6l-1 6h-4zM10 8h4v12a2 2 0 0 1-4 0z"/></svg>
                        </button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                        <button type="button" class="ds-sa__round" x-show="scanning && cameras.length > 1" x-on:click.stop="listCameras(true).then(() => camList = ! camList)" x-bind:class="{ 'is-on': camList }" aria-label="Switch camera" x-cloak><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8h3l2-3h6l2 3h3v11H4z"/><path d="M9.5 12.5a2.6 2.6 0 0 1 4.6-1.4M14.5 14a2.6 2.6 0 0 1-4.6 1.4"/><path d="m14.4 9.6-.1 1.7-1.6-.2M9.6 16.4l.1-1.7 1.6.2"/></svg></button>
                        <button type="button" class="ds-sa__round is-text" wire:click="finish">Done</button>
                    </div>
                </div>
            </div>

            @if ($this->leaveAsk)
                {{-- Part 138 (board 164b): leaving Warehouse unload with boxes not scanned --}}
                <div wire:key="leave-ask" style="position: fixed; inset: 0; z-index: 70; background: rgb(0 0 0 / .45); display: flex; align-items: flex-end">
                    <div style="width: 100%; background: #fff; border-radius: 1.4rem 1.4rem 0 0; padding: 1.1rem 1rem calc(env(safe-area-inset-bottom) + 1.2rem); display: flex; flex-direction: column; gap: .6rem; color: #0e2433">
                        <b style="font-size: 1.15rem; color: #c0392b">{{ $this->leaveAsk['n'] }} {{ $this->leaveAsk['n'] === 1 ? 'box' : 'boxes' }} not scanned yet</b>
                        <small style="color: #5b6b78; line-height: 1.5">{{ implode(', ', $this->leaveAsk['boxes']) }}{{ $this->leaveAsk['n'] > count($this->leaveAsk['boxes']) ? ' …' : '' }} {{ $this->leaveAsk['n'] === 1 ? 'was' : 'were' }} loaded at the other warehouse but not scanned here.</small>
                        <button type="button" wire:click="keepScanning" style="padding: .8rem; border-radius: .8rem; background: #0e2433; color: #fff; font-weight: 900; border: 0">Keep scanning</button>
                        <button type="button" wire:click="leaveSeeList" style="padding: .8rem; border-radius: .8rem; background: #fef2f2; color: #c0392b; font-weight: 900; border: 0">See the list ›</button>
                        <button type="button" wire:click="leaveAnyway" style="padding: .8rem; border-radius: .8rem; background: #fff; color: #5b6b78; font-weight: 800; border: 0; box-shadow: inset 0 0 0 1px #dde3e8">Leave anyway</button>
                    </div>
                </div>
            @endif

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="back" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>{{ $def['label'] }}</small><strong>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</strong></span>
                <span class="ds-sa__ring is-tiny">
                    <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="46" class="is-track"/><circle cx="55" cy="55" r="46" class="is-fill" style="stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0) }}"/></svg>
                </span>
                <span class="ds-sa__count"><strong>{{ $progress['loaded'] ?? 0 }}</strong><small>of {{ $progress['total'] ?? 0 }}</small>@if ($space)<small class="ds-sa__space">{{ \App\Support\BoxSizes::fmt($space['loaded']) }}{{ $space['cap'] ? ' / '.$space['cap'] : '' }} space</small>@endif</span>
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
                @include('filament.voice.mute')
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: '{{ \App\Support\Help\Help::forScanMode($this->mode) }}' })" aria-label="Help">?</button>
            </header>

            <span class="hidden" wire:key="pz-{{ $sessionScans }}-{{ $status ?? 'none' }}-{{ $paused ? 1 : 0 }}" x-init="$dispatch('ds-scanner', { paused: @js($paused) })"></span>
            @if (! $extrasReady)
                <div @class(['ds-sx__skel', 'hidden' => ! in_array($this->mode, ['load', 'hub_load'], true)]) wire:init="loadExtras"><i></i><i></i><i></i><small>Load next and space: coming… you can scan already</small></div>
            @endif

            @if (count($team) > 1)
                <div class="ds-sx__team" aria-label="Who scanned">
                    @foreach (array_slice($team, 0, 4) as $m)<span @class(['is-me' => $m['me']])>{{ $m['name'] }} <b>{{ $m['n'] }}</b></span>@endforeach
                </div>
            @endif

            @if (! empty($hubCounts))
                {{-- board 62: one truck for more hubs --}}
                <div class="ds-hc" aria-label="Boxes per hub">
                    @foreach ($hubCounts as $hc)<span @class(['is-done' => $hc['total'] && $hc['done'] >= $hc['total']])>{{ $hc['hub'] }} <b>{{ $hc['done'] }}/{{ $hc['total'] }}</b></span>@endforeach
                </div>
            @endif

            @if ($this->mode === 'unload' && $trucks)
                @foreach ($trucks as $tk)
                    <div class="ds-sx__here"><b>🚚 Truck to {{ $tk['to'] }} is here</b><span>{{ $tk['onTruck'] }} on truck</span></div>
                @endforeach
            @endif

            @if (! $status && $loadNext && $loadNext['stop'])
                @include('filament.partials.load-next', ['next' => $loadNext, 'dark' => true])
            @endif

            @if (! $status && ! $bypass && $cityTopUp)
                <div class="ds-sx__citytop" wire:key="citytop-{{ $cityTopUp['key'] }}">
                    <b>✦ Room for {{ $cityTopUp['room'] }} more boxes</b>
                    <span>{{ $cityTopUp['same'] ? 'Same way' : 'Next province' }}: <b>{{ $cityTopUp['city'] }}, {{ $cityTopUp['province'] }}</b> · {{ $cityTopUp['boxes'] }} {{ Str::plural('box', $cityTopUp['boxes']) }}{{ $cityTopUp['days'] ? ', '.$cityTopUp['days'].' '.Str::plural('day', $cityTopUp['days']).' old' : '' }}.@if ($cityTopUp['section']) In section <b>{{ $cityTopUp['section'] }}</b>.@endif</span>
                    <button type="button" class="ds-sa__primary" wire:click="cityTopUpAdd(@js($cityTopUp['key']))">Scan them now</button>
                    <button type="button" class="ds-sa__secondary" wire:click="cityTopUpSkip">No thanks</button>
                </div>
            @endif

            {{-- Part 78 (board 117): the unmanifested box was recorded --}}
            @if ($unmDone && ! $status)
                @php([$unmT, $unmM] = array_pad(explode('|', $unmDone, 2), 2, ''))
                <div class="ds-um__done" wire:key="umdone">
                    <b>{{ $unmT }}</b>
                    @if ($unmM !== '')<p class="ds-snap__mail">{{ $unmM }}</p>@endif
                </div>
            @endif

            @if ($which)
                @include('filament.partials.which-box', ['which' => $which, 'phone' => true, 'choose' => 'chooseBox', 'cancel' => 'skipBox'])
            @endif

            @if ($this->mode === 'pick')
                @php($allPicked = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
                @php($nextGroup = collect($pickGroups)->first(fn ($g) => collect($g['boxes'])->contains(fn ($b) => ! $b['picked'] && ! $b['missing'])))
                @php($nextBox = $nextGroup ? collect($nextGroup['boxes'])->first(fn ($b) => ! $b['picked'] && ! $b['missing']) : null)
                @php($hereLeft = $nextGroup ? collect($nextGroup['boxes'])->filter(fn ($b) => ! $b['picked'] && ! $b['missing'])->count() : 0)
                @php($allLeft = max(0, ($progress['total'] ?? 0) - ($progress['loaded'] ?? 0)))
                {{-- board 55: the next box on the camera, a short message after each scan, the list in a pull-up sheet --}}
                @if ($nextBox)
                    <span class="ds-pk__next" wire:key="pk-next-{{ $nextBox['id'] }}">Next: {{ \Illuminate\Support\Str::before($nextGroup['name'], ' · ') }} · {{ $nextBox['code'] }}</span>
                @endif
                @if ($pickResult)
                    {{-- board 56: dark glass; Picked goes small after 4 s (📌 Keep holds it); yellow and red stay until OK or the next scan --}}
                    @php($tone = $pickResult['tone'])
                    <div class="ds-pk__msg" wire:key="pk-msg-{{ $pickSeq }}"
                         x-data="{ on: true, small: false, pinned: false, left: 4000, sticky: @js($tone !== 'ok') }"
                         x-init="window.dsResultSound && window.dsResultSound(@js($tone)); if (! sticky) { const t = setInterval(() => { if (pinned) return; left -= 250; if (left <= 0) { clearInterval(t); small = true; } }, 250); }">
                        <div @class(['ds-pk__toast', 'is-ok' => $tone === 'ok', 'is-warn' => $tone === 'warn', 'is-bad' => $tone === 'bad']) x-show="on && ! small" x-transition.opacity>
                            <span class="ds-pk__sign">{{ $tone === 'ok' ? '✓' : ($tone === 'bad' ? '✕' : '!') }}</span>
                            <span class="ds-pk__words"><b>{{ preg_replace('/^✕\s*/u', '', $pickResult['title']) }}</b><small>{{ $pickResult['code'] ? $pickResult['code'].' · ' : '' }}{{ $pickResult['why'] }}</small></span>
                            @if ($pickResult['undo'])
                                <button type="button" class="ds-pk__undo2" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                            @endif
                            @if ($tone !== 'ok')
                                <button type="button" class="ds-pk__ok" x-on:click="on = false">OK</button>
                            @endif
                        </div>
                        <div class="ds-pk__after" x-show="on && ! small">
                            <template x-if="! sticky && ! pinned"><span class="ds-pk__timer"><i x-bind:style="'width:' + (left / 40) + '%'"></i></span></template>
                            <small x-text="sticky ? 'Stays until the next scan or OK' : (pinned ? 'Kept on screen' : 'Goes small in 4 s')"></small>
                            <template x-if="! sticky"><button type="button" x-on:click="pinned = ! pinned" x-text="pinned ? 'Let it go' : '📌 Keep'"></button></template>
                        </div>
                        @if ($tone === 'ok')
                            <span class="ds-pk__last" x-show="on && small" x-cloak>
                                <b>Last: {{ $pickResult['code'] }} ✓</b>
                                @if ($pickResult['undo'])
                                    <button type="button" wire:click="undoPick({{ $pickResult['undo'] }})">↶ Undo</button>
                                @endif
                            </span>
                        @endif
                    </div>
                @endif
                <div class="ds-pk__sheet2" x-data="{ open: false }" x-bind:class="{ 'is-open': open }" wire:key="pk-sheet" wire:poll.6s.visible>
                    <button type="button" class="ds-pk__peek" x-on:click="open = ! open">
                        <span class="ds-sa__grab"></span>
                        <span class="ds-pk__peekrow">
                            <span>
                                @if ($allPicked)
                                    <b>✓ All {{ $progress['total'] }} boxes picked</b><small>Bring them to the truck</small>
                                @elseif ($nextGroup)
                                    <b>Next: {{ $nextGroup['name'] }}</b><small>{{ $hereLeft }} {{ \Illuminate\Support\Str::plural('box', $hereLeft) }} here · {{ $allLeft }} left in all</small>
                                @else
                                    <b>{{ $allLeft }} left</b><small>The rest are marked not found</small>
                                @endif
                            </span>
                            <em x-text="open ? 'Hide ˅' : 'List ˄'">List ˄</em>
                        </span>
                        <span class="ds-pk__bar"><i style="width: {{ ($progress['total'] ?? 0) ? round(($progress['loaded'] ?? 0) / $progress['total'] * 100) : 0 }}%"></i></span>
                    </button>
                    @if ($allPicked)
                        <button type="button" class="ds-sa__primary ds-pk__goload" wire:click="goLoad">Go to Load truck</button>
                    @endif
                    <div class="ds-pk__list" x-show="open" x-cloak>
                        @foreach ($pickGroups as $g)
                            <div class="ds-pk__group" wire:key="pg-{{ md5($g['name']) }}">
                                <span class="ds-pk__gh"><b><i style="background: {{ $g['color'] }}"></i>{{ $g['name'] }}</b><small @class(['is-done' => $g['done'] >= $g['total']])>{{ $g['done'] }} of {{ $g['total'] }}</small></span>
                                <span class="ds-pk__boxes">
                                    @foreach ($g['boxes'] as $b)
                                        @if ($b['picked'])
                                            <span @class(['ds-pk__box', 'is-picked', 'is-mine' => $b['byId'] === auth()->id()]) title="Picked by {{ $b['by'] }}">✓ {{ $b['code'] }}<small>{{ $b['byId'] === auth()->id() ? 'you' : $b['by'] }}</small></span>
                                        @elseif ($b['missing'])
                                            <span class="ds-pk__box is-missing" title="Not found by {{ $b['missBy'] }}">? {{ $b['code'] }}<small>not found</small></span>
                                        @else
                                            <button type="button" @class(['ds-pk__box', 'is-combo' => $b['combo']]) wire:click="notFound({{ $b['id'] }})" wire:confirm="Can't find {{ $b['code'] }} in its place? Mark it not found.">{{ $b['code'] }}@if ($b['combo'])<small>combo</small>@endif</button>
                                        @endif
                                    @endforeach
                                </span>
                            </div>
                        @endforeach
                        <small class="ds-pk__foot">Scan each box you take. Tap a box you cannot find to mark it not found. Every phone on this trip sees the same list.</small>
                    </div>
                </div>
            @elseif ($bypass)
                <div class="ds-sa__sheet is-warn" wire:key="bypass-{{ $bypass['code'] }}">
                    <span class="ds-sa__grab"></span>
                    @if ($bypass['need'] === 'office')
                        <p class="ds-sa__msg"><b>{{ $bypass['title'] }}: office only.</b> Ask the office to allow {{ $bypass['code'] }}. Keep the box aside until they answer.</p>
                        <button type="button" class="ds-sa__primary" wire:click="askOffice">Ask the office</button>
                    @else
                        <span class="ds-sa__hit"><span><small class="ds-ld__kicker">{{ $bypass['title'] }} · load anyway</small><strong>{{ $bypass['code'] }}</strong></span></span>
                        <p class="ds-sa__msg"><b>Why? (the office sees this)</b></p>
                        <div class="ds-sx__reasons">@foreach ($bypassReasons as $r)<button type="button" wire:click="bypassWith(@js($r))">{{ $r }}</button>@endforeach</div>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="cancelBypass">Cancel</button>
                </div>
            @elseif (($status === 'success' || $addPhoto) && $box)
                <div @class(['ds-sa__sheet', 'is-ok' => ! $addPhoto, 'is-warn' => $addPhoto]) wire:key="ok-{{ $invoiceId }}-{{ $sessionScans }}{{ $addPhoto ? '-later' : '' }}">
                    <span class="ds-sa__grab"></span>
                    @if ($addPhoto)
                        {{-- Part 78 (board 117): verified before, the phone hung: add the photo now --}}
                        <div class="ds-sa__hit ds-ap">
                            <span class="ds-sa__mark is-warn">↺</span>
                            <span><strong>{{ $box->invoice }}</strong><small>{{ $message }}</small></span>
                        </div>
                        <p class="ds-ap__note">{{ $shots->isEmpty() ? 'No photo yet for this box.' : $shots->count().' '.\Illuminate\Support\Str::plural('photo', $shots->count()).' already.' }} Add one now: saved as the Unload photo, marked “added later”. Not counted again.</p>
                    @else
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-ok"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></span>
                        <span><strong>{{ $box->invoice }}</strong><small>{{ $def['ok'] }}@if (preg_match('/ · (\d+) of (\d+)/', (string) $message, $sameM)) <b class="ds-which__of">{{ $sameM[1] }} of {{ $sameM[2] }} with this number</b>@endif</small></span>
                        @if ($boxSize && $boxSize['space'] != 1)<em class="ds-sa__size">{{ $boxSize['name'] }} · takes {{ \App\Support\BoxSizes::fmt($boxSize['space']) }} space</em>@elseif ($box->boxtype)<em>{{ $box->boxtype }}</em>@endif
                    </div>
                    @endif
                    @if ($this->mode === 'count')<p class="ds-sa__msg">{{ $message }}</p>@endif
                    @if (\App\Support\Chat\Chats::ready())
                        <a href="{{ \App\Filament\Scan\Pages\Chat::getUrl(['box' => $box->invoice]) }}" class="ds-sa__boxchat">💬 Chat tungkol sa box na ito</a>
                    @endif
                    @if ($route)
                        <div @class(['ds-sx__tile', 'is-truck' => ($route['kind'] ?? '') === 'truck']) style="--sx: {{ $route['color'] ?? '#1d6fb8' }}">
                            <small>{{ match ($route['kind'] ?? '') { 'truck' => 'Carry this box to', 'wrong' => 'Careful', default => 'Put this box in' } }}</small>
                            <strong @class([\App\Support\Boxes\Sections::codeSize(($route['kind'] ?? '') === 'truck' ? 'TR' : ($route['code'] ?? ''))])>{{ ($route['kind'] ?? '') === 'truck' ? 'TRUCK' : $route['code'] }}</strong>
                            <span>{{ ($route['kind'] ?? '') === 'truck' ? $route['name'].(! empty($route['plate']) ? ' · '.$route['plate'] : '') : $route['name'] }}</span>
                            @if (($route['kind'] ?? '') === 'truck')<em>✓ Already loaded on trip {{ $route['trip'] }}. No need to scan it again.</em>@endif
                            @if (! empty($route['why']))<em>{{ $route['why'] }}</em>@endif
                            {{-- Part 89 (board 124), shown on the phone too (Part 120b): which lane of the section --}}
                            @if (($route['kind'] ?? '') !== 'truck' && ! empty($route['lane']))<em style="font-weight: 900">{{ $route['lane'] === 'combo' ? '🟧 COMBO LANE' : '🟦 SINGLE LANE' }}</em>@endif
                            @if (! empty($route['pending']))<em>Then scan the QR on section {{ $route['code'] }}.</em>@endif
                            @if (! empty($route['spot']) && $route['spot'] !== 'skip')<em>✓ Spot {{ $route['spot'] }}</em>@elseif (($route['spot'] ?? null) === 'skip')<em>No spot · in section {{ $route['code'] }}</em>@endif
                        </div>
                        @if (! empty($route['spots']) && empty($route['spot']))
                            <span class="ds-sx__spoth">Spot? scan its QR, tap one, or skip</span>
                            <span class="ds-sx__spots">@foreach ($route['spots'] as $sp)<button type="button" wire:click="setSpot({{ $sp['id'] }})">{{ $sp['code'] }}</button>@endforeach</span>
                            <button type="button" class="ds-sx__skip" wire:click="setSpot">Skip · just section {{ $route['code'] }}</button>
                        @endif
                        @if (($route['kind'] ?? '') === 'truck')
                            <button type="button" class="ds-sx__link" wire:click="putInSection">Put in section instead</button>
                        @endif
                    @endif
                    @if ($hubTrip)
                        <div @class(['ds-ws__trip', 'is-new' => $hubTrip['kind'] === 'new', 'is-anyway' => $hubTrip['kind'] === 'anyway'])>
                            <small>{{ $hubTrip['kind'] === 'new' ? 'Trip full · goes on a new trip' : 'Goes on trip' }}</small>
                            <b class="ds-ws__to">→ {{ $hubTrip['trip'] }}</b>
                            <small>{{ $hubTrip['why'] }}</small>
                            @if ($hubTrip['kind'] === 'new' && ! empty($hubTrip['full']))
                                <button type="button" wire:click="hubAnyway" wire:loading.attr="disabled">Add anyway to {{ $hubTrip['full']['number'] }}</button>
                            @endif
                        </div>
                    @endif
                    @if ($setInfo)
                        <div @class(['ds-sx__set', 'is-'.$setInfo['kind']])>
                            <span><b>{{ $setInfo['name'] }}</b> · box {{ $setInfo['n'] }} of {{ $setInfo['of'] }}</span>
                            <span class="ds-sx__dots">@for ($i = 1; $i <= min(12, $setInfo['of']); $i++)<i @class(['is-on' => $i <= $setInfo['n']])></i>@endfor</span>
                            <small>{{ $setInfo['text'] }}</small>
                            @if (! empty($setInfo['rows']))
                                <ul class="ds-sx__setrows">@foreach ($setInfo['rows'] as $sr)<li><span>{{ $sr['i'] }}</span>{{ $sr['t'] }}</li>@endforeach</ul>
                            @endif
                            @foreach ($setInfo['add'] ?? [] as $sa)
                                <button type="button" class="ds-sx__setadd" wire:click="addSetBox({{ $sa['id'] }})">Bring {{ $sa['invoice'] }} from section {{ $sa['section'] ?? '?' }} · add to truck</button>
                            @endforeach
                        </div>
                    @endif
                    @if ($spot)
                        <div @class(['ds-ld__spot', 'is-'.$spot['zone'], 'is-sea' => ! empty($spot['hub'])])><strong>{{ ! empty($spot['hub']) ? 'Put at the '.mb_strtoupper(\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? $spot['zone']) : (\App\Models\Maps\TripStop::ZONES[$spot['zone']] ?? '') }}</strong><span>{{ ! empty($spot['hub']) ? $spot['hub'].' (stop '.$spot['stop'].')' : 'Stop '.$spot['stop'] }} · {{ ['front' => 'deep inside, next to the cab', 'middle' => 'in the middle', 'back' => 'near the door'][$spot['zone']] ?? '' }}</span></div>
                    @endif
                    <div class="ds-sa__who">
                        <span>{{ mb_strtoupper(mb_substr($box->receiver_name ?? '?', 0, 2)) }}</span>
                        <span><strong>{{ \Illuminate\Support\Str::title($box->receiver_name) }}</strong><small>{{ collect([$box->receiver_barangay, $box->receiver_city, $this->mode === 'unload' ? $box->receiver_province : null])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') }}</small></span>
                    </div>
                    @if ($this->mode === 'unload' && ! $addPhoto && \App\Support\Boxes\LabelChecks::ready())
                        @if ($labelOpen)
                            <div class="ds-lc" wire:key="lc-{{ $invoiceId }}">
                                <b>What is different on the box?</b>
                                <small>System says: {{ \Illuminate\Support\Str::title($box->receiver_name) }} · {{ collect([$box->receiver_city, $box->receiver_province])->filter()->map(fn ($p) => \Illuminate\Support\Str::title($p))->join(', ') ?: 'no city' }}</small>
                                <span class="ds-lc__kinds">
                                    @foreach (\App\Models\Boxes\BoxLabelCheck::KINDS as $k => $l)
                                        <button type="button" wire:click="setLabelKind('{{ $k }}')" @class(['is-on' => $labelKind === $k])>{{ $l }}</button>
                                    @endforeach
                                </span>
                                @if ($labelKind !== 'place')
                                    <input type="text" wire:model="labelName" placeholder="Name on the box" aria-label="Name on the box">
                                    @error('labelName')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                @if ($labelKind !== 'name')
                                    <span class="ds-lc__two"><input type="text" wire:model="labelCity" placeholder="City on the box" aria-label="City on the box"><input type="text" wire:model="labelProvince" placeholder="Province on the box" aria-label="Province on the box"></span>
                                    @error('labelCity')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                @endif
                                <small class="ds-lc__hint">Take a photo of the label with the photo buttons below{{ $this->photoRequired() ? ' (required)' : ' (optional)' }}.</small>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveLabel">Put in Check address</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelLabel">Cancel</button>
                            </div>
                        @elseif ($labelSent)
                            <p class="ds-lc__sent">✓ Office told: the label on this box is different.</p>
                        @else
                            <button type="button" class="ds-lc__open" wire:click="openLabel">Box says different</button>
                        @endif
                    @endif
                    {{-- Part 66: put on hold from the phone --}}
                    @if (\App\Support\Boxes\Holds::ready() && in_array($this->mode, ['unload', 'ship_receive', 'truck_receive'], true) && $status === 'success')
                        @if ($holdOpen)
                            <div class="ds-lc ds-hd" wire:key="hd-{{ $invoiceId }}">
                                <b>⏸ Put on hold</b>
                                <small>Customer or office asked. All boxes of this customer go on hold.</small>
                                <span class="ds-hd__types">
                                    @foreach ($this->holdTypes() as $t)
                                        <button type="button" wire:click="$set('holdType', {{ $t->id }})" @class(['is-on' => $holdType === $t->id])>{{ $t->issue_type }}</button>
                                    @endforeach
                                </span>
                                @error('holdType')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <label class="ds-hd__row"><span>Until</span><input type="date" wire:model="holdUntil" min="{{ now()->toDateString() }}" aria-label="Until"><small>empty: until released</small></label>
                                {{-- Part 73 (board 110): the same big camera as Unload; one photo at a time, up to 5 --}}
                                @if ($holdPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($holdPhotos as $i => $hp)
                                            <span class="ds-hd__shot" wire:key="hp-{{ $i }}">@if (method_exists($hp, 'temporaryUrl'))<img src="{{ $hp->temporaryUrl() }}" alt="Hold photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeHoldPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js(($box->invoice ?? '').' · Hold · '.(count($holdPhotos) + 1).' of 5'), count: {{ count($holdPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('holdShot', out, () => $wire.addHoldShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('holdShot', f, () => $wire.addHoldShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($holdPhotos) < 5)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($holdPhotos) }}/5)</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera, same as Unload · tap to focus</small>
                                    @endif
                                </div>
                                @error('holdPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <input type="text" wire:model="holdNote" placeholder="Note · e.g. back on Dec 20" aria-label="Note">
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveHold" wire:target="saveHold,holdPhotos" wire:loading.attr="disabled">Save · put on hold</button>
                                <button type="button" class="ds-lc__cancel" wire:click="cancelHold">Cancel</button>
                            </div>
                        @elseif (! \App\Support\Boxes\Holds::of($invoiceId) && $this->holdTypes()->isNotEmpty() && ! $labelOpen)
                            <button type="button" class="ds-lc__open ds-hd__open" wire:click="openHold">⏸ Put on hold</button>
                        @endif
                    @endif
                    @if ($needPhoto)
                        <p @class(['ds-lc__need', 'is-nag' => $photoNag > 0]) wire:key="need-{{ $photoNag }}">📷 A photo of this box is required. Take one, then scan the next box.</p>
                    @endif

                    @if ($this->photosOn())
                        @php($ci = max(0, (int) array_search($condition ?? 'good', $condOrder, true)))
                        <div class="ds-sa__seg" role="group" aria-label="How does the box look?">
                            <span class="ds-sa__segthumb is-{{ $condition ?? 'good' }}" style="left: calc(4px + {{ $ci }} * (100% - 8px) / 4)"></span>
                            @foreach ($conditions as $key => $label)
                                <button type="button" wire:click="setCondition('{{ $key }}')" @class(['is-on' => ($condition ?? 'good') === $key]) aria-pressed="{{ ($condition ?? 'good') === $key ? 'true' : 'false' }}"><i class="is-{{ $key }}"></i>{{ $label }}</button>
                            @endforeach
                        </div>
                        @if (in_array($condition, ['damaged', 'wet', 'open'], true))
                            <input type="text" class="ds-sa__note-in" wire:model.blur="note" maxlength="250" placeholder="What is wrong? (optional)" aria-label="What is wrong?">
                        @endif

                        <div class="ds-sa__photos ds-snap" wire:ignore data-ds-gallery
                             x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $box->id }}, code: @js($box->invoice), busy: false, msg: null,
                                mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
                                info() { return { invoiceId: this.inv, code: this.code, condition: $wire.condition, note: $wire.note, url: @js(route('scan.box-photo')) } },
                                async here() {
                                    if (this.busy) return; this.busy = true; this.msg = null;
                                    // Part 72 (board 108): the big camera over everything; the photo is taken only on the white button
                                    if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                                    const cond = { good: 'Good', damaged: 'Damaged', wet: 'Wet', open: 'Open' }[$wire.condition] || '';
                                    for (;;) {
                                        const f = await window.dsPhotoCam.open({ title: this.code + (cond ? ' · ' + cond : ''), count: this.mine().length + this.rendered.length });
                                        if (! f) { this.msg = 'Not saved. Tap Take photo again.'; break; }
                                        // Board 68: the photo big first · sharpness check · Retake or Use photo (used by itself only when sharp)
                                        const said = window.dsPhotoCheck ? await window.dsPhotoCheck(f, { auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, sharp: true, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} }) : 'use';
                                        if (said === 'use') { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv); break; }
                                    }
                                    this.busy = false;
                                },
                                app() { window.dispatchEvent(new CustomEvent('ds-scanner', { detail: { release: true } })); this.$refs.file.value = ''; this.$refs.file.click() },
                                picked(e) { const f = e.target.files[0]; if (f) { window.dsPhotos.add(f, this.info()); $wire.photoQueued(this.inv) } } }">
                            <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="picked($event)">
                            @foreach ($shots as $shot)
                                <span class="ds-sa__shot" data-ds-photo="{{ $shot->url() }}"><img src="{{ $shot->url() }}" alt="Photo {{ $loop->iteration }}"><b class="is-done">✓</b></span>
                            @endforeach
                            <template x-for="it in mine()" :key="it.id">
                                <span class="ds-sa__shot" x-bind:data-ds-photo="it.failed ? null : it.thumb" x-on:click="it.failed && window.dsPhotos.retry(it)"><img :src="it.thumb" alt="Photo"><b :class="{ 'is-done': it.done, 'is-bad': it.failed }" x-text="it.failed ? 'Retry' : (it.done ? '✓' : it.p + '%')"></b></span>
                            </template>
                            <button type="button" class="ds-snap__here" x-on:click="here()" x-bind:disabled="busy">📷 Take photo</button>
                            <button type="button" class="ds-snap__app" x-on:click="app()">Camera app<small>close-up</small></button>
                            <p class="ds-snap__note" x-text="msg || (mine().length ? 'Uploads in the back. You can scan the next box now.' : (['damaged', 'wet', 'open'].includes($wire.condition) ? 'Damaged: take a photo. Camera app for a close-up with flash.' : (@js((bool) $needPhoto) ? 'Photo required · Take photo opens the big camera: aim, tap to focus, then the white button. More photos are fine.' : 'Photo optional · Take photo opens the big camera: aim, tap to focus, then the white button.')))"></p>

                        </div>
                        {{-- Part 72: a photo that is not Good made an Invoice issue --}}
                        <span class="hidden" x-data x-on:ds-photo-issue.window="$wire.$refresh()"></span>
                            @if (\App\Support\Boxes\DamageIssues::ready() && ($madeIssue = \App\Models\Invoiceissue::where('invoice_id', $box->id)->where('source', 'like', 'scan:%')->where('created_at', '>=', now()->subDay())->latest('id')->first()))
                                <p class="ds-snap__issue">→ Invoice issue made · {{ $madeIssue->boxissue?->issue_type ?? 'issue' }} · the office is told</p>
                                {{-- Part 75 (board 112): the damage email to the consolidator --}}
                                @if ($mailLine = \App\Support\Mail\DamageEmails::pendingFor($box->id))
                                    <p class="ds-snap__mail">{{ $mailLine }}<small>Photos you add now go in the same email.</small></p>
                                @endif
                            @endif
                    @endif
                    <button type="button" @class(['ds-sa__primary', 'is-light' => $this->photosOn() && ! $needPhoto]) wire:click="dismiss">{{ $needPhoto ? 'Take a photo first' : 'Scan next box' }}</button>
                </div>
            @elseif ($status === 'success' && $route)
                <div class="ds-sa__sheet is-ok" wire:key="placed-{{ $sessionScans }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sx__tile" style="--sx: {{ $route['color'] ?? '#1d6fb8' }}"><small>Saved in</small><strong>{{ $route['code'] }}</strong><span>{{ $route['name'] }}</span></div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">Scan next box</button>
                </div>
            @elseif ($status === 'warning' && $wrongHub)
                <div class="ds-sa__sheet is-bad" wire:key="wronghub-{{ $sessionScans }}-{{ $wrongHub['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad">⛔</span>
                        <span><small class="ds-ld__kicker">{{ ['city' => 'Other city', 'wh' => 'Not for '.($wrongHub['trip'] ?? ''), 'full' => 'Truck full', 'hub' => 'Not for this trip'][$wrongHub['kind'] ?? ''] ?? 'Wrong hub' }}</small><strong>{{ ($wrongHub['kind'] ?? null) === 'full' ? $wrongHub['code'].' does not fit' : $wrongHub['code'].' is for '.$wrongHub['for'] }}</strong></span>
                    </div>
                    @if (($wrongHub['kind'] ?? null) === 'full')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }}. This box takes {{ $wrongHub['space'] }} space: it waits for the next {{ $wrongHub['province'] }} trip. Put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">It still fits · load anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'wh')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} is delivered from {{ $wrongHub['home'] }}. Not loaded: it stays here{{ $wrongHub['section'] !== '—' ? ', section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'hub')
                        <p class="ds-sa__msg">{{ $wrongHub['for'] }} goes {{ str_contains($wrongHub['home'], 'own trucks') ? 'with '.$wrongHub['home'] : 'to '.$wrongHub['home'] }}. Not loaded on {{ $wrongHub['trip'] }}: put it back{{ $wrongHub['section'] !== '—' ? ' in section '.$wrongHub['section'] : '' }}.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Deliver it on this trip anyway</button>
                    @elseif (($wrongHub['kind'] ?? null) === 'city')
                        <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }}; it goes on a trip to its own city.</p>
                        <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                        <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Add it to this trip anyway</button>
                    @else
                    <p class="ds-sa__msg">This trip goes to {{ $wrongHub['trip'] }}. Not loaded. Put it back in section {{ $wrongHub['section'] }} and tell the office.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put it back</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">The office says load it</button>
                    @endif
                </div>
            @elseif ($status === 'warning' && $early)
                <div class="ds-sa__sheet is-warn" wire:key="early-{{ $sessionScans }}-{{ $early['code'] }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><small class="ds-ld__kicker">Too early</small><strong>{{ $early['code'] }} is for stop {{ $early['stop'] }}{{ $early['place'] ? ' ('.$early['place'].')' : '' }}</strong></span>
                    </div>
                    <p class="ds-sa__msg">It's delivered earlier, so it goes in later, {{ $early['zone'] === 'back' ? 'at the door' : 'in the middle' }}. Put it aside and load stop {{ $early['nextStop'] }} now.</p>
                    <button type="button" class="ds-sa__primary" wire:click="dismiss">OK, put aside</button>
                    <button type="button" class="ds-sa__secondary" wire:click="loadAnyway">Load it anyway</button>
                </div>
            @elseif ($status === 'warning')
                <div class="ds-sa__sheet is-warn" wire:key="warn-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit">
                        <span class="ds-sa__mark is-warn">!</span>
                        <span><strong>{{ $box?->invoice ?? 'Check this box' }}</strong><small>{{ $message }}</small></span>
                    </div>
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">OK, scan next</button>
                </div>
            @elseif ($status === 'danger')
                <div class="ds-sa__sheet is-bad" wire:key="bad-{{ $sessionScans }}-{{ md5($message) }}">
                    <span class="ds-sa__grab"></span>
                    <div class="ds-sa__hit is-shake">
                        <span class="ds-sa__mark is-bad"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="3" stroke-linecap="round"><path d="M6 6l12 12M18 6 6 18"/></svg></span>
                        <span><strong>{{ $missing ?? $box?->invoice ?? 'Wrong box' }}</strong><small>Not on this {{ $def['kind'] }}</small></span>
                    </div>
                    <p class="ds-sa__msg">{{ $message }}</p>
                    @if ($missing && $this->mode === 'unload')
                        {{-- Part 78 (board 117): big camera + note; the email goes to the container's consolidator --}}
                        @if (! $unmOpen)
                            <button type="button" class="ds-sa__primary" wire:click="openUnm">📦 Record as unmanifested</button>
                        @else
                            @php($unmCon = ($unmC = \App\Models\Container::query()->find($this->choice)) && $unmC->consolidator_id ? \App\Models\Consolidator::whereKey($unmC->consolidator_id)->value('company_name') : null)
                            <div class="ds-lc ds-hd ds-um" wire:key="um-{{ $missing }}">
                                <b>Unmanifested box {{ $missing }}</b>
                                <small>{{ $unmC?->container_no }}{{ $unmCon ? ' · email goes to '.$unmCon.' (the container\'s consolidator)' : ' · no consolidator on this container: recorded, no email' }}</small>
                                @if ($unmPhotos)
                                    <span class="ds-hd__shots">
                                        @foreach ($unmPhotos as $i => $up)
                                            <span class="ds-hd__shot" wire:key="up-{{ $i }}">@if (method_exists($up, 'temporaryUrl'))<img src="{{ $up->temporaryUrl() }}" alt="Photo {{ $i + 1 }}">@endif<button type="button" wire:click="removeUnmPhoto({{ $i }})" aria-label="Remove photo {{ $i + 1 }}">✕</button></span>
                                        @endforeach
                                    </span>
                                @endif
                                <div x-data="{ busy: false,
                                        async take() {
                                            if (this.busy) return;
                                            if (! window.dsTakePhoto) { this.$refs.file.value = ''; return this.$refs.file.click(); }
                                            this.busy = true;
                                            const f = await window.dsTakePhoto({ title: @js($missing.' · Unmanifested · '.(count($unmPhotos) + 1)), note: 'The label first, then the box', count: {{ count($unmPhotos) }}, auto: {{ (int) \App\Models\AppSetting::get('photos.auto_use', 3) }}, blurLimit: {{ (int) \App\Models\AppSetting::get('photos.blur_limit', 60) }} });
                                            if (! f) { this.busy = false; return; }
                                            const out = window.dsShrinkPhoto ? await window.dsShrinkPhoto(f) : f;
                                            $wire.upload('unmShot', out, () => $wire.addUnmShot().then(() => { this.busy = false }), () => { this.busy = false });
                                        } }">
                                    <input type="file" accept="image/*" capture="environment" x-ref="file" class="hidden" x-on:change="const f = $event.target.files[0]; if (f) { busy = true; $wire.upload('unmShot', f, () => $wire.addUnmShot().then(() => { busy = false }), () => { busy = false }) }">
                                    @if (count($unmPhotos) < 8)
                                        <button type="button" class="ds-hd__cam" x-on:click="take()" x-bind:disabled="busy"><span x-show="! busy">📷 Take photo ({{ count($unmPhotos) }})</span><span x-show="busy" x-cloak>Uploading…</span></button>
                                        <small class="ds-hd__camtip">Big camera · photo of the label first</small>
                                    @endif
                                </div>
                                @error('unmPhotos')<small class="ds-lc__err">{{ $message }}</small>@enderror
                                <textarea wire:model="unmNote" rows="2" maxlength="500" placeholder="Note · e.g. label torn, no sticker" aria-label="Note"></textarea>
                                <button type="button" class="ds-sa__primary ds-lc__go" wire:click="saveUnm" wire:loading.attr="disabled" wire:target="saveUnm">Save</button>
                            </div>
                        @endif
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="dismiss">Keep it aside, scan next</button>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== done ============================== --}}
    @if ($screen === 'done' && $def)
        <section class="ds-sa__screen ds-sa__done" wire:key="done">
            <span class="ds-sa__ring is-big">
                <svg viewBox="0 0 110 110"><circle cx="55" cy="55" r="48" class="is-track"/><circle cx="55" cy="55" r="48" class="is-fill is-ok" style="stroke-dasharray: 302; stroke-dashoffset: {{ $ring($progress['loaded'] ?? 0, $progress['total'] ?? 0, 302) }}"/></svg>
                <span><i><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.6" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12.5 4.5 4.5L19 7.5"/></svg></i></span>
            </span>
            @php($complete = ($progress['total'] ?? 0) > 0 && ($progress['loaded'] ?? 0) >= $progress['total'])
            <h2>{{ $complete ? $def['done'] : ($progress['loaded'] ?? 0).' of '.($progress['total'] ?? 0).' scanned' }}</h2>
            <p>{{ $target['name'] ?? '' }}{{ ! empty($target['sub']) ? ' · '.$target['sub'] : '' }}</p>
            <div class="ds-sa__totals">
                <span><strong>{{ $sessionScans }}</strong><small>scanned now</small></span>
                <span><strong>{{ $today['photos'] }}</strong><small>photos today</small></span>
                <span><strong class="is-bad">{{ $today['problems'] }}</strong><small>problems today</small></span>
            </div>
            <p class="ds-sa__note">{{ $complete ? 'Everything on this '.$def['kind'].' is scanned. The office sees it right away.' : 'You can come back and finish later; every scan is already saved.' }}</p>
            @if ($topUp && $topUp['room'] >= 1)
                <div class="ds-sx__topup">
                    <strong>Room for about {{ \App\Support\BoxSizes::fmt($topUp['room']) }} more on the truck</strong>
                    @forelse ($topUp['boxes'] as $tb)
                        <div class="ds-sx__toprow" wire:key="tu-{{ $tb['id'] }}">
                            <span><b>{{ $tb['invoice'] }} · {{ $tb['name'] }}</b><small>{{ $tb['place'] }}{{ $tb['section'] ? ' · section '.$tb['section'] : '' }}{{ $tb['space'] != 1 ? ' · takes '.\App\Support\BoxSizes::fmt($tb['space']) : '' }}</small></span>
                            <button type="button" wire:click="topUpAdd({{ $tb['id'] }})">Add</button>
                        </div>
                    @empty
                        <small>No waiting boxes for these provinces.</small>
                    @endforelse
                    <small>Waiting boxes for the same provinces, oldest and priority first. Add one, then scan it onto the truck.</small>
                </div>
            @endif
            @if ($receiveResult)
                <div class="ds-sx__open">
                    <strong>{{ $receiveResult['got'] }} of {{ $receiveResult['of'] }} boxes received</strong>
                    @if (count($receiveResult['missing']))
                        <span>{{ $receiveResult['of'] - $receiveResult['got'] }} not scanned:</span>
                        @foreach ($receiveResult['missing'] as $rm)
                            <span class="ds-sx__miss"><span>{{ $rm['code'] }} <small>{{ $rm['sub'] }}</small></span></span>
                        @endforeach
                        <small>Look in the truck once more. Found it? Keep scanning.</small>
                    @else
                        <span>✓ Every box arrived.</span>
                    @endif
                    @if ($receiveResult['finished'])
                        <span>✓ Receiving finished.</span>
                    @else
                        <button type="button" class="ds-sa__secondary" wire:click="finishReceiving" wire:confirm="Finish receiving? Boxes not scanned get a Missing box issue each.">Finish receiving{{ ! empty($receiveResult['next']) ? ' · pass on to '.$receiveResult['next'] : '' }}</button>
                    @endif
                </div>
            @endif
            @if ($countResult)
                <div class="ds-sx__open">
                    <strong>{{ isset($countResult['title']) ? $countResult['code'].' · '.$countResult['title'] : 'Section '.$countResult['code'] }}: {{ $countResult['found'] }} found{{ $countResult['moved'] ? ' · '.$countResult['moved'].' moved in' : '' }}</strong>
                    @if (! empty($countResult['needs']))
                        <span>{{ count($countResult['needs']) }} saved for the office: {{ collect($countResult['needs'])->take(6)->map(fn ($n) => $n['code'].' ('.$n['kind'].')')->join(', ') }}{{ count($countResult['needs']) > 6 ? '…' : '' }}</span>
                    @endif
                    @if (count($countResult['missing']))
                        <span>{{ count($countResult['missing']) }} missing: {{ implode(', ', array_slice($countResult['missing'], 0, 12)) }}{{ count($countResult['missing']) > 12 ? '…' : '' }}</span>
                    @else
                        <span>✓ Nothing missing.</span>
                    @endif
                    <button type="button" class="ds-sa__secondary" wire:click="closeCount" wire:confirm="Close the count{{ isset($countResult['title']) ? '' : ' of section '.$countResult['code'] }}?">Close the count</button>
                </div>
            @endif
            @php($sameSets = collect($openSets)->filter(fn ($o) => count($o['missing']))->values())
            @php($otherSets = collect($openSets)->filter(fn ($o) => count($o['other'] ?? []))->values())
            @if ($sameSets->isNotEmpty())
                @if ($noReason)<p class="ds-sx__stop">⚠ {{ $noReason }} {{ $noReason === 1 ? 'customer has' : 'customers have' }} boxes left behind. You can still go: the office is told when the container is sealed.</p>@endif
                <div class="ds-sx__open">
                    <strong>{{ $sameSets->count() }} {{ $sameSets->count() === 1 ? 'customer is' : 'customers are' }} missing boxes</strong>
                    @foreach ($sameSets as $os)
                        <div class="ds-sx__openrow" wire:key="os-{{ $os['key'] }}">
                            <span><b>{{ $os['name'] }}</b> · {{ $os['have'] }} of {{ $os['of'] }} on the truck</span>
                            @foreach ($os['missing'] as $mb)
                                <span class="ds-sx__miss"><span>{{ $mb['invoice'] }} <small>{{ $mb['where'] }}</small></span>
                                    <span class="ds-sx__why">@foreach ($splitReasons as $rk => $rl)<button type="button" wire:click="splitReason({{ $mb['id'] }}, '{{ $rk }}')" @class(['is-on' => $mb['reason'] === $rk])>{{ $rl }}</button>@endforeach</span>
                                </span>
                            @endforeach
                        </div>
                    @endforeach
                    <small>Find the boxes, or pick why each one stays behind. The office sees it on the trip.</small>
                </div>
            @endif
            {{-- Part 103 (board 139): another batch: info only, no reason needed --}}
            @foreach ($otherSets as $os)
                <p wire:key="oth-{{ $os['key'] }}" style="margin: .4rem 0 0; padding: .6rem .8rem; border-radius: .9rem; background: rgb(29 111 184 / .18); font-size: .9rem">ℹ <b>{{ $os['name'] }}</b>: {{ collect($os['other'])->pluck('invoice')->implode(', ') }} · other batch{{ collect($os['other'])->pluck('container')->filter()->unique()->isNotEmpty() ? ' ('.collect($os['other'])->pluck('container')->filter()->unique()->implode(', ').')' : '' }}. No reason needed.</p>
            @endforeach
            <button type="button" class="ds-sa__primary" wire:click="pick({{ $choice }})">Keep scanning</button>
            <button type="button" class="ds-sa__secondary" wire:click="home">Back to start</button>
        </section>
    @endif
</div>
<x-filament-actions::modals />
</x-filament-panels::page>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/transfers/panel.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/panel.blade.php' <<'DISPATCH_FILE_END_4'
{{-- Part 97 (board 132b): one transfer trip, on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 9px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $stageName = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done', 'closed' => 'Closed', 'empty' => 'No boxes'][$stage] ?? $stage;
    $step = fn ($title, $sub, $color) => '<div style="display:grid;grid-template-columns:16px 1fr;gap:.6rem"><span style="width:13px;height:13px;border-radius:50%;background:'.$color.';margin-top:.2rem"></span><span><b style="font-size:.92rem">'.e($title).'</b><br><small style="color:#5b6b78">'.e($sub).'</small></span></div>';
    $btn = 'padding:.5rem .8rem;border-radius:.6rem;font-weight:700;font-size:.88rem;text-align:center;box-shadow:0 0 0 1px rgb(127 140 150 / .35);background:#fff';
@endphp
<div wire:key="panel-{{ $trip->id }}" style="position: fixed; inset: 0; z-index: 35; display: flex; justify-content: flex-end">
    <div wire:click="closePanel" style="position: absolute; inset: 0; background: rgb(14 36 51 / .35)"></div>
    <aside wire:key="tp-{{ $trip->id }}-{{ $this->askLeft ? 'l' : 'n' }}" x-data="{ ask: @js($this->askLeft ? 'left' : null), why: '', leftover: 'missing' }" style="position: relative; width: min(36rem, 100%); height: 100%; overflow-y: auto; background: #fff; color: #0e2433; padding: 1.3rem; display: flex; flex-direction: column; gap: 1rem; box-shadow: -20px 0 50px rgb(0 0 0 / .2)">
        <span style="display: flex; justify-content: space-between; align-items: flex-start">
            <span><b style="font-size: 1.35rem">Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name }}</b><br>
                <small style="color: #5b6b78">{{ $trip->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\App\Support\People\People::name($driver) : '' }} · made by {{ $trip->user?->first_name ?? '—' }}</small></span>
            <button type="button" wire:click="closePanel" style="font-size: 1.3rem; color: #5b6b78" aria-label="Close">✕</button>
        </span>
        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
            {!! $pill($stageName, '#fff4c6', '#8a6100') !!}
            @if ($late){!! $pill($late, '#fdecea', '#c0392b') !!}@endif
            @if ($trip->is_lock){!! $pill('Locked', '#eef1f4', '#0e2433') !!}@endif
        </span>
        <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: .6rem; text-align: center">
            <div style="padding: .6rem; border-radius: .8rem; background: #f5f6f8"><b style="font-size: 1.4rem">{{ number_format($trip->boxes_loaded) }}</b><br><small style="color: #5b6b78">loaded of {{ number_format($trip->boxes_total) }}</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: #e8f6ee"><b style="font-size: 1.4rem; color: #1f8a5b">{{ number_format($trip->boxes_done) }}</b><br><small style="color: #5b6b78">received</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: {{ $missing->isNotEmpty() ? '#fdecea' : '#f5f6f8' }}"><b style="font-size: 1.4rem; {{ $missing->isNotEmpty() ? 'color:#c0392b' : '' }}">{{ $missing->isNotEmpty() ? number_format($trip->boxes_loaded - $trip->boxes_done) : 0 }}</b><br><small style="color: #5b6b78">not received</small></div>
        </div>

        <div style="display: flex; flex-direction: column; gap: .6rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">JOURNEY</b>
            {!! $step('Loaded at '.($trip->user_whid ? (\App\Models\Warehouse::whereKey($trip->user_whid)->value('name') ?? 'the warehouse') : 'the warehouse'),
                $times['first_load'] ? $times['first_load']->format('M j g:i A').' – '.$times['last_load']?->format('g:i A').' · '.$trip->boxes_loaded.' of '.$trip->boxes_total : 'Not loaded yet', $trip->boxes_loaded ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Leaves', ($trip->departure_date?->format('M j, Y') ?? '—').' · due '.($trip->delivery_date?->format('M j, Y') ?? '—'), $trip->boxes_loaded && $trip->boxes_loaded == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Arrived at '.$trip->warehouse?->name, $times['first_in'] ? $times['first_in']->format('M j g:i A').($late ? ' · '.$late : '') : 'Not yet', $times['first_in'] ? ($late ? '#c0392b' : '#1f8a5b') : '#c9d1d8') !!}
            {!! $step('Receiving', $trip->boxes_done.' of '.$trip->boxes_total.' scanned'.($times['last_in'] ? ' · last scan '.$times['last_in']->format('M j g:i A') : ''), $trip->boxes_total && $trip->boxes_done == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
        </div>

        @if ($missing->isNotEmpty())
            <div style="padding: .8rem; border-radius: .9rem; background: #fdecea; display: flex; flex-direction: column; gap: .6rem">
                <b style="color: #c0392b">{{ $trip->boxes_loaded - $trip->boxes_done }} {{ str('box')->plural($trip->boxes_loaded - $trip->boxes_done) }} not received yet</b>
                @php($nsReported = \App\Support\Transfers\NotScanned::reported($trip)) {{-- Part 137 --}}
                @foreach ($missing as $m)
                    <div wire:key="miss-{{ $m->id }}" style="display: flex; flex-direction: column; gap: .35rem; padding-top: .4rem; border-top: 1px solid rgb(192 57 43 / .15)">
                        <span style="display: flex; justify-content: space-between; gap: .5rem"><span><b>{{ $m->invoice?->invoice }}</b> · {{ $m->invoice?->receiver_name }} · {{ \Illuminate\Support\Str::title(\Illuminate\Support\Str::lower((string) $m->invoice?->receiver_city)) }}</span>
                            <a href="{{ \App\Filament\Warehouse\Pages\BoxHistory::getUrl(['code' => $m->invoice?->invoice, 'box' => $m->invoice_id]) }}" target="_blank" style="color: #1d6fb8; font-weight: 700; white-space: nowrap">Box history ›</a></span>
                        @if (isset($nsReported[$m->invoice_id]))<small style="color: #c0392b; font-weight: 800">{{ \Illuminate\Support\Str::before($nsReported[$m->invoice_id], ' · transfer trip') }}</small>@endif
                        <small style="color: #5b6b78">Loaded {{ $m->loaded_at ? \Illuminate\Support\Carbon::parse($m->loaded_at)->format('M j g:i A') : '—' }}{{ ($n = \App\Support\Transfers\Transfers::name($m->loaded_by)) ? ' by '.$n : '' }} · not scanned at {{ $trip->warehouse?->name }}</small>
                        <span style="display: flex; gap: .35rem; flex-wrap: wrap">
                            <button type="button" wire:click="markReceived({{ $m->id }})" wire:confirm="Mark {{ $m->invoice?->invoice }} as received at {{ $trip->warehouse?->name }}?" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✓ Found it · received</button>
                            <button type="button" wire:click="stillOnTruck({{ $m->id }})" style="{{ $btn }}">Still on the truck</button>
                            <button type="button" wire:click="reportMissing({{ $m->id }})" wire:confirm="Report {{ $m->invoice?->invoice }} as missing? It is written in the box history." style="{{ $btn }}; color: #c0392b">Report missing</button>
                        </span>
                    </div>
                @endforeach
            </div>
        @endif

        @if ($places->isNotEmpty())
            <div style="display: flex; flex-direction: column; gap: .4rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">RECEIVED BY PLACE · {{ $places->count() }}</b>
                @foreach ($places->take($allPlaces ? 200 : 6) as $city => $n)
                    <div style="display: grid; grid-template-columns: 8rem 1fr 4rem; gap: .5rem; align-items: center; font-size: .88rem">
                        <span>{{ $city }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $n['total'] ? floor($n['done'] / $n['total'] * 100) : 0 }}%; background: {{ $n['done'] === $n['total'] ? '#1f8a5b' : '#b88a00' }}"></span></span>
                        <span style="text-align: right; color: #5b6b78">{{ $n['done'] }}/{{ $n['total'] }}</span>
                    </div>
                @endforeach
                @if ($places->count() > 6 && ! $allPlaces)<button type="button" wire:click="$set('allPlaces', true)" style="align-self: flex-start; color: #1d6fb8; font-weight: 700; font-size: .88rem">+ {{ $places->count() - 6 }} places ›</button>@endif
            </div>
        @endif

        <div style="display: grid; grid-template-columns: repeat(4, 1fr); gap: .5rem; margin-top: auto">
            <a href="{{ $editUrl }}" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✎ Edit</a>
            <a href="{{ route('transfer.print', $trip->id) }}" target="_blank" rel="noopener" style="{{ $btn }}">🖨 Print</a>
            @if ($tel = \App\Support\Transfers\Transfers::tel($driver))<a href="{{ $tel }}" style="{{ $btn }}">📞 {{ \Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') }}</a>@else<span style="{{ $btn }}; opacity: .45">📞 —</span>@endif
            <button type="button" x-on:click="ask = ask === 'lock' ? null : 'lock'" style="{{ $btn }}">{{ $trip->is_lock ? '🔓 Unlock…' : '🔒 Lock…' }}</button>
        </div>
        {{-- Part 128 (board 159): the truck left / not yet --}}
        @if (\App\Support\Transfers\TruckLeft::ready() && $trip->is_active && (int) $trip->boxes_done === 0 && (int) $trip->boxes_loaded > 0)
            @if (! $trip->left_at)
                <button type="button" x-on:click="ask = ask === 'left' ? null : 'left'" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">🚚 Truck left…</button>
                <div x-show="ask === 'left'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
                    <b>Trip {{ $trip->trip_number }} · truck left?</b>
                    <small style="color: #5b6b78">{{ (int) $trip->boxes_loaded }} boxes loaded: On the way, and the consolidators get “In transit to provincial hub”.@if ((int) $trip->boxes_loaded < (int) $trip->boxes_total) ⚠ {{ (int) $trip->boxes_total - (int) $trip->boxes_loaded }} not loaded stay behind.@endif</small>
                    <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                        <button type="button" wire:click="truckLeft({{ $trip->id }})" x-on:click="ask = null" wire:loading.attr="disabled" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">🚚 Truck left</button></span>
                </div>
            @else
                <small style="color: #5b6b78">🚚 Left {{ $trip->left_at->format('M j g:i A') }}@if ($trip->left_by) · {{ \App\Models\User::find($trip->left_by)?->first_name }}@endif · <button type="button" wire:click="notLeft({{ $trip->id }})" style="text-decoration: underline">Not left yet</button></small>
            @endif
        @endif
        @if ($trip->is_active)
            <button type="button" x-on:click="ask = ask === 'close' ? null : 'close'" style="{{ $btn }}; color: #c0392b">Close the trip…</button>
        @else
            <button type="button" x-on:click="ask = ask === 'reopen' ? null : 'reopen'" style="{{ $btn }}">Open the trip again…</button>
        @endif
        {{-- Part 114c: delete an empty trip (hidden when it has anything) --}}
        @php($row = \App\Models\Whdeliverylog::find($trip->id))
        @if ($row && \App\Support\Trips\TripDelete::whBlocker($row) === null)
            <button type="button" x-on:click="ask = ask === 'delete' ? null : 'delete'" style="{{ $btn }}; color: #c0392b">🗑 Delete trip…</button>
            <div x-show="ask === 'delete'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #fdecea">
                <b>Delete trip {{ $trip->trip_number }}?</b>
                <small style="color: #5b6b78">It has no boxes and no status was sent.</small>
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" wire:click="deleteEmpty({{ $trip->id }})" x-on:click="ask = null" style="{{ $btn }}; background: #c0392b; color: #fff; box-shadow: none">Yes, delete</button></span>
            </div>
        @endif
        {{-- Part 103f: the question is asked inside the panel (a modal over the panel hung) --}}
        <div x-show="ask === 'lock'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
            <b>{{ $trip->is_lock ? 'Unlock' : 'Lock' }} trip {{ $trip->trip_number }}?</b>
            <small style="color: #5b6b78">{{ $trip->is_lock ? 'Boxes can be added or removed again.' : 'No more boxes can be added or removed.' }}</small>
            <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                <button type="button" wire:click="toggleLock({{ $trip->id }})" x-on:click="ask = null" wire:loading.attr="disabled" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">{{ $trip->is_lock ? 'Yes, unlock' : 'Yes, lock' }}</button></span>
        </div>
        @if ($trip->is_active)
            @php($left = (int) $trip->boxes_total - (int) $trip->boxes_done)
            <div x-show="ask === 'close'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #fdecea">
                <b>Close trip {{ $trip->trip_number }}?</b>
                <small style="color: #5b6b78">{{ $left ? $left.' '.str('box')->plural($left).' not received yet. ' : '' }}Closing hides the trip from the open list.</small>
                {{-- Part 132 (board 161): loaded but not received --}}
                @php($nr = \App\Support\Trips\CloseCheck::notReceived(\App\Models\Whdeliverylog::find($trip->id))->count())
                @if ($nr)
                    <b style="font-size: .9rem">⚠ {{ $nr }} {{ str('box')->plural($nr) }} loaded, not received. What happened to them?</b>
                    @foreach (['look' => ['🔎 Still on the truck: look again', 'Do not close yet. Scan them at Receive transfer when found.'], 'missing' => ['⚠ Report them missing', 'Close; they go to Missing and the office follows up.'], 'back' => ['↩ Back to the sending warehouse', 'They never left: off this transfer, back on the floor.']] as $k => [$t1, $t2])
                        <label style="display: flex; gap: .55rem; align-items: flex-start; padding: .5rem .6rem; border-radius: .6rem; background: #fff; cursor: pointer"><input type="radio" value="{{ $k }}" x-model="leftover" style="margin-top: .25rem"><span><b style="font-size: .88rem">{{ $t1 }}</b><br><small style="color: #5b6b78">{{ $t2 }}</small></span></label>
                    @endforeach
                @endif
                <input type="text" x-model="why" maxlength="200" placeholder="Why (required)" x-show="leftover !== 'look' || {{ $nr ? 'false' : 'true' }}" style="padding: .55rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; color: #0e2433; background: #fff">
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" x-show="leftover === 'look' && {{ $nr ? 'true' : 'false' }}" x-on:click="ask = null" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">Keep it open</button>
                    <button type="button" x-show="leftover !== 'look' || {{ $nr ? 'false' : 'true' }}" x-bind:disabled="! why.trim()" x-bind:class="! why.trim() ? 'opacity-50' : ''" x-on:click="$wire.closeTripWhy({{ $trip->id }}, why, leftover); ask = null; why = ''" style="{{ $btn }}; background: #c0392b; color: #fff; box-shadow: none">Close the trip</button></span>
            </div>
        @else
            <div x-show="ask === 'reopen'" x-cloak style="display: flex; flex-direction: column; gap: .6rem; padding: .9rem; border-radius: .9rem; background: #f4f6f8">
                <b>Open trip {{ $trip->trip_number }} again?</b>
                <span style="display: flex; gap: .5rem; justify-content: flex-end"><button type="button" x-on:click="ask = null" style="{{ $btn }}">Cancel</button>
                    <button type="button" wire:click="reopenTrip({{ $trip->id }})" x-on:click="ask = null" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">Yes, open it</button></span>
            </div>
        @endif
        <small style="color: #5b6b78">Lock and Close ask first.</small>
    </aside>
</div>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- routes/console.php
mkdir -p 'routes'
cat > 'routes/console.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Support\Photos\BoxPhotos;
use Illuminate\Foundation\Inspiring;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\Schedule;

Artisan::command('inspire', function () {
    $this->comment(Inspiring::quote());
})->purpose('Display an inspiring quote');

Artisan::command('photos:prune', function () {
    $this->info(BoxPhotos::prune().' old box photos deleted.');
})->purpose('Delete box photos older than the keep time in Settings → Box photos');

Artisan::command('photos:work {--seconds=50}', function () {
    \Illuminate\Support\Facades\Cache::put('photos.schedule.seen', time(), 3600);
    $n = \App\Support\Photos\Storage\PhotoWork::work((int) $this->option('seconds'));
    $n && $this->info($n.' photos moved or copied.');
})->purpose('Settings → Photo storage: go on with moves and copies (the scheduler runs it every minute)');

Artisan::command('damage-emails:send', function () {
    $n = \App\Support\Mail\DamageEmails::sendDue();
    if ($n) {
        $this->info($n.' damage email(s) sent');
    }
})->purpose('Part 75: send the damage emails whose wait is over (the scheduler runs it every minute)');

Artisan::command('connectors:send {--seconds=50}', function () {
    if (! \App\Support\Connectors\Recorder::ready()) {
        return;
    }
    \Illuminate\Support\Facades\Cache::put('connectors.schedule.seen', time(), 3600);
    $r = \App\Support\Connectors\Sender::run((int) $this->option('seconds'));
    ($r['sent'] || $r['released']) && $this->info("{$r['sent']} statuses sent ({$r['saved']} saved), {$r['released']} out of the hold.");
})->purpose('Settings → Consolidator connections: send the Outbox to the connectors (the scheduler runs it every minute)');

Schedule::command('photos:prune')->dailyAt('02:30')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('floor:remind')->weekdays()->at('07:45')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 66: boxes on the floor only in the system
Schedule::command('holds:due')->dailyAt('07:40')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 65: holds that end today
Schedule::command('box-history:prune')->dailyAt('02:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 60: Box history kept 1 year
Schedule::command('photos:work')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('transfers:not-scanned')->everyFiveMinutes()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff()); // Part 138: boxes not scanned, no scan for 30 min
Schedule::command('ai:work')->everyFifteenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('aging:summary')->hourly()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('track:check')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('sms:work')->everyFiveMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('track:summary')->dailyAt('18:00')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
Schedule::command('photos:shrink')->everyTenMinutes()->withoutOverlapping()->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
// Part 71: proof that the cron runs, even in Test mode (Send check in Consolidator connections)
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 3600))->everyMinute()->name('schedule-heartbeat');
Schedule::command('connectors:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
// Part 75 (board 112): damage emails to the consolidator whose wait is over (held in Test mode, like the statuses)
Schedule::command('damage-emails:send')->everyMinute()->withoutOverlapping(10)->skip(fn () => \App\Support\Dev\SystemSwitch::isOff() || \App\Support\Dev\DbRefresh::testMode());
Schedule::command('hubcounts:check')->dailyAt('09:15')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());

// Part 49: the Developer panel's Health sees that the scheduler runs
Schedule::call(fn () => \Illuminate\Support\Facades\Cache::put('schedule.seen', time(), 7200))->everyMinute()->name('schedule-seen');

// Part 51: keep Reverb running when Live is set up (does nothing otherwise), and keep chats for the days set
Schedule::command('reverb:keep')->everyMinute()->withoutOverlapping(5)->runInBackground();
Schedule::command('chat:prune')->dailyAt('03:10')->skip(fn () => \App\Support\Dev\SystemSwitch::isOff());
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- tests/Feature/NotScannedPart137Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/NotScannedPart137Test.php' <<'DISPATCH_FILE_END_6'
<?php

use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\NotScanned;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 137 (board 164): boxes loaded on a transfer but not scanned at the warehouse it goes to; Not on the truck. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'user_whid' => $this->user->warehouse_id])->saveQuietly();
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_unloaded' => false]);
    $this->first = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->firstOrFail();
    $this->first->update(['is_unloaded' => true]);
});

it('lists the boxes loaded but not scanned, without the ones received', function () {
    $rows = NotScanned::rows($this->trip);
    $total = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->count();
    expect($rows->count())->toBe($total - 1)
        ->and($rows->pluck('id'))->not->toContain($this->first->id);
});

it('Not on the truck writes the box history once and shows as reported', function () {
    $row = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->where('is_unloaded', false)->first()
        ?? tap($this->first)->update(['is_unloaded' => false]);
    expect(NotScanned::notOnTruck($row, $this->user))->toBeTrue()
        ->and(NotScanned::notOnTruck($row, $this->user))->toBeFalse()
        ->and(NotScanned::reported($this->trip))->toHaveKey($row->invoice_id)
        ->and(NotScanned::rows($this->trip)->firstWhere('id', $row->id)['reported'])->toBeTrue();
});

it('Part 138: Home lists the trip, and no scan for 30 minutes tells the office once', function () {
    $wh = (int) $this->trip->warehouse_id;
    \Illuminate\Support\Facades\Cache::flush();
    expect(collect(NotScanned::forWarehouse($wh))->pluck('id'))->toContain($this->trip->id);

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['updated_at' => now()->subHour()]);
    expect(NotScanned::alertIdle())->toBe(1)->and(NotScanned::alertIdle())->toBe(0);
});

it('Part 138: leaving Warehouse unload with boxes not scanned asks first', function () {
    $u = User::where('warehouse_id', $this->trip->warehouse_id)->first();
    if (! $u) {
        $this->markTestSkipped('No user at the receiving warehouse in the demo.');
    }
    \Filament\Facades\Filament::setCurrentPanel(\Filament\Facades\Filament::getPanel('scan'));
    $this->actingAs($u);
    // mode and choice are locked: open them the way the phone does
    $p = \Livewire\Livewire::test(\App\Filament\Scan\Pages\ScanApp::class)
        ->call('open', 'wh_unload')->call('pick', $this->trip->id);
    if ($p->get('screen') !== 'scan') {
        $this->markTestSkipped('The demo trip is not open for this user in Warehouse unload.');
    }
    $p->call('back');
    expect($p->get('leaveAsk'))->not->toBeNull()->and($p->get('screen'))->toBe('scan');
    $p->call('leaveAnyway');
    expect($p->get('screen'))->toBe('pick');
});
DISPATCH_FILE_END_6

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="NotScannedPart137Test|ScanAppTest|TruckLeftPart128Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
