<?php

namespace App\Support\Deliveries;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use App\Support\TripFlow;
use Carbon\CarbonInterface;
use DomainException;
use Illuminate\Support\Str;

/**
 * Part 86 (board 122): deliveries the office saves for the driver. Both go through the same
 * markDelivered as the Driver app, so the consolidator gets Delivered (with the delivery time),
 * the box history shows it, and the trip's progress counts it.
 */
class OfficeDelivery
{
    public const WHY = GalleryPhotos::REASONS;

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
     * "Mark delivered for the driver": the driver sent the photos (phone camera, chat), the office saves them.
     *
     * @param  int[]  $tripinvoiceIds
     * @param  string[]  $photos  paths on the public disk
     */
    public static function markForDriver(Deliverylog $trip, array $tripinvoiceIds, CarbonInterface $at, array $photos, ?string $receivedBy, string $why, User $by): int
    {
        if ($photos === []) {
            throw new DomainException('Add the photos the driver sent.');
        }
        if ($at->gt(now()->addMinute())) {
            throw new DomainException('“Delivered at” can’t be later than now.');
        }
        $driver = static::driverOf($trip);
        $boxes = TripFlow::boxes($trip)->where('is_delivered', false)->whereIn('id', $tripinvoiceIds)->get();
        foreach ($boxes as $box) {
            app(TripAssignment::class)->markDelivered($box, $photos, $driver ?? $by, $at);
            BoxEvents::log((int) $box->invoice_id, 'office', 'Marked delivered for the driver', [
                'user' => $by, 'result' => 'info', 'code' => $box->invoice, 'ref_type' => 'trip', 'ref_id' => $trip->getKey(),
                'detail' => collect([
                    $driver ? 'Driver '.People::name($driver) : null,
                    'delivered '.$at->format('M j, g:i A'),
                    filled($receivedBy) ? 'received by '.trim($receivedBy) : null,
                    count($photos).' '.str('photo')->plural(count($photos)),
                    $why,
                ])->filter()->join(' · '),
            ]);
        }

        return $boxes->count();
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
