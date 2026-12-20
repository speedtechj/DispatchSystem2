#!/usr/bin/env bash
#
# Dispatch System — Part 115b+c + 116: Activity fixes + truck no limit
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part116-truck-no-limit.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 16 files"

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
                    ->query(fn ($query, array $data) => filled($data['value'] ?? null) ? $query->where(fn ($q) => $q->where('hub_id', $data['value'])->orWhere(fn ($q) => $q->whereNull('hub_id')->where('user_hub_id', $data['value']))) : $query),
                SelectFilter::make('user_id')->label('Who')->searchable()
                    ->options(fn () => ActivityLog::query()->whereNotNull('user_id')->distinct()->orderBy('user_name')->pluck('user_name', 'user_id')->all()),
                SelectFilter::make('kind')->label('Kind')->options(ActivityLog::KINDS),
                SelectFilter::make('when')->label('When')->default('week')
                    ->options(['today' => 'Today', 'week' => 'Last 7 days', 'month' => 'Last 30 days', 'all' => 'All'])
                    ->query(fn ($query, array $data) => match ($data['value'] ?? 'week') {
                        'today' => $query->whereDate('created_at', today()),
                        'month' => $query->where('created_at', '>=', now()->subDays(30)),
                        'all' => $query,
                        default => $query->where('created_at', '>=', now()->subDays(7)),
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

# ---------------------------------------------------------------- app/Filament/Resources/Trucks/Schemas/TruckForm.php
mkdir -p 'app/Filament/Resources/Trucks/Schemas'
cat > 'app/Filament/Resources/Trucks/Schemas/TruckForm.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Resources\Trucks\Schemas;

use App\Models\Logistichub;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\FileUpload;
use Filament\Forms\Components\MarkdownEditor;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Forms\Components\Toggle;
use Filament\Schemas\Components\Group;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Schema;

class TruckForm
{
    public static function configure(Schema $schema): Schema
    {
        return $schema
            ->components([
                Group::make()
                    ->schema([
                        \App\Filament\Shared\Trucks\OwnershipSection::make(),
                        Section::make('vehicles Information')
                            ->schema([
                                TextInput::make('category')
                                    ->hint('Ex. Ten Wheeler, Truck, Mini Truck or Van')
                                    ->hintColor('warning')
                                    ->hintIcon('heroicon-m-truck')
                                    ->required()
                                    ->maxLength(255),
                                TextInput::make('description')
                                    ->hint('Ex Brand, Color, Model')
                                    ->hintColor('warning')
                                    ->hintIcon('heroicon-m-truck')
                                    ->required()
                                    ->maxLength(255),
                                TextInput::make('registration_no')
                                    ->label('Registration Number')
                                    ->required()
                                    ->maxLength(255),
                                TextInput::make('plate_no')
                                    ->label('Plate Number')
                                    ->unique()
                                    ->required()
                                    ->maxLength(255),
                                // Select::make('logistichub_id')
                                // ->label('Logistic Hub/Location')
                                // ->options(Logistichub::query()->pluck('hub_name', 'id'))
                                // ->required(),
                                TextInput::make('capacity')
                                    ->label(fn () => \App\Support\BoxSizes::on() ? 'Capacity (space, in normal boxes)' : 'Capacity (boxes)')
                                    ->numeric()
                                    ->minValue(1)
                                    ->placeholder('60')
                                    ->helperText(fn () => \App\Support\BoxSizes::on()
                                        ? 'How many of your normal box fit. Bigger boxes take more space: Settings → Box sizes. Empty means no limit.'
                                        : 'About how many boxes fit. Used to plan trips; empty means no limit.'),
                                MarkdownEditor::make('Note')
                                    ->columnSpanFull(),
                            ]),

                    ]),
                Group::make()
                    ->schema([
                        Section::make('Other Information')
                            ->schema([
                                FileUpload::make('truck_picture')
                                    ->image()
                                    ->avatar()
                                    ->imageEditor()
                                    ->circleCropper()
                                    ->uploadingMessage('Uploading attachment...')
                                    ->openable()
                                    ->maxSize(1024)
                                    ->disk('public')
                                    ->directory('trucks')
                                    ->visibility('private')
                                    ->removeUploadedFileButtonPosition('right')
                                    ->label('Vehicles Picture')
                                    ->columnSpanFull(),
                                DatePicker::make('date_registered')
                                    ->native(false)
                                    ->closeOnDateSelection(true)
                                    ->label('Date Register')
                                    ->required(),
                                DatePicker::make('date_expired')
                                    ->label('Registration Expiration Date')
                                    ->native(false)
                                    ->closeOnDateSelection(true)
                                    ->required()
                                    ->rules(['after_or_equal:today']),
                                Toggle::make('is_active')
                                    ->default(true)
                                    ->required(),
                            ]),

                    ]),

            ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/LoadTripPage.php
mkdir -p 'app/Filament/Shared'
cat > 'app/Filament/Shared/LoadTripPage.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Deliverylog;
use App\Models\Invoice;
use Filament\Notifications\Notification;
use App\Models\Tripinvoice;
use App\Models\Boxes\SetSplit;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Boxes\BoxSets;
use App\Support\Maps\LoadOrder;
use App\Support\Maps\TripSorter;
use Filament\Forms\Components\Select;
use Filament\Pages\Page;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Scan station: crew scans each box as it goes onto the truck of a trip.
 *
 * Used by the admin hub (Scanload), the warehouse hub (Hubloaded) and partner
 * hubs (LoadTruck, which loads boxes handed over to the hub's own trips).
 */
abstract class LoadTripPage extends Page
{
    use ScansInvoices;
    use \App\Filament\Concerns\BypassesTripRules;

    protected string $view = 'filament.pages.scanload';

    protected static string|\BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowUpTray;

    /** Partner-hub mode: invoices are linked via deliveryloghub_id / is_loaded_hub. */
    protected static bool $atHub = false;

    /** Set by "Load it anyway" after a "too early" warning. */
    public bool $forceLoad = false;

    /** The last box that was too early to load (see LoadOrder). */
    public ?array $early = null;

    /** Where the box just loaded goes: ['zone' => 'front', 'stop' => 7]. */
    public ?array $spot = null;

    /** The box is for another hub than the trip goes to. */
    public ?array $wrongHub = null;

    /** The box's set on this truck: "Maria Santos · 2 of 3 · still to load X-103 (C)". */
    public ?array $setInfo = null;

    public function mount(): void
    {
        $this->form->fill();
    }

    protected function tripColumn(): string
    {
        return static::$atHub ? 'deliveryloghub_id' : 'deliverylog_id';
    }

    protected function loadedColumn(): string
    {
        return static::$atHub ? 'is_loaded_hub' : 'is_loaded';
    }

    protected function tripOptionsQuery(): Builder
    {
        return \App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'delivery') // Part 81: new-system trips only
            ->with('destination:id,hub_name')
            ->where('logistichub_id', Auth::user()->logistichub_id)
            ->whereNotNull('truck_id')
            ->where('is_active', true)
            // board 62: a trip that goes with another truck is loaded on that truck's trip
            ->when(! static::$atHub, fn ($q) => $q->whereNotIn('id', \App\Support\Shipping\SeaTrucks::riderTripIds()))
            ->latest('id');
    }

    /** @var array<int, list<int>> */
    protected array $carriedCache = [];

    /** @return list<int> the trips this truck carries (board 62), or just this trip */
    protected function carried(int $tripId): array
    {
        return static::$atHub ? [$tripId] : ($this->carriedCache[$tripId] ??= \App\Support\Shipping\SeaTrucks::carriedBy($tripId));
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->statePath('data')
            ->components([
                Select::make('deliverylog_id')
                    ->label('Trip')
                    ->placeholder('Choose the trip you are loading')
                    ->searchable()
                    ->live()
                    ->required()
                    ->afterStateUpdated(fn () => $this->reset('lastInvoiceId', 'lastStatus', 'lastMessage'))
                    ->options(fn () => $this->tripOptionsQuery()
                        ->get()
                        ->mapWithKeys(fn (Deliverylog $trip) => [
                            $trip->id => $trip->trip_number.($trip->destination ? ' → '.$trip->destination->hub_name : ''),
                        ])),
            ]);
    }

    protected function selectionField(): ?string
    {
        return 'deliverylog_id';
    }

    protected function selectionLabel(): string
    {
        return 'a trip';
    }

    /** The selected trip, re-checked against what this user may load. */
    protected function selectedTrip(): ?Deliverylog
    {
        return $this->tripOptionsQuery()->find($this->data['deliverylog_id'] ?? null);
    }

    protected function handleScan(string $code): void
    {
        $trip = $this->selectedTrip();

        if (! $trip) {
            $this->scanResult('danger', 'That trip is no longer open for loading.');

            return;
        }

        // board 58: two boxes with this number on the trip still to load → Which one? (the receiver on the sticker)
        $sameRows = Tripinvoice::with('invdata')->whereIn($this->tripColumn(), $this->carried($trip->id))->where('invoice', $code)->orderBy('id')->get();
        $tripinvoice = $this->whichRow($code, $sameRows, fn ($r) => $r->invdata, fn ($r) => (bool) $r->{$this->loadedColumn()});
        if ($tripinvoice === false) {
            return;
        }
        $sameOnTrip = $sameRows->count();

        $this->bypass = null;
        $box = $tripinvoice?->invdata ?? \App\Support\Boxes\SameNumber::best($code, Auth::user()?->warehouse_id);
        // Truck full: the box does not fit in the truck's space (only for trucks with a space set).
        if ($box && ! static::$atHub && ! $tripinvoice?->{$this->loadedColumn()} && ($full = \App\Support\Trips\TripSpace::overFull($trip, $box))
            && ! $this->skips('truck_full', $trip->id, $box->id)) {
            $this->early = null;
            $this->wrongHub = ['kind' => 'full', 'code' => $code, 'for' => $full['used'].' of '.$full['cap'].' space used', 'section' => $box->whSection?->code ?? '—',
                'color' => $box->whSection?->color, 'trip' => $trip->trip_number, 'space' => $full['space'], 'province' => $box->receiver_province];
            $this->scanResult('warning', "Truck full: {$code} does not fit ({$full['used']} of {$full['cap']} space used).", $box);

            return;
        }

        // Trip planned by city: a waiting box of one of its cities joins the trip now.
        $cityTrip = ! static::$atHub && \App\Support\Trips\CityTrips::isCityTrip($trip);
        if (! $tripinvoice && $cityTrip) {
            [$joined, $why] = \App\Support\Trips\CityTrips::join($trip, $code, $box ? $this->skips('topup_other', $trip->id, $box->id) : $this->forceLoad,
                $box ? $this->skips('direct_hub', $trip->id, $box->id) : false);
            if ($joined) {
                $tripinvoice = $joined;
            } elseif ($why === 'other-city') {
                $inv = \App\Support\Boxes\SameNumber::best($code);
                $place = \Illuminate\Support\Str::title(trim($inv?->receiver_city.', '.$inv?->receiver_province, ', '));
                $this->early = null;
                $this->wrongHub = ['kind' => 'city', 'code' => $code, 'for' => $place, 'section' => $inv?->whSection?->code ?? '—', 'color' => $inv?->whSection?->color,
                    'trip' => \App\Models\TripCity::where('deliverylog_id', $trip->id)->pluck('city')->join(', ')];
                $this->forceLoad = false;
                $this->scanResult('warning', "Other city: {$code} is for {$place}. Trip {$trip->trip_number} goes to {$this->wrongHub['trip']}.", $inv);

                return;
            } elseif (is_string($why) && str_starts_with($why, 'hub:')) {
                // the box goes to a partner hub, or is ours while this trip goes to a hub
                $inv = \App\Support\Boxes\SameNumber::best($code);
                $hubId = (int) substr($why, 4);
                $place = \Illuminate\Support\Str::title(trim($inv?->receiver_city.', '.$inv?->receiver_province, ', '));
                $goes = $hubId ? \App\Support\Hubs\HubAreas::name($hubId) : 'our own trucks (direct to the customer)';
                $this->early = null;
                $this->wrongHub = ['kind' => 'hub', 'code' => $code, 'for' => $place, 'home' => $goes, 'section' => $inv?->whSection?->code ?? '—', 'color' => $inv?->whSection?->color,
                    'trip' => $trip->trip_number];
                $this->forceLoad = false;
                $this->scanResult('warning', "Not for this trip: {$code} ({$place}) goes ".($hubId ? "to {$goes}" : 'with our own trucks').'.', $inv);

                return;
            } elseif ($why) {
                $this->scanResult('danger', $why, $this->invoicesMatching($code)->first());

                return;
            }
        }

        if (! $tripinvoice && static::$atHub && $box && \App\Support\Hubs\HubAreas::ready()
            && ($other = \App\Support\Hubs\HubAreas::hubOf($box)) && $other !== (int) Auth::user()?->logistichub_id) {
            // a box of another hub's area came to this hub by mistake
            $mine = \App\Support\Hubs\HubAreas::name((int) Auth::user()?->logistichub_id);
            $place = \Illuminate\Support\Str::title(trim($box->receiver_city.', '.$box->receiver_province, ', '));
            $this->scanResult('danger', "Not for {$mine}: {$code} is for ".\App\Support\Hubs\HubAreas::name($other)." ({$place}). Not loaded: put it aside and tell the office.", $box);

            return;
        }

        if (! $tripinvoice) {
            $elsewhere = Tripinvoice::with(['deliverylog:id,trip_number', 'invdata'])
                ->where('invoice', $code)
                ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
                ->latest('id')
                ->first();

            // board 62: on the same sea shipment but another truck
            $otherTruck = $elsewhere && ! static::$atHub && \App\Support\Shipping\SeaTrucks::ready()
                && ($c = \App\Support\Shipping\SeaTrucks::carrierTrip((int) $elsewhere->deliverylog_id)) !== (int) $trip->id
                && \App\Support\Shipping\Shipments::forTrip($c)?->id === \App\Support\Shipping\Shipments::forTrip($trip->id)?->id
                ? \App\Models\Deliverylog::with('truck:id,plate_no')->find($c) : null;
            $this->scanResult(
                'danger',
                $otherTruck
                    ? "Wrong truck: {$code} goes on {$otherTruck->truck?->plate_no} (trip {$otherTruck->trip_number}). Not loaded here."
                    : ($elsewhere
                    ? "{$code} belongs to trip {$elsewhere->deliverylog?->trip_number}, not {$trip->trip_number}."
                    : "{$code} is not on trip {$trip->trip_number}."),
                $elsewhere?->invdata ?? $this->invoicesMatching($code)->first(),
            );

            return;
        }

        if (static::$atHub && \App\Support\Shipping\Shipments::ready() && ($sea = \App\Support\Shipping\Shipments::stillAtSea($tripinvoice))) {
            $this->scanResult('danger', "{$code} is still on sea shipment {$sea->code}".($sea->eta ? ' (arriving about '.$sea->eta->format('M j').')' : '').'. Receive the container first (Scan app → Receive container).', $tripinvoice->invdata);

            return;
        }

        if ($tripinvoice->{$this->loadedColumn()}) {
            $who = $tripinvoice->loaded_by && $tripinvoice->loaded_by !== Auth::id() ? User::find($tripinvoice->loaded_by)?->first_name : null;
            $when = $tripinvoice->loaded_at ? \Illuminate\Support\Carbon::parse($tripinvoice->loaded_at)->format('g:i A') : null;
            $this->scanResult('warning', $sameOnTrip > 1 ? "Already loaded: all {$sameOnTrip} boxes with number {$code} are on the truck. Leave this one." : "{$code} was already loaded".($who ? " by {$who}" : '').($when ? " at {$when}" : '').'. Not counted again.', $tripinvoice->invdata);

            return;
        }

        $this->early = null;
        $this->spot = null;
        $this->wrongHub = null;
        $this->setInfo = null;
        if (! $this->skips('wrong_hub', $trip->id, $tripinvoice->invoice_id) && ($wrong = $this->wrongHubFor($trip, $tripinvoice))) {
            $this->wrongHub = $wrong;
            $this->scanResult('warning', "Wrong hub: {$code} is for {$wrong['for']} (section {$wrong['section']}). This trip goes to {$wrong['trip']}.", $tripinvoice->invdata);

            return;
        }
        if (! $this->skips('load_order', $trip->id, $tripinvoice->invoice_id) && ! $cityTrip && ($early = LoadOrder::tooEarly($trip, $tripinvoice, static::$atHub))) {
            $this->early = $early;
            $this->scanResult('warning', "Too early: {$code} is for stop {$early['stop']}".($early['place'] ? " ({$early['place']})" : '').'. It goes in later, nearer the door. Load stop '.$early['nextStop'].' first.', $tripinvoice->invdata);

            return;
        }
        $this->forceLoad = false;

        app(TripAssignment::class)->markLoaded($tripinvoice, atHub: static::$atHub);
        $tripinvoice->forceFill(['loaded_by' => Auth::id(), 'loaded_at' => now()])->saveQuietly();
        $this->spot = TripSorter::zoneMap($trip)[$tripinvoice->id] ?? null;
        // One container, more hubs: the hub that unloads last goes deep inside.
        if (! $this->spot && ! static::$atHub && \App\Support\Shipping\Shipments::ready()) {
            $this->spot = \App\Support\Shipping\Shipments::loadZone((int) $tripinvoice->deliverylog_id);
        }
        if ($tripinvoice->invdata) {
            $this->setInfo = BoxSets::onTrip($tripinvoice->invdata, $trip, $this->tripColumn(), $this->loadedColumn());
        }

        $done = $sameOnTrip > 1 ? Tripinvoice::whereIn($this->tripColumn(), $this->carried($trip->id))->where('invoice', $code)->where($this->loadedColumn(), true)->count() : 0;
        $this->scanResult('success', "{$code} loaded".$this->whichSuffix($done, $sameOnTrip, $tripinvoice->invdata).'.', $tripinvoice->invdata);
    }

    /** The box's section is for another partner hub than the one this trip goes to. */
    protected function wrongHubFor(Deliverylog $trip, Tripinvoice $tripinvoice): ?array
    {
        $section = $tripinvoice->invdata?->whSection;
        $to = static::$atHub ? null : $trip->assigned_to;
        if (! $section || ! $section->logistichub_id || ! $to || (int) $section->logistichub_id === (int) $to) {
            return null;
        }

        return ['code' => $tripinvoice->invoice, 'for' => $section->name ?: $section->goesTo(), 'section' => $section->code, 'color' => $section->color,
            'trip' => $trip->destination?->hub_name ?? 'another hub'];
    }

    /**
     * Trip by city, every waiting box of its cities loaded, and room left: the best nearby city to top up with.
     *
     * @return array{room: int, key: string, city: string, province: string, boxes: int, days: int, section: ?string}|null
     */
    public function cityTopUp(): ?array
    {
        $trip = $this->selectedTrip();
        if (! $trip || static::$atHub || $trip->is_lock || ! \App\Support\Trips\CityTrips::isCityTrip($trip)) {
            return null;
        }
        $mine = \App\Models\TripCity::where('deliverylog_id', $trip->id)->get();
        $keys = $mine->map(fn ($c) => \Illuminate\Support\Str::lower((string) $c->province).'|'.$c->city_key)->flip();
        $ct = new \App\Support\Trips\CityTrips(Auth::user());
        $places = $ct->places();
        if ($places->contains(fn ($p) => isset($keys[$p['key']])) || ! Tripinvoice::where('deliverylog_id', $trip->id)->where('is_loaded', true)->exists()) {
            return null; // still boxes of its own cities to load
        }
        if (\App\Support\TruckSpace::unlimited($trip->truck)) {
            return null; // Part 116: a no limit truck: no "room for more" suggestion
        }
        $cap = \App\Support\Trips\TripSpace::capacity($trip) ?? \App\Support\TruckSpace::capacity($trip->truck);
        $room = (int) floor($cap - \App\Support\Trips\TripSpace::used($trip));
        if ($room < 5) {
            return null;
        }
        $covered = $ct->covered();
        $prov = \Illuminate\Support\Str::lower((string) $mine->first()?->province);
        $best = $places->reject(fn ($p) => $p['unclear'] || isset($keys[$p['key']]) || isset($covered[$p['key']]) || $p['space'] > $room)
            ->sortBy(fn ($p) => [\Illuminate\Support\Str::lower($p['province']) === $prov ? 0 : 1, -$p['days'], -$p['boxes']])->first();
        if (! $best) {
            return null;
        }
        $section = Invoice::where('is_verified', true)->where('is_assigned', false)->where('receiver_city', 'like', '%'.\Illuminate\Support\Str::before($best['city'], ' ').'%')
            ->whereNotNull('wh_section_id')->with('whSection')->first()?->whSection?->code;

        return ['room' => $room, 'key' => $best['key'], 'city' => $best['city'], 'province' => $best['province'], 'boxes' => $best['boxes'], 'days' => $best['days'], 'section' => $section,
            'same' => \Illuminate\Support\Str::lower($best['province']) === $prov];
    }

    /** Add the suggested city: its boxes join when scanned. */
    public function addTopUpCity(string $key): void
    {
        $trip = $this->selectedTrip();
        $top = $this->cityTopUp();
        if (! $trip || ! $top || $top['key'] !== $key) {
            Notification::make()->title('That top-up is not possible any more.')->warning()->send();

            return;
        }
        \App\Models\TripCity::create(['deliverylog_id' => $trip->id, 'province' => $top['province'], 'city' => $top['city'],
            'city_key' => \Illuminate\Support\Str::after($key, '|'), 'planned_boxes' => $top['boxes']]);
        Notification::make()->title($top['city'].' added to '.$trip->trip_number.': scan its '.$top['boxes'].' boxes'.($top['section'] ? ' (section '.$top['section'].')' : ''))->success()->send();
    }

    /** Customers whose boxes are not all on the truck, for the Done screen. */
    public function openSets(): array
    {
        $trip = $this->selectedTrip();

        return $trip ? BoxSets::openOnTrip($trip, $this->tripColumn(), $this->loadedColumn()) : [];
    }

    /** Why a box of a set stays behind. */
    public function recordSplit(int $invoiceId, string $reason): bool
    {
        $trip = $this->selectedTrip();
        if (! $trip || ! array_key_exists($reason, SetSplit::REASONS)) {
            return false;
        }
        $ok = collect($this->openSets())->pluck('missing')->flatten(1)->contains('id', $invoiceId);
        if (! $ok) {
            return false;
        }
        $need = \App\Support\Trips\TripRules::need('split_set', Auth::user(), $trip->id, $invoiceId);
        $ctx = ['trip_id' => $trip->id, 'trip_number' => $trip->trip_number, 'invoice_id' => $invoiceId, 'box' => Invoice::whereKey($invoiceId)->value('invoice'), 'data' => ['split' => $reason]];
        if ($need === 'office') {
            \App\Support\Trips\TripRules::ask('split_set', Auth::user(), SetSplit::REASONS[$reason], $ctx);

            return true;
        }
        if ($need === 'reason' && ! SetSplit::where('invoice_id', $invoiceId)->where('deliverylog_id', $trip->id)->exists()) {
            \App\Support\Trips\TripRules::record('split_set', Auth::user(), SetSplit::REASONS[$reason], $ctx);
        }
        $split = SetSplit::updateOrCreate(['invoice_id' => $invoiceId, 'deliverylog_id' => $trip->id],
            ['reason' => $reason, 'user_id' => Auth::id(), 'set_key' => Invoice::whereKey($invoiceId)->value('set_key')]);
        if ($split->wasRecentlyCreated) {
            BoxSets::textRestFollows($split, $trip, $this->tripColumn(), $this->loadedColumn());
        }

        return true;
    }

    /** Who loaded how many boxes on this trip. */
    public function team(): array
    {
        $id = $this->data['deliverylog_id'] ?? null;
        if (! $id) {
            return [];
        }
        $counts = Tripinvoice::whereIn($this->tripColumn(), $this->carried((int) $id))->where($this->loadedColumn(), true)->whereNotNull('loaded_by')
            ->selectRaw('loaded_by, count(*) n')->groupBy('loaded_by')->pluck('n', 'loaded_by');
        $names = User::whereIn('id', $counts->keys())->pluck('first_name', 'id');

        return $counts->sortDesc()->map(fn ($n, $uid) => ['name' => (int) $uid === Auth::id() ? 'You' : ($names[$uid] ?? '?'), 'n' => (int) $n, 'me' => (int) $uid === Auth::id()])->values()->all();
    }


    /** Board 62: one truck for more hubs: "Cebu Hub 30/42 · Bohol Hub 18/18" (null for a normal trip). */
    public function hubCounts(): ?array
    {
        $tripId = (int) ($this->data['deliverylog_id'] ?? 0);
        if (! $tripId || count($ids = $this->carried($tripId)) < 2) {
            return null;
        }
        $s = \App\Support\Shipping\Shipments::forTrip($tripId);
        $rows = Tripinvoice::whereIn($this->tripColumn(), $ids)->selectRaw($this->tripColumn().' as t, count(*) n, sum(case when '.$this->loadedColumn().' = 1 then 1 else 0 end) l')
            ->groupBy($this->tripColumn())->toBase()->get()->keyBy('t');

        return \App\Support\Shipping\Shipments::stops($s)->whereIn('deliverylog_id', $ids)->sortBy('stop')
            ->map(fn ($st) => ['hub' => $st->hub?->hub_name, 'done' => (int) ($rows[$st->deliverylog_id]->l ?? 0), 'total' => (int) ($rows[$st->deliverylog_id]->n ?? 0)])->values()->all();
    }

    /** What to load next on the selected trip (null when the trip has no sorted stops). */
    public function loadNext(): ?array
    {
        $trip = $this->selectedTrip();

        return $trip ? LoadOrder::next($trip, static::$atHub) : null;
    }

    /** @return array{loaded: int, total: int} */
    public function progress(): array
    {
        $tripId = $this->data['deliverylog_id'] ?? null;

        if (! $tripId) {
            return ['loaded' => 0, 'total' => 0];
        }

        $query = Tripinvoice::whereIn($this->tripColumn(), $this->carried((int) $tripId));

        return [
            'loaded' => (clone $query)->where($this->loadedColumn(), true)->count(),
            'total' => $query->count(),
            'last' => (clone $query)->where($this->loadedColumn(), true)->max('updated_at'),
        ];
    }

    /**
     * Progress of many trips in one database question (the Scan app trip list).
     *
     * @param  list<int>  $ids
     * @return array<int, array{loaded: int, total: int}>
     */
    public function progressMany(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $col = $this->tripColumn();
        $loaded = $this->loadedColumn();
        // board 62: a truck's count includes the trips that go with it
        $owner = [];
        foreach ($ids as $id) {
            foreach ($this->carried((int) $id) as $c) {
                $owner[$c] = (int) $id;
            }
        }
        $out = [];
        foreach (Tripinvoice::whereIn($col, array_keys($owner))->selectRaw("{$col} as t, count(*) as total, sum(case when {$loaded} = 1 then 1 else 0 end) as loaded")
            ->groupBy($col)->toBase()->get() as $r) {
            $k = $owner[(int) $r->t] ?? (int) $r->t;
            $out[$k] = ['loaded' => ($out[$k]['loaded'] ?? 0) + (int) $r->loaded, 'total' => ($out[$k]['total'] ?? 0) + (int) $r->total];
        }

        return $out;
    }

    public function household(): array
    {
        $tripId = (int) ($this->data['deliverylog_id'] ?? 0);

        return $this->householdRows($this->lastInvoice(), function (Invoice $box) use ($tripId): array {
            $onTrip = Tripinvoice::with('deliverylog:id,trip_number')->where('invoice_id', $box->id)->latest('id')->first();

            return [
                'trip' => $onTrip?->deliverylog?->trip_number,
                'done' => (bool) ($onTrip?->{$this->loadedColumn()} && (int) $onTrip->{$this->tripColumn()} === $tripId),
            ];
        });
    }

    public function photoStep(): ?string
    {
        return static::$atHub ? 'hub_load' : 'load';
    }

    public function photoContext(): array
    {
        return [
            'deliverylog_id' => $this->data['deliverylog_id'] ?? null,
            'warehouse_id' => Auth::user()?->warehouse_id,
            'logistichub_id' => Auth::user()?->logistichub_id,
        ];
    }

    public function appChoices(): Collection
    {
        $trips = $this->tripOptionsQuery()->with('truck:id,plate_no')->latest('id')->limit(60)->get();
        $places = $this->placesOf($trips->pluck('id')->all());

        return $trips->map(fn (Deliverylog $t) => ['id' => $t->id, 'name' => 'Trip '.$t->trip_number, 'active' => (bool) ($t->is_active ?? true),
            'sub' => $this->seaSub($t) ?? ($t->destination?->hub_name ? 'To '.$t->destination->hub_name : ($t->departure_date ? 'Leaves '.$t->departure_date : null))]
            + $this->truckRow($t, $places[(int) $t->id] ?? null));
    }

    /**
     * Part 69: what the Scan app's "Choose the truck" shows: the plate, where the trip goes (route, hub, or the
     * places of the boxes at a partner hub), its colour, its group and when it leaves.
     */
    protected function truckRow(Deliverylog $t, ?string $places): array
    {
        $hub = (int) $t->logistichub_id;
        $to = (int) ($t->assigned_to ?? 0);
        if (static::$atHub) {
            [$group, $label, $color] = ['mine', $places ?: 'No boxes yet', \App\Support\Hubs\HubAreas::color($hub)];
        } elseif ($to && $to !== $hub) {
            [$group, $label, $color] = ['hub', \App\Support\Hubs\HubAreas::name($to), \App\Support\Hubs\HubAreas::color($to)];
        } else {
            $r = \App\Support\Warehouses\Routes::ofTrip($t);
            [$group, $label, $color] = ['direct', $r?->name ?? ($places ?: 'No route'), $r?->color ?? '#94a3b8'];
        }
        $d = $t->departure_date ? \Illuminate\Support\Carbon::parse($t->departure_date)->startOfDay() : null;
        $when = ! $d ? 'No date yet' : ($d->isToday() ? 'Leaves today' : ($d->isPast() ? 'Was due '.$d->format('D, M j') : 'Leaves '.$d->format('D, M j')));

        return ['plate' => $t->truck?->plate_no ?: 'No truck', 'label' => $label, 'color' => $color, 'group' => $group, 'when' => $when,
            // today first, then late ones, then the next days
            'leaves' => ! $d ? '3' : ($d->isToday() ? '0' : ($d->isPast() ? '1|'.$d->format('Y-m-d') : '2|'.$d->format('Y-m-d'))), 'late' => (bool) ($d && $d->isPast() && ! $d->isToday()), 'trip' => (string) $t->trip_number];
    }

    /** "La Trinidad, Tuba +2": the cities with the most boxes on each trip (one query for all trips). */
    protected function placesOf(array $ids): array
    {
        if (! $ids) {
            return [];
        }
        $col = $this->tripColumn();

        return \Illuminate\Support\Facades\DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
            ->whereIn('tripinvoices.'.$col, $ids)
            ->selectRaw('tripinvoices.'.$col.' as t, invoices.receiver_city as c, count(*) as n')->groupBy('tripinvoices.'.$col, 'invoices.receiver_city')->get()
            ->groupBy('t')->map(function ($rows) {
                $cities = $rows->sortByDesc('n')->pluck('c')->map(fn ($c) => \Illuminate\Support\Str::title(trim((string) $c)))->filter()->unique()->values();

                return $cities->take(2)->join(', ').($cities->count() > 2 ? ' +'.($cities->count() - 2) : '');
            })->all();
    }

    /** "SS-0012 · 2 hubs: Bohol hub, Cebu hub" for a truck that carries more trips (board 62). */
    protected function seaSub(Deliverylog $t): ?string
    {
        if (static::$atHub || count($ids = $this->carried((int) $t->id)) < 2) {
            return null;
        }
        $s = \App\Support\Shipping\Shipments::forTrip((int) $t->id);
        $hubs = \App\Support\Shipping\Shipments::stops($s)->whereIn('deliverylog_id', $ids)->sortBy('stop')->map(fn ($st) => $st->hub?->hub_name)->filter()->join(', ');

        return $s?->code.' · '.count($ids).' hubs: '.$hubs;
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Shared/Trucks/FleetPage.php
mkdir -p 'app/Filament/Shared/Trucks'
cat > 'app/Filament/Shared/Trucks/FleetPage.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Shared\Trucks;

use App\Models\Deliverylog;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Support\Rentals;
use App\Support\Tracking\Tracker;
use App\Support\TripFlow;
use App\Support\TruckSpace;
use Filament\Facades\Filament;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Str;

/** Trucks: one card per truck with its status, own or rental, crew, space and what needs a look. */
class FleetPage extends Page
{
    protected string $view = 'filament.trucks.fleet';

    protected static ?string $slug = 'fleet';

    protected static ?string $navigationLabel = 'Trucks';

    protected static ?string $title = 'Trucks';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-truck';

    public string $filter = 'all';

    public string $search = '';

    public const COLORS = ['#1d6fb8', '#17895e', '#7a4fb0', '#c97a00', '#b5446e', '#0f8a8a'];

    public static function canAccess(): bool
    {
        return Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) !== false;
    }

    protected function hub(): int|false|null
    {
        return Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId());
    }

    public function setFilter(string $f): void
    {
        $this->filter = in_array($f, ['all', 'trip', 'free', 'rental', 'off'], true) ? $f : 'all';
    }

    /** "Different trucks" from the duplicates card: stop asking about this group. */
    public function notDuplicates(string $ids): void
    {
        $trucks = Truck::whereIn('id', array_map('intval', explode(',', $ids)))->get()->filter(fn ($t) => Tracker::canSeeTruck($this->hub(), $t))->values();
        foreach ($trucks as $i => $a) {
            foreach ($trucks->slice($i + 1) as $b) {
                \App\Support\TruckDuplicates::markDifferent($a, $b, Auth::id());
            }
        }
        \Filament\Notifications\Notification::make()->title('Marked as different trucks')->success()->send();
    }

    /** The truck resource of this panel (for Add truck and Edit). */
    public static function truckResource(): ?string
    {
        return collect(Filament::getCurrentPanel()?->getResources() ?? [])->first(fn ($r) => $r::getModel() === Truck::class);
    }

    public static function profileUrl(Truck $t): ?string
    {
        if (static::class === self::class) {
            return null;
        }
        $page = str_replace('Fleet', 'TruckProfile', static::class);

        return class_exists($page) ? $page::getUrl(['truck' => $t->id]) : null;
    }

    /** Everything a card shows for one truck. */
    public static function card(Truck $t, $team): array
    {
        $rental = $t->isRental();
        $booked = $rental && Rentals::isBooked($t);
        $trip = $t->is_active ? TripFlow::runningOn($t->id) : null;
        $stage = $trip ? TripFlow::stage($trip) : null;
        $space = TruckSpace::usable($t);
        [$state, $tone] = match (true) {
            ! $t->is_active => ['Inactive', 'bad'],
            (bool) $trip => [$trip->trip_number.' · '.(TripFlow::STAGES[$stage][0] ?? ''), $stage],
            $rental && ! $booked => ['Not booked', 'muted'],
            $rental => ['Booked today', 'info'],
            default => ['Free', 'free'],
        };
        $load = 0;
        $loadLabel = $rental ? (Rentals::rateText($t) ?: 'Rental') : 'Empty';
        if ($trip) {
            $rows = TripFlow::boxes($trip);
            $total = (clone $rows)->count();
            if (in_array($stage, ['road', 'back'], true)) {
                $load = (clone $rows)->where('is_delivered', true)->count();
                $loadLabel = $load.' of '.$total.' delivered';
                $space = max($total, 1);
            } else {
                $load = (clone $rows)->where('is_loaded', true)->count();
                $loadLabel = $load ? 'Loading' : 'Planned';
            }
        }
        $expires = $t->date_expired;
        $note = match (true) {
            ! $t->is_active => ['Hidden from trips and the crew board', 'muted'],
            $expires && $expires->isPast() => ['Registration expired '.$expires->format('M j'), 'bad'],
            $expires && $expires->lte(today()->addDays(30)) => ['Registration expires in '.today()->diffInDays($expires).' days', 'warn'],
            $rental && ! $booked => [($n = Rentals::nextBooking($t)) ? 'Next booking '.$n->format('M j') : 'No booking yet', 'muted'],
            $team->isEmpty() => ['No crew on this truck', 'bad'],
            default => null,
        };

        return [
            'truck' => $t, 'rental' => $rental, 'state' => $state, 'tone' => $tone,
            'group' => ! $t->is_active ? 'off' : ($trip ? 'trip' : ($rental ? 'rental' : 'free')),
            'kind' => trim(($t->category ?: $t->description ?: 'Truck').' · '.($rental ? ($t->rentalCompany?->name ?? 'rental') : 'own')),
            'color' => static::COLORS[$t->id % count(static::COLORS)],
            'crew' => $team->map(fn ($c) => ['ini' => Str::upper(Str::substr((string) $c->member->first_name, 0, 1).Str::substr((string) $c->member->last_name, 0, 1)), 'name' => $c->member->full_name])->values()->all(),
            'load' => $load, 'space' => $space, 'loadLabel' => $loadLabel,
            'pct' => $space && $space < TruckSpace::NO_LIMIT ? min(100, (int) round($load / $space * 100)) : 0, // Part 116: ∞
            'note' => $note,
            'url' => static::profileUrl($t),
        ];
    }

    protected function getViewData(): array
    {
        $hub = $this->hub();
        $gone = \App\Support\TruckDuplicates::ready() ? \App\Models\TruckMerge::where('kind', 'merge')->whereNull('undone_at')->pluck('dropped_id')->all() : [];
        $trucks = Truck::with('rentalCompany')->when(is_int($hub), fn ($q) => $q->where('logistichub_id', $hub))->whereNotIn('id', $gone)->orderByDesc('is_active')->orderBy('plate_no')->get();
        $teams = Truckcrew::with('member')->whereIn('truck_id', $trucks->modelKeys())->get()->filter(fn ($c) => $c->member)->groupBy('truck_id');
        $cards = $trucks->map(fn (Truck $t) => static::card($t, $teams[$t->id] ?? collect()));
        $counts = ['all' => $cards->count(), 'trip' => $cards->where('group', 'trip')->count(), 'free' => $cards->where('group', 'free')->count(),
            'rental' => $cards->where('rental', true)->count(), 'off' => $cards->where('group', 'off')->count()];
        $q = Str::lower(trim($this->search));
        $shown = $cards->filter(fn ($c) => match ($this->filter) {
            'rental' => $c['rental'], 'all' => true, default => $c['group'] === $this->filter,
        })->filter(fn ($c) => $q === '' || Str::contains(Str::lower($c['truck']->plate_no.' '.$c['state'].' '.collect($c['crew'])->pluck('name')->join(' ')), $q));
        $res = static::truckResource();

        $dupePage = static::class !== self::class ? str_replace('Fleet', 'TruckDuplicates', static::class) : null;
        $groups = $dupePage && class_exists($dupePage) && $dupePage::canAccess() ? \App\Support\TruckDuplicates::groups($hub) : collect();

        return [
            'dupes' => $groups->map(fn ($g) => ['plate' => \App\Support\TruckDuplicates::format($g->first()->plate_no), 'ids' => $g->pluck('id')->join(','),
                'copies' => $g->map(fn ($t) => ['plate' => $t->plate_no, 'hub' => $t->logistichub?->hub_name, 'trips' => \App\Support\TruckDuplicates::tripCount($t), 'off' => ! $t->is_active]),
                'url' => $dupePage::urlFor($g)]),
            'flagged' => $groups->reduce(function ($out, $g) {
                foreach ($g as $t) {
                    $out[$t->id] = $g->firstWhere('id', '!=', $t->id)?->plate_no;
                }

                return $out;
            }, []),
            'cards' => $shown->values(),
            'counts' => $counts,
            'summary' => $counts['all'].' trucks · '.$counts['trip'].' on a trip · '.$counts['free'].' free · '.$counts['rental'].' rental · '.$counts['off'].' inactive',
            'createUrl' => static::class !== self::class && class_exists($editor = str_replace('Fleet', 'TruckEditor', static::class)) ? $editor::getUrl() : ($res && $res::hasPage('create') ? $res::getUrl('create') : null),
        ];
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Shared/Trucks/TruckProfilePage.php
mkdir -p 'app/Filament/Shared/Trucks'
cat > 'app/Filament/Shared/Trucks/TruckProfilePage.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Shared\Trucks;

use App\Models\Deliverylog;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\TripCrew;
use App\Support\Fuel\Fuel;
use App\Support\Rentals;
use App\Support\Tracking\Tracker;
use App\Support\TripFlow;
use App\Support\TruckSpace;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/** One truck: Overview, Crew, Details, Trips, and Rental (booked days) for a rental truck. */
class TruckProfilePage extends Page
{
    protected string $view = 'filament.trucks.profile';

    protected static ?string $slug = 'truck-profile';

    protected static bool $shouldRegisterNavigation = false;

    #[Url(as: 'truck')]
    public ?int $truckId = null;

    #[Url]
    public string $tab = 'overview';

    public string $month = '';

    public static function canAccess(): bool
    {
        return Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()) !== false;
    }

    public function mount(): void
    {
        abort_unless($this->truck(), 404);
        $this->month = today()->format('Y-m');
    }

    public function truck(): ?Truck
    {
        $t = $this->truckId ? Truck::with('rentalCompany')->find($this->truckId) : null;

        return $t && Tracker::canSeeTruck(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()), $t) ? $t : null;
    }

    public function getTitle(): string|Htmlable
    {
        return (string) $this->truck()?->plate_no;
    }

    /** The plate is shown big in the card at the top, so the page has no separate heading. */
    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function setTab(string $tab): void
    {
        $this->tab = in_array($tab, ['overview', 'crew', 'details', 'trips', 'rental'], true) ? $tab : 'overview';
    }

    public function toggleActive(): void
    {
        $t = $this->truck();
        $t->update(['is_active' => ! $t->is_active]);
        Notification::make()->title($t->plate_no.' is '.($t->is_active ? 'active' : 'inactive: hidden from trips, the AI and the crew board'))->success()->send();
    }

    public function addCrew($userId): void
    {
        $t = $this->truck();
        $user = $userId ? TripFlow::crewPeople(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()))->firstWhere('id', (int) $userId) : null;
        if (! $user) {
            return;
        }
        Truckcrew::where('crew', $user->id)->where('truck_id', '!=', $t->id)->get()->each->delete();
        Truckcrew::firstOrCreate(['truck_id' => $t->id, 'crew' => $user->id], ['user_id' => Auth::id()]);
    }

    public function removeCrew(int $userId): void
    {
        Truckcrew::where('truck_id', $this->truck()->id)->where('crew', $userId)->get()->each->delete();
    }

    public function toggleDay(string $day): void
    {
        $t = $this->truck();
        if (! $t->isRental()) {
            return;
        }
        $booked = Rentals::toggleDay($t, Carbon::parse($day));
        Notification::make()->title(Carbon::parse($day)->format('M j').($booked ? ' booked' : ' freed'))->success()->send();
    }

    public function shiftMonth(int $by): void
    {
        $this->month = Carbon::createFromFormat('Y-m', $this->month)->startOfMonth()->addMonths($by)->format('Y-m');
    }

    protected function editUrl(Truck $t): ?string
    {
        $editor = str_replace('TruckProfile', 'TruckEditor', static::class);
        if (static::class !== self::class && class_exists($editor)) {
            return $editor::getUrl(['truck' => $t->id]);
        }
        $res = FleetPage::truckResource();

        return $res && $res::hasPage('edit') ? $res::getUrl('edit', ['record' => $t]) : null;
    }

    protected function getViewData(): array
    {
        $t = $this->truck();
        $card = FleetPage::card($t, Truckcrew::with('member')->where('truck_id', $t->id)->get()->filter(fn ($c) => $c->member));
        $trip = TripFlow::runningOn($t->id);
        $tripPage = str_replace(['Trucks\\TruckProfilePage', 'TruckProfile'], ['Trips\\TripPage', 'Trip'], static::class);
        $tripUrl = fn ($trip) => class_exists($tripPage) ? $tripPage::urlFor($trip) : null;
        $monthStart = today()->startOfMonth();
        $monthTrips = Deliverylog::where('truck_id', $t->id)->where('created_at', '>=', $monthStart)->get();
        $delivered = $monthTrips->sum(fn ($x) => TripFlow::boxes($x)->where('is_delivered', true)->count());
        $kml = Fuel::ready() ? Fuel::kml($t->id) : null;
        $kmlBefore = Fuel::ready() ? Fuel::kml($t->id, 5, 5) : null;
        $perBox = null;
        if ($t->isRental()) {
            $cost = $monthTrips->sum('rental_cost');
            $perBox = $cost > 0 && $delivered ? round($cost / $delivered) : null;
        } elseif (Fuel::ready()) {
            $fuel = (float) \App\Models\Fuel\FuelFill::where('truck_id', $t->id)->where('filled_at', '>=', $monthStart)->sum('total');
            $perBox = $fuel > 0 && $delivered ? round($fuel / $delivered) : null;
        }

        $look = [];
        if ($t->date_expired && $t->date_expired->isPast()) {
            $look[] = ['bad', '📄 Registration expired '.$t->date_expired->format('M j, Y')];
        } elseif ($t->date_expired && $t->date_expired->lte(today()->addDays(30))) {
            $look[] = ['warn', '📄 Registration expires '.$t->date_expired->format('M j').' (in '.today()->diffInDays($t->date_expired).' days)'];
        }
        if ($kml && $kmlBefore && $kml < $kmlBefore * 0.85) {
            $look[] = ['warn', '⛽ Fuel: '.$kml.' km/L lately, usually '.$kmlBefore.' km/L ('.round((1 - $kml / $kmlBefore) * 100).'% worse)'];
        }
        if ($t->is_active && ! $card['crew']) {
            $look[] = ['bad', '👥 No crew on this truck'];
        }

        $month = Carbon::createFromFormat('Y-m', $this->month)->startOfMonth();
        $booked = $t->isRental() ? Rentals::bookedDays($t, $month) : [];

        return [
            't' => $t, 'card' => $card, 'tripNow' => $trip, 'stage' => $trip ? TripFlow::stage($trip) : null,
            'next' => $trip ? TripFlow::nextAfter($trip) : null, 'tripUrl' => $tripUrl,
            'tiles' => [
                TruckSpace::unlimited($t) ? ['Space', '∞ No limit', 'no capacity set'] : ['Space', TruckSpace::usable($t).' boxes', $t->capacity ? 'set by you' : 'from the truck size'],
                ['This month', $monthTrips->count().' '.str('trip')->plural($monthTrips->count()), $delivered.' boxes delivered'],
                ['Fuel', $kml ? $kml.' km/L' : '—', $kml && $kmlBefore ? 'usually '.$kmlBefore.' km/L' : 'no fills with odometer yet'],
                ['Cost per box', $perBox ? '₱'.number_format($perBox) : '—', $t->isRental() ? 'rental, this month' : 'fuel, this month'],
            ],
            'look' => $look,
            'crew' => Truckcrew::with('member.workposition')->where('truck_id', $t->id)->get()->filter(fn ($c) => $c->member)->values(),
            'addable' => TripFlow::crewPeople(Tracker::hubFor(Auth::user(), Filament::getCurrentPanel()?->getId()))
                ->reject(fn ($u) => Truckcrew::where('truck_id', $t->id)->where('crew', $u->id)->exists())->mapWithKeys(fn ($u) => [$u->id => $u->full_name])->all(),
            'history' => Deliverylog::with('destination:id,hub_name')->where('truck_id', $t->id)->latest('id')->limit(15)->get()->map(function ($x) use ($tripUrl) {
                $rows = TripFlow::boxes($x);
                $total = (clone $rows)->count();
                $del = (clone $rows)->where('is_delivered', true)->count();
                $stage = TripFlow::stage($x);

                return ['trip' => $x, 'url' => $tripUrl($x), 'date' => Carbon::parse($x->departure_date ?? $x->created_at)->format('M j'),
                    'crew' => TripCrew::with('user')->where('deliverylog_id', $x->id)->get()->map(fn ($c) => $c->user?->first_name)->filter()->join(', ') ?: '—',
                    'boxes' => $total, 'result' => $stage === 'closed' ? ($del === $total ? 'All delivered' : $del.' delivered · '.($total - $del).' not') : TripFlow::STAGES[$stage][0],
                    'ok' => $stage === 'closed', 'cost' => $x->rental_cost];
            }),
            'editUrl' => $this->editUrl($t),
            'backUrl' => ($fleet = str_replace('TruckProfile', 'Fleet', static::class)) !== static::class && class_exists($fleet) ? $fleet::getUrl() : null,
            'monthDate' => $month, 'booked' => $booked,
            'rateText' => Rentals::rateText($t),
        ];
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Models/Activity/ActivityLog.php
mkdir -p 'app/Models/Activity'
cat > 'app/Models/Activity/ActivityLog.php' <<'DISPATCH_FILE_END_5'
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
        // the column is read with getAttributeValue: inside a model, $this->changes is Eloquent's own list of changes
        $parts = collect($this->getAttributeValue('changes') ?? [])->map(fn ($c) => $c['field'].': '.(($c['from'] ?? '') === '' ? '—' : $c['from']).' → '.(($c['to'] ?? '') === '' ? '—' : $c['to']));

        return trim($this->label.($parts->isNotEmpty() ? ' · '.$parts->join(' · ') : '').($this->note ? ' · '.$this->note : ''));
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Support/Trips/TripFill.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/TripFill.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\TripCity;
use App\Models\Tripinvoice;
use App\Models\Truck;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Ai\TripPlanner;
use App\Support\BoxSizes;
use App\Support\Maps\Barangays;
use App\Support\TruckSpace;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Boxes onto trips (boards 45, 45b, 45d).
 *
 * - Combos: one receiver's boxes, and the boxes of one set, always go together (never split).
 * - pick(): fills the room of a trip, urgent first, combos before single boxes, first fit.
 * - newBoxes(): waiting boxes of cities that already have a trip: add to a trip with room,
 *   full → new trip or Add anyway (space is an estimate), locked or on the road → new trip.
 * - placeAtHub(): a partner hub's unload scan puts each box on the hub's open trip of its city.
 */
class TripFill
{
    public const RULE = 'truck_full';

    public static function cityKey(?string $province, ?string $city): string
    {
        return Str::lower(Str::squish((string) $province)).'|'.Barangays::cityKey((string) $city);
    }

    /** The space a trip can take: the truck's usable space, else the default. */
    public static function cap(Deliverylog $trip): int
    {
        $truck = $trip->truck;

        return $truck ? TruckSpace::usable($truck, CityTrips::DEFAULT_CAPACITY) : CityTrips::DEFAULT_CAPACITY;
    }

    /** Space of every box on the trip (loaded or not). A partner hub's own trip counts deliveryloghub_id. */
    public static function used(Deliverylog $trip): float
    {
        $hubOwn = (int) $trip->assigned_to === (int) $trip->logistichub_id && Tripinvoice::where('deliveryloghub_id', $trip->id)->exists();
        $rows = Tripinvoice::with('invdata:id,boxtype')->where($hubOwn ? 'deliveryloghub_id' : 'deliverylog_id', $trip->id)->get();

        return (float) $rows->sum(fn ($r) => BoxSizes::spaceOf($r->invdata?->boxtype));
    }

    /**
     * Combos from planner units (one unit = one receiver): units that share a set are merged.
     *
     * @return Collection<int, array{key: string, ids: list<int>, n: int, space: float, prio: int, retry: int, name: string, province: string, city: string, city_key: string, kind: string, codes: list<string>}>
     */
    public static function combos(Collection $units, bool $hubRows = false): Collection
    {
        $units = $units->values();
        if ($units->isEmpty()) {
            return collect();
        }
        $allIds = $units->flatMap(fn ($u) => $u['ids'])->values();
        $invIds = $hubRows ? Tripinvoice::whereIn('id', $allIds)->pluck('invoice_id', 'id') : null;
        $inv = Invoice::whereIn('id', $hubRows ? $invIds->values() : $allIds)->get(['id', 'invoice', 'set_key'])->keyBy('id');
        $invOf = fn ($id) => $inv[$hubRows ? ($invIds[$id] ?? 0) : $id] ?? null;

        // union units that share a set key
        $parent = range(0, $units->count() - 1);
        $find = function ($i) use (&$parent, &$find) {
            return $parent[$i] === $i ? $i : ($parent[$i] = $find($parent[$i]));
        };
        $bySet = [];
        foreach ($units as $i => $u) {
            foreach ($u['ids'] as $id) {
                $sk = $invOf($id)?->set_key;
                if ($sk) {
                    if (isset($bySet[$sk])) {
                        $parent[$find($i)] = $find($bySet[$sk]);
                    } else {
                        $bySet[$sk] = $i;
                    }
                }
            }
        }
        $groups = [];
        foreach ($units as $i => $u) {
            $groups[$find($i)][] = $i;
        }

        return collect($groups)->map(function ($members) use ($units, $invOf) {
            $us = collect($members)->map(fn ($i) => $units[$i]);
            $first = $us->first();
            $ids = $us->flatMap(fn ($u) => $u['ids'])->values()->all();
            $n = count($ids);
            // a set: the same receiver name, phone and city (one set key); else boxes of one receiver
            $set = $n >= 2 && collect($ids)->map(fn ($id) => $invOf($id)?->set_key)->filter()->unique()->count() === 1;

            return [
                'key' => 'c'.md5(implode(',', $ids)), 'ids' => $ids, 'n' => $n, 'space' => (float) $us->sum('space'),
                'prio' => (int) $us->sum('prio'), 'retry' => (int) $us->sum('retry'), 'name' => (string) $first['name'],
                'province' => (string) $first['province'], 'city' => (string) $first['city'], 'city_key' => static::cityKey($first['province'], $first['city']),
                'barangay' => (string) ($first['barangay'] ?? ''), 'hub' => $first['hub'] ?? null,
                'kind' => $n < 2 ? 'single' : ($set ? 'set' : 'receiver'),
                'codes' => collect($ids)->map(fn ($id) => $invOf($id)?->invoice)->filter()->values()->all(),
            ];
        })->values();
    }

    /** Urgent first, combos before single boxes, bigger combos first. */
    public static function order(Collection $combos): Collection
    {
        return $combos->sortBy(fn ($c) => [-($c['prio'] + $c['retry']), $c['n'] >= 2 ? 0 : 1, -$c['n'], $c['barangay'] ?? '', $c['name']])->values();
    }

    /**
     * Fill $room: first fit, a combo is taken whole or not at all.
     *
     * @return array{0: Collection, 1: Collection} [picked, rest]
     */
    public static function pick(Collection $combos, float $room): array
    {
        $picked = collect();
        $rest = collect();
        $left = $room;
        foreach (static::order($combos) as $c) {
            if ($c['space'] <= $left + 0.001) {
                $picked->push($c);
                $left -= $c['space'];
            } else {
                $rest->push($c);
            }
        }

        return [$picked, $rest];
    }

    /** Put these combos (invoice ids) on a delivery trip. Returns boxes added. */
    public static function addInvoices(Deliverylog $trip, Collection $combos): int
    {
        $ids = $combos->flatMap(fn ($c) => $c['ids'])->unique()->values();
        if ($ids->isEmpty()) {
            return 0;
        }
        $added = app(TripAssignment::class)->addToDeliveryTrip($trip, Invoice::whereIn('id', $ids)->where('is_assigned', false)->get());
        static::countCities($trip);

        return $added;
    }

    /** Planned boxes per city = boxes now on the trip (Delivery trips, the trip page). */
    public static function countCities(Deliverylog $trip, bool $hubOwn = false): void
    {
        if (! CityTrips::ready() || ! Schema::hasColumn('trip_cities', 'planned_boxes')) {
            return;
        }
        $rows = DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
            ->where('tripinvoices.'.($hubOwn ? 'deliveryloghub_id' : 'deliverylog_id'), $trip->id)
            ->get(['invoices.receiver_province as p', 'invoices.receiver_city as c'])
            ->countBy(fn ($r) => static::cityKey($r->p, $r->c));
        foreach (TripCity::where('deliverylog_id', $trip->id)->get() as $tc) {
            if ($tc->hub_id && (int) $tc->hub_id !== (int) $trip->assigned_to) {
                continue;
            }
            $tc->update(['planned_boxes' => (int) ($rows[static::cityKey($tc->province, $tc->city)] ?? 0)]);
        }
    }

    // ------------------------------------------------------------------ new boxes (Admin and Warehouse)

    /** Open trips of the hub (not locked, not left) and today's closed-to-new-boxes trips, per city key. */
    protected static function tripsByCity(User $user): array
    {
        if (! CityTrips::ready()) {
            return [[], []];
        }
        $taken = Schema::hasColumn('deliverylogs', 'taken_at');
        $rows = TripCity::query()->join('deliverylogs as d', 'd.id', '=', 'trip_cities.deliverylog_id')
            ->where('d.is_active', true)->where('d.logistichub_id', $user->logistichub_id)
            ->when(Schema::hasColumn('trip_cities', 'hub_id'), fn ($q) => $q->whereNull('trip_cities.hub_id'))
            ->get(['trip_cities.province', 'trip_cities.city', 'd.id', 'd.is_lock', $taken ? 'd.taken_at' : DB::raw('null as taken_at')]);
        $open = [];
        $closed = [];
        foreach ($rows as $r) {
            $k = static::cityKey($r->province, $r->city);
            if ($r->is_lock || $r->taken_at) {
                $closed[$k][$r->id] = $r->id;
            } else {
                $open[$k][$r->id] = $r->id;
            }
        }

        return [$open, $closed];
    }

    /**
     * Waiting boxes of cities that already have a trip.
     *
     * @return list<array{key: string, city: string, province: string, n: int, combos: list<array>, kind: string, trip: ?array, fit: list<string>, newN: int}>
     */
    public static function newBoxes(User $user): array
    {
        $ct = new CityTrips($user);
        [$open, $closed] = static::tripsByCity($user);
        if (! $open && ! $closed) {
            return [];
        }
        $units = $ct->waitingUnits()->filter(fn ($u) => isset($open[static::cityKey($u['province'], $u['city'])]) || isset($closed[static::cityKey($u['province'], $u['city'])]));
        if ($units->isEmpty()) {
            return [];
        }
        $trips = Deliverylog::with('truck')->whereIn('id', collect($open)->flatten()->merge(collect($closed)->flatten())->unique())->get()->keyBy('id');
        $usedOf = [];
        $out = [];
        foreach (static::combos($units)->groupBy('city_key') as $key => $combos) {
            $best = null;
            foreach ($open[$key] ?? [] as $id) {
                $t = $trips[$id] ?? null;
                if (! $t) {
                    continue;
                }
                $used = $usedOf[$id] ??= static::used($t);
                $room = static::cap($t) - $used;
                if (! $best || $room > $best['room']) {
                    $best = ['id' => $t->id, 'number' => (string) $t->trip_number, 'used' => $used, 'cap' => static::cap($t), 'room' => $room];
                }
            }
            $kind = $best ? ($best['room'] >= min($combos->min('space'), 1) ? 'open' : 'full') : 'closed';
            [$fit] = $best ? static::pick($combos, max(0, $best['room'])) : [collect()];
            $first = $combos->first();
            if (! $best && ($cl = collect($closed[$key] ?? [])->map(fn ($id) => $trips[$id] ?? null)->filter()->first())) {
                $best = ['id' => $cl->id, 'number' => (string) $cl->trip_number, 'used' => 0, 'cap' => static::cap($cl), 'room' => 0, 'locked' => true,
                    'state' => $cl->is_lock ? 'Locked' : 'On the road'];
            }
            $out[] = [
                'key' => $key, 'city' => $first['city'], 'province' => $first['province'], 'n' => (int) $combos->sum('n'), 'space' => (float) $combos->sum('space'),
                'combos' => static::order($combos)->map(fn ($c) => $c + ['fits' => $fit->contains('key', $c['key'])])->all(),
                'kind' => $kind, 'trip' => $best, 'fit' => $fit->pluck('key')->all(), 'newN' => (int) ($combos->sum('n') - $fit->sum('n')),
            ];
        }

        return collect($out)->sortBy(fn ($r) => [['open' => 0, 'full' => 1, 'closed' => 2][$r['kind']], $r['province'], $r['city']])->values()->all();
    }

    /**
     * Add picked combos of a city to a trip. Over the room needs $anyway and a reason (saved with the name).
     *
     * @return array{ok: bool, msg: string, added?: int}
     */
    public static function addPicked(User $user, string $cityKey, int $tripId, array $comboKeys, bool $anyway = false, ?string $reason = null): array
    {
        $row = collect(static::newBoxes($user))->firstWhere('key', $cityKey);
        $trip = Deliverylog::where('logistichub_id', $user->logistichub_id)->find($tripId);
        if (! $row || ! $trip || ! $trip->is_active) {
            return ['ok' => false, 'msg' => 'These boxes or this trip changed. Look again.'];
        }
        if ($trip->is_lock || (Schema::hasColumn('deliverylogs', 'taken_at') && $trip->taken_at)) {
            return ['ok' => false, 'msg' => 'Trip '.$trip->trip_number.' is locked or on the road: no more boxes join. Make a new trip.'];
        }
        $picked = collect($row['combos'])->whereIn('key', $comboKeys);
        if ($picked->isEmpty()) {
            return ['ok' => false, 'msg' => 'Pick at least one box.'];
        }
        $over = static::used($trip) + $picked->sum('space') - static::cap($trip);
        if ($over > 0.001 && ! $anyway) {
            return ['ok' => false, 'msg' => 'Over the space of '.$trip->trip_number.'. Use Add anyway (space is an estimate).'];
        }
        if ($over > 0.001 && blank($reason)) {
            return ['ok' => false, 'msg' => 'Add anyway needs a reason.'];
        }
        $added = static::addInvoices($trip, $picked);
        if ($over > 0.001) {
            TripRules::record(self::RULE, $user, $reason, ['trip_id' => $trip->id, 'trip_number' => $trip->trip_number,
                'note' => 'Add anyway: '.$added.' new '.Str::plural('box', $added).' of '.$row['city'].' over the estimate']);
        }

        return ['ok' => true, 'added' => $added, 'msg' => $added.' '.Str::plural('box', $added).' added to '.$trip->trip_number.' as “Not loaded”'.($over > 0.001 ? ' (Add anyway, saved with your name)' : '').'.'];
    }

    /**
     * A new trip for the waiting boxes of these cities (one trip per province), with a free truck,
     * else the truck that is free first (the trip waits for it).
     *
     * @return list<array{id: int, number: string, truck: ?string}>
     */
    public static function newTrips(User $user, array $cityKeys, ?string $why = null): array
    {
        $ct = new CityTrips($user);
        $keys = array_flip($cityKeys);
        $places = $ct->places()->filter(fn ($p) => isset($keys[static::cityKey($p['province'], $p['city'])]));
        if ($places->isEmpty()) {
            return [];
        }
        $trucks = $ct->trucks();
        $slots = $trucks->where('state', 'free')->values()->merge($trucks->where('state', 'busy')->values());
        $si = 0;
        $trips = [];
        foreach ($places->groupBy('province') as $prov => $cities) {
            $slot = $slots[$si++] ?? null;
            $trips[] = ['province' => $prov, 'cities' => $cities->map(fn ($c) => ['city' => $c['city'], 'key' => $c['key'], 'boxes' => $c['boxes'], 'space' => $c['space'], 'via' => []])->values()->all(),
                'load' => (int) $cities->sum('space'), 'cap' => $slot['capacity'] ?? CityTrips::DEFAULT_CAPACITY, 'truck_id' => $slot['id'] ?? null, 'on' => true,
                'why' => $why ?? 'New boxes for cities whose trip is full, locked or on the road.'];
        }
        $ct->made = ['ai' => true, 'instruction' => 'New boxes after the trips were made'];

        return $ct->create($trips, today());
    }

    /** Apply: every city's boxes to its trip with room; the rest on new trips. */
    public static function applyAll(User $user): array
    {
        $added = 0;
        $toNew = [];
        foreach (static::newBoxes($user) as $r) {
            if ($r['kind'] === 'open' && $r['fit']) {
                $res = static::addPicked($user, $r['key'], $r['trip']['id'], $r['fit']);
                $added += $res['added'] ?? 0;
                if ($r['newN'] > 0) {
                    $toNew[] = $r['key'];
                }
            } else {
                $toNew[] = $r['key'];
            }
        }
        $made = $toNew ? static::newTrips($user, $toNew) : [];

        return ['added' => $added, 'made' => $made];
    }

    // ------------------------------------------------------------------ partner hub unload scan

    /** The hub's own trips open for boxes (not locked, not left). */
    protected static function hubOpenTrips(int $hubId, string $cityKey): Collection
    {
        if (! CityTrips::ready()) {
            return collect();
        }
        $ids = TripCity::query()->join('deliverylogs as d', 'd.id', '=', 'trip_cities.deliverylog_id')
            ->where('d.is_active', true)->where('d.logistichub_id', $hubId)->where('d.assigned_to', $hubId)
            ->where(fn ($q) => $q->where('d.is_lock', false)->orWhereNull('d.is_lock'))
            ->when(Schema::hasColumn('deliverylogs', 'taken_at'), fn ($q) => $q->whereNull('d.taken_at'))
            ->get(['trip_cities.province', 'trip_cities.city', 'd.id'])
            ->filter(fn ($r) => static::cityKey($r->province, $r->city) === $cityKey)->pluck('id')->unique();

        return Deliverylog::with('truck')->whereIn('id', $ids)->orderBy('id')->get();
    }

    /** Boxes of the same combo (same receiver, or same set) waiting at the hub or still on the truck. */
    protected static function siblings(Tripinvoice $row, int $hubId): Collection
    {
        $inv = $row->invdata;
        if (! $inv) {
            return collect();
        }
        $rk = TripPlanner::receiverKey($inv);
        $cands = Tripinvoice::with('invdata')->where('logistichub_id', $hubId)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereKeyNot($row->id)
            ->whereHas('invdata', fn ($q) => $q->where('receiver_city', $inv->receiver_city))->limit(200)->get();

        return $cands->filter(fn ($t) => $t->invdata && (TripPlanner::receiverKey($t->invdata) === $rk || ($inv->set_key && $t->invdata->set_key === $inv->set_key)))->values();
    }

    /**
     * Scan app · Receive truck at a partner hub: put the box on the hub's open trip of its city.
     * Its combo goes where the rest of the combo is. Full → a new hub trip (Add anyway offered).
     *
     * @return ?array{trip: string, tripId: int, why: string, kind: string, full?: array{id: int, number: string}}
     */
    public static function placeAtHub(Tripinvoice $row, int $hubId, ?User $by = null): ?array
    {
        $row->loadMissing('invdata');
        if ($row->hub_assigned || $row->deliveryloghub_id || ! $row->invdata) {
            return null;
        }
        $inv = $row->invdata;
        $key = static::cityKey($inv->receiver_province, $inv->receiver_city);
        $open = static::hubOpenTrips($hubId, $key);
        $sib = static::siblings($row, $hubId);
        $space = BoxSizes::spaceOf($inv->boxtype);
        $assign = app(TripAssignment::class);

        // the combo's other boxes are already on an open trip: this one goes with them (never split)
        $with = $sib->first(fn ($s) => $s->deliveryloghub_id && $open->contains('id', $s->deliveryloghub_id));
        if ($with) {
            $trip = $open->firstWhere('id', $with->deliveryloghub_id);
            $assign->addToHubTrip($trip, [$row]);
            static::countCities($trip, true);

            return ['trip' => $trip->trip_number, 'tripId' => $trip->id, 'kind' => 'ok', 'why' => 'With the rest of its combo ('.$inv->receiver_name.') · '.static::fmt($trip)];
        }
        if ($open->isEmpty()) {
            return null; // no trip for this city yet: Plan trips makes it
        }
        // room for the box and the rest of its combo still coming
        $need = $space + $sib->filter(fn ($s) => ! $s->deliveryloghub_id)->sum(fn ($s) => BoxSizes::spaceOf($s->invdata?->boxtype));
        $fits = $open->first(fn ($t) => static::cap($t) - static::used($t) >= $need - 0.001);
        if ($fits) {
            $assign->addToHubTrip($fits, [$row]);
            static::countCities($fits, true);

            return ['trip' => $fits->trip_number, 'tripId' => $fits->id, 'kind' => 'ok', 'why' => 'Added · '.static::fmt($fits)];
        }
        // full: a new hub trip with a free truck (made at unload, by the AI)
        $full = $open->first();
        $new = static::newHubTrip($hubId, $inv, $by);
        $assign->addToHubTrip($new, [$row]);
        static::countCities($new, true);

        return ['trip' => $new->trip_number, 'tripId' => $new->id, 'kind' => 'new', 'full' => ['id' => $full->id, 'number' => (string) $full->trip_number],
            'why' => $full->trip_number.' is full ('.static::fmt($full).') · new trip '.$new->trip_number.($new->truck ? ' with '.$new->truck->plate_no : ' (no free truck yet)')];
    }

    /** "34 of 35" */
    public static function fmt(Deliverylog $trip): string
    {
        $cap = static::cap($trip);

        return BoxSizes::fmt(static::used($trip)).($cap >= \App\Support\TruckSpace::NO_LIMIT ? ' · no limit' : ' of '.$cap); // Part 116
    }

    /** A new hub trip for one city: the hub's free truck (else none yet). */
    protected static function newHubTrip(int $hubId, Invoice $inv, ?User $by): Deliverylog
    {
        $user = $by ?? User::where('logistichub_id', $hubId)->first();
        $ct = new CityTrips($user, true);
        // a free truck that is not on another open trip
        $onTrips = Deliverylog::where('is_active', true)->whereNotNull('truck_id')->pluck('truck_id')->flip();
        $free = $ct->trucks()->where('state', 'free')->first(fn ($t) => ! isset($onTrips[$t['id']]));
        $truck = $free ? Truck::find($free['id']) : null;

        return DB::transaction(function () use ($hubId, $inv, $user, $truck) {
            $trip = Deliverylog::create([
                'truck_id' => $truck?->id, 'trip_day' => 1, 'eta' => today()->addDay()->toDateString(), 'departure_date' => today()->addDay()->toDateString(),
                'logistichub_id' => $hubId, 'assigned_to' => $hubId, 'user_id' => $user?->id,
                'plan_why' => 'The trip for '.Str::title((string) $inv->receiver_city).' was full when the boxes were unloaded.',
            ] + (Schema::hasColumn('deliverylogs', 'made_by') ? ['made_by' => 'ai', 'made_note' => 'New trip at unload (trip full)'] : []));
            TripCity::create(['deliverylog_id' => $trip->id, 'province' => Str::title((string) $inv->receiver_province), 'city' => Str::title((string) $inv->receiver_city),
                'city_key' => Barangays::cityKey((string) $inv->receiver_city), 'planned_boxes' => 0]);
            if ($truck && ! $truck->is_assigned) {
                $truck->update(['is_assigned' => true]);
            }

            return $trip->fresh('truck');
        });
    }

    /** Add anyway at the hub: move the box (and its combo) from the new trip to the full one. */
    public static function hubAddAnyway(Tripinvoice $row, int $fullTripId, User $by, ?string $reason = null): array
    {
        $full = Deliverylog::where('logistichub_id', $by->logistichub_id)->find($fullTripId);
        if (! $full || ! $full->is_active || $full->is_lock || (Schema::hasColumn('deliverylogs', 'taken_at') && $full->taken_at)) {
            return ['ok' => false, 'msg' => 'That trip is locked or left: the box stays on the new trip.'];
        }
        $from = $row->deliveryloghub_id ? Deliverylog::find($row->deliveryloghub_id) : null;
        $move = collect([$row])->merge(static::siblings($row, (int) $by->logistichub_id)->filter(fn ($s) => $from && (int) $s->deliveryloghub_id === $from->id));
        foreach ($move as $m) {
            $m->update(['deliveryloghub_id' => $full->id, 'hub_assigned' => true]);
        }
        static::countCities($full, true);
        TripRules::record(self::RULE, $by, $reason ?: 'It still fits (crew)', ['trip_id' => $full->id, 'trip_number' => $full->trip_number, 'box' => $row->invoice,
            'note' => 'Add anyway at unload: '.$move->count().' '.Str::plural('box', $move->count()).' over the estimate']);
        // the new trip is empty now: take it away and free its truck
        if ($from && $from->id !== $full->id && ! Tripinvoice::where('deliveryloghub_id', $from->id)->exists() && (string) ($from->made_note ?? '') === 'New trip at unload (trip full)') {
            $from->truck?->update(['is_assigned' => false]);
            TripCity::where('deliverylog_id', $from->id)->delete();
            $from->delete();
        } elseif ($from) {
            static::countCities($from, true);
        }

        return ['ok' => true, 'msg' => $move->count().' '.Str::plural('box', $move->count()).' on '.$full->trip_number.' anyway ('.static::fmt($full).').'];
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/TruckSpace.php
mkdir -p 'app/Support'
cat > 'app/Support/TruckSpace.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support;

use App\Models\Boxes\BoxSize;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Truck;
use App\Models\Tripinvoice;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;

/**
 * Space from real sizes: box dimensions give each box type its space (next to the normal box),
 * the truck's cargo box gives how many normal boxes fit (packed about 85% full), and a reserve
 * keeps room for odd items (bikes, TVs). At loading, room left can be topped up with more boxes.
 */
class TruckSpace
{
    public const FILL = 85;

    public static function ready(): bool
    {
        static $ready = null;

        return $ready ??= Schema::hasColumn('trucks', 'reserve_pct');
    }

    public static function volume(?int $l, ?int $w, ?int $h): ?float
    {
        return $l && $w && $h ? (float) $l * $w * $h : null;
    }

    public static function boxVolume(?BoxSize $s): ?float
    {
        return $s ? static::volume($s->length_cm, $s->width_cm, $s->height_cm) : null;
    }

    /** Space from dimensions, next to the normal box (rounded to a half). */
    public static function spaceFromDims(BoxSize $s): ?float
    {
        $base = static::boxVolume(BoxSizes::base());
        $v = static::boxVolume($s);

        return $base && $v ? max(0.5, BoxSizes::half($v / $base)) : null;
    }

    /** How many normal boxes fit in the truck's cargo box, packed fill% full. */
    public static function fit(Truck $t): ?int
    {
        $base = static::boxVolume(BoxSizes::base());
        $cargo = static::ready() ? static::volume($t->cargo_length_cm, $t->cargo_width_cm, $t->cargo_height_cm) : null;

        return $base && $cargo ? (int) floor($cargo * (($t->fill_pct ?: self::FILL) / 100) / $base) : null;
    }

    /** Part 116 (board 148): a truck with no capacity and no cargo size has no limit. */
    public const NO_LIMIT = 9999;

    public static function unlimited(?Truck $t): bool
    {
        return $t !== null && ! $t->capacity && ! static::fit($t);
    }

    /** "54" or "∞" for a space limit. */
    public static function show(int|float|null $cap): string
    {
        return $cap === null ? '' : ($cap >= self::NO_LIMIT ? '∞' : (string) (int) $cap);
    }

    /** Room left: "12" or "∞". */
    public static function room(int|float|null $cap, int|float $used): string
    {
        return $cap !== null && $cap >= self::NO_LIMIT ? '∞' : (string) (int) max(0, (float) $cap - $used);
    }

    /** The truck's space: set by hand, else from its cargo box, else no limit (Part 116; it was 50). */
    public static function capacity(Truck $t, int $default = 50): int
    {
        return (int) ($t->capacity ?: static::fit($t) ?: self::NO_LIMIT);
    }

    /** Space the planner may fill: capacity minus the reserve. */
    public static function usable(Truck $t, int $default = 50): int
    {
        if (static::unlimited($t)) {
            return self::NO_LIMIT;
        }
        $r = static::ready() ? (int) ($t->reserve_pct ?? 0) : 0;

        return max(1, (int) floor(static::capacity($t, $default) * (1 - min(90, $r) / 100)));
    }

    /**
     * Room left on a trip once its boxes are loaded, and waiting boxes that fit, same provinces first.
     *
     * @return array{room: float, cap: int, boxes: Collection}
     */
    public static function topUp(Deliverylog $trip, int $max = 8): array
    {
        $truck = $trip->truck;
        if (! $truck || static::unlimited($truck)) { // Part 116: no top up by space for a no limit truck
            return ['room' => 0.0, 'cap' => 0, 'boxes' => collect()];
        }
        $rows = Tripinvoice::with('invdata:id,boxtype,receiver_province,warehouse_id')->where('deliverylog_id', $trip->id)->get();
        $used = $rows->sum(fn ($r) => BoxSizes::spaceOf($r->invdata?->boxtype));
        $cap = static::capacity($truck);
        $room = BoxSizes::half(max(0, $cap - $used));
        if ($room < 1) {
            return ['room' => $room, 'cap' => $cap, 'boxes' => collect()];
        }
        $provinces = $rows->pluck('invdata.receiver_province')->filter()->map(fn ($p) => mb_strtolower(trim($p)))->unique()->values();
        $wh = $rows->pluck('invdata.warehouse_id')->filter()->mode()[0] ?? null;
        $cands = Invoice::query()->where('is_verified', true)->where('is_assigned', false)->where('wh_is_assigned', false)
            ->tap(fn ($q) => \App\Support\Inventory\FloorFixes::exclude($q)) // Part 64
            ->tap(fn ($q) => \App\Support\Boxes\Holds::exclude($q)) // Part 65: not while on hold
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->when($wh, fn ($q) => $q->where('warehouse_id', $wh))
            ->when($provinces->isNotEmpty(), fn ($q) => $q->whereIn(\Illuminate\Support\Facades\DB::raw('lower(trim(receiver_province))'), $provinces->all()))
            ->orderByDesc('is_priority')->orderBy('id')->limit(60)->get();
        $out = collect();
        $left = $room;
        foreach ($cands as $b) {
            $sp = BoxSizes::spaceOf($b->boxtype);
            if ($sp <= $left) {
                $out->push(['id' => $b->id, 'invoice' => $b->invoice, 'name' => \Illuminate\Support\Str::title((string) $b->receiver_name),
                    'place' => collect([$b->receiver_city, $b->receiver_province])->filter()->join(', '), 'space' => $sp, 'section' => $b->whSection?->code]);
                $left -= $sp;
            }
            if ($out->count() >= $max) {
                break;
            }
        }

        return ['room' => $room, 'cap' => $cap, 'boxes' => $out];
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/scan/sort.blade.php
mkdir -p 'resources/views/filament/scan'
cat > 'resources/views/filament/scan/sort.blade.php' <<'DISPATCH_FILE_END_8'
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
                        <small>{{ $t['plate'] ? 'Truck '.$t['plate'] : 'No truck yet' }} · {{ $t['boxes'] }} {{ Str::plural('box', $t['boxes']) }} · {{ \App\Support\BoxSizes::fmt($t['space']) }}/{{ \App\Support\TruckSpace::show($t['cap']) }} space{{ $t['date'] ? ' · '.$t['date'] : '' }}</small></span>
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
                    @php($isOver = $t['cap'] && $t['space'] > $t['cap']) {{-- Part 113: red when over the truck space --}}
                    <span @if ($isOver) style="background: #fdecea; color: #c0392b" @endif><i style="background: {{ $t['color'] }}"></i><b>{{ $t['name'] }}</b><small>{{ \App\Support\BoxSizes::fmt($t['space']) }}{{ $t['cap'] >= \App\Support\TruckSpace::NO_LIMIT ? ' ∞' : '/'.$t['cap'] }}{{ $isOver ? ' ⚠ over' : '' }}</small><em><u style="width: {{ $pct($t['space'], $t['cap']) }}%; background: {{ $t['color'] }}"></u></em></span>
                @endforeach
            </div>

            @if ($res && ! $bad)
                <div @class(['ds-so__sheet', 'is-ok' => $res['kind'] === 'ok', 'is-warn' => $res['kind'] !== 'ok']) style="{{ $res['kind'] === 'ok' && $res['color'] ? '--c: '.$res['color'] : '' }}" wire:key="so-res-{{ $n }}">
                    <span class="ds-so__grab"></span>
                    <small>{{ $res['code'] }}{{ $res['kind'] === 'ok' ? ' · ✓ sorted' : '' }}</small>
                    @if ($res['kind'] === 'ok')<small class="ds-so__take">Take it to</small>@endif
                    <b @class(['ds-so__route' => $res['kind'] === 'ok'])>{{ $res['kind'] === 'ok' && ! empty($res['rname']) ? $res['rname'] : $res['big'] }}</b>
                    <span>{{ $res['sub'] }}</span>
                    @if (! empty($res['over']))
                        {{-- Part 113 (board 145): over the truck space: a warning, the box is on the trip --}}
                        <span style="padding: .55rem .7rem; border-radius: .7rem; background: #fff4c6; color: #7a5a00; font-size: .85rem; font-weight: 700">⚠ Over the truck space: {{ \App\Support\BoxSizes::fmt($res['over']['space']) }} / {{ $res['over']['cap'] }}. Check that it still fits. The office is told.</span>
                    @endif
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
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- resources/views/filament/trips/new-boxes.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/new-boxes.blade.php' <<'DISPATCH_FILE_END_9'
<x-filament-panels::page>
<div class="ds-nb">
    <span class="ds-te__title"><h1>New boxes since the trips were made</h1><small>Boxes of cities that already have a trip. Space left → add (combos first, never split). Full → a new trip, or Add anyway (space is an estimate). Locked or on the road → a new trip.</small></span>

    @if (! $rows)
        <section class="ds-cb__card ds-nb__empty">
            <b>No new boxes for cities with a trip.</b>
            <small>Boxes of cities without a trip are planned in ✦ Plan trips.</small>
            @if ($planUrl)<a href="{{ $planUrl }}" class="ds-nt__plan">✦ Plan trips</a>@endif
        </section>
    @else
        <section class="ds-cb__card ds-nb__apply">
            <span><b>✦ {{ $total }} new {{ Str::plural('box', $total) }}: {{ $toAdd }} go on trips with space{{ $toNew ? ', '.$toNew.' on a new trip' : '' }}</b>
                <small>Combos (one receiver, or one set) always go together. Same rules in Admin, Warehouse and Partner hubs.</small></span>
            <button type="button" class="ds-nt__go" wire:click="applyAll" wire:loading.attr="disabled">Apply</button>
        </section>

        <section class="ds-cb__card ds-nb__list">
            <div class="ds-nb__row ds-nb__head"><span>City</span><span>New boxes</span><span>✦ The AI suggests</span><span></span></div>
            @foreach ($rows as $r)
                @php($t = $r['trip'])
                @php($pct = $t && ! empty($t['cap']) ? min(100, round($t['used'] / max(1, $t['cap']) * 100)) : 100)
                <div class="ds-nb__row" wire:key="nb-{{ $r['key'] }}">
                    <span class="ds-nb__city"><b>{{ $r['city'] }}</b><small>{{ $r['province'] }}</small></span>
                    <b class="ds-nb__n">{{ $r['n'] }}</b>
                    <span class="ds-nb__trip">
                        <span class="ds-nb__tline"><b>{{ $t['number'] ?? '—' }}</b>
                            <span @class(['ds-nb__pill', 'is-'.$r['kind']])>{{ ['open' => 'Space left', 'full' => 'Full', 'closed' => ($t['state'] ?? 'Locked')][$r['kind']] }}</span></span>
                        @if ($r['kind'] !== 'closed')
                            <span class="ds-nb__space"><span class="ds-tl__bar"><i style="width: {{ $pct }}%"></i></span><small>{{ $fmt($t['used']) }} of {{ \App\Support\TruckSpace::show($t['cap']) }}{{ $t['room'] > 0 ? ' · room for '.$fmt($t['room']) : ' · full' }}</small></span>
                        @else
                            <small class="ds-te__hint">No more boxes join a locked trip or one on the road.</small>
                        @endif
                    </span>
                    <span class="ds-nb__acts">
                        @if ($r['kind'] === 'open')
                            <button type="button" class="ds-nt__go ds-nb__btn" wire:click="openPick('{{ $r['key'] }}')">Add to {{ $t['number'] }}</button>
                        @elseif ($r['kind'] === 'full')
                            <button type="button" class="ds-nt__go ds-nb__btn" wire:click="newTrip('{{ $r['key'] }}')">New trip</button>
                            <button type="button" class="ds-nt__only ds-nb__btn is-anyway" wire:click="openPick('{{ $r['key'] }}', true)">Add anyway</button>
                        @else
                            <button type="button" class="ds-nt__only ds-nb__btn" wire:click="newTrip('{{ $r['key'] }}')">+ New trip for these</button>
                        @endif
                    </span>
                </div>
            @endforeach
        </section>
    @endif

    @if ($p)
        <div class="ds-nb__modal" wire:key="nb-pick">
            <section class="ds-cb__card ds-nb__pick">
                <span class="ds-nb__ph"><b>Add {{ $p['row']['city'] }} boxes to {{ $p['trip']['number'] }}</b><small>Combos first: a set or one receiver’s boxes go together, never split. Pick one box or many.</small></span>
                <span class="ds-nb__meter"><span class="ds-tl__bar"><i class="is-used" style="width: {{ $p['usedPct'] }}%"></i><i @class(['is-new', 'is-over' => $p['over']]) style="width: {{ $p['newPct'] }}%"></i></span>
                    <small @class(['is-over' => $p['over']])>{{ $p['trip']['number'] }}: {{ $fmt($p['trip']['used']) }} of {{ \App\Support\TruckSpace::show($p['trip']['cap']) }} + {{ $fmt($p['space']) }} picked = {{ $fmt($p['trip']['used'] + $p['space']) }} of {{ \App\Support\TruckSpace::show($p['trip']['cap']) }}{{ $p['over'] ? ' · '.$fmt($p['overBy']).' over' : ' · room for '.$fmt(max(0, $p['trip']['cap'] - $p['trip']['used'] - $p['space'])).' more' }}</small></span>
                <span class="ds-nb__items">
                    @foreach ($p['row']['combos'] as $c)
                        @php($on = ! empty($sel[$c['key']]))
                        <button type="button" wire:click="toggle('{{ $c['key'] }}')" @class(['ds-nb__item', 'is-on' => $on])>
                            <i class="ds-nb__check">{{ $on ? '✓' : '' }}</i>
                            <span><b>{{ $c['n'] >= 2 ? ($c['kind'] === 'set' ? 'Set' : 'Receiver').' · '.$c['name'] : 'Box '.($c['codes'][0] ?? '').' · '.$c['name'] }}</b>
                                <small>{{ $c['n'] >= 2 ? $c['n'].' boxes · '.implode(', ', array_slice($c['codes'], 0, 6)).(count($c['codes']) > 6 ? ' …' : '') : 'single box' }}{{ $c['barangay'] ? ' · '.$c['barangay'] : '' }}{{ $c['prio'] ? ' · ▲ priority' : '' }}</small></span>
                            <em @class(['ds-nb__tag', 'is-combo' => $c['n'] >= 2])>{{ $c['n'] >= 2 ? 'Combo · '.($c['kind'] === 'set' ? 'set' : 'receiver') : 'Single' }}</em>
                        </button>
                    @endforeach
                </span>
                @if ($p['over'])
                    <span class="ds-nb__warn">Over the space by {{ $fmt($p['overBy']) }}. Space is an estimate: Add anyway saves your name and a reason.
                        <select wire:model="reason" class="ds-te__input"><option value="">Why? (needed)</option>@foreach ($p['reasons'] as $why)<option value="{{ $why }}">{{ $why }}</option>@endforeach</select></span>
                @endif
                <span class="ds-nb__foot">
                    <span><button type="button" class="ds-nt__only ds-nb__btn" wire:click="pickFit">Pick what fits</button><button type="button" class="ds-te__link" wire:click="pickNone">Clear</button></span>
                    <span><button type="button" class="ds-nt__only ds-nb__btn" wire:click="closePick">Cancel</button>
                        <button type="button" @class(['ds-nt__go', 'ds-nb__btn', 'is-anyway' => $p['over']]) wire:click="confirmPick" @disabled($p['n'] === 0)>{{ $p['n'] === 0 ? 'Pick boxes' : ($p['over'] ? 'Add anyway · ' : 'Add ').$p['n'].' '.Str::plural('box', $p['n']) }}</button></span>
                </span>
            </section>
        </div>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- resources/views/filament/trips/plan-hubs.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/plan-hubs.blade.php' <<'DISPATCH_FILE_END_10'
{{-- Plan trips › To hubs: one trip per partner hub (more when the boxes do not fit one truck). The hub delivers with its own trucks. --}}
@php($tips = collect($hubPlan)->reject(fn ($h) => ($hubState[$h['hub']] ?? null) || ! empty($h['open']))->take(3))
<section class="ds-ph__ai">
    <span class="ds-pt__spark" aria-hidden="true">✦</span>
    <span class="ds-ph__aitext">
        <b>Suggested for today</b>
        @forelse ($tips as $h)
            <span>• <b>{{ $h['name'] }}:</b> {{ $h['tip'] }}</span>
        @empty
            <span>Nothing waits for a hub right now.</span>
        @endforelse
    </span>
</section>
@if ($askDirect)
    <section class="ds-ph__why">
        @php([$ah, $ap, $ac] = array_pad(explode('|', $askDirect, 3), 3, ''))
        <b>{{ Str::title($ac) }} → direct instead of {{ \App\Support\Hubs\HubAreas::name((int) $ah) }}. Why? (the office sees this)</b>
        <span class="ds-ph__reasons">@foreach (\App\Support\Trips\TripRules::reasons() as $r)<button type="button" wire:click="directWith(@js($r))">{{ $r }}</button>@endforeach<button type="button" class="is-cancel" wire:click="cancelDirect">Cancel</button></span>
    </section>
@endif
<div class="ds-ph__grid">
    @forelse ($hubPlan as $n => $h)
        @php($state = $hubState[$h['hub']] ?? null)
        @php($when = $hubWhen[$h['hub']] ?? 'now')
        @php($multi = count($h['trips']) > 1)
        <section class="ds-cb__card ds-ph__card" wire:key="hub-{{ $h['hub'] }}" style="--hub: {{ \App\Support\Hubs\HubAreas::color($h['hub']) }}">
            <span class="ds-ph__head">
                <span><b>⌂ {{ $h['name'] }}</b><small>{{ $h['boxes'] }} {{ Str::plural('box', $h['boxes']) }} · {{ count($h['cities']) }} {{ Str::plural('city', count($h['cities'])) }}{{ $multi ? ' · '.count($h['trips']).' trips' : '' }}</small></span>
                <span @class(['ds-cb__pill', 'is-bad' => $h['days'] >= 4, 'is-warn' => $h['days'] === 3, 'is-muted' => $h['days'] < 3])>{{ $h['days'] ? 'Oldest '.$h['days'].' '.Str::plural('day', $h['days']) : 'Today' }}</span>
            </span>
            <span class="ds-ph__cities">
                @foreach (collect($h['cities'])->take(5) as $c)
                    <span><span><b>{{ $c['city'] }}</b> · {{ $c['boxes'] }} {{ Str::plural('box', $c['boxes']) }}{{ $c['prio'] ? ' · '.$c['prio'].' priority' : '' }}</span>
                        @if (! $state && empty($h['open']))<button type="button" wire:click="askDirectCity({{ $h['hub'] }}, @js($c['key']))">Deliver direct instead</button>@endif</span>
                @endforeach
                @if (count($h['cities']) > 5)<small class="ds-pt__muted">+ {{ count($h['cities']) - 5 }} more {{ Str::plural('city', count($h['cities']) - 5) }}</small>@endif
            </span>
            @if (! empty($h['open']))
                <span class="ds-ph__done is-made">On {{ implode(', ', $h['open']) }}: new boxes of the hub join it while it has room (New boxes).</span>
            @elseif ($multi)
                <span class="ds-fl__seg ds-ph__when">
                    <button type="button" wire:click="setWhen({{ $h['hub'] }}, 'now')" @class(['is-on' => $when === 'now'])>Both now</button>
                    <button type="button" wire:click="setWhen({{ $h['hub'] }}, 'later')" @class(['is-on' => $when === 'later'])>Trip 2{{ count($h['trips']) > 2 ? '+' : '' }} tomorrow</button>
                </span>
                @foreach ($h['trips'] as $ti => $t)
                    @php($later = $ti > 0 && $when === 'later')
                    <span class="ds-ph__part">
                        <span class="ds-ph__head"><b>Trip {{ $ti + 1 }}</b><span @class(['ds-cb__pill', 'is-own' => ! $later, 'is-warn' => $later])>{{ $later ? 'Tomorrow' : 'Now' }}</span></span>
                        <small>🚚 {{ $later ? 'next free truck' : ($t['plate'] ?? 'No truck yet') }} · {{ collect($t['cities'])->pluck('city')->unique()->join(', ') }}</small>
                        <span class="ds-ph__bar"><i style="width: {{ min(100, round($t['load'] / max(1, $t['cap']) * 100)) }}%">About {{ $t['load'] }} of {{ \App\Support\TruckSpace::show($t['cap']) }} space</i></span>
                        <small class="ds-pt__muted">✦ {{ $ti === 0 ? 'Priority, tried-before and oldest boxes first. Whole customers only.' : ($later ? 'Waits for a truck'.($h['coming'] ? ' and the next container ('.$h['coming'].' boxes on the way)' : '').'.' : 'Same cities kept together, so the hub splits them easily.') }}</small>
                    </span>
                @endforeach
            @elseif ($h['trips'])
                @php($t = $h['trips'][0])
                <span @class(['ds-cb__pill', 'ds-ph__truck', 'is-own' => $t['plate'], 'is-none' => ! $t['plate']])>🚚 {{ $t['plate'] ?? 'No truck yet' }}{{ $t['plate'] ? ' · '.\App\Support\TruckSpace::show($t['cap']).' space' : '' }}</span>
                <span class="ds-ph__bar"><i style="width: {{ min(100, round($t['load'] / max(1, $t['cap']) * 100)) }}%">About {{ $t['load'] }} of {{ \App\Support\TruckSpace::show($t['cap']) }} space</i></span>
            @endif
            <small class="ds-ph__tip">✦ {{ $h['tip'] }}</small>
            @if ($state)
                <span @class(['ds-ph__done', 'is-made' => $state === 'made'])>{{ $state === 'made' ? $hubMade[$h['hub']] ?? '✓ Created' : 'Waiting · shows again on the next plan' }}</span>
            @elseif (empty($h['open']))
                <span class="ds-ph__btns">
                    <button type="button" class="ds-te__btn is-main" wire:click="makeHub({{ $h['hub'] }})" wire:loading.attr="disabled">{{ $multi ? ($when === 'later' ? 'Create Trip 1 to '.$h['name'] : 'Create '.count($h['trips']).' trips to '.$h['name']) : 'Create trip to '.$h['name'] }}</button>
                    <button type="button" class="ds-te__btn ds-wc__ghost" wire:click="waitHub({{ $h['hub'] }})">Wait</button>
                </span>
            @endif
        </section>
    @empty
        <p class="ds-cb__card ds-cb__muted">No boxes wait for a hub. Places get a hub in Settings › Hub areas.</p>
    @endforelse
</div>
<span class="ds-wc__asked">One trip per hub, not split by city: the hub splits the boxes into its own trips. The hub’s boxes go on the trip when you press Create. No SMS from here; the hub texts the receivers when it locks its own trip.</span>
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- resources/views/filament/trips/plan.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/plan.blade.php' <<'DISPATCH_FILE_END_11'
<x-filament-panels::page>
<div class="ds-pt">
    <header class="ds-pt__top">
        <span class="ds-pt__title">
            <span class="ds-pt__h"><span class="ds-pt__logo" aria-hidden="true">✦</span><h1>Plan trips</h1></span>
            @if ($atHub)
                <small>{{ $hubName }}: direct to customers in your area only. Your trucks, your trip numbers. The boxes at your hub go on the trip when you press Create.</small>
            @else
                <small>The AI makes trips by city: nearby cities of one province fill one truck. Create puts the waiting boxes on the trips. Boxes of a new container: New boxes (to a trip with room).</small>
            @endif
        </span>
        {{-- the day only matters when you press Create: switching it happens in the browser, no wait --}}
        <span class="ds-pt__days" x-data="{ day: $wire.entangle('day'), date: $wire.entangle('date') }">
            <span class="ds-fl__seg">
                @foreach (['today' => [__('Today'), today()->toDateString()], 'tomorrow' => [__('Tomorrow'), today()->addDay()->toDateString()], 'date' => [__('Pick a date'), null]] as $k => [$l, $d])
                    <button type="button" x-on:click="day = '{{ $k }}'{{ $d ? "; date = '".$d."'" : '' }}" :class="{ 'is-on': day === '{{ $k }}' }" @class(['is-on' => $day === $k])>{{ $l }}</button>
                @endforeach
            </span>
            <input type="date" x-show="day === 'date'" x-model="date" @style(['display: none' => $day !== 'date']) class="ds-te__input ds-pt__date" aria-label="Trip date">
        </span>
    </header>

    @if ($hubsOn)
        <nav class="ds-pt__tabs" role="tablist">
            <button type="button" role="tab" wire:click="setTab('direct')" @class(['is-on' => $tab === 'direct']) aria-selected="{{ $tab === 'direct' ? 'true' : 'false' }}">Direct to customers <span>{{ $directBoxes }}</span></button>
            <button type="button" role="tab" wire:click="setTab('hubs')" @class(['is-on' => $tab === 'hubs']) aria-selected="{{ $tab === 'hubs' ? 'true' : 'false' }}">To hubs <span>{{ count($hubPlan) }} {{ Str::plural('hub', count($hubPlan)) }} · {{ $hubBoxes }}</span></button>
        </nav>
    @endif

    @if ($tab === 'hubs' && $hubsOn)
        @include('filament.trips.plan-hubs')
    @else
    @if ($routesOn)
        {{-- Part 56 (board 98 B): plan Direct by route, or by AI (cities) as before --}}
        <div class="ds-pr__mode"><span class="ds-fl__seg">
            <button type="button" wire:click="setPlanMode('route')" @class(['is-on' => $planMode === 'route'])>🛣️ By route</button>
            <button type="button" wire:click="setPlanMode('ai')" @class(['is-on' => $planMode === 'ai'])>✦ By AI (cities)</button>
        </span><small>{{ $planMode === 'route' ? 'One trip per route; a route bigger than its truck is split.' : 'The AI fills trucks with nearby cities of one province, whatever the route.' }} Remembered for this warehouse.</small></div>
    @endif
    @if ($routesOn && $planMode === 'route')
        @include('filament.trips.plan-routes')
    @else
    @if ($aiHidden)
    <p class="ds-cb__card ds-pt__noai">The trips are planned with the system rules: oldest boxes first, nearby cities on one truck. Create this trip and Create all work as usual.</p>
    @else
    <section class="ds-cb__card ds-pt__ask">
        <span class="ds-pt__spark" aria-hidden="true">✦</span>
        <span class="ds-pt__asktext">
            <b>What matters today?</b>
            <span class="ds-pt__chips">
                @foreach (array_filter(['oldest' => 'Oldest boxes first', 'first' => $top ? $top.' first' : null, 'keep' => 'Keep a truck free', 'full' => 'Only full trucks']) as $k => $l)
                    <button type="button" wire:click="setAsk('{{ $k }}')" @class(['ds-pt__chip', 'is-on' => $ask === $k && $instruction === ''])>{{ $l }}</button>
                @endforeach
            </span>
        </span>
        <form wire:submit="askAi" class="ds-pt__type">
            <input type="text" wire:model="instruction" class="ds-te__input" placeholder="Or type it: “{{ $top ?? 'Bulacan' }} first, keep one truck”" @disabled(! $aiOn) title="{{ $aiOn ? '' : 'Switch on the AI trip helper in Settings → AI' }}">
        </form>
    </section>
    @endif

    <div class="ds-pt__grid">
        <section class="ds-cb__card ds-pt__left">
            <span class="ds-pt__lhead"><b>{{ $atHub ? 'Arrived, by city' : 'Waiting, by city' }}</b><small>{{ number_format($waitTotal) }} boxes</small></span>
            @if ($notMine)<span class="ds-pt__transfer is-bad"><span>{{ $notMine }} {{ Str::plural('box', $notMine) }} here {{ $notMine === 1 ? 'belongs' : 'belong' }} to another hub’s area: not planned. Tell the office.</span></span>@endif
            <small class="ds-pt__muted">Click a province to see its cities</small>
            <span class="ds-pt__provs" x-data="{ open: $wire.entangle('open') }">
            @forelse ($provinces as $p)
                <span @class(['ds-pt__prov', 'is-planned' => $p['planned']]) wire:key="p-{{ $p['key'] }}">
                    <button type="button" class="ds-pt__provhead" x-on:click="open = open === @js($p['key']) ? '' : @js($p['key'])" :aria-expanded="open === @js($p['key'])"><b><span x-text="open === @js($p['key']) ? '▾' : '▸'">{{ $open === $p['key'] ? '▾' : '▸' }}</span> {{ $p['name'] }}</b><span>{{ $p['boxes'] }} boxes</span></button>
                    <span class="ds-pt__bar"><i style="width: {{ round($p['boxes'] / $max * 100) }}%" @class(['is-old' => $p['days'] >= 4, 'is-mid' => $p['days'] === 3])></i></span>
                    <span class="ds-pt__provfoot"><span>{{ $p['days'] ? 'Oldest '.$p['days'].' '.Str::plural('day', $p['days']) : 'Today' }}</span><b @class(['is-in' => $p['planned']])>{{ $p['trip'] ? 'On '.$p['trip'] : ($p['planned'] ? 'In a trip' : 'Not planned') }}</b></span>
                    <span class="ds-pt__cities" x-show="open === @js($p['key'])" @style(['display: none' => $open !== $p['key']])>
                            @foreach ($p['cities'] as $c)
                                <span><span>{{ $c['city'] }}@if (isset($covered[$c['key']])) <em>· {{ $covered[$c['key']] }}</em>@elseif (isset($draft[$c['key']])) <em>· in a trip</em>@endif</span><span class="ds-pt__muted">{{ $c['boxes'] }} · {{ $c['days'] ? $c['days'].' '.Str::plural('day', $c['days']) : 'today' }}</span></span>
                            @endforeach
                    </span>
                </span>
            @empty
                <p class="ds-cb__muted">No boxes are waiting for a trip.</p>
            @endforelse
            </span>
            @foreach ($transferOut as $t)
                <a href="{{ $trUrl }}" class="ds-pt__transfer"><span>{{ $t['n'] }} {{ Str::plural('box', $t['n']) }} → transfer to {{ $t['name'] }} (not planned here)</span><b>Open ›</b></a>
            @endforeach
            @if ($arriving)<span class="ds-pt__transfer"><span>{{ $arriving }} {{ Str::plural('box', $arriving) }} arriving on a transfer: planned when received</span></span>@endif
            @if ($unclear)
                @if ($addrUrl)<a href="{{ $addrUrl }}" class="ds-pt__unclear"><span>📍 {{ $unclear }} {{ Str::plural('box', $unclear) }}: city not clear</span><b>Addresses to check ›</b></a>
                @else<span class="ds-pt__unclear"><span>📍 {{ $unclear }} {{ Str::plural('box', $unclear) }}: city not clear</span></span>@endif
            @endif
            <small class="ds-pt__muted">No barangay is fine: the box goes by its city, the barangay only sets the stop order.</small>
        </section>

        <section class="ds-pt__mid">
            <span class="ds-pt__lhead"><b class="ds-pt__big">Suggested trips</b><small>{{ $ai ? '✦ ' : '' }}{{ $note }}</small></span>
            @if ($made)
                <span class="ds-pt__made">✓ {{ count($made) }} {{ Str::plural('trip', count($made)) }} created: {{ collect($made)->pluck('number')->join(', ') }}. Their boxes are on them (not loaded yet).</span>
            @endif
            @forelse ($cards as $t)
                <article @class(['ds-cb__card', 'ds-pt__trip', 'is-off' => ! $t['on'] && empty($t['madeAs']), 'is-made' => ! empty($t['madeAs'])]) wire:key="t-{{ $t['i'] }}-{{ $t['province'] }}">
                    <span class="ds-pt__trow">
                        <button type="button" role="switch" aria-checked="{{ $t['on'] ? 'true' : 'false' }}" aria-label="Include this trip" wire:click="toggleTrip({{ $t['i'] }})" @disabled(! empty($t['madeAs'])) @class(['ds-te__switch', 'ds-ad__smswitch', 'is-on' => $t['on'] && empty($t['madeAs'])])><i></i></button>
                        <span class="ds-pt__tname"><b>{{ $t['province'] }} <span>› {{ $t['path'] }}</span></b><small>{{ ! empty($t['madeAs']) ? 'Made · '.$t['madeAs']['number'] : ($t['on'] ? 'New trip · number given when you press Create' : 'Switched off: not in Create all') }}</small></span>
                        <button type="button" wire:click="cycleTruck({{ $t['i'] }})" @class(['ds-pt__truck', 'is-free' => $t['truck'] && $t['truck']['state'] === 'free', 'is-busy' => $t['truck'] && $t['truck']['state'] === 'busy'])>🚚 {{ $t['truck'] ? $t['truck']['plate'] : 'No truck yet' }}@if ($t['truck'] && $t['truck']['state'] === 'busy') · after {{ $t['truck']['on'] }}@endif <span>▾</span></button>
                    </span>
                    <span class="ds-pt__stops">
                        @foreach ($t['cities'] as $n => $c)
                            <span class="ds-pt__stop"><span class="ds-pt__dot"></span><small><b>{{ $c['city'] }}</b></small><small class="ds-pt__muted">{{ $c['boxes'] }} {{ Str::plural('box', $c['boxes']) }}</small></span>
                            @if (! $loop->last)<span class="ds-pt__line"></span>@endif
                        @endforeach
                    </span>
                    <span class="ds-pt__fillrow">
                        <span class="ds-pt__fill"><i style="width: {{ $t['pct'] }}%" @class(['is-full' => $t['pct'] >= 100])></i><span>About {{ $t['load'] }} of {{ \App\Support\TruckSpace::show($t['cap']) }} space{{ $t['pct'] >= 100 ? ' · full' : '' }}</span></span>
                        <span @class(['ds-pt__age', 'is-old' => $t['days'] >= 4, 'is-mid' => $t['days'] === 3])>{{ $t['days'] ? 'Oldest '.$t['days'].' '.Str::plural('day', $t['days']) : 'Today' }}</span>
                    </span>
                    <span class="ds-pt__why"><span aria-hidden="true">✦</span><span>{{ $t['why'] }}</span></span>
                    @if ($tops[$t['i']] ?? [])
                        @php($pick = $t['topPick'] ?? $tops[$t['i']][0]['key'])
                        <span class="ds-pt__top">
                            <b><span aria-hidden="true">✦</span> Room for {{ \App\Support\TruckSpace::room($t['cap'], $t['load']) }} more · top up with</b>
                            @foreach ($tops[$t['i']] as $o)
                                <button type="button" wire:click="pickTop({{ $t['i'] }}, @js($o['key']))" @class(['ds-pt__topopt', 'is-on' => $pick === $o['key']])><i class="ds-te__radio"></i><span><b>{{ $o['city'] }}, {{ $o['province'] }}</b><small>{{ $o['same'] ? 'Same province' : 'Next province' }} · {{ $o['days'] ? $o['days'].' '.Str::plural('day', $o['days']).' old' : 'today' }}</small></span><span class="ds-cb__pill">{{ $o['boxes'] }} {{ Str::plural('box', $o['boxes']) }}</span></button>
                            @endforeach
                            <span class="ds-pt__topbtns"><button type="button" class="ds-te__btn is-main" wire:click="addTop({{ $t['i'] }})">Add to this trip</button><button type="button" class="ds-te__btn ds-wc__ghost" wire:click="skipTop({{ $t['i'] }})">No thanks</button></span>
                        </span>
                    @endif
                    @if (! empty($t['topped']))<small class="ds-pt__ok">✓ {{ $t['topped'] }}</small>@elseif (! empty($t['noTop']))<small class="ds-pt__muted">No top-up · {{ \App\Support\TruckSpace::room($t['cap'], $t['load']) }} space stays free</small>@endif
                    @if ($t['on'])
                        <button type="button" wire:click="toggleSms({{ $t['i'] }})" @disabled(! $smsOn) @class(['ds-pt__sms', 'is-on' => $smsOn && ($t['sms'] ?? true)])><i>{{ $smsOn && ($t['sms'] ?? true) ? '✓' : '' }}</i>Send SMS for this trip <small>· {{ ! $smsOn ? 'off for all trips in SMS settings' : (($t['sms'] ?? true) ? 'receivers get a text when it is locked' : 'no text for this trip only') }}</small></button>
                    @endif
                    @if ($sets[$t['i']] ?? [])
                        <span class="ds-pt__sets">
                            <span class="ds-pt__lhead"><b>Kept together on this trip</b><small>customers with 2+ boxes</small></span>
                            @foreach ($sets[$t['i']] as $st)
                                <span class="ds-pt__set"><span><b>{{ $st['name'] }}</b> · {{ $st['city'] }}</span><span @class(['ds-cb__pill', 'is-own' => ! $st['missing'], 'is-warn' => $st['missing']])>{{ $st['missing'] ? $st['n'].' here · '.$st['missing'].' not unloaded yet' : $st['n'].' of '.$st['n'].' together' }}</span></span>
                            @endforeach
                        </span>
                    @endif
                    {{-- board 46: make only this trip; the others stay here --}}
                    @if (empty($t['madeAs']))
                        <span class="ds-pt__one"><button type="button" class="ds-nt__go" wire:click="createOne({{ $t['i'] }})" wire:loading.attr="disabled">Create this trip</button></span>
                    @else
                        <span class="ds-pt__one is-made"><span class="ds-pt__madeone">✓ {{ $t['madeAs']['number'] }} made · {{ $t['madeAs']['boxes'] }} {{ Str::plural('box', $t['madeAs']['boxes']) }} on it</span>
                            @if ($tripsPage)<a href="{{ $tripsPage::getUrl('index') }}" class="ds-te__link">Open in Delivery trips ›</a>@endif</span>
                    @endif
                </article>
            @empty
                <p class="ds-cb__card ds-cb__muted">Nothing to plan: every waiting city is already on a trip, or no boxes are waiting.</p>
            @endforelse
            <span class="ds-pt__sum">
                <span><b>{{ $leftTrips < count($cards) ? $leftTrips.' '.Str::plural('trip', $leftTrips).' not made yet · '.$onTrips->count().' switched on' : $onTrips->count().' '.Str::plural('trip', $onTrips->count()).' · about '.$onTrips->sum('load').' boxes' }}</b><small>Create this trip makes one · Create all makes every trip switched on · {{ $atHub ? 'Trip numbers with your hub code · the boxes go on the trip when you press Create' : 'Trip numbers and their boxes now (combos together)' }} · @if ($smsOn)SMS to receivers when the trip is locked{{ ($noSms = $onTrips->filter(fn ($t) => ! ($t['sms'] ?? true))->count()) ? ', except '.$noSms.' '.Str::plural('trip', $noSms) : '' }}@else No SMS (off in @if ($smsUrl)<a href="{{ $smsUrl }}" class="ds-pt__smslink">SMS settings ›</a>@else SMS settings @endif)@endif</small></span>
                @if ($changedAny && $needPlan === 'reason')
                    <select wire:model="planReason" class="ds-wc__sel" aria-label="Why did you change the AI plan?"><option value="">Why did you change the plan?</option>@foreach ($reasons as $r)<option value="{{ $r }}">{{ $r }}</option>@endforeach</select>
                @endif
                <button type="button" wire:click="create" wire:loading.attr="disabled" @disabled(! $onTrips->count())>{{ $made && ! $onTrips->count() ? '✓ Created' : 'Create all '.$onTrips->count().' switched on' }}</button>
            </span>
        </section>

        <aside class="ds-pt__side">
            <section class="ds-cb__card ds-pt__card">
                <b class="ds-pt__h3">Trucks</b>
                @forelse ($trucks as $k)
                    @php($st = $k['id'] === $kept ? 'kept' : $k['state'])
                    <span class="ds-pt__trk"><i class="is-{{ $st }}"></i><span><b>{{ $k['plate'] }}</b><small>{{ $st === 'kept' ? 'Kept free today' : $k['sub'] }}</small></span><small class="is-{{ $st }}">{{ $st === 'kept' ? 'Kept' : $k['label'] }}</small></span>
                @empty
                    <p class="ds-cb__muted">No trucks in this hub yet.</p>
                @endforelse
            </section>
            <section class="ds-pt__free">
                @if ($given)
                    <span class="ds-pt__fhead"><span aria-hidden="true">✦</span><b>{{ $given }}</b></span>
                    <span>Crew copied from the truck team. Load from the sections of its cities, oldest first.</span>
                @elseif ($freeTruck && $waitingTrips->isNotEmpty())
                    @php($w = $waitingTrips->first())
                    <span class="ds-pt__fhead"><span aria-hidden="true">✦</span><b>{{ $freeTruck['plate'] }} is free</b></span>
                    <span>Best next trip: {{ $w['province'] }} ({{ $w['trip']->trip_number }} · {{ $w['cities'] }}). {{ $w['days'] ? 'Its boxes are the oldest ('.$w['days'].' '.Str::plural('day', $w['days']).').' : '' }}</span>
                    <button type="button" class="ds-te__btn is-main" wire:click="give({{ $w['trip']->id }}, {{ $freeTruck['id'] }})">Give {{ $w['province'] }} to {{ $freeTruck['plate'] }}</button>
                @elseif ($waitingTrips->isNotEmpty())
                    <span class="ds-pt__fhead"><span aria-hidden="true">✦</span><b>{{ $waitingTrips->count() }} {{ Str::plural('trip', $waitingTrips->count()) }} wait for a truck</b></span>
                    <span>When a truck is free, it shows here with the most urgent trip to give it.</span>
                @elseif ($freeTruck)
                    <span class="ds-pt__fhead"><span aria-hidden="true">✦</span><b>{{ $freeTruck['plate'] }} is free</b></span>
                    <span>Create the trips: the most urgent one gets this truck.</span>
                @else
                    <span class="ds-pt__fhead"><span aria-hidden="true">✦</span><b>No free truck right now</b></span>
                    <span>Trips without a truck wait; the next free truck gets the most urgent one.</span>
                @endif
            </section>
            <section class="ds-cb__card ds-pt__card">
                <b class="ds-pt__h3">How the top-up is picked</b>
                @foreach (['Same province first, then the next province.', 'Only cities that fit the room left.', 'Oldest and priority boxes first; whole customers only.', 'Never over the truck space; the reserve stays free.'] as $n => $h)
                    <span class="ds-pt__how"><b>{{ $n + 1 }}</b><span>{{ $h }}</span></span>
                @endforeach
            </section>
            @if (! $atHub)
            <section class="ds-cb__card ds-pt__card">
                <span class="ds-pt__lhead"><b class="ds-pt__h3">Unloading now</b><small>{{ $unload['container'] ?? 'Nothing today' }}</small></span>
                @foreach ($unload['rows'] as [$a, $b, $here])
                    <span class="ds-pt__un"><span>{{ $a }}</span><b @class(['is-here' => $here])>{{ $b }}</b></span>
                @endforeach
                <small class="ds-pt__muted">Boxes for a truck that is here go straight on it. The rest wait in their section.</small>
            </section>
            @endif
        </aside>
    </div>
    @endif
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- resources/views/filament/trucks/fleet.blade.php
mkdir -p 'resources/views/filament/trucks'
cat > 'resources/views/filament/trucks/fleet.blade.php' <<'DISPATCH_FILE_END_12'
<x-filament-panels::page>
<div class="ds-fl">
    <div class="ds-fl__top">
        <span class="ds-fl__summary">{{ $summary }}</span>
        <span class="ds-fl__tools">
            <input type="search" class="ds-fl__search" wire:model.live.debounce.300ms="search" placeholder="🔍 Plate, crew or trip" aria-label="Search trucks">
            @if ($createUrl)<a href="{{ $createUrl }}" class="ds-fl__add">+ Add truck</a>@endif
        </span>
    </div>
    @if ($dupes->isNotEmpty())
        <section class="ds-cb__card ds-fl__dupes">
            <span class="ds-fl__dupes-head">
                <span><b>{{ $dupes->count() }} possible {{ Str::plural('duplicate', $dupes->count()) }}</b><small>Same plate once spaces, dashes and capitals are ignored. Pick the one to keep; the other's trips move to it.</small></span>
                <small class="ds-te__hint">Not the same truck? Mark “Different trucks”.</small>
            </span>
            @foreach ($dupes as $g)
                <span class="ds-fl__dupe" wire:key="d-{{ $g['ids'] }}">
                    <b>{{ $g['plate'] }}</b>
                    <span class="ds-fl__dupe-copies">@foreach ($g['copies'] as $c)<span><b>{{ $c['plate'] }}</b> · {{ $c['hub'] ?? '—' }} · {{ $c['trips'] }} {{ Str::plural('trip', $c['trips']) }}{{ $c['off'] ? ' · inactive' : '' }}</span>@endforeach</span>
                    <a href="{{ $g['url'] }}" class="ds-te__btn is-main">Compare &amp; keep one</a>
                    <button type="button" class="ds-te__btn" wire:click="notDuplicates('{{ $g['ids'] }}')">Different trucks</button>
                </span>
            @endforeach
        </section>
    @endif
    <div class="ds-fl__chips" role="group" aria-label="Show">
        @foreach (['all' => 'All', 'trip' => 'On a trip', 'free' => 'Free', 'rental' => 'Rental', 'off' => 'Inactive'] as $k => $l)
            <button type="button" wire:click="setFilter('{{ $k }}')" @class(['ds-fl__chip', 'is-on' => $filter === $k])>{{ $l }} <span>{{ $counts[$k] }}</span></button>
        @endforeach
    </div>
    <div class="ds-fl__grid">
        @forelse ($cards as $c)
            <a href="{{ $c['url'] }}" @class(['ds-cb__card', 'ds-fl__card', 'is-dim' => in_array($c['tone'], ['bad', 'muted'], true) && $c['group'] !== 'trip', 'is-dupe' => isset($flagged[$c['truck']->id])]) wire:key="t-{{ $c['truck']->id }}">
                <span class="ds-fl__head">
                    <span><b class="ds-fl__plate">{{ $c['truck']->plate_no }}</b><small>{{ $c['kind'] }}</small></span>
                    <span class="ds-fl__tags">
                        <span class="ds-cb__pill is-{{ $c['tone'] }}">{{ $c['state'] }}</span>
                        <span @class(['ds-cb__pill', 'is-rent' => $c['rental'], 'is-own' => ! $c['rental']])>{{ $c['rental'] ? 'Rental' : 'Own' }}</span>
                    </span>
                </span>
                <span class="ds-fl__mid">
                    <span class="ds-fl__truck" style="--tc: {{ $c['truck']->is_active ? $c['color'] : '#c3ccd4' }}" aria-hidden="true"><i class="b"></i><i class="c"></i><i class="w"></i><i class="r1"></i><i class="r2"></i></span>
                    <span class="ds-fl__crew">
                        @forelse ($c['crew'] as $i => $p)
                            <span title="{{ $p['name'] }}">{{ $p['ini'] }}</span>
                        @empty
                            <small class="ds-cb__none">No crew</small>
                        @endforelse
                    </span>
                </span>
                <span class="ds-fl__load"><small>{{ $c['loadLabel'] }}</small><small>{{ $c['load'] }} {{ $c['space'] >= \App\Support\TruckSpace::NO_LIMIT ? 'space · ∞ no limit' : 'of '.$c['space'].' space' }}</small></span>
                <span class="ds-fl__bar"><i style="width: {{ $c['pct'] }}%" @class(['is-full' => $c['pct'] > 90])></i></span>
                @if (isset($flagged[$c['truck']->id]))<span class="ds-fl__note is-warn">Possible duplicate of {{ $flagged[$c['truck']->id] }}</span>
                @elseif ($c['note'])<span class="ds-fl__note is-{{ $c['note'][1] }}">{{ $c['note'][0] }}</span>@endif
            </a>
        @empty
            <p class="ds-cb__muted">No trucks here.</p>
        @endforelse
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_12

# ---------------------------------------------------------------- resources/views/filament/warehouse/sort-live.blade.php
mkdir -p 'resources/views/filament/warehouse'
cat > 'resources/views/filament/warehouse/sort-live.blade.php' <<'DISPATCH_FILE_END_13'
<x-filament-panels::page>
<div class="ds-sl" wire:poll.10s>
    @if ($noRoutes)
        <p class="ds-cb__card ds-pt__noai">This warehouse has no delivery routes yet. Make them in <a href="{{ $routesUrl }}" class="ds-te__link">Delivery routes ›</a>; then the pickers can use Scan app › 🛣️ Sort to trips.</p>
    @endif
    <div class="ds-sl__stats">
        <span><b>{{ $today['ok'] }}</b><small>sorted onto trips today</small></span>
        <span @class(['is-bad' => $today['bad']])><b>{{ $today['bad'] }}</b><small>not allowed (went back)</small></span>
        <span @class(['is-warn' => $today['full']])><b>{{ $today['full'] }}</b><small>truck full</small></span>
        <span><b>{{ $today['people']->count() }}</b><small>{{ $today['people']->pluck('name')->join(', ') ?: 'nobody sorting yet' }}</small></span>
    </div>

    <section class="ds-cb__card">
        <span class="ds-sl__head"><b>Trips filling up</b><small>Open route trips (not locked, not on the road). The picker ticks them in the Scan app.</small></span>
        <div class="ds-sl__trips">
            @forelse ($trips as $t)
                <div class="ds-sl__trip" x-data="{ open: false }" wire:key="sl-{{ $t['id'] }}">
                    <span class="ds-sl__tname"><i style="background: {{ $t['color'] }}"></i><b>{{ $t['name'] }}</b><small>{{ $t['number'] }}{{ $t['plate'] ? ' · '.$t['plate'] : '' }}</small></span>
                    <span class="ds-sl__bar"><i style="width: {{ $t['cap'] ? min(100, round($t['space'] / $t['cap'] * 100)) : 0 }}%; background: {{ $t['color'] }}"></i></span>
                    <small>{{ $t['boxes'] }} {{ Str::plural('box', $t['boxes']) }} · {{ \App\Support\BoxSizes::fmt($t['space']) }}/{{ \App\Support\TruckSpace::show($t['cap']) }} space · {{ $today['byTrip'][$t['id']] ?? 0 }} sorted today</small>
                    <button type="button" x-on:click="open = ! open" class="ds-te__link" x-text="open ? 'Hide load order' : 'Load order ›'"></button>
                    <div x-show="open" x-cloak class="ds-sl__load">
                        @forelse (collect($t['stops'])->sortBy('load') as $st)<span><em>{{ $st['load'] }}</em>Load {{ $st['city'] }} <small>stop {{ count($t['stops']) - $st['load'] + 1 }} · {{ $st['boxes'] }}</small></span>@empty<small>No boxes yet.</small>@endforelse
                        <small>The last stop goes on first, so the first stop is at the door.</small>
                    </div>
                </div>
            @empty
                <small class="ds-te__hint">No open route trips. Make them in Plan trips › 🛣️ By route, or New trip by hand with a route.</small>
            @endforelse
        </div>
    </section>

    <div class="ds-sl__two">
        <section class="ds-cb__card">
            <span class="ds-sl__head"><b>Not allowed today</b><small>Each one went back to its section. Only the office can put one on a trip anyway.</small></span>
            @forelse ($bad as $b)
                @php($s = $b['s'])
                <div class="ds-sl__bad" wire:key="slb-{{ $s->id }}">
                    <span><b class="ds-sl__code">{{ $s->code }}</b> {{ trim(Str::title((string) $s->city).', '.Str::title((string) $s->province), ', ') }} <em @class(['is-warn' => $s->result === 'full'])>{{ str_replace('_', ' ', $s->result) }}</em><small>{{ $s->created_at->format('g:i A') }} · {{ $s->user?->first_name }}</small></span>
                    @if ($b['route'])
                        <span class="ds-sl__ai">{{ $b['route']['ai'] ? '🤖 AI' : '✦ Suggestion' }}: <b style="color: {{ $b['route']['color'] }}">{{ $b['route']['name'] }}</b> · {{ $b['route']['why'] }}
                            <button type="button" wire:click="addPlace(@js((string) $s->province), @js((string) $s->city), {{ $b['route']['route'] }})">Add {{ Str::title((string) $s->city) ?: 'it' }} to {{ $b['route']['name'] }}</button></span>
                    @endif
                    @if ($s->invoice_id && $b['into'] && $s->result === 'full')
                        <button type="button" class="ds-sl__any" wire:click="putAnyway({{ $s->invoice_id }}, {{ $b['into']['id'] }})" wire:confirm="Put {{ $s->code }} on {{ $b['into']['name'] }} anyway? The truck is full.">Put on {{ $b['into']['name'] }} anyway</button>
                    @endif
                </div>
            @empty
                <small class="ds-te__hint">Nothing was refused today.</small>
            @endforelse
        </section>

        <section class="ds-cb__card">
            <span class="ds-sl__head"><b>Combos not whole</b><small>One customer, more boxes: the rest are still in the warehouse.</small></span>
            @forelse ($combos as $c)
                <span class="ds-sl__combo"><b class="ds-sl__code">{{ $c['inv'] }}</b>{{ $c['name'] }}<em>{{ $c['have'] }} / {{ $c['total'] }}</em><small>{{ $c['where'] ?: 'not in a section' }}</small></span>
            @empty
                <small class="ds-te__hint">Every combo on the trips is whole.</small>
            @endforelse
        </section>
    </div>

    <section class="ds-cb__card ds-sl__aibox">
        <span class="ds-sl__head"><b>{{ $aiOn ? '🤖' : '✦' }} Help for the routes</b><small>{{ $aiOn ? 'Sort to trips helper is on (Settings → AI): it reads the addresses.' : 'Suggestions from the rules (same province). Turn on “Sort to trips helper” in Settings → AI to read the full address.' }} You approve every change.</small></span>
        <div class="ds-sl__two">
            <div>
                <b class="ds-sl__sub">Cities refused as “no route” this week</b>
                @forelse ($fixes as $f)
                    <span class="ds-sl__fix"><span><b>{{ $f['city'] ?: 'All of '.$f['province'] }}</b>, {{ $f['province'] }} · {{ $f['n'] }} {{ Str::plural('box', $f['n']) }}</span>
                        @if ($f['route'])<button type="button" wire:click="addPlace(@js($f['province']), @js($f['city']), {{ $f['route']['route'] }})">Add to {{ $f['route']['name'] }}</button>@else<a href="{{ $routesUrl }}" class="ds-te__link">Delivery routes ›</a>@endif</span>
                @empty
                    <small class="ds-te__hint">No city was refused for “no route” this week.</small>
                @endforelse
            </div>
            <div>
                <b class="ds-sl__sub">End-of-sort note</b>
                @if ($note)
                    <div class="ds-sl__note">@foreach ($note as $l)<span>{{ $l }}</span>@endforeach<small>{{ $noteAi ? 'Written by the AI from today’s numbers.' : 'From today’s numbers.' }}</small></div>
                @endif
                <span class="ds-sl__btns"><button type="button" wire:click="writeNote(false)">Write the note</button>@if ($aiOn)<button type="button" wire:click="writeNote(true)" wire:loading.attr="disabled">🤖 Write it with AI</button>@endif</span>
            </div>
        </div>
    </section>

    <section class="ds-cb__card">
        <span class="ds-sl__head"><b>Every scan today</b><small>Newest first</small></span>
        @forelse ($log as $s)
            <span class="ds-sl__log"><em>{{ $s->result === 'ok' ? '✅' : (in_array($s->result, \App\Support\Warehouses\Sorter::BAD, true) ? '❌' : ($s->result === 'full' ? '⚠️' : '↺')) }}</em><b class="ds-sl__code">{{ $s->code }}</b><span>{{ str_replace('_', ' ', $s->result) }}{{ $s->trip ? ' · '.$s->trip->trip_number : '' }} · {{ trim(Str::title((string) $s->city).', '.Str::title((string) $s->province), ', ') }}</span><small>{{ $s->created_at->format('g:i A') }} · {{ $s->user?->first_name }}</small></span>
        @empty
            <small class="ds-te__hint">No scan yet today. The pickers use Scan app › 🛣️ Sort to trips.</small>
        @endforelse
    </section>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_13

# ---------------------------------------------------------------- tests/Feature/ActivityPart115Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ActivityPart115Test.php' <<'DISPATCH_FILE_END_14'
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
    $cap = (int) $truck->capacity + 7;
    $truck->update(['capacity' => $cap]);
    $line = ActivityLog::where('subject_type', 'truck')->where('subject_id', $truck->id)->latest('id')->first();
    expect($line?->whatChanged())->toContain('Capacity')->toContain((string) $cap);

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
DISPATCH_FILE_END_14

# ---------------------------------------------------------------- tests/Feature/TruckSpaceTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TruckSpaceTest.php' <<'DISPATCH_FILE_END_15'
<?php

use App\Filament\Pages\BoxSizeSettings;
use App\Filament\Scan\Pages\ScanApp;
use App\Models\AppSetting;
use App\Models\Boxes\BoxSize;
use App\Models\Container;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Truck;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\BoxSizes;
use App\Support\TruckSpace;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    (fn () => static::$memo = null)->call(new AppSetting);
    BoxSizes::forget();
    $this->seed(DemoSeeder::class);
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $mk = fn ($no, $type, $prov = 'Cebu') => Invoice::create(['container_id' => Container::value('id'), 'invoice' => $no, 'sender_name' => 'S', 'receiver_name' => 'R '.$no,
        'receiver_address' => '1', 'receiver_province' => $prov, 'receiver_city' => 'Mandaue City', 'receiver_barangay' => 'Basak', 'receiver_mobile_no' => '0917'.crc32($no),
        'boxtype' => $type, 'location_code' => 'X', 'is_verified' => true, 'warehouse_id' => 1]);
    Invoice::query()->update(['is_verified' => false]);
    $this->boxes = collect([$mk('TS-1', 'Regular'), $mk('TS-2', 'Regular'), $mk('TS-3', 'Jumbo')]);
    $this->waiting = [$mk('TS-4', 'Regular'), $mk('TS-5', 'Jumbo'), $mk('TS-6', 'Regular', 'Bohol')];
    AppSetting::put(BoxSizes::SETTING, '1');
    BoxSizes::sync();
    BoxSizes::setBase(BoxSize::where('name', 'Regular')->firstOrFail());
    BoxSize::where('name', 'Regular')->update(['length_cm' => 50, 'width_cm' => 40, 'height_cm' => 40]);
    BoxSize::where('name', 'Jumbo')->update(['length_cm' => 60, 'width_cm' => 60, 'height_cm' => 60]);
    BoxSizes::forget();
});

it('works out box space from dimensions and truck space from the cargo box', function () {
    $jumbo = BoxSize::where('name', 'Jumbo')->firstOrFail();
    expect(TruckSpace::spaceFromDims($jumbo))->toBe(2.5); // 216000 / 80000 = 2.7 → 2.5

    $truck = Truck::firstOrFail();
    $truck->update(['capacity' => null, 'cargo_length_cm' => 300, 'cargo_width_cm' => 160, 'cargo_height_cm' => 160, 'fill_pct' => null, 'reserve_pct' => 10]);
    expect(TruckSpace::fit($truck))->toBe(81)       // 7.68 m³ × 85% / 0.08 m³
        ->and(TruckSpace::capacity($truck))->toBe(81)
        ->and(TruckSpace::usable($truck))->toBe(72);   // 10% kept free

    Filament::setCurrentPanel(Filament::getPanel('admin'));
    Livewire::test(BoxSizeSettings::class)->assertSee('From the size: 2½')->call('useDims', $jumbo->id)
        ->call('setTruckDim', $truck->id, 'fill_pct', '90')->call('useFit', $truck->id);
    expect((float) $jumbo->fresh()->space)->toBe(2.5)->and($truck->fresh()->capacity)->toBe(86);
});

it('offers boxes to top up the truck when everything is loaded and there is room', function () {
    $truck = Truck::firstOrFail();
    $truck->update(['capacity' => 7]);
    BoxSize::where('name', 'Jumbo')->update(['space' => 2, 'is_set' => true]);
    BoxSizes::forget();
    $trip = Deliverylog::create(['truck_id' => $truck->id, 'logistichub_id' => $this->admin->logistichub_id, 'assigned_to' => $this->admin->logistichub_id, 'user_id' => $this->admin->id, 'trip_day' => 1, 'eta' => today(), 'departure_date' => today(), 'is_active' => true]);
    app(TripAssignment::class)->addToDeliveryTrip($trip, $this->boxes);
    foreach (Tripinvoice::where('deliverylog_id', $trip->id)->get() as $r) {
        app(TripAssignment::class)->markLoaded($r);
    }
    $t = TruckSpace::topUp($trip->fresh('truck'));
    expect($t['room'])->toBe(3.0)->and($t['boxes']->pluck('invoice')->all())->toBe(['TS-4', 'TS-5']); // Bohol is another province

    Filament::setCurrentPanel(Filament::getPanel('scan'));
    Livewire::test(ScanApp::class)->call('open', 'load')->call('pick', $trip->id)->call('finish')
        ->assertSee('Room for about 3 more')->assertSee('TS-4')
        ->call('topUpAdd', $this->waiting[0]->id)->assertSet('screen', 'scan');
    expect(Tripinvoice::where('deliverylog_id', $trip->id)->where('invoice', 'TS-4')->exists())->toBeTrue();
});

/** Part 116 (board 148): no capacity and no cargo size = no limit (it was 50). */
it('treats a truck with no capacity and no cargo size as no limit', function () {
    $truck = \App\Models\Truck::firstOrFail();
    $truck->update(['capacity' => null, 'cargo_length_cm' => null, 'cargo_width_cm' => null, 'cargo_height_cm' => null]);
    expect(TruckSpace::unlimited($truck->fresh()))->toBeTrue()
        ->and(TruckSpace::usable($truck->fresh()))->toBe(TruckSpace::NO_LIMIT)
        ->and(TruckSpace::show(TruckSpace::usable($truck->fresh())))->toBe('∞')
        ->and(TruckSpace::room(TruckSpace::NO_LIMIT, 54))->toBe('∞');
    $truck->update(['capacity' => 40]);
    expect(TruckSpace::unlimited($truck->fresh()))->toBeFalse()->and(TruckSpace::usable($truck->fresh()))->toBe(40)
        ->and(TruckSpace::show(40))->toBe('40');
});
DISPATCH_FILE_END_15

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ActivityPart115Test|TruckSpaceTest|SortTripsPart56Test|TripFillTest|CityTripsTest|BoxSizesTest|TripListTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

echo
echo "✓ Done. Backup: $BACKUP"
