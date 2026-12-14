<?php

namespace App\Filament\Shared\Trips;

use App\Filament\Tables\TripList;
use App\Models\Deliverylog;
use Filament\Actions\Action;
use Filament\Actions\CreateAction;
use Filament\Facades\Filament;
use Illuminate\Contracts\Pagination\CursorPaginator;
use Illuminate\Contracts\Pagination\Paginator;
use Illuminate\Support\Collection;
use Illuminate\Support\Facades\Auth;

/** Delivery trips list (board 42): title, Plan trips, New trip by hand and the stage tabs. All three panels. */
trait ListsTrips
{
    protected ?int $tripsPrimedFor = null;

    /** Part 92: "Show them anyway" (the old trips hidden by Dev › Hide old trips). */
    #[\Livewire\Attributes\Url(as: 'old')]
    public bool $showOld = false;

    protected function hideOld(): bool
    {
        return ! $this->showOld && \App\Support\Trips\ScanTrips::on('trips');
    }

    protected function modifyQueryWithActiveTab(\Illuminate\Database\Eloquent\Builder $query, bool $isResolvingRecord = false): \Illuminate\Database\Eloquent\Builder
    {
        $query = parent::modifyQueryWithActiveTab($query, $isResolvingRecord);

        return $this->hideOld() && ! $isResolvingRecord ? \App\Support\Trips\ScanTrips::limit($query, 'trips') : $query;
    }

    protected function getHeaderActions(): array
    {
        $plan = collect(Filament::getCurrentPanel()?->getPages() ?? [])->first(fn ($p) => is_subclass_of($p, PlanTripsPage::class));

        return array_values(array_filter([
            $plan ? Action::make('plan')->label('✦ Plan trips')->url(fn () => $plan::getUrl()) : null,
            CreateAction::make()->label('+ New trip by hand')->color('gray'),
        ]));
    }

    public function getTitle(): string
    {
        return 'Delivery trips';
    }

    public function getSubheading(): string|\Illuminate\Contracts\Support\Htmlable|null
    {
        $text = 'Every trip, who made it and how far it is. Click a trip for the details.';
        if (! \App\Support\Trips\ScanTrips::on('trips')) {
            return $text;
        }
        $day = \App\Support\Trips\ScanTrips::from()->format('M j, Y');

        return new \Illuminate\Support\HtmlString(e($text).'<br><small>'.($this->showOld
            ? 'Showing the trips made before '.e($day).' too. <a href="?old=0" style="color:#2f6fb0;font-weight:700">Hide them</a>'
            : 'Trips made before <b>'.e($day).'</b> are hidden (Dev › Hide old trips). <a href="?old=1" style="color:#2f6fb0;font-weight:700">Show them anyway</a>').'</small>');
    }

    public function getBreadcrumbs(): array
    {
        return [];
    }

    /** Speed: load cities, crew, truck and hub for the whole page at once. */
    public function getTableRecords(): Collection|Paginator|CursorPaginator
    {
        $records = parent::getTableRecords();
        if ($this->tripsPrimedFor !== spl_object_id($records)) { // again only when Filament reloads the rows
            $this->tripsPrimedFor = spl_object_id($records);
            TripList::prime($records instanceof Paginator || $records instanceof CursorPaginator ? $records->items() : $records);
        }

        return $records;
    }

    public function getTabs(): array
    {
        $base = Deliverylog::query()->where('deliverylogs.logistichub_id', Auth::user()->logistichub_id);

        return TripList::tabs($this->hideOld() ? \App\Support\Trips\ScanTrips::limit($base, 'trips') : $base);
    }
}
