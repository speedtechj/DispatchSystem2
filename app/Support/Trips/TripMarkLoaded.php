<?php

namespace App\Support\Trips;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Services\TripAssignment;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use App\Support\Transfers\MarkLoaded;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Str;

/**
 * Part 123 (board 155b): a delivery trip marks boxes that are not loaded as loaded, by hand (e.g. removed by mistake,
 * assigned again, already on the truck). Same as a Load truck scan: who, when, and "on the road" once all are loaded.
 * On a partner hub's trip it is the hub's loaded mark. Settings › Trip rules: Off · Anyone · Office only.
 */
class TripMarkLoaded
{
    public const KEY = 'trips.mark_loaded';

    public static function level(): string
    {
        $v = (string) (AppSetting::get(static::KEY, 'office') ?? 'office');

        return isset(MarkLoaded::LEVELS[$v]) ? $v : 'office';
    }

    public static function setLevel(string $level): void
    {
        AppSetting::put(static::KEY, isset(MarkLoaded::LEVELS[$level]) ? $level : 'office');
    }

    public static function allowed(?User $u): bool
    {
        return match (static::level()) {
            'off' => false,
            'office' => MarkLoaded::isOffice($u),
            default => (bool) $u,
        };
    }

    /** Not on a locked trip. */
    public static function open(Deliverylog $trip): bool
    {
        return ! $trip->is_lock;
    }

    /** Is this row on the trip as the partner hub's trip (its hub loaded mark)? */
    public static function atHub(Tripinvoice $row, Deliverylog $trip): bool
    {
        return (int) $row->deliveryloghub_id === (int) $trip->id && (int) $row->deliverylog_id !== (int) $trip->id;
    }

    /** The boxes of this trip that are not loaded yet (not delivered). */
    public static function query(Deliverylog $trip): Builder
    {
        $not = fn ($col) => fn ($q) => $q->where($col, false)->orWhereNull($col);

        return Tripinvoice::query()
            ->where(fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $trip->id)->where($not('is_loaded')))
                ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $trip->id)->where('deliverylog_id', '!=', $trip->id)->where($not('is_loaded_hub'))))
            ->where($not('is_delivered'));
    }

    public static function count(Deliverylog $trip): int
    {
        return static::query($trip)->count();
    }

    public static function can(Tripinvoice $row, Deliverylog $trip): bool
    {
        return static::query($trip)->whereKey($row->getKey())->exists();
    }

    /** Mark loaded. Returns how many changed. */
    public static function mark(Deliverylog $trip, iterable $rows, User $by, ?string $reason = null): int
    {
        $reason = filled($reason) ? Str::limit(trim($reason), 200, '') : null;
        $ids = static::query($trip)->whereIn('id', collect($rows)->map(fn ($r) => $r instanceof Tripinvoice ? $r->getKey() : $r)->all())->pluck('id');
        $n = 0;
        foreach (Tripinvoice::whereIn('id', $ids)->get() as $row) {
            $hub = static::atHub($row, $trip);
            app(TripAssignment::class)->markLoaded($row, atHub: $hub);   // the same as a Load truck scan
            $row->forceFill(['loaded_by' => $by->id, 'loaded_at' => now()])->saveQuietly();
            BoxEvents::log($row->invoice_id, 'office', 'Loaded by hand', ['user' => $by, 'result' => 'ok',
                'detail' => 'On trip '.$trip->trip_number.($hub ? ' (hub)' : '').' · marked by hand'.($reason ? ' · '.$reason : ''),
                'ref_type' => 'trip', 'ref_id' => $trip->id]);
            $n++;
        }
        if ($n) {
            Activity::write(['kind' => 'trip', 'action' => 'mark_loaded', 'subject_type' => 'delivery trip', 'subject_id' => $trip->id,
                'label' => 'Trip '.$trip->trip_number, 'note' => $n.' '.Str::plural('box', $n).' marked loaded by hand'.($reason ? ' · '.$reason : '')], $by->id);
        }

        return $n;
    }
}
