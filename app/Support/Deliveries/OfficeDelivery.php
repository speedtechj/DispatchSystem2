<?php

namespace App\Support\Deliveries;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use App\Support\TripFlow;
use Illuminate\Support\Str;

/**
 * Part 86 (board 122): the trip's driver and boxes for the office's forms, and the old "Add Picture"
 * through the same markDelivered as the Driver app (Delivered status, time, box history).
 * Part 88: "Mark delivered for the driver" was taken out.
 */
class OfficeDelivery
{
    /** The driver of the trip: the crew member whose role or position says driver, else the first one. */
    public static function driverOf(Deliverylog $trip): ?User
    {
        $crew = TripFlow::crew($trip);
        $driver = $crew->first(fn ($c) => Str::contains(Str::lower((string) ($c->role ?? $c->user?->workposition?->position_description)), 'driver'));

        return ($driver ?? $crew->first())?->user;
    }

    /** The boxes still to deliver on the trip, for the office's picker: [tripinvoice id => "0141790 · Ben Reyes"]. */
    public static function options(Deliverylog $trip): array
    {
        return TripFlow::boxes($trip)->with('invdata:id,receiver_name')->where('is_delivered', false)->orderBy('invoice')->get()
            ->mapWithKeys(fn (Tripinvoice $t) => [$t->id => $t->invoice.' · '.Str::title((string) $t->invdata?->receiver_name)])->all();
    }

    /**
     * The old "Add Picture" on Delivery Invoice: it saved the photos with a plain query, so the box
     * was delivered without a time, without the box itself (invoices) and without the Delivered status.
     *
     * @param  string[]  $photos
     */
    public static function addPicture(Tripinvoice $box, array $photos, User $by): void
    {
        $photos = array_values(array_filter($photos));
        if ($box->is_delivered) {
            $box->update(['delivery_picture' => $photos]);

            return;
        }
        app(TripAssignment::class)->markDelivered($box, $photos, $by);
        BoxEvents::log((int) $box->invoice_id, 'office', 'Delivered with Add Picture', [
            'user' => $by, 'result' => 'info', 'code' => $box->invoice,
            'detail' => count($photos).' '.str('photo')->plural(count($photos)).' · Delivery Invoice',
        ]);
    }
}
