#!/usr/bin/env bash
#
# Dispatch System — Part 123: delivery trip Undo loaded
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part123-undo-loaded.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 7 files"

# ---------------------------------------------------------------- app/Filament/Company/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Company/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Company/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Company\Resources\Deliverylogs\RelationManagers;

use App\Filament\Actions\BulkPrintReceipts;
use App\Filament\Company\Pages\Routeinvoice;
use App\Filament\Exports\TripinvoiceExporter;
use App\Filament\Tables\DeliveryAttemptColumns;
use App\Filament\Tables\TripBoxes;
use App\Filament\Tables\TruckSpotColumn;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportAction;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Resources\RelationManagers\RelationManager;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\Summarizers\Count;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\Filter;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;

class TripinvoicesRelationManager extends RelationManager
{
    use \App\Filament\Tables\Concerns\HasTripLoadOrder; // Part 94 (board 130)

    protected static string $relationship = 'tripinvoices';

    protected static ?string $title = TripBoxes::TITLE;

    /** All / Loaded / Not loaded / Delivered / Problems (board 44b). */
    public function getTabs(): array
    {
        return TripBoxes::tabs('is_loaded_hub', fn () => Tripinvoice::query()->where('deliveryloghub_id', $this->ownerRecord->id));
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('invoice')
                    ->required()
                    ->maxLength(255),
            ]);
    }

    public function table(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query, $livewire) => \App\Filament\Tables\TripLoadOrder::apply($query->withCount(['deliveryAttempts', 'deliveryReversals'])->with([...DeliveryAttemptColumns::eagerLoad(), 'deliverylog', 'hubTrip', 'invdata.consolidator:id,code,company_name', 'invdata.routearea']), $livewire))
            //  ->poll('5s')
            // speed: the group checkbox uses the boxes on this page (no query per receiver)
            ->selectCurrentPageOnly()
            ->defaultGroup('invdata.receiver_name')
            ->groups([
                Group::make('invdata.receiver_name')
                    ->label('Receiver Name'),
                Group::make('invdata.boxtype')
                    ->label('Box Type'),
                Group::make('invdata.routearea.description')
                    ->label('Route Area'),
                Group::make('invdata.container.batch_no')
                    ->label('Batch No'),
                Group::make('invdata.receiver_barangay')
                    ->label('Barangay'),
                Group::make('invdata.receiver_city')
                    ->label('City'),
                Group::make('invdata.receiver_province')
                    ->label('Province'),
            ])
            ->recordTitleAttribute('id')
            ->deferLoading()
            ->query(
                Tripinvoice::query()
                    ->where('deliveryloghub_id', $this->ownerRecord->id)
                    ->with(['invdata', 'invoice', 'deliverylog', 'logistichub', 'route'])  // ✅ moved inside query()
            )
            ->paginated([10, 25, 50])        // ✅ v5 uses paginated() not paginationPageOptions()
            ->defaultPaginationPageOption(10) //

            ->columns([
                TruckSpotColumn::make(),
                \App\Filament\Tables\TripLoadOrder::column(),
                TextColumn::make('company')
                    ->label('Company')
                    ->getStateUsing(function ($record) {
                        return Consolidator::nameForCode($record->invdata->location_code);
                        // return $record->invdata;
                    }),
                TextColumn::make('deliveryloghub_id')
                    ->label('Trip Number')
                    ->getStateUsing(function ($record) {
                        return $record->hubTrip?->trip_number; // eager-loaded (was one query per box)
                    })
                    ->searchable(),
                TextColumn::make('invdata.invoice')
                    ->sortable()
                    ->searchable(isIndividual: true)
                    ->label('Invoice No'),
                DeliveryAttemptColumns::column(),
                TextColumn::make('invdata.container.batch_no')
                    ->label('Batch No')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invdata.container.batch_year')
                    ->label('Batch Year')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invdata.receiver_name')
                    ->label('Receiver'),
                TextColumn::make('invdata.receiver_address')
                    ->label('Address'),
                TextColumn::make('invdata.receiver_province')
                    ->sortable()
                    ->label('Province'),
                TextColumn::make('invdata.receiver_city')
                    ->label('City/Municipality'),
                TextColumn::make('invdata.receiver_barangay')
                    ->label('Barangay'),
                TextColumn::make('invdata.boxtype')
                    ->label('Box Type'),
                TextColumn::make('invdata.routearea.description')
                    ->label('Route Area'),
                IconColumn::make('is_loaded_hub')
                    ->label('Loaded')
                    ->color(fn (bool $state) => $state ? 'success' : 'danger')
                    ->icon(fn (bool $state) => match ($state) {
                        true => 'heroicon-o-check-circle',
                        false => 'heroicon-o-x-circle',
                    }),

            ])
            ->filters([

                Filter::make('is_loaded')
                    ->label('Not Loaded')
                    ->toggle()
                    ->query(fn (Builder $query): Builder => $query->where('is_loaded', false)),
                SelectFilter::make('company')
                    ->label('Company')
                    ->multiple()
                    ->searchable()
                    ->options(
                        Consolidator::orderBy('company_name')
                            ->pluck('company_name', 'code')
                    )
                    ->query(function ($query, array $data) {
                        if (! $data['values']) {
                            return;
                        }

                        $query->whereHas('invoice', function ($q) use ($data) {
                            $q->whereIn('location_code', $data['values']);
                        });
                    }),

            ])->deferFilters(false)
            ->headerActions([
                // Part 123 (board 155): loaded boxes back to not loaded; they stay on the trip
                Action::make('undoAllLoaded')
                    ->label(fn ($livewire) => '↺ Undo all loaded · '.\App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()))
                    ->color('warning')
                    ->visible(fn ($livewire) => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($livewire->getOwnerRecord()) && \App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()) > 0)
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Set '.\App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()).' boxes back to not loaded on '.$livewire->getOwnerRecord()->trip_number.'?')
                    ->modalDescription('They stay on the trip. You can then scan them again, or Remove / Move them.')
                    ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                    ->modalSubmitActionLabel('Undo loaded')
                    ->action(function (array $data, $livewire) {
                        $trip = $livewire->getOwnerRecord();
                        $n = \App\Support\Trips\UndoLoaded::undo($trip, \App\Support\Trips\UndoLoaded::query($trip)->pluck('id'), Auth::user(), $data['reason']);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' back to not loaded')->success()->send();
                    }),
                \App\Filament\Tables\TripLoadOrder::menu(),
                \App\Filament\Tables\TripLoadOrder::printAction(),
                Action::make('Assign Invoice')
                    ->label('+ Assign invoice')->color('warning')
                    ->url(fn ($livewire) => Routeinvoice::getUrl(['ownerRecord' => $livewire->ownerRecord->getKey()])),
                ExportAction::make()
                    ->label('Export')
                    ->exporter(TripinvoiceExporter::class)
                    ->color('info')
                    ->icon('heroicon-o-arrow-down-tray'),

            ])
            ->recordActions([
                ActionGroup::make([
                    // Part 123 (board 155)
                    Action::make('undoLoaded')
                        ->label('↺ Undo loaded')
                        ->icon('heroicon-o-arrow-uturn-left')
                        ->color('warning')
                        ->visible(fn (Model $record) => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($this->getOwnerRecord()) && \App\Support\Trips\UndoLoaded::can($record, $this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading('Set this box back to not loaded?')
                        ->modalDescription('It stays on the trip.')
                        ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                        ->action(function (array $data, Model $record) {
                            \App\Support\Trips\UndoLoaded::undo($this->getOwnerRecord(), [$record], Auth::user(), $data['reason']);
                            Notification::make()->title('Back to not loaded')->success()->send();
                        }),
                    DeliveryAttemptColumns::action(),
                    DeliveryAttemptColumns::undoAction(),
                    // Print Function
                    Action::make('Print')
                        ->label('Print')
                        ->color('primary')
                        ->icon('heroicon-o-printer')
                        ->url(fn (Model $record) => route('invoicepdf', $record->invoice_id))
                        ->openUrlInNewTab(),
                    // Export Function

                    // Action::make('Export')
                    // ->label('Export')
                    //  ->requiresConfirmation()

                    // Delete function
                    Action::make('Delete')
                        ->before(function ($record) {
                            //  dd($record);
                            $record->update([
                                'hub_assigned' => 0,
                                'deliveryloghub_id' => null,
                                'is_loaded_hub' => 0,
                            ]);
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),

                ]),

            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkPrintReceipts::make(),
                TripBoxes::priority(true),
                TripBoxes::priority(false),
                BulkActionGroup::make([
                    // Part 123 (board 155)
                    BulkAction::make('undoLoadedSelected')
                        ->label('↺ Undo loaded (selected)')
                        ->icon('heroicon-o-arrow-uturn-left')
                        ->color('warning')
                        ->visible(fn () => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalDescription('They stay on the trip. Delivered boxes are skipped.')
                        ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                        ->action(function (array $data, $records) {
                            $n = \App\Support\Trips\UndoLoaded::undo($this->getOwnerRecord(), $records, Auth::user(), $data['reason']);
                            Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' back to not loaded')->success()->send();
                        }),
                    BulkAction::make('delete')
                        ->label('Remove ')
                        ->action(function ($records) {

                            // dump($records);
                            foreach ($records as $record) {
                                Tripinvoice::find($record->id)?->update([
                                    'hub_assigned' => 0,
                                    'deliveryloghub_id' => null,
                                    'is_loaded_hub' => 0,
                                ]);
                            }
                            Notification::make()
                                ->title('Invoice removed successfully')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),
                    BulkAction::make('Return')
                        ->label('Return')
                        ->icon(Heroicon::Backward)
                        ->action(function ($records) {

                            foreach ($records as $record) {
                                Invoice::find($record->invoice_id)?->update([
                                    'is_returned' => 1,
                                    //     'is_assigned' => 0,
                                ]);
                                Tripinvoice::find($record->id)?->update([

                                    'hub_assigned' => 0,
                                    'deliveryloghub_id' => null,
                                    'is_loaded_hub' => 0,

                                ]);
                                //  $record->delete();
                            }
                            Notification::make()
                                ->title('Invoice returned successfully')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    // BulkAction::make('Loaded')
                    //     ->color('success')
                    //     ->label('Mark as Loaded')
                    //     ->icon(Heroicon::Truck)
                    //     ->action(function ($records) {
                    //         foreach ($records as $record) {
                    //             $record->update([
                    //                 'is_loaded' => 1,
                    //             ]);
                    //         }
                    //         Notification::make()
                    //             ->title('Invoice Loaded successfully')
                    //             ->success()
                    //             ->send();

                    //         $tripcount = Tripinvoice::where('deliverylog_id', $record->deliverylog_id)->count();
                    //         $totalloaded = Tripinvoice::where('deliverylog_id', $record->deliverylog_id)->where('is_loaded', true)->count();
                    //         if ($totalloaded > 0) {
                    //             if ($tripcount == $totalloaded) {
                    //                 $Deliverydata = Deliverylog::find($record->deliverylog_id);
                    //                 $Deliverydata->truck->update([
                    //                     'is_assigned' => true,
                    //                 ]);
                    //                 $Deliverydata->update([
                    //                     'is_current' => true,

                    //                 ]);
                    //             }
                    //         }
                    //     })

                ]),
            ]);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Filament\Resources\Deliverylogs\RelationManagers;

use App\Filament\Actions\BulkPrintReceipts;
use App\Filament\Exports\TripinvoiceExporter;
use App\Filament\Pages\Routeinvoice;
use App\Filament\Tables\DeliveryAttemptColumns;
use App\Filament\Tables\TripBoxes;
use App\Filament\Tables\TruckSpotColumn;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Services\TripAssignment;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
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
use Filament\Tables\Filters\Filter;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

class TripinvoicesRelationManager extends RelationManager
{
    use \App\Filament\Tables\Concerns\HasTripLoadOrder; // Part 94 (board 130)

    protected static string $relationship = 'tripinvoices';

    protected static ?string $title = TripBoxes::TITLE;

    /** All / Loaded / Not loaded / Delivered / Problems (board 44b). */
    public function getTabs(): array
    {
        return TripBoxes::tabs('is_loaded', fn () => $this->getRelationship()->getQuery());
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('trip_number')
                    ->required()
                    ->maxLength(255),
            ]);
    }

    public function table(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query, $livewire) => \App\Filament\Tables\TripLoadOrder::apply($query->withCount(['deliveryAttempts', 'deliveryReversals'])->with([...DeliveryAttemptColumns::eagerLoad(), 'invdata.consolidator:id,code,company_name', 'invdata.routearea', 'invdata.container', 'invoiceissue.boxissue', 'deliverylog']), $livewire))
            // speed: the group checkbox uses the boxes on this page (no query per receiver)
            ->selectCurrentPageOnly()
            ->defaultGroup('invdata.receiver_name')
            ->groups([
                Group::make('invdata.receiver_name')
                    ->label('Receiver Name'),
                Group::make('invdata.boxtype')
                    ->label('Box Type'),
                Group::make('invdata.routearea.description')
                    ->label('Route Area'),
                Group::make('invdata.container.batch_no')
                    ->label('Batch No'),
                Group::make('invdata.receiver_barangay')
                    ->label('Barangay'),
                Group::make('invdata.receiver_city')
                    ->label('City'),
                Group::make('invdata.receiver_province')
                    ->label('Province'),

            ])
            ->collapsedGroupsByDefault()
            // ->poll('5s')
            ->deferLoading()
            ->recordTitleAttribute('id')
            ->columns([
                TruckSpotColumn::make(),
                \App\Filament\Tables\TripLoadOrder::column(),
                TextColumn::make('invdata.consolidator.company_name')
                    ->label('Company'),
                TextColumn::make('deliverylog.trip_number')
                    ->label('Trip Number'),
                //  ->searchable(),
                TextColumn::make('invdata.invoice')
                    ->sortable()
                    ->searchable(isIndividual: true, isGlobal: false)
                    ->label('Invoice No.'),
                DeliveryAttemptColumns::column(),
                TextColumn::make('problem')
                    ->badge()
                    ->color('danger')
                    ->label('Problem')
                    ->getStateUsing(fn ($record) => $record->invoiceissue->pluck('boxissue.issue_type')->filter()->unique()->join(', ') ?: null),
                IconColumn::make('invdata.is_resolved')
                    ->label('Resolved')
                    ->icon(fn ($state) => $state ? 'heroicon-o-check-circle' : null)
                    ->color('success'),
                TextColumn::make('invdata.batchno')
                    ->label('Batch No')
                    ->sortable(),
                TextColumn::make('invdata.is_priority')
                    ->label('Priority')
                    // ->badge()
                    ->formatStateUsing(fn ($state) => $state ? 'PRIORITY' : null)
                    ->color(fn ($state) => $state ? 'success' : null),
                TextColumn::make('invdata.container.batch_year')
                    ->label('Batch Year')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invdata.sender_name')
                    ->sortable()
                    ->label('Sender'),
                TextColumn::make('invdata.receiver_name')
                    ->sortable()
                    ->label('Receiver'),
                TextColumn::make('invdata.receiver_address')
                    ->label('Address'),
                TextColumn::make('invdata.receiver_province')
                    ->sortable()
                    //   ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Province'),
                TextColumn::make('invdata.receiver_city')
                    //     ->toggleable(isToggledHiddenByDefault: true)
                    ->label('City/Municipality'),
                TextColumn::make('invdata.receiver_barangay')
                    //        ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Barangay'),
                TextColumn::make('invdata.boxtype')
                    ->label('Box Type'),
                // TextColumn::make('invoice.routearea.description')
                //     ->label('Route Area'),
                IconColumn::make('is_loaded')
                    ->label('Loaded')
                    ->color(fn (bool $state) => $state ? 'success' : 'danger')
                    ->icon(fn (bool $state) => match ($state) {
                        true => 'heroicon-o-check-circle',
                        false => 'heroicon-o-x-circle',
                    }),

            ])->searchDebounce('800ms') // Part 80: was searchOnBlur, where Enter did not search
            ->persistSearchInSession()
            ->persistColumnSearchesInSession()
            ->filters([

                Filter::make('is_loaded')
                    ->label('Not Loaded')
                    ->toggle()
                    ->query(fn (Builder $query): Builder => $query->where('is_loaded', false)),
                SelectFilter::make('company')
                    ->label('Company')
                    ->multiple()
                    //  ->searchable()
                    ->options(
                        Consolidator::orderBy('company_name')
                            ->pluck('company_name', 'code')
                    )
                    ->query(function ($query, array $data) {
                        if (! $data['values']) {
                            return;
                        }

                        $query->whereHas('invoice', function ($q) use ($data) {
                            $q->whereIn('location_code', $data['values']);
                        });
                    }),

            ])->deferFilters(false)
            ->headerActions([
                // Part 123 (board 155): loaded boxes back to not loaded; they stay on the trip
                Action::make('undoAllLoaded')
                    ->label(fn ($livewire) => '↺ Undo all loaded · '.\App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()))
                    ->color('warning')
                    ->visible(fn ($livewire) => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($livewire->getOwnerRecord()) && \App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()) > 0)
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Set '.\App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()).' boxes back to not loaded on '.$livewire->getOwnerRecord()->trip_number.'?')
                    ->modalDescription('They stay on the trip. You can then scan them again, or Remove / Move them.')
                    ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                    ->modalSubmitActionLabel('Undo loaded')
                    ->action(function (array $data, $livewire) {
                        $trip = $livewire->getOwnerRecord();
                        $n = \App\Support\Trips\UndoLoaded::undo($trip, \App\Support\Trips\UndoLoaded::query($trip)->pluck('id'), Auth::user(), $data['reason']);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' back to not loaded')->success()->send();
                    }),
                \App\Filament\Tables\TripLoadOrder::menu(),
                \App\Filament\Tables\TripLoadOrder::printAction(),
                Action::make('Assign Invoice')
                    ->label('+ Assign invoice')->color('warning')
                    ->url(fn ($livewire) => Routeinvoice::getUrl(['ownerRecord' => $livewire->ownerRecord->getKey()])),
                ExportAction::make()
                    ->label('Export')
                    ->exporter(TripinvoiceExporter::class)
                    ->color('info')
                    ->icon('heroicon-o-arrow-down-tray'),

            ])
            ->recordActions([
                ActionGroup::make([
                    // Part 123 (board 155)
                    Action::make('undoLoaded')
                        ->label('↺ Undo loaded')
                        ->icon('heroicon-o-arrow-uturn-left')
                        ->color('warning')
                        ->visible(fn (Model $record) => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($this->getOwnerRecord()) && \App\Support\Trips\UndoLoaded::can($record, $this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading('Set this box back to not loaded?')
                        ->modalDescription('It stays on the trip.')
                        ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                        ->action(function (array $data, Model $record) {
                            \App\Support\Trips\UndoLoaded::undo($this->getOwnerRecord(), [$record], Auth::user(), $data['reason']);
                            Notification::make()->title('Back to not loaded')->success()->send();
                        }),
                    DeliveryAttemptColumns::action(),
                    DeliveryAttemptColumns::undoAction(),
                    // Print Function
                    Action::make('Priority')
                        ->label('Mark as Priority')
                        ->color('warning')
                        ->icon(Heroicon::ExclamationTriangle)
                        ->action(function ($record) {
                            $record->invoice()->update([
                                'is_priority' => true,
                            ]);
                            Notification::make()
                                ->title('Invoice marked as priority')
                                ->success()
                                ->send();
                        }),
                    Action::make('Unpriority')
                        ->label('Mark as Unpriority')
                        ->color('danger')
                        ->icon(Heroicon::ExclamationTriangle)
                        ->action(function ($record) {
                            $record->invoice()->update([
                                'is_priority' => false,
                            ]);
                            Notification::make()
                                ->title('Invoice marked as unpriority')
                                ->success()
                                ->send();
                        }),
                    Action::make('Print')
                        ->label('Print')
                        ->color('primary')
                        ->icon('heroicon-o-printer')
                        ->url(fn (Model $record) => route('invoicepdf', $record->invoice_id))
                        ->openUrlInNewTab(),
                    Action::make('Delete')
                        ->label('Remove')
                        ->action(function (Tripinvoice $record): void {
                            try {
                                app(TripAssignment::class)->removeFromDeliveryTrip($record);
                            } catch (\DomainException $exception) {
                                Notification::make()->title($exception->getMessage())->danger()->send();

                                return;
                            }

                            Notification::make()->title('Invoice removed from the trip')->success()->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),

                ]),

            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkPrintReceipts::make(),
                TripBoxes::priority(true),
                TripBoxes::priority(false),
                BulkActionGroup::make([
                    // Part 123 (board 155)
                    BulkAction::make('undoLoadedSelected')
                        ->label('↺ Undo loaded (selected)')
                        ->icon('heroicon-o-arrow-uturn-left')
                        ->color('warning')
                        ->visible(fn () => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalDescription('They stay on the trip. Delivered boxes are skipped.')
                        ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                        ->action(function (array $data, $records) {
                            $n = \App\Support\Trips\UndoLoaded::undo($this->getOwnerRecord(), $records, Auth::user(), $data['reason']);
                            Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' back to not loaded')->success()->send();
                        }),
                    BulkAction::make('delete')
                        ->label('Remove ')
                        ->action(function ($records) {
                            try {
                                foreach ($records as $record) {
                                    app(TripAssignment::class)->removeFromDeliveryTrip($record, returned: false);
                                }
                            } catch (\DomainException $exception) {
                                Notification::make()->title($exception->getMessage())->danger()->send();

                                return;
                            }

                            Notification::make()
                                ->title('Invoices removed from the trip')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),
                    BulkAction::make('Return')
                        ->label('Return')
                        ->icon(Heroicon::Backward)
                        ->action(function ($records) {
                            try {
                                foreach ($records as $record) {
                                    app(TripAssignment::class)->removeFromDeliveryTrip($record, returned: true);
                                }
                            } catch (\DomainException $exception) {
                                Notification::make()->title($exception->getMessage())->danger()->send();

                                return;
                            }

                            Notification::make()
                                ->title('Invoices marked as returned')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    BulkAction::make('Move')
                        ->label('Move to Another Trip')
                        ->icon(Heroicon::ArrowRight)
                        ->color('info')
                        ->schema([
                            Select::make('deliverylog_id')
                                ->label('Select Target Trip')
                                ->searchable()
                                ->options(function () {
                                    return Deliverylog::where('is_active', true)
                                        ->where('logistichub_id', Auth::user()->logistichub_id)
                                        ->get()
                                        ->mapWithKeys(function ($record) {
                                            //    dd($record->logistichub->hub_name);
                                            $assignTo = $record->assigned_to ?? 'N/A';
                                            $going_to = Logistichub::where('id', $assignTo)->value('hub_name') ?? 'N/A';

                                            return [
                                                $record->id => "{$record->trip_number} | {$going_to}",
                                            ];
                                        });
                                })
                                ->required(),

                        ])
                        ->action(function (Collection $records, array $data) {

                            $deliverylogdata = Deliverylog::find($data['deliverylog_id']);
                            if ($this->ownerRecord->assigned_to == $deliverylogdata->assigned_to) {
                                foreach ($records as $record) {
                                    $record->update([
                                        'deliverylog_id' => $data['deliverylog_id'],
                                    ]);
                                }
                                Notification::make()
                                    ->title('Invoices moved successfully')
                                    ->success()
                                    ->send();
                            } else {
                                Notification::make()
                                    ->title('Cannot move invoices to a trip assigned to a different Hub')
                                    ->danger()
                                    ->send();
                            }
                            //   $recordIds = $records->pluck('id')->toArray();

                            // Redirect to the move page with the selected record IDs
                            //  redirect()->route('filament.pages.movetripinvoice', ['recordIds' => implode(',', $recordIds)]);
                        }),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Shared/Trips/TripRulesPage.php
mkdir -p 'app/Filament/Shared/Trips'
cat > 'app/Filament/Shared/Trips/TripRulesPage.php' <<'DISPATCH_FILE_END_2'
<?php

namespace App\Filament\Shared\Trips;

use App\Support\Trips\TripRules;
use Filament\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/** Settings → Trip rules: who can bypass each rule, and the reasons the crew picks from. */
class TripRulesPage extends Page
{
    protected string $view = 'filament.trips.rules';

    protected static ?string $slug = 'trip-rules';

    protected static ?string $title = 'Trip rules';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-scale';

    public string $newReason = '';

    public static function canAccess(): bool
    {
        return TripRules::ready() && TripRules::isOffice(Auth::user());
    }

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    public function setLevel(string $rule, string $level): void
    {
        TripRules::setLevel($rule, $level);
    }

    /** Part 122 (board 154) */
    public function setMarkLoaded(string $level): void
    {
        \App\Support\Transfers\MarkLoaded::setLevel($level);
    }

    /** Part 123 (board 155) */
    public function setUndoLoaded(string $level): void
    {
        \App\Support\Trips\UndoLoaded::setLevel($level);
    }

    public function toggleAutoLock(): void
    {
        \App\Support\Trips\TripLock::setAutoOnTake(! \App\Support\Trips\TripLock::autoOnTake());
    }

    public function addReason(): void
    {
        if (trim($this->newReason) !== '') {
            TripRules::setReasons(array_merge(TripRules::reasons(), [$this->newReason]));
            $this->newReason = '';
        }
    }

    public function removeReason(int $i): void
    {
        $r = TripRules::reasons();
        unset($r[$i]);
        TripRules::setReasons($r ?: TripRules::DEFAULT_REASONS);
    }

    protected function getViewData(): array
    {
        return [
            'rules' => collect(TripRules::RULES)->map(fn ($r, $k) => ['key' => $k, 'title' => $r[0], 'sub' => $r[1], 'level' => TripRules::level($k)]),
            'levels' => TripRules::LEVELS, 'reasons' => TripRules::reasons(), 'autoLock' => \App\Support\Trips\TripLock::autoOnTake(),
            'markLoaded' => \App\Support\Transfers\MarkLoaded::level(), 'undoLoaded' => \App\Support\Trips\UndoLoaded::level(), 'markLevels' => \App\Support\Transfers\MarkLoaded::LEVELS,
        ];
    }
}
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Warehouse\Resources\Deliverylogs\RelationManagers;

use App\Filament\Actions\BulkPrintReceipts;
use App\Filament\Exports\TripinvoiceExporter;
use App\Filament\Tables\DeliveryAttemptColumns;
use App\Filament\Tables\TripBoxes;
use App\Filament\Tables\TruckSpotColumn;
use App\Filament\Warehouse\Pages\Hubroute;
use App\Models\Consolidator;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Services\TripAssignment;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportAction;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Resources\RelationManagers\RelationManager;
use Filament\Schemas\Schema;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\IconColumn;
use Filament\Tables\Columns\Summarizers\Count;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\Filter;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Grouping\Group;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Database\Eloquent\Model;
use Illuminate\Support\Facades\Auth;

class TripinvoicesRelationManager extends RelationManager
{
    use \App\Filament\Tables\Concerns\HasTripLoadOrder; // Part 94 (board 130)

    protected static string $relationship = 'tripinvoices';

    protected static ?string $title = TripBoxes::TITLE;

    /** All / Loaded / Not loaded / Delivered / Problems (board 44b). */
    public function getTabs(): array
    {
        return TripBoxes::tabs('is_loaded', fn () => $this->getRelationship()->getQuery());
    }

    public function form(Schema $schema): Schema
    {
        return $schema
            ->components([
                TextInput::make('trip_number')
                    ->required()
                    ->maxLength(255),
            ]);
    }

    public function table(Table $table): Table
    {
        return $table
            ->modifyQueryUsing(fn (Builder $query, $livewire) => \App\Filament\Tables\TripLoadOrder::apply($query->withCount(['deliveryAttempts', 'deliveryReversals'])->with([...DeliveryAttemptColumns::eagerLoad(), 'invdata.consolidator:id,code,company_name', 'invdata.routearea', 'invdata.container', 'invoiceissue.boxissue', 'deliverylog']), $livewire))
            // speed: the group checkbox uses the boxes on this page (no query per receiver)
            ->selectCurrentPageOnly()
            ->defaultGroup('invdata.receiver_name')
            ->groups([
                Group::make('invdata.receiver_name')
                    ->label('Receiver Name'),
                Group::make('invdata.boxtype')
                    ->label('Box Type'),
                Group::make('invdata.routearea.description')
                    ->label('Route Area'),
                Group::make('invdata.container.batch_no')
                    ->label('Batch No'),
                Group::make('invdata.receiver_barangay')
                    ->label('Barangay'),
                Group::make('invdata.receiver_city')
                    ->label('City'),
                Group::make('invdata.receiver_province')
                    ->label('Province'),

            ])
            ->collapsedGroupsByDefault()
            // ->poll('5s')
            ->deferLoading()
            ->recordTitleAttribute('id')
            ->columns([
                TruckSpotColumn::make(),
                \App\Filament\Tables\TripLoadOrder::column(),
                TextColumn::make('invdata.consolidator.company_name')
                    ->label('Company'),
                TextColumn::make('deliverylog.trip_number')
                    ->label('Trip Number'),
                //  ->searchable(),
                TextColumn::make('invdata.invoice')
                    ->sortable()
                    ->searchable(isIndividual: true, isGlobal: false)
                    ->label('Invoice No.'),
                DeliveryAttemptColumns::column(),
                TextColumn::make('problem')
                    ->badge()
                    ->color('danger')
                    ->label('Problem')
                    ->getStateUsing(fn ($record) => $record->invoiceissue->pluck('boxissue.issue_type')->filter()->unique()->join(', ') ?: null),
                IconColumn::make('invdata.is_resolved')
                    ->label('Resolved')
                    ->icon(fn ($state) => $state ? 'heroicon-o-check-circle' : null)
                    ->color('success'),
                TextColumn::make('invdata.batchno')
                    ->label('Batch No')
                    ->sortable(),
                TextColumn::make('invdata.is_priority')
                    ->label('Priority')
                    // ->badge()
                    ->formatStateUsing(fn ($state) => $state ? 'PRIORITY' : null)
                    ->color(fn ($state) => $state ? 'success' : null),
                TextColumn::make('invdata.container.batch_year')
                    ->label('Batch Year')
                    ->toggleable(isToggledHiddenByDefault: true),
                TextColumn::make('invdata.sender_name')
                    ->sortable()
                    ->label('Sender'),
                TextColumn::make('invdata.receiver_name')
                    ->sortable()
                    ->label('Receiver'),
                TextColumn::make('invdata.receiver_address')
                    ->label('Address'),
                TextColumn::make('invdata.receiver_province')
                    ->sortable()
                    //   ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Province'),
                TextColumn::make('invdata.receiver_city')
                    //     ->toggleable(isToggledHiddenByDefault: true)
                    ->label('City/Municipality'),
                TextColumn::make('invdata.receiver_barangay')
                    //        ->toggleable(isToggledHiddenByDefault: true)
                    ->label('Barangay'),
                TextColumn::make('invdata.boxtype')
                    ->label('Box Type'),
                // TextColumn::make('invoice.routearea.description')
                //     ->label('Route Area'),
                IconColumn::make('is_loaded')
                    ->label('Loaded')
                    ->color(fn (bool $state) => $state ? 'success' : 'danger')
                    ->icon(fn (bool $state) => match ($state) {
                        true => 'heroicon-o-check-circle',
                        false => 'heroicon-o-x-circle',
                    }),

            ])->searchDebounce('800ms') // Part 80: was searchOnBlur, where Enter did not search
            ->persistSearchInSession()
            ->persistColumnSearchesInSession()
            ->filters([

                Filter::make('is_loaded')
                    ->label('Not Loaded')
                    ->toggle()
                    ->query(fn (Builder $query): Builder => $query->where('is_loaded', false)),
                SelectFilter::make('company')
                    ->label('Company')
                    ->multiple()
                    //  ->searchable()
                    ->options(
                        Consolidator::orderBy('company_name')
                            ->pluck('company_name', 'code')
                    )
                    ->query(function ($query, array $data) {
                        if (! $data['values']) {
                            return;
                        }

                        $query->whereHas('invoice', function ($q) use ($data) {
                            $q->whereIn('location_code', $data['values']);
                        });
                    }),

            ])->deferFilters(false)
            ->headerActions([
                // Part 123 (board 155): loaded boxes back to not loaded; they stay on the trip
                Action::make('undoAllLoaded')
                    ->label(fn ($livewire) => '↺ Undo all loaded · '.\App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()))
                    ->color('warning')
                    ->visible(fn ($livewire) => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($livewire->getOwnerRecord()) && \App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()) > 0)
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Set '.\App\Support\Trips\UndoLoaded::count($livewire->getOwnerRecord()).' boxes back to not loaded on '.$livewire->getOwnerRecord()->trip_number.'?')
                    ->modalDescription('They stay on the trip. You can then scan them again, or Remove / Move them.')
                    ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                    ->modalSubmitActionLabel('Undo loaded')
                    ->action(function (array $data, $livewire) {
                        $trip = $livewire->getOwnerRecord();
                        $n = \App\Support\Trips\UndoLoaded::undo($trip, \App\Support\Trips\UndoLoaded::query($trip)->pluck('id'), Auth::user(), $data['reason']);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' back to not loaded')->success()->send();
                    }),
                \App\Filament\Tables\TripLoadOrder::menu(),
                \App\Filament\Tables\TripLoadOrder::printAction(),
                Action::make('Assign Invoice')
                    ->label('+ Assign invoice')->color('warning')
                    ->url(fn ($livewire) => Hubroute::getUrl(['ownerRecord' => $livewire->ownerRecord->getKey()])),
                ExportAction::make()
                    ->label('Export')
                    ->exporter(TripinvoiceExporter::class)
                    ->color('info')
                    ->icon('heroicon-o-arrow-down-tray'),

            ])
            ->recordActions([
                ActionGroup::make([
                    // Part 123 (board 155)
                    Action::make('undoLoaded')
                        ->label('↺ Undo loaded')
                        ->icon('heroicon-o-arrow-uturn-left')
                        ->color('warning')
                        ->visible(fn (Model $record) => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($this->getOwnerRecord()) && \App\Support\Trips\UndoLoaded::can($record, $this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading('Set this box back to not loaded?')
                        ->modalDescription('It stays on the trip.')
                        ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                        ->action(function (array $data, Model $record) {
                            \App\Support\Trips\UndoLoaded::undo($this->getOwnerRecord(), [$record], Auth::user(), $data['reason']);
                            Notification::make()->title('Back to not loaded')->success()->send();
                        }),
                    DeliveryAttemptColumns::action(),
                    DeliveryAttemptColumns::undoAction(),
                    // Print Function
                    Action::make('Priority')
                        ->label('Mark as Priority')
                        ->color('warning')
                        ->icon(Heroicon::ExclamationTriangle)
                        ->action(function ($record) {
                            $record->invoice()->update([
                                'is_priority' => true,
                            ]);
                            Notification::make()
                                ->title('Invoice marked as priority')
                                ->success()
                                ->send();
                        }),
                    Action::make('Unpriority')
                        ->label('Mark as Unpriority')
                        ->color('danger')
                        ->icon(Heroicon::ExclamationTriangle)
                        ->action(function ($record) {
                            $record->invoice()->update([
                                'is_priority' => false,
                            ]);
                            Notification::make()
                                ->title('Invoice marked as unpriority')
                                ->success()
                                ->send();
                        }),
                    Action::make('Print')
                        ->label('Print')
                        ->color('primary')
                        ->icon('heroicon-o-printer')
                        ->url(fn (Model $record) => route('invoicepdf', $record->invoice_id))
                        ->openUrlInNewTab(),
                    Action::make('Delete')
                        ->label('Remove')
                        ->action(function (Tripinvoice $record): void {
                            try {
                                app(TripAssignment::class)->removeFromDeliveryTrip($record);
                            } catch (\DomainException $exception) {
                                Notification::make()->title($exception->getMessage())->danger()->send();

                                return;
                            }

                            Notification::make()->title('Invoice removed from the trip')->success()->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),

                ]),

            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkPrintReceipts::make(),
                TripBoxes::priority(true),
                TripBoxes::priority(false),
                BulkActionGroup::make([
                    // Part 123 (board 155)
                    BulkAction::make('undoLoadedSelected')
                        ->label('↺ Undo loaded (selected)')
                        ->icon('heroicon-o-arrow-uturn-left')
                        ->color('warning')
                        ->visible(fn () => \App\Support\Trips\UndoLoaded::allowed(Auth::user()) && \App\Support\Trips\UndoLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalDescription('They stay on the trip. Delivered boxes are skipped.')
                        ->schema([\Filament\Forms\Components\Textarea::make('reason')->label('Reason')->required()->maxLength(200)->rows(2)->placeholder('Wrong truck, unloaded back to the warehouse')])
                        ->action(function (array $data, $records) {
                            $n = \App\Support\Trips\UndoLoaded::undo($this->getOwnerRecord(), $records, Auth::user(), $data['reason']);
                            Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' back to not loaded')->success()->send();
                        }),
                    // BulkAction::make('update_status')
                    //     ->label('Update Status')
                    //                         ->icon(Heroicon::DocumentArrowDown)
                    //                         ->action(function (Collection $records): void {
                    //                             // Transform records to array (only needed fields)
                    //                            // dd($records);
                    //                             $data = $records->map(function ($record) {
                    //                                 return [
                    //                                     'invoice' => $record->invoice,
                    //                                 ];
                    //                             })->toArray();

                    //                             // Send DELETE request
                    //                             // $response = Http::delete('https://apiconnector.test/api/status', [
                    //                             //     'records' => $data
                    //                             // ]);
                    //                             $response = Http::send('DELETE', 'https://apiconnector.test/api/status', [
                    //     'json' => [
                    //         'records' => $data
                    //     ]
                    // ]);
                    //                 //            dump($data);
                    //                             // Debug response if needed
                    //                             if ($response->failed()) {
                    //                                 dd($response->body());
                    //                             }

                    //                             // Optional success feedback
                    //                             Notification::make()
                    //                                 ->title('Status updated successfully')
                    //                                 ->success()
                    //                                 ->send();
                    //                         }),
                    BulkAction::make('delete')
                        ->label('Remove ')
                        ->action(function ($records) {
                            try {
                                foreach ($records as $record) {
                                    app(TripAssignment::class)->removeFromDeliveryTrip($record, returned: false);
                                }
                            } catch (\DomainException $exception) {
                                Notification::make()->title($exception->getMessage())->danger()->send();

                                return;
                            }

                            Notification::make()
                                ->title('Invoices removed from the trip')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('danger')
                        ->icon('heroicon-o-trash'),
                    BulkAction::make('Return')
                        ->label('Return')
                        ->icon(Heroicon::Backward)
                        ->action(function ($records) {
                            try {
                                foreach ($records as $record) {
                                    app(TripAssignment::class)->removeFromDeliveryTrip($record, returned: true);
                                }
                            } catch (\DomainException $exception) {
                                Notification::make()->title($exception->getMessage())->danger()->send();

                                return;
                            }

                            Notification::make()
                                ->title('Invoices marked as returned')
                                ->success()
                                ->send();
                        })
                        ->requiresConfirmation()
                        ->color('warning'),
                    // BulkAction::make('Loaded')
                    //     ->color('success')
                    //     ->label('Mark as Loaded')
                    //     ->icon(Heroicon::Truck)
                    //     ->action(function ($records) {
                    //         foreach ($records as $record) {
                    //             $record->update([
                    //                 'is_loaded' => 1,
                    //             ]);
                    //         }
                    //         Notification::make()
                    //             ->title('Invoice Loaded successfully')
                    //             ->success()
                    //             ->send();

                    //         $tripcount = Tripinvoice::where('deliverylog_id', $record->deliverylog_id)->count();
                    //         $totalloaded = Tripinvoice::where('deliverylog_id', $record->deliverylog_id)->where('is_loaded', true)->count();
                    //         if ($totalloaded > 0) {
                    //             if ($tripcount == $totalloaded) {
                    //                 $Deliverydata = Deliverylog::find($record->deliverylog_id);
                    //                 $Deliverydata->truck->update([
                    //                     'is_assigned' => true,
                    //                 ]);
                    //                 $Deliverydata->update([
                    //                     'is_current' => true,

                    //                 ]);
                    //             }
                    //         }
                    //     })

                    BulkAction::make('Move')
                        ->label('Move to Another Trip')
                        ->icon(Heroicon::ArrowRight)
                        ->color('info')
                        ->schema([
                            Select::make('deliverylog_id')
                                ->label('Select Target Trip')
                                ->searchable()
                                ->options(function () {
                                    return Deliverylog::where('is_active', true)
                                        ->where('logistichub_id', Auth::user()->logistichub_id)
                                        ->get()
                                        ->mapWithKeys(function ($record) {
                                            //    dd($record->logistichub->hub_name);
                                            $assignTo = $record->assigned_to ?? 'N/A';
                                            $going_to = Logistichub::where('id', $assignTo)->value('hub_name') ?? 'N/A';

                                            return [
                                                $record->id => "{$record->trip_number} | {$going_to}",
                                            ];
                                        });
                                })
                                ->required(),

                        ])
                        ->action(function (Collection $records, array $data) {

                            $deliverylogdata = Deliverylog::find($data['deliverylog_id']);
                            if ($this->ownerRecord->assigned_to == $deliverylogdata->assigned_to) {
                                foreach ($records as $record) {
                                    $record->update([
                                        'deliverylog_id' => $data['deliverylog_id'],
                                    ]);
                                }
                                Notification::make()
                                    ->title('Invoices moved successfully')
                                    ->success()
                                    ->send();
                            } else {
                                Notification::make()
                                    ->title('Cannot move invoices to a trip assigned to a different Hub')
                                    ->danger()
                                    ->send();
                            }
                            //   $recordIds = $records->pluck('id')->toArray();

                            // Redirect to the move page with the selected record IDs
                            //  redirect()->route('filament.pages.movetripinvoice', ['recordIds' => implode(',', $recordIds)]);
                        }),
                ]),
            ]);
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Support/Trips/UndoLoaded.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/UndoLoaded.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Support\Trips;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use App\Support\Transfers\MarkLoaded;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Str;

/**
 * Part 123 (board 155): a delivery trip sets loaded boxes back to "not loaded". The box stays on the trip
 * (no Remove, so no re-assign). On a partner hub's trip it is the hub's loaded mark. Settings › Trip rules: Off · Anyone · Office only.
 */
class UndoLoaded
{
    public const KEY = 'trips.undo_loaded';

    public static function level(): string
    {
        $v = (string) (AppSetting::get(static::KEY, 'office') ?? 'office');

        return isset(MarkLoaded::LEVELS[$v]) ? $v : 'office';
    }

    public static function setLevel(string $level): void
    {
        AppSetting::put(static::KEY, isset(MarkLoaded::LEVELS[$level]) ? $level : 'office');
    }

    public static function allowed(?User $u): bool
    {
        return match (static::level()) {
            'off' => false,
            'office' => MarkLoaded::isOffice($u),
            default => (bool) $u,
        };
    }

    /** Not on a locked trip. */
    public static function open(Deliverylog $trip): bool
    {
        return ! $trip->is_lock;
    }

    /** Is this row on the trip as the partner hub's trip (its hub loaded mark)? */
    public static function atHub(Tripinvoice $row, Deliverylog $trip): bool
    {
        return (int) $row->deliveryloghub_id === (int) $trip->id && (int) $row->deliverylog_id !== (int) $trip->id;
    }

    /** The loaded boxes of this trip that can be undone (not delivered; a returned box is no longer on the trip). */
    public static function query(Deliverylog $trip): Builder
    {
        return Tripinvoice::query()
            ->where(fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $trip->id)->where('is_loaded', true))
                ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $trip->id)->where('deliverylog_id', '!=', $trip->id)->where('is_loaded_hub', true)))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    public static function count(Deliverylog $trip): int
    {
        return static::query($trip)->count();
    }

    public static function can(Tripinvoice $row, Deliverylog $trip): bool
    {
        return static::query($trip)->whereKey($row->getKey())->exists();
    }

    /** Back to not loaded. Returns how many changed. */
    public static function undo(Deliverylog $trip, iterable $rows, User $by, string $reason): int
    {
        $reason = Str::limit(trim($reason), 200, '');
        $ids = static::query($trip)->whereIn('id', collect($rows)->map(fn ($r) => $r instanceof Tripinvoice ? $r->getKey() : $r)->all())->pluck('id');
        $n = 0;
        foreach (Tripinvoice::whereIn('id', $ids)->get() as $row) {
            $hub = static::atHub($row, $trip);
            $row->forceFill($hub ? ['is_loaded_hub' => false] : ['is_loaded' => false, 'loaded_at' => null, 'loaded_by' => null])->save();
            BoxEvents::log($row->invoice_id, 'office', 'Loaded undone', ['user' => $by, 'result' => 'warn',
                'detail' => 'Trip '.$trip->trip_number.' · back to not loaded'.($hub ? ' (hub)' : '').' · '.$reason,
                'ref_type' => 'trip', 'ref_id' => $trip->id]);
            $n++;
        }
        if ($n) {
            Activity::write(['kind' => 'trip', 'action' => 'undo_loaded', 'subject_type' => 'delivery trip', 'subject_id' => $trip->id,
                'label' => 'Trip '.$trip->trip_number, 'note' => $n.' '.Str::plural('box', $n).' back to not loaded · '.$reason], $by->id);
        }

        return $n;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- resources/views/filament/trips/rules.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/rules.blade.php' <<'DISPATCH_FILE_END_5'
<x-filament-panels::page>
<div class="ds-fl ds-wc">
    <span class="ds-te__title"><small>Settings › Trip rules</small><h1>Trip rules and who can bypass</h1><small>Click the level of each rule. Every bypass is saved with who and why (Overrides).</small></span>
    <div class="ds-tr__grid">
        <section class="ds-cb__card ds-ad__table">
            <span class="ds-tr__row is-head"><span>Rule</span><span>Who can bypass</span></span>
            @foreach ($rules as $r)
                <span class="ds-tr__row" wire:key="r-{{ $r['key'] }}">
                    <span class="ds-ad__who"><b>{{ $r['title'] }}</b><small>{{ $r['sub'] }}</small></span>
                    <span class="ds-fl__seg">@foreach ($levels as $lk => $ll)<button type="button" wire:click="setLevel('{{ $r['key'] }}', '{{ $lk }}')" @class(['is-on' => $r['level'] === $lk])>{{ $ll }}</button>@endforeach</span>
                </span>
            @endforeach
            <small class="ds-te__hint ds-tr__note">Off: the check still shows, anyone can go on without a reason. Anyone with a reason: they pick a reason. Office only: the crew asks, the office approves in the bell or in Overrides.</small>
        </section>
        <div class="ds-ad__col">
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Reasons the crew can pick</b>
                @foreach ($reasons as $i => $r)
                    <span class="ds-tr__reason"><span>{{ $r }}</span><button type="button" class="ds-te__link is-bad" wire:click="removeReason({{ $i }})" aria-label="Remove {{ $r }}">✕</button></span>
                @endforeach
                <form wire:submit="addReason" class="ds-wc__form"><input type="text" wire:model="newReason" class="ds-te__input" placeholder="+ Add a reason"><button type="submit" class="ds-te__btn">Add</button></form>
            </section>
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Lock the trip</b>
                <span class="ds-hs__switch"><span>Lock by itself when the lead man takes the trip</span><button type="button" role="switch" aria-checked="{{ $autoLock ? 'true' : 'false' }}" wire:click="toggleAutoLock" @class(['ds-hs__sw', 'is-on' => $autoLock])><i></i></button></span>
                <span class="ds-te__hint">The office locks a trip on the Trip page. With this on, the trip also locks when the lead man taps “I take the trip” in the Driver app, if every check is green: all boxes loaded, truck here, lead man set.</span>
            </section>
            {{-- Part 123 (board 155) --}}
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Undo loaded (delivery trips)</b>
                <span class="ds-fl__seg">@foreach ($markLevels as $lk => $ll)<button type="button" wire:click="setUndoLoaded('{{ $lk }}')" @class(['is-on' => $undoLoaded === $lk])>{{ $ll }}</button>@endforeach</span>
                <span class="ds-te__hint">“Undo all loaded” and “Undo loaded” on a delivery trip: loaded boxes go back to not loaded and stay on the trip. Not on a locked trip; delivered boxes are skipped.</span>
            </section>
            {{-- Part 122 (board 154) --}}
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Mark loaded by hand (transfers)</b>
                <span class="ds-fl__seg">@foreach ($markLevels as $lk => $ll)<button type="button" wire:click="setMarkLoaded('{{ $lk }}')" @class(['is-on' => $markLoaded === $lk])>{{ $ll }}</button>@endforeach</span>
                <span class="ds-te__hint">The “Mark all as loaded” and “Mark loaded” buttons on a warehouse transfer trip. Off: boxes are loaded only by scanning (Warehouse load). Office only: admin accounts.</span>
            </section>
            <section class="ds-cb__card ds-ad__card">
                <b class="ds-ad__h">Who is “the office”</b>
                <span class="ds-te__hint">Users who are <b>Admin</b> or <b>Super admin</b>. They get each request in the bell and approve it with one click in Overrides.</span>
            </section>
        </div>
    </div>
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- tests/Feature/UndoLoadedPart123Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/UndoLoadedPart123Test.php' <<'DISPATCH_FILE_END_6'
<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\UndoLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 123 (board 155): a delivery trip sets loaded boxes back to not loaded; they stay on the trip. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 2)->firstOrFail();
    $this->trip->forceFill(['is_lock' => false])->saveQuietly();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now(), 'is_delivered' => false]);
    $this->rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    $this->rows[0]->forceFill(['is_delivered' => true])->saveQuietly();
});

it('undoes all loaded boxes but keeps them on the trip, skips delivered, writes box history', function () {
    $n = $this->rows->count();
    expect(UndoLoaded::level())->toBe('office')->and(UndoLoaded::allowed($this->admin))->toBeTrue()
        ->and(UndoLoaded::count($this->trip))->toBe($n - 1);

    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableActionVisible('undoAllLoaded')
        ->callTableAction('undoAllLoaded', data: ['reason' => 'Wrong truck'])
        ->assertHasNoTableActionErrors();

    $rows = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    expect($rows->count())->toBe($n)
        ->and((bool) $rows[0]->is_loaded)->toBeTrue()
        ->and($rows->slice(1)->every(fn ($r) => ! $r->is_loaded && ! $r->loaded_at))->toBeTrue()
        ->and(BoxEvent::where('invoice_id', $rows[1]->invoice_id)->where('title', 'Loaded undone')->exists())->toBeTrue();
});

it('needs a reason, and is hidden when Off or on a locked trip', function () {
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->callTableAction('undoAllLoaded', data: ['reason' => ''])
        ->assertHasTableActionErrors(['reason' => 'required']);

    UndoLoaded::setLevel('off');
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertTableActionHidden('undoAllLoaded');

    UndoLoaded::setLevel('anyone');
    $this->trip->forceFill(['is_lock' => true])->saveQuietly();
    expect(UndoLoaded::open($this->trip->fresh()))->toBeFalse();
});
DISPATCH_FILE_END_6

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="UndoLoadedPart123Test|AsLoadedPart94Test|BulkPrintTest|TripRules" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
