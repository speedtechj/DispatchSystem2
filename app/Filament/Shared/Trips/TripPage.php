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
