<?php

namespace App\Filament\Warehouse\Resources\Searchinvs\Pages;

use App\Filament\Warehouse\Resources\Searchinvs\SearchinvResource;
use Filament\Actions\CreateAction;
use Filament\Resources\Pages\ListRecords;

class ListSearchinvs extends ListRecords
{
    protected static string $resource = SearchinvResource::class;

    protected function getHeaderActions(): array
    {
        return [
       //     CreateAction::make(),
        ];
    }

    /** Part 90: the old table, kept beside the new Find box. */
    public function getTitle(): string
    {
        return 'Find box · old table';
    }
}
