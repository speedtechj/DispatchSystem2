<?php

namespace App\Filament\Pages;

use App\Models\Boxes\BoxEvent;
use App\Models\Invoice;
use App\Models\User;
use App\Support\Boxes\BoxEvents;
use Filament\Pages\Page;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;

/** Part 129 (board 160b, D): Box checks today — who checked which box in the Scan app, and the problems found. */
class BoxChecks extends Page
{
    protected string $view = 'filament.boxes.box-checks';

    protected static string|\BackedEnum|null $navigationIcon = 'heroicon-o-magnifying-glass';

    protected static ?string $navigationLabel = 'Box checks';

    protected static ?string $title = 'Box checks';

    protected static ?string $slug = 'box-checks';

    protected static ?int $navigationSort = 61;

    public string $day = '';

    public bool $problems = true;

    public static function canAccess(): bool
    {
        return BoxEvents::ready() && (bool) Auth::user()?->hasRole('super_admin');
    }

    public function mount(): void
    {
        $this->day = today()->toDateString();
    }

    protected function getViewData(): array
    {
        $d = Carbon::parse($this->day ?: today());
        $rows = BoxEvent::query()->where('step', 'check')->whereBetween('created_at', [$d->copy()->startOfDay(), $d->copy()->endOfDay()])
            ->when($this->problems, fn ($q) => $q->whereIn('result', ['warn', 'bad']))->latest('created_at')->limit(300)->get();
        $boxes = Invoice::whereIn('id', $rows->pluck('invoice_id')->filter()->unique())->pluck('invoice', 'id');
        $users = User::whereIn('id', $rows->pluck('user_id')->filter()->unique())->get()->keyBy('id');

        return [
            'rows' => $rows->map(fn ($e) => ['at' => $e->created_at, 'box' => $boxes[$e->invoice_id] ?? '—', 'boxId' => $e->invoice_id,
                'title' => \Illuminate\Support\Str::after($e->title, 'Box check: '), 'todo' => $e->detail, 'result' => $e->result,
                'who' => $users[$e->user_id]->full_name ?? '—']),
            'total' => BoxEvent::query()->where('step', 'check')->whereBetween('created_at', [$d->copy()->startOfDay(), $d->copy()->endOfDay()])->count(),
            'historyUrl' => fn ($id) => BoxHistory::getUrl(['box' => $id]),
        ];
    }
}
