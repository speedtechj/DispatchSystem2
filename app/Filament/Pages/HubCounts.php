<?php

namespace App\Filament\Pages;

use App\Models\Boxes\HubCount;
use App\Support\Hubs\HubCounts as Counts;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;

/** Part 48b (board 89, A) · Admin → Hub counts: which hubs count, how they did, what is overdue. */
class HubCounts extends Page
{
    protected string $view = 'filament.counts.hub-counts';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedClipboardDocumentCheck;

    protected static ?string $navigationLabel = 'Hub counts';

    protected static ?string $title = 'Hub counts';

    protected static ?string $slug = 'hub-counts';

    public static function canAccess(): bool
    {
        return Counts::ready() && \App\Http\Controllers\CountExportController::isOffice(Auth::user());
    }

    protected function getViewData(): array
    {
        $rows = Counts::overview();

        return [
            'rows' => $rows,
            'cutover' => Counts::cutoverOn(),
            'kpi' => [
                'on' => $rows->where('mode', '!=', 'off')->count(), 'all' => $rows->count(),
                'sched' => $rows->where('mode', 'scheduled')->count(), 'opt' => $rows->where('mode', 'optional')->count(),
                'done' => $rows->where('status.state', 'done')->count(),
                'overdue' => $rows->where('status.state', 'overdue')->count(),
                'missing' => $rows->sum(fn ($r) => (int) ($r['last']?->missing ?? 0)),
                'open' => $rows->sum('openFlags'),
                'cut' => $rows->where('cutover', true)->count(),
            ],
            'recent' => HubCount::with('hub:id,hub_name', 'user:id,first_name')->whereNotNull('finished_at')->latest('finished_at')->limit(8)->get(),
            'settingsUrl' => HubCountSettings::getUrl(),
            'xls' => route('counts.export', ['what' => 'hubs']),
        ];
    }
}
