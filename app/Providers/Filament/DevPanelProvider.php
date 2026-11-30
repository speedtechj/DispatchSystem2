<?php

namespace App\Providers\Filament;

use App\Filament\Auth\DevLogin;
use App\Providers\Filament\Concerns\ConfiguresDispatchPanel;
use Filament\Panel;
use Filament\PanelProvider;
use Filament\Support\Colors\Color;
use Filament\View\PanelsRenderHook;
use Illuminate\Support\Facades\Blade;

/** Part 49 (board 91): the Developer panel at /dev. Only accounts with is_developer (php artisan dev:grant) can open it. */
class DevPanelProvider extends PanelProvider
{
    use ConfiguresDispatchPanel;

    public function panel(Panel $panel): Panel
    {
        return $this->dispatchPanel($panel, 'Developer', DevLogin::class)
            ->id('dev')
            ->path('dev')
            ->colors(['primary' => Color::hex('#d64236'), 'gray' => Color::Slate, 'success' => Color::hex('#17895e'), 'warning' => Color::hex('#e08a00'), 'danger' => Color::hex('#cf3b3b'), 'info' => Color::hex('#2f6f9f')])
            ->discoverPages(in: app_path('Filament/Dev/Pages'), for: 'App\\Filament\\Dev\\Pages')
            ->homeUrl(fn (): string => \App\Filament\Dev\Pages\SystemStatus::getUrl())
            ->renderHook(PanelsRenderHook::BODY_START, fn (): string => Blade::render('<div style="height:4px;background:#d64236"></div>'));
    }
}
