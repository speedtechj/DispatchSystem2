<?php

namespace App\Filament\Pages;

use App\Models\AppSetting;
use App\Models\Logistichub;
use App\Support\Chat\Chats;
use App\Support\Live\Live;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 51 (board 95, Admin › Settings › Chat): who can chat, hubs off, days kept, photos per message, quick replies. */
class ChatSettings extends Page
{
    protected string $view = 'filament.chat.settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedChatBubbleBottomCenterText;

    protected static ?string $navigationLabel = 'Chat';

    protected static ?string $title = 'Settings · Chat';

    protected static ?string $slug = 'chat-settings';

    public bool $driver = true;

    public bool $hub = true;

    public bool $warehouse = true;

    /** @var list<int> */
    public array $offHubs = [];

    public int $keepDays = 90;

    public int $maxPhotos = 4;

    /** @var list<array{0: string, 1: string}> */
    public array $quick = [];

    public static function canAccess(): bool
    {
        return Chats::ready() && Chats::isOffice(Auth::user());
    }

    public function mount(): void
    {
        $this->driver = Chats::on('driver');
        $this->hub = Chats::on('hub');
        $this->warehouse = Chats::on('warehouse');
        $this->offHubs = Chats::offHubs();
        $this->keepDays = Chats::keepDays();
        $this->maxPhotos = Chats::maxPhotos();
        $this->quick = Chats::quick();
    }

    public function addQuick(): void
    {
        $this->quick[] = ['', ''];
    }

    public function dropQuick(int $i): void
    {
        unset($this->quick[$i]);
        $this->quick = array_values($this->quick);
    }

    public function toggleHub(int $id): void
    {
        $this->offHubs = in_array($id, $this->offHubs, true) ? array_values(array_diff($this->offHubs, [$id])) : [...$this->offHubs, $id];
    }

    public function save(): void
    {
        $this->validate(['keepDays' => 'integer|min:7|max:730', 'maxPhotos' => 'integer|min:1|max:8', 'quick.*.0' => 'nullable|string|max:30', 'quick.*.1' => 'nullable|string|max:300']);
        AppSetting::put('chat.on.driver', $this->driver);
        AppSetting::put('chat.on.hub', $this->hub);
        AppSetting::put('chat.on.warehouse', $this->warehouse);
        AppSetting::put('chat.off_hubs', json_encode(array_values(array_map('intval', $this->offHubs))));
        AppSetting::put('chat.keep_days', $this->keepDays);
        AppSetting::put('chat.max_photos', $this->maxPhotos);
        $quick = collect($this->quick)->map(fn ($q) => [trim((string) ($q[0] ?? '')), trim((string) ($q[1] ?? ''))])->filter(fn ($q) => $q[0] !== '' && $q[1] !== '')->values()->all();
        AppSetting::put('chat.quick', json_encode($quick ?: Chats::DEFAULT_QUICK));
        $this->quick = Chats::quick();
        Notification::make()->title('Na-save ang Chat settings')->success()->send();
    }

    protected function getViewData(): array
    {
        return ['hubs' => Logistichub::orderBy('hub_name')->get(['id', 'hub_name']), 'live' => Live::live(), 'poll' => Live::poll()];
    }
}
