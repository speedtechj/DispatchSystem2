#!/usr/bin/env bash
#
# Dispatch System — Part 93: popup for trips not taken by the driver
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part93-not-taken.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 9 files"

# ---------------------------------------------------------------- app/Filament/Pages/DriverAppSettings.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/DriverAppSettings.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\AppSetting;
use App\Support\Auth\DriverPins;
use App\Support\Trips\NotTaken;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/**
 * Part 87 (board 123 · O4): Admin › Settings › Driver app › Driver sign-in. Email + password with a PIN
 * when the driver sets one (now), or "PIN only" once every driver has a PIN (email + password hidden).
 */
class DriverAppSettings extends Page
{
    protected string $view = 'filament.pages.driver-app-settings';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedDevicePhoneMobile;

    protected static ?string $navigationLabel = 'Driver app';

    protected static ?string $title = 'Driver app';

    protected static ?string $slug = 'driver-app-settings';

    public string $signIn = 'password';

    // Part 93 (board 129): Trip not taken by the driver
    public string $ntMode = 'after';

    public int $ntWait = 30;

    public string $ntAt = '09:00';

    public int $ntEvery = 60;

    /** @var list<string> */
    public array $ntPanels = [];

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->signIn = DriverPins::ready() ? DriverPins::mode() : 'password';
        $s = NotTaken::settings();
        [$this->ntMode, $this->ntWait, $this->ntAt, $this->ntEvery, $this->ntPanels] = [$s['mode'], $s['wait'], $s['at'], $s['every'], $s['panels']];
    }

    public function saveNotTaken(): void
    {
        NotTaken::save(['mode' => $this->ntMode, 'wait' => $this->ntWait, 'at' => $this->ntAt, 'every' => $this->ntEvery, 'panels' => $this->ntPanels]);
        $this->mount();
        Notification::make()->title('Saved · trip not taken popup')->body($this->ntPanels
            ? ($this->ntMode === 'day' ? 'Shows on the departure day at '.$this->ntAt.'.' : 'Shows '.$this->ntWait.' min after loading is done.')
            : 'Off: no panel is chosen.')->success()->send();
    }

    public function save(): void
    {
        if (! DriverPins::ready()) {
            return;
        }
        $this->signIn = $this->signIn === 'pin_only' ? 'pin_only' : 'password';
        if ($this->signIn === 'pin_only' && ($n = DriverPins::withoutPin()->count()) > 0) {
            Notification::make()->title('Not yet: '.$n.' '.str('driver')->plural($n).' without a PIN')
                ->body('PIN only turns on when every driver has a PIN. Otherwise they could not sign in.')->warning()->send();
            $this->signIn = 'password';

            return;
        }
        AppSetting::put('driver.sign_in', $this->signIn);
        Notification::make()->title($this->signIn === 'pin_only' ? 'Saved · drivers sign in with their PIN only' : 'Saved · email + password, PIN if the driver sets one')->success()->send();
    }

    protected function getViewData(): array
    {
        if (! DriverPins::ready()) {
            return ['pins' => false, 'all' => 0, 'without' => collect(), 'with' => 0];
        }
        $all = DriverPins::drivers()->count();
        $without = DriverPins::withoutPin();

        return ['pins' => true, 'all' => $all, 'without' => $without, 'with' => $all - $without->count()];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Livewire/TripNotTaken.php
mkdir -p 'app/Livewire'
cat > 'app/Livewire/TripNotTaken.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Livewire;

use App\Models\Deliverylog;
use App\Support\Trips\NotTaken;
use Filament\Notifications\Notification;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Locked;
use Livewire\Component;

/**
 * Part 93 (board 129): the popup "trips are ready but not taken by the driver", on every page of
 * Admin, Warehouse and Partner hub (own hub's trips only). Checks every 2 minutes.
 */
class TripNotTaken extends Component
{
    #[Locked]
    public string $panel = 'admin';

    /** The trip being marked as left (the confirm step). */
    public ?int $leaving = null;

    public string $leftAt = '';

    public string $why = '';

    public function mount(string $panel): void
    {
        $this->panel = array_key_exists($panel, NotTaken::PANELS) ? $panel : 'admin';
    }

    protected function rows(): Collection
    {
        $hub = (int) Auth::user()?->logistichub_id;

        return NotTaken::on($this->panel) && $hub ? NotTaken::trips($hub) : collect();
    }

    /** ✕: shows again after "Show again every". */
    public function closePopup(): void
    {
        NotTaken::snooze(Auth::id(), NotTaken::settings()['every'], $this->rows()->pluck('id')->all());
        $this->leaving = null;
    }

    /** Open the trip: the popup steps aside (until "Show again every") so the trip page can be used. */
    public function openTrip(int $id): void
    {
        $url = $this->rows()->contains('id', $id) ? NotTaken::tripUrl($this->panel, $id) : null;
        if ($url) {
            $this->closePopup();
            $this->redirect($url);
        }
    }

    public function remind(): void
    {
        NotTaken::snooze(Auth::id(), NotTaken::REMIND, $this->rows()->pluck('id')->all());
        $this->leaving = null;
    }

    public function startLeft(int $id): void
    {
        if (! $this->rows()->contains('id', $id)) {
            return;
        }
        $this->leaving = $id;
        $this->leftAt = now()->format('Y-m-d\TH:i');
        $this->why = '';
        $this->resetErrorBag();
    }

    public function cancelLeft(): void
    {
        $this->leaving = null;
        $this->resetErrorBag();
    }

    public function markLeft(): void
    {
        $row = $this->rows()->firstWhere('id', $this->leaving);
        $trip = $row ? Deliverylog::find($row['id']) : null;
        if (! $trip) {
            $this->leaving = null;

            return;
        }
        $this->resetErrorBag();
        $at = rescue(fn () => Carbon::parse($this->leftAt), null, false);
        if (! $at) {
            $this->addError('leftAt', 'Enter when the truck left.');
        } elseif ($at->gt(now()->addMinute())) {
            $this->addError('leftAt', 'Left at can’t be later than now.');
        }
        if (trim($this->why) === '') {
            $this->addError('why', 'Write why the office marks it as left.');
        }
        if ($this->getErrorBag()->isNotEmpty()) {
            return;
        }
        NotTaken::markLeft($trip, $at, mb_substr($this->why, 0, 200), Auth::user());
        Notification::make()->title('Trip '.$trip->trip_number.' marked as left')
            ->body('It is On the road. “Out for delivery” is sent. Written in the trip history.')->success()->send();
        $this->leaving = null;
        $this->why = '';
    }

    public function render()
    {
        $rows = $this->rows();
        $show = $rows->isNotEmpty() && ($this->leaving !== null || ! NotTaken::snoozed(Auth::id(), $rows->pluck('id')->all()));

        return view('livewire.trip-not-taken', [
            'rows' => $rows,
            'show' => $show,
            'leavingRow' => $this->leaving ? $rows->firstWhere('id', $this->leaving) : null,
            'every' => NotTaken::settings()['every'],
        ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Support/AppHooks.php
mkdir -p 'app/Support'
cat > 'app/Support/AppHooks.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support;

use App\Models\Container;
use App\Models\DeliveryAttempt;
use App\Models\Tripinvoice;
use App\Livewire\HelpDrawer;
use App\Support\Help\Help;
use App\Support\Maps\SortQueue;
use App\Support\Sms\SmsEvents;
use Filament\Support\Facades\FilamentView;
use Filament\View\PanelsRenderHook;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Blade;
use Illuminate\Support\Facades\Schema;
use Livewire\Livewire;

/**
 * App-wide hooks that do not belong to one panel. Registered from
 * DeliveryPanelProvider::boot() so no shared provider file needs changing.
 */
class AppHooks
{
    public static function register(): void
    {
        // Browser tab icon for all four panels (Admin → App icon & favicon).
        FilamentView::registerRenderHook(
            PanelsRenderHook::HEAD_END,
            fn (): string => view('pwa.favicon', ['url' => Pwa::faviconUrl(), 'version' => Pwa::faviconVersion()])->render(),
        );

        // Help guide: the "?" in the top bar (Admin, Warehouse, Partner hub) and the help panel it opens.
        // The Scan app and the Driver app have their own "?" in the screen header.
        Livewire::component('help-drawer', HelpDrawer::class);
        FilamentView::registerRenderHook(
            PanelsRenderHook::USER_MENU_BEFORE,
            fn (): string => in_array(Help::currentApp(), ['admin', 'warehouse', 'company'], true) && Auth::check() && Help::ready()
                ? view('filament.help.topbar-button', ['tl' => Help::lang() === 'tl'])->render() : '',
        );
        FilamentView::registerRenderHook(
            PanelsRenderHook::BODY_END,
            fn (): string => Auth::check() && Help::ready()
                ? Blade::render('@livewire(\'help-drawer\', [\'app\' => $app, \'route\' => $route], key(\'help-drawer\'))', ['app' => Help::currentApp(), 'route' => request()->route()?->getName()])
                : '',
        );

        // Part 93 (board 129): popup for trips ready but not taken by the driver (Admin, Warehouse, Partner hub).
        Livewire::component('trip-not-taken', \App\Livewire\TripNotTaken::class);
        FilamentView::registerRenderHook(
            PanelsRenderHook::BODY_END,
            function (): string {
                $panel = \Filament\Facades\Filament::getCurrentPanel()?->getId();
                if (! Auth::check() || ! Auth::user()->logistichub_id || ! in_array($panel, ['admin', 'warehouse', 'company'], true)) {
                    return '';
                }

                return rescue(fn () => \App\Support\Trips\NotTaken::on($panel)
                    ? Blade::render('@livewire(\'trip-not-taken\', [\'panel\' => $panel], key(\'trip-not-taken\'))', ['panel' => $panel])
                    : '', '', true);
            },
        );

        // Remember when a container is marked unloaded (for the Containers widget).
        Container::saving(function (Container $container): void {
            if ($container->isDirty('is_unloaded') && Schema::hasColumn('containers', 'unloaded_at')) {
                $container->unloaded_at = $container->is_unloaded ? now() : null;
            }
        });

        // Maps & routes: a trip is sorted again when boxes are added to it or taken off it.
        // SMS to receivers: right after the page has answered, so nobody waits for the text.
        $sms = function (callable $job): void {
            if (app()->runningUnitTests()) {
                return; // tests call SmsEvents directly
            }
            app()->terminating(function () use ($job) {
                try {
                    if (Schema::hasTable('sms_messages')) {
                        $job();
                    }
                } catch (\Throwable $e) {
                    report($e);
                }
            });
        };
        Tripinvoice::saved(function (Tripinvoice $box) use ($sms): void {
            if ($box->is_delivered && $box->wasChanged('is_delivered')) {
                $sms(fn () => SmsEvents::delivered($box->fresh()));
            }
            if ($box->logistichub_id && $box->wasChanged('logistichub_id')) {
                $sms(fn () => SmsEvents::hubArrived($box->fresh()));
            }
        });
        DeliveryAttempt::created(fn ($a) => $sms(fn () => SmsEvents::notDelivered($a)));

        // Part 47: what happens here becomes a status in the Outbox for the consolidator's connector.
        \App\Support\Connectors\Hooks::register();

        // Dashboard box counts are kept 60 seconds; forget them when boxes change.
        Tripinvoice::saved(fn () => HubBoxes::forget());
        Tripinvoice::deleted(fn () => HubBoxes::forget());
        DeliveryAttempt::created(fn () => HubBoxes::forget());

        Tripinvoice::saved(function (Tripinvoice $box): void {
            if ($box->wasRecentlyCreated || $box->wasChanged(['deliverylog_id', 'deliveryloghub_id'])) {
                SortQueue::touch($box->deliverylog_id, $box->deliveryloghub_id, $box->getOriginal('deliverylog_id'), $box->getOriginal('deliveryloghub_id'));
            }
        });
        Tripinvoice::deleted(fn (Tripinvoice $box) => SortQueue::touch($box->deliverylog_id, $box->deliveryloghub_id));
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/TripFlow.php
mkdir -p 'app/Support'
cat > 'app/Support/TripFlow.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support;

use App\Models\Deliverylog;
use App\Models\TripCrew;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use App\Services\TripAssignment;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * A trip from plan to closed: Planned → Loading → Ready → On the road → Back → Closed.
 * Each trip keeps its own crew (copied from the truck team). The trip closes and the truck is
 * released by itself when every box is delivered or returned.
 */
class TripFlow
{
    /** key => [label, who moves it on, colour] */
    public const STAGES = [
        'waiting' => ['Next trip · waits for the truck', 'Automatic', 'gray'],
        'planned' => ['Planned', 'Office', 'info'],
        'loading' => ['Loading', 'Warehouse', 'warning'],
        'ready' => ['Ready', 'Office locked it', 'primary'],
        'road' => ['On the road', 'Driver', 'success'],
        'back' => ['Back', 'Driver', 'warning'],
        'closed' => ['Closed', 'Automatic', 'gray'],
    ];

    public const RELEASE_REASONS = [
        'done' => 'Trip done',
        'hub' => 'Boxes handed to the partner hub',
        'broke_down' => 'Truck broke down',
        'cancelled' => 'Trip cancelled',
        'other' => 'Other',
    ];

    public const SWAP_REASONS = ['sick' => 'Sick', 'day_off' => 'Day off', 'other_truck' => 'On another truck', 'other' => 'Other'];

    public static function ready(): bool
    {
        static $ready;

        return $ready ??= Schema::hasTable('trip_crews') && Schema::hasColumn('deliverylogs', 'taken_at');
    }

    public static function queueReady(): bool
    {
        static $ready;

        return $ready ??= Schema::hasColumn('deliverylogs', 'waits_for');
    }

    // ------------------------------------------------------------------ next trip waiting

    /** Trips not waiting for another trip that still runs (the trip they waited for may be closed by hand). */
    public static function notWaiting($q)
    {
        return $q->where(fn ($q) => $q->whereNull('waits_for')
            ->orWhereIn('waits_for', Deliverylog::query()->select('id')->where('is_active', false)));
    }

    /** The trip that still runs on this truck (another one than $except). */
    public static function runningOn(?int $truckId, ?int $except = null): ?Deliverylog
    {
        return $truckId ? Deliverylog::where('truck_id', $truckId)->where('is_active', true)
            ->when($except, fn ($q) => $q->whereKeyNot($except))
            ->when(static::queueReady(), fn ($q) => static::notWaiting($q))->oldest('id')->first() : null;
    }

    /** Trips loaded once for a whole list (speed): [app id, id => trip]. Set by known(). */
    protected static array $known = [null, [], []];

    /** Remember these trips' "waits for" trips for this request, so stage() needs no query per row. */
    public static function known(iterable $trips): void
    {
        $ids = collect($trips)->pluck('waits_for')->filter()->unique()->values()->all();
        $tripIds = collect($trips)->pluck('id')->all();
        static::$known = [spl_object_id(app()), $ids && static::queueReady() ? Deliverylog::whereIn('id', $ids)->get()->keyBy('id')->all() : [],
            // trip id => has a loaded box (for stage(): loading)
            array_fill_keys(Tripinvoice::whereIn('deliverylog_id', $tripIds)->where('is_loaded', true)->distinct()->pluck('deliverylog_id')->all(), true) + array_fill_keys($tripIds, false)];
    }

    /** This trip waits for the truck's current trip to close. */
    public static function waitsFor(Deliverylog $trip): ?Deliverylog
    {
        if (! static::queueReady() || ! $trip->waits_for) {
            return null;
        }
        $before = static::$known[0] === spl_object_id(app()) && isset(static::$known[1][$trip->waits_for])
            ? static::$known[1][$trip->waits_for] : Deliverylog::find($trip->waits_for);

        return $before && $before->is_active ? $before : null;
    }

    /** The next trip planned for the same truck, waiting for this one. */
    public static function nextAfter(Deliverylog $trip): ?Deliverylog
    {
        return static::queueReady() ? Deliverylog::where('waits_for', $trip->id)->where('is_active', true)->oldest('id')->first() : null;
    }

    /** Truck list for a trip: free trucks, and trucks still out (the trip then waits for them). */
    public static function truckOptions(?int $hubId, ?int $tripId = null): array
    {
        // Own trucks, and rental trucks booked today (own first).
        $trucks = Rentals::usable(Truck::query()->where('is_active', 1)->when($hubId, fn ($q) => $q->where('logistichub_id', $hubId)))
            ->get()->sortBy(fn ($t) => [$t->isRental() ? 1 : 0, $t->plate_no])->values();

        return $trucks->mapWithKeys(function ($t) use ($tripId) {
            $on = $t->is_assigned ? static::runningOn($t->id, $tripId) : null;
            if ($t->is_assigned && ! $on && ! static::queueReady()) {
                return [];
            }

            return [$t->id => $t->plate_no.($t->isRental() ? ' · rental, '.(Rentals::rateText($t) ?: 'booked today') : '').($on ? ' · on '.$on->trip_number.' (this trip waits for it)' : '')];
        })->all();
    }

    // ------------------------------------------------------------------ steps

    public static function stage(Deliverylog $trip): string
    {
        if (! $trip->is_active) {
            return 'closed';
        }
        if (static::waitsFor($trip)) {
            return 'waiting';
        }
        if (static::ready() && $trip->back_at) {
            return 'back';
        }
        if (static::ready() && $trip->taken_at) {
            return 'road';
        }
        if ($trip->is_lock) {
            return 'ready';
        }
        $known = static::$known[0] === spl_object_id(app()) && array_key_exists($trip->id, static::$known[2]) ? static::$known[2][$trip->id] : null;
        if ($trip->is_current || ($known ?? Tripinvoice::where('deliverylog_id', $trip->id)->where('is_loaded', true)->exists())) {
            return 'loading';
        }

        return 'planned';
    }

    public static function label(Deliverylog $trip): string
    {
        return static::STAGES[static::stage($trip)][0];
    }

    /** The leadman (or anyone on the crew) takes the trip: it is on the road, with the box count confirmed. */
    public static function take(Deliverylog $trip, ?User $by = null, ?\DateTimeInterface $at = null): void
    {
        if (! static::ready() || $trip->taken_at) {
            return;
        }
        $by ??= Auth::user();
        // Part 93: the office's "Mark as left" gives the time the truck left
        $trip->forceFill(['taken_at' => $at ?? now(), 'taken_by' => $by?->id, 'taken_boxes' => static::boxes($trip)->count(), 'is_current' => true])->save();
    }

    /** The driver is back at the hub; boxes not delivered are scanned back with Return boxes. */
    public static function back(Deliverylog $trip): void
    {
        if (! static::ready() || $trip->back_at) {
            return;
        }
        $trip->forceFill(['back_at' => now(), 'taken_at' => $trip->taken_at ?? now()])->save();
        static::maybeClose($trip->fresh());
    }

    /** Boxes the trip still carries (main trip or a partner hub's own trip). */
    public static function boxes(Deliverylog $trip)
    {
        return Tripinvoice::query()->where(fn ($q) => $q->where('deliverylog_id', $trip->id)->orWhere('deliveryloghub_id', $trip->id));
    }

    /** Part 66: boxes on the trip that were never scanned at Load (and not delivered). */
    public static function notLoaded(Deliverylog $trip)
    {
        return Tripinvoice::query()->where('deliverylog_id', $trip->id)
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    /**
     * Part 66: when a trip closes, the boxes never scanned at Load go back to the floor (off the trip),
     * so they are not left as “Trip over, not loaded” in Why on floor. Returns how many.
     */
    public static function unloadUnscanned(Deliverylog $trip): int
    {
        $rows = static::notLoaded($trip)->get();
        foreach ($rows as $row) {
            \App\Models\Invoice::whereKey($row->invoice_id)->update(['is_assigned' => false]);
            $row->delete(); // the Box history hook writes “taken off the trip”
        }

        return $rows->count();
    }

    /** Boxes still to deliver or return. Boxes a partner hub received off this truck count as done. */
    public static function left(Deliverylog $trip): int
    {
        $handed = TruckReceiptReady::finishedHubs($trip->id);

        return static::boxes($trip)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->when($handed, fn ($q) => $q->where(fn ($q) => $q->whereNull('logistichub_id')->orWhereNotIn('logistichub_id', $handed)->orWhere('deliveryloghub_id', $trip->id)))
            ->count();
    }

    /** Close the trip and free the truck when nothing is left: every box delivered, returned or received by the hub. */
    public static function maybeClose(?Deliverylog $trip): bool
    {
        if (! $trip || ! static::ready() || ! $trip->is_active || ! $trip->truck_id) {
            return false;
        }
        // Every box delivered, returned (taken off the trip) or received by the partner hub.
        $total = static::boxes($trip)->count();
        if ($total === 0 ? ! $trip->back_at : static::left($trip) > 0) {
            return false;
        }
        static::release($trip, 'done', auto: true);

        return true;
    }

    /** Free the truck and close the trip (by itself, or by the office with a reason). */
    public static function release(Deliverylog $trip, string $reason = 'done', bool $auto = false): void
    {
        app(TripAssignment::class)->releaseTruck($trip);
        if (static::ready()) {
            $trip->forceFill(['closed_at' => now(), 'release_reason' => $auto ? 'auto' : $reason]
                // done by itself: the Delivered date fills in (board 45c)
                + ($auto && ! $trip->delivery_date ? ['delivery_date' => now()->toDateString()] : []))->saveQuietly();
        }
        // The next trip waiting for this truck starts now: the crew sees it right away.
        if ($next = static::nextAfter($trip)) {
            $next->forceFill(['waits_for' => null])->saveQuietly();
            // More trips planned for this truck: they now wait for the one that just started, in order.
            Deliverylog::where('waits_for', $trip->id)->where('is_active', true)->whereKeyNot($next->id)->update(['waits_for' => $next->id]);
            $trip->truck?->update(['is_assigned' => true]);
        }
    }

    // ------------------------------------------------------------------ crew of the trip

    /** Copy the truck team onto the trip, when it has no crew yet. */
    public static function copyCrew(Deliverylog $trip): void
    {
        if (! static::ready() || ! $trip->truck_id || TripCrew::where('deliverylog_id', $trip->id)->exists()) {
            return;
        }
        // Only active people: someone made inactive stays off new trips.
        $users = User::with('workposition')->where('is_active', true)->whereIn('id', Truckcrew::where('truck_id', $trip->truck_id)->pluck('crew'))->get();
        foreach ($users as $u) {
            TripCrew::firstOrCreate(['deliverylog_id' => $trip->id, 'user_id' => $u->id], ['role' => $u->workposition?->position_description]);
        }
    }

    /** The truck changed before the trip left: take the new truck's team. */
    public static function truckChanged(Deliverylog $trip, ?int $oldTruckId = null): void
    {
        if (! static::ready() || $trip->taken_at) {
            return;
        }
        // The old truck's team leaves the trip; people the office picked by hand stay.
        $oldTeam = $oldTruckId ? Truckcrew::where('truck_id', $oldTruckId)->pluck('crew') : collect();
        TripCrew::where('deliverylog_id', $trip->id)->whereNull('replaces_user_id')->whereIn('user_id', $oldTeam)->delete();
        static::forgetCrew();
        if (! TripCrew::where('deliverylog_id', $trip->id)->exists()) {
            static::copyCrew($trip);
        }
    }

    /** Someone joined or left the truck team: update the trips of the truck that did not leave yet. */
    public static function teamChanged(int $truckId, int $userId, bool $joined): void
    {
        if (! static::ready() || ! $truckId || ! $userId || ($joined && ! User::whereKey($userId)->where('is_active', true)->exists())) {
            return;
        }
        $trips = Deliverylog::where('truck_id', $truckId)->where('is_active', true)->whereNull('taken_at')->pluck('id');
        foreach ($trips as $tripId) {
            if ($joined) {
                if (! TripCrew::where('deliverylog_id', $tripId)->where('replaces_user_id', $userId)->exists()) {
                    TripCrew::firstOrCreate(['deliverylog_id' => $tripId, 'user_id' => $userId], ['role' => User::find($userId)?->workposition?->position_description]);
                }
            } else {
                TripCrew::where('deliverylog_id', $tripId)->where('user_id', $userId)->whereNull('replaces_user_id')->delete();
                static::forgetCrew();
            }
        }
    }

    /** @return Collection<int, TripCrew> */
    /** @var array<string, Collection> crew per trip, once per request (cleared when the crew changes) */
    protected static array $crewMemo = [];

    public static function forgetCrew(): void
    {
        static::$crewMemo = [];
    }

    public static function crew(Deliverylog $trip): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $key = spl_object_id(app()).':'.$trip->id;
        if (isset(static::$crewMemo[$key])) {
            return static::$crewMemo[$key];
        }
        static::copyCrew($trip);

        return static::$crewMemo[$key] = TripCrew::with('user.workposition', 'replaces')->where('deliverylog_id', $trip->id)->orderBy('id')->get()
            ->sortBy(fn ($c) => static::isLead($c) ? 0 : 1)->values();
    }

    public static function isLead(TripCrew $c): bool
    {
        return Str::contains(Str::lower((string) ($c->role ?? $c->user?->workposition?->position_description)), 'lead');
    }

    /** Who may tap "I take the trip": the leadman; anyone on the crew when there is no leadman. */
    public static function canTake(Deliverylog $trip, User $user): bool
    {
        $crew = static::crew($trip);
        $leads = $crew->filter(fn ($c) => static::isLead($c));

        return ($leads->isNotEmpty() ? $leads : $crew)->contains(fn ($c) => (int) $c->user_id === (int) $user->id);
    }

    /**
     * Set the crew for this trip only. People not in the truck team are marked as replacing
     * the team members left out.
     *
     * @param  list<int>  $userIds
     */
    public static function setCrew(Deliverylog $trip, array $userIds, ?string $reason = null): void
    {
        $userIds = array_values(array_unique(array_map('intval', $userIds)));
        $team = Truckcrew::where('truck_id', $trip->truck_id)->pluck('crew')->map(fn ($i) => (int) $i)->unique()->values()->all();
        $out = array_values(array_diff($team, $userIds));
        TripCrew::where('deliverylog_id', $trip->id)->whereNotIn('user_id', $userIds)->delete();
        static::forgetCrew();
        $users = User::with('workposition')->whereIn('id', $userIds)->get()->keyBy('id');
        foreach ($userIds as $i => $id) {
            $isNew = ! in_array($id, $team, true);
            TripCrew::updateOrCreate(['deliverylog_id' => $trip->id, 'user_id' => $id], [
                'role' => $users[$id]?->workposition?->position_description,
                'replaces_user_id' => $isNew ? ($out[$i] ?? $out[0] ?? null) : null,
                'reason' => $isNew ? $reason : null,
            ]);
        }
    }

    /** The trip a crew member works on now: newest active trip with them on its crew (or their truck's). */
    public static function tripFor(User $user): ?Deliverylog
    {
        if (static::ready()) {
            $trip = \App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'driver') // Part 92: Dev › Hide old trips
                ->with('truck')->where('is_active', true)
                ->when(static::queueReady(), fn ($q) => static::notWaiting($q))
                ->whereNotIn('id', \App\Support\Shipping\SeaTrucks::riderTripIds()) // board 62: a trip that goes with another truck is not driven
                ->whereIn('id', TripCrew::where('user_id', $user->id)->select('deliverylog_id'))->latest('id')->first();
            if ($trip) {
                return $trip;
            }
        }
        $truckId = Truckcrew::where('crew', $user->getKey())->latest('id')->value('truck_id');
        if (! $truckId) {
            return null;
        }
        $trip = \App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'driver')->with('truck')->where('truck_id', $truckId)->where('is_active', true)
            ->whereNotIn('id', \App\Support\Shipping\SeaTrucks::riderTripIds())
            ->when(static::queueReady(), fn ($q) => static::notWaiting($q))->latest('id')->first();
        // Someone replaced this person on that trip: it is not theirs.
        if ($trip && static::ready() && TripCrew::where('deliverylog_id', $trip->id)->exists()
            && ! TripCrew::where('deliverylog_id', $trip->id)->where('user_id', $user->id)->exists()) {
            return null;
        }

        return $trip;
    }

    /** The trip that closed in the last 12 hours, for the "Trip done" screen. */
    public static function justClosedFor(User $user): ?Deliverylog
    {
        if (! static::ready()) {
            return null;
        }

        return Deliverylog::with('truck')->where('is_active', false)->where('closed_at', '>=', now()->subHours(12))
            ->whereIn('id', TripCrew::where('user_id', $user->id)->select('deliverylog_id'))->latest('closed_at')->first();
    }

    // ------------------------------------------------------------------ warnings (crew board)

    /** Crew people of the hub (null = all hubs). */
    public static function crewPeople(int|false|null $hub): Collection
    {
        return User::with('workposition')->where('is_crew', true)->where('is_active', true)
            ->when(is_int($hub), fn ($q) => $q->where('logistichub_id', $hub))
            ->when($hub === false, fn ($q) => $q->whereRaw('1 = 0'))
            ->orderBy('first_name')->get();
    }

    /**
     * What needs a look now: trips ready but not taken, trucks back with boxes not returned,
     * trucks out very long, crew without a truck, trucks on a trip without crew.
     *
     * @return list<array{tone: string, text: string}>
     */
    public static function warnings(int|false|null $hub): array
    {
        if (! static::ready() || $hub === false) {
            return [];
        }
        $out = [];
        $trips = Deliverylog::with('truck:id,plate_no')->where('is_active', true)->whereNotNull('truck_id')
            ->when(is_int($hub), fn ($q) => $q->where('logistichub_id', $hub))->get();
        foreach ($trips as $t) {
            $stage = static::stage($t);
            if ($stage === 'ready' && $t->ready_at && $t->ready_at->lt(now()->subMinutes(30))) {
                $out[] = ['kind' => 'ready', 'trip' => $t, 'tone' => 'warn', 'text' => 'Trip '.$t->trip_number.' is ready since '.$t->ready_at->format('g:i A').' · nobody took it yet.'];
            }
            if ($stage === 'back' && $t->back_at?->lt(now()->subHours(2)) && ($left = static::left($t)) > 0) {
                $out[] = ['kind' => 'back', 'trip' => $t, 'tone' => 'warn', 'text' => 'Truck '.$t->truck?->plate_no.' is back since '.$t->back_at->format('g:i A').' · '.$left.' '.str('box')->plural($left).' not returned yet (Return boxes).'];
            }
            if ($stage === 'road' && $t->taken_at?->lt(now()->subHours(14))) {
                $out[] = ['kind' => 'road', 'trip' => $t, 'tone' => 'warn', 'text' => 'Truck '.$t->truck?->plate_no.' is on trip '.$t->trip_number.' since '.$t->taken_at->format('M j g:i A').'. Still out?'];
            }
            if (in_array($stage, ['ready', 'road'], true) && ! TripCrew::where('deliverylog_id', $t->id)->exists()) {
                $out[] = ['kind' => 'nocrew', 'trip' => $t, 'tone' => 'bad', 'text' => 'Trip '.$t->trip_number.' has no crew.'];
            }
        }
        foreach (Truckcrew::with('member', 'truck')->whereHas('member', fn ($q) => $q->where('is_active', false))->get() as $c) {
            if ($hub === null || (int) $c->truck?->logistichub_id === $hub) {
                $out[] = ['kind' => 'inactive', 'truck_id' => $c->truck_id, 'user_id' => $c->crew, 'tone' => 'warn', 'text' => ($c->member?->full_name ?? 'Someone').' is inactive but still on the team of '.($c->truck?->plate_no ?? 'a truck').'.'];
            }
        }
        // On the team of an active truck (a truck made inactive does not count).
        $onTruck = Truckcrew::whereHas('truck', fn ($q) => $q->where('is_active', true))->pluck('crew')->map(fn ($i) => (int) $i)->all();
        foreach (static::crewPeople($hub)->reject(fn ($u) => in_array((int) $u->id, $onTruck, true)) as $u) {
            $out[] = ['kind' => 'notruck', 'tone' => 'info', 'text' => $u->full_name.' has no truck.'];
        }

        return $out;
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Trips/GoingTo.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/GoingTo.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 91 (board 126): changing where a trip goes (Direct ↔ partner hub) still moves all its boxes,
 * but the office confirms first (from → to, how many boxes, why) and it is written down: on the trip
 * and in every box's history.
 */
class GoingTo
{
    public static function ready(): bool
    {
        return Schema::hasTable('trip_changes');
    }

    /** "Main hub · Direct" or "Tarlac hub". */
    public static function label(Deliverylog $trip, ?int $hubId): string
    {
        $name = $hubId ? (string) Logistichub::whereKey($hubId)->value('hub_name') : '—';

        return (int) $hubId === (int) $trip->logistichub_id ? $name.' · Direct' : $name;
    }

    /** ['boxes' => 94, 'delivered' => 12] */
    public static function counts(Deliverylog $trip): array
    {
        $q = Tripinvoice::where('deliverylog_id', $trip->id);

        return ['boxes' => (clone $q)->count(), 'delivered' => (clone $q)->where('is_delivered', true)->count()];
    }

    /** Write it down, after the save moved the boxes. */
    public static function record(Deliverylog $trip, ?int $fromHub, ?int $toHub, string $why, ?User $by): void
    {
        $from = static::label($trip, $fromHub);
        $to = static::label($trip, $toHub);
        if ((int) $toHub === (int) $trip->logistichub_id && ($r = \App\Support\Warehouses\Routes::ofTrip($trip->fresh()))) {
            $to .= ' · route '.$r->name; // Part 91b
        }
        $ids = Tripinvoice::where('deliverylog_id', $trip->id)->pluck('invoice_id')->filter()->unique()->values();
        if (static::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'going_to', 'from' => mb_substr($from, 0, 120), 'to' => mb_substr($to, 0, 120),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => $ids->count(), 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
        if ($ids->isNotEmpty()) {
            BoxEvents::many($ids, 'office', 'Moved to '.$to.' (Trip '.$trip->trip_number.')', [
                'user' => $by, 'result' => 'info', 'ref_type' => 'trip', 'ref_id' => $trip->id,
                'detail' => 'was '.$from.' · '.trim($why),
            ]);
        }
    }

    /** The changes of a trip, newest first: "Dec 14, 8:55 AM · Jay · 94 boxes moved · why". */
    public static function history(Deliverylog $trip): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $rows = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->orderByDesc('id')->limit(20)->get();
        $users = User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');

        return $rows->map(fn ($r) => [
            // Part 93: the office marked the trip as left (driver did not tap "I take the trip")
            'title' => $r->field === 'left' ? 'Marked as left at '.$r->to.' (driver did not tap “I take the trip”)' : 'Going To changed: '.$r->from.' → '.$r->to,
            'meta' => collect([
                \Illuminate\Support\Carbon::parse($r->created_at)->format('M j, g:i A'),
                isset($users[$r->user_id]) ? People::name($users[$r->user_id]) : null,
                $r->boxes.' '.str('box')->plural($r->boxes).($r->field === 'left' ? ' on the truck' : ' moved'),
                '“'.$r->why.'”',
            ])->filter()->join(' · '),
        ]);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Trips/NotTaken.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/NotTaken.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Trips;

use App\Filament\Company\Resources\Deliverylogs\DeliverylogResource as CompanyTrips;
use App\Filament\Resources\Deliverylogs\DeliverylogResource as AdminTrips;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource as WarehouseTrips;
use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\People\People;
use App\Support\TripFlow;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 93 (board 129): a trip is Ready (locked, loaded) but the driver has not tapped "I take the trip".
 * Admin, Warehouse and Partner hub get a popup for their own trips after the set time, and can
 * call the driver, open the trip, or mark it as left (with a reason, written in the trip history).
 */
class NotTaken
{
    public const KEY = 'trips.not_taken';

    public const PANELS = ['admin' => 'Admin', 'warehouse' => 'Warehouse', 'company' => 'Partner hub'];

    public const DEFAULTS = ['mode' => 'after', 'wait' => 30, 'at' => '09:00', 'every' => 60, 'panels' => ['admin', 'warehouse', 'company']];

    /** Snooze for "Remind me in 30 min". */
    public const REMIND = 30;

    /** @return array{mode: string, wait: int, at: string, every: int, panels: list<string>} */
    public static function settings(): array
    {
        $v = json_decode((string) AppSetting::get(self::KEY, ''), true);

        return static::clean(array_merge(self::DEFAULTS, is_array($v) ? $v : []));
    }

    public static function save(array $s): void
    {
        AppSetting::put(self::KEY, json_encode(static::clean(array_merge(self::DEFAULTS, $s))));
    }

    protected static function clean(array $s): array
    {
        return [
            'mode' => $s['mode'] === 'day' ? 'day' : 'after',
            'wait' => max(5, min(600, (int) $s['wait'])),
            'at' => preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', (string) $s['at']) ? (string) $s['at'] : '09:00',
            'every' => max(10, min(480, (int) $s['every'])),
            'panels' => array_values(array_intersect(array_keys(self::PANELS), (array) $s['panels'])),
        ];
    }

    /** The popup is on for this panel (admin, warehouse, company). */
    public static function on(?string $panel): bool
    {
        return TripFlow::ready() && in_array($panel, static::settings()['panels'], true);
    }

    /** When loading was done: the later of "locked" and the last box loaded. */
    public static function loadedAt(Deliverylog $trip): ?Carbon
    {
        $last = Schema::hasColumn('tripinvoices', 'loaded_at') ? Tripinvoice::where('deliverylog_id', $trip->id)->max('loaded_at') : null;

        return collect([$trip->ready_at, $last ? Carbon::parse($last) : null])->filter()->max();
    }

    /** From when the popup shows for this trip. */
    public static function dueAt(Deliverylog $trip, ?array $s = null, ?Carbon $loaded = null): ?Carbon
    {
        $s ??= static::settings();
        $loaded ??= static::loadedAt($trip);
        if ($s['mode'] === 'day' && $trip->departure_date) {
            return Carbon::parse($trip->departure_date->toDateString().' '.$s['at']);
        }

        return $loaded?->copy()->addMinutes($s['wait']);
    }

    /**
     * The hub's trips ready but not taken past the set time.
     *
     * @return Collection<int, array<string, mixed>>
     */
    public static function trips(?int $hub, ?Carbon $now = null): Collection
    {
        if (! $hub || ! TripFlow::ready()) {
            return collect();
        }
        $now ??= now();
        $s = static::settings();
        $q = Deliverylog::with('truck:id,plate_no')->where('logistichub_id', $hub)
            ->where('is_active', true)->where('is_lock', true)->whereNull('taken_at')->whereNull('back_at');
        if (TripFlow::queueReady()) {
            $q->whereNull('waits_for');
        }
        ScanTrips::limit($q, 'trips'); // Part 92: old trips stay hidden

        return $q->orderBy('ready_at')->limit(20)->get()->map(function (Deliverylog $t) use ($s, $now) {
            $loaded = static::loadedAt($t);
            $due = static::dueAt($t, $s, $loaded);
            if (! $due || $due->gt($now)) {
                return null;
            }
            $boxes = Tripinvoice::where('deliverylog_id', $t->id);
            $driver = static::driver($t);
            $since = $loaded && $loaded->gt($due) ? $loaded : ($s['mode'] === 'day' ? $due : ($loaded ?? $due));

            return [
                'id' => $t->id,
                'trip' => $t->trip_number,
                'to' => static::goingTo($t),
                'truck' => $t->truck?->plate_no,
                'driver' => $driver ? People::name($driver) : null,
                'phone' => $driver?->mobile_number ?: null,
                'loaded' => (clone $boxes)->where('is_loaded', true)->count().'/'.(clone $boxes)->count(),
                'for' => static::duration($since, $now),
                'since' => $since,
            ];
        })->filter()->values();
    }

    /** Who drives: the crew member who is a driver, else the leadman, else the first. */
    public static function driver(Deliverylog $trip): ?User
    {
        $crew = TripFlow::crew($trip);
        $role = fn ($c) => Str::lower((string) ($c->role ?? $c->user?->workposition?->position_description));

        return ($crew->first(fn ($c) => str_contains($role($c), 'driver'))
            ?? $crew->first(fn ($c) => TripFlow::isLead($c))
            ?? $crew->first())?->user;
    }

    public static function goingTo(Deliverylog $trip): string
    {
        if ((int) $trip->assigned_to && (int) $trip->assigned_to !== (int) $trip->logistichub_id) {
            return (string) Logistichub::whereKey($trip->assigned_to)->value('hub_name');
        }
        $route = rescue(fn () => \App\Support\Warehouses\Routes::ofTrip($trip), null, false);

        return $route ? 'Direct · '.$route->name : 'Direct';
    }

    /** "45 min", "1 h 10 min". */
    public static function duration(Carbon $from, Carbon $to): string
    {
        $m = (int) max(0, floor($from->diffInMinutes($to, true)));

        return $m < 60 ? $m.' min' : intdiv($m, 60).' h'.($m % 60 ? ' '.($m % 60).' min' : '');
    }

    // ------------------------------------------------------------------ snooze (per user)

    /** Hidden for this user: until the time is up, or a new trip comes in. */
    public static function snoozed(?int $userId, array $ids): bool
    {
        $v = $userId ? Cache::get('ntk.snooze.'.$userId) : null;
        if (! is_array($v) || ($v['until'] ?? 0) < now()->getTimestamp()) {
            return false;
        }

        return array_diff($ids, $v['ids'] ?? []) === [];
    }

    public static function snooze(?int $userId, int $minutes, array $ids): void
    {
        if ($userId) {
            Cache::put('ntk.snooze.'.$userId, ['until' => now()->addMinutes($minutes)->getTimestamp(), 'ids' => array_values($ids)], now()->addMinutes($minutes + 5));
        }
    }

    // ------------------------------------------------------------------ mark as left

    /**
     * The driver could not tap "I take the trip" (no signal, forgot): the office marks it as left.
     * Same as taking the trip (On the road, "Out for delivery" to the consolidators), at the time given.
     */
    public static function markLeft(Deliverylog $trip, Carbon $at, string $why, ?User $by): void
    {
        TripFlow::take($trip, $by, $at);
        $trip->refresh();
        if (GoingTo::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'left', 'from' => null, 'to' => $at->format('M j, g:i A'),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => (int) $trip->taken_boxes, 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
    }

    /** The trip page in this panel. */
    public static function tripUrl(string $panel, int $id): ?string
    {
        $resource = ['admin' => AdminTrips::class, 'warehouse' => WarehouseTrips::class, 'company' => CompanyTrips::class][$panel] ?? null;

        return $resource ? rescue(fn () => $resource::getUrl('edit', ['record' => $id], panel: $panel), null, false) : null;
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- resources/views/filament/pages/driver-app-settings.blade.php
mkdir -p 'resources/views/filament/pages'
cat > 'resources/views/filament/pages/driver-app-settings.blade.php' <<'DISPATCH_FILE_END_6'
{{-- Part 87 (board 123 · O4) --}}
<x-filament-panels::page>
@if ($pins)
<div class="ds-cot" style="max-width: 42rem">
    <b class="text-[18px]">Driver sign-in</b>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="signIn" value="password" class="mt-1">
        <span><b>Email + password, PIN if the driver sets one</b><br><small class="text-slate-500">The Driver app shows “Use email and password”. After signing in, drivers are asked once to set a PIN.</small></span>
    </label>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="signIn" value="pin_only" class="mt-1">
        <span><b>PIN only</b><br><small class="text-slate-500">Email + password is hidden in the Driver app. A driver who forgets the PIN gets a one-time code from the office (Crew › the driver › Reset PIN).</small></span>
    </label>
    <div class="rounded-xl bg-[#fff4c6] p-3 text-[13.5px] leading-relaxed text-[#7a5a00]">
        <b>{{ $with }} of {{ $all }} drivers have a PIN.</b>
        @if ($without->isNotEmpty())
            {{ $without->count() }} without:
            {{ $without->take(12)->map(fn ($u) => \App\Support\People\People::name($u))->join(', ') }}{{ $without->count() > 12 ? ', …' : '' }}.
            <br><small>PIN only turns on when every driver has a PIN.</small>
        @endif
    </div>
    <small class="text-slate-500">Office, Admin and Warehouse always sign in with email + password. Drivers stay signed in on their phone for 30 days.</small>
    <button type="button" wire:click="save" class="ds-cot__btn is-dark">Save</button>
</div>
@endif

{{-- Part 93 (board 129) --}}
<div class="ds-cot" style="max-width: 42rem; margin-top: 1.25rem">
    <b class="text-[18px]">Trip not taken by the driver</b>
    <small class="text-slate-500">A popup in Admin, Warehouse and Partner hub when a trip is ready but the driver has not tapped “I take the trip”.</small>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="ntMode" value="after" class="mt-1">
        <span><b>After loading is done</b> · wait
            <input type="number" min="5" max="600" step="5" wire:model="ntWait" style="width:5rem;padding:2px 8px;border-radius:6px;border:1px solid #cbd5e1;font-size:14px;background:transparent"> min
            <br><small class="text-slate-500">For trucks that leave right after loading.</small></span>
    </label>
    <label class="flex items-start gap-3 text-[14px]">
        <input type="radio" wire:model.live="ntMode" value="day" class="mt-1">
        <span><b>On the departure day</b> · at
            <input type="time" wire:model="ntAt" style="padding:2px 8px;border-radius:6px;border:1px solid #cbd5e1;font-size:14px;background:transparent">
            <br><small class="text-slate-500">For trucks loaded the night before. A trip with no departure date uses “after loading”.</small></span>
    </label>
    <span class="text-[14px]">Show again every
        <select wire:model="ntEvery" style="padding:2px 8px;border-radius:6px;border:1px solid #cbd5e1;font-size:14px;background:transparent">
            @foreach ([30 => '30 min', 60 => '1 hour', 120 => '2 hours', 240 => '4 hours'] as $v => $l)
                <option value="{{ $v }}">{{ $l }}</option>
            @endforeach
        </select>
    </span>
    <span style="display:flex;flex-wrap:wrap;align-items:center;gap:1rem;font-size:14px">Popup for:
        @foreach (\App\Support\Trips\NotTaken::PANELS as $k => $l)
            <label style="display:flex;align-items:center;gap:.35rem"><input type="checkbox" wire:model="ntPanels" value="{{ $k }}"> {{ $l }}</label>
        @endforeach
    </span>
    <small class="text-slate-500">Each person sees their own hub’s trips. “Remind me in 30 min” hides it for that person only.</small>
    <button type="button" wire:click="saveNotTaken" class="ds-cot__btn is-dark">Save</button>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/livewire/trip-not-taken.blade.php
mkdir -p 'resources/views/livewire'
cat > 'resources/views/livewire/trip-not-taken.blade.php' <<'DISPATCH_FILE_END_7'
{{-- Part 93 (board 129): trips ready but not taken by the driver --}}
<div wire:poll.120s>
@if ($show)
<style>
    .ds-ntk { position: fixed; inset: 0; z-index: 60; display: flex; align-items: center; justify-content: center; padding: 1rem; background: rgb(14 36 51 / 0.45); }
    .ds-ntk__box { width: 100%; max-width: 56rem; max-height: calc(100vh - 2rem); overflow: auto; display: flex; flex-direction: column; gap: 0.85rem; padding: 1.35rem; border-radius: 1rem; background: #fff; color: #0e2433; box-shadow: 0 30px 60px rgb(0 0 0 / 0.3); }
    .ds-ntk__head { display: flex; justify-content: space-between; align-items: center; gap: 1rem; }
    .ds-ntk__head b { font-size: 1.3rem; }
    .ds-ntk__x { font-size: 1.25rem; color: #5b6b78; padding: 0.25rem 0.5rem; border-radius: 0.5rem; }
    .ds-ntk__x:hover { background: #eef1f4; }
    .ds-ntk__note { color: #5b6b78; font-size: 0.9rem; }
    .ds-ntk__row { display: grid; grid-template-columns: 1fr auto; gap: 0.6rem; align-items: center; padding: 0.75rem 0.9rem; border-radius: 0.75rem; background: #fff8e1; box-shadow: inset 0 0 0 1px #f3dc8a; }
    .ds-ntk__row b { font-size: 1rem; }
    .ds-ntk__row small { color: #5b6b78; }
    .ds-ntk__row small strong { color: #0e2433; }
    .ds-ntk__late { color: #c0392b !important; font-weight: 700; }
    .ds-ntk__btns { display: flex; flex-wrap: wrap; gap: 0.4rem; }
    .ds-ntk__btn { display: inline-block; padding: 0.55rem 0.8rem; border-radius: 0.6rem; background: #fff; color: #0e2433; font-weight: 800; font-size: 0.85rem; box-shadow: 0 0 0 1px #dde3e8; white-space: nowrap; }
    .ds-ntk__btn:hover { background: #f5f6f8; }
    .ds-ntk__btn.is-dark { background: #0e2433; color: #fff; box-shadow: none; }
    .ds-ntk__btn.is-yellow { background: #f6be00; color: #0e2433; box-shadow: none; }
    .ds-ntk__foot { display: flex; justify-content: space-between; align-items: center; gap: 1rem; flex-wrap: wrap; }
    .ds-ntk__form { display: flex; flex-direction: column; gap: 0.6rem; }
    .ds-ntk__form label { display: flex; flex-direction: column; gap: 0.3rem; font-size: 0.85rem; font-weight: 600; color: #5b6b78; }
    .ds-ntk__form input { padding: 0.6rem 0.75rem; border-radius: 0.6rem; border: 0; box-shadow: 0 0 0 1px #dde3e8; color: #0e2433; font-size: 0.95rem; background: #fff; }
    .ds-ntk__err { color: #c0392b; font-size: 0.8rem; }
    @media (max-width: 720px) { .ds-ntk__row { grid-template-columns: 1fr; } }
</style>
<div class="ds-ntk" role="dialog" aria-modal="true" aria-labelledby="ds-ntk-title">
    <div class="ds-ntk__box">
        @if ($leavingRow)
            {{-- Mark as left: asks first --}}
            <div class="ds-ntk__head">
                <b id="ds-ntk-title">Mark Trip {{ $leavingRow['trip'] }} as left?</b>
                <button type="button" class="ds-ntk__x" wire:click="cancelLeft" aria-label="Back">✕</button>
            </div>
            <span class="ds-ntk__note">For when {{ $leavingRow['driver'] ?? 'the driver' }} can’t tap “I take the trip” (no signal, forgot). The trip goes On the road and “Out for delivery” is sent.</span>
            <form class="ds-ntk__form" wire:submit="markLeft">
                <label>Left at
                    <input type="datetime-local" wire:model="leftAt" max="{{ now()->format('Y-m-d\TH:i') }}">
                    @error('leftAt') <span class="ds-ntk__err">{{ $message }}</span> @enderror
                </label>
                <label>Why (required)
                    <input type="text" wire:model="why" maxlength="200" placeholder="Driver called: no signal at the hub">
                    @error('why') <span class="ds-ntk__err">{{ $message }}</span> @enderror
                </label>
                <span class="ds-ntk__btns">
                    <button type="submit" class="ds-ntk__btn is-yellow">✓ Mark as left</button>
                    <button type="button" class="ds-ntk__btn" wire:click="cancelLeft">Cancel</button>
                </span>
                <small class="ds-ntk__note">Written in the trip history: “Marked as left by {{ auth()->user()?->first_name ?? 'you' }} · time · why”.</small>
            </form>
        @else
            <div class="ds-ntk__head">
                <b id="ds-ntk-title">⚠ {{ $rows->count() }} {{ $rows->count() === 1 ? 'trip is' : 'trips are' }} ready but not taken by the driver</b>
                <button type="button" class="ds-ntk__x" wire:click="closePopup" aria-label="Close">✕</button>
            </div>
            <span class="ds-ntk__note">Until the driver taps “I take the trip”, the consolidators don’t get “Out for delivery”.</span>
            @foreach ($rows as $r)
                <div class="ds-ntk__row" wire:key="ntk-{{ $r['id'] }}">
                    <span>
                        <b>Trip {{ $r['trip'] }}</b> · {{ $r['to'] }}<br>
                        <small>
                            {{ $r['truck'] ?? 'No truck' }} ·
                            Driver <strong>{{ $r['driver'] ?? '—' }}</strong> ·
                            loaded {{ $r['loaded'] }} ·
                            <span class="ds-ntk__late">not taken for {{ $r['for'] }}</span>
                        </small>
                    </span>
                    <span class="ds-ntk__btns">
                        @if ($r['phone'])
                            <a class="ds-ntk__btn" href="tel:{{ preg_replace('/[^\d+]/', '', $r['phone']) }}">📞 Call {{ \Illuminate\Support\Str::before((string) $r['driver'], ' ') }}</a>
                        @endif
                        @if (\App\Support\Trips\NotTaken::tripUrl($panel, $r['id']))
                            <button type="button" class="ds-ntk__btn" wire:click="openTrip({{ $r['id'] }})">Open the trip</button>
                        @endif
                        <button type="button" class="ds-ntk__btn is-dark" wire:click="startLeft({{ $r['id'] }})">Mark as left</button>
                    </span>
                </div>
            @endforeach
            <div class="ds-ntk__foot">
                <small class="ds-ntk__note">Shows again every {{ $every >= 60 && $every % 60 === 0 ? ($every / 60).' '.str('hour')->plural($every / 60) : $every.' min' }} until taken. Gone when the driver takes the trip or the office marks it as left.</small>
                <button type="button" class="ds-ntk__btn" wire:click="remind">Remind me in {{ \App\Support\Trips\NotTaken::REMIND }} min</button>
            </div>
        @endif
    </div>
</div>
@endif
</div>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- tests/Feature/NotTakenPart93Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/NotTakenPart93Test.php' <<'DISPATCH_FILE_END_8'
<?php

use App\Livewire\TripNotTaken;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\TripFlow;
use App\Support\Trips\GoingTo;
use App\Support\Trips\NotTaken;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 93 (board 129): popup for trips ready but not taken by the driver. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->hub = (int) $this->admin->logistichub_id;

    // only one trip in play: ready (locked, loaded) 45 min ago, not taken
    Deliverylog::query()->update(['is_lock' => false]);
    $this->trip = Deliverylog::firstOrFail();
    $this->trip->forceFill([
        'logistichub_id' => $this->hub, 'is_active' => true, 'is_lock' => true, 'ready_at' => now()->subMinutes(45),
        'taken_at' => null, 'back_at' => null, 'departure_date' => now()->toDateString(),
    ] + (TripFlow::queueReady() ? ['waits_for' => null] : []))->saveQuietly();
    if (Schema::hasColumn('tripinvoices', 'loaded_at')) {
        Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['loaded_at' => now()->subMinutes(45)]);
    }
});

it('lists a ready trip after the wait, not before', function () {
    expect(NotTaken::trips($this->hub)->pluck('id')->all())->toBe([$this->trip->id]);
    expect(NotTaken::trips($this->hub)->first()['for'])->toBe('45 min');

    NotTaken::save(['wait' => 60]);
    expect(NotTaken::trips($this->hub))->toBeEmpty();
});

it('uses the departure day and time when chosen', function () {
    NotTaken::save(['mode' => 'day', 'at' => '09:00']);
    $this->trip->forceFill(['departure_date' => now()->subDay()->toDateString()])->saveQuietly();
    expect(NotTaken::trips($this->hub))->toHaveCount(1);

    $this->trip->forceFill(['departure_date' => now()->addDay()->toDateString()])->saveQuietly();
    expect(NotTaken::trips($this->hub))->toBeEmpty();
});

it('is off for a panel that is not chosen, and shows only the hub’s own trips', function () {
    NotTaken::save(['panels' => ['admin']]);
    expect(NotTaken::on('admin'))->toBeTrue()->and(NotTaken::on('company'))->toBeFalse();
    expect(NotTaken::trips($this->hub + 9999))->toBeEmpty();
});

it('remind me hides it for that person, and a new trip shows it again', function () {
    $ids = NotTaken::trips($this->hub)->pluck('id')->all();
    NotTaken::snooze($this->admin->id, 30, $ids);
    expect(NotTaken::snoozed($this->admin->id, $ids))->toBeTrue()
        ->and(NotTaken::snoozed($this->admin->id + 1, $ids))->toBeFalse()
        ->and(NotTaken::snoozed($this->admin->id, [...$ids, 999999]))->toBeFalse();

    Livewire::test(TripNotTaken::class, ['panel' => 'admin'])->assertDontSee('ready but not taken');
});

it('shows the popup and marks the trip as left with a reason', function () {
    $page = Livewire::test(TripNotTaken::class, ['panel' => 'admin'])
        ->assertSee('1 trip is ready but not taken by the driver')
        ->assertSee('Trip '.$this->trip->trip_number)
        ->assertSee('Mark as left');

    $page->call('startLeft', $this->trip->id)->assertSee('Mark Trip '.$this->trip->trip_number.' as left?')
        ->set('why', '')->call('markLeft')->assertHasErrors('why');
    expect($this->trip->fresh()->taken_at)->toBeNull();

    $page->set('leftAt', now()->addHour()->format('Y-m-d\TH:i'))->set('why', 'No signal')->call('markLeft')->assertHasErrors('leftAt');

    $at = now()->subMinutes(10)->startOfMinute();
    $page->set('leftAt', $at->format('Y-m-d\TH:i'))->set('why', 'Driver called: no signal at the hub')->call('markLeft')
        ->assertHasNoErrors()->assertDontSee('ready but not taken');

    $trip = $this->trip->fresh();
    expect($trip->taken_at->format('Y-m-d H:i'))->toBe($at->format('Y-m-d H:i'))
        ->and(TripFlow::stage($trip))->toBe('road')
        ->and((int) $trip->taken_by)->toBe($this->admin->id);

    $row = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->where('field', 'left')->sole();
    expect($row->why)->toBe('Driver called: no signal at the hub');
    expect(GoingTo::history($trip)->first()['title'])->toContain('Marked as left at');
    expect(NotTaken::trips($this->hub))->toBeEmpty();
});
DISPATCH_FILE_END_8

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="NotTakenPart93|GoingToPart91|TripFlow" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
