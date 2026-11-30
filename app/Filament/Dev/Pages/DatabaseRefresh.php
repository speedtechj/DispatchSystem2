<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\DevEvent;
use App\Support\Dev\DbRefresh;
use App\Support\Dev\SetupGuide;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Cache;
use Livewire\Attributes\Url;

/** Part 49 (board 92 v2): Database refresh, warehouse → warehouse2, one button. */
class DatabaseRefresh extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.database-refresh';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedCircleStack;

    protected static ?string $navigationLabel = 'Database refresh';

    protected static ?string $title = 'Database refresh';

    protected static ?string $slug = 'refresh';

    protected static ?int $navigationSort = 5;

    public string $mode = 'test';

    public bool $asking = false;

    public bool $keep = true;

    public bool $dl = true;

    #[Url]
    public ?int $run = null;

    public function mount(): void
    {
        $this->run ??= DbRefresh::running()?->id;
    }

    public function ask(): void
    {
        $this->asking = true;
    }

    public function cancel(): void
    {
        $this->asking = false;
    }

    public function start(): void
    {
        try {
            $e = DbRefresh::start($this->keep, $this->mode === 'final', Auth::user());
        } catch (\Throwable $ex) {
            Notification::make()->title($ex->getMessage())->danger()->send();

            return;
        }
        $this->asking = false;
        $this->run = $e->id;
        if (! DbRefresh::launch($e)) {
            $e->forceFill(['status' => 'failed', 'data' => ['error' => 'Hindi mapatakbo mula sa page. Sa SSH: bash refresh-db.sh']])->save();
            Notification::make()->title('Hindi mapatakbo mula sa page. Sa SSH: bash refresh-db.sh')->warning()->send();
        }
    }

    public function startOver(): void
    {
        $this->run = null;
        Cache::forget('dev.refresh.compare');
    }

    public function download(string $name)
    {
        $p = DbRefresh::backupPath($name);
        abort_unless($p, 404);

        return response()->download($p);
    }

    protected function getViewData(): array
    {
        $whyNot = DbRefresh::whyNot();
        $supported = $whyNot === null;
        $src = $supported ? rescue(fn () => DbRefresh::source(), null, false) : null;
        $p = $this->run ? DbRefresh::progress($this->run) : null;
        $running = $p && $p['status'] === 'running';
        $cmp = $src && ! $running ? rescue(fn () => Cache::remember('dev.refresh.compare', 60, fn () => DbRefresh::compare($src, \App\Models\User::where('is_developer', true)->count())), null, false) : null;
        if ($p && in_array($p['status'], ['done'], true) && ! empty($p['data']['compare'])) {
            $cmp = $p['data']['compare'];
        }

        return [
            'supported' => $supported, 'whyNot' => $whyNot, 'src' => $src, 'dst' => DbRefresh::target(), 'cmp' => $cmp,
            'locked' => DbRefresh::locked(), 'testMode' => DbRefresh::testMode(), 'ready' => SetupGuide::readyToGoLive(),
            'blockers' => SetupGuide::problems()->take(6), 'testrun' => (SetupGuide::results()['testrun']['st'] ?? '') === 'ok',
            'p' => $p, 'running' => $running, 'steps' => DbRefresh::STEPS,
            'history' => rescue(fn () => DevEvent::with('user:id,first_name')->where('kind', 'refresh')->latest('id')->limit(6)->get(), collect(), false),
            'last' => rescue(fn () => DevEvent::where('kind', 'refresh')->where('status', 'done')->latest('id')->first(), null, false),
        ];
    }
}
