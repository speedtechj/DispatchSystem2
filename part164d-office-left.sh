#!/usr/bin/env bash
#
# Dispatch System — Part 164d: office left / counted
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part164d-office-left.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Scan/Pages/ScanApp.php' 'app/Filament/Warehouse/Pages/Sections.php' 'resources/views/filament/boxes/sections-view.blade.php' 'tests/Feature/CountLeftPart164Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 4 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Scan/Pages/ScanApp.php
mkdir -p 'app/Filament/Scan/Pages'
cat > 'app/Filament/Scan/Pages/ScanApp.php.ds-new' <<'DISPATCH_FILE_END_0'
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

    /** Part 164: find a trip or truck by its number on the choose screen. */
    public string $chooseQ = '';

    /** Part 164 (board 173): Count section · the boxes left to find. */
    public bool $countLeftOpen = false;

    public string $countLeftQ = '';

    public function toggleCountLeft(): void
    {
        $this->countLeftOpen = ! $this->countLeftOpen;
        $this->countLeftQ = '';
    }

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

    /** Pick boxes (Part 163): tap Pick on any trip of your hub: you join it and pick with the others. */
    public function takeTrip(int $id): void
    {
        $trip = $this->mode === 'pick' ? $this->station()?->appChoices()->firstWhere('id', $id) : null;
        $model = $trip ? Deliverylog::find($id) : null;
        if (! $model || ! \App\Support\Trips\Picking::join($model, Auth::user())) {
            Notification::make()->title('You cannot pick this trip.')->body('Only pickers of this warehouse or hub can pick it.')->warning()->send();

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
            $choices = $this->showFinished || $this->mode === 'pick' ? $all : $all->where('finished', false)->values();
            // Part 164: find a trip or truck by its number
            if (($q = trim($this->chooseQ)) !== '') {
                $choices = $choices->filter(fn ($c) => str_contains(strtolower((string) ($c['name'] ?? '').' '.($c['sub'] ?? '').' '.($c['plate'] ?? '')), strtolower($q)))->values();
            }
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
            'countLeft' => $this->screen === 'scan' && $this->mode === 'count' && ($st = $this->station()) && method_exists($st, 'leftBoxes')
                ? rescue(fn () => $st->leftBoxes($this->countLeftOpen, $this->countLeftQ), null, true) : null, // Part 164: errors go to the log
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
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Sections.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Sections.php.ds-new' <<'DISPATCH_FILE_END_1'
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

    /** @return array<string, mixed>|null */
    protected function sectionDetail(\Illuminate\Support\Collection $list): ?array
    {
        $s = $this->openSec ? $list->firstWhere('id', $this->openSec) : null;
        if (! $s || ! SectionCount::ready()) {
            return null;
        }
        $c = SectionCount::current($s);
        $scanned = $c ? \App\Models\Boxes\WhCountScan::where('wh_count_id', $c->id)->pluck('invoice_id')->all() : [];
        $cols = ['invoices.id', 'invoices.invoice', 'invoices.location_code', 'invoices.receiver_city'];
        $all = SectionCount::expected($s);
        $left = (clone $all)->whereNotIn('invoices.id', $scanned ?: [0]);
        $q = match ($this->secTab) {
            'counted' => Invoice::query()->whereIn('id', $scanned ?: [0]),
            'all' => clone $all,
            default => clone $left,
        };

        return ['s' => $s, 'count' => $c, 'who' => $c?->user_id ? \App\Models\User::whereKey($c->user_id)->value('first_name') : null,
            'inSystem' => (clone $all)->count(), 'counted' => count($scanned), 'left' => (clone $left)->count(),
            'rows' => $q->with('consolidator:id,code,company_name')->orderBy('invoice')->limit(200)->get($this->secTab === 'counted' ? ['id', 'invoice', 'location_code', 'receiver_city'] : $cols)];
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/boxes/sections-view.blade.php
mkdir -p 'resources/views/filament/boxes'
cat > 'resources/views/filament/boxes/sections-view.blade.php.ds-new' <<'DISPATCH_FILE_END_2'
<x-filament-panels::page>
<div class="ds-ws">
    <section class="ds-board__panel ds-ws__box">
        <h3>Find a box</h3>
        <input type="text" wire:model.live.debounce.400ms="find" placeholder="Box number" aria-label="Box number">
        @if ($code !== '')
            @if ($hits)
                @if (count($hits) > 1)
                    <p class="ds-ws__same">⚠ {{ count($hits) }} boxes have number {{ $code }}. Check the receiver on the sticker.</p>
                @endif
                @foreach ($hits as $h)
                <div class="ds-ws__result" style="--c: {{ $h['box']->whSection?->color ?? '#6b7b88' }}" wire:key="hit-{{ $h['box']->id }}">
                    <strong>{{ $h['box']->whSection?->code ?? '?' }}</strong>
                    <span><b>{{ count($hits) > 1 ? \Illuminate\Support\Str::title($h['box']->receiver_name) : $h['box']->invoice.' · '.\Illuminate\Support\Str::title($h['box']->receiver_name) }}</b>
                        @if (count($hits) > 1 && $h['from'])<small>from {{ \Illuminate\Support\Str::title($h['from']) }}</small>@endif
                        <small>{{ $h['where'] }}</small>
                        <small>{{ $h['box']->sectioned_at ? 'Put there '.$h['box']->sectioned_at->format('M j, g:i A') : '' }}{{ $h['box']->verifiedBy ? ' · unloaded by '.$h['box']->verifiedBy->first_name : '' }}</small></span>
                </div>
                @endforeach
            @else
                <p class="ds-ws__muted">No box {{ $code }}.</p>
            @endif
        @endif
    </section>

    <section class="ds-board__panel ds-ws__list">
        <div class="ds-ws__row is-view is-head"><span>Section</span><span>Goes to</span><span>Receiver provinces</span><span>Boxes now</span><span>Last count</span></div>
        @forelse ($sections as $r)
            <div class="ds-ws__row is-view" wire:key="sv-{{ $r['s']->id }}" wire:click="openSection({{ $r['s']->id }})" style="cursor: pointer{{ $openSec === $r['s']->id ? '; background: #fff6d6' : '' }}">
                <span class="ds-ws__badge {{ \App\Support\Boxes\Sections::codeSize($r['s']->code) }}" style="--c: {{ $r['s']->color }}">{{ $r['s']->code }}</span>
                <span><b>{{ $r['s']->name }}</b><small class="ds-ws__muted">{{ $r['s']->goesTo() }}</small></span>
                <span class="ds-ws__muted">{{ implode(', ', array_merge((array) $r['s']->provinces, (array) $r['s']->cities)) ?: '—' }}</span>
                <b class="num">{{ $r['boxes'] }}</b>
                <span class="ds-ws__muted">@if ($r['open'])<b style="color: #15803d">Counting now</b> · @endif{{ $r['counted'] ? $r['counted']->finished_at->format('M j').' · '.$r['counted']->found.' found, '.$r['counted']->missing.' missing' : 'not counted yet' }}</span>
            </div>
            @if ($secDetail && $secDetail['s']->id === $r['s']->id)
                {{-- Part 164d (board 173): the boxes of this section · left to find while a count is open --}}
                @php($d = $secDetail)
                <div style="display: flex; flex-direction: column; gap: .6rem; padding: 1rem 1.1rem; margin: .2rem 0 .6rem; border-radius: .9rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433" wire:key="sd-{{ $d['s']->id }}">
                    <span style="display: flex; gap: 1.2rem; align-items: baseline; flex-wrap: wrap">
                        <span><b style="font-size: 1.3rem">{{ $d['inSystem'] }}</b> <small style="color: #5b6b78">in the system</small></span>
                        <span><b style="font-size: 1.3rem; color: #15803d">{{ $d['counted'] }}</b> <small style="color: #5b6b78">counted</small></span>
                        <span><b style="font-size: 1.3rem; color: #d64236">{{ $d['left'] }}</b> <small style="color: #5b6b78">left</small></span>
                        <small style="color: #5b6b78">{{ $d['count'] ? 'Count open'.($d['who'] ? ' · '.$d['who'] : '').' · started '.$d['count']->created_at?->format('g:i A') : 'No count open: all boxes are left to count' }}</small>
                    </span>
                    <span style="display: flex; gap: .4rem">
                        @foreach (['left' => 'Left '.$d['left'], 'counted' => 'Counted '.$d['counted'], 'all' => 'All '.$d['inSystem']] as $k => $label)
                            <button type="button" wire:click.stop="setSecTab('{{ $k }}')" style="padding: .35rem .7rem; border-radius: .55rem; font-weight: 800; font-size: .8rem; {{ $secTab === $k ? 'background: #0e2433; color: #fff' : 'background: #eef1f4; color: #0e2433' }}">{{ $label }}</button>
                        @endforeach
                    </span>
                    @forelse ($d['rows'] as $b)
                        <span style="display: flex; justify-content: space-between; border-top: 1px solid #eef1f4; padding: .4rem 0; font-size: .88rem"><b>{{ $b->invoice }}</b><span style="color: #5b6b78">{{ $b->consolidator?->company_name ?? $b->location_code }}{{ $b->receiver_city ? ' · '.$b->receiver_city : '' }}</span></span>
                    @empty
                        <small style="color: #15803d; font-weight: 800">✓ None.</small>
                    @endforelse
                    @if ($d['rows']->count() >= 200)<small style="color: #5b6b78">First 200 shown · find a box with the search above.</small>@endif
                    <small style="color: #5b6b78">When the count is closed, what is still left becomes Missing.</small>
                </div>
            @endif
        @empty
            <p class="ds-ws__muted ds-ws__pad">No sections yet. Admin sets them in Settings → Warehouse sections.</p>
        @endforelse
    </section>

    <div class="ds-ws__two">
        <section class="ds-board__panel ds-ws__box">
            <h3>At unload</h3>
            <p class="ds-ws__muted">Section label scan is <b>{{ $labelScan ? 'on' : 'off' }}</b>. Admin changes it in Settings → Warehouse sections.</p>
            @if ($labelsUrl)<div><x-filament::button tag="a" :href="$labelsUrl" target="_blank" color="gray" icon="heroicon-o-printer">Print QR labels</x-filament::button></div>@endif
        </section>
        <section class="ds-board__panel ds-ws__box">
            <h3>Count a section</h3>
            <p class="ds-ws__muted">Scan app → Count a section → pick the section, and scan every box on it. A box that is in the wrong place is moved here; boxes not found are listed at the end.</p>
        </section>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/CountLeftPart164Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/CountLeftPart164Test.php.ds-new' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Scan/Pages/ScanApp.php.ds-new' 'app/Filament/Scan/Pages/ScanApp.php'
mv -f 'app/Filament/Warehouse/Pages/Sections.php.ds-new' 'app/Filament/Warehouse/Pages/Sections.php'
mv -f 'resources/views/filament/boxes/sections-view.blade.php.ds-new' 'resources/views/filament/boxes/sections-view.blade.php'
mv -f 'tests/Feature/CountLeftPart164Test.php.ds-new' 'tests/Feature/CountLeftPart164Test.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="CountLeftPart164|WarehouseCountTest|WarehouseSectionsTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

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
