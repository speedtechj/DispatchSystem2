<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Shared\Trips\PlanTripsPage;

/** Plan trips of the warehouse; Direct can be planned by route (Part 56). */
class PlanTrips extends PlanTripsPage
{
    protected static bool $routes = true;
}
