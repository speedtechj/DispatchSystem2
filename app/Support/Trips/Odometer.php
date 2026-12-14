<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\User;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 96 (board 128b): the odometer when the driver taps "I take the trip" (start) and
 * "Back at the hub" (end), with a photo. Driven km = end − start. The office can fix it (written down).
 */
class Odometer
{
    /** More than this in one trip is surely a typing mistake. */
    public const MAX_TRIP_KM = 2000;

    public static function ready(): bool
    {
        static $ready;

        return $ready ??= Schema::hasColumn('deliverylogs', 'odo_start');
    }

    /** Why this number can't be right, or null. $kind: start or end. */
    public static function problem(Deliverylog $trip, string $kind, int $km): ?string
    {
        if ($km <= 0 || $km > 9_999_999) {
            return 'Type the number on the odometer.';
        }
        if ($kind === 'end' && $trip->odo_start) {
            if ($km < $trip->odo_start) {
                return 'This number is smaller than when you left ('.number_format($trip->odo_start).'). Check the odometer again.';
            }
            if ($km - $trip->odo_start > self::MAX_TRIP_KM) {
                return 'That is '.number_format($km - $trip->odo_start).' km in one trip. Check the odometer again.';
            }
        }

        return null;
    }

    public static function set(Deliverylog $trip, string $kind, int $km, ?string $photo = null): void
    {
        if (! static::ready() || ! in_array($kind, ['start', 'end'], true)) {
            return;
        }
        $trip->forceFill(['odo_'.$kind => $km, 'odo_'.$kind.'_at' => now()] + ($photo ? ['odo_'.$kind.'_photo' => $photo] : []))->saveQuietly();
    }

    public static function driven(Deliverylog $trip): ?int
    {
        if (! static::ready() || ! $trip->odo_start || ! $trip->odo_end || $trip->odo_end < $trip->odo_start) {
            return null;
        }

        return (int) ($trip->odo_end - $trip->odo_start);
    }

    /** The office fixes the numbers: written in the trip history (who, old → new, why). */
    public static function fix(Deliverylog $trip, ?int $start, ?int $end, string $why, ?User $by): void
    {
        $old = static::text($trip->odo_start, $trip->odo_end);
        $trip->forceFill([
            'odo_start' => $start, 'odo_end' => $end,
            'odo_start_at' => $start ? ($trip->odo_start_at ?? now()) : null,
            'odo_end_at' => $end ? ($trip->odo_end_at ?? now()) : null,
        ])->saveQuietly();
        if (GoingTo::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'odometer', 'from' => $old, 'to' => static::text($start, $end),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => 0, 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
    }

    public static function text(?int $start, ?int $end): string
    {
        return ($start ? number_format($start) : '—').' → '.($end ? number_format($end) : '—');
    }

    public static function photoUrl(?string $path): ?string
    {
        return $path ? \Illuminate\Support\Facades\Storage::disk('public')->url($path) : null;
    }
}
