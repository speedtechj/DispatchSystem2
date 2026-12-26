<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Shared\WarehouseTripScanPage;
use App\Models\Whdeliverylog;
use BackedEnum;
use Filament\Support\Icons\Heroicon;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/** Receive boxes from a truck arriving at this warehouse. */
class Whunloaded extends WarehouseTripScanPage
{
    protected static bool $unloading = true;

    protected static ?string $navigationLabel = 'Unload Truck';

    protected static ?string $title = 'Unload Truck';

    protected static string|UnitEnum|null $navigationGroup = 'Warehouse';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowDownTray;

    protected function tripOptionsQuery(): Builder
    {
        // Part 81: only trips with boxes still to unload here, new-system trips only
        return \App\Support\Trips\ScanTrips::limit(Whdeliverylog::query(), 'transfer')->where('warehouse_id', Auth::user()->warehouse_id)
            ->whereHas('whtripinvoices', fn ($w) => $w->where(fn ($n) => $n->where('is_unloaded', false)->orWhereNull('is_unloaded')))
            // Part 149: not a truck that has not left yet: no Truck left, not locked, and it leaves on a later day
            ->when(\App\Support\Transfers\TruckLeft::ready(), fn ($q) => $q->where(fn ($l) => $l->whereNotNull('left_at')->orWhere('is_lock', true)
                ->orWhereNull('departure_date')->orWhereDate('departure_date', '<=', today())));
    }

    protected function scanTripQuery(): Builder
    {
        return Whdeliverylog::query()->where('warehouse_id', Auth::user()->warehouse_id);
    }
}
