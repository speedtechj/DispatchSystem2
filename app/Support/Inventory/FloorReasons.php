<?php

namespace App\Support\Inventory;

use App\Models\Boxes\BoxEvent;
use App\Models\Boxes\CountFlag;
use App\Models\Boxes\FloorFix;
use App\Models\Boxes\WhSection;
use App\Models\Deliverylog;
use App\Models\Inventory;
use App\Models\Tripinvoice;
use App\Models\Warehouse;
use App\Support\Boxes\CountFlags;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Support\Carbon;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Schema;

/**
 * Part 64 (board 102): Inventory › Why on floor. For every box the system says is on the floor, the likely
 * reason, read from the data and the Box history. Nothing to type. The first group that fits wins.
 */
class FloorReasons
{
    public const OLD_DAYS = 30;

    /** key => [label, small line, hint, what to do (steps), so it does not happen again] */
    public const GROUPS = [
        'hold' => ['On hold', 'a Box issue holds it',
            'Naka-hold sa Box issues (hiling ng customer, consolidator o office). Nasa sahig talaga, sa section H.',
            ['Nasa section H dapat ang box. Huwag isakay.', 'Sa Box issues › On hold: “Release” pagdating ng petsa, o “Extend”.', 'Kinuha ng customer sa warehouse: “Picked up”. Lalabas sa inventory.'],
            'Laging may petsa ang hold, para kusang ipaalala ng system.'],
        'nowh' => ['No warehouse', 'from the old data',
            'Na-unload sa lumang system na walang warehouse. Tingnan muna ang 2 o 3 sa sahig.',
            ['Tingnan sa sahig ang 2 o 3 box (hanapin ang box number).', 'Kung nandoon: “Put in warehouse”. Papasok sa tamang warehouse.', 'Kung wala: “Not here: out of inventory”. Lalabas sa inventory, may tala sa Box history (hindi binubura).'],
            'Lahat ng bagong unload ay sa Scan app na: laging may warehouse ang box.'],
        'trip' => ['Trip over, not loaded', 'on a trip, never scanned loaded',
            'Nasa trip pero walang Load scan, at tapos na ang trip. Kadalasan: naisakay nang hindi na-scan.',
            ['Tanungin ang driver o tingnan ang resibo ng trip: naisakay ba?', 'Kung naisakay: “Left on its trip”. Lalabas sa inventory (walang status na ipapadala sa receiver).', 'Kung nasa sahig pa: “It is here”. Aalisin sa lumang trip at isasama sa susunod.'],
            'Kapag isinara ang trip, may babala, at ang hindi na-scan sa Load ay ibinabalik sa sahig. I-scan ang bawat box sa Load.'],
        'miss' => ['Missing in count', 'section count, not found',
            'Hinanap sa Section count pero wala sa section niya.',
            ['Hanapin sa ibang section at sa X (Check address).', 'Kung nahanap: i-scan sa tamang section, o “It is here”.', 'Kung wala talaga: “Missing”. Bubuksan ang Missing box issue, at lalabas sa inventory.'],
            'Kapag nawala ang box, may sino at kailan na sa Box history, kaya madaling hanapin.'],
        'old' => ['No scan in 30+ days', 'last seen long ago',
            'Walang kahit anong scan nang 30+ araw. Malamang nailabas o na-deliver sa lumang system.',
            ['Bilangin ang mga section sa Scan app (Section count).', 'Ang hindi nahanap ay lilipat sa “Missing in count”.', 'Ang alam ninyong na-deliver na sa luma: “Delivered (date)”.'],
            'May paalala tuwing umaga (Lunes hanggang Biyernes). Section count bawat linggo.'],
        'none' => ['Not in any section', 'never counted',
            'Walang section ang box, kaya hindi pa ito nabibilang.',
            ['Buksan ang Section counts.', 'Bilangin ang mga section sa Scan app (Section count).', 'Ang hindi nahanap ay lilipat sa “Missing in count”.'],
            'Sa Unload, laging may section na ang box (Warehouse sections).'],
        'ok' => ['Looks fine', 'seen in the last 30 days',
            'Bagong scan. Malamang nasa sahig talaga.',
            ['Walang kailangang gawin. Nasa sahig talaga ang mga ito.', 'Isasama sa susunod na trip ng ruta nila (Plan trips).'],
            'Ilagay agad sa trip ang box na 7+ araw na sa sahig.'],
    ];

    /** @var array<string, array<int, string>> */
    protected static array $memo = [];

    public static function flush(): void
    {
        static::$memo = [];
    }

    /** The boxes on the floor of one warehouse (null: every warehouse). */
    public static function base(?int $warehouseId): Builder
    {
        return Inventory::onFloor($warehouseId);
    }

    /** box id => group key */
    public static function classify(?int $warehouseId): array
    {
        $key = (string) ($warehouseId ?? 'all');
        if (isset(static::$memo[$key])) {
            return static::$memo[$key];
        }
        $boxes = static::base($warehouseId)->get(array_filter(['invoices.id', 'invoices.warehouse_id', 'invoices.updated_at',
            Schema::hasColumn('invoices', 'wh_section_id') ? 'invoices.wh_section_id' : null,
            Schema::hasColumn('invoices', 'verified_at') ? 'invoices.verified_at' : null]));
        $ids = $boxes->pluck('id');
        $stale = static::staleTrips($ids);
        $missing = CountFlags::ready() ? CountFlag::whereNull('resolved_at')->where('kind', 'missing')->whereIn('invoice_id', $ids)->pluck('invoice_id')->flip() : collect();
        $seen = static::lastEvents($ids);
        $held = \App\Support\Boxes\Holds::among($ids);
        $withSections = Schema::hasTable('wh_sections') ? WhSection::where('is_active', true)->distinct()->pluck('warehouse_id')->flip() : collect();
        $old = now()->subDays(self::OLD_DAYS);

        $out = [];
        foreach ($boxes as $b) {
            $last = static::lastSeenAt($b, $seen[$b->id] ?? null);
            $out[$b->id] = match (true) {
                isset($held[$b->id]) => 'hold',
                ! $b->warehouse_id => 'nowh',
                isset($stale[$b->id]) => 'trip',
                isset($missing[$b->id]) => 'miss',
                ! $last || $last->lt($old) => 'old',
                isset($withSections[$b->warehouse_id]) && empty($b->wh_section_id) => 'none',
                default => 'ok',
            };
        }

        return static::$memo[$key] = $out;
    }

    /** group => count, in GROUPS order (No warehouse only for the whole inventory). */
    public static function counts(?int $warehouseId): array
    {
        $c = array_count_values(static::classify($warehouseId));
        $out = [];
        foreach (array_keys(self::GROUPS) as $g) {
            if ($g === 'nowh' && $warehouseId !== null) {
                continue;
            }
            $out[$g] = $c[$g] ?? 0;
        }

        return $out;
    }

    /** The boxes of one group, with when they were last seen and why. */
    public static function rows(?int $warehouseId, string $group, int $limit = 60): Collection
    {
        $ids = collect(static::classify($warehouseId))->filter(fn ($g) => $g === $group)->keys();
        $boxes = Inventory::whereIn('id', $ids->take($limit))->with('warehouse:id,name')->orderBy('id')->get();
        $last = static::latestEvents($boxes->pluck('id'));
        $stale = $group === 'trip' ? static::staleTrips($boxes->pluck('id'), true) : collect();
        $holds = $group === 'hold' ? \App\Support\Boxes\Holds::among($boxes->pluck('id')) : collect();

        return $boxes->map(function ($b) use ($last, $stale, $holds) {
            $e = $last[$b->id] ?? null;
            $t = $stale[$b->id] ?? null;
            $at = static::lastSeenAt($b, $e?->created_at);
            $h = $holds[$b->id] ?? null;
            [$seen, $sub] = match (true) {
                (bool) $h => [($h->boxissue?->issue_type ?? 'On hold').' · '.$h->created_at?->format('M j'), \App\Support\Boxes\Holds::until($h).' · '.(\App\Support\Boxes\Holds::WHO[$h->boxissue?->asked_by] ?? 'Office').' asked'],
                (bool) $t => ['On trip '.$t->trip_number.($t->delivery_date ? ' · '.Carbon::parse($t->delivery_date)->format('M j') : ''), 'trip over, never scanned loaded'],
                (bool) $e => [$e->title.' · '.$e->created_at->format('M j'), $e->created_at->diffForHumans()],
                (bool) $at => ['Unloaded · '.$at->format('M j'), $at->diffForHumans().' · before Box history'],
                default => ['No date', 'old system'],
            };

            return ['id' => $b->id, 'code' => $b->invoice, 'to' => (string) $b->receiver_name, 'place' => trim(collect([$b->receiver_city, $b->receiver_province])->filter()->join(', ')),
                'wh' => $b->warehouse?->name ?? 'No warehouse', 'seen' => $seen, 'sub' => $sub, 'trip' => $t?->id];
        })->values();
    }

    /** Boxes taken out of the inventory from this page (not undone). */
    public static function outRows(?int $warehouseId, int $limit = 60): Collection
    {
        if (! FloorFixes::ready()) {
            return collect();
        }

        return FloorFix::active()->out()->with(['invoice:id,invoice,receiver_name,receiver_province,warehouse_id', 'user:id,first_name'])
            ->when($warehouseId !== null, fn ($q) => $q->whereHas('invoice', fn ($i) => $i->where('warehouse_id', $warehouseId)))
            ->latest('id')->limit($limit)->get()
            ->map(fn (FloorFix $f) => ['id' => $f->id, 'code' => $f->code ?? $f->invoice?->invoice, 'to' => (string) $f->invoice?->receiver_name,
                'place' => (string) $f->invoice?->receiver_province, 'what' => FloorFixes::label($f), 'who' => trim(($f->user?->first_name ?? '').' · '.$f->created_at?->format('M j g:i A'), ' ·')]);
    }

    public static function outCount(?int $warehouseId): int
    {
        if (! FloorFixes::ready()) {
            return 0;
        }

        return FloorFix::active()->out()->when($warehouseId !== null, fn ($q) => $q->whereHas('invoice', fn ($i) => $i->where('warehouse_id', $warehouseId)))->count();
    }

    /** A trip is over: closed, back at the hub, or its delivery day has passed. */
    public static function tripOver(Builder $q): Builder
    {
        return $q->where(function ($t) {
            $t->whereDate('delivery_date', '<', today());
            if (Schema::hasColumn('deliverylogs', 'closed_at')) {
                $t->orWhereNotNull('closed_at')->orWhereNotNull('back_at');
            }
        });
    }

    /** box id => its trip, for boxes on a delivery trip that is over but never scanned loaded. */
    public static function staleTrips(iterable $ids, bool $withTrip = false): Collection
    {
        $ids = collect($ids)->all();
        if (! $ids) {
            return collect();
        }
        $rows = Tripinvoice::query()->whereIn('invoice_id', $ids)
            ->where(fn ($q) => $q->where('is_loaded', false)->orWhereNull('is_loaded'))
            ->where(fn ($q) => $q->where('is_delivered', false)->orWhereNull('is_delivered'))
            ->whereNotNull('deliverylog_id')
            ->whereIn('deliverylog_id', static::tripOver(Deliverylog::query())->select('id'))
            ->orderBy('id')->get(['id', 'invoice_id', 'deliverylog_id']);
        if (! $withTrip) {
            return $rows->pluck('deliverylog_id', 'invoice_id');
        }
        $trips = Deliverylog::whereIn('id', $rows->pluck('deliverylog_id'))->get(['id', 'trip_number', 'delivery_date'])->keyBy('id');

        return $rows->mapWithKeys(fn ($r) => [$r->invoice_id => $trips[$r->deliverylog_id] ?? null])->filter();
    }

    /** box id => newest Box history time */
    protected static function lastEvents(Collection $ids): Collection
    {
        if ($ids->isEmpty() || ! Schema::hasTable('box_events')) {
            return collect();
        }

        return $ids->chunk(2000)->flatMap(fn ($c) => BoxEvent::whereIn('invoice_id', $c->all())->groupBy('invoice_id')->selectRaw('invoice_id, max(created_at) as m')->pluck('m', 'invoice_id'));
    }

    /** box id => its newest Box history event */
    protected static function latestEvents(Collection $ids): Collection
    {
        if ($ids->isEmpty() || ! Schema::hasTable('box_events')) {
            return collect();
        }

        return BoxEvent::whereIn('id', BoxEvent::whereIn('invoice_id', $ids->all())->groupBy('invoice_id')->selectRaw('max(id)'))->get()->keyBy('invoice_id');
    }

    /** The newest of: Box history, unload, last change of the box row. */
    protected static function lastSeenAt($box, $event): ?Carbon
    {
        $best = null;
        foreach ([$event, $box->verified_at ?? null, $box->updated_at] as $v) {
            if (! $v) {
                continue;
            }
            try {
                $at = $v instanceof \DateTimeInterface ? Carbon::instance($v) : Carbon::parse((string) $v);
            } catch (\Throwable) {
                continue;
            }
            $best = $best && $best->gt($at) ? $best : $at;
        }

        return $best;
    }

    public static function warehouses(): Collection
    {
        return Warehouse::orderBy('name')->get(['id', 'name']);
    }
}
