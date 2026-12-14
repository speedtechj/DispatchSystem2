<?php

namespace App\Filament\Shared\Trips;

use App\Filament\Tables\TripBoxes;
use App\Filament\Tables\TripList;
use Filament\Actions\Action;
use Filament\Facades\Filament;
use Filament\Schemas\Components\Callout;
use Filament\Schemas\Components\Section;
use Filament\Schemas\Components\View;
use Filament\Schemas\Schema;
use Illuminate\Contracts\Support\Htmlable;
use Illuminate\Support\Carbon;
use Illuminate\Support\HtmlString;

/**
 * Edit trip (board 44b): status and made-by pills, a one-line summary, the trip's fields folded
 * under "✎ Edit details", five tiles, then Boxes on this trip. Used by all three panels.
 */
trait EditsTrip
{
    use TripDeliveryActions;

    /** A partner hub's own trip: its boxes are the hub-loaded ones. */
    protected function isHubTrip(): bool
    {
        return false;
    }

    public function getTitle(): string|Htmlable
    {
        return 'Trip '.$this->record->trip_number;
    }

    public function getHeading(): string|Htmlable
    {
        $st = TripList::status($this->record);
        $k = TripList::madeKey($this->record);

        return new HtmlString(view('filament.trips.edit-head', [
            'trip' => $this->record, 'st' => $st, 'made' => TripList::MADE[$k][0], 'k' => $k,
            'listUrl' => static::getResource()::getUrl('index'),
        ])->render());
    }

    public function getSubheading(): string|Htmlable|null
    {
        $t = $this->record;
        $g = TripList::goes($t);
        $lead = TripList::crew($t)->first();

        return collect([
            TripList::isHubTrip($t) ? $g['to'].' (the hub delivers)' : ($g['to'] === 'Not set yet' ? null : $g['to'].' (direct to customers)'),
            $t->truck?->plate_no ?? 'No truck yet',
            $lead?->user?->first_name,
            $t->departure_date ? 'leaves '.Carbon::parse($t->departure_date)->format('M j') : null,
        ])->filter()->join(' · ');
    }

    public function getBreadcrumbs(): array
    {
        return [];
    }

    protected function tripPageAction(): ?Action
    {
        $page = collect(Filament::getCurrentPanel()?->getPages() ?? [])->first(fn ($p) => is_subclass_of($p, TripPage::class));

        return $page ? Action::make('tripPage')->label('Open the trip page')->color('gray')->icon('heroicon-m-arrow-top-right-on-square')
            ->url(fn () => $page::getUrl(['trip' => $this->record->id])) : null;
    }

    protected function getHeaderActions(): array
    {
        return array_values(array_filter([$this->tripPageAction(), ...$this->driverHelpActions(), ...$this->extraHeaderActions()]));
    }

    protected function extraHeaderActions(): array
    {
        return [];
    }

    public function form(Schema $schema): Schema
    {
        $schema = static::getResource()::form($schema);
        $parts = collect($schema->getComponents(withHidden: true))->reject(fn ($c) => $c instanceof Callout)->values()->all();

        return $schema->components($parts)->columns(['default' => 1, 'md' => 2, 'xl' => 4]);
    }

    protected function getSaveFormAction(): Action
    {
        return parent::getSaveFormAction()->label('Save changes');
    }

    /** Part 96 (board 128b): the office fixes the odometer numbers (written in the trip history). */
    public function fixOdometerAction(): Action
    {
        return Action::make('fixOdometer')->label('✎ Fix')->link()->color('gray')
            ->modalHeading(fn () => 'Odometer · Trip '.$this->record->trip_number)->modalSubmitActionLabel('Save')->modalWidth('md')
            ->fillForm(fn () => ['start' => $this->record->odo_start, 'end' => $this->record->odo_end])
            ->schema([
                \Filament\Forms\Components\TextInput::make('start')->label('Start (I take the trip)')->numeric()->minValue(1)->suffix('km'),
                \Filament\Forms\Components\TextInput::make('end')->label('End (Back at the hub)')->numeric()->minValue(1)->suffix('km')
                    ->rule(fn (\Filament\Schemas\Components\Utilities\Get $get) => function (string $attr, $value, \Closure $fail) use ($get) {
                        if ($value && $get('start') && (int) $value < (int) $get('start')) {
                            $fail('The end can’t be smaller than the start.');
                        }
                    }),
                \Filament\Forms\Components\TextInput::make('why')->label('Why')->required()->maxLength(200)->placeholder('e.g. driver typed 4521 instead of 45210'),
            ])
            ->action(function (array $data): void {
                \App\Support\Trips\Odometer::fix($this->record, $data['start'] ? (int) $data['start'] : null, $data['end'] ? (int) $data['end'] : null, (string) $data['why'], auth()->user());
                $this->record->refresh();
                \Filament\Notifications\Notification::make()->title('Odometer fixed')->body('Written in the trip history.')->success()->send();
            });
    }

    public function content(Schema $schema): Schema
    {
        return $schema->components([
            Section::make('✎ Edit details')
                ->description('Truck, dates, going to, waybill, delivered date')
                ->collapsible()->collapsed()->compact()
                ->schema([$this->getFormContentComponent()]),
            // Part 86 (board 122): gallery photos allowed for this trip (the office's bar)
            View::make('filament.trips.gallery-bar')->viewData(fn () => ['allow' => $this->officeCanHelpDriver() ? \App\Support\Deliveries\GalleryPhotos::active($this->record) : null])
                ->visible(fn () => $this->officeCanHelpDriver() && \App\Support\Deliveries\GalleryPhotos::active($this->record) !== null),
            // Part 91 (board 126): where the trip goes was changed (who, when, why)
            View::make('filament.trips.changes')->viewData(fn () => ['changes' => \App\Support\Trips\GoingTo::history($this->record)])
                ->visible(fn () => \App\Support\Trips\GoingTo::history($this->record)->isNotEmpty()),
            // Part 96 (board 128b): odometer at the start and end of the trip, with ✎ Fix
            View::make('filament.trips.odometer')->viewData(fn () => ['trip' => $this->record, 'fix' => $this->fixOdometerAction, 'km' => \App\Support\Maps\AsLoadedStops::ready() ? \App\Support\Maps\AsLoadedStops::summary($this->record) : null])
                ->visible(fn () => \App\Support\Trips\Odometer::ready() && ($this->record->taken_at || $this->record->odo_start || $this->record->odo_end)),
            View::make('filament.trips.edit-tiles')->viewData(fn () => ['tiles' => TripBoxes::tiles($this->record, $this->isHubTrip())]),
            $this->getRelationManagersContentComponent(),
        ]);
    }
}
