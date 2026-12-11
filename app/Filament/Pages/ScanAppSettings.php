<?php

namespace App\Filament\Pages;

use App\Support\Trips\ScanTrips;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/** Part 81 (board 118 D5): Admin › Settings › Scan app: show only trips made on or after the day the new system started. */
class ScanAppSettings extends Page
{
    protected string $view = 'filament.pages.scan-app-settings';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedQrCode;

    protected static ?string $navigationLabel = 'Scan app';

    protected static ?string $title = 'Scan app';

    protected static ?string $slug = 'scan-app-settings';

    public ?string $from = null;

    /** @var array<string, bool> */
    public array $groups = [];

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->from = ScanTrips::from()?->toDateString();
        $on = ScanTrips::groups();
        foreach (array_keys(ScanTrips::GROUPS) as $g) {
            $this->groups[$g] = in_array($g, $on, true);
        }
    }

    public function save(): void
    {
        $this->validate(['from' => 'nullable|date']);
        ScanTrips::save($this->from ?: null, array_keys(array_filter($this->groups)));
        Notification::make()->title($this->from ? 'Saved · Scan app shows trips from '.\Illuminate\Support\Carbon::parse($this->from)->format('M j, Y') : 'Saved · Scan app shows every trip')->success()->send();
    }

    protected function getViewData(): array
    {
        return ['hidden' => ScanTrips::hidden($this->from)];
    }
}
