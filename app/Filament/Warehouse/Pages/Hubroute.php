<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Concerns\ResolvesOwnerTrip;
use App\Filament\Exports\RouteinvoiceExporter;
use App\Filament\Tables\InvoicePickerTable;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;
use App\Models\Invoice;
use App\Services\TripAssignment;
use App\Support\Warehouses\Routes;
use Filament\Actions\Action;
use Filament\Actions\BulkAction;
use Filament\Actions\BulkActionGroup;
use Filament\Actions\ExportBulkAction;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Database\Eloquent\Collection;
use Illuminate\Support\Facades\Auth;

/**
 * Pick warehouse invoices and put them on a hub delivery trip.
 * Opened from a trip's "Assign invoice" button (?ownerRecord={trip id}).
 */
class Hubroute extends Page implements HasTable
{
    use InteractsWithTable;
    use ResolvesOwnerTrip;

    protected string $view = 'filament.warehouse.pages.hubroute';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $title = 'Assign invoices';

    protected function ownerTripQuery(): Builder
    {
        return DeliverylogResource::getEloquentQuery();
    }

    /** Part 55: "Trip MNL12 · 🛣️ MM-Central · 19 boxes of the route waiting" under the title. */
    public function getSubheading(): ?string
    {
        $trip = $this->ownerTripQuery()->find($this->ownerRecord);
        if (! $trip) {
            return null;
        }
        $route = Routes::tripColumn() && $trip->route_id ? Routes::find(Auth::user()?->warehouse_id, (int) $trip->route_id) : null;
        $n = $route ? count(Routes::ids((int) Auth::user()->warehouse_id, Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null, $route->id)) : 0;

        // Part 102 (board 138b): a trip to a hub: the boxes of its Hub areas
        $hub = \App\Support\Trips\AssignFilters::hubOfTrip($trip);
        $h = $hub ? count(\App\Support\Trips\AssignFilters::hubIds((int) Auth::user()->warehouse_id, $hub)) : 0;

        return 'Trip '.$trip->trip_number.($route ? ' · 🛣️ '.$route->name.' · '.$n.' '.($n === 1 ? 'box' : 'boxes').' of the route waiting (tap ✕ on the 🛣️ filter to see every box)' : '')
            .($hub ? ' · 🏠 '.\App\Support\Hubs\HubAreas::name($hub).' · '.$h.' '.($h === 1 ? 'box' : 'boxes').' of its areas waiting (tap ✕ on the 🏠 filter to see every box)' : '');
    }

    /** Part 55 (board 98b): boxes of the trip's route only (the 🛣️ chip; clear it to see every box). */
    protected function routeFilter(): array
    {
        $wh = Auth::user()?->warehouse_id;
        if (! Routes::has($wh)) {
            return [];
        }
        $hub = Auth::user()->logistichub_id ? (int) Auth::user()->logistichub_id : null;

        return [SelectFilter::make('ruta')
            ->label('🛣️ Route')
            ->options(fn () => Routes::of($wh)->pluck('name', 'id')->all() + [0 => 'No route'])
            ->default(fn () => Routes::tripColumn() && $this->ownerRecord ? $this->ownerTripQuery()->whereKey($this->ownerRecord)->value('route_id') : null)
            ->query(fn (Builder $query, array $data) => ($data['value'] ?? null) === null || $data['value'] === ''
                ? $query
                : $query->whereIn('invoices.id', Routes::ids((int) $wh, $hub, (int) $data['value'])))
            ->indicateUsing(fn (array $data) => ($data['value'] ?? null) === null || $data['value'] === '' ? null
                : '🛣️ '.((int) $data['value'] === 0 ? 'No route' : (Routes::find($wh, (int) $data['value'])?->name ?? 'Route')))];
    }

    /** Part 102 (board 138b): boxes of the trip's hub areas (the 🏠 chip; clear it to see every box). */
    protected function hubAreaFilter(): array
    {
        $trip = $this->ownerRecord ? $this->ownerTripQuery()->find($this->ownerRecord) : null;
        $hub = \App\Support\Trips\AssignFilters::hubOfTrip($trip);
        if (! $hub) {
            return [];
        }
        $wh = (int) Auth::user()->warehouse_id;

        return [SelectFilter::make('hubarea')
            ->label('🏠 Hub areas')
            ->options([$hub => \App\Support\Hubs\HubAreas::name($hub)])
            ->default($hub)
            ->query(fn (Builder $query, array $data) => filled($data['value'] ?? null)
                ? $query->whereIn('invoices.id', \App\Support\Trips\AssignFilters::hubIds($wh, (int) $data['value']))
                : $query)
            ->indicateUsing(fn (array $data) => filled($data['value'] ?? null) ? '🏠 '.\App\Support\Hubs\HubAreas::name((int) $data['value']).' areas' : null)];
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(InvoicePickerTable::notOnOpenTrip(InvoicePickerTable::query()
                ->where('warehouse_id', Auth::user()->warehouse_id)
                ->where('is_assigned', false)))
            ->defaultGroup('receiver_name')
            ->groups(InvoicePickerTable::groups())
            ->searchable(InvoicePickerTable::searchable())
            ->columns(InvoicePickerTable::columns())
            ->filters([...$this->routeFilter(), ...$this->hubAreaFilter(), ...InvoicePickerTable::filters()])
            ->deferFilters(false)
            ->striped()
            ->emptyStateIcon(Heroicon::OutlinedInboxStack)
            ->emptyStateHeading('No invoices waiting for a trip')
            ->emptyStateDescription('Every verified invoice is already assigned. Try clearing the filters.')
            ->headerActions([
                Action::make('done')
                    ->label('Back to trip')
                    ->icon(Heroicon::ArrowUturnLeft)
                    ->color('gray')
                    ->url(fn () => DeliverylogResource::getUrl('edit', ['record' => $this->ownerRecord])),
            ])
            ->recordActions([
                Action::make('addinvoice')
                    ->label('Add')
                    ->button()
                    ->size('sm')
                    ->icon(Heroicon::Plus)
                    ->action(fn (Invoice $record) => $this->assignAndNotify(
                        fn () => app(TripAssignment::class)->addToDeliveryTrip($this->ownerTrip(), [$record]),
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
                            fn () => app(TripAssignment::class)->addToDeliveryTrip($this->ownerTrip(), $records),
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
