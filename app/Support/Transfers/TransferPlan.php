<?php

namespace App\Support\Transfers;

use App\Models\Boxes\WhSection;
use App\Models\Warehouse;
use App\Models\Whdeliverylog;
use App\Support\Hubs\HubBoxes;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Schema;

/**
 * Part 136 (board 163d): what the New warehouse transfer page shows for each other warehouse.
 * Boxes: on the floor of the warehouse the truck leaves from, in a section that goes to that warehouse, on no trip, not on hold.
 */
class TransferPlan
{
    public const STAGES = ['empty' => 'Not loaded yet', 'loading' => 'Loading', 'road' => 'On the way', 'receiving' => 'Being received', 'done' => 'Received', 'closed' => 'Closed'];

    /** @return list<array{id: int, name: string, boxes: int, sections: list<array{code: string, color: ?string, n: int}>, oldest: ?int, last: ?string, days: int}> most boxes first */
    public static function destinations(?int $from): array
    {
        $counts = HubBoxes::forWarehouses($from);
        $colors = WhSection::query()->when($from, fn ($q) => $q->where('warehouse_id', $from))->whereNotNull('to_warehouse_id')
            ->get(['id', 'code', 'color', 'to_warehouse_id']);
        $out = [];
        foreach (Warehouse::query()->when($from, fn ($q) => $q->where('id', '!=', $from))->orderBy('name')->get(['id', 'name']) as $w) {
            $c = $counts[$w->id] ?? ['boxes' => 0, 'sections' => []];
            $mine = $colors->where('to_warehouse_id', $w->id);
            $oldest = null;
            if ($c['boxes'] > 0 && Schema::hasColumn('invoices', 'sectioned_at')) {
                $at = HubBoxes::waiting($from)->whereIn('invoices.wh_section_id', $mine->pluck('id')->all())->min('invoices.sectioned_at');
                $oldest = $at ? (int) floor(Carbon::parse($at)->diffInDays(now(), true)) : null;
            }
            $out[] = [
                'id' => $w->id, 'name' => (string) $w->name, 'boxes' => (int) $c['boxes'], 'oldest' => $oldest,
                'sections' => collect($c['sections'])->filter()->map(fn ($n, $code) => ['code' => (string) $code, 'n' => (int) $n, 'color' => $mine->firstWhere('code', $code)?->color])->values()->all(),
                'last' => static::lastTrip($from, $w->id), 'days' => static::usualDays($from, $w->id),
            ];
        }
        usort($out, fn ($a, $b) => [$b['boxes'], $a['name']] <=> [$a['boxes'], $b['name']]);

        return $out;
    }

    /** "Trip 1254 · On the way · 237 boxes" for the last transfer between the two warehouses. */
    public static function lastTrip(?int $from, int $to): ?string
    {
        $id = Whdeliverylog::query()->when($from, fn ($q) => $q->where('user_whid', $from))->where('warehouse_id', $to)->latest('id')->value('id');
        $t = $id ? Transfers::find((int) $id) : null;
        if (! $t) {
            return null;
        }

        return 'Trip '.($t->trip_number ?: $t->id).' · '.(static::STAGES[Transfers::stage($t)] ?? 'Open').' · '.(int) $t->boxes_loaded.' '.((int) $t->boxes_loaded === 1 ? 'box' : 'boxes');
    }

    /** How many days the last trips between the two warehouses took (1 when there are none). */
    public static function usualDays(?int $from, int $to): int
    {
        $d = Whdeliverylog::query()->when($from, fn ($q) => $q->where('user_whid', $from))->where('warehouse_id', $to)
            ->whereNotNull('departure_date')->whereNotNull('delivery_date')->latest('id')->limit(10)->get(['departure_date', 'delivery_date'])
            ->map(fn ($t) => Carbon::parse($t->departure_date)->startOfDay()->diffInDays(Carbon::parse($t->delivery_date)->startOfDay(), false))
            ->filter(fn ($n) => $n >= 0 && $n <= 14);

        return max(1, (int) round($d->avg() ?? 1));
    }
}
