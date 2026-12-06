<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\AppSetting;
use App\Support\Dev\Dev;
use App\Support\Live\Live;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;

/** Part 51 (board 95): Developer › Live (Reverb). Set up the keys, the two Plesk lines, test; or one script as root. */
class LiveReverb extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.live';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedSignal;

    protected static ?string $navigationLabel = 'Live (Reverb)';

    protected static ?string $title = 'Live (Reverb)';

    protected static ?string $slug = 'live';

    protected static ?int $navigationSort = 6;

    public string $way = 'a';

    public ?array $test = null;

    public function setupKeys(): void
    {
        if (! Live::installed()) {
            Notification::make()->title('Hindi pa naka-install ang laravel/reverb. Patakbuhin muna: composer require laravel/reverb')->danger()->send();

            return;
        }
        $w = Live::setup();
        Dev::log('live.setup', ['written' => $w], 'done', Auth::user());
        Notification::make()->title($w ? 'Nagawa ang keys sa .env ('.count($w).')' : 'Nasa .env na ang keys.')->success()->send();
    }

    public function runTest(): void
    {
        $this->test = Live::test();
    }

    public function toggleLive(): void
    {
        AppSetting::put('live.on', ! Live::enabled());
        Cache::forget('live.up');
    }

    public function setPoll(int $s): void
    {
        if (in_array($s, [5, 10, 30], true)) {
            AppSetting::put('live.poll', $s);
        }
    }

    protected function getViewData(): array
    {
        $php = PHP_BINARY ?: '/opt/plesk/php/8.4/bin/php';
        $seen = (int) (Cache::get('schedule.seen') ?: 0);

        return [
            'installed' => Live::installed(),
            'configured' => Live::configured(),
            'enabled' => Live::enabled(),
            'up' => Live::up(),
            'scheduler' => $seen > time() - 600,
            'keepSeen' => Cache::get('live.keep.seen'),
            'task' => 'cd '.base_path().' && '.$php.' artisan reverb:keep',
            'nginx' => Live::nginx(),
            'script' => 'sudo bash '.base_path('setup-reverb.sh'),
            'poll' => (int) AppSetting::get('live.poll', 10),
            'lastError' => Cache::get('live.last_error'),
            'channels' => [
                ['chat.{id}', 'Isang chat', 'Ang mga taong may karapatang makita ang chat (office, ang hub nito, ang crew ng trip)', true],
                ['App.Models.User.{id}', 'Bell ng isang tao', 'Darating pa · ngayon bawat 30 seg ang bell ng Filament', false],
                ['hub.{id}', 'Isang hub', 'Darating pa · trip board, bilangan', false],
                ['trip.{id}', 'Isang trip', 'Darating pa · nasaan ang truck, stops', false],
            ],
            'uses' => [
                ['Chat', 'Dumarating agad ang mensahe', true],
                ['Bell (notifications)', 'Darating pa · bawat 30 seg muna', false],
                ['Trip board at Plan trips', 'Darating pa · polling muna', false],
                ['Truck tracking', 'Darating pa · polling muna', false],
            ],
        ];
    }
}
