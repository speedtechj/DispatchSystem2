#!/usr/bin/env bash
#
# Dispatch System — Part 97e: Print opens its own page (no hang) + 97d
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part97e-print-page.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 8 files"

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/EditWhdeliverylog.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/EditWhdeliverylog.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Pages;

use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\DeleteAction;
use Filament\Notifications\Notification;
use Filament\Resources\Pages\EditRecord;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\View;
use Filament\Schemas\Schema;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/** Part 97 (board 132d): the trip on top (status, 4 numbers), the form folded under “✎ Edit details”, then Boxes on this trip. */
class EditWhdeliverylog extends EditRecord
{
    protected static string $resource = WhdeliverylogResource::class;

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function getTitle(): string|Htmlable
    {
        return 'Trip '.$this->record->trip_number;
    }

    protected function getHeaderActions(): array
    {
        return [
            // Part 97e: the Print page in its own tab (receipts in parts, transfer list)
            Action::make('printTrip')->label('🖨 Print…')->color('warning')
                ->url(fn () => route('transfer.print', $this->record->id))->openUrlInNewTab(),
            ActionGroup::make([
                \App\Filament\Warehouse\Resources\Whdeliverylogs\TruckHereAction::make(),
                DeleteAction::make()
                    ->before(function (DeleteAction $action): void {
                        $trip = $this->record;

                        if ($trip->whtripinvoices()->exists()) {
                            Notification::make()
                                ->title('This trip still has invoices')
                                ->body('Remove its invoices first, then delete the trip.')
                                ->danger()
                                ->send();

                            $action->cancel();
                        }
                    }),
            ]),
        ];
    }

    public function content(Schema $schema): Schema
    {
        return $schema->components([
            View::make('filament.transfers.edit-head')->viewData(function () {
                $t = Transfers::find($this->record->id);

                return ['trip' => $t, 'stage' => Transfers::stage($t), 'late' => Transfers::lateText($t), 'driver' => Transfers::driver($t),
                    'why' => Transfers::why($t), 'places' => Transfers::places($t), 'missing' => $t ? (int) $t->boxes_loaded - (int) $t->boxes_done : 0,
                    'back' => WhdeliverylogResource::getUrl('index')];
            }),
            Section::make('✎ Edit details')
                ->description(fn () => collect([
                    $this->record->truck?->plate_no ? 'Truck '.$this->record->truck->plate_no : null,
                    $this->record->warehouse?->name ? 'To '.$this->record->warehouse->name : null,
                    'Departure '.($this->record->departure_date?->format('M j, Y') ?? '—'),
                    'Delivery '.($this->record->delivery_date?->format('M j, Y') ?? '—'),
                ])->filter()->join(' · '))
                ->collapsible()->collapsed()->compact()
                ->schema([$this->getFormContentComponent()]),
            $this->getRelationManagersContentComponent(),
        ]);
    }

    protected function mutateFormDataBeforeSave(array $data): array
    {
        $data['user_whid'] = Auth::user()->warehouse_id;

        return $data;

    }

    protected function getCancelFormAction(): Action
    {
        return Action::make('cancel')
            ->label('Cancel')
            ->url($this->getResource()::getUrl('index'))
            ->color('gray');
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/Pages/ListWhdeliverylogs.php' <<'DISPATCH_FILE_END_1'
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
                    // Part 97e: kept 1 minute, so clicking a trip does not count everything again
                    'sum' => \Illuminate\Support\Facades\Cache::remember('transfers.sum.'.$wh, 60, fn () => Transfers::summary($wh)),
                    'counts' => \Illuminate\Support\Facades\Cache::remember('transfers.tabs.'.$wh, 60, fn () => Transfers::tabCounts($wh)),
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers/WhtripinvoicesRelationManager.php
mkdir -p 'app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers'
cat > 'app/Filament/Warehouse/Resources/Whdeliverylogs/RelationManagers/WhtripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_2'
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Http/Controllers/TransferPrintController.php
mkdir -p 'app/Http/Controllers'
cat > 'app/Http/Controllers/TransferPrintController.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Http\Controllers;

use App\Models\Invoice;
use App\Models\Whdeliverylog;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/** Part 97 (board 132c): a transfer trip's receipts one part at a time, and transfer lists for one or more trips. */
class TransferPrintController extends InvoiceController
{
    /** /transfer-print/{trip}?order=place&part=1&only=0 */
    public function receipts(Request $request, int $trip): Response
    {
        $trip = Whdeliverylog::findOrFail($trip);
        abort_unless(Transfers::canSee($request->user(), $trip), 404);
        $order = TransferPrint::order($request->query('order'));
        $only = (bool) $request->query('only', 0);
        $parts = TransferPrint::parts($trip, $order, true, $only);
        $n = max(1, (int) $request->query('part', 1));
        abort_if(! isset($parts[$n - 1]), 404);

        $part = $parts[$n - 1];
        $total = array_sum(array_map('count', $parts));
        $first = 1 + array_sum(array_map('count', array_slice($parts, 0, $n - 1)));
        $invoices = Invoice::whereKey(array_column($part, 'invoice_id'))->get()->keyBy('id');
        $pages = [];
        foreach ($part as $i => $row) {
            if ($invoice = $invoices[$row['invoice_id']] ?? null) {
                $pages[] = TripPrintController::stamp($this->receiptHtml($invoice), ($first + $i).' of '.$total.' · Part '.$n.' · '.$row['place']);
            }
        }
        abort_if($pages === [], 404);
        $response = $this->pdf($pages, 'transfer-'.$trip->trip_number.'-part'.$n.'.pdf');
        if ($response->isSuccessful() && str_contains((string) $response->headers->get('Content-Type'), 'pdf')) {
            TransferPrint::markPrinted($trip, $order, true, $only, $part);
        }

        return $response;
    }

    /**
     * Part 97e: the Print page in its own tab (no popup over the trips list, which made the page hang):
     * the order, “only not received”, the parts with ✓ printed, Print next part, and the transfer list.
     */
    public function choose(Request $request, int $trip): \Illuminate\Http\Response
    {
        $trip = \App\Support\Transfers\Transfers::find($trip);
        abort_unless($trip && Transfers::canSee($request->user(), $trip), 404);
        $order = TransferPrint::order($request->query('order'));
        $only = (bool) $request->query('only', 0);
        $parts = TransferPrint::parts($trip, $order, true, $only);
        $from = 1;
        $list = [];
        foreach ($parts as $i => $p) {
            $list[] = ['n' => $i + 1, 'text' => TransferPrint::partText($p, $from), 'count' => count($p),
                'url' => route('transfer.print-receipts', ['trip' => $trip->id, 'order' => $order, 'part' => $i + 1, 'only' => (int) $only]),
                'printed' => TransferPrint::printed($trip, $order, true, $only, $p)];
            $from += count($p);
        }
        $all = TransferPrint::rows($trip);

        return response()->view('transfers.print-choose', [
            'trip' => $trip, 'order' => $order, 'only' => $only, 'parts' => $list, 'orders' => TransferPrint::ORDERS,
            'limit' => InvoiceController::bulkLimit(), 'total' => $all->count(), 'notReceived' => $all->where('received', false)->count(),
            'listUrl' => route('transfer.lists', ['ids' => $trip->id]),
        ]);
    }

    /** /transfer-lists?ids=1,2,3 — one short list per trip: places, boxes, a tick box (to check at the other warehouse). */
    public function lists(Request $request): \Illuminate\Http\Response
    {
        $ids = collect(explode(',', (string) $request->query('ids')))->map(fn ($v) => (int) $v)->filter()->unique()->take(50);
        $trips = $ids->map(fn ($id) => Transfers::find($id))->filter(fn ($t) => Transfers::canSee($request->user(), $t))->values();
        abort_if($trips->isEmpty(), 404);

        return response()->view('transfers.list-paper', [
            'trips' => $trips->map(fn ($t) => ['trip' => $t, 'driver' => Transfers::driver($t), 'places' => Transfers::places($t)]),
        ]);
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/transfers/panel.blade.php
mkdir -p 'resources/views/filament/transfers'
cat > 'resources/views/filament/transfers/panel.blade.php' <<'DISPATCH_FILE_END_4'
{{-- Part 97 (board 132b): one transfer trip, on the right --}}
@php
    $pill = fn ($t, $bg, $fg) => '<span style="padding:3px 9px;border-radius:999px;background:'.$bg.';color:'.$fg.';font-weight:700;font-size:12.5px;white-space:nowrap">'.e($t).'</span>';
    $stageName = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done', 'closed' => 'Closed', 'empty' => 'No boxes'][$stage] ?? $stage;
    $step = fn ($title, $sub, $color) => '<div style="display:grid;grid-template-columns:16px 1fr;gap:.6rem"><span style="width:13px;height:13px;border-radius:50%;background:'.$color.';margin-top:.2rem"></span><span><b style="font-size:.92rem">'.e($title).'</b><br><small style="color:#5b6b78">'.e($sub).'</small></span></div>';
    $btn = 'padding:.5rem .8rem;border-radius:.6rem;font-weight:700;font-size:.88rem;text-align:center;box-shadow:0 0 0 1px rgb(127 140 150 / .35);background:#fff';
@endphp
<div wire:key="panel-{{ $trip->id }}" style="position: fixed; inset: 0; z-index: 35; display: flex; justify-content: flex-end">
    <div wire:click="closePanel" style="position: absolute; inset: 0; background: rgb(14 36 51 / .35)"></div>
    <aside style="position: relative; width: min(36rem, 100%); height: 100%; overflow-y: auto; background: #fff; color: #0e2433; padding: 1.3rem; display: flex; flex-direction: column; gap: 1rem; box-shadow: -20px 0 50px rgb(0 0 0 / .2)">
        <span style="display: flex; justify-content: space-between; align-items: flex-start">
            <span><b style="font-size: 1.35rem">Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name }}</b><br>
                <small style="color: #5b6b78">{{ $trip->truck?->plate_no ?? 'No truck' }}{{ $driver ? ' · '.\App\Support\People\People::name($driver) : '' }} · made by {{ $trip->user?->first_name ?? '—' }}</small></span>
            <button type="button" wire:click="closePanel" style="font-size: 1.3rem; color: #5b6b78" aria-label="Close">✕</button>
        </span>
        <span style="display: flex; gap: .4rem; flex-wrap: wrap">
            {!! $pill($stageName, '#fff4c6', '#8a6100') !!}
            @if ($late){!! $pill($late, '#fdecea', '#c0392b') !!}@endif
            @if ($trip->is_lock){!! $pill('Locked', '#eef1f4', '#0e2433') !!}@endif
        </span>
        <div style="display: grid; grid-template-columns: repeat(3, 1fr); gap: .6rem; text-align: center">
            <div style="padding: .6rem; border-radius: .8rem; background: #f5f6f8"><b style="font-size: 1.4rem">{{ number_format($trip->boxes_loaded) }}</b><br><small style="color: #5b6b78">loaded of {{ number_format($trip->boxes_total) }}</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: #e8f6ee"><b style="font-size: 1.4rem; color: #1f8a5b">{{ number_format($trip->boxes_done) }}</b><br><small style="color: #5b6b78">received</small></div>
            <div style="padding: .6rem; border-radius: .8rem; background: {{ $missing->isNotEmpty() ? '#fdecea' : '#f5f6f8' }}"><b style="font-size: 1.4rem; {{ $missing->isNotEmpty() ? 'color:#c0392b' : '' }}">{{ $missing->isNotEmpty() ? number_format($trip->boxes_loaded - $trip->boxes_done) : 0 }}</b><br><small style="color: #5b6b78">not received</small></div>
        </div>

        <div style="display: flex; flex-direction: column; gap: .6rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">JOURNEY</b>
            {!! $step('Loaded at '.($trip->user_whid ? (\App\Models\Warehouse::whereKey($trip->user_whid)->value('name') ?? 'the warehouse') : 'the warehouse'),
                $times['first_load'] ? $times['first_load']->format('M j g:i A').' – '.$times['last_load']?->format('g:i A').' · '.$trip->boxes_loaded.' of '.$trip->boxes_total : 'Not loaded yet', $trip->boxes_loaded ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Leaves', ($trip->departure_date?->format('M j, Y') ?? '—').' · due '.($trip->delivery_date?->format('M j, Y') ?? '—'), $trip->boxes_loaded && $trip->boxes_loaded == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
            {!! $step('Arrived at '.$trip->warehouse?->name, $times['first_in'] ? $times['first_in']->format('M j g:i A').($late ? ' · '.$late : '') : 'Not yet', $times['first_in'] ? ($late ? '#c0392b' : '#1f8a5b') : '#c9d1d8') !!}
            {!! $step('Receiving', $trip->boxes_done.' of '.$trip->boxes_total.' scanned'.($times['last_in'] ? ' · last scan '.$times['last_in']->format('M j g:i A') : ''), $trip->boxes_total && $trip->boxes_done == $trip->boxes_total ? '#1f8a5b' : '#c9d1d8') !!}
        </div>

        @if ($missing->isNotEmpty())
            <div style="padding: .8rem; border-radius: .9rem; background: #fdecea; display: flex; flex-direction: column; gap: .6rem">
                <b style="color: #c0392b">{{ $trip->boxes_loaded - $trip->boxes_done }} {{ str('box')->plural($trip->boxes_loaded - $trip->boxes_done) }} not received yet</b>
                @foreach ($missing as $m)
                    <div wire:key="miss-{{ $m->id }}" style="display: flex; flex-direction: column; gap: .35rem; padding-top: .4rem; border-top: 1px solid rgb(192 57 43 / .15)">
                        <span style="display: flex; justify-content: space-between; gap: .5rem"><span><b>{{ $m->invoice?->invoice }}</b> · {{ $m->invoice?->receiver_name }} · {{ \Illuminate\Support\Str::title(\Illuminate\Support\Str::lower((string) $m->invoice?->receiver_city)) }}</span>
                            <a href="{{ \App\Filament\Warehouse\Pages\BoxHistory::getUrl(['code' => $m->invoice?->invoice, 'box' => $m->invoice_id]) }}" target="_blank" style="color: #1d6fb8; font-weight: 700; white-space: nowrap">Box history ›</a></span>
                        <small style="color: #5b6b78">Loaded {{ $m->loaded_at ? \Illuminate\Support\Carbon::parse($m->loaded_at)->format('M j g:i A') : '—' }}{{ ($n = \App\Support\Transfers\Transfers::name($m->loaded_by)) ? ' by '.$n : '' }} · not scanned at {{ $trip->warehouse?->name }}</small>
                        <span style="display: flex; gap: .35rem; flex-wrap: wrap">
                            <button type="button" wire:click="markReceived({{ $m->id }})" wire:confirm="Mark {{ $m->invoice?->invoice }} as received at {{ $trip->warehouse?->name }}?" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✓ Found it · received</button>
                            <button type="button" wire:click="stillOnTruck({{ $m->id }})" style="{{ $btn }}">Still on the truck</button>
                            <button type="button" wire:click="reportMissing({{ $m->id }})" wire:confirm="Report {{ $m->invoice?->invoice }} as missing? It is written in the box history." style="{{ $btn }}; color: #c0392b">Report missing</button>
                        </span>
                    </div>
                @endforeach
            </div>
        @endif

        @if ($places->isNotEmpty())
            <div style="display: flex; flex-direction: column; gap: .4rem"><b style="font-size: .75rem; color: #5b6b78; letter-spacing: .04em">RECEIVED BY PLACE · {{ $places->count() }}</b>
                @foreach ($places->take($allPlaces ? 200 : 6) as $city => $n)
                    <div style="display: grid; grid-template-columns: 8rem 1fr 4rem; gap: .5rem; align-items: center; font-size: .88rem">
                        <span>{{ $city }}</span>
                        <span style="height: 7px; border-radius: 99px; background: #eef1f4; overflow: hidden"><span style="display: block; height: 100%; width: {{ $n['total'] ? floor($n['done'] / $n['total'] * 100) : 0 }}%; background: {{ $n['done'] === $n['total'] ? '#1f8a5b' : '#b88a00' }}"></span></span>
                        <span style="text-align: right; color: #5b6b78">{{ $n['done'] }}/{{ $n['total'] }}</span>
                    </div>
                @endforeach
                @if ($places->count() > 6 && ! $allPlaces)<button type="button" wire:click="$set('allPlaces', true)" style="align-self: flex-start; color: #1d6fb8; font-weight: 700; font-size: .88rem">+ {{ $places->count() - 6 }} places ›</button>@endif
            </div>
        @endif

        <div style="display: grid; grid-template-columns: repeat(4, 1fr); gap: .5rem; margin-top: auto">
            <a href="{{ $editUrl }}" style="{{ $btn }}; background: #0e2433; color: #fff; box-shadow: none">✎ Edit</a>
            <a href="{{ route('transfer.print', $trip->id) }}" target="_blank" rel="noopener" style="{{ $btn }}">🖨 Print</a>
            @if ($tel = \App\Support\Transfers\Transfers::tel($driver))<a href="{{ $tel }}" style="{{ $btn }}">📞 {{ \Illuminate\Support\Str::before(\App\Support\People\People::name($driver), ' ') }}</a>@else<span style="{{ $btn }}; opacity: .45">📞 —</span>@endif
            <button type="button" wire:click="toggleLock({{ $trip->id }})" wire:confirm="{{ $trip->is_lock ? 'Unlock' : 'Lock' }} trip {{ $trip->trip_number }}?" style="{{ $btn }}">{{ $trip->is_lock ? '🔓 Unlock…' : '🔒 Lock…' }}</button>
        </div>
        @if ($trip->is_active)
            <button type="button" wire:click="mountAction('closeTrip', { trip: {{ $trip->id }} })" style="{{ $btn }}; color: #c0392b">Close the trip…</button>
        @else
            <button type="button" wire:click="reopenTrip({{ $trip->id }})" wire:confirm="Open trip {{ $trip->trip_number }} again?" style="{{ $btn }}">Open the trip again</button>
        @endif
        <small style="color: #5b6b78">Lock and Close ask first.</small>
    </aside>
</div>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- resources/views/transfers/print-choose.blade.php
mkdir -p 'resources/views/transfers'
cat > 'resources/views/transfers/print-choose.blade.php' <<'DISPATCH_FILE_END_5'
{{-- Part 97e (board 132c): Print a transfer trip, in its own tab — receipts in parts, or the transfer list --}}
@php($u = fn (array $q) => route('transfer.print', ['trip' => $trip->id] + $q))
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Print · Trip {{ $trip->trip_number }}</title>
<style>
    * { box-sizing: border-box; }
    body { margin: 0; background: #eef1f4; font: 15px/1.45 Archivo, "Helvetica Neue", Arial, sans-serif; color: #0e2433; }
    main { max-width: 46rem; margin: 2rem auto; padding: 1.4rem; background: #fff; border-radius: 1.1rem; box-shadow: 0 10px 30px rgb(0 0 0 / .08); display: flex; flex-direction: column; gap: 1rem; }
    h1 { margin: 0; font-size: 1.4rem; }
    .muted { color: #5b6b78; }
    .seg { display: inline-flex; border-radius: .6rem; overflow: hidden; box-shadow: 0 0 0 1px #c9d1d8; }
    .seg a { padding: .45rem .85rem; font-weight: 700; color: #0e2433; text-decoration: none; }
    .seg a.on { background: #0e2433; color: #fff; }
    .note { padding: .6rem .8rem; border-radius: .6rem; background: #fff4c6; color: #7a5a00; }
    .part { display: grid; grid-template-columns: 1fr auto; gap: .7rem; align-items: center; padding: .6rem .8rem; border-radius: .65rem; box-shadow: inset 0 0 0 1px #dde3e8; }
    .part.done { background: #e8f6ee; box-shadow: inset 0 0 0 1px #bfe3cf; }
    .part.next { box-shadow: inset 0 0 0 2px #f6be00; }
    .btn { padding: .45rem .85rem; border-radius: .55rem; font-weight: 800; white-space: nowrap; text-decoration: none; color: #0e2433; background: #f6be00; }
    .btn.light { background: #fff; box-shadow: 0 0 0 1px #c9d1d8; }
    .big { text-align: center; padding: .8rem; border-radius: .75rem; font-size: 1.05rem; }
    .ok { color: #1f8a5b; font-weight: 700; font-size: .85rem; }
</style>
</head>
<body>
<main>
    <div><span class="muted">Print</span><h1>Trip {{ $trip->trip_number }} → {{ $trip->warehouse?->name }}</h1>
        <span class="muted">{{ $trip->truck?->plate_no ?? 'No truck' }} · {{ number_format($total) }} boxes</span></div>

    <div><b>Transfer list</b> <span class="muted">· one page: the places, how many boxes, a tick box to check at {{ $trip->warehouse?->name ?? 'the other warehouse' }}</span><br>
        <a class="btn light" style="display: inline-block; margin-top: .4rem" href="{{ $listUrl }}" target="_blank" rel="noopener">🖨 Print the transfer list</a></div>

    <hr style="border: 0; border-top: 1px solid #eef1f4; margin: 0">
    <b>Box receipts</b>
    <div><span class="muted">Order</span><br>
        <span class="seg" style="margin-top: .3rem">@foreach ($orders as $k => $l)<a href="{{ $u(['order' => $k, 'only' => (int) $only]) }}" @class(['on' => $order === $k])>{{ $l }}</a>@endforeach</span></div>
    <div><span class="seg">
        <a href="{{ $u(['order' => $order, 'only' => 0]) }}" @class(['on' => ! $only])>All boxes · {{ number_format($total) }}</a>
        <a href="{{ $u(['order' => $order, 'only' => 1]) }}" @class(['on' => $only])>Only not received · {{ number_format($notReceived) }}</a>
    </span></div>
    <div class="note">Print limit <b>{{ $limit }} per print</b> (Admin › Print settings) → <b>{{ count($parts) }} {{ str('part')->plural(count($parts)) }}</b>. Each place stays together (unless it alone is over the limit).</div>

    @php($next = collect($parts)->firstWhere('printed', null))
    @if ($next)
        <a class="btn big" href="{{ $next['url'] }}" target="_blank" rel="noopener" onclick="setTimeout(() => location.reload(), 4000)">🖨 Print next part (Part {{ $next['n'] }} of {{ count($parts) }})</a>
    @endif
    @forelse ($parts as $p)
        <div @class(['part', 'done' => $p['printed'], 'next' => $next && $next['n'] === $p['n']])>
            <span><b>Part {{ $p['n'] }}</b> · {{ $p['text'] }}@if ($p['printed'])<br><span class="ok">✓ Printed {{ $p['printed'] }}</span>@endif</span>
            <a @class(['btn', 'light' => $p['printed']]) href="{{ $p['url'] }}" target="_blank" rel="noopener" onclick="setTimeout(() => location.reload(), 4000)">🖨 {{ $p['printed'] ? 'Print again' : 'Print part '.$p['n'] }}</a>
        </div>
    @empty
        <span class="muted">Nothing to print.</span>
    @endforelse
    <small class="muted">Each part opens as a PDF in a new tab. Page numbers continue (for example “16 of {{ $total }}”). The ✓ shows after the PDF is made.</small>
</main>
</body>
</html>
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- routes/web.php
mkdir -p 'routes'
cat > 'routes/web.php' <<'DISPATCH_FILE_END_6'
<?php

use App\Http\Controllers\AiChatController;
use App\Http\Controllers\BoxPhotoController;
use App\Http\Controllers\DriverOfflineController;
use App\Http\Controllers\FuelController;
use App\Http\Controllers\InstallQrController;
use App\Http\Controllers\InvoiceController;
use App\Http\Controllers\LoadingListController;
use App\Http\Controllers\PwaController;
use App\Http\Controllers\TrackController;
use Illuminate\Foundation\Http\Middleware\ValidateCsrfToken;
use Illuminate\Foundation\Http\Middleware\VerifyCsrfToken;
use Illuminate\Support\Facades\Route;

// Printable delivery receipt. Only signed-in users (any panel) may print.
Route::get('/tripinv/{invoice}/printpdf', [InvoiceController::class, 'tripinvoice'])
    ->middleware('auth')
    ->whereNumber('invoice')
    ->name('invoicepdf');

// Several receipts at once (at most 15), one per page: /tripinv/print?ids=1,2,3
Route::get('/tripinv/print', [InvoiceController::class, 'bulk'])
    ->middleware('auth')
    ->name('invoicepdf.bulk');

// Install the Delivery panel as an app (PWA): manifest, icons, service worker and offline page.
Route::controller(PwaController::class)->group(function () {
    Route::get('/sw.js', 'serviceWorker')->name('pwa.sw');
    Route::get('/pwa/offline', 'offline')->name('pwa.offline');
    Route::get('/pwa/{panel}/manifest.webmanifest', 'manifest')->whereIn('panel', ['delivery', 'scan'])->name('pwa.manifest');
    Route::get('/pwa/{panel}/icon-{size}.png', 'icon')->whereIn('panel', ['delivery', 'scan'])->whereNumber('size')->name('pwa.icon');
    // Same files without a file ending: Plesk's nginx serves .js / .png / .webmanifest from disk
    // and never asks Laravel, so phones get a 404 and Android does not offer to install.
    Route::get('/pwa/sw', 'serviceWorker')->name('pwa.sw.plain');
    Route::get('/pwa/{panel}/manifest', 'manifest')->whereIn('panel', ['delivery', 'scan'])->name('pwa.manifest.plain');
    Route::get('/pwa/{panel}/icon/{size}', 'icon')->whereIn('panel', ['delivery', 'scan'])->whereNumber('size')->name('pwa.icon.plain');
});

Route::middleware('web')->group(function () {
    Route::get('/box-photos/{photo}.jpg', [BoxPhotoController::class, 'show'])->whereNumber('photo')->name('box-photos.show');
    Route::get('/box-photos/{photo}/download', [BoxPhotoController::class, 'download'])->whereNumber('photo')->name('box-photos.download');
});

// Driver app without signal: today's boxes for the phone, sending what was saved offline, and the offline page.
Route::middleware('web')->group(function () {
    Route::get('/delivery-offline/trip', [DriverOfflineController::class, 'trip'])->name('driver-offline.trip');
    Route::post('/delivery-offline/sync', [DriverOfflineController::class, 'sync'])->name('driver-offline.sync');
    Route::get('/delivery-offline', [DriverOfflineController::class, 'shell'])->name('driver-offline.shell');
});

// Customer chat: receivers ask about their own box (only while "Customer chat" is on in Admin → Settings → AI).
Route::middleware(['web', 'throttle:30,60'])->controller(AiChatController::class)->group(function () {
    Route::get('/ask-box', 'show')->name('ai-chat.show');
    Route::post('/ask-box', 'start')->name('ai-chat.start');
    Route::get('/ask-box/{token}', 'chat')->name('ai-chat.chat');
    Route::post('/ask-box/{token}', 'ask')->name('ai-chat.ask');
});

// Install QR codes for the phone apps (signed-in staff only): download, poster, stickers.
Route::middleware(['web', 'auth'])->controller(InstallQrController::class)->group(function () {
    Route::get('/install-qr/{app}.png', 'png')->whereIn('app', ['scan', 'driver'])->name('install-qr.png');
    Route::get('/install-qr/{app}/poster', 'poster')->whereIn('app', ['scan', 'driver'])->name('install-qr.poster');
    Route::get('/install-qr/{app}/stickers', 'stickers')->whereIn('app', ['scan', 'driver'])->name('install-qr.stickers');
});

// Part 97 (board 132c): warehouse transfer receipts in parts, and transfer lists
Route::middleware(['web', 'auth'])->get('/transfer-print/{trip}', [App\Http\Controllers\TransferPrintController::class, 'receipts'])
    ->whereNumber('trip')->name('transfer.print-receipts');
Route::middleware(['web', 'auth'])->get('/transfer-print/{trip}/choose', [App\Http\Controllers\TransferPrintController::class, 'choose'])
    ->whereNumber('trip')->name('transfer.print'); // Part 97e: the Print page in its own tab
Route::middleware(['web', 'auth'])->get('/transfer-lists', [App\Http\Controllers\TransferPrintController::class, 'lists'])->name('transfer.lists');

// Part 94 (board 130): a trip's receipts in load order, one part at a time (print limit); loading list as loaded (board 128).
Route::middleware(['web', 'auth'])->get('/trip-print/{trip}', [App\Http\Controllers\TripPrintController::class, 'receipts'])
    ->whereNumber('trip')->name('trip.print-receipts');
Route::middleware(['web', 'auth'])->get('/trip-loading/{trip}/as-loaded', [App\Http\Controllers\TripPrintController::class, 'loadedList'])
    ->whereNumber('trip')->name('trip.loading-list.as-loaded');

// Maps & routes: printed loading list of a trip (FRONT → MIDDLE → BACK).
Route::middleware(['web', 'auth'])->get('/trip-loading/{trip}', [LoadingListController::class, 'show'])
    ->whereNumber('trip')->name('trip.loading-list');

// Truck tracking: the Driver app sends locations during a trip; GPS trackers send to a secret link.
Route::middleware(['web', 'auth', 'throttle:240,1'])->post('/scan/box-photo', [App\Http\Controllers\ScanPhotoController::class, 'store'])->name('scan.box-photo');
Route::middleware(['web', 'auth', 'throttle:120,1'])->post('/delivery-track', [TrackController::class, 'driver'])->name('track.driver');
Route::middleware(['throttle:600,1'])->match(['get', 'post'], '/track/in/{token}', [TrackController::class, 'tracker'])
    ->withoutMiddleware([ValidateCsrfToken::class, VerifyCsrfToken::class, 'Illuminate\Foundation\Http\Middleware\PreventRequestForgery'])
    ->name('track.tracker');

// Part 47 · consolidator connectors call us (pull mode, hello). Signed with the pairing secret, no session.
Route::middleware(['throttle:240,1'])->prefix('api/connector/v1')->controller(App\Http\Controllers\ConnectorApiController::class)
    ->withoutMiddleware([ValidateCsrfToken::class, VerifyCsrfToken::class, 'Illuminate\Foundation\Http\Middleware\PreventRequestForgery'])
    ->group(function () {
        Route::get('/events', 'events')->name('connector-api.events');
        Route::post('/results', 'results')->name('connector-api.results');
        Route::get('/hello', 'hello')->name('connector-api.hello');
        Route::post('/explain', 'explain')->name('connector-api.explain');
    });

// Fuel › VAT: the month's fuel receipts for the accountant (signed-in staff, their own hub).
Route::get('/fuel/vat-export', [FuelController::class, 'vatExport'])->middleware(['web', 'auth'])->name('fuel.vat-export');
// Part 48 · Excel of section counts and hub counts
Route::get('/counts/export/{what}', [\App\Http\Controllers\CountExportController::class, 'download'])->middleware(['web', 'auth'])->whereIn('what', ['day', 'count', 'nowhere', 'hub', 'hubs'])->name('counts.export');

// Printable QR labels for the warehouse sections.
Route::get('/sections/labels', App\Http\Controllers\SectionLabelsController::class)->middleware(['web', 'auth'])->name('sections.labels');
// Part 89 (board 124): COMBO / SINGLE lane signs for the floor, and the combos of a container
Route::get('/sections/lane-signs', [App\Http\Controllers\LanesController::class, 'signs'])->middleware(['web', 'auth'])->name('sections.lane-signs');
Route::get('/containers/{container}/combos', [App\Http\Controllers\LanesController::class, 'combos'])->middleware(['web', 'auth'])->whereNumber('container')->name('containers.combos');

// Settings → Photo storage: open a copied photo (a temporary link to the bucket, or the file on this server).
Route::get('/photo-storage/open/{item}', function (int $item) {
    abort_unless(\Illuminate\Support\Facades\Auth::user()?->is_admin, 403);
    $i = \App\Models\Photos\PhotoTaskItem::findOrFail($item);
    $disk = str_starts_with($i->path, 'wms-v1/') ? 'old' : 'public';
    $key = $i->new_path ?: $i->path;
    $place = \App\Support\Photos\Storage\PhotoStore::placeOf($disk, $key);
    if ($place !== 'server') {
        return redirect()->away(\App\Support\Photos\Storage\PhotoStore::link($place, $key, 1));
    }

    return $i->source && is_file($i->source) ? response()->file($i->source) : abort(404);
})->name('photo-storage.open');

// Local only (PHOTOS_FAKE_BUCKETS=1): show a photo from a bucket that is a folder.
if (app()->environment('local') && env('PHOTOS_FAKE_BUCKETS')) {
    Route::get('/photo-storage/fake/{slot}/{key}', function (string $slot, string $key) {
        return response(\App\Support\Photos\Storage\PhotoStore::fs($slot)->get($key) ?? abort(404), 200, ['Content-Type' => 'image/jpeg']);
    })->where('key', '.*');
}

// Part 44: the signed delivery receipt, from the link in the receiver's SMS (no sign-in; the 10-letter code is the key).
Route::get('/r/{token}', function (string $token) {
    $s = \App\Models\DeliverySignature::where('token', strtolower($token))->firstOrFail();
    if (! $s->receipt_pdf || ! \Illuminate\Support\Facades\Storage::disk('public')->exists($s->receipt_pdf)) {
        \App\Support\Deliveries\SignedReceipt::make($s);
        $s->refresh();
    }
    if ($s->receipt_pdf && \Illuminate\Support\Facades\Storage::disk('public')->exists($s->receipt_pdf)) {
        return response(\Illuminate\Support\Facades\Storage::disk('public')->get($s->receipt_pdf), 200, [
            'Content-Type' => 'application/pdf',
            'Content-Disposition' => 'inline; filename="receipt-'.($s->tripinvoice?->invoice ?? $s->invoice_id).'.pdf"',
            'Cache-Control' => 'private, max-age=600',
            'X-Robots-Tag' => 'noindex',
        ]);
    }

    return response(\App\Support\Deliveries\SignedReceipt::html($s))->header('X-Robots-Tag', 'noindex');
})->where('token', '[A-Za-z0-9]{10}')->middleware('throttle:30,1')->name('signed-receipt');

// Part 51: a chat photo, only for the people who may see that chat (the file is on the photo disk: R2 when set up).
Route::middleware(['auth'])->get('/chat/photo/{message}/{n}', function (int $message, int $n) {
    $m = \App\Models\Chat\ChatMessage::with('thread')->findOrFail($message);
    abort_unless($m->thread && \App\Support\Chat\Chats::canSee(auth()->user(), $m->thread), 403);
    $path = ((array) $m->photos)[$n] ?? null;
    abort_unless($path && \Illuminate\Support\Facades\Storage::disk('box')->exists($path), 404);

    return response(\Illuminate\Support\Facades\Storage::disk('box')->get($path), 200, ['Content-Type' => 'image/jpeg', 'Cache-Control' => 'private, max-age=86400']);
})->whereNumber(['message', 'n'])->name('chat.photo');

// Part 52: the number on 💬 (Scan app and Driver app ask every 20 seconds); also marks the person online.
Route::middleware(['auth'])->get('/chat/unread', function () {
    $u = auth()->user();
    \App\Support\Chat\People::touch($u);

    return response()->json(['n' => \App\Support\Chat\Chats::ready() ? array_sum(\App\Support\Chat\Chats::unread($u)) : 0]);
})->name('chat.unread');
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- tests/Feature/TransfersPart97Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TransfersPart97Test.php' <<'DISPATCH_FILE_END_7'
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

    // Part 97e: the Print page in its own tab
    $this->get(route('transfer.print', ['trip' => $this->trip->id, 'order' => 'place']))->assertOk()
        ->assertSee('Print next part (Part 1 of')->assertSee('Transfer list')->assertSee('Only not received');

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
DISPATCH_FILE_END_7

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="TransfersPart97" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
