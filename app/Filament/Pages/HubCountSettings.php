<?php

namespace App\Filament\Pages;

use App\Models\Logistichub;
use App\Support\Hubs\HubCounts as Counts;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 48b (board 89, B) · Settings → Hub counts: per hub Off / Optional / Scheduled, and the one-time count at moving time. */
class HubCountSettings extends Page
{
    protected string $view = 'filament.counts.hub-count-settings';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedAdjustmentsHorizontal;

    protected static ?string $navigationLabel = 'Hub counts';

    protected static ?string $title = 'Settings · Hub counts';

    protected static ?string $slug = 'hub-count-settings';

    /** hub id => [mode, every, day, days, grace, spot] */
    public array $cfg = [];

    public bool $cutover = false;

    public static function canAccess(): bool
    {
        return Counts::ready() && \App\Http\Controllers\CountExportController::isOffice(Auth::user());
    }

    public function mount(): void
    {
        $this->cutover = Counts::cutoverOn();
        foreach (Counts::hubs() as $h) {
            $this->cfg[$h->id] = [
                'mode' => $h->count_mode ?? 'off', 'every' => $h->count_every ?? 'week', 'day' => (int) ($h->count_day ?? 1),
                'days' => (int) ($h->count_days ?? 0), 'grace' => (int) ($h->count_grace ?? 2), 'spot' => (bool) $h->count_spot,
            ];
        }
    }

    public function setMode(int $hubId, string $mode): void
    {
        if (isset($this->cfg[$hubId], Counts::MODES[$mode])) {
            $this->cfg[$hubId]['mode'] = $mode;
        }
    }

    public function toggleCutover(): void
    {
        $this->cutover = ! $this->cutover;
        Counts::setCutover($this->cutover);
        Notification::make()->title($this->cutover ? 'Naka-on ang bilangan sa paglipat. Lalabas ito sa Scan app ng bawat hub.' : 'Naka-off ang bilangan sa paglipat.')->success()->send();
    }

    public function save(): void
    {
        $n = 0;
        foreach ($this->cfg as $id => $v) {
            $hub = Logistichub::find($id);
            if (! $hub) {
                continue;
            }
            $hub->forceFill([
                'count_mode' => isset(Counts::MODES[$v['mode'] ?? '']) ? $v['mode'] : 'off',
                'count_every' => isset(Counts::EVERY[$v['every'] ?? '']) ? $v['every'] : 'week',
                'count_day' => min(7, max(1, (int) ($v['day'] ?? 1))),
                'count_days' => ($d = (int) ($v['days'] ?? 0)) > 0 ? $d : null,
                'count_grace' => min(14, max(0, (int) ($v['grace'] ?? 2))),
                'count_spot' => (bool) ($v['spot'] ?? false),
            ]);
            if ($hub->isDirty()) {
                $hub->save();
                $n++;
            }
        }
        Notification::make()->title($n ? 'Na-save · '.$n.' hub' : 'Walang binago.')->success()->send();
    }

    protected function getViewData(): array
    {
        $hubs = Counts::hubs()->keyBy('id');

        return [
            'hubs' => $hubs,
            'holding' => $hubs->map(fn ($h) => Counts::holding($h->id)->count()),
            'cutDone' => $hubs->map(fn ($h) => Counts::cutoverDone($h->id)),
            'overviewUrl' => HubCounts::getUrl(),
        ];
    }
}
