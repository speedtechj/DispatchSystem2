<?php

namespace App\Support\Trips;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Models\Logistichub;
use App\Models\Tripinvoice;
use App\Models\User;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Models\Whtripinvoice;
use App\Support\Boxes\BoxEvents;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\DB;
use Illuminate\Support\Facades\Schema;
use Illuminate\Support\Facades\Storage;
use Illuminate\Support\Str;

/**
 * Part 81 (board 118): boxes left on old trips, and old transfer trips.
 * Dev panel › Maintenance › Clean old trips: Check (nothing changes), then Fix (a backup first).
 *
 *  A   closed trip, never loaded, not delivered            → off the old trip (can be assigned again)
 *  A2  returned, not assigned, still on an old trip         → off the old trip (ready for the next try)
 *  B   open trip, the invoice says "not assigned"           → fix the flag (hidden from Assign invoices)
 *  C   delivered, the invoice says "not assigned"           → fix the flag
 *  D   closed trip, LOADED, not delivered, not returned     → not touched: Inventory › Why on floor
 *  EF  transfer trip, every box unloaded, or empty 2+ days  → closed
 *  G   transfer trip 7+ days old, boxes never unloaded      → not touched: listed for the office
 */
class StaleTrips
{
    public const GROUPS = [
        'a' => ['A', 'Closed trip, not loaded → off the old trip', false],
        'a2' => ['A2', 'Returned, still on an old trip → off the old trip', false],
        'b' => ['B', 'Open trip, wrong flag → fix flag', false],
        'c' => ['C', 'Delivered, wrong flag → fix flag', false],
        'ef' => ['E/F', 'Transfer trips done or empty → close', false],
        'd' => ['D', 'Loaded, not delivered, not returned → Why on floor', true],
        'g' => ['G', 'Transfer boxes never unloaded → office list', true],
    ];

    public const EMPTY_DAYS = 2;

    public const NOT_UNLOADED_DAYS = 7;

    public static function ready(): bool
    {
        return Schema::hasTable('tripinvoices') && Schema::hasTable('deliverylogs');
    }

    /** Delivery-trip rows still on a trip that exists (not the hub's own trip). */
    protected static function rows(): Builder
    {
        return Tripinvoice::query()->whereNotNull('deliverylog_id')->whereNull('deliveryloghub_id')
            ->whereIn('deliverylog_id', Deliverylog::query()->select('id'));
    }

    protected static function notDelivered(Builder $q): Builder
    {
        return $q->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered'));
    }

    protected static function closedTrips(): Builder
    {
        return Deliverylog::query()->where(fn ($q) => $q->where('is_active', false)->orWhereNull('is_active'))->select('id');
    }

    protected static function openTrips(): Builder
    {
        return Deliverylog::query()->where('is_active', true)->select('id');
    }

    /** @return array<string, Builder> group => query of the rows (Tripinvoice) or trips (Whdeliverylog) */
    public static function queries(): array
    {
        $inv = fn (array $where) => Invoice::query()->where($where)->select('id');

        $a2 = static::notDelivered(static::rows())
            ->whereIn('invoice_id', Invoice::query()->where('is_returned', true)->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))->select('id'));

        $a = static::notDelivered(static::rows())
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))
            ->whereIn('deliverylog_id', static::closedTrips())
            ->whereNotIn('invoice_id', Invoice::query()->where('is_returned', true)->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))->select('id'));

        $b = static::notDelivered(static::rows())
            ->whereIn('deliverylog_id', static::openTrips())
            ->whereIn('invoice_id', Invoice::query()->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))
                ->where(fn ($q) => $q->where('is_returned', false)->orWhereNull('is_returned'))->select('id'));

        $c = static::rows()->where('is_delivered', true)
            ->whereIn('invoice_id', Invoice::query()->where(fn ($q) => $q->where('is_assigned', false)->orWhereNull('is_assigned'))->select('id'));

        // our own trucks only: a box loaded for a partner hub stays on that trip while the hub has it
        $d = static::notDelivered(static::rows())->where('is_loaded', true)
            ->whereIn('deliverylog_id', static::closedTrips()->where(fn ($q) => $q->whereNull('assigned_to')->orWhereColumn('assigned_to', 'logistichub_id')))
            ->whereIn('invoice_id', Invoice::query()->where(fn ($q) => $q->where('is_returned', false)->orWhereNull('is_returned'))->select('id'));
        if (\App\Support\Inventory\FloorFixes::ready()) {
            $d = \App\Support\Inventory\FloorFixes::exclude($d, 'invoice_id');
        }

        $out = ['a' => $a, 'a2' => $a2, 'b' => $b, 'c' => $c, 'd' => $d];
        if (Schema::hasTable('whdeliverylogs') && Schema::hasTable('whtripinvoices')) {
            $notUnloaded = fn ($q) => $q->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded'));
            $out['ef'] = Whdeliverylog::query()->where('is_active', true)->where(fn ($q) => $q
                ->where(fn ($done) => $done->whereHas('whtripinvoices')->whereDoesntHave('whtripinvoices', $notUnloaded))
                ->orWhere(fn ($empty) => $empty->whereDoesntHave('whtripinvoices')->where('created_at', '<', now()->subDays(self::EMPTY_DAYS))));
            $out['g'] = Whdeliverylog::query()->where('created_at', '<', now()->subDays(self::NOT_UNLOADED_DAYS))
                ->whereHas('whtripinvoices', fn ($q) => $notUnloaded($q->where('is_loaded', true)));
        }

        return $out;
    }

    /**
     * Check: nothing changes. [groups => [key => [n, items]], fix => n, office => n, places => [name => n]]
     *
     * @return array<string, mixed>
     */
    public static function check(int $show = 40): array
    {
        $groups = [];
        $places = [];
        $fix = 0;
        $office = 0;
        $hubs = Logistichub::query()->pluck('hub_name', 'id');
        $whs = Schema::hasTable('warehouses') ? Warehouse::query()->pluck('name', 'id') : collect();
        foreach (static::queries() as $k => $q) {
            $n = (clone $q)->count();
            $items = [];
            if (in_array($k, ['ef', 'g'], true)) {
                foreach ((clone $q)->latest('id')->take($show)->get() as $t) {
                    $left = Whtripinvoice::where('whdeliverylog_id', $t->id)->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded'))->count();
                    $all = Whtripinvoice::where('whdeliverylog_id', $t->id)->count();
                    $items[] = 'WH trip '.$t->trip_number.' · '.($whs[$t->user_whid] ?? '?').' → '.($whs[$t->warehouse_id] ?? '?').' · '.$all.' boxes'
                        .($k === 'g' ? ' · '.$left.' not unloaded' : ($all ? ' · done' : ' · empty')).' · '.$t->created_at?->format('M j');
                }
                foreach ((clone $q)->get(['id', 'user_whid']) as $t) {
                    $p = $whs[$t->user_whid] ?? 'No warehouse';
                    $places[$p] = ($places[$p] ?? 0) + 1;
                }
            } else {
                $rows = (clone $q)->with(['deliverylog:id,trip_number,is_active,logistichub_id', 'invdata:id,invoice,is_returned'])->latest('id')->take($show)->get();
                foreach ($rows as $r) {
                    $items[] = $r->invoice.' · trip '.$r->deliverylog?->trip_number.' ('.($r->deliverylog?->is_active ? 'open' : 'closed').')'
                        .($r->is_loaded ? ' · loaded' : '').($r->invdata?->is_returned ? ' · returned' : '').' · added '.$r->created_at?->format('M j');
                }
                foreach ((clone $q)->with('deliverylog:id,logistichub_id')->get(['id', 'deliverylog_id']) as $r) {
                    $p = $hubs[$r->deliverylog?->logistichub_id] ?? 'No hub';
                    $places[$p] = ($places[$p] ?? 0) + 1;
                }
            }
            $groups[$k] = ['n' => $n, 'items' => $items];
            self::GROUPS[$k][2] ? $office += $n : $fix += $n;
        }
        arsort($places);

        return ['groups' => $groups, 'fix' => $fix, 'office' => $office, 'places' => $places, 'at' => now()->toIso8601String()];
    }

    /** Fix A, A2, B, C, E/F. A backup of every row first. Returns [n per group, backup file]. */
    public static function fix(?User $by): array
    {
        $q = static::queries();
        $take = fn (string $k) => isset($q[$k]) ? (clone $q[$k])->get() : collect();
        $a = $take('a');
        $a2 = $take('a2');
        $b = $take('b');
        $c = $take('c');
        $ef = $take('ef');

        $file = 'fix-stale-'.now()->format('Y-m-d-His').'.json';
        Storage::disk('local')->put($file, json_encode([
            'at' => now()->toIso8601String(), 'by' => $by?->email,
            'a' => $a->map->getAttributes()->values(), 'a2' => $a2->map->getAttributes()->values(),
            'b' => $b->pluck('invoice_id'), 'c' => $c->pluck('invoice_id'),
            'ef' => $ef->map(fn ($t) => ['id' => $t->id, 'trip_number' => $t->trip_number, 'is_active' => $t->is_active])->values(),
        ], JSON_PRETTY_PRINT));

        DB::transaction(function () use ($a, $a2, $b, $c, $ef, $by) {
            foreach ($a->concat($a2)->unique('id') as $row) {
                $no = Deliverylog::whereKey($row->deliverylog_id)->value('trip_number');
                Invoice::whereKey($row->invoice_id)->update(['is_assigned' => false]);
                $row->delete(); // Box history writes “taken off the trip”; a waiting Load status is cancelled
                BoxEvents::log((int) $row->invoice_id, 'office', 'Taken off old trip '.$no, ['user' => $by, 'detail' => 'Dev › Maintenance › Clean old trips', 'result' => 'info']);
            }
            Invoice::whereIn('id', $b->pluck('invoice_id')->merge($c->pluck('invoice_id'))->unique()->all())->update(['is_assigned' => true]);
            foreach ($ef as $t) {
                $t->forceFill(['is_active' => false])->save();
            }
        });
        \App\Support\Dev\Dev::log('tool', ['tool' => 'clean_old_trips', 'a' => $a->count(), 'a2' => $a2->count(), 'b' => $b->count(), 'c' => $c->count(), 'ef' => $ef->count(), 'file' => $file]);

        return ['a' => $a->count(), 'a2' => $a2->count(), 'b' => $b->count(), 'c' => $c->count(), 'ef' => $ef->count(),
            'total' => $a->concat($a2)->unique('id')->count() + $b->count() + $c->count() + $ef->count(), 'file' => $file];
    }

    /**
     * Assign invoices: the old trip a box was left on, and whether Add may move it.
     *
     * @return array{trip: string, why: string, move: bool}|null
     */
    public static function leftOn(Invoice $box): ?array
    {
        $row = static::rows()->where('invoice_id', $box->id)->with('deliverylog:id,trip_number,is_active')->latest('id')->first();
        if (! $row || ! $row->deliverylog) {
            return null;
        }
        $returned = $box->is_returned && ! $box->is_assigned && ! $row->is_delivered;
        $closed = ! $row->deliverylog->is_active;
        if ($row->is_delivered) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'delivered', 'move' => false];
        }
        if ($returned) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'returned', 'move' => true];
        }
        if ($closed && ! $row->is_loaded) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'closed, not loaded', 'move' => true];
        }
        if ($closed) {
            return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'loaded, closed', 'move' => false];
        }

        return ['trip' => (string) $row->deliverylog->trip_number, 'why' => 'open', 'move' => false];
    }

    /** Take a movable box off its old trip (used by Add on Assign invoices). Returns the old trip number. */
    public static function release(Invoice $box, ?User $by = null): ?string
    {
        $left = static::leftOn($box);
        if (! $left || ! $left['move']) {
            return null;
        }
        foreach (static::rows()->where('invoice_id', $box->id)->get() as $row) {
            if ($row->is_delivered) {
                return null;
            }
            $row->delete();
        }
        BoxEvents::log($box, 'office', 'Moved from old trip '.$left['trip'], ['user' => $by, 'detail' => 'Assign invoices · '.$left['why'], 'result' => 'info']);

        return $left['trip'];
    }

    /** Why on floor › Loaded on a closed trip (group D) for one warehouse (null: every warehouse). */
    public static function officeRows(?int $warehouseId, int $limit = 60): Collection
    {
        if (! static::ready()) {
            return collect();
        }
        $q = static::queries()['d'];
        if ($warehouseId !== null) {
            $q->whereIn('invoice_id', Invoice::query()->where('warehouse_id', $warehouseId)->select('id'));
        }

        $tripCols = 'deliverylog:'.implode(',', array_filter(['id', 'trip_number', 'is_active', 'updated_at', Schema::hasColumn('deliverylogs', 'closed_at') ? 'closed_at' : null]));

        return $q->with([$tripCols, 'invdata:id,invoice,receiver_city,receiver_province,warehouse_id'])
            ->latest('id')->take($limit)->get()
            ->map(fn (Tripinvoice $r) => ['id' => (int) $r->invoice_id, 'row' => $r->id, 'code' => $r->invoice,
                'trip' => (string) $r->deliverylog?->trip_number,
                'closed' => ($c = $r->deliverylog?->closed_at ?? $r->deliverylog?->updated_at) ? \Illuminate\Support\Carbon::parse($c)->format('M j') : null,
                'loaded' => trim(($r->loaded_at ? \Illuminate\Support\Carbon::parse($r->loaded_at)->format('g:i A') : '').($r->loaded_by ? ' · by '.\App\Support\Speed\Memo::get('users:first', (int) $r->loaded_by, fn () => User::whereKey($r->loaded_by)->value('first_name')) : '')) ?: 'Loaded',
                'city' => Str::title((string) $r->invdata?->receiver_city)]);
    }

    public static function officeCount(?int $warehouseId): int
    {
        if (! static::ready()) {
            return 0;
        }
        $q = static::queries()['d'];
        if ($warehouseId !== null) {
            $q->whereIn('invoice_id', Invoice::query()->where('warehouse_id', $warehouseId)->select('id'));
        }

        return $q->count();
    }

    /** Group D › It is here: off the closed trip, back in the warehouse for the next trip. */
    public static function hereFromLoaded(int $invoiceId, ?User $by): ?string
    {
        $row = static::queries()['d']->where('invoice_id', $invoiceId)->with('deliverylog:id,trip_number')->latest('id')->first();
        if (! $row) {
            return null;
        }
        $no = $row->deliverylog?->trip_number;
        DB::transaction(function () use ($row, $invoiceId) {
            Invoice::whereKey($invoiceId)->update(['is_assigned' => false]);
            $row->delete();
        });
        BoxEvents::log($invoiceId, 'office', 'It is here: off closed trip '.$no, ['user' => $by, 'detail' => 'Loaded on the trip, never delivered · Inventory › Why on floor', 'result' => 'info']);

        return 'Here · off trip '.$no;
    }

    /** Part 81: a transfer trip closes by itself when every box is unloaded at the other warehouse. */
    public static function register(): void
    {
        Whtripinvoice::saved(function (Whtripinvoice $w): void {
            try {
                if ($w->wasChanged('is_unloaded') && $w->is_unloaded && $w->whdeliverylog_id
                    && ! Whtripinvoice::where('whdeliverylog_id', $w->whdeliverylog_id)->where(fn ($q) => $q->where('is_unloaded', false)->orWhereNull('is_unloaded'))->exists()) {
                    $trip = Whdeliverylog::find($w->whdeliverylog_id);
                    if ($trip && $trip->is_active) {
                        $trip->forceFill(['is_active' => false])->save();
                    }
                }
            } catch (\Throwable $e) {
                report($e); // never stop an unload scan
            }
        });
    }
}
