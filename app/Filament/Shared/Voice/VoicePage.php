<?php

namespace App\Filament\Shared\Voice;

use App\Support\Voice\Voice;
use Filament\Facades\Filament;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Illuminate\Support\Facades\Auth;

/**
 * Part 62: what the phone or computer says after a scan.
 * Admin: the default for all. Warehouse: its staff. Company: its hub staff and drivers. Mute stays per phone.
 */
class VoicePage extends Page
{
    protected string $view = 'filament.voice.settings';

    protected static ?string $slug = 'voice';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-speaker-wave';

    protected static ?string $title = 'Voice';

    protected static ?string $navigationLabel = 'Voice';

    public array $s = [];

    public static function canAccess(): bool
    {
        $u = Auth::user();
        if (! $u) {
            return false;
        }

        return match (static::panelId()) {
            'warehouse' => (bool) $u->warehouse_id,
            'company' => (bool) $u->logistichub_id,
            default => true,
        };
    }

    public static function panelId(): string
    {
        return Filament::getCurrentPanel()?->getId() ?? 'admin';
    }

    /** @return array{0: string, 1: ?int} */
    protected function scope(): array
    {
        $u = Auth::user();

        return match (static::panelId()) {
            'warehouse' => ['wh', (int) $u->warehouse_id],
            'company' => ['hub', (int) $u->logistichub_id],
            default => ['default', null],
        };
    }

    public function mount(): void
    {
        [$scope, $id] = $this->scope();
        $this->s = Voice::get($scope, $id);
    }

    public function getSubheading(): ?string
    {
        return match (static::panelId()) {
            'warehouse' => 'What the phone or computer says after each scan, for all staff of your warehouse. Each person can still mute their own phone with 🔊.',
            'company' => 'What the phone or computer says after each scan, for your hub staff and drivers. Each person can still mute their own phone with 🔊.',
            default => 'The default for every warehouse and hub. A warehouse or a hub can change it for its own people on its Voice page.',
        };
    }

    public function save(): void
    {
        [$scope, $id] = $this->scope();
        Voice::put($scope, $id, $this->s);
        $this->s = Voice::get($scope, $id);
        Notification::make()->title('Voice saved')->body('Phones use it from their next page.')->success()->send();
    }

    protected function getViewData(): array
    {
        $tl = ($this->s['lang'] ?? 'en') === 'tl';

        return [
            'steps' => collect(Voice::STEPS)->map(fn ($v, $k) => ['label' => $v[0], 'say' => $k === 'unload' && ! ($this->s['names'] ?? true) ? ($tl ? 'Sa C B' : 'C B') : ($tl ? $v[2] : $v[1])])->all(),
            'driverSay' => $tl ? 'Na-deliver, 2 pa dito' : 'Delivered, 2 left here',
            'panel' => static::panelId(),
            'cfg' => ['lang' => $tl ? 'fil-PH' : 'en-US', 'rate' => ['slow' => 0.85, 'normal' => 1.0, 'fast' => 1.2][$this->s['speed'] ?? 'normal'] ?? 1.0, 'volume' => round(($this->s['volume'] ?? 90) / 100, 2)],
        ];
    }
}
