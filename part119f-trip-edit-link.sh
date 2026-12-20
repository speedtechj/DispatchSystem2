#!/usr/bin/env bash
#
# Dispatch System — Part 119d–f: trip number index (MariaDB), trip page edit link
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part119f-trip-edit-link.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 4 files"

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

# ---------------------------------------------------------------- database/migrations/2026_12_25_000082_connector_trip_no_part119.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_25_000082_connector_trip_no_part119.php' <<'DISPATCH_FILE_END_1'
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- database/migrations/2026_12_25_000083_connector_trip_no_mariadb_part119d.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_25_000083_connector_trip_no_mariadb_part119d.php' <<'DISPATCH_FILE_END_2'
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- tests/Feature/TripEditLinkPart119eTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TripEditLinkPart119eTest.php' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

echo "▶ Updating the database"
php artisan migrate --force

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="TripEditLinkPart119eTest|SpeedPart119Test|TripDeletePart114Test|PartnerHubsPart118Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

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
