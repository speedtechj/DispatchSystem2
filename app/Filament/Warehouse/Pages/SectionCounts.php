<?php

namespace App\Filament\Warehouse\Pages;

use App\Filament\Shared\Counts\SectionCountsPage;
use App\Filament\Warehouse\Resources\Searchinvs\SearchinvResource;

class SectionCounts extends SectionCountsPage
{
    protected static function findUrl(string $code): string
    {
        return SearchinvResource::getUrl('index', ['tableSearch' => $code]);
    }
}
