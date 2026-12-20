<?php

namespace App\Support\Hubs;

use App\Models\Activity\ActivityLog;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Models\TripCrew;
use App\Models\Truck;
use App\Models\Truckcrew;
use App\Models\User;
use App\Support\Activity\Activity;
use App\Support\HubBoxes;
use App\Support\Shipping\Islands;
use App\Support\TripFlow;
use App\Support\Trips\TripHealth;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;

/**
 * Part 118 (board 147): the numbers behind Admin › Partner hubs. Reads only; it changes nothing.
 */
class PartnerHubBoard
{
    public const BUCKETS = ['planned' => 'Planned', 'loading' => 'Loading', 'road' => 'Road', 'back' => 'Back'];

    /** Trip step → the four columns of the board. */
    protected const STAGE_BUCKET = ['waiting' => 'planned', 'planned' => 'planned', 'loading' => 'loading', 'ready' => 'loading', 'road' => 'road', 'back' => 'back'];

    public const GROUPS = ['truck' => 'By truck', 'sea' => 'By sea', 'pickup' => 'Partner picks up'];

    /** Partner hubs: is_company (the partner hub panel), or a hub whose own truck picks up at our warehouse. */
    public static function hubs(): Collection
    {
        return Logistichub::query()->where('is_active', true)
            ->where(fn ($q) => $q->where('is_company', true)
                ->when(Schema::hasColumn('logistichubs', 'partner_pickup'), fn ($q) => $q->orWhere('partner_pickup', true)))
            ->orderBy('hub_name')->get();
    }

    /** @return array<int, array<string, mixed>> one row per hub for the left list */
    public static function rows(Collection $hubs): array
    {
        $ids = $hubs->pluck('id')->all();
        $open = Deliverylog::query()->where('is_active', true)->whereIn('logistichub_id', $ids ?: [0])->get()->groupBy('logistichub_id');
        $rows = [];
        foreach ($hubs as $h) {
            $c = array_fill_keys(array_keys(self::BUCKETS), 0);
            foreach ($open[$h->id] ?? [] as $t) {
                $b = self::STAGE_BUCKET[TripFlow::ready() ? TripFlow::stage($t) : 'planned'] ?? null;
                if ($b) {
                    $c[$b]++;
                }
            }
            $island = rescue(fn () => Islands::ISLANDS[Islands::islandOf($h)] ?? null, null, false);
            if (rescue(fn () => Islands::perBox($h), false, false)) {
                $island = 'Per box';
            }
            $rows[$h->id] = [
                'id' => $h->id, 'name' => $h->hub_name, 'group' => static::group($h), 'island' => $island,
                'counts' => $c, 'problems' => static::problems($h->id),
                'line' => $c['road'] ? $c['road'].' on the road' : ($c['planned'] + $c['loading'] ? ($c['planned'] + $c['loading']).' getting ready' : 'nothing open'),
            ];
        }

        return $rows;
    }

    public static function group(Logistichub $h): string
    {
        if (rescue(fn () => Islands::pickup($h), false, false)) {
            return 'pickup';
        }

        return rescue(fn () => Islands::bySea($h), false, false) ? 'sea' : 'truck';
    }

    /** Problems of the Delivery trips warnings (Part 107), counted per hub, kept one minute. */
    public static function problems(int $hub): int
    {
        return (int) Cache::remember('partnerhubs.problems.'.$hub, 60, fn () => rescue(fn () => TripHealth::stacked($hub)->count() + TripHealth::noCrew($hub)->count()
            + count(TripHealth::otherHub($hub)) + count(TripHealth::onMany($hub)), 0, false));
    }

    /** Today at the hub: boxes and people. */
    public static function today(int $hub): array
    {
        $b = rescue(fn () => HubBoxes::forHub($hub), null, false);

        return [
            'waiting' => (int) ($b->boxes_waiting ?? 0), 'loading' => (int) ($b->boxes_loading ?? 0), 'out' => (int) ($b->boxes_out ?? 0),
            'delivered' => (int) ($b->boxes_today ?? 0), 'failed' => (int) ($b->failed_today ?? 0),
            'trucks' => Truck::where('logistichub_id', $hub)->where('is_active', true)->count(),
            'crew' => User::where('logistichub_id', $hub)->where('is_active', true)->where('is_crew', true)->count(),
        ];
    }

    /** People of the hub signed in during the last 10 minutes (partner panel open), names only. */
    public static function online(int $hub): array
    {
        if (config('session.driver') !== 'database' || ! Schema::hasTable('sessions')) {
            return [];
        }
        $ids = DB::table('sessions')->whereNotNull('user_id')->where('last_activity', '>=', now()->subMinutes(10)->getTimestamp())->distinct()->pluck('user_id');

        return User::whereIn('id', $ids)->where('logistichub_id', $hub)->get()->map(fn (User $u) => $u->first_name ?: $u->full_name)->filter()->values()->all();
    }

    public static function trucks(int $hub): array
    {
        $trucks = Truck::where('logistichub_id', $hub)->orderByDesc('is_active')->orderBy('plate_no')->get();
        $team = Truckcrew::with('member:id,first_name,last_name')->whereIn('truck_id', $trucks->pluck('id')->all() ?: [0])->get()->groupBy('truck_id');
        $open = Deliverylog::where('is_active', true)->whereIn('truck_id', $trucks->pluck('id')->all() ?: [0])->orderBy('id')->get()->groupBy('truck_id');

        return $trucks->map(fn (Truck $t) => [
            'id' => $t->id, 'plate' => $t->plate_no, 'active' => (bool) $t->is_active,
            'space' => rescue(fn () => \App\Support\TruckSpace::show(\App\Support\TruckSpace::capacity($t)), (string) ($t->capacity ?? ''), false),
            'team' => ($team[$t->id] ?? collect())->map(fn ($c) => $c->member?->full_name)->filter()->join(', '),
            'trips' => ($open[$t->id] ?? collect())->pluck('trip_number')->join(', '),
        ])->all();
    }

    public static function crew(int $hub): array
    {
        $people = User::with('workposition')->where('logistichub_id', $hub)->where('is_crew', true)->orderByDesc('is_active')->orderBy('first_name')->get();
        $on = TripFlow::ready() ? TripCrew::query()->join('deliverylogs', 'deliverylogs.id', '=', 'trip_crews.deliverylog_id')
            ->where('deliverylogs.is_active', true)->whereIn('trip_crews.user_id', $people->pluck('id')->all() ?: [0])
            ->get(['trip_crews.user_id', 'deliverylogs.trip_number'])->groupBy('user_id') : collect();

        return $people->map(fn (User $u) => [
            'name' => $u->full_name, 'position' => $u->workposition?->position_description, 'active' => (bool) $u->is_active,
            'trips' => ($on[$u->id] ?? collect())->pluck('trip_number')->join(', '),
        ])->all();
    }

    /** Boxes at the partner hub, not on one of its trips yet (same as its Assign invoice list). */
    public static function waiting(int $hub, int $limit = 100): array
    {
        $q = \App\Models\Tripinvoice::query()->with('invdata:id,invoice,receiver_city,receiver_province')
            ->where('logistichub_id', $hub)->where('is_loaded', true)->where('hub_assigned', false)
            ->where(fn ($q) => $q->whereNull('is_delivered')->orWhere('is_delivered', false));

        return ['total' => (clone $q)->count(), 'rows' => $q->oldest('id')->limit($limit)->get()->map(fn ($r) => [
            'code' => $r->invdata?->invoice, 'place' => trim(collect([$r->invdata?->receiver_city, $r->invdata?->receiver_province])->filter()->join(', ')),
            'days' => $r->created_at ? (int) $r->created_at->diffInDays(now()) : null,
        ])->all()];
    }

    public static function activity(int $hub, int $limit = 30): Collection
    {
        if (! Activity::ready()) {
            return collect();
        }

        return ActivityLog::query()->where(fn ($q) => $q->where('hub_id', $hub)->orWhere(fn ($q) => $q->whereNull('hub_id')->where('user_hub_id', $hub)))
            ->latest('id')->limit($limit)->get();
    }

    /** Favourites of one office person. */
    public static function favs(?int $user): array
    {
        $v = $user ? \App\Models\AppSetting::get('partner_hubs.fav.'.$user) : null;
        $a = is_array($v) ? $v : (json_decode((string) $v, true) ?: []);

        return array_values(array_map('intval', $a));
    }

    public static function toggleFav(int $user, int $hub): array
    {
        $f = static::favs($user);
        $f = in_array($hub, $f, true) ? array_values(array_diff($f, [$hub])) : [...$f, $hub];
        \App\Models\AppSetting::put('partner_hubs.fav.'.$user, json_encode($f));

        return $f;
    }
}
