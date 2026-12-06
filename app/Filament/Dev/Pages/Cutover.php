<?php

namespace App\Filament\Dev\Pages;

use App\Filament\Dev\Concerns\DevOnly;
use App\Models\DevEvent;
use App\Support\Dev\Cutover as Steps;
use App\Support\Dev\DbRefresh;
use App\Support\Dev\SystemSwitch;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Symfony\Component\Process\Process;

/** Part 54 (board 97, C): Developer › Paglipat: from the old system to the new one, step by step. */
class Cutover extends Page
{
    use DevOnly;

    protected string $view = 'filament.dev.cutover';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowPathRoundedSquare;

    protected static ?string $navigationLabel = 'Paglipat';

    protected static ?string $title = 'Paglipat: luma → bago';

    protected static ?string $slug = 'paglipat';

    protected static ?int $navigationSort = 7;

    public string $tellText = "📢 Lilipat na tayo sa bagong system.\nKailan: Sabado, 9:00 PM.\nHuwag munang gumamit ng lumang system simula 9:00 PM. Pagbukas ng bago, dito na tayo mag-scan at mag-deliver.";

    public function doStep(string $step): void
    {
        $u = Auth::user();
        if (! Steps::open($step)) {
            Notification::make()->title('Tapusin muna ang naunang hakbang.')->warning()->send();

            return;
        }
        match ($step) {
            'tell' => ($n = Steps::tell($u, $this->tellText)) ? Notification::make()->title('📢 Naipadala sa '.$n.' tao')->success()->send() : Notification::make()->title('Hindi naipadala')->danger()->send(),
            'freeze', 'watch' => Steps::mark($step, $u),
            'compare' => $this->compare(),
            'open' => $this->openSystem(),
            default => null,
        };
    }

    protected function compare(): void
    {
        try {
            Steps::compare(Auth::user());
            Notification::make()->title(Steps::open('compare') ? 'May hindi pareho: tingnan ang talaan' : '✓ Pare-pareho ang bilang')->{Steps::open('compare') ? 'warning' : 'success'}()->send();
        } catch (\Throwable $e) {
            Notification::make()->title('Hindi mabasa ang lumang database')->body(mb_substr($e->getMessage(), 0, 160))->danger()->send();
        }
    }

    protected function openSystem(): void
    {
        if (SystemSwitch::isOff()) {
            SystemSwitch::turnOn(Auth::user(), 'Paglipat: bukas na ang bagong system');
        }
        Steps::mark('open', Auth::user());
        Notification::make()->title('✓ Bukas na ang bagong system')->success()->send();
    }

    /** Go back: put back the backup made just before the final refresh (in the background). */
    public function restore(): void
    {
        $file = Steps::finalBackup();
        if (! $file) {
            Notification::make()->title('Walang backup ng Final refresh.')->warning()->send();

            return;
        }
        $cmd = 'nohup '.escapeshellarg(DbRefresh::php()).' artisan dev:restore '.escapeshellarg(basename($file)).' --yes > '.escapeshellarg(storage_path('logs/dev-restore.log')).' 2>&1 &';
        (new Process(['bash', '-c', $cmd], base_path()))->run();
        \App\Support\Dev\Dev::log('cutover.restore', ['file' => basename($file)], 'running', Auth::user());
        Notification::make()->title('Ibinabalik ang backup… huwag munang gamitin ang system.')->warning()->send();
    }

    protected function getViewData(): array
    {
        $done = Steps::done();
        $keys = array_keys(Steps::STEPS);
        $run = DbRefresh::running();
        $status = @json_decode((string) @file_get_contents(storage_path('app/'.DbRefresh::BACKUPS.'/.restore.json')), true);

        return [
            'steps' => collect(Steps::STEPS)->map(fn ($s, $k) => ['k' => $k, 't' => $s[0], 'd' => $s[1], 'done' => $done[$k] ?? null, 'open' => Steps::open($k),
                'n' => array_search($k, $keys, true) + 1])->values()->all(),
            'nDone' => count(array_intersect_key($done, Steps::STEPS)),
            'testAt' => Steps::lastRefresh(false)?->updated_at,
            'running' => $run ? (DbRefresh::progress($run->id) ?? ['pct' => 0]) : null,
            'compare' => Steps::lastCompare(),
            'backup' => ($b = Steps::finalBackup()) ? basename($b) : null,
            'restoreStatus' => is_array($status) ? $status : null,
            'log' => rescue(fn () => DevEvent::with('user:id,first_name')->where('kind', 'like', 'cutover.%')->latest('id')->limit(12)->get(), collect(), false),
            'refreshUrl' => DatabaseRefresh::getUrl(),
            'setupUrl' => SetupGuide::getUrl(),
            'labels' => ['invoices' => 'Invoices (boxes)', 'delivered' => 'Na-deliver', 'deliverylogs' => 'Trips', 'containers' => 'Containers', 'users' => 'Users', 'newest' => 'Pinakabagong invoice'],
        ];
    }
}
