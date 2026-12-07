<?php

namespace App\Filament\Warehouse\Pages;

use App\Models\Deliverylog;
use App\Models\Invoice;
use App\Services\TripAssignment;
use App\Support\Warehouses\Routes;
use App\Support\Warehouses\SortAi;
use App\Support\Warehouses\Sorter;
use BackedEnum;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Facades\Auth;

/**
 * Warehouse → Sort to trips (Parts 57–58, board 99 B–F): the office's live view of the Scan app's
 * Sort to trips. Trips filling up, combos not whole, every scan, the boxes that were NOT ALLOWED,
 * the route a no-route box most likely belongs to (rules, or the AI when on), and the end-of-sort note.
 */
class SortLive extends Page
{
    protected string $view = 'filament.warehouse.sort-live';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedArrowsRightLeft;

    protected static ?string $navigationLabel = 'Sort to trips';

    protected static ?string $title = 'Sort to trips';

    protected static ?string $slug = 'sort-to-trips';

    /** @var list<string> the end-of-sort note, once written */
    public array $note = [];

    public bool $noteAi = false;

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return Sorter::ready() && $u?->warehouse_id && $u->logistichub_id;
    }

    public function getTitle(): string|Htmlable
    {
        return 'Sort to trips';
    }

    public function getSubheading(): ?string
    {
        return 'Live from the Scan app: boxes taken off the pile go on the trip of their route. Not allowed boxes go back. Updates every 10 seconds.';
    }

    /** Put a city that has no route on the route suggested (the office approves). */
    public function addPlace(string $province, string $city, int $routeId): void
    {
        $u = Auth::user();
        if (! Routes::find((int) $u->warehouse_id, $routeId)) {
            return;
        }
        Routes::setPlace((int) $u->warehouse_id, $routeId, $province, $city ?: null, true, $u);
        Notification::make()->title(($city ?: $province).' is now on '.Routes::find((int) $u->warehouse_id, $routeId)?->name)->body('Its boxes can be sorted onto that route’s trips.')->success()->send();
    }

    /** The office puts a NOT ALLOWED box on a trip anyway (only the office can). */
    public function putAnyway(int $invoiceId, int $tripId): void
    {
        $u = Auth::user();
        $trip = Sorter::openTrips($u)->firstWhere('id', $tripId);
        $box = Invoice::where('warehouse_id', $u->warehouse_id)->find($invoiceId);
        if (! $trip || ! $box) {
            return;
        }
        try {
            $n = app(TripAssignment::class)->addToDeliveryTrip($trip, [$box]);
        } catch (\Throwable $e) {
            Notification::make()->title('Could not add it')->body($e->getMessage())->danger()->send();

            return;
        }
        Notification::make()->title($n ? $box->invoice.' is on '.$trip->trip_number : $box->invoice.' is on a trip already')->success()->send();
    }

    public function writeNote(bool $ai = false): void
    {
        $u = Auth::user();
        $trips = Sorter::openTrips($u)->map(fn (Deliverylog $t) => Sorter::info($t))->values()->all();
        $s = SortAi::summary((int) $u->warehouse_id, (int) $u->logistichub_id, $trips, $ai);
        $this->note = $s['lines'];
        $this->noteAi = $s['ai'];
    }

    protected function getViewData(): array
    {
        $u = Auth::user();
        $wh = (int) $u->warehouse_id;
        $hub = (int) $u->logistichub_id;
        $open = Sorter::openTrips($u);
        $trips = $open->map(fn (Deliverylog $t) => Sorter::info($t) + ['stops' => Sorter::loadOrder($t)])->values();
        $today = Sorter::today($hub, $wh);
        $bad = $today['scans']->whereIn('result', [...Sorter::BAD, 'full'])->take(12)
            ->map(fn ($s) => ['s' => $s, 'route' => $s->result === 'no_route' ? SortAi::routeFor($wh, $s->province, $s->city, $s->invoice?->receiver_address) : null,
                'into' => $s->route_id ? $trips->firstWhere('route', $s->route_id) : null]);

        return [
            'noRoutes' => ! Routes::has($wh),
            'trips' => $trips, 'today' => $today, 'bad' => $bad,
            'combos' => Sorter::openCombos($trips->pluck('id')->all()),
            'fixes' => SortAi::routeFixes($wh, $hub),
            'aiOn' => SortAi::on(),
            'log' => $today['scans']->take(25),
            'routesUrl' => \App\Filament\Warehouse\Pages\Routes::getUrl(),
            'labels' => ['ok' => '✅', 'dup' => '↺', 'full' => '⚠️', 'undo' => '↶'],
        ];
    }
}
