<?php

namespace App\Filament\Delivery\Pages;

use App\Filament\Chat\ChatInbox;
use App\Models\Tripinvoice;
use App\Support\Chat\Chats;
use App\Support\DriverTrip;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/**
 * Part 51 (board 94, A) and Part 52 (board 96, C): Driver app › 💬 Chat. People of the office and of the driver's hub
 * (online first), the chat of a stop (from the 💬 on a box) or of the trip. Only the trips this driver is on.
 */
class Chat extends ChatInbox
{
    protected string $view = 'filament.chat.phone';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'chat';

    #[Url]
    public ?int $stop = null;

    #[Url]
    public ?int $trip = null;

    public static function canAccess(): bool
    {
        return Chats::ready() && Chats::on('driver') && (bool) Auth::user();
    }

    public function mount(): void
    {
        $dt = DriverTrip::for(Auth::user());
        if ($this->stop && $dt->trip) {
            $ti = $dt->boxes()->whereKey($this->stop)->first();
            if ($ti instanceof Tripinvoice) {
                $this->t = Chats::forStop($ti, $dt->trip)->id;
            }
        } elseif ($this->trip && $dt->trip) {
            $this->t = Chats::forTrip($dt->trip)->id;
        }
        $this->stop = null;
        $this->trip = null;
        parent::mount();
    }

    protected function getViewData(): array
    {
        return parent::getViewData() + ['phone' => ['cls' => 'ds-dr', 'back' => Dashboard::getUrl(), 'place' => 'Office at hub mo', 'trip' => (bool) DriverTrip::for(Auth::user())->trip, 'topNote' => ' SA OFFICE AT HUB']];
    }

    public function back(): void
    {
        if (! $this->t) {
            $this->redirect(Dashboard::getUrl());

            return;
        }
        $this->t = null;
    }
}
