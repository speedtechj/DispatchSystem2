#!/usr/bin/env bash
#
# Dispatch System — Part 99d: Hub areas ✕ removes at once, with Undo
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part99d-hub-area-remove.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Filament/Shared/Hubs/HubAreasPage.php
mkdir -p 'app/Filament/Shared/Hubs'
cat > 'app/Filament/Shared/Hubs/HubAreasPage.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Hubs;

use App\Models\Hubs\HubArea;
use App\Models\Hubs\HubAreaRequest;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\AppSetting;
use App\Support\Hubs\HubAreas;
use App\Support\Maps\Barangays;
use App\Support\Trips\TripRules;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

/** Settings → Hub areas: which partner hub delivers each place. Admin and Super admin. */
class HubAreasPage extends Page
{
    protected string $view = 'filament.hubs.areas';

    protected static ?string $slug = 'hub-areas';

    protected static ?string $title = 'Hub areas';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-map';

    /** @var array<int, array{province?: string, city?: string, barangay?: string}> */
    public array $add = [];

    public ?array $conflict = null;

    public static function canAccess(): bool
    {
        return HubAreas::ready() && TripRules::isOffice(Auth::user());
    }

    public static function getNavigationBadge(): ?string
    {
        $n = HubAreas::pendingCount();

        return $n ? (string) $n : null;
    }

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function addPlace(int $hubId): void
    {
        $f = $this->add[$hubId] ?? [];
        if (blank($f['province'] ?? null)) {
            Notification::make()->title('Type the province')->warning()->send();

            return;
        }
        $r = HubAreas::add($hubId, $f['province'], $f['city'] ?? null, $f['barangay'] ?? null, Auth::user());
        if (isset($r['conflict'])) {
            $this->conflict = ['hub' => $hubId, 'area' => $r['conflict']->id, 'owner' => (int) $r['conflict']->logistichub_id, 'label' => $r['conflict']->label()];

            return;
        }
        $this->add[$hubId] = [];
        $this->conflict = null;
    }

    public function moveIt(): void
    {
        if ($this->conflict && ($a = HubArea::find($this->conflict['area']))) {
            HubAreas::add($this->conflict['hub'], $a->province, $a->city, $a->barangay, Auth::user(), true);
            $this->add[$this->conflict['hub']] = [];
        }
        $this->conflict = null;
    }

    public function cancel(): void
    {
        $this->conflict = null;
    }

    /** Part 99d: the last place removed with ✕, so Undo can put it back. */
    public ?array $undo = null;

    /** Part 99d: ✕ removes the place at once (no question); Undo on the card puts it back. */
    public function removeArea(int $id): void
    {
        $a = HubArea::find($id);
        if (! $a) {
            $this->undo = null;
            Notification::make()->title('Already removed')->warning()->send();

            return;
        }
        $this->undo = ['hub' => (int) $a->logistichub_id, 'province' => $a->province, 'city' => $a->city, 'barangay' => $a->barangay, 'label' => $a->label()];
        HubAreas::remove($a, Auth::user());
        $this->conflict = null;
    }

    public function undoRemove(): void
    {
        if ($u = $this->undo) {
            $r = HubAreas::add($u['hub'], $u['province'], $u['city'], $u['barangay'], Auth::user());
            if (isset($r['conflict'])) {
                Notification::make()->title($u['label'].' now belongs to '.HubAreas::name((int) $r['conflict']->logistichub_id))->body('It was given to another hub after you removed it.')->warning()->send();
            }
        }
        $this->undo = null;
    }

    public function decide(int $id, bool $yes): void
    {
        HubAreas::decide(HubAreaRequest::where('status', 'pending')->findOrFail($id), $yes, Auth::user());
    }

    /** A switched-off hub: keep its places direct (hide this warning) or give them to another hub. */
    public function keepDirect(int $hubId): void
    {
        AppSetting::put('hubs.orphan_ok.'.$hubId, '1');
    }

    public function giveTo(int $fromHub, int $toHub): void
    {
        $n = 0;
        foreach (HubArea::where('logistichub_id', $fromHub)->get() as $a) {
            $n += HubAreas::add($toHub, $a->province, $a->city, $a->barangay, Auth::user(), true)['ok'] ? 1 : 0;
        }
        Notification::make()->title($n.' places given to '.HubAreas::name($toHub))->success()->send();
    }

    protected function getViewData(): array
    {
        $areas = HubArea::query()->orderBy('province')->orderBy('city')->orderBy('barangay')->get()->groupBy('logistichub_id');
        $hubs = HubAreas::hubs()->map(fn (Logistichub $h) => ['hub' => $h, 'areas' => $areas[$h->id] ?? collect()]);
        $split = HubAreas::splitCities();

        // boxes waiting in a shared city with no barangay: they go to the city's main hub, or to Addresses to check
        $unclear = 0;
        foreach ($split as $s) {
            $unclear += Invoice::query()->where('is_verified', true)->where('is_assigned', false)->where('is_delivered', false)
                ->where('receiver_city', 'like', $s['city'].'%')->where('receiver_province', 'like', $s['province'])->limit(500)->get()
                ->filter(fn ($i) => Barangays::of($i) === null)->count();
        }

        return [
            'hubs' => $hubs, 'split' => $split, 'unclear' => $unclear,
            'requests' => HubAreaRequest::with(['hub', 'user'])->where('status', 'pending')->latest('id')->get(),
            'answered' => HubAreaRequest::with('hub')->where('status', '!=', 'pending')->latest('decided_at')->limit(3)->get(),
            'orphans' => HubAreas::orphans()->reject(fn ($o) => AppSetting::get('hubs.orphan_ok.'.$o['id'])),
            'log' => DB::table('hub_area_log')->latest('id')->limit(8)->get(),
            'colors' => ['#1d6fb8', '#c97a00', '#17895e', '#7a4fd6', '#c2410c', '#0e7490'],
            'setupUrl' => class_exists($p = str_replace('HubAreas', 'HubSetup', static::class)) && $p !== static::class ? $p::getUrl() : null,
            'provinces' => collect(HubAreas::REGIONS)->flatten()->sort()->values(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/filament/hubs/areas.blade.php
mkdir -p 'resources/views/filament/hubs'
cat > 'resources/views/filament/hubs/areas.blade.php' <<'DISPATCH_FILE_END_1'
<x-filament-panels::page>
<div class="ds-fl ds-wc">
    <div class="ds-ad__top">
        <span class="ds-te__title"><small>Settings › Hub areas · active partner hubs</small><h1>Which hub delivers each place</h1><small>One owner per place, never two. The smallest place wins: barangay, then city, then province. Places with no hub are delivered direct by the warehouse.</small></span>
        @if ($setupUrl)<a href="{{ $setupUrl }}" class="ds-te__btn is-main">+ Add a hub</a>@endif
    </div>
    <div class="ds-ha__grid">
        <div class="ds-ad__col">
            @forelse ($hubs as $i => $c)
                @php($h = $c['hub'])
                @php($color = \App\Support\Hubs\HubAreas::color($h->id))
                <section class="ds-cb__card ds-wc__card" wire:key="h-{{ $h->id }}" style="--hub: {{ $color }}">
                    <span class="ds-wc__head">
                        <span class="ds-ha__name"><i></i><span><b>{{ $h->hub_name }}</b><small>{{ $h->hub_code }}{{ $h->province ? ' · in '.collect([$h->city, $h->province])->filter()->join(', ') : ' · location not set' }}</small></span></span>
                        <span class="ds-cb__pill is-muted">{{ $c['areas']->count() }} {{ Str::plural('place', $c['areas']->count()) }}</span>
                    </span>
                    <span class="ds-wc__chips">
                        @forelse ($c['areas'] as $a)
                            <span class="ds-wc__chip ds-ha__chip" wire:key="ha-{{ $a->id }}">{{ $a->label() }}<button type="button" wire:click="removeArea({{ $a->id }})" wire:loading.attr="disabled" wire:target="removeArea({{ $a->id }})" aria-label="Remove {{ $a->label() }}" title="Remove {{ $a->label() }}">✕</button></span>
                        @empty
                            <small class="ds-te__hint">No places yet: its boxes go direct from the warehouse.</small>
                        @endforelse
                    </span>
                    @if ($undo && $undo['hub'] === $h->id)
                        {{-- Part 99d: removed at once; Undo puts it back --}}
                        <span wire:key="undo-{{ $h->id }}" style="display: flex; align-items: center; gap: .75rem; padding: .6rem .9rem; border-radius: .8rem; background: #0e2433; color: #fff; font-size: .9rem">
                            <span style="flex: 1">Removed <b>{{ $undo['label'] }}</b>. Its boxes go direct from the warehouse.</span>
                            <button type="button" wire:click="undoRemove" style="font-weight: 800; color: #f6be00; white-space: nowrap">↶ Undo</button>
                            <button type="button" wire:click="$set('undo', null)" aria-label="Hide" style="opacity: .6">✕</button>
                        </span>
                    @endif
                    <form wire:submit="addPlace({{ $h->id }})" class="ds-ha__add">
                        <input type="text" list="ha-provinces" wire:model="add.{{ $h->id }}.province" class="ds-te__input" placeholder="Province" aria-label="Province">
                        <input type="text" wire:model="add.{{ $h->id }}.city" class="ds-te__input" placeholder="City (empty = whole province)" aria-label="City">
                        <input type="text" wire:model="add.{{ $h->id }}.barangay" class="ds-te__input" placeholder="Barangay (optional)" aria-label="Barangay">
                        <button type="submit" class="ds-te__btn">Add</button>
                    </form>
                    @if ($conflict && $conflict['hub'] === $h->id)
                        <span class="ds-wc__conflict">
                            <b>{{ $conflict['label'] }} already belongs to {{ \App\Support\Hubs\HubAreas::name($conflict['owner']) }}</b>
                            <span>A place has one hub only. Move it to {{ $h->hub_name }}?</span>
                            <span class="ds-wc__btns"><button type="button" class="ds-te__btn is-main" wire:click="moveIt">Move to {{ $h->hub_name }}</button><button type="button" class="ds-te__btn ds-wc__ghost" wire:click="cancel">Cancel</button></span>
                        </span>
                    @endif
                </section>
            @empty
                <section class="ds-cb__card ds-wc__card"><b>No active partner hubs</b><small class="ds-te__hint">Add a hub first. Until a hub has places, every box goes direct from the warehouse.</small></section>
            @endforelse
            <datalist id="ha-provinces">@foreach ($provinces as $p)<option value="{{ $p }}">@endforeach</datalist>
        </div>
        <div class="ds-ad__col">
            @foreach ($split as $s)
                <section class="ds-cb__card ds-wc__card">
                    <span class="ds-wc__head"><span><b>{{ $s['city'] }}, {{ $s['province'] }}</b><small>Split city · {{ $s['known'] }} barangays seen</small></span><span class="ds-cb__pill is-warn">{{ $s['byHub']->count() + ($s['main'] ? 1 : 0) }} hubs</span></span>
                    @php($given = $s['byHub']->flatten()->count())
                    <span class="ds-ha__split"><i style="width: {{ max(4, 100 - round($given / max(1, $s['known']) * 100)) }}%; background: {{ $s['main'] ? \App\Support\Hubs\HubAreas::color($s['main']) : '#c3ccd4' }}"></i>@foreach ($s['byHub'] as $hid => $g)<i style="width: {{ round($g->count() / max(1, $s['known']) * 100) }}%; background: {{ \App\Support\Hubs\HubAreas::color((int) $hid) }}"></i>@endforeach</span>
                    <small>{{ $s['main'] ? \App\Support\Hubs\HubAreas::name($s['main']).' is the main hub: every barangay not listed below.' : 'No main hub: barangays not listed go direct.' }}</small>
                    @foreach ($s['byHub'] as $hid => $g)
                        <span class="ds-wc__towns"><b>Barangays for {{ \App\Support\Hubs\HubAreas::name((int) $hid) }}</b><span class="ds-wc__chips">@foreach ($g as $a)<span class="ds-wc__chip is-own">{{ $a->barangay }}</span>@endforeach</span></span>
                    @endforeach
                </section>
            @endforeach
            <section class="ds-cb__card ds-wc__card">
                <b class="ds-ad__h">How a box finds its hub</b>
                @foreach (['Barangay: if it is listed for a hub, that hub.', 'No barangay on the box: the barangay the AI filled in, or the one this receiver had before.', 'Still none: the city’s main hub, then the province’s hub.', 'No hub for the place: the warehouse delivers it direct.', 'Address too poor: Addresses to check (AI helps).'] as $n => $t)
                    <span class="ds-pt__how"><b>{{ $n + 1 }}</b><span>{{ $t }}</span></span>
                @endforeach
            </section>
        </div>
        <div class="ds-ad__col">
            @foreach ($orphans as $o)
                <section class="ds-ha__off">
                    <b>{{ $o['hub'] }} is off: {{ $o['places']->count() }} {{ Str::plural('place', $o['places']->count()) }} have no hub now</b>
                    <span>{{ $o['places']->map->label()->join(', ') }}. New boxes there go direct from the warehouse. Trips already going to {{ $o['hub'] }} finish as planned.</span>
                    <span class="ds-wc__btns">
                        <button type="button" class="ds-te__btn ds-ha__btnbad" wire:click="keepDirect({{ $o['id'] }})">Keep direct</button>
                        @foreach ($hubs->take(3) as $c)<button type="button" class="ds-te__btn ds-wc__ghost" wire:click="giveTo({{ $o['id'] }}, {{ $c['hub']->id }})" wire:confirm="Give these places to {{ $c['hub']->hub_name }}?">Give to {{ $c['hub']->hub_name }}</button>@endforeach
                    </span>
                </section>
            @endforeach
            <section class="ds-cb__card ds-wc__card">
                <span class="ds-wc__head"><b class="ds-ad__h">Requests from hubs</b><span @class(['ds-cb__pill', 'is-warn' => $requests->isNotEmpty(), 'is-muted' => $requests->isEmpty()])>{{ $requests->isEmpty() ? 'None waiting' : $requests->count().' waiting' }}</span></span>
                @foreach ($requests as $r)
                    <span class="ds-ha__req" wire:key="r-{{ $r->id }}">
                        <span class="ds-wc__head"><b>{{ $r->hub?->hub_name }} asks for {{ $r->label() }}</b><small>{{ $r->created_at->diffForHumans() }}</small></span>
                        <small>{{ $r->now_hub_id ? 'Now '.\App\Support\Hubs\HubAreas::name($r->now_hub_id) : 'No hub now' }}</small>
                        @if ($r->reason)<small>“{{ $r->reason }}”{{ $r->user ? ' · '.$r->user->first_name : '' }}</small>@endif
                        <span class="ds-wc__btns"><button type="button" class="ds-te__btn is-main" wire:click="decide({{ $r->id }}, true)">Approve</button><button type="button" class="ds-te__btn ds-wc__ghost" wire:click="decide({{ $r->id }}, false)">Refuse</button></span>
                    </span>
                @endforeach
                @foreach ($answered as $r)<small class="ds-te__hint">{{ $r->status === 'approved' ? '✓ Approved' : 'Refused' }}: {{ $r->label() }} → {{ $r->hub?->hub_name }}</small>@endforeach
                <small class="ds-te__hint">New boxes follow the change. Boxes already on a trip stay on it.</small>
            </section>
            <section class="ds-cb__card ds-wc__card">
                <b class="ds-ad__h">Check</b>
                <span class="ds-ha__ok">✓ No place has two hubs</span>
                @if ($split->isNotEmpty())<span class="ds-ha__ok">✓ Split cities: every barangay has one hub</span>@endif
                @if ($unclear)<span class="ds-ha__warn">{{ $unclear }} {{ Str::plural('box', $unclear) }} in a split city: barangay unclear → main hub, or Addresses to check</span>@endif
            </section>
            <section class="ds-cb__card ds-wc__card">
                <b class="ds-ad__h">Changes</b>
                @forelse ($log as $l)<small class="ds-te__hint">{{ \Illuminate\Support\Carbon::parse($l->created_at)->format('M j') }} · {{ $l->text }}</small>
                @empty<small class="ds-te__hint">No changes yet.</small>@endforelse
            </section>
        </div>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/HubAreaRemovePart99dTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/HubAreaRemovePart99dTest.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\Hubs\HubArea;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Hubs\HubAreas;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 99d: ✕ on a hub's place removes it at once; Undo puts it back. */
it('removes a place with one click and can undo it', function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail()->assignRole('super_admin'));
    $hub = Logistichub::where('is_company', true)->firstOrFail();
    $hub->forceFill(['is_active' => true])->saveQuietly();
    expect(HubAreas::add($hub->id, 'Benguet', null, null, null)['ok'] ?? false)->toBeTrue();
    $area = HubArea::where('logistichub_id', $hub->id)->sole();

    $page = Livewire::test(\App\Filament\Pages\HubAreas::class)
        ->call('removeArea', $area->id)
        ->assertSet('undo.label', 'Benguet')
        ->assertSee('Undo');
    expect(HubArea::count())->toBe(0);

    $page->call('undoRemove')->assertSet('undo', null);
    expect(HubArea::where('logistichub_id', $hub->id)->where('province', 'Benguet')->exists())->toBeTrue();
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="HubAreaRemovePart99dTest" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
