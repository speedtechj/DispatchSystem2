<?php

namespace App\Support\Warehouses;

use App\Models\User;
use App\Models\Warehouses\SortScan;
use App\Support\Ai\Ai;
use App\Support\Ai\AiUnavailable;
use Illuminate\Support\Facades\Cache;
use Illuminate\Support\Str;

/**
 * Part 58 (board 99 F): help for Sort to trips. The rules always give an answer; the AI (Settings → AI →
 * "Sort to trips helper") only reads messy addresses and writes the end-of-sort summary. The office approves
 * every change; the scan itself is decided by the routes, never by the AI.
 */
class SortAi
{
    public const FEATURE = 'sort_ai';

    public static function on(): bool
    {
        try {
            return Ai::enabled(static::FEATURE);
        } catch (\Throwable) {
            return false;
        }
    }

    /**
     * 1 · Before sorting: which trips to open, and routes of today with waiting boxes but no trip yet.
     *
     * @param  list<array>  $open  Sorter::info() of the open trips
     * @return array{open: list<array{name: string, color: string, wait: int}>, missing: list<array{name: string, color: string, wait: int}>}
     */
    public static function tripsToOpen(User $u, array $open, array $waiting): array
    {
        $routes = Routes::of((int) $u->warehouse_id);
        $hasTrip = collect($open)->pluck('route')->filter()->flip();
        $out = ['open' => [], 'missing' => []];
        foreach ($routes as $r) {
            $w = (int) ($waiting[$r->id] ?? 0);
            if (! $w) {
                continue;
            }
            $row = ['name' => $r->name, 'color' => $r->color, 'wait' => $w];
            if (isset($hasTrip[$r->id])) {
                $out['open'][] = $row;
            } elseif (Routes::isDay($r)) {
                $out['missing'][] = $row;
            }
        }
        usort($out['open'], fn ($a, $b) => $b['wait'] <=> $a['wait']);

        return $out;
    }

    /**
     * 2 · A box whose city is on no route: the route it most likely belongs to.
     * Rules: the route that has the most places in the same province. AI (when on): reads the full address.
     *
     * @return array{route: int, name: string, color: string, why: string, ai: bool}|null
     */
    public static function routeFor(int $warehouseId, ?string $province, ?string $city, ?string $address = null): ?array
    {
        $routes = Routes::of($warehouseId);
        if ($routes->isEmpty()) {
            return null;
        }
        $pk = Routes::pk($province);
        $byProv = $routes->map(fn ($r) => ['r' => $r, 'n' => $r->places->where('province_key', $pk)->count()])->filter(fn ($x) => $x['n'] > 0)->sortByDesc('n');
        $rule = $byProv->first();
        $pick = $rule ? ['route' => (int) $rule['r']->id, 'name' => $rule['r']->name, 'color' => $rule['r']->color,
            'why' => 'Same province: '.$rule['r']->name.' has '.$rule['n'].' '.Str::plural('place', $rule['n']).' in '.Str::title((string) $province).'.', 'ai' => false] : null;
        if (! static::on()) {
            return $pick;
        }
        $key = 'sortai.route.'.$warehouseId.'.'.md5($pk.'|'.Routes::ck($city).'|'.$address.'|'.$routes->max('updated_at'));
        try {
            $ai = Cache::remember($key, now()->addDay(), fn () => Ai::json(static::FEATURE,
                'You help a Philippine delivery warehouse. A box address is on no delivery route. Pick the one route whose places are nearest to the address, '
                .'by road, inside the same area. Answer as {"route_id": id, "reason": "one short sentence"}; answer {"route_id": null} when none is near.',
                json_encode(['address' => $address, 'city' => $city, 'province' => $province,
                    'routes' => $routes->map(fn ($r) => ['id' => $r->id, 'name' => $r->name, 'places' => $r->places->map(fn ($p) => trim(($p->city ? $p->city.', ' : 'all of ').$p->province))->values()])->values()], JSON_UNESCAPED_UNICODE),
                'fast', 300));
            $r = isset($ai['route_id']) ? $routes->firstWhere('id', (int) $ai['route_id']) : null;
            if ($r) {
                return ['route' => (int) $r->id, 'name' => $r->name, 'color' => $r->color, 'why' => Str::limit((string) ($ai['reason'] ?? ''), 180), 'ai' => true];
            }
        } catch (AiUnavailable|\Throwable) {
            // the rules' answer stays
        }

        return $pick;
    }

    /**
     * 3 · Routes to fix: cities rejected as "no route" this week, with the route they most likely belong to.
     *
     * @return list<array{province: string, city: string, n: int, route: ?array}>
     */
    public static function routeFixes(int $warehouseId, int $hubId): array
    {
        return SortScan::where('logistichub_id', $hubId)->where('warehouse_id', $warehouseId)->where('result', 'no_route')->whereNull('undone_at')->where('created_at', '>=', now()->subDays(7))
            ->get(['province', 'city', 'code'])
            ->groupBy(fn ($s) => Routes::pk($s->province).'|'.Routes::ck($s->city))
            ->reject(fn ($g) => Routes::routeIdFor($warehouseId, $g->first()->province, $g->first()->city)) // fixed already
            ->map(fn ($g) => ['province' => Str::title((string) $g->first()->province), 'city' => Str::title((string) $g->first()->city), 'n' => $g->pluck('code')->unique()->count(),
                'route' => static::routeFor($warehouseId, $g->first()->province, $g->first()->city)])
            ->sortByDesc('n')->values()->take(8)->all();
    }

    /**
     * 4 · The end-of-sort summary: what went well, what is missing, what to do tomorrow.
     * Rules write it; the AI (when on) writes it in plain words from the same numbers.
     *
     * @return array{lines: list<string>, ai: bool}
     */
    public static function summary(int $warehouseId, int $hubId, array $trips, bool $useAi = false): array
    {
        $t = Sorter::today($hubId, $warehouseId);
        $combos = Sorter::openCombos(collect($trips)->pluck('id')->all());
        $full = collect($trips)->filter(fn ($x) => $x['cap'] && $x['space'] >= $x['cap'])->pluck('name')->all();
        $waiting = Routes::waiting($warehouseId, $hubId);
        $bad = $t['scans']->whereIn('result', Sorter::BAD)->countBy('result');
        $lines = [
            '✅ '.$t['ok'].' '.Str::plural('box', $t['ok']).' sorted onto '.count($t['byTrip']).' '.Str::plural('trip', count($t['byTrip'])).($full ? '; full: '.implode(', ', $full) : '').'.',
            '❌ '.$t['bad'].' not allowed'.($bad->isNotEmpty() ? ' ('.$bad->map(fn ($n, $k) => $n.' '.str_replace('_', ' ', $k))->join(', ').')' : '').'.',
        ];
        if ($combos->isNotEmpty()) {
            $lines[] = '📦 Combos not whole: '.$combos->take(3)->map(fn ($c) => $c['inv'].' ('.$c['have'].'/'.$c['total'].($c['where'] ? ', '.$c['where'] : '').')')->join(', ').'.';
        }
        $next = Routes::of($warehouseId)->filter(fn ($r) => ($waiting[$r->id] ?? 0) > 0)->map(fn ($r) => $r->name.' '.$waiting[$r->id])->take(4)->join(', ');
        if ($next !== '') {
            $lines[] = '➡ Still waiting by route: '.$next.'.';
        }
        if (! $useAi || ! static::on()) {
            return ['lines' => $lines, 'ai' => false];
        }
        try {
            $text = Ai::text(static::FEATURE,
                'You write a short end-of-shift note for a warehouse office in the Philippines, in plain English. Use the numbers given, nothing else. '
                .'Three to five short lines: what went well, what is missing, and one or two concrete things to do tomorrow (which route trips to open early, which cities to put on a route).',
                implode("\n", $lines).' Rejected cities with no route this week: '.collect(static::routeFixes($warehouseId, $hubId))->map(fn ($f) => $f['city'].' ('.$f['n'].')')->join(', '),
                'fast', 400);
            $ai = array_values(array_filter(array_map('trim', preg_split('/\R/', $text))));

            return ['lines' => $ai ?: $lines, 'ai' => (bool) $ai];
        } catch (AiUnavailable|\Throwable) {
            return ['lines' => $lines, 'ai' => false];
        }
    }
}
