#!/usr/bin/env bash
#
# Dispatch System — Part 131b: trip boxes search on Enter + select all
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part131b-trip-search-select.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 6 files"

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
            // Part 131: the top checkbox selects the page, then "Select all" selects every box of the trip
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
            ->searchOnBlur() // Part 131: search after Enter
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
                // Part 123 (board 155b): boxes not loaded yet → loaded, by hand (Settings › Trip rules can turn it off)
                Action::make('markAllLoaded')
                    ->label(fn ($livewire) => '✓ Mark all as loaded · '.\App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()))
                    ->color('success')
                    ->visible(fn ($livewire) => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($livewire->getOwnerRecord()) && \App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()) > 0)
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Mark '.\App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()).' boxes as loaded on '.$livewire->getOwnerRecord()->trip_number.'?')
                    ->modalDescription('Only if they are on the truck already. Saved as loaded by you, now, “by hand”.')
                    ->schema([TextInput::make('reason')->label('Reason (optional)')->maxLength(200)->placeholder('Removed by mistake, assigned again, already on the truck')])
                    ->modalSubmitActionLabel('Mark as loaded')
                    ->action(function (array $data, $livewire) {
                        $trip = $livewire->getOwnerRecord();
                        $n = \App\Support\Trips\TripMarkLoaded::mark($trip, \App\Support\Trips\TripMarkLoaded::query($trip)->pluck('id'), Auth::user(), $data['reason'] ?? null);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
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
                    // Part 123 (board 155b)
                    Action::make('markLoaded')
                        ->label('Mark loaded')
                        ->icon('heroicon-o-check')
                        ->color('success')
                        ->visible(fn (Model $record) => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($this->getOwnerRecord()) && \App\Support\Trips\TripMarkLoaded::can($record, $this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading('Mark this box as loaded?')
                        ->modalDescription('Only if it is on the truck already. Saved as loaded by you, now, “by hand”.')
                        ->action(function (Model $record) {
                            \App\Support\Trips\TripMarkLoaded::mark($this->getOwnerRecord(), [$record], Auth::user());
                            Notification::make()->title('Marked as loaded')->success()->send();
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
                    // Part 123 (board 155b)
                    BulkAction::make('markSelectedLoaded')
                        ->label('✓ Mark selected as loaded')
                        ->icon(Heroicon::Truck)
                        ->color('success')
                        ->visible(fn () => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalDescription('Only if they are on the truck already. Loaded and delivered boxes are skipped.')
                        ->action(function ($records) {
                            $n = \App\Support\Trips\TripMarkLoaded::mark($this->getOwnerRecord(), $records, Auth::user());
                            Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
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
            // Part 131: the top checkbox selects the page, then "Select all" selects every box of the trip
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

            ])->searchOnBlur() // Part 131: search after Enter (or leaving the box), not while typing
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
                // Part 123 (board 155b): boxes not loaded yet → loaded, by hand (Settings › Trip rules can turn it off)
                Action::make('markAllLoaded')
                    ->label(fn ($livewire) => '✓ Mark all as loaded · '.\App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()))
                    ->color('success')
                    ->visible(fn ($livewire) => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($livewire->getOwnerRecord()) && \App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()) > 0)
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Mark '.\App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()).' boxes as loaded on '.$livewire->getOwnerRecord()->trip_number.'?')
                    ->modalDescription('Only if they are on the truck already. Saved as loaded by you, now, “by hand”.')
                    ->schema([TextInput::make('reason')->label('Reason (optional)')->maxLength(200)->placeholder('Removed by mistake, assigned again, already on the truck')])
                    ->modalSubmitActionLabel('Mark as loaded')
                    ->action(function (array $data, $livewire) {
                        $trip = $livewire->getOwnerRecord();
                        $n = \App\Support\Trips\TripMarkLoaded::mark($trip, \App\Support\Trips\TripMarkLoaded::query($trip)->pluck('id'), Auth::user(), $data['reason'] ?? null);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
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
                    // Part 123 (board 155b)
                    Action::make('markLoaded')
                        ->label('Mark loaded')
                        ->icon('heroicon-o-check')
                        ->color('success')
                        ->visible(fn (Model $record) => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($this->getOwnerRecord()) && \App\Support\Trips\TripMarkLoaded::can($record, $this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading('Mark this box as loaded?')
                        ->modalDescription('Only if it is on the truck already. Saved as loaded by you, now, “by hand”.')
                        ->action(function (Model $record) {
                            \App\Support\Trips\TripMarkLoaded::mark($this->getOwnerRecord(), [$record], Auth::user());
                            Notification::make()->title('Marked as loaded')->success()->send();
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
                    // Part 123 (board 155b)
                    BulkAction::make('markSelectedLoaded')
                        ->label('✓ Mark selected as loaded')
                        ->icon(Heroicon::Truck)
                        ->color('success')
                        ->visible(fn () => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalDescription('Only if they are on the truck already. Loaded and delivered boxes are skipped.')
                        ->action(function ($records) {
                            $n = \App\Support\Trips\TripMarkLoaded::mark($this->getOwnerRecord(), $records, Auth::user());
                            Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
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

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_2'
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
            // Part 131: the top checkbox selects the page, then "Select all" selects every box of the trip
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

            ])->searchOnBlur() // Part 131: search after Enter (or leaving the box), not while typing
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
                // Part 123 (board 155b): boxes not loaded yet → loaded, by hand (Settings › Trip rules can turn it off)
                Action::make('markAllLoaded')
                    ->label(fn ($livewire) => '✓ Mark all as loaded · '.\App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()))
                    ->color('success')
                    ->visible(fn ($livewire) => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($livewire->getOwnerRecord()) && \App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()) > 0)
                    ->requiresConfirmation()
                    ->modalHeading(fn ($livewire) => 'Mark '.\App\Support\Trips\TripMarkLoaded::count($livewire->getOwnerRecord()).' boxes as loaded on '.$livewire->getOwnerRecord()->trip_number.'?')
                    ->modalDescription('Only if they are on the truck already. Saved as loaded by you, now, “by hand”.')
                    ->schema([TextInput::make('reason')->label('Reason (optional)')->maxLength(200)->placeholder('Removed by mistake, assigned again, already on the truck')])
                    ->modalSubmitActionLabel('Mark as loaded')
                    ->action(function (array $data, $livewire) {
                        $trip = $livewire->getOwnerRecord();
                        $n = \App\Support\Trips\TripMarkLoaded::mark($trip, \App\Support\Trips\TripMarkLoaded::query($trip)->pluck('id'), Auth::user(), $data['reason'] ?? null);
                        Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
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
                    // Part 123 (board 155b)
                    Action::make('markLoaded')
                        ->label('Mark loaded')
                        ->icon('heroicon-o-check')
                        ->color('success')
                        ->visible(fn (Model $record) => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($this->getOwnerRecord()) && \App\Support\Trips\TripMarkLoaded::can($record, $this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalHeading('Mark this box as loaded?')
                        ->modalDescription('Only if it is on the truck already. Saved as loaded by you, now, “by hand”.')
                        ->action(function (Model $record) {
                            \App\Support\Trips\TripMarkLoaded::mark($this->getOwnerRecord(), [$record], Auth::user());
                            Notification::make()->title('Marked as loaded')->success()->send();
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
                    // Part 123 (board 155b)
                    BulkAction::make('markSelectedLoaded')
                        ->label('✓ Mark selected as loaded')
                        ->icon(Heroicon::Truck)
                        ->color('success')
                        ->visible(fn () => \App\Support\Trips\TripMarkLoaded::allowed(Auth::user()) && \App\Support\Trips\TripMarkLoaded::open($this->getOwnerRecord()))
                        ->requiresConfirmation()
                        ->modalDescription('Only if they are on the truck already. Loaded and delivered boxes are skipped.')
                        ->action(function ($records) {
                            $n = \App\Support\Trips\TripMarkLoaded::mark($this->getOwnerRecord(), $records, Auth::user());
                            Notification::make()->title($n.' '.\Illuminate\Support\Str::plural('box', $n).' marked as loaded')->success()->send();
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
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- resources/views/filament/tables/search-enter.blade.php
mkdir -p 'resources/views/filament/tables'
cat > 'resources/views/filament/tables/search-enter.blade.php' <<'DISPATCH_FILE_END_4'
{{-- Part 131: table searches that wait for the person (search on blur) search on Enter: the value is sent to the
     table straight away (Livewire 4 did not search on blur alone, Part 80), and the cursor stays in the box. --}}
<script>
    (() => {
        if (window.dsSearchEnterCells) return;
        window.dsSearchEnterCells = true;
        document.addEventListener('keydown', (e) => {
            const el = e.target;
            if (e.key !== 'Enter' || ! (el instanceof HTMLInputElement)) return;
            if (! el.closest('.fi-ta-search-field, .fi-ta-individual-search-cell')) return;
            const model = [...el.attributes].find((a) => a.name.startsWith('wire:model') && a.name.includes('.blur'));
            const root = el.closest('[wire\\:id]');
            if (! model || ! root || ! window.Livewire) return;
            e.preventDefault();
            e.stopImmediatePropagation();
            try { window.Livewire.find(root.getAttribute('wire:id')).set(model.value, el.value); } catch (x) {}
        }, true);
    })();
</script>
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- tests/Feature/SearchAndEmailTest.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/SearchAndEmailTest.php' <<'DISPATCH_FILE_END_5'
<?php

use App\Filament\Pages\BoxPhotos;
use App\Models\Ai\AiSetting;
use App\Models\BoxPhotoEmail;
use App\Models\Container;
use App\Models\Consolidator;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Ai\EmailLanguages;
use App\Support\Photos\BoxPhotos as Photos;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Illuminate\Http\Client\Request;
use Illuminate\Http\UploadedFile;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\Http;
use Illuminate\Support\Facades\Mail;
use Illuminate\Support\Facades\Storage;
use Livewire\Livewire;

uses(RefreshDatabase::class);

beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Storage::fake('local');
    Storage::fake('box');
    Mail::fake();
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->admin->assignRole('super_admin');
    $this->actingAs($this->admin);
    $this->box = Invoice::whereNotNull('container_id')->firstOrFail();
    $this->photo = Photos::store(UploadedFile::fake()->image('p.jpg', 640, 480), 'unload', $this->box, ['container_id' => $this->box->container_id], $this->admin, 'damaged');
    $this->con = Consolidator::first() ?? Consolidator::create(['code' => 'FX', 'company_name' => 'Forex Cargo', 'email' => 'claims@forex.test']);
    $this->con->update(['email' => 'claims@forex.test']);
    Container::whereKey($this->box->container_id)->update(['consolidator_id' => $this->con->id]);
    Invoice::whereKey($this->box->id)->update(['location_code' => $this->con->code]);
});

it('searches only on Enter: nothing while typing, exact box first, at least 3', function () {
    $page = Livewire::test(BoxPhotos::class)
        ->assertSeeHtml('x-model="draft"')->assertDontSeeHtml('wire:model.live.debounce.400ms="q"')
        ->assertSee('Press Enter to search')->assertSee('🔍 Search');

    $page->call('searchFor', 'IN')->assertSet('q', 'IN')->assertSee('Type at least 3 letters or numbers');
    $page->call('searchFor', '  '.$this->box->invoice.' ')->assertSet('q', $this->box->invoice)
        ->assertSee('Exact box')->assertSee($this->photo->fileName());

    // a part of the number: similar numbers, marked as such
    $page->call('searchFor', substr($this->box->invoice, 1))->assertSee('Similar numbers');
    expect(session('box-photos.recent'))->toContain($this->box->invoice);
});

it('makes table searches wait for Enter in Find a box and Box issues', function () {
    expect(file_get_contents(resource_path('js/search-enter.js')))->toContain('.fi-ta-search-field input');
    foreach ([\App\Filament\Resources\Searchinvs\SearchinvResource::class, \App\Filament\Resources\Invoiceissues\InvoiceissueResource::class] as $r) {
        expect(file_get_contents((new ReflectionClass($r))->getFileName()))->toContain('->searchDebounce('); // Part 80: these search a moment after typing
    }
});

it('emails the photos of one box from its card, written by AI in the language of the consolidator', function () {
    AiSetting::query()->delete();
    AiSetting::create(['api_key' => 'sk-ant-test', 'features' => ['issues']]);
    (fn () => static::$memo = null)->call(new AiSetting);
    Cache::flush();
    $asked = null;
    Http::fake(function (Request $r) use (&$asked) {
        $asked = $r->data();

        return Http::response(['content' => [['type' => 'text', 'text' => json_encode(['subject' => 'Mga litrato · box', 'body' => "Magandang araw po,\n\nAng box ay may sira."])]], 'stop_reason' => 'end_turn', 'usage' => ['input_tokens' => 5, 'output_tokens' => 5]]);
    });
    $key = 'p:'.$this->photo->id;

    $page = Livewire::test(BoxPhotos::class)->call('searchFor', $this->box->invoice)
        ->assertSee('✉ Email photos')->assertSee('✉ Email this photo')
        ->mountAction('email', ['keys' => [$key]])
        ->assertActionDataSet(['to' => ['claims@forex.test'], 'lang' => 'en', 'keys' => [$key]])
        ->setActionData(['lang' => 'tl', 'english' => true])
        ->callAction(\Filament\Actions\Testing\TestAction::make('aiWrite')->schemaComponent('message', schema: 'mountedActionSchema0'))
        ->assertActionDataSet(['message' => "Magandang araw po,\n\nAng box ay may sira.", 'subject' => 'Mga litrato · box']);

    $d = \App\Support\Ai\BoxEmailWriter::draft((new \App\Support\Photos\BoxAlbum($this->admin))->resolve([$key]), 'tl', true);
    expect($d)->toBe(['subject' => 'Mga litrato · box', 'body' => "Magandang araw po,\n\nAng box ay may sira."]);
    expect(json_encode($asked))->toContain('Tagalog')->toContain('English')->toContain($this->box->invoice);
});

it('remembers the language for the consolidator and sends the email', function () {
    $key = 'p:'.$this->photo->id;
    Livewire::test(BoxPhotos::class)->call('searchFor', $this->box->invoice)
        ->callAction('email', ['to' => ['claims@forex.test'], 'lang' => 'ilo', 'english' => false, 'subject' => 'Ladawan', 'message' => 'Naimbag nga aldaw', 'keys' => [$key]], ['keys' => [$key]])
        ->assertHasNoActionErrors();

    expect(BoxPhotoEmail::firstOrFail()->photo_ids)->toBe([$key])
        ->and(EmailLanguages::for($this->con->id))->toBe('ilo');
});

it('Part 131: the boxes of a trip search after Enter (column searches too) and the top checkbox can select every box', function () {
    foreach ([\App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager::class, \App\Filament\Warehouse\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager::class, \App\Filament\Company\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager::class] as $rm) {
        $src = file_get_contents((new ReflectionClass($rm))->getFileName());
        expect($src)->toContain('->searchOnBlur()')->not->toContain('->selectCurrentPageOnly()');
    }
    expect(file_get_contents(resource_path('views/filament/tables/search-enter.blade.php')))->toContain('.fi-ta-individual-search-cell')->toContain('Livewire.find');
});
DISPATCH_FILE_END_5

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan filament:optimize-clear >/dev/null 2>&1 || true   # Part 119: new pages show up
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then php artisan test --filter="SearchAndEmailTest|TripFormsTest|TripLoadOrder|PickingTest" || echo "Some tests failed — send the red text for help."; else echo "  (tests skipped: the test tools are not installed here)"; fi

# Part 119: on the server, cache settings, routes, views and Filament again (faster pages). Never on a computer with the test tools.
echo "▶ Caching for speed"
if php artisan list --raw 2>/dev/null | grep -q "^test "; then echo "  (skipped here: only on the server)"; elif [ "${NO_CACHE:-0}" = 1 ]; then echo "  (left off: see above)"; else
  if php artisan optimize >/dev/null 2>&1 && php artisan filament:optimize >/dev/null 2>&1 && php artisan route:list >/dev/null 2>&1; then echo "  ✓ settings, routes, views and Filament cached"
  else php artisan optimize:clear >/dev/null 2>&1 || true; php artisan filament:optimize-clear >/dev/null 2>&1 || true; echo "  ⚠ caching did not work, so it is left off (the system works as before)"; fi
fi

echo
echo "✓ Done. Backup: $BACKUP"
