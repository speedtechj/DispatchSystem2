<?php

namespace App\Filament\Warehouse\Resources\Inventories\Pages;



use App\Filament\Warehouse\Resources\Inventories\InventoryResource;
use App\Filament\Warehouse\Resources\Inventories\Widgets\InventoryAllWidget;
use Filament\Actions\CreateAction;
use Filament\Resources\Pages\ListRecords;

class ListInventories extends ListRecords
{
    protected static string $resource = InventoryResource::class;

    protected function getHeaderActions(): array
    {
        return [
    //        CreateAction::make(),
        ];
    }
    protected function getHeaderWidgets(): array
    {
        return [
            InventoryAllWidget::class,
            \App\Filament\Shared\Inventory\WhyOnFloorWidget::class, // Part 64
        ];
    }
    /** Part 64: a Why on floor fix changes the list below. */
    #[\Livewire\Attributes\On('floor-fixed')]
    public function floorFixed(): void
    {
        $this->resetPage();
    }

    public function getWidgetData(): array
    {
        return [
            'provinces' => array_values(array_filter(
                (array) data_get($this->tableFilters, 'receiver_province.values', [])
            )),

        ];
    }
}
