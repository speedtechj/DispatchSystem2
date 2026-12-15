<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Concerns\ResolvesOwnerTrip;
use App\Filament\Exports\RouteinvoiceExporter;
use App\Filament\Tables\InvoicePickerTable;
use App\Filament\Warehouse\Resources\Whdeliverylogs\WhdeliverylogResource;
use App\Models\Invoice;
use App\Services\TripAssignment;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportBulkAction;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Pick warehouse invoices and put them on a warehouse trip.
 * Opened from a warehouse trip (?ownerRecord={whdeliverylog id}).
 */
class Routeinvoice extends Page implements HasTable
{
    use InteractsWithTable;
    use ResolvesOwnerTrip;

    protected string $view = 'filament.warehouse.pages.routeinvoice';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $title = 'Assign invoices';

    protected function ownerTripQuery(): Builder
    {
        return WhdeliverylogResource::getEloquentQuery();
    }

    /** Part 102 (board 138b): a transfer: the boxes whose Warehouse coverage is the receiving warehouse (🏭). */
    protected function coverageFilter(): array
    {
        $trip = $this->ownerRecord ? $this->ownerTripQuery()->find($this->ownerRecord) : null;
        $to = \App\Support\Trips\AssignFilters::coverageOfTrip($trip);
        if (! $to || $to === (int) Auth::user()->warehouse_id) {
            return [];
        }
        $here = (int) Auth::user()->warehouse_id;

        return [\Filament\Tables\Filters\SelectFilter::make('coverage')
            ->label('🏭 Warehouse coverage')
            ->options([$to => \App\Support\Warehouses\Coverage::name($to)])
            ->default($to)
            ->query(fn (Builder $query, array $data) => filled($data['value'] ?? null)
                ? $query->whereIn('invoices.id', \App\Support\Trips\AssignFilters::coverageIds($here, (int) $data['value']))
                : $query)
            ->indicateUsing(fn (array $data) => filled($data['value'] ?? null) ? '🏭 '.\App\Support\Warehouses\Coverage::name((int) $data['value']).' coverage' : null)];
    }

    /** Part 102: "Transfer TR-5 · 🏭 Warehouse 2 coverage · 120 boxes here belong to it". */
    public function getSubheading(): ?string
    {
        $trip = $this->ownerTripQuery()->find($this->ownerRecord);
        if (! $trip) {
            return null;
        }
        $to = \App\Support\Trips\AssignFilters::coverageOfTrip($trip);
        $here = (int) Auth::user()->warehouse_id;
        $n = $to && $to !== $here ? count(\App\Support\Trips\AssignFilters::coverageIds($here, $to)) : 0;

        return 'Trip '.$trip->trip_number.($to && $to !== $here ? ' · 🏭 '.\App\Support\Warehouses\Coverage::name($to).' coverage · '.$n.' '.($n === 1 ? 'box' : 'boxes').' here belong to it (tap ✕ on the 🏭 filter to see every box)' : '');
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(InvoicePickerTable::query()
                ->where('warehouse_id', Auth::user()->warehouse_id)
                ->where('wh_is_assigned', false))
            ->defaultGroup('receiver_name')
            ->groups(InvoicePickerTable::groups())
            ->searchable(InvoicePickerTable::searchable())
            ->columns(InvoicePickerTable::columns())
            ->filters([...$this->coverageFilter(), ...InvoicePickerTable::filters(verifiedByDefault: true)])
            ->deferFilters(false)
            ->striped()
            ->emptyStateIcon(Heroicon::OutlinedInboxStack)
            ->emptyStateHeading('No invoices waiting for a trip')
            ->emptyStateDescription('Every verified invoice in this warehouse is already assigned.')
            ->headerActions([
                Action::make('done')
                    ->label('Back to trip')
                    ->icon(Heroicon::ArrowUturnLeft)
                    ->color('gray')
                    ->url(fn () => WhdeliverylogResource::getUrl('edit', ['record' => $this->ownerRecord])),
            ])
            ->recordActions([
                Action::make('addinvoice')
                    ->label('Add')
                    ->button()
                    ->size('sm')
                    ->icon(Heroicon::Plus)
                    ->action(fn (Invoice $record) => $this->assignAndNotify(
                        fn () => app(TripAssignment::class)->addToWarehouseTrip($this->ownerTrip(), [$record]),
                        1,
                    )),
            ], position: RecordActionsPosition::BeforeColumns)
            ->toolbarActions([
                BulkActionGroup::make([
                    BulkAction::make('addSelected')
                        ->label('Add to trip')
                        ->icon(Heroicon::PlusCircle)
                        ->color('primary')
                        ->deselectRecordsAfterCompletion()
                        ->action(fn (Collection $records) => $this->assignAndNotify(
                            fn () => app(TripAssignment::class)->addToWarehouseTrip($this->ownerTrip(), $records),
                            $records->count(),
                        )),
                    ExportBulkAction::make()
                        ->label('Export')
                        ->color('success')
                        ->icon(Heroicon::CloudArrowDown)
                        ->exporter(RouteinvoiceExporter::class),
                ]),
            ]);
    }
}
