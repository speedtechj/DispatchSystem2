<?php

namespace App\Filament\Shared\Pickups;

use App\Models\Invoice;
use App\Models\Pickups\CustomerPickup;
use App\Models\Pickups\CustomerPickupRelease;
use App\Support\Pickups\CustomerPickups;
use BackedEnum;
use Filament\Actions\Action;
use Filament\Forms\Components\CheckboxList;
use Filament\Forms\Components\Select;
use Filament\Forms\Components\Textarea;
use Filament\Notifications\Notification;
use Filament\Pages\Page;
use Filament\Schemas\Components\Utilities\Get;
use Filament\Schemas\Components\Utilities\Set;
use Filament\Support\Icons\Heroicon;
use Illuminate\Support\Facades\Auth;
use Illuminate\Support\Str;

/**
 * Part 121 (boards 151b, 151d): Customer pickups, the same page in Admin, Warehouse and the partner hub panel.
 * Waiting (marked for pickup) and Released; + Mark for pickup; Unmark; 🖨 Receipt (the office prints, not the Scan app).
 * Warehouse and hub see their own place only; Admin sees all, with a Where filter, and picks the place when marking.
 */
abstract class CustomerPickupsPage extends Page
{
    protected string $view = 'filament.pickups.office';

    protected static string|BackedEnum|null $navigationIcon = Heroicon::OutlinedHandRaised;

    protected static ?string $navigationLabel = 'Customer pickups';

    protected static ?string $title = 'Customer pickups';

    protected static ?string $slug = 'customer-pickups';

    public string $tab = 'waiting';

    public string $find = '';

    public string $where = '';

    public string $when = 'today';

    /** Admin sees every place; the others only their own. */
    abstract protected function isOffice(): bool;

    public static function canAccess(): bool
    {
        return CustomerPickups::ready() && Auth::check();
    }

    /** null = every place (Admin), else this person's place */
    public function place(): ?array
    {
        if ($this->isOffice()) {
            return CustomerPickups::parsePlace($this->where);
        }

        return CustomerPickups::placeOf(Auth::user()) ?? ['type' => 'warehouse', 'id' => 0];
    }

    public function setTab(string $tab): void
    {
        $this->tab = in_array($tab, ['waiting', 'released'], true) ? $tab : 'waiting';
    }

    public function unmark(int $id): void
    {
        $p = CustomerPickup::find($id);
        if (! $p || ! $this->mine($p->place_type, (int) $p->place_id)) {
            return;
        }
        // the whole customer line: every waiting box of the same set at this place
        $set = $p->box?->set_key;
        $rows = $set ? CustomerPickup::where('state', 'waiting')->where('place_type', $p->place_type)->where('place_id', $p->place_id)
            ->whereIn('invoice_id', Invoice::where('set_key', $set)->select('id'))->get() : collect([$p]);
        $n = $rows->filter(fn ($r) => CustomerPickups::unmark($r, Auth::user()))->count();
        Notification::make()->title($n.' '.Str::plural('box', $n).' back to trips')->success()->send();
    }

    protected function mine(string $type, int $id): bool
    {
        if ($this->isOffice()) {
            return true;
        }
        $p = CustomerPickups::placeOf(Auth::user());

        return $p && $p['type'] === $type && $p['id'] === $id;
    }

    public function markAction(): Action
    {
        $scope = fn () => $this->isOffice() ? null : $this->place();

        return Action::make('mark')
            ->label('+ Mark for pickup')
            ->color('warning')
            ->modalHeading('Mark for pickup')
            ->modalDescription('The customer called: they will pick up the boxes. The boxes leave trips until they are released or unmarked.')
            ->modalSubmitActionLabel('Mark for pickup')
            ->schema(fn () => array_values(array_filter([
                Select::make('box')->label('Find the customer')->placeholder('Invoice, name or phone')->searchable()->required()->live()
                    ->getSearchResultsUsing(fn (string $search) => collect(CustomerPickups::search($search, $scope()))
                        ->mapWithKeys(fn ($r) => [$r['boxes']->first()['id'] => $r['name'].' · '.$r['city'].($r['phone4'] ? ' · ••'.$r['phone4'] : '').' · '.$r['boxes']->count().' '.Str::plural('box', $r['boxes']->count())])->all())
                    ->getOptionLabelUsing(fn ($value) => ($b = Invoice::find($value)) ? Str::title((string) $b->receiver_name).' · '.$b->invoice : null)
                    ->afterStateUpdated(fn (Set $set, $state) => $set('boxes', array_keys($this->boxOptions($state, $scope())))),
                CheckboxList::make('boxes')->label('Boxes')->required()->columns(2)
                    ->options(fn (Get $get) => $this->boxOptions($get('box'), $scope()))
                    ->visible(fn (Get $get) => filled($get('box'))),
                $this->isOffice() ? Select::make('place')->label('Where will the customer pick up?')->options(CustomerPickups::places())->required()->searchable() : null,
                Textarea::make('note')->label('Note (optional)')->rows(2)->maxLength(250)->placeholder('Called Dec 18, coming Saturday'),
            ])))
            ->action(function (array $data): void {
                $place = $this->isOffice() ? CustomerPickups::parsePlace($data['place'] ?? null) : CustomerPickups::placeOf(Auth::user());
                if (! $place) {
                    return;
                }
                $boxes = Invoice::whereIn('id', (array) ($data['boxes'] ?? []))->get();
                $n = CustomerPickups::mark($boxes, $place, Auth::user(), $data['note'] ?? null);
                if (CustomerPickups::$refused) { // Part 151
                    Notification::make()->title('Not marked: '.count(CustomerPickups::$refused).' '.Str::plural('box', count(CustomerPickups::$refused)).' on a trip')
                        ->body(collect(CustomerPickups::$refused)->map(fn ($trip, $box) => $box.' is on trip '.$trip)->implode(' · ').'. Take it off the trip first (Delivery trips › the trip › Remove), then mark it.')
                        ->danger()->persistent()->send();
                }
                if ($n) {
                    Notification::make()->title($n.' '.Str::plural('box', $n).' marked for pickup at '.CustomerPickups::placeName($place['type'], $place['id']))->success()->send();
                }
                $this->tab = 'waiting';
            });
    }

    /** The boxes of the customer that can be marked: not delivered, not waiting already. */
    protected function boxOptions($boxId, ?array $place): array
    {
        $box = $boxId ? Invoice::find($boxId) : null;
        if (! $box) {
            return [];
        }

        return CustomerPickups::setOf($box, $place)->reject(fn ($b) => CustomerPickups::waitingOf($b))
            ->mapWithKeys(fn ($b) => [$b->id => $b->invoice.($b->boxtype ? ' · '.Str::title(trim((string) $b->boxtype)) : '')])->all();
    }

    protected function getViewData(): array
    {
        $place = $this->place();
        $waiting = CustomerPickups::waitingList($place, $this->find);
        $released = $this->tab === 'released' ? CustomerPickups::releasedList($place, $this->when) : collect();
        if ($this->tab === 'released' && trim($this->find) !== '') {
            $f = mb_strtolower(trim($this->find));
            $released = $released->filter(fn ($r) => str_contains(mb_strtolower($r->picked_by), $f)
                || $r->pickups->contains(fn ($p) => str_contains(mb_strtolower((string) $p->box?->receiver_name), $f) || str_contains((string) $p->invoice, $f)));
        }

        return [
            'office' => $this->isOffice(),
            'placeName' => $place ? CustomerPickups::placeName($place['type'], $place['id']) : 'All warehouses and hubs',
            'places' => $this->isOffice() ? CustomerPickups::places() : [],
            'waiting' => $waiting,
            'over7' => $waiting->where('days', '>=', 7)->count(),
            'releasedToday' => CustomerPickups::releasedList($place, 'today')->count(),
            'released' => $released,
        ];
    }

    /** Links of a release: receipt (all its boxes) and the proof. */
    public static function receiptUrl(CustomerPickupRelease $r): string
    {
        return route('pickups.receipt', ['release' => $r->id]);
    }
}
