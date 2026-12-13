<?php

namespace App\Filament\Resources\Searchinvs\Pages;

use App\Filament\Shared\Boxes\FindBoxPage;
use App\Filament\Resources\Searchinvs\SearchinvResource;

/** Part 90 (board 125): Find box, new look (the old table is ListSearchinvs, at /table). */
class FindBox extends FindBoxPage
{
    protected static string $resource = SearchinvResource::class;

    protected function oldTableUrl(): ?string
    {
        return SearchinvResource::getUrl('table');
    }
}
