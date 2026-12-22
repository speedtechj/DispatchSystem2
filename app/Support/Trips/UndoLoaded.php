<?php

namespace App\Support\Trips;

use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use App\Support\Transfers\MarkLoaded;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Str;

/**
 * Part 123 (board 155): a delivery trip sets loaded boxes back to "not loaded". The box stays on the trip
 * (no Remove, so no re-assign). On a partner hub's trip it is the hub's loaded mark. Settings › Trip rules: Off · Anyone · Office only.
 */
class UndoLoaded
{
    public const KEY = 'trips.undo_loaded';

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

    /** The loaded boxes of this trip that can be undone (not delivered; a returned box is no longer on the trip). */
    public static function query(Deliverylog $trip): Builder
    {
        return Tripinvoice::query()
            ->where(fn ($q) => $q->where(fn ($w) => $w->where('deliverylog_id', $trip->id)->where('is_loaded', true))
                ->orWhere(fn ($w) => $w->where('deliveryloghub_id', $trip->id)->where('deliverylog_id', '!=', $trip->id)->where('is_loaded_hub', true)))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    public static function count(Deliverylog $trip): int
    {
        return static::query($trip)->count();
    }

    public static function can(Tripinvoice $row, Deliverylog $trip): bool
    {
        return static::query($trip)->whereKey($row->getKey())->exists();
    }

    /** Back to not loaded. Returns how many changed. */
    public static function undo(Deliverylog $trip, iterable $rows, User $by, string $reason): int
    {
        $reason = Str::limit(trim($reason), 200, '');
        $ids = static::query($trip)->whereIn('id', collect($rows)->map(fn ($r) => $r instanceof Tripinvoice ? $r->getKey() : $r)->all())->pluck('id');
        $n = 0;
        foreach (Tripinvoice::whereIn('id', $ids)->get() as $row) {
            $hub = static::atHub($row, $trip);
            $row->forceFill($hub ? ['is_loaded_hub' => false] : ['is_loaded' => false, 'loaded_at' => null, 'loaded_by' => null])->save();
            BoxEvents::log($row->invoice_id, 'office', 'Loaded undone', ['user' => $by, 'result' => 'warn',
                'detail' => 'Trip '.$trip->trip_number.' · back to not loaded'.($hub ? ' (hub)' : '').' · '.$reason,
                'ref_type' => 'trip', 'ref_id' => $trip->id]);
            $n++;
        }
        if ($n) {
            Activity::write(['kind' => 'trip', 'action' => 'undo_loaded', 'subject_type' => 'delivery trip', 'subject_id' => $trip->id,
                'label' => 'Trip '.$trip->trip_number, 'note' => $n.' '.Str::plural('box', $n).' back to not loaded · '.$reason], $by->id);
        }

        return $n;
    }
}
