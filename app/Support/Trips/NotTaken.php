<?php

namespace App\Support\Trips;

use App\Filament\Company\Resources\Deliverylogs\DeliverylogResource as CompanyTrips;
use App\Filament\Resources\Deliverylogs\DeliverylogResource as AdminTrips;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource as WarehouseTrips;
use App\Models\AppSetting;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Support\People\People;
use App\Support\TripFlow;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 93 (board 129): a trip is Ready (locked, loaded) but the driver has not tapped "I take the trip".
 * Admin, Warehouse and Partner hub get a popup for their own trips after the set time, and can
 * call the driver, open the trip, or mark it as left (with a reason, written in the trip history).
 */
class NotTaken
{
    public const KEY = 'trips.not_taken';

    public const PANELS = ['admin' => 'Admin', 'warehouse' => 'Warehouse', 'company' => 'Partner hub'];

    public const DEFAULTS = ['mode' => 'after', 'wait' => 30, 'at' => '09:00', 'every' => 60, 'panels' => ['admin', 'warehouse', 'company']];

    /** Snooze for "Remind me in 30 min". */
    public const REMIND = 30;

    /** @return array{mode: string, wait: int, at: string, every: int, panels: list<string>} */
    public static function settings(): array
    {
        $v = json_decode((string) AppSetting::get(self::KEY, ''), true);

        return static::clean(array_merge(self::DEFAULTS, is_array($v) ? $v : []));
    }

    public static function save(array $s): void
    {
        AppSetting::put(self::KEY, json_encode(static::clean(array_merge(self::DEFAULTS, $s))));
    }

    protected static function clean(array $s): array
    {
        return [
            'mode' => $s['mode'] === 'day' ? 'day' : 'after',
            'wait' => max(5, min(600, (int) $s['wait'])),
            'at' => preg_match('/^([01]\d|2[0-3]):[0-5]\d$/', (string) $s['at']) ? (string) $s['at'] : '09:00',
            'every' => max(10, min(480, (int) $s['every'])),
            'panels' => array_values(array_intersect(array_keys(self::PANELS), (array) $s['panels'])),
        ];
    }

    /** The popup is on for this panel (admin, warehouse, company). */
    public static function on(?string $panel): bool
    {
        return TripFlow::ready() && in_array($panel, static::settings()['panels'], true);
    }

    /** When loading was done: the later of "locked" and the last box loaded. */
    public static function loadedAt(Deliverylog $trip): ?Carbon
    {
        $last = Schema::hasColumn('tripinvoices', 'loaded_at') ? Tripinvoice::where('deliverylog_id', $trip->id)->max('loaded_at') : null;

        return collect([$trip->ready_at, $last ? Carbon::parse($last) : null])->filter()->max();
    }

    /** From when the popup shows for this trip. */
    public static function dueAt(Deliverylog $trip, ?array $s = null, ?Carbon $loaded = null): ?Carbon
    {
        $s ??= static::settings();
        $loaded ??= static::loadedAt($trip);
        if ($s['mode'] === 'day' && $trip->departure_date) {
            return Carbon::parse($trip->departure_date->toDateString().' '.$s['at']);
        }

        return $loaded?->copy()->addMinutes($s['wait']);
    }

    /**
     * The hub's trips ready but not taken past the set time.
     *
     * @return Collection<int, array<string, mixed>>
     */
    /** @param  int|list<int>|null  $hub  one hub, or Part 100: the main hubs (Admin and Warehouse) */
    public static function trips(int|array|null $hub, ?Carbon $now = null): Collection
    {
        if (! $hub || ! TripFlow::ready()) {
            return collect();
        }
        $now ??= now();
        $s = static::settings();
        $q = Deliverylog::with('truck:id,plate_no')->whereIn('logistichub_id', (array) $hub)
            ->where('is_active', true)->where('is_lock', true)->whereNull('taken_at')->whereNull('back_at');
        if (TripFlow::queueReady()) {
            $q->whereNull('waits_for');
        }
        ScanTrips::limit($q, 'trips'); // Part 92: old trips stay hidden

        return $q->orderBy('ready_at')->limit(20)->get()->map(function (Deliverylog $t) use ($s, $now) {
            $loaded = static::loadedAt($t);
            $due = static::dueAt($t, $s, $loaded);
            if (! $due || $due->gt($now)) {
                return null;
            }
            $boxes = Tripinvoice::where('deliverylog_id', $t->id);
            $driver = static::driver($t);
            $since = $loaded && $loaded->gt($due) ? $loaded : ($s['mode'] === 'day' ? $due : ($loaded ?? $due));

            return [
                'id' => $t->id,
                'trip' => $t->trip_number,
                'to' => static::goingTo($t),
                'truck' => $t->truck?->plate_no,
                'driver' => $driver ? People::name($driver) : null,
                'phone' => $driver?->mobile_number ?: null,
                'loaded' => (clone $boxes)->where('is_loaded', true)->count().'/'.(clone $boxes)->count(),
                'for' => static::duration($since, $now),
                'since' => $since,
            ];
        })->filter()->values();
    }

    /** Who drives: the crew member who is a driver, else the leadman, else the first. */
    public static function driver(Deliverylog $trip): ?User
    {
        $crew = TripFlow::crew($trip);
        $role = fn ($c) => Str::lower((string) ($c->role ?? $c->user?->workposition?->position_description));

        return ($crew->first(fn ($c) => str_contains($role($c), 'driver'))
            ?? $crew->first(fn ($c) => TripFlow::isLead($c))
            ?? $crew->first())?->user;
    }

    public static function goingTo(Deliverylog $trip): string
    {
        if ((int) $trip->assigned_to && (int) $trip->assigned_to !== (int) $trip->logistichub_id) {
            return (string) Logistichub::whereKey($trip->assigned_to)->value('hub_name');
        }
        $route = rescue(fn () => \App\Support\Warehouses\Routes::ofTrip($trip), null, false);

        return $route ? 'Direct · '.$route->name : 'Direct';
    }

    /** "45 min", "1 h 10 min". */
    public static function duration(Carbon $from, Carbon $to): string
    {
        $m = (int) max(0, floor($from->diffInMinutes($to, true)));

        return $m < 60 ? $m.' min' : intdiv($m, 60).' h'.($m % 60 ? ' '.($m % 60).' min' : '');
    }

    // ------------------------------------------------------------------ snooze (per user)

    /** Hidden for this user: until the time is up, or a new trip comes in. */
    public static function snoozed(?int $userId, array $ids): bool
    {
        $v = $userId ? Cache::get('ntk.snooze.'.$userId) : null;
        if (! is_array($v) || ($v['until'] ?? 0) < now()->getTimestamp()) {
            return false;
        }

        return array_diff($ids, $v['ids'] ?? []) === [];
    }

    public static function snooze(?int $userId, int $minutes, array $ids): void
    {
        if ($userId) {
            Cache::put('ntk.snooze.'.$userId, ['until' => now()->addMinutes($minutes)->getTimestamp(), 'ids' => array_values($ids)], now()->addMinutes($minutes + 5));
        }
    }

    // ------------------------------------------------------------------ mark as left

    /**
     * The driver could not tap "I take the trip" (no signal, forgot): the office marks it as left.
     * Same as taking the trip (On the road, "Out for delivery" to the consolidators), at the time given.
     */
    public static function markLeft(Deliverylog $trip, Carbon $at, string $why, ?User $by): void
    {
        TripFlow::take($trip, $by, $at);
        $trip->refresh();
        if (GoingTo::ready()) {
            DB::table('trip_changes')->insert([
                'deliverylog_id' => $trip->id, 'field' => 'left', 'from' => null, 'to' => $at->format('M j, g:i A'),
                'why' => mb_substr(trim($why), 0, 200), 'boxes' => (int) $trip->taken_boxes, 'user_id' => $by?->getKey(), 'created_at' => now(),
            ]);
        }
    }

    /** The trip page in this panel. */
    public static function tripUrl(string $panel, int $id): ?string
    {
        $resource = ['admin' => AdminTrips::class, 'warehouse' => WarehouseTrips::class, 'company' => CompanyTrips::class][$panel] ?? null;

        return $resource ? rescue(fn () => $resource::getUrl('edit', ['record' => $id], panel: $panel), null, false) : null;
    }
}
