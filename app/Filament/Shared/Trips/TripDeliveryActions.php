<?php

namespace App\Filament\Shared\Trips;

use Filament\Actions\Action;

/**
 * Part 86 (board 122): on the Edit trip page, for the office (Admin and Warehouse) when the driver calls:
 * "Allow gallery photos" and "Turn off". Part 88: "Mark delivered for the driver" was taken out
 * (the driver delivers in the app, always with proof of delivery).
 */
trait TripDeliveryActions
{
    protected function officeCanHelpDriver(): bool
    {
        return GalleryActions::canHelp() && GalleryActions::ownsTrip($this->record ?? null); // Part 142
    }

    /** @return Action[] */
    protected function driverHelpActions(): array
    {
        if (! $this->officeCanHelpDriver()) {
            return [];
        }

        return [GalleryActions::allow()->record($this->record), GalleryActions::turnOff()->label('Turn off gallery photos')->record($this->record)];
    }
}
