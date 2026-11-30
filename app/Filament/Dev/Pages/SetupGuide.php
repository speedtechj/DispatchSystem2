<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Support\Ai\AiFeatures;
use App\Support\Dev\SetupGuide as Guide;
use App\Support\Dev\SetupSteps;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Schema;
use Livewire\Attributes\Url;

/** Part 49 (board 90 v2): the Setup guide, 27 steps, with what is missing and what is wrong, from the data itself. */
class SetupGuide extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.setup-guide';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedListBullet;

    protected static ?string $navigationLabel = 'Setup guide';

    protected static ?string $title = 'Setup guide';

    protected static ?string $slug = 'setup';

    protected static ?int $navigationSort = 2;

    #[Url]
    public string $tab = 'step';

    #[Url]
    public string $sel = 'company';

    public string $aiF = 'all';

    public function pick(string $key): void
    {
        if (isset(SetupSteps::ALL[$key])) {
            $this->sel = $key;
            $this->tab = 'step';
        }
    }

    public function again(): void
    {
        Guide::results(true);
    }

    protected function getViewData(): array
    {
        $r = Guide::results();
        $keys = array_keys(SetupSteps::ALL);
        $i = array_search($this->sel, $keys, true);
        $i = $i === false ? 0 : $i;
        $cur = SetupSteps::ALL[$keys[$i]];
        $counted = collect($r)->reject(fn ($x) => $x['st'] === 'opt');
        $page = $cur[3] ? '\\App\\Filament\\'.$cur[3] : null;
        try {
            $url = $page && class_exists($page) ? $page::getUrl(panel: 'admin') : null;
        } catch (\Throwable) {
            $url = null;
        }
        $ai = Schema::hasTable('ai_settings') ? \App\Models\Ai\AiSetting::current() : null;

        return [
            'r' => $r, 'keys' => $keys, 'i' => $i, 'cur' => $cur, 'curKey' => $keys[$i], 'curUrl' => $url,
            'doneN' => $counted->where('st', 'ok')->count(), 'total' => $counted->count(),
            'bad' => Guide::problems('bad'), 'miss' => Guide::problems('miss'),
            'ai' => collect(AiFeatures::ALL)->map(fn ($f, $k) => ['t' => $f[0], 'd' => $f[1], 'w' => $f[2], 'key' => (bool) $f[3], 'on' => $ai?->isOn($k) ?? false])
                ->filter(fn ($a) => $this->aiF === 'all' || ($this->aiF === 'key' ? $a['key'] : ! $a['key'])),
            'aiKey' => $ai?->hasKey() ?? false,
            'canDemo' => Maintenance::canDemo(), 'demoUrl' => Maintenance::getUrl(),
        ];
    }
}
