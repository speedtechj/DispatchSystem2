#!/usr/bin/env bash
#
# Dispatch System — Part 119d–h: trip number index, trip page edit link, Remove route
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part119h-remove-route.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 7 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripPage.php' <<'DISPATCH_FILE_END_0'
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

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Routes.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Routes.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Warehouse\Pages;

use App\Models\Truck;
use App\Models\Warehouse;
use App\Support\Warehouses\Routes as RouteList;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/**
 * Warehouse → Delivery routes (Part 55, board 98 A; English and "+ New route" in 55a): the routes of this warehouse. Each route has its cities
 * (or whole provinces), days, default truck and colour. Used by New trip by hand, Assign invoices and
 * Delivery trips. Only the Warehouse panel has routes.
 */
class Routes extends Page
{
    protected string $view = 'filament.warehouse.routes';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedMap;

    protected static ?string $navigationLabel = 'Delivery routes';

    protected static ?string $title = 'Delivery routes';

    protected static ?string $slug = 'routes';

    public ?int $sel = null;

    public ?string $prov = null;

    public string $name = '';

    public string $color = '#2fb36b';

    /** @var list<string> */
    public array $days = [];

    public ?int $truckId = null;

    public bool $isNew = false;

    public string $newProv = '';

    public string $newCity = '';

    public static function canAccess(): bool
    {
        return RouteList::ready() && (bool) Auth::user()?->warehouse_id;
    }

    public function getTitle(): string|Htmlable
    {
        return 'Delivery routes';
    }

    public function getSubheading(): ?string
    {
        return 'The cities this warehouse delivers itself (no partner hub), split into routes. Used by New trip by hand, Assign invoices and Delivery trips.';
    }

    protected function wh(): int
    {
        return (int) Auth::user()->warehouse_id;
    }

    protected function hub(): ?int
    {
        return Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null;
    }

    public function mount(): void
    {
        $first = RouteList::of($this->wh())->first();
        $first ? $this->pick($first->id) : $this->blank();
    }

    /** No route yet: an empty form; "Create route" makes the first one. */
    protected function blank(): void
    {
        $this->isNew = true;
        $this->sel = null;
        $this->name = '';
        $this->color = RouteList::COLORS[0];
        $this->days = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat'];
        $this->truckId = null;
    }

    public function pick(int $id): void
    {
        $r = RouteList::find($this->wh(), $id);
        if (! $r) {
            return;
        }
        $this->isNew = false;
        $this->sel = $r->id;
        $this->name = $r->name;
        $this->color = $r->color;
        $this->days = (array) ($r->days ?? []);
        $this->truckId = $r->truck_id;
        $this->prov = $r->places->first()?->province_key ?? $this->prov;
    }

    /** "+ New route" (55a): the route is made at once ("New route 2"), shown in the list and picked; type its name. */
    public function newRoute(): void
    {
        $routes = RouteList::of($this->wh());
        $used = $routes->pluck('color')->all();
        $n = $routes->count() + 1;
        while ($routes->contains('name', 'New route '.$n)) {
            $n++;
        }
        $r = RouteList::save($this->wh(), null, ['name' => 'New route '.$n,
            'color' => collect(RouteList::COLORS)->first(fn ($c) => ! in_array($c, $used, true)) ?? RouteList::COLORS[0],
            'days' => ['mon', 'tue', 'wed', 'thu', 'fri', 'sat'], 'truck_id' => null], Auth::user());
        $this->pick($r->id);
        $this->dispatch('ds-route-name');
        Notification::make()->title('Route added: '.$r->name)->body('Type its name, pick the days and truck, then tap the cities below.')->success()->send();
    }

    public function toggleDay(string $d): void
    {
        if (! isset(RouteList::DAYS[$d])) {
            return;
        }
        $this->days = in_array($d, $this->days, true) ? array_values(array_diff($this->days, [$d])) : [...$this->days, $d];
    }

    public function pickColor(string $c): void
    {
        if (in_array($c, RouteList::COLORS, true)) {
            $this->color = $c;
        }
    }

    public function pickProv(string $pk): void
    {
        $this->prov = $pk;
    }

    public function save(): void
    {
        $this->validate(['name' => 'required|string|max:60', 'truckId' => 'nullable|integer'], ['name.required' => 'Type a name for the route.']);
        if ($this->truckId && ! Truck::whereKey($this->truckId)->where('logistichub_id', $this->hub())->exists()) {
            $this->truckId = null;
        }
        $had = $this->sel;
        $r = RouteList::save($this->wh(), $this->sel, ['name' => $this->name, 'color' => $this->color, 'days' => $this->days, 'truck_id' => $this->truckId], Auth::user());
        $this->isNew = false;
        $this->sel = $r->id;
        Notification::make()->title(($had ? 'Route saved: ' : 'Route created: ').$r->name)->success()->send();
    }

    /** Put a city on the selected route, or take it off (a city of another route moves here). */
    public function toggleCity(string $province, string $city): void
    {
        if (! $this->sel) {
            Notification::make()->title('Create the route first')->body('Type a name and tap “Create route”, then pick the cities.')->warning()->send();

            return;
        }
        $mine = RouteList::routeIdFor($this->wh(), $province, $city) === $this->sel
            && RouteList::of($this->wh())->firstWhere('id', $this->sel)?->places->contains(fn ($p) => $p->province_key === RouteList::pk($province) && $p->city_key === RouteList::ck($city));
        RouteList::setPlace($this->wh(), $this->sel, $province, $city, ! $mine, Auth::user());
    }

    /** The whole province on the selected route (every city not on another route). */
    public function toggleProvince(string $province): void
    {
        if (! $this->sel) {
            return;
        }
        $pk = RouteList::pk($province);
        $mine = (bool) RouteList::of($this->wh())->firstWhere('id', $this->sel)?->places->contains(fn ($p) => $p->province_key === $pk && $p->city_key === null);
        RouteList::setPlace($this->wh(), $this->sel, $province, null, ! $mine, Auth::user());
    }

    public function addLone(string $province, string $city): void
    {
        if ($this->sel) {
            RouteList::setPlace($this->wh(), $this->sel, $province, $city ?: null, true, Auth::user());
        }
    }

    /** Type a place that has no box yet (a city, or a whole province when City is empty). */
    public function addPlace(): void
    {
        $this->validate(['newProv' => 'required|string|max:120', 'newCity' => 'nullable|string|max:120'], ['newProv.required' => 'Type the province.']);
        if (! $this->sel) {
            return;
        }
        RouteList::setPlace($this->wh(), $this->sel, $this->newProv, $this->newCity ?: null, true, Auth::user());
        $this->prov = RouteList::pk($this->newProv);
        $this->newProv = $this->newCity = '';
    }

    /** Part 119g: Remove route as a Filament action (its own window), the same way the other pages ask. */
    public function removeRouteAction(): \Filament\Actions\Action
    {
        return \Filament\Actions\Action::make('removeRoute')
            ->label('Remove route')
            ->link()
            ->color('danger')
            ->requiresConfirmation()
            ->modalHeading(fn () => 'Remove '.(RouteList::of($this->wh())->firstWhere('id', $this->sel)?->name ?? 'this route').'?')
            ->modalDescription('Its places go back to “no route”. Trips already made keep it.')
            ->modalSubmitActionLabel('Yes, remove')
            ->visible(fn () => (bool) $this->sel)
            ->action(fn () => $this->remove());
    }

    public function remove(): void
    {
        if ($this->sel) {
            RouteList::remove($this->wh(), $this->sel, Auth::user());
            $first = RouteList::of($this->wh())->first();
            $first ? $this->pick($first->id) : $this->blank();
            Notification::make()->title('Route removed')->success()->send();
        }
    }

    /** Part 68: the hub that also covers a place (Hub areas), so Sort to trips can go Direct or Hub. */
    protected function hubOf(): \Closure
    {
        $map = \App\Support\Hubs\HubAreas::ready() ? \App\Support\Hubs\HubAreas::map() : [];
        $mine = (int) $this->hub();

        return function (?string $province, ?string $city) use ($map, $mine): ?string {
            $p = \App\Support\Hubs\HubAreas::pKey($province);
            $hub = ($city ? ($map[$p.'|'.\App\Support\Hubs\HubAreas::cKey($city).'|'] ?? null) : null) ?? ($map[$p.'||'] ?? null);

            return $hub && $hub !== $mine ? \App\Support\Hubs\HubAreas::name($hub) : null;
        };
    }

    protected function getViewData(): array
    {
        $wh = $this->wh();
        $routes = RouteList::of($wh);
        $waiting = RouteList::waiting($wh, $this->hub());
        $places = RouteList::places($wh, $this->hub());
        if ($this->prov === null || ! isset($places[$this->prov])) {
            $this->prov = array_key_first($places);
        }
        $sel = $this->sel ? $routes->firstWhere('id', $this->sel) : null;

        return [
            'routes' => $routes, 'waiting' => $waiting, 'places' => $places, 'selRoute' => $sel,
            'byId' => $routes->keyBy('id'),
            'lone' => RouteList::lone($wh, $this->hub())->take(8),
            'trucks' => Truck::where('logistichub_id', $this->hub())->where('is_active', true)->orderBy('plate_no')->get(['id', 'plate_no', 'category']),
            'whName' => Warehouse::whereKey($wh)->value('name') ?? 'Warehouse',
            'dayNames' => RouteList::DAYS, 'colors' => RouteList::COLORS,
            'daysText' => fn ($r) => RouteList::daysText($r),
            'hubOf' => $this->hubOf(),
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- database/migrations/2026_12_25_000082_connector_trip_no_part119.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_25_000082_connector_trip_no_part119.php' <<'DISPATCH_FILE_END_2'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 119 (speed): connector_events gets trip_no, a column the database fills by itself from payload.trip,
 * with an index. "Was a status sent for this trip?" then reads the index instead of every event's JSON.
 * Our own table (the Outbox), nothing in the consolidator changes. If the database cannot add it,
 * nothing breaks: the app keeps the old (slower) way.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('connector_events') || Schema::hasColumn('connector_events', 'trip_no')) {
            return;
        }
        try {
            $driver = DB::connection()->getDriverName();
            if (in_array($driver, ['mysql', 'mariadb'], true)) {
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no VARCHAR(191) AS (LEFT(JSON_UNQUOTE(JSON_EXTRACT(payload, '$.trip')), 191)) STORED");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
            } elseif ($driver === 'sqlite') {
                // SQLite only adds VIRTUAL generated columns to an existing table
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no TEXT AS (CAST(json_extract(payload, '$.trip') AS TEXT)) VIRTUAL");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
            }
        } catch (\Throwable $e) {
            report($e); // the old way keeps working
        }
    }

    public function down(): void
    {
        if (Schema::hasTable('connector_events') && Schema::hasColumn('connector_events', 'trip_no')) {
            try {
                DB::statement('DROP INDEX connector_events_trip_no_index ON connector_events');
            } catch (\Throwable) {
                try {
                    DB::statement('DROP INDEX connector_events_trip_no_index');
                } catch (\Throwable) {
                }
            }
            Schema::table('connector_events', fn ($t) => $t->dropColumn('trip_no'));
        }
    }
};
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- database/migrations/2026_12_25_000083_connector_trip_no_mariadb_part119d.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_25_000083_connector_trip_no_mariadb_part119d.php' <<'DISPATCH_FILE_END_3'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Log;
use Illuminate\Support\Facades\Schema;

/**
 * Part 119d: the trip_no column of 000082 was not added on MariaDB (it does not accept "NULL" after a
 * generated column). Same column again in MariaDB's own words: PERSISTENT first, VIRTUAL as a fallback,
 * both with an index. If neither works the app keeps the old (slower) way, as before.
 */
return new class extends Migration
{
    public function up(): void
    {
        if (! Schema::hasTable('connector_events') || Schema::hasColumn('connector_events', 'trip_no')) {
            return;
        }
        if (! in_array(DB::connection()->getDriverName(), ['mysql', 'mariadb'], true)) {
            return;
        }
        $expr = "LEFT(JSON_UNQUOTE(JSON_EXTRACT(payload, '$.trip')), 191)";
        foreach (['STORED', 'PERSISTENT', 'VIRTUAL'] as $kind) {
            try {
                DB::statement("ALTER TABLE connector_events ADD COLUMN trip_no VARCHAR(191) AS ({$expr}) {$kind}");
                DB::statement('CREATE INDEX connector_events_trip_no_index ON connector_events (trip_no)');
                Log::info('Part 119d: connector_events.trip_no added', ['kind' => $kind]);

                return;
            } catch (\Throwable $e) {
                Log::warning('Part 119d: trip_no '.$kind.' not added', ['error' => mb_substr($e->getMessage(), 0, 300)]);
                if (Schema::hasColumn('connector_events', 'trip_no')) {
                    // the column went in but the index did not: take it out and try the next way
                    try {
                        DB::statement('ALTER TABLE connector_events DROP COLUMN trip_no');
                    } catch (\Throwable) {
                    }
                }
            }
        }
    }

    public function down(): void
    {
        // 000082's down() takes the column out
    }
};
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/warehouse/routes.blade.php
mkdir -p 'resources/views/filament/warehouse'
cat > 'resources/views/filament/warehouse/routes.blade.php' <<'DISPATCH_FILE_END_4'
<x-filament-panels::page>
<div class="ds-rt" x-data>
    <span class="ds-rt__pill">🏭 {{ $whName }} · delivers direct, no partner hub · only the Warehouse panel has routes</span>
    <div class="ds-rt__grid">
        {{-- left: the routes --}}
        <section class="ds-cb__card ds-rt__list">
            <span class="ds-rt__head"><b>Routes</b><small>{{ $routes->count() }} {{ $routes->count() === 1 ? 'route' : 'routes' }} · {{ array_sum($waiting) }} boxes waiting</small>
                <button type="button" wire:click="newRoute" wire:loading.attr="disabled" class="ds-rt__add">+ New route</button></span>
            @forelse ($routes as $r)
                <button type="button" wire:click="pick({{ $r->id }})" @class(['ds-rt__route', 'is-on' => $sel === $r->id])>
                    <i style="background: {{ $r->color }}"></i>
                    <span class="ds-rt__rname"><b>{{ $r->name }}</b><small>{{ $r->places->map(fn ($p) => $p->city ?: 'All of '.$p->province)->take(6)->join(', ') ?: 'No cities yet' }}{{ $r->places->count() > 6 ? ' +'.($r->places->count() - 6) : '' }}</small></span>
                    <span class="ds-rt__rnum"><b>{{ $waiting[$r->id] ?? 0 }} boxes</b><small>{{ $daysText($r) }}</small></span>
                </button>
            @empty
                <span class="ds-rt__empty">No routes yet. Tap <b>+ New route</b>, or type a name on the right (e.g. MM-South) and tap <b>Create route</b>. Then tap the cities of the route.</span>
            @endforelse
            @if ($lone->isNotEmpty())
                <div class="ds-rt__lone">
                    <b>⚠️ {{ $lone->count() }} {{ $lone->count() === 1 ? 'city has' : 'cities have' }} boxes but no route</b>
                    @foreach ($lone as $l)
                        <span><em>{{ $l['city'] ?: 'All of '.$l['province'] }}, {{ $l['province'] }} · {{ $l['n'] }} {{ $l['n'] === 1 ? 'box' : 'boxes' }}</em>
                            @if ($selRoute)<button type="button" wire:click="addLone(@js($l['province']), @js($l['city']))">Add to {{ $selRoute->name }}</button>@endif</span>
                    @endforeach
                    <small>Boxes with no route still show on Plan trips and Assign invoices (“No route”), so no box is left behind. If a partner hub delivers a province, add it to Hub areas instead.</small>
                </div>
            @endif
        </section>

        {{-- right: the selected route --}}
        <section class="ds-cb__card ds-rt__edit">
            <span class="ds-rt__head"><i class="ds-rt__dot" style="background: {{ $color }}"></i><b>{{ $selRoute ? $selRoute->name : 'New route' }}</b>
                @if ($selRoute)<small>{{ $waiting[$selRoute->id] ?? 0 }} boxes waiting · {{ $selRoute->places->count() }} {{ $selRoute->places->count() === 1 ? 'place' : 'places' }}</small>@endif</span>
            <div class="ds-rt__form">
                <label><b>Name</b><input type="text" wire:model="name" x-ref="routeName" x-on:ds-route-name.window="$nextTick(() => { $refs.routeName.focus(); $refs.routeName.select() })" class="ds-te__input" placeholder="Type a name, e.g. MM-South" maxlength="60">@error('name')<small class="ds-nt__err">{{ $message }}</small>@enderror</label>
                <span><b>Days of the trips</b><span class="ds-nt__chips">@foreach ($dayNames as $k => $d)<button type="button" wire:click="toggleDay('{{ $k }}')" @class(['ds-nt__chip', 'is-on' => in_array($k, $days, true)])>{{ $d }}</button>@endforeach</span><small class="ds-te__hint">None picked = every day.</small></span>
                <label><b>Default truck</b><select wire:model="truckId" class="ds-te__input"><option value="">— none —</option>@foreach ($trucks as $t)<option value="{{ $t->id }}">{{ $t->plate_no }}{{ $t->category ? ' · '.$t->category : '' }}</option>@endforeach</select><small class="ds-te__hint">Picked by itself on New trip by hand; the truck's crew is the driver.</small></label>
                <span><b>Colour</b><span class="ds-rt__colors">@foreach ($colors as $c)<button type="button" wire:click="pickColor('{{ $c }}')" @class(['is-on' => $color === $c]) style="background: {{ $c }}" title="{{ $c }}"></button>@endforeach</span></span>
            </div>
            <span class="ds-rt__save"><button type="button" wire:click="save" class="ds-nt__go">{{ $selRoute ? 'Save route' : 'Create route' }}</button>
                {{-- Part 119g: Remove route opens its own window (the in-page ask did not work for some) --}}
                @if ($selRoute)<span class="ds-rt__del" wire:key="rt-del-{{ $selRoute->id }}">{{ $this->removeRouteAction }}</span>@endif</span>

            <div @class(['ds-rt__places', 'is-locked' => ! $selRoute])>
                <b>Places of the route</b>
                @if (! $selRoute)<small class="ds-te__hint">Create the route first, then pick its cities.</small>@endif
                <span class="ds-nt__chips">
                    @foreach ($places as $pk => $p)
                        <button type="button" wire:click="pickProv(@js($pk))" @class(['ds-nt__chip', 'is-on' => $prov === $pk])>{{ $p['province'] }} <small>{{ $p['n'] }}</small></button>
                    @endforeach
                </span>
                @if ($prov && isset($places[$prov]))
                    @php($pp = $places[$prov])
                    <span class="ds-rt__whole">
                        <button type="button" wire:click="toggleProvince(@js($pp['province']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $pp['route'] === $selRoute->id, 'is-other' => $pp['route'] && (! $selRoute || $pp['route'] !== $selRoute->id)])>
                            <em>{{ $selRoute && $pp['route'] === $selRoute->id ? '✓' : ($pp['route'] ? '●' : '+') }}</em>All of {{ $pp['province'] }}
                            @if ($pp['route'] && isset($byId[$pp['route']]))<small style="color: {{ $byId[$pp['route']]->color }}">{{ $byId[$pp['route']]->name }}</small>@endif</button>
                        <small class="ds-te__hint">Every city of the province, except cities on another route.</small>
                    </span>
                    <span class="ds-rt__cities">
                        @foreach ($pp['cities'] as $ck => $c)
                            @php($own = $c['route'])
                            <button type="button" wire:click="toggleCity(@js($pp['province']), @js($c['city']))" @class(['ds-rt__city', 'is-mine' => $selRoute && $own === $selRoute->id, 'is-other' => $own && (! $selRoute || $own !== $selRoute->id), 'is-none' => ! $own && ! $pp['route']])>
                                <em>{{ $selRoute && $own === $selRoute->id ? '✓' : ($own ? '●' : '+') }}</em>{{ $c['city'] }} <small>{{ $c['n'] }}</small>@if ($h = $hubOf($pp['province'], $c['city']))<i class="ds-rt__hub" title="Also covered by {{ $h }} (Hub areas). Sort to trips: Direct or Hub.">⇢ {{ $h }}</i>@endif
                                @if ($own && isset($byId[$own]) && (! $selRoute || $own !== $selRoute->id))<small style="color: {{ $byId[$own]->color }}">{{ $byId[$own]->name }}</small>@endif
                            </button>
                        @endforeach
                    </span>
                    <small class="ds-te__hint">✓ on this route · ● on another route (tap to move it here) · + no route yet · ⇢ a hub also covers it (Sort to trips: Direct or Hub). A city is on one route only.</small>
                @elseif (empty($places))
                    <small class="ds-te__hint">No boxes are waiting in this warehouse now. Type a place below.</small>
                @endif
                @if ($selRoute)
                    <span class="ds-rt__type"><input type="text" wire:model="newProv" class="ds-te__input" placeholder="Province (e.g. Cavite)"><input type="text" wire:model="newCity" class="ds-te__input" placeholder="City (empty = the whole province)"><button type="button" wire:click="addPlace" class="ds-nt__chip">+ Add</button></span>
                    @error('newProv')<small class="ds-nt__err">{{ $message }}</small>@enderror
                @endif
            </div>
        </section>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/RoutesPart55Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/RoutesPart55Test.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Filament\Resources\Warehouses\Pages\ListWarehouses;
use App\Filament\Shared\Widgets\RoutesToday;
use App\Filament\Tables\TripList;
use App\Filament\Warehouse\Pages\Hubroute;
use App\Filament\Warehouse\Pages\Routes as RoutesPage;
use App\Filament\Warehouse\Resources\Deliverylogs\Pages\CreateDeliverylog;
use App\Filament\Warehouse\Resources\Deliverylogs\Pages\ListDeliverylogs;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Truck;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Warehouses\WarehouseRoute;
use App\Models\Warehouses\WarehouseRoutePlace;
use App\Support\Dev\SetupGuide;
use App\Support\Warehouses\Coverage;
use App\Support\Warehouses\Routes;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Routes::forget();
    $this->wh = Warehouse::firstOrFail();
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->user->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($this->user);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    Invoice::query()->update(['is_assigned' => true]);
    Truck::query()->update(['is_assigned' => false, 'is_active' => true]);
    $this->truck = Truck::where('logistichub_id', $this->user->logistichub_id)->firstOrFail();
    $base = Invoice::firstOrFail();
    $this->box = function (string $prov, string $city, string $no) use ($base) {
        $i = $base->replicate();
        $i->forceFill(['invoice' => $no, 'receiver_province' => $prov, 'receiver_city' => $city, 'is_verified' => true, 'is_assigned' => false,
            'wh_is_assigned' => false, 'is_delivered' => false, 'warehouse_id' => $this->wh->id, 'set_key' => null])->save();

        return $i->fresh();
    };
    $this->south = Routes::save($this->wh->id, null, ['name' => 'MM-South', 'color' => '#2fb36b', 'days' => ['mon', 'wed', 'fri'], 'truck_id' => $this->truck->id], $this->user);
    $this->cav = Routes::save($this->wh->id, null, ['name' => 'Cavite', 'color' => '#f59e0b', 'days' => [], 'truck_id' => null], $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Parañaque', true, $this->user);
    Routes::setPlace($this->wh->id, $this->south->id, 'Metro Manila', 'Las Piñas', true, $this->user);
    Routes::setPlace($this->wh->id, $this->cav->id, 'Cavite', null, true, $this->user);
    ($this->box)('Metro Manila', 'Parañaque City', 'R-1001');
    ($this->box)('NCR', 'Las Pinas', 'R-1002');
    ($this->box)('Cavite', 'Bacoor', 'R-1003');
    ($this->box)('Cavite', 'Imus', 'R-1004');
    ($this->box)('Batangas', 'Lipa', 'R-1005');
    Routes::forget();
});

it('finds the route of a place: a city route wins, one route per city, and the waiting boxes by route', function () {
    $wh = $this->wh->id;
    expect(Routes::routeIdFor($wh, 'NCR', 'Paranaque'))->toBe($this->south->id)
        ->and(Routes::routeIdFor($wh, 'Province of Cavite', 'Dasmariñas City'))->toBe($this->cav->id)
        ->and(Routes::routeIdFor($wh, 'Batangas', 'Lipa'))->toBeNull();

    // a city of Cavite moved to MM-South wins over the whole-province route
    Routes::setPlace($wh, $this->south->id, 'Cavite', 'Bacoor', true, $this->user);
    expect(Routes::routeIdFor($wh, 'Cavite', 'Bacoor'))->toBe($this->south->id)
        ->and(Routes::routeIdFor($wh, 'Cavite', 'Imus'))->toBe($this->cav->id);
    // putting a city on another route moves it (never two routes)
    Routes::setPlace($wh, $this->cav->id, 'Cavite', 'Bacoor', true, $this->user);
    expect(WarehouseRoutePlace::where('city_key', 'bacoor')->count())->toBe(1)
        ->and(Routes::routeIdFor($wh, 'Cavite', 'Bacoor'))->toBe($this->cav->id);

    $waiting = Routes::waiting($wh, $this->user->logistichub_id);
    expect($waiting[$this->south->id])->toBe(2)->and($waiting[$this->cav->id])->toBe(2)->and($waiting[0])->toBe(1)
        ->and(Routes::lone($wh)->first()['city'])->toBe('Lipa')
        ->and(Routes::isDay($this->cav->fresh()))->toBeTrue()
        ->and(Routes::daysText($this->south->fresh()))->toBe('Mon · Wed · Fri')
        ->and(Routes::daysText($this->cav->fresh()))->toBe('Every day');
});

it('lets the warehouse make, fill and remove a route on the Delivery routes page', function () {
    Livewire::test(RoutesPage::class)->assertSee('Delivery routes')->assertSee('MM-South')->assertSee('Cavite')
        ->assertSee('has boxes but no route')->assertSee('Lipa')
        ->call('newRoute')->assertSet('name', 'New route 3')->set('name', 'Batangas')->call('toggleDay', 'tue')->call('save')->assertHasNoErrors()
        ->call('addLone', 'Batangas', 'Lipa')
        ->set('newProv', 'Batangas')->set('newCity', 'Tanauan')->call('addPlace')->assertHasNoErrors();
    Routes::forget();
    $bat = Routes::of($this->wh->id)->firstWhere('name', 'Batangas');
    expect($bat)->not->toBeNull()->and($bat->places->pluck('city')->sort()->values()->all())->toBe(['Lipa', 'Tanauan'])
        ->and(Routes::routeIdFor($this->wh->id, 'Batangas', 'Lipa'))->toBe($bat->id);

    Livewire::test(RoutesPage::class)->call('pick', $bat->id)->call('toggleCity', 'Batangas', 'Lipa')->call('remove');
    Routes::forget();
    expect(Routes::of($this->wh->id)->pluck('name')->all())->not->toContain('Batangas')
        ->and(Routes::routeIdFor($this->wh->id, 'Batangas', 'Lipa'))->toBeNull();
});

it('puts the route under Direct on New trip by hand, picks its truck and saves it on the trip', function () {
    $other = Truck::where('logistichub_id', $this->user->logistichub_id)->where('id', '!=', $this->truck->id)->first();
    $page = Livewire::test(CreateDeliverylog::class)->assertSee('Which route?')->assertSee('MM-South')->assertSee('No route');
    if ($other) {
        $page->call('pickTruck', $other->id);
    }
    $page->call('pickRoute', $this->south->id)->assertSet('truck', $this->truck->id)->assertSee('Default truck of MM-South')
        ->assertSee('🛣️ Route')->call('createTrip', true)->assertHasNoErrors()->assertRedirectContains('ownerRecord=');
    $trip = Deliverylog::latest('id')->firstOrFail();
    expect((int) $trip->route_id)->toBe($this->south->id)->and((int) $trip->truck_id)->toBe($this->truck->id);

    // To a partner hub: no route
    $hub = User::where('email', 'company@example.com')->value('logistichub_id');
    Livewire::test(CreateDeliverylog::class)->call('pickRoute', $this->south->id)->call('pickGo', 'hub')->call('pickHub', $hub)
        ->assertDontSee('Which route?')->call('createTrip', false)->assertHasNoErrors();
    expect(Deliverylog::latest('id')->value('route_id'))->toBeNull();
});

it('has no routes on the Admin New trip page', function () {
    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $admin->forceFill(['warehouse_id' => $this->wh->id])->save();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(App\Filament\Resources\Deliverylogs\Pages\CreateDeliverylog::class)->assertDontSee('Which route?')
        ->call('pickRoute', $this->south->id)->call('createTrip', false)->assertHasNoErrors();
    expect(Deliverylog::latest('id')->value('route_id'))->toBeNull();
});

it('shows only the route boxes on Assign invoices, and every box when the chip is cleared', function () {
    $trip = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual', 'route_id' => $this->cav->id]);
    $mine = Invoice::whereIn('invoice', ['R-1003', 'R-1004'])->get();
    $rest = Invoice::whereIn('invoice', ['R-1001', 'R-1005'])->get();
    Livewire::withQueryParams(['ownerRecord' => $trip->id])->test(Hubroute::class)
        ->assertCanSeeTableRecords($mine)->assertCanNotSeeTableRecords($rest)
        ->removeTableFilter('ruta')->assertCanSeeTableRecords($rest);
    Livewire::withQueryParams([]);
});

it('shows the route on Delivery trips, filters Direct by route, and has the route cards on top', function () {
    $a = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual', 'route_id' => $this->south->id]);
    $b = Deliverylog::create(['trip_day' => 1, 'eta' => today()->addDay(), 'departure_date' => today(), 'logistichub_id' => $this->user->logistichub_id,
        'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id, 'made_by' => 'manual']);
    expect(TripList::goes($a)['to'])->toBe('🛣️ MM-South')->and(TripList::goes($a)['dot'])->toBe('#2fb36b');

    Livewire::test(ListDeliverylogs::class)->assertCanSeeTableRecords([$a, $b])
        ->filterTable('going', ['v' => 'direct', 'r' => (string) $this->south->id])->assertCanSeeTableRecords([$a])->assertCanNotSeeTableRecords([$b])
        ->filterTable('going', ['v' => 'direct', 'r' => 'none'])->assertCanSeeTableRecords([$b])->assertCanNotSeeTableRecords([$a])
        ->call('routeFilter', $this->south->id)->assertCanSeeTableRecords([$a])->assertCanNotSeeTableRecords([$b]);

    Livewire::test(RoutesToday::class)->assertSee('Today by route')->assertSee('MM-South')->assertSee('no trip yet')
        ->call('pick', $this->south->id)->assertDispatched('ds-route-filter');
});

it('no longer calls a province in Warehouse coverage a problem, and sets the default warehouse from the Warehouses list', function () {
    DB::table('hub_areas')->insert(['logistichub_id' => User::where('email', 'company@example.com')->value('logistichub_id'),
        'province' => 'Cebu', 'p_key' => 'cebu', 'c_key' => '', 'b_key' => '', 'created_at' => now(), 'updated_at' => now()]);
    Coverage::add($this->wh->id, 'Cavite', null, $this->user, true);
    $probs = collect(SetupGuide::results(true)['hubareas']['probs'] ?? [])->pluck('t')->join(' | ');
    expect($probs)->not->toContain('Cavite')->and($probs)->toContain('Batangas')->and($probs)->toContain('wala sa Warehouse coverage');

    $admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $other = Warehouse::create(['name' => 'Tarlac warehouse', 'address' => 'x', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'user_id' => $admin->id]);
    Livewire::test(ListWarehouses::class)->assertTableColumnExists('is_default')
        ->callTableAction('makeDefault', $other)->assertHasNoTableActionErrors();
    expect((bool) $other->fresh()->is_default)->toBeTrue()->and((bool) $this->wh->fresh()->is_default)->toBeFalse()
        ->and(Coverage::defaultId())->toBe($other->id);
});

it('makes a route at once with + New route, and starts empty when there is no route (55a)', function () {
    WarehouseRoute::query()->delete();
    WarehouseRoutePlace::query()->delete();
    Routes::forget();
    Livewire::test(RoutesPage::class)->assertSee('No routes yet')->assertSee('Create route')->assertSet('sel', null)
        ->call('save')->assertHasErrors(['name'])->assertSee('Type a name for the route.')
        ->call('newRoute')->assertSet('name', 'New route 1')->assertDispatched('ds-route-name')->assertSee('Save route')
        ->set('name', 'MM-North')->call('save')->assertHasNoErrors();
    Routes::forget();
    expect(Routes::of($this->wh->id)->pluck('name')->all())->toBe(['MM-North']);
});

/** Part 106 → 119g: Remove route asks in its own window (no wire:confirm, no in-page ask). */
it('asks before removing a route', function () {
    $id = Routes::of($this->wh->id)->first()->id;
    Livewire::test(RoutesPage::class)->call('pick', $id)->assertSee('Remove route')->assertDontSee('wire:confirm', false)
        ->mountAction('removeRoute')->assertActionMounted('removeRoute');
});

it('removes a route with the Remove route button and its window (Part 119g)', function () {
    $first = Routes::of($this->wh->id)->first();
    Livewire::test(RoutesPage::class)->call('pick', $first->id)
        ->assertActionVisible('removeRoute')
        ->callAction('removeRoute')
        ->assertHasNoActionErrors();
    Routes::forget();
    expect(Routes::of($this->wh->id)->pluck('id')->all())->not->toContain($first->id);
});
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- tests/Feature/TripEditLinkPart119eTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TripEditLinkPart119eTest.php' <<'DISPATCH_FILE_END_6'
<?php

use App\Filament\Pages\Trip;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\User;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 119e: on a partner hub's trip the office's trip page opens Partner hubs, not the edit page (that gave 404). */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
});

it('links own trips to edit and partner trips to Partner hubs', function () {
    $own = Deliverylog::where('logistichub_id', $this->admin->logistichub_id)->firstOrFail();
    $partner = Logistichub::where('is_company', true)->firstOrFail();
    $theirs = Deliverylog::create(['trip_number' => $partner->hub_code.'9119', 'truck_id' => null, 'logistichub_id' => $partner->id, 'assigned_to' => $partner->id,
        'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);

    Livewire::withQueryParams(['trip' => $own->id])->test(Trip::class)->assertOk()->assertSee('Boxes & edit')->assertDontSee('Open in Partner hubs');
    Livewire::withQueryParams(['trip' => $theirs->id])->test(Trip::class)->assertOk()->assertSee('Open in Partner hubs'); // (the page's help text may still name Boxes & edit when there is no truck)
});
DISPATCH_FILE_END_6

echo "▶ Updating the database"
php artisan migrate --force

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="RoutesPart55Test|TripEditLinkPart119eTest|SpeedPart119Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# ---------------------------------------------------------------- Part 119d: check the trip_no index and the speed
echo "▶ Speed now"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then
  echo "  (skipped here: only on the server)"
else
  HELP="$(mktemp /tmp/speed119d-XXXXXX.php)"
  cat > "$HELP" <<'PHPEOF'
<?php
$base = getcwd();
require $base.'/vendor/autoload.php';
$app = require $base.'/bootstrap/app.php';
$app->make(Illuminate\Contracts\Console\Kernel::class)->bootstrap();
$ms = function (callable $f) { $t = microtime(true); try { $f(); } catch (\Throwable $e) { return 'error'; } return round((microtime(true) - $t) * 1000).' ms'; };
$has = Illuminate\Support\Facades\Schema::hasColumn('connector_events', 'trip_no');
echo '  trip_no index                 '.($has ? 'yes ✓' : 'no (the old way is used)')."\n";
if ($has) {
    $n = Illuminate\Support\Facades\DB::table('connector_events')->whereNotNull('trip_no')->count();
    echo '  statuses with a trip number   '.number_format($n)."\n";
}
App\Support\Trips\TripDelete::forget();
echo '  empty-trip check × 20 trips   '.$ms(function () { foreach (App\Models\Deliverylog::latest('id')->limit(20)->get() as $t) { App\Support\Trips\TripDelete::blocker($t); } })."   (before: 449 ms)\n";
echo '  cache write + read            '.$ms(function () { cache()->put('speedcheck', 1, 10); cache()->get('speedcheck'); cache()->forget('speedcheck'); })."\n";
PHPEOF
  php "$HELP" 2>/dev/null || echo "  (could not measure)"
  rm -f "$HELP"
  if ! grep -q "trip_no added" storage/logs/laravel.log 2>/dev/null; then
    echo "  Why trip_no was not added (database message, no data):"
    grep -o "Part 119d: trip_no [A-Z]* not added.\{0,220\}" storage/logs/laravel.log 2>/dev/null | tail -3 | sed 's/^/    /' || true
  fi
fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
