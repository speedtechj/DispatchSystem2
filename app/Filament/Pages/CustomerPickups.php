<?php

namespace App\Filament\Pages;

use App\Filament\Shared\Pickups\CustomerPickupsPage;
use Illuminate\Support\Facades\Auth;

/** Part 121 (board 151b): Customer pickups. */
class CustomerPickups extends CustomerPickupsPage
{
    protected static ?int $navigationSort = 4;

    protected function isOffice(): bool
    {
        return true;
    }

    public static function canAccess(): bool
    {
        $u = Auth::user();
        if (! parent::canAccess() || ! $u) {
            return false;
        }

        return $u && ($u->is_admin || $u->hasRole('super_admin'));
    }
}
