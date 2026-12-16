#!/usr/bin/env bash
#
# Dispatch System — Part 103b: new transfer trip shows in the list
# Only the files changed in this step; the rest of your project is left as it is.
#
#   cd /var/www/vhosts/icargoxpress.net/wmsv2.icargoxpress.net   (or your project folder)
#   bash part103b-transfer-new-trip.sh

set -euo pipefail
[ -f artisan ] || { echo "Run this from inside your DispatchSystem project folder (the one with 'artisan')."; exit 1; }

STAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP="../DispatchSystem-backup-$STAMP.tar.gz"
echo "▶ Backing up the project to $BACKUP"
tar -czf "$BACKUP" --exclude=vendor --exclude=node_modules --exclude=storage/logs .

echo "▶ Writing 3 files"

# ---------------------------------------------------------------- app/Models/Whdeliverylog.php
mkdir -p 'app/Models'
cat > 'app/Models/Whdeliverylog.php' <<'DISPATCH_FILE_END_0'
<?php

namespace App\Models;

use Illuminate\Database\Eloquent\Model;
use Illuminate\Database\Eloquent\Relations\BelongsTo;
use Illuminate\Database\Eloquent\Relations\HasMany;
use Illuminate\Support\Facades\Auth;
use RuntimeException;

class Whdeliverylog extends Model
{
    protected function casts(): array
    {
        return [
            'departure_date' => 'date',
            'delivery_date' => 'date',
            'is_active' => 'boolean',
            'is_lock' => 'boolean',
            'truck_here' => 'boolean',
            'truck_here_at' => 'datetime',
        ];
    }

    protected static function booted(): void
    {
        // "The truck is here now" turns off by itself when the trip is locked or closed.
        static::saving(function (Whdeliverylog $trip): void {
            if ($trip->truck_here && ($trip->is_lock || $trip->is_active === false)) {
                $trip->truck_here = false;
            }
        });

        // Part 103b: a new or changed trip shows at once in the Warehouse transfers list (its numbers are cached 60s)
        static::saved(function (Whdeliverylog $trip): void {
            foreach (array_filter([$trip->user_whid, $trip->getOriginal('user_whid')]) as $wh) {
                \Illuminate\Support\Facades\Cache::forget('transfers.sum.'.$wh);
                \Illuminate\Support\Facades\Cache::forget('transfers.tabs.'.$wh);
            }
        });

        static::creating(function (Whdeliverylog $trip): void {
            if (filled($trip->trip_number)) {
                return;
            }

            $warehouse = Warehouse::find(Auth::user()?->warehouse_id ?? $trip->warehouse_id);

            if (! $warehouse) {
                throw new RuntimeException('Cannot create a trip: your account is not linked to a warehouse.');
            }

            $trip->trip_number = $warehouse->id.$warehouse->nextTripNumber();
        });
    }

    public function user(): BelongsTo
    {
        return $this->belongsTo(User::class);
    }

    public function truck(): BelongsTo
    {
        return $this->belongsTo(Truck::class);
    }

    public function warehouse(): BelongsTo
    {
        return $this->belongsTo(Warehouse::class);
    }

    public function whtripinvoices(): HasMany
    {
        return $this->hasMany(Whtripinvoice::class);
    }
}
DISPATCH_FILE_END_0

# ---------------------------------------------------------------- app/Support/Transfers/Transfers.php
mkdir -p 'app/Support/Transfers'
cat > 'app/Support/Transfers/Transfers.php' <<'DISPATCH_FILE_END_1'
<?php

namespace App\Support\Transfers;

use App\Models\Invoice;
use App\Models\Truckcrew;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\BoxEvents;
use App\Support\People\People;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Str;

/**
 * Part 97 (boards 132b–d): warehouse-to-warehouse trips for the new Warehouse transfers screens.
 * Stage of a trip, from its boxes: loading (not all loaded) → on the way (loaded, none received)
 * → receiving (some received) → done (all received). Late: not done after the delivery date.
 */
class Transfers
{
    public const STAGES = ['loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Receiving', 'done' => 'Done'];

    /** Receiving with no scan for this long is "slow". */
    public const SLOW_MINUTES = 60;

    public static function ready(): bool
    {
        static $ready;

        return $ready ??= Schema::hasColumn('whtripinvoices', 'received_at');
    }

    protected static function n(string $extra = ''): string
    {
        return '(select count(*) from whtripinvoices w where w.whdeliverylog_id = whdeliverylogs.id'.$extra.')';
    }

    /** Add boxes_total / boxes_loaded / boxes_done to trips. */
    public static function withCounts(Builder $q): Builder
    {
        if (empty($q->getQuery()->columns)) {
            $q->select('whdeliverylogs.*');
        }

        return $q->selectRaw(static::n().' as boxes_total')
            ->selectRaw(static::n(' and w.is_loaded = 1').' as boxes_loaded')
            ->selectRaw(static::n(' and w.is_unloaded = 1').' as boxes_done');
    }

    /** Only trips in one stage (open trips only, except done). */
    public static function scope(Builder $q, ?string $stage): Builder
    {
        $total = static::n();
        $loaded = static::n(' and w.is_loaded = 1');
        $done = static::n(' and w.is_unloaded = 1');
        $open = fn (Builder $b) => $b->where('whdeliverylogs.is_active', true)->whereRaw("$total > 0");

        return match ($stage) {
            // Part 103b: a new trip with no boxes yet is open and loading (it was hidden: 0 < 0 is false)
            'open' => $q->where('whdeliverylogs.is_active', true)->where(fn ($w) => $w->whereRaw("$total = 0")->orWhereRaw("$done < $total")),
            'loading' => $q->where('whdeliverylogs.is_active', true)->where(fn ($w) => $w->whereRaw("$total = 0")
                ->orWhere(fn ($x) => $x->whereRaw("$total > 0")->whereRaw("$loaded < $total")->whereRaw("$done = 0"))),
            'road' => $q->where($open)->whereRaw("$loaded = $total")->whereRaw("$done = 0"),
            'receiving' => $q->where($open)->whereRaw("$done > 0")->whereRaw("$done < $total"),
            'done' => $q->whereRaw("$total > 0")->whereRaw("$done = $total"),
            'late' => $q->where($open)->whereRaw("$done < $total")->whereRaw("$loaded > 0")->where('whdeliverylogs.delivery_date', '<', today()->toDateString()),
            default => $q,
        };
    }

    /** loading / road / receiving / done / closed / empty, from a trip loaded with withCounts(). */
    public static function stage(Whdeliverylog $t): string
    {
        $total = (int) $t->boxes_total;
        $done = (int) $t->boxes_done;

        return match (true) {
            $total === 0 => 'empty',
            $done === $total => 'done',
            ! $t->is_active => 'closed',
            $done > 0 => 'receiving',
            (int) $t->boxes_loaded < $total => 'loading',
            default => 'road',
        };
    }

    public static function isLate(Whdeliverylog $t): bool
    {
        return in_array(static::stage($t), ['road', 'receiving'], true) && $t->delivery_date && $t->delivery_date->lt(today());
    }

    /** "1 day late", "3 days late". */
    public static function lateText(Whdeliverylog $t): ?string
    {
        if (! static::isLate($t)) {
            return null;
        }
        $d = (int) $t->delivery_date->diffInDays(today(), true);

        return $d.' '.Str::plural('day', $d).' late';
    }

    /** One line under the stage: why late, arrived when, loading how far. */
    public static function why(Whdeliverylog $t): string
    {
        $times = static::times($t);

        return match (static::stage($t)) {
            'loading' => 'Loading · '.(int) $t->boxes_loaded.' of '.(int) $t->boxes_total.' on the truck',
            'road' => (static::isLate($t) ? 'Late · ' : '').'left '.($t->departure_date?->format('M j') ?? '—').', due '.($t->delivery_date?->format('M j') ?? '—'),
            'receiving' => (static::isLate($t) ? static::lateText($t).' · ' : '').'arrived '.($times['first_in']?->format('M j g:i A') ?? '—'),
            'done' => 'All received'.($times['last_in'] ? ' · '.$times['last_in']->format('M j g:i A') : ''),
            'closed' => 'Closed · '.((int) $t->boxes_total - (int) $t->boxes_done).' not received',
            default => 'No boxes yet',
        };
    }

    /** ['first_load', 'last_load', 'first_in', 'last_in'] (received time: received_at, else when the row last changed). */
    public static function times(Whdeliverylog $t): array
    {
        static $memo = [];
        $key = spl_object_id(app()).':'.$t->id.':'.$t->updated_at;
        if (isset($memo[$key])) {
            return $memo[$key];
        }
        $in = static::ready() ? 'COALESCE(received_at, updated_at)' : 'updated_at';
        $r = DB::table('whtripinvoices')->where('whdeliverylog_id', $t->id)
            ->selectRaw('MIN(loaded_at) as fl, MAX(loaded_at) as ll')
            ->selectRaw("MIN(CASE WHEN is_unloaded = 1 THEN $in END) as fi, MAX(CASE WHEN is_unloaded = 1 THEN $in END) as li")->first();
        $c = fn ($v) => $v ? Carbon::parse($v) : null;

        return $memo[$key] = ['first_load' => $c($r?->fl), 'last_load' => $c($r?->ll), 'first_in' => $c($r?->fi), 'last_in' => $c($r?->li)];
    }

    /** The truck's driver (truck team, position "driver"), else the first of the team. */
    public static function driver(Whdeliverylog $t): ?User
    {
        if (! $t->truck_id) {
            return null;
        }
        $team = User::with('workposition')->whereIn('id', Truckcrew::where('truck_id', $t->truck_id)->pluck('crew'))->get();

        return $team->first(fn (User $u) => Str::contains(Str::lower((string) $u->workposition?->position_description.' '.$u->workposition?->code), ['driver', 'drv'])) ?? $team->first();
    }

    public static function tel(?User $u): ?string
    {
        return $u?->mobile_number ? 'tel:'.preg_replace('/[^0-9+]/', '', $u->mobile_number) : null;
    }

    // ------------------------------------------------------------------ list page

    /** Open trips of the warehouse, by stage; and this week's done trips (count and boxes). */
    public static function board(int $warehouseId, ?int $to = null, string $search = ''): array
    {
        $base = fn () => static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name')
            ->where('whdeliverylogs.user_whid', $warehouseId)
            ->when($to, fn ($q) => $q->where('whdeliverylogs.warehouse_id', $to))
            ->when(trim($search) !== '', fn ($q) => static::search($q, $search)));
        $open = static::scope($base(), 'open')->orderBy('delivery_date')->limit(120)->get()->each(fn ($t) => $t->stage = static::stage($t));
        $done = static::scope($base(), 'done')->where('whdeliverylogs.updated_at', '>=', now()->startOfWeek())->get();

        return [
            'loading' => $open->where('stage', 'loading')->values(),
            'road' => $open->where('stage', 'road')->values(),
            'receiving' => $open->where('stage', 'receiving')->values(),
            'done' => ['trips' => $done->count(), 'boxes' => (int) $done->sum('boxes_total')],
        ];
    }

    /** The strip at the top: received today, last 7 days (and where), late trips, boxes not received on late trips. */
    public static function summary(int $warehouseId): array
    {
        $in = static::ready() ? 'COALESCE(w.received_at, w.updated_at)' : 'w.updated_at';
        $rows = DB::table('whtripinvoices as w')->join('whdeliverylogs as d', 'd.id', '=', 'w.whdeliverylog_id')
            ->where('d.user_whid', $warehouseId)->where('w.is_unloaded', true);
        $week = (clone $rows)->whereRaw("$in >= ?", [now()->subDays(7)])
            ->join('warehouses as h', 'h.id', '=', 'd.warehouse_id')->selectRaw('h.name, count(*) n')->groupBy('h.name')->orderByDesc('n')->get();
        $late = static::withCounts(static::scope(Whdeliverylog::query()->where('whdeliverylogs.user_whid', $warehouseId), 'late'))->get();

        return [
            'today' => (clone $rows)->whereRaw("date($in) = ?", [today()->toDateString()])->count(),
            'week' => (int) $week->sum('n'), 'weekTo' => $week->pluck('name')->take(2)->join(', '),
            'late' => $late->count(), 'missing' => (int) $late->sum(fn ($t) => (int) $t->boxes_loaded - (int) $t->boxes_done),
        ];
    }

    /** Part 97c (board 132): the trips of one tab (open, loading, road, receiving, done), newest first. */
    public static function listFor(int $warehouseId, string $tab, string $search = '', int $limit = 100): Collection
    {
        $q = static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name')
            ->where('whdeliverylogs.user_whid', $warehouseId)
            ->when(trim($search) !== '', fn ($w) => static::search($w, $search)));
        $q = static::scope($q, in_array($tab, ['open', 'loading', 'road', 'receiving', 'done'], true) ? $tab : 'open');
        if ($tab === 'done') {
            $q->where('whdeliverylogs.updated_at', '>=', now()->subDays(30));
        }

        return $q->orderByDesc('whdeliverylogs.departure_date')->orderByDesc('whdeliverylogs.id')->limit($limit)->get();
    }

    /** How many trips in each tab. */
    public static function tabCounts(int $warehouseId): array
    {
        $base = fn () => Whdeliverylog::query()->where('whdeliverylogs.user_whid', $warehouseId);

        return collect(['open', 'loading', 'road', 'receiving'])->mapWithKeys(fn ($t) => [$t => static::scope($base(), $t)->count()])
            ->put('done', static::scope($base(), 'done')->where('whdeliverylogs.updated_at', '>=', now()->subDays(30))->count())->all();
    }

    /** The places (cities) of several trips at once: [trip id => [city => boxes]], most boxes first. */
    public static function placesFor(array $tripIds): array
    {
        $out = [];
        foreach (DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
            ->whereIn('whtripinvoices.whdeliverylog_id', $tripIds ?: [0])
            ->selectRaw("whtripinvoices.whdeliverylog_id as trip, COALESCE(NULLIF(TRIM(invoices.receiver_city), ''), '—') as city, count(*) as n")
            ->groupBy('trip', 'city')->orderByDesc('n')->get() as $r) {
            $out[$r->trip][Str::title(Str::lower($r->city))] = (int) $r->n;
        }

        return $out;
    }

    /** The driver of each truck, once per request. */
    public static function driverOfTruck(Whdeliverylog $t): ?User
    {
        static $memo = [];
        $key = spl_object_id(app()).':'.$t->truck_id;

        return array_key_exists($key, $memo) ? $memo[$key] : ($memo[$key] = static::driver($t));
    }

    /** Trip number, truck plate, or an invoice on the trip. */
    public static function search(Builder $q, string $s): Builder
    {
        $s = trim($s);

        return $q->where(function ($w) use ($s) {
            $w->where('whdeliverylogs.trip_number', 'like', "%$s%")
                ->orWhereHas('truck', fn ($t) => $t->where('plate_no', 'like', "%$s%"))
                ->orWhereIn('whdeliverylogs.id', Whtripinvoice::whereIn('invoice_id', Invoice::where('invoice', $s)->select('id'))->select('whdeliverylog_id'));
        });
    }

    /** What someone should look at now, most urgent first. */
    public static function attention(int $warehouseId, int $limit = 6): Collection
    {
        $q = fn () => static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name')->where('whdeliverylogs.user_whid', $warehouseId));
        $out = collect();
        foreach (static::scope($q(), 'late')->orderBy('delivery_date')->limit($limit)->get() as $t) {
            $left = (int) $t->boxes_total - (int) $t->boxes_done;
            $out->push(['trip' => $t, 'tone' => 'bad', 'title' => 'Trip '.$t->trip_number.' · '.static::lateText($t).($t->boxes_done > 0 ? ' · '.$left.' '.Str::plural('box', $left).' not received' : ''),
                'text' => 'To '.$t->warehouse?->name.' · due '.$t->delivery_date?->format('M j'), 'driver' => static::driver($t)]);
        }
        foreach (static::scope($q(), 'receiving')->limit($limit)->get() as $t) {
            $last = static::times($t)['last_in'];
            if ($last && $last->lt(now()->subMinutes(self::SLOW_MINUTES)) && ! $out->contains(fn ($i) => $i['trip']->id === $t->id)) {
                $pct = (int) floor($t->boxes_done / max(1, $t->boxes_total) * 100);
                $out->push(['trip' => $t, 'tone' => 'warn', 'title' => 'Trip '.$t->trip_number.' · '.$pct.'% received · last scan '.$last->format('g:i A'),
                    'text' => ((int) $t->boxes_total - (int) $t->boxes_done).' boxes left at '.$t->warehouse?->name, 'driver' => null]);
            }
        }
        foreach (static::scope($q(), 'road')->whereDate('delivery_date', today())->limit($limit)->get() as $t) {
            $out->push(['trip' => $t, 'tone' => 'info', 'title' => 'Trip '.$t->trip_number.' · arriving today',
                'text' => $t->boxes_total.' boxes · '.$t->warehouse?->name.' gets them ready', 'driver' => static::driver($t)]);
        }

        return $out->take($limit)->values();
    }

    // ------------------------------------------------------------------ one trip

    public static function find(int $id): ?Whdeliverylog
    {
        return static::withCounts(Whdeliverylog::query()->with('truck:id,plate_no', 'warehouse:id,name', 'user:id,first_name,last_name'))->find($id);
    }

    /** Boxes loaded but not received (only once receiving started, or the trip is late / closed). */
    public static function missing(Whdeliverylog $t, int $limit = 20): Collection
    {
        $stage = static::stage($t);
        if (! in_array($stage, ['receiving', 'closed'], true) && ! static::isLate($t)) {
            return collect();
        }

        return Whtripinvoice::with('invoice:id,invoice,receiver_name,receiver_city,boxtype')->where('whdeliverylog_id', $t->id)
            ->where('is_loaded', true)->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))
            ->orderBy('id')->limit($limit)->get();
    }

    /** Received per place (city): [city => [total, done]], most boxes first. */
    public static function places(Whdeliverylog $t): Collection
    {
        return DB::table('whtripinvoices')->join('invoices', 'invoices.id', '=', 'whtripinvoices.invoice_id')
            ->where('whtripinvoices.whdeliverylog_id', $t->id)
            ->selectRaw("COALESCE(NULLIF(TRIM(invoices.receiver_city), ''), '—') as city, count(*) as total, sum(case when whtripinvoices.is_unloaded = 1 then 1 else 0 end) as done")
            ->groupBy('city')->orderByDesc('total')->get()
            ->mapWithKeys(fn ($r) => [Str::title(Str::lower($r->city)) => ['total' => (int) $r->total, 'done' => (int) $r->done]]);
    }

    public static function name(?int $userId): ?string
    {
        static $memo = [];

        return $userId ? ($memo[$userId] ??= (($u = User::find($userId)) ? People::name($u) : null)) : null;
    }

    // ------------------------------------------------------------------ missing box: what the office does

    /** Found it: received now (same as the receiving scan). */
    public static function markReceived(Whtripinvoice $row, ?User $by): void
    {
        $trip = Whdeliverylog::find($row->whdeliverylog_id);
        $row->forceFill(['is_unloaded' => true] + (static::ready() ? ['received_at' => now(), 'received_by' => $by?->getKey()] : []))->save();
        if ($trip) {
            Invoice::whereKey($row->invoice_id)->update(['warehouse_id' => $trip->warehouse_id]);
        }
        static::note($row, 'Received (found) · transfer trip '.$trip?->trip_number, 'ok', $by);
    }

    public static function stillOnTruck(Whtripinvoice $row, ?User $by): void
    {
        static::note($row, 'Checked: still on the truck · transfer trip '.Whdeliverylog::whereKey($row->whdeliverylog_id)->value('trip_number'), 'info', $by);
    }

    public static function reportMissing(Whtripinvoice $row, ?User $by): void
    {
        static::note($row, 'Reported missing · transfer trip '.Whdeliverylog::whereKey($row->whdeliverylog_id)->value('trip_number'), 'warn', $by);
    }

    protected static function note(Whtripinvoice $row, string $title, string $result, ?User $by): void
    {
        BoxEvents::log((int) $row->invoice_id, 'office', $title, ['user' => $by, 'result' => $result, 'ref_type' => 'whtrip', 'ref_id' => $row->whdeliverylog_id]);
    }

    /** The person may open this trip: it leaves from or goes to their warehouse (super_admin: any). */
    public static function canSee(?User $u, ?Whdeliverylog $t): bool
    {
        return $u && $t && ($u->hasRole('super_admin') || in_array((int) $u->warehouse_id, [(int) $t->user_whid, (int) $t->warehouse_id], true));
    }
}
DISPATCH_FILE_END_1

# ---------------------------------------------------------------- tests/Feature/TransfersPart97Test.php
mkdir -p 'tests/Feature'
cat > 'tests/Feature/TransfersPart97Test.php' <<'DISPATCH_FILE_END_2'
<?php

use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\EditWhdeliverylog;
use App\Filament\Warehouse\Resources\Whdeliverylogs\Pages\ListWhdeliverylogs;
use App\Filament\Warehouse\Resources\Whdeliverylogs\RelationManagers\WhtripinvoicesRelationManager;
use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Transfers\TransferPrint;
use App\Support\Transfers\Transfers;
use Database\Seeders\DemoSeeder;
use Filament\Facades\Filament;
use Illuminate\Foundation\Testing\RefreshDatabase;
use Livewire\Livewire;

uses(RefreshDatabase::class);

/** Part 97 (boards 132b–d): Warehouse transfers board, panel, print in parts, edit page. */
beforeEach(function () {
    $this->seed(DemoSeeder::class);
    Filament::setCurrentPanel(Filament::getPanel('warehouse'));
    $this->user = User::where('email', 'warehouse@example.com')->firstOrFail();
    $this->actingAs($this->user);
    $this->trip = Whdeliverylog::firstOrFail();
    $this->trip->forceFill(['is_active' => true, 'user_whid' => $this->user->warehouse_id, 'delivery_date' => now()->addDay()])->saveQuietly();
    $this->rows = Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->orderBy('id')->get();
    foreach ($this->rows as $i => $r) {
        Invoice::whereKey($r->invoice_id)->update(['receiver_city' => $i < 2 ? 'ALAMINOS' : 'BAMBAN']);
    }
    $this->stage = fn () => Transfers::stage(Transfers::find($this->trip->id));
});

it('moves through Loading → On the way → Receiving → Done, and is late after the delivery date', function () {
    $this->rows[0]->update(['is_loaded' => true, 'loaded_at' => now()]);
    expect(($this->stage)())->toBe('loading');

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    expect(($this->stage)())->toBe('road');

    $this->rows[0]->update(['is_unloaded' => true, 'received_at' => now()]);
    expect(($this->stage)())->toBe('receiving')
        ->and(Transfers::isLate(Transfers::find($this->trip->id)))->toBeFalse();

    $this->trip->forceFill(['delivery_date' => now()->subDay()])->saveQuietly();
    $t = Transfers::find($this->trip->id);
    expect(Transfers::lateText($t))->toBe('1 day late')
        ->and(Transfers::attention($this->user->warehouse_id)->first()['title'])->toContain('1 day late')
        ->and(Transfers::summary($this->user->warehouse_id)['late'])->toBe(1);

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_unloaded' => true]);
    expect(($this->stage)())->toBe('done');
});

it('lists the boxes not received, and the office can mark one received or report it', function () {
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    $this->rows[0]->update(['is_unloaded' => true]);
    $missing = Transfers::missing(Transfers::find($this->trip->id));
    expect($missing->pluck('id')->all())->toBe([$this->rows[1]->id, $this->rows[2]->id]);

    Transfers::markReceived($this->rows[1]->fresh(), $this->user);
    expect($this->rows[1]->fresh()->is_unloaded)->toBeTrue()->and($this->rows[1]->fresh()->received_at)->not->toBeNull();

    Transfers::reportMissing($this->rows[2]->fresh(), $this->user);
    expect(BoxEvent::where('title', 'like', 'Reported missing%')->count())->toBe(1);
});

it('prints in parts by place, a place kept together', function () {
    $parts = TransferPrint::parts($this->trip, 'place', true, false, 2);
    expect(count($parts))->toBe(2)
        ->and(array_column($parts[0], 'place'))->toBe(['Alaminos', 'Alaminos'])
        ->and(array_column($parts[1], 'place'))->toBe(['Bamban'])
        ->and(TransferPrint::partText($parts[0], 1))->toBe('#1–2 · Alaminos (2)');

    $status = $this->get(route('transfer.print-receipts', ['trip' => $this->trip->id, 'order' => 'place', 'part' => 1]))->status();
    expect($status)->not->toBe(404)->not->toBe(500);
    $this->get(route('transfer.lists', ['ids' => $this->trip->id]))->assertOk()->assertSee('Transfer list · Trip '.$this->trip->trip_number)->assertSee('Alaminos');

    // Part 97e: the Print page in its own tab
    $this->get(route('transfer.print', ['trip' => $this->trip->id, 'order' => 'place']))->assertOk()
        ->assertSee('Print next part (Part 1 of')->assertSee('Transfer list')->assertSee('Only not received');

    $html = view('filament.transfers.print-window', TransferPrint::windowData(Transfers::find($this->trip->id)))->render();
    expect($html)->toContain('per print')->toContain('By place');
});

it('shows the list (board 132), opens the panel, and keeps the old table', function () {
    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true, 'loaded_at' => now()]);
    $this->rows[0]->update(['is_unloaded' => true, 'received_at' => now()]);

    // Part 97c (board 132): strip, tabs, one row per trip; the panel; the old table under “Old table”
    Livewire::test(ListWhdeliverylogs::class)
        ->assertSee('Received today')->assertSee('All open')->assertSee('On the way')->assertSee('Trip '.$this->trip->trip_number)
        ->assertSee('3 received', false)->assertSee('2 missing')->assertSee('Alaminos')
        ->set('tab', 'loading')->assertDontSee('2 missing')
        ->set('tab', 'receiving')->assertSee('2 missing')
        ->call('openTrip', $this->trip->id)->assertSee('JOURNEY')->assertSee('2 boxes not received yet')
        ->call('markReceived', $this->rows[1]->id)
        ->set('show', 'table')->assertSee('Back to the new list');
    expect($this->rows[1]->fresh()->is_unloaded)->toBeTrue();
});

it('shows the trip on top of the edit page, the form folded, and Boxes on this trip with a Missing tab', function () {
    Livewire::test(EditWhdeliverylog::class, ['record' => $this->trip->getRouteKey()])
        ->assertSee('Trip '.$this->trip->trip_number.' →')->assertSee('✎ Edit details');

    Whtripinvoice::where('whdeliverylog_id', $this->trip->id)->update(['is_loaded' => true]);
    $this->rows[0]->update(['is_unloaded' => true]);
    Livewire::test(WhtripinvoicesRelationManager::class, ['ownerRecord' => $this->trip, 'pageClass' => EditWhdeliverylog::class])
        ->assertSee('Boxes on this trip')->assertSee('Missing')->assertSee('Print in parts')
        ->set('activeTab', 'missing')->assertCanSeeTableRecords([$this->rows[1], $this->rows[2]])->assertCanNotSeeTableRecords([$this->rows[0]]);
});

/** Part 103b: a new transfer trip with no boxes yet shows in All open and Loading (it showed only in the old table). */
it('shows a new trip with no boxes in All open and Loading', function () {
    $new = $this->trip->replicate();
    $new->forceFill(['trip_number' => 'T103B', 'is_active' => true, 'user_whid' => $this->user->warehouse_id])->save();
    $ids = fn (string $tab) => Transfers::listFor($this->user->warehouse_id, $tab)->pluck('id')->all();
    expect($ids('open'))->toContain($new->id)
        ->and($ids('loading'))->toContain($new->id)
        ->and($ids('done'))->not->toContain($new->id)
        ->and(Transfers::stage(Transfers::find($new->id)))->toBe('empty');
});
DISPATCH_FILE_END_2

echo "▶ Clearing caches"
php artisan optimize:clear
php artisan queue:restart >/dev/null 2>&1 || true   # the worker picks up the new code

echo "▶ Running the tests"
php artisan test --filter="TransfersPart97Test" || echo "Some tests failed — send the red text for help."

echo
echo "✓ Done. Backup: $BACKUP"
