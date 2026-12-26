#!/usr/bin/env bash
#
# Dispatch System — Part 153b: faster pages (replaces 153)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part153b-speed.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 21 files"

# ---------------------------------------------------------------- app/Filament/Shared/Trips/CrewBoardPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/CrewBoardPage.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared\Trips;

use App\Models\Deliverylog;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\TripCrew;
use App\Models\User;
use App\Support\TripFlow;
use App\Support\Tracking\Tracker;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;

/** Today's crew board: every truck with its crew, its trip and the next trip; people without a truck; warnings. */
class CrewBoardPage extends Page
{
    protected string $view = 'filament.trips.crew-board';

    protected static ?string $navigationLabel = 'Crew board';

    protected static ?string $title = "Today's crew board";

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-user-group';

    public static function canAccess(): bool
    {
        return TripFlow::ready() && Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) !== false;
    }

    public static function getNavigationBadge(): ?string
    {
        try {
            $n = count(array_filter(TripFlow::warnings(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId())), fn ($w) => $w['tone'] !== 'info'));
        } catch (\Throwable) {
            return null;
        }

        return $n ? (string) $n : null;
    }

    public static function getNavigationBadgeColor(): ?string
    {
        return 'warning';
    }

    protected function hub(): int|false|null
    {
        return Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId());
    }

    protected function truck(int $id): ?Truck
    {
        $t = Truck::find($id);

        return $t && Tracker::canSeeTruck($this->hub(), $t) ? $t : null;
    }

    public function addCrew(int $truckId, $userId): void
    {
        $truck = $this->truck($truckId);
        $user = $userId ? TripFlow::crewPeople($this->hub())->firstWhere('id', (int) $userId) : null;
        if (! $truck || ! $user) {
            return;
        }
        // One truck a day: leaving the other truck's team.
        Truckcrew::where('crew', $user->id)->where('truck_id', '!=', $truck->id)->get()->each->delete();
        if (! Truckcrew::where('truck_id', $truck->id)->where('crew', $user->id)->exists()) {
            Truckcrew::create(['truck_id' => $truck->id, 'crew' => $user->id, 'user_id' => Auth::id()]);
        }
        Notification::make()->title($user->full_name.' is on '.$truck->plate_no)->success()->send();
    }

    public function removeCrew(int $truckId, int $userId): void
    {
        if ($truck = $this->truck($truckId)) {
            Truckcrew::where('truck_id', $truck->id)->where('crew', $userId)->get()->each->delete();
        }
    }

    /** A truck without crew today: the crew of its last trip. */
    public function sameAsLastTrip(int $truckId): void
    {
        $truck = $this->truck($truckId);
        $last = $truck ? Deliverylog::where('truck_id', $truck->id)->whereIn('id', TripCrew::select('deliverylog_id'))->latest('id')->first() : null;
        if (! $last) {
            return;
        }
        foreach (TripCrew::where('deliverylog_id', $last->id)->pluck('user_id') as $uid) {
            $this->addCrew($truck->id, $uid);
        }
    }

    /**
     * Warnings grouped into a few small cards (closed until opened), so a busy day does not push the trucks down.
     *
     * @return list<array{key: string, tone: string, title: string, items: list<array>}>
     */
    protected function warningGroups(array $warnings, string $tripPage): array
    {
        $url = fn ($w) => isset($w['trip']) && class_exists($tripPage) ? $tripPage::urlFor($w['trip']) : null;
        $defs = [
            'nocrew' => ['bad', '👥', fn ($n) => $n.' '.str('trip')->plural($n).' '.($n === 1 ? 'has' : 'have').' no crew'],
            'ready' => ['warn', '⏱', fn ($n) => $n.' '.str('trip')->plural($n).' ready, nobody took '.($n === 1 ? 'it' : 'them')],
            'back' => ['warn', '↩', fn ($n) => $n.' '.str('truck')->plural($n).' back with boxes not returned'],
            'road' => ['warn', '🚚', fn ($n) => $n.' '.str('truck')->plural($n).' out more than 14 hours'],
            'inactive' => ['warn', '⛔', fn ($n) => $n.' inactive '.str('person')->plural($n).' still on a truck team'],
        ];
        $out = [];
        foreach ($defs as $kind => [$tone, $icon, $title]) {
            $items = array_values(array_filter($warnings, fn ($w) => ($w['kind'] ?? '') === $kind));
            if ($items) {
                $out[] = ['key' => $kind, 'tone' => $tone, 'icon' => $icon, 'title' => $title(count($items)), 'items' => array_map(fn ($w) => [
                    'text' => $w['text'], 'url' => $url($w), 'truck' => $w['truck_id'] ?? null, 'user' => $w['user_id'] ?? null,
                ], $items)];
            }
        }

        return $out;
    }

    protected function getViewData(): array
    {
        $hub = $this->hub();
        $people = TripFlow::crewPeople($hub);
        $teams = Truckcrew::with('member.workposition')->get()->groupBy('truck_id');
        $trucks = \App\Support\Rentals::usable(Truck::where('is_active', 1)->when(is_int($hub), fn ($q) => $q->where('logistichub_id', $hub)))->orderBy('plate_no')->get();
        $onTruck = $teams->toBase()->only($trucks->modelKeys())->flatten()->pluck('crew')->map(fn ($i) => (int) $i)->all();

        $tripPage = str_replace('CrewBoard', 'Trip', static::class);

        return [
            'tripUrl' => fn ($t) => class_exists($tripPage) ? $tripPage::urlFor($t) : null,
            'groups' => $this->warningGroups(TripFlow::warnings($hub), $tripPage),
            'rows' => $trucks->map(function (Truck $t) use ($teams, $people) {
                $trip = TripFlow::runningOn($t->id);
                $team = ($teams[$t->id] ?? collect())->filter(fn ($c) => $c->member)->values();
                // Part 153: one look per truck per page
                $lastCrew = $team->isEmpty() ? \App\Support\Speed\Memo::get('deliverylogs+trip_crews+users:lastcrew', $t->id, function () use ($t) {
                    $last = Deliverylog::where('truck_id', $t->id)->whereIn('id', TripCrew::select('deliverylog_id'))->latest('id')->first();

                    return $last ? TripCrew::with('user')->where('deliverylog_id', $last->id)->get()->map(fn ($c) => $c->user?->first_name)->filter()->join(', ') : null;
                }) : null;

                return [
                    'truck' => $t, 'team' => $team, 'trip' => $trip, 'stage' => $trip ? TripFlow::stage($trip) : null,
                    'next' => $trip ? TripFlow::nextAfter($trip) : null,
                    'tripCrew' => $trip ? TripFlow::crew($trip) : collect(),
                    'last' => $lastCrew,
                    'addable' => $people->reject(fn ($u) => $team->contains('crew', $u->id))->mapWithKeys(fn ($u) => [$u->id => $u->full_name])->all(),
                ];
            }),
            'free' => $people->reject(fn ($u) => in_array((int) $u->id, $onTruck, true))->values(),
            'truckList' => $trucks->pluck('plate_no', 'id')->all(),
        ];
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Pages/Sections.php
mkdir -p 'app/Filament/Warehouse/Pages'
cat > 'app/Filament/Warehouse/Pages/Sections.php' <<'DISPATCH_FILE_END_1'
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
        $sections = $list->map(fn ($s) => [
            's' => $s,
            'boxes' => (int) ($boxes[$s->id] ?? 0),
            'counted' => $last[$s->id] ?? null,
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

        return [
            'sections' => $sections,
            'labelScan' => SectionList::labelScan($wh),
            'labelsUrl' => $wh && $sections->isNotEmpty() ? route('sections.labels', ['warehouse' => $wh]) : null,
            'hits' => $hits, 'hit' => $hits[0] ?? null, 'code' => $code,
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Providers/AppServiceProvider.php
mkdir -p 'app/Providers'
cat > 'app/Providers/AppServiceProvider.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Providers;

use App\Models\Consolidator;
use App\Support\Navigation\DispatchNavigationManager;
use App\Support\Photos\PhotoShrinker;
use App\Support\SchemaMemo;
use Filament\Actions\DeleteAction;
use Filament\Forms\Components\FileUpload;
use Filament\Navigation\NavigationManager;
use Filament\Notifications\Notification;
use Filament\Schemas\Components\Section;
use Filament\Support\Assets\Css;
use Filament\Support\Assets\Js;
use Filament\Support\Facades\FilamentAsset;
use Filament\Tables\Table;
use Illuminate\Console\Events\CommandFinished;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Events\MigrationEnded;
use Illuminate\Database\Events\MigrationsEnded;
use Illuminate\Database\Events\SchemaLoaded;
use Illuminate\Database\QueryException;
use Illuminate\Database\Schema\Builder;
use Illuminate\Support\Facades\Event;
use Illuminate\Support\Facades\Queue;
use Illuminate\Support\ServiceProvider;

class AppServiceProvider extends ServiceProvider
{
    public function register(): void
    {
        // Speed: Schema::hasTable / hasColumn answers are remembered (App\Support\SchemaMemo); forgotten when migrations run.
        $this->app->extend('db.schema', fn ($schema) => $schema instanceof Builder ? new SchemaMemo($schema) : $schema);

        // Part 49: the whole system off (Developer panel): every panel checks it, on Livewire calls too.
        \Filament\Panel::configureUsing(fn (\Filament\Panel $panel) => $panel->authMiddleware([\App\Http\Middleware\SystemOffGate::class, \App\Http\Middleware\ChatSeen::class], isPersistent: true));
    }

    public function boot(): void
    {
        \App\Support\Speed\Memo::watch(); // Part 153: page-load memo forgets a table's lookups when it changes
        // Part 54a: a developer may open every page the Setup guide points to (like the super admin), without a role
        \Illuminate\Support\Facades\Gate::before(fn ($user) => \App\Support\Dev\Dev::is($user) ? true : null);

        // Part 115 (board 147): Activity, an audit log (it only writes down what happens)
        \App\Support\Activity\Activity::boot();

        // Part 74 (board 111): Dev panel › Email (Gmail or another mail server), put in when mail is first used
        $this->app->afterResolving('mail.manager', fn () => \App\Support\Mail\MailSettings::apply());
        // Part 75 (board 112): count every email that leaves (Dev panel › Email › Usage)
        \Illuminate\Support\Facades\Event::listen(\Illuminate\Mail\Events\MessageSent::class, [\App\Support\Mail\EmailUsage::class, 'sent']);
        // Part 79: no email leaves as "Laravel": the sender name comes from Company info when the .env still has the default
        \Illuminate\Support\Facades\Event::listen(\Illuminate\Mail\Events\MessageSending::class, function (\Illuminate\Mail\Events\MessageSending $e): void {
            try {
                $from = $e->message->getFrom();
                if ($from && \App\Support\Branding::isDefaultName($from[0]->getName())) {
                    $e->message->from(new \Symfony\Component\Mime\Address($from[0]->getAddress(), \App\Support\Branding::companyName()));
                }
            } catch (\Throwable) {
                // never stop an email over its name
            }
        });

        // Part 60: Box history from the office and the Delivery app (scan stations write their own)
        \App\Support\Boxes\BoxEventHooks::register();

        // Part 81 (board 118): a transfer trip closes by itself once every box is unloaded
        \App\Support\Trips\StaleTrips::register();

        // Part 62: the voice after a scan, on every panel (settings on the Voice page, mute per phone)
        \Filament\Support\Facades\FilamentView::registerRenderHook(\Filament\View\PanelsRenderHook::BODY_END, fn () => view('filament.voice.engine'));
        \Filament\Support\Facades\FilamentView::registerRenderHook(\Filament\View\PanelsRenderHook::BODY_END, fn () => view('filament.tables.search-enter')); // Part 131

        // Part 51: Live (Reverb) channels, only when the package is installed
        if (\App\Support\Live\Live::installed()) {
            \App\Support\Live\Live::useLocal();
            \Illuminate\Support\Facades\Broadcast::routes(['middleware' => ['web', 'auth']]);
            require base_path('routes/channels.php');
        }

        // Side menus: groups in the order of the work, clear names, numbers on what waits (App\Support\Navigation\Menu).
        $this->app->scoped(NavigationManager::class, fn () => new DispatchNavigationManager);

        // Forms are built with Filament schemas, which only pass the fields they render.
        Model::unguard();

        // Photos on this server or in a bucket (Settings → Photo storage): the public and box disks.
        \Illuminate\Support\Facades\Storage::extend('routed', function ($app, array $config) {
            $adapter = new \App\Support\Photos\Storage\RoutedAdapter($config['name'], $config);

            return new \Illuminate\Filesystem\FilesystemAdapter(new \League\Flysystem\Filesystem($adapter, $config), $adapter, $config);
        });
        // Local only: buckets as folders, to try the page without R2 (PHOTOS_FAKE_BUCKETS=1 in .env).
        if ($this->app->environment('local') && env('PHOTOS_FAKE_BUCKETS')) {
            \App\Support\Photos\Storage\PhotoStore::$fake = true;
        }
        // The page shows if a queue worker runs (Supervisor or Plesk): it is seen here.
        Event::listen(\Illuminate\Queue\Events\Looping::class, function () {
            static $last = 0;
            if (time() - $last > 60) {
                $last = time();
                \Illuminate\Support\Facades\Cache::put('photos.queue.seen', $last, 3600);
            }
        });

        Section::configureUsing(fn (Section $section) => $section->columnSpanFull());

        // Photos are made smaller on the phone before upload (longest side 1600 px), like the
        // Scan app and the Driver app. A 3 MB phone photo becomes a few hundred KB.
        // Non-photo files are not touched; small pictures (logos) are never made bigger.
        FileUpload::configureUsing(fn (FileUpload $upload) => $upload
            ->automaticallyResizeImagesMode('contain')
            ->automaticallyResizeImagesToWidth((string) PhotoShrinker::MAX_SIDE)
            ->automaticallyResizeImagesToHeight((string) PhotoShrinker::MAX_SIDE)
            ->imageResizeUpscale(false));

        // Consistent, roomier tables in every panel.
        Table::configureUsing(fn (Table $table) => $table
            ->paginationPageOptions([10, 25, 50, 100])
            ->defaultPaginationPageOption(25)
            ->striped());

        // Deleting something that is still in use (e.g. a truck that has trips) used to end in a
        // database error page. Show a clear message instead.
        DeleteAction::configureUsing(fn (DeleteAction $action) => $action->using(
            function (Model $record, DeleteAction $action): bool {
                try {
                    return (bool) $record->delete();
                } catch (QueryException $exception) {
                    if (! in_array($exception->getCode(), ['23000', '23503'], true)) {
                        throw $exception;
                    }

                    Notification::make()
                        ->title('Cannot delete this record')
                        ->body('It is still used by other records (for example trips or invoices). Remove those first.')
                        ->danger()
                        ->persistent()
                        ->send();

                    $action->halt();

                    return false;
                }
            },
        ));

        // Queue workers live for hours; start every job with fresh lookups.
        Queue::looping(function () {
            Consolidator::flushNameCache();
            SchemaMemo::reset();
        });

        // Tables changed: forget the remembered Schema answers.
        Event::listen([MigrationsEnded::class, MigrationEnded::class, SchemaLoaded::class], fn () => SchemaMemo::flush());
        Event::listen(CommandFinished::class, function ($e) {
            if (in_array($e->command, ['optimize:clear', 'cache:clear', 'migrate', 'migrate:fresh', 'migrate:rollback', 'migrate:refresh', 'migrate:reset', 'db:wipe'], true)) {
                SchemaMemo::flush();
            }
        });

        FilamentAsset::register([
            Js::make('barcode-scanner', resource_path('js/barcode-scanner.js')),
            Js::make('driver-offline', resource_path('js/driver-offline.js')),
            // Check photos: full screen with zoom, and Use photo / Retake right after a photo (board 68).
            Js::make('photo-viewer', resource_path('js/photo-viewer.js')),
            // Part 72: the big photo camera (board 108): taken only when the white button is pressed.
            Js::make('photo-camera', resource_path('js/photo-camera.js')),
            // The receiver signs on the driver's phone (Part 44).
            Js::make('sign-pad', resource_path('js/sign-pad.js')),
            // Table searches wait for Enter or the scanner (Part 45).
            Js::make('search-enter', resource_path('js/search-enter.js')),
            // Maps & routes: the stops map (Leaflet 1.9.4 + OpenStreetMap), only on the pages that show it.
            // Kept in resources/vendor so the server does not need node_modules (composer runs
            // filament:upgrade, which publishes these files, before any npm step).
            Js::make('leaflet', resource_path('vendor/leaflet/leaflet.js'))->loadedOnRequest(),
            Css::make('leaflet', resource_path('vendor/leaflet/leaflet.css'))->loadedOnRequest(),
            Js::make('trip-map', resource_path('js/trip-map.js'))->loadedOnRequest(),
            Js::make('truck-map', resource_path('js/truck-map.js'))->loadedOnRequest(),
        ]);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Support/Boards/IssueBoard.php
mkdir -p 'app/Support/Boards'
cat > 'app/Support/Boards/IssueBoard.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Support\Boards;

use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Unmanifested;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Storage;

/** Box problems reported while unloading, and unmanifested boxes. Cards: this week. Charts: last 30 days. */
class IssueBoard extends Board
{
    public function __construct(protected ?int $warehouseId = null) {}

    protected function inScope(Builder $query): Builder
    {
        return $query->when($this->warehouseId, fn (Builder $q) => $q->whereHas('container', fn (Builder $c) => $c->where('warehouse_id', $this->warehouseId)));
    }

    protected function issues(): Builder
    {
        return $this->inScope(Invoiceissue::query());
    }

    public function cards(): array
    {
        $week = now()->startOfWeek();
        $lastWeek = $week->copy()->subWeek();

        $thisWeek = $this->issues()->where('created_at', '>=', $week)->count();
        $before = $this->issues()->whereBetween('created_at', [$lastWeek, $week])->count();
        $unmanifested = $this->inScope(Unmanifested::query())->where('created_at', '>=', $week)->count();
        $containers = $this->issues()->where('created_at', '>=', $week)->distinct()->count('container_id');

        $scanned = Invoice::where('verified_at', '>=', $week)
            ->when($this->warehouseId, fn (Builder $q) => $q->whereHas('container', fn (Builder $c) => $c->where('warehouse_id', $this->warehouseId)))
            ->count();

        $diff = $thisWeek - $before;

        return [
            static::card('Issues this week', $thisWeek, $diff === 0 ? 'Same as last week' : abs($diff).($diff > 0 ? ' more' : ' fewer').' than last week', 'warn'),
            static::card('Unmanifested boxes', $unmanifested, 'Scanned but not on a manifest', 'bad'),
            static::card('Containers with issues', $containers, 'This week', 'navy'),
            // Too few boxes give a misleading rate (1 issue in 1 box = 1,000 per 1,000).
            $scanned >= 100
                ? static::card('Issues per 1,000 boxes', round($thisWeek / $scanned * 1000, 1), number_format($scanned).' boxes scanned this week', 'steel')
                : static::card('Issues per 1,000 boxes', '—', 'Shows after 100 boxes are scanned this week ('.number_format($scanned).' so far)', 'steel'),
            ...($this->holdCard() ? [$this->holdCard()] : []),
        ];
    }

    /** Part 65: boxes on hold, and how many end today or are past. */
    protected function holdCard(): ?array
    {
        if (! \App\Support\Boxes\Holds::ready()) {
            return null;
        }
        $on = $this->issues()->where('hold_status', 'on')->count();
        $due = $this->issues()->where('hold_status', 'on')->whereNotNull('hold_until')->whereDate('hold_until', '<=', today())->count();

        return static::card('⏸ On hold', $on, $due ? $due.' end today or past' : 'Not on any trip', 'warn', null, $due > 0);
    }

    /** Part 65: counts for the chips above Open issues. */
    public function chipCounts(): array
    {
        if (! \App\Support\Boxes\Holds::ready()) {
            return [];
        }
        $q = fn () => $this->openIssues()->where('hold_status', 'on');

        return ['all' => $this->openCount(), 'hold' => $q()->count(), 'due' => $q()->whereNotNull('hold_until')->whereDate('hold_until', '<=', today())->count()];
    }

    public function charts(): array
    {
        $since = now()->subDays(30);

        $byType = DB::table('invoiceissues')
            ->leftJoin('boxissues', 'boxissues.id', '=', 'invoiceissues.boxissue_id')
            ->when($this->warehouseId, fn ($q) => $q->join('containers', 'containers.id', '=', 'invoiceissues.container_id')->where('containers.warehouse_id', $this->warehouseId))
            ->where('invoiceissues.created_at', '>=', $since)
            ->selectRaw("COALESCE(boxissues.issue_type, 'Other') as label, count(*) as n")
            ->groupBy('label')->orderByDesc('n')->limit(5)->get()
            ->map(fn ($r) => ['label' => $r->label, 'count' => (int) $r->n]);

        $byContainer = DB::table('invoiceissues')
            ->join('containers', 'containers.id', '=', 'invoiceissues.container_id')
            ->leftJoin('consolidators', 'consolidators.id', '=', 'containers.consolidator_id')
            ->when($this->warehouseId, fn ($q) => $q->where('containers.warehouse_id', $this->warehouseId))
            ->where('invoiceissues.created_at', '>=', $since)
            ->selectRaw("containers.container_no as no, COALESCE(consolidators.company_name, '') as by_name, count(*) as n")
            ->groupBy('containers.container_no', 'consolidators.company_name')->orderByDesc('n')->limit(5)->get()
            ->map(fn ($r) => ['label' => trim($r->no.($r->by_name ? ' · '.$r->by_name : '')), 'count' => (int) $r->n]);

        return [
            ['type' => 'bars', 'title' => 'Issues by type', 'note' => 'Last 30 days', 'rows' => $byType, 'tone' => 'warn', 'empty' => 'No problems reported in the last 30 days.'],
            ['type' => 'bars', 'title' => 'Containers with the most issues', 'note' => 'Last 30 days', 'rows' => $byContainer, 'tone' => 'bad', 'empty' => 'No problems reported in the last 30 days.'],
        ];
    }

    public function photosTitle(): string
    {
        return 'Open issues';
    }

    /** Issues whose box is not marked resolved yet (Resolved switch in the list). */
    public function openIssues(): Builder
    {
        return $this->issues()->whereDoesntHave('invdata', fn (Builder $q) => $q->where('is_resolved', true));
    }

    /** Every open issue, newest first, for the slider. Resolved ones drop out. */
    public function photos(string $chip = 'all'): Collection
    {
        $holds = \App\Support\Boxes\Holds::ready();

        return $this->openIssues()->with(['boxissue', 'container:id,container_no'])
            ->when($holds && $chip !== 'all', fn ($q) => $q->where('hold_status', 'on'))
            ->when($holds && $chip === 'due', fn ($q) => $q->whereNotNull('hold_until')->whereDate('hold_until', '<=', today()))
            // holds first, the ones ending soonest first
            ->when($holds, fn ($q) => $q->orderByRaw("CASE WHEN hold_status = 'on' THEN 0 ELSE 1 END")->orderByRaw('hold_until IS NULL')->orderBy('hold_until'))
            ->latest()->get()
            ->map(function (Invoiceissue $issue) use ($holds) {
                $pic = $issue->attachment_pic;
                $path = is_array($pic) ? (array_values($pic)[0] ?? null) : $pic;

                return [
                    'id' => $issue->id,
                    'url' => \App\Support\Photos\Storage\PhotoStore::quickExists('public', $path) ? Storage::disk('public')->url($path) : null, // Part 153: no bucket call per photo
                    'title' => $issue->invoice,
                    'label' => $issue->boxissue?->issue_type ?? 'Problem',
                    'meta' => trim(($issue->container?->container_no ?? '').' · '.$issue->created_at?->diffForHumans(['parts' => 1]), ' ·'),
                    'note' => str(strip_tags((string) $issue->remarks))->squish()->limit(90)->toString(),
                    'photoCount' => is_array($pic) ? count($pic) : ($pic ? 1 : 0),
                    // Part 65
                    'hold' => $holds && $issue->hold_status === 'on' ? [
                        'line' => \App\Support\Boxes\Holds::until($issue).' · '.(\App\Support\Boxes\Holds::WHO[$issue->boxissue?->asked_by] ?? 'Office'),
                        'due' => \App\Support\Boxes\Holds::due($issue),
                        'pickup' => str_contains(strtolower((string) $issue->boxissue?->issue_type), 'pick'),
                        'consolidator' => $issue->boxissue?->asked_by === 'consolidator',
                    ] : null,
                    'canHold' => $holds && ! $issue->hold_status,
                ];
            });
    }

    /** Mark the box of one open issue resolved. Returns the invoice number, or null if not found. */
    public function resolve(int $issueId): ?string
    {
        $issue = $this->openIssues()->with('invdata')->find($issueId);

        if (! $issue || ! $issue->invdata) {
            return null;
        }

        $issue->invdata->forceFill(['is_resolved' => true])->save();

        return $issue->invoice;
    }

    public function openCount(): int
    {
        return $this->openIssues()->count();
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/BoxSizes.php
mkdir -p 'app/Support'
cat > 'app/Support/BoxSizes.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support;

use App\Models\AppSetting;
use App\Models\Boxes\BoxSize;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Support\Ai\Ai;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Box sizes: trucks fill by space, not by count. The box types come from the manifests
 * (the invoices' box type); the normal box is 1 space and the others are set next to it.
 * Different spellings of one type ("LARGE", "Large box", "LG") are joined into one size.
 * A box with no type, or a type not set yet, counts as 1.
 */
class BoxSizes
{
    public const SETTING = 'boxes.by_space';

    /** Words that mean the same size, after cleaning. */
    protected const SAME = [
        ['xl', 'xlarge', 'extralarge', 'xlg', 'exl', 'xtralarge'],
        ['xxl', 'xxlarge', '2xl', 'extraextralarge'],
        ['l', 'lg', 'lrg', 'lge', 'large'],
        ['m', 'md', 'med', 'mdm', 'medium', 'mid'],
        ['s', 'sm', 'sml', 'small'],
        ['xs', 'xsmall', 'extrasmall'],
        ['reg', 'regular', 'std', 'standard', 'normal'],
        ['jb', 'jmb', 'jumbo'],
    ];

    protected static ?array $map = null;

    protected static ?array $names = null;

    protected static ?bool $ready = null;

    /** The app these memos belong to (a new one in each test, or after a queue worker restart). */
    protected static ?\WeakReference $app = null;

    protected static function fresh(): void
    {
        $app = app();
        if (static::$app?->get() !== $app) {
            static::$app = \WeakReference::create($app);
            static::$map = static::$names = static::$ready = null;
        }
    }

    public static function ready(): bool
    {
        static::fresh();

        return static::$ready ??= Schema::hasTable('box_sizes');
    }

    /**
     * Plan trips by space: switched on (the default) and at least one box type is set bigger
     * or smaller than the normal box. Until then trucks are counted in boxes, as before.
     */
    public static function on(): bool
    {
        return static::switchedOn() && collect(static::map())->contains(fn ($v) => abs($v - 1) > 0.01);
    }

    public static function switchedOn(): bool
    {
        return static::ready() && (string) AppSetting::get(static::SETTING, '1') === '1';
    }

    public static function forget(): void
    {
        static::$map = null;
        static::$names = null;
        static::$ready = null;
        Cache::forget('box.sizes');
        Cache::forget('box.names');
    }

    /** "X-LARGE", "Large Box", " large " → "xlarge", "large", "large". */
    public static function key(?string $type): string
    {
        $k = preg_replace('/[^a-z0-9]+/', '', Str::lower(Str::ascii((string) $type)));
        $short = preg_replace('/(boxes|box|size)$/', '', $k);

        return $short !== '' ? $short : $k;
    }

    /** cleaned spelling => space */
    public static function map(): array
    {
        static::fresh();
        if (static::$map !== null) {
            return static::$map;
        }
        if (! static::ready()) {
            return static::$map = [];
        }

        return static::$map = Cache::remember('box.sizes', 600, function () {
            $out = [];
            foreach (BoxSize::all() as $s) {
                foreach ($s->spellings ?? [] as $k) {
                    $out[$k] = $s->is_set ? (float) $s->space : 1.0;
                }
            }

            return $out;
        });
    }

    /** The truck space one box takes. 1 when planning by space is off, or the type is unknown. */
    public static function spaceOf(?string $type): float
    {
        if (! static::on()) {
            return 1.0;
        }
        $k = static::key($type);

        return $k === '' ? 1.0 : (static::map()[$k] ?? 1.0);
    }

    /** The size a box type belongs to. */
    public static function sizeOf(?string $type): ?BoxSize
    {
        $k = static::key($type);
        if ($k === '' || ! static::ready()) {
            return null;
        }

        return static::sizes()->first(fn (BoxSize $s) => in_array($k, $s->spellings ?? [], true));
    }

    /** The size name for a written box type ("LG" → "Large"); "No type" when empty. */
    public static function nameOfType(?string $type): string
    {
        $k = static::key($type);
        if ($k === '') {
            return 'No type';
        }
        static::fresh();
        static::$names ??= static::ready() ? Cache::remember('box.names', 600, function () {
            $out = [];
            foreach (BoxSize::all() as $s) {
                foreach ($s->spellings ?? [] as $sp) {
                    $out[$sp] = $s->name;
                }
            }

            return $out;
        }) : [];

        return static::$names[$k] ?? trim((string) $type);
    }

    /** @return Collection<int, BoxSize> */
    public static function sizes(): Collection
    {
        return static::ready() ? BoxSize::orderByDesc('is_base')->orderBy('is_set')->orderBy('space')->orderBy('name')->get() : collect();
    }

    public static function base(): ?BoxSize
    {
        return static::ready() ? \App\Support\Speed\Memo::get('box_sizes:base', 1, fn () => BoxSize::where('is_base', true)->first()) : null; // Part 153: asked 2,352 times on New trip
    }

    /** 1.5 → "1½", 0.5 → "½", 2 → "2". */
    public static function fmt(float $n): string
    {
        $n = round($n * 2) / 2;
        $whole = (int) floor($n);
        $half = $n - $whole > 0.01;

        return $half ? ($whole === 0 ? '½' : $whole.'½') : (string) $whole;
    }

    /** Round to the nearest half. */
    public static function half(float $n): float
    {
        return round($n * 2) / 2;
    }

    // ------------------------------------------------------------------ reading the manifests

    /**
     * How many boxes of each written box type. @return Collection<int, array{raw: string, key: string, n: int}>
     */
    public static function written(?int $days = null): Collection
    {
        $q = Invoice::query()->whereNotNull('boxtype')->where('boxtype', '!=', '');
        if ($days) {
            $q->where('created_at', '>=', now()->subDays($days));
        }

        return $q->select('boxtype', DB::raw('count(*) as n'))->groupBy('boxtype')->get()
            ->map(fn ($r) => ['raw' => trim((string) $r->boxtype), 'key' => static::key($r->boxtype), 'n' => (int) $r->n])
            ->filter(fn ($r) => $r['key'] !== '')->values();
    }

    /**
     * Add every box type on the manifests that is not here yet (as "New · not set").
     * The most common one becomes the normal box the first time.
     */
    public static function sync(): int
    {
        if (! static::ready()) {
            return 0;
        }
        $known = BoxSize::pluck('spellings')->flatten()->flip();
        $added = 0;
        $groups = static::written()->groupBy('key');
        foreach ($groups as $key => $rows) {
            if (isset($known[$key])) {
                continue;
            }
            BoxSize::create(['name' => static::nameOf($rows), 'spellings' => [$key], 'space' => 1, 'is_base' => false, 'is_set' => false]);
            $added++;
        }
        if (! BoxSize::where('is_base', true)->exists() && ($top = static::biggest())) {
            $top->update(['is_base' => true, 'is_set' => true, 'space' => 1]);
        }
        static::forget();

        return $added;
    }

    /** The name as most often written: "LARGE" and "Large" → "Large". */
    protected static function nameOf(Collection $rows): string
    {
        $raw = $rows->sortByDesc('n')->first()['raw'];

        return Str::length($raw) <= 3 ? Str::upper($raw) : Str::title(Str::lower($raw));
    }

    /** The size with the most boxes. */
    protected static function biggest(): ?BoxSize
    {
        $counts = static::counts();

        return BoxSize::all()->sortByDesc(fn (BoxSize $s) => $counts[$s->id] ?? 0)->first();
    }

    /** size id => boxes (last $days days, or all when null). */
    public static function counts(?int $days = null): array
    {
        $byKey = static::written($days)->groupBy('key')->map(fn ($g) => $g->sum('n'));
        $out = [];
        foreach (BoxSize::all() as $s) {
            $out[$s->id] = collect($s->spellings ?? [])->sum(fn ($k) => $byKey[$k] ?? 0);
        }

        return $out;
    }

    /** size id => the ways it is written on the manifests ("LARGE", "Large box", "LG"). */
    public static function spellingsShown(): array
    {
        $byKey = static::written()->groupBy('key')->map(fn ($g) => $g->sortByDesc('n')->pluck('raw')->unique()->take(4)->all());
        $out = [];
        foreach (BoxSize::all() as $s) {
            $out[$s->id] = collect($s->spellings ?? [])->flatMap(fn ($k) => $byKey[$k] ?? [])->unique()->take(6)->values()->all();
        }

        return $out;
    }

    // ------------------------------------------------------------------ changing sizes

    /** Make this the normal box (1). The others are changed so they stay the same real size. */
    public static function setBase(BoxSize $size): void
    {
        $old = (float) ($size->is_set ? $size->space : 1) ?: 1;
        DB::transaction(function () use ($size, $old) {
            foreach (BoxSize::all() as $s) {
                if ($s->id === $size->id) {
                    $s->update(['is_base' => true, 'is_set' => true, 'space' => 1]);
                } else {
                    $s->update(['is_base' => false, 'space' => max(0.5, static::half(((float) $s->space) / $old))]);
                }
            }
        });
        static::forget();
    }

    public static function setSpace(BoxSize $size, float $space): void
    {
        if ($size->is_base) {
            return;
        }
        $size->update(['space' => max(0.5, min(10, static::half($space))), 'is_set' => true]);
    }

    /** "X-LARGE" is the same as "XL": its spellings move over and it is gone. */
    public static function join(BoxSize $from, BoxSize $into): void
    {
        if ($from->id === $into->id) {
            return;
        }
        DB::transaction(function () use ($from, $into) {
            $into->update(['spellings' => array_values(array_unique([...($into->spellings ?? []), ...($from->spellings ?? [])]))]);
            if ($from->is_base) {
                $into->update(['is_base' => true, 'is_set' => true, 'space' => 1]);
            }
            $from->delete();
        });
        static::forget();
    }

    public static function keepApart(BoxSize $a, BoxSize $b): void
    {
        $a->update(['kept_apart' => array_values(array_unique([...($a->kept_apart ?? []), $b->id]))]);
        $b->update(['kept_apart' => array_values(array_unique([...($b->kept_apart ?? []), $a->id]))]);
    }

    /**
     * Box types that look like the same box. The smaller one joins the bigger one.
     *
     * @return list<array{from: BoxSize, into: BoxSize, why: string}>
     */
    public static function lookAlike(): array
    {
        $sizes = BoxSize::all();
        $counts = static::counts();
        $pairs = [];
        $seen = [];
        foreach ($sizes as $a) {
            foreach ($sizes as $b) {
                if ($a->id >= $b->id || in_array($b->id, $a->kept_apart ?? [], true)) {
                    continue;
                }
                $why = static::sameWhy($a->spellings ?? [], $b->spellings ?? []);
                if (! $why) {
                    continue;
                }
                [$from, $into] = ($counts[$a->id] ?? 0) <= ($counts[$b->id] ?? 0) ? [$a, $b] : [$b, $a];
                if ($from->is_base) {
                    [$from, $into] = [$into, $from];
                }
                if (isset($seen[$from->id])) {
                    continue;
                }
                $seen[$from->id] = true;
                $pairs[] = ['from' => $from, 'into' => $into, 'why' => $why];
            }
        }

        return $pairs;
    }

    protected static function sameWhy(array $a, array $b): ?string
    {
        $groupOf = function (string $k): ?int {
            foreach (static::SAME as $i => $group) {
                if (in_array($k, $group, true)) {
                    return $i;
                }
            }

            return null;
        };
        foreach ($a as $x) {
            foreach ($b as $y) {
                $gx = $groupOf($x);
                $gy = $groupOf($y);
                if ($gx !== null && $gx === $gy) {
                    return 'same size word';
                }
                if ($gx !== null && $gy !== null) {
                    continue; // two different size words ("large" and "xlarge")
                }
                $short = strlen($x) <= strlen($y) ? $x : $y;
                $long = $short === $x ? $y : $x;
                if (strlen($short) >= 3 && str_starts_with($long, $short)) {
                    return 'one is short for the other';
                }
                if (strlen($short) >= 5 && strlen($x) === strlen($y) && levenshtein($x, $y) <= 1) {
                    return 'spelled almost the same';
                }
            }
        }

        return null;
    }

    /**
     * With the AI helper on: pairs the simple check missed (consolidator names like "Bulilit"
     * and "Small"). Only names that exist are used.
     *
     * @return list<array{from: BoxSize, into: BoxSize, why: string}>
     */
    public static function lookAlikeAi(): array
    {
        if (! Ai::enabled('box_sizes')) {
            return [];
        }
        $sizes = BoxSize::all();
        $counts = static::counts();
        $list = $sizes->map(fn (BoxSize $s) => ['id' => $s->id, 'name' => $s->name, 'written' => $s->spellings, 'boxes' => $counts[$s->id] ?? 0])->values()->all();
        try {
            $out = Ai::json('box_sizes',
                'These are box types written on cargo manifests of a Philippine balikbayan box company. Find types that are clearly the SAME box size written differently '
                .'(abbreviations, typos, Tagalog/English, "box" added). Do not pair different sizes. Return {"same": [{"from_id": id, "into_id": id, "why": "few words"}]}; the one with fewer boxes is "from".',
                json_encode($list, JSON_UNESCAPED_UNICODE), 'fast', 600);
        } catch (\Throwable) {
            return [];
        }
        $byId = $sizes->keyBy('id');
        $pairs = [];
        foreach ((array) ($out['same'] ?? []) as $p) {
            $from = $byId[(int) ($p['from_id'] ?? 0)] ?? null;
            $into = $byId[(int) ($p['into_id'] ?? 0)] ?? null;
            if ($from && $into && $from->id !== $into->id && ! $from->is_base && ! in_array($into->id, $from->kept_apart ?? [], true)) {
                $pairs[] = ['from' => $from, 'into' => $into, 'why' => '✨ '.Str::limit((string) ($p['why'] ?? 'AI'), 60)];
            }
        }

        return $pairs;
    }

    // ------------------------------------------------------------------ trucks and trips

    /**
     * The space of boxes, and how many of each size.
     *
     * @param  iterable<Invoice|null>  $invoices
     * @return array{space: float, boxes: int, mix: array<string, int>}
     */
    public static function measure(iterable $invoices): array
    {
        $space = 0.0;
        $boxes = 0;
        $mix = [];
        foreach ($invoices as $inv) {
            $boxes++;
            $space += static::spaceOf($inv?->boxtype);
            $name = static::nameOfType($inv?->boxtype);
            $mix[$name] = ($mix[$name] ?? 0) + 1;
        }
        arsort($mix);

        return ['space' => static::half($space), 'boxes' => $boxes, 'mix' => $mix];
    }

    /** "24 Medium · 8 XL · 6 Bulilit" */
    public static function mixText(array $mix, int $max = 4): string
    {
        return collect($mix)->take($max)->map(fn ($n, $name) => $n.' '.$name)->join(' · ');
    }

    /**
     * Space on a trip: loaded so far and in all, and the truck's space.
     *
     * @return array{loaded: float, total: float, cap: ?int, reserve: int}
     */
    public static function tripSpace(Deliverylog $trip, bool $atHub = false): array
    {
        $boxes = Tripinvoice::query()->with('invdata:id,boxtype')
            ->where($atHub ? 'deliveryloghub_id' : 'deliverylog_id', $trip->id)
            ->get(['id', 'invoice_id', 'is_loaded', 'is_loaded_hub']);
        $loadedFlag = $atHub ? 'is_loaded_hub' : 'is_loaded';
        $loaded = $boxes->filter(fn ($b) => $b->{$loadedFlag})->sum(fn ($b) => static::spaceOf($b->invdata?->boxtype));

        return [
            'loaded' => static::half($loaded),
            'total' => static::half($boxes->sum(fn ($b) => static::spaceOf($b->invdata?->boxtype))),
            'cap' => $trip->truck && ($trip->truck->capacity || TruckSpace::fit($trip->truck)) ? TruckSpace::capacity($trip->truck) : null,
            'reserve' => $trip->truck && TruckSpace::ready() ? (int) ($trip->truck->reserve_pct ?? 0) : 0,
        ];
    }

    /**
     * The most each truck carried on one trip in the last 90 days.
     *
     * @return array<int, array{space: float, boxes: int}>
     */
    public static function truckPast(array $truckIds): array
    {
        if (! $truckIds) {
            return [];
        }
        $trips = Deliverylog::whereIn('truck_id', $truckIds)->where('created_at', '>=', now()->subDays(90))->pluck('truck_id', 'id');
        if ($trips->isEmpty()) {
            return [];
        }
        $rows = Tripinvoice::query()->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
            ->whereIn('tripinvoices.deliverylog_id', $trips->keys())
            ->select('tripinvoices.deliverylog_id', 'invoices.boxtype', DB::raw('count(*) as n'))
            ->groupBy('tripinvoices.deliverylog_id', 'invoices.boxtype')->get();
        $perTrip = [];
        foreach ($rows as $r) {
            $t = $r->deliverylog_id;
            $perTrip[$t]['space'] = ($perTrip[$t]['space'] ?? 0) + static::spaceOf($r->boxtype) * $r->n;
            $perTrip[$t]['boxes'] = ($perTrip[$t]['boxes'] ?? 0) + $r->n;
        }
        $out = [];
        foreach ($perTrip as $tripId => $v) {
            $truck = $trips[$tripId];
            if (! isset($out[$truck]) || $v['space'] > $out[$truck]['space']) {
                $out[$truck] = ['space' => static::half($v['space']), 'boxes' => $v['boxes']];
            }
        }

        return $out;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Fuel/Fuel.php
mkdir -p 'app/Support/Fuel'
cat > 'app/Support/Fuel/Fuel.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Fuel;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Fuel\FuelCash;
use App\Models\Fuel\FuelFill;
use App\Models\Maps\TripRoute;
use App\Models\Tracking\TruckPosition;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use App\Support\Maps\RoutePlanner;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Fuel: settings, diesel or gasoline, this week's price from the receipts, km per liter,
 * the cash estimate for a trip, and saving a fill with its checks.
 */
class Fuel
{
    public const TYPES = ['diesel' => 'Diesel', 'gasoline' => 'Gasoline'];

    public const PROVIDERS = ['petron' => 'Petron Fleet Card', 'shell' => 'Shell Fleet Card', 'caltex' => 'Caltex StarCard', 'seaoil' => 'SEAOIL PriceLOCQ', 'other' => 'Other'];

    /** Product names on receipts. Diesel words are checked first ("V-Power Diesel" is diesel). */
    protected const DIESEL = ['diesel', 'biodiesel', 'turbo d', 'diesel max', 'techron d', 'fuelsave d', 'ado', 'gasoil', 'gas oil'];

    protected const GASOLINE = ['gasoline', 'unleaded', 'premium', 'xcs', 'blaze', 'xtra', 'v-power', 'vpower', 'silver', 'platinum', 'extreme', 'super', 'regular', 'ron', 'gas 9', '91', '95', '97', '100', 'fuelsave g', 'sprint'];

    // ------------------------------------------------------------------ settings

    public static function setting(string $key, mixed $default = null): mixed
    {
        $v = AppSetting::get('fuel.'.$key, $default);

        return is_string($v) && str_starts_with($v, '{') ? (json_decode($v, true) ?? $v) : $v;
    }

    public static function put(string $key, mixed $value): void
    {
        AppSetting::put('fuel.'.$key, is_array($value) ? json_encode($value) : $value);
    }

    public static function companyTin(): string
    {
        return (string) static::setting('company_tin', '');
    }

    public static function cashMinKm(): int
    {
        return (int) static::setting('cash_min_km', 150);
    }

    public static function bufferPct(): int
    {
        return (int) static::setting('buffer_pct', 10);
    }

    public static function defaultKml(): float
    {
        return (float) static::setting('default_kml', 7);
    }

    public static function ready(): bool
    {
        return Schema::hasTable('fuel_fills');
    }

    // ------------------------------------------------------------------ diesel or gasoline

    /** "Diesel Max" → diesel, "XCS" → gasoline, unknown → null. */
    public static function typeOf(?string $product): ?string
    {
        $p = ' '.Str::lower(Str::ascii((string) $product)).' ';
        if (trim($p) === '') {
            return null;
        }
        foreach (static::DIESEL as $w) {
            if (str_contains($p, $w)) {
                return 'diesel';
            }
        }
        foreach (static::GASOLINE as $w) {
            if (preg_match('/(^|[^a-z0-9])'.preg_quote($w, '/').'([^a-z0-9]|$)/', $p)) {
                return 'gasoline';
            }
        }

        return null;
    }

    // ------------------------------------------------------------------ price

    /** The start of the price week: prices change on Tuesday. */
    public static function weekStart(?Carbon $day = null): Carbon
    {
        $day = ($day ?? now())->copy()->startOfDay();

        return $day->isTuesday() ? $day : $day->previous(Carbon::TUESDAY);
    }

    /**
     * This week's price per liter: the admin's price for this week, else the middle price of the
     * receipts since Tuesday, else last week's receipts.
     *
     * @return array{price: ?float, from: string, count: int}
     */
    public static function price(string $type, ?Carbon $day = null): array
    {
        $week = static::weekStart($day);
        $set = static::setting("price.{$type}");
        if (is_array($set) && ($set['week'] ?? null) === $week->toDateString() && ($set['price'] ?? 0) > 0) {
            return ['price' => (float) $set['price'], 'from' => 'set by the office', 'count' => 0];
        }
        foreach ([[$week, $week->copy()->addWeek()], [$week->copy()->subWeek(), $week]] as $i => [$from, $to]) {
            $prices = FuelFill::where('fuel_type', $type)->whereNotNull('price_per_liter')
                ->where('filled_at', '>=', $from)->where('filled_at', '<', $to)->pluck('price_per_liter');
            if ($prices->isNotEmpty()) {
                return ['price' => static::median($prices), 'from' => ($i ? 'last week\'s ' : '').$prices->count().' '.Str::plural('receipt', $prices->count()), 'count' => $prices->count()];
            }
        }

        return ['price' => null, 'from' => 'no receipts yet', 'count' => 0];
    }

    /** @return list<array{week: Carbon, diesel: ?float, gasoline: ?float}> */
    public static function priceWeeks(int $weeks = 6): array
    {
        $out = [];
        $start = static::weekStart();
        for ($i = 0; $i < $weeks; $i++) {
            $w = $start->copy()->subWeeks($i);
            $row = ['week' => $w];
            foreach (array_keys(static::TYPES) as $type) {
                $p = FuelFill::where('fuel_type', $type)->whereNotNull('price_per_liter')
                    ->where('filled_at', '>=', $w)->where('filled_at', '<', $w->copy()->addWeek())->pluck('price_per_liter');
                $row[$type] = $p->isNotEmpty() ? static::median($p) : null;
            }
            $out[] = $row;
        }

        return $out;
    }

    public static function median(Collection $values): float
    {
        $v = $values->map(fn ($x) => (float) $x)->sort()->values();
        $n = $v->count();

        return round($n % 2 ? $v[intdiv($n, 2)] : ($v[$n / 2 - 1] + $v[$n / 2]) / 2, 2);
    }

    // ------------------------------------------------------------------ km per liter

    /** The truck's usual km per liter (last 5 fills with an odometer), or null. */
    public static function kml(int $truckId, int $last = 5, int $skip = 0): ?float
    {
        // Part 153: the truck's fills read once per page (the Fuel page asked 4,116 times)
        $all = \App\Support\Speed\Memo::get('fuel_fills:kml', $truckId, fn () => FuelFill::where('truck_id', $truckId)->whereNotNull('km_since')->where('km_since', '>', 0)
            ->orderByDesc('filled_at')->orderByDesc('id')->get(['km_since', 'liters']));
        $fills = $all->slice($skip, $last)->values();
        $l = $fills->sum('liters');

        return $fills->isNotEmpty() && $l > 0 ? round($fills->sum('km_since') / $l, 1) : null;
    }

    // ------------------------------------------------------------------ cash for a trip

    /**
     * Cash for a trip: trip km ÷ the truck's km per liter × this week's price + buffer,
     * rounded up to ₱10. Pieces are null when not known yet.
     *
     * @return array{km: ?float, kml: float, kmlFrom: string, type: string, price: ?float, priceFrom: string, buffer: int, liters: ?float, amount: ?float, short: bool}
     */
    public static function estimate(Deliverylog $trip): array
    {
        $truck = $trip->truck;
        $km = TripRoute::where('deliverylog_id', $trip->id)->value('km');
        $kml = $truck ? static::kml($truck->id) : null;
        $type = $truck?->fuel_type ?: 'diesel';
        $p = static::price($type);
        $buffer = static::bufferPct();
        $liters = $km ? round($km / ($kml ?: static::defaultKml()), 1) : null;
        $amount = $liters && $p['price'] ? ceil(round($liters * $p['price'] * (1 + $buffer / 100) / 10, 4)) * 10 : null;

        return [
            'km' => $km ? (float) $km : null, 'kml' => $kml ?: static::defaultKml(), 'kmlFrom' => $kml ? 'from its last fills' : 'usual for trucks (no fills yet)',
            'type' => $type, 'price' => $p['price'], 'priceFrom' => $p['from'], 'buffer' => $buffer, 'liters' => $liters, 'amount' => $amount,
            'short' => $km !== null && $km < static::cashMinKm(),
        ];
    }

    public static function cashFor(?Deliverylog $trip): ?FuelCash
    {
        return $trip ? FuelCash::where('deliverylog_id', $trip->id)->first() : null;
    }

    // ------------------------------------------------------------------ the driver's truck

    /** The truck the driver is on: today's trip, or the truck they are crew of. */
    public static function truckFor(User $driver, ?Deliverylog $trip): ?Truck
    {
        if ($trip?->truck) {
            return $trip->truck;
        }
        $id = Truckcrew::where('crew', $driver->id)->latest('id')->value('truck_id');

        return $id ? Truck::find($id) : null;
    }

    // ------------------------------------------------------------------ saving a fill

    /**
     * Save a fill and work out the checks: km since the last fill, km per liter, price per
     * liter when missing, VAT sums, the company TIN, and the truck GPS at that time.
     */
    public static function save(array $data, Truck $truck, ?User $driver, ?Deliverylog $trip): FuelFill
    {
        $at = Carbon::parse($data['filled_at'] ?? now());
        $liters = round((float) $data['liters'], 2);
        $total = round((float) $data['total'], 2);
        $price = (float) ($data['price_per_liter'] ?? 0) ?: ($liters > 0 ? round($total / $liters, 2) : null);
        $odo = isset($data['odometer']) && $data['odometer'] !== '' ? (int) $data['odometer'] : null;

        $prev = $odo ? FuelFill::where('truck_id', $truck->id)->whereNotNull('odometer')->where('filled_at', '<', $at)->orderByDesc('filled_at')->first() : null;
        $kmSince = $prev && $odo > $prev->odometer && $odo - $prev->odometer < 5000 ? $odo - $prev->odometer : null;

        [$gpsOk, $gpsM, $lat, $lng] = static::gpsCheck($truck->id, $at, $data['lat'] ?? null, $data['lng'] ?? null);

        $vat = isset($data['vat']) && $data['vat'] !== '' ? round((float) $data['vat'], 2) : null;
        $vatable = isset($data['vatable']) && $data['vatable'] !== '' ? round((float) $data['vatable'], 2) : ($vat !== null ? round($total - $vat, 2) : null);

        return FuelFill::create([
            'truck_id' => $truck->id, 'deliverylog_id' => $trip?->id, 'driver_id' => $driver?->id,
            'logistichub_id' => $truck->logistichub_id ?: $trip?->logistichub_id, 'filled_at' => $at,
            'station' => $data['station'] ?? null, 'product' => $data['product'] ?? null,
            'fuel_type' => $data['fuel_type'] ?? static::typeOf($data['product'] ?? null),
            'liters' => $liters, 'price_per_liter' => $price, 'total' => $total, 'vatable' => $vatable, 'vat' => $vat,
            'station_tin' => $data['station_tin'] ?? null, 'invoice_no' => $data['invoice_no'] ?? null,
            'buyer_tin_ok' => static::buyerTinOk($data['buyer_tin'] ?? null, $total, $data['buyer_tin_ok'] ?? null),
            'paid_with' => ($data['paid_with'] ?? 'card') === 'cash' ? 'cash' : 'card', 'card_last4' => $data['card_last4'] ?? null,
            'odometer' => $odo, 'km_since' => $kmSince, 'km_per_liter' => $kmSince && $liters > 0 ? round($kmSince / $liters, 2) : null,
            'receipt_path' => $data['receipt_path'] ?? null, 'odometer_path' => $data['odometer_path'] ?? null,
            'lat' => $lat, 'lng' => $lng, 'gps_ok' => $gpsOk, 'gps_distance_m' => $gpsM,
            'ai_read' => (bool) ($data['ai_read'] ?? false), 'ai_data' => $data['ai_data'] ?? null,
        ]);
    }

    /**
     * Is the company's TIN on the receipt? Only asked from ₱1,000 (below that the buyer's
     * details are not needed). Null when not known (no company TIN set, or nothing read).
     */
    public static function buyerTinOk(?string $buyerTin, float $total, mixed $told = null): ?bool
    {
        if ($told !== null && $told !== '') {
            return (bool) $told;
        }
        $mine = preg_replace('/\D/', '', static::companyTin());
        if ($total < 1000 || strlen($mine) < 9) {
            return null;
        }
        $theirs = preg_replace('/\D/', '', (string) $buyerTin);

        return $theirs !== '' && str_starts_with($theirs, substr($mine, 0, 9));
    }

    /**
     * Was the phone where the truck was? Compares the phone's location (when the driver
     * allowed it) with the truck GPS within 15 minutes of the fill.
     *
     * @return array{0: ?bool, 1: ?int, 2: ?float, 3: ?float}
     */
    public static function gpsCheck(int $truckId, Carbon $at, mixed $lat, mixed $lng): array
    {
        $pos = TruckPosition::where('truck_id', $truckId)
            ->whereBetween('recorded_at', [$at->copy()->subMinutes(15), $at->copy()->addMinutes(15)])
            ->get()->sortBy(fn ($p) => abs($p->recorded_at->diffInSeconds($at)))->first();
        $lat = is_numeric($lat) ? (float) $lat : null;
        $lng = is_numeric($lng) ? (float) $lng : null;
        if (! $pos) {
            return [null, null, $lat, $lng];
        }
        if ($lat === null || $lng === null) {
            return [null, null, $pos->lat, $pos->lng];
        }
        $m = (int) round(RoutePlanner::km([$lat, $lng], [$pos->lat, $pos->lng]) * 1000);

        return [$m <= 1000, $m, $lat, $lng];
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Support/HubDesk.php
mkdir -p 'app/Support'
cat > 'app/Support/HubDesk.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Support;

use App\Enums\FailedDeliveryReason;
use App\Models\DeliveryAttempt;
use App\Models\Deliverylog;
use App\Models\DeliveryReversal;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Storage;

/**
 * Everything the partner hub (Company) panel shows for one hub:
 * incoming boxes by area, drivers today, needs attention, the week,
 * the hub score, the drivers leaderboard, the retry list and box tracking.
 *
 * "Our boxes" = boxes handed to this hub (tripinvoices.logistichub_id)
 * or put on one of its own trips (tripinvoices.deliveryloghub_id).
 */
class HubDesk
{
    /** Boxes per truck when a truck has no capacity set. */
    public const DEFAULT_CAPACITY = 60;

    public const WAIT_DAYS = 2;

    public function __construct(public readonly int $hubId) {}

    // ----------------------------------------------------------------- building blocks

    public function trips(): Builder
    {
        return Deliverylog::query()->where('logistichub_id', $this->hubId);
    }

    public function ours(): Builder
    {
        return Tripinvoice::query()->where(fn (Builder $q) => $q
            ->where('logistichub_id', $this->hubId)
            ->orWhereIn('deliveryloghub_id', $this->trips()->select('id')));
    }

    /** Handed to this hub on a loaded main truck, not on a hub trip yet. */
    public function waiting(): Builder
    {
        return Tripinvoice::query()
            ->where('logistichub_id', $this->hubId)
            ->where('is_loaded', true)
            ->where(fn (Builder $q) => $q->where('hub_assigned', false)->orWhereNull('hub_assigned'))
            ->where(fn (Builder $q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    protected static function notDelivered(Builder $q): Builder
    {
        return $q->where(fn (Builder $q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    protected static function deliveredSince(Builder $q, Carbon $since): Builder
    {
        return $q->where('tripinvoices.is_delivered', true)->whereRaw('COALESCE(tripinvoices.delivered_at, tripinvoices.updated_at) >= ?', [$since]);
    }

    /** Users of this hub marked as crew (drivers and helpers). */
    public function crew(): Builder
    {
        return User::query()
            ->where('logistichub_id', $this->hubId)
            ->where(fn (Builder $q) => $q->where('is_crew', true)->orWhereHas('workposition', fn (Builder $w) => $w->where('is_crew', true)));
    }

    protected function days(?string $since): int
    {
        return $since ? max(0, (int) Carbon::parse($since)->startOfDay()->diffInDays(today())) : 0;
    }

    // ----------------------------------------------------------------- incoming boxes

    /** Waiting boxes grouped by receiver city. @return Collection<int, array{key: string, city: string, barangays: string, boxes: int, oldest: int, ids: list<int>}> */
    public function areas(): Collection
    {
        return $this->waiting()->with(['box:id,receiver_city,receiver_barangay', 'deliverylog:id,eta'])->get()
            ->groupBy(fn (Tripinvoice $t) => trim((string) $t->box?->receiver_city) ?: 'No city')
            ->map(fn (Collection $rows, string $city) => [
                'key' => md5($city),
                'city' => $city,
                'barangays' => $rows->map(fn ($t) => trim((string) $t->box?->receiver_barangay))->filter()->countBy()->sortDesc()->keys()->take(3)->join(', '),
                'boxes' => $rows->count(),
                'oldest' => $rows->max(fn ($t) => $this->days($t->deliverylog?->eta)),
                'ids' => $rows->modelKeys(),
            ])
            ->sortByDesc('boxes')
            ->values();
    }

    /** Waiting boxes, the longest-waiting first. */
    public function oldestWaiting(int $limit = 50): Collection
    {
        return $this->waiting()
            ->with(['box:id,invoice,receiver_name,receiver_city,receiver_barangay,boxtype', 'deliverylog:id,eta,trip_number'])
            ->get()
            ->sortBy(fn ($t) => $t->deliverylog?->eta ?? '9999')
            ->take($limit)
            ->map(fn (Tripinvoice $t) => [
                'id' => $t->id,
                'invoice' => $t->box?->invoice ?? $t->invoice,
                'receiver' => $t->box?->receiver_name,
                'area' => collect([$t->box?->receiver_barangay, $t->box?->receiver_city])->filter()->join(', '),
                'boxtype' => $t->box?->boxtype,
                'days' => $this->days($t->deliverylog?->eta),
            ])
            ->values();
    }

    public function freeTrucks(): Collection
    {
        return Truck::query()->where('logistichub_id', $this->hubId)->where('is_active', true)
            ->where(fn (Builder $q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))
            ->orderBy('plate_no')->get(['id', 'plate_no', 'capacity']);
    }

    public function capacity(): int
    {
        $sizes = $this->freeTrucks()->pluck('capacity')->filter();

        return (int) ($sizes->isNotEmpty() ? round($sizes->avg()) : self::DEFAULT_CAPACITY);
    }

    // ----------------------------------------------------------------- dashboard

    /** Open trips of this hub with progress and crew. */
    public function driversToday(int $limit = 8): Collection
    {
        $trips = $this->trips()->where('is_active', true)->with(['truck:id,plate_no', 'truck.truckcrews'])
            ->latest('id')->limit($limit)->get();

        // truckcrews.crew is the crew member (truckcrews.user_id is who added them)
        $people = User::whereIn('id', $trips->flatMap(fn ($t) => $t->truck?->truckcrews->pluck('crew') ?? []))->get()->keyBy('id');

        return $trips->map(function (Deliverylog $trip) use ($people) {
            $rows = Tripinvoice::where('deliveryloghub_id', $trip->id)->with('box:id,receiver_city')->get();
            $total = $rows->count();
            $loaded = $rows->where('is_loaded_hub', true)->count();
            $done = $rows->where('is_delivered', true)->count();
            $crew = $trip->truck?->truckcrews->map(fn ($c) => $people[$c->crew]?->full_name ?? null)->filter()->values() ?? collect();

            return [
                'trip' => $trip,
                'driver' => $crew->first() ?? 'No crew',
                'initials' => collect(explode(' ', (string) $crew->first()))->filter()->map(fn ($p) => mb_substr($p, 0, 1))->take(2)->join('') ?: '?',
                'truck' => $trip->truck?->plate_no,
                'areas' => $rows->map(fn ($r) => $r->box?->receiver_city)->filter()->countBy()->sortDesc()->keys()->take(2)->join(', '),
                'total' => $total,
                'done' => $done,
                'status' => $total === 0 ? 'empty' : ($done === $total ? 'done' : ($loaded < $total ? 'loading' : 'road')),
            ];
        })->filter(fn ($row) => $row['total'] > 0)->values();
    }

    /** @return Collection<int, array{tag: string, tone: string, detail: string, action: string, link: string}> */
    public function attention(): Collection
    {
        $items = collect();

        $late = HubBoxes::waitingTooLong($this->hubId, self::WAIT_DAYS);
        if ($late['count']) {
            $items->push(['tag' => "{$late['count']} waiting ".self::WAIT_DAYS.'+ days', 'tone' => 'bad',
                'detail' => "Oldest {$late['oldest']}, due ".Carbon::parse($late['since'])->format('M j'), 'action' => 'Plan a trip', 'link' => 'incoming']);
        }

        $failed = DeliveryAttempt::whereIn('deliverylog_id', $this->trips()->select('id'))->whereDate('created_at', today())->get(['reason']);
        if ($failed->isNotEmpty()) {
            $items->push(['tag' => $failed->count().' not delivered today', 'tone' => 'warn',
                'detail' => $failed->countBy(fn ($a) => $a->reason->getLabel())->map(fn ($n, $l) => $n > 1 ? "{$l} ×{$n}" : $l)->join(' · '),
                'action' => 'Retry list', 'link' => 'retry']);
        }

        foreach (Truck::where('logistichub_id', $this->hubId)->whereDate('date_expired', '<=', today()->addDays(30))->orderBy('date_expired')->limit(3)->get() as $truck) {
            $expired = Carbon::parse($truck->date_expired)->lt(today());
            $items->push(['tag' => $expired ? 'Registration expired' : 'Registration due', 'tone' => $expired ? 'bad' : 'warn',
                'detail' => "Truck {$truck->plate_no} ".($expired ? 'expired ' : 'expires ').Carbon::parse($truck->date_expired)->format('M j'), 'action' => 'Open truck', 'link' => 'trucks']);
        }

        $onCrew = Truckcrew::query()->select('crew');
        foreach ($this->crew()->whereNotIn('id', $onCrew)->limit(3)->get() as $user) {
            $items->push(['tag' => 'Driver without truck', 'tone' => 'gray', 'detail' => "{$user->full_name} is not on any crew", 'action' => 'Assign', 'link' => 'crew']);
        }

        return $items;
    }

    /** Delivered per day for the last $days days, oldest first. */
    public function week(int $days = 7): Collection
    {
        $from = today()->subDays($days - 1);
        $counts = static::deliveredSince($this->ours(), $from)
            ->selectRaw('date(COALESCE(delivered_at, updated_at)) as day, count(*) as n')->groupBy('day')->pluck('n', 'day');

        return collect(range(0, $days - 1))->map(fn ($i) => ['date' => $from->copy()->addDays($i), 'boxes' => (int) ($counts[$from->copy()->addDays($i)->toDateString()] ?? 0)]);
    }

    /** Hub score for the last 30 days. */
    public function score(): array
    {
        // 30-day numbers change slowly: kept 10 minutes so the dashboard opens fast
        return cache()->store('file')->remember('hubdesk.score.'.$this->hubId.'.'.today()->toDateString(), 600, fn () => $this->workScore());
    }

    protected function workScore(): array
    {
        $since = now()->subDays(30);

        // counted in the database (no long lists of ids): delivered boxes, and those that had a failed try first
        $firstTry = function (Builder $delivered): ?int {
            $all = (clone $delivered)->count();
            if (! $all) {
                return null;
            }
            $tried = (clone $delivered)->whereExists(fn ($q) => $q->selectRaw('1')->from('delivery_attempts')->whereColumn('delivery_attempts.invoice_id', 'tripinvoices.invoice_id'))->count();

            return (int) round(($all - $tried) / $all * 100);
        };

        $mine = $firstTry(static::deliveredSince($this->ours(), $since));
        $network = $firstTry(static::deliveredSince(Tripinvoice::query(), $since));

        // grouped in the database: one row per (delivered day, due day), not one per box
        $handed = static::deliveredSince(Tripinvoice::query()->where('tripinvoices.logistichub_id', $this->hubId), $since)
            ->join('deliverylogs as dl', 'dl.id', '=', 'tripinvoices.deliverylog_id')->whereNotNull('dl.eta')
            ->selectRaw('date(COALESCE(tripinvoices.delivered_at, tripinvoices.updated_at)) as done, date(dl.eta) as due, count(*) as n')
            ->groupBy('done', 'due')->toBase()->get();
        $total = (int) $handed->sum('n');
        $onTime = $total ? (int) round($handed->filter(fn ($r) => Carbon::parse($r->done)->lte(Carbon::parse($r->due)->addDays(self::WAIT_DAYS)))->sum('n') / $total * 100) : null;

        $wait = function (Carbon $from, Carbon $to): ?float {
            $rows = Tripinvoice::query()->where('tripinvoices.logistichub_id', $this->hubId)->whereNotNull('tripinvoices.deliveryloghub_id')
                ->whereBetween('tripinvoices.updated_at', [$from, $to])
                ->join('deliverylogs as dl', 'dl.id', '=', 'tripinvoices.deliverylog_id')
                ->join('deliverylogs as hl', 'hl.id', '=', 'tripinvoices.deliveryloghub_id')
                ->whereNotNull('dl.eta')->whereNotNull('hl.departure_date')
                ->selectRaw('date(dl.eta) as due, date(hl.departure_date) as left_on, count(*) as n')
                ->groupBy('due', 'left_on')->toBase()->get();
            $n = (int) $rows->sum('n');

            return $n ? $rows->sum(fn ($r) => max(0, Carbon::parse($r->due)->diffInDays(Carbon::parse($r->left_on), false)) * $r->n) / $n : null;
        };

        return [
            'firstTry' => $mine, 'network' => $network, 'onTime' => $onTime,
            'wait' => $wait($since, now()), 'waitBefore' => $wait(now()->subDays(60), $since),
        ];
    }

    // ----------------------------------------------------------------- drivers

    public function drivers(int $days = 30): Collection
    {
        $since = now()->subDays($days);

        $trucks = Truckcrew::with('truck:id,plate_no')->latest('id')->get()->unique('crew')->mapWithKeys(fn ($c) => [$c->crew => $c->truck?->plate_no]);

        return $this->crew()->get()
            ->map(function (User $user) use ($since, $trucks) {
                $delivered = static::deliveredSince(Tripinvoice::where('delivered_by', $user->id), $since)->pluck('invoice_id');
                $tried = $delivered->isEmpty() ? 0 : DeliveryAttempt::whereIn('invoice_id', $delivered)->distinct()->count('invoice_id');
                $attempts = DeliveryAttempt::where('user_id', $user->id)->where('created_at', '>=', $since)->get(['reason']);
                $top = $attempts->countBy(fn ($a) => $a->reason->getLabel())->sortDesc();

                return [
                    'user' => $user,
                    'name' => $user->full_name,
                    'initials' => mb_substr((string) $user->first_name, 0, 1).mb_substr((string) $user->last_name, 0, 1),
                    'truck' => $trucks[$user->id] ?? null,
                    'delivered' => $delivered->count(),
                    'firstTry' => $delivered->isEmpty() ? null : (int) round(($delivered->count() - $tried) / $delivered->count() * 100),
                    'failed' => $attempts->count(),
                    'reason' => $top->isEmpty() ? null : $top->keys()->first().($top->first() > 1 ? ' ×'.$top->first() : ''),
                ];
            })
            ->sortByDesc('delivered')->values();
    }

    // ----------------------------------------------------------------- not delivered

    /** Our boxes with a failed attempt, still not delivered and not returned, grouped by the latest reason. */
    public function retryList(): Collection
    {
        $rows = static::notDelivered($this->ours())
            ->whereHas('box', fn (Builder $q) => $q->where(fn ($q) => $q->where('is_returned', false)->orWhereNull('is_returned')))
            ->whereIn('invoice_id', DeliveryAttempt::query()->select('invoice_id'))
            ->with(['box:id,invoice,receiver_name,receiver_city,receiver_barangay', 'hubTrip:id,trip_number'])
            ->get();

        $attempts = DeliveryAttempt::whereIn('invoice_id', $rows->pluck('invoice_id'))->orderBy('id')->get(['invoice_id', 'reason', 'created_at'])->groupBy('invoice_id');

        return $rows->map(function (Tripinvoice $t) use ($attempts) {
            $mine = $attempts[$t->invoice_id] ?? collect();

            return [
                'id' => $t->id,
                'invoice' => $t->box?->invoice ?? $t->invoice,
                'receiver' => $t->box?->receiver_name,
                'area' => collect([$t->box?->receiver_barangay, $t->box?->receiver_city])->filter()->join(', '),
                'tries' => $mine->count(),
                'reason' => $mine->last()?->reason,
                'trip' => $t->hubTrip?->trip_number,
            ];
        })
            ->groupBy(fn ($r) => $r['reason']?->value ?? 'other')
            ->map(fn (Collection $boxes, string $reason) => [
                'reason' => FailedDeliveryReason::tryFrom($reason) ?? FailedDeliveryReason::Other,
                'boxes' => $boxes->sortByDesc('tries')->values(),
            ])
            ->sortByDesc(fn ($g) => $g['boxes']->count())
            ->values();
    }

    public static function retryTip(FailedDeliveryReason $reason): string
    {
        return match ($reason) {
            FailedDeliveryReason::NoOneHome => 'Try again on another day, earlier or later than last time.',
            FailedDeliveryReason::PhoneUnreachable => 'Text the receiver before the next trip.',
            FailedDeliveryReason::AddressNotFound => 'Ask the main hub for the correct address first.',
            FailedDeliveryReason::Refused => 'Usually goes back: check with the main hub before trying again.',
            FailedDeliveryReason::Rescheduled => 'Put it on a trip for the day the receiver asked for.',
            FailedDeliveryReason::AreaInaccessible => 'Plan it with a smaller vehicle or when the road is open.',
            FailedDeliveryReason::BoxDamaged => 'Report the damage before sending it out again.',
            FailedDeliveryReason::OutOfTime => 'Put it first on tomorrow\'s trip.',
            default => 'Read the driver\'s note before trying again.',
        };
    }

    /** Open, unlocked trips of this hub that boxes can still be added to. */
    public function openTrips(): Collection
    {
        return $this->trips()->where('is_active', true)->where(fn ($q) => $q->where('is_lock', false)->orWhereNull('is_lock'))
            ->with('truck:id,plate_no')->latest('id')->get()
            ->mapWithKeys(fn ($t) => [$t->id => $t->trip_number.($t->truck ? ' · '.$t->truck->plate_no : '').($t->departure_date ? ' · leaves '.Carbon::parse($t->departure_date)->format('M j') : '')]);
    }

    // ----------------------------------------------------------------- track a box

    /** The box's story, if it is one of this hub's boxes. */
    public function track(string $code): ?array
    {
        $code = trim($code);
        if ($code === '') {
            return null;
        }

        $row = $this->ours()->where(fn ($q) => $q->where('invoice', $code)->orWhereHas('box', fn ($i) => $i->where('invoice', $code)))
            ->with(['box.container:id,container_no', 'deliverylog:id,trip_number,eta,logistichub_id', 'hubTrip.truck:id,plate_no', 'deliverer'])
            ->orderByRaw('coalesce(is_delivered, 0) asc')->latest('id')->first();

        if (! $row) {
            return null;
        }

        /** @var Invoice|null $box */
        $box = $row->box;
        $url = fn (?string $path) => \App\Support\Photos\Storage\PhotoStore::quickExists('public', $path) ? Storage::disk('public')->url($path) : null; // Part 153
        $events = collect();

        if ($box?->verified_at || $box?->is_verified) {
            $events->push(['at' => $box->verified_at, 'title' => 'Unloaded at the warehouse', 'detail' => $box->container?->container_no ? 'Container '.$box->container->container_no : null, 'tone' => null]);
        }
        if ($row->deliverylog) {
            $events->push(['at' => $row->deliverylog->eta, 'title' => 'Handed to your hub', 'detail' => 'Main trip '.$row->deliverylog->trip_number, 'tone' => null, 'dateOnly' => true]);
        }
        $sea = \App\Support\Shipping\Shipments::ready() && $row->deliverylog_id ? \App\Support\Shipping\Shipments::forTrip((int) $row->deliverylog_id) : null;
        if ($sea) {
            foreach ((array) $sea->status_log as $e) {
                if (in_array($e['status'] ?? '', ['sealed', 'sailed', 'arrived', 'received'], true)) {
                    $events->push(['at' => $e['at'], 'title' => \App\Support\Shipping\Shipments::label($sea, $e['status']), 'detail' => 'Sea shipment '.$sea->code.($e['status'] === 'sailed' && $sea->vessel ? ' · '.$sea->vessel : ''), 'tone' => null]);
                }
            }
        }
        if ($row->hubTrip) {
            $events->push(['at' => $row->hubTrip->departure_date, 'title' => 'Out for delivery', 'detail' => 'Trip '.$row->hubTrip->trip_number.($row->hubTrip->truck ? ' · truck '.$row->hubTrip->truck->plate_no : ''), 'tone' => null, 'dateOnly' => true]);
        }
        foreach (DeliveryAttempt::where('invoice_id', $row->invoice_id)->with('user')->get() as $a) {
            $events->push(['at' => $a->created_at, 'title' => 'Not delivered: '.$a->reason->getLabel(), 'detail' => trim(($a->user?->full_name ?? '').($a->note ? ' · "'.$a->note.'"' : ''), ' ·'),
                'tone' => 'warn', 'photo' => $url(collect($a->photos)->first())]);
        }
        foreach (DeliveryReversal::where('invoice_id', $row->invoice_id)->with('user')->get() as $r) {
            $events->push(['at' => $r->created_at, 'title' => 'Delivery undone: '.$r->reason->getLabel(), 'detail' => $r->user?->full_name, 'tone' => 'warn']);
        }
        if ($row->is_delivered) {
            $events->push(['at' => $row->delivered_at ?? $row->updated_at, 'title' => 'Delivered', 'detail' => $row->deliverer?->full_name, 'tone' => 'ok',
                'photo' => $url(collect($row->delivery_picture)->first())]);
        }

        return [
            'row' => $row,
            'box' => $box,
            'status' => $row->is_delivered ? 'Delivered' : ($row->hubTrip ? ($row->is_loaded_hub ? 'Out for delivery' : 'On a trip, loading')
                : ($sea && \App\Support\Shipping\Shipments::stillAtSea($row) ? \App\Support\Shipping\Shipments::trackText($sea) : 'Waiting at your hub')),
            'events' => $events->sortByDesc(fn ($e) => $e['at'] ? Carbon::parse($e['at'])->timestamp : 0)->values(),
        ];
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/Hubs/HubAreas.php
mkdir -p 'app/Support/Hubs'
cat > 'app/Support/Hubs/HubAreas.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support\Hubs;

use App\Models\Hubs\HubArea;
use App\Models\Hubs\HubAreaRequest;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\User;
use App\Support\Maps\Barangays;
use Filament\Notifications\Notification;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Hub areas: which active partner hub delivers each place.
 * One owner per place. The smallest place wins: barangay, then city, then province.
 * A place with no hub is delivered direct by the warehouse.
 */
class HubAreas
{
    /** Philippine regions: a new hub is suggested the places of its own region that have no hub. */
    public const REGIONS = [
        'NCR' => ['Metro Manila'],
        'CAR' => ['Abra', 'Apayao', 'Benguet', 'Ifugao', 'Kalinga', 'Mountain Province'],
        'Ilocos' => ['Ilocos Norte', 'Ilocos Sur', 'La Union', 'Pangasinan'],
        'Cagayan Valley' => ['Batanes', 'Cagayan', 'Isabela', 'Nueva Vizcaya', 'Quirino'],
        'Central Luzon' => ['Aurora', 'Bataan', 'Bulacan', 'Nueva Ecija', 'Pampanga', 'Tarlac', 'Zambales'],
        'Calabarzon' => ['Batangas', 'Cavite', 'Laguna', 'Quezon', 'Rizal'],
        'Mimaropa' => ['Marinduque', 'Occidental Mindoro', 'Oriental Mindoro', 'Palawan', 'Romblon'],
        'Bicol' => ['Albay', 'Camarines Norte', 'Camarines Sur', 'Catanduanes', 'Masbate', 'Sorsogon'],
        'Western Visayas' => ['Aklan', 'Antique', 'Capiz', 'Guimaras', 'Iloilo'],
        'Negros Island' => ['Negros Occidental', 'Negros Oriental', 'Siquijor'],
        'Central Visayas' => ['Bohol', 'Cebu'],
        'Eastern Visayas' => ['Biliran', 'Eastern Samar', 'Leyte', 'Northern Samar', 'Samar', 'Southern Leyte'],
        'Zamboanga Peninsula' => ['Zamboanga del Norte', 'Zamboanga del Sur', 'Zamboanga Sibugay'],
        'Northern Mindanao' => ['Bukidnon', 'Camiguin', 'Lanao del Norte', 'Misamis Occidental', 'Misamis Oriental'],
        'Davao' => ['Davao de Oro', 'Davao del Norte', 'Davao del Sur', 'Davao Occidental', 'Davao Oriental'],
        'Soccsksargen' => ['Cotabato', 'Sarangani', 'South Cotabato', 'Sultan Kudarat'],
        'Caraga' => ['Agusan del Norte', 'Agusan del Sur', 'Dinagat Islands', 'Surigao del Norte', 'Surigao del Sur'],
        'BARMM' => ['Basilan', 'Lanao del Sur', 'Maguindanao del Norte', 'Maguindanao del Sur', 'Sulu', 'Tawi-Tawi'],
    ];

    /** One color per hub, the same on every page. */
    public static function color(int $hubId): string
    {
        $c = ['#1d6fb8', '#c97a00', '#17895e', '#7a4fd6', '#c2410c', '#0e7490'];

        return $c[$hubId % count($c)];
    }

    public static function ready(): bool
    {
        return Schema::hasTable('hub_areas');
    }

    /** Partner hubs that can own places (active, not the main hub). */
    public static function hubs(bool $activeOnly = true): Collection
    {
        return \App\Support\Speed\Memo::get('logistichubs:partners', (int) $activeOnly, fn () => Logistichub::query()->where('is_company', true)->when($activeOnly, fn ($q) => $q->where('is_active', true))->orderBy('hub_name')->get()); // Part 153
    }

    public static function pKey(?string $province): string
    {
        $p = Str::lower(Str::ascii(Str::squish((string) $province)));
        $p = preg_replace('/^(province of|prov\.?)\s+/', '', $p);

        return trim(preg_replace('/[^a-z0-9]+/', ' ', $p));
    }

    public static function cKey(?string $city): string
    {
        return Barangays::cityKey($city);
    }

    public static function bKey(?string $barangay): string
    {
        return Barangays::nameKey($barangay);
    }

    /** Changes when an area changes or a hub is switched on or off (for caches). */
    public static function version(): string
    {
        if (! static::ready()) {
            return '0';
        }

        return DB::table('hub_area_log')->max('id').'.'.DB::table('hub_areas')->count().'.'.Logistichub::where('is_company', true)->where('is_active', true)->count();
    }

    /**
     * Every place of an active partner hub: "p|c|b" => hub id. Read it once, then use hubOf() for many boxes.
     *
     * @return array<string, int>
     */
    public static function map(): array
    {
        if (! static::ready()) {
            return [];
        }
        $active = static::hubs()->pluck('id')->flip();

        return HubArea::query()->get(['logistichub_id', 'p_key', 'c_key', 'b_key'])
            ->filter(fn ($a) => isset($active[$a->logistichub_id]))
            ->mapWithKeys(fn ($a) => [$a->p_key.'|'.$a->c_key.'|'.$a->b_key => (int) $a->logistichub_id])->all();
    }

    /** The hub that delivers this box, or null (the warehouse delivers it direct). */
    public static function hubOf(?Invoice $i, ?array $map = null): ?int
    {
        if (! $i) {
            return null;
        }
        $map ??= static::map();
        if ($map === []) {
            return null;
        }
        $p = static::pKey($i->receiver_province);
        $c = static::cKey($i->receiver_city);
        if ($c !== '') {
            $b = static::bKey(Barangays::of($i));
            if ($b !== '' && isset($map[$p.'|'.$c.'|'.$b])) {
                return $map[$p.'|'.$c.'|'.$b];
            }
            if (isset($map[$p.'|'.$c.'|'])) {
                return $map[$p.'|'.$c.'|'];
            }
        }

        return $map[$p.'||'] ?? null;
    }

    /** The owner of exactly this place (any hub, active or not). */
    public static function owner(string $province, ?string $city = null, ?string $barangay = null): ?HubArea
    {
        return HubArea::where('p_key', static::pKey($province))->where('c_key', $city ? static::cKey($city) : '')
            ->where('b_key', $barangay ? static::bKey($barangay) : '')->first();
    }

    /**
     * Give a place to a hub. A place owned by another hub is not taken: the conflict comes back, unless $move.
     *
     * @return array{ok: bool, conflict?: HubArea}
     */
    public static function add(int $hubId, string $province, ?string $city, ?string $barangay, ?User $by, bool $move = false): array
    {
        $province = Str::title(Str::squish($province));
        $city = filled($city) ? Str::title(Str::squish($city)) : null;
        $barangay = filled($barangay) && $city ? Str::title(Str::squish($barangay)) : null;
        if (static::pKey($province) === '') {
            return ['ok' => false];
        }
        $have = static::owner($province, $city, $barangay);
        if ($have && (int) $have->logistichub_id === $hubId) {
            return ['ok' => true];
        }
        if ($have && ! $move) {
            return ['ok' => false, 'conflict' => $have];
        }
        $label = collect([$barangay ? 'Brgy. '.$barangay : null, $city, $province])->filter()->join(', ');
        DB::transaction(function () use ($have, $hubId, $province, $city, $barangay, $by, $label) {
            if ($have) {
                static::log($hubId, $label.': '.static::name($have->logistichub_id).' → '.static::name($hubId), $by);
                $have->update(['logistichub_id' => $hubId]);

                return;
            }
            HubArea::create(['logistichub_id' => $hubId, 'province' => $province, 'city' => $city, 'barangay' => $barangay,
                'p_key' => static::pKey($province), 'c_key' => $city ? static::cKey($city) : '', 'b_key' => $barangay ? static::bKey($barangay) : '']);
            static::log($hubId, static::name($hubId).': + '.$label, $by);
        });

        return ['ok' => true];
    }

    public static function remove(HubArea $a, ?User $by): void
    {
        static::log($a->logistichub_id, static::name($a->logistichub_id).': − '.$a->label(), $by);
        $a->delete();
    }

    public static function name(?int $hubId): string
    {
        return $hubId ? (string) (Logistichub::whereKey($hubId)->value('hub_name') ?? 'hub #'.$hubId) : '';
    }

    public static function log(?int $hubId, string $text, ?User $by): void
    {
        DB::table('hub_area_log')->insert(['logistichub_id' => $hubId, 'text' => Str::limit($text, 295, ''), 'user_id' => $by?->id, 'created_at' => now(), 'updated_at' => now()]);
    }

    /** A hub asks for a place; the office gets it in the bell. */
    public static function request(int $hubId, string $province, ?string $city, ?string $barangay, ?string $reason, ?User $by): HubAreaRequest
    {
        // who delivers it now: the barangay's hub, or the city's, or the province's
        $now = ($barangay ? static::owner($province, $city, $barangay) : null)?->logistichub_id
            ?? ($city ? static::owner($province, $city) : null)?->logistichub_id
            ?? static::owner($province)?->logistichub_id;
        $r = HubAreaRequest::create(['logistichub_id' => $hubId, 'province' => Str::title(Str::squish($province)), 'city' => filled($city) ? Str::title(Str::squish($city)) : null,
            'barangay' => filled($barangay) ? Str::title(Str::squish($barangay)) : null, 'reason' => Str::limit((string) $reason, 295, ''), 'now_hub_id' => $now, 'user_id' => $by?->id]);
        try {
            $office = User::where('is_admin', true)->get()->merge(User::role('super_admin')->get())->unique('id');
            Notification::make()->title(static::name($hubId).' asks for '.$r->label())
                ->body(collect([$now ? 'now '.static::name($now) : 'no hub now', $reason])->filter()->join(' · '))->warning()->sendToDatabase($office);
        } catch (\Throwable $e) {
            report($e);
        }

        return $r;
    }

    public static function decide(HubAreaRequest $r, bool $yes, ?User $by): void
    {
        if ($yes) {
            static::add($r->logistichub_id, $r->province, $r->city, $r->barangay, $by, true);
        }
        $r->update(['status' => $yes ? 'approved' : 'refused', 'decided_by' => $by?->id, 'decided_at' => now()]);
        if (! $yes) {
            static::log($r->logistichub_id, static::name($r->logistichub_id).' asked for '.$r->label().': refused', $by);
        }
        try {
            $users = User::where('logistichub_id', $r->logistichub_id)->get();
            Notification::make()->title($r->label().': '.($yes ? 'approved' : 'refused'))
                ->body($yes ? 'New boxes for this place now come to your hub.' : 'It stays as it is.')->{$yes ? 'success' : 'warning'}()->sendToDatabase($users);
        } catch (\Throwable $e) {
            report($e);
        }
    }

    public static function pendingCount(): int
    {
        return static::ready() ? HubAreaRequest::where('status', 'pending')->count() : 0;
    }

    /** Boxes per week for a province (or a city), from the last 4 weeks of manifests. */
    public static function perWeek(string $province, ?string $city = null): int
    {
        $q = Invoice::query()->where('created_at', '>=', now()->subDays(28))->where('receiver_province', 'like', $province);
        if ($city) {
            $q->where('receiver_city', 'like', $city.'%');
        }

        return (int) round($q->count() / 4);
    }

    public static function regionOf(?string $province): ?string
    {
        $k = static::pKey($province);
        foreach (self::REGIONS as $r => $list) {
            foreach ($list as $p) {
                if (static::pKey($p) === $k) {
                    return $r;
                }
            }
        }

        return null;
    }

    /**
     * Suggested area for a hub, from where it is: its own province and the provinces of its region with no hub;
     * places of its province that another hub (from another province) delivers come back as "closer".
     *
     * @return array{free: list<array{province: string, city: ?string, sub: string, perWeek: int}>, closer: list<array{area: HubArea, sub: string}>}
     */
    public static function suggest(Logistichub $hub): array
    {
        $out = ['free' => [], 'closer' => []];
        if (blank($hub->province)) {
            return $out;
        }
        $own = Str::title(Str::squish($hub->province));
        $taken = HubArea::query()->get();
        $ownedProvince = fn (string $p) => $taken->first(fn ($a) => $a->p_key === static::pKey($p) && $a->c_key === '');
        $anyInProvince = fn (string $p) => $taken->contains(fn ($a) => $a->p_key === static::pKey($p));
        $hubProv = Logistichub::query()->pluck('province', 'id')->map(fn ($p) => static::pKey($p));

        if (! $ownedProvince($own)) {
            $out['free'][] = ['province' => $own, 'city' => null, 'sub' => 'Whole province · the hub is here', 'perWeek' => static::perWeek($own)];
        }
        foreach (self::REGIONS[static::regionOf($own)] ?? [] as $p) {
            if (static::pKey($p) !== static::pKey($own) && ! $anyInProvince($p)) {
                $out['free'][] = ['province' => $p, 'city' => null, 'sub' => 'No hub now · same region', 'perWeek' => static::perWeek($p)];
            }
        }
        foreach ($taken->where('p_key', static::pKey($own)) as $a) {
            if ((int) $a->logistichub_id !== (int) $hub->id && ($hubProv[$a->logistichub_id] ?? '') !== static::pKey($own)) {
                $out['closer'][] = ['area' => $a, 'sub' => $a->label().' is with '.static::name($a->logistichub_id).', a hub in another province. '.$hub->hub_name.' is in '.$own.'.'];
            }
        }
        $out['free'] = collect($out['free'])->sortByDesc('perWeek')->take(6)->values()->all();

        return $out;
    }

    /** Places of hubs that are switched off: their boxes go direct now. */
    public static function orphans(): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $off = Logistichub::where('is_company', true)->where('is_active', false)->pluck('hub_name', 'id');

        return HubArea::whereIn('logistichub_id', $off->keys())->get()->groupBy('logistichub_id')
            ->map(fn ($g, $id) => ['hub' => $off[$id], 'id' => (int) $id, 'places' => $g])->values();
    }

    /** Cities shared by two hubs (barangays given to a hub other than the city's main hub). */
    public static function splitCities(): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $all = HubArea::query()->get();

        return $all->where('b_key', '!=', '')->groupBy(fn ($a) => $a->p_key.'|'.$a->c_key)->map(function ($brgys, $k) use ($all) {
            [$p, $c] = explode('|', $k);
            $main = $all->first(fn ($a) => $a->p_key === $p && $a->c_key === $c && $a->b_key === '')
                ?? $all->first(fn ($a) => $a->p_key === $p && $a->c_key === '' && $a->b_key === '');
            $first = $brgys->first();
            $known = Invoice::query()->where('receiver_city', 'like', $first->city.'%')->where('receiver_province', 'like', $first->province)
                ->whereNotNull('receiver_barangay')->where('receiver_barangay', '!=', '')->distinct()->count('receiver_barangay');

            return ['city' => $first->city, 'province' => $first->province, 'main' => $main?->logistichub_id,
                'byHub' => $brgys->groupBy('logistichub_id'), 'known' => max($known, $brgys->count())];
        })->values();
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- app/Support/Mail/DamageEmails.php
mkdir -p 'app/Support/Mail'
cat > 'app/Support/Mail/DamageEmails.php' <<'DISPATCH_FILE_END_8'
<?php

namespace App\Support\Mail;

use App\Mail\DamageMail;
use App\Models\AppSetting;
use App\Models\BoxPhoto;
use App\Models\Consolidator;
use App\Models\Container;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Unmanifested;
use App\Models\Mail\DamageEmail;
use App\Models\Mail\DamageEmailSetting;
use App\Models\Mail\DamageEmailTemplate;
use App\Models\User;
use App\Support\Ai\Ai;
use App\Support\Ai\EmailLanguages;
use App\Support\Ai\IssueHelper;
use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;
use Throwable;

/**
 * Part 75 (board 112): a damage photo (Damaged, Wet, Open) → the Invoice issue (Part 72) → after a short wait,
 * one email per box and kind to the box's own consolidator, with the photos. Settings per consolidator:
 * auto on/off, send by itself or office checks first, written by the template or by AI.
 */
class DamageEmails
{
    public const DEFAULT_SUBJECT = 'Box {invoice} · {condition} · {container}';

    public const DEFAULT_BODY = "Good day {consolidator} team,\n\nBox {invoice} was found {condition_lower} when we {step_words} {container} at {warehouse} on {date}.\n\n{details}\n{photos}\n\nThe box is kept at the warehouse. Please reply to this email if you need more photos.\n\n{company}";

    public const PLACEHOLDERS = ['{invoice}', '{container}', '{warehouse}', '{condition}', '{note}', '{receiver}', '{taken_by}', '{date}', '{step}', '{photos}', '{details}', '{consolidator}', '{company}'];

    public const CONDITIONS = ['damaged' => 'Damaged', 'wet' => 'Wet', 'open' => 'Open'];

    /** All photos of one email together stay under Gmail's 25 MB. */
    public const MAX_BYTES = 20 * 1024 * 1024;

    public static function ready(): bool
    {
        try {
            return Schema::hasTable('damage_emails');
        } catch (Throwable) {
            return false;
        }
    }

    // ---------------------------------------------------------------- settings

    public static function wait(): int
    {
        return max(0, (int) AppSetting::get('damage_email.wait', 15));
    }

    public static function cc(): ?string
    {
        return filled($v = AppSetting::get('damage_email.cc')) ? (string) $v : null;
    }

    /** @return array<int, string> */
    public static function conditions(): array
    {
        $v = AppSetting::get('damage_email.conditions');
        $v = is_string($v) ? (json_decode($v, true) ?: explode(',', $v)) : (array) $v;
        $v = array_values(array_intersect(array_keys(self::CONDITIONS), $v));

        return $v ?: array_keys(self::CONDITIONS);
    }

    public static function settingFor(?int $consolidatorId): DamageEmailSetting
    {
        $s = $consolidatorId ? DamageEmailSetting::firstWhere('consolidator_id', $consolidatorId) : null;

        return $s ?? new DamageEmailSetting([
            'consolidator_id' => $consolidatorId, 'auto' => false, 'mode' => 'auto', 'writer' => 'template',
            'email_to' => $consolidatorId ? Consolidator::whereKey($consolidatorId)->value('email') : null,
        ]);
    }

    /** ['subject' => …, 'body' => …, 'own' => bool] */
    public static function template(?int $consolidatorId, string $kind = 'damage'): array
    {
        $q = fn () => DamageEmailTemplate::query()->when(static::kinds(), fn ($w) => $w->where('kind', $kind));
        $t = ($consolidatorId ? $q()->where('consolidator_id', $consolidatorId)->first() : null)
            ?? $q()->whereNull('consolidator_id')->first();
        [$subject, $body] = $kind === 'unmanifested' ? [self::UNM_SUBJECT, self::UNM_BODY] : [self::DEFAULT_SUBJECT, self::DEFAULT_BODY];

        return ['subject' => $t->subject ?? $subject, 'body' => $t->body ?? $body, 'own' => (bool) ($t?->consolidator_id && $t->consolidator_id === $consolidatorId)];
    }

    /** Part 78: templates have a kind (damage, unmanifested). */
    public static function kinds(): bool
    {
        static $has = null;

        return $has ??= Schema::hasColumn('damage_email_templates', 'kind');
    }

    // ---------------------------------------------------------------- Part 78 (board 117): unmanifested box

    public const UNM_SUBJECT = 'Unmanifested box {invoice} · {container}';

    public const UNM_BODY = "Good day {consolidator} team,\n\nWhile unloading container {container} at {warehouse} on {date}, we found box {invoice}. It is not on the manifest of this container.\n\n{details}\n{photos}\n\nPlease tell us the details of this box. It is kept at the warehouse.\n\n{company}";

    public static function unmanifestedOn(): bool
    {
        return (bool) AppSetting::get('damage_email.unmanifested', true);
    }

    /** Recorded in the Scan app: the email goes to the consolidator of the container. */
    public static function queueUnmanifested(Unmanifested $u): ?DamageEmail
    {
        if (! static::ready() || ! Schema::hasColumn('damage_emails', 'unmanifested_id') || ! static::unmanifestedOn()) {
            return null;
        }
        $cid = $u->consolidator_id ?: Container::query()->whereKey($u->container_id)->value('consolidator_id');
        $base = ['invoiceissue_id' => 0, 'unmanifested_id' => $u->id, 'invoice' => $u->invoice, 'consolidator_id' => $cid ?: null, 'kind' => 'unm'];
        if (! $cid) {
            return DamageEmail::create($base + ['state' => 'off', 'error' => 'No consolidator on the container']);
        }
        $s = static::settingFor((int) $cid);
        if (! $s->auto || blank($s->email_to)) {
            return DamageEmail::create($base + ['state' => 'off', 'error' => blank($s->email_to) ? 'No email for this consolidator' : 'Auto email is off']);
        }

        return DamageEmail::create($base + [
            'state' => $s->mode === 'check' ? 'check' : 'hold', 'to' => $s->email_to, 'cc' => static::cc(),
            'send_after' => now()->addMinutes(static::wait()), 'writer' => 'template',
        ]);
    }

    /** @return array<int, string> */
    public static function unmPhotos(Unmanifested $u): array
    {
        return collect((array) $u->attachment_pic)->filter(fn ($p) => is_string($p) && $p !== '' && Storage::disk('public')->exists($p))->values()->all();
    }

    public static function unmFacts(Unmanifested $u): array
    {
        $c = Container::query()->find($u->container_id);
        $cid = $u->consolidator_id ?: $c?->consolidator_id;
        $wh = $c?->warehouse_id ? (string) \App\Models\Warehouse::query()->whereKey($c->warehouse_id)->value('name') : '';
        $by = ($u->user_id ?? null) ? User::query()->find($u->user_id) : null;
        $taken = $by ? trim($by->full_name ?? $by->first_name) : null;
        $n = count(static::unmPhotos($u));

        return [
            '{invoice}' => (string) $u->invoice, '{container}' => (string) ($c?->container_no ?? '—'), '{warehouse}' => $wh ?: 'our warehouse',
            '{condition}' => 'Unmanifested', '{condition_lower}' => 'unmanifested', '{note}' => (string) ($u->remarks ?? ''), '{receiver}' => '—',
            '{taken_by}' => $taken ?: '—', '{date}' => ($u->created_at ?? now())->format('M j, Y g:i A'), '{step}' => 'Unload', '{step_words}' => 'unloaded container',
            '{photos}' => $n ? $n.' '.Str::plural('photo', $n).' attached' : 'No photo',
            '{details}' => collect(['Note' => $u->remarks, 'Scanned by' => $taken])->filter()->map(fn ($v, $k) => str_pad($k, 10).': '.$v)->join("\n"),
            '{consolidator}' => $cid ? (string) Consolidator::whereKey($cid)->value('company_name') : 'the',
            '{company}' => \App\Support\Branding::mailName(), // Part 79
        ];
    }

    public static function composeUnm(Unmanifested $u, ?int $cid): array
    {
        $t = static::template($cid, 'unmanifested');
        $f = static::unmFacts($u);

        return ['subject' => static::fill($t['subject'], $f), 'body' => static::fill($t['body'], $f), 'writer' => 'template'];
    }

    protected static function sendUnm(DamageEmail $e, ?User $by, ?array $edited): bool
    {
        $u = Unmanifested::query()->find($e->unmanifested_id);
        if (! $u) {
            $e->update(['state' => 'cancelled', 'error' => 'The unmanifested record was removed']);

            return false;
        }
        if (EmailUsage::full()) {
            $e->update(['state' => 'failed', 'error' => 'Gmail daily limit reached ('.EmailUsage::limit().'). Try again tomorrow.']);
            EmailUsage::log('damage', $e->to, null, false, ['error' => $e->error, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $msg = $edited ?? static::composeUnm($u, $e->consolidator_id);
        $all = static::unmPhotos($u);
        [$files, $left] = static::fit($all, (string) $e->invoice);
        $note = $left ? $left.' more '.Str::plural('photo', $left).' did not fit in this email. Reply and we will send them.' : null;
        try {
            Mail::to(array_map('trim', explode(',', (string) $e->to)))
                ->cc($e->cc ? array_map('trim', explode(',', $e->cc)) : [])
                ->send((new DamageMail($msg['subject'], $msg['body'], $files, $note))->withSymfonyMessage(function ($m) use ($e) {
                    $m->getHeaders()->addTextHeader('X-DS-Invoice', (string) $e->invoice);
                    if ($e->consolidator_id) {
                        $m->getHeaders()->addTextHeader('X-DS-Consolidator', (string) $e->consolidator_id);
                    }
                }));
        } catch (Throwable $ex) {
            $why = MailSettings::why($ex->getMessage(), MailSettings::mode());
            $e->update(['state' => 'failed', 'error' => Str::limit($why, 290, ''), 'user_id' => $by?->id ?? $e->user_id, 'subject' => Str::limit($msg['subject'], 250, '')]);
            EmailUsage::log('damage', $e->to, $msg['subject'], false, ['error' => $why, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $e->update(['state' => 'sent', 'sent_at' => now(), 'error' => null, 'subject' => Str::limit($msg['subject'], 250, ''), 'writer' => 'template',
            'photos' => count($files), 'photos_sent' => count($all), 'user_id' => $by?->id ?? $e->user_id]);
        if ($by) {
            Dev::log('unmanifested_email', ['invoice' => $e->invoice, 'to' => $e->to], 'done', $by);
        }

        return true;
    }

    public static function latestForUnm(int $unmanifestedId): ?DamageEmail
    {
        return static::ready() && Schema::hasColumn('damage_emails', 'unmanifested_id')
            ? DamageEmail::where('unmanifested_id', $unmanifestedId)->latest('id')->first() : null;
    }

    /** "✉️ Email to STAR in 15 min" for one email row. */
    public static function pendingLine(DamageEmail $e): ?string
    {
        if (! in_array($e->state, ['hold', 'check'], true)) {
            return $e->state === 'off' ? 'No email: '.Str::lower((string) $e->error).'.' : null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : 'the consolidator';
        if ($e->state === 'check') {
            return '✉️ Email to '.$who.' after the office checks';
        }

        return '✉️ Email to '.$who.' in '.max(1, (int) ceil(now()->diffInSeconds($e->send_after, false) / 60)).' min';
    }

    public static function consolidatorOf(Invoiceissue $i): ?int
    {
        $inv = $i->invoice_id ? Invoice::with('consolidator:id,code', 'container:id,consolidator_id')->find($i->invoice_id) : null;

        return $inv ? ($inv->consolidator?->id ?? $inv->container?->consolidator_id) : null;
    }

    // ---------------------------------------------------------------- from a photo

    /** Called after Part 72 made or added to the issue. One email per box and kind; photos added in the wait go along. */
    public static function queue(Invoiceissue $issue, BoxPhoto $p): ?DamageEmail
    {
        if (! static::ready() || ! in_array($p->condition, static::conditions(), true)) {
            return null;
        }
        $cid = static::consolidatorOf($issue);
        $s = static::settingFor($cid);
        $rows = DamageEmail::where('invoiceissue_id', $issue->id)->orderBy('id')->get();
        $base = ['invoiceissue_id' => $issue->id, 'invoice_id' => $issue->invoice_id, 'invoice' => $issue->invoice, 'consolidator_id' => $cid];

        if (! $s->auto || blank($s->email_to)) {
            return $rows->isEmpty() ? DamageEmail::create($base + ['state' => 'off', 'error' => blank($s->email_to) ? 'No email for this consolidator' : 'Auto email is off']) : null;
        }
        if ($open = $rows->first(fn ($r) => in_array($r->state, ['hold', 'check'], true))) {
            return $open; // the new photo goes in that email
        }
        $first = $rows->where('kind', 'first')->first();
        if ($first && $first->state === 'off') {
            $first->delete(); // switched on since: this photo sends it
            $first = null;
        }
        $kind = $first && $first->state === 'sent' ? 'more' : 'first';
        if ($first && $kind === 'first' && in_array($first->state, ['failed', 'cancelled'], true)) {
            return $first; // the office decides (Try again)
        }

        return DamageEmail::create($base + [
            'kind' => $kind, 'state' => $s->mode === 'check' ? 'check' : 'hold', 'to' => $s->email_to, 'cc' => static::cc(),
            'send_after' => now()->addMinutes(static::wait()), 'writer' => $s->writer,
        ]);
    }

    // ---------------------------------------------------------------- the email

    /** @return array<int, string> public-disk paths of the issue photos */
    public static function photosOf(Invoiceissue $i): array
    {
        return collect((array) $i->attachment_pic)->filter(fn ($p) => is_string($p) && $p !== '' && Storage::disk('public')->exists($p))->values()->all();
    }

    /** The facts the template and the AI use. */
    public static function facts(Invoiceissue $i): array
    {
        $inv = $i->invoice_id ? Invoice::find($i->invoice_id) : null;
        $p = $i->invoice_id ? BoxPhoto::where('invoice_id', $i->invoice_id)->whereIn('condition', array_keys(self::CONDITIONS))->latest('id')->first() : null;
        $cid = static::consolidatorOf($i);
        $cond = $p ? (BoxPhoto::CONDITIONS[$p->condition] ?? ucfirst((string) $p->condition)) : ($i->boxissue?->issue_type ?? 'Damaged');
        $container = $p?->container?->container_no ?? ($i->container_id ? Container::whereKey($i->container_id)->value('container_no') : null);
        $step = $p ? (BoxPhoto::SHORT[$p->step] ?? $p->step) : 'Check';
        $receiver = trim(($inv->receiver_name ?? '').($inv?->receiver_city ? ' · '.$inv->receiver_city : ''));
        $taken = $p?->user ? trim($p->user->full_name ?? $p->user->first_name) : null;
        $photos = count(static::photosOf($i));

        return [
            '{invoice}' => (string) $i->invoice, '{container}' => $container ?: ($p ? $p->reference() : '—'), '{warehouse}' => $p?->place() ?: ($inv?->warehouse?->name ?? 'our warehouse'),
            '{condition}' => $cond, '{condition_lower}' => Str::lower($cond), '{note}' => (string) ($p->note ?? ''), '{receiver}' => $receiver ?: '—',
            '{taken_by}' => $taken ?: '—', '{date}' => ($p?->taken_at ?? $i->created_at ?? now())->format('M j, Y g:i A'), '{step}' => $step,
            '{step_words}' => match ($p?->step) { 'unload' => 'unloaded container', 'load', 'hub_load', 'wh_load' => 'loaded it for trip', 'return' => 'got it back from', default => 'checked it at' },
            '{photos}' => $photos ? $photos.' '.Str::plural('photo', $photos).' attached' : 'No photo',
            '{details}' => collect(['Receiver' => $receiver, 'Condition' => $cond.($p?->note ? ' · “'.$p->note.'”' : ''), 'Taken by' => $taken, 'Step' => $step])
                ->filter()->map(fn ($v, $k) => str_pad($k, 10).': '.$v)->join("\n"),
            '{consolidator}' => $cid ? (string) Consolidator::whereKey($cid)->value('company_name') : 'the',
            '{company}' => \App\Support\Branding::mailName(), // Part 79
        ];
    }

    public static function fill(string $text, array $facts): string
    {
        return strtr($text, $facts);
    }

    /** ['subject', 'body', 'writer'] — AI when chosen and available, else the template. */
    public static function compose(Invoiceissue $i, ?int $cid, string $kind = 'first', ?string $writer = null): array
    {
        $facts = static::facts($i);
        $t = static::template($cid);
        $out = ['subject' => static::fill($t['subject'], $facts), 'body' => static::fill($t['body'], $facts), 'writer' => 'template'];
        if (($writer ?? static::settingFor($cid)->writer) === 'ai' && Ai::switchedOn('issues')) {
            try {
                $d = IssueHelper::draft($i, EmailLanguages::for($cid));
                if (filled($d['subject'] ?? null) && filled($d['body'] ?? null)) {
                    $out = ['subject' => $d['subject'], 'body' => $d['body'], 'writer' => 'ai'];
                }
            } catch (Throwable $e) {
                report($e); // the template goes out instead
            }
        }
        if ($kind === 'more') {
            $out['subject'] = 'More photos · '.$out['subject'];
            $out['body'] = 'More photos of box '.$i->invoice.", taken after our first email.\n\n".static::fill('{details}', $facts)."\n\n".static::fill('{company}', $facts);
        }

        return $out;
    }

    // ---------------------------------------------------------------- sending

    /** The scheduler: send the emails whose wait is over. */
    public static function sendDue(int $max = 40): int
    {
        if (! static::ready()) {
            return 0;
        }
        $n = 0;
        foreach (DamageEmail::where('state', 'hold')->where('send_after', '<=', now())->orderBy('send_after')->limit($max)->get() as $e) {
            $n += static::send($e) ? 1 : 0;
        }

        return $n;
    }

    /** Send one now (the scheduler, "Send now", "Review & send", "Try again"). Never throws. */
    public static function send(DamageEmail $e, ?User $by = null, ?array $edited = null): bool
    {
        if (in_array($e->state, ['sent', 'cancelled'], true)) {
            return false;
        }
        if ($e->unmanifested_id ?? null) {
            return static::sendUnm($e, $by, $edited); // Part 78
        }
        $issue = Invoiceissue::find($e->invoiceissue_id);
        if (! $issue) {
            $e->update(['state' => 'cancelled', 'error' => 'The issue was removed']);

            return false;
        }
        $last = $issue->invoice_id ? BoxPhoto::where('invoice_id', $issue->invoice_id)->whereNotNull('condition')->where('step', '!=', 'chat')->latest('id')->value('condition') : null;
        if ($last === 'good' && ! $by) {
            $e->update(['state' => 'cancelled', 'error' => 'The box was marked Good']);

            return false;
        }
        if (EmailUsage::full()) {
            $e->update(['state' => 'failed', 'error' => 'Gmail daily limit reached ('.EmailUsage::limit().'). Try again tomorrow.']);
            EmailUsage::log('damage', $e->to, null, false, ['error' => $e->error, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $msg = $edited ?? static::compose($issue, $e->consolidator_id, $e->kind, $e->writer);
        $all = static::photosOf($issue);
        $new = $e->kind === 'more' ? array_slice($all, (int) DamageEmail::where('invoiceissue_id', $issue->id)->where('state', 'sent')->max('photos_sent')) : $all;
        [$paths, $left] = static::fit($new, (string) $e->invoice);
        $note = $left ? $left.' more '.Str::plural('photo', $left).' did not fit in this email. Reply and we will send them.' : null;
        try {
            Mail::to(array_map('trim', explode(',', (string) $e->to)))
                ->cc($e->cc ? array_map('trim', explode(',', $e->cc)) : [])
                ->send((new DamageMail($msg['subject'], $msg['body'], $paths, $note))->withSymfonyMessage(function ($m) use ($e) {
                    $m->getHeaders()->addTextHeader('X-DS-Invoice', (string) $e->invoice);
                    if ($e->consolidator_id) {
                        $m->getHeaders()->addTextHeader('X-DS-Consolidator', (string) $e->consolidator_id);
                    }
                }));
        } catch (Throwable $ex) {
            $why = MailSettings::why($ex->getMessage(), MailSettings::mode());
            $e->update(['state' => 'failed', 'error' => Str::limit($why, 290, ''), 'user_id' => $by?->id ?? $e->user_id, 'subject' => Str::limit($msg['subject'], 250, '')]);
            EmailUsage::log('damage', $e->to, $msg['subject'], false, ['error' => $why, 'consolidator_id' => $e->consolidator_id, 'invoice' => $e->invoice]);

            return false;
        }
        $e->update([
            'state' => 'sent', 'sent_at' => now(), 'error' => null, 'subject' => Str::limit($msg['subject'], 250, ''), 'writer' => $msg['writer'] ?? 'template',
            'photos' => count($paths), 'photos_sent' => count($all), 'user_id' => $by?->id ?? $e->user_id,
        ]);
        if ($by) {
            Dev::log('damage_email', ['invoice' => $e->invoice, 'to' => $e->to], 'done', $by);
        }

        return true;
    }

    /**
     * The photo files themselves (the public disk may live in R2, so no local path): name and bytes.
     *
     * @return array{0: array<int, array{name: string, data: string}>, 1: int} the photos that fit, and how many did not
     */
    public static function fit(array $paths, string $invoice = 'box'): array
    {
        $out = [];
        $bytes = 0;
        foreach (array_values($paths) as $n => $p) {
            try {
                $data = (string) Storage::disk('public')->get($p);
            } catch (Throwable) {
                continue;
            }
            if ($data === '' || $bytes + strlen($data) > self::MAX_BYTES) {
                if ($data !== '') {
                    break;
                }

                continue;
            }
            $bytes += strlen($data);
            $ext = strtolower(pathinfo($p, PATHINFO_EXTENSION)) ?: 'jpg';
            $out[] = ['name' => $invoice.'-'.($n + 1).'.'.$ext, 'data' => $data];
        }

        return [$out, count($paths) - count($out)];
    }

    public static function cancel(DamageEmail $e, ?User $by): void
    {
        if (in_array($e->state, ['hold', 'check', 'failed'], true)) {
            $e->update(['state' => 'cancelled', 'user_id' => $by?->id, 'error' => 'Cancelled'.($by ? ' by '.$by->first_name : '')]);
        }
    }

    // ---------------------------------------------------------------- shown in the office and the Scan app

    /** Part 153: one look per issue per page (the Email column asked 165 times); forgotten when damage_emails change. */
    public static function latestFor(int $issueId): ?DamageEmail
    {
        return static::ready() ? \App\Support\Speed\Memo::get('damage_emails:latest', $issueId,
            fn () => DamageEmail::where('invoiceissue_id', $issueId)->latest('id')->first()) : null;
    }

    /** [text, color] for the Invoice issues "Email" column. */
    public static function label(?DamageEmail $e): ?array
    {
        if (! $e) {
            return null;
        }
        $who = $e->consolidator_id ? (string) \App\Support\Speed\Memo::get('consolidators:name', $e->consolidator_id, fn () => Consolidator::whereKey($e->consolidator_id)->value('company_name')) : '';

        return match ($e->state) {
            'hold' => ['✉️ Sends '.$e->send_after?->format('g:i A'), 'info'],
            'check' => ['Office checks first', 'warning'],
            'sent' => ['✓ Emailed '.$who.' '.$e->sent_at?->format('g:i A').($e->kind === 'more' ? ' · more photos' : ''), 'success'],
            'failed' => ['✗ Not sent · '.Str::limit((string) $e->error, 40), 'danger'],
            'cancelled' => ['Cancelled', 'gray'],
            'off' => [$e->consolidator_id ? 'Auto email off'.($who ? ' · '.$who : '') : (string) ($e->error ?: 'Auto email off'), 'gray'],
            default => null,
        };
    }

    /** For the Scan app line: "✉️ Email to STAR in 15 min". */
    public static function pendingFor(int $invoiceId): ?string
    {
        if (! static::ready()) {
            return null;
        }
        $e = DamageEmail::where('invoice_id', $invoiceId)->whereIn('state', ['hold', 'check'])->where('created_at', '>=', now()->subDay())->latest('id')->first();
        if (! $e) {
            return null;
        }
        $who = $e->consolidator_id ? (string) Consolidator::whereKey($e->consolidator_id)->value('company_name') : 'the consolidator';
        if ($e->state === 'check') {
            return '✉️ Email to '.$who.' after the office checks';
        }
        $min = max(1, (int) ceil(now()->diffInSeconds($e->send_after, false) / 60));

        return '✉️ Email to '.$who.' in '.$min.' min';
    }
}
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- app/Support/Maps/Barangays.php
mkdir -p 'app/Support/Maps'
cat > 'app/Support/Maps/Barangays.php' <<'DISPATCH_FILE_END_9'
<?php

namespace App\Support\Maps;

use App\Models\AppSetting;
use App\Models\Invoice;
use App\Models\Maps\BarangayFill;
use App\Models\Maps\ReceiverPlace;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Ai\Ai;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;
use Throwable;

/**
 * Missing barangay: filled in from (1) the same receiver before, (2) the map, (3) driver GPS,
 * (4) the AI reading the address. The manifest address itself is never changed.
 */
class Barangays
{
    /** Settings → AI → AI address cleaning: key => [default, icon, title, what it does, new]. */
    public const OPTIONS = [
        'clean' => [true, '🧹', 'Clean messy addresses for the map', 'What it does today: “Lapu2” → Lapu-Lapu City, “Brgy” → Barangay', false],
        'fill' => [true, '📍', 'Fill in a missing barangay', 'Picks only from the real barangays of that city, never a made-up name', true],
        'landmarks' => [true, '🏬', 'Use landmarks and subdivisions as clues', '“near SM Marilao”, “Villa Arcadia Subd.” help find the barangay (kept for the driver too)', true],
        'early' => [true, '⏱', 'Run right after the manifest is read', 'So the barangay is ready before the AI trip helper plans (before: only when the trip is mapped)', true],
        'remember' => [true, '🧠', 'Remember it for the receiver', 'Same phone or name and street next time: no AI needed, no cost', true],
        'check' => [true, '✅', 'Send unsure ones to Addresses to check', 'The office clicks ✓ OK or Change; everything else is used by itself', true],
    ];

    public const LEVELS = [90 => 'Very sure (90%)', 75 => 'Sure (75%)', 60 => 'Fairly sure (60%)'];

    public const SOURCES = ['same' => 'Same receiver', 'map' => 'Map', 'driver' => 'Driver GPS', 'ai' => 'AI guess', 'office' => 'Checked by the office'];

    public static function ready(): bool
    {
        return Schema::hasTable('barangay_fills');
    }

    public static function on(string $option): bool
    {
        return (bool) AppSetting::get('addr.'.$option, self::OPTIONS[$option][0] ?? false);
    }

    public static function level(): int
    {
        $l = (int) AppSetting::get('addr.level', 75);

        return array_key_exists($l, self::LEVELS) ? $l : 75;
    }

    /** The barangay to use for a box: the manifest's, else the one filled in (sure or checked). */
    public static function of(?Invoice $i): ?string
    {
        if (! $i) {
            return null;
        }
        $own = Str::squish((string) $i->receiver_barangay);
        if ($own !== '' && ! static::blankish($own)) {
            return $own;
        }
        if (! static::ready()) {
            return null;
        }
        $fill = $i->relationLoaded('barangayFill') ? $i->barangayFill : \App\Support\Speed\Memo::get('barangay_fills:of', (int) $i->id, fn () => $i->barangayFill()->first()); // Part 153

        return $fill?->isUsed() ? $fill->barangay : null;
    }

    /** Small note for a trip stop: where the barangay came from, or that there is none. */
    public static function note(?Invoice $i): ?string
    {
        if (! $i || (Str::squish((string) $i->receiver_barangay) !== '' && ! static::blankish($i->receiver_barangay))) {
            return null;
        }
        $fill = static::ready() ? ($i->relationLoaded('barangayFill') ? $i->barangayFill : $i->barangayFill()->first()) : null;

        return match (true) {
            $fill?->status === 'checked' => 'checked',
            $fill?->status === 'used' => $fill->source === 'ai' ? 'AI' : (self::SOURCES[$fill->source] ?? 'filled'),
            $fill?->status === 'check' => 'AI guess, not checked',
            default => 'no barangay',
        };
    }

    /** "N/A", "-", "none" count as no barangay. */
    public static function blankish(?string $v): bool
    {
        return in_array(Str::lower(trim((string) $v, " .-")), ['', 'na', 'n/a', 'none', 'null', '0', 'x'], true);
    }

    public static function cityKey(?string $city): string
    {
        $c = Str::lower(Str::squish(preg_replace('/[^\pL\pN ]+/u', ' ', (string) $city)));
        $c = preg_replace('/^(city of|municipality of) /', '', $c);

        return trim(preg_replace('/ city$/', '', $c));
    }

    /** "Brgy. Sto. Niño" and "santo nino" compare the same. */
    public static function nameKey(?string $b): string
    {
        $b = Str::lower(Str::ascii(Str::squish((string) $b)));
        $b = preg_replace('/\b(brgy|bgy|barangay|brg)\b\.?/', '', $b);
        $b = preg_replace(['/\bsto\b\.?/', '/\bsta\b\.?/', '/\bpob\b\.?/', '/\bsn\b\.?/'], ['santo', 'santa', 'poblacion', 'san'], $b);

        return trim(preg_replace('/[^a-z0-9]+/', ' ', $b));
    }

    /** @return list<string> keys for the same receiver: phone, and name + street */
    public static function receiverKeys(Invoice $i): array
    {
        $keys = [];
        $phone = substr(preg_replace('/\D+/', '', (string) $i->receiver_mobile_no), -10);
        if (strlen($phone) >= 9) {
            $keys[] = 'p'.$phone;
        }
        $name = Str::lower(Str::squish($i->receiver_name.'|'.$i->receiver_address));
        if (strlen($name) > 3) {
            $keys[] = 'n'.md5($name.'|'.static::cityKey($i->receiver_city));
        }

        return $keys;
    }

    /** Real barangays of a city: the ones in your own manifests and the ones already checked. */
    public static function known(?string $city): array
    {
        $ck = static::cityKey($city);
        if ($ck === '') {
            return [];
        }

        return Cache::remember('brgy.known.'.md5($ck), 600, function () use ($ck) {
            $core = Str::before($ck, ' ') ?: $ck;
            $names = DB::table('invoices')->where('receiver_city', 'like', '%'.$core.'%')->where('receiver_barangay', '!=', '')
                ->select('receiver_city', 'receiver_barangay')->distinct()->limit(4000)->get()
                ->filter(fn ($r) => static::cityKey($r->receiver_city) === $ck)->pluck('receiver_barangay');
            if (Schema::hasTable('receiver_places')) {
                $names = $names->merge(ReceiverPlace::where('city_key', $ck)->whereNotNull('barangay')->pluck('barangay'));
            }

            return $names->map(fn ($n) => Str::title(Str::squish($n)))->reject(fn ($n) => static::blankish($n))
                ->unique(fn ($n) => static::nameKey($n))->sort()->values()->take(400)->all();
        });
    }

    /** The known barangay this name means, or null. */
    public static function match(?string $name, array $known): ?string
    {
        $k = static::nameKey($name);
        if ($k === '') {
            return null;
        }
        $best = null;
        $score = 0;
        foreach ($known as $b) {
            $bk = static::nameKey($b);
            if ($bk === $k) {
                return $b;
            }
            similar_text($bk, $k, $pct);
            if ($pct > $score) {
                [$best, $score] = [$b, $pct];
            }
        }

        return $score >= 88 ? $best : null;
    }

    /** A new box with no barangay: queue it (no map or AI call here). */
    public static function queue(Invoice $i): void
    {
        try {
            if (! static::ready() || ! static::on('fill') || ! static::blankish($i->receiver_barangay)) {
                return;
            }
            BarangayFill::firstOrCreate(['invoice_id' => $i->id], ['container_id' => $i->container_id, 'status' => 'pending']);
        } catch (Throwable $e) {
            report($e);
        }
    }

    /** Boxes not delivered yet with no barangay and no row: queue them. */
    public static function scan(int $limit = 3000): int
    {
        if (! static::ready() || ! static::on('fill')) {
            return 0;
        }
        $rows = DB::table('invoices as i')->leftJoin('barangay_fills as f', 'f.invoice_id', '=', 'i.id')
            ->whereNull('f.id')->where('i.is_delivered', false)
            ->where(fn ($q) => $q->whereNull('i.receiver_barangay')->orWhereIn(DB::raw('lower(trim(i.receiver_barangay))'), ['', 'na', 'n/a', 'none', '-', 'null']))
            ->limit($limit)->get(['i.id', 'i.container_id']);
        $now = now();
        foreach ($rows->chunk(500) as $chunk) {
            BarangayFill::insertOrIgnore($chunk->map(fn ($r) => ['invoice_id' => $r->id, 'container_id' => $r->container_id, 'status' => 'pending', 'created_at' => $now, 'updated_at' => $now])->all());
        }

        return $rows->count();
    }

    /** Fill in the waiting ones. $maps = most map lookups, AI is asked in batches. */
    public static function work(int $limit = 60, int $maps = 30, ?Collection $only = null): array
    {
        if (! static::ready() || ! static::on('fill')) {
            return ['done' => 0, 'ai' => 0];
        }
        $fills = $only ?? BarangayFill::with('invoice')->where('status', 'pending')->where('tries', '<', 3)->oldest('id')->limit($limit)->get();
        $askAi = [];
        $done = 0;
        foreach ($fills as $f) {
            if (! $f->invoice || ! static::blankish($f->invoice->receiver_barangay)) {
                $f->delete();

                continue;
            }
            $f->tries++;
            $r = static::cheap($f->invoice, $maps);
            if ($r) {
                static::apply($f, $r);
                $done++;
            } else {
                $askAi[] = $f;
            }
        }
        $ai = 0;
        if ($askAi) {
            $results = static::canAskAi() ? static::askAi(collect($askAi)->map->invoice->all()) : [];
            foreach ($askAi as $n => $f) {
                $r = $results[$n] ?? null;
                static::apply($f, $r ?? ['barangay' => null, 'source' => null, 'confidence' => 0, 'clue' => static::canAskAi() ? 'The AI found no barangay clue' : 'Only the city is written', 'clues' => [], 'candidates' => []]);
                $ai += $r ? 1 : 0;
                $done++;
            }
        }

        return ['done' => $done, 'ai' => $ai];
    }

    public static function canAskAi(): bool
    {
        return Ai::enabled('addresses') && ! Ai::overLimit();
    }

    /**
     * Steps 1–3, no AI: same receiver before, the map, driver GPS nearby.
     *
     * @return array{barangay: string, source: string, confidence: int, clue: string, clues: array, candidates: array, lat?: float, lng?: float}|null
     */
    public static function cheap(Invoice $i, int &$maps = 0): ?array
    {
        $ck = static::cityKey($i->receiver_city);
        $known = static::known($i->receiver_city);

        // 1 · same receiver before
        if (static::on('remember')) {
            $keys = static::receiverKeys($i);
            $p = $keys ? ReceiverPlace::whereIn('key', $keys)->where('city_key', $ck)->whereNotNull('barangay')->latest('updated_at')->first() : null;
            if ($p) {
                return static::hit($p->barangay, 'same', 100, 'Same receiver'.($p->confirmed_at ? ', '.$p->confirmed_at->format('M j') : ''));
            }
        }
        $phone = substr(preg_replace('/\D+/', '', (string) $i->receiver_mobile_no), -10);
        if (strlen($phone) >= 9) {
            $before = Invoice::where('id', '!=', $i->id)->where('receiver_mobile_no', 'like', '%'.substr($phone, -4))->where('receiver_barangay', '!=', '')
                ->latest('id')->limit(200)->get(['id', 'receiver_mobile_no', 'receiver_city', 'receiver_barangay', 'created_at'])
                ->first(fn ($o) => substr(preg_replace('/\D+/', '', (string) $o->receiver_mobile_no), -10) === $phone
                    && static::cityKey($o->receiver_city) === $ck && ! static::blankish($o->receiver_barangay));
            if ($before) {
                return static::hit(Str::title(Str::squish($before->receiver_barangay)), 'same', 100, 'Same receiver, '.Carbon::parse($before->created_at)->format('M j').' box');
            }
        }

        // 2 · the map (the address is looked up once and saved; the trip map uses the same lookup)
        $place = null;
        if (MapSettings::provider() !== 'none' && $maps > 0) {
            $maps--;
            try {
                $place = Geocoder::find(TripSorter::address($i));
            } catch (Throwable $e) {
                report($e);
            }
            if ($place && filled($place->barangay ?? null)) {
                $name = static::match($place->barangay, $known) ?? Str::title($place->barangay);

                return static::hit($name, 'map', 95, 'Map found the address', $place->lat, $place->lng);
            }
        }

        // 3 · driver GPS: a receiver delivered next to this pin
        if ($place?->hasPin()) {
            $near = ReceiverPlace::where('city_key', $ck)->whereNotNull('barangay')->whereNotNull('lat')
                ->whereBetween('lat', [$place->lat - 0.004, $place->lat + 0.004])->whereBetween('lng', [$place->lng - 0.004, $place->lng + 0.004])
                ->get()->map(fn ($p) => [$p, static::meters($place->lat, $place->lng, $p->lat, $p->lng)])
                ->filter(fn ($x) => $x[1] <= 300)->sortBy(fn ($x) => $x[1])->first();
            if ($near) {
                return static::hit($near[0]->barangay, 'driver', 90, 'Driver GPS'.($near[0]->confirmed_at ? ', '.$near[0]->confirmed_at->format('M j') : '').' · '.round($near[1]).' m away', $place->lat, $place->lng);
            }
        }

        return null;
    }

    protected static function hit(string $b, string $source, int $conf, string $why, ?float $lat = null, ?float $lng = null): array
    {
        return ['barangay' => $b, 'source' => $source, 'confidence' => $conf, 'clue' => $why, 'clues' => [], 'candidates' => [['name' => $b, 'pct' => $conf, 'why' => $why]], 'lat' => $lat, 'lng' => $lng];
    }

    /**
     * Step 4: the AI reads the addresses (address and city only, never the name or phone).
     *
     * @param  list<Invoice>  $invoices
     * @return array<int, array> results by the same index
     */
    public static function askAi(array $invoices): array
    {
        $out = [];
        foreach (array_chunk($invoices, 15, true) as $chunk) {
            $items = [];
            foreach ($chunk as $n => $i) {
                $address = static::on('landmarks') ? $i->receiver_address : static::withoutNotes($i->receiver_address);
                $items[] = ['i' => $n, 'address' => Str::limit(Str::squish((string) $address), 300, ''), 'city' => Str::squish($i->receiver_city.', '.$i->receiver_province, ', '), 'barangays' => static::known($i->receiver_city)];
            }
            try {
                $res = Ai::json('addresses',
                    'You find the barangay of Philippine delivery addresses whose barangay is missing. For each item, use the clues in the address '
                    .'(subdivision, street, purok, landmark like a mall or school, short forms like "Brgy SJ" or "Pob.") and pick the barangay from that item\'s "barangays" list. '
                    .'Never answer a name that is not in the list; if the list is empty, answer only a barangay that is written in the address. If there is no real clue, answer null. '
                    .'Give how sure you are (0-100), one short reason, the exact words from the address you used, and up to 3 candidates. '
                    .'Answer as {"items":[{"i":0,"barangay":"..." or null,"confidence":0,"why":"...","clues":[{"text":"words from the address","kind":"subdivision|landmark|street|short form"}],"candidates":[{"name":"...","pct":0,"why":"..."}]}]}',
                    json_encode($items, JSON_UNESCAPED_UNICODE), 'fast', 2500);
            } catch (Throwable $e) {
                report($e);

                continue;
            }
            foreach ($res['items'] ?? [] as $row) {
                $n = $row['i'] ?? null;
                if (! array_key_exists($n, $chunk)) {
                    continue;
                }
                $known = static::known($chunk[$n]->receiver_city);
                $pick = fn ($name) => $known ? static::match($name, $known) : (filled($name) && str_contains(static::nameKey($chunk[$n]->receiver_address), static::nameKey($name)) ? Str::title($name) : null);
                $b = $pick($row['barangay'] ?? null);
                $cands = collect($row['candidates'] ?? [])->map(fn ($c) => ['name' => $pick($c['name'] ?? null), 'pct' => max(0, min(100, (int) ($c['pct'] ?? 0))), 'why' => Str::limit((string) ($c['why'] ?? ''), 120)])
                    ->filter(fn ($c) => $c['name'])->unique('name')->take(3)->values()->all();
                $out[$n] = [
                    'barangay' => $b, 'source' => 'ai', 'confidence' => $b ? max(0, min(100, (int) ($row['confidence'] ?? 0))) : 0,
                    'clue' => Str::limit((string) ($row['why'] ?? ''), 280), 'candidates' => $cands,
                    'clues' => collect($row['clues'] ?? [])->map(fn ($c) => ['text' => Str::limit((string) ($c['text'] ?? ''), 80, ''), 'kind' => Str::limit((string) ($c['kind'] ?? 'clue'), 20, '')])
                        ->filter(fn ($c) => $c['text'] !== '' && Str::contains(Str::lower($chunk[$n]->receiver_address), Str::lower($c['text'])))->take(4)->values()->all(),
                ];
            }
        }

        return $out;
    }

    protected static function withoutNotes(?string $a): string
    {
        return trim(preg_replace('/\b(near|beside|in front of|across|tapat( ng)?|malapit sa|likod ng)\b[^,]*/i', '', (string) $a), ' ,');
    }

    /** Save a result: sure ones are used, unsure ones go to Addresses to check. */
    public static function apply(BarangayFill $f, array $r): void
    {
        $b = $r['barangay'] ?? null;
        $conf = (int) ($r['confidence'] ?? 0);
        $status = match (true) {
            ! $b => 'none',
            ($r['source'] ?? null) !== 'ai' || $conf >= static::level() => 'used',
            static::on('check') => 'check',
            default => 'none',
        };
        $f->fill(['barangay' => $b, 'source' => $r['source'] ?? null, 'confidence' => $conf, 'clue' => $r['clue'] ?? null,
            'clues' => $r['clues'] ?? [], 'candidates' => $r['candidates'] ?? [], 'status' => $status])->save();
        if ($status === 'used' && ($r['source'] ?? null) !== 'same') {
            static::remember($f->invoice, $b, $r['source'], $r['lat'] ?? null, $r['lng'] ?? null, false);
        }
    }

    /** The office picks the barangay (✓ OK or Change). Also for the receiver's other boxes when asked. */
    public static function confirm(BarangayFill $f, string $barangay, ?User $by = null, bool $sameReceiver = true): int
    {
        $n = 0;
        $fills = collect([$f]);
        if ($sameReceiver && $f->invoice) {
            $keys = TripPlannerKey::of($f->invoice);
            $fills = $fills->merge(BarangayFill::with('invoice')->where('id', '!=', $f->id)->whereIn('status', ['pending', 'check', 'none', 'used'])
                ->whereHas('invoice', fn ($q) => $q->where('is_delivered', false)->where('set_key', $f->invoice->set_key))->get()
                ->filter(fn ($o) => $o->invoice && TripPlannerKey::of($o->invoice) === $keys));
        }
        foreach ($fills as $x) {
            $x->fill(['barangay' => $barangay, 'status' => 'checked', 'source' => $x->id === $f->id && $x->barangay === $barangay ? $x->source : 'office',
                'checked_by' => $by?->id, 'checked_at' => now()])->save();
            $n++;
        }
        if ($f->invoice) {
            static::remember($f->invoice, $barangay, 'office', null, null, true);
        }

        return $n;
    }

    public static function remember(?Invoice $i, ?string $barangay, ?string $source, ?float $lat = null, ?float $lng = null, bool $confirmed = false): void
    {
        if (! $i || ! static::on('remember') || ! Schema::hasTable('receiver_places')) {
            return;
        }
        foreach (static::receiverKeys($i) as $key) {
            $p = ReceiverPlace::firstOrNew(['key' => $key]);
            $p->city_key = static::cityKey($i->receiver_city);
            if ($barangay) {
                $p->barangay = $barangay;
                $p->source = $source;
            }
            if ($lat !== null && $lng !== null) {
                [$p->lat, $p->lng] = [$lat, $lng];
            }
            if ($confirmed) {
                $p->confirmed_at = now();
            }
            $p->save();
        }
        Cache::forget('brgy.known.'.md5(static::cityKey($i->receiver_city)));
    }

    /** Delivered: the driver's phone was here, so this receiver's place is known for next time. */
    public static function learnFromDelivery(Tripinvoice $t): void
    {
        try {
            if (! static::ready() || ! Schema::hasTable('truck_positions') || ! $t->delivered_at) {
                return;
            }
            $i = $t->invdata;
            $pos = DB::table('truck_positions')->where('deliverylog_id', $t->deliverylog_id)
                ->whereBetween('recorded_at', [$t->delivered_at->copy()->subMinutes(10), $t->delivered_at->copy()->addMinutes(10)])->get()
                ->sortBy(fn ($p) => abs(Carbon::parse($p->recorded_at)->diffInSeconds($t->delivered_at)))->first();
            if ($i && $pos) {
                static::remember($i, static::of($i), 'driver', (float) $pos->lat, (float) $pos->lng, true);
            }
        } catch (Throwable $e) {
            report($e);
        }
    }

    public static function meters(float $aLat, float $aLng, float $bLat, float $bLng): float
    {
        $r = 6371000;
        $dLat = deg2rad($bLat - $aLat);
        $dLng = deg2rad($bLng - $aLng);
        $h = sin($dLat / 2) ** 2 + cos(deg2rad($aLat)) * cos(deg2rad($bLat)) * sin($dLng / 2) ** 2;

        return 2 * $r * asin(min(1, sqrt($h)));
    }

    /** Boxes this panel may see (admin: all; warehouse: its own; partner hub: boxes coming to it). */
    public static function scope(Builder $q, ?User $user, ?string $panel): Builder
    {
        $q->whereHas('invoice', fn ($i) => $i->where('is_delivered', false));
        if (! $user || $panel === 'admin') {
            return $q;
        }
        if ($panel === 'warehouse') {
            return $q->whereHas('invoice', fn ($i) => $i->where('warehouse_id', $user->warehouse_id));
        }
        $hub = (int) $user->logistichub_id;

        return $q->whereHas('invoice', fn ($i) => $i->whereExists(fn ($e) => $e->from('tripinvoices as h')->whereColumn('h.invoice_id', 'invoices.id')->where('h.logistichub_id', $hub)));
    }

    /** Try an address without saving a box (Settings → AI → Try it). */
    public static function tryOne(string $address, string $city, string $province = ''): array
    {
        $i = new Invoice(['receiver_address' => $address, 'receiver_city' => $city, 'receiver_province' => $province, 'receiver_barangay' => '', 'receiver_name' => '', 'receiver_mobile_no' => '']);
        $i->id = 0;
        $clean = null;
        if (static::on('clean') && Ai::enabled('addresses')) {
            $place = Geocoder::place(TripSorter::address($i));
            if (! $place->clean) {
                AddressCleaner::clean(collect([$place]));
            }
            $clean = $place->clean;
        }
        $maps = 1;
        $r = static::cheap($i, $maps) ?? (static::canAskAi() ? (static::askAi([$i])[0] ?? null) : null);
        $r ??= ['barangay' => null, 'source' => null, 'confidence' => 0, 'clue' => static::canAskAi() ? 'No barangay clue' : 'The AI is off', 'clues' => [], 'candidates' => []];
        $r['clean'] = $clean ?? TripSorter::address($i);
        $r['status'] = match (true) {
            ! $r['barangay'] => 'none',
            $r['source'] !== 'ai' || $r['confidence'] >= static::level() => 'used',
            static::on('check') => 'check',
            default => 'none',
        };

        return $r;
    }

    /** This month on the settings page. */
    public static function month(): array
    {
        $from = today()->startOfMonth();
        $fills = static::ready() ? BarangayFill::where('updated_at', '>=', $from) : null;

        return [
            'cleaned' => Schema::hasTable('geo_places') ? DB::table('geo_places')->whereNotNull('clean')->where('updated_at', '>=', $from)->count() : 0,
            'filled' => $fills ? (clone $fills)->whereIn('status', ['used', 'checked'])->count() : 0,
            'check' => $fills ? (clone $fills)->where('status', 'check')->count() : 0,
            'cost' => Schema::hasTable('ai_usage') ? (float) DB::table('ai_usage')->where('feature', 'addresses')->where('created_at', '>=', $from)->sum('cost') : 0.0,
        ];
    }
}
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- app/Support/Photos/Storage/PhotoStore.php
mkdir -p 'app/Support/Photos/Storage'
cat > 'app/Support/Photos/Storage/PhotoStore.php' <<'DISPATCH_FILE_END_10'
<?php

namespace App\Support\Photos\Storage;

use App\Models\AppSetting;
use App\Models\Photos\PhotoFile;
use App\Models\Photos\StorageBucket;
use Illuminate\Contracts\Filesystem\Filesystem;
use Illuminate\Filesystem\FilesystemAdapter;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * Settings → Photo storage. Every photo of every app (scan app, driver app, panels) is saved
 * where "New photos go to" points: this server, the Temporary bucket or the Real bucket.
 * Each photo that is not on the server has a row in photo_files saying where it is, so old
 * photos keep opening after a switch. Links to bucket photos are made when a page shows them
 * (temporary links, the buckets stay private).
 */
class PhotoStore
{
    public const PLACES = ['server' => 'This server', 'tmp' => 'Temporary bucket', 'real' => 'Real bucket'];

    public const PROVIDERS = ['r2' => 'Cloudflare R2', 's3' => 'Amazon S3', 'other' => 'Other S3-compatible'];

    /** Folders on the public disk that always stay on the server (logos and icons used in PDFs and the app). */
    public const SKIP = ['livewire-tmp', 'filament-exports', 'filament-imports', 'exports', 'imports', 'brand', 'favicon', 'logo',
        'consolidatorlogo', 'help', 'icons', 'pwa', 'invoiceissue-attachments', 'email-attachments'];

    /** Tests: buckets are folders on the disk instead of R2. */
    public static bool $fake = false;

    protected static array $memo = [];

    protected static ?\WeakReference $memoApp = null; // Part 153: an object id can be reused by the next request

    protected static function memo(): array
    {
        if (static::$memoApp?->get() !== app()) {
            static::$memoApp = \WeakReference::create(app());
            static::$memo = [];
        }

        return static::$memo;
    }

    public static function forgetMemo(): void
    {
        static::$memo = [];
        Cache::forget('photo_files.any');
    }

    public static function ready(): bool
    {
        static::memo();

        return static::$memo['ready'] ??= Schema::hasTable('photo_files') && Schema::hasTable('storage_buckets');
    }

    /** The S3 driver (composer require league/flysystem-aws-s3-v3). */
    public static function driverReady(): bool
    {
        return static::$fake || class_exists(\League\Flysystem\AwsS3V3\AwsS3V3Adapter::class);
    }

    public static function target(): string
    {
        $t = (string) AppSetting::get('photos.target', 'server');

        return isset(static::PLACES[$t]) ? $t : 'server';
    }

    public static function setTarget(string $place): void
    {
        AppSetting::put('photos.target', $place);
    }

    public static function bucket(string $slot): StorageBucket
    {
        static::memo();
        if (! static::ready()) {
            return new StorageBucket(['slot' => $slot, 'provider' => 'r2']);
        }

        return static::$memo['bucket'][$slot] ??= StorageBucket::firstOrNew(['slot' => $slot], ['provider' => 'r2']);
    }

    /** A bucket new photos can go to: set, tested, not turned off, and the driver is there. */
    public static function usable(string $slot): bool
    {
        if ($slot === 'server') {
            return true;
        }
        $b = static::bucket($slot);

        return static::driverReady() && $b->exists && $b->isSet() && $b->test_ok && ! $b->is_off;
    }

    /** A bucket photos can be read from (turned off still reads, so nothing breaks). */
    public static function readable(string $slot): bool
    {
        $b = static::bucket($slot);

        return static::driverReady() && $b->exists && $b->isSet();
    }

    public static function config(StorageBucket $b): array
    {
        if (static::$fake) {
            return ['driver' => 'local', 'root' => storage_path('framework/testing/buckets/'.$b->slot.'-'.($b->bucket ?: 'x')), 'throw' => true];
        }

        return array_filter([
            'driver' => 's3',
            'key' => trim((string) $b->access_key),
            'secret' => trim((string) $b->secret),
            'region' => $b->provider === 'r2' ? 'auto' : (trim((string) $b->region) ?: 'us-east-1'),
            'bucket' => trim((string) $b->bucket),
            'endpoint' => $b->endpointUrl(),
            'use_path_style_endpoint' => $b->provider !== 's3',
            'visibility' => 'private',
            'throw' => true,
            // R2 and other S3-compatible stores: only the checksums they need.
            'request_checksum_calculation' => 'when_required',
            'response_checksum_validation' => 'when_required',
        ], fn ($v) => $v !== null && $v !== '');
    }

    /** The bucket as a Laravel disk. */
    public static function fs(string $slot): FilesystemAdapter
    {
        static::memo();
        $b = static::bucket($slot);
        $key = $slot.':'.($b->updated_at?->timestamp ?? 0);

        return static::$memo['fs'][$key] ??= Storage::build(static::config($b));
    }

    /** The disk on this server behind a routed disk (public or box). */
    public static function server(string $disk): Filesystem
    {
        static::memo();

        return static::$memo['server'][$disk] ??= Storage::build(config('filesystems.disks.'.$disk.'.inner') + ['throw' => true]);
    }

    /** The key in the bucket: the same path (old box photos, box-photos/…, under private/). */
    public static function key(string $disk, string $path): string
    {
        $path = ltrim($path, '/');

        return ($disk === 'box' && str_starts_with($path, 'box-photos/') ? 'private/' : '').$path;
    }

    public static function skip(string $disk, string $path): bool
    {
        return $disk === 'public' && in_array(explode('/', ltrim($path, '/'))[0], static::SKIP, true);
    }

    /** Any photo off the server at all? (Before anything moved, nothing is looked up.) */
    public static function any(): bool
    {
        static::memo();

        return static::$memo['any'] ??= static::ready() && Cache::rememberForever('photo_files.any', fn () => PhotoFile::query()->exists());
    }

    public static function placeOf(string $disk, string $path): string
    {
        if (! static::any()) {
            return 'server';
        }
        static::memo();
        $k = $disk.'|'.$path;
        if (! array_key_exists($k, static::$memo['place'] ?? []) && ! array_key_exists($k, static::$memo['dirPlace'] ?? [])) {
            if (static::folderLoaded($disk, $path)) {
                // Part 153: the whole folder is known, so a photo not in it is on the server
                static::$memo['dirPlace'][$k] ??= 'server';
            } else {
                if (count(static::$memo['place'] ?? []) > 5000) {
                    static::$memo['place'] = [];
                }
                static::$memo['place'][$k] = PhotoFile::where('disk', $disk)->where('path', $path)->value('place') ?? 'server';
            }
        }
        $place = static::$memo['place'][$k] ?? static::$memo['dirPlace'][$k];

        return $place === 'server' || ! static::readable($place) ? 'server' : $place;
    }

    /**
     * Part 153: is the photo there, without asking the bucket over the internet? A photo in a bucket was recorded
     * there when it moved, so it counts as there; a photo on the server is checked on the disk (fast).
     */
    public static function quickExists(string $disk, ?string $path): bool
    {
        if (! $path) {
            return false;
        }

        if (! static::any()) {
            return Storage::disk($disk)->exists($path); // nothing moved yet: as before
        }

        return static::placeOf($disk, $path) !== 'server' || static::server($disk)->exists($path);
    }

    /**
     * Part 153: a page that asks for many photos of one folder one by one (Invoice issues asked 852 times)
     * loads the whole folder with one query after 20 questions. A folder with too many photos stays one by one.
     */
    protected static function folderLoaded(string $disk, string $path): bool
    {
        $dir = trim(str_replace('\\', '/', dirname($path)), './');
        $d = $disk.'|'.$dir;
        $state = static::$memo['dirs'][$d] ?? 0;
        if ($state === 'all') {
            return true;
        }
        if ($state === 'big' || $dir === '') {
            return false;
        }
        static::$memo['dirs'][$d] = ++$state;
        if ($state < 20) {
            return false;
        }
        $max = 20000;
        $rows = PhotoFile::where('disk', $disk)->where('path', 'like', addcslashes($dir, '%_\\').'/%')->limit($max + 1)->get(['path', 'place', 'size']);
        if ($rows->count() > $max) {
            static::$memo['dirs'][$d] = 'big';

            return false;
        }
        foreach ($rows as $r) {
            static::$memo['dirPlace'][$disk.'|'.$r->path] = $r->place ?? 'server';
            static::$memo['size'][$disk.'|'.$r->path] ??= $r->size;
        }
        static::$memo['dirs'][$d] = 'all';

        return true;
    }

    /**
     * Part 46: look up where many photos are with one query (a page of photos asked one by one was slow).
     * Also keeps their size, so nobody asks the bucket for it.
     */
    public static function preload(string $disk, array $paths): void
    {
        $paths = array_values(array_unique(array_filter($paths)));
        if ($paths === [] || ! static::any()) {
            return;
        }
        static::memo();
        foreach (array_chunk($paths, 500) as $chunk) {
            $rows = PhotoFile::where('disk', $disk)->whereIn('path', $chunk)->get(['path', 'place', 'size'])->keyBy('path');
            foreach ($chunk as $path) {
                static::$memo['place'][$disk.'|'.$path] = $rows[$path]->place ?? 'server';
                static::$memo['size'][$disk.'|'.$path] = $rows[$path]->size ?? null;
            }
        }
    }

    /** The size kept in photo_files (null when not known). */
    public static function knownSize(string $disk, string $path): ?int
    {
        static::memo();
        if (! array_key_exists($disk.'|'.$path, static::$memo['size'] ?? [])) {
            static::preload($disk, [$path]);
        }
        $v = static::$memo['size'][$disk.'|'.$path] ?? null;

        return $v === null ? null : (int) $v;
    }

    /** Where a new photo goes. */
    public static function targetFor(string $disk, string $path): string
    {
        if (! static::ready() || static::skip($disk, $path)) {
            return 'server';
        }
        $t = static::target();

        return $t !== 'server' && static::usable($t) ? $t : 'server';
    }

    public static function record(string $disk, string $path, string $place, ?int $size = null, ?string $note = null): void
    {
        if (! static::ready()) {
            return;
        }
        static::memo();
        if ($place === 'server' && ! $note) {
            PhotoFile::where('disk', $disk)->where('path', $path)->delete();
        } else {
            PhotoFile::updateOrCreate(['disk' => $disk, 'path' => $path], ['place' => $place, 'size' => $size, 'note' => $note ? Str::limit($note, 150, '') : null]);
            if (! (static::$memo['any'] ?? false)) {
                Cache::forever('photo_files.any', true);
                static::$memo['any'] = true;
            }
        }
        static::$memo['place'][$disk.'|'.$path] = $place;
        unset(static::$memo['dirPlace'][$disk.'|'.$path]);
    }

    public static function forget(string $disk, string $path): void
    {
        if (static::any()) {
            PhotoFile::where('disk', $disk)->where('path', $path)->delete();
            static::$memo['place'][$disk.'|'.$path] = 'server';
            unset(static::$memo['dirPlace'][$disk.'|'.$path]);
        }
    }

    /** A link for a bucket photo: valid for some hours, made again each time a page shows it. */
    public static function link(string $slot, string $key, int $hours = 6): string
    {
        $fs = static::fs($slot);
        if (static::$fake) {
            return url('/photo-storage/fake/'.$slot.'/'.$key);
        }

        return $fs->temporaryUrl($key, now()->addHours($hours));
    }

    /** Upload, read back and delete a small file. */
    public static function test(string $slot): array
    {
        $b = static::bucket($slot);
        if (! static::driverReady()) {
            return [false, 'The S3 driver is not installed yet. On the server run: composer require league/flysystem-aws-s3-v3'];
        }
        if (! $b->isSet()) {
            return [false, 'Put the bucket details first.'];
        }
        static::$memo['fs'] = [];
        $key = 'wmsv2-test/'.Str::uuid().'.txt';
        $body = 'Photo storage test '.now()->toIso8601String();
        try {
            $fs = static::fs($slot);
            $fs->put($key, $body);
            $back = $fs->get($key);
            $fs->delete($key);
            $ok = $back === $body;
            $msg = $ok ? 'Uploaded, read and deleted a test file.' : 'The test file came back different.';
        } catch (\Throwable $e) {
            $ok = false;
            $msg = static::why($e);
        }
        $b->forceFill(['test_ok' => $ok, 'test_message' => Str::limit($msg, 250, ''), 'tested_at' => now()])->save();
        static::$memo['bucket'] = [];

        return [$ok, $msg];
    }

    /** A clear reason from an S3 error. */
    public static function why(\Throwable $e): string
    {
        $all = $e->getMessage().' '.($e->getPrevious()?->getMessage() ?? '');

        return match (true) {
            str_contains($all, 'InvalidAccessKeyId') => 'The Access key ID is wrong.',
            str_contains($all, 'SignatureDoesNotMatch') => 'The Secret access key is wrong.',
            str_contains($all, 'NoSuchBucket') => 'There is no bucket with this name.',
            str_contains($all, 'AccessDenied') || str_contains($all, '403') => 'Access denied: the API token needs Object Read & Write on this bucket.',
            str_contains($all, 'Could not resolve host') || str_contains($all, 'cURL error 6') => 'The Account ID or endpoint is wrong (the address cannot be found).',
            str_contains($all, 'timed out') || str_contains($all, 'cURL error 28') => 'No answer from the bucket (timed out). Try again.',
            default => 'Could not connect: '.Str::limit(trim(preg_replace('/\s+/', ' ', $all)), 160),
        };
    }

    /** Last 7 days: photos saved to a bucket, photos that stayed on the server because the bucket did not answer. */
    public static function stats(): array
    {
        if (! static::ready()) {
            return ['bucket' => 0, 'server' => 0];
        }
        $q = PhotoFile::where('created_at', '>=', now()->subDays(7));

        return ['bucket' => (clone $q)->whereIn('place', ['tmp', 'real'])->count(), 'server' => (clone $q)->where('place', 'server')->whereNotNull('note')->count()];
    }

    public static function countIn(string $place): int
    {
        return static::ready() ? PhotoFile::where('place', $place)->where('disk', '!=', 'old')->count() : 0;
    }

    public static function queueSeen(): ?int
    {
        return Cache::get('photos.queue.seen');
    }

    public static function scheduleSeen(): ?int
    {
        return Cache::get('photos.schedule.seen');
    }

    public static function workerOn(): bool
    {
        return (static::queueSeen() ?? 0) > now()->subMinutes(5)->timestamp;
    }

    public static function schedulerOn(): bool
    {
        return (static::scheduleSeen() ?? 0) > now()->subMinutes(3)->timestamp;
    }
}
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- app/Support/Speed/Memo.php
mkdir -p 'app/Support/Speed'
cat > 'app/Support/Speed/Memo.php' <<'DISPATCH_FILE_END_11'
<?php

namespace App\Support\Speed;

/**
 * Part 153: remember a lookup for one page load (one request, one queue job, one test).
 * A page that asks the same thing for every row then asks the database once.
 * A group is named "table+table:what". Any insert, update or delete on one of its tables (Eloquent or not)
 * forgets the group at once, so a page never shows old data after a change in the same request.
 */
class Memo
{
    protected static array $data = [];

    /** The app (one per request or test) the data belongs to. An object id can be reused, a weak reference cannot. */
    protected static ?\WeakReference $app = null;

    public static function get(string $group, string|int $key, \Closure $load): mixed
    {
        static::fresh();
        if (! array_key_exists($group, static::$data) || ! array_key_exists($key, static::$data[$group])) {
            if (count(static::$data[$group] ?? []) > 5000) {
                static::$data[$group] = [];
            }
            static::$data[$group][$key] = $load();
        }

        return static::$data[$group][$key];
    }

    public static function forget(string ...$groups): void
    {
        static::fresh();
        foreach ($groups as $g) {
            unset(static::$data[$g]);
        }
    }

    public static function flush(): void
    {
        static::$data = [];
    }

    /** Watch every write (AppServiceProvider). */
    public static function watch(): void
    {
        \Illuminate\Support\Facades\DB::listen(function ($q): void {
            if (static::$data === [] || ! preg_match('/^\s*(?:insert\s+(?:ignore\s+)?into|update|delete\s+from|replace\s+into)\s+`?(\w+)`?/i', $q->sql, $m)) {
                return;
            }
            static::forgetTable(strtolower($m[1]));
        });
    }

    public static function forgetTable(string $table): void
    {
        foreach (array_keys(static::$data) as $g) {
            if (in_array($table, explode('+', strstr($g, ':', true) ?: $g), true)) {
                unset(static::$data[$g]);
            }
        }
    }

    protected static function fresh(): void
    {
        $app = app();
        if (static::$app?->get() !== $app) {
            static::$app = \WeakReference::create($app);
            static::$data = [];
        }
    }
}
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- app/Support/TripFlow.php
mkdir -p 'app/Support'
cat > 'app/Support/TripFlow.php' <<'DISPATCH_FILE_END_12'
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
        // Part 153: one look per truck per page (asked 1,152 times on New trip); forgotten when a trip changes
        return $truckId ? \App\Support\Speed\Memo::get('deliverylogs:running', $truckId.'|'.(int) $except, fn () => Deliverylog::where('truck_id', $truckId)->where('is_active', true)
            ->when($except, fn ($q) => $q->whereKeyNot($except))
            ->when(static::queueReady(), fn ($q) => static::notWaiting($q))->oldest('id')->first()) : null;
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
        return static::queueReady() ? \App\Support\Speed\Memo::get('deliverylogs:next', $trip->id, fn () => Deliverylog::where('waits_for', $trip->id)->where('is_active', true)->oldest('id')->first()) : null;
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
        $before = TripCrew::where('deliverylog_id', $trip->id)->pluck('user_id')->map(fn ($i) => (int) $i)->all(); // Part 115: Activity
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
        \App\Support\Activity\Activity::crew($trip, $before, $userIds, $reason); // Part 115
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
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- app/Support/Trips/CityTrips.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/CityTrips.php' <<'DISPATCH_FILE_END_13'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\TripCity;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Ai\Ai;
use App\Support\Ai\AiUnavailable;
use App\Support\Ai\TripPlanner;
use App\Support\Hubs\HubAreas;
use App\Support\Maps\Barangays;
use App\Support\Rentals;
use App\Support\TripFlow;
use App\Support\TruckSpace;
use App\Support\Warehouses\Coverage;
use Filament\Facades\Filament;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Trips by city: nearby cities of one province fill one truck. A trip keeps its cities;
 * waiting boxes of those cities join when they are scanned onto the truck.
 */
class CityTrips
{
    public const DEFAULT_CAPACITY = 50;

    /** $atHub: a partner hub plans its own trips (boxes that arrived at the hub; added at Create). */
    public function __construct(public readonly User $user, public readonly bool $atHub = false) {}

    public static function ready(): bool
    {
        static $ready = null;

        return $ready ??= Schema::hasTable('trip_cities');
    }

    public static function isCityTrip(?Deliverylog $trip): bool
    {
        return $trip && static::ready() && TripCity::where('deliverylog_id', $trip->id)->exists();
    }

    /** Kept for this request: Plan trips asks for the same lists many times in one click. */
    protected ?TripPlanner $plannerMemo = null;

    protected ?Collection $placesMemo = null;

    protected ?array $coveredMemo = null;

    protected ?Collection $trucksMemo = null;

    protected function planner(): TripPlanner
    {
        return $this->plannerMemo ??= new TripPlanner($this->user, $this->atHub ? 'hub' : 'delivery');
    }

    /**
     * Waiting boxes by city: [key, province, city, boxes, space, receivers, biggest, days, prio, retry].
     */
    public function places(): Collection
    {
        return $this->placesMemo ??= $this->freshPlaces();
    }

    /** How these trips are made (Delivery trips › Made by): ['ai' => bool, 'instruction' => what was typed, 'reason' => why the plan was changed]. */
    public array $made = [];

    /** made_by / made_note of one planned trip. */
    protected function madeFields(array $t, string $default = 'plan'): array
    {
        if (! Schema::hasColumn('deliverylogs', 'made_by')) {
            return [];
        }
        if (! empty($t['changed'])) {
            return ['made_by' => 'changed', 'made_note' => Str::limit(trim(($t['changedNote'] ?? 'changed').(! empty($this->made['reason']) ? '. Reason: '.$this->made['reason'] : '')), 295, '')];
        }
        if (! empty($this->made['ai']) && filled($this->made['instruction'] ?? null)) {
            return ['made_by' => 'ai', 'made_note' => Str::limit((string) $this->made['instruction'], 295, '')];
        }

        return ['made_by' => $default, 'made_note' => null];
    }

    /** Cities of a hub's area delivered direct instead (keys "hubId|province|city"), set by Plan trips. */
    public array $direct = [];

    protected function isDirect(array $u): bool
    {
        if ($this->atHub) {
            // at a hub: only the boxes of its own area (a box of another hub came by mistake)
            return ! $u['hub'] || (int) $u['hub'] === (int) $this->user->logistichub_id;
        }

        return ! $u['hub'] || in_array($u['hub'].'|'.Str::lower($u['province']).'|'.Barangays::cityKey($u['city']), $this->direct, true);
    }

    /** Waiting boxes (one unit per receiver) this hub delivers itself. */
    public function waitingUnits(): Collection
    {
        return $this->planner()->units()->map(fn ($u) => $u + ['hub' => null])->filter(fn ($u) => $this->isDirect($u))->values();
    }

    /**
     * Put the waiting boxes of the trip's cities on it (board 45): urgent first, combos whole, up to the truck's space.
     * $hubId: boxes a partner hub delivers (a trip to that hub).
     */
    protected function fillTrip(Deliverylog $trip, array $cityKeys, float $cap, ?int $hubId = null): int
    {
        $keys = array_flip($cityKeys);
        $units = ($hubId ? $this->planner()->units()->filter(fn ($u) => (int) ($u['hub'] ?? 0) === $hubId) : $this->waitingUnits())
            ->filter(fn ($u) => isset($keys[TripFill::cityKey($u['province'], $u['city'])]));
        // boxes put on an earlier trip of this Create are not waiting any more
        $free = Invoice::whereIn('id', $units->flatMap(fn ($u) => $u['ids']))->where('is_assigned', false)->pluck('id')->flip();
        $units = $units->map(fn ($u) => ['ids' => array_values(array_filter($u['ids'], fn ($id) => isset($free[$id])))] + $u)
            ->filter(fn ($u) => $u['ids'])->map(fn ($u) => count($u['ids']) === $u['n'] ? $u : ['n' => count($u['ids']), 'space' => $u['space'] * count($u['ids']) / max(1, $u['n'])] + $u);
        [$picked] = TripFill::pick(TripFill::combos($units), $cap);

        return TripFill::addInvoices($trip, $picked);
    }

    /** Days a box has waited, per box id. */
    protected ?Collection $sinceMemo = null;

    protected function daysOf(array $u): int
    {
        if (! $this->sinceMemo) {
            $ids = $this->planner()->units()->flatMap(fn ($x) => $x['ids']);
            $this->sinceMemo = $ids->isEmpty() ? collect() : ($this->atHub
                ? Tripinvoice::whereIn('id', $ids)->get(['id', 'created_at'])->mapWithKeys(fn ($t) => [$t->id => $t->created_at])
                : Invoice::whereIn('id', $ids)->get(['id', 'verified_at', 'created_at'])->mapWithKeys(fn ($i) => [$i->id => $i->verified_at ?? $i->created_at]));
        }

        return (int) (collect($u['ids'])->map(fn ($id) => $this->sinceMemo[$id] ?? null)->filter()->map(fn ($d) => (int) floor(Carbon::parse($d)->diffInHours(now()) / 24))->max() ?? 0);
    }

    protected function freshPlaces(): Collection
    {
        // only the boxes the warehouse delivers direct; a hub's boxes are planned in "To hubs"
        $units = $this->planner()->units()->map(fn ($u) => $u + ['hub' => null])->filter(fn ($u) => $this->isDirect($u));
        $days = fn ($u) => $this->daysOf($u);

        return $units->groupBy(fn ($u) => Str::lower($u['province']).'|'.Barangays::cityKey($u['city']))->map(fn ($g, $k) => [
            'key' => $k, 'province' => $g->first()['province'], 'city' => $g->first()['city'],
            'boxes' => $g->sum('n'), 'space' => (int) ceil($g->sum('space')), 'receivers' => $g->count(), 'biggest' => (int) ceil($g->max('space')),
            'days' => (int) $g->map($days)->max(), 'prio' => $g->sum('prio'), 'retry' => $g->sum('retry'),
            'unclear' => $g->first()['city'] === 'No city',
            'via' => $this->atHub ? [] : $g->pluck('hub')->filter()->unique()->values()->all(),
        ])->values();
    }

    /**
     * Boxes a partner hub delivers, by hub and city.
     *
     * @return Collection<int, array{hub: int, name: string, boxes: int, space: int, days: int, prio: int, cities: Collection}>
     */
    public function hubPlaces(): Collection
    {
        if ($this->atHub) {
            return collect();
        }
        $units = $this->planner()->units()->map(fn ($u) => $u + ['hub' => null])->reject(fn ($u) => $this->isDirect($u));
        $names = Logistichub::whereIn('id', $units->pluck('hub')->unique())->pluck('hub_name', 'id');

        return $units->groupBy('hub')->map(function ($g, $hub) use ($names) {
            $cities = $g->groupBy(fn ($u) => Str::lower($u['province']).'|'.Barangays::cityKey($u['city']))->map(fn ($c, $k) => [
                'key' => $k, 'province' => $c->first()['province'], 'city' => $c->first()['city'], 'boxes' => $c->sum('n'),
                'space' => (int) ceil($c->sum('space')), 'days' => (int) $c->map(fn ($u) => $this->daysOf($u))->max(), 'prio' => $c->sum('prio') + $c->sum('retry'),
            ])->sortBy(fn ($c) => [-$c['prio'], -$c['days'], -$c['boxes']])->values();

            return ['hub' => (int) $hub, 'name' => (string) ($names[$hub] ?? 'Hub #'.$hub), 'boxes' => $cities->sum('boxes'), 'space' => $cities->sum('space'),
                'days' => (int) $cities->max('days'), 'prio' => $cities->sum('prio'), 'cities' => $cities];
        })->sortBy(fn ($h) => [-$h['prio'], -$h['days'], -$h['boxes']])->values();
    }

    /** Boxes for a hub still on the way (in containers not unloaded yet), for "wait for the next container". */
    public function comingFor(int $hubId): int
    {
        $map = HubAreas::map();
        if (! in_array($hubId, $map, true)) {
            return 0;
        }

        return Invoice::query()->where('is_verified', false)->where('is_delivered', false)->where('created_at', '>=', now()->subDays(60))->limit(3000)->get()
            ->filter(fn ($i) => HubAreas::hubOf($i, $map) === $hubId)->count();
    }

    /**
     * Trips to the hubs: one trip per hub, or more when the boxes do not fit one truck.
     * Whole cities go together (a city bigger than a truck goes on two trips: the truck-full check stops each truck).
     *
     * @param  array<int>  $usedTrucks  trucks already in the direct plan
     * @return list<array>
     */
    public function planHubs(array $usedTrucks = []): array
    {
        $trucks = $this->trucks();
        $free = $trucks->where('state', 'free')->reject(fn ($t) => in_array($t['id'], $usedTrucks, true))->values();
        $busy = $trucks->where('state', 'busy')->values();
        $fi = 0;
        $out = [];
        $open = $this->hubTripsOpen();
        foreach ($this->hubPlaces() as $h) {
            if (isset($open[$h['hub']])) {
                // a trip to this hub is open: its boxes join it when scanned
                $out[] = $h + ['trips' => [], 'coming' => 0, 'tip' => 'On '.implode(', ', $open[$h['hub']]).': boxes join when scanned onto the truck.', 'wait' => false, 'open' => $open[$h['hub']]];

                continue;
            }
            $slot = $free[$fi] ?? null;
            $cap = $slot['capacity'] ?? self::DEFAULT_CAPACITY;
            // first fit: each city (most urgent first) goes on the first trip with room, so trucks fill up;
            // a city bigger than a truck goes on more trips (the truck-full check stops each truck)
            $parts = [];
            foreach ($h['cities'] as $c) {
                $left = $c['space'];
                while ($left > 0) {
                    $fit = null;
                    foreach ($parts as $pi => $pt) {
                        if ($cap - $pt['load'] >= min($left, $cap)) {
                            $fit = $pi;
                            break;
                        }
                    }
                    if ($fit === null) {
                        $parts[] = ['cities' => [], 'load' => 0];
                        $fit = array_key_last($parts);
                    }
                    $take = min($left, $cap - $parts[$fit]['load']);
                    $parts[$fit]['cities'][] = ['city' => $c['city'], 'key' => $c['key'], 'province' => $c['province'],
                        'boxes' => $take === $c['space'] ? $c['boxes'] : (int) round($c['boxes'] * $take / max(1, $c['space'])), 'space' => $take];
                    $parts[$fit]['load'] += $take;
                    $left -= $take;
                }
            }
            $trips = [];
            foreach ($parts as $n => $pt) {
                $t = $free[$fi] ?? null;
                if ($t) {
                    $fi++;
                }
                $trips[] = ['cities' => $pt['cities'], 'load' => $pt['load'], 'cap' => $t['capacity'] ?? $cap, 'truck_id' => $t['id'] ?? null, 'plate' => $t['plate'] ?? null,
                    'when' => $t ? 'now' : 'later'];
            }
            $coming = $this->comingFor($h['hub']);
            $small = $h['space'] < $cap * 0.3;
            $tip = match (true) {
                $small && $coming > 0 && $h['prio'] === 0 => 'Wait: only '.$h['boxes'].' boxes; '.$coming.' more are on the way. One trip instead of two.',
                $small && $h['prio'] === 0 && $h['days'] < 3 => 'Small: only '.$h['boxes'].' boxes. Wait for more, or send if the hub needs them.',
                count($trips) > 1 && collect($trips)->contains('when', 'later') => 'Not enough free trucks: Trip 1 now with the priority and oldest boxes, the rest '.($coming ? 'with the next container' : 'when a truck is free').'.',
                count($trips) > 1 => count($trips).' trips: '.$h['boxes'].' boxes do not fit one truck. Priority and oldest on Trip 1.',
                $h['prio'] > 0 => 'Send today: '.$h['prio'].' priority or tried-before '.Str::plural('box', $h['prio']).', oldest '.$h['days'].' '.Str::plural('day', $h['days']).'.',
                default => 'Send: '.$h['boxes'].' boxes, oldest '.$h['days'].' '.Str::plural('day', $h['days']).'.',
            };
            if (! $free->count() && $busy->isNotEmpty()) {
                $tip .= ' No free truck now: '.$busy->first()['plate'].' comes back'.($busy->first()['on'] ? ' from '.$busy->first()['on'] : '').'.';
            }
            $out[] = $h + ['trips' => $trips, 'coming' => $coming, 'tip' => $tip, 'wait' => $small && $h['prio'] === 0, 'open' => []];
        }

        return $out;
    }

    /**
     * Make trips to a hub. The hub's waiting boxes go on them now (combos whole, up to the truck's space).
     *
     * @return list<array{id: int, number: string, truck: ?string}>
     */
    public function createHub(int $hubId, array $trips, Carbon $date, ?string $why = null): array
    {
        $made = [];
        foreach ($trips as $t) {
            if (empty($t['cities'])) {
                continue;
            }
            $made[] = DB::transaction(function () use ($t, $date, $hubId, $why) {
                $truck = ! empty($t['truck_id']) ? Truck::whereKey($t['truck_id'])->where('logistichub_id', $this->user->logistichub_id)->where('is_active', true)->lockForUpdate()->first() : null;
                $trip = Deliverylog::create([
                    'truck_id' => $truck?->id, 'trip_day' => 1, 'eta' => $date->toDateString(), 'departure_date' => $date->toDateString(),
                    'logistichub_id' => $this->user->logistichub_id, 'assigned_to' => $hubId, 'user_id' => $this->user->id,
                    'plan_why' => Str::limit((string) $why, 295), 'plan_space' => (int) $t['load'],
                ] + $this->madeFields([]));
                foreach (collect($t['cities'])->unique('key') as $c) {
                    TripCity::create(['deliverylog_id' => $trip->id, 'province' => $c['province'], 'city' => $c['city'], 'city_key' => Str::after($c['key'], '|'),
                        'planned_boxes' => (int) $c['boxes'], 'hub_id' => $hubId]);
                }
                // the hub's boxes go on the trip now (board 45)
                $this->fillTrip($trip, collect($t['cities'])->map(fn ($c) => TripFill::cityKey($c['province'], $c['city']))->unique()->all(),
                    (float) ($t['cap'] ?? self::DEFAULT_CAPACITY), $hubId);
                if ($truck && ! $truck->is_assigned) {
                    $truck->update(['is_assigned' => true]);
                }

                return ['id' => $trip->id, 'number' => (string) $trip->trip_number, 'truck' => $truck?->plate_no];
            });
        }

        return $made;
    }

    /**
     * Customers with 2+ boxes in these cities: kept together on the trip.
     *
     * @return list<array{name: string, city: string, n: int, missing: int}>
     */
    public function sets(array $cityKeys): array
    {
        $keys = array_flip($cityKeys);
        $units = $this->planner()->units()->filter(fn ($u) => isset($keys[Str::lower($u['province']).'|'.Barangays::cityKey($u['city'])]) && $u['n'] >= 2);
        // Part 153: every customer's set looked up with three queries in all (was two per customer)
        $out = [];
        $rowIds = $units->flatMap(fn ($u) => $u['ids'])->unique()->values();
        $invOf = $this->atHub ? Tripinvoice::whereIn('id', $rowIds)->pluck('invoice_id', 'id') : $rowIds->mapWithKeys(fn ($i) => [$i => $i]);
        $setOf = $invOf->isEmpty() ? collect() : Invoice::whereIn('id', $invOf->values()->unique())->whereNotNull('set_key')->pluck('set_key', 'id')->filter();
        $missingBySet = $setOf->isEmpty() ? collect() : Invoice::whereIn('set_key', $setOf->unique()->values())->where('is_verified', false)->where('is_delivered', false)
            ->toBase()->selectRaw('set_key, count(*) as n')->groupBy('set_key')->pluck('n', 'set_key');
        foreach ($units as $u) {
            $setKeys = collect($u['ids'])->map(fn ($id) => $setOf[$invOf[$id] ?? 0] ?? null)->filter()->unique();
            $missing = (int) $setKeys->sum(fn ($k) => (int) ($missingBySet[$k] ?? 0));
            $out[] = ['name' => $u['name'], 'city' => $u['city'], 'n' => $u['n'], 'missing' => $missing];
        }

        return collect($out)->sortBy(fn ($x) => [$x['missing'] ? 0 : 1, -$x['n']])->take(4)->values()->all();
    }

    /** Cities already on an open trip (planned or loading, not locked): city key => trip number. */
    public function covered(): array
    {
        return $this->coveredMemo ??= $this->freshCovered();
    }

    /** At a hub: boxes of another hub's area that came here by mistake. */
    public function notMine(): int
    {
        return $this->atHub ? $this->planner()->units()->filter(fn ($u) => ($u['hub'] ?? null) && (int) $u['hub'] !== (int) $this->user->logistichub_id)->sum('n') : 0;
    }

    protected function freshCovered(): array
    {
        if (! static::ready() || $this->atHub) {
            return [];
        }

        return TripCity::query()->join('deliverylogs as d', 'd.id', '=', 'trip_cities.deliverylog_id')
            ->where('d.is_active', true)->where(fn ($q) => $q->where('d.is_lock', false)->orWhereNull('d.is_lock'))
            ->where('d.logistichub_id', $this->user->logistichub_id)
            ->when(Schema::hasColumn('trip_cities', 'hub_id'), fn ($q) => $q->whereNull('trip_cities.hub_id'))
            ->get(['trip_cities.province', 'trip_cities.city_key', 'd.trip_number'])
            ->mapWithKeys(fn ($r) => [Str::lower((string) $r->province).'|'.$r->city_key => $r->trip_number])->all();
    }

    /**
     * Open trips to each hub (not locked yet): hub id => trip numbers.
     *
     * @return array<int, list<string>>
     */
    public function hubTripsOpen(): array
    {
        if (! static::ready() || ! Schema::hasColumn('trip_cities', 'hub_id')) {
            return [];
        }

        return TripCity::query()->join('deliverylogs as d', 'd.id', '=', 'trip_cities.deliverylog_id')
            ->where('d.is_active', true)->where(fn ($q) => $q->where('d.is_lock', false)->orWhereNull('d.is_lock'))
            ->where('d.logistichub_id', $this->user->logistichub_id)->whereNotNull('trip_cities.hub_id')->whereColumn('d.assigned_to', 'trip_cities.hub_id')
            ->get(['trip_cities.hub_id', 'd.trip_number'])->groupBy('hub_id')->map(fn ($g) => $g->pluck('trip_number')->unique()->values()->all())->all();
    }

    /** Trucks of the hub: free, out on a trip, kept, or off. */
    public function trucks(): Collection
    {
        return $this->trucksMemo ??= $this->freshTrucks();
    }

    protected function freshTrucks(): Collection
    {
        $all = Truck::where('logistichub_id', $this->user->logistichub_id)->orderBy('plate_no')->get();
        $usable = Rentals::usable(Truck::where('logistichub_id', $this->user->logistichub_id)->where('is_active', true))->pluck('id')->flip();
        // speed: every truck's crew in one query
        $crews = Truckcrew::with('member')->whereIn('truck_id', $all->pluck('id'))->get()->groupBy('truck_id');

        return $all->map(function (Truck $t) use ($usable, $crews) {
            $on = $t->is_assigned ? TripFlow::runningOn($t->id) : null;
            $state = match (true) {
                ! $t->is_active => 'off',
                ! isset($usable[$t->id]) => 'off',
                $on !== null => 'busy',
                (bool) $t->is_assigned => 'busy',
                default => 'free',
            };
            $sub = match ($state) {
                'free' => collect($crews->get($t->id, []))->map(fn ($c) => $c->member?->first_name)->filter()->join(' · ') ?: 'No crew yet',
                'busy' => $on ? 'On '.$on->trip_number.' · '.TripFlow::label($on) : 'On a trip',
                default => $t->is_active ? 'Rental, not booked today' : 'Inactive',
            };

            $stage = $on ? TripFlow::stage($on) : null;

            return ['id' => $t->id, 'plate' => $t->plate_no, 'state' => $state, 'sub' => $sub,
                'label' => match (true) {
                    $state === 'free' => 'Free now', $state === 'off' => 'Off', $stage === 'road' => 'Out', $stage === 'back' => 'Coming back', default => 'On a trip'
                }, 'on' => $on?->trip_number, 'onId' => $on?->id,
                'capacity' => TruckSpace::usable($t, self::DEFAULT_CAPACITY), 'rental' => $t->isRental()];
        })->sortBy(fn ($t) => [['free' => 0, 'busy' => 1, 'off' => 2][$t['state']], $t['rental'] ? 1 : 0, $t['plate']])->values();
    }

    /**
     * The draft: trips by province and city.
     *
     * @param  array{order?: string, first?: ?string, keep?: bool, full?: bool, instruction?: string}  $opt
     * @return array{trips: list<array>, kept: ?int, note: string, ai: bool}
     */
    public function plan(array $opt = []): array
    {
        $covered = $this->covered();
        $places = $this->places()->reject(fn ($p) => $p['unclear'] || isset($covered[$p['key']]));
        $trucks = $this->trucks();
        $free = $trucks->where('state', 'free')->values();
        $kept = ! empty($opt['keep']) && $free->count() > 1 ? $free->last()['id'] : null;
        $slots = $free->reject(fn ($t) => $t['id'] === $kept)->values()
            ->merge($trucks->where('state', 'busy')->values())
            ->push(null)->push(null)->values();

        $note = '';
        $ai = false;
        $why = [];
        $provinceOrder = null;
        if (filled($opt['instruction'] ?? null) && Ai::enabled('trips')) {
            try {
                $out = Ai::json('trips',
                    'You help plan delivery trips by city for a Philippine balikbayan box company. Read what the staff asked and answer the order of provinces to plan first, '
                    .'which truck ids to keep free, and one short reason per province. Answer as {"order":["Province",...],"keep_truck_ids":[id,...],"why":{"Province":"..."},"note":"one short sentence"}.',
                    json_encode(['asked' => $opt['instruction'], 'provinces' => $places->groupBy('province')->map(fn ($g, $p) => ['province' => $p, 'boxes' => $g->sum('boxes'), 'oldest_days' => $g->max('days'), 'cities' => $g->pluck('city')])->values(),
                        'trucks' => $trucks->where('state', '!=', 'off')->map(fn ($t) => ['id' => $t['id'], 'plate' => $t['plate'], 'state' => $t['state']])->values()], JSON_UNESCAPED_UNICODE),
                    'fast', 1200);
                $provinceOrder = array_values(array_filter((array) ($out['order'] ?? []), 'is_string'));
                $keepIds = array_map('intval', (array) ($out['keep_truck_ids'] ?? []));
                if ($keepIds) {
                    $slots = $slots->reject(fn ($t) => $t && in_array($t['id'], $keepIds, true))->values();
                    $kept = $keepIds[0];
                }
                $why = array_change_key_case((array) ($out['why'] ?? []));
                $note = Str::limit((string) ($out['note'] ?? ''), 200);
                $ai = true;
            } catch (AiUnavailable $e) {
                $note = 'Planned without AI ('.$e->getMessage().').';
            }
        }

        // provinces: oldest boxes first (or the one asked first), then the most boxes
        $byProv = $places->groupBy('province')->map(fn ($g, $p) => ['province' => $p, 'days' => $g->max('days'), 'boxes' => $g->sum('boxes'), 'urgent' => $g->sum('prio') + $g->sum('retry'), 'cities' => $g]);
        $rank = fn ($p) => [
            $provinceOrder ? (array_search(Str::lower($p['province']), array_map('strtolower', $provinceOrder), true) === false ? 99 : array_search(Str::lower($p['province']), array_map('strtolower', $provinceOrder), true)) : 0,
            ! empty($opt['first']) && Str::lower($p['province']) === Str::lower($opt['first']) ? 0 : 1,
            $p['urgent'] > 0 ? 0 : 1, -$p['days'], -$p['boxes'],
        ];
        $provs = $byProv->sortBy($rank)->values();

        $trips = [];
        $si = 0;
        foreach ($provs as $prov) {
            $cities = $prov['cities']->sortBy(fn ($c) => [-($c['prio'] + $c['retry']), -$c['days'], -$c['boxes']])->values();
            while ($cities->isNotEmpty() && $si < $slots->count()) {
                $slot = $slots[$si];
                $cap = $slot['capacity'] ?? self::DEFAULT_CAPACITY;
                $trip = ['province' => $prov['province'], 'cities' => [], 'load' => 0, 'cap' => $cap, 'days' => 0, 'truck_id' => $slot['id'] ?? null, 'on' => true, 'left' => []];
                $rest = collect();
                foreach ($cities as $c) {
                    if (! $trip['cities'] && $c['space'] > $cap) {
                        $trip['cities'][] = ['city' => $c['city'], 'key' => $c['key'], 'boxes' => $c['boxes'], 'space' => $c['space'], 'via' => $c['via'] ?? []];
                        $trip['load'] = $cap;
                        $trip['left'][] = $c['city'].' has '.$c['boxes'].' boxes: about '.max(0, $c['space'] - $cap).' wait for the next '.$prov['province'].' trip';
                        $trip['days'] = max($trip['days'], $c['days']);

                        continue;
                    }
                    if ($cap >= $trip['load'] + $c['space']) {
                        $trip['cities'][] = ['city' => $c['city'], 'key' => $c['key'], 'boxes' => $c['boxes'], 'space' => $c['space'], 'via' => $c['via'] ?? []];
                        $trip['load'] += $c['space'];
                        $trip['days'] = max($trip['days'], $c['days']);
                    } else {
                        $rest->push($c);
                    }
                }
                if (! $trip['cities']) {
                    break;
                }
                $trip['why'] = $this->why($trip, $prov, $rest, $slot, $why[Str::lower($prov['province'])] ?? null);
                $trips[] = $trip;
                $si++;
                $cities = $rest->values();
                // a city left over goes on the next trip of the same province only if it would be a real truckload
                if ($cities->sum('space') < ($slots[$si]['capacity'] ?? self::DEFAULT_CAPACITY) * 0.5) {
                    break;
                }
            }
        }

        foreach ($trips as &$t) {
            if (! empty($opt['full'])) {
                $t['on'] = $t['load'] >= $t['cap'] * 0.9;
            } elseif ($t['load'] < $t['cap'] * 0.3 && $t['days'] < 3) {
                // a small trip waits for more boxes (switch it on to send it anyway)
                $t['on'] = false;
                $t['why'] = 'Small trip: waits for more boxes. Switch it on to send it anyway. '.$t['why'];
            }
        }
        unset($t);
        if ($note === '') {
            $planned = collect($trips)->flatMap(fn ($t) => collect($t['cities'])->pluck('key'))->flip();
            $waitCities = $places->reject(fn ($p) => isset($planned[$p['key']]))->count();
            $note = $places->isEmpty() ? 'No boxes are waiting for a trip.' : count($trips).' '.Str::plural('trip', count($trips)).' · '.($waitCities ? $waitCities.' '.Str::plural('city', $waitCities).' wait' : 'every city planned');
        }

        return ['trips' => $trips, 'kept' => $kept, 'note' => $note, 'ai' => $ai];
    }

    protected function why(array $trip, array $prov, Collection $rest, ?array $slot, ?string $ai): string
    {
        $parts = [];
        if ($ai) {
            $parts[] = Str::finish(Str::limit($ai, 140), '.');
        } else {
            $urgent = collect($prov['cities'])->whereIn('key', collect($trip['cities'])->pluck('key'))->sum(fn ($c) => $c['prio'] + $c['retry']);
            $parts[] = ($trip['days'] >= 3 ? 'Oldest boxes ('.$trip['days'].' days)' : ($trip['days'] ? 'Boxes '.$trip['days'].' '.Str::plural('day', $trip['days']).' old' : 'New today'))
                .($urgent ? ', '.$urgent.' priority or tried before' : '').'.';
        }
        if ($rest->isNotEmpty()) {
            $parts[] = ($trip['load'] >= $trip['cap'] * 0.85 ? 'Full truck: ' : 'No room: ').$rest->map(fn ($c) => $c['city'].' ('.$c['boxes'].')')->join(', ').' '.($rest->count() > 1 ? 'wait' : 'waits').' for the next '.$prov['province'].' trip.';
        }
        $parts = array_merge($parts, $trip['left']);
        if ($slot && $slot['state'] === 'busy') {
            $parts[] = 'Waits for '.$slot['plate'].($slot['on'] ? ' ('.$slot['on'].')' : '').' to come back.';
        } elseif (! $slot) {
            $parts[] = 'No truck yet: give it to the next free truck.';
        }

        return implode(' ', $parts);
    }

    /**
     * Make the trips with their boxes (board 45): combos whole, urgent first, up to the truck's space.
     *
     * @return list<array{id: int, number: string, truck: ?string}>
     */
    public function create(array $trips, Carbon $date): array
    {
        if ($this->atHub) {
            return $this->createAtHub($trips, $date);
        }
        $this->plannerMemo = null; // fresh waiting boxes
        $made = [];
        foreach ($trips as $t) {
            if (empty($t['on']) || empty($t['cities'])) {
                continue;
            }
            $made[] = DB::transaction(function () use ($t, $date) {
                $truck = $t['truck_id'] ? Truck::whereKey($t['truck_id'])->where('logistichub_id', $this->user->logistichub_id)->where('is_active', true)->lockForUpdate()->first() : null;
                $trip = Deliverylog::create([
                    'truck_id' => $truck?->id, 'trip_day' => 1, 'eta' => $date->toDateString(), 'departure_date' => $date->toDateString(),
                    'logistichub_id' => $this->user->logistichub_id, 'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id,
                    'plan_why' => Str::limit((string) ($t['why'] ?? ''), 295), 'plan_space' => (int) $t['load'],
                ] + (Schema::hasColumn('deliverylogs', 'no_sms') ? ['no_sms' => array_key_exists('sms', $t) && ! $t['sms']] : []) + $this->madeFields($t));
                foreach ($t['cities'] as $c) {
                    TripCity::create(['deliverylog_id' => $trip->id, 'province' => $t['province'], 'city' => $c['city'], 'city_key' => Str::after($c['key'], '|'), 'planned_boxes' => (int) $c['boxes']]);
                    // a hub's boxes of this city delivered direct instead
                    foreach ($c['via'] ?? [] as $hub) {
                        TripCity::create(['deliverylog_id' => $trip->id, 'province' => $t['province'], 'city' => $c['city'], 'city_key' => Str::after($c['key'], '|'), 'planned_boxes' => 0, 'hub_id' => (int) $hub]);
                    }
                }
                // the boxes go on the trip now (board 45): combos whole, up to the truck's space
                $this->fillTrip($trip, collect($t['cities'])->map(fn ($c) => TripFill::cityKey($t['province'], $c['city']))->all(),
                    (float) ($t['cap'] ?? ($truck ? TruckSpace::usable($truck, self::DEFAULT_CAPACITY) : self::DEFAULT_CAPACITY)));
                if ($truck && ! $truck->is_assigned) {
                    $truck->update(['is_assigned' => true]);
                }

                return ['id' => $trip->id, 'number' => (string) $trip->trip_number, 'truck' => $truck?->plate_no];
            });
        }

        return $made;
    }

    /**
     * Part 56 (board 98 B): one trip of a route. Its cities may be of more provinces (Laguna + Batangas);
     * the trip keeps its route, and the waiting boxes of its cities go on it now (combos whole, up to the space).
     *
     * @param  array{cities: list<array{key: string, province: string, city: string, boxes: int}>, truck_id: ?int, cap?: int, load?: int, why?: string}  $t
     * @return array{id: int, number: string, truck: ?string}
     */
    public function createRouteTrip(array $t, Carbon $date, int $routeId): array
    {
        $this->plannerMemo = null; // fresh waiting boxes

        return DB::transaction(function () use ($t, $date, $routeId) {
            $truck = ! empty($t['truck_id']) ? Truck::whereKey($t['truck_id'])->where('logistichub_id', $this->user->logistichub_id)->where('is_active', true)->lockForUpdate()->first() : null;
            $trip = Deliverylog::create([
                'truck_id' => $truck?->id, 'trip_day' => 1, 'eta' => $date->toDateString(), 'departure_date' => $date->toDateString(),
                'logistichub_id' => $this->user->logistichub_id, 'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id,
                'plan_why' => Str::limit((string) ($t['why'] ?? ''), 295), 'plan_space' => (int) ($t['load'] ?? 0),
            ] + (Schema::hasColumn('deliverylogs', 'route_id') ? ['route_id' => $routeId] : []) + $this->madeFields([]));
            foreach (collect($t['cities'])->unique('key') as $c) {
                TripCity::create(['deliverylog_id' => $trip->id, 'province' => $c['province'], 'city' => $c['city'], 'city_key' => Str::after($c['key'], '|'), 'planned_boxes' => (int) $c['boxes']]);
            }
            $this->fillTrip($trip, collect($t['cities'])->map(fn ($c) => TripFill::cityKey($c['province'], $c['city']))->unique()->all(),
                (float) ($t['cap'] ?? ($truck ? TruckSpace::usable($truck, self::DEFAULT_CAPACITY) : self::DEFAULT_CAPACITY)));
            if ($truck && ! $truck->is_assigned) {
                $truck->update(['is_assigned' => true]);
            }

            return ['id' => $trip->id, 'number' => (string) $trip->trip_number, 'truck' => $truck?->plate_no];
        });
    }

    /** A hub's own trips: the boxes of the trip's cities that are at the hub go on it now. */
    protected function createAtHub(array $trips, Carbon $date): array
    {
        $units = $this->planner()->units()->filter(fn ($u) => $this->isDirect($u));
        $made = [];
        foreach ($trips as $t) {
            if (empty($t['on']) || empty($t['cities'])) {
                continue;
            }
            $keys = collect($t['cities'])->pluck('key')->flip();
            $ids = $units->filter(fn ($u) => isset($keys[Str::lower($u['province']).'|'.Barangays::cityKey($u['city'])]))->flatMap(fn ($u) => $u['ids'])->values();
            if ($ids->isEmpty()) {
                continue;
            }
            $made[] = DB::transaction(function () use ($t, $date, $ids) {
                $truck = $t['truck_id'] ? Truck::whereKey($t['truck_id'])->where('logistichub_id', $this->user->logistichub_id)->where('is_active', true)->lockForUpdate()->first() : null;
                $trip = Deliverylog::create([
                    'truck_id' => $truck?->id, 'trip_day' => 1, 'eta' => $date->toDateString(), 'departure_date' => $date->toDateString(),
                    'logistichub_id' => $this->user->logistichub_id, 'assigned_to' => $this->user->logistichub_id, 'user_id' => $this->user->id,
                    'plan_why' => Str::limit((string) ($t['why'] ?? ''), 295), 'plan_space' => (int) $t['load'],
                ] + (Schema::hasColumn('deliverylogs', 'no_sms') ? ['no_sms' => array_key_exists('sms', $t) && ! $t['sms']] : []) + $this->madeFields($t));
                foreach ($t['cities'] as $c) {
                    TripCity::create(['deliverylog_id' => $trip->id, 'province' => $t['province'], 'city' => $c['city'], 'city_key' => Str::after($c['key'], '|'), 'planned_boxes' => (int) $c['boxes']]);
                }
                app(TripAssignment::class)->addToHubTrip($trip, Tripinvoice::whereKey($ids)->get());
                if ($truck && ! $truck->is_assigned) {
                    $truck->update(['is_assigned' => true]);
                }

                return ['id' => $trip->id, 'number' => (string) $trip->trip_number, 'truck' => $truck?->plate_no];
            });
        }
        $this->plannerMemo = null;
        $this->placesMemo = null;

        return $made;
    }

    /** City trips that still wait for a truck, most urgent first. */
    public function waitingForTruck(): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $places = $this->places()->keyBy('key');

        return Deliverylog::with('cities')->whereNull('truck_id')->where('is_active', true)->where('logistichub_id', $this->user->logistichub_id)
            ->whereHas('cities')->get()
            ->map(fn ($trip) => ['trip' => $trip, 'province' => $trip->cities->first()?->province, 'cities' => $trip->cities->pluck('city')->join(', '),
                'days' => (int) $trip->cities->map(fn ($c) => $places[Str::lower((string) $c->province).'|'.$c->city_key]['days'] ?? 0)->max()])
            ->sortByDesc('days')->values();
    }

    /** "Give": a free truck takes a trip that waits for a truck. */
    public function give(Deliverylog $trip, int $truckId): Truck
    {
        return DB::transaction(function () use ($trip, $truckId) {
            $truck = Truck::whereKey($truckId)->where('logistichub_id', $this->user->logistichub_id)->where('is_active', true)->where('is_assigned', false)->lockForUpdate()->firstOrFail();
            $trip->update(['truck_id' => $truck->id]);
            $truck->update(['is_assigned' => true]);
            TripFlow::copyCrew($trip->fresh());

            return $truck;
        });
    }

    /**
     * Load truck: a waiting box of one of the trip's cities joins the trip.
     *
     * @return array{0: ?Tripinvoice, 1: ?string} the box on the trip now, or why not
     */
    public static function join(Deliverylog $trip, string $code, bool $force = false, bool $forceHub = false): array
    {
        if (! static::ready()) {
            return [null, null];
        }
        $cities = TripCity::where('deliverylog_id', $trip->id)->get();
        if ($cities->isEmpty()) {
            return [null, null];
        }
        $inv = Invoice::where('invoice', $code)->where('is_delivered', false)->latest('id')->first();
        if (! $inv) {
            return [null, null];
        }
        if ($inv->is_assigned || Tripinvoice::where('invoice_id', $inv->id)->where('is_delivered', false)->whereHas('deliverylog', fn ($q) => $q->where('is_active', true))->exists()) {
            return [null, null];
        }
        if ($trip->is_lock) {
            return [null, 'Trip '.$trip->trip_number.' is locked: no more boxes join. Unlock it to add '.$code.'.'];
        }
        if (! $inv->is_verified) {
            return [null, $code.' is not unloaded yet (not scanned at Unload container).'];
        }
        $key = Barangays::cityKey($inv->receiver_city);
        // same city name in two provinces: the province must match too (a city saved without a province takes only boxes without one)
        $sameCity = $cities->filter(fn ($c) => $c->city_key === $key && Str::lower(Str::squish((string) $c->province)) === Str::lower(Str::squish((string) $inv->receiver_province)));
        $hasHub = Schema::hasColumn('trip_cities', 'hub_id');
        $boxHub = $hasHub ? HubAreas::hubOf($inv) : null;
        $match = $hasHub ? $sameCity->first(fn ($c) => (int) $c->hub_id === (int) $boxHub) : $sameCity->first();
        if (! $match && $hasHub && ! $forceHub) {
            $toHubTrip = $cities->every(fn ($c) => $c->hub_id && $trip->assigned_to && (int) $trip->assigned_to !== (int) $trip->logistichub_id);
            // a hub's box on our own trip, our box on a trip to a hub, or a box of another hub
            if ($sameCity->isNotEmpty() || $boxHub || $toHubTrip) {
                return [null, 'hub:'.(int) $boxHub];
            }
        }
        if (! $match && ! $force && ! $forceHub) {
            return [null, 'other-city'];
        }
        $added = app(TripAssignment::class)->addToDeliveryTrip($trip, collect([$inv]));
        if (! $added) {
            return [null, $code.' could not be added to '.$trip->trip_number.'.'];
        }

        return [Tripinvoice::with('invdata')->where('deliverylog_id', $trip->id)->where('invoice_id', $inv->id)->latest('id')->first(), null];
    }

    /** Unloading now: today's unloaded boxes by province, and where they go. */
    public function unloadingNow(): array
    {
        if ($this->atHub) {
            return ['container' => null, 'rows' => []];
        }
        $wh = $this->user->warehouse_id;
        $rows = Invoice::where('is_assigned', false)->where('is_delivered', false)->where('verified_at', '>=', today())
            ->when($wh && Filament::getCurrentPanel()?->getId() === 'warehouse', fn ($q) => $q->where('warehouse_id', $wh))
            ->with('container:id,container_no')->get(['id', 'container_id', 'receiver_province', 'receiver_city', 'wh_section_id', 'warehouse_id']);
        if ($rows->isEmpty()) {
            return ['container' => null, 'rows' => []];
        }
        $loading = static::ready() ? TripCity::query()->join('deliverylogs as d', 'd.id', '=', 'trip_cities.deliverylog_id')
            ->where('d.is_active', true)->whereNotNull('d.truck_id')->whereNull('d.waits_for')->where(fn ($q) => $q->where('d.is_lock', false)->orWhereNull('d.is_lock'))
            ->leftJoin('trucks as t', 't.id', '=', 'd.truck_id')->get(['trip_cities.province', 'trip_cities.city_key', 't.plate_no'])
            ->mapWithKeys(fn ($r) => [Str::lower((string) $r->province).'|'.$r->city_key => $r->plate_no]) : collect();
        $byProv = $rows->groupBy(fn ($r) => Str::title(Str::squish((string) $r->receiver_province)) ?: 'No province')->sortByDesc(fn ($g) => $g->count());
        $out = [];
        $here = $this->user->warehouse_id;
        foreach ($byProv->take(2) as $prov => $g) {
            $plate = $g->map(fn ($r) => $loading[Str::lower(Str::squish((string) $r->receiver_province)).'|'.Barangays::cityKey($r->receiver_city)] ?? null)->filter()->first();
            $to = $here ? Coverage::transferTo($g->first(), $here) : null;
            $out[] = [$prov.' · '.$g->count().' '.Str::plural('box', $g->count()), $to ? 'Transfer → '.Coverage::name($to) : ($plate ? $plate.' is here → straight on' : 'Sections'), (bool) $plate];
        }
        if ($byProv->count() > 2) {
            $n = $byProv->slice(2)->sum(fn ($g) => $g->count());
            $out[] = ['Others · '.$n.' '.Str::plural('box', $n), 'Sections', false];
        }

        return ['container' => $rows->sortByDesc('id')->first()->container?->container_no, 'rows' => $out];
    }
}
DISPATCH_FILE_END_13

# ---------------------------------------------------------------- app/Support/Trips/CloseCheck.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/CloseCheck.php' <<'DISPATCH_FILE_END_14'
<?php

namespace App\Support\Trips;

use Illuminate\Support\Facades\DB;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Services\TripAssignment;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use App\Support\Connectors\Recorder;
use Illuminate\Database\Eloquent\Builder;

/**
 * Part 132 (board 161): before a trip is closed, the boxes with no result.
 * Delivery trip: loaded, not delivered, no delivery attempt (not returned: a returned box is off the trip).
 * Warehouse transfer: loaded, not received at the other warehouse.
 */
class CloseCheck
{
    /** Boxes of a delivery trip (or a partner hub's own trip) with no result. */
    public static function noResult(Deliverylog $t): Builder
    {
        return Tripinvoice::query()
            ->where(fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $t->id)->where('is_loaded', true)->where(fn ($x) => $x->whereNull('deliveryloghub_id')->orWhere('deliveryloghub_id', '!=', $t->id)))
                ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $t->id)->where('is_loaded_hub', true)))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereDoesntHave('deliveryAttempts');
    }

    /** ↩ Back to the warehouse (or the hub's own boxes back to the hub): off the trip, waiting for the next one. */
    public static function returnAll(Deliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::noResult($t)->get() as $row) {
            try {
                (int) $row->deliveryloghub_id === (int) $t->id && (int) $row->deliverylog_id !== (int) $t->id
                    ? app(TripAssignment::class)->returnToHubInventory($row)
                    : app(TripAssignment::class)->returnToInventory($row); // like the driver's return: works on a locked trip too
                BoxEvents::log($row->invoice_id, 'office', 'Returned when the trip closed', ['user' => $by, 'result' => 'warn',
                    'detail' => 'Trip '.$t->trip_number.': no result, back to the warehouse', 'ref_type' => 'trip', 'ref_id' => $t->id]);
                $n++;
            } catch (\DomainException) {
                // delivered or locked meanwhile: left as it is
            }
        }
        static::note($t, $by, $n.' boxes with no result returned');

        return $n;
    }

    /** ➜ To another open trip (same place), still loaded. */
    public static function moveAll(Deliverylog $t, Deliverylog $to, User $by): int
    {
        $n = 0;
        foreach (static::noResult($t)->get() as $row) {
            $hubRow = (int) $row->deliveryloghub_id === (int) $t->id && (int) $row->deliverylog_id !== (int) $t->id;
            $row->forceFill($hubRow ? ['deliveryloghub_id' => $to->id] : ['deliverylog_id' => $to->id])->save();
            BoxEvents::log($row->invoice_id, 'office', 'Moved when the trip closed', ['user' => $by, 'result' => 'info',
                'detail' => 'Trip '.$t->trip_number.' → Trip '.$to->trip_number, 'ref_type' => 'trip', 'ref_id' => $to->id]);
            $n++;
        }
        static::note($t, $by, $n.' boxes with no result moved to Trip '.$to->trip_number);

        return $n;
    }

    /** Open trips the boxes can move to: same hub, same destination, not this one. */
    public static function moveTargets(Deliverylog $t): array
    {
        return Deliverylog::query()->where('is_active', true)->where('id', '!=', $t->id)
            ->where('logistichub_id', $t->logistichub_id)
            ->where(fn ($q) => $t->assigned_to ? $q->where('assigned_to', $t->assigned_to) : $q->whereNull('assigned_to')->orWhereColumn('assigned_to', 'logistichub_id'))
            ->latest('id')->limit(50)->get()->mapWithKeys(fn ($d) => [$d->id => 'Trip '.$d->trip_number.($d->departure_date ? ' · '.$d->departure_date->format('M j') : '')])->all();
    }

    // ------------------------------------------------------------------ warehouse transfers

    public static function notReceived(Whdeliverylog $t): Builder
    {
        return Whtripinvoice::query()->where('whdeliverylog_id', $t->id)->where('is_loaded', true)
            ->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'));
    }

    /** ↩ Back to the sending warehouse: off the transfer (the box never left); a waiting In transit is not sent. */
    public static function backToSender(Whdeliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::notReceived($t)->get() as $row) {
            Recorder::cancelWaiting('whload:'.$row->id);
            BoxEvents::log($row->invoice_id, 'office', 'Back to the warehouse', ['user' => $by, 'result' => 'warn',
                'detail' => 'Transfer '.$t->trip_number.' closed: the box never left', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
            $row->delete();
            $n++;
        }
        static::note($t, $by, $n.' boxes back to the sending warehouse');

        return $n;
    }

    /** ⚠ Missing: they stay on the closed transfer, so Warehouse transfers › Missing lists them. */
    public static function reportMissing(Whdeliverylog $t, User $by): int
    {
        $rows = static::notReceived($t)->get();
        foreach ($rows as $row) {
            BoxEvents::log($row->invoice_id, 'office', 'Missing on transfer', ['user' => $by, 'result' => 'bad',
                'detail' => 'Transfer '.$t->trip_number.' closed: loaded, never received', 'ref_type' => 'whtrip', 'ref_id' => $t->id]);
        }
        static::note($t, $by, $rows->count().' boxes reported missing');

        return $rows->count();
    }

    /**
     * Part 148: boxes the old Release took off this trip ("Returned when the trip closed") that can go back on it:
     * not delivered since, not on another open trip, not already on this trip.
     * @return \Illuminate\Support\Collection<int, \App\Models\Invoice>
     */
    public static function returnedByRelease(Deliverylog $t): \Illuminate\Support\Collection
    {
        // Part 153: the table asks this for every trip, twice: one look per trip per page (index on ref_type + ref_id)
        $ids = \App\Support\Speed\Memo::get('box_events:returned', $t->id, fn () => \App\Models\Boxes\BoxEvent::query()->where('ref_type', 'trip')->where('ref_id', $t->id)
            ->where('title', 'Returned when the trip closed')->pluck('invoice_id')->unique()->values()->all());
        if (! $ids) {
            return collect();
        }

        return \App\Models\Invoice::query()->whereIn('id', $ids)
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereDoesntHave('tripInvoices', fn ($r) => $r->where('deliverylog_id', $t->id)
                ->orWhereHas('deliverylog', fn ($d) => $d->where('is_active', true)))
            ->get(['id', 'invoice']);
    }

    /** Part 148: put them back on the trip, loaded, as they were before the Release. */
    public static function putBack(Deliverylog $t, User $by): int
    {
        $n = 0;
        foreach (static::returnedByRelease($t) as $inv) {
            DB::transaction(function () use ($t, $inv, $by, &$n) {
                Tripinvoice::create(['deliverylog_id' => $t->id, 'logistichub_id' => $t->assigned_to, 'invoice' => $inv->invoice, 'invoice_id' => $inv->id, 'is_loaded' => true]);
                \App\Models\Invoice::whereKey($inv->id)->update(['is_assigned' => true, 'is_returned' => false]);
                BoxEvents::log($inv->id, 'office', 'Put back on the trip', ['user' => $by, 'result' => 'ok',
                    'detail' => 'Trip '.$t->trip_number.': taken off by Release by mistake, back on the trip (loaded)', 'ref_type' => 'trip', 'ref_id' => $t->id]);
                $n++;
            });
        }
        if ($n) {
            static::note($t, $by, $n.' boxes put back on the trip (taken off by Release)');
        }

        return $n;
    }

    protected static function note(Deliverylog|Whdeliverylog $t, User $by, string $what): void
    {
        try {
            Activity::write(['kind' => 'trip', 'action' => 'close_check', 'subject_type' => $t instanceof Whdeliverylog ? 'warehouse trip' : 'delivery trip',
                'subject_id' => $t->id, 'label' => 'Trip '.$t->trip_number, 'note' => $what], $by->id);
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
DISPATCH_FILE_END_14

# ---------------------------------------------------------------- app/Support/Trips/StaleTrips.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/StaleTrips.php' <<'DISPATCH_FILE_END_15'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\BoxEvents;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * Part 81 (board 118): boxes left on old trips, and old transfer trips.
 * Dev panel › Maintenance › Clean old trips: Check (nothing changes), then Fix (a backup first).
 *
 *  A   closed trip, never loaded, not delivered            → off the old trip (can be assigned again)
 *  A2  returned, not assigned, still on an old trip         → off the old trip (ready for the next try)
 *  B   open trip, the invoice says "not assigned"           → fix the flag (hidden from Assign invoices)
 *  C   delivered, the invoice says "not assigned"           → fix the flag
 *  D   closed trip, LOADED, not delivered, not returned     → not touched: Inventory › Why on floor
 *  EF  transfer trip, every box unloaded, or empty 2+ days  → closed
 *  G   transfer trip 7+ days old, boxes never unloaded      → not touched: listed for the office
 */
class StaleTrips
{
    public const GROUPS = [
        'a' => ['A', 'Closed trip, not loaded → off the old trip', false],
        'a2' => ['A2', 'Returned, still on an old trip → off the old trip', false],
        'b' => ['B', 'Open trip, wrong flag → fix flag', false],
        'c' => ['C', 'Delivered, wrong flag → fix flag', false],
        'ef' => ['E/F', 'Transfer trips done or empty → close', false],
        'd' => ['D', 'Loaded, not delivered, not returned → Why on floor', true],
        'g' => ['G', 'Transfer boxes never unloaded → office list', true],
    ];

    public const EMPTY_DAYS = 2;

    public const NOT_UNLOADED_DAYS = 7;

    public static function ready(): bool
    {
        return Schema::hasTable('tripinvoices') && Schema::hasTable('deliverylogs');
    }

    /** Delivery-trip rows still on a trip that exists (not the hub's own trip). */
    protected static function rows(): Builder
    {
        return Tripinvoice::query()->whereNotNull('deliverylog_id')->whereNull('deliveryloghub_id')
            ->whereIn('deliverylog_id', Deliverylog::query()->select('id'));
    }

    protected static function notDelivered(Builder $q): Builder
    {
        return $q->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    protected static function closedTrips(): Builder
    {
        return Deliverylog::query()->where(fn ($q) => $q->where('is_active', false)->orWhereNull('is_active'))->select('id');
    }

    protected static function openTrips(): Builder
    {
        return Deliverylog::query()->where('is_active', true)->select('id');
    }

    /** @return array<string, Builder> group => query of the rows (Tripinvoice) or trips (Whdeliverylog) */
    public static function queries(): array
    {
        $inv = fn (array $where) => Invoice::query()->where($where)->select('id');

        $a2 = static::notDelivered(static::rows())
            ->whereIn('invoice_id', Invoice::query()->where('is_returned', true)->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))->select('id'));

        $a = static::notDelivered(static::rows())
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))
            ->whereIn('deliverylog_id', static::closedTrips())
            ->whereNotIn('invoice_id', Invoice::query()->where('is_returned', true)->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))->select('id'));

        $b = static::notDelivered(static::rows())
            ->whereIn('deliverylog_id', static::openTrips())
            ->whereIn('invoice_id', Invoice::query()->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))
                ->where(fn ($q) => $q->where('is_returned', false)->orWhereNull('is_returned'))->select('id'));

        $c = static::rows()->where('is_delivered', true)
            ->whereIn('invoice_id', Invoice::query()->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))->select('id'));

        // our own trucks only: a box loaded for a partner hub stays on that trip while the hub has it
        $d = static::notDelivered(static::rows())->where('is_loaded', true)
            ->whereIn('deliverylog_id', static::closedTrips()->where(fn ($q) => $q->whereNull('assigned_to')->orWhereColumn('assigned_to', 'logistichub_id')))
            ->whereIn('invoice_id', Invoice::query()->where(fn ($q) => $q->where('is_returned', false)->orWhereNull('is_returned'))->select('id'));
        if (\App\Support\Inventory\FloorFixes::ready()) {
            $d = \App\Support\Inventory\FloorFixes::exclude($d, 'invoice_id');
        }

        $out = ['a' => $a, 'a2' => $a2, 'b' => $b, 'c' => $c, 'd' => $d];
        if (Schema::hasTable('whdeliverylogs') && Schema::hasTable('whtripinvoices')) {
            $notUnloaded = fn ($q) => $q->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded'));
            $out['ef'] = Whdeliverylog::query()->where('is_active', true)->where(fn ($q) => $q
                ->where(fn ($done) => $done->whereHas('whtripinvoices')->whereDoesntHave('whtripinvoices', $notUnloaded))
                ->orWhere(fn ($empty) => $empty->whereDoesntHave('whtripinvoices')->where('created_at', '<', now()->subDays(self::EMPTY_DAYS))));
            $out['g'] = Whdeliverylog::query()->where('created_at', '<', now()->subDays(self::NOT_UNLOADED_DAYS))
                ->whereHas('whtripinvoices', fn ($q) => $notUnloaded($q->where('is_loaded', true)));
        }

        return $out;
    }

    /**
     * Check: nothing changes. [groups => [key => [n, items]], fix => n, office => n, places => [name => n]]
     *
     * @return array<string, mixed>
     */
    public static function check(int $show = 40): array
    {
        $groups = [];
        $places = [];
        $fix = 0;
        $office = 0;
        $hubs = Logistichub::query()->pluck('hub_name', 'id');
        $whs = Schema::hasTable('warehouses') ? Warehouse::query()->pluck('name', 'id') : collect();
        foreach (static::queries() as $k => $q) {
            $n = (clone $q)->count();
            $items = [];
            if (in_array($k, ['ef', 'g'], true)) {
                foreach ((clone $q)->latest('id')->take($show)->get() as $t) {
                    $left = Whtripinvoice::where('whdeliverylog_id', $t->id)->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded'))->count();
                    $all = Whtripinvoice::where('whdeliverylog_id', $t->id)->count();
                    $items[] = 'WH trip '.$t->trip_number.' · '.($whs[$t->user_whid] ?? '?').' → '.($whs[$t->warehouse_id] ?? '?').' · '.$all.' boxes'
                        .($k === 'g' ? ' · '.$left.' not unloaded' : ($all ? ' · done' : ' · empty')).' · '.$t->created_at?->format('M j');
                }
                foreach ((clone $q)->get(['id', 'user_whid']) as $t) {
                    $p = $whs[$t->user_whid] ?? 'No warehouse';
                    $places[$p] = ($places[$p] ?? 0) + 1;
                }
            } else {
                $rows = (clone $q)->with(['deliverylog:id,trip_number,is_active,logistichub_id', 'invdata:id,invoice,is_returned'])->latest('id')->take($show)->get();
                foreach ($rows as $r) {
                    $items[] = $r->invoice.' · trip '.$r->deliverylog?->trip_number.' ('.($r->deliverylog?->is_active ? 'open' : 'closed').')'
                        .($r->is_loaded ? ' · loaded' : '').($r->invdata?->is_returned ? ' · returned' : '').' · added '.$r->created_at?->format('M j');
                }
                foreach ((clone $q)->with('deliverylog:id,logistichub_id')->get(['id', 'deliverylog_id']) as $r) {
                    $p = $hubs[$r->deliverylog?->logistichub_id] ?? 'No hub';
                    $places[$p] = ($places[$p] ?? 0) + 1;
                }
            }
            $groups[$k] = ['n' => $n, 'items' => $items];
            self::GROUPS[$k][2] ? $office += $n : $fix += $n;
        }
        arsort($places);

        return ['groups' => $groups, 'fix' => $fix, 'office' => $office, 'places' => $places, 'at' => now()->toIso8601String()];
    }

    /** Fix A, A2, B, C, E/F. A backup of every row first. Returns [n per group, backup file]. */
    public static function fix(?User $by): array
    {
        $q = static::queries();
        $take = fn (string $k) => isset($q[$k]) ? (clone $q[$k])->get() : collect();
        $a = $take('a');
        $a2 = $take('a2');
        $b = $take('b');
        $c = $take('c');
        $ef = $take('ef');

        $file = 'fix-stale-'.now()->format('Y-m-d-His').'.json';
        Storage::disk('local')->put($file, json_encode([
            'at' => now()->toIso8601String(), 'by' => $by?->email,
            'a' => $a->map->getAttributes()->values(), 'a2' => $a2->map->getAttributes()->values(),
            'b' => $b->pluck('invoice_id'), 'c' => $c->pluck('invoice_id'),
            'ef' => $ef->map(fn ($t) => ['id' => $t->id, 'trip_number' => $t->trip_number, 'is_active' => $t->is_active])->values(),
        ], JSON_PRETTY_PRINT));

        DB::transaction(function () use ($a, $a2, $b, $c, $ef, $by) {
            foreach ($a->concat($a2)->unique('id') as $row) {
                $no = Deliverylog::whereKey($row->deliverylog_id)->value('trip_number');
                Invoice::whereKey($row->invoice_id)->update(['is_assigned' => false]);
                $row->delete(); // Box history writes “taken off the trip”; a waiting Load status is cancelled
                BoxEvents::log((int) $row->invoice_id, 'office', 'Taken off old trip '.$no, ['user' => $by, 'detail' => 'Dev › Maintenance › Clean old trips', 'result' => 'info']);
            }
            Invoice::whereIn('id', $b->pluck('invoice_id')->merge($c->pluck('invoice_id'))->unique()->all())->update(['is_assigned' => true]);
            foreach ($ef as $t) {
                $t->forceFill(['is_active' => false])->save();
            }
        });
        \App\Support\Dev\Dev::log('tool', ['tool' => 'clean_old_trips', 'a' => $a->count(), 'a2' => $a2->count(), 'b' => $b->count(), 'c' => $c->count(), 'ef' => $ef->count(), 'file' => $file]);

        return ['a' => $a->count(), 'a2' => $a2->count(), 'b' => $b->count(), 'c' => $c->count(), 'ef' => $ef->count(),
            'total' => $a->concat($a2)->unique('id')->count() + $b->count() + $c->count() + $ef->count(), 'file' => $file];
    }

    /**
     * Assign invoices: the old trip a box was left on, and whether Add may move it.
     *
     * @return array{trip: string, why: string, move: bool}|null
     */
    public static function leftOn(Invoice $box): ?array
    {
        $row = static::rows()->where('invoice_id', $box->id)->with('deliverylog:id,trip_number,is_active')->latest('id')->first();
        if (! $row || ! $row->deliverylog) {
            return null;
        }
        $returned = $box->is_returned && ! $box->is_assigned && ! $row->is_delivered;
        $closed = ! $row->deliverylog->is_active;
        if ($row->is_delivered) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'delivered', 'move' => false];
        }
        if ($returned) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'returned', 'move' => true];
        }
        if ($closed && ! $row->is_loaded) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'closed, not loaded', 'move' => true];
        }
        if ($closed) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'loaded, closed', 'move' => false];
        }

        return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'open', 'move' => false];
    }

    /** Take a movable box off its old trip (used by Add on Assign invoices). Returns the old trip number. */
    public static function release(Invoice $box, ?User $by = null): ?string
    {
        $left = static::leftOn($box);
        if (! $left || ! $left['move']) {
            return null;
        }
        foreach (static::rows()->where('invoice_id', $box->id)->get() as $row) {
            if ($row->is_delivered) {
                return null;
            }
            $row->delete();
        }
        BoxEvents::log($box, 'office', 'Moved from old trip '.$left['trip'], ['user' => $by, 'detail' => 'Assign invoices · '.$left['why'], 'result' => 'info']);

        return $left['trip'];
    }

    /** Why on floor › Loaded on a closed trip (group D) for one warehouse (null: every warehouse). */
    public static function officeRows(?int $warehouseId, int $limit = 60): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $q = static::queries()['d'];
        if ($warehouseId !== null) {
            $q->whereIn('invoice_id', Invoice::query()->where('warehouse_id', $warehouseId)->select('id'));
        }

        $tripCols = 'deliverylog:'.implode(',', array_filter(['id', 'trip_number', 'is_active', 'updated_at', Schema::hasColumn('deliverylogs', 'closed_at') ? 'closed_at' : null]));

        return $q->with([$tripCols, 'invdata:id,invoice,receiver_city,receiver_province,warehouse_id'])
            ->latest('id')->take($limit)->get()
            ->map(fn (Tripinvoice $r) => ['id' => (int) $r->invoice_id, 'row' => $r->id, 'code' => $r->invoice,
                'trip' => (string) $r->deliverylog?->trip_number,
                'closed' => ($c = $r->deliverylog?->closed_at ?? $r->deliverylog?->updated_at) ? \Illuminate\Support\Carbon::parse($c)->format('M j') : null,
                'loaded' => trim(($r->loaded_at ? \Illuminate\Support\Carbon::parse($r->loaded_at)->format('g:i A') : '').($r->loaded_by ? ' · by '.\App\Support\Speed\Memo::get('users:first', (int) $r->loaded_by, fn () => User::whereKey($r->loaded_by)->value('first_name')) : '')) ?: 'Loaded',
                'city' => Str::title((string) $r->invdata?->receiver_city)]);
    }

    public static function officeCount(?int $warehouseId): int
    {
        if (! static::ready()) {
            return 0;
        }
        $q = static::queries()['d'];
        if ($warehouseId !== null) {
            $q->whereIn('invoice_id', Invoice::query()->where('warehouse_id', $warehouseId)->select('id'));
        }

        return $q->count();
    }

    /** Group D › It is here: off the closed trip, back in the warehouse for the next trip. */
    public static function hereFromLoaded(int $invoiceId, ?User $by): ?string
    {
        $row = static::queries()['d']->where('invoice_id', $invoiceId)->with('deliverylog:id,trip_number')->latest('id')->first();
        if (! $row) {
            return null;
        }
        $no = $row->deliverylog?->trip_number;
        DB::transaction(function () use ($row, $invoiceId) {
            Invoice::whereKey($invoiceId)->update(['is_assigned' => false]);
            $row->delete();
        });
        BoxEvents::log($invoiceId, 'office', 'It is here: off closed trip '.$no, ['user' => $by, 'detail' => 'Loaded on the trip, never delivered · Inventory › Why on floor', 'result' => 'info']);

        return 'Here · off trip '.$no;
    }

    /** Part 81: a transfer trip closes by itself when every box is unloaded at the other warehouse. */
    public static function register(): void
    {
        Whtripinvoice::saved(function (Whtripinvoice $w): void {
            try {
                if ($w->wasChanged('is_unloaded') && $w->is_unloaded && $w->whdeliverylog_id
                    && ! Whtripinvoice::where('whdeliverylog_id', $w->whdeliverylog_id)->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))->exists()) {
                    $trip = Whdeliverylog::find($w->whdeliverylog_id);
                    if ($trip && $trip->is_active) {
                        $trip->forceFill(['is_active' => false])->save();
                    }
                }
            } catch (\Throwable $e) {
                report($e); // never stop an unload scan
            }
        });
    }
}
DISPATCH_FILE_END_15

# ---------------------------------------------------------------- database/migrations/2026_12_27_000087_speed_indexes_part153.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_27_000087_speed_indexes_part153.php' <<'DISPATCH_FILE_END_16'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/**
 * Part 153 (speed): box history looked up by trip (Delivery trips page, 1.5 s) and fuel fills by truck.
 * Only adds indexes; no data changes.
 */
return new class extends Migration
{
    private function has(string $table, string $name): bool
    {
        return collect(Schema::getIndexes($table))->contains(fn ($i) => $i['name'] === $name);
    }

    public function up(): void
    {
        if (Schema::hasTable('box_events') && ! $this->has('box_events', 'box_events_ref_type_ref_id_index')) {
            Schema::table('box_events', fn (Blueprint $t) => $t->index(['ref_type', 'ref_id']));
        }
        if (Schema::hasTable('fuel_fills') && Schema::hasColumn('fuel_fills', 'km_since') && ! $this->has('fuel_fills', 'fuel_fills_truck_id_km_since_index')) {
            Schema::table('fuel_fills', fn (Blueprint $t) => $t->index(['truck_id', 'km_since']));
        }
    }

    public function down(): void
    {
        if (Schema::hasTable('box_events') && $this->has('box_events', 'box_events_ref_type_ref_id_index')) {
            Schema::table('box_events', fn (Blueprint $t) => $t->dropIndex(['ref_type', 'ref_id']));
        }
        if (Schema::hasTable('fuel_fills') && $this->has('fuel_fills', 'fuel_fills_truck_id_km_since_index')) {
            Schema::table('fuel_fills', fn (Blueprint $t) => $t->dropIndex(['truck_id', 'km_since']));
        }
    }
};
DISPATCH_FILE_END_16

# ---------------------------------------------------------------- tests/Feature/SpeedPart153Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SpeedPart153Test.php' <<'DISPATCH_FILE_END_17'
<?php

use App\Models\Photos\PhotoFile;
use App\Support\Photos\Storage\PhotoStore;
use App\Support\Speed\Memo;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Support\Facades\DB;

uses(RefreshDatabase::class);

// Part 153 (speed): pages asked the database the same thing for every row.

it('remembers a lookup for the page and forgets it when the table changes', function () {
    $n = 0;
    $load = function () use (&$n) {
        $n++;

        return DB::table('app_settings')->count();
    };
    $before = Memo::get('app_settings:count', 1, $load);
    Memo::get('app_settings:count', 1, $load);
    expect($n)->toBe(1);

    DB::table('app_settings')->insert(['key' => 'speed.test', 'value' => json_encode(1)]);
    expect(Memo::get('app_settings:count', 1, $load))->toBe($before + 1)->and($n)->toBe(2);

    // another table does not forget it
    Memo::get('other+app_settings:x', 1, fn () => 'a');
    DB::table('users')->where('id', -1)->update(['first_name' => 'x']);
    expect(Memo::get('other+app_settings:x', 1, fn () => 'b'))->toBe('a');
    DB::table('app_settings')->where('key', 'speed.test')->delete();
    expect(Memo::get('other+app_settings:x', 1, fn () => 'b'))->toBe('b');
});

it('loads a whole photo folder with one query after 20 photos', function () {
    PhotoStore::forgetMemo();
    foreach (range(1, 40) as $i) {
        PhotoFile::create(['disk' => 'public', 'path' => "invoiceissue-attachments/p{$i}.jpg", 'place' => 'tmp']);
    }
    PhotoStore::forgetMemo();
    DB::enableQueryLog();
    DB::flushQueryLog();
    foreach (range(1, 60) as $i) { // 20 more are not in the table: on the server
        PhotoStore::placeOf('public', "invoiceissue-attachments/p{$i}.jpg");
    }
    $asked = collect(DB::getQueryLog())->filter(fn ($q) => str_contains($q['query'], 'photo_files'))->count();
    expect($asked)->toBeLessThan(25);
});

it('counts every section with one query and skips the bucket on Invoice issues', function () {
    expect(file_get_contents(app_path('Filament/Warehouse/Pages/Sections.php')))->toContain('SectionCount::expectedCounts($ids)')
        ->and(file_get_contents(app_path('Support/Boards/IssueBoard.php')))->toContain("PhotoStore::quickExists('public', \$path)")
        ->and(file_get_contents(app_path('Support/TripFlow.php')))->toContain("Memo::get('deliverylogs:running'");
});
DISPATCH_FILE_END_17

# ---------------------------------------------------------------- app/Support/Boxes/SectionCount.php
mkdir -p 'app/Support/Boxes'
cat > 'app/Support/Boxes/SectionCount.php' <<'DISPATCH_FILE_END_18'
<?php

namespace App\Support\Boxes;

use App\Models\Boxes\WhCount;
use App\Models\Boxes\WhCountScan;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\Whtripinvoice;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * Count a section: scan every box on it. Boxes that belong elsewhere are moved here
 * (the system now says they are in this section). Missing boxes are listed at the end.
 */
class SectionCount
{
    protected static function saved(): string
    {
        return CountFlags::ready() ? ' Saved for the office.' : '';
    }

    public static function ready(): bool
    {
        return Schema::hasTable('wh_counts');
    }

    /** Boxes the system says are in this section now (not on a loaded truck, not delivered). */
    public static function expected(WhSection $s): Builder
    {
        return static::onShelf(Invoice::query()->where('wh_section_id', $s->id));
    }

    /**
     * Part 130 (speed): the boxes on the shelf — verified, not delivered, not loaded on a trip or a moving transfer.
     * NOT EXISTS per box (uses the invoice_id index) in place of NOT IN over every loaded row (2 s for the count list).
     */
    public static function onShelf(Builder $q): Builder
    {
        return $q->where('invoices.is_verified', true)
            ->where(fn ($w) => $w->where('invoices.is_delivered', false)->orWhereNull('invoices.is_delivered'))
            ->whereNotExists(fn ($x) => $x->selectRaw('1')->from('tripinvoices')->whereColumn('tripinvoices.invoice_id', 'invoices.id')->where('tripinvoices.is_loaded', true))
            ->whereNotExists(fn ($x) => $x->selectRaw('1')->from('whtripinvoices')->whereColumn('whtripinvoices.invoice_id', 'invoices.id')
                ->where('whtripinvoices.is_loaded', true)->where('whtripinvoices.is_unloaded', false));
    }

    /** Part 130: boxes on the shelf of many sections, in one question. @return array<int, int> section id => boxes */
    public static function expectedCounts(array $sectionIds): array
    {
        if (! $sectionIds) {
            return [];
        }

        return static::onShelf(Invoice::query()->whereIn('invoices.wh_section_id', $sectionIds))->toBase()
            ->selectRaw('invoices.wh_section_id as s, count(*) as n')->groupBy('invoices.wh_section_id')
            ->pluck('n', 's')->map(fn ($n) => (int) $n)->all();
    }

    /** The open count, if one was started. */
    public static function current(WhSection $s): ?WhCount
    {
        return WhCount::where('wh_section_id', $s->id)->whereNull('finished_at')->latest('id')->first();
    }

    /** The open count of the section (every phone joins the same one). */
    public static function open(WhSection $s): WhCount
    {
        return WhCount::where('wh_section_id', $s->id)->whereNull('finished_at')->latest('id')->first()
            ?? WhCount::create(['wh_section_id' => $s->id, 'user_id' => Auth::id()]);
    }

    /**
     * @return array{status: string, message: string, invoice: ?Invoice}
     */
    /** @param  int|null  $pin  the box (invoice id) picked in Which one? (board 58) */
    public static function scan(WhCount $count, string $code, ?int $warehouseId, ?int $pin = null): array
    {
        $s = $count->section;
        // two boxes can share a number (board 57/58): the one meant for this section, not delivered, first
        $all = Invoice::with('whSection:id,code')->where('invoice', $code)
            ->when($warehouseId, fn ($q) => $q->where(fn ($q) => $q->where('warehouse_id', $warehouseId)->orWhereNull('warehouse_id')))
            ->orderByRaw('case when wh_section_id = ? then 0 else 1 end', [$s->id])
            ->orderByRaw('coalesce(is_delivered, 0) asc')
            ->latest('id')->get();
        $counted = $all->isEmpty() ? collect() : WhCountScan::where('wh_count_id', $count->id)->whereIn('invoice_id', $all->pluck('id'))->pluck('invoice_id');
        $open = $all->filter(fn ($b) => ! $b->is_delivered && ! $counted->contains($b->id))->values();
        if (! $pin && $open->count() > 1) {
            return ['status' => 'which', 'message' => $open->count()." boxes have number {$code}. Which one?", 'invoice' => null, 'boxes' => $open];
        }
        $box = ($pin ? $all->firstWhere('id', $pin) : null) ?? $open->first() ?? $all->first();
        if (! $box) {
            CountFlags::flag('section', $count->id, null, $code, 'unknown', 'Walang ganitong box sa bodegang ito.', ['warehouse_id' => $s->warehouse_id]);

            return ['status' => 'danger', 'message' => "{$code} is not in this warehouse. Keep it aside.".static::saved(), 'invoice' => null];
        }
        $place = ['warehouse_id' => $s->warehouse_id];
        if ($box->is_delivered) {
            // part 48 (board 88): every orange is saved for the office, no one has to write it down
            $d = Tripinvoice::with('deliverer:id,first_name,last_name')->where('invoice_id', $box->id)->where('is_delivered', true)->latest('id')->first();
            $when = $d?->delivered_at?->format('M j, g:i A');
            CountFlags::flag('section', $count->id, $box, $code, 'delivered', 'Na-deliver'.($when ? ' noong '.$when : '').($d?->deliverer ? ' ni '.trim($d->deliverer->first_name.' '.$d->deliverer->last_name) : '').'. Baka maling pindot o ibang box ang naiabot.', $place);

            return ['status' => 'warning', 'message' => "{$code} was already delivered. Take it out and tell the office.".static::saved(), 'invoice' => $box];
        }
        if (Tripinvoice::where('invoice_id', $box->id)->where('is_loaded', true)->exists()) {
            $trip = Tripinvoice::with('deliverylog:id,trip_number,taken_at')->where('invoice_id', $box->id)->where('is_loaded', true)->latest('id')->first();
            $no = $trip?->deliverylog?->trip_number;
            $left = $trip?->deliverylog?->taken_at;
            CountFlags::flag('section', $count->id, $box, $code, 'trip', 'Naka-load sa '.$no.($left ? ' · umalis '.$left->format('M j, g:i A') : ' · hindi pa umaalis').'. Naiwan ang box sa bodega.', $place);

            return ['status' => 'warning', 'message' => "{$code} is loaded on trip {$no}. It should be on the truck.".static::saved(), 'invoice' => $box];
        }
        $wt = Whtripinvoice::with('whdeliverylog.warehouse')->where('invoice_id', $box->id)->where('is_loaded', true)->where('is_unloaded', false)->latest('id')->first();
        if ($wt) {
            // part 48: a box loaded on a transfer truck to another warehouse, but still here
            $no = $wt->whdeliverylog?->trip_number;
            $to = $wt->whdeliverylog?->warehouse?->name;
            CountFlags::flag('section', $count->id, $box, $code, 'transfer', 'Naka-load sa transfer '.$no.($to ? ' papuntang '.$to : '').' · hindi pa na-receive doon.', $place);

            return ['status' => 'warning', 'message' => "{$code} is loaded on transfer {$no}".($to ? " to {$to}" : '').'. It should be on that truck.'.static::saved(), 'invoice' => $box];
        }
        $prev = WhCountScan::where('wh_count_id', $count->id)->where('invoice_id', $box->id)->first();
        if ($prev) {
            return ['status' => 'warning', 'message' => "{$code} was already counted. Not counted again.", 'invoice' => $box];
        }
        $from = $box->wh_section_id && (int) $box->wh_section_id !== (int) $s->id ? $box->whSection : null;
        WhCountScan::create(['wh_count_id' => $count->id, 'invoice_id' => $box->id, 'user_id' => Auth::id(), 'moved_from' => $from?->id ?? ($box->wh_section_id ? null : 0), 'created_at' => now()]);
        if ((int) $box->wh_section_id !== (int) $s->id) {
            $box->forceFill(['wh_section_id' => $s->id, 'sectioned_at' => now(), 'is_verified' => true])->save();

            return ['status' => 'success', 'message' => "{$code} moved to section {$s->code}".($from ? " (it was in {$from->code})" : '').'.', 'invoice' => $box];
        }

        return ['status' => 'success', 'message' => "{$code} counted in section {$s->code}.", 'invoice' => $box];
    }

    /** @return array{expected: int, found: int, missing: list<string>, moved: int} */
    public static function result(WhCount $count): array
    {
        $scanned = WhCountScan::where('wh_count_id', $count->id)->pluck('invoice_id')->all();
        $missing = static::expected($count->section)->whereNotIn('id', $scanned ?: [0])->orderBy('invoice')->pluck('invoice')->all();
        $moved = WhCountScan::where('wh_count_id', $count->id)->whereNotNull('moved_from')->count();

        return ['expected' => count($scanned) - $moved + count($missing), 'found' => count($scanned), 'missing' => $missing, 'moved' => $moved];
    }

    public static function finish(WhCount $count): array
    {
        $r = static::result($count);
        // part 48: the missing boxes go to the office list too (Missing tab, Excel)
        if (CountFlags::ready() && $r['missing']) {
            $s = $count->section;
            $boxes = static::expected($s)->whereIn('invoice', $r['missing'])->get(['id', 'invoice', 'container_id']);
            foreach ($boxes as $b) {
                CountFlags::flag('section', $count->id, $b, $b->invoice, 'missing', 'Nasa system bilang Section '.$s->code.', pero hindi na-scan sa count na ito.', ['warehouse_id' => $s->warehouse_id]);
            }
        }
        $count->update(['expected' => $r['expected'], 'found' => $r['found'], 'missing' => count($r['missing']), 'moved_in' => $r['moved'], 'finished_at' => now()]);

        return $r;
    }
}
DISPATCH_FILE_END_18

# ---------------------------------------------------------------- app/Filament/Shared/SectionCountStation.php
mkdir -p 'app/Filament/Shared'
cat > 'app/Filament/Shared/SectionCountStation.php' <<'DISPATCH_FILE_END_19'
<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Boxes\WhCountScan;
use App\Models\Boxes\WhSection;
use App\Models\User;
use App\Support\Boxes\SectionCount;
use App\Support\Boxes\Sections;
use Filament\Pages\Page;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/** Scan app · Count a section: scan the boxes on it; boxes from elsewhere are moved here. */
class SectionCountStation extends Page
{
    use ScansInvoices;

    protected string $view = 'filament.pages.scaninvoice';

    protected static bool $shouldRegisterNavigation = false;

    public ?array $route = null;

    protected function selectionField(): ?string
    {
        return 'wh_section_id';
    }

    protected function selectionLabel(): string
    {
        return 'a section';
    }

    protected function section(): ?WhSection
    {
        return Sections::of(Auth::user()?->warehouse_id)->firstWhere('id', (int) ($this->data['wh_section_id'] ?? 0));
    }

    protected function handleScan(string $code): void
    {
        $s = $this->section();
        if (! $s) {
            $this->scanResult('danger', 'That section is not in your warehouse.');

            return;
        }
        if (str_starts_with($code, 'SEC-')) {
            $this->scanResult('warning', 'That is a section label. Scan the boxes on this section.');

            return;
        }
        $r = SectionCount::scan(SectionCount::open($s), $code, Auth::user()?->warehouse_id, $this->pinInvoice);
        if ($r['status'] === 'which') {
            $this->askWhich($code, $r['boxes']);

            return;
        }
        $this->route = Sections::tile($s);
        $this->scanResult($r['status'], $r['message'], $r['invoice']);
    }

    public function progress(): array
    {
        $s = $this->section();
        if (! $s) {
            return ['loaded' => 0, 'total' => 0];
        }
        $c = SectionCount::current($s);
        if (! $c) {
            return ['loaded' => 0, 'total' => SectionCount::expected($s)->count()];
        }
        $r = SectionCount::result($c);

        return ['loaded' => $r['found'], 'total' => max($r['expected'], $r['found'])];
    }

    /** Done screen: what is missing, and close the count. */
    public function countResult(): ?array
    {
        $s = $this->section();

        $c = $s ? SectionCount::current($s) : null;

        if (! $c) {
            return null;
        }
        // part 48 (board 88): what was saved for the office while counting
        $needs = \App\Support\Boxes\CountFlags::ready() ? \App\Models\Boxes\CountFlag::where('count_type', 'section')->where('count_id', $c->id)->where('kind', '!=', 'missing')->get()
            ->map(fn ($f) => ['code' => $f->code, 'kind' => \App\Support\Boxes\CountFlags::label($f->kind)])->all() : [];

        return SectionCount::result($c) + ['code' => $s->code, 'needs' => $needs];
    }

    public function closeCount(): ?array
    {
        $s = $this->section();

        $c = $s ? SectionCount::current($s) : null;

        return $c ? SectionCount::finish($c) : null;
    }

    public function team(): array
    {
        $s = $this->section();
        if (! $s) {
            return [];
        }
        $c = SectionCount::current($s);
        if (! $c) {
            return [];
        }
        $counts = WhCountScan::where('wh_count_id', $c->id)->whereNotNull('user_id')->selectRaw('user_id, count(*) n')->groupBy('user_id')->pluck('n', 'user_id');
        $names = User::whereIn('id', $counts->keys())->pluck('first_name', 'id');

        return $counts->sortDesc()->map(fn ($n, $uid) => ['name' => (int) $uid === Auth::id() ? 'You' : ($names[$uid] ?? '?'), 'n' => (int) $n, 'me' => (int) $uid === Auth::id()])->values()->all();
    }

    public function household(): array
    {
        return [];
    }

    public function photoStep(): ?string
    {
        return null;
    }

    public function photoContext(): array
    {
        return [];
    }

    public function appChoices(): Collection
    {
        $secs = Sections::of(Auth::user()?->warehouse_id);
        $n = SectionCount::expectedCounts($secs->pluck('id')->all()); // Part 130: one question for all

        return $secs->map(fn (WhSection $s) => [
            'id' => $s->id, 'name' => 'Section '.$s->code.' · '.$s->name, 'active' => true,
            'sub' => ($n[$s->id] ?? 0).' boxes here',
        ])->values();
    }

    /** Part 130 (speed): progress of every section of the list together; only an open count asks more. */
    public function progressMany(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $n = SectionCount::expectedCounts($ids);
        $open = \App\Models\Boxes\WhCount::query()->whereIn('wh_section_id', $ids)->whereNull('finished_at')->pluck('wh_section_id')->unique()->all();
        $out = [];
        foreach ($ids as $id) {
            $out[(int) $id] = ['loaded' => 0, 'total' => $n[$id] ?? 0];
        }
        foreach ($open as $sid) {
            if (($s = WhSection::find($sid)) && ($c = SectionCount::current($s))) {
                $r = SectionCount::result($c);
                $out[(int) $sid] = ['loaded' => $r['found'], 'total' => max($r['expected'], $r['found'])];
            }
        }

        return $out;
    }
}
DISPATCH_FILE_END_19

# ---------------------------------------------------------------- tests/Feature/ScanSpeedPart130Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ScanSpeedPart130Test.php' <<'DISPATCH_FILE_END_20'
<?php

use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Support\Boxes\SectionCount;
use Database\Seeders\DemoSeeder;
use Illuminate\Foundation\Testing\RefreshDatabase;

uses(RefreshDatabase::class);

/** Part 130 (speed): the section count list counts every section in one question, the same numbers as before. */
it('counts the boxes of many sections at once, the same as one by one', function () {
    $this->seed(DemoSeeder::class);
    $wh = (int) Invoice::whereNotNull('warehouse_id')->value('warehouse_id');
    $a = WhSection::create(['warehouse_id' => $wh, 'code' => 'SPA', 'name' => 'A', 'kind' => 'area', 'provinces' => []]);
    $b = WhSection::create(['warehouse_id' => $wh, 'code' => 'SPB', 'name' => 'B', 'kind' => 'area', 'provinces' => []]);
    $ids = Invoice::where('is_delivered', false)->orderBy('id')->take(5)->pluck('id');
    Invoice::whereIn('id', $ids->take(3))->update(['wh_section_id' => $a->id, 'is_verified' => true]);
    Invoice::whereIn('id', $ids->slice(3))->update(['wh_section_id' => $b->id, 'is_verified' => true]);

    $many = SectionCount::expectedCounts([$a->id, $b->id]);
    expect($many[$a->id] ?? 0)->toBe(SectionCount::expected($a)->count())
        ->and($many[$b->id] ?? 0)->toBe(SectionCount::expected($b)->count());
});
DISPATCH_FILE_END_20

echo "▶ Updating the database"
php artisan migrate --force

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="Part153|ScanSpeedPart130|PhotoStorage|Damage|WarehouseCount|TripSteps|CrewBoard|CityTrip|PutBack" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
