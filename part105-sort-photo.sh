#!/usr/bin/env bash
#
# Dispatch System — Part 105: Sort condition + photo
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part105-sort-photo.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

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

    /** The trips picked for this kind today, or the first 3 open ones ticked. */
    protected function load(): void
    {
        $this->picked = Sorter::selection(Auth::user(), $this->kind);
        $open = Sorter::openTrips(Auth::user(), $this->kind)->pluck('id')->map(fn ($i) => (int) $i)->all();
        $this->picked = array_values(array_filter($this->picked, fn ($i) => in_array($i, $open, true)));
        $this->tick = $this->picked ?: array_slice($open, 0, 3);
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
        $this->tick = $this->picked ?: $this->tick;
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

# ---------------------------------------------------------------- app/Http/Controllers/ScanPhotoController.php
mkdir -p 'app/Http/Controllers'
cat > 'app/Http/Controllers/ScanPhotoController.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Http\Controllers;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Models\PhotoSetting;
use App\Support\Photos\BoxPhotos;
use App\Support\ScanModes;
use Illuminate\Http\JsonResponse;
use Illuminate\Http\Request;

/**
 * Scan app: a box photo sent in the back (board 51), so the crew scans the next box while it uploads.
 * Only for a box this person just scanned in the Scan app (kept in the session for 2 hours).
 */
class ScanPhotoController extends Controller
{
    public function store(Request $request): JsonResponse
    {
        $data = $request->validate([
            'photo' => 'required|image|max:12288',
            'invoice_id' => 'required|integer',
            'condition' => 'nullable|string|in:'.implode(',', array_keys(BoxPhoto::CONDITIONS)),
            'note' => 'nullable|string|max:250',
        ], ['photo.image' => 'That file is not a photo.']);

        $ok = session('scan-app.photo-ok', [])[(int) $data['invoice_id']] ?? null;
        $user = $request->user();
        // Part 105: a box sorted in Sort to trips (no scan mode: the step and trip come with it)
        if ($ok && ($ok['mode'] ?? null) === 'sort' && ($ok['at'] ?? 0) >= now()->subHours(2)->timestamp) {
            $step = (string) ($ok['step'] ?? 'load');
            if (! PhotoSetting::current()->allows($step)) {
                return response()->json(['message' => 'Photos are off for this scan.'], 403);
            }
            $note = trim('Sort to trips'.(! empty($data['note']) ? ' · '.$data['note'] : ''));
            $photo = BoxPhotos::store($request->file('photo'), $step, Invoice::findOrFail((int) $data['invoice_id']), (array) ($ok['context'] ?? []), $user, $data['condition'] ?? null, $note);

            return response()->json(['id' => $photo->id, 'issue' => $photo->condition && $photo->condition !== 'good']);
        }
        $mode = $ok ? (ScanModes::for($user)[$ok['mode']] ?? null) : null;
        if (! $ok || ! $mode || ($ok['at'] ?? 0) < now()->subHours(2)->timestamp) {
            return response()->json(['message' => 'Scan the box again, then take the photo.'], 403);
        }
        $station = app($mode['class']);
        $station->data = [$mode['field'] => $ok['choice']];
        $step = $station->photoStep();
        if (! $step || ! PhotoSetting::current()->allows($step)) {
            return response()->json(['message' => 'Photos are off for this scan.'], 403);
        }
        $invoice = Invoice::findOrFail((int) $data['invoice_id']);
        // Part 78 (board 117): a photo of a box verified before (the phone hung) is marked "added later"
        $note = $data['note'] ?? null;
        if (! empty($ok['later'])) {
            $note = trim(($note ? $note.' · ' : '').'added later');
        }
        $photo = BoxPhotos::store($request->file('photo'), $step, $invoice, $station->photoContext(), $user, $data['condition'] ?? null, $note);

        // Part 72: tell the phone when a photo that is not Good made (or joined) an Invoice issue
        return response()->json(['id' => $photo->id, 'issue' => $photo->condition && $photo->condition !== 'good']);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- resources/views/filament/scan/sort-photo.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/sort-photo.blade.php' <<'DISPATCH_FILE_END_2'
{{-- Part 105 (board 140): a copy of the Load truck condition + photo, for the box just sorted --}}
@php($condOrder = array_keys($conditions))
@php($ci = max(0, (int) array_search($condition ?? 'good', $condOrder, true)))
<div class="ds-so__photo" style="display: flex; flex-direction: column; gap: .5rem; margin-top: .25rem" wire:key="so-photo-{{ $photoBox->id }}-{{ $n }}">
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
         x-data="{ rendered: @js($shots->pluck('id')->all()), inv: {{ (int) $photoBox->id }}, code: @js($photoBox->invoice), busy: false, msg: null,
            mine() { return window.dsPhotos ? window.dsPhotos.of(this.inv).filter((i) => ! this.rendered.includes(i.serverId)) : [] },
            info() { return { invoiceId: this.inv, code: this.code, condition: $wire.condition, note: $wire.note, url: @js(route('scan.box-photo')) } },
            async here() {
                if (this.busy) return; this.busy = true; this.msg = null;
                if (! window.dsPhotoCam) { this.busy = false; return this.app(); }
                const cond = { good: 'Good', damaged: 'Damaged', wet: 'Wet', open: 'Open' }[$wire.condition] || '';
                for (;;) {
                    const f = await window.dsPhotoCam.open({ title: this.code + (cond ? ' · ' + cond : ''), count: this.mine().length + this.rendered.length });
                    if (! f) { this.msg = 'Not saved. Tap Take photo again.'; break; }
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
        <p class="ds-snap__note" x-text="msg || (mine().length ? 'Uploads in the back. You can scan the next box now.' : (['damaged', 'wet', 'open'].includes($wire.condition) ? 'Damaged: take a photo. Camera app for a close-up with flash.' : 'Photo optional · Take photo opens the big camera: aim, tap to focus, then the white button.'))"></p>
    </div>
    @if ($needPhoto)
        <p @class(['ds-lc__need', 'is-nag' => $photoNag > 0]) wire:key="so-need-{{ $photoNag }}">📷 A photo of this box is required. Take one, then scan the next box.</p>
    @endif
    {{-- a photo that is not Good made an Invoice issue (Part 72) --}}
    <span class="hidden" x-data x-on:ds-photo-issue.window="$wire.$refresh()"></span>
    @if (\App\Support\Boxes\DamageIssues::ready() && ($madeIssue = \App\Models\Invoiceissue::where('invoice_id', $photoBox->id)->where('source', 'like', 'scan:%')->where('created_at', '>=', now()->subDay())->latest('id')->first()))
        <p class="ds-snap__issue">→ Invoice issue made · {{ $madeIssue->boxissue?->issue_type ?? 'issue' }} · the office is told</p>
    @endif
</div>
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/scan/sort.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/sort.blade.php' <<'DISPATCH_FILE_END_3'
<x-filament-panels::page>
@php($pct = fn ($a, $b) => $b ? min(100, (int) round($a / $b * 100)) : 0)
<div class="ds-sa ds-so"
     x-data="{
        beep(f, ms, at) { try { const c = this.ctx || (this.ctx = new (window.AudioContext || window.webkitAudioContext)()); const o = c.createOscillator(); const g = c.createGain(); o.frequency.value = f; o.type = 'square'; g.gain.value = 0.08; o.connect(g); g.connect(c.destination); o.start(c.currentTime + at); o.stop(c.currentTime + at + ms / 1000); } catch (e) {} },
        feedback(k) {
            if (k === 'bad') { if (navigator.vibrate) navigator.vibrate([200, 80, 200, 80, 200]); this.beep(380, 180, 0); this.beep(380, 180, 0.28); this.beep(380, 180, 0.56); }
            else if (k === 'warn') { if (navigator.vibrate) navigator.vibrate([120, 60, 120]); this.beep(520, 160, 0); this.beep(520, 160, 0.25); }
            else if (navigator.vibrate) navigator.vibrate(60);
        }
     }"
     x-on:ds-sort-result.window="feedback($event.detail.kind)">

    {{-- ============================== pick the trips ============================== --}}
    @if ($screen === 'pick')
        <section class="ds-sa__screen ds-so__pick" wire:key="so-pick">
            <a href="{{ $homeUrl }}" class="ds-sa__pill"><span aria-hidden="true">‹</span> Back</a>
            <header class="ds-sa__title ds-sa__title--help"><span><small>🛣️ Sort to trips</small><strong>Which trips are you filling?</strong></span>
                <button type="button" class="ds-sa__help" x-on:click="$dispatch('open-help', { slug: 'scan-tips' })" aria-label="Help">?</button></header>
            {{-- Part 68: what you fill now --}}
            <div class="ds-so__kinds" role="tablist" aria-label="Trips to fill">
                @foreach ($kinds as $k)
                    <button type="button" role="tab" wire:click="setKind(@js($k['key']))" aria-selected="{{ $kind === $k['key'] ? 'true' : 'false' }}" @class(['is-on' => $kind === $k['key']]) wire:key="so-k-{{ $k['key'] }}">
                        <b>{{ $k['label'] }}</b><small>{{ $k['n'] }} {{ Str::plural('trip', $k['n']) }}</small></button>
                @endforeach
            </div>
            <p class="ds-so__lead">{{ ['direct' => 'Trips on your routes: your trucks deliver to the customer.', 'hub' => 'Trips going to a hub or partner hub: they deliver.', 'wh' => 'Trips going to another warehouse.'][$kind] }} Tick every trip you fill now, then scan any box off the pile. A box for another kind is put back.</p>

            @if ($suggest && ($suggest['missing'] || $suggest['open']))
                <div class="ds-so__suggest">
                    <b>✦ Suggestion for today</b>
                    @foreach ($suggest['open'] as $s)<span><i style="background: {{ $s['color'] }}"></i>Open {{ $s['name'] }} · {{ $s['wait'] }} {{ Str::plural('box', $s['wait']) }} waiting</span>@endforeach
                    @foreach ($suggest['missing'] as $s)<span class="is-warn"><i style="background: {{ $s['color'] }}"></i>{{ $s['name'] }}: {{ $s['wait'] }} {{ Str::plural('box', $s['wait']) }} waiting, no trip yet. Ask the office (Plan trips › By route).</span>@endforeach
                </div>
            @endif

            @forelse ($open as $t)
                @php($on = in_array($t['id'], $tick, true))
                <button type="button" wire:click="toggle({{ $t['id'] }})" @class(['ds-so__trip', 'is-on' => $on]) wire:key="so-t-{{ $t['id'] }}">
                    <span class="ds-so__tick">{{ $on ? '✓' : '' }}</span>
                    <span class="ds-so__tname"><b><i style="background: {{ $t['color'] }}"></i>{{ $t['name'] }} · {{ $t['number'] }}</b>
                        <small>{{ $t['plate'] ? 'Truck '.$t['plate'] : 'No truck yet' }} · {{ $t['boxes'] }} {{ Str::plural('box', $t['boxes']) }} · {{ \App\Support\BoxSizes::fmt($t['space']) }}/{{ $t['cap'] }} space{{ $t['date'] ? ' · '.$t['date'] : '' }}</small></span>
                </button>
            @empty
                <div class="ds-sa__note">{{ ['direct' => 'No open route trips. The office makes them in Plan trips › 🛣️ By route, or New trip by hand with a route.', 'hub' => 'No open trips to a hub. The office makes them in New trip (deliver by: a hub).', 'wh' => 'No open trips to another warehouse. The office makes them in Warehouse trips.'][$kind] }}</div>
            @endforelse

            <button type="button" class="ds-sa__primary ds-so__start" wire:click="start" @disabled(! $tick) x-on:click="window.dsWarmCamera && window.dsWarmCamera(@js($scanner['formats']))">Start sorting ({{ count($tick) }} {{ Str::plural('trip', count($tick)) }})</button>
        </section>
    @endif

    {{-- ============================== scan ============================== --}}
    @if ($screen === 'scan')
        <section class="ds-sa__screen ds-sa__scan" wire:key="so-scan">
            <div class="ds-sa__cam" wire:ignore x-data="barcodeScanner(@js($scanner))">
                <video x-ref="video" playsinline muted autoplay></video>
                <div class="ds-sa__frame" x-bind:class="{ 'is-hit': flash }"><i></i><i></i><i></i><i></i><span x-show="scanning" class="ds-sa__sweep"></span></div>
                <p class="ds-sa__camtext" x-show="loading" x-cloak>Starting camera…</p>
                <p class="ds-sa__camtext is-error" x-show="error" x-text="error" x-cloak></p>
                <p class="ds-sa__camtext is-hint" x-show="hint && ! error" x-text="hint" x-cloak></p>
                {{-- Part 63: torch, 2× zoom for far labels, type the number when the label is torn --}}
                <div class="ds-so__tools">
                    <button type="button" x-show="torchSupported" x-cloak x-on:click="toggleTorch()" x-bind:class="{ 'is-on': torchOn }" aria-label="Torch">🔦</button>
                    <button type="button" x-show="zoomSupported" x-cloak x-on:click="toggleZoom()" x-bind:class="{ 'is-on': zoomOn }" aria-label="Zoom" x-text="zoomOn ? '2×' : '1×'">1×</button>
                    <button type="button" x-on:click="$root.querySelector('.ds-sa__type input')?.focus()" aria-label="Type the box number">⌨️</button>
                </div>
                <p class="ds-so__aim" x-show="scanning" x-cloak>Hold the label inside the box · it scans by itself</p>
                <div class="ds-sa__controls">
                    <label class="ds-sa__type">
                        <input type="text" x-model="manualCode" x-on:keydown.enter.prevent="submitManual()" placeholder="Type or use a handheld scanner" autocomplete="off" autocapitalize="characters" spellcheck="false" enterkeyhint="go" aria-label="Box number">
                        <button type="button" x-on:click="submitManual()" aria-label="Find">→</button>
                    </label>
                    <div class="ds-sa__buttons">
                        <button type="button" class="ds-sa__round is-text" wire:click="undo">↶ Undo</button>
                        <button type="button" class="ds-sa__shutter" x-on:click="toggle()" x-bind:aria-label="scanning ? 'Stop camera' : 'Start camera'">
                            <span x-bind:class="{ 'is-live': scanning }"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"><path d="M4 8V5a1 1 0 0 1 1-1h3M16 4h3a1 1 0 0 1 1 1v3M20 16v3a1 1 0 0 1-1 1h-3M8 20H5a1 1 0 0 1-1-1v-3M7 12h10"/></svg></span>
                        </button>
                        <button type="button" class="ds-sa__round is-text" wire:click="done">Done</button>
                    </div>
                </div>
            </div>

            <header class="ds-sa__bar">
                <button type="button" class="ds-sa__back" wire:click="back" aria-label="Back">‹</button>
                <span class="ds-sa__bartext"><small>🛣️ Sort to trips</small><strong>{{ $kindLabel }} · {{ $mine->count() }} {{ Str::plural('trip', $mine->count()) }} · {{ $mine->pluck('name')->join(', ') }}</strong></span>
                <span class="ds-sa__count"><strong>{{ $mine->sum('boxes') }}</strong><small>on the trucks</small></span>
                @include('filament.voice.mute')
                @include('filament.chat.bubble', ['url' => \App\Filament\Scan\Pages\Chat::getUrl()])
            </header>
            <div class="ds-so__chips">
                @foreach ($mine as $i => $t)
                    <span><i style="background: {{ $t['color'] }}"></i><b>{{ $t['name'] }}</b><small>{{ \App\Support\BoxSizes::fmt($t['space']) }}/{{ $t['cap'] }}</small><em><u style="width: {{ $pct($t['space'], $t['cap']) }}%; background: {{ $t['color'] }}"></u></em></span>
                @endforeach
            </div>

            @if ($res && ! $bad)
                <div @class(['ds-so__sheet', 'is-ok' => $res['kind'] === 'ok', 'is-warn' => $res['kind'] !== 'ok']) style="{{ $res['kind'] === 'ok' && $res['color'] ? '--c: '.$res['color'] : '' }}" wire:key="so-res-{{ $n }}">
                    <span class="ds-so__grab"></span>
                    <small>{{ $res['code'] }}{{ $res['kind'] === 'ok' ? ' · ✓ sorted' : '' }}</small>
                    @if ($res['kind'] === 'ok')<small class="ds-so__take">Take it to</small>@endif
                    <b @class(['ds-so__route' => $res['kind'] === 'ok'])>{{ $res['kind'] === 'ok' && ! empty($res['rname']) ? $res['rname'] : $res['big'] }}</b>
                    <span>{{ $res['sub'] }}</span>
                    @if (! empty($res['set']))
                        <span @class(['ds-so__set', 'is-done' => $res['set']['left'] === 0])>
                            <b>{{ $res['set']['left'] === 0 ? '✓ Set complete · '.$res['set']['total'].' of '.$res['set']['total'] : 'Box '.$res['set']['on'].' of '.$res['set']['total'].' · '.$res['set']['name'] }}</b>
                            <small>{{ $res['set']['left'] === 0 ? 'All of '.$res['set']['name'].'\'s boxes are on this trip' : $res['set']['left'].' more '.Str::plural('box', $res['set']['left']).' of this set still in the pile'.($res['set']['where'] ? ' · '.$res['set']['where'] : '') }}</small>
                            <span class="ds-so__dots">@foreach ($res['set']['dots'] as $d)<i @class(['is-'.$d['state']])>{{ $d['n'] }}{{ $d['state'] === 'ok' ? ' ✓' : ($d['state'] === 'now' ? ' now' : '') }}</i>@endforeach</span>
                        </span>
                    @elseif ($res['combo'])<span class="ds-so__combo">📦📦 {{ $res['combo'] }}</span>@endif
                    @if ($photoBox)
                        @include('filament.scan.sort-photo')
                    @endif
                    <button type="button" wire:click="ok">{{ $needPhoto ? 'Take a photo first' : $res['btn'] }}</button>
                </div>
            @endif

            @if ($res && $bad)
                <div class="ds-so__stop" wire:key="so-bad-{{ $n }}" role="alertdialog" aria-label="Not allowed">
                    <span class="ds-so__x"><svg viewBox="0 0 24 24" width="56" height="56" fill="none" stroke="currentColor" stroke-width="3.2" stroke-linecap="round"><path d="M6 6l12 12M18 6L6 18"/></svg></span>
                    <b class="ds-so__no">NOT ALLOWED</b>
                    <span class="ds-so__sound">🔊 “Not allowed. Put it back.” · 📳 vibrate</span>
                    <small>{{ $res['code'] }}</small>
                    <b class="ds-so__why">{{ $res['big'] }}</b>
                    <span>{{ $res['sub'] }}</span>
                    <span class="ds-so__rules">❌ <b>Not added</b> to any trip.<br>📋 The office sees it (Sort to trips).<br>🔒 Only the office can put it on a trip anyway.</span>
                    <button type="button" wire:click="ok">{{ $res['btn'] }}</button>
                    <small>You can scan again after you tap the button.</small>
                </div>
            @endif
        </section>
    @endif

    {{-- ============================== done: load order ============================== --}}
    @if ($screen === 'done')
        <section class="ds-sa__screen ds-so__done" wire:key="so-done">
            <button type="button" class="ds-sa__pill" wire:click="back"><span aria-hidden="true">‹</span> Back to sorting</button>
            <header class="ds-sa__title ds-sa__title--help"><span><small>🛣️ Sort to trips</small><strong>Load the trucks in this order</strong></span></header>
            @if ($sets->isNotEmpty())
                <div class="ds-so__sets">
                    <b>⚠ {{ $sets->count() }} {{ Str::plural('set', $sets->count()) }} not complete</b>
                    <small>Do not let the truck leave without these boxes.</small>
                    @foreach ($sets as $c)
                        <span wire:key="so-set-{{ $c['inv'] }}"><strong>{{ $c['name'] }} · {{ $c['inv'] }} · {{ $c['have'] }} of {{ $c['total'] }}{{ $c['trip'] ? ' · '.$c['trip'] : '' }}</strong>
                            @foreach ($c['missing'] as $m)<small>Missing {{ $m['inv'] }} · {{ $m['where'] }}</small>@endforeach</span>
                    @endforeach
                </div>
            @endif
            <p class="ds-so__lead">The last stop goes on the truck first, so the first stop is at the door. Then use Load truck as usual.</p>
            @foreach ($stops as $i => $s)
                <div class="ds-so__load" wire:key="so-l-{{ $s['info']['id'] }}">
                    <span class="ds-so__lhead"><i style="background: {{ $s['info']['color'] }}"></i><b>{{ $s['info']['name'] }}</b><small>{{ $s['info']['number'] }}{{ $s['info']['plate'] ? ' · '.$s['info']['plate'] : '' }} · {{ $s['info']['boxes'] }} {{ Str::plural('box', $s['info']['boxes']) }}</small></span>
                    @forelse (collect($s['stops'])->sortBy('load') as $st)
                        <span class="ds-so__stop-row"><em>{{ $st['load'] }}</em><span>Load {{ $st['city'] }}<small>{{ $st['province'] }} · stop {{ count($s['stops']) - $st['load'] + 1 }}</small></span><b>{{ $st['boxes'] }}</b></span>
                    @empty
                        <small class="ds-sa__note">No boxes on this trip yet.</small>
                    @endforelse
                </div>
            @endforeach
            <a href="{{ $homeUrl }}" class="ds-sa__primary ds-so__start">Finish · back to the Scan app</a>
        </section>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/SortTripsPart56Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SortTripsPart56Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Scan\Pages\ScanApp;
use App\Filament\Scan\Pages\SortTrips;
use App\Filament\Warehouse\Pages\PlanTrips;
use App\Filament\Warehouse\Pages\SortLive;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\SortScan;
use App\Models\Warehouses\WarehouseRoute;
use App\Services\TripAssignment;
use App\Support\Warehouses\RoutePlan;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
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
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true]);
    Truck::query()->update(['is_assigned' => false, 'is_active' => true]);
    DB::table('hub_areas')->delete();
    $trucks = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('id')->get();
    $this->t1 = $trucks[0];
    $this->t2 = $trucks[1] ?? $trucks[0];
    $base = Invoice::firstOrFail();
    $n = 0;
    $this->box = function (string $prov, string $city, ?string $no = null, array $more = []) use ($base, &$n) {
        $n++;
        $i = $base->replicate();
        $i->forceFill(array_merge(['invoice' => $no ?? 'S'.str_pad((string) $n, 5, '0', STR_PAD_LEFT), 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true,
            'is_assigned' => false, 'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'boxtype' => 'Regular',
            'receiver_name' => 'Customer '.$n, 'receiver_mobile_no' => '0917'.str_pad((string) $n, 7, '0', STR_PAD_LEFT), 'set_key' => null], $more))->save();

        return $i->fresh();
    };
    $this->south = Routes::save($this->wh->id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => [], 'truck_id' => $this->t1->id], $this->user);
    $this->cav = Routes::save($this->wh->id, null, ['name' => 'Cavite', 'color' => '#f59e0b', 'days' => [], 'truck_id' => $this->t2->id], $this->user);
    $off = collect(Routes::DAYS)->keys()->reject(fn ($d) => $d === strtolower(today()->format('D')))->values()->all();
    $this->bat = Routes::save($this->wh->id, null, ['name' => 'Batangas', 'color' => '#0ea5a4', 'days' => array_slice($off, 0, 2), 'truck_id' => null], $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Parañaque', true, $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Pasay', true, $this->user);
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, true, $this->user);
    Routes::setPlace($this->wh->id, $this->bat->id, 'Batangas', 'Lipa', true, $this->user);
    Routes::forget();
});

it('plans Direct by route on Plan trips: one trip per route, off-day routes switched off with a suggestion, and creates trips with their route', function () {
    foreach (range(1, 3) as $i) {
        ($this->box)('Metro Manila', 'Parañaque');
    }
    ($this->box)('Metro Manila', 'Pasay');
    ($this->box)('Cavite', 'Bacoor');
    ($this->box)('Cavite', 'Imus');
    ($this->box)('Batangas', 'Lipa');
    ($this->box)('Laguna', 'Calamba'); // no route

    $page = Livewire::test(PlanTrips::class)->assertSee('By route')->assertSet('planMode', 'route')
        ->assertSee('MM-South')->assertSee('Cavite')->assertSee('Not a day of this route')->assertSee('No route · 1 box');
    $trips = collect($page->get('routeTrips'));
    $south = $trips->firstWhere('route', $this->south->id);
    $bat = $trips->firstWhere('route', $this->bat->id);
    expect($south['boxes'])->toBe(4)->and($south['on'])->toBeTrue()->and($south['truck_id'])->toBe($this->t1->id)
        ->and($bat['on'])->toBeFalse()->and($bat['mergeInto'])->not->toBeNull();

    $page->call('mergeRouteTrip', $trips->search(fn ($t) => $t['route'] === $this->bat->id));
    expect(collect($page->get('routeTrips'))->pluck('name')->join('|'))->toContain(' + Batangas');

    $page->call('createRouteAll')->assertHasNoErrors();
    $made = Deliverylog::whereNotNull('route_id')->get();
    expect($made)->toHaveCount(2)->and($made->pluck('route_id')->sort()->values()->all())->toBe([$this->south->id, $this->cav->id])
        ->and(Tripinvoice::where('deliverylog_id', $made->firstWhere('route_id', $this->south->id)->id)->count())->toBe(5) // 4 + Lipa (Batangas put on MM-South)
        ->and(Invoice::where('receiver_city', 'Lipa')->value('is_assigned'))->toBeTruthy()
        ->and(Invoice::where('receiver_city', 'Calamba')->value('is_assigned'))->toBeFalsy();

    $page->call('setPlanMode', 'ai')->assertSet('planMode', 'ai');
    expect(RoutePlan::byRoute($this->wh->id))->toBeFalse();
});

it('splits a route that is bigger than its truck', function () {
    $this->t1->forceFill(['capacity' => 2, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Parañaque');
    ($this->box)('Metro Manila', 'Pasay');
    $page = Livewire::test(PlanTrips::class);
    $south = collect($page->get('routeTrips'))->where('route', $this->south->id)->values();
    expect($south)->toHaveCount(2)->and($south[0]['name'])->toBe('MM-South · 1/2')->and($south[0]['split'])->toBeTrue();
});

function routeTrip(object $t, int $routeId, ?int $truckId): Deliverylog
{
    return Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $t->user->logistichub_id,
        'assigned_to' => $t->user->logistichub_id, 'user_id' => $t->user->id, 'made_by' => 'manual', 'route_id' => $routeId, 'truck_id' => $truckId]);
}

it('sorts a scanned box onto the trip of its route, and refuses the rest', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id, $b->id]);
    $p = ($this->box)('NCR', 'Paranaque City', 'SRT001');
    ($this->box)('Cavite', 'Bacoor', 'SRT002');
    ($this->box)('Batangas', 'Lipa', 'SRT003');
    ($this->box)('Laguna', 'Calamba', 'SRT004');
    $other = routeTrip($this, $this->south->id, null);
    $on = ($this->box)('Metro Manila', 'Pasay', 'SRT005');
    app(TripAssignment::class)->addToDeliveryTrip($other, [$on]);

    $r = Sorter::scan($this->user, $ids, 'srt001');
    expect($r['kind'])->toBe('ok')->and($r['big'])->toBe('➜ MM-South')->and($r['trip'])->toBe($a->id)
        ->and(Tripinvoice::where('deliverylog_id', $a->id)->where('invoice_id', $p->id)->exists())->toBeTrue();
    expect(Sorter::scan($this->user, $ids, 'SRT002')['big'])->toBe('➜ Cavite')
        ->and(Sorter::scan($this->user, $ids, 'SRT001')['kind'])->toBe('dup')
        ->and(Sorter::scan($this->user, $ids, 'SRT003'))->toMatchArray(['kind' => 'wrong_route', 'big' => 'Not for these trips', 'btn' => 'OK, I\'ll put it back'])
        ->and(Sorter::scan($this->user, $ids, 'SRT004')['kind'])->toBe('no_route')
        ->and(Sorter::scan($this->user, $ids, 'SRT005')['kind'])->toBe('other_trip')
        ->and(Sorter::scan($this->user, $ids, 'NOPE1')['kind'])->toBe('unknown');

    // the truck is full: not added
    $this->t1->forceFill(['capacity' => 1, 'reserve_pct' => 0])->save();
    ($this->box)('Metro Manila', 'Pasay', 'SRT006');
    expect(Sorter::scan($this->user, $ids, 'SRT006')['kind'])->toBe('full')
        ->and(Invoice::where('invoice', 'SRT006')->value('is_assigned'))->toBeFalsy();

    // undo takes the last box back off its trip
    expect(Sorter::undo($this->user))->toBe('SRT002')
        ->and(Invoice::where('invoice', 'SRT002')->value('is_assigned'))->toBeFalsy()
        ->and(SortScan::where('result', 'ok')->whereNotNull('undone_at')->count())->toBe(1);
});

it('tells the picker about a combo that is not whole, and gives the load order', function () {
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $ids = Sorter::select($this->user, [$a->id]);
    $same = ['receiver_name' => 'Ana Cruz', 'receiver_mobile_no' => '09170000001'];
    ($this->box)('Metro Manila', 'Parañaque', 'CMB001', $same);
    ($this->box)('Metro Manila', 'Parañaque', 'CMB002', $same);
    ($this->box)('Metro Manila', 'Pasay', 'CMB003');
    $r = Sorter::scan($this->user, $ids, 'CMB001');
    expect($r['combo'])->toContain('1 of 2 boxes')->and($r['combo'])->toContain('Find 1 more');
    expect(Sorter::scan($this->user, $ids, 'CMB002')['combo'])->toContain('all 2 on this truck');
    Sorter::scan($this->user, $ids, 'CMB003');
    $order = Sorter::loadOrder($a);
    expect(collect($order)->pluck('city')->all())->toBe(['Parañaque', 'Pasay'])
        ->and($order[0]['load'])->toBe(2)->and($order[1]['load'])->toBe(1);
});

it('runs Sort to trips in the Scan app: pick the trips, scan, NOT ALLOWED blocks until OK, done shows the load order', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $b = routeTrip($this, $this->cav->id, $this->t2->id);
    ($this->box)('Metro Manila', 'Pasay', 'APP001');
    ($this->box)('Batangas', 'Lipa', 'APP002');
    ($this->box)('Cavite', 'Imus', 'APP003');

    Livewire::test(ScanApp::class)->call('loadHome')->assertSee('Sort to trips')->assertSee('Direct, hub or warehouse trips'); // Part 68
    $page = Livewire::test(SortTrips::class)->assertSee('Which trips are you filling?')->assertSee('MM-South')->assertDontSee('Dock 1')
        ->set('tick', [])->call('toggle', $b->id)->call('toggle', $a->id)->call('start')->assertSet('screen', 'scan')->assertSet('picked', [$b->id, $a->id])
        ->call('sortScan', 'APP001')->assertSee('Take it to')->assertSee('MM-South')->assertDontSee('DOCK')->assertDispatched('ds-sort-result', kind: 'ok')
        ->call('sortScan', 'APP002')->assertSee('NOT ALLOWED')->assertSee('Not for these trips')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'APP003'); // blocked until OK
    expect(Invoice::where('invoice', 'APP003')->value('is_assigned'))->toBeFalsy();
    $page->call('ok')->call('sortScan', 'APP003')->assertSee('Take it to')->assertSee('Cavite');
    $page->call('done')->assertSee('Load the trucks in this order')->assertSee('Load Pasay');
    expect(Sorter::selection($this->user))->toBe([$b->id, $a->id]);
});

it('shows the office the live view, suggests a route for a no-route box, and writes the end-of-sort note', function () {
    $a = routeTrip($this, $this->cav->id, $this->t2->id);
    $ids = Sorter::select($this->user, [$a->id]);
    ($this->box)('Cavite', 'Silang', 'LIV001');
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, false, $this->user); // Cavite has only its cities now
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', 'Bacoor', true, $this->user);
    Routes::forget();
    expect(Sorter::scan($this->user, $ids, 'LIV001')['kind'])->toBe('no_route');
    $s = SortAi::routeFor($this->wh->id, 'Cavite', 'Silang');
    expect($s['route'])->toBe($this->cav->id)->and($s['ai'])->toBeFalse();
    expect(SortAi::routeFixes($this->wh->id, $this->user->logistichub_id)[0]['city'])->toBe('Silang');

    Livewire::test(SortLive::class)->assertSee('Sort to trips')->assertSee('Trips filling up')->assertSee('Not allowed today')->assertSee('LIV001')
        ->assertSee('Add Silang to Cavite')->call('addPlace', 'Cavite', 'Silang', $this->cav->id)
        ->call('writeNote')->assertSee('1 not allowed (1 no route)');
    Routes::forget();
    expect(Routes::routeIdFor($this->wh->id, 'Cavite', 'Silang'))->toBe($this->cav->id);

    $sug = SortAi::tripsToOpen($this->user, [Sorter::info($a)], ['x' => 0] + [$this->south->id => 3, $this->cav->id => 2]);
    expect(collect($sug['missing'])->pluck('name')->all())->toContain('MM-South')->and(collect($sug['open'])->pluck('name')->all())->toContain('Cavite');
});

it('keeps Sort to trips and By route out of other panels and warehouses without routes', function () {
    WarehouseRoute::query()->update(['is_active' => false]);
    Routes::forget();
    // Part 68: Sort also shows for trips to a hub or another warehouse; none open here
    Deliverylog::query()->update(['is_active' => false]);
    \App\Models\Whdeliverylog::query()->update(['is_active' => false]);
    expect(Sorter::allowed($this->user))->toBeFalse();
    Livewire::test(PlanTrips::class)->assertDontSee('By route');
});

it('puts Sort to trips as a wide card on top of Daily work so the rest pair up in 2 columns', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    routeTrip($this, $this->south->id, $this->t1->id);

    $html = Livewire::test(ScanApp::class)->call('loadHome')->html();
    $daily = \Illuminate\Support\Str::between($html, 'Daily work', 'ds-sa__label');
    expect(substr_count($daily, 'is-wide'))->toBeGreaterThanOrEqual(1)
        ->and(strpos($daily, 'Sort to trips'))->toBeLessThan(strpos($daily, 'Unload container') ?: PHP_INT_MAX)
        ->and(preg_match('/ds-sh__tile is-wide[^>]*>\s*<span class="ds-sh__chip">.*?<strong>Sort to trips/s', $daily))->toBe(1);
});

it('shows only trips of the user own warehouse routes when two warehouses share one hub (Part 58d)', function () {
    $tarlac = $this->wh->replicate();
    $tarlac->forceFill(['name' => 'Tarlac'])->save();
    $tarlacUser = $this->user->replicate();
    $tarlacUser->forceFill(['email' => 'tarlac@example.com', 'warehouse_id' => $tarlac->id])->save();
    $tc = Routes::save($tarlac->id, null, ['name' => 'Tarlac City', 'color' => '#7c3aed', 'days' => [], 'truck_id' => null], $tarlacUser);
    Routes::forget();

    $cavTrip = routeTrip($this, $this->south->id, $this->t1->id);
    $tarTrip = routeTrip($this, $tc->id, $this->t2->id);

    expect(Sorter::openTrips($this->user)->pluck('id')->all())->toBe([$cavTrip->id])
        ->and(Sorter::openTrips($tarlacUser)->pluck('id')->all())->toBe([$tarTrip->id])
        ->and(Sorter::select($this->user, [$cavTrip->id, $tarTrip->id]))->toBe([$cavTrip->id]);
});

it('Part 63: a customer set shows its dots, says set complete by voice, and Done lists the sets not complete (Part 62 voice)', function () {
    $trip = routeTrip($this, $this->south->id, $this->t1->id);
    $a = ($this->box)('Metro Manila', 'Parañaque', 'SET-1', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz']);
    $b = ($this->box)('Metro Manila', 'Parañaque', 'SET-2', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz']);
    $c = ($this->box)('Metro Manila', 'Parañaque', 'SET-3', ['receiver_mobile_no' => '09170009999', 'receiver_name' => 'Juan Cruz', 'is_verified' => false]);
    Filament::setCurrentPanel(Filament::getPanel('scan'));

    $page = Livewire::test(SortTrips::class)->set('tick', [$trip->id])->call('start')->call('sortScan', 'SET-1');
    expect($page->get('res.set.total'))->toBe(3)->and($page->get('res.set.left'))->toBe(2)
        ->and(collect($page->get('res.set.dots'))->pluck('state')->all())->toBe(['now', 'wait', 'wait'])
        ->and($page->get('res.set.where'))->toContain('not unloaded yet');
    $page->assertSee('Box 1 of 3 · Juan Cruz')->assertDispatched('ds-voice', text: 'M M South, 2 more in the set');

    $page->call('sortScan', 'SET-2')->assertDispatched('ds-voice', text: 'M M South, 1 more in the set');
    $page->call('done')->assertSee('1 set not complete')->assertSee('Missing SET-3 · not unloaded yet')
        ->assertDispatched('ds-voice', text: '1 set not complete');

    $c->forceFill(['is_verified' => true])->save();
    $page->call('back')->call('start')->call('sortScan', 'SET-3');
    expect($page->get('res.set.left'))->toBe(0);
    $page->assertSee('Set complete · 3 of 3')->assertDispatched('ds-voice', text: 'M M South, set complete');
    expect(Sorter::incompleteSets([$trip->id]))->toBeEmpty();

    // not allowed: by voice too
    ($this->box)('Laguna', 'Calamba', 'NOROUTE-1');
    $page->call('ok')->call('sortScan', 'NOROUTE-1')->assertDispatched('ds-voice', text: 'Not allowed. Put it back.');
});

it('Part 62: Voice settings per warehouse and hub, spelled codes, section words, and the Scan app says the section', function () {
    expect(\App\Support\Voice\Voice::spell('CB'))->toBe('C B')->and(\App\Support\Voice\Voice::spell('DVO1'))->toBe('D V O 1')
        ->and(\App\Support\Voice\Voice::spell('MM-South'))->toBe('M M South')->and(\App\Support\Voice\Voice::short('All area of Cebu'))->toBe('Cebu')
        ->and(\App\Support\Voice\Voice::short('Iloilo area'))->toBe('Iloilo');

    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->get(\App\Filament\Warehouse\Pages\Voice::getUrl())->assertOk()->assertSee('Scans that speak')->assertSee('C B, Cebu');
    Livewire::test(\App\Filament\Warehouse\Pages\Voice::class)->set('s.lang', 'tl')->set('s.steps.pick', false)->call('save');
    $v = \App\Support\Voice\Voice::forUser($this->user);
    expect($v['lang'])->toBe('tl')->and($v['steps']['pick'])->toBeFalse()
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'pick', 'success'))->toBeNull()
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'unload', 'success', ['section' => ['code' => 'CB', 'name' => 'All area of Cebu', 'kind' => 'area']]))->toBe('Sa C B, Cebu')
        ->and(\App\Support\Voice\Voice::phrase($this->user, 'unload', 'warning', ['message' => 'CV1 was already verified by Mark']))->toBe('Na-scan na')
        ->and(\App\Support\Voice\Voice::config($this->user)['lang'])->toBe('fil-PH');

    // the hub (Company) and the Admin default are separate
    $hubUser = User::where('email', 'warehouse@example.com')->firstOrFail()->replicate()->fill(['email' => 'p62-hub@example.com']);
    $hubUser->warehouse_id = null;
    $hubUser->save();
    expect(\App\Support\Voice\Voice::forUser($hubUser)['lang'])->toBe('en')
        ->and(\App\Support\Voice\Voice::driver($hubUser, 'delivered', ['left' => 2]))->toBe('Delivered, 2 left here')
        ->and(\App\Support\Voice\Voice::driver($hubUser, 'delivered', ['left' => 0]))->toBe('Delivered, stop done');
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(\App\Filament\Pages\Voice::class)->set('s.on', false)->call('save');
    expect(\App\Support\Voice\Voice::forUser($hubUser)['on'])->toBeFalse()
        ->and(\App\Support\Voice\Voice::forUser($this->user)['on'])->toBeTrue(); // Cavite saved its own

    // the Scan app says the section after an unload scan
    $this->actingAs($this->user);
    \App\Models\Boxes\WhSection::create(['warehouse_id' => $this->wh->id, 'code' => 'CB', 'name' => 'All area of Cebu', 'kind' => 'area', 'provinces' => ['Cebu'], 'color' => '#1d6fb8']);
    \App\Support\Boxes\Sections::forget();
    $cont = \App\Models\Container::where('warehouse_id', $this->wh->id)->firstOrFail()->replicate()->fill(['container_no' => 'V62', 'is_unloaded' => false, 'is_active' => true]);
    $cont->save();
    ($this->box)('Cebu', 'Mandaue', 'V62-1', ['container_id' => $cont->id, 'is_verified' => false, 'is_assigned' => false]);
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'unload')->call('pick', $cont->id)->call('scan', 'V62-1')
        ->assertSet('status', 'success')->assertDispatched('ds-voice', text: 'Sa C B, Cebu');
});

/** Part 105 (board 140): Good / Damaged + Take photo after a box is sorted, as on Load truck. */
it('asks how the sorted box looks, needs a photo for Damaged, and takes it in the back', function () {
    Filament::setCurrentPanel(Filament::getPanel('scan'));
    $a = routeTrip($this, $this->south->id, $this->t1->id);
    $box = ($this->box)('Metro Manila', 'Pasay', 'PH0001');
    ($this->box)('Metro Manila', 'Pasay', 'PH0002');

    $page = Livewire::test(SortTrips::class)->set('tick', [$a->id])->call('start')
        ->call('sortScan', 'PH0001')->assertSee('Take it to')->assertSee('How does the box look?', false)->assertSee('Take photo')
        ->call('setCondition', 'damaged')->assertSet('needPhoto', $box->id)->assertSee('Take a photo first')->assertDispatched('ds-scanner', paused: true)
        ->call('sortScan', 'PH0002')->assertSet('photoNag', 1);
    expect(Invoice::where('invoice', 'PH0002')->value('is_assigned'))->toBeFalsy();

    // the photo is sent in the back: the controller knows the box was sorted on this trip
    \Illuminate\Support\Facades\Storage::fake('box');
    $ok = session('scan-app.photo-ok')[$box->id] ?? null;
    expect($ok['mode'] ?? null)->toBe('sort')->and($ok['context']['deliverylog_id'] ?? null)->toBe($a->id);
    $this->withSession(['scan-app.photo-ok' => [$box->id => $ok]])->post(route('scan.box-photo'), [
        'photo' => \Illuminate\Http\UploadedFile::fake()->image('box.jpg', 800, 600), 'invoice_id' => $box->id, 'condition' => 'damaged', 'note' => 'corner crushed',
    ])->assertOk();
    $photo = \App\Models\BoxPhoto::where('invoice_id', $box->id)->sole();
    expect($photo->step)->toBe('load')->and($photo->condition)->toBe('damaged')->and($photo->deliverylog_id)->toBe($a->id)->and($photo->note)->toContain('Sort to trips');

    $page->call('sortScan', 'PH0002')->assertSet('needPhoto', null)->assertSee('Take it to');
    expect(Invoice::where('invoice', 'PH0002')->value('is_assigned'))->toBeTruthy();
});
DISPATCH_FILE_END_4

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="SortTripsPart56Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
