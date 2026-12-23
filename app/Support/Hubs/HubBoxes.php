<?php

namespace App\Support\Hubs;

use App\Models\Boxes\WhSection;
use App\Models\Inventory;
use App\Models\Logistichub;
use App\Support\Boxes\Holds;
use Illuminate\Support\Collection;

/**
 * Part 127 (boards 158, 158b, 158c): which partner hubs belong to a warehouse, and how many boxes wait for each.
 * A hub belongs to a warehouse when one of its sections "Goes to" the hub (Settings › Warehouse sections).
 * Boxes: on the floor of that warehouse, in those sections, on no trip, not on hold, not for customer pickup.
 * Counted fresh every time (nothing stored).
 */
class HubBoxes
{
    /** @return Collection<int, array{hub: Logistichub, sections: list<string>, boxes: int}> keyed by hub id, most boxes first */
    public static function forWarehouse(?int $warehouseId): Collection
    {
        if (! WhSection::query()->exists()) {
            return collect();
        }
        // Part 127c: an account with no warehouse (the office) sees every warehouse together
        $sections = WhSection::query()->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))
            ->whereNotNull('logistichub_id')->orderBy('code')->get(['id', 'code', 'logistichub_id']);
        if ($sections->isEmpty()) {
            return collect();
        }
        $counts = static::countBySection($warehouseId, $sections->pluck('id')->all());
        $hubs = Logistichub::query()->whereIn('id', $sections->pluck('logistichub_id')->unique())->get()->keyBy('id');

        return $sections->groupBy('logistichub_id')
            ->filter(fn ($g, $hubId) => $hubs->has($hubId))
            ->map(fn ($g, $hubId) => ['hub' => $hubs[$hubId], 'sections' => $g->pluck('code')->unique()->values()->all(),
                'boxes' => (int) $g->sum(fn ($s) => $counts[$s->id] ?? 0)])
            ->sortBy(fn ($r) => [-$r['boxes'], mb_strtolower((string) $r['hub']->hub_name)]);
    }

    /** Active hubs that no section of any warehouse goes to. */
    public static function withoutSection(?int $exceptHubId = null): Collection
    {
        $linked = WhSection::query()->whereNotNull('logistichub_id')->distinct()->pluck('logistichub_id');

        return Logistichub::query()->where('is_active', true)->whereNotIn('id', $linked)
            ->when($exceptHubId, fn ($q) => $q->where('id', '!=', $exceptHubId))->orderBy('hub_name')->get();
    }

    /**
     * Part 134 (board 163b): the other warehouses this warehouse sends to, with the boxes waiting for each.
     * @return Collection<int, array{boxes: int, sections: array<string, int>}> keyed by warehouse id, most boxes first
     */
    public static function forWarehouses(?int $warehouseId): Collection
    {
        if (! WhSection::query()->exists()) {
            return collect();
        }
        $sections = WhSection::query()->when($warehouseId, fn ($q) => $q->where('warehouse_id', $warehouseId))
            ->whereNotNull('to_warehouse_id')->orderBy('code')->get(['id', 'code', 'to_warehouse_id']);
        if ($sections->isEmpty()) {
            return collect();
        }
        $counts = static::countBySection($warehouseId, $sections->pluck('id')->all());

        return $sections->groupBy('to_warehouse_id')
            ->map(function ($g) use ($counts) {
                $by = [];
                foreach ($g as $s) {
                    $by[$s->code] = ($by[$s->code] ?? 0) + ($counts[$s->id] ?? 0);
                }

                return ['boxes' => array_sum($by), 'sections' => $by];
            })
            ->sortByDesc('boxes');
    }

    /**
     * Part 134 (board 163): boxes waiting on the floor by the province written on the address (cleaned), same rule as the section totals.
     * @return array<string, int> clean province => boxes
     */
    public static function byProvince(?int $warehouseId): array
    {
        $out = [];
        foreach (static::waiting($warehouseId)->toBase()->selectRaw('invoices.receiver_province as p, count(*) as n')->groupBy('invoices.receiver_province')->get() as $r) {
            $k = \App\Support\Boxes\Sections::clean($r->p);
            if ($k !== '') {
                $out[$k] = ($out[$k] ?? 0) + (int) $r->n;
            }
        }

        return $out;
    }

    /** Part 134: boxes on the floor of a warehouse, on no open trip, not on hold (the one rule for every count). */
    public static function waiting(?int $warehouseId)
    {
        $q = Inventory::query()->onFloor($warehouseId)
            ->whereDoesntHave('tripInvoices', fn ($t) => $t->whereHas('deliverylog')->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')))
            ->whereDoesntHave('whTripInvoices', fn ($m) => $m->whereHas('whdeliverylog')->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')));
        Holds::exclude($q, 'invoices.id');

        return $q;
    }

    /** @return array<int, int> section id => boxes waiting */
    protected static function countBySection(?int $warehouseId, array $sectionIds): array
    {
        $q = Inventory::query()->onFloor($warehouseId)
            ->whereIn('invoices.wh_section_id', $sectionIds)
            ->whereDoesntHave('tripInvoices', fn ($t) => $t->whereHas('deliverylog')->where(fn ($w) => $w->where('is_delivered', false)->orWhereNull('is_delivered')))
            ->whereDoesntHave('whTripInvoices', fn ($m) => $m->whereHas('whdeliverylog')->where(fn ($w) => $w->where('is_unloaded', false)->orWhereNull('is_unloaded')));
        Holds::exclude($q, 'invoices.id');

        return $q->toBase()->selectRaw('invoices.wh_section_id as s, count(*) as n')->groupBy('invoices.wh_section_id')
            ->pluck('n', 's')->map(fn ($n) => (int) $n)->all();
    }
}
