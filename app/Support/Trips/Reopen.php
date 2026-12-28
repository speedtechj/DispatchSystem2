<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\Transfers\MarkLoaded;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 139 (board 166): open a closed delivery trip again (office only), when boxes on it are not delivered.
 * The boxes stay as they are. The truck goes back on the trip when no other open trip uses it; otherwise the trip
 * opens with no truck (Change truck). Saved in Activity with the reason.
 */
class Reopen
{
    public static function can(?User $u, Deliverylog $t): bool
    {
        return MarkLoaded::isOffice($u) && ! $t->is_active && static::notDelivered($t) > 0;
    }

    public static function notDelivered(Deliverylog $t): int
    {
        return Tripinvoice::where('deliverylog_id', $t->id)->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->count();
    }

    /** The open trip using the truck now, if any. */
    public static function truckBusyOn(Deliverylog $t): ?Deliverylog
    {
        return $t->truck_id ? Deliverylog::where('truck_id', $t->truck_id)->where('is_active', true)->whereKeyNot($t->id)->latest('id')->first() : null;
    }

    /** How it was closed: "Dec 24, 10:33 AM by Ana · no Release truck" (from the trip and Activity). */
    public static function closedText(Deliverylog $t): string
    {
        $at = Schema::hasColumn('deliverylogs', 'closed_at') ? $t->closed_at : null;
        $reason = Schema::hasColumn('deliverylogs', 'release_reason') ? $t->release_reason : null;
        $log = Schema::hasTable('activity_logs') ? DB::table('activity_logs')->where('trip_id', $t->id)->where('changes', 'like', '%"Open"%')->latest('id')->first() : null;
        $when = $at ?: $log?->created_at;
        $who = $log?->user_name ?: ($log?->user_id ? User::whereKey($log->user_id)->value('first_name') : null);

        return trim(($when ? 'Closed '.\Illuminate\Support\Carbon::parse($when)->format('M j, g:i A') : 'Closed').($who ? ' by '.$who : '')
            .' · '.($reason ? 'Release truck ('.(\App\Support\TripFlow::RELEASE_REASONS[$reason] ?? $reason).')' : 'no Release truck'));
    }

    public static function run(Deliverylog $t, string $why, ?User $by): string
    {
        $busy = static::truckBusyOn($t);
        DB::transaction(function () use ($t, $busy) {
            $set = ['is_active' => true];
            if (Schema::hasColumn('deliverylogs', 'closed_at')) {
                $set['closed_at'] = null;
            }
            if (Schema::hasColumn('deliverylogs', 'release_reason')) {
                $set['release_reason'] = null;
            }
            if ($t->truck_id && ! $busy) {
                $set['is_current'] = true;
                $t->truck?->update(['is_assigned' => true]);
            } elseif ($busy) {
                $set['truck_id'] = null;
                $set['is_current'] = false;
            }
            $t->update($set);
        });
        // Part 158: boxes still on the trip had "Returned to warehouse" sent when it closed: undo it in their CMS
        foreach (\App\Models\Tripinvoice::query()->where(fn ($q) => $q->where('deliverylog_id', $t->id)->orWhere('deliveryloghub_id', $t->id))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))->pluck('invoice_id')->unique() as $invId) {
            CloseCheck::undoReturn((int) $invId, $by, 'Trip '.$t->trip_number.' opened again: the box is on the trip');
        }
        Activity::write(['kind' => 'trip', 'action' => 'reopened', 'subject_type' => 'deliverylog', 'subject_id' => $t->id,
            'hub_id' => $t->logistichub_id, 'trip_id' => $t->id, 'label' => 'Trip '.$t->trip_number.' opened again', 'note' => mb_substr($why, 0, 250)], $by?->id);

        return $busy ? 'Opened with no truck: the truck is on trip '.$busy->trip_number.'. Pick a truck with Change truck.' : 'Opened again'.($t->truck_id ? ' with its truck.' : '.');
    }
}
