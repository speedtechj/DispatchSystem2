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
