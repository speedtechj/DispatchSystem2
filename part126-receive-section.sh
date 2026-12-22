#!/usr/bin/env bash
#
# Dispatch System — Part 126: Receive transfer section + lane
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part126-receive-section.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Filament/Shared/WarehouseTripScanPage.php
mkdir -p 'app/Filament/Shared'
cat > 'app/Filament/Shared/WarehouseTripScanPage.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Shared;

use App\Filament\Concerns\ScansInvoices;
use App\Models\Invoice;
use App\Models\Whtripinvoice;
use Filament\Forms\Components\Select;
use Filament\Pages\Page;
use Filament\Schemas\Schema;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

/**
 * Scan station for warehouse-to-warehouse trips.
 * Whloaded loads boxes at the origin, Whunloaded receives them at the destination.
 */
abstract class WarehouseTripScanPage extends Page
{
    use ScansInvoices;

    protected string $view = 'filament.pages.scanload';

    /** Part 126 (boards 156, 156b): after a transfer box is received, its section here and its lane (shown in the Scan app). */
    public ?array $route = null;

    /** true = receiving at the destination warehouse, false = loading at the origin. */
    protected static bool $unloading = false;

    abstract protected function tripOptionsQuery(): Builder;

    use \App\Filament\Concerns\BypassesTripRules;

    /** "Load it anyway" after "Not for this warehouse". */
    public bool $forceLoad = false;

    public ?array $wrongHub = null;

    public ?array $early = null;

    protected function tripKind(): string
    {
        return 'transfer';
    }

    public function mount(): void
    {
        $this->form->fill();
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->statePath('data')
            ->components([
                Select::make('deliverylog_id')
                    ->label('Trip')
                    ->placeholder(static::$unloading ? 'Choose the arriving trip' : 'Choose the trip you are loading')
                    ->searchable()
                    ->live()
                    ->required()
                    ->afterStateUpdated(fn () => $this->reset('lastInvoiceId', 'lastStatus', 'lastMessage'))
                    ->options(fn () => $this->tripOptionsQuery()->latest('id')->pluck('trip_number', 'id')),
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

    protected function doneColumn(): string
    {
        return static::$unloading ? 'is_unloaded' : 'is_loaded';
    }

    /** Part 81: the trip being scanned, even once it drops off the list (its last box was just done). */
    protected function scanTripQuery(): Builder
    {
        return $this->tripOptionsQuery();
    }

    protected function handleScan(string $code): void
    {
        $this->route = null;
        $trip = $this->scanTripQuery()->find($this->data['deliverylog_id'] ?? null);

        if (! $trip) {
            $this->scanResult('danger', 'That trip is not available any more.');

            return;
        }

        // two boxes with this number: the one on this trip and not done yet first (board 57)
        $matches = $this->invoicesMatching($code);
        $rows = $matches->isEmpty() ? collect() : Whtripinvoice::with('whdeliverylog:id,trip_number')->whereIn('invoice_id', $matches->pluck('id'))->latest('id')->get();
        // board 58: two boxes with this number on this trip still to do → Which one?
        $here = $rows->filter(fn ($r) => (int) $r->whdeliverylog_id === (int) $trip->id)->sortBy('id')->values();
        $row = $here->isNotEmpty()
            ? $this->whichRow($code, $here, fn ($r) => $matches->firstWhere('id', $r->invoice_id), fn ($r) => (bool) $r->{$this->doneColumn()})
            : $rows->first();
        if ($row === false) {
            return;
        }
        $invoice = $row ? $matches->firstWhere('id', $row->invoice_id) : $matches->first();

        if (! $row) {
            $this->scanResult('danger', "{$code} is not on any warehouse trip.", $invoice);

            return;
        }

        if ((int) $row->whdeliverylog_id !== (int) $trip->id) {
            $this->scanResult('danger', "{$code} belongs to trip {$row->whdeliverylog?->trip_number}, not {$trip->trip_number}.", $invoice);

            return;
        }

        // Two warehouses: only boxes that the destination warehouse delivers go on its transfer.
        $this->wrongHub = null;
        $this->bypass = null;
        if (! static::$unloading && ! $this->forceLoad && ! \App\Support\Trips\TripRules::isApproved('wrong_hub', $trip->id, $invoice->id)
            && ($home = \App\Support\Warehouses\Coverage::home($invoice)) && (int) $home !== (int) $trip->warehouse_id) {
            $dest = \App\Support\Warehouses\Coverage::name((int) $trip->warehouse_id);
            $place = \Illuminate\Support\Str::title(trim($invoice->receiver_city.', '.$invoice->receiver_province, ', '));
            $this->wrongHub = ['kind' => 'wh', 'code' => $code, 'for' => $place, 'section' => $invoice->whSection?->code ?? '—', 'color' => $invoice->whSection?->color,
                'trip' => $dest, 'home' => \App\Support\Warehouses\Coverage::name($home)];
            $this->scanResult('warning', "Not for {$dest}: {$code} is for {$place}, delivered from ".$this->wrongHub['home'].'.', $invoice);

            return;
        }
        $this->forceLoad = false;

        if (static::$unloading && ! $row->is_loaded) {
            $this->scanResult('warning', "{$code} was never scanned onto the truck. Check with the loading warehouse.", $invoice);

            return;
        }

        if ($row->{$this->doneColumn()}) {
            $who = ! static::$unloading && $row->loaded_by && $row->loaded_by !== Auth::id() ? \App\Models\User::find($row->loaded_by)?->first_name : null;
            $this->scanResult('warning', $here->count() > 1 ? "Already done: all {$here->count()} boxes with number {$code}. Leave this one." : "{$code} was already ".(static::$unloading ? 'received' : 'loaded').($who ? " by {$who}" : '').'. Not counted again.', $invoice);

            return;
        }

        DB::transaction(function () use ($row, $invoice, $trip): void {
            $row->update([$this->doneColumn() => true] + (static::$unloading
                ? (\App\Support\Transfers\Transfers::ready() ? ['received_at' => now(), 'received_by' => Auth::id()] : []) // Part 97
                : ['loaded_by' => Auth::id(), 'loaded_at' => now()]));

            // The box now physically sits in the destination warehouse.
            if (static::$unloading) {
                $invoice->update(['warehouse_id' => $trip->warehouse_id]);
            }
        });
        if (static::$unloading) {
            $this->route = $this->receivedRoute($trip, $invoice); // Part 126: only shown; the scan above is not changed
        }

        $this->scanResult('success', "{$code} ".(static::$unloading ? 'received' : 'loaded')
            .$this->whichSuffix($here->filter(fn ($r) => $r->{$this->doneColumn()} || $r->is($row))->count(), $here->count(), $invoice).'.', $invoice);
    }

    /**
     * Part 126 (boards 156, 156b): the section of this warehouse for the received box (by its city / province, like
     * Unload container), saved on the box, and COMBO (2+ boxes of the customer on this transfer) or SINGLE.
     */
    protected function receivedRoute(\App\Models\Whdeliverylog $trip, Invoice $invoice): ?array
    {
        try {
            $whId = (int) $trip->warehouse_id;
            $hasSections = \App\Support\Boxes\Sections::of($whId)->isNotEmpty();
            $section = $hasSections ? \App\Support\Boxes\Sections::forInvoice($invoice, $whId) : null;
            $invoice->forceFill(['wh_section_id' => $section?->id, 'sectioned_at' => $section ? now() : null]
                + (\Illuminate\Support\Facades\Schema::hasColumn('invoices', 'wh_spot_id') ? ['wh_spot_id' => null] : []))->save();
            if (! $section) {
                return ['kind' => 'check', 'code' => 'RCV', 'name' => 'Receiving area', 'color' => '#6b7280',
                    'why' => $hasSections ? 'No section here has this place. The office sees it.' : 'No sections set up at this warehouse yet.'];
            }
            $set = $this->setOnTrip($trip, $invoice);

            return \App\Support\Boxes\Sections::tile($section)
                + ['why' => $section->kind === 'check' ? \App\Support\Boxes\Sections::whyCheck($invoice) : $set['why']]
                + \App\Support\Boxes\Lanes::forRoute($section, ['here' => $set['here']]);
        } catch (\Throwable $e) {
            report($e);

            return null; // never stops the receive
        }
    }

    /** Boxes of this customer on this transfer: how many, how many received, words for the screen. */
    protected function setOnTrip(\App\Models\Whdeliverylog $trip, Invoice $invoice): array
    {
        if (! $invoice->set_key) {
            return ['here' => 1, 'why' => '1 box on this truck'];
        }
        $rows = Whtripinvoice::query()->where('whdeliverylog_id', $trip->id)
            ->whereIn('invoice_id', Invoice::query()->where('set_key', $invoice->set_key)->select('id'))->get(['id', 'is_unloaded']);
        $n = max(1, $rows->count());
        $got = $rows->where('is_unloaded', true)->count();

        return ['here' => $n, 'why' => $n >= 2 ? 'Box '.max(1, $got).' of '.$n.($n - $got > 0 ? ' · '.($n - $got).' more on this truck' : ' · all here') : '1 box on this truck'];
    }

    /** @return array{loaded: int, total: int} */
    public function progress(): array
    {
        $tripId = $this->data['deliverylog_id'] ?? null;

        if (! $tripId) {
            return ['loaded' => 0, 'total' => 0];
        }

        $query = Whtripinvoice::where('whdeliverylog_id', $tripId);

        return [
            'loaded' => (clone $query)->where($this->doneColumn(), true)->count(),
            'total' => $query->count(),
        ];
    }

    public function progressLabel(): string
    {
        return static::$unloading ? 'Boxes received from this trip' : 'Boxes loaded on this trip';
    }

    public function stationHeading(): string
    {
        return static::$unloading ? 'Receive boxes from the truck' : 'Scan boxes onto the truck';
    }

    public function stationDescription(): string
    {
        return static::$unloading
            ? 'Pick the arriving trip, then scan every box as it comes off.'
            : 'Pick the trip, then scan every box as it is loaded.';
    }

    public function stationIcon(): string
    {
        return static::$unloading ? 'heroicon-o-arrow-down-tray' : 'heroicon-o-arrow-up-tray';
    }

    public function household(): array
    {
        $tripId = (int) ($this->data['deliverylog_id'] ?? 0);

        return $this->householdRows($this->lastInvoice(), function (Invoice $box) use ($tripId): array {
            $row = Whtripinvoice::with('whdeliverylog:id,trip_number')->where('invoice_id', $box->id)->latest('id')->first();

            return [
                'trip' => $row?->whdeliverylog?->trip_number,
                'done' => (bool) ($row?->{$this->doneColumn()} && (int) $row->whdeliverylog_id === $tripId),
            ];
        });
    }

    public function photoStep(): ?string
    {
        return static::$unloading ? 'wh_unload' : 'wh_load';
    }

    public function photoContext(): array
    {
        return [
            'whdeliverylog_id' => $this->data['deliverylog_id'] ?? null,
            'warehouse_id' => Auth::user()?->warehouse_id,
            'logistichub_id' => Auth::user()?->logistichub_id,
        ];
    }

    public function appChoices(): Collection
    {
        return $this->tripOptionsQuery()->latest('id')->limit(60)->get()
            ->map(fn ($t) => ['id' => $t->id, 'name' => 'WH trip '.$t->trip_number, 'active' => (bool) ($t->is_active ?? true), 'sub' => $t->departure_date ? 'Leaves '.$t->departure_date : null]);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers/WhtripinvoicesRelationManager.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers/WhtripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers;

use App\Filament\Actions\BulkPrintReceipts;
use App\Filament\Exports\WhtripinvoiceExporter;
use App\Filament\Warehouse\Pages\Routeinvoice;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Models\Whdeliverylog;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Actions\DissociateAction;
use Filament\Actions\EditAction;
use Filament\Actions\ExportAction;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Resources\RelationManagers\RelationManager;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;

class WhtripinvoicesRelationManager extends RelationManager
{
    protected static string $relationship = 'whtripinvoices';

    // Part 97 (board 132d): was “Whtripinvoices”
    protected static ?string $title = 'Boxes on this trip';

    /** All · Not loaded · Loaded · Received · Missing (loaded, not received). */
    public function getTabs(): array
    {
        $base = fn () => \App\Models\Whtripinvoice::where('whdeliverylog_id', $this->ownerRecord->id);
        $not = fn ($q) => $q->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded'));
        $tabs = [
            'all' => ['All', fn ($q) => $q],
            'not_loaded' => ['Not loaded', fn ($q) => $q->where(fn ($w) => $w->where('is_loaded', false)->orWhereNull('is_loaded'))],
            'loaded' => ['Loaded', fn ($q) => $q->where('is_loaded', true)],
            'received' => ['Received', fn ($q) => $q->where('is_unloaded', true)],
            'missing' => ['Missing', fn ($q) => $not($q->where('is_loaded', true))],
        ];

        return collect($tabs)->mapWithKeys(fn ($t, $k) => [$k => \Filament\Schemas\Components\Tabs\Tab::make($t[0])
            ->badge(fn () => $t[1]($base())->count())->badgeColor($k === 'missing' ? 'danger' : 'gray')
            ->modifyQueryUsing(fn (Builder $query) => $t[1]($query))])->all(); // Part 97b: Filament passes it by the name $query
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('id')
                    ->required()
                    ->maxLength(255),
            ]);
    }

    public function table(Table $table): Table
    {
        return $table
            ->defaultGroup('invoice.receiver_city') // Part 97: by place, as the other warehouse receives them
            ->groups([
                Group::make('invoice.receiver_city')
                    ->label('Place')
                    ->getDescriptionFromRecordUsing(function ($record) {
                        $n = $this->placeCounts()[\Illuminate\Support\Str::title(\Illuminate\Support\Str::lower(trim((string) $record->invoice?->receiver_city))) ?: '—'] ?? null;

                        return $n ? $n['done'].'/'.$n['total'].' received' : null;
                    }),
                Group::make('invoice.receiver_name')
                    ->label('Receiver Name'),
                Group::make('invoice.boxtype')
                    ->label('Box Type'),
                Group::make('invoice.routearea.description')
                    ->label('Route Area'),
                Group::make('invoice.container.batch_no')
                    ->label('Batch No'),
                Group::make('invoice.receiver_barangay')
                    ->label('Barangay'),
                Group::make('invoice.receiver_province')
                    ->label('Province'),
            ])
            ->recordTitleAttribute('id')
            ->columns([
                // Part 97 (board 132d): Invoice · Box type · Receiver · Place · Loaded · Received; the rest under the columns menu
                TextColumn::make('invoice.invoice')
                    ->searchable(isIndividual: true, isGlobal: false)
                    ->sortable()
                    ->weight('bold')
                    ->label('Invoice'),
                TextColumn::make('invoice.boxtype')
                    ->label('Box type'),
                TextColumn::make('invoice.receiver_name')
                    ->label('Receiver')
                    ->searchable(isIndividual: true, isGlobal: false),
                TextColumn::make('invoice.receiver_city')
                    ->label('Place'),
                TextColumn::make('loaded_state')
                    ->label('Loaded')
                    ->state(fn ($record) => $record->is_loaded
                        ? ($record->loaded_at ? \Illuminate\Support\Carbon::parse($record->loaded_at)->format('M j g:i A') : 'Loaded').(($n = \App\Support\Transfers\Transfers::name($record->loaded_by)) ? ' · '.$n : '')
                        : 'Not loaded')
                    ->color(fn ($record) => $record->is_loaded ? 'gray' : 'warning'),
                TextColumn::make('received_state')
                    ->label('Received')
                    ->badge()
                    ->state(fn ($record) => match (true) {
                        (bool) $record->is_unloaded => '✓ '.(($at = $record->received_at ?? $record->updated_at) ? \Illuminate\Support\Carbon::parse($at)->format('M j g:i A') : 'Received'),
                        (bool) $record->is_loaded && $this->receivingStarted() => 'Missing',
                        default => 'Not yet',
                    })
                    ->color(fn (string $state) => str_starts_with($state, '✓') ? 'success' : ($state === 'Missing' ? 'danger' : 'gray')),
                // Part 126 (board 156): the section the box got when it was received here
                TextColumn::make('section_here')
                    ->label('Section here')
                    ->badge()
                    ->state(fn ($record) => $record->is_unloaded ? ($record->invoice?->whSection ? $record->invoice->whSection->code.' · '.($record->invoice->whSection->name ?: $record->invoice->whSection->goesTo()) : 'Receiving area') : '—')
                    ->color(fn (string $state) => $state === '—' ? 'gray' : ($state === 'Receiving area' ? 'warning' : 'info'))
                    ->toggleable(),
                TextColumn::make('company')
                    ->label('Company')
                    ->toggleable(isToggledHiddenByDefault: true)
                    ->getStateUsing(function ($record) {
                        return Consolidator::nameForCode($record->invoice->location_code);
                    }),
                TextColumn::make('invoice.sender_name')
                    ->label('Sender')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invoice.receiver_address')
                    ->label('Address')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invoice.receiver_barangay')
                    ->label('Barangay')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invoice.receiver_province')
                    ->label('Province')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('user.full_name')
                    ->label('Created By')
                    ->toggleable(isToggledHiddenByDefault: true),

            ])->searchDebounce('800ms') // Part 80: was searchOnBlur, where Enter did not search
            //   ->persistSearchInSession()
            //  ->persistColumnSearchesInSession()
            ->filters([
                SelectFilter::make('is_loaded')
                    ->label('Is Loaded')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ]),
                SelectFilter::make('is_unloaded')
                    ->label('Is Unloaded')
                    ->options([
                        1 => 'Yes',
                        0 => 'No',
                    ]),

                SelectFilter::make('receiver_province')
                    ->label('Province')
                    ->multiple()
                    ->searchable()
                    ->options(
                        Invoice::query()
                            ->select('receiver_province')
                            ->distinct()
                            ->orderBy('receiver_province')
                            ->pluck('receiver_province', 'receiver_province')
                    )
                    ->query(function (Builder $query, array $data) {
                        if (empty($data['values'])) {
                            return $query;
                        }

                        return $query->whereHas('invoice', function (Builder $q) use ($data) {
                            $q->whereIn('receiver_province', $data['values']);
                        });
                    }),
            ])->deferFilters(false)
            ->headerActions([
                // Part 122 (board 154): mark every box not loaded yet as loaded, by hand (Settings › Trip rules can turn it off)
                Action::make('markAllLoaded')
                    ->label(fn ($livewire) => '✓ Mark all as loaded · '.$livewire->ownerRecord->whtripinvoices()->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->count())
                    ->color('success')
                    ->visible(fn ($livewire) => \App\Support\Transfers\MarkLoaded::allowed(Auth::user()) && \App\Support\Transfers\MarkLoaded::open($livewire->ownerRecord)
                        && $livewire->ownerRecord->whtripinvoices()->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->exists())
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Mark '.$livewire->ownerRecord->whtripinvoices()->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->count().' boxes as loaded on '.$livewire->ownerRecord->trip_number.'?')
                    ->modalDescription('Only if they are on the truck already. Saved as loaded by you, now, “by hand”.')
                    ->schema([TextInput::make('reason')->label('Reason (optional)')->maxLength(200)->placeholder('Sorted with Sort to trips, already on the truck')])
                    ->modalSubmitActionLabel('Mark as loaded')
                    ->action(function (array $data, $livewire) {
                        $rows = $livewire->ownerRecord->whtripinvoices()->with('whdeliverylog')->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))->get();
                        $n = \App\Support\Transfers\MarkLoaded::mark($rows, Auth::user(), $data['reason'] ?? null);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
                    }),

                // Part 97 (board 132c): the whole trip in parts of the print limit, or the transfer list
                Action::make('printParts')
                    ->label('🖨 Print in parts')
                    ->color('warning')
                    ->url(fn ($livewire) => route('transfer.print', $livewire->ownerRecord->id))->openUrlInNewTab(), // Part 97e: own tab
                Action::make('Assign Invoice')
                    ->label('＋ Assign boxes')
                    ->url(fn ($livewire) => Routeinvoice::getUrl(['ownerRecord' => $livewire->ownerRecord->getKey()])),
                ExportAction::make()
                    ->label('Export')
                    ->exporter(WhtripinvoiceExporter::class)
                    ->color('info')
                    ->icon('heroicon-o-arrow-down-tray'),

            ])
            ->recordActions([
                // Part 97 (board 132d): one ⋮ menu per box; a box not received has what the office can do
                \Filament\Actions\ActionGroup::make([
                    // Part 122 (board 154)
                    Action::make('markLoaded')
                        ->label('Mark loaded')
                        ->icon('heroicon-o-check')
                        ->color('success')
                        ->visible(fn (Model $record) => ! $record->is_loaded && \App\Support\Transfers\MarkLoaded::allowed(Auth::user()) && \App\Support\Transfers\MarkLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading(fn (Model $record) => 'Mark '.($record->invoice?->invoice ?? 'this box').' as loaded?')
                        ->modalDescription('Only if it is on the truck already. Saved as loaded by you, now, “by hand”.')
                        ->action(function (Model $record) {
                            \App\Support\Transfers\MarkLoaded::mark([$record->loadMissing('whdeliverylog')], Auth::user());
                            Notification::make()->title('Marked as loaded')->success()->send();
                        }),
                    Action::make('Print')
                        ->label('Print receipt')
                        ->icon('heroicon-o-printer')
                        ->url(fn (Model $record) => route('invoicepdf', $record->invoice_id))
                        ->openUrlInNewTab(),
                    Action::make('history')
                        ->label('Box history')
                        ->icon('heroicon-o-clock')
                        ->url(fn (Model $record) => \App\Filament\Warehouse\Pages\BoxHistory::getUrl(['code' => $record->invoice?->invoice, 'box' => $record->invoice_id]))
                        ->openUrlInNewTab(),
                    Action::make('found')
                        ->label('Found it · received')
                        ->icon('heroicon-o-check-circle')
                        ->color('success')
                        ->visible(fn (Model $record) => $record->is_loaded && ! $record->is_unloaded)
                        ->requiresConfirmation()
                        ->action(function (Model $record) {
                            \App\Support\Transfers\Transfers::markReceived($record, Auth::user());
                            Notification::make()->title('Received')->body('Written in the box history.')->success()->send();
                        }),
                    Action::make('stillOnTruck')
                        ->label('Still on the truck')
                        ->icon('heroicon-o-truck')
                        ->visible(fn (Model $record) => $record->is_loaded && ! $record->is_unloaded)
                        ->action(function (Model $record) {
                            \App\Support\Transfers\Transfers::stillOnTruck($record, Auth::user());
                            Notification::make()->title('Noted: still on the truck')->send();
                        }),
                    Action::make('reportMissing')
                        ->label('Report missing')
                        ->icon('heroicon-o-exclamation-triangle')
                        ->color('danger')
                        ->visible(fn (Model $record) => $record->is_loaded && ! $record->is_unloaded)
                        ->requiresConfirmation()
                        ->action(function (Model $record) {
                            \App\Support\Transfers\Transfers::reportMissing($record, Auth::user());
                            Notification::make()->title('Reported missing')->body('Written in the box history.')->warning()->send();
                        }),
                ]),
            ])
            ->toolbarActions([
                BulkPrintReceipts::make(),
                BulkActionGroup::make([
                    BulkAction::make('UnLoad')
                        ->label('UnLoad')
                        ->icon(Heroicon::Truck)
                        ->color('info')
                        ->action(function ($records) {
                            $wh_owner_id = $this->getOwnerRecord()->warehouse_id;
                            foreach ($records as $record) {
                                $record->update([
                                    'is_unloaded' => true,
                                    'user_id' => Auth::user()->id,
                                ] + (\App\Support\Transfers\Transfers::ready() && ! $record->is_unloaded ? ['received_at' => now(), 'received_by' => Auth::id()] : []) + [
                                    //     'warehouse_id' => $wh_owner_id,
                                ]);
                                $invoicedata = Invoice::where('id', $record->invoice_id)->first();

                                $invoicedata->update([
                                    'warehouse_id' => $wh_owner_id,
                                ]);

                            }
                            Notification::make()
                                ->title('Invoice unloaded successfully')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    BulkAction::make('Load')
                        ->label('✓ Mark selected as loaded') // Part 122 (board 154): who and when, and the Trip rules setting
                        ->icon(Heroicon::Truck)
                        ->visible(fn () => \App\Support\Transfers\MarkLoaded::allowed(Auth::user()) && \App\Support\Transfers\MarkLoaded::open($this->getOwnerRecord()))
                        ->action(function ($records) {
                            $n = \App\Support\Transfers\MarkLoaded::mark($records->load('whdeliverylog'), Auth::user());
                            Notification::make()
                                ->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    BulkAction::make('delete')
                        ->label('Remove ')
                        ->action(function ($records) {

                            foreach ($records as $record) {
                                Invoice::find($record->invoice_id)?->update([
                                    //         'warehouse_id' => Auth::user()->warehouse_id,
                                    'wh_is_assigned' => false,
                                ]);
                                $record->delete();
                            }
                            Notification::make()
                                ->title('Invoice removed successfully')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),

                    BulkAction::make('Move')
                        ->label('Move to Another Trip')
                        ->icon(Heroicon::ArrowRight)
                        ->modalHeading('Move Invoices to Another Trip')
                        ->requiresConfirmation()
                        ->color('info')
                        ->schema([
                            Select::make('whdeliverylog_id')
                                ->label('Select Target Trip')
                                ->searchable()
                                ->options(Whdeliverylog::query()
                                    ->where('is_active', true)
                                    ->where('user_whid', Auth::user()->warehouse_id)
                                    ->pluck('trip_number', 'id'))
                                ->required(),

                        ])
                        ->action(function (Collection $records, array $data) {
                            foreach ($records as $record) {
                                $record->update([
                                    'whdeliverylog_id' => $data['whdeliverylog_id'],
                                ]);
                            }
                            Notification::make()
                                ->title('Invoices moved successfully')
                                ->success()
                                ->send();
                        }),
                ]),
            ]);
    }

    /** Part 97: some boxes of this trip were received (then a loaded box not received is "Missing"). */
    protected ?bool $started = null;

    protected function receivingStarted(): bool
    {
        return $this->started ??= $this->ownerRecord->whtripinvoices()->where('is_unloaded', true)->exists();
    }

    protected ?\Illuminate\Support\Collection $placeMemo = null;

    protected function placeCounts(): \Illuminate\Support\Collection
    {
        return $this->placeMemo ??= \App\Support\Transfers\Transfers::places($this->ownerRecord);
    }

    public static function getEloquentQuery(): Builder
    {
        return parent::getEloquentQuery()->where('wh_is_assigned', true);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/ReceiveSectionPart126Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/ReceiveSectionPart126Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Filament\Warehouse\Pages\Whunloaded;
use App\Models\Boxes\WhSection;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\Sections;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 126 (boards 156, 156b): Receive transfer says the section here and COMBO / SINGLE; the scan is not changed. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->tarlac = Warehouse::create(['name' => 'Tarlac Warehouse', 'address' => 'Tarlac', 'city' => 'Tarlac City', 'province' => 'Tarlac', 'user_id' => 1]);
    $u = User::where('email', 'warehouse@example.com')->firstOrFail();
    $u->forceFill(['warehouse_id' => $this->tarlac->id])->save();
    $this->actingAs($u);
    $rows = Whtripinvoice::orderBy('id')->take(3)->get();
    expect($rows)->toHaveCount(3);
    $this->trip = Whdeliverylog::create(['truck_id' => $rows[0]->truck_id, 'warehouse_id' => $this->tarlac->id, 'user_whid' => $rows[0]->warehouse_id,
        'departure_date' => now(), 'delivery_date' => now()->addDay(), 'user_id' => $rows[0]->user_id, 'trip_number' => 'WT-126']);
    Whtripinvoice::whereIn('id', $rows->pluck('id'))->update(['whdeliverylog_id' => $this->trip->id, 'is_loaded' => true, 'is_unloaded' => false]);
    $this->boxes = Invoice::whereIn('id', $rows->pluck('invoice_id'))->orderBy('id')->get();
    // boxes 0 and 1: one customer (combo); box 2 alone
    foreach ($this->boxes as $i => $b) {
        $b->forceFill(['receiver_province' => 'Tarlac', 'receiver_city' => 'Tarlac City', 'set_key' => $i < 2 ? 'SET-126' : 'SET-126-B'])->saveQuietly();
    }
    Invoice::where('set_key', 'SET-126')->whereNotIn('id', $this->boxes->pluck('id'))->update(['set_key' => null]);
});

it('says the section here and COMBO / SINGLE, and saves the section on the box', function () {
    $sec = WhSection::create(['warehouse_id' => $this->tarlac->id, 'code' => 'T3', 'name' => 'Tarlac City', 'kind' => 'area', 'provinces' => ['Tarlac']]);
    Sections::forget();

    $p = Livewire::test(Whunloaded::class)->set('data.deliverylog_id', $this->trip->id)
        ->call('scan', $this->boxes[0]->invoice)->assertSet('lastStatus', 'success');
    expect($p->get('route')['code'])->toBe('T3')->and($p->get('route')['lane'])->toBe('combo')
        ->and($p->get('route')['why'])->toContain('1 more on this truck')
        ->and((int) $this->boxes[0]->fresh()->wh_section_id)->toBe($sec->id);

    $p->call('scan', $this->boxes[2]->invoice)->assertSet('lastStatus', 'success');
    expect($p->get('route')['lane'])->toBe('single');
});

it('still receives when the warehouse has no sections: receiving area, no lane', function () {
    $p = Livewire::test(Whunloaded::class)->set('data.deliverylog_id', $this->trip->id)
        ->call('scan', $this->boxes[2]->invoice)->assertSet('lastStatus', 'success');
    expect($p->get('route')['code'])->toBe('RCV')->and($p->get('route'))->not->toHaveKey('lane')
        ->and((bool) Whtripinvoice::where('invoice_id', $this->boxes[2]->id)->value('is_unloaded'))->toBeTrue();
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="ReceiveSectionPart126Test|InventoryTest|BoxPhotosTest|StaleTripsPart81Test|TransfersPart97Test|MarkLoadedPart122Test" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
