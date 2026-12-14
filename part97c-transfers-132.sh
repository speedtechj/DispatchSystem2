#!/usr/bin/env bash
#
# Dispatch System — Part 97c: Warehouse transfers as board 132 + Edit invoices fix (97b)
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part97c-transfers-132.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 5 files"

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Pages;

use App\Filament\Shared\Widgets\TripBoard;
use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Filament\Actions\Action;
use Filament\Actions\CreateAction;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\ListRecords;
use Filament\Schemas\Components\EmbeddedTable;
use Filament\Schemas\Components\RenderHook;
use Filament\Schemas\Components\Tabs\Tab;
use Filament\Schemas\Components\View;
use Filament\Schemas\Schema;
use Filament\View\PanelsRenderHook;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Log;
use Livewire\Attributes\Url;

/**
 * Part 97 (boards 132, 132b panel): Warehouse transfers. The strip, tabs (All open · Loading · On the way ·
 * Receiving · Done), one clean row per trip, and a panel for one trip on the right. The old table: “Old table”.
 */
class ListWhdeliverylogs extends ListRecords
{
    protected static string $resource = WhdeliverylogResource::class;

    protected ?string $heading = 'Warehouse transfers';

    /** Part 97c (board 132): rows (the new list) or table (the old table). */
    #[Url]
    public string $show = 'rows';

    #[Url]
    public string $tab = 'open';

    #[Url(as: 'trip')]
    public ?int $open = null;

    public bool $charts = false;

    public bool $allPlaces = false;

    #[Url]
    public string $find = '';

    #[Url]
    public ?int $to = null;

    /** @var list<int> trips ticked on the Board (Print transfer lists) */
    public array $picked = [];

    protected function getHeaderActions(): array
    {
        return [
            CreateAction::make()
                ->label('＋ New transfer trip')
                ->icon(null),
        ];
    }

    /** The charts of before, under "📊 Show charts". */
    protected function getHeaderWidgets(): array
    {
        return $this->charts ? [TripBoard::make(['kind' => 'warehouse', 'resource' => WhdeliverylogResource::class])] : [];
    }

    public function getWidgetData(): array
    {
        return ['activeCard' => data_get($this->tableFilters, 'board.value')];
    }

    public function content(Schema $schema): Schema
    {
        $wh = (int) Auth::user()?->warehouse_id;

        return $schema->components([
            View::make('filament.transfers.list')->viewData(function () use ($wh) {
                $rows = $this->show === 'table' ? collect() : Transfers::listFor($wh, $this->tab, $this->find);

                return [
                    'show' => $this->show === 'table' ? 'table' : 'rows',
                    'tab' => $this->tab,
                    'charts' => $this->charts,
                    'open' => $this->open,
                    'sum' => Transfers::summary($wh),
                    'counts' => Transfers::tabCounts($wh),
                    'rows' => $rows,
                    'places' => Transfers::placesFor($rows->pluck('id')->all()),
                    'panel' => $this->panelData(),
                ];
            }),
            // the old table (tabs + table): under “Old table”; otherwise on the page but hidden (its actions keep working)
            \Filament\Schemas\Components\Group::make([
                $this->getTabsContentComponent(),
                RenderHook::make(PanelsRenderHook::RESOURCE_PAGES_LIST_RECORDS_TABLE_BEFORE),
                EmbeddedTable::make(),
                RenderHook::make(PanelsRenderHook::RESOURCE_PAGES_LIST_RECORDS_TABLE_AFTER),
            ])->extraAttributes(fn () => $this->show === 'table' ? [] : ['style' => 'display: none']),
        ]);
    }

    /** List view: tabs in place of the "Is Active" filter. */
    public function getTabs(): array
    {
        $tab = fn (string $label, string $stage) => Tab::make($label)->modifyQueryUsing(fn (Builder $query) => Transfers::scope($query, $stage)) // Part 97b: by the name $query
            ->badge(fn () => Transfers::scope(Whdeliverylog::query()->where('user_whid', Auth::user()?->warehouse_id), $stage)->count());

        return [
            'all' => Tab::make('All'),
            'open' => $tab('All open', 'open'),
            'loading' => $tab('Loading', 'loading'),
            'road' => $tab('On the way', 'road'),
            'receiving' => $tab('Receiving', 'receiving'),
            'late' => $tab('Late', 'late'),
            'done' => $tab('Done', 'done'),
        ];
    }

    /** “All” first: the table filters (Is Active…) work as before. */
    public function getDefaultActiveTab(): string|int|null
    {
        return 'all';
    }

    // ------------------------------------------------------------------ the panel

    protected function trip(?int $id): ?Whdeliverylog
    {
        $t = $id ? Transfers::find($id) : null;

        return Transfers::canSee(Auth::user(), $t) ? $t : null;
    }

    protected function panelData(): ?array
    {
        $t = $this->trip($this->open);
        if (! $t) {
            return null;
        }

        return [
            'trip' => $t, 'stage' => Transfers::stage($t), 'late' => Transfers::lateText($t), 'driver' => Transfers::driver($t),
            'times' => Transfers::times($t), 'missing' => Transfers::missing($t), 'places' => Transfers::places($t),
            'allPlaces' => $this->allPlaces, 'editUrl' => WhdeliverylogResource::getUrl('edit', ['record' => $t->id]),
        ];
    }

    public function openTrip(int $id): void
    {
        $this->open = $this->trip($id)?->id;
        $this->allPlaces = false;
    }

    public function closePanel(): void
    {
        $this->open = null;
    }

    protected function row(int $id): ?Whtripinvoice
    {
        $row = Whtripinvoice::find($id);

        return $row && $this->trip((int) $row->whdeliverylog_id) ? $row : null;
    }

    public function markReceived(int $rowId): void
    {
        if ($row = $this->row($rowId)) {
            Transfers::markReceived($row, Auth::user());
            Notification::make()->title('Received')->body('Written in the box history.')->success()->send();
        }
    }

    public function stillOnTruck(int $rowId): void
    {
        if ($row = $this->row($rowId)) {
            Transfers::stillOnTruck($row, Auth::user());
            Notification::make()->title('Noted: still on the truck')->body('Written in the box history.')->send();
        }
    }

    public function reportMissing(int $rowId): void
    {
        if ($row = $this->row($rowId)) {
            Transfers::reportMissing($row, Auth::user());
            Notification::make()->title('Reported missing')->body('Written in the box history.')->warning()->send();
        }
    }

    public function toggleLock(int $id): void
    {
        if ($t = $this->trip($id)) {
            Whdeliverylog::whereKey($t->id)->first()?->update(['is_lock' => ! $t->is_lock]);
            Notification::make()->title($t->is_lock ? 'Trip unlocked' : 'Trip locked')->success()->send();
        }
    }

    public function reopenTrip(int $id): void
    {
        if ($t = $this->trip($id)) {
            Whdeliverylog::whereKey($t->id)->first()?->update(['is_active' => true]);
            Notification::make()->title('Trip open again')->success()->send();
        }
    }

    /** 🖨 Print: box receipts in parts, or the transfer list (board 132c). */
    public function printPartsAction(): Action
    {
        return Action::make('printParts')
            ->modalHeading(fn (array $arguments) => 'Print · Trip '.$this->trip((int) ($arguments['trip'] ?? 0))?->trip_number)
            ->modalWidth('2xl')->modalSubmitAction(false)->modalCancelActionLabel('Close')
            ->modalContent(fn (array $arguments) => ($t = $this->trip((int) ($arguments['trip'] ?? 0)))
                ? view('filament.transfers.print-window', TransferPrint::windowData($t)) : null);
    }

    /** Close the trip: asks first, with why (it hides the trip from the open list). */
    public function closeTripAction(): Action
    {
        return Action::make('closeTrip')
            ->modalHeading(fn (array $arguments) => 'Close trip '.$this->trip((int) ($arguments['trip'] ?? 0))?->trip_number.'?')
            ->modalDescription(function (array $arguments) {
                $t = $this->trip((int) ($arguments['trip'] ?? 0));
                $left = $t ? (int) $t->boxes_total - (int) $t->boxes_done : 0;

                return ($left ? $left.' '.str('box')->plural($left).' not received yet. ' : '').'Closing hides the trip from the open list.';
            })
            ->schema([\Filament\Forms\Components\TextInput::make('why')->label('Why')->required()->maxLength(200)])
            ->modalSubmitActionLabel('Close the trip')->color('danger')
            ->action(function (array $data, array $arguments): void {
                if ($t = $this->trip((int) ($arguments['trip'] ?? 0))) {
                    Whdeliverylog::whereKey($t->id)->first()?->update(['is_active' => false]);
                    Log::info('Transfer trip closed', ['trip' => $t->trip_number, 'by' => Auth::id(), 'why' => $data['why']]);
                    Notification::make()->title('Trip '.$t->trip_number.' closed')->success()->send();
                }
            });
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

                // Part 97 (board 132c): the whole trip in parts of the print limit, or the transfer list
                Action::make('printParts')
                    ->label('🖨 Print in parts')
                    ->color('warning')
                    ->modalHeading(fn ($livewire) => 'Print · Trip '.$livewire->ownerRecord->trip_number)->modalWidth('2xl')
                    ->modalSubmitAction(false)->modalCancelActionLabel('Close')
                    ->modalContent(fn ($livewire) => view('filament.transfers.print-window', \App\Support\Transfers\TransferPrint::windowData(\App\Support\Transfers\Transfers::find($livewire->ownerRecord->id)))),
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
                        ->label('Load')
                        ->icon(Heroicon::Truck)
                        ->action(function ($records) {
                            foreach ($records as $record) {
                                $record->update([
                                    'is_loaded' => true,
                                    'user_id' => Auth::user()->id,
                                ]);
                            }
                            Notification::make()
                                ->title('Invoice loaded successfully')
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

# ---------------------------------------------------------------- app/Support/Transfers/Transfers.php
mkdir -p 'app/Support/Transfers'
cat > 'app/Support/Transfers/Transfers.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Support\Transfers;

use App\Models\Invoice;
use App\Models\Truckcrew;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 97 (boards 132b–d): warehouse-to-warehouse trips for the new Warehouse transfers screens.
 * Stage of a trip, from its boxes: loading (not all loaded) → on the way (loaded, none received)
 * → receiving (some received) → done (all received). Late: not done after the delivery date.
 */
class Transfers
{
    public const STAGES = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done'];

    /** Receiving with no scan for this long is "slow". */
    public const SLOW_MINUTES = 60;

    public static function ready(): bool
    {
        static $ready;

        return $ready ??= Schema::hasColumn('whtripinvoices', 'received_at');
    }

    protected static function n(string $extra = ''): string
    {
        return '(select count(*) from whtripinvoices w where w.whdeliverylog_id = whdeliverylogs.id'.$extra.')';
    }

    /** Add boxes_total / boxes_loaded / boxes_done to trips. */
    public static function withCounts(Builder $q): Builder
    {
        if (empty($q->getQuery()->columns)) {
            $q->select('whdeliverylogs.*');
        }

        return $q->selectRaw(static::n().' as boxes_total')
            ->selectRaw(static::n(' and w.is_loaded = 1').' as boxes_loaded')
            ->selectRaw(static::n(' and w.is_unloaded = 1').' as boxes_done');
    }

    /** Only trips in one stage (open trips only, except done). */
    public static function scope(Builder $q, ?string $stage): Builder
    {
        $total = static::n();
        $loaded = static::n(' and w.is_loaded = 1');
        $done = static::n(' and w.is_unloaded = 1');
        $open = fn (Builder $b) => $b->where('whdeliverylogs.is_active', true)->whereRaw("$total > 0");

        return match ($stage) {
            'open' => $q->where('whdeliverylogs.is_active', true)->whereRaw("$done < $total"),
            'loading' => $q->where($open)->whereRaw("$loaded < $total")->whereRaw("$done = 0"),
            'road' => $q->where($open)->whereRaw("$loaded = $total")->whereRaw("$done = 0"),
            'receiving' => $q->where($open)->whereRaw("$done > 0")->whereRaw("$done < $total"),
            'done' => $q->whereRaw("$total > 0")->whereRaw("$done = $total"),
            'late' => $q->where($open)->whereRaw("$done < $total")->whereRaw("$loaded > 0")->where('whdeliverylogs.delivery_date', '<', today()->toDateString()),
            default => $q,
        };
    }

    /** loading / road / receiving / done / closed / empty, from a trip loaded with withCounts(). */
    public static function stage(Whdeliverylog $t): string
    {
        $total = (int) $t->boxes_total;
        $done = (int) $t->boxes_done;

        return match (true) {
            $total === 0 => 'empty',
            $done === $total => 'done',
            ! $t->is_active => 'closed',
            $done > 0 => 'receiving',
            (int) $t->boxes_loaded < $total => 'loading',
            default => 'road',
        };
    }

    public static function isLate(Whdeliverylog $t): bool
    {
        return in_array(static::stage($t), ['road', 'receiving'], true) && $t->delivery_date && $t->delivery_date->lt(today());
    }

    /** "1 day late", "3 days late". */
    public static function lateText(Whdeliverylog $t): ?string
    {
        if (! static::isLate($t)) {
            return null;
        }
        $d = (int) $t->delivery_date->diffInDays(today(), true);

        return $d.' '.Str::plural('day', $d).' late';
    }

    /** One line under the stage: why late, arrived when, loading how far. */
    public static function why(Whdeliverylog $t): string
    {
        $times = static::times($t);

        return match (static::stage($t)) {
            'loading' => 'Loading · '.(int) $t->boxes_loaded.' of '.(int) $t->boxes_total.' on the truck',
            'road' => (static::isLate($t) ? 'Late · ' : '').'left '.($t->departure_date?->format('M j') ?? '—').', due '.($t->delivery_date?->format('M j') ?? '—'),
            'receiving' => (static::isLate($t) ? static::lateText($t).' · ' : '').'arrived '.($times['first_in']?->format('M j g:i A') ?? '—'),
            'done' => 'All received'.($times['last_in'] ? ' · '.$times['last_in']->format('M j g:i A') : ''),
            'closed' => 'Closed · '.((int) $t->boxes_total - (int) $t->boxes_done).' not received',
            default => 'No boxes yet',
        };
    }

    /** ['first_load', 'last_load', 'first_in', 'last_in'] (received time: received_at, else when the row last changed). */
    public static function times(Whdeliverylog $t): array
    {
        static $memo = [];
        $key = spl_object_id(app()).':'.$t->id.':'.$t->updated_at;
        if (isset($memo[$key])) {
            return $memo[$key];
        }
        $in = static::ready() ? 'COALESCE(received_at, updated_at)' : 'updated_at';
        $r = DB::table('whtripinvoices')->where('whdeliverylog_id', $t->id)
            ->selectRaw('MIN(loaded_at) as fl, MAX(loaded_at) as ll')
            ->selectRaw("MIN(CASE WHEN is_unloaded = 1 THEN $in END) as fi, MAX(CASE WHEN is_unloaded = 1 THEN $in END) as li")->first();
        $c = fn ($v) => $v ? Carbon::parse($v) : null;

        return $memo[$key] = ['first_load' => $c($r?->fl), 'last_load' => $c($r?->ll), 'first_in' => $c($r?->fi), 'last_in' => $c($r?->li)];
    }

    /** The truck's driver (truck team, position "driver"), else the first of the team. */
    public static function driver(Whdeliverylog $t): ?User
    {
        if (! $t->truck_id) {
            return null;
        }
        $team = User::with('workposition')->whereIn('id', Truckcrew::where('truck_id', $t->truck_id)->pluck('crew'))->get();

        return $team->first(fn (User $u) => Str::contains(Str::lower((string) $u->workposition?->position_description.' '.$u->workposition?->code), ['driver', 'drv'])) ?? $team->first();
    }

    public static function tel(?User $u): ?string
    {
        return $u?->mobile_number ? 'tel:'.preg_replace('/[^0-9+]/', '', $u->mobile_number) : null;
    }

    // ------------------------------------------------------------------ list page

    /** Open trips of the warehouse, by stage; and this week's done trips (count and boxes). */
    public static function board(int $warehouseId, ?int $to = null, string $search = ''): array
    {
        $base = fn () => static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name')
            ->where('whdeliverylogs.user_whid', $warehouseId)
            ->when($to, fn ($q) => $q->where('whdeliverylogs.warehouse_id', $to))
            ->when(trim($search) !== '', fn ($q) => static::search($q, $search)));
        $open = static::scope($base(), 'open')->orderBy('delivery_date')->limit(120)->get()->each(fn ($t) => $t->stage = static::stage($t));
        $done = static::scope($base(), 'done')->where('whdeliverylogs.updated_at', '>=', now()->startOfWeek())->get();

        return [
            'loading' => $open->where('stage', 'loading')->values(),
            'road' => $open->where('stage', 'road')->values(),
            'receiving' => $open->where('stage', 'receiving')->values(),
            'done' => ['trips' => $done->count(), 'boxes' => (int) $done->sum('boxes_total')],
        ];
    }

    /** The strip at the top: received today, last 7 days (and where), late trips, boxes not received on late trips. */
    public static function summary(int $warehouseId): array
    {
        $in = static::ready() ? 'COALESCE(w.received_at, w.updated_at)' : 'w.updated_at';
        $rows = DB::table('whtripinvoices as w')->join('whdeliverylogs as d', 'd.id', '=', 'w.whdeliverylog_id')
            ->where('d.user_whid', $warehouseId)->where('w.is_unloaded', true);
        $week = (clone $rows)->whereRaw("$in >= ?", [now()->subDays(7)])
            ->join('warehouses as h', 'h.id', '=', 'd.warehouse_id')->selectRaw('h.name, count(*) n')->groupBy('h.name')->orderByDesc('n')->get();
        $late = static::withCounts(static::scope(Whdeliverylog::query()->where('whdeliverylogs.user_whid', $warehouseId), 'late'))->get();

        return [
            'today' => (clone $rows)->whereRaw("date($in) = ?", [today()->toDateString()])->count(),
            'week' => (int) $week->sum('n'), 'weekTo' => $week->pluck('name')->take(2)->join(', '),
            'late' => $late->count(), 'missing' => (int) $late->sum(fn ($t) => (int) $t->boxes_loaded - (int) $t->boxes_done),
        ];
    }

    /** Part 97c (board 132): the trips of one tab (open, loading, road, receiving, done), newest first. */
    public static function listFor(int $warehouseId, string $tab, string $search = '', int $limit = 100): Collection
    {
        $q = static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name')
            ->where('whdeliverylogs.user_whid', $warehouseId)
            ->when(trim($search) !== '', fn ($w) => static::search($w, $search)));
        $q = static::scope($q, in_array($tab, ['open', 'loading', 'road', 'receiving', 'done'], true) ? $tab : 'open');
        if ($tab === 'done') {
            $q->where('whdeliverylogs.updated_at', '>=', now()->subDays(30));
        }

        return $q->orderByDesc('whdeliverylogs.departure_date')->orderByDesc('whdeliverylogs.id')->limit($limit)->get();
    }

    /** How many trips in each tab. */
    public static function tabCounts(int $warehouseId): array
    {
        $base = fn () => Whdeliverylog::query()->where('whdeliverylogs.user_whid', $warehouseId);

        return collect(['open', 'loading', 'road', 'receiving'])->mapWithKeys(fn ($t) => [$t => static::scope($base(), $t)->count()])
            ->put('done', static::scope($base(), 'done')->where('whdeliverylogs.updated_at', '>=', now()->subDays(30))->count())->all();
    }

    /** The places (cities) of several trips at once: [trip id => [city => boxes]], most boxes first. */
    public static function placesFor(array $tripIds): array
    {
        $out = [];
        foreach (DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
            ->whereIn('whtripinvoices.whdeliverylog_id', $tripIds ?: [0])
            ->selectRaw("whtripinvoices.whdeliverylog_id as trip, COALESCE(NULLIF(TRIM(invoices.receiver_city), ''), '—') as city, count(*) as n")
            ->groupBy('trip', 'city')->orderByDesc('n')->get() as $r) {
            $out[$r->trip][Str::title(Str::lower($r->city))] = (int) $r->n;
        }

        return $out;
    }

    /** The driver of each truck, once per request. */
    public static function driverOfTruck(Whdeliverylog $t): ?User
    {
        static $memo = [];
        $key = spl_object_id(app()).':'.$t->truck_id;

        return array_key_exists($key, $memo) ? $memo[$key] : ($memo[$key] = static::driver($t));
    }

    /** Trip number, truck plate, or an invoice on the trip. */
    public static function search(Builder $q, string $s): Builder
    {
        $s = trim($s);

        return $q->where(function ($w) use ($s) {
            $w->where('whdeliverylogs.trip_number', 'like', "%$s%")
                ->orWhereHas('truck', fn ($t) => $t->where('plate_no', 'like', "%$s%"))
                ->orWhereIn('whdeliverylogs.id', Whtripinvoice::whereIn('invoice_id', Invoice::where('invoice', $s)->select('id'))->select('whdeliverylog_id'));
        });
    }

    /** What someone should look at now, most urgent first. */
    public static function attention(int $warehouseId, int $limit = 6): Collection
    {
        $q = fn () => static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name')->where('whdeliverylogs.user_whid', $warehouseId));
        $out = collect();
        foreach (static::scope($q(), 'late')->orderBy('delivery_date')->limit($limit)->get() as $t) {
            $left = (int) $t->boxes_total - (int) $t->boxes_done;
            $out->push(['trip' => $t, 'tone' => 'bad', 'title' => 'Trip '.$t->trip_number.' · '.static::lateText($t).($t->boxes_done > 0 ? ' · '.$left.' '.Str::plural('box', $left).' not received' : ''),
                'text' => 'To '.$t->warehouse?->name.' · due '.$t->delivery_date?->format('M j'), 'driver' => static::driver($t)]);
        }
        foreach (static::scope($q(), 'receiving')->limit($limit)->get() as $t) {
            $last = static::times($t)['last_in'];
            if ($last && $last->lt(now()->subMinutes(self::SLOW_MINUTES)) && ! $out->contains(fn ($i) => $i['trip']->id === $t->id)) {
                $pct = (int) floor($t->boxes_done / max(1, $t->boxes_total) * 100);
                $out->push(['trip' => $t, 'tone' => 'warn', 'title' => 'Trip '.$t->trip_number.' · '.$pct.'% received · last scan '.$last->format('g:i A'),
                    'text' => ((int) $t->boxes_total - (int) $t->boxes_done).' boxes left at '.$t->warehouse?->name, 'driver' => null]);
            }
        }
        foreach (static::scope($q(), 'road')->whereDate('delivery_date', today())->limit($limit)->get() as $t) {
            $out->push(['trip' => $t, 'tone' => 'info', 'title' => 'Trip '.$t->trip_number.' · arriving today',
                'text' => $t->boxes_total.' boxes · '.$t->warehouse?->name.' gets them ready', 'driver' => static::driver($t)]);
        }

        return $out->take($limit)->values();
    }

    // ------------------------------------------------------------------ one trip

    public static function find(int $id): ?Whdeliverylog
    {
        return static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name', 'user:id,first_name,last_name'))->find($id);
    }

    /** Boxes loaded but not received (only once receiving started, or the trip is late / closed). */
    public static function missing(Whdeliverylog $t, int $limit = 20): Collection
    {
        $stage = static::stage($t);
        if (! in_array($stage, ['receiving', 'closed'], true) && ! static::isLate($t)) {
            return collect();
        }

        return Whtripinvoice::with('invoice:id,invoice,receiver_name,receiver_city,boxtype')->where('whdeliverylog_id', $t->id)
            ->where('is_loaded', true)->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))
            ->orderBy('id')->limit($limit)->get();
    }

    /** Received per place (city): [city => [total, done]], most boxes first. */
    public static function places(Whdeliverylog $t): Collection
    {
        return DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
            ->where('whtripinvoices.whdeliverylog_id', $t->id)
            ->selectRaw("COALESCE(NULLIF(TRIM(invoices.receiver_city), ''), '—') as city, count(*) as total, sum(case when whtripinvoices.is_unloaded = 1 then 1 else 0 end) as done")
            ->groupBy('city')->orderByDesc('total')->get()
            ->mapWithKeys(fn ($r) => [Str::title(Str::lower($r->city)) => ['total' => (int) $r->total, 'done' => (int) $r->done]]);
    }

    public static function name(?int $userId): ?string
    {
        static $memo = [];

        return $userId ? ($memo[$userId] ??= (($u = User::find($userId)) ? People::name($u) : null)) : null;
    }

    // ------------------------------------------------------------------ missing box: what the office does

    /** Found it: received now (same as the receiving scan). */
    public static function markReceived(Whtripinvoice $row, ?User $by): void
    {
        $trip = Whdeliverylog::find($row->whdeliverylog_id);
        $row->forceFill(['is_unloaded' => true] + (static::ready() ? ['received_at' => now(), 'received_by' => $by?->getKey()] : []))->save();
        if ($trip) {
            Invoice::whereKey($row->invoice_id)->update(['warehouse_id' => $trip->warehouse_id]);
        }
        static::note($row, 'Received (found) · transfer trip '.$trip?->trip_number, 'ok', $by);
    }

    public static function stillOnTruck(Whtripinvoice $row, ?User $by): void
    {
        static::note($row, 'Checked: still on the truck · transfer trip '.Whdeliverylog::whereKey($row->whdeliverylog_id)->value('trip_number'), 'info', $by);
    }

    public static function reportMissing(Whtripinvoice $row, ?User $by): void
    {
        static::note($row, 'Reported missing · transfer trip '.Whdeliverylog::whereKey($row->whdeliverylog_id)->value('trip_number'), 'warn', $by);
    }

    protected static function note(Whtripinvoice $row, string $title, string $result, ?User $by): void
    {
        BoxEvents::log((int) $row->invoice_id, 'office', $title, ['user' => $by, 'result' => $result, 'ref_type' => 'whtrip', 'ref_id' => $row->whdeliverylog_id]);
    }

    /** The person may open this trip: it leaves from or goes to their warehouse (super_admin: any). */
    public static function canSee(?User $u, ?Whdeliverylog $t): bool
    {
        return $u && $t && ($u->hasRole('super_admin') || in_array((int) $u->warehouse_id, [(int) $t->user_whid, (int) $t->warehouse_id], true));
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- resources/views/filament/transfers/list.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/list.blade.php' <<'DISPATCH_FILE_END_3'
{{-- Part 97c (board 132): Warehouse transfers — the strip, tabs, one clean row per trip, the panel on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 10px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $box = 'background:#fff;border-radius:1rem;box-shadow:0 0 0 1px rgb(127 140 150 / .25)';
    $stagePill = ['loading' => ['Loading', '#eef1f4', '#5b6b78'], 'road' => ['On the way', '#e6f0fb', '#1d6fb8'], 'receiving' => ['Receiving', '#fff4c6', '#8a6100'], 'done' => ['Done', '#e8f6ee', '#1f8a5b'], 'closed' => ['Closed', '#eef1f4', '#5b6b78'], 'empty' => ['No boxes', '#eef1f4', '#5b6b78']];
@endphp
<div style="display: flex; flex-direction: column; gap: 1rem">
    {{-- the strip --}}
    <div style="{{ $box }}; display: flex; flex-wrap: wrap; gap: 1.6rem; align-items: center; padding: .85rem 1.2rem">
        <span><small style="color: #5b6b78">Received today</small><br><b style="font-size: 1.35rem">{{ number_format($sum['today']) }}</b></span>
        <span><small style="color: #5b6b78">Last 7 days</small><br><b style="font-size: 1.35rem">{{ number_format($sum['week']) }}</b> @if ($sum['weekTo'])<small style="color: #5b6b78">→ {{ $sum['weekTo'] }}</small>@endif</span>
        <span><small style="color: #5b6b78">Late</small><br><b style="font-size: 1.35rem; {{ $sum['late'] ? 'color:#c0392b' : '' }}">{{ $sum['late'] }} {{ str('trip')->plural($sum['late']) }}</b></span>
        <span><small style="color: #5b6b78">Missing</small><br><b style="font-size: 1.35rem; {{ $sum['missing'] ? 'color:#c0392b' : '' }}">{{ number_format($sum['missing']) }} {{ str('box')->plural($sum['missing']) }}</b></span>
        <span style="margin-left: auto; display: flex; gap: 1rem; align-items: center">
            <button type="button" wire:click="$toggle('charts')" style="font-weight: 700; color: #1d6fb8">📊 {{ $charts ? 'Hide charts' : 'Show charts' }}</button>
            <button type="button" wire:click="$set('show', '{{ $show === 'table' ? 'rows' : 'table' }}')" style="font-size: .85rem; color: #5b6b78">{{ $show === 'table' ? '← Back to the new list' : 'Old table' }}</button>
        </span>
    </div>

    @if ($show !== 'table')
        {{-- tabs and search --}}
        <div style="display: flex; gap: .6rem; flex-wrap: wrap; align-items: center">
            <span style="display: flex; gap: .4rem; flex-wrap: wrap">
                @foreach (['open' => 'All open', 'loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done'] as $k => $l)
                    <button type="button" wire:click="$set('tab', '{{ $k }}')" style="padding: .45rem .9rem; border-radius: 999px; font-weight: 700; font-size: .9rem; {{ $tab === $k ? 'background:#0e2433;color:#fff' : 'background:#fff;box-shadow:0 0 0 1px rgb(127 140 150 / .35)' }}">{{ $l }} <span style="opacity: .7">{{ $counts[$k] ?? 0 }}</span></button>
                @endforeach
            </span>
            <input type="search" wire:model.live.debounce.500ms="find" placeholder="🔍 Trip, truck or invoice" style="margin-left: auto; min-width: 16rem; padding: .55rem .8rem; border-radius: .7rem; border: 0; box-shadow: 0 0 0 1px rgb(127 140 150 / .4); background: #fff">
        </div>

        {{-- one row per trip --}}
        <div style="{{ $box }}; overflow: hidden">
            @forelse ($rows as $t)
                @php
                    $stage = \App\Support\Transfers\Transfers::stage($t);
                    $late = \App\Support\Transfers\Transfers::isLate($t);
                    $driver = \App\Support\Transfers\Transfers::driverOfTruck($t);
                    $count = $stage === 'loading' ? (int) $t->boxes_loaded : (int) $t->boxes_done;
                    $pct = $t->boxes_total ? floor($count / $t->boxes_total * 100) : 0;
                    $miss = in_array($stage, ['receiving', 'closed'], true) || $late ? max(0, (int) $t->boxes_loaded - (int) $t->boxes_done) : 0;
                    $cities = array_keys($places[$t->id] ?? []);
                    [$sl, $sbg, $sfg] = $late ? ['Late', '#fdecea', '#c0392b'] : $stagePill[$stage];
                @endphp
                <div wire:key="row-{{ $t->id }}" wire:click="openTrip({{ $t->id }})" style="display: grid; grid-template-columns: 7rem minmax(11rem, 1fr) minmax(12rem, 1.1fr) minmax(11rem, 1fr) minmax(12rem, 1.3fr) auto; gap: 1rem; align-items: center; padding: .9rem 1.2rem; border-top: 1px solid #eef1f4; cursor: pointer; {{ $open === $t->id ? 'background:#fff8e1;box-shadow:inset 4px 0 0 #f6be00' : '' }}">
                    <b style="font-size: 1.05rem">Trip {{ $t->trip_number }}</b>
                    <span><b>→ {{ $t->warehouse?->name ?? '—' }}</b><br><small style="color: #5b6b78">{{ $t->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') : '' }}</small></span>
                    <span style="display: flex; flex-direction: column; gap: .25rem; align-items: flex-start">{!! $pill($sl, $sbg, $sfg) !!}<small style="color: #5b6b78">{{ \App\Support\Transfers\Transfers::why($t) }}</small></span>
                    <span style="display: flex; flex-direction: column; gap: .3rem">
                        <span style="font-size: .9rem"><b>{{ number_format($count) }}</b> / {{ number_format($t->boxes_total) }} {{ $stage === 'loading' ? 'loaded' : 'received' }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $pct }}%; background: {{ $late ? '#c0392b' : ($stage === 'loading' ? '#5b6b78' : '#1f8a5b') }}"></span></span>
                    </span>
                    <span style="display: flex; gap: .35rem; flex-wrap: wrap; align-items: center">
                        @foreach (array_slice($cities, 0, 3) as $c){!! $pill($c, '#eef1f4', '#0e2433') !!}@endforeach
                        @if (count($cities) > 3)<small style="color: #5b6b78; font-weight: 700">+{{ count($cities) - 3 }}</small>@endif
                    </span>
                    <span style="display: flex; gap: .5rem; align-items: center">@if ($miss){!! $pill($miss.' missing', '#fdecea', '#c0392b') !!}@endif<span style="color: #5b6b78; font-size: 1.2rem">›</span></span>
                </div>
            @empty
                <div style="padding: 1.2rem; color: #5b6b78">No trips here.</div>
            @endforelse
        </div>
        <small style="color: #5b6b78">Click a trip → the panel on the right (journey, boxes not received, places, Edit, Print, Lock, Close).</small>
    @endif
</div>

@if ($panel)
    @include('filament.transfers.panel', $panel)
@endif
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- tests/Feature/TransfersPart97Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TransfersPart97Test.php' <<'DISPATCH_FILE_END_4'
<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\EditWhdeliverylog;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers\WhtripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 97 (boards 132b–d): Warehouse transfers board, panel, print in parts, edit page. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'user_whid' => $this->user->warehouse_id, 'delivery_date' => now()->addDay()])->saveQuietly();
    $this->rows = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->get();
    foreach ($this->rows as $i => $r) {
        Invoice::whereKey($r->invoice_id)->update(['receiver_city' => $i < 2 ? 'ALAMINOS' : 'BAMBAN']);
    }
    $this->stage = fn () => Transfers::stage(Transfers::find($this->trip->id));
});

it('moves through Loading → On the way → Receiving → Done, and is late after the delivery date', function () {
    $this->rows[0]->update(['is_loaded' => true, 'loaded_at' => now()]);
    expect(($this->stage)())->toBe('loading');

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    expect(($this->stage)())->toBe('road');

    $this->rows[0]->update(['is_unloaded' => true, 'received_at' => now()]);
    expect(($this->stage)())->toBe('receiving')
        ->and(Transfers::isLate(Transfers::find($this->trip->id)))->toBeFalse();

    $this->trip->forceFill(['delivery_date' => now()->subDay()])->saveQuietly();
    $t = Transfers::find($this->trip->id);
    expect(Transfers::lateText($t))->toBe('1 day late')
        ->and(Transfers::attention($this->user->warehouse_id)->first()['title'])->toContain('1 day late')
        ->and(Transfers::summary($this->user->warehouse_id)['late'])->toBe(1);

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_unloaded' => true]);
    expect(($this->stage)())->toBe('done');
});

it('lists the boxes not received, and the office can mark one received or report it', function () {
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    $this->rows[0]->update(['is_unloaded' => true]);
    $missing = Transfers::missing(Transfers::find($this->trip->id));
    expect($missing->pluck('id')->all())->toBe([$this->rows[1]->id, $this->rows[2]->id]);

    Transfers::markReceived($this->rows[1]->fresh(), $this->user);
    expect($this->rows[1]->fresh()->is_unloaded)->toBeTrue()->and($this->rows[1]->fresh()->received_at)->not->toBeNull();

    Transfers::reportMissing($this->rows[2]->fresh(), $this->user);
    expect(BoxEvent::where('title', 'like', 'Reported missing%')->count())->toBe(1);
});

it('prints in parts by place, a place kept together', function () {
    $parts = TransferPrint::parts($this->trip, 'place', true, false, 2);
    expect(count($parts))->toBe(2)
        ->and(array_column($parts[0], 'place'))->toBe(['Alaminos', 'Alaminos'])
        ->and(array_column($parts[1], 'place'))->toBe(['Bamban'])
        ->and(TransferPrint::partText($parts[0], 1))->toBe('#1–2 · Alaminos (2)');

    $status = $this->get(route('transfer.print-receipts', ['trip' => $this->trip->id, 'order' => 'place', 'part' => 1]))->status();
    expect($status)->not->toBe(404)->not->toBe(500);
    $this->get(route('transfer.lists', ['ids' => $this->trip->id]))->assertOk()->assertSee('Transfer list · Trip '.$this->trip->trip_number)->assertSee('Alaminos');

    $html = view('filament.transfers.print-window', TransferPrint::windowData(Transfers::find($this->trip->id)))->render();
    expect($html)->toContain('per print')->toContain('By place');
});

it('shows the list (board 132), opens the panel, and keeps the old table', function () {
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    $this->rows[0]->update(['is_unloaded' => true, 'received_at' => now()]);

    // Part 97c (board 132): strip, tabs, one row per trip; the panel; the old table under “Old table”
    Livewire::test(ListWhdeliverylogs::class)
        ->assertSee('Received today')->assertSee('All open')->assertSee('On the way')->assertSee('Trip '.$this->trip->trip_number)
        ->assertSee('3 received', false)->assertSee('2 missing')->assertSee('Alaminos')
        ->set('tab', 'loading')->assertDontSee('2 missing')
        ->set('tab', 'receiving')->assertSee('2 missing')
        ->call('openTrip', $this->trip->id)->assertSee('JOURNEY')->assertSee('2 boxes not received yet')
        ->call('markReceived', $this->rows[1]->id)
        ->set('show', 'table')->assertSee('Back to the new list');
    expect($this->rows[1]->fresh()->is_unloaded)->toBeTrue();
});

it('shows the trip on top of the edit page, the form folded, and Boxes on this trip with a Missing tab', function () {
    Livewire::test(EditWhdeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->assertSee('Trip '.$this->trip->trip_number.' →')->assertSee('✎ Edit details');

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true]);
    $this->rows[0]->update(['is_unloaded' => true]);
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertSee('Boxes on this trip')->assertSee('Missing')->assertSee('Print in parts')
        ->set('activeTab', 'missing')->assertCanSeeTableRecords([$this->rows[1], $this->rows[2]])->assertCanNotSeeTableRecords([$this->rows[0]]);
});
DISPATCH_FILE_END_4
rm -f 'resources/views/filament/transfers/board.blade.php'

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="TransfersPart97|TripBoardTest|WarehouseSectionsTest|ComboLanePart89" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
