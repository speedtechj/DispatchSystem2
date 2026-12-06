<?php

namespace App\Filament\Scan\Pages;

use App\Filament\Chat\ChatInbox;
use App\Models\BoxPhoto;
use App\Models\Invoice;
use App\Support\Chat\Chats;
use Filament\Notifications\Notification;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/**
 * Part 52 (board 96, D): Scan app › 💬. The same chat as the panel of this person (warehouse or hub),
 * on the phone. From a scanned box: “💬 Chat tungkol sa box na ito”, with the photo just taken.
 */
class Chat extends ChatInbox
{
    protected string $view = 'filament.chat.phone';

    protected static bool $shouldRegisterNavigation = false;

    protected static ?string $slug = 'chat';

    #[Url]
    public ?string $box = null;

    public static function canAccess(): bool
    {
        return Chats::ready() && (bool) Auth::user();
    }

    public function mount(): void
    {
        if ($this->box && ($inv = Invoice::where('invoice', $this->box)->first())) {
            $t = Chats::forBox($inv);
            if (Chats::canSee(Auth::user(), $t)) {
                $this->t = $t->id;
                $this->scanPhoto = BoxPhoto::where('invoice_id', $inv->id)->where('user_id', Auth::id())->where('created_at', '>=', now()->subMinutes(30))->latest('id')->value('id');
            } else {
                Notification::make()->title('Hindi sakop ng '.(Auth::user()->panelcategory?->code === 'co' ? 'hub' : 'warehouse').' mo ang box na ito.')->warning()->send();
            }
        }
        $this->box = null;
        parent::mount();
    }

    public function back(): void
    {
        if (! $this->t) {
            $this->redirect(ScanApp::getUrl());

            return;
        }
        $this->t = null;
        $this->scanPhoto = null;
    }

    protected function getViewData(): array
    {
        $u = Auth::user();

        return parent::getViewData() + ['phone' => ['cls' => '', 'back' => ScanApp::getUrl(), 'place' => $u->warehouse?->name ?? $u->logistichub?->hub_name ?? 'Scan app', 'trip' => false, 'topNote' => '']];
    }
}
