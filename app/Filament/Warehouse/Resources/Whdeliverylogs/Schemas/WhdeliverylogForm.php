<?php

namespace App\Filament\Warehouse\Resources\Whdeliverylogs\Schemas;

use App\Models\Truck;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Forms\Components\Toggle;
use Filament\Forms\Components\ToggleButtons;
use Filament\Schemas\Components\Utilities\Get;
use App\Models\Warehouse;
use App\Support\Hubs\HubBoxes;
use Filament\Schemas\Schema;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;

class WhdeliverylogForm
{
    public static function configure(Schema $schema): Schema
    {
        return $schema
            ->components([
                Select::make('truck_id')
                    ->searchable()
                    ->preload()
                    ->options(fn ($record) => \App\Support\Rentals::usable(Truck::query()
                        ->where('is_assigned', 0)
                        ->where('logistichub_id', '=', Auth::user()->logistichub_id)
                        ->where('is_active', 1))
                        ->pluck('plate_no', 'id')
                        // Part 97: the trip's own truck is in use (assigned), so it was missing here and showed as its number
                        ->union($record?->truck_id ? Truck::whereKey($record->truck_id)->pluck('plate_no', 'id') : []))
                    ->getOptionLabelUsing(fn ($value) => Truck::whereKey($value)->value('plate_no') ?? $value)
                    ->label('Truck')
                    ->required(),
                // Part 134 (board 163b): the other warehouses as chips with the boxes waiting for each, most boxes first
                ToggleButtons::make('warehouse_id')
                    ->inline()
                    ->options(fn () => static::warehouseChoices())
                    ->label('Warehouse')
                    ->helperText(fn (Get $get) => static::waitingText($get('warehouse_id')))
                    ->live()
                    ->required(),
                DatePicker::make('departure_date')
                    ->native()
                    ->required(),
                DatePicker::make('delivery_date')
                    ->native()
                    ->required(),
            ]);
    }

    /** Part 134: "Tarlac warehouse · 37" for each other warehouse, most boxes first. */
    public static function warehouseChoices(): array
    {
        $counts = HubBoxes::forWarehouses(Auth::user()?->warehouse_id);
        $names = Warehouse::query()->when(Auth::user()?->warehouse_id, fn (Builder $q, $id) => $q->where('id', '!=', $id))->orderBy('name')->pluck('name', 'id');

        return $names->sortBy(fn ($n, $id) => [-($counts[$id]['boxes'] ?? 0), mb_strtolower((string) $n)])
            ->mapWithKeys(fn ($n, $id) => [$id => $counts->isEmpty() ? $n : $n.' · '.($counts[$id]['boxes'] ?? 0)])->all();
    }

    /** Part 134: "37 boxes waiting for Tarlac warehouse · in sections T (25), N (12)". */
    public static function waitingText(mixed $warehouseId): string
    {
        $counts = HubBoxes::forWarehouses(Auth::user()?->warehouse_id);
        if (! $warehouseId) {
            return $counts->isEmpty() ? '' : 'Other warehouses · most boxes first · boxes waiting here, not on a trip';
        }
        $r = $counts[(int) $warehouseId] ?? null;
        $name = Warehouse::whereKey($warehouseId)->value('name') ?? 'this warehouse';
        if (! $r || ! $r['boxes']) {
            return 'No boxes waiting for '.$name.' in a section.';
        }

        return $r['boxes'].' '.($r['boxes'] === 1 ? 'box' : 'boxes').' waiting for '.$name.' · in sections '
            .collect($r['sections'])->filter()->map(fn ($n, $c) => $c.' ('.$n.')')->implode(', ');
    }
}
