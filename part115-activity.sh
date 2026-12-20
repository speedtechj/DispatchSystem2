#!/usr/bin/env bash
#
# Dispatch System — Part 115: Activity (audit log)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part115-activity.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 10 files"

# ---------------------------------------------------------------- app/Filament/Pages/ActivityLogs.php
mkdir -p 'app/Filament/Pages'
cat > 'app/Filament/Pages/ActivityLogs.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Pages;

use App\Models\Activity\ActivityLog;
use App\Models\Logistichub;
use App\Support\Activity\Activity;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Support\Facades\Auth;
use Symfony\Component\HttpFoundation\StreamedResponse;
use UnitEnum;

/** Part 115 (board 147): Activity, what each hub (and the office for a hub) did. Read only. */
class ActivityLogs extends Page implements HasTable
{
    use InteractsWithTable;

    protected string $view = 'filament.activity.log';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedClipboardDocumentList;

    protected static ?string $navigationLabel = 'Activity';

    protected static ?string $title = 'Activity';

    protected static ?string $slug = 'activity';

    protected static ?int $navigationSort = 94;

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return Activity::ready() && $u && ($u->is_admin || $u->hasRole('super_admin'));
    }

    public function table(Table $table): Table
    {
        $hubs = Logistichub::orderBy('hub_name')->pluck('hub_name', 'id');

        return $table
            ->query(ActivityLog::query())
            ->defaultSort('id', 'desc')
            ->paginated([25, 50, 100])
            ->columns([
                TextColumn::make('created_at')->label('When')->dateTime('M j, g:i A')->sortable(),
                TextColumn::make('user_name')->label('Who')->searchable()
                    ->formatStateUsing(fn ($state, ActivityLog $r) => $r->who())
                    ->description(fn (ActivityLog $r) => ($r->hub_id && $r->user_hub_id && (int) $r->hub_id !== (int) $r->user_hub_id ? 'for ' : '').($hubs[$r->hub_id] ?? $hubs[$r->user_hub_id] ?? '')),
                TextColumn::make('kind')->label('Kind')->badge()
                    ->formatStateUsing(fn ($state) => ActivityLog::KINDS[$state] ?? $state)
                    ->color(fn ($state, ActivityLog $r) => $r->action === 'deleted' ? 'danger' : ($r->hub_id && $r->user_hub_id && (int) $r->hub_id !== (int) $r->user_hub_id ? 'warning' : ($state === 'box' ? 'info' : 'gray'))),
                TextColumn::make('label')->label('What changed')->wrap()->searchable()
                    ->formatStateUsing(fn ($state, ActivityLog $r) => $r->whatChanged()),
            ])
            ->recordUrl(fn (ActivityLog $r) => match (true) {
                (bool) $r->trip_id => rescue(fn () => Trip::getUrl(['trip' => $r->trip_id]), null, false),
                $r->subject_type === 'box' && $r->subject_id => rescue(fn () => BoxHistory::getUrl(['code' => \App\Models\Invoice::whereKey($r->subject_id)->value('invoice')]), null, false),
                default => null,
            })
            ->filters([
                SelectFilter::make('hub')->label('Hub')->options($hubs->all())
                    ->query(fn ($q, array $d) => filled($d['value'] ?? null) ? $q->where(fn ($q) => $q->where('hub_id', $d['value'])->orWhere(fn ($q) => $q->whereNull('hub_id')->where('user_hub_id', $d['value']))) : $q),
                SelectFilter::make('user_id')->label('Who')->searchable()
                    ->options(fn () => ActivityLog::query()->whereNotNull('user_id')->distinct()->orderBy('user_name')->pluck('user_name', 'user_id')->all()),
                SelectFilter::make('kind')->label('Kind')->options(ActivityLog::KINDS),
                SelectFilter::make('when')->label('When')->default('week')
                    ->options(['today' => 'Today', 'week' => 'Last 7 days', 'month' => 'Last 30 days', 'all' => 'All'])
                    ->query(fn ($q, array $d) => match ($d['value'] ?? 'week') {
                        'today' => $q->whereDate('created_at', today()),
                        'month' => $q->where('created_at', '>=', now()->subDays(30)),
                        'all' => $q,
                        default => $q->where('created_at', '>=', now()->subDays(7)),
                    }),
            ], layout: \Filament\Tables\Enums\FiltersLayout::AboveContent)
            ->headerActions([
                Action::make('csv')->label('Export CSV')->icon('heroicon-o-arrow-down-tray')->color('gray')
                    ->action(fn () => $this->csv()),
            ]);
    }

    protected function csv(): StreamedResponse
    {
        $rows = $this->getFilteredSortedTableQuery()->limit(20000)->get();
        $hubs = Logistichub::pluck('hub_name', 'id');

        return response()->streamDownload(function () use ($rows, $hubs) {
            $out = fopen('php://output', 'w');
            fputcsv($out, ['When', 'Who', 'Hub', 'For hub', 'Kind', 'What changed']);
            foreach ($rows as $r) {
                fputcsv($out, [$r->created_at?->format('Y-m-d H:i'), $r->who(), $hubs[$r->user_hub_id] ?? '', $hubs[$r->hub_id] ?? '',
                    ActivityLog::KINDS[$r->kind] ?? $r->kind, $r->whatChanged()]);
            }
            fclose($out);
        }, 'activity-'.now()->format('Ymd-His').'.csv', ['Content-Type' => 'text/csv']);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripPage.php' <<'DISPATCH_FILE_END_1'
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
                ->label('Boxes & edit')
                ->color('gray')
                ->icon(Heroicon::PencilSquare)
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

        return $resource && $resource::hasPage('edit') ? $resource::getUrl('edit', ['record' => $trip]) : null;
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Models/Activity/ActivityLog.php
mkdir -p 'app/Models/Activity'
cat > 'app/Models/Activity/ActivityLog.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Models\Activity;

use Illuminate\Database\Eloquent\Model;

/** Part 115: one line of Activity. Read only: it is never updated or deleted from the app (only pruned after the keep time). */
class ActivityLog extends Model
{
    public const UPDATED_AT = null;

    public const KINDS = ['trip' => 'Trip', 'truck' => 'Truck', 'crew' => 'Crew', 'box' => 'Box status', 'settings' => 'Settings'];

    protected $guarded = ['id'];

    protected function casts(): array
    {
        return ['changes' => 'array', 'created_at' => 'datetime'];
    }

    /** "Ana Reyes" or "Jimmy (office) for Bayeta Hub". */
    public function who(): string
    {
        $name = $this->user_name ?: 'System';

        return $this->hub_id && $this->user_hub_id && (int) $this->hub_id !== (int) $this->user_hub_id ? $name.' (office)' : $name;
    }

    public function whatChanged(): string
    {
        $parts = collect($this->changes ?? [])->map(fn ($c) => $c['field'].': '.(($c['from'] ?? '') === '' ? '—' : $c['from']).' → '.(($c['to'] ?? '') === '' ? '—' : $c['to']));

        return trim($this->label.($parts->isNotEmpty() ? ' · '.$parts->join(' · ') : '').($this->note ? ' · '.$this->note : ''));
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Providers/AppServiceProvider.php
mkdir -p 'app/Providers'
cat > 'app/Providers/AppServiceProvider.php' <<'DISPATCH_FILE_END_3'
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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Activity/Activity.php
mkdir -p 'app/Support/Activity'
cat > 'app/Support/Activity/Activity.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Activity;

use App\Models\Activity\ActivityLog;
use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use Filament\Facades\Filament;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;

/**
 * Part 115 (board 147): Activity, an audit log. It only writes down what happens (model events and a few hooks);
 * it changes nothing in how the app works. A failure here never stops the user's work.
 */
class Activity
{
    /** What is written down for each model: field => label. */
    protected const WATCH = [
        Deliverylog::class => ['truck_id' => 'Truck', 'assigned_to' => 'Going to', 'route_id' => 'Route', 'departure_date' => 'Leaves', 'eta' => 'ETA',
            'is_lock' => 'Locked', 'is_active' => 'Open', 'release_reason' => 'Released', 'taken_at' => 'Taken'],
        Truck::class => ['plate_no' => 'Plate', 'capacity' => 'Capacity', 'reserve_pct' => 'Reserve %', 'is_active' => 'Active', 'logistichub_id' => 'Hub',
            'cargo_length_cm' => 'Cargo length', 'cargo_width_cm' => 'Cargo width', 'cargo_height_cm' => 'Cargo height'],
        User::class => ['is_active' => 'Active', 'is_crew' => 'Crew', 'logistichub_id' => 'Hub', 'warehouse_id' => 'Warehouse', 'workposition_id' => 'Position'],
        Logistichub::class => ['island' => 'Island', 'by_sea' => 'By sea', 'partner_pickup' => 'Partner picks up', 'port' => 'Port'],
    ];

    /** Box history steps that are a status (not every scan). */
    protected const BOX_STEPS = ['deliver', 'fail', 'undo', 'office', 'hub', 'issue'];

    protected static ?bool $ready = null;

    public static function ready(): bool
    {
        return static::$ready ??= Schema::hasTable('activity_logs');
    }

    public static function forget(): void
    {
        static::$ready = null;
    }

    public static function boot(): void
    {
        foreach (array_keys(static::WATCH) as $class) {
            $class::created(fn (Model $m) => static::model($m, 'created'));
            $class::updated(fn (Model $m) => static::model($m, 'changed'));
            $class::deleted(fn (Model $m) => static::model($m, 'deleted'));
        }
        Truckcrew::created(fn (Truckcrew $c) => static::team($c, '+'));
        Truckcrew::deleted(fn (Truckcrew $c) => static::team($c, '−'));
        // settings a person changed (not counters or states the app keeps by itself)
        AppSetting::saved(fn (AppSetting $s) => Auth::check() && ($s->wasChanged('value') || $s->wasRecentlyCreated)
            && ! preg_match('/(last|cache|state|seen|count|usage|token|secret|password|api|_key|key$|pass|smtp|_at$)/i', (string) $s->key) ? static::write([
            'kind' => 'settings', 'action' => 'changed', 'subject_type' => 'setting', 'label' => 'Setting '.$s->key,
            'changes' => [['field' => $s->key, 'from' => static::short($s->getOriginal('value')), 'to' => static::short($s->value)]],
        ]) : null);
        if (class_exists(\App\Models\Boxes\BoxEvent::class)) {
            \App\Models\Boxes\BoxEvent::created(function ($e) {
                if (in_array($e->step, static::BOX_STEPS, true)) {
                    static::write(['kind' => 'box', 'action' => $e->step, 'subject_type' => 'box', 'subject_id' => $e->invoice_id,
                        'hub_id' => $e->logistichub_id, 'trip_id' => $e->ref_type === 'trip' ? $e->ref_id : null,
                        'label' => (\App\Models\Invoice::whereKey($e->invoice_id)->value('invoice') ?? 'Box').' · '.$e->title,
                        'note' => $e->detail ? static::short($e->detail, 200) : null], (int) $e->user_id ?: null);
                }
            });
        }
    }

    /** The crew of a trip was set (Crew on this trip). */
    public static function crew(Deliverylog $trip, array $before, array $after, ?string $reason): void
    {
        $add = array_diff($after, $before);
        $del = array_diff($before, $after);
        if (! $add && ! $del) {
            return;
        }
        $names = User::whereIn('id', array_merge($add, $del))->get()->keyBy('id');
        $changes = [];
        foreach ($add as $id) {
            $changes[] = ['field' => 'Crew', 'from' => '', 'to' => $names[$id]?->full_name];
        }
        foreach ($del as $id) {
            $changes[] = ['field' => 'Crew', 'from' => $names[$id]?->full_name, 'to' => ''];
        }
        static::write(['kind' => 'crew', 'action' => 'changed', 'subject_type' => 'trip', 'subject_id' => $trip->id, 'trip_id' => $trip->id,
            'hub_id' => $trip->logistichub_id, 'label' => 'Trip '.$trip->trip_number.' crew', 'changes' => $changes, 'note' => $reason]);
    }

    protected static function team(Truckcrew $c, string $sign): void
    {
        $truck = Truck::find($c->truck_id);
        static::write(['kind' => 'crew', 'action' => 'changed', 'subject_type' => 'truck', 'subject_id' => $c->truck_id, 'hub_id' => $truck?->logistichub_id,
            'label' => 'Truck '.($truck?->plate_no ?? $c->truck_id).' team',
            'changes' => [['field' => 'Team', 'from' => $sign === '−' ? User::find($c->crew)?->full_name : '', 'to' => $sign === '+' ? User::find($c->crew)?->full_name : '']]]);
    }

    protected static function model(Model $m, string $action): void
    {
        $watch = static::WATCH[$m::class] ?? [];
        $changes = [];
        if ($action === 'changed') {
            foreach ($watch as $field => $label) {
                if ($m->wasChanged($field)) {
                    $changes[] = ['field' => $label, 'from' => static::value($field, $m->getOriginal($field)), 'to' => static::value($field, $m->getAttribute($field))];
                }
            }
            if (! $changes) {
                return; // nothing we watch changed (counts, times, …)
            }
        }
        [$kind, $label, $hub, $trip] = match ($m::class) {
            Deliverylog::class => ['trip', 'Trip '.$m->trip_number, $m->logistichub_id, $m->id],
            Truck::class => ['truck', 'Truck '.$m->plate_no, $m->logistichub_id, null],
            User::class => ['crew', 'User '.$m->full_name, $m->logistichub_id, null],
            Logistichub::class => ['settings', 'Hub '.$m->hub_name, $m->id, null],
            default => ['settings', class_basename($m), null, null],
        };
        static::write(['kind' => $kind, 'action' => $action, 'subject_type' => strtolower(class_basename($m)), 'subject_id' => $m->getKey(),
            'hub_id' => $hub, 'trip_id' => $trip, 'label' => $label.($action === 'changed' ? '' : ' '.$action), 'changes' => $changes ?: null]);
    }

    /** A readable value (ids become names). */
    protected static function value(string $field, mixed $v): string
    {
        if ($v === null || $v === '') {
            return '';
        }
        try {
            return match ($field) {
                'truck_id' => (string) (Truck::whereKey($v)->value('plate_no') ?? $v),
                'assigned_to', 'logistichub_id' => (string) (Logistichub::whereKey($v)->value('hub_name') ?? $v),
                'warehouse_id' => (string) (\App\Models\Warehouse::whereKey($v)->value('name') ?? $v),
                'workposition_id' => (string) (\App\Models\Workposition::whereKey($v)->value('position_description') ?? $v),
                'route_id' => (string) (\Illuminate\Support\Facades\DB::table('warehouse_routes')->where('id', $v)->value('name') ?? $v),
                'is_lock', 'is_active', 'is_crew', 'by_sea', 'partner_pickup' => $v ? 'yes' : 'no',
                'departure_date', 'eta', 'taken_at' => Carbon::parse($v)->format('M j'),
                default => static::short((string) $v),
            };
        } catch (\Throwable) {
            return static::short((string) $v);
        }
    }

    protected static function short(?string $v, int $max = 80): string
    {
        return \Illuminate\Support\Str::limit((string) $v, $max);
    }

    /** Write one line. Never throws. */
    public static function write(array $row, ?int $userId = null): void
    {
        try {
            if (! static::ready()) {
                return;
            }
            $u = $userId ? User::find($userId) : Auth::user();
            ActivityLog::create($row + [
                'user_id' => $u?->id, 'user_name' => $u?->full_name, 'user_hub_id' => $u?->logistichub_id,
                'panel' => rescue(fn () => Filament::getCurrentPanel()?->getId(), null, false),
                'created_at' => now(),
            ]);
            // keep time (default one year); pruned now and then
            if (random_int(1, 500) === 1) {
                ActivityLog::where('created_at', '<', now()->subDays(max(30, (int) AppSetting::get('activity.keep_days', 365))))->delete();
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/TripFlow.php
mkdir -p 'app/Support'
cat > 'app/Support/TripFlow.php' <<'DISPATCH_FILE_END_5'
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
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- database/migrations/2026_12_20_000081_activity_logs_part115.php
mkdir -p 'database/migrations'
cat > 'database/migrations/2026_12_20_000081_activity_logs_part115.php' <<'DISPATCH_FILE_END_6'
<?php

use Illuminate\Database\Migrations\Migration;
use Illuminate\Database\Schema\Blueprint;
use Illuminate\Support\Facades\Schema;

/** Part 115 (board 147): Activity, an audit log of what each hub (and the office for a hub) did. Read only. */
return new class extends Migration
{
    public function up(): void
    {
        if (Schema::hasTable('activity_logs')) {
            return;
        }
        Schema::create('activity_logs', function (Blueprint $t) {
            $t->id();
            $t->unsignedBigInteger('user_id')->nullable()->index();
            $t->string('user_name', 120)->nullable();
            $t->unsignedBigInteger('user_hub_id')->nullable();
            $t->string('panel', 20)->nullable();
            $t->unsignedBigInteger('hub_id')->nullable(); // the hub the record belongs to
            $t->string('kind', 20);                       // trip, truck, crew, box, settings
            $t->string('action', 20);                     // created, changed, deleted, …
            $t->string('subject_type', 40)->nullable();
            $t->unsignedBigInteger('subject_id')->nullable();
            $t->unsignedBigInteger('trip_id')->nullable()->index();
            $t->string('label', 160);
            $t->json('changes')->nullable();               // [{field, from, to}]
            $t->string('note', 255)->nullable();
            $t->timestamp('created_at')->nullable()->index();
            $t->index(['hub_id', 'created_at']);
            $t->index(['subject_type', 'subject_id']);
        });
    }

    public function down(): void
    {
        Schema::dropIfExists('activity_logs');
    }
};
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- resources/views/filament/activity/log.blade.php
mkdir -p 'resources/views/filament/activity'
cat > 'resources/views/filament/activity/log.blade.php' <<'DISPATCH_FILE_END_7'
<x-filament-panels::page>
    {{-- Part 115 (board 147) --}}
    <p style="margin: 0; color: #5b6b78; font-size: .9rem">What each hub did, and what the office did for a hub (marked “office”). Read only: nobody can edit or delete these lines. Tap a line to open the trip or box.</p>
    {{ $this->table }}
</x-filament-panels::page>
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/trips/trip.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/trip.blade.php' <<'DISPATCH_FILE_END_8'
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
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- tests/Feature/ActivityPart115Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ActivityPart115Test.php' <<'DISPATCH_FILE_END_9'
<?php

use App\Models\Activity\ActivityLog;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Truck;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\TripFlow;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 115 (board 147): Activity writes down what changed, with from → to. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Activity::forget();
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->trip = Deliverylog::firstOrFail();
});

it('writes trip and truck changes with from and to, and skips fields it does not watch', function () {
    $before = ActivityLog::count();
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    $line = ActivityLog::latest('id')->first();
    expect($line->kind)->toBe('trip')->and($line->trip_id)->toBe($this->trip->id)
        ->and($line->changes[0]['field'])->toBe('Locked')->and($line->user_name)->toBe($this->admin->full_name);

    $truck = Truck::firstOrFail();
    $truck->update(['capacity' => 120]);
    expect(ActivityLog::latest('id')->first()->whatChanged())->toContain('Capacity')->toContain('120');

    $n = ActivityLog::count();
    $this->trip->touch();
    expect(ActivityLog::count())->toBe($n)->and($n)->toBeGreaterThan($before);
});

it('marks what the office did for another hub', function () {
    $other = Logistichub::where('id', '!=', $this->admin->logistichub_id)->value('id');
    if (! $other) {
        $h = Logistichub::findOrFail($this->admin->logistichub_id)->replicate();
        $h->save();
        $other = $h->id;
    }
    $this->trip->forceFill(['logistichub_id' => $other])->saveQuietly();
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    expect(ActivityLog::latest('id')->first()->who())->toContain('(office)');
});

it('writes the crew change and shows the Activity page and the trip history', function () {
    if (TripFlow::ready()) {
        $driver = User::where('email', 'driver@example.com')->firstOrFail();
        TripFlow::setCrew($this->trip, [$driver->id]);
        TripFlow::setCrew($this->trip, []);
        expect(ActivityLog::where('kind', 'crew')->where('trip_id', $this->trip->id)->count())->toBeGreaterThanOrEqual(1);
    }
    $this->trip->update(['is_lock' => ! $this->trip->is_lock]);
    Livewire::test(\App\Filament\Pages\ActivityLogs::class)->assertOk()->assertSee('Trip '.$this->trip->trip_number);
});
DISPATCH_FILE_END_9

echo "▶ Updating the database"
php artisan migrate --force

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ActivityPart115Test|TripStepsTest|TripDeletePart114Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
