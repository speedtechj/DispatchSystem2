<?php

namespace App\Filament\Delivery\Pages;

use App\Support\Auth\DriverPins;
use DomainException;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cookie;

/**
 * Part 87 (board 123 · P5): Driver app › Set a PIN. From the question after signing in, from the menu
 * ("Use a PIN"), or right after the office's one-time code. Type it, then type it again.
 */
class SetPin extends Page
{
    protected string $view = 'filament.delivery.pages.set-pin';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'pin';

    public ?string $error = null;

    public static function canAccess(): bool
    {
        return DriverPins::ready() && Auth::check();
    }

    public function getTitle(): string|Htmlable
    {
        return 'Set a PIN';
    }

    public function getHeading(): string|Htmlable
    {
        return '';
    }

    /** Called by the keypad when the PIN was typed twice. */
    public function save(string $first, string $again): void
    {
        $this->error = null;
        if ($first !== $again) {
            $this->error = 'The two PINs are not the same. Try again.';

            return;
        }
        try {
            DriverPins::set(Auth::user(), $first);
        } catch (DomainException $e) {
            $this->error = $e->getMessage();

            return;
        }
        session()->forget('pin.must_set');
        Cookie::queue(DriverPins::COOKIE, (string) Auth::id(), 60 * 24 * 365);
        Cookie::queue(Cookie::forget(DriverPins::LATER_COOKIE));
        Notification::make()->title('PIN saved')->body('Next time on this phone, just type your PIN.')->success()->send();
        $this->redirect(Dashboard::getUrl());
    }

    protected function getViewData(): array
    {
        return [
            'mustSet' => (bool) session('pin.must_set'),
            'hadPin' => DriverPins::hasPin(Auth::user()),
        ];
    }
}
