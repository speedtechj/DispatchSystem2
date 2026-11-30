<?php

namespace App\Filament\Pages;

use App\Filament\Resources\Searchinvs\SearchinvResource;
use App\Filament\Shared\Counts\SectionCountsPage;

class SectionCounts extends SectionCountsPage
{
    protected static function findUrl(string $code): string
    {
        return SearchinvResource::getUrl('index', ['tableSearch' => $code]);
    }
}
