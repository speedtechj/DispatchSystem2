<?php

namespace App\Filament\Warehouse\Resources\Deliverylogs\Pages;

use App\Filament\Shared\Trips\EditsTrip;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;
use App\Models\Tripinvoice;
use App\Services\TripAssignment;
use Filament\Resources\Pages\EditRecord;
use Illuminate\Support\Facades\DB;

class EditDeliverylog extends EditRecord
{
    use EditsTrip;
    use \App\Filament\Shared\Trips\ConfirmsGoingTo; // Part 91

    protected static string $resource = DeliverylogResource::class;

    /** Truck on the trip before this save, so we only swap when it actually changed. */
    protected ?int $previousTruckId = null;

    protected function getRedirectUrl(): string
    {
        return $this->getResource()::getUrl('index');
    }

    protected function beforeSave(): void
    {
        $this->previousTruckId = $this->record->getOriginal('truck_id');
        $this->askBeforeGoingTo(); // Part 91: ask first when Going To changed
    }

    protected function afterSave(): void
    {
        DB::transaction(function (): void {
            app(TripAssignment::class)->swapTruck($this->previousTruckId, $this->record->truck_id);

            // Boxes on this trip now go to the (possibly new) destination hub.
            Tripinvoice::where('deliverylog_id', $this->record->id)
                ->update(['logistichub_id' => $this->record->assigned_to]);
        });
        $this->noteGoingTo(); // Part 91: written down on the trip and in every box's history
    }
}
