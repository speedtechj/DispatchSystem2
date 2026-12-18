<?php

namespace App\Filament\Warehouse\Resources\Deliverylogs\Pages;

use App\Filament\Shared\Trips\ListsTrips;
use App\Filament\Shared\Widgets\RoutesToday;
use App\Filament\Shared\Widgets\TripBoard;
use App\Filament\Warehouse\Resources\Deliverylogs\DeliverylogResource;
use Filament\Resources\Pages\ListRecords;
use Livewire\Attributes\On;

class ListDeliverylogs extends ListRecords
{
    use ListsTrips;

    protected static string $resource = DeliverylogResource::class;

    protected function getHeaderWidgets(): array
    {
        return [
            \App\Filament\Shared\Widgets\TripHealthWidget::class, // Part 107
            RoutesToday::class,
            TripBoard::make(['kind' => 'delivery', 'resource' => DeliverylogResource::class]),
        ];
    }

    /** Part 55: a route card was clicked: show Direct · that route. */
    #[On('ds-route-filter')]
    public function routeFilter(int $id): void
    {
        $this->tableFilters['going'] = ['v' => 'direct', 'r' => (string) $id];
        $this->resetPage();
    }

    public function getWidgetData(): array
    {
        return ['activeCard' => data_get($this->tableFilters, 'board.value')];
    }
}
