<?php

namespace App\Filament\Pages;

use App\Models\Deliverylog;
use App\Support\Deliveries\OfficeDelivery;
use App\Support\Maps\AsLoadedStops;
use App\Support\People\People;
use App\Support\Trips\Odometer;
use BackedEnum;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Carbon;
use Illuminate\Support\Facades\Auth;
use Livewire\Attributes\Url;

/** Part 96 (board 128 · 3): kilometres per trip: planned, as loaded, and driven (odometer). */
class KilometersReport extends Page
{
    protected string $view = 'filament.pages.kilometers-report';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedMap;

    protected static ?string $navigationLabel = 'Kilometers';

    protected static ?string $title = 'Kilometers';

    protected static ?string $slug = 'kilometers';

    /** 0 = this week, 1 = last week, … */
    #[Url]
    public int $week = 0;

    public static function canAccess(): bool
    {
        return (bool) Auth::user()?->hasRole('super_admin') && AsLoadedStops::ready() && Odometer::ready();
    }

    protected function getViewData(): array
    {
        $from = Carbon::now()->startOfWeek()->subWeeks(max(0, $this->week));
        $to = $from->copy()->endOfWeek();
        $trips = Deliverylog::with('truck:id,plate_no')->whereBetween('taken_at', [$from, $to])
            ->when(Auth::user()?->logistichub_id, fn ($q, $hub) => $q->where('logistichub_id', $hub))
            ->orderByDesc('taken_at')->limit(300)->get();

        $rows = $trips->map(function (Deliverylog $t) {
            $k = AsLoadedStops::summary($t);
            $driver = OfficeDelivery::driverOf($t);

            return [
                'trip' => $t, 'truck' => $t->truck?->plate_no, 'driver' => $driver ? People::name($driver) : '—',
                'planned' => $k['planned'], 'loaded' => $k['loaded'], 'diff' => $k['diff'], 'driven' => $k['driven'],
                'note' => collect([
                    $k['out'] ? $k['out'].' '.str('stop')->plural($k['out']).' out of order' : null,
                    $k['scanned'] ? null : 'not scanned at Load',
                    $k['driven'] === null ? 'no odometer' : null,
                ])->filter()->join(' · '),
            ];
        });

        return [
            'rows' => $rows, 'from' => $from, 'to' => $to,
            'total' => ['planned' => $rows->sum('planned'), 'loaded' => $rows->sum('loaded'), 'driven' => $rows->sum('driven')],
        ];
    }
}
