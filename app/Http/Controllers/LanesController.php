<?php

namespace App\Http\Controllers;

use App\Models\Boxes\WhSection;
use App\Models\Container;
use App\Models\Warehouse;
use App\Support\Boxes\Lanes;
use App\Support\Boxes\Sections;
use Illuminate\Http\Request;
use Illuminate\Http\Response;

/** Part 89 (board 124): printable lane signs, and the combos of a container (office only, read-only). */
class LanesController extends Controller
{
    protected function office(Request $request): void
    {
        $u = $request->user();
        abort_unless($u && ($u->hasRole('super_admin') || $u->warehouse_id), 403);
    }

    public function signs(Request $request): Response
    {
        abort_unless(Sections::ready(), 404);
        $user = $request->user();
        $warehouse = Warehouse::findOrFail((int) $request->query('warehouse'));
        abort_unless($user?->hasRole('super_admin') || (int) $user?->warehouse_id === $warehouse->id, 403);

        $sections = WhSection::where('warehouse_id', $warehouse->id)->where('is_active', true)->where('kind', 'area')
            ->orderBy('sort')->orderBy('code')->get()
            ->map(fn (WhSection $s) => ['code' => $s->code, 'name' => $s->name ?: $s->goesTo(), 'color' => $s->color]);

        return response()->view('boxes.lane-signs', ['warehouse' => $warehouse, 'sections' => $sections]);
    }

    public function combos(Request $request, int $container): Response
    {
        $this->office($request);
        $c = Container::findOrFail($container);
        $combos = Lanes::combos($c);

        return response()->view('boxes.container-combos', [
            'container' => $c, 'combos' => $combos,
            'open' => $combos->filter(fn ($x) => $x['missing'] !== [])->values(),
            'done' => $combos->filter(fn ($x) => $x['missing'] === [])->values(),
        ]);
    }
}
