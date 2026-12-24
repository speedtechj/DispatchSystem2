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
use Filament\Schemas\Components\Grid;
use Filament\Schemas\Components\Group;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\View;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Forms\Components\ViewField;
use App\Support\Transfers\TransferPlan;
use Illuminate\Support\Carbon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;

class WhdeliverylogForm
{
    public static function configure(Schema $schema): Schema
    {
        // Part 136 (board 163d): New warehouse transfer: 1 where the boxes go (cards), 2 truck and dates, and a summary
        return $schema
            ->components([
                Grid::make(['default' => 1, 'lg' => 3])->columnSpanFull()->schema([
                    Group::make([
                        Section::make('Where are the boxes going?')
                            ->description('Other warehouses · most boxes first · boxes on the floor here, not on a trip')
                            ->schema([
                                // an account with no warehouse (the office) picks where the truck leaves from
                                Select::make('user_whid')
                                    ->label('From warehouse')
                                    ->options(fn () => Warehouse::query()->orderBy('name')->pluck('name', 'id'))
                                    ->visible(fn () => ! Auth::user()?->warehouse_id)
                                    ->required(fn () => ! Auth::user()?->warehouse_id)
                                    ->live(),
                                ViewField::make('warehouse_id')
                                    ->hiddenLabel()
                                    ->view('filament.transfers.pick-warehouse')
                                    ->viewData(fn (Get $get) => ['plan' => static::plan(static::from($get)),
                                        'here' => Auth::user()?->warehouse_id ? Warehouse::whereKey(Auth::user()->warehouse_id)->value('name') : null])
                                    ->in(fn (Get $get) => collect(static::plan(static::from($get)))->pluck('id')->all())
                                    ->validationMessages(['required' => 'Pick the warehouse the boxes go to.', 'in' => 'Pick another warehouse: a truck cannot go to its own warehouse.'])
                                    ->live()
                                    ->afterStateUpdated(function ($state, Get $get, Set $set) {
                                        $w = collect(static::plan(static::from($get)))->firstWhere('id', (int) $state);
                                        if ($w && blank($get('delivery_date'))) {
                                            $set('delivery_date', Carbon::parse($get('departure_date') ?: today())->addDays($w['days'])->toDateString());
                                        }
                                    })
                                    ->required(),
                            ]),
                        Section::make('Truck and dates')->columns(['default' => 1, 'md' => 3])->schema([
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
                                ->helperText('Free trucks of your warehouse')
                                ->live()
                                ->required(),
                            DatePicker::make('departure_date')
                                ->native()
                                ->default(fn () => today()->toDateString())
                                ->live()
                                ->required(),
                            DatePicker::make('delivery_date')
                                ->native()
                                ->helperText(function (Get $get) {
                                    $w = collect(static::plan(static::from($get)))->firstWhere('id', (int) $get('warehouse_id'));

                                    return $w ? 'Trips to '.$w['name'].' usually take '.$w['days'].' '.($w['days'] === 1 ? 'day' : 'days') : null;
                                })
                                ->live()
                                ->required(),
                        ]),
                    ])->columnSpan(['lg' => 2]),
                    View::make('filament.transfers.new-summary')->columnSpan(['lg' => 1])->viewData(function (Get $get) {
                        $w = collect(static::plan(static::from($get)))->firstWhere('id', (int) $get('warehouse_id'));
                        $fmt = fn ($d) => $d ? Carbon::parse($d)->format('M j') : null;

                        return [
                            'from' => static::from($get) ? Warehouse::whereKey(static::from($get))->value('name') : null,
                            'to' => $w['name'] ?? null,
                            'truck' => $get('truck_id') ? Truck::whereKey($get('truck_id'))->value('plate_no') : null,
                            'leaves' => $fmt($get('departure_date')), 'arrives' => $fmt($get('delivery_date')),
                            'waiting' => $w ? number_format($w['boxes']).' '.($w['boxes'] === 1 ? 'box' : 'boxes').($w['sections'] ? ' · '.collect($w['sections'])->map(fn ($x) => $x['code'].' '.$x['n'])->implode(', ') : '') : null,
                        ];
                    }),
                ]),
            ]);
    }

    /** Part 136: the warehouse the truck leaves from: the account's, or the one picked (office). */
    public static function from(?Get $get = null): ?int
    {
        return Auth::user()?->warehouse_id ?: ($get && $get('user_whid') ? (int) $get('user_whid') : null);
    }

    /** @var array<string, array> */
    protected static array $plans = [];

    public static function plan(?int $from): array
    {
        return static::$plans[spl_object_id(app()).':'.(int) $from] ??= TransferPlan::destinations($from); // once per request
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
