<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Shared\Pickups\CustomerPickupsPage;
use Illuminate\Support\Facades\Auth;

/** Part 121 (board 151b): Customer pickups. */
class CustomerPickups extends CustomerPickupsPage
{
    protected static ?int $navigationSort = 4;

    protected function isOffice(): bool
    {
        return false;
    }

    public static function canAccess(): bool
    {
        $u = Auth::user();
        if (! parent::canAccess() || ! $u) {
            return false;
        }

        return (\App\Support\Pickups\CustomerPickups::placeOf($u)['type'] ?? null) === 'warehouse';
    }
}
