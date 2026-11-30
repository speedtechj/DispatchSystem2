<?php

namespace App\Filament\Dev\Concerns;

use App\Support\Dev\Dev;
use Illuminate\Support\Facades\Auth;

/** Part 49: every page of the Developer panel is for developers only. */
trait DevOnly
{
    public static function canAccess(): bool
    {
        return Dev::is(Auth::user());
    }
}
