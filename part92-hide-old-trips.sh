#!/usr/bin/env bash
#
# Dispatch System — Part 92 · Hide old trips
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part92-hide-old-trips.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 10 files"

# ---------------------------------------------------------------- app/Filament/Company/Resources/Deliveryinvs/Tables/DeliveryinvsTable.php
mkdir -p 'app/Filament/Company/Resources/Deliveryinvs/Tables'
cat > 'app/Filament/Company/Resources/Deliveryinvs/Tables/DeliveryinvsTable.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Company\Resources\Deliveryinvs\Tables;

use App\Filament\Company\Resources\Deliverylogs\DeliverylogResource;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Forms\Components\FileUpload;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;

class DeliveryinvsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->query(
                Tripinvoice::query()
                    ->with([
                        'invoice',           // Eager load the invoice
                        // 'deliveryLogs'       // Eager load delivery logs
                    ])
                    ->where('is_loaded_hub', true)
                    ->where('logistichub_id', Auth::user()->logistichub_id)
                //     ->where('hub_assigned', false)
            )
            ->columns([
                TextColumn::make('deliverylog.trip_number')
                    ->searchable()
                    ->label('Trip Number')
                    ->color('primary')
                    ->getStateUsing(function (Model $record) {
                        $tripnumber = Deliverylog::where('id', $record->deliveryloghub_id)->value('trip_number');

                        return $tripnumber ?? 'N/A';
                    })

                    ->url(fn (Model $record) => DeliverylogResource::getUrl('edit', ['record' => $tripnumber = Deliverylog::where('id', $record->deliveryloghub_id)->value('id')])),
                TextColumn::make('company')
                    ->label('Company')
                    ->getStateUsing(function ($record) {
                        return Consolidator::nameForCode($record->location_code);
                    }),
                TextColumn::make('invdata.invoice')
                    ->searchable()
                    ->label('Invoice'),
                TextColumn::make('invdata.container.batch_no')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->searchable()
                    ->label('Batch No'),
                TextColumn::make('invdata.container.batch_year')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->searchable()
                    ->label('Batch Year'),
                TextColumn::make('invdata.container.container_no')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->searchable()
                    ->label('Container No'),
                TextColumn::make('invdata.sender_name')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Sender'),
                TextColumn::make('invdata.receiver_name')
                    ->label('Receiver'),
                TextColumn::make('invdata.receiver_address')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Address'),
                TextColumn::make('is_delivered')
                    ->label('Status')
                    ->formatStateUsing(function (Model $record) {
                        return $record->is_delivered ? 'Delivered' : 'In Transit';
                    })
                    ->color(function ($record) {
                        return $record->is_delivered ? 'success' : 'danger';
                    }),
                TextColumn::make('company')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Company')
                    ->getStateUsing(function (Model $record) {
                        // $companyname = Consolidator::where('code', $records->location_code)->first();
                        $locationcode = Invoice::where('id', $record->invoice_id)->value('location_code');

                        return $companyname = Consolidator::nameForCode($locationcode);
                    }),
                TextColumn::make('invdata.receiver_province')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Province'),
                TextColumn::make('invdata.receiver_city')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('City'),
                TextColumn::make('invdata.receiver_barangay')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Barangay'),
                TextColumn::make('invdata.boxtype')
                    ->label('Box Type'),
                TextColumn::make('invdata.routearea.description')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Route Area'),
            ])
            ->filters([
                SelectFilter::make('is_delivered')
                    ->label('Is Delivered')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ])->default(0),
                SelectFilter::make('routearea_id')
                    ->label('Route')
                    ->relationship('invdata.routearea', 'description'),
                SelectFilter::make('deliveryloghub_id')
                    ->label('Trip Number')
                    ->searchable()
                    ->preload()
                   // ->relationship('deliverylog', 'trip_number')
                    ->options(\App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'assign') // Part 92
                        ->where('logistichub_id', Auth::user()->logistichub_id)
                        ->pluck('trip_number', 'id')),
            ])
            ->recordActions([
                ActionGroup::make([
                    Action::make('Edit')
                        ->label('Edit Picture')
                        ->color('info')
                        ->icon(Heroicon::PencilSquare)
                        ->hidden(fn ($record) => empty($record->delivery_picture))
                        ->fillForm(fn (Model $record): array => [

                            'delivery_picture' => $record->delivery_picture,
                        ])
                        ->schema([
                            FileUpload::make('delivery_picture')
                                ->label('Delivery Picture')
                                ->multiple()
                                ->panelLayout('grid')
                                ->uploadingMessage('Uploading attachment...')
                                ->image()
                                ->openable()
                                ->disk('public')
                                ->directory(function (Model $record) {
                                    return \App\Support\Photos\Storage\PhotoFolders::dir('delivery', $record->invoice);
                                })
                                ->visibility('private')
                                ->required()
                                ->removeUploadedFileButtonPosition('right'),
                        ])
                        ->action(function (array $data, Model $record): void {
                            Tripinvoice::where('id', $record->id)
                                ->update([
                                    'delivery_picture' => $data['delivery_picture'],
                                ]);
                        }),
                    Action::make('Picture')
                        ->label('Add Picture')
                        ->color('danger')
                        ->icon(Heroicon::Camera)
                        ->hidden(fn ($record) => ! empty($record->delivery_picture))
                        ->schema([
                            FileUpload::make('delivery_picture')
                                ->label('Delivery Picture')
                                ->multiple()
                                ->panelLayout('grid')
                                ->uploadingMessage('Uploading ...')
                                ->image()
                                ->openable()
                                ->disk('public')
                                ->directory(function (Model $record) {
                                    return \App\Support\Photos\Storage\PhotoFolders::dir('delivery', $record->invoice);
                                })
                                ->visibility('private')
                                ->required()
                                ->removeUploadedFileButtonPosition('right'),
                            // ->minFiles(6),
                        ])
                        ->action(function (array $data, Model $record): void {

                            // Part 86: through markDelivered, so the box gets its time and the Delivered status
                            \App\Support\Deliveries\OfficeDelivery::addPicture(Tripinvoice::findOrFail($record->id), (array) $data['delivery_picture'], auth()->user());
                        }),
                ]),
            ])
            ->toolbarActions([
                BulkActionGroup::make([
                    DeleteBulkAction::make(),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Dev/Pages/Maintenance.php
mkdir -p 'app/Filament/Dev/Pages'
cat > 'app/Filament/Dev/Pages/Maintenance.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Dev\Dev;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Artisan;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/** Part 49 (board 91, Maintenance at accounts). */
class Maintenance extends Page
{
    use DevOnly;
    use \Livewire\WithFileUploads;

    /** Part 83 (board 119): Fix columns from manifest. */
    public string $fixSearch = '';

    public ?int $fixContainer = null;

    public $fixFile = null;

    public ?string $fixPath = null;

    public ?string $fixName = null;

    /** @var list<string> */
    public array $fixHeaders = [];

    public $fixInvoiceCol = null;

    public $fixReceiverCol = null;

    /** @var array<string, ?int> */
    public array $fixMap = [];

    /** @var array<string, bool> */
    public array $fixOn = [];

    public ?array $fixPlan = null;

    public bool $fixOnlyChanges = false;

    public ?array $fixDone = null;

    public function pickFixContainer(int $id): void
    {
        $this->fixContainer = $id;
        $this->fixPlan = null;
        $this->fixDone = null;
    }

    public function updatedFixFile(): void
    {
        $this->validate(['fixFile' => 'required|file|max:20480']);
        $ext = strtolower($this->fixFile->getClientOriginalExtension());
        try {
            $this->fixName = $this->fixFile->getClientOriginalName();
            $this->fixPath = $this->fixFile->storeAs('fix-columns', now()->format('YmdHis').'-'.\Illuminate\Support\Str::random(6).'.'.$ext, 'local');
            $read = \App\Support\Manifest\FixColumns::read(\Illuminate\Support\Facades\Storage::disk('local')->path($this->fixPath), $ext);
        } catch (\Throwable $e) {
            $this->fixPath = null;
            Notification::make()->title('Could not read the file')->body($e->getMessage())->danger()->send();

            return;
        }
        $this->fixHeaders = $read['headers'];
        $g = \App\Support\Manifest\FixColumns::guess($read['headers']);
        $this->fixInvoiceCol = $g['invoice'];
        $this->fixReceiverCol = $g['receiver_name'];
        foreach (array_keys(\App\Support\Manifest\FixColumns::FIELDS) as $f) {
            $this->fixMap[$f] = $g[$f] ?? null;
            $this->fixOn[$f] = in_array($f, \App\Support\Manifest\FixColumns::DEFAULT_ON, true);
        }
        $this->fixPlan = null;
        $this->fixDone = null;
        $this->fixFile = null;
    }

    /** @return array{0: ?\App\Models\Container, 1: array} */
    protected function fixBuild(): array
    {
        $c = $this->fixContainer ? \App\Models\Container::find($this->fixContainer) : null;
        $map = collect($this->fixOn)->filter()->keys()->mapWithKeys(fn ($f) => [$f => $this->fixMap[$f] ?? null])->filter(fn ($v) => $v !== null && $v !== '')->map(fn ($v) => (int) $v)->all();
        if (! $c || ! $this->fixPath || $this->fixInvoiceCol === null || $this->fixInvoiceCol === '' || ! $map) {
            return [$c, []];
        }
        $ext = pathinfo($this->fixPath, PATHINFO_EXTENSION);
        $rows = \App\Support\Manifest\FixColumns::read(\Illuminate\Support\Facades\Storage::disk('local')->path($this->fixPath), $ext)['rows'];

        return [$c, \App\Support\Manifest\FixColumns::plan($c, $rows, (int) $this->fixInvoiceCol, $this->fixReceiverCol === null || $this->fixReceiverCol === '' ? null : (int) $this->fixReceiverCol, $map)];
    }

    public function previewFix(): void
    {
        [$c, $plan] = $this->fixBuild();
        if (! $plan) {
            Notification::make()->title('Pick the container, the file, the invoice column and at least one column to fix.')->warning()->send();

            return;
        }
        $this->fixPlan = $plan;
        $this->fixDone = null;
    }

    public function applyFix(): void
    {
        [$c, $plan] = $this->fixBuild();
        if (! $plan || ! $this->fixPlan) {
            return;
        }
        $n = \App\Support\Manifest\FixColumns::apply($c, $plan, \Illuminate\Support\Facades\Auth::user(), (string) $this->fixName);
        $this->fixDone = ['n' => $n, 'fields' => collect($this->fixOn)->filter()->keys()->map(fn ($f) => \App\Support\Manifest\FixColumns::FIELDS[$f])->join(' and '),
            'file' => $this->fixName, 'by' => \Illuminate\Support\Facades\Auth::user()?->first_name, 'at' => now()->format('g:i A')];
        $this->fixPlan = null;
        Notification::make()->title($n.' boxes fixed')->success()->send();
    }

    protected string $view = 'filament.dev.maintenance';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedWrenchScrewdriver;

    protected static ?string $navigationLabel = 'Maintenance at accounts';

    protected static ?string $title = 'Maintenance at accounts';

    protected static ?string $slug = 'maintenance';

    protected static ?int $navigationSort = 4;

    /** Part 92 (board 127): Hide old trips: one date, and where (blank = show all). */
    public ?string $oldFrom = null;

    /** @var array<string, bool> */
    public array $oldWhere = [];

    public bool $oldLoaded = false;

    protected function loadOldTrips(): void
    {
        if ($this->oldLoaded) {
            return;
        }
        $this->oldFrom = \App\Support\Trips\ScanTrips::from()?->toDateString();
        $on = \App\Support\Trips\ScanTrips::groups();
        foreach (array_keys(\App\Support\Trips\ScanTrips::allGroups()) as $g) {
            $this->oldWhere[$g] = in_array($g, $on, true);
        }
        $this->oldLoaded = true;
    }

    public function saveOldTrips(): void
    {
        $this->validate(['oldFrom' => 'nullable|date']);
        \App\Support\Trips\ScanTrips::save($this->oldFrom ?: null, array_keys(array_filter($this->oldWhere)), array_keys(\App\Support\Trips\ScanTrips::allGroups()));
        Dev::log('tool', ['tool' => 'hide_old_trips', 'from' => $this->oldFrom, 'where' => array_keys(array_filter($this->oldWhere))]);
        Notification::make()->title($this->oldFrom ? 'Saved · trips made before '.\Illuminate\Support\Carbon::parse($this->oldFrom)->format('M j, Y').' are hidden' : 'Saved · every trip shows')->success()->send();
    }

    /** Part 81 (board 118): Clean old trips. Check first (nothing changes), then Fix. */
    public ?array $stale = null;

    public ?array $staleDone = null;

    public function checkStale(): void
    {
        $this->stale = \App\Support\Trips\StaleTrips::check();
        $this->staleDone = null;
        \App\Models\AppSetting::put('dev.stale_checked', now()->toIso8601String());
    }

    public function fixStale(): void
    {
        if (! $this->stale) {
            Notification::make()->title('Check old trips first.')->warning()->send();

            return;
        }
        $this->staleDone = \App\Support\Trips\StaleTrips::fix(\Illuminate\Support\Facades\Auth::user());
        $this->staleDone['by'] = \Illuminate\Support\Facades\Auth::user()?->first_name;
        $this->staleDone['at'] = now()->format('g:i A');
        $this->staleDone['office'] = $this->stale['office'] ?? 0;
        $this->stale = null;
        Notification::make()->title($this->staleDone['total'].' fixed')->body('Backup: '.$this->staleDone['file'])->success()->send();
    }

    public function clearCache(): void
    {
        Artisan::call('optimize:clear');
        if (app()->environment('production')) {
            Artisan::call('optimize');
        }
        Dev::log('tool', ['tool' => 'clear_cache']);
        Notification::make()->title('Na-clear ang cache.')->success()->send();
    }

    public function retryFailed(): void
    {
        $n = Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0;
        if ($n) {
            Artisan::call('queue:retry', ['id' => ['all']]);
        }
        Dev::log('tool', ['tool' => 'retry_failed', 'n' => $n]);
        Notification::make()->title($n ? $n.' job ang ibinalik sa queue.' : 'Walang bumagsak na job.')->success()->send();
    }

    /** Demo data: local only, and only in an empty database (a fresh Mac install). */
    public static function canDemo(): bool
    {
        return app()->environment('local') && Schema::hasTable('invoices') && Invoice::count() === 0;
    }

    public function demo(): void
    {
        abort_unless(static::canDemo(), 403);
        Artisan::call('db:seed', ['--class' => 'Database\\Seeders\\DemoSeeder', '--force' => true]);
        Dev::log('tool', ['tool' => 'demo_data']);
        Notification::make()->title('Nailagay ang demo data. Password ng lahat: password')->success()->send();
    }

    protected function getViewData(): array
    {
        $this->loadOldTrips();

        return [
            'oldGroups' => \App\Support\Trips\ScanTrips::allGroups(),
            'oldHidden' => $this->oldFrom ? \App\Support\Trips\ScanTrips::hidden($this->oldFrom) : null,
            'oldOpen' => $this->oldFrom ? \App\Support\Trips\ScanTrips::stillOpen($this->oldFrom) : null,
            'fixContainers' => \App\Models\Container::query()->when(trim($this->fixSearch) !== '', fn ($q) => $q->where('container_no', 'like', '%'.trim($this->fixSearch).'%'))
                ->with(['consolidator:id,company_name'])->withCount('invoices')->latest('id')->take(6)->get(),
            'fixPicked' => $this->fixContainer ? \App\Models\Container::withCount('invoices')->find($this->fixContainer) : null,
            'staleChecked' => rescue(fn () => ($v = \App\Models\AppSetting::get('dev.stale_checked')) ? \Illuminate\Support\Carbon::parse($v)->format('M j · g:i A') : null, null, false),
            'failed' => Schema::hasTable('failed_jobs') ? DB::table('failed_jobs')->count() : 0,
            'canDemo' => static::canDemo(),
            'devs' => Dev::ready() ? User::where('is_developer', true)->orderBy('email')->get(['id', 'email', 'first_name', 'is_active', 'updated_at']) : collect(),
        ];
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/Trips/ListsTrips.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/ListsTrips.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared\Trips;

use App\Filament\Tables\TripList;
use App\Models\Deliverylog;
use Filament\Actions\Action;
use Filament\Actions\CreateAction;
use Filament\Facades\Filament;
use Illuminate\Contracts\Pagination\CursorPaginator;
use Illuminate\Contracts\Pagination\Paginator;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/** Delivery trips list (board 42): title, Plan trips, New trip by hand and the stage tabs. All three panels. */
trait ListsTrips
{
    protected ?int $tripsPrimedFor = null;

    /** Part 92: "Show them anyway" (the old trips hidden by Dev › Hide old trips). */
    #[\Livewire\Attributes\Url(as: 'old')]
    public bool $showOld = false;

    protected function hideOld(): bool
    {
        return ! $this->showOld && \App\Support\Trips\ScanTrips::on('trips');
    }

    protected function modifyQueryWithActiveTab(\Illuminate\Database\Eloquent\Builder $query, bool $isResolvingRecord = false): \Illuminate\Database\Eloquent\Builder
    {
        $query = parent::modifyQueryWithActiveTab($query, $isResolvingRecord);

        return $this->hideOld() && ! $isResolvingRecord ? \App\Support\Trips\ScanTrips::limit($query, 'trips') : $query;
    }

    protected function getHeaderActions(): array
    {
        $plan = collect(Filament::getCurrentPanel()?->getPages() ?? [])->first(fn ($p) => is_subclass_of($p, PlanTripsPage::class));

        return array_values(array_filter([
            $plan ? Action::make('plan')->label('✦ Plan trips')->url(fn () => $plan::getUrl()) : null,
            CreateAction::make()->label('+ New trip by hand')->color('gray'),
        ]));
    }

    public function getTitle(): string
    {
        return 'Delivery trips';
    }

    public function getSubheading(): string|\Illuminate\Contracts\Support\Htmlable|null
    {
        $text = 'Every trip, who made it and how far it is. Click a trip for the details.';
        if (! \App\Support\Trips\ScanTrips::on('trips')) {
            return $text;
        }
        $day = \App\Support\Trips\ScanTrips::from()->format('M j, Y');

        return new \Illuminate\Support\HtmlString(e($text).'<br><small>'.($this->showOld
            ? 'Showing the trips made before '.e($day).' too. <a href="?old=0" style="color:#2f6fb0;font-weight:700">Hide them</a>'
            : 'Trips made before <b>'.e($day).'</b> are hidden (Dev › Hide old trips). <a href="?old=1" style="color:#2f6fb0;font-weight:700">Show them anyway</a>').'</small>');
    }

    public function getBreadcrumbs(): array
    {
        return [];
    }

    /** Speed: load cities, crew, truck and hub for the whole page at once. */
    public function getTableRecords(): Collection|Paginator|CursorPaginator
    {
        $records = parent::getTableRecords();
        if ($this->tripsPrimedFor !== spl_object_id($records)) { // again only when Filament reloads the rows
            $this->tripsPrimedFor = spl_object_id($records);
            TripList::prime($records instanceof Paginator || $records instanceof CursorPaginator ? $records->items() : $records);
        }

        return $records;
    }

    public function getTabs(): array
    {
        $base = Deliverylog::query()->where('deliverylogs.logistichub_id', Auth::user()->logistichub_id);

        return TripList::tabs($this->hideOld() ? \App\Support\Trips\ScanTrips::limit($base, 'trips') : $base);
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Tables/WhdeliverylogsTable.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Tables'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Tables/WhdeliverylogsTable.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Tables;

use App\Filament\Tables\TripBoardColumns;
use App\Filament\Warehouse\Resources\Whdeliverylogs\TruckHereAction;
use App\Support\Boxes\Crossdock;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteBulkAction;
use Filament\Actions\EditAction;
use Filament\Notifications\Notification;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ToggleColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

class WhdeliverylogsTable
{
    public static function configure(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query) => TripBoardColumns::withProgress(\App\Support\Trips\ScanTrips::limit($query, 'wh_trips'), 'warehouse')) // Part 92: Dev › Hide old trips
            ->columns([
                TextColumn::make('trip_number')
                    ->searchable(),
                TripBoardColumns::status('warehouse'),
                TripBoardColumns::progress('warehouse'),
                TextColumn::make('truck.plate_no')
                    ->numeric()
                    ->sortable(),
                TextColumn::make('warehouse.name')
                    ->label('Warehouse')
                    ->sortable(),
                TextColumn::make('truck_here')
                    ->label('Truck')
                    ->badge()->color('warning')
                    ->getStateUsing(fn ($record) => $record->truck_here ? '🚚 Here, loading' : null)
                    ->visible(fn () => Crossdock::ready()),
                TextColumn::make('Total Invoices')
                    ->label('Total Invoices')
                    ->badge()
                    ->color('danger')
                    ->getStateUsing(function ($record) {
                        return $record->whtripinvoices()->count();
                    }),
                TextColumn::make('Total Load')
                    ->label('Total Load')
                    ->badge()
                    ->color('danger')
                    ->getStateUsing(function ($record) {
                        return $record->whtripinvoices()
                            ->where('is_loaded', true)
                            ->count();
                    }),
                TextColumn::make('City')
                    ->label('City')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('whtripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
                            ->where('whtripinvoices.whdeliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_city')->where('invoices.receiver_city', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_city')->pluck('invoices.receiver_city');
                        //   ->implode(" , ");
                    }),
                TextColumn::make('Province')
                    ->label('Province')
                    ->separator(',')
                    ->color('primary')
                    ->listWithLineBreaks()
                    ->limitList(3)
                    ->expandableLimitedList()
                    ->getStateUsing(function ($record) {
                        // only the distinct places, straight from the database (a trip can hold thousands of boxes)
                        return DB::table('whtripinvoices')
                            ->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
                            ->where('whtripinvoices.whdeliverylog_id', $record->id)
                            ->whereNotNull('invoices.receiver_province')->where('invoices.receiver_province', '!=', '')
                            ->distinct()->orderBy('invoices.receiver_province')->pluck('invoices.receiver_province');
                        //   ->implode(" , ");
                    }),
                TextColumn::make('departure_date')
                    ->date()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('delivery_date')
                    ->date()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('user.full_name')
                    ->numeric()
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->sortable(),
                TextColumn::make('created_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('updated_at')
                    ->dateTime()
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                ToggleColumn::make('is_active')
                    ->label('Active')
                    ->onColor('success')
                    ->offColor('danger')
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),
                ToggleColumn::make('is_lock')
                    ->label('Lock')
                    ->onColor('success')
                    ->offColor('danger')
                    ->sortable()
                    ->toggleable(isToggledHiddenByDefault: true),

            ])
            ->filters([
                TripBoardColumns::filter('warehouse'),
                SelectFilter::make('is_lock')
                    ->label('Is Locked')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ]),
                SelectFilter::make('is_active')
                    ->label('Is Active')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ])->default(1),
            ])->deferFilters(false)
            ->recordActions([
                TruckHereAction::make(),
                ActionGroup::make([
                    Action::make('locktrip')
                        ->requiresConfirmation()
                        ->label(function ($record) {
                            return $record->is_lock ? 'Unlock Trip' : 'Lock Trip';
                        })
                        ->color('info')
                        ->icon(function ($record) {
                            return $record->is_lock ? Heroicon::LockOpen : Heroicon::LockClosed;
                        })
                        ->hidden(function ($record) {
                            //  dd(Auth::user()->hasRole('super_admin'));
                            return Auth::user()->is_admin ? false : true;
                        })
                        // Before the truck leaves: customers not complete on it, with a reason for each box left behind.
                        ->schema(fn ($record) => $record->is_lock ? [] : \App\Support\Boxes\TruckSets::reasonFields($record))
                        ->modalWidth(fn ($record) => ! $record->is_lock && \App\Support\Boxes\TruckSets::open($record) ? '3xl' : 'md')
                        ->action(function ($record, array $data) {
                            if (! $record->is_lock) {
                                \App\Support\Boxes\TruckSets::saveReasons($record, $data['why'] ?? []);
                            }
                            $record->update([
                                'is_lock' => ! $record->is_lock,
                            ]);

                            Notification::make()
                                ->title($record->is_lock ? 'Trip Locked Successfully' : 'Trip Unlocked Successfully')
                                ->success()
                                ->send();
                        }),
                    EditAction::make()
                        ->label('Edit')
                        ->icon(Heroicon::PencilSquare)
                        ->hidden(function ($record) {
                            return $record->is_lock;
                        }),
                ]),
            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    DeleteBulkAction::make(),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Widgets/ActiveTrips.php
mkdir -p 'app/Filament/Widgets'
cat > 'app/Filament/Widgets/ActiveTrips.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Widgets;

use App\Filament\Resources\Deliverylogs\DeliverylogResource;
use App\Models\Deliverylog;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Columns\ViewColumn;
use Filament\Tables\Table;
use Filament\Widgets\TableWidget;
use Illuminate\Support\Facades\Auth;

class ActiveTrips extends TableWidget
{
    protected static ?int $sort = 2;

    protected int|string|array $columnSpan = 'full';

    protected static ?string $heading = 'Trips on the road';

    public function table(Table $table): Table
    {
        return $table
            ->query(\App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'assign') // Part 92: Dev › Hide old trips
                ->with(['truck:id,plate_no,description', 'destination:id,hub_name'])
                ->withCount([
                    'tripinvoices as boxes_count',
                    'tripinvoices as loaded_count' => fn ($q) => $q->where('is_loaded', true),
                    'tripinvoices as delivered_count' => fn ($q) => $q->where('is_delivered', true),
                ])
                ->where('logistichub_id', Auth::user()->logistichub_id)
                ->where('is_active', true)
                ->latest('departure_date'))
            ->paginated([5, 10, 25])
            ->defaultPaginationPageOption(5)
            ->emptyStateIcon('heroicon-o-truck')
            ->emptyStateHeading('No active trips')
            ->emptyStateDescription('Create a trip and assign invoices to see it here.')
            ->recordUrl(fn (Deliverylog $record) => DeliverylogResource::getUrl('edit', ['record' => $record]))
            ->columns([
                TextColumn::make('trip_number')->label('Trip')->weight('bold')->searchable(),
                TextColumn::make('destination.hub_name')->label('Going to'),
                TextColumn::make('truck.plate_no')->label('Truck')->description(fn (Deliverylog $record) => $record->truck?->description),
                TextColumn::make('departure_date')->label('Departs')->date('M j'),
                TextColumn::make('eta')->label('ETA')->date('M j'),
                ViewColumn::make('progress')->label('Loaded / delivered')->view('filament.widgets.trip-progress'),
            ]);
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Support/Shipping/Shipments.php
mkdir -p 'app/Support/Shipping'
cat > 'app/Support/Shipping/Shipments.php' <<'DISPATCH_FILE_END_5'
<?php

namespace App\Support\Shipping;

use App\Models\Boxes\SetSplit;
use App\Models\Boxissue;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Invoiceissue;
use App\Models\Logistichub;
use App\Models\Shipping\SeaShipment;
use App\Models\Shipping\SeaShipmentScan;
use App\Models\Shipping\SeaShipmentStop;
use App\Models\Shipping\WrongHubBox;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxSets;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Sea shipments: a normal trip to the port (to a partner hub), then the van and seal,
 * the port check, the ship, and receiving at the partner hub.
 */
class Shipments
{
    public const MODES = ['container' => 'Container (truck to port → container)', 'roro' => 'RoRo (our truck rides the ferry)', 'lcl' => 'LCL (a forwarder carries a few boxes)'];

    /** LCL (board 62): our truck hands the boxes to a forwarder; the partner hub picks them up there. */
    public const LCL = [
        'preparing' => ['Preparing', 'Preparing to ship to {hub}'],
        'sealed' => ['Loaded', 'Loaded for {hub}'],
        'to_port' => ['Truck to the forwarder', 'On the way to the forwarder'],
        'at_port' => ['Handed to the forwarder', 'With the forwarder{fwd}'],
        'sailed' => ['Shipped by the forwarder', 'On the way to {hub} by sea{eta}'],
        'arrived' => ['Ready to pick up', 'Ready to pick up at {pickup}'],
        'picked_up' => ['Picked up', 'On the way to {hub}'],
        'received' => ['Received', 'At {hub}'],
    ];

    /** Fewer boxes than this in a container: suggest LCL. */
    public const LCL_HINT = 40;

    /** How the forwarder charges. */
    public const CHARGES = ['cbm' => 'Per CBM', 'kg' => 'Per kilo', 'box' => 'Per box'];

    public const PORT_CHECKS = ['full' => 'Full scan at the port', 'count' => 'Count only + photo of the receipt', 'off' => 'Off (with a reason)'];

    /** status => [label for container, label for RoRo, what the receiver sees] */
    public const STATUSES = [
        'preparing' => ['Preparing', 'Preparing', 'Preparing to ship to {hub}'],
        'sealed' => ['Loaded & sealed', 'Loaded, truck door sealed', 'Loaded for {hub}'],
        'to_port' => ['Truck to port', 'Driving to port', 'On the way to the port'],
        'at_port' => ['At the port', null, 'At the port, waiting to sail'],
        'sailed' => ['Sailed', 'On the ferry', 'On the way to {hub} by sea{eta}'],
        'arrived' => ['Arrived port', 'Off the ferry', 'Arrived at {port}'],
        'picked_up' => ['Picked up', null, 'On the way to {hub}'],
        'received' => ['Received', 'Received', 'At {hub}'],
    ];

    public static function ready(): bool
    {
        return Schema::hasTable('sea_shipments');
    }

    /** The steps of this shipment, in order. */
    public static function steps(SeaShipment $s): array
    {
        if ($s->mode === 'lcl') {
            return collect(static::LCL)->map(fn ($v) => $v[0])->all();
        }
        $i = $s->mode === 'roro' ? 1 : 0;

        return collect(static::STATUSES)->map(fn ($v) => $v[$i])->filter()->all();
    }

    public static function label(SeaShipment $s, ?string $status = null): string
    {
        return static::steps($s)[$status ?? $s->status] ?? ucfirst((string) ($status ?? $s->status));
    }

    public static function next(SeaShipment $s): ?string
    {
        $keys = array_keys(static::steps($s));
        $i = array_search($s->status, $keys, true);

        return $i === false ? $keys[0] : ($keys[$i + 1] ?? null);
    }

    /** Which steps the partner hub presses (the office presses the others). */
    public static function hubStep(string $status): bool
    {
        return in_array($status, ['picked_up', 'received'], true);
    }

    /** What the receiver sees on tracking. */
    public static function trackText(SeaShipment $s, ?int $tripId = null): string
    {
        $stop = $tripId ? static::stopOf($s, $tripId) : null;
        $hubName = $stop?->hub?->hub_name ?? $s->hub?->hub_name ?? 'the hub';
        if ($stop?->received_at) {
            return 'At '.$hubName;
        }
        $t = $s->mode === 'lcl' ? (static::LCL[$s->status][1] ?? '') : (static::STATUSES[$s->status][2] ?? '');
        if ($s->mode === 'roro' && $stop?->arrived_at && ! $stop->received_at) {
            return 'Our truck is at '.$hubName;
        }
        $before = $stop ? static::stops($s)->filter(fn ($x) => $x->stop < $stop->stop && ! $x->received_at) : collect();
        if ($stop && $stop->stop > 1 && $before->isEmpty() && in_array($s->status, ['arrived', 'picked_up', 'sailed'], true)) {
            return 'On the way to '.$hubName;
        }

        return strtr($t, ['{hub}' => $hubName, '{port}' => $s->port_to ?: 'the port', '{pickup}' => $s->pick_up_at ?: ($s->forwarder ?: 'the forwarder'),
            '{fwd}' => $s->forwarder ? ' ('.$s->forwarder.')' : '',
            '{eta}' => $s->eta && $s->status === 'sailed' ? ' · arriving about '.$s->eta->format('M j') : '']);
    }

    /** "CEB-0007" */
    public static function newCode(Logistichub $hub): string
    {
        $prefix = strtoupper(preg_replace('/[^A-Za-z]/', '', (string) $hub->hub_code)) ?: 'SEA';
        $n = SeaShipment::where('code', 'like', $prefix.'-%')->count() + 1;
        do {
            $code = $prefix.'-'.str_pad((string) $n++, 4, '0', STR_PAD_LEFT);
        } while (SeaShipment::where('code', $code)->exists());

        return $code;
    }

    /** Open trips to a partner hub reached by sea that are not a shipment yet ($all: every partner hub). */
    public static function tripsFor(int|false|null $hub, bool $all = false): Collection
    {
        if ($hub === false) {
            return collect();
        }
        $sea = ! $all && Islands::ready() ? (Islands::seaHubIds() ?: [0]) : null;

        return \App\Support\Trips\ScanTrips::limit(Deliverylog::query(), 'sea') // Part 92: Dev › Hide old trips
            ->with('destination', 'truck:id,plate_no')->withCount('tripinvoices')
            ->where('is_active', true)
            ->whereHas('destination', fn ($q) => $q->where('is_company', true)->when($sea, fn ($q) => $q->whereIn('id', $sea)))
            ->whereNotIn('id', SeaShipment::select('deliverylog_id'))
            ->when(static::stopsReady(), fn ($q) => $q->whereNotIn('id', SeaShipmentStop::select('deliverylog_id')))
            ->when($hub !== null, fn ($q) => $q->where('logistichub_id', $hub))
            ->latest('id')->limit(50)->get();
    }

    /**
     * One container. With more trips (one per hub) the first trip's hub unloads first.
     *
     * @param  Deliverylog|array<int, Deliverylog>  $trips
     */
    public static function create(Deliverylog|array $trips, string $mode = 'container', ?string $portCheck = null): SeaShipment
    {
        $trips = array_values(is_array($trips) ? $trips : [$trips]);
        $trip = $trips[0];
        $hub = Logistichub::findOrFail($trip->assigned_to);

        return DB::transaction(function () use ($trips, $trip, $hub, $mode, $portCheck) {
            $s = SeaShipment::create([
            'code' => static::newCode($hub), 'deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id,
            'mode' => array_key_exists($mode, static::MODES) ? $mode : 'container',
            'port_check' => $mode === 'roro' ? 'off' : ($mode === 'lcl' ? 'count' : ($portCheck && isset(static::PORT_CHECKS[$portCheck]) ? $portCheck : 'count')),
            'port_reason' => $mode === 'roro' ? 'RoRo: the truck drives onto the ferry' : null,
            'status' => 'preparing', 'status_log' => [['status' => 'preparing', 'at' => now()->toIso8601String(), 'by' => Auth::id()]],
            'port_to' => Islands::port($hub), 'created_by' => Auth::id(),
            ]);
            if (static::stopsReady()) {
                foreach ($trips as $i => $t) {
                    SeaShipmentStop::create(['sea_shipment_id' => $s->id, 'deliverylog_id' => $t->id, 'logistichub_id' => (int) $t->assigned_to, 'stop' => $i + 1]);
                    // board 62: the other trips go with the main truck
                    if ($i > 0) {
                        SeaTrucks::goWithMain($s, (int) $t->id);
                    }
                }
            }

            return $s;
        });
    }

    /** More trips in one container must go to the same port. Returns the ports when they differ. */
    public static function portClash(array $trips): array
    {
        $ports = collect($trips)->map(fn ($t) => ($h = Logistichub::find($t->assigned_to)) ? (Islands::port($h) ?: $h->hub_name) : null)->filter()->unique()->values()->all();

        return count($ports) > 1 ? $ports : [];
    }

    // ------------------------------------------------------------------ stops (one container, more hubs)

    public static function stopsReady(): bool
    {
        static $ready;

        return $ready ??= Schema::hasTable('sea_shipment_stops');
    }

    /** The hubs of the container in unloading order. A shipment from before stops has one: its trip. */
    public static function stops(SeaShipment $s): Collection
    {
        $stops = static::stopsReady() ? $s->stops()->with('hub:id,hub_name,hub_code', 'trip:id,trip_number,truck_id')->get() : collect();

        return $stops->isNotEmpty() ? $stops : collect([new SeaShipmentStop(['sea_shipment_id' => $s->id, 'deliverylog_id' => $s->deliverylog_id, 'logistichub_id' => $s->logistichub_id, 'stop' => 1,
            'received_at' => $s->status === 'received' ? now() : null])]);
    }

    /** @return list<int> */
    public static function tripIds(SeaShipment $s): array
    {
        return static::stops($s)->pluck('deliverylog_id')->map(fn ($id) => (int) $id)->all();
    }

    public static function stopOf(SeaShipment $s, int $tripId): ?SeaShipmentStop
    {
        return static::stops($s)->first(fn ($x) => (int) $x->deliverylog_id === $tripId);
    }

    /** The stop of this hub, if the container goes there. */
    public static function stopFor(SeaShipment $s, int $hubId): ?SeaShipmentStop
    {
        return static::stops($s)->first(fn ($x) => (int) $x->logistichub_id === $hubId);
    }

    /** The hub that unloads now: the first stop not received yet. */
    public static function currentStop(SeaShipment $s): ?SeaShipmentStop
    {
        return static::stops($s)->first(fn ($x) => ! $x->received_at);
    }

    /** The shipment a trip goes on (as its main trip or another stop). */
    public static function forTrip(?int $tripId): ?SeaShipment
    {
        if (! $tripId || ! static::ready()) {
            return null;
        }
        $id = static::stopsReady() ? SeaShipmentStop::where('deliverylog_id', $tripId)->value('sea_shipment_id') : null;

        return $id ? SeaShipment::find($id) : SeaShipment::where('deliverylog_id', $tripId)->first();
    }

    /** All trips that are part of a sea shipment (for lists that must leave them out). */
    public static function allTripIds(): \Illuminate\Database\Query\Builder|array
    {
        if (! static::ready()) {
            return [];
        }

        return static::stopsReady()
            ? DB::table('sea_shipment_stops')->select('deliverylog_id')->union(DB::table('sea_shipments')->select('deliverylog_id'))
            : DB::table('sea_shipments')->select('deliverylog_id');
    }

    /** Loading the container: the hub that unloads last goes deep inside, the first near the door. */
    public static function loadZone(int $tripId): ?array
    {
        $s = static::forTrip($tripId);
        $stops = $s ? static::stops($s) : collect();
        if ($stops->count() < 2) {
            return null;
        }
        $stop = $stops->first(fn ($x) => (int) $x->deliverylog_id === $tripId);
        $zone = $stop->stop === 1 ? 'back' : ($stop->stop === $stops->count() ? 'front' : 'middle');

        return ['zone' => $zone, 'stop' => $stop->stop, 'hub' => $stop->hub?->hub_name];
    }

    /** While preparing: use another trip. The code stays when the hub is the same. */
    public static function changeTrip(SeaShipment $s, Deliverylog $trip): bool
    {
        if ($s->status !== 'preparing' || SeaShipment::where('deliverylog_id', $trip->id)->where('id', '!=', $s->id)->exists()
            || (static::stopsReady() && SeaShipmentStop::where('deliverylog_id', $trip->id)->exists())) {
            return false;
        }
        $hub = Logistichub::findOrFail($trip->assigned_to);
        if (static::stopsReady()) {
            SeaShipmentStop::where('sea_shipment_id', $s->id)->where('deliverylog_id', $s->deliverylog_id)->update(['deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id]);
        }
        $s->update(['deliverylog_id' => $trip->id, 'logistichub_id' => $hub->id,
            'code' => (int) $hub->id === (int) $s->logistichub_id ? $s->code : static::newCode($hub),
            'port_to' => (int) $hub->id === (int) $s->logistichub_id ? $s->port_to : Islands::port($hub)]);

        return true;
    }

    /** While preparing: take the shipment away. The trip and its boxes stay as they are. */
    public static function remove(SeaShipment $s): bool
    {
        if ($s->status !== 'preparing') {
            return false;
        }
        DB::transaction(function () use ($s) {
            SeaShipmentScan::where('sea_shipment_id', $s->id)->delete();
            if (static::stopsReady()) {
                SeaShipmentStop::where('sea_shipment_id', $s->id)->delete();
            }
            $s->delete();
        });

        return true;
    }

    /** While preparing: add another hub's trip to the container (unloads after the others). */
    public static function addStop(SeaShipment $s, Deliverylog $trip): bool
    {
        if ($s->status !== 'preparing' || ! static::stopsReady() || static::forTrip($trip->id) || static::portClash([$s->trip, $trip])) {
            return false;
        }
        $n = (int) static::stops($s)->max('stop');
        SeaShipmentStop::create(['sea_shipment_id' => $s->id, 'deliverylog_id' => $trip->id, 'logistichub_id' => (int) $trip->assigned_to, 'stop' => $n + 1]);
        SeaTrucks::goWithMain($s, (int) $trip->id); // board 62: it goes with the main truck

        return true;
    }

    /** While preparing: take another hub's trip out of the container (not the first one). */
    public static function removeStop(SeaShipment $s, int $tripId): bool
    {
        if ($s->status !== 'preparing' || $tripId === (int) $s->deliverylog_id || ! static::stopsReady()) {
            return false;
        }
        $gone = SeaShipmentStop::where('sea_shipment_id', $s->id)->where('deliverylog_id', $tripId)->first();
        if ($gone?->own_truck_id) {
            Deliverylog::whereKey($tripId)->update(['truck_id' => $gone->own_truck_id]); // its own truck back
        }
        $deleted = SeaShipmentStop::where('sea_shipment_id', $s->id)->where('deliverylog_id', $tripId)->delete();
        foreach (SeaShipmentStop::where('sea_shipment_id', $s->id)->orderBy('stop')->get()->values() as $i => $x) {
            $x->update(['stop' => $i + 1]);
        }

        return $deleted > 0;
    }

    /** Shipments a person may see. null hub = all (Admin). */
    public static function visible(int|false|null $hub): Builder
    {
        return SeaShipment::query()->with(['hub:id,hub_name,hub_code', 'trip:id,trip_number,logistichub_id,truck_id', 'trip.truck:id,plate_no'])
            ->when($hub === false, fn ($q) => $q->whereRaw('1 = 0'))
            ->when(is_int($hub), fn ($q) => $q->where(fn ($q) => $q->where('logistichub_id', $hub)
                ->orWhereIn('deliverylog_id', Deliverylog::where('logistichub_id', $hub)->select('id'))
                ->when(static::stopsReady(), fn ($q) => $q->orWhereIn('id', SeaShipmentStop::where('logistichub_id', $hub)->select('sea_shipment_id')))));
    }

    // ------------------------------------------------------------------ counts

    /** @return array{onTrip: int, loaded: int, port: ?int, received: int, missingPort: Collection, missingHub: Collection, perBox: ?float} */
    public static function counts(SeaShipment $s): array
    {
        $stops = static::stops($s);
        $rows = Tripinvoice::whereIn('deliverylog_id', $stops->pluck('deliverylog_id'))->get();
        $loaded = $rows->where('is_loaded', true);
        $scans = SeaShipmentScan::where('sea_shipment_id', $s->id)->get()->groupBy('step');
        $portIds = ($scans['port'] ?? collect())->pluck('invoice_id')->all();
        $recIds = ($scans['received'] ?? collect())->pluck('invoice_id')->all();
        $port = match ($s->port_check) { 'full' => count($portIds), 'count' => $s->port_count, default => null };
        // Missing at a hub: only the stops that finished receiving (one stop: as before).
        $doneTrips = $stops->count() > 1 ? $stops->filter(fn ($x) => $x->received_at)->pluck('deliverylog_id')->map(fn ($i) => (int) $i)->all() : null;
        $atHub = $doneTrips !== null ? $doneTrips !== [] : (in_array($s->status, ['arrived', 'picked_up', 'received'], true) || count($recIds) > 0);
        if ($doneTrips !== null) {
            $loaded2 = $loaded->filter(fn ($r) => in_array((int) $r->deliverylog_id, $doneTrips, true));
        }

        return [
            'onTrip' => $rows->count(), 'loaded' => $loaded->count(), 'port' => $port, 'received' => count($recIds),
            'missingPort' => $s->port_check === 'full' && count($portIds) > 0 ? $loaded->reject(fn ($r) => in_array($r->invoice_id, $portIds, true))->pluck('invoice')->values() : collect(),
            'missingHub' => $atHub ? ($loaded2 ?? $loaded)->reject(fn ($r) => in_array($r->invoice_id, $recIds, true))->pluck('invoice')->values() : collect(),
            'perBox' => $loaded->count() > 0 && $s->cost() > 0 ? round($s->cost() / $loaded->count(), 2) : null,
        ];
    }

    // ------------------------------------------------------------------ moving on

    /** The sea shipment of the driver's trip, waiting for the count at the port (Count only). */
    public static function forDriverPort(?\App\Models\Deliverylog $trip): ?SeaShipment
    {
        if (! $trip || ! static::ready()) {
            return null;
        }

        $s = static::forTrip($trip->id);

        return $s && $s->port_check === 'count' && in_array($s->status, ['preparing', 'sealed', 'to_port', 'at_port'], true) ? $s->loadMissing('hub:id,hub_name') : null;
    }

    /** The driver typed the count at the port (and took the receipt photo). */
    public static function driverPort(SeaShipment $s, int $count, ?string $receipt, ?float $lat, ?float $lng): void
    {
        $s->update(array_filter([
            'port_count' => $count, 'port_receipt' => $receipt ?? $s->port_receipt, 'port_by' => Auth::id(), 'port_at' => now(),
            'port_lat' => $lat, 'port_lng' => $lng,
        ], fn ($v) => $v !== null));
        // the truck is at the port: move the shipment along when it was on its way there
        if ($s->status === 'to_port' && ! static::blockers($s->fresh(), 'at_port')) {
            static::move($s->fresh(), 'at_port');
        }
    }

    /** What stops the shipment going to the next step (empty = can go). */
    public static function blockers(SeaShipment $s, ?string $to = null): array
    {
        $to ??= static::next($s);
        $out = [];
        $c = static::counts($s);
        if ($to === 'sealed') {
            if ($c['onTrip'] === 0) {
                $out[] = 'No boxes on trip '.$s->trip?->trip_number.' yet.';
            } elseif ($c['loaded'] < $c['onTrip']) {
                $out[] = ($c['onTrip'] - $c['loaded']).' boxes on the trip are not loaded (scanned) yet.';
            }
            $open = Deliverylog::whereIn('id', static::tripIds($s))->get()->flatMap(fn ($t) => BoxSets::openOnTrip($t))->filter(fn ($o) => collect($o['missing'])->contains(fn ($m) => ! $m['reason']));
            if ($open->isNotEmpty()) {
                $out[] = $open->count().' '.str('customer')->plural($open->count()).' missing boxes without a reason: '.$open->take(3)->pluck('name')->join(', ').'.';
            }
            if (! $s->seal_no && $s->mode !== 'lcl') {
                $out[] = 'Type the seal number.';
            }
        }
        if ($to === 'at_port' || ($to === 'sailed' && $s->mode === 'roro')) {
            $out = array_merge($out, match ($s->port_check) {
                'full' => $c['port'] ? [] : ['Scan the boxes at the port first (Scan app → Port check).'],
                'count' => $s->port_count !== null ? [] : ['Type how many boxes were handed over at the port.'],
                default => $s->port_reason ? [] : ['Say why the port check is off.'],
            });
        }
        if ($to === 'sailed' && $s->mode === 'lcl') {
            if (! $s->forwarder || ! $s->waybill_no) {
                $out[] = 'Type the forwarder and the waybill number.';
            }
        } elseif ($to === 'sailed' && (! $s->vessel || ! $s->eta)) {
            $out[] = 'Type the vessel and the arrival date (ETA).';
        }

        return $out;
    }

    public static function move(SeaShipment $s, string $to, ?User $by = null): bool
    {
        if ($to !== static::next($s) || static::blockers($s, $to)) {
            return false;
        }
        $log = (array) $s->status_log;
        $log[] = ['status' => $to, 'at' => now()->toIso8601String(), 'by' => ($by ?? Auth::user())?->id];
        $s->update(['status' => $to, 'status_log' => $log]);
        // Part 60: every box on the shipment gets this step in its Box history
        \App\Support\Boxes\BoxEvents::many(Tripinvoice::whereIn('deliverylog_id', static::tripIds($s))->pluck('invoice_id'), 'sea',
            static::label($s, $to).' · '.$s->code, ['user' => $by ?? Auth::user(), 'ref_type' => 'sea', 'ref_id' => $s->id,
                'detail' => match ($to) { 'sealed' => $s->seal_no ? 'Seal '.$s->seal_no : null, 'sailed' => trim(($s->vessel ?? '').($s->eta ? ' · ETA '.$s->eta->format('M j') : ''), ' ·') ?: null, default => null }]);

        return true;
    }

    /** When a step was reached. */
    public static function when(SeaShipment $s, string $status): ?string
    {
        $e = collect((array) $s->status_log)->where('status', $status)->last();

        return $e ? \Illuminate\Support\Carbon::parse($e['at'])->format('M j · g:i A') : null;
    }

    // ------------------------------------------------------------------ boxes

    /** The open shipment a box is on (not received at the hub yet), if any. */
    public static function stillAtSea(Tripinvoice $row): ?SeaShipment
    {
        if (! static::ready() || ! $row->deliverylog_id) {
            return null;
        }
        $s = static::forTrip((int) $row->deliverylog_id);
        if (! $s || $s->status === 'received' || static::stopOf($s, (int) $row->deliverylog_id)?->received_at) {
            return null;
        }

        return SeaShipmentScan::where('sea_shipment_id', $s->id)->where('invoice_id', $row->invoice_id)->where('step', 'received')->exists() ? null : $s;
    }

    /** Scan a box at the port, or at the partner hub. */
    public static function scan(SeaShipment $s, Tripinvoice $row, string $step): bool
    {
        $created = SeaShipmentScan::firstOrCreate(['sea_shipment_id' => $s->id, 'invoice_id' => $row->invoice_id, 'step' => $step], ['user_id' => Auth::id(), 'created_at' => now()]);

        return $created->wasRecentlyCreated;
    }

    /** The section of this box is for another partner hub: put it on the Wrong hub list. */
    public static function checkWrongHub(SeaShipment $s, Tripinvoice $row): ?WrongHubBox
    {
        $section = $row->invdata?->whSection;
        $hubId = (int) (static::stopOf($s, (int) $row->deliverylog_id)?->logistichub_id ?? $s->logistichub_id);
        if (! $section?->logistichub_id || (int) $section->logistichub_id === $hubId) {
            return null;
        }

        return WrongHubBox::firstOrCreate(['invoice_id' => $row->invoice_id, 'logistichub_id' => $hubId, 'status' => 'waiting'], [
            'tripinvoice_id' => $row->id, 'correct_hub_id' => $section->logistichub_id, 'sea_shipment_id' => $s->id,
            'reason' => 'wrong_hub', 'created_by' => Auth::id(),
        ]);
    }

    /**
     * A partner hub finished receiving its part of the container: its missing boxes get an
     * Invoice Issue each. With more hubs the container is passed on to the next one; the
     * shipment is Received when the last hub finished. Returns how many issues were opened.
     */
    public static function finishReceiving(SeaShipment $s, ?User $by = null, ?int $hubId = null): int
    {
        $by ??= Auth::user();
        $stop = $hubId ? static::stopFor($s, $hubId) : static::currentStop($s);
        if (! $stop) {
            return 0;
        }
        $type = Boxissue::firstOrCreate(['issue_type' => 'Missing box']);
        $received = SeaShipmentScan::where('sea_shipment_id', $s->id)->where('step', 'received')->pluck('invoice_id')->all();
        $missing = Tripinvoice::where('deliverylog_id', $stop->deliverylog_id)->where('is_loaded', true)->whereNotIn('invoice_id', $received)->get();
        $hubName = $stop->hub?->hub_name ?? $s->hub?->hub_name;
        $made = 0;
        DB::transaction(function () use ($s, $stop, $missing, $type, $by, $hubName, &$made) {
            foreach ($missing as $row) {
                $exists = Invoiceissue::where('invoice_id', $row->invoice_id)->where('boxissue_id', $type->id)->where('remarks', 'like', '%'.$s->code.'%')->exists();
                if (! $exists) {
                    Invoiceissue::create(['invoice' => $row->invoice, 'invoice_id' => $row->invoice_id, 'container_id' => Invoice::whereKey($row->invoice_id)->value('container_id'), 'boxissue_id' => $type->id,
                        'remarks' => "Not in sea shipment {$s->code} when {$hubName} received it.", 'user_id' => $by?->id]);
                    $made++;
                }
            }
            if ($stop->exists) {
                $stop->update(['received_at' => now(), 'received_by' => $by?->id, 'missing' => $missing->count()]);
            }
            $next = $stop->exists ? static::currentStop($s->fresh()) : null;
            $log = (array) $s->status_log;
            if ($next) {
                $log[] = ['status' => 'passed', 'at' => now()->toIso8601String(), 'by' => $by?->id, 'to' => $next->hub?->hub_name, 'from' => $hubName];
                $s->update(['status_log' => $log]);
            } elseif ($s->status !== 'received') {
                $log[] = ['status' => 'received', 'at' => now()->toIso8601String(), 'by' => $by?->id];
                $s->update(['status' => 'received', 'status_log' => $log]);
                \App\Support\Boxes\BoxEvents::many(Tripinvoice::whereIn('deliverylog_id', static::tripIds($s))->pluck('invoice_id'), 'sea', static::label($s, 'received').' · '.$s->code,
                    ['user' => $by, 'ref_type' => 'sea', 'ref_id' => $s->id, 'detail' => $hubName]);
            }
        });

        return $made;
    }

    /** Set info for a box at the partner hub: "2 of 3 arrived · 1 still in Manila". */
    public static function setAtHub(SeaShipment $s, Invoice $invoice): ?array
    {
        $all = BoxSets::members($invoice);
        if ($all->count() < 2) {
            return null;
        }
        $rec = SeaShipmentScan::where('sea_shipment_id', $s->id)->where('step', 'received')->whereIn('invoice_id', $all->pluck('id'))->pluck('invoice_id')->all();
        $onShip = Tripinvoice::whereIn('deliverylog_id', static::tripIds($s))->whereIn('invoice_id', $all->pluck('id'))->pluck('invoice_id')->all();
        $here = count($rec);
        $notShipped = $all->reject(fn ($b) => in_array($b->id, $onShip, true));
        $toScan = count($onShip) - $here;
        $reasons = SetSplit::whereIn('invoice_id', $notShipped->pluck('id'))->pluck('reason', 'invoice_id');
        $parts = [];
        if ($toScan > 0) {
            $parts[] = $toScan.' more in this container';
        }
        if ($notShipped->isNotEmpty()) {
            $parts[] = $notShipped->count().' still in Manila ('.$notShipped->map(fn ($b) => $b->invoice.(isset($reasons[$b->id]) ? ' · '.(SetSplit::REASONS[$reasons[$b->id]] ?? $reasons[$b->id]) : ''))->join(', ').'), it follows';
        }

        return ['n' => $here, 'of' => $all->count(), 'name' => \Illuminate\Support\Str::title((string) $invoice->receiver_name),
            'text' => $parts ? implode(' · ', $parts) : '✓ All '.$all->count().' boxes arrived', 'kind' => $notShipped->isNotEmpty() ? 'split' : ($toScan ? 'wait' : 'done')];
    }
}
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Support/TripFlow.php
mkdir -p 'app/Support'
cat > 'app/Support/TripFlow.php' <<'DISPATCH_FILE_END_6'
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
    public static function take(Deliverylog $trip, ?User $by = null): void
    {
        if (! static::ready() || $trip->taken_at) {
            return;
        }
        $by ??= Auth::user();
        $trip->forceFill(['taken_at' => now(), 'taken_by' => $by?->id, 'taken_boxes' => static::boxes($trip)->count(), 'is_current' => true])->save();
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
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/Trips/ScanTrips.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/ScanTrips.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support\Trips;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;

/**
 * Part 81 (board 118 D5): Admin › Settings › Scan app › "Show trips made on or after".
 * Trips made before the day the new system started are hidden from the scan stations (not deleted:
 * the office still has them in Trips, Box history and Find a box).
 */
class ScanTrips
{
    public const KEY = 'scan.trips_from';

    public const GROUPS_KEY = 'scan.trips_from_groups';

    public const GROUPS = [
        'delivery' => 'Load truck · Hub load',
        'transfer' => 'Warehouse load · Warehouse unload',
        'return' => 'Return boxes',
    ];

    /** Part 92 (board 127): Dev › Hide old trips also hides them here (off until chosen). */
    public const OFFICE_GROUPS = [
        'trips' => 'Trips lists (Admin, Warehouse, Partner hub)',
        'wh_trips' => 'Warehouse transfer trips list',
        'sea' => 'Sea shipments · New shipment',
        'assign' => 'Trip pickers · Active trips',
        'driver' => 'Driver app',
    ];

    /** Every place, for Dev › Hide old trips. */
    public static function allGroups(): array
    {
        return array_map(fn ($l) => 'Scan stations: '.$l, self::GROUPS) + self::OFFICE_GROUPS;
    }

    public static function from(): ?Carbon
    {
        $v = (string) AppSetting::get(self::KEY, '');

        return $v === '' ? null : rescue(fn () => Carbon::parse($v)->startOfDay(), null, false);
    }

    /** @return list<string> */
    public static function groups(): array
    {
        $v = json_decode((string) AppSetting::get(self::GROUPS_KEY, ''), true);

        // never saved: the scan stations only (as before Part 92)
        return is_array($v) ? array_values(array_intersect(array_keys(static::allGroups()), $v)) : array_keys(self::GROUPS);
    }

    /**
     * Save the date and the places. $only: the places this page shows (the others keep their setting);
     * the Scan app page passes the scan groups, Dev › Hide old trips passes them all.
     */
    public static function save(?string $date, array $groups, ?array $only = null): void
    {
        $only ??= array_keys(self::GROUPS);
        $keep = array_diff(static::groups(), $only);
        AppSetting::put(self::KEY, $date ? Carbon::parse($date)->toDateString() : '');
        AppSetting::put(self::GROUPS_KEY, json_encode(array_values(array_intersect(array_keys(static::allGroups()), array_merge($keep, array_intersect($only, $groups))))));
    }

    public static function on(string $group): bool
    {
        return static::from() !== null && in_array($group, static::groups(), true);
    }

    /** Old trips that still have boxes not delivered (so they are not forgotten): [n, trip numbers]. */
    public static function stillOpen(?string $date = null): array
    {
        $from = $date ? rescue(fn () => Carbon::parse($date)->startOfDay(), null, false) : static::from();
        if (! $from) {
            return ['n' => 0, 'trips' => []];
        }
        $q = Deliverylog::query()->where('created_at', '<', $from)
            ->whereHas('tripinvoices', fn ($t) => $t->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')));

        return ['n' => (clone $q)->count(), 'trips' => (clone $q)->latest('id')->limit(30)->pluck('trip_number')->all()];
    }

    /** Only trips made on or after the date, for this kind of scan. */
    public static function limit(Builder $q, string $group): Builder
    {
        $from = static::from();
        if ($from && in_array($group, static::groups(), true)) {
            $q->where($q->qualifyColumn('created_at'), '>=', $from);
        }

        return $q;
    }

    /** How many trips the date hides: [total, place => n]. */
    public static function hidden(?string $date = null): array
    {
        $from = $date ? rescue(fn () => Carbon::parse($date)->startOfDay(), null, false) : static::from();
        if (! $from) {
            return ['total' => 0, 'places' => []];
        }
        $places = [];
        $hubs = Logistichub::query()->pluck('hub_name', 'id');
        foreach (Deliverylog::query()->where('created_at', '<', $from)->selectRaw('logistichub_id, count(*) as n')->groupBy('logistichub_id')->get() as $r) {
            $p = $hubs[$r->logistichub_id] ?? 'No hub';
            $places[$p] = ($places[$p] ?? 0) + (int) $r->n;
        }
        if (Schema::hasTable('whdeliverylogs')) {
            $whs = Warehouse::query()->pluck('name', 'id');
            foreach (Whdeliverylog::query()->where('created_at', '<', $from)->selectRaw('user_whid, count(*) as n')->groupBy('user_whid')->get() as $r) {
                $p = $whs[$r->user_whid] ?? 'No warehouse';
                $places[$p] = ($places[$p] ?? 0) + (int) $r->n;
            }
        }
        arsort($places);

        return ['total' => array_sum($places), 'places' => $places];
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/dev/maintenance.blade.php
mkdir -p 'resources/views/filament/dev'
cat > 'resources/views/filament/dev/maintenance.blade.php' <<'DISPATCH_FILE_END_8'
<x-filament-panels::page>
<div class="flex flex-col gap-5 text-[#0e2433] dark:text-white">
    <div class="grid gap-3 md:grid-cols-3">
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Clear cache</b><small class="text-[12.5px] text-slate-500">Kapag hindi lumalabas ang bagong page o menu pagkatapos ng update.</small><button type="button" wire:click="clearCache" class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white">I-clear</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Retry failed jobs</b><small class="text-[12.5px] text-slate-500">{{ $failed }} job ang bumagsak.</small><button type="button" wire:click="retryFailed" @disabled(! $failed) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Retry</button></span>
        <span class="flex flex-col gap-2 rounded-xl bg-white p-4 ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>Demo data</b><small class="text-[12.5px] text-slate-500">Sa Mac lang (local) at sa walang lamang database. Patay sa server.</small><button type="button" wire:click="demo" wire:confirm="Ilagay ang demo data?" @disabled(! $canDemo) class="self-start rounded-lg bg-[#0e2433] px-3 py-1.5 text-[12.5px] font-bold text-white disabled:opacity-40">Ilagay</button></span>
    </div>
    {{-- Part 83 (board 119): Fix columns from manifest (developer only) --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Fix columns from manifest</b><small class="rounded-full bg-slate-100 px-2 py-0.5 font-bold text-slate-500 dark:bg-white/10">Developer only</small></div>
        <small class="text-slate-500">For a container imported with the wrong columns. Nothing is deleted or added, no status is sent.</small>

        <b class="text-[14px]">1 · Container</b>
        @if ($fixPicked)
            <div class="ds-cot__grp"><span><b>{{ $fixPicked->container_no }}</b> · {{ $fixPicked->invoices_count }} boxes</span><button type="button" wire:click="$set('fixContainer', null)" class="font-bold text-[#2f6fb0]">Change</button></div>
        @else
            <input type="search" wire:model.live.debounce.500ms="fixSearch" placeholder="Container number" class="rounded-lg border-0 px-3 py-2 ring-1 ring-slate-300 dark:bg-white/5 dark:ring-white/20">
            <div class="flex flex-col gap-1">
                @foreach ($fixContainers as $c)
                    <button type="button" wire:click="pickFixContainer({{ $c->id }})" class="ds-cot__grp text-left"><span><b>{{ $c->container_no }}</b> · {{ $c->consolidator?->company_name ?? '—' }} · {{ $c->invoices_count }} boxes</span><small>{{ $c->created_at?->format('M j') }}</small></button>
                @endforeach
            </div>
        @endif

        @if ($fixPicked)
            <b class="text-[14px]">2 · The manifest of {{ $fixPicked->container_no }} (Excel .xlsx or CSV)</b>
            <input type="file" wire:model="fixFile" accept=".xlsx,.csv,.txt">
            <div wire:loading wire:target="fixFile"><small>Reading the file…</small></div>
            @if ($fixPath && $fixHeaders)
                <small class="text-slate-500">📄 {{ $fixName }} · {{ count($fixHeaders) }} columns</small>
                <div class="grid grid-cols-[11rem_1fr] items-center gap-2 text-[14px]">
                    <b>Match by invoice</b>
                    <select wire:model="fixInvoiceCol" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">Column…</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                    <span>+ Receiver <small class="text-slate-500">(two boxes, same number)</small></span>
                    <select wire:model="fixReceiverCol" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">None</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                    <b class="col-span-2 mt-1">Fix these columns</b>
                    @foreach (\App\Support\Manifest\FixColumns::FIELDS as $f => $label)
                        <label class="flex items-center gap-2"><input type="checkbox" wire:model.live="fixOn.{{ $f }}" class="rounded"> {{ $label }}</label>
                        @if ($fixOn[$f] ?? false)
                            <select wire:model="fixMap.{{ $f }}" class="rounded-lg border-0 py-1.5 ring-1 ring-slate-300 dark:bg-white/5"><option value="">Column…</option>@foreach ($fixHeaders as $i => $h)<option value="{{ $i }}">{{ $h !== '' ? $h : 'Column '.($i + 1) }}</option>@endforeach</select>
                        @else
                            <span class="text-slate-400">—</span>
                        @endif
                    @endforeach
                </div>
                <small class="text-slate-500">Columns not ticked are not touched.</small>
                <button type="button" wire:click="previewFix" class="ds-cot__btn is-dark">Preview</button>
            @endif
        @endif

        @if ($fixPlan)
            <b class="text-[14px]">3 · Preview: nothing changed yet</b>
            <div class="flex flex-wrap gap-2 text-[13px] font-bold">
                <span class="rounded-full bg-amber-100 px-2.5 py-1 text-amber-800">{{ $fixPlan['change'] }} will change</span>
                <span class="rounded-full bg-emerald-100 px-2.5 py-1 text-emerald-800">{{ $fixPlan['same'] }} same</span>
                <span class="rounded-full bg-slate-100 px-2.5 py-1 text-slate-600">{{ $fixPlan['missing'] }} not in the file</span>
                <span class="rounded-full bg-slate-100 px-2.5 py-1 text-slate-600">{{ $fixPlan['extra'] }} in the file, not in this container</span>
            </div>
            <label class="flex items-center gap-2 text-[13px]"><input type="checkbox" wire:model.live="fixOnlyChanges" class="rounded"> Show only the ones that change</label>
            <div class="overflow-x-auto">
                <table class="w-full text-[13px]">
                    <tr class="text-left text-slate-500"><th class="p-1.5">Invoice</th><th class="p-1.5">Receiver</th><th class="p-1.5">Changes</th><th class="p-1.5"></th></tr>
                    @foreach (collect($fixPlan['rows'])->when($fixOnlyChanges, fn ($r) => $r->where('state', 'change'))->take(60) as $r)
                        <tr class="border-t border-slate-100 dark:border-white/10">
                            <td class="p-1.5 font-bold">{{ $r['invoice'] }}</td>
                            <td class="p-1.5">{{ $r['receiver'] }}</td>
                            <td class="p-1.5">
                                @forelse ($r['diff'] as $f => [$old, $new])
                                    <div>{{ \App\Support\Manifest\FixColumns::FIELDS[$f] }}: <span class="text-red-600 line-through">{{ $old !== '' ? $old : '—' }}</span> → <b>{{ $new }}</b></div>
                                @empty
                                    <span class="text-slate-400">{{ $r['state'] === 'missing' ? 'Not in the file · stays as it is' : '—' }}</span>
                                @endforelse
                            </td>
                            <td class="p-1.5"><span @class(['rounded-full px-2 py-0.5 text-[12px] font-bold', 'bg-amber-100 text-amber-800' => $r['state'] === 'change', 'bg-emerald-100 text-emerald-800' => $r['state'] === 'same', 'bg-slate-100 text-slate-600' => $r['state'] === 'missing'])>{{ ['change' => 'will change', 'same' => 'same', 'missing' => 'not in file'][$r['state']] }}</span></td>
                        </tr>
                    @endforeach
                </table>
            </div>
            <small class="text-slate-500">Showing up to 60 of {{ count($fixPlan['rows']) }}.</small>
            <div class="flex gap-2">
                <button type="button" wire:click="applyFix" wire:confirm="Fix {{ $fixPlan['change'] }} boxes now?" @disabled($fixPlan['change'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $fixPlan['change'] }} boxes</button>
                <button type="button" wire:click="$set('fixPlan', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Back</button>
            </div>
        @endif

        @if ($fixDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $fixDone['n'] }} boxes fixed</b><br><small>{{ $fixDone['fields'] }} from {{ $fixDone['file'] }} · by {{ $fixDone['by'] }} · {{ $fixDone['at'] }}</small></div>
            <small>Box history of each box: “Fixed from manifest” (old → new). You can run it again: boxes already right show as same.</small>
        @endif
    </div>

    {{-- Part 92 (board 127): Hide old trips: nothing deleted, blank = show all --}}
    <div class="ds-cot">
        <b class="text-[18px]">Hide old trips</b>
        <small class="text-slate-500">Trips made before this day are hidden from the places checked below. Nothing is deleted: Box history, Find box and the trip itself (by its link) still have them. Blank = show all.</small>
        <div class="flex flex-wrap items-center gap-3">
            <label class="font-bold">Hide trips made before</label>
            <input type="date" wire:model.live="oldFrom" class="rounded-lg border-slate-300">
            @if ($oldFrom)<button type="button" wire:click="$set('oldFrom', null)" class="text-slate-500">✕ clear</button>@endif
        </div>
        <div class="grid gap-1 sm:grid-cols-2">
            @foreach ($oldGroups as $k => $label)
                <label class="flex items-center gap-2 text-[14px]"><input type="checkbox" wire:model="oldWhere.{{ $k }}"> {{ $label }}</label>
            @endforeach
        </div>
        @if ($oldHidden)
            <div class="rounded-xl bg-[#fff4c6] p-3 text-[13.5px] leading-relaxed text-[#7a5a00]">
                <b>Hidden: {{ $oldHidden['total'] }} trips</b> made before {{ \Illuminate\Support\Carbon::parse($oldFrom)->format('M j, Y') }}
                ({{ collect($oldHidden['places'])->take(6)->map(fn ($n, $p) => $p.' '.$n)->join(' · ') }}).
                @if (($oldOpen['n'] ?? 0) > 0)
                    <br><b>{{ $oldOpen['n'] }} of them still have boxes not delivered:</b> {{ implode(', ', $oldOpen['trips']) }}{{ $oldOpen['n'] > count($oldOpen['trips']) ? ', …' : '' }}
                @endif
            </div>
        @endif
        <button type="button" wire:click="saveOldTrips" class="ds-cot__btn is-dark">Save</button>
    </div>

    {{-- Part 81 (board 118 A3): Clean old trips: one button, no terminal --}}
    <div class="ds-cot">
        <div class="flex items-center justify-between gap-3"><b class="text-[18px]">Clean old trips</b><small class="text-slate-500">Last checked: {{ $staleChecked ?? 'never' }}</small></div>
        @if ($staleDone)
            <div class="ds-cot__ok"><b class="text-[15px]">✓ {{ $staleDone['total'] }} fixed</b><br><small>Backup: {{ $staleDone['file'] }} · by {{ $staleDone['by'] }} · {{ $staleDone['at'] }}</small></div>
            @if ($staleDone['office'] > 0)<small class="text-slate-500">{{ $staleDone['office'] }} left for the office: Inventory › Why on floor.</small>@endif
            <button type="button" wire:click="checkStale" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">🔍 Check again</button>
        @elseif ($stale)
            <b class="text-[16px]">Found {{ $stale['fix'] }} to fix · {{ $stale['office'] }} for the office</b>
            @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label, $office])
                @isset($stale['groups'][$k])
                    <div class="ds-cot__grp"><span><b class="font-mono">{{ $code }}</b> · {{ $label }}</span><b @class(['is-office' => $office])>{{ $stale['groups'][$k]['n'] }}</b></div>
                @endisset
            @endforeach
            <small class="text-slate-500">@foreach ($stale['places'] as $p => $n){{ $p }} {{ $n }}@if (! $loop->last) · @endif @endforeach</small>
            <details><summary class="cursor-pointer font-bold text-[#2f6fb0]">See the list</summary>
                @foreach (\App\Support\Trips\StaleTrips::GROUPS as $k => [$code, $label])
                    @if (! empty($stale['groups'][$k]['items']))
                        <b class="mt-2 block">{{ $code }} · {{ $label }}</b>
                        @foreach ($stale['groups'][$k]['items'] as $line)<div class="font-mono">{{ $line }}</div>@endforeach
                        @if ($stale['groups'][$k]['n'] > count($stale['groups'][$k]['items']))<div>…and {{ $stale['groups'][$k]['n'] - count($stale['groups'][$k]['items']) }} more</div>@endif
                    @endif
                @endforeach
            </details>
            <div class="flex gap-2">
                <button type="button" wire:click="fixStale" wire:confirm="Fix {{ $stale['fix'] }} now? A backup is saved first. D and G are not touched." @disabled($stale['fix'] === 0) class="ds-cot__btn is-dark disabled:opacity-40">✓ Fix {{ $stale['fix'] }} now</button>
                <button type="button" wire:click="$set('stale', null)" class="ds-cot__btn" style="background:transparent;box-shadow:inset 0 0 0 1px rgb(127 140 150 / .4)">Cancel</button>
            </div>
            <small class="text-slate-500">A backup is saved before anything changes.</small>
        @else
            <small class="text-slate-500">Checks every warehouse. Nothing changes until you press Fix.</small>
            <button type="button" wire:click="checkStale" class="ds-cot__btn">🔍 Check old trips</button>
        @endif
    </div>

    <div class="flex flex-col gap-2">
        <b class="text-[15px]">Developer accounts (dito lang makikita, wala sa Admin › Users)</b>
        @foreach ($devs as $d)
            <div class="flex flex-wrap items-center gap-3 rounded-xl bg-white px-4 py-3 text-[13.5px] ring-1 ring-slate-200 dark:bg-white/5 dark:ring-white/10"><b>{{ $d->email }}</b><span class="text-slate-500">{{ $d->first_name }} · {{ $d->is_active ? 'active' : 'naka-off' }}</span></div>
        @endforeach
        <div class="rounded-xl bg-[#0b1620] px-4 py-3 font-mono text-[12.5px] text-slate-200">php artisan dev:grant email@… [--new | --revoke] · php artisan dev:reset-password email@…</div>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- tests/Feature/HideOldTripsPart92Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/HideOldTripsPart92Test.php' <<'DISPATCH_FILE_END_9'
<?php

use App\Filament\Resources\Deliverylogs\Pages\ListDeliverylogs;
use App\Models\Deliverylog;
use App\Models\User;
use App\Support\Shipping\Shipments;
use App\Support\TripFlow;
use App\Support\Trips\ScanTrips;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    $this->new = Deliverylog::firstOrFail();
    $this->old = $this->new->replicate()->fill(['trip_number' => 'OLD0001']);
    $this->old->save();
    $this->old->forceFill(['created_at' => now()->subDays(30)])->saveQuietly();
    $this->cut = now()->subDays(10)->toDateString();
});

it('keeps the scan stations only when nothing was chosen (as before)', function () {
    ScanTrips::save($this->cut, array_keys(ScanTrips::GROUPS)); // the Scan app page
    expect(ScanTrips::on('delivery'))->toBeTrue()->and(ScanTrips::on('trips'))->toBeFalse();
});

it('saves all the places from Dev, and the Scan app page keeps the office ones', function () {
    $all = array_keys(ScanTrips::allGroups());
    ScanTrips::save($this->cut, ['delivery', 'trips', 'wh_trips', 'sea'], $all);
    expect(ScanTrips::groups())->toEqualCanonicalizing(['delivery', 'trips', 'wh_trips', 'sea']);

    ScanTrips::save($this->cut, ['delivery', 'return']); // Scan app page: scan groups only
    expect(ScanTrips::groups())->toEqualCanonicalizing(['delivery', 'return', 'trips', 'wh_trips', 'sea']);

    ScanTrips::save(null, [], $all);
    expect(ScanTrips::on('trips'))->toBeFalse(); // blank = show all
});

it('hides old trips in the Trips list, with Show them anyway', function () {
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->actingAs(User::where('email', 'admin@example.com')->firstOrFail());
    $this->old->forceFill(['logistichub_id' => $this->new->logistichub_id])->saveQuietly();

    Livewire::test(ListDeliverylogs::class)->set('activeTab', null)->assertCanSeeTableRecords([$this->old]);

    ScanTrips::save($this->cut, ['trips'], array_keys(ScanTrips::allGroups()));
    Livewire::test(ListDeliverylogs::class)->set('activeTab', null)
        ->assertCanNotSeeTableRecords([$this->old])->assertSee('Show them anyway')
        ->set('showOld', true)->assertCanSeeTableRecords([$this->old]);
});

it('hides old trips from Sea shipments and the Driver app when chosen', function () {
    ScanTrips::save($this->cut, ['sea', 'driver'], array_keys(ScanTrips::allGroups()));
    expect(Shipments::tripsFor(null, true)->pluck('id'))->not->toContain($this->old->id);

    $driver = User::where('email', 'driver@example.com')->firstOrFail();
    Deliverylog::query()->update(['is_active' => false]);
    $this->old->forceFill(['is_active' => true])->saveQuietly();
    expect(TripFlow::tripFor($driver)?->id)->not->toBe($this->old->id);

    expect(ScanTrips::stillOpen($this->cut)['n'])->toBeInt();
});
DISPATCH_FILE_END_9

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="HideOldTripsPart92|StaleTripsPart81" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
