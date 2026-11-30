<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Support\Dev\Health as H;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;

/** Part 49 (board 91, Health at errors). */
class Health extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.health';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedHeart;

    protected static ?string $navigationLabel = 'Health at errors';

    protected static ?string $title = 'Health at errors';

    protected static ?string $slug = 'health';

    protected static ?int $navigationSort = 3;

    protected function getViewData(): array
    {
        return ['tiles' => H::tiles(), 'settings' => H::settings(), 'errors' => H::errors()];
    }
}
