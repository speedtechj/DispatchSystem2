<?php

namespace App\Filament\Shared\Widgets;

use App\Models\Deliverylog;
use App\Support\Warehouses\Routes;
use Filament\Widgets\Widget;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\DB;

/**
 * Part 55 (board 98b): "🛣️ Ngayong araw ayon sa ruta" on top of the Warehouse's Delivery trips.
 * One card per route: today's trips and boxes, how far the delivery is, boxes still without a trip.
 * Click a card to show only that route's trips in the list.
 */
class RoutesToday extends Widget
{
    protected string $view = 'filament.widgets.routes-today';

    protected int|string|array $columnSpan = 'full';

    protected static bool $isLazy = false;

    public static function canView(): bool
    {
        return Routes::tripColumn() && Routes::has(Auth::user()?->warehouse_id);
    }

    public function pick(int $id): void
    {
        $this->dispatch('ds-route-filter', id: $id);
    }

    protected function getViewData(): array
    {
        $u = Auth::user();
        $wh = (int) $u->warehouse_id;
        $hub = $u->logistichub_id ? (int) $u->logistichub_id : null;
        $routes = Routes::of($wh);
        $waiting = Routes::waiting($wh, $hub);
        $trips = Deliverylog::query()->where('logistichub_id', $hub)->whereIn('route_id', $routes->pluck('id'))
            ->whereDate('departure_date', today())->get(['id', 'route_id']);
        $boxes = $trips->isEmpty() ? collect() : DB::table('tripinvoices')->join('invoices', 'invoices.id', '=', 'tripinvoices.invoice_id')
            ->whereIn('tripinvoices.deliverylog_id', $trips->pluck('id'))
            ->selectRaw('tripinvoices.deliverylog_id t, count(*) n, sum(case when invoices.is_delivered = 1 then 1 else 0 end) d')
            ->groupBy('tripinvoices.deliverylog_id')->get()->keyBy('t');

        $cards = $routes->map(function ($r) use ($trips, $boxes, $waiting) {
            $mine = $trips->where('route_id', $r->id);
            $n = $mine->sum(fn ($t) => (int) ($boxes[$t->id]->n ?? 0));
            $d = $mine->sum(fn ($t) => (int) ($boxes[$t->id]->d ?? 0));
            $day = Routes::isDay($r);

            return ['id' => $r->id, 'name' => $r->name, 'color' => $r->color, 'day' => $day, 'days' => Routes::daysText($r),
                'trips' => $mine->count(), 'boxes' => $n, 'pct' => $n ? (int) round($d / $n * 100) : 0, 'wait' => (int) ($waiting[$r->id] ?? 0)];
        });

        return ['cards' => $cards, 'none' => (int) ($waiting[0] ?? 0), 'routesUrl' => \App\Filament\Warehouse\Pages\Routes::getUrl()];
    }
}
