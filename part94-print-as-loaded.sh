#!/usr/bin/env bash
#
# Dispatch System — Part 94: boxes as loaded + print door first
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part94-print-as-loaded.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 13 files"

# ---------------------------------------------------------------- app/Filament/Actions/BulkPrintReceipts.php
mkdir -p 'app/Filament/Actions'
cat > 'app/Filament/Actions/BulkPrintReceipts.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Filament\Actions;

use App\Http\Controllers\InvoiceController;
use Filament\Actions\BulkAction;
use Filament\Notifications\Notification;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Collection;

/** "Print selected": the delivery receipts of the ticked boxes in one PDF (at most the number set in Settings → Printing). */
class BulkPrintReceipts
{
    public static function make(): BulkAction
    {
        return BulkAction::make('printSelected')
            ->label(fn () => 'Print selected (max '.InvoiceController::bulkLimit().')')
            ->icon(Heroicon::OutlinedPrinter)
            ->color('primary')
            ->action(function (Collection $records, $livewire): void {
                $max = InvoiceController::bulkLimit();
                $ids = $records->pluck('invoice_id')->filter()->unique()->values();
                if ($ids->isEmpty()) {
                    return;
                }
                if ($ids->count() > $max) {
                    Notification::make()
                        ->title("You selected {$ids->count()} boxes")
                        ->body("Print at most {$max} at a time. Untick some and try again.")
                        ->warning()->send();

                    return;
                }
                // Part 94: Order "As loaded" on the trip: print in that order (door first)
                $order = \App\Support\Trips\AsLoaded::order($livewire->loadOrder ?? 'planned');
                if ($order !== 'planned' && ($trip = \App\Filament\Tables\TripLoadOrder::trip($livewire))) {
                    $ids = \App\Support\Trips\AsLoaded::sortInvoiceIds($trip, $order, $ids);
                }
                $url = route('invoicepdf.bulk', ['ids' => $ids->join(',')]);
                $livewire->js('window.open('.json_encode($url).', "_blank")');
            })
            ->deselectRecordsAfterCompletion();
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Filament/Company/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Company/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Company/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_1'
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
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- app/Filament/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_2'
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
DISPATCH_FILE_END_2

# ---------------------------------------------------------------- app/Filament/Tables/Concerns/HasTripLoadOrder.php
mkdir -p 'app/Filament/Tables/Concerns'
cat > 'app/Filament/Tables/Concerns/HasTripLoadOrder.php' <<'DISPATCH_FILE_END_3'
<?php

namespace App\Filament\Tables\Concerns;

use App\Support\Trips\AsLoaded;
use Filament\Support\Components\Attributes\Unexposed;
use Filament\Tables\Grouping\Group;
use Livewire\Attributes\Session;

/** Part 94 (board 130): "Order" on Boxes on this trip (Planned stops / As loaded · door first / front first). */
trait HasTripLoadOrder
{
    #[Session(key: 'trip-boxes.load-order')]
    public string $loadOrder = 'planned';

    public function setLoadOrder(string $order): void
    {
        $this->loadOrder = AsLoaded::order($order);
        $this->resetPage();
    }

    /** As loaded: one list in load order (Group by would put the receivers A → Z). Planned stops: as before. */
    #[Unexposed]
    public function getTableGrouping(): ?Group
    {
        return AsLoaded::order($this->loadOrder) === 'planned' ? parent::getTableGrouping() : null;
    }
}
DISPATCH_FILE_END_3

# ---------------------------------------------------------------- app/Filament/Tables/TripLoadOrder.php
mkdir -p 'app/Filament/Tables'
cat > 'app/Filament/Tables/TripLoadOrder.php' <<'DISPATCH_FILE_END_4'
<?php

namespace App\Filament\Tables;

use App\Http\Controllers\InvoiceController;
use App\Models\Deliverylog;
use App\Support\Trips\AsLoaded;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Tables\Columns\TextColumn;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;

/**
 * Part 94 (board 130): the pieces Boxes on this trip adds (Admin, Warehouse, Partner hub):
 * the Order menu, the Load order column, and "Print invoices · door first" (in parts by the print limit).
 */
class TripLoadOrder
{
    /** Sort the boxes by the Load scan time when an "As loaded" order is chosen. */
    public static function apply(Builder $query, $livewire): Builder
    {
        $order = AsLoaded::order($livewire->loadOrder ?? 'planned');
        if ($order === 'planned') {
            return $query;
        }
        $t = $query->getModel()->getTable();
        $dir = $order === 'door' ? 'desc' : 'asc';

        return $query->reorder()->orderByRaw($t.'.loaded_at IS NULL')->orderBy($t.'.loaded_at', $dir)->orderBy($t.'.id', $dir);
    }

    public static function menu(): ActionGroup
    {
        return ActionGroup::make(collect(AsLoaded::ORDERS)->map(fn ($label, $key) => Action::make('loadOrder_'.$key)
            ->label($label)
            ->icon(fn ($livewire) => ($livewire->loadOrder ?? 'planned') === $key ? 'heroicon-o-check' : null)
            ->action(fn ($livewire) => $livewire->setLoadOrder($key)))->values()->all())
            ->label(fn ($livewire) => 'Order: '.AsLoaded::ORDERS[AsLoaded::order($livewire->loadOrder ?? 'planned')])
            ->icon('heroicon-o-arrows-up-down')
            ->color('gray')
            ->button();
    }

    public static function column(): TextColumn
    {
        return TextColumn::make('load_order')
            ->label('Load order')
            ->badge()
            ->state(fn ($record, $livewire) => ($trip = static::trip($livewire)) ? AsLoaded::label($trip, (int) $record->id) : null)
            ->color(fn (?string $state) => str_contains((string) $state, 'door') ? 'success' : 'gray')
            ->placeholder('not scanned')
            ->description(fn ($record) => $record->loaded_at ? 'loaded '.Carbon::parse($record->loaded_at)->format('g:i A') : null)
            ->tooltip('#1 is at the door (loaded last, comes out first)')
            ->hidden(fn ($livewire) => AsLoaded::order($livewire->loadOrder ?? 'planned') === 'planned');
    }

    public static function printAction(): Action
    {
        return Action::make('printAsLoaded')
            ->label('Print invoices · door first')
            ->icon('heroicon-o-printer')
            ->color('gray')
            ->modalHeading(fn ($livewire) => 'Print invoices · Trip '.static::trip($livewire)?->trip_number)
            ->modalWidth('2xl')
            ->modalSubmitAction(false)
            ->modalCancelActionLabel('Close')
            ->modalContent(fn ($livewire) => view('filament.trips.print-as-loaded', static::printData(static::trip($livewire), $livewire->loadOrder ?? 'planned')));
    }

    /** The parts to print for each order. */
    public static function printData(?Deliverylog $trip, string $current = 'planned'): array
    {
        $sets = [];
        if ($trip) {
            foreach (array_keys(AsLoaded::ORDERS) as $order) {
                $parts = AsLoaded::parts($trip, $order);
                $from = 1;
                $list = [];
                foreach ($parts as $i => $part) {
                    $list[] = [
                        'n' => $i + 1,
                        'text' => AsLoaded::partText($part, $from),
                        'count' => count($part),
                        'url' => route('trip.print-receipts', ['trip' => $trip->id, 'order' => $order, 'part' => $i + 1, 'together' => 1]),
                        'printed' => AsLoaded::printedAt($trip, $order, true, $part)?->format('M j, g:i A'),
                    ];
                    $from += count($part);
                }
                $sets[$order] = $list;
            }
        }
        $all = $trip ? AsLoaded::rows($trip, 'door', false)->unique('invoice_id') : collect();

        return [
            'sets' => $sets,
            'orders' => AsLoaded::ORDERS,
            'start' => $current === 'planned' ? 'door' : AsLoaded::order($current),
            'limit' => InvoiceController::bulkLimit(),
            'total' => $all->count(),
            'notScanned' => $all->whereNull('loaded_at')->count(),
        ];
    }

    public static function trip($livewire): ?Deliverylog
    {
        $trip = method_exists($livewire, 'getOwnerRecord') ? $livewire->getOwnerRecord() : null;

        return $trip instanceof Deliverylog ? $trip : null;
    }
}
DISPATCH_FILE_END_4

# ---------------------------------------------------------------- app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php
mkdir -p 'app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers'
cat > 'app/Filament/Warehouse/Resources/Deliverylogs/RelationManagers/TripinvoicesRelationManager.php' <<'DISPATCH_FILE_END_5'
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
DISPATCH_FILE_END_5

# ---------------------------------------------------------------- app/Http/Controllers/TripPrintController.php
mkdir -p 'app/Http/Controllers'
cat > 'app/Http/Controllers/TripPrintController.php' <<'DISPATCH_FILE_END_6'
<?php

namespace App\Http\Controllers;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Support\Maps\TripSorter;
use App\Support\Trips\AsLoaded;
use Illuminate\Http\Request;
use Symfony\Component\HttpFoundation\Response;

/**
 * Part 94 (board 130): print a trip's receipts in the order they were loaded (door first), one part at
 * a time (at most the print limit), and the loading list as it was really loaded (board 128).
 */
class TripPrintController extends InvoiceController
{
    /** /trip-print/{trip}?order=door&part=1&together=1 */
    public function receipts(Request $request, int $trip): Response
    {
        $trip = Deliverylog::findOrFail($trip);
        abort_unless(TripSorter::canSee($request->user(), $trip), 404);
        $order = AsLoaded::order($request->query('order', 'door'));
        $together = (bool) $request->query('together', 1);
        $parts = AsLoaded::parts($trip, $order, $together);
        $n = max(1, (int) $request->query('part', 1));
        abort_if(! isset($parts[$n - 1]), 404);

        $part = $parts[$n - 1];
        $total = array_sum(array_map('count', $parts));
        $first = 1 + array_sum(array_map('count', array_slice($parts, 0, $n - 1)));
        $invoices = Invoice::whereKey(array_column($part, 'invoice_id'))->get()->keyBy('id');

        $pages = [];
        foreach ($part as $i => $row) {
            if (! ($invoice = $invoices[$row['invoice_id']] ?? null)) {
                continue;
            }
            $no = $first + $i;
            $stamp = $no.' of '.$total.($order === 'door' && $no === 1 ? ' · door' : '').($row['zone'] ? ' · '.strtoupper($row['zone']).' · stop '.$row['stop'] : '')
                .($row['loaded_at'] ? '' : ' · not scanned');
            $pages[] = static::stamp($this->receiptHtml($invoice), $stamp);
        }
        abort_if($pages === [], 404);
        $response = $this->pdf($pages, 'trip-'.$trip->trip_number.'-part'.$n.'.pdf');
        if ($response->isSuccessful() && str_contains((string) $response->headers->get('Content-Type'), 'pdf')) {
            AsLoaded::markPrinted($trip, $order, $together, $part); // the ✓ in the Print window
        }

        return $response;
    }

    /** A small line above the receipt: "1 of 37 · door · BACK · stop 1". The receipt itself is unchanged. */
    public static function stamp(string $html, string $text): string
    {
        $line = '<div style="text-align:right;font:bold 9px Arial,Helvetica,sans-serif;color:#000;margin:0 0 2px">'.e($text).'</div>';

        return preg_match('~<body[^>]*>~i', $html) ? preg_replace('~(<body[^>]*>)~i', '$1'.$line, $html, 1) : $line.$html;
    }

    /** Board 128: the loading list as really loaded (first loaded on top = deep inside). */
    public function loadedList(Request $request, int $trip): \Illuminate\Http\Response
    {
        $trip = Deliverylog::with('truck')->findOrFail($trip);
        abort_unless(TripSorter::canSee($request->user(), $trip), 404);
        $rows = AsLoaded::rows($trip, 'front', false);

        return response()->view('maps.loading-list-as-loaded', [
            'trip' => $trip,
            'rows' => $rows->filter(fn ($r) => $r['loaded_at'])->values(),
            'missing' => $rows->reject(fn ($r) => $r['loaded_at'])->values(),
        ]);
    }
}
DISPATCH_FILE_END_6

# ---------------------------------------------------------------- app/Support/Trips/AsLoaded.php
mkdir -p 'app/Support/Trips'
cat > 'app/Support/Trips/AsLoaded.php' <<'DISPATCH_FILE_END_7'
<?php

namespace App\Support\Trips;

use App\Http\Controllers\InvoiceController;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Support\Maps\TripSorter;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;

/**
 * Part 94 (board 130): the boxes of a trip in the order they really went into the truck (Load scan
 * time, loaded_at). The last box loaded is at the door (#1), the first one is deep inside (front).
 * Used by "Boxes on this trip" (Order), "Print invoices · door first" (in parts, by the print limit)
 * and "Print as loaded" (Stops & loading).
 */
class AsLoaded
{
    public const ORDERS = [
        'planned' => 'Planned stops',
        'door' => 'As loaded · door first',
        'front' => 'As loaded · front first',
    ];

    public static function order(?string $order): string
    {
        return array_key_exists((string) $order, self::ORDERS) ? (string) $order : 'planned';
    }

    /**
     * The trip's boxes in order: [tripinvoice id, invoice id, code, receiver, loaded_at, zone, stop].
     *
     * @return Collection<int, array<string, mixed>>
     */
    public static function rows(Deliverylog $trip, string $order = 'door', bool $together = true): Collection
    {
        $order = static::order($order);
        $spots = TripSorter::zoneMap($trip);
        $rows = TripSorter::boxes($trip)->with('invdata:id,invoice,receiver_name')->get(['id', 'invoice_id', 'invoice', 'loaded_at'])
            ->map(fn (Tripinvoice $t) => [
                'id' => (int) $t->id,
                'invoice_id' => (int) $t->invoice_id,
                'code' => (string) ($t->invdata?->invoice ?? $t->invoice),
                'receiver' => mb_strtoupper(trim((string) $t->invdata?->receiver_name)),
                'loaded_at' => $t->loaded_at ? Carbon::parse($t->loaded_at) : null,
                'zone' => $spots[$t->id]['zone'] ?? null,
                'stop' => $spots[$t->id]['stop'] ?? null,
            ]);

        $sorted = match ($order) {
            // not scanned at Load: at the end
            'door' => $rows->sortBy(fn ($r) => [$r['loaded_at'] ? 0 : 1, $r['loaded_at'] ? -$r['loaded_at']->getTimestamp() : 0, $r['loaded_at'] ? -$r['id'] : $r['id']]),
            'front' => $rows->sortBy(fn ($r) => [$r['loaded_at'] ? 0 : 1, $r['loaded_at']?->getTimestamp() ?? 0, $r['id']]),
            default => $rows->sortBy(fn ($r) => [$r['stop'] === null ? 1 : 0, (int) $r['stop'], $r['id']]),
        };
        $sorted = $sorted->values();

        if ($together) {
            // the same receiver together, where their first box in this order is
            $sorted = $sorted->groupBy(fn ($r) => $r['receiver'] !== '' ? $r['receiver'] : '#'.$r['id'])->flatten(1)->values();
        }

        return $sorted;
    }

    /**
     * Load order number per box: #1 is at the door (last loaded). Boxes not scanned have none.
     *
     * @return array<int, int> tripinvoice id => number
     */
    public static function ranks(Deliverylog $trip): array
    {
        static $memo = [];
        $key = spl_object_id(app()).':'.$trip->id;

        return $memo[$key] ??= static::rows($trip, 'door', false)->filter(fn ($r) => $r['loaded_at'])
            ->values()->mapWithKeys(fn ($r, $i) => [$r['id'] => $i + 1])->all();
    }

    /** "#1 · at the door", "#37 · front", "#12". */
    public static function label(Deliverylog $trip, int $tripinvoiceId): ?string
    {
        $ranks = static::ranks($trip);
        $n = $ranks[$tripinvoiceId] ?? null;
        if (! $n) {
            return null;
        }

        return '#'.$n.($n === 1 ? ' · at the door' : ($n === count($ranks) && $n > 1 ? ' · front' : ''));
    }

    /** Put ticked boxes (invoice ids) in the trip's load order. */
    public static function sortInvoiceIds(Deliverylog $trip, string $order, Collection $invoiceIds): Collection
    {
        $pos = static::rows($trip, $order, false)->pluck('invoice_id')->unique()->values()->flip();

        return $invoiceIds->sortBy(fn ($id) => $pos[$id] ?? PHP_INT_MAX)->values();
    }

    // ------------------------------------------------------------------ print in parts

    /**
     * The boxes to print (one receipt per invoice), cut into parts of at most the print limit.
     * A receiver is not split between two parts (unless they alone have more than the limit).
     *
     * @return list<list<array<string, mixed>>>
     */
    public static function parts(Deliverylog $trip, string $order = 'door', bool $together = true, ?int $limit = null): array
    {
        $limit ??= InvoiceController::bulkLimit();
        $rows = static::rows($trip, $order, $together)->unique('invoice_id')->values();
        $chunks = $together ? $rows->chunkWhile(fn ($r, $k, $c) => $r['receiver'] !== '' && $r['receiver'] === $c->last()['receiver']) : $rows->map(fn ($r) => collect([$r]));

        $parts = [];
        $now = [];
        foreach ($chunks as $group) {
            $group = $group->values()->all();
            if ($now && count($now) + count($group) > $limit) {
                $parts[] = $now;
                $now = [];
            }
            foreach ($group as $r) {
                if (count($now) >= $limit) {
                    $parts[] = $now;
                    $now = [];
                }
                $now[] = $r;
            }
        }
        if ($now) {
            $parts[] = $now;
        }

        return $parts;
    }

    /** What a part covers: "#1–15 · BACK stop 1 → MIDDLE stop 9". */
    public static function partText(array $part, int $from): string
    {
        $spot = fn ($r) => $r['zone'] ? strtoupper($r['zone']).' stop '.$r['stop'] : null;
        $a = $spot($part[0]);
        $b = $spot(end($part));

        return '#'.$from.'–'.($from + count($part) - 1).($a && $b ? ' · '.($a === $b ? $a : $a.' → '.$b) : '');
    }

    protected static function printedKey(Deliverylog $trip, string $order, bool $together, array $part): string
    {
        return 'asl.printed.'.$trip->id.'.'.$order.'.'.(int) $together.'.'.md5(implode(',', array_column($part, 'invoice_id')));
    }

    public static function markPrinted(Deliverylog $trip, string $order, bool $together, array $part): void
    {
        Cache::put(static::printedKey($trip, $order, $together, $part), now()->toIso8601String(), now()->addDays(14));
    }

    public static function printedAt(Deliverylog $trip, string $order, bool $together, array $part): ?Carbon
    {
        $v = Cache::get(static::printedKey($trip, $order, $together, $part));

        return $v ? Carbon::parse($v) : null;
    }
}
DISPATCH_FILE_END_7

# ---------------------------------------------------------------- resources/views/filament/maps/trip-stops.blade.php
mkdir -p 'resources/views/filament/maps'
cat > 'resources/views/filament/maps/trip-stops.blade.php' <<'DISPATCH_FILE_END_8'
@php($zoneName = ['front' => 'FRONT', 'middle' => 'MIDDLE', 'back' => 'BACK'])
<x-filament-panels::page>
@assets
    <link rel="stylesheet" href="{{ \Filament\Support\Facades\FilamentAsset::getStyleHref('leaflet') }}">
    <script src="{{ \Filament\Support\Facades\FilamentAsset::getScriptSrc('leaflet') }}"></script>
    <script src="{{ \Filament\Support\Facades\FilamentAsset::getScriptSrc('trip-map') }}"></script>
@endassets
<div class="ds-mp">
    @if ($transfer)
        <section class="ds-board__panel">
            <p>This trip goes to <b>{{ $trip->destination?->hub_name ?? 'another hub' }}</b>. All boxes are one stop, so the loading order does not matter. The partner hub sorts its own trips when it makes them.</p>
        </section>
    @elseif ($stops->isEmpty())
        <section class="ds-board__panel"><p>No boxes on this trip yet. Add boxes and the stops are sorted right away.</p></section>
    @else
        <div class="ds-mp__badges">
            @if ($sourceText)
                <span class="is-ok">✓ {{ $sourceText }}@if ($route?->km) · {{ rtrim(rtrim(number_format($route->km, 1), '0'), '.') }} km · about {{ intdiv((int) $route->minutes, 60) ? intdiv((int) $route->minutes, 60).' h ' : '' }}{{ (int) $route->minutes % 60 }} min driving @endif</span>
            @endif
            @if ($route?->ai_fixed)<span class="is-ai">AI fixed {{ $route->ai_fixed }} {{ str('address')->plural($route->ai_fixed) }}</span>@endif
            @if ($noPin)<span class="is-warn">{{ $noPin }} {{ str('stop')->plural($noPin) }} without a pin: placed by barangay</span>@endif
            @if ($route?->waiting)<span class="is-warn">Finding {{ $route->waiting }} more {{ str('address')->plural($route->waiting) }}… refresh in a minute</span>@endif
            <span class="ds-mp__badgeactions">
                <x-filament::button tag="a" :href="$printUrl" target="_blank" color="gray" icon="heroicon-o-printer">Print loading list</x-filament::button>
                {{-- Part 94 (board 128): the list as the boxes were really loaded --}}
                <x-filament::button tag="a" :href="route('trip.loading-list.as-loaded', $trip)" target="_blank" color="gray" icon="heroicon-o-printer">Print as loaded</x-filament::button>
                <x-filament::button color="gray" wire:click="toggleLock">{{ $route?->locked ? '🔒 Order locked · unlock' : '🔓 Auto-sort on · lock' }}</x-filament::button>
                <x-filament::button wire:click="resort" wire:loading.attr="disabled">Sort again</x-filament::button>
            </span>
        </div>

        <section class="ds-board__panel ds-mp__truck" aria-label="Truck seen from above">
            <span class="ds-mp__cab">CAB</span>
            @foreach (['front', 'middle', 'back'] as $z)
                @php($in = $stops->where('zone', $z))
                <span class="ds-mp__zone is-{{ $z }}"><b>{{ $zoneName[$z] }}</b><small>{{ $in->isEmpty() ? '—' : 'stops '.$in->pluck('stop_no')->sortDesc()->join(', ') }}</small><small>{{ $in->sum('boxes') }} {{ str('box')->plural($in->sum('boxes')) }}</small></span>
            @endforeach
            <span class="ds-mp__door">DOOR</span>
        </section>

        <div class="ds-mp__grid">
            <section class="ds-board__panel ds-mp__mapwrap">
                <div wire:ignore class="ds-mp__map" x-data x-init="
                    const boot = () => window.L && window.dsTripMap ? (window.dsTripMapNow = window.dsTripMap($el, @js($map))) : setTimeout(boot, 80); boot();
                " x-on:trip-map.window="window.dsTripMapNow && window.dsTripMapNow.draw($event.detail.data)"></div>
                <p class="ds-mp__legend"><span class="is-ok">● exact pin</span><span class="is-area">● area only</span><span class="is-prio">● priority</span><span>WH = start · map © OpenStreetMap</span></p>
            </section>

            <section class="ds-board__panel">
                <div class="ds-board__panel-head"><h2>Delivery order</h2><span class="ds-board__muted">drag ⠿ to change · load # is the loading order</span></div>
                <ol class="ds-mp__stops" x-data="{ from: null, over: null }">
                    @foreach ($stops as $i => $s)
                        <li wire:key="st-{{ $s->id }}-{{ $s->stop_no }}" draggable="true"
                            x-on:dragstart="from = {{ $s->id }}; $event.dataTransfer.effectAllowed = 'move'"
                            x-on:dragover.prevent="over = {{ $i }}" x-on:dragleave="over = null"
                            x-on:drop.prevent="if (from !== null && from !== {{ $s->id }}) $wire.moveStop(from, {{ $i }}); from = null; over = null"
                            x-bind:class="{ 'is-over': over === {{ $i }} }">
                            <span class="ds-mp__grab">⠿</span>
                            <span class="ds-mp__no">{{ $s->stop_no }}</span>
                            <span class="ds-mp__who"><b>{{ $s->name }}</b> · {{ $s->barangay ? $s->barangay.', ' : '' }}{{ $s->city }}
                                <span class="ds-mp__tags">
                                    @if ($s->priority)<em class="is-prio">priority</em>@endif
                                    @if ($s->barangay_note ?? null)<em @class(['ds-mp__brgy', 'is-ai' => str_contains($s->barangay_note, 'not checked'), 'is-ok' => in_array($s->barangay_note, ['checked', 'Map', 'Same receiver', 'Driver GPS'], true)])>{{ $s->barangay_note === 'no barangay' ? 'no barangay · driver uses full address' : 'barangay: '.$s->barangay_note }}</em>@endif
                                    @if (! $s->hasPin())<em class="is-warn">no pin · barangay order</em>@elseif (! $s->exact)<em class="is-area">area only</em>@endif
                                </span>
                            </span>
                            <span class="ds-mp__n">{{ $s->boxes }} {{ str('box')->plural($s->boxes) }}</span>
                            <span class="ds-mp__spot is-{{ $s->zone }}">{{ $zoneName[$s->zone] ?? '' }}</span>
                            <span class="ds-mp__load">load #{{ $stops->count() - $i }}</span>
                            <span class="ds-mp__updown"><button type="button" wire:click="moveStop({{ $s->id }}, {{ max(0, $i - 1) }})" @disabled($i === 0) aria-label="Move up">▲</button><button type="button" wire:click="moveStop({{ $s->id }}, {{ $i + 1 }})" @disabled($loop->last) aria-label="Move down">▼</button></span>
                        </li>
                    @endforeach
                </ol>
                <p class="ds-board__muted">Load #1 (stop {{ $stops->count() }}) goes in first, at the front next to the cab; stop 1 goes in last, at the door. All boxes of one receiver stay together.</p>
            </section>
        </div>
    @endif
</div>
</x-filament-panels::page>
DISPATCH_FILE_END_8

# ---------------------------------------------------------------- resources/views/filament/trips/print-as-loaded.blade.php
mkdir -p 'resources/views/filament/trips'
cat > 'resources/views/filament/trips/print-as-loaded.blade.php' <<'DISPATCH_FILE_END_9'
{{-- Part 94 (board 130): print the trip's invoices in load order, in parts of the print limit --}}
<div x-data="{ order: @js($start) }" style="display: flex; flex-direction: column; gap: 0.8rem; font-size: 0.9rem">
    <div>
        <small style="font-weight: 600; opacity: 0.7">Order</small>
        <div style="display: inline-flex; margin-left: 0.5rem; border-radius: 0.6rem; overflow: hidden; box-shadow: 0 0 0 1px rgb(127 140 150 / 0.4)">
            @foreach (['door' => 'Door first', 'front' => 'Front first', 'planned' => 'Planned stops'] as $k => $l)
                <button type="button" x-on:click="order = @js($k)" style="padding: 0.4rem 0.8rem; font-weight: 700"
                        x-bind:style="order === @js($k) ? 'background:#0e2433;color:#fff' : ''">{{ $l }}</button>
            @endforeach
        </div>
    </div>

    @php($n = count($sets['door'] ?? []))
    <div style="padding: 0.55rem 0.75rem; border-radius: 0.6rem; background: #fff4c6; color: #7a5a00">
        {{ $total }} {{ str('invoice')->plural($total) }} · print limit <b>{{ $limit }} per print</b> (Admin › Print settings)
        @if ($n > 1) → <b>{{ $n }} parts</b> @endif
        @if ($notScanned) · {{ $notScanned }} not scanned at Load: at the end @endif
    </div>

    @foreach ($sets as $order => $parts)
        <div x-show="order === @js($order)" x-cloak style="display: flex; flex-direction: column; gap: 0.45rem">
            @forelse ($parts as $p)
                <div style="display: grid; grid-template-columns: 1fr auto; gap: 0.6rem; align-items: center; padding: 0.6rem 0.75rem; border-radius: 0.6rem; {{ $p['printed'] ? 'background:#e8f6ee;box-shadow:inset 0 0 0 1px #bfe3cf' : 'box-shadow:inset 0 0 0 1px rgb(127 140 150 / 0.35)' }}">
                    <span>
                        <b>{{ count($parts) > 1 ? 'Part '.$p['n'].' · ' : '' }}{{ $p['count'] }} {{ str('invoice')->plural($p['count']) }}</b>
                        <small style="opacity: 0.7">· {{ $p['text'] }}</small>
                        @if ($p['printed'])<br><small style="color: #1f8a5b; font-weight: 700">✓ Printed {{ $p['printed'] }}</small>@endif
                    </span>
                    <a href="{{ $p['url'] }}" target="_blank" rel="noopener"
                       style="padding: 0.45rem 0.8rem; border-radius: 0.55rem; font-weight: 800; white-space: nowrap; {{ $p['printed'] ? 'box-shadow:0 0 0 1px rgb(127 140 150 / 0.4)' : 'background:#f6be00;color:#0e2433' }}">
                        🖨 {{ $p['printed'] ? 'Print again' : (count($parts) > 1 ? 'Print part '.$p['n'] : 'Print') }}
                    </a>
                </div>
            @empty
                <span style="opacity: 0.7">No boxes on this trip.</span>
            @endforelse
        </div>
    @endforeach

    <small style="opacity: 0.7">The same receiver stays together (never split between parts). Page numbers continue from part to part, for example “16 of 37”. Close and open again to see the ✓.</small>
</div>
DISPATCH_FILE_END_9

# ---------------------------------------------------------------- resources/views/maps/loading-list-as-loaded.blade.php
mkdir -p 'resources/views/maps'
cat > 'resources/views/maps/loading-list-as-loaded.blade.php' <<'DISPATCH_FILE_END_10'
{{-- Part 94 (board 128/130): the loading list as the boxes were really loaded --}}
@php($zone = ['front' => 'FRONT', 'middle' => 'MIDDLE', 'back' => 'BACK'])
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>Loading list as loaded · {{ $trip->trip_number }}</title>
<style>
    @page { size: A4; margin: 14mm; }
    * { box-sizing: border-box; }
    body { margin: 0; font: 13px/1.4 Archivo, "Helvetica Neue", Arial, sans-serif; color: #0e2433; }
    header { display: flex; justify-content: space-between; align-items: flex-end; border-bottom: 3px solid #0e2433; padding-bottom: 8px; }
    h1 { margin: 0; font-size: 22px; font-weight: 900; }
    .muted { color: #5b6b78; }
    .how { margin: 10px 0 4px; }
    .row { display: grid; grid-template-columns: 22px 48px 120px 1fr 110px 70px; gap: 8px; align-items: center; padding: 6px 9px; border-bottom: 1px solid #e3e7ea; }
    .row.is-head { font-weight: 700; color: #5b6b78; border-bottom: 2px solid #0e2433; }
    .tick { width: 16px; height: 16px; border: 1.5px solid #0e2433; border-radius: 3px; }
    .code { font-family: ui-monospace, Menlo, monospace; }
    .end { margin-top: 14px; padding: 8px 10px; background: #fff4c6; -webkit-print-color-adjust: exact; print-color-adjust: exact; }
    footer { display: flex; justify-content: space-between; margin-top: 26px; color: #5b6b78; }
    .noprint { margin: 12px 0; } @media print { .noprint { display: none; } }
</style>
</head>
<body>
<div class="noprint"><button onclick="window.print()">Print</button></div>
<header>
    <div><h1>Loading list · as loaded</h1><span class="muted">Trip {{ $trip->trip_number }}{{ $trip->truck?->plate_no ? ' · '.$trip->truck->plate_no : '' }} · {{ ($trip->departure_date ?? $trip->eta)?->format('M j, Y') }}</span></div>
    <div class="muted" style="text-align: right">{{ $rows->count() }} boxes scanned at Load<br>Top = loaded first (front) · bottom = at the door</div>
</header>
<p class="how">This is how the truck was really loaded (Load scan time). The last box on this list is at the door: it comes out first.</p>
<div class="row is-head"><span></span><span>#</span><span>Invoice</span><span>Receiver</span><span>Planned spot</span><span>Loaded</span></div>
@foreach ($rows as $i => $r)
    <div class="row">
        <span class="tick"></span>
        <b>{{ $i + 1 }}</b>
        <span class="code">{{ $r['code'] }}</span>
        <span>{{ $r['receiver'] }}</span>
        <span>{{ $r['zone'] ? ($zone[$r['zone']] ?? strtoupper($r['zone'])).' · stop '.$r['stop'] : '—' }}</span>
        <span class="muted">{{ $r['loaded_at']->format('g:i A') }}</span>
    </div>
@endforeach
@if ($missing->isNotEmpty())
    <div class="end"><b>{{ $missing->count() }} not scanned at Load:</b> {{ $missing->pluck('code')->join(', ') }}</div>
@endif
<footer><span>Checked by: ______________________</span><span>Printed {{ now()->format('M j, Y g:i A') }}</span></footer>
</body>
</html>
DISPATCH_FILE_END_10

# ---------------------------------------------------------------- routes/web.php
mkdir -p 'routes'
cat > 'routes/web.php' <<'DISPATCH_FILE_END_11'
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
DISPATCH_FILE_END_11

# ---------------------------------------------------------------- tests/Feature/AsLoadedPart94Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/AsLoadedPart94Test.php' <<'DISPATCH_FILE_END_12'
<?php

use App\Filament\Resources\Deliverylogs\Pages\EditDeliverylog;
use App\Filament\Resources\Deliverylogs\RelationManagers\TripinvoicesRelationManager;
use App\Http\Controllers\TripPrintController;
use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Trips\AsLoaded;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 94 (board 130): boxes in the order they were loaded; print door first in parts. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('admin'));
    $this->admin = User::where('email', 'admin@example.com')->firstOrFail();
    $this->actingAs($this->admin);
    $this->trip = Deliverylog::whereHas('tripinvoices', null, '>=', 3)->firstOrFail();
    $this->boxes = Tripinvoice::where('deliverylog_id', $this->trip->id)->orderBy('id')->get();
    Tripinvoice::where('deliverylog_id', $this->trip->id)->update(['loaded_at' => null, 'deliveryloghub_id' => null]);
    // loaded: box 0 first (deep inside), box 1, then box 2 last (at the door); the rest not scanned
    foreach ([0 => 30, 1 => 20, 2 => 10] as $i => $ago) {
        $this->boxes[$i]->forceFill(['loaded_at' => now()->subMinutes($ago)])->saveQuietly();
    }
    // different receivers, so "together" does not move them
    foreach ($this->boxes as $i => $b) {
        Invoice::whereKey($b->invoice_id)->update(['receiver_name' => 'RECEIVER '.$i]);
    }
});

it('puts the last loaded box first (door), the not scanned at the end', function () {
    $door = AsLoaded::rows($this->trip, 'door', false)->pluck('id')->all();
    expect(array_slice($door, 0, 3))->toBe([$this->boxes[2]->id, $this->boxes[1]->id, $this->boxes[0]->id]);

    $front = AsLoaded::rows($this->trip, 'front', false)->pluck('id')->all();
    expect(array_slice($front, 0, 3))->toBe([$this->boxes[0]->id, $this->boxes[1]->id, $this->boxes[2]->id]);

    expect(AsLoaded::label($this->trip, $this->boxes[2]->id))->toBe('#1 · at the door')
        ->and(AsLoaded::label($this->trip, $this->boxes[0]->id))->toBe('#3 · front')
        ->and(AsLoaded::label($this->trip, $this->boxes[3]->id ?? 0))->toBeNull();
});

it('keeps the same receiver together', function () {
    // box 0 (front) belongs to the receiver of box 2 (door): it moves up next to it
    Invoice::whereKey($this->boxes[0]->invoice_id)->update(['receiver_name' => 'RECEIVER 2']);
    $ids = AsLoaded::rows($this->trip, 'door', true)->pluck('id')->all();
    expect(array_slice($ids, 0, 3))->toBe([$this->boxes[2]->id, $this->boxes[0]->id, $this->boxes[1]->id]);
});

it('cuts the print into parts of the print limit, without splitting a receiver', function () {
    $n = AsLoaded::rows($this->trip, 'door', false)->unique('invoice_id')->count();
    $parts = AsLoaded::parts($this->trip, 'door', true, 2);
    expect(count($parts))->toBe((int) ceil($n / 2))
        ->and(array_sum(array_map('count', $parts)))->toBe($n)
        ->and($parts[0][0]['id'])->toBe($this->boxes[2]->id);

    Invoice::whereKey([$this->boxes[1]->invoice_id, $this->boxes[0]->invoice_id])->update(['receiver_name' => 'SAME']);
    $parts = AsLoaded::parts($this->trip, 'door', true, 2);
    expect(collect($parts[0])->pluck('receiver')->all())->toBe(['RECEIVER 2']) // SAME (2 boxes) goes whole to part 2
        ->and(collect($parts[1])->pluck('receiver')->all())->toBe(['SAME', 'SAME']);

    expect(count(AsLoaded::parts($this->trip, 'door', true, 50)))->toBe(1);
});

it('stamps a small line above the receipt only', function () {
    $html = TripPrintController::stamp('<html><body class="x"><p>Receipt</p></body></html>', '1 of 37 · door');
    expect($html)->toContain('<body class="x"><div')->toContain('1 of 37 · door')->toContain('<p>Receipt</p>');
});

it('opens the print page and the loading list as loaded', function () {
    // a PDF, or the clear "Can't make the PDF" page when this machine has no PDF program
    $status = $this->get(route('trip.print-receipts', ['trip' => $this->trip->id, 'order' => 'door', 'part' => 1]))->status();
    expect($status)->not->toBe(404)->not->toBe(500);
    $this->get(route('trip.print-receipts', ['trip' => $this->trip->id, 'order' => 'door', 'part' => 99]))->assertNotFound();

    $this->get(route('trip.loading-list.as-loaded', $this->trip))->assertOk()
        ->assertSee('Loading list · as loaded')->assertSee('not scanned at Load');
});

it('adds Order, Load order and Print to Boxes on this trip', function () {
    Livewire::test(TripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditDeliverylog::class])
        ->assertSee('Order: Planned stops')->assertSee('Print invoices · door first')
        ->call('setLoadOrder', 'door')
        ->assertSet('loadOrder', 'door')
        ->loadTable()
        ->assertSee('#1 · at the door')
        ->assertCanSeeTableRecords([$this->boxes[2], $this->boxes[1], $this->boxes[0]], inOrder: true)
        ->mountTableAction('printAsLoaded')
        ->assertSee('per print')->assertSee('Door first');
});
DISPATCH_FILE_END_12

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="AsLoadedPart94|TripFormsTest|NotTakenPart93" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
