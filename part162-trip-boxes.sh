#!/usr/bin/env bash
#
# Dispatch System — Part 162: boxes on the trip page
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part162-trip-boxes.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the files this update changes to $BACKUP"
# Part 160: only the files this update changes (not the whole project and its photos): seconds, not minutes
DS_FILES=('app/Filament/Shared/Trips/TripPage.php' 'resources/views/filament/trips/trip.blade.php' 'tests/Feature/TripBoxesPart162Test.php')
DS_HAVE=(); for f in "${DS_FILES[@]}"; do [ -e "$f" ] && DS_HAVE+=("$f"); done
if [ ${#DS_HAVE[@]} -gt 0 ]; then tar -czf "$BACKUP" "${DS_HAVE[@]}"; else tar -czf "$BACKUP" --files-from /dev/null; fi
{ ls -1t ../DispatchSystem-backup-*.tar.gz 2>/dev/null || true; } | tail -n +6 | while read -r f; do rm -f "$f"; done   # keep the last 5

echo "▶ Writing 3 files (next to the old ones first, then all at once)"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripPage.php.ds-new' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\TripFlow;
use App\Support\Tracking\Tracker;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/** One trip on one page: its step, truck, boxes, who took it, the crew, warnings, release and the next trip. */
class TripPage extends Page
{
    use \Livewire\WithFileUploads;

    /** Part 112 (board 144): hand over to the partner's own truck */
    public string $hoPlate = '';

    public string $hoDriver = '';

    public ?int $hoCount = null;

    /** @var array<int, mixed> */
    public array $hoPhotos = [];

    public ?string $hoSign = null;

    protected string $view = 'filament.trips.trip';

    protected static ?string $slug = 'trip';

    protected static bool $shouldRegisterNavigation = false;

    #[Url(as: 'trip')]
    public ?int $tripId = null;

    /** Part 162 (board 171): Boxes on this trip, read only. */
    public string $boxTab = 'all';

    public string $boxQ = '';

    public int $boxLimit = 25;

    public function setBoxTab(string $tab): void
    {
        $this->boxTab = in_array($tab, ['all', 'not', 'loaded', 'delivered', 'returned'], true) ? $tab : 'all';
        $this->boxLimit = 25;
    }

    public function moreBoxes(): void
    {
        $this->boxLimit = min($this->boxLimit + 25, 2000);
    }

    /** @return array{counts: array<string, int>, rows: \Illuminate\Support\Collection, shown: int, matching: int} */
    protected function tripBoxList(Deliverylog $trip): array
    {
        $id = (int) $trip->id;
        $loadedCond = fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $id)->where('is_loaded', true))
            ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $id)->where('is_loaded_hub', true));
        $notDelivered = fn ($q) => $q->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'));
        $returned = fn ($q) => $q->whereHas('invdata', fn ($i) => $i->where('is_returned', true));
        $base = fn () => TripFlow::boxes($trip);
        $bucket = fn (string $tab) => match ($tab) {
            'delivered' => $base()->where('is_delivered', true),
            'returned' => $base()->tap($notDelivered)->tap($returned),
            'loaded' => $base()->tap($notDelivered)->whereDoesntHave('invdata', fn ($i) => $i->where('is_returned', true))->where($loadedCond),
            'not' => $base()->tap($notDelivered)->whereDoesntHave('invdata', fn ($i) => $i->where('is_returned', true))->whereNot($loadedCond),
            default => $base(),
        };
        $counts = collect(['all', 'not', 'loaded', 'delivered', 'returned'])->mapWithKeys(fn ($t) => [$t => (clone $bucket($t))->count()])->all();
        $q = $bucket($this->boxTab)->when(trim($this->boxQ) !== '', fn ($w) => $w->where('invoice', 'like', trim($this->boxQ).'%'));
        $matching = (clone $q)->count();
        $rows = $q->with(['invdata:id,invoice,location_code,receiver_city,receiver_province,wh_section_id,is_returned', 'invdata.whSection:id,code',
            'invdata.consolidator:id,code,company_name'])->orderBy('invoice')->limit($this->boxLimit)
            ->get(['id', 'invoice', 'invoice_id', 'deliverylog_id', 'deliveryloghub_id', 'is_loaded', 'is_loaded_hub', 'is_delivered'])
            ->map(function (Tripinvoice $r) use ($id) {
                $i = $r->invdata;
                $loaded = (int) $r->deliveryloghub_id === $id ? (bool) $r->is_loaded_hub : (bool) $r->is_loaded;

                return ['box' => $r->invoice, 'who' => $i?->consolidator?->company_name ?? $i?->location_code, 'city' => $i?->receiver_city,
                    'province' => $i?->receiver_province, 'section' => $i?->whSection?->code,
                    'state' => $r->is_delivered ? 'delivered' : ($i?->is_returned ? 'returned' : ($loaded ? 'loaded' : 'not'))];
            });

        return ['counts' => $counts, 'rows' => $rows, 'shown' => $rows->count(), 'matching' => $matching, 'history' => $this->boxHistoryClass()];
    }

    /** The Box history page of this panel, when this user may open it. */
    protected function boxHistoryClass(): ?string
    {
        $c = match (Filament::getCurrentPanel()?->getId()) {
            'admin' => \App\Filament\Pages\BoxHistory::class,
            'warehouse' => \App\Filament\Warehouse\Pages\BoxHistory::class,
            'company' => \App\Filament\Company\Pages\BoxHistory::class,
            default => null,
        };

        return $c && class_exists($c) && rescue(fn () => $c::canAccess(), false, false) ? $c : null;
    }

    public static function canAccess(): bool
    {
        return TripFlow::ready() && Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) !== false;
    }

    public static function urlFor(Deliverylog $trip): ?string
    {
        return static::canAccess() ? static::getUrl(['trip' => $trip->id]) : null;
    }

    public function mount(): void
    {
        abort_unless($this->trip(), 404);
    }

    public function trip(): ?Deliverylog
    {
        $hub = Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId());
        $trip = $this->tripId ? Deliverylog::with('truck', 'destination')->find($this->tripId) : null;
        if (! $trip || $hub === false) {
            return null;
        }

        return $hub === null || (int) $trip->logistichub_id === $hub || (int) $trip->assigned_to === $hub ? $trip : null;
    }

    public function getTitle(): string|Htmlable
    {
        $t = $this->trip();

        return 'Trip '.$t?->trip_number;
    }

    protected function getHeaderActions(): array
    {
        $trip = $this->trip();
        if (! $trip) {
            return [];
        }

        return [
            // Lock the trip: only here, and only when ready (all boxes loaded, truck here, lead man set); see Trip rules
            Action::make('lock')
                ->label(fn () => \App\Support\Trips\TripLock::isReady($trip) ? 'Lock trip' : 'Lock trip (not ready)')
                ->color(fn () => \App\Support\Trips\TripLock::isReady($trip) ? 'primary' : 'gray')
                ->icon(Heroicon::LockClosed)
                ->visible(fn () => $trip->is_active && ! $trip->is_lock && in_array(TripFlow::stage($trip), ['planned', 'loading'], true))
                ->requiresConfirmation()
                ->modalHeading('Lock trip '.$trip->trip_number)
                ->modalDescription(function () use ($trip): string {
                    if (\App\Support\Trips\TripLock::isReady($trip)) {
                        return 'Every check is green. The leadman sees "Trip ready" and takes the trip; no more boxes join.';
                    }
                    $need = \App\Support\Trips\TripRules::need(\App\Support\Trips\TripLock::RULE, Auth::user());

                    return 'Not ready: '.\App\Support\Trips\TripLock::missing($trip).'. '.match ($need) {
                        'office' => 'Only the office can lock it now: this asks Admin or Super admin.',
                        'reason' => 'Pick why you lock it anyway (saved in Overrides).',
                        default => 'You can lock it anyway.',
                    };
                })
                ->schema(fn () => ! \App\Support\Trips\TripLock::isReady($trip) && \App\Support\Trips\TripRules::need(\App\Support\Trips\TripLock::RULE, Auth::user()) === 'reason'
                    ? [\Filament\Forms\Components\Select::make('reason')->label('Why')->options(array_combine(\App\Support\Trips\TripRules::reasons(), \App\Support\Trips\TripRules::reasons()))->required()]
                    : [])
                ->modalSubmitActionLabel(fn () => ! \App\Support\Trips\TripLock::isReady($trip) && \App\Support\Trips\TripRules::need(\App\Support\Trips\TripLock::RULE, Auth::user()) === 'office' ? 'Ask the office' : 'Lock trip')
                ->action(function (array $data) use ($trip): void {
                    $r = \App\Support\Trips\TripLock::lock($trip, Auth::user(), $data['reason'] ?? null);
                    $r === 'office'
                        ? Notification::make()->title('Asked the office to lock '.$trip->trip_number)->body('It locks when an admin approves (Overrides).')->warning()->send()
                        : Notification::make()->title('Trip '.$trip->trip_number.' is locked')->body('The leadman sees "Trip ready".')->success()->send();
                }),
            TripActions::markLeft()->record($trip), // Part 100
            TripActions::crew()->record($trip),
            TripActions::release()->record($trip),
            Action::make('boxes')
                // Part 119e: a trip of another hub opens in Partner hubs (the edit page only opens this account's own hub trips: 404)
                ->label(fn () => $this->ownTrip($trip) ? 'Boxes & edit' : 'Open in Partner hubs')
                ->color('gray')
                ->icon(Heroicon::PencilSquare)
                ->visible(fn () => $this->editUrl($trip) !== null)
                ->url(fn () => $this->editUrl($trip)),
        ];
    }

    public function handover(): void
    {
        $trip = $this->trip();
        $hub = \App\Support\Shipping\PartnerPickups::hubOf($trip);
        abort_unless($trip && $hub && $trip->is_active, 404);
        $this->validate([
            'hoPlate' => 'required|string|max:40', 'hoDriver' => 'required|string|max:120', 'hoCount' => 'required|integer|min:0|max:100000',
            'hoPhotos' => 'array|max:5', 'hoPhotos.*' => 'image|max:12288',
        ], [], ['hoPlate' => 'their truck plate', 'hoDriver' => 'their driver', 'hoCount' => 'boxes handed over']);
        $photos = [];
        foreach ($this->hoPhotos as $f) {
            $path = $f->store(\App\Support\Photos\Storage\PhotoFolders::dir('pickups', $trip->trip_number), 'public');
            \App\Support\Photos\PhotoShrinker::file('public', $path);
            $photos[] = $path;
        }
        $sign = null;
        if ($this->hoSign && str_starts_with($this->hoSign, 'data:image/png;base64,') && strlen($this->hoSign) < 800000) {
            $sign = \App\Support\Photos\Storage\PhotoFolders::dir('pickups', $trip->trip_number).'/sign-'.\Illuminate\Support\Str::random(8).'.png';
            \Illuminate\Support\Facades\Storage::disk('public')->put($sign, base64_decode(substr($this->hoSign, 22)));
        }
        $p = \App\Support\Shipping\PartnerPickups::handover($trip, ['plate' => $this->hoPlate, 'driver' => $this->hoDriver, 'boxes' => (int) $this->hoCount,
            'photos' => $photos, 'signature' => $sign], Auth::user());
        $this->reset('hoPlate', 'hoDriver', 'hoCount', 'hoPhotos', 'hoSign');
        $p ? Notification::make()->title('Picked up by '.$hub->hub_name.' · '.$p->boxes.' boxes')->body('Trip '.$trip->trip_number.' is closed here. They receive it in their partner panel.')->success()->send()
            : Notification::make()->title('Already handed over')->warning()->send();
    }

    protected function editUrl(Deliverylog $trip): ?string
    {
        $resource = collect(Filament::getCurrentPanel()?->getResources() ?? [])->first(fn ($r) => $r::getModel() === Deliverylog::class);

        if ($resource && $resource::hasPage('edit') && $this->ownTrip($trip)) {
            return $resource::getUrl('edit', ['record' => $trip]);
        }
        // Part 119e: the office looking at a partner hub's trip
        if (Filament::getCurrentPanel()?->getId() === 'admin' && class_exists(\App\Filament\Pages\PartnerHubs::class) && \App\Filament\Pages\PartnerHubs::canAccess()
            && \App\Support\Hubs\PartnerHubBoard::hubs()->contains('id', $trip->logistichub_id)) {
            return \App\Filament\Pages\PartnerHubs::getUrl(['hub' => $trip->logistichub_id]);
        }

        return null;
    }

    /** The panel's trip list (and its edit page) holds this trip. */
    protected function ownTrip(Deliverylog $trip): bool
    {
        $resource = collect(Filament::getCurrentPanel()?->getResources() ?? [])->first(fn ($r) => $r::getModel() === Deliverylog::class);

        return $resource && rescue(fn () => $resource::getEloquentQuery()->whereKey($trip->id)->exists(), false, false);
    }

    protected function getViewData(): array
    {
        $trip = $this->trip();
        $stage = TripFlow::stage($trip);
        $rows = TripFlow::boxes($trip);
        $total = (clone $rows)->count();
        $loaded = Tripinvoice::where('deliverylog_id', $trip->id)->where('is_loaded', true)->count();
        $delivered = (clone $rows)->where('is_delivered', true)->count();
        $left = TripFlow::left($trip);
        $before = TripFlow::waitsFor($trip);
        $next = TripFlow::nextAfter($trip);
        $taker = $trip->taken_by ? \App\Models\User::find($trip->taken_by) : null;

        $warnings = [];
        if ($before) {
            $bl = TripFlow::left($before);
            $warnings[] = ['tone' => 'warn', 'text' => 'Truck '.$trip->truck?->plate_no.' is still on trip '.$before->trip_number.($bl ? ' ('.$bl.' '.str('box')->plural($bl).' not delivered or returned)' : '').'. '.$trip->trip_number.' starts when it closes.'];
        }
        if ($stage === 'ready' && $trip->ready_at?->lt(now()->subMinutes(30))) {
            $warnings[] = ['tone' => 'warn', 'text' => 'Ready since '.$trip->ready_at->format('g:i A').' · nobody took the trip yet.'];
        }
        if ($stage === 'back' && $left) {
            $warnings[] = ['tone' => 'warn', 'text' => $left.' '.str('box')->plural($left).' not returned yet: scan them back with Return boxes. Then the trip closes by itself.'];
        }
        if ($stage === 'closed') {
            $warnings[] = ['tone' => 'ok', 'text' => '✓ Closed'.($trip->closed_at ? ' '.$trip->closed_at->format('M j g:i A') : '').': '.($trip->release_reason === 'auto' ? 'every box delivered or returned. The truck was released by itself.' : 'released by the office · '.(TripFlow::RELEASE_REASONS[$trip->release_reason] ?? 'trip done').'.')];
        }

        $keys = array_keys(TripFlow::STAGES);
        $flow = array_values(array_diff($keys, ['waiting']));
        $at = array_search($stage === 'waiting' ? 'planned' : $stage, $flow, true);

        return [
            'tripBoxes' => $this->tripBoxList($trip), // Part 162
            'trip' => $trip,
            'stage' => $stage,
            'steps' => collect($flow)->map(fn ($k, $i) => ['n' => $i + 1, 'label' => TripFlow::STAGES[$k][0], 'who' => TripFlow::STAGES[$k][1], 'state' => $stage === 'closed' || $i < $at ? 'done' : ($i === $at ? 'now' : 'todo')])->all(),
            'truckState' => match ($stage) {
                'waiting' => 'In use on '.$before?->trip_number,
                'closed' => $next ? 'On the next trip '.$next->trip_number : 'Free',
                'road' => 'On the road', 'back' => 'Back at the hub', default => 'On this trip',
            },
            'boxes' => match ($stage) {
                'planned', 'waiting' => $total.' on the trip',
                'loading', 'ready' => $loaded.' of '.$total.' loaded',
                'road' => $delivered.' of '.$total.' delivered',
                'back' => $delivered.' delivered · '.$left.' to return',
                default => $delivered.' delivered',
            },
            'took' => $trip->taken_at ? ($taker?->first_name ?? 'Crew').' · '.$trip->taken_at->format('g:i A').($trip->taken_boxes !== null ? ' · '.$trip->taken_boxes.' boxes' : '') : null,
            'crew' => TripFlow::crew($trip),
            'lockChecks' => $trip->is_active && ! $trip->is_lock && in_array($stage, ['planned', 'loading'], true) ? \App\Support\Trips\TripLock::checks($trip) : null,
            'autoLock' => \App\Support\Trips\TripLock::autoOnTake(),
            'warnings' => $warnings,
            // Part 115 (board 147): History of this trip (Activity)
            'history' => \App\Support\Activity\Activity::ready() ? \App\Models\Activity\ActivityLog::where('trip_id', $trip->id)->latest('id')->limit(15)->get() : collect(),
            // Part 112 (board 144)
            'pickupHub' => $pickupHub = \App\Support\Shipping\PartnerPickups::hubOf($trip),
            'pickup' => $pickupHub ? \App\Support\Shipping\PartnerPickups::of($trip) : null,
            'pickupCounts' => $pickupHub ? \App\Support\Shipping\PartnerPickups::counts($trip, $pickupHub) : null,
            'pickupLeft' => $pickupHub ? collect(\App\Support\Boxes\BoxSets::openOnTrip($trip))->filter(fn ($o) => count($o['missing'] ?? []))->values() : collect(),
            'next' => $next,
            'nextBoxes' => $next ? TripFlow::boxes($next)->count() : 0,
            'stageInfo' => TripFlow::STAGES[$stage],
            'rental' => $trip->truck?->isRental() ? [
                'company' => $trip->truck->rentalCompany?->name, 'driver' => $trip->rental_driver,
                'cost' => $trip->rental_cost, 'rate' => $trip->rental_rate,
                'perBox' => $trip->rental_cost && $total ? round($trip->rental_cost / $total) : null,
            ] : null,
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- resources/views/filament/trips/trip.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/trip.blade.php.ds-new' <<'DISPATCH_FILE_END_1'
<x-filament-panels::page>
<div class="ds-tp">
    <section class="ds-tp__steps" aria-label="Trip steps">
        @foreach ($steps as $s)
            <span @class(['ds-tp__step', 'is-'.$s['state']])><b>{{ $s['n'] }} {{ $s['label'] }}</b><small>{{ $s['who'] }}</small></span>
        @endforeach
    </section>

    <section class="ds-board__panel ds-tp__card">
        <header class="ds-tp__head">
            <strong>{{ $trip->trip_number }}{{ $trip->destination ? ' → '.$trip->destination->hub_name : '' }}</strong>
            <span class="ds-cb__pill is-{{ $stage }}">{{ $stageInfo[0] }}</span>
        </header>
        @if (\App\Support\Trips\CityTrips::ready() && ($tc = $trip->cities()->get())->isNotEmpty())
            <p class="ds-tp__cities">📍 {{ $tc->first()->province }} › {{ $tc->pluck('city')->join(', ') }} · {{ $trip->is_lock ? 'locked: no more boxes join' : 'new boxes of these cities can still join (New boxes)' }}@if ($trip->plan_why)<small>✦ {{ $trip->plan_why }}</small>@endif</p>
        @endif

        <div class="ds-tp__tiles">
            <span><small>Truck</small><b>{{ $trip->truck?->plate_no ?? 'No truck yet' }}</b><small>{{ $rental ? 'Rental · '.($rental['company'] ?? '—').' · ' : '' }}{{ $truckState === 'Free' && $rental ? 'Returned' : $truckState }}</small></span>
            <span><small>Boxes</small><b>{{ $boxes }}</b></span>
            @if ($rental)
                <span><small>Rental cost</small><b>{{ $rental['cost'] !== null ? '₱'.number_format($rental['cost']).' · '.(\App\Support\Rentals::RATES[$rental['rate']] ?? '') : '—' }}</b><small>{{ $rental['perBox'] ? 'about ₱'.number_format($rental['perBox']).' per box' : 'not known yet' }}</small></span>
            @endif
            <span><small>Leadman took the trip</small><b>{{ $took ?? '—' }}</b></span>
        </div>

        <div class="ds-tp__crewhead"><b>Crew on this trip</b><small>Copied from the truck team · change it for this trip only with Crew on this trip (top right)</small></div>
        @forelse ($crew as $c)
            <span @class(['ds-tp__person', 'is-swap' => $c->replaces_user_id])>
                <i>{{ collect(explode(' ', (string) $c->user?->full_name))->map(fn ($w) => mb_substr($w, 0, 1))->take(2)->join('') }}</i>
                <span><b>{{ $c->user?->full_name }}</b><small>{{ $c->role ?? $c->user?->workposition?->position_description }}@if ($c->replaces_user_id) · this trip only, instead of {{ $c->replaces?->full_name }}{{ $c->reason ? ' ('.(\App\Support\TripFlow::SWAP_REASONS[$c->reason] ?? $c->reason).')' : '' }}@endif</small></span>
            </span>
        @empty
            <p class="ds-cb__none">{{ $trip->truck_id ? 'No crew on this trip. Click Crew on this trip (top right) to choose who goes.' : 'No truck and no crew yet. Pick the truck in Boxes & edit (top right): its team is copied here. Or click Crew on this trip to choose people now.' }}</p>
        @endforelse

        @if ($rental)
            <span class="ds-tp__person"><i>R</i><span><b>{{ $rental['driver'] ?: 'Rental driver' }}</b><small>Rental driver · written on the trip for the records · our leadman rides along with the driver app</small></span></span>
        @endif
        @if ($lockChecks)
            @php($allOk = collect($lockChecks)->every('ok'))
            <div @class(['ds-tp__lock', 'is-ok' => $allOk])>
                <span class="ds-tp__lockhead"><b>🔒 Lock the trip</b><small>Only here, on the Trip page · the button at the top right</small></span>
                @foreach ($lockChecks as $c)
                    <span @class(['ds-tp__check', 'is-ok' => $c['ok']])><i>{{ $c['ok'] ? '✓' : '!' }}</i><span><b>{{ $c['title'] }}</b><small>{{ $c['sub'] }}</small></span></span>
                @endforeach
                <small>{{ $allOk ? 'All green: lock it now.' : 'Not ready yet.' }}{{ $autoLock ? ' It also locks by itself when the lead man takes the trip with every check green.' : '' }}</small>
            </div>
        @endif
        @foreach ($warnings as $w)
            <p @class(['ds-tp__warn', 'is-'.$w['tone']])>{{ $w['text'] }}</p>
        @endforeach

        {{-- Part 115 (board 147): History of this trip --}}
        @if ($history->isNotEmpty())
            <details style="padding: .8rem 1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433">
                <summary style="cursor: pointer; font-weight: 800">History · {{ $history->count() }} {{ Str::plural('change', $history->count()) }}</summary>
                <div style="display: flex; flex-direction: column; gap: .3rem; margin-top: .6rem; font-size: .88rem">
                    @foreach ($history as $h)
                        <span><span style="color: #5b6b78">{{ $h->created_at?->format('M j g:i A') }}</span> · <b>{{ $h->who() }}</b> · {{ $h->whatChanged() }}</span>
                    @endforeach
                </div>
            </details>
        @endif

        {{-- Part 162 (board 171): Boxes on this trip, read only --}}
        @php($tb = $tripBoxes)
        @php($c = $tb['counts'])
        @php($pillSt = ['loaded' => ['Loaded', '#dcfce7', '#15803d'], 'not' => ['Not loaded', '#eef1f4', '#5b6b78'], 'delivered' => ['Delivered', '#dbeafe', '#1d4ed8'], 'returned' => ['Returned', '#fef3c7', '#b45309']])
        <div style="display: flex; flex-direction: column; gap: .8rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433">
            <span style="display: flex; justify-content: space-between; align-items: flex-start; gap: 1rem; flex-wrap: wrap">
                <span><b style="font-size: 1.1rem">Boxes on this trip</b><br><small style="color: #5b6b78">Read only{{ $tb['history'] ? ' · click a box for its history' : '' }}</small></span>
                <span style="display: flex; gap: 1rem; flex-wrap: wrap; align-items: baseline">
                    <span><b style="font-size: 1.3rem">{{ $c['all'] }}</b> <small style="color: #5b6b78">boxes</small></span>
                    <span><b style="font-size: 1.3rem; color: #15803d">{{ $c['loaded'] }}</b> <small style="color: #5b6b78">loaded</small></span>
                    <span><b style="font-size: 1.3rem">{{ $c['not'] }}</b> <small style="color: #5b6b78">not loaded</small></span>
                    <span><b style="font-size: 1.3rem; color: #1d4ed8">{{ $c['delivered'] }}</b> <small style="color: #5b6b78">delivered</small></span>
                </span>
            </span>
            @php($done = $c['all'] ? round(($c['loaded'] + $c['delivered']) / $c['all'] * 100) : 0)
            <span style="height: 8px; border-radius: 9px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $done }}%; background: #15803d; border-radius: 9px"></span></span>
            <span style="display: flex; justify-content: space-between; gap: .8rem; flex-wrap: wrap; align-items: center">
                <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                    @foreach (['all' => 'All', 'not' => 'Not loaded', 'loaded' => 'Loaded', 'delivered' => 'Delivered', 'returned' => 'Returned'] as $k => $label)
                        <button type="button" wire:click="setBoxTab('{{ $k }}')" style="padding: .4rem .75rem; border-radius: .6rem; font-weight: 800; font-size: .82rem; {{ $boxTab === $k ? 'background: #0e2433; color: #fff' : 'background: #eef1f4; color: #0e2433' }}">{{ $label }} <span style="opacity: .7">{{ $c[$k] }}</span></button>
                    @endforeach
                </span>
                <input type="search" wire:model.live.debounce.400ms="boxQ" placeholder="Find a box number" style="padding: .45rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; width: 15rem; background: #fff; color: #0e2433">
            </span>
            <div style="overflow-x: auto">
                <table style="width: 100%; border-collapse: collapse; font-size: .88rem">
                    <thead><tr style="text-align: left; color: #5b6b78; font-size: .75rem"><th style="padding: .3rem .4rem">Box</th><th style="padding: .3rem .4rem">Consolidator</th><th style="padding: .3rem .4rem">City</th><th style="padding: .3rem .4rem">Province</th><th style="padding: .3rem .4rem">Section</th><th style="padding: .3rem .4rem">On the truck</th></tr></thead>
                    <tbody>
                        @forelse ($tb['rows'] as $r)
                            @php([$t, $bg, $fg] = $pillSt[$r['state']])
                            <tr style="border-top: 1px solid #eef1f4">
                                <td style="padding: .45rem .4rem; font-weight: 800">@if ($tb['history'])<a href="{{ $tb['history']::getUrl(['box' => $r['box']]) }}" style="color: #0e2433; text-decoration: underline">{{ $r['box'] }}</a>@else{{ $r['box'] }}@endif</td>
                                <td style="padding: .45rem .4rem">{{ $r['who'] }}</td>
                                <td style="padding: .45rem .4rem">{{ $r['city'] }}</td>
                                <td style="padding: .45rem .4rem; color: #5b6b78">{{ $r['province'] }}</td>
                                <td style="padding: .45rem .4rem">{{ $r['section'] ?? '—' }}</td>
                                <td style="padding: .45rem .4rem"><span style="padding: .15rem .6rem; border-radius: 99px; font-weight: 800; font-size: .75rem; background: {{ $bg }}; color: {{ $fg }}">{{ $t }}</span></td>
                            </tr>
                        @empty
                            <tr><td colspan="6" style="padding: .8rem .4rem; color: #5b6b78">No boxes here.</td></tr>
                        @endforelse
                    </tbody>
                </table>
            </div>
            <span style="display: flex; justify-content: space-between; align-items: center"><small style="color: #5b6b78">Showing {{ $tb['shown'] }} of {{ $tb['matching'] }}</small>
                @if ($tb['matching'] > $tb['shown'])<button type="button" wire:click="moreBoxes" style="padding: .4rem .8rem; border-radius: .6rem; background: #eef1f4; font-weight: 800; font-size: .82rem">Show 25 more</button>@endif</span>
        </div>

        {{-- Part 112 (board 144): the partner's own truck takes the boxes here --}}
        @if ($pickupHub)
            @php($in = 'padding: .55rem .7rem; border-radius: .6rem; border: 1px solid #dde3e8; width: 100%; background: #fff; color: #0e2433')
            <div style="display: flex; flex-direction: column; gap: .7rem; padding: 1rem 1.1rem; border-radius: 1rem; background: #fff; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433">
                <span style="display: flex; gap: .5rem; align-items: center; flex-wrap: wrap"><b style="font-size: 1.05rem">🤝 Hand over to {{ $pickupHub->hub_name }}</b>
                    <small style="padding: .15rem .5rem; border-radius: .4rem; background: #e8e0fb; color: #5b3fb5; font-weight: 800">Partner picks up</small></span>
                @if ($pickup)
                    <span style="font-size: .92rem">✓ Picked up {{ $pickup->picked_at?->format('M j g:i A') }} · truck <b>{{ $pickup->plate }}</b> · driver <b>{{ $pickup->driver }}</b> · <b>{{ $pickup->boxes }}</b> boxes{{ $pickup->signature ? ' · signed' : '' }}</span>
                    <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                        @foreach ((array) $pickup->photos as $ph)<a href="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($ph) }}" target="_blank" rel="noopener"><img src="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($ph) }}" alt="Handover photo" style="width: 4rem; height: 4rem; object-fit: cover; border-radius: .5rem"></a>@endforeach
                        @if ($pickup->signature)<img src="{{ \Illuminate\Support\Facades\Storage::disk('public')->url($pickup->signature) }}" alt="Signature" style="height: 4rem; border-radius: .5rem; background: #f4f6f8">@endif
                    </span>
                @elseif ($trip->is_active)
                    <small style="color: #5b6b78">Their truck takes the boxes here. No sea shipment from us.</small>
                    <div style="display: grid; grid-template-columns: repeat(auto-fit, minmax(13rem, 1fr)); gap: .6rem">
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Their truck plate</small><input type="text" wire:model="hoPlate" maxlength="40" style="{{ $in }}">@error('hoPlate')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Their driver</small><input type="text" wire:model="hoDriver" maxlength="120" style="{{ $in }}">@error('hoDriver')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Boxes handed over (count) · {{ $pickupCounts['loaded'] }} loaded</small><input type="number" wire:model="hoCount" min="0" placeholder="{{ $pickupCounts['loaded'] }}" style="{{ $in }}">@error('hoCount')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                        <label style="display: flex; flex-direction: column; gap: .25rem"><small style="color: #5b6b78">Photo (up to 5)</small><input type="file" wire:model="hoPhotos" accept="image/*" capture="environment" multiple style="{{ $in }}">@error('hoPhotos.*')<small style="color: #c0392b">{{ $message }}</small>@enderror</label>
                    </div>
                    @if (count($pickupCounts['islands']) > 1 || $pickupCounts['unknown'])
                        <span style="display: flex; gap: .4rem; flex-wrap: wrap; align-items: center; font-size: .9rem"><b>By island:</b>
                            @foreach ($pickupCounts['islands'] as $isl => $n)<span style="padding: .2rem .55rem; border-radius: .45rem; background: #eef2f7; font-weight: 800">{{ \App\Support\Shipping\Islands::ISLANDS[$isl] ?? Str::title($isl) }} {{ $n }}</span>@endforeach
                            @if ($pickupCounts['unknown'])<span style="padding: .2rem .55rem; border-radius: .45rem; background: #fff4c6; color: #7a5a00; font-weight: 800">⚠ {{ $pickupCounts['unknown'] }} province not known → hub island</span>@endif
                        </span>
                    @endif
                    <div x-data="{ drawing: false, has: false,
                            pos(e) { const r = this.$refs.pad.getBoundingClientRect(); const p = e.touches ? e.touches[0] : e; return [p.clientX - r.left, p.clientY - r.top] },
                            start(e) { this.drawing = true; const c = this.$refs.pad.getContext('2d'); c.lineWidth = 2.5; c.lineCap = 'round'; c.strokeStyle = '#0e2433'; c.beginPath(); c.moveTo(...this.pos(e)) },
                            move(e) { if (! this.drawing) return; const c = this.$refs.pad.getContext('2d'); c.lineTo(...this.pos(e)); c.stroke(); this.has = true },
                            end() { if (! this.drawing) return; this.drawing = false; if (this.has) $wire.set('hoSign', this.$refs.pad.toDataURL('image/png'), false) },
                            clear() { const p = this.$refs.pad; p.getContext('2d').clearRect(0, 0, p.width, p.height); this.has = false; $wire.set('hoSign', null, false) } }"
                         wire:ignore style="display: flex; flex-direction: column; gap: .25rem">
                        <span style="display: flex; justify-content: space-between"><small style="color: #5b6b78">Signature of their driver</small><button type="button" x-on:click="clear()" style="font-size: .8rem; color: #1d6fb8; font-weight: 700">Clear</button></span>
                        <canvas x-ref="pad" width="600" height="140" style="width: 100%; max-width: 600px; height: 140px; border-radius: .6rem; border: 1px solid #dde3e8; background: #fff; touch-action: none"
                                x-on:mousedown="start($event)" x-on:mousemove="move($event)" x-on:mouseup="end()" x-on:mouseleave="end()"
                                x-on:touchstart.prevent="start($event)" x-on:touchmove.prevent="move($event)" x-on:touchend="end()"></canvas>
                    </div>
                    @if ($pickupLeft->isNotEmpty())
                        <span style="padding: .55rem .75rem; border-radius: .6rem; background: #fff4c6; font-size: .88rem">⚠ {{ $pickupLeft->count() }} {{ Str::plural('customer', $pickupLeft->count()) }} {{ $pickupLeft->count() === 1 ? 'has' : 'have' }} a box left behind ({{ $pickupLeft->map(fn ($o) => $o['have'].' of '.$o['of'])->join(', ') }}). You can still hand over: the office is told.</span>
                    @endif
                    <button type="button" wire:click="handover" wire:loading.attr="disabled" wire:target="handover,hoPhotos" style="padding: .7rem 1rem; border-radius: .7rem; background: #0e2433; color: #fff; font-weight: 800">Picked up by partner · {{ $pickupCounts['loaded'] }} {{ Str::plural('box', $pickupCounts['loaded']) }}</button>
                @endif
            </div>
        @endif

        @if ($next)
            <div class="ds-tp__next">
                <span><b>Next trip waiting for {{ $trip->truck?->plate_no }}</b><small>{{ $next->trip_number }}{{ $next->destination ? ' → '.$next->destination->hub_name : '' }} · {{ $nextBoxes }} boxes{{ $next->departure_date ? ' · '.$next->departure_date->format('M j') : '' }}</small></span>
                <a href="{{ static::getUrl(['trip' => $next->id]) }}" class="ds-cb__pill">Waits for {{ $trip->trip_number }} to close ›</a>
            </div>
        @endif
        <small class="ds-board__muted">Release truck now is a backup only. Normally the truck releases itself when every box is delivered or returned.</small>
    </section>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/TripBoxesPart162Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TripBoxesPart162Test.php.ds-new' <<'DISPATCH_FILE_END_2'
<?php

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 162 (board 171): the Trip page lists the boxes on the trip, read only, with tabs and search. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->trip = Deliverylog::firstOrFail();
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('invoice')->get();
});

it('shows the boxes on the trip with their state', function () {
    expect($this->rows)->not->toBeEmpty();
    $this->actingAs($this->admin)->get(\App\Filament\Pages\Trip::getUrl(['trip' => $this->trip->id]))->assertOk()
        ->assertSee('Boxes on this trip')->assertSee($this->rows->first()->invoice);
});

it('counts loaded and not loaded, filters by tab and finds a box', function () {
    $this->rows->each->forceFill(['is_loaded' => false, 'is_delivered' => false])->each->save();
    $first = $this->rows->first();
    $first->forceFill(['is_loaded' => true])->save();
    $this->actingAs($this->admin);

    $lw = Livewire::withQueryParams(['trip' => $this->trip->id])->test(\App\Filament\Pages\Trip::class)
        ->assertSee('Loaded')->call('setBoxTab', 'loaded')->assertSee($first->invoice);
    if ($this->rows->count() > 1) {
        $lw->call('setBoxTab', 'not')->assertSee($this->rows->last()->invoice)
            ->set('boxQ', $first->invoice)->assertSee('Showing 0 of 0');
    }
});
DISPATCH_FILE_END_2

# all new files go in place together (no half old, half new code while people work)
mv -f 'app/Filament/Shared/Trips/TripPage.php.ds-new' 'app/Filament/Shared/Trips/TripPage.php'
mv -f 'resources/views/filament/trips/trip.blade.php.ds-new' 'resources/views/filament/trips/trip.blade.php'
mv -f 'tests/Feature/TripBoxesPart162Test.php.ds-new' 'tests/Feature/TripBoxesPart162Test.php'

# Part 160: on the server the caches are not cleared here; they are replaced at the end, so pages stay fast
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "▶ Clearing caches"; php artisan optimize:clear; php artisan filament:optimize-clear >/dev/null 2>&1 || true; else echo "▶ Caches stay on until they are replaced at the end"; fi
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TripBoxesPart162|TripStepsTest|ReopenTripPart139" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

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
