<?php

namespace App\Filament\Tables\Concerns;

use App\Support\Trips\AsLoaded;
use Filament\Support\Components\Attributes\Unexposed;
use Filament\Tables\Grouping\Group;
use Livewire\Attributes\Session;

/** Part 94 (board 130): "Order" on Boxes on this trip (Planned stops / As loaded · door first / front first). */
trait HasTripLoadOrder
{
    #[Session(key: 'trip-boxes.load-order')]
    public string $loadOrder = 'planned';

    public function setLoadOrder(string $order): void
    {
        $this->loadOrder = AsLoaded::order($order);
        $this->resetPage();
    }

    /** As loaded: one list in load order (Group by would put the receivers A → Z). Planned stops: as before. */
    #[Unexposed]
    public function getTableGrouping(): ?Group
    {
        return AsLoaded::order($this->loadOrder) === 'planned' ? parent::getTableGrouping() : null;
    }
}
