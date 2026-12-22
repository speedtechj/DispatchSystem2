<?php

namespace App\Support\Transfers;

use App\Models\AppSetting;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Support\Activity\Activity;
use App\Support\Boxes\BoxEvents;
use Illuminate\Support\Str;

/**
 * Part 122 (board 154): a warehouse transfer trip can mark boxes as loaded by hand (e.g. sorted with Sort to trips,
 * already on the truck). Settings › Trip rules: Off (scan only) · Anyone · Office only.
 */
class MarkLoaded
{
    public const KEY = 'transfers.mark_loaded';

    public const LEVELS = ['off' => 'Off', 'anyone' => 'Anyone', 'office' => 'Office only'];

    public static function level(): string
    {
        $v = (string) (AppSetting::get(static::KEY, 'anyone') ?? 'anyone');

        return isset(static::LEVELS[$v]) ? $v : 'anyone';
    }

    public static function setLevel(string $level): void
    {
        AppSetting::put(static::KEY, isset(static::LEVELS[$level]) ? $level : 'anyone');
    }

    /** The office: an admin account (the super_admin role alone is not enough). */
    public static function isOffice(?User $u): bool
    {
        return (bool) ($u && ($u->is_admin || $u->panelcategory?->code === 'adm'));
    }

    public static function allowed(?User $u): bool
    {
        return match (static::level()) {
            'off' => false,
            'office' => static::isOffice($u),
            default => (bool) $u,
        };
    }

    /** Not when the trip is locked, closed, or the other warehouse started receiving it. */
    public static function open(Whdeliverylog $trip): bool
    {
        return $trip->is_active && ! $trip->is_lock && ! $trip->whtripinvoices()->where('is_unloaded', true)->exists();
    }

    /** Mark these rows (whtripinvoices) loaded: by this person, now, "by hand". Returns how many changed. */
    public static function mark(iterable $rows, User $by, ?string $reason = null): int
    {
        $n = 0;
        $reason = filled($reason) ? Str::limit(trim($reason), 200, '') : null;
        foreach ($rows as $row) {
            if ($row->is_loaded || $row->is_unloaded) {
                continue;
            }
            $row->forceFill(['is_loaded' => true, 'loaded_by' => $by->id, 'loaded_at' => now(), 'user_id' => $by->id])->save();
            $trip = $row->whdeliverylog;
            BoxEvents::log($row->invoice_id, 'office', 'Loaded by hand', ['user' => $by, 'result' => 'ok',
                'detail' => 'On transfer '.($trip?->trip_number ?? '#'.$row->whdeliverylog_id).' · marked by hand'.($reason ? ' · '.$reason : ''),
                'ref_type' => 'whtrip', 'ref_id' => $row->whdeliverylog_id]);
            $n++;
        }
        if ($n) {
            $first = collect($rows)->first();
            Activity::write(['kind' => 'trip', 'action' => 'mark_loaded', 'subject_type' => 'warehouse trip', 'subject_id' => $first?->whdeliverylog_id,
                'label' => 'Transfer '.($first?->whdeliverylog?->trip_number ?? ''), 'note' => $n.' '.Str::plural('box', $n).' marked loaded by hand'.($reason ? ' · '.$reason : '')], $by->id);
        }

        return $n;
    }
}
