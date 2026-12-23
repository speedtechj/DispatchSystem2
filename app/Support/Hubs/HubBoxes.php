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
        if (! $warehouseId || ! WhSection::query()->exists()) {
            return collect();
        }
        $sections = WhSection::query()->where('warehouse_id', $warehouseId)->whereNotNull('logistichub_id')->orderBy('code')->get(['id', 'code', 'logistichub_id']);
        if ($sections->isEmpty()) {
            return collect();
        }
        $counts = static::countBySection($warehouseId, $sections->pluck('id')->all());
        $hubs = Logistichub::query()->whereIn('id', $sections->pluck('logistichub_id')->unique())->get()->keyBy('id');

        return $sections->groupBy('logistichub_id')
            ->filter(fn ($g, $hubId) => $hubs->has($hubId))
            ->map(fn ($g, $hubId) => ['hub' => $hubs[$hubId], 'sections' => $g->pluck('code')->all(),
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

    /** @return array<int, int> section id => boxes waiting */
    protected static function countBySection(int $warehouseId, array $sectionIds): array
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
