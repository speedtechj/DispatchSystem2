<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 91 (board 126): changing where a trip goes (Direct ↔ partner hub) still moves all its boxes,
 * but the office confirms first (from → to, how many boxes, why) and it is written down: on the trip
 * and in every box's history.
 */
class GoingTo
{
    public static function ready(): bool
    {
        return Schema::hasTable('trip_changes');
    }

    /** "Main hub · Direct" or "Tarlac hub". */
    public static function label(Deliverylog $trip, ?int $hubId): string
    {
        $name = $hubId ? (string) Logistichub::whereKey($hubId)->value('hub_name') : '—';

        return (int) $hubId === (int) $trip->logistichub_id ? $name.' · Direct' : $name;
    }

    /** ['boxes' => 94, 'delivered' => 12] */
    public static function counts(Deliverylog $trip): array
    {
        $q = Tripinvoice::where('deliverylog_id', $trip->id);

        return ['boxes' => (clone $q)->count(), 'delivered' => (clone $q)->where('is_delivered', true)->count()];
    }

    /** Write it down, after the save moved the boxes. */
    public static function record(Deliverylog $trip, ?int $fromHub, ?int $toHub, string $why, ?User $by): void
    {
        $from = static::label($trip, $fromHub);
        $to = static::label($trip, $toHub);
        if ((int) $toHub === (int) $trip->logistichub_id && ($r = \App\Support\Warehouses\Routes::ofTrip($trip->fresh()))) {
            $to .= ' · route '.$r->name; // Part 91b
        }
        $ids = Tripinvoice::where('deliverylog_id', $trip->id)->pluck('invoice_id')->filter()->unique()->values();
        if (static::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'going_to', 'from' => mb_substr($from, 0, 120), 'to' => mb_substr($to, 0, 120),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => $ids->count(), 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
        if ($ids->isNotEmpty()) {
            BoxEvents::many($ids, 'office', 'Moved to '.$to.' (Trip '.$trip->trip_number.')', [
                'user' => $by, 'result' => 'info', 'ref_type' => 'trip', 'ref_id' => $trip->id,
                'detail' => 'was '.$from.' · '.trim($why),
            ]);
        }
    }

    /** The changes of a trip, newest first: "Dec 14, 8:55 AM · Jay · 94 boxes moved · why". */
    public static function history(Deliverylog $trip): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $rows = DB::table('trip_changes')->where('deliverylog_id', $trip->id)->orderByDesc('id')->limit(20)->get();
        $users = User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');

        return $rows->map(fn ($r) => [
            // Part 93: the office marked the trip as left (driver did not tap "I take the trip")
            'title' => match ($r->field) {
                'left' => 'Marked as left at '.$r->to.' (driver did not tap “I take the trip”)',
                'odometer' => 'Odometer fixed: was '.$r->from.', now '.$r->to, // Part 96
                default => 'Going To changed: '.$r->from.' → '.$r->to,
            },
            'meta' => collect([
                \Illuminate\Support\Carbon::parse($r->created_at)->format('M j, g:i A'),
                isset($users[$r->user_id]) ? People::name($users[$r->user_id]) : null,
                $r->field === 'odometer' ? null : $r->boxes.' '.str('box')->plural($r->boxes).($r->field === 'left' ? ' on the truck' : ' moved'),
                '“'.$r->why.'”',
            ])->filter()->join(' · '),
        ]);
    }
}
