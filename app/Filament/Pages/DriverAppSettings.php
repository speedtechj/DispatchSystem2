<?php

namespace App\Filament\Pages;

use App\Models\AppSetting;
use App\Support\Auth\DriverPins;
use App\Support\Trips\NotTaken;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use UnitEnum;

/**
 * Part 87 (board 123 · O4): Admin › Settings › Driver app › Driver sign-in. Email + password with a PIN
 * when the driver sets one (now), or "PIN only" once every driver has a PIN (email + password hidden).
 */
class DriverAppSettings extends Page
{
    protected string $view = 'filament.pages.driver-app-settings';

    protected static string|UnitEnum|null $navigationGroup = 'Settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedDevicePhoneMobile;

    protected static ?string $navigationLabel = 'Driver app';

    protected static ?string $title = 'Driver app';

    protected static ?string $slug = 'driver-app-settings';

    public string $signIn = 'password';

    // Part 93 (board 129): Trip not taken by the driver
    public string $ntMode = 'after';

    public int $ntWait = 30;

    public string $ntAt = '09:00';

    public int $ntEvery = 60;

    /** @var list<string> */
    public array $ntPanels = [];

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->signIn = DriverPins::ready() ? DriverPins::mode() : 'password';
        $s = NotTaken::settings();
        [$this->ntMode, $this->ntWait, $this->ntAt, $this->ntEvery, $this->ntPanels] = [$s['mode'], $s['wait'], $s['at'], $s['every'], $s['panels']];
    }

    public function saveNotTaken(): void
    {
        NotTaken::save(['mode' => $this->ntMode, 'wait' => $this->ntWait, 'at' => $this->ntAt, 'every' => $this->ntEvery, 'panels' => $this->ntPanels]);
        $this->mount();
        Notification::make()->title('Saved · trip not taken popup')->body($this->ntPanels
            ? ($this->ntMode === 'day' ? 'Shows on the departure day at '.$this->ntAt.'.' : 'Shows '.$this->ntWait.' min after loading is done.')
            : 'Off: no panel is chosen.')->success()->send();
    }

    public function save(): void
    {
        if (! DriverPins::ready()) {
            return;
        }
        $this->signIn = $this->signIn === 'pin_only' ? 'pin_only' : 'password';
        if ($this->signIn === 'pin_only' && ($n = DriverPins::withoutPin()->count()) > 0) {
            Notification::make()->title('Not yet: '.$n.' '.str('driver')->plural($n).' without a PIN')
                ->body('PIN only turns on when every driver has a PIN. Otherwise they could not sign in.')->warning()->send();
            $this->signIn = 'password';

            return;
        }
        AppSetting::put('driver.sign_in', $this->signIn);
        Notification::make()->title($this->signIn === 'pin_only' ? 'Saved · drivers sign in with their PIN only' : 'Saved · email + password, PIN if the driver sets one')->success()->send();
    }

    protected function getViewData(): array
    {
        if (! DriverPins::ready()) {
            return ['pins' => false, 'all' => 0, 'without' => collect(), 'with' => 0];
        }
        $all = DriverPins::drivers()->count();
        $without = DriverPins::withoutPin();

        return ['pins' => true, 'all' => $all, 'without' => $without, 'with' => $all - $without->count()];
    }
}
