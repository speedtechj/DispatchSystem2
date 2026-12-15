<?php

namespace App\Support\Photos;

use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;

/**
 * Part 95 (board 131): who may add and delete photos in Box photos.
 * Admin / Warehouse: every step (now with Delivery); only super_admin deletes (as before).
 * Partner hub: their own boxes only, the hub's steps only, and may delete what their hub uploaded.
 */
class PhotoRights
{
    /** The steps of a partner hub. Unload, Load and WH transfer belong to the main hub. */
    public const HUB_STEPS = ['hub_receive', 'hub_load', 'return', 'delivery'];

    public static function hub(?User $user): ?Logistichub
    {
        static $memo = [];
        // Part 99b: in the Admin and Warehouse panels everyone works as the main hub,
        // even when their account is linked to a partner hub. Partner hub rules are for the Company panel.
        if (in_array(\Filament\Facades\Filament::getCurrentPanel()?->getId(), ['admin', 'warehouse'], true)) {
            return null;
        }
        $id = (int) $user?->logistichub_id;
        if (! $id) {
            return null;
        }
        $hub = $memo[$id] ??= Logistichub::find($id) ?? false;

        return $hub && $hub->is_company ? $hub : null;
    }

    /** @return array<string, string> step => label */
    public static function steps(?User $user): array
    {
        $all = collect(BoxPhoto::SHORT)->except('chat');

        return (static::hub($user) ? $all->only(self::HUB_STEPS) : $all)->all();
    }

    /** A partner hub adds photos to its own boxes only. */
    public static function ownsBox(?User $user, Invoice $box): bool
    {
        $hub = static::hub($user);

        return ! $hub || Tripinvoice::where('invoice_id', $box->id)->where('logistichub_id', $hub->id)->exists();
    }

    /** The delivery trip the box is on (latest), for the Delivery step. */
    public static function deliveryRow(Invoice $box): ?Tripinvoice
    {
        return Tripinvoice::where('invoice_id', $box->id)
            ->where(fn ($q) => $q->whereNotNull('deliverylog_id')->orWhereNotNull('deliveryloghub_id'))
            ->latest('id')->first();
    }

    /** Partner hub: photos taken or added by someone of their hub (even if super_admin). Main hub: super_admin, any scan photo. */
    public static function canDelete(?User $user, BoxPhoto $photo): bool
    {
        if (! $user) {
            return false;
        }
        // a partner hub: only what their hub uploaded, whatever their role
        if ($hub = static::hub($user)) {
            return (int) $photo->user?->logistichub_id === (int) $hub->id;
        }

        return $user->hasRole('super_admin');
    }

    /** "Delivered · Dec 14, 10:42 AM" or "Not delivered yet · Trip 011553", for the Delivery step. */
    public static function deliveryStatus(?Invoice $box): ?array
    {
        $row = $box ? static::deliveryRow($box) : null;
        if (! $row) {
            return null;
        }
        $trip = $row->deliveryloghub_id ? $row->hubTrip?->trip_number : $row->deliverylog?->trip_number;

        return $row->is_delivered
            ? ['done' => true, 'text' => 'Delivered'.($row->delivered_at ? ' · '.\Illuminate\Support\Carbon::parse($row->delivered_at)->format('M j, g:i A') : '').'. Photo only: shown under Delivered with the driver’s photos. The driver’s photos stay. Nothing is sent.']
            : ['done' => false, 'text' => 'Not delivered yet'.($trip ? ' · Trip '.$trip : '').'. Photo only: the status stays not delivered. Nothing is sent to the consolidator. The driver still marks it in the app.'];
    }
}
