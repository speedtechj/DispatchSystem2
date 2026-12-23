<?php

namespace App\Support\Transfers;

use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Activity\Activity;
use App\Support\Connectors\Hooks;
use App\Support\Connectors\Recorder;
use Illuminate\Support\Facades\Schema;

/**
 * Part 128 (board 159): the truck of a warehouse transfer left. Until then the trip is Loading (even with every box
 * loaded, by Sort or Warehouse load) and the consolidators get nothing. On 🚚 Truck left (or Lock, or the first box
 * received at the other warehouse) every loaded box gets "In transit to provincial hub" (10-minute hold), once.
 */
class TruckLeft
{
    public static function ready(): bool
    {
        static $ok = null;

        return $ok ??= Schema::hasColumn('whdeliverylogs', 'left_at');
    }

    public static function left(?Whdeliverylog $t): bool
    {
        return ! static::ready() || ! $t || $t->left_at !== null;
    }

    public static function leftById(?int $tripId): bool
    {
        return ! static::ready() || ! $tripId || Whdeliverylog::query()->whereKey($tripId)->whereNotNull('left_at')->exists();
    }

    /** Mark it left and send the waiting statuses. $how: button, lock, receive. */
    public static function mark(Whdeliverylog $t, ?User $by = null, string $how = 'button'): bool
    {
        if (! static::ready()) {
            return false;
        }
        $t = Whdeliverylog::query()->find($t->id);
        if (! $t || $t->left_at) {
            return false;
        }
        $t->forceFill(['left_at' => now(), 'left_by' => $by?->id])->saveQuietly();
        try {
            if (Recorder::ready() && Recorder::links()) {
                // every loaded box (received ones too: In transit goes before Arrived)
                Whtripinvoice::query()->where('whdeliverylog_id', $t->id)->where('is_loaded', true)
                    ->get()->each(fn (Whtripinvoice $w) => Hooks::transferOut($w));
            }
        } catch (\Throwable $e) {
            report($e);
        }
        try {
            Activity::write(['kind' => 'trip', 'action' => 'truck_left', 'subject_type' => 'warehouse trip', 'subject_id' => $t->id,
                'label' => 'Transfer '.$t->trip_number, 'note' => ['button' => 'Truck left', 'lock' => 'Left (locked)', 'receive' => 'Left (receiving started)'][$how] ?? 'Truck left'], $by?->id);
        } catch (\Throwable $e) {
            report($e);
        }

        return true;
    }

    /** Hook: the first box received at the other warehouse, and the truck was not marked as left. Never stops the scan. */
    public static function onBoxSaved(Whtripinvoice $w): void
    {
        try {
            if ($w->wasChanged('is_unloaded') && $w->is_unloaded && $w->whdeliverylog_id && ! static::leftById((int) $w->whdeliverylog_id)
                && ($t = Whdeliverylog::query()->find($w->whdeliverylog_id))) {
                static::mark($t, null, 'receive');
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** Hook: the trip was locked = the truck left. */
    public static function onTripUpdated(Whdeliverylog $t): void
    {
        try {
            if ($t->wasChanged('is_lock') && $t->is_lock && ! static::left($t)) {
                static::mark($t, \Illuminate\Support\Facades\Auth::user(), 'lock');
            }
        } catch (\Throwable $e) {
            report($e);
        }
    }

    /** Not left yet (pressed by mistake): only before anything is received; statuses still waiting are not sent. */
    public static function undo(Whdeliverylog $t): bool
    {
        if (! static::ready() || ! $t->left_at || Whtripinvoice::where('whdeliverylog_id', $t->id)->where('is_unloaded', true)->exists()) {
            return false;
        }
        Whtripinvoice::where('whdeliverylog_id', $t->id)->pluck('id')->each(fn ($id) => Recorder::cancelWaiting('whload:'.$id));
        Whdeliverylog::whereKey($t->id)->first()?->forceFill(['left_at' => null, 'left_by' => null])->saveQuietly();

        return true;
    }
}
