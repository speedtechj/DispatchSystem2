<?php

namespace App\Support\Boxes;

use App\Models\Boxes\WhSection;
use App\Models\Container;
use App\Models\Invoice;
use Illuminate\Support\Collection;
use Illuminate\Support\Str;

/**
 * Part 89 (board 124): every section has a COMBO lane and a SINGLE lane on the floor. At unload the
 * screen says which one: COMBO when 2 or more boxes of the same customer came in this container, so a
 * box whose other boxes are in another container is SINGLE. Scan and Take picture are not changed.
 */
class Lanes
{
    /** ['lane' => 'combo'|'single'] for a normal section; nothing for trucks, transfers, returns, check. */
    public static function forRoute(?WhSection $section, ?array $setInfo): array
    {
        if (! $section || ($section->kind ?? 'area') !== 'area') {
            return [];
        }

        return ['lane' => ($setInfo['here'] ?? 1) >= 2 ? 'combo' : 'single'];
    }

    /**
     * The combos of a container: customers with 2 or more boxes in it, complete or not.
     *
     * @return Collection<int, array{name: string, section: ?string, boxes: array, of: int, off: int, missing: array}>
     */
    public static function combos(Container $container): Collection
    {
        $boxes = Invoice::query()->where('container_id', $container->id)->whereNotNull('set_key')
            ->with('whSection:id,code')->orderBy('invoice')
            ->get(['id', 'invoice', 'set_key', 'receiver_name', 'is_verified', 'wh_section_id', 'container_id', 'boxtype']);

        return $boxes->groupBy('set_key')->filter(fn ($g) => $g->count() >= 2)
            ->map(fn ($g) => [
                'name' => Str::title((string) $g->first()->receiver_name),
                'section' => $g->first(fn ($b) => $b->whSection)?->whSection?->code,
                'boxes' => $g->pluck('invoice')->all(),
                'of' => $g->count(),
                'off' => $g->where('is_verified', true)->count(),
                'missing' => $g->where('is_verified', '!=', true)->pluck('invoice')->all(),
                // Part 120 (board 150 A): the box type of each box, box number => type ('' when none)
                'types' => $g->mapWithKeys(fn ($b) => [(string) $b->invoice => Str::title(trim((string) $b->boxtype))])->all(),
            ])
            ->sortBy(fn ($c) => [($c['missing'] ? 0 : 1), $c['section'] ?? 'ZZZ', $c['name']])->values();
    }
}
