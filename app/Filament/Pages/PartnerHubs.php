<?php

namespace App\Filament\Pages;

use App\Filament\Shared\Trips\TripActions;
use App\Models\Deliverylog;
use App\Models\Logistichub;
use App\Support\Hubs\PartnerHubBoard;
use App\Support\TripFlow;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Actions\ActionGroup;
use Filament\Forms\Components\DatePicker;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\TextInput;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Support\Icons\Heroicon;
use Filament\Tables\Columns\TextColumn;
use Filament\Tables\Concerns\InteractsWithTable;
use Filament\Tables\Contracts\HasTable;
use Filament\Tables\Enums\RecordActionsPosition;
use Filament\Tables\Filters\SelectFilter;
use Filament\Tables\Table;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Facades\Schema;
use Livewire\Attributes\Url;
use UnitEnum;

/**
 * Part 118 (board 147): Admin › Partner hubs. One place to watch and help each partner hub:
 * the hub list on the left, the chosen hub on the right (Trips · Trucks · Crew · Boxes waiting · Activity).
 * A separate page: the existing Admin pages are not changed. Actions are the same ones the lists use,
 * with a heading that names the partner hub; what the office does is marked "for <hub>" in Activity.
 */
class PartnerHubs extends Page implements HasTable
{
    use InteractsWithTable;

    protected string $view = 'filament.hubs.partner-hubs';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedBuildingStorefront;

    protected static ?string $navigationLabel = 'Partner hubs';

    protected static ?string $title = 'Partner hubs';

    protected static ?string $slug = 'partner-hubs';

    protected static ?int $navigationSort = 3;

    #[Url(as: 'hub')]
    public ?int $hubId = null;

    #[Url]
    public string $tab = 'trips';

    public string $find = '';

    public bool $favOnly = false;

    public const TABS = ['trips' => 'Trips', 'trucks' => 'Trucks', 'crew' => 'Crew', 'boxes' => 'Boxes waiting', 'activity' => 'Activity'];

    public static function canAccess(): bool
    {
        $u = Auth::user();

        return $u && ($u->is_admin || $u->hasRole('super_admin'));
    }

    public function mount(): void
    {
        $hubs = PartnerHubBoard::hubs();
        if (! $this->hubId || ! $hubs->contains('id', $this->hubId)) {
            $fav = PartnerHubBoard::favs(Auth::id());
            $this->hubId = $hubs->first(fn ($h) => in_array((int) $h->id, $fav, true))?->id ?? $hubs->first()?->id;
        }
        if (! isset(self::TABS[$this->tab])) {
            $this->tab = 'trips';
        }
    }

    public function pick(int $id): void
    {
        $this->hubId = $id;
        $this->resetTable();
    }

    public function setTab(string $tab): void
    {
        $this->tab = isset(self::TABS[$tab]) ? $tab : 'trips';
    }

    public function fav(int $id): void
    {
        PartnerHubBoard::toggleFav((int) Auth::id(), $id);
    }

    public function hub(): ?Logistichub
    {
        return $this->hubId ? Logistichub::find($this->hubId) : null;
    }

    protected function hubName(): string
    {
        return (string) ($this->hub()?->hub_name ?? 'the partner hub');
    }

    /** "You are changing Bayeta Hub's trip B-0412" (+ who of the partner is signed in now). */
    protected function changing(Deliverylog $t, string $what): string
    {
        return 'You are changing '.$this->hubName().'’s trip '.$t->trip_number.' · '.$what;
    }

    protected function crossWarning(): ?string
    {
        $on = $this->hubId ? PartnerHubBoard::online($this->hubId) : [];

        return $on ? '👤 '.implode(', ', array_slice($on, 0, 3)).' of '.$this->hubName().' '.(count($on) === 1 ? 'is' : 'are').' signed in now · changes may cross. ' : null;
    }

    public function table(Table $table): Table
    {
        return $table
            ->query(fn () => Deliverylog::query()->where('logistichub_id', $this->hubId ?? 0)->with('truck:id,plate_no'))
            ->defaultSort('id', 'desc')
            ->paginated([10, 25, 50])
            ->defaultPaginationPageOption(10)
            ->emptyStateHeading('No trips here')
            ->columns([
                TextColumn::make('trip_number')->label('Trip')->weight('bold')->searchable(),
                TextColumn::make('truck.plate_no')->label('Truck')->placeholder('—')
                    ->description(fn (Deliverylog $r) => $r->departure_date ? 'Leaves '.\Illuminate\Support\Carbon::parse($r->departure_date)->format('M j') : null),
                TextColumn::make('trip_crew')->label('Crew')->placeholder('—')->wrap()
                    ->getStateUsing(fn (Deliverylog $r) => TripFlow::ready() ? TripFlow::crew($r)->map(fn ($c) => $c->user?->full_name)->filter()->join(', ') : null),
                TripActions::stageColumn(),
                TextColumn::make('boxes')->label('Boxes')->alignEnd()
                    ->getStateUsing(fn (Deliverylog $r) => \App\Models\Tripinvoice::where(fn ($q) => $q->where('deliveryloghub_id', $r->id)->orWhere('deliverylog_id', $r->id))->count()),
            ])
            ->recordUrl(fn (Deliverylog $r) => rescue(fn () => Trip::getUrl(['trip' => $r->id]), null, false))
            ->filters([
                SelectFilter::make('show')->label('Show')->default('open')
                    ->options(['open' => 'Open trips', 'week' => 'Open + closed this week', 'all' => 'All'])
                    ->query(fn ($query, array $data) => match ($data['value'] ?? 'open') {
                        'week' => $query->where(fn ($q) => $q->where('is_active', true)->orWhere('updated_at', '>=', now()->subDays(7))),
                        'all' => $query,
                        default => $query->where('is_active', true),
                    }),
            ])
            ->recordActions([
                ActionGroup::make([
                    Action::make('openTrip')->label('Open trip')->icon(Heroicon::ArrowTopRightOnSquare)
                        ->url(fn (Deliverylog $r) => rescue(fn () => Trip::getUrl(['trip' => $r->id]), null, false)),
                    $this->editAction(),
                    TripActions::crew()
                        ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'crew'))
                        ->modalDescription(fn () => $this->crossWarning().'Copied from the truck team. Change it for this trip only: the truck team stays the same.'),
                    TripActions::markLeft(),
                    TripActions::release()
                        ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'release the truck?'))
                        ->modalDescription(fn () => $this->crossWarning()),
                    TripActions::deleteEmpty()
                        ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'delete it?'))
                        ->modalDescription(fn (Deliverylog $record) => $this->crossWarning().'It has no boxes, no crew took it and no status was sent.'),
                ]),
            ], position: RecordActionsPosition::AfterColumns);
    }

    /** Edit truck and dates (the Admin edit page only opens the office's own trips). */
    protected function editAction(): Action
    {
        return Action::make('editPartnerTrip')
            ->label('Edit truck and dates')
            ->icon(Heroicon::PencilSquare)
            ->hidden(fn (Deliverylog $record) => (bool) $record->is_lock || ! $record->is_active)
            ->modalHeading(fn (Deliverylog $record) => $this->changing($record, 'truck and dates'))
            ->modalDescription(fn () => $this->crossWarning())
            ->fillForm(fn (Deliverylog $record) => ['truck_id' => $record->truck_id, 'departure_date' => $record->departure_date, 'eta' => $record->eta, 'trip_day' => $record->trip_day ?: 1])
            ->schema(fn (Deliverylog $record) => $this->tripFields($record->id))
            ->modalSubmitActionLabel('Save')
            ->action(function (Deliverylog $record, array $data): void {
                $record->update(['truck_id' => $data['truck_id'] ?: null, 'departure_date' => $data['departure_date'], 'eta' => $data['eta'], 'trip_day' => (int) $data['trip_day']]);
                Notification::make()->title('Trip '.$record->trip_number.' saved')->success()->send();
            });
    }

    protected function tripFields(?int $tripId = null): array
    {
        return [
            Select::make('truck_id')->label('Truck')->options(fn () => TripFlow::truckOptions($this->hubId, $tripId))->searchable()->required(),
            DatePicker::make('departure_date')->label('Leaves')->native(false)->closeOnDateSelection()->required(),
            DatePicker::make('eta')->label('ETA')->native(false)->closeOnDateSelection()->required(),
            TextInput::make('trip_day')->label('Trip days')->numeric()->minValue(1)->maxValue(9)->required(),
        ];
    }

    /** + New trip for <hub>: the partner's own trip (direct to its customers), made by the office. */
    public function newTripAction(): Action
    {
        return Action::make('newTrip')
            ->label(fn () => '+ New trip for '.$this->hubName())
            ->color('primary')
            ->visible(fn () => (bool) $this->hub())
            ->modalHeading(fn () => 'New trip for '.$this->hubName())
            ->modalDescription(fn () => $this->crossWarning().'It goes direct to the hub’s customers. Activity shows it as made by the office for '.$this->hubName().'.')
            ->fillForm(['departure_date' => today()->toDateString(), 'eta' => today()->addDay()->toDateString(), 'trip_day' => 1])
            ->schema(fn () => $this->tripFields())
            ->modalSubmitActionLabel('Create trip')
            ->action(function (array $data): void {
                $hub = $this->hub();
                if (! $hub) {
                    return;
                }
                $trip = Deliverylog::create([
                    // the number of the partner hub, not of the office account
                    'trip_number' => $hub->hub_code.$hub->nextTripNumber(),
                    'truck_id' => $data['truck_id'], 'trip_day' => (int) $data['trip_day'], 'eta' => $data['eta'], 'departure_date' => $data['departure_date'],
                    'assigned_to' => $hub->id, 'logistichub_id' => $hub->id, 'user_id' => Auth::id(),
                ] + (Schema::hasColumn('deliverylogs', 'made_by') ? ['made_by' => 'manual'] : []));
                $this->tab = 'trips';
                $this->resetTable();
                Notification::make()->title('Trip '.$trip->trip_number.' created for '.$hub->hub_name)->success()->send();
            });
    }

    protected function getViewData(): array
    {
        $hubs = PartnerHubBoard::hubs();
        $rows = PartnerHubBoard::rows($hubs);
        $favs = PartnerHubBoard::favs(Auth::id());
        $find = mb_strtolower(trim($this->find));
        $shown = collect($rows)->filter(fn ($r) => ($find === '' || str_contains(mb_strtolower($r['name']), $find))
            && (! $this->favOnly || in_array($r['id'], $favs, true)));
        $hub = $this->hub();
        $id = (int) $this->hubId;

        return [
            'favs' => $favs,
            'starred' => $shown->filter(fn ($r) => in_array($r['id'], $favs, true))->values(),
            'groups' => collect(PartnerHubBoard::GROUPS)->map(fn ($label, $g) => $shown->filter(fn ($r) => $r['group'] === $g && ! in_array($r['id'], $favs, true))->values())->filter->isNotEmpty(),
            'hub' => $hub,
            'row' => $rows[$id] ?? null,
            'today' => $hub ? PartnerHubBoard::today($id) : null,
            'online' => $hub ? PartnerHubBoard::online($id) : [],
            'trucks' => $hub && $this->tab === 'trucks' ? PartnerHubBoard::trucks($id) : [],
            'crew' => $hub && $this->tab === 'crew' ? PartnerHubBoard::crew($id) : [],
            'waiting' => $hub && $this->tab === 'boxes' ? PartnerHubBoard::waiting($id) : ['total' => 0, 'rows' => []],
            'activity' => $hub && $this->tab === 'activity' ? PartnerHubBoard::activity($id) : collect(),
            'activityUrl' => rescue(fn () => ActivityLogs::canAccess() ? ActivityLogs::getUrl().'?'.http_build_query(['tableFilters' => ['hub' => ['value' => $id]]]) : null, null, false),
        ];
    }
}
